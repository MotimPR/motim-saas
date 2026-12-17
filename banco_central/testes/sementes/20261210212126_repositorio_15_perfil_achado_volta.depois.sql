-- Limpeza das sementes do ensaio (MOT-427), depois da última migração de dado com trava (repositorio_15).
-- Tira as pessoas de teste das sementes da repositorio_13 e da repositorio_12, as linhas delas na pessoa_lista e o
-- histórico que elas geraram na auditoria, para os testes do S01 e do S10 rodarem sobre a mesma base vazia de antes.
-- Os gatilhos ficam desligados só nesta transação (session_replication_role), para a limpeza não virar marcação nem
-- gerar auditoria nova. Com eles desligados, o "on delete cascade" também não roda: por isso as travas abaixo conferem,
-- antes, que só há dado das sementes nessas tabelas e que nenhuma outra tabela aponta para as pessoas de teste.
set local session_replication_role = replica;

create temp table t_semente on commit drop as
select id from banco_central.pessoas
 where chave like 'teste:repositorio_13:%' or chave like 'teste:repositorio_14:%' or chave = 'teste:fila:900001';

do $antes$
declare v_n int; r record;
begin
  select count(*) into v_n from t_semente;
  if v_n <> 279 then
    raise exception 'limpeza das sementes: esperava 279 pessoas de teste e achou %', v_n;
  end if;
  if exists (select 1 from banco_central.pessoas where id not in (select id from t_semente))
     or exists (select 1 from banco_central.pessoa_lista where pessoa_id not in (select id from t_semente)) then
    raise exception 'limpeza das sementes: há pessoa ou pessoa_lista que não é das sementes; nada foi apagado';
  end if;
  -- toda tabela com chave estrangeira para pessoas, fora a pessoa_lista, tem de estar sem linha das pessoas de teste
  for r in
    select c.conrelid::regclass::text tabela, a.attname coluna
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'banco_central.pessoas'::regclass
       and c.conrelid <> 'banco_central.pessoa_lista'::regclass and cardinality(c.conkey) = 1
  loop
    execute format('select count(*) from %s where %I in (select id from t_semente)', r.tabela, r.coluna) into v_n;
    if v_n <> 0 then
      raise exception 'limpeza das sementes: % tem % linhas das pessoas de teste; nada foi apagado', r.tabela, v_n;
    end if;
  end loop;
end $antes$;

delete from banco_central.auditoria a
 where (a.tabela = 'pessoas' and (a.chave ->> 'id')::bigint in (select id from t_semente))
    or (a.tabela = 'pessoa_lista' and (a.chave ->> 'pessoa_id')::bigint in (select id from t_semente));
delete from banco_central.pessoa_lista where pessoa_id in (select id from t_semente);
delete from banco_central.pessoas where id in (select id from t_semente);

do $depois$
begin
  if exists (select 1 from banco_central.pessoas) or exists (select 1 from banco_central.pessoa_lista)
     or exists (select 1 from banco_central.auditoria where tabela in ('pessoas', 'pessoa_lista')) then
    raise exception 'limpeza das sementes: sobrou pessoa, pessoa_lista ou auditoria delas depois da limpeza';
  end if;
end $depois$;
