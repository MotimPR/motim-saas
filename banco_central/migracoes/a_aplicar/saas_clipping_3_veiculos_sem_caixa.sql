-- SaaS da MOTIM, Links de PR, parte 3: um veículo por nome sem diferenciar maiúscula (MOT-490).
-- Nome no Supabase: saas_clipping_3_veiculos_sem_caixa. Vem depois da saas_clipping_2 (MOT-479), que precisa estar
-- aplicada: esta troca o corpo de clipping.veiculo_por_nome, que nasce nela.
--
-- Por quê: clipping.veiculos.nome era único só com a maiúscula (veiculos_nome_unico). A carga de 17/12/2026 deixou 9
-- nomes repetidos só pela caixa, 2 ids cada, os dois de cada par com matérias do mesmo domínio [medido em 17/12/2026,
-- levantamento no MOT-490]. Em 17/12/2026 o Felipe decidiu: "Juntar os 9 como recomendado". Fica o id com mais
-- matérias (no empate, a grafia do nome próprio); o 10 passa a "AdNews", a grafia da marca.
--
-- O que muda:
--   - as 24 matérias dos 9 ids que saem passam ao id que fica no par; os 9 ids saem; o 10 vira "AdNews". Ficam 302.
--     O gatilho troca o atualizado_em dessas 24 matérias e do 10; atualizado_por fica como está;
--   - entra o índice único veiculos_nome_unico_sem_caixa, em lower(nome): um cadastro com o mesmo nome em outra caixa
--     passa a ser recusado (23505). A restrição veiculos_nome_unico (nome exato) FICA: a carga em Python grava veículo
--     pelo PostgREST com on_conflict=nome, que é ON CONFLICT (nome) e precisa de uma restrição única exatamente em nome
--     (sem ela, 42P10 em toda carga com veículo novo). Ela é redundante com o índice novo, mas não é árbitro do
--     on conflict da veiculo_por_nome: por isso a função trata o 23505 dela (abaixo);
--   - clipping.veiculo_por_nome procura só por lower(nome) e o insert dela cai no conflito do índice novo
--     (on conflict ((lower(nome)))). Se ainda assim vier 23505 da veiculos_nome_unico (o nome exato, que não é
--     árbitro, numa corrida do mesmo nome na mesma caixa), relê por lower(nome). O 23505 de outra restrição sobe como
--     veio, e a releitura sem achar nada dá 40001 (tentar de novo), nunca id nulo. Duas criações simultâneas do mesmo
--     nome, na mesma caixa ou em caixas diferentes, devolvem o mesmo id, como na saas_clipping_2. A corrida de nome
--     não chega mais à incluir_materia e à corrigir_materia como 23505; um 23505 de outra restrição (a chave com a
--     sequência atrasada, por exemplo) chega com o mesmo código, e o que distingue o "link já lançado" é o detail
--     'id N' dele;
--   - a carga em Python grava pelo on_conflict=nome, que tem o nome exato como árbitro e não o índice em lower(nome):
--     ela contra o app (ou contra outra carga), ao mesmo tempo e com o mesmo veículo novo, na mesma caixa ou em
--     caixas diferentes, pode levar 23505 e falhar. Os pedaços de veículos já mandados ficam gravados (são veículos
--     certos), nenhuma matéria é gravada, e rodar de novo resolve.
--
-- Trava: antes de mudar qualquer coisa a migração confere que o banco está como no levantamento (311 veículos; os 9
-- grupos repetidos são exatamente os 18 ids e nomes abaixo; 24 matérias nos ids que saem; tier_padrao nulo nos que
-- saem; clipping.veiculo_por_nome existe). Qualquer diferença aborta sem gravar nada: medir de novo e refazer.
-- As tabelas ficam travadas contra escrita do começo ao fim, para nada entrar entre a conferência e a junção.
--
-- Aplicar só numa transação: pelo apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1. Fora de uma transação o
-- lock table dá erro na primeira linha; e sem ON_ERROR_STOP o psql seguiria sem trava e sem o rollback do conjunto.
-- Junto com esta migração vai a carga em Python casando veículo por lower(nome) (src/motim_crawler/clipping/carga.py):
-- o motim.toml ainda tem as 9 grafias que saem, e a carga as acha no veículo que fica.
--
-- Quem lê e quem escreve: nada muda. Nenhum grant novo; o create or replace mantém o dono e os privilégios da
-- veiculo_por_nome, e o revoke abaixo repete o da saas_clipping_2. Os esquemas banco_central, saas e geo não são
-- tocados.

lock table clipping.veiculos, clipping.materias in share row exclusive mode;

-- ---------------------------------------------------------------------------------------------------------------------
-- Conferência do estado

do $conferir$
declare
  n int;
  falhas text := '';
begin
  if to_regprocedure('clipping.veiculo_por_nome(text)') is null then
    falhas := falhas || ' clipping.veiculo_por_nome não existe (a saas_clipping_2 não foi aplicada);';
  end if;

  -- a função nova trata o 23505 desta restrição pelo nome dela
  if not exists (select 1 from pg_constraint where conrelid = 'clipping.veiculos'::regclass
                   and conname = 'veiculos_nome_unico' and contype = 'u') then
    falhas := falhas || ' a restrição veiculos_nome_unico não existe com esse nome;';
  end if;

  select count(*) into n from clipping.veiculos;
  if n <> 311 then
    falhas := falhas || format(' %s veículos, esperado 311;', n);
  end if;

  -- os ids que estão em grupo repetido pela caixa têm de ser exatamente os 18 do levantamento, com os mesmos nomes
  with repetidos as (
    select v.id, v.nome from clipping.veiculos v
     where lower(v.nome) in (select lower(nome) from clipping.veiculos group by 1 having count(*) > 1)
  ), esperados (id, nome) as (values
    (8::bigint, 'ABC da Comunicação'), (7, 'ABC Da Comunicação'),
    (10, 'ADNews'), (15, 'AdNews'),
    (37, 'Blog do Lago'), (38, 'Blog do lago'),
    (310, 'iG'), (116, 'IG'),
    (146, 'Jornalistas & Cia'), (147, 'Jornalistas & cia'),
    (149, 'Jornow'), (129, 'JorNow'),
    (239, 'Propmark'), (238, 'PropMark'),
    (262, 'SEGS'), (264, 'Segs'),
    (276, 'TecFlow'), (277, 'Tecflow')
  )
  select count(*) into n from (
    (select id, nome from repetidos except select id, nome from esperados)
    union all
    (select id, nome from esperados except select id, nome from repetidos)
  ) dif;
  if n <> 0 then
    falhas := falhas || format(' os grupos repetidos diferem do levantamento em %s linhas (id, nome);', n);
  end if;

  select count(*) into n from clipping.materias where veiculo_id in (7, 15, 38, 116, 147, 129, 238, 264, 277);
  if n <> 24 then
    falhas := falhas || format(' %s matérias nos ids que saem, esperado 24;', n);
  end if;

  select count(*) into n from clipping.veiculos
   where id in (7, 15, 38, 116, 147, 129, 238, 264, 277) and tier_padrao is not null;
  if n <> 0 then
    falhas := falhas || format(' %s ids que saem têm tier_padrao (a junção o perderia);', n);
  end if;

  if falhas <> '' then
    raise exception 'MOT-490: o banco não está como no levantamento, nada foi gravado:%', falhas
      using errcode = 'P0001';
  end if;
end;
$conferir$;

-- ---------------------------------------------------------------------------------------------------------------------
-- A junção dos 9 pares

do $juntar$
declare
  n int;
begin
  update clipping.materias m
     set veiculo_id = par.fica
    from (values (7::bigint, 8::bigint), (15, 10), (38, 37), (116, 310), (147, 146), (129, 149), (238, 239), (264, 262),
                 (277, 276)) as par (sai, fica)
   where m.veiculo_id = par.sai;
  get diagnostics n = row_count;
  if n <> 24 then
    raise exception 'MOT-490: % matérias repontadas, esperado 24', n;
  end if;

  delete from clipping.veiculos where id in (7, 15, 38, 116, 147, 129, 238, 264, 277);
  get diagnostics n = row_count;
  if n <> 9 then
    raise exception 'MOT-490: % veículos apagados, esperado 9', n;
  end if;

  -- depois do delete: o 15 se chamava "AdNews" e a restrição antiga ainda vale aqui
  update clipping.veiculos set nome = 'AdNews' where id = 10 and nome = 'ADNews';
  get diagnostics n = row_count;
  if n <> 1 then
    raise exception 'MOT-490: o 10 não foi renomeado';
  end if;
end;
$juntar$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Um nome por veículo, sem diferenciar maiúscula (a restrição veiculos_nome_unico, do nome exato, fica: ver o topo)

create unique index veiculos_nome_unico_sem_caixa on clipping.veiculos (lower(nome));

comment on index clipping.veiculos_nome_unico_sem_caixa is
  'Um veículo por nome sem diferenciar maiúscula (MOT-490). clipping.veiculo_por_nome cai neste conflito.';

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.veiculo_por_nome: procura e conflito pelo índice novo

-- O veículo pelo nome, sem diferenciar maiúscula; senão um novo. Interna: só as funções de escrita (security definer)
-- chamam, e ela roda com o papel delas (security invoker): sozinha, não dá privilégio a ninguém.
create or replace function clipping.veiculo_por_nome(p_nome text) returns bigint
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_nome text := btrim(coalesce(p_nome, ''));
  v_id bigint;
  v_restricao text;
begin
  select id into v_id from clipping.veiculos where lower(nome) = lower(v_nome);
  if v_id is null then
    begin
      insert into clipping.veiculos (nome) values (v_nome)
        on conflict ((lower(nome))) do nothing
        returning id into v_id;
    exception when unique_violation then
      -- só o 23505 da veiculos_nome_unico (nome exato), que não é árbitro do on conflict: mesma corrida, mesma
      -- releitura. Qualquer outro (a chave, o índice em lower) sobe como veio.
      get stacked diagnostics v_restricao = constraint_name;
      if v_restricao is distinct from 'veiculos_nome_unico' then
        raise;
      end if;
      v_id := null;
    end;
    if v_id is null then
      -- outra transação criou o mesmo nome (em qualquer caixa) entre o select e o insert
      select id into v_id from clipping.veiculos where lower(nome) = lower(v_nome);
      if v_id is null then
        -- o conflito veio de uma linha que esta transação não enxerga (repeatable read, ou ela foi desfeita): nunca
        -- devolver nulo, que viraria 23502 lá na frente
        raise exception 'veículo em conflito e não visto, tentar de novo' using errcode = '40001';
      end if;
    end if;
  end if;
  return v_id;
end;
$$;

revoke all on function clipping.veiculo_por_nome(text) from public, anon, authenticated, service_role;

-- O ensaio (banco_central/testes/saas_clipping/3_veiculos_sem_caixa.sql, pelo run_local.sh 3) confere a junção sobre
-- uma semente com os mesmos ids e contagens de produção, a recusa de cada desvio do levantamento, o índice novo, a
-- função (c9: o 23505 de outra restrição sobe), a corrida de duas criações do mesmo nome em caixas diferentes e as
-- rajadas (pgbench) do mesmo nome na mesma caixa, em read committed (sem 23505) e em repeatable read (sem id nulo).
