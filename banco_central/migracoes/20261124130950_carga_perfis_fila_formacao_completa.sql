-- Migração carga_perfis_fila_formacao_completa (versão 20261124130950).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

do $do$
declare d text; alvo text := $q$v_url := coalesce(v_url, o->>'url_perfil');$q$;
begin
  d := pg_get_functiondef('banco_central.carga_perfis_fila(jsonb)'::regprocedure);
  if (select count(*) from regexp_matches(d, 'v_url := coalesce\(v_url, o->>''url_perfil''\);', 'g')) <> 1 then raise exception 'âncora não encontrada'; end if;
  d := replace(d, alvo, alvo || $q$
    -- 24/11: a formação completa (coluna curso_e_instituicao) passa a ser guardada
    if v_pid is not null and o->>'curso_e_instituicao' is not null then
      update pessoas set formacao_completa = o->>'curso_e_instituicao', formacao_completa_fonte = 'cowork_perfis_fila', atualizado_em = now() where id = v_pid;
    end if;$q$);
  execute d;
end $do$;
