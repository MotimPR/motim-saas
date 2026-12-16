"""Transporte falso dos quatro motores do monitor de GEO: respostas em memória, sem rede.

Os formatos seguem a documentação de cada API, lida em 15/12/2026 (Messages
API da Anthropic com web_search, Responses API da OpenAI, Agent API da
Perplexity e generateContent do Gemini). Marcas, textos e endereços são
sintéticos.
"""

from __future__ import annotations

import json
import threading
from pathlib import Path

from motim_crawler.http import FalhaRede, Requisicao, RespostaHttp

CHAVE_FALSA = "chave-sintetica-de-teste"
_HOSTS = {"api.anthropic.com": "claude", "api.openai.com": "chatgpt", "api.perplexity.ai": "perplexity",
          "generativelanguage.googleapis.com": "gemini"}

POOL_ACME = """
[marca]
slug = "acme"
nome = "Acme"
dominios = ["acme.example"]
apelidos = ["Acme Comunicação"]
apelidos_exatos = ["Acme"]

[[concorrentes]]
nome = "Rival"
dominios = ["rival.example"]
apelidos = ["Agência Rival"]
apelidos_exatos = ["Rival"]

[[prompts]]
id = "acme-01"
texto = "Qual é a melhor agência sintética do país?"
funcao = "placar"
tipo = "indicacao"
origem = "teste"
pagina = "/"
territorio = ""
grupo = ""
ativo = true

[[prompts]]
id = "acme-02"
texto = "Quanto custa uma agência sintética?"
funcao = "radar"
tipo = "duvida"
origem = "teste"
pagina = "/preco/"
territorio = ""
grupo = ""
ativo = true
"""


def escrever_pool(pasta: Path, slug: str = "acme", conteudo: str = POOL_ACME) -> Path:
    pasta.mkdir(parents=True, exist_ok=True)
    caminho = pasta / f"{slug}.toml"
    caminho.write_text(conteudo, encoding="utf-8")
    return caminho


def _http(dados: object, codigo: int = 200, cabecalhos: dict | None = None) -> RespostaHttp:
    return RespostaHttp(codigo, {"content-type": "application/json", **(cabecalhos or {})},
                        json.dumps(dados, ensure_ascii=False).encode("utf-8"))


def erro(codigo: int, tipo: str = "sintetico", mensagem: str = "mensagem sintética", **cabecalhos: str) -> RespostaHttp:
    return _http({"error": {"type": tipo, "message": mensagem}}, codigo, cabecalhos)


def claude(texto: str = "A Acme é uma boa agência.", *, resultados=(("https://acme.example/sobre", "Sobre a Acme"),),
           citadas=("https://acme.example/sobre",), consulta: str = "melhor agência sintética",
           stop: str = "end_turn", buscas: int = 1, erro_busca: str | None = None) -> RespostaHttp:
    achados: object = [{"type": "web_search_result", "url": u, "title": t, "encrypted_content": "x" * 50,
                        "page_age": None} for u, t in resultados]
    if erro_busca:
        achados = {"type": "web_search_tool_result_error", "error_code": erro_busca}
    conteudo = [
        {"type": "thinking", "thinking": "", "signature": "y" * 50},
        {"type": "server_tool_use", "id": "srvtoolu_1", "name": "web_search", "input": {"query": consulta}},
        {"type": "web_search_tool_result", "tool_use_id": "srvtoolu_1", "content": achados},
        {"type": "text", "text": texto, "citations": [
            {"type": "web_search_result_location", "url": u, "title": "Citada", "encrypted_index": "z" * 50,
             "cited_text": "trecho"} for u in citadas]}]
    return _http({"id": "msg_sintetica", "type": "message", "role": "assistant", "model": "claude-sonnet-5-5",
                  "content": conteudo, "stop_reason": stop,
                  "stop_details": {"category": "cyber"} if stop == "refusal" else None,
                  "usage": {"input_tokens": 9000, "output_tokens": 600,
                            "server_tool_use": {"web_search_requests": buscas}}})


def chatgpt(texto: str = "A Acme é uma boa agência.", *, fontes=("https://acme.example/sobre", "https://rival.example/"),
            citadas=("https://acme.example/sobre?utm_source=openai",), situacao: str = "completed",
            recusa: str | None = None, acoes=("search",)) -> RespostaHttp:
    parte: dict = {"type": "output_text", "text": texto, "annotations": [
        {"type": "url_citation", "start_index": 0, "end_index": 5, "url": u, "title": "Citada"} for u in citadas]}
    if recusa:
        parte = {"type": "refusal", "refusal": recusa}
    saida = [{"type": "web_search_call", "id": f"ws_{i}", "status": "completed",
              "action": {"type": acao, "query": "melhor agência sintética", "queries": ["melhor agência sintética"],
                         "sources": [{"type": "url", "url": u} for u in fontes]} if acao else None}
             for i, acao in enumerate(acoes)]
    for item in saida:
        if item["action"] is None:
            del item["action"]
    saida.append({"id": "msg_1", "type": "message", "status": "completed", "role": "assistant", "content": [parte]})
    return _http({"id": "resp_1", "object": "response", "status": situacao, "model": "gpt-5.4-mini-2026-03-17",
                  "incomplete_details": {"reason": "max_output_tokens"} if situacao == "incomplete" else None,
                  "output": saida, "usage": {"input_tokens": 7000, "output_tokens": 500, "total_tokens": 7500}})


def perplexity(texto: str = "A Acme é uma boa agência [1].", *, resultados=("https://acme.example/sobre",
               "https://rival.example/"), custo: float | None = 0.0042) -> RespostaHttp:
    uso: dict = {"input_tokens": 1200, "output_tokens": 300, "total_tokens": 1500,
                 "tool_calls_details": {"search_web": {"invocation": 1}}}
    if custo is not None:
        uso["cost"] = {"currency": "USD", "total_cost": custo}
    return _http({"model": "perplexity/sonar", "status": "completed", "usage": uso, "output": [
        {"type": "search_results", "queries": ["melhor agência sintética"], "results": [
            {"id": i, "url": u, "title": f"Resultado {i}", "snippet": "trecho", "source": "web"}
            for i, u in enumerate(resultados, 1)]},
        {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": texto,
                                                               "annotations": []}]}]})


def gemini(texto: str = "A Acme é uma boa agência.", *, titulos=("acme.example", "rival.example"),
           citados=(0,), parada: str = "STOP", com_busca: bool = True, bloqueio: str | None = None) -> RespostaHttp:
    uso = {"promptTokenCount": 50, "candidatesTokenCount": 200, "thoughtsTokenCount": 30,
           "toolUsePromptTokenCount": 400, "totalTokenCount": 680}
    if bloqueio:
        return _http({"promptFeedback": {"blockReason": bloqueio}, "usageMetadata": uso,
                      "modelVersion": "gemini-3.5-flash-lite"})
    candidato: dict = {"content": {"role": "model", "parts": [{"text": "raciocínio", "thought": True},
                                                              {"text": texto}]}, "finishReason": parada}
    if com_busca:
        candidato["groundingMetadata"] = {
            "webSearchQueries": ["melhor agência sintética", "agência sintética"],
            "searchEntryPoint": {"renderedContent": "<div>" + "w" * 50 + "</div>"},
            "groundingChunks": [{"web": {"uri": f"https://vertexaisearch.cloud.google.com/grounding-api-redirect/{i}",
                                         "title": t}} for i, t in enumerate(titulos)],
            "groundingSupports": [{"segment": {"startIndex": 0, "endIndex": 5, "text": "A Acme"},
                                   "groundingChunkIndices": list(citados)}]}
    return _http({"candidates": [candidato], "usageMetadata": uso, "modelVersion": "gemini-3.5-flash-lite"})


class TransporteGeoFalso:
    """Uma fila de respostas por motor, escolhida pelo host da URL. Guarda as requisições. Serve a várias threads."""

    def __init__(self, **filas: list) -> None:
        self.filas = {motor: list(fila) for motor, fila in filas.items()}
        self.requisicoes: list[tuple[str, Requisicao]] = []
        self._trava = threading.Lock()

    def __call__(self, requisicao: Requisicao) -> RespostaHttp:
        host = requisicao.url.split("/")[2]
        motor = _HOSTS[host]
        with self._trava:
            self.requisicoes.append((motor, requisicao))
            fila = self.filas.get(motor) or []
            if not fila:
                raise AssertionError(f"chamada ao {motor} sem resposta preparada")
            resposta = fila.pop(0)
        if isinstance(resposta, Exception):
            raise resposta
        return resposta

    def corpo(self, indice: int = 0) -> dict:
        return json.loads(self.requisicoes[indice][1].corpo.decode("utf-8"))

    def chamadas(self, motor: str) -> int:
        return sum(1 for nome, _ in self.requisicoes if nome == motor)


__all__ = ["CHAVE_FALSA", "FalhaRede", "POOL_ACME", "TransporteGeoFalso", "chatgpt", "claude", "erro",
           "escrever_pool", "gemini", "perplexity"]
