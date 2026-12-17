\set ON_ERROR_STOP on
-- Exclusão de pessoa por LGPD (migração lgpd_1, MOT-292). Dados inventados.
-- Confere: nada da pessoa sobra nas tabelas, na auditoria e nas fotos; a lápide existe só
-- com hash e segredo; nenhuma carga recria a pessoa (a cópia diária pula e conta); o
-- histórico fica só com o bloqueio; a outra pessoa da mesma empresa e cadência fica como
-- estava. E os casos da revisão independente: inscrição sem pessoa, registro juntado,
-- chave em comum, outbound de outra pessoa, e-mail parecido na foto, perfil com símbolo,
-- histórico de segundo grau, chaves com outra grafia e texto livre para revisão.

insert into vault.decrypted_secrets (name, decrypted_secret) values ('motim_lapide_segredo', 'segredo só de teste') on conflict do nothing;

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
create function pg_temp.pessoa(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = k $$;

-- outbound: inscrição, toque, resposta, reunião e relacionamento das duas
insert into banco_central.estrategias (codigo, nome) values ('E-LGPD', 'Estratégia de teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select id, 'C-LGPD', 'Cadência de teste' from banco_central.estrategias where codigo = 'E-LGPD';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, p.id, p.empresa_id, p.chave from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-LGPD';
insert into banco_central.toques (inscricao_id, toque_n, nome, canal, texto, envio)
select id, 1, 'Toque 1', 'email', 'Oi, ' || chave_contato, 'enviado' from banco_central.inscricoes;
insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo)
select i.id, t.id, 'humana', case when i.chave_contato like '%beltrana%' then 'indicou Fulana Apagar para falar de PR' else 'respondeu' end
  from banco_central.inscricoes i join banco_central.toques t on t.inscricao_id = i.id;
insert into banco_central.reunioes (inscricao_id, resposta_id, situacao)
select r.inscricao_id, r.id, 'marcada' from banco_central.respostas r;
insert into banco_central.relacionamentos (pessoa_id, inscricao_id, contexto)
select pessoa_id, id, 'conversa com ' || chave_contato from banco_central.inscricoes;
insert into banco_central.relacionamento_interacoes (relacionamento_id, resumo, canal)
select id, 'falou de PR', 'email' from banco_central.relacionamentos;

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

-- da Beltrana, mas apontando para a Fulana: um toque com o sinal dela e um relacionamento
-- aberto a partir da inscrição dela (indicação)
insert into banco_central.toques (inscricao_id, toque_n, nome, canal, texto, envio, sinal_id)
select i.id, 2, 'Toque 2', 'email', 'Segundo toque', 'enviado', (select id from banco_central.sinais where pessoa_id = pg_temp.pessoa('linkedin:fulana-apagar'))
  from banco_central.inscricoes i where i.pessoa_id = pg_temp.pessoa('linkedin:beltrana-fica');
insert into banco_central.relacionamentos (pessoa_id, inscricao_id, estrategia_id, contexto)
select pg_temp.pessoa('linkedin:beltrana-fica'), i.id, (select id from banco_central.estrategias where codigo = 'E-LGPD'), 'indicada pela outra pessoa'
  from banco_central.inscricoes i where i.pessoa_id = pg_temp.pessoa('linkedin:fulana-apagar');

-- registros de fonte e responsáveis de marketing
insert into banco_central.registros_fonte (fonte, lote, pessoa_id, dados)
select 'apollo', 'teste', id, jsonb_build_object('nome', nome) from banco_central.pessoas;
insert into banco_central.responsaveis_marketing (empresa_id, pessoa_id, nome, fonte)
select empresa_id, id, nome, 'teste' from banco_central.pessoas;

-- registro em dobro (Sales Navigator), juntado à Fulana: o que sai fica na auditoria
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'salesnav:ACwFulana', 'Fulana Apagar', 'CMO', empresa_id, 'https://www.linkedin.com/sales/lead/ACwFulana' from banco_central.pessoas where chave = 'linkedin:fulana-apagar';
insert into banco_central.perfil_profissional (pessoa_id, resumo_sobre, ganchos, fonte)
select pg_temp.pessoa('salesnav:ACwFulana'), 'mora em Campinas', '{}', 'teste';
insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
select 'salesnav:ACwBeltrana', 'Beltrana Fica', 'CMO', empresa_id from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
insert into banco_central.perfil_profissional (pessoa_id, resumo_sobre, ganchos, fonte)
select pg_temp.pessoa('salesnav:ACwBeltrana'), 'mora em Santos', '{}', 'teste';
select banco_central.juntar_pessoas(pg_temp.pessoa('linkedin:fulana-apagar'), pg_temp.pessoa('salesnav:ACwFulana'), 'lote de pares', 'teste'),
       banco_central.juntar_pessoas(pg_temp.pessoa('linkedin:beltrana-fica'), pg_temp.pessoa('salesnav:ACwBeltrana'), 'lote de pares', 'teste') \gset ignorar_

-- perfil com símbolo: a chave vira linkedin_md5
insert into banco_central.pessoas (chave, nome) values ('linkedin:ciclana-%e2%9c%8a', 'Ciclana Simbolo');

-- histórico: Pipedrive (perfil e e-mail pessoal), opt-out do HubSpot (id) e dois de segundo
-- grau, que só casam por um e-mail de outro registro do histórico
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'p1', 'linkedin', 'https://linkedin.com/in/fulana-apagar', 'emails', jsonb_build_array('fulana.pessoal@gmail.com', 'marketing@empresa-l.com.br'),
    'empresa', 'Empresa L', 'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 30, 'YYYY-MM-DD')))),
  jsonb_build_object('id', 'p2', 'linkedin', 'https://linkedin.com/in/beltrana-fica', 'empresa', 'Empresa L',
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 30, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'hubspot', 'contatos', jsonb_build_array(
  jsonb_build_object('id', '9001', 'hubspot_id', 'hs-1', 'bloqueio', 'descadastro'))), null, 'teste') \gset ignorar_
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'rd_station', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'fulana.pessoal@gmail.com', 'emails', jsonb_build_array('fulana.pessoal@gmail.com', 'fulana.rd@outra.com.br'),
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 90, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'apollo', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'ap-77', 'emails', jsonb_build_array('fulana.rd@outra.com.br'), 'empresa', 'Outra',
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 60, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_

-- registro com um perfil antigo da Fulana e o e-mail que o banco atesta
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'p7', 'linkedin', 'https://linkedin.com/in/fulana-perfil-antigo', 'emails', jsonb_build_array('fulana@empresa-l.com.br'),
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 300, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_

-- duas pessoas que só existem no histórico e têm o mesmo e-mail de equipe
select banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
  jsonb_build_object('id', 'p5', 'linkedin', 'https://linkedin.com/in/cicrano-terceiro', 'emails', jsonb_build_array('marketing@empresa-l.com.br'),
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 40, 'YYYY-MM-DD')))),
  jsonb_build_object('id', 'p6', 'emails', jsonb_build_array('marketing@empresa-l.com.br', 'joao@empresa-l.com.br'), 'bloqueio', 'descadastro',
    'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date - 50, 'YYYY-MM-DD')))))), null, 'teste') \gset ignorar_

-- Central: a Fulana entra também numa aba sem perfil (inscrição sem pessoa, chave de nome)
create function pg_temp.carga_central(p_fotos jsonb, p_inscricoes jsonb) returns jsonb language sql as $$
  select banco_central.carga_central_diaria(jsonb_build_object(
    'abas_lidas', jsonb_build_array('Teste'), 'fotos', p_fotos,
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'E-CEN', 'nome', 'Central de teste', 'situacao', 'em_andamento',
      'aba_central', 'Teste', 'inicio', '2026-11-01', 'usa_hs', false)),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'E-CEN', 'cadencia_padrao', 'Padrão', 'copies', '[]'::jsonb,
      'inscricoes', p_inscricoes))), 'teste')
$$;
create function pg_temp.linha_central(p_nome text, p_slug text, p_url text, p_ref text) returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('cadencia', 'Padrão', 'nome', p_nome, 'empresa', 'Empresa L', 'cargo', 'CMO',
    'slug', p_slug, 'linkedin_url', p_url, 'ref', p_ref, 'andamento', 'em andamento',
    'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'T1', 'canal', 'email',
      'texto', 'Oi ' || split_part(p_nome, ' ', 1) || ', tudo bem?', 'envio', 'enviado', 'enviado_em', '2026-11-20', 'ref', p_ref || ':T1'))))
$$;
select pg_temp.carga_central('[]'::jsonb, jsonb_build_array(pg_temp.linha_central('Fulana Apagar', null, null, 'Teste!3'))) \gset ignorar_

-- fotos da Central
insert into banco_central.central_fotos (data, aba, conteudo, assinatura, linhas) values
 (current_date - 1, 'Fila', jsonb_build_array(
    jsonb_build_array('Nome', 'Perfil', 'E-mail', 'Empresa'),
    jsonb_build_array('Fulana Apagar', 'https://www.linkedin.com/in/fulana-apagar/', 'fulana@empresa-l.com.br', 'Empresa L'),
    jsonb_build_array('Beltrana Fica', 'https://www.linkedin.com/in/beltrana-fica/', 'beltrana@empresa-l.com.br', 'Empresa L'),
    jsonb_build_array('Joana Parecida', 'https://www.linkedin.com/in/fulana-apagar-2/', 'xfulana@empresa-l.com.br', 'Empresa L'),
    jsonb_build_array('Beltrana Fica', 'indicou fulana@empresa-l.com.br', 'beltrana@empresa-l.com.br', 'Empresa L'),
    jsonb_build_array('Beltrana Fica', 'Diretora', 'Fulana Apagar')), 'x', 6),
 (current_date - 4, 'Lista', '["fulana@empresa-l.com.br", "joao@empresa-l.com.br", "maria@empresa-l.com.br"]'::jsonb, 'w', 3),
 (current_date - 5, 'Cadência real', '[["Contatos", "", ""],
    ["Nome", "Fulana Apagar", "Beltrana Fica"],
    ["Empresa", "Empresa L", "Empresa L"],
    ["Cargo", "CMO", "Diretora"],
    ["LinkedIn", "https://www.linkedin.com/in/fulana-apagar/", "https://www.linkedin.com/in/beltrana-fica/"],
    ["Indicado por", "", "https://www.linkedin.com/in/fulana-apagar/"],
    ["Toque 1", "", ""],
    ["Copy", "Oi Fulana, tudo bem?", "Oi Beltrana, a Fulana Apagar indicou você"],
    ["Resposta", "Sou eu, me liga no 11 90000-0001", "ok"]]'::jsonb, 'g', 8),
 (current_date - 2, 'Estratégias', jsonb_build_object('linhas', jsonb_build_array(
    jsonb_build_object('contato', 'FULANA APAGAR', 'chave', 'linkedin:fulana-apagar', 'obs', 'Empresa L'),
    jsonb_build_object('contato', 'Beltrana Fica', 'chave', 'linkedin:beltrana-fica', 'obs', 'Empresa L'))), 'y', 2),
 (current_date - 6, 'Grade sem rótulo', '[["", "", ""],
    ["", "Ciclana Simbolo", "Beltrana Fica"],
    ["", "Empresa X", "Empresa L"],
    ["Cargo", "Diretora de RH", "Diretora"],
    ["Copy", "Oi Ciclana, tudo bem?", "Oi Beltrana"]]'::jsonb, 'h', 5),
 (current_date - 3, 'Outra', '[["nada da Fulana aqui", "Fulana Apagar"], ["Fulana", "x"]]'::jsonb, 'z', 2);

-- 1. Antes de apagar: conflito, motivo com dado e falta do segredo param sem mudar nada --
do $$
declare f bigint := pg_temp.pessoa('linkedin:fulana-apagar'); m text;
begin
  -- registro misturado na fonte: e-mail da Fulana com o id do HubSpot da Beltrana
  perform banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'misturado', 'emails', jsonb_build_array('fulana@empresa-l.com.br'), 'hubspot_id', 'hs-2', 'empresa', 'Empresa L'))), null, 'teste');
  begin
    perform banco_central.apagar_pessoa_lgpd(f, 'pedido do titular', 'growth');
    assert false, 'chave em comum deveria parar a exclusão';
  exception when check_violation then get stacked diagnostics m = message_text;
    assert m like 'Exclusão parada, nada foi apagado%' and m like '%"pessoa_id": ' || pg_temp.pessoa('linkedin:beltrana-fica') || '%'
       and m like '%hubspot%' and m !~* 'hs-2|fulana@|beltrana@', 'mensagem do conflito: ' || m;
  end;
  delete from banco_central.historico_contatos where id_na_fonte = 'misturado';
  -- mesmo nome e mesma empresa, com outra grafia e sem nenhuma chave em comum
  insert into banco_central.empresas (chave, chave_fraca, nome) values ('nome:empresa l ltda', true, 'Empresa L Ltda.');
  insert into banco_central.pessoas (chave, nome, empresa_id)
  values ('salesnav:ACwOutro', 'Fulána Apagar 🚀', (select id from banco_central.empresas where chave = 'nome:empresa l ltda'));
  begin
    perform banco_central.apagar_pessoa_lgpd(f, 'pedido do titular', 'growth');
    assert false, 'nome e empresa iguais deveriam parar a exclusão';
  exception when check_violation then get stacked diagnostics m = message_text;
    assert m like '%nome_e_empresa%' and m like '%"pessoa_id": ' || pg_temp.pessoa('salesnav:ACwOutro') || '%', 'mensagem: ' || m;
  end;
  -- conferido como outra pessoa: passa em p_outras_pessoas (testado abaixo, numa transação desfeita)
  begin
    perform banco_central.apagar_pessoa_lgpd(f, 'pedido do titular', 'growth', array[pg_temp.pessoa('salesnav:ACwOutro')]);
    raise exception 'desfaz' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  assert exists (select 1 from banco_central.pessoas where id = f), 'a exclusão de teste foi desfeita';
  delete from banco_central.pessoas where chave = 'salesnav:ACwOutro';
  -- não é conflito: mesmo nome sem empresa de um lado, perfis do LinkedIn diferentes, e
  -- "Me Ajuda" contra "Ajuda" (o sufixo só sai no fim)
  insert into banco_central.empresas (chave, chave_fraca, nome) values ('nome:me ajuda', true, 'Me Ajuda'), ('nome:ajuda', true, 'Ajuda');
  insert into banco_central.pessoas (chave, nome, empresa_id) values
    ('salesnav:ACwHomonimo', 'Fulana Apagar', null),
    ('linkedin:fulana-apagar-outra', 'Fulana Apagar', (select id from banco_central.empresas where nome = 'Empresa L'));
  assert banco_central.empresa_norm_lapide('Me Ajuda') <> banco_central.empresa_norm_lapide('Ajuda')
     and banco_central.empresa_norm_lapide('Empresa L Ltda.') = banco_central.empresa_norm_lapide('Empresa L')
     and banco_central.empresa_norm_lapide('Empresa L S/A') = banco_central.empresa_norm_lapide('Empresa L'), 'sufixo societário';
  raise notice 'LGPD: chave em comum ou nome e empresa iguais a outro registro param a exclusão e dizem os ids e o tipo, sem o valor';

  begin
    perform banco_central.apagar_pessoa_lgpd(f, 'pediu por fulana@empresa-l.com.br', 'growth');
    assert false, 'motivo com e-mail deveria falhar';
  exception when raise_exception then null; end;
  begin perform banco_central.apagar_pessoa_lgpd(f, '', 'growth'); assert false, 'sem motivo deveria falhar';
  exception when raise_exception then null; end;
  begin perform banco_central.apagar_pessoa_lgpd(-1, 'pedido do titular', 'growth'); assert false, 'pessoa inexistente deveria falhar';
  exception when raise_exception then null; end;
  delete from vault.decrypted_secrets;
  begin perform banco_central.apagar_pessoa_lgpd(f, 'pedido do titular', 'growth'); assert false, 'sem segredo deveria falhar';
  exception when raise_exception then get stacked diagnostics m = message_text; assert m like '%motim_lapide_segredo%', m; end;
  insert into vault.decrypted_secrets (name, decrypted_secret) values ('motim_lapide_segredo', 'segredo só de teste');
  assert exists (select 1 from banco_central.pessoas where id = f) and not exists (select 1 from banco_central.lapides), 'nada mudou';
  raise notice 'LGPD: motivo com dado, pessoa inexistente e falta do segredo param antes de mudar qualquer coisa';
end $$;

-- 2. A exclusão ---------------------------------------------------------------------------
create temp table b_antes as
select (select count(*) from banco_central.inscricoes where pessoa_id = b) inscricoes,
       (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.pessoa_id = b) toques,
       (select count(*) from banco_central.respostas r join banco_central.inscricoes i on i.id = r.inscricao_id where i.pessoa_id = b) respostas,
       (select count(*) from banco_central.relacionamentos where pessoa_id = b) relacionamentos,
       (select count(*) from banco_central.sinais where pessoa_id = b) sinais,
       (select count(*) from banco_central.s10_operacao_partes where nome = 'Beltrana Fica') partes,
       (select count(*) from banco_central.abordagens_historicas a join banco_central.v_historico_pessoa h on h.contato_id = a.contato_id where h.pessoa_id = b) historico,
       (select count(*) from banco_central.auditoria where antes ->> 'pessoa_id' = b::text or depois ->> 'pessoa_id' = b::text
          or (tabela = 'pessoas' and chave ->> 'id' = b::text)) auditoria
  from (select pg_temp.pessoa('linkedin:beltrana-fica') b) x;

do $$
declare
  f bigint := pg_temp.pessoa('linkedin:fulana-apagar');
  c bigint := pg_temp.pessoa((select chave from banco_central.pessoas where nome = 'Ciclana Simbolo'));
  r jsonb; r2 jsonb;
begin
  assert (select chave like 'linkedin_md5:%' from banco_central.pessoas where id = c), 'o perfil com símbolo vira linkedin_md5';
  r := banco_central.apagar_pessoa_lgpd(f, 'pedido do titular por e-mail, protocolo 1', 'growth');
  raise notice 'contagens: %', r - 'citacoes_para_revisar';
  raise notice 'para revisar: %', r -> 'citacoes_para_revisar';
  assert (r ->> 'pessoas')::int = 1 and (r ->> 'registros_juntados')::int = 1
     and (r ->> 'inscricoes')::int = 2 and (r ->> 'toques')::int = 2 and (r ->> 'respostas')::int = 1 and (r ->> 'reunioes')::int = 1
     and (r ->> 'relacionamentos')::int = 1 and (r ->> 'relacionamento_interacoes')::int = 1 and (r ->> 'sinais')::int = 1
     and (r ->> 'toques_de_outros_sem_sinal')::int = 1 and (r ->> 'relacionamentos_de_outros_sem_inscricao')::int = 1
     and (r ->> 's10_operacao_partes')::int = 1 and (r ->> 'registros_fonte')::int = 1 and (r ->> 'responsaveis_marketing')::int = 1
     and (r ->> 'abordagens_historicas')::int = 2 and (r ->> 'historico_so_bloqueio')::int = 3 and (r ->> 'fotos')::int = 5
     and (r ->> 'chaves_compartilhadas_puladas')::int = 2,
     'contagens: ' || r;
  assert (r -> 'citacoes_para_revisar' -> 'historico_contatos_com_chave_dela' ->> 'quantidade')::int = 4,
    'registros do histórico com chave dela vão para revisão (p5, p6, p7 e o de empresa): ' || (r -> 'citacoes_para_revisar')::text;
  assert exists (select 1 from banco_central.pessoas where chave in ('salesnav:ACwHomonimo', 'linkedin:fulana-apagar-outra')), 'homônimos ficam';
  delete from banco_central.pessoas where chave in ('salesnav:ACwHomonimo', 'linkedin:fulana-apagar-outra');
  assert (r -> 'citacoes_para_revisar' -> 'respostas' ->> 'quantidade')::int = 1
     and (r -> 'citacoes_para_revisar' -> 'auditoria' ->> 'quantidade')::int >= 1
     and (r -> 'citacoes_para_revisar' -> 'pessoas' ->> 'quantidade')::int = 2
     and (r -> 'citacoes_para_revisar' -> 'central_fotos' ->> 'quantidade')::int = 1,
     'a resposta da Beltrana que cita a Fulana, o registro dela na auditoria e os dois homônimos vão para revisão: ' || r::text;
  assert (r - 'citacoes_para_revisar')::text !~* 'fulana', 'as contagens não levam dado';
  assert coalesce(current_setting('app.apagar_de_vez', true), '') = '' and coalesce(current_setting('app.destravar', true), '') = '',
    'a exclusão desliga as chaves de apagar de vez e destravar';
  r2 := banco_central.apagar_pessoa_lgpd(c, 'pedido do titular, protocolo 2', 'growth');
  raise notice 'LGPD: apaga outbound (inclusive a inscrição sem pessoa), sinais, S10, fontes, o registro juntado e a pessoa';
end $$;

-- 3. Nada sobra --------------------------------------------------------------------------
do $$
begin
  assert not exists (select 1 from banco_central.pessoas where nome ilike '%fulana%' or nome ilike '%ciclana%'), 'pessoa';
  assert not exists (select 1 from banco_central.contatos where valor ilike '%fulana%'), 'contatos';
  assert not exists (select 1 from banco_central.inscricoes where chave_contato ilike '%fulana%'), 'inscrições';
  assert not exists (select 1 from banco_central.toques where texto ilike '%fulana%'), 'toques';
  assert not exists (select 1 from banco_central.relacionamentos where contexto ilike '%fulana%'), 'relacionamentos';
  assert not exists (select 1 from banco_central.sinal_evidencias where trecho ilike '%fulana%'), 'evidências';
  assert not exists (select 1 from banco_central.perfil_profissional where resumo_sobre ilike '%campinas%'), 'perfil do registro juntado';
  assert not exists (select 1 from banco_central.s10_operacao_partes where nome ilike '%fulana%'), 'partes do S10';
  assert not exists (select 1 from banco_central.registros_fonte where dados::text ilike '%fulana%'), 'registros de fonte';
  assert not exists (select 1 from banco_central.responsaveis_marketing where nome ilike '%fulana%'), 'responsáveis de marketing';

  -- histórico: só o bloqueio, com id aleatório, inclusive os de segundo grau
  assert (select count(*) from banco_central.historico_contatos where bloqueio = 'eliminacao_lgpd') = 3, 'histórico com o bloqueio';
  assert not exists (select 1 from banco_central.historico_contatos where id_na_fonte <> 'p7' and row_to_json(historico_contatos)::text ~* 'fulana-apagar|fulana.pessoal|hs-1|9001'), 'histórico sem dado';
  -- de outras pessoas: o Apollo que só casa pelo e-mail de empresa do registro da RD, o
  -- Cicrano e o João (e-mail de equipe em comum) ficam como estavam
  assert (select count(*) from banco_central.historico_contatos h join banco_central.abordagens_historicas a on a.contato_id = h.id
           where h.id_na_fonte in ('ap-77', 'p5', 'p6', 'p7')) = 4, 'registros de outro perfil ou de outras pessoas ficam intactos (vão para revisão)';
  assert (select bloqueio = 'descadastro' and emails @> array['marketing@empresa-l.com.br'] from banco_central.historico_contatos where id_na_fonte = 'p6'), 'o João fica com o bloqueio dele';
  assert not exists (select 1 from banco_central.historico_contatos where bloqueio = 'eliminacao_lgpd'
                       and (empresa_nome is not null or id_na_fonte !~ '^lgpd:[0-9a-f-]{36}$')), 'id aleatório e sem empresa';
  assert not exists (select 1 from banco_central.abordagens_historicas a join banco_central.historico_contatos h on h.id = a.contato_id
                      where h.bloqueio = 'eliminacao_lgpd'), 'histórico sem datas';
  raise notice 'LGPD: o histórico da pessoa fica só com o bloqueio, inclusive o de e-mail pessoal; o de outras pessoas com chave em comum fica intacto';

  -- fotos: a linha da Fulana sai inteira; o resto fica, inclusive o e-mail e o perfil parecidos
  assert (select conteudo -> 1 = '["[removido]", "[removido]", "[removido]", "[removido]"]'::jsonb
             and conteudo -> 2 ->> 0 = 'Beltrana Fica' and conteudo -> 2 ->> 2 = 'beltrana@empresa-l.com.br'
             and conteudo -> 3 = '["Joana Parecida", "https://www.linkedin.com/in/fulana-apagar-2/", "xfulana@empresa-l.com.br", "Empresa L"]'::jsonb
             and conteudo -> 4 = '["Beltrana Fica", "[removido]", "beltrana@empresa-l.com.br", "Empresa L"]'::jsonb
             and conteudo -> 5 = '["Beltrana Fica", "Diretora", "[removido]"]'::jsonb
             and assinatura = md5(conteudo::text)
            from banco_central.central_fotos where aba = 'Fila'), 'foto Fila: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Fila');
  assert (select conteudo -> 'linhas' -> 0 = '{"obs": "[removido]", "chave": "[removido]", "contato": "[removido]"}'::jsonb
             and conteudo -> 'linhas' -> 1 ->> 'contato' = 'Beltrana Fica' from banco_central.central_fotos where aba = 'Estratégias'),
    'foto em objeto: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Estratégias');
  assert (select conteudo = '[["nada da Fulana aqui", "[removido]"], ["Fulana", "x"]]'::jsonb from banco_central.central_fotos where aba = 'Outra'),
    'nome completo fora da primeira coluna: sai só a célula; o primeiro nome sozinho fica: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Outra');
  assert (select conteudo = '["[removido]", "joao@empresa-l.com.br", "maria@empresa-l.com.br"]'::jsonb from banco_central.central_fotos where aba = 'Lista'),
    'lista simples: só a célula dela: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Lista');
  assert (select conteudo = '[["Contatos", "", ""],
    ["Nome", "[removido]", "Beltrana Fica"],
    ["Empresa", "[removido]", "Empresa L"],
    ["Cargo", "[removido]", "Diretora"],
    ["LinkedIn", "[removido]", "https://www.linkedin.com/in/beltrana-fica/"],
    ["Indicado por", "", "[removido]"],
    ["Toque 1", "", ""],
    ["Copy", "[removido]", "Oi Beltrana, a Fulana Apagar indicou você"],
    ["Resposta", "[removido]", "ok"]]'::jsonb from banco_central.central_fotos where aba = 'Cadência real'),
    'aba de cadência: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Cadência real');
  -- o texto livre que só cita o nome fica na foto e vai para revisão manual (decisão do growth)
  assert (select conteudo = '[["", "", ""],
    ["", "[removido]", "Beltrana Fica"],
    ["", "[removido]", "Empresa L"],
    ["Cargo", "[removido]", "Diretora"],
    ["Copy", "[removido]", "Oi Beltrana"]]'::jsonb from banco_central.central_fotos where aba = 'Grade sem rótulo'),
    'grade sem rótulo: a coluna da pessoa sem perfil sai pela segunda linha: '
      || (select conteudo::text from banco_central.central_fotos where aba = 'Grade sem rótulo');
  raise notice 'LGPD: a linha da pessoa sai da foto (na aba de cadência, a coluna inteira); na de outra pessoa, só a célula que a cita; e-mail e perfil parecidos ficam';

  -- auditoria: nenhum registro com dado da Fulana nem do registro juntado; um só com contagens
  -- (fica só o registro da resposta da Beltrana que cita a Fulana: vai para revisão manual)
  assert not exists (select 1 from banco_central.auditoria where coalesce(antes::text, '') || coalesce(depois::text, '') ~* 'fulana|campinas|ACwFulana|ciclana'
                       and coalesce(depois ->> 'resumo', '') not like 'indicou %'
                       and coalesce(antes ->> 'chave', depois ->> 'chave', '') not in ('salesnav:ACwHomonimo', 'linkedin:fulana-apagar-outra')
                       and coalesce(antes ->> 'pessoa_id', depois ->> 'pessoa_id', '') not in
                           (select chave ->> 'id' from banco_central.auditoria where tabela = 'pessoas'
                             and coalesce(antes ->> 'chave', depois ->> 'chave') in ('salesnav:ACwHomonimo', 'linkedin:fulana-apagar-outra'))),
    'auditoria com dado: ' || (select string_agg(tabela || '/' || operacao, ', ') from banco_central.auditoria
                                where coalesce(antes::text, '') || coalesce(depois::text, '') ~* 'fulana|campinas|ACwFulana|ciclana'
                                  and coalesce(depois ->> 'resumo', '') not like 'indicou %'
                                  and coalesce(antes ->> 'chave', depois ->> 'chave', '') not in ('salesnav:ACwHomonimo', 'linkedin:fulana-apagar-outra'));
  assert (select count(*) from banco_central.auditoria where origem like 'apagar_pessoa_lgpd: %' and antes is null) = 2, 'um registro por exclusão';
  assert exists (select 1 from banco_central.auditoria where coalesce(antes::text, '') ~ 'Santos'), 'a auditoria do registro juntado da Beltrana fica';
  raise notice 'LGPD: a auditoria fica sem o dado, inclusive do registro juntado; a junção da outra pessoa na mesma transação fica';

  -- lápide: hash com segredo, uma por chave
  assert not exists (select 1 from banco_central.lapides where chave_hash !~ '^[0-9a-f]{64}$' or versao_hash <> 1), 'lápide só com hash';
  assert not exists (select 1 from banco_central.lapides where chave_hash = encode(sha256(convert_to('linkedin:fulana-apagar', 'UTF8')), 'hex')),
    'o hash leva o segredo: sha256 puro não bate';
  assert banco_central.tem_lapide(array['linkedin:fulana-apagar']) and banco_central.tem_lapide(array['email:fulana@empresa-l.com.br'])
     and banco_central.tem_lapide(array['email:fulana.pessoal@gmail.com'])
     and banco_central.tem_lapide(array['apollo:apo-1']) and banco_central.tem_lapide(array['hubspot:hs-1'])
     and banco_central.tem_lapide(array['salesnav:ACwFulana']) and banco_central.tem_lapide(array['nome:fulana apagar|empresa l'])
     and banco_central.tem_lapide(banco_central.chaves_lapide(null, null, null, null, array['nome:Fulána Apagar|Empresa L Ltda.']))
     and banco_central.tem_lapide(array['historico:pipedrive:p1']) and banco_central.tem_lapide(array['historico:rd_station:fulana.pessoal@gmail.com']), 'chaves da lápide';
  assert not banco_central.tem_lapide(array['linkedin:beltrana-fica', 'email:beltrana@empresa-l.com.br', 'hubspot:hs-2', 'salesnav:ACwBeltrana']), 'a outra pessoa não tem lápide';
  assert not banco_central.tem_lapide(array['linkedin:fulana-perfil-antigo']), 'perfil de outro registro não entra (o registro vai para revisão)';
  assert not banco_central.tem_lapide(array['email:marketing@empresa-l.com.br', 'email:joao@empresa-l.com.br', 'linkedin:cicrano-terceiro',
                                            'email:fulana.rd@outra.com.br', 'historico:apollo:ap-77']), 'chaves compartilhadas e de outras pessoas ficam fora da lápide';
  -- lápide antiga (sha256 puro, versão 0) continua valendo
  insert into banco_central.lapides (chave_hash, motivo, versao_hash) values (encode(sha256(convert_to('linkedin:velha', 'UTF8')), 'hex'), 'pediu_nao_abordar', 0);
  assert banco_central.tem_lapide(array['linkedin:velha']), 'lápide antiga';
  raise notice 'LGPD: a lápide guarda o hash com segredo de cada chave da pessoa, sem as compartilhadas; a lápide antiga continua valendo';
end $$;

-- 4. A outra pessoa ----------------------------------------------------------------------
do $$
declare b bigint := pg_temp.pessoa('linkedin:beltrana-fica');
begin
  assert (select (inscricoes, toques, respostas, relacionamentos, sinais, partes, historico) = (1, 2, 1, 2, 1, 1, 1) from b_antes), 'antes: ' || (select row_to_json(b_antes)::text from b_antes);
  assert (select row(inscricoes, toques, respostas, relacionamentos, sinais, partes, historico) from b_antes) =
         row((select count(*) from banco_central.inscricoes where pessoa_id = b),
             (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.pessoa_id = b),
             (select count(*) from banco_central.respostas r join banco_central.inscricoes i on i.id = r.inscricao_id where i.pessoa_id = b),
             (select count(*) from banco_central.relacionamentos where pessoa_id = b),
             (select count(*) from banco_central.sinais where pessoa_id = b),
             (select count(*) from banco_central.s10_operacao_partes where nome = 'Beltrana Fica'),
             (select count(*) from banco_central.abordagens_historicas a join banco_central.v_historico_pessoa h on h.contato_id = a.contato_id where h.pessoa_id = b)),
    'a outra pessoa mudou';
  assert (select auditoria from b_antes) <= (select count(*) from banco_central.auditoria where antes ->> 'pessoa_id' = b::text or depois ->> 'pessoa_id' = b::text
          or (tabela = 'pessoas' and chave ->> 'id' = b::text)), 'a auditoria da outra pessoa ficou';
  assert (select sinal_id is null from banco_central.toques where toque_n = 2), 'o toque dela perde só o sinal';
  assert (select inscricao_id is null from banco_central.relacionamentos where contexto = 'indicada pela outra pessoa'), 'o relacionamento dela perde só a inscrição';
  update banco_central.pessoas set cargo = 'VP', linkedin_url = linkedin_url, hubspot_id = hubspot_id where id = b;
  raise notice 'LGPD: a outra pessoa fica como estava; o que dela apontava para cá perde só o ponteiro';
end $$;

-- 5. Nenhuma carga recria a pessoa --------------------------------------------------------
do $$
declare m text; r jsonb;
begin
  begin insert into banco_central.pessoas (chave, nome) values ('linkedin:fulana-apagar', 'Fulana Apagar'); assert false, 'pela chave';
  exception when check_violation then get stacked diagnostics m = message_text;
    assert m like 'Lápide:%' and m !~* 'fulana', 'mensagem da trava: ' || m; end;
  begin insert into banco_central.pessoas (chave, nome) values ('linkedin:Fulana-Apagar/', 'F'); assert false, 'chave com outra grafia';
  exception when check_violation then null; end;
  begin insert into banco_central.pessoas (chave, nome, linkedin_url) values ('outra:x', 'F', 'https://linkedin.com/in/fulana-apagar'); assert false, 'pelo perfil';
  exception when check_violation then null; end;
  begin insert into banco_central.pessoas (chave, nome) values ('salesnav:ACwFulana', 'F'); assert false, 'pela chave antiga do registro juntado';
  exception when check_violation then null; end;
  begin insert into banco_central.pessoas (chave, nome, apollo_id) values ('linkedin:outro-perfil', 'Outro', 'apo-1'); assert false, 'pelo Apollo';
  exception when check_violation then null; end;
  begin update banco_central.pessoas set hubspot_id = 'hs-1' where chave = 'linkedin:beltrana-fica'; assert false, 'pelo HubSpot';
  exception when check_violation then null; end;
  begin insert into banco_central.pessoas (chave, nome) values ('linkedin:ciclana-%e2%9c%8a', 'Ciclana Simbolo'); assert false, 'perfil com símbolo';
  exception when check_violation then null; end;
  begin
    insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
    select id, 'email', 'mailto:FULANA@empresa-l.com.br', 'teste' from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
    assert false, 'e-mail com mailto';
  exception when check_violation then null; end;
  begin
    insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
    select id, 'email', 'Fulana Apagar <fulana@empresa-l.com.br>', 'teste' from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
    assert false, 'e-mail com nome';
  exception when check_violation then null; end;
  begin
    insert into banco_central.inscricoes (cadencia_id, chave_contato)
    select id, 'nome:Fulana Apagar|Empresa L' from banco_central.cadencias where codigo = 'C-LGPD';
    assert false, 'inscrição pela chave de nome';
  exception when check_violation then null; end;
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
  select id, 'telefone', '11 0000-0000', 'teste' from banco_central.pessoas where chave = 'linkedin:beltrana-fica';
  insert into banco_central.pessoas (chave, nome) values ('linkedin:pessoa-nova', 'Pessoa Nova');
  raise notice 'LGPD: a trava recusa a volta por perfil, chaves antigas, e-mail em outra grafia, Apollo, HubSpot e inscrição, sem mostrar o dado';

  -- carga do histórico: pula e conta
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

-- 6. Cópia diária da Central com a pessoa ainda na planilha: pula, conta e tira da foto ---
do $$
declare r jsonb;
begin
  r := pg_temp.carga_central(
    jsonb_build_array(jsonb_build_object('aba', 'Teste', 'linhas', 3, 'conteudo', jsonb_build_array(
      jsonb_build_array('Nome', 'Perfil', 'Empresa'),
      jsonb_build_array('Fulana Apagar', 'https://www.linkedin.com/in/fulana-apagar/', 'Empresa L'),
      jsonb_build_array('Beltrana Fica', 'https://www.linkedin.com/in/beltrana-fica/', 'Empresa L'),
      jsonb_build_array('Fulana Apagar', 'fulana@empresa-l.com.br', 'Empresa L'),
      jsonb_build_array('Beltrana Fica', 'indicou fulana@empresa-l.com.br, ver depois', 'Empresa L'),
      jsonb_build_array('Fulana Apagar', 'Empresa L Ltda', ''))),
     jsonb_build_object('aba', 'Grade', 'linhas', 5, 'conteudo', '[["Contatos", "", "", ""],
        ["Nome", "Fulana Apagar", "Fulana Apagar", "Beltrana Fica"],
        ["Empresa", "Empresa L", "Empresa L Ltda.", "Empresa L"],
        ["LinkedIn", "https://www.linkedin.com/in/fulana-apagar/", "", "https://www.linkedin.com/in/beltrana-fica/"],
        ["Cargo", "CMO", "CMO", "Diretora"],
        ["Copy", "Oi Fulana", "Oi Fulana", "Oi Beltrana"]]'::jsonb)),
    jsonb_build_array(
      pg_temp.linha_central('Fulana Apagar', 'fulana-apagar', 'https://www.linkedin.com/in/fulana-apagar/', 'Grade!B'),
      pg_temp.linha_central('Fulana Apagar', null, null, 'Teste!3'),
      jsonb_set(pg_temp.linha_central('Fulana Apagar', null, null, 'Grade!C'), '{empresa}', '"Empresa L Ltda."'),
      pg_temp.linha_central('Ciclana Simbolo', 'ciclana-%e2%9c%8a', null, 'Teste!6'),
      pg_temp.linha_central('Beltrana Fica', 'beltrana-fica', 'https://www.linkedin.com/in/beltrana-fica/', 'Teste!4')));
  assert (r -> 'contagens' ->> 'fora_por_lapide')::int = 4 and (r -> 'contagens' ->> 'inscricoes_novas')::int = 1, 'cópia diária: ' || r;
  assert not exists (select 1 from banco_central.inscricoes where chave_contato ilike '%fulana%'), 'a inscrição não voltou';
  assert not exists (select 1 from banco_central.toques where texto ilike '%fulana%'), 'o toque não voltou';
  assert (select conteudo -> 1 = '["[removido]", "[removido]", "[removido]"]'::jsonb and conteudo -> 2 ->> 0 = 'Beltrana Fica'
             and conteudo -> 3 = '["[removido]", "[removido]", "[removido]"]'::jsonb
             and conteudo -> 4 = '["Beltrana Fica", "[removido]", "Empresa L"]'::jsonb
             and conteudo -> 5 = '["[removido]", "[removido]", "[removido]"]'::jsonb
            from banco_central.central_fotos where aba = 'Teste' and data = (now() at time zone 'America/Sao_Paulo')::date),
    'foto do dia: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Teste');
  assert (select conteudo = '[["Contatos", "", "", ""],
        ["Nome", "[removido]", "[removido]", "Beltrana Fica"],
        ["Empresa", "[removido]", "[removido]", "Empresa L"],
        ["LinkedIn", "[removido]", "", "https://www.linkedin.com/in/beltrana-fica/"],
        ["Cargo", "[removido]", "[removido]", "Diretora"],
        ["Copy", "[removido]", "[removido]", "Oi Beltrana"]]'::jsonb
             and assinatura <> md5(conteudo::text)
            from banco_central.central_fotos where aba = 'Grade'),
    'foto da grade: ' || (select conteudo::text from banco_central.central_fotos where aba = 'Grade');
  raise notice 'LGPD: a cópia diária pula quem tem lápide (também com outra grafia da empresa e com perfil com símbolo), conta, e tira da foto do dia a coluna (aba de cadência) ou a linha; a assinatura continua a da foto recebida';
end $$;

-- 7. Acesso -------------------------------------------------------------------------------
do $$
begin
  assert not has_function_privilege('anon', 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])', 'execute')
     and not has_function_privilege('authenticated', 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])', 'execute')
     and not has_function_privilege('service_role', 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])', 'execute')
     and not has_function_privilege('service_role', 'banco_central.segredo_lapide()', 'execute')
     and not has_function_privilege('anon', 'banco_central.tem_lapide(text[])', 'execute'), 'acesso';
  raise notice 'LGPD: a exclusão, o segredo e a lápide sem acesso de fora';
end $$;
