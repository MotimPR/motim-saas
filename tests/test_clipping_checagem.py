"""Checagem de link vivo (MOT-430), contra sites falsos e o PostgREST falso. Sem rede."""

from __future__ import annotations

import hashlib
import http.client
import io
import ipaddress
import socket
import urllib.request
import re
from datetime import datetime, timezone
from pathlib import Path

import pytest

from clipping_falso import (AMBIENTE, CHAVE, FalhaRede, PostgrestFalso, SitesFalsos, pagina, redireciona, robots)
from motim_crawler.clipping import checagem
from motim_crawler.clipping.__main__ import main
from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.checagem import ClienteLinks
from motim_crawler.paginas.transporte import Requisicao, RespostaPagina
from motim_crawler.relogio import relogio_fixo

RAIZ = Path(__file__).resolve().parents[1]
MIGRACAO = next((RAIZ / "banco_central/migracoes").rglob("*saas_clipping_1_materias_e_checagens.sql"))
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


@pytest.mark.parametrize("contato", ["", "com espaço", "a(b)", "x;y", "qualquer", "ftp://motim.example",
                                     "çé@motim.example", "https://motim.example/robô", "a@b"])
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


@pytest.mark.parametrize("resposta", [robots("", b"", 500), redireciona("", "http://127.0.0.1/robots.txt"),
                                      redireciona("", None), robots("", b"", 999), FalhaRede("URLError")])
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


# --- reentrega da revisão N3: exceções do site (72) -----------------------------------------------------------------

def test_contato_por_email_vale():
    assert "+contato@motim.example;" in checagem.user_agent("contato@motim.example")


# --- MOT-470: o User-Agent sem o padrão que levava 406 -----------------------------------------------------------------

def test_user_agent_honesto_sem_o_padrao_do_406():
    ua = checagem.user_agent("https://motim.example")
    # Continua dizendo quem é, a versão, o contato, a finalidade e que respeita o robots.txt.
    assert ua.startswith(checagem.ROBO + " (+https://motim.example; ")
    assert checagem.FINALIDADE in ua and ua.endswith("; respeita robots.txt)")
    # Sem a sequência que o firewall de alguns sites recusa com 406, em nenhuma caixa.
    assert "de links de" not in ua.lower()
    # Só ASCII visível: o cabeçalho vai em latin-1, e acento não ajudava em nada.
    assert all(" " <= c <= "~" for c in ua)
    # Nada de imitar navegador.
    assert "Mozilla" not in ua and "Chrome" not in ua and "Safari" not in ua


@pytest.mark.parametrize("exc", [http.client.InvalidURL("nonnumeric port: 'abc'"), http.client.IncompleteRead(b"x"),
                                 http.client.LineTooLong("header line"), http.client.HTTPException("got more than 100 headers"),
                                 OverflowError("port must be 0-65535."), UnicodeEncodeError("latin-1", "é", 0, 1, "x")])
def test_excecao_do_protocolo_vira_erro_rede_sem_o_endereco(exc):
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: exc})).checar(url)
    assert (r.resultado, r.detalhe) == ("erro_rede", f"falha de rede: {type(exc).__name__}")


def test_excecao_no_robots_e_robots_ilegivel():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": http.client.IncompleteRead(b"")})
    r = _cliente(sites).checar(url)
    assert r.resultado == "nao_pedida" and "robots.txt ilegível" in r.detalhe


@pytest.mark.parametrize("destino", ["http://outro.test:abc/", "http://outro.test:70000/"])
def test_redirecionamento_para_porta_invalida_nao_e_pedido(destino):
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({url: redireciona(url, destino)})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.detalhe) == ("nao_pedida", "endereço com porta inválida")
    assert sites.urls() == ["https://veiculo.test/robots.txt", url]


def test_rodar_segue_depois_de_invalidurl_e_grava_tudo():
    """O caso da revisão: um site que redireciona para porta não numérica não derruba a rodada."""
    links = [(1, "https://um.test/a"), (2, "https://dois.test/b"), (3, "https://tres.test/c"), (4, "https://um.test/d")]
    sites = SitesFalsos({"https://um.test/a": http.client.InvalidURL("nonnumeric port: 'abc'"),
                         "https://dois.test/b": pagina("https://dois.test/b"),
                         "https://tres.test/c": redireciona("https://tres.test/c", "http://outro.test:abc/"),
                         "https://um.test/d": pagina("https://um.test/d")})
    falso = PostgrestFalso()
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    contagem = checagem.rodar(api, _cliente(sites), links, relogio_fixo(MOMENTO), io.StringIO())
    assert contagem == {"erro_rede": 1, "viva": 2, "nao_pedida": 1}
    assert sorted(l["materia_id"] for l in falso.tabelas["checagens"]) == [1, 2, 3, 4]


def test_rodar_que_para_no_meio_grava_o_lote_feito():
    links = [(1, "https://um.test/a"), (2, "https://dois.test/b"), (3, "https://tres.test/c")]
    sites = SitesFalsos({"https://um.test/a": pagina("https://um.test/a"), "https://dois.test/b": pagina("https://dois.test/b"),
                         "https://tres.test/c": RuntimeError("defeito que não é do site")})
    falso = PostgrestFalso()
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    with pytest.raises(RuntimeError):
        checagem.rodar(api, _cliente(sites), links, relogio_fixo(MOMENTO), io.StringIO())
    assert sorted(l["materia_id"] for l in falso.tabelas["checagens"]) == [1, 2]


def test_lote_que_falhou_ao_gravar_nao_e_mandado_de_novo():
    links = [(i, f"https://h{i}.test/m") for i in range(1, 4)]
    sites = SitesFalsos({u: pagina(u) for _, u in links})
    falso = PostgrestFalso()
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    chamadas = []

    def inserir(tabela, linhas, conflito, onde, atualizar=False):
        chamadas.append(len(linhas))
        raise ErroApi("falha de teste")

    api.inserir = inserir
    with pytest.raises(ErroApi):
        checagem.rodar(api, _cliente(sites), links, relogio_fixo(MOMENTO), io.StringIO(), gravar_a_cada=2)
    assert chamadas == [2]


# --- status fora da faixa (30) --------------------------------------------------------------------------------------

@pytest.mark.parametrize("status", [0, 99, 600, 999])
def test_status_fora_da_faixa_e_erro_http_sem_status(status):
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: pagina(url, status=status)})).checar(url)
    assert (r.resultado, r.status_http, r.detalhe) == ("erro_http", None, f"status HTTP fora da faixa: {status}")


@pytest.mark.parametrize("status", [100, 599])
def test_status_nas_pontas_da_faixa_fica_gravado(status):
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: pagina(url, status=status)})).checar(url)
    assert (r.resultado, r.status_http) == ("erro_http", status)


# --- só endereço público (65) ---------------------------------------------------------------------------------------

@pytest.mark.parametrize("interno", ["http://169.254.169.254/latest/meta-data/", "http://127.0.0.1:8765/",
                                     "http://192.168.0.10/", "http://10.1.2.3/", "http://[::1]/",
                                     "http://[::ffff:127.0.0.1]/", "http://localhost:8765/", "http://painel.localhost/",
                                     "http://0.0.0.0/", "http://224.0.0.1/", "http://100.64.0.1/"])
def test_redirecionamento_para_endereco_interno_nao_e_pedido(interno):
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({url: redireciona(url, interno)})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.detalhe, r.url_final, r.titulo_lido) == ("nao_pedida", "endereço que não é público", None, None)
    # nem o robots.txt do endereço interno é pedido
    assert sites.urls() == ["https://veiculo.test/robots.txt", url]


def test_link_que_ja_e_interno_nao_pede_nada():
    sites = SitesFalsos()
    r = _cliente(sites).checar("http://169.254.169.254/")
    assert r.resultado == "nao_pedida" and sites.urls() == []


def test_transporte_que_recusa_endereco_e_nao_pedida():
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: checagem.EnderecoNaoPublico("endereço que não é público")})).checar(url)
    assert (r.resultado, r.detalhe) == ("nao_pedida", "endereço que não é público")


@pytest.mark.parametrize("ip, publico", [("8.8.8.8", True), ("2001:4860:4860::8888", True), ("169.254.169.254", False),
                                         ("127.0.0.1", False), ("10.0.0.1", False), ("172.16.0.1", False),
                                         ("192.168.1.1", False), ("100.64.0.1", False), ("0.0.0.0", False),
                                         ("224.0.0.1", False), ("::1", False), ("fe80::1%3", False),
                                         ("::ffff:127.0.0.1", False), ("::ffff:8.8.8.8", True), ("fc00::1", False),
                                         ("nao-e-ip", False),
                                         # IPv6 que carrega IPv4 interno e que o ipaddress conta como global (MOT-443)
                                         ("64:ff9b::a9fe:a9fe", False), ("::a9fe:a9fe", False),
                                         ("::ffff:0:a9fe:a9fe", False), ("fec0::1", False),
                                         ("2002:a9fe:a9fe::1", False), ("2001:0:a9fe:a9fe::1", False),
                                         ("64:ff9b::808:808", False),
                                         # 6to4 e Teredo recusados pela forma, não pela versão do Python
                                         ("2002:7f00:1::", False), ("2002:808:808::1", False),
                                         ("2001:0:7f00:1::1", False), ("2001:0:808:808::1", False)])
def test_endereco_publico(ip, publico):
    assert checagem.endereco_publico(ip) is publico


def _getaddrinfo(*ips):
    def falso(host, porta, familia=0, tipo=0, *args):
        return [(socket.AF_INET6 if ":" in ip else socket.AF_INET, socket.SOCK_STREAM, 6, "",
                 (ip, porta) if ":" not in ip else (ip, porta, 0, 0)) for ip in ips]
    return falso


@pytest.mark.parametrize("ips", [("127.0.0.1",), ("8.8.8.8", "10.0.0.1"), ("169.254.169.254",), ("::1",)])
def test_conexao_recusa_nome_que_resolve_para_dentro(ips):
    criadas = []
    with pytest.raises(checagem.EnderecoNaoPublico):
        checagem.conectar_so_publico(("veiculo.test", 80), 5, getaddrinfo=_getaddrinfo(*ips),
                                     criar=lambda *a: criadas.append(a))
    assert criadas == []


def test_conexao_vai_ao_endereco_conferido_sem_resolver_de_novo():
    criadas = []
    checagem.conectar_so_publico(("veiculo.test", 443), 5, getaddrinfo=_getaddrinfo("8.8.8.8"),
                                 criar=lambda endereco, timeout, origem: criadas.append(endereco) or "socket")
    assert criadas == [("8.8.8.8", 443)]


def test_abridor_sem_proxy_e_com_conexao_conferida(monkeypatch):
    # Mesmo com proxy no ambiente, o abridor não tem ProxyHandler: o ProxyHandler({}) vazio fica de fora da lista e
    # impede o padrão, que leria o proxy do ambiente.
    monkeypatch.setenv("HTTPS_PROXY", "http://proxy.test:3128")
    monkeypatch.setenv("HTTP_PROXY", "http://proxy.test:3128")
    abridor = checagem.abridor()
    assert not any(isinstance(h, urllib.request.ProxyHandler) for h in abridor.handlers)
    tipos = {type(h) for h in abridor.handlers}
    assert checagem._Http in tipos and checagem._Https in tipos and checagem._SemRedirecionar in tipos
    assert urllib.request.HTTPHandler not in tipos and urllib.request.HTTPSHandler not in tipos
    assert checagem._ConexaoHttp("veiculo.test")._create_connection is checagem.conectar_so_publico
    assert checagem._ConexaoHttps("veiculo.test")._create_connection is checagem.conectar_so_publico


@pytest.mark.parametrize("handler, metodo, url", [(checagem._Http, "http_open", "http://veiculo.test/materia"),
                                                   (checagem._Https, "https_open", "https://veiculo.test/materia")])
def test_conexao_de_producao_recusa_nome_que_resolve_para_dentro(monkeypatch, handler, metodo, url):
    """O handler de verdade até a conexão, sem rede: o DNS devolve 127.0.0.1 e o pedido não sai (nem o TLS)."""
    monkeypatch.setattr(socket, "getaddrinfo", _getaddrinfo("127.0.0.1"))
    pedido = urllib.request.Request(url, headers={"User-Agent": "x"})
    pedido.timeout = 5
    with pytest.raises(checagem.EnderecoNaoPublico):
        getattr(handler(), metodo)(pedido)


def test_main_usa_o_transporte_com_a_regra_de_endereco():
    import inspect
    assert inspect.signature(main).parameters["transporte_links"].default is checagem.transporte_checagem


# --- robots.txt por origem e com redirecionamento (60) --------------------------------------------------------------

def test_robots_que_redireciona_para_https_e_seguido():
    url = "http://veiculo.test/materia"
    sites = SitesFalsos({"http://veiculo.test/robots.txt": redireciona("http://veiculo.test/robots.txt",
                                                                       "https://veiculo.test/robots.txt"),
                         "https://veiculo.test/robots.txt": robots("", b"User-agent: *\nDisallow: /privado/\n"),
                         url: pagina(url)})
    assert _cliente(sites).checar(url).resultado == "viva"
    assert sites.urls() == ["http://veiculo.test/robots.txt", "https://veiculo.test/robots.txt", url]


def test_robots_redirecionado_vale_o_que_ele_diz():
    url = "http://veiculo.test/privado/materia"
    sites = SitesFalsos({"http://veiculo.test/robots.txt": redireciona("http://veiculo.test/robots.txt",
                                                                       "https://www.veiculo.test/robots.txt"),
                         "https://www.veiculo.test/robots.txt": robots("", b"User-agent: *\nDisallow: /privado/\n")})
    assert _cliente(sites).checar(url).resultado == "robots_proibe"


def test_robots_com_redirecionamento_demais_e_ilegivel():
    respostas = {f"https://veiculo.test/r{i}": redireciona("", f"/r{i + 1}") for i in range(10)}
    respostas["https://veiculo.test/robots.txt"] = redireciona("", "/r0")
    sites = SitesFalsos(respostas)
    r = _cliente(sites).checar("https://veiculo.test/materia")
    assert r.resultado == "nao_pedida" and "robots.txt ilegível" in r.detalhe
    assert len(sites.urls()) == checagem.MAX_REDIRECIONAMENTOS + 1


def test_robots_separado_por_esquema():
    """O robots.txt do http que não abre não deixa o https do mesmo host sem checar."""
    a, b = "http://veiculo.test/a", "https://veiculo.test/b"
    sites = SitesFalsos({"http://veiculo.test/robots.txt": robots("", b"", 500), b: pagina(b)})
    cliente = _cliente(sites)
    assert cliente.checar(a).resultado == "nao_pedida"
    assert cliente.checar(b).resultado == "viva"
    assert "https://veiculo.test/robots.txt" in sites.urls()


def test_destino_que_nem_se_le_vira_erro_rede():
    """Location com IPv6 aberto: o urljoin levanta ValueError fora do pedido, e a checagem não cai."""
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: redireciona(url, "http://[::1/x")})).checar(url)
    assert (r.resultado, r.detalhe) == ("erro_rede", "falha de rede: ValueError")



# --- MOT-443: ajustes do PODE MERGEAR da #90 ------------------------------------------------------------------------

def test_robots_redirecionado_para_host_desligado_nao_e_pedido():
    """(55) 403 desliga o host na rodada inteira, também quando o robots.txt de outra origem redireciona para ele."""
    bloqueado, url = "https://bloqueado.test/a", "https://veiculo.test/materia"
    sites = SitesFalsos({bloqueado: pagina(bloqueado, status=403),
                         "https://veiculo.test/robots.txt": redireciona("", "https://bloqueado.test/robots.txt")})
    cliente = _cliente(sites)
    assert cliente.checar(bloqueado).resultado == "bloqueada"
    r = cliente.checar(url)
    assert r.resultado == "nao_pedida" and "robots.txt ilegível" in r.detalhe
    assert sites.urls().count("https://bloqueado.test/robots.txt") == 1


@pytest.mark.parametrize("status", [403, 429])
def test_bloqueio_num_salto_do_robots_desliga_origem_e_salto(status):
    """(40) O host que respondeu 403/429 no salto também fica desligado."""
    url, outro = "https://veiculo.test/materia", "https://cdn.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": redireciona("", "https://cdn.test/robots.txt"),
                         "https://cdn.test/robots.txt": robots("", b"", status)})
    cliente = _cliente(sites)
    assert (cliente.checar(url).resultado, set(cliente.desligados)) == ("bloqueada", {"veiculo.test", "cdn.test"})
    r = cliente.checar(outro)
    assert r.resultado == "nao_pedida" and "host desligado" in r.detalhe


def test_location_malformado_no_robots_e_ilegivel_e_fica_no_cache():
    """(25) O robots.txt que redireciona para endereço que nem se lê conta como ilegível e não é pedido de novo."""
    a, b = "https://veiculo.test/a", "https://veiculo.test/b"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": redireciona("", "http://[::1/robots.txt")})
    cliente = _cliente(sites)
    for url in (a, b):
        r = cliente.checar(url)
        assert r.resultado == "nao_pedida" and "robots.txt ilegível" in r.detalhe
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_alternar_hosts_com_link_malformado_nao_levanta():
    links = [(1, "http://[::1/x"), (2, "https://um.test/a")]
    assert sorted(checagem.alternar_hosts(links)) == links


def test_rodar_com_link_malformado_do_banco_grava_e_segue():
    """(25) O link malformado que veio do banco vira uma checagem, e a rodada segue."""
    links = [(1, "http://[::1/x"), (2, "https://um.test/a")]
    sites = SitesFalsos({"https://um.test/a": pagina("https://um.test/a")})
    falso = PostgrestFalso()
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)
    contagem = checagem.rodar(api, _cliente(sites), links, relogio_fixo(MOMENTO), io.StringIO())
    assert contagem == {"erro_rede": 1, "viva": 1}
    assert sorted(l["materia_id"] for l in falso.tabelas["checagens"]) == [1, 2]


def test_checar_pela_linha_de_comando_com_link_malformado():
    falso = PostgrestFalso()
    _materias(falso, ["http://[::1/x", "https://um.test/a"])
    sites = SitesFalsos({"https://um.test/a": pagina("https://um.test/a")})
    codigo, saida, erro = _rodar(["checar", "--marca", "acme", "--abrir", "--contato", CONTATO], falso, sites)
    assert codigo == 0, erro
    assert len(falso.tabelas["checagens"]) == 2 and "erro_rede 1" in saida


def test_teto_de_pedidos_vale_com_robots_redirecionado():
    """O robots.txt que gasta 2 pedidos não leva a rodada além do teto."""
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": redireciona("", "/robots-novo.txt"),
                         "https://veiculo.test/robots-novo.txt": robots("", b"User-agent: *\nAllow: /\n"),
                         url: pagina(url)})
    cliente = _cliente(sites, teto_pedidos=2)
    r = cliente.checar(url)
    assert r.resultado == "nao_pedida" and "teto" in r.detalhe
    assert cliente.pedidos == 2 and url not in sites.urls()


def test_falha_ao_gravar_no_meio_nao_esconde_a_excecao_original():
    links = [(1, "https://um.test/a"), (2, "https://dois.test/b")]
    sites = SitesFalsos({"https://um.test/a": pagina("https://um.test/a"),
                         "https://dois.test/b": RuntimeError("defeito que não é do site")})
    falso = PostgrestFalso()
    api = ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)

    def inserir(tabela, linhas, conflito, onde, atualizar=False):
        raise ErroApi("gravar checagens: falha de teste")

    api.inserir = inserir
    with pytest.raises(RuntimeError, match="defeito") as erro:
        checagem.rodar(api, _cliente(sites), links, relogio_fixo(MOMENTO), io.StringIO())
    assert any("1 checagens do lote pendente não foram gravadas" in nota for nota in erro.value.__notes__)


def test_charset_que_nao_aceita_replace_le_como_utf8():
    url = "https://veiculo.test/materia"
    corpo = "<title>Título</title>".encode()
    r = _cliente(SitesFalsos({url: pagina(url, corpo=corpo, cabecalhos={"Content-Type": "text/html; charset=idna"})})
                 ).checar(url)
    assert (r.resultado, r.titulo_lido) == ("viva", "Título")


@pytest.mark.parametrize("html_, titulo", [
    ("<TITLE lang=pt>Maiúscula</TITLE >", "Maiúscula"),
    ("<titlex>não</titlex><title>Sim</title>", "Sim"),
    ("İ" * 20 + "<title>Depois de letra que muda de tamanho</title>", "Depois de letra que muda de tamanho"),
    ("<title/>", None),
    ("<title>sem fim", None),
    ("<title", None),
])
def test_titulo_achado_sem_regex(html_, titulo):
    url = "https://veiculo.test/materia"
    r = _cliente(SitesFalsos({url: pagina(url, corpo=html_.encode())})).checar(url)
    assert r.titulo_lido == titulo


def test_titulo_em_pagina_hostil_e_linear():
    """(45) 300 mil caracteres de <title> repetido: o regex antigo levava minutos; agora é bem menos de 1 s."""
    import time as relogio_real
    corpo = ("<title>" * 50_000).encode()
    resposta = pagina("https://veiculo.test/m", corpo=corpo)
    inicio = relogio_real.perf_counter()
    assert checagem.titulo_da_pagina(resposta) is None
    assert relogio_real.perf_counter() - inicio < 1.0


def test_6to4_e_teredo_recusados_mesmo_se_o_python_os_contar_como_globais(monkeypatch):
    """Simula a 3.12 antiga, em que o 6to4 contava como global: a recusa não pode depender disso."""
    monkeypatch.setattr(ipaddress.IPv6Address, "is_global", property(lambda self: True))
    for ip in ("2002:7f00:1::", "2001:0:7f00:1::1"):
        assert not checagem.endereco_publico(ip)
    assert checagem.endereco_publico("2606:4700:4700::1111")


def test_titulo_com_titlea_repetido_e_linear():
    """(15) "<titlea" repetido sem ">" até o fim: cada ocorrência não pode varrer o resto da página."""
    import time as relogio_real
    corpo = ("<titlea" * 42_000 + ">").encode()
    resposta = pagina("https://veiculo.test/m", corpo=corpo)
    inicio = relogio_real.perf_counter()
    assert checagem.titulo_da_pagina(resposta) is None
    # Medido: cerca de 22 ms agora, 450 ms com o ">" procurado antes do teste do caractere seguinte.
    assert relogio_real.perf_counter() - inicio < 0.2


# --- MOT-472: o detalhe diz por que o robots.txt foi ilegível ------------------------------------------------------

@pytest.mark.parametrize("resposta, motivo", [
    (robots("", b"", 500), "http 500"),
    (robots("", b"", 999), "http 999"),
    (redireciona("", "http://127.0.0.1/robots.txt"), "redirecionamento para endereço barrado"),
    (redireciona("", None), "http 301 sem destino"),
    (redireciona("", "http://[::1/robots.txt"), "http 301 com destino que não se lê"),
    (FalhaRede("URLError (SSLCertVerificationError, código 20)"),
     "falha de rede: URLError (SSLCertVerificationError, código 20)"),
    (http.client.IncompleteRead(b""), "falha de rede: IncompleteRead"),
])
def test_robots_ilegivel_diz_o_motivo(resposta, motivo):
    a, b = "https://veiculo.test/a", "https://veiculo.test/b"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": resposta})
    cliente = _cliente(sites)
    for url in (a, b):  # o segundo link da mesma origem sai do cache com o mesmo motivo, sem novo pedido
        r = cliente.checar(url)
        assert (r.resultado, r.detalhe) == ("nao_pedida", f"robots.txt ilegível ({motivo}): na dúvida, não pede")
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_robots_ilegivel_por_redirecionamento_demais_diz_o_motivo():
    respostas = {f"https://veiculo.test/r{i}": redireciona("", f"/r{i + 1}") for i in range(10)}
    respostas["https://veiculo.test/robots.txt"] = redireciona("", "/r0")
    r = _cliente(SitesFalsos(respostas)).checar("https://veiculo.test/materia")
    assert r.detalhe == "robots.txt ilegível (redirecionamentos demais): na dúvida, não pede"


def test_robots_ilegivel_por_salto_para_host_desligado_diz_o_motivo():
    bloqueado, url = "https://bloqueado.test/a", "https://veiculo.test/materia"
    sites = SitesFalsos({bloqueado: pagina(bloqueado, status=403),
                         "https://veiculo.test/robots.txt": redireciona("", "https://bloqueado.test/robots.txt")})
    cliente = _cliente(sites)
    cliente.checar(bloqueado)
    r = cliente.checar(url)
    assert r.detalhe == "robots.txt ilegível (redirecionamento para host desligado): na dúvida, não pede"


def test_robots_ilegivel_por_teto_diz_o_motivo():
    a = "https://veiculo.test/a"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": redireciona("", "/r0"),
                         "https://veiculo.test/r0": redireciona("", "/r1"),
                         "https://veiculo.test/r1": robots("")})
    r = _cliente(sites, teto_pedidos=2).checar(a)
    assert r.detalhe == "robots.txt ilegível (teto de pedidos da rodada): na dúvida, não pede"
    assert len(sites.urls()) == 2


def test_robots_401_proibe_e_diz_que_foi_401():
    url = "https://veiculo.test/materia"
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"", 401)})
    r = _cliente(sites).checar(url)
    assert (r.resultado, r.detalhe) == ("robots_proibe", "robots.txt proíbe (http 401 no robots.txt)")
    assert sites.urls() == ["https://veiculo.test/robots.txt"]


def test_robots_que_proibe_pelo_texto_segue_com_o_detalhe_de_antes():
    sites = SitesFalsos({"https://veiculo.test/robots.txt": robots("", b"User-agent: *\nDisallow: /\n")})
    assert _cliente(sites).checar("https://veiculo.test/materia").detalhe == "robots.txt proíbe"


def test_nome_da_falha_traz_a_causa_e_nunca_a_mensagem():
    import ssl
    import urllib.error

    certificado = ssl.SSLCertVerificationError(1, "certificado de host-de-cliente.test")
    certificado.verify_code = 20
    certificado.verify_message = "Hostname mismatch, certificate is not valid for 'host-de-cliente.test'."
    casos = [
        (urllib.error.URLError(certificado), "URLError (SSLCertVerificationError, código 20)"),
        (certificado, "SSLCertVerificationError (código 20)"),
        (urllib.error.URLError(socket.gaierror(11001, "host-de-cliente.test")), "URLError (gaierror)"),
        (urllib.error.URLError(ConnectionRefusedError()), "URLError (ConnectionRefusedError)"),
        (urllib.error.URLError("host-de-cliente.test"), "URLError"),
        (TimeoutError(), "TimeoutError"),
    ]
    for exc, nome in casos:
        assert checagem.nome_da_falha(exc) == nome
        assert "host-de-cliente" not in checagem.nome_da_falha(exc)


# --- MOT-484, ponto 1 da revisão da PR 90: o prazo do pedido inteiro ---------------------------------------------------

class _CorpoPingado:
    """Resposta falsa que entrega o corpo em pedaços, e cada leitura avança o relógio falso. Só tem ``read1``, como
    a leitura de produção usa: o ``read(n)`` do ``http.client`` junta pedaços e esconderia o pingar."""

    def __init__(self, pedacos: list[bytes], passo: float, relogio: list[float]):
        self.pedacos, self.passo, self.relogio, self.leituras = list(pedacos), passo, relogio, 0

    def read1(self, n: int) -> bytes:
        self.leituras += 1
        self.relogio[0] += self.passo
        return self.pedacos.pop(0)[:n] if self.pedacos else b""


def test_corpo_que_pinga_estoura_o_prazo_do_pedido_inteiro():
    # Cada leitura leva 19 s (abaixo do timeout de 20 s por operação), mas o pedido inteiro passa do prazo.
    relogio = [0.0]
    resposta = _CorpoPingado([b"x"] * 1000, 19.0, relogio)
    with pytest.raises(checagem.FalhaRede, match="prazo do pedido inteiro"):
        checagem.ler_com_prazo(resposta, 2_000_001, checagem.PRAZO_PEDIDO_SEGUNDOS, lambda: relogio[0])
    assert resposta.leituras <= checagem.PRAZO_PEDIDO_SEGUNDOS / 19.0 + 1


def test_corpo_rapido_chega_inteiro_e_respeita_o_teto_de_bytes():
    relogio = [0.0]
    pedacos = [b"a" * checagem.PEDACO_BYTES, b"b" * checagem.PEDACO_BYTES, b"c" * 10]
    corpo = checagem.ler_com_prazo(_CorpoPingado(pedacos, 0.1, relogio), 10**6, 60.0, lambda: relogio[0])
    assert corpo == pedacos[0] + pedacos[1] + pedacos[2]
    curto = checagem.ler_com_prazo(_CorpoPingado([b"z" * 50], 0.1, [0.0]), 21, 60.0, lambda: 0.0)
    assert curto == b"z" * 21


def test_ultima_leitura_depois_do_prazo_tambem_e_falha():
    relogio = [0.0]
    with pytest.raises(checagem.FalhaRede):
        checagem.ler_com_prazo(_CorpoPingado([b"x"], 61.0, relogio), 100, 60.0, lambda: relogio[0])


def test_falha_de_prazo_vira_erro_rede_na_checagem():
    resultado = checagem._falha(checagem.FalhaRede("prazo do pedido inteiro estourado"))
    assert resultado.resultado == checagem.ERRO_REDE and "prazo" in resultado.detalhe


@pytest.mark.parametrize("cabecalho", ["Content-Length: 100000", "Transfer-Encoding: chunked"])
def test_prazo_vale_na_resposta_de_verdade_do_http_client_que_pinga(cabecalho):
    # A HTTPResponse de verdade do http.client, lendo de um cano do sistema (o conftest barra socket): o "site" manda
    # 1 byte a cada 50 ms. Com read(n) a FalhaRede só sairia depois do corpo inteiro (10 s); com read1, sai logo
    # depois do prazo de 0,5 s (revisão da #130). Vale com Content-Length e com chunked.
    import os
    import threading
    import time

    leitura, escrita = os.pipe()
    para = threading.Event()
    chunked = "chunked" in cabecalho

    class _SocketDeCano:
        def makefile(self, modo: str):
            return os.fdopen(leitura, "rb")

    def pinga() -> None:
        try:
            os.write(escrita, f"HTTP/1.1 200 OK\r\n{cabecalho}\r\n\r\n".encode())
            for _ in range(200):  # 10 s de corpo, bem mais que o prazo
                if para.is_set():
                    return
                os.write(escrita, b"1\r\nx\r\n" if chunked else b"x")
                time.sleep(0.05)
        except OSError:
            return
        finally:
            os.close(escrita)

    fio = threading.Thread(target=pinga, daemon=True)
    fio.start()
    resposta = http.client.HTTPResponse(_SocketDeCano())
    resposta.begin()
    inicio = time.monotonic()
    try:
        with pytest.raises(checagem.FalhaRede, match="prazo do pedido inteiro"):
            checagem.ler_com_prazo(resposta, 2_000_001, inicio + 0.5, time.monotonic)
        assert time.monotonic() - inicio < 2.0
    finally:
        para.set()
        fio.join(timeout=2)
        resposta.close()
