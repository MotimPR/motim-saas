#!/usr/bin/env bash
# Roda os testes do S01 num Postgres local e descartável, sobre a cadeia real de
# migrações do banco central. Não conecta no Supabase e só usa dados inventados.
#
# Uso:
#   PSQL="psql -h /caminho/do/socket" banco_central/testes/s01/roda.sh [pasta_extra]
#
# pasta_extra: de onde vêm as migrações que ainda não estão em
# banco_central/migracoes/ deste ramo (enquanto o PR 23 não entra na main):
#   git archive origin/feat/banco-central-migracoes banco_central/migracoes | tar -x -C /tmp/cadeia
#   roda.sh /tmp/cadeia/banco_central/migracoes
#
# PSQL é o comando do psql já com a conexão de um superusuário local.
set -euo pipefail

PSQL=${PSQL:-psql}
AQUI=$(cd "$(dirname "$0")" && pwd)
MIGRACOES=$(cd "$AQUI/../../migracoes" && pwd)
EXTRA=${1:-}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# a cadeia: as migrações aplicadas, em ordem de versão, e depois as de a_aplicar
for f in ${EXTRA:+"$EXTRA"/*.sql} "$MIGRACOES"/*.sql; do
  [ -f "$f" ] && cp "$f" "$TMP/$(basename "$f")"
done
ls "$TMP" | grep "\.sql\$" | sort > "$TMP/ordem.txt"
if [ -d "$MIGRACOES/a_aplicar" ]; then
  for f in "$MIGRACOES"/a_aplicar/*.sql; do
    [ -f "$f" ] && cp "$f" "$TMP/zz_$(basename "$f")" && echo "zz_$(basename "$f")" >> "$TMP/ordem.txt"
  done
fi
# Alguns valores reais foram tirados do repositório e viraram marcador (PR 23).
# Onde o marcador não é texto, entra um valor de teste para a migração aplicar.
sed -i "s/<removido>/$(printf 'a%.0s' $(seq 64))/" "$TMP"/*cargas_temporarias.sql 2>/dev/null || true
sed -i -e "s/''<turma de referência>''/2000/g" -e "s/'<turma de referência>'/2000/g" \
       -e "s/<ano inicial da janela de época - 6>/1994/g" -e "s/<ano inicial da janela de época - 1>/1999/g" \
       -e "s/<ano final da janela de época + 5>/2015/g" -e "s/<ano final da janela de época>/2010/g" \
       -e "s/<corte de antes pela entrada, janela nova>/1996/g" -e "s/<corte de contemporâneo pela entrada, janela nova>/2008/g" \
       -e "s/<corte de antes pela conclusão, janela nova>/2002/g" -e "s/<corte de contemporâneo pela conclusão, janela nova>/2012/g" \
       -e "s/<corte de antes pela entrada, janela antiga>/1995/g" -e "s/<corte de contemporâneo pela entrada, janela antiga>/2009/g" "$TMP"/*.sql

$PSQL -d postgres -q -v ON_ERROR_STOP=1 <<'SQL'
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role; end if;
  if not exists (select 1 from pg_roles where rolname = 'supabase_storage_admin') then
    create role supabase_storage_admin nologin noinherit;
  end if;
end $$;
drop database if exists s01_teste_base;
create database s01_teste_base;
SQL

# O que o Supabase já tem e a cadeia usa: pgcrypto no schema extensions e o Vault. Aqui o
# Vault é uma tabela simples, com um segredo de teste (a lgpd_1 exige o segredo).
$PSQL -d s01_teste_base -q -v ON_ERROR_STOP=1 <<'SQL'
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists vault;
create table if not exists vault.decrypted_secrets (name text primary key, decrypted_secret text);
insert into vault.decrypted_secrets values ('motim_lapide_segredo', 'segredo só de teste') on conflict do nothing;
SQL
# E o pedaço do esquema auth do Supabase que as migrações saas_geo usam: o mesmo arquivo do ensaio saas_geo, sem
# as linhas que criam os papéis (eles já foram criados acima).
grep -v '^create role' "$AQUI/../saas_geo/0_auth_minimo_local.sql" | $PSQL -d s01_teste_base -q -v ON_ERROR_STOP=1
# E o pedaço do Storage do Supabase que a saas_blog_2 usa (o bucket e as regras das imagens do blog): o mesmo arquivo do
# ensaio saas_blog, sem a linha que cria o papel dono do Storage (ele é do servidor inteiro, e já foi criado acima).
grep -v '^create role' "$AQUI/../saas_blog/0_storage_minimo_local.sql" | $PSQL -d s01_teste_base -q -v ON_ERROR_STOP=1
# E a função public.rls_auto_enable, que já existe na produção e que a saas_chat_4 confere (sem o gatilho de evento).
$PSQL -d s01_teste_base -q -v ON_ERROR_STOP=1 < "$AQUI/0_rls_auto_enable_local.sql"

# Migrações de dado com trava (contam pessoas reais antes de mudar) não aplicam num banco vazio. Para cada uma, a pasta
# sementes/ guarda o mínimo de dado inventado que a trava pede (<migração>.antes.sql) e a limpeza dele (<migração>.depois.sql).
# O arquivo da migração não muda. Ver sementes/LEIA-ME.md (MOT-427).
SEMENTES=$(cd "$AQUI/../sementes" && pwd)
semente() {
  local s="$SEMENTES/$(basename "${1#zz_}" .sql).$2.sql"
  [ -f "$s" ] || return 0
  $PSQL -d s01_teste_base -q -1 -v ON_ERROR_STOP=1 < "$s" > /dev/null 2> "$TMP/erro.txt" || { echo "FALHOU a semente $(basename "$s")"; cat "$TMP/erro.txt"; exit 1; }
}

n=0
while read -r f; do
  semente "$f" antes
  $PSQL -d s01_teste_base -q -1 -v ON_ERROR_STOP=1 < "$TMP/$f" > /dev/null 2> "$TMP/erro.txt" || { echo "FALHOU ao aplicar $f"; cat "$TMP/erro.txt"; exit 1; }
  semente "$f" depois
  n=$((n + 1))
done < "$TMP/ordem.txt"
echo "cadeia aplicada: $n migrações"

falhas=0
for t in "$AQUI"/[1-9]_*.sql "$AQUI"/[1-9][0-9]_*.sql; do
  [ -f "$t" ] || continue
  nome=$(basename "$t" .sql)
  $PSQL -d postgres -q -v ON_ERROR_STOP=1 -c "drop database if exists s01_teste_caso" -c "create database s01_teste_caso template s01_teste_base" 2> /dev/null
  if $PSQL -d s01_teste_caso -q -v ON_ERROR_STOP=1 < "$t" > "$TMP/saida.txt" 2>&1; then
    grep -E "^(psql:.*)?NOTICE" "$TMP/saida.txt" | sed 's/^.*NOTICE: */  /' || true
    echo "passou: $nome"
  else
    cat "$TMP/saida.txt"; echo "FALHOU: $nome"; falhas=$((falhas + 1))
  fi
done
[ -n "${MANTER:-}" ] || $PSQL -d postgres -q -c "drop database if exists s01_teste_caso" -c "drop database if exists s01_teste_base" 2> /dev/null
[ "$falhas" -eq 0 ] && echo "todos os testes do S01 passaram" || { echo "$falhas arquivo(s) com falha"; exit 1; }
