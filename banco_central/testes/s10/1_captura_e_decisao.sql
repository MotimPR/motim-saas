-- Teste da camada de captura do S10. Dados inventados, sem pessoa real.
-- Para no primeiro erro e escreve um aviso por bloco que passou.
-- Ordem para rodar: ver o LEIA-ME desta pasta.
\set ON_ERROR_STOP on

insert into banco_central.empresas (chave, nome, dominio, linkedin_url, icp) values
 ('d:rivio.example','Rivio','rivio.example','https://www.linkedin.com/company/rivio-ficticia','sem_dado'),
 ('n:trilha','Trilha',null,null,'sem_dado'), ('n:trilhasdosul','Trilhas do Sul',null,null,'sem_dado'),
 ('n:clara1','Clara',null,null,'sem_dado'), ('n:clara2','Clara',null,null,'sem_dado'),
 -- nome que não vira chave (alfabeto não latino): a chave de nome dá vazio
 ('n:semchave1','Мегаком',null,null,'sem_dado');

\echo == chave de nome: os mesmos pares do teste do Python
-- pares:nome_chave:inicio
do $$
declare r record;
begin
  for r in select * from (values
    ('Hýbrid', 'hybrid'),
    ('1ª Capital', '1acapital'),
    ('ﬁnance', 'finance'),
    ('São João & Cia.', 'saojoaocia'),
    ('NG.CASH', 'ngcash'),
    ('Azevedo & Travassos S.A.', 'azevedotravassossa'),
    ('Café Ação Ñandú', 'cafeacaonandu'),
    ('ÀÉÎÕÜ Ç', 'aeiouc'),
    ('Acme   Pay', 'acmepay'),
    ('İstanbul Tech', 'istanbultech'),
    ('Ørsted Brasil', 'rstedbrasil'),
    ('D''Or Saúde', 'dorsaude'),
    ('', '')
  ) as t(nome, chave) loop
    if banco_central.s10_nome_chave(r.nome) is distinct from r.chave then
      raise exception 'falhou: chave de "%" deu "%", esperava "%"', r.nome, banco_central.s10_nome_chave(r.nome), r.chave;
    end if;
  end loop;
  raise notice 'ok: a chave de nome do SQL bate com os pares';
end $$;
-- pares:nome_chave:fim

\echo == carga 1 e carga 2
do $$
declare v jsonb; o record; n int;
begin
  v := banco_central.s10_carga('{"lote":"teste-1","criado_por":"outra pessoa","operacoes":[
   {"chave":"investimento|rivio|2026-11","familia":"investimento","empresa_chave":"rivio","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","tipo_dito":"extensão de Série A","data_primeira_materia":"2026-11-06","valor":180000000,"moeda":"BRL","valor_brl":180000000,"investidores":["Fundo Fictício"],"investidor_lider":null,"extensao":true,"regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Rivio","dominio":"Rivio.example"}]},
   {"chave":"investimento|trilha|2026-11","familia":"investimento","empresa_chave":"trilha","subtipo":"serie_c_mais","classificacao_origem":"dito","inferido_por":null,"confianca":"alta","data_primeira_materia":"2026-11-16","valor":null,"moeda":null,"valor_brl":null,"investidores":[],"extensao":false,"regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Trilha"}]},
   {"chave":"investimento|clara|2026-11","familia":"investimento","empresa_chave":"clara","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-11-10","regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Clara"}]},
   {"chave":"ma|lumen|2026-10","familia":"ma","empresa_chave":"lumen","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-01","valor":71000000,"moeda":"USD","valor_brl":390500000,"regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Lumen"},{"papel":"compradora","nome":"Orbe"}]}],
   "materias":[
   {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/a?utm=1","url_chave":"exemplo.test/a","veiculo":"Gazeta Fictícia","titulo":"Rivio capta extensão","trecho":"A Rivio captou R$ 180 milhões","publicado_em":"2026-11-06","publicado_em_origem":"rss","consulta":null,"leitura":"operacao","leitura_motivo":null,"operacao_chave":"investimento|rivio|2026-11"},
   {"fonte":"portal_diario_ficticio","descoberta":"google_news","consulta":"rodada série A","url":"https://exemplo.test/b","url_chave":"exemplo.test/b","titulo":"Startup negocia rodada","publicado_em":null,"leitura":"boato","leitura_motivo":"verbo de negociação","operacao_chave":null},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-1/2","url_chave":"exemplo.test/auto/teste-1/2","titulo":"Matéria de teste","publicado_em":"2026-11-16","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|trilha|2026-11"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-1/3","url_chave":"exemplo.test/auto/teste-1/3","titulo":"Matéria de teste","publicado_em":"2026-11-10","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|clara|2026-11"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-1/4","url_chave":"exemplo.test/auto/teste-1/4","titulo":"Matéria de teste","publicado_em":"2026-10-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|lumen|2026-10"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'partes', v->>'materias_novas') is distinct from ('4', '5', '5') then
    raise exception 'falhou: resumo da carga 1: %', v;
  end if;
  -- Quem gravou é sempre o coletor, mesmo com outro nome no lote.
  select count(*) into n from banco_central.s10_operacoes where criado_por <> 'coletor_s10';
  if n <> 0 then raise exception 'falhou: o autor veio do lote'; end if;
  raise notice 'ok: carga 1 grava 4 operações, 5 partes e 5 matérias, com o autor fixo';

  -- A mesma operação de novo, com matéria mais antiga e valor divergente; repete uma matéria.
  v := banco_central.s10_carga('{"lote":"teste-2","operacoes":[
   {"chave":"investimento|rivio|2026-11","familia":"investimento","empresa_chave":"rivio","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-04","valor":80000000,"moeda":"BRL","valor_brl":80000000,"regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Rivio","dominio":"rivio.example"}]}],
   "materias":[
   {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/c","url_chave":"exemplo.test/c","titulo":"Rivio levanta R$ 80 milhões","publicado_em":"2026-11-04","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|rivio|2026-11"},
   {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/a","url_chave":"exemplo.test/a","titulo":"Rivio capta extensão","publicado_em":"2026-11-06","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|rivio|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'materias', v->>'materias_novas') is distinct from ('0', '2', '1') then
    raise exception 'falhou: resumo da carga 2: %', v;
  end if;
  select * into o from banco_central.v_s10_operacoes where chave = 'investimento|rivio|2026-11';
  if o.data_primeira_materia <> date '2026-11-04' then raise exception 'falhou: a data devia ter ido para a matéria mais antiga'; end if;
  if not o.valor_divergente or o.confianca <> 'media' then raise exception 'falhou: valor divergente devia baixar a confiança para média'; end if;
  if o.valor_brl <> 180000000 or o.materias <> 2 or o.janela_dias <> 30 then raise exception 'falhou: valor, matérias ou janela da Rivio'; end if;
  if (select count(*) from banco_central.s10_operacoes) <> 4 or (select count(*) from banco_central.s10_materias) <> 6 then
    raise exception 'falhou: a carga repetida duplicou';
  end if;
  raise notice 'ok: carga repetida não duplica, puxa a data para trás e baixa a confiança no valor divergente';

  select * into o from banco_central.v_s10_operacoes where chave = 'investimento|clara|2026-11';
  if o.subtipo is not null or o.revisao <> 'pendente' then raise exception 'falhou: operação sem subtipo devia pedir revisão'; end if;
  if (select janela_dias from banco_central.v_s10_operacoes where chave = 'ma|lumen|2026-10') <> 60 then raise exception 'falhou: a janela do M&A é de 60 dias'; end if;
  raise notice 'ok: operação sem subtipo pede revisão, e o M&A tem janela de 60 dias';
end $$;

\echo == casamento com o banco
do $$
declare p record;
begin
  select * into p from banco_central.s10_operacao_partes where nome = 'Rivio';
  if p.casamento <> 'dominio' or p.empresa_id is null then raise exception 'falhou: domínio igual devia casar'; end if;
  select * into p from banco_central.s10_operacao_partes where nome = 'Trilha';
  if p.casamento <> 'nome_a_revisar' or p.empresa_id is not null or p.empresa_candidata_id is null then
    raise exception 'falhou: nome igual a uma empresa devia virar candidata, sem casar';
  end if;
  select * into p from banco_central.s10_operacao_partes where nome = 'Clara';
  if p.casamento <> 'nome_a_revisar' or p.empresa_candidata_id is not null then
    raise exception 'falhou: nome igual a duas empresas devia ficar sem candidata';
  end if;
  select * into p from banco_central.s10_operacao_partes where nome = 'Orbe';
  if p.casamento <> 'sem_par' then raise exception 'falhou: empresa de fora do banco devia ficar sem par'; end if;
  raise notice 'ok: domínio casa, nome igual só vira candidata, nome repetido fica sem candidata';
end $$;

\echo == cargas e auditoria
do $$
declare n int;
begin
  select count(*) into n from banco_central.cargas
   where tipo = 'motor_sinais' and situacao = 'ok' and terminada_em is not null and criado_por = 'coletor_s10'
     and observacao like 's10_captura: teste-%' and resumo ? 'operacoes_novas';
  if n <> 2 then raise exception 'falhou: deviam ser 2 cargas fechadas do tipo motor_sinais, eram %', n; end if;
  if exists (select 1 from banco_central.auditoria where tabela = 's10_materias') then
    raise exception 'falhou: matéria não devia ser auditada';
  end if;
  select count(*) into n from banco_central.auditoria
   where tabela in ('s10_operacoes', 's10_operacao_partes') and feito_por = 'coletor_s10' and origem = 's10_captura' and carga_id is not null;
  -- 4 operações e 5 partes incluídas, mais 1 alteração da operação na carga 2. A parte da carga 2 veio igual e não grava.
  if n <> 10 then raise exception 'falhou: deviam ser 10 registros de auditoria do coletor, eram %', n; end if;
  if exists (select 1 from banco_central.auditoria where tabela like 's10_%' and (feito_por <> 'coletor_s10' or carga_id is null)) then
    raise exception 'falhou: auditoria sem o coletor ou sem a carga';
  end if;
  raise notice 'ok: cada carga abre e fecha a linha em cargas, e a auditoria cobre operações e partes, não matérias';

  -- A carga 2 de novo, igual: nada mudou, então a auditoria não ganha nenhuma linha.
  perform banco_central.s10_carga('{"lote":"repete-2","operacoes":[
   {"chave":"investimento|rivio|2026-11","familia":"investimento","empresa_chave":"rivio","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-04","valor":80000000,"moeda":"BRL","valor_brl":80000000,"regra_versao":"s10-v1",
    "partes":[{"papel":"captou","nome":"Rivio","dominio":"rivio.example"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/repete-2/1","url_chave":"exemplo.test/auto/repete-2/1","titulo":"Matéria de teste","publicado_em":"2026-11-04","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|rivio|2026-11"}]}'::jsonb);
  select count(*) into n from banco_central.auditoria where tabela in ('s10_operacoes', 's10_operacao_partes');
  if n <> 10 then raise exception 'falhou: carga repetida sem mudança gravou auditoria (% linhas)', n; end if;
  raise notice 'ok: carga repetida sem mudança não grava nada na auditoria';

  select count(*) into n from pg_indexes where schemaname = 'banco_central' and tablename = 'empresas'
   and indexname in ('empresas_s10_nome_chave_idx', 'empresas_dominio_minusculo_idx', 'empresas_linkedin_minusculo_idx');
  if n <> 3 then raise exception 'falhou: faltam os índices de expressão em empresas (% de 3)', n; end if;
  raise notice 'ok: empresas tem os três índices de expressão do casamento';
end $$;

\echo == a chave do coletor muda entre rodadas e a operação continua a mesma
do $$
declare v jsonb; n int; o record;
begin
  perform banco_central.s10_carga('{"lote":"teste-chave-1","operacoes":[
   {"chave":"investimento|zeta|2026-11","familia":"investimento","empresa_chave":"zeta","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-25","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Zeta"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/z1","url_chave":"exemplo.test/z1","titulo":"Zeta capta Série A","publicado_em":"2026-11-25","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|zeta|2026-11"}]}'::jsonb);
  -- Rodada seguinte: a matéria de 25/11 saiu da janela de leitura, e a chave do coletor virou a de dezembro.
  v := banco_central.s10_carga('{"lote":"teste-chave-2","operacoes":[
   {"chave":"investimento|zeta|2026-12","familia":"investimento","empresa_chave":"zeta","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-05","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Zeta"}]}],
   "materias":[{"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/z2","url_chave":"exemplo.test/z2","titulo":"Zeta fecha Série A","publicado_em":"2026-12-05","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|zeta|2026-12"}]}'::jsonb);
  if v->>'operacoes_novas' <> '0' then raise exception 'falhou: a chave nova criou outra operação: %', v; end if;
  select * into o from banco_central.v_s10_operacoes where empresa_chave = 'zeta';
  if o.chave <> 'investimento|zeta|2026-11' or o.data_primeira_materia <> date '2026-11-25' or o.materias <> 2 then
    raise exception 'falhou: a operação da Zeta devia ser uma só, de 25/11, com 2 matérias';
  end if;
  select count(*) into n from banco_central.s10_operacao_partes p join banco_central.s10_operacoes x on x.id = p.operacao_id where x.empresa_chave = 'zeta';
  if n <> 1 then raise exception 'falhou: a parte da Zeta duplicou'; end if;
  raise notice 'ok: chave que muda entre rodadas cai na operação que já existe';
end $$;

\echo == semente e série A da mesma empresa são duas operações
do $$
declare n int;
begin
  perform banco_central.s10_carga('{"lote":"teste-duas-1","operacoes":[
   {"chave":"investimento|yota|2026-11","familia":"investimento","empresa_chave":"yota","subtipo":"semente","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","valor_brl":5000000,"regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Yota"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-duas-1/1","url_chave":"exemplo.test/auto/teste-duas-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|yota|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-duas-2","operacoes":[
   {"chave":"investimento|yota|2026-12","familia":"investimento","empresa_chave":"yota","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-01","valor_brl":80000000,"regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Yota"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-duas-2/1","url_chave":"exemplo.test/auto/teste-duas-2/1","titulo":"Matéria de teste","publicado_em":"2026-12-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|yota|2026-12"}]}'::jsonb);
  select count(*) into n from banco_central.s10_operacoes where empresa_chave = 'yota' and confianca = 'alta';
  if n <> 2 then raise exception 'falhou: semente e série A deviam ser 2 operações com confiança alta, eram %', n; end if;
  raise notice 'ok: tipos ditos diferentes, a mais de 10 dias, são duas operações';
end $$;

\echo == dado melhor numa rodada seguinte entra
do $$
declare o record;
begin
  -- A Clara nasceu sem subtipo, pendente. Chega uma matéria que diz o tipo.
  perform banco_central.s10_carga('{"lote":"teste-melhor-1","operacoes":[
   {"chave":"investimento|clara|2026-11","familia":"investimento","empresa_chave":"clara","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","tipo_dito":"série A","data_primeira_materia":"2026-11-12","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Clara"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-melhor-1/1","url_chave":"exemplo.test/auto/teste-melhor-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-12","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|clara|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|clara|2026-11';
  if (o.subtipo, o.classificacao_origem, o.confianca, o.revisao) is distinct from ('serie_a', 'dito', 'alta', 'nao_precisa') then
    raise exception 'falhou: o tipo dito devia preencher a operação vazia: % % % %', o.subtipo, o.classificacao_origem, o.confianca, o.revisao;
  end if;
  if o.data_primeira_materia <> date '2026-11-10' then raise exception 'falhou: a data não podia andar para frente'; end if;
  raise notice 'ok: subtipo vazio é preenchido e a revisão pendente sai';

  -- Tipo inferido pelo valor, depois dito pela matéria: o dito vence.
  perform banco_central.s10_carga('{"lote":"teste-melhor-2","operacoes":[
   {"chave":"investimento|kapa|2026-11","familia":"investimento","empresa_chave":"kapa","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"baixa","data_primeira_materia":"2026-11-03","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kapa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-melhor-2/1","url_chave":"exemplo.test/auto/teste-melhor-2/1","titulo":"Matéria de teste","publicado_em":"2026-11-03","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kapa|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-melhor-3","operacoes":[
   {"chave":"investimento|kapa|2026-11","familia":"investimento","empresa_chave":"kapa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-05","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kapa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-melhor-3/1","url_chave":"exemplo.test/auto/teste-melhor-3/1","titulo":"Matéria de teste","publicado_em":"2026-11-05","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kapa|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.classificacao_origem, o.inferido_por, o.confianca, o.revisao) is distinct from ('serie_a', 'dito', null, 'alta', 'nao_precisa') then
    raise exception 'falhou: o tipo dito devia vencer o inferido';
  end if;
  raise notice 'ok: tipo dito pela matéria vence tipo inferido pelo valor';

  -- Dois tipos ditos diferentes no mesmo ciclo de notícia: mesma operação, confiança baixa, revisão.
  perform banco_central.s10_carga('{"lote":"teste-melhor-4","operacoes":[
   {"chave":"investimento|kapa|2026-11","familia":"investimento","empresa_chave":"kapa","subtipo":"semente","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-06","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kapa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-melhor-4/1","url_chave":"exemplo.test/auto/teste-melhor-4/1","titulo":"Matéria de teste","publicado_em":"2026-11-06","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kapa|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.confianca, o.revisao) is distinct from ('serie_a', 'baixa', 'pendente') or o.revisao_motivo is null then
    raise exception 'falhou: tipos ditos diferentes deviam baixar a confiança e pedir revisão';
  end if;
  if (select count(*) from banco_central.s10_operacoes where empresa_chave = 'kapa') <> 1 then raise exception 'falhou: a Kapa devia ter uma operação só'; end if;
  raise notice 'ok: dois tipos ditos diferentes no mesmo ciclo baixam a confiança e pedem revisão';

  -- Revisão feita por pessoa: a carga não desfaz, não troca a confiança, e a contradição que a pessoa já viu não reabre.
  perform set_config('app.usuario', 'teste', true);
  update banco_central.s10_operacoes set revisao = 'feita', confianca = 'alta' where chave = 'investimento|kapa|2026-11';
  perform banco_central.s10_carga('{"lote":"teste-melhor-5","operacoes":[
   {"chave":"investimento|kapa|2026-11","familia":"investimento","empresa_chave":"kapa","subtipo":"semente","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-07","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kapa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-melhor-5/1","url_chave":"exemplo.test/auto/teste-melhor-5/1","titulo":"Matéria de teste","publicado_em":"2026-11-07","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kapa|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.confianca, o.revisao) is distinct from ('serie_a', 'alta', 'feita') then
    raise exception 'falhou: a carga mexeu numa operação revista: % % %', o.subtipo, o.confianca, o.revisao;
  end if;
  raise notice 'ok: revisão feita não é desfeita, e a contradição que a pessoa já viu não reabre';
end $$;

\echo == a revisão de uma pessoa protege o que ela corrigiu
do $$
declare o record; n int; v_lote jsonb;
begin
  -- A pessoa corrigiu o tipo para série B e fechou a revisão. A origem continua "inferido".
  perform set_config('app.usuario', 'teste', true);
  update banco_central.s10_operacoes set subtipo = 'serie_b', classificacao_origem = 'inferido', inferido_por = 'valor', confianca = 'alta', revisao = 'feita'
   where chave = 'investimento|kapa|2026-11';
  -- Uma matéria nova diz série A: o tipo corrigido fica, e a revisão reabre com o motivo.
  v_lote := '{"lote":"teste-revista-1","operacoes":[
   {"chave":"investimento|kapa|2026-11","familia":"investimento","empresa_chave":"kapa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"media","data_primeira_materia":"2026-11-08","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kapa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-revista-1/1","url_chave":"exemplo.test/auto/teste-revista-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-08","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kapa|2026-11"}]}'::jsonb;
  perform banco_central.s10_carga(v_lote);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.classificacao_origem, o.inferido_por, o.confianca, o.revisao) is distinct from ('serie_b', 'inferido', 'valor', 'alta', 'reaberta') then
    raise exception 'falhou: a carga trocou o que a pessoa corrigiu: % % % % %', o.subtipo, o.classificacao_origem, o.inferido_por, o.confianca, o.revisao;
  end if;
  if position('matéria diz serie_a, a operação está como serie_b' in o.revisao_motivo) = 0 then
    raise exception 'falhou: a contradição nova devia ficar escrita no motivo: %', o.revisao_motivo;
  end if;
  raise notice 'ok: tipo corrigido por pessoa não é trocado, e a contradição nova reabre a revisão com o motivo';

  -- A mesma carga de novo: continua reaberta, o tipo não muda e a auditoria não ganha linha.
  select count(*) into n from banco_central.auditoria where tabela like 's10_%';
  perform banco_central.s10_carga(v_lote);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.revisao) is distinct from ('serie_b', 'reaberta') or (select count(*) from banco_central.auditoria where tabela like 's10_%') <> n then
    raise exception 'falhou: a segunda carga igual mexeu na operação reaberta';
  end if;
  -- A pessoa olha de novo e fecha. A mesma contradição não reabre mais.
  update banco_central.s10_operacoes set revisao = 'feita' where chave = 'investimento|kapa|2026-11';
  perform banco_central.s10_carga(v_lote);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|kapa|2026-11';
  if (o.subtipo, o.revisao) is distinct from ('serie_b', 'feita') then
    raise exception 'falhou: contradição já vista reabriu a revisão: % %', o.subtipo, o.revisao;
  end if;
  raise notice 'ok: operação reaberta fica protegida, e contradição já vista não reabre de novo';

  -- Compradora nova numa operação de M&A já revista: reabre, com o motivo.
  perform banco_central.s10_carga('{"lote":"teste-revista-2","operacoes":[
   {"chave":"ma|prisma|2026-10","familia":"ma","empresa_chave":"prisma","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-12","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Prisma"},{"papel":"compradora","nome":"Sigma"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-revista-2/1","url_chave":"exemplo.test/auto/teste-revista-2/1","titulo":"Matéria de teste","publicado_em":"2026-10-12","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|prisma|2026-10"}]}'::jsonb);
  update banco_central.s10_operacoes set revisao = 'feita' where chave = 'ma|prisma|2026-10';
  v_lote := '{"lote":"teste-revista-3","operacoes":[
   {"chave":"ma|prisma|2026-10","familia":"ma","empresa_chave":"prisma","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-14","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Prisma"},{"papel":"compradora","nome":"Tau"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-revista-3/1","url_chave":"exemplo.test/auto/teste-revista-3/1","titulo":"Matéria de teste","publicado_em":"2026-10-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|prisma|2026-10"}]}'::jsonb;
  perform banco_central.s10_carga(v_lote);
  select * into o from banco_central.s10_operacoes where chave = 'ma|prisma|2026-10';
  if (o.revisao, o.revisao_motivo) is distinct from ('reaberta', 'compradora nova: tau') then
    raise exception 'falhou: compradora nova devia reabrir a revisão feita: % %', o.revisao, o.revisao_motivo;
  end if;
  update banco_central.s10_operacoes set revisao = 'feita' where chave = 'ma|prisma|2026-10';
  perform banco_central.s10_carga(v_lote);
  select * into o from banco_central.s10_operacoes where chave = 'ma|prisma|2026-10';
  if (o.revisao, o.revisao_motivo) is distinct from ('feita', 'compradora nova: tau') then
    raise exception 'falhou: as mesmas compradoras reabriram de novo: % %', o.revisao, o.revisao_motivo;
  end if;
  raise notice 'ok: compradora nova reabre a revisão feita uma vez, com o motivo';

  -- Uma terceira compradora, depois de a pessoa fechar de novo: reabre outra vez, com o motivo dela.
  perform banco_central.s10_carga('{"lote":"teste-revista-4","operacoes":[
   {"chave":"ma|prisma|2026-10","familia":"ma","empresa_chave":"prisma","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-15","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Prisma"},{"papel":"compradora","nome":"Upsilon"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-revista-4/1","url_chave":"exemplo.test/auto/teste-revista-4/1","titulo":"Matéria de teste","publicado_em":"2026-10-15","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|prisma|2026-10"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'ma|prisma|2026-10';
  if (o.revisao, o.revisao_motivo) is distinct from ('reaberta', 'compradora nova: tau; compradora nova: upsilon') then
    raise exception 'falhou: a terceira compradora devia reabrir a revisão: % %', o.revisao, o.revisao_motivo;
  end if;
  raise notice 'ok: a terceira compradora reabre a revisão, com o motivo dela';
end $$;

\echo == tipo inferido e tipo dito diferentes, a mais de 10 dias, pedem revisão
do $$
declare o record; n int; v_lote jsonb;
begin
  -- Semente inferida pelo valor em 01/11 e série A dita em 01/12: uma operação só, que pede revisão.
  perform banco_central.s10_carga('{"lote":"teste-inferido-1","operacoes":[
   {"chave":"investimento|delta|2026-11","familia":"investimento","empresa_chave":"delta","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Delta"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-1/1","url_chave":"exemplo.test/auto/teste-inferido-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|delta|2026-11"}]}'::jsonb);
  v_lote := '{"lote":"teste-inferido-2","operacoes":[
   {"chave":"investimento|delta|2026-12","familia":"investimento","empresa_chave":"delta","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Delta"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-2/1","url_chave":"exemplo.test/auto/teste-inferido-2/1","titulo":"Matéria de teste","publicado_em":"2026-12-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|delta|2026-12"}]}'::jsonb;
  perform banco_central.s10_carga(v_lote);
  if (select count(*) from banco_central.s10_operacoes where empresa_chave = 'delta') <> 1 then raise exception 'falhou: a Delta devia ter uma operação só'; end if;
  select * into o from banco_central.s10_operacoes where empresa_chave = 'delta';
  if (o.subtipo, o.classificacao_origem, o.revisao, o.revisao_motivo) is distinct from ('serie_a', 'dito', 'pendente', 'tipo inferido diferente do tipo dito') then
    raise exception 'falhou: inferido e dito diferentes deviam pedir revisão: % % % %', o.subtipo, o.classificacao_origem, o.revisao, o.revisao_motivo;
  end if;
  -- A carga de novo: a revisão continua pendente, sem linha nova na auditoria.
  select count(*) into n from banco_central.auditoria where tabela like 's10_%';
  perform banco_central.s10_carga(v_lote);
  if (select revisao from banco_central.s10_operacoes where empresa_chave = 'delta') <> 'pendente'
     or (select count(*) from banco_central.auditoria where tabela like 's10_%') <> n then
    raise exception 'falhou: a revisão pendente não se manteve na carga seguinte';
  end if;
  raise notice 'ok: semente inferida e série A dita, a um mês, ficam juntas e pedem revisão';

  -- Na ordem inversa: o tipo dito fica, e a operação pede revisão do mesmo jeito.
  perform banco_central.s10_carga('{"lote":"teste-inferido-3","operacoes":[
   {"chave":"investimento|epsilon|2026-11","familia":"investimento","empresa_chave":"epsilon","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Epsilon"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-3/1","url_chave":"exemplo.test/auto/teste-inferido-3/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|epsilon|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-inferido-4","operacoes":[
   {"chave":"investimento|epsilon|2026-12","familia":"investimento","empresa_chave":"epsilon","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-12-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Epsilon"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-4/1","url_chave":"exemplo.test/auto/teste-inferido-4/1","titulo":"Matéria de teste","publicado_em":"2026-12-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|epsilon|2026-12"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where empresa_chave = 'epsilon';
  if (o.subtipo, o.classificacao_origem, o.confianca, o.revisao, o.revisao_motivo) is distinct from ('serie_a', 'dito', 'alta', 'pendente', 'tipo inferido diferente do tipo dito') then
    raise exception 'falhou: dito seguido de inferido diferente devia pedir revisão: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  -- Inferido e dito diferentes no mesmo ciclo de notícia (até 10 dias): o dito vence, sem revisão.
  perform banco_central.s10_carga('{"lote":"teste-inferido-5","operacoes":[
   {"chave":"investimento|omega|2026-11","familia":"investimento","empresa_chave":"omega","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Omega"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-5/1","url_chave":"exemplo.test/auto/teste-inferido-5/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|omega|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-inferido-6","operacoes":[
   {"chave":"investimento|omega|2026-11","familia":"investimento","empresa_chave":"omega","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-06","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Omega"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-6/1","url_chave":"exemplo.test/auto/teste-inferido-6/1","titulo":"Matéria de teste","publicado_em":"2026-11-06","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|omega|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where empresa_chave = 'omega';
  if (o.subtipo, o.revisao) is distinct from ('serie_a', 'nao_precisa') or o.revisao_motivo is not null then
    raise exception 'falhou: no mesmo ciclo o dito devia vencer sem pedir revisão: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  -- O coletor já juntou as duas matérias e manda o motivo no lote: a operação nasce pendente.
  perform banco_central.s10_carga('{"lote":"teste-inferido-7","operacoes":[
   {"chave":"investimento|teta|2026-11","familia":"investimento","empresa_chave":"teta","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","revisao_motivo":"tipo inferido diferente do tipo dito","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Teta"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-inferido-7/1","url_chave":"exemplo.test/auto/teste-inferido-7/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|teta|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where empresa_chave = 'teta';
  if (o.revisao, o.revisao_motivo) is distinct from ('pendente', 'tipo inferido diferente do tipo dito') then
    raise exception 'falhou: o motivo que vem do coletor devia deixar a operação pendente';
  end if;
  raise notice 'ok: a ordem inversa e o motivo vindo do coletor também pedem revisão; no mesmo ciclo o dito vence';
end $$;

\echo == duas compradoras diferentes pedem revisão
do $$
begin
  perform banco_central.s10_carga('{"lote":"teste-compradora","operacoes":[
   {"chave":"ma|lumen|2026-10","familia":"ma","empresa_chave":"lumen","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-08","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Lumen"},{"papel":"compradora","nome":"Sigma"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-compradora/1","url_chave":"exemplo.test/auto/teste-compradora/1","titulo":"Matéria de teste","publicado_em":"2026-10-08","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|lumen|2026-10"}]}'::jsonb);
  if not exists (select 1 from banco_central.s10_operacoes where chave = 'ma|lumen|2026-10' and revisao = 'pendente' and revisao_motivo = 'compradora nova: sigma') then
    raise exception 'falhou: duas compradoras deviam pedir revisão';
  end if;
  raise notice 'ok: duas compradoras diferentes para a mesma comprada pedem revisão';
end $$;

\echo == operação excluída não volta
do $$
declare v jsonb; n int;
begin
  perform banco_central.s10_carga('{"lote":"teste-excluida-1","operacoes":[
   {"chave":"investimento|falsa|2026-11","familia":"investimento","empresa_chave":"falsa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-02","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Falsa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-excluida-1/1","url_chave":"exemplo.test/auto/teste-excluida-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-02","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|falsa|2026-11"}]}'::jsonb);
  perform set_config('app.usuario', 'teste', true);
  perform set_config('app.motivo_exclusao', 'falso positivo', true);
  delete from banco_central.s10_operacoes where chave = 'investimento|falsa|2026-11';
  perform set_config('app.motivo_exclusao', '', true);
  select count(*) into n from banco_central.s10_operacoes where chave = 'investimento|falsa|2026-11' and excluido_em is not null and excluido_por = 'teste' and motivo_exclusao = 'falso positivo';
  if n <> 1 then raise exception 'falhou: apagar direto devia virar marcação, com quem apagou e o motivo'; end if;
  -- A mesma chave de novo: não reabre, não mexe, e a matéria nova fica presa à operação excluída.
  v := banco_central.s10_carga('{"lote":"teste-excluida-2","operacoes":[
   {"chave":"investimento|falsa|2026-11","familia":"investimento","empresa_chave":"falsa","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Falsa"},{"papel":"captou","nome":"Falsa Dois"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/f1","url_chave":"exemplo.test/f1","titulo":"Falsa capta","publicado_em":"2026-11-02","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|falsa|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas', v->>'partes') is distinct from ('0', '1', '0') then raise exception 'falhou: a operação excluída voltou: %', v; end if;
  select count(*) into n from banco_central.s10_operacoes where chave = 'investimento|falsa|2026-11' and excluido_em is not null and subtipo = 'serie_a' and data_primeira_materia = date '2026-11-02';
  if n <> 1 then raise exception 'falhou: a operação excluída foi alterada'; end if;
  if exists (select 1 from banco_central.v_s10_operacoes where empresa_chave = 'falsa') or exists (select 1 from banco_central.v_s10_qualificacao where empresa like 'Falsa%') then
    raise exception 'falhou: a operação excluída apareceu na fila';
  end if;
  raise notice 'ok: operação excluída não volta pela mesma chave';

  -- A mesma operação com a chave do mês seguinte (31 dias depois, mesmo tipo dito): continua excluída.
  v := banco_central.s10_carga('{"lote":"teste-excluida-3","operacoes":[
   {"chave":"investimento|falsa|2026-12","familia":"investimento","empresa_chave":"falsa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-03","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Falsa"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/f2","url_chave":"exemplo.test/f2","titulo":"Falsa fecha rodada","publicado_em":"2026-12-03","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|falsa|2026-12"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas', v->>'partes') is distinct from ('0', '1', '0') then
    raise exception 'falhou: o falso positivo voltou com a chave do mês seguinte: %', v;
  end if;
  if (select count(*) from banco_central.s10_operacoes where empresa_chave = 'falsa') <> 1
     or exists (select 1 from banco_central.v_s10_operacoes where empresa_chave = 'falsa')
     or exists (select 1 from banco_central.v_s10_qualificacao where empresa like 'Falsa%') then
    raise exception 'falhou: a operação excluída voltou para a fila com outra chave';
  end if;
  select count(*) into n from banco_central.s10_materias m join banco_central.s10_operacoes x on x.id = m.operacao_id
   where m.url_chave = 'exemplo.test/f2' and x.chave = 'investimento|falsa|2026-11';
  if n <> 1 then raise exception 'falhou: a matéria nova devia ficar ligada à operação excluída'; end if;
  raise notice 'ok: o falso positivo apagado não volta quando a chave do coletor muda de mês';

  -- Operação nova da mesma empresa entra: outro tipo dito a mais de 10 dias, ou qualquer tipo a mais de 45 dias.
  v := banco_central.s10_carga('{"lote":"teste-excluida-4","operacoes":[
   {"chave":"investimento|falsa|2026-12|serie_b","familia":"investimento","empresa_chave":"falsa","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-03","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Falsa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-excluida-4/1","url_chave":"exemplo.test/auto/teste-excluida-4/1","titulo":"Matéria de teste","publicado_em":"2026-12-03","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|falsa|2026-12|serie_b"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('1', '0') then raise exception 'falhou: outro tipo dito, a 31 dias, devia ser operação nova: %', v; end if;
  v := banco_central.s10_carga('{"lote":"teste-excluida-5","operacoes":[
   {"chave":"investimento|falsa|2027-02","familia":"investimento","empresa_chave":"falsa","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2027-02-10","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Falsa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-excluida-5/1","url_chave":"exemplo.test/auto/teste-excluida-5/1","titulo":"Matéria de teste","publicado_em":"2027-02-10","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|falsa|2027-02"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('1', '0') then raise exception 'falhou: o mesmo tipo, a mais de 45 dias, devia ser operação nova: %', v; end if;
  raise notice 'ok: a excluída não engole operação nova de outro tipo nem de mais de 45 dias depois';
end $$;

\echo == tipos inferidos diferentes e tipo que chega de longe pedem revisão
do $$
declare o record;
begin
  -- Dois tipos inferidos pelo valor, a um mês um do outro: a operação fica com o primeiro e pede revisão.
  perform banco_central.s10_carga('{"lote":"teste-residual-1","operacoes":[
   {"chave":"investimento|iota|2026-11","familia":"investimento","empresa_chave":"iota","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Iota"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-residual-1/1","url_chave":"exemplo.test/auto/teste-residual-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|iota|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-residual-2","operacoes":[
   {"chave":"investimento|iota|2026-12","familia":"investimento","empresa_chave":"iota","subtipo":"serie_b","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-12-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Iota"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-residual-2/1","url_chave":"exemplo.test/auto/teste-residual-2/1","titulo":"Matéria de teste","publicado_em":"2026-12-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|iota|2026-12"}]}'::jsonb);
  if (select count(*) from banco_central.s10_operacoes where empresa_chave = 'iota') <> 1 then raise exception 'falhou: a Iota devia ter uma operação só'; end if;
  select * into o from banco_central.s10_operacoes where empresa_chave = 'iota';
  if (o.subtipo, o.classificacao_origem, o.revisao, o.revisao_motivo) is distinct from ('semente', 'inferido', 'pendente', 'tipos inferidos diferentes') then
    raise exception 'falhou: dois inferidos distantes deviam pedir revisão: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  -- Operação sem tipo e série A dita um mês depois: o tipo entra, e a operação pede revisão.
  perform banco_central.s10_carga('{"lote":"teste-residual-3","operacoes":[
   {"chave":"investimento|lambda|2026-11","familia":"investimento","empresa_chave":"lambda","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lambda"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-residual-3/1","url_chave":"exemplo.test/auto/teste-residual-3/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lambda|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-residual-4","operacoes":[
   {"chave":"investimento|lambda|2026-12","familia":"investimento","empresa_chave":"lambda","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-12-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lambda"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-residual-4/1","url_chave":"exemplo.test/auto/teste-residual-4/1","titulo":"Matéria de teste","publicado_em":"2026-12-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lambda|2026-12"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where empresa_chave = 'lambda';
  if (o.subtipo, o.classificacao_origem, o.revisao, o.revisao_motivo) is distinct from ('serie_a', 'dito', 'pendente', 'operação sem tipo recebeu o tipo de matéria a mais de 10 dias') then
    raise exception 'falhou: tipo que chega de matéria distante devia pedir revisão: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  raise notice 'ok: dois inferidos distantes, e tipo que chega um mês depois para operação sem tipo, pedem revisão';
end $$;

\echo == a operação excluída não engole operação real de outro tipo
do $$
declare v jsonb; n int;
begin
  perform set_config('app.usuario', 'teste', true);
  perform set_config('app.motivo_exclusao', 'falso positivo', true);
  -- Semente inferida em 20/10, apagada. Série B dita em 19/11, com a chave de novembro: é operação nova.
  perform banco_central.s10_carga('{"lote":"teste-engole-1","operacoes":[
   {"chave":"investimento|kiron|2026-10","familia":"investimento","empresa_chave":"kiron","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-10-20","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kiron"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-1/1","url_chave":"exemplo.test/auto/teste-engole-1/1","titulo":"Matéria de teste","publicado_em":"2026-10-20","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kiron|2026-10"}]}'::jsonb);
  delete from banco_central.s10_operacoes where chave = 'investimento|kiron|2026-10';
  v := banco_central.s10_carga('{"lote":"teste-engole-2","operacoes":[
   {"chave":"investimento|kiron|2026-11","familia":"investimento","empresa_chave":"kiron","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-19","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Kiron"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-2/1","url_chave":"exemplo.test/auto/teste-engole-2/1","titulo":"Matéria de teste","publicado_em":"2026-11-19","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|kiron|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('1', '0') then raise exception 'falhou: a excluída inferida engoliu a série B dita: %', v; end if;
  -- Excluída sem tipo, e série C dita 41 dias depois: também é operação nova.
  perform banco_central.s10_carga('{"lote":"teste-engole-3","operacoes":[
   {"chave":"investimento|mira|2026-10","familia":"investimento","empresa_chave":"mira","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-10-05","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Mira"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-3/1","url_chave":"exemplo.test/auto/teste-engole-3/1","titulo":"Matéria de teste","publicado_em":"2026-10-05","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|mira|2026-10"}]}'::jsonb);
  delete from banco_central.s10_operacoes where chave = 'investimento|mira|2026-10';
  v := banco_central.s10_carga('{"lote":"teste-engole-4","operacoes":[
   {"chave":"investimento|mira|2026-11","familia":"investimento","empresa_chave":"mira","subtipo":"serie_c_mais","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-15","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Mira"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-4/1","url_chave":"exemplo.test/auto/teste-engole-4/1","titulo":"Matéria de teste","publicado_em":"2026-11-15","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|mira|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('1', '0') then raise exception 'falhou: a excluída sem tipo engoliu a série C dita: %', v; end if;
  select count(*) into n from banco_central.v_s10_operacoes where empresa_chave in ('kiron', 'mira');
  if n <> 2 then raise exception 'falhou: deviam ser 2 operações vivas, eram %', n; end if;
  raise notice 'ok: a excluída inferida ou sem tipo não engole operação de outro tipo dito, a mais de 10 dias';

  -- A chave do lote é a da própria excluída (mesmo mês), mas o lote diz outro tipo a mais de 10 dias.
  perform banco_central.s10_carga('{"lote":"teste-engole-5","operacoes":[
   {"chave":"investimento|nexa|2026-11","familia":"investimento","empresa_chave":"nexa","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-02","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nexa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-5/1","url_chave":"exemplo.test/auto/teste-engole-5/1","titulo":"Matéria de teste","publicado_em":"2026-11-02","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nexa|2026-11"}]}'::jsonb);
  delete from banco_central.s10_operacoes where chave = 'investimento|nexa|2026-11';
  v := banco_central.s10_carga('{"lote":"teste-engole-6","operacoes":[
   {"chave":"investimento|nexa|2026-11","familia":"investimento","empresa_chave":"nexa","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-25","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nexa"}]}],"materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/n1","url_chave":"exemplo.test/n1","titulo":"Nexa capta Série B","publicado_em":"2026-11-25","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nexa|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas', v->>'materias_novas') is distinct from ('1', '0', '1') then raise exception 'falhou: a chave da excluída engoliu a série B dita: %', v; end if;
  select count(*) into n from banco_central.s10_materias m join banco_central.v_s10_operacoes x on x.id = m.operacao_id
   where m.url_chave = 'exemplo.test/n1' and x.empresa_chave = 'nexa' and x.subtipo = 'serie_b';
  if n <> 1 then raise exception 'falhou: a matéria devia ficar na operação nova da Nexa'; end if;
  -- A mesma carga de novo: cai na operação nova, sem duplicar.
  v := banco_central.s10_carga('{"lote":"teste-engole-6","operacoes":[
   {"chave":"investimento|nexa|2026-11","familia":"investimento","empresa_chave":"nexa","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-25","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nexa"}]}],"materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/n1","url_chave":"exemplo.test/n1","titulo":"Nexa capta Série B","publicado_em":"2026-11-25","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nexa|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('0', '0') or (select count(*) from banco_central.s10_operacoes where empresa_chave = 'nexa') <> 2 then
    raise exception 'falhou: a recarga duplicou a operação da Nexa: %', v;
  end if;
  -- O mesmo tipo da excluída, com a chave dela: continua excluída.
  v := banco_central.s10_carga('{"lote":"teste-engole-7","operacoes":[
   {"chave":"investimento|nexa|2026-11","familia":"investimento","empresa_chave":"nexa","subtipo":"semente","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-20","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nexa"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-engole-7/1","url_chave":"exemplo.test/auto/teste-engole-7/1","titulo":"Matéria de teste","publicado_em":"2026-11-20","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nexa|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('0', '1') then raise exception 'falhou: o mesmo tipo devia continuar excluído: %', v; end if;
  raise notice 'ok: com a chave da excluída, outro tipo dito a mais de 10 dias vira operação nova, e o mesmo tipo continua excluído';

  -- A viva vem antes da excluída, mesmo quando a excluída está mais perto.
  perform banco_central.s10_carga('{"lote":"teste-viva-1","operacoes":[
   {"chave":"investimento|orla|2026-10","familia":"investimento","empresa_chave":"orla","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Orla"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-viva-1/1","url_chave":"exemplo.test/auto/teste-viva-1/1","titulo":"Matéria de teste","publicado_em":"2026-10-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orla|2026-10"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-viva-2","operacoes":[
   {"chave":"investimento|orla|2026-10|serie_b","familia":"investimento","empresa_chave":"orla","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-25","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Orla"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-viva-2/1","url_chave":"exemplo.test/auto/teste-viva-2/1","titulo":"Matéria de teste","publicado_em":"2026-10-25","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orla|2026-10|serie_b"}]}'::jsonb);
  if (select count(*) from banco_central.s10_operacoes where empresa_chave = 'orla') <> 2 then raise exception 'falhou: a Orla devia ter duas operações'; end if;
  delete from banco_central.s10_operacoes where chave = 'investimento|orla|2026-10|serie_b';
  v := banco_central.s10_carga('{"lote":"teste-viva-3","operacoes":[
   {"chave":"investimento|orla|2026-11","familia":"investimento","empresa_chave":"orla","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-02","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Orla"}]}],"materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/o1","url_chave":"exemplo.test/o1","titulo":"Orla fecha Série A","publicado_em":"2026-11-02","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orla|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('0', '0') then raise exception 'falhou: a matéria devia cair na operação viva: %', v; end if;
  select count(*) into n from banco_central.s10_materias m join banco_central.v_s10_operacoes x on x.id = m.operacao_id
   where m.url_chave = 'exemplo.test/o1' and x.chave = 'investimento|orla|2026-10';
  if n <> 1 then raise exception 'falhou: a excluída mais perto ficou com a matéria da viva'; end if;
  perform set_config('app.motivo_exclusao', '', true);
  raise notice 'ok: a operação viva recebe a matéria, mesmo com uma excluída mais perto';
end $$;

\echo == nome que não vira chave e a revisão na fila de qualificação
do $$
declare n int; r record;
begin
  -- Duas compradoras de nome não latino: cada uma é uma parte, e nenhuma vira candidata das empresas sem chave.
  perform banco_central.s10_carga('{"lote":"teste-semchave","operacoes":[
   {"chave":"ma|pallas|2026-10","familia":"ma","empresa_chave":"pallas","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-20","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Pallas"},{"papel":"compradora","nome":"Альфа"},{"papel":"compradora","nome":"Бета"},{"papel":"compradora","nome":"  "}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-semchave/1","url_chave":"exemplo.test/auto/teste-semchave/1","titulo":"Matéria de teste","publicado_em":"2026-10-20","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|pallas|2026-10"}]}'::jsonb);
  select count(*), count(*) filter (where casamento = 'sem_par' and empresa_candidata_id is null) into r
    from banco_central.s10_operacao_partes p join banco_central.s10_operacoes x on x.id = p.operacao_id
   where x.chave = 'ma|pallas|2026-10' and p.papel = 'compradora';
  if r is distinct from (2::bigint, 2::bigint) then raise exception 'falhou: deviam ser 2 compradoras sem par, vieram %', r; end if;
  -- A fila de qualificação mostra a revisão da operação (aqui pendente, pela segunda compradora).
  select count(*) into n from banco_central.v_s10_qualificacao
   where operacao_id = (select id from banco_central.s10_operacoes where chave = 'ma|pallas|2026-10')
     and revisao = 'pendente' and revisao_motivo like 'compradora nova: %';
  if n <> 3 then raise exception 'falhou: a fila devia mostrar a revisão pendente nas 3 partes, mostrou em %', n; end if;
  raise notice 'ok: nome que não vira chave tem parte própria e não ganha candidata, e a fila mostra a revisão da operação';
end $$;

\echo == a chave do lote não junta outra rodada numa operação viva
do $$
declare v jsonb; o record; v_lote jsonb;
begin
  -- Série A dita em 01/11, com a revisão feita por uma pessoa.
  perform banco_central.s10_carga('{"lote":"teste-viva-chave-1","operacoes":[
   {"chave":"investimento|vega|2026-11","familia":"investimento","empresa_chave":"vega","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","valor_brl":20000000,"regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Vega"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-viva-chave-1/1","url_chave":"exemplo.test/auto/teste-viva-chave-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|vega|2026-11"}]}'::jsonb);
  perform set_config('app.usuario', 'teste', true);
  update banco_central.s10_operacoes set revisao = 'feita' where chave = 'investimento|vega|2026-11';
  -- A matéria de 01/11 saiu da janela do coletor, e a série B de 25/11 chega com a chave de novembro.
  v_lote := '{"lote":"teste-viva-chave-2","operacoes":[
   {"chave":"investimento|vega|2026-11","familia":"investimento","empresa_chave":"vega","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-25","valor_brl":200000000,"regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Vega"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/vg2","url_chave":"exemplo.test/vg2","titulo":"Vega capta Série B","publicado_em":"2026-11-25","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|vega|2026-11"}]}'::jsonb;
  v := banco_central.s10_carga(v_lote);
  if v->>'operacoes_novas' <> '1' then raise exception 'falhou: a série B devia ser operação nova, não cair na série A: %', v; end if;
  select * into o from banco_central.s10_operacoes where chave = 'investimento|vega|2026-11';
  if (o.subtipo, o.revisao, o.valor_divergente) is distinct from ('serie_a', 'feita', false) or o.revisao_motivo is not null then
    raise exception 'falhou: a série A revista foi mexida pela série B: % % % %', o.subtipo, o.revisao, o.valor_divergente, o.revisao_motivo;
  end if;
  -- A mesma carga de novo cai na série B, sem duplicar.
  v := banco_central.s10_carga(v_lote);
  if v->>'operacoes_novas' <> '0' or (select count(*) from banco_central.v_s10_operacoes where empresa_chave = 'vega') <> 2 then
    raise exception 'falhou: a recarga duplicou a série B da Vega: %', v;
  end if;
  if (select materias from banco_central.v_s10_operacoes where empresa_chave = 'vega' and subtipo = 'serie_b') <> 1 then
    raise exception 'falhou: a matéria da série B devia estar na operação nova';
  end if;
  raise notice 'ok: com a chave de uma operação viva, outro tipo dito a mais de 10 dias vira operação própria, e a revista não é mexida';

  -- Operação sem tipo que recebe o tipo de uma matéria mais antiga: o tipo entra, sem pedir revisão.
  perform banco_central.s10_carga('{"lote":"teste-tipo-antes-1","operacoes":[
   {"chave":"investimento|zenit|2026-11","familia":"investimento","empresa_chave":"zenit","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-11-20","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Zenit"},{"papel":"captou","nome":"\t"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-tipo-antes-1/1","url_chave":"exemplo.test/auto/teste-tipo-antes-1/1","titulo":"Matéria de teste","publicado_em":"2026-11-20","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|zenit|2026-11"}]}'::jsonb);
  perform banco_central.s10_carga('{"lote":"teste-tipo-antes-2","operacoes":[
   {"chave":"investimento|zenit|2026-11","familia":"investimento","empresa_chave":"zenit","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Zenit"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-tipo-antes-2/1","url_chave":"exemplo.test/auto/teste-tipo-antes-2/1","titulo":"Matéria de teste","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|zenit|2026-11"}]}'::jsonb);
  select * into o from banco_central.s10_operacoes where chave = 'investimento|zenit|2026-11';
  if (o.subtipo, o.revisao, o.data_primeira_materia) is distinct from ('serie_a', 'nao_precisa', date '2026-11-01') or o.revisao_motivo is not null then
    raise exception 'falhou: tipo de matéria mais antiga não devia pedir revisão: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  if (select count(*) from banco_central.s10_operacao_partes p where p.operacao_id = o.id) <> 1 then
    raise exception 'falhou: nome só com tabulação virou parte';
  end if;
  raise notice 'ok: tipo que vem de matéria mais antiga entra sem pedir revisão, e nome só com tabulação não vira parte';
end $$;

\echo == a mesma operação lida de novo com a janela mais curta não vira duplicata
do $$
declare v jsonb; o record; n int; v_lote jsonb;
begin
  -- A1. Rodada de 02/11: a Nimbo capta Série A.
  perform banco_central.s10_carga('{"lote":"teste-janela-1","operacoes":[
   {"chave":"investimento|nimbo|2026-11","familia":"investimento","empresa_chave":"nimbo","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nimbo"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/nb1","url_chave":"exemplo.test/nb1","titulo":"Nimbo capta Série A","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"}]}'::jsonb);
  -- Rodada de 15/11: mais três matérias, que dizem Série B. O coletor manda uma operação só, série B, confiança baixa.
  perform banco_central.s10_carga('{"lote":"teste-janela-2","operacoes":[
   {"chave":"investimento|nimbo|2026-11","familia":"investimento","empresa_chave":"nimbo","subtipo":"serie_b","classificacao_origem":"dito","confianca":"baixa","revisao_motivo":"as matérias dizem tipos diferentes","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nimbo"}]}],
   "materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/nb1","url_chave":"exemplo.test/nb1","titulo":"Nimbo capta Série A","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"},
    {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/nb2","url_chave":"exemplo.test/nb2","titulo":"Nimbo fecha Série B","publicado_em":"2026-11-05","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"},
    {"fonte":"portal_diario_ficticio","descoberta":"rss","url":"https://exemplo.test/nb3","url_chave":"exemplo.test/nb3","titulo":"Série B da Nimbo","publicado_em":"2026-11-06","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"},
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/nb4","url_chave":"exemplo.test/nb4","titulo":"Nimbo e a Série B","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"}]}'::jsonb);
  -- Rodada de 07/12: a janela de 30 dias só alcança a matéria de 14/11. A chave é a mesma, o tipo dito é
  -- outro e a data do lote está a 13 dias da operação: sem a guarda, nasceria uma operação sem matéria.
  v_lote := '{"lote":"teste-janela-3","operacoes":[
   {"chave":"investimento|nimbo|2026-11","familia":"investimento","empresa_chave":"nimbo","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-14","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Nimbo"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/nb4","url_chave":"exemplo.test/nb4","titulo":"Nimbo e a Série B","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|nimbo|2026-11"}]}'::jsonb;
  v := banco_central.s10_carga(v_lote);
  select count(*), max(materias), min(materias) into o from banco_central.v_s10_operacoes where empresa_chave = 'nimbo';
  if v->>'operacoes_novas' <> '0' or o is distinct from (1::bigint, 4::bigint, 4::bigint) then
    raise exception 'falhou: a janela mais curta criou operação duplicada ou sem matéria: % | operações, máximo e mínimo de matérias: %', v, o;
  end if;
  select * into o from banco_central.s10_operacoes where chave = 'investimento|nimbo|2026-11';
  if (o.subtipo, o.confianca, o.revisao, o.data_primeira_materia) is distinct from ('serie_a', 'baixa', 'pendente', date '2026-11-01') then
    raise exception 'falhou: a operação da Nimbo devia continuar como estava, pedindo revisão: % % % %', o.subtipo, o.confianca, o.revisao, o.data_primeira_materia;
  end if;
  raise notice 'ok: a mesma operação lida de novo, com a janela mais curta, não vira operação duplicada sem matéria';

  -- A2. O mesmo depois de uma pessoa corrigir o tipo: a Orbis foi captada como série B e corrigida para série A.
  perform banco_central.s10_carga('{"lote":"teste-janela-4","operacoes":[
   {"chave":"investimento|orbis|2026-11","familia":"investimento","empresa_chave":"orbis","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Orbis"}]}],
   "materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/ob1","url_chave":"exemplo.test/ob1","titulo":"Orbis capta Série B","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orbis|2026-11"},
    {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/ob2","url_chave":"exemplo.test/ob2","titulo":"Série B da Orbis","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orbis|2026-11"}]}'::jsonb);
  perform set_config('app.usuario', 'teste', true);
  update banco_central.s10_operacoes set subtipo = 'serie_a', revisao = 'feita' where chave = 'investimento|orbis|2026-11';
  v_lote := '{"lote":"teste-janela-5","operacoes":[
   {"chave":"investimento|orbis|2026-11","familia":"investimento","empresa_chave":"orbis","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-14","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Orbis"}]}],
   "materias":[{"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/ob2","url_chave":"exemplo.test/ob2","titulo":"Série B da Orbis","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|orbis|2026-11"}]}'::jsonb;
  v := banco_central.s10_carga(v_lote);
  select count(*), max(materias) into o from banco_central.v_s10_operacoes where empresa_chave = 'orbis';
  if v->>'operacoes_novas' <> '0' or o is distinct from (1::bigint, 2::bigint) then
    raise exception 'falhou: depois da correção de tipo, a janela mais curta criou operação duplicada: % | %', v, o;
  end if;
  select * into o from banco_central.s10_operacoes where chave = 'investimento|orbis|2026-11';
  if (o.subtipo, o.revisao) is distinct from ('serie_a', 'reaberta') or position('matéria diz serie_b, a operação está como serie_a' in o.revisao_motivo) = 0 then
    raise exception 'falhou: o tipo corrigido devia ficar, com a revisão reaberta: % % %', o.subtipo, o.revisao, o.revisao_motivo;
  end if;
  -- A pessoa fecha de novo. A mesma matéria não reabre nem duplica.
  update banco_central.s10_operacoes set revisao = 'feita' where chave = 'investimento|orbis|2026-11';
  v := banco_central.s10_carga(v_lote);
  if v->>'operacoes_novas' <> '0' or (select revisao from banco_central.s10_operacoes where chave = 'investimento|orbis|2026-11') <> 'feita' then
    raise exception 'falhou: a mesma matéria reabriu ou duplicou a operação corrigida: %', v;
  end if;
  raise notice 'ok: depois de uma correção de tipo feita por pessoa, a janela mais curta não duplica a operação e reabre a revisão uma vez';

  -- Nome de parte só com espaço especial ou caractere invisível não vira parte.
  perform banco_central.s10_carga('{"lote":"teste-invisivel","operacoes":[
   {"chave":"ma|quasar|2026-10","familia":"ma","empresa_chave":"quasar","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-22","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Quasar"},{"papel":"compradora","nome":"Sigma"},{"papel":"compradora","nome":" "},{"papel":"compradora","nome":"　"},{"papel":"compradora","nome":"​"},{"papel":"compradora","nome":" "},{"papel":"compradora","nome":"\u000b"},{"papel":"compradora","nome":"\f"},{"papel":"compradora","nome":"  ​\t"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-invisivel/1","url_chave":"exemplo.test/auto/teste-invisivel/1","titulo":"Matéria de teste","publicado_em":"2026-10-22","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|quasar|2026-10"}]}'::jsonb);
  select count(*) into n from banco_central.s10_operacao_partes p join banco_central.s10_operacoes x on x.id = p.operacao_id where x.chave = 'ma|quasar|2026-10';
  select * into o from banco_central.s10_operacoes where chave = 'ma|quasar|2026-10';
  if n <> 2 or o.revisao <> 'nao_precisa' or o.revisao_motivo is not null then
    raise exception 'falhou: nome invisível virou parte ou pediu revisão: % partes, % %', n, o.revisao, o.revisao_motivo;
  end if;
  raise notice 'ok: nome de parte só com espaço especial ou caractere invisível não vira parte nem pede revisão';
end $$;

\echo == a matéria que caiu na excluída passa para a operação real
-- Em blocos separados, porque a regra compara a hora em que a matéria entrou com a hora da exclusão.
do $$ begin
  perform banco_central.s10_carga('{"lote":"teste-relig-1","operacoes":[
   {"chave":"investimento|lira|2026-11","familia":"investimento","empresa_chave":"lira","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lira"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/l1","url_chave":"exemplo.test/l1","titulo":"Lira recebe aporte","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lira|2026-11"}]}'::jsonb);
end $$;
do $$ begin
  perform set_config('app.usuario', 'teste', true);
  perform set_config('app.motivo_exclusao', 'falso positivo', true);
  delete from banco_central.s10_operacoes where chave = 'investimento|lira|2026-11';
end $$;
do $$
declare v jsonb; n int;
begin
  -- O coletor ainda lê a matéria do falso positivo e a junta com a série B dita de 19/11: cai na excluída.
  v := banco_central.s10_carga('{"lote":"teste-relig-2","operacoes":[
   {"chave":"investimento|lira|2026-11","familia":"investimento","empresa_chave":"lira","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","revisao_motivo":"tipo inferido diferente do tipo dito","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lira"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/l1","url_chave":"exemplo.test/l1","titulo":"Lira recebe aporte","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lira|2026-11"},
    {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/l2","url_chave":"exemplo.test/l2","titulo":"Lira capta Série B","publicado_em":"2026-11-19","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lira|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('0', '1') then raise exception 'falhou: o lote que junta a matéria do falso positivo devia cair na excluída: %', v; end if;
  select count(*) into n from banco_central.s10_materias m join banco_central.s10_operacoes x on x.id = m.operacao_id
   where m.url_chave in ('exemplo.test/l1', 'exemplo.test/l2') and x.excluido_em is not null;
  if n <> 2 then raise exception 'falhou: as duas matérias deviam estar na excluída, estavam %', n; end if;
end $$;
do $$
declare v jsonb; n int; o record;
begin
  -- A matéria antiga saiu da janela: nasce a operação real, e a matéria de 19/11 vai com ela.
  v := banco_central.s10_carga('{"lote":"teste-relig-3","operacoes":[
   {"chave":"investimento|lira|2026-11","familia":"investimento","empresa_chave":"lira","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-19","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lira"}]}],
   "materias":[{"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/l2","url_chave":"exemplo.test/l2","titulo":"Lira capta Série B","publicado_em":"2026-11-19","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lira|2026-11"}]}'::jsonb);
  if (v->>'operacoes_novas', v->>'operacoes_excluidas') is distinct from ('1', '0') then raise exception 'falhou: a operação real da Lira devia nascer: %', v; end if;
  select * into o from banco_central.v_s10_operacoes where empresa_chave = 'lira';
  if (o.subtipo, o.materias) is distinct from ('serie_b', 1::bigint) then raise exception 'falhou: a operação real devia ter a matéria dela: % com % matérias', o.subtipo, o.materias; end if;
  raise notice 'ok: a matéria que caiu na excluída passa para a operação real quando ela nasce';

  -- A matéria do próprio falso positivo não migra, nem que um lote a mande para a operação viva.
  perform banco_central.s10_carga('{"lote":"teste-relig-4","operacoes":[
   {"chave":"investimento|lira|2026-11","familia":"investimento","empresa_chave":"lira","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-19","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Lira"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/l1","url_chave":"exemplo.test/l1","titulo":"Lira recebe aporte","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|lira|2026-11"}]}'::jsonb);
  select count(*) into n from banco_central.s10_materias m join banco_central.s10_operacoes x on x.id = m.operacao_id
   where m.url_chave = 'exemplo.test/l1' and x.excluido_em is not null;
  if n <> 1 or (select materias from banco_central.v_s10_operacoes where empresa_chave = 'lira') <> 1 then
    raise exception 'falhou: a matéria do falso positivo migrou para a operação viva';
  end if;
  perform set_config('app.motivo_exclusao', '', true);
  raise notice 'ok: a matéria do próprio falso positivo continua na operação excluída';
end $$;

\echo == o que não se vê não vira parte
do $$
declare c int; n int; o record;
begin
  -- Um a um: espaços, controles, os invisíveis que o Unicode manda ignorar e os de formato.
  foreach c in array array[9, 10, 11, 12, 13, 32, 133, 160, 173, 847, 1536, 1564, 1757, 1807, 2274, 4447, 4448, 5760, 6068, 6069,
      6155, 6158, 8192, 8202, 8203, 8204, 8205, 8206, 8207, 8232, 8233, 8234, 8238, 8239, 8287, 8288, 8292, 8298, 8303, 12288,
      12644, 65024, 65039, 65279, 65440, 65529, 113824, 119155, 917505, 917760, 917999] loop
    if banco_central.s10_nome_visivel(chr(c)) <> '' or banco_central.s10_nome_visivel('A' || chr(c) || 'b') <> 'Ab' then
      raise exception 'falhou: o código % devia ser tirado do nome', c;
    end if;
  end loop;
  -- O que se vê fica, em qualquer alfabeto, com a pontuação.
  if banco_central.s10_nome_visivel('São Paulo') <> 'SãoPaulo' or banco_central.s10_nome_visivel('Альфа Групп') <> 'АльфаГрупп'
     or banco_central.s10_nome_visivel('株式会社') <> '株式会社' or banco_central.s10_nome_visivel('A-b.c & d') <> 'A-b.c&d'
     or banco_central.s10_nome_visivel(null) <> '' then
    raise exception 'falhou: s10_nome_visivel tirou o que se vê';
  end if;
  raise notice 'ok: s10_nome_visivel tira espaço, controle e invisível, um a um, e deixa o que se vê';

  -- Na carga: parte cujo nome é só invisível raro (hífen suave, seletor de variação e outros) é ignorada.
  perform banco_central.s10_carga('{"lote":"teste-invisivel-raro","operacoes":[
   {"chave":"ma|rigel|2026-10","familia":"ma","empresa_chave":"rigel","subtipo":"ma_aquisicao","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-10-23","regra_versao":"s10-v1",
    "partes":[{"papel":"comprada","nome":"Rigel"},{"papel":"compradora","nome":"Sigma"},{"papel":"compradora","nome":"­"},{"papel":"compradora","nome":"️"},{"papel":"compradora","nome":"͏"},{"papel":"compradora","nome":"؜"},{"papel":"compradora","nome":"⁪⁯"},{"papel":"compradora","nome":" ­​️ "}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/rg1","url_chave":"exemplo.test/rg1","titulo":"Sigma compra a Rigel","publicado_em":"2026-10-23","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"ma|rigel|2026-10"}]}'::jsonb);
  select count(*) into n from banco_central.s10_operacao_partes p join banco_central.s10_operacoes x on x.id = p.operacao_id where x.chave = 'ma|rigel|2026-10';
  select * into o from banco_central.s10_operacoes where chave = 'ma|rigel|2026-10';
  if n <> 2 or o.revisao <> 'nao_precisa' or o.revisao_motivo is not null then
    raise exception 'falhou: invisível raro virou parte ou pediu revisão: % partes, % %', n, o.revisao, o.revisao_motivo;
  end if;
  raise notice 'ok: nome de parte só com invisível raro não vira parte nem pede revisão';
end $$;

\echo == a guarda vale também para a matéria que vem sem a chave da operação
do $$
declare v jsonb; o record;
begin
  perform banco_central.s10_carga('{"lote":"teste-semchaveop-1","operacoes":[
   {"chave":"investimento|sirio|2026-11","familia":"investimento","empresa_chave":"sirio","subtipo":"serie_a","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Sirio"}]}],
   "materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/si1","url_chave":"exemplo.test/si1","titulo":"Sirio capta Série A","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sirio|2026-11"},
    {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/si2","url_chave":"exemplo.test/si2","titulo":"Sirio e a rodada","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|sirio|2026-11"}]}'::jsonb);
  -- A janela encurtou, o tipo dito mudou, e a matéria veio sem a chave da operação.
  v := banco_central.s10_carga('{"lote":"teste-semchaveop-2","operacoes":[
   {"chave":"investimento|sirio|2026-11","familia":"investimento","empresa_chave":"sirio","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-14","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Sirio"}]}],
   "materias":[{"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/si2","url_chave":"exemplo.test/si2","titulo":"Sirio e a rodada","publicado_em":"2026-11-14","publicado_em_origem":"rss","leitura":"operacao"}]}'::jsonb);
  select count(*), max(materias) into o from banco_central.v_s10_operacoes where empresa_chave = 'sirio';
  if (v->>'operacoes_novas', v->>'operacoes_sem_materia') is distinct from ('0', '0') or o is distinct from (1::bigint, 2::bigint) then
    raise exception 'falhou: matéria sem a chave da operação deixou nascer a duplicata: % | %', v, o;
  end if;
  raise notice 'ok: matéria do lote sem a chave da operação, já ligada à operação viva, também segura a separação';
end $$;

\echo == operação que nasce sem matéria pede revisão, e a função de fechar a revisão
do $$
declare v jsonb; o record; n int; v_lote jsonb; v_id bigint;
begin
  -- Uma operação juntou duas rodadas (as duas matérias ficaram nela) e foi excluída.
  perform banco_central.s10_carga('{"lote":"teste-semmateria-1","operacoes":[
   {"chave":"investimento|tucana|2026-11","familia":"investimento","empresa_chave":"tucana","subtipo":"semente","classificacao_origem":"inferido","inferido_por":"valor","confianca":"media","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Tucana"}]}],
   "materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/tu1","url_chave":"exemplo.test/tu1","titulo":"Tucana recebe aporte","publicado_em":"2026-11-01","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|tucana|2026-11"},
    {"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/tu2","url_chave":"exemplo.test/tu2","titulo":"Tucana capta Série B","publicado_em":"2026-11-19","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|tucana|2026-11"}]}'::jsonb);
  perform set_config('app.usuario', 'teste', true);
  perform set_config('app.motivo_exclusao', 'juntou duas rodadas', true);
  delete from banco_central.s10_operacoes where chave = 'investimento|tucana|2026-11';
  perform set_config('app.motivo_exclusao', '', true);
  -- A rodada seguinte manda a série B. Ela nasce, mas a matéria dela está presa à excluída desde antes da exclusão.
  v_lote := '{"lote":"teste-semmateria-2","operacoes":[
   {"chave":"investimento|tucana|2026-11","familia":"investimento","empresa_chave":"tucana","subtipo":"serie_b","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-19","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Tucana"}]}],
   "materias":[{"fonte":"portal_outro_ficticio","descoberta":"rss","url":"https://exemplo.test/tu2","url_chave":"exemplo.test/tu2","titulo":"Tucana capta Série B","publicado_em":"2026-11-19","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|tucana|2026-11"}]}'::jsonb;
  v := banco_central.s10_carga(v_lote);
  select * into o from banco_central.v_s10_operacoes where empresa_chave = 'tucana';
  if (v->>'operacoes_novas', v->>'operacoes_sem_materia') is distinct from ('1', '1')
     or (o.subtipo, o.materias, o.revisao, o.revisao_motivo) is distinct from ('serie_b', 0::bigint, 'pendente', 'operação sem matéria') then
    raise exception 'falhou: operação que nasce sem matéria devia pedir revisão: % | % % % %', v, o.subtipo, o.materias, o.revisao, o.revisao_motivo;
  end if;
  v_id := o.id;
  -- A mesma carga de novo: não duplica e não conta de novo.
  v := banco_central.s10_carga(v_lote);
  if (v->>'operacoes_novas', v->>'operacoes_sem_materia') is distinct from ('0', '0') or (select count(*) from banco_central.v_s10_operacoes where empresa_chave = 'tucana') <> 1 then
    raise exception 'falhou: a recarga da operação sem matéria duplicou ou contou de novo: %', v;
  end if;
  raise notice 'ok: operação que nasce sem nenhuma matéria pede revisão, e o resumo da carga conta';

  -- Fechar a revisão pela função: muda o estado, não mexe no motivo, e fica registrado quem fechou.
  perform banco_central.s10_fecha_revisao(v_id, 'teste');
  select * into o from banco_central.s10_operacoes where id = v_id;
  if (o.revisao, o.revisao_motivo, o.subtipo, o.atualizado_por) is distinct from ('feita', 'operação sem matéria', 'serie_b', 'teste') then
    raise exception 'falhou: fechar a revisão: % % % %', o.revisao, o.revisao_motivo, o.subtipo, o.atualizado_por;
  end if;
  select count(*) into n from banco_central.auditoria where tabela = 's10_operacoes' and feito_por = 'teste' and operacao = 'UPDATE' and (chave->>'id')::bigint = v_id;
  if n < 1 then raise exception 'falhou: fechar a revisão devia ficar na auditoria, com quem fechou'; end if;
  -- Fechar de novo não grava nada, e a carga seguinte não reabre.
  select count(*) into n from banco_central.auditoria where tabela = 's10_operacoes';
  perform banco_central.s10_fecha_revisao(v_id, 'teste');
  perform banco_central.s10_carga(v_lote);
  if (select revisao from banco_central.s10_operacoes where id = v_id) <> 'feita' or (select count(*) from banco_central.auditoria where tabela = 's10_operacoes') <> n then
    raise exception 'falhou: a revisão fechada pela função foi reaberta ou gravou de novo';
  end if;
  raise notice 'ok: s10_fecha_revisao fecha sem mexer no motivo, fica na auditoria, e a carga seguinte não reabre';

  -- Com o tipo: a pessoa corrige o tipo ao fechar. Sem tipo nenhum, a função recusa.
  perform banco_central.s10_carga('{"lote":"teste-fecha-1","operacoes":[
   {"chave":"investimento|urano|2026-11","familia":"investimento","empresa_chave":"urano","subtipo":null,"classificacao_origem":"sem_base","confianca":"baixa","data_primeira_materia":"2026-11-10","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Urano"}]}],
   "materias":[{"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/ur1","url_chave":"exemplo.test/ur1","titulo":"Urano recebe aporte","publicado_em":"2026-11-10","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|urano|2026-11"}]}'::jsonb);
  select id into v_id from banco_central.s10_operacoes where chave = 'investimento|urano|2026-11';
  begin perform banco_central.s10_fecha_revisao(v_id, 'teste'); raise exception 'falhou: devia recusar fechar operação sem tipo';
  exception when raise_exception then if sqlerrm like 'falhou:%' then raise; end if; end;
  begin perform banco_central.s10_fecha_revisao(v_id, ''); raise exception 'falhou: devia exigir quem reviu';
  exception when raise_exception then if sqlerrm like 'falhou:%' then raise; end if; end;
  begin perform banco_central.s10_fecha_revisao(-1, 'teste', 'serie_a'); raise exception 'falhou: devia recusar operação que não existe';
  exception when raise_exception then if sqlerrm like 'falhou:%' then raise; end if; end;
  -- Com a s10_sinal por cima, a recusa vem com a mensagem própria; sem ela, da restrição de subtipo.
  begin perform banco_central.s10_fecha_revisao(v_id, 'teste', 'tipo_que_nao_existe'); raise exception 'falhou: devia recusar tipo inválido';
  exception when check_violation then null;
            when raise_exception then if sqlerrm like 'falhou:%' then raise; end if; end;
  perform banco_central.s10_fecha_revisao(v_id, 'teste', 'serie_a');
  select * into o from banco_central.s10_operacoes where id = v_id;
  if (o.revisao, o.subtipo) is distinct from ('feita', 'serie_a') then raise exception 'falhou: fechar com o tipo: % %', o.revisao, o.subtipo; end if;
  raise notice 'ok: s10_fecha_revisao aceita o tipo corrigido e recusa operação sem tipo, sem autor, inexistente ou com tipo inválido';
end $$;

\echo == matéria apagada direto vira marcação
do $$
declare n int;
begin
  perform set_config('app.usuario', 'teste', true);
  perform set_config('app.motivo_exclusao', 'matéria errada', true);
  delete from banco_central.s10_materias where url_chave = 'exemplo.test/b';
  perform set_config('app.motivo_exclusao', '', true);
  select count(*) into n from banco_central.s10_materias where url_chave = 'exemplo.test/b' and excluido_em is not null and excluido_por = 'teste' and motivo_exclusao = 'matéria errada';
  if n <> 1 then raise exception 'falhou: a matéria devia ficar marcada'; end if;
  raise notice 'ok: apagar uma matéria direto vira marcação';
end $$;

\echo == restrições recusam dado ruim
do $$ begin
  begin insert into banco_central.s10_materias (fonte,url,url_chave,titulo) values ('noticia','u','k1','t'); raise exception 'falhou: devia recusar fonte'; exception when check_violation then raise notice 'ok: fonte fora do vocabulário do motor recusada'; end;
  begin insert into banco_central.s10_materias (fonte,url,url_chave,titulo,publicado_em) values ('cvm','u','k2','t','2026-11-01'); raise exception 'falhou: devia recusar data sem origem'; exception when check_violation then raise notice 'ok: data sem origem recusada'; end;
  begin perform banco_central.s10_carga('{"operacoes":[]}'::jsonb); raise exception 'falhou: devia exigir lote'; exception when raise_exception then if sqlerrm like 's10_carga: lote%' then raise notice 'ok: carga sem lote recusada'; else raise; end if; end;
  begin perform banco_central.s10_carga('{"lote":"x","operacoes":[{"chave":"investimento|semchave|2026-11","familia":"investimento","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-01","regra_versao":"s10-v1"}]}'::jsonb); raise exception 'falhou: devia exigir empresa_chave';
  exception when raise_exception then if sqlerrm like 's10_carga: operação%' then raise notice 'ok: operação sem a chave da empresa recusada'; else raise; end if; end;
end $$;

\echo == decisão de ICP
do $$
declare v_rivio bigint; v_lumen bigint; v_clara bigint; v_icp text;
begin
  select p.id into v_rivio from banco_central.s10_operacao_partes p where p.nome = 'Rivio';
  select p.id into v_lumen from banco_central.s10_operacao_partes p where p.nome = 'Lumen';
  select p.id into v_clara from banco_central.s10_operacao_partes p where p.nome = 'Clara';
  -- Parte casada com o banco: a decisão também vai para empresas.
  perform banco_central.s10_decide_icp(v_rivio, 'ICP', 'teste', 'porte conferido');
  select e.icp into v_icp from banco_central.empresas e join banco_central.s10_operacao_partes p on p.empresa_id = e.id where p.id = v_rivio;
  if v_icp <> 'sim' then raise exception 'falhou: ICP devia gravar sim em empresas, gravou %', v_icp; end if;
  raise notice 'ok: ICP de parte casada grava em empresas';
  -- Parte sem empresa no banco: a decisão fica só na parte.
  perform banco_central.s10_decide_icp(v_lumen, 'não é ICP', 'teste', 'fora do Brasil');
  perform banco_central.s10_decide_icp(v_clara, 'acompanhar', 'teste', null);
  if (select count(*) from banco_central.v_s10_qualificacao where decisao is not null) <> 3 then raise exception 'falhou: deviam ser 3 decisões'; end if;
  if not exists (select 1 from banco_central.v_s10_qualificacao where parte_id = v_lumen and proposta = 'sem porte' and decisao = 'não é ICP' and observacao = 'fora do Brasil' and icp_decisao_por = 'teste') then
    raise exception 'falhou: a fila não mostra a decisão da Lumen';
  end if;
  raise notice 'ok: decisão de parte sem empresa fica na parte e aparece na fila';
  begin perform banco_central.s10_decide_icp(v_lumen, 'exceção', 'teste'); raise exception 'falhou: devia recusar a decisão';
  exception when raise_exception then if sqlerrm like 's10_decide_icp: decisão inválida%' then raise notice 'ok: decisão fora do vocabulário recusada'; else raise; end if; end;
  begin perform banco_central.s10_decide_icp(-1, 'ICP', 'teste'); raise exception 'falhou: devia acusar parte inexistente';
  exception when raise_exception then if sqlerrm like 's10_decide_icp: parte%' then raise notice 'ok: parte inexistente acusada'; else raise; end if; end;
end $$;

\echo == confirmar ou recusar a empresa candidata
do $$
declare v_trilha bigint; v_cand bigint; v_clara bigint; v_icp text;
begin
  select p.id, p.empresa_candidata_id into v_trilha, v_cand from banco_central.s10_operacao_partes p where p.nome = 'Trilha';
  -- A decisão de ICP veio antes do casamento: ao confirmar a empresa, ela passa a valer no banco.
  perform banco_central.s10_decide_icp(v_trilha, 'não é ICP', 'teste', 'acima de 1.000 funcionários');
  perform banco_central.s10_confirma_empresa(v_trilha, v_cand, 'teste');
  if not exists (select 1 from banco_central.s10_operacao_partes where id = v_trilha and casamento = 'confirmado' and empresa_id = v_cand and empresa_candidata_id is null) then
    raise exception 'falhou: a candidata confirmada devia virar a empresa da parte';
  end if;
  select icp into v_icp from banco_central.empresas where id = v_cand;
  if v_icp is null or v_icp = 'sem_dado' or v_icp = 'sim' then raise exception 'falhou: a decisão devia ter ido para a empresa confirmada, ficou %', v_icp; end if;
  raise notice 'ok: confirmar a candidata liga a parte e leva a decisão de ICP para a empresa';
  -- A carga não desfaz o que uma pessoa confirmou.
  perform banco_central.s10_carga('{"lote":"teste-confirma","operacoes":[
   {"chave":"investimento|trilha|2026-11","familia":"investimento","empresa_chave":"trilha","subtipo":"serie_c_mais","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-16","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Trilha"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-confirma/1","url_chave":"exemplo.test/auto/teste-confirma/1","titulo":"Matéria de teste","publicado_em":"2026-11-16","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"investimento|trilha|2026-11"}]}'::jsonb);
  if (select casamento from banco_central.s10_operacao_partes where id = v_trilha) <> 'confirmado' then raise exception 'falhou: a carga desfez o casamento confirmado'; end if;
  select p.id into v_clara from banco_central.s10_operacao_partes p where p.nome = 'Clara';
  perform banco_central.s10_confirma_empresa(v_clara, null, 'teste');
  if not exists (select 1 from banco_central.s10_operacao_partes where id = v_clara and casamento = 'recusado' and empresa_id is null) then
    raise exception 'falhou: recusar a candidata devia marcar recusado';
  end if;
  raise notice 'ok: recusar a candidata marca recusado, e a carga não desfaz a decisão de uma pessoa';
  begin perform banco_central.s10_confirma_empresa(v_clara, -1, 'teste'); raise exception 'falhou: devia acusar empresa inexistente';
  exception when raise_exception then if sqlerrm like 's10_confirma_empresa: empresa%' then raise notice 'ok: empresa inexistente acusada'; else raise; end if; end;
end $$;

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
  if n <> 3 then raise exception 'falhou: as três partes deviam continuar, eram %', n; end if;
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
do $$
declare v jsonb;
begin
  -- O coletor entra pelo esquema dele, e só por ele.
  v := s10_coletor.carga('{"lote":"teste-papel","operacoes":[{"chave":"divida|norte|2026-11","familia":"divida","empresa_chave":"norte","subtipo":"divida","classificacao_origem":"dito","confianca":"alta","data_primeira_materia":"2026-11-12","regra_versao":"s10-v1","partes":[{"papel":"captou","nome":"Norte","cnpj":"00.000.000/0001-00"}]}],"materias":[
    {"fonte":"portal_gazeta_ficticia","descoberta":"rss","url":"https://exemplo.test/auto/teste-papel/1","url_chave":"exemplo.test/auto/teste-papel/1","titulo":"Matéria de teste","publicado_em":"2026-11-12","publicado_em_origem":"rss","leitura":"operacao","operacao_chave":"divida|norte|2026-11"}]}'::jsonb);
  if v->>'operacoes_novas' <> '1' then raise exception 'falhou: o papel devia conseguir gravar pela função dele'; end if;
  raise notice 'ok: o papel grava pela função do esquema s10_coletor';
  begin perform banco_central.s10_carga('{"lote":"x"}'::jsonb); raise exception 'falhou: devia negar a função do banco_central'; exception when insufficient_privilege then raise notice 'ok: papel não executa a carga direto no banco_central'; end;
  begin perform banco_central.s10_decide_icp(1, 'ICP', 'x'); raise exception 'falhou: devia negar a decisão'; exception when insufficient_privilege then raise notice 'ok: papel não decide ICP'; end;
  begin perform banco_central.s10_confirma_empresa(1, 1, 'x'); raise exception 'falhou: devia negar a confirmação'; exception when insufficient_privilege then raise notice 'ok: papel não confirma empresa'; end;
  begin perform banco_central.s10_fecha_revisao(1, 'x'); raise exception 'falhou: devia negar fechar a revisão'; exception when insufficient_privilege then raise notice 'ok: papel não fecha revisão'; end;
  begin perform count(*) from banco_central.pessoas; raise exception 'falhou: devia negar pessoas'; exception when insufficient_privilege then raise notice 'ok: papel não lê pessoas'; end;
  begin perform count(*) from banco_central.s10_operacoes; raise exception 'falhou: devia negar s10_operacoes'; exception when insufficient_privilege then raise notice 'ok: papel não lê s10_operacoes'; end;
  begin perform count(*) from banco_central.v_s10_qualificacao; raise exception 'falhou: devia negar a visão'; exception when insufficient_privilege then raise notice 'ok: papel não lê a visão'; end;
  begin perform count(*) from banco_central.cargas; raise exception 'falhou: devia negar cargas'; exception when insufficient_privilege then raise notice 'ok: papel não lê cargas'; end;
  begin perform count(*) from banco_central.auditoria; raise exception 'falhou: devia negar auditoria'; exception when insufficient_privilege then raise notice 'ok: papel não lê auditoria'; end;
end $$;
reset role;

-- Função criada depois no banco_central, sem revoke: o papel não a executa, porque não tem uso do esquema.
create function banco_central.funcao_futura_sem_revoke() returns int language sql security definer as 'select 1';
set role s10_captura;
do $$ begin
  begin perform banco_central.funcao_futura_sem_revoke(); raise exception 'falhou: devia negar a função nova';
  exception when insufficient_privilege then raise notice 'ok: papel não executa função nova do banco_central, mesmo sem revoke'; end;
end $$;
reset role;
drop function banco_central.funcao_futura_sem_revoke();

do $$ begin
  if (select criado_por from banco_central.s10_operacoes where chave = 'divida|norte|2026-11') <> 'coletor_s10' then
    raise exception 'falhou: a carga pelo papel devia gravar o autor fixo';
  end if;
  raise notice 'ok: a carga pelo papel grava como coletor_s10';
end $$;
