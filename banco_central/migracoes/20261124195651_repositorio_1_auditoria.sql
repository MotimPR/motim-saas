-- Migração repositorio_1_auditoria (versão 20261124195651).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do growth); a versão aplicada no banco tem o literal.

-- Repositório de dados, parte 1: histórico de toda mudança no banco central e restauração.
-- Desenho aprovado pelo growth em 24/11/2026 (vault: Outbound e Vendas/Cockpit de pré-vendas/Repositório de dados - modelo das tabelas do outbound.md, seção 2).

create table if not exists banco_central.auditoria (
  id bigint generated always as identity primary key,
  tabela text not null,
  chave jsonb not null,
  operacao text not null check (operacao in ('INSERT','UPDATE','DELETE')),
  antes jsonb,
  depois jsonb,
  campos_alterados text[],
  feito_por text not null,
  feito_em timestamptz not null default now(),
  carga_id bigint,
  origem text
);
comment on table banco_central.auditoria is 'Histórico de toda inclusão, alteração e exclusão nas tabelas do banco central (repositório de dados, 24/11/2026). Uma linha volta ao estado anterior por banco_central.restaurar(id). Não editar à mão.';
create index if not exists auditoria_tabela_chave on banco_central.auditoria (tabela, chave);
create index if not exists auditoria_feito_em on banco_central.auditoria (feito_em);
alter table banco_central.auditoria enable row level security;
revoke all on banco_central.auditoria from public, anon, authenticated;

create or replace function banco_central.chave_da_linha(p_tabela text, p_linha jsonb)
returns jsonb language sql stable set search_path = banco_central, pg_catalog as $$
  select coalesce(jsonb_object_agg(a.attname, p_linha -> a.attname), '{}'::jsonb)
  from pg_index i
  join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
  where i.indrelid = ('banco_central.' || quote_ident(p_tabela))::regclass and i.indisprimary;
$$;

create or replace function banco_central.fn_auditar()
returns trigger language plpgsql security definer set search_path = banco_central, pg_catalog as $$
declare
  v_antes jsonb; v_depois jsonb; v_campos text[]; v_linha jsonb;
begin
  if tg_op in ('UPDATE','DELETE') then v_antes := to_jsonb(old); end if;
  if tg_op in ('INSERT','UPDATE') then v_depois := to_jsonb(new); end if;
  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into v_campos
    from jsonb_object_keys(v_depois) k
    where v_antes -> k is distinct from v_depois -> k;
    if v_campos is null then return new; end if;
  end if;
  v_linha := coalesce(v_depois, v_antes);
  insert into banco_central.auditoria (tabela, chave, operacao, antes, depois, campos_alterados, feito_por, carga_id, origem)
  values (tg_table_name, banco_central.chave_da_linha(tg_table_name, v_linha), tg_op, v_antes, v_depois, v_campos,
          coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
          nullif(current_setting('app.carga_id', true), '')::bigint,
          nullif(current_setting('app.origem', true), ''));
  return coalesce(new, old);
end $$;

create or replace function banco_central.ligar_auditoria(p_tabela text)
returns void language plpgsql set search_path = banco_central, pg_catalog as $$
begin
  execute format('drop trigger if exists zz_auditoria on banco_central.%I', p_tabela);
  execute format('create trigger zz_auditoria after insert or update or delete on banco_central.%I for each row execute function banco_central.fn_auditar()', p_tabela);
end $$;
comment on function banco_central.ligar_auditoria(text) is 'Liga o histórico (auditoria) numa tabela do banco central. Toda tabela nova chama esta função na própria migração.';

do $$
declare r record;
begin
  for r in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'banco_central' and c.relkind = 'r'
             and c.relname not in ('auditoria','marcacoes_v0','cargas_temporarias')
  loop
    perform banco_central.ligar_auditoria(r.relname);
  end loop;
end $$;

create or replace function banco_central.restaurar(p_auditoria_id bigint, p_motivo text default null)
returns text language plpgsql security definer set search_path = banco_central, pg_catalog as $$
declare
  a banco_central.auditoria%rowtype;
  v_cols text; v_where text;
begin
  select * into a from banco_central.auditoria where id = p_auditoria_id;
  if not found then raise exception 'Registro de auditoria % não existe', p_auditoria_id; end if;
  perform set_config('app.origem', 'restauracao', true);
  perform set_config('app.apagar_de_vez', 'on', true);
  perform set_config('app.destravar', 'on', true);

  select string_agg(format('%I = ($1 ->> %L)::%s', k, k,
           (select format_type(at.atttypid, at.atttypmod) from pg_attribute at
            where at.attrelid = ('banco_central.' || quote_ident(a.tabela))::regclass and at.attname = k)), ' and ')
    into v_where from jsonb_object_keys(a.chave) k;

  if a.operacao = 'DELETE' then
    select string_agg(format('%I', att.attname), ', ') into v_cols
    from pg_attribute att
    where att.attrelid = ('banco_central.' || quote_ident(a.tabela))::regclass and att.attnum > 0 and not att.attisdropped
      and att.attgenerated = '';
    execute format('insert into banco_central.%I (%s) overriding system value select %s from jsonb_populate_record(null::banco_central.%I, $1)',
                   a.tabela, v_cols, v_cols, a.tabela) using a.antes;
  elsif a.operacao = 'UPDATE' then
    select string_agg(format('%I', att.attname), ', ') into v_cols
    from pg_attribute att
    where att.attrelid = ('banco_central.' || quote_ident(a.tabela))::regclass and att.attnum > 0 and not att.attisdropped
      and att.attidentity = '' and att.attgenerated = '';
    execute format('update banco_central.%I set (%s) = (select %s from jsonb_populate_record(null::banco_central.%I, $1)) where %s',
                   a.tabela, v_cols, v_cols, a.tabela, replace(v_where, '$1', '$2')) using a.antes, a.chave;
  else
    execute format('delete from banco_central.%I where %s', a.tabela, v_where) using a.chave;
  end if;
  return format('Restaurado: %s %s (%s)', a.tabela, a.chave::text, coalesce(p_motivo, 'sem motivo'));
end $$;
comment on function banco_central.restaurar(bigint, text) is 'Devolve a linha ao estado anterior à mudança registrada na auditoria (desfaz inclusão, alteração ou exclusão).';
revoke all on function banco_central.restaurar(bigint, text) from public, anon, authenticated;
revoke all on function banco_central.fn_auditar() from public, anon, authenticated;
revoke all on function banco_central.ligar_auditoria(text) from public, anon, authenticated;
