-- Só para o teste local: o mínimo do repositório do outbound que a migração base usa.
-- As três primeiras funções são cópia do que está no banco em 24/11/2026.
create table banco_central.cargas (id bigint generated always as identity primary key, tipo text not null, situacao text default 'rodando' not null);
create table banco_central.auditoria (id bigint generated always as identity primary key, tabela text, chave jsonb, operacao text, antes jsonb, depois jsonb, campos_alterados text[], feito_por text, feito_em timestamptz default now(), carga_id bigint, origem text);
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
create function banco_central.fn_auditar() returns trigger language plpgsql security definer set search_path to 'banco_central', 'pg_catalog' as $function$
declare v_antes jsonb; v_depois jsonb;
begin
  if tg_op in ('UPDATE','DELETE') then v_antes := to_jsonb(old); end if;
  if tg_op in ('INSERT','UPDATE') then v_depois := to_jsonb(new); end if;
  insert into banco_central.auditoria (tabela, chave, operacao, antes, depois, feito_por)
  values (tg_table_name, jsonb_build_object('id', coalesce(v_depois, v_antes) -> 'id'), tg_op, v_antes, v_depois,
          coalesce(nullif(current_setting('app.usuario', true), ''), session_user));
  return coalesce(new, old);
end $function$;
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
