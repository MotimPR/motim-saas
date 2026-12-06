-- Ensaio da migração repositorio_13 (nao_e_direito_usp). Para repetir num banco sem ela: rodar o SQL da migração
-- e este arquivo na mesma chamada; o raise do fim desfaz tudo e devolve o resultado de cada teste.
-- Resultado esperado: sem_graduacao=0, nao_e_direito_usp=252, detalhes {outra_universidade:105, outro_curso_usp:60,
-- nao_informado:47, so_pos_usp:38, nao_concluiu:1, direito_ribeirao_preto:1}, funcao_trechos_novos=2,
-- visao_trechos_novos=1, linhas_aba=573 em 06/12/2026, colunas_por_linha=79, sem_graduacao_recusado=recusado,
-- detalhe_errado=recusado, nenhum_fora_na_aba=true.
-- Ensaio de 06/12/2026 em produção, repetido com 252 (num bloco só, desfeito pelo raise, conferido depois: 252 com
-- sem_graduacao e sem a coluna nova): sem_graduacao=0, nao_e_direito_usp=252, funcao_trechos_novos=2,
-- visao_trechos_novos=1, linhas_aba=573, colunas_por_linha=79-79, nenhum_fora_na_aba=true, sem_graduacao_recusado=recusado,
-- detalhe_errado=recusado. linhas_aba muda a cada pessoa nova da lista; o que importa é nenhum_fora_na_aba=true.
-- No ensaio, a lista de detalhes foi trocada por uma versão curta (as mesmas 252 pessoas, tiradas do banco); a lista
-- completa da migração foi conferida à parte contra o banco: os mesmos 252 IDs, nenhum repetido.
-- Histórico: o primeiro ensaio, de 04/12/2026, deu 248 e linhas_aba=478. Em 05/12/2026 a checagem dos candidatos da CVM
-- marcou mais 3 pessoas (2 só com pós na USP, 1 de outra universidade) e a trava passou a 251 (linhas_aba=549). Em
-- 06/12/2026 a checagem da CVM de 2024 marcou mais 1 (graduação em outra faculdade) e a trava passou a 252. Se o número
-- mudar de novo antes de aplicar, a trava para sem mudar nada: atualizar a lista e repetir o ensaio.
-- A primeira tentativa parou na trava da função (2 trechos entre aspas, não 3), sem mudar nada; a migração foi corrigida.
do $t$
declare r jsonb := '{}'::jsonb; v_lin jsonb; v_def text; v_aba text;
begin
  r := r || jsonb_build_object('sem_graduacao', (select count(*) from banco_central.pessoa_lista where motivo_saida = 'sem_graduacao'));
  r := r || jsonb_build_object('nao_e_direito_usp', (select count(*) from banco_central.pessoa_lista where lista_id = 1 and motivo_saida = 'nao_e_direito_usp'));
  r := r || jsonb_build_object('detalhes', (select jsonb_object_agg(motivo_detalhe, n) from (
          select motivo_detalhe, count(*) n from banco_central.pessoa_lista where motivo_saida = 'nao_e_direito_usp' group by 1) x));
  v_def := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  r := r || jsonb_build_object('funcao_trechos_novos', (length(v_def) - length(replace(v_def, '''nao_e_direito_usp''', ''))) / length('''nao_e_direito_usp'''));
  v_def := pg_get_viewdef('banco_central.v_aba_usp_novembro'::regclass);
  r := r || jsonb_build_object('visao_trechos_novos', (length(v_def) - length(replace(v_def, '''nao_e_direito_usp''', ''))) / length('''nao_e_direito_usp'''));
  select aba into v_aba from banco_central.abas_fila where visao = 'v_fila_direito_usp_aba' limit 1;
  v_lin := banco_central.fila_linhas(v_aba);
  r := r || jsonb_build_object('linhas_aba', jsonb_array_length(v_lin),
    'colunas_por_linha', (select min(jsonb_array_length(x)) || '-' || max(jsonb_array_length(x)) from jsonb_array_elements(v_lin) x),
    'nenhum_fora_na_aba', not exists (select 1 from jsonb_array_elements(v_lin) x
       join banco_central.pessoa_lista pl on pl.pessoa_id = (nullif(x ->> 77, ''))::bigint and pl.lista_id = 1 and pl.motivo_saida = 'nao_e_direito_usp'));
  begin
    update banco_central.pessoa_lista set motivo_saida = 'sem_graduacao' where pessoa_id = (select min(pessoa_id) from banco_central.pessoa_lista where motivo_saida = 'nao_e_direito_usp') and lista_id = 1;
    r := r || '{"sem_graduacao_recusado": "aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"sem_graduacao_recusado": "recusado"}'; end;
  begin
    update banco_central.pessoa_lista set motivo_detalhe = 'qualquer' where pessoa_id = (select min(pessoa_id) from banco_central.pessoa_lista where motivo_saida = 'nao_e_direito_usp') and lista_id = 1;
    r := r || '{"detalhe_errado": "aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"detalhe_errado": "recusado"}'; end;
  raise exception 'ENSAIO %', r;
end $t$;
