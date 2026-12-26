-- Ensaio das migrações saas_chat_1 (MOT-539), saas_chat_2 (MOT-543) e saas_chat_4 (MOT-212) sobre a cadeia inteira: a saas.e_membro(), a lápide e a
-- banco_central.apagar_pessoa_lgpd são as de verdade. Só dados INVENTADOS. Quem chama é o ensaio_1.py; as perguntas e
-- exclusões simultâneas, que pedem mais de uma sessão, ficam lá (casos x1 a x6), com as travas da aplicação (t1 a t9) e o dono sem superusuário (d1).
-- Numa chamada só: o raise do fim desfaz tudo e devolve o resultado de cada caso ("ok" ou "FALHOU: ...").
--
--   a1  grants das 5 tabelas e das sequências: só select para authenticated; nada para public, anon, service_role e chat_registro
--   a2  quem executa cada função nova: a lista inteira; e a configuração de cada uma, com as 4 da saas_chat_4
--   a3  anon não lê nenhuma tabela nem abre pergunta (42501)
--   a4  conta logada que não é membro lê zero linhas de tudo e não abre pergunta; controle: há linha em toda tabela
--   a5  membro lê as conversas de todos, com o autor de cada pergunta
--   a6  membro não insere, não altera e não apaga nada direto, nem chama a gravação do uso
--   a7  RLS ligada e forçada, uma regra só por tabela, e nenhuma estatística de coluna
--   b1  a pergunta grava conversa, título, autor, dia de São Paulo e reserva
--   b2  ninguém escreve na conversa de outra pessoa; quem criou continua
--   b3  o tamanho da pergunta: vazia, em branco e 4001 são recusadas; 4000 passa
--   b4  o limite, no centavo: a que chega nele passa, a seguinte dá PT429 e não grava nada; outra pessoa e outro dia não contam
--   b5  ao fechar, o custo real toma o lugar da reserva, para menos e para mais
--   b6  falha com custo zero devolve a reserva; a pergunta abandonada segue contando
--   b7  sem a linha de configuração não abre nada; limite 0 desliga
--   c1  o papel chat_registro: sem login, sem atributo, sem membro, sem acesso a nenhuma tabela, e só as duas funções
--   c2  a gravação da resposta, chamada pelo papel
--   c3  repetir não muda nada; o que fechou não reabre nem troca de situação
--   c4  a gravação recusa custo, tokens, modelo e ferramenta fora do formato, sem devolver a linha no erro
--   c5  a chave da pergunta: sem ela, ou com a errada, o papel não grava nada, e a tabela só guarda o hash
--   l1  a exclusão mascara toda mensagem que cita a pessoa, por nome, e-mail, perfil, telefone e ligação
--   l2  depois da exclusão, nenhuma linha das 5 tabelas traz o nome, o e-mail, o perfil ou o telefone dela
--   l3  o que não cita a pessoa ficam como estava, e os títulos que citam saem
--   l4  nome igual ao de outra pessoa: mascara e conta
--   l5  a exclusão devolve e audita só contagens e ids
--   l6  a pergunta em andamento durante a exclusão recebe a resposta já mascarada
--   l7  texto novo com o e-mail ou o perfil de quem foi excluído nasce mascarado
--   l9  o que não pode sair em massa nem escapar: pares de palavras, empresa, nome curto, nome antigo, telefone, nome longo
--   l10 o registro juntado com cargo ou empresa no lugar do nome não apaga conversa de outra pessoa, e o nome de verdade de um
--       registro juntado, em partes, vai para revisão, com a resposta de cada pergunta
--   l11 corrigir o nome antes de excluir protege a conversa de outra pessoa, e a continuação de uma citação nunca some sem aviso
--   l8  a normalização: acento, letra estilizada, caractere invisível, %, e as palavras do nome
create function pg_temp.sou(p uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', case when p is null then '' else jsonb_build_object('sub', p)::text end, true);
  if p is not null then perform set_config('role', 'authenticated', true); end if;
end $$;
create function pg_temp.dono() returns void language plpgsql as $$ begin perform set_config('role', 'none', true); end $$;
create temp table chaves (pergunta bigint, chave uuid);
-- "id, 'chave'", para montar a chamada de gravação
create function pg_temp.pk(p bigint) returns text language sql as $$ select format('%s, %L', p, (select chave from chaves where pergunta = p)) $$;
create function pg_temp.perg(p uuid, c bigint, t text) returns bigint language plpgsql as $$
declare j jsonb;
begin perform pg_temp.sou(p); j := saas.chat_abrir_pergunta(c, t); perform pg_temp.dono();
  insert into chaves values ((j ->> 'pergunta')::bigint, (j ->> 'chave')::uuid); return (j ->> 'pergunta')::bigint; end $$;
create function pg_temp.resp(p bigint, t text, pes bigint[] default '{}', custo numeric default 0.01) returns bigint language plpgsql as $$
declare r bigint; v uuid := (select chave from chaves where pergunta = p);
begin
  perform pg_temp.dono(); perform set_config('role', 'chat_registro', true);
  r := saas_chat.chat_gravar_resposta(p, v, t, pes, '[{"nome":"fila_do_dia","duracao_ms":12,"ok":true}]', 10, 20, 30, 40, custo, 'claude-sonnet-5-5', 'end_turn');
  perform pg_temp.dono(); return r;
end $$;
create function pg_temp.conv(p bigint) returns bigint language sql as $$ select conversa_id from saas.chat_mensagens where id = p $$;
create function pg_temp.txt(p bigint) returns text language sql as $$ select texto from saas.chat_mensagens where id = p $$;
-- o código do erro de um comando rodado como p (nulo = sem erro)
create function pg_temp.erro(p uuid, papel text, q text) returns text language plpgsql as $$
begin
  perform pg_temp.sou(p);
  if papel is not null then perform set_config('role', papel, true); end if;
  execute q;
  perform pg_temp.dono();
  return null;
exception when others then
  perform pg_temp.dono();
  return sqlstate;
end $$;

-- a mensagem do erro de um comando rodado pelo chat_registro (nulo = sem erro)
create function pg_temp.msg(q text) returns text language plpgsql as $$
begin
  perform pg_temp.dono(); perform set_config('role', 'chat_registro', true);
  execute q;
  perform pg_temp.dono();
  return null;
exception when others then
  perform pg_temp.dono();
  return sqlerrm;
end $$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  m1 uuid := '00000000-0000-4000-8000-00000000c001';
  m2 uuid := '00000000-0000-4000-8000-00000000c002';
  fora uuid := '00000000-0000-4000-8000-00000000c003';
  tabelas text[] := array['chat_config', 'chat_conversas', 'chat_mensagens', 'chat_mensagem_pessoas', 'chat_uso'];
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  removido text := '[removido por pedido de exclusão]';
  t text; e text; s text; n int; n2 int; q bigint; q2 bigint; a bigint; c bigint; j jsonb; antes jsonb;
  fulana bigint; dobro bigint; dobro2 bigint; conferir bigint[] := '{}'; homonima bigint; outra bigint; emp bigint;
  saem bigint[]; ficam bigint[]; aberta bigint; tardia bigint; x bigint; titulos_fora bigint[];
  nomes text[]; junt text[]; antigos text[]; falas text[]; empresa text; fones text[]; sai boolean; rever boolean; zul bigint; junta bigint; k uuid;
begin
  insert into auth.users (id, email, email_confirmed_at) values
    (m1, 'Qualifica.Um@motim.cc', now()), (m2, 'qualifica.dois@motim.cc', now()), (fora, 'alguem@gmail.com', now());
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
  select gen_random_uuid(), u.id, 'google', u.id::text,
         jsonb_build_object('email', u.email, 'email_verified', true)
         || case when u.id = fora then '{}'::jsonb else '{"custom_claims":{"hd":"motim.cc"}}'::jsonb end, now()
    from auth.users u where u.id in (m1, m2, fora);

  -- a1 ----------------------------------------------------------------------------------------------------------------
  begin
    select string_agg(format('%s:%s:%s', o.relname, coalesce(g.rolname, 'public'), ac.privilege_type), ', ') into e
      from pg_class o cross join lateral aclexplode(coalesce(o.relacl, acldefault(case o.relkind when 'S' then 's' else 'r' end::"char", o.relowner))) ac
      left join pg_roles g on g.oid = ac.grantee
     where o.relnamespace = 'saas'::regnamespace and o.relname like 'chat\_%' and o.relkind in ('r', 'S') and ac.grantee <> o.relowner
       and not (o.relkind = 'r' and g.rolname = 'authenticated' and ac.privilege_type = 'SELECT');
    assert e is null, e;
    foreach t in array tabelas loop
      assert has_table_privilege('authenticated', 'saas.' || t, 'select'), 'authenticated sem select em ' || t;
    end loop;
    assert (select count(*) from pg_attribute where attrelid in (select oid from pg_class where relnamespace = 'saas'::regnamespace and relname like 'chat\_%') and attacl is not null) = 0, 'grant de coluna';
    r := r || '{"a1":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a1', 'FALHOU: ' || sqlerrm); end;

  -- a2 ----------------------------------------------------------------------------------------------------------------
  begin
    select string_agg(format('%s:%s', f.proname, coalesce(g.rolname, 'public')), ' ' order by f.proname, g.rolname) into s
      from pg_proc f cross join lateral aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) ac
      left join pg_roles g on g.oid = ac.grantee
     where (f.pronamespace = 'saas_chat'::regnamespace or (f.pronamespace = 'saas'::regnamespace and f.proname like 'chat\_%')
            or f.oid = 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure) and ac.grantee <> f.proowner;
    assert s = 'chat_abrir_pergunta:authenticated chat_gravar_falha:chat_registro chat_gravar_resposta:chat_registro', s;
    assert not exists (select 1 from pg_namespace ns, aclexplode(ns.nspacl) ac left join pg_roles g on g.oid = ac.grantee
                        where ns.nspname = 'saas_chat' and ac.grantee <> ns.nspowner and coalesce(g.rolname, 'public') || ac.privilege_type <> 'chat_registroUSAGE'), 'uso do esquema';
    assert not exists (select 1 from pg_proc f where (f.pronamespace = 'saas_chat'::regnamespace or f.oid = 'saas.chat_abrir_pergunta(bigint,text)'::regprocedure)
                        and f.proname not in ('chat_gravar_resposta', 'chat_gravar_falha', 'fechar_uso', 'texto_removido')
                        and not coalesce(f.proconfig @> array['search_path=""'], false)), 'search_path';
    assert (select count(*) from pg_proc f where f.proconfig = array['search_path=pg_catalog, pg_temp']
              and f.pronamespace = 'saas_chat'::regnamespace and f.proname in ('chat_gravar_resposta', 'chat_gravar_falha', 'fechar_uso', 'texto_removido')) = 4,
           'search_path das 4';
    assert (select f.proconfig @> array['lock_timeout=10s'] from pg_proc f where f.oid = 'saas_chat.mascarar_pessoa(bigint[],text[],text[],text[],text,text[],text[],text[])'::regprocedure), 'prazo da trava';
    r := r || '{"a2":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a2', 'FALHOU: ' || sqlerrm); end;

  -- b1 ----------------------------------------------------------------------------------------------------------------
  begin
    q := pg_temp.perg(m1, null, E'  Quem vence\n hoje na Fila?  ');
    select to_jsonb(m) || to_jsonb(cv) || to_jsonb(u) into j from saas.chat_mensagens m join saas.chat_conversas cv on cv.id = m.conversa_id join saas.chat_uso u on u.pergunta_id = m.id where m.id = q;
    assert j ->> 'titulo' = 'Quem vence hoje na Fila?' and j ->> 'texto' = E'Quem vence\n hoje na Fila?', 'texto: ' || j;
    assert j ->> 'autor' = m1::text and j ->> 'criada_por' = m1::text and j ->> 'usuario' = m1::text and j ->> 'autor_email' = 'qualifica.um@motim.cc', 'autor: ' || j;
    assert (j ->> 'dia')::date = hoje and j ->> 'situacao' = 'aberta' and (j ->> 'reserva_usd')::numeric = 0.20 and j ->> 'custo_usd' is null, 'uso: ' || j;
    assert (select limite_diario_usd = 2.00 from saas.chat_config), 'limite de US$ 2';
    -- o relógio do ensaio não anda até a hora em que UTC e São Paulo divergem: confere o fuso no texto da função
    assert position('at time zone ''America/Sao_Paulo''' in (select prosrc from pg_proc where oid = 'saas.chat_abrir_pergunta(bigint,text)'::regprocedure)) > 0, 'fuso';
    a := pg_temp.resp(q, 'Vencem 3 toques.', array[999999999]);   -- pessoa que não existe: mascarada (l6)
    assert pg_temp.txt(a) = removido, 'pessoa inexistente';
    r := r || '{"b1":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b1', 'FALHOU: ' || sqlerrm); end;

  -- b2 ----------------------------------------------------------------------------------------------------------------
  begin
    select count(*) into n from saas.chat_mensagens;
    assert pg_temp.erro(m2, null, format('select saas.chat_abrir_pergunta(%s, ''oi'')', pg_temp.conv(q))) = '42501', 'conversa de outra pessoa';
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(987654321, ''oi'')') = '42501', 'conversa inexistente';
    assert (select count(*) from saas.chat_mensagens) = n, 'gravou';
    q2 := pg_temp.perg(m1, pg_temp.conv(q), 'E amanhã?');
    assert pg_temp.conv(q2) = pg_temp.conv(q) and (select count(*) from saas.chat_conversas) = 1, 'continuar';
    r := r || '{"b2":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b2', 'FALHOU: ' || sqlerrm); end;

  -- c1 ----------------------------------------------------------------------------------------------------------------
  begin
    assert (select not (rolsuper or rolinherit or rolcreaterole or rolcreatedb or rolcanlogin or rolreplication or rolbypassrls) and rolconnlimit = 20
              from pg_roles where rolname = 'chat_registro'), 'atributos';
    assert not exists (select 1 from pg_auth_members where member = 'chat_registro'::regrole), 'é membro de outro papel';
    assert not exists (select 1 from pg_auth_members where roleid = 'chat_registro'::regrole and member in ('anon'::regrole, 'authenticated'::regrole, 'service_role'::regrole)), 'alguém de fora vira chat_registro';
    select string_agg(o.oid::regclass::text, ', ') into e from pg_class o join pg_namespace ns on ns.oid = o.relnamespace
     where ns.nspname !~ '^pg_' and ns.nspname <> 'information_schema' and o.relkind in ('r', 'v', 'm', 'p', 'f')
       and has_schema_privilege('chat_registro', ns.oid, 'usage')
       and has_table_privilege('chat_registro', o.oid, 'select, insert, update, delete, truncate, references, trigger');
    assert e is null, 'tabelas ao alcance: ' || e;
    select string_agg(f.oid::regprocedure::text, ', ' order by f.proname) into s from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
     where ns.nspname !~ '^pg_' and ns.nspname <> 'information_schema' and ns.nspname <> 'public'
       and has_schema_privilege('chat_registro', ns.oid, 'usage') and has_function_privilege('chat_registro', f.oid, 'execute');
    assert s ~ '^saas_chat\.chat_gravar_falha\([^)]*\), saas_chat\.chat_gravar_resposta\([^)]*\)$', 'funções: ' || coalesce(s, '(nenhuma)');
    foreach t in array array['select 1 from saas.chat_uso', 'select 1 from saas.chat_mensagens', 'select 1 from banco_central.pessoas', 'select 1 from auth.users',
                             'insert into saas.chat_uso (pergunta_id, usuario, dia, reserva_usd) values (1, gen_random_uuid(), now()::date, 0)',
                             'update saas.chat_config set limite_diario_usd = 100', 'select saas.chat_abrir_pergunta(null, ''oi'')', 'select saas.e_membro()',
                             'select saas_chat.mascarar_pessoa(''{}'', ''{}'', ''{}'', ''{}'', null, ''{}'', ''{}'', ''{}'')', 'create table saas_chat.t (a int)', 'create table public.t (a int)',
                             'select saas_chat.fechar_uso(1, null, ''falhou'', null, null, null, null, null, 0, null, null)'] loop
      assert pg_temp.erro(m1, 'chat_registro', t) = '42501', 'chat_registro conseguiu: ' || t;
    end loop;
    r := r || '{"c1":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('c1', 'FALHOU: ' || sqlerrm); end;

  -- a banco_central para a gravação e a exclusão --------------------------------------------------------------------------
  insert into vault.decrypted_secrets values ('motim_lapide_segredo', 'segredo só de teste') on conflict do nothing;
  insert into banco_central.empresas (chave, chave_fraca, nome, icp, porte_faixa) values ('linkedin:quitanda-chat', false, 'Quitanda Chat', 'sim', '51-200') returning id into emp;
  insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url) values ('linkedin:ftesta-9z', 'Fulana Antiga', 'CMO', emp, 'https://www.linkedin.com/in/ftesta-9z/') returning id into fulana;
  update banco_central.pessoas set nome = 'Fulána Maria Testelli, MBA' where id = fulana;
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status) values
    (fulana, 'email', 'contato.ft@quitanda-chat.com.br', 'teste', 'verified'), (fulana, 'telefone', '+55 (11) 98888-7766', 'teste', 'visto_no_perfil'),
    (fulana, 'telefone', '+55 11 3000-1122', 'teste', 'work_hq'), (fulana, 'telefone', '+55 21 97777-6655', 'teste', 'visto_no_perfil');
  update banco_central.contatos set valor = '+55 21 96666-5544' where pessoa_id = fulana and valor like '%7777%';   -- o antigo fica na auditoria
  insert into banco_central.pessoas (chave, nome, empresa_id) values ('salesnav:ACwDobro', 'F. Testelli', emp) returning id into dobro;
  insert into banco_central.pessoas (chave, nome, empresa_id) values ('salesnav:ACwDobro2', 'Beatriz Cardoso Nunes', emp) returning id into dobro2;
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status) values (dobro2, 'telefone', '+55 31 95555-4433', 'teste', 'visto_no_perfil');
  delete from banco_central.contatos where pessoa_id = dobro2;   -- só a auditoria guarda o telefone do registro juntado
  insert into banco_central.pessoas (chave, nome, linkedin_url) values ('linkedin:outra-fulana', 'Fulana Maria Testelli', 'https://www.linkedin.com/in/outra-fulana/') returning id into homonima;
  update banco_central.pessoas set nome = 'Fulána Maria Testelli, MBA' where id = homonima;
  insert into banco_central.pessoas (chave, nome) values ('linkedin:beltrano-fica', 'Beltrano Fica') returning id into outra;
  update saas.chat_config set limite_diario_usd = 100, reserva_por_pergunta_usd = 0.01;

  -- c2 ----------------------------------------------------------------------------------------------------------------
  begin
    a := pg_temp.resp(q2, 'Amanhã vence o Beltrano.', array[outra, outra, null], 0.05);
    select to_jsonb(m) into j from saas.chat_mensagens m where m.id = a;
    assert j ->> 'papel' = 'resposta' and (j ->> 'pergunta_id')::bigint = q2 and (j ->> 'conversa_id')::bigint = pg_temp.conv(q2)
           and j ->> 'autor' is null and j ->> 'texto' = 'Amanhã vence o Beltrano.' and j ->> 'mascarada_em' is null, 'mensagem: ' || j;
    assert (select array_agg(pessoa_id) from saas.chat_mensagem_pessoas where mensagem_id = a) = array[outra], 'pessoas';
    select to_jsonb(u) into j from saas.chat_uso u where u.pergunta_id = q2;
    assert j ->> 'situacao' = 'respondida' and (j ->> 'custo_usd')::numeric = 0.05 and (j ->> 'tokens_entrada')::int = 10 and (j ->> 'tokens_cache_leitura')::int = 20
           and (j ->> 'tokens_cache_escrita')::int = 30 and (j ->> 'tokens_saida')::int = 40 and j ->> 'modelo' = 'claude-sonnet-5-5' and j ->> 'stop_reason' = 'end_turn'
           and j -> 'ferramentas' = '[{"nome":"fila_do_dia","duracao_ms":12,"ok":true}]' and j ->> 'fechada_em' is not null, 'uso: ' || j;
    r := r || '{"c2":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('c2', 'FALHOU: ' || sqlerrm); end;

  -- c3 ----------------------------------------------------------------------------------------------------------------
  begin
    antes := (select jsonb_build_array(to_jsonb(u), (select count(*) from saas.chat_mensagens)) from saas.chat_uso u where u.pergunta_id = q2);
    assert pg_temp.resp(q2, 'outro texto', '{}', 0) = a, 'repetição devolve o mesmo id';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q2))) = '55000', 'falha depois da resposta';
    assert antes = (select jsonb_build_array(to_jsonb(u), (select count(*) from saas.chat_mensagens)) from saas.chat_uso u where u.pergunta_id = q2) and pg_temp.txt(a) = 'Amanhã vence o Beltrano.', 'mudou';
    q := pg_temp.perg(m1, null, 'Vai falhar');
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, ''[]'', 1, 0, 0, 0, 0.003, ''claude-sonnet-5-5'', ''refusal'')', pg_temp.pk(q))) is null, 'falha';
    assert (select situacao = 'falhou' and custo_usd = 0.003 and stop_reason = 'refusal' from saas.chat_uso where pergunta_id = q), 'uso da falha';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_resposta(%s, ''x'', null, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q))) = '55000', 'resposta depois da falha';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q))) is null
       and (select custo_usd = 0.003 from saas.chat_uso where pergunta_id = q), 'falha repetida não reescreve o custo';
    r := r || '{"c3":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('c3', 'FALHOU: ' || sqlerrm); end;

  -- c4 ----------------------------------------------------------------------------------------------------------------
  begin
    q := pg_temp.perg(m1, null, 'Formato');
    foreach t in array array['-0.01', '''NaN''', '100.01', 'null'] loop
      assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, %s, null, null)', pg_temp.pk(q), t)) = '22023', 'custo ' || t;
    end loop;
    foreach t in array array['{}', '[1]', '[{"nome":"x","duracao_ms":1}]', '[{"nome":"x","duracao_ms":1,"ok":true,"entrada":"Fulana"}]',
                             '[{"nome":"Fulana Testelli","duracao_ms":1,"ok":true}]', '[{"nome":"x","duracao_ms":"Fulana","ok":true}]', '[{"nome":"x","duracao_ms":1,"ok":"Fulana"}]'] loop
      assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, %L, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q), t)) = '22023', 'ferramentas ' || t;
    end loop;
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, ''Fulana T'', null)', pg_temp.pk(q))) = '22023', 'modelo';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, null, ''Fulana T'')', pg_temp.pk(q))) = '22023', 'stop_reason';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, -1, 0, 0, 0, 0, null, null)', pg_temp.pk(q))) = '22023', 'tokens';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(a))) = '22023', 'o id de uma resposta';
    foreach t in array array['null', '''''', ''' ''', 'repeat(''a'', 200001)', 'E''\n''', 'E''\t''', 'E'' \r\n\t \n''', 'U&''\00a0\200b\feff''', 'U&''\2003\3000''', 'U&''\3164\115f\2800\034f\fe0f\+0e0020''', 'E''\x01\x1f\u0085'''] loop
      assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_resposta(%s, %s, null, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q), t)) = '22023', 'texto ' || t;
    end loop;
    assert (select situacao = 'aberta' from saas.chat_uso where pergunta_id = q), 'segue aberta';
    assert pg_temp.txt(pg_temp.resp(q, E'\n ok\t')) = E'\n ok\t', 'o texto com espaço em volta entra como veio';
    -- o teto do custo é só contra valor absurdo: acima da maior reserva (US$ 5) o custo real entra
    x := pg_temp.perg(m1, null, 'Cara');
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 5.01, null, null)', pg_temp.pk(x))) is null, 'custo de 5,01';
    r := r || '{"c4":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('c4', 'FALHOU: ' || sqlerrm); end;

  -- c5 ----------------------------------------------------------------------------------------------------------------
  begin
    q := pg_temp.perg(m1, null, 'Com chave'); q2 := pg_temp.perg(m1, null, 'Com outra chave');
    -- nula, qualquer uma, a de outra pergunta, e as montadas com o hash que todo membro lê
    foreach t in array array['null', quote_literal(gen_random_uuid()), (select quote_literal(chave) from chaves where pergunta = q2),
        (select quote_literal(encode(substr(chave_hash, 1, 16), 'hex')) from saas.chat_uso where pergunta_id = q),
        (select quote_literal(encode(substr(chave_hash, 17, 16), 'hex')) from saas.chat_uso where pergunta_id = q)] loop
      assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, %s, null, 0, 0, 0, 0, 0, null, null)', q, t)) = '22023', 'falha com a chave ' || t;
      assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_resposta(%s, %s, ''x'', null, null, 0, 0, 0, 0, 0, null, null)', q, t)) = '22023', 'resposta com a chave ' || t;
    end loop;
    assert (select situacao = 'aberta' from saas.chat_uso where pergunta_id = q), 'fechou';
    assert not exists (select 1 from saas.chat_uso u, chaves k where position(replace(k.chave::text, '-', '') in replace(to_jsonb(u)::text, '-', '')) > 0), 'a chave está na tabela';
    assert pg_temp.txt(pg_temp.resp(q, 'Certa.')) = 'Certa.', 'a chave certa';
    -- id que não existe, chave errada na aberta e chave errada na fechada dão a mesma mensagem: o erro não conta qual é o caso
    foreach x in array array[987654321, q2, q] loop
      assert pg_temp.msg(format('select saas_chat.chat_gravar_resposta(%s, %L, ''x'', null, null, 0, 0, 0, 0, 0, null, null)', x, gen_random_uuid())) = format('chat: pergunta %s inexistente ou chave errada', x), 'mensagem de ' || x;
      assert pg_temp.msg(format('select saas_chat.chat_gravar_falha(%s, %L, null, 0, 0, 0, 0, 0, null, null)', x, gen_random_uuid())) = format('chat: pergunta %s inexistente ou chave errada', x), 'mensagem da falha de ' || x;
    end loop;
    -- sorteada (uuid v4), e não montada com o id, que é em sequência
    select count(*), count(distinct chave) into n, n2 from chaves;
    assert n >= 5 and n2 = n and not exists (select 1 from chaves where substr(chave::text, 15, 1) <> '4' or substr(chave::text, 20, 1) !~ '[89ab]'), 'chave previsível';
    r := r || '{"c5":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('c5', 'FALHOU: ' || sqlerrm); end;

  -- a3 a a7: com linha em toda tabela ------------------------------------------------------------------------------------
  begin
    foreach t in array tabelas loop
      assert pg_temp.erro(null, 'anon', 'select 1 from saas.' || t) = '42501', 'anon leu ' || t;
    end loop;
    assert pg_temp.erro(null, 'anon', 'select saas.chat_abrir_pergunta(null, ''oi'')') = '42501', 'anon abriu';
    r := r || '{"a3":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a3', 'FALHOU: ' || sqlerrm); end;
  begin
    foreach t in array tabelas loop
      execute 'select count(*) from saas.' || t into n; assert n > 0, 'sem linha em ' || t;
      perform pg_temp.sou(fora); execute 'select count(*) from saas.' || t into n2; perform pg_temp.dono();
      assert n2 = 0, format('não membro leu %s de %s', n2, t);
      perform pg_temp.sou(m2); execute 'select count(*) from saas.' || t into n2; perform pg_temp.dono();
      assert n2 = n, format('membro leu %s de %s em %s', n2, n, t);
    end loop;
    select count(*) into n from saas.chat_mensagens;
    assert pg_temp.erro(fora, null, 'select saas.chat_abrir_pergunta(null, ''oi'')') = '42501', 'não membro abriu';
    perform set_config('request.jwt.claims', '', true);
    assert pg_temp.erro(null, 'authenticated', 'select saas.chat_abrir_pergunta(null, ''oi'')') = '42501', 'sem sub no JWT abriu';
    assert (select count(*) from saas.chat_mensagens) = n, 'gravou';
    r := r || '{"a4":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a4', 'FALHOU: ' || sqlerrm); end;
  begin
    perform pg_temp.sou(m2);
    assert (select count(*) from saas.chat_mensagens where papel = 'pergunta' and autor_email = 'qualifica.um@motim.cc' and autor = m1) >= 3, 'as conversas do outro';
    perform pg_temp.dono();
    r := r || '{"a5":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a5', 'FALHOU: ' || sqlerrm); end;
  begin
    foreach t in array array[
      'insert into saas.chat_config default values', 'update saas.chat_config set limite_diario_usd = 100', 'delete from saas.chat_config',
      'insert into saas.chat_conversas (criada_por, titulo) values (auth.uid(), ''x'')', 'update saas.chat_conversas set titulo = ''x''', 'delete from saas.chat_conversas',
      'insert into saas.chat_mensagens (conversa_id, papel, autor, autor_email, texto) select id, ''pergunta'', auth.uid(), ''x'', ''x'' from saas.chat_conversas limit 1',
      'update saas.chat_mensagens set texto = ''x''', 'delete from saas.chat_mensagens',
      'insert into saas.chat_mensagem_pessoas values (1, 1)', 'update saas.chat_mensagem_pessoas set pessoa_id = 1', 'delete from saas.chat_mensagem_pessoas',
      'insert into saas.chat_uso (pergunta_id, usuario, dia, reserva_usd) values (1, auth.uid(), now()::date, 0)',
      'update saas.chat_uso set custo_usd = 0', 'delete from saas.chat_uso', 'truncate saas.chat_uso',
      'select saas_chat.chat_gravar_falha(1, null, null, 0, 0, 0, 0, 0, null, null)', 'select saas_chat.chat_gravar_resposta(1, null, ''x'', null, null, 0, 0, 0, 0, 0, null, null)',
      'select saas_chat.fechar_uso(1, null, ''falhou'', null, 0, 0, 0, 0, 0, null, null)'] loop
      assert pg_temp.erro(m1, null, t) = '42501', 'membro conseguiu: ' || t;
    end loop;
    -- o set role confere quem abriu a sessão (aqui, o superusuário do ensaio); por isso a pergunta é ao catálogo
    assert not pg_has_role('authenticated', 'chat_registro', 'member') and not pg_has_role('anon', 'chat_registro', 'member'), 'vira chat_registro';
    r := r || '{"a6":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a6', 'FALHOU: ' || sqlerrm); end;
  begin
    assert (select count(*) from pg_class where relnamespace = 'saas'::regnamespace and relname = any (tabelas) and relrowsecurity and relforcerowsecurity) = 5, 'RLS';
    assert (select count(*) = 5 and bool_and(cmd = 'SELECT' and roles = '{authenticated}' and permissive = 'PERMISSIVE' and qual ~ 'e_membro') from pg_policies where schemaname = 'saas' and tablename = any (tabelas)), 'regras';
    assert not exists (select 1 from pg_attribute where attrelid in (select oid from pg_class where relnamespace = 'saas'::regnamespace and relname = any (tabelas)) and attnum > 0 and attstattarget is distinct from 0), 'estatística';
    r := r || '{"a7":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('a7', 'FALHOU: ' || sqlerrm); end;

  -- b3 ----------------------------------------------------------------------------------------------------------------
  begin
    assert pg_temp.erro(m1, null, 'select saas.chat_abrir_pergunta(null, null)') = '22023' and pg_temp.erro(m1, null, 'select saas.chat_abrir_pergunta(null, '''')') = '22023'
       and pg_temp.erro(m1, null, E'select saas.chat_abrir_pergunta(null, e'' \\n\\t '')') = '22023' and pg_temp.erro(m1, null, 'select saas.chat_abrir_pergunta(null, repeat(''a'', 4001))') = '22023', 'recusas';
    q := pg_temp.perg(m1, null, repeat('a', 4000));
    assert length(pg_temp.txt(q)) = 4000 and (select length(titulo) = 80 from saas.chat_conversas where id = pg_temp.conv(q)), '4000 passa, com título de 80';
    r := r || '{"b3":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b3', 'FALHOU: ' || sqlerrm); end;

  -- b4 a b7: o limite, com a conta m2, que ainda não perguntou nada -------------------------------------------------------
  begin
    update saas.chat_config set limite_diario_usd = 0.60, reserva_por_pergunta_usd = 0.20;
    q := pg_temp.perg(m2, null, 'um'); q2 := pg_temp.perg(m2, null, 'dois'); x := pg_temp.perg(m2, null, 'três');
    select count(*) into n from saas.chat_mensagens; select count(*) into n2 from saas.chat_conversas;
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''quatro'')') = 'PT429', 'a quarta passou';
    assert (select count(*) from saas.chat_mensagens) = n and (select count(*) from saas.chat_conversas) = n2 and (select count(*) from saas.chat_uso where usuario = m2) = 3, 'a recusada gravou';
    -- o gasto de ontem e o de amanhã não contam
    update saas.chat_uso set dia = hoje - 1 where pergunta_id = q; update saas.chat_uso set dia = hoje + 1 where pergunta_id = q2;
    perform pg_temp.perg(m2, null, 'cinco'); perform pg_temp.perg(m2, null, 'seis');
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''sete'')') = 'PT429', 'três de hoje';
    -- o limite é por pessoa: o gasto da outra não entra (a m1 tem o próprio)
    delete from saas.chat_uso where usuario = m1 and dia = hoje;
    assert pg_temp.perg(m1, null, 'da outra pessoa') is not null, 'por pessoa';
    r := r || '{"b4":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b4', 'FALHOU: ' || sqlerrm); end;
  begin
    delete from saas.chat_uso where usuario = m2;
    update saas.chat_config set limite_diario_usd = 0.61;
    q := pg_temp.perg(m2, null, 'um'); q2 := pg_temp.perg(m2, null, 'dois'); x := pg_temp.perg(m2, null, 'três');
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''quatro'')') = 'PT429', 'três reservas';
    perform pg_temp.resp(q, 'barata', '{}', 0.01);
    q := pg_temp.perg(m2, null, 'quatro, no que sobrou');   -- 0,01 + 3 x 0,20
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''cinco'')') = 'PT429', 'com 0,61';
    perform pg_temp.resp(q2, 'cara', '{}', 0.55);           -- acima da reserva: vale o real
    perform pg_temp.resp(x, 'x', '{}', 0); perform pg_temp.resp(q, 'x', '{}', 0);
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''seis'')') = 'PT429', 'a cara contou só a reserva';
    update saas.chat_config set limite_diario_usd = 0.80;
    perform pg_temp.sou(m2); j := saas.chat_abrir_pergunta(null, 'sete'); perform pg_temp.dono();
    assert (j ->> 'reserva_usd')::numeric = 0.20 and (j ->> 'gasto_hoje_usd')::numeric = 0.56 and (j ->> 'limite_usd')::numeric = 0.80, 'devolução: ' || j;
    r := r || '{"b5":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b5', 'FALHOU: ' || sqlerrm); end;
  begin
    delete from saas.chat_uso where usuario = m2;
    update saas.chat_config set limite_diario_usd = 0.60;
    q := pg_temp.perg(m2, null, 'um'); q2 := pg_temp.perg(m2, null, 'dois'); x := pg_temp.perg(m2, null, 'três');
    update saas.chat_uso set aberta_em = now() - interval '9 hours' where usuario = m2;
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''quatro'')') = 'PT429', 'a abandonada deixou de contar';
    assert pg_temp.erro(null, 'chat_registro', format('select saas_chat.chat_gravar_falha(%s, null, 0, 0, 0, 0, 0, null, null)', pg_temp.pk(q))) is null, 'falha com zero';
    assert pg_temp.perg(m2, null, 'quatro') is not null, 'a falha com custo zero devolve a reserva';
    r := r || '{"b6":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b6', 'FALHOU: ' || sqlerrm); end;
  begin
    delete from saas.chat_uso where usuario = m2;
    update saas.chat_config set limite_diario_usd = 0;
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''oi'')') = 'PT429', 'limite 0';
    delete from saas.chat_config;
    assert pg_temp.erro(m2, null, 'select saas.chat_abrir_pergunta(null, ''oi'')') = '55000', 'sem configuração';
    insert into saas.chat_config (limite_diario_usd, reserva_por_pergunta_usd) values (100, 0.01);
    r := r || '{"b7":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('b7', 'FALHOU: ' || sqlerrm); end;

  -- l1 a l6: a exclusão --------------------------------------------------------------------------------------------------
  begin
    truncate saas.chat_conversas cascade;
    -- cada mensagem na sua conversa, para cada jeito de citar morrer sozinho; a resposta de cada uma não traz o nome
    saem := '{}'; ficam := '{}'; titulos_fora := '{}';
    foreach t in array array[
      'O que a FULANA MARIA TESTELLI respondeu?',           -- o nome inteiro, sem acento e em maiúsculas
      'e a fulana testelli',                                -- primeiro e último
      'Ful' || U&'\200B' || 'ána  Maria já respondeu?',      -- primeiro e o do meio, com caractere invisível
      'Testelli, Fulana: qual o cargo?',                    -- invertido
      'a Fulana antiga respondeu?',                         -- o nome que ela tinha antes
      'a Fulana da Quitanda Chat respondeu?',               -- primeiro nome e empresa
      'na Quitanda Chat, quem é a Fulana?',                 -- empresa e primeiro nome
      'manda para CONTATO.FT@quitanda-chat.com.br.',        -- e-mail, com ponto no fim
      'veja https://www.linkedin.com/in/ftesta-9z.',        -- perfil, com ponto no fim
      'o perfil ftesta-9z é dela?',                         -- perfil sem o endereço
      'liga no 11 98888.7766',                              -- telefone com outra grafia
      'liga no 5511988887766',                              -- telefone só com dígitos
      'liga no (21) 97777-6655',                            -- o telefone que ela tinha antes
      'liga no (31) 95555-4433',                            -- o telefone do registro juntado
      'a Beatriz Cardoso Nunes respondeu?',                 -- o nome do registro juntado, inteiro
      'a Maria Testelli topou?',                            -- o segundo nome e o sobrenome
      'reunião com #FulanaTestelli amanhã',                 -- colado
      'o Sr. Testelli da Quitanda Chat respondeu?'] loop    -- sobrenome e empresa
      q := pg_temp.perg(m1, null, t); a := pg_temp.resp(q, 'Respondeu ontem, com interesse.');
      saem := saem || q || a; titulos_fora := titulos_fora || pg_temp.conv(q);
    end loop;
    -- pela ligação da ferramenta, sem nome no texto: a resposta sai; a pergunta neutra e o título ficam
    q := pg_temp.perg(m1, null, 'Quem vence hoje?'); a := pg_temp.resp(q, 'Uma pessoa de marketing, CMO.', array[outra, fulana]);
    saem := saem || a; ficam := ficam || q; c := pg_temp.conv(q);
    -- na mesma conversa, só o primeiro nome ou só o sobrenome
    q := pg_temp.perg(m1, c, 'E a Fulana, respondeu?'); saem := saem || q || pg_temp.resp(q, 'Sim, ontem.');
    q := pg_temp.perg(m1, c, 'Qual o cargo da Testelli?'); saem := saem || q || pg_temp.resp(q, 'CMO.');
    q := pg_temp.perg(m1, c, 'E o Beltrano?'); a := pg_temp.resp(q, 'O Beltrano ainda não.', array[outra]); ficam := ficam || q || a; conferir := conferir || q || a;
    -- o seguimento sem nome e sem ferramenta: o modelo respondeu com o que já estava na conversa
    q := pg_temp.perg(m1, c, 'E onde ela se formou?'); saem := saem || pg_temp.resp(q, 'Ela se formou em Direito e mora em Moema.'); ficam := ficam || q; conferir := conferir || q;
    -- a resposta de antes da citação, sem ferramenta, fica; a da pergunta mascarada sai mesmo ligada só a outra pessoa
    q := pg_temp.perg(m1, null, 'Quantos toques tem a cadência?'); ficam := ficam || q || pg_temp.resp(q, 'São 8 toques.');
    q := pg_temp.perg(m1, pg_temp.conv(q), 'Fulana Testelli e Beltrano toparam?'); saem := saem || q || pg_temp.resp(q, 'Só o segundo.', array[outra]);
    -- a resposta traz o nome; a pergunta não
    q := pg_temp.perg(m2, null, 'Quem está atrasado?'); a := pg_temp.resp(q, '1. Beltrano Fica 2. Fulana M. Testelli (Quitanda)');
    saem := saem || a; ficam := ficam || q;
    -- o registro em dobro, que a juntar_pessoas apagou: a ligação guarda o id antigo
    q := pg_temp.perg(m2, null, 'Quem é o segundo?'); a := pg_temp.resp(q, 'É da área de marketing.', array[dobro]); saem := saem || a; ficam := ficam || q;
    perform banco_central.juntar_pessoas(fulana, dobro, 'mesma pessoa', 'teste');
    perform banco_central.juntar_pessoas(fulana, dobro2, 'mesma pessoa', 'teste');
    -- o título corta o nome no meio: sai porque a primeira pergunta saiu
    q := pg_temp.perg(m1, null, repeat('z', 74) || ' Fulana Testelli'); saem := saem || q || pg_temp.resp(q, 'Sim.'); titulos_fora := titulos_fora || pg_temp.conv(q);
    assert (select titulo from saas.chat_conversas where id = pg_temp.conv(q)) !~ 'Fulana', 'o título devia estar cortado antes do nome';
    -- o que não é dela
    foreach t in array array['Quantos toques saíram ontem?', 'E o Beltrano Fica?', 'O outra-fulana2 tem perfil?', 'Ligue 11 3000-1122, a central da Quitanda Chat',
                             'Fale com Mariana Costa da Padaria', 'contato@outra.com.br respondeu?', '98888776612 é o código'] loop
      q := pg_temp.perg(m2, null, t); ficam := ficam || q || pg_temp.resp(q, 'Resposta neutra: ' || t);
    end loop;
    -- só o primeiro nome, numa conversa que nada liga a ela: não dá para saber de quem é, vai para revisão manual
    for i in 1 .. 101 loop conferir := conferir || pg_temp.perg(m2, null, 'A Fulana respondeu?'); end loop;
    -- o nome do registro juntado em partes também vai, e a resposta de cada pergunta vai junto
    q := pg_temp.perg(m2, null, 'a Beatriz Nunes respondeu?'); conferir := conferir || q || pg_temp.resp(q, 'Sim, ontem.');
    -- em andamento no momento da exclusão
    aberta := pg_temp.perg(m2, null, 'Resuma a conversa com Fulana Testelli'); saem := saem || aberta; titulos_fora := titulos_fora || pg_temp.conv(aberta);
    x := pg_temp.perg(m2, null, 'Qual foi o último toque?');
    -- em andamento, neutra, numa conversa que já falava dela: o modelo pode ter lido o texto de antes
    q := pg_temp.perg(m2, null, 'Quem cuida do marketing?'); ficam := ficam || q; saem := saem || pg_temp.resp(q, 'A Fulana Testelli.', array[fulana]);
    tardia := pg_temp.perg(m2, pg_temp.conv(q), 'E onde trabalhou antes?'); ficam := ficam || tardia; conferir := conferir || tardia;
    antes := (select jsonb_object_agg(m.id, to_jsonb(m)) from saas.chat_mensagens m where m.id = any (ficam || conferir));

    j := banco_central.apagar_pessoa_lgpd(fulana, 'pedido por e-mail', 'teste');

    select string_agg(format('%s: %s', m.id, m.texto), ' | ') into e from saas.chat_mensagens m where m.id = any (saem) and (m.texto <> removido or m.mascarada_em is null);
    assert e is null, 'ficou: ' || e;
    r := r || '{"l1":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l1', 'FALHOU: ' || sqlerrm); end;

  begin
    -- o hash da chave e os microssegundos da hora são sorteio e às vezes trazem 95555: aqui trazem sempre, e não podem contar
    update saas.chat_uso set chave_hash = '\xbb5b6c6955555a31fd890bda', aberta_em = '2026-12-24 02:44:06.955551+00' where pergunta_id = q;
    -- pela busca crua, sem a normalização da migração; a que só tem o primeiro nome vai para revisão
    select string_agg(z.linha, ' | ') into e from (
      select to_jsonb(m)::text linha from saas.chat_mensagens m where m.id <> all (conferir) union all select to_jsonb(cv)::text from saas.chat_conversas cv where cv.id not in (select conversa_id from saas.chat_mensagens where id = any (conferir))
      union all select to_jsonb(u)::text from saas.chat_uso u union all select to_jsonb(mp)::text from saas.chat_mensagem_pessoas mp) z
     where z.linha ~* 'testelli|contato\.ft|ftesta|98888.?7766"|95555.?4433|beatriz|direito|ful[aá]na([^2]|$)';
    assert (select count(*) from saas.chat_mensagens) > 40, 'sem mensagens para conferir';
    assert e is null, 'sobrou: ' || e;
    assert not exists (select 1 from saas.chat_mensagem_pessoas where pessoa_id in (fulana, dobro)), 'ligação';
    r := r || '{"l2":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l2', 'FALHOU: ' || sqlerrm); end;

  begin
    assert cardinality(ficam) > 15 and antes = (select jsonb_object_agg(m.id, to_jsonb(m)) from saas.chat_mensagens m where m.id = any (ficam || conferir)),
      'mudou: ' || (select string_agg(m.id || ' ' || (antes -> m.id::text ->> 'texto'), ' | ') from saas.chat_mensagens m where m.id = any (ficam || conferir) and to_jsonb(m) <> antes -> m.id::text);
    select string_agg(cv.titulo, ' | ') into e from saas.chat_conversas cv where cv.id = any (titulos_fora) and cv.titulo <> removido;
    assert e is null, 'título ficou: ' || e;
    select count(*) into n from saas.chat_conversas cv where cv.titulo = removido;
    assert n = cardinality(titulos_fora), format('%s títulos removidos, esperado %s', n, cardinality(titulos_fora));
    assert exists (select 1 from saas.chat_mensagem_pessoas where pessoa_id = outra), 'a ligação de outra pessoa';
    r := r || '{"l3":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l3', 'FALHOU: ' || sqlerrm); end;

  begin
    assert (j ->> 'chat_mensagens')::int = cardinality(saem), format('%s mascaradas, esperado %s', j ->> 'chat_mensagens', cardinality(saem));
    assert (j ->> 'chat_titulos')::int = cardinality(titulos_fora), 'títulos: ' || (j ->> 'chat_titulos');
    assert (j ->> 'chat_mensagens_so_pelo_nome')::int = 15, 'só pelo nome: ' || (j ->> 'chat_mensagens_so_pelo_nome');
    assert (j ->> 'chat_pessoas_com_o_mesmo_nome')::int = 1 and exists (select 1 from banco_central.pessoas where id = homonima), 'mesmo nome: ' || (j ->> 'chat_pessoas_com_o_mesmo_nome');
    r := r || '{"l4":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l4', 'FALHOU: ' || sqlerrm); end;

  begin
    assert j -> 'citacoes_para_revisar' -> 'chat_mensagens_a_conferir' = jsonb_build_object('quantidade', cardinality(conferir), 'ids', (select jsonb_agg(z order by z) from unnest(conferir) z)), 'revisão: ' || (j -> 'citacoes_para_revisar');
    assert j::text !~* 'fulana|testelli|ftesta|contato\.ft|8888.?7766', 'a devolução tem dado';
    select a2.depois into antes from banco_central.auditoria a2 where a2.origem like 'apagar_pessoa_lgpd: %' order by a2.id desc limit 1;
    assert (antes ->> 'chat_mensagens')::int = cardinality(saem) and antes ? 'chat_titulos' and antes::text !~* 'fulana|testelli|ftesta|8888.?7766', 'auditoria: ' || antes;
    assert not exists (select 1 from banco_central.pessoas where id = fulana) and banco_central.tem_lapide(array['linkedin:ftesta-9z']), 'o resto da exclusão';
    r := r || '{"l5":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l5', 'FALHOU: ' || sqlerrm); end;

  begin
    a := pg_temp.resp(aberta, 'Fulana Testelli topou conversar.', array[outra]);
    assert pg_temp.txt(a) = removido and not exists (select 1 from saas.chat_mensagem_pessoas where mensagem_id = a), 'pergunta mascarada: ' || pg_temp.txt(a);
    a := pg_temp.resp(x, 'O da Fulana Testelli.', array[outra, fulana]);
    assert pg_temp.txt(a) = removido and (select mascarada_em is not null from saas.chat_mensagens where id = a), 'pessoa que sumiu: ' || pg_temp.txt(a);
    assert (select situacao = 'respondida' and custo_usd = 0.01 from saas.chat_uso where pergunta_id = x), 'o uso ficam';
    a := pg_temp.resp(tardia, 'Fulana Testelli foi gerente na Beta.');
    assert pg_temp.txt(a) = removido, 'conversa mascarada com a pergunta aberta: ' || pg_temp.txt(a);
    q := pg_temp.perg(m2, pg_temp.conv(tardia), 'E o que mais?'); a := pg_temp.resp(q, 'Nada mais.');
    assert pg_temp.txt(a) = 'Nada mais.', 'pergunta aberta depois da exclusão: ' || pg_temp.txt(a);
    r := r || '{"l6":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l6', 'FALHOU: ' || sqlerrm); end;

  begin
    perform pg_temp.sou(m1); j := saas.chat_abrir_pergunta(null, 'E o contato.ft@quitanda-chat.com.br?'); perform pg_temp.dono();
    k := (j ->> 'chave')::uuid; assert k is not null, 'a mascarada também devolve a chave';
    assert (j ->> 'mascarada')::boolean and pg_temp.txt((j ->> 'pergunta')::bigint) = removido and (select titulo = removido from saas.chat_conversas where id = (j ->> 'conversa')::bigint), 'pergunta: ' || j;
    q := pg_temp.perg(m1, null, 'Outra coisa'); a := pg_temp.resp(q, 'Perfil: linkedin.com/in/ftesta-9z');
    assert pg_temp.txt(a) = removido and pg_temp.txt(q) = 'Outra coisa', 'resposta: ' || pg_temp.txt(a);
    perform pg_temp.sou(m1); j := saas.chat_abrir_pergunta(null, 'E o beltrano@quitanda-chat.com.br?'); perform pg_temp.dono();
    assert not (j ->> 'mascarada')::boolean, 'controle';
    r := r || '{"l7":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l7', 'FALHOU: ' || sqlerrm); end;

  begin
    assert saas_chat.texto_norm('  Jo' || U&'a\0303' || 'o ' || U&'\+01D400' || 'N' || U&'\00AD' || 'A d''Ávila-9 ') = 'joao ana d avila 9', saas_chat.texto_norm('Jo' || U&'a\0303' || 'o ' || U&'\+01D400' || 'NA' || U&'\00AD');
    assert saas_chat.sem_pct('jo%c3%a3o-9') = 'joão-9' and saas_chat.sem_pct('100%ff') = '100%ff' and saas_chat.sem_pct('ana') = 'ana', 'sem_pct';
    assert saas_chat.palavras_do_nome('Dra. Ana de Souza Filho | CMO') = '{ana,souza}' and saas_chat.palavras_do_nome('Souza, Ana') = '{souza,ana}'
       and saas_chat.palavras_do_nome('Mariana') = '{mariana}' and saas_chat.palavras_do_nome(null) = '{}', 'palavras: ' || saas_chat.palavras_do_nome('Dra. Ana de Souza Filho | CMO')::text;
    -- perfil de uma palavra só, igual a um nome comum: só vale com o endereço; perfil com %: vale decodificado
    q := pg_temp.perg(m1, null, 'a mariana respondeu?'); q2 := pg_temp.perg(m1, null, 'linkedin.com/in/mariana respondeu?'); x := pg_temp.perg(m1, null, 'e o joão-9?');
    perform saas_chat.mascarar_pessoa('{}', '{}', '{}', '{}', null, '{}', array['mariana', 'jo%c3%a3o-9'], '{}');
    assert pg_temp.txt(q) <> removido and pg_temp.txt(q2) = removido and pg_temp.txt(x) = removido, 'perfil de uma palavra';
    -- sem nada para procurar, nada sai (o telefone 123 é curto demais para valer)
    perform pg_temp.perg(m1, null, 'são 123 empresas?');
    j := saas_chat.mascarar_pessoa('{}', array['', '  '], '{}', '{}', '', array[''], array[''], array['123']);
    assert j = '{"contagens":{"chat_mensagens":0,"chat_mensagens_so_pelo_nome":0,"chat_titulos":0,"chat_pessoas_com_o_mesmo_nome":0},"revisar":[]}', 'vazio: ' || j;
    r := r || '{"l8":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l8', 'FALHOU: ' || sqlerrm); end;

  -- fora dos blocos: se o l9 falhar, o desfeito dele não pode levar as empresas do l10
  insert into banco_central.empresas (chave, chave_fraca, nome, icp, porte_faixa) values
      ('linkedin:moinho-verdejante-9z', false, 'Moinho Verdejante Ltda.', 'sim', '51-200'), ('linkedin:jk-9z', false, 'J & K', 'sim', '51-200'),
      ('linkedin:oficina-serena-9z', false, 'Oficina Serena S.A.', 'sim', '51-200'), ('linkedin:souza-comunicacao-9z', false, 'Souza Comunicação', 'sim', '51-200');
  begin
    truncate saas.chat_conversas cascade;
    -- (nomes, empresa, telefones, texto, sai?, vai para revisão?)
    for nomes, empresa, fones, t, sai, rever in values
      (array['Me. Zulmira Prado'], 'Acme', '{}'::text[], 'a Zulmira Prado respondeu?', true, false),
      (array['Me. Zulmira Prado'], 'Acme', '{}', 'Me passa os contatos da Acme?', false, false),
      (array['Zulmira Prado'], 'Acme', '{}', 'F. Prado pediu proposta', false, true),
      (array['Zulmira Prado'], 'Acme', '{}', '1. Zulmira Costa, diretora na Record, com dez anos de casa e muita rede. 3. Pedro, da Acme', false, true),
      -- o título não sai da comparação: sem ele, "Eng. de Vendas" valeria como "de vendas"
      (array['Zulmira Prado', 'Eng. de Vendas'], null, '{}', 'Qual a meta de vendas da semana?', false, true),
      -- o nome de hoje mascara inteiro mesmo quando é igual a uma empresa do banco
      (array['J & K'], null, '{}', 'a J&K respondeu?', true, false),
      (array['Dr. da Silva'], null, '{}', 'O Carlos da Silva respondeu?', false, true),
      -- as palavras vazias também não formam par
      (array['Zulmira Prado', 'Zulmira Marketing na Acme em SP'], null, '{}', 'Quantos toques na semana em média?', false, false),
      (array['Li Wei'], 'Acme', '{}', 'Eu li o relatório da Acme', false, true),
      (array['Li Wei'], 'Acme', '{}', 'o Wei Li topou', true, false),
      (array['Carla Nunes', 'Head of Marketing at Acme'], null, '{}', 'Quem é o Head of Growth da Natura?', false, true),
      (array['Carla Nunes', 'Head of Marketing at Acme'], null, '{}', 'o Head of Marketing at Acme respondeu?', true, false),
      (array['Carla Nunes', 'Carla Beatriz Dias'], null, '{}', 'a Carla Dias respondeu?', true, false),
      (array['José Carlos (Zeca) Dias'], 'Acme Seguros', '{}', 'o Sr. Dias da Acme Seguros', false, true),
      (array['Søren Østergaard'], null, '{}', 'Soren Ostergaard topou', true, false),
      -- o que vem depois de cada separador vai para revisão; as palavras vazias, não
      (array['José Carlos Lima, Zeca'], null, '{}', 'o Zeca respondeu?', false, true),
      (array['José Carlos Lima/Zeca'], null, '{}', 'o Zeca respondeu?', false, true),
      (array['José Carlos Lima | Zeca'], null, '{}', 'o Zeca respondeu?', false, true),
      (array['José Carlos Lima - Zeca'], null, '{}', 'o Zeca respondeu?', false, true),
      (array['José Carlos Lima — Zeca'], null, '{}', 'o Zeca respondeu?', false, true),
      (array['José Carlos Lima/Marketing na Acme'], null, '{}', 'Quantos toques saíram na sexta?', false, false),
      (array['José Carlos Lima/Marketing na Acme'], null, '{}', 'E o marketing deles?', false, true),
      (array['Carla Nunes', 'Head of Marketing at Acme'], null, '{}', 'E o marketing deles?', false, true),
      (array['Carla Nunes', 'Head of Marketing at Acme'], null, '{}', 'Best time of day to call?', false, false),
      (array['Xu Na'], null, '{}', 'a Na respondeu?', false, true),
      (array['Zulmira Prado'], null, array['+55 11 91234-5678'], 'pedido 4412345678 aprovado', false, false),
      (array['Zulmira Prado'], null, array['11 91234-5678'], 'liga no 00551191234-5678', true, false),
      (array['Zulmira Prado'], null, array['11 91234-5678'], 'liga no 0055 (11) 91234-5678', true, false),
      (array['Zulmira Prado'], null, array['11 1234-5678'], 'pedido 0012345678 aprovado', false, false),
      (array['Zulmira Prado'], null, array['+55 11 91234-5678'], 'liga no 011 91234-5678', true, false),
      (array['Zulmira Prado'], null, array['+55 11 91234-5678'], 'liga no 0151191234-5678', true, false),
      (array['Zulmira Prado'], null, array['+55 11 91234-5678'], 'liga no 00551191234-5678', true, false),
      (array['Zulmira Prado'], null, array['11 91234-5678'], 'liga no 5511912345678', true, false),
      (array['Zulmira Prado'], null, array['91234-5678'], 'liga no 11912345678', true, false),
      (array['Zulmira Prado'], null, array['91234-5678'], 'liga no 1234-56789', false, false),
      (array['Zulmira ( [Prado* +?', null], 'Ac(me', array[null, '()'], 'a Zulmira Prado respondeu?', true, false),
      (array[repeat('Aaa Bbb Ccc Ddd Eee Fff Ggg Hhh Iii Jjj Kkk Lll ', 2)] || array(select 'Aaa Sobrenome' || i from generate_series(1, 30) i), 'Acme Comunicação Integrada', '{}', 'o Bbb Kkk respondeu?', true, false)
    loop
      q := pg_temp.perg(m1, null, t);
      j := saas_chat.mascarar_pessoa('{}', nomes[1:1], '{}', nomes[2:], empresa, '{}', '{}', fones);
      assert (pg_temp.txt(q) = removido) = sai, format('%s: %L', case when sai then 'escapou' else 'saiu' end, t);
      assert (j -> 'revisar' @> to_jsonb(q)) = rever, format('revisão %s: %L', j -> 'revisar', t);
    end loop;
    -- o nome de hoje sem palavra nenhuma: o antigo vale em partes por ele, mas não se há um juntado
    for junt, sai in values ('{}'::text[], true), (array['Beatriz Nunes'], false) loop
      q := pg_temp.perg(m1, null, 'Quem cuida do marketing hoje na Acme?');
      j := saas_chat.mascarar_pessoa('{}', array['Z.'], junt, array['Marketing na Acme'], null, '{}', '{}', '{}');
      assert (pg_temp.txt(q) = removido) = sai and (j -> 'revisar' @> to_jsonb(q)) <> sai, format('nome de hoje sem palavra, juntados %s: %s', junt, j);
    end loop;
    -- o juntado de uma palavra só, igual a um cargo: a mensagem vai para a revisão, o resto da conversa não
    insert into banco_central.pessoas (chave, nome, cargo) values ('linkedin:cargo-de-uma-palavra-9z', 'Beltrano Quatro', 'Marketing');
    q := pg_temp.perg(m1, null, 'E o marketing?'); q2 := pg_temp.perg(m1, pg_temp.conv(q), 'Quantos toques hoje?');
    j := saas_chat.mascarar_pessoa('{}', array['Zulmira Prado'], array['Marketing'], '{}', null, '{}', '{}', '{}');
    assert j -> 'revisar' @> to_jsonb(q) and not j -> 'revisar' @> to_jsonb(q2) and pg_temp.txt(q) <> removido, 'juntado de uma palavra: ' || j;
    -- (hoje, juntados, antigos, texto, sai?): a fronteira da igualdade com empresa e com cargo, e o par com palavra vazia que é o nome
    insert into banco_central.pessoas (chave, nome, cargo) values ('linkedin:cargo-com-fronteira-9z', 'Beltrano Cinco', 'Produtora de Eventos Culturais');
    for nomes, junt, antigos, t, sai in values
      (array['Zulmira Prado'], array['Oficina Serena'], '{}'::text[], 'A Oficina Serena respondeu?', false),
      (array['Zulmira Prado'], array['Produtora de Eventos'], '{}', 'Quem é a produtora de eventos da Record?', false),
      (array['Zulmira Prado'], array['Produtora de Evento'], '{}', 'a Produtora de Evento respondeu?', true),
      (array['Zulmira Prado'], array['Eventos Culturais'], '{}', 'a Eventos Culturais respondeu?', true),
      (array['Xu Na'], '{}'::text[], '{}', 'a Na Xu respondeu?', true),
      (array['Ana Souza'], '{}'::text[], array['Souza Comunicação'], 'A Souza Comunicação respondeu?', false) loop
      q := pg_temp.perg(m1, null, t);
      j := saas_chat.mascarar_pessoa('{}', nomes, junt, antigos, null, '{}', '{}', '{}');
      assert (pg_temp.txt(q) = removido) = sai, format('%s: %L', case when sai then 'escapou' else 'saiu' end, t);
      assert sai or j -> 'revisar' @> to_jsonb(q), format('fora da revisão: %L', t);
    end loop;
    -- entre duas citações do juntado, o seguimento sem nome também vai para a revisão
    q := pg_temp.perg(m1, null, 'a Beatriz Nunes topou?'); q2 := pg_temp.perg(m1, pg_temp.conv(q), 'e onde ela estudou?'); perform pg_temp.perg(m1, pg_temp.conv(q), 'e a Beatriz Nunes, de novo?');
    j := saas_chat.mascarar_pessoa('{}', array['Zulmira Prado'], array['Beatriz Cardoso Nunes'], '{}', null, '{}', '{}', '{}');
    assert j -> 'revisar' @> to_jsonb(q2), 'o seguimento entre duas citações ficou fora: ' || j::text;
    r := r || '{"l9":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l9', 'FALHOU: ' || sqlerrm); end;

  begin
    truncate saas.chat_conversas cascade;
    saem := '{}'; conferir := '{}'; ficam := '{}';
    insert into banco_central.pessoas (chave, nome, cargo) values ('linkedin:outro-cargo-9z', 'Beltrano Dois', 'Gerente Comercial | Vendas'), ('linkedin:mais-um-cargo-9z', 'Beltrano Três', 'Analista de Mídia');
    insert into banco_central.pessoas (chave, nome, empresa_id) values ('linkedin:zpradella-9z', 'Diretora de Vendas na Padoca', emp) returning id into zul;
    -- os dois ficam como nome antigo do próprio registro; o segundo é igual a um cargo do banco
    update banco_central.pessoas set nome = 'Analista de Mídia' where id = zul;
    update banco_central.pessoas set nome = 'Zulmira Pradella' where id = zul;
    -- os juntados: um cargo com a empresa, três empresas do banco, um cargo do banco e dois nomes de verdade
    foreach t in array array['Marketing na Padoca', 'QUITANDA CHAT', 'Moinho Verdejante', 'J&K', 'Gerente  Comercial', 'Beatriz Cardoso Nunes, MBA', 'Zulmira Souza'] loop
      insert into banco_central.pessoas (chave, nome, linkedin_url) values ('salesnav:ACw' || md5(t), t, case when t ~ '^Beatriz' then 'https://www.linkedin.com/in/nunesbeatriz/' end) returning id into junta;
      perform banco_central.juntar_pessoas(zul, junta, 'mesma pessoa', 'teste');
    end loop;
    -- conversa de outra gente: não sai, vai para revisão, e a resposta vai junto
    foreach t in array array['Quem cuida do marketing hoje na Padoca?', 'Padoca: quem é do marketing?', 'O marketing da Quitanda Chat respondeu?', 'A Quitanda Chat respondeu?', 'O Moinho Verdejante respondeu?', 'A J & K respondeu?', 'Quem é o analista de mídia da Record?',
                             'Quem é o gerente comercial da Record?', 'Quem é a diretora comercial da Padoca?', 'Quem vai à feira de vendas da Padoca?',
    -- a pessoa, com o nome do juntado em partes: vai para revisão
                             'a Beatriz Nunes topou?', 'Nunes, Beatriz: qual o cargo?', 'reunião com #BeatrizNunes amanhã', 'a Beatriz da Quitanda Chat topou?', 'a Beatriz topou?', 'e a Souza?', 'a Souza, Zulmira topou?', 'a Beatriz Cardoso Nunes topou?'] loop
      q := pg_temp.perg(m1, null, t); conferir := conferir || q || pg_temp.resp(q, 'Ainda não.');
    end loop;
    -- e o que vem depois na mesma conversa, que fala dela sem o nome
    q := pg_temp.perg(m1, pg_temp.conv(q), 'e onde ela estudou?'); conferir := conferir || q || pg_temp.resp(q, 'Na USP, em 1998.');
    -- sai: o nome inteiro de cada um, o nome de hoje em partes e o perfil do juntado
    foreach t in array array['a Beatriz Cardoso Nunes MBA topou?', 'A ZULMIRA SOUZA topou?', 'o Marketing na Padoca respondeu?', 'a Diretora de Vendas na Padoca respondeu?', 'a Pradella, Zulmira topou?', 'o perfil nunesbeatriz é dela?'] loop
      q := pg_temp.perg(m1, null, t); saem := saem || q || pg_temp.resp(q, 'Ainda não.');
    end loop;
    -- as palavras vazias do nome não trazem o resto do histórico para a revisão
    foreach t in array array['Quantos toques saíram na semana?', 'Quem está na Fila?'] loop
      q := pg_temp.perg(m1, null, t); ficam := ficam || q || pg_temp.resp(q, 'São 8, na sexta.');
    end loop;
    antes := (select jsonb_object_agg(m.id, m.texto) from saas.chat_mensagens m);
    j := banco_central.apagar_pessoa_lgpd(zul, 'pedido por e-mail', 'teste');
    select string_agg(antes ->> m.id::text, ' | ') into e from saas.chat_mensagens m where m.id = any (conferir || ficam) and (m.mascarada_em is not null or m.texto <> antes ->> m.id::text);
    assert e is null, 'apagou conversa de outra pessoa: ' || e;
    select string_agg(m.texto, ' | ') into e from saas.chat_mensagens m where m.id = any (saem) and m.texto <> removido;
    assert e is null, 'ficou: ' || e;
    select string_agg(m.texto, ' | ') into e from saas.chat_mensagens m where m.id = any (conferir) and not j -> 'citacoes_para_revisar' -> 'chat_mensagens_a_conferir' -> 'ids' @> to_jsonb(m.id);
    assert e is null, 'fora da revisão: ' || e;
    assert j -> 'citacoes_para_revisar' -> 'chat_mensagens_a_conferir' = jsonb_build_object('quantidade', cardinality(conferir), 'ids', (select jsonb_agg(z order by z) from unnest(conferir) z)), 'a mais na revisão: ' || (j -> 'citacoes_para_revisar');
    r := r || '{"l10":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l10', 'FALHOU: ' || sqlerrm); end;

  -- (caso, nome, cargo, nome corrigido, juntado, cargo do juntado, conversa). Na conversa, o destino da pergunta e o da resposta:
  -- s = sai mascarada, r = vai para a revisão, - = nem um nem outro. Tudo pela apagar_pessoa_lgpd, de alguém da Quitanda Chat
  begin
    insert into banco_central.empresas (chave, chave_fraca, nome, icp, porte_faixa) values
      ('linkedin:nunes-advogados-9z', false, 'Nunes Advogados', 'sim', '51-200'), ('linkedin:forno-alegre-9z', false, 'Forno Alegre', 'sim', '51-200');
    for s, nomes, falas in values
      ('corrigido, com cargo', array['Zulmira | Gerente Regional', null, 'Zulmira Pradella', null, null], array['-- Quantos toques na sexta?', 'rr Quem é o gerente regional da Record?', 'rr e quando?']),
      ('corrigido, com cargo, o nome novo', array['Zulmira | Gerente Regional', null, 'Zulmira Pradella', null, null], array['ss a Zulmira Pradella respondeu?', 'rs onde ela mora?']),
      ('corrigido, com cargo, o par com a palavra comum', array['Zulmira | Gerente Regional', null, 'Zulmira Pradella', null, null], array['ss a Zulmira, gerente, respondeu?']),
      ('corrigido, com empresa', array['Nunes Advogados', null, 'Carla Nunes', null, null], array['rr A Nunes Advogados respondeu?', 'rr e quando?']),
      ('corrigido, com cargo que só o registro teve', array['Curadora de Sementes', 'Curadora de Sementes Raras', 'Zulmira Pradella', null, null], array['rr a curadora de sementes da Record topou?', 'rr e quando?']),
      ('nome antigo de verdade, em partes', array['Zulmira Souza Dias', null, 'Zulmira Pradella', null, null], array['rr a Souza Dias topou?', 'rr onde ela mora?']),
      ('nome antigo de verdade, com a palavra comum', array['Zulmira Souza Dias', null, 'Zulmira Pradella', null, null], array['ss a Zulmira Dias topou?', 'rs onde ela mora?']),
      ('juntado com a empresa', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['-- oi', 'rr a Beatriz da Quitanda Chat topou?', 'rr onde ela mora?']),
      ('empresa e depois o juntado', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['rr na Quitanda Chat, a Beatriz topou?', 'rr onde ela mora?']),
      ('juntado, palavra solta antes da pessoa', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['rr a Beatriz topou?', 'rr onde ela mora?', 'ss e a Zulmira Pradella?']),
      ('juntado, palavra solta antes da citação em partes', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['-- Quantos toques na sexta?', 'rr a Beatriz topou?', 'rr onde ela mora?', 'rr e a Beatriz Nunes?']),
      ('a pessoa, palavra solta antes do juntado em partes', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['rr a Zulmira topou?', 'rr onde ela mora?', 'rr e a Beatriz Nunes?']),
      ('juntado, palavra solta em conversa de outra gente', array['Zulmira Pradella', null, null, 'Beatriz Cardoso Nunes', null], array['rr a Beatriz topou?', '-- Quantos toques na sexta?']),
      ('juntado com o tipo da empresa', array['Zulmira Pradella', null, null, 'Forno Alegre Ltda.', null], array['rr A Forno Alegre Ltda. respondeu?']),
      ('juntado com cargo que só ele tinha', array['Zulmira Pradella', 'Analista de Testes', null, 'Regente de Corais', 'Regente de Corais'], array['rr o regente de corais da Record topou?']),
      ('palavra vazia que abre o nome', array['Na Young Kim', null, null, null, null], array['ss a Na Young topou?', 'rs onde ela mora?']),
      ('palavra vazia longe do nome', array['Na Young Kim', null, null, null, null], array['-- Quem está na fila?']),
      ('palavra vazia que abre o nome juntado', array['Zulmira Pradella', null, null, 'Na Young Kim', null], array['rr a Na Young topou?', 'rr onde ela mora?'])
    loop
      truncate saas.chat_conversas cascade;
      insert into banco_central.pessoas (chave, nome, cargo, empresa_id) values ('linkedin:l11-9z' || md5(s), nomes[1], nomes[2], emp) returning id into zul;
      if nomes[3] is not null then update banco_central.pessoas set nome = nomes[3], cargo = null where id = zul; end if;
      if nomes[4] is not null then
        insert into banco_central.pessoas (chave, nome, cargo) values ('salesnav:ACwl11' || md5(s), nomes[4], nomes[5]) returning id into junta;
        perform banco_central.juntar_pessoas(zul, junta, 'mesma pessoa', 'teste');
        update banco_central.pessoas set cargo = null where id = zul;
      end if;
      c := null; e := ''; saem := '{}';
      foreach t in array falas loop
        q := pg_temp.perg(m1, c, substr(t, 4)); c := pg_temp.conv(q); saem := saem || q || pg_temp.resp(q, 'Mora em Moema.'); e := e || left(t, 2);
      end loop;
      j := banco_central.apagar_pessoa_lgpd(zul, 'pedido por e-mail', 'teste') -> 'citacoes_para_revisar' -> 'chat_mensagens_a_conferir' -> 'ids';
      select string_agg(case when m.mascarada_em is not null then 's' when coalesce(j @> to_jsonb(m.id), false) then 'r' else '-' end, '' order by m.id)
        into t from saas.chat_mensagens m where m.id = any (saem);
      assert t = e, format('%s: esperado %s, veio %s', s, e, t);
    end loop;
    r := r || '{"l11":"ok"}';
  exception when others or assert_failure then perform pg_temp.dono(); r := r || jsonb_build_object('l11', 'FALHOU: ' || sqlerrm); end;

  raise exception 'ENSAIO saas_chat: %', r;
end $t$;
