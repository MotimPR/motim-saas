-- Ensaio da migração repositorio_14 (perfil_nao_achado). Para repetir num banco sem ela: rodar o SQL da migração e
-- este arquivo na mesma chamada; o raise do fim desfaz tudo e devolve o resultado de cada teste.
-- Resultado esperado: perfil_nao_achado=26, status_fora_da_fila=26, detalhe_cvm=26, elegiveis_entre_os_26=0,
-- nenhum_dos_26_na_aba=true, elegivel_revertido=sim,
-- colunas_por_linha=79-79, n_cab=79, cab_23=Graduação em Direito USP (confirmada / a confirmar / fora) (rotina),
-- security_invoker=2, apollo_sem_fonte_apollo=0, rotulos_a_confirmar sem nenhum "a confirmar (lista do Apollo)" para
-- quem veio só da CVM (em 10/12/2026, antes da migração, a leitura dava: lista do Apollo 22, CVM 6 que ficam na aba,
-- Sales Navigator 3, lista do Apollo + Sales Navigator 1), linhas_aba = linhas de antes menos 26 (439 em 10/12/2026,
-- então 413 se nada mais mudar; o número muda a cada carga, o que importa é nenhum_dos_26_na_aba=true),
-- reverter_volta_para_aba=true com rotulo_revertido="a confirmar (CVM)", motivo_errado=recusado, detalhe_errado=recusado.
-- Ensaiada em produção em 10/12/2026 (migração e este arquivo numa chamada só, desfeita pelo raise): todas as chaves
-- bateram com o esperado; linhas_aba 413. Depois da revisão entrou a trava do md5 da
-- v_fila_direito_usp_aba, e o ensaio foi repetido em 10/12/2026 com o mesmo resultado (a trava passou).
do $t$
declare
  r jsonb := '{}'::jsonb; v_lin jsonb; v_aba text; v_cab text[];
  v_ids bigint[] := array[7293,7296,7297,7299,7305,7307,7310,7313,7316,7322,7323,7335,7337,7340,7342,7344,7346,7347,
                          7349,7350,7354,7448,7452,7453,7467,7470];
  v_um bigint := 7293;
begin
  r := r || jsonb_build_object(
    'perfil_nao_achado', (select count(*) from banco_central.pessoa_lista where lista_id = 1 and motivo_saida = 'perfil_nao_achado'),
    'status_fora_da_fila', (select count(*) from banco_central.pessoa_lista where lista_id = 1 and pessoa_id = any (v_ids) and status = 'fora_da_fila'),
    'detalhe_cvm', (select count(*) from banco_central.pessoa_lista where lista_id = 1 and pessoa_id = any (v_ids) and motivo_detalhe = 'cvm_perfil_nao_achado'),
    'elegiveis_entre_os_26', (select count(*) from banco_central.v_fila_direito_usp where id = any (v_ids) and elegivel));

  select aba, cabecalhos into v_aba, v_cab from banco_central.abas_fila where visao = 'v_fila_direito_usp_aba' limit 1;
  v_lin := banco_central.fila_linhas(v_aba);
  r := r || jsonb_build_object(
    'linhas_aba', jsonb_array_length(v_lin),
    'colunas_por_linha', (select min(jsonb_array_length(x)) || '-' || max(jsonb_array_length(x)) from jsonb_array_elements(v_lin) x),
    'n_cab', array_length(v_cab, 1), 'cab_23', v_cab[23],
    'nenhum_dos_26_na_aba', not exists (select 1 from jsonb_array_elements(v_lin) x where (nullif(x ->> 77, ''))::bigint = any (v_ids)),
    'rotulos_a_confirmar', (select jsonb_object_agg(g, n) from (
        select x ->> 22 g, count(*) n from jsonb_array_elements(v_lin) x where x ->> 22 like 'a confirmar%' group by 1) y),
    'apollo_sem_fonte_apollo', (select count(*) from jsonb_array_elements(v_lin) x
        join banco_central.pessoas p on p.id = (nullif(x ->> 77, ''))::bigint
       where x ->> 22 like '%lista do Apollo%' and not ('apollo' = any (coalesce(p.fontes, '{}'::text[])))),
    'security_invoker', (select count(*) from pg_class
       where oid in ('banco_central.v_aba_usp_novembro'::regclass, 'banco_central.v_fila_direito_usp_aba'::regclass)
         and 'security_invoker=true' = any (coalesce(reloptions, '{}'::text[]))));

  -- Reverter uma pessoa (o update do comentário da migração): ela volta para a aba, com a origem CVM.
  update banco_central.pessoa_lista set status = 'candidato', motivo_saida = null, motivo_detalhe = null
   where pessoa_id = v_um and lista_id = 1 and motivo_saida = 'perfil_nao_achado';
  r := r || jsonb_build_object(
    'reverter_volta_para_aba', exists (select 1 from banco_central.v_fila_direito_usp_aba where pessoa_id = v_um),
    'rotulo_revertido', (select linha ->> 22 from banco_central.v_fila_direito_usp_aba where pessoa_id = v_um),
    'elegivel_revertido', (select linha ->> 19 from banco_central.v_fila_direito_usp_aba where pessoa_id = v_um));

  begin
    update banco_central.pessoa_lista set motivo_saida = 'perfil_nao_encontrado' where pessoa_id = v_um and lista_id = 1;
    r := r || '{"motivo_errado": "aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"motivo_errado": "recusado"}'; end;
  begin
    update banco_central.pessoa_lista set motivo_detalhe = 'qualquer' where pessoa_id = v_um and lista_id = 1;
    r := r || '{"detalhe_errado": "aceitou (ERRO)"}';
  exception when check_violation then r := r || '{"detalhe_errado": "recusado"}'; end;

  raise exception 'ENSAIO %', r;
end $t$;
