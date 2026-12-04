-- Ensaio da migração repositorio_12 (abas [Fila] casadas pelo nome). Para repetir num banco sem ela: rodar o SQL
-- da migração e este arquivo na mesma chamada; o raise do fim desfaz tudo e devolve o resultado de cada teste.
-- Resultado esperado: nome_antigo=0, nome_novo=1, n_cab=79, cab_78=ID no banco central, cab_79=Observação do time,
-- linhas_iguais=true, prefixo_novo_aceito=true, prefixo_errado=recusado, linhas_novo_nome>0.
-- Ensaio de 04/12/2026 em produção (num bloco só, desfeito pelo raise): visão com 79 colunas e 79 cabeçalhos,
-- nome_antigo=0, nome_novo=1, linhas_novo_nome=726, linhas_iguais=true, cab_78=ID no banco central,
-- fila_grava_time com o nome novo respondeu, prefixo_novo_aceito=true, prefixo_errado=recusado.
do $t$
declare r jsonb := '{}'::jsonb; v_cab text[]; v_lin jsonb;
begin
  r := r || jsonb_build_object('nome_antigo', (select count(*) from banco_central.abas_fila where aba = '[Fila] Direito USP'));
  r := r || jsonb_build_object('nome_novo', (select count(*) from banco_central.abas_fila where aba = 'Fila | Direito USP'));
  select cabecalhos into v_cab from banco_central.abas_fila where aba = 'Fila | Direito USP';
  r := r || jsonb_build_object('n_cab', array_length(v_cab, 1), 'cab_78', v_cab[78], 'cab_79', v_cab[79]);
  v_lin := banco_central.fila_linhas('Fila | Direito USP');
  r := r || jsonb_build_object('linhas_novo_nome', jsonb_array_length(v_lin),
    'linhas_iguais', (select bool_and(jsonb_array_length(x) = array_length(v_cab, 1)) from jsonb_array_elements(v_lin) x));
  insert into banco_central.abas_fila (aba, lista_id, visao) values ('Fila | Teste do ensaio', 9, 'v_fila_direito_usp_aba');
  r := r || '{"prefixo_novo_aceito": true}';
  begin
    insert into banco_central.abas_fila (aba, lista_id, visao) values ('Teste errado', 9, 'v_fila_direito_usp_aba');
    r := r || '{"prefixo_errado": "aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"prefixo_errado": "recusado"}'; end;
  raise exception 'ENSAIO %', r;
end $t$;
