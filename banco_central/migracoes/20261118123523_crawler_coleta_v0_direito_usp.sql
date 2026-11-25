-- Migração crawler_coleta_v0_direito_usp (versão 20261118123523).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

-- Base de coleta da lista Direito USP (decisão 42, 18/11/2026).
-- Esquema próprio, fora da API pública, sem acesso para anon e authenticated.
create schema if not exists crawler_coleta;
comment on schema crawler_coleta is 'Base de coleta do crawler de ex-alunos (Direito USP). Dado pessoal: só o papel dono lê. Fora dos esquemas expostos pela API. Decisão 42 da proposta do crawler.';

create table crawler_coleta.registros (
  id bigint generated always as identity primary key,
  fonte text not null check (fonte in ('sales_navigator','sales_navigator_1o_grau','apollo','hubspot','warm_leads','funil_unico','contatos_usp','piloto','export_linkedin','cowork_perfil','manual')),
  lote text not null,
  coletado_em timestamptz not null default now(),
  chave_perfil text,
  nome text, cargo text, empresa text, empresa_chave text,
  porte_faixa text, setor text, local text, grau text,
  turma int, epoca text check (epoca is null or epoca in ('antes','contemporaneo','depois','sem_ano')),
  trabalha_em_empresa text, papel text, sinais text,
  extra jsonb not null default '{}'::jsonb
);
create index on crawler_coleta.registros (chave_perfil);
create index on crawler_coleta.registros (empresa_chave);

create table crawler_coleta.empresas (
  chave text primary key,
  nome text not null,
  chave_fraca boolean not null default true,
  dominio text, linkedin_url text,
  porte_faixa text, setor text,
  icp text check (icp is null or icp in ('sim','nao_501_1000','nao_mais_1000','nao_ate_50','sem_dado')),
  hubspot_id text,
  situacao_hubspot text check (situacao_hubspot is null or situacao_hubspot in ('cliente','ex_cliente','negociacao_aberta','contato_existente','nenhuma')),
  warm_leads_rotulo text,
  origens text[] not null default '{}',
  atualizado_em timestamptz not null default now()
);

create table crawler_coleta.pessoas (
  chave_perfil text primary key,
  nome text not null,
  cargo text, empresa_chave text references crawler_coleta.empresas(chave),
  turma int, epoca text check (epoca is null or epoca in ('antes','contemporaneo','depois','sem_ano')),
  graduacao_confirmada boolean,
  contexto text check (contexto is null or contexto in ('empresa','escritorio_advocacia','academia','setor_publico','entidade_classe','autonomo','sem_cargo')),
  papel text check (papel is null or papel in ('decisor','ponte','fora')),
  grau text check (grau is null or grau in ('1','2','3')),
  conexao_desde date, conversou_com_ceo boolean,
  piloto boolean not null default false,
  excluido_motivo text,
  prioridade numeric,
  fontes text[] not null default '{}',
  atualizado_em timestamptz not null default now()
);

create table crawler_coleta.contatos (
  id bigint generated always as identity primary key,
  chave_perfil text not null references crawler_coleta.pessoas(chave_perfil) on delete cascade,
  tipo text not null check (tipo in ('email','telefone')),
  valor text not null,
  origem text not null,
  visto_em timestamptz not null default now(),
  unique (chave_perfil, tipo, valor)
);

create table crawler_coleta.responsaveis_marketing (
  id bigint generated always as identity primary key,
  empresa_chave text not null references crawler_coleta.empresas(chave) on delete cascade,
  nome text not null, cargo text, chave_perfil text,
  fonte text not null, visto_em timestamptz not null default now()
);

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname='crawler_coleta' loop
    execute format('alter table crawler_coleta.%I enable row level security', t);
    execute format('alter table crawler_coleta.%I force row level security', t);
  end loop;
end $$;

revoke all on schema crawler_coleta from public, anon, authenticated, service_role;
revoke all on all tables in schema crawler_coleta from public, anon, authenticated, service_role;
revoke all on all sequences in schema crawler_coleta from public, anon, authenticated, service_role;
alter default privileges in schema crawler_coleta revoke all on tables from public, anon, authenticated, service_role;
alter default privileges in schema crawler_coleta revoke all on sequences from public, anon, authenticated, service_role;
