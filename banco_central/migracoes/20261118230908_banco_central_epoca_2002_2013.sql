-- Migração banco_central_epoca_2002_2013 (versão 20261118230908).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (dado pessoal do CEO); a versão aplicada no banco tem o literal.

do $$
declare v text; d text;
begin
  foreach v in array array['v_fila_direito_usp','v_pessoas_completo'] loop
    d := pg_get_viewdef(('banco_central.'||v)::regclass);
    d := replace(d, '(f.ano_inicio <= <ano inicial da janela de época - 6>)', '(f.ano_inicio <= 2001)');
    d := replace(d, '(f.ano_inicio <= <ano final da janela de época>)', '(f.ano_inicio <= 2013)');
    d := replace(d, '(f.ano_conclusao <= <ano inicial da janela de época - 1>)', '(f.ano_conclusao <= 2006)');
    d := replace(d, '(f.ano_conclusao <= <ano final da janela de época + 5>)', '(f.ano_conclusao <= 2018)');
    execute format('create or replace view banco_central.%I with (security_invoker = true) as %s', v, d);
  end loop;
end $$;
comment on view banco_central.v_fila_direito_usp is 'Fila do teste Direito USP. Época pela entrada na graduação: antes até 2001, contemporâneo de 2002 a 2013 (regra do CEO, reunião de 18/11/2026), depois de 2014 em diante; sem entrada, pela conclusão: antes até 2006, contemporâneo de 2007 a 2018, depois de 2019 em diante.';
