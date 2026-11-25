-- Migração banco_central_cargas_temporarias (versão 20261118181732).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- O hash do código da carga temporária foi trocado por '<removido>' neste arquivo; no banco ficou o valor original (a autorização valia só por 2 horas).

create table if not exists banco_central.cargas_temporarias (
  token_sha256 text primary key check (token_sha256 ~ '^[0-9a-f]{64}$'),
  finalidade text not null,
  expira_em timestamptz not null,
  criada_em timestamptz not null default now()
);
comment on table banco_central.cargas_temporarias is 'Autorização de cargas pontuais por função temporária: guarda só o hash do código, com validade curta. Apagar a linha revoga.';
alter table banco_central.cargas_temporarias enable row level security;
alter table banco_central.cargas_temporarias force row level security;
revoke all on banco_central.cargas_temporarias from public, anon, authenticated, service_role;
insert into banco_central.cargas_temporarias (token_sha256, finalidade, expira_em)
values ('<removido>', 'export do LinkedIn do CEO, 18/11/2026', now() + interval '2 hours');
