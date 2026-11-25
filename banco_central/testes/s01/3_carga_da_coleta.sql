\set ON_ERROR_STOP on
-- Coleta inventada: nenhuma pessoa ou empresa real. Roda sobre a cadeia real de
-- migrações (ver LEIA-ME.md). Toda data é relativa a hoje, para o teste não
-- vencer com o calendário (item 15 da revisão do PR 24).
insert into banco_central.empresas (chave, chave_fraca, nome, linkedin_url, icp, porte_faixa, setor) values
 ('linkedin:empresa-pool', false, 'Empresa Pool', 'https://www.linkedin.com/company/empresa-pool', 'sim', '51-200', 'Tecnologia e software'),
 -- item 8: página que começa igual à de outra empresa, e homônima com outra página
 ('linkedin:atlas-logistica', false, 'Atlas Logística', 'https://www.linkedin.com/company/atlas-logistica', 'sim', '51-200', null),
 ('linkedin:homonima-do-pool', false, 'Homônima', 'https://www.linkedin.com/company/homonima-do-pool', 'sim', '51-200', null),
 ('nome:sem pagina', true, 'Sem Página', null, 'sim', '51-200', null);
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, fontes, opt_out, excluido_motivo) values
 ('linkedin:pessoa-conhecida', 'Pessoa Conhecida', 'Gerente de Marketing', null, array['apollo'], false, null),
 ('linkedin:pessoa-opt-out', 'Pessoa Opt Out', 'Gerente de Marketing', null, array['apollo'], true, null),
 ('linkedin:pessoa-excluida', 'Pessoa Excluída', 'Gerente de Marketing', null, array['apollo'], false, 'pedido de exclusão');
insert into banco_central.cargas (tipo) values ('motor_sinais');

create function pg_temp.mes(d date) returns text language sql as $$ select to_char(d, 'MM/YYYY') $$;

do $$
declare
  hoje text := to_char(current_date, 'DD/MM/YYYY');
  -- o mês de 40 dias atrás: o dia 1 dele fica entre 40 e 70 dias atrás, dentro da janela
  mes_a text := pg_temp.mes(current_date - 40);
  dia_post text := to_char(current_date - 35, 'DD/MM/YYYY');
  hdr jsonb := jsonb_build_array('lido_em','origem','empresa_id','empresa','empresa_linkedin','porte_lido','setor_lido','fora_do_porte','pessoa','pessoa_link','cargo_novo','inicio_no_cargo','precisao','cargo_anterior','empresa_anterior','setor_empresa_anterior','tipo_troca','tem_superior','primeira_lideranca','trecho','post_link','post_data','abriu_perfil','observacao','lista_do_sales_navigator','grau','pessoa_link_sales_navigator');
  p jsonb;
  r jsonb; r2 jsonb; r3 jsonb; v record; n1 int; n2 int; v_id bigint;
begin
  p := jsonb_build_array(hdr,
    -- 1. conta do pool, pessoa já no banco, veio de fora do mesmo setor
    jsonb_build_array(hoje,'pool_busca_a',(select id::text from banco_central.empresas where chave='linkedin:empresa-pool'),'Empresa Pool','https://www.linkedin.com/company/empresa-pool','51-200','Tecnologia e software','','Pessoa Conhecida','https://www.linkedin.com/in/pessoa-conhecida','Diretora de Marketing',mes_a,'mes','Gerente de Marketing','Outra Empresa','Tecnologia e software','externa','nao','nao','Diretora de Marketing · Empresa Pool','','','','','','2',''),
    -- 2. busca salva, empresa nova na faixa, com post confirmando a data
    jsonb_build_array(hoje,'busca_salva','','Startup Nova','https://www.linkedin.com/company/startup-nova/','201 a 500','Serviços financeiros','','Pessoa Dois','https://www.linkedin.com/sales/lead/ABC123,NAME_SEARCH,xyz','CMO',mes_a,'mes','Head de Marketing','Startup Nova','','promocao','nao','nao sei','CMO · Startup Nova','https://www.linkedin.com/posts/exemplo',dia_post,'','texto livre que não pode ficar em dados','CMO - Mudança de cargo','1',''),
    -- 3. busca salva, empresa pequena (fora da faixa): capta mesmo assim
    jsonb_build_array(hoje,'busca_salva','','Startup Pequena','','11-50','Tecnologia','sim','Pessoa Tres','https://www.linkedin.com/in/pessoa-tres','Head de Marketing',mes_a,'mes','','','','externa','nao sei','sim','Head de Marketing · Startup Pequena','','','','','','',''),
    -- 4. alerta, empresa sem porte lido, data estimada
    jsonb_build_array(hoje,'alerta','','Grupo Sem Porte','','sem dado','','','Pessoa Quatro','https://www.linkedin.com/in/pessoa-quatro','VP de Marketing',mes_a,'estimada','','','','lateral','','','Alerta: mudou de cargo há 1 mês','','','','','','',''),
    -- 5. linha incompleta (sem trecho), 6. data ilegível e 7. cargo fora da regra: nada é gravado
    jsonb_build_array(hoje,'busca_salva','','Empresa X','','51-200','','','Pessoa Cinco','https://www.linkedin.com/in/pessoa-cinco','Diretor de Marketing',mes_a,'mes','','','','','','','','','','','','','',''),
    jsonb_build_array(hoje,'busca_salva','','Empresa Y','','51-200','','','Pessoa Seis','https://www.linkedin.com/in/pessoa-seis','Diretor de Marketing','há pouco tempo','estimada','','','','','','','Diretor de Marketing · Empresa Y','','','','','','',''),
    jsonb_build_array(hoje,'busca_salva','','Empresa Z','','51-200','','','Pessoa Sete','https://www.linkedin.com/in/pessoa-sete','Analista de Marketing',mes_a,'mes','','','','','','','Analista de Marketing · Empresa Z','','','','','','',''),
    -- 8. só a empresa, fora do porte, sem pessoa (formato antigo): não vira sinal
    jsonb_build_array(hoje,'busca_salva','','Empresa Gigante','','10.001+','','sim','','','','','','','','','','','','','','','','','','',''),
    -- 9. busca salva sem data de início: o mês sai do "2 meses no cargo"
    jsonb_build_array(hoje,'busca_salva','','Empresa Estimada','','sem dado','','','Pessoa Nove','https://www.linkedin.com/sales/lead/NOVE9,NAME_SEARCH,abc','Head de Marketing','','estimada','','','','externa','nao sei','nao sei','Head de Marketing · Empresa Estimada · 2 meses no cargo · 2 meses na empresa · Contratação recente','','','','','','3',''),
    -- 10. post sem link e sem data legível: confirma a troca, sem mudar a data
    jsonb_build_array(hoje,'lista','','Empresa do Post','','182 funcionários','','','Pessoa Dez','https://www.linkedin.com/in/pessoa-dez','Diretor de Comunicação',mes_a,'mes','','','','externa','nao sei','nao sei','Diretor de Comunicação na empresa Empresa do Post','','há 2 semanas','','','CMO - Mudança de cargo','2',''),
    -- 11 e 12. pessoa com opt-out e pessoa com pedido de exclusão: a linha é pulada inteira (item 9)
    jsonb_build_array(hoje,'lista','','Empresa do Opt Out','','51-200','','','Pessoa Opt Out','https://www.linkedin.com/in/pessoa-opt-out','Diretora de Marketing',mes_a,'mes','','','','externa','','','Diretora de Marketing · Empresa do Opt Out','','','','','','',''),
    jsonb_build_array(hoje,'lista','','Empresa da Excluída','','51-200','','','Pessoa Excluída','https://www.linkedin.com/in/pessoa-excluida','Diretora de Marketing',mes_a,'mes','','','','externa','','','Diretora de Marketing · Empresa da Excluída','','','','','','',''),
    -- 13. página "atlas" não é "atlas-logistica" (item 8): empresa nova, fora do pool
    jsonb_build_array(hoje,'busca_salva','','Atlas','https://www.linkedin.com/company/atlas','11-50','','sim','Pessoa Treze','https://www.linkedin.com/in/pessoa-treze','CMO',mes_a,'mes','','','','externa','','','CMO · Atlas','','','','','','',''),
    -- 14. homônima com outra página do mesmo tipo: não casa pelo nome (item 8)
    jsonb_build_array(hoje,'busca_salva','','Homônima','https://www.linkedin.com/company/homonima-estrangeira','10.001+','','sim','Pessoa Catorze','https://www.linkedin.com/in/pessoa-catorze','CMO',mes_a,'mes','','','','externa','','','CMO · Homônima','','','','','','',''),
    -- 15. casa pelo nome (a do banco não tem página): o sinal vai marcado, e a página não é gravada
    jsonb_build_array(hoje,'busca_salva','','sem página','https://www.linkedin.com/company/987654','51-200','','','Pessoa Quinze','https://www.linkedin.com/in/pessoa-quinze','CMO',mes_a,'mes','','','','externa','','','CMO · Sem Página','','','','','','','')
  );
  r := banco_central.s01_carga_coleta(p, (select max(id) from banco_central.cargas), 'teste');
  raise notice 'RESUMO: %', r;
  assert (r->>'linhas')::int = 15 and (r->>'incompletas')::int = 2 and (r->>'sem_data_legivel')::int = 1, 'contagem de linhas';
  assert (r->>'cargo_fora_da_regra')::int = 1 and (r->>'puladas_por_pedido')::int = 2 and (r->>'datas_estimadas')::int = 1, 'linhas puladas e datas estimadas';
  assert (r->>'sinais_novos')::int = 9, 'sinais novos: ' || (r->>'sinais_novos');
  assert (r->>'posts_confirmando_data')::int = 1 and (r->>'posts_confirmando_a_troca')::int = 1, 'posts';
  assert (r->>'empresas_criadas')::int = 7 and (r->>'empresas_casadas_pelo_nome')::int = 1, 'empresas: ' || (r->>'empresas_criadas') || ' ' || (r->>'empresas_casadas_pelo_nome');
  assert (r->>'pessoas_criadas')::int = 8, 'pessoas criadas: ' || (r->>'pessoas_criadas');
  assert (r->>'sinais_em_acompanhar')::int = 7, 'em acompanhar: ' || (r->>'sinais_em_acompanhar');

  -- cargo fora da regra, opt-out e pedido de exclusão: nada gravado (itens 7 e 9)
  assert (select count(*) from banco_central.empresas where nome in ('Empresa Z', 'Empresa do Opt Out', 'Empresa da Excluída', 'Empresa X', 'Empresa Y')) = 0, 'linha pulada não cria empresa';
  assert (select count(*) from banco_central.pessoas where nome = 'Pessoa Sete') = 0;
  assert (select cargo = 'Gerente de Marketing' and empresa_id is null from banco_central.pessoas where chave = 'linkedin:pessoa-opt-out'), 'opt-out: cargo e empresa não mudam';
  assert (select cargo = 'Gerente de Marketing' and empresa_id is null from banco_central.pessoas where chave = 'linkedin:pessoa-excluida'), 'pedido de exclusão: cargo e empresa não mudam';
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.chave in ('linkedin:pessoa-opt-out', 'linkedin:pessoa-excluida')) = 0;
  assert (select count(*) from banco_central.vinculos vv join banco_central.pessoas pe on pe.id = vv.pessoa_id where pe.chave in ('linkedin:pessoa-opt-out', 'linkedin:pessoa-excluida')) = 0;
  assert (select count(*) from banco_central.registros_fonte where id_na_fonte in ('linkedin:pessoa-opt-out', 'linkedin:pessoa-excluida')) = 0;

  -- pessoa conhecida: cargo e empresa atualizados, vínculo novo, subtipo, universo e como a empresa foi casada
  select pe.cargo, pe.empresa_id, s.subtipo, s.situacao, s.detalhes, s.carga_id, s.criado_por into v
    from banco_central.pessoas pe join banco_central.sinais s on s.pessoa_id = pe.id where pe.chave = 'linkedin:pessoa-conhecida';
  assert v.cargo = 'Diretora de Marketing' and v.subtipo = 'mesmo_setor' and v.situacao = 'novo' and v.detalhes->>'universo' = 'pool'
     and v.detalhes->>'tem_superior' = 'false' and v.detalhes->>'empresa_casada_por' = 'id' and v.detalhes->>'grau_ceo' = '2'
     and v.carga_id is not null and v.criado_por = 'teste', 'sinal da pessoa conhecida';
  assert (select count(*) from banco_central.vinculos vv join banco_central.pessoas pe on pe.id=vv.pessoa_id where pe.chave='linkedin:pessoa-conhecida' and vv.atual) = 1;

  -- promoção com post: data do post, chave salesnav, confiança alta, empresa nova sem ICP
  select s.data, s.subtipo, s.confianca, s.fonte, s.situacao, e.icp, e.porte_faixa, pe.chave, pe.id as pessoa_id into v
    from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id join banco_central.empresas e on e.id = s.empresa_id where pe.nome = 'Pessoa Dois';
  assert v.data = current_date - 35 and v.subtipo = 'promovida_de_dentro' and v.confianca = 'alta' and v.fonte = 'linkedin_post'
     and v.situacao = 'acompanhar' and v.icp is null and v.porte_faixa = '201-500' and v.chave = 'salesnav:ABC123', 'promoção com post';
  v_id := v.pessoa_id;

  -- sem data de início: o mês estimado pelo "2 meses no cargo", confiança baixa
  select s.data, s.confianca, s.classificacao_origem, s.detalhes into v
    from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.nome = 'Pessoa Nove';
  assert v.data = (date_trunc('month', current_date) - interval '1 month')::date and v.confianca = 'baixa'
     and v.classificacao_origem = 'inferido' and v.detalhes->>'fonte_da_data' = 'estimada', 'data estimada: ' || v.data;

  -- post sem data legível: confirma a troca (duas fontes, confiança alta) e não mexe na data (item 12)
  select s.data, s.confianca, s.fonte, s.fontes_extra into v
    from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.nome = 'Pessoa Dez';
  assert v.confianca = 'alta' and v.fonte = 'cowork_sales_navigator' and v.fontes_extra = array['linkedin_post']
     and v.data = banco_central.s01_data_inicio(mes_a), 'post sem data confirma a troca';
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.nome = 'Pessoa Dez') = 1, 'o post não cria outro sinal';

  -- item 8: página exata, homônima e casamento pelo nome
  assert (select e.chave = 'linkedin:atlas' and e.icp is null from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id join banco_central.empresas e on e.id = s.empresa_id where pe.nome = 'Pessoa Treze'), '"atlas" não pode casar com "atlas-logistica"';
  assert (select e.chave = 'linkedin:homonima-estrangeira' from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id join banco_central.empresas e on e.id = s.empresa_id where pe.nome = 'Pessoa Catorze'), 'homônima com outra página não casa pelo nome';
  assert (select linkedin_url = 'https://www.linkedin.com/company/homonima-do-pool' from banco_central.empresas where chave = 'linkedin:homonima-do-pool'), 'a página da empresa do pool não muda';
  assert (select e.chave = 'nome:sem pagina' and e.linkedin_url is null and s.detalhes->>'empresa_casada_por' = 'nome'
            from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id join banco_central.empresas e on e.id = s.empresa_id where pe.nome = 'Pessoa Quinze'), 'casamento pelo nome: sinal marcado e página não gravada';

  -- item 13: post_link e observacao ficam fora de dados
  assert (select count(*) from banco_central.registros_fonte where fonte = 'cowork_sales_navigator' and (dados ? 'post_link' or dados ? 'observacao' or dados ? 'pessoa' or dados ? 'pessoa_link')) = 0, 'dado pessoal em registros_fonte.dados';

  -- classificação: sete empresas esperando, com a proposta certa
  assert (select count(*) from banco_central.v_s01_classificacao_icp) = 7, 'classificação: ' || (select count(*) from banco_central.v_s01_classificacao_icp);
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Startup Nova') = 'ICP';
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Startup Pequena') = 'fora da faixa';
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Grupo Sem Porte') = 'sem porte';

  -- decisão do growth: ICP devolve o sinal à regra; não é ICP grava o motivo pelo porte
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Startup Nova'), 'ICP', 'growth') = 'sim';
  assert (select s.situacao from banco_central.sinais s join banco_central.empresas e on e.id=s.empresa_id where e.nome='Startup Nova') = 'novo';
  -- a pessoa entrou só pelo endereço do Sales Navigator: mesmo com a empresa confirmada, fica fora
  -- da fila até o perfil público ser lido, e o rascunho dela não pode ser aprovado
  assert (select not elegivel and motivo_fora = 'sem_perfil_publico_lido' and pontua from banco_central.v_s01_avaliacao a join banco_central.empresas e on e.id=a.empresa_id where e.nome='Startup Nova'), 'sem perfil público lido, fora da fila';
  assert (select banco_central.sinal_bloqueio(a.sinal_id) = 'fora da regra do S01: sem_perfil_publico_lido' from banco_central.v_s01_avaliacao a join banco_central.empresas e on e.id=a.empresa_id where e.nome='Startup Nova');
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Startup Pequena'), 'não é ICP', 'growth') = 'nao_ate_50';
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Grupo Sem Porte'), 'não é ICP', 'growth', 'fora do Brasil') = 'nao_fora_do_alvo';
  assert (select count(*) from banco_central.v_s01_classificacao_icp) = 4;

  -- rodar de novo não duplica nada, nem registros_fonte (item 11)
  select count(*) into n1 from banco_central.registros_fonte where fonte = 'cowork_sales_navigator';
  r2 := banco_central.s01_carga_coleta(p, null, 'teste');
  select count(*) into n2 from banco_central.registros_fonte where fonte = 'cowork_sales_navigator';
  assert (r2->>'sinais_novos')::int = 0 and (r2->>'empresas_criadas')::int = 0 and (r2->>'pessoas_criadas')::int = 0, 'segunda carga: '||r2::text;
  assert n1 = 9 and n2 = n1, 'registros_fonte: ' || n1 || ' e depois ' || n2;
  assert (select count(*) from banco_central.sinais where codigo_sinal = 'S01') = 9;
  assert (select count(*) from banco_central.sinal_evidencias) = 11, 'evidências: ' || (select count(*) from banco_central.sinal_evidencias);
  assert (select count(*) from banco_central.sinais where codigo_sinal = 'S01' and detalhes->>'empresa_casada_por' = 'criada') = 7, 'a recarga não troca a marca de como a empresa foi casada';
  -- a decisão do growth não é desfeita pela segunda carga
  assert (select icp from banco_central.empresas where nome = 'Startup Nova') = 'sim';
  assert (select s.situacao from banco_central.sinais s join banco_central.empresas e on e.id=s.empresa_id where e.nome='Startup Nova') = 'novo';

  -- o Cowork achou o perfil público de quem entrou pelo Sales Navigator: a chave troca na mesma pessoa
  r3 := banco_central.s01_carga_coleta(jsonb_build_array(hdr,
    jsonb_build_array(hoje,'busca_salva','','Startup Nova','https://www.linkedin.com/company/startup-nova/','201 a 500','','','Pessoa Dois','https://www.linkedin.com/in/pessoa-dois/','CMO',mes_a,'mes','Head de Marketing','Startup Nova','','promocao','nao','nao sei','CMO · Startup Nova','','','sim','','','1','https://www.linkedin.com/sales/lead/ABC123,NAME_SEARCH,xyz')), null, 'teste');
  assert (r3->>'chaves_trocadas')::int = 1 and (r3->>'pessoas_criadas')::int = 0 and (r3->>'sinais_novos')::int = 0, 'troca de chave: ' || r3::text;
  assert (select id = v_id and linkedin_url = 'https://www.linkedin.com/in/pessoa-dois' from banco_central.pessoas where chave = 'linkedin:pessoa-dois'), 'a mesma pessoa, com a chave do perfil público';
  assert (select count(*) from banco_central.pessoas where chave = 'salesnav:ABC123') = 0;
  assert (select elegivel from banco_central.v_s01_avaliacao where pessoa_id = v_id), 'com o perfil público lido, a pessoa entra na fila';
  assert (select count(*) from banco_central.sinais where pessoa_id = v_id and codigo_sinal = 'S01' and excluido_em is null) = 1;

  -- a mesma pessoa em dois registros (perfil público e Sales Navigator): a leitura vai para o do perfil
  -- público, o sinal do outro passa para ele e o par volta no resumo para o repositório juntar
  insert into banco_central.pessoas (chave, nome, cargo, fontes) values ('linkedin:pessoa-nove', 'Pessoa Nove', 'Analista', array['apollo']);
  r3 := banco_central.s01_carga_coleta(jsonb_build_array(hdr,
    jsonb_build_array(hoje,'busca_salva','','Empresa Estimada','','sem dado','','','Pessoa Nove','https://www.linkedin.com/in/pessoa-nove','Head de Marketing',pg_temp.mes((date_trunc('month', current_date) - interval '1 month')::date),'mes','','','','externa','nao sei','nao sei','Head de Marketing na empresa Empresa Estimada','','','sim','','','3','https://www.linkedin.com/sales/lead/NOVE9,NAME_SEARCH,abc')), null, 'teste');
  assert jsonb_array_length(r3->'pessoas_em_dobro') = 1 and (r3->>'sinais_novos')::int = 0, 'pessoa em dobro: ' || r3::text;
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id
           where pe.chave = 'linkedin:pessoa-nove' and s.codigo_sinal = 'S01' and s.excluido_em is null and s.detalhes->>'fonte_da_data' = 'periodo_do_cargo') = 1, 'o sinal passou para o registro do perfil público';
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id
           where pe.chave = 'salesnav:NOVE9' and s.excluido_em is null) = 0;

  -- opt-out reconhecido quando o perfil público aparece: a pessoa tinha entrado só pelo Sales Navigator
  r3 := banco_central.s01_carga_coleta(jsonb_build_array(hdr,
    jsonb_build_array(hoje,'busca_s01','','Empresa Bloq','','182 funcionários','','','Pessoa Bloqueada','https://www.linkedin.com/sales/lead/BLOQ1,NAME_SEARCH,abc','CMO',mes_a,'mes','','','','externa','','','CMO na empresa Empresa Bloq','','','','','','2','')), null, 'teste');
  assert (r3->>'sinais_novos')::int = 1 and (r3->>'pessoas_criadas')::int = 1;
  insert into banco_central.pessoas (chave, nome, cargo, fontes, opt_out) values ('linkedin:pessoa-bloqueada', 'Pessoa Bloqueada', 'Diretora', array['apollo'], true);
  r3 := banco_central.s01_carga_coleta(jsonb_build_array(hdr,
    jsonb_build_array(hoje,'busca_s01','','Empresa Bloq','','182 funcionários','','','Pessoa Bloqueada','https://www.linkedin.com/in/pessoa-bloqueada','CMO',mes_a,'mes','','','','externa','','','CMO na empresa Empresa Bloq','','','sim','','','2','https://www.linkedin.com/sales/lead/BLOQ1,NAME_SEARCH,abc')), null, 'teste');
  assert (r3->>'puladas_por_pedido')::int = 1 and (r3->>'sinais_novos')::int = 0, 'opt-out reconhecido: ' || r3::text;
  assert (select opt_out from banco_central.pessoas where chave = 'salesnav:BLOQ1'), 'o registro do Sales Navigator ganha a marca de opt-out';
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.chave = 'salesnav:BLOQ1' and s.excluido_em is null) = 0, 'o sinal de quem pediu opt-out sai';
  assert (select count(*) from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.chave = 'linkedin:pessoa-bloqueada') = 0;

  -- leitura de porte e de data
  assert banco_central.s01_porte_faixa('Mais de 10.001') = '10001+' and banco_central.s01_porte_faixa('1.001-5.000') = '1001-5000'
     and banco_central.s01_porte_faixa('2-10') = '1-50' and banco_central.s01_porte_faixa('sem dado') is null;
  -- como o Sales Navigator escreve os números grandes (erro da primeira carga: "1,5 mil" virou 15)
  assert banco_central.s01_porte_faixa('1,5 mil funcionários') = '1001-5000' and banco_central.s01_porte_faixa('5,5 mil funcionários') = '5001-10000'
     -- "1 mil" é arredondado para baixo pelo Sales Navigator: desde a migração 7 (MOT-294) fica acima de mil
     and banco_central.s01_porte_faixa('1 mil funcionários') = '1001-5000' and banco_central.s01_porte_faixa('2.5 mil funcionários') = '1001-5000'
     and banco_central.s01_porte_faixa('12 mil funcionários') = '10001+' and banco_central.s01_porte_faixa('+ de 10.000') = '10001+'
     and banco_central.s01_porte_faixa('182 funcionários') = '51-200' and banco_central.s01_porte_faixa('999 funcionários') = '501-1000'
     and banco_central.s01_porte_faixa('7 funcionários') = '1-50' and banco_central.s01_porte_faixa('201 a 500') = '201-500'
     and banco_central.s01_porte_faixa('10.001+') = '10001+' and banco_central.s01_porte_faixa('11-50') = '1-50', 'leitura do porte em mil';
  assert banco_central.s01_data_inicio('out de 2026') = date '2026-10-01' and banco_central.s01_data_inicio('Sep 2026') = date '2026-09-01'
     and banco_central.s01_data_inicio('2026-11') = date '2026-11-01' and banco_central.s01_data_inicio('05/09/2026') = date '2026-09-05'
     and banco_central.s01_data_inicio('há 2 meses') is null and banco_central.s01_data_inicio('13/2026') is null;
  -- "N meses no cargo": o LinkedIn conta o mês de início e o mês da leitura
  assert banco_central.s01_data_estimada('Head · Empresa · 3 meses no cargo · 3 meses na empresa', '24/11/2026 19:20') = date '2026-09-01'
     and banco_central.s01_data_estimada('Head · Empresa · 1 mês no cargo', '24/11/2026') = date '2026-11-01'
     and banco_central.s01_data_estimada('Head · Empresa · 1 ano 2 meses no cargo', '24/11/2026') = date '2025-10-01'
     and banco_central.s01_data_estimada('Head · Empresa · 2 meses na empresa', '24/11/2026') is null, 'data estimada pelo tempo no cargo';
  raise notice 'CARGA DA COLETA: todos os casos passaram';
end $$;
