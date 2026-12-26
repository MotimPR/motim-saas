-- MOT-540: "sem conexão" (ligação que não completou) não é resposta da pessoa. Roda sobre a cadeia inteira de migrações
-- (com as de a_aplicar), num banco descartável, e chama as funções de verdade: a carga_central_diaria, a
-- cockpit.ler_fila_do_dia (logado como membro) e a v_resumo_estrategia. Só dado inventado.
--
-- O roda.sh passa em MIGRACAO_19 o caminho da repositorio_19: os casos da correção executam o arquivo de verdade, sobre
-- 28 linhas de teste com os ids e o formato medidos em produção.
--   1 correção: 28 anotações gravadas como 'humana' e 1 resposta de verdade. Antes, a Fila e o funil dizem 29; depois,
--     1. As 28 pessoas seguem na Fila, o texto fica, o toque segue planejado, a auditoria tem o antes e o depois, e
--     restaurar(id) desfaz uma delas. Rodar o arquivo de novo não muda nada.
--   2 travas: com 27 linhas, com 29, com 28 mas uma trocada, ou com uma linha fora do formato (de várias formas), o arquivo
--     para com erro e nada muda. O mesmo se a função da carga não é a esperada, se a correção sai diferente do previsto
--     (um gatilho de teste estraga uma linha) ou se há uma cópia em andamento em outra sessão.
--   3 cópia, dia 1: "sem conexão" e as variações de caixa, acento, espaço e pontuação entram como 'registro_time', com ou
--     sem data e canal; o texto que só contém essas palavras é 'humana'; com qualquer análise escrita, a análise decide.
--   4 cópia, dia 2, igual: nenhuma resposta nova nem alterada, nenhuma divergência, carga 'ok', nenhum tipo muda.
--   5 cópia, dia 3: a anotação que vira resposta de verdade, ou que ganha análise, passa a 'humana'; a resposta que vira
--     "sem conexão" continua 'humana'; tipo ajustado à mão fica; o "não quero" só sai com outro interesse na análise.
--   6 leitura depois das cópias: a Fila e o funil contam só quem respondeu.
--   7 a texto_sem_conexao não é executável por papel de fora.
-- Controle negativo e mutantes: mutantes_3.py (com a função da carga como era antes, o caso 3 falha). O caso 2 roda antes
-- do 1, porque as travas se provam sobre as linhas ainda por corrigir. A cadeia chega com a migração aplicada num banco
-- vazio; antes dos dois, a função da carga volta ao texto de antes, para o arquivo trocar função e dado na mesma
-- transação, como em produção.

\set mig `cat "$MIGRACAO_19"`
select set_config('teste.mig', :'mig', false) is not null as migracao_lida \gset
\if :migracao_lida
\else
  \quit 3
\endif

-- vazio no mutantes_3.py, que monta a cadeia sem a repositorio_23
\set mig23 `cat "$MIGRACAO_23" 2> /dev/null || true`
select set_config('teste.mig23', :'mig23', false) is not null as migracao_23_lida \gset
-- e a repositorio_24, que os mutantes também tiram da cadeia
\set mig24 `cat "$MIGRACAO_24" 2> /dev/null || true`
select set_config('teste.mig24', :'mig24', false) is not null as migracao_24_lida \gset

-- a função da carga como era antes: desfaz, no texto dela, cada troca escrita no arquivo da migração. A repositorio_24
-- (MOT-585) e a repositorio_23 (MOT-545) mudam os mesmos trechos e saem primeiro, nessa ordem; elas voltam depois do caso 1,
-- para a cópia rodar com a função da cadeia
do $t$
declare f regprocedure := 'banco_central.carga_central_diaria(jsonb,text,integer)'; d text := pg_get_functiondef(f); m text[]; n int := 0;
begin
  perform set_config('teste.funcao_da_cadeia', d, false);
  if position('MOT-585' in d) > 0 then
    -- só as trocas da carga (as da fila vêm depois, no mesmo arquivo), da última para a primeira
    for m in select x.par from regexp_matches(split_part(current_setting('teste.mig24'), 'trocar_trecho(''banco_central.fila_grava_cadencia', 1),
                                              '\[\$v\$(.*?)\$v\$,\s*\$n\$(.*?)\$n\$\]', 'g') with ordinality x(par, o) order by x.o desc loop
      if position(m[2] in d) = 0 then raise exception 'FALHOU (preparo): a função não tem uma troca da repositorio_24 (a %ª desfeita)', n + 1; end if;
      d := replace(d, m[2], m[1]); n := n + 1;
    end loop;
    if position('MOT-585' in d) > 0 then raise exception 'FALHOU (preparo): sobrou a repositorio_24 depois de % trocas', n; end if;
    n := 0;
  end if;
  if position('MOT-545' in d) > 0 then
    for m in select regexp_matches(current_setting('teste.mig23'), '\[\$v\$(.*?)\$v\$,\s*\$n\$(.*?)\$n\$\]', 'g') loop
      if position(m[2] in d) = 0 then raise exception 'FALHOU (preparo): a função não tem a troca % da repositorio_23', n + 1; end if;
      d := replace(d, m[2], m[1]); n := n + 1;
    end loop;
    if position('MOT-545' in d) > 0 then raise exception 'FALHOU (preparo): sobrou a repositorio_23 depois de % trocas', n; end if;
    n := 0;
  end if;
  perform set_config('teste.funcao_nova', d, false);
  for m in select regexp_matches(current_setting('teste.mig'), '\[\$v\$(.*?)\$v\$,\s*\$n\$(.*?)\$n\$\]', 'g') loop
    if position(m[2] in d) = 0 then raise exception 'FALHOU (preparo): a função não tem a troca %', n + 1; end if;
    d := replace(d, m[2], m[1]); n := n + 1;
  end loop;
  if n <> 3 or position('MOT-540' in d) > 0 then raise exception 'FALHOU (preparo): % trocas desfeitas, esperado 3', n; end if;
  execute d;
end $t$;

insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-4000-8000-000000000540', 'teste-540@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
  (gen_random_uuid(), '00000000-0000-4000-8000-000000000540', 'google', 'teste-540',
   '{"email": "teste-540@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());

-- a Fila de hoje pela função do Cockpit, logado: { nome: respondeu }
create function pg_temp.fila() returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-000000000540", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  select fila into j from cockpit.ler_fila_do_dia();
  execute 'reset role';
  if j is null then raise exception 'FALHOU (preparo): a Fila não respondeu ao membro'; end if;
  return (select coalesce(jsonb_object_agg(x ->> 'nome', x -> 'respondeu'), '{}') from jsonb_array_elements((j -> 'vence_hoje') || (j -> 'atrasadas')) x);
end $$;
create function pg_temp.responderam(p_nomes jsonb) returns bigint language sql as
  $$ select count(*) from jsonb_each(p_nomes) where value = 'true' $$;
create function pg_temp.funil(p_estrategia text) returns bigint language sql as
  $$ select contatos_responderam from banco_central.v_resumo_estrategia where codigo = p_estrategia $$;

-- um contato com perfil e um toque, no formato do parser.ts. O toque planejado vence ontem, para aparecer na Fila.
create function pg_temp.contato(p_aba text, p_n int, p_nome text, p_texto text, p_analise text default null,
                                p_canal text default 'Telefone', p_data date default null) returns jsonb language sql as $$
  select jsonb_build_object('cadencia', 'Cadência ' || p_aba, 'nome', p_nome, 'empresa', 'Empresa Teste 540',
    'slug', 'teste-540-' || p_aba || '-' || p_n, 'linkedin_url', 'https://www.linkedin.com/in/teste-540-' || p_aba || '-' || p_n,
    'andamento', 'Em trabalho', 'ref', p_aba || '!C' || p_n, 'toques', jsonb_build_array(jsonb_build_object(
      'toque_n', 1, 'nome', 'Toque 1', 'canal', p_canal, 'texto', 'Roteiro de teste', 'aprovacao', 'Aprovado', 'envio', 'planejado',
      'enviado_em', ((now() at time zone 'America/Sao_Paulo')::date - 1), 'ref', p_aba || '!T' || p_n,
      'resposta', case when p_texto is null then null else jsonb_build_object('texto', p_texto, 'data', p_data, 'analise', p_analise, 'interesse', null) end)))
$$;
create function pg_temp.carga(p_estrategia text, p_aba text, p_contatos jsonb) returns jsonb language sql as $$
  select banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', p_estrategia, 'nome', 'Teste ' || p_aba, 'situacao', 'em_andamento', 'aba_central', p_aba)),
    'abas_lidas', jsonb_build_array(p_aba), 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', p_estrategia, 'cadencia_padrao', 'Cadência ' || p_aba, 'copies', '[]'::jsonb,
      'inscricoes', p_contatos))), 'teste MOT-540')
$$;
-- { nome: tipo } das respostas de uma estratégia
create function pg_temp.tipos(p_estrategia text) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(p.nome, r.tipo), '{}') from banco_central.respostas r
    join banco_central.inscricoes i on i.id = r.inscricao_id join banco_central.pessoas p on p.id = i.pessoa_id
    join banco_central.cadencias c on c.id = i.cadencia_id join banco_central.estrategias e on e.id = c.estrategia_id
   where e.codigo = p_estrategia
$$;

-- { nome: interesse } de quem tem interesse registrado
create function pg_temp.interesses(p_estrategia text) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(p.nome, r.interesse), '{}') from banco_central.respostas r
    join banco_central.inscricoes i on i.id = r.inscricao_id join banco_central.pessoas p on p.id = i.pessoa_id
    join banco_central.cadencias c on c.id = i.cadencia_id join banco_central.estrategias e on e.id = c.estrategia_id
   where e.codigo = p_estrategia and r.interesse is not null
$$;

-- preparo da correção: 28 pessoas com a anotação gravada como 'humana' (o estado de produção) e 1 com resposta
do $t$
declare r jsonb;
begin
  r := pg_temp.carga('superminas', 'velha', (select jsonb_agg(pg_temp.contato('velha', g, 'Velha ' || g, null, null,
         case when g <= 2 then null else 'Telefone' end)) from generate_series(1, 28) g)
       || pg_temp.contato('velha', 99, 'Velha respondeu', 'Pode me ligar na terça', null, 'LinkedIn'));
  insert into banco_central.respostas (id, inscricao_id, toque_id, canal, tipo, resumo, fonte, fonte_ref)
  overriding system value
  select (array[97,98,102,103,104,105,106,107,108,109,110,111,112,113,114,115,116,117,118,119,120,121,122,123,124,125,126,127])[g],
         i.id, t.id, t.canal, 'humana', 'Sem conexão', 'central', t.fonte_ref
    from generate_series(1, 28) g
    join banco_central.inscricoes i on i.chave_contato = 'linkedin:teste-540-velha-' || g
    join banco_central.toques t on t.inscricao_id = i.id;
  if (select count(*) from banco_central.respostas) <> 29 then
    raise exception 'FALHOU (preparo): % respostas, esperado 29', (select count(*) from banco_central.respostas);
  end if;
end $t$;

-- para o caso 2: a segunda sessão, e o gatilho que estraga a correção de uma linha
create schema teste_540;
create extension dblink schema teste_540;
create function teste_540.estraga() returns trigger language plpgsql as $$
begin
  if tg_argv[0] = 'tipo' then new.tipo := old.tipo; else new.resumo := 'sem conexão'; end if;
  return new;
end $$;

-- caso 2: as travas (antes da correção; cada variação é desfeita)
do $t$
declare
  v record; v_msg text; v_antes jsonb := pg_temp.tipos('superminas'); v_toque bigint; v_insc bigint;
  c_carga constant text := 'banco_central.carga_central_diaria(jsonb,text,integer)';
begin
  select toque_id, inscricao_id into v_toque, v_insc from banco_central.respostas where id = 110;
  for v in select * from (values
      ('27 linhas', 'lista', 'update banco_central.respostas set resumo = ''Falou comigo'' where id = 110'),
      ('29 linhas', 'lista', format('insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte) values (%s, %s, ''humana'', ''sem conexao'', ''central'')', v_insc, v_toque)),
      ('28 linhas, uma trocada', 'lista', format('update banco_central.respostas set resumo = ''Falou comigo'' where id = 110; insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte) values (%s, %s, ''humana'', ''Sem conexão'', ''central'')', v_insc, v_toque)),
      ('com análise', 'lista', 'update banco_central.respostas set analise = ''Pediu retorno'' where id = 110'),
      ('com interesse', 'lista', 'update banco_central.respostas set interesse = ''neutro'' where id = 110'),
      ('com data', 'formato', 'update banco_central.respostas set recebida_em = now() where id = 110'),
      ('outra fonte', 'formato', 'update banco_central.respostas set fonte = ''leitura_cowork'' where id = 110'),
      ('outro canal', 'formato', 'update banco_central.respostas set canal = ''E-mail'' where id = 110'),
      ('sem canal virou canal', 'formato', 'update banco_central.respostas set canal = ''E-mail'' where id = 97'),
      ('toque de outra inscrição', 'formato', 'update banco_central.respostas set toque_id = (select toque_id from banco_central.respostas where id = 111) where id = 110'),
      ('toque excluído', 'formato', format('delete from banco_central.toques where id = %s', v_toque)),
      ('inscrição excluída', 'formato', format('delete from banco_central.inscricoes where id = %s', v_insc)),
      ('toque enviado', 'formato', format('update banco_central.toques set envio = ''enviado'' where id = %s', v_toque)),
      ('resposta excluída', 'formato', 'delete from banco_central.respostas where id = 110'),
      ('outra estratégia', 'formato', 'update banco_central.estrategias set codigo = ''outra_540'' where codigo = ''superminas'''),
      ('a correção não pega numa linha', 'final', 'create trigger zz_540 before update on banco_central.respostas for each row when (old.id = 110) execute function teste_540.estraga(''tipo'')'),
      ('a correção muda o texto', 'final', 'create trigger zz_540 before update on banco_central.respostas for each row when (old.id = 110) execute function teste_540.estraga(''resumo'')'),
      ('função sem o MOT-471', 'versão', format('do $x$ begin execute replace(pg_get_functiondef(%L::regprocedure), ''MOT-471'', ''MOT-000''); end $x$', c_carga)),
      ('trecho que não está lá', 'trecho', format('do $x$ begin execute replace(pg_get_functiondef(%L::regprocedure), ''else vr.interesse end,'', ''else vr.interesse  end,''); end $x$', c_carga))
    ) x(nome, trava, mexe) loop
    v_msg := null;
    begin
      execute v.mexe;
      begin
        execute current_setting('teste.mig');
      exception when raise_exception then
        get stacked diagnostics v_msg = message_text;
      end;
      -- cada variação para na trava dela
      if v_msg is null or v_msg not like (case v.trava when 'lista' then 'repositorio_19: %fora da lista medida%nada mudou'
                                                       when 'formato' then 'repositorio_19: das 28 linhas, %no formato medido%nada mudou'
                                                       when 'final' then 'repositorio_19: a correção não ficou como esperado%nada mudou'
                                                       when 'versão' then 'repositorio_19: falta o trecho do MOT-471%'
                                                       when 'trecho' then 'repositorio_19: trecho 3 %aparece 0 vez%' end) then
        raise exception 'FALHOU caso 2 (%): a migração não parou na trava certa (%)', v.nome, coalesce(v_msg, 'sem erro');
      end if;
      if exists (select 1 from banco_central.respostas where tipo = 'registro_time') then
        raise exception 'FALHOU caso 2 (%): a trava parou, mas alguma linha mudou', v.nome;
      end if;
      raise exception using errcode = 'P0540', message = 'desfaz a variação';
    exception when sqlstate 'P0540' then null;
    end;
  end loop;

  -- com uma cópia em andamento noutra sessão (que só gravou em cargas), ou outra escrita em respostas, a migração desiste
  perform teste_540.dblink_connect('outra', format('dbname=%s user=%s host=%s port=%s', current_database(), session_user,
    split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port')));
  for v in select * from (values ('cargas', 'insert into banco_central.cargas (tipo) values (''copia_diaria'')'),
                                 ('respostas', 'update banco_central.respostas set resumo = resumo where false')) x(nome, mexe) loop
    perform teste_540.dblink_exec('outra', 'begin');
    perform teste_540.dblink_exec('outra', v.mexe);
    v_msg := 'sem erro';
    begin
      execute replace(current_setting('teste.mig'), $x$lock_timeout = '15s'$x$, $x$lock_timeout = '300ms'$x$);
      raise exception using errcode = 'P0540', message = 'desfaz a migração';
    exception when lock_not_available then v_msg := null; when sqlstate 'P0540' then null; when raise_exception then v_msg := sqlerrm;
    end;
    perform teste_540.dblink_exec('outra', 'rollback');
    if v_msg is not null then
      raise exception 'FALHOU caso 2 (outra sessão grava em %): a migração não esperou (%)', v.nome, v_msg;
    end if;
  end loop;
  perform teste_540.dblink_disconnect('outra');
  if position('MOT-540' in pg_get_functiondef(c_carga::regprocedure)) > 0 then raise exception 'FALHOU caso 2: a função mudou apesar das travas'; end if;
  if pg_temp.tipos('superminas') <> v_antes then raise exception 'FALHOU caso 2: sobrou mudança das variações'; end if;
  raise notice 'MOT-540: caso 2 passou (travas)';
end $t$;

-- caso 1: a correção
do $t$
declare
  v_fila jsonb; v_antes jsonb; v_aud bigint; n bigint; v_id bigint; v_msg text;
begin
  v_fila := pg_temp.fila();
  if (select count(*) from jsonb_object_keys(v_fila)) <> 29 or pg_temp.responderam(v_fila) <> 29 or pg_temp.funil('superminas') <> 29 then
    raise exception 'FALHOU caso 1 (preparo): o estado de antes não reproduz o erro (Fila %, funil %)', pg_temp.responderam(v_fila), pg_temp.funil('superminas');
  end if;
  select jsonb_agg(to_jsonb(r) - array['tipo', 'atualizado_em', 'atualizado_por'] order by r.id) into v_antes from banco_central.respostas r;
  select max(id) into v_aud from banco_central.auditoria;
  begin
    execute current_setting('teste.mig');
  exception when raise_exception then raise exception 'FALHOU caso 1: a migração parou no estado medido (%)', sqlerrm;
  end;
  if pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure) <> current_setting('teste.funcao_nova') then
    raise exception 'FALHOU caso 1: a função trocada junto com o dado não é a mesma da cadeia';
  end if;
  -- a trava não para quem lê: outra sessão conta as respostas e as cargas com a migração ainda aberta
  perform teste_540.dblink_connect('leitora', format('dbname=%s user=%s host=%s port=%s', current_database(), session_user,
    split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port')));
  perform teste_540.dblink_exec('leitora', 'set lock_timeout = ''300ms''');
  begin
    select x into n from teste_540.dblink('leitora', 'select (select count(*) from banco_central.respostas) + (select count(*) from banco_central.cargas)') t(x bigint);
  exception when lock_not_available then raise exception 'FALHOU caso 1: a migração bloqueia a leitura';
  end;
  perform teste_540.dblink_disconnect('leitora');

  v_fila := pg_temp.fila();
  if (select count(*) from jsonb_object_keys(v_fila)) <> 29 or pg_temp.responderam(v_fila) <> 1 or v_fila -> 'Velha respondeu' <> 'true' then
    raise exception 'FALHOU caso 1: na Fila, % pessoas e % "respondeu" (esperado 29 e 1)', (select count(*) from jsonb_object_keys(v_fila)), pg_temp.responderam(v_fila);
  end if;
  if pg_temp.funil('superminas') <> 1 then raise exception 'FALHOU caso 1: o funil diz %, esperado 1', pg_temp.funil('superminas'); end if;
  if v_antes <> (select jsonb_agg(to_jsonb(r) - array['tipo', 'atualizado_em', 'atualizado_por'] order by r.id) from banco_central.respostas r) then
    raise exception 'FALHOU caso 1: a correção mudou mais do que o tipo';
  end if;
  if exists (select 1 from banco_central.toques where envio <> 'planejado') then raise exception 'FALHOU caso 1: um toque mudou'; end if;
  select count(*) into n from banco_central.auditoria where id > v_aud and tabela = 'respostas' and operacao = 'UPDATE'
     and antes ->> 'tipo' = 'humana' and depois ->> 'tipo' = 'registro_time' and depois ->> 'resumo' = 'Sem conexão'
     and feito_por = 'migração repositorio_19 (MOT-540)' and origem like 'repositorio_19%';
  if n <> 28 or (select count(*) from banco_central.auditoria where id > v_aud) <> 28 then
    raise exception 'FALHOU caso 1: % linha(s) na auditoria, esperado 28', n;
  end if;

  -- de novo: nada, mesmo com uma resposta de verdade cuja célula virou "Sem conexão" depois
  update banco_central.respostas set resumo = 'Sem conexão' where resumo = 'Pode me ligar na terça';
  select max(id) into v_aud from banco_central.auditoria;
  begin
    execute current_setting('teste.mig');
  exception when raise_exception then raise exception 'FALHOU caso 1: a segunda vez parou (%)', sqlerrm;
  end;
  if exists (select 1 from banco_central.auditoria where id > v_aud) then raise exception 'FALHOU caso 1: a segunda vez mudou algo'; end if;
  update banco_central.respostas set resumo = 'Pode me ligar na terça' where resumo = 'Sem conexão' and tipo = 'humana';

  -- com a correção pela metade, a segunda vez para, em vez de dizer que não há nada a fazer
  begin
    update banco_central.respostas set tipo = 'humana' where id = 110;
    begin
      execute current_setting('teste.mig');
      v_msg := 'sem erro';
    exception when raise_exception then v_msg := sqlerrm;
    end;
    if v_msg not like 'repositorio_19: %fora da lista medida%nada mudou' then raise exception 'FALHOU caso 1: a correção pela metade passou (%)', v_msg; end if;
    raise exception using errcode = 'P0540', message = 'desfaz a metade';
  exception when sqlstate 'P0540' then null;
  end;

  -- a auditoria desfaz
  begin
    select id into v_id from banco_central.auditoria where tabela = 'respostas' and operacao = 'UPDATE' and chave ->> 'id' = '110' order by id desc limit 1;
    perform banco_central.restaurar(v_id, 'teste MOT-540');
    if (select tipo from banco_central.respostas where id = 110) <> 'humana' then raise exception 'FALHOU caso 1: restaurar não desfez'; end if;
    raise exception using errcode = 'P0540', message = 'desfaz a restauração';
  exception when sqlstate 'P0540' then null;
  end;
  raise notice 'MOT-540: caso 1 passou (correção: Fila e funil de 29 para 1)';
end $t$;

-- daqui em diante, a função da cadeia inteira
do $t$ begin execute current_setting('teste.funcao_da_cadeia'); end $t$;

-- casos 3 e 4: a cópia, dois dias iguais
create table pg_temp.dia1 as
select case when g = 30 then jsonb_set(j, '{toques,0,resposta,interesse}', '"interessado"') else j end j, nome, esperado, g from (
  select pg_temp.contato('nova', g, nome, texto, analise, case when g <> 25 then 'Telefone' end,
                         case when g = 24 then (now() at time zone 'America/Sao_Paulo')::date end) j, nome, esperado, g from (values
    (1, 'Exata',        'Sem conexão', null, 'registro_time'),
    (2, 'Maiúscula',    'SEM CONEXÃO', null, 'registro_time'),
    (3, 'Sem acento',   'sem conexao', null, 'registro_time'),
    (4, 'Espaços',      E'  sem \u00a0 conexão\n', null, 'registro_time'),
    (5, 'Pontuação',    'Sem conexão.', null, 'registro_time'),
    (6, 'Decomposta',   normalize('Sem conexão', NFD), null, 'registro_time'),
    (7, 'Contém fim',   'Estou sem conexão, me liga amanhã', null, 'humana'),
    (8, 'Contém começo','Sem conexão agora, falamos na terça', null, 'humana'),
    (9, 'Negada',       'Sem conexão com o tema', null, 'humana'),
    (10, 'Real',        'Pode me mandar por e-mail', null, 'humana'),
    (11, 'Real dois',   'Vou ver com o time', null, 'humana'),
    (12, 'Real três',   'Me chama depois', null, 'humana'),
    (13, 'Recusou',     'Sem conexão', 'Sem interesse no momento', 'humana'),
    (14, 'Indicou',     'Sem conexão', 'Indicou outra pessoa', 'humana'),
    (15, 'Falha',       'Sem conexão', 'Falha de entrega', 'falha_entrega'),
    (16, 'Automática',  'Sem conexão', 'Resposta automática', 'automatica'),
    (17, 'Comentada',   'Sem conexão', 'Tentar de novo à tarde', 'humana'),
    (18, 'À mão',       'Sem conexão', null, 'registro_time'),
    (19, 'Conexão só',  'Conexão', null, 'humana'),
    (20, 'Termina',     'Desculpe, fiquei sem conexão', null, 'humana'),
    -- a análise fora dos começos de frase que a função reconhece
    (21, 'Recusou livre', 'Sem conexão', 'Pediu para encerrar o assunto', 'humana'),
    (22, 'Quer reunião',  'Sem conexão', 'Quer reunião na quinta', 'humana'),
    (23, 'Confirmou',     'Sem conexão', 'Reunião confirmada', 'humana'),
    (24, 'Com data',      'Sem conexão', null, 'registro_time'),
    (25, 'Sem canal',     'Sem conexão', null, 'registro_time'),
    (26, 'Não quero',     'Não quero, me tire da lista', 'Sem interesse', 'humana'),
    (27, 'Análise vazia', 'Sem conexão', '  ', 'registro_time'),
    (28, 'Não quero dois', 'Não quero', 'Sem interesse', 'humana'),
    (29, 'Mudou de ideia', 'Não quero', 'Sem interesse', 'humana'),
    (30, 'Só interesse',  'Sem conexão', null, 'humana'),
    (31, 'Voltou',        'Pode falar comigo', null, 'humana'),
    (32, 'De férias',     'Falo na volta', null, 'humana')) x(g, nome, texto, analise, esperado)) y;

do $t$
declare
  r jsonb; v_tipos jsonb; v_esperado jsonb; v_aud bigint; v_carga banco_central.cargas%rowtype;
begin
  select jsonb_object_agg(nome, esperado) into v_esperado from pg_temp.dia1;
  r := pg_temp.carga('teste_540', 'nova', (select jsonb_agg(j order by g) from pg_temp.dia1));
  v_tipos := pg_temp.tipos('teste_540');
  if v_tipos is distinct from v_esperado then
    raise exception 'FALHOU caso 3: tipos diferentes do esperado: %',
      (select jsonb_object_agg(e.key, v_tipos -> e.key) from jsonb_each(v_esperado) e where v_tipos -> e.key is distinct from e.value);
  end if;
  if pg_temp.interesses('teste_540') <> '{"Recusou": "nao", "Indicou": "indicou", "Confirmou": "interessado", "Não quero": "nao",
      "Não quero dois": "nao", "Mudou de ideia": "nao", "Só interesse": "interessado"}' then
    raise exception 'FALHOU caso 3: interesses %', pg_temp.interesses('teste_540');
  end if;
  raise notice 'MOT-540: caso 3 passou (cópia, dia 1)';

  select max(id) into v_aud from banco_central.auditoria where tabela = 'respostas';
  r := pg_temp.carga('teste_540', 'nova', (select jsonb_agg(j order by g) from pg_temp.dia1));
  select * into v_carga from banco_central.cargas where id = (r ->> 'carga_id')::bigint;
  if v_carga.situacao <> 'ok' or v_carga.resumo -> 'contagens' <> '{}' or jsonb_array_length(v_carga.resumo -> 'divergencias') <> 0
     or exists (select 1 from banco_central.auditoria where tabela = 'respostas' and id > v_aud)
     or pg_temp.tipos('teste_540') is distinct from v_esperado then
    raise exception 'FALHOU caso 4: a cópia igual terminou "%", contagens %', v_carga.situacao, v_carga.resumo -> 'contagens';
  end if;
  -- e a cópia da aba com as linhas corrigidas pela migração também não muda nada
  r := pg_temp.carga('superminas', 'velha', (select jsonb_agg(pg_temp.contato('velha', g, 'Velha ' || g, 'Sem conexão', null,
         case when g <= 2 then null else 'Telefone' end)) from generate_series(1, 28) g)
       || pg_temp.contato('velha', 99, 'Velha respondeu', 'Pode me ligar na terça', null, 'LinkedIn'));
  select * into v_carga from banco_central.cargas where id = (r ->> 'carga_id')::bigint;
  if v_carga.situacao <> 'ok' or v_carga.resumo -> 'contagens' <> '{}' or pg_temp.funil('superminas') <> 1 then
    raise exception 'FALHOU caso 4: a cópia sobre as linhas corrigidas terminou "%", contagens %, funil %', v_carga.situacao,
      v_carga.resumo -> 'contagens', pg_temp.funil('superminas');
  end if;
  raise notice 'MOT-540: caso 4 passou (cópia do dia seguinte, sem mudança nem divergência)';
end $t$;

-- caso 5: a célula muda. O que muda no dia 3, com o tipo esperado e o porquê; quem não está aqui fica como estava
create table pg_temp.dia3 as
select * from (values
    (1,  'Exata',        'Consegui falar, pediu para ligar na quinta', null, true,  'humana', 'a resposta que chegou depois da anotação'),
    (2,  'Maiúscula',    'sem conexao', null, false, 'registro_time', 'a anotação regrafada'),
    (3,  'Sem acento',   'sem conexao', 'Não quer ser contatado', false, 'humana', 'a anotação que ganhou análise'),
    (5,  'Pontuação',    'Sem conexão.', null, true,  'automatica', 'o tipo ajustado à mão, só com a data nova'),
    (10, 'Real',         'Sem conexão', null, false, 'humana', 'a resposta de verdade cuja célula virou "sem conexão"'),
    (11, 'Real dois',    'Sem conexão', null, false, 'humana', 'a resposta com interesse posto à mão'),
    (12, 'Real três',    'Me chama em janeiro', null, false, 'automatica', 'o tipo ajustado à mão, com texto novo'),
    (13, 'Recusou',      'Sem conexão', 'Pediu retorno em janeiro', false, 'humana', 'a recusa com a análise trocada'),
    (15, 'Falha',        'Sem conexão', null, false, 'humana', 'o "humana" posto à mão, com a análise apagada'),
    (16, 'Automática',   'Sem conexão', null, false, 'registro_time', 'a resposta automática que virou anotação'),
    (18, 'À mão',        'Sem conexão', null, true,  'humana', 'o "humana" posto à mão, só com a data nova'),
    (23, 'Confirmou',    'Sem conexão', null, false, 'humana', 'quem confirmou, com a análise apagada'),
    (26, 'Não quero',    'Sem conexão', null, false, 'humana', 'o "não quero" cuja célula virou "sem conexão"'),
    (28, 'Não quero dois', 'Não quero', null, false, 'humana', 'o "não quero" com a análise apagada'),
    (29, 'Mudou de ideia', 'Vamos conversar', 'Aceitou conversar', false, 'humana', 'quem mudou de ideia'),
    (31, 'Voltou',       'Pode falar comigo', 'Falha de entrega', false, 'falha_entrega', 'a resposta que a análise diz ser falha'),
    (32, 'De férias',    'Falo na volta', 'Resposta automática', false, 'automatica', 'a resposta que a análise diz ser automática')
  ) x(g, nome, texto, analise, com_data, esperado, porque);

do $t$
declare r jsonb; v_tipos jsonb; v_int jsonb; v_hoje date := (now() at time zone 'America/Sao_Paulo')::date; v record;
begin
  -- ajustes à mão: tipos e um interesse
  update banco_central.respostas x set tipo = m.tipo
    from (values (5, 'automatica'), (12, 'automatica'), (15, 'humana'), (18, 'humana')) m(g, tipo), banco_central.inscricoes i
   where i.id = x.inscricao_id and i.chave_contato = 'linkedin:teste-540-nova-' || m.g;
  update banco_central.respostas x set interesse = 'interessado' from banco_central.inscricoes i where i.id = x.inscricao_id and i.chave_contato = 'linkedin:teste-540-nova-11';
  r := pg_temp.carga('teste_540', 'nova', (select jsonb_agg(case when d.g is null then a.j
         else pg_temp.contato('nova', d.g, d.nome, d.texto, d.analise, 'Telefone', case when d.com_data then v_hoje end) end order by a.g)
       from pg_temp.dia1 a left join pg_temp.dia3 d on d.g = a.g));
  if (r #>> '{contagens,respostas_alteradas}')::int is distinct from (select count(*) from pg_temp.dia3) then
    raise exception 'FALHOU caso 5 (preparo): % respostas alteradas, esperado %', r #>> '{contagens,respostas_alteradas}', (select count(*) from pg_temp.dia3);
  end if;
  v_tipos := pg_temp.tipos('teste_540');
  for v in select a.nome, coalesce(d.esperado, a.esperado) esperado, coalesce(d.porque, 'quem não mudou') porque
             from pg_temp.dia1 a left join pg_temp.dia3 d on d.g = a.g order by a.g loop
    if v_tipos ->> v.nome is distinct from v.esperado then
      raise exception 'FALHOU caso 5 (%): % ficou como %, esperado %', v.nome, v.porque, v_tipos ->> v.nome, v.esperado;
    end if;
  end loop;
  -- o "não quero" só sai com outro interesse na análise; os outros interesses seguem a análise, como antes
  v_int := pg_temp.interesses('teste_540');
  if v_int <> '{"Recusou": "nao", "Indicou": "indicou", "Não quero": "nao", "Não quero dois": "nao", "Mudou de ideia": "interessado",
      "Só interesse": "interessado", "Real dois": "interessado"}' then
    raise exception 'FALHOU caso 5: interesses %', v_int;
  end if;
  raise notice 'MOT-540: caso 5 passou (a célula muda)';
end $t$;

-- caso 6: a leitura depois das cópias: "não quero" fica fora da Fila (filtro do Cockpit), e só 'humana' é "respondeu"
do $t$
declare v_fila jsonb := pg_temp.fila(); v_diferente jsonb; v_humanas bigint;
begin
  select jsonb_object_agg(a.nome, v_fila -> a.nome) into v_diferente
    from pg_temp.dia1 a left join pg_temp.dia3 d on d.g = a.g
   where v_fila -> a.nome is distinct from case when a.nome not in ('Recusou', 'Não quero', 'Não quero dois')
                                                then to_jsonb(coalesce(d.esperado, a.esperado) = 'humana') end;
  if v_diferente is not null then raise exception 'FALHOU caso 6: a Fila diverge em %', v_diferente; end if;
  select count(*) into v_humanas from jsonb_each_text(pg_temp.tipos('teste_540')) where value = 'humana';
  if pg_temp.funil('teste_540') <> 21 or v_humanas <> 21 then
    raise exception 'FALHOU caso 6: o funil diz %, com % humanas; esperado 21', pg_temp.funil('teste_540'), v_humanas;
  end if;
  raise notice 'MOT-540: caso 6 passou (Fila e funil contam só quem respondeu)';
end $t$;

-- caso 7: permissões
do $t$
declare p text;
begin
  foreach p in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(p, 'banco_central.texto_sem_conexao(text)', 'execute')
       or has_function_privilege(p, 'banco_central.carga_central_diaria(jsonb,text,integer)', 'execute') then
      raise exception 'FALHOU caso 7: % executa uma função da carga', p;
    end if;
  end loop;
  if banco_central.texto_sem_conexao(null) is distinct from false or banco_central.texto_sem_conexao('') then
    raise exception 'FALHOU caso 7: texto vazio ou nulo contou como "sem conexão"';
  end if;
  raise notice 'MOT-540: caso 7 passou (permissões, vazio e nulo)';
end $t$;
