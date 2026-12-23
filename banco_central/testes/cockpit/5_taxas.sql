-- Ensaio da migração cockpit_5_taxas (MOT-522): cockpit.ler_taxas(dia) devolve pessoas tocadas, que responderam e com
-- reunião marcada em 30 dias, no time, por cadência e por qualificador, só para membro e sem dado de pessoa abordada.
-- Roda num banco com a saas_geo_1 a saas_geo_4, o banco_central mínimo das três etapas e a cockpit_1 a cockpit_5, numa
-- chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Só dados INVENTADOS: contas
-- teste-taxas*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000f…., qualificadores "Qualificador
-- Alfa" e "Qualificador Beta", e o dia 15/12/2026 (janela de 16/11 a 15/12).
--
-- Frase-sentinela em toda coluna de texto das 6 visões lidas que não é categoria, código ou qualificador, e na chave de
-- contato. O pessoa_id é 987654300 + n. Nem uma nem outro podem aparecer na saída (t6); o controle confere que estão nos
-- dados e que cada valor de check tem linha.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   t1 execute de ler_taxas só para authenticated: nem public, nem anon, nem service_role
--   t2 as funções de cockpit que authenticated executa são exatamente as 4 leituras; anon não executa nenhuma
--   t3 security definer, stable, search_path vazio, dono com bypassrls
--   t4 quem não é membro lê 0 linhas; anon nem executa (42501)
--   t5 membro, dia 15/12/2026: o JSON inteiro é o esperado (o porquê de cada linha está ao lado dos dados)
--   t6 sem PII: nem sentinela, nem pessoa_id, nem e-mail do campo de quem enviou; controle das sentinelas e dos checks
--   t7 o membro, logado, não lê o banco_central direto
--   t8 dia sem nenhum toque na janela: zeros e listas vazias, nunca nulo
--   t9 sem dia (null), a função usa ontem em São Paulo; um dia no futuro vira hoje
--   t10 "não quero" e opt-out entram na conta: a pessoa 1 está em cockpit.pessoas_bloqueadas() e é uma das que
--      responderam; controle: tirando os toques dela, somem uma tocada e uma resposta
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000f0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000f0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000f0003';
  sentinela constant text := 'SENTINELA-NAO-PODE-SAIR';
  base constant bigint := 987654300;
  lidas constant text[] := array['v_estrategias', 'v_cadencias', 'v_inscricoes', 'v_toques', 'v_respostas', 'v_reunioes'];
  livres constant text[] := array[
    'v_estrategias.codigo', 'v_estrategias.situacao', 'v_cadencias.situacao', 'v_cadencias.quem_envia',
    'v_inscricoes.gerou_reuniao', 'v_inscricoes.chave_contato', 'v_toques.envio', 'v_toques.enviado_por',
    'v_respostas.tipo', 'v_respostas.interesse', 'v_reunioes.situacao'];
  col record;
  saida jsonb; saida2 jsonb; esperado jsonb; n int; falhas text; t text; p jsonb;
begin
  insert into banco_central.v_estrategias (id, codigo, situacao) values
    (1, 'est_a', 'em_andamento'), (2, 'est_b', 'encerrada'), (3, 'est_c', 'planejada'), (4, 'est_d', 'em_pausa');
  -- a cadência maior tem o id maior: a ordem é por pessoas tocadas, não por id
  insert into banco_central.v_cadencias (id, estrategia_id, situacao, quem_envia) values
    (30, 1, 'em_andamento', null), (20, 2, 'encerrada', ' Qualificador Beta '), (10, null, 'em_pausa', '  '),
    (40, 3, 'planejada', 'Qualificador Gama');  -- sem toque: fora
  insert into banco_central.v_inscricoes (id, cadencia_id, pessoa_id, chave_contato, gerou_reuniao, excluido_em) values
    (100, 30, base + 1,  sentinela || '1', 'Não', null),
    (101, 30, base + 2,  sentinela || '2', 'Sim', null),
    (102, 30, base + 3,  sentinela || '3', 'Sem registro', null),
    (103, 30, base + 4,  sentinela || '4', null, null),
    (104, 30, base + 5,  sentinela || '5', 'Em agendamento', null),
    (105, 30, base + 6,  sentinela || '6', 'Sim', null),
    (106, 30, null,      sentinela || 'X', 'A confirmar', null),
    (107, 20, null,      sentinela || 'X', null, null),   -- a mesma pessoa sem ligação, em outra cadência
    (108, 30, base + 18, sentinela || '18', null, null),
    (109, 30, base + 19, sentinela || '19', null, null),
    (110, 30, base + 20, sentinela || '20', null, null),
    (111, 30, base + 3,  sentinela || '3', null, null),   -- segunda inscrição da pessoa 3 na mesma cadência
    (112, 30, null, null, null, null),                    -- sem pessoa e sem chave: cada inscrição é uma pessoa
    (113, 30, null, null, null, null),
    (200, 20, base + 7,  sentinela || '7', null, null),
    (201, 20, base + 8,  sentinela || '8', null, null),
    (202, 20, base + 9,  sentinela || '9', null, null),
    (203, 20, base + 1,  sentinela || '1', null, null),   -- a pessoa 1 também na cadência 20
    (300, 10, base + 10, sentinela || '10', null, null),
    (301, 10, base + 11, sentinela || '11', 'Sim', null),
    (302, 10, base + 12, sentinela || '12', 'Sim', null),
    (303, 10, base + 13, sentinela || '13', 'Sim', now()),  -- inscrição excluída: fora
    (304, 10, base + 14, sentinela || '14', 'Sim', null),
    (305, 10, base + 15, sentinela || '15', null, null),
    (120, 30, base + 21, sentinela || '21', null, null),
    (400, 50, base + 22, sentinela || '22', null, null);  -- cadência excluída (fora da visão): a pessoa foi abordada
  insert into banco_central.v_toques (id, inscricao_id, envio, enviado_em, enviado_por, excluido_em) values
    (1,  100, 'enviado', '2026-11-16 03:30+00', 'Qualificador Alfa', null),    -- 16/11 00:30 em SP: primeiro dia
    (2,  101, 'enviado', '2026-11-16 02:30+00', 'Qualificador Alfa', null),    -- 15/11 23:30 em SP: fora
    (3,  102, 'enviado', '2026-12-16 02:30+00', ' qualificador alfa ', null),  -- 15/12 23:30 em SP: dentro
    (4,  102, 'enviado', '2026-12-16 03:30+00', 'Qualificador Delta', null),   -- 16/12 em SP: fora
    (5,  103, 'enviado', '2026-12-01 03:00+00', null, null),
    (6,  104, 'enviado', '2026-12-05 03:00+00', null, null),
    (7,  104, 'planejado', '2026-12-10 03:00+00', null, null),
    (8,  105, 'enviado', '2026-12-05 03:00+00', '   ', null),
    (9,  106, 'enviado', '2026-12-06 03:00+00', 'exemplo/alguem', null),       -- sinal de endereço: sem qualificador
    (10, 107, 'enviado', '2026-12-07 03:00+00', null, null),
    (11, 108, 'enviado', null, null, null),                                    -- enviado sem data: fora
    (12, 109, 'enviado', '2026-12-03 03:00+00', null, null),
    (13, 109, 'enviado', '2026-12-04 03:00+00', null, now()),                  -- toque excluído
    (14, 110, 'enviado', '2026-11-10 03:00+00', null, null),                   -- antes da janela
    (15, 110, 'enviado', '2026-12-04 03:00+00', null, null),
    (16, 111, 'enviado', '2026-12-02 03:00+00', null, null),
    (17, 112, 'enviado', '2026-12-06 03:00+00', null, null),
    (18, 113, 'enviado', '2026-12-06 03:00+00', null, null),
    (20, 200, 'enviado', '2026-12-08 03:00+00', null, null),
    (21, 201, 'enviado', '2026-12-08 03:00+00', null, null),
    (22, 202, 'enviado', '2026-12-08 03:00+00', null, null),
    (23, 203, 'enviado', '2026-12-09 03:00+00', 'Qualificador Alfa', null),    -- o toque vale mais que a cadência
    (30, 300, 'enviado', '2026-12-10 03:00+00', 'alguem@exemplo.test', null),  -- cara de contato: sem qualificador
    (31, 301, 'planejado',   '2026-12-10 03:00+00', null, null),               -- só o enviado é toque
    (32, 301, 'nao_enviado', '2026-12-10 03:00+00', null, null),
    (33, 301, 'suspenso',    '2026-12-10 03:00+00', null, null),
    (34, 302, 'enviado', '2026-12-10 03:00+00', null, now()),                  -- toque excluído: fora
    (35, 303, 'enviado', '2026-12-10 03:00+00', null, null),
    (36, 304, 'enviado', '2026-12-10 03:00+00', repeat('n', 41), null),        -- comprido demais: sem qualificador
    (37, 305, 'enviado', '2026-12-11 03:00+00', null, null),
    (38, 305, 'enviado', '2026-12-12 03:00+00', 'Qualificador Beta', null),
    (40, 400, 'enviado', '2026-12-10 03:00+00', 'Qualificador 7', null),       -- algarismo, sem arroba: sem qualificador
    (50, 120, 'enviado', '2026-11-10 03:00+00', null, null),                   -- 1º toque antes da janela,
    (51, 120, 'enviado', '2026-12-04 03:00+00', null, null);                   -- resposta em 20/11 e toque de novo
  insert into banco_central.v_respostas (id, inscricao_id, toque_id, tipo, interesse, recebida_em, excluido_em) values
    (1,  100, 1,    'humana', 'nao', '2026-12-10 03:00+00', null),             -- "não quero" conta como resposta
    (2,  101, 2,    'humana', 'interessado', '2026-12-10 03:00+00', null),     -- pessoa sem toque na janela
    (3,  103, 5,    'humana', 'neutro', '2026-11-30 03:00+00', null),          -- antes do primeiro toque
    (4,  103, 5,    'humana', 'indicou', '2026-12-16 03:00+00', null),         -- depois do dia
    (5,  104, 7,    'humana', null, null, null),                               -- sem data, em toque planejado
    (6,  105, 8,    'humana', null, null, null),                               -- sem data, em toque enviado: vale a dele
    (7,  106, 9,    'automatica', null, '2026-12-08 03:00+00', null),
    (8,  109, 13,   'humana', null, null, null),                               -- sem data, em toque excluído
    (9,  110, 14,   'humana', null, null, null),                               -- sem data, em toque de antes da janela
    (10, 111, 16,   'humana', null, '2026-12-03 03:00+00', null),
    (11, 200, 20,   'registro_time', null, '2026-12-09 03:00+00', null),
    (12, 201, 21,   'humana', null, '2026-12-08 03:00+00', null),              -- no mesmo dia do toque
    (13, 202, 22,   'falha_entrega', null, '2026-12-09 03:00+00', null),
    (14, 300, 30,   'humana', null, '2026-12-11 03:00+00', now()),             -- resposta excluída
    (15, 304, null, 'humana', null, null, null),                               -- sem data e sem toque
    (16, 305, 37,   'humana', null, '2026-12-11 03:00+00', null),              -- antes do toque do Beta
    (17, 201, null, 'humana', null, '2026-12-01 03:00+00', null),              -- antes do toque; a 12, depois, vale
    (18, 112, 17,   'humana', null, '2026-12-16 02:30+00', null),              -- 15/12 23:30 em SP: dentro
    (50, 120, null, 'humana', null, '2026-11-20 03:00+00', null);              -- na janela, antes do 2º toque
  insert into banco_central.v_reunioes (id, inscricao_id, situacao, excluido_em) values
    (1, 200, 'marcada', null), (2, 201, 'realizada', null),
    (3, 202, 'nao_compareceu', null), (4, 202, 'cancelada', null), (5, 202, 'em_agendamento', null),
    (6, 300, 'marcada', now());
  insert into banco_central.pessoas (id, opt_out) values (base + 1, true);

  -- a sentinela em toda coluna de texto ou lista das visões lidas que não é livre
  for col in
    select c.table_name, c.column_name, c.data_type from information_schema.columns c
    where c.table_schema = 'banco_central' and c.table_name = any (lidas) and c.data_type in ('text', 'ARRAY')
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    execute format('update banco_central.%I set %I = %s', col.table_name, col.column_name,
      case col.data_type when 'ARRAY' then format('array[%L]', sentinela) else quote_literal(sentinela) end);
  end loop;

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-taxas@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-taxas@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-taxas-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-t-1',
     '{"email": "teste-taxas@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-t-2',
     '{"email": "teste-taxas@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-t-3',
     '{"email": "teste-taxas-senha@motim.cc", "email_verified": true}', now(), now());

  -- t1
  select count(*) into n from pg_proc f, aclexplode(f.proacl) a
  where f.oid = 'cockpit.ler_taxas(date)'::regprocedure and a.privilege_type = 'EXECUTE' and a.grantee <> f.proowner;
  r := r || jsonb_build_object('t1', case when n = 1
      and has_function_privilege('authenticated', 'cockpit.ler_taxas(date)', 'execute')
      and not has_function_privilege('anon', 'cockpit.ler_taxas(date)', 'execute')
      and not has_function_privilege('service_role', 'cockpit.ler_taxas(date)', 'execute')
    then 'ok' else 'FALHOU' end);

  -- t2
  select string_agg(f.proname, ',' order by f.proname) into t
  from pg_proc f where f.pronamespace = 'cockpit'::regnamespace and has_function_privilege('authenticated', f.oid, 'execute');
  r := r || jsonb_build_object('t2', case when t = 'ler_fila_do_dia,ler_painel_do_dia,ler_relacionamentos,ler_taxas'
      and not has_schema_privilege('authenticated', 'cockpit', 'create')
      and not has_schema_privilege('anon', 'cockpit', 'usage')
      and not exists (select 1 from pg_proc f where f.pronamespace = 'cockpit'::regnamespace
                                              and has_function_privilege('anon', f.oid, 'execute'))
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhuma)') end);

  -- t3
  r := r || jsonb_build_object('t3', case when (
      select f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']
             and (select rolbypassrls or rolsuper from pg_roles where oid = f.proowner)
      from pg_proc f where f.oid = 'cockpit.ler_taxas(date)'::regprocedure)
    then 'ok' else 'FALHOU' end);

  -- t4
  falhas := '';
  for p in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('quem', 'sem conta', 'claims', jsonb_build_object('role', 'authenticated')),
      jsonb_build_object('quem', 'outro domínio', 'claims', jsonb_build_object('sub', u_fora, 'role', 'authenticated')),
      jsonb_build_object('quem', 'e-mail e senha', 'claims', jsonb_build_object('sub', u_senha, 'role', 'authenticated'))))
  loop
    perform set_config('request.jwt.claims', (p -> 'claims')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from cockpit.ler_taxas('2026-12-15');
    execute 'reset role';
    if n <> 0 then falhas := falhas || ' ' || (p ->> 'quem') || ' leu ' || n || ';'; end if;
  end loop;
  begin
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    execute 'set local role anon';
    perform cockpit.ler_taxas('2026-12-15');
    execute 'reset role';
    falhas := falhas || ' anon executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  r := r || jsonb_build_object('t4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- t5: o JSON inteiro
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*), max(x.taxas::text)::jsonb into n, saida from cockpit.ler_taxas('2026-12-15') x;
  execute 'reset role';
  esperado := jsonb_build_object(
    'versao', 'cockpit_5', 'dia', '2026-12-15', 'de', '2026-11-16', 'escopo', 'time inteiro',
    -- responderam: 1, 3, 6, 8, 15, 21 e a inscrição 112; com reunião: 6, 7, 8 e 14; só resposta sem data: 5, 14 e 19
    'time', jsonb_build_object('tocadas', 18, 'responderam', 7, 'com_reuniao', 4, 'so_resposta_sem_data', 3),
    'por_cadencia', jsonb_build_array(
      jsonb_build_object('cadencia', 30, 'estrategia', 'est_a', 'situacao', 'em_andamento',
                         'tocadas', 11, 'responderam', 5, 'com_reuniao', 1),
      jsonb_build_object('cadencia', 20, 'estrategia', 'est_b', 'situacao', 'encerrada',
                         'tocadas', 5, 'responderam', 1, 'com_reuniao', 2),
      jsonb_build_object('cadencia', 10, 'estrategia', null, 'situacao', 'em_pausa',
                         'tocadas', 3, 'responderam', 1, 'com_reuniao', 1),
      jsonb_build_object('cadencia', 50, 'estrategia', null, 'situacao', null,
                         'tocadas', 1, 'responderam', 0, 'com_reuniao', 0)),
    'por_qualificador', jsonb_build_array(
      jsonb_build_object('qualificador', 'Qualificador Beta', 'tocadas', 5, 'responderam', 1, 'com_reuniao', 2),
      jsonb_build_object('qualificador', 'Qualificador Alfa', 'tocadas', 2, 'responderam', 1, 'com_reuniao', 0),
      jsonb_build_object('qualificador', null, 'tocadas', 14, 'responderam', 5, 'com_reuniao', 2)));
  r := r || jsonb_build_object('t5', case when n = 1 and saida = esperado then 'ok'
    else 'FALHOU: linhas ' || n || ', saída ' || coalesce(saida::text, '(nula)') end);

  -- t6: sem PII, com o controle
  falhas := '';
  if saida is null then falhas := ' sem saída;'; end if;
  if strpos(coalesce(saida::text, ''), sentinela) > 0 then falhas := falhas || ' sentinela na saída;'; end if;
  if strpos(coalesce(saida::text, ''), '9876543') > 0 then falhas := falhas || ' pessoa_id na saída;'; end if;
  if strpos(coalesce(saida::text, ''), '@') > 0 then falhas := falhas || ' e-mail na saída;'; end if;
  n := 0;
  for col in
    select c.table_name, c.column_name from information_schema.columns c
    where c.table_schema = 'banco_central' and c.table_name = any (lidas) and c.data_type in ('text', 'ARRAY')
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    n := n + 1;
    execute format('select %L where exists (select 1 from banco_central.%I where strpos(coalesce(%I::text, %L), %L) = 0)',
                   col.table_name || '.' || col.column_name, col.table_name, col.column_name, '', sentinela) into t;
    if t is not null then falhas := falhas || ' controle: ' || t || ' sem sentinela;'; end if;
  end loop;
  -- 61 = as colunas de texto e lista das 6 visões menos as 11 livres (contado em 23/12/2026)
  if n <> 61 then falhas := falhas || ' controle: ' || n || ' colunas marcadas, esperado 61;'; end if;
  for t in
    select x from unnest(array[
      'v_toques.envio=planejado', 'v_toques.envio=enviado', 'v_toques.envio=nao_enviado', 'v_toques.envio=suspenso',
      'v_respostas.tipo=humana', 'v_respostas.tipo=automatica', 'v_respostas.tipo=falha_entrega',
      'v_respostas.tipo=registro_time', 'v_respostas.interesse=interessado', 'v_respostas.interesse=nao',
      'v_respostas.interesse=neutro', 'v_respostas.interesse=indicou',
      'v_reunioes.situacao=em_agendamento', 'v_reunioes.situacao=marcada', 'v_reunioes.situacao=realizada',
      'v_reunioes.situacao=cancelada', 'v_reunioes.situacao=nao_compareceu',
      'v_inscricoes.gerou_reuniao=Sim', 'v_inscricoes.gerou_reuniao=Não', 'v_inscricoes.gerou_reuniao=Sem registro',
      'v_inscricoes.gerou_reuniao=Em agendamento', 'v_inscricoes.gerou_reuniao=A confirmar']) x
  loop
    execute format('select count(*) from banco_central.%I where %I = %L',
      split_part(split_part(t, '=', 1), '.', 1), split_part(split_part(t, '=', 1), '.', 2), split_part(t, '=', 2)) into n;
    if n = 0 then falhas := falhas || ' controle: sem linha com ' || t || ';'; end if;
  end loop;
  r := r || jsonb_build_object('t6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- t7
  falhas := '';
  foreach t in array lidas loop
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      execute format('select count(*) from banco_central.%I', t) into n;
      execute 'reset role';
      falhas := falhas || ' ' || t || ' leu;';
    exception when insufficient_privilege then
      execute 'reset role';
    end;
  end loop;
  r := r || jsonb_build_object('t7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- t8: denominador zero
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.taxas::text)::jsonb into saida2 from cockpit.ler_taxas('2026-06-30') x;
  execute 'reset role';
  r := r || jsonb_build_object('t8', case when saida2 = jsonb_build_object(
      'versao', 'cockpit_5', 'dia', '2026-06-30', 'de', '2026-06-01', 'escopo', 'time inteiro',
      'time', jsonb_build_object('tocadas', 0, 'responderam', 0, 'com_reuniao', 0, 'so_resposta_sem_data', 0),
      'por_cadencia', '[]'::jsonb, 'por_qualificador', '[]'::jsonb)
    then 'ok' else 'FALHOU: ' || coalesce(saida2::text, '(nula)') end);

  -- t9
  execute 'set local role authenticated';
  select (select x.taxas ->> 'dia' from cockpit.ler_taxas() x) || ' ' ||
         (select x.taxas ->> 'dia' from cockpit.ler_taxas((now() at time zone 'America/Sao_Paulo')::date + 40) x) || ' ' ||
         (select x.taxas ->> 'dia' from cockpit.ler_taxas((now() at time zone 'America/Sao_Paulo')::date) x) into t;
  execute 'reset role';
  r := r || jsonb_build_object('t9', case when t = concat_ws(' ', (now() at time zone 'America/Sao_Paulo')::date - 1,
      (now() at time zone 'America/Sao_Paulo')::date, (now() at time zone 'America/Sao_Paulo')::date)
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nulo)') end);

  -- t10: a bloqueada entra na conta
  select count(*) into n from cockpit.pessoas_bloqueadas() b where b.pessoa_id = base + 1;
  delete from banco_central.v_toques where inscricao_id in (100, 203);
  execute 'set local role authenticated';
  select max(x.taxas::text)::jsonb into saida2 from cockpit.ler_taxas('2026-12-15') x;
  execute 'reset role';
  r := r || jsonb_build_object('t10', case when n = 1
      and (saida #>> '{time,tocadas}')::int - (saida2 #>> '{time,tocadas}')::int = 1
      and (saida #>> '{time,responderam}')::int - (saida2 #>> '{time,responderam}')::int = 1
    then 'ok' else 'FALHOU: bloqueada ' || n || ', ' || coalesce(saida2 ->> 'time', '(nulo)') end);

  raise exception 'ENSAIO cockpit_5: %', r;
end;
$t$;
