-- MOT-562 (repositorio_21): o que foi decidido no Cockpit fica, e o resto segue a Central. Roda sobre a cadeia inteira de
-- migrações, num banco descartável, e chama as funções de verdade. Só dado inventado.
--
-- A tabela aba faz o papel da planilha: cada linha é uma copy ou um toque, e mudar a linha é editar a Central. Cada caso
-- (o número da copy ou do toque) atravessa vários dias de cópia:
--   1 sem marca: segue a Central                    2 aprovado no Cockpit, só o canal muda: a aprovação fica
--   3 aprovado, e o texto muda: volta a aguardar, e o "Aprovado" que já estava na Central não aprova o texto novo
--   4 ajustar (no toque, com a célula vazia na Central) e 5 cortar, e o texto muda: também voltam
--   6 enviado no Cockpit, com hora                  7 não enviado no Cockpit, e a Central diz enviado
--   8 aprovado e enviado no Cockpit, e o texto muda: a aprovação e o envio ficam, porque a mensagem já saiu
-- Depois: a marca feita durante a cópia (duas sessões), a aba de fila, a Copies que assume quem a fila gravou, a
-- mensagem já enviada, os casos que faltavam (MOT-585), a cadência fechada e as travas da migração, que o roda.sh passa em
-- MIGRACAO_21. Mutantes: mutantes_5.py.
\set ON_ERROR_STOP on
\set mig `cat "$MIGRACAO_21"`
select set_config('teste.mig', :'mig', false) is not null as migracao_lida \gset
\if :migracao_lida
\else
  \quit 3
\endif

create temp table aba (tipo text, n smallint, texto text default 'Texto 1', canal text default 'LinkedIn', aprovacao text,
                       envio text default 'planejado', dia date default '2026-12-10', primary key (tipo, n));

create function pg_temp.payload() returns jsonb language sql as $$
  select jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'sinais_novas_liderancas_marketing', 'nome', 'Estratégia de teste',
                     'situacao', 'em_andamento', 'aba_central', 'Aba de teste')),
    'abas_lidas', '["Aba de teste"]'::jsonb, 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'sinais_novas_liderancas_marketing', 'cadencia_padrao', 'Cadência de teste',
      'copies', (select jsonb_agg(jsonb_build_object('cadencia', 'Cadência de teste', 'toque_n', n, 'texto', texto, 'canal', canal,
                   'aprovacao', aprovacao, 'ref', 'Aba de teste!C' || n) order by n) from aba where tipo = 'copy'),
      'inscricoes', jsonb_build_array(jsonb_build_object('cadencia', 'Cadência de teste', 'nome', 'Pessoa Teste', 'empresa', 'Empresa Teste',
        'andamento', 'Em trabalho', 'slug', 'pessoa-teste', 'ref', 'Aba de teste!P1',
        'toques', (select jsonb_agg(jsonb_build_object('nome', 'Toque ' || n, 'toque_n', n, 'texto', texto, 'canal', canal,
                     'aprovacao', aprovacao, 'envio', envio, 'enviado_em', dia, 'ref', 'Aba de teste!T' || n) order by n)
                   from aba where tipo = 'toque')))))) $$;
-- as contagens da cópia do dia, só de copies e de toques
create function pg_temp.carga() returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
    from jsonb_each(banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-562')->'contagens') x(k, v) where k ~ '^(copies|toques)_' $$;
-- texto|canal|aprovação|vista|quem aprovou, e no toque |envio|quando|quem enviou ('-' é nulo)
create function pg_temp.le(p_tipo text, p_n int) returns text language sql as $$
  select concat_ws('|', texto, canal, coalesce(aprovacao, '-'), coalesce(aprovacao_vista, '-'), coalesce(aprovacao_cockpit_por, '-'))
    from banco_central.copies where p_tipo = 'copy' and toque_n = p_n and excluido_em is null
  union all
  select concat_ws('|', texto, canal, coalesce(aprovacao, '-'), coalesce(aprovacao_vista, '-'), coalesce(aprovacao_cockpit_por, '-'), envio,
                   coalesce(to_char(enviado_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'), '-'), coalesce(envio_cockpit_por, '-'))
    from banco_central.toques where p_tipo = 'toque' and fonte = 'central' and toque_n = p_n and excluido_em is null $$;
create function pg_temp.confere(p_nome text, p_veio text, p_esperado text) returns void language plpgsql as $$
begin
  if p_veio is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, p_veio, p_esperado; end if;
end $$;
-- p_linhas: [tipo, n, estado esperado]
create function pg_temp.confere_dia(p_dia text, p_linhas text[][]) returns void language plpgsql as $$
begin
  for k in 1 .. array_length(p_linhas, 1) loop
    perform pg_temp.confere(format('%s, %s %s', p_dia, p_linhas[k][1], p_linhas[k][2]), pg_temp.le(p_linhas[k][1], p_linhas[k][2]::int), p_linhas[k][3]);
  end loop;
end $$;
-- a decisão como as telas vão gravar; p_por nulo desfaz
create function pg_temp.aprova(p_tipo text, p_n int, p_aprovacao text, p_por text default 'time@teste') returns void language plpgsql as $$
begin
  if p_tipo = 'copy' then
    update banco_central.copies set aprovacao = coalesce(p_aprovacao, aprovacao), aprovacao_cockpit_por = p_por,
      aprovacao_cockpit_em = case when p_por is not null then now() end where toque_n = p_n;
  else
    update banco_central.toques set aprovacao = coalesce(p_aprovacao, aprovacao), aprovacao_cockpit_por = p_por,
      aprovacao_cockpit_em = case when p_por is not null then now() end where toque_n = p_n and fonte = 'central';
  end if;
end $$;
create function pg_temp.retrato() returns text language sql as $$
  select md5(coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.copies x), '')
          || coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.toques x), '')) $$;

-- Dia 1: tudo nasce da Central, sem marca -------------------------------------------------------------------------------
insert into aba (tipo, n, aprovacao) values
  ('copy', 1, 'aguardando'), ('copy', 2, 'aguardando'), ('copy', 3, 'aprovado'), ('copy', 4, 'pendente'), ('copy', 5, 'aguardando'),
  ('toque', 1, 'Aguardando aprovação'), ('toque', 2, 'Aguardando aprovação'), ('toque', 3, 'Aprovado'), ('toque', 4, null),
  ('toque', 5, 'Aguardando aprovação'), ('toque', 6, 'Aguardando aprovação'), ('toque', 7, 'Aprovado'), ('toque', 8, 'Aprovado');
do $t$ begin
  perform pg_temp.confere('dia 1, contagens', pg_temp.carga()::text, '{"copies_novas": 5, "toques_novos": 8}');
  perform pg_temp.confere_dia('dia 1', array[
    ['copy', '3', 'Texto 1|LinkedIn|aprovado|-|-'], ['copy', '4', 'Texto 1|LinkedIn|pendente|-|-'],
    ['toque', '3', 'Texto 1|LinkedIn|Aprovado|-|-|planejado|10/12 00:00|-']]);
end $t$;

-- as decisões no Cockpit
do $t$ begin
  perform pg_temp.aprova('copy', 2, 'aprovado'), pg_temp.aprova('copy', 3, 'aprovado'), pg_temp.aprova('copy', 4, 'ajustar'), pg_temp.aprova('copy', 5, 'cortar'),
          pg_temp.aprova('toque', 2, 'Aprovado'), pg_temp.aprova('toque', 3, 'Aprovado'), pg_temp.aprova('toque', 4, 'Ajustar'), pg_temp.aprova('toque', 5, 'Cortar'),
          pg_temp.aprova('toque', 8, 'Aprovado');
  update banco_central.toques t set envio = v.envio, enviado_em = v.quando, envio_cockpit_por = 'time@teste', envio_cockpit_em = now()
    from (values (6, 'enviado', timestamptz '2026-12-12 14:35-03'), (7, 'nao_enviado', null), (8, 'enviado', '2026-12-12 09:10-03')) v(n, envio, quando)
   where t.toque_n = v.n;
end $t$;

-- Dia 2: a Central muda ---------------------------------------------------------------------------------------------------
update aba set aprovacao = case tipo when 'copy' then 'ajustar' else 'Suspenso' end, envio = 'enviado', dia = '2026-12-11' where n = 1;
update aba set canal = 'E-mail' where n in (2, 6);
update aba set texto = 'Texto 2' where n in (3, 4, 5, 6, 8);
update aba set envio = 'enviado', dia = '2026-12-11' where n = 7;
do $t$
declare
  c_dia2 constant text[][] := array[
    ['copy', '1', 'Texto 1|LinkedIn|ajustar|-|-'],
    ['copy', '2', 'Texto 1|E-mail|aprovado|-|time@teste'],
    ['copy', '3', 'Texto 2|LinkedIn|aguardando|aprovado|-'],
    ['copy', '4', 'Texto 2|LinkedIn|aguardando|pendente|-'],
    ['copy', '5', 'Texto 2|LinkedIn|aguardando|aguardando|-'],
    ['toque', '1', 'Texto 1|LinkedIn|Suspenso|-|-|enviado|11/12 00:00|-'],
    ['toque', '2', 'Texto 1|E-mail|Aprovado|-|time@teste|planejado|10/12 00:00|-'],
    ['toque', '3', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|planejado|10/12 00:00|-'],
    ['toque', '4', 'Texto 2|LinkedIn|Aguardando aprovação||-|planejado|10/12 00:00|-'],
    ['toque', '5', 'Texto 2|LinkedIn|Aguardando aprovação|Aguardando aprovação|-|planejado|10/12 00:00|-'],
    ['toque', '6', 'Texto 2|E-mail|Aguardando aprovação|-|-|enviado|12/12 14:35|time@teste'],
    ['toque', '7', 'Texto 1|LinkedIn|Aprovado|-|-|nao_enviado|-|time@teste'],
    ['toque', '8', 'Texto 2|LinkedIn|Aprovado|-|time@teste|enviado|12/12 09:10|time@teste']];
  v_cont jsonb; v_antes text;
begin
  v_cont := pg_temp.carga();
  perform pg_temp.confere_dia('dia 2', c_dia2);
  perform pg_temp.confere('dia 2, contagens', v_cont::text, jsonb_build_object(
    'copies_alteradas', 5, 'copies_do_cockpit', 1, 'copies_diferentes_da_central', 3, 'copies_voltaram_a_aguardar', 3,
    'toques_alterados', 7, 'toques_do_cockpit', 4, 'toques_diferentes_da_central', 6, 'toques_voltaram_a_aguardar', 3)::text);

  -- Dia 3: a mesma Central. Nada muda, e o "Aprovado" que já estava lá não aprova o texto novo
  v_antes := pg_temp.retrato();
  v_cont := pg_temp.carga();
  perform pg_temp.confere_dia('dia 3', c_dia2);
  perform pg_temp.confere('dia 3, contagens', v_cont::text, jsonb_build_object(
    'copies_do_cockpit', 1, 'copies_diferentes_da_central', 3, 'toques_do_cockpit', 4, 'toques_diferentes_da_central', 6)::text);
  perform pg_temp.confere('dia 3, nenhuma linha regravada', pg_temp.retrato(), v_antes);
  perform pg_temp.confere('dia 3, situação da carga', (select situacao from banco_central.cargas order by id desc limit 1), 'ok');
end $t$;

-- Dia 4: 2 e 6 são desfeitos; 3 é aprovado de novo no Cockpit; a aprovação de 4 e a de 7 mudam na Central ------------------
do $t$ begin
  perform pg_temp.aprova('copy', 2, null, null), pg_temp.aprova('toque', 2, null, null),
          pg_temp.aprova('copy', 3, 'aprovado'), pg_temp.aprova('toque', 3, 'Aprovado');
  update banco_central.toques set envio_cockpit_por = null, envio_cockpit_em = null where toque_n = 6;
end $t$;
update aba set aprovacao = case tipo when 'copy' then 'aprovado' else 'Aprovado' end where n = 4;
update aba set aprovacao = 'Ajustar' where n = 7;
do $t$
declare v_cont jsonb := pg_temp.carga();
begin
  perform pg_temp.confere_dia('dia 4', array[
    ['copy', '2', 'Texto 1|E-mail|aguardando|-|-'],
    ['copy', '3', 'Texto 2|LinkedIn|aprovado|aprovado|time@teste'],
    ['copy', '4', 'Texto 2|LinkedIn|aprovado|-|-'],
    ['toque', '2', 'Texto 1|E-mail|Aguardando aprovação|-|-|planejado|10/12 00:00|-'],
    ['toque', '3', 'Texto 2|LinkedIn|Aprovado|Aprovado|time@teste|planejado|10/12 00:00|-'],
    ['toque', '4', 'Texto 2|LinkedIn|Aprovado|-|-|planejado|10/12 00:00|-'],
    ['toque', '6', 'Texto 2|E-mail|Aguardando aprovação|-|-|planejado|10/12 00:00|-'],
    -- só o envio tem marca: a aprovação segue a Central
    ['toque', '7', 'Texto 1|LinkedIn|Ajustar|-|-|nao_enviado|-|time@teste']]);
  perform pg_temp.confere('dia 4, contagens', v_cont::text, jsonb_build_object('copies_alteradas', 2, 'copies_do_cockpit', 1,
    'toques_alterados', 4, 'toques_do_cockpit', 3, 'toques_diferentes_da_central', 2)::text);
end $t$;

-- Dia 5: a decisão nova de 3 é desfeita, e a linha volta a aguardar; a célula de 5 muda na Central --------------------------
do $t$ begin perform pg_temp.aprova('copy', 3, null, null), pg_temp.aprova('toque', 3, null, null); end $t$;
update aba set aprovacao = case tipo when 'copy' then 'aprovado' else 'Aprovado' end where n = 5;
do $t$
declare v_cont jsonb := pg_temp.carga(); v_ok boolean;
begin
  perform pg_temp.confere_dia('dia 5', array[
    ['copy', '3', 'Texto 2|LinkedIn|aguardando|aprovado|-'], ['copy', '5', 'Texto 2|LinkedIn|aprovado|-|-'],
    ['toque', '3', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|planejado|10/12 00:00|-'],
    ['toque', '5', 'Texto 2|LinkedIn|Aprovado|-|-|planejado|10/12 00:00|-']]);
  perform pg_temp.confere('dia 5, contagens', v_cont::text, jsonb_build_object('copies_alteradas', 2, 'copies_diferentes_da_central', 1,
    'toques_alterados', 2, 'toques_do_cockpit', 2, 'toques_diferentes_da_central', 3)::text);

  -- marca pela metade não entra
  begin update banco_central.copies set aprovacao_cockpit_por = 'time@teste' where toque_n = 1; v_ok := false; exception when check_violation then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aceitou marca de copy sem a data'; end if;
  begin update banco_central.toques set aprovacao_cockpit_em = now() where toque_n = 1; v_ok := false; exception when check_violation then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aceitou marca de aprovação do toque sem quem decidiu'; end if;
  begin update banco_central.toques set envio_cockpit_em = now() where toque_n = 1; v_ok := false; exception when check_violation then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aceitou marca de envio sem quem marcou'; end if;
  raise notice 'cinco dias de cópia: marca, texto que muda, célula que muda e marca desfeita';
end $t$;

-- A marca feita durante a cópia -----------------------------------------------------------------------------------------
-- A tela marca e ainda não terminou; a cópia chega à mesma linha, que a Central também mudou (o canal), e espera.
create schema teste_562;
create extension dblink schema teste_562;
update aba set canal = 'WhatsApp' where n = 2;
do $t$
declare
  c_base constant text := format('dbname=%s user=%s host=%s port=%s', current_database(), session_user,
    split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'));
  c_marca constant text := 'aprovacao_cockpit_por = ''time@teste'', aprovacao_cockpit_em = now() where toque_n = 2';
  v record; v_pid int; v_esperou boolean;
begin
  for v in select * from (values
      ('copy', 'update banco_central.copies set aprovacao = ''aprovado'', ' || c_marca, 'Texto 1|WhatsApp|aprovado|-|time@teste'),
      ('toque', 'update banco_central.toques set aprovacao = ''Aprovado'', envio = ''enviado'', enviado_em = ''2026-12-13 10:20-03'', '
                || 'envio_cockpit_por = ''time@teste'', envio_cockpit_em = now(), ' || c_marca,
       'Texto 1|WhatsApp|Aprovado|-|time@teste|enviado|13/12 10:20|time@teste')) x(tipo, marca, esperado) loop
    perform teste_562.dblink_connect('tela', c_base), teste_562.dblink_connect('copia', c_base);
    -- a volta da copy já atualizou o canal do toque: ele volta atrás, para a cópia ter o que mudar também na segunda
    perform teste_562.dblink_exec('tela', 'update banco_central.toques set canal = ''LinkedIn'' where toque_n = 2');
    select pid into v_pid from teste_562.dblink('copia', 'select pg_backend_pid()') x(pid int);
    perform teste_562.dblink_exec('tela', 'begin');
    perform teste_562.dblink_exec('tela', v.marca);
    perform teste_562.dblink_send_query('copia', format('select banco_central.carga_central_diaria(%L::jsonb, ''teste MOT-562'')', pg_temp.payload()));
    v_esperou := false;
    for k in 1 .. 200 loop
      v_esperou := cardinality(pg_blocking_pids(v_pid)) > 0;
      exit when v_esperou or teste_562.dblink_is_busy('copia') = 0;
      perform pg_sleep(0.05);
    end loop;
    perform teste_562.dblink_exec('tela', 'commit');
    perform * from teste_562.dblink_get_result('copia') x(r jsonb);
    perform teste_562.dblink_disconnect('copia'), teste_562.dblink_disconnect('tela');
    if not v_esperou then raise exception 'FALHOU a marca durante a cópia (%): a cópia não esperou a tela', v.tipo; end if;
    perform pg_temp.confere(format('a marca durante a cópia (%s)', v.tipo), pg_temp.le(v.tipo, 2), v.esperado);
  end loop;
  raise notice 'a marca feita durante a cópia fica, na copy e no toque';
end $t$;

-- A aba de fila -----------------------------------------------------------------------------------------------------------
create function pg_temp.fila() returns jsonb language sql as $$
  select banco_central.fila_grava_cadencia('Fila | Teste 562', jsonb_build_array(jsonb_build_object('id', '', 'campos', jsonb_build_object(
    'andamento', 'enviado', 'observacao', to_char((now() at time zone 'America/Sao_Paulo')::date - 10, 'DD/MM') || ' · LinkedIn 1 enviado',
    'primeiro_toque', '', 'linkedin', 'https://www.linkedin.com/in/pessoa-fila-562'))), null, false)->'contagens'->'toques_alterados' $$;
-- envio|há quantos dias|hora|com ou sem sinal
create function pg_temp.le_fila() returns text language sql as $$
  select concat_ws('|', envio, (now() at time zone 'America/Sao_Paulo')::date - (enviado_em at time zone 'America/Sao_Paulo')::date,
                   to_char(enviado_em at time zone 'America/Sao_Paulo', 'HH24:MI'), case when sinal_id is null then 'sem' else 'com' end)
    from banco_central.toques where inscricao_id = (select i.id from banco_central.inscricoes i join banco_central.cadencias c on c.id = i.cadencia_id
                                                     where c.nome = 'Cadência da fila') $$;
with e as (insert into banco_central.empresas (chave, nome, icp, porte_faixa) values ('teste:562', 'Empresa Fila', 'sim', '51-200') returning id)
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'linkedin:pessoa-fila-562', 'Pessoa Fila', 'CMO', id, 'https://www.linkedin.com/in/pessoa-fila-562' from e;
with c as (insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao, fonte)
           select estrategia_id, 'fila_562', 'Cadência da fila', 'em_andamento', 'manual' from banco_central.cadencias where nome = 'Cadência de teste' returning id)
insert into banco_central.abas_fila (aba, tipo, cadencia_id, codigo_sinal, passos, ligada)
select 'Fila | Teste 562', 'cadencia', id, 'S01', '[{"rotulo": "LinkedIn 1", "toque_n": 1, "canal": "LinkedIn"}]', true from c;
do $t$ begin
  perform pg_temp.fila();
  perform pg_temp.confere('fila, dia 1', pg_temp.le_fila(), 'enviado|10|00:00|sem');
  -- o Cockpit diz que não foi enviado, com outra data; o sinal que faltava chega
  update banco_central.toques set envio = 'nao_enviado', envio_cockpit_por = 'time@teste', envio_cockpit_em = now(),
    enviado_em = ((now() at time zone 'America/Sao_Paulo')::date - 9 + time '14:35') at time zone 'America/Sao_Paulo' where fonte = 'central_fila';
  perform banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator',
    'Assumiu como CMO (texto de teste)', null, null, null, 'externa', null, null) from banco_central.pessoas p where p.nome = 'Pessoa Fila';
  perform pg_temp.confere('fila, dia 2, contagem', pg_temp.fila()::text, '1');
  perform pg_temp.confere('fila, dia 2: a marca fica e o sinal entra', pg_temp.le_fila(), 'nao_enviado|9|14:35|com');
  perform pg_temp.confere('fila, dia 3, nada a mudar', pg_temp.fila()::text, '0');
  -- desfeita a marca, vale o que está anotado na fila
  update banco_central.toques set envio_cockpit_por = null, envio_cockpit_em = null where fonte = 'central_fila';
  perform pg_temp.fila();
  perform pg_temp.confere('fila, dia 4: sem a marca', pg_temp.le_fila(), 'enviado|10|00:00|com');
  update banco_central.toques set envio = 'nao_enviado' where fonte = 'central_fila';
  perform pg_temp.fila();
  perform pg_temp.confere('fila, dia 5: só o envio diferente', pg_temp.le_fila(), 'enviado|10|00:00|com');
  -- envio de outra origem, sem a marca: a data é a dele, e o sinal que falta entra
  update banco_central.toques set fonte = 'cockpit', sinal_id = null,
    enviado_em = ((now() at time zone 'America/Sao_Paulo')::date - 9 + time '14:35') at time zone 'America/Sao_Paulo' where fonte = 'central_fila';
  perform pg_temp.confere('fila, outra origem, contagem', pg_temp.fila()::text, '1');
  perform pg_temp.confere('fila, outra origem: a data fica', pg_temp.le_fila(), 'enviado|9|14:35|com');
  perform pg_temp.confere('fila, outra origem, nada a mudar', pg_temp.fila()::text, '0');
  -- sem data, ou sem o envio, vale o que está anotado na fila
  update banco_central.toques set enviado_em = null where fonte = 'cockpit';
  perform pg_temp.fila();
  perform pg_temp.confere('fila, outra origem sem data', pg_temp.le_fila(), 'enviado|10|00:00|com');
  update banco_central.toques set envio = 'planejado', enviado_em = enviado_em + interval '1 day' where fonte = 'cockpit';
  perform pg_temp.fila();
  perform pg_temp.confere('fila, outra origem sem o envio', pg_temp.le_fila(), 'enviado|10|00:00|com');
  -- limite: o envio que a fila gravou aqui continua com a origem antiga
  perform pg_temp.confere('fila, a origem antiga fica', (select string_agg(fonte, ' ') from banco_central.toques where fonte in ('cockpit', 'central_fila')), 'cockpit');
  -- no toque da própria fila, a data errada é corrigida
  update banco_central.toques set fonte = 'central_fila', enviado_em = enviado_em + interval '1 day' where fonte = 'cockpit';
  perform pg_temp.confere('fila, a própria data, contagem', pg_temp.fila()::text, '1');
  perform pg_temp.confere('fila, a própria data', pg_temp.le_fila(), 'enviado|10|00:00|com');
  raise notice 'a aba de fila respeita a marca de envio e a data do envio de outra origem';
end $t$;

-- A Copies assume quem a fila gravou ----------------------------------------------------------------------------------------
-- As duas pessoas da fila entram na Copies com a copy escrita. "Pessoa Fila" tem só o toque 1, planejado na Central nos três
-- dias. "Pessoa Fila Dois" tem um caso por toque:
--   1 a Central diz não enviado, e 8 suspenso, sem data: ficam o envio e a data da fila, e os dois entram na contagem
--   2 enviado com outra data: vale a Central, e a origem vira a dela. No dia 3 ela desmarca, e o toque volta a planejado
--   3 enviado sem a data: fica a data da fila, e a origem também. No dia 3 a Central desmarca, e o envio continua
--   4 o Cockpit diz não enviado, e a Central, enviado com data: a origem vira a da Central, e o envio fica o do Cockpit
--   5 o toque da fila que não está como enviado: segue a Central. No dia 3 ela confirma o envio
--   9 o Cockpit confirma o envio da fila, e a Central diz não enviado: fica, e não entra na contagem
--   6, 7, 10 e 11 são só da Copies. 6 deixa de estar enviado e volta a planejado; 7 era planejado, com a data prevista, e vira
--     enviado sem data: fica sem data; 10 perde a data. O 10 tem outra origem, que a cópia não
--     troca. O 11 é não enviado, e não entra na contagem, que é só dos envios da fila
create temp table copies_fila (pessoa text, n smallint, envio text, dia int, texto text default 'Texto 1', primary key (pessoa, n));   -- dia: há quantos dias
create function pg_temp.dia(n int) returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date - n $$;
create function pg_temp.grava_fila() returns jsonb language sql as $$
  select banco_central.fila_grava_cadencia('Fila | Teste 562', jsonb_agg(jsonb_build_object('id', '', 'campos', jsonb_build_object('andamento', 'enviado',
    'primeiro_toque', '', 'linkedin', 'https://www.linkedin.com/in/' || x.slug, 'observacao', x.obs))), null, false)->'contagens'
    from (values ('pessoa-fila-562', to_char(pg_temp.dia(10), 'DD/MM') || ' · LinkedIn 1 enviado'),
                 ('pessoa-fila-dois', (select string_agg(to_char(pg_temp.dia(10 - k), 'DD/MM') || ' · LinkedIn ' || k || ' enviado', E'\n') from unnest(array[1, 2, 3, 4, 5, 8, 9]) k))) x(slug, obs) $$;
create function pg_temp.carga_copies() returns jsonb language sql as $$
  select banco_central.carga_central_diaria(jsonb_set(pg_temp.payload(), '{abas,0,inscricoes}', (select jsonb_agg(jsonb_build_object(
    'cadencia', 'Cadência da fila', 'nome', x.pessoa, 'andamento', 'Em trabalho', 'slug', x.slug, 'ref', 'Aba de teste!' || x.slug,
    'toques', (select jsonb_agg(jsonb_build_object('nome', 'Toque ' || c.n, 'toque_n', c.n, 'texto', c.texto, 'canal', 'LinkedIn', 'aprovacao', 'Aprovado',
                 'envio', c.envio, 'enviado_em', pg_temp.dia(c.dia), 'ref', 'Aba de teste!' || x.slug || c.n) order by c.n) from copies_fila c where c.pessoa = x.pessoa)))
    from (values ('Pessoa Fila', 'pessoa-fila-562'), ('Pessoa Fila Dois', 'pessoa-fila-dois')) x(pessoa, slug))), 'teste MOT-562') $$;
-- toque:envio:há quantos dias:origem:de quem é a linha ('-' é sem data)
create function pg_temp.le_pessoa(p_nome text) returns text language sql as $$
  select string_agg(concat_ws(':', t.toque_n, t.envio, coalesce((pg_temp.dia(0) - (t.enviado_em at time zone 'America/Sao_Paulo')::date)::text, '-'), t.fonte,
                              split_part(t.fonte_ref, ' ', 1)), ' ' order by t.toque_n)
    from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id join banco_central.pessoas p on p.id = i.pessoa_id
   where p.nome = p_nome and t.excluido_em is null $$;
create function pg_temp.motivo_s01() returns text language sql as $$
  select coalesce(a.motivo_fora, 'elegivel') from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id = a.pessoa_id where p.nome = 'Pessoa Fila' $$;

insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'linkedin:pessoa-fila-dois', 'Pessoa Fila Dois', 'CMO', empresa_id, 'https://www.linkedin.com/in/pessoa-fila-dois' from banco_central.pessoas where nome = 'Pessoa Fila';
update banco_central.abas_fila set passos = (select jsonb_agg(jsonb_build_object('rotulo', 'LinkedIn ' || k, 'toque_n', k, 'canal', 'LinkedIn')) from unnest(array[1, 2, 3, 4, 5, 8, 9]) k)
 where aba = 'Fila | Teste 562';
insert into copies_fila (pessoa, n, envio, dia) values ('Pessoa Fila', 1, 'planejado', null),
  ('Pessoa Fila Dois', 1, 'nao_enviado', null), ('Pessoa Fila Dois', 2, 'enviado', 3), ('Pessoa Fila Dois', 3, 'enviado', null), ('Pessoa Fila Dois', 4, 'enviado', 2),
  ('Pessoa Fila Dois', 5, 'planejado', 1), ('Pessoa Fila Dois', 6, 'enviado', 4), ('Pessoa Fila Dois', 7, 'planejado', 4), ('Pessoa Fila Dois', 8, 'suspenso', null),
  ('Pessoa Fila Dois', 9, 'nao_enviado', null), ('Pessoa Fila Dois', 10, 'enviado', 4), ('Pessoa Fila Dois', 11, 'nao_enviado', null);
-- a contagem dos que a Central nega, no resumo da carga, e as divergências (as outras pessoas do ensaio não estão nesta aba)
create function pg_temp.confere_negados(p_dia text) returns void language sql as $$
  select pg_temp.confere(p_dia || ', a Central nega', concat_ws(' ', resumo#>>'{contagens,toques_da_fila_que_a_central_nega}',
           (select string_agg(distinct d->>'tipo', ' ') from jsonb_array_elements(resumo->'divergencias') d)), '2 sumiu_da_aba')
    from banco_central.cargas where id = (select max(id) from banco_central.cargas) $$;
do $t$
declare
  c_um constant text := '1:enviado:10:central_fila:Aba';
  v_antes text; v_motivo text; v_outra text;
begin
  perform pg_temp.grava_fila();
  perform pg_temp.confere('fila grava as duas', pg_temp.le_pessoa('Pessoa Fila Dois'), '1:enviado:9:central_fila:Fila 2:enviado:8:central_fila:Fila '
    || '3:enviado:7:central_fila:Fila 4:enviado:6:central_fila:Fila 5:enviado:5:central_fila:Fila 8:enviado:2:central_fila:Fila 9:enviado:1:central_fila:Fila');
  perform pg_temp.confere('S01, antes da Copies', pg_temp.motivo_s01(), 'abordado_nos_ultimos_180_dias');
  -- sem o toque enviado, a mesma pessoa é elegível: é o que a cópia fazia com ela
  begin
    update banco_central.toques set envio = 'planejado', enviado_em = null where fonte = 'central_fila';
    v_motivo := pg_temp.motivo_s01();
    raise exception using errcode = 'P0562', message = 'desfaz';
  exception when sqlstate 'P0562' then null;
  end;
  perform pg_temp.confere('S01, controle sem o envio', v_motivo, 'elegivel');
  -- limite: com outra origem, sem a marca do Cockpit, o "planejado" da Copies desfaz o envio
  begin
    update banco_central.toques set fonte = 'cockpit' where fonte = 'central_fila';
    perform pg_temp.carga_copies();
    v_outra := pg_temp.le_pessoa('Pessoa Fila');
    raise exception using errcode = 'P0562', message = 'desfaz';
  exception when sqlstate 'P0562' then null;
  end;
  perform pg_temp.confere('Copies, envio de outra origem', v_outra, '1:planejado:-:cockpit:Aba');
  update banco_central.toques t set envio = case when t.toque_n = 9 then t.envio else 'nao_enviado' end,
    envio_cockpit_por = case when t.toque_n <> 5 then 'time@teste' end, envio_cockpit_em = case when t.toque_n <> 5 then now() end
   from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id
   where i.id = t.inscricao_id and p.nome = 'Pessoa Fila Dois' and t.toque_n in (4, 5, 9);

  -- dia 1 da Copies: ela assume as linhas (a referência muda)
  perform pg_temp.carga_copies();
  perform pg_temp.confere('Copies, dia 1', pg_temp.le_pessoa('Pessoa Fila'), c_um);
  perform pg_temp.confere('Copies, dia 1', pg_temp.le_pessoa('Pessoa Fila Dois'), '1:enviado:9:central_fila:Aba 2:enviado:3:central:Aba '
    || '3:enviado:7:central_fila:Aba 4:nao_enviado:6:central:Aba 5:planejado:1:central_fila:Aba 6:enviado:4:central:Aba 7:planejado:4:central:Aba '
    || '8:enviado:2:central_fila:Aba 9:enviado:1:central_fila:Aba 10:enviado:4:central:Aba 11:nao_enviado:-:central:Aba');
  perform pg_temp.confere_negados('Copies, dia 1');
  perform pg_temp.confere('S01, Copies dia 1', pg_temp.motivo_s01(), 'abordado_nos_ultimos_180_dias');
  update banco_central.toques set fonte = 'manual' where toque_n = 10 and fonte = 'central';
  -- dia 2: a mesma Copies e a mesma fila. Nada é regravado
  v_antes := pg_temp.retrato();
  perform pg_temp.confere('a fila parou', pg_temp.grava_fila()->>'ja_na_cadencia', '2');
  perform pg_temp.carga_copies();
  perform pg_temp.confere('Copies, dia 2', pg_temp.retrato(), v_antes);
  perform pg_temp.confere_negados('Copies, dia 2');
end $t$;
-- dia 3: o texto de todos muda, então todas as linhas são regravadas
update copies_fila c set texto = 'Texto 2', envio = coalesce(v.envio, c.envio), dia = case when v.n is null then c.dia else v.dia end
  from copies_fila x left join (values (2, 'planejado', null), (3, 'planejado', null), (5, 'enviado', 1), (6, 'planejado', null), (7, 'enviado', null), (10, 'enviado', null)) v(n, envio, dia)
    on v.n = x.n where x.pessoa = c.pessoa and x.n = c.n;
do $t$
declare v_dia3 text := '1:enviado:9:central_fila:Aba 2:planejado:-:central:Aba 3:enviado:7:central_fila:Aba 4:nao_enviado:6:central:Aba '
  || '5:enviado:1:central:Aba 6:planejado:-:central:Aba 7:enviado:-:central:Aba 8:enviado:2:central_fila:Aba 9:enviado:1:central_fila:Aba 10:enviado:-:manual:Aba 11:nao_enviado:-:central:Aba';
begin
  perform pg_temp.carga_copies();
  perform pg_temp.confere('Copies, dia 3', pg_temp.le_pessoa('Pessoa Fila'), '1:enviado:10:central_fila:Aba');
  perform pg_temp.confere('Copies, dia 3', pg_temp.le_pessoa('Pessoa Fila Dois'), v_dia3);
  perform pg_temp.confere_negados('Copies, dia 3');
  perform pg_temp.confere('S01, Copies dia 3', pg_temp.motivo_s01(), 'abordado_nos_ultimos_180_dias');
  -- dia 4: a Central confirma o 8 com a mesma data que a fila gravou. Só a origem muda
  update copies_fila set envio = 'enviado', dia = 2 where n = 8;
  perform pg_temp.carga_copies();
  perform pg_temp.confere('Copies, dia 4', pg_temp.le_pessoa('Pessoa Fila Dois'), replace(v_dia3, '8:enviado:2:central_fila', '8:enviado:2:central'));
  raise notice 'a Copies assume, e o envio que a fila gravou fica até a Central confirmar';
end $t$;

-- A mensagem já enviada ----------------------------------------------------------------------------------------------------
-- Aprovadas no Cockpit no dia 1, com o Texto 1. Na Central:
--   1 enviada, e o texto muda no dia 2: fica aprovada. No dia 4 só o canal muda, e no dia 5 o envio é desfeito: volta,
--     porque ninguém aprovou o Texto 2
--   2 planejada, e no dia 2 o texto muda e ela é enviada: fica. Aprovada de novo no dia 3; o envio desfeito não a derruba
--   3 enviada só pela marca do Cockpit: fica, como a 1, até a marca do envio ser desfeita no dia 5
--   4 planejada, e o texto muda: volta no dia 2                 5 enviada, e o texto e o envio mudam juntos no dia 2: volta
--   6 enviada, e só o canal muda, no dia 2: o texto aprovado é o mesmo, e o envio desfeito no dia 5 não a derruba
create temp table enviadas (n smallint primary key, texto text default 'Texto 1', canal text default 'LinkedIn', envio text);
insert into enviadas (n, envio) values (1, 'enviado'), (2, 'planejado'), (3, 'planejado'), (4, 'planejado'), (5, 'enviado'), (6, 'enviado');
create function pg_temp.carga_enviadas() returns text language sql as $$
  select coalesce(banco_central.carga_central_diaria(jsonb_set(pg_temp.payload(), '{abas,0,inscricoes}', jsonb_build_array(jsonb_build_object(
    'cadencia', 'Cadência da fila', 'nome', 'Pessoa Enviada', 'andamento', 'Em trabalho', 'slug', 'pessoa-enviada', 'ref', 'Aba de teste!E',
    'toques', (select jsonb_agg(jsonb_build_object('nome', 'Toque ' || n, 'toque_n', n, 'texto', texto, 'canal', canal, 'aprovacao', 'Em elaboração',
                 'envio', envio, 'enviado_em', case when envio = 'enviado' then '2026-12-11' end, 'ref', 'Aba de teste!E' || n) order by n) from enviadas)))),
    'teste MOT-562')#>>'{contagens,toques_voltaram_a_aguardar}', '0') $$;
create function pg_temp.toques_enviados() returns setof banco_central.toques language sql as $$
  select t.* from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id join banco_central.pessoas p on p.id = i.pessoa_id where p.nome = 'Pessoa Enviada' $$;
-- toque:aprovação:envio
create function pg_temp.le_enviadas() returns text language sql as $$
  select string_agg(concat_ws(':', toque_n, case when aprovacao = 'Aprovado' and aprovacao_cockpit_por = 'time@teste' then 'aprovada'
                                                 when aprovacao = 'Aguardando aprovação' and aprovacao_cockpit_por is null then 'aguarda' else aprovacao end, envio), ' ' order by toque_n)
    from pg_temp.toques_enviados() $$;
-- as enviadas com aprovação de antes do texto atual: a consulta que está no cabeçalho da migração
create function pg_temp.enviadas_sem_ver_o_texto() returns text language sql as $$
  select coalesce(string_agg(toque_n::text, ' ' order by toque_n), '-') from pg_temp.toques_enviados() where envio = 'enviado' and texto_mudou_em > aprovacao_cockpit_em $$;
create function pg_temp.aprova_enviadas(p_n int[]) returns void language sql as $$
  update banco_central.toques set aprovacao = 'Aprovado', aprovacao_cockpit_por = 'time@teste', aprovacao_cockpit_em = clock_timestamp()
   where toque_n = any (p_n) and id in (select id from pg_temp.toques_enviados()) $$;
do $t$ begin
  perform pg_temp.carga_enviadas();
  -- a decisão e a cópia do dia 2 na mesma transação: é a tela que decide com a cópia já em andamento
  perform pg_temp.aprova_enviadas('{1,2,3,4,5,6}');
  update banco_central.toques set envio = 'enviado', enviado_em = '2026-12-12 09:10-03', envio_cockpit_por = 'time@teste', envio_cockpit_em = now()
   where toque_n = 3 and id in (select id from pg_temp.toques_enviados());
  update enviadas set texto = 'Texto 2' where n <> 6;
  update enviadas set canal = 'E-mail' where n = 6;
  update enviadas set envio = case n when 2 then 'enviado' else 'planejado' end where n in (2, 5);
  perform pg_temp.confere('enviadas, dia 2, voltaram', pg_temp.carga_enviadas(), '2');
  perform pg_temp.confere('enviadas, dia 2', pg_temp.le_enviadas(),
    '1:aprovada:enviado 2:aprovada:enviado 3:aprovada:enviado 4:aguarda:planejado 5:aguarda:planejado 6:aprovada:enviado');
  -- a 2 saiu com um texto que ninguém aprovou; a 1 e a 3 já estavam enviadas quando ele mudou. A 6 tem o texto aprovado
  perform pg_temp.confere('enviadas, dia 2, aprovação de antes do texto', pg_temp.enviadas_sem_ver_o_texto(), '1 2 3');
end $t$;
do $t$
declare v_antes text := pg_temp.retrato();
begin
  -- dia 3: a mesma Central
  perform pg_temp.confere('enviadas, dia 3, voltaram', pg_temp.carga_enviadas(), '0');
  perform pg_temp.confere('enviadas, dia 3, nada muda', pg_temp.retrato(), v_antes);
  perform pg_temp.aprova_enviadas('{2}');
  perform pg_temp.confere('enviadas, dia 3, a 2 aprovada de novo sai da lista', pg_temp.enviadas_sem_ver_o_texto(), '1 3');
  -- dia 4: a linha 1 é regravada sem mudar o texto
  update enviadas set canal = 'E-mail' where n = 1;
  perform pg_temp.confere('enviadas, dia 4, voltaram', pg_temp.carga_enviadas(), '0');
  -- dia 5: os envios são desfeitos
  update enviadas set envio = 'planejado';
  update banco_central.toques set envio_cockpit_por = null, envio_cockpit_em = null where toque_n = 3 and id in (select id from pg_temp.toques_enviados());
  perform pg_temp.confere('enviadas, dia 5, voltaram', pg_temp.carga_enviadas(), '2');
  perform pg_temp.confere('enviadas, dia 5', pg_temp.le_enviadas(),
    '1:aguarda:planejado 2:aprovada:planejado 3:aguarda:planejado 4:aguarda:planejado 5:aguarda:planejado 6:aprovada:planejado');
  -- dia 6: quem voltou continua aguardando
  v_antes := pg_temp.retrato();
  perform pg_temp.confere('enviadas, dia 6, voltaram', pg_temp.carga_enviadas(), '0');
  perform pg_temp.confere('enviadas, dia 6, nada muda', pg_temp.retrato(), v_antes);
  raise notice 'a mensagem já enviada não volta a aguardar, a não ser que o envio seja desfeito';
end $t$;

-- O que os casos acima não provam (MOT-585, da revisão da #190) -----------------------------------------------------------
-- 21 suspenso e 22 não enviado na Central, 23 planejado (e a copy 23): aprovados no Cockpit, e o texto muda: voltam
-- 24 enviado no Cockpit às 22h30: em UTC já é outro dia, e a linha não pode ser regravada todo dia
-- 25 o Cockpit diz planejado, e a Central, enviado     26 aprovado e não enviado no Cockpit, e o texto muda: a marca do envio fica
-- 27 a decisão que esperou a cópia (a hora dela é de antes da troca do texto): volta na cópia seguinte
insert into aba (tipo, n, aprovacao, envio) values ('copy', 23, 'aprovado', null), ('toque', 21, 'Aprovado', 'suspenso'), ('toque', 22, 'Aprovado', 'nao_enviado'),
  ('toque', 23, 'Aprovado', 'planejado'), ('toque', 24, 'Aprovado', 'planejado'), ('toque', 25, 'Aprovado', 'enviado'), ('toque', 26, 'Aprovado', 'enviado'), ('toque', 27, 'Aprovado', 'planejado');
do $t$ begin perform pg_temp.carga(); end $t$;
do $t$
declare v_antes text; v_cont jsonb;
begin
  perform pg_temp.aprova('copy', 23, 'aprovado');
  for k in 21 .. 26 loop perform pg_temp.aprova('toque', k, 'Aprovado'); end loop;
  update banco_central.toques t set envio = v.envio, enviado_em = v.quando, envio_cockpit_por = 'time@teste', envio_cockpit_em = now()
    from (values (24, 'enviado', timestamptz '2026-12-12 22:30-03'), (25, 'planejado', '2026-12-15 00:00-03'), (26, 'nao_enviado', null)) v(n, envio, quando)
   where t.toque_n = v.n and t.fonte = 'central';
  update aba set texto = 'Texto 2' where n in (21, 22, 23, 26, 27);
  perform pg_temp.carga();
  perform pg_temp.confere_dia('extra, dia 1', array[
    ['copy', '23', 'Texto 2|LinkedIn|aguardando|aprovado|-'],
    ['toque', '21', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|suspenso|10/12 00:00|-'],
    ['toque', '22', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|nao_enviado|10/12 00:00|-'],
    ['toque', '24', 'Texto 1|LinkedIn|Aprovado|-|time@teste|enviado|12/12 22:30|time@teste'],
    ['toque', '25', 'Texto 1|LinkedIn|Aprovado|-|time@teste|planejado|15/12 00:00|time@teste'],
    ['toque', '26', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|nao_enviado|-|time@teste']]);
  -- a tela que decidiu o 27 esperou a cópia: a hora dela, now(), é de antes da troca do texto
  perform pg_temp.aprova('toque', 27, 'Aprovado');
  v_cont := pg_temp.carga();
  perform pg_temp.confere('extra, dia 2, só o 27 muda', concat_ws(' ', v_cont->>'copies_alteradas', v_cont->>'toques_alterados', v_cont->>'toques_voltaram_a_aguardar'), '1 1');
  perform pg_temp.confere_dia('extra, dia 2', array[['toque', '27', 'Texto 2|LinkedIn|Aguardando aprovação|Aprovado|-|planejado|10/12 00:00|-']]);
  -- a célula passa por "aguardando" e volta a "aprovado": é a decisão nova da Central, para o texto novo
  update aba set aprovacao = case tipo when 'copy' then 'aguardando' else 'Aguardando aprovação' end where n = 23;
  perform pg_temp.carga();
  update aba set aprovacao = case tipo when 'copy' then 'aprovado' else 'Aprovado' end where n = 23;
  perform pg_temp.carga();
  perform pg_temp.confere_dia('extra, dia 4', array[['copy', '23', 'Texto 2|LinkedIn|aprovado|-|-'], ['toque', '23', 'Texto 2|LinkedIn|Aprovado|-|-|planejado|10/12 00:00|-']]);
  raise notice 'a volta fora do planejado, a célula que passa por aguardando, a hora da noite e a decisão que esperou';
end $t$;
delete from aba where n >= 21;

-- A volta da aprovação, em cinco dias (MOT-585, da revisão da #190) --------------------------------------------------------
-- Em cadência e contato só destes casos. Cada linha atravessa os dias, e a decisão do Cockpit é gravada como as telas farão
--   toque 1 não enviado e 2 suspenso, aprovados, e o texto muda: voltam           3 aprovado sem texto, e o texto chega: volta
--   4 aprovado, e o texto some: volta     5 enviado sem texto, o texto chega, e o envio é desfeito: volta
--   6 e copy 1: voltou; a célula vira "Aguardando" e depois "Aprovado": vale a aprovação da Central
--   7 e copy 2: voltou, foi aprovado de novo, a célula vira "Aprovado" com a marca, e o texto muda outra vez: aguarda, também no dia seguinte
create temp table volta (tipo text, k smallint, texto text, apr text, envio text default 'planejado', dia date, primary key (tipo, k));
insert into volta values ('toque', 1, 'T1', null, 'nao_enviado', '2026-12-10'), ('toque', 2, 'T1', null, 'suspenso', '2026-12-10'), ('toque', 3, null, null, 'planejado', '2026-12-10'),
  ('toque', 4, 'T1', null, 'planejado', '2026-12-10'), ('toque', 5, null, null, 'enviado', '2026-12-10'), ('toque', 6, 'T1', 'Aprovado', 'planejado', '2026-12-10'),
  ('toque', 7, 'T1', null, 'planejado', '2026-12-10'), ('copy', 1, 'T1', 'aprovado', 'planejado', null), ('copy', 2, 'T1', 'pendente', 'planejado', null);
create function pg_temp.volta_dia() returns void language sql as $$ select banco_central.carga_central_diaria(jsonb_build_object(
  'estrategias', '[{"codigo": "sinais_novas_liderancas_marketing", "nome": "E", "situacao": "em_andamento", "aba_central": "Aba"}]'::jsonb, 'abas_lidas', '["Aba"]'::jsonb, 'fotos', '[]'::jsonb,
  'abas', jsonb_build_array(jsonb_build_object('estrategia', 'sinais_novas_liderancas_marketing', 'cadencia_padrao', 'Cadência de teste',
    'copies', (select jsonb_agg(jsonb_build_object('cadencia', 'Cadência da volta', 'toque_n', k, 'texto', texto, 'canal', 'LinkedIn', 'aprovacao', apr, 'ref', 'Aba!C' || k)) from volta where tipo = 'copy'),
    'inscricoes', jsonb_build_array(jsonb_build_object('cadencia', 'Cadência da volta', 'nome', 'Pessoa Nova', 'empresa', 'E', 'andamento', 'Em trabalho', 'slug', 'pessoa-nova', 'ref', 'Aba!P',
      'toques', (select jsonb_agg(jsonb_build_object('nome', 'Toque', 'toque_n', k, 'texto', texto, 'canal', 'LinkedIn', 'aprovacao', apr, 'envio', envio, 'enviado_em', dia, 'ref', 'Aba!T' || k)) from volta where tipo = 'toque')))))), 'teste MOT-585') $$;
create function pg_temp.volta_aprova(p_tipo text, p_k int[]) returns void language sql as $$
  update banco_central.toques set aprovacao = 'Aprovado', aprovacao_cockpit_por = 'time@teste', aprovacao_cockpit_em = clock_timestamp()
   where p_tipo = 'toque' and toque_n = any (p_k) and inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:pessoa-nova');
  update banco_central.copies set aprovacao = 'aprovado', aprovacao_cockpit_por = 'time@teste', aprovacao_cockpit_em = clock_timestamp()
   where p_tipo = 'copy' and toque_n = any (p_k) and cadencia_id = (select id from banco_central.cadencias where nome = 'Cadência da volta') $$;
create function pg_temp.volta_le() returns text language sql as $$
  select (select string_agg('c' || toque_n || '=' || aprovacao, ' ' order by toque_n) from banco_central.copies
           where cadencia_id = (select id from banco_central.cadencias where nome = 'Cadência da volta')) || ' ' || (select string_agg(toque_n || '=' || coalesce(aprovacao, '-'), ' ' order by toque_n) from banco_central.toques
           where inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:pessoa-nova')) $$;
create function pg_temp.volta_confere(p_nome text, p_esperado text) returns void language plpgsql as $$ begin
  if pg_temp.volta_le() is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, pg_temp.volta_le(), p_esperado; end if; end $$;
do $t$ declare a constant text := '=Aguardando aprovação'; begin
  perform pg_temp.volta_dia(); perform pg_temp.volta_aprova('toque', '{1,2,3,4,5,6,7}'), pg_temp.volta_aprova('copy', '{1,2}');
  update volta set texto = case when k = 4 and tipo = 'toque' then null else 'T2' end; perform pg_temp.volta_dia();
  perform pg_temp.volta_confere('dia 2', format('c1=aguardando c2=aguardando 1%1$s 2%1$s 3%1$s 4%1$s 5=Aprovado 6%1$s 7%1$s', a));
  -- 5: o envio é desfeito. 6 e copy 1: a célula muda. 7 e copy 2: aprovados de novo, e a célula muda com a marca
  perform pg_temp.volta_aprova('toque', '{7}'), pg_temp.volta_aprova('copy', '{2}');
  update volta set envio = 'planejado' where tipo = 'toque' and k = 5;
  update volta set apr = case tipo when 'copy' then 'aguardando' else 'Aguardando aprovação' end where (tipo, k) in (('toque', 6), ('copy', 1));
  update volta set apr = case tipo when 'copy' then 'aprovado' else 'Aprovado' end where (tipo, k) in (('toque', 7), ('copy', 2));
  perform pg_temp.volta_dia();
  perform pg_temp.volta_confere('dia 3', format('c1=aguardando c2=aprovado 1%1$s 2%1$s 3%1$s 4%1$s 5%1$s 6%1$s 7=Aprovado', a));
  update volta set apr = case tipo when 'copy' then 'aprovado' else 'Aprovado' end where (tipo, k) in (('toque', 6), ('copy', 1));
  update volta set texto = 'T3' where (tipo, k) in (('toque', 7), ('copy', 2));
  perform pg_temp.volta_dia();
  perform pg_temp.volta_confere('dia 4', format('c1=aprovado c2=aguardando 1%1$s 2%1$s 3%1$s 4%1$s 5%1$s 6=Aprovado 7%1$s', a));
  perform pg_temp.volta_dia();
  perform pg_temp.volta_confere('dia 5', format('c1=aprovado c2=aguardando 1%1$s 2%1$s 3%1$s 4%1$s 5%1$s 6=Aprovado 7%1$s', a));
  raise notice 'a volta da aprovação, em cinco dias: sem texto, suspenso, não enviado e na segunda volta';
end $t$;

-- A cadência fechada ------------------------------------------------------------------------------------------------------
-- 1 tem marca diferente da Central; 3 tem marca, e o texto muda depois do fechamento. O toque 1 passa por envio da fila que
-- a Central confirma: com a cadência fechada, a origem não muda e não vira divergência
do $t$ begin
  perform pg_temp.aprova('copy', 1, 'cortar'), pg_temp.aprova('toque', 1, 'Cortar'), pg_temp.aprova('copy', 3, 'aprovado'), pg_temp.aprova('toque', 3, 'Aprovado');
  update banco_central.toques set fonte = 'central_fila' where toque_n = 1 and fonte = 'central';
  update banco_central.cadencias set fechada_em = now() where nome = 'Cadência de teste';
end $t$;
update aba set texto = 'Texto 3' where n = 3;
do $t$
declare v_antes text := pg_temp.retrato(); v_cont jsonb := pg_temp.carga();
begin
  perform pg_temp.confere('cadência fechada, nada muda', pg_temp.retrato(), v_antes);
  perform pg_temp.confere('cadência fechada, divergências',
    (select string_agg(d->>'tipo', ' ' order by d->>'tipo') from banco_central.cargas c, jsonb_array_elements(c.resumo->'divergencias') d
      -- a Pessoa Enviada não está nesta aba
      where c.id = (select max(id) from banco_central.cargas) and d->>'tipo' <> 'sumiu_da_aba'), 'copy_mudou_em_cadencia_fechada toque_mudou_em_cadencia_fechada');
  -- com marca: copies 1 e 2, toques 1, 2, 7 e 8. A linha 3 virou divergência e não é contada
  perform pg_temp.confere('cadência fechada, contagens', v_cont::text, jsonb_build_object('copies_do_cockpit', 2, 'copies_diferentes_da_central', 2,
    'toques_do_cockpit', 4, 'toques_diferentes_da_central', 4)::text);
  raise notice 'a cadência fechada só acusa o que a cópia mudaria';
end $t$;

-- O acesso e as travas da migração ------------------------------------------------------------------------------------------
do $t$
declare v record; v_msg text;
begin
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role', 'public']) p(papel),
               unnest(array['banco_central.carga_central_diaria(jsonb,text,integer)', 'banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)']) f(funcao)
              where has_function_privilege(p.papel, f.funcao, 'execute')) then
    raise exception 'FALHOU: papel de fora executa a cópia ou a fila';
  end if;
  for v in select * from (values
      ('já aplicada', 'select 1', 'repositorio_21: já aplicada'),
      ('sem a repositorio_20', 'drop function banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)', 'repositorio_21: aplique antes a repositorio_20%'),
      ('função diferente da esperada', 'alter table banco_central.copies drop column aprovacao_cockpit_por, drop column aprovacao_cockpit_em, drop column aprovacao_vista;
         alter table banco_central.toques drop column aprovacao_cockpit_por, drop column aprovacao_cockpit_em, drop column aprovacao_vista,
           drop column texto_mudou_em, drop column envio_cockpit_por, drop column envio_cockpit_em', 'repositorio_21: trecho 2 de %carga_central_diaria%aparece 0 vez%')) x(nome, mexe, esperado) loop
    v_msg := 'sem erro';
    begin
      execute v.mexe;
      begin
        execute current_setting('teste.mig');
      exception when others then v_msg := sqlerrm;
      end;
      raise exception using errcode = 'P0562', message = 'desfaz';
    exception when sqlstate 'P0562' then null;
    end;
    if v_msg not like v.esperado then raise exception 'FALHOU trava (%): %', v.nome, v_msg; end if;
  end loop;
  raise notice 'acesso fechado e três travas';
end $t$;
