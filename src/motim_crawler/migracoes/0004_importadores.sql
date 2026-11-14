-- motim: foreign_keys=off
-- Migração 0004: importadores de conjunto inteiro (Connections.csv do Gaba e
-- formulário de referência da CVM).
--
-- A primeira linha pede ao aplicador (banco.py) que desligue as chaves
-- estrangeiras durante esta migração: ela recria rodadas, que é tabela-pai de
-- rodada_consulta e de evidencias, e o SQLite não deixa trocar um CHECK sem
-- recriar a tabela. É o procedimento da documentação do SQLite: criar a
-- tabela nova, copiar, apagar a velha, renomear a nova, recriar os índices e
-- conferir com PRAGMA foreign_key_check antes do COMMIT (o aplicador confere e
-- desfaz tudo se houver violação).

-- Guarda a sequência do AUTOINCREMENT: apagar a tabela apaga a linha dela em
-- sqlite_sequence, e o id de uma rodada ou evidência apagada voltaria.
CREATE TEMP TABLE _seq_0004 AS
    SELECT name, seq FROM sqlite_sequence WHERE name IN ('rodadas', 'evidencias');

-- Rodadas: a etapa 'importacao' entra no vocabulário. Uma importação com
-- --apply grava a sua rodada como toda etapa, inclusive a que falha.
CREATE TABLE rodadas_nova (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    etapa TEXT NOT NULL CHECK (etapa IN ('descoberta', 'enriquecimento', 'gate', 'confirmacao', 'repontuar', 'importacao')),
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

-- Evidências: a prova 'relacao' (1º grau com o Gaba, pelo export do LinkedIn),
-- o localizador (documento e linha exatos de onde a evidência saiu) e a
-- referência estável na origem, que entra na chave de dedup.
--   localizador: para conferir à mão ("arquivo X, linha 12"). Não entra na
--     dedup, porque a mesma linha muda de número quando a fonte reordena o
--     arquivo.
--   ref_origem: o que identifica o fato na fonte sem depender da ordem (o
--     export de uma data, o formulário de um ano de uma companhia). Nula, a
--     chave de dedup fica igual à da 0001, e as evidências antigas não mudam.
CREATE TABLE evidencias_nova (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    consulta_id INTEGER REFERENCES consultas (id) ON DELETE RESTRICT,
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    url TEXT,
    dominio TEXT,
    trecho TEXT NOT NULL CHECK (length(trecho) > 0),
    prova TEXT NOT NULL CHECK (prova IN ('escola_curso', 'escola', 'curso', 'unidade', 'ano', 'cargo', 'empresa', 'relacao')),
    forca TEXT NOT NULL CHECK (forca IN ('fraca', 'media', 'forte')),
    termo TEXT,
    coletada_em TEXT NOT NULL CHECK (coletada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    fato_em TEXT CHECK (fato_em IS NULL OR fato_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*'),
    versao_regras INTEGER NOT NULL CHECK (versao_regras > 0),
    localizador TEXT CHECK (localizador IS NULL OR length(trim(localizador)) > 0),
    ref_origem TEXT CHECK (ref_origem IS NULL OR length(trim(ref_origem)) > 0),
    chave_dedup TEXT GENERATED ALWAYS AS (
        pessoa_id || '|' || fonte || '|' || coalesce(url, '') || '|' ||
        coalesce(consulta_id, '') || '|' || prova ||
        CASE WHEN ref_origem IS NULL THEN '' ELSE '|' || ref_origem END
    ) STORED
) STRICT;

INSERT INTO evidencias_nova (id, pessoa_id, fonte, consulta_id, rodada_id, url, dominio, trecho, prova, forca, termo,
                             coletada_em, fato_em, versao_regras)
SELECT id, pessoa_id, fonte, consulta_id, rodada_id, url, dominio, trecho, prova, forca, termo,
       coletada_em, fato_em, versao_regras
  FROM evidencias;

DROP TABLE evidencias;
ALTER TABLE evidencias_nova RENAME TO evidencias;
CREATE UNIQUE INDEX evidencias_dedup ON evidencias (chave_dedup);
CREATE INDEX evidencias_pessoa ON evidencias (pessoa_id);

-- Devolve a sequência guardada (nunca para trás).
INSERT INTO sqlite_sequence (name, seq)
    SELECT name, seq FROM _seq_0004 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0004 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0004)
   AND seq < (SELECT s.seq FROM _seq_0004 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0004;

-- Relações conhecidas: o 1º grau do Gaba, pela presença no export completo
-- do LinkedIn (Connections.csv). Uma linha por perfil, pela chave forte, com
-- ou sem pessoa no banco: quem não tem âncora de ex-aluno fica só aqui, sem
-- nome, empresa ou cargo, e não vira pessoa (o gate de entrada no banco
-- continua exigindo a âncora). Quando a descoberta cria a pessoa, a relação
-- vira evidência dela.
--   conectado_em: a data da conexão no export ("Connected On");
--   visto_em:     a data do export mais novo em que o perfil apareceu;
--   ausente_desde: a data do primeiro export completo, mais novo que visto_em,
--                  em que o perfil não apareceu (fim da relação). Nula
--                  enquanto a relação vale.
CREATE TABLE relacoes_conhecidas (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    tipo_chave TEXT NOT NULL CHECK (tipo_chave = 'linkedin_slug'),
    chave TEXT NOT NULL CHECK (length(chave) > 0),
    relacao TEXT NOT NULL CHECK (relacao = 'primeiro_grau'),
    com TEXT NOT NULL CHECK (com = 'gaba'),
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    conectado_em TEXT CHECK (conectado_em IS NULL OR conectado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    visto_em TEXT NOT NULL CHECK (visto_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    ausente_desde TEXT CHECK (ausente_desde IS NULL OR (ausente_desde GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND ausente_desde > visto_em)),
    UNIQUE (tipo_chave, chave, relacao, com)
) STRICT;

CREATE INDEX relacoes_conhecidas_presentes ON relacoes_conhecidas (chave) WHERE ausente_desde IS NULL;

-- A chave canônica procura pessoas pelo nome normalizado a cada linha de
-- importação; sem índice, cada linha varreria a tabela inteira.
CREATE INDEX pessoas_nome_canonico ON pessoas (nome_canonico) WHERE nome_canonico IS NOT NULL;

-- Fontes de conjunto inteiro: o que cada uma prova e com que força. A força
-- da fonte é a da prova principal; a de cada evidência fica no código do
-- importador e nunca passa da força da fonte. Continuam desligadas para a
-- descoberta, que não tem consulta para elas: entram pelo comando importar.
UPDATE fontes
   SET prova = '["escola_curso","cargo","empresa"]',
       forca = 'forte',
       motivo_desligada = 'conjunto inteiro: entra pelo comando importar cvm, não pela descoberta'
 WHERE codigo = 'cvm';

UPDATE fontes
   SET prova = '["relacao","cargo","empresa"]',
       forca = 'forte',
       motivo_desligada = 'conjunto inteiro: entra pelo comando importar connections, não pela descoberta'
 WHERE codigo = 'linkedin_export';
