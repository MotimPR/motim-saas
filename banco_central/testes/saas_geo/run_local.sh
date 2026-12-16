#!/usr/bin/env bash
# Ensaio da migração saas_geo_1 num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_geo/run_local.sh
# MIGRACAO=<arquivo> troca a migração ensaiada (usado para conferir que o ensaio pega erro).
# Sai 0 só se todos os casos do ensaio derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
set -euo pipefail
export MSYS_NO_PATHCONV=1

aqui="$(cd "$(dirname "$0")" && pwd)"
raiz="$(cd "$aqui/../../.." && pwd)"
nome="saas-geo-ensaio-$$"

docker run -d --rm --name "$nome" -e POSTGRES_PASSWORD=ensaio postgres:17-alpine >/dev/null
trap 'docker rm -fv "$nome" >/dev/null 2>&1 || true' EXIT

for _ in $(seq 1 60); do
  docker exec "$nome" pg_isready -U postgres -q && break
  sleep 1
done
sleep 2

rodar() { docker exec -i "$nome" psql -U postgres -v ON_ERROR_STOP=1 -q "$@"; }

rodar < "$aqui/0_auth_minimo_local.sql"
rodar < "${MIGRACAO:-$raiz/banco_central/migracoes/a_aplicar/saas_geo_1_membros_e_presenca_em_ia.sql}"
saida="$(rodar < "$aqui/1_acesso_por_membro.sql" 2>&1 || true)"
echo "$saida"

json="$(printf '%s\n' "$saida" | sed -n 's/.*ENSAIO saas_geo_1: //p' | head -1)"
if [ -z "$json" ]; then
  echo "ENSAIO NÃO RODOU"
  exit 1
fi
printf '%s' "$json" | python -I -c '
import json, sys
r = json.load(sys.stdin)
esperado = ["a1","a2","a3","b1","b2","b3","b4","b5","b6","b7","b8","b9","b10","c1","c2","c3","d1","f1","e1"]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"casos: {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
'
