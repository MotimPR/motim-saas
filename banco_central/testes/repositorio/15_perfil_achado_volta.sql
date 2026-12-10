-- Ensaio da migração repositorio_15 (perfil_nao_achado se desfaz quando o perfil é achado, MOT-374). Para repetir num
-- banco sem ela: rodar o SQL da migração e este arquivo na mesma chamada; o raise do fim desfaz tudo e devolve o
-- resultado de cada teste. Usa só registros de teste (chave com "teste-r15", nome "Teste R15 ..."), sem dado real.
-- Ensaiada em produção em 10/12/2026, duas vezes (a segunda depois da revisão independente, com os casos c6 a c9 e j6 a
-- j8): todas as chaves bateram, e as duas funções e os registros de teste ficaram como antes.
--
-- Resultado esperado:
--   carga (carga_cowork_1o_grau, pessoas que já existem com a chave do LinkedIn):
--     c1 perfil_nao_achado + turma "2001"               -> "candidato||"
--     c2 perfil_nao_achado + turma "outra universidade" -> "fora_da_fila|nao_e_direito_usp|outra_universidade"
--     c3 perfil_nao_achado + papel fora, turma "mestrado" -> "fora_da_fila|nao_e_direito_usp|nao_informado"
--     c4 controle: escritorio + turma "2001"             -> "fora_da_fila|escritorio|" (não muda)
--     c5 controle: nao_e_direito_usp/outra_universidade + turma "só pós" -> "fora_da_fila|nao_e_direito_usp|outra_universidade"
--     c6 perfil_nao_achado + turma "Ribeirão Preto"     -> "fora_da_fila|nao_e_direito_usp|direito_ribeirao_preto"
--     c7 perfil_nao_achado + turma "Outro curso (Economia)" -> "fora_da_fila|nao_e_direito_usp|outro_curso_usp"
--     c8 perfil_nao_achado + turma "só pós"             -> "fora_da_fila|nao_e_direito_usp|so_pos_usp"
--     c9 controle: status abordado com perfil_nao_achado + turma "2001" -> "abordado|perfil_nao_achado|cvm_perfil_nao_achado" (não volta)
--     carga_retorno: {"carregadas": 3, "fora_sem_graduacao": 6}
--   junção (juntar_pessoas):
--     j1 fica CVM com perfil_nao_achado, sai LinkedIn candidato            -> "candidato||", chave linkedin
--     j2 fica CVM com perfil_nao_achado, sai LinkedIn nao_e_direito_usp     -> "fora_da_fila|nao_e_direito_usp|outra_universidade"
--     j3 fica CVM com perfil_nao_achado, sai LinkedIn sem linha na lista    -> "candidato||", retorno com perfil_nao_achado_desfeito=1
--     j4 fica LinkedIn candidato, sai CVM com perfil_nao_achado             -> "candidato||"
--     j5 controle: fica CVM com perfil_nao_achado, sai sem LinkedIn          -> "fora_da_fila|perfil_nao_achado|cvm_perfil_nao_achado"
--     j6 fica LinkedIn sem linha na lista, sai CVM com perfil_nao_achado     -> "candidato||" (a linha passa pelo laço das FKs)
--     j7 fica CVM com perfil_nao_achado, sai LinkedIn abordado (abordado_em, hubspot_id) -> "abordado||", j7_abordado_em=true, j7_hubspot=teste-r15
--     j8 controle: fica CVM abordado com perfil_nao_achado, sai LinkedIn sem linha -> "abordado|perfil_nao_achado|cvm_perfil_nao_achado" (não volta)
--   conferencia: achadas_sem_voltar=0 (só conta fora_da_fila; c9 e j8 são abordado), par_incoerente=0 (com os registros de
--   teste incluídos);
--   as 26 reais continuam com perfil_nao_achado (perfil_nao_achado_reais=26).
do $t$
declare
  r jsonb := '{}'::jsonb;
  hdr jsonb := '["url_perfil","nome","turma","papel_sugerido"]'::jsonb;
  v_id bigint; v_fica bigint; v_sai bigint; v_ret jsonb;
  k text;
begin
  -- registros da carga
  foreach k in array array['c1','c2','c3','c4','c5','c6','c7','c8','c9'] loop
    insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-' || k, 'Teste R15 ' || k) returning id into v_id;
    insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe)
    values (v_id, 1, case k when 'c9' then 'abordado' else 'fora_da_fila' end,
            case k when 'c4' then 'escritorio' when 'c5' then 'nao_e_direito_usp' else 'perfil_nao_achado' end,
            case k when 'c4' then null when 'c5' then 'outra_universidade' else 'cvm_perfil_nao_achado' end);
  end loop;

  v_ret := banco_central.carga_cowork_1o_grau(jsonb_build_array(hdr,
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c1', 'Teste R15 c1', '2001', 'decisor'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c2', 'Teste R15 c2', 'outra universidade', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c3', 'Teste R15 c3', 'mestrado', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c4', 'Teste R15 c4', '2001', 'decisor'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c5', 'Teste R15 c5', 'só pós', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c6', 'Teste R15 c6', 'Ribeirão Preto', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c7', 'Teste R15 c7', 'Outro curso (Economia)', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c8', 'Teste R15 c8', 'só pós', 'fora'),
    jsonb_build_array('https://www.linkedin.com/in/teste-r15-c9', 'Teste R15 c9', '2001', 'decisor')));
  r := r || jsonb_build_object('carga_retorno', v_ret);

  foreach k in array array['c1','c2','c3','c4','c5','c6','c7','c8','c9'] loop
    r := r || jsonb_build_object(k, (select pl.status || '|' || coalesce(pl.motivo_saida, '') || '|' || coalesce(pl.motivo_detalhe, '')
                                       from banco_central.pessoa_lista pl join banco_central.pessoas p on p.id = pl.pessoa_id
                                      where p.chave = 'linkedin:teste-r15-' || k and pl.lista_id = 1));
  end loop;

  -- j1: fica CVM com perfil_nao_achado, sai LinkedIn candidato
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j1a', 'Teste R15 j1a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j1b', 'Teste R15 j1b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado'), (v_sai, 1, 'candidato', null, null);
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j1', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1),
                               'j1_chave_linkedin', (select chave like 'linkedin:%' from banco_central.pessoas where id = v_fica));

  -- j2: fica CVM com perfil_nao_achado, sai LinkedIn nao_e_direito_usp
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j2a', 'Teste R15 j2a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j2b', 'Teste R15 j2b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado'),
    (v_sai, 1, 'fora_da_fila', 'nao_e_direito_usp', 'outra_universidade');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j2', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1));

  -- j3: fica CVM com perfil_nao_achado, sai LinkedIn sem linha na lista
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j3a', 'Teste R15 j3a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j3b', 'Teste R15 j3b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j3', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1),
                               'j3_desfeito', v_ret -> 'perfil_nao_achado_desfeito');

  -- j4: fica LinkedIn candidato, sai CVM com perfil_nao_achado
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j4a', 'Teste R15 j4a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j4b', 'Teste R15 j4b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'candidato', null, null), (v_sai, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j4', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1));

  -- j5 (controle): fica CVM com perfil_nao_achado, sai sem LinkedIn e sem linha na lista
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j5a', 'Teste R15 j5a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('apollo:teste-r15-j5b', 'Teste R15 j5b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j5', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1));

  -- j6: fica LinkedIn sem linha na lista, sai CVM com perfil_nao_achado
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j6a', 'Teste R15 j6a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j6b', 'Teste R15 j6b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_sai, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j6', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1));

  -- j7: fica CVM com perfil_nao_achado, sai LinkedIn abordado com abordado_em e hubspot_id
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j7a', 'Teste R15 j7a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j7b', 'Teste R15 j7b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe, abordado_em, hubspot_id) values
    (v_fica, 1, 'fora_da_fila', 'perfil_nao_achado', 'cvm_perfil_nao_achado', null, null),
    (v_sai, 1, 'abordado', null, null, now(), 'teste-r15');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || (select jsonb_build_object('j7', status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, ''),
                                       'j7_abordado_em', abordado_em is not null, 'j7_hubspot', hubspot_id)
               from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1);

  -- j8 (controle): fica CVM abordado com perfil_nao_achado, sai LinkedIn sem linha na lista
  insert into banco_central.pessoas (chave, nome) values ('cvm:teste-r15-j8a', 'Teste R15 j8a') returning id into v_fica;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-r15-j8b', 'Teste R15 j8b') returning id into v_sai;
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo_saida, motivo_detalhe) values
    (v_fica, 1, 'abordado', 'perfil_nao_achado', 'cvm_perfil_nao_achado');
  v_ret := banco_central.juntar_pessoas(v_fica, v_sai, 'ensaio repositorio_15', 'ensaio');
  r := r || jsonb_build_object('j8', (select status || '|' || coalesce(motivo_saida, '') || '|' || coalesce(motivo_detalhe, '')
                                        from banco_central.pessoa_lista where pessoa_id = v_fica and lista_id = 1));

  -- conferência, com os registros de teste incluídos, e as 26 reais
  r := r || (select jsonb_build_object(
      'achadas_sem_voltar', count(*) filter (where pl.motivo_saida = 'perfil_nao_achado' and pl.status = 'fora_da_fila' and p.chave like 'linkedin:%'),
      'par_incoerente', count(*) filter (where pl.motivo_saida <> 'perfil_nao_achado' and pl.motivo_detalhe = 'cvm_perfil_nao_achado'),
      'perfil_nao_achado_reais', count(*) filter (where pl.motivo_saida = 'perfil_nao_achado' and p.chave not like '%teste-r15%'))
    from banco_central.pessoa_lista pl join banco_central.pessoas p on p.id = pl.pessoa_id where pl.lista_id = 1);

  raise exception 'ENSAIO %', r;
end $t$;
