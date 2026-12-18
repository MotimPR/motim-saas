#!/usr/bin/env bash
# Ensaio da migração cockpit_2 (MOT-477) num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/cockpit/run_local_2.sh
# Aplica o pedaço do auth do Supabase que o ensaio usa, a saas_geo_1 a saas_geo_4 (a regra de saas.e_membro()), as 9
# visões do banco_central da cockpit_1 e as 5 tabelas que a cockpit_2 lê a mais (0_banco_central_minimo_local.sql e
# 0_fila_minimo_local.sql), o pior caso de privilégio padrão, a cockpit_1 e a cockpit_2, e roda o ensaio 2.
# A cockpit_1 vale de onde estiver: em banco_central/migracoes/ com data (depois da #122) ou ainda em a_aplicar/.
# MIGRACAO=<arquivo> troca a cockpit_2 ensaiada: usado para conferir que o ensaio pega erro (mutantes_2.py).
# Sai 0 só se todos os casos derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
set -euo pipefail
export MSYS_NO_PATHCONV=1

aqui="$(cd "$(dirname "$0")" && pwd)"
raiz="$(cd "$aqui/../../.." && pwd)"
mig="$raiz/banco_central/migracoes"
nome="cockpit2-ensaio-$$"

cockpit_1=""
for f in "$mig"/*_cockpit_1_painel_e_atividades.sql "$mig"/a_aplicar/cockpit_1_painel_e_atividades.sql; do
  if [ -f "$f" ]; then cockpit_1="$f"; break; fi
done
if [ -z "$cockpit_1" ]; then
  echo "ENSAIO cockpit_2: a cockpit_1 não foi achada"
  exit 1
fi

docker run -d --rm --name "$nome" -e POSTGRES_PASSWORD=ensaio postgres:17-alpine -c jit=off >/dev/null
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
rodar < "$aqui/0_banco_central_minimo_local.sql"
rodar < "$aqui/0_fila_minimo_local.sql"
rodar < "$raiz/banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"
rodar < "$cockpit_1"
rodar < "${MIGRACAO:-$mig/20261218000509_cockpit_2_fila_de_hoje.sql}"

saida="$(rodar < "$aqui/2_fila_do_dia.sql" 2>&1 || true)"
echo "$saida"
json="$(printf '%s\n' "$saida" | sed -n 's/.*ENSAIO cockpit_2: //p' | head -1)"
if [ -z "$json" ]; then
  echo "ENSAIO cockpit_2 NÃO RODOU"
  exit 1
fi
printf '%s' "$json" | python -I -c '
import json, sys
r = json.load(sys.stdin)
esperado = [f"f{i}" for i in range(1, 12)]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"cockpit_2: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
'
