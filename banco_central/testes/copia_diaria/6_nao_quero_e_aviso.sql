-- MOT-545 (repositorio_23): o "não quero" que só sai com "Interessado", os avisos de possível recusa e de possível
-- interesse, e o tipo ajustado à mão sobre "Sem conexão". Roda sobre a cadeia inteira de migrações, num banco descartável,
-- e chama as funções de verdade. Só dado inventado.
--
-- A tabela aba faz o papel da planilha: cada linha é um contato com um toque e uma resposta, e mudar a linha é editar a
-- Central. A coluna avisa diz o que a cópia do dia tem de avisar naquela linha. Dias:
--   1 tudo entra: cada palavra que avisa, o que não avisa, quem já está bloqueado (e por qual caminho)
--   2 a análise muda: o "não quero" que fica e o que sai, e o tipo ajustado à mão com o texto mudando
--   3 a mesma Central, com a célula em outro lugar   4 o prazo, com as datas gravadas mudadas à mão
--   5 a análise antiga muda, a resposta some da Central, e a resposta excluída volta
--   6 a 8 o "não quero" marcado na resposta da fila passa para a da Copies, e a análise dela muda
-- Depois: o acesso e as travas da migração, que o roda.sh passa em MIGRACAO_23. Mutantes: mutantes_6.py.
\set ON_ERROR_STOP on
\set mig `cat "$MIGRACAO_23"`
select set_config('teste.mig', :'mig', false) is not null as migracao_lida \gset
\if :migracao_lida
\else
  \quit 3
\endif

create temp table aba (n int primary key, analise text, avisa text, texto text default 'Resposta de teste', cad text default 'Cadência B',
                       perfil text, nome text, celula text default 'T', canal text default 'LinkedIn', respondeu_em date);

create function pg_temp.payload() returns jsonb language sql as $$
  select jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_545', 'nome', 'Estratégia de teste', 'situacao', 'em_andamento', 'aba_central', 'Aba de teste')),
    'abas_lidas', '["Aba de teste"]'::jsonb, 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_545', 'cadencia_padrao', 'Cadência B', 'copies', '[]'::jsonb,
      'inscricoes', (select jsonb_agg(jsonb_build_object('cadencia', cad, 'nome', coalesce(nome, 'Pessoa ' || n), 'empresa', 'Empresa Teste',
        'andamento', 'Em trabalho', 'slug', perfil, 'ref', 'Aba de teste!P' || n,
        'toques', jsonb_build_array(jsonb_build_object('nome', 'Toque 1', 'toque_n', 1, 'texto', 'Roteiro ' || n, 'canal', canal,
          'aprovacao', 'Aprovado', 'envio', 'enviado', 'enviado_em', '2026-12-10', 'ref', 'Aba de teste!' || celula || n,
          'resposta', case when texto is not null then jsonb_build_object('texto', texto, 'data', respondeu_em, 'analise', analise, 'interesse', null) end))) order by n)
        from aba)))) $$;
create function pg_temp.confere(p_nome text, p_veio text, p_esperado text) returns void language plpgsql as $$
begin
  if p_veio is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, p_veio, p_esperado; end if;
end $$;
-- roda a cópia do dia, compara os avisos de cada linha com a coluna avisa e devolve as contagens
create function pg_temp.dia(p_dia text, p_prazo int default 7) returns jsonb language plpgsql as $$
declare r jsonb; v_carga banco_central.cargas%rowtype; v record; v_esperado int := 0;
begin
  r := banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-545', p_prazo);
  select * into v_carga from banco_central.cargas where id = (r->>'carga_id')::bigint;
  for v in select b.*, (select string_agg(x->>'tipo', ' ' order by o) from jsonb_array_elements(v_carga.resumo->'avisos') with ordinality y(x, o)
                         where x->>'ref' = 'Aba de teste!' || b.celula || b.n) veio from aba b order by b.n loop
    if v.veio is distinct from v.avisa then
      raise exception 'FALHOU % (linha %, "%"): avisou %, esperado %', p_dia, v.n, v.analise, coalesce(v.veio, 'nada'), coalesce(v.avisa, 'nada');
    end if;
    v_esperado := v_esperado + coalesce(array_length(string_to_array(v.avisa, ' '), 1), 0);
  end loop;
  perform pg_temp.confere(p_dia || ', total de avisos', r->>'avisos', v_esperado::text);
  perform pg_temp.confere(p_dia || ', situação da carga', v_carga.situacao, case when v_esperado > 0 then 'com_aviso' else 'ok' end);
  -- só o tipo e a célula: nem nome, nem texto, nem id
  if exists (select 1 from jsonb_array_elements(v_carga.resumo->'avisos') x where x->>'tipo' like 'possivel%' and (select string_agg(k, ' ' order by k) from jsonb_object_keys(x) k) <> 'ref tipo') then
    raise exception 'FALHOU %: aviso com outro campo: %', p_dia, v_carga.resumo->'avisos'->0;
  end if;
  return r->'contagens';
end $$;
-- tipo|interesse da resposta da linha ('-' é nulo)
create function pg_temp.le(p_n int) returns text language sql as $$
  select r.tipo || '|' || coalesce(r.interesse, '-') from banco_central.respostas r join banco_central.toques t on t.id = r.toque_id
   where t.texto = 'Roteiro ' || p_n and r.fonte = 'central' and r.excluido_em is null $$;
create function pg_temp.bloqueada(p_chave text) returns boolean language sql as $$
  select exists (select 1 from cockpit.pessoas_bloqueadas() b join banco_central.pessoas p on p.id = b.pessoa_id where p.chave = p_chave) $$;
-- muda a resposta da linha no banco, como quem ajusta à mão
create function pg_temp.a_mao(p_n int, p_muda text) returns void language plpgsql as $$
begin
  execute format('update banco_central.respostas r set %s from banco_central.toques t where t.id = r.toque_id and t.texto = %L and r.excluido_em is null', p_muda, 'Roteiro ' || p_n);
end $$;

-- Dia 1: tudo entra -----------------------------------------------------------------------------------------------------
insert into aba (n, analise, avisa) values
  -- cada palavra que avisa recusa, no meio da frase ou num começo que a regra não lê
  (1, 'Agradeceu e recusou', 'possivel_recusa'),               (2, 'Respondeu e declinou', 'possivel_recusa'),
  (3, 'Disse estar sem  interesse', 'possivel_recusa'),        (4, 'Comentou que não tem interesse', 'possivel_recusa'),
  (5, 'Por ora nao há interesse', 'possivel_recusa'),          (6, 'Alegou falta de interesse', 'possivel_recusa'),
  (7, 'Não quer contato', 'possivel_recusa'),                  (8, 'AVISOU QUE NÃO QUER', 'possivel_recusa'),
  (9, 'Indicou a colega, mas não quer contato', 'possivel_recusa'),
  (10, 'Interesse no começo, depois recusou', 'possivel_recusa'),
  -- cada palavra que avisa interesse
  (11, 'Mostrou interesse', 'possivel_interesse'),             (12, 'Muito interessado', 'possivel_interesse'),
  (13, 'Está INTERESSADA', 'possivel_interesse'),              (14, 'Na terça, reunião marcada', 'possivel_interesse'),
  (15, 'Pensou e aceitou', 'possivel_interesse'),
  (16, 'Primeiro recusou, depois aceitou', 'possivel_recusa possivel_interesse'),
  -- o que não avisa
  (20, 'Cadência encerrada', null),        (21, 'Pediu para suspender', null),   (22, 'Já tem agência', null),
  (23, 'Agora não, retomar em março', null), (24, 'Disse que não aceitou', null), (25, 'Perfil desinteressado', null),
  (26, 'Tema interessante', null),         (27, null, null),                      (28, 'Indicou a colega, que tem interesse', null),
  (29, 'Resposta automática: sem interesse em fornecedores', null),               (30, 'Falha de entrega, reunião marcada em aberto', null),
  (31, 'Tem outros interesses', null),
  -- o começo que a regra lê: classifica, e não avisa
  (40, 'Recusou', null),                   (41, 'Interessada em ver a proposta', null), (42, 'Interessado', null), (43, 'Interesse claro', null),
  (44, 'Recusou, mas com interesse em 2027', null), (45, 'Não tem interesse, reunião marcada foi engano', null),
  -- os que mudam no dia 2
  (50, 'Recusou', null), (51, 'Recusou', null), (52, 'Declinou', null), (53, 'Sem interesse', null), (54, 'Recusou', null),
  (55, 'Recusou', null), (56, 'Recusou', null), (57, 'Interesse claro', null), (58, 'Recusou', null), (59, 'Interesse claro', null);
-- quem já está bloqueado. A linha que avisaria vem antes da recusa: o aviso só pode ser decidido no fim da cópia
insert into aba (n, analise, avisa, cad, perfil, nome) values
  (60, 'Disse que recusou', null, 'Cadência A', 'teste-545-a', 'Pessoa das duas'),   (61, 'Recusou', null, 'Cadência B', 'teste-545-a', 'Pessoa das duas'),
  (62, 'Mostrou interesse', null, 'Cadência A', 'teste-545-b', 'Outra das duas'),    (63, 'Recusou', null, 'Cadência B', 'teste-545-b', 'Outra das duas'),
  (64, 'Disse que recusou', null, 'Cadência A', null, 'Sem perfil'),                 (65, 'Recusou', null, 'Cadência B', null, 'Sem perfil'),
  (66, 'Disse que recusou', null, 'Cadência A', 'teste-545-c', 'Pediu para sair'),   (67, 'Mostrou interesse', null, 'Cadência B', 'teste-545-c', 'Pediu para sair'),
  (68, 'Disse que recusou', 'possivel_recusa', 'Cadência A', 'teste-545-d', 'Livre com perfil');
insert into aba (n, texto) values (70, 'Sem conexão'), (71, 'Sem conexão'), (72, 'Sem conexão'), (73, null);
insert into banco_central.pessoas (chave, nome, opt_out, fontes) values ('linkedin:teste-545-c', 'Pediu para sair', true, array['teste']),
  -- a pessoa que só se liga à linha 50 pela chave de contato (a inscrição não tem pessoa)
  ('nome:pessoa 50|empresa teste', 'Pessoa 50', false, array['teste']);
do $t$
declare v record;
begin
  perform pg_temp.confere('dia 1, respostas novas', pg_temp.dia('dia 1')->>'respostas_novas', (select count(*)::text from aba where texto is not null));
  for v in select * from (values (1, 'humana|-'), (9, 'humana|indicou'), (10, 'humana|interessado'), (12, 'humana|-'), (29, 'automatica|-'), (30, 'falha_entrega|-'),
      (40, 'humana|nao'), (41, 'humana|interessado'), (42, 'humana|interessado'), (43, 'humana|interessado'), (44, 'humana|nao'), (45, 'humana|nao'),
      (70, 'registro_time|-')) x(n, esperado) loop
    perform pg_temp.confere('dia 1, linha ' || v.n, pg_temp.le(v.n), v.esperado);
  end loop;
  perform pg_temp.confere('dia 1, bloqueio pela chave', pg_temp.bloqueada('nome:pessoa 50|empresa teste')::text, 'true');
  raise notice 'dia 1: o que avisa, o que não avisa e quem já está bloqueado';
end $t$;

-- Dia 2: a análise muda ---------------------------------------------------------------------------------------------------
do $t$ begin
  -- ajustes à mão: o tipo sobre "Sem conexão" (70 fica com o da cópia), e o interesse de quem alguém já leu
  perform pg_temp.a_mao(71, $x$tipo = 'automatica'$x$), pg_temp.a_mao(72, $x$tipo = 'falha_entrega'$x$),
          pg_temp.a_mao(12, $x$interesse = 'interessado'$x$), pg_temp.a_mao(13, $x$interesse = 'neutro'$x$),
          -- o contrário do que o começo da análise diz: alguém leu e decidiu, e a cópia não avisa nem desfaz
          pg_temp.a_mao(58, $x$interesse = null$x$), pg_temp.a_mao(59, $x$interesse = 'nao'$x$);
end $t$;
update aba set avisa = null where n in (12, 13);
update aba b set analise = v.analise, avisa = v.avisa from (values
  (50, 'Indicou a colega', null),                             -- não sai mais com "indicou"
  (51, 'Interessado em conversar', null),                     -- só "interessado" tira
  (52, 'Falha de entrega', null), (53, null, null),           -- o tipo muda, ou a análise some, e o "não quero" fica
  (54, 'Conversamos, está interessada', 'possivel_interesse'), -- bloqueado por ela mesma: alguém precisa ler
  (55, 'Indicou a colega e tem interesse', 'possivel_interesse'),
  (56, 'Repetiu que não quer', null),                         -- já está bloqueado
  (57, 'Pediu material', null)) v(n, analise, avisa) where v.n = b.n;
update aba set texto = 'Sem conexão 22/12' where n in (70, 71, 72);
do $t$
declare v record; v_cont jsonb;
begin
  v_cont := pg_temp.dia('dia 2');
  perform pg_temp.confere('dia 2, contagens', v_cont::text, '{"respostas_alteradas": 11}');
  for v in select * from (values (50, 'humana|nao'), (51, 'humana|interessado'), (52, 'falha_entrega|nao'), (53, 'humana|nao'), (54, 'humana|nao'),
      (55, 'humana|nao'), (56, 'humana|nao'), (57, 'humana|-'), (58, 'humana|-'), (59, 'humana|nao'), (70, 'humana|-'), (71, 'automatica|-'), (72, 'falha_entrega|-')) x(n, esperado) loop
    perform pg_temp.confere('dia 2, linha ' || v.n, pg_temp.le(v.n), v.esperado);
  end loop;
  -- a recusa sem pessoa ligada, em outra cadência, continua bloqueando a pessoa depois do "Indicou…"
  perform pg_temp.confere('dia 2, bloqueio pela chave', pg_temp.bloqueada('nome:pessoa 50|empresa teste')::text, 'true');
  raise notice 'dia 2: o "não quero" só sai com "Interessado", e o tipo ajustado à mão fica';
end $t$;

-- Dia 3: a mesma Central, com uma coluna a mais: a célula de hoje é a que vale no aviso ----------------------------------------
update aba set celula = 'AA' where n in (1, 11);
do $t$
declare v_antes text := (select md5(string_agg(r::text, '|' order by r.id)) from banco_central.respostas r);
begin
  perform pg_temp.confere('dia 3, contagens', pg_temp.dia('dia 3')::text, '{}');
  perform pg_temp.confere('dia 3, nenhuma resposta regravada', (select md5(string_agg(r::text, '|' order by r.id)) from banco_central.respostas r), v_antes);
  raise notice 'dia 3: repetir a cópia avisa de novo, sem gravar nada';
end $t$;

-- Dia 4: o prazo. As datas são gravadas à mão, sem o carimbo de atualização ----------------------------------------------------
alter table banco_central.respostas disable trigger c_carimbo;
do $t$
declare v record; h date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  for v in select * from (values
      (1, h - 6 + time '00:30', null),                       -- entrou há 6 dias: o último dia do aviso
      (2, h - 7 + time '23:30', null),                       -- entrou há 7, já dia seguinte em UTC: não avisa mais
      (3, h - 60 + time '12:00', h - 6 + time '00:30'),      -- antiga, mudou há 6 dias
      (4, h - 60 + time '12:00', h - 7 + time '23:30'),      -- antiga, mudou há 7
      (5, h - 2 + time '12:00', null),                       -- ainda no prazo de 3 dias
      (6, h - 3 + time '12:00', null),                       -- fora do prazo de 3 dias
      (11, h - 7 + time '12:00', null)) x(n, criada, mudada) loop
    perform pg_temp.a_mao(v.n, format('criado_em = %L::timestamp at time zone %L, atualizado_em = %L::timestamp at time zone %2$L', v.criada, 'America/Sao_Paulo', v.mudada));
  end loop;
end $t$;
alter table banco_central.respostas enable trigger c_carimbo;
update aba set avisa = null where n in (2, 4, 11);
do $t$ begin perform pg_temp.dia('dia 4'); end $t$;
update aba set avisa = null where n in (1, 3, 6);
do $t$ begin
  perform pg_temp.dia('dia 4, com prazo de 3 dias', 3);
  raise notice 'dia 4: sete dias de São Paulo, da última mudança ou da entrada';
end $t$;
update aba set avisa = 'possivel_recusa' where n in (1, 3, 6);

-- Dia 5: a análise antiga muda (4), a resposta some da Central (3), e uma resposta excluída é regravada pela cópia (5) -----------
-- na 6, outra fonte tem uma resposta no mesmo toque; na 65, a recusa sem perfil é excluída, e a 64 deixa de estar bloqueada
update aba set analise = 'Disse que declinou', avisa = 'possivel_recusa' where n = 4;
update aba set texto = null, avisa = null where n = 3;
update aba set avisa = 'possivel_recusa' where n = 64;
-- na 7, o canal de um toque antigo muda: o aviso que já existia sai junto com o novo
update aba set canal = 'E-mail', avisa = 'toque_antigo_alterado possivel_recusa' where n = 7;
update aba set texto = null, analise = null where n = 65;
do $t$ begin
  delete from banco_central.respostas r using banco_central.toques t where t.id = r.toque_id and t.texto in ('Roteiro 5', 'Roteiro 65');
  insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, fonte)
  select inscricao_id, id, 'humana', 'Resposta de outra fonte', 'leitura_cowork' from banco_central.toques where texto = 'Roteiro 6';
end $t$;
do $t$ begin
  perform pg_temp.confere('dia 5, contagens', pg_temp.dia('dia 5')::text, '{"toques_alterados": 1, "respostas_novas": 1, "respostas_alteradas": 1}'::jsonb::text);
  raise notice 'dia 5: a análise que muda avisa de novo, e cada resposta avisa uma vez';
end $t$;

-- Dias 6 a 8: o "não quero" que veio da fila ------------------------------------------------------------------------------------
-- Alguém marca o "não quero" na resposta que a fila do S01 gravou (repositorio_20). A Copies traz a mesma resposta, com uma
-- análise que não começa por recusa, e a fila passa a marca para ela. Dali em diante a regra é a desta migração: "Indicou…"
-- não desbloqueia, e "Interessado" sim. A cada dia roda a cópia e depois a fila, na ordem da produção.
insert into banco_central.pessoas (chave, nome, cargo, linkedin_url, fontes)
values ('linkedin:teste-545-fila', 'Pessoa da fila', 'CMO', 'https://www.linkedin.com/in/teste-545-fila', array['teste']);
insert into banco_central.abas_fila (aba, tipo, cadencia_id, codigo_sinal, passos, ligada)
select 'Fila | Teste 545', 'cadencia', id, 'S01', '[{"rotulo": "LinkedIn 1", "toque_n": 1, "canal": "LinkedIn"}]', true from banco_central.cadencias where nome = 'Cadência B';
create function pg_temp.fila() returns jsonb language sql as $$
  select banco_central.fila_grava_cadencia('Fila | Teste 545', jsonb_build_array(jsonb_build_object('id', '', 'campos', jsonb_build_object(
    'andamento', 'respondeu', 'primeiro_toque', '', 'linkedin', 'https://www.linkedin.com/in/teste-545-fila',
    'observacao', to_char(h - 10, 'DD/MM') || E' · LinkedIn 1 enviado\n' || to_char(h - 7, 'DD/MM') || ' · Respondeu (texto de teste)'))), null, false)->'contagens'
    from (select (now() at time zone 'America/Sao_Paulo')::date h) x $$;
create function pg_temp.dia_da_fila(p_dia text, p_analise text, p_avisa text, p_trocadas text, p_esperado text, p_bloqueada boolean) returns void language plpgsql as $$
begin
  update aba set analise = p_analise, avisa = p_avisa where n = 80;
  perform pg_temp.dia(p_dia);
  perform pg_temp.confere(p_dia || ', respostas trocadas', pg_temp.fila()->>'respostas_trocadas', p_trocadas);
  perform pg_temp.confere(p_dia || ', a resposta da Copies', pg_temp.le(80), p_esperado);
  perform pg_temp.confere(p_dia || ', bloqueada', pg_temp.bloqueada('linkedin:teste-545-fila')::text, p_bloqueada::text);
end $$;
do $t$ begin
  perform pg_temp.confere('a fila grava a resposta', pg_temp.fila()->>'respostas_novas', '1');
  update banco_central.respostas set interesse = 'nao' where fonte = 'central_fila';
  perform pg_temp.confere('bloqueada pela resposta da fila', pg_temp.bloqueada('linkedin:teste-545-fila')::text, 'true');
  update aba set avisa = 'possivel_recusa' where n = 7;
  insert into aba (n, perfil, nome, respondeu_em) values (80, 'teste-545-fila', 'Pessoa da fila', (now() at time zone 'America/Sao_Paulo')::date - 7);
  -- o toque que a fila gravou tem mais de 7 dias, e a Copies muda o texto dele: o aviso que já existia
  perform pg_temp.dia_da_fila('dia 6', 'Vai ver com o time', 'toque_antigo_alterado', '1', 'humana|nao', true);
  perform pg_temp.dia_da_fila('dia 7', 'Indicou outra pessoa', null, '0', 'humana|nao', true);
  perform pg_temp.dia_da_fila('dia 8', 'Interessado em conversar', null, '0', 'humana|interessado', false);
  raise notice 'dias 6 a 8: o "não quero" que veio da fila também só sai com "Interessado"';
end $t$;

-- O acesso e as travas da migração ------------------------------------------------------------------------------------------
do $t$
declare v record; v_msg text; c_carga constant text := 'banco_central.carga_central_diaria(jsonb,text,integer)';
begin
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role', 'public']) p(papel) where has_function_privilege(p.papel, c_carga, 'execute')) then
    raise exception 'FALHOU: papel de fora executa a cópia';
  end if;
  for v in select * from (values
      ('já aplicada', 'MOT-545', 'MOT-545', 'repositorio_23: já aplicada'),
      ('sem a repositorio_21', 'MOT-562', 'MOT-000', 'repositorio_23: aplique antes a repositorio_21%'),
      ('função diferente da esperada', 'MOT-545', 'MOT-000', 'repositorio_23: trecho 2 de %carga_central_diaria%aparece 0 vez%')) x(nome, de, para, esperado) loop
    v_msg := 'sem erro';
    begin
      execute replace(pg_get_functiondef(c_carga::regprocedure), v.de, v.para);
      begin
        execute current_setting('teste.mig');
      exception when others then v_msg := sqlerrm;
      end;
      raise exception using errcode = 'P0545', message = 'desfaz';
    exception when sqlstate 'P0545' then null;
    end;
    if v_msg not like v.esperado then raise exception 'FALHOU trava (%): %', v.nome, v_msg; end if;
  end loop;
  raise notice 'acesso fechado e três travas';
end $t$;
