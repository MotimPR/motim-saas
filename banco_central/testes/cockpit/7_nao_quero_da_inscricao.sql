-- Ensaio da migração cockpit_7_nao_quero_da_inscricao (MOT-523): o relacionamento cuja própria inscrição tem "não
-- quero" sai das abas, mesmo com a inscrição sem pessoa ou de outra pessoa; e nada além disso sai.
-- Roda num banco com a saas_geo_1 a saas_geo_4, o banco_central mínimo das etapas 1 a 3 e a cockpit_1 a cockpit_7, numa
-- chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Só dados INVENTADOS. A forma do JSON, os
-- grants da leitura e as outras guardas seguem no ensaio 3 (3_relacionamentos.sql), que roda junto (ensaio_7.py).
--
-- Relacionamentos (id = 600 + n; a inscrição é 700 + n):
--   têm de sair: 601 (inscrição sem pessoa, chave que não casa com ninguém; Retomar), 602 (inscrição de outra pessoa; Com
--     Vendas), 603 (inscrição sem pessoa e excluída; Histórico), 604 (a inscrição da própria pessoa), 605 (opt-out, sem
--     "não quero": o filtro de pessoa continua valendo), 606 (opt-out, sem inscrição, com retomada marcada), 607 (opt-out,
--     com a inscrição de outra pessoa; concluído) e 608 (inscrição sem pessoa; concluído);
--   têm de ficar: 611 (inscrição sem pessoa com os outros interesses), 612 (o "não quero" foi excluído), 613 (sem
--     inscrição, com um "não quero" que também não tem inscrição), 614 (inscrição de outra pessoa, sem "não quero"),
--     615 (há "não quero" numa inscrição sem pessoa que não é a dele) e 616 (a inscrição é de outra pessoa, com opt-out: só
--     o "não quero" da inscrição conta, não o bloqueio de quem é dono dela).
--
-- Casos:
--   n1  a relacionamentos_bloqueados() não tem execute para papel de fora; é invoker, stable e de search_path vazio
--   n2  ela devolve exatamente os 8 que têm de sair
--   n3  o membro lê exatamente os 6 que ficam, cada um na aba dele, e as 6 contagens batem
--   n4  controle negativo: sem o "não quero" (interesse neutro), o 601, o 602, o 603 e o 604 voltam, cada um na aba dele;
--       os outros não
--   n5  o mesmo com a resposta excluída no lugar de trocada
--   n6  a ler_relacionamentos usa o filtro único, sem regra de bloqueio própria
--   n7  a pessoas_bloqueadas() não mudou: a pessoa do 601 e a do 602 não estão nela (a Fila e o chat seguem iguais)

create function pg_temp.lidos(u uuid) returns text language plpgsql as $$
declare j jsonb; t text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.relacionamentos::text)::jsonb into j from cockpit.ler_relacionamentos('2026-12-15') x;
  execute 'reset role';
  select string_agg(l.aba || '=' || coalesce((select string_agg(x ->> 'relacionamento', '+' order by x ->> 'relacionamento')
                                              from jsonb_array_elements(j -> l.aba) x), '')
                    || '(' || (j #>> array['contagens', l.aba]) || ')', ' ' order by l.o)
         || ' ate_hoje/agendados/sem_data=' || concat_ws('/', j #>> '{contagens,retomar_ate_hoje}', j #>> '{contagens,retomar_agendados}', j #>> '{contagens,retomar_sem_data}') into t
  from unnest(array['retomar', 'com_vendas', 'historico']) with ordinality l(aba, o);
  return t;
end;
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  u uuid := '00000000-0000-4000-8000-000000070001';
  t text; falhas text; cond text;
  so_os_que_ficam constant text := 'retomar=611+613+615+616(4) com_vendas=612(1) historico=614(1) ate_hoje/agendados/sem_data=0/0/4';
  com_os_que_voltam constant text := 'retomar=601+604+611+613+615+616(6) com_vendas=602+612(2) historico=603+614(2) ate_hoje/agendados/sem_data=0/0/6';
begin
  insert into banco_central.pessoas (id, nome, chave, opt_out)
    select n, 'Pessoa ' || n || ' Teste', 'linkedin:teste-' || n, n in (5, 6, 7, 92)
    from unnest(array[1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 15, 16, 90, 91, 92]) n;
  insert into banco_central.inscricoes (id, pessoa_id, chave_contato, excluido_em) values
    (701, null, 'linkedin:solta-1', null), (702, 90, 'linkedin:teste-90', null),
    (703, null, 'linkedin:solta-3', '2026-12-01 12:00+00'), (704, 4, 'linkedin:teste-4', null),
    (705, 5, 'linkedin:teste-5', null),
    (711, null, 'linkedin:solta-11', null), (712, null, 'linkedin:solta-12', null),
    (714, 91, 'linkedin:teste-91', null), (715, 15, 'linkedin:teste-15', null),
    (707, 91, 'linkedin:teste-91b', null), (708, null, 'linkedin:solta-8', null), (716, 92, 'linkedin:teste-92', null),
    (799, null, 'linkedin:solta-99', null);  -- de nenhum relacionamento
  insert into banco_central.v_relacionamentos (id, pessoa_id, inscricao_id, situacao, criado_em) values
    (601, 1, 701, 'retomar', '2026-12-01 12:00+00'), (602, 2, 702, 'com_vendas', '2026-12-01 12:00+00'),
    (603, 3, 703, 'historico', '2026-12-01 12:00+00'), (604, 4, 704, 'retomar', '2026-12-01 12:00+00'),
    (605, 5, 705, 'retomar', '2026-12-01 12:00+00'),
    (611, 11, 711, 'retomar', '2026-12-01 12:00+00'), (612, 12, 712, 'com_vendas', '2026-12-01 12:00+00'),
    (613, 13, null, 'retomar', '2026-12-01 12:00+00'), (614, 14, 714, 'concluido', '2026-12-01 12:00+00'),
    (615, 15, 715, 'retomar', '2026-12-01 12:00+00'),
    (606, 6, null, 'retomar', '2026-12-01 12:00+00'), (607, 7, 707, 'concluido', '2026-12-01 12:00+00'),
    (608, 8, 708, 'concluido', '2026-12-01 12:00+00'), (616, 16, 716, 'retomar', '2026-12-01 12:00+00');
  update banco_central.v_relacionamentos set retomar_em = '2026-12-20' where id = 606;
  insert into banco_central.v_respostas (id, inscricao_id, tipo, interesse, excluido_em) values
    (1, 701, 'humana', 'nao', null), (2, 702, 'humana', 'nao', null), (3, 703, 'registro_time', 'nao', null),
    (4, 704, 'humana', 'nao', null), (5, 701, 'humana', 'interessado', null),  -- um "sim" antes não desfaz o "não"
    (11, 711, 'humana', 'interessado', null), (12, 711, 'humana', 'neutro', null), (13, 711, 'humana', 'indicou', null),
    (14, 711, 'automatica', null, null), (15, 712, 'humana', 'nao', '2026-12-02 12:00+00'),
    (16, null, 'humana', 'nao', null), (17, 714, 'humana', 'interessado', null), (18, 799, 'humana', 'nao', null);
  insert into banco_central.v_respostas (id, inscricao_id, tipo, interesse, recebida_em) values (8, 708, 'automatica', 'nao', '2026-11-20 12:00+00');
  insert into auth.users (id, email, email_confirmed_at, aud, role)
    values (u, 'teste-nao-quero@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at)
    values (gen_random_uuid(), u, 'google', 'teste-7-1', '{"email": "teste-nao-quero@motim.cc", "email_verified": true,
      "custom_claims": {"hd": "motim.cc"}}', now(), now());

  -- n1
  falhas := '';
  if not exists (select 1 from pg_proc f where f.oid = 'cockpit.relacionamentos_bloqueados()'::regprocedure
                 and not f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']) then
    falhas := falhas || ' não é invoker, stable e de search_path vazio;'; end if;
  if (select f.proacl is null or exists (select 1 from aclexplode(f.proacl) a where a.grantee <> f.proowner)
      from pg_proc f where f.oid = 'cockpit.relacionamentos_bloqueados()'::regprocedure) then
    falhas := falhas || ' execute para papel de fora;'; end if;
  r := r || jsonb_build_object('n1', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- n2
  select string_agg(b.relacionamento_id::text, ',' order by b.relacionamento_id) into t from cockpit.relacionamentos_bloqueados() b;
  r := r || jsonb_build_object('n2', case when t = '601,602,603,604,605,606,607,608' then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhum)') end);

  -- n3
  t := pg_temp.lidos(u);
  r := r || jsonb_build_object('n3', case when t = so_os_que_ficam then 'ok' else 'FALHOU: ' || coalesce(t, '(nada)') end);

  -- n6 e n7, antes de o n4 e o n5 mexerem nos dados
  cond := pg_get_functiondef('cockpit.ler_relacionamentos(date)'::regprocedure);
  r := r || jsonb_build_object('n6', case when strpos(cond, 'cockpit.relacionamentos_bloqueados()') > 0
      and strpos(cond, 'interesse') = 0 and strpos(cond, 'opt_out') = 0 and strpos(cond, 'bloqueio is not null') = 0
    then 'ok' else 'FALHOU' end);
  select string_agg(b.pessoa_id::text, ',' order by b.pessoa_id) into t from cockpit.pessoas_bloqueadas() b
  where b.pessoa_id is not null;
  r := r || jsonb_build_object('n7', case when t = '4,5,6,7,90,92' then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhuma)') end);

  -- n4
  update banco_central.v_respostas set interesse = 'neutro' where id in (1, 2, 3, 4);
  t := pg_temp.lidos(u);
  r := r || jsonb_build_object('n4', case when t = com_os_que_voltam then 'ok' else 'FALHOU: ' || coalesce(t, '(nada)') end);

  -- n5
  update banco_central.v_respostas set interesse = 'nao', excluido_em = '2026-12-10 12:00+00' where id in (1, 2, 3, 4);
  t := pg_temp.lidos(u);
  r := r || jsonb_build_object('n5', case when t = com_os_que_voltam then 'ok' else 'FALHOU: ' || coalesce(t, '(nada)') end);

  raise exception 'ENSAIO cockpit_7: %', r;
end;
$t$;
