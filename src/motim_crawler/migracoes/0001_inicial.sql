-- Migração 0001: esquema inicial do banco de relacionamento.
-- Aplicada por PRAGMA user_version (ver banco.py). Migração aplicada não se
-- edita: mudança de esquema entra num arquivo novo, com o próximo número.
--
-- Vocabulário fechado em CHECK. Os valores repetem motim_crawler/motivos.py,
-- e um teste de contrato confere os dois lados.
-- Lembrete do SQLite: "x IN (...)" com x nulo dá nulo, e CHECK nulo passa.
-- Por isso todo CHECK que exige valor escreve "x IS NOT NULL AND x IN (...)".

-- Fontes: o que cada uma prova e com que força.
CREATE TABLE fontes (
    codigo TEXT PRIMARY KEY,
    nome TEXT NOT NULL,
    tipo TEXT NOT NULL CHECK (tipo IN ('termo', 'conjunto', 'manual')),
    prova TEXT NOT NULL CHECK (json_valid(prova) AND json_type(prova) = 'array'),
    forca TEXT NOT NULL CHECK (forca IN ('fraca', 'media', 'forte')),
    validade_dias INTEGER CHECK (validade_dias IS NULL OR validade_dias > 0),
    ia_permitida INTEGER NOT NULL CHECK (ia_permitida IN (0, 1)),
    verificavel_por_robo INTEGER NOT NULL CHECK (verificavel_por_robo IN (0, 1)),
    enabled INTEGER NOT NULL CHECK (enabled IN (0, 1)),
    motivo_desligada TEXT,
    CHECK (enabled = 1 OR (motivo_desligada IS NOT NULL AND length(trim(motivo_desligada)) > 0))
) STRICT;

-- Fonte nova nasce conservadora: força fraca até a precisão ser medida.
-- Todas desligadas: este PR não tem cliente de API nenhum.
INSERT INTO fontes (codigo, nome, tipo, prova, forca, validade_dias, ia_permitida, verificavel_por_robo, enabled, motivo_desligada) VALUES
    ('brave_search', 'Brave Search API', 'termo', '["escola","curso","cargo","empresa"]', 'fraca', 60, 1, 1, 0, 'sem cliente: entra no próximo PR'),
    ('cvm', 'CVM, formulário de referência', 'conjunto', '["cargo","empresa"]', 'fraca', 365, 1, 1, 0, 'sem cliente: falta conferir o encoding dos arquivos'),
    ('apollo', 'Apollo, busca sem crédito', 'termo', '["cargo","empresa"]', 'fraca', 90, 0, 1, 0, 'sem cliente: entra depois da F0'),
    ('linkedin_export', 'Export oficial do LinkedIn do Gaba', 'conjunto', '["relacao"]', 'fraca', NULL, 0, 0, 0, 'export ainda não recebido'),
    ('sales_navigator', 'Sales Navigator, export em baixo volume', 'conjunto', '["cargo","empresa","relacao"]', 'fraca', 90, 0, 0, 0, 'sem importador ainda'),
    ('hubspot', 'HubSpot, só leitura', 'conjunto', '["exclusao"]', 'fraca', 1, 0, 1, 0, 'sem cliente: entra no próximo PR'),
    ('manual', 'Indicação manual (entra pela descoberta)', 'manual', '[]', 'fraca', NULL, 0, 0, 1, NULL);

-- Registro de consultas. A definição versionada (sem nomes) fica no código;
-- aqui ficam o estado e as estatísticas.
CREATE TABLE consultas (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    texto TEXT NOT NULL CHECK (length(trim(texto)) > 0),
    tier INTEGER NOT NULL DEFAULT 1 CHECK (tier BETWEEN 1 AND 9),
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    motivo_desligada TEXT,
    fixa_por_estrategia INTEGER NOT NULL DEFAULT 0 CHECK (fixa_por_estrategia IN (0, 1)),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    UNIQUE (fonte, texto),
    CHECK (enabled = 1 OR (motivo_desligada IS NOT NULL AND length(trim(motivo_desligada)) > 0))
) STRICT;

-- Listas de afinidade que se apoiam no banco.
CREATE TABLE listas (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    codigo TEXT NOT NULL UNIQUE CHECK (codigo GLOB '[a-z]*' AND codigo NOT GLOB '*[^a-z0-9_]*'),
    nome TEXT NOT NULL,
    descricao TEXT,
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z')
) STRICT;

INSERT INTO listas (codigo, nome, descricao, criada_em) VALUES
    ('direito_usp', 'Direito USP', 'Ex-alunos da Faculdade de Direito da USP (Largo São Francisco)', '2026-11-13T00:00:00Z');

-- Pessoas. O id nunca é reaproveitado (AUTOINCREMENT).
CREATE TABLE pessoas (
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
        'obituario', 'escritorio_advocacia', 'setor_publico', 'academia',
        'abaixo_nivel_decisao', 'negociacao_aberta', 'falta_curso', 'falta_unidade',
        'cargo_desatualizado', 'papel_a_classificar', 'erro_api', 'cota',
        'adiado_por_teto', 'posicao_nova_fora_do_perfil')),
    -- Todo status fora da fila exige motivo da categoria certa; os demais, nenhum.
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'cliente', 'contato_piloto', 'eliminacao_lgpd',
        'escritorio_advocacia', 'evidencia_contraria', 'ex_cliente', 'obituario',
        'pediu_nao_abordar', 'proximo_demais', 'ribeirao_preto_confirmada', 'setor_publico'))),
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

-- Datas protegidas contra reescrita: criado_em nunca muda; confirmado_em,
-- uma vez escrito, também não.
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

-- Transições de status, gravadas por gatilho na mesma transação.
CREATE TABLE transicoes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    de TEXT,
    para TEXT NOT NULL CHECK (para IN (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo TEXT,
    motivo_valor TEXT,
    em TEXT NOT NULL CHECK (em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z')
) STRICT;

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

-- Lápides: só o HMAC da chave, com a versão do hash, motivo e data. Sem nome.
CREATE TABLE lapides (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chave_hash TEXT NOT NULL UNIQUE CHECK (length(chave_hash) = 64 AND chave_hash NOT GLOB '*[^0-9a-f]*'),
    versao_hash INTEGER NOT NULL CHECK (versao_hash > 0),
    motivo TEXT NOT NULL CHECK (motivo IN ('pediu_nao_abordar', 'eliminacao_lgpd')),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z')
) STRICT;

-- Identificadores por pessoa: slug atual e antigos, Sales Navigator, Apollo, CVM.
CREATE TABLE identificadores (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    tipo TEXT NOT NULL CHECK (tipo IN ('linkedin_slug', 'sales_navigator', 'apollo', 'cvm', 'hubspot')),
    valor TEXT NOT NULL CHECK (length(valor) > 0),
    versao_chave INTEGER NOT NULL CHECK (versao_chave > 0),
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    desde TEXT NOT NULL CHECK (desde GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    ate TEXT CHECK (ate IS NULL OR (ate GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z' AND ate >= desde)),
    UNIQUE (tipo, valor)
) STRICT;

-- Segunda barreira da lápide: chave com lápide não entra, nem por SQL solto.
-- motim_lapide_hash é registrada na conexão (banco.py) com o segredo local;
-- conexão sem ela falha fechado ("no such function").
CREATE TRIGGER identificadores_barra_lapide
BEFORE INSERT ON identificadores
WHEN EXISTS (
    SELECT 1 FROM lapides l
    WHERE l.chave_hash = motim_lapide_hash(l.versao_hash, NEW.tipo, NEW.valor)
)
BEGIN
    SELECT RAISE(ABORT, 'chave com lápide');
END;

-- Rodadas: toda execução de etapa com --apply, inclusive a vazia e a que falha.
CREATE TABLE rodadas (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    etapa TEXT NOT NULL CHECK (etapa IN ('descoberta', 'enriquecimento', 'gate', 'confirmacao', 'repontuar')),
    status TEXT NOT NULL CHECK (status IN ('em_andamento', 'ok', 'parcial', 'abortada', 'interrompida')),
    escopo TEXT NOT NULL CHECK (length(escopo) > 0),
    parametros TEXT NOT NULL CHECK (json_valid(parametros) AND json_type(parametros) = 'object'),
    versao TEXT NOT NULL,
    versao_regras INTEGER NOT NULL CHECK (versao_regras > 0),
    iniciada_em TEXT NOT NULL CHECK (iniciada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    terminada_em TEXT CHECK (terminada_em IS NULL OR terminada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    -- Contadores sempre escritos, nunca nulos.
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
    -- Rodada aberta não tem fim; rodada fechada tem.
    CHECK ((status = 'em_andamento') = (terminada_em IS NULL)),
    CHECK (terminada_em IS NULL OR terminada_em >= iniciada_em)
) STRICT;

-- A série: uma linha por rodada e consulta. A saúde das fontes é vista derivada.
CREATE TABLE rodada_consulta (
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    consulta_id INTEGER NOT NULL REFERENCES consultas (id) ON DELETE RESTRICT,
    status TEXT NOT NULL CHECK (status IN ('ok', 'pendente', 'erro', 'pulada')),
    motivo TEXT CHECK (motivo IS NULL OR motivo IN ('erro_api', 'cota', 'adiado_por_teto')),
    detalhe TEXT,
    http_status INTEGER CHECK (http_status IS NULL OR http_status BETWEEN 100 AND 599),
    chamadas INTEGER NOT NULL DEFAULT 0 CHECK (chamadas >= 0),
    resultados INTEGER NOT NULL DEFAULT 0 CHECK (resultados >= 0),
    novos_unicos INTEGER NOT NULL DEFAULT 0 CHECK (novos_unicos >= 0),
    duplicados INTEGER NOT NULL DEFAULT 0 CHECK (duplicados >= 0),
    descartados INTEGER NOT NULL DEFAULT 0 CHECK (descartados >= 0),
    PRIMARY KEY (rodada_id, consulta_id),
    -- Pendente e erro dizem por quê.
    CHECK (status IN ('ok', 'pulada') OR motivo IS NOT NULL)
) STRICT;

-- Evidências. A chave de dedup é gerada sem coluna nula: o UNIQUE do SQLite
-- aceita vários nulos, então url e consulta entram com coalesce.
CREATE TABLE evidencias (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    consulta_id INTEGER REFERENCES consultas (id) ON DELETE RESTRICT,
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    url TEXT,
    dominio TEXT,
    trecho TEXT NOT NULL CHECK (length(trecho) > 0),
    prova TEXT NOT NULL CHECK (prova IN ('escola_curso', 'escola', 'curso', 'unidade', 'ano', 'cargo', 'empresa')),
    forca TEXT NOT NULL CHECK (forca IN ('fraca', 'media', 'forte')),
    termo TEXT,
    coletada_em TEXT NOT NULL CHECK (coletada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    fato_em TEXT CHECK (fato_em IS NULL OR fato_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*'),
    versao_regras INTEGER NOT NULL CHECK (versao_regras > 0),
    chave_dedup TEXT GENERATED ALWAYS AS (
        pessoa_id || '|' || fonte || '|' || coalesce(url, '') || '|' ||
        coalesce(consulta_id, '') || '|' || prova
    ) STORED
) STRICT;

CREATE UNIQUE INDEX evidencias_dedup ON evidencias (chave_dedup);

-- Exclusões: quem não abordar, com a data da sincronização que as trouxe.
CREATE TABLE exclusoes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    tipo TEXT NOT NULL CHECK (tipo IN ('pessoa', 'empresa')),
    pessoa_id INTEGER REFERENCES pessoas (id) ON DELETE RESTRICT,
    empresa TEXT,
    motivo TEXT NOT NULL CHECK (motivo IN (
        'pediu_nao_abordar', 'eliminacao_lgpd', 'proximo_demais', 'contato_piloto',
        'cliente', 'ex_cliente', 'negociacao_aberta')),
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    sincronizada_em TEXT NOT NULL CHECK (sincronizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    CHECK ((tipo = 'pessoa' AND pessoa_id IS NOT NULL AND empresa IS NULL)
        OR (tipo = 'empresa' AND empresa IS NOT NULL AND pessoa_id IS NULL))
) STRICT;

-- Pessoa por lista, com status próprio e as mesmas regras de motivo.
CREATE TABLE pessoa_lista (
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    status TEXT NOT NULL DEFAULT 'candidato' CHECK (status IN (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo TEXT,
    motivo_valor TEXT,
    atualizado_em TEXT NOT NULL CHECK (atualizado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    PRIMARY KEY (pessoa_id, lista_id),
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'cliente', 'contato_piloto', 'eliminacao_lgpd',
        'escritorio_advocacia', 'evidencia_contraria', 'ex_cliente', 'obituario',
        'pediu_nao_abordar', 'proximo_demais', 'ribeirao_preto_confirmada', 'setor_publico'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'cota', 'erro_api',
        'falta_curso', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cota', 'erro_api', 'negociacao_aberta'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL)
) STRICT;

CREATE INDEX pessoas_status ON pessoas (status);
CREATE INDEX identificadores_pessoa ON identificadores (pessoa_id);
CREATE INDEX evidencias_pessoa ON evidencias (pessoa_id);
CREATE INDEX transicoes_pessoa ON transicoes (pessoa_id);
CREATE INDEX rodadas_etapa ON rodadas (etapa, status);
