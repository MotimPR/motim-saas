\set ON_ERROR_STOP on
-- MOT-294: o pedido de um registro vale para os dois, o sinal com todos os canais
-- cortados solta a vaga e a leitura do porte acerta a borda. Dados inventados.

-- Porte na borda
do $$
begin
  assert banco_central.s01_porte_faixa('1 mil funcionários') = '1001-5000', '1 mil: ' || banco_central.s01_porte_faixa('1 mil funcionários');
  assert banco_central.s01_porte_faixa('10 mil funcionários') = '10001+', '10 mil';
  assert banco_central.s01_porte_faixa('1,5 mil funcionários') = '1001-5000', '1,5 mil';
  assert banco_central.s01_porte_faixa('120 funcionários · 3 mil seguidores') = '51-200', 'seguidores no mesmo texto';
  assert banco_central.s01_porte_faixa('3 mil seguidores') is null, 'só seguidores não é porte';
  assert banco_central.s01_porte_faixa('51-200 funcionários') = '51-200';
  assert banco_central.s01_porte_faixa('201 a 500') = '201-500';
  assert banco_central.s01_porte_faixa('+ de 10.000') = '10001+';
  assert banco_central.s01_porte_faixa('1.001-5.000') = '1001-5000';
  raise notice 'PORTE: "N mil" acima do escrito e seguidores fora';
end $$;

-- Sinal com todos os canais cortados solta a vaga
insert into banco_central.empresas (chave, nome, icp, porte_faixa) values ('t:v', 'Empresa V', 'sim', '51-200');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
select 't:' || k, 'Pessoa ' || k, cargo, (select id from banco_central.empresas where chave = 't:v')
from (values ('v1', 'CMO'), ('v2', 'Diretora de Marketing'), ('v3', 'Head de Marketing')) x(k, cargo);
create function pg_temp.sinal(k text) returns bigint language sql as $$
  select s.id from banco_central.sinais s join banco_central.pessoas p on p.id = s.pessoa_id
   where p.chave = 't:' || k and s.codigo_sinal = 'S01' and s.excluido_em is null $$;
do $$
declare k text; r1 bigint; r2 bigint; r3 bigint; ok boolean;
begin
  foreach k in array array['v1', 'v2', 'v3'] loop
    perform banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste')
      from banco_central.pessoas p where p.chave = 't:' || k;
  end loop;
  assert (select motivo_fora = 'mais_de_2_pessoas_na_empresa' from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v3')), 'v3 é a terceira';
  -- o CEO corta os dois canais do primeiro
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (pg_temp.sinal('v1'), 'email', 'Texto.') returning id into r1;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (pg_temp.sinal('v1'), 'linkedin', 'Convite.') returning id into r2;
  perform banco_central.sinal_rascunho_revisa(r1, 'cortar', 'não é o momento', 'ceo');
  -- com um canal ainda pendente, a vaga continua dele
  assert (select elegivel from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v1')), 'um canal cortado não solta a vaga';
  perform banco_central.sinal_rascunho_revisa(r2, 'cortar', 'não é o momento', 'ceo');
  assert (select situacao = 'ajustar' from banco_central.sinais where id = pg_temp.sinal('v1')), 'o sinal fica em ajustar, sem ser descartado';
  assert (select motivo_fora = 'todos_os_canais_cortados' and not elegivel and pontua and ordem_na_empresa is null
            from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v1')), 'todos cortados: sai da vaga, continua pontuando';
  assert (select elegivel from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v3')), 'a vaga passa para o terceiro';
  assert (select count(*) = 2 from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id = a.pessoa_id
           where p.chave like 't:v%' and a.elegivel), 'continuam 2 por empresa';
  -- aprovar a versão cortada é recusado; uma versão nova volta a disputar a vaga
  begin perform banco_central.sinal_rascunho_revisa(r1, 'aprovado', null, 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'aprovar a versão cortada devia ser recusado';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, texto) values (pg_temp.sinal('v1'), 'email', 2, 'Texto novo.') returning id into r3;
  assert (select motivo_fora is null and elegivel from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v1')), 'versão nova: volta a ser candidato';
  assert (select motivo_fora = 'mais_de_2_pessoas_na_empresa' from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v3')), 'e o terceiro volta a ficar de fora';
  -- sem rascunho nenhum, nada muda
  assert (select motivo_fora is null from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('v2')), 'sem rascunho, a regra é a de antes';
  raise notice 'VAGA: todos os canais cortados soltam a vaga; versão nova disputa de novo';
end $$;

-- O pedido de um registro vale para os dois
do $$
declare
  hdr jsonb := jsonb_build_array('lido_em','origem','empresa','pessoa','pessoa_link','pessoa_link_sales_navigator','cargo_novo','inicio_no_cargo','precisao','trecho');
  r jsonb; v_sn bigint; v_li bigint; n int;
  function_ok boolean;
begin
  insert into banco_central.empresas (chave, nome, icp, porte_faixa) values ('t:w', 'Empresa W', 'sim', '51-200');

  -- caso 1: o pedido está só no registro do Sales Navigator; o do perfil público tem sinal elegível
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id, opt_out)
  values ('salesnav:OPT1', 'Pessoa W1', 'CMO', (select id from banco_central.empresas where chave = 't:w'), true) returning id into v_sn;
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
  values ('linkedin:pessoa-w1', 'Pessoa W1', 'CMO', (select id from banco_central.empresas where chave = 't:w'), 'https://www.linkedin.com/in/pessoa-w1') returning id into v_li;
  perform banco_central.s01_registra(v_li, (select id from banco_central.empresas where chave = 't:w'), 'CMO', current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste');
  assert (select elegivel from banco_central.v_s01_avaliacao a where a.pessoa_id = v_li), 'antes da carga, o registro público está elegível';
  r := banco_central.s01_carga_coleta(jsonb_build_array(hdr, jsonb_build_array(
    to_char(current_date, 'DD/MM/YYYY'), 'busca_s01', 'Empresa W', 'Pessoa W1', 'https://www.linkedin.com/in/pessoa-w1',
    'https://www.linkedin.com/sales/lead/OPT1,NAME_SEARCH', 'CMO', to_char(current_date - 20, 'MM/YYYY'), 'mes', 'CMO na Empresa W')), null, 'teste');
  assert (r ->> 'puladas_por_pedido')::int = 1, r::text;
  assert (select opt_out from banco_central.pessoas where id = v_li), 'o registro público ganha o opt-out';
  assert not exists (select 1 from banco_central.sinais s where s.pessoa_id in (v_li, v_sn) and s.codigo_sinal = 'S01' and s.excluido_em is null), 'os sinais dos dois saem';
  assert exists (select 1 from banco_central.sinais s where s.pessoa_id = v_li and s.codigo_sinal = 'S01' and s.excluido_em is not null), 'saem como marcação';
  assert r -> 'pessoas_em_dobro' @> jsonb_build_array(jsonb_build_array(v_li, v_sn)), 'o par volta em pessoas_em_dobro: ' || r::text;
  raise notice 'OPT-OUT: o pedido do registro do Sales Navigator vale para o do perfil público';

  -- caso 2: pedido de exclusão de dados no registro do perfil público; o do Sales Navigator tem sinal
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, excluido_motivo)
  values ('linkedin:pessoa-w2', 'Pessoa W2', 'CMO', (select id from banco_central.empresas where chave = 't:w'), 'https://www.linkedin.com/in/pessoa-w2', 'pedido de exclusão de dados (teste)') returning id into v_li;
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
  values ('salesnav:EXC2', 'Pessoa W2', 'Diretora de Marketing', (select id from banco_central.empresas where chave = 't:w')) returning id into v_sn;
  perform banco_central.s01_registra(v_sn, (select id from banco_central.empresas where chave = 't:w'), 'Diretora de Marketing', current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste');
  r := banco_central.s01_carga_coleta(jsonb_build_array(hdr, jsonb_build_array(
    to_char(current_date, 'DD/MM/YYYY'), 'busca_s01', 'Empresa W', 'Pessoa W2', 'https://www.linkedin.com/in/pessoa-w2',
    'https://www.linkedin.com/sales/lead/EXC2,NAME_SEARCH', 'Diretora de Marketing', to_char(current_date - 20, 'MM/YYYY'), 'mes', 'Diretora na Empresa W')), null, 'teste');
  assert (r ->> 'puladas_por_pedido')::int = 1, r::text;
  assert not exists (select 1 from banco_central.pessoas where id = v_sn), 'o registro do Sales Navigator foi juntado ao outro';
  assert (select excluido_motivo is not null and chave = 'linkedin:pessoa-w2' from banco_central.pessoas where id = v_li), 'fica um registro, com o pedido';
  assert (select count(*) from banco_central.pessoas where nome = 'Pessoa W2') = 1, 'não sobra outro registro com o nome';
  assert not exists (select 1 from banco_central.sinais s where s.pessoa_id = v_li and s.codigo_sinal = 'S01' and s.excluido_em is null), 'os sinais saem';
  assert r -> 'pessoas_juntadas_por_pedido' @> jsonb_build_array(jsonb_build_array(v_li, v_sn)), 'o par vai para os juntados: ' || r::text;
  assert not (r -> 'pessoas_em_dobro' @> jsonb_build_array(jsonb_build_array(v_li, v_sn))), 'e não fica como par em dobro';
  assert coalesce(current_setting('app.destravar', true), '') <> 'on', 'a carga não deixa a trava aberta';
  raise notice 'EXCLUSÃO: os dois registros viram um só, com o pedido';

  -- caso 3: o pedido no registro público, como antes, continua passando para o do Sales Navigator
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, opt_out)
  values ('linkedin:pessoa-w3', 'Pessoa W3', 'CMO', (select id from banco_central.empresas where chave = 't:w'), 'https://www.linkedin.com/in/pessoa-w3', true) returning id into v_li;
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
  values ('salesnav:OPT3', 'Pessoa W3', 'CMO', (select id from banco_central.empresas where chave = 't:w')) returning id into v_sn;
  r := banco_central.s01_carga_coleta(jsonb_build_array(hdr, jsonb_build_array(
    to_char(current_date, 'DD/MM/YYYY'), 'busca_s01', 'Empresa W', 'Pessoa W3', 'https://www.linkedin.com/in/pessoa-w3',
    'https://www.linkedin.com/sales/lead/OPT3,NAME_SEARCH', 'CMO', to_char(current_date - 20, 'MM/YYYY'), 'mes', 'CMO na Empresa W')), null, 'teste');
  assert (select opt_out from banco_central.pessoas where id = v_sn), 'o registro do Sales Navigator ganha o opt-out';
  raise notice 'OPT-OUT: o pedido do registro público continua passando para o outro';
end $$;
