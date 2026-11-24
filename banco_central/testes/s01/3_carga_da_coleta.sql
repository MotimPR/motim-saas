\set ON_ERROR_STOP on
-- Coleta inventada: nenhuma pessoa ou empresa real.
insert into banco_central.empresas (chave, chave_fraca, nome, linkedin_url, icp, porte_faixa, setor) values
 ('linkedin:empresa-pool', false, 'Empresa Pool', 'https://www.linkedin.com/company/empresa-pool', 'sim', '51-200', 'Tecnologia e software');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, fontes)
 select 'linkedin:pessoa-conhecida', 'Pessoa Conhecida', 'Gerente de Marketing', null, array['apollo'];
insert into banco_central.cargas (tipo) values ('manual');

do $$
declare
  p jsonb := jsonb_build_array(
    jsonb_build_array('lido_em','origem','empresa_id','empresa','empresa_linkedin','porte_lido','setor_lido','fora_do_porte','pessoa','pessoa_link','cargo_novo','inicio_no_cargo','precisao','cargo_anterior','empresa_anterior','setor_empresa_anterior','tipo_troca','tem_superior','primeira_lideranca','trecho','post_link','post_data','abriu_perfil','observacao'),
    -- 1. conta do pool, pessoa já no banco, veio de fora do mesmo setor
    jsonb_build_array('24/11/2026','pool_busca_a',(select id::text from banco_central.empresas where chave='linkedin:empresa-pool'),'Empresa Pool','https://www.linkedin.com/company/empresa-pool','51-200','Tecnologia e software','','Pessoa Conhecida','https://www.linkedin.com/in/pessoa-conhecida','Diretora de Marketing','out/2026','mes','Gerente de Marketing','Outra Empresa','Tecnologia e software','externa','nao','nao','Diretora de Marketing · Empresa Pool · out de 2026 até o momento','','','',''),
    -- 2. busca salva, empresa nova na faixa, com post confirmando a data
    jsonb_build_array('24/11/2026','busca_salva','','Startup Nova','https://www.linkedin.com/company/startup-nova/','201 a 500','Serviços financeiros','','Pessoa Dois','https://www.linkedin.com/sales/lead/ABC123,NAME_SEARCH,xyz','CMO','set de 2026','mes','Head de Marketing','Startup Nova','','promocao','nao','nao sei','CMO · Startup Nova · set de 2026 até o momento','https://www.linkedin.com/posts/exemplo','05/09/2026','',''),
    -- 3. busca salva, empresa pequena (fora da faixa): capta mesmo assim
    jsonb_build_array('24/11/2026','busca_salva','','Startup Pequena','','11-50','Tecnologia','sim','Pessoa Tres','https://www.linkedin.com/in/pessoa-tres','Head de Marketing','nov/2026','mes','','','','externa','nao sei','sim','Head de Marketing · Startup Pequena · nov de 2026','','','',''),
    -- 4. alerta, empresa grande sem porte lido, data estimada
    jsonb_build_array('24/11/2026','alerta','','Grupo Sem Porte','','sem dado','','','Pessoa Quatro','https://www.linkedin.com/in/pessoa-quatro','VP de Marketing','10/2026','estimada','','','','lateral','','','Alerta: mudou de cargo há 1 mês','','','',''),
    -- 5. linha incompleta (sem trecho) e 6. data ilegível e 7. cargo fora da regra
    jsonb_build_array('24/11/2026','busca_salva','','Empresa X','','51-200','','','Pessoa Cinco','https://www.linkedin.com/in/pessoa-cinco','Diretor de Marketing','out/2026','mes','','','','','','','','','','',''),
    jsonb_build_array('24/11/2026','busca_salva','','Empresa Y','','51-200','','','Pessoa Seis','https://www.linkedin.com/in/pessoa-seis','Diretor de Marketing','há pouco tempo','estimada','','','','','','','Diretor de Marketing · Empresa Y','','','',''),
    jsonb_build_array('24/11/2026','busca_salva','','Empresa Z','','51-200','','','Pessoa Sete','https://www.linkedin.com/in/pessoa-sete','Analista de Marketing','out/2026','mes','','','','','','','Analista de Marketing · Empresa Z · out de 2026','','','',''),
    -- 8. só a empresa, fora do porte, sem pessoa (formato antigo): não vira sinal
    jsonb_build_array('24/11/2026','busca_salva','','Empresa Gigante','','10.001+','','sim','','','','','','','','','','','','','','','','')
  );
  r jsonb; r2 jsonb; v record; ok boolean;
begin
  r := banco_central.s01_carga_coleta(p, (select max(id) from banco_central.cargas), 'teste');
  raise notice 'RESUMO: %', r;
  assert (r->>'linhas')::int = 8 and (r->>'incompletas')::int = 2 and (r->>'sem_data_legivel')::int = 1, 'contagem de linhas';
  assert (r->>'sinais_novos')::int = 5 and (r->>'posts_confirmando_data')::int = 1 and (r->>'cargo_fora_da_regra')::int = 1, 'sinais';
  assert (r->>'empresas_criadas')::int = 4 and (r->>'pessoas_criadas')::int = 4, 'criados: '||(r->>'empresas_criadas')||' '||(r->>'pessoas_criadas');
  assert (r->>'sinais_em_acompanhar')::int = 4, 'só o do pool segue como novo';

  -- pessoa conhecida: cargo e empresa atualizados, vínculo novo, subtipo e universo
  select pe.cargo, pe.empresa_id, s.subtipo, s.situacao, s.detalhes, s.carga_id, s.criado_por into v
    from banco_central.pessoas pe join banco_central.sinais s on s.pessoa_id = pe.id where pe.chave = 'linkedin:pessoa-conhecida';
  assert v.cargo = 'Diretora de Marketing' and v.subtipo = 'mesmo_setor' and v.situacao = 'novo' and v.detalhes->>'universo' = 'pool'
     and v.detalhes->>'tem_superior' = 'false' and v.carga_id is not null and v.criado_por = 'teste', 'sinal da pessoa conhecida';
  assert (select count(*) from banco_central.vinculos vv join banco_central.pessoas pe on pe.id=vv.pessoa_id where pe.chave='linkedin:pessoa-conhecida' and vv.atual) = 1;

  -- promoção com post: data do post, chave salesnav, confiança alta, empresa nova sem ICP
  select s.data, s.subtipo, s.confianca, s.fonte, s.situacao, e.icp, e.porte_faixa, pe.chave into v
    from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id join banco_central.empresas e on e.id = s.empresa_id where pe.nome = 'Pessoa Dois';
  assert v.data = date '2026-09-05' and v.subtipo = 'promovida_de_dentro' and v.confianca = 'alta' and v.fonte = 'linkedin_post'
     and v.situacao = 'acompanhar' and v.icp is null and v.porte_faixa = '201-500' and v.chave = 'salesnav:ABC123', 'promoção com post';

  -- classificação: quatro empresas esperando, com a proposta certa
  assert (select count(*) from banco_central.v_s01_classificacao_icp) = 4;
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Startup Nova') = 'ICP';
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Startup Pequena') = 'fora da faixa';
  assert (select proposta from banco_central.v_s01_classificacao_icp where empresa = 'Grupo Sem Porte') = 'sem porte';

  -- decisão do growth: ICP devolve o sinal à regra; não é ICP grava o motivo pelo porte
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Startup Nova'), 'ICP', 'growth') = 'sim';
  assert (select s.situacao from banco_central.sinais s join banco_central.empresas e on e.id=s.empresa_id where e.nome='Startup Nova') = 'novo';
  assert (select elegivel from banco_central.v_s01_avaliacao a join banco_central.empresas e on e.id=a.empresa_id where e.nome='Startup Nova'), 'confirmada como ICP fica elegível';
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Startup Pequena'), 'não é ICP', 'growth') = 'nao_ate_50';
  assert banco_central.empresa_decide_icp((select id from banco_central.empresas where nome='Empresa Z'), 'não é ICP', 'growth', 'fora do Brasil') = 'nao_fora_do_alvo';
  assert (select count(*) from banco_central.v_s01_classificacao_icp) = 1, 'sobra só a sem porte';

  -- rodar de novo não duplica
  r2 := banco_central.s01_carga_coleta(p, null, 'teste');
  assert (r2->>'sinais_novos')::int = 0 and (r2->>'empresas_criadas')::int = 0 and (r2->>'pessoas_criadas')::int = 0, 'segunda carga: '||r2::text;
  assert (select count(*) from banco_central.sinais where codigo_sinal = 'S01') = 5;
  -- a decisão do growth não é desfeita pela segunda carga
  assert (select icp from banco_central.empresas where nome = 'Startup Nova') = 'sim';
  assert (select s.situacao from banco_central.sinais s join banco_central.empresas e on e.id=s.empresa_id where e.nome='Startup Nova') = 'novo';

  -- leitura de porte e de data
  assert banco_central.s01_porte_faixa('Mais de 10.001') = '10001+' and banco_central.s01_porte_faixa('1.001-5.000') = '1001-5000'
     and banco_central.s01_porte_faixa('2-10') = '1-50' and banco_central.s01_porte_faixa('sem dado') is null;
  assert banco_central.s01_data_inicio('out de 2026') = date '2026-10-01' and banco_central.s01_data_inicio('Sep 2026') = date '2026-09-01'
     and banco_central.s01_data_inicio('2026-11') = date '2026-11-01' and banco_central.s01_data_inicio('05/09/2026') = date '2026-09-05'
     and banco_central.s01_data_inicio('há 2 meses') is null and banco_central.s01_data_inicio('13/2026') is null;
  raise notice 'CARGA DA COLETA: todos os casos passaram';
end $$;
