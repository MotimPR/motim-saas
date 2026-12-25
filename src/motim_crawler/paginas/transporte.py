"""Transporte do GET simples, só com urllib.

- Timeout explícito em toda requisição.
- Redirecionamento NÃO é seguido: um 3xx volta como está, e o cliente o trata
  como inconclusivo. Seguir levaria o pedido a uma página que o robots.txt
  do outro domínio não liberou.
- Lê no máximo ``max_bytes`` (mais um, para saber se cortou).
- Sem cookie, sem Referer, sem disfarce de navegador: só o User-Agent do
  crawler e o Accept de HTML.
- Falha de rede vira ``FalhaRede`` só com o tipo do erro: a mensagem do
  sistema pode repetir a URL.
- Resposta fora do padrão HTTP também vira ``FalhaRede`` só com o tipo: a
  mensagem do erro repete um pedaço da resposta, e o log é público.
"""

from __future__ import annotations

import http.client
import urllib.error
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Requisicao:
    url: str
    cabecalhos: Mapping[str, str]
    timeout: float
    max_bytes: int


@dataclass(frozen=True)
class RespostaPagina:
    status: int
    # URL de onde o corpo veio. Diferente da pedida quando o transporte
    # seguiu um redirecionamento (o de produção nunca segue).
    url_final: str
    cabecalhos: Mapping[str, str] = field(default_factory=dict)
    corpo: bytes = b""
    truncada: bool = False


class FalhaRede(Exception):
    """Timeout ou falha de rede. O cliente a conta como erro, nunca como vazio."""


Transporte = Callable[[Requisicao], RespostaPagina]


class _SemRedirecionar(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: D401
        # None faz o urllib devolver o 3xx como HTTPError, sem seguir.
        return None


def transporte_urllib(requisicao: Requisicao) -> RespostaPagina:
    """O GET de produção. Nunca roda nos testes (a fixture barra o urllib)."""
    opener = urllib.request.build_opener(_SemRedirecionar)
    pedido = urllib.request.Request(requisicao.url, headers=dict(requisicao.cabecalhos), method="GET")
    try:
        with opener.open(pedido, timeout=requisicao.timeout) as resposta:
            corpo = resposta.read(requisicao.max_bytes + 1)
            return RespostaPagina(resposta.status, resposta.geturl(), dict(resposta.headers.items()),
                                  corpo[:requisicao.max_bytes], len(corpo) > requisicao.max_bytes)
    except urllib.error.HTTPError as exc:
        cabecalhos = dict(exc.headers.items()) if exc.headers else {}
        return RespostaPagina(exc.code, requisicao.url, cabecalhos, b"", False)
    except (urllib.error.URLError, TimeoutError, OSError, http.client.HTTPException, ValueError,
            OverflowError) as exc:
        # Sem o erro original encadeado: o do ``http.client`` e o ``ValueError`` da rede citam a resposta.
        raise FalhaRede(type(exc).__name__) from None
