"""Checagem de link vivo (MOT-430), contra sites falsos e o PostgREST falso. Sem rede."""

from __future__ import annotations

import hashlib
import io
import re
from datetime import datetime, timezone
from pathlib import Path

import pytest

from clipping_falso import (AMBIENTE, CHAVE, FalhaRede, PostgrestFalso, SitesFalsos, pagina, redireciona, robots)
from motim_crawler.clipping import checagem
from motim_crawler.clipping.__main__ import main
from motim_crawler.clipping.api import ClienteApi
from motim_crawler.clipping.checagem import ClienteLinks
from motim_crawler.paginas.transporte import RespostaPagina
from motim_crawler.relogio import relogio_fixo

RAIZ = Path(__file__).resolve().parents[1]
MIGRACAO = next((RAIZ / "banco_central/migracoes").rglob("*_saas_clipping_1_materias_e_checagens.sql"))
CONTATO = "https://motim.example/robo"
MOMENTO = datetime(2026, 12, 17, 12, 0, 0, tzinfo=timezone.utc)


class Tempo:
    """Relógio monotônico falso: dormir avança o tempo, e cada espera fica registrada."""

    def __init__(self) -> None:
        self.agora = 1000.0
        self.esperas: list[float] = []

    def dormir(self, segundos: float) -> None:
        self.esperas.append(segundos)
        self.agora += segundos

    def __call__(self) -> float:
        return self.agora


def _cliente(sites: SitesFalsos, tempo: Tempo | None = None, **kwargs) -> ClienteLinks:
    tempo = tempo or Tempo()
    return ClienteLinks(sites, contato=CONTATO, dormir=tempo.dormir, agora=tempo, **kwargs)


# --- resultados -----------------------------------------------------------------------------------------------------

def test_viva_com_titulo_e_hash():
    url = "https://veiculo.test/materia"
    resposta = pagina(url, "Título &amp; subtítulo\n  da matéria")
    sites = SitesFalsos({url: resposta})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.status_http, r.url_final) == ("viva", 200, url)
    assert r.titulo_lido == "Título & subtítulo da matéria"
    assert r.hash_conteudo == hashlib.sha256(resposta.corpo).hexdigest()
    assert sites.urls() == ["https://veiculo.test/robots.txt", url]


def test_pedido_se_identifica_e_nao_se_disfarca():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({url: pagina(url)})
    _cliente(sites).checar(url)
    for pedido in sites.pedidos:
        assert pedido.cabecalhos["User-Agent"].startswith("MotimNews/")
        assert f"+{CONTATO};" in pedido.cabecalhos["User-Agent"]
        assert {k.lower() for k in pedido.cabecalhos} == {"user-agent", "accept"}
        assert pedido.timeout > 0 and pedido.max_bytes > 0


@pytest.mark.parametrize("contato", ["", "com espaço", "a(b)", "x;y"])
def test_contato_invalido_nao_cria_cliente(contato):
    with pytest.raises(ValueError):
        ClienteLinks(SitesFalsos(), contato=contato)


def test_redirecionamento_para_a_mesma_pagina_e_viva():
    url = "http://www.veiculo.test/materia/"
    final = "https://veiculo.test/materia"
    sites = SitesFalsos({url: redireciona(url, final), final: pagina(final)})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.url_final) == ("viva", final)
    # o host do destino é outro (sem www): o robots.txt dele é lido antes
    assert sites.urls() == ["http://www.veiculo.test/robots.txt", url, "https://veiculo.test/robots.txt", final]


def test_redirecionamento_para_outra_pagina():
    url = "https://veiculo.test/materia-velha"
    sites = SitesFalsos({url: redireciona(url, "/materia-nova"),
                         "https://veiculo.test/materia-nova": pagina("https://veiculo.test/materia-nova")})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.url_final) == ("redirecionada", "https://veiculo.test/materia-nova")


def test_redirecionamento_para_a_pagina_inicial():
    url = "https://veiculo.test/2021/materia"
    sites = SitesFalsos({url: redireciona(url, "https://veiculo.test/", 302),
                         "https://veiculo.test/": pagina("https://veiculo.test/", "Capa")})
    assert _cliente(sites).checar(url).resultado == "inicio"


@pytest.mark.parametrize("status, resultado", [(404, "nao_encontrada"), (410, "nao_encontrada"), (500, "erro_http"),
                                               (204, "erro_http"), (401, "erro_http")])
def test_status_de_erro(status, resultado):
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: pagina(url, status=status)})).checar(url)
    assert (r.resultado, r.status_http, r.url_final, r.hash_conteudo) == (resultado, status, None, None)


def test_redirecionamento_sem_destino_e_erro_http():
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: redireciona(url, None)})).checar(url)
    assert (r.resultado, r.status_http) == ("erro_http", 301)


def test_redirecionamentos_demais():
    respostas = {f"https://veiculo.test/{i}": redireciona(f"https://veiculo.test/{i}", f"/{i + 1}") for i in range(10)}
    sites = SitesFalsos(respostas)
    r = _cliente(sites).checar("https://veiculo.test/0")
    assert r.resultado == "redirecionamentos_demais"
    assert len([u for u in sites.urls() if not u.endswith("robots.txt")]) == checagem.MAX_REDIRECIONAMENTOS + 1


def test_redirecionamento_para_outro_esquema_nao_e_pedido():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({url: redireciona(url, "ftp://veiculo.test/arquivo")})
    r = _cliente(sites).checar(url)
    assert r.resultado == "nao_pedida" and sites.urls()[-1] == url


def test_falha_de_rede():
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: FalhaRede("TimeoutError")})).checar(url)
    assert (r.resultado, r.detalhe) == ("erro_rede", "falha de rede: TimeoutError")


def test_fragmento_nao_vai_ao_servidor():
    sites = SitesFalsos({"https://veiculo.test/materia": pagina("https://veiculo.test/materia")})
    assert _cliente(sites).checar("https://veiculo.test/materia#comentarios").resultado == "viva"
    assert "#" not in "".join(sites.urls())


def test_pagina_truncada_avisa():
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: pagina(url, truncada=True)})).checar(url)
    assert r.resultado == "viva" and "teto de bytes" in r.detalhe


def test_titulo_em_latin1_e_pagina_que_nao_e_html():
    url = "https://veiculo.test/materia"
    corpo = "<title>Ação</title>".encode("latin-1")
    r = _cliente(SitesFalsos({url: pagina(url, corpo=corpo, cabecalhos={"Content-Type": "text/html; charset=iso-8859-1"})})).checar(url)
    assert r.titulo_lido == "Ação"
    pdf = "https://veiculo.test/arquivo.pdf"
    r = _cliente(SitesFalsos({pdf: pagina(pdf, corpo=b"<title>x</title>", cabecalhos={"Content-Type": "application/pdf"})})).checar(pdf)
    assert r.resultado == "viva" and r.titulo_lido is None


def test_titulo_sem_controle_e_com_teto():
    url = "https://veiculo.test/materia"
    corpo = ("<title>a\x00b" + "c" * 2000 + "</title>").encode()
    r = _cliente(SitesFalsos({url: pagina(url, corpo=corpo)})).checar(url)
    assert "\x00" not in r.titulo_lido and len(r.titulo_lido) == 1000


# --- robots.txt, bloqueio e tetos -----------------------------------------------------------------------------------

def test_robots_proibe_e_a_pagina_nao_e_pedida():
    url = "https://veiculo.test/privado/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"User-agent: *\nDisallow: /privado/\n")})
    assert _cliente(sites).checar(url).resultado == "robots_proibe"
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_robots_proibe_so_o_motimnews():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"User-agent: MotimNews\nDisallow: /\n")})
    assert _cliente(sites).checar(url).resultado == "robots_proibe"


@pytest.mark.parametrize("resposta", [robots("", b"", 500), redireciona("", "https://outro.test/robots.txt"),
                                      FalhaRede("URLError")])
def test_robots_ilegivel_nao_pede(resposta):
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": resposta})
    r = _cliente(sites).checar(url)
    assert r.resultado == "nao_pedida" and "robots.txt ilegível" in r.detalhe
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_robots_404_libera():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"", 404), url: pagina(url)})
    assert _cliente(sites).checar(url).resultado == "viva"


@pytest.mark.parametrize("status", [403, 429])
def test_bloqueio_desliga_o_host_na_rodada(status):
    a, b = "https://veiculo.test/a", "https://veiculo.test/b"
    sites = SitesFalsos({a: pagina(a, status=status), b: pagina(b)})
    cliente = _cliente(sites)
    r = cliente.checar(a)
    assert (r.resultado, r.status_http) == ("bloqueada", status)
    r = cliente.checar(b)
    assert r.resultado == "nao_pedida" and "host desligado" in r.detalhe
    assert b not in sites.urls()


@pytest.mark.parametrize("status", [403, 429])
def test_bloqueio_no_robots_desliga_o_host(status):
    a = "https://veiculo.test/a"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"", status)})
    r = _cliente(sites).checar(a)
    assert (r.resultado, r.status_http) == ("bloqueada", status)
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_redirecionamento_para_host_que_o_robots_proibe():
    url = "https://veiculo.test/materia"
    destino = "https://outro.test/materia"
    sites = SitesFalsos({url: redireciona(url, destino),
                         "https://outro.test/robots.txt": robots("", b"User-agent: *\nDisallow: /\n")})
    assert _cliente(sites).checar(url).resultado == "robots_proibe"
    assert destino not in sites.urls()


def test_teto_de_pedidos_da_rodada():
    a, b = "https://um.test/a", "https://dois.test/b"
    sites = SitesFalsos({a: pagina(a), b: pagina(b)})
    cliente = _cliente(sites, teto_pedidos=3)
    assert cliente.checar(a).resultado == "viva"
    r = cliente.checar(b)
    assert r.resultado == "nao_pedida" and "teto" in r.detalhe
    assert cliente.pedidos == 2


def test_ritmo_por_host_e_geral():
    a, b, c = "https://veiculo.test/a", "https://veiculo.test/b", "https://outro.test/c"
    sites = SitesFalsos({a: pagina(a), b: pagina(b), c: pagina(c)})
    tempo = Tempo()
    cliente = _cliente(sites, tempo)
    cliente.checar(a)
    cliente.checar(b)
    # o intervalo por host conta desde o pedido anterior ao mesmo host, o do robots.txt incluído
    assert tempo.esperas[0] == pytest.approx(checagem.INTERVALO_MINIMO_HOST_SEGUNDOS)
    assert tempo.esperas[1] == pytest.approx(checagem.INTERVALO_MINIMO_HOST_SEGUNDOS)
    cliente.checar(c)
    assert tempo.esperas[2] == pytest.approx(checagem.INTERVALO_MINIMO_GERAL_SEGUNDOS)


def test_crawl_delay_maior_vale_e_tem_teto():
    a, b = "https://veiculo.test/a", "https://veiculo.test/b"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"User-agent: *\nCrawl-delay: 30\n"),
                         a: pagina(a), b: pagina(b)})
    tempo = Tempo()
    cliente = _cliente(sites, tempo)
    cliente.checar(a)
    cliente.checar(b)
    assert max(tempo.esperas) == pytest.approx(30)
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"User-agent: *\nCrawl-delay: 99999\n"),
                         a: pagina(a), b: pagina(b)})
    tempo = Tempo()
    cliente = _cliente(sites, tempo)
    cliente.checar(a)
    cliente.checar(b)
    assert max(tempo.esperas) == pytest.approx(checagem.CRAWL_DELAY_MAXIMO_SEGUNDOS)


def test_alternar_hosts():
    links = [(1, "https://a.test/1"), (2, "https://a.test/2"), (3, "https://a.test/3"), (4, "https://b.test/1"),
             (5, "https://c.test/1"), (6, "https://b.test/2")]
    assert [i for i, _ in checagem.alternar_hosts(links)] == [1, 4, 5, 2, 6, 3]


# --- o que vai ao banco ---------------------------------------------------------------------------------------------

def test_resultados_iguais_ao_check_da_migracao():
    sql = MIGRACAO.read_text(encoding="utf-8")
    bloco = re.search(r"constraint checagens_resultado check \(resultado in \((.*?)\)\)", sql, re.DOTALL).group(1)
    assert tuple(re.findall(r"'([a-z_]+)'", bloco)) == checagem.RESULTADOS


def test_robo_passa_no_check_da_migracao():
    assert re.fullmatch(r"[A-Za-z]+/[0-9][0-9A-Za-z.+-]*", checagem.ROBO)


def _materias(falso: PostgrestFalso, urls: list[str], marca: str = "acme") -> list[int]:
    falso.tabelas["veiculos"].append({"id": 900, "nome": "Veículo de teste"})
    ids = []
    for i, url in enumerate(urls, 1):
        falso.tabelas["materias"].append({"id": i, "marca": marca, "veiculo_id": 900, "url_original": url,
                                          "url_canonica": url, "excluida_em": None})
        ids.append(i)
    return ids


def test_rodar_grava_cada_checagem():
    falso = PostgrestFalso()
    urls = ["https://um.test/a", "https://um.test/b", "https://dois.test/c"]
    _materias(falso, urls)
    sites = SitesFalsos({urls[0]: pagina(urls[0]), urls[1]: pagina(urls[1], status=404),
                         urls[2]: redireciona(urls[2], "https://dois.test/")})
    sites.respostas["https://dois.test/"] = pagina("https://dois.test/")
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    tempo = Tempo()
    cliente = ClienteLinks(sites, contato=CONTATO, dormir=tempo.dormir, agora=tempo)
    contagem = checagem.rodar(api, cliente, checagem.links_da_marca(api, "acme"), relogio_fixo(MOMENTO), io.StringIO(),
                              gravar_a_cada=2)
    assert contagem == {"viva": 1, "nao_encontrada": 1, "inicio": 1}
    gravadas = falso.tabelas["checagens"]
    assert sorted(g["materia_id"] for g in gravadas) == [1, 2, 3]
    assert len({g["checada_em"] for g in gravadas}) == 3
    assert all(g["robo"] == checagem.ROBO for g in gravadas)
    assert falso.posts("checagens") == 2
    viva = next(g for g in gravadas if g["materia_id"] == 1)
    assert viva["status_http"] == 200 and re.fullmatch(r"[0-9a-f]{64}", viva["hash_conteudo"])
    assert set(viva) >= {"materia_id", "checada_em", "resultado", "status_http", "url_final", "titulo_lido",
                         "hash_conteudo", "detalhe", "robo"}


def test_links_da_marca_ignora_excluida_e_outra_marca():
    falso = PostgrestFalso()
    _materias(falso, ["https://um.test/a", "https://um.test/b"])
    falso.tabelas["materias"][1]["excluida_em"] = "2026-12-01T00:00:00+00:00"
    falso.tabelas["materias"].append({"id": 50, "marca": "outra", "veiculo_id": 900, "url_original": "https://x.test/",
                                      "url_canonica": "https://x.test", "excluida_em": None})
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    assert checagem.links_da_marca(api, "acme") == [(1, "https://um.test/a")]


# --- linha de comando -----------------------------------------------------------------------------------------------

def _rodar(argv, falso, sites):
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(argv, transporte=falso, transporte_links=sites, ambiente=AMBIENTE, saida=saida, erro=erro,
                  dormir=lambda s: None, relogio=relogio_fixo(MOMENTO))
    return codigo, saida.getvalue(), erro.getvalue()


def test_sem_abrir_e_simulacao_sem_abrir_link():
    falso = PostgrestFalso()
    _materias(falso, ["https://um.test/a", "https://um.test/b", "https://dois.test/c"])
    sites = SitesFalsos()
    codigo, saida, erro = _rodar(["checar", "--marca", "acme"], falso, sites)
    assert codigo == 0 and sites.pedidos == [] and falso.posts("checagens") == 0
    assert "simulação: 3 links da marca acme seriam abertos, em 2 hosts" in saida


def test_abrir_pede_contato():
    sites = SitesFalsos()
    codigo, _, erro = _rodar(["checar", "--marca", "acme", "--abrir"], PostgrestFalso(), sites)
    assert codigo == 2 and "--contato" in erro and sites.pedidos == []


def test_abrir_com_limite_grava_e_resume():
    falso = PostgrestFalso()
    urls = ["https://um.test/a", "https://um.test/b", "https://dois.test/c"]
    _materias(falso, urls)
    sites = SitesFalsos({u: pagina(u) for u in urls})
    codigo, saida, erro = _rodar(["checar", "--marca", "acme", "--abrir", "--contato", CONTATO, "--limite", "2"],
                                 falso, sites)
    assert codigo == 0, erro
    assert len(falso.tabelas["checagens"]) == 2 and "https://dois.test/c" not in sites.urls()
    assert "checagem: 2 links em 1 hosts; viva 2;" in saida
    assert CHAVE not in saida + erro


@pytest.mark.parametrize("argv", [["checar", "--marca", "acme", "--limite", "0"], ["checar", "--marca", "Acme"],
                                  ["checar"], ["nada"]])
def test_argumento_ruim_sai_2(argv):
    sites = SitesFalsos()
    codigo, _, _ = _rodar(argv, PostgrestFalso(), sites)
    assert codigo == 2 and sites.pedidos == []
