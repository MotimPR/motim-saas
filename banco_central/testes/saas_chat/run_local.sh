#!/usr/bin/env bash
# Ensaio das migrações saas_chat_1 (MOT-539) e saas_chat_2 (MOT-543) num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_chat/run_local.sh
# O que ele monta e confere está no topo do ensaio_1.py. Os mutantes: python -I banco_central/testes/saas_chat/mutantes_1.py
set -euo pipefail
export MSYS_NO_PATHCONV=1 PYTHONUTF8=1
exec python -I -X utf8 "$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || pwd)/ensaio_1.py"
