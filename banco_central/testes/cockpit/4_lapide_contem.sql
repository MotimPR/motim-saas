-- Ensaio da banco_central.lapide_contem(chaves) da migração cockpit_4 (MOT-499; PR 1 do chat do Cockpit, MOT-497):
-- para cada chave, na mesma ordem, se ela tem lápide da exclusão por LGPD, só em booleanos, e sem execute para nenhum
-- papel de fora.
-- Roda no mesmo banco do run_local_2.sh (com o 0_lapide_minimo_local.sql: a tem_lapide de lá diz true só para as chaves
-- inventadas email:apagada@exemplo.test e linkedin:teste-apagada-inventado). A normalização e o hash de verdade são
-- conferidos na cadeia inteira (s01/12_lapide_contem_e_filtro_unico.sql). Numa chamada só; o raise do fim desfaz tudo e
-- devolve o resultado de cada caso. Só dados INVENTADOS.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   l1  sem execute para nenhum papel de fora: nem public, nem anon, nem authenticated, nem service_role; o esquema
--       banco_central segue sem usage para anon e authenticated
--   l2  security definer, volatile, search_path vazio, devolve boolean[], um argumento text[]
--   l3  a resposta de cada chave na posição dela (as duas com lápide como true); nula para a chave que não dá para
--       conferir: nula, em branco, sem prefixo, prefixo fora da lista, apollo:/hubspot: em maiúsculas (a lápide os
--       guarda em minúsculas) e mais de 400 caracteres; controle: com 400 caracteres ainda confere
--   l4  lista vazia e lista nula devolvem a lista vazia
--   l5  1000 chaves passam (1000 respostas); 1001 são recusadas (22023)
--   l6  lista de duas dimensões é recusada (22023)
--   l7  o membro logado e o anon não executam (42501)
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000d0001';
  falhas text; n int; b boolean[];
begin
  -- l1: sem execute para papel de fora
  select count(*) into n
  from pg_proc f, aclexplode(f.proacl) a
  where f.oid = 'banco_central.lapide_contem(text[])'::regprocedure and a.privilege_type = 'EXECUTE'
    and a.grantee <> f.proowner;
  r := r || jsonb_build_object('l1', case when n = 0
      and (select f.proacl is not null from pg_proc f where f.oid = 'banco_central.lapide_contem(text[])'::regprocedure)
      and not has_function_privilege('anon', 'banco_central.lapide_contem(text[])', 'execute')
      and not has_function_privilege('authenticated', 'banco_central.lapide_contem(text[])', 'execute')
      and not has_function_privilege('service_role', 'banco_central.lapide_contem(text[])', 'execute')
      and not has_schema_privilege('authenticated', 'banco_central', 'usage')
      and not has_schema_privilege('anon', 'banco_central', 'usage')
    then 'ok' else 'FALHOU: ' || n || ' grants' end);

  -- l2: a forma da função
  r := r || jsonb_build_object('l2', case when (
      select f.prosecdef and f.provolatile = 'v' and f.proconfig = array['search_path=""']
             and f.prorettype = 'boolean[]'::regtype and f.proargtypes::text = ('text[]'::regtype::oid)::text
             and (select rolbypassrls or rolsuper from pg_roles where oid = f.proowner)
      from pg_proc f where f.oid = 'banco_central.lapide_contem(text[])'::regprocedure)
    then 'ok' else 'FALHOU' end);

  -- l3: uma resposta por chave, na ordem
  b := banco_central.lapide_contem(array['email:outra@exemplo.test', ' EMAIL:Apagada@Exemplo.test ', null, '',
                                         'linkedin:teste-apagada-inventado', 'linkedin:teste-outro-inventado',
                                         'email:apagada@exemplo.test', 'apagada@exemplo.test', 'telefone:+55 11 0000-0001',
                                         'HUBSPOT:123', 'Apollo:abc', 'hubspot:123', 'email:',
                                         'email:' || repeat('a', 381) || '@exemplo.test',
                                         'email:' || repeat('a', 382) || '@exemplo.test']);
  r := r || jsonb_build_object('l3', case when b is not distinct from
      array[false, true, null, null, true, false, true, null, null, null, null, false, null, false, null]::boolean[]
    then 'ok' else 'FALHOU: ' || coalesce(b::text, '(nula)') end);

  -- l4: vazia e nula
  r := r || jsonb_build_object('l4', case
      when banco_central.lapide_contem('{}'::text[]) = '{}'::boolean[]
       and banco_central.lapide_contem(null) = '{}'::boolean[]
    then 'ok' else 'FALHOU' end);

  -- l5: o teto
  falhas := '';
  b := banco_central.lapide_contem(array(select 'email:x' || g || '@exemplo.test' from generate_series(1, 1000) g));
  if coalesce(cardinality(b), 0) <> 1000 or true = any(b) then falhas := falhas || ' 1000 chaves;'; end if;
  begin
    perform banco_central.lapide_contem(array(select 'email:x' || g || '@exemplo.test' from generate_series(1, 1001) g));
    falhas := falhas || ' 1001 chaves passaram;';
  exception when invalid_parameter_value then null;
  end;
  r := r || jsonb_build_object('l5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- l6: duas dimensões
  begin
    perform banco_central.lapide_contem(array[array['email:apagada@exemplo.test', 'email:outra@exemplo.test']]);
    r := r || jsonb_build_object('l6', 'FALHOU: passou');
  exception when invalid_parameter_value then
    r := r || jsonb_build_object('l6', 'ok');
  end;

  -- l7: nem o membro logado nem o anon executam
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-lapide@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-l-1',
     '{"email": "teste-lapide@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  falhas := '';
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    perform banco_central.lapide_contem(array['email:apagada@exemplo.test']);
    execute 'reset role';
    falhas := falhas || ' membro executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  begin
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    execute 'set local role anon';
    perform banco_central.lapide_contem(array['email:apagada@exemplo.test']);
    execute 'reset role';
    falhas := falhas || ' anon executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  r := r || jsonb_build_object('l7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO cockpit_4: %', r;
end;
$t$;
