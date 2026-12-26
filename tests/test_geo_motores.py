"""Os clientes dos motores do monitor de GEO: o corpo que sai e a leitura do que volta."""

from __future__ import annotations

import json

import geo_falso as falso
import pytest

from motim_crawler.geo import motores
from motim_crawler.geo.config import CAMINHO_PADRAO, carregar_config
from motim_crawler.http import RespostaHttp, RespostaMalformada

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
    # A resposta fora do padrão HTTP pode ter sido cobrada: não volta como passageira, que a coleta repetiria.
    torta = uma(RespostaMalformada("BadStatusLine"))
    assert (torta.desfecho, torta.detalhe) == (motores.ERRO, "resposta fora do padrão HTTP: BadStatusLine")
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


# --- Achados da revisão da PR (15/12/2026) -----------------------------------


def _corpo(preparada) -> dict:
    return json.loads(preparada.corpo.decode("utf-8"))


def test_claude_busca_que_nao_termina_nao_vira_resposta_e_leva_o_que_foi_cobrado():
    pausas = [falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=())] * (motores.RETOMADAS_MAX + 1)
    transporte = falso.TransporteGeoFalso(claude=pausas)
    resposta = perguntar("claude", transporte)
    # Texto preliminar não é resposta: sem linha, a pergunta volta na próxima rodada.
    assert transporte.chamadas("claude") == 3 and resposta.desfecho == motores.ERRO
    assert "pausou" in resposta.detalhe and (resposta.tokens_saida, resposta.buscas) == (1800, 3)

    # Falha no meio da retomada: a primeira chamada já foi cobrada.
    meio = perguntar("claude", falso.TransporteGeoFalso(
        claude=[falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=()), falso.erro(529, "overloaded_error")]))
    assert meio.desfecho == motores.TRANSITORIO and (meio.tokens_entrada, meio.tokens_saida) == (9000, 600)

    # Resposta fora do padrão HTTP no meio da retomada: erro, que a coleta não repete, com o que já foi cobrado.
    torta = falso.TransporteGeoFalso(
        claude=[falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=()), RespostaMalformada("IncompleteRead")])
    resposta = perguntar("claude", torta)
    assert torta.chamadas("claude") == 2 and resposta.desfecho == motores.ERRO
    assert (resposta.tokens_entrada, resposta.tokens_saida, resposta.buscas) == (9000, 600, 1)


def test_claude_retomada_que_volta_ou_sai_torta_guarda_o_que_ja_foi_cobrado():
    pausa = falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=())
    # A retomada volta com um motivo de parada que não existe: as duas chamadas foram cobradas, e as duas somam.
    estranha = perguntar("claude", falso.TransporteGeoFalso(claude=[pausa, falso.claude(stop="motivo_novo")]))
    assert (estranha.desfecho, estranha.detalhe) == (motores.ERRO, "parada desconhecida: motivo_novo")
    assert (estranha.tokens_entrada, estranha.tokens_saida, estranha.buscas) == (18000, 1200, 2)

    # A retomada volta em 200 que não é JSON: fica o gasto da primeira.
    pagina = perguntar("claude", falso.TransporteGeoFalso(claude=[pausa, RespostaHttp(200, {}, b"<html>")]))
    assert (pagina.desfecho, pagina.tokens_entrada, pagina.tokens_saida, pagina.buscas) == (motores.ERRO, 9000, 600, 1)

    # A pausa trouxe meio caractere, que a retomada teria de devolver: ela não chega a sair, e fica o gasto da primeira.
    meio = RespostaHttp(200, {}, pausa.corpo.replace(b"Vou pesquisar", b"\\ud800"))
    transporte = falso.TransporteGeoFalso(claude=[meio, falso.claude()])
    resposta = perguntar("claude", transporte)
    assert transporte.chamadas("claude") == 1 and "UTF-8" in resposta.detalhe
    assert (resposta.desfecho, resposta.tokens_entrada, resposta.tokens_saida) == (motores.ERRO, 9000, 600)


def test_fonte_com_endereco_malformado_e_campo_de_texto_nulo_nao_derrubam_nem_viram_texto():
    resposta = perguntar("claude", falso.TransporteGeoFalso(claude=[falso.claude(
        resultados=(("https://[abc/x", "Malformada"), ("https://acme.example/sobre", "Sobre a Acme")))]))
    assert resposta.desfecho == motores.RECEBIDA and [f.dominio for f in resposta.fontes] == ["", "acme.example"]

    # "text": null não pode virar a palavra "None" gravada como resposta.
    for motor, preparada in (("gemini", falso.gemini(None)), ("claude", falso.claude(None, citadas=())),
                             ("chatgpt", falso.chatgpt(None, citadas=())), ("perplexity", falso.perplexity(None))):
        nula = perguntar(motor, falso.TransporteGeoFalso(**{motor: [preparada]}))
        assert (nula.desfecho, nula.detalhe, nula.texto) == (motores.ERRO, "resposta sem texto", ""), motor
    # A chamada sem texto foi cobrada: os tokens seguem na falha.
    assert nula.tokens_entrada == 1200 and nula.custo_informado == 0.0042


def test_claude_sem_contagem_de_busca_no_uso_conta_os_pedidos_de_busca():
    corpo = _corpo(falso.claude())
    del corpo["usage"]["server_tool_use"]
    resposta = perguntar("claude", falso.TransporteGeoFalso(claude=[falso._http(corpo)]))
    assert resposta.desfecho == motores.RECEBIDA and resposta.buscas == 1


def test_chatgpt_cortado_pelo_filtro_de_conteudo_e_recusa():
    corpo = _corpo(falso.chatgpt(situacao="incomplete"))
    corpo["incomplete_details"] = {"reason": "content_filter"}
    resposta = perguntar("chatgpt", falso.TransporteGeoFalso(chatgpt=[falso._http(corpo)]))
    assert resposta.desfecho == motores.RECUSADA and "content_filter" in resposta.detalhe


def test_perplexity_numero_repetido_em_dois_blocos_de_busca_nao_marca_citada():
    corpo = _corpo(falso.perplexity("A Acme é boa [1]. A outra também [2]."))
    corpo["output"].insert(1, {"type": "search_results", "queries": ["segunda busca"], "results": [
        {"id": 1, "url": "https://terceira.example/", "title": "Terceira"}]})
    resposta = perguntar("perplexity", falso.TransporteGeoFalso(perplexity=[falso._http(corpo)]))
    citadas = {f.dominio: f.citada for f in resposta.fontes}
    # O [1] aponta para duas páginas diferentes: não dá para dizer qual foi citada. O [2] é de uma só.
    assert citadas == {"acme.example": False, "rival.example": True, "terceira.example": False}


def test_a_mascara_de_chave_nao_come_palavra_comum_nem_nome_de_modelo():
    falha = perguntar("claude", falso.TransporteGeoFalso(claude=[falso.erro(
        404, "not_found_error", "model: claude-sonnet-4-5-20250929 not found for task-specific disk-usage")]))
    assert "claude-sonnet-4-5-20250929 not found for task-specific disk-usage" in falha.detalhe
    vazou = perguntar("gemini", falso.TransporteGeoFalso(gemini=[falso.erro(
        403, "PERMISSION_DENIED", "API key api_key:AIzaSintetica0123456789_-abc ou sk-ant-sintetica-0123 recusada")]))
    assert "Sintetica" not in vazou.detalhe and "sintetica" not in vazou.detalhe and vazou.detalhe.count("[oculto]") == 2
    # Chave colada depois de letra ou de sublinhado também some.
    colada = perguntar("gemini", falso.TransporteGeoFalso(gemini=[falso.erro(
        403, "PERMISSION_DENIED", "chavesk-Sint3tica0Aa e api_key_sk-proj-Sint3tica-Bb1 e keyAIzaSint3tica-Cc2")]))
    assert "Sint3tica" not in colada.detalhe and colada.detalhe.count("[oculto]") == 3


def test_perplexity_na_forma_da_resposta_real_conta_o_link_do_texto_como_fonte_citada():
    """A forma da primeira resposta real (16/12/2026), com conteúdo sintético: anotações vazias, link no texto."""
    texto = ("A Acme é uma boa opção, e a Rival também.\n\n**Fontes:** [Acme](https://www.acme.example/sobre/) · "
             "[Guia de agências](https://guia.example/agencias?utm_source=perplexity).")
    resultados = [{"id": i, "url": u, "title": f"Resultado {i}", "snippet": "trecho", "source": "web",
                   "date": "2026-11-01", "last_updated": "2026-12-01"}
                  for i, u in enumerate(("https://acme.example/sobre", "https://rival.example/"), 1)]
    corpo = {"id": "resp_sintetica", "object": "response", "status": "completed", "model": "perplexity/sonar",
             "error": None, "incomplete_details": None, "tools": [{"type": "web_search"}],
             "output": [{"type": "search_results", "queries": ["agência sintética", "melhor agência"],
                         "results": resultados},
                        {"type": "message", "id": "msg_1", "role": "assistant", "status": "completed",
                         "content": [{"type": "output_text", "text": texto, "annotations": []}]}],
             "usage": {"input_tokens": 5096, "output_tokens": 504, "total_tokens": 5600,
                       "tool_calls_details": {"search_web": {"cost_usd": 0.0025, "invocation": 1}},
                       "cost": {"currency": "USD", "input_cost": 0.00014, "output_cost": 0.00126,
                                "cache_creation_cost": 0.00113, "tool_calls_cost": 0.0025, "total_cost": 0.00503}}}
    resposta = perguntar("perplexity", falso.TransporteGeoFalso(perplexity=[falso._http(corpo)]))

    assert resposta.desfecho == motores.RECEBIDA and resposta.buscas == 1 and resposta.custo_informado == 0.00503
    assert resposta.consultas == ("agência sintética", "melhor agência")
    # O link para a página que a busca achou marca a fonte como citada (com www e barra final de diferença); a
    # página só consultada fica como consultada; o link que não veio da busca entra como fonte citada.
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [
        ("acme.example", True), ("rival.example", False), ("guia.example", True)]


def test_o_429_do_google_diz_qual_cota_estourou():
    corpo = {"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "You exceeded your current quota.",
                       "details": [{"@type": "type.googleapis.com/google.rpc.QuotaFailure", "violations": [
                           {"quotaMetric": "generativelanguage.googleapis.com/metrica_sintetica",
                            "quotaId": "PedidosPorDiaPorProjeto-FreeTier", "quotaValue": "0"}]},
                           {"@type": "type.googleapis.com/google.rpc.RetryInfo", "retryDelay": "30s"}, "lixo"]}}
    falha = perguntar("gemini", falso.TransporteGeoFalso(gemini=[falso._http(corpo, 429)]))
    assert falha.desfecho == motores.TRANSITORIO
    assert falha.detalhe.endswith("[cota: PedidosPorDiaPorProjeto-FreeTier (limite 0)]")
    # Sem os detalhes, o texto fica como era.
    simples = perguntar("gemini", falso.TransporteGeoFalso(gemini=[falso.erro(429, "RESOURCE_EXHAUSTED")]))
    assert "[cota" not in simples.detalhe


def test_gemini_na_forma_da_resposta_real():
    """A forma das duas primeiras respostas reais (16/12/2026), com conteúdo sintético.

    Sem parte de raciocínio e sem contagem de raciocínio no uso; a parte de texto traz ``thoughtSignature``; o mesmo
    endereço aparece em mais de um trecho; todo trecho é citado por algum apoio.
    """
    redirecionador = "https://vertexaisearch.cloud.google.com/grounding-api-redirect/"
    trechos = [("a1", "acme.example"), ("b2", "rival.example"), ("a1", "acme.example"), ("c3", "guia.example")]
    corpo = {"candidates": [{"index": 0, "finishReason": "STOP",
                             "content": {"role": "model", "parts": [{"text": "A Acme é uma boa opção.",
                                                                     "thoughtSignature": "s" * 224}]},
                             "groundingMetadata": {
                                 "webSearchQueries": ["melhor agência sintética", "agências sintéticas destaque"],
                                 "searchEntryPoint": {"renderedContent": "<div>" + "w" * 50 + "</div>"},
                                 "groundingChunks": [{"web": {"uri": redirecionador + c, "title": t}}
                                                     for c, t in trechos],
                                 "groundingSupports": [
                                     {"segment": {"startIndex": 0, "endIndex": 6, "text": "A Acme"},
                                      "groundingChunkIndices": [0, 1]},
                                     {"segment": {"startIndex": 7, "endIndex": 20, "text": "é uma boa"},
                                      "groundingChunkIndices": [2, 3]}]}}],
             "usageMetadata": {"promptTokenCount": 27, "candidatesTokenCount": 862, "totalTokenCount": 889,
                               "promptTokensDetails": [{"modality": "TEXT", "tokenCount": 27}],
                               "serviceTier": "standard"},
             "modelVersion": "gemini-3.5-flash-lite", "responseId": "resposta-sintetica"}
    resposta = perguntar("gemini", falso.TransporteGeoFalso(gemini=[falso._http(corpo)]))

    assert resposta.desfecho == motores.RECEBIDA and resposta.texto == "A Acme é uma boa opção."
    assert (resposta.tokens_entrada, resposta.tokens_saida, resposta.buscas) == (27, 862, 2)
    # Quatro trechos, três páginas: o endereço repetido é uma fonte só.
    assert [(f.dominio, f.citada) for f in resposta.fontes] == [
        ("acme.example", True), ("rival.example", True), ("guia.example", True)]
    assert "renderedContent" not in json.dumps(resposta.cru)
