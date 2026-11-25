-- Migração banco_central_carga_cowork_outro_curso (versão 20261118180652).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

do $$
declare d text; antes text := 'v_motivo_turma := case when lower(coalesce(o->>''turma'','''')) in (''só pós'',''so pos'',''outra universidade'',''ribeirão preto'',''ribeirao preto'') then o->>''turma'' end;';
begin
  d := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  if position(antes in d) = 0 then raise exception 'trecho do motivo não encontrado'; end if;
  -- Fora da lista: só pós, outra universidade, Ribeirão Preto, outro curso na USP, ou papel "fora" com turma que não é ano.
  d := replace(d, antes, 'v_motivo_turma := case
      when lower(coalesce(o->>''turma'','''')) in (''só pós'',''so pos'',''outra universidade'',''ribeirão preto'',''ribeirao preto'') then o->>''turma''
      when lower(coalesce(o->>''turma'','''')) like ''outro curso%'' then o->>''turma''
      when o->>''papel_sugerido'' = ''fora'' and o->>''turma'' is not null and o->>''turma'' !~ ''^\d{4}$'' and lower(o->>''turma'') not in (''sem ano'',''sem_ano'') then o->>''turma''
    end;');
  execute d;
end $$;
revoke all on function banco_central.carga_cowork_1o_grau(jsonb) from public, anon, authenticated, service_role;
