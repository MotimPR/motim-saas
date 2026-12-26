-- MOT-585 (repositorio_24): o que ficou das revisões da repositorio_21 e da repositorio_23. Roda sobre a cadeia inteira de
-- migrações, num banco descartável, e chama as funções de verdade. Só dado inventado.
--
-- A tabela aba faz o papel da planilha, como no ensaio 6: cada linha é um contato com um toque e uma resposta, e mudar a
-- linha é editar a Central. A coluna avisa diz o que a carga do dia tem de avisar naquela linha. Partes:
--   1 as palavras são as da repositorio_23, menos o corte novo da negação   2 a leitura anterior da rotina, nos sete dias da semana
--   3 o "não quero" da fila, que só cai com interesse claro na Copies        4 a cópia: a marca à mão e o "agora"
--   5 o aviso que sai uma vez: a segunda cópia do dia, a da tarde e a do dia seguinte
--   6 a célula de aprovação vazia   7 duas sessões ao mesmo tempo   8 o envio do Cockpit com data   9 o acesso e as travas
-- O roda.sh passa as migrações em MIGRACAO_24 e MIGRACAO_23. Mutantes: mutantes_7.py.
\set ON_ERROR_STOP on
\set mig `cat "$MIGRACAO_24"`
\set mig23 `cat "$MIGRACAO_23"`
select set_config('teste.mig', :'mig', false) is not null and set_config('teste.mig23', :'mig23', false) <> '' as migracao_lida \gset
\if :migracao_lida
\else
  \quit 3
\endif

create temp table aba (n int primary key, analise text, avisa text, texto text default 'Resposta de teste', perfil text, celula text default 'T',
                       lido text, roteiro text, aprovacao text default 'Aprovado', envio text default 'enviado', na_fila boolean default false);
create temp table copia_da_aba (n smallint primary key, texto text default 'Copy 1', aprovacao text);

create function pg_temp.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
create function pg_temp.payload() returns jsonb language sql as $$
  select jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_585', 'nome', 'Estratégia de teste', 'situacao', 'em_andamento', 'aba_central', 'Aba de teste')),
    'abas_lidas', '["Aba de teste"]'::jsonb, 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_585', 'cadencia_padrao', 'Cadência B',
      'copies', coalesce((select jsonb_agg(jsonb_build_object('cadencia', 'Cadência B', 'toque_n', n, 'texto', texto, 'canal', 'LinkedIn', 'aprovacao', aprovacao,
                  'ref', 'Aba de teste!C' || n) order by n) from copia_da_aba), '[]'::jsonb),
      'inscricoes', (select jsonb_agg(jsonb_build_object('cadencia', 'Cadência B', 'nome', 'Pessoa ' || n, 'empresa', 'Empresa Teste',
        'andamento', 'Em trabalho', 'slug', perfil, 'ref', 'Aba de teste!P' || n,
        'toques', jsonb_build_array(jsonb_build_object('nome', 'Toque 1', 'toque_n', 1, 'texto', coalesce(roteiro, 'Roteiro ' || n), 'canal', 'LinkedIn',
          'aprovacao', aprovacao, 'envio', envio, 'enviado_em', case when envio = 'enviado' then pg_temp.hoje() - 3 end, 'ref', 'Aba de teste!' || celula || n,
          'resposta', case when texto is not null then jsonb_build_object('texto', texto, 'data', pg_temp.hoje() - 2, 'analise', analise, 'interesse', lido) end))) order by n)
        from aba)))) $$;
-- a aba da fila: a mesma observação para todos, um toque há três dias e uma resposta há dois
create function pg_temp.linhas_da_fila() returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('id', '', 'campos', jsonb_build_object('andamento', 'respondeu', 'primeiro_toque', '',
           'linkedin', 'https://www.linkedin.com/in/' || p.perfil,
           'observacao', to_char(pg_temp.hoje() - 3, 'DD/MM') || E' · LinkedIn 1 enviado\n' || to_char(pg_temp.hoje() - 2, 'DD/MM') || ' · Respondeu (texto de teste)')) order by p.perfil)
    from (select substring(chave from 10) perfil from banco_central.pessoas where chave like 'linkedin:teste-585-%') p $$;
create function pg_temp.confere(p_nome text, p_veio text, p_esperado text) returns void language plpgsql as $$
begin
  if p_veio is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, p_veio, p_esperado; end if;
end $$;
-- roda a cópia do dia (e a fila, na ordem da produção) e compara tudo o que a carga avisa com a coluna avisa. Devolve as contagens da fila
create function pg_temp.dia(p_dia text, p_fila boolean default false, p_divergencia boolean default false) returns jsonb language plpgsql as $$
declare r jsonb; f jsonb; v_carga banco_central.cargas%rowtype; v record; v_esperado int := 0;
begin
  r := banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-585');
  select * into v_carga from banco_central.cargas where id = (r->>'carga_id')::bigint;
  perform pg_temp.confere(p_dia || ', avisos que a carga devolve', r->>'avisos', jsonb_array_length(v_carga.resumo->'avisos')::text);
  if p_fila then
    f := banco_central.fila_grava_cadencia('Fila | Teste 585', pg_temp.linhas_da_fila(), v_carga.id, false)->'contagens';
    select * into v_carga from banco_central.cargas where id = v_carga.id;
    perform pg_temp.confere(p_dia || ', as contagens da fila na carga', (v_carga.resumo#>'{filas,Fila | Teste 585,contagens}')::text, f::text);
  end if;
  for v in select b.*, (select string_agg(x->>'tipo', ' ' order by x->>'tipo') from jsonb_array_elements(v_carga.resumo->'avisos') x
                         where x->>'ref' = 'Aba de teste!' || b.celula || b.n) veio from aba b order by b.n loop
    if v.veio is distinct from v.avisa then
      raise exception 'FALHOU % (linha %, "%"): avisou %, esperado %', p_dia, v.n, v.analise, coalesce(v.veio, 'nada'), coalesce(v.avisa, 'nada');
    end if;
    v_esperado := v_esperado + coalesce(array_length(string_to_array(v.avisa, ' '), 1), 0);
  end loop;
  perform pg_temp.confere(p_dia || ', total de avisos', jsonb_array_length(v_carga.resumo->'avisos')::text, v_esperado::text);
  perform pg_temp.confere(p_dia || ', situação da carga', v_carga.situacao, case when p_divergencia then 'com_divergencia' when v_esperado > 0 then 'com_aviso' else 'ok' end);
  -- só o tipo e a célula: nem nome, nem texto, nem id. E a visão que a rotina lê mostra os avisos, e não os ids guardados
  if exists (select 1 from jsonb_array_elements(v_carga.resumo->'avisos') x where (select string_agg(k, ' ' order by k) from jsonb_object_keys(x) k) <> 'ref tipo') then
    raise exception 'FALHOU %: aviso com outro campo: %', p_dia, v_carga.resumo->'avisos';
  end if;
  if exists (select 1 from banco_central.v_copia_diaria_ultima u where u.avisos is distinct from v_carga.resumo->'avisos' or to_jsonb(u)::text like '%avisos_de_um_dia%') then
    raise exception 'FALHOU %: a visão que a rotina lê', p_dia;
  end if;
  return f;
end $$;
create view pg_temp.resposta as
  select b.n, r.id, r.interesse, r.atualizado_por, r.fonte, i.pessoa_id from aba b
    join banco_central.inscricoes i on i.excluido_em is null
     and i.chave_contato = coalesce('linkedin:' || b.perfil, 'nome:pessoa ' || b.n || '|empresa teste')
    join banco_central.respostas r on r.inscricao_id = i.id and r.excluido_em is null;
create function pg_temp.le(p_n int) returns text language sql as $$ select coalesce(interesse, '-') from pg_temp.resposta where n = p_n and fonte = 'central' $$;
create function pg_temp.bloqueada(p_n int) returns text language sql as $$
  select (exists (select 1 from cockpit.pessoas_bloqueadas() b join banco_central.pessoas p on p.id = b.pessoa_id join aba on p.chave = 'linkedin:' || aba.perfil where aba.n = p_n))::text $$;
-- alguém marca o interesse no banco. Sem p_quem, é uma pessoa
create function pg_temp.marca(p_n int, p_interesse text, p_fonte text default 'central', p_quem text default 'time@teste') returns void language plpgsql as $$
declare k int;
begin
  perform set_config('app.usuario', p_quem, true);
  update banco_central.respostas set interesse = p_interesse where id in (select id from pg_temp.resposta where n = p_n and fonte = p_fonte);
  get diagnostics k = row_count;
  perform pg_temp.confere('preparo, resposta da linha ' || p_n || ' (' || p_fonte || ')', k::text, '1');
end $$;
-- as cópias feitas até aqui passam a ser de p_segundos depois da leitura do dia útil anterior (negativo: antes dela)
create function pg_temp.cargas_de(p_segundos int, p_de bigint default null, p_ate bigint default null) returns void language sql as $$
  update banco_central.cargas set iniciada_em = banco_central.leitura_anterior_da_rotina(pg_temp.hoje()) + make_interval(secs => p_segundos)
   where id between coalesce(p_de, id) and coalesce(p_ate, id) $$;

-- 1. As palavras --------------------------------------------------------------------------------------------------------------
do $t$
declare m text := current_setting('teste.mig23'); v_nega text; v_recusa text[];
begin
  v_nega := (regexp_match(m, 'c_nega constant text := ''([^'']*)'';'))[1];
  v_recusa := regexp_match(m, 'c_recusa constant text := ''([^'']*)'' \|\| c_nega \|\| ''([^'']*)'';');
  perform pg_temp.confere('palavras, claro', banco_central.padrao_da_analise('claro'), (regexp_match(m, 'c_claro constant text := ''([^'']*)'';'))[1]);
  perform pg_temp.confere('palavras, duvida', banco_central.padrao_da_analise('duvida'), (regexp_match(m, 'c_duvida constant text := ''([^'']*)'';'))[1]);
  perform pg_temp.confere('palavras, recusa_que_segura', banco_central.padrao_da_analise('recusa_que_segura'), v_recusa[1] || v_nega || v_recusa[2]);
  perform pg_temp.confere('palavras, nega', replace(banco_central.padrao_da_analise('nega'), '|agora|hoje', ''), v_nega);
  perform pg_temp.confere('palavras, recusa', replace(banco_central.padrao_da_analise('recusa'), '|agora|hoje', ''), v_recusa[1] || v_nega || v_recusa[2]);
  raise notice 'palavras: as da repositorio_23, e o corte novo só no que avisa';
end $t$;

-- 2. A leitura anterior da rotina: 21/12/2026 é segunda -----------------------------------------------------------------------
do $t$
declare v record;
begin
  for v in select * from (values ('2026-12-21', '18/12'), ('2026-12-22', '21/12'), ('2026-12-23', '22/12'), ('2026-12-24', '23/12'),
                                 ('2026-12-25', '24/12'), ('2026-12-26', '25/12'), ('2026-12-27', '25/12')) x(dia, esperado) loop
    perform pg_temp.confere('leitura anterior a ' || v.dia,
      to_char(banco_central.leitura_anterior_da_rotina(v.dia::date) at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'), v.esperado || ' 07:50');
  end loop;
  raise notice 'leitura anterior da rotina: os sete dias da semana';
end $t$;

-- 3. O "não quero" da fila ------------------------------------------------------------------------------------------------------
-- Alguém marca o "não quero" na resposta que a fila gravou, a Copies traz a mesma resposta, e a fila troca uma pela outra
insert into aba (n, analise) values (1, 'Vai ver com o time'), (2, 'Recusou');   -- a 2 não está na fila
do $t$ begin perform pg_temp.dia('a cadência nasce'); end $t$;
insert into banco_central.abas_fila (aba, tipo, cadencia_id, codigo_sinal, passos, ligada)
select 'Fila | Teste 585', 'cadencia', id, 'S01', '[{"rotulo": "LinkedIn 1", "toque_n": 1, "canal": "LinkedIn"}]', true from banco_central.cadencias where nome = 'Cadência B';
create temp table da_fila (n int, analise text, lido text, avisa text, fica text, bloqueada boolean);
insert into da_fila values
  (100, 'Interessado em conversar', null, 'nao_quero_retirado', 'interessado', false),
  (101, 'Disponível na quinta', 'interessado', 'possivel_interesse', 'nao', true),   -- só o leitor chama de interesse
  (102, 'Indicou a colega', null, null, 'nao', true),
  (103, 'Interessado? Não', null, 'possivel_interesse', 'nao', true),                -- põe o interesse em dúvida
  (104, 'Interesse inicial, depois recusou', null, 'possivel_interesse', 'nao', true),
  -- na Copies, alguém marca à mão antes de a fila passar
  (105, 'Vamos conversar em janeiro', null, 'possivel_interesse', 'nao', true),      -- "interessado", sem interesse claro na análise
  (106, 'Interessado em ver', null, null, 'nao', true),                              -- "não quero" também lá: fica com o autor de lá
  (107, 'Interessado, sim', null, null, 'nao', true),                                -- "neutro"
  (108, 'Interessado mesmo', null, null, 'interessado', false),                      -- na fila ninguém marcou "não quero"
  (109, 'Interessado na proposta', null, null, 'interessado', true),                 -- a linha dá erro no meio: nada muda, nem avisa
  (114, 'Disponível na sexta', 'interessado', 'possivel_interesse', 'nao', true),    -- ninguém mexe: no dia seguinte, a regra de sete dias
  (113, 'Interessado, talvez', null, null, 'nao', true),                             -- apagou o interesse
  (110, 'Recusou', null, null, 'nao', true);                                         -- muda para interesse no mesmo dia da passagem
insert into banco_central.pessoas (chave, nome, cargo, linkedin_url, fontes)
select 'linkedin:teste-585-' || n, 'Pessoa ' || n, 'CMO', 'https://www.linkedin.com/in/teste-585-' || n, array['teste'] from da_fila;
do $t$ begin
  -- a fila grava as respostas, e só depois elas entram na Copies
  perform pg_temp.confere('a fila grava as respostas', banco_central.fila_grava_cadencia('Fila | Teste 585', pg_temp.linhas_da_fila(), null, false)#>>'{contagens,respostas_novas}', '13');
  update banco_central.respostas r set interesse = 'nao' from banco_central.inscricoes i
   where i.id = r.inscricao_id and r.fonte = 'central_fila' and i.chave_contato <> 'linkedin:teste-585-108';
end $t$;
-- a 100 sozinha primeiro: a carga termina "ok", e é o aviso da fila que a muda
insert into aba (n, analise, lido, avisa, perfil) select n, analise, lido, avisa, 'teste-585-' || n from da_fila where n = 100;
do $t$ begin
  perform pg_temp.confere('a 100 na fila, antes', pg_temp.bloqueada(100), 'true');
  perform pg_temp.dia('fila, só a 100', true);
  perform pg_temp.confere('a 100, depois', pg_temp.le(100) || ' ' || pg_temp.bloqueada(100), 'interessado false');
end $t$;
-- as outras: a cópia grava a resposta da Copies, alguém marca à mão, a coluna muda de lugar, e no dia seguinte a fila passa
insert into aba (n, analise, lido, perfil) select n, analise, lido, 'teste-585-' || n from da_fila where n > 100;
update aba set avisa = null where n = 100;
do $t$ begin
  perform pg_temp.cargas_de(-1);
  perform pg_temp.dia('as outras entram na Copies');
  perform pg_temp.marca(105, 'interessado'), pg_temp.marca(106, 'nao'), pg_temp.marca(107, 'neutro'), pg_temp.marca(113, null);
end $t$;
-- a 109: o apagar da resposta da fila falha depois de a passagem já ter decidido
create function pg_temp.falha() returns trigger language plpgsql as $$ begin raise exception 'erro de teste'; end $$;
do $t$ begin
  execute format('create trigger a_teste_585 before delete on banco_central.respostas for each row when (old.id = %s) execute function pg_temp.falha()',
                 (select id from pg_temp.resposta where n = 109 and fonte = 'central_fila'));
end $t$;
update aba a set avisa = d.avisa, celula = 'AA' from da_fila d where d.n = a.n and a.n > 100;
update aba set analise = 'Interessado de novo', avisa = 'nao_quero_retirado' where n = 110;   -- a carga e a fila tiram, e o aviso é um
update da_fila set fica = 'interessado', bloqueada = false where n = 110;
update aba set analise = 'Interessado', avisa = 'nao_quero_retirado' where n = 2;   -- só a carga tira: a fila guarda os dela sem apagar este
do $t$
declare v record; f jsonb; v_carga bigint := (select max(id) from banco_central.cargas); v_antes text := (select md5(c::text) from banco_central.cargas c where id = v_carga);
begin
  -- a conferência conta as mesmas trocas, e não grava nem avisa
  perform pg_temp.confere('a conferência', banco_central.fila_grava_cadencia('Fila | Teste 585', pg_temp.linhas_da_fila(), v_carga, true)#>>'{contagens,respostas_trocadas}', '12');
  perform pg_temp.confere('a conferência não muda a carga', (select md5(c::text) from banco_central.cargas c where id = v_carga), v_antes);
  f := pg_temp.dia('a fila passa', true);
  perform pg_temp.confere('a fila passa, trocadas e com erro', concat_ws(' ', f->>'respostas_trocadas', f->>'erro_na_linha', f->>'nao_quero_mantido'), '11 1 0');
  for v in select * from da_fila where n > 100 loop
    perform pg_temp.confere('a fila passa, linha ' || v.n || ', "' || v.analise || '"', pg_temp.le(v.n) || ' ' || pg_temp.bloqueada(v.n), v.fica || ' ' || v.bloqueada);
  end loop;
  perform pg_temp.confere('a marca da Copies fica com o autor dela', (select atualizado_por from pg_temp.resposta where n = 106), 'time@teste');
end $t$;
-- a segunda cópia do mesmo dia: a fila já passou, e os avisos continuam, uma vez cada. A linha com erro agora vai
drop trigger a_teste_585 on banco_central.respostas;
update aba set avisa = 'nao_quero_retirado' where n = 109;
do $t$ begin
  perform pg_temp.confere('a segunda cópia, trocadas', pg_temp.dia('a segunda cópia do dia, com a fila', true)->>'respostas_trocadas', '1');
  perform pg_temp.confere('a 109, depois', pg_temp.le(109) || ' ' || pg_temp.bloqueada(109), 'interessado false');
end $t$;
-- no dia seguinte, o que a fila avisou não volta. A 114 avisa pela regra de sete dias da carga: está bloqueada, e o leitor da
-- Central chama a análise de interesse. A 101 e a 103 escrevem Interessado, e saem
update aba set avisa = null where n <> 114;
update aba set analise = 'Interessado', avisa = 'nao_quero_retirado' where n in (101, 103);   -- passou pela fila: não é marca à mão
do $t$ begin
  perform pg_temp.cargas_de(-1);
  perform pg_temp.dia('o dia seguinte da fila', true);
  perform pg_temp.confere('a 101 e a 103 escrevem Interessado', pg_temp.le(101) || ' ' || pg_temp.le(103) || ' ' || pg_temp.bloqueada(101), 'interessado interessado false');
  raise notice 'fila: só interesse claro na Copies derruba o "não quero", e a carga avisa uma vez';
end $t$;

-- 4. A cópia --------------------------------------------------------------------------------------------------------------------
update aba set avisa = null where n <> 114;   -- nela, os sete dias ainda correm
insert into aba (n, analise, avisa) values
  -- "agora" e "hoje" encerram a negação. A 12 é o efeito aceito; antes da negação, os dois não mudam nada
  (10, 'Não tinha verba agora tem interesse', 'possivel_interesse'), (11, 'Não podia falar hoje tem interesse', 'possivel_interesse'),
  (12, 'Não tem hoje interesse', 'possivel_interesse'), (13, 'Agora não tem interesse', 'possivel_recusa'), (14, 'Hoje não tem interesse', 'possivel_recusa'),
  (20, 'Recusou', null), (21, 'Recusou', null), (22, 'Recusou', null), (23, 'Recusou', null), (24, 'Recusou', null), (25, 'Recusou', null), (26, 'Recusou', null),
  (27, 'Vai ver com o time', null), (28, 'Recusou', null),
  (30, 'Interessado, mas não pode essa semana', null), (31, 'Interessado, mas não pode essa semana', null), (32, 'Interessado', null),
  (33, 'Interesse inicial, depois recusou', 'possivel_recusa'), (34, 'Interessado, mas não pode essa semana', null),
  (18, 'Não tem hoje interesse', 'possivel_interesse'), (19, 'Vai ver com o time', null), (29, 'Vai ver com o time', null),
  (35, 'Não tem hoje interesse', 'possivel_interesse');
-- a frase da 12 em resposta com interesse lido: o possível interesse não sai, e a possível recusa continua. O lido é o do parser.ts
insert into aba (n, analise, lido, avisa) values
  (15, 'Reunião marcada, mas não tem agora interesse', null, 'possivel_recusa'), (16, 'Disponível na quinta, mas não tem hoje interesse', 'interessado', 'possivel_recusa'),
  (17, 'Indicou a colega, não está agora interessado', 'indicou', 'possivel_recusa');
do $t$ begin
  perform pg_temp.cargas_de(-1);
  perform pg_temp.dia('dia 1');
  perform pg_temp.marca(30, 'nao'), pg_temp.marca(32, 'nao'), pg_temp.marca(33, 'nao'), pg_temp.marca(34, 'nao'), pg_temp.marca(29, 'nao'), pg_temp.marca(35, 'nao'),
          pg_temp.marca(18, 'interessado'),   -- alguém leu o aviso da 18 e decidiu
          -- foi a fila que passou
          pg_temp.marca(31, 'nao', 'central', 'cópia diária da Central (Fila | Teste 585)');
end $t$;
update aba b set analise = v.analise, avisa = v.avisa from (values
  (20, 'Interessado', 'nao_quero_retirado'), (25, 'Reunião marcada', 'nao_quero_retirado'),
  (21, 'Interessado. Não tem hoje interesse', 'possivel_interesse'),              -- o corte novo só muda o aviso: não desbloqueia
  (22, 'Não tinha verba agora tem interesse', 'possivel_interesse'),
  (23, 'Aceitou conversar sem compromisso', 'possivel_interesse'),                -- ficam, com aviso (Felipe, 25/12/2026)
  (24, 'Aceitou o convite para a reunião no LinkedIn', 'possivel_interesse'),
  (26, 'Interessado, mas não pode essa semana', 'possivel_interesse'),
  (27, 'Interessado', null),                                                      -- não havia "não quero" para tirar
  (28, 'Recusou de novo', null),
  (18, 'Não tem hoje interesse', null),                                           -- o interesse é de quem já leu: não avisa de novo
  (19, 'Reunião marcada, mas não tem agora interesse', 'possivel_recusa'),        -- a frase da 15 numa análise que mudou
  (35, 'Não tem hoje interesse', 'possivel_interesse'),                           -- o "não quero" à mão fica, e o aviso segue
  (29, 'Interessado? Não', 'possivel_interesse'),                                 -- marcado à mão, e a análise nova é dúvida: fica
  (30, 'Interessado', 'possivel_interesse'),                                      -- marcado à mão sobre a dúvida: fica, e avisa
  (31, 'Interessado', 'nao_quero_retirado'),                                      -- a marca veio da fila: sai
  (32, 'Interessado em conversar', 'possivel_interesse'),
  (33, 'Interessado', 'nao_quero_retirado'),                                      -- marcado à mão sobre uma recusa: sai, e avisa
  (34, 'Interessado, mas não pode essa semana', null)) v(n, analise, avisa) where v.n = b.n;
do $t$
declare v record;
begin
  perform pg_temp.cargas_de(-1);
  perform pg_temp.dia('dia 2');
  for v in select * from (values (20, 'interessado'), (21, 'nao'), (22, 'nao'), (23, 'nao'), (24, 'nao'), (25, 'interessado'), (26, 'nao'), (27, 'interessado'), (28, 'nao'),
                                 (15, 'interessado'), (16, 'interessado'), (17, 'indicou'), (18, 'interessado'), (19, 'interessado'), (29, 'nao'),
                                 (30, 'nao'), (31, 'interessado'), (32, 'nao'), (33, 'interessado'), (34, 'nao'), (35, 'nao')) x(n, esperado) loop
    perform pg_temp.confere('dia 2, linha ' || v.n, pg_temp.le(v.n), v.esperado);
  end loop;
  perform set_config('teste.carga_do_dia_2', (select max(id)::text from banco_central.cargas), false);
  raise notice 'cópia: a marca à mão fica, "agora" e "hoje" só mudam o aviso, e toda retirada avisa';
end $t$;

-- 5. O aviso que sai uma vez ------------------------------------------------------------------------------------------------------
-- A segunda cópia do dia 2: a 20 mudou de coluna, a 25 foi excluída, na 28 quem tirou o "não quero" foi uma pessoa, a 31 voltou a
-- recusar, e a resposta da 33 saiu da Central
update aba set celula = 'AB' where n = 20;
update aba set avisa = null where n = 25;
update aba set analise = 'Recusou', avisa = null where n = 31;
update aba set texto = null where n = 33;
do $t$
declare v_tarde text;
begin
  delete from banco_central.respostas where id = (select id from pg_temp.resposta where n = 25);
  perform pg_temp.marca(28, 'interessado');
  -- a carga de outra fonte não é cópia: os avisos dela não voltam
  insert into banco_central.cargas (tipo, resumo)
  select 'manual', jsonb_build_object('avisos_de_um_dia', jsonb_build_array(jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', id))) from pg_temp.resposta where n = 1;
  perform pg_temp.dia('a segunda cópia do dia 2');
  -- a cópia da tarde de ontem: a rotina ainda não leu
  perform pg_temp.cargas_de(0, current_setting('teste.carga_do_dia_2')::bigint);
  -- a da manhã falha: o erro desfaz também a linha dela em cargas, e a rotina lê a da tarde, com os avisos
  select to_jsonb(u)::text into v_tarde from banco_central.v_copia_diaria_ultima u;
  begin
    perform banco_central.carga_central_diaria(jsonb_set(pg_temp.payload(), '{abas,0,inscricoes,0,toques,0,toque_n}', '"x"'), 'teste MOT-585');
    raise exception 'FALHOU (preparo): a cópia com o número do toque inválido terminou';
  exception when invalid_text_representation then null;
  end;
  perform pg_temp.confere('a cópia que falha não esconde os avisos da tarde', (select to_jsonb(u)::text from banco_central.v_copia_diaria_ultima u), v_tarde);
  perform pg_temp.confere('a da tarde avisa', (v_tarde like '%nao_quero_retirado%')::text, 'true');
  -- ninguém grava "falhou" hoje. Se alguém passar a gravar, a cópia boa do mesmo dia ainda traz os avisos da tarde
  insert into banco_central.cargas (tipo, situacao) values ('copia_diaria', 'falhou');
  perform pg_temp.dia('a manhã seguinte à cópia da tarde');
  -- só a cópia que tirou saiu do prazo. As outras duas repetiram o aviso, e não o guardaram
  perform pg_temp.cargas_de(-1, null, current_setting('teste.carga_do_dia_2')::bigint);
end $t$;
update aba set avisa = null where n in (20, 33);
update aba set analise = 'Interessado', avisa = 'nao_quero_retirado' where n = 26;   -- a dúvida veio da Central, e não de uma marca à mão
do $t$ begin
  perform pg_temp.dia('dia 3');
  perform pg_temp.confere('dia 3, linha 26', pg_temp.le(26), 'interessado');
end $t$;
-- com divergência, a carga continua com divergência, também quando a fila avisa
insert into da_fila values (111, 'Interessado');
insert into banco_central.pessoas (chave, nome, cargo, linkedin_url, fontes)
values ('linkedin:teste-585-111', 'Pessoa 111', 'CMO', 'https://www.linkedin.com/in/teste-585-111', array['teste']);
do $t$ begin
  perform banco_central.fila_grava_cadencia('Fila | Teste 585', pg_temp.linhas_da_fila(), null, false);
  update banco_central.respostas set interesse = 'nao' where fonte = 'central_fila' and excluido_em is null;
end $t$;
insert into aba (n, analise, avisa, perfil) values (111, 'Interessado', 'nao_quero_retirado', 'teste-585-111');
delete from aba where n = 14;
do $t$ begin
  perform pg_temp.dia('com divergência', true, true);
  raise notice 'uma vez: a segunda cópia, a da tarde e o dia seguinte';
end $t$;

-- 6. A célula de aprovação vazia --------------------------------------------------------------------------------------------------
create function pg_temp.toque(p_n int) returns text language sql as $$
  select concat_ws('|', coalesce(t.aprovacao, '-'), coalesce(nullif(t.aprovacao_vista, ''), case when t.aprovacao_vista = '' then 'vazia' else '-' end))
    from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.chave_contato = 'nome:pessoa ' || p_n || '|empresa teste' $$;
create function pg_temp.copy(p_n int) returns text language sql as $$
  select concat_ws('|', aprovacao, coalesce(aprovacao_vista, '-')) from banco_central.copies where toque_n = p_n and fonte = 'central' and excluido_em is null $$;
create function pg_temp.aprovacoes(p_dia text, p_toques text[], p_copies text[]) returns void language plpgsql as $$
begin
  perform banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-585');
  for k in 1 .. 3 loop
    perform pg_temp.confere(p_dia || ', toque ' || 39 + k, pg_temp.toque(39 + k), p_toques[k]);
    perform pg_temp.confere(p_dia || ', copy ' || k, pg_temp.copy(k), p_copies[k]);
  end loop;
end $$;
-- a 40 e a copy 1 têm a célula preenchida quando o texto muda; a 41 e a copy 2, vazia; a 42 e a copy 3, ninguém decidiu no Cockpit
insert into aba (n, texto, aprovacao, envio) values (40, null, 'Aprovado', 'planejado'), (41, null, null, 'planejado'), (42, null, 'Aprovado', 'planejado');
insert into copia_da_aba (n, aprovacao) values (1, 'aprovado'), (2, 'pendente'), (3, 'aprovado');
do $t$ begin
  perform pg_temp.aprovacoes('aprovação, dia 1', '{Aprovado|-,-|-,Aprovado|-}', '{aprovado|-,pendente|-,aprovado|-}');
  update banco_central.toques t set aprovacao = 'Aprovado', aprovacao_cockpit_por = 'time@teste', aprovacao_cockpit_em = now()
    from banco_central.inscricoes i where i.id = t.inscricao_id and i.chave_contato in ('nome:pessoa 40|empresa teste', 'nome:pessoa 41|empresa teste');
  update banco_central.copies set aprovacao = 'aprovado', aprovacao_cockpit_por = 'time@teste', aprovacao_cockpit_em = now() where toque_n in (1, 2) and fonte = 'central';
end $t$;
update aba set roteiro = 'Texto novo ' || n where n in (40, 41);
update copia_da_aba set texto = 'Copy 2' where n in (1, 2);
do $t$ begin
  perform pg_temp.aprovacoes('aprovação, o texto muda', '{Aguardando aprovação|Aprovado,Aguardando aprovação|vazia,Aprovado|-}',
                             '{aguardando|aprovado,aguardando|pendente,aprovado|-}');
end $t$;
update aba set aprovacao = null where n in (40, 42);
update copia_da_aba set aprovacao = 'pendente' where n in (1, 3);
do $t$ begin
  -- a célula apagada não decide nada: continua aguardando, com a decisão antiga guardada
  perform pg_temp.aprovacoes('aprovação, a célula vazia', '{Aguardando aprovação|Aprovado,Aguardando aprovação|vazia,-|-}',
                             '{aguardando|aprovado,aguardando|pendente,pendente|-}');
end $t$;
update aba set aprovacao = 'Aprovado' where n in (40, 41);
update copia_da_aba set aprovacao = 'aprovado' where n in (1, 2);
do $t$ begin
  -- a 40 volta a dizer o que já dizia do texto antigo; na 41, é uma decisão nova
  perform pg_temp.aprovacoes('aprovação, a célula volta', '{Aguardando aprovação|Aprovado,Aprovado|-,-|-}', '{aguardando|aprovado,aprovado|-,pendente|-}');
end $t$;
update aba set aprovacao = 'Ajustar' where n = 40;
update copia_da_aba set aprovacao = 'ajustar' where n = 1;
do $t$ begin
  perform pg_temp.aprovacoes('aprovação, a célula muda', '{Ajustar|-,Aprovado|-,-|-}', '{ajustar|-,aprovado|-,pendente|-}');
  raise notice 'aprovação: a célula vazia não decide';
end $t$;

-- 7. Duas sessões ao mesmo tempo ----------------------------------------------------------------------------------------------------
create schema teste_585;
create extension dblink schema teste_585;
insert into aba (n, analise, perfil) values (50, 'Vai ver com o time', null), (112, 'Disponível na quinta', 'teste-585-112');
insert into banco_central.pessoas (chave, nome, cargo, linkedin_url, fontes)
values ('linkedin:teste-585-112', 'Pessoa 112', 'CMO', 'https://www.linkedin.com/in/teste-585-112', array['teste']);
do $t$ begin
  perform banco_central.fila_grava_cadencia('Fila | Teste 585', pg_temp.linhas_da_fila(), null, false);
  perform banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-585');
end $t$;
update aba set analise = 'Vai ver com o time, em janeiro' where n = 50;
do $t$
declare
  c_base constant text := format('dbname=%s user=%s host=%s port=%s', current_database(), session_user,
    split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'));
  c_carga constant text := format('select banco_central.carga_central_diaria(%L::jsonb, ''teste MOT-585'')', pg_temp.payload());
  v record; v_pid int; v_esperou boolean; v_msg text;
begin
  perform teste_585.dblink_connect('tela', c_base), teste_585.dblink_connect('copia', c_base);
  select pid into v_pid from teste_585.dblink('copia', 'select pg_backend_pid()') x(pid int);
  -- a tela marca o "não quero" e ainda não terminou; a cópia (e a fila) chega à mesma resposta, e espera
  for v in select * from (values
      (50, 'central', c_carga),
      (112, 'central_fila', format('select banco_central.fila_grava_cadencia(''Fila | Teste 585'', %L::jsonb, null, false)', pg_temp.linhas_da_fila()))) x(n, fonte, roda) loop
    perform teste_585.dblink_exec('tela', 'begin');
    perform teste_585.dblink_exec('tela', format('update banco_central.respostas set interesse = ''nao'' where id = %s', (select id from pg_temp.resposta where n = v.n and fonte = v.fonte)));
    perform teste_585.dblink_send_query('copia', v.roda);
    v_esperou := false;
    for k in 1 .. 200 loop
      v_esperou := cardinality(pg_blocking_pids(v_pid)) > 0;
      exit when v_esperou or teste_585.dblink_is_busy('copia') = 0;
      perform pg_sleep(0.05);
    end loop;
    perform teste_585.dblink_exec('tela', 'commit');
    perform * from teste_585.dblink_get_result('copia') x(r jsonb);
    perform * from teste_585.dblink_get_result('copia') x(r jsonb);   -- o fim da consulta: libera a conexão para a próxima
    if not v_esperou then raise exception 'FALHOU o "não quero" durante a cópia (linha %): a cópia não esperou a tela', v.n; end if;
    perform pg_temp.confere('o "não quero" marcado durante a cópia, linha ' || v.n, pg_temp.le(v.n), 'nao');
  end loop;
  -- a cópia leu tudo e ainda não terminou: a tela grava a linha filha de um toque e a de uma copy sem esperar
  perform teste_585.dblink_exec('copia', 'begin');
  perform * from teste_585.dblink('copia', c_carga) x(r jsonb);
  for v in select * from (values
      ('toque', 'insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte) select inscricao_id, id, ''humana'', ''Resposta de teste'', ''leitura_cowork'' from banco_central.toques where id = %s',
       (select t.id from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.chave_contato = 'nome:pessoa 1|empresa teste')),
      ('copy', 'insert into banco_central.toques (inscricao_id, toque_n, nome, copy_id, envio, fonte) select id, 9, ''Toque 9'', %s, ''planejado'', ''manual'' from banco_central.inscricoes where chave_contato = ''nome:pessoa 1|empresa teste''',
       (select id from banco_central.copies where toque_n = 1 and fonte = 'central'))) x(pai, sql, id) loop
    v_msg := null;
    begin
      perform teste_585.dblink_exec('tela', 'begin');
      perform teste_585.dblink_exec('tela', 'set local lock_timeout = ''700ms''');
      perform teste_585.dblink_exec('tela', format(v.sql, v.id));
    exception when others then v_msg := sqlerrm;
    end;
    perform teste_585.dblink_exec('tela', 'rollback');
    if v_msg is not null then raise exception 'FALHOU a linha filha da % durante a cópia: %', v.pai, v_msg; end if;
  end loop;
  perform teste_585.dblink_exec('copia', 'rollback');
  perform teste_585.dblink_disconnect('copia'), teste_585.dblink_disconnect('tela');
  raise notice 'duas sessões: o "não quero" marcado durante a cópia fica, e quem grava uma linha filha não espera';
end $t$;

-- 8. O envio do Cockpit com data ------------------------------------------------------------------------------------------------------
do $t$
declare v record; v_msg text; v_toque bigint := (select t.id from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id where i.chave_contato = 'nome:pessoa 1|empresa teste');
begin
  for v in select * from (values
      ('enviado no Cockpit, sem data', 'envio = ''enviado'', enviado_em = null, envio_cockpit_por = ''time@teste'', envio_cockpit_em = now()', 'toques_envio_cockpit_data_check'),
      ('enviado no Cockpit, com data', 'envio = ''enviado'', enviado_em = now(), envio_cockpit_por = ''time@teste'', envio_cockpit_em = now()', null),
      ('não enviado no Cockpit, sem data', 'envio = ''nao_enviado'', enviado_em = null, envio_cockpit_por = ''time@teste'', envio_cockpit_em = now()', null),
      ('enviado na Central, sem data', 'envio = ''enviado'', enviado_em = null, envio_cockpit_por = null, envio_cockpit_em = null', null)) x(nome, muda, esperado) loop
    v_msg := null;
    begin
      execute format('update banco_central.toques set %s where id = %s', v.muda, v_toque);
      raise exception using errcode = 'P0585', message = 'desfaz';
    exception when sqlstate 'P0585' then null; when check_violation then get stacked diagnostics v_msg = constraint_name;
    end;
    perform pg_temp.confere(v.nome, v_msg, v.esperado);
  end loop;
  raise notice 'envio: o enviado do Cockpit tem data';
end $t$;

-- 9. O acesso e as travas da migração ----------------------------------------------------------------------------------------------------
do $t$
declare
  v record; v_msg text; v_reaplicada text;
  c_carga constant text := 'banco_central.carga_central_diaria(jsonb,text,integer)'; c_fila constant text := 'banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)';
  c_novas constant text[] := array['banco_central.padrao_da_analise(text)', 'banco_central.interesse_claro(text,boolean)',
                                   'banco_central.leitura_anterior_da_rotina(date)', 'banco_central.avisos_de_um_dia(jsonb,jsonb,jsonb)'];
  c_tira constant text := 'alter table banco_central.toques drop constraint toques_envio_cockpit_data_check; drop function ' || array_to_string(c_novas, ', ');
  d_carga text := pg_get_functiondef(c_carga::regprocedure); d_fila text := pg_get_functiondef(c_fila::regprocedure); m text[];
begin
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role', 'public']) p(papel), unnest(c_novas || c_carga || c_fila) f(nome)
              where has_function_privilege(p.papel, f.nome, 'execute')) then
    raise exception 'FALHOU: papel de fora executa uma função da cópia';
  end if;
  -- as duas funções como eram antes, desfazendo cada troca escrita no arquivo, da última para a primeira
  for m in select x.par from regexp_matches(current_setting('teste.mig'), '\[\$v\$(.*?)\$v\$,\s*\$n\$(.*?)\$n\$\]', 'g') with ordinality x(par, o) order by x.o desc loop
    if position(m[2] in d_carga) > 0 then d_carga := replace(d_carga, m[2], m[1]);
    elsif position(m[2] in d_fila) > 0 then d_fila := replace(d_fila, m[2], m[1]);
    else raise exception 'FALHOU (preparo): nenhuma das funções tem a troca que começa por %', left(m[2], 60); end if;
  end loop;
  if position('MOT-585' in d_carga || d_fila) > 0 then raise exception 'FALHOU (preparo): sobrou texto da repositorio_24'; end if;
  for v in select * from (values
      -- o arquivo inteiro sobre as funções de antes: aplica, e deixa tudo como a cadeia deixou
      ('aplica', c_tira, d_carga, d_fila, null),
      ('já aplicada', null, null, null, 'repositorio_24: já aplicada'),
      ('sem a repositorio_23', c_tira, replace(d_carga, 'MOT-545', 'MOT-000'), d_fila, 'repositorio_24: aplique antes a repositorio_23%'),
      ('carga diferente da esperada', c_tira, replace(d_carga, 'order by id limit 1 for update;', 'order by id  limit 1 for update;'), d_fila,
       'repositorio_24: trecho 2 de %carga_central_diaria%aparece 0 vez%'),
      ('fila diferente da esperada', c_tira, d_carga, replace(d_fila, 'ids := ids_antes;', 'ids :=  ids_antes;'), 'repositorio_24: trecho 7 de %fila_grava_cadencia%aparece 0 vez%'),
      ('trecho repetido', c_tira, replace(d_carga, 'begin' || E'\n  perform set_config(''app.usuario''', E'begin\n  /* and excluido_em is null for update; */\n  perform set_config(''app.usuario'''), d_fila,
       'repositorio_24: trecho 4 de %carga_central_diaria%aparece 2 vez%'),
      ('toque do Cockpit sem data', c_tira || '; update banco_central.toques set envio = ''enviado'', enviado_em = null, envio_cockpit_por = ''x'', envio_cockpit_em = now() where toque_n = 1 and fonte = ''central'''
       , d_carga, d_fila, '%toques_envio_cockpit_data_check%violated%')) x(nome, prepara, carga, fila, esperado) loop
    v_msg := null;
    begin
      if v.prepara is not null then execute v.prepara; execute v.carga; execute v.fila; end if;
      begin
        execute current_setting('teste.mig');
      exception when others then v_msg := sqlerrm;
      end;
      if v_msg is null then
        v_reaplicada := md5(pg_get_functiondef(c_carga::regprocedure) || pg_get_functiondef(c_fila::regprocedure));   -- a variável não volta atrás
      end if;
      raise exception using errcode = 'P0585', message = 'desfaz';
    exception when sqlstate 'P0585' then null;
    end;
    if (v.esperado is null) <> (v_msg is null) or v_msg not like v.esperado then raise exception 'FALHOU trava (%): %', v.nome, coalesce(v_msg, 'sem erro'); end if;
  end loop;
  perform pg_temp.confere('a migração reaplicada deixa as mesmas funções', v_reaplicada,
                          md5(pg_get_functiondef(c_carga::regprocedure) || pg_get_functiondef(c_fila::regprocedure)));
  raise notice 'acesso fechado e as travas';
end $t$;
