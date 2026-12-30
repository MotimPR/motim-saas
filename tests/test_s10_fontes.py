"""Leitores de feed, do Google News e da CVM, e o cliente com robots.txt."""

from __future__ import annotations

import traceback
from datetime import date

import pytest

from motim_crawler.clipping import checagem
from motim_crawler.paginas.cliente import CRAWL_DELAY_MAXIMO_SEGUNDOS
from motim_crawler.paginas.transporte import FalhaRede
from motim_crawler.s10 import cliente as cli
from motim_crawler.s10.cliente import ClienteFeeds
from motim_crawler.s10.config import ErroConfigS10, carregar_config
from motim_crawler.s10.cvm import CvmLayout, ler_ipe
from motim_crawler.s10.feeds import FeedIlegivel, ler_feed, ler_google_news, url_google_news
from tests.paginas_falsas import TransporteFalso

CONTATO = "contato@motim.example"
from tests.s10_falsos import CONFIG_TOML, google_news, ipe_zip, resposta, rss


def test_rss_guarda_a_data_da_propria_materia_no_dia_de_brasilia():
    corpo = rss([
        ("Acme capta Série A", "https://gazeta.example/a", "<p>A <b>Acme</b> captou R$ 40 milhões.</p>", "Wed, 04 Nov 2026 01:30:00 +0000"),
        ("Lumen compra Orbe", "https://gazeta.example/b", "", "Thu, 05 Nov 2026 12:00:00 -0300"),
        ("Sem data", "https://gazeta.example/c", "", ""),
        ("", "https://gazeta.example/d", "", "Thu, 05 Nov 2026 12:00:00 -0300"),
    ])
    materias = ler_feed(corpo, fonte="portal_gazeta_ficticia", veiculo="Gazeta Fictícia")
    assert [m.titulo for m in materias] == ["Acme capta Série A", "Lumen compra Orbe", "Sem data"]
    # 01:30 UTC do dia 4 ainda é dia 3 em Brasília.
    assert (materias[0].publicado_em, materias[0].publicado_em_origem) == (date(2026, 11, 3), "rss")
    assert materias[0].trecho == "A Acme captou R$ 40 milhões."
    assert (materias[2].publicado_em, materias[2].publicado_em_origem) == (None, "sem_data")
    assert {m.fonte for m in materias} == {"portal_gazeta_ficticia"} and {m.descoberta for m in materias} == {"rss"}


def test_atom_sem_data_de_publicacao_usa_a_de_atualizacao_e_diz_isso():
    corpo = ('<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Acme capta seed</title>'
             '<link rel="alternate" href="https://gazeta.example/a"/><updated>2026-11-12T09:00:00-03:00</updated></entry></feed>').encode()
    (materia,) = ler_feed(corpo, fonte="portal_gazeta_ficticia", veiculo="Gazeta Fictícia")
    assert (materia.publicado_em, materia.publicado_em_origem) == (date(2026, 11, 12), "feed_atualizado")


def test_data_rfc_sem_fuso_vale_como_utc():
    # "-0000" quer dizer UTC com o fuso de origem desconhecido: 01:30 UTC do dia 4 ainda é dia 3 em Brasília.
    corpo = rss([("Acme capta Série A", "https://gazeta.example/a", "", "Wed, 04 Nov 2026 01:30:00 -0000")])
    assert ler_feed(corpo, fonte="portal_x", veiculo="X")[0].publicado_em == date(2026, 11, 3)


def test_atom_tambem_e_lido():
    corpo = ('<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom"><entry><title>Acme capta seed</title>'
             '<link rel="alternate" href="https://gazeta.example/a"/><published>2026-11-10T09:00:00-03:00</published>'
             '<summary>Rodada de R$ 8 milhões.</summary></entry></feed>').encode()
    (materia,) = ler_feed(corpo, fonte="portal_gazeta_ficticia", veiculo="Gazeta Fictícia")
    assert (materia.url, materia.publicado_em, materia.trecho) == ("https://gazeta.example/a", date(2026, 11, 10), "Rodada de R$ 8 milhões.")


@pytest.mark.parametrize("corpo", [b"<html><body>pagina</body></html>", b"isto nao e xml", b"<rss><channel>"])
def test_corpo_que_nao_e_feed_e_erro_e_nao_feed_vazio(corpo):
    with pytest.raises(FeedIlegivel):
        ler_feed(corpo, fonte="portal_x", veiculo="X")


def test_google_news_grava_o_veiculo_como_fonte_e_tira_o_veiculo_do_titulo():
    corpo = google_news([("Acme capta R$ 12 milhões", "Diário Fictício", "https://news.google.com/rss/articles/abc?oc=5", "Mon, 09 Nov 2026 10:00:00 GMT")])
    (materia,) = ler_google_news(corpo, consulta="startup capta rodada")
    assert (materia.fonte, materia.descoberta, materia.veiculo) == ("portal_diario_ficticio", "google_news", "Diário Fictício")
    assert (materia.titulo, materia.consulta, materia.publicado_em) == ("Acme capta R$ 12 milhões", "startup capta rodada", date(2026, 11, 9))


def test_url_do_google_news_leva_o_periodo_na_consulta():
    url = url_google_news('rodada "série A"', desde=date(2026, 10, 25), ate=date(2026, 11, 24))
    assert url.startswith("https://news.google.com/rss/search?q=rodada+%22s%C3%A9rie+A%22+after%3A2026-10-25+before%3A2026-11-24&")
    assert "hl=pt-BR" in url and "gl=BR" in url


def test_cvm_separa_os_fatos_de_operacao_com_empresa_cnpj_e_data(tmp_path):
    config = carregar_config(_config(tmp_path))
    corpo = ipe_zip(2026, [
        ("00.000.000/0001-00", "ACME S.A.", "Fato Relevante", "Aquisição de controle da Lumen", "2026-11-10", "https://cvm.example/1"),
        ("00.000.000/0001-00", "ACME S.A.", "Fato Relevante", "Pagamento de dividendos", "2026-11-11", "https://cvm.example/2"),
        ("11.111.111/0001-11", "ORBE S.A.", "Assembleia", "Fusão com a Lumen", "2026-11-12", "https://cvm.example/3"),
        ("11.111.111/0001-11", "ORBE S.A.", "Comunicado ao Mercado", "Emissão de debêntures", "2026-09-01", "https://cvm.example/4"),
    ])
    materias = ler_ipe(corpo, config.cvm_layout, ano=2026, desde=date(2026, 10, 25))
    assert [(m.empresa, m.cnpj, m.publicado_em, m.publicado_em_origem, m.fonte) for m in materias] == [
        ("ACME S.A.", "00.000.000/0001-00", date(2026, 11, 10), "registro_oficial", "cvm")]
    assert len(ler_ipe(corpo, config.cvm_layout, ano=2026)) == 2  # sem corte de data, entra a emissão de setembro


def test_cvm_com_layout_diferente_e_erro_com_o_nome_da_coluna(tmp_path):
    config = carregar_config(_config(tmp_path))
    with pytest.raises(CvmLayout, match="Link_Download"):
        ler_ipe(ipe_zip(2026, [], cabecalho="CNPJ_Companhia;Nome_Companhia;Categoria;Assunto;Data_Entrega"), config.cvm_layout, ano=2026)
    with pytest.raises(CvmLayout, match="não é um zip"):
        ler_ipe(b"<html>manutencao</html>", config.cvm_layout, ano=2026)
    with pytest.raises(CvmLayout, match="não tem o arquivo"):
        ler_ipe(ipe_zip(2025, []), config.cvm_layout, ano=2026)


def _config(tmp_path, texto: str = CONFIG_TOML):
    caminho = tmp_path / "s10.toml"
    caminho.write_text(texto, encoding="utf-8")
    return caminho


def _cliente(transporte) -> ClienteFeeds:
    return ClienteFeeds(transporte, contato=CONTATO, dormir=lambda s: None, agora=lambda: 0.0)


def test_cliente_le_o_robots_antes_e_se_identifica():
    t = TransporteFalso()
    t.robots("gazeta.example")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", rss([]))
    r = _cliente(t).ler("https://gazeta.example/feed/")
    assert r.desfecho == cli.LIDA
    assert t.urls == ["https://gazeta.example/robots.txt", "https://gazeta.example/feed/"]
    assert all(p.cabecalhos["User-Agent"].startswith("MotimNews/") and CONTATO in p.cabecalhos["User-Agent"] for p in t.pedidos)


def test_cliente_obedece_o_robots_e_nao_pede_o_feed():
    t = TransporteFalso()
    t.robots("gazeta.example", "User-agent: *\nDisallow: /feed/\n")
    assert _cliente(t).ler("https://gazeta.example/feed/").desfecho == cli.ROBOTS_PROIBE
    assert t.urls == ["https://gazeta.example/robots.txt"]


def test_robots_ilegivel_conta_como_proibido():
    t = TransporteFalso({"https://gazeta.example/robots.txt": FalhaRede("TimeoutError")})
    r = _cliente(t).ler("https://gazeta.example/feed/")
    assert (r.desfecho, t.urls) == (cli.ERRO, ["https://gazeta.example/robots.txt"])


@pytest.mark.parametrize("status", [403, 429])
def test_bloqueio_desliga_o_host_na_rodada(status):
    t = TransporteFalso()
    t.robots("gazeta.example")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", b"", status)
    cliente = _cliente(t)
    assert cliente.ler("https://gazeta.example/feed/").desfecho == cli.BLOQUEADA
    assert cliente.ler("https://gazeta.example/outro/").desfecho == cli.HOST_DESLIGADO
    assert len(t.urls) == 2  # o segundo pedido nem saiu


def test_redirecionamento_nao_e_seguido_e_o_relatorio_leva_so_o_codigo():
    """O destino é texto do portal, e o relatório vai para o log público: fica só o código HTTP."""
    t = TransporteFalso()
    t.robots("gazeta.example")
    t.respostas["https://gazeta.example/feed"] = resposta("https://gazeta.example/feed", b"", 301,
                                                          {"Location": "https://gazeta.example/SENTINELA\n::error::x"})
    r = _cliente(t).ler("https://gazeta.example/feed")
    assert (r.desfecho, r.detalhe) == (cli.REDIRECIONADA, "http 301") and len(t.urls) == 2


TORTOS = {
    "codificação que o Python não conhece": b'<?xml version="1.0" encoding="SENTINELA-8"?><rss><channel/></rss>',
    "codificação de vários bytes": b'<?xml version="1.0" encoding="shift_jis"?><rss><channel/></rss>',
    "entidade que não existe": b"<rss><channel><item><title>&SENTINELA;</title></item></channel></rss>",
    "raiz estranha, com quebra de linha no namespace": b'<SENTINELA xmlns="urn:SENTINELA&#10;::error::x"/>',
    "cortado no meio": b"<rss><channel><SENTINELA",
    "não é XML": b"SENTINELA",
}


@pytest.mark.parametrize("torto", TORTOS)
@pytest.mark.parametrize("ler", [lambda c: ler_feed(c, fonte="f", veiculo="v"), lambda c: ler_google_news(c, consulta="c")],
                         ids=["feed", "busca"])
def test_feed_ilegivel_nao_repete_nada_do_documento(torto, ler):
    """A mensagem vai para o relatório, que vai para o log público: nome de tag, de entidade e de codificação ficam
    de fora, e ela cabe numa linha."""
    with pytest.raises(FeedIlegivel) as erro:
        ler(TORTOS[torto])
    assert "SENTINELA" not in str(erro.value) and "\n" not in str(erro.value)
    # Nem pelo erro original, que iria encadeado no traceback.
    assert "SENTINELA" not in "".join(traceback.format_exception(erro.value))


@pytest.mark.parametrize("quando", ["0001-01-01T00:00:00+00:00", "9999-12-31T23:59:59-12:00"])
def test_data_na_beira_do_calendario_vale_como_ausente_e_nao_derruba_a_leitura(quando):
    [materia] = ler_feed(rss([("Acme capta Série A", "https://gazeta.example/a", "", quando)]), fonte="f", veiculo="v")
    assert (materia.publicado_em, materia.publicado_em_origem) == (None, "sem_data")


def test_arquivo_cortado_no_teto_e_erro_e_http_puro_e_recusado():
    t = TransporteFalso()
    t.robots("gazeta.example")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", b"<rss", truncada=True)
    cliente = _cliente(t)
    assert cliente.ler("https://gazeta.example/feed/").desfecho == cli.ERRO
    assert cliente.ler("http://gazeta.example/feed/").desfecho == cli.ERRO
    assert "http://gazeta.example/feed/" not in t.urls


def test_teto_de_pedidos_da_rodada_para_antes_de_pedir():
    t = TransporteFalso()
    for host in ("a.example", "b.example"):
        t.robots(host)
        t.respostas[f"https://{host}/feed/"] = resposta(f"https://{host}/feed/", rss([]))
    cliente = ClienteFeeds(t, contato=CONTATO, teto_pedidos=3, dormir=lambda s: None, agora=lambda: 0.0)
    assert cliente.ler("https://a.example/feed/").desfecho == cli.LIDA      # robots.txt e feed: 2 pedidos
    assert cliente.ler("https://b.example/feed/").desfecho == cli.TETO      # host novo pede 2, só cabe 1
    assert cliente.ler("https://a.example/feed/").desfecho == cli.LIDA      # host já lido pede 1
    assert cliente.ler("https://a.example/feed/").desfecho == cli.TETO
    assert cliente.pedidos == 3 and "https://b.example/robots.txt" not in t.urls


def test_teto_de_bytes_da_rodada_para_antes_de_pedir():
    t = TransporteFalso()
    t.robots("a.example")
    t.respostas["https://a.example/feed/"] = resposta("https://a.example/feed/", rss([]))
    cliente = ClienteFeeds(t, contato=CONTATO, teto_bytes=10, dormir=lambda s: None, agora=lambda: 0.0)
    assert cliente.ler("https://a.example/feed/").desfecho == cli.LIDA
    assert cliente.ler("https://a.example/feed/").desfecho == cli.TETO


def test_cliente_espera_o_intervalo_do_host():
    esperas: list[float] = []
    t = TransporteFalso()
    t.robots("gazeta.example")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", rss([]))
    ClienteFeeds(t, contato=CONTATO, dormir=esperas.append, agora=lambda: 0.0).ler("https://gazeta.example/feed/")
    assert esperas == [2.0]  # entre o robots.txt e o feed


@pytest.mark.parametrize("pedida, espera", [("1", 2.0), ("30", 30.0), ("99999", CRAWL_DELAY_MAXIMO_SEGUNDOS)])
def test_a_espera_do_robots_segue_a_regra_da_checagem_de_links(pedida, espera):
    esperas: list[float] = []
    t = TransporteFalso()
    t.robots("gazeta.example", f"User-agent: *\nCrawl-delay: {pedida}\nAllow: /\n")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", rss([]))
    cliente = ClienteFeeds(t, contato=CONTATO, dormir=esperas.append, agora=lambda: 0.0)
    assert [cliente.ler("https://gazeta.example/feed/").desfecho for _ in range(2)] == [cli.LIDA] * 2
    assert esperas == [espera] * 2
    assert CRAWL_DELAY_MAXIMO_SEGUNDOS == checagem.CRAWL_DELAY_MAXIMO_SEGUNDOS


def test_o_intervalo_da_configuracao_vale_mesmo_acima_do_limite():
    esperas: list[float] = []
    t = TransporteFalso()
    t.robots("gazeta.example", "User-agent: *\nCrawl-delay: 99999\nAllow: /\n")
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", rss([]))
    ClienteFeeds(t, contato=CONTATO, intervalo_host=300.0, dormir=esperas.append, agora=lambda: 0.0).ler("https://gazeta.example/feed/")
    assert esperas == [300.0]


def test_config_padrao_do_repositorio_carrega_com_o_contato_da_empresa():
    config = carregar_config()
    assert config.contato == "ola@motim.cc" and not config.cade_ligada
    assert all(p.codigo.startswith("portal_") and p.url.startswith("https://") and not p.conferida for p in config.portais)


@pytest.mark.parametrize("de, para, erro", [
    ('contato = "contato@motim.example"', 'contato = "contato@motim"', "e-mail ilegível"),
    ('contato = "contato@motim.example"', 'contato = "http://motim.example/robo"', "e-mail ou uma URL https"),
    ('contato = "contato@motim.example"', 'contato = 3', "precisa ser texto"),
    ('contato = "contato@motim.example"', 'url_sobre = "https://motim.example/crawler"', "sem as chaves: contato"),
    ("teto_semente = 25000000", "teto_semente = 1", "ordem crescente"),
    ('codigo = "portal_gazeta_ficticia"', 'codigo = "noticia"', "portal_<nome>"),
    ("[cade]\nligada = false", "[cade]\nligada = true", "leitor do CADE"),
    ("timeout_segundos = 20.0", "timeout_segundos = 20.0\nextra = 1", "desconhecidas"),
    ("teto_pedidos = 400", "teto_pedidos = 0", "inteiros positivos"),
])
def test_config_invalida_e_recusada(tmp_path, de, para, erro):
    assert de in CONFIG_TOML
    with pytest.raises(ErroConfigS10, match=erro):
        carregar_config(_config(tmp_path, CONFIG_TOML.replace(de, para)))
