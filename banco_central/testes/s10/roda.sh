#!/usr/bin/env bash
# Roda o roteiro do S10 num Postgres local e descartável, sobre a cadeia real de
# migrações do banco central e os dois rascunhos de design/s10/. Não conecta no
# Supabase e só usa dados inventados.
#
# Uso:
#   PSQL="psql -h /caminho/do/socket" banco_central/testes/s10/roda.sh [pasta_extra]
#
# PSQL é o comando do psql já com a conexão de um superusuário local.
# pasta_extra: de onde vêm as migrações que ainda não estão em
# banco_central/migracoes/ deste ramo (as do banco central, enquanto o ramo não
# recebe a main, e as do S01, enquanto o PR dele não entra):
#   mkdir -p /tmp/cadeia
#   git archive origin/main banco_central/migracoes | tar -x -C /tmp/cadeia --strip-components=2
#   roda.sh /tmp/cadeia
set -euo pipefail

PSQL=${PSQL:-psql}
AQUI=$(cd "$(dirname "$0")" && pwd)
RAIZ=$(cd "$AQUI/../../.." && pwd)
EXTRA=${1:-}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for f in ${EXTRA:+"$EXTRA"/*.sql} "$RAIZ"/banco_central/migracoes/*.sql; do
  [ -f "$f" ] && cp "$f" "$TMP/$(basename "$f")"
done
ls "$TMP" | grep "\.sql\$" | sort > "$TMP/ordem.txt" || true
[ -s "$TMP/ordem.txt" ] || { echo "nenhuma migração achada: passe a pasta da cadeia como argumento"; exit 1; }
grep -q "motor_sinais_base_e_s01" "$TMP/ordem.txt" || { echo "faltam as migrações do S01 na cadeia"; exit 1; }
# Os mesmos valores de teste do roteiro do S01, onde o repositório guarda um marcador no lugar do valor real.
sed -i "s/<removido>/$(printf 'a%.0s' $(seq 64))/" "$TMP"/*cargas_temporarias.sql 2>/dev/null || true
sed -i -e "s/''<turma de referência>''/2000/g" -e "s/'<turma de referência>'/2000/g" \
       -e "s/<ano inicial da janela de época - 6>/1994/g" -e "s/<ano inicial da janela de época - 1>/1999/g" \
       -e "s/<ano final da janela de época + 5>/2015/g" -e "s/<ano final da janela de época>/2010/g" "$TMP"/*.sql

$PSQL -d postgres -q -v ON_ERROR_STOP=1 <<'SQL'
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role; end if;
end $$;
drop database if exists s10_teste;
create database s10_teste;
SQL

n=0
while read -r f; do
  $PSQL -d s10_teste -q -1 -v ON_ERROR_STOP=1 < "$TMP/$f" > /dev/null 2> "$TMP/erro.txt" || { echo "FALHOU ao aplicar $f"; cat "$TMP/erro.txt"; exit 1; }
  n=$((n + 1))
done < "$TMP/ordem.txt"
echo "cadeia aplicada: $n migrações"
for f in s10_captura_rascunho.sql s10_papel_captura_rascunho.sql; do
  $PSQL -d s10_teste -q -1 -v ON_ERROR_STOP=1 < "$RAIZ/design/s10/$f" > /dev/null 2> "$TMP/erro.txt" || { echo "FALHOU ao aplicar $f"; cat "$TMP/erro.txt"; exit 1; }
  echo "rascunho aplicado: $f"
done

esperados=$(grep -c "raise notice 'ok" "$AQUI/1_captura_e_decisao.sql")
if $PSQL -d s10_teste -q -v ON_ERROR_STOP=1 < "$AQUI/1_captura_e_decisao.sql" > "$TMP/saida.txt" 2>&1; then
  passaram=$(grep -c "NOTICE: *ok" "$TMP/saida.txt" || true)
else
  cat "$TMP/saida.txt"; echo "FALHOU: o roteiro do S10 parou no erro acima"; exit 1
fi
[ -n "${MANTER:-}" ] || $PSQL -d postgres -q -c "drop database if exists s10_teste" 2> /dev/null
# O papel s10_captura é do servidor, não do banco: fica criado, sem login.
echo "roteiro do S10: $passaram de $esperados conferências passaram"
[ "$passaram" -eq "$esperados" ] || exit 1
