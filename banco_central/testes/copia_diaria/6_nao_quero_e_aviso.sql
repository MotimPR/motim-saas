-- MOT-545 (repositorio_23): o "não quero" que só sai com "Interessado", os avisos de possível recusa e de possível
-- interesse, e o tipo ajustado à mão sobre "Sem conexão". Roda sobre a cadeia inteira de migrações, num banco descartável,
-- e chama as funções de verdade. Só dado inventado.
--
-- A tabela aba faz o papel da planilha: cada linha é um contato com um toque e uma resposta, e mudar a linha é editar a
-- Central. A coluna avisa diz o que a cópia do dia tem de avisar naquela linha, e a coluna lido é o interesse que o
-- leitor (copia-central/parser.ts) manda junto: ele marca "interessado" também em "Disponível" e "Pediu opções". Dias:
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
                       perfil text, nome text, celula text default 'T', canal text default 'LinkedIn', respondeu_em date, lido text);

create function pg_temp.payload() returns jsonb language sql as $$
  select jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_545', 'nome', 'Estratégia de teste', 'situacao', 'em_andamento', 'aba_central', 'Aba de teste')),
    'abas_lidas', '["Aba de teste"]'::jsonb, 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_545', 'cadencia_padrao', 'Cadência B', 'copies', '[]'::jsonb,
      'inscricoes', (select jsonb_agg(jsonb_build_object('cadencia', cad, 'nome', coalesce(nome, 'Pessoa ' || n), 'empresa', 'Empresa Teste',
        'andamento', 'Em trabalho', 'slug', perfil, 'ref', 'Aba de teste!P' || n,
        'toques', jsonb_build_array(jsonb_build_object('nome', 'Toque 1', 'toque_n', 1, 'texto', 'Roteiro ' || n, 'canal', canal,
          'aprovacao', 'Aprovado', 'envio', 'enviado', 'enviado_em', '2026-12-10', 'ref', 'Aba de teste!' || celula || n,
          'resposta', case when texto is not null then jsonb_build_object('texto', texto, 'data', respondeu_em, 'analise', analise, 'interesse', lido) end))) order by n)
        from aba)))) $$;
create function pg_temp.confere(p_nome text, p_veio text, p_esperado text) returns void language plpgsql as $$
begin
  if p_veio is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, p_veio, p_esperado; end if;
end $$;
-- roda a cópia do dia, compara os avisos de cada linha com a coluna avisa e devolve as contagens. O aviso de que a cópia tirou
-- um "não quero" (nao_quero_retirado) é da repositorio_24, e fica para o ensaio 7
create function pg_temp.dia(p_dia text, p_prazo int default 7) returns jsonb language plpgsql as $$
declare r jsonb; v_carga banco_central.cargas%rowtype; v record; v_esperado int := 0; v_avisos jsonb; v_retirados int;
begin
  r := banco_central.carga_central_diaria(pg_temp.payload(), 'teste MOT-545', p_prazo);
  select * into v_carga from banco_central.cargas where id = (r->>'carga_id')::bigint;
  select coalesce(jsonb_agg(x order by o) filter (where x->>'tipo' <> 'nao_quero_retirado'), '[]'), count(*) filter (where x->>'tipo' = 'nao_quero_retirado')
    into v_avisos, v_retirados from jsonb_array_elements(v_carga.resumo->'avisos') with ordinality y(x, o);
  for v in select b.*, (select string_agg(x->>'tipo', ' ' order by o) from jsonb_array_elements(v_avisos) with ordinality y(x, o)
                         where x->>'ref' = 'Aba de teste!' || b.celula || b.n) veio from aba b order by b.n loop
    if v.veio is distinct from v.avisa then
      raise exception 'FALHOU % (linha %, "%"): avisou %, esperado %', p_dia, v.n, v.analise, coalesce(v.veio, 'nada'), coalesce(v.avisa, 'nada');
    end if;
    v_esperado := v_esperado + coalesce(array_length(string_to_array(v.avisa, ' '), 1), 0);
  end loop;
  perform pg_temp.confere(p_dia || ', total de avisos', r->>'avisos', (v_esperado + v_retirados)::text);
  perform pg_temp.confere(p_dia || ', situação da carga', v_carga.situacao, case when v_esperado + v_retirados > 0 then 'com_aviso' else 'ok' end);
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
  (17, 'Na sexta, reuniao  confirmada', 'possivel_interesse'), (18, 'Ontem, reunião agendada', 'possivel_interesse'),
  (19, 'Comentou que nao ha interesse', 'possivel_recusa'),
  -- o que não avisa
  (20, 'Cadência encerrada', null),        (21, 'Pediu para suspender', null),   (22, 'Já tem agência', null),
  (23, 'Agora não, retomar em março', null), (24, 'Disse que não aceitou', 'possivel_recusa'), (25, 'Perfil desinteressado', 'possivel_recusa'),
  (26, 'Tema interessante', null),         (27, null, null),                      (28, 'Indicou a colega, que tem interesse', null),
  (29, 'Resposta automática: sem interesse em fornecedores', null),               (30, 'Falha de entrega, reunião marcada em aberto', null),
  (31, 'Tem outros interesses', null),
  -- o começo que a regra lê: classifica, e não avisa
  (40, 'Recusou', null),                   (41, 'Interessada em ver a proposta', null), (42, 'Interessado', null), (43, 'Interesse claro', null),
  (44, 'Recusou, mas com interesse em 2027', null), (45, 'Não tem interesse, reunião marcada foi engano', null),
  -- os que mudam no dia 2
  (50, 'Recusou', null), (51, 'Recusou', null), (52, 'Declinou', null), (53, 'Sem interesse', null), (54, 'Recusou', null),
  (55, 'Recusou', null), (56, 'Recusou', null), (57, 'Interesse claro', null), (58, 'Recusou', null), (59, 'Interesse claro', null),
  (90, 'Recusou', null), (91, 'Recusou', null), (92, 'Recusou', null), (93, 'Recusou', null), (94, 'Recusou', null),
  (95, 'Recusou', null), (96, 'Recusou', null), (97, 'Recusou', null),
  (130, 'Recusou', null), (131, 'Recusou', null), (132, 'Recusou', null), (133, 'Recusou', null), (134, 'Recusou', null),
  (135, 'Recusou', null), (136, 'Recusou', null), (137, 'Recusou', null), (138, 'Recusou', null);
-- o que só o leitor chama de interesse: numa resposta sem "não quero", a leitura dele vale, e a cópia não avisa
insert into aba (n, analise, lido) values (46, 'Disponível na quinta', 'interessado'), (47, 'Disponível, tem interesse', 'interessado'),
  (48, 'Disponível na sexta', 'interessado'), (128, 'Disponível, com interesse', 'interessado');
-- o interesse negado é recusa, e não passa por vírgula nem por "mas"
insert into aba (n, analise, avisa) values
  (100, 'Não está interessado', 'possivel_recusa'),              (101, 'Não tem mais interesse', 'possivel_recusa'),
  (102, 'Nenhum interesse', 'possivel_recusa'),                  (103, 'Zero interesse', 'possivel_recusa'),
  (104, 'Interesse nenhum', 'possivel_recusa'),                  (105, 'Respondeu: interesse zero', 'possivel_recusa'),
  (106, 'Nunca teve interesse', 'possivel_recusa'),              (107, 'Interesse baixo', 'possivel_interesse'),
  (108, 'Interesse pouco claro', 'possivel_interesse'),          (109, 'Agora não mas tem interesse', 'possivel_interesse'),
  (110, 'Não atendeu e demonstrou interesse', 'possivel_interesse'), (111, 'Não pôde falar, interesse em 2027', 'possivel_interesse'),
  (112, 'Interessados em conversar', null),                      (113, 'Interesse algum dia, talvez', 'possivel_interesse'),
  (114, 'Interesse zero', 'possivel_recusa'),
  -- as que alguém lê e marca à mão antes do dia 2
  (122, 'Interessado', null),                                    (123, 'Achei que recusou, mas era engano', 'possivel_recusa'),
  (127, 'Interesse claro', null),                                (129, 'Interessado, mas não pode essa semana', null), (174, 'Interesse claro', null), (175, null, null);
-- a recusa dita de outro jeito: só avisa, não bloqueia. A 164 é um limite conhecido: recusou o canal, e não o contato
insert into aba (n, analise, avisa) values
  (140, 'Pediu para sair da lista', 'possivel_recusa'), (141, 'Pediu para remover o contato', 'possivel_recusa'),
  (142, 'Pediu para não ser mais contatado', 'possivel_recusa'), (143, 'Pediram para não enviar mais mensagens', 'possivel_recusa'),
  (144, 'Pediu pra parar', 'possivel_recusa'), (145, 'Pediu para nao receber nada', 'possivel_recusa'),
  (146, 'Não quis conversar', 'possivel_recusa'), (147, 'Não aceitou a conversa', 'possivel_recusa'),
  (148, 'Não deseja receber contato', 'possivel_recusa'), (149, 'Não gostaria de seguir', 'possivel_recusa'),
  (150, 'Não se interessou', 'possivel_recusa'), (151, 'Agradeceu, mas não vai seguir', 'possivel_recusa'),
  (152, 'Recusaram a proposta', 'possivel_recusa'), (153, 'Rejeitou a proposta', 'possivel_recusa'),
  (154, 'Dispensou o contato', 'possivel_recusa'), (155, 'Dispensaram a conversa', 'possivel_recusa'),
  (156, 'Demonstrou desinteresse', 'possivel_recusa'), (157, 'Resposta negativa', 'possivel_recusa'),
  (158, 'Declina no momento', 'possivel_recusa'), (159, 'Negou a conversa', 'possivel_recusa'),
  (160, 'Não, obrigado', 'possivel_recusa'), (161, 'Nao obrigada', 'possivel_recusa'), (170, 'Não, muito obrigada', 'possivel_recusa'),
  (162, 'Eles não aceitaram', 'possivel_recusa'), (163, 'Eles não vão seguir', 'possivel_recusa'),
  (164, 'Não quis por telefone, prefere e-mail', 'possivel_recusa'),
  -- não é recusa
  (165, 'Pediu para retornar em janeiro', null), (166, 'Não atendeu', null), (167, 'Agora não, obrigado', null),
  (168, 'Não aceitou a conexão', null), (169, 'Não aceitou conexão', null);
-- a análise que começa por interesse claro, numa resposta que a Central dizia recusada. Dia 1, 'Recusou'; dia 2, a frase daqui
create temp table duvida as
-- põe o interesse em dúvida, desiste, ou fala só da conexão: o "não quero" fica, e alguém precisa ler
select 199 + o::int n, frase, false sai from unnest(array[
  'Interessado? Não', 'Interessada nao ficou', 'Interessado nunca ficou', 'Interesse nem tanto', 'Interessado sem agenda',
  'Interesse: nenhum', 'Interesse em nenhuma das ofertas', 'Interesse - zero', 'Interesse mínimo', 'Interesse muito baixo',
  'Interesse ainda pouco claro', 'Interesse pequeno no momento', 'Interesse fraco', 'Interesse limitado',
  'Interesse inexistente', 'Interesse perdido', 'Reunião marcada com outra agência', 'Reunião agendada, mas desistiu',
  'Reunião marcada, e depois cancelada', 'Reunião marcada, depois desmarcou', 'Aceitou falar, e depois bloqueou a gente',
  'Interesse no começo, e mandou parar', 'Interessada, depois pediu descadastro',
  'Interessada, e solicitou remover o contato', 'Interessada, solicitou ser removida',
  'Interessado, solicitou sair da lista', 'Interessado, solicitou saída da base', 'Interessado, vai sair da cadência',
  'Interesse no começo, sumiu', 'Reunião marcada, foi engano', 'Interessado, mas não agora', 'Interessada, agora não',
  'Interessado, porém não este ano', 'Interesse claro, mas sem verba', 'Interessada no início, depois disse que não',
  'Reunião marcada, não compareceu', 'Reunião confirmada, não apareceu', 'Aceitou falar, sem resposta',
  'Aceitou falar, sem retorno', 'Aceitou minha conexão', 'Aceitou conectar', 'Aceitou no LinkedIn', 'Aceitou entrar na rede',
  'Aceitou o pedido', 'Aceitou a solicitação', 'Aceitou o convite', 'Aceitou convite no LinkedIn',
  'Aceitou meu convite de conexão']) with ordinality x(frase, o)
union all
-- interesse claro, com o "não" ou o "sem" falando de outra coisa: o "não quero" sai
select 259 + o::int, frase, true from unnest(array[
  'Reunião marcada para a semana que vem', 'Interessado, não tem pressa', 'Reunião marcada. Não precisa confirmar',
  'Interessado; sem data ainda', 'Interessada / sem data ainda', E'Interessado\nNão atende de manhã',
  'Interessado em conversar com o time todo na próxima quinta e não antes', 'Interessado, quer sair da agência atual',
  'Interessado, hoje está com outra agência', 'Interessado, depois de março', 'Aceitou conversar no LinkedIn',
  'Aceitou falar pelo LinkedIn', 'Aceitou marcar pelo LinkedIn', 'Aceitou bater um papo no LinkedIn',
  'Aceitou a reunião pelo LinkedIn', 'Aceitou uma call pelo LinkedIn', 'Aceitou participar pelo LinkedIn',
  'Aceitou o convite pra conversar', 'Aceitou o convite para uma call', 'Aceitou o convite para um café',
  'Aceitou o convite para o papo', 'Aceitou o convite da reunião', 'Interessado, e aceitou a conexão',
  'Reunião agendada para sexta', 'Reuniao marcada na terça']) with ordinality x(frase, o);
insert into aba (n, analise) select n, 'Recusou' from duvida;
-- o que nega o interesse: até quatro palavras depois do "não", na mesma linha e sem passar por pontuação, "mas", "porém", "e" nem "se há"
insert into aba (n, analise, avisa) select 299 + o, frase, 'possivel_recusa' from unnest(array[
  'Falta interesse do lado deles', 'Perdeu o interesse', 'Perderam o interesse', 'Perdeu interesse',
  'Deixou de ter interesse', 'Deixaram de ter interesse', 'Sem qualquer interesse', 'Sem o menor interesse',
  'Sem muito interesse', 'Sem mais interesse', 'Sem real interesse', 'Respondeu sem demonstrar interesse',
  'Respondeu sem mostrar interesse', 'Ñ tem interesse', 'n tem interesse', 'Nem um pouco interessado',
  'Não faz parte do interesse da empresa', 'Não está mais assim tão interessada',
  E'Disse estar sem\tinteresse']) with ordinality x(frase, o);
insert into aba (n, analise, avisa) select 319 + o, frase, 'possivel_interesse' from unnest(array[
  'Não consegui falar com ele mostrou interesse', 'Não pode agora porém tem interesse', 'Não sei se há interesse',
  'Não disse se tem interesse', 'Não sabe se existe interesse', 'Não atendeu / interessada, retomar',
  'Não atendeu (tem interesse)', '(não atendeu) tem interesse', 'Não atendeu? Tem interesse', 'Não atendeu! Tem interesse',
  'Não atendeu – tem interesse', 'Não atendeu — tem interesse', 'Não atendeu - tem interesse',
  E'Não atendeu\nTem interesse, ligar amanhã', E'Não atendeu\ninteresse em 2027', 'Aceitou a conexão no LinkedIn',
  'Aceitou conexão', 'Aceitou o convite de conexão', 'Aceitou o convite no LinkedIn',
  'Aceitou o convite do LinkedIn', 'Não atendeu. Tem interesse', 'Não atendeu; tem interesse', 'Não atendeu: tem interesse']) with ordinality x(frase, o);
-- o leitor chama de interesse tudo o que começa por "aceitou": a resposta nova entra como interessado, e não avisa
update aba set lido = 'interessado', avisa = null where n between 320 and 345 and analise like 'Aceitou %';
-- o "não" que nega é uma palavra inteira: o fim de um nome não nega
insert into aba (n, analise, avisa) values (346, 'Nelson tem interesse', 'possivel_interesse'), (347, 'Edson muito interessado', 'possivel_interesse');
-- quem já está bloqueado. A linha que avisaria vem antes da recusa: o aviso só pode ser decidido no fim da cópia
insert into aba (n, analise, avisa, cad, perfil, nome) values
  (60, 'Disse que recusou', null, 'Cadência A', 'teste-545-a', 'Pessoa das duas'),   (61, 'Recusou', null, 'Cadência B', 'teste-545-a', 'Pessoa das duas'),
  (62, 'Mostrou interesse', null, 'Cadência A', 'teste-545-b', 'Outra das duas'),    (63, 'Recusou', null, 'Cadência B', 'teste-545-b', 'Outra das duas'),
  (64, 'Disse que recusou', null, 'Cadência A', null, 'Sem perfil'),                 (65, 'Recusou', null, 'Cadência B', null, 'Sem perfil'),
  (176, 'Disse que recusou', null, 'Cadência A', null, 'Sem perfil, repetida'),      (177, 'Recusou', null, 'Cadência B', null, 'Sem perfil, repetida'),
  (66, 'Disse que recusou', null, 'Cadência A', 'teste-545-c', 'Pediu para sair'),   (67, 'Mostrou interesse', null, 'Cadência B', 'teste-545-c', 'Pediu para sair'),
  (68, 'Disse que recusou', 'possivel_recusa', 'Cadência A', 'teste-545-d', 'Livre com perfil'),
  (124, 'Vai ver com o time', null, 'Cadência A', 'teste-545-antiga', 'Pessoa repetida'), (125, 'Vai ver com o time', null, 'Cadência A', 'teste-545-nova', 'Pessoa que fica');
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
      (46, 'humana|interessado'), (47, 'humana|interessado'), (104, 'humana|-'), (107, 'humana|-'), (108, 'humana|-'), (112, 'humana|interessado'), (113, 'humana|-'), (114, 'humana|-'),
      (140, 'humana|-'), (152, 'humana|-'), (160, 'humana|-'), (70, 'registro_time|-')) x(n, esperado) loop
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
          pg_temp.a_mao(58, $x$interesse = null$x$), pg_temp.a_mao(59, $x$interesse = 'nao'$x$), pg_temp.a_mao(48, $x$interesse = null$x$);
  perform pg_temp.a_mao(122, $x$interesse = 'nao'$x$), pg_temp.a_mao(129, $x$interesse = 'nao'$x$), pg_temp.a_mao(123, $x$interesse = 'neutro'$x$),
          pg_temp.a_mao(127, $x$interesse = null$x$), pg_temp.a_mao(128, $x$interesse = null$x$),
          -- o tipo ajustado à mão numa resposta que não era "Sem conexão"
          pg_temp.a_mao(175, $x$tipo = 'registro_time'$x$);
  -- a fila passou o "não quero" para uma resposta de interesse claro: quem mexeu por último não foi a cópia da Central
  perform set_config('app.usuario', 'cópia diária da Central (Fila | Teste 545)', true);
  perform pg_temp.a_mao(174, $x$interesse = 'nao'$x$);
end $t$;
update aba set avisa = null where n in (12, 13, 123);
update aba set avisa = 'possivel_interesse' where n = 128;     -- a análise fala em interesse, e a resposta ficou sem nenhum
-- o mesmo com as cinco que só aceitaram a conexão: alguém tirou o interesse que o leitor pôs, e não é interesse claro
do $t$ begin perform pg_temp.a_mao(n, $x$interesse = null$x$) from generate_series(335, 339) n; end $t$;
update aba set avisa = 'possivel_interesse' where n between 335 and 339;
-- a pessoa marcou "não quero" sobre um interesse claro, e a Central mudou depois: a marca fica, e a cópia avisa que as duas
-- se contradizem. Na 59 e na 129, em que a análise põe o interesse em dúvida, nada mudou depois da marca: não avisa
update aba set analise = 'Interessado no começo, e pediu tempo', avisa = 'possivel_interesse' where n = 122;
update aba b set analise = v.analise, avisa = v.avisa from (values
  (50, 'Indicou a colega', null),                             -- não sai mais com "indicou"
  (51, 'Interessado em conversar', null),                     -- só "interessado" tira
  (52, 'Falha de entrega', null), (53, null, null),           -- o tipo muda, ou a análise some, e o "não quero" fica
  (54, 'Conversamos, está interessada', 'possivel_interesse'), -- bloqueado por ela mesma: alguém precisa ler
  (55, 'Indicou a colega e tem interesse', 'possivel_interesse'),
  (56, 'Repetiu que não quer', null),                         -- já está bloqueado
  (57, 'Pediu material', null),
  -- começa por interesse claro e fala em recusa: o "não quero" fica, e alguém precisa ler
  (130, 'Interesse inicial, depois recusou', 'possivel_interesse'), (131, 'Interessado não está, sem interesse mesmo', 'possivel_interesse'),
  (138, 'Aceitou conversar, depois pediu para sair da lista', 'possivel_interesse'),
  (132, 'Interesse zero', null)) v(n, analise, avisa) where v.n = b.n;   -- é recusa, e já está bloqueado
-- só interesse claro desbloqueia: o que só o leitor chama de interesse não tira o "não quero"
update aba b set analise = v.analise, avisa = v.avisa, lido = 'interessado' from (values
  (90, 'Disponível na quinta', 'possivel_interesse'),         -- seguem bloqueados, e alguém precisa ler
  (91, 'Pediu opções de data', 'possivel_interesse'), (92, 'Abriu espaço na agenda', 'possivel_interesse'), (93, 'Pediu portfólio', 'possivel_interesse'),
  (94, 'Disponível, tem interesse', 'possivel_interesse'),
  -- aceitar a conexão no LinkedIn não é interesse claro; aceitar outra coisa é
  (133, 'Aceitou a conexão no LinkedIn, sem resposta', 'possivel_interesse'), (134, 'Aceitou o convite no LinkedIn', 'possivel_interesse'),
  (135, 'Aceitou o convite de conexao', 'possivel_interesse'), (136, 'Aceitou o convite para a reunião', null),
  (137, 'Aceitou conexão', 'possivel_interesse'),
  (95, 'Aceitou conversar', null), (96, 'Reunião confirmada', null), (97, 'Interesse explícito', null)) v(n, analise, avisa) where v.n = b.n;
update aba b set analise = d.frase, avisa = case when not d.sai then 'possivel_interesse' end from duvida d where d.n = b.n;
update aba set texto = 'Sem conexão 22/12' where n in (70, 71, 72);
update aba set texto = 'Outra anotação' where n = 175;
do $t$
declare v record; v_cont jsonb;
begin
  v_cont := pg_temp.dia('dia 2');
  perform pg_temp.confere('dia 2, contagens', v_cont::text, '{"respostas_alteradas": 103}');
  for v in select * from (values (50, 'humana|nao'), (51, 'humana|interessado'), (52, 'falha_entrega|nao'), (53, 'humana|nao'), (54, 'humana|nao'),
      (55, 'humana|nao'), (56, 'humana|nao'), (57, 'humana|-'), (58, 'humana|-'), (59, 'humana|nao'),
      (90, 'humana|nao'), (91, 'humana|nao'), (92, 'humana|nao'), (93, 'humana|nao'), (94, 'humana|nao'),
      (95, 'humana|interessado'), (96, 'humana|interessado'), (97, 'humana|interessado'), (122, 'humana|nao'), (123, 'humana|neutro'), (127, 'humana|-'), (128, 'humana|-'), (129, 'humana|nao'), (130, 'humana|nao'),
      (131, 'humana|nao'), (132, 'humana|nao'), (133, 'humana|nao'), (134, 'humana|nao'), (135, 'humana|nao'), (137, 'humana|nao'), (138, 'humana|nao'), (136, 'humana|interessado'), (70, 'humana|-'), (71, 'automatica|-'), (72, 'falha_entrega|-'),
      (174, 'humana|nao'), (175, 'registro_time|-')) x(n, esperado) loop
    perform pg_temp.confere('dia 2, linha ' || v.n, pg_temp.le(v.n), v.esperado);
  end loop;
  for v in select n, frase, case when sai then 'humana|interessado' else 'humana|nao' end esperado from duvida loop
    perform pg_temp.confere('dia 2, linha ' || v.n || ', "' || v.frase || '"', pg_temp.le(v.n), v.esperado);
  end loop;
  -- a recusa sem pessoa ligada, em outra cadência, continua bloqueando a pessoa depois do "Indicou…"
  perform pg_temp.confere('dia 2, bloqueio pela chave', pg_temp.bloqueada('nome:pessoa 50|empresa teste')::text, 'true');
  raise notice 'dia 2: o "não quero" só sai com "Interessado", e o tipo ajustado à mão fica';
end $t$;

-- Ainda no dia 2: duas pessoas viram uma, e a chave antiga volta com "Recusou" em outra cadência. Nasce uma pessoa nova, e só
-- ela é bloqueada: o "não quero" dela não cala o aviso de quem ficou
do $t$ begin
  perform banco_central.juntar_pessoas((select id from banco_central.pessoas where chave = 'linkedin:teste-545-nova'),
                                       (select id from banco_central.pessoas where chave = 'linkedin:teste-545-antiga'), 'mesma pessoa', 'teste');
end $t$;
update aba set analise = 'Disse que recusou', avisa = 'possivel_recusa' where n = 124;
-- a análise que falava em recusa (130) ou em dúvida (200) passa a só dizer interesse: esse "não quero" veio da Central, e não de uma marca à mão, e sai
update aba set analise = 'Interessado em conversar', avisa = null where n in (130, 200);
insert into aba (n, analise, cad, perfil, nome) values (126, 'Recusou', 'Cadência B', 'teste-545-antiga', 'Pessoa repetida');
do $t$ begin
  perform pg_temp.dia('dia 2, pessoa juntada');
  perform pg_temp.confere('dia 2, linha 130 com interesse claro', pg_temp.le(130), 'humana|interessado');
  perform pg_temp.confere('dia 2, linha 200 com interesse claro', pg_temp.le(200), 'humana|interessado');
  perform pg_temp.confere('dia 2, a pessoa nova da chave antiga', pg_temp.bloqueada('linkedin:teste-545-antiga')::text, 'true');
  perform pg_temp.confere('dia 2, a pessoa que ficou', pg_temp.bloqueada('linkedin:teste-545-nova')::text, 'false');
  raise notice 'dia 2: a recusa de quem ficou, depois de juntar duas pessoas, avisa';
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
-- ainda no dia 5, a recusa do contato sem pessoa que não está na Central de hoje, e que continua valendo pela chave: a que a
-- fila gravou (64), e a de uma inscrição excluída (177, que sai da Central; a 176 é a outra inscrição do mesmo contato)
do $t$ begin
  insert into banco_central.respostas (inscricao_id, toque_id, tipo, resumo, interesse, fonte)
  select inscricao_id, id, 'humana', 'Resposta da fila', 'nao', 'central_fila' from banco_central.toques where texto = 'Roteiro 64';
  update banco_central.inscricoes i set excluido_em = now() from banco_central.toques t where t.inscricao_id = i.id and t.texto = 'Roteiro 177';
end $t$;
delete from aba where n = 177;
update aba set avisa = null where n = 64;
update aba set avisa = 'possivel_recusa' where n = 7;  -- o canal já não muda
do $t$ begin
  perform pg_temp.dia('dia 5, recusa pela chave');
  raise notice 'dia 5: a recusa da fila e a de inscrição excluída calam o aviso do contato sem pessoa';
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
  insert into aba (n, perfil, nome, respondeu_em) values (80, 'teste-545-fila', 'Pessoa da fila', (now() at time zone 'America/Sao_Paulo')::date - 7);
  -- o toque que a fila gravou tem mais de 7 dias, e a Copies muda o texto dele: o aviso que já existia
  perform pg_temp.dia_da_fila('dia 6', 'Conversou e mostrou interesse', 'toque_antigo_alterado', '1', 'humana|nao', true);
  -- a marca chegou pela fila, depois da cópia: com a mesma Central, a cópia seguinte avisa
  perform pg_temp.dia_da_fila('dia 6, a cópia de novo', 'Conversou e mostrou interesse', 'possivel_interesse', '0', 'humana|nao', true);
  perform pg_temp.dia_da_fila('dia 7', 'Indicou outra pessoa', null, '0', 'humana|nao', true);
  update aba set lido = 'interessado' where n = 80;
  perform pg_temp.dia_da_fila('dia 7, só o leitor diz interesse', 'Disponível na quinta', 'possivel_interesse', '0', 'humana|nao', true);
  perform pg_temp.dia_da_fila('dia 8', 'Interessado em conversar', null, '0', 'humana|interessado', false);
  raise notice 'dias 6 a 8: o "não quero" que veio da fila também só sai com "Interessado"';
end $t$;

-- O acesso e as travas da migração ------------------------------------------------------------------------------------------
do $t$
declare v record; v_msg text; c_carga constant text := 'banco_central.carga_central_diaria(jsonb,text,integer)';
  c_trecho constant text := E'  v_pulados_ref text[] := \'{}\';   -- referências (aba!coluna) dos contatos pulados\n';
begin
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role', 'public']) p(papel) where has_function_privilege(p.papel, c_carga, 'execute')) then
    raise exception 'FALHOU: papel de fora executa a cópia';
  end if;
  for v in select * from (values
      ('já aplicada', 'MOT-545', 'MOT-545', 'repositorio_23: já aplicada'),
      ('sem a repositorio_21', 'MOT-562', 'MOT-000', 'repositorio_23: aplique antes a repositorio_21%'),
      ('função diferente da esperada', 'MOT-545', 'MOT-000', 'repositorio_23: trecho 2 de %carga_central_diaria%aparece 0 vez%'),
      -- o primeiro trecho aparece duas vezes, a segunda dentro de um comentário
      ('trecho repetido', 'MOT-545', 'MOT-000', 'repositorio_23: trecho 1 de %carga_central_diaria%aparece 2 vez%')) x(nome, de, para, esperado) loop
    v_msg := 'sem erro';
    begin
      execute replace(replace(pg_get_functiondef(c_carga::regprocedure), v.de, v.para),
                      case when v.nome = 'trecho repetido' then c_trecho else '' end, c_trecho || '/*' || c_trecho || '*/');
      begin
        execute current_setting('teste.mig');
      exception when others then v_msg := sqlerrm;
      end;
      raise exception using errcode = 'P0545', message = 'desfaz';
    exception when sqlstate 'P0545' then null;
    end;
    if v_msg not like v.esperado then raise exception 'FALHOU trava (%): %', v.nome, v_msg; end if;
  end loop;
  raise notice 'acesso fechado e quatro travas';
end $t$;
