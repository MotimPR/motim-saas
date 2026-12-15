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
    # Monitor de GEO (motim_crawler/geo): uma chave por motor de IA; a do Claude é a de cima.
    "MOTIM_OPENAI_TOKEN",
    "MOTIM_PERPLEXITY_TOKEN",
    "MOTIM_GEMINI_TOKEN",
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
    # URL de conexão do Postgres (aplicador de migracoes_pg/): traz a senha.
    "MOTIM_PG_URL",
)

# src/motim_crawler/config.py -> raiz do clone. O banco padrão é ancorado
# nela, nunca na pasta de onde o comando roda ("Onde roda", na proposta): o
# Agendador, o terminal e o lançador partem de pastas diferentes, e um caminho
# relativo criaria um segundo banco vazio. O lançador lê o .env da mesma raiz.
RAIZ_REPOSITORIO = Path(__file__).resolve().parents[2]
CAMINHO_PADRAO_BANCO = RAIZ_REPOSITORIO / "data" / "motim.db"


def caminho_banco(argumento: str | None) -> Path:
    """O argumento da CLI vence; depois MOTIM_DB; depois o padrão, ancorado na raiz do clone."""
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get("MOTIM_DB", "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO_BANCO
