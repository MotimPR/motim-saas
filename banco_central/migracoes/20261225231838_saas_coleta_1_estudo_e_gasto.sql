-- Coleta de notícias, parte 1: a base, o acesso e o ciclo do estudo (MOT-533, projeto P-MOT-27).
-- Nome no Supabase: saas_coleta_1_estudo_e_gasto. Vem depois da saas_geo_4 (usa saas.e_membro()).
--
-- Um estudo pergunta por uma marca e até 10 comparadas, em até 12 meses de notícias. Com esta parte dá para pedir o estudo,
-- ver a estimativa de custo e aprovar o gasto. Nada é buscado e nada é pago aqui: a fila, o registro de cada chamada a
-- fornecedor e o robô vêm na parte 2, e a varredura por veículo, depois.
--
-- Decisões do Felipe em 25/12/2026 (MOT-533):
--   - só o papel aprovador aprova gasto; quem monta proposta pede. O dado de quem é quem entra depois, por SQL, e nunca
--     no repositório. O aprovador pode aprovar o próprio estudo;
--   - o limite do mês cobre tudo: busca, IA e custos fixos;
--   - o mês é o de calendário, no horário de São Paulo;
--   - parar o estudo de outra pessoa: qualquer solicitante. Cancelar, que não tem volta: só quem pediu ou o aprovador.
--
-- O que cria:
--   1. O esquema coleta, com 11 tabelas. NINGUÉM tem privilégio em tabela: nem anon, nem a conta logada, nem a service_role.
--      RLS ligada e forçada, sem regra. Toda leitura e toda escrita passam por função.
--   2. As 10 funções da conta logada, que conferem o papel em coleta.acessos: nivel_de_acesso, pedir_estudo, planejar,
--      aprovar, iniciar, parar, cancelar, gasto_do_mes, listar_estudos e listar_eventos.
--   3. O esquema coleta_interno, com as peças que só as funções de cima usam. Não vai para os "Exposed schemas" da API.
--
-- As regras do dinheiro que já valem aqui:
--   a. A aprovação é de um estudo, de uma estimativa e de um teto. Estimativa nova pede OK novo.
--   b. Aprovar e iniciar conferem o mês: o gasto, mais o que os outros estudos aprovados ainda podem gastar, mais este teto.
--      Iniciar confere também o preço: se a reserva de uma operação subiu depois da estimativa, pede estimativa nova.
--   c. Uma conta de cada vez: a trava é a linha de coleta.config, então cada aprovação enxerga a anterior.
--
-- A tabela sai pronta para usar, mas vazia: sem linha em coleta.acessos ninguém entra, e sem fornecedor em coleta.config e
-- preço em coleta.operacoes ninguém pede nem planeja.
--
-- Toda função leva search_path = pg_catalog, pg_temp, e todo nome de fora do pg_catalog vai escrito com o esquema.

-- 0. Travas de ordem -----------------------------------------------------------------------------------------------

do $$
begin
  -- as tabelas têm RLS forçada e nenhuma regra: sem bypassrls as funções não leriam nem gravariam nada
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_coleta_1: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('saas.e_membro()') is null then
    raise exception 'saas_coleta_1: aplique antes a saas_geo_4_acesso_por_dominio';
  end if;
  if to_regnamespace('coleta') is not null or to_regnamespace('coleta_interno') is not null then
    raise exception 'saas_coleta_1: já aplicada';
  end if;
end $$;

create schema coleta;
create schema coleta_interno;
revoke all on schema coleta, coleta_interno from public, anon, authenticated, service_role;
grant usage on schema coleta to authenticated;
comment on schema coleta is
  'Coleta de notícias (MOT-533): estudos, estimativas, aprovações de gasto e o plano de cada estudo. Nenhuma tabela tem privilégio para ninguém: tudo passa por função.';
comment on schema coleta_interno is
  'Peças internas da Coleta. Não expor na API. Função nova aqui leva revoke de public.';

-- 1. Configuração, acesso e preços -----------------------------------------------------------------------------------

create table coleta.config (
  unica                         boolean primary key default true,
  limite_mensal_usd             numeric(8, 2) not null default 150.00,
  fornecedor_de_busca           text,
  vazias_max                    smallint not null default 3,
  chamadas_esperadas_por_tarefa numeric(4, 1) not null default 5.0,
  atualizado_em                 timestamptz not null default now(),
  constraint config_uma_linha check (unica),
  constraint config_limite check (limite_mensal_usd >= 0 and limite_mensal_usd <= 1000),
  constraint config_fornecedor check (fornecedor_de_busca ~ '^[a-z0-9_]{1,40}$'),
  constraint config_vazias check (vazias_max between 0 and 5),
  constraint config_esperadas check (chamadas_esperadas_por_tarefa between 1 and 50)
);
comment on table coleta.config is
  'Uma linha só. limite_mensal_usd: a trava do mês (mês de calendário em America/Sao_Paulo), que cobre busca, IA e custos fixos; 0 desliga tudo o que é pago. fornecedor_de_busca: o que os estudos novos usam; nulo = ainda não escolhido, e ninguém pede estudo. vazias_max: quantas vezes repetir uma página vazia, o que entra no pior caso da estimativa. chamadas_esperadas_por_tarefa: a média usada no custo esperado. Só o dono muda, por SQL.';
insert into coleta.config default values;

create table coleta.acessos (
  email       text primary key,
  papel       text not null,
  ativo       boolean not null default true,
  desde       timestamptz not null default now(),
  observacao  text,
  constraint acessos_email check (email = lower(btrim(email)) and email ~ '^[a-z0-9._%+-]+@motim\.cc$'),
  constraint acessos_papel check (papel in ('leitor', 'solicitante', 'aprovador')),
  constraint acessos_observacao check (length(observacao) <= 300)
);
comment on table coleta.acessos is
  'Quem entra na Coleta. Fechado por padrão: ser membro do SaaS não basta. leitor vê; solicitante vê, pede, planeja, inicia, para e cancela o que pediu; aprovador faz tudo isso, aprova gasto e cancela qualquer estudo. Só o dono inclui e tira, por SQL.';

create table coleta.operacoes (
  fornecedor   text not null,
  operacao     text not null,
  modo         text not null,
  preco_usd    numeric(10, 6) not null,
  reserva_usd  numeric(10, 6) not null,
  primary key (fornecedor, operacao),
  constraint operacoes_nomes check (fornecedor ~ '^[a-z0-9_]{1,40}$' and operacao ~ '^[a-z0-9_]{1,40}$'),
  constraint operacoes_modo check (modo in ('na_hora', 'por_tarefa')),
  constraint operacoes_preco check (preco_usd >= 0 and preco_usd <= 10),
  constraint operacoes_reserva check (reserva_usd >= preco_usd and reserva_usd <= 10)
);
comment on table coleta.operacoes is
  'A tabela de preços. O fornecedor é uma linha daqui, não uma coluna de esquema: trocar de fornecedor é dado. A busca de um estudo usa busca_noticias e busca_geral. modo na_hora = a resposta vem no mesmo pedido; por_tarefa = o fornecedor devolve um id e a resposta é buscada depois. preco_usd: o esperado por unidade (página). reserva_usd: o pior preço por unidade, que faz o custo máximo da estimativa.';

create table coleta.gastos_fixos (
  id          bigint generated always as identity primary key,
  mes         date not null,
  descricao   text not null,
  usd         numeric(8, 2) not null,
  lancado_em  timestamptz not null default now(),
  constraint gastos_fixos_mes check (extract(day from mes) = 1),
  constraint gastos_fixos_descricao check (length(descricao) between 1 and 200),
  constraint gastos_fixos_usd check (usd >= 0 and usd <= 1000)
);
comment on table coleta.gastos_fixos is
  'O que a plataforma gasta no mês fora das chamadas (infraestrutura, pacote). Conta no limite do mês. mes: o dia 1 do mês. Só o dono lança, por SQL.';

-- 2. Estudo, estimativa e aprovação ----------------------------------------------------------------------------------

create table coleta.estudos (
  id               bigint generated always as identity primary key,
  tipo             text not null,
  titulo           text not null,
  fornecedor       text not null,
  janela_inicio    date not null,
  janela_fim       date not null,
  situacao         text not null default 'rascunho',
  parada_motivo    text,
  parada_detalhe   jsonb,
  estimativa_id    bigint,
  -- o custo real passou da reserva: a conta que o OK aprovou não vale mais, e só estimativa e aprovação novas destravam
  exige_ok_novo    boolean not null default false,
  pedido_por       uuid not null,
  pedido_por_email text not null,
  pedido_em        timestamptz not null default now(),
  atualizado_em    timestamptz not null default now(),
  constraint estudos_tipo check (tipo = 'por_nome'),
  constraint estudos_titulo check (length(titulo) between 1 and 120),
  constraint estudos_janela check (janela_fim >= janela_inicio and janela_fim - janela_inicio <= 365),
  constraint estudos_situacao check (situacao in ('rascunho', 'estimado', 'aprovado', 'rodando', 'parado', 'concluido', 'cancelado')),
  constraint estudos_parada check ((situacao = 'parado') = (parada_motivo is not null)),
  constraint estudos_parada_motivo check (parada_motivo in ('pedido', 'limite_mensal', 'teto_do_estudo', 'sem_aprovacao',
    'preco_mudou', 'custo_acima_da_reserva', 'operacao_desligada'))
);
comment on table coleta.estudos is
  'Um pedido: estudo por nome (marca e até 10 comparadas, até 12 meses). parada_motivo diz por que parou (pedido = alguém mandou parar; os outros são da fila); a história inteira está em coleta.eventos.';

create table coleta.estudo_marcas (
  estudo_id  bigint not null references coleta.estudos (id),
  ordem      smallint not null,
  nome       text not null,
  primary key (estudo_id, ordem),
  constraint estudo_marcas_ordem check (ordem between 0 and 10),
  constraint estudo_marcas_nome check (nome = btrim(nome) and length(nome) between 1 and 120)
);
create unique index estudo_marcas_nome_unico on coleta.estudo_marcas (estudo_id, lower(nome));
comment on table coleta.estudo_marcas is 'As marcas do estudo. Ordem 0 é a marca pedida; 1 a 10, as comparadas. Nome de prospect: dado sigiloso.';

create table coleta.estudo_consultas (
  id           bigint generated always as identity primary key,
  estudo_id    bigint not null,
  marca_ordem  smallint not null,
  termo        text not null,
  tipo_termo   text not null,
  busca        text not null,
  janelas      text not null,
  paginas_max  smallint not null,
  excluir      text[] not null default '{}',
  foreign key (estudo_id, marca_ordem) references coleta.estudo_marcas (estudo_id, ordem),
  constraint estudo_consultas_termo check (length(termo) between 1 and 200),
  constraint estudo_consultas_tipo check (tipo_termo in ('nome', 'variacao', 'porta_voz')),
  constraint estudo_consultas_busca check (busca in ('noticias', 'geral')),
  constraint estudo_consultas_janelas check (janelas in ('mensal', 'unica')),
  constraint estudo_consultas_paginas check (paginas_max between 1 and 20)
);
-- o mesmo termo com outra caixa é a mesma busca: não se paga duas vezes
create unique index estudo_consultas_unica on coleta.estudo_consultas (estudo_id, marca_ordem, lower(termo), busca);
comment on table coleta.estudo_consultas is
  'O que se pergunta ao buscador por marca: nome, variação ou porta-voz, na busca de notícias ou na geral, mês a mês ou numa janela só. excluir: homônimos. Porta-voz é nome de pessoa.';

create table coleta.estimativas (
  id                 bigint generated always as identity primary key,
  estudo_id          bigint not null references coleta.estudos (id),
  numero             integer not null,
  tarefas            integer not null,
  tarefas_pagas      integer not null,
  chamadas_max       integer not null,
  custo_esperado_usd numeric(10, 4) not null,
  custo_maximo_usd   numeric(10, 4) not null,
  precos             jsonb not null,
  criada_por         uuid not null,
  criada_em          timestamptz not null default now(),
  constraint estimativas_numero unique (estudo_id, numero),
  constraint estimativas_do_estudo unique (estudo_id, id),
  constraint estimativas_custos check (custo_esperado_usd >= 0 and custo_maximo_usd >= custo_esperado_usd)
);
alter table coleta.estudos add constraint estudos_estimativa foreign key (id, estimativa_id) references coleta.estimativas (estudo_id, id);
comment on table coleta.estimativas is
  'A conta antes de rodar. custo_esperado_usd: o provável, pelo preço e pela média de chamadas por tarefa. custo_maximo_usd: o pior caso (todas as páginas, todas as repetições de página vazia, pela reserva). precos: a reserva por operação na hora da conta. Não muda depois de criada.';

create table coleta.aprovacoes (
  id                 bigint generated always as identity primary key,
  estudo_id          bigint not null,
  estimativa_id      bigint not null,
  teto_usd           numeric(10, 4) not null,
  aprovada_por       uuid not null,
  aprovada_por_email text not null,
  aprovada_em        timestamptz not null default now(),
  foreign key (estudo_id, estimativa_id) references coleta.estimativas (estudo_id, id),
  constraint aprovacoes_uma_por_estimativa unique (estimativa_id),
  constraint aprovacoes_do_estudo unique (estudo_id, id),
  constraint aprovacoes_teto check (teto_usd > 0 and teto_usd <= 1000)
);
comment on table coleta.aprovacoes is
  'O OK do gasto: quem, quando, para qual estudo, para qual estimativa e até quanto (teto_usd). Uma por estimativa. Estimativa nova pede OK novo. Não muda depois de criada.';

create table coleta.eventos (
  id         bigint generated always as identity primary key,
  estudo_id  bigint not null references coleta.estudos (id),
  quando     timestamptz not null default clock_timestamp(),
  tipo       text not null,
  detalhe    jsonb not null default '{}',
  por        uuid,
  por_email  text,
  constraint eventos_tipo check (tipo in ('pedido', 'estimado', 'aprovado', 'recusado', 'iniciado', 'parado', 'cancelado'))
);
create index eventos_estudo on coleta.eventos (estudo_id, id);
comment on table coleta.eventos is
  'A história de cada estudo, só para ler: o que aconteceu, quando, por quem e por quê. É aqui que a recusa por limite fica registrada. Só cresce.';

create function coleta_interno.so_cresce() returns trigger language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
  raise exception 'coleta: % só cresce, não se altera nem se apaga', tg_table_name using errcode = '55000';
end $$;
create trigger eventos_so_cresce before update or delete on coleta.eventos for each row execute function coleta_interno.so_cresce();
create trigger estimativas_so_cresce before update or delete on coleta.estimativas for each row execute function coleta_interno.so_cresce();
create trigger aprovacoes_so_cresce before update or delete on coleta.aprovacoes for each row execute function coleta_interno.so_cresce();
create trigger eventos_sem_truncate before truncate on coleta.eventos for each statement execute function coleta_interno.so_cresce();
create trigger estimativas_sem_truncate before truncate on coleta.estimativas for each statement execute function coleta_interno.so_cresce();
create trigger aprovacoes_sem_truncate before truncate on coleta.aprovacoes for each statement execute function coleta_interno.so_cresce();

-- 3. O plano: o que o estudo vai perguntar -----------------------------------------------------------------------------

-- Só o que o plano e a estimativa usam. As colunas da fila (posse, prazo, tentativas, contagem) entram na parte 2.
create table coleta.tarefas (
  id            bigint generated always as identity primary key,
  estudo_id     bigint not null references coleta.estudos (id),
  chave         text not null,
  fornecedor    text not null,
  operacao      text not null,
  consulta_id   bigint not null references coleta.estudo_consultas (id),
  parametros    jsonb not null default '{}',
  paginas_max   smallint not null,
  pagina        smallint not null default 1,
  situacao      text not null default 'pendente',
  desfecho      text,
  criada_em     timestamptz not null default now(),
  encerrada_em  timestamptz,
  foreign key (fornecedor, operacao) references coleta.operacoes (fornecedor, operacao),
  constraint tarefas_chave check (length(chave) between 1 and 300),
  constraint tarefas_unica unique (estudo_id, chave),
  constraint tarefas_paginas check (paginas_max between 1 and 20 and pagina between 1 and paginas_max),
  constraint tarefas_situacao check (situacao in ('pendente', 'encerrada')),
  constraint tarefas_desfecho check (desfecho = 'cancelada'),
  constraint tarefas_encerrada check ((situacao = 'encerrada') = (desfecho is not null) and (situacao = 'encerrada') = (encerrada_em is not null))
);
comment on table coleta.tarefas is
  'O plano do estudo: uma tarefa é uma pergunta ao buscador (consulta e janela, com as páginas dentro). pagina: a próxima a pedir; a estimativa conta dela em diante. parametros: a janela (de, ate).';

-- 4. Acesso às tabelas: nada para ninguém ----------------------------------------------------------------------------

do $$
declare t text;
begin
  for t in select c.relname from pg_catalog.pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'r' loop
    execute format('revoke all on table coleta.%I from public, anon, authenticated, service_role', t);
    execute format('alter table coleta.%I enable row level security', t);
    execute format('alter table coleta.%I force row level security', t);
  end loop;
  for t in select c.relname from pg_catalog.pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'S' loop
    execute format('revoke all on sequence coleta.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- 5. Peças internas --------------------------------------------------------------------------------------------------

create function coleta_interno.mes_de(p timestamptz) returns date language sql stable set search_path = pg_catalog, pg_temp as $$
  select date_trunc('month', p at time zone 'America/Sao_Paulo')::date;
$$;

create function coleta_interno.exigir_isolamento() returns void language plpgsql stable set search_path = pg_catalog, pg_temp as $$
begin
  -- num isolamento mais alto, a soma de depois da trava ainda veria o banco de antes dela
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'coleta: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
end $$;

-- As duas portas do gasto. Nesta parte não existe chamada a fornecedor: o mês só tem os custos fixos, e nenhuma aprovação
-- gastou nada. A parte 2 troca o corpo das duas para somar as chamadas; quem as usa (aprovar, iniciar, comprometido) não muda.
create function coleta_interno.gasto_do_mes(p_mes date) returns numeric language sql stable set search_path = pg_catalog, pg_temp as $$
  select coalesce((select sum(g.usd) from coleta.gastos_fixos g where g.mes = p_mes), 0);
$$;

create function coleta_interno.gasto_da_aprovacao(p_aprovacao bigint) returns numeric language sql stable set search_path = pg_catalog, pg_temp as $$
  select 0::numeric;
$$;

-- O que os outros estudos aprovados ou rodando ainda podem gastar: o teto de cada um menos o que já gastou.
create function coleta_interno.comprometido(p_exceto bigint) returns numeric language sql stable set search_path = pg_catalog, pg_temp as $$
  select coalesce(sum(greatest(a.teto_usd - coleta_interno.gasto_da_aprovacao(a.id), 0)), 0)
    from coleta.estudos e join coleta.aprovacoes a on a.estudo_id = e.id and a.estimativa_id = e.estimativa_id
   where e.situacao in ('aprovado', 'rodando') and e.id is distinct from p_exceto;
$$;

create function coleta_interno.registrar(p_estudo bigint, p_tipo text, p_detalhe jsonb default '{}') returns void
language sql volatile set search_path = pg_catalog, pg_temp as $$
  insert into coleta.eventos (estudo_id, tipo, detalhe, por, por_email)
  select p_estudo, p_tipo, coalesce(p_detalhe, '{}'), auth.uid(), (select lower(u.email) from auth.users u where u.id = auth.uid());
$$;

-- 6. Acesso da conta logada ------------------------------------------------------------------------------------------

create function coleta.nivel_de_acesso() returns smallint
language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select coalesce((
    select case a.papel when 'aprovador' then 3 when 'solicitante' then 2 else 1 end
      from auth.users u join coleta.acessos a on a.email = lower(u.email)
     where u.id = auth.uid() and a.ativo and coalesce((select saas.e_membro()), false)), 0)::smallint;
$$;
comment on function coleta.nivel_de_acesso() is
  'O papel de quem está logado na Coleta: 0 nada, 1 leitor, 2 solicitante, 3 aprovador. Exige ser membro do SaaS e ter linha ativa em coleta.acessos.';

create function coleta_interno.exigir(p_nivel integer) returns void language plpgsql stable set search_path = pg_catalog, pg_temp as $$
begin
  if auth.uid() is null or coleta.nivel_de_acesso() < p_nivel then
    raise exception 'coleta: sem acesso' using errcode = '42501';
  end if;
end $$;

-- 7. Pedir, planejar, aprovar, iniciar, parar e cancelar -----------------------------------------------------------------

-- p_marcas: ["Marca pedida", "Comparada 1", ...] (a primeira é a pedida; até 10 comparadas).
-- p_consultas: [{"marca": 0, "termo": "...", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 10, "excluir": []}]
create function coleta.pedir_estudo(p_tipo text, p_titulo text, p_inicio date, p_fim date, p_marcas jsonb, p_consultas jsonb default '[]')
returns bigint language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_id bigint; v_uid uuid := auth.uid(); v_fornecedor text;
begin
  perform coleta_interno.exigir(2);
  if jsonb_typeof(p_marcas) is distinct from 'array' or jsonb_array_length(p_marcas) not between 1 and 11 then
    raise exception 'coleta: de 1 a 11 marcas (a pedida e até 10 comparadas)' using errcode = '22023';
  end if;
  if jsonb_typeof(coalesce(p_consultas, '[]')) <> 'array' or jsonb_array_length(coalesce(p_consultas, '[]')) > 200 then
    raise exception 'coleta: consultas fora do formato' using errcode = '22023';
  end if;
  select c.fornecedor_de_busca into v_fornecedor from coleta.config c;
  if v_fornecedor is null then
    raise exception 'coleta: o fornecedor de busca ainda não foi escolhido' using errcode = '55000';
  end if;
  insert into coleta.estudos (tipo, titulo, fornecedor, janela_inicio, janela_fim, pedido_por, pedido_por_email)
  values (p_tipo, btrim(p_titulo), v_fornecedor, p_inicio, p_fim, v_uid, (select lower(u.email) from auth.users u where u.id = v_uid))
  returning id into v_id;
  insert into coleta.estudo_marcas (estudo_id, ordem, nome)
  select v_id, (o - 1)::smallint, btrim(m #>> '{}') from jsonb_array_elements(p_marcas) with ordinality x(m, o);
  insert into coleta.estudo_consultas (estudo_id, marca_ordem, termo, tipo_termo, busca, janelas, paginas_max, excluir)
  select v_id, (q ->> 'marca')::smallint, btrim(q ->> 'termo'), q ->> 'tipo', q ->> 'busca', q ->> 'janelas', (q ->> 'paginas')::smallint,
         coalesce(array(select jsonb_array_elements_text(q -> 'excluir')), '{}')
    from jsonb_array_elements(coalesce(p_consultas, '[]')) q;
  perform coleta_interno.registrar(v_id, 'pedido', jsonb_build_object('tipo', p_tipo));
  return v_id;
end $$;
comment on function coleta.pedir_estudo(text, text, date, date, jsonb, jsonb) is
  'Abre um estudo em rascunho, com as marcas e as consultas. Só solicitante ou aprovador. Nada roda e nada é pago aqui.';

-- Cria as tarefas (uma vez só: a chave de cada uma é única no estudo) e faz a conta. Em estudo parado, a conta é do que falta.
create function coleta.planejar(p_estudo bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; v_est bigint; v_tarefas integer; v_pagas integer; v_chamadas integer;
  v_esperado numeric; v_maximo numeric; v_precos jsonb;
begin
  perform coleta_interno.exigir(2);
  perform coleta_interno.exigir_isolamento();
  select * into strict cfg from coleta.config for update;
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  if e.situacao not in ('rascunho', 'estimado', 'parado') then
    raise exception 'coleta: estudo % está %, não dá para planejar', p_estudo, e.situacao using errcode = '55000';
  end if;

  insert into coleta.tarefas (estudo_id, chave, fornecedor, operacao, consulta_id, parametros, paginas_max)
  select e.id, format('c%s|%s|%s', q.id, j.de, j.ate), e.fornecedor, 'busca_' || q.busca, q.id,
         jsonb_build_object('de', j.de, 'ate', j.ate), q.paginas_max
    from coleta.estudo_consultas q
    cross join lateral (
      select g::date as de, least((g + interval '1 month' - interval '1 day')::date, e.janela_fim) as ate
        from generate_series(e.janela_inicio::timestamp, e.janela_fim::timestamp, interval '1 month') g
       where q.janelas = 'mensal'
      union all
      select e.janela_inicio, e.janela_fim where q.janelas = 'unica') j
   where q.estudo_id = e.id
  on conflict (estudo_id, chave) do nothing;
  if not exists (select 1 from coleta.tarefas t where t.estudo_id = e.id) then
    raise exception 'coleta: o estudo % não tem o que buscar (sem consulta)', p_estudo using errcode = '22023';
  end if;

  select count(*), count(*) filter (where o.reserva_usd > 0),
         coalesce(sum((t.paginas_max - t.pagina + 1) * (1 + cfg.vazias_max)) filter (where o.reserva_usd > 0), 0),
         coalesce(sum(least((t.paginas_max - t.pagina + 1) * (1 + cfg.vazias_max), cfg.chamadas_esperadas_por_tarefa) * o.preco_usd), 0),
         coalesce(sum((t.paginas_max - t.pagina + 1) * (1 + cfg.vazias_max) * o.reserva_usd), 0),
         coalesce(jsonb_object_agg(t.fornecedor || '/' || t.operacao, o.reserva_usd), '{}')
    into v_tarefas, v_pagas, v_chamadas, v_esperado, v_maximo, v_precos
    from coleta.tarefas t join coleta.operacoes o on o.fornecedor = t.fornecedor and o.operacao = t.operacao
   where t.estudo_id = e.id and t.situacao <> 'encerrada';

  -- para cima, nas 4 casas da tabela: o que se devolve é o que fica gravado, e custo pequeno não vira zero
  v_esperado := round(ceil(v_esperado * 10000) / 10000, 4);
  v_maximo := round(ceil(v_maximo * 10000) / 10000, 4);
  insert into coleta.estimativas (estudo_id, numero, tarefas, tarefas_pagas, chamadas_max, custo_esperado_usd, custo_maximo_usd, precos, criada_por)
  select e.id, coalesce(max(s.numero), 0) + 1, v_tarefas, v_pagas, v_chamadas, v_esperado, v_maximo, v_precos, auth.uid()
    from coleta.estimativas s where s.estudo_id = e.id
  returning id into v_est;
  update coleta.estudos set estimativa_id = v_est, situacao = case when situacao = 'rascunho' then 'estimado' else situacao end,
         atualizado_em = clock_timestamp() where id = e.id;
  perform coleta_interno.registrar(e.id, 'estimado', jsonb_build_object('estimativa', v_est, 'tarefas', v_tarefas, 'tarefas_pagas', v_pagas,
    'chamadas_max', v_chamadas, 'custo_esperado_usd', v_esperado, 'custo_maximo_usd', v_maximo));
  return jsonb_build_object('estimativa', v_est, 'tarefas', v_tarefas, 'tarefas_pagas', v_pagas, 'chamadas_max', v_chamadas,
                            'custo_esperado_usd', v_esperado, 'custo_maximo_usd', v_maximo);
end $$;
comment on function coleta.planejar(bigint) is
  'Cria as tarefas do estudo e devolve a estimativa: quantas tarefas, quantas chamadas pagas no pior caso, o custo esperado e o custo máximo. Repetir não duplica tarefa. Cada chamada cria uma estimativa nova, e a aprovação antiga deixa de valer.';

-- O OK do gasto. Vale para este estudo, esta estimativa e este teto. Recusa (e registra) se não couber no mês.
create function coleta.aprovar(p_estudo bigint, p_estimativa bigint, p_teto_usd numeric) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; s coleta.estimativas; v_gasto numeric; v_comp numeric; v_id bigint; v_uid uuid := auth.uid();
begin
  perform coleta_interno.exigir(3);
  perform coleta_interno.exigir_isolamento();
  -- a fila do dinheiro: uma conta de cada vez, para cada aprovação enxergar a anterior
  select * into strict cfg from coleta.config for update;
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  if e.situacao not in ('estimado', 'parado') then
    raise exception 'coleta: estudo % está %, não dá para aprovar', p_estudo, e.situacao using errcode = '55000';
  end if;
  if p_estimativa is null or e.estimativa_id is distinct from p_estimativa then
    raise exception 'coleta: a estimativa % não é a vigente do estudo %', p_estimativa, p_estudo using errcode = '22023';
  end if;
  select * into s from coleta.estimativas where id = p_estimativa;
  p_teto_usd := trunc(p_teto_usd, 4);  -- as casas da tabela, para baixo: nunca se grava um teto maior que o OK dado
  if p_teto_usd is null or not (p_teto_usd > 0 and p_teto_usd <= s.custo_maximo_usd) then
    raise exception 'coleta: o teto tem de ser maior que zero e de no máximo %', s.custo_maximo_usd using errcode = '22023';
  end if;
  if exists (select 1 from coleta.aprovacoes a where a.estimativa_id = p_estimativa) then
    raise exception 'coleta: a estimativa % já foi aprovada', p_estimativa using errcode = '55000';
  end if;
  v_gasto := coleta_interno.gasto_do_mes(coleta_interno.mes_de(clock_timestamp()));
  v_comp := coleta_interno.comprometido(e.id);
  if v_gasto + v_comp + p_teto_usd > cfg.limite_mensal_usd then
    perform coleta_interno.registrar(e.id, 'recusado', jsonb_build_object('motivo', 'limite_mensal', 'limite_usd', cfg.limite_mensal_usd,
      'gasto_do_mes_usd', v_gasto, 'comprometido_usd', v_comp, 'teto_pedido_usd', p_teto_usd));
    return jsonb_build_object('ok', false, 'motivo', 'limite_mensal', 'limite_usd', cfg.limite_mensal_usd, 'gasto_do_mes_usd', v_gasto,
                              'comprometido_usd', v_comp, 'teto_pedido_usd', p_teto_usd);
  end if;
  insert into coleta.aprovacoes (estudo_id, estimativa_id, teto_usd, aprovada_por, aprovada_por_email)
  values (e.id, p_estimativa, p_teto_usd, v_uid, (select lower(u.email) from auth.users u where u.id = v_uid))
  returning id into v_id;
  update coleta.estudos set situacao = case when situacao = 'estimado' then 'aprovado' else situacao end, exige_ok_novo = false,
         atualizado_em = clock_timestamp()
   where id = e.id;
  perform coleta_interno.registrar(e.id, 'aprovado', jsonb_build_object('aprovacao', v_id, 'estimativa', p_estimativa, 'teto_usd', p_teto_usd));
  return jsonb_build_object('ok', true, 'aprovacao', v_id, 'teto_usd', p_teto_usd);
end $$;
comment on function coleta.aprovar(bigint, bigint, numeric) is
  'Só aprovador. Registra o OK do gasto para o estudo, a estimativa vigente e o teto em US$. Se o gasto do mês, mais o que os outros estudos aprovados ainda podem gastar, mais este teto passar do limite, recusa, registra o motivo em coleta.eventos e devolve ok = false.';

create function coleta.iniciar(p_estudo bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; s coleta.estimativas; a coleta.aprovacoes; v_gasto numeric; v_comp numeric; v_resta numeric;
  v_motivo text; v_detalhe jsonb := '{}';
begin
  perform coleta_interno.exigir(2);
  perform coleta_interno.exigir_isolamento();
  select * into strict cfg from coleta.config for update;
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  if e.situacao not in ('estimado', 'aprovado', 'parado') then
    raise exception 'coleta: estudo % está %, não dá para iniciar', p_estudo, e.situacao using errcode = '55000';
  end if;
  select * into s from coleta.estimativas where id = e.estimativa_id;
  v_gasto := coleta_interno.gasto_do_mes(coleta_interno.mes_de(clock_timestamp()));
  if e.exige_ok_novo then
    -- o custo real passou da reserva: a estimativa aprovada não descreve mais o gasto. Só estimativa e OK novos destravam
    v_motivo := 'sem_aprovacao';
    v_detalhe := jsonb_build_object('estimativa', e.estimativa_id, 'por', 'custo_acima_da_reserva');
  elsif v_gasto > cfg.limite_mensal_usd then
    -- o mês já passou do limite: nem o que custa zero volta a rodar sem alguém olhar
    v_motivo := 'limite_mensal';
    v_detalhe := jsonb_build_object('limite_usd', cfg.limite_mensal_usd, 'gasto_do_mes_usd', v_gasto);
  elsif exists (select 1 from coleta.tarefas t join coleta.operacoes o on o.fornecedor = t.fornecedor and o.operacao = t.operacao
                 where t.estudo_id = e.id and t.situacao <> 'encerrada'
                   and o.reserva_usd > coalesce((s.precos ->> (t.fornecedor || '/' || t.operacao))::numeric, -1)) then
    -- o preço subiu depois da conta: vale para o estudo de custo zero e para o aprovado. Preço que cai não atrapalha
    v_motivo := 'preco_mudou';
    v_detalhe := jsonb_build_object('estimativa', e.estimativa_id);
  elsif s.custo_maximo_usd > 0 then
    select * into a from coleta.aprovacoes x where x.estimativa_id = e.estimativa_id;
    if not found then
      v_motivo := 'sem_aprovacao';
      v_detalhe := jsonb_build_object('estimativa', e.estimativa_id);
    else
      v_comp := coleta_interno.comprometido(e.id);
      v_resta := greatest(a.teto_usd - coleta_interno.gasto_da_aprovacao(a.id), 0);
      if v_gasto + v_comp + v_resta > cfg.limite_mensal_usd then
        v_motivo := 'limite_mensal';
        v_detalhe := jsonb_build_object('limite_usd', cfg.limite_mensal_usd, 'gasto_do_mes_usd', v_gasto, 'comprometido_usd', v_comp,
                                        'falta_gastar_usd', v_resta);
      end if;
    end if;
  end if;
  if v_motivo is not null then
    perform coleta_interno.registrar(e.id, 'recusado', jsonb_build_object('motivo', v_motivo) || v_detalhe);
    return jsonb_build_object('ok', false, 'motivo', v_motivo) || v_detalhe;
  end if;
  update coleta.estudos set situacao = 'rodando', parada_motivo = null, parada_detalhe = null, atualizado_em = clock_timestamp() where id = e.id;
  perform coleta_interno.registrar(e.id, 'iniciado', jsonb_build_object('estimativa', e.estimativa_id));
  return jsonb_build_object('ok', true);
end $$;
comment on function coleta.iniciar(bigint) is
  'Põe o estudo para rodar, ou retoma o que parou. Estudo com custo só roda com a aprovação da estimativa vigente e se ainda couber no mês, e nenhum roda se o preço subiu depois da estimativa (preco_mudou: planejar de novo; o aprovado, parar antes); senão recusa, registra o motivo e devolve ok = false. Até a parte 2 existir, rodando só quer dizer liberado: ninguém busca nada.';

create function coleta.parar(p_estudo bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(2);
  -- sem a trava da config, de propósito: parar só mexe na linha do estudo, e não pode esperar a fila do dinheiro
  perform 1 from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  update coleta.estudos set situacao = 'parado', parada_motivo = 'pedido', parada_detalhe = '{}', atualizado_em = clock_timestamp()
   where id = p_estudo and situacao in ('aprovado', 'rodando');
  if found then perform coleta_interno.registrar(p_estudo, 'parado', jsonb_build_object('motivo', 'pedido')); end if;
end $$;
comment on function coleta.parar(bigint) is
  'Para um estudo aprovado ou rodando; em outra situação não muda nada. Qualquer solicitante para o estudo de qualquer pessoa: é o freio de emergência, e iniciar retoma.';

create function coleta.cancelar(p_estudo bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare e coleta.estudos;
begin
  perform coleta_interno.exigir(2);
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found or e.situacao in ('concluido', 'cancelado') then
    raise exception 'coleta: estudo % inexistente ou já encerrado', p_estudo using errcode = '55000';
  end if;
  -- cancelar não tem volta: só quem pediu o estudo ou o aprovador
  if e.pedido_por is distinct from auth.uid() and coleta.nivel_de_acesso() < 3 then
    raise exception 'coleta: só quem pediu o estudo % ou o aprovador pode cancelar', p_estudo using errcode = '42501';
  end if;
  update coleta.tarefas set situacao = 'encerrada', desfecho = 'cancelada', encerrada_em = clock_timestamp()
   where estudo_id = p_estudo and situacao <> 'encerrada';
  update coleta.estudos set situacao = 'cancelado', parada_motivo = null, parada_detalhe = null, atualizado_em = clock_timestamp() where id = p_estudo;
  perform coleta_interno.registrar(p_estudo, 'cancelado');
end $$;
comment on function coleta.cancelar(bigint) is
  'Encerra o estudo de vez, com as tarefas dele. Só quem pediu o estudo (enquanto for solicitante) ou o aprovador. O teto dele deixa de contar no mês.';

-- 8. As leituras da conta logada --------------------------------------------------------------------------------------

create function coleta.gasto_do_mes() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare v_mes date := coleta_interno.mes_de(clock_timestamp());
begin
  perform coleta_interno.exigir(1);
  return jsonb_build_object('mes', v_mes, 'limite_usd', (select c.limite_mensal_usd from coleta.config c),
    'gasto_usd', coleta_interno.gasto_do_mes(v_mes),
    'fixos_usd', (select coalesce(sum(g.usd), 0) from coleta.gastos_fixos g where g.mes = v_mes),
    'comprometido_usd', coleta_interno.comprometido(null));
end $$;
comment on function coleta.gasto_do_mes() is
  'O gasto do mês à vista: o limite, o gasto, quanto dele é custo fixo e quanto os estudos aprovados ainda podem gastar.';

create function coleta.listar_estudos() returns table (id bigint, tipo text, titulo text, situacao text, parada_motivo text, parada_detalhe jsonb,
  estimativa_id bigint, pedido_por_email text, pedido_em timestamptz)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query select e.id, e.tipo, e.titulo, e.situacao, e.parada_motivo, e.parada_detalhe, e.estimativa_id,
                      e.pedido_por_email, e.pedido_em from coleta.estudos e order by e.id desc;
end $$;
comment on function coleta.listar_estudos() is 'Todos os estudos, do mais novo para o mais antigo. Todo leitor vê todos.';

create function coleta.listar_eventos(p_estudo bigint) returns table (quando timestamptz, tipo text, detalhe jsonb, por_email text)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query select v.quando, v.tipo, v.detalhe, v.por_email from coleta.eventos v where v.estudo_id = p_estudo order by v.id;
end $$;
comment on function coleta.listar_eventos(bigint) is
  'A história do estudo, em ordem. O evento estimado traz a conta inteira (tarefas, chamadas, custo esperado e custo máximo), e o recusado traz o motivo com os números.';

-- 9. Quem executa o quê ------------------------------------------------------------------------------------------------

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p
            where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;

grant execute on function coleta.nivel_de_acesso() to authenticated;
grant execute on function coleta.pedir_estudo(text, text, date, date, jsonb, jsonb) to authenticated;
grant execute on function coleta.planejar(bigint) to authenticated;
grant execute on function coleta.aprovar(bigint, bigint, numeric) to authenticated;
grant execute on function coleta.iniciar(bigint) to authenticated;
grant execute on function coleta.parar(bigint) to authenticated;
grant execute on function coleta.cancelar(bigint) to authenticated;
grant execute on function coleta.gasto_do_mes() to authenticated;
grant execute on function coleta.listar_estudos() to authenticated;
grant execute on function coleta.listar_eventos(bigint) to authenticated;
