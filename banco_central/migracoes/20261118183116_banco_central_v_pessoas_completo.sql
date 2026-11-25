-- Migração banco_central_v_pessoas_completo (versão 20261118183116).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (dado pessoal do CEO); a versão aplicada no banco tem o literal.

create or replace view banco_central.v_pessoas_completo with (security_invoker = true) as
with vin as (
  -- Cargo e empresa vencedores: Cowork conferido, depois export do LinkedIn do CEO, depois HubSpot, depois Apollo, depois o resto.
  select distinct on (v.pessoa_id) v.pessoa_id, v.cargo, v.empresa_id, v.empresa_texto, v.inicio, v.fonte
  from banco_central.vinculos v
  where v.atual
  order by v.pessoa_id,
    case v.fonte when 'cowork_sales_navigator' then 1 when 'export_linkedin_ceo' then 2 when 'hubspot' then 3 when 'apollo' then 4 else 5 end,
    v.visto_em desc
), ct as (
  select c.pessoa_id,
    (array_agg(c.valor order by
       case when c.origem = 'apollo' and c.status = 'verified' then 1 when c.origem like 'linkedin_contato%' then 2 when c.origem = 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) !~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_trabalho,
    (array_agg(c.origem order by
       case when c.origem = 'apollo' and c.status = 'verified' then 1 when c.origem like 'linkedin_contato%' then 2 when c.origem = 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) !~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_trabalho_origem,
    (array_agg(c.valor order by case c.origem when 'export_ceo_mensagens' then 1 when 'linkedin_contato_1o_grau' then 2 when 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) ~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_pessoal,
    (array_agg(c.valor order by case c.origem when 'export_ceo_mensagens' then 1 when 'linkedin_contato_1o_grau' then 2 else 3 end)
       filter (where c.tipo = 'telefone' and coalesce(c.status, '') <> 'work_hq'))[1] as telefone_direto,
    (array_agg(c.valor) filter (where c.tipo = 'telefone' and c.status = 'work_hq'))[1] as telefone_empresa,
    string_agg(distinct c.valor, ', ') filter (where c.tipo = 'email') as emails_todos,
    string_agg(distinct c.valor, ', ') filter (where c.tipo = 'telefone') as telefones_todos,
    bool_or(c.origem in ('export_ceo_conexoes', 'export_ceo_mensagens', 'linkedin_contato_1o_grau')) as contato_so_caixa_do_ceo
  from banco_central.contatos c group by c.pessoa_id
), ls as (
  select pl.pessoa_id,
    string_agg(l.codigo, ', ' order by l.codigo) as listas,
    bool_or(l.codigo = 'direito_usp' and pl.status <> 'fora_da_fila') as direito_usp,
    max(pl.motivo_saida) filter (where l.codigo = 'direito_usp') as direito_usp_motivo_saida,
    bool_or(l.codigo = 'usp_novembro_2026') as candidato_teste_novembro,
    bool_or(l.codigo = 'linkedin_conversas_ceo') as conversou_linkedin
  from banco_central.pessoa_lista pl join banco_central.listas l on l.id = pl.lista_id
  group by pl.pessoa_id
), sg as (
  select s.pessoa_id,
    bool_or(s.tipo = 'viu_perfil_ceo') as viu_perfil_ceo,
    bool_or(s.tipo = 'interagiu_ceo_motim') as interagiu_ceo_motim,
    bool_or(s.tipo = 'segue_motim') as segue_motim,
    bool_or(s.tipo = 'troca_cargo' and (s.data is null or s.data >= current_date - 365)) as troca_cargo_recente,
    max(s.data) filter (where s.tipo = 'troca_cargo') as troca_cargo_em
  from banco_central.sinais s where s.pessoa_id is not null group by s.pessoa_id
)
select
  p.id,
  p.nome,
  coalesce(vin.cargo, p.cargo) as cargo,
  coalesce(vin.fonte, case when p.cargo is not null then 'pessoas' end) as cargo_fonte,
  e.nome as empresa,
  vin.inicio as no_cargo_desde,
  p.papel, p.papel_fonte, p.area, p.contexto,
  p.cidade, p.pais,
  -- empresa
  e.setor, e.porte_faixa, e.icp, e.crescimento_12m, e.situacao_hubspot,
  e.warm_leads_prioridade, e.warm_leads_rotulo,
  exists (select 1 from banco_central.empresa_lista el join banco_central.listas l2 on l2.id = el.lista_id
          where el.empresa_id = e.id and l2.codigo = 'linkedin_empresas_seguidas_ceo') as empresa_seguida_pelo_ceo,
  -- Direito USP
  coalesce(ls.direito_usp, false) as direito_usp,
  ls.direito_usp_motivo_saida,
  f.ano_inicio, f.ano_conclusao, f.turma,
  case
    when f.ano_inicio is not null then case when f.ano_inicio <= <ano inicial da janela de época - 6> then 'antes' when f.ano_inicio <= <ano final da janela de época> then 'contemporaneo' else 'depois' end
    when f.ano_conclusao is not null then case when f.ano_conclusao <= <ano inicial da janela de época - 1> then 'antes' when f.ano_conclusao <= <ano final da janela de época + 5> then 'contemporaneo' else 'depois' end
  end as epoca,
  (f.turma = '<turma de referência>') as mesma_turma_ceo,
  fila.microcluster, fila.nota, fila.elegivel as elegivel_direito_usp,
  coalesce(ls.candidato_teste_novembro, false) as candidato_teste_novembro,
  -- relação com o CEO
  r.grau as grau_ceo, r.relacao as relacao_ceo, r.conectados_desde,
  coalesce(r.conversou, false) as conversou_com_ceo, r.conversas, r.mensagens_total, r.primeira_mensagem_em, r.ultima_mensagem_em, r.quem_iniciou,
  r.convite_direcao, r.convite_em, r.endossos_do_contato, r.endossos_do_ceo, r.ceo_recomendou, r.ceo_segue, r.conexoes_em_comum,
  -- sinais
  coalesce(sg.viu_perfil_ceo, false) as viu_perfil_ceo, coalesce(sg.interagiu_ceo_motim, false) as interagiu_ceo_motim,
  coalesce(sg.segue_motim, false) as segue_motim, coalesce(sg.troca_cargo_recente, false) as troca_cargo_recente, sg.troca_cargo_em,
  -- perfil para personalizar
  pp.resumo_sobre, pp.seguidores, array_to_string(pp.ganchos, '; ') as ganchos,
  -- contatos
  ct.email_trabalho, ct.email_trabalho_origem, ct.email_pessoal, ct.telefone_direto, ct.telefone_empresa, ct.emails_todos, ct.telefones_todos,
  coalesce(ct.contato_so_caixa_do_ceo, false) as contato_so_caixa_do_ceo,
  -- origem
  ls.listas, array_to_string(p.listas_apollo, ', ') as listas_apollo, array_to_string(p.fontes, ', ') as fontes,
  p.linkedin_url, p.hubspot_id, p.apollo_id, p.opt_out,
  p.criado_em, p.atualizado_em
from banco_central.pessoas p
left join vin on vin.pessoa_id = p.id
left join banco_central.empresas e on e.id = coalesce(vin.empresa_id, p.empresa_id)
left join banco_central.formacoes f on f.pessoa_id = p.id and f.instituicao = 'Universidade de São Paulo' and f.curso = 'Direito' and f.grau = 'graduacao'
left join banco_central.relacao_ceo r on r.pessoa_id = p.id
left join banco_central.perfil_profissional pp on pp.pessoa_id = p.id
left join ct on ct.pessoa_id = p.id
left join ls on ls.pessoa_id = p.id
left join sg on sg.pessoa_id = p.id
left join banco_central.v_fila_direito_usp fila on fila.id = p.id;
comment on view banco_central.v_pessoas_completo is 'Visão única: uma linha por pessoa com todas as fontes (Apollo, Cowork, export do LinkedIn do CEO, HubSpot, warm leads). Cargo e empresa pela ordem Cowork, export do LinkedIn, HubSpot, Apollo; cargo_fonte diz a origem. contato_so_caixa_do_ceo = verdadeiro quando há contato vindo da rede do CEO, que só pode ser usado pela caixa pessoal dele (decisão 34).';
revoke all on banco_central.v_pessoas_completo from public, anon, authenticated, service_role;
