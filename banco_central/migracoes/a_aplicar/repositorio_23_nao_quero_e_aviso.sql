-- Migração repositorio_23_nao_quero_e_aviso (MOT-545). A aplicar depois da revisão e do OK do Felipe, fora da janela da
-- cópia diária (nunca entre 09h00 e 10h30 UTC). Pressupõe a repositorio_21 (MOT-562).
--
-- A cópia diária decide quem recusou contato pelo começo da análise da resposta. Decisões do Felipe em 24/12/2026: o "não
-- quero" vale em todo o Cockpit até a análise da própria resposta virar "Interessado"; e a cópia avisa, sem bloquear
-- sozinha, quando a análise parece recusa sem começar por ela ("Pode seguir com o aviso"). Em 25/12/2026 entraram na lista
-- os pedidos para parar, o "não" com outros verbos, "Não, obrigado" e as outras palavras de recusa ("pode incluir as frases
-- novas de recusa").
--
-- O que muda na carga_central_diaria, só no bloco da resposta e no fim da função:
--   1. O "não quero" só sai com uma análise que comece por interesse claro: interesse, interessado, reunião confirmada,
--      agendada ou marcada, ou aceitou, sem falar em recusa no resto. "Interesse nenhum", "algum", "zero", "baixo" ou
--      "pouco" não é interesse claro, nem "Aceitou a conexão" e "Aceitou o convite no LinkedIn". Se a análise começa por
--      interesse e o põe em dúvida ("Interessado? Não", "Interesse muito baixo", "Reunião marcada e cancelada", "Aceitou
--      conectar"), o "não quero" também fica, e sai o aviso. É uma lista de palavras: frase nova pode escapar.
--      "Indicou…" não tira mais o bloqueio, nem o que só o leitor da Central (copia-central/parser.ts) chama de interesse,
--      como "Disponível…" e "Pediu opções…" (Felipe, 25/12/2026: "só interesse claro desbloqueia"). Nas outras
--      respostas, o que o leitor chama de interesse continua valendo; só deixam de entrar como interessado as frases que
--      não são mais interesse claro, como "Interesse baixo". Quem lê o "não quero" é a cockpit.pessoas_bloqueadas(), que
--      já olha as outras cadências e o contato sem pessoa ligada. O "não quero" marcado à mão numa resposta que já dizia
--      interesse claro fica quando a análise muda; mas sai se ela passar por outra frase e voltar a dizer interesse claro.
--   2. "Interessado" e "Interessada" no começo da análise contam como interesse. Só "Interesse" contava, e quem escrevesse
--      "Interessado" não desbloquearia ninguém.
--   3. Dois avisos novos no resumo da carga, só com o tipo e a célula do toque na Central (ref), sem nome nem texto:
--      - possivel_recusa: a análise fala em recusa sem começar por ela, e o contato não está bloqueado;
--      - possivel_interesse: a análise fala em interesse sem começar por ele nem por recusa, e a resposta está sem interesse
--        registrado, com o contato não bloqueado, ou é ela mesma o "não quero" que bloqueia. Nesse caso avisa também o que
--        só o leitor chama de interesse, e o interesse claro que a Central escreveu depois de alguém marcar o "não quero" à
--        mão. Interesse negado ("não está interessado", "nenhum interesse") avisa recusa.
--      O aviso sai em p_prazo_aviso dias de São Paulo (hoje 7), contando o dia em que a resposta entrou ou mudou. A data é
--      a da linha (atualizado_em ou, se ela nunca mudou, criado_em): uma alteração em massa recomeça a contagem.
--      A carga com aviso e sem divergência termina "com_aviso", como já acontece com os outros avisos.
--   4. O tipo ajustado à mão sobre "Sem conexão" fica quando o texto muda ("Sem conexão 22/12"). Só a anotação da própria
--      cópia (registro_time) vira resposta quando o texto deixa de ser "sem conexão".
--
-- Não muda nenhuma linha: a regra nova vale a partir da cópia seguinte.
-- Travas (para com erro e não muda nada): falta a repositorio_21, já foi aplicada, ou um trecho trocado não está na função
-- exatamente uma vez. Numa transação só (o apply_migration do conector e o psql -1 já fazem assim).
-- Ensaio: banco_central/testes/copia_diaria/6_nao_quero_e_aviso.sql e mutantes_6.py.

set local lock_timeout = '15s';

do $$
declare d text := pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure);
begin
  if position('MOT-562' in d) = 0 then
    raise exception 'repositorio_23: aplique antes a repositorio_21_marca_do_cockpit';
  end if;
  if position('MOT-545' in d) > 0 then
    raise exception 'repositorio_23: já aplicada';
  end if;
end $$;

create or replace function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_23: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

select pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)', array[
  [$v$  v_pulados_ref text[] := '{}';   -- referências (aba!coluna) dos contatos pulados
$v$,
   $n$  v_pulados_ref text[] := '{}';   -- referências (aba!coluna) dos contatos pulados
  v_falas jsonb := '[]'::jsonb;   -- MOT-545: análises que falam em recusa ou em interesse sem começar por isso
  c_claro constant text := '^\s*(interesse\M(?!\s+(nenhum|algum|zero|baixo|pouco)\M)|interessad[oa]s?\M|reuni[aã]o (confirmada|agendada|marcada)|aceitou\M(?!\s+((a\s+)?conex|o\s+convite\s+(de\s+conex|(no|do)\s+linkedin))))';   -- MOT-545: o começo que é interesse claro
  -- MOT-545: começa por interesse claro, mas nega, desiste ou fala só da conexão: o "não quero" fica, e o aviso pede leitura
  c_duvida constant text := '^[^.,;/\n]{0,40}\m((n[aã]o|nunca|nem|sem|nenhuma?|zero)\M|m[ií]nimo|baix|pouc|pequen|frac|limitad|inexist|perdid|outra\s+ag[eê]ncia)|\m(desist|cancel|desmarc|bloque|parar\M|descadastr|remov(er|id)|sa(ir|[ií]da)\s+d[aeo]\s+(lista|base|cad[eê]ncia)|sumiu\M|engano\M|(mas|agora|por[eé]m)\s+(n[aã]o|sem)\M|depois\M.*\mn[aã]o\M|n[aã]o\s+(compare|aparec)|sem\s+(respo|retorno))|^\s*aceitou\M(?!\s+((a|uma)\s+)?(convers|fal|marc|bat|reuni|call|particip)).*\m(conex|conect|linkedin|rede\M|pedido|solicita|convite\M(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo)))';
  -- MOT-545: o que nega o interesse que vem logo depois, na mesma linha e sem passar por pontuação. [^\S\n] é qualquer
  -- espaço, menos a quebra de linha: em produção (ICU), também o que não quebra (U+00A0)
  c_nega constant text := '(nenhum|zero|falta(\s+de)?|perd(eu|eram)(\s+o)?|deix(ou|aram)\s+de\s+ter|sem(\s+(qualquer|o\s+menor|muito|mais|real|demonstrar|mostrar))?|(n[aã]o|ñ|n|nunca|nem)([^\S\n]+(?!(mas|por[eé]m|e|se\s+(h[aá]|tem|existe))\M)[^\s,.;:/()?!–—-]+){0,4})[^\S\n]+';
  -- MOT-545: a análise fala em recusa. "Agora não" e "não aceitou a conexão" não contam
  c_recusa constant text := '\m(recus|declin|rejeit|dispens(ou|aram)|negou|negativ|desinteress|' || c_nega || 'interess(e\M|ad[oa])|interesse\s+(nenhum|zero)\M|n[aã]o\s+(quer|quis|desej|gostari|se\s+interess|v(ai|[aã]o)\s+seguir|aceit(ou|aram)\M(?!\s+(a\s+)?conex))|pedi(u|ram)\s+(para|pra)\s+(sair|parar|remover|n[aã]o\s+(ser|enviar|receber))|(?<!agora\s+)n[aã]o,?\s+(muito\s+)?obrigad)';
$n$],

  [$v$'^\s*(interesse|reuni[aã]o (confirmada|agendada|marcada)|aceitou)' then 'interessado'
$v$,
   $n$c_claro then 'interessado'
$n$],

  [$v$                          -- MOT-540: o texto deixou de ser "sem conexão": a pessoa respondeu
                          when texto_sem_conexao(vr.resumo) and not$v$,
   $n$                          -- MOT-540: o texto deixou de ser "sem conexão": a pessoa respondeu
                          -- MOT-545: só a anotação da cópia vira resposta; o tipo ajustado à mão fica
                          when vr.tipo = 'registro_time' and texto_sem_conexao(vr.resumo) and not$n$],

  [$v$              -- MOT-540: o "não quero" só sai com uma análise que diga outro interesse
              interesse = case when vr.interesse = 'nao' and v_int is null then vr.interesse
$v$,
   $n$              -- MOT-545: o "não quero" só sai quando a análise da própria resposta começa por interesse claro, não fala em
              -- recusa ("Interesse inicial, depois recusou") e não põe o interesse em dúvida ("Interessado? Não").
              -- O v_int não serve: ele também traz a leitura do parser.ts, que chama "Disponível" e "Pediu opções" de
              -- interesse. E se a análise anterior já era interesse claro, o "não quero" foi marcado à mão: a cópia não desfaz
              interesse = case when vr.interesse = 'nao' and ((t#>>'{resposta,analise}' ~* c_claro and t#>>'{resposta,analise}' !~* c_recusa and t#>>'{resposta,analise}' !~* c_duvida) is not true
                                                               or vr.analise ~* c_claro and vr.analise !~* c_recusa and vr.analise !~* c_duvida) then vr.interesse
$n$],

  [$v$            n := jsonb_set(n, '{respostas_alteradas}', to_jsonb(coalesce((n->>'respostas_alteradas')::int, 0) + 1));
          end if;
$v$,
   $n$            n := jsonb_set(n, '{respostas_alteradas}', to_jsonb(coalesce((n->>'respostas_alteradas')::int, 0) + 1));
          end if;
          -- MOT-545: a análise fala em recusa ou em interesse, e a regra acima só lê o começo. Quem avisa é o fim da
          -- função, quando todas as respostas do dia já entraram e se sabe quem está bloqueado
          if v_int is distinct from 'nao'
             and t#>>'{resposta,analise}' ~* c_recusa then
            v_falas := v_falas || jsonb_build_object('tipo', 'possivel_recusa', 'ref', t->>'ref', 'toque', v_toq);
          end if;
          if v_int is distinct from 'nao' and (v_int = 'interessado' and vr.interesse = 'nao'   -- o "não quero" pode ter ficado
                  or (t#>>'{resposta,analise}' ~* c_claro) is not true
                     and t#>>'{resposta,analise}' ~* ('(?<!\m' || c_nega || ')\m(interesse\M(?!\s+(nenhum|zero)\M)|interessad[oa]|reuni[aã]o\s+(confirmada|agendada|marcada)|aceitou)')) then
            v_falas := v_falas || jsonb_build_object('tipo', 'possivel_interesse', 'ref', t->>'ref', 'toque', v_toq);
          end if;
$n$],

  [$v$  update cargas set terminada_em = now(),
$v$,
   $n$  -- MOT-545: o aviso leva só o tipo e a célula, e sai nos p_prazo_aviso dias que começam quando a resposta entrou ou mudou
  avisos := avisos || coalesce((
    select jsonb_agg(x.fala - 'toque' order by x.n)
      from jsonb_array_elements(v_falas) with ordinality x(fala, n)
      join respostas r on r.toque_id = (x.fala->>'toque')::bigint and r.fonte = 'central' and r.excluido_em is null
      join inscricoes ix on ix.id = r.inscricao_id
     where r.tipo = 'humana'
       and r.interesse is distinct from 'neutro'   -- só existe marcado à mão: alguém já leu
       and (coalesce(r.atualizado_em, r.criado_em) at time zone 'America/Sao_Paulo')::date > v_hoje - p_prazo_aviso
       and case when x.fala->>'tipo' = 'possivel_interesse' and r.interesse = 'nao'
                 -- é ela que bloqueia, e alguém precisa ler. Com interesse claro na análise, o "não quero" foi marcado à mão:
                 -- avisa se quem mexeu por último foi a cópia, e não quem marcou
                 then (r.analise ~* c_claro) is not true or r.atualizado_por = current_setting('app.usuario', true)
                when x.fala->>'tipo' = 'possivel_interesse' and r.interesse is not null then false
                else not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = ix.pessoa_id)
                 -- contato sem pessoa ligada: o "não quero" dele vale pela chave
                 and not exists (select 1 from inscricoes iy join respostas ry on ry.inscricao_id = iy.id
                                  where ix.pessoa_id is null and iy.chave_contato = ix.chave_contato and ry.excluido_em is null and ry.interesse = 'nao') end
    ), '[]'::jsonb);
  update cargas set terminada_em = now(),
$n$]]);

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
