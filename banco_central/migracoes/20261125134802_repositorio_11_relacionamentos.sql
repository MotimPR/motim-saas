-- Repositório 11: relacionamentos (quem deu abertura) e o histórico de cada conversa,
-- base das telas "Fila de hoje" e "Relacionamentos" do front do Cockpit (referência: as telas do BDR, 25/11/2026).
-- Segue o padrão das tabelas do outbound: carimbo, exclusão que vira marcação, auditoria, RLS e sem acesso para anon e authenticated.
-- Sem trava de cadência fechada: o relacionamento continua depois que a estratégia termina.

create table banco_central.relacionamentos (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references banco_central.pessoas(id),
  empresa_id bigint references banco_central.empresas(id),
  estrategia_id bigint references banco_central.estrategias(id),
  inscricao_id bigint references banco_central.inscricoes(id),
  situacao text not null default 'retomar'
    check (situacao in ('retomar', 'com_vendas', 'historico', 'concluido')),
  motivo_abertura text
    check (motivo_abertura in ('pediu_material', 'indicou', 'pediu_reuniao', 'reuniao_realizada', 'mais_para_frente', 'outro')),
  contexto text,
  proximo_passo text,
  prometido text,
  canal text check (canal in ('linkedin', 'email', 'whatsapp', 'reuniao')),
  responsavel text,
  retomar_em date,
  retomar_mes date check (retomar_mes is null or extract(day from retomar_mes) = 1),
  hubspot_deal_id text,
  versao integer not null default 0
);

comment on table banco_central.relacionamentos is
  'Quem deu abertura: pediu material, indicou, pediu reunião, teve reunião ou pediu contato mais para frente. Uma linha por pessoa e estratégia. situacao: retomar (próximo passo de pré-vendas), com_vendas (reunião realizada, continuidade de Vendas), historico (guardado, sem follow-up), concluido. retomar_em é o dia; retomar_mes (sempre dia 1) guarda o mês quando o dia está em aberto. responsavel vazio = a definir. versao sobe a cada alteração: a tela grava com "where id = ... and versao = ..." e, se nada mudar, outra pessoa salvou antes.';

create table banco_central.relacionamento_interacoes (
  id bigint generated always as identity primary key,
  relacionamento_id bigint not null references banco_central.relacionamentos(id),
  em timestamptz not null default now(),
  canal text check (canal in ('linkedin', 'email', 'whatsapp', 'reuniao', 'telefone')),
  quem text,
  resumo text not null check (btrim(resumo) <> '')
);

comment on table banco_central.relacionamento_interacoes is
  'Histórico do relacionamento: uma linha por conversa registrada ("Registrar interação"), com data, canal, quem registrou e o resumo.';

do $$
declare t text;
begin
  foreach t in array array['relacionamentos', 'relacionamento_interacoes'] loop
    execute format($f$alter table banco_central.%I
      add column fonte text,
      add column fonte_ref text,
      add column carga_id bigint references banco_central.cargas(id),
      add column criado_em timestamptz not null default now(),
      add column criado_por text not null default coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
      add column atualizado_em timestamptz,
      add column atualizado_por text,
      add column excluido_em timestamptz,
      add column excluido_por text,
      add column motivo_exclusao text$f$, t);
    execute format('create trigger c_carimbo before update on banco_central.%I for each row execute function banco_central.fn_carimbo()', t);
    execute format('create trigger b_exclusao before delete on banco_central.%I for each row execute function banco_central.fn_excluir_como_marcacao()', t);
    perform banco_central.ligar_auditoria(t);
    execute format('alter table banco_central.%I enable row level security', t);
    execute format('revoke all on banco_central.%I from public, anon, authenticated', t);
  end loop;
end $$;

create unique index relacionamentos_pessoa_estrategia_ativo
  on banco_central.relacionamentos (pessoa_id, coalesce(estrategia_id, 0)) where excluido_em is null;
create index on banco_central.relacionamentos (empresa_id);
create index on banco_central.relacionamentos (estrategia_id);
create index on banco_central.relacionamentos (inscricao_id);
create index on banco_central.relacionamentos (situacao, retomar_em);
create index on banco_central.relacionamento_interacoes (relacionamento_id, em);

create or replace function banco_central.fn_versao()
returns trigger language plpgsql set search_path = banco_central, pg_catalog as $$
begin
  new.versao := old.versao + 1;
  return new;
end $$;
revoke all on function banco_central.fn_versao() from public, anon, authenticated;

create trigger d_versao before update on banco_central.relacionamentos
  for each row execute function banco_central.fn_versao();

create view banco_central.v_relacionamentos with (security_invoker = true) as
  select * from banco_central.relacionamentos where excluido_em is null;
create view banco_central.v_relacionamento_interacoes with (security_invoker = true) as
  select * from banco_central.relacionamento_interacoes where excluido_em is null;

-- Fila de hoje: só quem está em "retomar" e não pediu para sair (opt-out).
-- faixa: ate_hoje (dia ou mês já chegou), agendado (no futuro) ou sem_data. Data no horário de Brasília.
create view banco_central.v_fila_hoje with (security_invoker = true) as
with hoje as (select (now() at time zone 'America/Sao_Paulo')::date as d),
ult as (
  select distinct on (relacionamento_id) relacionamento_id, em, canal, resumo
  from banco_central.v_relacionamento_interacoes
  order by relacionamento_id, em desc
)
select r.id as relacionamento_id,
  r.pessoa_id, p.nome as pessoa, p.cargo,
  r.empresa_id, coalesce(em.nome, ep.nome) as empresa,
  r.estrategia_id, e.nome as estrategia,
  r.proximo_passo, r.canal, coalesce(r.responsavel, 'a definir') as responsavel,
  r.retomar_em, r.retomar_mes,
  case
    when r.retomar_em is not null and r.retomar_em <= h.d then 'ate_hoje'
    when r.retomar_em is null and r.retomar_mes is not null and r.retomar_mes <= date_trunc('month', h.d)::date then 'ate_hoje'
    when r.retomar_em is not null or r.retomar_mes is not null then 'agendado'
    else 'sem_data'
  end as faixa,
  u.em as ultima_interacao_em, u.canal as ultima_interacao_canal, u.resumo as ultima_interacao,
  r.hubspot_deal_id, r.versao
from banco_central.v_relacionamentos r
cross join hoje h
join banco_central.pessoas p on p.id = r.pessoa_id
left join banco_central.empresas em on em.id = r.empresa_id
left join banco_central.empresas ep on ep.id = p.empresa_id
left join banco_central.v_estrategias e on e.id = r.estrategia_id
left join ult u on u.relacionamento_id = r.id
where r.situacao = 'retomar'
  and coalesce(p.opt_out, false) = false;

comment on view banco_central.v_fila_hoje is
  'Tela "Fila de hoje" do Cockpit: relacionamentos em retomar, com a faixa (ate_hoje, agendado, sem_data), o responsável e a última interação. Quem pediu opt-out não aparece.';

revoke all on banco_central.v_relacionamentos, banco_central.v_relacionamento_interacoes, banco_central.v_fila_hoje
  from public, anon, authenticated;
