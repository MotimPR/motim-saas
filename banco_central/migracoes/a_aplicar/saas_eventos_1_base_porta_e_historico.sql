-- Módulo Porta-vozes, fase 1A, parte 1: a base de eventos corporativos (projeto P-MOT-28).
-- Nome no Supabase: saas_eventos_1_base_porta_e_historico. Vem depois da saas_geo_4 (usa saas.e_membro()) e da saas_clipping_5
-- (usa clipping.nome_limpo()).
--
-- O módulo sugere aos executivos dos clientes eventos no Brasil em que possam palestrar. Esta parte guarda os eventos, por onde
-- se entra em cada um, até quando, e quem mudou o quê. Nenhum dado entra aqui: a carga vem na parte 2, a releitura semanal das
-- páginas na parte 4. O esquema não tem relação com coleta.eventos, que é o histórico da coleta de notícias.
--
-- O que cria, no esquema eventos:
--   - eventos.eventos    um por edição, data e cidade;
--   - eventos.mudancas   o histórico, gravado por gatilho: vale também para a mudança feita por SQL;
--   - as rotas da conta logada: listar_eventos, listar_mudancas, incluir_evento, corrigir_evento, acompanhar_evento,
--     excluir_evento e restaurar_evento.
--
-- Decisão do Felipe em 25/12/2026: de 20 a 30 eventos são acompanhados toda semana (daí o teto de 30 na acompanhar_evento). A lista
-- de acompanhados revela a estratégia dos clientes: ela só existe no banco. Premissa mostrada a ele no mesmo dia, sem objeção: todo
-- membro lê, inclui e corrige, e o nome de quem mudou fica gravado.
--
-- Nulo é sempre "não encontrado", nunca "não tem": evento sem data certa, sem porta ou sem prazo é aceito.
--
-- p_dados, em incluir_evento e corrigir_evento, é um objeto com os campos a gravar. Chave ausente não muda nada e chave com null
-- limpa: assim duas pessoas corrigem campos diferentes do mesmo evento sem uma apagar o que a outra escreveu. O que só existe com
-- outro campo sai junto com ele: sem porta não há situação, link da porta nem prazo; sem início não há fim; e o dia publicado
-- aposenta a previsão. O que veio em p_dados nunca é descartado em silêncio: se não couber, a chamada é recusada. O texto entra numa
-- linha só: espaço repetido e quebra de linha viram um espaço, também na observação.
--
-- Repetido é o evento em uso com o mesmo nome, a mesma data e a mesma cidade, ou sem cidade informada em um dos dois. Vale na
-- inclusão, na correção que mexe num desses campos e na restauração. Limite: duas inclusões ao mesmo tempo, uma com cidade e a outra
-- sem, entram as duas; o índice só barra a igualdade exata.
--
-- Erros: 42501 sem acesso; P0002 evento inexistente ou excluído; 23505 repetido, com o id do que já existe no detalhe (menos quando
-- duas chamadas iguais chegam juntas: aí quem recusa é o índice, sem o id); 22P02, 22007, 22008, 23502 e 23514 dado fora da regra;
-- 54000 já são 30 acompanhados. O app ainda não traduz 22007, 22008, 23502 e 54000: entram com a tela, na parte 3.
--
-- Dado pessoal: a base não guarda contato, e o organizador é a entidade. O título publicado de uma palestra pode citar uma pessoa,
-- e a banco_central.apagar_pessoa_lgpd não olha este esquema. A pedido da pessoa, como dono do banco: achar com ilike na linha
-- inteira, to_jsonb(e)::text de eventos.eventos (os links e o motivo da exclusão também são texto) e campos::text de
-- eventos.mudancas, corrigir a linha do evento e, por último, apagar as linhas de eventos.mudancas que guardam o valor antigo.
--
-- Quem lê e quem escreve: anon e service_role, nada; authenticated, só execute nas rotas, que recusam com 42501 quem não é membro.
-- Ninguém tem privilégio de tabela. Os outros esquemas não são tocados.
--
-- Aplicar numa transação só (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1). Depois, para o app usar, pôr o esquema
-- eventos nos "Exposed schemas" da API.

do $$
begin
  -- as tabelas têm RLS forçada e nenhuma regra: sem bypassrls as funções não leriam nem gravariam nada
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_eventos_1: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('saas.e_membro()') is null then
    raise exception 'saas_eventos_1: aplique antes a saas_geo_4_acesso_por_dominio';
  end if;
  if to_regprocedure('clipping.nome_limpo(text)') is null then
    raise exception 'saas_eventos_1: aplique antes a saas_clipping_5_entrevista_porta_voz_pauta';
  end if;
  if to_regnamespace('eventos') is not null then
    raise exception 'saas_eventos_1: já aplicada';
  end if;
end $$;

create schema eventos;
revoke all on schema eventos from public, anon, authenticated, service_role;
grant usage on schema eventos to authenticated;
comment on schema eventos is
  'Módulo Porta-vozes: os eventos corporativos no Brasil, com porta de entrada, prazo e histórico. Tudo passa por função.';

-- 1. Tabelas ---------------------------------------------------------------------------------------------------------

create table eventos.eventos (
  id                bigint generated always as identity primary key,
  nome              text not null,
  inicio            date,
  fim               date,
  previsto          text,
  cidade            text,
  uf                text,
  local             text,
  modalidade        text,
  segmento          text,
  outros_segmentos  text[] not null default '{}',
  formato           text,
  perfil            text not null default 'mercado',
  organizador       text,
  link              text not null,
  data_origem       text,
  fontes            text[] not null default '{}',
  observacao        text,
  porta             text,
  porta_situacao    text,
  porta_link        text,
  prazo             date,
  porta_conferida_em date,
  acompanhado       boolean not null default false,
  excluido_em       timestamptz,
  motivo_exclusao   text,
  constraint eventos_nome check (nome = clipping.nome_limpo(nome) and length(nome) between 1 and 300),
  constraint eventos_datas check (inicio between '2020-01-01' and '2039-12-31' and fim between inicio and '2039-12-31'),
  constraint eventos_fim check (fim is null or inicio is not null),
  constraint eventos_previsto check (previsto ~ '^20[23][0-9](-(0[1-9]|1[0-2]))?$'),
  constraint eventos_dia_ou_previsto check (inicio is null or previsto is null),
  constraint eventos_cidade check (cidade = clipping.nome_limpo(cidade) and length(cidade) between 1 and 100),  -- entra na regra do repetido
  constraint eventos_uf check (uf in ('AC', 'AL', 'AM', 'AP', 'BA', 'CE', 'DF', 'ES', 'GO', 'MA', 'MG', 'MS', 'MT', 'PA', 'PB', 'PE',
    'PI', 'PR', 'RJ', 'RN', 'RO', 'RR', 'RS', 'SC', 'SE', 'SP', 'TO')),
  constraint eventos_local check (length(local) between 1 and 200),
  constraint eventos_modalidade check (modalidade in ('presencial', 'online', 'hibrido')),
  -- as duas regras de segmento usam a mesma lista
  constraint eventos_segmento check (segmento in ('Agro e alimentos', 'Cibersegurança', 'Construção, imóveis e arquitetura',
    'ESG e sustentabilidade', 'Educação', 'Empreendedorismo e negócios', 'Finanças e fintech', 'IA e dados',
    'Indústria, energia e logística', 'Jurídico e setor público', 'Marketing, vendas e comunicação', 'RH e liderança', 'Saúde',
    'Tecnologia e software', 'Turismo, eventos e hospitalidade', 'Varejo e e-commerce')),
  constraint eventos_outros_segmentos check (outros_segmentos <@ array[
    'Agro e alimentos', 'Cibersegurança', 'Construção, imóveis e arquitetura',
    'ESG e sustentabilidade', 'Educação', 'Empreendedorismo e negócios', 'Finanças e fintech', 'IA e dados',
    'Indústria, energia e logística', 'Jurídico e setor público', 'Marketing, vendas e comunicação', 'RH e liderança', 'Saúde',
    'Tecnologia e software', 'Turismo, eventos e hospitalidade', 'Varejo e e-commerce']),
  constraint eventos_formato check (formato in ('Congresso, summit ou conferência', 'Feira ou exposição',
    'Fórum, seminário ou simpósio', 'Meetup ou networking', 'Outro', 'Palestra ou workshop', 'Premiação', 'Webinar ou live')),
  constraint eventos_perfil check (perfil in ('mercado', 'academico')),
  constraint eventos_organizador check (length(organizador) between 1 and 200),
  constraint eventos_link check (link ~ '^https?://[^[:space:]]+$' and length(link) <= 2000),
  constraint eventos_data_origem check (length(data_origem) between 1 and 100),
  constraint eventos_observacao check (length(observacao) between 1 and 1000),
  constraint eventos_porta check (porta in ('candidatura', 'conversa', 'cota', 'podcast')),
  constraint eventos_porta_situacao check (porta_situacao in ('ainda_nao_abriu', 'aberta', 'encerrada')),
  constraint eventos_porta_link check (porta_link ~ '^https?://[^[:space:]]+$' and length(porta_link) <= 2000),
  constraint eventos_prazo check (prazo between '2020-01-01' and '2039-12-31'),
  constraint eventos_porta_conferida check (porta_conferida_em between '2020-01-01' and '2039-12-31'),
  constraint eventos_porta_inteira check (porta is not null or (porta_situacao is null and porta_link is null and prazo is null)),
  constraint eventos_exclusao check ((excluido_em is null) = (motivo_exclusao is null) and not (acompanhado and excluido_em is not null)),
  constraint eventos_motivo check (length(motivo_exclusao) between 3 and 300)
);
-- a cidade entra porque há evento de mesmo nome no mesmo dia em cidades diferentes
create unique index eventos_sem_repetir on eventos.eventos (lower(nome), inicio, previsto, lower(cidade)) nulls not distinct
  where excluido_em is null;

comment on table eventos.eventos is
  'Um evento corporativo no Brasil, por edição. Nulo é "não encontrado". O excluído fica guardado, com o motivo, e some da lista.';
comment on column eventos.eventos.previsto is 'Só quando não há dia publicado: o ano (2027) ou o mês (2027-04). Sem dia nem previsto: evento em vigia.';
comment on column eventos.eventos.data_origem is 'De onde veio a data, em texto: site oficial, calendário de terceiros a conferir etc.';
comment on column eventos.eventos.fontes is 'As fontes em que a base achou o evento. Vazio no evento incluído à mão.';
comment on column eventos.eventos.porta is
  'Por onde se entra: candidatura (formulário ou chamada), conversa (com a organização), cota (patrocínio) ou podcast (da entidade). Nulo: não encontrada.';
comment on column eventos.eventos.prazo is 'Até quando a porta aceita proposta, se publicado. Nulo: prazo não encontrado, e a porta pode fechar sem aviso.';
comment on column eventos.eventos.porta_conferida_em is 'Quando alguém procurou a porta pela última vez. Com porta nula, quer dizer: procurada nesse dia e não encontrada.';
comment on column eventos.eventos.acompanhado is 'Um dos até 30 eventos relidos toda semana. Revela a estratégia dos clientes: não sai do banco.';

create table eventos.mudancas (
  id         bigint generated always as identity primary key,
  evento_id  bigint not null references eventos.eventos (id),
  quando     timestamptz not null default clock_timestamp(),
  tipo       text not null,
  campos     jsonb not null,
  por        uuid,
  por_email  text,
  constraint mudancas_tipo check (tipo in ('inclusao', 'mudanca'))
);
create index mudancas_evento on eventos.mudancas (evento_id, id);
comment on table eventos.mudancas is
  'A história de cada evento. campos: {"campo": {"de": valor, "para": valor}}, só o que mudou; vazio na inclusão. por e por_email nulos: não foi uma pessoa logada (carga, robô ou SQL do dono).';

alter table eventos.eventos enable row level security;
alter table eventos.eventos force row level security;
alter table eventos.mudancas enable row level security;
alter table eventos.mudancas force row level security;
revoke all on table eventos.eventos, eventos.mudancas from public, anon, authenticated, service_role;
revoke all on sequence eventos.eventos_id_seq, eventos.mudancas_id_seq from public, anon, authenticated, service_role;

-- 2. Peças internas: ninguém executa por fora ------------------------------------------------------------------------

create function eventos.registrar_mudanca() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
declare v_campos jsonb := '{}';
begin
  if tg_op = 'UPDATE' then
    select coalesce(jsonb_object_agg(n.key, jsonb_build_object('de', a.value, 'para', n.value)), '{}') into v_campos
      from jsonb_each(to_jsonb(new)) n join jsonb_each(to_jsonb(old)) a on a.key = n.key
     where n.value is distinct from a.value;
    if v_campos = '{}' then
      return null;
    end if;
  end if;
  insert into eventos.mudancas (evento_id, tipo, campos, por, por_email)
  values (new.id, case tg_op when 'INSERT' then 'inclusao' else 'mudanca' end, v_campos, auth.uid(),
          (select lower(u.email) from auth.users u where u.id = auth.uid()));
  return null;
end $$;
create trigger eventos_registrar after insert or update on eventos.eventos
  for each row execute function eventos.registrar_mudanca();

create function eventos.exigir_membro() returns void
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'eventos: sem acesso' using errcode = '42501';
  end if;
end $$;

-- O evento com os campos de p_dados por cima. O texto entra sem espaço sobrando, e texto vazio vira nulo.
create function eventos.com_dados(p_evento eventos.eventos, p_dados jsonb) returns eventos.eventos
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; v_limpos jsonb;
begin
  if jsonb_typeof(p_dados) is distinct from 'object' then
    raise exception 'eventos: p_dados tem de ser um objeto' using errcode = '22P02';
  end if;
  if p_dados - array['nome', 'inicio', 'fim', 'previsto', 'cidade', 'uf', 'local', 'modalidade', 'segmento', 'outros_segmentos',
      'formato', 'perfil', 'organizador', 'link', 'data_origem', 'observacao', 'porta', 'porta_situacao', 'porta_link', 'prazo',
      'porta_conferida_em'] <> '{}' then
    raise exception 'eventos: p_dados com campo desconhecido' using errcode = '22P02';
  end if;
  -- sem isto, uma lista em cidade entraria como o texto ["Recife"]
  if exists (select 1 from jsonb_each(p_dados) d
              where jsonb_typeof(d.value) not in ('null', case d.key when 'outros_segmentos' then 'array' else 'string' end)) then
    raise exception 'eventos: p_dados com valor de outro tipo' using errcode = '22P02';
  end if;
  select coalesce(jsonb_object_agg(d.key, case when jsonb_typeof(d.value) = 'string'
           then to_jsonb(nullif(clipping.nome_limpo(d.value #>> '{}'), '')) else d.value end), '{}')
    into v_limpos from jsonb_each(p_dados) d;
  -- sem isto, "10/04/2027" entraria como 4 de outubro
  if exists (select 1 from jsonb_each_text(v_limpos) d where d.key in ('inicio', 'fim', 'prazo', 'porta_conferida_em')
               and d.value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') then
    raise exception 'eventos: data fora do formato AAAA-MM-DD' using errcode = '22007';
  end if;
  -- o que só existe com outro campo sai junto com ele; o que veio em p_dados fica por cima, e a tabela recusa se não couber
  if v_limpos ? 'porta' and v_limpos ->> 'porta' is null then
    v_limpos := '{"porta_situacao": null, "porta_link": null, "prazo": null}' || v_limpos;
  end if;
  if v_limpos ? 'inicio' and v_limpos ->> 'inicio' is null then
    v_limpos := '{"fim": null}' || v_limpos;
  elsif v_limpos ? 'inicio' then
    v_limpos := '{"previsto": null}' || v_limpos;
  end if;
  v := jsonb_populate_record(p_evento, v_limpos);
  v.outros_segmentos := coalesce(v.outros_segmentos, '{}');
  return v;
end $$;

-- Recusa se já houver em uso outro evento que seja este. É mais largo que o índice: cidade não informada de um dos lados também é o
-- mesmo evento.
create function eventos.recusar_repetido(p_evento eventos.eventos) returns void
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v_id bigint;
begin
  select e.id into v_id from eventos.eventos e
   where e.excluido_em is null and e.id is distinct from p_evento.id and lower(e.nome) = lower(p_evento.nome)
     and e.inicio is not distinct from p_evento.inicio and e.previsto is not distinct from p_evento.previsto
     and (e.cidade is null or p_evento.cidade is null or lower(e.cidade) = lower(p_evento.cidade))
   order by e.id limit 1;
  if v_id is not null then
    raise exception 'eventos: este evento já está na base' using errcode = '23505', detail = 'id ' || v_id;
  end if;
end $$;

-- 3. As rotas --------------------------------------------------------------------------------------------------------

-- A ordem é estável: o app lê em páginas.
create function eventos.listar_eventos(p_excluidos boolean default false) returns setof eventos.eventos
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  return query select e.* from eventos.eventos e where (e.excluido_em is not null) = coalesce(p_excluidos, false) order by e.id;
end $$;
comment on function eventos.listar_eventos(boolean) is
  'Os eventos em uso, por id; com p_excluidos, só os excluídos. Quem não é membro recebe 42501, e não uma lista vazia.';

create function eventos.listar_mudancas(p_evento bigint)
returns table (quando timestamptz, tipo text, campos jsonb, por_email text)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  return query select m.quando, m.tipo, m.campos, m.por_email from eventos.mudancas m where m.evento_id = p_evento order by m.id;
end $$;
comment on function eventos.listar_mudancas(bigint) is 'A história de um evento, da inclusão à última mudança. por_email nulo: não foi uma pessoa logada.';

create function eventos.incluir_evento(p_dados jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; v_id bigint;
begin
  perform eventos.exigir_membro();
  v.perfil := 'mercado';
  v := eventos.com_dados(v, p_dados);
  perform eventos.recusar_repetido(v);
  insert into eventos.eventos (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
      perfil, organizador, link, data_origem, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
  values (v.nome, v.inicio, v.fim, v.previsto, v.cidade, v.uf, v.local, v.modalidade, v.segmento, v.outros_segmentos, v.formato,
      v.perfil, v.organizador, v.link, v.data_origem, v.observacao, v.porta, v.porta_situacao, v.porta_link, v.prazo, v.porta_conferida_em)
  returning id into v_id;
  return v_id;
end $$;
comment on function eventos.incluir_evento(jsonb) is
  'Inclui à mão um evento que falta. Obrigatórios: nome e link. Repetido (mesmo nome, data e cidade): 23505, com o id no detalhe. Devolve o id.';

create function eventos.corrigir_evento(p_id bigint, p_dados jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; v_antes eventos.eventos;
begin
  perform eventos.exigir_membro();
  select e.* into v_antes from eventos.eventos e where e.id = p_id and e.excluido_em is null for update;
  if not found then
    raise exception 'eventos: evento inexistente' using errcode = 'P0002';
  end if;
  v := eventos.com_dados(v_antes, p_dados);
  -- só quando muda o que faz o repetido: um par que já estava na base não trava a correção dos outros campos
  if (lower(v.nome), v.inicio, v.previsto, lower(v.cidade))
     is distinct from (lower(v_antes.nome), v_antes.inicio, v_antes.previsto, lower(v_antes.cidade)) then
    perform eventos.recusar_repetido(v);
  end if;
  update eventos.eventos
     set (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
          perfil, organizador, link, data_origem, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
       = (v.nome, v.inicio, v.fim, v.previsto, v.cidade, v.uf, v.local, v.modalidade, v.segmento, v.outros_segmentos, v.formato,
          v.perfil, v.organizador, v.link, v.data_origem, v.observacao, v.porta, v.porta_situacao, v.porta_link, v.prazo, v.porta_conferida_em)
   where id = p_id;
  return p_id;
end $$;
comment on function eventos.corrigir_evento(bigint, jsonb) is
  'Corrige só os campos que vierem em p_dados; null limpa, e leva junto o que depende do campo. Dia de início apaga a previsão; previsão sobre um dia já publicado é recusada (23514): mande também inicio null. Repetido: 23505. Inexistente ou excluído: P0002. Devolve o id.';

create function eventos.acompanhar_evento(p_id bigint, p_acompanhar boolean) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  if p_acompanhar then
    -- uma marcação de cada vez, para a contagem enxergar a anterior
    perform pg_advisory_xact_lock(hashtextextended('eventos.acompanhar_evento', 0));
    if (select count(*) from eventos.eventos e where e.acompanhado and e.id <> p_id) >= 30 then
      raise exception 'eventos: já são 30 eventos acompanhados, tire um antes' using errcode = '54000';
    end if;
  end if;
  update eventos.eventos set acompanhado = p_acompanhar where id = p_id and excluido_em is null;
  if not found then
    raise exception 'eventos: evento inexistente' using errcode = 'P0002';
  end if;
  return p_id;
end $$;
comment on function eventos.acompanhar_evento(bigint, boolean) is
  'Põe ou tira um evento da releitura semanal. No máximo 30 ao mesmo tempo: o seguinte é recusado com 54000. Devolve o id.';

create function eventos.excluir_evento(p_id bigint, p_motivo text) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  update eventos.eventos
     set excluido_em = now(), motivo_exclusao = coalesce(clipping.nome_limpo(p_motivo), ''), acompanhado = false
   where id = p_id and excluido_em is null;
  if not found then
    raise exception 'eventos: evento inexistente' using errcode = 'P0002';
  end if;
  return p_id;
end $$;
comment on function eventos.excluir_evento(bigint, text) is
  'Tira um evento da lista e do acompanhamento, com o motivo (3 a 300 letras). Nada se apaga: restaurar_evento desfaz. Devolve o id.';

create function eventos.restaurar_evento(p_id bigint) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos;
begin
  perform eventos.exigir_membro();
  select e.* into v from eventos.eventos e where e.id = p_id and e.excluido_em is not null for update;
  if not found then
    raise exception 'eventos: não há evento excluído com esse id' using errcode = 'P0002';
  end if;
  perform eventos.recusar_repetido(v);
  update eventos.eventos set excluido_em = null, motivo_exclusao = null where id = p_id;
  return p_id;
end $$;
comment on function eventos.restaurar_evento(bigint) is
  'Desfaz a exclusão. O evento volta sem o acompanhamento. Se já houver outro igual em uso: 23505, com o id no detalhe. Devolve o id.';

-- 4. Quem executa o quê ----------------------------------------------------------------------------------------------

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p where p.pronamespace = 'eventos'::regnamespace loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;

grant execute on function eventos.listar_eventos(boolean) to authenticated;
grant execute on function eventos.listar_mudancas(bigint) to authenticated;
grant execute on function eventos.incluir_evento(jsonb) to authenticated;
grant execute on function eventos.corrigir_evento(bigint, jsonb) to authenticated;
grant execute on function eventos.acompanhar_evento(bigint, boolean) to authenticated;
grant execute on function eventos.excluir_evento(bigint, text) to authenticated;
grant execute on function eventos.restaurar_evento(bigint) to authenticated;
