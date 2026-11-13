"""Configuração lida do ambiente.

As chaves de API ficam num .env fora do git e do vault. Este PR não usa
nenhuma, mas a lista mora aqui para que os testes apaguem todas.
"""

from __future__ import annotations

import os
from pathlib import Path

CHAVES_AMBIENTE: tuple[str, ...] = (
    "BRAVE_SEARCH_API_KEY",
    "APOLLO_API_KEY",
    "HUBSPOT_ACCESS_TOKEN",
    "IA_API_KEY",
    "MOTIM_LAPIDE_SEGREDO",
)

CAMINHO_PADRAO_BANCO = Path("data") / "motim.db"


def caminho_banco(argumento: str | None) -> Path:
    """O argumento da CLI vence; depois MOTIM_DB; depois o padrão."""
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get("MOTIM_DB", "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO_BANCO
