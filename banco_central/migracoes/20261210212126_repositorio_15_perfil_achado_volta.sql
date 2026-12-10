-- Repositório do outbound, parte 15: perfil_nao_achado se desfaz quando o perfil é achado (MOT-374).
-- Nome no Supabase: repositorio_15_perfil_achado_volta
--
-- Por quê: a repositorio_14 (10/12/2026) criou o motivo de saída perfil_nao_achado (detalhe cvm_perfil_nao_achado) para
-- 26 elegíveis da CVM sem perfil achado com certeza. O motivo é reversível: se outra fonte achar o perfil, a pessoa volta
-- a candidata. Mas as duas funções por onde o perfil chega não conheciam o motivo:
--   - as 26 têm chave cvm: e nenhum endereço do LinkedIn (medido em 10/12/2026). A carga do Cowork 1º grau casa a pessoa
--     pela chave linkedin:<slug>, então, quando o Cowork acha o perfil, ela cria um registro novo, e quem junta os dois
--     é a juntar_pessoas (à mão ou pela s01_carga_coleta). Na junção, a linha da lista que fica é a do registro que fica:
--     se ele for o da CVM, o perfil_nao_achado sobrevive mesmo com o perfil achado no outro registro;
--   - se a carga do Cowork 1º grau voltar a ler uma pessoa com perfil_nao_achado (depois de uma junção), ela mantinha o
--     motivo quando a graduação era confirmada, e, quando a pessoa saía por turma ou curso, trocava o motivo para
--     nao_e_direito_usp sem tocar no detalhe, deixando o par incoerente nao_e_direito_usp / cvm_perfil_nao_achado.
--
-- O que muda (só estes trechos; o resto das duas funções fica igual, porque o texto novo sai do texto do banco):
--   1. carga_cowork_1o_grau, no upsert da lista Direito USP:
--      - pessoa que o Cowork leu sem sinal de fora (not v_fora: a carga grava a graduação como confirmada) e que está
--        fora_da_fila com o motivo perfil_nao_achado volta a candidato, com motivo e detalhe nulos;
--      - pessoa que sai por turma ou curso e tinha o detalhe cvm_perfil_nao_achado ganha o detalhe da graduação
--        (so_pos_usp, direito_ribeirao_preto, outra_universidade, outro_curso_usp ou, se a turma não disser,
--        nao_informado); quem tinha outro detalhe fica como estava;
--   2. juntar_pessoas:
--      - antes de apagar a linha repetida da lista, se a linha que fica tem perfil_nao_achado e a que sai tem outro
--        estado, a que fica recebe o status, o motivo e o detalhe da que sai, e o abordado_em e o hubspot_id que faltarem
--        (perfil_nao_achado não vence a junção);
--      - no fim, se o registro que fica tem a chave do LinkedIn e ainda está fora_da_fila com perfil_nao_achado (a linha
--        da lista veio só do registro da CVM), ele volta a candidato, com motivo e detalhe nulos, e o retorno da função
--        conta isso em perfil_nao_achado_desfeito.
--   Linha com status abordado ou convertido nunca volta a candidato por esta regra: o histórico fica.
--
-- Critério de "perfil achado": a chave linkedin:<slug>. É mais frouxo que o "achado com certeza" da repositorio_14:
-- das chaves linkedin:, cerca de 530 vieram do Apollo, que pode trazer o perfil da pessoa errada (revisão independente
-- de 10/12/2026). O risco só aparece numa junção de um registro da CVM com um do Apollo, e junção é decisão de quem a
-- roda (à mão) ou da s01_carga_coleta, que junta pela mesma chave. Quem juntar à mão confere o perfil antes.
--
-- Efeito hoje: nenhum dado muda. Em 10/12/2026 havia 26 pessoas com perfil_nao_achado, todas com chave cvm:, nenhuma com
-- a chave do LinkedIn e nenhuma fora da lista 1.
--
-- O que não muda: as regras de motivo e de detalhe, as visões, as 26 pessoas, os grants e o SECURITY DEFINER da
-- juntar_pessoas (o create or replace parte da definição do banco, que já os traz).
--
-- Conferência depois de cada carga do 1º grau e de cada junção (só contagem). Depois desta migração as duas têm de dar 0:
--   select count(*) filter (where pl.motivo_saida = 'perfil_nao_achado' and pl.status = 'fora_da_fila' and p.chave like 'linkedin:%') as achadas_sem_voltar,
--          count(*) filter (where pl.motivo_saida <> 'perfil_nao_achado' and pl.motivo_detalhe = 'cvm_perfil_nao_achado') as par_incoerente
--     from banco_central.pessoa_lista pl join banco_central.pessoas p on p.id = pl.pessoa_id where pl.lista_id = 1;
-- (A conferência do card e da repositorio_14 usava pessoas.direito_usp_graduacao_confirmada, que a carga do Cowork não
-- grava: só a juntar_pessoas mexe nela. A chave do LinkedIn é o sinal certo de perfil achado.)
--
-- Aplicar numa transação só (apply_migration ou uma chamada só).
--
-- Travas (cada uma para sem mudar nada):
--   ordem: a repositorio_14 tem de estar aplicada (perfil_nao_achado na regra) e esta não pode estar (a marca
--          "repositorio_15" já no texto de uma das funções);
--   texto: a definição inteira de cada função tem de ser a medida em 10/12/2026 (md5), e cada trecho trocado aparece
--          uma vez;
--   depois: cada função tem o trecho novo uma vez, a juntar_pessoas continua SECURITY DEFINER e sem EXECUTE para anon e
--           authenticated, e a conferência acima dá 0 e 0.

-- 1. Trava de ordem -------------------------------------------------------------------------------

do $ordem$
begin
  if position('''perfil_nao_achado''' in (select pg_get_constraintdef(oid) from pg_constraint
       where conrelid = 'banco_central.pessoa_lista'::regclass and conname = 'pessoa_lista_motivo_saida_check')) = 0 then
    raise exception 'repositorio_15: aplique antes a repositorio_14_perfil_nao_achado; nada foi mudado';
  end if;
  if position('repositorio_15' in pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure)) > 0
     or position('repositorio_15' in pg_get_functiondef('banco_central.juntar_pessoas(bigint,bigint,text,text)'::regprocedure)) > 0 then
    raise exception 'repositorio_15: já aplicada (a marca repositorio_15 já está no texto das funções); nada foi mudado';
  end if;
end $ordem$;

-- 2. As duas funções, a partir do texto do banco ----------------------------------------------------

do $codigo$
declare
  v_def text; v_n int;
  -- os trechos com quebra de linha são montados com chr(10), para o arquivo valer com LF ou CRLF no disco
  v_carga_antigo constant text :=
       $a$on conflict (pessoa_id, lista_id) do update set status = case when v_fora then 'fora_da_fila' else pessoa_lista.status end,$a$
    || chr(10) || '        '
    || $a$motivo_saida = case when v_fora then 'nao_e_direito_usp' else pessoa_lista.motivo_saida end;$a$;
  v_carga_novo constant text := $b$on conflict (pessoa_id, lista_id) do update set
        -- repositorio_15: perfil_nao_achado se desfaz quando o Cowork confirma a graduação, e quem sai por turma ou
        -- curso com o detalhe cvm_perfil_nao_achado ganha o detalhe da graduação (só quem está fora_da_fila volta)
        status = case when v_fora then 'fora_da_fila'
                      when pessoa_lista.motivo_saida = 'perfil_nao_achado' and pessoa_lista.status = 'fora_da_fila' then 'candidato'
                      else pessoa_lista.status end,
        motivo_saida = case when v_fora then 'nao_e_direito_usp'
                            when pessoa_lista.motivo_saida = 'perfil_nao_achado' and pessoa_lista.status = 'fora_da_fila' then null
                            else pessoa_lista.motivo_saida end,
        motivo_detalhe = case
          when v_fora and pessoa_lista.motivo_detalhe = 'cvm_perfil_nao_achado' then
            case when lower(v_motivo_turma) in ('só pós','so pos') then 'so_pos_usp'
                 when lower(v_motivo_turma) in ('ribeirão preto','ribeirao preto') then 'direito_ribeirao_preto'
                 when lower(v_motivo_turma) = 'outra universidade' then 'outra_universidade'
                 when lower(v_motivo_turma) like 'outro curso%' then 'outro_curso_usp'
                 else 'nao_informado' end
          when not v_fora and pessoa_lista.motivo_saida = 'perfil_nao_achado' and pessoa_lista.status = 'fora_da_fila' then null
          else pessoa_lista.motivo_detalhe end;$b$;

  v_junta_antigo1 constant text :=
       '  delete from banco_central.pessoa_lista t' || chr(10)
    || '   where t.pessoa_id = p_sai' || chr(10)
    || '     and exists (select 1 from banco_central.pessoa_lista u where u.pessoa_id = p_fica and u.lista_id = t.lista_id);';
  v_junta_novo1 constant text := $c$  -- repositorio_15: perfil_nao_achado não vence a junção. Se a linha que fica tem esse motivo e a que sai tem outro
  -- estado, a que fica recebe o status, o motivo e o detalhe da que sai, e o abordado_em e o hubspot_id que faltarem.
  update banco_central.pessoa_lista u set status = t.status, motivo_saida = t.motivo_saida, motivo_detalhe = t.motivo_detalhe,
         abordado_em = coalesce(u.abordado_em, t.abordado_em), hubspot_id = coalesce(u.hubspot_id, t.hubspot_id)
    from banco_central.pessoa_lista t
   where u.pessoa_id = p_fica and t.pessoa_id = p_sai and u.lista_id = t.lista_id
     and u.motivo_saida = 'perfil_nao_achado' and t.motivo_saida is distinct from 'perfil_nao_achado';
$c$ || v_junta_antigo1;

  v_junta_antigo2 constant text := $d$  return r || jsonb_build_object('fica', p_fica, 'saiu', p_sai);$d$;
  v_junta_novo2 constant text := $e$  -- repositorio_15: com a chave do LinkedIn, o perfil foi achado; perfil_nao_achado não vale mais
  update banco_central.pessoa_lista pl set status = 'candidato', motivo_saida = null, motivo_detalhe = null
   where pl.pessoa_id = p_fica and pl.motivo_saida = 'perfil_nao_achado' and pl.status = 'fora_da_fila'
     and exists (select 1 from banco_central.pessoas p where p.id = p_fica and p.chave like 'linkedin:%');
  get diagnostics c = row_count;
  if c > 0 then r := r || jsonb_build_object('perfil_nao_achado_desfeito', c); end if;
$e$ || v_junta_antigo2;
begin
  -- 2a. carga_cowork_1o_grau
  v_def := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  if md5(v_def) <> '5b383c9c1954bac5dfb7b85b7d6283ed' then
    raise exception 'repositorio_15: a definição da carga_cowork_1o_grau mudou desde 10/12/2026 (md5 %); refaça os trechos a partir do banco; nada foi mudado', md5(v_def);
  end if;
  v_n := (length(v_def) - length(replace(v_def, v_carga_antigo, ''))) / length(v_carga_antigo);
  if v_n <> 1 then
    raise exception 'repositorio_15: a carga_cowork_1o_grau tem % trechos do upsert da lista (esperava 1); nada foi mudado', v_n;
  end if;
  execute replace(v_def, v_carga_antigo, v_carga_novo);

  -- 2b. juntar_pessoas
  v_def := pg_get_functiondef('banco_central.juntar_pessoas(bigint,bigint,text,text)'::regprocedure);
  if md5(v_def) <> 'f90abb729269e650a7a2e4d85d3a45a8' then
    raise exception 'repositorio_15: a definição da juntar_pessoas mudou desde 10/12/2026 (md5 %); refaça os trechos a partir do banco; nada foi mudado', md5(v_def);
  end if;
  v_n := (length(v_def) - length(replace(v_def, v_junta_antigo1, ''))) / length(v_junta_antigo1);
  if v_n <> 1 then
    raise exception 'repositorio_15: a juntar_pessoas tem % trechos do delete da lista (esperava 1); nada foi mudado', v_n;
  end if;
  v_n := (length(v_def) - length(replace(v_def, v_junta_antigo2, ''))) / length(v_junta_antigo2);
  if v_n <> 1 then
    raise exception 'repositorio_15: a juntar_pessoas tem % trechos do return final (esperava 1); nada foi mudado', v_n;
  end if;
  execute replace(replace(v_def, v_junta_antigo1, v_junta_novo1), v_junta_antigo2, v_junta_novo2);
end $codigo$;

-- 3. Trava depois -----------------------------------------------------------------------------------

do $depois$
declare v_carga text; v_junta text; v_n int; v_m int;
begin
  v_carga := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  v_junta := pg_get_functiondef('banco_central.juntar_pessoas(bigint,bigint,text,text)'::regprocedure);
  v_n := (length(v_carga) - length(replace(v_carga, 'repositorio_15', ''))) / length('repositorio_15');
  v_m := (length(v_junta) - length(replace(v_junta, 'repositorio_15', ''))) / length('repositorio_15');
  if v_n <> 1 or v_m <> 2 then
    raise exception 'repositorio_15: as marcas ficaram % na carga (esperava 1) e % na junção (esperava 2); nada foi mudado', v_n, v_m;
  end if;
  if not (select prosecdef from pg_proc where oid = 'banco_central.juntar_pessoas(bigint,bigint,text,text)'::regprocedure)
     or has_function_privilege('anon', 'banco_central.juntar_pessoas(bigint,bigint,text,text)', 'execute')
     or has_function_privilege('authenticated', 'banco_central.juntar_pessoas(bigint,bigint,text,text)', 'execute') then
    raise exception 'repositorio_15: a juntar_pessoas perdeu o SECURITY DEFINER ou ganhou EXECUTE para anon ou authenticated; nada foi mudado';
  end if;
  select count(*) filter (where pl.motivo_saida = 'perfil_nao_achado' and pl.status = 'fora_da_fila' and p.chave like 'linkedin:%'),
         count(*) filter (where pl.motivo_saida <> 'perfil_nao_achado' and pl.motivo_detalhe = 'cvm_perfil_nao_achado')
    into v_n, v_m
    from banco_central.pessoa_lista pl join banco_central.pessoas p on p.id = pl.pessoa_id where pl.lista_id = 1;
  if v_n <> 0 or v_m <> 0 then
    raise exception 'repositorio_15: a conferência deu % achadas sem voltar e % pares incoerentes (esperava 0 e 0); nada foi mudado', v_n, v_m;
  end if;
end $depois$;
