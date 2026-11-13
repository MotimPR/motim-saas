"""Relógio injetável.

Toda função que depende de data recebe um relógio, para que os testes fixem o
tempo. Datas vão para o banco em ISO 8601, sempre em UTC.
"""

from __future__ import annotations

from collections.abc import Callable
from datetime import datetime, timezone

Relogio = Callable[[], datetime]


def relogio_sistema() -> datetime:
    return datetime.now(timezone.utc)


def relogio_fixo(momento: datetime) -> Relogio:
    """Relógio parado num instante, para testes."""
    if momento.tzinfo is None:
        raise ValueError("o relógio fixo precisa de fuso horário")

    def _agora() -> datetime:
        return momento

    return _agora


def iso(momento: datetime) -> str:
    """Formata em ISO 8601 UTC com segundos, o formato que o banco aceita."""
    if momento.tzinfo is None:
        raise ValueError("data sem fuso horário não entra no banco")
    return momento.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def agora_iso(relogio: Relogio) -> str:
    return iso(relogio())


def ler_iso(texto: str) -> datetime:
    return datetime.strptime(texto, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
