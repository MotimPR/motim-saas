-- MOT-540: "sem conexão" (ligação que não completou) não é resposta da pessoa. Roda sobre a cadeia inteira de migrações
-- (com as de a_aplicar), num banco descartável, e chama as funções de verdade: a carga_central_diaria, a
-- cockpit.ler_fila_do_dia (logado como membro) e a v_resumo_estrategia. Só dado inventado.
--
-- O roda.sh passa em MIGRACAO_19 o caminho da repositorio_19: os casos da correção executam o arquivo de verdade, sobre
-- 28 linhas de teste com os ids e o formato medidos em produção.
--   1 correção: 28 anotações gravadas como 'humana' e 1 resposta de verdade. Antes, a Fila e o funil dizem 29; depois,
--     1. As 28 pessoas seguem na Fila, o texto fica, o toque segue planejado, a auditoria tem o antes e o depois, e
--     restaurar(id) desfaz uma delas. Rodar o arquivo de novo não muda nada.
--   2 travas: com 27 linhas, com 29, com 28 mas uma trocada, ou com uma linha fora do formato (de várias formas), o arquivo para com erro e nada muda.
--   3 cópia, dia 1: "sem conexão" e as variações de caixa, acento, espaço e pontuação entram como 'registro_time'; o texto
--     que só contém essas palavras é 'humana'; a análise com recusa, falha de entrega ou resposta automática vale mais.
--   4 cópia, dia 2, igual: nenhuma resposta nova nem alterada, nenhuma divergência, carga 'ok', nenhum tipo muda.
--   5 cópia, dia 3: a célula que vira resposta de verdade passa a 'humana'; a que vira "sem conexão" passa a
--     'registro_time', menos a de quem já tem interesse registrado; tipo ajustado à mão fica.
--   6 leitura depois das cópias: a Fila e o funil contam só quem respondeu.
--   7 a texto_sem_conexao não é executável por papel de fora.
-- Controle negativo e mutantes: mutantes_3.py (com a função da carga como era antes, o caso 3 falha). O caso 2 roda antes
-- do 1, porque as travas se provam sobre as linhas ainda por corrigir.

\set mig `cat "$MIGRACAO_19"`
select set_config('teste.mig', :'mig', false) is not null as migracao_lida \gset
\if :migracao_lida
\else
  \quit 3
\endif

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

-- caso 2: as travas (antes da correção; cada variação é desfeita)
do $t$
declare
  v record; v_msg text; v_antes jsonb := pg_temp.tipos('superminas'); v_toque bigint; v_insc bigint;
begin
  select toque_id, inscricao_id into v_toque, v_insc from banco_central.respostas where id = 110;
  for v in select * from (values
      ('27 linhas', 'update banco_central.respostas set resumo = ''Falou comigo'' where id = 110'),
      ('29 linhas', format('insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte) values (%s, %s, ''humana'', ''sem conexao'', ''central'')', v_insc, v_toque)),
      ('28 linhas, uma trocada', format('update banco_central.respostas set resumo = ''Falou comigo'' where id = 110; insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte) values (%s, %s, ''humana'', ''Sem conexão'', ''central'')', v_insc, v_toque)),
      ('com data', 'update banco_central.respostas set recebida_em = now() where id = 110'),
      ('com análise', 'update banco_central.respostas set analise = ''Pediu retorno'' where id = 110'),
      ('com interesse', 'update banco_central.respostas set interesse = ''neutro'' where id = 110'),
      ('outra fonte', 'update banco_central.respostas set fonte = ''leitura_cowork'' where id = 110'),
      ('outro canal', 'update banco_central.respostas set canal = ''E-mail'' where id = 110'),
      ('sem canal virou canal', 'update banco_central.respostas set canal = ''E-mail'' where id = 97'),
      ('toque de outra inscrição', 'update banco_central.respostas set toque_id = (select toque_id from banco_central.respostas where id = 111) where id = 110'),
      ('toque excluído', format('delete from banco_central.toques where id = %s', v_toque)),
      ('inscrição excluída', format('delete from banco_central.inscricoes where id = %s', v_insc)),
      ('toque enviado', format('update banco_central.toques set envio = ''enviado'' where id = %s', v_toque)),
      ('resposta excluída', 'delete from banco_central.respostas where id = 110'),
      ('outra estratégia', 'update banco_central.estrategias set codigo = ''outra_540'' where codigo = ''superminas''')) x(nome, mexe) loop
    v_msg := null;
    begin
      execute v.mexe;
      begin
        execute current_setting('teste.mig');
      exception when raise_exception then
        get stacked diagnostics v_msg = message_text;
      end;
      -- cada variação para na trava dela: a da lista (quais linhas) ou a do formato (como elas estão)
      if v_msg is null or v_msg not like (case when v.nome like '% linhas%' or v.nome = 'com interesse'
                                              then 'repositorio_19: %fora da lista medida%nada mudou'
                                              else 'repositorio_19: das 28 linhas, %no formato medido%nada mudou' end) then
        raise exception 'FALHOU caso 2 (%): a migração não parou na trava certa (%)', v.nome, coalesce(v_msg, 'sem erro');
      end if;
      if exists (select 1 from banco_central.respostas where tipo = 'registro_time') then
        raise exception 'FALHOU caso 2 (%): a trava parou, mas alguma linha mudou', v.nome;
      end if;
      raise exception using errcode = 'P0540', message = 'desfaz a variação';
    exception when sqlstate 'P0540' then null;
    end;
  end loop;
  if pg_temp.tipos('superminas') <> v_antes then raise exception 'FALHOU caso 2: sobrou mudança das variações'; end if;
  raise notice 'MOT-540: caso 2 passou (travas)';
end $t$;

-- caso 1: a correção
do $t$
declare
  v_fila jsonb; v_antes jsonb; v_aud bigint; n bigint; v_id bigint;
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

  -- de novo: nada
  select max(id) into v_aud from banco_central.auditoria;
  begin
    execute current_setting('teste.mig');
  exception when raise_exception then raise exception 'FALHOU caso 1: a segunda vez parou (%)', sqlerrm;
  end;
  if exists (select 1 from banco_central.auditoria where id > v_aud) then raise exception 'FALHOU caso 1: a segunda vez mudou algo'; end if;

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

-- casos 3 e 4: a cópia, dois dias iguais
create table pg_temp.dia1 as
select pg_temp.contato('nova', g, nome, texto, analise) j, nome, esperado, g from (values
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
    (17, 'Comentada',   'Sem conexão', 'Tentar de novo à tarde', 'registro_time'),
    (18, 'À mão',       'Sem conexão', null, 'registro_time'),
    (19, 'Conexão só',  'Conexão', null, 'humana'),
    (20, 'Termina',     'Desculpe, fiquei sem conexão', null, 'humana')) x(g, nome, texto, analise, esperado);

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
  if (select interesse from banco_central.respostas x join banco_central.inscricoes i on i.id = x.inscricao_id
       where i.chave_contato = 'linkedin:teste-540-nova-13') is distinct from 'nao' then
    raise exception 'FALHOU caso 3: a recusa perdeu o interesse "nao"';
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

-- caso 5: a célula muda
do $t$
declare r jsonb; v_tipos jsonb; v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  -- ajustes à mão: um tipo em cada sentido e um interesse
  update banco_central.respostas x set tipo = 'humana' from banco_central.inscricoes i where i.id = x.inscricao_id and i.chave_contato = 'linkedin:teste-540-nova-18';
  update banco_central.respostas x set tipo = 'automatica' from banco_central.inscricoes i where i.id = x.inscricao_id and i.chave_contato = 'linkedin:teste-540-nova-12';
  update banco_central.respostas x set interesse = 'interessado' from banco_central.inscricoes i where i.id = x.inscricao_id and i.chave_contato = 'linkedin:teste-540-nova-11';
  r := pg_temp.carga('teste_540', 'nova', (select jsonb_agg(case g
      when 1 then pg_temp.contato('nova', 1, 'Exata', 'Consegui falar, pediu para ligar na quinta', null, 'Telefone', v_hoje)
      when 2 then pg_temp.contato('nova', 2, 'Maiúscula', 'sem conexao', null)
      when 10 then pg_temp.contato('nova', 10, 'Real', 'Sem conexão', null)
      when 11 then pg_temp.contato('nova', 11, 'Real dois', 'Sem conexão', null)
      when 12 then pg_temp.contato('nova', 12, 'Real três', 'Me chama em janeiro', null)
      when 18 then pg_temp.contato('nova', 18, 'À mão', 'Sem conexão', null, 'Telefone', v_hoje)
      else j end order by g) from pg_temp.dia1));
  if (r #>> '{contagens,respostas_alteradas}')::int is distinct from 6 then
    raise exception 'FALHOU caso 5 (preparo): % respostas alteradas, esperado 6', r #>> '{contagens,respostas_alteradas}';
  end if;
  v_tipos := pg_temp.tipos('teste_540');
  if v_tipos ->> 'Exata' <> 'humana' then raise exception 'FALHOU caso 5: a resposta que chegou depois da anotação ficou como %', v_tipos ->> 'Exata'; end if;
  if v_tipos ->> 'Maiúscula' <> 'registro_time' then raise exception 'FALHOU caso 5: a anotação regrafada virou %', v_tipos ->> 'Maiúscula'; end if;
  if v_tipos ->> 'Real' <> 'registro_time' then raise exception 'FALHOU caso 5: a célula que virou "sem conexão" ficou como %', v_tipos ->> 'Real'; end if;
  if v_tipos ->> 'Real dois' <> 'humana' then raise exception 'FALHOU caso 5: quem tem interesse registrado virou %', v_tipos ->> 'Real dois'; end if;
  if v_tipos ->> 'Real três' <> 'automatica' then raise exception 'FALHOU caso 5: o tipo ajustado à mão virou %', v_tipos ->> 'Real três'; end if;
  if v_tipos ->> 'À mão' <> 'humana' then raise exception 'FALHOU caso 5: o "humana" ajustado à mão virou %', v_tipos ->> 'À mão'; end if;
  raise notice 'MOT-540: caso 5 passou (a célula muda)';
end $t$;

-- caso 6: a leitura depois das cópias
do $t$
declare v_fila jsonb := pg_temp.fila(); v_diferente jsonb; v_humanas bigint;
begin
  select jsonb_object_agg(d.nome, v_fila -> d.nome) into v_diferente
    from pg_temp.dia1 d
   where d.nome <> 'Recusou'  -- "não quero" sai da Fila pelo filtro do Cockpit
     and v_fila -> d.nome is distinct from to_jsonb(d.nome in ('Exata', 'Contém fim', 'Contém começo', 'Negada', 'Real dois', 'Indicou', 'À mão', 'Conexão só', 'Termina'));
  if v_diferente is not null or v_fila ? 'Recusou' then raise exception 'FALHOU caso 6: a Fila diverge em %', coalesce(v_diferente, '"Recusou" apareceu'); end if;
  select count(*) into v_humanas from jsonb_each_text(pg_temp.tipos('teste_540')) where value = 'humana';
  if pg_temp.funil('teste_540') <> 10 or v_humanas <> 10 then
    raise exception 'FALHOU caso 6: o funil diz %, com % humanas; esperado 10', pg_temp.funil('teste_540'), v_humanas;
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
