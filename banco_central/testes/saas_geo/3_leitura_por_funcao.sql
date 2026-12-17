-- Ensaio da migração saas_geo_3_leitura_por_funcao (MOT-422): o app lê o GEO só por geo.listar_rodadas() e
-- geo.ler_painel(), e a conta logada não tem mais select direto em tabela nenhuma de saas e geo.
-- Roda num banco com a saas_geo_1, a saas_geo_2 e a saas_geo_3, numa chamada só; o raise do fim desfaz tudo e devolve o resultado
-- de cada caso. Usa só registros de teste: contas com e-mail *@teste.invalid em auth.users, as marcas "teste-saas-geo" e
-- "teste-ordem-g" e uma identidade do Google com admin.teste@motim.cc só no identity_data (é o que saas.e_membro() lê).
-- O e-mail de auth.users não pode ser o do Felipe: no Supabase existe users_email_partial_key UNIQUE (email) WHERE
-- is_sso_user = false, e a conta de verdade dele já está lá.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   g1 authenticated e anon sem select, insert, update ou delete em tabela nenhuma de saas e geo, nem em coluna
--   g2 membro (Google, admin.teste@motim.cc): listar_rodadas traz as 2 rodadas de teste, a com painel com a data do
--      painel mais novo e a sem painel com nulo; ler_painel traz a leitura do painel mais novo da rodada
--   g3 logado sem conta, e-mail e senha de admin.teste, Google de outra@motim.cc: as duas funções devolvem 0 linhas
--   g4 anon não executa nenhuma das duas funções e não tem usage nos esquemas saas e geo (vinha do ensaio 1, que não
--      roda depois desta migração)
--   g5 as funções de saas e geo que authenticated executa são exatamente saas.e_membro, geo.listar_rodadas e
--      geo.ler_painel
--   g6 as duas funções novas são security definer, com search_path vazio, e o dono tem bypassrls (senão viriam vazias)
--   g7 membro logado: select direto em geo.paineis dá permission denied (a estimativa do PostgREST também, pela mesma
--      falta de grant)
--   g8 ler_painel de rodada ou marca que não existe devolve 0 linhas para o membro
--   g9 executando como cada papel (anon, logado sem conta, senha de admin.teste, Google de outra@motim.cc e o
--      membro), em cada uma das 5 tabelas, "explain select count(*)" (o que o count=planned do PostgREST planeja) dá
--      permission denied; e anon chamando as duas funções também
--   g10 listar_rodadas na ordem do Python: dia mais novo primeiro, no mesmo dia a sem sufixo antes das de conferência
--   e1 continua: nenhuma política para anon ou public; RLS ligada e forçada em todas as tabelas
do $t$
declare
  r jsonb := '{}'::jsonb;
  v_rodada bigint; v_rodada_sem bigint;
  u_felipe_google uuid := '00000000-0000-4000-8000-0000000000b1';
  u_felipe_senha  uuid := '00000000-0000-4000-8000-0000000000b2';
  u_outra_google  uuid := '00000000-0000-4000-8000-0000000000b3';
  n_lista int; n_painel int; v_leitura jsonb; v_data_painel timestamptz; v_data_sem timestamptz;
  esperado_data timestamptz := '2026-12-16 20:00:00+00';
begin
  -- dados de teste, como dono
  insert into geo.rodadas (marca, rodada, execucao) values ('teste-saas-geo', '2026-12-16-g', 1) returning id into v_rodada;
  insert into geo.rodadas (marca, rodada, execucao) values ('teste-saas-geo', '2026-12-15-g', 2) returning id into v_rodada_sem;
  insert into geo.paineis (rodada_id, versao_calculo, leitura, gerado_em) values
    -- o novo entra primeiro (id menor), para a ordem por gerado_em não coincidir com a ordem por id
    (v_rodada, 'teste-novo',  '{"formato": 1, "qual": "novo"}',  esperado_data),
    (v_rodada, 'teste-velho', '{"formato": 1, "qual": "velho"}', '2026-12-16 19:00:00+00');
  insert into geo.rodadas (marca, rodada, execucao) values
    ('teste-ordem-g', '2026-12-15', 10), ('teste-ordem-g', '2026-12-16-10', 11), ('teste-ordem-g', '2026-12-16', 12),
    ('teste-ordem-g', '2026-12-16-2', 13), ('teste-ordem-g', '2026-12-16-teste', 14);
  -- o membro ativo de teste: a saas_geo_1 do repositório não cria membro nenhum (MOT-426)
  insert into saas.membros (email, nome, papel) values ('admin.teste@motim.cc', 'Admin de teste', 'admin');

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_felipe_google, 'teste-google-g@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_felipe_senha,  'teste-senha-g@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_outra_google,  'outra@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_felipe_google, 'google', 'teste-g-g1', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_felipe_senha,  'email',  'teste-e-g2', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_outra_google,  'google', 'teste-g-g3', '{"email": "outra@motim.cc", "email_verified": true}', now(), now());

  -- g1: nenhum privilégio de tabela para authenticated e anon
  r := r || jsonb_build_object('g1', case when not exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      cross join (values ('anon'), ('authenticated')) papel(nome)
      where n.nspname in ('saas', 'geo') and c.relkind in ('r', 'v', 'm', 'S')
        and (has_any_column_privilege(papel.nome, c.oid, 'select') or has_any_column_privilege(papel.nome, c.oid, 'insert')
             or has_any_column_privilege(papel.nome, c.oid, 'update') or has_table_privilege(papel.nome, c.oid, 'delete')))
    then 'ok' else 'FALHOU' end);

  -- g2: membro lê pelas funções
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_felipe_google, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n_lista from geo.listar_rodadas() l where l.marca = 'teste-saas-geo';
  select l.painel_gerado_em into v_data_painel from geo.listar_rodadas() l where l.marca = 'teste-saas-geo' and l.rodada = '2026-12-16-g';
  select l.painel_gerado_em into v_data_sem from geo.listar_rodadas() l where l.marca = 'teste-saas-geo' and l.rodada = '2026-12-15-g';
  select count(*), max(p.leitura::text)::jsonb into n_painel, v_leitura from geo.ler_painel('teste-saas-geo', '2026-12-16-g') p;
  execute 'reset role';
  r := r || jsonb_build_object('g2', case
    when n_lista = 2 and v_data_painel = esperado_data and v_data_sem is null and n_painel = 1 and v_leitura ->> 'qual' = 'novo' then 'ok'
    else format('FALHOU: lista=%s data_painel=%s data_sem=%s painel=%s leitura=%s', n_lista, v_data_painel, v_data_sem, n_painel, v_leitura) end);

  -- g8: rodada ou marca inexistente
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_felipe_google, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n_painel from geo.ler_painel('teste-saas-geo', '2026-12-15-g');
  select n_painel + count(*) into n_painel from geo.ler_painel('zz-nao-existe-zz', '2026-12-16-g');
  execute 'reset role';
  r := r || jsonb_build_object('g8', case when n_painel = 0 then 'ok' else format('FALHOU: %s linhas', n_painel) end);

  -- g3: quem não é membro
  declare
    casos jsonb := jsonb_build_array(
      jsonb_build_array('sem_conta', null),
      jsonb_build_array('senha_felipe', u_felipe_senha),
      jsonb_build_array('google_outra', u_outra_google));
    caso jsonb; falhas text := '';
  begin
    for caso in select * from jsonb_array_elements(casos) loop
      perform set_config('request.jwt.claims',
        case when caso ->> 1 is null then '{"role": "authenticated"}'
             else jsonb_build_object('sub', caso ->> 1, 'role', 'authenticated')::text end, true);
      execute 'set local role authenticated';
      select count(*) into n_lista from geo.listar_rodadas();
      select count(*) into n_painel from geo.ler_painel('teste-saas-geo', '2026-12-16-g');
      execute 'reset role';
      if n_lista <> 0 or n_painel <> 0 then
        falhas := falhas || format(' %s: lista=%s painel=%s', caso ->> 0, n_lista, n_painel);
      end if;
    end loop;
    r := r || jsonb_build_object('g3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);
  end;

  -- g4: anon não executa
  r := r || jsonb_build_object('g4', case when
      not has_function_privilege('anon', 'geo.listar_rodadas()', 'execute')
      and not has_function_privilege('anon', 'geo.ler_painel(text, text)', 'execute')
      and not has_schema_privilege('anon', 'saas', 'usage') and not has_schema_privilege('anon', 'geo', 'usage')
    then 'ok' else 'FALHOU' end);

  -- g5: lista exata de funções que authenticated executa
  declare
    v_funcoes text[];
  begin
    select coalesce(array_agg(n.nspname || '.' || p.proname order by n.nspname || '.' || p.proname collate "C"), '{}')
      into v_funcoes
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('saas', 'geo') and has_function_privilege('authenticated', p.oid, 'execute');
    r := r || jsonb_build_object('g5', case
      when v_funcoes = array['geo.ler_painel', 'geo.listar_rodadas', 'saas.e_membro'] then 'ok'
      else 'FALHOU: ' || array_to_string(v_funcoes, ', ') end);
  end;

  -- g6: security definer, search_path vazio, dono com bypassrls
  r := r || jsonb_build_object('g6', case when (
      select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_roles o on o.oid = p.proowner
      where n.nspname = 'geo' and p.proname in ('listar_rodadas', 'ler_painel')
        and p.prosecdef and p.proconfig = array['search_path=""'] and o.rolbypassrls
    ) = 2 then 'ok' else 'FALHOU' end);

  -- g7: membro não lê a tabela direto
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_felipe_google, 'role', 'authenticated')::text, true);
  begin
    execute 'set local role authenticated';
    perform count(*) from geo.paineis;
    r := r || '{"g7": "FALHOU: leu"}';
  exception when insufficient_privilege then
    r := r || '{"g7": "ok"}';
  end;
  execute 'reset role';

  -- g9: executado como cada papel, em cada tabela: count(*) (o que o count=planned do PostgREST planeja) dá permission
  -- denied, e anon não chama as funções. Pega grant de coluna, que o g1 por has_table_privilege não via (revisão da #63).
  declare
    papeis jsonb := jsonb_build_array(
      jsonb_build_array('anon', 'anon', null), jsonb_build_array('sem_conta', 'authenticated', null),
      jsonb_build_array('senha_felipe', 'authenticated', u_felipe_senha), jsonb_build_array('google_outra', 'authenticated', u_outra_google),
      jsonb_build_array('membro', 'authenticated', u_felipe_google));
    p jsonb; t text; falhas text := '';
  begin
    for p in select * from jsonb_array_elements(papeis) loop
      foreach t in array array['saas.membros', 'geo.rodadas', 'geo.respostas', 'geo.fontes', 'geo.paineis'] loop
        perform set_config('request.jwt.claims', case when p ->> 2 is null then jsonb_build_object('role', p ->> 1)::text
          else jsonb_build_object('sub', p ->> 2, 'role', p ->> 1)::text end, true);
        begin
          execute format('set local role %I', p ->> 1);
          execute format('explain select count(*) from %s', t);
          falhas := falhas || format(' %s/%s', p ->> 0, t);
        exception when insufficient_privilege then null;
        end;
        execute 'reset role';
      end loop;
      foreach t in array array['geo.listar_rodadas()', 'geo.ler_painel(''teste-saas-geo'', ''2026-12-16-g'')'] loop
        continue when p ->> 1 <> 'anon';
        begin
          execute 'set local role anon';
          execute format('select count(*) from %s', t);
          falhas := falhas || format(' anon/%s', t);
        exception when insufficient_privilege then null;
        end;
        execute 'reset role';
      end loop;
    end loop;
    r := r || jsonb_build_object('g9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);
  end;

  -- g10: ordem de listar_rodadas igual à do Python (leitura.ultima_rodada pega a primeira)
  declare
    v_ordem text[];
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u_felipe_google, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select array_agg(l.rodada) into v_ordem from geo.listar_rodadas() l where l.marca = 'teste-ordem-g';
    execute 'reset role';
    r := r || jsonb_build_object('g10', case
      when v_ordem = array['2026-12-16', '2026-12-16-teste', '2026-12-16-2', '2026-12-16-10', '2026-12-15'] then 'ok'
      else 'FALHOU: ' || coalesce(array_to_string(v_ordem, ', '), 'nada') end);
  end;

  -- e1: políticas e RLS
  r := r || jsonb_build_object('e1', case when
      not exists (select 1 from pg_policies where schemaname in ('saas', 'geo') and (roles && array['anon', 'public']::name[]))
      and not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                      where n.nspname in ('saas', 'geo') and c.relkind = 'r' and not (c.relrowsecurity and c.relforcerowsecurity))
    then 'ok' else 'FALHOU' end);

  raise exception 'ENSAIO saas_geo_3: %', r;
end;
$t$;
