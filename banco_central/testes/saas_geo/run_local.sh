#!/usr/bin/env bash
# Ensaio das migrações saas_geo num Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_geo/run_local.sh
# Etapa 1: aplica a saas_geo_1 e a saas_geo_2 e roda os ensaios 1 e 2. Etapa 2: aplica por cima a saas_geo_3 e roda o
# ensaio 3 (depois da saas_geo_3 o ensaio 1 não vale mais: a conta logada perde o select direto). Etapa 3: aplica por cima
# a saas_geo_4 e roda o ensaio 4 (depois da saas_geo_4 o ensaio 3 não vale mais: o membro de teste dele tem e-mail de conta
# fora de @motim.cc). Etapa 4: sobe o privilégio padrão hostil (saas_clipping/0_privilegio_padrao_hostil.sql) e o da
# service_role (5_privilegio_padrao_hostil_service_role.sql), tira a foto do catálogo (5_foto_antes.sql), aplica a
# saas_geo_5 (MOT-436, aplicada em 17/12/2026, versão 20261217163405) e roda o ensaio 5.
# MIGRACAO=<arquivo> troca a saas_geo_1 ensaiada, MIGRACAO2=<arquivo> troca a saas_geo_2 (MIGRACAO2=<arquivo vazio> ensaia
# sem ela) MIGRACAO3=<arquivo> troca a saas_geo_3 e MIGRACAO4=<arquivo> troca a saas_geo_4 e MIGRACAO5=<arquivo> troca a saas_geo_5: usados para conferir que o ensaio pega erro. Sai 0 só se todos os
# casos dos cinco ensaios derem "ok". O container sai sozinho (--rm) no fim, com ou sem erro.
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

conferir() {
  # $1 = rótulo do ensaio, $2 = saída do psql, $3 = casos esperados separados por vírgula
  local json
  json="$(printf '%s\n' "$2" | sed -n "s/.*ENSAIO $1: //p" | head -1)"
  if [ -z "$json" ]; then
    echo "ENSAIO $1 NÃO RODOU"
    return 1
  fi
  printf '%s' "$json" | ESPERADO="$3" ROTULO="$1" python -I -c '
import json, os, sys
r = json.load(sys.stdin)
esperado = os.environ["ESPERADO"].split(",")
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
rotulo = os.environ["ROTULO"]
print(f"{rotulo}: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
'
}

rodar < "$aqui/0_auth_minimo_local.sql"

rodar < "${MIGRACAO:-$raiz/banco_central/migracoes/20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql}"
rodar < "${MIGRACAO2:-$raiz/banco_central/migracoes/20261216200755_saas_geo_2_toda_coleta_em_respostas.sql}"
codigo=0
saida1="$(rodar < "$aqui/1_acesso_por_membro.sql" 2>&1 || true)"
echo "$saida1"
conferir saas_geo_1 "$saida1" "a1,a2,a3,b1,b2,b3,b4,b5,b6,b7,b8,b9,b10,c1,c2,c3,d1,f1,e1" || codigo=1
saida2="$(rodar < "$aqui/2_toda_coleta.sql" 2>&1 || true)"
echo "$saida2"
conferir saas_geo_2 "$saida2" "g1,g2,g3,g4,g5" || codigo=1

rodar < "${MIGRACAO3:-$raiz/banco_central/migracoes/20261216220343_saas_geo_3_leitura_por_funcao.sql}"
saida3="$(rodar < "$aqui/3_leitura_por_funcao.sql" 2>&1 || true)"
echo "$saida3"
conferir saas_geo_3 "$saida3" "g1,g2,g3,g4,g5,g6,g7,g8,g9,g10,e1" || codigo=1

rodar < "${MIGRACAO4:-$raiz/banco_central/migracoes/20261217025126_saas_geo_4_acesso_por_dominio.sql}"
saida4="$(rodar < "$aqui/4_acesso_por_dominio.sql" 2>&1 || true)"
echo "$saida4"
conferir saas_geo_4 "$saida4" "h1,h2,h3,h4,h5,h6,h7,h8,h9,e1" || codigo=1

rodar < "$raiz/banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"
rodar < "$aqui/5_privilegio_padrao_hostil_service_role.sql"
rodar < "$aqui/5_foto_antes.sql"
rodar < "${MIGRACAO5:-$raiz/banco_central/migracoes/20261217163405_saas_geo_5_classificacoes_e_rotulos.sql}"
saida5="$(rodar < "$aqui/5_classificacoes_e_rotulos.sql" 2>&1 || true)"
echo "$saida5"
conferir saas_geo_5 "$saida5" "k1,k2,k3,k4,k5,k6,k7,k8,k9" || codigo=1
exit "$codigo"
