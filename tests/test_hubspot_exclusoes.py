"""Configuração do HubSpot e sincronização das exclusões (tudo ou nada)."""

from dataclasses import replace
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, inserir_pessoa
from hubspot_falso import TOKEN_FALSO, HubSpotFalso, empresa, erro_hubspot, negocio
from motim_crawler.fila import (
    HORAS_VALIDADE_EXCLUSOES,
    LISTA_DIREITO_USP,
    carregar_para_fila,
    fila_de_abordagem,
    ultima_sincronizacao_exclusoes,
)
from motim_crawler.hubspot.cliente import ClienteHubSpot, ErroRequisicao, ErroRespostaInvalida, ErroTransitorio
from motim_crawler.hubspot.config import CAMINHO_PADRAO, ErroConfigHubSpot, carregar_config
from motim_crawler.hubspot.exclusoes import ErroSincronizacao, sincronizar_exclusoes
from motim_crawler.motivos import Motivo
from motim_crawler.relogio import relogio_fixo
from test_fila import _no_banco

CONFIG = carregar_config()
EXC = replace(CONFIG.exclusoes, piso_empresas=3)


def _conta(**opcoes) -> HubSpotFalso:
    """Conta sintética: 1 cliente, 1 cliente por propriedade, 1 ex-cliente, 1 neutra, negócios variados."""
    hs = HubSpotFalso(
        empresas=[
            empresa(101, "Empresa Alfa S.A.", lifecyclestage="customer"),
            empresa(102, "Empresa Beta", lifecyclestage="lead", hs_current_customer="true"),
            empresa(103, "Empresa Gama Ltda", lifecyclestage="other", hs_v2_date_exited_customer="2025-06-30"),
            empresa(104, "Empresa Delta", lifecyclestage="lead", hs_current_customer="false"),
            empresa(105, "Empresa Épsilon"),
        ],
        negocios=[
            negocio(201, "1427905127", empresas=[104], pipeline="930425192"),
            negocio(202, "closedwon", empresas=[105], pipeline="default"),
            negocio(203, "1428877475", empresas=[105]),
            negocio(204, "1427905134", empresas=[105], pipeline="930425192"),
            negocio(205, "", contatos=[777]),
            negocio(206, "1428877474", contatos=[778]),
        ],
        **opcoes,
    )
    return hs


def _cliente(hs, **opcoes):
    return ClienteHubSpot(TOKEN_FALSO, transporte=hs, dormir=lambda s: None, **opcoes)


# Configuração

def test_config_versionada_carrega_com_os_valores_conferidos():
    assert CAMINHO_PADRAO.name == "hubspot.toml" and CAMINHO_PADRAO.parent.name == "config"
    e, a = CONFIG.exclusoes, CONFIG.abordagem
    assert e.horas_validade == HORAS_VALIDADE_EXCLUSOES == 24
    assert e.estagios_cliente == {"customer"} and e.propriedades_cliente == ("hs_current_customer",)
    assert e.propriedades_ex_cliente == ("hs_v2_date_exited_customer",)
    assert e.estagios_fechados == {"1427905134", "1428877474", "1428877475", "closedwon", "closedlost"}
    assert a.propriedades_linkedin == ("hs_linkedin_url", "linkedin_profile_link", "heyreachliurl",
                                       "lemlistlinkedinurl")
    assert a.propriedade_linkedin_gravar == "hs_linkedin_url"
    assert a.propriedade_origem == "" and a.valor_origem == "Direito USP"
    assert (a.pipeline, a.estagio) == ("930425192", "1427905127")


def test_config_por_variavel_de_ambiente(tmp_path, monkeypatch):
    texto = CAMINHO_PADRAO.read_text(encoding="utf-8").replace("horas_validade = 24", "horas_validade = 6")
    (tmp_path / "h.toml").write_text(texto, encoding="utf-8")
    monkeypatch.setenv("MOTIM_HUBSPOT_CONFIG", str(tmp_path / "h.toml"))
    assert carregar_config().exclusoes.horas_validade == 6


@pytest.mark.parametrize("troca, erro", [
    (("horas_validade = 24", "horas_validade = 0"), "inteiro positivo"),
    (("piso_empresas = 20", "piso_empresas = 0"), "inteiro positivo"),
    (("piso_empresas = 20", "piso_empresa = 20"), "chaves"),
    (('estagios_cliente = ["customer"]', "estagios_cliente = []"), "lista não vazia"),
    (('pipeline = "930425192"', 'pipeline = ""'), "não vazio"),
    (('estagio = "1427905127"', 'estagio = "closedwon"'), "fechado"),
    (('propriedade_linkedin_gravar = "hs_linkedin_url"', 'propriedade_linkedin_gravar = "outra"'), "propriedades_linkedin"),
    (('propriedade_origem = ""', 'propriedade_origem = "Origem Bonita"'), "formato"),
    (("[abordagem]", "[abordagens]"), "seç"),
])
def test_config_invalida_e_erro(tmp_path, troca, erro):
    texto = CAMINHO_PADRAO.read_text(encoding="utf-8")
    assert troca[0] in texto
    (tmp_path / "h.toml").write_text(texto.replace(troca[0], troca[1], 1), encoding="utf-8")
    with pytest.raises(ErroConfigHubSpot, match=erro):
        carregar_config(tmp_path / "h.toml")


def test_config_ausente_e_erro(tmp_path):
    with pytest.raises(ErroConfigHubSpot, match="não encontrada"):
        carregar_config(tmp_path / "nada.toml")


# Sincronização

def test_sincronizacao_grava_clientes_ex_clientes_e_negociacao_aberta(conn, relogio):
    pessoa = inserir_pessoa(conn)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'hubspot', '777', 1, 'hubspot', ?)", (pessoa, AGORA))
    hs = _conta()
    carga = sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=True)
    assert (carga.empresas_lidas, carga.negocios_lidos) == (5, 6)
    assert (carga.clientes, carga.ex_clientes, carga.negocios_abertos) == (2, 1, 2)
    linhas = {tuple(r) for r in conn.execute(
        "SELECT tipo, empresa_chave, pessoa_id, motivo, hubspot_id, sincronizada_em FROM exclusoes")}
    assert linhas == {
        ("empresa", "empresa alfa", None, "cliente", "101", AGORA),
        ("empresa", "empresa beta", None, "cliente", "102", AGORA),
        ("empresa", "empresa gama", None, "ex_cliente", "103", AGORA),
        ("empresa", "empresa delta", None, "negociacao_aberta", "201", AGORA),
        ("pessoa", None, pessoa, "negociacao_aberta", "205", AGORA),
    }
    sinc = conn.execute("SELECT fonte, sincronizada_em, empresas_lidas, negocios_lidos, exclusoes_gravadas, chamadas "
                        "FROM sincronizacoes_exclusoes").fetchone()
    assert tuple(sinc) == ("hubspot", AGORA, 5, 6, 5, carga.chamadas)
    assert ultima_sincronizacao_exclusoes(conn) == MOMENTO
    # Leitura só por GET: a sincronização não escreve nada no HubSpot.
    assert {r.metodo for r in hs.requisicoes} == {"GET"}


def test_exclusao_sincronizada_casa_pela_chave_canonica(conn, relogio):
    pid = _no_banco(conn, empresa="EMPRESA ÁLFA LTDA", sincronizar=False)
    sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=True)
    assert carregar_para_fila(conn, pid, LISTA_DIREITO_USP).exclusoes == frozenset({Motivo.CLIENTE})
    livre = _no_banco(conn, empresa="Empresa Zeta", sincronizar=False)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [livre]


def test_simulacao_le_mas_nao_grava(conn, relogio):
    carga = sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=False)
    assert len(carga.exclusoes) == 4
    assert conn.execute("SELECT count(*) FROM exclusoes").fetchone()[0] == 0
    assert ultima_sincronizacao_exclusoes(conn) is None


def test_sincronizacao_e_tudo_ou_nada_falha_na_pagina_2(conn, relogio):
    # Uma sincronização anterior, que tem de sobreviver intacta.
    sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=True)
    antes = conn.execute("SELECT * FROM exclusoes ORDER BY id").fetchall()

    hs = _conta()
    hs.empresas.append(empresa(106, "Empresa Nova", lifecyclestage="customer"))
    hs.antes = lambda req: erro_hubspot(400) if "/companies" in req.url and "after=2" in req.url else None
    depois = relogio_fixo(MOMENTO + timedelta(hours=1))
    with pytest.raises(ErroRequisicao):
        sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=depois, gravar=True)
    assert [tuple(r) for r in conn.execute("SELECT * FROM exclusoes ORDER BY id")] == [tuple(r) for r in antes]
    assert conn.execute("SELECT count(*) FROM sincronizacoes_exclusoes").fetchone()[0] == 1
    assert ultima_sincronizacao_exclusoes(conn) == MOMENTO
    assert not conn.in_transaction


def test_falha_nos_negocios_nao_grava_nada(conn, relogio):
    hs = _conta()
    hs.antes = lambda req: erro_hubspot(503) if "/deals" in req.url else None
    with pytest.raises(ErroTransitorio):
        sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=True)
    assert conn.execute("SELECT count(*) FROM exclusoes").fetchone()[0] == 0
    assert ultima_sincronizacao_exclusoes(conn) is None


def test_erro_no_meio_da_gravacao_desfaz_tudo(conn, relogio, monkeypatch):
    from motim_crawler.hubspot import exclusoes as mod

    sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=True)
    antes = conn.execute("SELECT count(*) FROM exclusoes").fetchone()[0]
    carga = mod.carregar_exclusoes(_cliente(_conta()), EXC, {})
    quebrada = replace(carga, exclusoes=carga.exclusoes + (mod.ExclusaoHubSpot("empresa", Motivo.CLIENTE, "9"),))
    with pytest.raises(Exception):
        mod.gravar_exclusoes(conn, quebrada, MOMENTO + timedelta(hours=2))
    assert conn.execute("SELECT count(*) FROM exclusoes").fetchone()[0] == antes
    assert conn.execute("SELECT count(*) FROM sincronizacoes_exclusoes").fetchone()[0] == 1


def test_substitui_o_conjunto_anterior_e_preserva_exclusao_manual(conn, relogio):
    pid = inserir_pessoa(conn)
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'pediu_nao_abordar', 'hubspot', ?, ?)", (pid, AGORA, AGORA))
    conn.execute("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('empresa', 'Empresa Manual', 'cliente', 'manual', ?, ?)", (AGORA, AGORA))
    sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=True)
    hs = _conta()
    hs.empresas[0]["properties"]["lifecyclestage"] = "other"
    sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio_fixo(MOMENTO + timedelta(hours=1)), gravar=True)
    chaves = {r[0] for r in conn.execute("SELECT empresa_chave FROM exclusoes WHERE fonte = 'hubspot' "
                                         "AND motivo = 'cliente'")}
    assert chaves == {"empresa beta"}
    assert conn.execute("SELECT count(*) FROM exclusoes WHERE motivo = 'pediu_nao_abordar'").fetchone()[0] == 1
    assert conn.execute("SELECT count(*) FROM exclusoes WHERE fonte = 'manual'").fetchone()[0] == 1


@pytest.mark.parametrize("n", [0, 2])
def test_piso_de_sanidade(conn, relogio, n):
    hs = _conta()
    hs.empresas = hs.empresas[:n]
    hs.negocios = []
    with pytest.raises(ErroSincronizacao, match="piso"):
        sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=True)
    assert ultima_sincronizacao_exclusoes(conn) is None
    # Os negócios nem são lidos depois de um piso furado.
    assert hs.chamadas("GET", "/crm/v3/objects/deals") == []


def test_zero_empresas_e_erro_mesmo_com_piso_minimo(conn, relogio):
    hs = _conta()
    hs.empresas = []
    with pytest.raises(ErroSincronizacao, match="0 empresas"):
        sincronizar_exclusoes(conn, _cliente(hs), replace(EXC, piso_empresas=1), relogio=relogio, gravar=True)


def test_negocio_aberto_com_empresa_desconhecida_invalida_a_carga(conn, relogio):
    hs = _conta()
    hs.negocios.append(negocio(299, "1427905127", empresas=[999]))
    with pytest.raises(ErroSincronizacao, match="empresa que não veio"):
        sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=True)
    assert conn.execute("SELECT count(*) FROM exclusoes").fetchone()[0] == 0


def test_associacao_paginada_e_incompleta(conn, relogio):
    hs = _conta()
    hs.negocios[0]["associations"]["companies"]["paging"] = {"next": {"after": "x"}}
    with pytest.raises(ErroRespostaInvalida, match="incompleta"):
        sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=True)


def test_empresa_excluida_sem_nome_e_contada(conn, relogio):
    hs = _conta()
    hs.empresas.append(empresa(107, "  ", lifecyclestage="customer"))
    carga = sincronizar_exclusoes(conn, _cliente(hs), EXC, relogio=relogio, gravar=False)
    assert carga.excluidas_sem_nome == 1
    assert "Empresa" not in "\n".join(carga.linhas_de_resumo())


def test_sincronizacao_fresca_destrava_e_velha_bloqueia(conn, relogio):
    pid = _no_banco(conn, empresa="Empresa Zeta", sincronizar=False)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []
    sincronizar_exclusoes(conn, _cliente(_conta()), EXC, relogio=relogio, gravar=True)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [pid]
    amanha = relogio_fixo(MOMENTO + timedelta(hours=24, seconds=1))
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=amanha) == []
