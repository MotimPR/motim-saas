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


def _como_o_site_quis(linha: str) -> str:
    """O ``User-agent`` e o ``Disallow`` sem o que o leitor padrão leria diferente do que o site quis escrever.

    No valor ficam só letra, número e ASCII visível: com uma letra que não se vê ao lado, o ``*`` não é mais o
    ``*`` e a ``/`` vira outro caminho. E o nome do robô perde a versão: o leitor padrão compara o nome inteiro, e
    ``MotimNews/0.1.0`` não valeria para robô nenhum.
    """
    chave, dois_pontos, valor = linha.split("#", 1)[0].strip().partition(":")
    chave, valor = chave.strip().lower(), valor.strip()
    if not dois_pontos or chave not in ("user-agent", "disallow"):
        return linha
    limpo = "".join(c for c in valor if c.isalnum() or (c.isascii() and c.isprintable()))
    if chave == "user-agent":
        limpo = limpo.split("/", 1)[0].strip() or limpo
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

    O arquivo com letra que não se vê no valor de um ``User-agent`` ou de um ``Disallow``, ou com a versão no nome
    do robô, é lido duas vezes: como veio e como o site quis escrever. Vale a leitura mais dura. Assim a proibição
    que o leitor padrão não veria passa a valer, e a segunda leitura nunca libera o que a primeira proíbe.
    """
    corpo = resposta.corpo
    declarado = _tamanho_declarado(resposta)
    if not resposta.truncada and declarado is not None and len(corpo) < declarado:
        return None
    if b"\x00" in corpo:
        return None
    linhas = [linha.lstrip(_BOM) for linha in corpo.decode("utf-8", errors="replace").splitlines()]
    if (resposta.truncada and linhas and not corpo.endswith((b"\n", b"\r"))
            and linhas[-1].strip().lower().startswith("allow")):
        linhas.pop()
    if any(_passaria_batido(linha) for linha in linhas):
        return None
    limpas = [_como_o_site_quis(linha) for linha in linhas]
    try:
        como_veio = _regras(linhas)
        return como_veio if limpas == linhas else _MaisDura(como_veio, _regras(limpas))
    except ValueError:
        return None
