-- motim: foreign_keys=off
-- Migração 0010: a segunda lista de afinidade, warm_leads (decisão 35, décima
-- rodada, 17/11/2026), e a empresa como entidade de primeira classe.
--
-- O crawler passa a ser um banco central de contatos, consultável pela empresa
-- e pela pessoa. A lista warm_leads é guiada pela empresa, não pela formação:
-- as empresas-alvo vêm dos levantamentos do Sales Navigator (só o nível da
-- empresa, sem nome de pessoa) e quem acha a pessoa é o Cowork, na conta do
-- Gaba, a partir da empresa e do cargo.
--
-- O que entra:
-- 1. A lista warm_leads, ao lado da direito_usp.
-- 2. empresas: uma linha por empresa, com chave estável (a página da empresa no
--    LinkedIn; senão o domínio; senão o nome normalizado, marcado como chave
--    fraca) e a origem de onde veio primeiro.
-- 3. empresa_lista: a empresa em cada lista, com o rótulo atual e a prioridade.
--    Nada se perde: toda empresa importada fica, mesmo fora da fila (cliente
--    ativo, parceira, a confirmar, fora da lista); o rótulo decide só a fila.
--    A empresa que some da carga não é apagada: ganha ausente_desde.
-- 4. dados_empresa: os dados de cada levantamento (prioridade, situação no
--    funil, sinais, gatilhos, cargos dos decisores, caminho de apresentação,
--    rótulo), com a fonte e a data. Um levantamento novo é uma linha nova; o
--    anterior fica.
-- 5. vinculos: a pessoa ligada à empresa (cargo, desde quando, fonte). Abre a
--    porta para o histórico de cargos do passo 6 (vínculo fechado tem ate).
-- 6. levantamentos: a tarefa do Cowork de achar o decisor e a ponte de uma
--    empresa sem pessoa, dentro das vagas do dia que a direito_usp não usou.
-- 7. Motivos novos, só da lista guiada pela empresa: fora_da_empresa_alvo
--    (cargo atual), empresa_fora_da_lista e empresa_parceira (rótulo da
--    empresa, estacionam) e empresa_a_confirmar (transitório). pessoas,
--    pessoa_lista e elegibilidade_lista são recriadas pelo roteiro do SQLite
--    para o CHECK aceitar os quatro (como na 0005 e na 0008), com as chaves
--    estrangeiras desligadas porque pessoas é tabela-pai. As colunas, a ordem
--    delas, os índices e os gatilhos ficam iguais aos da 0008.

-- 1. A lista e a fonte das empresas.
INSERT INTO listas (codigo, nome, descricao, criada_em) VALUES
    ('warm_leads', 'Warm leads', 'Empresas aquecidas pelo LinkedIn Ads (decisão 35): a pessoa entra pela empresa e pelo cargo',
     '2026-11-17T00:00:00Z');

UPDATE fontes
   SET prova = '["cargo","empresa","relacao"]',
       motivo_desligada = 'conjunto inteiro: entra pelo comando importar warm-leads, não pela descoberta'
 WHERE codigo = 'sales_navigator';

-- 2. Empresas.
--   tipo_chave: linkedin_empresa (o slug de /company/), dominio, ou nome (o
--               nome normalizado, chave fraca: duas empresas de mesmo nome
--               colidem, e a fusão com a chave forte que chegar depois é
--               trabalho do passo da fusão);
--   origem:     de onde a empresa veio primeiro. Origem nova entra com o
--               importador que a produz.
CREATE TABLE empresas (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    tipo_chave TEXT NOT NULL CHECK (tipo_chave IN ('linkedin_empresa', 'dominio', 'nome')),
    chave TEXT NOT NULL CHECK (length(trim(chave)) > 0 AND chave = lower(chave)),
    chave_fraca INTEGER NOT NULL CHECK (chave_fraca IN (0, 1) AND chave_fraca = (tipo_chave = 'nome')),
    nome TEXT NOT NULL CHECK (length(trim(nome)) > 0),
    nome_canonico TEXT NOT NULL CHECK (length(trim(nome_canonico)) > 0),
    origem TEXT NOT NULL CHECK (origem IN ('warm_leads')),
    criada_em TEXT NOT NULL CHECK (criada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    atualizada_em TEXT NOT NULL CHECK (atualizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    UNIQUE (tipo_chave, chave),
    CHECK (atualizada_em >= criada_em)
) STRICT;

CREATE INDEX empresas_nome_canonico ON empresas (nome_canonico);

-- 4. Dados de cada levantamento da empresa (antes de empresa_lista, que aponta
-- para o que vale). Só o nível da empresa: os cargos aparecem sem nome. O
-- conteudo_hash torna a recarga idempotente: o mesmo conteúdo da mesma fonte
-- não vira linha nova.
--   sinais: objeto JSON com os indicadores (viu o perfil do CEO, histórico na
--           caixa, gatilho, decisor ativo, conta salva, executivo novo, PR na
--           casa, marketing acima de analista, grau do decisor mais próximo).
CREATE TABLE dados_empresa (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    empresa_id INTEGER NOT NULL REFERENCES empresas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    rodada_id INTEGER NOT NULL REFERENCES rodadas (id) ON DELETE RESTRICT,
    arquivo TEXT NOT NULL CHECK (length(trim(arquivo)) > 0),
    linha INTEGER NOT NULL CHECK (linha > 0),
    levantado_em TEXT CHECK (levantado_em IS NULL OR levantado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    prioridade TEXT NOT NULL CHECK (prioridade IN ('P1', 'P2', 'P3')),
    situacao_funil TEXT,
    rotulo TEXT NOT NULL CHECK (rotulo IN ('a_confirmar', 'cliente_ativo', 'ex_cliente', 'fora_da_lista', 'grupo_cliente', 'possivel_parceira', 'sem_rotulo')),
    sinais TEXT NOT NULL CHECK (json_valid(sinais) AND json_type(sinais) = 'object'),
    gatilhos TEXT,
    cargos_decisores TEXT,
    caminho_apresentacao TEXT,
    fundador_ou_ceo TEXT,
    por_onde_entrar TEXT,
    conteudo_hash TEXT NOT NULL CHECK (length(conteudo_hash) = 64 AND conteudo_hash NOT GLOB '*[^0-9a-f]*'),
    importado_em TEXT NOT NULL CHECK (importado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    UNIQUE (empresa_id, lista_id, fonte, conteudo_hash)
) STRICT;

CREATE INDEX dados_empresa_empresa ON dados_empresa (empresa_id, lista_id);

-- 3. A empresa em cada lista. O rótulo e a prioridade são os do levantamento
-- que vale (dados_id). ausente_desde: a carga completa em que a empresa não
-- veio; nula enquanto ela está na lista.
CREATE TABLE empresa_lista (
    empresa_id INTEGER NOT NULL REFERENCES empresas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    rotulo TEXT NOT NULL CHECK (rotulo IN ('a_confirmar', 'cliente_ativo', 'ex_cliente', 'fora_da_lista', 'grupo_cliente', 'possivel_parceira', 'sem_rotulo')),
    prioridade TEXT NOT NULL CHECK (prioridade IN ('P1', 'P2', 'P3')),
    dados_id INTEGER NOT NULL REFERENCES dados_empresa (id) ON DELETE RESTRICT,
    entrou_em TEXT NOT NULL CHECK (entrou_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    atualizada_em TEXT NOT NULL CHECK (atualizada_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    ausente_desde TEXT CHECK (ausente_desde IS NULL OR ausente_desde GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    PRIMARY KEY (empresa_id, lista_id),
    CHECK (atualizada_em >= entrou_em)
) STRICT;

CREATE INDEX empresa_lista_lista ON empresa_lista (lista_id, rotulo);

-- 5. Vínculo da pessoa com a empresa. Vínculo aberto (ate nulo) é o atual;
-- no máximo um aberto por pessoa e empresa. inicio é o "desde quando" que a
-- fonte informou (AAAA-MM ou AAAA-MM-DD), quando informou.
CREATE TABLE vinculos (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pessoa_id INTEGER NOT NULL REFERENCES pessoas (id) ON DELETE RESTRICT,
    empresa_id INTEGER NOT NULL REFERENCES empresas (id) ON DELETE RESTRICT,
    cargo TEXT,
    empresa_texto TEXT,
    inicio TEXT CHECK (inicio IS NULL OR inicio GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]' OR inicio GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    fonte TEXT NOT NULL REFERENCES fontes (codigo) ON DELETE RESTRICT,
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    visto_em TEXT NOT NULL CHECK (visto_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    ate TEXT CHECK (ate IS NULL OR (ate GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z' AND ate >= visto_em))
) STRICT;

CREATE UNIQUE INDEX vinculos_aberto ON vinculos (pessoa_id, empresa_id) WHERE ate IS NULL;
CREATE INDEX vinculos_empresa ON vinculos (empresa_id);

-- 6. Levantamento pelo Cowork: achar no Sales Navigator, pela empresa e pelo
-- cargo, o decisor e a ponte de uma empresa sem pessoa. Cada vaga é um perfil
-- do dia (no máximo 2 por empresa, o teto por empresa).
--   estado: pendente até a importação; depois concluido (achou alguém) ou
--           sem_resultado (não achou ninguém).
CREATE TABLE levantamentos (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    empresa_id INTEGER NOT NULL REFERENCES empresas (id) ON DELETE RESTRICT,
    lista_id INTEGER NOT NULL REFERENCES listas (id) ON DELETE RESTRICT,
    data TEXT NOT NULL CHECK (data GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
    ordem INTEGER NOT NULL CHECK (ordem > 0),
    vagas INTEGER NOT NULL CHECK (vagas BETWEEN 1 AND 2),
    estado TEXT NOT NULL DEFAULT 'pendente' CHECK (estado IN ('pendente', 'concluido', 'sem_resultado')),
    achadas INTEGER CHECK (achadas IS NULL OR (achadas >= 0 AND achadas <= vagas)),
    rodada_id INTEGER REFERENCES rodadas (id) ON DELETE RESTRICT,
    criado_em TEXT NOT NULL CHECK (criado_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    concluido_em TEXT CHECK (concluido_em IS NULL OR concluido_em GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z'),
    UNIQUE (empresa_id, data),
    UNIQUE (data, ordem),
    -- Pendente não tem resultado; concluído tem os dois.
    CHECK ((estado = 'pendente') = (achadas IS NULL)),
    CHECK ((estado = 'pendente') = (concluido_em IS NULL)),
    CHECK (estado <> 'concluido' OR achadas > 0),
    CHECK (estado <> 'sem_resultado' OR achadas = 0),
    CHECK (concluido_em IS NULL OR concluido_em >= criado_em)
) STRICT;

CREATE UNIQUE INDEX levantamentos_um_pendente ON levantamentos (empresa_id) WHERE estado = 'pendente';

-- 7. pessoas, pessoa_lista e elegibilidade_lista com os motivos novos.
-- Guarda a sequência do AUTOINCREMENT de pessoas: o id nunca é reaproveitado.
CREATE TEMP TABLE _seq_0010 AS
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
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cargo_desatualizado', 'cliente',
        'conferencia_inconclusiva', 'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_a_confirmar',
        'empresa_fora_da_lista', 'empresa_parceira', 'erro_api', 'escritorio_advocacia',
        'evidencia_contraria', 'ex_cliente', 'falta_curso', 'falta_empresa', 'falta_unidade',
        'fora_da_empresa_alvo', 'nao_usp', 'negociacao_aberta', 'obituario', 'outro_curso',
        'papel_a_classificar', 'pediu_nao_abordar', 'posicao_nova_fora_do_perfil', 'proximo_demais',
        'ribeirao_preto_confirmada', 'setor_publico', 'so_pos')),
    -- Todo status fora da fila exige motivo da categoria certa; os demais, nenhum.
    -- Só a âncora descarta.
    CHECK (status <> 'descartado' OR (motivo IS NOT NULL AND motivo IN (
        'evidencia_contraria', 'nao_usp', 'obituario', 'outro_curso', 'ribeirao_preto_confirmada', 'so_pos'))),
    CHECK (status <> 'a_confirmar' OR (motivo IS NOT NULL AND motivo IN (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    -- Veto, cargo fora do recorte, rótulo da empresa e CRM estacionam (reversível).
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_fora_da_lista', 'empresa_parceira', 'erro_api',
        'escritorio_advocacia', 'ex_cliente', 'fora_da_empresa_alvo', 'negociacao_aberta',
        'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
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

-- Os gatilhos de pessoas caíram com a tabela velha; voltam iguais aos da 0008.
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
    SELECT name, seq FROM _seq_0010 WHERE name NOT IN (SELECT name FROM sqlite_sequence);
UPDATE sqlite_sequence
   SET seq = (SELECT s.seq FROM _seq_0010 s WHERE s.name = sqlite_sequence.name)
 WHERE name IN (SELECT name FROM _seq_0010)
   AND seq < (SELECT s.seq FROM _seq_0010 s WHERE s.name = sqlite_sequence.name);
DROP TABLE _seq_0010;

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
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    -- Veto, cargo fora do recorte, rótulo da empresa e CRM estacionam (reversível).
    CHECK (status <> 'estacionado' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_fora_da_lista', 'empresa_parceira', 'erro_api',
        'escritorio_advocacia', 'ex_cliente', 'fora_da_empresa_alvo', 'negociacao_aberta',
        'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
    CHECK (status <> 'pausado' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (status IN ('descartado', 'a_confirmar', 'estacionado', 'pausado') OR motivo IS NULL)
) STRICT;

INSERT INTO pessoa_lista_nova (pessoa_id, lista_id, status, motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id)
SELECT pessoa_id, lista_id, status, motivo, motivo_valor, atualizado_em, abordado_em, hubspot_id
  FROM pessoa_lista;

DROP TABLE pessoa_lista;
ALTER TABLE pessoa_lista_nova RENAME TO pessoa_lista;

CREATE INDEX pessoa_lista_abordado ON pessoa_lista (abordado_em) WHERE abordado_em IS NOT NULL;

-- Os gatilhos de pessoa_lista caíram com a tabela velha; voltam iguais aos da 0008.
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

-- elegibilidade_lista: a mesma terceira camada da 0008, com os motivos novos.
CREATE TABLE elegibilidade_lista_nova (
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
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    CHECK (situacao <> 'vetada' OR (motivo IS NOT NULL AND motivo IN (
        'cliente', 'contato_piloto', 'eliminacao_lgpd', 'evidencia_contraria', 'ex_cliente', 'nao_usp',
        'negociacao_aberta', 'obituario', 'outro_curso', 'pediu_nao_abordar', 'proximo_demais',
        'ribeirao_preto_confirmada', 'so_pos'))),
    CHECK (situacao <> 'fora_do_recorte' OR (motivo IS NOT NULL AND motivo IN (
        'abaixo_nivel_decisao', 'academia', 'empresa_fora_da_lista', 'empresa_parceira',
        'escritorio_advocacia', 'fora_da_empresa_alvo', 'setor_publico'))),
    CHECK (situacao <> 'pausada' OR (motivo IS NOT NULL AND motivo IN ('posicao_nova_fora_do_perfil'))),
    CHECK (situacao <> 'ja_abordada' OR (motivo IS NOT NULL AND motivo IN ('ja_abordado')))
) STRICT;

INSERT INTO elegibilidade_lista_nova (pessoa_id, lista_id, situacao, motivo, disparados, rodada_id, avaliada_em)
SELECT pessoa_id, lista_id, situacao, motivo, disparados, rodada_id, avaliada_em
  FROM elegibilidade_lista;

DROP TABLE elegibilidade_lista;
ALTER TABLE elegibilidade_lista_nova RENAME TO elegibilidade_lista;

CREATE INDEX elegibilidade_lista_situacao ON elegibilidade_lista (lista_id, situacao);

-- Os gatilhos da terceira camada caíram com a tabela velha; voltam iguais aos da 0008.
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
