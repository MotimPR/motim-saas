-- Migração banco_central_export_origens_ceo (versão 20261118181639).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

do $$
declare d text;
begin
  d := pg_get_functiondef('banco_central.carga_export_linkedin(jsonb)'::regprocedure);
  d := replace(d, '''<export_ + nome do CEO + _conexoes>''', '''export_ceo_conexoes''');
  d := replace(d, '''<export_ + nome do CEO + _mensagens>''', '''export_ceo_mensagens''');
  if d ~* '<nome do CEO>' then raise exception 'ainda há o nome'; end if;
  execute d;
end $$;
revoke all on function banco_central.carga_export_linkedin(jsonb) from public, anon, authenticated, service_role;
