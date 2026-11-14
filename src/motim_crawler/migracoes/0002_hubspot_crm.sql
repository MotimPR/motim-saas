-- Migração 0002: o HubSpot é o CRM; o banco local só descobre e qualifica.
-- Decisão de 13/11/2026: a pessoa entra no HubSpot só quando é abordada. Daí
-- em diante o relacionamento mora lá, e aqui fica a ligação por id e o que a
-- descoberta precisa (a data da abordagem, para a janela de reabordagem).
--
-- O tipo 'hubspot' já está no CHECK de identificadores desde a 0001, então
-- aquela tabela não precisa ser recriada.

-- Abordagem por pessoa e lista. As duas colunas só se preenchem juntas: quem
-- foi abordado tem data e id no HubSpot, quem não foi não tem nenhum dos dois.
-- ADD COLUMN aceita CHECK que olha outra coluna; a tabela não é recriada.
ALTER TABLE pessoa_lista ADD COLUMN abordado_em TEXT
    CHECK (abordado_em IS NULL OR abordado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z');
ALTER TABLE pessoa_lista ADD COLUMN hubspot_id TEXT
    CHECK ((hubspot_id IS NULL OR length(trim(hubspot_id)) > 0)
           AND (hubspot_id IS NULL) = (abordado_em IS NULL));

-- A abordagem só anda para a frente: a reabordagem troca a data por uma mais
-- nova, mas ninguém apaga nem recua a data de quem já foi abordado.
CREATE TRIGGER pessoa_lista_protege_abordado_em
BEFORE UPDATE OF abordado_em, hubspot_id ON pessoa_lista
WHEN OLD.abordado_em IS NOT NULL AND (NEW.abordado_em IS NULL OR NEW.abordado_em < OLD.abordado_em)
BEGIN
    SELECT RAISE(ABORT, 'abordado_em só anda para a frente');
END;

-- Transições por lista, gravadas por gatilho: mudança de status e abordagem.
CREATE TABLE transicoes_lista (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    evento TEXT NOT NULL CHECK (evento IN ('status', 'abordagem')),
    de TEXT,
    para TEXT NOT NULL CHECK (para IN (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo TEXT,
    motivo_valor TEXT,
    hubspot_id TEXT,
    em TEXT NOT NULL CHECK (em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Abordagem registra o id do HubSpot.
    CHECK (evento <> 'abordagem' OR (hubspot_id IS NOT NULL AND length(trim(hubspot_id)) > 0))
) STRICT;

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

CREATE INDEX transicoes_lista_pessoa ON transicoes_lista (pessoa_id);
CREATE INDEX pessoa_lista_abordado ON pessoa_lista (abordado_em) WHERE abordado_em IS NOT NULL;
