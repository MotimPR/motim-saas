-- Migração repositorio_24_consertos_da_copia (MOT-585). A aplicar depois da revisão e do OK do Felipe, fora da janela da
-- cópia diária (nunca entre 09h00 e 10h30 UTC). Pressupõe a repositorio_23 (MOT-545).
--
-- O que ficou das revisões da repositorio_21 (MOT-562) e da repositorio_23 (MOT-545), num arquivo só.
--
-- REGRA PARA QUEM CORRIGE UM ENVIO DIRETO NO BANCO: preencha também envio_cockpit_por e envio_cockpit_em. Sem essa marca, a
-- cópia do dia seguinte regrava o que a Central ou a fila dizem, e um envio desmarcado volta a "enviado".
--
-- REGRA PARA QUEM GRAVA TOQUE E RESPOSTA: numa transação, só um toque e a resposta dele, nessa ordem. A cópia agora trava toda
-- resposta que está na planilha, e não só a que mudou, e segura as travas até o fim. Quem gravar mais de um toque ou mais de uma
-- pessoa na mesma transação pode cruzar com ela: o banco derruba uma das duas com erro (40P01), sem gravação parcial, e quem caiu
-- tenta de novo. A apagar_pessoa_lgpd grava vários e apaga a resposta antes do toque: não rodar enquanto a cópia roda.
--
-- O que muda:
--   1. toques: envio marcado no Cockpit como "enviado" exige a data (toques_envio_cockpit_data_check). Sem ela, a regra dos 180
--      dias não veria o contato, porque a cópia não mexe no que o Cockpit marcou.
--   2. carga_central_diaria:
--      - as leituras de copies e de toques travam a linha com "for no key update", e não "for update": a tela que grava uma
--        linha filha (chave estrangeira) não espera a cópia terminar. A leitura das respostas passa a travar também: o "não
--        quero" marcado enquanto a cópia roda não se perde mais;
--      - a célula de aprovação vazia não conta como mudança da célula: a mensagem que aguarda nova decisão continua
--        aguardando, com a decisão antiga guardada. Limite: nas copies, o parser.ts manda "pendente" para a célula vazia e para
--        palavra que ele não conhece, e as duas contam como vazia. Se depois a célula repetir a decisão antiga, a copy segue
--        aguardando: resolve-se no Cockpit;
--      - o "não quero" marcado à mão sobre um interesse em dúvida ("Interessado, mas não pode agora") fica quando a análise
--        vira interesse claro, como já ficava sobre o interesse claro, e a cópia avisa. O que a fila passou não é marca à mão;
--      - "agora" e "hoje" encerram a negação, como "mas" e "porém" (Felipe, 25/12/2026: "Sim, passa a avisar"): "Não tinha
--        verba agora tem interesse" avisa possível interesse, e não possível recusa. Só o aviso muda. O que solta o "não
--        quero" continua com a regra de antes (padrao_da_analise('recusa_que_segura')). "Não tem hoje interesse" também passa
--        a avisar possível interesse, efeito aceito por ele. Esse aviso só sai quando a resposta está sem interesse no banco ou
--        com "não quero". Na que tem interesse lido ("Reunião marcada, mas não tem agora interesse"), a frase continua a avisar
--        possível recusa, como antes. Com "não quero" marcado à mão em "Não tem hoje interesse", a pessoa segue bloqueada e o
--        possível interesse sai a cada cópia, por até sete dias; antes não saía nada.
--   3. fila_grava_cadencia: o "não quero" marcado na resposta da fila só cai quando a análise da resposta da Copies é interesse
--      claro, a mesma regra da cópia. "Interessado" marcado à mão, "Disponível…", "Indicou…" e "Interessado? Não" não o
--      derrubam: ele passa para a resposta da Copies, a pessoa continua bloqueada (Felipe, 25/12/2026: "Continua bloqueada")
--      e, se lá dizia "interessado", a carga avisa. Resolve-se escrevendo Interessado ou Recusou no começo da análise. A leitura
--      da resposta da fila também trava a linha.
--   4. Aviso novo na carga, nao_quero_retirado, toda vez que a cópia ou a passagem da fila para a Copies tira um "não quero",
--      também quando foi por interesse claro (Felipe, 25/12/2026: "Avisar sempre"). Só o tipo e a célula do toque na Central
--      (ref). Sai uma vez, e não por sete dias ("Só no dia"): a rotina das 8h lê a última cópia, e por isso a carga repete os
--      avisos das cópias feitas depois da leitura do dia útil anterior. Assim, a segunda cópia da manhã não apaga o aviso, o de
--      uma cópia da tarde sai na manhã seguinte, e nenhum passa disso. Se antes da leitura o "não quero" voltar, não avisa.
--      Os ids das respostas ficam em cargas.resumo, na chave avisos_de_um_dia, que a v_copia_diaria_ultima não mostra.
--   5. As palavras que reconhecem interesse, dúvida e recusa saem de dentro da carga para uma função só, padrao_da_analise, que
--      a carga e a fila usam. São as da repositorio_23, menos o "agora" e o "hoje" acima (o ensaio 7 compara os textos).
--
-- Não muda nenhuma linha: as regras valem a partir da cópia seguinte.
-- Travas (para com erro e não muda nada): falta a repositorio_23, já foi aplicada, um trecho trocado não está na função
-- exatamente uma vez, ou há toque que não cumpre a regra do item 1. Numa transação só (o apply_migration do conector e o
-- psql -1 já fazem assim).
-- Ensaio: banco_central/testes/copia_diaria/7_consertos_da_copia.sql e mutantes_7.py; mais casos nos ensaios 5 e 6.

set local lock_timeout = '15s';

do $$
declare d text := pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure);
begin
  if position('MOT-545' in d) = 0 then
    raise exception 'repositorio_24: aplique antes a repositorio_23_nao_quero_e_aviso';
  end if;
  if position('MOT-585' in d) > 0 then
    raise exception 'repositorio_24: já aplicada';
  end if;
end $$;

-- 1. O envio marcado no Cockpit tem data ----------------------------------------------------------------------------------

alter table banco_central.toques add constraint toques_envio_cockpit_data_check
  check (envio_cockpit_em is null or envio <> 'enviado' or enviado_em is not null);
comment on constraint toques_envio_cockpit_data_check on banco_central.toques is
  'Envio marcado como enviado no Cockpit tem a data (enviado_em): a regra dos 180 dias depende dela, e a cópia diária não mexe no que o Cockpit marcou. Quem corrige um envio direto no banco preenche também envio_cockpit_por e envio_cockpit_em (MOT-585).';

-- 2. As palavras, num lugar só --------------------------------------------------------------------------------------------

create function banco_central.padrao_da_analise(p_qual text) returns text language sql immutable set search_path = '' as $$
  select case p_qual
    -- o começo que é interesse claro
    when 'claro' then '^\s*(interesse\M(?!\s+(nenhum|algum|zero|baixo|pouco)\M)|interessad[oa]s?\M|reuni[aã]o (confirmada|agendada|marcada)|aceitou\M(?!\s+((a\s+)?conex|o\s+convite\s+(de\s+conex|(no|do)\s+linkedin))))'
    -- começa por interesse claro, mas nega, desiste ou fala só da conexão
    when 'duvida' then '^[^.,;/\n]{0,40}\m((n[aã]o|nunca|nem|sem|nenhuma?|zero)\M|m[ií]nimo|baix|pouc|pequen|frac|limitad|inexist|perdid|outra\s+ag[eê]ncia)|\m(desist|cancel|desmarc|bloque|parar\M|descadastr|remov(er|id)|sa(ir|[ií]da)\s+d[aeo]\s+(lista|base|cad[eê]ncia)|sumiu\M|engano\M|(mas|agora|por[eé]m)\s+(n[aã]o|sem)\M|depois\M.*\mn[aã]o\M|n[aã]o\s+(compare|aparec)|sem\s+(respo|retorno))|^\s*aceitou\M(?!\s+((a|uma)\s+)?(convers|fal|marc|bat|reuni|call|particip)).*\m(conex|conect|linkedin|rede\M|pedido|solicita|convite\M(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo)))'
    -- o que nega o interesse que vem logo depois, na mesma linha e sem passar por pontuação nem pelas palavras de corte. [^\S\n]
    -- é qualquer espaço, menos a quebra de linha: em produção (ICU), também o que não quebra (U+00A0)
    when 'nega' then x.nega_ini || x.corte || '|agora|hoje' || x.nega_fim
    -- a análise fala em recusa, para avisar. "Agora não" e "não aceitou a conexão" não contam
    when 'recusa' then x.recusa_ini || x.nega_ini || x.corte || '|agora|hoje' || x.nega_fim || x.recusa_fim
    -- a recusa que segura o "não quero": sem o "agora" e o "hoje", que só mudam o aviso (Felipe, 25/12/2026)
    when 'recusa_que_segura' then x.recusa_ini || x.nega_ini || x.corte || x.nega_fim || x.recusa_fim
  end
  from (select 'mas|por[eé]m|e|se\s+(h[aá]|tem|existe)' as corte,
               '(nenhum|zero|falta(\s+de)?|perd(eu|eram)(\s+o)?|deix(ou|aram)\s+de\s+ter|sem(\s+(qualquer|o\s+menor|muito|mais|real|demonstrar|mostrar))?|(n[aã]o|ñ|n|nunca|nem)([^\S\n]+(?!(' as nega_ini,
               ')\M)[^\s,.;:/()?!–—-]+){0,4})[^\S\n]+' as nega_fim,
               '\m(recus|declin|rejeit|dispens(ou|aram)|negou|negativ|desinteress|' as recusa_ini,
               'interess(e\M|ad[oa])|interesse\s+(nenhum|zero)\M|n[aã]o\s+(quer|quis|desej|gostari|se\s+interess|v(ai|[aã]o)\s+seguir|aceit(ou|aram)\M(?!\s+(a\s+)?conex))|pedi(u|ram)\s+(para|pra)\s+(sair|parar|remover|n[aã]o\s+(ser|enviar|receber))|(?<!agora\s+)n[aã]o,?\s+(muito\s+)?obrigad)' as recusa_fim) x
$$;
comment on function banco_central.padrao_da_analise(text) is
  'As expressões que leem a análise de uma resposta na Central: claro, duvida, nega, recusa e recusa_que_segura. Usadas pela carga_central_diaria e pela interesse_claro. Mudar uma palavra muda quem a cópia avisa ou desbloqueia: pede o OK do Felipe (MOT-545, MOT-585).';

create function banco_central.interesse_claro(p_analise text, p_aceita_duvida boolean default false)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_analise ~* banco_central.padrao_da_analise('claro')
              and p_analise !~* banco_central.padrao_da_analise('recusa_que_segura')
              and (p_aceita_duvida or p_analise !~* banco_central.padrao_da_analise('duvida')), false)
$$;
comment on function banco_central.interesse_claro(text, boolean) is
  'Verdadeiro quando a análise começa por interesse claro, não fala em recusa e não põe o interesse em dúvida: é a única que solta um "não quero" (Felipe, 25/12/2026). Com p_aceita_duvida, a dúvida não conta (MOT-585).';

-- 3. Os avisos que saem uma vez -------------------------------------------------------------------------------------------

create function banco_central.leitura_anterior_da_rotina(p_dia date)
returns timestamptz language sql immutable set search_path = '' as $$
  -- segunda e domingo voltam para a sexta. Os dez minutos antes das 8h são da cópia que começa antes da leitura e termina depois
  select ((p_dia - case extract(isodow from p_dia) when 1 then 3 when 7 then 2 else 1 end) + time '07:50') at time zone 'America/Sao_Paulo'
$$;
comment on function banco_central.leitura_anterior_da_rotina(date) is
  'Quando a rotina das 8h leu a cópia no dia útil anterior a p_dia, com dez minutos de folga: a cópia feita depois disso ainda não foi lida. Não conhece feriado (MOT-585).';

create function banco_central.avisos_de_um_dia(p_itens jsonb, p_ja jsonb, p_refs jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(y.aviso order by y.resposta, y.tipo), '[]'::jsonb)
    from (select distinct r.id as resposta, x.tipo, jsonb_build_object('tipo', x.tipo, 'ref', coalesce(p_refs->>r.id::text, r.fonte_ref)) as aviso
            from jsonb_to_recordset(p_itens) x(tipo text, resposta bigint)
            join banco_central.respostas r on r.id = x.resposta and r.excluido_em is null
           -- ainda vale agora: o "não quero" continua fora; e, no possível interesse, continua lá
           where (r.interesse is not distinct from 'nao') = (x.tipo = 'possivel_interesse')) y
   where not p_ja @> jsonb_build_array(y.aviso)
$$;
comment on function banco_central.avisos_de_um_dia(jsonb, jsonb, jsonb) is
  'Transforma os itens guardados em cargas.resumo (avisos_de_um_dia: tipo e id da resposta) nos avisos da carga (tipo e célula), só os que ainda valem e não estão em p_ja. p_refs traz a célula de hoje por id de resposta (MOT-585).';

-- 4. A cópia diária e a fila de cadência ------------------------------------------------------------------------------------

create or replace function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_24: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

select pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)', array[
  -- 1. as palavras saem para a padrao_da_analise; entram as variáveis dos avisos de um dia
  [$v$  c_claro constant text := '^\s*(interesse\M(?!\s+(nenhum|algum|zero|baixo|pouco)\M)|interessad[oa]s?\M|reuni[aã]o (confirmada|agendada|marcada)|aceitou\M(?!\s+((a\s+)?conex|o\s+convite\s+(de\s+conex|(no|do)\s+linkedin))))';   -- MOT-545: o começo que é interesse claro
  -- MOT-545: começa por interesse claro, mas nega, desiste ou fala só da conexão: o "não quero" fica, e o aviso pede leitura
  c_duvida constant text := '^[^.,;/\n]{0,40}\m((n[aã]o|nunca|nem|sem|nenhuma?|zero)\M|m[ií]nimo|baix|pouc|pequen|frac|limitad|inexist|perdid|outra\s+ag[eê]ncia)|\m(desist|cancel|desmarc|bloque|parar\M|descadastr|remov(er|id)|sa(ir|[ií]da)\s+d[aeo]\s+(lista|base|cad[eê]ncia)|sumiu\M|engano\M|(mas|agora|por[eé]m)\s+(n[aã]o|sem)\M|depois\M.*\mn[aã]o\M|n[aã]o\s+(compare|aparec)|sem\s+(respo|retorno))|^\s*aceitou\M(?!\s+((a|uma)\s+)?(convers|fal|marc|bat|reuni|call|particip)).*\m(conex|conect|linkedin|rede\M|pedido|solicita|convite\M(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo)))';
  -- MOT-545: o que nega o interesse que vem logo depois, na mesma linha e sem passar por pontuação. [^\S\n] é qualquer
  -- espaço, menos a quebra de linha: em produção (ICU), também o que não quebra (U+00A0)
  c_nega constant text := '(nenhum|zero|falta(\s+de)?|perd(eu|eram)(\s+o)?|deix(ou|aram)\s+de\s+ter|sem(\s+(qualquer|o\s+menor|muito|mais|real|demonstrar|mostrar))?|(n[aã]o|ñ|n|nunca|nem)([^\S\n]+(?!(mas|por[eé]m|e|se\s+(h[aá]|tem|existe))\M)[^\s,.;:/()?!–—-]+){0,4})[^\S\n]+';
  -- MOT-545: a análise fala em recusa. "Agora não" e "não aceitou a conexão" não contam
  c_recusa constant text := '\m(recus|declin|rejeit|dispens(ou|aram)|negou|negativ|desinteress|' || c_nega || 'interess(e\M|ad[oa])|interesse\s+(nenhum|zero)\M|n[aã]o\s+(quer|quis|desej|gostari|se\s+interess|v(ai|[aã]o)\s+seguir|aceit(ou|aram)\M(?!\s+(a\s+)?conex))|pedi(u|ram)\s+(para|pra)\s+(sair|parar|remover|n[aã]o\s+(ser|enviar|receber))|(?<!agora\s+)n[aã]o,?\s+(muito\s+)?obrigad)';
$v$,
   $n$  c_claro constant text := padrao_da_analise('claro');   -- MOT-545: o começo que é interesse claro
  c_nega constant text := padrao_da_analise('nega');   -- MOT-545: o que nega o interesse que vem logo depois
  c_recusa constant text := padrao_da_analise('recusa');   -- MOT-545: a análise fala em recusa
  v_ficou text;   -- MOT-585: o interesse com que a resposta ficou
  v_um_dia jsonb := '[]'::jsonb;   -- MOT-585: os avisos que saem uma vez: tipo e id da resposta
  v_refs jsonb := '{}'::jsonb;   -- MOT-585: a célula de hoje de cada resposta que já estava no banco
$n$],
  -- 2. a leitura das copies
  [$v$order by id limit 1 for update;$v$,
   $n$order by id limit 1 for no key update;$n$],
  -- 3. a célula vazia nas copies
  [$v$when vc.aprovacao_cockpit_em is not null or vc.aprovacao_vista = c->>'aprovacao' then vc.aprovacao_vista end;$v$,
   $n$when vc.aprovacao_cockpit_em is not null or vc.aprovacao_vista = c->>'aprovacao'
                        or c->>'aprovacao' = 'pendente'   -- MOT-585: a célula vazia não é decisão (o parser.ts manda "pendente")
                        then vc.aprovacao_vista end;$n$],
  -- 4. a leitura dos toques
  [$v$and excluido_em is null for update;$v$,
   $n$and excluido_em is null for no key update;$n$],
  -- 5. a célula vazia nos toques
  [$v$when vt.aprovacao_cockpit_em is not null or vt.aprovacao_vista = coalesce(t->>'aprovacao', '') then vt.aprovacao_vista end;$v$,
   $n$when vt.aprovacao_cockpit_em is not null or vt.aprovacao_vista = coalesce(t->>'aprovacao', '')
                          or t->>'aprovacao' is null   -- MOT-585: a célula vazia não é decisão
                          then vt.aprovacao_vista end;$n$],
  -- 6. a leitura das respostas
  [$v$select * into vr from respostas where toque_id = v_toq and fonte = 'central' and excluido_em is null order by id limit 1;$v$,
   $n$-- MOT-585: com a trava, o "não quero" marcado no meio da cópia chega antes da leitura ou depois da gravação
          select * into vr from respostas where toque_id = v_toq and fonte = 'central' and excluido_em is null order by id limit 1 for no key update;
          if vr.id is not null then v_refs := v_refs || jsonb_build_object(vr.id::text, t->>'ref'); end if;$n$],
  -- 7. a regra do "não quero"
  [$v$              interesse = case when vr.interesse = 'nao' and ((t#>>'{resposta,analise}' ~* c_claro and t#>>'{resposta,analise}' !~* c_recusa and t#>>'{resposta,analise}' !~* c_duvida) is not true
                                                               or vr.analise ~* c_claro and vr.analise !~* c_recusa and vr.analise !~* c_duvida) then vr.interesse
$v$,
   $n$              -- MOT-585: marcado à mão sobre um interesse em dúvida ("Interessado, mas não pode agora") também fica. O que a
              -- fila passou para cá foi a cópia que gravou, e não uma pessoa
              interesse = case when vr.interesse = 'nao' and (not interesse_claro(t#>>'{resposta,analise}')
                                                               or interesse_claro(vr.analise, vr.atualizado_por not like 'cópia diária da Central%')) then vr.interesse
$n$],
  -- 8. a cópia tirou o "não quero"
  [$v$            where id = vr.id;
$v$,
   $n$            where id = vr.id
            returning interesse into v_ficou;
            if vr.interesse = 'nao' and v_ficou is distinct from 'nao' then
              v_um_dia := v_um_dia || jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', vr.id);
            end if;
$n$],
  -- 9. a recusa que o "agora" e o "hoje" cortam, em resposta com interesse lido
  [$v$             and t#>>'{resposta,analise}' ~* c_recusa then
$v$,
   $n$             -- MOT-585: com interesse lido, o possível interesse não sai, e sem isto a frase cortada ficaria sem aviso nenhum
             and (t#>>'{resposta,analise}' ~* c_recusa
                  or v_int is not null and t#>>'{resposta,analise}' ~* padrao_da_analise('recusa_que_segura')) then
$n$],
  -- 10. os avisos de um dia
  [$v$  update cargas set terminada_em = now(),
$v$,
   $n$  -- MOT-585: os avisos que saem uma vez. A rotina das 8h lê só a última cópia: a de hoje repete os das cópias que vieram depois
  -- da leitura do dia útil anterior, para uma segunda cópia não os apagar. Cada carga guarda só os dela, e por isso nenhum
  -- passa da leitura seguinte
  perform set_config('app.copia_refs', v_refs::text, true);   -- a fila_grava_cadencia, na mesma transação, usa a célula de hoje
  avisos := avisos || avisos_de_um_dia(v_um_dia || coalesce((
    select jsonb_agg(x.item order by cg.id, x.o)
      from cargas cg cross join lateral jsonb_array_elements(cg.resumo->'avisos_de_um_dia') with ordinality x(item, o)
     where cg.tipo = 'copia_diaria' and cg.id <> v_carga
       and cg.iniciada_em >= leitura_anterior_da_rotina(v_hoje)
    ), '[]'::jsonb), avisos, v_refs);
  update cargas set terminada_em = now(),
$n$],
  -- 11. os ids ficam no resumo da carga, fora dos avisos
  [$v$'divergencias', div, 'prazo_aviso_dias', p_prazo_aviso)$v$,
   $n$'divergencias', div, 'prazo_aviso_dias', p_prazo_aviso, 'avisos_de_um_dia', v_um_dia)$n$]]);

select pg_temp.trocar_trecho('banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)', array[
  -- 1. as variáveis
  [$v$  avisos jsonb := '[]'::jsonb; ids jsonb := '[]'::jsonb;
$v$,
   $n$  avisos jsonb := '[]'::jsonb; ids jsonb := '[]'::jsonb;
  v_um_dia jsonb := '[]'::jsonb; um_dia_antes jsonb; v_resumo jsonb; v_novos jsonb;   -- MOT-585: os avisos que saem uma vez
$n$],
  -- 2. o ponto de volta da linha
  [$v$    n_antes := n; ids_antes := ids; v_id := null;
$v$,
   $n$    n_antes := n; ids_antes := ids; um_dia_antes := v_um_dia; v_id := null;
$n$],
  -- 3. a análise da Copies
  [$v$        for q in select x.id, x.interesse, m.id as la, m.interesse as interesse_la
$v$,
   $n$        for q in select x.id, x.interesse, m.id as la, m.interesse as interesse_la, m.analise as analise_la
$n$],
  -- 4. a análise da Copies, na subconsulta
  [$v$left join lateral (select y.id, y.interesse from respostas y$v$,
   $n$left join lateral (select y.id, y.interesse, y.analise from respostas y$n$],
  -- 5. a trava da resposta da fila
  [$v$                    and exists (select 1 from respostas y where y.inscricao_id = vi.id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana') loop
$v$,
   $n$                    and exists (select 1 from respostas y where y.inscricao_id = vi.id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana')
                    for no key update of x loop   -- MOT-585: o "não quero" marcado na resposta da fila no meio da cópia
$n$],
  -- 6. a passagem do "não quero"
  [$v$          if q.interesse = 'nao' and q.interesse_la is distinct from 'interessado' then
            update respostas set interesse = 'nao' where id = q.la;
          end if;
$v$,
   $n$          -- MOT-585: só interesse claro na análise da Copies solta o "não quero" da fila, a mesma regra da cópia
          if q.interesse = 'nao' and q.interesse_la = 'interessado' and interesse_claro(q.analise_la) then
            v_um_dia := v_um_dia || jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', q.la);
          elsif q.interesse = 'nao' and q.interesse_la is distinct from 'nao' then   -- o que já é "não quero" fica com a data e o autor dele
            update respostas set interesse = 'nao' where id = q.la;
            if q.interesse_la = 'interessado' then   -- as duas se contradizem, e alguém precisa ler
              v_um_dia := v_um_dia || jsonb_build_object('tipo', 'possivel_interesse', 'resposta', q.la);
            end if;
          end if;
$n$],
  -- 7. a linha com erro desfaz os avisos dela
  [$v$ids := ids_antes;
$v$,
   $n$ids := ids_antes; v_um_dia := um_dia_antes;
$n$],
  -- 8. o comentário
  [$v$  -- as contagens ficam na carga do dia: o registro do Apps Script ninguém lê todo dia. A situação da carga não muda
$v$,
   $n$  -- as contagens ficam na carga do dia: o registro do Apps Script ninguém lê todo dia. Só os avisos de um dia (MOT-585) entram
  -- nos avisos da carga e mudam a situação dela
$n$],
  -- 9. os avisos de um dia na carga
  [$v$     where id = p_carga_id;
  end if;
  return$v$,
   $n$     where id = p_carga_id;
    if jsonb_array_length(v_um_dia) > 0 then
      select coalesce(resumo, '{}'::jsonb) into v_resumo from cargas where id = p_carga_id;
      v_novos := avisos_de_um_dia(v_um_dia, coalesce(v_resumo->'avisos', '[]'::jsonb), nullif(current_setting('app.copia_refs', true), '')::jsonb);
      update cargas set resumo = v_resumo || jsonb_build_object('avisos', coalesce(v_resumo->'avisos', '[]'::jsonb) || v_novos,
                                                                'avisos_de_um_dia', coalesce(v_resumo->'avisos_de_um_dia', '[]'::jsonb) || v_um_dia),
             situacao = case when situacao = 'ok' and jsonb_array_length(v_novos) > 0 then 'com_aviso' else situacao end
       where id = p_carga_id;
    end if;
  end if;
  return$n$]]);

-- 5. O acesso ---------------------------------------------------------------------------------------------------------------

revoke all on function banco_central.padrao_da_analise(text) from public, anon, authenticated, service_role;
revoke all on function banco_central.interesse_claro(text, boolean) from public, anon, authenticated, service_role;
revoke all on function banco_central.leitura_anterior_da_rotina(date) from public, anon, authenticated, service_role;
revoke all on function banco_central.avisos_de_um_dia(jsonb, jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_grava_cadencia(text, jsonb, bigint, boolean) from public, anon, authenticated, service_role;
