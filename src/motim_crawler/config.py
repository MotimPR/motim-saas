"""Configuração lida do ambiente.

As chaves de API ficam num .env fora do git e do vault. A lista mora aqui
para que os testes apaguem todas.
"""

from __future__ import annotations

import os
from pathlib import Path

CHAVES_AMBIENTE: tuple[str, ...] = (
    "MOTIM_BRAVE_TOKEN",
    "APOLLO_API_KEY",
    "MOTIM_HUBSPOT_TOKEN",
    "MOTIM_ANTHROPIC_TOKEN",
    "MOTIM_LAPIDE_SEGREDO",
    # Canais do alerta (Slack e e-mail de reserva): a URL do webhook e a senha
    # do SMTP são segredo; o resto não é, mas também sai do ambiente nos testes.
    "MOTIM_SLACK_WEBHOOK",
    "MOTIM_SLACK_MENCAO",
    "MOTIM_SMTP_SERVIDOR",
    "MOTIM_SMTP_PORTA",
    "MOTIM_SMTP_SEGURANCA",
    "MOTIM_SMTP_USUARIO",
    "MOTIM_SMTP_SENHA",
    "MOTIM_ALERTA_REMETENTE",
    "MOTIM_ALERTA_DESTINATARIO",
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
