-- Migração banco_central_nota_v2_estudo_revenue (versão 20261118162304).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (anos da janela de época); a versão aplicada no banco tem o literal.

create or replace view banco_central.v_fila_direito_usp with (security_invoker = true) as
with base as (
 select p.id, p.nome, p.cargo, p.papel, p.area, p.contexto, p.pais, p.linkedin_url, p.listas_apollo, p.opt_out, p.piloto_usp, p.hubspot_id as pessoa_hubspot_id,
   e.id as empresa_id, e.nome as empresa, e.porte_faixa, e.icp, e.crescimento_12m, e.setor, e.situacao_hubspot,
   f.ano_inicio, f.ano_conclusao, f.turma, f.confirmada as graduacao_confirmada,
   case when f.ano_inicio is null then 'sem_ano' when f.ano_inicio <= <corte de antes pela entrada, janela antiga> then 'antes' when f.ano_inicio <= <corte de contemporâneo pela entrada, janela antiga> then 'contemporaneo' else 'depois' end as epoca,
   r.grau as grau_ceo, coalesce(r.relacao, case when r.grau = 1 then 'conexao_fria' else 'frio' end) as relacao, r.conversou as conversou_com_ceo, r.conexoes_em_comum, r.conectados_desde,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='viu_perfil_ceo') as viu_perfil_ceo,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='interagiu_ceo_motim') as interagiu_ceo_motim,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='segue_motim') as segue_motim,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='troca_cargo' and (s.data is null or s.data >= current_date - 365)) as troca_cargo_recente,
   pl.status as status_lista, pl.motivo_saida as motivo_saida_marcado,
   exists (select 1 from banco_central.abordagens a where a.pessoa_id=p.id) as ja_abordado,
   (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='email') as emails,
   pp.ganchos
 from banco_central.pessoas p
 join banco_central.pessoa_lista pl on pl.pessoa_id=p.id and pl.lista_id=(select id from banco_central.listas where codigo='direito_usp')
 left join banco_central.empresas e on e.id=p.empresa_id
 left join banco_central.formacoes f on f.pessoa_id=p.id and f.instituicao='Universidade de São Paulo' and f.curso='Direito' and f.grau='graduacao'
 left join banco_central.relacao_ceo r on r.pessoa_id=p.id
 left join banco_central.perfil_profissional pp on pp.pessoa_id=p.id
), regras as (
 select b.*,
  coalesce(b.motivo_saida_marcado, case
   when b.opt_out then 'opt_out'
   when b.relacao='proximo_demais' then 'proximo_demais'
   when b.piloto_usp then 'piloto'
   when b.situacao_hubspot in ('cliente','ex_cliente','negociacao_aberta') then b.situacao_hubspot
   when b.pessoa_hubspot_id is not null then 'contato_hubspot'
   when b.contexto='escritorio_advocacia' then 'escritorio'
   when b.contexto='academia' then 'academia'
   when b.contexto='setor_publico' then 'setor_publico'
   when b.papel='fora' then 'outro' end) as motivo_saida,
  case
   when b.relacao='conhecido' and b.papel='decisor' then 1
   when b.relacao='conhecido' and b.papel='ponte' then 2
   when b.papel='decisor' and b.pais is not null and b.pais<>'Brazil' then 5
   when b.papel='decisor' then 3
   when b.papel='ponte' then 4 end as microcluster,
  -- Nota v2 (18/11/2026), pesos pelo Estudo Revenue. [M] medido, [H] hipótese.
  least(100, greatest(0,
    case when b.relacao='conhecido' then 28 when b.grau_ceo=1 then 10 else 0 end      -- [M] medido no Estudo Revenue; os números ficam no vault
  + case when b.icp='sim' then 22 else 0 end                                          -- [M] medido no Estudo Revenue; os números ficam no vault
  + case when b.setor ~* '(software|tecnolog|technology|saas|internet|marketing|comunica|publicidade|advertising|m[ií]dia|media|produtora|financ|banco|bank|fintech|seguro|insurance|educa|education)' then 10
         when b.setor ~* '(aliment|food|varejo|retail|bebida|beverage)' then -5 else 0 end -- [M] medido no Estudo Revenue; os números ficam no vault
  + case when b.papel='decisor' then 12 when b.papel='ponte' then 10 else 0 end        -- [M] medido no Estudo Revenue; os números ficam no vault
  + case when b.area='marketing_comunicacao' then 8 else 0 end                         -- [H] quem compra PR
  + case when b.viu_perfil_ceo then 6 else 0 end                                       -- [H]
  + case when b.interagiu_ceo_motim then 5 else 0 end                                  -- [H]
  + case when b.segue_motim then 3 else 0 end                                          -- [H]
  + case when b.troca_cargo_recente then 4 else 0 end                                  -- [H] gatilho de troca nunca testado em cadência
  + case when coalesce(b.crescimento_12m,0) >= 0.15 then 2 else 0 end                  -- [H]
  + case when b.epoca='contemporaneo' then 3 else 0 end                                -- [H] mesma época do CEO
  + case when b.emails is not null then 2 else 0 end                                   -- canal disponível
  - case when b.situacao_hubspot='negociacao_perdida' then 15 else 0 end               -- [M] medido no Estudo Revenue; os números ficam no vault
  )) as nota
 from base b
)
select r.*,
  row_number() over (partition by r.empresa_id order by (r.motivo_saida is null) desc, r.nota desc, r.id) as ordem_na_empresa,
  (r.motivo_saida is null and not r.ja_abordado) as elegivel
from regras r;
comment on view banco_central.v_fila_direito_usp is 'Fila da Direito USP com os filtros do teste, da empresa, de exclusão e de calor. Nota v2 (18/11/2026), de 0 a 100, com pesos pelo Estudo Revenue; os pesos marcados como hipótese no código são relidos depois do report de 07/12.';
revoke all on banco_central.v_fila_direito_usp from public, anon, authenticated, service_role;
