-- Migração banco_central_sem_nome_do_ceo (versão 20261118180352).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome e dado pessoal do CEO); a versão aplicada no banco tem o literal.

do $$
declare d text;
begin
  d := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  -- As colunas da planilha que citam o CEO pelo nome passam a ser lidas por padrão genérico.
  d := replace(d, 'jsonb_object_agg(hdr->>k,',
    'jsonb_object_agg(regexp_replace(regexp_replace(hdr->>k, ''^viu_perfil_[a-z]+$'', ''viu_perfil_ceo''), ''^interagiu_[a-z]+_motim$'', ''interagiu_ceo_motim''),');
  d := replace(d, '''<viu_perfil_ + nome do CEO>''', '''viu_perfil_ceo''');
  d := replace(d, '''<interagiu_ + nome do CEO + _motim>''', '''interagiu_ceo_motim''');
  if d ~* '<nome do CEO>' then raise exception 'ainda há o nome na função'; end if;
  execute d;
end $$;
revoke all on function banco_central.carga_cowork_1o_grau(jsonb) from public, anon, authenticated, service_role;
comment on view banco_central.v_fila_direito_usp is 'Fila da Direito USP. Época contemporânea = esteve na faculdade na janela de época, a de convivência com o CEO. Nota v2.2 (18/11/2026), de 0 a 100, pesos pelo Estudo Revenue; os de hipótese são relidos depois do report de 07/12.';
comment on column banco_central.pessoas.listas_apollo is 'Listas do Apollo de onde a pessoa veio (o nome de cada lista, como está no Apollo). Mantida pelo gatilho a partir de banco_central.pessoa_lista.';
