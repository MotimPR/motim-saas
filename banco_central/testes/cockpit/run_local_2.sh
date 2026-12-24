#!/usr/bin/env bash
# Ensaio da Fila de hoje (cockpit_2, MOT-477) como a cockpit_4 (MOT-499) e a cockpit_6 (MOT-478) a deixaram, num
# Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/cockpit/run_local_2.sh
# Aplica o pedaço do auth do Supabase que o ensaio usa, a saas_geo_1 a saas_geo_4 (a regra de saas.e_membro()), o
# banco_central mínimo das três etapas (0_banco_central_minimo_local.sql, 0_fila_minimo_local.sql e
# 0_relacionamentos_minimo_local.sql), o pior caso de privilégio padrão, a cockpit_1, a cockpit_2, a cockpit_3, uma
# deriva de grant (0_deriva_de_grant.sql) a cockpit_4 e a cockpit_6, e roda o ensaio 2 (a Fila), o ensaio 3 (Relacionamentos, que a cockpit_4 também troca para o filtro único),
# o ensaio 4 (a lapide_contem, com o substituto da tem_lapide do 0_lapide_minimo_local.sql) e o ensaio 6 (a data do
# próximo toque, com a texto_sem_conexao do 0_sem_conexao_minimo_local.sql).
# Cada migração vale de onde estiver: em banco_central/migracoes/ com data ou ainda em a_aplicar/.
# MIGRACAO=<arquivo> troca a cockpit_6 ensaiada, para conferir à mão que o ensaio pega erro.
# Sai 0 só se todos os casos dos quatro ensaios derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
set -euo pipefail
export MSYS_NO_PATHCONV=1

aqui="$(cd "$(dirname "$0")" && pwd)"
raiz="$(cd "$aqui/../../.." && pwd)"
mig="$raiz/banco_central/migracoes"
nome="cockpit2-ensaio-$$"

achar() {  # a migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/
  for f in "$mig"/*_"$1".sql "$mig/a_aplicar/$1.sql"; do
    if [ -f "$f" ]; then echo "$f"; return 0; fi
  done
  echo "ENSAIO cockpit_2: a $1 não foi achada" >&2
  return 1
}
cockpit_1="$(achar cockpit_1_painel_e_atividades)"
cockpit_2="$(achar cockpit_2_fila_de_hoje)"
cockpit_3="$(achar cockpit_3_relacionamentos)"
cockpit_4="$(achar cockpit_4_fila_ajustes)"
cockpit_6="${MIGRACAO:-$(achar cockpit_6_data_do_proximo_toque)}"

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
rodar < "$aqui/0_lapide_minimo_local.sql"
rodar < "$aqui/0_sem_conexao_minimo_local.sql"
rodar < "$raiz/banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"
rodar < "$cockpit_1"
rodar < "$cockpit_2"
rodar < "$cockpit_3"
rodar < "$aqui/0_deriva_de_grant.sql"   # execute a mais antes: só o revoke da cockpit_4 limpa
rodar < "$cockpit_4"
# a mesma deriva antes da cockpit_6, só na Fila: só o revoke dela limpa
rodar <<< "grant execute on function cockpit.ler_fila_do_dia(date) to public, anon, service_role;"
rodar < "$cockpit_6"

rc=0
for caso in "2_fila_do_dia:cockpit_2:f:14" "3_relacionamentos:cockpit_3:r:12" "4_lapide_contem:cockpit_4:l:7" \
            "6_data_do_proximo_toque:cockpit_6:d:8"; do
  IFS=: read -r arq rotulo letra total <<< "$caso"
  saida="$(rodar < "$aqui/$arq.sql" 2>&1 || true)"
  echo "$saida"
  json="$(printf '%s\n' "$saida" | sed -n "s/.*ENSAIO $rotulo: //p" | head -1)"
  if [ -z "$json" ]; then
    echo "ENSAIO $rotulo NÃO RODOU"
    rc=1
    continue
  fi
  printf '%s' "$json" | python -I -c '
import json, sys
rotulo, letra, total = sys.argv[1], sys.argv[2], int(sys.argv[3])
r = json.load(sys.stdin)
esperado = [f"{letra}{i}" for i in range(1, total + 1)]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"{rotulo} (com a cockpit_4 e a cockpit_6): casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
' "$rotulo" "$letra" "$total" || rc=1
done
exit $rc
