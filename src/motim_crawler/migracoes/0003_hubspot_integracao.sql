-- Migração 0003: integração com o HubSpot (decisões de 13/11/2026).
-- O crawler lê do HubSpot as exclusões (clientes, ex-clientes e negociação
-- aberta) e cria, na abordagem, o contato e o negócio de quem foi abordado.

-- Exclusões: a chave canônica da empresa (normalizar_empresa), para a
-- comparação não depender da grafia, e o id do objeto do HubSpot que gerou a
-- linha. As duas são opcionais: exclusão manual não tem id do HubSpot.
ALTER TABLE exclusoes ADD COLUMN empresa_chave TEXT
    CHECK (empresa_chave IS NULL OR (tipo = 'empresa' AND length(trim(empresa_chave)) > 0));
ALTER TABLE exclusoes ADD COLUMN hubspot_id TEXT
    CHECK (hubspot_id IS NULL OR length(trim(hubspot_id)) > 0);

CREATE INDEX exclusoes_empresa_chave ON exclusoes (empresa_chave) WHERE empresa_chave IS NOT NULL;
CREATE INDEX exclusoes_pessoa ON exclusoes (pessoa_id) WHERE pessoa_id IS NOT NULL;

-- Sincronizações de exclusões que deram certo. Só a carga inteira grava uma
-- linha, na mesma transação que troca o conjunto de exclusões; a fila de
-- abordagem fica bloqueada se a mais nova for velha demais ou se não houver
-- nenhuma.
CREATE TABLE sincronizacoes_exclusoes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    sincronizada_em TEXT NOT NULL CHECK (sincronizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    empresas_lidas INTEGER NOT NULL CHECK (empresas_lidas > 0),
    negocios_lidos INTEGER NOT NULL CHECK (negocios_lidos >= 0),
    exclusoes_gravadas INTEGER NOT NULL CHECK (exclusoes_gravadas >= 0),
    chamadas INTEGER NOT NULL CHECK (chamadas >= 0)
) STRICT;

CREATE INDEX sincronizacoes_exclusoes_em ON sincronizacoes_exclusoes (fonte, sincronizada_em);

-- Intenção de abordagem no HubSpot, gravada ANTES de chamar a API. Se o
-- processo cair no meio, a rodada seguinte retoma do passo em que parou, sem
-- criar um segundo contato nem um segundo negócio.
--   iniciada:   nada confirmado no HubSpot ainda;
--   contato_ok: o id do contato (criado ou reaproveitado) está gravado;
--   negocio_ok: o id do negócio também;
--   concluida:  a abordagem foi gravada em pessoa_lista (mesma transação);
--   cancelada:  a elegibilidade recusou antes de qualquer criação confirmada.
CREATE TABLE hubspot_abordagens (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    estado TEXT NOT NULL CHECK (estado IN ('iniciada', 'contato_ok', 'negocio_ok', 'concluida', 'cancelada')),
    contato_id TEXT CHECK (contato_id IS NULL OR length(trim(contato_id)) > 0),
    contato_criado INTEGER CHECK (contato_criado IS NULL OR contato_criado IN (0, 1)),
    negocio_id TEXT CHECK (negocio_id IS NULL OR length(trim(negocio_id)) > 0),
    negocio_criado INTEGER CHECK (negocio_criado IS NULL OR negocio_criado IN (0, 1)),
    iniciada_em TEXT NOT NULL CHECK (iniciada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    atualizada_em TEXT NOT NULL CHECK (atualizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    CHECK (estado NOT IN ('contato_ok', 'negocio_ok', 'concluida') OR (contato_id IS NOT NULL AND contato_criado IS NOT NULL)),
    CHECK (estado NOT IN ('negocio_ok', 'concluida') OR (negocio_id IS NOT NULL AND negocio_criado IS NOT NULL)),
    CHECK (atualizada_em >= iniciada_em)
) STRICT;

-- No máximo uma abordagem em aberto por pessoa e lista.
CREATE UNIQUE INDEX hubspot_abordagens_aberta ON hubspot_abordagens (pessoa_id, lista_id)
    WHERE estado NOT IN ('concluida', 'cancelada');

-- A fonte hubspot não é fonte de descoberta: continua desligada para a etapa
-- de descoberta, que não tem adaptador para ela.
UPDATE fontes
   SET nome = 'HubSpot (CRM)',
       motivo_desligada = 'não é fonte de descoberta: sincroniza exclusões e cria a abordagem pelo comando hubspot'
 WHERE codigo = 'hubspot';
