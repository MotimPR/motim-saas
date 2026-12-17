-- Ensaio da migração cockpit_1_painel_e_atividades (MOT-455): cockpit.ler_painel_do_dia(dia) devolve só contagens e
-- códigos, só para membro, com as regras das skills cockpit-status-manha e cockpit-rotina-qualificador.
-- Roda num banco com a saas_geo_1 a saas_geo_4, o banco_central mínimo (0_banco_central_minimo_local.sql) e a cockpit_1,
-- numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas
-- teste-cockpit*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000d...., estratégias est_a, est_b e
-- est_c, e o dia 15/12/2026.
--
-- Frase-sentinela: depois dos inserts, TODA coluna de texto, jsonb ou lista das 9 visões que não é código, situação,
-- canal, envio, tipo ou aprovação vira "SENTINELA-NAO-PODE-SAIR" (nome, texto, resumo, comentário, responsável, quem
-- envia, contato, LinkedIn, fonte...). O pessoa_id de toda inscrição vira 987654321. Se a função soltar qualquer uma
-- dessas colunas, a sentinela aparece na saída (caso k6). O caso k6 confere também que a sentinela está mesmo nos dados
-- (o controle), para o "não aparece" provar alguma coisa. O controle confere também que cada valor dos checks das visões
-- lidas tem linha: um vazamento condicionado a um valor (só as respostas registro_time, só os toques suspensos) aparece.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   k1 execute da função só para authenticated: nem public, nem anon, nem service_role
--   k2 esquema cockpit: usage só para authenticated, create para ninguém além do dono; as funções de cockpit que
--      authenticated executa são exatamente ler_painel_do_dia
--   k3 a função é security definer, stable, com search_path vazio, e o dono tem bypassrls
--   k4 quem não é membro lê 0 linhas (sem conta, Google de outro domínio, conta por e-mail e senha nova de @motim.cc);
--      anon nem executa (permission denied)
--   k5 membro, dia 15/12/2026: o JSON inteiro é o esperado (estado do dia, toques e respostas do dia com a virada de
--      dia em São Paulo, envio diferente de enviado fora, por canal com "sem canal", por estratégia, os 7 dias, o funil
--      filtrado pela situação da cadência com a estratégia encerrada de cadência em pausa dentro, a meta do mês com as
--      realizadas no mês e sem data, e os rótulos "falta: HubSpot" e "sem meta definida")
--   k6 sem PII: nenhuma sentinela nem o pessoa_id sentinela na saída do membro; controle: a sentinela está em toda
--      coluna marcada de toda visão com linha
--   k7 o membro, logado, não lê o banco_central direto (permission denied em cada visão)
--   k8 coerência: a soma de toques_do_dia_por_canal, a do por estratégia e o último dia da série dão toques_do_dia
--   k9 sem dia (null), a função usa ontem em São Paulo
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000d0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000d0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000d0003';
  sentinela constant text := 'SENTINELA-NAO-PODE-SAIR';
  livres constant text[] := array[
    'v_estrategias.codigo', 'v_estrategias.situacao', 'v_cadencias.situacao', 'v_toques.canal', 'v_toques.envio',
    'v_respostas.tipo', 'v_respostas.interesse', 'v_reunioes.situacao', 'v_copia_diaria_ultima.situacao',
    'v_resumo_estrategia.codigo', 'v_resumo_estrategia.situacao'];
  col record;
  saida jsonb; esperado jsonb; n int; falhas text; t text; p jsonb;
begin
  -- dados de teste, como dono
  insert into banco_central.v_estrategias (id, codigo, situacao) values
    (1, 'est_a', 'em_andamento'), (2, 'est_b', 'encerrada'), (3, 'est_c', 'encerrada'),
    (4, 'est_d', 'planejada'), (5, 'est_e', 'em_pausa');  -- os 4 valores do check, cada um com a sentinela
  insert into banco_central.v_cadencias (id, estrategia_id, situacao) values
    (10, 1, 'em_andamento'), (20, 2, 'em_pausa'), (30, 3, 'encerrada'), (40, 4, 'planejada');
  insert into banco_central.v_inscricoes (id, cadencia_id, pessoa_id, empresa_id) values
    (100, 10, 1, 1000), (101, 10, 2, 1001), (200, 20, 3, 2000), (300, 30, 4, 3000), (400, 40, 5, 4000);
  insert into banco_central.v_toques (id, inscricao_id, canal, envio, enviado_em) values
    (1, 100, 'whatsapp', 'enviado',   '2026-12-15 13:00+00'),  -- 15/12 em SP
    (2, 101, 'whatsapp', 'enviado',   '2026-12-16 02:30+00'),  -- 15/12 23:30 em SP: conta no dia 15
    (3, 100, 'email',    'enviado',   '2026-12-14 12:00+00'),  -- 14/12: só na série
    (9, 300, 'email',    'enviado',   '2026-12-15 02:00+00'),  -- 14/12 23:00 em SP (15/12 em UTC): na série, fora do dia 15
    (4, 200, null,       'enviado',   '2026-12-15 15:00+00'),  -- 15/12, sem canal
    (5, 300, 'linkedin', 'planejado', '2026-12-15 15:00+00'),  -- não foi enviado: fora
    (6, 300, 'linkedin', 'enviado',   '2026-12-09 15:00+00'),  -- 09/12: primeiro dia da série
    (7, 100, 'whatsapp', 'enviado',   '2026-12-17 12:00+00'),  -- depois do dia: último dia com envio, fora do dia
    (8, 300, 'email',    'enviado',   null),                   -- enviado sem data: sem dia
    (10, 100, 'email',    'nao_enviado', '2026-12-15 15:00+00'), -- os outros valores do check de envio: fora
    (11, 101, 'whatsapp', 'suspenso',    '2026-12-15 15:00+00'),
    (12, 400, 'email',    'planejado',   '2026-12-15 15:00+00'); -- cadência planejada
  insert into banco_central.v_respostas (id, inscricao_id, tipo, recebida_em) values
    (1, 100, 'humana',     '2026-12-15 20:00+00'),
    (2, 101, 'automatica', '2026-12-15 20:00+00'),
    (3, 101, 'humana',     '2026-12-16 03:30+00'),  -- 16/12 00:30 em SP: fora do dia 15
    (4, 100, 'registro_time', '2026-12-15 20:00+00'),  -- os outros valores do check de tipo: fora
    (5, 101, 'falha_entrega', '2026-12-15 20:00+00');
  insert into banco_central.v_respostas (id, inscricao_id, tipo, recebida_em, interesse) values
    (6, 100, 'automatica', '2026-12-15 20:00+00', 'interessado'),  -- os 4 valores do check de interesse: fora
    (7, 101, 'automatica', '2026-12-15 20:00+00', 'nao'),
    (8, 200, 'automatica', '2026-12-15 20:00+00', 'neutro'),
    (9, 300, 'automatica', '2026-12-15 20:00+00', 'indicou');
  insert into banco_central.v_reunioes (id, inscricao_id, situacao, data_reuniao) values
    (1, 100, 'realizada', '2026-12-03 15:00+00'),
    (2, 200, 'realizada', null),
    (3, 101, 'realizada', '2026-11-30 15:00+00'),  -- mês anterior
    (4, 101, 'marcada',   '2026-12-10 15:00+00'),  -- não realizada
    (5, 100, 'realizada', '2026-12-16 15:00+00'),  -- depois do dia
    (6, 300, 'realizada', '2026-12-01 03:30+00'),  -- 01/12 00:30 em SP: no mês (cadência encerrada também conta)
    (7, 100, 'cancelada',      '2026-12-05 15:00+00'),  -- os outros valores do check de situação: fora
    (8, 101, 'nao_compareceu', '2026-12-06 15:00+00'),
    (9, 400, 'em_agendamento', null);
  insert into banco_central.v_copies (id, cadencia_id, aprovacao, canal) values (1, 10, 'aguardando', 'email');
  insert into banco_central.v_copia_diaria_ultima (carga_id, iniciada_em, terminada_em, situacao, divergencias) values
    (77, '2026-12-16 10:00+00', '2026-12-16 10:05+00', 'ok', 0);
  insert into banco_central.v_resumo_estrategia (estrategia_id, codigo, situacao, empresas_trabalhadas,
      contatos_trabalhados, toques_realizados, contatos_responderam, emails_enviados, reunioes_marcadas,
      reunioes_realizadas, reunioes_pedidas, convites_enviados) values
    (1, 'est_a', 'em_andamento', 5, 7, 20, 3, 4, 2, 1, 2, 6),
    (2, 'est_b', 'encerrada',    2, 3,  8, 1, 0, 1, 0, 1, 1),
    (3, 'est_c', 'encerrada',    9, 9,  9, 9, 9, 9, 9, 9, 9),
    (4, 'est_d', 'planejada',    1, 1,  1, 1, 1, 1, 1, 1, 1),  -- cadência planejada: fora do funil
    (5, 'est_e', 'em_pausa',     1, 1,  1, 1, 1, 1, 1, 1, 1);  -- sem cadência: fora do funil

  -- a sentinela em toda coluna de texto, jsonb ou lista que não é código nem categoria
  for col in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    where c.table_schema = 'banco_central'
      and c.data_type in ('text', 'jsonb', 'ARRAY')
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    execute format('update banco_central.%I set %I = %s', col.table_name, col.column_name,
      case col.data_type
        when 'jsonb' then format('jsonb_build_object(%L, %L)', sentinela, sentinela)
        when 'ARRAY' then format('array[%L]', sentinela)
        else quote_literal(sentinela) end);
  end loop;
  update banco_central.v_inscricoes set pessoa_id = 987654321;

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-cockpit@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-cockpit@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-cockpit-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-k-1',
     '{"email": "teste-cockpit@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-k-2',
     '{"email": "teste-cockpit@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-k-3',
     '{"email": "teste-cockpit-senha@motim.cc", "email_verified": true}', now(), now());

  -- k1: execute só para authenticated
  select count(*) into n
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace, aclexplode(f.proacl) a
  where ns.nspname = 'cockpit' and f.proname = 'ler_painel_do_dia' and a.privilege_type = 'EXECUTE'
    and a.grantee <> f.proowner;
  r := r || jsonb_build_object('k1', case when n = 1
      and has_function_privilege('authenticated', 'cockpit.ler_painel_do_dia(date)', 'execute')
      and not has_function_privilege('anon', 'cockpit.ler_painel_do_dia(date)', 'execute')
      and not has_function_privilege('service_role', 'cockpit.ler_painel_do_dia(date)', 'execute')
      and not exists (select 1 from pg_proc f, aclexplode(f.proacl) a
                      where f.oid = 'cockpit.ler_painel_do_dia(date)'::regprocedure and a.grantee = 0)
    then 'ok' else 'FALHOU' end);

  -- k2: esquema e lista exata de funções
  select string_agg(f.proname, ',' order by f.proname) into t
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
  where ns.nspname = 'cockpit' and has_function_privilege('authenticated', f.oid, 'execute');
  r := r || jsonb_build_object('k2', case when t = 'ler_painel_do_dia'
      and has_schema_privilege('authenticated', 'cockpit', 'usage')
      and not has_schema_privilege('authenticated', 'cockpit', 'create')
      and not has_schema_privilege('anon', 'cockpit', 'usage')
      and not has_schema_privilege('anon', 'cockpit', 'create')
      and not exists (select 1 from pg_namespace ns, aclexplode(ns.nspacl) a where ns.nspname = 'cockpit' and a.grantee = 0)
      and not exists (select 1 from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
                      where ns.nspname = 'cockpit' and has_function_privilege('anon', f.oid, 'execute'))
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhuma)') end);

  -- k3: security definer, stable, search_path vazio, dono com bypassrls
  r := r || jsonb_build_object('k3', case when (
      select f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']
             and (select rolbypassrls or rolsuper from pg_roles where oid = f.proowner)
      from pg_proc f where f.oid = 'cockpit.ler_painel_do_dia(date)'::regprocedure)
    then 'ok' else 'FALHOU' end);

  -- k4: quem não é membro lê 0 linhas; anon nem executa
  falhas := '';
  for p in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('quem', 'sem conta', 'claims', jsonb_build_object('role', 'authenticated')),
      jsonb_build_object('quem', 'outro domínio', 'claims', jsonb_build_object('sub', u_fora, 'role', 'authenticated')),
      jsonb_build_object('quem', 'e-mail e senha', 'claims', jsonb_build_object('sub', u_senha, 'role', 'authenticated'))))
  loop
    perform set_config('request.jwt.claims', (p -> 'claims')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from cockpit.ler_painel_do_dia('2026-12-15');
    execute 'reset role';
    if n <> 0 then falhas := falhas || ' ' || (p ->> 'quem') || ' leu ' || n || ';'; end if;
  end loop;
  begin
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    execute 'set local role anon';
    perform cockpit.ler_painel_do_dia('2026-12-15');
    execute 'reset role';
    falhas := falhas || ' anon executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  r := r || jsonb_build_object('k4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- o membro lê o dia 15/12/2026
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*), max(x.painel::text)::jsonb into n, saida from cockpit.ler_painel_do_dia('2026-12-15') x;
  execute 'reset role';

  -- k5: o JSON inteiro
  esperado := jsonb_build_object(
    'versao', 'cockpit_1',
    'dia', '2026-12-15',
    'escopo', 'time inteiro',
    'estado_do_dia', jsonb_build_object(
      'ultima_copia_situacao', 'ok', 'ultima_copia_em_sp', '16/12/2026 07:05', 'ultima_copia_divergencias', 0,
      'ultimo_dia_com_envio', '2026-12-17', 'ultimo_dia_com_envio_ate_o_dia', '2026-12-15'),
    'atividades', jsonb_build_object(
      'toques_do_dia', 3, 'cadencias_com_toque', 2, 'respostas_humanas_do_dia', 1,
      'toques_do_dia_por_canal', jsonb_build_object('whatsapp', 2, 'sem canal', 1),
      'toques_do_dia_por_estrategia', jsonb_build_array(
        jsonb_build_object('estrategia', 'est_a', 'cadencia', 10, 'toques', 2, 'por_canal', jsonb_build_object('whatsapp', 2)),
        jsonb_build_object('estrategia', 'est_b', 'cadencia', 20, 'toques', 1, 'por_canal', jsonb_build_object('sem canal', 1))),
      'serie_7_dias', jsonb_build_array(
        jsonb_build_object('dia', '2026-12-09', 'toques', 1, 'por_canal', jsonb_build_object('linkedin', 1)),
        jsonb_build_object('dia', '2026-12-10', 'toques', 0, 'por_canal', '{}'::jsonb),
        jsonb_build_object('dia', '2026-12-11', 'toques', 0, 'por_canal', '{}'::jsonb),
        jsonb_build_object('dia', '2026-12-12', 'toques', 0, 'por_canal', '{}'::jsonb),
        jsonb_build_object('dia', '2026-12-13', 'toques', 0, 'por_canal', '{}'::jsonb),
        jsonb_build_object('dia', '2026-12-14', 'toques', 2, 'por_canal', jsonb_build_object('email', 2)),
        jsonb_build_object('dia', '2026-12-15', 'toques', 3, 'por_canal', jsonb_build_object('whatsapp', 2, 'sem canal', 1))),
      'sem_dado', jsonb_build_object(
        'email_de_sequencia', 'falta: HubSpot', 'ligacao', 'falta: HubSpot',
        'meta_diaria_por_canal', 'sem meta definida')),
    'painel', jsonb_build_object(
      'meta_do_mes', jsonb_build_object(
        'mes_de', '2026-12-01', 'meta_realizadas_mes', 10, 'realizadas_com_data_no_mes_ate_o_dia', 2,
        'realizadas_sem_data', 1, 'realizada_oficial', 'falta: HubSpot'),
      'funil_acumulado_por_estrategia', jsonb_build_array(
        jsonb_build_object('estrategia', 'est_a', 'situacao_estrategia', 'em_andamento', 'empresas_trabalhadas', 5,
          'contatos_trabalhados', 7, 'contatos_responderam', 3, 'reunioes_pedidas', 2, 'reunioes_marcadas', 2,
          'reunioes_realizadas', 1),
        jsonb_build_object('estrategia', 'est_b', 'situacao_estrategia', 'encerrada', 'empresas_trabalhadas', 2,
          'contatos_trabalhados', 3, 'contatos_responderam', 1, 'reunioes_pedidas', 1, 'reunioes_marcadas', 1,
          'reunioes_realizadas', 0))));
  r := r || jsonb_build_object('k5', case when n = 1 and saida = esperado then 'ok'
    else 'FALHOU: linhas ' || n || ', saída ' || coalesce(saida::text, '(nula)') end);

  -- k6: sem PII, com o controle
  falhas := '';
  if saida is null then falhas := ' sem saída;'; end if;
  if strpos(coalesce(saida::text, ''), sentinela) > 0 then falhas := falhas || ' sentinela na saída;'; end if;
  if strpos(coalesce(saida::text, ''), '987654321') > 0 then falhas := falhas || ' pessoa_id na saída;'; end if;
  for col in
    select c.table_name, c.column_name
    from information_schema.columns c
    where c.table_schema = 'banco_central' and c.data_type in ('text', 'jsonb', 'ARRAY')
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    execute format('select count(*) from banco_central.%I where strpos(coalesce(%I::text, %L), %L) = 0',
                   col.table_name, col.column_name, '', sentinela) into n;
    if n > 0 then falhas := falhas || ' controle: ' || col.table_name || '.' || col.column_name || ' sem sentinela;'; end if;
  end loop;
  select count(*) into n from information_schema.columns c
  where c.table_schema = 'banco_central' and c.data_type in ('text', 'jsonb', 'ARRAY')
    and not (c.table_name || '.' || c.column_name = any (livres));
  -- 80 = as colunas de texto, jsonb e lista das 9 visões menos as 11 livres (contado em 17/12/2026)
  if n <> 80 then falhas := falhas || ' controle: ' || n || ' colunas marcadas, esperado 80;'; end if;
  -- controle dos checks: cada valor dos checks das visões que a função lê tem linha, com a sentinela. Sem isso, um
  -- vazamento condicionado a um valor ausente (where tipo = 'registro_time') passaria. Os valores são os dos checks de
  -- banco_central em produção (todos os checks das tabelas das visões lidas, pg_constraint, 17/12/2026);
  -- v_copia_diaria_ultima tem uma linha só, por definição.
  for t in
    select x from unnest(array[
      'v_estrategias.situacao=planejada', 'v_estrategias.situacao=em_andamento', 'v_estrategias.situacao=em_pausa',
      'v_estrategias.situacao=encerrada',
      'v_cadencias.situacao=planejada', 'v_cadencias.situacao=em_andamento', 'v_cadencias.situacao=em_pausa',
      'v_cadencias.situacao=encerrada',
      'v_toques.envio=planejado', 'v_toques.envio=enviado', 'v_toques.envio=nao_enviado', 'v_toques.envio=suspenso',
      'v_respostas.tipo=humana', 'v_respostas.tipo=automatica', 'v_respostas.tipo=falha_entrega',
      'v_respostas.tipo=registro_time',
      'v_respostas.interesse=interessado', 'v_respostas.interesse=nao', 'v_respostas.interesse=neutro',
      'v_respostas.interesse=indicou',
      'v_resumo_estrategia.situacao=planejada', 'v_resumo_estrategia.situacao=em_andamento',
      'v_resumo_estrategia.situacao=em_pausa', 'v_resumo_estrategia.situacao=encerrada',
      'v_reunioes.situacao=em_agendamento', 'v_reunioes.situacao=marcada', 'v_reunioes.situacao=realizada',
      'v_reunioes.situacao=cancelada', 'v_reunioes.situacao=nao_compareceu']) x
  loop
    execute format('select count(*) from banco_central.%I where %I = %L',
      split_part(split_part(t, '=', 1), '.', 1), split_part(split_part(t, '=', 1), '.', 2), split_part(t, '=', 2)) into n;
    if n = 0 then falhas := falhas || ' controle: sem linha com ' || t || ';'; end if;
  end loop;
  r := r || jsonb_build_object('k6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k7: o membro não lê o banco_central direto
  falhas := '';
  for t in select c.relname from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
           where ns.nspname = 'banco_central' and c.relkind = 'r' order by 1
  loop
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
  r := r || jsonb_build_object('k7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k8: coerência das somas
  r := r || jsonb_build_object('k8', case when
      (select sum(v::int) from jsonb_each_text(saida #> '{atividades,toques_do_dia_por_canal}') e(k, v))
        = (saida #>> '{atividades,toques_do_dia}')::int
      and (select sum((e ->> 'toques')::int) from jsonb_array_elements(saida #> '{atividades,toques_do_dia_por_estrategia}') e)
        = (saida #>> '{atividades,toques_do_dia}')::int
      and (saida #> '{atividades,serie_7_dias}' -> 6 ->> 'toques')::int = (saida #>> '{atividades,toques_do_dia}')::int
    then 'ok' else 'FALHOU' end);

  -- k9: sem dia, ontem em São Paulo
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.painel ->> 'dia') into t from cockpit.ler_painel_do_dia() x;
  execute 'reset role';
  r := r || jsonb_build_object('k9', case when t = ((now() at time zone 'America/Sao_Paulo')::date - 1)::text
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nulo)') end);

  raise exception 'ENSAIO cockpit_1: %', r;
end;
$t$;
