"""Transporte HTTP comum aos clientes de API (HubSpot, Brave), só com urllib.

O transporte é injetável: os testes usam um falso em memória e uma fixture
barra o urllib real. Regras que valem para todo cliente:
- timeout explícito em toda requisição;
- redirecionamento não é seguido, porque um 3xx levaria o cabeçalho com a
  chave para outro endereço;
- falha de rede vira ``FalhaRede`` só com o tipo do erro: a mensagem do
  sistema pode repetir a URL inteira;
- resposta fora do padrão HTTP vira ``RespostaMalformada``, também só com o
  tipo: a mensagem do erro repete um pedaço da resposta, e o log é público.
"""

from __future__ import annotations

import http.client
import urllib.error
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import dataclass


@dataclass(frozen=True)
class Requisicao:
    metodo: str
    url: str
    cabecalhos: Mapping[str, str]
    corpo: bytes | None
    timeout: float


@dataclass(frozen=True)
class RespostaHttp:
    status: int
    cabecalhos: Mapping[str, str]
    corpo: bytes


class FalhaRede(Exception):
    """Timeout ou falha de rede no transporte. O cliente a trata como transitória."""


class RespostaMalformada(FalhaRede):
    """O servidor respondeu fora do padrão HTTP: linha de status, cabeçalho ou corpo que não se lê.

    É uma ``FalhaRede``, para nenhum cliente cair com ela. Quem paga por chamada a separa da queda de rede: aqui o
    servidor respondeu, e pode ter cobrado.
    """


Transporte = Callable[[Requisicao], RespostaHttp]


class _SemRedirecionamento(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: D401
        # Devolver None faz o urllib levantar HTTPError com o 3xx, que o
        # cliente trata como resposta inválida. A chave não sai do host.
        return None


def transporte_urllib(req: Requisicao) -> RespostaHttp:
    """Transporte real, com urllib. Os testes nunca o usam (há fixture que o barra)."""
    pedido = urllib.request.Request(req.url, data=req.corpo, method=req.metodo, headers=dict(req.cabecalhos))
    abridor = urllib.request.build_opener(_SemRedirecionamento)
    try:
        with abridor.open(pedido, timeout=req.timeout) as resposta:
            return RespostaHttp(resposta.status, dict(resposta.headers.items()), resposta.read())
    except urllib.error.HTTPError as exc:
        try:
            corpo = exc.read() or b""
        except Exception:
            corpo = b""
        cabecalhos = dict(exc.headers.items()) if exc.headers is not None else {}
        return RespostaHttp(exc.code, cabecalhos, corpo)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        # Só o tipo do erro: a mensagem do sistema pode trazer o endereço.
        raise FalhaRede(type(exc).__name__) from None
    except (http.client.HTTPException, ValueError, OverflowError) as exc:
        # Só o tipo, e sem o erro original encadeado: a mensagem dele traz um pedaço da resposta.
        raise RespostaMalformada(type(exc).__name__) from None


def cabecalho(cabecalhos: Mapping[str, str], nome: str) -> str | None:
    """Valor de um cabeçalho, sem diferença de caixa no nome."""
    alvo = nome.lower()
    for chave, valor in cabecalhos.items():
        if chave.lower() == alvo:
            return valor
    return None


def ler_retry_after(valor: str | None) -> float | None:
    """Retry-After em segundos; data HTTP ou valor ilegível valem como ausente."""
    if valor is None:
        return None
    try:
        segundos = float(valor.strip())
    except ValueError:
        return None
    return segundos if segundos >= 0 else None


def chave_bem_formada(valor: str) -> bool:
    """Chave sem espaço nem caractere de controle (quebra de linha injetaria cabeçalho)."""
    return bool(valor) and not any(c.isspace() or ord(c) < 33 for c in valor)
