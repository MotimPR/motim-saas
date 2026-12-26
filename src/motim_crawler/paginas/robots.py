"""A leitura do robots.txt, uma só para todos os robôs: feeds do S10 e do S16, páginas e links do clipping.

O ``urllib.robotparser`` lê o que recebe sem desconfiar: a linha que ele não reconhece é pulada em silêncio, e a
proibição que estava nela deixa de valer. Aqui fica o que vem antes dele. Na dúvida sobre o que o arquivo diz, a
leitura não vale e quem chamou trata o host como proibido.

Quando dá para saber o que o site quis escrever (o nome do robô com a versão, uma letra que não se vê ao lado do
``*`` ou da ``/``), o arquivo é lido também assim, e vale a leitura mais dura das duas.

O leitor padrão só segue a RFC 9309 (curinga, a regra mais longa vence, linha em branco dentro do grupo) do Python
3.14 em diante. Os workflows que leem robots.txt rodam nele, e um teste confere isso.
"""

from __future__ import annotations

from typing import TYPE_CHECKING
from urllib.robotparser import RobotFileParser

if TYPE_CHECKING:
    from motim_crawler.paginas.transporte import RespostaPagina

_BOM = "\ufeff"
# As grafias de ``Disallow`` que os buscadores aceitam e o leitor padrão não. O site que escreveu assim quis proibir.
_DISALLOW = frozenset({"disallow", "disallows", "dissallow", "dissalow", "disalow", "diasllow", "disallaw"})
# O que não se vê e o ``str.isprintable`` deixa passar: os pontos que a Unicode manda ignorar na tela (junção de
# grafema, preenchimento de hangul, seletor de variação). Largura zero, marca de direção e espaço sem quebra já não
# são imprimíveis.
_IGNORAVEIS = frozenset("\u034f\u115f\u1160\u17b4\u17b5\u180b\u180c\u180d\u180f\u3164\uffa0") | frozenset(
    map(chr, (*range(0xFE00, 0xFE10), *range(0xE0100, 0xE01F0))))


def _tamanho_declarado(resposta: RespostaPagina) -> int | None:
    valor = next((v for k, v in resposta.cabecalhos.items() if k.lower() == "content-length"), "").strip()
    return int(valor) if valor.isascii() and valor.isdigit() else None


def _passaria_batido(linha: str) -> bool:
    """A linha quis ser ``User-agent`` ou ``Disallow``, mas o leitor padrão não a reconheceria: letra invisível
    grudada, espaço no lugar do hífen, grafia errada ou falta dos dois pontos."""
    linha = linha.split("#", 1)[0].strip()
    chave, dois_pontos, _ = linha.partition(":")
    if not dois_pontos:
        chave = linha.split(None, 1)[0] if linha else ""
    chave = chave.strip().lower()
    letras = "".join(c for c in chave if "a" <= c <= "z")
    if letras != "useragent" and letras not in _DISALLOW:
        return False
    return not (dois_pontos and chave in ("user-agent", "disallow"))


def _se_ve(c: str) -> bool:
    return c.isprintable() and c not in _IGNORAVEIS


def _do_windows(c: str) -> str:
    """O byte que não é UTF-8, lido como Windows-1252: o byte A0 vira espaço sem quebra, e o E9, ``é``."""
    return bytes([ord(c) - 0xDC00]).decode("cp1252", "replace") if "\udc80" <= c <= "\udcff" else c


def _como_o_site_quis(linha: str) -> str:
    """O ``User-agent``, o ``Disallow`` e o ``Allow`` sem o que o leitor padrão leria diferente do que o site quis.

    Do caminho sai só o que não se vê: com uma letra invisível ao lado, a ``/`` vira outro caminho. Símbolo, emoji e
    acento ficam, porque fazem parte do caminho, e tirá-los poderia deixar só a ``/``. O byte que não é UTF-8 é lido
    como Windows-1252. O ``Allow`` é limpo junto: sem isso, a proibição passaria a valer e a exceção que o site
    escreveu ao lado dela, não.

    No nome do robô, só o ``*`` e o nome deste robô são reescritos, sem a letra invisível e sem a versão: o leitor
    padrão compara o nome inteiro, e ``MotimNews/0.1.0`` não valeria para robô nenhum. O nome de outro robô fica
    como veio: limpo, ``N/A`` viraria um trecho do nosso nome, e o grupo dele passaria a valer para nós.
    """
    chave, dois_pontos, valor = linha.split("#", 1)[0].strip().partition(":")
    chave, valor = chave.strip().lower(), valor.strip()
    if not dois_pontos or chave not in ("user-agent", "disallow", "allow"):
        return linha
    if chave == "user-agent":
        nome = "".join(c for c in valor if _se_ve(c) and (c.isalnum() or c.isascii())).split("/", 1)[0].strip()
        limpo = nome if nome == "*" or nome.lower().startswith("motim") else valor
    else:
        limpo = "".join(c for c in map(_do_windows, valor) if _se_ve(c)).strip()
    return linha if limpo == valor else f"{chave}: {limpo}"


def _regras(linhas: list[str]) -> RobotFileParser:
    parser = RobotFileParser()
    parser.parse(linhas)
    return parser


class _MaisDura(RobotFileParser):
    """Duas leituras do mesmo arquivo, e vale a mais dura: só pode o que as duas deixam, no ritmo mais lento."""

    def __init__(self, *leituras: RobotFileParser) -> None:
        super().__init__()
        self._leituras = leituras
        self.modified()

    def can_fetch(self, useragent: str, url: str) -> bool:
        if self.disallow_all:
            return False
        return bool(self.allow_all) or all(leitura.can_fetch(useragent, url) for leitura in self._leituras)

    def crawl_delay(self, useragent: str):
        esperas = [e for leitura in self._leituras if (e := leitura.crawl_delay(useragent)) is not None]
        return max(esperas) if esperas else None

    def request_rate(self, useragent: str):
        ritmos = [r for leitura in self._leituras if (r := leitura.request_rate(useragent)) is not None]
        return min(ritmos, key=lambda r: r.requests / r.seconds if r.seconds else float("inf")) if ritmos else None


def ler_robots(resposta: RespostaPagina) -> RobotFileParser | None:
    """As regras do robots.txt de uma resposta 200, ou ``None`` quando a leitura não é confiável.

    Não é confiável quando:
    - o arquivo veio cortado (menos bytes que o ``Content-Length``): a regra que proíbe pode ter ficado de fora;
    - tem byte nulo (UTF-16 ou binário): nenhuma linha seria reconhecida, e ele passaria como arquivo sem regra;
    - uma linha quis ser ``User-agent`` ou ``Disallow`` e o leitor padrão não a reconheceria;
    - traz o que o leitor padrão não aguenta (``Crawl-delay`` com dígito que não é número).

    O BOM sai do começo de cada linha: com ele, o ``User-agent`` da primeira linha não é reconhecido e as regras dele
    são ignoradas. No arquivo maior que o teto de bytes, o ``Allow`` que parou pela metade na última linha fica de
    fora: cortado, ele liberaria mais do que o arquivo libera.

    O arquivo com letra que não se vê no valor de um ``User-agent``, de um ``Disallow`` ou de um ``Allow``, com byte
    que não é UTF-8 num caminho, ou com a versão no nome deste robô, é lido duas vezes: como veio e como o site quis
    escrever. Vale a leitura mais dura. Assim a proibição que o leitor padrão não veria passa a valer, e a segunda
    leitura nunca libera o que a primeira proíbe.
    """
    corpo = resposta.corpo
    declarado = _tamanho_declarado(resposta)
    if not resposta.truncada and declarado is not None and len(corpo) < declarado:
        return None
    if b"\x00" in corpo:
        return None
    linhas = [linha.lstrip(_BOM) for linha in corpo.decode("utf-8", errors="replace").splitlines()]
    # As mesmas linhas, com cada byte que não é UTF-8 guardado como veio, para a segunda leitura saber qual era.
    cruas = [linha.lstrip(_BOM) for linha in corpo.decode("utf-8", errors="surrogateescape").splitlines()]
    if (resposta.truncada and linhas and not corpo.endswith((b"\n", b"\r"))
            and linhas[-1].strip().lower().startswith("allow")):
        linhas.pop()
        cruas.pop()
    if any(_passaria_batido(linha) for linha in linhas):
        return None
    try:
        # A linha que a limpeza não muda entra como veio: sem diferença, o arquivo é lido uma vez só.
        limpas = [linha if (limpa := _como_o_site_quis(crua)) == crua else limpa
                  for linha, crua in zip(linhas, cruas, strict=True)]
        como_veio = _regras(linhas)
        return como_veio if limpas == linhas else _MaisDura(como_veio, _regras(limpas))
    except ValueError:
        return None
