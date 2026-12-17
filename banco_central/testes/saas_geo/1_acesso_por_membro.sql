-- Ensaio da migração saas_geo_1_membros_e_presenca_em_ia (MOT-417): quem lê e quem grava em saas e geo.
-- Vale só até a saas_geo_2: depois da saas_geo_3 (MOT-422), a conta logada não tem select nas tabelas e este ensaio
-- para no caso b1 com "permission denied". O que ele cobria do anon passou para o ensaio 3 (casos g4 e g9).
-- Para repetir num banco com a migração: rodar este arquivo numa chamada só; o raise do fim desfaz tudo (contas de
-- teste, rodada de teste) e devolve o resultado de cada caso. Usa só registros de teste (e-mails *@teste.invalid e a
-- marca "teste-saas-geo"), mais a conta do Google de admin.teste@motim.cc criada e desfeita aqui (ele ainda não entrou
-- no SaaS em 16/12/2026). Fora do Supabase, o run_local.sh desta pasta cria um auth mínimo antes.
--
-- Resultado esperado (cada chave "ok" quando o caso passa; o raise devolve o jsonb inteiro):
--   a1 anon não tem uso dos esquemas, select em tabela nenhuma, nem execução de saas.e_membro
--   a2 anon: select em geo.respostas dá permission denied
--   b1 logado sem conta (sem sub)                       e_membro=false, 0 linhas em geo.respostas e saas.membros
--   b2 Google, admin.teste@motim.cc, verificado       e_membro=true, 1 resposta, 2 fontes, 1 painel, 1 rodada
--   b3 e-mail e senha, admin.teste@motim.cc, confirmado  e_membro=false, 0 linhas
--   b4 Google, outra@motim.cc (não está em membros)     e_membro=false, 0 linhas
--   b5 Google, admin.teste@motim.cc, email_verified=false  e_membro=false
--   b6 Google, e-mail em caixa alta (Admin.Teste@Motim.cc), verificado  e_membro=true
--   b7 membro inativo (Google, inativo@motim.cc)        e_membro=false
--   b8 conta com duas identidades: e-mail e senha admin.teste + Google de outra@motim.cc  e_membro=false
--   b9 conta por senha de admin.teste@motim.cc que recebeu depois a identidade do Google dele  e_membro=false
--   b10 Google, e-mail com letra fora do ASCII que vira o do admin no lower (admİn.teste@motim.cc)  e_membro=false
--   c1 membro logado: insert em geo.rodadas            permission denied
--   c2 membro logado: update em saas.membros           permission denied
--   c3 membro logado: chamar saas.membros_atualizado_em() não existe como rota (sem execute)
--   d1 service_role grava rodada, resposta, fonte e painel, e lê tudo sem conta
--   a3 as únicas funções de saas e geo que authenticated executa são saas.e_membro (toda função nova revoga public)
--   f1 logado que não é membro: a estimativa do planejador para marca existente (300 rodadas) é igual à de marca
--      inexistente (sem oráculo por "Prefer: count=planned")
--   e1 nenhuma política para anon ou public nos dois esquemas; RLS ligada e forçada em todas as tabelas
do $t$
declare
  r jsonb := '{}'::jsonb;
  v_rodada bigint; v_resposta bigint;
  n_resp int; n_fontes int; n_paineis int; n_rodadas int; n_membros int; v_bool boolean;
  u_felipe_google uuid := '00000000-0000-4000-8000-0000000000a1';
  u_felipe_senha  uuid := '00000000-0000-4000-8000-0000000000a2';
  u_outra_google  uuid := '00000000-0000-4000-8000-0000000000a3';
  u_nao_verif     uuid := '00000000-0000-4000-8000-0000000000a4';
  u_caixa_alta    uuid := '00000000-0000-4000-8000-0000000000a5';
  u_inativo       uuid := '00000000-0000-4000-8000-0000000000a6';
  u_duas          uuid := '00000000-0000-4000-8000-0000000000a7';
  u_senha_e_google uuid := '00000000-0000-4000-8000-0000000000a8';
  u_unicode       uuid := '00000000-0000-4000-8000-0000000000a9';
  j1 jsonb; j2 jsonb;
begin
  -- dados de teste, como dono
  insert into geo.rodadas (marca, rodada, execucao) values ('teste-saas-geo', '2026-12-16-t', 1) returning id into v_rodada;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, custo_usd, registro)
    values (v_rodada, 'chatgpt', 'p01', now(), 'recebida', 'texto de teste', 0.01, '{"v": 1}') returning id into v_resposta;
  insert into geo.fontes (resposta_id, posicao, url, dominio) values
    (v_resposta, 1, 'https://exemplo.invalid/a', 'exemplo.invalid'), (v_resposta, 2, 'https://exemplo.invalid/b', 'exemplo.invalid');
  insert into geo.paineis (rodada_id, versao_calculo, leitura) values (v_rodada, 'teste', '{"secoes": []}');
  -- o membro ativo de teste: a saas_geo_1 do repositório não cria membro nenhum (MOT-426)
  insert into saas.membros (email, nome, papel) values ('admin.teste@motim.cc', 'Admin de teste', 'admin');
  insert into saas.membros (email, nome, papel, ativo) values ('inativo@motim.cc', 'Teste inativo', 'membro', false);

  -- contas de teste
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_felipe_google, 'admin.teste@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_felipe_senha,  'teste-senha@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_outra_google,  'outra@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_nao_verif,     'teste-nao-verif@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_caixa_alta,    'teste-caixa@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_inativo,       'inativo@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_duas,          'teste-duas@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_senha_e_google,'teste-senha-google@teste.invalid', now(), 'authenticated', 'authenticated'),
    (u_unicode,       'teste-unicode@teste.invalid', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_felipe_google, 'google', 'teste-g-a1', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_felipe_senha,  'email',  'teste-e-a2', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_outra_google,  'google', 'teste-g-a3', '{"email": "outra@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_nao_verif,     'google', 'teste-g-a4', '{"email": "admin.teste@motim.cc", "email_verified": false}', now(), now()),
    (gen_random_uuid(), u_caixa_alta,    'google', 'teste-g-a5', '{"email": "Admin.Teste@Motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_inativo,       'google', 'teste-g-a6', '{"email": "inativo@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_duas,          'email',  'teste-e-a7', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_duas,          'google', 'teste-g-a7', '{"email": "outra@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_senha_e_google,'email',  'teste-e-a8', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_senha_e_google,'google', 'teste-g-a8', '{"email": "admin.teste@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_unicode,       'google', 'teste-g-a9', jsonb_build_object('email', 'adm' || chr(304) || 'n.teste@motim.cc', 'email_verified', true), now(), now());

  -- a1: privilégios do anon
  r := r || jsonb_build_object('a1', case when
      not has_schema_privilege('anon', 'saas', 'usage') and not has_schema_privilege('anon', 'geo', 'usage')
      and not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                      where n.nspname in ('saas', 'geo') and c.relkind in ('r', 'v', 'm', 'S')
                        and (has_table_privilege('anon', c.oid, 'select') or has_table_privilege('anon', c.oid, 'insert')
                             or has_table_privilege('anon', c.oid, 'update') or has_table_privilege('anon', c.oid, 'delete')))
      and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname in ('saas', 'geo') and has_function_privilege('anon', p.oid, 'execute'))
    then 'ok' else 'FALHOU' end);

  -- a2: anon lendo
  begin
    execute 'set local role anon';
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    perform count(*) from geo.respostas;
    r := r || '{"a2": "FALHOU: leu"}';
  exception when insufficient_privilege then
    r := r || '{"a2": "ok"}';
  end;
  execute 'reset role';

  -- b: contas logadas
  declare
    casos jsonb := jsonb_build_array(
      jsonb_build_array('b1', null, false),
      jsonb_build_array('b2', u_felipe_google, true),
      jsonb_build_array('b3', u_felipe_senha, false),
      jsonb_build_array('b4', u_outra_google, false),
      jsonb_build_array('b5', u_nao_verif, false),
      jsonb_build_array('b6', u_caixa_alta, true),
      jsonb_build_array('b7', u_inativo, false),
      jsonb_build_array('b8', u_duas, false),
      jsonb_build_array('b9', u_senha_e_google, false),
      jsonb_build_array('b10', u_unicode, false));
    caso jsonb; esperado boolean; n_total int;
  begin
    for caso in select * from jsonb_array_elements(casos) loop
      esperado := (caso ->> 2)::boolean;
      perform set_config('request.jwt.claims',
        case when caso ->> 1 is null then '{"role": "authenticated"}'
             else jsonb_build_object('sub', caso ->> 1, 'role', 'authenticated')::text end, true);
      execute 'set local role authenticated';
      v_bool := saas.e_membro();
      select count(*) into n_resp from geo.respostas where rodada_id = v_rodada;
      select count(*) into n_fontes from geo.fontes where resposta_id = v_resposta;
      select count(*) into n_paineis from geo.paineis where rodada_id = v_rodada;
      select count(*) into n_rodadas from geo.rodadas where id = v_rodada;
      select count(*) into n_membros from saas.membros;
      execute 'reset role';
      n_total := n_resp + n_fontes + n_paineis + n_rodadas + n_membros;
      r := r || jsonb_build_object(caso ->> 0, case
        when esperado and v_bool and n_resp = 1 and n_fontes = 2 and n_paineis = 1 and n_rodadas = 1 and n_membros >= 2 then 'ok'
        when not esperado and not v_bool and n_total = 0 then 'ok'
        else format('FALHOU: e_membro=%s resp=%s fontes=%s paineis=%s rodadas=%s membros=%s', v_bool, n_resp, n_fontes, n_paineis, n_rodadas, n_membros) end);
    end loop;
  end;

  -- c: membro logado tentando gravar
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_felipe_google, 'role', 'authenticated')::text, true);
  begin
    execute 'set local role authenticated';
    insert into geo.rodadas (marca, rodada) values ('teste-saas-geo', '2026-12-16-u');
    r := r || '{"c1": "FALHOU: gravou"}';
  exception when insufficient_privilege then r := r || '{"c1": "ok"}';
  end;
  execute 'reset role';
  begin
    execute 'set local role authenticated';
    update saas.membros set papel = 'admin' where email = 'inativo@motim.cc';
    r := r || '{"c2": "FALHOU: alterou"}';
  exception when insufficient_privilege then r := r || '{"c2": "ok"}';
  end;
  execute 'reset role';
  r := r || jsonb_build_object('c3', case when not has_function_privilege('authenticated', 'saas.membros_atualizado_em()', 'execute') then 'ok' else 'FALHOU' end);

  -- d1: service_role grava e lê sem conta
  perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
  begin
    execute 'set local role service_role';
    with ro as (insert into geo.rodadas (marca, rodada) values ('teste-saas-geo', '2026-12-16-s') returning id),
         re as (insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, registro)
                select id, 'claude', 'p01', now(), 'recebida', '{}' from ro returning id)
    insert into geo.fontes (resposta_id, posicao, url) select id, 1, 'https://exemplo.invalid/s' from re;
    insert into geo.paineis (rodada_id, versao_calculo, leitura)
      select id, 'teste', '{}' from geo.rodadas where marca = 'teste-saas-geo' and rodada = '2026-12-16-s';
    select count(*) into n_rodadas from geo.rodadas where marca = 'teste-saas-geo';
    select count(*) into n_membros from saas.membros;
    execute 'reset role';
    r := r || jsonb_build_object('d1', case when n_rodadas = 2 and n_membros >= 2 then 'ok' else format('FALHOU: rodadas=%s membros=%s', n_rodadas, n_membros) end);
  exception when others then
    execute 'reset role';
    r := r || jsonb_build_object('d1', 'FALHOU: ' || sqlerrm);
  end;

  -- a3: funções que authenticated executa
  r := r || jsonb_build_object('a3', case when (
      select coalesce(array_agg(n.nspname || '.' || p.proname order by 1), '{}')
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('saas', 'geo') and has_function_privilege('authenticated', p.oid, 'execute')
    ) = array['saas.e_membro'] then 'ok' else 'FALHOU' end);

  -- f1: estimativa do planejador para quem não é membro
  insert into geo.rodadas (marca, rodada)
    select 'teste-saas-geo-a', '2026-12-16-x' || lpad(g::text, 3, '0') from generate_series(1, 300) g;
  analyze geo.rodadas;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_outra_google, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute 'explain (format json) select * from geo.rodadas where marca = ''teste-saas-geo-a''' into j1;
  execute 'explain (format json) select * from geo.rodadas where marca = ''zz-nao-existe-zz''' into j2;
  execute 'reset role';
  r := r || jsonb_build_object('f1', case
    when (j1 -> 0 -> 'Plan' ->> 'Plan Rows') = (j2 -> 0 -> 'Plan' ->> 'Plan Rows') then 'ok'
    else format('FALHOU: existente=%s inexistente=%s', j1 -> 0 -> 'Plan' ->> 'Plan Rows', j2 -> 0 -> 'Plan' ->> 'Plan Rows') end);

  -- e1: políticas e RLS
  r := r || jsonb_build_object('e1', case when
      not exists (select 1 from pg_policies where schemaname in ('saas', 'geo') and (roles && array['anon', 'public']::name[]))
      and not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                      where n.nspname in ('saas', 'geo') and c.relkind = 'r' and not (c.relrowsecurity and c.relforcerowsecurity))
    then 'ok' else 'FALHOU' end);

  raise exception 'ENSAIO saas_geo_1: %', r;
end;
$t$;
