\set ON_ERROR_STOP on
-- Os cenários que a revisão do PR 24 reproduziu (itens 1 a 4 e 12), com dados
-- inventados. Os itens 5, 6, 7 e 10 estão em 2_fluxo_do_sinal.sql; os itens 8,
-- 9, 11 e 13, em 3_carga_da_coleta.sql; o 14, em 1_regra_de_cargo.sql.
insert into banco_central.empresas (chave, nome, icp, porte_faixa) values
 ('t:k','Empresa K','sim','51-200'), ('t:l','Empresa L','sim','51-200'), ('t:m','Empresa M','sim','51-200'),
 ('t:n','Empresa N','sim','51-200'), ('t:o','Empresa O',null,null);
insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
select 't:'||k, 'Pessoa '||k, cargo, (select id from banco_central.empresas where chave='t:'||emp)
from (values
 ('k1','CMO','k'), ('l1','CMO','l'),
 ('m1','CMO','m'), ('m2','Diretor de Marketing','m'), ('m3','Head de Marketing','m'), ('m4','Diretora de Comunicação','m'),
 ('n1','CMO','n'), ('n2','Diretora de Marketing','n'), ('n3','Diretor de Comunicação','n'),
 ('o1','CMO','o')
) v(k,cargo,emp);

create function pg_temp.pessoa(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 't:' || k $$;
create function pg_temp.empresa(k text) returns bigint language sql as $$ select empresa_id from banco_central.pessoas where chave = 't:' || k $$;
create function pg_temp.sinal(k text) returns bigint language sql as $$
  select s.id from banco_central.sinais s where s.pessoa_id = pg_temp.pessoa(k) and s.codigo_sinal = 'S01' and s.excluido_em is null order by s.id limit 1 $$;
-- registra uma troca de teste e, se pedido, leva o rascunho de e-mail até o envio
create function pg_temp.troca(k text, dias int) returns bigint language sql as $$
  select sinal_id from banco_central.s01_registra(pg_temp.pessoa(k), pg_temp.empresa(k), (select cargo from banco_central.pessoas where chave = 't:' || k),
    current_date - dias, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste', null, null, null, 'externa') $$;
create function pg_temp.rascunho_pronto(p_sinal bigint) returns bigint language plpgsql as $$
declare r bigint;
begin
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto) values (p_sinal, 'email', 'Teste', 'Texto de teste.') returning id into r;
  perform banco_central.sinal_rascunho_revisa(r, 'aprovado', null, 'ceo');
  perform banco_central.sinal_rascunho_confere(r, 'growth');
  return r;
end $$;

-- Item 1: sinal do S01 apagado vira marcação; a leitura seguinte não aborta nem recria
do $$
declare v bigint; rec record; ok boolean;
begin
  v := pg_temp.troca('k1', 20);
  delete from banco_central.sinais where id = v;
  assert (select excluido_em is not null from banco_central.sinais where id = v), 'apagar vira marcação';
  select * into rec from banco_central.s01_registra(pg_temp.pessoa('k1'), pg_temp.empresa('k1'), 'CMO', current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste');
  assert rec.acao = 'excluido_antes' and rec.sinal_id is null, 'a troca apagada não volta: ' || rec.acao;
  assert (select count(*) from banco_central.sinais where pessoa_id = pg_temp.pessoa('k1')) = 1;
  -- a chave é única só entre os não excluídos: outro sinal pode usar a chave do que foi apagado
  insert into banco_central.sinais (pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, classificacao_origem, confianca, evidencia_trecho, pontos, valido_ate, situacao, chave_dedup)
  select pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, classificacao_origem, confianca, evidencia_trecho, pontos, valido_ate, 'novo', chave_dedup
    from banco_central.sinais where id = v;
  begin
    insert into banco_central.sinais (pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, classificacao_origem, confianca, evidencia_trecho, pontos, valido_ate, situacao, chave_dedup)
    select pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, classificacao_origem, confianca, evidencia_trecho, pontos, valido_ate, 'novo', chave_dedup
      from banco_central.sinais where id = v;
    ok := false;
  exception when unique_violation then ok := true; end;
  assert ok, 'dois sinais vivos com a mesma chave devem ser recusados';
  -- uma troca nova da mesma pessoa, em outra data, entra normalmente
  delete from banco_central.sinais where pessoa_id = pg_temp.pessoa('k1') and excluido_em is null;
  select * into rec from banco_central.s01_registra(pg_temp.pessoa('k1'), pg_temp.empresa('k1'), 'CMO', current_date - 20 + 400, 'periodo_do_cargo', 'cowork_sales_navigator', 'Outra troca, mais de um ano depois');
  assert rec.acao = 'novo';
  raise notice 'ITEM 1: sinal apagado não aborta a carga nem volta';
end $$;

-- Item 2: a chave não colide na troca de mês (o cenário da revisão)
do $$
declare rec record; p bigint := pg_temp.pessoa('l1'); e bigint := pg_temp.empresa('l1');
begin
  perform banco_central.s01_registra(p, e, 'CMO', date '2026-01-31', 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de janeiro');
  perform banco_central.s01_registra(p, e, 'CMO', date '2026-03-31', 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de março');
  assert (select count(*) from banco_central.sinais where pessoa_id = p) = 2, 'a 59 dias, são duas trocas';
  select * into rec from banco_central.s01_registra(p, e, 'CMO', date '2026-03-01', 'post', 'linkedin_post', 'Post de 1º de março', 'https://exemplo.invalid/p');
  assert rec.acao = 'fundido';
  assert (select count(*) from banco_central.sinais where pessoa_id = p and excluido_em is null) = 2;
  assert (select data = date '2026-03-01' and fonte = 'linkedin_post' and chave_dedup = 'S01|' || e || '|' || p || '|2026-03'
            from banco_central.sinais where id = rec.sinal_id), 'o post entra no sinal que já tem a chave do mês';
  assert (select count(*) from banco_central.sinais where pessoa_id = p and data = date '2026-01-31') = 1, 'o sinal de janeiro fica como estava';
  raise notice 'ITEM 2: a chave não colide na troca de mês';
end $$;

-- Item 3: a regra de 2 por empresa não conta duas vezes quem já foi enviado
do $$
declare v bigint; r bigint; r2 bigint; ok boolean;
begin
  v := pg_temp.troca('m1', 20);
  r := pg_temp.rascunho_pronto(v);
  -- só sai a última versão do canal: com uma versão 2 pendente, a 1 não é registrada
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, assunto, texto) values (v, 'email', 2, 'Teste', 'Versão nova, ainda pendente.') returning id into r2;
  begin perform banco_central.sinal_marca_enviado(v, r, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'versão antiga não pode sair com uma mais nova pendente';
  delete from banco_central.sinal_rascunhos where id = r2;
  assert (select situacao from banco_central.sinais where id = v) = 'aprovado', 'apagada a versão 2, vale de novo a 1, aprovada e conferida';
  perform banco_central.sinal_marca_enviado(v, r, 'bdr');
  perform pg_temp.troca('m2', 10);
  assert (select elegivel and ordem_na_empresa = 1 and outras_abordadas_na_empresa = 1 from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('m2')),
    'CMO enviado e diretor novo: o diretor é a segunda pessoa, não a terceira';
  perform pg_temp.troca('m3', 5);
  assert (select motivo_fora = 'mais_de_2_pessoas_na_empresa' from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('m3')), 'a terceira pessoa sai';
  -- sinal descartado não ocupa vaga
  update banco_central.sinais set situacao = 'descartado', motivo_descarte = 'teste' where id = pg_temp.sinal('m2');
  assert (select elegivel from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('m3')), 'com o diretor descartado, o head volta a ser a segunda pessoa';
  assert (select motivo_fora is null and not elegivel from banco_central.v_s01_avaliacao where sinal_id = v), 'o enviado não é candidato nem tem motivo de saída';
  raise notice 'ITEM 3: 2 por empresa conta candidatos e abordados uma vez cada';
end $$;

-- Item 4: opt-out, vencido e fora da regra não passam por aprovação, conferência nem envio
do $$
declare v bigint; r bigint; ok boolean;
begin
  -- opt-out depois da aprovação: o envio não é registrado, e o sinal sai da fila
  v := pg_temp.troca('n1', 20);
  r := pg_temp.rascunho_pronto(v);
  assert (select count(*) from banco_central.v_s01_fila where sinal_id = v and situacao = 'aprovado') = 1;
  update banco_central.pessoas set opt_out = true where id = pg_temp.pessoa('n1');
  begin perform banco_central.sinal_marca_enviado(v, r, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'envio para quem pediu opt-out devia falhar';
  assert (select count(*) from banco_central.v_s01_fila where sinal_id = v) = 0, 'aprovado que saiu da regra não aparece na fila';
  assert banco_central.sinal_bloqueio(v) = 'a pessoa pediu para não ser abordada';
  -- sinal vencido: não aprova, não confere e não registra envio
  v := pg_temp.troca('n2', 100);
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v, 'email', 'Texto.') returning id into r;
  begin perform banco_central.sinal_rascunho_revisa(r, 'aprovado', null, 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'aprovar sinal vencido devia falhar';
  assert banco_central.sinal_bloqueio(v) like 'o sinal venceu em %';
  -- vencido depois da aprovação
  v := pg_temp.troca('n3', 20);
  r := pg_temp.rascunho_pronto(v);
  update banco_central.sinais set data = current_date - 100, valido_ate = current_date - 10 where id = v;
  begin perform banco_central.sinal_marca_enviado(v, r, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'envio de sinal vencido devia falhar';
  -- sinal em acompanhar (empresa sem ICP confirmado): não aprova
  v := pg_temp.troca('o1', 20);
  update banco_central.sinais set situacao = 'acompanhar' where id = v;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v, 'email', 'Texto.') returning id into r;
  begin perform banco_central.sinal_rascunho_revisa(r, 'aprovado', null, 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'aprovar sinal em acompanhar devia falhar';
  -- fora da regra do S01: na empresa M chega uma diretora, que passa na frente do head, e ele
  -- vira a terceira pessoa. O rascunho dele não aprova; cortar continua valendo.
  perform pg_temp.troca('m4', 3);
  assert (select motivo_fora = 'mais_de_2_pessoas_na_empresa' from banco_central.v_s01_avaliacao where sinal_id = pg_temp.sinal('m3'));
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (pg_temp.sinal('m3'), 'email', 'Texto.') returning id into r;
  begin perform banco_central.sinal_rascunho_revisa(r, 'aprovado', null, 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'aprovar sinal fora da regra devia falhar';
  assert banco_central.sinal_rascunho_revisa(r, 'cortar', 'já falamos com duas pessoas', 'ceo') = 'ajustar';
  assert banco_central.sinal_descarta(pg_temp.sinal('m3'), 'já falamos com duas pessoas', 'ceo') = 'descartado';
  assert banco_central.sinal_bloqueio(-1) = 'o sinal não existe';
  raise notice 'ITEM 4: opt-out, vencido e fora da regra não passam';
end $$;

-- Item 12: post com data distante não vira outro sinal
do $$
declare
  hdr jsonb := jsonb_build_array('lido_em','origem','empresa','pessoa','pessoa_link','cargo_novo','inicio_no_cargo','precisao','trecho','post_link','post_data');
  r jsonb;
begin
  r := banco_central.s01_carga_coleta(jsonb_build_array(hdr, jsonb_build_array(
    to_char(current_date, 'DD/MM/YYYY'), 'lista', 'Empresa do Post Distante', 'Pessoa Post Distante', 'https://www.linkedin.com/in/pessoa-post-distante',
    'CMO', to_char(current_date - 20, 'DD/MM/YYYY'), 'mes', 'CMO na empresa Empresa do Post Distante',
    'https://www.linkedin.com/posts/exemplo', to_char(current_date - 80, 'DD/MM/YYYY'))), null, 'teste');
  assert (r->>'sinais_novos')::int = 1 and (r->>'posts_com_data_distante')::int = 1 and (r->>'posts_confirmando_data')::int = 0, r::text;
  assert (select count(*) = 1 and bool_and(s.situacao = 'acompanhar' and s.data = current_date - 20)
            from banco_central.sinais s join banco_central.pessoas pe on pe.id = s.pessoa_id where pe.chave = 'linkedin:pessoa-post-distante'),
    'um sinal só, em acompanhar, com a data do cargo';
  raise notice 'ITEM 12: post distante não cria segundo sinal';
end $$;
