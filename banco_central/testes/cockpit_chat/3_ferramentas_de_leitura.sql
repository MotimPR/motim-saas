-- Ensaio da migração saas_chat_3 (MOT-542) sobre a cadeia inteira de migrações. Só dados INVENTADOS. Quem chama é o
-- ensaio_3.py. Tudo numa transação que é desfeita no fim; a última linha devolve o resultado de cada caso.
--
--   g1  as três funções: definer, stable, search_path vazio, execute só para authenticated
--   g2  anon não executa (42501); conta logada que não é membro, ou que deixou de ser com a pergunta aberta, recebe zero linhas
--   a1  totais por estratégia e canal e por dia e canal; planejado, automática, inscrição excluída e reunião que não foi
--       realizada não contam; toque, resposta e reunião caem no dia de São Paulo; cadência ou estratégia excluída ou
--       encerrada não some
--   a2  pessoa bloqueada não conta em nada: opt-out, "não quero" em outra inscrição e exclusão marcada
--   a3  período: nulo, invertido, 32 dias e começo no futuro dão 22023; 31 dias passam; fim no futuro vira hoje
--   a4  filtro pela estratégia, sem diferenciar maiúscula; código que não existe diz isso
--   a5  inscrição sem pessoa não conta e aparece à parte, só no período; toque, resposta e reunião sem data também
--   a6  nenhum nome, texto, resumo, chave de contato ou responsável na saída
--   f1  a fila é a mesma da ler_fila_do_dia, e as pessoas são exatamente as dos itens, as que vencem no dia e as atrasadas;
--       fila vazia traz lista vazia, não nulo
--   f2  item sem pessoa ligada dá erro 55000 em vez de fila com pessoa faltando
--   h1  o histórico: pares na ordem, com as pessoas; sem a pergunta atual, a de outra conversa e a que ficou sem resposta;
--       a primeira pergunta traz as duas listas vazias, não nulas
--   h2  só com a pergunta aberta, de quem chama e não mascarada
--   h3  quem ficou bloqueado depois da resposta ("não quero", opt-out, bloqueio no histórico ou exclusão marcada): o par não
--       volta, nem o id
--   h4  o par mascarado e o ligado a pessoa que não existe mais não voltam
--   h5  no máximo 10 pares e 40 mil caracteres, os mais novos, contados só entre os que podem voltar
--   h6  a resposta gravada com as pessoas do histórico não nasce mascarada
begin;
create temp table res (k text primary key, v text);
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
create function pg_temp.ativ(p uuid, de date, ate date, e text default null) returns jsonb language plpgsql as $$
declare j jsonb;
begin perform pg_temp.sou(p); select x.atividades into j from cockpit.ler_atividades_por_estrategia(de, ate, e) x; perform pg_temp.dono(); return j; end $$;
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
create function pg_temp.hist(p uuid, q bigint) returns jsonb language plpgsql as $$
declare j jsonb;
begin perform pg_temp.sou(p);
  select x.historico || jsonb_build_object('pessoas', case when x.pessoas is not null then to_jsonb(array(select unnest(x.pessoas) order by 1)) end) into j from cockpit.ler_historico_do_chat(q) x;
  perform pg_temp.dono(); return j; end $$;
create function pg_temp.conv(p bigint) returns bigint language sql as $$ select conversa_id from saas.chat_mensagens where id = p $$;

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

-- A base: p1 e p2 normais, p3 opt-out, p4 "não quero" em outra inscrição, p5 exclusão marcada. SENTINELA em todo texto.
select setval(pg_get_serial_sequence('banco_central.pessoas', 'id'), 1000) \g /dev/null
insert into banco_central.pessoas (chave, nome, cargo) select 'linkedin:SENTINELA-' || k, 'SENTINELA ' || k, 'SENTINELA cargo'
  from unnest(array['p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9']) k;
create function pg_temp.pes(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 'linkedin:SENTINELA-' || k $$;
update banco_central.pessoas set opt_out = true where id = pg_temp.pes('p3');
update banco_central.pessoas set excluido_motivo = 'teste' where id = pg_temp.pes('p5');
insert into banco_central.estrategias (codigo, nome, situacao) values ('E-UM', 'SENTINELA', 'em_andamento'), ('E-DOIS', 'SENTINELA', 'em_andamento');
insert into banco_central.cadencias (estrategia_id, codigo, nome, quem_envia, situacao)
  select id, 'C-' || codigo, 'SENTINELA', 'SENTINELA', 'em_andamento' from banco_central.estrategias where codigo in ('E-UM', 'E-DOIS');
create temp table ins (k text, id bigint);
do $$
declare r record; i bigint;
begin
  for r in select * from (values ('p1', 'p1', 'E-UM'), ('p2', 'p2', 'E-DOIS'), ('p3', 'p3', 'E-UM'), ('p4', 'p4', 'E-UM'),
                                 ('p4b', 'p4', 'E-DOIS'), ('p5', 'p5', 'E-UM'), ('nula', null, 'E-UM'), ('p1b', 'p1', 'E-DOIS'), ('exc', 'p2', 'E-UM')) v(k, p, e) loop
    insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, andamento)
    select c.id, pg_temp.pes(r.p), 'SENTINELA-' || r.k, 'Em trabalho' from banco_central.cadencias c where c.codigo = 'C-' || r.e returning id into i;
    insert into ins values (r.k, i);
  end loop;
end $$;
create function pg_temp.ins(p text) returns bigint language sql as $$ select id from ins where k = p $$;
insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em, enviado_por, texto)
select pg_temp.ins(k), row_number() over (), canal, envio, em::timestamptz, 'SENTINELA', 'SENTINELA' from (values
  ('p1', 'LinkedIn', 'enviado', '2026-11-02 02:30+00'),   -- 1/11 às 23h30 em São Paulo
  ('p1', 'WhatsApp', 'enviado', '2026-11-03 15:00+00'), ('p1', 'Whatsapp', 'enviado', '2026-11-03 16:00+00'),
  ('p1', null, 'enviado', '2026-11-03 16:00+00'), ('p1', 'E-mail', 'planejado', '2026-11-03 16:00+00'),
  ('p2', 'LinkedIn', 'enviado', '2026-11-03 12:00+00'), ('p2', 'LinkedIn', 'enviado', '2026-12-10 12:00+00'),
  ('p3', 'LinkedIn', 'enviado', '2026-11-03 12:00+00'), ('p4', 'LinkedIn', 'enviado', '2026-11-03 12:00+00'),
  ('p5', 'LinkedIn', 'enviado', '2026-11-03 12:00+00'), ('nula', 'LinkedIn', 'enviado', '2026-11-03 12:00+00'),
  ('p1', '  ', 'enviado', '2026-11-03 16:00+00'), ('p1', 'LinkedIn', 'enviado', null), ('nula', 'LinkedIn', 'enviado', null),
  ('nula', 'LinkedIn', 'enviado', '2026-12-10 12:00+00'), ('exc', 'LinkedIn', 'enviado', '2026-11-03 12:00+00')) v(k, canal, envio, em);
insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em, excluido_em)
  values (pg_temp.ins('p1'), 99, 'LinkedIn', 'enviado', '2026-11-03 12:00+00', now());
insert into banco_central.respostas (inscricao_id, recebida_em, canal, tipo, resumo, interesse)
select pg_temp.ins(k), em::timestamptz, 'LinkedIn', tipo, 'SENTINELA', interesse from (values
  ('p1', '2026-11-03 18:00+00', 'humana', 'interessado'), ('p1', '2026-11-03 18:00+00', 'automatica', null), ('p1', null, 'humana', 'neutro'),
  ('p1', '2026-09-02 01:00+00', 'humana', 'neutro'), ('p1', '2026-09-02 01:30+00', 'humana', 'neutro'), ('nula', null, 'humana', 'neutro'),   -- 1/9 às 22h em São Paulo
  ('p4b', '2026-11-04 18:00+00', 'humana', 'nao')) v(k, em, tipo, interesse);
insert into banco_central.reunioes (inscricao_id, canal_pedido, situacao, data_reuniao, responsavel)
select pg_temp.ins(k), 'LinkedIn', s, em::timestamptz, 'SENTINELA' from (values
  ('p1', 'realizada', '2026-11-03 18:00+00'), ('p2', 'marcada', '2026-11-03 18:00+00'), ('p2', 'em_agendamento', null),
  ('p1', 'cancelada', '2026-11-03 18:00+00'), ('p1', 'nao_compareceu', '2026-11-03 18:00+00'), ('p2', 'cancelada', null),
  ('p1', 'realizada', '2026-09-02 02:00+00'), ('nula', 'realizada', null), ('p1', 'realizada', null),
  ('p2', 'em_agendamento', '2026-11-03 18:00+00'),
  ('p3', 'realizada', '2026-11-03 18:00+00')) v(k, s, em);
update banco_central.inscricoes set excluido_em = now() where id = pg_temp.ins('exc');

-- g: acesso
select pg_temp.ok('g1', count(*) = 3 and bool_and(p.prosecdef and p.provolatile = 's' and p.proconfig = array['search_path=""']
    and (select array_agg(distinct a.grantee::regrole::text order by a.grantee::regrole::text) from aclexplode(p.proacl) a) = array['authenticated', 'postgres']),
    string_agg(p.proname || ' ' || p.proacl::text, '; '))
from pg_proc p where p.pronamespace = 'cockpit'::regnamespace and p.proname in ('ler_atividades_por_estrategia', 'ler_fila_do_chat', 'ler_historico_do_chat');
select pg_temp.ok('g2', pg_temp.erro(null, 'anon', q) = '42501', q) from unnest(array[
  $$select * from cockpit.ler_atividades_por_estrategia('2026-11-01', '2026-11-05')$$, 'select * from cockpit.ler_fila_do_chat()', 'select * from cockpit.ler_historico_do_chat(1)']) q;

-- a: atividades
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; fora uuid := '00000000-0000-4000-8000-0000000000f1';
  j jsonb := pg_temp.ativ(ana, '2026-11-01', '2026-11-30'); h date := (now() at time zone 'America/Sao_Paulo')::date; x jsonb; e text;
begin
  perform pg_temp.ok('g2', pg_temp.ativ(fora, '2026-11-01', '2026-11-30') is null, 'não membro leu atividades');
  perform pg_temp.ok('a1', (j -> 'por_dia') @> '[{"dia": "2026-11-01", "canal": "LinkedIn", "toques": 1, "respostas": 0, "reunioes_realizadas": 0}]'
    and (j -> 'por_dia') @> '[{"dia": "2026-11-03", "canal": "WhatsApp", "toques": 2, "respostas": 0}, {"dia": "2026-11-03", "canal": "sem canal", "toques": 2}]'
    and (j -> 'por_dia') @> '[{"dia": "2026-11-03", "canal": "LinkedIn", "toques": 1, "respostas": 1, "reunioes_realizadas": 1}]'
    and jsonb_array_length(j -> 'por_dia') = 4 and jsonb_array_length(j -> 'por_estrategia') = 4
    and (j -> 'por_estrategia') @> '[{"estrategia": "E-UM", "canal": "WhatsApp", "toques": 2}, {"estrategia": "E-DOIS", "canal": "LinkedIn", "toques": 1, "reunioes_realizadas": 0}]', j::text);
  x := pg_temp.ativ(ana, '2026-09-01', '2026-09-01');
  perform pg_temp.ok('a1', x -> 'por_dia' = '[{"dia": "2026-09-01", "canal": "LinkedIn", "toques": 0, "respostas": 2, "reunioes_realizadas": 1}]'
    and x -> 'por_estrategia' = '[{"estrategia": "E-UM", "canal": "LinkedIn", "toques": 0, "respostas": 2, "reunioes_realizadas": 1}]', x::text);
  update banco_central.cadencias set excluido_em = now() where codigo = 'C-E-DOIS';
  update banco_central.estrategias set excluido_em = now() where codigo = 'E-UM';
  x := pg_temp.ativ(ana, '2026-11-01', '2026-11-30');
  update banco_central.cadencias set excluido_em = null where codigo = 'C-E-DOIS';
  update banco_central.estrategias set excluido_em = null where codigo = 'E-UM';
  perform pg_temp.ok('a1', x -> 'por_dia' = j -> 'por_dia' and (x -> 'por_estrategia') @> '[{"estrategia": "sem estratégia", "canal": "LinkedIn", "toques": 2, "reunioes_realizadas": 1}]', x::text);
  update banco_central.cadencias set situacao = 'encerrada' where codigo = 'C-E-UM';
  update banco_central.estrategias set situacao = 'encerrada' where codigo = 'E-UM';
  x := pg_temp.ativ(ana, '2026-11-01', '2026-11-30');
  update banco_central.cadencias set situacao = 'em_andamento' where codigo = 'C-E-UM';
  update banco_central.estrategias set situacao = 'em_andamento' where codigo = 'E-UM';
  perform pg_temp.ok('a1', x = j, 'estratégia encerrada: ' || x::text);
  -- com p3, p4 ou p5 na conta, os toques e as reuniões do LinkedIn na E-UM passariam de 1
  perform pg_temp.ok('a2', (j -> 'por_estrategia') @> '[{"estrategia": "E-UM", "canal": "LinkedIn", "toques": 1, "respostas": 1, "reunioes_realizadas": 1}]', j::text);
  foreach e in array array[$q$null, '2026-11-02'$q$, $q$'2026-11-02', null$q$, $q$'2026-11-02', '2026-11-01'$q$, $q$'2026-10-01', '2026-11-01'$q$,
                           format('%L, %L', h + 1, h + 2)] loop
    perform pg_temp.ok('a3', pg_temp.erro(ana, 'authenticated', format('select * from cockpit.ler_atividades_por_estrategia(%s)', e)) = '22023', e);
  end loop;
  perform pg_temp.ok('a3', pg_temp.ativ(ana, '2026-10-02', '2026-11-01') is not null and pg_temp.ativ(ana, h - 2, h + 20) ->> 'ate' = h::text, '31 dias ou fim no futuro');
  x := pg_temp.ativ(ana, '2026-11-01', '2026-11-30', ' E-dois ');
  perform pg_temp.ok('a4', x -> 'por_estrategia' = '[{"estrategia": "E-DOIS", "canal": "LinkedIn", "toques": 1, "respostas": 0, "reunioes_realizadas": 0}]'
    and (x ->> 'estrategia_existe')::boolean and jsonb_array_length(x -> 'por_dia') = 1 and j -> 'estrategia_existe' = 'null', x::text);
  x := pg_temp.ativ(ana, '2026-11-01', '2026-11-30', 'E-TRES');
  perform pg_temp.ok('a4', x -> 'por_estrategia' = '[]' and x ->> 'estrategia_existe' = 'false', x::text);
  perform pg_temp.ok('a5', j ->> 'toques_sem_pessoa_ligada' = '1' and j -> 'fora_do_periodo_por_falta_de_data' = '{"toques": 1, "respostas": 1, "reunioes_realizadas": 1}', j::text);
  perform pg_temp.ok('a6', j::text !~* 'sentinela', j::text);
end $$;

-- f: a fila de um dia útil fixo, a quarta 16/12/2026, com um toque nesse dia (p2) e outros antes, na segunda 14/12 (p1, com
-- dois itens). Com o dia fixo o caso não depende do calendário: planejado para "hoje", o toque só vence hoje se hoje for útil.
-- p3 e p4 são de pessoas bloqueadas, um em cada dia
insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em)
select pg_temp.ins(k), 50, 'LinkedIn', 'planejado', d::timestamptz from (values ('p2', '2026-12-16 15:00+00'), ('p3', '2026-12-16 15:00+00'),
  ('p1', '2026-12-14 15:00+00'), ('p1b', '2026-12-14 15:00+00'), ('p4', '2026-12-14 15:00+00')) v(k, d);
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; f jsonb; g jsonb; p bigint[]; n int; d date;
begin
  perform pg_temp.sou('00000000-0000-4000-8000-0000000000f1'); select count(*) into n from cockpit.ler_fila_do_chat(); perform pg_temp.dono();
  perform pg_temp.ok('g2', n = 0, 'não membro leu a fila');
  -- no dia fixo e no padrão, que é hoje: lá os três itens já estão atrasados
  foreach d in array array['2026-12-16', null]::date[] loop
    begin
      perform pg_temp.sou(ana);
      select x.fila, x.pessoas into f, p from cockpit.ler_fila_do_chat(d) x; select x.fila into g from cockpit.ler_fila_do_dia(d) x;
      perform pg_temp.dono();
    exception when others then
      perform pg_temp.dono(); f := null; perform pg_temp.ok('f1', false, sqlerrm);
    end;
    perform pg_temp.ok('f1', f = g and array(select (x ->> 'inscricao')::bigint from jsonb_array_elements(f -> 'vence_hoje') x)
        = case when d is not null then array[pg_temp.ins('p2')] else '{}' end
      and array(select (x ->> 'inscricao')::bigint from jsonb_array_elements(f -> 'atrasadas') x order by 1)
        = array(select pg_temp.ins(k) from unnest(case when d is not null then array['p1', 'p1b'] else array['p1', 'p1b', 'p2'] end) k order by 1)
      and array(select unnest(p) order by 1) = array(select unnest(array[pg_temp.pes('p1'), pg_temp.pes('p2')]) order by 1), coalesce(p::text || f::text, 'nulo'));
  end loop;
  perform pg_temp.sou(ana); select x.fila, x.pessoas into f, p from cockpit.ler_fila_do_chat('2020-01-01') x; perform pg_temp.dono();
  perform pg_temp.ok('f1', jsonb_array_length(f -> 'atrasadas') + jsonb_array_length(f -> 'vence_hoje') = 0 and p = '{}', coalesce(p::text, 'pessoas nulo'));
end $$;
savepoint fila;
create or replace function cockpit.ler_fila_do_dia(p_dia date default null) returns table (fila jsonb) language sql stable security definer set search_path = '' as
  $$ select '{"vence_hoje": [{"inscricao": -1}], "atrasadas": []}'::jsonb $$;
select coalesce(pg_temp.erro('00000000-0000-4000-8000-0000000000a1', 'authenticated', 'select * from cockpit.ler_fila_do_chat()'), 'sem erro') as f2 \gset
rollback to fila;
select pg_temp.ok('f2', :'f2' = '55000', :'f2');

-- h: o histórico
do $$
declare ana uuid := '00000000-0000-4000-8000-0000000000a1'; bia uuid := '00000000-0000-4000-8000-0000000000b1';
  a bigint; b bigint; c bigint; d bigint; o bigint; j jsonb; r bigint; p1 bigint := pg_temp.pes('p1'); p2 bigint := pg_temp.pes('p2'); p6 bigint := pg_temp.pes('p6'); i int;
begin
  a := pg_temp.perg(ana, null, 'pergunta um'); j := pg_temp.hist(ana, a);
  perform pg_temp.ok('h1', j = '{"mensagens": [], "omitidas": 0, "pessoas": []}', j::text);
  perform pg_temp.resp(a, 'resposta um', array[p1, p2]);
  b := pg_temp.perg(ana, pg_temp.conv(a), 'pergunta dois'); perform pg_temp.resp(b, 'resposta dois', array[p6]);
  c := pg_temp.perg(ana, pg_temp.conv(a), 'sem resposta');
  o := pg_temp.perg(ana, null, 'outra conversa'); perform pg_temp.resp(o, 'resposta de outra');
  d := pg_temp.perg(ana, pg_temp.conv(a), 'a atual');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h1', j -> 'mensagens' = '[{"pergunta": "pergunta um", "resposta": "resposta um"}, {"pergunta": "pergunta dois", "resposta": "resposta dois"}]'
    and j ->> 'omitidas' = '0' and j -> 'pessoas' = to_jsonb(array(select unnest(array[p1, p2, p6]) order by 1)), j::text);
  perform pg_temp.ok('h2', pg_temp.hist(bia, d) is null, 'outra pessoa do time leu');
  perform pg_temp.ok('h2', pg_temp.hist(ana, b) is null, 'pergunta já fechada');
  perform pg_temp.ok('g2', pg_temp.hist('00000000-0000-4000-8000-0000000000f1', d) is null, 'não membro leu o histórico');
  update auth.users set banned_until = now() + interval '1 day' where id = ana;
  perform pg_temp.ok('g2', pg_temp.hist(ana, d) is null, 'quem deixou de ser membro leu o histórico');
  update auth.users set banned_until = null where id = ana;
  update saas.chat_mensagens set mascarada_em = now() where id = d;
  perform pg_temp.ok('h2', pg_temp.hist(ana, d) is null, 'pergunta mascarada');
  update saas.chat_mensagens set mascarada_em = null where id = d;
  -- h6: grava com as pessoas do histórico
  r := pg_temp.resp(d, 'com as pessoas do histórico', array[p1, p2, p6]);
  perform pg_temp.ok('h6', (select mascarada_em is null from saas.chat_mensagens where id = r), 'nasceu mascarada');

  -- h3: a p2 diz "não quero" depois; saem a primeira e a que herdou as pessoas dela
  insert into banco_central.respostas (inscricao_id, recebida_em, tipo, interesse) values (pg_temp.ins('p2'), now(), 'humana', 'nao');
  d := pg_temp.perg(ana, pg_temp.conv(a), 'mais uma');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h3', j -> 'mensagens' = '[{"pergunta": "pergunta dois", "resposta": "resposta dois"}]' and j ->> 'omitidas' = '2'
    and j -> 'pessoas' = to_jsonb(array[p6]), j::text);
  -- h4: a p6 deixa de existir (a ligação fica, sem chave estrangeira)
  delete from banco_central.pessoas where id = p6;
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h4', j -> 'mensagens' = '[]' and j -> 'pessoas' = '[]' and j ->> 'omitidas' = '3', j::text);

  -- h3: os outros três motivos do filtro, cada um num par
  a := pg_temp.perg(ana, null, 'opt-out'); perform pg_temp.resp(a, 'r', array[pg_temp.pes('p7')]);
  b := pg_temp.perg(ana, pg_temp.conv(a), 'bloqueio'); perform pg_temp.resp(b, 'r', array[pg_temp.pes('p8')]);
  b := pg_temp.perg(ana, pg_temp.conv(a), 'exclusão'); perform pg_temp.resp(b, 'r', array[pg_temp.pes('p9')]);
  b := pg_temp.perg(ana, pg_temp.conv(a), 'fica'); perform pg_temp.resp(b, 'r', array[p1]);
  d := pg_temp.perg(ana, pg_temp.conv(a), 'atual');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h3', jsonb_array_length(j -> 'mensagens') = 4, 'antes do bloqueio: ' || j::text);
  update banco_central.pessoas set opt_out = true where id = pg_temp.pes('p7');
  insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values ('apollo', 'inventado-1', 'linkedin:SENTINELA-p8', 'descadastro');
  update banco_central.pessoas set excluido_motivo = 'teste' where id = pg_temp.pes('p9');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h3', j -> 'mensagens' = '[{"pergunta": "fica", "resposta": "r"}]' and j -> 'pessoas' = to_jsonb(array[p1]), j::text);

  a := pg_temp.perg(ana, null, 'mascarada depois'); perform pg_temp.resp(a, 'r1');
  b := pg_temp.perg(ana, pg_temp.conv(a), 'resposta mascarada'); r := pg_temp.resp(b, 'r2');
  d := pg_temp.perg(ana, pg_temp.conv(a), 'fica'); perform pg_temp.resp(d, 'r3');
  update saas.chat_mensagens set mascarada_em = now() where id in (a, r);
  d := pg_temp.perg(ana, pg_temp.conv(a), 'atual');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h4', j -> 'mensagens' = '[{"pergunta": "fica", "resposta": "r3"}]', j::text);

  a := pg_temp.perg(ana, null, 'q0'); perform pg_temp.resp(a, 'r0');
  for i in 1 .. 11 loop b := pg_temp.perg(ana, pg_temp.conv(a), 'q' || i); perform pg_temp.resp(b, 'r' || i); end loop;
  d := pg_temp.perg(ana, pg_temp.conv(a), 'atual');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h5', jsonb_array_length(j -> 'mensagens') = 10 and j #>> '{mensagens,0,pergunta}' = 'q2' and j #>> '{mensagens,9,resposta}' = 'r11' and j ->> 'omitidas' = '2', j::text);
  update saas.chat_mensagens set mascarada_em = now() where id = b;   -- o par que não volta não ocupa um dos 10 lugares
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h5', jsonb_array_length(j -> 'mensagens') = 10 and j #>> '{mensagens,0,pergunta}' = 'q1' and j #>> '{mensagens,9,resposta}' = 'r10', j::text);
  update saas.chat_mensagens set mascarada_em = null where id = b;
  perform pg_temp.resp(d, repeat('x', 39985)); b := d;
  d := pg_temp.perg(ana, pg_temp.conv(a), 'atual 2');
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h5', jsonb_array_length(j -> 'mensagens') = 2, jsonb_array_length(j -> 'mensagens')::text || ' com 39.990 caracteres no último');
  update saas.chat_mensagens set mascarada_em = now() where id = b;   -- nem gasta os 40 mil caracteres
  j := pg_temp.hist(ana, d);
  perform pg_temp.ok('h5', jsonb_array_length(j -> 'mensagens') = 10, jsonb_array_length(j -> 'mensagens')::text || ' com o par grande mascarado');
end $$;
select 'ENSAIO saas_chat_3: ' || jsonb_object_agg(k, v)::text from res;
rollback;
