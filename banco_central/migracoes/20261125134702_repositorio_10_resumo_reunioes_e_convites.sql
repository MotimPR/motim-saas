-- Repositório 10: o resumo por estratégia passa a contar reunião pela coluna "Gerou reunião?"
-- da Central e convite enviado como contato trabalhado.
-- Valor real omitido do repositório (o número da meta, num comentário); a versão aplicada no banco tem o literal (MOT-426).
-- Decisões do growth de 25/11/2026: convite enviado conta como contato trabalhado; a meta
-- mensal de reuniões conta reunião realizada, que virá da etapa do HubSpot.
--   reunioes_pedidas: "Sim", ou "Em agendamento" e "A confirmar" sem andamento "Finalizou",
--                     ou qualquer linha em reunioes.
--   reunioes_marcadas: "Sim", ou reunião marcada ou realizada em reunioes.
--   reunioes_realizadas: só reunioes (situação realizada), alimentada depois pelo HubSpot.
-- Todas contam contatos (inscrições distintas), não linhas.
create or replace view banco_central.v_resumo_estrategia
with (security_invoker = true) as
with t as (
  select c.estrategia_id, i.id as inscricao_id, i.empresa_id, tq.canal, tq.envio
  from banco_central.v_toques tq
  join banco_central.v_inscricoes i on i.id = tq.inscricao_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
), cv as (
  select c.estrategia_id, i.id as inscricao_id, i.empresa_id
  from banco_central.v_inscricoes i
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  where i.conexao_linkedin ilike 'convite enviado%'
), trab as (
  select estrategia_id, inscricao_id, empresa_id from t where envio = 'enviado'
  union
  select estrategia_id, inscricao_id, empresa_id from cv
), tr as (
  select estrategia_id, count(distinct inscricao_id) as contatos, count(distinct empresa_id) as empresas
  from trab group by estrategia_id
), tq as (
  select estrategia_id, count(*) as toques, count(*) filter (where canal ilike 'e-mail%') as emails
  from t where envio = 'enviado' group by estrategia_id
), r as (
  select c.estrategia_id, count(distinct rs.inscricao_id) as responderam
  from banco_central.v_respostas rs
  join banco_central.v_inscricoes i on i.id = rs.inscricao_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  where rs.tipo = 'humana'
  group by c.estrategia_id
), m as (
  select c.estrategia_id,
    count(distinct i.id) filter (where i.gerou_reuniao = 'Sim'
      or (i.gerou_reuniao in ('Em agendamento', 'A confirmar') and i.andamento is distinct from 'Finalizou')
      or exists (select 1 from banco_central.v_reunioes re where re.inscricao_id = i.id)) as pedidas,
    count(distinct i.id) filter (where i.gerou_reuniao = 'Sim'
      or exists (select 1 from banco_central.v_reunioes re where re.inscricao_id = i.id
                 and re.situacao in ('marcada', 'realizada'))) as marcadas,
    count(distinct i.id) filter (where exists (select 1 from banco_central.v_reunioes re
                 where re.inscricao_id = i.id and re.situacao = 'realizada')) as realizadas
  from banco_central.v_inscricoes i
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  group by c.estrategia_id
), cvc as (
  select estrategia_id, count(distinct inscricao_id) as convites from cv group by estrategia_id
)
select e.id as estrategia_id,
  e.codigo,
  e.nome,
  e.situacao,
  coalesce(tr.empresas, 0::bigint) as empresas_trabalhadas,
  coalesce(tr.contatos, 0::bigint) as contatos_trabalhados,
  coalesce(tq.toques, 0::bigint) as toques_realizados,
  coalesce(r.responderam, 0::bigint) as contatos_responderam,
  coalesce(tq.emails, 0::bigint) as emails_enviados,
  coalesce(m.marcadas, 0::bigint) as reunioes_marcadas,
  coalesce(m.realizadas, 0::bigint) as reunioes_realizadas,
  coalesce(m.pedidas, 0::bigint) as reunioes_pedidas,
  coalesce(cvc.convites, 0::bigint) as convites_enviados
from banco_central.v_estrategias e
left join tr on tr.estrategia_id = e.id
left join tq on tq.estrategia_id = e.id
left join r on r.estrategia_id = e.id
left join m on m.estrategia_id = e.id
left join cvc on cvc.estrategia_id = e.id;

comment on view banco_central.v_resumo_estrategia is
  'Resumo por estratégia. Contato trabalhado: toque enviado ou convite do LinkedIn enviado. Reunião pedida e marcada vêm da coluna "Gerou reunião?" da Central e da tabela reunioes; realizada só da tabela reunioes (etapa do HubSpot). Decisões de 25/11/2026.';
