-- Repositório do outbound, parte 14: elegíveis da CVM sem perfil achado com certeza (proposta da frente Direito USP,
-- a aprovar pelo growth).
-- Nome no Supabase: repositorio_14_perfil_nao_achado
--
-- Por quê: as checagens do Cowork de 05 e 06/12/2026 nos candidatos que vieram da CVM (formulário de referência,
-- fonte cvm_fre) não acharam com certeza o perfil de 26 pessoas da lista Direito USP. Sem o perfil não dá para
-- confirmar a graduação nem abordar pelo LinkedIn, mas também não dá para dizer que a pessoa não é da Direito USP.
-- Hoje as 26 aparecem na aba "Fila | Direito USP" como elegíveis e com a graduação "a confirmar (lista do Apollo)",
-- o que está errado duas vezes: estão elegíveis sem perfil e não vieram do Apollo.
--
-- O que muda:
--   1. pessoa_lista.motivo_saida aceita "perfil_nao_achado" (status fora_da_fila), e pessoa_lista.motivo_detalhe
--      aceita "cvm_perfil_nao_achado" (elegível da checagem da CVM sem perfil achado com certeza, checagens de 05 e
--      06/12/2026);
--   2. as 26 pessoas (IDs abaixo) passam de candidato para fora_da_fila com esse motivo e esse detalhe; a v_fila_direito_usp
--      já lê o motivo marcado, então deixam de ser elegíveis sem mudar essa visão;
--   3. a v_fila_direito_usp_aba deixa de devolver quem está como perfil_nao_achado (o mesmo filtro que a repositorio_13
--      pôs para nao_e_direito_usp), com as mesmas 3 colunas e a linha com os mesmos 79 elementos, na mesma ordem
--      (a aba e abas_fila.cabecalhos dependem disso);
--   4. na v_aba_usp_novembro, a coluna "Graduação em Direito USP (confirmada / a confirmar / fora) (rotina)" (elemento
--      22 da linha, contando do zero) deixa de dizer "a confirmar (lista do Apollo)" para todo mundo que não está
--      confirmado: passa a dizer a origem real, lida de pessoas.fontes: "lista do Apollo" (fonte apollo), "CVM"
--      (fontes cvm_fre_AAAA) e "Sales Navigator" (fonte cowork_sales_navigator), juntas com " + " quando há mais de
--      uma, e "origem não registrada" quando não há nenhuma das três;
--   5. as duas visões voltam a ter security_invoker = true. A repositorio_13 recriou as duas com create or replace sem a
--      opção, e o Postgres troca as opções da visão pelas que vêm no comando: em 10/12/2026 as duas estavam sem
--      reloptions. Esta migração recria as duas já com a opção.
--
-- Medido em 10/12/2026 (só leitura, com a expressão nova aplicada às linhas da aba, sem mudar nada): das 58 linhas
-- "a confirmar (lista do Apollo)", 22 continuam iguais, 32 passam a "a confirmar (CVM)" (as 26 desta migração e
-- mais 6, que ficam na aba), 3 passam a "a confirmar (Sales Navigator)" e 1 a "a confirmar (lista do Apollo +
-- Sales Navigator)". As 381 "confirmada (LinkedIn, Cowork)" não mudam.
--
-- O que não muda: a v_fila_direito_usp, a função de carga carga_cowork_1o_grau, abas_fila.cabecalhos, os cabeçalhos da
-- aba e pessoas.direito_usp_graduacao_confirmada (fica nula nas 26: não houve checagem que dissesse sim ou não).
--
-- Como reverter uma pessoa (outra fonte achou o perfil com certeza): ela volta a candidata e volta para a aba na
-- cópia seguinte. A função de carga do 1º grau não desfaz o motivo sozinha (ela só sobrescreve quando a pessoa sai
-- por turma ou curso), então a volta é este update, uma pessoa por vez, com o OK do growth:
--   update banco_central.pessoa_lista
--      set status = 'candidato', motivo_saida = null, motivo_detalhe = null
--    where pessoa_id = <id> and lista_id = 1 and motivo_saida = 'perfil_nao_achado';
-- Se a checagem nova mostrar que a pessoa não fez a graduação em Direito na USP, em vez disso troca o motivo para
-- nao_e_direito_usp com o motivo_detalhe da graduação (outra_universidade, outro_curso_usp etc.).
--
-- Riscos conhecidos (revisão independente de 10/12/2026), sem mudar a função de carga nesta migração:
--   - se uma das 26 voltar pelo Cowork 1º grau como "fora", a carga_cowork_1o_grau troca o motivo para
--     nao_e_direito_usp e não toca no detalhe: fica o par nao_e_direito_usp / cvm_perfil_nao_achado;
--   - se uma das 26 voltar pelo Cowork 1º grau com o perfil achado, a carga grava a formação mas mantém o motivo
--     perfil_nao_achado: a pessoa fica fora da aba até a reversão manual acima.
--   Conferência para rodar depois de cada carga do 1º grau (só contagem):
--     select count(*) filter (where pl.motivo_saida = 'perfil_nao_achado' and p.direito_usp_graduacao_confirmada) as achadas,
--            count(*) filter (where pl.motivo_saida <> 'perfil_nao_achado' and pl.motivo_detalhe = 'cvm_perfil_nao_achado') as par_incoerente
--       from banco_central.pessoa_lista pl join banco_central.pessoas p on p.id = pl.pessoa_id where pl.lista_id = 1;
--
-- Aplicar numa transação só (apply_migration ou uma chamada só): sem isso, uma trava que pare depois dos ALTER deixaria
-- o banco pela metade.
--
-- Travas (cada uma para sem mudar nada):
--   ordem: a repositorio_13 tem de estar aplicada (motivo nao_e_direito_usp na regra, coluna motivo_detalhe e o filtro
--          na visão da aba); e esta não pode estar aplicada (perfil_nao_achado já na regra);
--   trecho: a v_fila_direito_usp_aba tem de ter o filtro de nao_e_direito_usp uma vez, e a v_aba_usp_novembro tem de ter
--           o rótulo "a confirmar (lista do Apollo)" uma vez, antes da troca;
--   contagem: as 26 existem, estão na lista 1 como candidato, sem motivo nem detalhe, e estão hoje na visão da aba;
--             o update muda exatamente 26 linhas; depois, nenhuma das 26 está na visão da aba, toda linha da visão tem
--             79 elementos (o mesmo número de abas_fila.cabecalhos), nenhuma linha diz "lista do Apollo" para quem não
--             tem a fonte apollo, e as duas visões estão com security_invoker = true.
-- A trava não usa o número total de linhas da visão, que muda a cada carga.

-- 1. Trava de ordem -------------------------------------------------------------------------------

do $ordem$
declare v_regra text;
begin
  select pg_get_constraintdef(oid) into v_regra from pg_constraint
   where conrelid = 'banco_central.pessoa_lista'::regclass and conname = 'pessoa_lista_motivo_saida_check';
  if v_regra is null or position('''nao_e_direito_usp''' in v_regra) = 0
     or not exists (select 1 from information_schema.columns
                     where table_schema = 'banco_central' and table_name = 'pessoa_lista' and column_name = 'motivo_detalhe')
     or position('''nao_e_direito_usp''' in pg_get_viewdef('banco_central.v_fila_direito_usp_aba'::regclass)) = 0 then
    raise exception 'repositorio_14: aplique antes a repositorio_13_nao_e_direito_usp; nada foi mudado';
  end if;
  if position('''perfil_nao_achado''' in v_regra) > 0 then
    raise exception 'repositorio_14: já aplicada (perfil_nao_achado já está na regra de motivo_saida); nada foi mudado';
  end if;
end $ordem$;

-- 2. Trava de contagem antes: as 26 pessoas --------------------------------------------------------

do $antes$
declare
  v_ids bigint[] := array[7293,7296,7297,7299,7305,7307,7310,7313,7316,7322,7323,7335,7337,7340,7342,7344,7346,7347,
                          7349,7350,7354,7448,7452,7453,7467,7470];
  v_n int;
begin
  if cardinality(v_ids) <> 26 or (select count(distinct x) from unnest(v_ids) x) <> 26 then
    raise exception 'repositorio_14: a lista de IDs não tem 26 IDs distintos; nada foi mudado';
  end if;
  select count(*) into v_n from banco_central.pessoas where id = any (v_ids);
  if v_n <> 26 then
    raise exception 'repositorio_14: das 26 pessoas, só % existem em pessoas; nada foi mudado', v_n;
  end if;
  select count(*) into v_n from banco_central.pessoa_lista
   where pessoa_id = any (v_ids) and lista_id = 1 and status = 'candidato' and motivo_saida is null and motivo_detalhe is null;
  if v_n <> 26 then
    raise exception 'repositorio_14: esperava as 26 na lista 1 como candidato, sem motivo nem detalhe, e achou %; nada foi mudado', v_n;
  end if;
  select count(distinct pessoa_id) into v_n from banco_central.v_fila_direito_usp_aba where pessoa_id = any (v_ids);
  if v_n <> 26 then
    raise exception 'repositorio_14: esperava as 26 na visão da aba e achou %; nada foi mudado', v_n;
  end if;
end $antes$;

-- 3. Regras de motivo e de detalhe ------------------------------------------------------------------

alter table banco_central.pessoa_lista drop constraint pessoa_lista_motivo_saida_check;
alter table banco_central.pessoa_lista add constraint pessoa_lista_motivo_saida_check
  check (motivo_saida is null or motivo_saida = any (array['cliente','ex_cliente','negociacao_aberta','contato_hubspot','piloto','escritorio','academia','setor_publico','fora_do_brasil','proximo_demais','opt_out','outra_pessoa_da_empresa','nao_e_direito_usp','perfil_nao_achado','outro']));
comment on column banco_central.pessoa_lista.motivo_saida is 'Por que a pessoa saiu da lista. nao_e_direito_usp: checada e sem a graduação (bacharelado) em Direito na USP, Largo São Francisco; até 04/12/2026 se chamava sem_graduacao. perfil_nao_achado: o perfil da pessoa não foi achado com certeza, então não dá para checar a graduação nem abordar pelo LinkedIn; é reversível (se outra fonte achar o perfil, volta a candidato, com motivo e detalhe nulos), desde a repositorio_14.';

alter table banco_central.pessoa_lista drop constraint pessoa_lista_motivo_detalhe_check;
alter table banco_central.pessoa_lista add constraint pessoa_lista_motivo_detalhe_check
  check (motivo_detalhe is null or motivo_detalhe = any (array['outra_universidade','outro_curso_usp','so_pos_usp','direito_ribeirao_preto','nao_concluiu','nao_informado','cvm_perfil_nao_achado']));
comment on column banco_central.pessoa_lista.motivo_detalhe is 'Detalhe do motivo de saída. Para nao_e_direito_usp: outra_universidade, outro_curso_usp, so_pos_usp (pós, especialização, mestrado, doutorado ou MBA na USP, sem a graduação em Direito), direito_ribeirao_preto, nao_concluiu ou nao_informado. Para perfil_nao_achado: cvm_perfil_nao_achado (elegível da checagem da CVM sem perfil achado com certeza, checagens do Cowork de 05 e 06/12/2026).';

-- 4. As 26 pessoas saem da fila -----------------------------------------------------------------------

do $dados$
declare
  v_ids bigint[] := array[7293,7296,7297,7299,7305,7307,7310,7313,7316,7322,7323,7335,7337,7340,7342,7344,7346,7347,
                          7349,7350,7354,7448,7452,7453,7467,7470];
  v_n int;
begin
  update banco_central.pessoa_lista
     set status = 'fora_da_fila', motivo_saida = 'perfil_nao_achado', motivo_detalhe = 'cvm_perfil_nao_achado'
   where pessoa_id = any (v_ids) and lista_id = 1 and status = 'candidato' and motivo_saida is null and motivo_detalhe is null;
  get diagnostics v_n = row_count;
  if v_n <> 26 then
    raise exception 'repositorio_14: esperava atualizar 26 linhas e atualizou %; nada foi mudado', v_n;
  end if;
end $dados$;

-- 5. Visões: rótulo de origem, filtro novo e security_invoker, a partir do texto que está no banco ----

do $codigo$
declare
  v_def text; v_n int;
  v_rotulo_antigo constant text := $a$ELSE 'a confirmar (lista do Apollo)'::text$a$;
  v_rotulo_novo constant text := $b$ELSE ('a confirmar ('::text || COALESCE(( SELECT NULLIF(concat_ws(' + '::text,
                CASE WHEN ('apollo'::text = ANY (p_or.fontes)) THEN 'lista do Apollo'::text ELSE NULL::text END,
                CASE WHEN (array_to_string(p_or.fontes, ','::text) ~~ '%cvm_fre%'::text) THEN 'CVM'::text ELSE NULL::text END,
                CASE WHEN ('cowork_sales_navigator'::text = ANY (p_or.fontes)) THEN 'Sales Navigator'::text ELSE NULL::text END), ''::text)
           FROM banco_central.pessoas p_or
          WHERE (p_or.id = v.id)), 'origem não registrada'::text) || ')'::text)$b$;
  v_filtro_antigo constant text := $c$(pl.motivo_saida = 'nao_e_direito_usp'::text)$c$;
begin
  -- 5a. v_aba_usp_novembro: troca só o ELSE do rótulo de graduação.
  v_def := pg_get_viewdef('banco_central.v_aba_usp_novembro'::regclass);
  v_n := (length(v_def) - length(replace(v_def, v_rotulo_antigo, ''))) / length(v_rotulo_antigo);
  if v_n <> 1 then
    raise exception 'repositorio_14: a visão v_aba_usp_novembro tem % trechos "a confirmar (lista do Apollo)" (esperava 1); nada foi mudado', v_n;
  end if;
  execute 'create or replace view banco_central.v_aba_usp_novembro with (security_invoker = true) as '
          || replace(v_def, v_rotulo_antigo, v_rotulo_novo);

  -- 5b. v_fila_direito_usp_aba: confere o filtro da repositorio_13 e recria com os dois motivos.
  v_def := pg_get_viewdef('banco_central.v_fila_direito_usp_aba'::regclass);
  v_n := (length(v_def) - length(replace(v_def, v_filtro_antigo, ''))) / length(v_filtro_antigo);
  if v_n <> 1 then
    raise exception 'repositorio_14: a visão v_fila_direito_usp_aba tem % filtros de nao_e_direito_usp (esperava 1); nada foi mudado', v_n;
  end if;
  -- A visão é recriada abaixo com texto fixo: a definição inteira de produção tem de ser a que a repositorio_13
  -- deixou (md5 medido em 10/12/2026, 582 caracteres). Se alguém mudou a visão depois, a migração para em vez de
  -- apagar a mudança sem aviso (achado da revisão independente de 10/12/2026).
  if md5(v_def) <> '30f5718b0ebeb84843e693449a8087b7' then
    raise exception 'repositorio_14: a definição da v_fila_direito_usp_aba mudou desde 10/12/2026 (md5 %); refaça o texto da visão a partir do banco; nada foi mudado', md5(v_def);
  end if;
end $codigo$;

create or replace view banco_central.v_fila_direito_usp_aba with (security_invoker = true) as
 select v.ordem,
    (nullif(v.linha ->> 77, ''::text))::bigint as pessoa_id,
    v.linha || jsonb_build_array(coalesce(sc.observacao_time, ''::text)) as linha
   from banco_central.v_aba_usp_novembro v
     left join banco_central.selecao_campanha sc
       on sc.pessoa_id = (nullif(v.linha ->> 77, ''::text))::bigint and sc.lista_id = 9
  where not exists (
    select 1 from banco_central.pessoa_lista pl
     where pl.pessoa_id = (nullif(v.linha ->> 77, ''::text))::bigint
       and pl.lista_id = 1 and pl.motivo_saida = any (array['nao_e_direito_usp'::text, 'perfil_nao_achado'::text]));
comment on view banco_central.v_fila_direito_usp_aba is 'Linhas da aba "Fila | Direito USP": a v_aba_usp_novembro com a observação do time no fim, sem quem foi checado e não fez a graduação em Direito na USP (motivo nao_e_direito_usp, desde 04/12/2026) e sem quem não teve o perfil achado com certeza (motivo perfil_nao_achado, desde a repositorio_14).';

-- 6. Trava de contagem depois ---------------------------------------------------------------------------

do $depois$
declare
  v_ids bigint[] := array[7293,7296,7297,7299,7305,7307,7310,7313,7316,7322,7323,7335,7337,7340,7342,7344,7346,7347,
                          7349,7350,7354,7448,7452,7453,7467,7470];
  v_cab int; v_n int; v_min int; v_max int;
begin
  select count(*) into v_n from banco_central.v_fila_direito_usp_aba where pessoa_id = any (v_ids);
  if v_n <> 0 then
    raise exception 'repositorio_14: % das 26 ainda estão na visão da aba; nada foi mudado', v_n;
  end if;

  select array_length(cabecalhos, 1) into v_cab from banco_central.abas_fila where visao = 'v_fila_direito_usp_aba';
  select min(jsonb_array_length(linha)), max(jsonb_array_length(linha)) into v_min, v_max from banco_central.v_fila_direito_usp_aba;
  if v_cab is distinct from 79 or v_min is distinct from 79 or v_max is distinct from 79 then
    raise exception 'repositorio_14: a visão da aba ficou com linhas de % a % elementos e % cabeçalhos (esperava 79); nada foi mudado',
      v_min, v_max, v_cab;
  end if;

  select count(*) into v_n from banco_central.v_fila_direito_usp_aba a join banco_central.pessoas p on p.id = a.pessoa_id
   where a.linha ->> 22 like 'a confirmar (%lista do Apollo%' and not ('apollo' = any (coalesce(p.fontes, '{}'::text[])));
  if v_n <> 0 then
    raise exception 'repositorio_14: % linhas da aba dizem "lista do Apollo" sem a fonte apollo; nada foi mudado', v_n;
  end if;

  select count(*) into v_n from pg_class
   where oid in ('banco_central.v_aba_usp_novembro'::regclass, 'banco_central.v_fila_direito_usp_aba'::regclass)
     and 'security_invoker=true' = any (coalesce(reloptions, '{}'::text[]));
  if v_n <> 2 then
    raise exception 'repositorio_14: só % das 2 visões ficaram com security_invoker = true; nada foi mudado', v_n;
  end if;
end $depois$;
