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
--
-- O que cria:
--   - geo.classificacoes  o que cada modelo disse de cada nome numa resposta: recomendação, tom e o trecho que justifica,
--                         ou o erro que invalidou a saída daquele modelo;
--   - geo.rotulos         o rótulo de uma pessoa para um nome numa resposta (a amostra rotulada do MOT-440).
--
-- Quem lê e quem escreve, como em geo desde a saas_geo_3:
--   - anon e authenticated: nenhum grant de tabela, coluna ou sequência. As regras de acesso por linha abaixo não têm
--     efeito sem grant, e voltam a valer (só membro lê) se alguém der o grant por engano. Quando o app precisar ler
--     (MOT-441), entra uma função de leitura guardada por saas.e_membro(), como geo.ler_painel;
--   - service_role (a rodada e a carga dos rótulos, com a chave secreta): select e insert nas classificações, sem update
--     nem delete (gravar de novo não duplica, pela chave única); select e insert nos rótulos, e update só de
--     recomendacao, tom e rotulado_em (corrigir um rótulo), sem delete.
--   - A linha sai com a resposta: as duas tabelas apontam para geo.respostas com on delete cascade, como geo.fontes.
--
-- Os esquemas banco_central, saas e clipping não são tocados; de geo, só entram as duas tabelas novas.

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.classificacoes

create table geo.classificacoes (
  id                      bigint generated always as identity primary key,
  resposta_id             bigint not null references geo.respostas (id) on delete cascade,
  nome                    text not null,
  papel                   text not null,
  classificador           text not null,
  modelo                  text not null,
  versao_regra            text not null,
  recomendacao            text,
  tom                     text,
  trecho                  text,
  erro                    text,
  chamada_tokens_entrada  integer,
  chamada_tokens_saida    integer,
  chamada_custo_usd       numeric(12, 6),
  classificado_em         timestamptz not null,
  constraint classificacoes_unica unique (resposta_id, nome, classificador, versao_regra),
  constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200),
  constraint classificacoes_papel check (papel in ('marca', 'concorrente')),
  constraint classificacoes_classificador check (classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'),
  constraint classificacoes_modelo check (modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'),
  constraint classificacoes_versao_regra check (versao_regra ~ '^[0-9a-f]{12}$'),
  constraint classificacoes_recomendacao check (
    recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),
  constraint classificacoes_tom check (tom in ('positivo', 'neutro', 'negativo', 'misto')),
  constraint classificacoes_trecho check (char_length(trecho) between 12 and 200 and btrim(trecho) = trecho),
  constraint classificacoes_erro check (btrim(erro) <> '' and char_length(erro) <= 500),
  constraint classificacoes_valor_ou_erro check (
    (erro is null and recomendacao is not null and trecho is not null
     and ((recomendacao = 'nao_e_a_marca' and tom is null) or (recomendacao <> 'nao_e_a_marca' and tom is not null)))
    or (erro is not null and recomendacao is null and tom is null and trecho is null)),
  constraint classificacoes_tokens check (chamada_tokens_entrada >= 0 and chamada_tokens_saida >= 0),
  constraint classificacoes_custo check (chamada_custo_usd >= 0)
);

comment on table geo.classificacoes is
  'O que um classificador (modelo de linguagem) disse de um nome do pool numa resposta, pela regra escrita de classificacao.py na versão versao_regra. Ou recomendacao, tom e trecho (tom nulo só quando não é a marca), ou erro, quando a saída inteira daquele modelo foi recusada (formato, nome fora da lista, trecho que não está na resposta). Um valor só vale quando os classificadores concordam; a combinação é feita pelo Python, não gravada aqui. Mudar a regra muda versao_regra, e a resposta pode ser classificada de novo sem apagar a anterior.';
comment on column geo.classificacoes.nome is 'O nome do pool como o mencao.py achou no texto.';
comment on column geo.classificacoes.papel is 'marca (a do cliente) ou concorrente, como no pool.';
comment on column geo.classificacoes.classificador is 'O nome do classificador na rodada (o mesmo para a mesma configuração de modelo).';
comment on column geo.classificacoes.modelo is 'O identificador do modelo que a API devolveu na resposta.';
comment on column geo.classificacoes.versao_regra is 'O VERSAO_REGRA de classificacao.py: os 12 primeiros dígitos do sha256 da regra escrita e dos valores aceitos.';
comment on column geo.classificacoes.trecho is 'A frase da resposta que justifica o valor, conferida no texto pelo classificacao.py (12 a 200 caracteres).';
comment on column geo.classificacoes.erro is 'Por que a saída daquele classificador foi recusada. Com erro, os valores ficam nulos e o nome vai para revisão humana.';
comment on column geo.classificacoes.chamada_tokens_entrada is 'Tokens de entrada da chamada inteira, que classifica todos os nomes da resposta de uma vez: o mesmo valor se repete em cada nome. Somar por (resposta_id, classificador, versao_regra), uma vez.';
comment on column geo.classificacoes.chamada_tokens_saida is 'Tokens de saída da chamada inteira (o raciocínio do modelo, se houver, entra aqui). Repetido em cada nome, como chamada_tokens_entrada.';
comment on column geo.classificacoes.chamada_custo_usd is 'Custo estimado da chamada inteira, pelos preços do código; o real sai da fatura. Repetido em cada nome, como chamada_tokens_entrada.';

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.rotulos

create table geo.rotulos (
  id            bigint generated always as identity primary key,
  resposta_id   bigint not null references geo.respostas (id) on delete cascade,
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
    -- tom is not null explícito: "null in (...)" dá nulo, e o check deixaria passar o tom nulo.
    or (recomendacao <> 'nao_e_a_marca' and tom is not null and tom in ('positivo', 'neutro', 'negativo', 'misto')))
);

comment on table geo.rotulos is
  'O rótulo que uma pessoa deu a um nome do pool numa resposta, sem ver a saída dos modelos: a referência para medir o acerto do classificador (MOT-440). Um rótulo por resposta, nome e rotulador; corrigir é update de recomendacao, tom e rotulado_em. Quando há rótulo, ele vence a decisão dos modelos (classificacao.valor_final).';
comment on column geo.rotulos.rotulador is 'Apelido de quem rotulou (letras minúsculas, números, hífen e sublinhado), sem e-mail.';

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso: RLS ligada e forçada, nenhum grant a anon ou authenticated, service_role sem delete.

alter table geo.classificacoes enable row level security;
alter table geo.classificacoes force row level security;
alter table geo.rotulos enable row level security;
alter table geo.rotulos force row level security;

revoke all on table geo.classificacoes from public, anon, authenticated;
revoke all on table geo.rotulos from public, anon, authenticated;
-- As sequências das colunas de identidade: o insert da service_role não precisa de grant nelas.
revoke all on sequence geo.classificacoes_id_seq from public, anon, authenticated;
revoke all on sequence geo.rotulos_id_seq from public, anon, authenticated;
-- Hoje o projeto não tem privilégio padrão que dê algo a essas tabelas (medido em pg_default_acl em 17/12/2026, na
-- saas_clipping_1), então estes revokes não mudam nada. Ficam para o dia em que um privilégio padrão aparecer; o ensaio
-- sobe com um privilégio padrão hostil para eles valerem.

grant select, insert on table geo.classificacoes to service_role;
grant select, insert on table geo.rotulos to service_role;
grant update (recomendacao, tom, rotulado_em) on table geo.rotulos to service_role;

create policy membros_leem on geo.classificacoes for select to authenticated using ((select saas.e_membro()));
create policy membros_leem on geo.rotulos for select to authenticated using ((select saas.e_membro()));

-- O ensaio (banco_central/testes/saas_geo/5_classificacoes_e_rotulos.sql) confere os grants exatos, a RLS, as políticas,
-- os checks, a chave única e o cascade, e que a migração não deu execute de função nova a ninguém.
