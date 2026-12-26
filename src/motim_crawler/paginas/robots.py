"""A leitura do robots.txt, uma só para todos os robôs: feeds do S10 e do S16, páginas e links do clipping.

O ``urllib.robotparser`` lê o que recebe sem desconfiar: a linha que ele não reconhece é pulada em silêncio, e a
proibição que estava nela deixa de valer. Aqui fica o que vem antes dele. Na dúvida sobre o que o arquivo diz, a
leitura não vale e quem chamou trata o host como proibido.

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
_DISALLOW = frozenset({"disallow", "dissallow", "dissalow", "disalow", "diasllow", "disallaw"})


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
    parser = RobotFileParser()
    try:
        parser.parse(linhas)
    except ValueError:
        return None
    return parser
