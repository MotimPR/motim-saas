"""Fixtures comuns. Sem rede, sem credencial e sem nome real."""

from __future__ import annotations

import os
import re
import socket

import pytest

from motim_crawler.config import CHAVES_AMBIENTE

_CHAVE_SUSPEITA = re.compile(r"(_API_KEY|_TOKEN|_SECRET|_SEGREDO)$")


@pytest.fixture(autouse=True)
def sem_credencial_nem_rede(monkeypatch: pytest.MonkeyPatch) -> None:
    """Apaga as chaves do ambiente e bloqueia qualquer conexão de rede."""
    for nome in list(os.environ):
        if nome in CHAVES_AMBIENTE or _CHAVE_SUSPEITA.search(nome) or nome == "MOTIM_DB":
            monkeypatch.delenv(nome, raising=False)

    def _sem_rede(*args, **kwargs):
        raise AssertionError("teste tentou abrir conexão de rede")

    monkeypatch.setattr(socket, "create_connection", _sem_rede)
    monkeypatch.setattr(socket.socket, "connect", _sem_rede)
