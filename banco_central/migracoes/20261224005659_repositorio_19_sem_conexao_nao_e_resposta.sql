-- Migração repositorio_19_sem_conexao_nao_e_resposta (MOT-540). A aplicar depois da revisão e do OK do Felipe, fora da
-- janela da cópia diária (nunca entre 09h00 e 10h30 UTC). Pressupõe a repositorio_18 (MOT-471).
--
-- "Sem conexão", na linha Resposta de um toque da Central, é a ligação que não completou: não é resposta da pessoa
-- (decisões do Felipe em 23/12/2026: "Autorizo na origem" e "Sim, não completou"). A carga_central_diaria gravava como
-- tipo 'humana' todo texto sem análise de falha ou de resposta automática, e a Fila do Cockpit e a v_resumo_estrategia
-- contavam a pessoa como "respondeu". O tipo nasce aqui, na função SQL; a Edge Function copia-central só repassa o texto
-- e não muda.
--
-- O que faz, numa transação:
--   1. banco_central.texto_sem_conexao(text): verdadeiro só quando o texto INTEIRO é "sem conexão", sem olhar caixa,
--      acento, espaço nem pontuação. "Estou sem conexão, me liga amanhã" é resposta e continua 'humana'.
--   2. carga_central_diaria: esse texto, sem nenhuma análise, entra como 'registro_time' (anotação do time, valor que o
--      check da tabela já aceita). Com qualquer análise escrita ("Não quer ser contatado", "Quer reunião na quinta"),
--      segue a regra de antes: a função só reconhece alguns começos de frase, e na dúvida a pessoa conta como resposta.
--      Quando a célula muda de "sem conexão" para uma resposta de verdade, o tipo muda junto, mesmo sem análise nova
--      (antes, só a análise reclassificava, e a resposta que chegasse depois ficaria escondida). O contrário não vale:
--      quem já está como 'humana', pela cópia ou à mão, não vira anotação porque uma ligação seguinte não completou.
--      E o interesse 'nao' só sai com uma análise nova que diga outro interesse; apagar ou trocar a análise por um texto
--      que a função não reconhece não devolve à Fila quem disse "não quero" (defeito de antes, achado na revisão da 162).
--   3. As 28 linhas gravadas nas cargas 53 e 57 passam de 'humana' para 'registro_time'. Só o tipo muda: o texto, o toque
--      e a inscrição ficam. A auditoria guarda o antes e o depois de cada linha, e banco_central.restaurar(id) desfaz.
-- O toque não muda: segue 'planejado', não conta como enviado, e a pessoa continua na Fila, sem o "respondeu".
--
-- Travas (para com erro e não muda nada): a função da carga não é a da repositorio_18, ou um trecho trocado não está
-- lá exatamente uma vez; as linhas a corrigir não são as 28 medidas em 23/12/2026, com o formato medido (os ids, fonte
-- central, sem data, sem análise e sem interesse, presas a toque planejado da mesma inscrição, 26 no canal Telefone e 2
-- sem canal, na estratégia superminas). Se a planilha ganhar outra anotação antes da aplicação, a trava para de
-- propósito: medir de novo e atualizar a lista de ids.
-- Numa transação só (o apply_migration do conector e o psql -1 já fazem assim). Idempotente: a parte já feita não se
-- repete. Num banco sem nenhuma resposta (o ensaio da cadeia), só a função muda.
-- Ensaio: banco_central/testes/copia_diaria/3_sem_conexao.sql e mutantes_3.py.

set local lock_timeout = '15s';
-- Nenhuma cópia grava resposta entre a contagem e a correção. A cópia insere em cargas logo no começo: com cargas na
-- trava, a migração espera (e desiste no prazo) também a que ainda não chegou às respostas.
lock table banco_central.cargas, banco_central.respostas in share row exclusive mode;

-- 1. O texto -------------------------------------------------------------------------------------------------------

create or replace function banco_central.texto_sem_conexao(p_texto text)
returns boolean language sql immutable set search_path = '' as $$
  -- NFD separa o acento da letra; o que não é letra nem algarismo sai (acento, espaço, inclusive o que não quebra, e pontuação)
  select coalesce(regexp_replace(lower(normalize(p_texto, NFD)), '[^a-z0-9]+', '', 'g') = 'semconexao', false);
$$;
comment on function banco_central.texto_sem_conexao(text) is
  'Verdadeiro quando o texto inteiro é "sem conexão" (ligação que não completou), sem olhar caixa, acento, espaço nem pontuação. Texto que só contém essas palavras é resposta (MOT-540).';
revoke all on function banco_central.texto_sem_conexao(text) from public, anon, authenticated, service_role;

comment on column banco_central.respostas.tipo is
  'humana: a pessoa respondeu (só ela conta como resposta). automatica: resposta automática. falha_entrega: a mensagem não chegou. registro_time: anotação do time que não é resposta da pessoa, como "sem conexão" (ligação que não completou, MOT-540).';

-- 2. A cópia diária ------------------------------------------------------------------------------------------------

create or replace function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_19: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

do $$
begin
  if to_regprocedure('banco_central.carga_central_diaria(jsonb,text,integer)') is null then
    raise exception 'repositorio_19: falta a cópia diária da Central (repositorio_6)';
  end if;
  if position('MOT-540' in pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure)) > 0 then
    raise notice 'repositorio_19: a carga_central_diaria já tem o trecho do MOT-540; a função não muda';
    return;
  end if;
  if position('MOT-471' in pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure)) = 0 then
    raise exception 'repositorio_19: falta o trecho do MOT-471 na carga_central_diaria (aplique a repositorio_18 antes)';
  end if;
  perform pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure, array[
  -- o tipo da anotação, depois do interesse calculado
  [$v$                        else t#>>'{resposta,interesse}' end;
$v$,
   $n$                        else t#>>'{resposta,interesse}' end;
          -- MOT-540: "sem conexão" é a ligação que não completou, anotada pelo time; com qualquer análise escrita, conta
          -- como resposta (o v_int só reconhece alguns começos de frase)
          if v_tipo = 'humana' and v_int is null and nullif(btrim(t#>>'{resposta,analise}'), '') is null
             and texto_sem_conexao(t#>>'{resposta,texto}') then
            v_tipo := 'registro_time';
          end if;
$n$],
  -- a célula que muda de "sem conexão" para resposta reclassifica; a resposta que existe não vira anotação
  [$v$              tipo = case when vr.analise is distinct from t#>>'{resposta,analise}' then v_tipo else vr.tipo end,
$v$,
   $n$              -- MOT-540: quem já respondeu não vira anotação porque a ligação seguinte não completou
              tipo = case when v_tipo = 'registro_time' and vr.tipo = 'humana' then vr.tipo
                          when vr.analise is distinct from t#>>'{resposta,analise}' then v_tipo
                          -- MOT-540: o texto deixou de ser "sem conexão": a pessoa respondeu
                          when texto_sem_conexao(vr.resumo) and not texto_sem_conexao(t#>>'{resposta,texto}') then v_tipo
                          else vr.tipo end,
$n$],
  -- o "não quero" não se perde quando a análise é apagada ou trocada por um texto sem interesse reconhecido
  [$v$              interesse = case when vr.analise is distinct from t#>>'{resposta,analise}' then v_int else vr.interesse end,
$v$,
   $n$              -- MOT-540: o "não quero" só sai com uma análise que diga outro interesse
              interesse = case when vr.interesse = 'nao' and v_int is null then vr.interesse
                               when vr.analise is distinct from t#>>'{resposta,analise}' then v_int else vr.interesse end,
$n$]]);
end $$;

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;

-- 3. As linhas existentes ------------------------------------------------------------------------------------------

do $$
declare
  -- os ids medidos em 23/12/2026 (só leitura)
  c_ids constant bigint[] := array[97, 98, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117,
                                   118, 119, 120, 121, 122, 123, 124, 125, 126, 127];
  v_ids bigint[]; v_formato int; v_telefone int; v_sem_canal int; v_aud bigint; n int;
begin
  if not exists (select 1 from banco_central.respostas) then
    raise notice 'repositorio_19: banco sem nenhuma resposta (banco de ensaio); nada a corrigir';
    return;
  end if;
  select coalesce(array_agg(r.id order by r.id), '{}') into v_ids
    from banco_central.respostas r
   where r.tipo = 'humana' and r.interesse is null and nullif(btrim(r.analise), '') is null
     and banco_central.texto_sem_conexao(r.resumo);
  -- outra linha 'humana' com esse texto pode existir depois: é a de quem respondeu antes da ligação que não completou
  if (select count(*) from banco_central.respostas r where r.id = any (c_ids) and r.tipo = 'registro_time') = cardinality(c_ids) then
    raise notice 'repositorio_19: as % linhas já estão corrigidas; nada a fazer', cardinality(c_ids);
    return;
  end if;
  if v_ids <> c_ids then
    raise exception 'repositorio_19: % linha(s) "sem conexão" como humana, % fora da lista medida e % da lista ausente(s); nada mudou',
      cardinality(v_ids), (select count(*) from unnest(v_ids) x where x <> all (c_ids)),
      (select count(*) from unnest(c_ids) x where x <> all (v_ids));
  end if;

  select count(*), count(*) filter (where r.canal = 'Telefone'), count(*) filter (where r.canal is null)
    into v_formato, v_telefone, v_sem_canal
    from banco_central.respostas r
    join banco_central.toques t on t.id = r.toque_id and t.inscricao_id = r.inscricao_id
    join banco_central.inscricoes i on i.id = r.inscricao_id
    join banco_central.cadencias c on c.id = i.cadencia_id
    join banco_central.estrategias e on e.id = c.estrategia_id
   where r.id = any (c_ids) and r.fonte = 'central' and r.excluido_em is null
     and r.recebida_em is null  -- sem interesse e sem análise já são condição da contagem acima
     and t.envio = 'planejado' and t.excluido_em is null and i.excluido_em is null and e.codigo = 'superminas';
  if v_formato <> 28 or v_telefone <> 26 or v_sem_canal <> 2 then
    raise exception 'repositorio_19: das 28 linhas, % no formato medido (% no Telefone, % sem canal; esperado 28, 26 e 2); nada mudou',
      v_formato, v_telefone, v_sem_canal;
  end if;

  select coalesce(max(id), 0) into v_aud from banco_central.auditoria;
  perform set_config('app.usuario', 'migração repositorio_19 (MOT-540)', true);
  perform set_config('app.origem', 'repositorio_19: sem conexão não é resposta', true);
  update banco_central.respostas set tipo = 'registro_time' where id = any (c_ids);
  get diagnostics n = row_count;
  perform set_config('app.usuario', '', true);
  perform set_config('app.origem', '', true);

  if n <> 28
     or exists (select 1 from banco_central.respostas r
                 where r.tipo = 'humana' and r.interesse is null and nullif(btrim(r.analise), '') is null
                   and banco_central.texto_sem_conexao(r.resumo))
     or (select count(*) from banco_central.auditoria a
          where a.id > v_aud and a.tabela = 'respostas' and a.operacao = 'UPDATE' and (a.chave ->> 'id')::bigint = any (c_ids)
            and a.antes ->> 'tipo' = 'humana' and a.depois ->> 'tipo' = 'registro_time'
            and a.antes - array['tipo', 'atualizado_em', 'atualizado_por'] = a.depois - array['tipo', 'atualizado_em', 'atualizado_por']) <> 28 then
    raise exception 'repositorio_19: a correção não ficou como esperado (% linha(s)); nada mudou', n;
  end if;
  raise notice 'repositorio_19: % linhas corrigidas, com o antes e o depois na auditoria', n;
end $$;
