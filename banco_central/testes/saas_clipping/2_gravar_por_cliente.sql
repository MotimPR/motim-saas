-- Ensaio da migração saas_clipping_2_gravar_por_cliente (MOT-479): clientes, a escrita do app por funções security
-- definer só para membro, quem lançou e a URL canônica igual à da carga.
-- Roda num banco com a saas_geo_1 a saas_geo_4, a saas_clipping_1 e a saas_clipping_2, com ou sem as seguintes (a 3 a
-- 9): o c2 e o c4 somam à lista esperada só o que cada migração presente cria. Numa chamada só, depois de
-- "select set_config('ensaio.casos_url', <json de casos_url_canonica.json>, false)" na mesma sessão (o run_local.sh faz
-- isso); o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas
-- teste-clip2*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000d...., clientes "teste-clip2-a" e
-- "teste-clip2-b" e veículos "Veículo de teste 2 ...".
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência de clipping (clientes incluída)
--   c2 authenticated executa exatamente listar_materias, listar_clientes, incluir_materia e corrigir_materia (e as
--      rotas da 4, da 5, da 6, da 7 e da 8, se aplicadas); anon e public nenhuma função de clipping; service_role nenhuma de escrita nem interna
--   c3 as quatro rotas são security definer com search_path vazio e dono com bypassrls; as de leitura stable, as de
--      escrita volatile; as internas (url_canonica, url_limpa, recodificar_consulta, veiculo_por_nome) com search_path
--      vazio e security invoker
--   c4 RLS ligada e forçada nas 4 tabelas (mais 5 da 4, 3 da 5 e 1 da 6); 4 políticas (mais 4 da 4 e 3 da 5), só de select, só para authenticated, por saas.e_membro();
--      service_role com select, insert e update em clientes e só isso; a MOTIM já é cliente; a matéria aponta para o
--      cliente (chave estrangeira)
--   c5 clipping.url_canonica dá, em cada caso da tabela, a mesma saída da carga em Python (espaços Unicode nas pontas e
--      TAB, CR e LF no meio incluídos); endereço que não é http(s) com host, ou com mais de 2000 caracteres, dá 22023
--   c6 membro: listar_clientes por nome, com a contagem sem as excluídas; incluir_materia grava com origem "app",
--      criado_por, a URL canônica e o veículo (novo, ou o existente sem diferenciar maiúscula), e a matéria aparece em
--      listar_materias
--   c7 o mesmo link (com www, utm_ ou barra no fim) no mesmo cliente dá 23505 com o id no detalhe, também se a matéria
--      estiver excluída; noutro cliente entra
--   c8 quem não é membro (sem conta, Google de outro domínio, conta por senha nova de @motim.cc) recebe 42501 em
--      incluir e corrigir e 0 linhas em listar_clientes; anon não executa nenhuma; nada foi gravado
--   c9 corrigir_materia troca os campos do formulário e grava atualizado_por, sem mudar cliente, origem, criado_por nem
--      os campos fora do formulário; o link de outra matéria do cliente dá 23505; matéria excluída ou inexistente dá
--      P0002
--   c10 a entrada fora da regra é recusada: cliente inexistente (23503), tipo, alcance sem fonte, título vazio, veículo
--      vazio, tier e mídia longa (23514), URL que não é http(s) (22023)
--   c11 clientes: slug fora do formato e nome repetido são recusados; matéria de cliente inexistente direto na tabela
--      dá 23503; o gatilho troca atualizado_em
--   c12 service_role grava cliente e matéria direto na tabela, e não executa incluir_materia
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000d0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000d0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000d0003';
  u_membro2 uuid := '00000000-0000-4000-8000-0000000d0004';
  v_a bigint; m_a1 bigint; m_exc bigint; m_novo bigint; m_novo2 bigint; m_b bigint;
  n int; falhas text; t text; sql text; estado text; det text;
  caso jsonb;
begin
  -- dados de teste, como dono
  insert into clipping.clientes (marca, nome) values ('teste-clip2-b', 'Teste clip2 B'), ('teste-clip2-a', 'Teste clip2 A');
  insert into clipping.veiculos (nome, tier_padrao) values ('Veículo de teste 2 A', 1) returning id into v_a;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo,
                                 origem, porta_voz)
    values ('teste-clip2-a', v_a, 'https://exemplo2.test/a1', 'https://exemplo2.test/a1', 'Matéria A1', '2026-02-01',
            'materia', 'ensaio', 'Porta-voz de teste')
    returning id into m_a1;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo,
                                 origem, excluida_em, motivo_exclusao)
    values ('teste-clip2-a', v_a, 'https://exemplo2.test/exc', 'https://exemplo2.test/exc', 'Matéria excluída',
            '2026-02-02', 'materia', 'ensaio', now(), 'repetida')
    returning id into m_exc;

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro,  'teste-clip2@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,    'teste-clip2@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,   'teste-clip2-senha@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_membro2, 'teste-clip2-b@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-d-1',
     '{"email": "teste-clip2@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-d-2',
     '{"email": "teste-clip2@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-d-3',
     '{"email": "teste-clip2-senha@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_membro2, 'google', 'teste-d-4',
     '{"email": "teste-clip2-b@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());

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

  -- c2: lista exata de funções que authenticated executa; anon e public nenhuma; service_role nenhuma de escrita nem interna
  declare
    v_funcoes text[]; v_esperadas text[]; n_anon int; n_public int; n_servico int;
  begin
    select coalesce(array_agg(p.proname::text order by p.proname collate "C"), '{}') into v_funcoes
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('authenticated', p.oid, 'execute');
    select count(*) into n_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('anon', p.oid, 'execute');
    select count(*) into n_public from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('public', p.oid, 'execute');
    select count(*) into n_servico from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and p.proname in ('incluir_materia', 'corrigir_materia', 'veiculo_por_nome',
                                                      'url_canonica', 'url_limpa', 'recodificar_consulta')
        and has_function_privilege('service_role', p.oid, 'execute');
    select array_agg(f order by f collate "C") into v_esperadas from unnest(array['corrigir_materia', 'incluir_materia', 'listar_clientes', 'listar_materias']
        || case when to_regclass('clipping.curadores') is not null then array['definir_setor', 'definir_setor_do_cliente', 'definir_tier_cliente', 'definir_tier_setor', 'definir_tier_veiculo', 'tier_efetivo'] else '{}' end
        || case when to_regclass('clipping.porta_vozes') is not null then array['corrigir_pauta', 'corrigir_porta_voz', 'incluir_pauta', 'incluir_porta_voz', 'listar_participacoes', 'listar_pautas', 'listar_porta_vozes'] else '{}' end
        || case when to_regclass('clipping.veiculo_audiencia') is not null then array['listar_audiencias'] else '{}' end
        || case when to_regprocedure('clipping.corrigir_site_do_veiculo(text, text)') is not null then array['corrigir_site_do_veiculo'] else '{}' end
        || case when to_regprocedure('clipping.listar_tiers(text)') is not null then array['listar_tiers'] else '{}' end
        || case when to_regclass('clipping.metas') is not null then array['corrigir_ciclo', 'definir_ciclo', 'definir_meta', 'excluir_ciclo', 'listar_historico_de_metas', 'listar_metas'] else '{}' end) f;
    r := r || jsonb_build_object('c2', case
      when v_funcoes = v_esperadas
           and n_anon = 0 and n_public = 0 and n_servico = 0 then 'ok'
      else format('FALHOU: authenticated=%s anon=%s public=%s service_role=%s', array_to_string(v_funcoes, ', '),
                  n_anon, n_public, n_servico) end);
  end;

  -- c3: modo das funções
  r := r || jsonb_build_object('c3', case when
      (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace join pg_roles o on o.oid = p.proowner
       where ns.nspname = 'clipping' and p.prosecdef and p.proconfig = array['search_path=""'] and o.rolbypassrls
         and ((p.proname in ('listar_materias', 'listar_clientes') and p.provolatile = 's')
              or (p.proname in ('incluir_materia', 'corrigir_materia') and p.provolatile = 'v'))) = 4
      and (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'clipping' and p.proname in ('url_canonica', 'url_limpa', 'recodificar_consulta', 'veiculo_por_nome')
             and p.proconfig = array['search_path=""'] and not p.prosecdef) = 4
      and (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'clipping' and p.proname in ('url_canonica', 'url_limpa', 'recodificar_consulta')
             and p.provolatile = 'i') = 3
    then 'ok' else 'FALHOU' end);

  -- c4: RLS, políticas, service_role em clientes, a MOTIM e a chave estrangeira
  declare
    tem text := ''; priv text;
    com4 int := (to_regclass('clipping.curadores') is not null)::int;
    com5 int := (to_regclass('clipping.porta_vozes') is not null)::int;
    com6 int := (to_regclass('clipping.veiculo_audiencia') is not null)::int;
    com9 int := (to_regclass('clipping.metas') is not null)::int;
  begin
    foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
      if has_table_privilege('service_role', 'clipping.clientes', priv) then
        tem := tem || case when tem = '' then '' else ',' end || priv;
      end if;
    end loop;
    r := r || jsonb_build_object('c4', case when
        (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
         where ns.nspname = 'clipping' and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity) = 4 + 5 * com4 + 3 * com5 + com6 + 4 * com9
        and not exists (select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
                        where ns.nspname = 'clipping' and c.relkind in ('r', 'p') and not (c.relrowsecurity and c.relforcerowsecurity))
        and (select count(*) from pg_policies
             where schemaname = 'clipping' and cmd = 'SELECT' and roles = array['authenticated']::name[]
               and permissive = 'PERMISSIVE' and qual like '%saas.e_membro()%') = 4 + 4 * com4 + 3 * com5 + 4 * com9
        and (select count(*) from pg_policies where schemaname = 'clipping') = 4 + 4 * com4 + 3 * com5 + 4 * com9
        and tem = 'select,insert,update'
        and exists (select 1 from clipping.clientes where marca = 'motim')
        and exists (select 1 from pg_constraint where conname = 'materias_cliente' and contype = 'f'
                      and conrelid = 'clipping.materias'::regclass and confrelid = 'clipping.clientes'::regclass)
      then 'ok' else format('FALHOU: service_role em clientes=%s', tem) end);
  end;

  -- c5: URL canônica igual à da carga
  falhas := '';
  for caso in select * from jsonb_array_elements(current_setting('ensaio.casos_url')::jsonb -> 'casos') loop
    begin
      t := clipping.url_canonica(caso ->> 'url');
      if t is distinct from caso ->> 'canonica' then
        falhas := falhas || format(' %s deu %s (carga: %s);', caso ->> 'url', t, caso ->> 'canonica');
      end if;
    exception when others then
      falhas := falhas || format(' %s deu erro %s;', caso ->> 'url', sqlerrm);
    end;
  end loop;
  if jsonb_array_length(current_setting('ensaio.casos_url')::jsonb -> 'casos') < 20 then
    falhas := falhas || ' tabela de casos com menos de 20;';
  end if;
  foreach t in array array['ftp://exemplo2.test/a', 'https://', 'exemplo2.test/a', 'https://exem plo2.test/a',
                           'https://éxemplo2.test/a', 'https://:80/a', 'javascript:alert(1)', '',
                           'https://exemplo2.test/d?utm_x=' || repeat('%C3%A9', 400),
                           -- espaço que o \s do Python casa e o do Postgres não, no meio: a carga recusa
                           'https://exemplo2.test/a' || chr(160) || 'b', 'https://exemplo2.test/a' || chr(28) || 'b',
                           'https://exemplo2.test/a' || chr(8239) || 'b'] loop
    begin
      perform clipping.url_canonica(t);
      falhas := falhas || format(' aceitou %L;', t);
    exception when sqlstate '22023' then null;
    end;
  end loop;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6: o membro lista clientes e lança
  falhas := '';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  declare
    v_marcas text[]; v_contas bigint[];
  begin
    select array_agg(l.marca order by ordem), array_agg(l.materias order by ordem) into v_marcas, v_contas
      from clipping.listar_clientes() with ordinality as l(marca, nome, materias, ordem)
      where l.marca like 'teste-clip2-%';
    if v_marcas is distinct from array['teste-clip2-a', 'teste-clip2-b'] or v_contas is distinct from array[1, 0]::bigint[] then
      falhas := falhas || format(' listar_clientes=%s %s;', v_marcas, v_contas);
    end if;
    m_novo := clipping.incluir_materia('teste-clip2-a', '  Veículo de teste 2 Novo  ', ' http://www.Exemplo2.test/nova/?utm_source=x ',
                                       ' Matéria nova ', '2026-03-01', 'materia', 'Online', 1::smallint, 1500, 'ferramenta, 2026-03', true);
    m_novo2 := clipping.incluir_materia('teste-clip2-a', 'veículo de teste 2 a',
                                        chr(160) || 'https://exemplo2.test/nova2' || chr(10) || chr(8239),
                                        'Matéria nova 2', '2026-03-02', 'release');
    select count(*) into n from clipping.listar_materias('teste-clip2-a') l where l.id in (m_novo, m_novo2);
    if n <> 2 then
      falhas := falhas || format(' listar_materias viu %s das 2 novas;', n);
    end if;
  exception when others then
    falhas := falhas || ' erro: ' || sqlerrm || ';';
  end;
  execute 'reset role';
  if not exists (select 1 from clipping.materias m join clipping.veiculos v on v.id = m.veiculo_id
                 where m.id = m_novo and m.marca = 'teste-clip2-a' and m.origem = 'app' and m.criado_por = u_membro
                   and m.atualizado_por is null and m.url_original = 'http://www.Exemplo2.test/nova/?utm_source=x'
                   and m.url_canonica = 'https://exemplo2.test/nova' and m.titulo = 'Matéria nova'
                   and m.publicado_em = '2026-03-01' and m.tipo_conteudo = 'materia' and m.midia = 'Online' and m.tier = 1
                   and m.alcance = 1500 and m.alcance_fonte = 'ferramenta, 2026-03' and m.backlink
                   and v.nome = 'Veículo de teste 2 Novo') then
    falhas := falhas || ' matéria nova gravada errada;';
  end if;
  if not exists (select 1 from clipping.materias m where m.id = m_novo2 and m.veiculo_id = v_a and m.criado_por = u_membro
                   and m.url_original = 'https://exemplo2.test/nova2' and m.url_canonica = 'https://exemplo2.test/nova2'
                   and m.midia is null and m.alcance is null and m.backlink is null) then
    falhas := falhas || ' matéria 2 não reusou o veículo de mesmo nome em outra maiúscula;';
  end if;
  if (select count(*) from clipping.veiculos where lower(nome) = lower('Veículo de teste 2 A')) <> 1 then
    falhas := falhas || ' veículo duplicado;';
  end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7: o mesmo link no mesmo cliente
  falhas := '';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro2, 'role', 'authenticated')::text, true);
  foreach t in array array['https://exemplo2.test/nova', 'https://www.exemplo2.test/nova/', 'http://exemplo2.test/nova?utm_medium=y',
                           'https://exemplo2.test/exc/'] loop
    begin
      execute 'set local role authenticated';
      perform clipping.incluir_materia('teste-clip2-a', 'Veículo de teste 2 A', t, 'Repetida', '2026-03-03', 'materia');
      execute 'reset role';
      falhas := falhas || format(' entrou %s;', t);
    exception when others then
      get stacked diagnostics estado = returned_sqlstate, det = pg_exception_detail;
      execute 'reset role';
      if estado <> '23505' or det not in ('id ' || m_novo, 'id ' || m_exc) then
        falhas := falhas || format(' %s deu %s (%s);', t, estado, det);
      end if;
    end;
  end loop;
  begin
    execute 'set local role authenticated';
    m_b := clipping.incluir_materia('teste-clip2-b', 'Veículo de teste 2 A', 'https://exemplo2.test/nova', 'Noutro cliente',
                                    '2026-03-03', 'materia');
    execute 'reset role';
  exception when others then
    execute 'reset role';
    falhas := falhas || ' noutro cliente recusada: ' || sqlerrm || ';';
  end;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8: quem não é membro
  falhas := '';
  select count(*) into n from clipping.materias;
  declare
    casos jsonb := jsonb_build_array(jsonb_build_array('sem_conta', 'authenticated', null),
                                     jsonb_build_array('outro_dominio', 'authenticated', u_fora),
                                     jsonb_build_array('senha_nova', 'authenticated', u_senha),
                                     jsonb_build_array('anon', 'anon', null));
    k int;
  begin
    for caso in select * from jsonb_array_elements(casos) loop
      perform set_config('request.jwt.claims',
        case when caso ->> 2 is null then jsonb_build_object('role', caso ->> 1)::text
             else jsonb_build_object('sub', caso ->> 2, 'role', caso ->> 1)::text end, true);
      foreach sql in array array[
          format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A',
                 'https://exemplo2.test/intrusa', 'Intrusa', '2026-03-04', 'materia'),
          format('select clipping.corrigir_materia(%s, %L, %L, %L, %L, %L)', m_a1, 'Veículo de teste 2 A',
                 'https://exemplo2.test/intrusa', 'Intrusa', '2026-03-04', 'materia')] loop
        begin
          execute format('set local role %I', caso ->> 1);
          execute sql;
          execute 'reset role';
          falhas := falhas || format(' %s gravou;', caso ->> 0);
        exception when others then
          get stacked diagnostics estado = returned_sqlstate;
          execute 'reset role';
          if estado <> '42501' then
            falhas := falhas || format(' %s deu %s;', caso ->> 0, estado);
          end if;
        end;
      end loop;
      begin
        execute format('set local role %I', caso ->> 1);
        select count(*) into k from clipping.listar_clientes();
        execute 'reset role';
        if caso ->> 0 = 'anon' or k <> 0 then
          falhas := falhas || format(' %s leu %s clientes;', caso ->> 0, k);
        end if;
      exception when insufficient_privilege then
        execute 'reset role';
        if caso ->> 0 <> 'anon' then
          falhas := falhas || format(' %s sem execute em listar_clientes;', caso ->> 0);
        end if;
      end;
    end loop;
  end;
  if (select count(*) from clipping.materias) <> n
     or exists (select 1 from clipping.materias where url_canonica = 'https://exemplo2.test/intrusa')
     or (select titulo from clipping.materias where id = m_a1) <> 'Matéria A1' then
    falhas := falhas || ' algo foi gravado;';
  end if;
  r := r || jsonb_build_object('c8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9: corrigir
  falhas := '';
  update clipping.materias set atualizado_em = '2020-01-01' where id = m_a1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro2, 'role', 'authenticated')::text, true);
  begin
    execute 'set local role authenticated';
    perform clipping.corrigir_materia(m_a1, 'Veículo de teste 2 Corrigido',
                                      chr(8199) || 'https://www.exemplo2.test/a1-corrigida/' || chr(160) || chr(9),
                                      'Matéria A1 corrigida', '2026-02-10', 'conteudo_de_marca', 'Impresso', 3::smallint,
                                      20, 'tiragem', false);
    execute 'reset role';
  exception when others then
    execute 'reset role';
    falhas := falhas || ' correção recusada: ' || sqlerrm || ';';
  end;
  if not exists (select 1 from clipping.materias m join clipping.veiculos v on v.id = m.veiculo_id
                 where m.id = m_a1 and m.marca = 'teste-clip2-a' and m.origem = 'ensaio' and m.criado_por is null
                   and m.atualizado_por = u_membro2 and m.porta_voz = 'Porta-voz de teste'
                   and m.url_original = 'https://www.exemplo2.test/a1-corrigida/'
                   and m.url_canonica = 'https://exemplo2.test/a1-corrigida' and m.titulo = 'Matéria A1 corrigida'
                   and m.publicado_em = '2026-02-10' and m.tipo_conteudo = 'conteudo_de_marca' and m.midia = 'Impresso'
                   and m.tier = 3 and m.alcance = 20 and m.alcance_fonte = 'tiragem' and not m.backlink
                   and m.atualizado_em > '2025-01-01' and v.nome = 'Veículo de teste 2 Corrigido') then
    falhas := falhas || ' correção gravada errada;';
  end if;
  -- a correção de matéria lançada pelo app não troca criado_por
  begin
    execute 'set local role authenticated';
    perform clipping.corrigir_materia(m_novo, 'Veículo de teste 2 Novo', 'https://exemplo2.test/nova', 'Matéria nova, título novo',
                                      '2026-03-01', 'materia');
    execute 'reset role';
  exception when others then
    execute 'reset role';
    falhas := falhas || ' correção do próprio link recusada: ' || sqlerrm || ';';
  end;
  if not exists (select 1 from clipping.materias where id = m_novo and criado_por = u_membro and atualizado_por = u_membro2
                   and titulo = 'Matéria nova, título novo' and midia is null and alcance is null) then
    falhas := falhas || ' correção da matéria do app gravada errada;';
  end if;
  foreach sql in array array[
      format('select clipping.corrigir_materia(%s, %L, %L, %L, %L, %L)', m_a1, 'Veículo de teste 2 A',
             'https://exemplo2.test/nova/', 'Rouba o link', '2026-02-10', 'materia'),
      format('select clipping.corrigir_materia(%s, %L, %L, %L, %L, %L)', m_exc, 'Veículo de teste 2 A',
             'https://exemplo2.test/exc2', 'Excluída', '2026-02-10', 'materia'),
      format('select clipping.corrigir_materia(%s, %L, %L, %L, %L, %L)', -1, 'Veículo de teste 2 A',
             'https://exemplo2.test/nada', 'Nada', '2026-02-10', 'materia')] loop
    begin
      execute 'set local role authenticated';
      execute sql;
      execute 'reset role';
      falhas := falhas || ' passou: ' || left(sql, 80) || ';';
    exception when others then
      get stacked diagnostics estado = returned_sqlstate;
      execute 'reset role';
      if estado not in ('23505', 'P0002') then
        falhas := falhas || format(' %s deu %s;', left(sql, 60), estado);
      end if;
    end;
  end loop;
  if (select url_canonica from clipping.materias where id = m_a1) <> 'https://exemplo2.test/a1-corrigida'
     or (select titulo from clipping.materias where id = m_exc) <> 'Matéria excluída' then
    falhas := falhas || ' correção recusada mudou a matéria;';
  end if;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10: entrada fora da regra, como membro
  falhas := '';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  declare
    ruins text[] := array[
      ['23503', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-nao-existe', 'V', 'https://exemplo2.test/r1', 'T', '2026-01-01', 'materia')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r2', 'T', '2026-01-01', 'nota')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L, null, null, 10)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r3', 'T', '2026-01-01', 'materia')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r4', '   ', '2026-01-01', 'materia')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', '   ', 'https://exemplo2.test/r5', 'T', '2026-01-01', 'materia')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L, null, 4::smallint)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r6', 'T', '2026-01-01', 'materia')],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r7', 'T', '2026-01-01', 'materia', repeat('m', 101))],
      ['23514', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A', 'https://exemplo2.test/r8', 'T', '1980-01-01', 'materia')],
      ['22023', format('select clipping.incluir_materia(%L, %L, %L, %L, %L, %L)', 'teste-clip2-a', 'Veículo de teste 2 A', 'ftp://exemplo2.test/r9', 'T', '2026-01-01', 'materia')],
      ['22023', format('select clipping.corrigir_materia(%s, %L, %L, %L, %L, %L)', m_novo2, 'Veículo de teste 2 A', 'javascript:alert(1)', 'T', '2026-01-01', 'materia')]];
    i int;
  begin
    for i in 1 .. array_length(ruins, 1) loop
      begin
        execute 'set local role authenticated';
        execute ruins[i][2];
        execute 'reset role';
        falhas := falhas || ' passou: ' || left(ruins[i][2], 120) || ';';
      exception when others then
        get stacked diagnostics estado = returned_sqlstate;
        execute 'reset role';
        if estado <> ruins[i][1] then
          falhas := falhas || format(' %s deu %s, esperado %s;', left(ruins[i][2], 120), estado, ruins[i][1]);
        end if;
      end;
    end loop;
  end;
  if exists (select 1 from clipping.materias where url_canonica like 'https://exemplo2.test/r%') then
    falhas := falhas || ' gravou entrada ruim;';
  end if;
  r := r || jsonb_build_object('c10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c11: clientes e a chave estrangeira, como dono
  falhas := '';
  foreach sql in array array[
      'insert into clipping.clientes (marca, nome) values (''Teste-Clip2-C'', ''Teste clip2 C'')',
      'insert into clipping.clientes (marca, nome) values (''teste-clip2-c'', '' Teste clip2 C'')',
      'insert into clipping.clientes (marca, nome) values (''teste-clip2-c'', '''')'] loop
    begin
      execute sql;
      falhas := falhas || ' passou: ' || sql || ';';
    exception when check_violation then null;
    end;
  end loop;
  begin
    insert into clipping.clientes (marca, nome) values ('teste-clip2-c', 'Teste clip2 A');
    falhas := falhas || ' nome repetido entrou;';
  exception when unique_violation then null;
  end;
  begin
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
      values ('teste-clip2-sem-cliente', v_a, 'https://exemplo2.test/f', 'https://exemplo2.test/f', 'T', '2026-01-01', 'materia', 'ensaio');
    falhas := falhas || ' matéria sem cliente entrou;';
  exception when foreign_key_violation then null;
  end;
  update clipping.clientes set atualizado_em = '2020-01-01' where marca = 'teste-clip2-b';
  update clipping.clientes set nome = 'Teste clip2 B novo' where marca = 'teste-clip2-b';
  if (select atualizado_em from clipping.clientes where marca = 'teste-clip2-b') < '2025-01-01' then
    falhas := falhas || ' atualizado_em de clientes não mudou;';
  end if;
  r := r || jsonb_build_object('c11', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c12: service_role grava direto e não executa a rota do app
  falhas := '';
  perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
  begin
    execute 'set local role service_role';
    insert into clipping.clientes (marca, nome) values ('teste-clip2-s', 'Teste clip2 S'), ('teste-clip2-t', 'Teste clip2 T');
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
      values ('teste-clip2-s', v_a, 'https://exemplo2.test/s', 'https://exemplo2.test/s', 'S', '2026-01-01', 'materia', 'ensaio');
    update clipping.clientes set nome = 'Teste clip2 S2' where marca = 'teste-clip2-s';
    execute 'reset role';
  exception when others then
    execute 'reset role';
    falhas := falhas || ' gravar: ' || sqlerrm || ';';
  end;
  begin
    execute 'set local role service_role';
    perform clipping.incluir_materia('teste-clip2-s', 'Veículo de teste 2 A', 'https://exemplo2.test/s2', 'S2', '2026-01-01', 'materia');
    execute 'reset role';
    falhas := falhas || ' service_role executou incluir_materia;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  -- o cliente sem matérias, para a chave estrangeira não esconder um delete liberado
  begin
    execute 'set local role service_role';
    delete from clipping.clientes where marca = 'teste-clip2-t';
    execute 'reset role';
    falhas := falhas || ' service_role apagou cliente;';
  exception when insufficient_privilege then
    execute 'reset role';
  when others then
    execute 'reset role';
    falhas := falhas || ' delete de cliente deu ' || sqlerrm || ';';
  end;
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_2: %', r;
end;
$t$;
