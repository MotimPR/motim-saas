-- Motor de sinais, S01: o resumo do dia, só com contagens.
--
-- Nome no Supabase: s01_resumo_do_dia
-- Vem depois de s01_porte_canal_e_perfil_publico (20261125025512).
--
-- Cria uma visão, v_s01_resumo, e mais nada. Não altera tabela, função nem
-- visão que já existe.
--
-- Para que serve: a rotina diária das cadências posta, nos dias úteis, uma
-- mensagem no #revenue-qualificador. O bloco do S01 dessa mensagem sai desta
-- visão, com um select só, como a rotina já faz com a v_copia_diaria_ultima.
-- A visão devolve uma linha, com números e dois objetos de contagem (por nível
-- e por motivo de saída). Não tem nome de pessoa, de empresa, cargo nem link:
-- empresa mais cargo novo aponta para uma pessoa, e o canal é aberto ao time
-- (decisão do growth em 25/11/2026).
--
-- A regra não é refeita aqui: tudo sai da v_s01_avaliacao, que é a regra do
-- S01. O dia é o current_date do banco, o mesmo que a regra usa na janela de
-- 90 dias.

create view banco_central.v_s01_resumo with (security_invoker = true) as
with a as (
  select av.sinal_id, av.empresa_id, av.situacao, av.nivel, av.valido_ate, av.elegivel, av.motivo_fora, s.criado_em
  from banco_central.v_s01_avaliacao av
  join banco_central.sinais s on s.id = av.sinal_id
), r as (
  -- o rascunho que vale em cada canal é o da versão mais alta
  select distinct on (sr.sinal_id, sr.canal) sr.sinal_id, sr.status, sr.conferido_em, sr.enviado_em
  from banco_central.sinal_rascunhos sr
  where sr.excluido_em is null
  order by sr.sinal_id, sr.canal, sr.versao desc
), p as (
  select contatos_abordados, responderam, reunioes
  from banco_central.v_performance_sinal where codigo_sinal = 'S01'
)
select
  current_date as dia,
  (select count(*) from a) as sinais,
  (select count(*) from a where criado_em >= now() - interval '24 hours') as novos_24h,
  (select count(*) from a where criado_em >= now() - interval '24 hours' and elegivel) as novos_24h_elegiveis,
  (select count(*) from a where criado_em >= now() - interval '7 days') as novos_7d,
  (select count(*) from a where elegivel) as elegiveis,
  (select count(distinct empresa_id) from a where elegivel) as empresas_com_elegivel,
  coalesce((select jsonb_object_agg(nivel, n) from (
     select coalesce(nivel, 'sem_nivel') as nivel, count(*) as n from a where elegivel group by 1) x), '{}'::jsonb) as elegiveis_por_nivel,
  (select count(*) from a where elegivel and valido_ate <= current_date + 7) as vencem_em_7_dias,
  (select min(valido_ate) from a where elegivel) as proximo_vencimento,
  -- onde está cada elegível no caminho até o envio
  (select count(*) from a where elegivel and not exists (select 1 from r where r.sinal_id = a.sinal_id)) as sem_rascunho,
  (select count(distinct a.sinal_id) from a join r on r.sinal_id = a.sinal_id
    where a.elegivel and r.status = 'pendente') as na_revisao_do_ceo,
  (select count(distinct a.sinal_id) from a join r on r.sinal_id = a.sinal_id
    where a.elegivel and r.status = 'ajustar') as a_ajustar,
  (select count(distinct a.sinal_id) from a join r on r.sinal_id = a.sinal_id
    where a.elegivel and r.status = 'aprovado' and r.conferido_em is null and r.enviado_em is null) as aprovados_a_conferir,
  (select count(distinct a.sinal_id) from a join r on r.sinal_id = a.sinal_id
    where a.elegivel and r.status = 'aprovado' and r.conferido_em is not null and r.enviado_em is null) as prontos_para_envio,
  (select count(*) from a where situacao = 'enviado') as enviados,
  -- quem a regra tirou, e por quê
  (select count(*) from a where motivo_fora is not null) as fora_pela_regra,
  coalesce((select jsonb_object_agg(motivo_fora, n) from (
     select motivo_fora, count(*) as n from a where motivo_fora is not null group by 1) x), '{}'::jsonb) as fora_por_motivo,
  (select count(*) from banco_central.v_s01_classificacao_icp) as empresas_a_classificar,
  -- o teste do sinal: contatos com envio, com resposta humana e com reunião
  coalesce((select contatos_abordados from p), 0) as teste_abordados,
  coalesce((select responderam from p), 0) as teste_responderam,
  coalesce((select reunioes from p), 0) as teste_reunioes;

comment on view banco_central.v_s01_resumo is 'O resumo do dia do S01, numa linha, só com contagens: sinais, novos em 24 horas e em 7 dias, elegíveis (por nível e por empresa), os que vencem em 7 dias, onde cada elegível está até o envio (sem rascunho, na revisão do CEO, a ajustar, aprovado a conferir, pronto para envio), enviados, fora pela regra por motivo, empresas a classificar e o teste do sinal. Sem nome de pessoa nem de empresa. Alimenta o bloco do S01 na rotina diária das cadências.';
