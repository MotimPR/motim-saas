-- Ensaio da migração saas_geo_4_acesso_por_dominio (MOT-424): toda conta @motim.cc confirmada entra, por Google ou por
-- e-mail, e nenhuma outra.
-- Roda num banco com a saas_geo_1 a saas_geo_4, numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada
-- caso. Usa só registros de teste: contas teste-*@motim.cc e de domínios inventados, ids 00000000-0000-4000-8000-0000000d....
-- e a marca "teste-saas-geo-4". Nenhum e-mail de pessoa.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   h1 entram: Google com email_verified e hd motim.cc; e-mail confirmado por link (o caso das contas de setembro);
--      e-mail mais Google na mesma conta (a conta por senha depois do primeiro login pelo Google); e-mail em
--      maiúsculas no domínio certo; conta com linha ativa em saas.membros; conta com banimento já vencido
--   h2 e-mail não entra sem confirmação, nem confirmado sem link enviado (o que o Auth faz com "Confirm email"
--      desligado), nem confirmado antes do envio do link
--   h3 Google não entra sem email_verified (falso ou ausente), sem hd, ou com hd de outro domínio
--   h4 domínio parecido não entra, pela porta do e-mail e pela do Google: motim.cc.evil.com, em maiúsculas, evilmotim.cc,
--      sub.motim.cc, motimxcc, motim.cc@evil.com, motim.cc com letra cirílica, ponto no fim, quebra de linha, espaço e
--      motİm.cc (domínio internacional que o lower() de alguns bancos transforma em motim.cc); cada um também só no
--      e-mail da conta e só no e-mail da identidade
--   h5 conta com uma identidade que não passa não entra, mesmo com outra que passa: telefone; outro provedor (GitHub)
--      com o mesmo e-mail; e-mail sem link (a conta
--      por senha criada antes, que recebe o Google do dono); identidade de outro domínio; identidade sem
--      email_verified; e-mail da identidade diferente do da conta; e-mail da conta de outro domínio; conta sem
--      identidade
--   h6 conta anônima, de SSO, apagada ou banida não entra; sem sub e com sub que não existe também não
--   h7 linha com ativo = false em saas.membros tira a conta, pelo e-mail da conta e pelo de uma identidade
--   h8 anon não executa saas.e_membro nem tem usage em saas; authenticated executa exatamente saas.e_membro,
--      geo.listar_rodadas e geo.ler_painel; saas.e_membro é security definer, stable, com search_path vazio, e o dono
--      tem bypassrls
--   h9 de ponta a ponta: a conta por e-mail confirmada lê a rodada de teste por geo.listar_rodadas e geo.ler_painel; a
--      conta sem link lê 0 linhas
--   e1 continua: nenhuma política para anon ou public; RLS ligada e forçada em todas as tabelas
do $t$
declare
  r jsonb := '{}'::jsonb;
  t0 timestamptz := '2026-12-01 10:00:00+00';
  specs jsonb := '[]'::jsonb;
  spec jsonb; ident jsonb; v text; n int := 0;
  uid uuid; ids jsonb := '{}'::jsonb;
  ruins text[] := array['teste@motim.cc.evil.com', 'TESTE@MOTIM.CC.EVIL.COM', 'teste@evilmotim.cc', 'teste@sub.motim.cc',
                        'teste@motimxcc', 'teste@motim.cc@evil.com', 'teste@motim.c' || chr(1089), 'teste@motim.cc.',
                        'teste@motim.cc' || chr(10), 'teste@motim.cc ', 'teste@mot' || chr(304) || 'm.cc'];
  grupo text; falhas jsonb := '{}'::jsonb; obtido boolean;
  v_rodada bigint; n_lista int; n_painel int;
begin
  -- Cada caso: r = rótulo, g = grupo do resultado, esp = o que saas.e_membro() deve dar, email = auth.users.email,
  -- envio/conf = confirmation_sent_at e email_confirmed_at ("t0", "depois" = t0 + 30 s, "antes" = t0 - 1 h, ausente = nulo),
  -- ids = identidades (p = provedor, e = e-mail, ev = email_verified, hd = custom_claims.hd), inativo = e-mails com
  -- ativo = false em saas.membros, ativo = e-mails com ativo = true.
  specs := $j$[
    {"r": "google_ok", "g": "h1", "esp": true, "email": "teste-google@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-google@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "email_ok", "g": "h1", "esp": true, "email": "teste-senha@motim.cc", "envio": "t0", "conf": "depois",
     "ids": [{"p": "email", "e": "teste-senha@motim.cc", "ev": true}]},
    {"r": "email_e_google", "g": "h1", "esp": true, "email": "teste-ambos@motim.cc", "envio": "t0", "conf": "depois",
     "ids": [{"p": "email", "e": "teste-ambos@motim.cc", "ev": true}, {"p": "google", "e": "teste-ambos@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "maiusculas_ok", "g": "h1", "esp": true, "email": "Teste.Maiusc@MOTIM.CC", "envio": "t0", "conf": "depois",
     "ids": [{"p": "email", "e": "Teste.Maiusc@MOTIM.CC", "ev": true}]},
    {"r": "membro_ativo_ok", "g": "h1", "esp": true, "email": "teste-ativo@motim.cc", "conf": "t0", "ativo": ["teste-ativo@motim.cc"],
     "ids": [{"p": "google", "e": "teste-ativo@motim.cc", "ev": "true", "hd": "motim.cc"}]},
    {"r": "banimento_vencido_ok", "g": "h1", "esp": true, "email": "teste-banvelho@motim.cc", "conf": "t0", "banida": "passado",
     "ids": [{"p": "google", "e": "teste-banvelho@motim.cc", "ev": true, "hd": "motim.cc"}]},

    {"r": "email_nao_confirmado", "g": "h2", "esp": false, "email": "teste-nconf@motim.cc", "envio": "t0",
     "ids": [{"p": "email", "e": "teste-nconf@motim.cc", "ev": false}]},
    {"r": "email_sem_link", "g": "h2", "esp": false, "email": "teste-semlink@motim.cc", "conf": "t0",
     "ids": [{"p": "email", "e": "teste-semlink@motim.cc", "ev": true}]},
    {"r": "email_confirmado_antes_do_link", "g": "h2", "esp": false, "email": "teste-antes@motim.cc", "envio": "t0", "conf": "antes",
     "ids": [{"p": "email", "e": "teste-antes@motim.cc", "ev": true}]},

    {"r": "google_ev_falso", "g": "h3", "esp": false, "email": "teste-evf@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-evf@motim.cc", "ev": false, "hd": "motim.cc"}]},
    {"r": "google_sem_ev", "g": "h3", "esp": false, "email": "teste-sev@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-sev@motim.cc", "hd": "motim.cc"}]},
    {"r": "google_sem_hd", "g": "h3", "esp": false, "email": "teste-shd@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-shd@motim.cc", "ev": true}]},
    {"r": "google_hd_outro", "g": "h3", "esp": false, "email": "teste-hdo@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-hdo@motim.cc", "ev": true, "hd": "evilmotim.cc"}]},
    {"r": "google_hd_mais_longo", "g": "h3", "esp": false, "email": "teste-hdl@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-hdl@motim.cc", "ev": true, "hd": "motim.cc.evil.com"}]},

    {"r": "com_telefone", "g": "h5", "esp": false, "email": "teste-tel@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-tel@motim.cc", "ev": true, "hd": "motim.cc"}, {"p": "phone"}]},
    {"r": "senha_sem_link_mais_google_do_dono", "g": "h5", "esp": false, "email": "teste-tomada@motim.cc", "conf": "t0",
     "ids": [{"p": "email", "e": "teste-tomada@motim.cc", "ev": true}, {"p": "google", "e": "teste-tomada@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "email_mais_outro_provedor", "g": "h5", "esp": false, "email": "teste-gh@motim.cc", "envio": "t0", "conf": "depois",
     "ids": [{"p": "email", "e": "teste-gh@motim.cc", "ev": true}, {"p": "github", "e": "teste-gh@motim.cc", "ev": true}]},
    {"r": "google_mais_google_de_fora", "g": "h5", "esp": false, "email": "teste-fora@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-fora@motim.cc", "ev": true, "hd": "motim.cc"}, {"p": "google", "e": "teste-fora@evil.com", "ev": true}]},
    {"r": "google_mais_google_sem_ev", "g": "h5", "esp": false, "email": "teste-mev@motim.cc", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-mev@motim.cc", "ev": true, "hd": "motim.cc"}, {"p": "google", "e": "teste-mev2@motim.cc", "hd": "motim.cc"}]},
    {"r": "email_da_identidade_outro", "g": "h5", "esp": false, "email": "teste-conta@motim.cc", "envio": "t0", "conf": "depois",
     "ids": [{"p": "email", "e": "teste-identidade@motim.cc", "ev": true}]},
    {"r": "conta_de_outro_dominio", "g": "h5", "esp": false, "email": "teste-conta@evil.com", "conf": "t0",
     "ids": [{"p": "google", "e": "teste-contaout@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "sem_identidade", "g": "h5", "esp": false, "email": "teste-semid@motim.cc", "envio": "t0", "conf": "depois", "ids": []},

    {"r": "anonima", "g": "h6", "esp": false, "email": "teste-anon@motim.cc", "conf": "t0", "anon": true,
     "ids": [{"p": "google", "e": "teste-anon@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "sso", "g": "h6", "esp": false, "email": "teste-sso@motim.cc", "conf": "t0", "sso": true,
     "ids": [{"p": "google", "e": "teste-sso@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "apagada", "g": "h6", "esp": false, "email": "teste-apagada@motim.cc", "conf": "t0", "apagada": true,
     "ids": [{"p": "google", "e": "teste-apagada@motim.cc", "ev": true, "hd": "motim.cc"}]},
    {"r": "banida", "g": "h6", "esp": false, "email": "teste-banida@motim.cc", "conf": "t0", "banida": "futuro",
     "ids": [{"p": "google", "e": "teste-banida@motim.cc", "ev": true, "hd": "motim.cc"}]},

    {"r": "inativo_pela_conta", "g": "h7", "esp": false, "email": "teste-saiu@motim.cc", "envio": "t0", "conf": "depois",
     "inativo": ["teste-saiu@motim.cc"], "ids": [{"p": "email", "e": "teste-saiu@motim.cc", "ev": true}]},
    {"r": "inativo_pela_identidade", "g": "h7", "esp": false, "email": "teste-saiu2@motim.cc", "conf": "t0",
     "inativo": ["teste-saiu2-google@motim.cc"], "ids": [{"p": "google", "e": "teste-saiu2-google@motim.cc", "ev": true, "hd": "motim.cc"}]}
  ]$j$::jsonb;

  -- h4: cada domínio ruim pelas duas portas
  foreach v in array ruins loop
    specs := specs || jsonb_build_array(
      jsonb_build_object('r', 'email:' || v, 'g', 'h4', 'esp', false, 'email', v, 'envio', 't0', 'conf', 'depois',
        'ids', jsonb_build_array(jsonb_build_object('p', 'email', 'e', v, 'ev', true))),
      jsonb_build_object('r', 'google:' || v, 'g', 'h4', 'esp', false, 'email', v, 'conf', 't0',
        'ids', jsonb_build_array(jsonb_build_object('p', 'google', 'e', v, 'ev', true, 'hd', 'motim.cc'))),
      -- só a conta ruim, com a identidade do Google certa, e só a identidade ruim, com a conta certa: cada uma das duas
      -- conferências de domínio tem de barrar sozinha
      jsonb_build_object('r', 'conta:' || v, 'g', 'h4', 'esp', false, 'email', v, 'conf', 't0',
        'ids', jsonb_build_array(jsonb_build_object('p', 'google', 'e', 'teste-boa@motim.cc', 'ev', true, 'hd', 'motim.cc'))),
      jsonb_build_object('r', 'identidade:' || v, 'g', 'h4', 'esp', false, 'email', 'teste-boa@motim.cc', 'conf', 't0',
        'ids', jsonb_build_array(jsonb_build_object('p', 'google', 'e', v, 'ev', true, 'hd', 'motim.cc'))));
  end loop;

  -- contas, identidades e membros de teste, como dono
  for spec in select * from jsonb_array_elements(specs) loop
    n := n + 1;
    uid := ('00000000-0000-4000-8000-0000000d' || lpad(n::text, 4, '0'))::uuid;
    ids := ids || jsonb_build_object(spec ->> 'r', uid);
    insert into auth.users (id, email, confirmation_sent_at, email_confirmed_at, aud, role,
                            is_anonymous, is_sso_user, deleted_at, banned_until)
    values (uid, spec ->> 'email',
      case when spec ->> 'envio' is not null then t0 end,
      case spec ->> 'conf' when 't0' then t0 when 'depois' then t0 + interval '30 seconds'
                           when 'antes' then t0 - interval '1 hour' end,
      'authenticated', 'authenticated',
      coalesce((spec ->> 'anon')::boolean, false), coalesce((spec ->> 'sso')::boolean, false),
      case when (spec ->> 'apagada')::boolean then now() end,
      case spec ->> 'banida' when 'futuro' then now() + interval '1 day' when 'passado' then now() - interval '1 day' end);
    for ident in select * from jsonb_array_elements(spec -> 'ids') loop
      insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at)
      values (gen_random_uuid(), uid, ident ->> 'p', 'teste-h-' || gen_random_uuid(),
        jsonb_strip_nulls(jsonb_build_object(
          'email', ident ->> 'e',
          'email_verified', ident -> 'ev',
          'custom_claims', case when ident ? 'hd' then jsonb_build_object('hd', ident ->> 'hd') end,
          'phone', case when ident ->> 'p' = 'phone' then '5511900000000' end)),
        now(), now());
    end loop;
    insert into saas.membros (email, nome, ativo)
      select e, 'Teste', false from jsonb_array_elements_text(coalesce(spec -> 'inativo', '[]')) e;
    insert into saas.membros (email, nome, ativo)
      select e, 'Teste', true from jsonb_array_elements_text(coalesce(spec -> 'ativo', '[]')) e;
  end loop;

  -- h1 a h7: saas.e_membro() como a conta logada
  for spec in select * from jsonb_array_elements(specs) loop
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', ids ->> (spec ->> 'r'), 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select saas.e_membro() into obtido;
    execute 'reset role';
    grupo := spec ->> 'g';
    if obtido is distinct from (spec ->> 'esp')::boolean then
      falhas := jsonb_set(falhas, array[grupo],
        coalesce(falhas -> grupo, '[]'::jsonb) || to_jsonb(format('%s deu %s', spec ->> 'r', obtido)));
    end if;
  end loop;

  -- h6, parte 2: sem sub e com sub que não existe
  foreach v in array array['{"role": "authenticated"}',
                           '{"role": "authenticated", "sub": "00000000-0000-4000-8000-0000000dffff"}'] loop
    perform set_config('request.jwt.claims', v, true);
    execute 'set local role authenticated';
    select saas.e_membro() into obtido;
    execute 'reset role';
    if obtido is distinct from false then
      falhas := jsonb_set(falhas, '{h6}', coalesce(falhas -> 'h6', '[]'::jsonb) || to_jsonb(format('%s deu %s', v, obtido)));
    end if;
  end loop;

  foreach grupo in array array['h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'h7'] loop
    r := r || jsonb_build_object(grupo, case when falhas ? grupo then 'FALHOU: ' || (falhas -> grupo)::text else 'ok' end);
  end loop;

  -- h8: privilégios e forma da função
  declare
    v_funcoes text[]; v_anon text := 'ok';
  begin
    select coalesce(array_agg(nn.nspname || '.' || p.proname order by nn.nspname || '.' || p.proname collate "C"), '{}')
      into v_funcoes
      from pg_proc p join pg_namespace nn on nn.oid = p.pronamespace
      where nn.nspname in ('saas', 'geo') and has_function_privilege('authenticated', p.oid, 'execute');
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    begin
      execute 'set local role anon';
      perform saas.e_membro();
      v_anon := 'anon executou';
    exception when insufficient_privilege then null;
    end;
    execute 'reset role';
    r := r || jsonb_build_object('h8', case
      when v_funcoes = array['geo.ler_painel', 'geo.listar_rodadas', 'saas.e_membro']
       and v_anon = 'ok'
       and not has_function_privilege('anon', 'saas.e_membro()', 'execute')
       and not has_schema_privilege('anon', 'saas', 'usage')
       and (select p.prosecdef and p.provolatile = 's' and p.proconfig = array['search_path=""'] and o.rolbypassrls
            from pg_proc p join pg_roles o on o.oid = p.proowner where p.oid = 'saas.e_membro()'::regprocedure)
      then 'ok'
      else format('FALHOU: funcoes=%s anon=%s', array_to_string(v_funcoes, ', '), v_anon) end);
  end;

  -- h9: de ponta a ponta pelas funções de leitura
  insert into geo.rodadas (marca, rodada, execucao) values ('teste-saas-geo-4', '2026-12-17-h', 1) returning id into v_rodada;
  insert into geo.paineis (rodada_id, versao_calculo, leitura) values (v_rodada, 'teste-h', '{"formato": 1}');
  declare
    falhas9 text := '';
    p jsonb;
  begin
    for p in select * from jsonb_array_elements('[["email_ok", 1], ["email_sem_link", 0], ["google_ok", 1], ["google_sem_hd", 0]]'::jsonb) loop
      perform set_config('request.jwt.claims', jsonb_build_object('sub', ids ->> (p ->> 0), 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select count(*) into n_lista from geo.listar_rodadas() l where l.marca = 'teste-saas-geo-4';
      select count(*) into n_painel from geo.ler_painel('teste-saas-geo-4', '2026-12-17-h');
      execute 'reset role';
      if n_lista <> (p ->> 1)::int or n_painel <> (p ->> 1)::int then
        falhas9 := falhas9 || format(' %s: lista=%s painel=%s', p ->> 0, n_lista, n_painel);
      end if;
    end loop;
    r := r || jsonb_build_object('h9', case when falhas9 = '' then 'ok' else 'FALHOU:' || falhas9 end);
  end;

  -- e1: políticas e RLS
  r := r || jsonb_build_object('e1', case when
      not exists (select 1 from pg_policies where schemaname in ('saas', 'geo') and (roles && array['anon', 'public']::name[]))
      and not exists (select 1 from pg_class c join pg_namespace nn on nn.oid = c.relnamespace
                      where nn.nspname in ('saas', 'geo') and c.relkind = 'r' and not (c.relrowsecurity and c.relforcerowsecurity))
    then 'ok' else 'FALHOU' end);

  raise exception 'ENSAIO saas_geo_4: %', r;
end;
$t$;
