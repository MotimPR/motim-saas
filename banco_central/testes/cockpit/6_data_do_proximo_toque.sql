-- Ensaio da data do próximo toque (cockpit_6, MOT-478): os dias úteis e o que a ler_fila_do_dia faz com eles.
-- Roda depois da cockpit_6, numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Só dados
-- INVENTADOS: pessoas "Pessoa <inscrição> Teste", uma conta teste-data@motim.cc e o dia 15/06/2026 (segunda-feira). As
-- datas são do passado porque a Fila limita o dia a hoje.
-- O acesso, a forma do JSON, o filtro de LGPD e as colunas que não podem sair são do 2_fila_do_dia.sql, que roda junto.
--
-- Casos ("ok" quando passa):
--   d1  dia_util: fim de semana, cada feriado de data fixa, os móveis e os vizinhos que contam
--   d2  os 4 móveis de 2024 a 2038 (e de 1954, 1981, 2049 e 2076) saem da Páscoa publicada de cada ano, e nenhum outro dia de semana sai a mais
--   d3  somar_dias_uteis: fim de semana, feriado fixo, móvel, virada do ano, zero, nulo, negativo e longo demais
--   d4  as duas funções são invoker, immutable, de search_path vazio e sem execute para papel de fora
--   d5  a Fila: passo, canal e data de cada inscrição do fixture
--   d6  as contagens, com o motivo de quem está sem data
--   d7  num sábado nada vence, e o que venceu antes segue atrasado
--   d8  bloqueado, "não quero" e cadência em pausa seguem fora, mesmo com toque enviado; nenhuma coluna a mais sai
--   d9  a ordem das atrasadas: quem respondeu, depois as até 30 dias, depois as paradas; o corte em 30 e 31 dias
do $t$
declare
  r jsonb := '{}'::jsonb;
  u uuid := '00000000-0000-4000-8000-0000000d0001';
  sentinela constant text := 'SENTINELA-NAO-PODE-SAIR';
  falhas text; x record; saida jsonb; sabado jsonb; achado jsonb; esperado jsonb; n int; t text; t_lida text; t_certa text;
begin
  -- d1
  falhas := '';
  for x in select * from (values
      ('2026-06-15', true), ('2026-06-12', true), ('2026-06-13', false), ('2026-06-14', false),   -- sex a seg
      ('2026-01-01', false), ('2026-04-21', false), ('2026-05-01', false), ('2026-09-07', false), ('2026-10-12', false),
      ('2026-11-02', false), ('2027-11-15', false), ('2026-11-20', false), ('2026-12-25', false),
      ('2026-01-02', true), ('2026-04-20', true), ('2026-04-22', true), ('2026-09-08', true), ('2026-12-24', true),
      ('2026-12-31', true), ('2026-07-09', true),                                    -- estadual (SP): conta
      ('2026-02-13', true), ('2026-02-16', false), ('2026-02-17', false), ('2026-02-18', true),   -- Carnaval e Cinzas
      ('2026-04-02', true), ('2026-04-03', false), ('2026-04-06', true),              -- Sexta-feira Santa
      ('2026-06-03', true), ('2026-06-04', false), ('2026-06-05', true)) v(dia, util)  -- Corpus Christi
  loop
    if cockpit.dia_util(x.dia::date) is distinct from x.util then falhas := falhas || ' ' || x.dia; end if;
  end loop;
  r := r || jsonb_build_object('d1', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- d2: a Páscoa publicada de cada ano
  falhas := '';
  for x in
    with pascoa(p) as (select unnest(array['2024-03-31', '2025-04-20', '2026-04-05', '2027-03-28', '2028-04-16',
                         '2029-04-01', '2030-04-21', '2031-04-13', '2032-03-28', '2033-04-17', '2034-04-09', '2035-03-25',
                         '2036-04-13', '2037-04-05', '2038-04-25',
                         -- os anos em que a última correção do cálculo muda a data
                         '1954-04-18', '1981-04-19', '2049-04-18', '2076-04-19']::date[])),
    moveis as (select p + d dia from pascoa, unnest(array[-48, -47, -2, 60]) d),
    dias as (select d::date dia from generate_series('1954-01-01'::date, '2076-12-31', '1 day') d
             where extract(isodow from d) < 6 and extract(year from d) in (select extract(year from p) from pascoa)
               and to_char(d, 'MM-DD') not in ('01-01', '04-21', '05-01', '09-07', '10-12', '11-02', '11-15', '11-20', '12-25'))
    select d.dia from dias d where cockpit.dia_util(d.dia) = exists (select 1 from moveis m where m.dia = d.dia)
  loop
    falhas := falhas || ' ' || x.dia;
  end loop;
  r := r || jsonb_build_object('d2', case when falhas = '' then 'ok' else 'FALHOU:' || left(falhas, 300) end);

  -- d3
  falhas := '';
  for x in select * from (values
      ('2026-06-15', 5, '2026-06-22'),   -- semana sem feriado: uma semana depois
      ('2026-06-12', 1, '2026-06-15'),   -- sexta: pula o fim de semana
      ('2026-06-13', 5, '2026-06-19'),   -- de sábado
      ('2026-10-09', 1, '2026-10-13'),   -- 12/10 numa segunda
      ('2026-02-12', 5, '2026-02-23'),   -- Carnaval
      ('2026-03-30', 5, '2026-04-07'),   -- Sexta-feira Santa
      ('2026-06-01', 5, '2026-06-09'),   -- Corpus Christi
      ('2025-12-24', 5, '2026-01-02'),   -- Natal e virada do ano
      ('2026-12-24', 5, '2027-01-04'),
      ('2026-06-15', 0, '2026-06-15'), ('2026-06-13', 0, '2026-06-15'), ('2026-04-03', 0, '2026-04-06'),
      ('2026-06-15', 366, null), (null, 5, null), ('2026-06-15', null, null)) v(dia, n, esperado)
  loop
    if x.n = 366 then
      if cockpit.somar_dias_uteis(x.dia::date, x.n) is null then falhas := falhas || ' 366 recusado;'; end if;
    elsif cockpit.somar_dias_uteis(x.dia::date, x.n) is distinct from x.esperado::date then
      falhas := falhas || ' ' || coalesce(x.dia, 'nulo') || '+' || coalesce(x.n::text, 'nulo') || ' deu '
        || coalesce(cockpit.somar_dias_uteis(x.dia::date, x.n)::text, 'nulo') || ';';
    end if;
  end loop;
  foreach n in array array[-1, 367] loop
    begin
      perform cockpit.somar_dias_uteis('2026-06-15', n);
      falhas := falhas || ' aceitou ' || n || ';';
    exception when invalid_parameter_value then null;
    end;
  end loop;
  r := r || jsonb_build_object('d3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- d4
  select count(*) into n from pg_proc f
  where f.oid in ('cockpit.dia_util(date)'::regprocedure, 'cockpit.somar_dias_uteis(date,integer)'::regprocedure)
    and not f.prosecdef and f.provolatile = 'i' and f.proconfig = array['search_path=""'] and f.proacl is not null
    and not exists (select 1 from aclexplode(f.proacl) a where a.grantee <> f.proowner);
  r := r || jsonb_build_object('d4', case when n = 2 then 'ok' else 'FALHOU: ' || n || ' de 2' end);

  -- o fixture da Fila. Em produção dias é smallint[]; o banco mínimo dos outros ensaios tem text[]
  alter table banco_central.v_cadencias alter column dias type smallint[] using null;
  insert into banco_central.v_estrategias (id, codigo, situacao) values (1, 'est_a', 'em_andamento');
  insert into banco_central.v_cadencias (id, estrategia_id, situacao, nome, dias, ordem_canais, n_toques) values
    (10, 1, 'em_andamento', sentinela, null, null, null),                         -- como as 14 de produção
    (11, 1, 'em_andamento', sentinela, null, null, null),                         -- sem nenhuma copy
    (12, 1, 'em_andamento', sentinela, '{1,4,11}', '{LinkedIn,E-mail,"  "}', 3),  -- com o ritmo preenchido
    (13, 1, 'em_pausa',     sentinela, null, null, null),
    (14, 1, 'em_andamento', sentinela, '{5,5,2,90}', null, null);                 -- ritmo que não serve: vale 5
  insert into banco_central.v_copies (id, cadencia_id, toque_n, canal, texto, assunto, excluido_em) values
    (1, 10, 1, 'LinkedIn', sentinela, sentinela, null),      -- falta a copy do toque 2, como na Superminas
    (2, 10, 3, '  ',       sentinela, sentinela, null),      -- canal em branco: vale o da outra variação
    (3, 10, 3, 'E-mail',   sentinela, sentinela, null),
    (4, 10, 4, 'Telefone', sentinela, sentinela, null),
    (5, 10, 5, 'WhatsApp', sentinela, sentinela, null),
    (6, 10, 2, 'EXCLUIDA', sentinela, sentinela, now()),     -- excluída: não dá canal
    (7, 10, 9, 'EXCLUIDA', sentinela, sentinela, now()),     -- excluída: não estica a cadência
    (8, 12, 2, 'WhatsApp', sentinela, sentinela, null),      -- ordem_canais vem antes
    (9, 12, 3, 'Telefone', sentinela, sentinela, null),
    (10, 12, 6, 'E-mail',  sentinela, sentinela, null);      -- além de n_toques: não conta

  insert into banco_central.pessoas (id, nome, opt_out)
    select i, 'Pessoa ' || i || ' Teste', i = 190 from generate_series(100, 199) i;
  insert into banco_central.v_inscricoes (id, cadencia_id, pessoa_id, andamento)
    select i, case when i in (105, 106) then 11 when i in (114, 115, 116) then 12 when i in (117, 118, 119) then 14
                   when i = 192 then 13 else 10 end, i, 'Em trabalho'
    from unnest(array[100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119,
                      120, 121, 123, 124, 125, 126, 127, 128, 129, 190, 191, 192]) i;
  insert into banco_central.inscricoes (id, cadencia_id, pessoa_id, andamento)
    select id, cadencia_id, pessoa_id, andamento from banco_central.v_inscricoes;

  insert into banco_central.v_toques (id, inscricao_id, toque_n, canal, envio, enviado_em, excluido_em) values
    (1,  100, 1, 'LinkedIn', 'enviado',     '2025-12-24 15:00+00', null),
    (2,  101, 2, 'E-mail',   'enviado',     '2026-03-30 15:00+00', null),
    (3,  102, 3, 'E-mail',   'enviado',     '2026-02-12 15:00+00', null),
    (4,  102, 4, 'Telefone', 'nao_enviado', null, null),                       -- pulado
    (5,  103, 5, 'WhatsApp', 'enviado',     '2026-05-04 15:00+00', null),      -- era a última copy
    (6,  104, 4, 'Telefone', 'enviado',     '2026-05-04 15:00+00', null),
    (7,  104, 5, 'WhatsApp', 'suspenso',    null, null),                       -- pulado, e não há outra
    (8,  105, 7, 'Telefone', 'enviado',     '2026-06-03 02:00+00', null),      -- 02/06 23:00 em São Paulo
    (9,  107, 2, 'Telefone', 'planejado',   '2026-05-05 15:00+00', null),      -- ficou para trás
    (10, 107, 3, 'E-mail',   'enviado',     '2026-05-08 15:00+00', null),
    (11, 108, 2, 'Telefone', 'planejado',   '2026-05-05 15:00+00', null),      -- "sem conexão": vale
    (12, 108, 3, 'E-mail',   'enviado',     '2026-05-08 15:00+00', null),
    (13, 109, 2, 'Telefone', 'planejado',   '2026-05-05 15:00+00', null),      -- outra anotação: não vale
    (14, 109, 3, 'E-mail',   'enviado',     '2026-05-08 15:00+00', null),
    (15, 110, 2, 'Telefone', 'planejado',   '2026-05-05 15:00+00', null),      -- "sem conexão" excluída: não vale
    (16, 110, 3, 'E-mail',   'enviado',     '2026-05-08 15:00+00', null),
    (17, 111, 1, 'LinkedIn', 'planejado',   '2026-06-13 15:00+00', null),      -- sábado: vence na segunda
    (18, 112, 3, 'E-mail',   'enviado',     '2026-06-10 15:00+00', null),
    (19, 112, 4, 'Telefone', 'planejado',   '2026-06-10 12:00+00', null),      -- mesmo dia, toque maior: vale
    (20, 113, 3, 'E-mail',   'enviado',     '2026-05-08 12:00+00', null),
    (21, 113, 2, 'Telefone', 'planejado',   '2026-05-08 15:00+00', null),      -- mesmo dia, toque menor: não vale
    (22, 114, 1, 'LinkedIn', 'enviado',     '2026-06-01 15:00+00', null),
    (23, 115, 2, 'E-mail',   'enviado',     '2026-05-20 15:00+00', null),
    (24, 116, 3, 'Telefone', 'enviado',     '2026-05-20 15:00+00', null),      -- chegou a n_toques
    (25, 117, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (26, 118, 2, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (27, 119, 3, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (28, 120, 0, 'LinkedIn', 'enviado',     '2026-06-08 15:00+00', null),      -- só o convite: vence no dia
    (29, 121, 1, 'LinkedIn', 'enviado',     '2026-06-10 15:00+00', null),      -- vence depois do dia
    (30, 123, 1, 'LinkedIn', 'enviado',     '2026-05-25 15:00+00', null),
    (31, 123, 2, 'E-mail',   'enviado',     '2026-06-01 15:00+00', now()),     -- envio excluído
    (32, 124, 4, 'Telefone', 'enviado',     '2026-05-04 15:00+00', null),
    (33, 124, 3, 'E-mail',   'enviado',     '2026-05-11 15:00+00', null),      -- fora de ordem
    (34, 125, null, 'E-mail', 'enviado',    '2026-05-11 15:00+00', null),      -- toque sem número
    (35, 126, 2, 'E-mail',   'enviado',     '2026-05-11 15:00+00', null),
    (36, 126, 3, 'E-mail',   'nao_enviado', null, now()),                      -- não enviado excluído: não pula
    (37, 127, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (38, 127, 2, 'Telefone', 'planejado',   null, null),                       -- planejado sem data: vale a regra
    (42, 128, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (43, 128, 2, 'Telefone', 'suspenso',    '2026-05-20 15:00+00', null),      -- suspenso com data: não é planejado
    (44, 129, 2, 'Telefone', 'planejado',   '2026-05-05 15:00+00', null),      -- ficou para trás
    (45, 129, 3, 'E-mail',   'planejado',   '2026-05-06 15:00+00', null),      -- "sem conexão" é deste, não do 2
    (46, 129, 4, 'Telefone', 'enviado',     '2026-05-08 15:00+00', null),
    (39, 190, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (40, 191, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null),
    (41, 192, 1, 'LinkedIn', 'enviado',     '2026-05-11 15:00+00', null);
  insert into banco_central.v_respostas (id, inscricao_id, toque_id, tipo, resumo, interesse, excluido_em) values
    (1, 108, 11, 'registro_time', 'Sem conexão.', null, null),
    (2, 109, 13, 'registro_time', sentinela, null, null),
    (3, 110, 15, 'registro_time', 'Sem conexão', null, now()),
    (4, 107, 9,  'humana',        'Sem conexão', null, null),     -- só a anotação do time conta como ligação perdida
    (5, 113, 11, 'humana',        sentinela, null, null),
    (7, 129, 45, 'registro_time', 'sem conexão', null, null),
    (6, 191, 40, 'humana',        sentinela, 'nao', null);

  insert into auth.users (id, email, email_confirmed_at, aud, role)
    values (u, 'teste-data@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u, 'google', 'teste-d-1',
     '{"email": "teste-data@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select f.fila into saida from cockpit.ler_fila_do_dia('2026-06-15') f;
  select f.fila into sabado from cockpit.ler_fila_do_dia('2026-06-13') f;
  -- d9: 18/05/2026 está a 30 dias do dia 17/06 e a 31 do dia 18/06
  falhas := '';
  for t in select unnest(array['2026-06-15', '2026-06-17', '2026-06-18']) loop
    select string_agg(i ->> 'inscricao', ',' order by o),
           string_agg(i ->> 'inscricao', ',' order by case when (i ->> 'respondeu')::boolean then 0 else 1 end,
             case when (i ->> 'dias_de_atraso')::int <= 30 then 0 else 1 end, i ->> 'vence_em', (i ->> 'cadencia')::int,
             (i ->> 'passo')::int nulls last, (i ->> 'inscricao')::int),
           count(distinct ((i ->> 'respondeu')::boolean, (i ->> 'dias_de_atraso')::int > 30))
      into t_lida, t_certa, n
      from cockpit.ler_fila_do_dia(t::date) f, jsonb_array_elements(f.fila -> 'atrasadas') with ordinality e(i, o);
    if t_lida is distinct from t_certa or t_lida is null or n < 3 then
      falhas := falhas || ' ' || t || ': ' || coalesce(t_lida, '(vazia)') || ' em vez de ' || coalesce(t_certa, '(vazia)')
        || ', grupos ' || n || ';';
    end if;
  end loop;
  execute 'reset role';
  r := r || jsonb_build_object('d9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- d5: {inscrição: [passo, canal, data]}
  select jsonb_object_agg(i ->> 'inscricao', jsonb_build_array(i -> 'passo', i -> 'canal', i -> 'vence_em')) into achado
  from jsonb_array_elements((saida -> 'vence_hoje') || (saida -> 'atrasadas')) i;
  esperado := '{
    "100": [2, "sem canal", "2026-01-02"], "101": [3, "E-mail", "2026-04-07"], "102": [5, "WhatsApp", "2026-02-23"],
    "105": [8, "sem canal", "2026-06-10"], "107": [4, "Telefone", "2026-05-15"], "108": [2, "Telefone", "2026-05-05"],
    "109": [4, "Telefone", "2026-05-15"], "110": [4, "Telefone", "2026-05-15"], "111": [1, "LinkedIn", "2026-06-15"],
    "112": [4, "Telefone", "2026-06-10"], "113": [4, "Telefone", "2026-05-15"], "114": [2, "E-mail", "2026-06-05"],
    "115": [3, "Telefone", "2026-05-29"], "117": [2, "sem canal", "2026-05-18"], "118": [3, "sem canal", "2026-05-18"],
    "119": [4, "sem canal", "2026-05-18"], "120": [1, "LinkedIn", "2026-06-15"], "123": [2, "sem canal", "2026-06-01"],
    "124": [5, "WhatsApp", "2026-05-18"], "125": [null, "sem canal", "2026-05-18"], "126": [3, "E-mail", "2026-05-18"],
    "127": [2, "sem canal", "2026-05-18"],
    "128": [3, "E-mail", "2026-05-18"], "129": [3, "E-mail", "2026-05-06"]}';
  select string_agg(coalesce(a.key, e.key) || ': ' || coalesce(a.value::text, 'fora') || ' em vez de '
                    || coalesce(e.value::text, 'fora'), '; ') into falhas
  from jsonb_each(coalesce(achado, '{}')) a full join jsonb_each(esperado) e on e.key = a.key
  where a.value is distinct from e.value;
  r := r || jsonb_build_object('d5', case when falhas is null then 'ok' else 'FALHOU: ' || falhas end);

  -- d6
  r := r || jsonb_build_object('d6', case when
      saida -> 'contagens' = '{"ativas": 29, "vence_hoje": 2, "atrasadas": 22, "sem_data": 4, "depois_do_dia": 1}'
      and saida -> 'sem_data_por_motivo' = '{"nenhum_toque": 1, "cadencia_terminada": 3}'
    then 'ok' else 'FALHOU: ' || (saida -> 'contagens')::text || (saida -> 'sem_data_por_motivo')::text end);

  -- d7: no sábado 13/06, a do dia 15 ainda não venceu
  r := r || jsonb_build_object('d7', case when sabado -> 'vence_hoje' = '[]'
      and sabado -> 'contagens' = '{"ativas": 29, "vence_hoje": 0, "atrasadas": 22, "sem_data": 4, "depois_do_dia": 3}'
    then 'ok' else 'FALHOU: ' || (sabado -> 'contagens')::text end);

  -- d8
  falhas := '';
  for t in select unnest(array['Pessoa 190 Teste', 'Pessoa 191 Teste', 'Pessoa 192 Teste', sentinela, 'EXCLUIDA']) loop
    if strpos(saida::text, t) > 0 then falhas := falhas || ' ' || t || ';'; end if;
  end loop;
  if strpos(saida::text, 'Pessoa 100 Teste') = 0 then falhas := falhas || ' controle: a 100 sumiu;'; end if;
  r := r || jsonb_build_object('d8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO cockpit_6: %', r;
end;
$t$;
