"""Transporte falso da Messages API da Anthropic: respostas em memória, sem rede.

O formato segue a resposta da API (content com blocos de texto, stop_reason e
usage). As respostas são sintéticas.
"""

from __future__ import annotations

import json

from motim_crawler.http import FalhaRede, Requisicao, RespostaHttp

# Chave sintética, só para os testes; nunca uma chave real.
CHAVE_FALSA = "chave-sintetica-de-teste"


def mensagem(texto: str, *, stop_reason: str = "end_turn", entrada: int = 120, saida: int = 40) -> bytes:
    return json.dumps({
        "id": "msg_sintetica", "type": "message", "role": "assistant", "model": "claude-haiku-5-5",
        "content": [{"type": "thinking", "thinking": ""}, {"type": "text", "text": texto}],
        "stop_reason": stop_reason, "usage": {"input_tokens": entrada, "output_tokens": saida},
    }).encode("utf-8")


class TransporteAnthropicFalso:
    """Devolve as respostas na ordem; guarda as requisições."""

    def __init__(self, *respostas: RespostaHttp | Exception) -> None:
        self.respostas = list(respostas)
        self.requisicoes: list[Requisicao] = []

    def __call__(self, requisicao: Requisicao) -> RespostaHttp:
        self.requisicoes.append(requisicao)
        if not self.respostas:
            raise AssertionError("chamada sem resposta preparada")
        resposta = self.respostas.pop(0)
        if isinstance(resposta, Exception):
            raise resposta
        return resposta

    def corpo(self, indice: int = 0) -> dict:
        return json.loads(self.requisicoes[indice].corpo.decode("utf-8"))


def ok(texto: str, **kw) -> RespostaHttp:
    return RespostaHttp(200, {"content-type": "application/json"}, mensagem(texto, **kw))


def status(codigo: int) -> RespostaHttp:
    return RespostaHttp(codigo, {"content-type": "application/json"},
                        b'{"type": "error", "error": {"type": "x", "message": "sintetico"}}')


__all__ = ["CHAVE_FALSA", "FalhaRede", "TransporteAnthropicFalso", "mensagem", "ok", "status"]
