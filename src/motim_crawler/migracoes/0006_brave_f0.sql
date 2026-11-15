-- motim: foreign_keys=off
-- Migração 0006: cliente da Brave e sondagem da F0.
--
-- Roda depois da 0004 (importadores), que já refez rodadas com a etapa
-- 'importacao', e da 0005 (Cowork); o CHECK abaixo leva todas as etapas que
-- valiam antes, mais 'sondagem'. A 0005 não mexe em rodadas (o Cowork grava
-- como etapa 'confirmacao', que já estava no CHECK), mas criou conferencias
-- com chave estrangeira para rodadas: com as chaves desligadas, apagar e
-- renomear mantém essa referência no texto de conferencias, e o
-- foreign_key_check do banco.py confere as linhas antes do COMMIT. Esta
-- migração não toca pessoas, pessoa_lista nem conferencias, que a 0005 refez
-- ou criou com motivos, índices e gatilhos próprios.
--
-- A primeira linha pede ao banco.py que aplique esta migração com as chaves
-- estrangeiras desligadas, porque ela refaz a tabela rodadas (o SQLite não
-- altera CHECK). O banco.py confere PRAGMA foreign_key_check antes do COMMIT
-- e religa as chaves depois, como manda o roteiro de 12 passos do SQLite.

-- Guarda a sequência do AUTOINCREMENT: apagar a tabela apaga a linha dela em
-- sqlite_sequence, e o id de uma rodada apagada voltaria.
CREATE TEMP TABLE _seq_0006 AS SELECT name, seq FROM sqlite_sequence WHERE name = 'rodadas';

-- 1. rodadas ganha a etapa 'sondagem' (F0). O resto da tabela é igual à 0004.
CREATE TABLE rodadas_nova (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    etapa TEXT NOT NULL CHECK (etapa IN ('descoberta', 'enriquecimento', 'gate', 'confirmacao', 'repontuar', 'importacao', 'sondagem')),
    status TEXT NOT NULL CHECK (status IN ('em_andamento', 'ok', 'parcial', 'abortada', 'interrompida')),
    escopo TEXT NOT NULL CHECK (length(escopo) > 0),
    parametros TEXT NOT NULL CHECK (json_valid(parametros) AND json_type(parametros) = 'object'),
    versao TEXT NOT NULL,
    versao_regras INTEGER NOT NULL CHECK (versao_regras > 0),
    iniciada_em TEXT NOT NULL CHECK (iniciada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    terminada_em TEXT CHECK (terminada_em IS NULL OR terminada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    chamadas INTEGER NOT NULL DEFAULT 0 CHECK (chamadas >= 0),
    buscados INTEGER NOT NULL DEFAULT 0 CHECK (buscados >= 0),
    novos INTEGER NOT NULL DEFAULT 0 CHECK (novos >= 0),
    duplicados INTEGER NOT NULL DEFAULT 0 CHECK (duplicados >= 0),
    descartados INTEGER NOT NULL DEFAULT 0 CHECK (descartados >= 0),
    alterados INTEGER NOT NULL DEFAULT 0 CHECK (alterados >= 0),
    erros INTEGER NOT NULL DEFAULT 0 CHECK (erros >= 0),
    pendentes INTEGER NOT NULL DEFAULT 0 CHECK (pendentes >= 0),
    descartes_por_motivo TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(descartes_por_motivo) AND json_type(descartes_por_motivo) = 'object'),
    erro TEXT,
    CHECK ((status = 'em_andamento') = (terminada_em IS NULL)),
    CHECK (terminada_em IS NULL OR terminada_em >= iniciada_em)
) STRICT;

INSERT INTO rodadas_nova (id, etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em,
                          chamadas, buscados, novos, duplicados, descartados, alterados, erros, pendentes,
                          descartes_por_motivo, erro)
SELECT id, etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em,
       chamadas, buscados, novos, duplicados, descartados, alterados, erros, pendentes,
       descartes_por_motivo, erro
  FROM rodadas;

DROP TABLE rodadas;
ALTER TABLE rodadas_nova RENAME TO rodadas;
CREATE INDEX rodadas_etapa ON rodadas (etapa, status);

-- Devolve a sequência guardada (nunca para trás).
INSERT INTO sqlite_sequence (name, seq)
    SELECT name, seq FROM _seq_0006 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0006 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0006)
   AND seq < (SELECT s.seq FROM _seq_0006 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0006;

-- 2. Consultas ligadas ao registro versionado (config/consultas.toml).
-- O id estável do registro fica em registro_id; texto mudado exige id novo.
ALTER TABLE consultas ADD COLUMN registro_id TEXT
    CHECK (registro_id IS NULL OR (registro_id GLOB '[a-z0-9]*' AND registro_id NOT GLOB '*[^a-z0-9-]*'));
ALTER TABLE consultas ADD COLUMN lista TEXT;
ALTER TABLE consultas ADD COLUMN critica INTEGER NOT NULL DEFAULT 0 CHECK (critica IN (0, 1));
ALTER TABLE consultas ADD COLUMN caso_esperado TEXT;
CREATE UNIQUE INDEX consultas_registro_id ON consultas (registro_id) WHERE registro_id IS NOT NULL;

-- 3. Uso da cota por fonte e mês (AAAA-MM, em UTC), somado entre todas as
-- rodadas e etapas. Cada requisição feita à API conta uma chamada, gravada
-- antes de a requisição sair; o UPDATE só soma enquanto houver cota, então o
-- restante nunca fica negativo.
CREATE TABLE cota_uso (
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    mes TEXT NOT NULL CHECK (mes GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]'),
    chamadas INTEGER NOT NULL DEFAULT 0 CHECK (chamadas >= 0),
    atualizada_em TEXT NOT NULL CHECK (atualizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    PRIMARY KEY (fonte, mes)
) STRICT;

-- 4. Medição da sondagem por rodada e consulta, só números (sem nome).
-- Uma linha por consulta que rodou até o fim (status ok na série).
CREATE TABLE sondagem_consulta (
    rodada_id INTEGER NOT NULL,
    consulta_id INTEGER NOT NULL,
    paginas INTEGER NOT NULL CHECK (paginas >= 0),
    resultados INTEGER NOT NULL CHECK (resultados >= 0),
    perfis INTEGER NOT NULL CHECK (perfis >= 0 AND perfis <= resultados),
    escola_curso_ligados INTEGER NOT NULL CHECK (escola_curso_ligados >= 0),
    escola_curso_soltos INTEGER NOT NULL CHECK (escola_curso_soltos >= 0),
    admissiveis INTEGER NOT NULL CHECK (admissiveis >= 0),
    decisor_ou_ponte INTEGER NOT NULL CHECK (decisor_ou_ponte >= 0),
    ja_no_banco INTEGER NOT NULL CHECK (ja_no_banco >= 0),
    novos_unicos INTEGER NOT NULL CHECK (novos_unicos >= 0),
    exclusivos INTEGER NOT NULL DEFAULT 0 CHECK (exclusivos >= 0),
    exterior INTEGER NOT NULL CHECK (exterior >= 0),
    brasil INTEGER NOT NULL CHECK (brasil >= 0),
    sem_localidade INTEGER NOT NULL CHECK (sem_localidade >= 0),
    lapide INTEGER NOT NULL CHECK (lapide >= 0),
    saturada INTEGER NOT NULL CHECK (saturada IN (0, 1)),
    parada TEXT NOT NULL CHECK (parada IN ('fim', 'teto', 'pagina_repetida')),
    descartes TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(descartes) AND json_type(descartes) = 'object'),
    consulta_enviada TEXT NOT NULL CHECK (length(consulta_enviada) > 0),
    -- Saturada é exatamente a consulta que parou no teto de páginas.
    CHECK (saturada = (parada = 'teto')),
    PRIMARY KEY (rodada_id, consulta_id),
    FOREIGN KEY (rodada_id, consulta_id) REFERENCES rodada_consulta (rodada_id, consulta_id) ON DELETE RESTRICT
) STRICT;

-- A Brave segue desligada: o código do cliente entra agora, a ligação depois
-- da F0 (fonte nova só liga com sondagem datada e caso conhecido).
UPDATE fontes
   SET motivo_desligada = 'cliente pronto; liga depois da F0, com sondagem datada e caso conhecido'
 WHERE codigo = 'brave_search' AND enabled = 0;
