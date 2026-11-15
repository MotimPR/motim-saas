-- motim: foreign_keys=off
-- Migração 0008: gate que grava status e a terceira camada (passo 4 do crawler).
--
-- O que muda, pela proposta (seção "Os dois gates", ajuste pendente do passo 4):
--
-- 1. Só a âncora descarta. Até aqui o CHECK de "descartado" aceitava também os
--    vetos (cliente, ex-cliente, pediu para não ser abordado...) e o cargo fora
--    do recorte (escritório, setor público, academia, abaixo do nível de
--    decisão): o mesmo nome de status servia à âncora e ao recorte. Agora
--    "descartado" aceita só a âncora contrariada (ribeirao_preto_confirmada,
--    evidencia_contraria, obituario, nao_usp, so_pos, outro_curso), e veto e
--    recorte passam a "estacionado", que é reversível: a pessoa continua no
--    banco e na lista, só fora da fila ativa.
--    Nenhum código gravou descarte por veto ou recorte (a etapa do gate não
--    existia), mas, se houver linha assim, ela vira "estacionado" com o mesmo
--    motivo, e a mudança fica registrada nas transições.
-- 2. Dois motivos novos: falta_empresa (transitório, campo mínimo da decisão
--    15) e conferencia_inconclusiva (inconclusivo: a conferência do Cowork não
--    concluiu, e inconclusivo nunca descarta).
-- 3. A terceira camada, separada: elegibilidade_lista, uma linha por pessoa e
--    lista com a situação da abordagem (elegível, aguarda confirmação,
--    pendente, vetada, fora do recorte, pausada, já abordada), o motivo
--    decisivo e todos os que dispararam. A mudança de situação fica em
--    transicoes_elegibilidade, gravada por gatilho.
--
-- pessoas e pessoa_lista são recriadas pelo roteiro do SQLite (criar a nova,
-- copiar, apagar a velha, renomear, recriar índices e gatilhos), com as
-- chaves estrangeiras desligadas porque pessoas é tabela-pai, como na 0005.
-- As colunas, a ordem delas e os demais CHECK ficam iguais aos da 0005.

-- Guarda a sequência do AUTOINCREMENT de pessoas: o id nunca é reaproveitado.
CREATE TEMP TABLE _seq_0008 AS
    SELECT name, seq FROM sqlite_sequence WHERE name = 'pessoas';

-- Momento da migração, para as transições da conversão.
CREATE TEMP TABLE _agora_0008 AS SELECT strftime('%Y-%m-%dT%H:%M:%SZ', 'now') AS em;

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
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cargo_desatualizado', 'cliente',
        'conferencia_inconclusiva', 'contato_piloto', 'cota', 'eliminacao_lgpd', 'erro_api',
        'escritorio_advocacia', 'evidencia_contraria', 'ex_cliente', 'falta_curso', 'falta_empresa',
        'falta_unidade', 'nao_usp', 'negociacao_aberta', 'obituario', 'outro_curso', 'papel_a_classificar',
        'pediu_nao_abordar', 'posicao_nova_fora_do_perfil', 'proximo_demais', 'ribeirao_preto_confirmada',
        'setor_publico', 'so_pos')),
    -- Todo status fora da fila exige motivo da categoria certa; os demais, nenhum.
    -- Só a âncora descarta.
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'evidencia_contraria', 'nao_usp', 'obituario', 'outro_curso', 'ribeirao_preto_confirmada', 'so_pos'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'erro_api',
        'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    -- Veto, cargo fora do recorte e CRM estacionam (reversível).
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'erro_api', 'escritorio_advocacia', 'ex_cliente',
        'negociacao_aberta', 'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL),
    -- Confirmado tem data de confirmação.
    CHECK (status <> 'confirmado' OR confirmado_em IS NOT NULL)
) STRICT;

-- A âncora contrariada, a única que descarta.
CREATE TEMP TABLE _ancora_0008 (motivo TEXT PRIMARY KEY);
INSERT INTO _ancora_0008 (motivo) VALUES
    ('evidencia_contraria'), ('nao_usp'), ('obituario'), ('outro_curso'), ('ribeirao_preto_confirmada'), ('so_pos');

INSERT INTO pessoas_nova (id, nome, nome_canonico, cargo, cargo_fonte, empresa, cidade, papel, funcoes, marcas,
                          unidade, evidencia_contraria, status, motivo, motivo_valor, motivos_disparados, nota,
                          nota_detalhe, nota_versao, mesclada_em, criado_em, atualizado_em, confirmado_em,
                          cargo_conferido_em)
SELECT id, nome, nome_canonico, cargo, cargo_fonte, empresa, cidade, papel, funcoes, marcas,
       unidade, evidencia_contraria,
       CASE WHEN status = 'descartado' AND motivo NOT IN (SELECT motivo FROM _ancora_0008)
            THEN 'estacionado' ELSE status END,
       motivo, motivo_valor, motivos_disparados, nota,
       nota_detalhe, nota_versao, mesclada_em, criado_em, atualizado_em, confirmado_em,
       cargo_conferido_em
  FROM pessoas;

-- A conversão fica registrada: descartado por veto ou recorte vira estacionado.
INSERT INTO transicoes (pessoa_id, de, para, motivo, motivo_valor, em)
SELECT p.id, 'descartado', 'estacionado', p.motivo, 'migração 0008: veto e recorte não descartam',
       (SELECT em FROM _agora_0008)
  FROM pessoas p
 WHERE p.status = 'descartado' AND p.motivo NOT IN (SELECT motivo FROM _ancora_0008);

DROP TABLE pessoas;
ALTER TABLE pessoas_nova RENAME TO pessoas;

CREATE INDEX pessoas_status ON pessoas (status);
CREATE INDEX pessoas_nome_canonico ON pessoas (nome_canonico) WHERE nome_canonico IS NOT NULL;

-- Os gatilhos de pessoas caíram com a tabela velha; voltam iguais aos da 0005.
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
    SELECT name, seq FROM _seq_0008 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0008 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0008)
   AND seq < (SELECT s.seq FROM _seq_0008 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0008;

-- pessoa_lista: as mesmas regras de motivo, com as colunas da abordagem (0002)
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
        'evidencia_contraria', 'nao_usp', 'obituario', 'outro_curso', 'ribeirao_preto_confirmada', 'so_pos'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'erro_api',
        'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'erro_api', 'escritorio_advocacia', 'ex_cliente',
        'negociacao_aberta', 'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL)
) STRICT;

INSERT INTO pessoa_lista_nova (pessoa_id, lista_id, status, motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id)
SELECT pessoa_id, lista_id,
       CASE WHEN status = 'descartado' AND motivo NOT IN (SELECT motivo FROM _ancora_0008)
            THEN 'estacionado' ELSE status END,
       motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id
  FROM pessoa_lista;

INSERT INTO transicoes_lista (pessoa_id, lista_id, evento, de, para, motivo, motivo_valor, em)
SELECT pessoa_id, lista_id, 'status', 'descartado', 'estacionado', motivo,
       'migração 0008: veto e recorte não descartam', (SELECT em FROM _agora_0008)
  FROM pessoa_lista
 WHERE status = 'descartado' AND motivo NOT IN (SELECT motivo FROM _ancora_0008);

DROP TABLE pessoa_lista;
ALTER TABLE pessoa_lista_nova RENAME TO pessoa_lista;

DROP TABLE _ancora_0008;
DROP TABLE _agora_0008;

CREATE INDEX pessoa_lista_abordado ON pessoa_lista (abordado_em) WHERE abordado_em IS NOT NULL;

-- Os gatilhos de pessoa_lista caíram com a tabela velha; voltam iguais aos da 0005.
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

-- A terceira camada: a abordagem da pessoa naquela lista, recalculada pelo
-- gate a cada rodada, sempre por elegivel_para_abordar. Uma linha por pessoa
-- e lista, com a situação, o motivo decisivo (toda saída da fila leva um) e
-- todos os motivos que dispararam, na ordem fixa.
CREATE TABLE elegibilidade_lista (
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    situacao TEXT NOT NULL CHECK (situacao IN (
        'elegivel', 'aguarda_confirmacao', 'pendente', 'vetada', 'fora_do_recorte', 'pausada', 'ja_abordada')),
    motivo TEXT,
    disparados TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(disparados) AND json_type(disparados) = 'array'),
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    avaliada_em TEXT NOT NULL CHECK (avaliada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    PRIMARY KEY (pessoa_id, lista_id),
    -- Na fila, ou ainda sem confirmação: sem motivo. Toda saída da fila: com motivo da categoria certa.
    CHECK (situacao NOT IN ('elegivel', 'aguarda_confirmacao') OR motivo IS NULL),
    CHECK (situacao <> 'pendente' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'erro_api',
        'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (situacao <> 'vetada' OR (motivo IS NOT NULL AND motivo IN (
        'cliente', 'contato_piloto', 'eliminacao_lgpd', 'evidencia_contraria', 'ex_cliente', 'nao_usp',
        'negociacao_aberta', 'obituario', 'outro_curso', 'pediu_nao_abordar', 'proximo_demais',
        'ribeirao_preto_confirmada', 'so_pos'))),
    CHECK (situacao <> 'fora_do_recorte' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'escritorio_advocacia', 'setor_publico'))),
    CHECK (situacao <> 'pausada' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (situacao <> 'ja_abordada' OR (motivo IS NOT NULL AND motivo IN ('ja_abordado')))
) STRICT;

CREATE INDEX elegibilidade_lista_situacao ON elegibilidade_lista (lista_id, situacao);

-- Mudança de situação, gravada por gatilho na mesma transação.
CREATE TABLE transicoes_elegibilidade (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    de TEXT,
    para TEXT NOT NULL CHECK (para IN (
        'elegivel', 'aguarda_confirmacao', 'pendente', 'vetada', 'fora_do_recorte', 'pausada', 'ja_abordada')),
    motivo TEXT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    em TEXT NOT NULL CHECK (em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z')
) STRICT;

CREATE INDEX transicoes_elegibilidade_pessoa ON transicoes_elegibilidade (pessoa_id);

CREATE TRIGGER elegibilidade_lista_transicao_insert
AFTER INSERT ON elegibilidade_lista
BEGIN
    INSERT INTO transicoes_elegibilidade (pessoa_id, lista_id, de, para, motivo, rodada_id, em)
    VALUES (NEW.pessoa_id, NEW.lista_id, NULL, NEW.situacao, NEW.motivo, NEW.rodada_id, NEW.avaliada_em);
END;

CREATE TRIGGER elegibilidade_lista_transicao_update
AFTER UPDATE OF situacao, motivo ON elegibilidade_lista
WHEN NEW.situacao IS NOT OLD.situacao OR NEW.motivo IS NOT OLD.motivo
BEGIN
    INSERT INTO transicoes_elegibilidade (pessoa_id, lista_id, de, para, motivo, rodada_id, em)
    VALUES (NEW.pessoa_id, NEW.lista_id, OLD.situacao, NEW.situacao, NEW.motivo, NEW.rodada_id, NEW.avaliada_em);
END;
