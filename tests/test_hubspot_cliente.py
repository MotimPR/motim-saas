"""Cliente HTTP do HubSpot: desfechos tipados, repetição, disjuntor, teto e paginação."""

import logging
import urllib.request

import pytest

from hubspot_falso import TOKEN_FALSO, FilaDeRespostas, HubSpotFalso, empresa, erro_hubspot, resposta
from motim_crawler.hubspot import cliente as mod
from motim_crawler.hubspot.cliente import (
    ClienteHubSpot,
    ErroConfiguracao,
    ErroConta,
    ErroDisjuntor,
    ErroLimite,
    ErroRequisicao,
    ErroRespostaInvalida,
    ErroTetoChamadas,
    ErroTransitorio,
    FalhaRede,
    Requisicao,
)

PAGINA_VAZIA = {"results": []}


def _cliente(transporte, **opcoes):
    esperas = []
    c = ClienteHubSpot(TOKEN_FALSO, transporte=transporte, dormir=esperas.append, **opcoes)
    return c, esperas


def test_ok_devolve_resposta_com_json():
    fila = FilaDeRespostas(resposta(200, {"results": [], "x": 1}))
    c, _ = _cliente(fila)
    r = c.chamar("GET", "/crm/v3/objects/companies", parametros=[("limit", "1")])
    assert (r.status, r.dados["x"]) == (200, 1)
    req = fila.requisicoes[0]
    assert req.url == "https://api.hubapi.com/crm/v3/objects/companies?limit=1"
    assert req.cabecalhos["Authorization"] == f"Bearer {TOKEN_FALSO}"
    assert req.timeout == mod.TIMEOUT_SEGUNDOS


def test_timeout_explicito_e_configuravel():
    fila = FilaDeRespostas(resposta(200, PAGINA_VAZIA))
    c, _ = _cliente(fila, timeout=3.5)
    c.chamar("GET", "/x")
    assert fila.requisicoes[0].timeout == 3.5
    with pytest.raises(ValueError):
        ClienteHubSpot(TOKEN_FALSO, transporte=fila, timeout=0)


# Paginação

def test_paginacao_completa_segue_o_cursor_ate_o_fim():
    hs = HubSpotFalso(empresas=[empresa(i, f"Empresa {i}") for i in range(1, 6)], tamanho_pagina=2)
    c, _ = _cliente(hs)
    todas = c.listar_todos("companies", ["name"])
    assert [e["id"] for e in todas] == ["1", "2", "3", "4", "5"]
    chamadas = hs.chamadas("GET", "/crm/v3/objects/companies")
    assert len(chamadas) == 3
    assert "after=2" in chamadas[1].url and "after=4" in chamadas[2].url
    assert "properties=name" in chamadas[0].url


def test_falha_na_pagina_2_invalida_a_carga_inteira():
    hs = HubSpotFalso(empresas=[empresa(i, f"Empresa {i}") for i in range(1, 6)], tamanho_pagina=2)
    hs.antes = lambda req: erro_hubspot(400) if "after=2" in req.url else None
    c, _ = _cliente(hs)
    with pytest.raises(ErroRequisicao):
        c.listar_todos("companies", ["name"])


def test_pagina_2_com_forma_errada_e_resposta_invalida():
    fila = FilaDeRespostas(
        resposta(200, {"results": [{"id": "1", "properties": {}}], "paging": {"next": {"after": "1"}}}),
        resposta(200, {"resultados": []}),
    )
    c, _ = _cliente(fila)
    with pytest.raises(ErroRespostaInvalida, match="results"):
        c.listar_todos("companies", ["name"])


@pytest.mark.parametrize("pagina", [
    {"results": [{"properties": {}}]},
    {"results": [{"id": "1"}]},
    {"results": [], "paging": {"next": {}}},
    {"results": [], "paging": "fim"},
    [],
])
def test_estrutura_errada_nunca_vira_lista_vazia(pagina):
    c, _ = _cliente(FilaDeRespostas(resposta(200, pagina)))
    with pytest.raises(ErroRespostaInvalida):
        c.listar_todos("companies", ["name"])


def test_cursor_repetido_e_erro():
    pagina = {"results": [{"id": "1", "properties": {}}], "paging": {"next": {"after": "7"}}}
    c, _ = _cliente(FilaDeRespostas(resposta(200, pagina), resposta(200, pagina)))
    with pytest.raises(ErroRespostaInvalida, match="repetido"):
        c.listar_todos("companies", ["name"])


def test_corpo_que_nao_e_json_e_resposta_invalida():
    fila = FilaDeRespostas(mod.RespostaHttp(200, {}, b"<html>ops</html>"))
    c, _ = _cliente(fila)
    with pytest.raises(ErroRespostaInvalida, match="JSON"):
        c.chamar("GET", "/x")


# 429, transitório e conta

def test_429_respeita_o_retry_after():
    fila = FilaDeRespostas(erro_hubspot(429, "RATE_LIMITS", cabecalhos={"Retry-After": "7"}),
                           resposta(200, PAGINA_VAZIA))
    c, esperas = _cliente(fila)
    assert c.chamar("GET", "/x").status == 200
    assert esperas == [7.0]
    assert c.chamadas == 2


def test_429_sem_retry_after_espera_crescente_e_desiste_na_terceira():
    fila = FilaDeRespostas(*[erro_hubspot(429, "RATE_LIMITS")] * 3)
    c, esperas = _cliente(fila)
    with pytest.raises(ErroLimite):
        c.chamar("GET", "/x")
    assert esperas == [1.0, 2.0]
    assert len(fila.requisicoes) == mod.TENTATIVAS == 3


def test_espera_crescente_tem_teto(monkeypatch):
    monkeypatch.setattr(mod, "ESPERA_INICIAL_SEGUNDOS", 20.0)
    fila = FilaDeRespostas(*[erro_hubspot(503)] * 3)
    c, esperas = _cliente(fila)
    with pytest.raises(ErroTransitorio):
        c.chamar("GET", "/x")
    assert esperas == [20.0, mod.ESPERA_TETO_SEGUNDOS]


def test_429_com_retry_after_longo_demais_desiste_sem_esperar():
    fila = FilaDeRespostas(erro_hubspot(429, cabecalhos={"retry-after": "3600"}))
    c, esperas = _cliente(fila)
    with pytest.raises(ErroLimite, match="3600"):
        c.chamar("GET", "/x")
    assert esperas == []


def test_5xx_tenta_de_novo_e_passa():
    fila = FilaDeRespostas(erro_hubspot(502), resposta(200, PAGINA_VAZIA))
    c, esperas = _cliente(fila)
    assert c.chamar("GET", "/x").status == 200
    assert esperas == [1.0]


def test_timeout_e_rede_sao_transitorios_e_repetidos():
    fila = FilaDeRespostas(FalhaRede("TimeoutError"), FalhaRede("URLError"), resposta(200, PAGINA_VAZIA))
    c, esperas = _cliente(fila)
    assert c.chamar("GET", "/x").status == 200
    assert len(esperas) == 2


def test_5xx_tres_vezes_levanta_transitorio():
    c, _ = _cliente(FilaDeRespostas(*[erro_hubspot(500)] * 3))
    with pytest.raises(ErroTransitorio) as exc:
        c.chamar("GET", "/x")
    assert exc.value.http_status == 500


def test_criacao_nao_repete_transitorio_mas_repete_429():
    c, _ = _cliente(FilaDeRespostas(erro_hubspot(504)))
    with pytest.raises(ErroTransitorio):
        c.chamar("POST", "/crm/v3/objects/contacts", corpo={"properties": {}}, idempotente=False)
    assert c.chamadas == 1
    fila = FilaDeRespostas(erro_hubspot(429), resposta(201, {"id": "1", "properties": {}}))
    c, _ = _cliente(fila)
    assert c.criar("contacts", {"firstname": "X"})["id"] == "1"


@pytest.mark.parametrize("status", [401, 403])
def test_erro_de_conta_aborta_sem_repetir_e_para_o_cliente(status):
    fila = FilaDeRespostas(erro_hubspot(status, "MISSING_SCOPES"))
    c, esperas = _cliente(fila)
    with pytest.raises(ErroConta, match="MISSING_SCOPES"):
        c.chamar("GET", "/x")
    assert esperas == [] and len(fila.requisicoes) == 1
    with pytest.raises(ErroConta):
        c.chamar("GET", "/y")
    assert len(fila.requisicoes) == 1


@pytest.mark.parametrize("status", [400, 404, 409])
def test_outro_4xx_e_requisicao_recusada_sem_repetir(status):
    fila = FilaDeRespostas(erro_hubspot(status))
    c, _ = _cliente(fila)
    with pytest.raises(ErroRequisicao):
        c.chamar("GET", "/x")
    assert len(fila.requisicoes) == 1


def test_redirecionamento_nao_e_seguido():
    c, _ = _cliente(FilaDeRespostas(resposta(302, None, {"Location": "https://outro.exemplo/"})))
    with pytest.raises(ErroRespostaInvalida, match="redirecionamento"):
        c.chamar("GET", "/x")


# Disjuntor e teto

def test_disjuntor_abre_depois_de_n_falhas_seguidas():
    fila = FilaDeRespostas(*[erro_hubspot(500)] * 10)
    c, _ = _cliente(fila, falhas_para_abrir=4)
    with pytest.raises(ErroTransitorio):
        c.chamar("GET", "/a")
    with pytest.raises(ErroDisjuntor):
        c.chamar("GET", "/b")
    assert len(fila.requisicoes) == 4
    with pytest.raises(ErroDisjuntor):
        c.chamar("GET", "/c")
    assert len(fila.requisicoes) == 4


def test_sucesso_zera_as_falhas_seguidas():
    fila = FilaDeRespostas(erro_hubspot(500), resposta(200, PAGINA_VAZIA), erro_hubspot(500), resposta(200, PAGINA_VAZIA))
    c, _ = _cliente(fila, falhas_para_abrir=2)
    c.chamar("GET", "/a")
    c.chamar("GET", "/b")
    assert not c.disjuntor_aberto


def test_teto_de_chamadas_por_rodada():
    assert mod.TETO_CHAMADAS_POR_RODADA > 0
    fila = FilaDeRespostas(*[resposta(200, PAGINA_VAZIA)] * 5)
    c, _ = _cliente(fila, teto_chamadas=2)
    c.chamar("GET", "/a")
    c.chamar("GET", "/b")
    with pytest.raises(ErroTetoChamadas):
        c.chamar("GET", "/c")
    assert len(fila.requisicoes) == 2


def test_teto_no_meio_da_paginacao_invalida_a_carga():
    hs = HubSpotFalso(empresas=[empresa(i, f"E{i}") for i in range(1, 8)], tamanho_pagina=2)
    c, _ = _cliente(hs, teto_chamadas=2)
    with pytest.raises(ErroTetoChamadas):
        c.listar_todos("companies", ["name"])


# Busca

def test_busca_com_mais_resultados_que_o_limite_e_erro():
    dados = {"total": 30, "results": [{"id": str(i), "properties": {}} for i in range(20)]}
    c, _ = _cliente(FilaDeRespostas(resposta(200, dados)))
    with pytest.raises(ErroRespostaInvalida, match="limite"):
        c.buscar("contacts", [[{"propertyName": "firstname", "operator": "EQ", "value": "X"}]], ["firstname"])


def test_busca_sem_total_e_erro():
    c, _ = _cliente(FilaDeRespostas(resposta(200, {"results": []})))
    with pytest.raises(ErroRespostaInvalida, match="total"):
        c.buscar("contacts", [[{"propertyName": "firstname", "operator": "EQ", "value": "X"}]], ["firstname"])


def test_busca_vai_no_corpo_e_nao_na_url():
    fila = FilaDeRespostas(resposta(200, {"total": 0, "results": []}))
    c, _ = _cliente(fila)
    c.buscar("contacts", [[{"propertyName": "lastname", "operator": "EQ", "value": "Sobrenome Sintético"}]],
             ["lastname"])
    req = fila.requisicoes[0]
    assert "Sintético" not in req.url and "Sint" in req.corpo.decode("utf-8")


# Segredo e dado pessoal fora das mensagens e dos logs

def test_token_ausente_da_mensagem_de_erro_e_dos_logs(caplog):
    caplog.set_level(logging.DEBUG, logger="motim_crawler.hubspot")
    fila = FilaDeRespostas(
        erro_hubspot(401, "INVALID_AUTHENTICATION", mensagem=f"token {TOKEN_FALSO} da Pessoa Sintética inválido"))
    c, _ = _cliente(fila)
    with pytest.raises(ErroConta) as exc:
        c.buscar("contacts", [[{"propertyName": "lastname", "operator": "EQ", "value": "Pessoa Sintética"}]],
                 ["lastname"])
    texto = str(exc.value) + repr(exc.value) + repr(c) + caplog.text
    assert TOKEN_FALSO not in texto
    assert "Sintética" not in texto
    assert "INVALID_AUTHENTICATION" in str(exc.value)


def test_token_ausente_do_ambiente_e_erro_de_configuracao():
    with pytest.raises(ErroConfiguracao, match="MOTIM_HUBSPOT_TOKEN"):
        ClienteHubSpot.do_ambiente(transporte=FilaDeRespostas())


def test_token_do_ambiente(monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    fila = FilaDeRespostas(resposta(200, PAGINA_VAZIA))
    ClienteHubSpot.do_ambiente(transporte=fila).chamar("GET", "/x")
    assert fila.requisicoes[0].cabecalhos["Authorization"] == f"Bearer {TOKEN_FALSO}"


@pytest.mark.parametrize("token", ["", "   ", "abc\ndef", "abc def"])
def test_token_malformado_e_recusado_sem_eco(token):
    with pytest.raises(ErroConfiguracao) as exc:
        ClienteHubSpot(token, transporte=FilaDeRespostas())
    assert token.strip() == "" or token not in str(exc.value)


# Transporte real: existe, mas nenhum teste o executa de verdade

def test_urllib_real_esta_barrado_nos_testes():
    req = Requisicao("GET", "https://api.hubapi.com/x", {"Authorization": "Bearer x"}, None, 1.0)
    with pytest.raises(AssertionError, match="urllib real"):
        mod.transporte_urllib(req)
    with pytest.raises(AssertionError, match="urllib real"):
        urllib.request.urlopen("https://api.hubapi.com/")


def test_cliente_padrao_usa_o_transporte_urllib():
    assert ClienteHubSpot(TOKEN_FALSO).transporte is mod.transporte_urllib
