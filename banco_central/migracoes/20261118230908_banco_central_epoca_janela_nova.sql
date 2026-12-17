-- Migração banco_central_epoca_<anos da janela nova> (versão 20261118230908). O nome no banco leva os anos; o nome do arquivo, não.
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (dado pessoal do CEO); a versão aplicada no banco tem o literal.

do $$
declare v text; d text;
begin
  foreach v in array array['v_fila_direito_usp','v_pessoas_completo'] loop
    d := pg_get_viewdef(('banco_central.'||v)::regclass);
    d := replace(d, '(f.ano_inicio <= <ano inicial da janela de época - 6>)', '(f.ano_inicio <= <corte de antes pela entrada, janela nova>)');
    d := replace(d, '(f.ano_inicio <= <ano final da janela de época>)', '(f.ano_inicio <= <corte de contemporâneo pela entrada, janela nova>)');
    d := replace(d, '(f.ano_conclusao <= <ano inicial da janela de época - 1>)', '(f.ano_conclusao <= <corte de antes pela conclusão, janela nova>)');
    d := replace(d, '(f.ano_conclusao <= <ano final da janela de época + 5>)', '(f.ano_conclusao <= <corte de contemporâneo pela conclusão, janela nova>)');
    execute format('create or replace view banco_central.%I with (security_invoker = true) as %s', v, d);
  end loop;
end $$;
comment on view banco_central.v_fila_direito_usp is 'Fila do teste Direito USP. Época pela entrada na graduação: antes, contemporâneo e depois, pelos cortes da janela de época (reunião de 18/11/2026); sem entrada, pela conclusão, com os mesmos três grupos.';
