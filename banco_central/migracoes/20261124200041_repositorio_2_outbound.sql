-- Migração repositorio_2_outbound (versão 20261124200041).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO e do growth); a versão aplicada no banco tem o literal.

-- Repositório de dados, parte 2: tabelas do outbound, exclusão que vira marcação, trava de cadência fechada,
-- foto diária da Central e visões. Desenho aprovado pelo growth em 24/11/2026 (decisões 1, 3 e 4 da seção 6;
-- 2, 5, 6 e 7 com o valor proposto até o CEO decidir).

create table banco_central.cargas (
  id bigint generated always as identity primary key,
  tipo text not null check (tipo in ('carga_central','copia_diaria','<planilha_ + nome do CEO>','hubspot','manual')),
  iniciada_em timestamptz not null default now(),
  terminada_em timestamptz,
  abas text[],
  resumo jsonb,
  situacao text not null default 'rodando' check (situacao in ('rodando','ok','com_divergencia','falhou')),
  observacao text,
  criado_por text not null default coalesce(nullif(current_setting('app.usuario', true), ''), session_user)
);
comment on table banco_central.cargas is 'Cada carga ou cópia diária para o repositório do outbound (Central de Controle, planilha do CEO, HubSpot), com o resumo e as divergências.';

create table banco_central.estrategias (
  id bigint generated always as identity primary key,
  codigo text not null unique,
  nome text not null,
  hipotese text, segmento text, dono text,
  aba_central text,
  lista_id bigint references banco_central.listas(id),
  situacao text not null default 'planejada' check (situacao in ('planejada','em_andamento','em_pausa','encerrada')),
  inicio date, fim date,
  usa_sequencia_hubspot boolean, link_sequencia_hubspot text,
  fechada_em timestamptz
);

create table banco_central.cadencias (
  id bigint generated always as identity primary key,
  estrategia_id bigint not null references banco_central.estrategias(id),
  codigo text not null,
  nome text not null,
  microcluster text,
  n_toques smallint, dias smallint[], ordem_canais text[],
  quem_envia text, conta_envio text,
  situacao text not null default 'planejada' check (situacao in ('planejada','em_andamento','em_pausa','encerrada')),
  fechada_em timestamptz,
  unique (estrategia_id, codigo)
);

create table banco_central.copies (
  id bigint generated always as identity primary key,
  cadencia_id bigint not null references banco_central.cadencias(id),
  toque_n smallint, variacao text, canal text,
  assunto text, texto text,
  versao smallint not null default 1,
  aprovacao text not null default 'pendente' check (aprovacao in ('pendente','em_elaboracao','aguardando','aprovado','ajustar','cortar','suspenso','nao_se_aplica')),
  aprovado_por text, aprovado_em timestamptz, comentario text
);

create table banco_central.inscricoes (
  id bigint generated always as identity primary key,
  cadencia_id bigint not null references banco_central.cadencias(id),
  pessoa_id bigint references banco_central.pessoas(id),
  empresa_id bigint references banco_central.empresas(id),
  chave_contato text not null,
  andamento text, gerou_reuniao text,
  conexao_em date, conexao_linkedin text,
  entrou_em date
);
comment on column banco_central.inscricoes.chave_contato is 'Identidade do contato na cadência: perfil do LinkedIn, senão e-mail, senão nome e empresa normalizados. Não usar a letra da coluna da Central.';
create unique index inscricoes_unica on banco_central.inscricoes (cadencia_id, chave_contato);

create table banco_central.toques (
  id bigint generated always as identity primary key,
  inscricao_id bigint not null references banco_central.inscricoes(id),
  toque_n smallint, nome text, canal text,
  copy_id bigint references banco_central.copies(id),
  texto text,
  aprovacao text,
  envio text not null default 'planejado' check (envio in ('planejado','enviado','nao_enviado','suspenso')),
  enviado_em timestamptz, enviado_por text,
  sinal_id bigint references banco_central.sinais(id)
);
create unique index toques_unico on banco_central.toques (inscricao_id, toque_n) where toque_n is not null;

create table banco_central.respostas (
  id bigint generated always as identity primary key,
  inscricao_id bigint not null references banco_central.inscricoes(id),
  toque_id bigint references banco_central.toques(id),
  recebida_em timestamptz, canal text,
  tipo text not null check (tipo in ('humana','automatica','falha_entrega','registro_time')),
  resumo text, analise text,
  interesse text check (interesse in ('interessado','nao','neutro','indicou'))
);

create table banco_central.reunioes (
  id bigint generated always as identity primary key,
  inscricao_id bigint not null references banco_central.inscricoes(id),
  toque_id bigint references banco_central.toques(id),
  resposta_id bigint references banco_central.respostas(id),
  canal_pedido text, canal_confirmacao text,
  situacao text not null check (situacao in ('em_agendamento','marcada','realizada','cancelada','nao_compareceu')),
  data_reuniao timestamptz, passada_vendas_em timestamptz,
  hubspot_deal_id text, responsavel text
);

do $$
declare t text;
begin
  foreach t in array array['estrategias','cadencias','copies','inscricoes','toques','respostas','reunioes'] loop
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
  end loop;
end $$;

create index on banco_central.cadencias (estrategia_id);
create index on banco_central.copies (cadencia_id);
create index on banco_central.inscricoes (cadencia_id);
create index on banco_central.inscricoes (pessoa_id);
create index on banco_central.inscricoes (empresa_id);
create index on banco_central.toques (inscricao_id);
create index on banco_central.toques (enviado_em);
create index on banco_central.toques (sinal_id);
create index on banco_central.respostas (inscricao_id);
create index on banco_central.reunioes (inscricao_id);

create table banco_central.central_fotos (
  id bigint generated always as identity primary key,
  data date not null,
  aba text not null,
  conteudo jsonb not null,
  assinatura text not null,
  linhas integer,
  carga_id bigint references banco_central.cargas(id),
  criado_em timestamptz not null default now(),
  unique (data, aba)
);
comment on table banco_central.central_fotos is 'Uma foto por dia de cada aba da Central de Controle, para ver a aba como estava num dia passado. Guarda 90 dias (banco_central.limpar_fotos_antigas).';

create or replace function banco_central.limpar_fotos_antigas(p_dias integer default 90)
returns integer language plpgsql set search_path = banco_central, pg_catalog as $$
declare n integer;
begin
  delete from banco_central.central_fotos where data < current_date - p_dias;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function banco_central.fn_carimbo()
returns trigger language plpgsql set search_path = banco_central, pg_catalog as $$
begin
  new.atualizado_em := now();
  new.atualizado_por := coalesce(nullif(current_setting('app.usuario', true), ''), session_user);
  return new;
end $$;

create or replace function banco_central.fn_excluir_como_marcacao()
returns trigger language plpgsql set search_path = banco_central, pg_catalog as $$
begin
  if coalesce(current_setting('app.apagar_de_vez', true), '') = 'on' then
    return old;
  end if;
  execute format('update banco_central.%I set excluido_em = now(), excluido_por = $2, motivo_exclusao = coalesce($3, motivo_exclusao) where id = $1 and excluido_em is null', tg_table_name)
    using old.id, coalesce(nullif(current_setting('app.usuario', true), ''), session_user), nullif(current_setting('app.motivo_exclusao', true), '');
  return null;
end $$;

create or replace function banco_central.cadencia_fechada(p_cadencia_id bigint)
returns boolean language sql stable set search_path = banco_central, pg_catalog as $$
  select coalesce((select c.fechada_em is not null or e.fechada_em is not null
                   from banco_central.cadencias c join banco_central.estrategias e on e.id = c.estrategia_id
                   where c.id = p_cadencia_id), false);
$$;

create or replace function banco_central.fn_trava()
returns trigger language plpgsql set search_path = banco_central, pg_catalog as $$
declare v_fechada boolean := false; v_cad bigint;
begin
  if coalesce(current_setting('app.destravar', true), '') = 'on' then
    return coalesce(new, old);
  end if;
  if tg_table_name = 'estrategias' then
    v_fechada := tg_op <> 'INSERT' and old.fechada_em is not null;
  elsif tg_table_name = 'cadencias' then
    v_fechada := (tg_op <> 'INSERT' and old.fechada_em is not null)
              or exists (select 1 from banco_central.estrategias e where e.id = coalesce(new.estrategia_id, old.estrategia_id) and e.fechada_em is not null);
  elsif tg_table_name in ('copies','inscricoes') then
    v_fechada := banco_central.cadencia_fechada(coalesce(new.cadencia_id, old.cadencia_id));
  elsif tg_table_name = 'toques' then
    select i.cadencia_id into v_cad from banco_central.inscricoes i where i.id = coalesce(new.inscricao_id, old.inscricao_id);
    v_fechada := banco_central.cadencia_fechada(v_cad);
  end if;
  if v_fechada then
    raise exception 'Cadência fechada: % não aceita %. Para mudar, use banco_central.destravar com o motivo.', tg_table_name, lower(tg_op);
  end if;
  return coalesce(new, old);
end $$;

create or replace function banco_central.destravar(p_tabela text, p_id bigint, p_motivo text)
returns text language plpgsql security definer set search_path = banco_central, pg_catalog as $$
begin
  if p_tabela not in ('estrategias','cadencias') then raise exception 'Só estrategias ou cadencias'; end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Informe o motivo'; end if;
  perform set_config('app.destravar', 'on', true);
  perform set_config('app.origem', 'destravar: ' || p_motivo, true);
  execute format('update banco_central.%I set fechada_em = null where id = $1', p_tabela) using p_id;
  return format('Destravado: %s %s (%s)', p_tabela, p_id, p_motivo);
end $$;
revoke all on function banco_central.destravar(text, bigint, text) from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['estrategias','cadencias','copies','inscricoes','toques','respostas','reunioes'] loop
    execute format('create trigger c_carimbo before update on banco_central.%I for each row execute function banco_central.fn_carimbo()', t);
    execute format('create trigger b_exclusao before delete on banco_central.%I for each row execute function banco_central.fn_excluir_como_marcacao()', t);
    if t in ('estrategias','cadencias','copies','inscricoes','toques') then
      execute format('create trigger a_trava before insert or update or delete on banco_central.%I for each row execute function banco_central.fn_trava()', t);
    end if;
    perform banco_central.ligar_auditoria(t);
  end loop;
  perform banco_central.ligar_auditoria('cargas');
end $$;

do $$
declare t text;
begin
  foreach t in array array['cargas','estrategias','cadencias','copies','inscricoes','toques','respostas','reunioes','central_fotos'] loop
    execute format('alter table banco_central.%I enable row level security', t);
    execute format('revoke all on banco_central.%I from public, anon, authenticated', t);
  end loop;
end $$;

create view banco_central.v_estrategias with (security_invoker = true) as select * from banco_central.estrategias where excluido_em is null;
create view banco_central.v_cadencias with (security_invoker = true) as select * from banco_central.cadencias where excluido_em is null;
create view banco_central.v_copies with (security_invoker = true) as select * from banco_central.copies where excluido_em is null;
create view banco_central.v_inscricoes with (security_invoker = true) as select * from banco_central.inscricoes where excluido_em is null;
create view banco_central.v_toques with (security_invoker = true) as select * from banco_central.toques where excluido_em is null;
create view banco_central.v_respostas with (security_invoker = true) as select * from banco_central.respostas where excluido_em is null;
create view banco_central.v_reunioes with (security_invoker = true) as select * from banco_central.reunioes where excluido_em is null;

create view banco_central.v_resumo_estrategia with (security_invoker = true) as
with t as (
  select c.estrategia_id, i.id inscricao_id, i.empresa_id, tq.canal, tq.envio
  from banco_central.v_toques tq
  join banco_central.v_inscricoes i on i.id = tq.inscricao_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
), r as (
  select c.estrategia_id, count(distinct rs.inscricao_id) responderam
  from banco_central.v_respostas rs
  join banco_central.v_inscricoes i on i.id = rs.inscricao_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  where rs.tipo = 'humana'
  group by 1
), m as (
  select c.estrategia_id, count(*) filter (where re.situacao in ('marcada','realizada')) reunioes_marcadas,
         count(*) filter (where re.situacao = 'realizada') reunioes_realizadas
  from banco_central.v_reunioes re
  join banco_central.v_inscricoes i on i.id = re.inscricao_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  group by 1
)
select e.id estrategia_id, e.codigo, e.nome, e.situacao,
  count(distinct t.empresa_id) filter (where t.envio = 'enviado') empresas_trabalhadas,
  count(distinct t.inscricao_id) filter (where t.envio = 'enviado') contatos_trabalhados,
  count(*) filter (where t.envio = 'enviado') toques_realizados,
  coalesce(max(r.responderam), 0) contatos_responderam,
  count(*) filter (where t.envio = 'enviado' and t.canal ilike 'e-mail%') emails_enviados,
  coalesce(max(m.reunioes_marcadas), 0) reunioes_marcadas,
  coalesce(max(m.reunioes_realizadas), 0) reunioes_realizadas
from banco_central.v_estrategias e
left join t on t.estrategia_id = e.id
left join r on r.estrategia_id = e.id
left join m on m.estrategia_id = e.id
group by e.id, e.codigo, e.nome, e.situacao;

revoke all on banco_central.v_estrategias, banco_central.v_cadencias, banco_central.v_copies, banco_central.v_inscricoes,
  banco_central.v_toques, banco_central.v_respostas, banco_central.v_reunioes, banco_central.v_resumo_estrategia from public, anon, authenticated;

comment on table banco_central.abordagens is 'Só leitura desde 24/11/2026: os 11 toques do piloto da USP passam para estrategias, cadencias, inscricoes e toques na carga da Central.';
