-- Migração historico_2_optout_hubspot (versão 20261125150019).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 25/11/2026.
-- Histórico de abordagens: o opt-out de e-mail do HubSpot como bloqueio.
-- Nome no Supabase: historico_2_optout_hubspot
--
-- Vem depois da historico_1_abordagens_historicas. Decisões do growth em
-- 25/11/2026 (card MOT-308, registradas no vault, em "Histórico de abordagens de
-- 2023 a 2026 - levantamento e desenho"):
--
--   1. Quem pediu para sair dos e-mails no HubSpot (hs_email_optout) vira bloqueio
--      permanente, como o descadastro do Apollo e a base legal Recusado da RD: sai
--      do S01 e da fila da Direito USP como pedido para não ser abordado.
--   2. O bounce do HubSpot não entra: é problema do endereço, não pedido da pessoa.
--   3. O opt-out vai para o histórico com a fonte hubspot, sem criar pessoa. A
--      ligação com as pessoas é feita na leitura, então quem entrar depois já
--      chega bloqueado.
--
-- O que muda: a fonte hubspot passa a ser aceita na tabela historico_contatos e
-- na função de carga, e o aviso da pessoa passa a escrever "HubSpot". Não grava
-- dado nenhum: a carga é feita depois, pela carga_abordagens_historicas, com o
-- lote montado pelo banco_central/cargas/historico/monta_lotes.py (modo hubspot).
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_historico_2_optout_hubspot.sql

-- 1. A fonte hubspot na tabela -----------------------------------------------------------

alter table banco_central.historico_contatos drop constraint historico_contatos_fonte_check;
alter table banco_central.historico_contatos add constraint historico_contatos_fonte_check
  check (fonte in ('pipedrive', 'rd_station', 'apollo', 'hubspot'));
comment on column banco_central.historico_contatos.id_na_fonte is 'Id da pessoa na fonte: o ID da pessoa no Pipedrive, o id do contato no Apollo, o e-mail em minúsculas na RD Station, o id do contato no HubSpot.';
comment on column banco_central.historico_contatos.bloqueio is 'descadastro (pediu para sair de uma sequência, de um envio ou dos e-mails do HubSpot) ou recusou_comunicacao (base legal Recusado na RD Station). Vale como opt-out: tira a pessoa de qualquer fila, sem prazo.';

-- 2. A fonte hubspot na carga e no aviso -------------------------------------------------

do $do$
declare d text; n int;
begin
  d := pg_get_functiondef('banco_central.carga_abordagens_historicas(jsonb, bigint, text)'::regprocedure);
  n := (select count(*) from regexp_matches(d, $q$v_fonte not in \('pipedrive', 'rd_station', 'apollo'\)$q$, 'g'));
  if n <> 1 then raise exception 'carga_abordagens_historicas: o texto não é o esperado (%); nada foi mudado', n; end if;
  execute replace(d, $q$v_fonte not in ('pipedrive', 'rd_station', 'apollo')$q$, $q$v_fonte not in ('pipedrive', 'rd_station', 'apollo', 'hubspot')$q$);

  d := pg_get_viewdef('banco_central.v_abordagens_historicas_pessoa'::regclass, true);
  n := (select count(*) from regexp_matches(d, $q$WHEN 'apollo'::text THEN 'Apollo'::text$q$, 'g'));
  if n <> 1 then raise exception 'v_abordagens_historicas_pessoa: o texto não é o esperado (%); nada foi mudado', n; end if;
  d := replace(d, $q$WHEN 'apollo'::text THEN 'Apollo'::text$q$, $q$WHEN 'apollo'::text THEN 'Apollo'::text
                    WHEN 'hubspot'::text THEN 'HubSpot'::text$q$);
  execute 'create or replace view banco_central.v_abordagens_historicas_pessoa with (security_invoker = true) as ' || d;
end $do$;

comment on function banco_central.carga_abordagens_historicas(jsonb, bigint, text) is 'Grava um lote do histórico de abordagens de 2023 a 2026 (Pipedrive, RD Station, Apollo antigo ou o opt-out do HubSpot) em historico_contatos e abordagens_historicas. Roda de novo sem duplicar; o que vier substitui o que havia, e o bloqueio nunca é desfeito. Quem tem lápide não entra. Não cria pessoa nem empresa. Devolve só contagens e registra a carga em cargas, com o tipo historico.';

-- 3. Permissões --------------------------------------------------------------------------

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
