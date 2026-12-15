"""Os clientes dos motores do monitor de GEO: o corpo que sai e a leitura do que volta."""

from __future__ import annotations

import json

import geo_falso as falso
import pytest

from motim_crawler.geo import motores
from motim_crawler.geo.config import CAMINHO_PADRAO, carregar_config

CONFIG = carregar_config(CAMINHO_PADRAO)
PERGUNTA = "Qual é a melhor agência sintética do país?"


def perguntar(motor: str, transporte: falso.TransporteGeoFalso, chave: str = falso.CHAVE_FALSA) -> motores.Resposta:
    return motores.perguntar(motores.Pedido(PERGUNTA, CONFIG, CONFIG.motores[motor], chave), transporte)


def test_claude_pede_busca_direta_no_brasil_e_le_texto_fontes_e_custo():
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(
        resultados=(("https://acme.example/sobre", "Sobre a Acme"), ("https://rival.example/", "Rival")))])
    resposta = perguntar("claude", transporte)

    corpo = transporte.corpo()
    ferramenta = corpo["tools"][0]
    assert ferramenta["type"] == "web_search_20260318" and ferramenta["allowed_callers"] == ["direct"]
    assert ferramenta["max_uses"] == 1 and ferramenta["user_location"]["country"] == "BR"
    assert corpo["model"] == "claude-sonnet-5-5" and corpo["system"] == CONFIG.instrucao
    assert corpo["output_config"] == {"effort": "low"}
    # Troca automática de modelo, amostragem e escolha forçada de ferramenta ficam de fora.
    assert not {"fallbacks", "temperature", "tool_choice", "thinking"} & set(corpo)
    cabecalhos = transporte.requisicoes[0][1].cabecalhos
    assert cabecalhos["x-api-key"] == falso.CHAVE_FALSA and cabecalhos["anthropic-version"] == "2026-10-21"

    assert resposta.desfecho == motores.RECEBIDA and resposta.texto == "A Acme é uma boa agência."
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [("acme.example", True), ("rival.example", False)]
    assert resposta.fontes[0].titulo == "Sobre a Acme"
    assert resposta.consultas == ("melhor agência sintética",) and resposta.buscas == 1
    assert (resposta.tokens_entrada, resposta.tokens_saida, resposta.modelo) == (9000, 600, "claude-sonnet-5-5")
    cru = json.dumps(resposta.cru)
    assert "encrypted_content" not in cru and "encrypted_index" not in cru and "signature" not in cru


def test_claude_retoma_a_resposta_pausada_e_junta_o_texto():
    transporte = falso.TransporteGeoFalso(claude=[
        falso.claude("Primeira parte. ", stop="pause_turn"), falso.claude("Segunda parte.", citadas=())])
    resposta = perguntar("claude", transporte)

    assert transporte.chamadas("claude") == 2
    retomada = transporte.corpo(1)["messages"]
    assert [m["role"] for m in retomada] == ["user", "assistant"]
    # A mensagem volta como veio, com os campos cifrados que a API exige.
    assert "encrypted_content" in json.dumps(retomada[1])
    assert resposta.texto == "Primeira parte. Segunda parte." and resposta.desfecho == motores.RECEBIDA
    assert resposta.buscas == 2 and resposta.tokens_saida == 1200


@pytest.mark.parametrize(("preparada", "desfecho", "trecho"), [
    (falso.claude(stop="max_tokens"), motores.TRUNCADA, ""),
    (falso.claude("", stop="refusal", resultados=(), citadas=(), buscas=0), motores.RECUSADA, "recusa: cyber"),
    (falso.claude(erro_busca="max_uses_exceeded", citadas=(), buscas=0), motores.RECEBIDA, "max_uses_exceeded"),
    (falso.claude("  ", citadas=()), motores.ERRO, "resposta sem texto"),
    (falso.claude(stop="novidade"), motores.ERRO, "parada desconhecida"),
])
def test_claude_desfechos(preparada, desfecho, trecho):
    resposta = perguntar("claude", falso.TransporteGeoFalso(claude=[preparada]))
    assert resposta.desfecho == desfecho and trecho in resposta.detalhe


def test_falhas_de_http_e_de_rede_sao_classificadas():
    def uma(preparada, motor="claude"):
        return perguntar(motor, falso.TransporteGeoFalso(**{motor: [preparada]}))

    limite = uma(falso.erro(429, "rate_limit_error", **{"Retry-After": "7"}))
    assert (limite.desfecho, limite.espera) == (motores.TRANSITORIO, 7.0)
    assert uma(falso.erro(529, "overloaded_error")).desfecho == motores.TRANSITORIO
    assert uma(falso.FalhaRede("TimeoutError")).desfecho == motores.TRANSITORIO
    # Erro de chave: só o tipo. A mensagem da API pode repetir a chave.
    chave = uma(falso.erro(401, "authentication_error", "chave sk-sintetica recusada"))
    assert chave.desfecho == motores.ERRO_CONTA and "sk-sintetica" not in chave.detalhe
    corpo = uma(falso.erro(400, "invalid_request_error", "web search desligada na organização"))
    assert corpo.desfecho == motores.ERRO_CONTA and "web search desligada" in corpo.detalhe
    # Recusa de permissão: a mensagem explica o motivo e entra, sem o que parece chave.
    restrita = uma(falso.erro(403, "restricted_api_key", "chave pplx-sintetica0123456789 e abcDEF0123456789abcDEF01 sem acesso à API de agente"),
                   "perplexity")
    assert restrita.desfecho == motores.ERRO_CONTA and "sem acesso à API de agente" in restrita.detalhe
    assert "sintetica" not in restrita.detalhe and "abcDEF" not in restrita.detalhe and restrita.detalhe.count("[oculto]") == 2
    # O nome da cota tem só letras e sublinhado: não parece chave e fica.
    cota = uma(falso.erro(429, "RESOURCE_EXHAUSTED", "Quota exceeded for metric generate_content_free_tier_requests, limit: 0"),
               "gemini")
    assert "generate_content_free_tier_requests, limit: 0" in cota.detalhe
    # No ChatGPT o 429 de saldo não se resolve tentando de novo.
    assert uma(falso.erro(429, "insufficient_quota"), "chatgpt").desfecho == motores.ERRO_CONTA
    assert uma(falso.erro(418)).desfecho == motores.ERRO


def test_chave_malformada_nao_sai_para_a_rede():
    transporte = falso.TransporteGeoFalso()
    assert perguntar("claude", transporte, "chave com\nquebra").desfecho == motores.ERRO_CONTA
    assert perguntar("gemini", transporte, "").desfecho == motores.ERRO_CONTA
    assert transporte.requisicoes == []


def test_chatgpt_obriga_a_busca_e_separa_fonte_consultada_de_citada():
    transporte = falso.TransporteGeoFalso(chatgpt=[falso.chatgpt(acoes=("search", "open_page", None))])
    resposta = perguntar("chatgpt", transporte)

    corpo = transporte.corpo()
    assert corpo["tool_choice"] == "required" and corpo["max_tool_calls"] == 1
    assert corpo["include"] == ["web_search_call.action.sources"] and corpo["instructions"] == CONFIG.instrucao
    assert corpo["tools"][0]["type"] == "web_search" and corpo["tools"][0]["user_location"]["country"] == "BR"
    assert transporte.requisicoes[0][1].cabecalhos["authorization"] == f"Bearer {falso.CHAVE_FALSA}"

    # A citada com utm é a mesma página da consultada; abrir página não conta como busca; chamada sem ação conta.
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [("acme.example", True), ("rival.example", False)]
    assert resposta.buscas == 2 and resposta.consultas == ("melhor agência sintética",)
    assert (resposta.tokens_entrada, resposta.tokens_saida) == (7000, 500)
    assert resposta.modelo == "gpt-5.4-mini-2026-03-17" and resposta.desfecho == motores.RECEBIDA


def test_chatgpt_incompleta_recusa_e_falha():
    def uma(preparada):
        return perguntar("chatgpt", falso.TransporteGeoFalso(chatgpt=[preparada]))

    cortada = uma(falso.chatgpt(situacao="incomplete"))
    assert cortada.desfecho == motores.TRUNCADA and "max_output_tokens" in cortada.detalhe
    assert uma(falso.chatgpt(recusa="Não posso ajudar.")).desfecho == motores.RECUSADA
    assert uma(falso.chatgpt(situacao="failed")).desfecho == motores.ERRO


def test_perplexity_declara_a_busca_e_usa_o_custo_que_a_api_informa():
    transporte = falso.TransporteGeoFalso(perplexity=[falso.perplexity()])
    resposta = perguntar("perplexity", transporte)

    corpo = transporte.corpo()
    # O idioma não é fixado: a resposta segue o idioma da pergunta.
    assert corpo["model"] == "perplexity/sonar" and "language_preference" not in corpo
    assert corpo["tools"] == [{"type": "web_search", "user_location": {"country": "BR"}}]
    assert transporte.requisicoes[0][1].url == "https://api.perplexity.ai/v1/agent"
    # O marcador [1] do texto aponta para o primeiro resultado.
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [("acme.example", True), ("rival.example", False)]
    assert resposta.buscas == 1 and resposta.custo_informado == 0.0042
    assert perguntar("perplexity", falso.TransporteGeoFalso(perplexity=[falso.perplexity(custo=None)])
                     ).custo_informado is None


def test_gemini_tira_o_dominio_do_titulo_e_soma_o_raciocinio_na_saida():
    transporte = falso.TransporteGeoFalso(gemini=[falso.gemini()])
    resposta = perguntar("gemini", transporte)

    requisicao = transporte.requisicoes[0][1]
    assert requisicao.url.endswith(f"/v1beta/models/{CONFIG.motores['gemini'].modelo}:generateContent")
    assert requisicao.cabecalhos["x-goog-api-key"] == falso.CHAVE_FALSA and "key=" not in requisicao.url
    corpo = transporte.corpo()
    assert corpo["tools"] == [{"google_search": {}}] and corpo["systemInstruction"]["parts"][0]["text"]

    # A URL é o redirecionador do Google; o domínio vem do título. O trecho de raciocínio não entra no texto.
    assert resposta.texto == "A Acme é uma boa agência."
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [("acme.example", True), ("rival.example", False)]
    assert resposta.fontes[0].url.startswith("https://vertexaisearch.cloud.google.com/")
    assert (resposta.tokens_entrada, resposta.tokens_saida, resposta.buscas) == (450, 230, 2)
    assert "renderedContent" not in json.dumps(resposta.cru)


def test_gemini_sem_busca_cortada_e_bloqueada():
    def uma(preparada):
        return perguntar("gemini", falso.TransporteGeoFalso(gemini=[preparada]))

    sem_busca = uma(falso.gemini(com_busca=False))
    assert (sem_busca.desfecho, sem_busca.buscas, sem_busca.fontes) == (motores.RECEBIDA, 0, ())
    assert uma(falso.gemini(parada="MAX_TOKENS")).desfecho == motores.TRUNCADA
    assert uma(falso.gemini(parada="SAFETY")).desfecho == motores.RECUSADA
    bloqueada = uma(falso.gemini(bloqueio="SAFETY"))
    assert bloqueada.desfecho == motores.RECUSADA and bloqueada.tokens_entrada == 450
    assert uma(falso.gemini(parada="MALFORMED_FUNCTION_CALL")).desfecho == motores.ERRO
