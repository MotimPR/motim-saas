-- Migração banco_central_nota_v2_1_mesma_turma (versão 20261118164305).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (dado pessoal do CEO); a versão aplicada no banco tem o literal.

do $$
declare d text; n int;
begin
  d := pg_get_viewdef('banco_central.v_fila_direito_usp'::regclass);
  n := (length(d) - length(replace(d, 'contemporaneo''::text) THEN 3', ''))) / length('contemporaneo''::text) THEN 3');
  if n <> 1 then raise exception 'trecho da época encontrado % vezes', n; end if;
  -- A turma de referência é a do CEO (o ano de início dela abre a janela de época). [H] mesma turma, 5 pontos, além da época.
  d := replace(d, 'contemporaneo''::text) THEN 3', 'contemporaneo''::text) THEN (3 + CASE WHEN (b.turma = ''<turma de referência>'') THEN 5 ELSE 0 END)');
  execute 'create or replace view banco_central.v_fila_direito_usp with (security_invoker = true) as ' || d;
end $$;
comment on view banco_central.v_fila_direito_usp is 'Fila da Direito USP com os filtros do teste, da empresa, de exclusão e de calor. Nota v2.1 (18/11/2026), de 0 a 100, com pesos pelo Estudo Revenue; a mesma turma do CEO (a turma de referência) soma 5 pontos à época contemporânea. Os pesos marcados como hipótese são relidos depois do report de 07/12.';
revoke all on banco_central.v_fila_direito_usp from public, anon, authenticated, service_role;
