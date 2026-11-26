-- Teste da migração s10_sinal (rascunho): a parte confirmada vira sinal.
-- Roda depois do 1_captura_e_decisao.sql, no mesmo banco, com dados próprios e
-- inventados. Datas relativas a hoje, por causa da janela. Roda numa transação
-- desfeita no fim, para deixar o banco como o roteiro 1 deixou.
\set ON_ERROR_STOP on
begin;

insert into banco_central.empresas (chave, nome, dominio, linkedin_url, icp) values
 ('d:sinalalfa.example','Sinal Alfa','sinalalfa.example',null,'sem_dado'),
 ('d:sinalbeta.example','Sinal Beta','sinalbeta.example',null,'sem_dado'),
 ('d:sinalgama.example','Sinal Gama','sinalgama.example',null,'sem_dado'),
 ('d:sinaleps.example','Sinal Eps','sinaleps.example',null,'sem_dado'),
 ('d:sinalzeta.example','Sinal Zeta','sinalzeta.example',null,'sem_dado'),
 ('d:sinaleta.example','Sinal Eta','sinaleta.example',null,'sem_dado');

\echo == carga das operações do teste do sinal
do $$
declare v jsonb; d5 text := to_char(current_date - 5, 'YYYY-MM-DD'); d90 text := to_char(current_date - 90, 'YYYY-MM-DD');
        m5 text := to_char(current_date - 5, 'YYYY-MM'); m90 text := to_char(current_date - 90, 'YYYY-MM');
begin
  v := banco_central.s10_carga(replace(replace(replace(replace('{"lote":"sinal-1","operacoes":[
   {"chave":"investimento|sinalalfa|M5","familia":"investimento","empresa_chave":"sinalalfa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","tipo_dito":"Série A","data_primeira_materia":"D5","valor":40000000,"moeda":"BRL","valor_brl":40000000,"investidores":["Fundo Fictício"],"regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Alfa","dominio":"sinalalfa.example"}]},
   {"chave":"investimento|sinalbeta|M5","familia":"investimento","empresa_chave":"sinalbeta","subtipo":"semente","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"D5","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Beta","dominio":"sinalbeta.example"}]},
   {"chave":"divida|sinalgama|M5","familia":"divida","empresa_chave":"sinalgama","subtipo":"divida","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"D5","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Gama","dominio":"sinalgama.example"}]},
   {"chave":"investimento|sinaldelta|M5","familia":"investimento","empresa_chave":"sinaldelta","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"D5","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Delta"}]},
   {"chave":"investimento|sinaleps|M90","familia":"investimento","empresa_chave":"sinaleps","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"D90","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Eps","dominio":"sinaleps.example"}]},
   {"chave":"investimento|sinalzeta|M5","familia":"investimento","empresa_chave":"sinalzeta","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"D5","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Zeta","dominio":"sinalzeta.example"}]},
   {"chave":"investimento|sinaleta|M5","familia":"investimento","empresa_chave":"sinaleta","subtipo":"corporate","classificacao_origem":"inferido","inferido_por":"contraparte","confianca":"baixa","data_primeira_materia":"D5","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Sinal Eta","dominio":"sinaleta.example"}]}],
   "materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/alfa1","url_chave":"exemplo.test/sinal/alfa1","titulo":"Sinal Alfa capta série A","trecho":"A Sinal Alfa captou R$ 40 milhões em série A","publicado_em":"D5","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinalalfa|M5"},
    {"fonte":"portal_outro_ficticio","descoberta":"brave","url":"https://exemplo.test/sinal/alfa2","url_chave":"exemplo.test/sinal/alfa2","titulo":"Sinal Alfa recebe aporte","trecho":"","publicado_em":"D5","publicado_em_origem":"metadado_pagina","leitura":"operacao","operacao_chave":"investimento|sinalalfa|M5"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/beta","url_chave":"exemplo.test/sinal/beta","titulo":"Sinal Beta capta rodada semente","publicado_em":"D5","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinalbeta|M5"},
    {"fonte":"cvm","descoberta":"cvm","url":"https://exemplo.test/sinal/gama","url_chave":"exemplo.test/sinal/gama","titulo":"Emissão de debêntures","trecho":"Sinal Gama emite debêntures","publicado_em":"D5","publicado_em_origem":"registro_oficial","leitura":"operacao","operacao_chave":"divida|sinalgama|M5"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/delta","url_chave":"exemplo.test/sinal/delta","titulo":"Sinal Delta capta série B","publicado_em":"D5","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinaldelta|M5"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/eps","url_chave":"exemplo.test/sinal/eps","titulo":"Sinal Eps capta série A","publicado_em":"D90","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinaleps|M90"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/zeta","url_chave":"exemplo.test/sinal/zeta","titulo":"Sinal Zeta capta série B","publicado_em":"D5","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinalzeta|M5"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/sinal/eta","url_chave":"exemplo.test/sinal/eta","titulo":"Grande grupo compra 42% da Sinal Eta","publicado_em":"D5","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sinaleta|M5"}]}',
   'D90', d90), 'D5', d5), 'M90', m90), 'M5', m5)::jsonb);
  if (v->>'operacoes_novas') <> '7' then raise exception 'falhou: carga do teste do sinal: %', v; end if;
  raise notice 'ok: carga do teste do sinal grava as 7 operações';
end $$;

-- Atalhos do teste: a parte pelo nome.
create temp view pt as
select p.id, p.nome, p.operacao_id, p.empresa_id, p.sinal_id, p.icp_decisao
  from banco_central.s10_operacao_partes p where p.nome like 'Sinal %';

\echo == tipos de rodada
do $$
declare n int;
begin
  select count(*) into n from banco_central.s10_tipos_rodada;
  if n <> 13 then raise exception 'falhou: s10_tipos_rodada devia ter 13 tipos, tem %', n; end if;
  if (select (pontos, acao, janela_dias) from banco_central.s10_tipos_rodada where subtipo = 'serie_a') is distinct from (20::smallint, 'abordar'::text, 30::smallint)
     or (select acao from banco_central.s10_tipos_rodada where subtipo = 'abertura_capital') <> 'abordar'
     or (select janela_dias from banco_central.s10_tipos_rodada where subtipo = 'ma_aquisicao') <> 60 then
    raise exception 'falhou: valores de s10_tipos_rodada';
  end if;
  raise notice 'ok: 13 tipos, série A com 20 pontos, abertura de capital em abordar e M&A com janela de 60 dias';
end $$;

\echo == a parte confirmada como ICP vira sinal
do $$
declare v_parte bigint; v_id bigint; v_id2 bigint; s record; n int;
begin
  select id into v_parte from pt where nome = 'Sinal Alfa';
  begin
    perform banco_central.s10_registra_sinal(v_parte, 'growth teste');
    raise exception 'falhou: registrou sem decisão de ICP';
  exception when raise_exception then
    if sqlerrm not like '%não tem decisão ICP nem acompanhar%' then raise; end if;
  end;
  perform banco_central.s10_decide_icp(v_parte, 'ICP', 'growth teste');
  v_id := banco_central.s10_registra_sinal(v_parte, 'growth teste');
  select * into s from banco_central.sinais where id = v_id;
  if (s.codigo_sinal, s.tipo, s.subtipo, s.situacao, s.pontos, s.classificacao_origem, s.confianca)
     is distinct from ('S10'::text, 'rodada_ou_ma'::text, 'serie_a'::text, 'novo'::text, 20::smallint, 'dito'::text, 'alta'::text) then
    raise exception 'falhou: campos do sinal: %', row_to_json(s);
  end if;
  if s.data <> current_date - 5 or s.valido_ate <> current_date + 25 then raise exception 'falhou: data ou validade do sinal'; end if;
  if s.evidencia_trecho <> 'A Sinal Alfa captou R$ 40 milhões em série A' or s.fonte <> 'portal_gazeta_ficticia' then
    raise exception 'falhou: evidência principal do sinal: % / %', s.fonte, s.evidencia_trecho;
  end if;
  if s.chave_dedup <> 'S10|' || s.empresa_id || '|investimento|' || to_char(current_date - 5, 'YYYY-MM') then
    raise exception 'falhou: chave do sinal: %', s.chave_dedup;
  end if;
  if (s.detalhes->>'valor')::numeric <> 40000000 or s.detalhes->'investidores'->>0 <> 'Fundo Fictício' or s.detalhes->>'papel_na_operacao' <> 'captou' then
    raise exception 'falhou: detalhes do sinal: %', s.detalhes;
  end if;
  select count(*) into n from banco_central.sinal_evidencias where sinal_id = v_id;
  if n <> 2 then raise exception 'falhou: o sinal devia ter 2 evidências, tem %', n; end if;
  -- matéria sem trecho entra com o título como trecho
  if not exists (select 1 from banco_central.sinal_evidencias where sinal_id = v_id and trecho = 'Sinal Alfa recebe aporte') then
    raise exception 'falhou: a matéria sem trecho devia entrar com o título';
  end if;
  if (select sinal_id from pt where id = v_parte) <> v_id then raise exception 'falhou: a parte não guardou o sinal'; end if;
  v_id2 := banco_central.s10_registra_sinal(v_parte, 'growth teste');
  select count(*) into n from banco_central.sinais where codigo_sinal = 'S10' and empresa_id = s.empresa_id;
  if v_id2 <> v_id or n <> 1 then raise exception 'falhou: registrar de novo duplicou o sinal'; end if;
  raise notice 'ok: ICP vira sinal novo com 20 pontos, validade, evidências e chave; registrar de novo não duplica';
end $$;

\echo == acompanhar, dívida e corporate sem parceria
do $$
declare s record; v_id bigint;
begin
  perform banco_central.s10_decide_icp((select id from pt where nome = 'Sinal Beta'), 'acompanhar', 'growth teste');
  v_id := banco_central.s10_registra_sinal((select id from pt where nome = 'Sinal Beta'), 'growth teste');
  select * into s from banco_central.sinais where id = v_id;
  if (s.situacao, s.pontos) is distinct from ('acompanhar'::text, 5::smallint) then raise exception 'falhou: acompanhar: % %', s.situacao, s.pontos; end if;
  perform banco_central.s10_decide_icp((select id from pt where nome = 'Sinal Gama'), 'ICP', 'growth teste');
  v_id := banco_central.s10_registra_sinal((select id from pt where nome = 'Sinal Gama'), 'growth teste');
  select * into s from banco_central.sinais where id = v_id;
  if (s.situacao, s.pontos, s.fonte) is distinct from ('registrado'::text, 5::smallint, 'cvm'::text) then raise exception 'falhou: dívida: % % %', s.situacao, s.pontos, s.fonte; end if;
  perform banco_central.s10_decide_icp((select id from pt where nome = 'Sinal Eta'), 'ICP', 'growth teste');
  -- a carga já pede revisão para esta operação; o growth fecha com o tipo que está
  if (select revisao from banco_central.s10_operacoes where id = (select operacao_id from pt where nome = 'Sinal Eta')) = 'pendente' then
    perform banco_central.s10_fecha_revisao((select operacao_id from pt where nome = 'Sinal Eta'), 'growth teste');
  end if;
  v_id := banco_central.s10_registra_sinal((select id from pt where nome = 'Sinal Eta'), 'growth teste');
  select * into s from banco_central.sinais where id = v_id;
  if (s.situacao, s.pontos, s.classificacao_origem, s.confianca) is distinct from ('acompanhar'::text, 10::smallint, 'inferido'::text, 'baixa'::text) then
    raise exception 'falhou: corporate sem parceria: % % % %', s.situacao, s.pontos, s.classificacao_origem, s.confianca;
  end if;
  raise notice 'ok: acompanhar vale 5 pontos, dívida fica registrada, corporate sem parceria fica em acompanhar';
end $$;

\echo == recusas: sem empresa, fora da janela, revisão aberta, sem autor
do $$
declare v_parte bigint;
begin
  select id into v_parte from pt where nome = 'Sinal Delta';
  perform banco_central.s10_decide_icp(v_parte, 'ICP', 'growth teste');
  begin
    perform banco_central.s10_registra_sinal(v_parte, 'growth teste');
    raise exception 'falhou: registrou parte sem empresa confirmada';
  exception when raise_exception then
    if sqlerrm not like '%não tem empresa confirmada%' then raise; end if;
  end;
  select id into v_parte from pt where nome = 'Sinal Eps';
  perform banco_central.s10_decide_icp(v_parte, 'ICP', 'growth teste');
  begin
    perform banco_central.s10_registra_sinal(v_parte, 'growth teste');
    raise exception 'falhou: registrou operação fora da janela';
  exception when raise_exception then
    if sqlerrm not like '%saiu da janela%' then raise; end if;
  end;
  select id into v_parte from pt where nome = 'Sinal Zeta';
  update banco_central.s10_operacoes set revisao = 'pendente' where id = (select operacao_id from pt where id = v_parte);
  perform banco_central.s10_decide_icp(v_parte, 'ICP', 'growth teste');
  begin
    perform banco_central.s10_registra_sinal(v_parte, 'growth teste');
    raise exception 'falhou: registrou operação com revisão aberta';
  exception when raise_exception then
    if sqlerrm not like '%revisão aberta%' then raise; end if;
  end;
  perform banco_central.s10_fecha_revisao((select operacao_id from pt where id = v_parte), 'growth teste');
  if banco_central.s10_registra_sinal(v_parte, 'growth teste') is null then raise exception 'falhou: com a revisão fechada devia registrar'; end if;
  begin
    perform banco_central.s10_registra_sinal(v_parte, '');
    raise exception 'falhou: registrou sem autor';
  exception when raise_exception then
    if sqlerrm not like '%falta quem registrou%' then raise; end if;
  end;
  raise notice 'ok: recusa parte sem empresa, operação fora da janela, revisão aberta e sem autor; com a revisão fechada registra';
end $$;

\echo == correção de tipo: semente era série A
do $$
declare v_parte bigint; v_antigo bigint; v_novo bigint; s record; o record;
begin
  select id, sinal_id into v_parte, v_antigo from pt where nome = 'Sinal Beta';
  perform banco_central.s10_corrige_tipo(v_parte, 'serie_a', 'growth teste');
  select * into s from banco_central.sinais where id = v_antigo;
  if s.situacao <> 'descartado' or s.excluido_em is null or s.motivo_descarte not like 'tipo corrigido%' then
    raise exception 'falhou: o sinal antigo devia ficar descartado e excluído: % %', s.situacao, s.excluido_em;
  end if;
  select * into o from banco_central.s10_operacoes where id = (select operacao_id from pt where id = v_parte);
  if (o.subtipo, o.revisao) is distinct from ('serie_a'::text, 'feita'::text) then raise exception 'falhou: a operação devia ficar serie_a com revisão feita'; end if;
  if (select (icp_decisao, sinal_id) from pt where id = v_parte) is distinct from (null::text, null::bigint) then
    raise exception 'falhou: a parte devia voltar sem decisão e sem sinal';
  end if;
  perform banco_central.s10_decide_icp(v_parte, 'ICP', 'growth teste');
  v_novo := banco_central.s10_registra_sinal(v_parte, 'growth teste');
  select * into s from banco_central.sinais where id = v_novo;
  if v_novo = v_antigo or (s.situacao, s.pontos, s.subtipo) is distinct from ('novo'::text, 20::smallint, 'serie_a'::text) then
    raise exception 'falhou: o sinal novo depois da correção: % % %', s.situacao, s.pontos, s.subtipo;
  end if;
  raise notice 'ok: corrigir o tipo descarta e exclui o sinal antigo, fecha a revisão e o sinal novo nasce com o tipo certo';
end $$;

\echo == correção de tipo recusa sinal enviado e tipo inválido
do $$
declare v_parte bigint; v_sinal bigint;
begin
  select id, sinal_id into v_parte, v_sinal from pt where nome = 'Sinal Gama';
  alter table banco_central.sinais disable trigger a_trava_aprovacao;
  update banco_central.sinais set situacao = 'enviado' where id = v_sinal;
  alter table banco_central.sinais enable trigger a_trava_aprovacao;
  begin
    perform banco_central.s10_corrige_tipo(v_parte, 'serie_a', 'growth teste');
    raise exception 'falhou: corrigiu o tipo de sinal enviado';
  exception when raise_exception then
    if sqlerrm not like '%já foi enviado%' then raise; end if;
  end;
  begin
    perform banco_central.s10_corrige_tipo(v_parte, 'serie_z', 'growth teste');
    raise exception 'falhou: aceitou tipo inválido';
  exception when raise_exception then
    if sqlerrm not like '%tipo inválido%' then raise; end if;
  end;
  raise notice 'ok: corrigir o tipo recusa sinal enviado e tipo inválido';
end $$;

\echo == rastro: a correção fica na auditoria e o papel do coletor não registra sinal
do $$
begin
  if not exists (select 1 from banco_central.auditoria where tabela = 's10_operacao_partes' and feito_por = 'growth teste') then
    raise exception 'falhou: a decisão devia ficar na auditoria com quem decidiu';
  end if;
  if has_function_privilege('s10_captura', 'banco_central.s10_registra_sinal(bigint, text)', 'execute')
     or has_function_privilege('s10_captura', 'banco_central.s10_corrige_tipo(bigint, text, text)', 'execute') then
    raise exception 'falhou: o papel do coletor executa as funções do sinal';
  end if;
  raise notice 'ok: a decisão fica na auditoria e o papel do coletor não executa as funções do sinal';
end $$;

rollback;
