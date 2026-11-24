-- Só para o teste local do S10. Roda depois do simulacro do repositório do S01
-- (banco_central/testes/s01/0_simulacro_do_repositorio.sql) e completa o que a
-- função de carga do S10 usa: as colunas de cargas que faltam no simulacro e a
-- auditoria com a chave da linha, a carga e a origem. O texto das funções é o
-- que estava no banco em 24/11/2026.
alter table banco_central.cargas
  add column iniciada_em timestamptz default now() not null,
  add column terminada_em timestamptz,
  add column abas text[],
  add column resumo jsonb,
  add column observacao text,
  add column criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  add constraint cargas_situacao_check check (situacao = any (array['rodando','ok','com_divergencia','falhou'])),
  add constraint cargas_tipo_check check (tipo = any (array['carga_central','copia_diaria','planilha_gaba','hubspot','manual']));
alter table banco_central.cargas enable row level security;
alter table banco_central.auditoria enable row level security;

create or replace function banco_central.chave_da_linha(p_tabela text, p_linha jsonb) returns jsonb
    language sql stable set search_path to 'banco_central', 'pg_catalog' as $f$
  select coalesce(jsonb_object_agg(a.attname, p_linha -> a.attname), '{}'::jsonb)
  from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
  where i.indrelid = ('banco_central.' || quote_ident(p_tabela))::regclass and i.indisprimary;
$f$;

create or replace function banco_central.fn_auditar() returns trigger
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
