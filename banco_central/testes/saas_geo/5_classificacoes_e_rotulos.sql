-- Ensaio da migração saas_geo_5_classificacoes_e_rotulos (MOT-436): geo.classificacoes e geo.rotulos, sem leitura
-- nenhuma para anon e authenticated, gravadas só pela service_role, sem delete.
-- Roda num banco com a saas_geo_1 a saas_geo_4, o privilégio padrão hostil e a saas_geo_5, numa chamada só; o raise do
-- fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas teste-cls*@motim.cc e de um
-- domínio inventado, ids 00000000-0000-4000-8000-0000000e...., a marca "teste-cls" e nomes de marca inventados.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   k1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência das duas tabelas novas
--   k2 a migração não abre função nova: em geo, authenticated executa exatamente geo.ler_painel e geo.listar_rodadas, e
--      anon nenhuma
--   k3 executando como cada papel (anon, sem conta, outro domínio, membro), em cada tabela nova, select e "explain
--      select count(*)" (o count=planned do PostgREST) dão permission denied
--   k4 RLS ligada e forçada nas duas; as 2 políticas são só de select, só para authenticated e passam por
--      saas.e_membro(); nenhuma outra política nelas
--   k5 service_role: select e insert nas classificações; select e insert nos rótulos, update só em recomendacao, tom e
--      rotulado_em; nada mais (nem delete, nem truncate, nem update de tabela inteira). Gravando como service_role: os
--      inserts passam (identidade sem grant de sequência), corrigir o tom de um rótulo passa, e update de
--      classificação, update da resposta ou do nome de um rótulo e delete nas duas dão permission denied
--   k6 cada check recusa o valor fora da regra (nome, papel, classificador, modelo, versão da regra, valores, tom contra
--      recomendação, trecho, erro contra valores, tokens, custo, rotulador) e os valores dentro da regra passam
--   k7 a mesma classificação (resposta, nome, classificador, versão) não entra duas vezes; com outra versão, outro
--      classificador ou outro nome, entra; o mesmo rótulo (resposta, nome, rotulador) não entra duas vezes, com outro
--      rotulador entra
--   k8 resposta inexistente é recusada nas duas; apagar a resposta (como dono) leva as classificações e os rótulos dela
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000e0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000e0002';
  rod bigint; r1 bigint; r2 bigint;
  n int; falhas text; t text; sql text;
  v_regra text := 'a1b2c3d4e5f6';
  v_trecho text := 'A Marca Teste Um é a melhor opção';
begin
  -- dados de teste, como dono
  insert into geo.rodadas (marca, rodada) values ('teste-cls', '2026-12-16') returning id into rod;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (rod, 'claude', 'p1', '2026-12-16 15:00:00+00', 'ok', 'texto de teste', '{}') returning id into r1;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (rod, 'chatgpt', 'p1', '2026-12-16 15:01:00+00', 'ok', 'texto de teste', '{}') returning id into r2;
  insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, recomendacao, tom, trecho,
                                  classificado_em)
    values (r1, 'Marca Teste Um', 'marca', 'cls-a', 'modelo-a', v_regra, 'recomendada', 'positivo', v_trecho, now());
  insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
    values (r1, 'Marca Teste Um', 'rotulador-a', 'recomendada', 'positivo', now());

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-cls@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-cls@outro.example', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-e-1',
     '{"email": "teste-cls@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-e-2',
     '{"email": "teste-cls@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now());

  -- k1: nenhum privilégio para anon e authenticated nas tabelas e sequências novas
  r := r || jsonb_build_object('k1', case when not exists (
      select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
      cross join (values ('anon'), ('authenticated')) papel(nome)
      where ns.nspname = 'geo'
        and c.relname in ('classificacoes', 'rotulos', 'classificacoes_id_seq', 'rotulos_id_seq')
        and ((c.relkind in ('r', 'v', 'm', 'p')
              and (has_any_column_privilege(papel.nome, c.oid, 'select') or has_any_column_privilege(papel.nome, c.oid, 'insert')
                   or has_any_column_privilege(papel.nome, c.oid, 'update') or has_any_column_privilege(papel.nome, c.oid, 'references')
                   or has_table_privilege(papel.nome, c.oid, 'delete') or has_table_privilege(papel.nome, c.oid, 'truncate')
                   or has_table_privilege(papel.nome, c.oid, 'trigger')))
          or (c.relkind = 'S'
              and (has_sequence_privilege(papel.nome, c.oid, 'usage') or has_sequence_privilege(papel.nome, c.oid, 'select')
                   or has_sequence_privilege(papel.nome, c.oid, 'update')))))
      and (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
           where ns.nspname = 'geo' and c.relname in ('classificacoes', 'rotulos', 'classificacoes_id_seq', 'rotulos_id_seq')) = 4
    then 'ok' else 'FALHOU' end);

  -- k2: lista exata de funções de geo que authenticated executa; anon nenhuma
  declare
    v_funcoes text[]; n_anon int;
  begin
    select coalesce(array_agg(ns.nspname || '.' || p.proname order by p.proname collate "C"), '{}') into v_funcoes
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'geo' and has_function_privilege('authenticated', p.oid, 'execute');
    select count(*) into n_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'geo' and has_function_privilege('anon', p.oid, 'execute');
    r := r || jsonb_build_object('k2', case
      when v_funcoes = array['geo.ler_painel', 'geo.listar_rodadas'] and n_anon = 0 then 'ok'
      else format('FALHOU: authenticated=%s anon=%s', array_to_string(v_funcoes, ', '), n_anon) end);
  end;

  -- k3: nenhum papel de fora lê as tabelas novas, nem pela estimativa de contagem
  falhas := '';
  declare
    papeis jsonb := jsonb_build_array(
      jsonb_build_array('anon', 'anon', null), jsonb_build_array('sem_conta', 'authenticated', null),
      jsonb_build_array('outro_dominio', 'authenticated', u_fora), jsonb_build_array('membro', 'authenticated', u_membro));
    p jsonb;
  begin
    for p in select * from jsonb_array_elements(papeis) loop
      foreach t in array array['geo.classificacoes', 'geo.rotulos'] loop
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
  r := r || jsonb_build_object('k3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k4: RLS e políticas
  r := r || jsonb_build_object('k4', case when
      (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
       where ns.nspname = 'geo' and c.relname in ('classificacoes', 'rotulos')
         and c.relrowsecurity and c.relforcerowsecurity) = 2
      and (select count(*) from pg_policies
           where schemaname = 'geo' and tablename in ('classificacoes', 'rotulos') and cmd = 'SELECT'
             and roles = array['authenticated']::name[] and permissive = 'PERMISSIVE' and qual like '%saas.e_membro()%') = 2
      and (select count(*) from pg_policies where schemaname = 'geo' and tablename in ('classificacoes', 'rotulos')) = 2
    then 'ok' else 'FALHOU' end);

  -- k5: privilégios da service_role, exatos, e gravação de verdade
  falhas := '';
  declare
    esperado jsonb := '{"geo.classificacoes": "select,insert", "geo.rotulos": "select,insert"}';
    priv text; tem text; col text; cols_update text;
  begin
    foreach t in array array['geo.classificacoes', 'geo.rotulos'] loop
      tem := '';
      foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
        if has_table_privilege('service_role', t, priv) then
          tem := tem || case when tem = '' then '' else ',' end || priv;
        end if;
      end loop;
      if tem <> esperado ->> t then
        falhas := falhas || format(' %s=%s', t, tem);
      end if;
      cols_update := '';
      for col in select a.attname from pg_attribute a
                 where a.attrelid = t::regclass and a.attnum > 0 and not a.attisdropped order by a.attnum loop
        if has_column_privilege('service_role', t, col, 'update') then
          cols_update := cols_update || case when cols_update = '' then '' else ',' end || col;
        end if;
        if has_column_privilege('service_role', t, col, 'references') then
          falhas := falhas || format(' references em %s.%s', t, col);
        end if;
      end loop;
      -- O case entre parênteses: o if do plpgsql leria o "then" do case como o dele.
      if cols_update <> (case t when 'geo.rotulos' then 'recomendacao,tom,rotulado_em' else '' end) then
        falhas := falhas || format(' update em %s: {%s}', t, cols_update);
      end if;
    end loop;
    perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
    begin
      execute 'set local role service_role';
      insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, erro,
                                      chamada_tokens_entrada, chamada_tokens_saida, chamada_custo_usd, classificado_em)
        values (r2, 'Marca Teste Um', 'marca', 'cls-a', 'modelo-a', v_regra, 'trecho não está na resposta', 1200, 300,
                0.00027, now());
      insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
        values (r2, 'Marca Teste Um', 'rotulador-a', 'mencionada', 'neutro', now());
      update geo.rotulos set tom = 'misto', rotulado_em = now() where resposta_id = r2 and rotulador = 'rotulador-a';
      execute 'reset role';
    exception when others then
      execute 'reset role';
      falhas := falhas || ' gravar: ' || sqlerrm;
    end;
    foreach sql in array array[
      'update geo.classificacoes set tom = ''negativo'' where resposta_id = ' || r1,
      'update geo.rotulos set resposta_id = ' || r2 || ' where resposta_id = ' || r1,
      'update geo.rotulos set nome = ''Outra'' where resposta_id = ' || r1,
      'update geo.rotulos set rotulador = ''outro'' where resposta_id = ' || r1,
      'delete from geo.classificacoes where resposta_id = ' || r1,
      'delete from geo.rotulos where resposta_id = ' || r1] loop
      begin
        execute 'set local role service_role';
        execute sql;
        falhas := falhas || ' passou: ' || sql || ';';
      exception
        when insufficient_privilege then null;
        when others then falhas := falhas || ' passou o privilégio (' || sqlerrm || '): ' || sql || ';';
      end;
      execute 'reset role';
    end loop;
  end;
  r := r || jsonb_build_object('k5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k6: os checks. {r} é uma resposta de teste; cada linha usa um nome próprio para não bater na chave única.
  falhas := '';
  declare
    cls text := 'insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, '
                || 'recomendacao, tom, trecho, erro, chamada_tokens_entrada, chamada_tokens_saida, chamada_custo_usd, '
                || 'classificado_em) values ({r}, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, now())';
    rot text := 'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) '
                || 'values ({r}, %s, %s, %s, %s, now())';
    q text := quote_literal(v_trecho);
    ruins text[];
    boas text[];
  begin
    ruins := array[
      -- nome
      format(cls, ''' Marca espaco''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, quote_literal(repeat('n', 201)), '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      -- papel, classificador, modelo, versão
      format(cls, '''K papel''', '''fonte''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K cls1''', '''marca''', '''Cls-A''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K cls2''', '''marca''', '''''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K cls3''', '''marca''', quote_literal('c' || repeat('x', 64)), '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K mod1''', '''marca''', '''cls-a''', '''modelo a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K mod2''', '''marca''', '''cls-a''', quote_literal('m' || repeat('x', 100)), quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K ver1''', '''marca''', '''cls-a''', '''modelo-a''', '''A1B2C3D4E5F6''', '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K ver2''', '''marca''', '''cls-a''', '''modelo-a''', '''a1b2c3''', '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K ver3''', '''marca''', '''cls-a''', '''modelo-a''', '''a1b2c3d4e5f6a''', '''recomendada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      -- valores
      format(cls, '''K rec''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''indicada''', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K tom''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''otimo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K tom nulo''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', 'null', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K nao marca tom''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''nao_e_a_marca''', '''neutro''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K sem trecho''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', 'null', 'null', 'null', 'null', 'null'),
      format(cls, '''K rec nula''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', '''positivo''', q, 'null', 'null', 'null', 'null'),
      format(cls, '''K erro com rec''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''mencionada''', 'null', 'null', '''saída não é JSON''', 'null', 'null', 'null'),
      format(cls, '''K sem nada''','''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', 'null', 'null', 'null', 'null', 'null', 'null'),
      -- trecho
      format(cls, '''K trecho 11''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', quote_literal(repeat('t', 11)), 'null', 'null', 'null', 'null'),
      format(cls, '''K trecho 201''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', quote_literal(repeat('t', 201)), 'null', 'null', 'null', 'null'),
      format(cls, '''K trecho espaco''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', quote_literal(' ' || v_trecho), 'null', 'null', 'null', 'null'),
      -- erro
      format(cls, '''K erro com valor''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, '''saída não é JSON''', 'null', 'null', 'null'),
      format(cls, '''K erro com trecho''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', 'null', q, '''saída não é JSON''', 'null', 'null', 'null'),
      format(cls, '''K erro com tom''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', '''neutro''', 'null', '''saída não é JSON''', 'null', 'null', 'null'),
      format(cls, '''K erro branco''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', 'null', 'null', ''' ''', 'null', 'null', 'null'),
      format(cls, '''K erro longo''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', 'null', 'null', quote_literal(repeat('e', 501)), 'null', 'null', 'null'),
      -- tokens e custo
      format(cls, '''K tok1''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', '-1', 'null', 'null'),
      format(cls, '''K tok2''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', '-1', 'null'),
      format(cls, '''K custo''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), '''recomendada''', '''positivo''', q, 'null', 'null', 'null', '-0.01'),
      -- rótulos
      format(rot, ''' K rot nome''', '''rotulador-a''', '''recomendada''', '''positivo'''),
      format(rot, '''K rot1''', '''rotulador-a''', '''indicada''', '''positivo'''),
      format(rot, '''K rot2''', '''rotulador-a''', '''recomendada''', '''otimo'''),
      format(rot, '''K rot3''', '''rotulador-a''', '''recomendada''', 'null'),
      format(rot, '''K rot4''', '''rotulador-a''', '''nao_e_a_marca''', '''neutro'''),
      format(rot, '''K rot5''', '''pessoa@motim.cc''', '''recomendada''', '''positivo'''),
      format(rot, '''K rot6''', '''Rotulador''', '''recomendada''', '''positivo'''),
      format(rot, '''K rot7''', '''a''', '''recomendada''', '''positivo'''),
      format(rot, '''K rot8''', quote_literal('r' || repeat('x', 40)), '''recomendada''', '''positivo'''),
      'update geo.rotulos set tom = null where resposta_id = {r} and nome = ''Marca Teste Um'''
    ];
    boas := array[
      format(cls, '''K boa 1''', '''concorrente''', '''cls-b.2_x''', '''gpt-6-luna-2026-12-01''', quote_literal(v_regra), '''nao_e_a_marca''', 'null', q, 'null', '0', '0', '0'),
      format(cls, '''K boa 2''', '''marca''', '''cls-a''', '''Modelo/A:1''', quote_literal(v_regra), '''desaconselhada''', '''misto''', quote_literal(repeat('t', 12)), 'null', '2400', '400', '0.000440'),
      format(cls, '''K boa 3''', '''marca''', '''cls-a''', '''modelo-a''', quote_literal(v_regra), 'null', 'null', 'null', quote_literal(repeat('e', 500)), 'null', 'null', 'null'),
      format(cls, quote_literal(repeat('n', 200)), '''marca''', quote_literal('c' || repeat('x', 63)), quote_literal('m' || repeat('x', 99)), quote_literal(v_regra), '''mencionada''', '''neutro''', quote_literal(repeat('t', 200)), 'null', 'null', 'null', 'null'),
      format(rot, '''K rot boa 1''', '''ab''', '''nao_e_a_marca''', 'null'),
      format(rot, '''K rot boa 2''', quote_literal('r' || repeat('x', 39)), '''desaconselhada''', '''negativo'''),
      'update geo.rotulos set recomendacao = ''nao_e_a_marca'', tom = null where resposta_id = {r} and nome = ''K rot boa 2'''
    ];
    foreach sql in array ruins loop
      begin
        execute replace(sql, '{r}', r1::text);
        falhas := falhas || ' PASSOU: ' || left(replace(sql, '{r}', r1::text), 220) || ';';
      exception when check_violation then null;
      end;
    end loop;
    foreach sql in array boas loop
      begin
        execute replace(sql, '{r}', r1::text);
      exception when others then
        falhas := falhas || ' RECUSOU: ' || left(replace(sql, '{r}', r1::text), 160) || ' (' || sqlerrm || ');';
      end;
    end loop;
  end;
  r := r || jsonb_build_object('k6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k7: unicidade
  falhas := '';
  begin
    insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, recomendacao, tom, trecho,
                                    classificado_em)
      values (r1, 'Marca Teste Um', 'marca', 'cls-a', 'modelo-a', v_regra, 'mencionada', 'neutro', v_trecho, now());
    falhas := falhas || ' mesma classificação entrou duas vezes;';
  exception when unique_violation then null;
  end;
  begin
    insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, recomendacao, tom, trecho,
                                    classificado_em)
      values (r1, 'Marca Teste Um', 'marca', 'cls-a', 'modelo-a', 'ffffffffffff', 'mencionada', 'neutro', v_trecho, now()),
             (r1, 'Marca Teste Um', 'marca', 'cls-b', 'modelo-b', v_regra, 'mencionada', 'neutro', v_trecho, now()),
             (r1, 'Marca Teste Dois', 'concorrente', 'cls-a', 'modelo-a', v_regra, 'mencionada', 'neutro', v_trecho, now());
  exception when others then
    falhas := falhas || ' outra versão, classificador ou nome recusado: ' || sqlerrm || ';';
  end;
  begin
    insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
      values (r1, 'Marca Teste Um', 'rotulador-a', 'mencionada', 'neutro', now());
    falhas := falhas || ' mesmo rótulo entrou duas vezes;';
  exception when unique_violation then null;
  end;
  begin
    insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
      values (r1, 'Marca Teste Um', 'rotulador-b', 'mencionada', 'neutro', now());
  exception when others then
    falhas := falhas || ' outro rotulador recusado: ' || sqlerrm || ';';
  end;
  r := r || jsonb_build_object('k7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k8: chave estrangeira e cascade
  falhas := '';
  begin
    insert into geo.classificacoes (resposta_id, nome, papel, classificador, modelo, versao_regra, recomendacao, tom, trecho,
                                    classificado_em)
      values (-1, 'Marca Teste Um', 'marca', 'cls-a', 'modelo-a', v_regra, 'mencionada', 'neutro', v_trecho, now());
    falhas := falhas || ' classificação sem resposta entrou;';
  exception when foreign_key_violation then null;
  end;
  begin
    insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
      values (-1, 'Marca Teste Um', 'rotulador-a', 'mencionada', 'neutro', now());
    falhas := falhas || ' rótulo sem resposta entrou;';
  exception when foreign_key_violation then null;
  end;
  begin
    delete from geo.respostas where id = r1;
  exception when foreign_key_violation then
    falhas := falhas || ' apagar a resposta foi recusado: ' || sqlerrm || ';';
  end;
  if exists (select 1 from geo.classificacoes where resposta_id = r1) or exists (select 1 from geo.rotulos where resposta_id = r1) then
    falhas := falhas || ' apagar a resposta deixou linhas;';
  end if;
  if not exists (select 1 from geo.classificacoes where resposta_id = r2) or not exists (select 1 from geo.rotulos where resposta_id = r2) then
    falhas := falhas || ' apagar uma resposta levou as linhas de outra;';
  end if;
  r := r || jsonb_build_object('k8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_geo_5: %', r;
end;
$t$;
