#!/usr/bin/env bash
# Ensaio da migração cockpit_3 (MOT-496) num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/cockpit/run_local_3.sh
# Aplica o pedaço do auth do Supabase que o ensaio usa, a saas_geo_1 a saas_geo_4 (a regra de saas.e_membro()), o
# banco_central mínimo (0_banco_central_minimo_local.sql, 0_fila_minimo_local.sql e 0_relacionamentos_minimo_local.sql),
# o pior caso de privilégio padrão, a cockpit_1, a cockpit_2 e a cockpit_3, e roda o ensaio 3.
# A cockpit_1 e a cockpit_2 valem de onde estiverem: em banco_central/migracoes/ com data ou ainda em a_aplicar/. A
# cockpit_3 vale de a_aplicar/ ou, depois de aplicada, de banco_central/migracoes/ com data.
# MIGRACAO=<arquivo> troca a cockpit_3 ensaiada: usado para conferir que o ensaio pega erro (mutantes_3.py).
# Sai 0 só se todos os casos derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
set -euo pipefail
export MSYS_NO_PATHCONV=1

aqui="$(cd "$(dirname "$0")" && pwd)"
raiz="$(cd "$aqui/../../.." && pwd)"
mig="$raiz/banco_central/migracoes"
nome="cockpit3-ensaio-$$"

achar() {  # a migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/
  for f in "$mig"/*_"$1".sql "$mig/a_aplicar/$1.sql"; do
    if [ -f "$f" ]; then echo "$f"; return 0; fi
  done
  echo "ENSAIO cockpit_3: a $1 não foi achada" >&2
  return 1
}
cockpit_1="$(achar cockpit_1_painel_e_atividades)"
cockpit_2="$(achar cockpit_2_fila_de_hoje)"
cockpit_3="${MIGRACAO:-$(achar cockpit_3_relacionamentos)}"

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
rodar < "$aqui/0_relacionamentos_minimo_local.sql"
rodar < "$raiz/banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"
rodar < "$cockpit_1"
rodar < "$cockpit_2"
rodar < "$cockpit_3"

saida="$(rodar < "$aqui/3_relacionamentos.sql" 2>&1 || true)"
echo "$saida"
json="$(printf '%s\n' "$saida" | sed -n 's/.*ENSAIO cockpit_3: //p' | head -1)"
if [ -z "$json" ]; then
  echo "ENSAIO cockpit_3 NÃO RODOU"
  exit 1
fi
printf '%s' "$json" | python -I -c '
import json, sys
r = json.load(sys.stdin)
esperado = [f"r{i}" for i in range(1, 13)]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"cockpit_3: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
'
