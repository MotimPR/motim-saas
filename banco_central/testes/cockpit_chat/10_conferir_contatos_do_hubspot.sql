-- Ensaio da migração cockpit_10 (MOT-563) sobre a cadeia inteira de migrações. Só dados INVENTADOS. Quem chama é o
-- ensaio_10.py. Tudo numa transação que é desfeita no fim; as duas últimas linhas devolvem o resultado de cada caso e as
-- medidas.
--
--   g1  a função: definer, volatile, search_path igual ao das funções mais novas, execute só para authenticated; a lapide_contem e a
--       pessoas_bloqueadas continuam sem execute para papel de fora
--   g2  anon e service_role não executam (42501); conta logada que não é membro, ou que deixou de ser com a pergunta
--       aberta, recebe zero linhas
--   p1  só com a pergunta aberta, de quem chama e não mascarada: a de outra pessoa do time, a fechada, a mascarada, a que
--       não existe e a nula dão zero linhas; a aberta há mais de 3 minutos também (a de 2 minutos ainda serve)
--   f1  formato: o que não é lista, mais de 300, item que não é objeto, campo a mais, id que não é só dígito, listas que
--       não são listas, mais de 10 itens, item que não é texto, texto longo e id repetido dão 22023; 300 passam
--   c1  casa com a pessoa do banco pelo id do HubSpot (gravado na pessoa ou na chave hubspot:), pelo e-mail (de contatos
--       e da chave, com maiúscula, espaço, mailto e nome antes) e pelo perfil (a chave, a chave linkedin_md5: do perfil
--       com símbolo e o perfil gravado, com acento, com % e em maiúsculas); a pessoa vem do banco, na ordem
--   c2  quem não é do banco e quem casa com duas pessoas saem como sem_par, sem pessoa; as contagens do casamento batem
--   c3  a saída só tem os campos combinados; nada do que foi mandado volta; nome, cargo e empresa cortados em 200
--   b1  opt-out            b2  exclusão marcada       b3  "não quero" numa inscrição da pessoa
--   b4  bloqueio no histórico, pela pessoa: cada um com o "antes" (pode) e o "depois" (bloqueada)
--   b5  casa com duas pessoas e uma está bloqueada: bloqueada
--   b6  lápide: pelo e-mail, pelo perfil, pelo id do HubSpot, na versão 0 e na chave linkedin_md5; ao lado, quem não tem
--   b7  histórico com bloqueio, sem pessoa no banco: pelo e-mail, pelo id e pelo perfil; sem bloqueio, passa
--   b8  inscrição com "não quero" pela chave de contato, sem pessoa; resposta excluída ou outra resposta não bloqueia
--   b9  endereço de LinkedIn que não é um perfil: bloqueada; em branco não conta
--   n1  o contato bloqueado não muda nada do resto: os outros contatos e as contagens saem iguais com ele e sem ele
--   l1  a resposta da lápide é a da banco_central.tem_lapide e a da lapide_contem, contato a contato
--   l2  sem lápide nenhuma o segredo nem é lido; com lápide e sem o segredo a chamada dá erro, não "sem lápide"
--   l3  400 lápides e 300 contatos: o segredo é lido uma vez por contato (a tem_lapide lê uma vez por lápide)
begin;
create temp table res (k text primary key, v text);
create temp table notas (k text primary key, v text);
create temp table chaves (pergunta bigint, chave uuid);
create function pg_temp.ok(p text, c boolean, d text default '') returns void language sql as $$
  insert into res values (p, case when coalesce(c, false) then 'ok' else 'FALHOU: ' || left(coalesce(d, 'nulo'), 500) end)
  on conflict (k) do update set v = case when res.v = 'ok' then excluded.v else res.v end $$;
create function pg_temp.sou(p uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', case when p is null then '' else jsonb_build_object('sub', p)::text end, true);
  if p is not null then perform set_config('role', 'authenticated', true); end if;
end $$;
create function pg_temp.dono() returns void language plpgsql as $$ begin perform set_config('role', 'none', true); end $$;
create function pg_temp.erro(p uuid, papel text, q text) returns text language plpgsql as $$
begin
  perform pg_temp.sou(p);
  perform set_config('role', papel, true);
  execute q;
  perform pg_temp.dono();
  return null;
exception when others then
  perform pg_temp.dono();
  return sqlstate;
end $$;
create function pg_temp.perg(p uuid, c bigint, t text) returns bigint language plpgsql as $$
declare j jsonb;
begin perform pg_temp.sou(p); j := saas.chat_abrir_pergunta(c, t); perform pg_temp.dono();
  insert into chaves values ((j ->> 'pergunta')::bigint, (j ->> 'chave')::uuid); return (j ->> 'pergunta')::bigint; end $$;
create function pg_temp.resp(p bigint, t text, pes bigint[] default '{}') returns bigint language plpgsql as $$
declare r bigint; v uuid := (select chave from chaves where pergunta = p);
begin
  perform set_config('role', 'chat_registro', true);
  r := saas_chat.chat_gravar_resposta(p, v, t, pes, '[]', 1, 1, 1, 1, 0.001, 'claude-sonnet-5-6', 'end_turn');
  perform pg_temp.dono(); return r;
end $$;
-- a conferência, como a conta p, na pergunta q: o JSON, ou nulo se vieram zero linhas. A chamada que dá erro não
-- derruba o ensaio: fica registrada em 'erro' (caso que não existe, então o ensaio original falha) e devolve nulo, e
-- o caso que esperava a resposta falha pela comparação. Sem isso, o mutante que faz a função dar erro abortava tudo
-- na primeira chamada e nunca chegava ao caso que tem de pegá-lo
create function pg_temp.conf(p uuid, q bigint, c jsonb) returns jsonb language plpgsql as $$
declare j jsonb; n int;
begin
  begin
    perform pg_temp.sou(p);
    select count(*), min(x.conferencia::text)::jsonb into n, j from cockpit.conferir_contatos_do_hubspot(q, c) x;
  exception when others then
    perform pg_temp.dono();
    perform pg_temp.ok('erro', false, sqlstate || ' ' || sqlerrm);
    return null;
  end;
  perform pg_temp.dono();
  if n > 1 then raise exception 'a conferência devolveu % linhas', n; end if;
  return j;
end $$;
create function pg_temp.ct(id text, emails text[] default '{}', linkedin text[] default '{}') returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'emails', to_jsonb(emails), 'linkedin', to_jsonb(linkedin)) $$;

\set ana '\'00000000-0000-4000-8000-0000000000a1\'::uuid'
\set bia '\'00000000-0000-4000-8000-0000000000b1\'::uuid'
\set fora '\'00000000-0000-4000-8000-0000000000f1\'::uuid'
insert into auth.users (id, email, email_confirmed_at) values
  (:ana, 'ana.inventada@motim.cc', now()), (:bia, 'bia.inventada@motim.cc', now()), (:fora, 'fora@exemplo.test', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id in (:ana, :bia, :fora);
update saas.chat_config set limite_diario_usd = 100, reserva_por_pergunta_usd = 0.01;

-- A pergunta aberta da ana, usada em quase todos os casos
create temp table aberta (q bigint);
insert into aberta select pg_temp.perg(:ana, null, 'pergunta inventada');
create function pg_temp.um(c jsonb) returns jsonb language sql as $$
  select pg_temp.conf('00000000-0000-4000-8000-0000000000a1', (select q from aberta), jsonb_build_array(c)) #> '{contatos,0}' $$;
create function pg_temp.sit(c jsonb) returns text language sql as $$ select pg_temp.um(c) ->> 'situacao' $$;

-- A base. Todo nome, cargo e empresa leva SENTINELA; todo e-mail é de exemplo.test.
insert into banco_central.empresas (chave, nome) values ('nome:sentinela empresa', '  SENTINELA empresa  ');
select setval(pg_get_serial_sequence('banco_central.pessoas', 'id'), 5000) \g /dev/null
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, hubspot_id) values
  ('linkedin:sentinela-a', ' SENTINELA A ', ' SENTINELA cargo A ', (select id from banco_central.empresas where chave = 'nome:sentinela empresa'), null, ' 9001 '),
  ('linkedin:sentinela-b', 'SENTINELA B', null, null, null, null),
  ('email:c.par@exemplo.test', 'SENTINELA C', null, null, null, null),
  ('linkedin:jos%c3%a9-sentinela', 'SENTINELA D', null, null, null, null),
  ('salesnav:inventado-e', 'SENTINELA E', null, null, 'https://www.linkedin.com/in/Sentinela-E/', null),
  ('linkedin:sentinela-f', 'SENTINELA F', null, null, null, null),   -- vai ter opt-out
  ('linkedin:sentinela-g', 'SENTINELA G', null, null, null, null),   -- vai ter exclusão marcada
  ('linkedin:sentinela-h', 'SENTINELA H', null, null, null, null),   -- vai dizer "não quero"
  ('linkedin:sentinela-i', 'SENTINELA I', null, null, null, null),   -- vai ter bloqueio no histórico
  ('linkedin:sentinela-j', 'SENTINELA J', null, null, null, null),
  ('linkedin:sentinela-k', 'SENTINELA K', null, null, null, null),
  ('linkedin:sentinela-l', 'SENTINELA L', null, null, null, null),   -- já com opt-out
  ('linkedin:sentinela-m', 'SENTINELA M ' || repeat('n', 300), 'SENTINELA cargo ' || repeat('c', 300), null, null, null),
  ('hubspot:9300', 'SENTINELA N', null, null, null, null),                                                 -- a chave é o id do HubSpot
  ('linkedin_md5:' || md5('linkedin:sentinela-%e2%9c%8a-no-banco'), 'SENTINELA O', null, null, null, null),   -- perfil com símbolo
  ('salesnav:inventado-p', 'SENTINELA P', null, null, 'HTTPS://WWW.LINKEDIN.COM/IN/Sentinela-P', null);  -- perfil gravado em maiúsculas
create function pg_temp.pes(k text) returns bigint language sql as $$ select id from banco_central.pessoas where nome like 'SENTINELA ' || k || '%' or nome like ' SENTINELA ' || k || ' ' $$;
update banco_central.pessoas set opt_out = true where id = pg_temp.pes('L');
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status) values
  (pg_temp.pes('B'), 'email', '  Bia.Par@Exemplo.test ', 'inventada', 'verified'),
  (pg_temp.pes('B'), 'telefone', 'tel.par@exemplo.test', 'inventada', 'verified'),   -- telefone não casa e-mail
  (pg_temp.pes('J'), 'email', 'j.par@exemplo.test', 'inventada', 'verified'),
  (pg_temp.pes('L'), 'email', 'l.par@exemplo.test', 'inventada', 'verified');
insert into banco_central.estrategias (codigo, nome, situacao) values ('E-UM', 'SENTINELA', 'em_andamento');
insert into banco_central.cadencias (estrategia_id, codigo, nome, quem_envia, situacao)
  select id, 'C-E-UM', 'SENTINELA', 'SENTINELA', 'em_andamento' from banco_central.estrategias where codigo = 'E-UM';
create function pg_temp.insc(p bigint, chave text) returns bigint language sql as $$
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, andamento)
  select c.id, p, chave, 'Em trabalho' from banco_central.cadencias c where c.codigo = 'C-E-UM' returning id $$;

-- l2, primeira parte: sem lápide nenhuma, o segredo nem é lido (sem o segredo no Vault a chamada funciona)
do $$
declare s text; j jsonb;
begin
  perform pg_temp.ok('l2', not exists (select 1 from banco_central.lapides), 'a cadeia tinha de começar sem lápide');
  select decrypted_secret into s from vault.decrypted_secrets where name = 'motim_lapide_segredo';
  delete from vault.decrypted_secrets where name = 'motim_lapide_segredo';
  j := pg_temp.um(pg_temp.ct('1', array['ninguem@exemplo.test'], array['https://www.linkedin.com/in/sentinela-ninguem']));
  perform pg_temp.ok('l2', j = '{"id": "1", "situacao": "sem_par"}', 'sem lápide e sem segredo: ' || coalesce(j::text, 'nulo'));
  insert into vault.decrypted_secrets values ('motim_lapide_segredo', s);
end $$;

-- g: acesso
select pg_temp.ok('g1', count(*) = 1 and bool_and(p.prosecdef and p.provolatile = 'v' and p.proconfig = array['search_path=pg_catalog, pg_temp']
    and (select array_agg(distinct a.grantee::regrole::text order by a.grantee::regrole::text) from aclexplode(p.proacl) a) = array['authenticated', 'postgres']),
    string_agg(p.proname || ' ' || p.proacl::text, '; '))
from pg_proc p where p.pronamespace = 'cockpit'::regnamespace and p.proname = 'conferir_contatos_do_hubspot';
select pg_temp.ok('g1', not has_function_privilege(r, f, 'execute'), r || ' executa ' || f)
from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['banco_central.lapide_contem(text[])', 'cockpit.pessoas_bloqueadas()']) f;
select pg_temp.ok('g2', pg_temp.erro(null, papel, format('select * from cockpit.conferir_contatos_do_hubspot(%s, ''[]'')', (select q from aberta))) = '42501', papel || ' executou')
from unnest(array['anon', 'service_role']) papel;

do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; bia uuid := '00000000-0000-4000-8000-0000000000b1';
  fora uuid := '00000000-0000-4000-8000-0000000000f1'; q bigint := (select q from aberta); f bigint; m bigint; v bigint;
  um jsonb := jsonb_build_array(pg_temp.ct('9001'));
begin
  perform pg_temp.ok('g2', pg_temp.conf(ana, q, um) #>> '{contatos,0,situacao}' = 'pode', 'a ana, membro e com a pergunta aberta, não leu');
  perform pg_temp.ok('g2', pg_temp.conf(fora, q, um) is null, 'não membro leu');
  update auth.users set banned_until = now() + interval '1 day' where id = ana;
  perform pg_temp.ok('g2', pg_temp.conf(ana, q, um) is null, 'quem deixou de ser membro, com a pergunta aberta, leu');
  update auth.users set banned_until = null where id = ana;

  perform pg_temp.ok('p1', pg_temp.conf(bia, q, um) is null, 'outra pessoa do time usou a pergunta da ana');
  perform pg_temp.ok('p1', pg_temp.conf(ana, null, um) is null and pg_temp.conf(ana, 0, um) is null and pg_temp.conf(ana, q + 100000, um) is null, 'pergunta nula ou que não existe');
  f := pg_temp.perg(ana, null, 'vai fechar');
  perform pg_temp.ok('p1', pg_temp.conf(ana, f, um) is not null, 'a pergunta recém-aberta não serviu');
  perform pg_temp.resp(f, 'resposta inventada');
  perform pg_temp.ok('p1', pg_temp.conf(ana, f, um) is null, 'pergunta já fechada');
  m := pg_temp.perg(ana, null, 'vai ser mascarada');
  update saas.chat_mensagens set mascarada_em = now() where id = m;
  perform pg_temp.ok('p1', pg_temp.conf(ana, m, um) is null, 'pergunta mascarada');
  update saas.chat_mensagens set mascarada_em = null where id = m;
  perform pg_temp.ok('p1', pg_temp.conf(ana, m, um) is not null, 'a pergunta desmascarada não serviu');
  -- a pergunta que ninguém fechou não serve para sempre: passou de 3 minutos, zero linhas
  v := pg_temp.perg(ana, null, 'vai ficar velha');
  update saas.chat_uso set aberta_em = now() - interval '2 minutes' where pergunta_id = v;
  perform pg_temp.ok('p1', pg_temp.conf(ana, v, um) is not null, 'a pergunta aberta há 2 minutos não serviu');
  update saas.chat_uso set aberta_em = now() - interval '4 minutes' where pergunta_id = v;
  perform pg_temp.ok('p1', pg_temp.conf(ana, v, um) is null, 'pergunta aberta há mais de 3 minutos');
end $$;

-- f: formato
select pg_temp.ok('f1', pg_temp.erro(:ana, 'authenticated', format('select * from cockpit.conferir_contatos_do_hubspot(%s, %L)', (select q from aberta), c)) = '22023', c)
from unnest(array[
  '{"id": "1", "emails": [], "linkedin": []}', '"texto"', 'null', '[1]', '["1"]', '[[]]',
  '[{"emails": [], "linkedin": []}]', '[{"id": 1, "emails": [], "linkedin": []}]', '[{"id": "", "emails": [], "linkedin": []}]',
  '[{"id": "12a", "emails": [], "linkedin": []}]', '[{"id": "1 ", "emails": [], "linkedin": []}]', '[{"id": "123456789012345678901", "emails": [], "linkedin": []}]',
  '[{"id": "1", "emails": [], "linkedin": [], "nome": "SENTINELA"}]', '[{"id": "1", "linkedin": []}]', '[{"id": "1", "emails": []}]',
  '[{"id": "1", "emails": "a@exemplo.test", "linkedin": []}]', '[{"id": "1", "emails": [], "linkedin": {}}]',
  '[{"id": "1", "emails": [1], "linkedin": []}]', '[{"id": "1", "emails": [], "linkedin": [null]}]', '[{"id": "1", "emails": [["a@exemplo.test"]], "linkedin": []}]',
  '[{"id": "1", "emails": [], "linkedin": []}, {"id": "1", "emails": [], "linkedin": []}]']) c;
select pg_temp.ok('f1', pg_temp.erro(:ana, 'authenticated', format('select * from cockpit.conferir_contatos_do_hubspot(%s, %L)', (select q from aberta), c)) = '22023', left(c, 80))
from (values
  ((select jsonb_agg(pg_temp.ct(i::text)) from generate_series(1, 301) i)::text),
  (jsonb_build_array(pg_temp.ct('1', (select array_agg('e' || i || '@exemplo.test') from generate_series(1, 11) i)))::text),
  (jsonb_build_array(pg_temp.ct('1', '{}', (select array_agg('https://www.linkedin.com/in/sentinela-' || i) from generate_series(1, 11) i)))::text),
  (jsonb_build_array(pg_temp.ct('1', array[repeat('e', 501)]))::text),
  (jsonb_build_array(pg_temp.ct('1', '{}', array[repeat('l', 501)]))::text)) v(c);
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb;
begin
  -- a chamada sem o formato certo, de quem não é membro, não chega nem ao erro de formato
  perform pg_temp.ok('g2', pg_temp.conf('00000000-0000-4000-8000-0000000000f1', q, '"texto"') is null, 'não membro recebeu o erro de formato');
  j := pg_temp.conf(ana, q, (select jsonb_agg(pg_temp.ct(i::text, (select array_agg('e' || i || '.' || k || '@exemplo.test') from generate_series(1, 10) k),
                                                         (select array_agg('https://www.linkedin.com/in/sentinela-' || i || '-' || k) from generate_series(1, 10) k)))
                                from generate_series(101, 400) i));
  perform pg_temp.ok('f1', jsonb_array_length(j -> 'contatos') = 300 and j #>> '{casamento,sem_par}' = '300', '300 contatos cheios: ' || left(j::text, 200));
  j := pg_temp.conf(ana, q, '[]');
  perform pg_temp.ok('f1', j = '{"contatos": [], "casamento": {"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}}', 'lista vazia: ' || coalesce(j::text, 'nulo'));
end $$;

-- c: o casamento com a pessoa do banco
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; r record;
  a jsonb := jsonb_build_object('id', pg_temp.pes('A'), 'nome', 'SENTINELA A', 'cargo', 'SENTINELA cargo A', 'empresa', 'SENTINELA empresa');
begin
  perform pg_temp.ok('c1', pg_temp.um(pg_temp.ct('9001')) = jsonb_build_object('id', '9001', 'situacao', 'pode', 'pessoa', a), 'pelo id do HubSpot: ' || pg_temp.um(pg_temp.ct('9001'))::text);
  for r in select * from (values
    ('B', array['BIA.PAR@exemplo.test'], '{}'::text[]), ('B', array['  bia.par@EXEMPLO.test  '], '{}'),
    ('B', array['mailto:bia.par@exemplo.test'], '{}'), ('B', array['Bia Inventada <bia.par@exemplo.test>'], '{}'),
    ('B', array['outro@exemplo.test', 'bia.par@exemplo.test'], '{}'),
    ('C', array['C.Par@exemplo.test'], '{}'),
    ('A', '{}', array['https://www.linkedin.com/in/Sentinela-A/?utm=x']), ('A', '{}', array['linkedin.com/in/sentinela-a']),
    ('A', '{}', array['HTTPS://BR.LINKEDIN.COM/IN/SENTINELA-A#topo']), ('A', '{}', array['https://www.linkedin.com/in/sentinela-a/', 'https://linkedin.com/in/SENTINELA-A']),
    ('D', '{}', array['https://www.linkedin.com/in/josé-sentinela']), ('D', '{}', array['https://www.linkedin.com/in/jos%C3%A9-sentinela/']),
    ('E', '{}', array['https://www.linkedin.com/in/sentinela-e']),
    ('O', '{}', array['https://www.linkedin.com/in/sentinela-✊-no-banco']), ('O', '{}', array['https://www.linkedin.com/in/sentinela-%E2%9C%8A-no-banco/']),
    ('P', '{}', array['https://www.linkedin.com/in/sentinela-p']),
    ('B', array['bia.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-b'])) v(p, emails, perfis) loop
    j := pg_temp.um(pg_temp.ct('77', r.emails, r.perfis));
    perform pg_temp.ok('c1', j ->> 'situacao' = 'pode' and (j #>> '{pessoa,id}')::bigint = pg_temp.pes(r.p) and j #>> '{pessoa,nome}' = 'SENTINELA ' || r.p,
      format('%s por %s %s: %s', r.p, r.emails, r.perfis, j));
  end loop;
  -- a pessoa cuja chave é o id do HubSpot, sem o id gravado na coluna
  j := pg_temp.um(pg_temp.ct('9300'));
  perform pg_temp.ok('c1', j ->> 'situacao' = 'pode' and (j #>> '{pessoa,id}')::bigint = pg_temp.pes('N'), 'pela chave hubspot: ' || j::text);
  perform pg_temp.ok('c1', pg_temp.sit(pg_temp.ct('9399')) = 'sem_par', 'id do HubSpot que não é de ninguém casou');
  -- o telefone com cara de e-mail não casa; a ordem da saída é a da entrada
  perform pg_temp.ok('c1', pg_temp.sit(pg_temp.ct('77', array['tel.par@exemplo.test'])) = 'sem_par', 'casou pelo telefone');
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('30', array['c.par@exemplo.test']), pg_temp.ct('10'), pg_temp.ct('9001'), pg_temp.ct('20', '{}', array['https://www.linkedin.com/in/sentinela-e'])));
  perform pg_temp.ok('c1', (select array_agg(x ->> 'id' order by n) from jsonb_array_elements(j -> 'contatos') with ordinality t(x, n)) = array['30', '10', '9001', '20']
    and (select array_agg(coalesce(x #>> '{pessoa,nome}', '-') order by n) from jsonb_array_elements(j -> 'contatos') with ordinality t(x, n)) = array['SENTINELA C', '-', 'SENTINELA A', 'SENTINELA E'], 'ordem: ' || j::text);

  -- c2: sem par, duas pessoas e as contagens
  perform pg_temp.ok('c2', pg_temp.um(pg_temp.ct('10', array['ninguem@exemplo.test'], array['https://www.linkedin.com/in/sentinela-ninguem'])) = '{"id": "10", "situacao": "sem_par"}', 'quem não é do banco');
  j := pg_temp.um(pg_temp.ct('11', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-a']));
  perform pg_temp.ok('c2', j = '{"id": "11", "situacao": "sem_par"}', 'casa com duas pessoas: ' || j::text);
  j := pg_temp.um(pg_temp.ct('9001', array['j.par@exemplo.test']));
  perform pg_temp.ok('c2', j = '{"id": "9001", "situacao": "sem_par"}', 'o id casa com uma pessoa e o e-mail com outra: ' || j::text);
  j := pg_temp.conf(ana, q, jsonb_build_array(
    pg_temp.ct('9001'),                                                                                  -- pelo id
    pg_temp.ct('21', array['c.par@exemplo.test']),                                                       -- pelo e-mail
    pg_temp.ct('22', '{}', array['https://www.linkedin.com/in/sentinela-e']),                           -- pelo perfil
    pg_temp.ct('23', array['bia.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-b']),  -- pelos dois
    pg_temp.ct('24'), pg_temp.ct('25', array['ninguem@exemplo.test']),                                   -- sem par
    pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']),    -- duas pessoas
    pg_temp.ct('27', array['l.par@exemplo.test'])));                                                     -- bloqueada: não entra em nenhuma
  perform pg_temp.ok('c2', j -> 'casamento' = '{"por_hubspot_id": 1, "por_email": 1, "por_linkedin": 1, "por_email_e_linkedin": 1, "sem_par": 2, "mais_de_uma_pessoa": 1}', 'contagens: ' || (j -> 'casamento')::text);
  perform pg_temp.ok('c2', (select array_agg(x ->> 'situacao' order by n) from jsonb_array_elements(j -> 'contatos') with ordinality t(x, n))
    = array['pode', 'pode', 'pode', 'pode', 'sem_par', 'sem_par', 'sem_par', 'bloqueada'], 'situações: ' || j::text);

  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('9300'), pg_temp.ct('28', '{}', array['https://www.linkedin.com/in/sentinela-✊-no-banco'])));
  perform pg_temp.ok('c2', j -> 'casamento' = '{"por_hubspot_id": 1, "por_email": 0, "por_linkedin": 1, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}', 'contagens pela chave: ' || (j -> 'casamento')::text);

  -- c3: só os campos combinados, cortados; nada do que foi mandado volta
  j := pg_temp.conf(ana, q, jsonb_build_array(
    pg_temp.ct('9001', array['eco.um@exemplo.test'], array['https://www.linkedin.com/in/sentinela-a']),
    pg_temp.ct('31', array['eco.dois@exemplo.test'], array['https://www.linkedin.com/in/sentinela-eco']),
    pg_temp.ct('32', array['l.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-l']),
    pg_temp.ct('33', '{}', array['https://www.linkedin.com/in/sentinela-m'])));
  perform pg_temp.ok('c3', (select array_agg(k order by k) from jsonb_object_keys(j) k) = array['casamento', 'contatos']
    and j #> '{contatos,0}' = jsonb_build_object('id', '9001', 'situacao', 'pode', 'pessoa', a)
    and j #> '{contatos,1}' = '{"id": "31", "situacao": "sem_par"}' and j #> '{contatos,2}' = '{"id": "32", "situacao": "bloqueada"}'
    and (select array_agg(k order by k) from jsonb_object_keys(j #> '{contatos,3,pessoa}') k) = array['cargo', 'empresa', 'id', 'nome'], 'campos: ' || left(j::text, 400));
  perform pg_temp.ok('c3', (j -> 'contatos')::text !~* 'exemplo\.test|linkedin|motivo|opt|l\.par|eco|sentinela-', 'algo do que foi mandado voltou: ' || left(j::text, 400));
  perform pg_temp.ok('c3', length(j #>> '{contatos,3,pessoa,nome}') = 200 and length(j #>> '{contatos,3,pessoa,cargo}') = 200 and j #> '{contatos,3,pessoa,empresa}' = 'null',
    'corte em 200: ' || length(j #>> '{contatos,3,pessoa,nome}') || ' e ' || length(j #>> '{contatos,3,pessoa,cargo}'));
end $$;

-- b1 a b5: o filtro único, pela pessoa. Cada um com o antes (pode) e o depois (bloqueada)
do $$
declare f jsonb := pg_temp.ct('40', '{}', array['https://www.linkedin.com/in/sentinela-f']);
  g jsonb := pg_temp.ct('41', '{}', array['https://www.linkedin.com/in/sentinela-g']);
  h jsonb := pg_temp.ct('42', '{}', array['https://www.linkedin.com/in/sentinela-h']);
  i jsonb := pg_temp.ct('43', '{}', array['https://www.linkedin.com/in/sentinela-i']);
  kl jsonb := pg_temp.ct('44', array['l.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']);
  n bigint;
begin
  perform pg_temp.ok(c, pg_temp.sit(x) = 'pode', 'antes do bloqueio: ' || pg_temp.um(x)::text) from (values ('b1', f), ('b2', g), ('b3', h), ('b4', i)) v(c, x);
  update banco_central.pessoas set opt_out = true where id = pg_temp.pes('F');
  perform pg_temp.ok('b1', pg_temp.um(f) = '{"id": "40", "situacao": "bloqueada"}', 'opt-out: ' || pg_temp.um(f)::text);
  update banco_central.pessoas set excluido_motivo = 'teste' where id = pg_temp.pes('G');
  perform pg_temp.ok('b2', pg_temp.um(g) = '{"id": "41", "situacao": "bloqueada"}', 'exclusão marcada: ' || pg_temp.um(g)::text);
  n := pg_temp.insc(pg_temp.pes('H'), 'linkedin:outra-chave-inventada');
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse) values (n, now(), 'humana', 'nao');
  perform pg_temp.ok('b3', pg_temp.um(h) = '{"id": "42", "situacao": "bloqueada"}', 'não quero: ' || pg_temp.um(h)::text);
  insert into banco_central.historico_contatos (fonte, id_na_fonte, apollo_id, bloqueio) values ('apollo', 'inventado-i', 'apollo-inventado-i', 'descadastro');
  update banco_central.pessoas set apollo_id = 'apollo-inventado-i' where id = pg_temp.pes('I');   -- casa só pelo id do Apollo, que o contato do HubSpot não traz
  perform pg_temp.ok('b4', pg_temp.um(i) = '{"id": "43", "situacao": "bloqueada"}', 'bloqueio no histórico, pela pessoa: ' || pg_temp.um(i)::text);
  -- b5: o e-mail é de uma pessoa bloqueada e o perfil é de outra, que pode
  perform pg_temp.ok('b5', pg_temp.sit(pg_temp.ct('44', '{}', array['https://www.linkedin.com/in/sentinela-k'])) = 'pode', 'a K sozinha tinha de poder');
  perform pg_temp.ok('b5', pg_temp.um(kl) = '{"id": "44", "situacao": "bloqueada"}', 'duas pessoas, uma bloqueada: ' || pg_temp.um(kl)::text);
end $$;

-- b7: histórico com bloqueio, sem pessoa no banco. b8: "não quero" pela chave de contato, sem pessoa. b9: LinkedIn que não é perfil
do $$
declare n bigint;
begin
  insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, emails, hubspot_id, bloqueio) values
    ('rd_station', 'inventado-1', null, array['hist.bloq@exemplo.test'], null, 'recusou_comunicacao'),
    ('pipedrive', 'inventado-2', null, '{}', '9200', 'descadastro'),
    ('apollo', 'inventado-3', 'linkedin:sentinela-hist', '{}', null, 'descadastro'),
    ('apollo', 'inventado-4', 'linkedin:sentinela-hist-ok', array['hist.ok@exemplo.test'], '9201', null);
  perform pg_temp.ok('b7', pg_temp.um(x) = jsonb_build_object('id', x ->> 'id', 'situacao', 'bloqueada'), d || ': ' || pg_temp.um(x)::text) from (values
    ('pelo e-mail', pg_temp.ct('50', array['Hist.Bloq@exemplo.test'])), ('pelo id', pg_temp.ct('9200')),
    ('pelo perfil', pg_temp.ct('51', '{}', array['https://www.linkedin.com/in/Sentinela-Hist/']))) v(d, x);
  perform pg_temp.ok('b7', pg_temp.sit(x) = 'sem_par', 'histórico sem bloqueio: ' || pg_temp.um(x)::text) from (values
    (pg_temp.ct('9201', array['hist.ok@exemplo.test'], array['https://www.linkedin.com/in/sentinela-hist-ok'])), (pg_temp.ct('9202', array['hist.outro@exemplo.test']))) v(x);

  n := pg_temp.insc(null, 'email:nao.quero@exemplo.test');
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse) values (n, now(), 'humana', 'nao');
  n := pg_temp.insc(null, 'linkedin:sentinela-nao-quero');
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse) values (n, now(), 'humana', 'nao');
  n := pg_temp.insc(null, 'email:quero@exemplo.test');
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse) values (n, now(), 'humana', 'interessado');
  n := pg_temp.insc(null, 'email:desfeita@exemplo.test');
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse, excluido_em) values (n, now(), 'humana', 'nao', now());
  perform pg_temp.insc(null, 'email:sem.resposta@exemplo.test');
  perform pg_temp.ok('b8', pg_temp.sit(pg_temp.ct('60', array['NAO.QUERO@exemplo.test'])) = 'bloqueada' and pg_temp.sit(pg_temp.ct('61', '{}', array['https://www.linkedin.com/in/sentinela-nao-quero'])) = 'bloqueada',
    'não quero pela chave de contato');
  perform pg_temp.ok('b8', pg_temp.sit(pg_temp.ct('62', array[e])) = 'sem_par', 'não era para bloquear: ' || e)
    from unnest(array['quero@exemplo.test', 'desfeita@exemplo.test', 'sem.resposta@exemplo.test']) e;

  perform pg_temp.ok('b9', pg_temp.um(pg_temp.ct('70', '{}', array[u])) = '{"id": "70", "situacao": "bloqueada"}', 'endereço que não é perfil: ' || u) from unnest(array[
    'https://www.linkedin.com/company/sentinela', 'https://www.linkedin.com/sales/lead/ACwAAinventado,NAME_SEARCH', 'sentinela-a', 'https://www.linkedin.com/in/', 'x']) u;
  -- com um perfil bom e um endereço que não é perfil: continua sem dar para conferir
  perform pg_temp.ok('b9', pg_temp.sit(pg_temp.ct('71', '{}', array['https://www.linkedin.com/in/sentinela-a', 'https://www.linkedin.com/sales/lead/ACwAAinventado'])) = 'bloqueada', 'um bom e um que não é perfil');
  perform pg_temp.ok('b9', pg_temp.sit(pg_temp.ct('72', '{}', array['', '   '])) = 'sem_par' and pg_temp.sit(pg_temp.ct('73', array['', 'sem arroba', '@', 'a@', '@b'], '{}')) = 'sem_par', 'em branco e e-mail sem arroba não contam');
  perform pg_temp.ok('b9', pg_temp.sit(pg_temp.ct('9001', '{}', array['  ', 'https://www.linkedin.com/in/sentinela-a'])) = 'pode', 'o endereço em branco bloqueou');
end $$;

-- b6 e l1: a lápide. As chaves com lápide não são de ninguém do banco (a pessoa apagada não existe mais)
insert into banco_central.lapides (chave_hash, motivo, versao_hash)
select h, 'eliminacao_lgpd', 1 from unnest(banco_central.hashes_lapide(array[
  'email:apagada@exemplo.test', 'linkedin:sentinela-apagada', 'hubspot:9100', 'linkedin:jo%c3%a3o-apagado',
  'linkedin_md5:' || md5('linkedin:sentinela-%e2%9c%8a-apagada')])) h;
insert into banco_central.lapides (chave_hash, motivo, versao_hash) values
  (encode(sha256(convert_to('email:antiga@exemplo.test', 'UTF8')), 'hex'), 'pediu_nao_abordar', 0),
  (encode(sha256(convert_to('linkedin:sentinela-antiga', 'UTF8')), 'hex'), 'pediu_nao_abordar', 0);
create temp table lap (id text, emails text[], perfis text[], cruas text[], espera boolean);
insert into lap values
  ('80', array['Apagada@Exemplo.test'], '{}', array['email:Apagada@Exemplo.test'], true),
  ('81', array['Fulana Inventada <mailto:apagada@exemplo.test>', 'outra@exemplo.test'], '{}', array['email:apagada@exemplo.test', 'email:outra@exemplo.test'], true),
  ('82', '{}', array['https://www.linkedin.com/in/Sentinela-Apagada/?x=1'], array['linkedin:Sentinela-Apagada'], true),
  ('9100', '{}', '{}', array['hubspot:9100'], true),
  ('83', '{}', array['https://www.linkedin.com/in/joão-apagado'], array['linkedin:joão-apagado'], true),
  ('84', '{}', array['https://www.linkedin.com/in/sentinela-✊-apagada'], array['linkedin:sentinela-✊-apagada'], true),
  ('85', array['antiga@exemplo.test'], '{}', array['email:antiga@exemplo.test'], true),
  ('86', '{}', array['https://www.linkedin.com/in/sentinela-antiga'], array['linkedin:sentinela-antiga'], true),
  ('87', array['viva@exemplo.test', 'apagada@exemplo.test'], array['https://www.linkedin.com/in/sentinela-viva'], array['email:viva@exemplo.test', 'email:apagada@exemplo.test', 'linkedin:sentinela-viva'], true),
  ('88', array['viva@exemplo.test'], array['https://www.linkedin.com/in/sentinela-viva'], array['email:viva@exemplo.test', 'linkedin:sentinela-viva'], false),
  ('9101', '{}', '{}', array['hubspot:9101'], false),
  ('89', array['apagada@exemplo.test.br'], array['https://www.linkedin.com/in/sentinela-apagada-2'], array['email:apagada@exemplo.test.br', 'linkedin:sentinela-apagada-2'], false),
  ('90', array['antiga2@exemplo.test'], array['https://www.linkedin.com/in/sentinela-✊-viva'], array['email:antiga2@exemplo.test', 'linkedin:sentinela-✊-viva'], false);
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; s text; e text; r record;
begin
  j := pg_temp.conf(ana, q, (select jsonb_agg(pg_temp.ct(l.id, l.emails, l.perfis) order by l.id) from lap l));
  for r in select l.*, x ->> 'situacao' sit, banco_central.tem_lapide(l.cruas || ('hubspot:' || l.id)) tem,
                  (select bool_or(coalesce(b, true)) from unnest(banco_central.lapide_contem(l.cruas || ('hubspot:' || l.id))) b) contem
             from lap l join jsonb_array_elements(j -> 'contatos') x on x ->> 'id' = l.id loop
    perform pg_temp.ok('b6', r.sit = case when r.espera then 'bloqueada' else 'sem_par' end, format('contato %s: %s, esperava %s', r.id, r.sit, r.espera));
    -- l1: a mesma resposta da tem_lapide e da lapide_contem, com as chaves montadas à mão (sem as funções que a migração usa)
    perform pg_temp.ok('l1', (r.sit = 'bloqueada') = r.tem and r.tem = r.contem, format('contato %s: %s, tem_lapide %s, lapide_contem %s', r.id, r.sit, r.tem, r.contem));
  end loop;
  perform pg_temp.ok('b6', (select count(*) from lap) = 13 and jsonb_array_length(j -> 'contatos') = 13 and j #>> '{casamento,sem_par}' = '4', 'faltou contato: ' || j::text);

  -- l2, segunda parte: com lápide e sem o segredo, a chamada dá erro (não responde "sem lápide")
  select decrypted_secret into s from vault.decrypted_secrets where name = 'motim_lapide_segredo';
  delete from vault.decrypted_secrets where name = 'motim_lapide_segredo';
  e := pg_temp.erro(ana, 'authenticated', format('select * from cockpit.conferir_contatos_do_hubspot(%s, %L)', q, jsonb_build_array(pg_temp.ct('88', array['viva@exemplo.test']))));
  perform pg_temp.ok('l2', e is not null and e <> '22023', 'com lápide e sem segredo: ' || coalesce(e, 'respondeu'));
  insert into vault.decrypted_secrets values ('motim_lapide_segredo', s);
  perform pg_temp.ok('l2', pg_temp.sit(pg_temp.ct('88', array['viva@exemplo.test'])) = 'sem_par', 'com o segredo de volta');
end $$;

-- n1: não interferência. O contato bloqueado, de cada tipo, no meio da lista: o resto sai igual, byte a byte
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); com jsonb; sem jsonb; r record;
  resto jsonb := jsonb_build_array(pg_temp.ct('9001'), pg_temp.ct('21', array['c.par@exemplo.test']), pg_temp.ct('24', array['ninguem@exemplo.test']),
                                   pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']));
begin
  sem := pg_temp.conf(ana, q, resto);
  for r in select * from (values
    ('opt-out', pg_temp.ct('40', '{}', array['https://www.linkedin.com/in/sentinela-f'])), ('exclusão marcada', pg_temp.ct('41', '{}', array['https://www.linkedin.com/in/sentinela-g'])),
    ('não quero', pg_temp.ct('42', '{}', array['https://www.linkedin.com/in/sentinela-h'])), ('histórico pela pessoa', pg_temp.ct('43', '{}', array['https://www.linkedin.com/in/sentinela-i'])),
    ('duas pessoas, uma bloqueada', pg_temp.ct('44', array['l.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k'])),
    ('lápide', pg_temp.ct('80', array['apagada@exemplo.test'])), ('lápide antiga', pg_temp.ct('85', array['antiga@exemplo.test'])),
    ('histórico sem pessoa', pg_temp.ct('50', array['hist.bloq@exemplo.test'])), ('não quero sem pessoa', pg_temp.ct('60', array['nao.quero@exemplo.test'])),
    ('não é perfil', pg_temp.ct('70', '{}', array['https://www.linkedin.com/company/sentinela']))) v(tipo, b) loop
    com := pg_temp.conf(ana, q, (resto -> 0) || jsonb_build_array(resto -> 1, r.b, resto -> 2, resto -> 3));
    perform pg_temp.ok('n1', com #> '{contatos,2}' = jsonb_build_object('id', r.b ->> 'id', 'situacao', 'bloqueada'), r.tipo || ' não saiu bloqueado: ' || (com #> '{contatos,2}')::text);
    perform pg_temp.ok('n1', (com -> 'casamento')::text = (sem -> 'casamento')::text
      and ((com -> 'contatos') - 2)::text = (sem -> 'contatos')::text, format('%s mudou o resto: %s contra %s', r.tipo, com, sem));
  end loop;
  perform pg_temp.ok('n1', sem #>> '{casamento,por_hubspot_id}' = '1' and sem #>> '{casamento,por_email}' = '1' and sem #>> '{casamento,sem_par}' = '1'
    and sem #>> '{casamento,mais_de_uma_pessoa}' = '1', 'o resto não era o esperado: ' || sem::text);
end $$;

-- l3: a escala (ressalva A2). 400 lápides a mais e 300 contatos com 5 chaves cada. Conta as leituras do segredo
create sequence vault.leituras_do_ensaio;
alter table vault.decrypted_secrets rename to segredos_do_ensaio;
create view vault.decrypted_secrets as
  select s.name, s.decrypted_secret from vault.segredos_do_ensaio s where nextval('vault.leituras_do_ensaio') > 0;
create function pg_temp.leituras() returns bigint language sql as $$ select case when is_called then last_value else 0 end from vault.leituras_do_ensaio $$;
insert into banco_central.lapides (chave_hash, motivo, versao_hash)
select md5(i::text) || md5('x' || i), 'eliminacao_lgpd', 1 from generate_series(1, 400) i;
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; l0 bigint; l1 bigint; l2 bigint; t0 timestamptz; ms numeric; lista jsonb;
  n_lapides bigint := (select count(*) from banco_central.lapides where versao_hash = 1);
begin
  select jsonb_agg(pg_temp.ct((20000 + i)::text,
      case when i = 150 then array['apagada@exemplo.test', 'b' || i || '@exemplo.test'] else array['a' || i || '@exemplo.test', 'b' || i || '@exemplo.test'] end,
      array['https://www.linkedin.com/in/sentinela-escala-' || i, 'https://www.linkedin.com/in/sentinela-escala-b-' || i]) order by i)
    into lista from generate_series(1, 300) i;
  l0 := pg_temp.leituras(); t0 := clock_timestamp();
  j := pg_temp.conf(ana, q, lista);
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000); l1 := pg_temp.leituras();
  perform pg_temp.ok('l3', jsonb_array_length(j -> 'contatos') = 300 and j #>> '{contatos,149,situacao}' = 'bloqueada'
    and (select count(*) from jsonb_array_elements(j -> 'contatos') x where x ->> 'situacao' = 'bloqueada') = 1 and j #>> '{casamento,sem_par}' = '299', 'resultado da escala: ' || (j -> 'casamento')::text);
  perform pg_temp.ok('l3', l1 - l0 between 1 and 300, format('o segredo foi lido %s vezes para 300 contatos (teto: uma por contato)', l1 - l0));
  perform pg_temp.ok('l3', ms < 20000, format('levou %s ms', ms));
  perform banco_central.tem_lapide(array['email:a1@exemplo.test']);
  l2 := pg_temp.leituras();
  insert into notas values ('escala', format('%s lápides da versão 1, 300 contatos com 5 chaves: %s ms e %s leituras do segredo; a tem_lapide leu o segredo %s vezes para 1 contato', n_lapides, ms, l1 - l0, l2 - l1));
end $$;

select 'ENSAIO cockpit_10: ' || jsonb_object_agg(k, v)::text from res;
select 'NOTAS cockpit_10: ' || coalesce(jsonb_object_agg(k, v), '{}')::text from notas;
rollback;
