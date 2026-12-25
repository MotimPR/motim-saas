#!/usr/bin/env bash
# Ensaio da migração saas_blog_2 (MOT-584) num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_blog/run_local_2.sh
# O que ele monta e confere está no topo do ensaio_2.py. Os mutantes: python -I -X utf8 banco_central/testes/saas_blog/mutantes_2.py
set -euo pipefail
export MSYS_NO_PATHCONV=1 PYTHONUTF8=1
exec python -I -X utf8 "$(cd "$(dirname "$0")" && pwd -W 2>/dev/null || pwd)/ensaio_2.py"
