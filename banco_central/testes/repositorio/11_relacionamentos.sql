-- Ensaio da migração 11 (relacionamentos, 20261125134802). Para repetir num banco sem ela: rodar o SQL da migração e este arquivo na mesma chamada; o raise do fim desfaz tudo e devolve o resultado de cada teste.
-- Resultado esperado (ensaio de 25/11/2026): faixa_mes_futuro=agendado, upd_v0_1=1, upd_v0_2=0, versao_depois=1, faixa_ontem=ate_hoje, ultima=segunda conversa, resumo_vazio=recusado, duplicado=recusado, na_fila_com_vendas=0, excluido_marcado=true, na_visao=0, novo_apos_exclusao=true, faixa_sem_data=sem_data, mes_dia2=recusado, anon_select=false, auth_select_fila=false, rls=true.

do $t$
declare
  v_p bigint; v_e bigint; v_id bigint; v_id2 bigint; v_n int; r jsonb := '{}'::jsonb; v_aud int;
begin
  perform set_config('app.usuario', 'ensaio repositorio 11', true);
  select id, empresa_id into v_p, v_e from banco_central.pessoas where coalesce(opt_out,false)=false order by id limit 1;
  insert into banco_central.relacionamentos (pessoa_id, empresa_id, estrategia_id, situacao, motivo_abertura, proximo_passo, canal, retomar_mes)
    values (v_p, v_e, 11, 'retomar', 'mais_para_frente', 'teste', 'linkedin', date_trunc('month', now() + interval '1 month')::date) returning id into v_id;
  select jsonb_build_object('faixa_mes_futuro', faixa, 'resp', responsavel, 'versao', versao) into r from banco_central.v_fila_hoje where relacionamento_id = v_id;
  -- trava otimista: a primeira gravação com versao 0 passa, a segunda com versao 0 não muda nada
  update banco_central.relacionamentos set retomar_em = current_date - 1 where id = v_id and versao = 0;
  get diagnostics v_n = row_count; r := r || jsonb_build_object('upd_v0_1', v_n);
  update banco_central.relacionamentos set retomar_em = current_date + 10 where id = v_id and versao = 0;
  get diagnostics v_n = row_count; r := r || jsonb_build_object('upd_v0_2', v_n);
  r := r || (select jsonb_build_object('faixa_ontem', faixa, 'versao_depois', versao) from banco_central.v_fila_hoje where relacionamento_id = v_id);
  insert into banco_central.relacionamento_interacoes (relacionamento_id, canal, quem, resumo) values (v_id, 'email', 'ensaio', 'primeira conversa');
  insert into banco_central.relacionamento_interacoes (relacionamento_id, em, canal, quem, resumo) values (v_id, now() + interval '1 minute', 'whatsapp', 'ensaio', 'segunda conversa');
  r := r || (select jsonb_build_object('ultima', ultima_interacao, 'ultima_canal', ultima_interacao_canal) from banco_central.v_fila_hoje where relacionamento_id = v_id);
  -- resumo vazio é recusado
  begin
    insert into banco_central.relacionamento_interacoes (relacionamento_id, resumo) values (v_id, '   ');
    r := r || '{"resumo_vazio":"aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"resumo_vazio":"recusado"}'; end;
  -- duplicado ativo na mesma pessoa e estratégia é recusado
  begin
    insert into banco_central.relacionamentos (pessoa_id, estrategia_id) values (v_p, 11);
    r := r || '{"duplicado":"aceitou (ERRO)"}';
  exception when unique_violation then r := r || '{"duplicado":"recusado"}'; end;
  -- com_vendas sai da fila
  update banco_central.relacionamentos set situacao = 'com_vendas' where id = v_id;
  r := r || jsonb_build_object('na_fila_com_vendas', (select count(*) from banco_central.v_fila_hoje where relacionamento_id = v_id));
  -- exclusão vira marcação e libera um novo ativo
  perform set_config('app.motivo_exclusao', 'teste do ensaio', true);
  delete from banco_central.relacionamentos where id = v_id;
  r := r || (select jsonb_build_object('excluido_marcado', excluido_em is not null, 'motivo', motivo_exclusao, 'na_visao', (select count(*) from banco_central.v_relacionamentos where id = v_id)) from banco_central.relacionamentos where id = v_id);
  insert into banco_central.relacionamentos (pessoa_id, estrategia_id) values (v_p, 11) returning id into v_id2;
  r := r || jsonb_build_object('novo_apos_exclusao', v_id2 is not null, 'faixa_sem_data', (select faixa from banco_central.v_fila_hoje where relacionamento_id = v_id2));
  select count(*) into v_aud from banco_central.auditoria where tabela in ('relacionamentos','relacionamento_interacoes');
  r := r || jsonb_build_object('linhas_auditoria', v_aud,
    'autor_auditoria', (select string_agg(distinct feito_por, ',') from banco_central.auditoria where tabela = 'relacionamentos'));
  -- dia 2 em retomar_mes é recusado
  begin
    update banco_central.relacionamentos set retomar_mes = '2026-12-02' where id = v_id2;
    r := r || '{"mes_dia2":"aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"mes_dia2":"recusado"}'; end;
  r := r || jsonb_build_object('anon_select', has_table_privilege('anon','banco_central.relacionamentos','select'),
    'auth_select_fila', has_table_privilege('authenticated','banco_central.v_fila_hoje','select'),
    'rls', (select relrowsecurity from pg_class where oid='banco_central.relacionamentos'::regclass));
  raise exception 'ENSAIO %', r;
end $t$;
