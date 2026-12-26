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
--   f1  formato: o que não é lista, mais de 1.000, item que não é objeto, campo a mais, id que não é só dígito, listas que
--       não são listas, mais de 50 e-mails ou 10 perfis, item que não é texto, texto longo, id repetido e bloqueado que falta ou não é
--       booleano dão 22023; 1.000 passam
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
--   b10 o endereço dobrado do HubSpot (/in/http://.../in/<slug>) vale pelo de dentro, no contato e no perfil gravado: o livre
--       e o de pessoa do banco podem, o bloqueado no histórico e o que tem uma página de empresa dentro não. Igual com a
--       chave quebrada (linkedin:http%3a) no histórico e sem ela. O slug torto (endereço codificado, ponto, vírgula, letra
--       comum codificada, invisível) bloqueia e não casa com ninguém
--   d1  o contato que veio com bloqueado: true sai bloqueada, casando com uma pessoa, com nenhuma ou com duas
--   d2  dois cadastros da mesma pessoa na chamada, um bloqueado: o outro também sai, sem nome, cargo nem empresa. Um por
--       motivo: sinal, lápide (versões 1 e 0), histórico (id, e-mail e perfil), "não quero" e LinkedIn que não é perfil.
--       O outro sozinho na chamada pode: o banco só enxerga a chamada
--   d3  basta uma pessoa em comum: o bloqueado casa com duas, e sai quem casa com qualquer uma delas
--   d4  um nível só: quem saiu por causa do bloqueado não tira um terceiro; contato de outra pessoa segue pode
--   d5  a chave em comum (e-mail ou perfil) que não é de ninguém do banco também liga dois cadastros: um por motivo, com o
--       outro cadastro casando com uma pessoa e com ninguém. Um nível só; e dois endereços dobrados de pessoas diferentes
--       não se ligam
--   n1  o contato bloqueado não muda quem NÃO divide pessoa com ele: os outros contatos e as contagens saem iguais com
--       ele e sem ele
--   l1  a resposta da lápide é a da banco_central.tem_lapide e a da lapide_contem, contato a contato
--   l2  sem lápide nenhuma o segredo nem é lido; com lápide e sem o segredo a chamada dá erro, não "sem lápide"
--   l3  400 lápides e 300 contatos: o segredo é lido uma vez por contato (a tem_lapide lê uma vez por lápide)
--   l4  a escala: 1.000 contatos, com 10 e-mails e 4 perfis cada um, sobre massa inventada do tamanho da produção. O
--       resultado é o esperado, contato a contato: o bloqueado, o outro cadastro dele, quem pode e quem não tem par
--   l5  o plano dessa mesma consulta: a lista de bloqueados e a leitura por contato são calculadas uma vez só, e nenhuma
--       tabela é varrida inteira mais de uma vez. Quem o lê é o ensaio_10.py; aqui só se liga o auto_explain. O tempo sai como medida, e não como prova: com a máquina cheia ele
--       varia dez vezes
-- O l4 e o l5 só rodam com a variável escala = 1.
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
create function pg_temp.ct(id text, emails text[] default '{}', linkedin text[] default '{}', bloqueado boolean default false) returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'emails', to_jsonb(emails), 'linkedin', to_jsonb(linkedin), 'bloqueado', bloqueado) $$;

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
  ('salesnav:inventado-p', 'SENTINELA P', null, null, 'HTTPS://WWW.LINKEDIN.COM/IN/Sentinela-P', null),  -- perfil gravado em maiúsculas
  ('salesnav:inventado-q', 'SENTINELA Q', null, null, 'HTTPS://WWW.LINKEDIN.COM/IN/HTTPS://WWW.LINKEDIN.COM/IN/Sentinela-Q/', null),  -- perfil gravado dobrado
  ('linkedin:http%3a%2f%2fwww.linkedin.com%2fin%2fsentinela-x', 'SENTINELA T', null, null, null, null),   -- chave torta: ninguém casa com ela pelo perfil
  -- a R e a S nunca são bloqueadas; cada uma tem perfil e e-mail, para dois cadastros casarem por chaves diferentes (d2 a d4)
  ('linkedin:sentinela-r', 'SENTINELA R', 'SENTINELA cargo R', (select id from banco_central.empresas where chave = 'nome:sentinela empresa'), null, null),
  ('linkedin:sentinela-s', 'SENTINELA S', null, null, null, null);
create function pg_temp.pes(k text) returns bigint language sql as $$ select id from banco_central.pessoas where nome like 'SENTINELA ' || k || '%' or nome like ' SENTINELA ' || k || ' ' $$;
update banco_central.pessoas set opt_out = true where id = pg_temp.pes('L');
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status) values
  (pg_temp.pes('B'), 'email', '  Bia.Par@Exemplo.test ', 'inventada', 'verified'),
  (pg_temp.pes('B'), 'telefone', 'tel.par@exemplo.test', 'inventada', 'verified'),   -- telefone não casa e-mail
  (pg_temp.pes('J'), 'email', 'j.par@exemplo.test', 'inventada', 'verified'),
  (pg_temp.pes('L'), 'email', 'l.par@exemplo.test', 'inventada', 'verified'),
  (pg_temp.pes('R'), 'email', 'r.par@exemplo.test', 'inventada', 'verified'),
  (pg_temp.pes('S'), 'email', 's.par@exemplo.test', 'inventada', 'verified'),
  (pg_temp.pes('T'), 'email', 't.par@exemplo.test', 'inventada', 'verified');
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
  '{"id": "1", "emails": [], "linkedin": [], "bloqueado": false}', '"texto"', 'null', '[1]', '["1"]', '[[]]',
  '[{"emails": [], "linkedin": [], "bloqueado": false}]', '[{"id": 1, "emails": [], "linkedin": [], "bloqueado": false}]', '[{"id": "", "emails": [], "linkedin": [], "bloqueado": false}]',
  '[{"id": "12a", "emails": [], "linkedin": [], "bloqueado": false}]', '[{"id": "1 ", "emails": [], "linkedin": [], "bloqueado": false}]', '[{"id": "123456789012345678901", "emails": [], "linkedin": [], "bloqueado": false}]',
  '[{"id": "1", "emails": [], "linkedin": [], "nome": "SENTINELA", "bloqueado": false}]', '[{"id": "1", "linkedin": [], "bloqueado": false}]', '[{"id": "1", "emails": [], "bloqueado": false}]',
  '[{"id": "1", "emails": "a@exemplo.test", "linkedin": [], "bloqueado": false}]', '[{"id": "1", "emails": [], "linkedin": {}, "bloqueado": false}]',
  '[{"id": "1", "emails": [1], "linkedin": [], "bloqueado": false}]', '[{"id": "1", "emails": [], "linkedin": [null], "bloqueado": false}]', '[{"id": "1", "emails": [["a@exemplo.test"]], "linkedin": [], "bloqueado": false}]',
  '[{"id": "1", "emails": [], "linkedin": [], "bloqueado": false}, {"id": "1", "emails": [], "linkedin": [], "bloqueado": false}]',
  -- o bloqueado é obrigatório e é booleano: sem ele, o pedido não é lido como "não bloqueado"
  '[{"id": "1", "emails": [], "linkedin": []}]', '[{"id": "1", "emails": [], "linkedin": [], "bloqueado": "true"}]',
  '[{"id": "1", "emails": [], "linkedin": [], "bloqueado": 1}]', '[{"id": "1", "emails": [], "linkedin": [], "bloqueado": null}]',
  '[{"id": "1", "emails": [], "linkedin": [], "bloqueado": false}, {"id": "2", "emails": [], "linkedin": []}]']) c;
select pg_temp.ok('f1', pg_temp.erro(:ana, 'authenticated', format('select * from cockpit.conferir_contatos_do_hubspot(%s, %L)', (select q from aberta), c)) = '22023', left(c, 80))
from (values
  ((select jsonb_agg(pg_temp.ct(i::text)) from generate_series(1, 1001) i)::text),
  (jsonb_build_array(pg_temp.ct('1', (select array_agg('e' || i || '@exemplo.test') from generate_series(1, 51) i)))::text),
  (jsonb_build_array(pg_temp.ct('1', '{}', (select array_agg('https://www.linkedin.com/in/sentinela-' || i) from generate_series(1, 11) i)))::text),
  (jsonb_build_array(pg_temp.ct('1', array[repeat('e', 501)]))::text),
  (jsonb_build_array(pg_temp.ct('1', '{}', array[repeat('l', 501)]))::text)) v(c);
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb;
begin
  -- a chamada sem o formato certo, de quem não é membro, não chega nem ao erro de formato
  perform pg_temp.ok('g2', pg_temp.conf('00000000-0000-4000-8000-0000000000f1', q, '"texto"') is null, 'não membro recebeu o erro de formato');
  j := pg_temp.conf(ana, q, (select jsonb_agg(pg_temp.ct(i::text, (select array_agg('e' || i || '.' || k || '@exemplo.test') from generate_series(1, case when i = 1001 then 50 else 10 end) k),
                                                         (select array_agg('https://www.linkedin.com/in/sentinela-' || i || '-' || k) from generate_series(1, 10) k)))
                                from generate_series(1001, 2000) i));
  perform pg_temp.ok('f1', jsonb_array_length(j -> 'contatos') = 1000 and j #>> '{casamento,sem_par}' = '1000', '1.000 contatos cheios: ' || left(j::text, 200));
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
  -- quem casa pelo id e pelo perfil, com a mesma pessoa, conta só no id
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('9001', '{}', array['https://www.linkedin.com/in/sentinela-a'])));
  perform pg_temp.ok('c2', j -> 'casamento' = '{"por_hubspot_id": 1, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}', 'pelo id e pelo perfil: ' || (j -> 'casamento')::text);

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

-- b10: o endereço dobrado e o slug torto. A C (e-mail) e a B (perfil) podem; o perfil sentinela-hist tem bloqueio no
-- histórico (b7). Os casos rodam duas vezes: sem a chave quebrada no histórico e com ela, com bloqueio de outras pessoas
create function pg_temp.dob(p text) returns text language sql as $$ select 'https://www.linkedin.com/in/' || p $$;
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; r record; volta text; c text[] := array['c.par@exemplo.test'];
begin
  foreach volta in array array['sem a chave quebrada no histórico', 'com a chave quebrada no histórico'] loop
    if volta like 'com %' then
      insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, emails, bloqueio) values
        ('rd_station', 'inventado-q1', 'linkedin:http%3a', array['quebrada.um@exemplo.test'], 'recusou_comunicacao'), ('rd_station', 'inventado-q2', 'linkedin:https%3a', array['quebrada.dois@exemplo.test'], 'recusou_comunicacao');
    end if;
    for r in select * from (values
      -- as quatro linhas da tabela, com http e com https
      ('livre, http', c, 'http://www.linkedin.com/in/sentinela-dobrada', 'SENTINELA C'), ('livre, https', c, 'https://www.linkedin.com/in/sentinela-dobrada/', 'SENTINELA C'),
      ('do banco, http', '{}', 'http://www.linkedin.com/in/sentinela-b', 'SENTINELA B'), ('do banco, https', '{}', 'https://br.linkedin.com/in/Sentinela-B/?x=1', 'SENTINELA B'),
      ('do banco, em maiúsculas', '{}', 'HTTP://WWW.LINKEDIN.COM/IN/SENTINELA-B', 'SENTINELA B'),
      ('do banco, dobrado duas vezes', '{}', 'http://www.linkedin.com/in/https://www.linkedin.com/in/sentinela-b', 'SENTINELA B'),
      ('bloqueado no histórico, http', c, 'http://www.linkedin.com/in/sentinela-hist', null), ('bloqueado no histórico, https', c, 'https://www.linkedin.com/in/sentinela-hist', null),
      ('página de empresa dentro, http', c, 'http://www.linkedin.com/company/sentinela', null), ('página de empresa dentro, https', c, 'https://www.linkedin.com/company/sentinela', null),
      -- o perfil gravado dobrado casa com o contato, simples ou dobrado
      ('perfil gravado dobrado', '{}', 'sentinela-q', 'SENTINELA Q'), ('perfil gravado dobrado, contato também', '{}', 'http://www.linkedin.com/in/sentinela-q', 'SENTINELA Q'),
      -- o slug torto não é perfil. O contato é a C pelo e-mail: sem a trava, sairia com o nome
      ('dobrado com %3A', c, 'https%3A//www.linkedin.com/in/sentinela-b', null), ('dobrado todo codificado', c, 'http%3A%2F%2Fwww.linkedin.com%2Fin%2Fsentinela-b', null),
      ('dobrado sem o http', c, 'www.linkedin.com/in/sentinela-b', null), ('com vírgula', c, 'sentinela-b,', null), ('hífen codificado', c, 'sentinela%2Db', null),
      ('% solto', c, 'sentinela-b%', null), ('espaço que não quebra', c, 'sentinela-b%C2%A0', null), ('hífen invisível', c, 'sentinela%C2%ADb', null), ('controle', c, 'sentinela-b%C2%85', null),
      ('espaço de largura zero', c, 'sentinela-b%E2%80%8B', null), ('marca de direção', c, 'sentinela-b%E2%80%8E', null), ('fim de direção', c, 'sentinela-b%E2%80%AC', null),
      ('juntador de palavra', c, 'sentinela-b%E2%81%A0', null), ('espaço largo', c, 'sentinela-b%E3%80%80', null), ('BOM', c, 'sentinela-b%EF%BB%BF', null), ('juntador de emoji no fim', c, 'sentinela-b%E2%80%8D', null),
      -- os controles: acento, outro alfabeto, sublinhado, símbolo, e o emoji que leva um juntador no meio
      ('acento', c, 'josé-sentinela-2', 'SENTINELA C'), ('outro alfabeto', c, '%D0%B0%D0%BD%D0%BD%D0%B0', 'SENTINELA C'), ('sublinhado', c, 'sentinela_2', 'SENTINELA C'),
      ('emoji com juntador', c, 'sentinela-%F0%9F%91%A9%E2%80%8D%F0%9F%92%BB', 'SENTINELA C'), ('emoji com variação no fim', c, 'sentinela-%E2%9D%A4%EF%B8%8F', 'SENTINELA C')) v(tipo, emails, perfil, nome) loop
      j := pg_temp.um(pg_temp.ct('74', r.emails, array[pg_temp.dob(r.perfil)]));
      perform pg_temp.ok('b10', j ->> 'situacao' = case when r.nome is null then 'bloqueada' else 'pode' end and j #>> '{pessoa,nome}' is not distinct from r.nome, format('%s, %s: %s', r.tipo, volta, j));
    end loop;
    -- o slug torto não casa nem com quem tem a mesma chave torta (a T): o contato 75 sai, e a T, que veio pelo e-mail, fica
    j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('75', '{}', array[pg_temp.dob('http%3A%2F%2Fwww.linkedin.com%2Fin%2Fsentinela-x')]), pg_temp.ct('76', array['t.par@exemplo.test'])));
    perform pg_temp.ok('b10', j #> '{contatos,0}' = '{"id": "75", "situacao": "bloqueada"}' and j #>> '{contatos,1,pessoa,nome}' = 'SENTINELA T', format('o slug torto casou com a chave torta, %s: %s', volta, j));
  end loop;
  -- quem está bloqueado na linha quebrada continua bloqueado pelo e-mail dela
  perform pg_temp.ok('b10', pg_temp.sit(pg_temp.ct('77', array['quebrada.um@exemplo.test'], array[pg_temp.dob('http://www.linkedin.com/in/sentinela-dona')])) = 'bloqueada', 'o dono da linha quebrada, pelo e-mail');
end $$;

-- b6 e l1: a lápide. As chaves com lápide não são de ninguém do banco (a pessoa apagada não existe mais), e quem não tem
-- lápide não divide chave com quem tem: dividindo, sairia também (d5)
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
  ('88', array['viva.2@exemplo.test'], array['https://www.linkedin.com/in/sentinela-viva-2'], array['email:viva.2@exemplo.test', 'linkedin:sentinela-viva-2'], false),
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

-- d1: o bloqueado que veio no pedido (motivo 6)
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; r record;
begin
  for r in select * from (values
    ('casa com uma pessoa', 'pode', pg_temp.ct('9001'), pg_temp.ct('9001', '{}', '{}', true)),
    ('não casa com ninguém', 'sem_par', pg_temp.ct('10', array['ninguem@exemplo.test']), pg_temp.ct('10', array['ninguem@exemplo.test'], '{}', true)),
    ('casa com duas pessoas', 'sem_par', pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']),
      pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k'], true))) v(tipo, antes, livre, bloq) loop
    perform pg_temp.ok('d1', pg_temp.sit(r.livre) = r.antes, r.tipo || ', sem o sinal: ' || pg_temp.um(r.livre)::text);
    perform pg_temp.ok('d1', pg_temp.um(r.bloq) = jsonb_build_object('id', r.bloq ->> 'id', 'situacao', 'bloqueada'), r.tipo || ', com o sinal: ' || pg_temp.um(r.bloq)::text);
  end loop;
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('9001', '{}', '{}', true), pg_temp.ct('10', array['ninguem@exemplo.test'], '{}', true),
                                              pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k'], true)));
  perform pg_temp.ok('d1', j -> 'casamento' = '{"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}' and j::text !~ 'SENTINELA', 'o bloqueado pelo sinal entrou numa contagem ou mostrou a pessoa: ' || j::text);
end $$;

-- d2 a d4: dois cadastros da mesma pessoa na mesma chamada (motivo 7). A R e a S não estão em pessoas_bloqueadas(): o
-- que bloqueia o cb é só a chave a mais (ou o sinal) dele, que não é da pessoa
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; r record;
  perfil_r text := 'https://www.linkedin.com/in/sentinela-r'; perfil_s text := 'https://www.linkedin.com/in/sentinela-s';
  pessoa_r jsonb := jsonb_build_object('id', pg_temp.pes('R'), 'nome', 'SENTINELA R', 'cargo', 'SENTINELA cargo R', 'empresa', 'SENTINELA empresa');
  pessoa_s jsonb := jsonb_build_object('id', pg_temp.pes('S'), 'nome', 'SENTINELA S', 'cargo', null, 'empresa', null);
begin
  perform pg_temp.ok(c, not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id in (pg_temp.pes('R'), pg_temp.pes('S'))),
    'a R ou a S está em pessoas_bloqueadas(): o caso não provaria o motivo 7') from unnest(array['d2', 'd3', 'd4']) c;

  -- d2: cb = o cadastro bloqueado; livre = o mesmo cadastro sem o motivo; c1 = o outro cadastro, por outra chave da R
  for r in select * from (values
    ('sinal do HubSpot', pg_temp.ct('501', '{}', array[perfil_r], true), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('lápide da versão 1', pg_temp.ct('501', array['apagada@exemplo.test'], array[perfil_r]), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('lápide da versão 0', pg_temp.ct('501', array['antiga@exemplo.test'], array[perfil_r]), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('histórico pelo id do HubSpot', pg_temp.ct('9200', '{}', array[perfil_r]), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('histórico pelo e-mail', pg_temp.ct('501', array['hist.bloq@exemplo.test'], array[perfil_r]), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('histórico pelo perfil', pg_temp.ct('501', array['r.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-hist']), pg_temp.ct('501', array['r.par@exemplo.test']), pg_temp.ct('502', '{}', array[perfil_r])),
    ('não quero numa inscrição', pg_temp.ct('501', array['nao.quero@exemplo.test'], array[perfil_r]), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test'])),
    ('LinkedIn que não é perfil', pg_temp.ct('501', '{}', array[perfil_r, 'https://www.linkedin.com/company/sentinela']), pg_temp.ct('501', '{}', array[perfil_r]), pg_temp.ct('502', array['r.par@exemplo.test']))
    ) v(tipo, cb, livre, c1) loop
    -- os controles: o c1 sozinho pode (o banco só enxerga a chamada), e os dois cadastros sem o motivo também
    perform pg_temp.ok('d2', pg_temp.um(r.c1) = jsonb_build_object('id', '502', 'situacao', 'pode', 'pessoa', pessoa_r), r.tipo || ', o c1 sozinho: ' || pg_temp.um(r.c1)::text);
    j := pg_temp.conf(ana, q, jsonb_build_array(r.livre, r.c1));
    perform pg_temp.ok('d2', j -> 'contatos' = jsonb_build_array(jsonb_build_object('id', '501', 'situacao', 'pode', 'pessoa', pessoa_r),
      jsonb_build_object('id', '502', 'situacao', 'pode', 'pessoa', pessoa_r)), r.tipo || ', os dois cadastros sem o motivo: ' || j::text);
    -- com o motivo: os dois saem, sem pessoa e sem contagem, em qualquer ordem
    j := pg_temp.conf(ana, q, jsonb_build_array(r.cb, r.c1));
    perform pg_temp.ok('d2', j = jsonb_build_object('casamento', '{"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}'::jsonb, 'contatos', jsonb_build_array(
      jsonb_build_object('id', r.cb ->> 'id', 'situacao', 'bloqueada'), '{"id": "502", "situacao": "bloqueada"}'::jsonb)), r.tipo || ', o outro cadastro não saiu: ' || j::text);
    perform pg_temp.ok('d2', j::text !~ 'SENTINELA', r.tipo || ', nome, cargo ou empresa na resposta: ' || j::text);
    j := pg_temp.conf(ana, q, jsonb_build_array(r.c1, r.cb));
    perform pg_temp.ok('d2', j #> '{contatos,0}' = '{"id": "502", "situacao": "bloqueada"}' and j::text !~ 'SENTINELA', r.tipo || ', com o c1 antes: ' || j::text);
  end loop;

  -- d3: basta uma pessoa em comum. O cb casa com a R e a S; saem o que casa só com a R e o que casa só com a S
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('501', array['s.par@exemplo.test'], array[perfil_r], true),
                                              pg_temp.ct('502', array['r.par@exemplo.test']), pg_temp.ct('503', '{}', array[perfil_s])));
  perform pg_temp.ok('d3', j = '{"casamento": {"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}, "contatos": [{"id": "501", "situacao": "bloqueada"}, {"id": "502", "situacao": "bloqueada"}, {"id": "503", "situacao": "bloqueada"}]}',
    'o bloqueado casa com duas pessoas: ' || j::text);
  perform pg_temp.ok('d3', pg_temp.um(pg_temp.ct('503', '{}', array[perfil_s])) = jsonb_build_object('id', '503', 'situacao', 'pode', 'pessoa', pessoa_s), 'a S sozinha tinha de poder');
  -- o cb bloqueado pela pessoa (motivo 1, a L tem opt-out) casa também com a K: saem os contatos que casam com a K
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('44', array['l.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']),
                                              pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k']),
                                              pg_temp.ct('27', '{}', array['https://www.linkedin.com/in/sentinela-k'])));
  perform pg_temp.ok('d3', j = '{"casamento": {"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}, "contatos": [{"id": "44", "situacao": "bloqueada"}, {"id": "26", "situacao": "bloqueada"}, {"id": "27", "situacao": "bloqueada"}]}',
    'o bloqueado pela L casa também com a K: ' || j::text);

  -- d4: um nível só, e quem não divide pessoa com o bloqueado fica. O 501 casa com a R; o 502, com a R e a S (sai); o
  -- 503 só com a S (fica: a pessoa em comum é com o 502, que saiu pelo motivo 7); o 504 é a C e o 505 não é ninguém
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('501', '{}', array[perfil_r], true), pg_temp.ct('502', array['r.par@exemplo.test'], array[perfil_s]),
                                              pg_temp.ct('503', array['s.par@exemplo.test']), pg_temp.ct('504', array['c.par@exemplo.test']), pg_temp.ct('505', array['ninguem@exemplo.test'])));
  perform pg_temp.ok('d4', j #> '{contatos,0}' = '{"id": "501", "situacao": "bloqueada"}' and j #> '{contatos,1}' = '{"id": "502", "situacao": "bloqueada"}', 'o que casa com a R e a S não saiu: ' || j::text);
  perform pg_temp.ok('d4', j #> '{contatos,2}' = jsonb_build_object('id', '503', 'situacao', 'pode', 'pessoa', pessoa_s), 'o segundo nível saiu: ' || j::text);
  perform pg_temp.ok('d4', j #>> '{contatos,3,situacao}' = 'pode' and j #>> '{contatos,3,pessoa,nome}' = 'SENTINELA C' and j #>> '{contatos,4,situacao}' = 'sem_par', 'outra pessoa saiu junto: ' || j::text);
  -- as contagens: por e-mail, o 503 e o 504; sem par, o 505; o 502 casa com duas pessoas, mas saiu e não conta
  perform pg_temp.ok('d4', j -> 'casamento' = '{"por_hubspot_id": 0, "por_email": 2, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 1, "mais_de_uma_pessoa": 0}', 'contagens: ' || (j -> 'casamento')::text);
end $$;

-- d5: a chave em comum que não é de ninguém do banco. O cb não casa com pessoa nenhuma: o que liga os cadastros é só o
-- e-mail fora.comum ou o perfil sentinela-fora, escrito de um jeito em cada um. O c1 é também a R, por outra chave; o c2
-- não é ninguém
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; r record;
  zero jsonb := '{"por_hubspot_id": 0, "por_email": 0, "por_linkedin": 0, "por_email_e_linkedin": 0, "sem_par": 0, "mais_de_uma_pessoa": 0}';
  pf text[] := array['https://www.linkedin.com/in/sentinela-fora']; pf2 text[] := array['https://br.linkedin.com/in/Sentinela-Fora/?x=1'];
  em text[] := array['fora.comum@exemplo.test']; em2 text[] := array['Fora Inventada <Fora.Comum@Exemplo.test>'];
  c1p jsonb := pg_temp.ct('602', array['r.par@exemplo.test'], pf2); c2p jsonb := pg_temp.ct('603', '{}', pf2);
  c1e jsonb := pg_temp.ct('602', em2, array['https://www.linkedin.com/in/sentinela-r']); c2e jsonb := pg_temp.ct('603', em2);
begin
  for r in select * from (values
    ('sinal, pelo perfil', pg_temp.ct('601', '{}', pf, true), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('sinal, pelo e-mail', pg_temp.ct('601', em, '{}', true), pg_temp.ct('601', em), c1e, c2e),
    ('sinal, pelo perfil dobrado', pg_temp.ct('601', '{}', array[pg_temp.dob('http://www.linkedin.com/in/sentinela-fora')], true), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('lápide da versão 1', pg_temp.ct('601', array['apagada@exemplo.test'], pf), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('lápide da versão 0', pg_temp.ct('601', array['antiga@exemplo.test'], pf), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('histórico pelo id do HubSpot', pg_temp.ct('9200', '{}', pf), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('histórico pelo e-mail', pg_temp.ct('601', array['hist.bloq@exemplo.test'], pf), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('histórico pelo perfil', pg_temp.ct('601', em, array['https://www.linkedin.com/in/sentinela-hist']), pg_temp.ct('601', em), c1e, c2e),
    ('não quero numa inscrição', pg_temp.ct('601', array['nao.quero@exemplo.test'], pf), pg_temp.ct('601', '{}', pf), c1p, c2p),
    ('LinkedIn que não é perfil', pg_temp.ct('601', em, array['https://www.linkedin.com/company/sentinela']), pg_temp.ct('601', em), c1e, c2e)) v(tipo, cb, livre, c1, c2) loop
    -- o controle: os três sem o motivo. O c1 é a R, os outros não são ninguém
    j := pg_temp.conf(ana, q, jsonb_build_array(r.livre, r.c1, r.c2));
    perform pg_temp.ok('d5', (select array_agg(x ->> 'situacao' order by n) from jsonb_array_elements(j -> 'contatos') with ordinality t(x, n)) = array['sem_par', 'pode', 'sem_par']
      and j #>> '{contatos,1,pessoa,nome}' = 'SENTINELA R', r.tipo || ', sem o motivo: ' || j::text);
    -- com o motivo, saem os três, em qualquer ordem, sem nome e sem contagem
    j := pg_temp.conf(ana, q, jsonb_build_array(r.cb, r.c1, r.c2));
    perform pg_temp.ok('d5', j = jsonb_build_object('casamento', zero, 'contatos', jsonb_build_array(jsonb_build_object('id', r.cb ->> 'id', 'situacao', 'bloqueada'),
      '{"id": "602", "situacao": "bloqueada"}'::jsonb, '{"id": "603", "situacao": "bloqueada"}'::jsonb)), r.tipo || ': ' || j::text);
    j := pg_temp.conf(ana, q, jsonb_build_array(r.c2, r.c1, r.cb));
    perform pg_temp.ok('d5', j -> 'casamento' = zero and j::text !~ 'SENTINELA', r.tipo || ', com o bloqueado por último: ' || j::text);
  end loop;

  -- um nível só, como no d4. O 612 sai pela chave que divide com o 611. O 613 divide com o 612 a pessoa R, e o 614, outra
  -- chave: ficam. O 615 não divide nada
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('611', '{}', pf, true), pg_temp.ct('612', array['r.par@exemplo.test', 'fora.dois@exemplo.test'], pf),
    pg_temp.ct('613', '{}', array['https://www.linkedin.com/in/sentinela-r']), pg_temp.ct('614', array['fora.dois@exemplo.test']), pg_temp.ct('615', array['c.par@exemplo.test'])));
  perform pg_temp.ok('d5', (select array_agg(x ->> 'situacao' order by n) from jsonb_array_elements(j -> 'contatos') with ordinality t(x, n)) = array['bloqueada', 'bloqueada', 'pode', 'sem_par', 'pode'], 'um nível só: ' || j::text);
  -- duas pessoas diferentes, as duas com o endereço dobrado: o começo igual não é chave em comum
  j := pg_temp.conf(ana, q, jsonb_build_array(pg_temp.ct('616', '{}', array[pg_temp.dob('http://www.linkedin.com/in/sentinela-uma')], true),
    pg_temp.ct('617', array['c.par@exemplo.test'], array[pg_temp.dob('http://www.linkedin.com/in/sentinela-outra')])));
  perform pg_temp.ok('d5', j #>> '{contatos,0,situacao}' = 'bloqueada' and j #>> '{contatos,1,pessoa,nome}' = 'SENTINELA C', 'dois dobrados de pessoas diferentes: ' || j::text);
end $$;

-- n1: não interferência. O contato bloqueado, de cada tipo, no meio da lista: quem não divide pessoa com ele sai igual,
-- byte a byte. O resto casa com A, C, ninguém e J mais B; os bloqueados, com F, G, H, I, L mais K, R, R mais S ou
-- ninguém: nenhuma pessoa em comum. Quem divide pessoa com o bloqueado está no d2 e no d3
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); com jsonb; sem jsonb; r record;
  resto jsonb := jsonb_build_array(pg_temp.ct('9001'), pg_temp.ct('21', array['c.par@exemplo.test']), pg_temp.ct('24', array['ninguem@exemplo.test']),
                                   pg_temp.ct('26', array['j.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-b']));
begin
  sem := pg_temp.conf(ana, q, resto);
  for r in select * from (values
    ('opt-out', pg_temp.ct('40', '{}', array['https://www.linkedin.com/in/sentinela-f'])), ('exclusão marcada', pg_temp.ct('41', '{}', array['https://www.linkedin.com/in/sentinela-g'])),
    ('não quero', pg_temp.ct('42', '{}', array['https://www.linkedin.com/in/sentinela-h'])), ('histórico pela pessoa', pg_temp.ct('43', '{}', array['https://www.linkedin.com/in/sentinela-i'])),
    ('duas pessoas, uma bloqueada', pg_temp.ct('44', array['l.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-k'])),
    ('lápide', pg_temp.ct('80', array['apagada@exemplo.test'])), ('lápide antiga', pg_temp.ct('85', array['antiga@exemplo.test'])),
    ('histórico sem pessoa', pg_temp.ct('50', array['hist.bloq@exemplo.test'])), ('não quero sem pessoa', pg_temp.ct('60', array['nao.quero@exemplo.test'])),
    ('não é perfil', pg_temp.ct('70', '{}', array['https://www.linkedin.com/company/sentinela'])),
    ('sinal do HubSpot', pg_temp.ct('45', '{}', array['https://www.linkedin.com/in/sentinela-r'], true)), ('sinal do HubSpot, sem pessoa', pg_temp.ct('46', '{}', '{}', true)),
    ('sinal do HubSpot, duas pessoas', pg_temp.ct('47', array['s.par@exemplo.test'], array['https://www.linkedin.com/in/sentinela-r'], true))) v(tipo, b) loop
    com := pg_temp.conf(ana, q, (resto -> 0) || jsonb_build_array(resto -> 1, r.b, resto -> 2, resto -> 3));
    perform pg_temp.ok('n1', com #> '{contatos,2}' = jsonb_build_object('id', r.b ->> 'id', 'situacao', 'bloqueada'), r.tipo || ' não saiu bloqueado: ' || (com #> '{contatos,2}')::text);
    perform pg_temp.ok('n1', (com -> 'casamento')::text = (sem -> 'casamento')::text
      and ((com -> 'contatos') - 2)::text = (sem -> 'contatos')::text, format('%s mudou o resto: %s contra %s', r.tipo, com, sem));
  end loop;
  -- a conta do resto: A pelo id (1), C pelo e-mail (1), ninguém (1 sem par), J mais B (1 com mais de uma pessoa). O
  -- bloqueado, direto ou pelo motivo 7, não entra em contagem nenhuma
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
  perform banco_central.tem_lapide(array['email:a1@exemplo.test']);
  l2 := pg_temp.leituras();
  insert into notas values ('escala', format('%s lápides da versão 1, 300 contatos com 5 chaves: %s ms e %s leituras do segredo; a tem_lapide leu o segredo %s vezes para 1 contato', n_lapides, ms, l1 - l0, l2 - l1));
end $$;

-- l4 e l5: a escala, sobre massa inventada na ordem de grandeza das tabelas de produção, em números redondos
\if :escala
-- A massa entra sem os gatilhos: com as lápides do l3 no banco, o que barra lápide refaz o hash de cada linha para cada
-- lápide, e a montagem levava minutos. Depois dela, o índice de e-mails junta os pendentes, como o autovacuum faz em
-- produção: sem isso, cada busca relê a fila inteira de pendentes.
set local session_replication_role = replica;
insert into banco_central.empresas (chave, nome) select 'nome:massa ' || i, 'SENTINELA massa ' || i from generate_series(1, 5500) i;
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, hubspot_id)
select case when i <= 6960 then 'linkedin:massa-' || i else 'salesnav:massa-' || i end, 'SENTINELA massa ' || i, 'SENTINELA cargo',
       (select min(id) from banco_central.empresas where chave like 'nome:massa %') + i % 5500,
       case when i > 6960 then 'https://www.linkedin.com/in/massa-nav-' || i end, case when i <= 5 then (20000000 + i)::text end
from generate_series(1, 7000) i;
create temp table massa as select id, split_part(nome, ' ', 3)::int i from banco_central.pessoas where nome like 'SENTINELA massa %';
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status)
select m.id, 'email', case when k = 1 then 'massa.' || m.i else 'massa.b.' || m.i end || '@exemplo.test', 'inventada', 'verified'
from massa m, generate_series(1, 2) k where m.i <= 1000 and (k = 1 or m.i <= 200);
-- uma linha com bloqueio a cada 20. As 30 primeiras delas são de pessoas do banco: 5 estão entre os contatos
insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, emails, hubspot_id, bloqueio)
select 'apollo', 'massa-' || j,
       case when j % 20 = 0 and j <= 100 then 'linkedin:massa-' || (490 + j / 20) when j % 20 = 0 and j <= 600 then 'linkedin:massa-' || (6000 + j / 20)
            when j <= 5000 then 'linkedin:hist-' || j end,
       case when j > 11000 then '{}' when j <= 1400 then array['hist.' || j || '@exemplo.test', 'hist.b.' || j || '@exemplo.test'] else array['hist.' || j || '@exemplo.test'] end,
       case when j % 27 < 5 then (30000000 + j)::text end, case when j % 20 = 0 then 'descadastro' end
from generate_series(1, 11500) j;
insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, andamento)
select c.id, case when m.i <= 5390 then m.id end, 'linkedin:massa-inscricao-' || m.i, 'Em trabalho' from banco_central.cadencias c, massa m where c.codigo = 'C-E-UM' and m.i between 5001 and 5400;
insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse)
select x.id, now(), 'humana', case when x.n <= 6 then 'nao' else 'interessado' end
from (select id, row_number() over (order by id) n from banco_central.inscricoes where chave_contato like 'linkedin:massa-inscricao-%') x where x.n <= 130;
set local session_replication_role = origin;
select gin_clean_pending_list('banco_central.historico_contatos_emails') \g /dev/null
analyze banco_central.empresas; analyze banco_central.pessoas; analyze banco_central.contatos; analyze banco_central.historico_contatos;
analyze banco_central.inscricoes; analyze banco_central.respostas; analyze banco_central.lapides;

-- Os contatos: 500 pessoas com dois cadastros cada uma. O primeiro cadastro casa pelo e-mail (e os 5 primeiros também
-- pelo id); o segundo, pelo perfil. As outras chaves (8 e-mails e 3 perfis) estão no histórico, sem bloqueio, e cada uma é
-- de um contato só: uma repetida ligaria pessoas diferentes. O par 481 não é de ninguém do banco e divide o perfil: o
-- primeiro cadastro tem o sinal, e os dois saem.
-- a linha n (a partir de 0) do histórico sem bloqueio: pula os múltiplos de 20
create function pg_temp.livre(n bigint) returns bigint language sql as $$ select 20 * (n / 19) + n % 19 + 1 $$;
create temp table escala as
select i, p, i <= 500 primeiro, i <= 500 and (p % 10 = 0 or p = 481) sinal, p between 481 and 489 sem_pessoa from (select i, (i - 1) % 500 + 1 p from generate_series(1, 1000) i) x;
create temp table escala_pedido as
select jsonb_agg(pg_temp.ct((20000000 + e.i)::text,
    array[case when e.primeiro and not e.sem_pessoa then 'massa.' || e.p else 'so.hubspot.' || e.i end || '@exemplo.test',
          case when e.i = 151 then 'apagada@exemplo.test' else 'extra.' || e.i || '@exemplo.test' end]
      || (select array_agg('hist.' || pg_temp.livre((e.i - 1) * 8 + k - 1) || '@exemplo.test') from generate_series(1, 8) k),
    array['https://www.linkedin.com/in/' || case when e.p = 481 then 'so-hubspot-481' when e.primeiro or e.sem_pessoa then 'so-hubspot-' || e.i else 'massa-' || e.p end]
      || (select array_agg('https://www.linkedin.com/in/hist-' || pg_temp.livre((e.i - 1) * 3 + k - 1)) from generate_series(1, 3) k),
    e.sinal) order by e.i) c from escala e;
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; q bigint := (select q from aberta); j jsonb; t0 timestamptz; ms numeric; erradas text;
begin
  t0 := clock_timestamp();
  j := pg_temp.conf(ana, q, (select c from escala_pedido));
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  perform pg_temp.ok('l4', (select count(*) = count(distinct x.v) + 1 from escala_pedido s, jsonb_array_elements(s.c) e(um), jsonb_array_elements_text(e.um -> 'emails' || (e.um -> 'linkedin')) x(v)), 'a massa repete chave entre contatos além do par 481');
  perform pg_temp.ok('l4', (select count(*) from escala_pedido s, jsonb_array_elements(s.c) e(um), jsonb_array_elements_text(e.um -> 'emails') x(v) join banco_central.historico_contatos h on h.emails @> array[x.v]) = 8000
    and (select count(*) from escala_pedido s, jsonb_array_elements(s.c) e(um), jsonb_array_elements_text(e.um -> 'linkedin') x(v) join banco_central.historico_contatos h on h.chave_linkedin = 'linkedin:' || split_part(x.v, '/in/', 2) where h.bloqueio is null) = 3000, 'a massa não acha as chaves no histórico');
  -- bloqueados: 51 com o sinal, os 5 pares de quem tem bloqueio no histórico, o da lápide, e o outro cadastro de cada um
  select string_agg(format('%s: %s, esperava %s', e.i, x.c ->> 'situacao', w.s), '; ') into erradas
    from escala e
    cross join lateral (select case when e.p % 10 = 0 or e.p in (151, 481) or e.p between 491 and 495 then 'bloqueada' when e.sem_pessoa then 'sem_par' else 'pode' end s) w
    left join jsonb_array_elements(j -> 'contatos') with ordinality x(c, n) on x.n = e.i
   where x.c ->> 'id' is distinct from (20000000 + e.i)::text or x.c ->> 'situacao' is distinct from w.s
      or w.s = 'pode' and x.c #>> '{pessoa,nome}' is distinct from 'SENTINELA massa ' || e.p;
  perform pg_temp.ok('l4', jsonb_array_length(j -> 'contatos') = 1000 and erradas is null, 'contatos errados: ' || coalesce(erradas, 'faltou contato'));
  perform pg_temp.ok('l4', j -> 'casamento' = '{"por_hubspot_id": 5, "por_email": 430, "por_linkedin": 435, "por_email_e_linkedin": 0, "sem_par": 16, "mais_de_uma_pessoa": 0}', 'contagens: ' || (j -> 'casamento')::text);
  insert into notas values ('volume de produção', format('1.000 contatos com 10 e-mails e 4 perfis, %s pessoas em pessoas_bloqueadas(): %s ms', (select count(*) from cockpit.pessoas_bloqueadas()), ms));
end $$;
-- o plano da consulta de dentro da função, na mesma chamada: sai em NOTICE, em JSON, e o ensaio_10.py o confere (l5)
load 'auto_explain';
set local auto_explain.log_level = 'notice'; set local auto_explain.log_format = 'json'; set local auto_explain.log_nested_statements = on;
set local auto_explain.log_analyze = on; set local auto_explain.log_timing = off; set local auto_explain.log_min_duration = 20;
select pg_temp.conf(:ana, (select q from aberta), (select c from escala_pedido)) is not null \g /dev/null
set local auto_explain.log_min_duration = -1;
\endif

select 'ENSAIO cockpit_10: ' || jsonb_object_agg(k, v)::text from res;
select 'NOTAS cockpit_10: ' || coalesce(jsonb_object_agg(k, v), '{}')::text from notas;
rollback;
