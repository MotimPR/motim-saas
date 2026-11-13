"""Protocolo de adaptador de fonte.

Este PR não tem cliente de API. Um adaptador é a única peça que faz chamada
de rede, e a etapa só o chama com ``--apply``. Os desfechos de erro têm tipo:
- ``ErroTransitorio``: a consulta fica com erro e a rodada segue;
- ``ErroCota`` (429, cota do dia): a consulta e as restantes ficam pendentes e
  a rodada para; a seguinte começa por elas;
- ``ErroConta`` (403, chave inválida, plano): aborta a rodada.
Erro nunca vira zero: consulta com erro não conta como "sem resultado".
Sem fallback nem escalonamento para outra fonte.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol, runtime_checkable


@dataclass(frozen=True)
class Consulta:
    id: int
    fonte: str
    texto: str
    tier: int


@dataclass(frozen=True)
class ItemBusca:
    titulo: str
    trecho: str
    url: str


@dataclass(frozen=True)
class ResultadoBusca:
    itens: list[ItemBusca] = field(default_factory=list)
    chamadas: int = 1
    http_status: int | None = 200


class ErroFonte(Exception):
    """Base dos erros de fonte. A mensagem não leva segredo nem dado pessoal."""

    def __init__(self, mensagem: str, *, http_status: int | None = None, chamadas: int = 1) -> None:
        super().__init__(mensagem)
        self.http_status = http_status
        self.chamadas = chamadas


class ErroTransitorio(ErroFonte):
    pass


class ErroCota(ErroFonte):
    pass


class ErroConta(ErroFonte):
    pass


class ErroEstrutura(ErroFonte):
    """A resposta veio com status bom e forma errada. Conta como erro, nunca como vazio."""


@runtime_checkable
class AdaptadorFonte(Protocol):
    codigo: str

    def buscar(self, consulta: Consulta) -> ResultadoBusca:
        """Roda uma consulta na fonte. Única operação com chamada externa."""
        ...


def conferir_estrutura(resultado: object) -> ResultadoBusca:
    """Confere a resposta pela estrutura esperada, não só pelo status."""
    if not isinstance(resultado, ResultadoBusca):
        raise ErroEstrutura(f"resposta de tipo inesperado: {type(resultado).__name__}")
    if not isinstance(resultado.itens, list) or not all(isinstance(i, ItemBusca) for i in resultado.itens):
        raise ErroEstrutura("itens fora do formato esperado", http_status=resultado.http_status)
    return resultado
