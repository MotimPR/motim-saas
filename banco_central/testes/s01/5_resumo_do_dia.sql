\set ON_ERROR_STOP on
-- A visão v_s01_resumo: uma linha, só com contagens, acompanhando cada passo do
-- sinal até o envio. Dados inventados.
do $$
declare z record;
begin
  select * into z from banco_central.v_s01_resumo;
  assert found, 'sem sinal nenhum, a visão ainda devolve uma linha';
  assert z.dia = current_date and z.sinais = 0 and z.elegiveis = 0 and z.fora_pela_regra = 0
     and z.elegiveis_por_nivel = '{}'::jsonb and z.fora_por_motivo = '{}'::jsonb and z.proximo_vencimento is null
     and z.teste_abordados = 0 and z.teste_responderam = 0 and z.teste_reunioes = 0, 'banco vazio: tudo zero';
  -- nenhuma coluna de texto: a visão não tem por onde levar nome
  assert not exists (select 1 from information_schema.columns
                      where table_schema = 'banco_central' and table_name = 'v_s01_resumo'
                        and data_type not in ('date', 'bigint', 'integer', 'numeric', 'jsonb')), 'a visão só tem data, número e contagem';
  raise notice 'RESUMO: banco vazio devolve uma linha zerada, sem coluna de texto';
end $$;

insert into banco_central.empresas (chave, nome, icp, porte_faixa) values
 ('t:p','Empresa P','sim','51-200'), ('t:q','Empresa Q','sim','201-500'), ('t:r','Empresa R',null,null), ('t:s','Empresa S','sim','51-200');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
select 't:'||k, 'Pessoa '||k, cargo, (select id from banco_central.empresas where chave='t:'||emp)
from (values
 ('p1','CMO','p'), ('q1','Head de Marketing','q'), ('r1','CMO','r'),
 ('s1','Diretora de Marketing','s'), ('s2','CMO','s')
) v(k,cargo,emp);

create function pg_temp.pessoa(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 't:' || k $$;
create function pg_temp.empresa(k text) returns bigint language sql as $$ select empresa_id from banco_central.pessoas where chave = 't:' || k $$;
create function pg_temp.troca(k text, dias int) returns bigint language sql as $$
  select sinal_id from banco_central.s01_registra(pg_temp.pessoa(k), pg_temp.empresa(k), (select cargo from banco_central.pessoas where chave = 't:' || k),
    current_date - dias, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste', null, null, null, 'externa') $$;

do $$
declare z record; p bigint; q bigint; s1 bigint; s2 bigint; r bigint; rs1 bigint;
begin
  p := pg_temp.troca('p1', 20);
  q := pg_temp.troca('q1', 85);
  perform pg_temp.troca('r1', 10);
  s1 := pg_temp.troca('s1', 30);
  s2 := pg_temp.troca('s2', 40);

  select * into z from banco_central.v_s01_resumo;
  assert z.sinais = 5 and z.novos_24h = 5 and z.novos_7d = 5 and z.novos_24h_elegiveis = 4, 'cinco sinais novos, quatro elegíveis: ' || row_to_json(z)::text;
  assert z.elegiveis = 4 and z.empresas_com_elegivel = 3, 'quatro elegíveis em três empresas';
  assert z.elegiveis_por_nivel = '{"c_level": 2, "diretor": 1, "head": 1}'::jsonb, 'por nível: ' || z.elegiveis_por_nivel::text;
  assert z.vencem_em_7_dias = 1 and z.proximo_vencimento = current_date + 5, 'a troca de 85 dias vence em 5: ' || z.proximo_vencimento::text;
  assert z.sem_rascunho = 4 and z.na_revisao_do_ceo = 0 and z.a_ajustar = 0 and z.aprovados_a_conferir = 0 and z.prontos_para_envio = 0 and z.enviados = 0;
  assert z.fora_pela_regra = 1 and z.fora_por_motivo = '{"empresa_fora_do_icp_ou_sem_porte": 1}'::jsonb, 'a empresa sem ICP fica fora: ' || z.fora_por_motivo::text;
  assert z.empresas_a_classificar = 1, 'uma empresa espera a classificação';
  raise notice 'RESUMO: elegíveis por nível, vencimento, fora pela regra e empresas a classificar';

  -- rascunho pendente: na revisão do CEO
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto) values (q, 'email', 'Teste', 'Texto de teste.');
  -- aprovado, ainda sem a conferência do growth
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto) values (s2, 'email', 'Teste', 'Texto de teste.') returning id into r;
  perform banco_central.sinal_rascunho_revisa(r, 'aprovado', null, 'ceo');
  -- aprovado e conferido: pronto para envio
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto) values (s1, 'email', 'Teste', 'Texto de teste.') returning id into rs1;
  perform banco_central.sinal_rascunho_revisa(rs1, 'aprovado', null, 'ceo');
  perform banco_central.sinal_rascunho_confere(rs1, 'growth');
  -- o CEO pediu ajuste
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto) values (p, 'email', 'Teste', 'Texto de teste.') returning id into r;
  perform banco_central.sinal_rascunho_revisa(r, 'ajustar', 'mais curto', 'ceo');

  select * into z from banco_central.v_s01_resumo;
  assert z.elegiveis = 4 and z.sem_rascunho = 0, 'os quatro têm rascunho';
  assert z.na_revisao_do_ceo = 1 and z.a_ajustar = 1 and z.aprovados_a_conferir = 1 and z.prontos_para_envio = 1,
    'um em cada passo: ' || row_to_json(z)::text;

  -- a versão 2 do rascunho ajustado volta para a revisão: conta a versão mais alta
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, assunto, texto) values (p, 'email', 2, 'Teste', 'Texto mais curto.');
  select * into z from banco_central.v_s01_resumo;
  assert z.a_ajustar = 0 and z.na_revisao_do_ceo = 2, 'a versão nova tira o sinal de "a ajustar": ' || row_to_json(z)::text;

  -- enviado: sai dos elegíveis e entra em enviados
  perform banco_central.sinal_marca_enviado(s1, rs1, 'bdr');
  select * into z from banco_central.v_s01_resumo;
  assert z.enviados = 1 and z.prontos_para_envio = 0 and z.elegiveis = 3, 'o enviado sai da fila: ' || row_to_json(z)::text;
  assert z.sinais = 5, 'o total de sinais não muda';
  raise notice 'RESUMO: cada passo até o envio aparece na contagem certa';
end $$;
