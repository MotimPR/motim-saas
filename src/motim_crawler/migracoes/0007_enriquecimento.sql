-- Migração 0007: enriquecimento (passo 3 do crawler), que move pessoas de
-- candidato para em_analise.
--
-- Vem logo depois da 0006 (Brave e F0) e não toca o que ela mudou (a etapa
-- 'sondagem' em rodadas, as colunas do registro em consultas, a cota e a
-- sondagem). Acrescenta uma fonte e quatro tabelas e recria uma só tabela,
-- lapides, para aceitar o motivo so_pos (decisão 26 de 15/11/2026: quem tem
-- só pós é descartado e fica a lápide). lapides não é referenciada por chave
-- estrangeira nem referencia ninguém, então as chaves seguem ligadas; o único
-- objeto que a lê é o gatilho identificadores_barra_lapide, que sai antes e
-- volta igual, palavra por palavra, depois.
--
-- pessoas e pessoa_lista não precisam ser recriadas: os dois motivos que o
-- enriquecimento grava já estão no CHECK. No teto de tentativas, a pessoa vai
-- para a_confirmar com falta_curso (transitório); quem tem só pós vai para
-- descartado com so_pos (permanente, da 0005).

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
--               candidato), teto_de_tentativas (foi para a_confirmar),
--               descartado_so_pos (só pós provada, sem dúvida pendente: foi para descartado,
--               com lápide) ou erro (fonte ou IA falharam; a pessoa não mudou).
CREATE TABLE enriquecimentos (
    pessoa_id INTEGER PRIMARY KEY REFERENCES pessoas (id) ON DELETE RESTRICT,
    tentativas INTEGER NOT NULL DEFAULT 0 CHECK (tentativas >= 0),
    desfecho TEXT NOT NULL CHECK (desfecho IN ('em_analise', 'abaixo_do_criterio', 'teto_de_tentativas',
                                              'descartado_so_pos', 'erro')),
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
-- leva o trecho de terceiro, e a máscara já tirou o nome. Os tokens de
-- entrada e de saída que o provedor informa medem o custo por rodada
-- (decisão 25 de 15/11/2026: Claude pela API da Anthropic).
CREATE TABLE respostas_ia (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    evidencia_id INTEGER REFERENCES evidencias (id) ON DELETE RESTRICT,
    desfecho TEXT NOT NULL CHECK (desfecho IN ('recebida', 'valida', 'invalida', 'transitorio', 'erro_conta', 'truncada')),
    resposta_bruta TEXT,
    modelo TEXT,
    tokens_entrada INTEGER CHECK (tokens_entrada IS NULL OR tokens_entrada >= 0),
    tokens_saida INTEGER CHECK (tokens_saida IS NULL OR tokens_saida >= 0),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Resposta recebida, válida ou inválida tem corpo.
    CHECK (desfecho NOT IN ('recebida', 'valida', 'invalida') OR resposta_bruta IS NOT NULL)
) STRICT;

CREATE INDEX respostas_ia_pessoa ON respostas_ia (pessoa_id);

-- 6. lapides aceita so_pos (decisão 26): quem tem só pós na Faculdade de
-- Direito da USP é descartado e a lápide das chaves dele fica, para não ser
-- redescoberto. Recriada pelo roteiro do SQLite, com a sequência guardada.
DROP TRIGGER identificadores_barra_lapide;

CREATE TEMP TABLE _seq_0007 AS SELECT name, seq FROM sqlite_sequence WHERE name = 'lapides';

CREATE TABLE lapides_nova (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chave_hash TEXT NOT NULL UNIQUE CHECK (length(chave_hash) = 64 AND chave_hash NOT GLOB '*[^0-9a-f]*'),
    versao_hash INTEGER NOT NULL CHECK (versao_hash > 0),
    motivo TEXT NOT NULL CHECK (motivo IN ('pediu_nao_abordar', 'eliminacao_lgpd', 'so_pos')),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z')
) STRICT;

INSERT INTO lapides_nova (id, chave_hash, versao_hash, motivo, criada_em)
SELECT id, chave_hash, versao_hash, motivo, criada_em FROM lapides;

DROP TABLE lapides;
ALTER TABLE lapides_nova RENAME TO lapides;

INSERT INTO sqlite_sequence (name, seq)
    SELECT name, seq FROM _seq_0007 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0007 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0007)
   AND seq < (SELECT s.seq FROM _seq_0007 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0007;

-- O gatilho volta igual ao da 0001: chave com lápide não entra.
CREATE TRIGGER identificadores_barra_lapide
BEFORE INSERT ON identificadores
WHEN EXISTS (
    SELECT 1 FROM lapides l
    WHERE l.chave_hash = motim_lapide_hash(l.versao_hash, NEW.tipo, NEW.valor)
)
BEGIN
    SELECT RAISE(ABORT, 'chave com lápide');
END;
