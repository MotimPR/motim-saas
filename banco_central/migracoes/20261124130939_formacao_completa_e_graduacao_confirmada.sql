-- Migração formacao_completa_e_graduacao_confirmada (versão 20261124130939).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

alter table banco_central.pessoas add column if not exists formacao_completa text;
alter table banco_central.pessoas add column if not exists formacao_completa_fonte text;
comment on column banco_central.pessoas.formacao_completa is 'Formação completa como o Cowork leu na lista de formação do LinkedIn (graduação, pós, MBA, LL.M., mestrado, intercâmbio). Texto livre, sem dado sensível.';

do $do$
declare d text; n1 int; n2 int;
begin
  d := pg_get_viewdef('banco_central.v_aba_usp_novembro'::regclass, true);
  n1 := (select count(*) from regexp_matches(d, $q$AND fo\.grau = 'graduacao'::text\)\) AS grad_cowork$q$, 'g'));
  n2 := (select count(*) from regexp_matches(d, $q$COALESCE\(formacoes_txt, ''::text\)$q$, 'g'));
  if n1 <> 1 or n2 <> 1 then raise exception 'trechos não encontrados: % %', n1, n2; end if;
  d := replace(d, $q$AND fo.grau = 'graduacao'::text)) AS grad_cowork$q$, $q$AND fo.grau = 'graduacao'::text AND fo.confirmada)) AS grad_cowork$q$);
  d := replace(d, $q$COALESCE(formacoes_txt, ''::text)$q$,
    $q$concat_ws(' || ', (select 'completa (Cowork): ' || p_fc.formacao_completa from banco_central.pessoas p_fc where p_fc.id = v.id and p_fc.formacao_completa is not null), nullif(v.formacoes_txt, ''::text))$q$);
  execute 'create or replace view banco_central.v_aba_usp_novembro as ' || d;
end $do$;

update banco_central.pessoa_lista pl set motivo_saida = case p.contexto when 'academia' then 'academia' else 'setor_publico' end
from banco_central.pessoas p
where pl.pessoa_id = p.id and pl.lista_id = 1 and pl.status = 'fora_da_fila' and pl.motivo_saida is null
  and p.contexto in ('academia','setor_publico') and p.id in (5658, 5685, 5202, 5410);
