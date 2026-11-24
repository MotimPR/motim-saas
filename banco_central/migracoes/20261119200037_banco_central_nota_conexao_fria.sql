-- Migração banco_central_nota_conexao_fria (versão 20261119200037).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

do $$
declare d text; a text := 'WHEN (b.grau_ceo = 1) THEN 10';
begin
  d := pg_get_viewdef('banco_central.v_fila_direito_usp'::regclass);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'trecho da nota não encontrado uma única vez'; end if;
  d := replace(d, a, 'WHEN (b.relacao = ''conexao_fria''::text) THEN 8 WHEN (b.relacao = ''desconhecido''::text) THEN 0 ' || a);
  execute 'create or replace view banco_central.v_fila_direito_usp with (security_invoker = true) as ' || d;
end $$;
