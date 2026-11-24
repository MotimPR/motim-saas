-- Migração carga_perfis_fila_porte_formatos (versão 20261120144037).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

do $do$
declare d text;
begin
  d := pg_get_functiondef('banco_central.carga_perfis_fila(jsonb)'::regprocedure);
  d := replace(d, $q$o->>'url_empresa_linkedin', o->>'funcionarios'$q$,
    $q$o->>'url_empresa_linkedin', replace(replace(replace(lower(o->>'funcionarios'),'.',''),' a ','-'),'mais de 10001','10001+')$q$);
  if position('mais de 10001' in d) = 0 then raise exception 'troca não aplicada'; end if;
  execute d;
end $do$;
