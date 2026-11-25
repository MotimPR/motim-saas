-- Migração banco_central_v0_base_unica (versão 20261118124346).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

-- Base única de contatos da Motim (decisões 36 e 42, 18/11/2026).
-- Substitui o esquema crawler_coleta, criado vazio no mesmo dia.
drop schema if exists crawler_coleta cascade;

create schema banco_central;
comment on schema banco_central is 'Base única de contatos da Motim: empresas e pessoas de todas as fontes, com listas (Direito USP, warm leads, imprensa) como atributos. Dado pessoal: só o papel dono lê. Fora dos esquemas expostos pela API.';

create table banco_central.empresas (
  id bigint generated always as identity primary key,
  chave text not null unique,              -- linkedin:<slug> | dominio:<dominio> | nome:<nome normalizado>
  chave_fraca boolean not null default true,
  nome text not null,
  dominio text, linkedin_url text,
  funcionarios int, porte_faixa text, setor text, cidade text, pais text,
  icp text check (icp is null or icp in ('sim','nao_501_1000','nao_mais_1000','nao_ate_50','sem_dado')),
  hubspot_id text, apollo_id text,
  situacao_hubspot text check (situacao_hubspot is null or situacao_hubspot in ('cliente','ex_cliente','negociacao_aberta','negociacao_perdida','lead','nenhuma')),
  warm_leads_prioridade text, warm_leads_rotulo text,
  agencia_ou_time_pr boolean,
  observacoes text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table banco_central.pessoas (
  id bigint generated always as identity primary key,
  chave text not null unique,              -- linkedin:<slug> | email:<email> | hubspot:<id> | apollo:<id>
  nome text not null,
  cargo text,
  empresa_id bigint references banco_central.empresas(id),
  linkedin_url text,
  cidade text, pais text,
  senioridade text, departamento text,
  papel text check (papel is null or papel in ('decisor','ponte','fora','a_classificar')),
  contexto text check (contexto is null or contexto in ('empresa','escritorio_advocacia','academia','setor_publico','entidade_classe','imprensa','autonomo','sem_cargo')),
  -- Direito USP como coluna (e na tabela de listas)
  direito_usp boolean not null default false,
  direito_usp_turma int,
  direito_usp_epoca text check (direito_usp_epoca is null or direito_usp_epoca in ('antes','contemporaneo','depois','sem_ano')),
  direito_usp_graduacao_confirmada boolean,
  grau_ceo text check (grau_ceo is null or grau_ceo in ('1','2','3')),
  conexao_ceo_desde date, conversou_com_ceo boolean,
  relacao_ceo text check (relacao_ceo is null or relacao_ceo in ('conhecido','conexao_fria','frio','proximo_demais')),
  hubspot_id text, apollo_id text,
  piloto_usp boolean not null default false,
  opt_out boolean not null default false,
  excluido_motivo text,
  fontes text[] not null default '{}',
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create index on banco_central.pessoas (empresa_id);
create index on banco_central.pessoas (direito_usp) where direito_usp;

create table banco_central.contatos (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  tipo text not null check (tipo in ('email','telefone')),
  valor text not null,
  origem text not null,
  status text,
  visto_em timestamptz not null default now(),
  unique (pessoa_id, tipo, valor)
);

create table banco_central.listas (
  pessoa_id bigint references banco_central.pessoas(id) on delete cascade,
  empresa_id bigint references banco_central.empresas(id) on delete cascade,
  lista text not null,                    -- direito_usp, warm_leads, imprensa, apollo:<nome da lista>, ...
  origem text not null,
  entrou_em timestamptz not null default now(),
  check (pessoa_id is not null or empresa_id is not null)
);
create unique index on banco_central.listas (coalesce(pessoa_id,0), coalesce(empresa_id,0), lista);

create table banco_central.registros_fonte (
  id bigint generated always as identity primary key,
  fonte text not null,                    -- apollo, hubspot, sales_navigator, warm_leads, funil_unico, contatos_usp, piloto, pipedrive, rd_station, cvm, export_linkedin, cowork
  id_na_fonte text,
  pessoa_id bigint references banco_central.pessoas(id) on delete set null,
  empresa_id bigint references banco_central.empresas(id) on delete set null,
  lote text not null,
  coletado_em timestamptz not null default now(),
  dados jsonb not null default '{}'::jsonb
);
create index on banco_central.registros_fonte (fonte, id_na_fonte);

create table banco_central.responsaveis_marketing (
  id bigint generated always as identity primary key,
  empresa_id bigint not null references banco_central.empresas(id) on delete cascade,
  pessoa_id bigint references banco_central.pessoas(id) on delete set null,
  nome text not null, cargo text, fonte text not null,
  visto_em timestamptz not null default now()
);

create view banco_central.v_contatos with (security_invoker = true) as
select p.id, p.nome, p.cargo, e.nome as empresa, e.porte_faixa, e.funcionarios, e.setor, e.icp,
       e.situacao_hubspot, e.warm_leads_prioridade,
       p.papel, p.contexto, p.direito_usp, p.direito_usp_turma, p.direito_usp_epoca,
       p.grau_ceo, p.relacao_ceo, p.conversou_com_ceo, p.piloto_usp, p.opt_out,
       (select string_agg(valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='email') as emails,
       (select string_agg(valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='telefone') as telefones,
       (select string_agg(lista, ', ' order by lista) from banco_central.listas l where l.pessoa_id=p.id) as listas,
       p.linkedin_url, array_to_string(p.fontes, ', ') as fontes, p.atualizado_em
from banco_central.pessoas p left join banco_central.empresas e on e.id=p.empresa_id;

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname='banco_central' loop
    execute format('alter table banco_central.%I enable row level security', t);
    execute format('alter table banco_central.%I force row level security', t);
  end loop;
end $$;
revoke all on schema banco_central from public, anon, authenticated, service_role;
revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all sequences in schema banco_central from public, anon, authenticated, service_role;
alter default privileges in schema banco_central revoke all on tables from public, anon, authenticated, service_role;
alter default privileges in schema banco_central revoke all on sequences from public, anon, authenticated, service_role;
