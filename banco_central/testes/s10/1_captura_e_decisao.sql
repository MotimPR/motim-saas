-- Teste da camada de captura do S10: carga, casamento, cargas, auditoria,
-- exclusão como marcação, decisão de ICP e papel restrito. Dados inventados.
-- Para no primeiro erro. Ordem para rodar: ver o LEIA-ME desta pasta.
\set ON_ERROR_STOP on
insert into banco_central.empresas (chave, nome, dominio, linkedin_url, icp) values
 ('d:rivio.example','Rivio','rivio.example','https://www.linkedin.com/company/rivio-ficticia','sim'),
 ('n:nomad','Nomad',null,null,'sem_dado'), ('n:nomadicminds','Nomadic Minds',null,null,'sem_dado'),
 ('n:clara1','Clara',null,null,'sem_dado'), ('n:clara2','Clara',null,null,'sem_dado');
\echo == carga 1
select banco_central.s10_carga('{"lote":"teste-1","operacoes":[
 {"chave":"investimento|rivio|2026-11","familia":"investimento","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","tipo_dito":"extensão de Série A","data_primeira_materia":"2026-11-06","valor":180000000,"moeda":"BRL","valor_brl":180000000,"investidores":["Fundo Fictício"],"investidor_lider":null,"extensao":true,"regra_versao":"s10-v1",
  "partes":[{"papel":"captou","nome":"Rivio","dominio":"Rivio.example"}]},
 {"chave":"investimento|nomad|2026-11","familia":"investimento","subtipo":"serie_c_mais","classificacao_origem":"dito","inferido_por":null,"confianca":"alta","data_primeira_materia":"2026-11-16","valor":null,"moeda":null,"valor_brl":null,"investidores":[],"extensao":false,"regra_versao":"s10-v1",
  "partes":[{"papel":"captou","nome":"Nomad"}]},
 {"chave":"investimento|clara|2026-11","familia":"investimento","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-11-10","regra_versao":"s10-v1",
  "partes":[{"papel":"captou","nome":"Clara"}]},
 {"chave":"ma|lumen|2026-10","familia":"ma","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-01","valor":71000000,"moeda":"USD","valor_brl":390500000,"regra_versao":"s10-v1",
  "partes":[{"papel":"comprada","nome":"Lumen"},{"papel":"compradora","nome":"Orbe"}]}],
 "materias":[
 {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/a?utm=1","url_chave":"exemplo.test/a","veiculo":"Gazeta Fictícia","titulo":"Rivio capta extensão","trecho":"A Rivio captou R$ 180 milhões","publicado_em":"2026-11-06","publicado_em_origem":"rss","consulta":null,"leitura":"operacao","leitura_motivo":null,"operacao_chave":"investimento|rivio|2026-11"},
 {"fonte":"portal_diario_ficticio","descoberta":"google_news","consulta":"rodada série A","url":"https://exemplo.test/b","url_chave":"exemplo.test/b","titulo":"Startup negocia rodada","publicado_em":null,"leitura":"boato","leitura_motivo":"verbo de negociação","operacao_chave":null}]}'::jsonb);
\echo == carga 2: mesma operação, matéria mais antiga e valor divergente; repete uma matéria
select banco_central.s10_carga('{"lote":"teste-2","operacoes":[
 {"chave":"investimento|rivio|2026-11","familia":"investimento","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-04","valor":80000000,"moeda":"BRL","valor_brl":80000000,"regra_versao":"s10-v1",
  "partes":[{"papel":"captou","nome":"Rivio","dominio":"rivio.example"}]}],
 "materias":[
 {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/c","url_chave":"exemplo.test/c","titulo":"Rivio levanta R$ 80 milhões","publicado_em":"2026-11-04","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|rivio|2026-11"},
 {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/a","url_chave":"exemplo.test/a","titulo":"Rivio capta extensão","publicado_em":"2026-11-06","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|rivio|2026-11"}]}'::jsonb);
\echo == operações
select chave, subtipo, confianca, data_primeira_materia, valor_brl, valor_divergente as diverge, revisao, carga_id, criado_por, atualizado_por, materias from banco_central.v_s10_operacoes order by chave;
\echo == partes
select o.chave, p.papel, p.nome, p.casamento, p.empresa_id is not null as casada, p.empresa_candidata_id is not null as candidata from banco_central.s10_operacao_partes p join banco_central.s10_operacoes o on o.id=p.operacao_id order by 1,2;
\echo == matérias
select url_chave, fonte, descoberta, publicado_em, publicado_em_origem, leitura, operacao_id is not null as ligada, carga_id from banco_central.s10_materias order by 1;
\echo == cargas
select id, tipo, situacao, observacao, criado_por, terminada_em is not null as fechada, resumo->>'operacoes_novas' as op_novas, resumo->>'materias_novas' as mat_novas from banco_central.cargas order by id;
\echo == auditoria
select tabela, operacao, count(*), min(feito_por) as feito_por, min(origem) as origem, count(distinct carga_id) as cargas from banco_central.auditoria group by 1,2 order by 1,2;
\echo == exclusão vira marcação
set app.usuario = 'teste'; set app.motivo_exclusao = 'matéria errada';
delete from banco_central.s10_materias where url_chave = 'exemplo.test/b';
select url_chave, excluido_em is not null as marcada, excluido_por, motivo_exclusao from banco_central.s10_materias where url_chave = 'exemplo.test/b';
reset app.usuario; reset app.motivo_exclusao;
\echo == restrições recusam dado ruim
do $$ begin
  begin insert into banco_central.s10_materias (fonte,url,url_chave,titulo) values ('noticia','u','k1','t'); raise exception 'falhou: devia recusar fonte'; exception when check_violation then raise notice 'ok: fonte fora do vocabulário recusada'; end;
  begin insert into banco_central.s10_materias (fonte,url,url_chave,titulo,publicado_em) values ('cvm','u','k2','t','2026-11-01'); raise exception 'falhou: devia recusar data sem origem'; exception when check_violation then raise notice 'ok: data sem origem recusada'; end;
  begin perform banco_central.s10_carga('{"operacoes":[]}'::jsonb); raise exception 'falhou: devia exigir lote'; exception when raise_exception then if sqlerrm like 's10_carga%' then raise notice 'ok: carga sem lote recusada'; else raise; end if; end;
end $$;
\echo == decisão de ICP
do $$
declare v_rivio bigint; v_lumen bigint; v_clara bigint; v_icp text;
begin
  select p.id into v_rivio from banco_central.s10_operacao_partes p where p.nome = 'Rivio';
  select p.id into v_lumen from banco_central.s10_operacao_partes p where p.nome = 'Lumen';
  select p.id into v_clara from banco_central.s10_operacao_partes p where p.nome = 'Clara';
  -- Parte casada com o banco: a decisão também vai para empresas.
  perform banco_central.s10_decide_icp(v_rivio, 'ICP', 'felipe', 'porte conferido');
  select e.icp into v_icp from banco_central.empresas e join banco_central.s10_operacao_partes p on p.empresa_id = e.id where p.id = v_rivio;
  if v_icp <> 'sim' then raise exception 'falhou: ICP devia gravar sim em empresas, gravou %', v_icp; end if;
  raise notice 'ok: ICP de parte casada grava em empresas';
  -- Parte sem empresa no banco: a decisão fica só na parte.
  perform banco_central.s10_decide_icp(v_lumen, 'não é ICP', 'felipe', 'fora do Brasil');
  perform banco_central.s10_decide_icp(v_clara, 'acompanhar', 'felipe', null);
  if (select count(*) from banco_central.v_s10_qualificacao where decisao is not null) <> 3 then raise exception 'falhou: deviam ser 3 decisões'; end if;
  raise notice 'ok: decisão de parte sem empresa fica na parte';
  begin perform banco_central.s10_decide_icp(v_lumen, 'exceção', 'felipe'); raise exception 'falhou: devia recusar a decisão';
  exception when raise_exception then if sqlerrm like 's10_decide_icp: decisão inválida%' then raise notice 'ok: decisão fora do vocabulário recusada'; else raise; end if; end;
  begin perform banco_central.s10_decide_icp(-1, 'ICP', 'felipe'); raise exception 'falhou: devia acusar parte inexistente';
  exception when raise_exception then if sqlerrm like 's10_decide_icp: parte%' then raise notice 'ok: parte inexistente acusada'; else raise; end if; end;
end $$;
select empresa, proposta, decisao, observacao, icp_decisao_por, situacao_hubspot is null as sem_hubspot from banco_central.v_s10_qualificacao order by empresa;
\echo == apagar: direto vira marcação, em cascata apaga, e empresa apagada só solta a ligação
do $$
declare v_op bigint; v_parte bigint; v_empresa bigint; n int;
begin
  -- Empresa apagada: a parte fica, sem a ligação, com o nome e a decisão.
  select p.id, p.empresa_id into v_parte, v_empresa from banco_central.s10_operacao_partes p where p.nome = 'Rivio';
  if v_empresa is null then raise exception 'falhou: a Rivio devia estar casada'; end if;
  delete from banco_central.empresas where id = v_empresa;
  select count(*) into n from banco_central.s10_operacao_partes where id = v_parte and empresa_id is null and excluido_em is null and icp_decisao = 'ICP';
  if n <> 1 then raise exception 'falhou: a parte devia continuar, sem a empresa'; end if;
  raise notice 'ok: empresa apagada solta a ligação e a parte continua';
  -- Apagamento direto da operação: vira marcação, e as partes ficam.
  select id into v_op from banco_central.s10_operacoes where chave = 'ma|lumen|2026-10';
  delete from banco_central.s10_operacoes where id = v_op;
  select count(*) into n from banco_central.s10_operacoes where id = v_op and excluido_em is not null;
  if n <> 1 then raise exception 'falhou: a operação devia ficar marcada'; end if;
  select count(*) into n from banco_central.s10_operacao_partes where operacao_id = v_op and excluido_em is null;
  if n <> 2 then raise exception 'falhou: as duas partes deviam continuar, eram %', n; end if;
  raise notice 'ok: apagar a operação direto vira marcação e as partes ficam';
  -- Apagamento de vez da operação: as partes vão junto, em cascata, e a matéria perde a ligação.
  select id into v_op from banco_central.s10_operacoes where chave = 'investimento|rivio|2026-11';
  perform set_config('app.apagar_de_vez', 'on', true);
  delete from banco_central.s10_operacoes where id = v_op;
  perform set_config('app.apagar_de_vez', '', true);
  select count(*) into n from banco_central.s10_operacoes where id = v_op;
  if n <> 0 then raise exception 'falhou: a operação devia ter sido apagada de vez'; end if;
  select count(*) into n from banco_central.s10_operacao_partes where id = v_parte;
  if n <> 0 then raise exception 'falhou: a parte devia ter ido junto, em cascata'; end if;
  select count(*) into n from banco_central.s10_materias where url_chave in ('exemplo.test/a', 'exemplo.test/c') and operacao_id is null;
  if n <> 2 then raise exception 'falhou: as duas matérias deviam continuar, sem a operação'; end if;
  raise notice 'ok: apagar a operação de vez leva as partes e solta as matérias';
end $$;
\echo == papel restrito
set role s10_captura;
select (banco_central.s10_carga('{"lote":"teste-3","operacoes":[{"chave":"divida|norte|2026-11","familia":"divida","subtipo":"divida","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-12","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Norte","cnpj":"00.000.000/0001-00"}]}],"materias":[]}'::jsonb))->>'operacoes_novas' as carga_pelo_papel;
do $$ begin
  begin perform count(*) from banco_central.pessoas; raise exception 'falhou: devia negar pessoas'; exception when insufficient_privilege then raise notice 'ok: papel não lê pessoas'; end;
  begin perform count(*) from banco_central.s10_operacoes; raise exception 'falhou: devia negar s10_operacoes'; exception when insufficient_privilege then raise notice 'ok: papel não lê s10_operacoes'; end;
  begin perform count(*) from banco_central.v_s10_qualificacao; raise exception 'falhou: devia negar a visão'; exception when insufficient_privilege then raise notice 'ok: papel não lê a visão'; end;
  begin perform count(*) from banco_central.cargas; raise exception 'falhou: devia negar cargas'; exception when insufficient_privilege then raise notice 'ok: papel não lê cargas'; end;
  begin perform count(*) from banco_central.auditoria; raise exception 'falhou: devia negar auditoria'; exception when insufficient_privilege then raise notice 'ok: papel não lê auditoria'; end;
  begin perform banco_central.s10_decide_icp(1, 'ICP', 'x'); raise exception 'falhou: devia negar a decisão'; exception when insufficient_privilege then raise notice 'ok: papel não decide ICP'; end;
end $$;
reset role;
select criado_por, count(*) from banco_central.s10_operacoes group by 1;
select feito_por, count(*) from banco_central.auditoria where carga_id = 3 group by 1;
