#!/usr/bin/env bash
# Testes da cópia diária da Central no banco (banco_central.carga_central_diaria), num Postgres local e descartável,
# sobre a cadeia real de migrações (com as de migracoes/a_aplicar/). Não conecta no Supabase; só dado inventado.
#
# A cadeia é montada pelo roda.sh do S01 (que também roda os testes do S01) e mantida com MANTER=1; cada teste daqui
# roda numa cópia dela.
#
# Uso, da raiz do repositório: bash banco_central/testes/roda_no_docker.sh copia_diaria
#   ou, com um Postgres local: PSQL="psql -h /caminho/do/socket" bash banco_central/testes/copia_diaria/roda.sh
set -euo pipefail

PSQL=${PSQL:-psql}
AQUI=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

MANTER=1 PSQL="$PSQL" bash "$AQUI/../s01/roda.sh" > "$TMP/s01.txt" 2>&1 || { cat "$TMP/s01.txt"; echo "FALHOU a cadeia (roda.sh do S01)"; exit 1; }
grep -E "^cadeia aplicada" "$TMP/s01.txt"

# o 3_sem_conexao.sql executa o arquivo da repositorio_19 (a correção de dado e as travas): com data ou ainda em a_aplicar/
MIGRACAO_19=$(ls "$AQUI"/../../migracoes/*_repositorio_19_*.sql "$AQUI"/../../migracoes/a_aplicar/repositorio_19_*.sql 2> /dev/null | head -1 || true)
[ -n "$MIGRACAO_19" ] || { echo "FALHOU: não achei a migração repositorio_19"; exit 1; }
export MIGRACAO_19

# o 4_fila_de_cadencia.sql executa o cadastro da aba, tirado do arquivo da repositorio_20
MIGRACAO_20=$(ls "$AQUI"/../../migracoes/*_repositorio_20_*.sql "$AQUI"/../../migracoes/a_aplicar/repositorio_20_*.sql 2> /dev/null | head -1 || true)
[ -n "$MIGRACAO_20" ] || { echo "FALHOU: não achei a migração repositorio_20"; exit 1; }
export MIGRACAO_20

# o 5_marca_do_cockpit.sql executa o arquivo da repositorio_21, para provar as travas
MIGRACAO_21=$(ls "$AQUI"/../../migracoes/*_repositorio_21_*.sql "$AQUI"/../../migracoes/a_aplicar/repositorio_21_*.sql 2> /dev/null | head -1 || true)
[ -n "$MIGRACAO_21" ] || { echo "FALHOU: não achei a migração repositorio_21"; exit 1; }
export MIGRACAO_21

# o 6_nao_quero_e_aviso.sql executa o arquivo da repositorio_23, para provar as travas; o 3_sem_conexao.sql desfaz as trocas dela
MIGRACAO_23=$(ls "$AQUI"/../../migracoes/*_repositorio_23_*.sql "$AQUI"/../../migracoes/a_aplicar/repositorio_23_*.sql 2> /dev/null | head -1 || true)
[ -n "$MIGRACAO_23" ] || { echo "FALHOU: não achei a migração repositorio_23"; exit 1; }
export MIGRACAO_23

# o 7_consertos_da_copia.sql executa o arquivo da repositorio_24, para provar as travas; o 3_sem_conexao.sql desfaz as trocas dela
MIGRACAO_24=$(ls "$AQUI"/../../migracoes/*_repositorio_24_*.sql "$AQUI"/../../migracoes/a_aplicar/repositorio_24_*.sql 2> /dev/null | head -1 || true)
[ -n "$MIGRACAO_24" ] || { echo "FALHOU: não achei a migração repositorio_24"; exit 1; }
export MIGRACAO_24

falhas=0
for t in "$AQUI"/[1-9]_*.sql; do
  [ -f "$t" ] || continue
  nome=$(basename "$t" .sql)
  $PSQL -d postgres -q -v ON_ERROR_STOP=1 -c "drop database if exists copia_teste_caso" -c "create database copia_teste_caso template s01_teste_base" 2> /dev/null
  if $PSQL -d copia_teste_caso -q -v ON_ERROR_STOP=1 < "$t" > "$TMP/saida.txt" 2>&1; then
    grep -E "^(psql:.*)?NOTICE" "$TMP/saida.txt" | sed 's/^.*NOTICE: */  /' || true
    echo "passou: $nome"
  else
    cat "$TMP/saida.txt"; echo "FALHOU: $nome"; falhas=$((falhas + 1))
  fi
done
$PSQL -d postgres -q -c "drop database if exists copia_teste_caso" -c "drop database if exists s01_teste_base" 2> /dev/null
[ "$falhas" -eq 0 ] && echo "todos os testes da cópia diária passaram" || { echo "$falhas arquivo(s) com falha"; exit 1; }
