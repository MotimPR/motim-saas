-- SaaS da MOTIM, Links de PR, parte 1: veículos, matérias e a checagem de link vivo no banco (MOT-430).
-- Nome no Supabase: saas_clipping_1_materias_e_checagens. Vem depois da saas_geo_4 (MOT-424): usa saas.e_membro().
--
-- Por quê: as matérias conquistadas pelo time de PR estão só no arquivo config/geo/links/<marca>.toml do repositório
-- (650 da MOTIM, PR 56), sem tabela no banco e sem saber se cada página ainda abre. O PRD do SaaS, seção 4, propõe o
-- cadastro com veículo em tabela própria, as URLs original e canônica, os campos que as planilhas do time trazem (tier,
-- mídia, alcance, backlink) e os que faltam nelas (porta-voz, pauta, tipo de presença, motivo de exclusão).
--
-- Decisões do Felipe em 17/12/2026 (MOT-430): esquema "clipping"; o cliente atendido entra como "marca", o mesmo slug
-- de geo.rodadas.marca, para cruzar com as fontes das IAs; a carga do toml grava pela API do Supabase com a chave
-- secreta; a checagem de link vivo guarda só metadados (sem o texto da página); o toml continua sendo a fonte das
-- matérias nesta etapa.
--
-- O que cria:
--   - clipping.veiculos     um por nome de veículo, com o tier padrão;
--   - clipping.materias     uma por marca e URL canônica, com os campos da seção 4 do PRD;
--   - clipping.checagens    uma por abertura de link (histórico), com o resultado, o status HTTP, a URL final, o título
--                           lido e o hash do conteúdo;
--   - clipping.listar_materias(marca), a única rota de leitura do app: as matérias não excluídas da marca, com o veículo
--     e a última checagem; zero linhas para quem não passa em saas.e_membro().
--
-- Quem lê e quem escreve, como em geo desde a saas_geo_3:
--   - anon (a chave pública sem login): nada no esquema, nem usage;
--   - authenticated (qualquer conta logada): usage no esquema e execute só em clipping.listar_materias; nenhum grant de
--     tabela nem de coluna. As regras de acesso por linha abaixo não têm efeito sem grant, e voltam a valer (só membro
--     lê) se alguém der o grant por engano;
--   - service_role (a carga e a checagem, com a chave secreta): select, insert e update em veículos e matérias, select
--     e insert em checagens. Nenhum delete: matéria sai do cadastro por excluida_em e motivo_exclusao, e checagem é
--     histórico.
--
-- Fora daqui, para a carga gravar e o app ler: o esquema clipping entra em "Exposed schemas" nas configurações da API
-- do projeto (Felipe, pelo painel). Os esquemas banco_central, saas e geo não são tocados.

create schema clipping;
revoke all on schema clipping from public, anon, authenticated;
grant usage on schema clipping to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- atualizado_em

create function clipping.marcar_atualizado_em() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.atualizado_em := now();
  return new;
end;
$$;

revoke all on function clipping.marcar_atualizado_em() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.veiculos

create table clipping.veiculos (
  id            bigint generated always as identity primary key,
  nome          text not null,
  tier_padrao   smallint,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  constraint veiculos_nome_unico unique (nome),
  constraint veiculos_nome check (nome = btrim(nome) and nome <> '' and length(nome) <= 200),
  constraint veiculos_tier_padrao check (tier_padrao between 1 and 3)
);

comment on table clipping.veiculos is
  'Um veículo (jornal, revista, portal, blog) por nome. tier_padrao é o tier que a matéria herda quando a planilha não diz (1 a 3). Nome como o time de PR escreve; o nome canônico de cada veículo é trabalho de uma carga seguinte.';

create trigger veiculos_atualizado_em before update on clipping.veiculos
  for each row execute function clipping.marcar_atualizado_em();

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.materias

create table clipping.materias (
  id                    bigint generated always as identity primary key,
  marca                 text not null,
  veiculo_id            bigint not null references clipping.veiculos (id),
  url_original          text not null,
  url_canonica          text not null,
  titulo                text not null,
  publicado_em          date not null,
  tipo_conteudo         text not null,
  midia                 text,
  tier                  smallint,
  alcance               bigint,
  alcance_fonte         text,
  backlink              boolean,
  territorio            text,
  porta_voz             text,
  pauta                 text,
  tipo_presenca         text,
  materia_divulgada_id  bigint references clipping.materias (id),
  origem                text not null,
  excluida_em           timestamptz,
  motivo_exclusao       text,
  criado_em             timestamptz not null default now(),
  atualizado_em         timestamptz not null default now(),
  constraint materias_unica unique (marca, url_canonica),
  constraint materias_marca check (marca ~ '^[a-z0-9-]+$'),
  constraint materias_url_original check (url_original ~ '^https?://[^\s/?#]+' and length(url_original) <= 2000),
  constraint materias_url_canonica check (url_canonica ~ '^https://[a-z0-9]' and url_canonica !~ '\s'
                                          and length(url_canonica) <= 2000),
  constraint materias_titulo check (btrim(titulo) <> '' and length(titulo) <= 1000),
  constraint materias_publicado_em check (publicado_em >= date '1990-01-01'),
  constraint materias_tipo_conteudo check (tipo_conteudo in ('materia', 'conteudo_de_marca', 'release', 'post_do_veiculo')),
  constraint materias_tier check (tier between 1 and 3),
  constraint materias_alcance check (
    (alcance is null and alcance_fonte is null)
    or (alcance is not null and alcance >= 0 and alcance_fonte is not null and btrim(alcance_fonte) <> '')),
  constraint materias_tipo_presenca check (
    tipo_presenca in ('assunto', 'fonte', 'contato_de_imprensa', 'vaga', 'patrocinio', 'passagem')),
  constraint materias_divulgada check (
    materia_divulgada_id is null or (tipo_conteudo = 'post_do_veiculo' and materia_divulgada_id <> id)),
  constraint materias_origem check (btrim(origem) <> ''),
  constraint materias_exclusao check (
    (excluida_em is null and motivo_exclusao is null)
    or (excluida_em is not null and motivo_exclusao is not null and btrim(motivo_exclusao) <> ''))
);

comment on table clipping.materias is
  'Uma matéria, conteúdo de marca, release ou post do veículo por marca e URL canônica. marca é o slug de geo.rodadas.marca. url_canonica é a chave de cruzamento com as fontes das IAs (https, host sem www, caminho sem barra no fim, consulta sem utm_), calculada pela carga. Os campos da planilha do time de PR ficam nulos até uma carga que os traga. Matéria não se apaga: sai com excluida_em e motivo_exclusao.';
comment on column clipping.materias.alcance_fonte is 'De onde veio o alcance (por exemplo, a ferramenta e o mês). Obrigatório quando há alcance.';
comment on column clipping.materias.territorio is 'A mensagem ou o território da matéria.';
comment on column clipping.materias.pauta is 'A pauta ou o release de origem.';
comment on column clipping.materias.tipo_presenca is 'Como a marca aparece: assunto, fonte, contato de imprensa, vaga, patrocínio ou passagem.';
comment on column clipping.materias.materia_divulgada_id is 'No post do veículo que só divulga a matéria, a matéria divulgada.';
comment on column clipping.materias.origem is 'De onde a linha veio (por exemplo, toml:config/geo/links/motim.toml).';

create index materias_marca_publicado on clipping.materias (marca, publicado_em desc);
create index materias_veiculo on clipping.materias (veiculo_id);

create trigger materias_atualizado_em before update on clipping.materias
  for each row execute function clipping.marcar_atualizado_em();

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.checagens

create table clipping.checagens (
  id             bigint generated always as identity primary key,
  materia_id     bigint not null references clipping.materias (id),
  checada_em     timestamptz not null,
  resultado      text not null,
  status_http    smallint,
  url_final      text,
  titulo_lido    text,
  hash_conteudo  text,
  detalhe        text,
  robo           text not null,
  constraint checagens_unica unique (materia_id, checada_em),
  constraint checagens_resultado check (resultado in (
    'viva', 'redirecionada', 'inicio', 'nao_encontrada', 'erro_http', 'bloqueada', 'robots_proibe', 'nao_pedida',
    'erro_rede', 'redirecionamentos_demais')),
  constraint checagens_status_http check (status_http between 100 and 599),
  constraint checagens_abriu check (
    resultado not in ('viva', 'redirecionada', 'inicio')
    or (coalesce(status_http = 200, false) and url_final is not null and hash_conteudo is not null)),
  constraint checagens_url_final check (url_final ~ '^https?://' and length(url_final) <= 2000),
  constraint checagens_titulo_lido check (length(titulo_lido) <= 1000),
  constraint checagens_hash check (hash_conteudo ~ '^[0-9a-f]{64}$'),
  constraint checagens_detalhe check (length(detalhe) <= 500),
  constraint checagens_robo check (robo ~ '^[A-Za-z]+/[0-9][0-9A-Za-z.+-]*$')
);

comment on table clipping.checagens is
  'Cada abertura de um link de matéria pela checagem de link vivo (histórico; a mais nova por checada_em vale). Só metadados: status HTTP, URL final depois dos redirecionamentos, título lido e sha256 do conteúdo lido, sem o texto da página. resultado: viva (200 no mesmo endereço), redirecionada (200 noutro endereço), inicio (o redirecionamento levou à página inicial do site, sinal de matéria tirada), nao_encontrada (404 ou 410), erro_http (outro status), bloqueada (403 ou 429; o host sai da rodada), robots_proibe, nao_pedida (teto da rodada, host já bloqueado ou robots.txt ilegível), erro_rede e redirecionamentos_demais.';

create index checagens_materia on clipping.checagens (materia_id, checada_em desc);

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso: RLS ligada e forçada, nenhum grant de tabela a anon ou authenticated, service_role sem delete.

alter table clipping.veiculos enable row level security;
alter table clipping.veiculos force row level security;
alter table clipping.materias enable row level security;
alter table clipping.materias force row level security;
alter table clipping.checagens enable row level security;
alter table clipping.checagens force row level security;

revoke all on table clipping.veiculos from public, anon, authenticated;
revoke all on table clipping.materias from public, anon, authenticated;
revoke all on table clipping.checagens from public, anon, authenticated;
-- As sequências das colunas de identidade: o insert da service_role não precisa de grant nelas.
revoke all on sequence clipping.veiculos_id_seq from public, anon, authenticated;
revoke all on sequence clipping.materias_id_seq from public, anon, authenticated;
revoke all on sequence clipping.checagens_id_seq from public, anon, authenticated;
-- Em 17/12/2026 o projeto não tinha privilégio padrão fora de public, storage e dos esquemas do Supabase [medido em
-- pg_default_acl], então estes revokes não mudam nada hoje. Ficam para o dia em que um privilégio padrão global
-- aparecer; o ensaio sobe com um privilégio padrão hostil para eles valerem.

grant select, insert, update on table clipping.veiculos to service_role;
grant select, insert, update on table clipping.materias to service_role;
grant select, insert on table clipping.checagens to service_role;

create policy veiculos_leitura_membro on clipping.veiculos for select to authenticated using ((select saas.e_membro()));
create policy materias_leitura_membro on clipping.materias for select to authenticated using ((select saas.e_membro()));
create policy checagens_leitura_membro on clipping.checagens for select to authenticated using ((select saas.e_membro()));

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.listar_materias(marca)

create function clipping.listar_materias(p_marca text)
returns table (
  id bigint, marca text, veiculo text, tier_padrao smallint, url_original text, url_canonica text, titulo text,
  publicado_em date, tipo_conteudo text, midia text, tier smallint, alcance bigint, alcance_fonte text,
  backlink boolean, territorio text, porta_voz text, pauta text, tipo_presenca text, materia_divulgada_id bigint,
  checada_em timestamptz, resultado text, status_http smallint, url_final text)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id, m.marca, v.nome, v.tier_padrao, m.url_original, m.url_canonica, m.titulo,
         m.publicado_em, m.tipo_conteudo, m.midia, m.tier, m.alcance, m.alcance_fonte,
         m.backlink, m.territorio, m.porta_voz, m.pauta, m.tipo_presenca, m.materia_divulgada_id,
         c.checada_em, c.resultado, c.status_http, c.url_final
  from clipping.materias m
  join clipping.veiculos v on v.id = m.veiculo_id
  left join lateral (
    select ch.checada_em, ch.resultado, ch.status_http, ch.url_final
    from clipping.checagens ch
    where ch.materia_id = m.id
    order by ch.checada_em desc, ch.id desc
    limit 1
  ) c on true
  where (select saas.e_membro())
    and m.marca = p_marca
    and m.excluida_em is null
  order by m.publicado_em desc, m.id desc;
$$;

comment on function clipping.listar_materias(text) is
  'As matérias não excluídas de uma marca, da mais nova para a mais velha, com o veículo e a última checagem de link vivo (nula se nunca checada). Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS.';

revoke all on function clipping.listar_materias(text) from public, anon;
grant execute on function clipping.listar_materias(text) to authenticated;

-- Função nova neste esquema nasce com execute para public: toda função nova leva "revoke all on function ... from
-- public, anon" e só o grant que precisa. listar_materias não dá execute à service_role: a chave secreta não tem "sub",
-- saas.e_membro() daria falso e a função devolveria zero linhas (quem grava lê as tabelas direto). O ensaio
-- (banco_central/testes/saas_clipping/) confere a lista de funções e de grants, a RLS e os checks.
