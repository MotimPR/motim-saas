-- Só para o teste local: o mínimo do repositório do outbound que a migração base usa.
-- A tabela cargas, a auditoria e as funções fn_carimbo, fn_excluir_como_marcacao,
-- chave_da_linha, fn_auditar e ligar_auditoria são cópia do que estava no banco em
-- 24/11/2026. As tabelas de toques, inscrições, respostas e reuniões têm só as
-- colunas que as migrações do motor usam. Serve também ao teste do S10.
create table banco_central.cargas (
  id bigint generated always as identity primary key,
  tipo text not null,
  iniciada_em timestamptz default now() not null,
  terminada_em timestamptz,
  abas text[],
  resumo jsonb,
  situacao text default 'rodando' not null,
  observacao text,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  constraint cargas_situacao_check check (situacao = any (array['rodando','ok','com_divergencia','falhou'])),
  constraint cargas_tipo_check check (tipo = any (array['carga_central','copia_diaria','<planilha_ + nome do CEO>','hubspot','manual','motor_sinais']))
);
create table banco_central.auditoria (id bigint generated always as identity primary key, tabela text, chave jsonb, operacao text, antes jsonb, depois jsonb, campos_alterados text[], feito_por text, feito_em timestamptz default now(), carga_id bigint, origem text);
alter table banco_central.cargas enable row level security;
alter table banco_central.auditoria enable row level security;
create function banco_central.fn_carimbo() returns trigger language plpgsql set search_path to 'banco_central', 'pg_catalog' as $function$
begin
  new.atualizado_em := now();
  new.atualizado_por := coalesce(nullif(current_setting('app.usuario', true), ''), session_user);
  return new;
end $function$;
create function banco_central.fn_excluir_como_marcacao() returns trigger language plpgsql set search_path to 'banco_central', 'pg_catalog' as $function$
begin
  if coalesce(current_setting('app.apagar_de_vez', true), '') = 'on' then
    return old;
  end if;
  execute format('update banco_central.%I set excluido_em = now(), excluido_por = $2, motivo_exclusao = coalesce($3, motivo_exclusao) where id = $1 and excluido_em is null', tg_table_name)
    using old.id, coalesce(nullif(current_setting('app.usuario', true), ''), session_user), nullif(current_setting('app.motivo_exclusao', true), '');
  return null;
end $function$;
create function banco_central.chave_da_linha(p_tabela text, p_linha jsonb) returns jsonb
    language sql stable set search_path to 'banco_central', 'pg_catalog' as $f$
  select coalesce(jsonb_object_agg(a.attname, p_linha -> a.attname), '{}'::jsonb)
  from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
  where i.indrelid = ('banco_central.' || quote_ident(p_tabela))::regclass and i.indisprimary;
$f$;
create function banco_central.fn_auditar() returns trigger
    language plpgsql security definer set search_path to 'banco_central', 'pg_catalog' as $f$
declare v_antes jsonb; v_depois jsonb; v_campos text[]; v_linha jsonb;
begin
  if tg_op in ('UPDATE','DELETE') then v_antes := to_jsonb(old); end if;
  if tg_op in ('INSERT','UPDATE') then v_depois := to_jsonb(new); end if;
  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into v_campos from jsonb_object_keys(v_depois) k where v_antes -> k is distinct from v_depois -> k;
    if v_campos is null then return new; end if;
  end if;
  v_linha := coalesce(v_depois, v_antes);
  insert into banco_central.auditoria (tabela, chave, operacao, antes, depois, campos_alterados, feito_por, carga_id, origem)
  values (tg_table_name, banco_central.chave_da_linha(tg_table_name, v_linha), tg_op, v_antes, v_depois, v_campos,
          coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
          nullif(current_setting('app.carga_id', true), '')::bigint, nullif(current_setting('app.origem', true), ''));
  return coalesce(new, old);
end $f$;
create function banco_central.ligar_auditoria(p_tabela text) returns void language plpgsql set search_path to 'banco_central', 'pg_catalog' as $function$
begin
  execute format('drop trigger if exists zz_auditoria on banco_central.%I', p_tabela);
  execute format('create trigger zz_auditoria after insert or update or delete on banco_central.%I for each row execute function banco_central.fn_auditar()', p_tabela);
end $function$;
select banco_central.ligar_auditoria('sinais');
create table banco_central.inscricoes (id bigint generated always as identity primary key, pessoa_id bigint, empresa_id bigint, excluido_em timestamptz);
create table banco_central.toques (id bigint generated always as identity primary key, inscricao_id bigint references banco_central.inscricoes(id), envio text, enviado_em timestamptz, enviado_por text, sinal_id bigint references banco_central.sinais(id), excluido_em timestamptz);
create table banco_central.respostas (id bigint generated always as identity primary key, inscricao_id bigint, toque_id bigint, tipo text, excluido_em timestamptz);
create table banco_central.reunioes (id bigint generated always as identity primary key, inscricao_id bigint, situacao text, excluido_em timestamptz);
create view banco_central.v_inscricoes as select * from banco_central.inscricoes where excluido_em is null;
create view banco_central.v_toques as select * from banco_central.toques where excluido_em is null;
create view banco_central.v_respostas as select * from banco_central.respostas where excluido_em is null;
create view banco_central.v_reunioes as select * from banco_central.reunioes where excluido_em is null;
