-- Ensaio da migração saas_geo_5_classificacoes_e_rotulos (MOT-436): geo.chamadas_classificacao, geo.classificacoes e
-- geo.rotulos, sem leitura nenhuma para anon e authenticated, gravadas só pela service_role, sem delete.
-- Roda num banco com a saas_geo_1 a saas_geo_4, os dois privilégios padrão hostis, a foto do catálogo (5_foto_antes.sql)
-- e a saas_geo_5, numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de
-- teste: contas teste-cls*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000e...., a marca
-- "teste-cls" e nomes de marca inventados.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   k1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência das três tabelas novas
--   k2 a migração não abre função nova: em geo, authenticated executa exatamente geo.ler_painel e geo.listar_rodadas, e
--      anon nenhuma
--   k3 executando como cada papel (anon, sem conta, outro domínio, membro), em cada tabela nova, select e "explain
--      select count(*)" (o count=planned do PostgREST) dão permission denied
--   k4 RLS ligada e forçada nas três; as 3 políticas são só de select, só para authenticated e passam por
--      saas.e_membro(); nenhuma outra política nelas
--   k5 service_role: select e insert nas chamadas e nas classificações; select e insert nos rótulos, update só em
--      recomendacao, tom e rotulado_em; nada mais, nem nas sequências. Gravando como service_role: os inserts passam
--      (identidade sem grant de sequência), corrigir o tom de um rótulo passa, e update de chamada ou de classificação,
--      update da resposta, do nome ou do rotulador de um rótulo, delete e truncate nas três dão permission denied
--   k6 cada check recusa o valor fora da regra e cada coluna obrigatória recusa o nulo; os valores dentro da regra
--      passam, e o custo volta com as 6 casas
--   k7 a mesma chamada (resposta, classificador, versão), a mesma classificação (chamada, nome) e o mesmo rótulo
--      (resposta, nome, rotulador) não entram duas vezes; com outra versão, outro classificador, outro nome ou outro
--      rotulador, entram
--   k8 chaves estrangeiras: resposta ou chamada inexistente é recusada; classificação de chamada com erro é recusada;
--      apagar a resposta ou a rodada com rótulo é recusado; sem rótulo, apagar a resposta leva as chamadas e as
--      classificações dela e não as de outra
--   k9 a foto do catálogo depois da migração difere da de antes exatamente pelo que a saas_geo_5 cria: nada além das
--      três tabelas é criado, e nenhum objeto que já existia muda, naquilo que a foto cobre (a lista está em
--      5_foto_antes.sql)
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000e0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000e0002';
  rod bigint; r1 bigint; r2 bigint; c1 bigint; c2 bigint; c_erro bigint;
  falhas text; t text; sql text;
  v_regra text := 'a1b2c3d4e5f6';
  v_trecho text := 'A Marca Teste Um é a melhor opção';
  tabelas text[] := array['geo.chamadas_classificacao', 'geo.classificacoes', 'geo.rotulos'];
begin
  -- k9 primeiro: nada abaixo mexe no catálogo, mas a foto vale mais tirada antes de tudo.
  declare
    sobra text[]; falta text[];
    -- As 3 tabelas (dono e service_role só com select e insert), as 26 colunas delas, as 26 restrições, as 3 sequências
    -- (só o dono), os 7 índices, as 3 colunas de rótulo que a service_role corrige e as 3 políticas. Em ordem de bytes
    -- (collate "C").
    esperado text[] := array[
      'atributo geo.chamadas_classificacao.classificado_em timestamp with time zone notnull=t ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.classificador text notnull=t ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.custo_usd numeric(12,6) notnull=f ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.erro text notnull=f ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.id bigint notnull=t ident=a ger=- padrao=-',
      'atributo geo.chamadas_classificacao.modelo text notnull=t ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.resposta_id bigint notnull=t ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.tokens_entrada integer notnull=f ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.tokens_saida integer notnull=f ident=- ger=- padrao=-',
      'atributo geo.chamadas_classificacao.valida boolean notnull=f ident=- ger=s padrao=(erro IS NULL)',
      'atributo geo.chamadas_classificacao.versao_regra text notnull=t ident=- ger=- padrao=-',
      'atributo geo.classificacoes.chamada_id bigint notnull=t ident=- ger=- padrao=-',
      'atributo geo.classificacoes.chamada_valida boolean notnull=t ident=- ger=- padrao=true',
      'atributo geo.classificacoes.id bigint notnull=t ident=a ger=- padrao=-',
      'atributo geo.classificacoes.nome text notnull=t ident=- ger=- padrao=-',
      'atributo geo.classificacoes.papel text notnull=t ident=- ger=- padrao=-',
      'atributo geo.classificacoes.recomendacao text notnull=t ident=- ger=- padrao=-',
      'atributo geo.classificacoes.tom text notnull=f ident=- ger=- padrao=-',
      'atributo geo.classificacoes.trecho text notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.id bigint notnull=t ident=a ger=- padrao=-',
      'atributo geo.rotulos.nome text notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.recomendacao text notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.resposta_id bigint notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.rotulado_em timestamp with time zone notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.rotulador text notnull=t ident=- ger=- padrao=-',
      'atributo geo.rotulos.tom text notnull=f ident=- ger=- padrao=-',
      'class geo.chamadas_classificacao r {postgres=arwdDxtm/postgres,service_role=ar/postgres} dono=postgres rls=t/t opc=-',
      'class geo.chamadas_classificacao_id_seq S {postgres=rwU/postgres} dono=postgres rls=f/f opc=-',
      'class geo.chamadas_classificacao_id_valida i - dono=postgres rls=f/f opc=-',
      'class geo.chamadas_classificacao_pkey i - dono=postgres rls=f/f opc=-',
      'class geo.chamadas_classificacao_unica i - dono=postgres rls=f/f opc=-',
      'class geo.classificacoes r {postgres=arwdDxtm/postgres,service_role=ar/postgres} dono=postgres rls=t/t opc=-',
      'class geo.classificacoes_id_seq S {postgres=rwU/postgres} dono=postgres rls=f/f opc=-',
      'class geo.classificacoes_pkey i - dono=postgres rls=f/f opc=-',
      'class geo.classificacoes_unica i - dono=postgres rls=f/f opc=-',
      'class geo.rotulos r {postgres=arwdDxtm/postgres,service_role=ar/postgres} dono=postgres rls=t/t opc=-',
      'class geo.rotulos_id_seq S {postgres=rwU/postgres} dono=postgres rls=f/f opc=-',
      'class geo.rotulos_pkey i - dono=postgres rls=f/f opc=-',
      'class geo.rotulos_unica i - dono=postgres rls=f/f opc=-',
      'coluna geo.rotulos.recomendacao {service_role=w/postgres}',
      'coluna geo.rotulos.rotulado_em {service_role=w/postgres}',
      'coluna geo.rotulos.tom {service_role=w/postgres}',
      'politica geo.chamadas_classificacao.membros_leem r t {authenticated} ( SELECT saas.e_membro() AS e_membro) -',
      'politica geo.classificacoes.membros_leem r t {authenticated} ( SELECT saas.e_membro() AS e_membro) -',
      'politica geo.rotulos.membros_leem r t {authenticated} ( SELECT saas.e_membro() AS e_membro) -',
      'restricao geo.chamadas_classificacao chamadas_classificacao_classificador c validada=t CHECK ((classificador ~ ''^[a-z0-9][a-z0-9._-]{0,63}$''::text))',
      'restricao geo.chamadas_classificacao chamadas_classificacao_custo c validada=t CHECK (((custo_usd >= (0)::numeric) AND (custo_usd <> ''NaN''::numeric)))',
      'restricao geo.chamadas_classificacao chamadas_classificacao_erro c validada=t CHECK (((btrim(erro) <> ''''::text) AND (char_length(erro) <= 500)))',
      'restricao geo.chamadas_classificacao chamadas_classificacao_id_valida u validada=t UNIQUE (id, valida)',
      'restricao geo.chamadas_classificacao chamadas_classificacao_modelo c validada=t CHECK ((modelo ~ ''^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$''::text))',
      'restricao geo.chamadas_classificacao chamadas_classificacao_pkey p validada=t PRIMARY KEY (id)',
      'restricao geo.chamadas_classificacao chamadas_classificacao_resposta_id_fkey f validada=t FOREIGN KEY (resposta_id) REFERENCES geo.respostas(id) ON DELETE CASCADE',
      'restricao geo.chamadas_classificacao chamadas_classificacao_tokens c validada=t CHECK (((tokens_entrada >= 0) AND (tokens_saida >= 0)))',
      'restricao geo.chamadas_classificacao chamadas_classificacao_unica u validada=t UNIQUE (resposta_id, classificador, versao_regra)',
      'restricao geo.chamadas_classificacao chamadas_classificacao_versao_regra c validada=t CHECK ((versao_regra ~ ''^[0-9a-f]{12}$''::text))',
      'restricao geo.classificacoes classificacoes_chamada f validada=t FOREIGN KEY (chamada_id, chamada_valida) REFERENCES geo.chamadas_classificacao(id, valida) ON DELETE CASCADE',
      'restricao geo.classificacoes classificacoes_chamada_valida c validada=t CHECK (chamada_valida)',
      'restricao geo.classificacoes classificacoes_nome c validada=t CHECK (((nome = btrim(nome)) AND (nome <> ''''::text) AND (char_length(nome) <= 200)))',
      'restricao geo.classificacoes classificacoes_papel c validada=t CHECK ((papel = ANY (ARRAY[''marca''::text, ''concorrente''::text])))',
      'restricao geo.classificacoes classificacoes_pkey p validada=t PRIMARY KEY (id)',
      'restricao geo.classificacoes classificacoes_recomendacao c validada=t CHECK ((recomendacao = ANY (ARRAY[''recomendada''::text, ''mencionada''::text, ''desaconselhada''::text, ''nao_e_a_marca''::text])))',
      'restricao geo.classificacoes classificacoes_tom c validada=t CHECK ((((recomendacao = ''nao_e_a_marca''::text) AND (tom IS NULL)) OR ((recomendacao <> ''nao_e_a_marca''::text) AND (tom IS NOT NULL) AND (tom = ANY (ARRAY[''positivo''::text, ''neutro''::text, ''negativo''::text, ''misto''::text])))))',
      'restricao geo.classificacoes classificacoes_trecho c validada=t CHECK ((((char_length(trecho) >= 12) AND (char_length(trecho) <= 200)) AND (btrim(trecho) = trecho)))',
      'restricao geo.classificacoes classificacoes_unica u validada=t UNIQUE (chamada_id, nome)',
      'restricao geo.rotulos rotulos_nome c validada=t CHECK (((nome = btrim(nome)) AND (nome <> ''''::text) AND (char_length(nome) <= 200)))',
      'restricao geo.rotulos rotulos_pkey p validada=t PRIMARY KEY (id)',
      'restricao geo.rotulos rotulos_recomendacao c validada=t CHECK ((recomendacao = ANY (ARRAY[''recomendada''::text, ''mencionada''::text, ''desaconselhada''::text, ''nao_e_a_marca''::text])))',
      'restricao geo.rotulos rotulos_resposta_id_fkey f validada=t FOREIGN KEY (resposta_id) REFERENCES geo.respostas(id) ON DELETE RESTRICT',
      'restricao geo.rotulos rotulos_rotulador c validada=t CHECK ((rotulador ~ ''^[a-z0-9][a-z0-9_-]{1,39}$''::text))',
      'restricao geo.rotulos rotulos_tom c validada=t CHECK ((((recomendacao = ''nao_e_a_marca''::text) AND (tom IS NULL)) OR ((recomendacao <> ''nao_e_a_marca''::text) AND (tom IS NOT NULL) AND (tom = ANY (ARRAY[''positivo''::text, ''neutro''::text, ''negativo''::text, ''misto''::text])))))',
      'restricao geo.rotulos rotulos_unica u validada=t UNIQUE (resposta_id, nome, rotulador)'];
  begin
    select coalesce(array_agg(l order by l collate "C"), '{}') into sobra
      from (select ensaio_foto.foto() as l except select linha from ensaio_foto.antes) d;
    select coalesce(array_agg(l order by l collate "C"), '{}') into falta
      from (select linha as l from ensaio_foto.antes except select ensaio_foto.foto()) d;
    r := r || jsonb_build_object('k9', case when sobra = esperado and falta = '{}' then 'ok'
      else format('FALHOU: sobra=%s falta=%s', sobra, falta) end);
  end;

  -- dados de teste, como dono
  insert into geo.rodadas (marca, rodada) values ('teste-cls', '2026-12-16') returning id into rod;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (rod, 'claude', 'p1', '2026-12-16 15:00:00+00', 'ok', 'texto de teste', '{}') returning id into r1;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (rod, 'chatgpt', 'p1', '2026-12-16 15:01:00+00', 'ok', 'texto de teste', '{}') returning id into r2;
  insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em)
    values (r1, 'cls-a', v_regra, 'modelo-a', now()) returning id into c1;
  insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho)
    values (c1, 'Marca Teste Um', 'marca', 'recomendada', 'positivo', v_trecho);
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
        and c.relname in ('chamadas_classificacao', 'classificacoes', 'rotulos', 'chamadas_classificacao_id_seq',
                          'classificacoes_id_seq', 'rotulos_id_seq')
        and ((c.relkind in ('r', 'v', 'm', 'p')
              and (has_any_column_privilege(papel.nome, c.oid, 'select') or has_any_column_privilege(papel.nome, c.oid, 'insert')
                   or has_any_column_privilege(papel.nome, c.oid, 'update') or has_any_column_privilege(papel.nome, c.oid, 'references')
                   or has_table_privilege(papel.nome, c.oid, 'delete') or has_table_privilege(papel.nome, c.oid, 'truncate')
                   or has_table_privilege(papel.nome, c.oid, 'trigger')))
          or (c.relkind = 'S'
              and (has_sequence_privilege(papel.nome, c.oid, 'usage') or has_sequence_privilege(papel.nome, c.oid, 'select')
                   or has_sequence_privilege(papel.nome, c.oid, 'update')))))
      and (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
           where ns.nspname = 'geo' and c.relname in ('chamadas_classificacao', 'classificacoes', 'rotulos',
                 'chamadas_classificacao_id_seq', 'classificacoes_id_seq', 'rotulos_id_seq')) = 6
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
      foreach t in array tabelas loop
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
       where ns.nspname = 'geo' and c.relname in ('chamadas_classificacao', 'classificacoes', 'rotulos')
         and c.relrowsecurity and c.relforcerowsecurity) = 3
      and (select count(*) from pg_policies
           where schemaname = 'geo' and tablename in ('chamadas_classificacao', 'classificacoes', 'rotulos')
             and cmd = 'SELECT' and roles = array['authenticated']::name[] and permissive = 'PERMISSIVE'
             and qual like '%saas.e_membro()%') = 3
      and (select count(*) from pg_policies
           where schemaname = 'geo' and tablename in ('chamadas_classificacao', 'classificacoes', 'rotulos')) = 3
    then 'ok' else 'FALHOU' end);

  -- k5: privilégios da service_role, exatos, e gravação de verdade
  falhas := '';
  declare
    priv text; tem text; col text; cols_update text; s text;
  begin
    foreach t in array tabelas loop
      tem := '';
      foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
        if has_table_privilege('service_role', t, priv) then
          tem := tem || case when tem = '' then '' else ',' end || priv;
        end if;
      end loop;
      if tem <> 'select,insert' then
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
    foreach s in array array['geo.chamadas_classificacao_id_seq', 'geo.classificacoes_id_seq', 'geo.rotulos_id_seq'] loop
      if has_sequence_privilege('service_role', s, 'usage') or has_sequence_privilege('service_role', s, 'select')
         or has_sequence_privilege('service_role', s, 'update') then
        falhas := falhas || format(' sequência %s com privilégio;', s);
      end if;
    end loop;
    perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
    begin
      execute 'set local role service_role';
      insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, erro, tokens_entrada,
                                              tokens_saida, custo_usd, classificado_em)
        values (r2, 'cls-a', v_regra, 'modelo-a', 'trecho não está na resposta', 1200, 300, 0.00027, now())
        returning id into c_erro;
      insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, tokens_entrada,
                                              tokens_saida, custo_usd, classificado_em)
        values (r2, 'cls-b', v_regra, 'modelo-b', 1100, 250, 0.00024, now()) returning id into c2;
      insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho)
        values (c2, 'Marca Teste Um', 'marca', 'mencionada', 'neutro', v_trecho);
      insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em)
        values (r2, 'Marca Teste Um', 'rotulador-a', 'mencionada', 'neutro', now());
      update geo.rotulos set tom = 'misto', rotulado_em = now() where resposta_id = r2 and rotulador = 'rotulador-a';
      execute 'reset role';
    exception when others then
      execute 'reset role';
      falhas := falhas || ' gravar: ' || sqlerrm;
    end;
    foreach sql in array array[
      'update geo.chamadas_classificacao set modelo = ''outro'' where resposta_id = ' || r1,
      'update geo.classificacoes set tom = ''negativo'' where chamada_id = ' || c1,
      'update geo.rotulos set resposta_id = ' || r2 || ' where resposta_id = ' || r1,
      'update geo.rotulos set nome = ''Outra'' where resposta_id = ' || r1,
      'update geo.rotulos set rotulador = ''outro'' where resposta_id = ' || r1,
      'delete from geo.chamadas_classificacao where resposta_id = ' || r1,
      'delete from geo.classificacoes where chamada_id = ' || c1,
      'delete from geo.rotulos where resposta_id = ' || r1,
      'truncate geo.chamadas_classificacao cascade',
      'truncate geo.classificacoes',
      'truncate geo.rotulos'] loop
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

  -- k6: os checks e os NOT NULL. {r} é a resposta r1 e {c} a chamada c1; cada linha tem classificador ou nome próprio
  -- para não bater na chave única.
  falhas := '';
  declare
    ch text := 'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, erro, '
               || 'tokens_entrada, tokens_saida, custo_usd, classificado_em) values ({r}, %s, %s, %s, %s, %s, %s, %s, now())';
    cl text := 'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) '
               || 'values ({c}, %s, %s, %s, %s, %s)';
    rot text := 'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) '
                || 'values ({r}, %s, %s, %s, %s, now())';
    v text := quote_literal(v_regra);
    q text := quote_literal(v_trecho);
    ruins text[]; nulos text[]; boas text[]; custo numeric;
  begin
    ruins := array[
      -- chamadas: classificador, versão, modelo, erro, tokens, custo
      format(ch, '''Cls-A''', v, '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, '''''', v, '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, quote_literal('c' || repeat('x', 64)), v, '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, '''k-ver1''', '''A1B2C3D4E5F6''', '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, '''k-ver2''', '''a1b2c3''', '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, '''k-ver3''', '''a1b2c3d4e5f6a''', '''modelo-a''', 'null', 'null', 'null', 'null'),
      format(ch, '''k-mod1''', v, '''modelo a''', 'null', 'null', 'null', 'null'),
      format(ch, '''k-mod2''', v, quote_literal('m' || repeat('x', 100)), 'null', 'null', 'null', 'null'),
      format(ch, '''k-erro1''', v, '''modelo-a''', ''' ''', 'null', 'null', 'null'),
      format(ch, '''k-erro2''', v, '''modelo-a''', quote_literal(repeat('e', 501)), 'null', 'null', 'null'),
      format(ch, '''k-tok1''', v, '''modelo-a''', 'null', '-1', 'null', 'null'),
      format(ch, '''k-tok2''', v, '''modelo-a''', 'null', 'null', '-1', 'null'),
      format(ch, '''k-custo1''', v, '''modelo-a''', 'null', 'null', 'null', '-0.01'),
      format(ch, '''k-custo2''', v, '''modelo-a''', 'null', 'null', 'null', '''NaN'''),
      -- classificações: nome, papel, valores, tom contra recomendação, trecho, chamada válida
      format(cl, ''' K espaco''', '''marca''', '''recomendada''', '''positivo''', q),
      format(cl, '''''', '''marca''', '''recomendada''', '''positivo''', q),
      format(cl, quote_literal(repeat('n', 201)), '''marca''', '''recomendada''', '''positivo''', q),
      format(cl, '''K papel''', '''fonte''', '''recomendada''', '''positivo''', q),
      format(cl, '''K rec''', '''marca''', '''indicada''', '''positivo''', q),
      format(cl, '''K tom''', '''marca''', '''recomendada''', '''otimo''', q),
      format(cl, '''K tom nulo''', '''marca''', '''recomendada''', 'null', q),
      format(cl, '''K nao marca tom''', '''marca''', '''nao_e_a_marca''', '''neutro''', q),
      format(cl, '''K trecho 11''', '''marca''', '''recomendada''', '''positivo''', quote_literal(repeat('t', 11))),
      format(cl, '''K trecho 201''', '''marca''', '''recomendada''', '''positivo''', quote_literal(repeat('t', 201))),
      format(cl, '''K trecho espaco''', '''marca''', '''recomendada''', '''positivo''', quote_literal(' ' || v_trecho)),
      'insert into geo.classificacoes (chamada_id, chamada_valida, nome, papel, recomendacao, tom, trecho) '
        || 'values (' || c_erro || ', false, ''K invalida'', ''marca'', ''recomendada'', ''positivo'', ' || q || ')',
      -- rótulos
      format(rot, ''' K rot nome''', '''rotulador-a''', '''recomendada''', '''positivo'''),
      format(rot, '''''', '''rotulador-a''', '''recomendada''', '''positivo'''),
      format(rot, quote_literal(repeat('n', 201)), '''rotulador-a''', '''recomendada''', '''positivo'''),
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
    -- O nulo em cada coluna obrigatória: in (...), regex e btrim deixam o nulo passar, e o NOT NULL é a única guarda.
    nulos := array[
      'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) values (null, ''k-n1'', ' || v || ', ''modelo-a'', now())',
      'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) values ({r}, null, ' || v || ', ''modelo-a'', now())',
      'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) values ({r}, ''k-n3'', null, ''modelo-a'', now())',
      'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) values ({r}, ''k-n4'', ' || v || ', null, now())',
      'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) values ({r}, ''k-n5'', ' || v || ', ''modelo-a'', null)',
      'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) values (null, ''K n1'', ''marca'', ''recomendada'', ''positivo'', ' || q || ')',
      'insert into geo.classificacoes (chamada_id, chamada_valida, nome, papel, recomendacao, tom, trecho) values ({c}, null, ''K n2'', ''marca'', ''recomendada'', ''positivo'', ' || q || ')',
      'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) values ({c}, null, ''marca'', ''recomendada'', ''positivo'', ' || q || ')',
      'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) values ({c}, ''K n4'', null, ''recomendada'', ''positivo'', ' || q || ')',
      'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) values ({c}, ''K n5'', ''marca'', null, ''positivo'', ' || q || ')',
      'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) values ({c}, ''K n6'', ''marca'', ''recomendada'', ''positivo'', null)',
      'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) values (null, ''K n7'', ''rotulador-a'', ''recomendada'', ''positivo'', now())',
      'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) values ({r}, null, ''rotulador-a'', ''recomendada'', ''positivo'', now())',
      'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) values ({r}, ''K n9'', null, ''recomendada'', ''positivo'', now())',
      'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) values ({r}, ''K n10'', ''rotulador-a'', null, ''positivo'', now())',
      'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) values ({r}, ''K n11'', ''rotulador-a'', ''recomendada'', ''positivo'', null)'
    ];
    boas := array[
      format(ch, '''k-boa1''', v, '''gpt-6-luna-2026-12-01''', 'null', '0', '0', '0'),
      format(ch, '''k-boa2''', v, '''Modelo/A:1''', 'null', '2400', '400', '0.000270'),
      format(ch, '''k-boa3''', v, '''modelo-a''', quote_literal(repeat('e', 500)), 'null', 'null', 'null'),
      format(ch, quote_literal('c' || repeat('x', 63)), v, quote_literal('m' || repeat('x', 99)), 'null', 'null', 'null', 'null'),
      format(cl, '''K boa 1''', '''concorrente''', '''nao_e_a_marca''', 'null', q),
      format(cl, '''K boa 2''', '''marca''', '''desaconselhada''', '''misto''', quote_literal(repeat('t', 12))),
      format(cl, quote_literal(repeat('n', 200)), '''marca''', '''mencionada''', '''neutro''', quote_literal(repeat('t', 200))),
      format(rot, '''K rot boa 1''', '''ab''', '''nao_e_a_marca''', 'null'),
      format(rot, '''K rot boa 2''', quote_literal('r' || repeat('x', 39)), '''desaconselhada''', '''negativo'''),
      format(rot, quote_literal(repeat('n', 200)), '''rotulador-a''', '''mencionada''', '''neutro'''),
      'update geo.rotulos set recomendacao = ''nao_e_a_marca'', tom = null where resposta_id = {r} and nome = ''K rot boa 2'''
    ];
    foreach sql in array ruins loop
      sql := replace(replace(sql, '{r}', r1::text), '{c}', c1::text);
      begin
        execute sql;
        falhas := falhas || ' PASSOU: ' || left(sql, 220) || ';';
      exception when check_violation then null;
      end;
    end loop;
    foreach sql in array nulos loop
      sql := replace(replace(sql, '{r}', r1::text), '{c}', c1::text);
      begin
        execute sql;
        falhas := falhas || ' NULO PASSOU: ' || left(sql, 220) || ';';
      exception when not_null_violation then null;
      end;
    end loop;
    foreach sql in array boas loop
      sql := replace(replace(sql, '{r}', r1::text), '{c}', c1::text);
      begin
        execute sql;
      exception when others then
        falhas := falhas || ' RECUSOU: ' || left(sql, 160) || ' (' || sqlerrm || ');';
      end;
    end loop;
    -- O custo de uma chamada é de frações de centavo: precisa voltar com as 6 casas.
    select custo_usd into custo from geo.chamadas_classificacao where resposta_id = r1 and classificador = 'k-boa2';
    if custo is distinct from 0.00027 then
      falhas := falhas || format(' custo relido como %s;', custo);
    end if;
  end;
  r := r || jsonb_build_object('k6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- k7: unicidade
  falhas := '';
  begin
    insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, erro, classificado_em)
      values (r1, 'cls-a', v_regra, 'modelo-b', 'outra saída', now());
    falhas := falhas || ' mesma chamada entrou duas vezes;';
  exception when unique_violation then null;
  end;
  begin
    insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em)
      values (r1, 'cls-a', 'ffffffffffff', 'modelo-a', now()), (r1, 'cls-c', v_regra, 'modelo-a', now());
  exception when others then
    falhas := falhas || ' outra versão ou classificador recusado: ' || sqlerrm || ';';
  end;
  begin
    insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho)
      values (c1, 'Marca Teste Um', 'concorrente', 'mencionada', 'neutro', v_trecho);
    falhas := falhas || ' mesma classificação entrou duas vezes;';
  exception when unique_violation then null;
  end;
  begin
    insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho)
      values (c1, 'Marca Teste Dois', 'concorrente', 'mencionada', 'neutro', v_trecho),
             (c2, 'Marca Teste Dois', 'concorrente', 'mencionada', 'neutro', v_trecho);
  exception when others then
    falhas := falhas || ' outro nome ou outra chamada recusado: ' || sqlerrm || ';';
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

  -- k8: chaves estrangeiras, cascade e restrict
  falhas := '';
  declare
    acoes text;
  begin
    select string_agg(format('%s>%s:%s', conrelid::regclass, confrelid::regclass, confdeltype), ' '
                      order by conrelid::regclass::text) into acoes
      from pg_constraint
      where contype = 'f' and conrelid in ('geo.chamadas_classificacao'::regclass, 'geo.classificacoes'::regclass,
                                           'geo.rotulos'::regclass);
    if acoes is distinct from 'geo.chamadas_classificacao>geo.respostas:c geo.classificacoes>geo.chamadas_classificacao:c '
                              || 'geo.rotulos>geo.respostas:r' then
      falhas := falhas || format(' chaves estrangeiras: %s;', acoes);
    end if;
  end;
  foreach sql in array array[
    'insert into geo.chamadas_classificacao (resposta_id, classificador, versao_regra, modelo, classificado_em) '
      || 'values (-1, ''cls-a'', ' || quote_literal(v_regra) || ', ''modelo-a'', now())',
    'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) '
      || 'values (-1, ''Marca Teste Um'', ''marca'', ''mencionada'', ''neutro'', ' || quote_literal(v_trecho) || ')',
    'insert into geo.classificacoes (chamada_id, nome, papel, recomendacao, tom, trecho) '
      || 'values (' || c_erro || ', ''Marca Teste Um'', ''marca'', ''mencionada'', ''neutro'', ' || quote_literal(v_trecho) || ')',
    'insert into geo.rotulos (resposta_id, nome, rotulador, recomendacao, tom, rotulado_em) '
      || 'values (-1, ''Marca Teste Um'', ''rotulador-a'', ''mencionada'', ''neutro'', now())',
    'delete from geo.respostas where id = ' || r1,
    'delete from geo.rodadas where id = ' || rod] loop
    begin
      execute sql;
      falhas := falhas || ' passou: ' || left(sql, 160) || ';';
    exception when foreign_key_violation then null;
    end;
  end loop;
  if (select count(*) from geo.rotulos where resposta_id = r1) <> 5 then
    falhas := falhas || ' a tentativa de apagar a resposta mexeu nos rótulos;';
  end if;
  delete from geo.rotulos where resposta_id = r1;
  begin
    delete from geo.respostas where id = r1;
  exception when others then
    falhas := falhas || ' apagar a resposta sem rótulo foi recusado: ' || sqlerrm || ';';
  end;
  if exists (select 1 from geo.chamadas_classificacao where resposta_id = r1)
     or exists (select 1 from geo.classificacoes where chamada_id = c1) then
    falhas := falhas || ' apagar a resposta deixou chamadas ou classificações;';
  end if;
  if (select count(*) from geo.chamadas_classificacao where resposta_id = r2) <> 2
     or (select count(*) from geo.classificacoes where chamada_id = c2) <> 2
     or not exists (select 1 from geo.rotulos where resposta_id = r2) then
    falhas := falhas || ' apagar uma resposta levou as linhas de outra;';
  end if;
  r := r || jsonb_build_object('k8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_geo_5: %', r;
end;
$t$;
