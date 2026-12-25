"""A leitura do robots.txt, uma só para os robôs (MOT-579): o que o leitor padrão leria como permissão não vale.

Só dado inventado. Em cada forma de ``PROIBIDAS`` o site proíbe tudo e o ``urllib.robotparser``, sozinho, responde
que pode ou cai com erro. Medido no Python 3.14.5, com as 18 formas: responde que pode em 15, cai em 2 (os dois
valores com dígito que não é número) e proíbe em 1, a do endereço, que só derruba o leitor do 3.12.
"""

from __future__ import annotations

import gzip
import sys
from pathlib import Path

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


@pytest.mark.skipif(sys.version_info < (3, 14), reason="o leitor padrão só segue a RFC 9309 do Python 3.14 em diante, o dos workflows")
@pytest.mark.parametrize("regras", [b"Disallow: /*/vagas", b"Disallow: /emp*", b"Allow: /\nDisallow: /empresa", b"\nDisallow: /"])
def test_no_python_dos_workflows_o_leitor_segue_a_rfc(regras):
    assert not pode(resposta(b"User-agent: *\n" + regras), "/empresa/vagas")


@pytest.mark.parametrize("workflow", ["s10-simulacao.yml", "s16-simulacao.yml"])
def test_workflow_que_le_robots_usa_o_python_que_segue_a_rfc(workflow):
    assert 'python-version: "3.14"' in (RAIZ / ".github/workflows" / workflow).read_text(encoding="utf-8")


# Os clientes: com o robots.txt em qualquer uma destas formas, só ele é pedido.
CASOS = {"com BOM": (BOM + PROIBE, None, "proibe"), "cortado no meio": (LIBERA, 5000, "ilegivel"),
         "com diretiva que o leitor padrão não vê": (b"User agent: *\nDisallow: /\n", None, "ilegivel")}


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
