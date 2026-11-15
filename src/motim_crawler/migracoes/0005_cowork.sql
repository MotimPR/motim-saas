-- motim: foreign_keys=off
-- Migração 0005: conferência perfil a perfil pelo Cowork, na conta do LinkedIn
-- do Gaba, com o Gaba revisando (decisões de 13 e 14/11/2026). O crawler só
-- gera a lista do dia e importa o resultado; nenhum código abre o LinkedIn.
--
-- A primeira linha pede ao aplicador (banco.py) que desligue as chaves
-- estrangeiras durante esta migração: ela recria pessoas e pessoa_lista para
-- acrescentar motivos ao CHECK, e as duas são tabelas-pai. É o procedimento
-- da documentação do SQLite (criar a nova, copiar, apagar a velha, renomear,
-- recriar índices e gatilhos), conferido com PRAGMA foreign_key_check antes
-- do COMMIT pelo aplicador, como na 0004.
--
-- Motivos novos, todos de descarte pela âncora (permanentes), que só a
-- conferência produz:
--   nao_usp:    a graduação não foi na USP;
--   so_pos:     o Largo aparece só na pós (pós, mestrado, doutorado, LL.M.);
--   outro_curso: o curso não é Direito (ou a unidade é outra da USP, que não
--               tem Direito).
-- Ribeirão Preto já tinha motivo próprio (ribeirao_preto_confirmada).

-- Guarda a sequência do AUTOINCREMENT de pessoas: o id nunca é reaproveitado.
CREATE TEMP TABLE _seq_0005 AS
    SELECT name, seq FROM sqlite_sequence WHERE name = 'pessoas';

CREATE TABLE pessoas_nova (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    nome TEXT,
    nome_canonico TEXT,
    cargo TEXT,
    cargo_fonte TEXT,
    empresa TEXT,
    cidade TEXT,
    papel TEXT CHECK (papel IS NULL OR papel IN ('decisor', 'ponte', 'nao_decisor', 'a_classificar', 'indefinido')),
    funcoes TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(funcoes) AND json_type(funcoes) = 'array'),
    marcas TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(marcas) AND json_type(marcas) = 'array'),
    unidade TEXT CHECK (unidade IS NULL OR unidade IN ('largo', 'ribeirao_preto')),
    evidencia_contraria INTEGER NOT NULL DEFAULT 0 CHECK (evidencia_contraria IN (0, 1)),
    status TEXT NOT NULL DEFAULT 'candidato' CHECK (status IN (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo TEXT,
    motivo_valor TEXT,
    motivos_disparados TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(motivos_disparados) AND json_type(motivos_disparados) = 'array'),
    nota INTEGER CHECK (nota IS NULL OR nota BETWEEN 0 AND 100),
    nota_detalhe TEXT CHECK (nota_detalhe IS NULL OR json_valid(nota_detalhe)),
    nota_versao INTEGER CHECK (nota_versao IS NULL OR nota_versao > 0),
    mesclada_em INTEGER REFERENCES pessoas (id) ON DELETE RESTRICT,
    criado_em TEXT NOT NULL CHECK (criado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    atualizado_em TEXT NOT NULL CHECK (atualizado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    confirmado_em TEXT CHECK (confirmado_em IS NULL OR confirmado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    cargo_conferido_em TEXT CHECK (cargo_conferido_em IS NULL OR cargo_conferido_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Motivo do vocabulário fechado.
    CHECK (motivo IS NULL OR motivo IN (
        'pediu_nao_abordar', 'eliminacao_lgpd', 'proximo_demais', 'contato_piloto',
        'cliente', 'ex_cliente', 'ribeirao_preto_confirmada', 'evidencia_contraria',
        'obituario', 'nao_usp', 'so_pos', 'outro_curso',
        'escritorio_advocacia', 'setor_publico', 'academia',
        'abaixo_nivel_decisao', 'negociacao_aberta', 'falta_curso', 'falta_unidade',
        'cargo_desatualizado', 'papel_a_classificar', 'erro_api', 'cota',
        'adiado_por_teto', 'posicao_nova_fora_do_perfil')),
    -- Todo status fora da fila exige motivo da categoria certa; os demais, nenhum.
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'cliente', 'contato_piloto', 'eliminacao_lgpd',
        'escritorio_advocacia', 'evidencia_contraria', 'ex_cliente', 'nao_usp', 'obituario',
        'outro_curso', 'pediu_nao_abordar', 'proximo_demais', 'ribeirao_preto_confirmada',
        'setor_publico', 'so_pos'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'cota', 'erro_api',
        'falta_curso', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cota', 'erro_api', 'negociacao_aberta'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL),
    -- Confirmado tem data de confirmação.
    CHECK (status <> 'confirmado' OR confirmado_em IS NOT NULL)
) STRICT;

INSERT INTO pessoas_nova (id, nome, nome_canonico, cargo, cargo_fonte, empresa, cidade, papel, funcoes, marcas,
                          unidade, evidencia_contraria, status, motivo, motivo_valor, motivos_disparados, nota,
                          nota_detalhe, nota_versao, mesclada_em, criado_em, atualizado_em, confirmado_em,
                          cargo_conferido_em)
SELECT id, nome, nome_canonico, cargo, cargo_fonte, empresa, cidade, papel, funcoes, marcas,
       unidade, evidencia_contraria, status, motivo, motivo_valor, motivos_disparados, nota,
       nota_detalhe, nota_versao, mesclada_em, criado_em, atualizado_em, confirmado_em,
       cargo_conferido_em
  FROM pessoas;

DROP TABLE pessoas;
ALTER TABLE pessoas_nova RENAME TO pessoas;

CREATE INDEX pessoas_status ON pessoas (status);
CREATE INDEX pessoas_nome_canonico ON pessoas (nome_canonico) WHERE nome_canonico IS NOT NULL;

-- Os gatilhos de pessoas caíram com a tabela velha; voltam iguais aos da 0001.
CREATE TRIGGER pessoas_protege_criado_em
BEFORE UPDATE OF criado_em ON pessoas
WHEN NEW.criado_em IS NOT OLD.criado_em
BEGIN
    SELECT RAISE(ABORT, 'criado_em é protegido contra reescrita');
END;

CREATE TRIGGER pessoas_protege_confirmado_em
BEFORE UPDATE OF confirmado_em ON pessoas
WHEN OLD.confirmado_em IS NOT NULL AND NEW.confirmado_em IS NOT OLD.confirmado_em
BEGIN
    SELECT RAISE(ABORT, 'confirmado_em é protegido contra reescrita');
END;

CREATE TRIGGER pessoas_transicao_insert
AFTER INSERT ON pessoas
BEGIN
    INSERT INTO transicoes (pessoa_id, de, para, motivo, motivo_valor, em)
    VALUES (NEW.id, NULL, NEW.status, NEW.motivo, NEW.motivo_valor, NEW.atualizado_em);
END;

CREATE TRIGGER pessoas_transicao_update
AFTER UPDATE OF status, motivo ON pessoas
WHEN NEW.status IS NOT OLD.status OR NEW.motivo IS NOT OLD.motivo
BEGIN
    INSERT INTO transicoes (pessoa_id, de, para, motivo, motivo_valor, em)
    VALUES (NEW.id, OLD.status, NEW.status, NEW.motivo, NEW.motivo_valor, NEW.atualizado_em);
END;

-- Devolve a sequência guardada (nunca para trás).
INSERT INTO sqlite_sequence (name, seq)
    SELECT name, seq FROM _seq_0005 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0005 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0005)
   AND seq < (SELECT s.seq FROM _seq_0005 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0005;

-- pessoa_lista: os mesmos motivos novos, com as colunas da abordagem (0002)
-- na mesma ordem e com os mesmos CHECK.
CREATE TABLE pessoa_lista_nova (
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    status TEXT NOT NULL DEFAULT 'candidato' CHECK (status IN (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo TEXT,
    motivo_valor TEXT,
    atualizado_em TEXT NOT NULL CHECK (atualizado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    abordado_em TEXT
        CHECK (abordado_em IS NULL OR abordado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    hubspot_id TEXT
        CHECK ((hubspot_id IS NULL OR length(trim(hubspot_id)) > 0)
               AND (hubspot_id IS NULL) = (abordado_em IS NULL)),
    PRIMARY KEY (pessoa_id, lista_id),
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'cliente', 'contato_piloto', 'eliminacao_lgpd',
        'escritorio_advocacia', 'evidencia_contraria', 'ex_cliente', 'nao_usp', 'obituario',
        'outro_curso', 'pediu_nao_abordar', 'proximo_demais', 'ribeirao_preto_confirmada',
        'setor_publico', 'so_pos'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'cota', 'erro_api',
        'falta_curso', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cota', 'erro_api', 'negociacao_aberta'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL)
) STRICT;

INSERT INTO pessoa_lista_nova (pessoa_id, lista_id, status, motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id)
SELECT pessoa_id, lista_id, status, motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id
  FROM pessoa_lista;

DROP TABLE pessoa_lista;
ALTER TABLE pessoa_lista_nova RENAME TO pessoa_lista;

CREATE INDEX pessoa_lista_abordado ON pessoa_lista (abordado_em) WHERE abordado_em IS NOT NULL;

-- Os gatilhos de pessoa_lista caíram com a tabela velha; voltam iguais aos da 0002.
CREATE TRIGGER pessoa_lista_protege_abordado_em
BEFORE UPDATE OF abordado_em, hubspot_id ON pessoa_lista
WHEN OLD.abordado_em IS NOT NULL AND (NEW.abordado_em IS NULL OR NEW.abordado_em < OLD.abordado_em)
BEGIN
    SELECT RAISE(ABORT, 'abordado_em só anda para a frente');
END;

CREATE TRIGGER pessoa_lista_transicao_status
AFTER UPDATE OF status, motivo ON pessoa_lista
WHEN NEW.status IS NOT OLD.status OR NEW.motivo IS NOT OLD.motivo
BEGIN
    INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, de, para, motivo, motivo_valor, em)
    VALUES (NEW.pessoa_id, NEW.lista_id, 'status', OLD.status, NEW.status, NEW.motivo, NEW.motivo_valor, NEW.atualizado_em);
END;

CREATE TRIGGER pessoa_lista_transicao_abordagem_insert
AFTER INSERT ON pessoa_lista
WHEN NEW.abordado_em IS NOT NULL
BEGIN
    INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, de, para, hubspot_id, em)
    VALUES (NEW.pessoa_id, NEW.lista_id, 'abordagem', NULL, NEW.status, NEW.hubspot_id, NEW.abordado_em);
END;

CREATE TRIGGER pessoa_lista_transicao_abordagem_update
AFTER UPDATE OF abordado_em, hubspot_id ON pessoa_lista
WHEN NEW.abordado_em IS NOT NULL
 AND (NEW.abordado_em IS NOT OLD.abordado_em OR NEW.hubspot_id IS NOT OLD.hubspot_id)
BEGIN
    INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, de, para, hubspot_id, em)
    VALUES (NEW.pessoa_id, NEW.lista_id, 'abordagem', OLD.status, NEW.status, NEW.hubspot_id, NEW.abordado_em);
END;

-- Conferências: uma linha por pessoa numa lista do dia do Cowork.
--   tipo:   reconfirmar (cargo de quem vai receber mensagem) ou confirmar
--           (curso, unidade, ano, cargo e empresa de quem ainda não foi
--           confirmado);
--   ordem:  a linha no arquivo do dia (as reconfirmações vêm primeiro);
--   estado: pendente até a importação; depois conferida (confere ou não
--           confere), inconclusiva ou nao_aberta (o perfil não abriu);
--   tentativas: conferências sem sucesso (inconclusiva ou não aberta) que a
--           pessoa acumulou até esta, inclusive.
-- Uma pessoa entra no máximo uma vez por data, e só tem uma conferência
-- pendente por vez: quem está numa lista em aberto não entra em outra.
CREATE TABLE conferencias (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    data TEXT NOT NULL CHECK (data GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    tipo TEXT NOT NULL CHECK (tipo IN ('reconfirmar', 'confirmar')),
    ordem INTEGER NOT NULL CHECK (ordem > 0),
    estado TEXT NOT NULL DEFAULT 'pendente' CHECK (estado IN ('pendente', 'conferida', 'inconclusiva', 'nao_aberta')),
    resultado TEXT CHECK (resultado IS NULL OR resultado IN ('confere', 'nao_confere', 'inconclusivo', 'nao_abriu')),
    tentativas INTEGER NOT NULL DEFAULT 0 CHECK (tentativas >= 0),
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    conferida_em TEXT CHECK (conferida_em IS NULL OR conferida_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    UNIQUE (pessoa_id, data),
    UNIQUE (lista_id, data, ordem),
    -- Pendente não tem resultado nem data de conferência; concluída tem os dois.
    CHECK ((estado = 'pendente') = (resultado IS NULL)),
    CHECK ((estado = 'pendente') = (conferida_em IS NULL)),
    CHECK (conferida_em IS NULL OR conferida_em >= criada_em),
    -- O estado acompanha o resultado.
    CHECK (estado <> 'conferida' OR resultado IN ('confere', 'nao_confere')),
    CHECK (estado <> 'inconclusiva' OR resultado = 'inconclusivo'),
    CHECK (estado <> 'nao_aberta' OR resultado = 'nao_abriu')
) STRICT;

CREATE UNIQUE INDEX conferencias_uma_pendente ON conferencias (pessoa_id) WHERE estado = 'pendente';
CREATE INDEX conferencias_data ON conferencias (data, estado);

-- O Cowork é fonte das evidências da conferência: força forte (o Gaba revisa
-- cada linha). Não é fonte de descoberta, e nenhum código abre o LinkedIn.
INSERT INTO fontes (codigo, nome, tipo, prova, forca, validade_dias, ia_permitida, verificavel_por_robo, enabled, motivo_desligada) VALUES
    ('cowork', 'Cowork na conta do Gaba, com o Gaba revisando', 'manual',
     '["escola_curso","escola","curso","unidade","ano","cargo","empresa"]', 'forte', NULL, 0, 0, 0,
     'não é fonte de descoberta: entra pelo comando cowork importar');
