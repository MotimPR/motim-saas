-- Migração banco_central_marcacoes_do_ceo (versão 20261119195517).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

-- Relação com o CEO: os níveis da reunião de 18/11/2026 (conexão fria = intermediário: o CEO conhece alguém que conhece a pessoa)
alter table banco_central.relacao_ceo drop constraint relacao_ceo_relacao_check;
alter table banco_central.relacao_ceo add constraint relacao_ceo_relacao_check
  check (relacao is null or relacao = any (array['conhecido','conexao_fria','desconhecido','duvida','proximo_demais','frio']));
alter table banco_central.relacao_ceo add column if not exists relacao_fonte text, add column if not exists relacao_em timestamptz;
comment on column banco_central.relacao_ceo.relacao is 'Marcação do CEO: conhecido / conexao_fria (intermediário: conhece alguém que conhece) / desconhecido / duvida / proximo_demais. "frio" é o valor antigo, sem marcação.';

-- Seleção do CEO para uma campanha (teste de novembro: entra / talvez / não), com a onda e o comentário dele
create table if not exists banco_central.selecao_campanha (
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  lista_id bigint not null references banco_central.listas(id),
  selecao text check (selecao is null or selecao in ('entra','talvez','nao')),
  onda text check (onda is null or onda in ('V0','V1','segunda_onda')),
  comentario text,
  marcado_por text not null default 'ceo',
  fonte text not null,
  marcado_em timestamptz not null default now(),
  primary key (pessoa_id, lista_id)
);
alter table banco_central.selecao_campanha enable row level security;
alter table banco_central.selecao_campanha force row level security;
revoke all on banco_central.selecao_campanha from public, anon, authenticated, service_role;
comment on table banco_central.selecao_campanha is 'Seleção do CEO por campanha (entra, talvez, não), a onda (V0 = abordagem manual do início, V1 = lista atual, segunda_onda = depois) e o comentário dele. Vem da Central de Controle e das reuniões.';
