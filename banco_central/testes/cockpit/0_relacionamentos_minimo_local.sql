-- Só para o ensaio fora do Supabase (run_local_3.sh e mutantes_3.py), depois do 0_banco_central_minimo_local.sql e do
-- 0_fila_minimo_local.sql. Nunca rodar no Supabase.
-- A tabela e as 2 visões do banco_central que a cockpit_3 (MOT-496) lê além das da cockpit_1 e da cockpit_2, com as
-- mesmas colunas e tipos de produção (information_schema.columns, medido em 18/12/2026). As visões viram tabelas, como
-- as v_* dos outros arquivos. Sem grant nenhum, para o ensaio pegar qualquer leitura que não passe pela função.
-- Os checks de produção vão junto (pg_constraint, 18/12/2026): o ensaio confere que cada valor deles tem linha.

-- A tabela, não a visão: o "não quero" vale para qualquer inscrição da pessoa, inclusive a excluída.
create table banco_central.inscricoes (
  id bigint, cadencia_id bigint, pessoa_id bigint, empresa_id bigint, chave_contato text, andamento text,
  gerou_reuniao text, conexao_em date, conexao_linkedin text, entrou_em date, fonte text, fonte_ref text,
  carga_id bigint, criado_em timestamptz, criado_por text, atualizado_em timestamptz, atualizado_por text,
  excluido_em timestamptz, excluido_por text, motivo_exclusao text);

create table banco_central.v_relacionamentos (
  id bigint, pessoa_id bigint, empresa_id bigint, estrategia_id bigint, inscricao_id bigint,
  situacao text check (situacao in ('retomar', 'com_vendas', 'historico', 'concluido')),
  motivo_abertura text check (motivo_abertura in ('pediu_material', 'indicou', 'pediu_reuniao', 'reuniao_realizada',
    'mais_para_frente', 'outro')),
  contexto text, proximo_passo text, prometido text,
  canal text check (canal in ('linkedin', 'email', 'whatsapp', 'reuniao')),
  responsavel text, retomar_em date,
  retomar_mes date check (retomar_mes is null or extract(day from retomar_mes) = 1),
  hubspot_deal_id text, versao integer, fonte text, fonte_ref text, carga_id bigint, criado_em timestamptz,
  criado_por text, atualizado_em timestamptz, atualizado_por text, excluido_em timestamptz, excluido_por text,
  motivo_exclusao text);

create table banco_central.v_relacionamento_interacoes (
  id bigint, relacionamento_id bigint, em timestamptz,
  canal text check (canal in ('linkedin', 'email', 'whatsapp', 'reuniao', 'telefone')),
  quem text, resumo text check (btrim(resumo) <> ''), fonte text, fonte_ref text, carga_id bigint,
  criado_em timestamptz, criado_por text, atualizado_em timestamptz, atualizado_por text, excluido_em timestamptz,
  excluido_por text, motivo_exclusao text);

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
