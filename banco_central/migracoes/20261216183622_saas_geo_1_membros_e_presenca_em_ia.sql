-- SaaS da MOTIM, parte 1: membros do time e dados do módulo Presença em IA (MOT-417).
-- Nome no Supabase: saas_geo_1_membros_e_presenca_em_ia
-- Valor real omitido do repositório (a linha do primeiro admin, com o e-mail de trabalho do Felipe); a versão aplicada
-- no banco tem o insert. Este arquivo não cria nenhum membro (MOT-426, decisão do Felipe em 17/12/2026).
--
-- Por quê: o front do SaaS (design/front_saas.md, PR 60) é um app React no Cloudflare Pages que lê o Supabase direto,
-- com a chave pública no navegador e o login do Google @motim.cc. A chave pública é de todo mundo que abre a página,
-- então a única barreira entre ela e o dado de cliente são as regras desta migração.
--
-- O que cria:
--   - esquema saas: a tabela membros (quem entra no SaaS e com que papel) e a função saas.e_membro(), que decide o
--     acesso de toda tabela de saas e de geo;
--   - esquema geo: rodadas, respostas, fontes e paineis, com o que a rodada diária do monitor de GEO coleta e calcula;
--   - em produção, a primeira linha de membros: o e-mail de trabalho do Felipe, papel admin (decisão do Felipe em
--     16/12/2026). O insert não está neste arquivo (veja abaixo).
--
-- Quem é membro (saas.e_membro): a conta logada tem uma identidade do Google com o e-mail verificado pelo Google, esse
-- e-mail é @motim.cc (só ASCII) e há uma linha ativa em saas.membros com ele, e a conta não tem identidade de nenhum
-- outro provedor. O e-mail confirmado do auth.users não basta: o projeto já tem contas por e-mail e senha (4 em
-- 16/12/2026), e, se a confirmação de e-mail for desligada nas configurações do Auth, qualquer um cria a conta
-- o e-mail de trabalho do Felipe por e-mail e senha, já confirmada. A exigência de "só Google" fecha o caminho em que essa
-- conta por senha, criada antes, recebe a identidade do Google do Felipe no primeiro login dele (o Auth liga a
-- identidade nova à conta de mesmo e-mail): a conta passa a ter duas identidades e deixa de ser membro, e quem tem a
-- senha não entra. Revisão adversarial da PR 61, achado 1.
--
-- Quem lê e quem escreve:
--   - anon (a chave pública sem login): nada, em nenhum objeto dos dois esquemas;
--   - authenticated (qualquer conta logada): só select, e a regra de acesso por linha devolve linha só para membro;
--   - service_role (a rodada agendada, com a chave de serviço como segredo do GitHub): lê e grava, sem regra por linha.
--   Nenhuma tela grava em geo nem em saas. Quem inclui e tira membro é o Felipe, por SQL.
--
-- Fora daqui, para o app ler: os esquemas saas e geo entram em "Exposed schemas" nas configurações da API do projeto
-- (Felipe, pelo painel), e o login do Google é ligado no Auth. O esquema banco_central não é tocado.

create schema if not exists saas;
create schema if not exists geo;

revoke all on schema saas, geo from public, anon, authenticated;
grant usage on schema saas, geo to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- saas.membros

create table saas.membros (
  email       text primary key,
  nome        text not null,
  papel       text not null default 'membro',
  ativo       boolean not null default true,
  desde       timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  observacao  text,
  constraint membros_email_minusculo check (email = lower(btrim(email))),
  constraint membros_email_motim check (email ~ '^[a-z0-9._%+-]+@motim\.cc$'),
  constraint membros_papel check (papel in ('admin', 'membro'))
);

comment on table saas.membros is
  'Quem entra no SaaS da MOTIM. O acesso a saas e geo depende de uma linha ativa aqui (saas.e_membro). Só o Felipe inclui e tira, por SQL.';

create function saas.membros_atualizado_em() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.atualizado_em := now();
  return new;
end;
$$;

create trigger membros_atualizado_em before update on saas.membros
  for each row execute function saas.membros_atualizado_em();

-- A primeira linha de membros (o admin) entrou em produção por esta migração e não está no arquivo. Um banco
-- refeito por estes arquivos nasce sem membro nenhum: o primeiro admin entra à mão, por SQL, com o e-mail real. Um
-- e-mail de exemplo aqui viraria admin de quem criasse aquela conta no Google Workspace da MOTIM. Desde a saas_geo_4
-- (MOT-424, com a correção da PR 80), a linha não é exigida para entrar: toda conta @motim.cc do Google Workspace da
-- MOTIM é membro, e saas.membros guarda os papéis e quem foi tirado.

-- ---------------------------------------------------------------------------------------------------------------------
-- saas.e_membro()

create function saas.e_membro() returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select true
    from auth.identities i
    join saas.membros m
      on m.email = lower(i.identity_data ->> 'email')
    where i.user_id = auth.uid()
      and i.provider = 'google'
      and lower(i.identity_data ->> 'email_verified') = 'true'
      and (i.identity_data ->> 'email') ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
      and m.ativo
      and not exists (
        select 1 from auth.identities outra
        where outra.user_id = i.user_id and outra.provider <> 'google'
      )
    limit 1
  ), false);
$$;

comment on function saas.e_membro() is
  'Verdadeiro só para a conta logada que só tem identidade do Google, com e-mail verificado pelo Google, só ASCII, e linha ativa em saas.membros. Base de toda regra de acesso de saas e geo.';

revoke all on function saas.e_membro() from public, anon;
grant execute on function saas.e_membro() to authenticated, service_role;

revoke all on function saas.membros_atualizado_em() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- geo: o que a rodada diária coleta (uma linha por resposta, como no .jsonl da rodada) e o que o painel calcula

create table geo.rodadas (
  id            bigint generated always as identity primary key,
  marca         text not null,
  rodada        text not null,
  execucao      bigint,
  gravada_em    timestamptz not null default now(),
  constraint rodadas_unica unique (marca, rodada),
  constraint rodadas_nome check (rodada ~ '^\d{4}-\d{2}-\d{2}(-[a-z0-9]{1,12})?$')
);

comment on table geo.rodadas is 'Uma rodada do monitor de GEO por marca e dia (o nome segue rodadas.py: AAAA-MM-DD com sufixo opcional). execucao é o id da execução do GitHub Actions.';

create table geo.respostas (
  id            bigint generated always as identity primary key,
  rodada_id     bigint not null references geo.rodadas (id) on delete cascade,
  motor         text not null,
  prompt_id     text not null,
  coletado_em   timestamptz not null,
  desfecho      text not null,
  texto         text,
  custo_usd     numeric(12, 6),
  registro      jsonb not null,
  constraint respostas_unica unique (rodada_id, motor, prompt_id),
  constraint respostas_registro_objeto check (jsonb_typeof(registro) = 'object')
);

comment on table geo.respostas is 'Uma resposta de uma IA a uma pergunta numa rodada. registro é a linha inteira do .jsonl da rodada (com o cru da API), para o painel ler o histórico como lê os arquivos hoje.';

create index respostas_rodada on geo.respostas (rodada_id);

create table geo.fontes (
  id            bigint generated always as identity primary key,
  resposta_id   bigint not null references geo.respostas (id) on delete cascade,
  posicao       integer not null,
  url           text not null,
  dominio       text,
  titulo        text,
  citada        boolean,
  constraint fontes_unica unique (resposta_id, posicao),
  constraint fontes_posicao check (posicao >= 1)
);

comment on table geo.fontes is 'As fontes de cada resposta, na ordem em que a IA devolveu (posicao começa em 1).';

create index fontes_dominio on geo.fontes (dominio);

create table geo.paineis (
  id              bigint generated always as identity primary key,
  rodada_id       bigint not null references geo.rodadas (id) on delete cascade,
  versao_calculo  text not null,
  leitura         jsonb not null,
  gerado_em       timestamptz not null default now(),
  constraint paineis_unica unique (rodada_id, versao_calculo),
  constraint paineis_leitura_objeto check (jsonb_typeof(leitura) = 'object')
);

comment on table geo.paineis is 'A leitura do painel calculada pelo Python na rodada (números, faixas, selos e frases prontos, por recorte). O app desenha a partir daqui, sem refazer cálculo nem frase (caminho B, design/front_saas.md seção 2).';

-- ---------------------------------------------------------------------------------------------------------------------
-- Permissões e regras de acesso por linha

revoke all on all tables in schema saas, geo from public, anon, authenticated;
revoke all on all sequences in schema saas, geo from public, anon, authenticated;

grant select on all tables in schema saas, geo to authenticated;
grant select, insert, update, delete on all tables in schema saas, geo to service_role;
grant usage, select on all sequences in schema saas, geo to service_role;

alter table saas.membros  enable row level security;
alter table geo.rodadas   enable row level security;
alter table geo.respostas enable row level security;
alter table geo.fontes    enable row level security;
alter table geo.paineis   enable row level security;

alter table saas.membros  force row level security;
alter table geo.rodadas   force row level security;
alter table geo.respostas force row level security;
alter table geo.fontes    force row level security;
alter table geo.paineis   force row level security;

create policy membros_leem on saas.membros  for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.rodadas   for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.respostas for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.fontes    for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.paineis   for select to authenticated using ((select saas.e_membro()));

-- A rodada grava com a chave de serviço (service_role tem bypassrls no Supabase). O dono (postgres) também tem
-- bypassrls no Supabase, e é assim que a saas.e_membro, security definer, lê saas.membros; se um dia o dono perder o
-- bypassrls, a função passa a devolver falso para todos (falha fechada).

-- Estimativa de contagem: o PostgREST devolve a quem pede "Prefer: count=planned" a estimativa do planejador, que é
-- calculada antes da regra de acesso por linha. Sem isto, uma conta logada que não é membro descobre se uma marca,
-- um domínio ou um e-mail existe e quantas linhas tem, chutando valores. Com as estatísticas destas colunas zeradas, a
-- estimativa para um valor é a mesma para qualquer valor. O total de linhas de cada tabela ainda aparece (revisão
-- adversarial da PR 61, achado 2; fechar de vez exige leitura só por função, decisão pendente).
alter table saas.membros alter column email set statistics 0;
alter table geo.rodadas  alter column marca set statistics 0;
alter table geo.rodadas  alter column rodada set statistics 0;
alter table geo.fontes   alter column dominio set statistics 0;
alter table geo.fontes   alter column url set statistics 0;
alter table geo.fontes   alter column titulo set statistics 0;
alter table geo.respostas alter column prompt_id set statistics 0;

-- Função nova nestes esquemas nasce com execute para public e vira rota /rpc para quem está logado: toda função nova
-- leva "revoke all on function ... from public, anon" e só o grant que precisa. O ensaio (caso a3) confere a lista.
