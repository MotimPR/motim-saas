-- Só para o ensaio fora do Supabase (run_local.sh): as 9 visões do banco_central que a cockpit_1 lê, como tabelas, com
-- as mesmas colunas e tipos de produção (information_schema.columns, medido em 17/12/2026). Nunca rodar no Supabase.
-- Em produção são visões security_invoker do dono postgres (que tem bypassrls), sem grant para anon e authenticated;
-- aqui são tabelas do dono, sem grant nenhum, para o ensaio pegar qualquer leitura que não passe pela função.
create schema banco_central;

create table banco_central.v_estrategias (
  id bigint, codigo text, nome text, hipotese text, segmento text, dono text, aba_central text, lista_id bigint,
  situacao text, inicio date, fim date, usa_sequencia_hubspot boolean, link_sequencia_hubspot text,
  fechada_em timestamptz, fonte text, fonte_ref text, carga_id bigint, criado_em timestamptz, criado_por text,
  atualizado_em timestamptz, atualizado_por text, excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_cadencias (
  id bigint, estrategia_id bigint, codigo text, nome text, microcluster text, n_toques smallint, dias text[],
  ordem_canais text[], quem_envia text, conta_envio text, situacao text, fechada_em timestamptz, fonte text,
  fonte_ref text, carga_id bigint, criado_em timestamptz, criado_por text, atualizado_em timestamptz,
  atualizado_por text, excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_inscricoes (
  id bigint, cadencia_id bigint, pessoa_id bigint, empresa_id bigint, chave_contato text, andamento text,
  gerou_reuniao text, conexao_em date, conexao_linkedin text, entrou_em date, fonte text, fonte_ref text,
  carga_id bigint, criado_em timestamptz, criado_por text, atualizado_em timestamptz, atualizado_por text,
  excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_toques (
  id bigint, inscricao_id bigint, toque_n smallint, nome text, canal text, copy_id bigint, texto text, aprovacao text,
  envio text, enviado_em timestamptz, enviado_por text, sinal_id bigint, fonte text, fonte_ref text, carga_id bigint,
  criado_em timestamptz, criado_por text, atualizado_em timestamptz, atualizado_por text, excluido_em timestamptz,
  excluido_por text, motivo_exclusao text);

create table banco_central.v_respostas (
  id bigint, inscricao_id bigint, toque_id bigint, recebida_em timestamptz, canal text, tipo text, resumo text,
  analise text, interesse text, fonte text, fonte_ref text, carga_id bigint, criado_em timestamptz, criado_por text,
  atualizado_em timestamptz, atualizado_por text, excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_reunioes (
  id bigint, inscricao_id bigint, toque_id bigint, resposta_id bigint, canal_pedido text, canal_confirmacao text,
  situacao text, data_reuniao timestamptz, passada_vendas_em timestamptz, hubspot_deal_id text, responsavel text,
  fonte text, fonte_ref text, carga_id bigint, criado_em timestamptz, criado_por text, atualizado_em timestamptz,
  atualizado_por text, excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_copies (
  id bigint, cadencia_id bigint, toque_n smallint, variacao text, canal text, assunto text, texto text,
  versao smallint, aprovacao text, aprovado_por text, aprovado_em timestamptz, comentario text, fonte text,
  fonte_ref text, carga_id bigint, criado_em timestamptz, criado_por text, atualizado_em timestamptz,
  atualizado_por text, excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_copia_diaria_ultima (
  carga_id bigint, iniciada_em timestamptz, terminada_em timestamptz, situacao text, contagens jsonb, avisos jsonb,
  divergencias integer);

create table banco_central.v_resumo_estrategia (
  estrategia_id bigint, codigo text, nome text, situacao text, empresas_trabalhadas bigint,
  contatos_trabalhados bigint, toques_realizados bigint, contatos_responderam bigint, emails_enviados bigint,
  reunioes_marcadas bigint, reunioes_realizadas bigint, reunioes_pedidas bigint, convites_enviados bigint);

-- Produção: zero grant para anon e authenticated no esquema e nas visões.
revoke all on schema banco_central from public, anon, authenticated;
do $$
declare t text;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'banco_central' and c.relkind = 'r' loop
    execute format('revoke all on table banco_central.%I from public, anon, authenticated', t);
  end loop;
end;
$$;
