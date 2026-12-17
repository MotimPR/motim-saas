#!/usr/bin/env bash
# Roda os ensaios do S01 e do S10 num postgres:17 descartável (docker run --rm), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/roda_no_docker.sh [s01] [s10]   (sem argumento, roda os dois)
# A árvore vai para dentro do container por tar, sem montar pasta: vale igual no Linux, no macOS e no Git Bash do Windows.
# Sai 0 só se todos os ensaios pedidos passarem.
set -euo pipefail

raiz=$(cd "$(dirname "$0")/../.." && pwd)
ensaios=${*:-s01 s10}
pastas=banco_central
[ -d "$raiz/design" ] && pastas="$pastas design"

# shellcheck disable=SC2086
tar -C "$raiz" -cf - $pastas | docker run -i --rm -e POSTGRES_HOST_AUTH_METHOD=trust -e "ENSAIOS=$ensaios" \
  --entrypoint bash postgres:17 -c '
set -u
mkdir /w && tar -x -C /w
# um checkout do Windows pode trazer CRLF, que quebra o bash e o psql
find /w -type f \( -name "*.sh" -o -name "*.sql" \) -exec sed -i "s/\r\$//" {} +
chown -R postgres /w
# jit=off como na produção (Supabase): sem estatística, as visões grandes passam do jit_above_cost e cada consulta
# compilava centenas de funções no LLVM (~49 s a v_s01_resumo); o S01 caía de 28-67 min para ~80 s (MOT-447).
docker-entrypoint.sh postgres -c jit=off > /tmp/pg.log 2>&1 &
for _ in $(seq 120); do
  grep -q "PostgreSQL init process complete" /tmp/pg.log && pg_isready -q -U postgres -h /var/run/postgresql && break
  sleep 1
done
pg_isready -q -U postgres -h /var/run/postgresql || { echo "o Postgres não subiu"; cat /tmp/pg.log; exit 1; }
rc=0
for e in $ENSAIOS; do
  echo "== ensaio $e"
  su postgres -c "cd /w && PSQL=\"psql -U postgres\" bash banco_central/testes/$e/roda.sh" || rc=1
done
exit $rc'
