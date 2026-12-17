-- Ensaio da migração saas_clipping_1_materias_e_checagens (MOT-430): o esquema clipping, com veículos, matérias e
-- checagens, lido só por clipping.listar_materias() e só por membro; gravado só pela service_role, sem delete.
-- Roda num banco com a saas_geo_1 a saas_geo_4 e a saas_clipping_1, numa chamada só; o raise do fim desfaz tudo e
-- devolve o resultado de cada caso. Usa só registros de teste: contas teste-clip*@motim.cc e de um domínio inventado,
-- ids 00000000-0000-4000-8000-0000000c...., as marcas "teste-clip" e "teste-clip-outra" e veículos "Veículo de teste".
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência de clipping
--   c2 anon e public sem usage em clipping, e só o dono cria nele; anon e public não executam
--      clipping.listar_materias
--   c3 as funções de clipping que authenticated executa são exatamente clipping.listar_materias; anon não executa
--      nenhuma (a função do gatilho de atualizado_em também não)
--   c4 listar_materias é security definer, stable, com search_path vazio, e o dono tem bypassrls
--   c5 membro (Google com hd motim.cc): listar_materias traz só a marca pedida, sem a excluída, da publicação mais nova
--      para a mais velha, com o veículo, o tier padrão e a última checagem por checada_em (não por id); a matéria sem
--      checagem vem com o resultado nulo
--   c6 quem não é membro lê 0 linhas: sem conta, Google de outro domínio, conta por e-mail e senha nova de @motim.cc
--   c7 executando como cada papel (anon, sem conta, outro domínio, membro), em cada tabela, select e "explain select
--      count(*)" (o count=planned do PostgREST) dão permission denied
--   c8 RLS ligada e forçada nas 3 tabelas; as 3 políticas são só de select, só para authenticated e passam por
--      saas.e_membro(); nenhuma política para anon ou public
--   c9 service_role: select, insert e update em veículos e matérias, select e insert em checagens, e só isso (nem delete,
--      nem truncate, nem update em checagens); gravando como service_role, os inserts passam (identidade sem grant de
--      sequência) e o delete dá permission denied
--   c10 cada check recusa o valor fora da regra (marca, URLs, título, data, tipo, tier, alcance com fonte, tipo de
--      presença, post do veículo, exclusão com motivo, origem, veículo, resultado, status, hash, robô, tamanhos), e os
--      valores dentro da regra passam
--   c11 o gatilho troca atualizado_em no update de veículos e de matérias
--   c12 a mesma URL canônica não entra duas vezes na mesma marca, entra noutra marca; a mesma checagem (matéria e hora)
--      não entra duas vezes
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000c0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000c0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000c0003';
  v_a bigint; v_b bigint; m1 bigint; m2 bigint; m3 bigint; m4 bigint;
  n int; falhas text; t text; sql text;
  v_ids bigint[]; v_resultados text[]; v_veiculos text[]; v_tiers smallint[]; v_status smallint[];
begin
  -- dados de teste, como dono
  insert into clipping.veiculos (nome, tier_padrao) values ('Veículo de teste A', 1) returning id into v_a;
  insert into clipping.veiculos (nome) values ('Veículo de teste B') returning id into v_b;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
    values ('teste-clip', v_a, 'http://www.exemplo.test/a/', 'https://exemplo.test/a', 'Matéria A', '2026-01-10', 'materia', 'ensaio')
    returning id into m1;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
    values ('teste-clip', v_b, 'https://exemplo.test/b', 'https://exemplo.test/b', 'Matéria B', '2026-03-05', 'conteudo_de_marca', 'ensaio')
    returning id into m2;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem,
                                 excluida_em, motivo_exclusao)
    values ('teste-clip', v_a, 'https://exemplo.test/c', 'https://exemplo.test/c', 'Matéria C', '2026-04-01', 'materia', 'ensaio',
            now(), 'link do Drive, não serve para cruzar')
    returning id into m3;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
    values ('teste-clip-outra', v_a, 'https://exemplo.test/d', 'https://exemplo.test/d', 'Matéria D', '2026-05-01', 'materia', 'ensaio')
    returning id into m4;
  -- a checagem mais nova entra primeiro (id menor), para a ordem por checada_em não coincidir com a ordem por id
  insert into clipping.checagens (materia_id, checada_em, resultado, status_http, robo)
    values (m1, '2026-12-10 10:00:00+00', 'nao_encontrada', 404, 'MotimNews/0.1.0');
  insert into clipping.checagens (materia_id, checada_em, resultado, status_http, url_final, hash_conteudo, robo)
    values (m1, '2026-12-01 10:00:00+00', 'viva', 200, 'https://exemplo.test/a', repeat('a', 64), 'MotimNews/0.1.0');
  insert into clipping.checagens (materia_id, checada_em, resultado, status_http, url_final, hash_conteudo, robo)
    values (m3, '2026-12-11 10:00:00+00', 'viva', 200, 'https://exemplo.test/c', repeat('b', 64), 'MotimNews/0.1.0');

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-clip@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-clip-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-c-1',
     '{"email": "teste-clip@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-c-2',
     '{"email": "teste-clip@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-c-3',
     '{"email": "teste-clip-senha@motim.cc", "email_verified": true}', now(), now());

  -- c1: nenhum privilégio para anon e authenticated
  r := r || jsonb_build_object('c1', case when not exists (
      select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
      cross join (values ('anon'), ('authenticated')) papel(nome)
      where ns.nspname = 'clipping'
        and ((c.relkind in ('r', 'v', 'm', 'p')
              and (has_any_column_privilege(papel.nome, c.oid, 'select') or has_any_column_privilege(papel.nome, c.oid, 'insert')
                   or has_any_column_privilege(papel.nome, c.oid, 'update') or has_any_column_privilege(papel.nome, c.oid, 'references')
                   or has_table_privilege(papel.nome, c.oid, 'delete') or has_table_privilege(papel.nome, c.oid, 'truncate')
                   or has_table_privilege(papel.nome, c.oid, 'trigger')))
          or (c.relkind = 'S'
              and (has_sequence_privilege(papel.nome, c.oid, 'usage') or has_sequence_privilege(papel.nome, c.oid, 'select')
                   or has_sequence_privilege(papel.nome, c.oid, 'update')))))
    then 'ok' else 'FALHOU' end);

  -- c2: anon e public sem usage; ninguém além do dono cria no esquema; anon e public sem execute
  r := r || jsonb_build_object('c2', case when
      not has_schema_privilege('anon', 'clipping', 'usage')
      and not has_schema_privilege('public', 'clipping', 'usage')
      and not has_schema_privilege('anon', 'clipping', 'create')
      and not has_schema_privilege('authenticated', 'clipping', 'create')
      and not has_schema_privilege('public', 'clipping', 'create')
      and not has_schema_privilege('service_role', 'clipping', 'create')
      and not has_function_privilege('anon', 'clipping.listar_materias(text)', 'execute')
      and not has_function_privilege('public', 'clipping.listar_materias(text)', 'execute')
    then 'ok' else 'FALHOU' end);

  -- c3: lista exata de funções de clipping que authenticated executa; anon nenhuma
  declare
    v_funcoes text[]; n_anon int;
  begin
    select coalesce(array_agg(ns.nspname || '.' || p.proname order by p.proname collate "C"), '{}') into v_funcoes
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('authenticated', p.oid, 'execute');
    select count(*) into n_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('anon', p.oid, 'execute');
    r := r || jsonb_build_object('c3', case
      when v_funcoes = array['clipping.listar_materias'] and n_anon = 0 then 'ok'
      else format('FALHOU: authenticated=%s anon=%s', array_to_string(v_funcoes, ', '), n_anon) end);
  end;

  -- c4: security definer, stable, search_path vazio, dono com bypassrls
  r := r || jsonb_build_object('c4', case when (
      select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace join pg_roles o on o.oid = p.proowner
      where ns.nspname = 'clipping' and p.proname = 'listar_materias'
        and p.prosecdef and p.provolatile = 's' and p.proconfig = array['search_path=""'] and o.rolbypassrls
    ) = 1 then 'ok' else 'FALHOU' end);

  -- c5: o membro lê pela função
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select array_agg(l.id order by ordem), array_agg(coalesce(l.resultado, '-') order by ordem),
         array_agg(l.veiculo order by ordem), array_agg(coalesce(l.tier_padrao, 0) order by ordem),
         array_agg(coalesce(l.status_http, 0) order by ordem)
    into v_ids, v_resultados, v_veiculos, v_tiers, v_status
    from clipping.listar_materias('teste-clip') with ordinality as l(id, marca, veiculo, tier_padrao, url_original,
      url_canonica, titulo, publicado_em, tipo_conteudo, midia, tier, alcance, alcance_fonte, backlink, territorio,
      porta_voz, pauta, tipo_presenca, materia_divulgada_id, checada_em, resultado, status_http, url_final, ordem);
  execute 'reset role';
  r := r || jsonb_build_object('c5', case
    when v_ids = array[m2, m1] and v_resultados = array['-', 'nao_encontrada']
         and v_veiculos = array['Veículo de teste B', 'Veículo de teste A'] and v_tiers = array[0, 1]::smallint[]
         and v_status = array[0, 404]::smallint[] then 'ok'
    else format('FALHOU: ids=%s (esperado {%s,%s}) resultados=%s veiculos=%s tiers=%s status=%s',
                v_ids, m2, m1, v_resultados, v_veiculos, v_tiers, v_status) end);

  -- c6: quem não é membro lê 0 linhas
  falhas := '';
  declare
    casos jsonb := jsonb_build_array(jsonb_build_array('sem_conta', null), jsonb_build_array('outro_dominio', u_fora),
                                     jsonb_build_array('senha_nova', u_senha));
    caso jsonb;
  begin
    for caso in select * from jsonb_array_elements(casos) loop
      perform set_config('request.jwt.claims',
        case when caso ->> 1 is null then '{"role": "authenticated"}'
             else jsonb_build_object('sub', caso ->> 1, 'role', 'authenticated')::text end, true);
      execute 'set local role authenticated';
      select count(*) into n from clipping.listar_materias('teste-clip');
      execute 'reset role';
      if n <> 0 then
        falhas := falhas || format(' %s: %s linhas', caso ->> 0, n);
      end if;
    end loop;
  end;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7: nenhum papel de fora lê tabela direto, nem pela estimativa de contagem
  falhas := '';
  declare
    papeis jsonb := jsonb_build_array(
      jsonb_build_array('anon', 'anon', null), jsonb_build_array('sem_conta', 'authenticated', null),
      jsonb_build_array('outro_dominio', 'authenticated', u_fora), jsonb_build_array('membro', 'authenticated', u_membro));
    p jsonb;
  begin
    for p in select * from jsonb_array_elements(papeis) loop
      foreach t in array array['clipping.veiculos', 'clipping.materias', 'clipping.checagens'] loop
        foreach sql in array array['select count(*) from %s', 'explain select count(*) from %s'] loop
          perform set_config('request.jwt.claims', case when p ->> 2 is null then jsonb_build_object('role', p ->> 1)::text
            else jsonb_build_object('sub', p ->> 2, 'role', p ->> 1)::text end, true);
          begin
            execute format('set local role %I', p ->> 1);
            execute format(sql, t);
            falhas := falhas || format(' %s/%s', p ->> 0, format(sql, t));
          exception when insufficient_privilege then null;
          end;
          execute 'reset role';
        end loop;
      end loop;
    end loop;
  end;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8: RLS e políticas
  r := r || jsonb_build_object('c8', case when
      (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
       where ns.nspname = 'clipping' and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity) = 3
      and not exists (select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
                      where ns.nspname = 'clipping' and c.relkind in ('r', 'p') and not (c.relrowsecurity and c.relforcerowsecurity))
      and (select count(*) from pg_policies
           where schemaname = 'clipping' and cmd = 'SELECT' and roles = array['authenticated']::name[]
             and permissive = 'PERMISSIVE' and qual like '%saas.e_membro()%') = 3
      and (select count(*) from pg_policies where schemaname = 'clipping') = 3
    then 'ok' else 'FALHOU' end);

  -- c9: privilégios da service_role, exatos, e gravação de verdade
  falhas := '';
  declare
    esperado jsonb := '{"clipping.veiculos": "select,insert,update", "clipping.materias": "select,insert,update",
                        "clipping.checagens": "select,insert"}';
    priv text; tem text;
  begin
    foreach t in array array['clipping.veiculos', 'clipping.materias', 'clipping.checagens'] loop
      tem := '';
      foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
        if has_table_privilege('service_role', t, priv) then
          tem := tem || case when tem = '' then '' else ',' end || priv;
        end if;
      end loop;
      if tem <> esperado ->> t then
        falhas := falhas || format(' %s=%s', t, tem);
      end if;
    end loop;
    perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
    begin
      execute 'set local role service_role';
      insert into clipping.veiculos (nome) values ('Veículo de teste S') returning id into n;
      insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
        values ('teste-clip', n, 'https://exemplo.test/s', 'https://exemplo.test/s', 'Matéria S', '2026-06-01', 'materia', 'ensaio')
        returning id into n;
      insert into clipping.checagens (materia_id, checada_em, resultado, robo)
        values (n, '2026-12-12 10:00:00+00', 'erro_rede', 'MotimNews/0.1.0');
      update clipping.materias set titulo = 'Matéria S2' where id = n;
      execute 'reset role';
    exception when others then
      execute 'reset role';
      falhas := falhas || ' gravar: ' || sqlerrm;
    end;
    begin
      execute 'set local role service_role';
      delete from clipping.checagens where materia_id = m1;
      falhas := falhas || ' apagou checagem';
    exception when insufficient_privilege then null;
    end;
    execute 'reset role';
  end;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10: os checks. {v} é um veículo e {m} uma matéria de teste.
  falhas := '';
  declare
    base text := 'insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, '
                 || 'tipo_conteudo, origem%s) values (%s, {v}, %s, %s, %s, %s, %s, %s%s)';
    ruins text[];
    boas text[];
    chk text := 'insert into clipping.checagens (materia_id, checada_em, resultado, status_http, url_final, '
                || 'hash_conteudo, robo, titulo_lido, detalhe) values ({m}, %s, %s, %s, %s, %s, %s, %s, %s)';
    h text := quote_literal(repeat('c', 64));
  begin
    ruins := array[
      format(base, '', quote_literal('Teste-Clip'), quote_literal('https://x.test/1'), quote_literal('https://x.test/1'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('ftp://x.test/2'), quote_literal('https://x.test/2'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://'), quote_literal('https://x.test/3'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/4'), quote_literal('http://x.test/4'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/5'), quote_literal('https://X.test/5'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/6'), quote_literal('https://x.test/6 a'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/7'), quote_literal('https://x.test/7'), ''' ''', '''2026-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/8'), quote_literal('https://x.test/8'), '''T''', '''1980-01-01''', '''materia''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/9'), quote_literal('https://x.test/9'), '''T''', '''2026-01-01''', '''nota''', '''ensaio''', ''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/10'), quote_literal('https://x.test/10'), '''T''', '''2026-01-01''', '''materia''', ''' ''', ''),
      format(base, ', tier', '''teste-clip''', quote_literal('https://x.test/11'), quote_literal('https://x.test/11'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', 4'),
      format(base, ', tier', '''teste-clip''', quote_literal('https://x.test/12'), quote_literal('https://x.test/12'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', 0'),
      format(base, ', alcance', '''teste-clip''', quote_literal('https://x.test/13'), quote_literal('https://x.test/13'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', 100'),
      format(base, ', alcance_fonte', '''teste-clip''', quote_literal('https://x.test/14'), quote_literal('https://x.test/14'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', ''ferramenta'''),
      format(base, ', alcance, alcance_fonte', '''teste-clip''', quote_literal('https://x.test/15'), quote_literal('https://x.test/15'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', -1, ''ferramenta'''),
      format(base, ', alcance, alcance_fonte', '''teste-clip''', quote_literal('https://x.test/16'), quote_literal('https://x.test/16'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', 10, '' '''),
      format(base, ', tipo_presenca', '''teste-clip''', quote_literal('https://x.test/17'), quote_literal('https://x.test/17'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', ''outro'''),
      format(base, ', materia_divulgada_id', '''teste-clip''', quote_literal('https://x.test/18'), quote_literal('https://x.test/18'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', {m}'),
      format(base, ', excluida_em', '''teste-clip''', quote_literal('https://x.test/19'), quote_literal('https://x.test/19'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', now()'),
      format(base, ', motivo_exclusao', '''teste-clip''', quote_literal('https://x.test/20'), quote_literal('https://x.test/20'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', ''motivo'''),
      format(base, ', excluida_em, motivo_exclusao', '''teste-clip''', quote_literal('https://x.test/21'), quote_literal('https://x.test/21'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', now(), '' '''),
      format(base, '', '''teste-clip''', quote_literal('https://x.test/22'), quote_literal('https://x.test/22'), quote_literal(repeat('t', 1001)), '''2026-01-01''', '''materia''', '''ensaio''', ''),
      'update clipping.materias set tipo_conteudo = ''post_do_veiculo'', materia_divulgada_id = id where id = {m}',
      'insert into clipping.veiculos (nome) values ('' Veículo de teste espaço'')',
      'insert into clipping.veiculos (nome) values ('''')',
      'insert into clipping.veiculos (nome, tier_padrao) values (''Veículo de teste tier'', 5)',
      format(chk, '''2026-12-13 01:00+00''', '''morta''', 'null', 'null', 'null', '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 02:00+00''', '''erro_http''', '700', 'null', 'null', '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 03:00+00''', '''viva''', '404', '''https://x.test/a''', h, '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 04:00+00''', '''viva''', 'null', '''https://x.test/a''', h, '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 05:00+00''', '''redirecionada''', '200', 'null', h, '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 06:00+00''', '''inicio''', '200', '''https://x.test/''', 'null', '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 07:00+00''', '''nao_encontrada''', '404', 'null', '''abc''', '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 08:00+00''', '''erro_http''', '500', '''javascript:alert(1)''', 'null', '''MotimNews/0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 09:00+00''', '''erro_http''', '500', 'null', 'null', '''MotimNews 0.1.0''', 'null', 'null'),
      format(chk, '''2026-12-13 10:00+00''', '''erro_http''', '500', 'null', 'null', '''MotimNews/0.1.0''', quote_literal(repeat('t', 1001)), 'null'),
      format(chk, '''2026-12-13 11:00+00''', '''erro_http''', '500', 'null', 'null', '''MotimNews/0.1.0''', 'null', quote_literal(repeat('d', 501)))
    ];
    boas := array[
      format(base, ', alcance, alcance_fonte, tier, tipo_presenca, backlink', '''teste-clip''', quote_literal('https://x.test/b1'), quote_literal('https://x.test/b1'), '''T''', '''2026-01-01''', '''materia''', '''ensaio''', ', 0, ''ferramenta, 2026-11'', 1, ''fonte'', true'),
      format(base, ', materia_divulgada_id', '''teste-clip''', quote_literal('https://x.test/b2'), quote_literal('https://x.test/b2'), '''T''', '''2026-01-01''', '''post_do_veiculo''', '''ensaio''', ', {m}'),
      format(base, ', excluida_em, motivo_exclusao', '''teste-clip''', quote_literal('https://x.test/b3'), quote_literal('https://x.test/b3'), '''T''', '''2026-01-01''', '''release''', '''ensaio''', ', now(), ''repetida'''),
      format(base, '', '''teste-clip''', quote_literal('http://x.test/b4?a=1&b=2'), quote_literal('https://x.test/b4?a=1&b=2'), '''T''', '''1990-01-01''', '''materia''', '''ensaio''', ''),
      format(chk, '''2026-12-14 01:00+00''', '''viva''', '200', '''https://x.test/a''', h, '''MotimNews/0.1.0''', '''Título lido''', 'null'),
      format(chk, '''2026-12-14 02:00+00''', '''inicio''', '200', '''http://x.test/''', h, '''MotimNews/0.1.0''', 'null', '''redirecionada para a página inicial'''),
      format(chk, '''2026-12-14 03:00+00''', '''nao_pedida''', 'null', 'null', 'null', '''MotimNews/0.1.0''', 'null', '''teto da rodada'''),
      'insert into clipping.veiculos (nome, tier_padrao) values (''Veículo de teste tier 3'', 3)'
    ];
    foreach sql in array ruins loop
      begin
        execute replace(replace(sql, '{v}', v_a::text), '{m}', m2::text);
        falhas := falhas || ' PASSOU: ' || left(replace(replace(sql, '{v}', v_a::text), '{m}', m2::text), 220) || ';';
      exception when check_violation then null;
      end;
    end loop;
    foreach sql in array boas loop
      begin
        execute replace(replace(sql, '{v}', v_a::text), '{m}', m2::text);
      exception when others then
        falhas := falhas || ' RECUSOU: ' || left(replace(replace(sql, '{v}', v_a::text), '{m}', m2::text), 160) || ' (' || sqlerrm || ');';
      end;
    end loop;
  end;
  r := r || jsonb_build_object('c10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c11: atualizado_em (a data velha entra no insert: num update, o próprio gatilho a trocaria)
  declare
    v_velho bigint; m_velha bigint;
  begin
    insert into clipping.veiculos (nome, atualizado_em) values ('Veículo de teste velho', '2020-01-01') returning id into v_velho;
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem,
                                   atualizado_em)
      values ('teste-clip-outra', v_velho, 'https://exemplo.test/v', 'https://exemplo.test/v', 'Matéria velha', '2026-01-01',
              'materia', 'ensaio', '2020-01-01')
      returning id into m_velha;
    update clipping.veiculos set tier_padrao = 2 where id = v_velho;
    update clipping.materias set titulo = 'Matéria velha, título novo' where id = m_velha;
    r := r || jsonb_build_object('c11', case when
        (select atualizado_em from clipping.veiculos where id = v_velho) > '2025-01-01'
        and (select atualizado_em from clipping.materias where id = m_velha) > '2025-01-01'
      then 'ok' else 'FALHOU' end);
  end;

  -- c12: unicidade
  falhas := '';
  begin
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
      values ('teste-clip', v_b, 'https://www.exemplo.test/a', 'https://exemplo.test/a', 'Outra A', '2026-01-10', 'materia', 'ensaio');
    falhas := falhas || ' mesma URL canônica entrou duas vezes;';
  exception when unique_violation then null;
  end;
  begin
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
      values ('teste-clip-outra', v_b, 'https://exemplo.test/a', 'https://exemplo.test/a', 'A noutra marca', '2026-01-10', 'materia', 'ensaio');
  exception when others then
    falhas := falhas || ' mesma URL noutra marca recusada: ' || sqlerrm || ';';
  end;
  begin
    insert into clipping.checagens (materia_id, checada_em, resultado, robo)
      values (m1, '2026-12-10 10:00:00+00', 'erro_rede', 'MotimNews/0.1.0');
    falhas := falhas || ' mesma checagem entrou duas vezes;';
  exception when unique_violation then null;
  end;
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_1: %', r;
end;
$t$;
