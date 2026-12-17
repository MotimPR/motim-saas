#!/usr/bin/env bash
# Ensaio da migração saas_clipping_1 (MOT-430) num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_clipping/run_local.sh
# Aplica o pedaço do auth do Supabase que o ensaio usa (saas_geo/0_auth_minimo_local.sql), a saas_geo_1 a saas_geo_4 (a
# regra de saas.e_membro() que vale em produção desde 17/12/2026) e a saas_clipping_1, e roda o ensaio 1.
# MIGRACAO=<arquivo> troca a saas_clipping_1 ensaiada: usado para conferir que o ensaio pega erro (mutantes_1.py).
# Sai 0 só se todos os casos derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
set -euo pipefail
export MSYS_NO_PATHCONV=1

aqui="$(cd "$(dirname "$0")" && pwd)"
raiz="$(cd "$aqui/../../.." && pwd)"
mig="$raiz/banco_central/migracoes"
nome="saas-clipping-ensaio-$$"

docker run -d --rm --name "$nome" -e POSTGRES_PASSWORD=ensaio postgres:17-alpine postgres -c jit=off >/dev/null  # jit=off como na produção (MOT-447)
trap 'docker rm -fv "$nome" >/dev/null 2>&1 || true' EXIT

for _ in $(seq 1 60); do
  docker exec "$nome" pg_isready -U postgres -q && break
  sleep 1
done
sleep 2

rodar() { docker exec -i "$nome" psql -U postgres -v ON_ERROR_STOP=1 -q "$@"; }

rodar < "$raiz/banco_central/testes/saas_geo/0_auth_minimo_local.sql"
rodar < "$mig/20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql"
rodar < "$mig/20261216200755_saas_geo_2_toda_coleta_em_respostas.sql"
rodar < "$mig/20261216220343_saas_geo_3_leitura_por_funcao.sql"
rodar < "$mig/20261217025126_saas_geo_4_acesso_por_dominio.sql"
rodar < "$aqui/0_privilegio_padrao_hostil.sql"
rodar < "${MIGRACAO:-$mig/20261217144216_saas_clipping_1_materias_e_checagens.sql}"

saida="$(rodar < "$aqui/1_materias_e_checagens.sql" 2>&1 || true)"
echo "$saida"
json="$(printf '%s\n' "$saida" | sed -n 's/.*ENSAIO saas_clipping_1: //p' | head -1)"
if [ -z "$json" ]; then
  echo "ENSAIO saas_clipping_1 NÃO RODOU"
  exit 1
fi
printf '%s' "$json" | python -I -c '
import json, sys
r = json.load(sys.stdin)
esperado = "c1,c2,c3,c4,c5,c6,c7,c8,c9,c10,c11,c12".split(",")
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"saas_clipping_1: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
'
