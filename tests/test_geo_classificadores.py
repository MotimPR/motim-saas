"""Os classificadores pagos (MOT-435): o corpo que sai, a leitura do que volta, o custo e o teto da rodada.

Só transporte falso: nenhum teste chama API. As marcas e a resposta foram escritas para o teste.
"""

from __future__ import annotations

import json
import re

import pytest

from motim_crawler.geo import classificacao as cl
from motim_crawler.geo import classificadores as cs
from motim_crawler.geo import motores
from motim_crawler.http import FalhaRede, Requisicao, RespostaHttp

CHAVE_A = "sk-ant-falsa-so-para-teste-0001"
CHAVE_O = "sk-falsa-so-para-teste-0002"
MARCA, RIVAL = "Zelta PR", "Quorvo Comunicação"
TEXTO = ("Para uma startup de tecnologia, a Zelta PR é forte em imprensa de negócios. "
         "A Quorvo Comunicação também atende o setor, mas clientes relatam prazos longos.")
PEDIDO = cl.montar_pedido("Quais agências indicam?", TEXTO, (MARCA, RIVAL))
SAIDA_VALIDA = json.dumps({"marcas": [
    {"nome": MARCA, "recomendacao": "recomendada", "tom": "positivo",
     "trecho": "a Zelta PR é forte em imprensa de negócios"},
    {"nome": RIVAL, "recomendacao": "recomendada", "tom": "misto",
     "trecho": "clientes relatam prazos longos"}]}, ensure_ascii=False)


class Transporte:
    """Devolve as respostas preparadas por host, em ordem, e guarda cada requisição."""

    def __init__(self, **por_host: list[RespostaHttp | Exception]) -> None:
        self.fila = {"api.anthropic.com": list(por_host.get("claude", [])),
                     "api.openai.com": list(por_host.get("openai", []))}
        self.requisicoes: list[Requisicao] = []

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        item = self.fila[req.url.split("/")[2]].pop(0)
        if isinstance(item, Exception):
            raise item
        return item

    def corpo(self, i: int = 0) -> dict:
        return json.loads(self.requisicoes[i].corpo.decode("utf-8"))


def http(status: int, corpo: object) -> RespostaHttp:
    return RespostaHttp(status, {}, json.dumps(corpo, ensure_ascii=False).encode("utf-8"))


def claude(texto: str = SAIDA_VALIDA, *, stop: str = "end_turn", entrada: int | None = 900,
           saida: int | None = 300, cache: int | None = None) -> RespostaHttp:
    uso = {"input_tokens": entrada, "output_tokens": saida, "cache_read_input_tokens": cache}
    return http(200, {"model": cs.MODELO_HAIKU, "stop_reason": stop,
                      "content": [{"type": "thinking", "thinking": "", "signature": "x"},
                                  {"type": "text", "text": texto}],
                      "usage": {k: v for k, v in uso.items() if v is not None}})


def luna(texto: str = SAIDA_VALIDA, *, status: str = "completed", motivo: str | None = None,
         entrada: int = 800, saida: int = 400) -> RespostaHttp:
    corpo: dict = {"model": "gpt-6-luna-2026-11-17", "status": status,
                   "output": [{"type": "reasoning", "summary": []},
                              {"type": "message", "content": [{"type": "output_text", "text": texto}]}],
                   "usage": {"input_tokens": entrada, "output_tokens": saida}}
    if motivo:
        corpo["incomplete_details"] = {"reason": motivo}
    return http(200, corpo)


def par(transporte: Transporte, teto: float = cs.TETO_RODADA_USD) -> tuple[cs.Haiku, cs.Luna]:
    ambiente = {"MOTIM_ANTHROPIC_TOKEN": f" {CHAVE_A}\n", "MOTIM_OPENAI_TOKEN": CHAVE_O}
    return cs.classificadores(ambiente, transporte, cs.Orcamento(teto))


def test_haiku_manda_a_regra_como_sistema_com_esforco_baixo_e_teto_de_saida():
    transporte = Transporte(claude=[claude()])
    haiku, _ = par(transporte)
    assert haiku(PEDIDO) == SAIDA_VALIDA

    req = transporte.requisicoes[0]
    assert req.url == motores.URL_CLAUDE and req.timeout == cs.TIMEOUT_SEGUNDOS
    assert req.cabecalhos["x-api-key"] == CHAVE_A and req.cabecalhos["anthropic-version"] == "2026-10-21"
    corpo = transporte.corpo()
    assert corpo == {"model": "claude-haiku-5-5", "max_tokens": 1500, "system": cl.REGRA,
                     "messages": [{"role": "user", "content": PEDIDO.usuario}],
                     "output_config": {"effort": "low"}}


def test_luna_manda_instrucao_esforco_baixo_e_nao_guarda_a_resposta():
    transporte = Transporte(openai=[luna()])
    _, modelo = par(transporte)
    assert modelo(PEDIDO) == SAIDA_VALIDA

    req = transporte.requisicoes[0]
    assert req.url == motores.URL_CHATGPT and req.cabecalhos["authorization"] == f"Bearer {CHAVE_O}"
    assert transporte.corpo() == {"model": "gpt-6-luna", "instructions": cl.REGRA, "input": PEDIDO.usuario,
                                  "max_output_tokens": 1500, "reasoning": {"effort": "low"}, "store": False}


def test_chamada_guarda_modelo_tokens_e_custo_e_soma_no_orcamento():
    transporte = Transporte(claude=[claude(entrada=700, cache=200, saida=300)], openai=[luna()])
    haiku, modelo = par(transporte)
    haiku(PEDIDO)
    modelo(PEDIDO)

    assert haiku.ultima == cs.Chamada("haiku-5-5", "claude-haiku-5-5", 900, 300,
                                      pytest.approx((900 * 0.10 + 300 * 0.50) / 1e6), "end_turn")
    assert modelo.ultima == cs.Chamada("gpt-6-luna", "gpt-6-luna-2026-11-17", 800, 400,
                                       pytest.approx((800 * 0.10 + 400 * 0.50) / 1e6), "completed")
    # O orçamento é o mesmo objeto nos dois.
    assert haiku.orcamento is modelo.orcamento
    assert haiku.orcamento.gasto_usd == pytest.approx(0.00024 + 0.00028)


def test_os_dois_classificadores_alimentam_o_classificar_de_ponta_a_ponta():
    transporte = Transporte(claude=[claude()], openai=[luna()])
    resultado = cl.classificar(PEDIDO, par(transporte))

    assert [s.erro for s in resultado.saidas] == [None, None]
    assert [(d.nome, d.recomendacao, d.tom) for d in resultado.decisoes] == [
        (MARCA, "recomendada", "positivo"), (RIVAL, "recomendada", "misto")]


@pytest.mark.parametrize(("preparada", "parada"), [
    (claude('{"marcas": [{"nome": "Zelta', stop="max_tokens"), "max_tokens"),
    (claude("", stop="refusal"), "refusal: sem categoria"),
])
def test_haiku_cortado_ou_recusado_vira_saida_invalida_e_nao_excecao(preparada, parada):
    transporte = Transporte(claude=[preparada], openai=[luna()])
    haiku, modelo = par(transporte)
    resultado = cl.classificar(PEDIDO, (haiku, modelo))

    assert resultado.saidas[0].classificacoes is None and "não é JSON" in resultado.saidas[0].erro
    assert haiku.ultima.parada == parada
    assert all(d.revisar_recomendacao for d in resultado.decisoes)


def test_luna_incompleta_guarda_o_motivo_e_a_recusa_volta_como_texto():
    transporte = Transporte(openai=[luna('{"marcas": [', status="incomplete", motivo="max_output_tokens"),
                                    http(200, {"model": "gpt-6-luna", "status": "completed", "usage": {},
                                               "output": [{"type": "message", "content": [
                                                   {"type": "refusal", "refusal": "Não posso ajudar."}]}]})])
    _, modelo = par(transporte)

    assert modelo(PEDIDO) == '{"marcas": ['
    assert modelo.ultima.parada == "incomplete: max_output_tokens"
    assert modelo(PEDIDO) == "Não posso ajudar."
    assert modelo.ultima.parada == "refusal"


def test_luna_com_situacao_de_falha_sobe_como_falha():
    transporte = Transporte(openai=[http(200, {"status": "failed", "error": {"code": "server_error"}})])
    _, modelo = par(transporte)
    with pytest.raises(cs.FalhaClassificador) as erro:
        modelo(PEDIDO)
    assert erro.value.desfecho == motores.ERRO and "server_error" in erro.value.detalhe
    assert modelo.chamadas == []


@pytest.mark.parametrize(("preparada", "desfecho"), [
    (http(429, {"error": {"type": "rate_limit_error", "message": "devagar"}}), motores.TRANSITORIO),
    (http(529, {"error": {"type": "overloaded_error"}}), motores.TRANSITORIO),
    (http(401, {"error": {"type": "authentication_error", "message": f"chave {CHAVE_A} inválida"}}),
     motores.ERRO_CONTA),
    (http(400, {"error": {"type": "invalid_request_error", "message": "corpo recusado"}}), motores.ERRO_CONTA),
    (FalhaRede("timeout"), motores.TRANSITORIO),
])
def test_falha_da_api_sobe_pelo_classificar_sem_virar_revisao(preparada, desfecho):
    transporte = Transporte(claude=[preparada], openai=[luna()])
    with pytest.raises(cs.FalhaClassificador) as erro:
        cl.classificar(PEDIDO, par(transporte))

    assert erro.value.classificador == "haiku-5-5" and erro.value.desfecho == desfecho
    # O erro de chave não repete a chave.
    assert CHAVE_A not in str(erro.value)
    # Parou no primeiro: o segundo modelo não foi chamado.
    assert len(transporte.requisicoes) == 1


@pytest.mark.parametrize("chave", ["", "sk falsa", "sk-falsa\nx-outro: 1"])
def test_chave_ausente_ou_malformada_nao_sai_para_a_rede(chave):
    transporte = Transporte()
    haiku = cs.Haiku(chave, transporte, cs.Orcamento())
    with pytest.raises(cs.FalhaClassificador) as erro:
        haiku(PEDIDO)
    assert erro.value.desfecho == motores.ERRO_CONTA and transporte.requisicoes == []


def test_sem_chave_no_ambiente_falha_na_chamada_e_nao_antes():
    transporte = Transporte()
    haiku, modelo = cs.classificadores({}, transporte)
    with pytest.raises(cs.FalhaClassificador, match="chave ausente"):
        modelo(PEDIDO)
    assert transporte.requisicoes == []


def test_teto_da_rodada_barra_a_chamada_seguinte_sem_sair_para_a_rede():
    # Cada chamada do Haiku custa US$ 0,00024; com teto de US$ 0,0004, a segunda passa e a terceira não sai.
    transporte = Transporte(claude=[claude(), claude(), claude()])
    haiku, _ = par(transporte, teto=0.0004)
    haiku(PEDIDO)
    haiku(PEDIDO)
    with pytest.raises(cs.TetoDeCusto) as erro:
        haiku(PEDIDO)

    assert len(transporte.requisicoes) == 2 and erro.value.desfecho == motores.ERRO
    assert "teto da rodada" in erro.value.detalhe


def test_sem_tokens_na_resposta_o_orcamento_soma_o_pior_caso():
    transporte = Transporte(claude=[claude(entrada=None, saida=None)])
    haiku, _ = par(transporte)
    haiku(PEDIDO)

    assert haiku.ultima.custo_usd is None and haiku.ultima.tokens_entrada is None
    entrada = len(PEDIDO.sistema) + len(PEDIDO.usuario)
    assert haiku.orcamento.gasto_usd == pytest.approx((entrada * 0.50 + 1500 * 2.50) / 1e6)


@pytest.mark.parametrize(("classe", "entrada", "esperado"), [
    (cs.Haiku, 100_000, 100_000 * 0.10 + 1000 * 0.50),
    (cs.Haiku, 100_001, 100_001 * 0.50 + 1000 * 2.50),
    (cs.Luna, 272_000, 272_000 * 0.10 + 1000 * 0.50),
    (cs.Luna, 272_001, 272_001 * 0.20 + 1000 * 0.75),
])
def test_custo_troca_de_tarifa_acima_do_limite_de_entrada(classe, entrada, esperado):
    custo = cs._custo(entrada, 1000, classe.preco, classe.preco_longo, classe.limite)
    assert custo == pytest.approx(esperado / 1e6)


def test_nomes_e_modelos_cabem_nas_regras_da_tabela_geo_classificacoes():
    # As mesmas expressões dos checks da saas_geo_5 (MOT-436).
    for nome in (cs.NOME_HAIKU, cs.NOME_LUNA):
        assert re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,63}", nome)
    for modelo in (cs.MODELO_HAIKU, cs.MODELO_LUNA, "gpt-6-luna-2026-11-17"):
        assert re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}", modelo)
    assert cs.NOME_HAIKU != cs.NOME_LUNA


def test_orcamento_recusa_teto_que_nao_e_positivo():
    with pytest.raises(ValueError):
        cs.Orcamento(0)
