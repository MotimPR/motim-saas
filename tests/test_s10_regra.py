"""Regra de classificação do S10: os casos da nota do vault, com nomes fictícios."""

from __future__ import annotations

import pytest

from motim_crawler.s10 import regra
from motim_crawler.s10.regra import BOATO, FORA_DO_TEMA, OPERACAO, SEM_TRECHO, Faixas, confianca, ler_materia
from motim_crawler.s10.texto import fonte_do_veiculo, nome_chave, parece_pessoa, url_chave, valor_em_dinheiro


@pytest.mark.parametrize("titulo, subtipo, empresa", [
    ("Acme capta R$ 180 milhões em extensão da Série A", "serie_a", "Acme"),
    ("Startup de logística Acme recebe aporte Série B de US$ 30 milhões", "serie_b", "Acme"),
    ("Fintech Lumen levanta US$ 105 milhões em Série C e linha de financiamento", "serie_c_mais", "Lumen"),
    ("Acme Pay fecha rodada seed de R$ 12 milhões", "semente", "Acme Pay"),
    ("Healthtech Vitta capta pré-seed de R$ 1 milhão", "pre_semente", "Vitta"),
    ("Lumen recebe investimento-anjo de R$ 500 mil", "anjo", "Lumen"),
    ("Acme anuncia rodada pré-série A de US$ 8,5 milhões", "semente", "Acme"),
    ("Lumen recebe aporte de fundo de private equity", "private_equity", "Lumen"),
    ("Acme capta R$ 4,2 bilhões em FIDC", "divida", "Acme"),
    ("Lumen Energia emite R$ 500 milhões em debêntures", "divida", "Lumen Energia"),
    ("Acme protocola pedido de IPO na CVM", "abertura_capital", "Acme"),
    ("Lumen aprova aumento de capital de R$ 1,2 bilhão", "abertura_capital", "Lumen"),
])
def test_tipo_dito_na_materia(titulo, subtipo, empresa):
    lida = ler_materia(titulo)
    assert lida.leitura == OPERACAO
    assert (lida.subtipo, lida.origem, lida.empresa) == (subtipo, "dito", empresa)
    assert lida.familia == regra.FAMILIA_DO_SUBTIPO[subtipo]


def test_extensao_e_divida_junto_ficam_marcadas():
    assert ler_materia("Acme capta R$ 180 milhões em extensão da Série A").extensao
    mista = ler_materia("Fintech Lumen levanta US$ 105 milhões em Série C e linha de financiamento")
    assert mista.subtipo == "serie_c_mais" and mista.divida_junto


def test_serie_ganha_de_ipo_citado_como_plano():
    lida = ler_materia("Acme capta Série B de R$ 200 milhões de olho em IPO")
    assert lida.subtipo == "serie_b"


@pytest.mark.parametrize("titulo, compradora, comprada", [
    ("Orbe compra Acme por US$ 71 milhões", "Orbe", "Acme"),
    ("Grupo Orbe adquire a startup Acme Tech", "Grupo Orbe", "Acme Tech"),
    ("Orbe conclui compra de 80% da Acme", "Orbe", "Acme"),
    ("Orbe anuncia a aquisição da Acme", "Orbe", "Acme"),
    ("Orbe assina acordo para comprar o controle da Acme", "Orbe", "Acme"),
    ("Acme é comprada pela Orbe", "Orbe", "Acme"),
])
def test_aquisicao_registra_as_duas_partes(titulo, compradora, comprada):
    lida = ler_materia(titulo)
    assert (lida.leitura, lida.familia, lida.subtipo) == (OPERACAO, "ma", "ma_aquisicao")
    # No M&A a empresa principal é a comprada, e a contraparte é a compradora.
    assert (lida.contraparte, lida.empresa) == (compradora, comprada)


def test_fusao_separa_as_duas_empresas():
    lida = ler_materia("Acme e Lumen anunciam fusão")
    assert (lida.subtipo, lida.empresa, lida.contraparte) == ("ma_fusao", "Acme", "Lumen")


def test_compra_de_minoritaria_nao_e_ma():
    lida = ler_materia("Banco Orbe compra 40% da gestora Lumen por R$ 690 milhões")
    assert (lida.familia, lida.subtipo, lida.origem, lida.inferido_por) == ("investimento", "corporate", "inferido", "contraparte")
    assert (lida.empresa, lida.contraparte) == ("Lumen", "Banco Orbe")


@pytest.mark.parametrize("titulo, subtipo", [
    ("Acme recebe aporte de R$ 2 milhões", "pre_semente"),
    ("Acme capta R$ 12 milhões", "semente"),
    ("Acme levanta US$ 10 milhões em nova rodada", "serie_a"),
    ("Acme capta R$ 190 milhões", "serie_b"),
    ("Acme levanta US$ 100 milhões", "serie_c_mais"),
])
def test_sem_tipo_dito_infere_pelo_valor_com_confianca_baixa(titulo, subtipo):
    lida = ler_materia(titulo)
    assert (lida.leitura, lida.subtipo, lida.origem, lida.inferido_por) == (OPERACAO, subtipo, "inferido", "valor")
    assert confianca(lida, fonte_da_lista=True) == "baixa"


def test_sem_tipo_e_sem_valor_fica_sem_subtipo():
    lida = ler_materia("Acme recebe novo aporte")
    assert (lida.leitura, lida.subtipo, lida.origem) == (OPERACAO, None, "sem_base")
    assert "revisar" in lida.motivo


@pytest.mark.parametrize("titulo", [
    "Acme negocia rodada de R$ 100 milhões",
    "Acme busca captar R$ 50 milhões",
    "Acme estuda abrir capital em 2027",
    "Orbe avalia comprar a Acme, dizem fontes",
    "Acme pode levantar nova rodada no próximo ano",
])
def test_negociacao_e_intencao_sao_boato(titulo):
    assert ler_materia(titulo).leitura == BOATO


def test_fato_feito_antes_do_plano_conta():
    assert ler_materia("Acme capta R$ 50 milhões e mira expansão no Nordeste").leitura == OPERACAO
    assert ler_materia("Com aporte de R$ 10 milhões, Acme quer dobrar de tamanho").leitura == OPERACAO


@pytest.mark.parametrize("titulo", [
    "Gestora Orbe capta fundo de R$ 500 milhões",
    "Orbe Ventures levanta novo fundo de US$ 100 milhões",
    "Acme investe R$ 50 milhões em nova fábrica no Paraná",
    "Varejista Orbe compra 18 postos de combustíveis por até R$ 80 milhões",
    "Acme anuncia recompra de ações",
    "Acme e Lumen anunciam parceria para pagamentos",
    "Acme lança novo aplicativo para pequenas empresas",
])
def test_o_que_nao_e_operacao_de_empresa(titulo):
    assert ler_materia(titulo).leitura == FORA_DO_TEMA


def test_materia_sem_titulo_nao_prova_nada():
    assert ler_materia("   ").leitura == SEM_TRECHO


def test_tipo_do_resumo_so_vale_quando_o_titulo_nao_diz():
    assert ler_materia("Acme recebe aporte de R$ 30 milhões", "A rodada Série A foi liderada por um fundo.").subtipo == "serie_a"
    assert ler_materia("Acme capta Série B", "Em 2024 a empresa tinha feito a Série A.").subtipo == "serie_b"


def test_confianca_de_uma_materia():
    dita = ler_materia("Acme capta Série A de R$ 40 milhões")
    assert confianca(dita, fonte_da_lista=True) == "alta"
    assert confianca(dita, fonte_da_lista=False) == "media"


def test_faixas_de_valor_vem_da_configuracao():
    faixas = Faixas(cambio={"BRL": 1.0, "USD": 5.0}, tetos=((10e6, "semente"), (float("inf"), "serie_a")))
    assert ler_materia("Acme capta US$ 1 milhão", faixas=faixas).subtipo == "semente"
    assert ler_materia("Acme capta US$ 3 milhões", faixas=faixas).valor_brl == 15e6


@pytest.mark.parametrize("texto, esperado", [
    ("capta R$ 180 milhões", (180e6, "BRL")),
    ("levanta US$ 3,67 milhões", (3.67e6, "USD")),
    ("emite R$ 1,2 bilhão", (1.2e9, "BRL")),
    ("aporte de R$ 500 mil", (5e5, "BRL")),
    ("capta R$ 1.200 milhões", (1.2e9, "BRL")),
    ("rodada de US$ 25 mi", (25e6, "USD")),
    ("capta rodada", None),
])
def test_valor_em_dinheiro(texto, esperado):
    achado = valor_em_dinheiro(texto)
    assert achado == pytest.approx(esperado) if esperado else achado is None


def test_chaves_de_nome_url_e_veiculo():
    assert nome_chave("Azevedo & Travassos S.A.") == "azevedotravassossa"
    assert nome_chave("NG.CASH") == nome_chave("ng cash") == "ngcash"
    assert url_chave("https://www.Exemplo.test/materia/acme-capta/?utm_source=x") == "exemplo.test/materia/acme-capta"
    assert url_chave("https://news.google.com/rss/articles/abc?oc=5") == "news.google.com/rss/articles/abc?oc=5"
    assert fonte_do_veiculo("Bloomberg Línea") == "portal_bloomberg_linea"
    assert fonte_do_veiculo("Brazil Journal") == "portal_brazil_journal"


@pytest.mark.parametrize("nome, pessoa", [
    ("Maria Souza", True), ("João da Silva", True), ("Fulano", True), ("Fulana de Tal", True),
    # Um nome só não basta: há empresa com nome de gente.
    ("Clara", False), ("Alice", False),
    # Marca de empresa vence o prenome.
    ("Marisa Care", False), ("Alice Tecnologia", False), ("Banco Orbe", False), ("Bruno Capital", False),
    ("Acme", False), ("Grupo Orbe", False), ("", False), (None, False),
    # Cargo antes do nome: sai o cargo, e bastam duas palavras ou um prenome comum.
    ("Empresário João Silva", True), ("Investidora Zulmira Costa", True), ("Fundador Pedro", True),
    ("Bilionário Zulmiro Costa", True), ("Investidora Kaszek", False), ("Sócia Capital Partners", False),
    ("Empresário", False),
    # Cargo que só gente tem: um nome só já basta. Marca de empresa vence o cargo.
    ("Magnata Costa", True), ("Banqueiro Zulmiro", True), ("Família Costa", True), ("Empreendedora Zulmira Costa", True),
    ("Investidora Orbe Capital", False), ("Empresário Orbe Participações", False),
])
def test_parece_pessoa(nome, pessoa):
    assert parece_pessoa(nome) is pessoa


@pytest.mark.parametrize("titulo", [
    "Empresário João Silva compra a Acme",
    "Investidor Zulmiro Costa compra fatia da Acme",
    "Acme é comprada pelo empresário Zulmiro Costa",
    "Acme é adquirida pela investidora Zulmira Costa",
])
def test_cargo_antes_do_nome_nao_deixa_a_pessoa_virar_contraparte(titulo):
    lida = ler_materia(titulo)
    assert (lida.empresa, lida.contraparte, lida.contraparte_pessoa) == ("Acme", None, True)


@pytest.mark.parametrize("titulo, contraparte", [
    ("Acme é comprada pela investidora Orbe Capital", "Orbe Capital"),
    ("Acme é comprada pela investidora Kaszek", "Kaszek"),
    ("Acme é comprada pela Orbe Capital", "Orbe Capital"),
])
def test_fundo_apresentado_como_investidora_continua_contraparte(titulo, contraparte):
    lida = ler_materia(titulo)
    assert (lida.empresa, lida.contraparte, lida.contraparte_pessoa) == ("Acme", contraparte, False)


@pytest.mark.parametrize("titulo", [
    "Acme é comprada pelo banqueiro Zulmiro Costa",
    "Acme é comprada pelo magnata Costa",
    "Acme é comprada pela família Costa",
    "Empreendedor Zulmiro Costa compra a Acme",
])
def test_outros_cargos_de_gente_tambem_tiram_a_pessoa_da_contraparte(titulo):
    lida = ler_materia(titulo)
    assert (lida.empresa, lida.contraparte, lida.contraparte_pessoa) == ("Acme", None, True)


def test_chave_de_nome_segue_os_mesmos_passos_do_sql():
    # Casos que a revisão achou divergindo entre os dois lados.
    assert nome_chave("Hýbrid") == "hybrid"
    assert nome_chave("1ª Capital") == "1acapital"
    assert nome_chave("ﬁnance") == "finance"
    assert nome_chave("São João & Cia.") == "saojoaocia"


def test_os_pares_do_roteiro_sql_batem_com_a_chave_do_python():
    """O roteiro SQL confere banco_central.s10_nome_chave contra uma lista de pares.
    Este teste lê a mesma lista e confere a função do Python: as duas não podem divergir."""
    import re
    from pathlib import Path

    roteiro = Path(__file__).resolve().parents[1] / "banco_central" / "testes" / "s10" / "1_captura_e_decisao.sql"
    bloco = roteiro.read_text(encoding="utf-8").split("-- pares:nome_chave:inicio")[1].split("-- pares:nome_chave:fim")[0]
    pares = re.findall(r"\('((?:[^']|'')*)',\s*'([a-z0-9]*)'\)", bloco)
    assert len(pares) >= 12
    for nome, chave in pares:
        assert nome_chave(nome.replace("''", "'")) == chave, nome
