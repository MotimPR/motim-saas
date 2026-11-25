\set ON_ERROR_STOP on
-- Dados inventados: nenhuma pessoa ou empresa real. Roda sobre a cadeia real de
-- migrações (ver LEIA-ME.md). Toda data é relativa a hoje.
insert into banco_central.empresas (chave, nome, icp, porte_faixa, situacao_hubspot, setor, agencia_ou_time_pr) values
 ('t:a','Empresa A','sim','51-200',null,'Tecnologia e software',true),   -- pool, com agência
 ('t:b','Empresa B','sim','201-500','cliente','Educação',null),          -- cliente
 ('t:c','Empresa C','sim','51-200','negociacao_aberta',null,null),       -- negociação
 ('t:d','Empresa D','sem_dado','sem_dado',null,null,null),               -- sem porte
 ('t:e','Empresa E','sim','51-200','nenhuma',null,null),                 -- pool, 3 pessoas
 ('t:f','Empresa F','sim','51-200','lead',null,null),                    -- gerente com diretora antiga no banco
 ('t:g','Empresa G','sim','51-200',null,null,null),                      -- gerente sem ninguém acima
 ('t:h','Empresa H','sim','51-200',null,null,null),                      -- gerente com diretora recém-chegada
 ('t:i','Empresa I','sim','51-200',null,null,null),                      -- head com leitura de que há alguém acima
 ('t:j','Empresa J','sim','51-200',null,null,null);                      -- só um analista
insert into banco_central.listas (codigo, nome, tipo) values ('t_lista','Lista de teste','campanha');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, opt_out)
select 't:'||k, 'Pessoa '||k, cargo, (select id from banco_central.empresas where chave='t:'||emp), oo
from (values
 ('a1','Diretora de Marketing','a',false),
 ('a2','Analista de Marketing','a',false),
 ('b1','CMO','b',false),
 ('c1','Head de Marketing','c',false),
 ('d1','CMO','d',false),
 ('e1','CMO','e',false),
 ('e2','VP de Marketing','e',false),
 ('e3','Diretor de Comunicação','e',false),
 ('f1','Gerente de Marketing','f',false),
 ('f0','Diretora de Marketing','f',false),   -- já estava na empresa, sem sinal e sem data
 ('g1','Gerente de Marketing','g',false),
 ('a3','Head de Comunicação','a',true),      -- opt-out
 ('g2','Gerente de Comunicação','g',false),  -- abordado há 30 dias
 ('a4','CMO','a',false),                     -- fora da janela
 ('h1','Gerente de Marketing','h',false),
 ('h0','Diretora de Marketing','h',false),   -- chegou há 30 dias, sem sinal
 ('i1','Head de Marketing','i',false),
 ('j1','Analista de Marketing','j',false)
) v(k,cargo,emp,oo);
insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, inicio, atual, fonte)
select id, empresa_id, cargo, current_date - 30, true, 'teste' from banco_central.pessoas where chave = 't:h0';

create temp table r as
select p.chave, x.* from banco_central.pessoas p
cross join lateral banco_central.s01_registra(p.id, p.empresa_id, p.cargo,
  case p.chave when 't:a2' then current_date - 10 when 't:e3' then current_date - 5 when 't:a4' then current_date - 120 else current_date - 20 end,
  'periodo_do_cargo', 'cowork_sales_navigator', 'Assumiu como '||p.cargo||' (texto de teste)', null, null, null, 'externa', null,
  case when p.chave = 't:i1' then true end) x
where p.chave like 't:%' and p.chave not in ('t:f0', 't:h0');

insert into banco_central.abordagens (pessoa_id, lista_id, canal, enviado_em)
select p.id, (select id from banco_central.listas where codigo='t_lista'), 'email', now() - interval '30 days' from banco_central.pessoas p where p.chave='t:g2';

-- dedup: a mesma troca de a1 pelo Apollo (12 dias de diferença, data estimada) e pelo post (dia exato)
select 'apollo' f, * from banco_central.s01_registra((select id from banco_central.pessoas where chave='t:a1'), (select empresa_id from banco_central.pessoas where chave='t:a1'), 'Marketing Director', current_date - 32, 'estimada', 'apollo', 'Apollo: até 90 dias no cargo (teste)');
select 'post' f, * from banco_central.s01_registra((select id from banco_central.pessoas where chave='t:a1'), (select empresa_id from banco_central.pessoas where chave='t:a1'), 'Diretora de Marketing', current_date - 17, 'post', 'linkedin_post', 'Post de novo cargo (teste)', 'https://exemplo.invalid/post');

select p.chave, a.nivel, a.tem_superior, a.conferir_lideranca, a.ordem_na_empresa, a.outras_abordadas_na_empresa, a.elegivel, a.motivo_fora, a.pontua, a.dias_no_cargo, a.fonte, a.fontes_extra, a.confianca
from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id=a.pessoa_id order by p.chave;

do $$
declare esperado jsonb := '{
 "t:a1": null, "t:a2": "cargo_fora_da_regra", "t:a3": "pediu_para_nao_ser_abordado",
 "t:b1": "cliente_ativo", "t:c1": "negociacao_aberta", "t:d1": "empresa_fora_do_icp_ou_sem_porte",
 "t:e1": null, "t:e2": null, "t:e3": "mais_de_2_pessoas_na_empresa",
 "t:f1": null, "t:g1": null, "t:g2": "abordado_nos_ultimos_180_dias",
 "t:a4": "fora_da_janela_de_90_dias", "t:h1": "nao_lidera_a_area", "t:i1": "nao_lidera_a_area",
 "t:j1": "cargo_fora_da_regra"}';
  rec record; falhas int := 0; n int; ok boolean;
begin
  for rec in select p.chave, a.motivo_fora, a.elegivel from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id=a.pessoa_id loop
    if rec.motivo_fora is distinct from (esperado ->> rec.chave) or rec.elegivel is distinct from ((esperado ->> rec.chave) is null) then
      falhas := falhas + 1; raise notice 'FALHA %: veio %, esperado %', rec.chave, rec.motivo_fora, esperado ->> rec.chave;
    end if;
  end loop;
  select count(*) into n from banco_central.sinais where codigo_sinal='S01';
  assert n = 16, 'esperava 16 sinais (dedup), vieram '||n;
  -- item 10 da revisão: a diretora antiga, sem data, não tira o gerente novo da fila; o caso vai para conferência
  assert (select a.conferir_lideranca and not a.tem_superior from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id=a.pessoa_id where p.chave='t:f1'), 'f1 devia ir para conferência de liderança';
  assert (select not a.conferir_lideranca and a.tem_superior from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id=a.pessoa_id where p.chave='t:h1'), 'h1 tem diretora recém-chegada acima';
  assert (select not a.conferir_lideranca from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id=a.pessoa_id where p.chave='t:g1'), 'g1 não tem ninguém acima: nada a conferir';
  select count(*) into n from banco_central.sinal_evidencias e join banco_central.sinais s on s.id=e.sinal_id join banco_central.pessoas p on p.id=s.pessoa_id where p.chave='t:a1';
  assert n = 3, 'a1 devia ter 3 evidências, tem '||n;
  assert (select s.data = current_date - 17 and s.fonte = 'linkedin_post' and s.fontes_extra = array['apollo','cowork_sales_navigator']
                 and s.valido_ate = current_date + 73 and s.confianca = 'alta' and s.classificacao_origem = 'dito'
                 and s.detalhes ->> 'fonte_da_data' = 'post' and s.detalhes ->> 'cargo_novo' = 'Diretora de Marketing'
                 and s.chave_dedup = 'S01|'||s.empresa_id||'|'||s.pessoa_id||'|'||to_char(current_date - 17, 'YYYY-MM')
          from banco_central.sinais s join banco_central.pessoas p on p.id=s.pessoa_id where p.chave='t:a1'), 'a data do post devia vencer e levar a chave';
  -- fonte fora do vocabulário, subtipo inválido e sinal sem trecho são recusados
  begin perform banco_central.s01_registra(1, 1, 'CMO', current_date, 'post', 'noticia', 'x'); ok := false; exception when others then ok := true; end;
  assert ok, 'fonte fora do vocabulário devia falhar';
  begin perform banco_central.s01_registra(1, 1, 'CMO', current_date, 'post', 'apollo', '  '); ok := false; exception when others then ok := true; end;
  assert ok, 'sem trecho devia falhar';
  begin insert into banco_central.sinais (empresa_id, tipo, fonte, codigo_sinal, data) select id, 'rodada_ou_ma', 'portal_neofeed', 'S10', current_date from banco_central.empresas where chave='t:a'; ok := false; exception when check_violation then ok := true; end;
  assert ok, 'sinal do motor incompleto devia falhar';
  assert falhas = 0, falhas || ' sinais com motivo diferente do esperado (lista acima)';
  raise notice 'REGRA DO S01: 16 sinais avaliados, 0 falhas';
end $$;

-- Um sinal de outro código (S10) cabe na mesma estrutura, sem migração própria
insert into banco_central.sinais (empresa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup)
select id, 'rodada_ou_ma', 'Série A', current_date - 3, 'portal_neofeed', 'S10', 'serie_a', 'dito', 'alta', 'https://exemplo.invalid/n', 'Empresa A capta série A (teste)', '{"valor": 50, "moeda": "BRL"}', 45, current_date + 27, 'novo', 'S10|'||id||'|serie_a|teste'
from banco_central.empresas where chave='t:a';

-- Pontuação: A tem S01 (20) + S10 (45) = 65, menos 10 de agência = 55, morna
do $$ declare rec record; begin
  select * into rec from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:a';
  assert rec.pontos_sinais = 65 and rec.desconto_agencia = 10 and rec.pontos = 55 and rec.faixa = 'morna' and rec.sinais_ativos = array['S01','S10'], 'pontuação de A: '||rec.pontos_sinais||' '||rec.pontos||' '||rec.faixa;
  select * into rec from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:g';
  assert rec.pontos = 20 and rec.faixa = 'fria' and rec.no_pool;
  assert (select count(*) from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:b') = 1, 'cliente com sinal ativo aparece, fora do pool';
  -- item 7 da revisão: sinal que a regra recusa não soma
  select * into rec from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:j';
  assert rec.pontos_sinais = 0 and rec.sinais_ativos = '{}'::text[], 'empresa só com analista não pontua: '||rec.pontos_sinais;
  select * into rec from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:h';
  assert rec.pontos_sinais = 0, 'gerente que não lidera a área não pontua';
  assert (select count(*) from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:d') = 0, 'empresa fora do ICP não pontua pelo S01';
  -- situação registrado (S10) soma pontos e não entra em fila; duas linhas antigas sem chave convivem
  update banco_central.sinais set situacao = 'registrado' where codigo_sinal = 'S10';
  assert (select pontos from banco_central.v_pontuacao_conta v join banco_central.empresas e on e.id=v.empresa_id where e.chave='t:a') = 55;
  insert into banco_central.sinais (empresa_id, tipo, fonte) select id, 'publicacao', 'cowork_sales_navigator' from banco_central.empresas where chave='t:a';
  insert into banco_central.sinais (empresa_id, tipo, fonte) select id, 'publicacao', 'cowork_sales_navigator' from banco_central.empresas where chave='t:a';
  assert banco_central.sinal_fonte_valida('google_alerts') and banco_central.sinal_fonte_valida('portal_neofeed') and not banco_central.sinal_fonte_valida('noticia') and not banco_central.sinal_fonte_valida('google_news');
  raise notice 'PONTUAÇÃO: faixas, desconto de agência e sinal fora da regra conferidos';
end $$;

-- Fluxo de revisão, por canal: sem aprovação do CEO e conferência do growth no
-- rascunho daquele canal, não há envio.
do $$
declare v bigint; re bigint; rl bigint; tq bigint; ok boolean;
begin
  select s.id into v from banco_central.sinais s join banco_central.pessoas p on p.id=s.pessoa_id where p.chave='t:a1' and s.codigo_sinal='S01';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto, diretrizes, case_tipo) values (v, 'email', 'Teste', 'Oi. Texto de teste com oito palavras aqui.', array['S01:mesmo_setor'], 'setor') returning id into re;
  assert (select palavras from banco_central.sinal_rascunhos where id=re) = 8;
  assert (select situacao from banco_central.sinais where id = v) = 'rascunho', 'o primeiro rascunho leva o sinal a rascunho';
  begin insert into banco_central.sinal_rascunhos (sinal_id, canal, texto, limite_caracteres) values (v, 'linkedin', repeat('a', 301), 300); ok := false; exception when check_violation then ok := true; end;
  assert ok, 'convite com 301 caracteres devia ser recusado';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto, limite_caracteres) values (v, 'linkedin', repeat('a', 300), 300) returning id into rl;
  begin insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, texto) values (v, 'email', 2, 'com travessão — aqui'); ok := false; exception when check_violation then ok := true; end;
  assert ok, 'travessão devia ser recusado';
  -- item 5 da revisão: rascunho não nasce aprovado
  begin insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, texto, status, revisado_por, revisado_em, conferido_por, conferido_em)
        values (v, 'email', 9, 'Já aprovado.', 'aprovado', 'ceo', now(), 'growth', now()); ok := false; exception when check_violation then ok := true; end;
  assert ok, 'rascunho gravado já aprovado devia ser recusado';
  update banco_central.sinais set situacao = 'em_revisao' where id = v;
  begin perform banco_central.sinal_marca_enviado(v, re, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'envio sem aprovação devia falhar';
  begin update banco_central.sinais set situacao='enviado' where id=v; ok := false; exception when check_violation then ok := true; end;
  assert ok, 'update direto para enviado devia falhar';
  begin update banco_central.sinais set situacao='aprovado' where id=v; ok := false; exception when check_violation then ok := true; end;
  assert ok, 'update direto para aprovado devia falhar';
  begin perform banco_central.sinal_rascunho_revisa(re, 'ajustar', null, 'ceo'); ok := false; exception when check_violation then ok := true; end;
  assert ok, 'ajustar sem o porquê devia falhar';
  assert banco_central.sinal_rascunho_revisa(re, 'ajustar', 'abrir pelo diagnóstico', 'ceo') = 'ajustar';
  begin perform banco_central.sinal_rascunho_confere(re, 'growth'); ok := false; exception when others then ok := true; end;
  assert ok, 'conferir sem aprovação devia falhar';
  begin update banco_central.sinal_rascunhos set conferido_por='x', conferido_em=now() where id=re; ok := false; exception when check_violation then ok := true; end;
  assert ok, 'conferência direta em rascunho não aprovado devia falhar';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, assunto, texto) values (v, 'email', 2, 'Teste', 'Versão dois, depois do ajuste do CEO.') returning id into re;
  assert (select situacao from banco_central.sinais where id = v) = 'em_revisao', 'versão nova volta para a revisão do CEO';
  assert banco_central.sinal_rascunho_revisa(re, 'aprovado', null, 'ceo') = 'em_revisao';
  begin perform banco_central.sinal_marca_enviado(v, re, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'envio sem a conferência do growth devia falhar';
  begin perform banco_central.sinal_rascunho_confere(re, 'CEO '); ok := false; exception when others then ok := true; end;
  assert ok, 'quem aprovou não pode conferir';
  assert banco_central.sinal_rascunho_confere(re, 'growth') = 'aprovado';
  assert (select count(*) from banco_central.sinal_rascunhos where sinal_id = v and canal='email') = 2, 'a versão 1 continua guardada';

  -- item 5: mexer no texto desfaz a aprovação e a conferência, e o sinal sai de aprovado
  update banco_central.sinal_rascunhos set texto = 'Versão dois, com uma palavra trocada depois.' where id = re;
  assert (select status = 'pendente' and revisado_em is null and conferido_em is null from banco_central.sinal_rascunhos where id = re), 'texto alterado devia voltar a pendente';
  assert (select situacao from banco_central.sinais where id = v) = 'em_revisao', 'sinal devia sair de aprovado';
  begin perform banco_central.sinal_marca_enviado(v, re, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'envio com o texto trocado devia falhar';
  assert banco_central.sinal_rascunho_revisa(re, 'aprovado', null, 'ceo') = 'em_revisao';
  assert banco_central.sinal_rascunho_confere(re, 'growth') = 'aprovado';

  -- item 6: aprovação por canal. O e-mail pronto não libera o convite do LinkedIn.
  begin perform banco_central.sinal_marca_enviado(v, rl, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'o convite pendente não pode sair com a aprovação do e-mail';
  assert (select email_pronto and not linkedin_pronto from banco_central.v_s01_fila where sinal_id = v), 'a fila mostra o canal pronto';
  -- o envio diz qual rascunho saiu e em qual toque
  insert into banco_central.estrategias (codigo, nome) values ('t_estrategia', 'Estratégia de teste');
  insert into banco_central.cadencias (estrategia_id, codigo, nome) select id, 't_cadencia', 'Cadência de teste' from banco_central.estrategias where codigo = 't_estrategia';
  with i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
             select (select id from banco_central.cadencias where codigo = 't_cadencia'), pessoa_id, empresa_id, 't:a1' from banco_central.sinais where id = v returning id)
  insert into banco_central.toques (inscricao_id, envio, enviado_em, enviado_por, sinal_id) select id, 'enviado', now(), 'bdr', v from i returning id into tq;
  -- o toque do próprio sinal não vira "abordado nos últimos 180 dias" contra ele
  assert banco_central.sinal_bloqueio(v) is null, 'o toque do próprio sinal não pode barrar o registro: ' || coalesce(banco_central.sinal_bloqueio(v), '');
  assert banco_central.sinal_marca_enviado(v, re, 'bdr', tq) = 'enviado';
  assert (select enviado_em is not null and enviado_por = 'bdr' and toque_id = tq from banco_central.sinal_rascunhos where id = re), 'o rascunho guarda o envio e o toque';
  assert banco_central.sinal_marca_enviado(v, re, 'bdr', tq) = 'enviado', 'registrar de novo o mesmo rascunho não muda nada';
  begin update banco_central.sinal_rascunhos set texto = 'Outro texto.' where id = re; ok := false; exception when check_violation then ok := true; end;
  assert ok, 'texto de rascunho enviado não muda';
  -- o convite sai depois, com a própria aprovação e a própria conferência
  assert banco_central.sinal_rascunho_revisa(rl, 'aprovado', null, 'ceo') = 'enviado';
  begin perform banco_central.sinal_marca_enviado(v, rl, 'bdr'); ok := false; exception when others then ok := true; end;
  assert ok, 'convite aprovado e não conferido não sai';
  assert banco_central.sinal_rascunho_confere(rl, 'growth') = 'enviado';
  assert banco_central.sinal_marca_enviado(v, rl, 'bdr') = 'enviado';
  assert (select email_enviado_em is not null and linkedin_enviado_em is not null from banco_central.v_s01_fila where sinal_id = v);
  begin perform banco_central.sinal_descarta(v, 'teste', 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'sinal enviado não pode ser descartado';
  -- performance: o envio é o toque enviado com sinal_id
  with r as (insert into banco_central.respostas (inscricao_id, tipo) select inscricao_id, 'humana' from banco_central.toques where id = tq returning inscricao_id)
  insert into banco_central.reunioes (inscricao_id, situacao) select inscricao_id, 'marcada' from r;
  assert (select contatos_abordados = 1 and responderam = 1 and reunioes = 1 from banco_central.v_performance_sinal where codigo_sinal = 'S01'), 'performance do S01';

  -- cortar corta só o canal; descartar o sinal é decisão à parte (sinal_descarta)
  select s.id into v from banco_central.sinais s join banco_central.pessoas p on p.id=s.pessoa_id where p.chave='t:e1';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v, 'email', 'Texto.') returning id into re;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v, 'linkedin', 'Convite.') returning id into rl;
  assert banco_central.sinal_rascunho_revisa(rl, 'cortar', 'sem convite para esta conta', 'ceo') = 'rascunho', 'um canal cortado não descarta o sinal';
  -- todos os canais cortados: o sinal espera texto novo ou o descarte, que é decisão à parte
  assert banco_central.sinal_rascunho_revisa(re, 'cortar', 'texto fora do tom', 'ceo') = 'ajustar', 'cortar os dois canais não descarta o sinal';
  assert (select motivo_descarte is null from banco_central.sinais where id = v);
  begin perform banco_central.sinal_descarta(v, '  ', 'ceo'); ok := false; exception when others then ok := true; end;
  assert ok, 'descartar sem o porquê devia falhar';
  assert banco_central.sinal_descarta(v, 'empresa em recuperação judicial', 'ceo') = 'descartado';
  assert (select motivo_descarte = 'empresa em recuperação judicial' from banco_central.sinais where id=v);
  -- sinal descartado não volta sozinho com um rascunho novo
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, texto) values (v, 'email', 2, 'Texto novo.');
  assert (select situacao from banco_central.sinais where id = v) = 'descartado', 'rascunho novo não reabre sinal descartado';
  assert (select motivo_fora = 'descartado' and not pontua from banco_central.v_s01_avaliacao where sinal_id = v);
  assert banco_central.sinais_expira() = 1, 'só a4 (120 dias) expira';
  -- carimbo: quem revisou fica em atualizado_por; a auditoria registrou as duas tabelas novas
  assert (select atualizado_por from banco_central.sinais where id = v) = 'ceo', 'carimbo devia ser do CEO';
  assert (select count(*) from banco_central.auditoria where tabela in ('sinal_rascunhos', 'sinal_evidencias')) > 0, 'auditoria das tabelas novas';
  -- apagar vira marcação nas linhas do motor e nas tabelas novas
  delete from banco_central.sinal_rascunhos where id = re;
  assert (select excluido_em is not null from banco_central.sinal_rascunhos where id = re), 'rascunho apagado devia virar marcação';
  delete from banco_central.sinais where id = v;
  assert (select excluido_em is not null from banco_central.sinais where id = v), 'sinal do motor apagado devia virar marcação';
  assert (select count(*) from banco_central.v_s01_avaliacao where sinal_id = v) = 0, 'sinal marcado como excluído sai da avaliação';
  -- linha antiga de sinais (sem código) continua sendo apagada de verdade
  delete from banco_central.sinais where codigo_sinal is null and tipo = 'publicacao';
  assert (select count(*) from banco_central.sinais where codigo_sinal is null and tipo = 'publicacao') = 0, 'linha antiga devia ser apagada de verdade';
  raise notice 'FLUXO DE REVISÃO POR CANAL: todas as travas passaram';
end $$;

-- Pessoa apagada (pedido de exclusão de dados): sinal, evidências e rascunhos
-- somem junto, sem marca especial. O apagamento direto de um sinal continua
-- virando marcação (conferido no bloco anterior).
do $$
declare v_p bigint; v_s bigint;
begin
  select pe.id, s.id into v_p, v_s from banco_central.pessoas pe join banco_central.sinais s on s.pessoa_id = pe.id
   where pe.chave = 't:e2' and s.codigo_sinal = 'S01';
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v_s, 'email', 'Rascunho de quem vai pedir exclusão.');
  assert (select count(*) from banco_central.sinal_evidencias where sinal_id = v_s) = 1;
  delete from banco_central.pessoas where id = v_p;
  assert (select count(*) from banco_central.sinais where id = v_s) = 0, 'o sinal da pessoa apagada devia sumir';
  assert (select count(*) from banco_central.sinal_evidencias where sinal_id = v_s) = 0, 'as evidências deviam sumir';
  assert (select count(*) from banco_central.sinal_rascunhos where sinal_id = v_s) = 0, 'os rascunhos deviam sumir';
  assert (select count(*) from banco_central.sinais s where s.codigo_sinal is not null and s.pessoa_id is not null
           and not exists (select 1 from banco_central.pessoas p where p.id = s.pessoa_id)) = 0, 'nenhum sinal pode apontar para pessoa apagada';
  -- empresa apagada: o sinal de empresa (sem pessoa, como os do S10) some junto.
  -- Empresa que ainda tem pessoa não pode ser apagada: a chave de pessoas barra.
  insert into banco_central.empresas (chave, nome, icp, porte_faixa) values ('t:so_empresa', 'Empresa Sem Pessoa', 'sim', '51-200') returning id into v_p;
  insert into banco_central.sinais (empresa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho, pontos, valido_ate, situacao, chave_dedup)
  values (v_p, 'rodada_ou_ma', 'Série A', current_date, 'portal_neofeed', 'S10', 'serie_a', 'dito', 'alta', 'Empresa capta série A (teste)', 45, current_date + 30, 'novo', 'S10|' || v_p || '|teste_exclusao')
  returning id into v_s;
  delete from banco_central.empresas where id = v_p;
  assert (select count(*) from banco_central.sinais where id = v_s) = 0, 'o sinal da empresa apagada devia sumir';
  raise notice 'EXCLUSÃO DE PESSOA E DE EMPRESA: sinal, evidências e rascunhos apagados junto';
end $$;
select count(*) fila, count(*) filter (where situacao='enviado') enviados from banco_central.v_s01_fila;
select lideres, pessoas_com_cargo_de_lideranca, lider_conhecido from banco_central.v_pool_lider_marketing order by empresa_id;
select count(*) ativos from banco_central.v_sinais_ativos;
