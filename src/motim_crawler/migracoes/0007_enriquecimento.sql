-- Migração 0007: enriquecimento (passo 3 do crawler), que move pessoas de
-- candidato para em_analise.
--
-- O número é 0007 porque a 0006 é do PR da Brave, ainda aberto quando esta foi
-- escrita. Esta migração só ACRESCENTA (uma fonte e quatro tabelas): não
-- recria tabela nenhuma, então não pede as chaves estrangeiras desligadas e
-- não depende do que a 0006 muda (a etapa 'sondagem' em rodadas, as colunas
-- do registro em consultas, a cota e a sondagem). Enquanto a 0006 não estiver
-- na main, os testes preenchem a lacuna com uma 0006 vazia (tests/conftest.py,
-- marcador aguarda_0006); o código de produção continua recusando buraco na
-- numeração.
--
-- Motivo novo não entra: no teto de tentativas, a pessoa vai para a_confirmar
-- com um motivo transitório que já existe no CHECK (falta_curso), por isso
-- pessoas e pessoa_lista não precisam ser recriadas.

-- 1. Fonte nova: a página do resultado fora do LinkedIn, por GET simples
-- (decisão 11 de 13/11/2026). Nasce conservadora, com força fraca, e
-- desligada: só roda quando nomeada (--fonte pagina_web) até a precisão ser
-- medida. O CHECK de fontes.tipo não tem 'pagina'; ela fica como 'termo'
-- porque sai de um resultado de busca, e trocar o CHECK exigiria recriar
-- fontes, que é tabela-pai de quase todas as outras.
INSERT INTO fontes (codigo, nome, tipo, prova, forca, validade_dias, ia_permitida, verificavel_por_robo, enabled, motivo_desligada) VALUES
    ('pagina_web', 'Página do resultado fora do LinkedIn, por GET simples', 'termo',
     '["escola_curso","cargo","empresa"]', 'fraca', NULL, 1, 1, 0,
     'nasce desligada: roda só quando nomeada, até a precisão ser medida');

-- 2. Estado do enriquecimento por pessoa: quantas tentativas sem atingir o
-- critério de saída e o desfecho da última avaliação.
--   tentativas: avaliações abaixo do critério (erro de infraestrutura não
--               conta, porque falha de fonte não vira veto);
--   desfecho:   em_analise (atingiu o critério), abaixo_do_criterio (continua
--               candidato), teto_de_tentativas (foi para a_confirmar) ou erro
--               (fonte ou IA falharam; a pessoa não mudou).
CREATE TABLE enriquecimentos (
    pessoa_id INTEGER PRIMARY KEY REFERENCES pessoas (id) ON DELETE RESTRICT,
    tentativas INTEGER NOT NULL DEFAULT 0 CHECK (tentativas >= 0),
    desfecho TEXT NOT NULL CHECK (desfecho IN ('em_analise', 'abaixo_do_criterio', 'teto_de_tentativas', 'erro')),
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    avaliado_em TEXT NOT NULL CHECK (avaliado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    CHECK (desfecho <> 'teto_de_tentativas' OR tentativas > 0)
) STRICT;

-- 3. Campos do enriquecimento: a última avaliação de cada campo por pessoa.
-- Três estados, que não se confundem:
--   sem linha:   nunca avaliado;
--   nao_coberto: avaliado, e a fonte não disse (valor nulo, com o motivo);
--   erro:        a fonte ou a IA falharam (valor nulo, com o motivo).
-- Escola, curso, unidade e ano são só literais: coberto exige o termo que
-- está no trecho. Papel e época são deriváveis (do cargo e do ano). O país vai
-- em ISO de duas letras. O motivo é texto curto sem dado pessoal.
CREATE TABLE campos_enriquecimento (
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    campo TEXT NOT NULL CHECK (campo IN (
        'escola', 'curso', 'unidade', 'ano', 'nivel', 'papel', 'epoca', 'pais', 'setor', 'porte')),
    estado TEXT NOT NULL CHECK (estado IN ('coberto', 'nao_coberto', 'erro')),
    valor TEXT,
    termo TEXT,
    origem TEXT NOT NULL CHECK (origem IN ('regra', 'derivado', 'ia', 'apollo')),
    motivo TEXT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    avaliado_em TEXT NOT NULL CHECK (avaliado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    PRIMARY KEY (pessoa_id, campo),
    -- Coberto tem valor; não coberto e erro, nunca, e dizem por quê.
    CHECK ((estado = 'coberto') = (valor IS NOT NULL)),
    CHECK (estado = 'coberto' OR (motivo IS NOT NULL AND length(trim(motivo)) > 0)),
    -- Campo só literal exige o termo literal.
    CHECK (estado <> 'coberto' OR campo NOT IN ('escola', 'curso', 'unidade', 'ano')
           OR (termo IS NOT NULL AND length(trim(termo)) > 0)),
    -- Campo literal nunca é derivado nem vem do Apollo.
    CHECK (campo NOT IN ('escola', 'curso', 'unidade', 'ano') OR origem IN ('regra', 'ia')),
    -- Vocabulário fechado dos campos que têm um.
    CHECK (valor IS NULL OR campo <> 'escola' OR valor IN ('usp')),
    CHECK (valor IS NULL OR campo <> 'curso' OR valor IN ('direito')),
    CHECK (valor IS NULL OR campo <> 'unidade' OR valor IN ('largo', 'ribeirao_preto')),
    CHECK (valor IS NULL OR campo <> 'nivel' OR valor IN ('graduacao', 'pos', 'mestrado', 'doutorado', 'llm')),
    CHECK (valor IS NULL OR campo <> 'papel' OR valor IN ('decisor', 'ponte', 'nao_decisor', 'a_classificar')),
    CHECK (valor IS NULL OR campo <> 'ano' OR (length(valor) = 4 AND valor NOT GLOB '*[^0-9]*')),
    CHECK (valor IS NULL OR campo <> 'pais' OR (length(valor) = 2 AND valor NOT GLOB '*[^A-Z]*'))
) STRICT;

-- 4. Formações por pessoa, lista repetível: cada cláusula de trecho que liga
-- a USP ao Direito, com o nível. Só a graduação qualifica; pós, mestrado,
-- doutorado e LL.M. ficam gravados como evidência que não qualifica, com o
-- motivo próprio (so_pos), sem achatar.
CREATE TABLE formacoes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    evidencia_id INTEGER REFERENCES evidencias (id) ON DELETE RESTRICT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    trecho TEXT NOT NULL CHECK (length(trim(trecho)) > 0),
    url TEXT,
    nivel TEXT NOT NULL CHECK (nivel IN ('graduacao', 'pos', 'mestrado', 'doutorado', 'llm')),
    nivel_termo TEXT,
    unidade TEXT CHECK (unidade IS NULL OR unidade IN ('largo', 'ribeirao_preto')),
    ano INTEGER CHECK (ano IS NULL OR ano BETWEEN 1800 AND 2200),
    origem TEXT NOT NULL CHECK (origem IN ('regra', 'ia')),
    qualifica INTEGER NOT NULL CHECK (qualifica IN (0, 1)),
    motivo TEXT CHECK (motivo IS NULL OR motivo IN ('so_pos')),
    coletada_em TEXT NOT NULL CHECK (coletada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Só a graduação qualifica, e o que não qualifica diz por quê.
    CHECK (qualifica = (nivel = 'graduacao')),
    CHECK ((qualifica = 1) = (motivo IS NULL)),
    UNIQUE (pessoa_id, trecho, nivel)
) STRICT;

CREATE INDEX formacoes_pessoa ON formacoes (pessoa_id);

-- 5. Resposta crua da IA, gravada ANTES de qualquer campo derivado dela, para
-- auditar o que o parser recusou. O desfecho nasce com o que o transporte
-- disse (recebida, transitorio, erro_conta, truncada) e só uma resposta
-- recebida passa depois a valida ou invalida. O pedido não é guardado: ele
-- leva o trecho de terceiro, e a máscara já tirou o nome.
CREATE TABLE respostas_ia (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    evidencia_id INTEGER REFERENCES evidencias (id) ON DELETE RESTRICT,
    desfecho TEXT NOT NULL CHECK (desfecho IN ('recebida', 'valida', 'invalida', 'transitorio', 'erro_conta', 'truncada')),
    resposta_bruta TEXT,
    modelo TEXT,
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Resposta recebida, válida ou inválida tem corpo.
    CHECK (desfecho NOT IN ('recebida', 'valida', 'invalida') OR resposta_bruta IS NOT NULL)
) STRICT;

CREATE INDEX respostas_ia_pessoa ON respostas_ia (pessoa_id);
