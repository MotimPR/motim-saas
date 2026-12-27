"""GET simples da página fora do LinkedIn: conduta, extrator e bloco do nome."""

import json

import pytest

from motim_crawler.paginas.cliente import (
    CRAWL_DELAY_MAXIMO_SEGUNDOS,
    NOME_ROBO,
    ClientePaginas,
    Desfecho,
    host_e_linkedin,
    user_agent,
)
from motim_crawler.paginas.config import ErroConfigPaginas
from motim_crawler.paginas.extrator import bloco_do_nome, extrair, pessoa_do_nome
from motim_crawler.paginas.transporte import FalhaRede
from paginas_falsas import URL_SOBRE, TransporteFalso

URL = "https://alfa.example.com.br/equipe/ana-exemplo"
NOME = "Ana Exemplo"


def cliente(transporte, **kw):
    kw.setdefault("intervalo_host", 0)
    kw.setdefault("url_sobre", URL_SOBRE)
    return ClientePaginas(transporte, dormir=lambda s: None, agora=lambda: 0.0, **kw)


def jsonld(dados) -> str:
    return f'<script type="application/ld+json">{json.dumps(dados, ensure_ascii=False)}</script>'


BIO = (
    "<html><head><title>Equipe</title>{jsonld}</head><body>"
    "<h1>Ana Exemplo</h1><p>Diretora Jurídica da Alfa.</p>"
    "<p>Bacharel em Direito pela Universidade de São Paulo (1998).</p></body></html>"
)


def transporte_com_bio(**kw):
    t = TransporteFalso()
    t.robots("alfa.example.com.br")
    t.pagina(URL, BIO.format(jsonld=kw.pop("jsonld", "")), **kw)
    return t


# host e conduta

@pytest.mark.parametrize("host, linkedin", [
    ("linkedin.com", True), ("www.linkedin.com", True), ("br.linkedin.com", True), ("lnkd.in", True),
    ("LinkedIn.com.", True), ("linkedin.com.exemplo.net", False), ("notlinkedin.com", False),
    ("exemplo.com", False),
])
def test_host_do_linkedin_por_sufixo_exato(host, linkedin):
    assert host_e_linkedin(host) is linkedin


@pytest.mark.parametrize("url", [
    "https://br.linkedin.com/in/ana-exemplo",
    "http://www.linkedin.com/pub/ana",
    "https://lnkd.in/abc",
])
def test_linkedin_e_recusado_sem_nenhum_pedido(url):
    t = TransporteFalso()
    r = cliente(t).ler(url)
    assert r.desfecho == Desfecho.RECUSADA and t.pedidos == []


def test_esquema_que_nao_e_http_e_recusado():
    t = TransporteFalso()
    assert cliente(t).ler("ftp://alfa.example.com/x").desfecho == Desfecho.RECUSADA
    assert t.pedidos == []


def test_le_a_pagina_com_user_agent_timeout_e_teto_de_bytes():
    t = transporte_com_bio()
    c = cliente(t, timeout=7.5, teto_bytes_pagina=12345)
    r = c.ler(URL)
    assert r.desfecho == Desfecho.LIDA
    assert t.urls == ["https://alfa.example.com.br/robots.txt", URL]
    for pedido in t.pedidos:
        assert pedido.cabecalhos["User-Agent"] == c.user_agent == user_agent(URL_SOBRE)
        assert pedido.timeout == 7.5 and pedido.max_bytes == 12345
    ua = c.user_agent
    assert NOME_ROBO in ua and "Motim" in ua and "Mozilla" not in ua and "@" not in ua
    # Decisão 28: o User-Agent leva a URL da página da Motim sobre o crawler.
    assert f"(+{URL_SOBRE};" in ua
    assert (c.pedidos, c.paginas) == (2, 1) and c.bytes_lidos > 0


def test_robots_que_proibe_nao_pede_a_pagina():
    t = TransporteFalso()
    t.robots("alfa.example.com.br", "User-agent: MotimNews\nDisallow: /equipe/\n")
    r = cliente(t).ler(URL)
    assert r.desfecho == Desfecho.ROBOTS_PROIBE
    assert t.urls == ["https://alfa.example.com.br/robots.txt"]


def test_robots_que_proibe_todos_tambem_vale_para_nos():
    t = TransporteFalso()
    t.robots("alfa.example.com.br", "User-agent: *\nDisallow: /\n")
    assert cliente(t).ler(URL).desfecho == Desfecho.ROBOTS_PROIBE


def test_robots_lido_uma_vez_por_host():
    t = transporte_com_bio()
    t.pagina("https://alfa.example.com.br/equipe/outra", "<p>x</p>")
    c = cliente(t)
    c.ler(URL)
    c.ler("https://alfa.example.com.br/equipe/outra")
    assert t.urls.count("https://alfa.example.com.br/robots.txt") == 1


@pytest.mark.parametrize("status, desfecho", [(404, Desfecho.LIDA), (403, Desfecho.ROBOTS_PROIBE),
                                              (401, Desfecho.ROBOTS_PROIBE), (500, Desfecho.ERRO),
                                              (301, Desfecho.ERRO)])
def test_robots_por_status(status, desfecho):
    t = transporte_com_bio()
    t.robots("alfa.example.com.br", "", status=status)
    assert cliente(t).ler(URL).desfecho == desfecho


def test_robots_com_falha_de_rede_nao_pede_a_pagina():
    t = TransporteFalso({"https://alfa.example.com.br/robots.txt": FalhaRede("TimeoutError")})
    r = cliente(t).ler(URL)
    assert r.desfecho == Desfecho.ERRO and len(t.pedidos) == 1


def test_crawl_delay_do_robots_vira_intervalo_do_host():
    t = transporte_com_bio()
    t.robots("alfa.example.com.br", "User-agent: *\nCrawl-delay: 5\nAllow: /\n")
    t.pagina("https://alfa.example.com.br/b", "<p>x</p>")
    esperas = []
    c = ClientePaginas(t, url_sobre=URL_SOBRE, intervalo_host=1, dormir=esperas.append, agora=lambda: 100.0)
    c.ler(URL)
    c.ler("https://alfa.example.com.br/b")
    assert esperas == [5.0, 5.0]


@pytest.mark.parametrize("intervalo, espera", [(1, CRAWL_DELAY_MAXIMO_SEGUNDOS), (300, 300)])
def test_a_espera_do_robots_tem_o_mesmo_limite_dos_outros_robos(intervalo, espera):
    t = transporte_com_bio()
    t.robots("alfa.example.com.br", "User-agent: *\nCrawl-delay: 99999\nAllow: /\n")
    t.pagina("https://alfa.example.com.br/b", "<p>x</p>")
    esperas = []
    c = ClientePaginas(t, url_sobre=URL_SOBRE, intervalo_host=intervalo, dormir=esperas.append, agora=lambda: 100.0)
    assert [c.ler(u).desfecho for u in (URL, "https://alfa.example.com.br/b")] == [Desfecho.LIDA] * 2
    assert esperas == [espera] * 2


@pytest.mark.parametrize("status", [403, 429])
def test_primeiro_403_ou_429_para_a_fonte_na_rodada(status):
    t = transporte_com_bio(status=status)
    t.robots("beta.example.org")
    t.pagina("https://beta.example.org/bio", BIO.format(jsonld=""))
    c = cliente(t)
    r = c.ler(URL)
    assert r.desfecho == Desfecho.BLOQUEADA and r.http_status == status
    assert c.desligada == f"http {status}"
    # Outro domínio, mesma rodada: nem pede.
    pedidos_antes = len(t.pedidos)
    seguinte = c.ler("https://beta.example.org/bio")
    assert seguinte.desfecho == Desfecho.FONTE_DESLIGADA and len(t.pedidos) == pedidos_antes


def test_429_no_robots_tambem_para_a_fonte():
    t = TransporteFalso()
    t.robots("alfa.example.com.br", "", status=429)
    c = cliente(t)
    assert c.ler(URL).desfecho == Desfecho.BLOQUEADA and c.desligada


@pytest.mark.parametrize("html", [
    "<html><body><h1>Just a moment...</h1><p>Checking your browser</p></body></html>",
    "<html><body><div class='g-recaptcha'></div><p>Confirme</p></body></html>",
    "<html><body><p>Por favor, ative o JavaScript para continuar.</p></body></html>",
])
def test_pagina_de_bloqueio_com_200_e_bloqueio(html):
    t = TransporteFalso()
    t.robots("alfa.example.com.br")
    t.pagina(URL, html)
    c = cliente(t)
    assert c.ler(URL).desfecho == Desfecho.BLOQUEADA and c.desligada


def test_404_e_cargo_a_reverificar_nunca_descarte():
    t = transporte_com_bio(status=404)
    r = cliente(t).ler(URL)
    assert r.desfecho == Desfecho.NAO_ENCONTRADA and r.detalhe == "cargo a reverificar"


def test_3xx_nao_e_seguido():
    t = transporte_com_bio(status=301)
    assert cliente(t).ler(URL).desfecho == Desfecho.REDIRECIONADA
    assert len(t.pedidos) == 2


@pytest.mark.parametrize("final", ["https://outro.example.net/ana", "https://alfa.example.com.br/"])
def test_redirecionada_para_outro_dominio_ou_raiz_e_inconclusiva(final):
    t = transporte_com_bio(url_final=final)
    r = cliente(t).ler(URL)
    assert r.desfecho == Desfecho.REDIRECIONADA and r.conteudo is None


def test_conteudo_que_nao_e_html_e_erro():
    t = transporte_com_bio(cabecalhos={"Content-Type": "application/pdf"})
    assert cliente(t).ler(URL).desfecho == Desfecho.ERRO


def test_falha_de_rede_e_erro_e_nao_desliga():
    t = TransporteFalso({URL: FalhaRede("TimeoutError")})
    t.robots("alfa.example.com.br")
    c = cliente(t)
    assert c.ler(URL).desfecho == Desfecho.ERRO and c.desligada is None


def test_teto_de_paginas_da_rodada():
    t = transporte_com_bio()
    t.pagina("https://alfa.example.com.br/b", "<p>x</p>")
    c = cliente(t, teto_paginas=1)
    assert c.ler(URL).desfecho == Desfecho.LIDA
    assert c.ler("https://alfa.example.com.br/b").desfecho == Desfecho.TETO


def test_teto_de_bytes_da_rodada():
    t = transporte_com_bio()
    t.robots("beta.example.org")
    c = cliente(t, teto_bytes=10)
    c.ler(URL)
    assert c.ler("https://beta.example.org/x").desfecho == Desfecho.TETO


def test_teto_por_host():
    t = transporte_com_bio()
    t.pagina("https://alfa.example.com.br/b", "<p>x</p>")
    c = cliente(t, teto_por_host=1)
    c.ler(URL)
    assert c.ler("https://alfa.example.com.br/b").desfecho == Desfecho.TETO


def test_transporte_de_producao_e_barrado_nos_testes():
    from motim_crawler.paginas.transporte import Requisicao, transporte_urllib
    with pytest.raises(AssertionError, match="urllib real"):
        transporte_urllib(Requisicao(URL, {}, 1.0, 10))


# JSON-LD

PESSOA = {"@context": "https://schema.org", "@type": "Person", "name": "Ana Exemplo",
          "alumniOf": {"@type": "CollegeOrUniversity", "name": "Faculdade de Direito da USP"},
          "jobTitle": "Diretora Jurídica", "worksFor": {"@type": "Organization", "name": "Alfa S.A."}}


def test_jsonld_person_sai_antes_de_limpar_o_html():
    t = transporte_com_bio(jsonld=jsonld(PESSOA))
    r = cliente(t).ler(URL)
    assert r.confia_jsonld
    p = pessoa_do_nome(r.conteudo, NOME)
    assert p.alumni == ("Faculdade de Direito da USP",)
    assert p.cargos == ("Diretora Jurídica",) and p.empregadores == ("Alfa S.A.",)
    # O script não vaza para o texto limpo.
    assert "schema.org" not in r.conteudo.texto()


def test_jsonld_com_redirect_no_mesmo_host_nao_e_confiavel():
    t = transporte_com_bio(jsonld=jsonld(PESSOA), url_final="https://alfa.example.com.br/equipe/ana-exemplo-2")
    r = cliente(t).ler(URL)
    assert r.desfecho == Desfecho.LIDA and r.redirecionada
    assert not r.confia_jsonld


def test_jsonld_aninhado_em_graph_tipo_em_lista_e_entidade_html():
    dados = {"@graph": [
        {"@type": "WebPage", "mainEntity": {"@type": ["Person", "Thing"], "name": "Ana Exemplo",
                                            "alumniOf": ["Universidade de São Paulo"]}},
        {"@type": "&#80;erson", "name": "Bruno Outro", "alumniOf": "PUC-SP"},
    ]}
    conteudo = extrair(jsonld(dados))
    assert [p.nome for p in conteudo.pessoas_jsonld] == ["Ana Exemplo", "Bruno Outro"]
    assert pessoa_do_nome(conteudo, NOME).alumni == ("Universidade de São Paulo",)


def test_jsonld_com_caractere_de_controle_e_tolerado():
    bloco = '<script type="application/ld+json">{"@type": "Person", "name": "Ana\tExemplo"}</script>'
    assert extrair(bloco).pessoas_jsonld[0].nome == "Ana\tExemplo"


def test_jsonld_lixo_invalida_o_jsonld_da_pagina():
    html = jsonld(PESSOA) + '<script type="application/ld+json">{nao e json</script><p>texto</p>'
    conteudo = extrair(html)
    assert conteudo.jsonld_invalido and conteudo.pessoas_jsonld == ()
    assert "texto" in conteudo.texto()


# bloco do nome

EQUIPE = (
    "<html><body><h1>Nossa equipe</h1>"
    "<h3>Bruno Outro</h3><p>Sócio. Bacharel em Direito pela Universidade de São Paulo.</p>"
    "<h3>Ana Exemplo</h3><p>Diretora. Graduada em Administração pela FGV.</p>"
    "<h3>Carla Terceira</h3><p>Direito pela USP.</p></body></html>"
)


def test_pagina_com_varias_pessoas_so_vale_o_bloco_do_nome():
    bloco = bloco_do_nome(extrair(EQUIPE), NOME)
    assert bloco == "Ana Exemplo\nDiretora. Graduada em Administração pela FGV."
    assert "Universidade de São Paulo" not in bloco and "USP" not in bloco


def test_bio_unica_pega_a_secao_inteira_do_titulo():
    bloco = bloco_do_nome(extrair(BIO.format(jsonld="")), NOME)
    assert "Universidade de São Paulo" in bloco and "Diretora Jurídica" in bloco


def test_nome_so_num_paragrafo_pega_so_o_paragrafo():
    html = "<p>Ana Exemplo é diretora da Alfa, formada em Direito pela USP.</p><p>Bruno: Direito pela USP.</p>"
    assert bloco_do_nome(extrair(html), NOME) == "Ana Exemplo é diretora da Alfa, formada em Direito pela USP."


def test_nome_ausente_nao_tem_bloco():
    assert bloco_do_nome(extrair(EQUIPE), "Diana Ausente") is None



@pytest.mark.parametrize("url", ["a definir", "", "http://motim.example/crawler", "https://", "mailto:x@motim.example",
                                 "https://alguem@motim.example/crawler", "https://motim.example/crawler sobre"])
def test_sem_url_https_valida_o_cliente_nem_nasce(url):
    with pytest.raises(ErroConfigPaginas):
        ClientePaginas(TransporteFalso(), url_sobre=url)
