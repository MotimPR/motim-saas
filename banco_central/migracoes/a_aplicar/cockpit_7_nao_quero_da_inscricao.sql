-- Cockpit de pré-vendas, parte 7: o "não quero" da inscrição do próprio relacionamento (MOT-523, épico MOT-212).
-- Nome no Supabase: cockpit_7_nao_quero_da_inscricao. Vem depois da cockpit_4, que tem de estar aplicada.
--
-- Por quê: a ler_relacionamentos tira das abas o relacionamento de pessoa bloqueada (cockpit.pessoas_bloqueadas(), da
-- cockpit_4). O filtro devolve pessoas, e por isso dois casos escapavam, quando o "não quero" está na inscrição do
-- próprio relacionamento:
--   - a inscrição está sem pessoa ligada e a chave de contato dela não casa com ninguém;
--   - a inscrição é de outra pessoa.
-- Em 24/12/2026, só com SELECT: 10 relacionamentos, 0 nesses casos. É prevenção, antes de a tela passar a escrever
-- (MOT-510) e de nascerem relacionamentos novos (MOT-561).
--
-- O que cria ou troca:
--   1. cockpit.relacionamentos_bloqueados(): os ids de relacionamento que o Cockpit não pode mostrar: o de pessoa de
--      cockpit.pessoas_bloqueadas(), e o que tem resposta "não quero" (interesse = 'nao', não excluída) na própria
--      inscrição, seja de quem for a inscrição, inclusive excluída. Security invoker, sem execute para papel de fora:
--      só as funções security definer do Cockpit (do mesmo dono) a chamam. A escrita do MOT-510 vai usar a mesma.
--   2. cockpit.ler_relacionamentos(dia): mesma assinatura e mesmo JSON (versao continua 'cockpit_3'). A única linha do
--      corpo que muda em relação à cockpit_4 é a do filtro, que passa a ser o do item 1.
--   A cockpit.pessoas_bloqueadas() não muda: a Fila e o chat ficam como estão. Nada muda no esquema banco_central.

do $$
begin
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null or to_regprocedure('cockpit.ler_relacionamentos(date)') is null then
    raise exception 'cockpit_7: aplique antes a cockpit_4_fila_ajustes';
  end if;
  -- as duas funções de filtro são security invoker e sem execute para papel de fora: a ler_relacionamentos só as chama
  -- se tiver o mesmo dono (criada por outro papel, a tela daria erro 42501)
  if exists (select 1 from pg_proc f
             where f.oid in ('cockpit.pessoas_bloqueadas()'::regprocedure, 'cockpit.ler_relacionamentos(date)'::regprocedure)
               and pg_get_userbyid(f.proowner) is distinct from current_user) then
    raise exception 'cockpit_7: aplique como o dono das funções do Cockpit, não como %', current_user;
  end if;
  if to_regprocedure('cockpit.relacionamentos_bloqueados()') is not null then
    raise exception 'cockpit_7: já aplicada';
  end if;
end;
$$;

-- 1. O filtro único do relacionamento -------------------------------------------------------------------------------

create function cockpit.relacionamentos_bloqueados()
returns table (relacionamento_id bigint)
language sql
stable
security invoker
set search_path = ''
as $f$
  -- a pessoa do relacionamento está bloqueada: opt-out, exclusão, bloqueio no histórico ou "não quero"
  select r.id from banco_central.v_relacionamentos r
  join cockpit.pessoas_bloqueadas() b on b.pessoa_id = r.pessoa_id
  union
  -- "não quero" na inscrição do próprio relacionamento, mesmo sem pessoa ligada ou ligada a outra pessoa
  select r.id from banco_central.v_relacionamentos r
  join banco_central.v_respostas x on x.inscricao_id = r.inscricao_id
  where x.excluido_em is null and x.interesse = 'nao'
$f$;

comment on function cockpit.relacionamentos_bloqueados() is
  'Filtro único do relacionamento no Cockpit (MOT-523): os ids de relacionamento de pessoa de cockpit.pessoas_bloqueadas() ou com resposta "não quero" (interesse = nao, não excluída) na própria inscrição, mesmo sem pessoa ligada ou ligada a outra pessoa. O Cockpit não mostra esses relacionamentos. Sem execute para papel de fora: só as funções do Cockpit a chamam.';

revoke all on function cockpit.relacionamentos_bloqueados() from public, anon, authenticated, service_role;

-- 2. Relacionamentos ------------------------------------------------------------------------------------------------

create or replace function cockpit.ler_relacionamentos(p_dia date default null)
returns table (relacionamentos jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  -- Padrão: hoje em São Paulo; um dia no futuro vira hoje.
  v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro.
  with rels as (
    select r.*,
           case r.situacao when 'retomar' then 'retomar' when 'com_vendas' then 'com_vendas'
                           when 'historico' then 'historico' when 'concluido' then 'historico' end aba
    from banco_central.v_relacionamentos r
    where r.excluido_em is null  -- a v_relacionamentos já tira; a função não depende disso
      and r.situacao in ('retomar', 'com_vendas', 'historico', 'concluido')
      -- LGPD e "não quero", da pessoa ou da própria inscrição: o filtro único do relacionamento (MOT-523)
      and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)),
  itens as (
    select rl.aba, rl.id,
           case when rl.aba <> 'retomar' then null
                when rl.retomar_em is not null and rl.retomar_em <= v_dia then 'ate_hoje'
                when rl.retomar_em is null and rl.retomar_mes is not null
                     and rl.retomar_mes <= date_trunc('month', v_dia)::date then 'ate_hoje'
                when rl.retomar_em is not null or rl.retomar_mes is not null then 'agendado'
                else 'sem_data' end faixa,
           coalesce(rl.retomar_em, rl.retomar_mes) data_efetiva,
           coalesce(rl.atualizado_em, rl.criado_em) mexido_em,
           re.situacao reuniao_situacao, re.data_reuniao,
           rl.situacao, rl.motivo_abertura, rl.canal,
           nullif(btrim(rl.contexto), '') contexto, nullif(btrim(rl.proximo_passo), '') proximo_passo,
           nullif(btrim(rl.prometido), '') prometido, nullif(btrim(rl.responsavel), '') responsavel,
           rl.retomar_em, rl.retomar_mes, e.codigo estrategia, rl.inscricao_id,
           coalesce((select jsonb_agg(jsonb_build_object(
                               'em', (h.em at time zone 'America/Sao_Paulo')::date, 'canal', h.canal,
                               'resumo', h.resumo) order by h.em desc, h.id desc)
                     from (select ri.id, ri.em, ri.canal, ri.resumo
                           from banco_central.v_relacionamento_interacoes ri
                           where ri.relacionamento_id = rl.id and ri.excluido_em is null
                           order by ri.em desc, ri.id desc
                           limit 20) h), '[]'::jsonb) historico,
           nullif(btrim(p.nome), '') nome, nullif(btrim(p.cargo), '') cargo,
           coalesce(nullif(btrim(er.nome), ''), nullif(btrim(ep.nome), '')) empresa,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')
             order by array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status), ct.id
             limit 1) email,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'telefone' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')
             order by array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status), ct.id
             limit 1) telefone,
           nullif(btrim(p.linkedin_url), '') linkedin
    from rels rl
    join banco_central.pessoas p on p.id = rl.pessoa_id
    left join banco_central.v_estrategias e on e.id = rl.estrategia_id
    left join banco_central.empresas er on er.id = rl.empresa_id
    left join banco_central.empresas ep on ep.id = p.empresa_id
    left join lateral (
      select r2.situacao, r2.data_reuniao from banco_central.v_reunioes r2
      where r2.inscricao_id = rl.inscricao_id and r2.excluido_em is null
      order by r2.data_reuniao desc nulls last, r2.id desc
      limit 1) re on true),
  objetos as (
    select i.*, jsonb_build_object(
             'relacionamento', i.id, 'situacao', i.situacao, 'motivo_abertura', i.motivo_abertura, 'canal', i.canal,
             'contexto', i.contexto, 'proximo_passo', i.proximo_passo, 'prometido', i.prometido,
             'responsavel', i.responsavel, 'retomar_em', i.retomar_em, 'retomar_mes', i.retomar_mes,
             'faixa', i.faixa,
             'dias_de_atraso', case when i.faixa = 'ate_hoje' and i.retomar_em is not null
                                    then v_dia - i.retomar_em end,
             'atualizado_em', (i.mexido_em at time zone 'America/Sao_Paulo')::date,
             'estrategia', i.estrategia, 'inscricao', i.inscricao_id,
             'reuniao_situacao', i.reuniao_situacao,
             'reuniao_em', (i.data_reuniao at time zone 'America/Sao_Paulo')::date,
             'historico', i.historico, 'nome', i.nome, 'cargo', i.cargo, 'empresa', i.empresa,
             'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin) j
    from itens i)
  select jsonb_build_object(
    'versao', 'cockpit_3',
    'dia', v_dia,
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object(
      'retomar', (select count(*) from objetos where aba = 'retomar'),
      'retomar_ate_hoje', (select count(*) from objetos where aba = 'retomar' and faixa = 'ate_hoje'),
      'retomar_agendados', (select count(*) from objetos where aba = 'retomar' and faixa = 'agendado'),
      'retomar_sem_data', (select count(*) from objetos where aba = 'retomar' and faixa = 'sem_data'),
      'com_vendas', (select count(*) from objetos where aba = 'com_vendas'),
      'historico', (select count(*) from objetos where aba = 'historico')),
    'retomar', coalesce((select jsonb_agg(o.j order by
                           array_position(array['ate_hoje', 'agendado', 'sem_data'], o.faixa),
                           o.data_efetiva nulls last, o.id)
                         from objetos o where o.aba = 'retomar'), '[]'::jsonb),
    'com_vendas', coalesce((select jsonb_agg(o.j order by o.data_reuniao desc nulls last, o.id)
                            from objetos o where o.aba = 'com_vendas'), '[]'::jsonb),
    'historico', coalesce((select jsonb_agg(o.j order by o.mexido_em desc nulls last, o.id)
                           from objetos o where o.aba = 'historico'), '[]'::jsonb),
    'sem_dado', jsonb_build_object(
      'historico_da_conversa', 'falta: histórico da conversa',
      'prometido', 'falta: o que prometemos',
      'responsavel', 'falta: dono',
      'reuniao_hubspot', 'falta: reunião realizada no HubSpot'));
end;
$f$;

comment on function cockpit.ler_relacionamentos(date) is
  'Relacionamentos do Cockpit de pré-vendas (quem deu abertura) para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: três listas, retomar (com a faixa até hoje, agendado ou sem data), com_vendas e historico, com contexto, próximo passo, o que prometemos, retomada, dono, estratégia, a reunião segundo a Central, o histórico da conversa, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. Relacionamento de cockpit.relacionamentos_bloqueados() (pessoa com opt-out, exclusão, bloqueio no histórico ou "não quero", ou "não quero" na própria inscrição) nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-496, MOT-499, MOT-523).';

-- create or replace mantém os grants; repetidos para a função ficar igual à da cockpit_4 mesmo que alguém tenha mexido.
revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to authenticated;
