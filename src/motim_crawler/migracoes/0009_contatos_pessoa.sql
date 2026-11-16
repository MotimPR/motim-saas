-- Migração 0009: e-mail e telefone de contato das conexões do Gaba (decisão 34,
-- nona rodada, 16/11/2026).
--
-- A decisão muda a minimização do PR #6, que descartava o e-mail do
-- Connections.csv na leitura. Agora o importador guarda:
--   - o e-mail das conexões que o liberaram ao Gaba (coluna Email Address do
--     Connections.csv), com a origem e a data do export;
--   - o telefone que a própria conexão escreveu numa mensagem que mandou ao
--     Gaba (messages.csv do arquivo completo), só o número, a origem e a data.
--     O texto da mensagem nunca é guardado.
-- O contato só sai do banco na abordagem, para o HubSpot (decisão 16). Nunca
-- vai a relatório, planilha, status, log, vault nem repositório.
--
-- A tabela segue o desenho de relacoes_conhecidas (0004): uma linha por chave
-- forte do perfil, com ou sem pessoa no banco. O export prova a relação, não a
-- escola, então a conexão não vira pessoa por ter e-mail; quando a descoberta
-- cria a pessoa com a âncora, o contato aparece pela chave forte dela em
-- identificadores. Por isso a ligação é pela chave, não por pessoa_id.
--   tipo:      email ou telefone;
--   valor:     normalizado (e-mail em minúsculas; telefone em E.164, +DDI...);
--   origem:    de onde veio (export_gaba_conexoes, export_gaba_mensagens ou
--              fonte_publica, que ainda não tem importador);
--   visto_em:  a data em que a origem mostrou o contato (a data do export, ou
--              a da mensagem); nunca recua;
--   rodada_id: a rodada que gravou ou viu por último.
-- Uma linha por chave, tipo e valor: o mesmo e-mail visto em duas origens é
-- uma linha só (fica a origem da primeira vez).
CREATE TABLE contatos_pessoa (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    tipo_chave TEXT NOT NULL CHECK (tipo_chave = 'linkedin_slug'),
    chave TEXT NOT NULL CHECK (length(chave) > 0),
    tipo TEXT NOT NULL CHECK (tipo IN ('email', 'telefone')),
    valor TEXT NOT NULL CHECK (length(valor) > 0),
    origem TEXT NOT NULL CHECK (origem IN ('export_gaba_conexoes', 'export_gaba_mensagens', 'fonte_publica')),
    visto_em TEXT NOT NULL CHECK (visto_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    -- A forma do valor, conferida pelo banco também (o código já normaliza):
    -- e-mail em minúsculas, sem espaço, com um @ e um ponto no domínio;
    -- telefone com +, de 8 a 15 dígitos, sem zero no começo do DDI.
    CHECK (
        (tipo = 'email' AND valor = lower(valor) AND valor GLOB '?*@?*.?*' AND valor NOT GLOB '*@*@*'
         AND valor NOT GLOB '*[ ,;<>()]*')
        OR
        (tipo = 'telefone' AND valor GLOB '+[1-9]*' AND length(valor) BETWEEN 9 AND 16
         AND substr(valor, 2) NOT GLOB '*[^0-9]*')
    ),
    -- Origem e tipo andam juntos: o export de conexões só traz e-mail, e das
    -- mensagens só se lê telefone.
    CHECK (origem <> 'export_gaba_conexoes' OR tipo = 'email'),
    CHECK (origem <> 'export_gaba_mensagens' OR tipo = 'telefone'),
    UNIQUE (tipo_chave, chave, tipo, valor)
) STRICT;

CREATE INDEX contatos_pessoa_origem ON contatos_pessoa (origem, visto_em);

-- Segunda barreira da lápide: contato de chave com lápide não entra. A
-- importação já confere antes; o gatilho pega o caminho que esquecer.
CREATE TRIGGER contatos_pessoa_barra_lapide
BEFORE INSERT ON contatos_pessoa
WHEN EXISTS (
    SELECT 1 FROM lapides l
    WHERE l.chave_hash = motim_lapide_hash(l.versao_hash, NEW.tipo_chave, NEW.chave)
)
BEGIN
    SELECT RAISE(ABORT, 'contato de chave com lápide');
END;

-- Opt-out, eliminação e expurgo gravam a lápide antes de apagar: a lápide nova
-- apaga, na mesma transação, todo contato guardado da chave. Assim nenhum
-- caminho que grave lápide deixa e-mail ou telefone para trás.
CREATE TRIGGER lapides_apagam_contatos
AFTER INSERT ON lapides
BEGIN
    DELETE FROM contatos_pessoa
     WHERE motim_lapide_hash(NEW.versao_hash, tipo_chave, chave) = NEW.chave_hash;
END;
