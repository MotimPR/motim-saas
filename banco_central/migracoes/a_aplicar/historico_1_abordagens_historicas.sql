-- Histórico de abordagens de 2023 a 2026: Pipedrive, RD Station e Apollo antigo.
-- Nome no Supabase: historico_1_abordagens_historicas
--
-- Para que serve: o banco passa a saber quem já foi abordado antes da Central de
-- Controle, para ninguém ser abordado de novo sem querer. Decisões do growth em
-- 25/11/2026 (registradas no vault, em "Histórico de abordagens de 2023 a 2026 -
-- levantamento e desenho"):
--
--   1. O histórico fica numa tabela própria, com chaves próprias. Não cria
--      pessoa: cerca de 95% de quem está no histórico não existe no banco. Toda
--      pessoa que entrar depois casa sozinha, porque a ligação é feita na leitura
--      (perfil do LinkedIn, e-mail, id do Apollo ou do HubSpot), não na carga.
--   2. Uma linha por contato e canal, com a primeira data, a última e a
--      quantidade. Não guarda um toque por linha nem o texto de nada.
--   3. A regra dos 180 dias do S01 lê o histórico da própria pessoa. O histórico
--      não soma no teto de 2 pessoas por empresa: por empresa ele vira só aviso.
--   4. Quem foi abordado há mais de 180 dias continua na fila, com um aviso
--      (fonte, anos e canais). Descadastro e recusa de comunicação viram bloqueio
--      permanente, como um opt-out.
--   5. A fila da Direito USP passa a usar a mesma regra do S01: sai quem está no
--      piloto (como antes), quem recebeu toque da Central em 180 dias e quem tem
--      histórico em 180 dias. O aviso aparece na coluna de andamento da aba, que
--      já é da rotina; a aba continua com as mesmas colunas.
--
-- O que não faz: não grava dado nenhum (a carga é a função do item 6, chamada
-- depois, com o OK do growth), não cria pessoa nem empresa, não envia nada, não
-- gasta crédito e não mexe nas tabelas do repositório do outbound.
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_historico_1_abordagens_historicas.sql

-- 1. Tipo de carga -------------------------------------------------------------------

-- O check de cargas.tipo ganha 'historico'. A lista atual é lida do banco, porque
-- um dos valores foi omitido do repositório.
do $do$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
   where c.conname = 'cargas_tipo_check' and c.conrelid = 'banco_central.cargas'::regclass;
  if d is null then raise exception 'cargas_tipo_check não encontrado'; end if;
  if d !~ $q$'historico'::text$q$ then
    if d !~ $q$'manual'::text$q$ then raise exception 'cargas_tipo_check mudou de forma: %', d; end if;
    d := replace(d, $q$'manual'::text$q$, $q$'manual'::text, 'historico'::text$q$);
    alter table banco_central.cargas drop constraint cargas_tipo_check;
    execute 'alter table banco_central.cargas add constraint cargas_tipo_check ' || d;
  end if;
end $do$;

-- 2. Normalização das chaves de empresa ----------------------------------------------

create function banco_central.nome_empresa_norm(t text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select nullif(regexp_replace(
    translate(lower(coalesce(t, '')), 'áàâãäåéèêëíìîïóòôõöúùûüçñ', 'aaaaaaeeeeiiiiooooouuuucn'),
    '[^a-z0-9]', '', 'g'), '');
$$;
comment on function banco_central.nome_empresa_norm(text) is 'Nome de empresa para comparar: minúsculas, sem acento e só letras e números. Chave fraca: serve para aviso, não para bloqueio.';

create function banco_central.dominio_norm(t text) returns text
language sql immutable parallel safe set search_path = '' as $$
  select case when d ~ '^[a-z0-9-]+(\.[a-z0-9-]+)+$' then d end
  from (select split_part(split_part(split_part(
          regexp_replace(regexp_replace(lower(btrim(coalesce(t, ''))), '^[a-z]+://', ''), '^www\.', ''),
          '/', 1), '?', 1), ':', 1) as d) x;
$$;
comment on function banco_central.dominio_norm(text) is 'Domínio de um site ou de um e-mail para comparar: minúsculas, sem protocolo, sem www e sem caminho. Nulo quando não parece domínio.';

-- Domínios de e-mail pessoal: não dizem de que empresa a pessoa é.
create function banco_central.dominio_pessoal(t text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(t, '') = any (array['gmail.com','googlemail.com','hotmail.com','hotmail.com.br','outlook.com','outlook.com.br',
    'live.com','msn.com','yahoo.com','yahoo.com.br','ymail.com','icloud.com','me.com','mac.com','uol.com.br','bol.com.br',
    'terra.com.br','ig.com.br','globo.com','globomail.com','r7.com','zipmail.com.br','protonmail.com','proton.me','aol.com']);
$$;

-- 3. As tabelas ----------------------------------------------------------------------

create table banco_central.historico_contatos (
  id bigint generated always as identity primary key,
  fonte text not null check (fonte in ('pipedrive', 'rd_station', 'apollo')),
  id_na_fonte text not null check (btrim(id_na_fonte) <> ''),
  chave_linkedin text check (chave_linkedin like 'linkedin:%'),
  emails text[] not null default '{}',
  apollo_id text,
  hubspot_id text,
  empresa_nome text,
  empresa_nome_norm text generated always as (banco_central.nome_empresa_norm(empresa_nome)) stored,
  empresa_dominio text,
  empresa_linkedin text,
  bloqueio text check (bloqueio in ('descadastro', 'recusou_comunicacao')),
  carga_id bigint references banco_central.cargas(id),
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (fonte, id_na_fonte)
);
comment on table banco_central.historico_contatos is 'Quem aparece no histórico de abordagens de 2023 a 2026 (Pipedrive, RD Station e Apollo antigo), um registro por pessoa em cada fonte, só com as chaves para casar: perfil do LinkedIn, e-mails, ids e a empresa. Não é pessoa do banco e não vira uma: a ligação com pessoas e empresas é feita na leitura (v_historico_pessoa e v_abordagens_historicas_empresa). Guarda dado pessoal (e-mail e perfil). Fora da auditoria: cada lote fica registrado em cargas.';
comment on column banco_central.historico_contatos.id_na_fonte is 'Id da pessoa na fonte: o ID da pessoa no Pipedrive, o id do contato no Apollo, o e-mail em minúsculas na RD Station.';
comment on column banco_central.historico_contatos.chave_linkedin is 'O perfil no mesmo formato de pessoas.chave: linkedin:<slug>.';
comment on column banco_central.historico_contatos.emails is 'E-mails em minúsculas.';
comment on column banco_central.historico_contatos.empresa_linkedin is 'Slug da página da empresa no LinkedIn, como s01_slug_empresa devolve.';
comment on column banco_central.historico_contatos.bloqueio is 'descadastro (pediu para sair de uma sequência ou de um envio) ou recusou_comunicacao (base legal Recusado na RD Station). Vale como opt-out: tira a pessoa de qualquer fila, sem prazo.';

create index historico_contatos_linkedin on banco_central.historico_contatos (chave_linkedin) where chave_linkedin is not null;
create index historico_contatos_emails on banco_central.historico_contatos using gin (emails);
create index historico_contatos_apollo on banco_central.historico_contatos (apollo_id) where apollo_id is not null;
create index historico_contatos_hubspot on banco_central.historico_contatos (hubspot_id) where hubspot_id is not null;
create index historico_contatos_dominio on banco_central.historico_contatos (empresa_dominio) where empresa_dominio is not null;
create index historico_contatos_emp_linkedin on banco_central.historico_contatos (empresa_linkedin) where empresa_linkedin is not null;
create index historico_contatos_emp_nome on banco_central.historico_contatos (empresa_nome_norm) where empresa_nome_norm is not null;

create table banco_central.abordagens_historicas (
  id bigint generated always as identity primary key,
  contato_id bigint not null references banco_central.historico_contatos(id) on delete cascade,
  canal text not null check (canal in ('email', 'email_caixa', 'email_marketing', 'ligacao', 'whatsapp', 'linkedin',
                                       'followup', 'reuniao', 'proposta', 'negocio')),
  primeira_em date not null,
  ultima_em date not null,
  quantidade integer not null default 1 check (quantidade > 0),
  precisao text not null default 'medida' check (precisao in ('medida', 'ultima_data', 'inscricao', 'estimada')),
  detalhe text,
  carga_id bigint references banco_central.cargas(id),
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (contato_id, canal),
  check (primeira_em <= ultima_em)
);
comment on table banco_central.abordagens_historicas is 'O histórico de abordagens de 2023 a 2026, uma linha por contato do histórico e canal: primeira data, última data e quantidade. Serve para a regra dos 180 dias e para o aviso de quem já foi abordado; não guarda cada toque nem texto.';
comment on column banco_central.abordagens_historicas.canal is 'email (sequência ou e-mail registrado), email_caixa (e-mail pela caixa sincronizada, só com a última data), email_marketing (envio em massa da RD Station), ligacao, whatsapp, linkedin, followup (FUP do Pipedrive, sem canal), reuniao (briefing, fechamento ou no-show), proposta e negocio (a pessoa esteve num negócio do Pipedrive).';
comment on column banco_central.abordagens_historicas.precisao is 'medida (a data de cada toque é conhecida), ultima_data (só a última data é conhecida), inscricao (a data é a de entrada na sequência; os e-mails saem nos dias seguintes) ou estimada (o destinatário foi inferido, não lido).';
comment on column banco_central.abordagens_historicas.detalhe is 'De onde veio dentro da fonte (tipos de atividade, número de sequências, envios). Sem nome de pessoa.';

create index abordagens_historicas_ultima on banco_central.abordagens_historicas (ultima_em);

alter table banco_central.historico_contatos enable row level security;
alter table banco_central.abordagens_historicas enable row level security;
-- As duas tabelas ficam fora da auditoria, como a marcacoes_v0 (decisão do growth
-- em 25/11/2026). São dados de referência, gravados só pela função de carga, que
-- registra cada lote em cargas, com as contagens. Na auditoria, a carga inteira
-- seria uma segunda cópia de cerca de 22 mil linhas com e-mail e perfil, que a
-- exclusão por LGPD teria de limpar também.
comment on table banco_central.abordagens_historicas is 'O histórico de abordagens de 2023 a 2026, uma linha por contato do histórico e canal: primeira data, última data e quantidade. Serve para a regra dos 180 dias e para o aviso de quem já foi abordado; não guarda cada toque nem texto. Fora da auditoria: cada lote fica registrado em cargas.';

-- 4. A leitura -----------------------------------------------------------------------

-- Contato do histórico e pessoa do banco: casa pelo perfil do LinkedIn, por um
-- e-mail da pessoa, pelo id do Apollo ou pelo id do HubSpot. Só chave forte:
-- nome e empresa não casam pessoa.
create view banco_central.v_historico_pessoa with (security_invoker = true) as
select x.pessoa_id, x.contato_id, string_agg(distinct x.por, ', ' order by x.por) as casou_por
from (
  select p.id as pessoa_id, c.id as contato_id, 'linkedin'::text as por
    from banco_central.pessoas p
    join banco_central.historico_contatos c on c.chave_linkedin = p.chave
  union all
  select ct.pessoa_id, c.id, 'email'
    from banco_central.contatos ct
    join banco_central.historico_contatos c on c.emails @> array[lower(btrim(ct.valor))]
   where ct.tipo = 'email'
  union all
  select p.id, c.id, 'apollo_id'
    from banco_central.pessoas p
    join banco_central.historico_contatos c on c.apollo_id = p.apollo_id
  union all
  select p.id, c.id, 'hubspot_id'
    from banco_central.pessoas p
    join banco_central.historico_contatos c on c.hubspot_id = p.hubspot_id
) x
group by x.pessoa_id, x.contato_id;
comment on view banco_central.v_historico_pessoa is 'Liga cada pessoa do banco aos seus registros no histórico de abordagens, pelo perfil do LinkedIn, por e-mail, pelo id do Apollo ou do HubSpot. A ligação é feita na leitura: pessoa que entrar depois casa sozinha.';

-- O histórico de cada pessoa do banco, numa linha: última data (para os 180
-- dias), bloqueio e o aviso que aparece na fila.
create view banco_central.v_abordagens_historicas_pessoa with (security_invoker = true) as
select f.pessoa_id,
       min(f.primeira_em) as primeira_em, max(f.ultima_em) as ultima_em, sum(f.quantidade)::integer as quantidade,
       max(f.bloqueio) as bloqueio,
       string_agg(f.fonte, ', ' order by f.fonte) as fontes,
       'histórico: ' || string_agg(f.trecho, '; ' order by f.ultima_em desc nulls last, f.fonte) as aviso
from (
  select l.pessoa_id, c.fonte,
         min(a.primeira_em) as primeira_em, max(a.ultima_em) as ultima_em, coalesce(sum(a.quantidade), 0) as quantidade,
         max(c.bloqueio) as bloqueio,
         concat_ws(', ',
           nullif(concat_ws(' ',
             case c.fonte when 'pipedrive' then 'Pipedrive' when 'rd_station' then 'RD Station' when 'apollo' then 'Apollo' end,
             case when min(a.primeira_em) is null then null
                  when extract(year from min(a.primeira_em)) = extract(year from max(a.ultima_em)) then to_char(max(a.ultima_em), 'YYYY')
                  else to_char(min(a.primeira_em), 'YYYY') || ' a ' || to_char(max(a.ultima_em), 'YYYY') end,
             '(' || string_agg(distinct case a.canal
                      when 'email' then 'e-mail' when 'email_caixa' then 'e-mail pela caixa' when 'email_marketing' then 'e-mail marketing'
                      when 'ligacao' then 'ligação' when 'whatsapp' then 'WhatsApp' when 'linkedin' then 'LinkedIn'
                      when 'followup' then 'follow-up' when 'reuniao' then 'reunião' when 'proposta' then 'proposta'
                      when 'negocio' then 'negócio' end, ', ') || ')'), ''),
           case max(c.bloqueio) when 'descadastro' then 'pediu descadastro'
                                when 'recusou_comunicacao' then 'recusou receber comunicação' end) as trecho
  from banco_central.v_historico_pessoa l
  join banco_central.historico_contatos c on c.id = l.contato_id
  left join banco_central.abordagens_historicas a on a.contato_id = c.id
  group by l.pessoa_id, c.fonte
) f
group by f.pessoa_id;
comment on view banco_central.v_abordagens_historicas_pessoa is 'O histórico de abordagens de cada pessoa do banco (Pipedrive, RD Station e Apollo antigo): primeira e última data, quantidade, bloqueio (descadastro ou recusa, que vale como opt-out) e o aviso que aparece nas filas, com fonte, anos e canais.';

-- O histórico por empresa: quantas pessoas da empresa já foram abordadas e
-- quando. Casa pela página do LinkedIn, pelo domínio ou, por último, pelo nome
-- (chave fraca, dita no aviso). É só aviso: não tira ninguém de fila.
create view banco_central.v_abordagens_historicas_empresa with (security_invoker = true) as
with casa as (
  select e.id as empresa_id, c.id as contato_id, 1 as forca
    from banco_central.empresas e
    join banco_central.historico_contatos c on 'linkedin:' || c.empresa_linkedin = e.chave
  union all
  select e.id, c.id, 1
    from banco_central.empresas e
    join banco_central.historico_contatos c on c.empresa_linkedin = banco_central.s01_slug_empresa(e.linkedin_url)
  union all
  select e.id, c.id, 2
    from banco_central.empresas e
    join banco_central.historico_contatos c on c.empresa_dominio = banco_central.dominio_norm(e.dominio)
  union all
  select e.id, c.id, 3
    from banco_central.empresas e
    join banco_central.historico_contatos c on c.empresa_nome_norm = banco_central.nome_empresa_norm(e.nome)
   where length(c.empresa_nome_norm) >= 4
), par as (
  select empresa_id, contato_id, min(forca) as forca from casa group by empresa_id, contato_id
), f as (
  select p.empresa_id, c.fonte, count(distinct c.id) as pessoas, min(p.forca) as forca,
         min(a.primeira_em) as primeira_em, max(a.ultima_em) as ultima_em
  from par p
  join banco_central.historico_contatos c on c.id = p.contato_id
  join banco_central.abordagens_historicas a on a.contato_id = c.id
  group by p.empresa_id, c.fonte
)
select f.empresa_id,
       sum(f.pessoas)::integer as pessoas, min(f.primeira_em) as primeira_em, max(f.ultima_em) as ultima_em,
       case min(f.forca) when 1 then 'linkedin' when 2 then 'dominio' else 'nome' end as casou_por,
       'empresa já abordada: ' || string_agg(
         concat_ws(' ',
           case f.fonte when 'pipedrive' then 'Pipedrive' when 'rd_station' then 'RD Station' when 'apollo' then 'Apollo' end,
           case when extract(year from f.primeira_em) = extract(year from f.ultima_em) then to_char(f.ultima_em, 'YYYY')
                else to_char(f.primeira_em, 'YYYY') || ' a ' || to_char(f.ultima_em, 'YYYY') end)
         || ', ' || f.pessoas || case when f.pessoas = 1 then ' pessoa' else ' pessoas' end,
         '; ' order by f.ultima_em desc, f.fonte)
       || case when min(f.forca) = 3 then ' (empresa casada só pelo nome)' else '' end as aviso
from f
group by f.empresa_id;
comment on view banco_central.v_abordagens_historicas_empresa is 'O histórico de abordagens por empresa do banco: quantas pessoas do histórico eram da empresa, de quando a quando e por qual chave a empresa casou (página do LinkedIn, domínio ou nome). É aviso para a fila: não soma no teto de 2 pessoas por empresa e não tira ninguém.';

-- Quem foi abordado nos últimos 180 dias, por qualquer caminho: a tabela antiga,
-- os toques enviados do repositório, a marca de abordado nas listas, os sinais
-- enviados e o histórico. É a leitura da fila da Direito USP; o S01 tem a sua,
-- dentro da v_s01_avaliacao, porque precisa saber de qual sinal veio o envio.
create view banco_central.v_abordados_180d with (security_invoker = true) as
select a.pessoa_id, 'abordagens'::text as origem from banco_central.abordagens a
 where a.enviado_em >= now() - interval '180 days'
union
select i.pessoa_id, 'toques' from banco_central.v_toques tq
  join banco_central.v_inscricoes i on i.id = tq.inscricao_id
 where tq.envio = 'enviado' and tq.enviado_em >= now() - interval '180 days' and i.pessoa_id is not null
union
select pl.pessoa_id, 'lista' from banco_central.pessoa_lista pl
 where pl.abordado_em >= now() - interval '180 days'
union
select s.pessoa_id, 'sinal' from banco_central.sinais s
 where s.situacao = 'enviado' and s.excluido_em is null and s.atualizado_em >= now() - interval '180 days' and s.pessoa_id is not null
union
select h.pessoa_id, 'historico' from banco_central.v_abordagens_historicas_pessoa h
 where h.ultima_em >= current_date - 180;
comment on view banco_central.v_abordados_180d is 'Pessoas abordadas nos últimos 180 dias e por qual caminho: abordagens (tabela antiga), toques enviados do repositório, marca de abordado nas listas, sinais enviados e histórico de 2023 a 2026.';

-- 5. As filas ------------------------------------------------------------------------

-- S01: a mesma visão, com três mudanças. O histórico da própria pessoa em 180
-- dias conta como abordagem (motivo abordado_nos_ultimos_180_dias); o bloqueio do
-- histórico conta como pedido para não ser abordado; e duas colunas novas no
-- fim, historico_pessoa e historico_empresa, com o aviso. O teto de 2 pessoas
-- por empresa continua contando só a Central, as listas e os sinais.
create or replace view banco_central.v_s01_avaliacao with (security_invoker = true) as
with abordadas as (
  -- pessoas abordadas nos últimos 180 dias: o que havia antes do repositório
  -- (abordagens e pessoa_lista), os toques enviados do repositório e os sinais
  -- enviados. sinal_id diz de qual sinal veio o envio, para o próprio sinal não
  -- se barrar.
  select a.pessoa_id, null::bigint as sinal_id from banco_central.abordagens a where a.enviado_em >= now() - interval '180 days'
  union
  select i.pessoa_id, tq.sinal_id from banco_central.v_toques tq join banco_central.v_inscricoes i on i.id = tq.inscricao_id
   where tq.envio = 'enviado' and tq.enviado_em >= now() - interval '180 days' and i.pessoa_id is not null
  union
  select pl.pessoa_id, null::bigint from banco_central.pessoa_lista pl where pl.abordado_em >= now() - interval '180 days'
  union
  select s2.pessoa_id, s2.id from banco_central.sinais s2
   where s2.situacao = 'enviado' and s2.excluido_em is null and s2.atualizado_em >= now() - interval '180 days' and s2.pessoa_id is not null
), base as (
  select s.id as sinal_id, s.pessoa_id, s.empresa_id, s.situacao, s.subtipo, s.data, s.valido_ate, s.pontos,
         s.fonte, s.fontes_extra, s.confianca, s.detalhes,
         (current_date - s.data) as dias_no_cargo,
         coalesce(s.detalhes ->> 'cargo_novo', pe.cargo) as cargo_novo,
         c.nivel, c.subarea,
         e.icp, e.situacao_hubspot,
         -- opt-out, pedido de exclusão ou bloqueio no histórico (descadastro ou recusa)
         coalesce(pe.opt_out, false) or pe.excluido_motivo is not null or hp.bloqueio is not null as fora_por_pedido,
         -- entrou só pelo endereço do Sales Navigator: o perfil público ainda não foi lido
         (pe.id is not null and pe.chave like 'salesnav:%') as sem_perfil_publico,
         (s.situacao <> 'enviado'
          and (exists (select 1 from abordadas a where a.pessoa_id = s.pessoa_id and a.sinal_id is distinct from s.id)
               -- o histórico de 2023 a 2026 barra a própria pessoa, sem somar no teto da empresa
               or coalesce(hp.ultima_em >= current_date - 180, false))) as abordado_180d,
         hp.aviso as historico_pessoa, he.aviso as historico_empresa,
         (s.detalhes ->> 'tem_superior')::boolean as superior_lido,
         sup.no_banco as superior_no_banco, sup.recente as superior_recente,
         (select count(distinct a.pessoa_id) from abordadas a join banco_central.pessoas p2 on p2.id = a.pessoa_id
           where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id) as outras_abordadas_na_empresa
  from banco_central.sinais s
  join banco_central.empresas e on e.id = s.empresa_id
  left join banco_central.pessoas pe on pe.id = s.pessoa_id
  left join banco_central.v_abordagens_historicas_pessoa hp on hp.pessoa_id = s.pessoa_id
  left join banco_central.v_abordagens_historicas_empresa he on he.empresa_id = s.empresa_id
  cross join lateral banco_central.s01_classifica_cargo(coalesce(s.detalhes ->> 'cargo_novo', pe.cargo)) c
  -- quem está acima, só na empresa do sinal. "Recente" é quem começou na empresa
  -- de 90 dias antes do sinal para cá: esse está lá de fato. Líder mais antigo
  -- ou sem data pode ser justamente quem saiu.
  cross join lateral (
    select count(*) > 0 as no_banco,
           coalesce(bool_or(exists (
             select 1 from banco_central.vinculos v
              where v.pessoa_id = p2.id and v.empresa_id = s.empresa_id and v.atual and v.inicio >= s.data - 90)), false) as recente
    from banco_central.pessoas p2
    cross join lateral banco_central.s01_classifica_cargo(p2.cargo) c2
    where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id
      and c2.nivel in ('c_level', 'vp', 'diretor') and not c2.subarea
      and p2.excluido_motivo is null and not p2.opt_out
  ) sup
  where s.codigo_sinal = 'S01' and s.excluido_em is null
), regra as (
  select b.*,
    -- o que o Cowork leu vale; sem leitura, só o superior recente tira da fila
    coalesce(b.superior_lido, b.superior_recente) as tem_superior,
    (b.nivel in ('c_level', 'vp', 'diretor') and not b.subarea) as topo
  from base b
), motivo as (
  select r.*,
    (r.superior_lido is null and r.superior_no_banco and not r.superior_recente and r.nivel is not null and not r.topo) as conferir_lideranca,
    case
      when r.pessoa_id is null then 'sem_pessoa'
      when r.fora_por_pedido then 'pediu_para_nao_ser_abordado'
      when r.situacao = 'descartado' then 'descartado'
      when r.nivel is null then 'cargo_fora_da_regra'
      when not (r.topo or not r.tem_superior) then 'nao_lidera_a_area'
      when r.data < current_date - 90 or r.valido_ate < current_date or r.situacao = 'expirado' then 'fora_da_janela_de_90_dias'
      when r.data > current_date then 'data_no_futuro'
      when r.icp is distinct from 'sim' then 'empresa_fora_do_icp_ou_sem_porte'
      when r.situacao_hubspot = 'cliente' then 'cliente_ativo'
      when r.situacao_hubspot = 'negociacao_aberta' then 'negociacao_aberta'
      when r.sem_perfil_publico then 'sem_perfil_publico_lido'
      when r.abordado_180d then 'abordado_nos_ultimos_180_dias'
    end as motivo_regra
  from regra r
), ordem as (
  select m.*,
    (m.motivo_regra is null and m.situacao <> 'enviado') as candidato,
    -- a vez na empresa só entre os candidatos; quem já foi abordado conta à parte
    row_number() over (
      partition by m.empresa_id, (m.motivo_regra is null and m.situacao <> 'enviado')
      order by case m.nivel when 'c_level' then 1 when 'vp' then 2 when 'diretor' then 3 when 'head' then 4 else 5 end,
               m.subarea, m.data desc, m.sinal_id) as ordem_na_empresa
  from motivo m
)
select o.sinal_id, o.pessoa_id, o.empresa_id, o.detalhes ->> 'universo' as universo, o.situacao, o.subtipo,
       o.data, o.dias_no_cargo, o.valido_ate, o.cargo_novo, o.nivel, o.subarea, o.tem_superior, o.conferir_lideranca,
       o.fonte, o.fontes_extra, o.confianca, o.pontos,
       o.detalhes ->> 'tipo_troca' as tipo_troca,
       o.outras_abordadas_na_empresa,
       case when o.candidato then o.ordem_na_empresa end as ordem_na_empresa,
       coalesce(o.motivo_regra,
                case when o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa > 2 then 'mais_de_2_pessoas_na_empresa' end) as motivo_fora,
       (o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa <= 2) as elegivel,
       -- soma pontos na conta: a troca vale como "por que agora" mesmo com a
       -- pessoa já abordada ou sendo a terceira da empresa
       (o.situacao <> 'acompanhar'
        and coalesce(o.motivo_regra, '') in ('', 'cliente_ativo', 'negociacao_aberta', 'sem_perfil_publico_lido', 'abordado_nos_ultimos_180_dias')) as pontua,
       o.historico_pessoa, o.historico_empresa
from ordem o;


comment on view banco_central.v_s01_avaliacao is 'A regra do S01 aplicada a cada sinal: sem opt-out nem bloqueio no histórico, cargo de liderança, lidera a área, janela de 90 dias, empresa no ICP, fora de cliente e de negociação aberta, com o perfil público lido, sem abordagem em 180 dias (Central, listas, sinais e o histórico de 2023 a 2026) e no máximo 2 pessoas por empresa (os candidatos em ordem de nível, mais quem já foi abordado pela Central; o histórico não soma aqui). motivo_fora diz o primeiro motivo de saída; conferir_lideranca marca o head ou gerente que tem um líder mais antigo no banco sem leitura de quem está acima; pontua diz se o sinal soma na pontuação da conta; historico_pessoa e historico_empresa trazem o aviso de quem já foi abordado antes.';

-- A fila do S01 ganha as duas colunas de aviso, no fim.
create or replace view banco_central.v_s01_fila with (security_invoker = true) as
select a.sinal_id, a.situacao, coalesce(pc.pontos, 0) as pontos_conta, a.data as data_evento, a.dias_no_cargo, a.valido_ate,
       e.nome as empresa, e.setor, e.porte_faixa, a.universo,
       pe.nome as pessoa, a.cargo_novo, a.nivel, a.tipo_troca, a.subtipo, a.confianca,
       a.fonte, a.fontes_extra, s.evidencia_trecho, s.evidencia_url,
       a.motivo_fora, a.conferir_lideranca,
       s.detalhes ->> 'empresa_casada_por' as empresa_casada_por,
       s.detalhes ->> 'grau_ceo' as grau_ceo,
       re.id as email_rascunho_id, re.versao as email_versao, re.assunto as email_assunto, re.texto as email_texto,
       re.palavras as email_palavras, re.case_usado, re.case_tipo,
       re.status as email_status, re.comentario_gaba as email_comentario_gaba, re.conferido_em as email_conferido_em,
       (re.status = 'aprovado' and re.conferido_em is not null) as email_pronto, re.enviado_em as email_enviado_em,
       rl.id as linkedin_rascunho_id, rl.texto as linkedin_texto, rl.caracteres as linkedin_caracteres,
       rl.status as linkedin_status, rl.comentario_gaba as linkedin_comentario_gaba, rl.conferido_em as linkedin_conferido_em,
       (rl.status = 'aprovado' and rl.conferido_em is not null) as linkedin_pronto, rl.enviado_em as linkedin_enviado_em,
       a.historico_pessoa, a.historico_empresa
from banco_central.v_s01_avaliacao a
join banco_central.sinais s on s.id = a.sinal_id
join banco_central.empresas e on e.id = a.empresa_id
join banco_central.pessoas pe on pe.id = a.pessoa_id
left join banco_central.v_pontuacao_conta pc on pc.empresa_id = a.empresa_id
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'email' and r.excluido_em is null
                    order by r.versao desc limit 1) re on true
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'linkedin' and r.excluido_em is null
                    order by r.versao desc limit 1) rl on true
where (a.elegivel and a.situacao in ('novo', 'rascunho', 'em_revisao', 'ajustar', 'aprovado'))
   or a.situacao = 'enviado';

-- Direito USP: a fila passa a usar a mesma leitura de abordagem do S01. Quem está
-- na tabela antiga (o piloto) continua fora, sem prazo, como antes; entra quem
-- recebeu toque da Central, tem sinal enviado ou tem histórico nos últimos 180
-- dias. O bloqueio do histórico vale como opt-out. As colunas não mudam.
do $do$
declare d text; n1 int; n2 int;
begin
  d := pg_get_viewdef('banco_central.v_fila_direito_usp'::regclass, true);
  n1 := (select count(*) from regexp_matches(d, $q$\(EXISTS \( SELECT 1\s+FROM banco_central\.abordagens a\s+WHERE \(?a\.pessoa_id = p\.id\)?\)\) AS ja_abordado$q$, 'g'));
  n2 := (select count(*) from regexp_matches(d, $q$\mp\.opt_out,$q$, 'g'));
  if n1 <> 1 or n2 <> 1 then raise exception 'v_fila_direito_usp: trechos não encontrados: % %', n1, n2; end if;
  d := regexp_replace(d, $q$\(EXISTS \( SELECT 1\s+FROM banco_central\.abordagens a\s+WHERE \(?a\.pessoa_id = p\.id\)?\)\) AS ja_abordado$q$,
    $q$((EXISTS ( SELECT 1 FROM banco_central.abordagens a WHERE a.pessoa_id = p.id)) OR (EXISTS ( SELECT 1 FROM banco_central.v_abordados_180d ab WHERE ab.pessoa_id = p.id))) AS ja_abordado$q$);
  d := regexp_replace(d, $q$\mp\.opt_out,$q$,
    $q$(COALESCE(p.opt_out, false) OR (EXISTS ( SELECT 1 FROM banco_central.v_abordagens_historicas_pessoa hb WHERE hb.pessoa_id = p.id AND hb.bloqueio IS NOT NULL))) AS opt_out,$q$);
  execute 'create or replace view banco_central.v_fila_direito_usp with (security_invoker = true) as ' || d;
end $do$;
comment on column banco_central.v_fila_direito_usp.ja_abordado is 'Está na tabela antiga de abordagens (o piloto, sem prazo) ou foi abordada nos últimos 180 dias por qualquer caminho (v_abordados_180d: toques da Central, listas, sinais enviados e o histórico de 2023 a 2026).';
comment on column banco_central.v_fila_direito_usp.opt_out is 'Opt-out da pessoa ou bloqueio no histórico (descadastro ou recusa de comunicação).';

-- A aba [Fila] Direito USP: a coluna de andamento, que é da rotina, passa a
-- trazer também o aviso do histórico da pessoa e o da empresa. A aba continua
-- com as mesmas 78 colunas.
do $do$
declare d text; n1 int;
begin
  d := pg_get_viewdef('banco_central.v_aba_usp_novembro'::regclass, true);
  n1 := (select count(*) from regexp_matches(d, $q$COALESCE\(andamento, ''::text\)$q$, 'g'));
  if n1 <> 1 then raise exception 'v_aba_usp_novembro: trecho não encontrado: %', n1; end if;
  d := replace(d, $q$COALESCE(andamento, ''::text)$q$,
    $q$concat_ws(' | '::text, NULLIF(andamento, ''::text), ( SELECT hp.aviso FROM banco_central.v_abordagens_historicas_pessoa hp WHERE hp.pessoa_id = v.id), ( SELECT he.aviso FROM banco_central.v_abordagens_historicas_empresa he WHERE he.empresa_id = v.emp))$q$);
  execute 'create or replace view banco_central.v_aba_usp_novembro with (security_invoker = true) as ' || d;
end $do$;

-- 6. A carga -------------------------------------------------------------------------

-- Grava um lote do histórico. p:
--   { "fonte": "pipedrive" | "rd_station" | "apollo", "lote": "<texto livre>",
--     "contatos": [ { "id": "<id na fonte>", "linkedin": "<endereço do perfil ou slug>",
--                     "emails": ["..."], "apollo_id": "...", "hubspot_id": "...",
--                     "empresa": "<nome>", "dominio": "<site ou domínio>", "empresa_linkedin": "<endereço ou slug>",
--                     "bloqueio": "descadastro" | "recusou_comunicacao",
--                     "abordagens": [ { "canal": "...", "primeira_em": "AAAA-MM-DD", "ultima_em": "AAAA-MM-DD",
--                                       "quantidade": 1, "precisao": "medida", "detalhe": "..." } ] } ] }
-- Pode rodar de novo com o mesmo lote sem duplicar: o contato casa por fonte e
-- id, a abordagem por contato e canal, e o que vier substitui o que havia. O
-- bloqueio nunca é desfeito por uma recarga. Quem tem lápide não entra. Não cria
-- pessoa nem empresa. Devolve só contagens.
create function banco_central.carga_abordagens_historicas(p jsonb, p_carga_id bigint default null, p_por text default 'carga do histórico')
returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_fonte text := p ->> 'fonte';
  v_carga bigint := p_carga_id;
  c jsonb; a jsonb;
  v_id bigint; v_existia boolean; v_mudou bigint;
  v_li text; v_chave text; v_emails text[]; v_dom text; v_emp_li text; v_emp text; v_bloq text;
  v_pri date; v_ult date; v_qtd int;
  n_lidos int := 0; n_novos int := 0; n_atualizados int := 0; n_iguais int := 0;
  n_sem_chave int := 0; n_lapide int := 0; n_bloqueios int := 0;
  n_ab_novas int := 0; n_ab_atualizadas int := 0; n_ab_iguais int := 0; n_ab_recusadas int := 0;
  v_res jsonb;
begin
  if v_fonte is null or v_fonte not in ('pipedrive', 'rd_station', 'apollo') then
    raise exception 'fonte inválida: %', coalesce(v_fonte, '(vazia)');
  end if;
  if jsonb_typeof(p -> 'contatos') is distinct from 'array' then raise exception 'falta a lista de contatos'; end if;
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem está carregando'; end if;
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', 'historico-' || v_fonte, true);
  if v_carga is null then
    insert into banco_central.cargas (tipo, abas, observacao)
    values ('historico', array[v_fonte], coalesce(p ->> 'lote', 'histórico de abordagens: ' || v_fonte))
    returning id into v_carga;
  elsif not exists (select 1 from banco_central.cargas g where g.id = v_carga and g.tipo = 'historico') then
    raise exception 'a carga % não existe ou não é do histórico', v_carga;
  end if;
  perform set_config('app.carga_id', v_carga::text, true);

  for c in select x from jsonb_array_elements(p -> 'contatos') x loop
    n_lidos := n_lidos + 1;
    if nullif(btrim(coalesce(c ->> 'id', '')), '') is null then raise exception 'contato % sem id na fonte', n_lidos; end if;

    -- as chaves, no formato do banco
    v_li := nullif(btrim(coalesce(c ->> 'linkedin', '')), '');
    v_li := case when v_li ~ '/' then substring(v_li from '/(?:in|pub)/([^/?#[:space:]]+)') else v_li end;
    v_chave := 'linkedin:' || nullif(banco_central.slug_pct(v_li), '');
    select coalesce(array_agg(distinct e order by e), '{}') into v_emails
      from (select lower(btrim(x)) as e from jsonb_array_elements_text(
              case when jsonb_typeof(c -> 'emails') = 'array' then c -> 'emails' else '[]'::jsonb end) x) y
     where e ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$';
    v_emp := nullif(btrim(coalesce(c ->> 'empresa', '')), '');
    v_dom := banco_central.dominio_norm(c ->> 'dominio');
    if v_dom is null and cardinality(v_emails) > 0 then
      -- sem site, o domínio do primeiro e-mail que não é pessoal
      select banco_central.dominio_norm(split_part(e, '@', 2)) into v_dom from unnest(v_emails) e
       where not banco_central.dominio_pessoal(split_part(e, '@', 2)) order by e limit 1;
    end if;
    if banco_central.dominio_pessoal(v_dom) then v_dom := null; end if;
    v_emp_li := nullif(btrim(coalesce(c ->> 'empresa_linkedin', '')), '');
    v_emp_li := case when v_emp_li ~ '/' then banco_central.s01_slug_empresa(v_emp_li) else nullif(banco_central.slug_pct(v_emp_li), '') end;
    v_bloq := nullif(c ->> 'bloqueio', '');
    if v_bloq is not null and v_bloq not in ('descadastro', 'recusou_comunicacao') then
      raise exception 'contato %: bloqueio inválido: %', n_lidos, v_bloq;
    end if;

    -- sem nenhuma chave de pessoa nem de empresa, o registro não serve para nada
    if v_chave is null and cardinality(v_emails) = 0 and nullif(c ->> 'apollo_id', '') is null and nullif(c ->> 'hubspot_id', '') is null
       and v_emp is null and v_dom is null and v_emp_li is null then
      n_sem_chave := n_sem_chave + 1; continue;
    end if;

    -- quem pediu para sair do banco não volta pelo histórico
    if exists (select 1 from banco_central.lapides l
                where l.chave_hash = encode(sha256(convert_to(coalesce(v_chave, ''), 'UTF8')), 'hex')
                   or l.chave_hash in (select encode(sha256(convert_to('email:' || e, 'UTF8')), 'hex') from unnest(v_emails) e)) then
      n_lapide := n_lapide + 1; continue;
    end if;

    select h.id into v_id from banco_central.historico_contatos h where h.fonte = v_fonte and h.id_na_fonte = btrim(c ->> 'id');
    v_existia := found;
    if not v_existia then
      insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, emails, apollo_id, hubspot_id,
                                                    empresa_nome, empresa_dominio, empresa_linkedin, bloqueio, carga_id)
      values (v_fonte, btrim(c ->> 'id'), v_chave, v_emails, nullif(c ->> 'apollo_id', ''), nullif(c ->> 'hubspot_id', ''),
              v_emp, v_dom, v_emp_li, v_bloq, v_carga)
      returning id into v_id;
      n_novos := n_novos + 1;
    else
      update banco_central.historico_contatos h set
        chave_linkedin = coalesce(v_chave, h.chave_linkedin),
        emails = (select coalesce(array_agg(distinct e order by e), '{}') from unnest(h.emails || v_emails) e),
        apollo_id = coalesce(nullif(c ->> 'apollo_id', ''), h.apollo_id),
        hubspot_id = coalesce(nullif(c ->> 'hubspot_id', ''), h.hubspot_id),
        empresa_nome = coalesce(v_emp, h.empresa_nome),
        empresa_dominio = coalesce(v_dom, h.empresa_dominio),
        empresa_linkedin = coalesce(v_emp_li, h.empresa_linkedin),
        bloqueio = coalesce(h.bloqueio, v_bloq),
        carga_id = v_carga, atualizado_em = now()
      where h.id = v_id
        and (h.chave_linkedin, h.emails, h.apollo_id, h.hubspot_id, h.empresa_nome, h.empresa_dominio, h.empresa_linkedin, h.bloqueio)
            is distinct from
            (coalesce(v_chave, h.chave_linkedin),
             (select coalesce(array_agg(distinct e order by e), '{}') from unnest(h.emails || v_emails) e),
             coalesce(nullif(c ->> 'apollo_id', ''), h.apollo_id), coalesce(nullif(c ->> 'hubspot_id', ''), h.hubspot_id),
             coalesce(v_emp, h.empresa_nome), coalesce(v_dom, h.empresa_dominio), coalesce(v_emp_li, h.empresa_linkedin),
             coalesce(h.bloqueio, v_bloq));
      get diagnostics v_mudou = row_count;
      if v_mudou > 0 then n_atualizados := n_atualizados + 1; else n_iguais := n_iguais + 1; end if;
    end if;
    if v_bloq is not null then n_bloqueios := n_bloqueios + 1; end if;

    for a in select x from jsonb_array_elements(
               case when jsonb_typeof(c -> 'abordagens') = 'array' then c -> 'abordagens' else '[]'::jsonb end) x loop
      v_ult := (a ->> 'ultima_em')::date;
      v_pri := coalesce((a ->> 'primeira_em')::date, v_ult);
      v_qtd := coalesce((a ->> 'quantidade')::int, 1);
      -- data no futuro, fora de ordem ou sem data: a linha não entra e a contagem diz
      if v_ult is null or v_ult > current_date or v_pri > v_ult or v_qtd < 1 then
        n_ab_recusadas := n_ab_recusadas + 1; continue;
      end if;
      if exists (select 1 from banco_central.abordagens_historicas ah where ah.contato_id = v_id and ah.canal = a ->> 'canal') then
        update banco_central.abordagens_historicas ah set
          primeira_em = v_pri, ultima_em = v_ult, quantidade = v_qtd,
          precisao = coalesce(a ->> 'precisao', 'medida'), detalhe = nullif(a ->> 'detalhe', ''),
          carga_id = v_carga, atualizado_em = now()
        where ah.contato_id = v_id and ah.canal = a ->> 'canal'
          and (ah.primeira_em, ah.ultima_em, ah.quantidade, ah.precisao, ah.detalhe)
              is distinct from (v_pri, v_ult, v_qtd, coalesce(a ->> 'precisao', 'medida'), nullif(a ->> 'detalhe', ''));
        get diagnostics v_mudou = row_count;
        if v_mudou > 0 then n_ab_atualizadas := n_ab_atualizadas + 1; else n_ab_iguais := n_ab_iguais + 1; end if;
      else
        insert into banco_central.abordagens_historicas (contato_id, canal, primeira_em, ultima_em, quantidade, precisao, detalhe, carga_id)
        values (v_id, a ->> 'canal', v_pri, v_ult, v_qtd, coalesce(a ->> 'precisao', 'medida'), nullif(a ->> 'detalhe', ''), v_carga);
        n_ab_novas := n_ab_novas + 1;
      end if;
    end loop;
  end loop;

  v_res := jsonb_build_object(
    'carga_id', v_carga, 'fonte', v_fonte, 'contatos_lidos', n_lidos,
    'contatos_novos', n_novos, 'contatos_atualizados', n_atualizados, 'contatos_iguais', n_iguais,
    'sem_chave', n_sem_chave, 'fora_por_lapide', n_lapide, 'com_bloqueio', n_bloqueios,
    'abordagens_novas', n_ab_novas, 'abordagens_atualizadas', n_ab_atualizadas, 'abordagens_iguais', n_ab_iguais,
    'abordagens_recusadas', n_ab_recusadas);
  update banco_central.cargas g set
    terminada_em = now(),
    situacao = case when n_ab_recusadas > 0 then 'com_divergencia' when g.situacao = 'com_divergencia' then g.situacao else 'ok' end,
    resumo = jsonb_build_object('lotes', coalesce(g.resumo -> 'lotes', '[]'::jsonb) || jsonb_build_array(v_res - 'carga_id'))
  where g.id = v_carga;
  return v_res;
end;
$$;
comment on function banco_central.carga_abordagens_historicas(jsonb, bigint, text) is 'Grava um lote do histórico de abordagens de 2023 a 2026 (Pipedrive, RD Station ou Apollo antigo) em historico_contatos e abordagens_historicas. Roda de novo sem duplicar; o que vier substitui o que havia, e o bloqueio nunca é desfeito. Quem tem lápide não entra. Não cria pessoa nem empresa. Devolve só contagens e registra a carga em cargas, com o tipo historico.';

-- 7. Conferência ---------------------------------------------------------------------

-- O histórico por fonte, só com contagens: para conferir a carga e para o vault.
create view banco_central.v_historico_resumo with (security_invoker = true) as
select c.fonte,
       count(*) as contatos,
       count(*) filter (where c.chave_linkedin is not null) as com_linkedin,
       count(*) filter (where cardinality(c.emails) > 0) as com_email,
       count(*) filter (where c.chave_linkedin is null and cardinality(c.emails) = 0) as so_com_empresa,
       count(*) filter (where c.bloqueio is not null) as com_bloqueio,
       count(*) filter (where ab.contato_id is not null) as com_abordagem,
       coalesce(sum(ab.quantidade), 0)::bigint as abordagens,
       min(ab.primeira_em) as primeira_em, max(ab.ultima_em) as ultima_em,
       count(*) filter (where ab.ultima_em >= current_date - 180) as contatos_em_180_dias,
       (select count(distinct l.pessoa_id) from banco_central.v_historico_pessoa l
         join banco_central.historico_contatos c2 on c2.id = l.contato_id where c2.fonte = c.fonte) as pessoas_do_banco,
       (select count(distinct l.pessoa_id) from banco_central.v_historico_pessoa l
         join banco_central.historico_contatos c2 on c2.id = l.contato_id
         join banco_central.abordagens_historicas a2 on a2.contato_id = c2.id
        where c2.fonte = c.fonte and a2.ultima_em >= current_date - 180) as pessoas_do_banco_em_180_dias
from banco_central.historico_contatos c
left join (select a.contato_id, sum(a.quantidade) as quantidade, min(a.primeira_em) as primeira_em, max(a.ultima_em) as ultima_em
             from banco_central.abordagens_historicas a group by a.contato_id) ab on ab.contato_id = c.id
group by c.fonte;
comment on view banco_central.v_historico_resumo is 'O histórico de abordagens por fonte, só com contagens: contatos, chaves, bloqueios, abordagens, período, quantos estão na janela de 180 dias e quantas pessoas do banco casam. Não tem coluna de texto por onde levar nome.';

-- 8. Permissões ----------------------------------------------------------------------

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
