-- Coleta de notícias, parte 2: a fila de buscas, o livro de gasto e o papel do robô (MOT-533, projeto P-MOT-27).
-- Nome no Supabase: saas_coleta_2_fila_e_gasto. Vem depois da saas_coleta_1 (muda tabelas e funções dela) e da saas_clipping_2
-- (usa clipping.url_canonica).
--
-- Com esta parte, um estudo aprovado e iniciado entra numa fila, e um robô com papel próprio no banco pega as tarefas, reserva
-- o gasto de cada busca antes de fazê-la e grava o que voltou. O robô em si (quem chama o fornecedor) é outro card: aqui não
-- sai nenhuma busca e nada é pago. A varredura por veículo também é outro card, e as colunas dela entram com ela.
--
-- O que cria:
--   1. coleta.chamadas (o livro de gasto: um registro por busca), coleta.achados e coleta.achado_ocorrencias (as matérias).
--      Como na parte 1, NINGUÉM tem privilégio em tabela, e a RLS fica ligada e forçada, sem regra.
--   2. As colunas da fila em coleta.tarefas: posse com prazo, tentativas, contagem e desfecho.
--   3. O papel coleta_robo, sem login, que só executa 6 funções de coleta_interno: pegar, abrir_chamada, registrar_envio,
--      fechar_chamada, devolver e dividir_tarefa.
--   4. Quatro leituras da conta logada: fechamento, resultado, listar_achados e listar_tarefas.
--
-- As regras do dinheiro:
--   a. Nada pago sem OK: a busca com custo só abre ligada à aprovação da estimativa vigente. A tabela exige uma aprovação do
--      mesmo estudo.
--   b. A reserva é gravada ANTES de a busca sair, e conta no mês e na aprovação até a busca fechar com o custo real. Busca em voo
--      de estudo parado ou cancelado continua contando.
--   c. O mês e a aprovação são conferidos a cada busca, e não só no início do estudo. Se não couber, a busca não abre, o estudo
--      para e o motivo fica registrado.
--   d. Uma conta de cada vez: a trava é a linha de coleta.config. A ordem das travas é sempre config, estudo, tarefa, chamada.
--   e. Robô que sumiu sem fechar: o custo fica presumido pela reserva, porque não dá para saber se o fornecedor cobrou.
--      A página pode ser pedida de novo, até o limite de perdas, e tudo conta; a que uma resposta atrasada já leu, não.
--   f. Custo real acima da reserva vale inteiro, para o estudo, e só estimativa e OK novos, feitos depois disso, destravam.
--
-- O que muda no que a parte 1 já fazia:
--   - planejar: o estudo de 12 meses gera sempre no máximo 12 janelas mensais, comece no dia que começar;
--   - aprovar: recusa se o preço subiu depois da estimativa (preco_mudou) e se a estimativa é de antes do custo acima da reserva
--     (estimativa_antiga); aceita teto zero quando o custo máximo é zero;
--   - iniciar: estudo sem nada por buscar conclui, antes de qualquer conta;
--   - cancelar: espera a fila do dinheiro, porque mexe nas tarefas; parar continua sem esperar;
--   - sem a linha de coleta.config, o erro diz o que falta, em português.
--
-- Toda função leva search_path = pg_catalog, pg_temp, e todo nome de fora do pg_catalog vai escrito com o esquema.

-- 0. Travas de ordem -----------------------------------------------------------------------------------------------

do $$
begin
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_coleta_2: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regclass('coleta.tarefas') is null or to_regprocedure('coleta.iniciar(bigint)') is null then
    raise exception 'saas_coleta_2: aplique antes a saas_coleta_1_estudo_e_gasto';
  end if;
  -- a parte 1 aceitava um ano e um dia; a restrição nova recusaria a linha, com um erro que não diz qual é
  if exists (select 1 from coleta.estudos where janela_fim >= janela_inicio + interval '1 year') then
    raise exception 'saas_coleta_2: há estudo com período de mais de 12 meses; ajuste-o antes de aplicar';
  end if;
  if to_regclass('coleta.chamadas') is not null then
    raise exception 'saas_coleta_2: já aplicada';
  end if;
  -- sem o esquema clipping inteiro ela aplica: é o caso dos ensaios de outras frentes, que montam a cadeia sem ele. Em produção
  -- o esquema existe, e a função é conferida. Se ela faltasse, gravar matéria com link daria erro, e não resultado errado
  if to_regnamespace('clipping') is not null and to_regprocedure('clipping.url_canonica(text)') is null then
    raise exception 'saas_coleta_2: aplique antes a saas_clipping_2_gravar_por_cliente';
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname = 'coleta_robo') then
    raise exception 'saas_coleta_2: o papel coleta_robo já existe; confira de onde veio antes de aplicar';
  end if;
end $$;

comment on schema coleta is
  'Coleta de notícias (MOT-533): estudos, estimativas, aprovações, fila de tarefas, livro de gasto e achados. Nenhuma tabela tem privilégio para ninguém: tudo passa por função.';
comment on schema coleta_interno is
  'Peças internas da Coleta. Não expor na API. Só o papel coleta_robo tem usage, e só executa as funções da fila. Função nova aqui leva revoke de public.';

-- 1. O que muda nas tabelas da parte 1 ---------------------------------------------------------------------------------

alter table coleta.config
  add column prazo_da_tarefa       interval not null default '10 minutes',
  add column tentativas_max        smallint not null default 4,
  add column perdidas_max          smallint not null default 2,
  add column resposta_max          interval not null default '6 hours',
  add column guardar_resposta_crua boolean not null default false,
  add constraint config_prazo check (prazo_da_tarefa between interval '1 second' and interval '6 hours'),
  add constraint config_tentativas check (tentativas_max between 1 and 10),
  add constraint config_perdidas check (perdidas_max between 0 and 5),
  add constraint config_resposta check (resposta_max between interval '1 minute' and interval '7 days');
comment on table coleta.config is
  'Uma linha só. limite_mensal_usd: a trava do mês (mês de calendário em America/Sao_Paulo), que cobre busca, IA e custos fixos; 0 desliga tudo o que é pago. fornecedor_de_busca: o que os estudos novos usam; nulo = ainda não escolhido, e ninguém pede estudo. vazias_max: quantas vezes repetir uma página vazia antes de acreditar, o que entra no pior caso da estimativa. chamadas_esperadas_por_tarefa: a média usada no custo esperado. prazo_da_tarefa: quanto o robô segura uma tarefa sem dar sinal. tentativas_max: falhas até a tarefa encerrar como falha. perdidas_max: chamadas sem resposta toleradas por página. resposta_max: quanto esperar a resposta de um pedido já aceito pelo fornecedor por tarefa. guardar_resposta_crua: desligado por padrão. Só o dono muda, por SQL.';

alter table coleta.operacoes add column ativa boolean not null default true;
comment on column coleta.operacoes.ativa is 'Desligada: a fila não abre chamada nova desta operação, e o estudo que precisar dela para com o motivo operacao_desligada.';

-- 12 meses contados do dia do início: com a conta em dias, um estudo de um ano e um dia ganhava uma 13ª janela mensal
alter table coleta.estudos
  drop constraint estudos_janela,
  add constraint estudos_janela check (janela_fim >= janela_inicio and janela_fim < janela_inicio + interval '1 year'),
  add column estimativa_do_estouro bigint,
  add constraint estudos_estouro foreign key (id, estimativa_do_estouro) references coleta.estimativas (estudo_id, id);
comment on column coleta.estudos.estimativa_do_estouro is
  'A estimativa vigente quando um custo real passou da reserva. O OK que destrava o estudo tem de ser de uma estimativa mais nova que esta.';

-- zero só para a estimativa de custo máximo zero: é o OK de quem olhou a operação grátis que cobrou
alter table coleta.aprovacoes
  drop constraint aprovacoes_teto,
  add constraint aprovacoes_teto check (teto_usd >= 0 and teto_usd <= 1000);

alter table coleta.eventos
  add column robo text,
  add constraint eventos_robo check (length(robo) <= 60),
  drop constraint eventos_tipo,
  add constraint eventos_tipo check (tipo in ('pedido', 'estimado', 'aprovado', 'recusado', 'iniciado', 'parado', 'cancelado',
                                              'concluido', 'custo_acima_da_reserva'));
comment on table coleta.eventos is
  'A história de cada estudo, só para ler: o que aconteceu, quando, por quem ou por qual robô, e por quê. É aqui que a recusa por limite fica registrada. Só cresce.';

alter table coleta.tarefas
  add column motivo          text,
  add column modo_de_leitura text,
  add column cortada         boolean not null default false,
  add column achados         integer,
  add column falhas          smallint not null default 0,
  add column vazias          smallint not null default 0,
  add column perdidas        smallint not null default 0,
  add column entregas        integer not null default 0,
  add column nivel           smallint not null default 0,
  add column mae_id          bigint references coleta.tarefas (id),
  add column token_hash      bytea,
  add column prazo           timestamptz,
  add column robo            text,
  add column nao_antes_de    timestamptz,
  drop constraint tarefas_situacao,
  add constraint tarefas_situacao check (situacao in ('pendente', 'em_andamento', 'encerrada')),
  drop constraint tarefas_desfecho,
  add constraint tarefas_desfecho check (desfecho in ('lido', 'vazio_confirmado', 'vazio_suspeito', 'recusado', 'falhou', 'dividida', 'cancelada')),
  add constraint tarefas_segurada check ((situacao = 'em_andamento') = (token_hash is not null) and (situacao = 'em_andamento') = (prazo is not null)),
  -- falha nunca vira zero: só quem leu até o fim tem contagem, e o vazio confirmado é sempre zero
  add constraint tarefas_achados check ((achados is not null) = coalesce(desfecho in ('lido', 'vazio_confirmado'), false) and achados >= 0),
  add constraint tarefas_vazio check (desfecho is distinct from 'vazio_confirmado' or achados = 0),
  add constraint tarefas_nivel check (nivel between 0 and 3),
  add constraint tarefas_motivo check (length(motivo) <= 300 and length(modo_de_leitura) <= 40);
create index tarefas_fila on coleta.tarefas (id) where situacao <> 'encerrada';
comment on table coleta.tarefas is
  'O plano do estudo e a fila. Uma tarefa é uma pergunta ao buscador (consulta e janela, com as páginas dentro). pagina: a próxima a pedir. situacao é onde ela está na fila; desfecho é como terminou, e os desfechos não se misturam: lido, vazio_confirmado (vazio em todas as repetições), vazio_suspeito (vazio sem repetir, ou com o fornecedor dizendo que há mais páginas), recusado, falhou, dividida (as filhas cobrem a janela dela), cancelada. achados só existe para lido e vazio_confirmado. cortada: havia mais do que se leu. token_hash e prazo: o robô que segura a tarefa e até quando. nao_antes_de: a espera antes de voltar à fila.';

-- 2. O livro de gasto --------------------------------------------------------------------------------------------------

create table coleta.chamadas (
  id               bigint generated always as identity primary key,
  tarefa_id        bigint not null references coleta.tarefas (id),
  estudo_id        bigint not null references coleta.estudos (id),
  aprovacao_id     bigint,
  pagina           smallint not null,
  unidades         smallint not null default 1,
  fornecedor       text not null,
  operacao         text not null,
  mes              date not null,
  token_hash       bytea not null,
  situacao         text not null default 'aberta',
  reserva_usd      numeric(10, 6) not null,
  custo_no_envio   numeric(10, 6),
  custo_usd        numeric(10, 6),
  custo_presumido  boolean not null default false,
  id_externo       text,
  itens            integer,
  http             smallint,
  erro             text,
  tardia           boolean not null default false,
  tem_mais         boolean,
  robo             text not null,
  aberta_em        timestamptz not null default clock_timestamp(),
  enviada_em       timestamptz,
  fechada_em       timestamptz,
  resposta_crua    jsonb,
  foreign key (estudo_id, aprovacao_id) references coleta.aprovacoes (estudo_id, id),
  constraint chamadas_situacao check (situacao in ('aberta', 'enviada', 'ok', 'vazia', 'falhou', 'recusada', 'perdida')),
  constraint chamadas_fechada check ((situacao in ('aberta', 'enviada')) = (custo_usd is null) and (situacao in ('aberta', 'enviada')) = (fechada_em is null)),
  -- nada pago sem OK: chamada com reserva só existe ligada a uma aprovação
  constraint chamadas_paga_tem_ok check (reserva_usd = 0 or aprovacao_id is not null),
  constraint chamadas_reserva check (reserva_usd >= 0 and reserva_usd <= 100),
  -- o teto também barra 'NaN', que o numeric aceita e que é maior que qualquer número
  constraint chamadas_custo check (custo_usd >= 0 and custo_usd <= 100 and custo_no_envio >= 0 and custo_no_envio <= 100),
  constraint chamadas_presumido check (custo_presumido = (situacao = 'perdida')),
  constraint chamadas_enviada check (situacao <> 'enviada' or id_externo is not null),
  constraint chamadas_mes check (extract(day from mes) = 1),
  constraint chamadas_unidades check (unidades between 1 and 50),
  constraint chamadas_textos check (length(id_externo) between 1 and 200 and length(erro) <= 300 and http between 100 and 599)
);
-- por página, só uma chamada em voo: a mesma pergunta não é paga duas vezes por robôs ao mesmo tempo
create unique index chamadas_uma_em_voo on coleta.chamadas (tarefa_id, pagina) where situacao in ('aberta', 'enviada');
create unique index chamadas_id_externo on coleta.chamadas (fornecedor, id_externo) where id_externo is not null;
create index chamadas_mes on coleta.chamadas (mes);
create index chamadas_aprovacao on coleta.chamadas (aprovacao_id) where aprovacao_id is not null;
create index chamadas_tarefa on coleta.chamadas (tarefa_id, pagina);
comment on table coleta.chamadas is
  'O livro de gasto e o diário de cada pedido a fornecedor. Nasce aberta, com a reserva, ANTES de o pedido sair. Fecha com o custo real: ok, vazia (respondeu certo e sem nada: suspeita até repetir), falhou, recusada. perdida = o robô que abriu sumiu sem fechar: o custo fica presumido pela reserva, ou pelo que o fornecedor disse no envio, se for maior. tem_mais: a resposta dizia haver outra página. enviada = o fornecedor por tarefa já devolveu o id (id_externo), e a resposta pode ser buscada depois sem pagar de novo. mes: o mês em São Paulo em que a reserva foi feita.';

-- 3. As matérias -------------------------------------------------------------------------------------------------------

-- O endereço de um buscador (Google, Google Notícias, Bing) nunca é o link da matéria: é redirecionamento ou página de busca.
-- Usuário na frente do site e ponto no fim dele levam ao mesmo lugar.
create function coleta_interno.link_de_buscador(p text) returns boolean language sql immutable set search_path = pg_catalog, pg_temp as $$
  select coalesce(p ~* '^https?://([^/?#]*@)?([a-z0-9-]+\.)*(google\.[a-z]{2,3}(\.[a-z]{2})?|bing\.com|googleusercontent\.com)\.?(:[0-9]+)?([/?#]|$)', false);
$$;

create table coleta.achados (
  id                bigint generated always as identity primary key,
  estudo_id         bigint not null references coleta.estudos (id),
  veiculo           text not null,
  titulo            text not null,
  publicado_em      date,
  data_texto        text,
  url               text,
  url_canonica      text,
  impressao         bytea not null,
  resumo            text,
  conferida_a_mao   boolean not null default false,
  -- a busca devolveu matéria com data fora do período do estudo: fica guardada, e não entra na contagem
  fora_da_janela    boolean not null default false,
  primeira_chamada  bigint not null references coleta.chamadas (id),
  visto_em          timestamptz not null default clock_timestamp(),
  constraint achados_veiculo check (length(veiculo) between 1 and 200),
  constraint achados_titulo check (length(titulo) between 1 and 1000),
  constraint achados_data_texto check (length(data_texto) <= 100),
  -- sem link é permitido ("link a completar"); com o endereço do buscador no lugar do link, nunca
  constraint achados_url check ((url is null) = (url_canonica is null) and url ~ '^https?://[^\s/?#]+' and octet_length(url) <= 2000
                                and not coleta_interno.link_de_buscador(url)),
  -- só título, veículo, data, link e resumo próprio: o tamanho barra texto integral
  constraint achados_resumo check (length(resumo) <= 600)
);
create unique index achados_por_link on coleta.achados (estudo_id, url_canonica) where url_canonica is not null;
create unique index achados_sem_link on coleta.achados (estudo_id, impressao, publicado_em) nulls not distinct where url_canonica is null;
comment on table coleta.achados is
  'Matéria achada num estudo: só título, veículo, data, link e resumo próprio. Pode nascer sem link (o buscador cifra o endereço em boa parte dos resultados) e recebê-lo depois. impressao: o sha256 do veículo e do título limpos, que identifica a matéria enquanto ela não tem link; com o mesmo título e datas conhecidas e diferentes, são duas. Uma matéria sem link e sem conferência à mão não conta no relatório.';

create table coleta.achado_ocorrencias (
  achado_id   bigint not null references coleta.achados (id),
  chamada_id  bigint not null references coleta.chamadas (id),
  posicao     smallint not null,
  impressao   bytea not null,
  primary key (achado_id, chamada_id, posicao)
);
create index achado_ocorrencias_chamada on coleta.achado_ocorrencias (chamada_id);
create index achado_ocorrencias_impressao on coleta.achado_ocorrencias (impressao);
comment on table coleta.achado_ocorrencias is
  'Cada vez que uma matéria apareceu numa resposta. Liga a matéria à chamada, e por ela à consulta e à marca: a mesma matéria pode aparecer para mais de uma marca. impressao: a do título com que ela veio nesta resposta, porque a mesma matéria pode vir com mais de um.';

do $$
declare t text;
begin
  foreach t in array array['chamadas', 'achados', 'achado_ocorrencias'] loop
    execute format('revoke all on table coleta.%I from public, anon, authenticated, service_role', t);
    execute format('alter table coleta.%I enable row level security', t);
    execute format('alter table coleta.%I force row level security', t);
  end loop;
  for t in select c.relname from pg_catalog.pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'S' loop
    execute format('revoke all on sequence coleta.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- 4. Peças internas ----------------------------------------------------------------------------------------------------

create function coleta_interno.ler_config() returns coleta.config language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare cfg coleta.config;
begin
  select * into cfg from coleta.config;
  if not found then
    raise exception 'coleta: falta a linha de coleta.config, com o limite do mês; o dono do banco precisa repor' using errcode = 'P0002';
  end if;
  return cfg;
end $$;

-- A fila do dinheiro: quem tem esta linha faz a conta sozinho, e o próximo já enxerga o resultado.
create function coleta_interno.travar_config() returns coleta.config language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
begin
  perform 1 from coleta.config for update;
  return coleta_interno.ler_config();
end $$;

create function coleta_interno.h(p uuid) returns bytea language sql immutable set search_path = pg_catalog, pg_temp as $$
  select sha256(uuid_send(p));
$$;

-- Texto para comparar: sem acento, em minúsculas, e tudo o que não é letra nem número vira um espaço.
create function coleta_interno.texto_limpo(t text) returns text language sql immutable set search_path = pg_catalog, pg_temp as $$
  select btrim(regexp_replace(lower(regexp_replace(normalize(coalesce(t, ''), NFKD), '[\u0300-\u036f\u00ad\u200b-\u200f\u2060\ufeff]', '', 'g')),
                              '[^[:alnum:]]+', ' ', 'g'));
$$;

create function coleta_interno.impressao(p_veiculo text, p_titulo text) returns bytea language sql immutable set search_path = pg_catalog, pg_temp as $$
  select sha256(convert_to(coleta_interno.texto_limpo(p_veiculo) || '|' || coleta_interno.texto_limpo(p_titulo), 'UTF8'));
$$;

-- Uma data AAAA-MM-DD; o que não for data de verdade (30 de fevereiro, ano zero) vira nulo.
create function coleta_interno.data_ou_nula(p text) returns date language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  if p is null or p !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
  return p::date;
exception when others then return null;
end $$;

-- A forma canônica do endereço; o que a clipping.url_canonica recusa (site que começa com acento, espaço no meio) vira nulo, e a matéria
-- entra como link a completar: um endereço torto não pode impedir de gravar uma resposta que já foi paga.
create function coleta_interno.canonica_ou_nula(p text) returns text language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
declare v text;
begin
  if p is null then return null; end if;
  v := clipping.url_canonica(p);
  -- acima disso o índice achados_por_link recusaria a linha, e com ela a resposta inteira
  return case when octet_length(v) <= 2000 then v end;
exception when data_exception then return null;
end $$;

-- Duas linhas eram a mesma matéria: uma tinha o link, a outra chegou sem ele e com outro título. Fica a que tem o link, com o que só a
-- outra sabia, e a contagem das tarefas já lidas acompanha. Quem chama já travou o estudo.
create function coleta_interno.juntar(p_fica bigint, p_sai bigint) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare s coleta.achados;
begin
  update coleta.achado_ocorrencias set achado_id = p_fica where achado_id = p_sai;
  delete from coleta.achados where id = p_sai returning * into s;
  update coleta.achados h
     set publicado_em = coalesce(h.publicado_em, s.publicado_em), data_texto = coalesce(h.data_texto, s.data_texto),
         fora_da_janela = case when h.publicado_em is null then s.fora_da_janela else h.fora_da_janela end,
         resumo = coalesce(h.resumo, s.resumo), conferida_a_mao = h.conferida_a_mao or s.conferida_a_mao,
         primeira_chamada = least(h.primeira_chamada, s.primeira_chamada), visto_em = least(h.visto_em, s.visto_em)
   where h.id = p_fica;
  update coleta.tarefas t
     set achados = (select count(distinct o.achado_id) from coleta.achado_ocorrencias o join coleta.chamadas c on c.id = o.chamada_id where c.tarefa_id = t.id)
   where t.achados is not null
     and t.id in (select c.tarefa_id from coleta.achado_ocorrencias o join coleta.chamadas c on c.id = o.chamada_id where o.achado_id = p_fica);
end $$;

-- O robô só chama as funções da fila: a sessão dele não tem por que criar objeto.
create function coleta_interno.exigir_sessao_limpa() returns void language plpgsql stable set search_path = pg_catalog, pg_temp as $$
begin
  if pg_my_temp_schema() <> 0 then
    raise exception 'coleta: sessão com objetos temporários não é aceita' using errcode = '42501';
  end if;
end $$;

-- O que conta no limite: o custo real das fechadas; das abertas, a reserva ou o que o fornecedor já disse que cobrou, o maior.
create or replace function coleta_interno.gasto_do_mes(p_mes date) returns numeric language sql stable set search_path = pg_catalog, pg_temp as $$
  select coalesce((select sum(coalesce(c.custo_usd, greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0))))
                     from coleta.chamadas c where c.mes = p_mes), 0)
       + coalesce((select sum(g.usd) from coleta.gastos_fixos g where g.mes = p_mes), 0);
$$;

create or replace function coleta_interno.gasto_da_aprovacao(p_aprovacao bigint) returns numeric language sql stable set search_path = pg_catalog, pg_temp as $$
  select coalesce(sum(coalesce(c.custo_usd, greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0)))), 0)
    from coleta.chamadas c where c.aprovacao_id = p_aprovacao;
$$;

-- O preço de alguma operação que o estudo ainda vai usar subiu depois da estimativa? Preço que cai não atrapalha.
create function coleta_interno.preco_subiu(p_estudo bigint, p_estimativa bigint) returns boolean language sql stable set search_path = pg_catalog, pg_temp as $$
  select exists (
    select 1 from coleta.tarefas t join coleta.operacoes o on o.fornecedor = t.fornecedor and o.operacao = t.operacao
     where t.estudo_id = p_estudo and t.situacao <> 'encerrada'
       and o.reserva_usd > coalesce((select (s.precos ->> (t.fornecedor || '/' || t.operacao))::numeric
                                       from coleta.estimativas s where s.id = p_estimativa), -1));
$$;

drop function coleta_interno.registrar(bigint, text, jsonb);
-- A sessão é do robô? O robô entra com o papel coleta_robo e consegue escrever o que quiser em request.jwt.claims:
-- por isso evento gravado numa sessão dele nunca leva o nome de uma conta.
create function coleta_interno.e_robo() returns boolean language sql stable set search_path = pg_catalog, pg_temp as $$
  select session_user = 'coleta_robo' or coalesce(current_setting('role', true), '') = 'coleta_robo';
$$;

create function coleta_interno.registrar(p_estudo bigint, p_tipo text, p_detalhe jsonb default '{}', p_robo text default null) returns void
language sql volatile set search_path = pg_catalog, pg_temp as $$
  insert into coleta.eventos (estudo_id, tipo, detalhe, por, por_email, robo)
  select p_estudo, p_tipo, coalesce(p_detalhe, '{}'), case when not coleta_interno.e_robo() then auth.uid() end,
         case when not coleta_interno.e_robo() then (select lower(u.email) from auth.users u where u.id = auth.uid()) end,
         case when coleta_interno.e_robo() then coalesce(p_robo, 'robo') else p_robo end;
$$;

create function coleta_interno.parar(p_estudo bigint, p_motivo text, p_detalhe jsonb, p_robo text default null) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
begin
  update coleta.estudos set situacao = 'parado', parada_motivo = p_motivo, parada_detalhe = p_detalhe, atualizado_em = clock_timestamp()
   where id = p_estudo and situacao in ('aprovado', 'rodando');
  if found then
    perform coleta_interno.registrar(p_estudo, 'parado', jsonb_build_object('motivo', p_motivo) || coalesce(p_detalhe, '{}'), p_robo);
  end if;
end $$;

-- O custo real passou da reserva: o estudo para (se estava rodando) e só volta com estimativa e aprovação novas, feitas daqui
-- em diante. A estimativa vigente fica anotada: ela pode ter sido feita antes desta conta chegar.
create function coleta_interno.custo_estourou(p_estudo bigint, p_detalhe jsonb, p_robo text) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
begin
  update coleta.estudos set exige_ok_novo = true, estimativa_do_estouro = estimativa_id where id = p_estudo;
  perform coleta_interno.registrar(p_estudo, 'custo_acima_da_reserva', p_detalhe, p_robo);
  perform coleta_interno.parar(p_estudo, 'custo_acima_da_reserva', p_detalhe, p_robo);
end $$;

-- A soma que tem de fechar: toda tarefa termina num desfecho, e só num.
create function coleta_interno.fechamento(p_estudo bigint) returns jsonb language sql stable set search_path = pg_catalog, pg_temp as $$
  with n as (
    select count(*) as total,
           count(*) filter (where desfecho = 'lido') as lidos,
           count(*) filter (where desfecho = 'vazio_confirmado') as vazios_confirmados,
           count(*) filter (where desfecho = 'vazio_suspeito') as vazios_suspeitos,
           count(*) filter (where desfecho = 'recusado') as recusados,
           count(*) filter (where desfecho = 'falhou') as falhos,
           count(*) filter (where desfecho = 'dividida') as divididas,
           count(*) filter (where desfecho = 'cancelada') as canceladas,
           count(*) filter (where situacao <> 'encerrada') as pendentes,
           count(*) filter (where desfecho = 'lido' and cortada) as lidos_cortados
      from coleta.tarefas where estudo_id = p_estudo),
  s as (select n.*, n.lidos + n.vazios_confirmados + n.vazios_suspeitos + n.recusados + n.falhos + n.divididas + n.canceladas as soma from n)
  select to_jsonb(s) || jsonb_build_object('fecha', s.pendentes = 0 and s.soma = s.total) from s;
$$;

-- Conclui o estudo que não tem mais tarefa aberta. Devolve falso se ainda tem. Quem chama já segura a linha do estudo.
create function coleta_interno.concluir(p_estudo bigint) returns boolean
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v_fecha jsonb;
begin
  if exists (select 1 from coleta.tarefas t where t.estudo_id = p_estudo and t.situacao <> 'encerrada') then return false; end if;
  v_fecha := coleta_interno.fechamento(p_estudo);
  if not (v_fecha ->> 'fecha')::boolean then
    raise exception 'coleta: a soma do estudo % não fecha: %', p_estudo, v_fecha using errcode = '55000';
  end if;
  update coleta.estudos set situacao = 'concluido', parada_motivo = null, parada_detalhe = null, atualizado_em = clock_timestamp()
   where id = p_estudo and situacao in ('estimado', 'aprovado', 'rodando', 'parado');
  if found then perform coleta_interno.registrar(p_estudo, 'concluido', v_fecha); end if;
  return true;
end $$;

-- Encerra uma tarefa com o desfecho dado e, se era a última, conclui o estudo. Quem chama já segura a linha do estudo.
create function coleta_interno.encerrar(p_tarefa bigint, p_desfecho text, p_motivo text default null, p_modo text default null,
  p_cortada boolean default false) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v_estudo bigint; v_achados integer;
begin
  if p_desfecho in ('lido', 'vazio_confirmado') then
    select count(distinct o.achado_id) into v_achados
      from coleta.achado_ocorrencias o join coleta.chamadas c on c.id = o.chamada_id where c.tarefa_id = p_tarefa;
  end if;
  update coleta.tarefas
     set situacao = 'encerrada', desfecho = p_desfecho, motivo = left(p_motivo, 300), modo_de_leitura = left(p_modo, 40),
         cortada = p_cortada, achados = v_achados, token_hash = null, prazo = null, encerrada_em = clock_timestamp()
   where id = p_tarefa and situacao <> 'encerrada'
   returning estudo_id into v_estudo;
  if v_estudo is not null then perform coleta_interno.concluir(v_estudo); end if;
end $$;

-- 5. Planejar, aprovar, iniciar, parar e cancelar: os corpos novos --------------------------------------------------------

create or replace function coleta.planejar(p_estudo bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; v_est bigint; v_tarefas integer; v_pagas integer; v_chamadas integer;
  v_esperado numeric; v_maximo numeric; v_precos jsonb;
begin
  perform coleta_interno.exigir(2);
  perform coleta_interno.exigir_isolamento();
  cfg := coleta_interno.travar_config();
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  if e.situacao not in ('rascunho', 'estimado', 'parado') then
    raise exception 'coleta: estudo % está %, não dá para planejar', p_estudo, e.situacao using errcode = '55000';
  end if;

  -- cada janela mensal é contada do início do estudo (início + n meses), e não da janela anterior: começando no dia 31, a conta
  -- em cadeia recuava para o dia 28 e sobrava uma 13ª. A consulta que já tem tarefa não ganha outra.
  insert into coleta.tarefas (estudo_id, chave, fornecedor, operacao, consulta_id, parametros, paginas_max)
  select e.id, format('c%s|%s|%s', q.id, j.de, j.ate), e.fornecedor, 'busca_' || q.busca, q.id,
         jsonb_build_object('de', j.de, 'ate', j.ate), q.paginas_max
    from coleta.estudo_consultas q
    cross join lateral (
      select (e.janela_inicio + n * interval '1 month')::date as de,
             least((e.janela_inicio + (n + 1) * interval '1 month')::date - 1, e.janela_fim) as ate
        from generate_series(0, 11) n
       where q.janelas = 'mensal' and e.janela_inicio + n * interval '1 month' <= e.janela_fim
      union all
      select e.janela_inicio, e.janela_fim where q.janelas = 'unica') j
   where q.estudo_id = e.id and not exists (select 1 from coleta.tarefas t where t.consulta_id = q.id)
   order by q.id, j.de;  -- a fila anda pelo id: na ordem em que o estudo foi pedido, e não na que o banco escolher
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

create or replace function coleta.aprovar(p_estudo bigint, p_estimativa bigint, p_teto_usd numeric) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; s coleta.estimativas; v_gasto numeric; v_comp numeric; v_id bigint; v_uid uuid := auth.uid();
  v_motivo text; v_detalhe jsonb;
begin
  perform coleta_interno.exigir(3);
  perform coleta_interno.exigir_isolamento();
  -- a fila do dinheiro: uma conta de cada vez, para cada aprovação enxergar a anterior
  cfg := coleta_interno.travar_config();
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
  -- teto zero só quando o custo máximo é zero
  if p_teto_usd is null or not (p_teto_usd <= s.custo_maximo_usd and (p_teto_usd > 0 or p_teto_usd = 0 and s.custo_maximo_usd = 0)) then
    raise exception 'coleta: o teto tem de ser maior que zero e de no máximo % (zero, só se este for o custo máximo)', s.custo_maximo_usd using errcode = '22023';
  end if;
  if exists (select 1 from coleta.aprovacoes a where a.estimativa_id = p_estimativa) then
    raise exception 'coleta: a estimativa % já foi aprovada', p_estimativa using errcode = '55000';
  end if;
  v_gasto := coleta_interno.gasto_do_mes(coleta_interno.mes_de(clock_timestamp()));
  v_comp := coleta_interno.comprometido(e.id);
  if e.exige_ok_novo and p_estimativa <= e.estimativa_do_estouro then
    -- a estimativa foi feita antes de o custo real passar da reserva: quem aprovasse agora não estaria vendo isso
    v_motivo := 'estimativa_antiga';
    v_detalhe := jsonb_build_object('estimativa', p_estimativa, 'por', 'custo_acima_da_reserva');
  elsif coleta_interno.preco_subiu(e.id, p_estimativa) then
    v_motivo := 'preco_mudou';
    v_detalhe := jsonb_build_object('estimativa', p_estimativa);
  elsif v_gasto + v_comp + p_teto_usd > cfg.limite_mensal_usd then
    v_motivo := 'limite_mensal';
    v_detalhe := jsonb_build_object('limite_usd', cfg.limite_mensal_usd, 'gasto_do_mes_usd', v_gasto, 'comprometido_usd', v_comp,
                                    'teto_pedido_usd', p_teto_usd);
  end if;
  if v_motivo is not null then
    perform coleta_interno.registrar(e.id, 'recusado', jsonb_build_object('motivo', v_motivo) || v_detalhe);
    return jsonb_build_object('ok', false, 'motivo', v_motivo) || v_detalhe;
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
  'Só aprovador. Registra o OK do gasto para o estudo, a estimativa vigente e o teto em US$. Recusa, registra o motivo em coleta.eventos e devolve ok = false quando: o gasto do mês, mais o que os outros estudos aprovados ainda podem gastar, mais este teto passa do limite (limite_mensal); o preço subiu depois da estimativa (preco_mudou); ou a estimativa é de antes de um custo real acima da reserva (estimativa_antiga). Nos dois últimos, planejar de novo. Teto zero só vale quando o custo máximo é zero.';

create or replace function coleta.iniciar(p_estudo bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare cfg coleta.config; e coleta.estudos; s coleta.estimativas; a coleta.aprovacoes; v_gasto numeric; v_comp numeric; v_resta numeric;
  v_motivo text; v_detalhe jsonb := '{}';
begin
  perform coleta_interno.exigir(2);
  perform coleta_interno.exigir_isolamento();
  cfg := coleta_interno.travar_config();
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  if e.situacao not in ('estimado', 'aprovado', 'parado') then
    raise exception 'coleta: estudo % está %, não dá para iniciar', p_estudo, e.situacao using errcode = '55000';
  end if;
  -- sem nada por buscar não há gasto a conferir: conclui, mesmo que o estudo tenha parado por dinheiro
  if coleta_interno.concluir(e.id) then
    return jsonb_build_object('ok', true, 'concluido', true);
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
  elsif coleta_interno.preco_subiu(e.id, e.estimativa_id) then
    -- vale para o estudo de custo zero e para o aprovado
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
  -- parado, ninguém foi buscar a resposta dos pedidos já enviados: o prazo deles recomeça, para o robô retomá-los pelo id
  update coleta.chamadas set enviada_em = clock_timestamp() where estudo_id = e.id and situacao = 'enviada' and e.situacao = 'parado';
  update coleta.estudos set situacao = 'rodando', parada_motivo = null, parada_detalhe = null, atualizado_em = clock_timestamp() where id = e.id;
  perform coleta_interno.registrar(e.id, 'iniciado', jsonb_build_object('estimativa', e.estimativa_id));
  return jsonb_build_object('ok', true);
end $$;
comment on function coleta.iniciar(bigint) is
  'Põe o estudo na fila, ou retoma o que parou. Estudo com custo só roda com a aprovação da estimativa vigente e se ainda couber no mês, e nenhum roda se o preço subiu depois da estimativa (preco_mudou: planejar de novo; o aprovado, parar antes); senão recusa, registra o motivo e devolve ok = false. Estudo sem nada por buscar conclui (concluido = true).';

create or replace function coleta.parar(p_estudo bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(2);
  -- sem a trava da config, de propósito: parar só mexe na linha do estudo, e não pode esperar a fila do dinheiro
  perform 1 from coleta.estudos where id = p_estudo for update;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  perform coleta_interno.parar(p_estudo, 'pedido', '{}');
end $$;
comment on function coleta.parar(bigint) is
  'Para um estudo aprovado ou rodando; em outra situação não muda nada. Qualquer solicitante para o estudo de qualquer pessoa: é o freio de emergência, e iniciar retoma. A busca que já saiu ainda fecha e conta no mês; nenhuma nova abre.';

create or replace function coleta.cancelar(p_estudo bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set lock_timeout = '10s' as $$
declare e coleta.estudos;
begin
  perform coleta_interno.exigir(2);
  -- cancelar mexe nas tarefas, como a fila: passa pela mesma trava, para as duas não se cruzarem
  perform coleta_interno.travar_config();
  select * into e from coleta.estudos where id = p_estudo for update;
  if not found or e.situacao in ('concluido', 'cancelado') then
    raise exception 'coleta: estudo % inexistente ou já encerrado', p_estudo using errcode = '55000';
  end if;
  -- cancelar não tem volta: só quem pediu o estudo ou o aprovador
  if e.pedido_por is distinct from auth.uid() and coleta.nivel_de_acesso() < 3 then
    raise exception 'coleta: só quem pediu o estudo % ou o aprovador pode cancelar', p_estudo using errcode = '42501';
  end if;
  update coleta.tarefas set situacao = 'encerrada', desfecho = 'cancelada', token_hash = null, prazo = null, encerrada_em = clock_timestamp()
   where estudo_id = p_estudo and situacao <> 'encerrada';
  update coleta.estudos set situacao = 'cancelado', parada_motivo = null, parada_detalhe = null, atualizado_em = clock_timestamp() where id = p_estudo;
  perform coleta_interno.registrar(p_estudo, 'cancelado');
end $$;
comment on function coleta.cancelar(bigint) is
  'Encerra o estudo de vez, com as tarefas dele. Só quem pediu o estudo (enquanto for solicitante) ou o aprovador. O teto dele deixa de contar no mês; a busca que já saiu continua contando, pela reserva e depois pelo custo real.';

-- 6. As leituras da conta logada ------------------------------------------------------------------------------------------

create or replace function coleta.gasto_do_mes() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare v_mes date := coleta_interno.mes_de(clock_timestamp());
begin
  perform coleta_interno.exigir(1);
  return jsonb_build_object('mes', v_mes, 'limite_usd', (select c.limite_mensal_usd from coleta.config c),
    'gasto_usd', coleta_interno.gasto_do_mes(v_mes),
    'em_voo_usd', (select coalesce(sum(greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0))), 0) from coleta.chamadas c where c.mes = v_mes and c.custo_usd is null),
    'presumido_usd', (select coalesce(sum(c.custo_usd), 0) from coleta.chamadas c where c.mes = v_mes and c.custo_presumido),
    'fixos_usd', (select coalesce(sum(g.usd), 0) from coleta.gastos_fixos g where g.mes = v_mes),
    'comprometido_usd', coleta_interno.comprometido(null));
end $$;
comment on function coleta.gasto_do_mes() is
  'O gasto do mês à vista: o limite; o gasto (custo real, mais as reservas em voo, mais os fixos); quanto dele está em voo, quanto é presumido (busca sem resposta) e quanto é fixo; e quanto os estudos aprovados ainda podem gastar.';

drop function coleta.listar_eventos(bigint);
create function coleta.listar_eventos(p_estudo bigint) returns table (quando timestamptz, tipo text, detalhe jsonb, por_email text, robo text)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query select v.quando, v.tipo, v.detalhe, v.por_email, v.robo from coleta.eventos v where v.estudo_id = p_estudo order by v.id;
end $$;
comment on function coleta.listar_eventos(bigint) is
  'A história do estudo, em ordem, com a pessoa (por_email) ou o robô de cada passo. O evento estimado traz a conta inteira, o recusado e o parado trazem o motivo com os números, e o concluido traz a soma dos desfechos.';

create function coleta.fechamento(p_estudo bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  if not exists (select 1 from coleta.estudos e where e.id = p_estudo) then
    raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023';
  end if;
  return coleta_interno.fechamento(p_estudo);
end $$;
comment on function coleta.fechamento(bigint) is
  'Quantas tarefas em cada desfecho, quantas pendentes, a soma e se ela fecha com o total.';

-- Por marca. materias só vem preenchida quando toda tarefa da marca terminou lida ou vazia confirmada: falha, vazio suspeito,
-- recusa ou tarefa pendente deixam materias nula, e a contagem do que já chegou vai em materias_parciais.
create function coleta.resultado(p_estudo bigint) returns table (marca_ordem smallint, marca text, materias bigint, materias_parciais bigint,
  sem_link bigint, completo boolean, tarefas bigint, lidas bigint, falhas bigint, suspeitas bigint, recusadas bigint, pendentes bigint,
  cortadas bigint, fora_da_janela bigint)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  if not exists (select 1 from coleta.estudos e where e.id = p_estudo) then
    raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023';
  end if;
  return query
  with t as (
    select q.marca_ordem as ordem, x.id, x.situacao, x.desfecho, x.cortada
      from coleta.tarefas x join coleta.estudo_consultas q on q.id = x.consulta_id
     where x.estudo_id = p_estudo and x.desfecho is distinct from 'dividida'),
  a as (
    select t.ordem, count(distinct o.achado_id) filter (where not h.fora_da_janela) as n,
           count(distinct o.achado_id) filter (where h.url is null and not h.conferida_a_mao and not h.fora_da_janela) as sem_link,
           count(distinct o.achado_id) filter (where h.fora_da_janela) as fora
      from t join coleta.chamadas c on c.tarefa_id = t.id join coleta.achado_ocorrencias o on o.chamada_id = c.id
      join coleta.achados h on h.id = o.achado_id
     group by t.ordem),
  n as (
    select t.ordem, count(*) as tarefas,
           count(*) filter (where t.desfecho in ('lido', 'vazio_confirmado')) as lidas,
           count(*) filter (where t.desfecho = 'falhou') as falhas,
           count(*) filter (where t.desfecho = 'vazio_suspeito') as suspeitas,
           count(*) filter (where t.desfecho = 'recusado') as recusadas,
           count(*) filter (where t.situacao <> 'encerrada') as pendentes,
           count(*) filter (where t.cortada) as cortadas
      from t group by t.ordem)
  select m.ordem, m.nome,
         case when coalesce(n.tarefas, 0) > 0 and n.lidas = n.tarefas and n.cortadas = 0 then coalesce(a.n, 0) end,
         coalesce(a.n, 0), coalesce(a.sem_link, 0),
         coalesce(n.tarefas, 0) > 0 and n.lidas = n.tarefas and n.cortadas = 0,
         coalesce(n.tarefas, 0), coalesce(n.lidas, 0), coalesce(n.falhas, 0), coalesce(n.suspeitas, 0), coalesce(n.recusadas, 0),
         coalesce(n.pendentes, 0), coalesce(n.cortadas, 0), coalesce(a.fora, 0)
    from coleta.estudo_marcas m left join n on n.ordem = m.ordem left join a on a.ordem = m.ordem
   where m.estudo_id = p_estudo order by m.ordem;
end $$;
comment on function coleta.resultado(bigint) is
  'O resultado por marca. materias só vem preenchida quando todas as tarefas da marca terminaram lidas ou vazias confirmadas; com falha, vazio suspeito, recusa ou tarefa pendente ela vem nula, e materias_parciais traz o que já chegou. Falha nunca aparece como zero. sem_link: matérias que ainda não podem contar no relatório.';

create function coleta.listar_achados(p_estudo bigint) returns table (id bigint, veiculo text, titulo text, publicado_em date, data_texto text,
  url text, resumo text, conferida_a_mao boolean, marcas smallint[])
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query
  select h.id, h.veiculo, h.titulo, h.publicado_em, h.data_texto, h.url, h.resumo, h.conferida_a_mao,
         array(select distinct q.marca_ordem from coleta.achado_ocorrencias o join coleta.chamadas c on c.id = o.chamada_id
                 join coleta.tarefas x on x.id = c.tarefa_id join coleta.estudo_consultas q on q.id = x.consulta_id
                where o.achado_id = h.id order by 1)
    from coleta.achados h where h.estudo_id = p_estudo order by h.id;
end $$;
comment on function coleta.listar_achados(bigint) is
  'As matérias do estudo, com as marcas em que cada uma apareceu. Sem url = link a completar. Traz também o que uma tarefa leu antes de ser dividida, que o resultado não conta: lá contam as filhas.';

create function coleta.listar_tarefas(p_estudo bigint) returns table (id bigint, marca_ordem smallint, termo text, busca text,
  de date, ate date, situacao text, desfecho text, motivo text, pagina smallint, paginas_max smallint,
  achados integer, cortada boolean, falhas smallint, entregas integer, chamadas bigint, custo_usd numeric)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query
  select t.id, q.marca_ordem, q.termo, q.busca, coleta_interno.data_ou_nula(t.parametros ->> 'de'),
         coleta_interno.data_ou_nula(t.parametros ->> 'ate'), t.situacao, t.desfecho, t.motivo, t.pagina, t.paginas_max,
         t.achados, t.cortada, t.falhas, t.entregas,
         (select count(*) from coleta.chamadas c where c.tarefa_id = t.id),
         (select coalesce(sum(coalesce(c.custo_usd, greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0)))), 0)
            from coleta.chamadas c where c.tarefa_id = t.id)
    from coleta.tarefas t join coleta.estudo_consultas q on q.id = t.consulta_id
   where t.estudo_id = p_estudo order by t.id;
end $$;
comment on function coleta.listar_tarefas(bigint) is
  'Cada tarefa do estudo, com o desfecho e o motivo: é aqui que se vê qual busca falhou ou foi recusada, e por quê.';

-- 7. As funções do robô ----------------------------------------------------------------------------------------------------

-- O robô trabalha assim, com cada passo na sua transação: pegar uma tarefa; abrir_chamada; só depois de confirmada, chamar o
-- fornecedor; fechar_chamada com o que voltou. Enquanto o efeito for 'continua' ou 'repetir', abrir a próxima na mesma tarefa.
-- Com fornecedor por tarefa, registrar_envio entre a abertura e o fechamento, e devolver enquanto a resposta não fica pronta.

create function coleta_interno.pegar(p_robo text, p_quantas integer default 1) returns setof jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_prazo interval; v_agora timestamptz; r record; v_token uuid; n integer := 0;
begin
  perform coleta_interno.exigir_sessao_limpa();
  if p_robo is null or p_robo !~ '^[a-z0-9][a-z0-9._-]{0,59}$' or p_quantas is null or p_quantas not between 1 and 50 then
    raise exception 'coleta: pedido do robô fora do formato' using errcode = '22023';
  end if;
  perform coleta_interno.exigir_isolamento();
  -- pela mesma fila do dinheiro: entregar e cancelar mexem em várias tarefas, e em ordem trocada uma travaria a outra
  v_prazo := (coleta_interno.travar_config()).prazo_da_tarefa;
  v_agora := clock_timestamp();
  for r in
    select t.id from coleta.tarefas t join coleta.estudos e on e.id = t.estudo_id
     where e.situacao = 'rodando'
       and (t.situacao = 'pendente' or (t.situacao = 'em_andamento' and t.prazo < v_agora))
       and coalesce(t.nao_antes_de, v_agora) <= v_agora
     order by t.id
  loop
    exit when n >= p_quantas;
    v_token := gen_random_uuid();
    update coleta.tarefas t
       set situacao = 'em_andamento', token_hash = coleta_interno.h(v_token), prazo = v_agora + v_prazo, robo = p_robo, entregas = t.entregas + 1
     where t.id = r.id
       -- reconfere na hora de gravar: entre a leitura da fila e esta linha, um robô atrasado pode ter fechado a tarefa, ou a devolvido com espera
       and (t.situacao = 'pendente' or (t.situacao = 'em_andamento' and t.prazo < v_agora))
       and coalesce(t.nao_antes_de, v_agora) <= v_agora;
    if found then
      n := n + 1;
      return query
      select jsonb_build_object('tarefa', t.id, 'token', v_token, 'fornecedor', t.fornecedor, 'operacao', t.operacao,
               'modo', o.modo, 'pagina', t.pagina, 'paginas_max', t.paginas_max, 'parametros', t.parametros, 'nivel', t.nivel,
               'termo', q.termo, 'busca', q.busca, 'excluir', q.excluir,
               'marcas', (select jsonb_agg(m.nome order by m.ordem) from coleta.estudo_marcas m where m.estudo_id = t.estudo_id),
               'prazo', t.prazo)
        from coleta.tarefas t join coleta.operacoes o on o.fornecedor = t.fornecedor and o.operacao = t.operacao
        join coleta.estudo_consultas q on q.id = t.consulta_id
       where t.id = r.id;
    end if;
  end loop;
end $$;
comment on function coleta_interno.pegar(text, integer) is
  'Entrega até p_quantas tarefas (1 a 50) de estudos rodando a este robô, cada uma com um token e um prazo. A tarefa cujo prazo venceu volta a sair, com token novo. O token só aparece aqui: a tabela guarda o hash.';

create function coleta_interno.soltar(p_tarefa bigint) returns void
language sql volatile set search_path = pg_catalog, pg_temp as $$
  update coleta.tarefas set situacao = 'pendente', token_hash = null, prazo = null, nao_antes_de = null
   where id = p_tarefa and situacao = 'em_andamento';
$$;

-- Alguma resposta da tarefa disse que há mais páginas, e a página seguinte à dela não foi lida? Então a leitura não chegou ao fim.
-- Conta toda resposta, na ordem em que chegar, também a atrasada: decidir só pela última deixaria sair como completo o que não é.
-- Uma página vazia só cobre a página em que começa (a tarefa chegou até ela e a repetiu), e o que ela diz não vale mais depois que
-- outra resposta trouxe a mesma página com matérias.
create function coleta_interno.falta_pagina(p_tarefa bigint) returns boolean
language sql stable set search_path = pg_catalog, pg_temp as $$
  select exists (
    select 1 from coleta.chamadas y
     where y.tarefa_id = p_tarefa and y.tem_mais
       and (y.situacao = 'ok'
            or y.situacao = 'vazia' and not exists (select 1 from coleta.chamadas w where w.tarefa_id = p_tarefa and w.situacao = 'ok'
                                                       and y.pagina between w.pagina and w.pagina + w.unidades - 1))
       and not exists (select 1 from coleta.chamadas z where z.tarefa_id = p_tarefa
                          and (z.situacao = 'ok' and y.pagina + y.unidades between z.pagina and z.pagina + z.unidades - 1
                               or z.situacao = 'vazia' and z.pagina = y.pagina + y.unidades)));
$$;

-- A página em que a tarefa está já foi lida? Acontece quando a resposta de uma chamada dada como perdida chega com outra em voo:
-- ela fica só registrada, e se a outra não trouxer a página, vale a que chegou. Pedir de novo seria pagar duas vezes.
-- Devolve nulo (não foi lida), 'continua' (a tarefa avançou) ou 'encerrada' (era a última: fica lida).
create function coleta_interno.aproveitar_lida(p_tarefa bigint) returns text
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare t coleta.tarefas; c coleta.chamadas; v_mais boolean;
begin
  select * into t from coleta.tarefas where id = p_tarefa;
  select * into c from coleta.chamadas x
   where x.tarefa_id = t.id and x.situacao = 'ok' and t.pagina >= x.pagina and t.pagina < x.pagina + x.unidades
   order by x.pagina + x.unidades desc, x.id desc limit 1;
  if not found then return null; end if;
  v_mais := coleta_interno.falta_pagina(t.id);
  if v_mais and c.pagina + c.unidades <= t.paginas_max then
    update coleta.tarefas set pagina = c.pagina + c.unidades, falhas = 0, vazias = 0, perdidas = 0,
           prazo = case when situacao = 'em_andamento' then clock_timestamp() + (coleta_interno.ler_config()).prazo_da_tarefa end where id = t.id;
    return 'continua';
  end if;
  perform coleta_interno.encerrar(t.id, 'lido', null, null, v_mais);
  return 'encerrada';
end $$;

-- Grava a chamada ANTES de ela sair, com a reserva. É aqui que o OK, o teto do estudo e o limite do mês são conferidos.
-- Devolve ok = false, com o motivo, quando não pode sair; a recusa por dinheiro para o estudo e fica registrada.
create function coleta_interno.abrir_chamada(p_tarefa bigint, p_token uuid, p_unidades integer default 1) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare cfg coleta.config; e coleta.estudos; t coleta.tarefas; c coleta.chamadas; o coleta.operacoes; a coleta.aprovacoes;
  v_estudo bigint; v_reserva numeric; v_mes date; v_motivo text; v_detalhe jsonb := '{}'; v_id bigint; v_perdidas integer;
  v_gasto_mes numeric; v_gasto_ok numeric; v_passo text;
begin
  perform coleta_interno.exigir_sessao_limpa();
  perform coleta_interno.exigir_isolamento();
  if p_unidades is null or p_unidades not between 1 and 50 then
    raise exception 'coleta: unidades de 1 a 50' using errcode = '22023';
  end if;
  -- a fila do dinheiro: uma chamada de cada vez faz a conta, então cada uma enxerga a reserva da outra
  cfg := coleta_interno.travar_config();
  select x.estudo_id into v_estudo from coleta.tarefas x where x.id = p_tarefa and x.token_hash = coleta_interno.h(p_token);
  if not found then
    raise exception 'coleta: tarefa % inexistente ou entregue a outro robô', p_tarefa using errcode = '42501';
  end if;
  select * into e from coleta.estudos where id = v_estudo for update;
  select * into t from coleta.tarefas x where x.id = p_tarefa and x.token_hash = coleta_interno.h(p_token) and x.situacao = 'em_andamento' for update;
  if not found then
    raise exception 'coleta: tarefa % inexistente ou entregue a outro robô', p_tarefa using errcode = '42501';
  end if;
  if e.situacao <> 'rodando' then
    perform coleta_interno.soltar(t.id);
    return jsonb_build_object('ok', false, 'motivo', 'estudo_' || e.situacao, 'parada_motivo', e.parada_motivo);
  end if;

  -- a chamada desta página que ainda não fechou
  select * into c from coleta.chamadas x where x.tarefa_id = t.id and x.pagina = t.pagina and x.situacao in ('aberta', 'enviada') for update;
  if found then
    if c.situacao = 'enviada' and c.enviada_em >= clock_timestamp() - cfg.resposta_max then
      -- o fornecedor já tem o pedido e devolveu o id: quem retoma busca a resposta por ele, sem pedir de novo
      update coleta.chamadas set token_hash = t.token_hash where id = c.id;
      update coleta.tarefas set prazo = clock_timestamp() + cfg.prazo_da_tarefa where id = t.id;
      return jsonb_build_object('ok', true, 'nova', false, 'chamada', c.id, 'pagina', c.pagina, 'unidades', c.unidades, 'id_externo', c.id_externo);
    elsif c.situacao = 'aberta' and c.token_hash = t.token_hash then
      -- o mesmo robô, na mesma entrega, pediu de novo (a resposta desta função se perdeu no caminho): é a mesma chamada
      return jsonb_build_object('ok', true, 'nova', false, 'chamada', c.id, 'pagina', c.pagina, 'unidades', c.unidades, 'id_externo', null);
    else
      -- quem abriu sumiu sem fechar, ou o pedido enviado passou do prazo de resposta (config.resposta_max).
      -- Não dá para saber se o fornecedor cobrou: o custo fica presumido pela reserva
      update coleta.chamadas set situacao = 'perdida', custo_usd = greatest(reserva_usd, coalesce(custo_no_envio, 0)), custo_presumido = true,
             fechada_em = clock_timestamp() where id = c.id;
      update coleta.tarefas set perdidas = perdidas + 1 where id = t.id returning perdidas into v_perdidas;
      v_passo := coleta_interno.aproveitar_lida(t.id);
      if v_passo is null and v_perdidas > cfg.perdidas_max then
        perform coleta_interno.encerrar(t.id, 'falhou', format('%s chamadas sem resposta na página %s', v_perdidas, t.pagina));
        return jsonb_build_object('ok', false, 'motivo', 'tarefa_falhou');
      end if;
    end if;
  end if;

  -- depois da perda, ou de uma busca de várias páginas que chegou atrasada, a página da vez pode já estar lida
  v_passo := coalesce(v_passo, coleta_interno.aproveitar_lida(t.id));
  if v_passo is not null then
    return jsonb_build_object('ok', false, 'motivo', 'pagina_ja_lida', 'efeito', v_passo,
                              'pagina', (select x.pagina from coleta.tarefas x where x.id = t.id and x.situacao <> 'encerrada'));
  end if;

  select * into o from coleta.operacoes x where x.fornecedor = t.fornecedor and x.operacao = t.operacao;
  v_reserva := o.reserva_usd * p_unidades;
  v_mes := coleta_interno.mes_de(clock_timestamp());
  select * into a from coleta.aprovacoes x where x.estudo_id = e.id and x.estimativa_id = e.estimativa_id;
  if not o.ativa then
    v_motivo := 'operacao_desligada';
    v_detalhe := jsonb_build_object('fornecedor', t.fornecedor, 'operacao', t.operacao);
  elsif t.pagina + p_unidades - 1 > t.paginas_max then
    raise exception 'coleta: a tarefa % só vai até a página %', t.id, t.paginas_max using errcode = '22023';
  elsif v_reserva > 100 then
    raise exception 'coleta: reserva acima de 100 dólares numa chamada só; peça menos unidades' using errcode = '22023';
  elsif v_reserva > 0 then
    if a.id is null then
      v_motivo := 'sem_aprovacao';
      v_detalhe := jsonb_build_object('estimativa', e.estimativa_id);
    elsif o.reserva_usd > coalesce((select (s.precos ->> (t.fornecedor || '/' || t.operacao))::numeric
                                      from coleta.estimativas s where s.id = e.estimativa_id), -1) then
      v_motivo := 'preco_mudou';
      v_detalhe := jsonb_build_object('fornecedor', t.fornecedor, 'operacao', t.operacao, 'reserva_usd', o.reserva_usd);
    else
      -- as duas contas a cada chamada: o custo fixo lançado e o limite baixado depois do OK também valem aqui
      v_gasto_ok := coleta_interno.gasto_da_aprovacao(a.id);
      v_gasto_mes := coleta_interno.gasto_do_mes(v_mes);
      if v_gasto_ok + v_reserva > a.teto_usd then
        v_motivo := 'teto_do_estudo';
        v_detalhe := jsonb_build_object('teto_usd', a.teto_usd, 'gasto_do_estudo_usd', v_gasto_ok, 'reserva_usd', v_reserva);
      elsif v_gasto_mes + v_reserva > cfg.limite_mensal_usd then
        v_motivo := 'limite_mensal';
        v_detalhe := jsonb_build_object('limite_usd', cfg.limite_mensal_usd, 'gasto_do_mes_usd', v_gasto_mes, 'reserva_usd', v_reserva);
      end if;
    end if;
  end if;
  if v_motivo is not null then
    perform coleta_interno.parar(e.id, v_motivo, v_detalhe, t.robo);
    perform coleta_interno.soltar(t.id);
    return jsonb_build_object('ok', false, 'motivo', v_motivo) || v_detalhe;
  end if;

  insert into coleta.chamadas (tarefa_id, estudo_id, aprovacao_id, pagina, unidades, fornecedor, operacao, mes, token_hash, reserva_usd, robo)
  values (t.id, e.id, a.id, t.pagina, p_unidades, t.fornecedor, t.operacao, v_mes, t.token_hash, v_reserva, t.robo)
  returning id into v_id;
  update coleta.tarefas set prazo = clock_timestamp() + cfg.prazo_da_tarefa where id = t.id;
  return jsonb_build_object('ok', true, 'nova', true, 'chamada', v_id, 'pagina', t.pagina, 'unidades', p_unidades, 'reserva_usd', v_reserva,
                            'id_externo', null);
end $$;
comment on function coleta_interno.abrir_chamada(bigint, uuid, integer) is
  'Reserva o gasto da próxima página da tarefa (ou de p_unidades páginas de uma vez), ANTES de a busca sair. ok = true: nova = true, pode chamar o fornecedor; nova = false, a chamada já existia, e com id_externo a resposta se busca por ele, sem pedir de novo. ok = false: não chamar; motivo diz por quê (sem_aprovacao, preco_mudou, teto_do_estudo, limite_mensal e operacao_desligada param o estudo; estudo_... = ele já não está rodando; tarefa_falhou = perdas demais na página; pagina_ja_lida = a resposta dela chegou atrasada: com efeito = continua, abrir de novo, agora na página devolvida; com encerrada, a tarefa acabou).';

-- Fornecedor por tarefa: o pedido foi aceito e este é o id dele. Daqui em diante a resposta se busca pelo id, sem pagar de novo.
create function coleta_interno.registrar_envio(p_chamada bigint, p_token uuid, p_id_externo text, p_custo_no_envio numeric default null) returns boolean
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare c coleta.chamadas; v_estudo bigint;
begin
  perform coleta_interno.exigir_sessao_limpa();
  select x.estudo_id into v_estudo from coleta.chamadas x where x.id = p_chamada and x.token_hash = coleta_interno.h(p_token);
  if not found then
    raise exception 'coleta: chamada % inexistente ou de outro robô', p_chamada using errcode = '42501';
  end if;
  -- a ordem das travas: estudo antes da chamada
  perform 1 from coleta.estudos where id = v_estudo for update;
  select * into c from coleta.chamadas x where x.id = p_chamada and x.token_hash = coleta_interno.h(p_token) for update;
  if not found then
    raise exception 'coleta: chamada % inexistente ou de outro robô', p_chamada using errcode = '42501';
  end if;
  if c.id_externo = p_id_externo then return false; end if;
  if c.situacao = 'perdida' and c.id_externo is null then
    -- a fila já deu a chamada como perdida, mas o pedido existe no fornecedor: o id fica guardado, para a resposta ser buscada
    -- e o custo que ele disse vale, se passar do presumido: o mês e a aprovação o enxergam já, sem esperar a resposta
    update coleta.chamadas set id_externo = p_id_externo, custo_no_envio = p_custo_no_envio,
           custo_usd = greatest(custo_usd, coalesce(p_custo_no_envio, 0)), enviada_em = clock_timestamp() where id = c.id;
  elsif c.situacao = 'aberta' then
    update coleta.chamadas set situacao = 'enviada', id_externo = p_id_externo, custo_no_envio = p_custo_no_envio,
           enviada_em = clock_timestamp() where id = c.id;
  else
    raise exception 'coleta: chamada % já está %', p_chamada, c.situacao using errcode = '55000';
  end if;
  -- nas casas da tabela: uma soma em ponto flutuante não pode parecer maior que a reserva
  if round(p_custo_no_envio, 6) > c.reserva_usd then
    perform coleta_interno.custo_estourou(v_estudo, jsonb_build_object('chamada', c.id, 'reserva_usd', c.reserva_usd,
      'custo_no_envio_usd', p_custo_no_envio), c.robo);
  end if;
  return true;
end $$;
comment on function coleta_interno.registrar_envio(bigint, uuid, text, numeric) is
  'Fornecedor por tarefa: guarda o id do pedido aceito e, se o fornecedor já disser, o custo. Falso = este id já estava registrado.';

-- Fecha a chamada com o que voltou: o custo real, o resultado e os itens, tudo na mesma transação.
-- p_resultado: ok (com zero itens, a chamada fica 'vazia'), falhou ou recusada.
-- p_itens: [{"veiculo": "...", "titulo": "...", "url": "...", "publicado_em": "AAAA-MM-DD", "data_texto": "..."}]
--   publicado_em aceita também data com hora, e vale o dia escrito nela; o que não for data vira "sem data"
-- p_tem_mais: a resposta disse que há mais páginas? Com ok, os dois são obrigatórios: sem eles, o que não se sabe sairia como leitura completa
-- p_detalhe: {"http": 200, "erro": "...", "modo": "...", "crua": {...}}
create function coleta_interno.fechar_chamada(p_chamada bigint, p_token uuid, p_resultado text, p_custo_usd numeric,
  p_itens jsonb default null, p_tem_mais boolean default null, p_detalhe jsonb default '{}') returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare cfg coleta.config; e coleta.estudos; t coleta.tarefas; c coleta.chamadas;
  v_estudo bigint; v_tarefa bigint; v_tardia boolean; v_n integer := 0; v_situacao text; i record;
  v_veiculo text; v_titulo text; v_url text; v_canon text; v_imp bytea; v_achado bigint; v_data date; v_prox integer; v_tem boolean;
  v_http smallint; v_so_registro boolean; v_custo numeric; v_fora boolean; v_mais boolean := coalesce(p_tem_mais, false);
  v_passo text; v_desfecho text; v_achados integer; v_sem_link bigint; v_dia date;
  v_itens jsonb := coalesce(p_itens, '[]'); v_detalhe jsonb := coalesce(p_detalhe, '{}');
begin
  perform coleta_interno.exigir_sessao_limpa();
  perform coleta_interno.exigir_isolamento();
  if p_resultado is null or p_resultado not in ('ok', 'falhou', 'recusada') then
    raise exception 'coleta: resultado fora do formato' using errcode = '22023';
  end if;
  if p_custo_usd is null or not (p_custo_usd >= 0 and p_custo_usd <= 100) then
    raise exception 'coleta: custo fora do formato' using errcode = '22023';
  end if;
  if p_resultado = 'ok' and (p_itens is null or p_tem_mais is null) then
    raise exception 'coleta: resultado ok sem a lista de matérias ou sem dizer se há mais páginas' using errcode = '22023';
  end if;
  if jsonb_typeof(v_itens) <> 'array' or jsonb_array_length(v_itens) > 500 or jsonb_typeof(v_detalhe) <> 'object' then
    raise exception 'coleta: itens ou detalhe fora do formato' using errcode = '22023';
  end if;
  -- o código da resposta só entra se for um código de verdade; "0" (tempo esgotado) e texto viram nulo, em vez de erro
  v_http := case when v_detalhe ->> 'http' ~ '^[1-5][0-9]{2}$' then (v_detalhe ->> 'http')::smallint end;
  if p_resultado = 'ok' and v_http >= 400 then
    raise exception 'coleta: resposta com erro % não é resultado ok', v_http using errcode = '22023';
  end if;
  select x.estudo_id, x.tarefa_id into v_estudo, v_tarefa from coleta.chamadas x where x.id = p_chamada and x.token_hash = coleta_interno.h(p_token);
  if not found then
    raise exception 'coleta: chamada % inexistente ou de outro robô', p_chamada using errcode = '42501';
  end if;
  cfg := coleta_interno.ler_config();
  -- a mesma ordem de travas da abertura: estudo, tarefa, chamada
  select * into e from coleta.estudos where id = v_estudo for update;
  select * into t from coleta.tarefas where id = v_tarefa for update;
  select * into c from coleta.chamadas x where x.id = p_chamada and x.token_hash = coleta_interno.h(p_token) for update;
  if not found then
    raise exception 'coleta: chamada % inexistente ou de outro robô', p_chamada using errcode = '42501';
  end if;
  -- repetir o fechamento não muda nada: o que fechou não reabre nem troca de custo
  if c.situacao not in ('aberta', 'enviada', 'perdida') then
    return jsonb_build_object('ok', true, 'repetida', true, 'situacao', c.situacao);
  end if;
  v_tardia := c.situacao = 'perdida';

  if p_resultado = 'ok' then
    for i in select x.item, x.pos from jsonb_array_elements(v_itens) with ordinality x(item, pos) loop
      v_veiculo := left(btrim(coalesce(i.item ->> 'veiculo', '')), 200);
      v_titulo := left(btrim(coalesce(i.item ->> 'titulo', '')), 1000);
      -- caractere invisível não é nome nem título
      if regexp_replace(v_veiculo, '[\s\u00ad\u200b-\u200f\u2060\ufeff]', '', 'g') = '' or regexp_replace(v_titulo, '[\s\u00ad\u200b-\u200f\u2060\ufeff]', '', 'g') = '' then
        raise exception 'coleta: item % sem veículo ou sem título', i.pos using errcode = '22023';
      end if;
      v_url := nullif(btrim(coalesce(i.item ->> 'url', '')), '');
      -- o endereço do buscador não é o link da matéria: entra como link a completar
      if v_url !~ '^https?://[^\s/?#]+' or octet_length(v_url) > 2000
         or coleta_interno.link_de_buscador(v_url) then
        v_url := null;
      end if;
      v_canon := coleta_interno.canonica_ou_nula(v_url);
      if v_canon is null then v_url := null; end if;
      v_imp := coleta_interno.impressao(v_veiculo, v_titulo);
      v_data := coleta_interno.data_ou_nula(substring(i.item ->> 'publicado_em' from '^\s*(\d{4}-\d{2}-\d{2})(?:[T ]\d{2}:\d{2}.*)?\s*$'));
      v_fora := coalesce(v_data not between e.janela_inicio and e.janela_fim, false);
      -- título igual não junta duas matérias de datas conhecidas e diferentes (coluna fixa, "Editorial"): uma sumiria da contagem
      v_achado := null;
      if v_canon is not null then
        select h.id, h.publicado_em into v_achado, v_dia from coleta.achados h where h.estudo_id = e.id and h.url_canonica = v_canon;
        v_dia := coalesce(v_data, v_dia);
        -- a mesma matéria pode já ter chegado sem link: o endereço chega agora
        select z.id into v_sem_link from coleta.achados z
         where z.estudo_id = e.id and z.impressao = v_imp and z.url_canonica is null
           and (v_dia is null or z.publicado_em is null or z.publicado_em = v_dia)
         order by z.publicado_em is null, z.fora_da_janela, z.id limit 1;
        if v_achado is null then
          update coleta.achados h set url = v_url, url_canonica = v_canon where h.id = v_sem_link returning h.id into v_achado;
        elsif v_sem_link is not null then
          perform coleta_interno.juntar(v_achado, v_sem_link);
        end if;
      else
        -- por qualquer título com que ela já veio: a ordem em que as respostas chegam não pode mudar a contagem
        select h.id into v_achado from coleta.achados h
         where h.estudo_id = e.id and h.id in (select o.achado_id from coleta.achado_ocorrencias o where o.impressao = v_imp) and (v_data is null or h.publicado_em is null or h.publicado_em = v_data)
         order by h.publicado_em is null, h.fora_da_janela, h.id limit 1;
      end if;
      if v_achado is null then
        insert into coleta.achados (estudo_id, veiculo, titulo, publicado_em, data_texto, url, url_canonica, impressao, primeira_chamada,
                                    fora_da_janela)
        values (e.id, v_veiculo, v_titulo, v_data, left(i.item ->> 'data_texto', 100), v_url, v_canon, v_imp, c.id, v_fora)
        returning id into v_achado;
      else
        -- a data que faltava chega agora, e com ela se sabe se a matéria é do período
        update coleta.achados h set publicado_em = v_data, fora_da_janela = v_fora
         where h.id = v_achado and h.publicado_em is null and v_data is not null;
      end if;
      insert into coleta.achado_ocorrencias (achado_id, chamada_id, posicao, impressao) values (v_achado, c.id, i.pos, v_imp) on conflict do nothing;
      v_n := v_n + 1;
    end loop;
  end if;
  v_situacao := case when p_resultado <> 'ok' then p_resultado when v_n > 0 then 'ok' else 'vazia' end;
  -- o que o fornecedor disse que cobrou ao aceitar o pedido não some se a resposta falhar ou vier com custo menor
  v_custo := greatest(round(p_custo_usd, 6), coalesce(c.custo_no_envio, 0));

  update coleta.chamadas
     set situacao = v_situacao, custo_usd = v_custo, custo_presumido = false, tem_mais = v_mais,
         itens = case when p_resultado = 'ok' then v_n end,
         http = v_http, erro = left(v_detalhe ->> 'erro', 300), tardia = v_tardia, fechada_em = clock_timestamp(),
         resposta_crua = case when cfg.guardar_resposta_crua then v_detalhe -> 'crua' end
   where id = c.id;

  -- o custo real passou do teto por chamada: a conta que o OK aprovou não vale mais. Vale o real, e o estudo para.
  -- O custo que já tinha sido dito no envio não conta de novo: ele já parou o estudo, e um OK dado depois disso vale.
  if v_custo > greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0)) then
    perform coleta_interno.custo_estourou(e.id, jsonb_build_object('chamada', c.id, 'reserva_usd', c.reserva_usd,
      'custo_usd', v_custo), c.robo);
  end if;

  -- A resposta que chegou depois de a tarefa encerrar ou seguir adiante fica só registrada (custo real e matérias).
  -- A que chegou depois de a chamada ser dada como perdida também, com uma exceção: trouxe matérias, a tarefa ainda está
  -- nesta página e ninguém mais tem chamada em voo para ela. Aí a página está lida, e pedi-la de novo seria pagar duas vezes.
  v_so_registro := t.situacao = 'encerrada' or t.pagina <> c.pagina
    or (v_tardia and (v_situacao <> 'ok' or exists (select 1 from coleta.chamadas x where x.tarefa_id = t.id and x.pagina = c.pagina
                                                       and x.id <> c.id and x.situacao in ('aberta', 'enviada'))));
  if v_so_registro then
    -- a tarefa já tinha fechado como lida ou vazia: a contagem dela acompanha o que chegou depois, e se a resposta diz que há mais
    -- páginas e ninguém leu a seguinte, a tarefa deixa de valer como completa
    if v_situacao in ('ok', 'vazia') and t.situacao = 'encerrada' and t.desfecho in ('lido', 'vazio_confirmado') then
      select count(distinct o.achado_id) into v_achados
        from coleta.achado_ocorrencias o join coleta.chamadas x on x.id = o.chamada_id where x.tarefa_id = t.id;
      v_mais := t.cortada or coleta_interno.falta_pagina(t.id);
      v_desfecho := case when v_achados > 0 then 'lido' when v_mais then 'vazio_suspeito' else 'vazio_confirmado' end;
      update coleta.tarefas set desfecho = v_desfecho, cortada = v_mais, achados = case when v_desfecho <> 'vazio_suspeito' then v_achados end
       where id = t.id;
    end if;
    return jsonb_build_object('ok', true, 'tardia', v_tardia, 'efeito', 'so_registro', 'itens', v_n);
  end if;

  -- esta não trouxe a página, mas a resposta atrasada de outra chamada já a leu
  if v_situacao <> 'ok' then
    v_passo := coleta_interno.aproveitar_lida(t.id);
    if v_passo = 'continua' then
      return jsonb_build_object('ok', true, 'efeito', 'continua', 'pagina', (select x.pagina from coleta.tarefas x where x.id = t.id), 'itens', 0);
    elsif v_passo = 'encerrada' then
      return jsonb_build_object('ok', true, 'efeito', 'encerrada', 'desfecho', 'lido', 'itens', 0,
                                'cortada', (select x.cortada from coleta.tarefas x where x.id = t.id));
    end if;
  end if;

  -- "há mais" vale se qualquer resposta desta tarefa disse, e não só a que fecha agora
  v_mais := coleta_interno.falta_pagina(t.id);
  if v_situacao = 'ok' then
    v_prox := c.pagina + c.unidades;
    if v_mais and v_prox <= t.paginas_max then
      update coleta.tarefas set pagina = v_prox, falhas = 0, vazias = 0, perdidas = 0,
             prazo = case when situacao = 'em_andamento' then clock_timestamp() + cfg.prazo_da_tarefa end where id = t.id;
      return jsonb_build_object('ok', true, 'efeito', 'continua', 'pagina', v_prox, 'itens', v_n);
    end if;
    perform coleta_interno.encerrar(t.id, 'lido', null, v_detalhe ->> 'modo', v_mais);
    return jsonb_build_object('ok', true, 'efeito', 'encerrada', 'desfecho', 'lido', 'itens', v_n, 'cortada', v_mais);
  elsif v_situacao = 'vazia' then
    -- página vazia é suspeita: repete até vazias_max vezes antes de acreditar
    if t.vazias < cfg.vazias_max then
      update coleta.tarefas set vazias = vazias + 1,
             prazo = case when situacao = 'em_andamento' then clock_timestamp() + cfg.prazo_da_tarefa end where id = t.id;
      return jsonb_build_object('ok', true, 'efeito', 'repetir', 'pagina', t.pagina, 'vazias', t.vazias + 1);
    end if;
    v_tem := exists (select 1 from coleta.achado_ocorrencias o join coleta.chamadas x on x.id = o.chamada_id where x.tarefa_id = t.id);
    -- o fornecedor diz que há mais páginas, ou a vazia não foi repetida: o que se leu não é tudo, e não pode sair como completo
    v_mais := v_mais or cfg.vazias_max = 0;
    v_desfecho := case when v_tem then 'lido' when v_mais then 'vazio_suspeito' else 'vazio_confirmado' end;
    perform coleta_interno.encerrar(t.id, v_desfecho, format('página %s vazia em %s pedidos', t.pagina, t.vazias + 1), v_detalhe ->> 'modo', v_mais);
    return jsonb_build_object('ok', true, 'efeito', 'encerrada', 'desfecho', v_desfecho, 'cortada', v_mais);
  elsif v_situacao = 'falhou' then
    if t.falhas + 1 >= cfg.tentativas_max then
      perform coleta_interno.encerrar(t.id, 'falhou', coalesce(v_detalhe ->> 'erro', 'sem detalhe'));
      return jsonb_build_object('ok', true, 'efeito', 'encerrada', 'desfecho', 'falhou');
    end if;
    update coleta.tarefas set falhas = falhas + 1, situacao = 'pendente', token_hash = null, prazo = null,
           nao_antes_de = clock_timestamp() + (falhas + 1) * interval '30 seconds' where id = t.id;
    return jsonb_build_object('ok', true, 'efeito', 'tentar_de_novo', 'falhas', t.falhas + 1);
  else
    perform coleta_interno.encerrar(t.id, 'recusado', coalesce(v_detalhe ->> 'erro', 'sem detalhe'));
    return jsonb_build_object('ok', true, 'efeito', 'encerrada', 'desfecho', 'recusado');
  end if;
end $$;
comment on function coleta_interno.fechar_chamada(bigint, uuid, text, numeric, jsonb, boolean, jsonb) is
  'Fecha a chamada com o custo real, o resultado e as matérias, tudo ou nada. efeito: continua (abrir a próxima página), repetir (página vazia, pedir de novo), tentar_de_novo (falhou, a tarefa voltou à fila com espera), encerrada (com o desfecho e, se leu, cortada = havia mais do que se leu) ou so_registro (a resposta chegou depois de a tarefa seguir). Com ok, p_itens e p_tem_mais são obrigatórios. Repetir o fechamento não muda nada.';

-- Devolve a tarefa à fila sem contar falha: resposta por tarefa ainda não pronta, ou pausa antes de abrir a próxima busca.
-- Com busca aberta, não: ela viraria perdida, com custo presumido. O robô a fecha antes, dizendo se houve custo.
create function coleta_interno.devolver(p_tarefa bigint, p_token uuid, p_espera_s integer default 60) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir_sessao_limpa();
  if p_espera_s is null or p_espera_s not between 0 and 86400 then
    raise exception 'coleta: espera de 0 a 86400 segundos' using errcode = '22023';
  end if;
  update coleta.tarefas set situacao = 'pendente', token_hash = null, prazo = null, nao_antes_de = clock_timestamp() + p_espera_s * interval '1 second'
   where id = p_tarefa and token_hash = coleta_interno.h(p_token) and situacao = 'em_andamento';
  if not found then
    raise exception 'coleta: tarefa % inexistente ou entregue a outro robô', p_tarefa using errcode = '42501';
  end if;
  if exists (select 1 from coleta.chamadas c where c.tarefa_id = p_tarefa and c.situacao = 'aberta') then
    raise exception 'coleta: a tarefa % tem busca aberta; feche antes de devolver', p_tarefa using errcode = '55000';
  end if;
  -- a espera não pode passar do prazo do pedido enviado: ele seria dado como perdido, e a busca, paga de novo
  if exists (select 1 from coleta.chamadas c where c.tarefa_id = p_tarefa and c.situacao = 'enviada'
                and c.enviada_em + (coleta_interno.ler_config()).resposta_max <= clock_timestamp() + p_espera_s * interval '1 second') then
    raise exception 'coleta: a espera da tarefa % passa do prazo do pedido já enviado', p_tarefa using errcode = '22023';
  end if;
end $$;
comment on function coleta_interno.devolver(bigint, uuid, integer) is
  'Devolve a tarefa à fila, para sair de novo depois de p_espera_s segundos (0 a 86400), sem contar falha. Recusa com busca aberta (fechar antes) e com espera maior que o que resta do prazo do pedido enviado, o que inclui os 60 segundos do padrão no último minuto dele: nesse caso, devolver com 0.';

-- A consulta não vai caber no limite de páginas: divide a janela. A mãe encerra como dividida, e as filhas entram na fila, até 3 níveis.
-- Só com a tarefa ainda na mão do robô, entre uma página e outra: a última página permitida já a encerra, como lida e cortada, e aí não
-- dá mais para dividir. Quem vê que ainda falta muito divide antes de pedir essa última página.
-- p_filhas: [{"de": "AAAA-MM-DD", "ate": "AAAA-MM-DD"}, ...]
create function coleta_interno.dividir_tarefa(p_tarefa bigint, p_token uuid, p_filhas jsonb) returns integer
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare t coleta.tarefas; v_estudo bigint; v_n integer; r record; v_de date; v_ate date; v_espera date; v_fim date;
begin
  perform coleta_interno.exigir_sessao_limpa();
  if jsonb_typeof(p_filhas) is distinct from 'array' or jsonb_array_length(p_filhas) not between 2 and 4 then
    raise exception 'coleta: de 2 a 4 filhas' using errcode = '22023';
  end if;
  select x.estudo_id into v_estudo from coleta.tarefas x where x.id = p_tarefa and x.token_hash = coleta_interno.h(p_token);
  if not found then
    raise exception 'coleta: tarefa % inexistente ou entregue a outro robô', p_tarefa using errcode = '42501';
  end if;
  perform 1 from coleta.estudos where id = v_estudo for update;
  select * into t from coleta.tarefas x where x.id = p_tarefa and x.token_hash = coleta_interno.h(p_token) and x.situacao = 'em_andamento' for update;
  if not found then
    raise exception 'coleta: tarefa % inexistente ou entregue a outro robô', p_tarefa using errcode = '42501';
  end if;
  if t.nivel >= 3 then
    raise exception 'coleta: a tarefa % não pode ser dividida de novo', p_tarefa using errcode = '55000';
  end if;
  if exists (select 1 from coleta.chamadas c where c.tarefa_id = t.id and c.situacao in ('aberta', 'enviada')) then
    raise exception 'coleta: a tarefa % tem chamada em voo; feche antes de dividir', p_tarefa using errcode = '55000';
  end if;
  -- as filhas têm de cobrir a janela da mãe inteira, em ordem, sem buraco e sem sobra: senão o estudo sairia completo com dia faltando
  v_espera := coleta_interno.data_ou_nula(t.parametros ->> 'de');
  v_fim := coleta_interno.data_ou_nula(t.parametros ->> 'ate');
  for r in select x.f as j from jsonb_array_elements(p_filhas) with ordinality x(f, o) order by x.o loop
    v_de := coleta_interno.data_ou_nula(r.j ->> 'de');
    v_ate := coleta_interno.data_ou_nula(r.j ->> 'ate');
    if v_espera is null or v_de is null or v_ate is null or v_de <> v_espera or v_ate < v_de then
      raise exception 'coleta: as janelas das filhas não cobrem a da tarefa %', p_tarefa using errcode = '22023';
    end if;
    v_espera := v_ate + 1;
  end loop;
  if v_fim is null or v_espera <> v_fim + 1 then
    raise exception 'coleta: as janelas das filhas não cobrem a da tarefa %', p_tarefa using errcode = '22023';
  end if;
  insert into coleta.tarefas (estudo_id, chave, fornecedor, operacao, consulta_id, parametros, paginas_max, nivel, mae_id)
  select t.estudo_id, t.chave || '/' || x.o, t.fornecedor, t.operacao, t.consulta_id,
         jsonb_build_object('de', x.f ->> 'de', 'ate', x.f ->> 'ate'), t.paginas_max, t.nivel + 1, t.id
    from jsonb_array_elements(p_filhas) with ordinality x(f, o);
  get diagnostics v_n = row_count;
  perform coleta_interno.encerrar(t.id, 'dividida');
  return v_n;
end $$;
comment on function coleta_interno.dividir_tarefa(bigint, uuid, jsonb) is
  'Troca a tarefa por 2 a 4 filhas com janelas menores, que têm de cobrir a dela inteira. Até 3 níveis. Só antes de fechar a última página permitida, que encerra a tarefa como lida e cortada. O custo das filhas não estava na estimativa: o teto da aprovação continua valendo.';

-- 8. O papel do robô e quem executa o quê ----------------------------------------------------------------------------------

-- Nasce sem login e sem senha. Na aplicação, com o Felipe, o login entra com a senha já em SCRAM (nunca em texto: o banco
-- registra comando DDL no log). Os dois prazos são só o valor inicial: quem tem a credencial pode mudá-los.
create role coleta_robo nologin noinherit connection limit 10;
alter role coleta_robo set statement_timeout = '30s';
alter role coleta_robo set idle_in_transaction_session_timeout = '15s';
comment on role coleta_robo is 'O robô da Coleta de notícias (MOT-533). Só executa as 6 funções da fila, em coleta_interno.';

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
grant execute on function coleta.fechamento(bigint) to authenticated;
grant execute on function coleta.resultado(bigint) to authenticated;
grant execute on function coleta.listar_achados(bigint) to authenticated;
grant execute on function coleta.listar_tarefas(bigint) to authenticated;

grant usage on schema coleta_interno to coleta_robo;
grant execute on function coleta_interno.pegar(text, integer) to coleta_robo;
grant execute on function coleta_interno.abrir_chamada(bigint, uuid, integer) to coleta_robo;
grant execute on function coleta_interno.registrar_envio(bigint, uuid, text, numeric) to coleta_robo;
grant execute on function coleta_interno.fechar_chamada(bigint, uuid, text, numeric, jsonb, boolean, jsonb) to coleta_robo;
grant execute on function coleta_interno.devolver(bigint, uuid, integer) to coleta_robo;
grant execute on function coleta_interno.dividir_tarefa(bigint, uuid, jsonb) to coleta_robo;
