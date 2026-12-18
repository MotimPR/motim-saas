#!/usr/bin/env bash
# Ensaios das migrações saas_clipping_1 (MOT-430) e saas_clipping_2 (MOT-479) num Postgres 17 descartável (Docker), sem
# tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_clipping/run_local.sh [1] [2]   (sem argumento, os dois)
# Aplica o pedaço do auth do Supabase que o ensaio usa (saas_geo/0_auth_minimo_local.sql), a saas_geo_1 a saas_geo_4 (a
# regra de saas.e_membro() que vale em produção desde 17/12/2026) e a saas_clipping_1, e roda o ensaio 1; depois aplica
# a saas_clipping_2 e roda o ensaio 2, com a tabela casos_url_canonica.json (a mesma do teste do Python).
# MIGRACAO=<arquivo> troca a saas_clipping_1 ensaiada e MIGRACAO2=<arquivo> a saas_clipping_2: usados para conferir que
# os ensaios pegam erro (mutantes_1.py e mutantes_2.py).
# Sai 0 só se todos os casos dos ensaios pedidos derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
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

conferir() {  # $1 = número do ensaio; lê a saída do psql na entrada
  local saida json
  saida="$(cat)"
  echo "$saida"
  json="$(printf '%s\n' "$saida" | sed -n "s/.*ENSAIO saas_clipping_$1: //p" | head -1)"
  if [ -z "$json" ]; then
    echo "ENSAIO saas_clipping_$1 NÃO RODOU"
    return 1
  fi
  printf '%s' "$json" | python -I -c '
import json, sys
r = json.load(sys.stdin)
esperado = [f"c{i}" for i in range(1, 13)]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"saas_clipping_{sys.argv[1]}: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
' "$1"
}

ensaios="${*:-1 2}"
rc=0
case " $ensaios " in *" 1 "*)
  { rodar < "$aqui/1_materias_e_checagens.sql" 2>&1 || true; } | conferir 1 || rc=1 ;;
esac
case " $ensaios " in *" 2 "*)
  # Para a saas_clipping_2, também o privilégio padrão que dá tudo à service_role: o revoke que a esquecer é pego no
  # c2 e no c4. Produção não tem privilégio padrão no esquema clipping (pg_default_acl medido em 17/12/2026: só public,
  # storage, graphql e afins); aqui ele vale para todo esquema, o caso mais duro. Vem depois do ensaio 1.
  rodar < "$raiz/banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql"
  rodar < "${MIGRACAO2:-$mig/20261218003953_saas_clipping_2_gravar_por_cliente.sql}"
  casos="$(python -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1], encoding="utf-8")), ensure_ascii=True))' "$aqui/casos_url_canonica.json")"
  { { printf "select set_config('ensaio.casos_url', :'casos', false);\n"; cat "$aqui/2_gravar_por_cliente.sql"; } \
      | rodar -v casos="$casos" 2>&1 || true; } | conferir 2 || rc=1 ;;
esac
exit $rc
