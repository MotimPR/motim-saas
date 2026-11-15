"""Brave falsa para os testes: transporte em memória com o formato da busca web.

As respostas seguem a forma da Brave Search API (``query.more_results_available``,
``web.results`` com ``title``, ``url``, ``description``, ``page_age``), com
dados sintéticos e sem nome real.
"""

from __future__ import annotations

import json
from collections.abc import Callable
from dataclasses import dataclass, field
from urllib.parse import parse_qsl, urlsplit

from motim_crawler.brave.config import ConfigApi
from motim_crawler.http import Requisicao, RespostaHttp

TOKEN_FALSO = "BSA-chave-sintetica-de-teste-0000"
API_TESTE = ConfigApi(count_max=3, offset_max=2, intervalo_minimo_segundos=0.0, timeout_segundos=5.0)


def resultado(slug: str, titulo: str, trecho: str = "", *, url: str | None = None, data: str | None = "2026-10-01T00:00:00") -> dict:
    item = {"type": "search_result", "title": titulo, "url": url or f"https://br.linkedin.com/in/{slug}",
            "description": trecho, "language": "pt", "family_friendly": True}
    if data:
        item["page_age"] = data
    return item


def pagina(resultados: list[dict], mais: bool, consulta: str = "consulta sintética") -> dict:
    return {"type": "search", "query": {"original": consulta, "more_results_available": mais},
            "web": {"type": "search", "results": resultados}}


def resposta(status: int, dados=None, cabecalhos=None) -> RespostaHttp:
    corpo = b"" if dados is None else json.dumps(dados).encode("utf-8")
    return RespostaHttp(status, cabecalhos or {"Content-Type": "application/json"}, corpo)


def erro_brave(status: int, codigo: str = "RATE_LIMITED", cabecalhos=None) -> RespostaHttp:
    return resposta(status, {"type": "ErrorResponse",
                             "error": {"id": "0000", "status": status, "code": codigo,
                                       "detail": "detalhe sintético que pode ecoar a consulta"}}, cabecalhos)


class FilaDeRespostas:
    """Transporte que devolve respostas na ordem e grava as requisições."""

    def __init__(self, *respostas) -> None:
        self.respostas = list(respostas)
        self.requisicoes: list[Requisicao] = []

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        if not self.respostas:
            raise AssertionError(f"chamada não programada: {req.metodo} {urlsplit(req.url).path}")
        proxima = self.respostas.pop(0)
        if isinstance(proxima, BaseException):
            raise proxima
        return proxima


def parametros(req: Requisicao) -> dict[str, str]:
    return dict(parse_qsl(urlsplit(req.url).query))


@dataclass
class BraveFalsa:
    """Índice em memória: cada texto de consulta tem a sua lista de resultados.

    Pagina pelo ``count`` e ``offset`` pedidos e diz ``more_results_available``
    enquanto houver resultado além da página. Consulta desconhecida volta vazia.
    """

    indice: dict[str, list[dict]] = field(default_factory=dict)
    requisicoes: list[Requisicao] = field(default_factory=list)
    # Gancho que roda antes de cada requisição: pode devolver uma resposta.
    antes: Callable[[Requisicao], RespostaHttp | None] | None = None

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        assert req.metodo == "GET" and req.timeout > 0
        assert req.cabecalhos.get("X-Subscription-Token") == TOKEN_FALSO
        assert TOKEN_FALSO not in req.url, "a chave nunca vai na URL"
        if self.antes is not None:
            desvio = self.antes(req)
            if desvio is not None:
                return desvio
        p = parametros(req)
        count, offset = int(p["count"]), int(p["offset"])
        todos = self.indice.get(p["q"], [])
        fatia = todos[offset * count:(offset + 1) * count]
        return resposta(200, pagina(fatia, (offset + 1) * count < len(todos), p["q"]),
                        {"Content-Type": "application/json", "X-RateLimit-Remaining": "0, 990"})

    def chamadas(self, consulta: str | None = None) -> list[dict[str, str]]:
        todas = [parametros(r) for r in self.requisicoes]
        return [p for p in todas if consulta is None or p["q"] == consulta]
