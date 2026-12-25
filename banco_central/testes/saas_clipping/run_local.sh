#!/usr/bin/env bash
# Ensaios das migrações saas_clipping_1 (MOT-430), saas_clipping_2 (MOT-479), saas_clipping_3 (MOT-490) e saas_clipping_4
# (MOT-511), saas_clipping_5 (MOT-512), saas_clipping_6 (MOT-514), saas_clipping_7 (MOT-541), saas_clipping_8 (MOT-519) e saas_clipping_9 (MOT-515) num
# Postgres 17 descartável (Docker), sem tocar o Supabase.
# Uso, da raiz do repositório: bash banco_central/testes/saas_clipping/run_local.sh [1] [2] [3] [4] [5] [6] [7] [8] [9]   (sem argumento, todos)
# As migrações entram na ordem em que produção as recebeu: 1, 2, 3, 6, 7, 4, 5, 8, 9, qualquer que seja a ordem dos argumentos.
# Cada ensaio roda logo depois da sua migração; o 2, o 4, o 5, o 6, o 7 e o 8 rodam de novo no fim quando outra migração veio depois. As listas fechadas de cada ensaio somam só o que cada migração presente cria.
# Aplica o pedaço do auth do Supabase que o ensaio usa (saas_geo/0_auth_minimo_local.sql), a saas_geo_1 a saas_geo_4 (a
# regra de saas.e_membro() que vale em produção desde 17/12/2026) e a saas_clipping_1, e roda o ensaio 1; depois aplica
# a saas_clipping_2 e roda o ensaio 2, com a tabela casos_url_canonica.json (a mesma do teste do Python).
# MIGRACAO=<arquivo> troca a saas_clipping_1 ensaiada e MIGRACAO2=<arquivo> a saas_clipping_2: usados para conferir que
# os ensaios pegam erro (mutantes_1.py e mutantes_2.py).
# O 3 aplica a saas_clipping_2 se o 2 não rodou, a semente 3_semente_veiculos.sql (o esquema como produção estava no
# levantamento do MOT-490), confere que a saas_clipping_3 recusa cada desvio do levantamento sem gravar nada, aplica-a
# numa transação só (como o apply_migration), roda o ensaio 3, a corrida de duas criações do mesmo nome em caixas
# diferentes e as rajadas (pgbench) de criações simultâneas do mesmo nome na mesma caixa, em read committed e em
# repeatable read. MIGRACAO3=<arquivo> troca a saas_clipping_3 ensaiada (mutantes_3.py).
# O 4 aplica a saas_clipping_4 numa transação só e roda o ensaio 4 (o tier em camadas). MIGRACAO4=<arquivo> troca a
# saas_clipping_4 ensaiada (mutantes_4.py).
# O 5 aplica a saas_clipping_5 (MOT-512) numa transação só e roda o ensaio 5. O ensaio 2 roda no fim, mesmo sem ser pedido:
# as funções de incluir e corrigir recriadas têm de se comportar como antes. Pede o 4 na mesma chamada: run_local.sh 4 5.
# O 6 aplica a saas_clipping_6 (MOT-514) e roda o ensaio 6 (a audiência dos veículos). Sozinho ("6"), roda sem a
# saas_clipping_4: a 6 não depende dela. MIGRACAO6=<arquivo> troca a saas_clipping_6 ensaiada.
# O 7 aplica a saas_clipping_7 (MOT-541) e roda o ensaio 7 (o site do veículo e da medição). Pede o 6: run_local.sh 6 7.
# MIGRACAO7=<arquivo> troca a saas_clipping_7 ensaiada.
# O 8 aplica a saas_clipping_8 (MOT-519) e roda o ensaio 8 (o tier de todas as matérias do cliente). Pede o 4: run_local.sh 4 8.
# MIGRACAO8=<arquivo> troca a saas_clipping_8 ensaiada.
# O 9 aplica a saas_clipping_9 (MOT-515) e roda o ensaio 9 (as metas por ciclo) e a corrida de dois ciclos no mesmo mês.
# Pede todos os de depois da 3: run_local.sh 4 5 6 7 8 9. MIGRACAO9=<arquivo> troca a saas_clipping_9 ensaiada.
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

conferir() {  # $1 = número do ensaio, $2 = quantos casos (12 se omitido); lê a saída do psql na entrada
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
esperado = [f"c{i}" for i in range(1, int(sys.argv[2]) + 1)]
faltam = [k for k in esperado if k not in r]
falhas = {k: v for k, v in r.items() if v != "ok"}
print(f"saas_clipping_{sys.argv[1]}: casos {len(r)} de {len(esperado)}; falhas: {falhas or 0}; faltam: {faltam or 0}")
sys.exit(1 if falhas or faltam else 0)
' "$1" "${2:-12}"
}

ensaio_2() {
  local casos
  casos="$(python -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1], encoding="utf-8")), ensure_ascii=True))' "$aqui/casos_url_canonica.json")"
  { { printf "select set_config('ensaio.casos_url', :'casos', false);\n"; cat "$aqui/2_gravar_por_cliente.sql"; } \
      | rodar -v casos="$casos" 2>&1 || true; } | conferir 2
}

ensaios="${*:-1 2 3 4 5 6 7 8 9}"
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
  ensaio_2 || rc=1 ;;
esac
case " $ensaios " in *" 3 "*)
  case " $ensaios " in *" 2 "*) ;; *)
    rodar < "$raiz/banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql"
    rodar < "$mig/20261218003953_saas_clipping_2_gravar_por_cliente.sql" ;;
  esac
  rodar < "$aqui/3_semente_veiculos.sql"
  mig3="${MIGRACAO3:-$mig/20261218130224_saas_clipping_3_veiculos_sem_caixa.sql}"
  # Cada desvio do levantamento, numa transação com a migração que termina em rollback: tem de abortar na conferência.
  # Recusado ou não, nada fica gravado; o estado é conferido depois.
  desvios=(
    "insert into clipping.veiculos (nome) values ('Veículo de teste 3 extra')"
    "delete from clipping.veiculos where id = 300"
    "update clipping.veiculos set nome = 'veículo de teste 3 5' where id = 6"
    "update clipping.veiculos set nome = 'AdNEWS' where id = 15"
    "update clipping.veiculos set nome = 'PropMark 2' where id = 238"
    "update clipping.materias set veiculo_id = 7 where url_canonica = 'https://exemplo3.test/v1/1'"
    "update clipping.materias set veiculo_id = 1 where url_canonica = 'https://exemplo3.test/v7/1'"
    "update clipping.veiculos set tier_padrao = 2 where id = 15"
    "drop function clipping.veiculo_por_nome(text)"
    "alter table clipping.veiculos rename constraint veiculos_nome_unico to veiculos_nome_exato"
  )
  recusas=0
  for d in "${desvios[@]}"; do
    if saida="$({ printf 'begin;\n%s;\n' "$d"; cat "$mig3"; printf '\nrollback;\n'; } | rodar 2>&1)"; then
      echo "DESVIO NÃO RECUSADO: $d"
    elif printf '%s' "$saida" | grep -q "MOT-490: o banco não está como no levantamento"; then
      recusas=$((recusas + 1))
    else
      echo "DESVIO RECUSADO POR OUTRO ERRO: $d: $(printf '%s' "$saida" | tr '\n' ' ' | cut -c1-200)"
    fi
  done
  estado="$(rodar -At -c "select count(*) || ' ' || (select count(*) from clipping.materias) || ' ' || coalesce((select string_agg(id || ':' || nome, ',' order by id) from clipping.veiculos where id in (6, 10, 15, 238) or tier_padrao is not null), '') || ' ' || (to_regprocedure('clipping.veiculo_por_nome(text)') is not null) from clipping.veiculos")"
  if [ "$recusas" -eq "${#desvios[@]}" ] && [ "$estado" = "311 99 6:Veículo de teste 3 6,10:ADNews,15:AdNews,238:PropMark true" ]; then
    echo "DESVIOS saas_clipping_3: $recusas de ${#desvios[@]} recusados; estado intacto"
  else
    echo "DESVIOS saas_clipping_3: $recusas de ${#desvios[@]} recusados; estado depois: $estado"
    rc=1
  fi
  rodar -1 < "$mig3"
  { rodar < "$aqui/3_veiculos_sem_caixa.sql" 2>&1 || true; } | conferir 3 9 || rc=1
  # A corrida: A cria o nome e segura a transação 6 s; B pede o mesmo nome em outra caixa 2 s depois. B tem de esperar
  # (pelo menos 2 s, senão a corrida não aconteceu) e devolver o id de A, sem 23505 e sem uma segunda linha.
  corrida() {  # $1 = rótulo, $2 = nome de A, $3 = nome de B
    local pid_a inicio_b id_b espera_b id_a linhas
    docker exec "$nome" psql -U postgres -v ON_ERROR_STOP=1 -qAt \
      -c "begin" -c "select clipping.veiculo_por_nome('$2')" -c "select pg_sleep(6)" -c "commit" \
      > "/tmp/corrida-a-$$" 2>&1 &
    pid_a=$!
    sleep 2
    inicio_b="$(date +%s%3N)"
    id_b="$(rodar -At -c "select clipping.veiculo_por_nome('$3')" 2>&1 || true)"
    espera_b=$(( $(date +%s%3N) - inicio_b ))
    wait "$pid_a" || true
    id_a="$(head -1 "/tmp/corrida-a-$$")"; rm -f "/tmp/corrida-a-$$"
    linhas="$(rodar -At -c "select count(*) from clipping.veiculos where lower(nome) = lower('$2')")"
    if [ -n "$id_a" ] && [ "$id_a" = "$id_b" ] && [ "$linhas" = "1" ] && [ "$espera_b" -ge 2000 ]; then
      echo "CORRIDA saas_clipping_3 ($1): ok (os dois com o id $id_a; B esperou $espera_b ms)"
    else
      echo "CORRIDA saas_clipping_3 ($1): FALHOU (A=$id_a; B=$(printf '%s' "$id_b" | tr '\n' ' '); linhas=$linhas; B esperou $espera_b ms)"
      return 1
    fi
  }
  corrida "caixas diferentes" "Veiculo corrida 3" "VEICULO CORRIDA 3" || rc=1
  # As rajadas: 24 clientes por 5 s pedem o mesmo nome novo ao mesmo tempo (um nome por janela de ms, na mesma caixa). Pegam o
  # 23505 da veiculos_nome_unico, que não é árbitro do on conflict, quando as duas inserções passam juntas da
  # pré-checagem do árbitro (a corrida de cima, com A segurando a transação, não chega nesse caminho); na revisão da
  # #137 a função sem o tratamento do 23505 abortou nas 3 rodadas. A de repeatable read pega o id nulo: a releitura não
  # vê a linha da outra transação, e a função tem de dar 40001 (o pgbench tenta de novo, --max-tries) em vez de devolver
  # nulo; nulo vira divisão por zero e aborta o cliente.
  rajada() {  # $1 = rótulo, $2 = prefixo do nome, $3 = nível de isolamento, $4 = ms por nome
    local saida feitas nomes repetidos falhas
    {
      printf 'begin isolation level %s;\n' "$3"
      printf '%s\n' "select (clipping.veiculo_por_nome('$2 ' || ((extract(epoch from clock_timestamp()) * 1000)::bigint / $4)) is null)::int as nulo \\gset"
      printf 'commit;\n\\if :nulo = 1\nselect 1 / 0;\n\\endif\n'
    } | docker exec -i "$nome" sh -c 'cat > /tmp/rajada.sql'
    if saida="$(docker exec "$nome" pgbench -U postgres -n -c 24 -j 4 -T 5 --max-tries=100 -f /tmp/rajada.sql postgres 2>&1)"; then
      repetidos="$(rodar -At -c "select count(*) from (select lower(nome) from clipping.veiculos where nome like '$2 %' group by 1 having count(*) > 1) r")"
      feitas="$(printf '%s' "$saida" | sed -n 's/^number of transactions actually processed: \([0-9]*\).*/\1/p')"
      falhas="$(printf '%s' "$saida" | sed -n 's/^number of failed transactions: \([0-9]*\).*/\1/p')"
      nomes="$(rodar -At -c "select count(*) from clipping.veiculos where nome like '$2 %'")"
      if [ "$repetidos" = "0" ] && [ -n "$feitas" ] && [ "$nomes" -lt "$feitas" ] && [ "${falhas:-0}" = "0" ]; then
        echo "CORRIDA saas_clipping_3 ($1): ok ($feitas chamadas, $nomes nomes, nenhum 23505 nem nulo)"
        return 0
      fi
      echo "CORRIDA saas_clipping_3 ($1): FALHOU (chamadas $feitas, nomes $nomes, repetidos $repetidos, falhas $falhas)"
      return 1
    fi
    echo "CORRIDA saas_clipping_3 ($1): FALHOU ($(printf '%s' "$saida" | grep -m1 -E 'ERROR|duplicate|aborted' | cut -c1-200))"
    return 1
  }
  rajada "rajada" "Rajada 3" "read committed" 10 || rc=1
  # em repeatable read cada chamada custa mais (e as 40001 voltam): um nome por 100 ms garante a disputa mesmo com a
  # máquina carregada (com 3 ms, numa rodada lenta, saiu um nome por chamada e o teste não provou nada)
  rajada "rajada repeatable read" "Rajada RR 3" "repeatable read" 100 || rc=1 ;;
esac
case " $ensaios " in *" 6 "*)
  # Sem o 3, aplica a saas_clipping_2, a semente e a saas_clipping_3, como o 4 faz.
  case " $ensaios " in *" 3 "*) ;; *)
    case " $ensaios " in *" 2 "*) ;; *)
      rodar < "$raiz/banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql"
      rodar < "$mig/20261218003953_saas_clipping_2_gravar_por_cliente.sql" ;;
    esac
    rodar < "$aqui/3_semente_veiculos.sql"
    rodar -1 < "$mig/20261218130224_saas_clipping_3_veiculos_sem_caixa.sql" ;;
  esac
  rodar -1 < "${MIGRACAO6:-$mig/20261224004810_saas_clipping_6_audiencia_dos_veiculos.sql}"
  { rodar < "$aqui/6_audiencia_dos_veiculos.sql" 2>&1 || true; } | conferir 6 10 || rc=1 ;;
esac
case " $ensaios " in *" 7 "*)
  # A saas_clipping_7 (MOT-541) vem depois da 6, na mesma chamada. Antes dela, a trava: com medição gravada, ela recusa.
  case " $ensaios " in *" 6 "*) ;; *) echo "o ensaio 7 pede o 6 na mesma chamada: run_local.sh 6 7"; exit 2 ;; esac
  mig7="${MIGRACAO7:-$mig/20261224040721_saas_clipping_7_site_do_veiculo.sql}"
  if saida="$({ printf "begin;\ninsert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte) select min(id), 'visitas', '2026-01-01', 1, 'semrush' from clipping.veiculos;\n"
                cat "$mig7"; printf '\nrollback;\n'; } | rodar 2>&1)" || ! printf '%s' "$saida" | grep -q "MOT-541: já há medição gravada"; then
    echo "TRAVA saas_clipping_7: NÃO RECUSOU a tabela com medição"; rc=1
  else
    echo "TRAVA saas_clipping_7: ok, recusa a tabela com medição"
  fi
  rodar -1 < "$mig7"
  { rodar < "$aqui/7_site_do_veiculo.sql" 2>&1 || true; } | conferir 7 14 || rc=1
  # A corrida: com uma matéria sendo gravada (a chave estrangeira trava o veículo), o preenchimento não pode esperar por ela
  printf "%s\n" "begin;" "insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)" \
    "select (select min(marca) from clipping.clientes), min(id), 'https://corrida7.test/1', 'https://corrida7.test/1', 'x', '2026-10-01', 'materia', 'ensaio' from clipping.veiculos where site_preenchimento is null;" \
    "select pg_advisory_lock(541);" "select pg_sleep(8);" "rollback;" | rodar >/dev/null 2>&1 &
  carga7=$!
  saida="$(printf "%s\n" "do \$\$ begin for i in 1..60 loop exit when exists (select 1 from pg_locks where locktype = 'advisory' and objid = 541); perform pg_sleep(0.1); if i = 60 then raise exception 'a carga nao comecou'; end if; end loop; end \$\$;" \
    "begin;" "set local lock_timeout = '2s';" "select 'PREENCHEU ' || clipping.preencher_sites();" "rollback;" | rodar 2>&1)" || true
  wait "$carga7" || true
  if printf '%s' "$saida" | grep -q "PREENCHEU [0-9]"; then echo "CORRIDA saas_clipping_7: ok, o preenchimento não espera a carga de matérias"
  else echo "CORRIDA saas_clipping_7: FALHOU: $saida"; rc=1; fi ;;
esac
case " $ensaios " in *" 4 "*)
  # A saas_clipping_4 (MOT-511) vem depois da 3. Se nem o 3 nem o 6 rodaram, aplica o que eles aplicariam (a semente do
  # levantamento do MOT-490 e a saas_clipping_3). A 4 não tem trava de dado.
  case " $ensaios " in *" 3 "* | *" 6 "*) ;; *)
    case " $ensaios " in *" 2 "*) ;; *)
      rodar < "$raiz/banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql"
      rodar < "$mig/20261218003953_saas_clipping_2_gravar_por_cliente.sql" ;;
    esac
    rodar < "$aqui/3_semente_veiculos.sql"
    rodar -1 < "$mig/20261218130224_saas_clipping_3_veiculos_sem_caixa.sql" ;;
  esac
  rodar -1 < "${MIGRACAO4:-$mig/20261224145842_saas_clipping_4_tier_em_camadas.sql}"
  { rodar < "$aqui/4_tier_em_camadas.sql" 2>&1 || true; } | conferir 4 12 || rc=1 ;;
esac
case " $ensaios " in *" 5 "*)
  case " $ensaios " in *" 4 "*) ;; *) echo "o ensaio 5 pede o 4 na mesma chamada: run_local.sh 4 5"; exit 2 ;; esac
  rodar -1 < "$mig/20261224175929_saas_clipping_5_entrevista_porta_voz_pauta.sql"
  { rodar < "$aqui/5_entrevista_porta_voz_pauta.sql" 2>&1 || true; } | conferir 5 12 || rc=1 ;;
esac
case " $ensaios " in *" 8 "*)
  case " $ensaios " in *" 4 "*) ;; *) echo "o ensaio 8 pede o 4 na mesma chamada: run_local.sh 4 8"; exit 2 ;; esac
  mig8="$(ls "$mig"/*_saas_clipping_8_tier_em_lote.sql 2>/dev/null || echo "$mig/a_aplicar/saas_clipping_8_tier_em_lote.sql")"
  rodar -1 < "${MIGRACAO8:-$mig8}"
  { rodar < "$aqui/8_tier_em_lote.sql" 2>&1 || true; } | conferir 8 6 || rc=1 ;;
esac
case " $ensaios " in *" 9 "*)
  # A saas_clipping_9 (MOT-515) vem depois da 8, e a lista fechada do c2 conta as rotas de todas as anteriores.
  for n in 4 5 6 7 8; do
    case " $ensaios " in *" $n "*) ;; *) echo "o ensaio 9 pede o 4, o 5, o 6, o 7 e o 8 na mesma chamada: run_local.sh 4 5 6 7 8 9"; exit 2 ;; esac
  done
  mig9="$(ls "$mig"/*_saas_clipping_9_metas_por_ciclo.sql 2>/dev/null || echo "$mig/a_aplicar/saas_clipping_9_metas_por_ciclo.sql")"
  rodar -1 < "${MIGRACAO9:-$mig9}"
  { rodar < "$aqui/9_metas_por_ciclo.sql" 2>&1 || true; } | conferir 9 15 || rc=1
  # As corridas rodam de dentro do container, num sh só com os dois psql: a ordem não depende do tempo do docker exec.
  # A abre a transação, grava e segura 6 s; B só sai quando o banco mostra A no pg_sleep, e tem de esperar por A (pelo
  # menos 2 s no relógio do banco, senão a corrida não aconteceu). Devolve "ms=<espera de B> <saída de B>".
  corrida_dentro() {  # $1 = preparo da sessão de A e de B, $2 = SQL de A, $3 = begin de B, $4 = SQL de B
    tr -d '\r' <<'DENTRO' | docker exec -i "$nome" sh -s -- "$@"
q() { psql -X -U postgres -qAt "$@"; }
q -v ON_ERROR_STOP=1 -c "$1" -c "begin" -c "$2" -c "select pg_sleep(6)" -c "commit" >/dev/null 2>&1 &
i=0
until [ "$(q -c "select count(*) from pg_stat_activity where state = 'active' and query = 'select pg_sleep(6)'")" = "1" ]; do
  i=$((i + 1))
  if [ "$i" -gt 150 ]; then echo "ms=-1 A não chegou ao pg_sleep"; wait; exit 0; fi
  sleep 0.2
done
saida="$(q -v VERBOSITY=terse -c "$1" -c "select 't0=' || (extract(epoch from clock_timestamp()) * 1000)::bigint" -c "$3" -c "$4" -c "commit" \
  -c "select 't1=' || (extract(epoch from clock_timestamp()) * 1000)::bigint" 2>&1 | tr '\n' ' ')"
wait
t0="$(printf '%s' "$saida" | sed -n 's/.*t0=\([0-9]*\).*/\1/p')"
t1="$(printf '%s' "$saida" | sed -n 's/.*t1=\([0-9]*\).*/\1/p')"
echo "ms=$(( ${t1:-0} - ${t0:-0} )) $(printf '%s' "$saida" | sed 's/t[01]=[0-9]*//g')"
DENTRO
  }
  espera_de() { printf '%s' "$1" | sed -n 's/^ms=\(-\{0,1\}[0-9]*\) .*/\1/p'; }
  # Dois ciclos no mesmo mês: A grava um ciclo; B grava outro, do mesmo cliente, que divide um mês com o de A. B tem de
  # ser recusado: no fim há um ciclo só, com os 3 meses dele. Em read committed e em repeatable read, em que B não enxerga
  # a linha de A: uma checagem "existe outro ciclo?" deixaria os dois entrarem; a chave de clipping.ciclo_meses não deixa.
  corrida_9() {  # $1 = nível de isolamento de B
    local b espera_b estado
    rodar -c "insert into clipping.clientes (marca, nome) values ('teste-corrida9', 'Teste corrida 9')"
    b="$(corrida_dentro "set application_name = 'corrida9'" \
      "insert into clipping.ciclos (marca, inicio, fim) values ('teste-corrida9', '2026-07-01', '2026-09-30')" \
      "begin isolation level $1" \
      "insert into clipping.ciclos (marca, inicio, fim) values ('teste-corrida9', '2026-09-01', '2026-11-30')" || true)"
    espera_b="$(espera_de "$b")"
    estado="$(rodar -At -c "select count(*) || ' ' || coalesce(min(inicio)::text, '-') || ' ' || (select count(*) from clipping.ciclo_meses where marca = 'teste-corrida9') from clipping.ciclos where marca = 'teste-corrida9'")"
    rodar -c "delete from clipping.ciclos where marca = 'teste-corrida9'" -c "delete from clipping.clientes where marca = 'teste-corrida9'"
    if [ "$estado" = "1 2026-07-01 3" ] && [ "${espera_b:-0}" -ge 2000 ] && printf '%s' "$b" | grep -qE "tem ciclo em algum|could not serialize"; then
      echo "CORRIDA saas_clipping_9 ($1): ok (B esperou $espera_b ms e foi recusado; um ciclo, 3 meses)"
    else
      echo "CORRIDA saas_clipping_9 ($1): FALHOU (estado=$estado; B=$(printf '%s' "$b" | cut -c1-200))"
      return 1
    fi
  }
  corrida_9 "read committed" || rc=1
  corrida_9 "repeatable read" || rc=1
  # As travas das rotas, que o ensaio de uma transação só não enxerga. Pela rota, como membro.
  #   meta: duas primeiras metas do mesmo indicador ao mesmo tempo. Com a trava no ciclo, B espera, lê a meta de A e é
  #     recusado por falta de motivo (a dele já é uma troca); sem ela, B bateria na chave, com um 23505 cru.
  #   período: duas correções iguais ao mesmo tempo. Com a trava, B espera, lê o período de A e é recusado ("o período já
  #     é este"); sem ela, B passaria com o período velho e devolveria o id, como se tivesse corrigido.
  corrida_9_travas() {
    local u m c b espera_b estado falhou=0
    u="00000000-0000-4000-8000-0000000c9001"
    m="set request.jwt.claims = '{\"sub\":\"$u\",\"role\":\"authenticated\"}'"
    rodar -c "insert into clipping.clientes (marca, nome) values ('teste-corrida9', 'Teste corrida 9')" \
      -c "insert into auth.users (id, email, email_confirmed_at, aud, role) values ('$u', 'teste-corrida9@motim.cc', now(), 'authenticated', 'authenticated')" \
      -c "insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values (gen_random_uuid(), '$u', 'google', 'teste-corrida9', '{\"email\": \"teste-corrida9@motim.cc\", \"email_verified\": true, \"custom_claims\": {\"hd\": \"motim.cc\"}}', now(), now())"
    c="$(rodar -At -c "insert into clipping.ciclos (marca, inicio, fim) values ('teste-corrida9', '2026-07-01', '2026-09-30') returning id")"
    b="$(corrida_dentro "$m" "select clipping.definir_meta($c, 'total', 5)" "begin" "select clipping.definir_meta($c, 'total', 7)" || true)"
    espera_b="$(espera_de "$b")"
    estado="$(rodar -At -c "select coalesce(string_agg(indicador || '=' || valor, ','), '-') from clipping.metas where ciclo_id = $c")"
    if [ "$estado" = "total=5" ] && [ "${espera_b:-0}" -ge 2000 ] && printf '%s' "$b" | grep -q "esta mudança pede o motivo"; then
      echo "CORRIDA saas_clipping_9 (trava da meta): ok (B esperou $espera_b ms e foi recusado por falta de motivo; total=5)"
    else
      echo "CORRIDA saas_clipping_9 (trava da meta): FALHOU (estado=$estado; B=$(printf '%s' "$b" | cut -c1-200))"; falhou=1
    fi
    b="$(corrida_dentro "$m" "select clipping.corrigir_ciclo($c, '2026-07-01', '2026-12-31', 'corrida A')" "begin" \
      "select clipping.corrigir_ciclo($c, '2026-07-01', '2026-12-31', 'corrida B')" || true)"
    espera_b="$(espera_de "$b")"
    estado="$(rodar -At -c "select (select fim::text from clipping.ciclos where id = $c) || ' ' || (select count(*) from clipping.meta_historico where ciclo_id = $c and objeto = 'ciclo' and motivo like 'corrida %')")"
    if [ "$estado" = "2026-12-31 1" ] && [ "${espera_b:-0}" -ge 2000 ] && printf '%s' "$b" | grep -q "o período já é este"; then
      echo "CORRIDA saas_clipping_9 (trava do período): ok (B esperou $espera_b ms e foi recusado; uma correção no histórico)"
    else
      echo "CORRIDA saas_clipping_9 (trava do período): FALHOU (estado=$estado; B=$(printf '%s' "$b" | cut -c1-200))"; falhou=1
    fi
    rodar -c "delete from clipping.ciclos where marca = 'teste-corrida9'" -c "delete from clipping.clientes where marca = 'teste-corrida9'" \
      -c "delete from auth.identities where user_id = '$u'" -c "delete from auth.users where id = '$u'"
    return "$falhou"
  }
  corrida_9_travas || rc=1 ;;
esac
# De novo, com tudo o que foi pedido já aplicado: uma migração posterior não pode mudar o que o ensaio de outra garante.
# Só repete o ensaio que teve migração depois dele. O 1 e o 3 não repetem: contam o banco de quando só havia as deles.
veio() { local n; for n in "$@"; do case " $ensaios " in *" $n "*) return 0 ;; esac; done; return 1; }
if veio 5 || { veio 2 && veio 4 6 7 8 9; }; then echo "de novo, no fim: 2"; ensaio_2 || rc=1; fi
if veio 6 && veio 7 4 9; then echo "de novo, no fim: 6"; { rodar < "$aqui/6_audiencia_dos_veiculos.sql" 2>&1 || true; } | conferir 6 10 || rc=1; fi
if veio 7 && veio 4 9; then echo "de novo, no fim: 7"; { rodar < "$aqui/7_site_do_veiculo.sql" 2>&1 || true; } | conferir 7 14 || rc=1; fi
if veio 4 && veio 5 8 9; then echo "de novo, no fim: 4"; { rodar < "$aqui/4_tier_em_camadas.sql" 2>&1 || true; } | conferir 4 12 || rc=1; fi
if veio 5 && veio 8 9; then echo "de novo, no fim: 5"; { rodar < "$aqui/5_entrevista_porta_voz_pauta.sql" 2>&1 || true; } | conferir 5 12 || rc=1; fi
if veio 8 && veio 9; then echo "de novo, no fim: 8"; { rodar < "$aqui/8_tier_em_lote.sql" 2>&1 || true; } | conferir 8 6 || rc=1; fi
exit $rc
