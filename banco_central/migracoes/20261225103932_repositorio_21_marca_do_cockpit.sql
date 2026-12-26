-- Migração repositorio_21_marca_do_cockpit (MOT-562). A aplicar depois da revisão e do OK do Felipe, fora da janela da
-- cópia diária (nunca entre 09h00 e 10h30 UTC). Pressupõe a repositorio_20 (MOT-560).
--
-- A cópia diária regravava toda manhã a aprovação e o envio com o valor da Central, e desfazia o que alguém tivesse marcado
-- no Cockpit. Decisões do Felipe em 24/12/2026: "O que foi marcado no Cockpit" (a cópia não mexe nisso, e o resto continua
-- vindo da Central) e, quando o texto muda na Central depois da aprovação, "Volta a aguardar aprovação".
--
-- O que faz, numa transação:
--   1. copies e toques ganham a marca do Cockpit: quem decidiu e quando. No toque, a aprovação e o envio têm marcas
--      separadas. Esta migração não marca nada: quem grava as marcas são as telas (MOT-564 e MOT-567).
--   2. carga_central_diaria, para cada copy e cada toque:
--      - aprovação marcada e texto igual: a aprovação fica. Texto, canal e nome seguem a Central;
--      - aprovação marcada e texto diferente: volta a aguardar e perde a marca, porque a decisão era daquele texto. A
--        aprovacao_vista guarda o que a Central dizia nesse dia, e a linha espera até alguém decidir no Cockpit ou até a
--        célula de aprovação mudar na Central. Sem isso, a cópia do dia seguinte aprovaria o texto novo com o "Aprovado"
--        que já estava lá;
--      - mensagem já enviada: a aprovação não volta, porque ela já saiu ("Não, se já foi enviada", Felipe, 24/12/2026). Se
--        o envio for desfeito depois, volta: ninguém aprovou o texto novo. O texto_mudou_em é o que permite saber;
--      - envio marcado: o envio e a data ficam, mesmo quando o texto muda;
--      - envio que a fila gravou (fonte central_fila): o envio e a data ficam até a Central confirmar, com "enviado" e a
--        data. Planejado, não enviado, suspenso e "enviado" sem data não confirmam. Sem isso, quem entrasse na Copies com
--        o envio por marcar voltaria a ser elegível no S01, e o sem data seria pedido de novo na Fila de hoje;
--      - envio da fila confirmado pela Central: a fonte vira 'central', e dali em diante o toque segue a Central, também
--        se ela desmarcar. Em cadência fechada a fonte não muda;
--      - sem marca: segue a Central, como antes. Apagar a marca devolve a linha a ela na cópia seguinte.
--      A linha é travada na leitura (for update): a marca feita durante a cópia não fica com o valor da Central por baixo.
--      O resultado conta, em copies_ e em toques_: do_cockpit (com marca), diferentes_da_central (a aprovação, o envio ou a
--      data não são os da Central) e voltaram_a_aguardar (o texto mudou, ou o envio de um texto que já tinha mudado foi
--      desfeito). E toques_da_fila_que_a_central_nega:
--      o banco guarda o envio da fila, e a Central diz não enviado ou suspenso. É contagem, e não divergência.
--      Limite: o texto e o envio podem mudar na mesma cópia, e aí a aprovação fica num texto que quem aprovou não viu. Os
--      toques enviados com aprovação do Cockpit e texto_mudou_em maior que a aprovacao_cockpit_em são os que podem estar
--      nesse caso. A lista também traz a mensagem que já estava enviada quando o texto mudou: a cópia é diária e não sabe
--      o que veio antes no mesmo dia.
--      Limite: o envio que a fila gravou e que não houve não sai com "Não enviado" direto na Copies, nem pela linha da
--      fila (a fila_grava_cadencia não toca em toque que a Copies já assumiu). Na Copies são duas cópias: "Enviado" com
--      data e, depois da cópia do dia, "Não enviado" (ensaio 7b do 4_fila_de_cadencia.sql). Em cadência fechada, ou para
--      quem não está na Copies, só a marca do Cockpit (MOT-567) corrige; até ela existir, no banco, com o OK do Felipe.
--   3. fila_grava_cadencia (a aba "Fila | Sinais CMO"): com o envio marcado, o envio e a data do toque não mudam; o sinal
--      que falta continua sendo preenchido. Sem a marca, o toque anotado na fila volta a enviado, e a fila só corrige a
--      data do envio que ela mesma gravou: envio de outra origem, com data, fica com a data dele.
--      Limite: no toque de outra origem ainda não enviado, a fila grava o envio e a data, e a fonte continua a antiga. A
--      linha da fila não corrige mais essa data, e um "planejado" da Central desfaz o envio. Em 24/12/2026 nenhuma função
--      do banco cria um toque assim.
--
-- Travas (para com erro e não muda nada): falta a repositorio_20, já foi aplicada, ou um trecho trocado não está na função
-- exatamente uma vez. Numa transação só (o apply_migration do conector e o psql -1 já fazem assim).
-- Ensaio: banco_central/testes/copia_diaria/5_marca_do_cockpit.sql e mutantes_5.py.

set local lock_timeout = '15s';

do $$
begin
  if to_regprocedure('banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)') is null then
    raise exception 'repositorio_21: aplique antes a repositorio_20_fila_de_cadencia';
  end if;
  if exists (select 1 from information_schema.columns
              where table_schema = 'banco_central' and table_name = 'copies' and column_name = 'aprovacao_cockpit_em') then
    raise exception 'repositorio_21: já aplicada';
  end if;
end $$;

-- 1. A marca -------------------------------------------------------------------------------------------------------

alter table banco_central.copies
  add column aprovacao_cockpit_por text,
  add column aprovacao_cockpit_em timestamptz,
  add column aprovacao_vista text,
  add constraint copies_aprovacao_cockpit_check check ((aprovacao_cockpit_por is null) = (aprovacao_cockpit_em is null));

alter table banco_central.toques
  add column aprovacao_cockpit_por text,
  add column aprovacao_cockpit_em timestamptz,
  add column aprovacao_vista text,
  add column texto_mudou_em timestamptz,
  add column envio_cockpit_por text,
  add column envio_cockpit_em timestamptz,
  add constraint toques_aprovacao_cockpit_check check ((aprovacao_cockpit_por is null) = (aprovacao_cockpit_em is null)),
  add constraint toques_envio_cockpit_check check ((envio_cockpit_por is null) = (envio_cockpit_em is null));

comment on column banco_central.copies.aprovacao_cockpit_por is
  'Quem decidiu a aprovação no Cockpit. Com a marca, a cópia diária não muda a aprovação enquanto o texto for o mesmo. Vazio: a aprovação segue a Central (MOT-562).';
comment on column banco_central.copies.aprovacao_cockpit_em is 'Quando a aprovação foi decidida no Cockpit. Anda junto com aprovacao_cockpit_por.';
comment on column banco_central.copies.aprovacao_vista is
  'Preenchida pela cópia diária quando o texto muda depois da decisão no Cockpit: a aprovação que a Central tinha nesse dia. Enquanto a Central disser o mesmo, a linha segue aguardando (MOT-562).';
comment on column banco_central.toques.aprovacao_cockpit_por is
  'Quem decidiu a aprovação no Cockpit. Com a marca, a cópia diária não muda a aprovação enquanto o texto for o mesmo. Vazio: a aprovação segue a Central (MOT-562).';
comment on column banco_central.toques.aprovacao_cockpit_em is 'Quando a aprovação foi decidida no Cockpit. Anda junto com aprovacao_cockpit_por.';
comment on column banco_central.toques.aprovacao_vista is
  'Preenchida pela cópia diária quando o texto muda depois da decisão no Cockpit: a aprovação que a Central tinha nesse dia (vazio vira texto vazio). Enquanto a Central disser o mesmo, a linha segue aguardando (MOT-562).';
comment on column banco_central.toques.texto_mudou_em is
  'Quando a cópia diária viu o texto mudar na Central pela última vez. Depois da aprovacao_cockpit_em, o texto atual ainda não foi aprovado no Cockpit: a aprovação só fica enquanto a mensagem estiver enviada (MOT-562).';
comment on column banco_central.toques.envio_cockpit_por is
  'Quem marcou o envio no Cockpit. Com a marca, a cópia diária não muda o envio nem a data, mesmo que o texto mude. Vazio: o envio segue a Central (MOT-562). O enviado_por é de outras cargas e não protege a linha.';
comment on column banco_central.toques.envio_cockpit_em is 'Quando o envio foi marcado no Cockpit (a data do envio é enviado_em). Anda junto com envio_cockpit_por.';

-- 2 e 3. As duas funções que gravam em copies e em toques ----------------------------------------------------------

create or replace function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_21: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

select pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)', array[
  [$v$  v_exc bigint;   -- MOT-471: inscrição excluída do mesmo contato
$v$,
   $n$  v_exc bigint;   -- MOT-471: inscrição excluída do mesmo contato
  -- MOT-562: o texto mudou depois da decisão no Cockpit; e o que a linha deve ter (a marca do Cockpit ou a Central)
  v_volta boolean; v_vista text; v_apr text; v_env text; v_env_em timestamptz;
  -- o envio que a fila gravou: a Central confirma quando diz enviado com a data; antes disso, vale o da fila
  v_confirma boolean; v_da_fila boolean; v_fonte text;
$n$],

  -- copies
  [$v$ and variacao is not distinct from c->>'variacao' and excluido_em is null order by id limit 1;
      if not found then
$v$,
   $n$ and variacao is not distinct from c->>'variacao' and excluido_em is null order by id limit 1 for update;
      -- MOT-562: a decisão do Cockpit vale para o texto que ela viu; se ele mudou, a linha aguarda uma decisão nova, no
      -- Cockpit ou na Central (a célula de aprovação diferente da que estava lá quando o texto mudou)
      v_volta := vc.aprovacao_cockpit_em is not null and vc.texto is distinct from c->>'texto';
      v_vista := case when v_volta then c->>'aprovacao'
                      when vc.aprovacao_cockpit_em is not null or vc.aprovacao_vista = c->>'aprovacao' then vc.aprovacao_vista end;
      v_apr := case when vc.aprovacao_cockpit_em is not null and not v_volta then vc.aprovacao
                    when v_vista is not null then 'aguardando' else c->>'aprovacao' end;
      if not found then
$n$],
  [$v$      elsif vc.texto is distinct from c->>'texto' or vc.canal is distinct from c->>'canal' or vc.aprovacao is distinct from c->>'aprovacao' then
$v$,
   $n$      elsif vc.texto is distinct from c->>'texto' or vc.canal is distinct from c->>'canal' or vc.aprovacao is distinct from v_apr
         or vc.aprovacao_vista is distinct from v_vista then
$n$],
  [$v$        update copies set texto = c->>'texto', canal = c->>'canal', aprovacao = c->>'aprovacao',
$v$,
   $n$        update copies set texto = c->>'texto', canal = c->>'canal', aprovacao = v_apr, aprovacao_vista = v_vista,
          aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,
          aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,
$n$],
  [$v$        n := jsonb_set(n, '{copies_alteradas}', to_jsonb(coalesce((n->>'copies_alteradas')::int, 0) + 1));
      end if;
$v$,
   $n$        n := jsonb_set(n, '{copies_alteradas}', to_jsonb(coalesce((n->>'copies_alteradas')::int, 0) + 1));
      end if;
      if vc.aprovacao_cockpit_em is not null and not v_volta then
        n := jsonb_set(n, '{copies_do_cockpit}', to_jsonb(coalesce((n->>'copies_do_cockpit')::int, 0) + 1));
      end if;
      if v_apr is distinct from c->>'aprovacao' then
        n := jsonb_set(n, '{copies_diferentes_da_central}', to_jsonb(coalesce((n->>'copies_diferentes_da_central')::int, 0) + 1));
      end if;
      if v_volta then
        n := jsonb_set(n, '{copies_voltaram_a_aguardar}', to_jsonb(coalesce((n->>'copies_voltaram_a_aguardar')::int, 0) + 1));
      end if;
$n$],

  -- toques
  [$v$        select * into vt from toques where inscricao_id = v_ins and toque_n = (t->>'toque_n')::smallint and excluido_em is null;
$v$,
   $n$        select * into vt from toques where inscricao_id = v_ins and toque_n = (t->>'toque_n')::smallint and excluido_em is null for update;
        -- MOT-562: o envio marcado no Cockpit fica, mesmo quando o texto muda; e o que a fila gravou, até a Central confirmar
        v_confirma := t->>'envio' is not distinct from 'enviado' and t->>'enviado_em' is not null;
        v_da_fila := vt.fonte = 'central_fila' and vt.envio = 'enviado' and not v_confirma;
        v_env := case when vt.envio_cockpit_em is not null or v_da_fila then vt.envio else t->>'envio' end;
        v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila then vt.enviado_em
                         else (t->>'enviado_em')::date::timestamp at time zone 'America/Sao_Paulo' end;
        v_fonte := case when vt.fonte = 'central_fila' and v_confirma and not v_cad_fechada then 'central' else vt.fonte end;
        -- a aprovação, como nas copies (aqui o valor é o texto da célula, que pode ser vazia). Só volta o que não está enviado
        v_volta := vt.aprovacao_cockpit_em is not null and v_env is distinct from 'enviado'
          and (vt.texto is distinct from t->>'texto' or coalesce(vt.texto_mudou_em > vt.aprovacao_cockpit_em, false));
        v_vista := case when v_volta then coalesce(t->>'aprovacao', '')
                        when vt.aprovacao_cockpit_em is not null or vt.aprovacao_vista = coalesce(t->>'aprovacao', '') then vt.aprovacao_vista end;
        v_apr := case when vt.aprovacao_cockpit_em is not null and not v_volta then vt.aprovacao
                      when v_vista is not null then 'Aguardando aprovação' else t->>'aprovacao' end;
$n$],
  [$v$           or vt.aprovacao is distinct from t->>'aprovacao' or vt.envio is distinct from t->>'envio'
           or (vt.enviado_em at time zone 'America/Sao_Paulo')::date is distinct from (t->>'enviado_em')::date then
$v$,
   $n$           or vt.aprovacao is distinct from v_apr or vt.aprovacao_vista is distinct from v_vista or vt.envio is distinct from v_env
           or vt.fonte is distinct from v_fonte or (vt.enviado_em at time zone 'America/Sao_Paulo')::date is distinct from (v_env_em at time zone 'America/Sao_Paulo')::date then
$n$],
  [$v$          update toques set nome = t->>'nome', canal = t->>'canal', texto = t->>'texto', aprovacao = t->>'aprovacao', envio = t->>'envio',
            enviado_em = (t->>'enviado_em')::date::timestamp at time zone 'America/Sao_Paulo', fonte_ref = t->>'ref', carga_id = v_carga
$v$,
   $n$          update toques set nome = t->>'nome', canal = t->>'canal', texto = t->>'texto', aprovacao = v_apr, aprovacao_vista = v_vista,
            aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,
            aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,
            -- a hora do relógio, e não a do começo da cópia: a decisão pode ter chegado no meio dela
            texto_mudou_em = case when vt.texto is distinct from t->>'texto' then clock_timestamp() else texto_mudou_em end,
            envio = v_env, enviado_em = v_env_em, fonte = v_fonte, fonte_ref = t->>'ref', carga_id = v_carga
$n$],
  [$v$          n := jsonb_set(n, '{toques_alterados}', to_jsonb(coalesce((n->>'toques_alterados')::int, 0) + 1));
        end if;
$v$,
   $n$          n := jsonb_set(n, '{toques_alterados}', to_jsonb(coalesce((n->>'toques_alterados')::int, 0) + 1));
        end if;
        if (vt.aprovacao_cockpit_em is not null and not v_volta) or vt.envio_cockpit_em is not null then
          n := jsonb_set(n, '{toques_do_cockpit}', to_jsonb(coalesce((n->>'toques_do_cockpit')::int, 0) + 1));
        end if;
        if v_apr is distinct from t->>'aprovacao' or v_env is distinct from t->>'envio'
           or (v_env_em at time zone 'America/Sao_Paulo')::date is distinct from (t->>'enviado_em')::date then
          n := jsonb_set(n, '{toques_diferentes_da_central}', to_jsonb(coalesce((n->>'toques_diferentes_da_central')::int, 0) + 1));
        end if;
        if v_da_fila and vt.envio_cockpit_em is null and t->>'envio' in ('nao_enviado', 'suspenso') then
          n := jsonb_set(n, '{toques_da_fila_que_a_central_nega}', to_jsonb(coalesce((n->>'toques_da_fila_que_a_central_nega')::int, 0) + 1));
        end if;
        if v_volta then
          n := jsonb_set(n, '{toques_voltaram_a_aguardar}', to_jsonb(coalesce((n->>'toques_voltaram_a_aguardar')::int, 0) + 1));
        end if;
$n$]]);

select pg_temp.trocar_trecho('banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)', array[
  [$v$        elsif to_char(vt.enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') is distinct from to_char(q.dia, 'DD/MM')
$v$,
   $n$        -- MOT-562: com o envio marcado no Cockpit, o envio e a data são os de lá
        elsif (vt.envio_cockpit_em is null and (vt.envio is distinct from 'enviado'
               or ((vt.fonte = c_origem or vt.enviado_em is null)
                   and to_char(vt.enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') is distinct from to_char(q.dia, 'DD/MM'))))
$n$],
  [$v$            update toques set enviado_em = case when to_char(enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') = to_char(q.dia, 'DD/MM')
$v$,
   $n$            update toques set envio = case when envio_cockpit_em is null then 'enviado' else envio end,
              enviado_em = case when envio_cockpit_em is not null
                                                  or (envio = 'enviado' and fonte is distinct from c_origem and enviado_em is not null)
                                                  or to_char(enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') = to_char(q.dia, 'DD/MM')
$n$]]);

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_grava_cadencia(text, jsonb, bigint, boolean) from public, anon, authenticated, service_role;
