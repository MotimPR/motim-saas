-- Migração banco_central_cases_por_setor (versão 20261119200459).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (os cases e as observações por setor); a versão aplicada no banco tem o literal. Num
-- banco refeito por estes arquivos, a v_aba_usp_novembro mostra o marcador na coluna case_setor (MOT-426).

create table if not exists banco_central.cases_setor (
  id smallint primary key,
  categoria text not null,
  padrao text not null,
  cases text not null,
  observacao text
);
alter table banco_central.cases_setor enable row level security;
alter table banco_central.cases_setor force row level security;
revoke all on banco_central.cases_setor from public, anon, authenticated, service_role;
comment on table banco_central.cases_setor is 'Case que a Motim pode citar por setor, tirado da aba "USP novembro - copies" da Central de Controle (conferir o que pode ir por escrito). A ordem (id) decide quando o setor casa com mais de um padrão.';

insert into banco_central.cases_setor (id, categoria, padrao, cases, observacao) values
 (1, 'Fintech e serviços financeiros', '(financ|banco|bank|fintech|seguro|insurance|pagamento|payment|investiment|investment|capital|asset|cr[eé]dito|credit|wealth|securitiz|corretora|brokerage)', 'cases do setor: a lista real está só no banco', 'observação comercial: só no banco'),
 (2, 'Tecnologia B2B, dados e IA', '(software|tecnolog|technology|saas|internet|dados|\mdata\M|intelig[eê]ncia artificial|\mia\M|\mai\M|telecom|it services|servi[cç]os de ti|computa)', 'cases do setor: a lista real está só no banco', null),
 (3, 'Energia e infraestrutura', '(energia|energy|el[eé]tric|infraestrutura|infrastructure|data center|utilities|petr[oó]leo|oil|g[aá]s natural|minera|mining|renov[aá]v|renewable|saneamento|log[ií]stica|logistics|transport)', 'cases do setor: a lista real está só no banco', null),
 (4, 'Alimentos, benefícios e govtech', '(alimento|food|bebida|beverage|benef[ií]cio|benefits|wellness|bem-estar|govtech|governo|government|setor p[uú]blico)', 'cases do setor: a lista real está só no banco', 'observação comercial: só no banco')
on conflict (id) do update set categoria = excluded.categoria, padrao = excluded.padrao, cases = excluded.cases, observacao = excluded.observacao;

create or replace view banco_central.v_empresa_case with (security_invoker = true) as
select e.id empresa_id, c.categoria, c.cases
from banco_central.empresas e
cross join lateral (select cs.categoria, cs.cases from banco_central.cases_setor cs
                    where e.setor ~* cs.padrao order by cs.id limit 1) c;
revoke all on banco_central.v_empresa_case from public, anon, authenticated, service_role;
