"""A leitura do robots.txt, uma só para os robôs (MOT-579): o que o leitor padrão leria como permissão não vale.

Só dado inventado. Em cada forma de ``PROIBIDAS`` o site proíbe tudo e o ``urllib.robotparser``, sozinho, responde
que pode ou cai com erro. Medido no Python 3.14.5, com as 27 formas: responde que pode em 24, cai em 2 (os dois
valores com dígito que não é número) e proíbe em 1, a do endereço, que só derruba o leitor do 3.12. As 9 últimas
são do MOT-582: nome do robô com a versão, letra que não se vê no valor da regra e a grafia ``Disallows``.
"""

from __future__ import annotations

import gzip
import sys
from pathlib import Path
from urllib.robotparser import RobotFileParser

import pytest
from clipping_falso import SitesFalsos, pagina
from paginas_falsas import HTML, URL_SOBRE, TransporteFalso

from motim_crawler.clipping.checagem import ClienteLinks
from motim_crawler.paginas.cliente import ClientePaginas, Desfecho
from motim_crawler.paginas.robots import ler_robots
from motim_crawler.paginas.transporte import RespostaPagina
from motim_crawler.s10 import cliente as feeds

RAIZ = Path(__file__).resolve().parents[1]
BOM = b"\xef\xbb\xbf"
PROIBE = b"User-agent: *\nDisallow: /\n"
LIBERA = b"User-agent: *\nAllow: /\n"


def resposta(corpo: bytes, *, tamanho: int | None = None, truncada: bool = False,
             url: str = "https://exemplo.test/robots.txt") -> RespostaPagina:
    cabecalhos = {"Content-Type": "text/plain"} | ({} if tamanho is None else {"content-length": str(tamanho)})
    return RespostaPagina(200, url, cabecalhos, corpo, truncada)


def pode(lida: RespostaPagina, caminho: str = "/vagas") -> bool:
    regras = ler_robots(lida)
    return regras is not None and regras.can_fetch("MotimNews", "https://exemplo.test" + caminho)


PROIBIDAS = {
    "BOM no começo": resposta(BOM + PROIBE),
    "BOM no meio, de dois arquivos colados": resposta(b"# a\n" + BOM + PROIBE),
    "UTF-16": resposta(PROIBE.decode().encode("utf-16")),
    "byte nulo": resposta(b"User-agent: *\n\x00Disallow: /\n"),
    "cortado no meio": resposta(LIBERA, tamanho=5000),
    "letra invisível antes de User-agent": resposta("\u200bUser-agent: *\nDisallow: /\n".encode()),
    "letra invisível antes de Disallow": resposta("User-agent: *\n\u200bDisallow: /\n".encode()),
    "caractere de controle antes de Disallow": resposta(b"User-agent: *\n\x01Disallow: /\n"),
    "User agent, com espaço": resposta(b"User agent: *\nDisallow: /\n"),
    "Useragent, sem hífen": resposta(b"Useragent: *\nDisallow: /\n"),
    "Dissallow, com uma letra a mais": resposta(b"User-agent: *\nDissallow: /\n"),
    "Disallow sem os dois pontos": resposta(b"User-agent: *\nDisallow /\n"),
    "User-agent sem os dois pontos": resposta(b"User-agent *\nDisallow: /\n"),
    "regra que ficaria presa ao grupo de outro robô": resposta("User-agent: outro\nDisallow: /a\n\u200bUser-agent: *\nDisallow: /\n".encode()),
    "Crawl-delay com dígito que não é número": resposta("User-agent: *\nCrawl-delay: \u00b2\nDisallow: /\n".encode()),
    "Request-rate com dígito que não é número": resposta("User-agent: *\nRequest-rate: \u00b2/\u00b2\nDisallow: /\n".encode()),
    "regra com endereço que derruba o leitor padrão do Python 3.12": resposta(b"User-agent: *\nDisallow: //[\nDisallow: /\n"),
    "Allow pela metade na última linha, no teto de bytes": resposta(PROIBE + b"Allow: /", truncada=True),
    # MOT-582: o site escreveu o nome do robô com a versão, ou uma letra que não se vê entrou no valor da regra.
    "nome do robô com a versão": resposta(b"User-agent: MotimNews/0.1.0\nDisallow: /\n"),
    "nome do robô com a versão, e outro grupo que libera": resposta(b"User-agent: *\nAllow: /\n\nUser-agent: MotimNews/0.1.0\nDisallow: /\n"),
    "letra invisível depois do *": resposta("User-agent: *\u200b\nDisallow: /\n".encode()),
    "letra invisível antes do *": resposta("User-agent: \u200b*\nDisallow: /\n".encode()),
    "letra invisível depois da /": resposta("User-agent: *\nDisallow: /\u200b\n".encode()),
    "letra invisível antes da /": resposta("User-agent: *\nDisallow: \u200b/\n".encode()),
    "letra invisível dentro do nome do robô": resposta("User-agent: Motim\u200bNews\nDisallow: /\n".encode()),
    "espaço sem quebra ao lado do *, em arquivo que não é UTF-8": resposta(b"User-agent: *\xa0\nDisallow: /\n"),
    "Disallows, com um s a mais": resposta(b"User-agent: *\nDisallows: /\n"),
}


@pytest.mark.parametrize("forma", PROIBIDAS)
def test_proibicao_que_o_leitor_padrao_nao_veria_continua_valendo(forma):
    assert not pode(PROIBIDAS[forma])


# Corpo em que nenhuma linha parece regra: só o byte nulo o denuncia.
SEM_LINHA_LEGIVEL = {
    "comprimido, sem aviso no cabeçalho": gzip.compress(PROIBE, mtime=0),
    "binário": b"\x00\x01\x02\x03\n\xff\xfe\x00\n",
}


@pytest.mark.parametrize("forma", SEM_LINHA_LEGIVEL)
def test_corpo_com_byte_nulo_e_sem_linha_legivel_nao_vale_como_arquivo_sem_regra(forma):
    """O leitor padrão leria este corpo como arquivo sem regra, que libera tudo. O site pode ter proibido."""
    assert ler_robots(resposta(SEM_LINHA_LEGIVEL[forma])) is None


def test_arquivo_bem_escrito_continua_lido():
    corpo = (BOM + b"# regras\nUser-agent: *  # todos\nCrawl-delay: 7\nDisallow: /privado\nAllow: /privado/aberto\n"
             b"Sitemap: https://exemplo.test/mapa.xml\nHost: exemplo.test\nClean-param: ref /vagas\n")
    regras = ler_robots(resposta(corpo, tamanho=len(corpo)))
    assert regras.can_fetch("MotimNews", "https://exemplo.test/vagas") and regras.crawl_delay("MotimNews") == 7
    assert not regras.can_fetch("MotimNews", "https://exemplo.test/privado/x")
    # Sem regra nenhuma, pode: arquivo vazio, e página HTML servida no lugar do robots.txt.
    assert pode(resposta(b"")) and pode(resposta(b"<!doctype html><html><body>Entrar</body></html>"))
    # Maior que o teto de bytes: vale o que foi lido, e a proibição cortada no meio da linha continua proibindo.
    assert pode(resposta(LIBERA, tamanho=900_000, truncada=True))
    assert not pode(resposta(b"User-agent: *\nDisallow: /va", tamanho=900_000, truncada=True))
    assert not pode(resposta(PROIBE, truncada=True))


def test_segunda_leitura_so_acrescenta_proibicao():
    """O arquivo é lido como veio e como o site quis escrever, e vale a leitura mais dura, nos dois sentidos."""
    proibe = ler_robots(resposta(b"User-agent: *\nAllow: /\nCrawl-delay: 2\nRequest-rate: 5/1\n\n"
                                 b"User-agent: MotimNews/0.1.0\nDisallow: /privado\nCrawl-delay: 30\nRequest-rate: 1/10\n"))
    assert proibe.can_fetch("MotimNews", "https://exemplo.test/vagas")
    assert not proibe.can_fetch("MotimNews", "https://exemplo.test/privado/x")
    assert proibe.crawl_delay("MotimNews") == 30 and proibe.request_rate("MotimNews").seconds == 10
    # A regra escrita para este robô não pega os outros.
    assert proibe.can_fetch("OutroRobo", "https://exemplo.test/privado/x") and proibe.crawl_delay("OutroRobo") == 2
    # O grupo com a versão libera e o grupo de todos proíbe: a permissão dele não vale mais que a proibição lida.
    libera = ler_robots(resposta(b"User-agent: *\nDisallow: /\nCrawl-delay: 30\n\n"
                                 b"User-agent: MotimNews/0.1.0\nAllow: /\nCrawl-delay: 2\n"))
    assert not libera.can_fetch("MotimNews", "https://exemplo.test/vagas") and libera.crawl_delay("MotimNews") == 30
    # Para quem recebe, segue sendo o leitor padrão: as duas chaves que os robôs ligam nele continuam valendo.
    proibe.disallow_all = True
    assert not proibe.can_fetch("MotimNews", "https://exemplo.test/vagas")
    libera.allow_all = True
    assert libera.can_fetch("MotimNews", "https://exemplo.test/vagas")


def test_letra_invisivel_fora_do_valor_das_regras_nao_muda_a_leitura():
    """Comentário, Sitemap, nome de outro robô e caminho com acento ou em outro alfabeto: o arquivo segue lido."""
    corpo = ("# coment\u200bário\nUser-agent: Outro\u200bRobo\nDisallow: /\n\nUser-agent: *  # to\u200bdos\n"
             "Disallow: /privado\nDisallow: /promoção/\nDisallow: /новости/\n"
             "Sitemap: https://exemplo.test/ma\u200bpa.xml\n").encode()
    assert pode(resposta(corpo)) and pode(resposta(corpo), "/promo") and pode(resposta(corpo), "/нов")
    assert not pode(resposta(corpo), "/privado/x") and not pode(resposta(corpo), "/promoção/x")
    # Sem nada para limpar no arquivo, o que volta é o leitor padrão, como antes.
    assert type(ler_robots(resposta(BOM + PROIBE + "Disallow: /promoção/\n".encode()))) is RobotFileParser


@pytest.mark.skipif(sys.version_info < (3, 14), reason="o leitor padrão só segue a RFC 9309 do Python 3.14 em diante, o dos workflows")
@pytest.mark.parametrize("regras", [b"Disallow: /*/vagas", b"Disallow: /emp*", b"Allow: /\nDisallow: /empresa", b"\nDisallow: /"])
def test_no_python_dos_workflows_o_leitor_segue_a_rfc(regras):
    assert not pode(resposta(b"User-agent: *\n" + regras), "/empresa/vagas")


@pytest.mark.parametrize("workflow", ["s10-simulacao.yml", "s16-simulacao.yml"])
def test_workflow_que_le_robots_usa_o_python_que_segue_a_rfc(workflow):
    assert 'python-version: "3.14"' in (RAIZ / ".github/workflows" / workflow).read_text(encoding="utf-8")


# Os clientes: com o robots.txt em qualquer uma destas formas, só ele é pedido.
CASOS = {"com BOM": (BOM + PROIBE, None, "proibe"), "cortado no meio": (LIBERA, 5000, "ilegivel"),
         "com diretiva que o leitor padrão não vê": (b"User agent: *\nDisallow: /\n", None, "ilegivel"),
         "com a versão no nome do robô": (b"User-agent: MotimNews/0.1.0\nDisallow: /\n", None, "proibe"),
         "com letra invisível ao lado do *": ("User-agent: *\u200b\nDisallow: /\n".encode(), None, "proibe"),
         "com letra invisível ao lado da /": ("User-agent: *\nDisallow: /\u200b\n".encode(), None, "proibe"),
         "com Disallows": (b"User-agent: *\nDisallows: /\n", None, "ilegivel")}


@pytest.mark.parametrize("caso", CASOS)
def test_s10_nao_pede_o_feed(caso):
    corpo, tamanho, lido = CASOS[caso]
    t = TransporteFalso({"https://gazeta.example/robots.txt": resposta(corpo, tamanho=tamanho)})
    r = feeds.ClienteFeeds(t, contato="contato@motim.example", dormir=lambda s: None, agora=lambda: 0.0).ler("https://gazeta.example/feed/")
    assert r.desfecho == {"proibe": feeds.ROBOTS_PROIBE, "ilegivel": feeds.ERRO}[lido] and t.urls == ["https://gazeta.example/robots.txt"]


@pytest.mark.parametrize("caso", CASOS)
def test_leitura_de_paginas_nao_pede_a_pagina(caso):
    corpo, tamanho, lido = CASOS[caso]
    t = TransporteFalso({"https://alfa.example.com.br/robots.txt": resposta(corpo, tamanho=tamanho)})
    cliente = ClientePaginas(t, dormir=lambda s: None, agora=lambda: 0.0, intervalo_host=0, url_sobre=URL_SOBRE)
    r = cliente.ler("https://alfa.example.com.br/equipe/pessoa-inventada")
    assert r.desfecho == {"proibe": Desfecho.ROBOTS_PROIBE, "ilegivel": Desfecho.ERRO}[lido] and len(t.pedidos) == 1


@pytest.mark.parametrize("caso", CASOS)
def test_checagem_de_links_nao_pede_a_materia(caso):
    corpo, tamanho, lido = CASOS[caso]
    sites = SitesFalsos({"https://veiculo.test/robots.txt": resposta(corpo, tamanho=tamanho)})
    r = ClienteLinks(sites, contato="https://motim.example/robo", dormir=lambda s: None, agora=lambda: 1000.0).checar("https://veiculo.test/materia")
    assert r.resultado == {"proibe": "robots_proibe", "ilegivel": "nao_pedida"}[lido] and sites.urls() == ["https://veiculo.test/robots.txt"]
    assert lido == "proibe" or "robots.txt ilegível" in r.detalhe


def test_os_tres_clientes_continuam_lendo_com_o_robots_bem_escrito():
    """O controle dos testes acima: com o mesmo arranjo e um robots.txt que libera, o segundo pedido sai."""
    livre = BOM + LIBERA
    t = TransporteFalso({"https://gazeta.example/robots.txt": resposta(livre, tamanho=len(livre)),
                         "https://gazeta.example/feed/": RespostaPagina(200, "https://gazeta.example/feed/", {}, b"<rss/>")})
    assert feeds.ClienteFeeds(t, contato="contato@motim.example", dormir=lambda s: None, agora=lambda: 0.0).ler("https://gazeta.example/feed/").desfecho == feeds.LIDA
    url = "https://alfa.example.com.br/equipe/pessoa-inventada"
    t = TransporteFalso({"https://alfa.example.com.br/robots.txt": resposta(livre, tamanho=len(livre)),
                         url: RespostaPagina(200, url, HTML, b"<html><body><h1>Pessoa Inventada</h1></body></html>")})
    assert ClientePaginas(t, dormir=lambda s: None, agora=lambda: 0.0, intervalo_host=0, url_sobre=URL_SOBRE).ler(url).desfecho == Desfecho.LIDA
    materia = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": resposta(livre, tamanho=len(livre)), materia: pagina(materia)})
    assert ClienteLinks(sites, contato="https://motim.example/robo", dormir=lambda s: None, agora=lambda: 1000.0).checar(materia).resultado == "viva"


def test_os_tres_clientes_leem_o_que_o_grupo_com_a_versao_do_robo_nao_proibe():
    """O controle do nome com versão: só o caminho proibido deixa de ser pedido, e a espera do grupo passa a valer."""
    regras = b"User-agent: MotimNews/0.1.0\nCrawl-delay: 97\nDisallow: /privado\n"
    esperas: list[float] = []
    t = TransporteFalso({"https://gazeta.example/robots.txt": resposta(regras),
                         "https://gazeta.example/feed/": RespostaPagina(200, "https://gazeta.example/feed/", {}, b"<rss/>")})
    cliente = feeds.ClienteFeeds(t, contato="contato@motim.example", dormir=esperas.append, agora=lambda: 0.0)
    assert cliente.ler("https://gazeta.example/feed/").desfecho == feeds.LIDA and esperas == [97.0]
    assert cliente.ler("https://gazeta.example/privado/feed/").desfecho == feeds.ROBOTS_PROIBE and len(t.urls) == 2
    url, esperas = "https://alfa.example.com.br/equipe/pessoa-inventada", []
    t = TransporteFalso({"https://alfa.example.com.br/robots.txt": resposta(regras),
                         url: RespostaPagina(200, url, HTML, b"<html><body><h1>Pessoa Inventada</h1></body></html>")})
    paginas = ClientePaginas(t, dormir=esperas.append, agora=lambda: 0.0, intervalo_host=0, url_sobre=URL_SOBRE)
    assert paginas.ler(url).desfecho == Desfecho.LIDA and esperas == [97.0]
    assert paginas.ler("https://alfa.example.com.br/privado/x").desfecho == Desfecho.ROBOTS_PROIBE and len(t.pedidos) == 2
    materia, esperas = "https://veiculo.test/materia", []
    sites = SitesFalsos({"https://veiculo.test/robots.txt": resposta(regras), materia: pagina(materia)})
    links = ClienteLinks(sites, contato="https://motim.example/robo", dormir=esperas.append, agora=lambda: 1000.0)
    assert links.checar(materia).resultado == "viva" and esperas == [97.0]
    assert links.checar("https://veiculo.test/privado/x").resultado == "robots_proibe" and len(sites.urls()) == 2
