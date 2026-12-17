-- SaaS da MOTIM, parte 5: os rótulos do classificador de recomendação e tom no banco (MOT-436, do desenho do MOT-431).
-- Nome no Supabase: saas_geo_5_classificacoes_e_rotulos. Vem depois da saas_geo_4 (MOT-424): usa geo.respostas e
-- saas.e_membro().
--
-- Por quê: o classificador (src/motim_crawler/geo/classificacao.py, PRs 88, 92 e 93) decide, em cada resposta das IAs,
-- se a resposta recomenda cada marca do pool e em que tom fala dela. Dois modelos de empresas diferentes classificam a
-- mesma resposta, e um valor só vale quando os dois concordam. Para medir o acerto, gente rotula uma amostra sem ver a
-- saída dos modelos. Nada disso tem onde ficar gravado.
--
-- Decisões do Felipe em 17/12/2026 (MOT-436): os nomes geo.classificacoes e geo.rotulos; uma linha por resposta, nome,
-- classificador e versão da regra, com a saída inválida gravada com o motivo; a decisão combinada dos dois modelos não
-- se grava (o Python calcula); sem função de leitura nesta migração, porque o painel é calculado pelo Python com a chave
-- secreta e o app lê só geo.paineis; sem a auditoria de banco_central, para não tocar aquele esquema.
-- Decisões do Felipe na revisão da PR 104 (17/12/2026): os dados da chamada (modelo, tokens, custo, erro, data) ficam
-- numa tabela própria, uma linha por chamada, e a classificação aponta para ela; e o rótulo humano não se apaga junto com
-- a resposta (on delete restrict).
--
-- O que cria:
--   - geo.chamadas_classificacao  uma chamada de um classificador a uma resposta, numa versão da regra: o modelo que a
--                                 API devolveu, os tokens, o custo e, quando a saída inteira foi recusada, o erro;
--   - geo.classificacoes          o que a chamada disse de cada nome: recomendação, tom e o trecho que justifica. Só
--                                 aponta para chamada sem erro (chave estrangeira por (id, valida)): o banco recusa uma
--                                 chamada com um nome com valor e outro com erro;
--   - geo.rotulos                 o rótulo de uma pessoa para um nome numa resposta (a amostra rotulada do MOT-440).
--
-- Quem lê e quem escreve, como em geo desde a saas_geo_3:
--   - anon e authenticated: nenhum grant de tabela, coluna ou sequência. As regras de acesso por linha abaixo não têm
--     efeito sem grant, e voltam a valer (só membro lê) se alguém der o grant por engano. Quando o app precisar ler
--     (MOT-441), entra uma função de leitura guardada por saas.e_membro(), como geo.ler_painel;
--   - service_role (a rodada e a carga dos rótulos, com a chave secreta): select e insert nas chamadas e nas
--     classificações, sem update nem delete (gravar de novo não duplica, pelas chaves únicas); select e insert nos
--     rótulos, e update só de recomendacao, tom e rotulado_em (corrigir um rótulo), sem delete. Os revokes incluem a
--     service_role, antes dos grants: um privilégio padrão do formato do Supabase daria a ela delete e truncate.
--   - Chamadas e classificações saem com a resposta (on delete cascade, como geo.fontes). O rótulo não: apagar uma
--     resposta com rótulo é recusado (on delete restrict), porque o rótulo é trabalho de gente que não se refaz.
--
-- Os esquemas banco_central, saas e clipping não são tocados; de geo, só entram as três tabelas novas.

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.chamadas_classificacao

create table geo.chamadas_classificacao (
  id               bigint generated always as identity primary key,
  resposta_id      bigint not null references geo.respostas (id) on delete cascade,
  classificador    text not null,
  versao_regra     text not null,
  modelo           text not null,
  erro             text,
  tokens_entrada   integer,
  tokens_saida     integer,
  custo_usd        numeric(12, 6),
  classificado_em  timestamptz not null,
  -- Sem erro. A classificação aponta para (id, valida) com valida verdadeiro, então chamada com erro não tem nome.
  valida           boolean generated always as (erro is null) stored,
  constraint chamadas_classificacao_unica unique (resposta_id, classificador, versao_regra),
  constraint chamadas_classificacao_id_valida unique (id, valida),
  constraint chamadas_classificacao_classificador check (classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'),
  constraint chamadas_classificacao_versao_regra check (versao_regra ~ '^[0-9a-f]{12}$'),
  constraint chamadas_classificacao_modelo check (modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'),
  constraint chamadas_classificacao_erro check (btrim(erro) <> '' and char_length(erro) <= 500),
  constraint chamadas_classificacao_tokens check (tokens_entrada >= 0 and tokens_saida >= 0),
  -- Em numeric, 'NaN' >= 0 é verdadeiro, e um NaN gravado deixa toda soma como NaN.
  constraint chamadas_classificacao_custo check (custo_usd >= 0 and custo_usd <> 'NaN')
);

comment on table geo.chamadas_classificacao is
  'Uma chamada de um classificador (modelo de linguagem) a uma resposta, pela regra escrita de classificacao.py na versão versao_regra: classifica todos os nomes da resposta de uma vez. Com erro, a saída inteira foi recusada (formato, nome fora da lista, trecho que não está na resposta) e a chamada não tem classificação; os nomes vão para revisão humana. Mudar a regra muda versao_regra, e a resposta pode ser classificada de novo sem apagar a anterior.';
comment on column geo.chamadas_classificacao.classificador is 'O nome do classificador na rodada (o mesmo para a mesma configuração de modelo).';
comment on column geo.chamadas_classificacao.versao_regra is 'O VERSAO_REGRA de classificacao.py: os 12 primeiros dígitos do sha256 da regra escrita e dos valores aceitos.';
comment on column geo.chamadas_classificacao.modelo is 'O identificador do modelo que a API devolveu na resposta.';
comment on column geo.chamadas_classificacao.erro is 'Por que a saída inteira foi recusada. Com erro, a chamada não tem linha em geo.classificacoes.';
comment on column geo.chamadas_classificacao.tokens_saida is 'Tokens de saída da chamada (o raciocínio do modelo, se houver, entra aqui).';
comment on column geo.chamadas_classificacao.custo_usd is 'Custo estimado da chamada, pelos preços do código; o real sai da fatura.';
comment on column geo.chamadas_classificacao.valida is 'Verdadeiro quando a chamada não tem erro. Calculada; existe para a chave estrangeira de geo.classificacoes.';

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.classificacoes

create table geo.classificacoes (
  id              bigint generated always as identity primary key,
  chamada_id      bigint not null,
  -- Sempre verdadeiro: com a chave estrangeira abaixo, só chamada sem erro recebe classificação.
  chamada_valida  boolean not null default true,
  nome            text not null,
  papel           text not null,
  recomendacao    text not null,
  tom             text,
  trecho          text not null,
  constraint classificacoes_unica unique (chamada_id, nome),
  constraint classificacoes_chamada foreign key (chamada_id, chamada_valida)
    references geo.chamadas_classificacao (id, valida) on delete cascade,
  constraint classificacoes_chamada_valida check (chamada_valida),
  constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200),
  constraint classificacoes_papel check (papel in ('marca', 'concorrente')),
  constraint classificacoes_recomendacao check (
    recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),
  constraint classificacoes_tom check (
    (recomendacao = 'nao_e_a_marca' and tom is null)
    -- tom is not null explícito: "null in (...)" dá nulo, e o check deixaria passar o tom nulo.
    or (recomendacao <> 'nao_e_a_marca' and tom is not null and tom in ('positivo', 'neutro', 'negativo', 'misto'))),
  constraint classificacoes_trecho check (char_length(trecho) between 12 and 200 and btrim(trecho) = trecho)
);

comment on table geo.classificacoes is
  'O que uma chamada de classificador (geo.chamadas_classificacao, sem erro) disse de um nome do pool na resposta: recomendacao, tom (nulo só quando não é a marca) e o trecho que justifica. Um valor só vale quando os classificadores concordam; a combinação é feita pelo Python, não gravada aqui.';
comment on column geo.classificacoes.nome is 'O nome do pool como o mencao.py achou no texto.';
comment on column geo.classificacoes.papel is 'marca (a do cliente) ou concorrente, como no pool.';
comment on column geo.classificacoes.trecho is 'A frase da resposta que justifica o valor, conferida no texto pelo classificacao.py (12 a 200 caracteres).';

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.rotulos

create table geo.rotulos (
  id            bigint generated always as identity primary key,
  -- restrict: apagar a resposta (ou a rodada) não leva o rótulo, que é trabalho de gente.
  resposta_id   bigint not null references geo.respostas (id) on delete restrict,
  nome          text not null,
  rotulador     text not null,
  recomendacao  text not null,
  tom           text,
  rotulado_em   timestamptz not null,
  constraint rotulos_unica unique (resposta_id, nome, rotulador),
  constraint rotulos_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200),
  constraint rotulos_rotulador check (rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'),
  constraint rotulos_recomendacao check (
    recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),
  constraint rotulos_tom check (
    (recomendacao = 'nao_e_a_marca' and tom is null)
    or (recomendacao <> 'nao_e_a_marca' and tom is not null and tom in ('positivo', 'neutro', 'negativo', 'misto')))
);

comment on table geo.rotulos is
  'O rótulo que uma pessoa deu a um nome do pool numa resposta, sem ver a saída dos modelos: a referência para medir o acerto do classificador (MOT-440). Um rótulo por resposta, nome e rotulador; corrigir é update de recomendacao, tom e rotulado_em. Quando há rótulo, ele vence a decisão dos modelos (classificacao.valor_final). Apagar a resposta de um rótulo é recusado.';
comment on column geo.rotulos.rotulador is 'Apelido de quem rotulou (letras minúsculas, números, hífen e sublinhado), sem e-mail.';

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso: RLS ligada e forçada, nenhum grant a anon ou authenticated, service_role sem update de chamada ou classificação
-- e sem delete.

alter table geo.chamadas_classificacao enable row level security;
alter table geo.chamadas_classificacao force row level security;
alter table geo.classificacoes enable row level security;
alter table geo.classificacoes force row level security;
alter table geo.rotulos enable row level security;
alter table geo.rotulos force row level security;

-- Hoje o projeto não tem privilégio padrão que dê algo a essas tabelas (medido em pg_default_acl em 17/12/2026), então
-- estes revokes não mudam nada. Ficam para o dia em que um privilégio padrão aparecer: o do formato do Supabase dá tudo
-- à service_role, por isso ela está na lista, e os grants vêm depois. O ensaio sobe com um privilégio padrão hostil
-- para eles valerem.
revoke all on table geo.chamadas_classificacao from public, anon, authenticated, service_role;
revoke all on table geo.classificacoes from public, anon, authenticated, service_role;
revoke all on table geo.rotulos from public, anon, authenticated, service_role;
-- As sequências das colunas de identidade: o insert da service_role não precisa de grant nelas.
revoke all on sequence geo.chamadas_classificacao_id_seq from public, anon, authenticated, service_role;
revoke all on sequence geo.classificacoes_id_seq from public, anon, authenticated, service_role;
revoke all on sequence geo.rotulos_id_seq from public, anon, authenticated, service_role;

grant select, insert on table geo.chamadas_classificacao to service_role;
grant select, insert on table geo.classificacoes to service_role;
grant select, insert on table geo.rotulos to service_role;
grant update (recomendacao, tom, rotulado_em) on table geo.rotulos to service_role;

create policy membros_leem on geo.chamadas_classificacao for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.classificacoes for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.rotulos for select to authenticated using ((select saas.e_membro()));

-- O ensaio (banco_central/testes/saas_geo/5_classificacoes_e_rotulos.sql) confere os grants exatos, a RLS, as políticas,
-- os checks e os NOT NULL, as chaves únicas, as chaves estrangeiras (cascade e restrict) e, por uma foto do catálogo
-- tirada antes da migração, que ela não criou nem mudou nada além disto.
