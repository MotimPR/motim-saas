\set ON_ERROR_STOP on
-- Exclusão de pessoa por LGPD (migração lgpd_1, MOT-292): nada da pessoa sobra nas
-- tabelas, na auditoria e nas fotos, a lápide existe só com hash, o histórico fica só com
-- o bloqueio e nenhuma carga recria a pessoa. Uma segunda pessoa, da mesma empresa e
-- cadência, não pode ser afetada. Dados inventados.

insert into banco_central.empresas (chave, chave_fraca, nome, dominio, icp, porte_faixa) values
 ('dominio:empresa-l.com.br', false, 'Empresa L', 'empresa-l.com.br', 'sim', '51-200');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, apollo_id, hubspot_id)
select 'linkedin:' || k, n, 'CMO', (select id from banco_central.empresas where nome = 'Empresa L'),
       'https://www.linkedin.com/in/' || k || '/', ap, hs
from (values ('fulana-apagar', 'Fulana Apagar', 'apo-1', 'hs-1'),
             ('beltrana-fica', 'Beltrana Fica', 'apo-2', 'hs-2')) v(k, n, ap, hs);
insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
select id, 'email', e, 'teste' from banco_central.pessoas p,
  (values ('linkedin:fulana-apagar', 'Fulana@Empresa-L.com.br'), ('linkedin:beltrana-fica', 'beltrana@empresa-l.com.br')) v(k, e)
 where p.chave = v.k;
create function pg_temp.pessoa(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 'linkedin:' || k $$;

-- outbound: estratégia, cadência, inscrição, toque, resposta, reunião e relacionamento
insert into banco_central.estrategias (codigo, nome) values ('E-LGPD', 'Estratégia de teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select id, 'C-LGPD', 'Cadência de teste' from banco_central.estrategias where codigo = 'E-LGPD';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, p.id, p.empresa_id, p.chave from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-LGPD';
insert into banco_central.toques (inscricao_id, toque_n, nome, canal, texto, envio)
select id, 1, 'Toque 1', 'email', 'Oi, ' || chave_contato, 'enviado' from banco_central.inscricoes;
insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo)
select i.id, t.id, 'humana', 'respondeu' from banco_central.inscricoes i join banco_central.toques t on t.inscricao_id = i.id;
insert into banco_central.reunioes (inscricao_id, resposta_id, situacao)
select r.inscricao_id, r.id, 'marcada' from banco_central.respostas r;
insert into banco_central.relacionamentos (pessoa_id, inscricao_id, contexto)
select pessoa_id, id, 'conversa com ' || chave_contato from banco_central.inscricoes;
insert into banco_central.relacionamento_interacoes (relacionamento_id, resumo, canal)
select id, 'falou de PR', 'email' from banco_central.relacionamentos;
-- a cadência fecha: a exclusão tem de passar pela trava
update banco_central.estrategias set fechada_em = now() where codigo = 'E-LGPD';

-- sinais, com evidência e rascunho; parte de uma operação do S10 com o perfil
insert into banco_central.sinais (tipo, fonte, pessoa_id, empresa_id)
select 'troca_cargo', 'manual', id, empresa_id from banco_central.pessoas;
insert into banco_central.sinal_evidencias (sinal_id, fonte, trecho)
select s.id, 'manual', 'Trecho sobre ' || p.nome from banco_central.sinais s join banco_central.pessoas p on p.id = s.pessoa_id;
insert into banco_central.sinal_rascunhos (sinal_id, canal, texto)
select id, 'email', 'Rascunho' from banco_central.sinais;
insert into banco_central.s10_operacoes (chave, familia, empresa_chave, classificacao_origem, confianca, data_primeira_materia, regra_versao)
values ('op-lgpd', 'investimento', 'dominio:empresa-l.com.br', 'dito', 'alta', current_date, 'v1');
insert into banco_central.s10_operacao_partes (operacao_id, papel, nome, nome_chave, linkedin_url)
select o.id, 'captou', v.n, lower(v.n), v.u from banco_central.s10_operacoes o,
  (values ('Fulana Apagar', 'https://linkedin.com/in/Fulana-Apagar'), ('Beltrana Fica', 'https://linkedin.com/in/beltrana-fica')) v(n, u);

-- registros de fonte, responsáveis de marketing, lista
insert into banco_central.registros_fonte (fonte, lote, pessoa_id, dados)
select 'apollo', 'teste', id, jsonb_build_object('nome', nome) from banco_central.pessoas;
insert into banco_central.responsaveis_marketing (empresa_id, pessoa_id, nome, fonte)
select empresa_id, id, nome, 'teste' from banco_central.pessoas;

-- histórico de 2023 a 2026: a Fulana aparece no Pipedrive e no opt-out do HubSpot
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'p1', 'linkedin', 'https://linkedin.com/in/fulana-apagar', 'emails', jsonb_build_array('fulana.pessoal@gmail.com'),
    'empresa', 'Empresa L', 'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 30, 'YYYY-MM-DD')))),
  jsonb_build_object('id', 'p2', 'linkedin', 'https://linkedin.com/in/beltrana-fica', 'empresa', 'Empresa L',
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 30, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'hubspot', 'contatos', jsonb_build_array(
  jsonb_build_object('id', '9001', 'hubspot_id', 'hs-1', 'bloqueio', 'descadastro'))), null, 'teste') \gset ignorar_

-- fotos da Central: a Fulana em duas fotos, uma por linha e outra por célula
insert into banco_central.central_fotos (data, aba, conteudo, assinatura, linhas) values
 (current_date - 1, 'Fila', jsonb_build_array(
    jsonb_build_array('Nome', 'Perfil', 'E-mail', 'Empresa'),
    jsonb_build_array('Fulana Apagar', 'https://www.linkedin.com/in/fulana-apagar/', 'fulana@empresa-l.com.br', 'Empresa L'),
    jsonb_build_array('Beltrana Fica', 'https://www.linkedin.com/in/beltrana-fica/', 'beltrana@empresa-l.com.br', 'Empresa L')), 'x', 3),
 (current_date - 2, 'Estratégias', jsonb_build_object('linhas', jsonb_build_array(
    jsonb_build_object('contato', 'FULANA APAGAR', 'chave', 'linkedin:fulana-apagar', 'obs', 'Empresa L'))), 'y', 1),
 (current_date - 3, 'Outra', '[["nada da Fulana aqui"]]'::jsonb, 'z', 1);

do $$
declare
  f bigint := pg_temp.pessoa('fulana-apagar');
  b bigint := pg_temp.pessoa('beltrana-fica');
  r jsonb; n int; antes_b jsonb;
begin
  assert (select count(*) from banco_central.auditoria where antes ->> 'pessoa_id' = f::text or depois ->> 'pessoa_id' = f::text
          or (tabela = 'pessoas' and chave ->> 'id' = f::text)) > 5, 'a pessoa deixou rastro na auditoria antes da exclusão';
  select jsonb_build_object(
    'inscricoes', (select count(*) from banco_central.inscricoes where pessoa_id = b),
    'toques', (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.pessoa_id = b),
    'sinais', (select count(*) from banco_central.sinais where pessoa_id = b),
    'partes', (select count(*) from banco_central.s10_operacao_partes where nome = 'Beltrana Fica'),
    'historico', (select count(*) from banco_central.abordagens_historicas a join banco_central.v_historico_pessoa h on h.contato_id = a.contato_id where h.pessoa_id = b),
    'auditoria', (select count(*) from banco_central.auditoria where antes ->> 'pessoa_id' = b::text or depois ->> 'pessoa_id' = b::text)) into antes_b;

  -- entradas inválidas
  begin perform banco_central.apagar_pessoa_lgpd(f, '', 'growth'); assert false, 'sem motivo deveria falhar';
  exception when raise_exception then null; end;
  begin perform banco_central.apagar_pessoa_lgpd(-1, 'pedido do titular', 'growth'); assert false, 'pessoa inexistente deveria falhar';
  exception when raise_exception then null; end;

  r := banco_central.apagar_pessoa_lgpd(f, 'pedido do titular por e-mail, protocolo 1', 'growth');
  raise notice 'contagens: %', r;
  assert (r ->> 'pessoas')::int = 1 and (r ->> 'inscricoes')::int = 1 and (r ->> 'toques')::int = 1
     and (r ->> 'respostas')::int = 1 and (r ->> 'reunioes')::int = 1 and (r ->> 'relacionamentos')::int = 1
     and (r ->> 'relacionamento_interacoes')::int = 1 and (r ->> 'sinais')::int = 1 and (r ->> 's10_operacao_partes')::int = 1
     and (r ->> 'registros_fonte')::int = 1 and (r ->> 'responsaveis_marketing')::int = 1 and (r ->> 'contatos')::int = 1
     and (r ->> 'abordagens_historicas')::int = 1 and (r ->> 'historico_so_bloqueio')::int = 2 and (r ->> 'fotos')::int = 2,
     'contagens: ' || r;
  assert r::text !~* 'fulana', 'as contagens não levam dado';
  raise notice 'LGPD: a exclusão apaga outbound, sinais, S10, fontes e a pessoa, mesmo com a cadência fechada';

  -- nada sobra nas tabelas
  assert not exists (select 1 from banco_central.pessoas where id = f or nome ilike '%fulana%'), 'pessoa';
  assert not exists (select 1 from banco_central.contatos where valor ilike '%fulana%'), 'contatos';
  assert not exists (select 1 from banco_central.inscricoes where pessoa_id = f or chave_contato ilike '%fulana%'), 'inscrições';
  assert not exists (select 1 from banco_central.toques where texto ilike '%fulana%'), 'toques';
  assert not exists (select 1 from banco_central.relacionamentos where pessoa_id = f or contexto ilike '%fulana%'), 'relacionamentos';
  assert not exists (select 1 from banco_central.sinais where pessoa_id = f), 'sinais';
  assert not exists (select 1 from banco_central.sinal_evidencias where trecho ilike '%fulana%'), 'evidências';
  assert not exists (select 1 from banco_central.s10_operacao_partes where nome ilike '%fulana%' or linkedin_url ilike '%fulana%'), 'partes do S10';
  assert not exists (select 1 from banco_central.registros_fonte where pessoa_id = f or dados::text ilike '%fulana%'), 'registros de fonte';
  assert not exists (select 1 from banco_central.responsaveis_marketing where nome ilike '%fulana%'), 'responsáveis de marketing';

  -- histórico: só o bloqueio, sem chave, empresa, datas nem o id da fonte
  assert (select count(*) from banco_central.historico_contatos where bloqueio = 'eliminacao_lgpd') = 2, 'histórico com o bloqueio';
  assert not exists (select 1 from banco_central.historico_contatos
                      where bloqueio = 'eliminacao_lgpd'
                        and (chave_linkedin is not null or emails <> '{}' or apollo_id is not null or hubspot_id is not null
                             or empresa_nome is not null or id_na_fonte !~ '^lgpd:[0-9a-f]{64}$')), 'histórico sem dado';
  assert not exists (select 1 from banco_central.historico_contatos where row_to_json(historico_contatos)::text ilike '%fulana%'), 'histórico sem o nome';
  assert not exists (select 1 from banco_central.abordagens_historicas a join banco_central.historico_contatos h on h.id = a.contato_id
                      where h.bloqueio = 'eliminacao_lgpd'), 'histórico sem datas';
  raise notice 'LGPD: o histórico de 2023 a 2026 fica só com o bloqueio';

  -- fotos: nome, perfil, chave e e-mail viram [removido]; o resto da foto continua
  assert not exists (select 1 from banco_central.central_fotos where conteudo::text ilike '%fulana%' and aba <> 'Outra'), 'fotos';
  assert (select conteudo -> 1 ->> 3 = 'Empresa L' and conteudo -> 2 ->> 0 = 'Beltrana Fica' and assinatura = md5(conteudo::text)
            from banco_central.central_fotos where aba = 'Fila'), 'a foto guarda o resto e a assinatura nova';
  assert (select conteudo ->> 'linhas' = '[{"obs": "Empresa L", "chave": "[removido]", "contato": "[removido]"}]' from banco_central.central_fotos where aba = 'Estratégias'),
    'a foto em objeto também: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Estratégias');
  assert (select conteudo::text = '[["nada da Fulana aqui"]]' from banco_central.central_fotos where aba = 'Outra'),
    'só troca o valor igual ao nome inteiro, não o texto que só cita o primeiro nome';
  raise notice 'LGPD: nome, perfil e e-mail somem das fotos da Central; o resto da foto fica';

  -- auditoria: nenhum registro com dado da pessoa; fica um, só com contagens
  assert not exists (select 1 from banco_central.auditoria where coalesce(antes::text, '') || coalesce(depois::text, '') ilike '%fulana%'), 'auditoria com o nome';
  assert not exists (select 1 from banco_central.auditoria where antes ->> 'pessoa_id' = f::text or depois ->> 'pessoa_id' = f::text), 'auditoria com o id';
  assert (select count(*) from banco_central.auditoria where tabela = 'pessoas' and chave ->> 'id' = f::text) = 1, 'um registro da exclusão';
  assert (select antes is null and depois = r and origem like 'apagar_pessoa_lgpd: %' from banco_central.auditoria
           where tabela = 'pessoas' and chave ->> 'id' = f::text), 'o registro da exclusão só tem contagens';
  raise notice 'LGPD: a auditoria fica sem o dado, com um registro só de contagens';

  -- lápide: só hash, uma por chave (perfil, 2 e-mails, Apollo, HubSpot, 2 registros do histórico)
  assert (select count(*) from banco_central.lapides where motivo = 'eliminacao_lgpd') = 7,
    'lápides: ' || (select count(*) from banco_central.lapides);
  assert not exists (select 1 from banco_central.lapides where chave_hash !~ '^[0-9a-f]{64}$'), 'lápide só com hash';
  assert banco_central.tem_lapide(array['linkedin:fulana-apagar']) and banco_central.tem_lapide(array['email:fulana@empresa-l.com.br'])
     and banco_central.tem_lapide(array['email:fulana.pessoal@gmail.com']) and banco_central.tem_lapide(array['apollo:apo-1'])
     and banco_central.tem_lapide(array['hubspot:hs-1']) and banco_central.tem_lapide(array['historico:pipedrive:p1']), 'chaves da lápide';
  assert not banco_central.tem_lapide(array['linkedin:beltrana-fica', 'email:beltrana@empresa-l.com.br']), 'a outra pessoa não tem lápide';
  raise notice 'LGPD: a lápide guarda só o hash de cada chave da pessoa';

  -- a outra pessoa não foi tocada
  assert antes_b = jsonb_build_object(
    'inscricoes', (select count(*) from banco_central.inscricoes where pessoa_id = b),
    'toques', (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.pessoa_id = b),
    'sinais', (select count(*) from banco_central.sinais where pessoa_id = b),
    'partes', (select count(*) from banco_central.s10_operacao_partes where nome = 'Beltrana Fica'),
    'historico', (select count(*) from banco_central.abordagens_historicas a join banco_central.v_historico_pessoa h on h.contato_id = a.contato_id where h.pessoa_id = b),
    'auditoria', (select count(*) from banco_central.auditoria where antes ->> 'pessoa_id' = b::text or depois ->> 'pessoa_id' = b::text)),
    'a outra pessoa mudou: ' || antes_b;
  assert (select count(*) from banco_central.central_fotos where conteudo::text ilike '%beltrana%') = 1, 'a outra pessoa continua na foto';
  raise notice 'LGPD: a outra pessoa da mesma empresa e cadência fica como estava';
end $$;

-- nenhuma carga recria a pessoa: a trava recusa e não mostra o dado
do $$
declare m text;
begin
  begin
    insert into banco_central.pessoas (chave, nome) values ('linkedin:fulana-apagar', 'Fulana Apagar');
    assert false, 'a pessoa voltou pela chave';
  exception when check_violation then get stacked diagnostics m = message_text;
    assert m like 'Lápide:%' and m !~* 'fulana', 'mensagem da trava: ' || m;
  end;
  begin
    insert into banco_central.pessoas (chave, nome, linkedin_url) values ('linkedin_md5:abc', 'Outro Nome', 'https://linkedin.com/in/fulana-apagar');
    assert false, 'a pessoa voltou pelo perfil, com outra chave';
  exception when check_violation then null; end;
  begin
    insert into banco_central.pessoas (chave, nome, apollo_id) values ('linkedin:outro-perfil', 'Outro', 'apo-1');
    assert false, 'a pessoa voltou pelo id do Apollo';
  exception when check_violation then null; end;
  begin
    update banco_central.pessoas set hubspot_id = 'hs-1' where chave = 'linkedin:beltrana-fica';
    assert false, 'a pessoa voltou pelo id do HubSpot numa atualização';
  exception when check_violation then null; end;
  begin
    insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
    select id, 'email', ' FULANA@empresa-l.com.br', 'teste' from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
    assert false, 'o e-mail voltou';
  exception when check_violation then null; end;
  -- telefone e e-mail de outra pessoa passam
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
  select id, 'telefone', '11 0000-0000', 'teste' from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
  insert into banco_central.pessoas (chave, nome) values ('linkedin:pessoa-nova', 'Pessoa Nova');
  raise notice 'LGPD: a trava recusa a volta pelo perfil, e-mail, Apollo e HubSpot, sem mostrar o dado';
end $$;

-- a carga do histórico pula e conta, pelo perfil, e-mail, ids e registro na fonte
do $$
declare r jsonb;
begin
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'p1', 'empresa', 'Empresa L'),
    jsonb_build_object('id', 'x1', 'linkedin', 'https://linkedin.com/in/Fulana-Apagar'),
    jsonb_build_object('id', 'x2', 'emails', jsonb_build_array('fulana.pessoal@gmail.com')),
    jsonb_build_object('id', 'x3', 'apollo_id', 'apo-1', 'empresa', 'Empresa L'),
    jsonb_build_object('id', 'x4', 'hubspot_id', 'hs-1', 'empresa', 'Empresa L'),
    jsonb_build_object('id', 'x5', 'linkedin', 'https://linkedin.com/in/pessoa-limpa')
  )), null, 'teste');
  assert (r ->> 'fora_por_lapide')::int = 5 and (r ->> 'contatos_novos')::int = 1, 'carga do histórico: ' || r;
  raise notice 'LGPD: a carga do histórico pula quem tem lápide, por qualquer chave';
end $$;

-- a função não tem acesso de fora
do $$
begin
  assert not has_function_privilege('anon', 'banco_central.apagar_pessoa_lgpd(bigint,text,text)', 'execute')
     and not has_function_privilege('authenticated', 'banco_central.apagar_pessoa_lgpd(bigint,text,text)', 'execute')
     and not has_function_privilege('service_role', 'banco_central.apagar_pessoa_lgpd(bigint,text,text)', 'execute')
     and not has_function_privilege('anon', 'banco_central.tem_lapide(text[])', 'execute'), 'acesso';
  raise notice 'LGPD: a exclusão e a lápide sem acesso de fora';
end $$;
