-- Migração 0002 do Postgres: o que o crawler precisa no banco_central.
--
-- Decisão 43 (18/11/2026): o crawler do motim-saas grava no esquema
-- banco_central, que já tem os dados, e não num esquema próprio "crawler".
-- Esta migração traz para o banco_central o que o banco SQLite do crawler tem
-- na versão 10 (migrações 0001 a 0010 de src/motim_crawler/migracoes) e o
-- banco_central não tem. O mapa tabela a tabela e coluna a coluna, com cada
-- conflito e a escolha feita, está em design/mapa_sqlite_banco_central.md, e
-- um teste confere o mapa contra os dois esquemas.
--
-- Regras desta migração:
-- - Nada do que já existe quebra: nenhuma coluna existente muda de nome ou de
--   tipo, e as visões e as funções de carga continuam valendo (um teste roda
--   carga_apollo e carga_cowork_1o_grau depois dela).
-- - Vocabulário que existe nos dois lados é a união dos dois (pessoa_lista.status,
--   lapides.motivo); em pessoas.papel, o nao_decisor do crawler é o fora do
--   banco_central, e o backend traduz.
-- - Valor que no crawler leva o nome de uma pessoa leva o papel dela aqui
--   ("ceo" em relacoes_conhecidas.com, "export_ceo_*" em contatos_pessoa.origem);
--   o backend traduz até o código do crawler ser trocado.
-- - Restrição do crawler sobre tabela que já tem dado vale só para a linha do
--   crawler quando o dado antigo pode não cumpri-la (empresas e empresa_lista,
--   marcadas por tipo_chave e por dados_id).
-- - Datas: instante em timestamptz e dia em date, como o resto do
--   banco_central; o mês (cota da Brave) fica em texto, no domínio mes.
--   Booleano do crawler continua smallint 0 ou 1, como manda o plano da troca
--   (o SQL do crawler compara com = 1).
-- - O segredo do HMAC da lápide nunca vem para o banco: o cliente calcula
--   chave_hash e versao_hash e o gatilho barra_lapide só compara.
-- - RLS ligada e forçada em toda tabela nova e nenhum privilégio para public,
--   anon, authenticated e service_role, como na 0001.
--
-- Migração aplicada não se edita: mudança entra num arquivo novo.

-- 1. Conferências antes de mudar qualquer coisa. Se o dado de produção não
-- cumprir uma regra que esta migração passa a exigir de toda linha, ela para
-- aqui, com o motivo, e nada muda (a migração roda numa transação só).
do $$
declare
    n bigint;
begin
    select count(*) into n from banco_central.pessoa_lista
     where (hubspot_id is null) <> (abordado_em is null);
    if n > 0 then
        raise exception 'pessoa_lista: % linha(s) com abordado_em sem hubspot_id ou o contrário; acerte antes da 0002', n;
    end if;
end $$;

-- 2. Domínios.
create domain banco_central.mes as text
    check (value ~ '^[0-9]{4}-[0-9]{2}$');
create domain banco_central.hash_hex64 as text
    check (value ~ '^[0-9a-f]{64}$');

comment on domain banco_central.mes is 'Mês no formato AAAA-MM (cota de uso por mês).';
comment on domain banco_central.hash_hex64 is 'HMAC-SHA256 em hexadecimal minúsculo, calculado pelo cliente.';

-- 3. Versão do esquema. O aplicador (motim_crawler.pg_migracoes) cria esta
-- mesma tabela antes de gravar a primeira linha, porque a 0001 vem antes
-- dela; por isso o "if not exists".
create table if not exists banco_central.versao_esquema (
    numero integer primary key,
    nome text not null,
    sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
    aplicada_em timestamptz not null default now()
);

comment on table banco_central.versao_esquema is 'Migrações de migracoes_pg/ aplicadas, com o sha256 do arquivo. O aplicador recusa arquivo aplicado com sha256 mudado.';

-- 4. Tabelas de operação do crawler (não existiam no banco_central).

-- Fontes: o que cada uma prova e com que força.
create table banco_central.fontes (
    codigo text primary key,
    nome text not null,
    tipo text not null check (tipo in ('termo', 'conjunto', 'manual')),
    prova jsonb not null check (jsonb_typeof(prova) = 'array'),
    forca text not null check (forca in ('fraca', 'media', 'forte')),
    validade_dias integer check (validade_dias is null or validade_dias > 0),
    ia_permitida smallint not null check (ia_permitida in (0, 1)),
    verificavel_por_robo smallint not null check (verificavel_por_robo in (0, 1)),
    enabled smallint not null check (enabled in (0, 1)),
    motivo_desligada text,
    constraint fontes_desligada_check check (enabled = 1 or (motivo_desligada is not null and length(trim(motivo_desligada)) > 0))
);

-- Registro de consultas: a definição versionada fica no código; aqui, o estado.
create table banco_central.consultas (
    id bigint generated always as identity primary key,
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    texto text not null check (length(trim(texto)) > 0),
    tier integer not null default 1 check (tier between 1 and 9),
    enabled smallint not null default 1 check (enabled in (0, 1)),
    motivo_desligada text,
    fixa_por_estrategia smallint not null default 0 check (fixa_por_estrategia in (0, 1)),
    criada_em timestamptz not null,
    registro_id text check (registro_id is null or registro_id ~ '^[a-z0-9][a-z0-9-]*$'),
    lista text,
    critica smallint not null default 0 check (critica in (0, 1)),
    caso_esperado text,
    unique (fonte, texto),
    constraint consultas_desligada_check check (enabled = 1 or (motivo_desligada is not null and length(trim(motivo_desligada)) > 0))
);

-- Rodadas: toda execução de etapa com --apply, inclusive a vazia e a que falha.
create table banco_central.rodadas (
    id bigint generated always as identity primary key,
    etapa text not null check (etapa in ('descoberta', 'enriquecimento', 'gate', 'confirmacao', 'repontuar', 'importacao', 'sondagem')),
    status text not null check (status in ('em_andamento', 'ok', 'parcial', 'abortada', 'interrompida')),
    escopo text not null check (length(escopo) > 0),
    parametros jsonb not null check (jsonb_typeof(parametros) = 'object'),
    versao text not null,
    versao_regras integer not null check (versao_regras > 0),
    iniciada_em timestamptz not null,
    terminada_em timestamptz,
    chamadas integer not null default 0 check (chamadas >= 0),
    buscados integer not null default 0 check (buscados >= 0),
    novos integer not null default 0 check (novos >= 0),
    duplicados integer not null default 0 check (duplicados >= 0),
    descartados integer not null default 0 check (descartados >= 0),
    alterados integer not null default 0 check (alterados >= 0),
    erros integer not null default 0 check (erros >= 0),
    pendentes integer not null default 0 check (pendentes >= 0),
    descartes_por_motivo jsonb not null default '{}'::jsonb check (jsonb_typeof(descartes_por_motivo) = 'object'),
    erro text,
    -- Rodada aberta não tem fim; rodada fechada tem.
    constraint rodadas_aberta_check check ((status = 'em_andamento') = (terminada_em is null)),
    constraint rodadas_fim_check check (terminada_em is null or terminada_em >= iniciada_em)
);

-- A série: uma linha por rodada e consulta. "ordem" substitui o rowid do
-- SQLite, que a sondagem usava como ordem de inserção.
create table banco_central.rodada_consulta (
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    consulta_id bigint not null references banco_central.consultas (id) on delete restrict,
    status text not null check (status in ('ok', 'pendente', 'erro', 'pulada')),
    motivo text check (motivo is null or motivo in ('erro_api', 'cota', 'adiado_por_teto')),
    detalhe text,
    http_status integer check (http_status is null or http_status between 100 and 599),
    chamadas integer not null default 0 check (chamadas >= 0),
    resultados integer not null default 0 check (resultados >= 0),
    novos_unicos integer not null default 0 check (novos_unicos >= 0),
    duplicados integer not null default 0 check (duplicados >= 0),
    descartados integer not null default 0 check (descartados >= 0),
    ordem bigint generated always as identity,
    primary key (rodada_id, consulta_id),
    -- Pendente e erro dizem por quê.
    constraint rodada_consulta_motivo_exigido_check check (status in ('ok', 'pulada') or motivo is not null)
);

-- Ficha de sondagem por rodada e consulta (F0), só com números.
create table banco_central.sondagem_consulta (
    rodada_id bigint not null,
    consulta_id bigint not null,
    paginas integer not null check (paginas >= 0),
    resultados integer not null check (resultados >= 0),
    perfis integer not null check (perfis >= 0 and perfis <= resultados),
    escola_curso_ligados integer not null check (escola_curso_ligados >= 0),
    escola_curso_soltos integer not null check (escola_curso_soltos >= 0),
    admissiveis integer not null check (admissiveis >= 0),
    decisor_ou_ponte integer not null check (decisor_ou_ponte >= 0),
    ja_no_banco integer not null check (ja_no_banco >= 0),
    novos_unicos integer not null check (novos_unicos >= 0),
    exclusivos integer not null default 0 check (exclusivos >= 0),
    exterior integer not null check (exterior >= 0),
    brasil integer not null check (brasil >= 0),
    sem_localidade integer not null check (sem_localidade >= 0),
    lapide integer not null check (lapide >= 0),
    saturada smallint not null check (saturada in (0, 1)),
    parada text not null check (parada in ('fim', 'teto', 'pagina_repetida')),
    descartes jsonb not null default '{}'::jsonb check (jsonb_typeof(descartes) = 'object'),
    consulta_enviada text not null check (length(consulta_enviada) > 0),
    -- Saturada é exatamente a consulta que parou no teto de páginas.
    constraint sondagem_consulta_saturada_teto_check check ((saturada = 1) = (parada = 'teto')),
    primary key (rodada_id, consulta_id),
    foreign key (rodada_id, consulta_id) references banco_central.rodada_consulta (rodada_id, consulta_id) on delete restrict
);

-- Cota de uso por fonte e mês.
create table banco_central.cota_uso (
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    mes banco_central.mes not null,
    chamadas integer not null default 0 check (chamadas >= 0),
    atualizada_em timestamptz not null,
    primary key (fonte, mes)
);

-- Evidências: o trecho que prova cada atributo. A chave de dedup é gerada sem
-- parte nula (o unique aceita vários nulos) e dá o mesmo texto do SQLite.
create table banco_central.evidencias (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    consulta_id bigint references banco_central.consultas (id) on delete restrict,
    rodada_id bigint references banco_central.rodadas (id) on delete restrict,
    url text,
    dominio text,
    trecho text not null check (length(trecho) > 0),
    prova text not null check (prova in ('escola_curso', 'escola', 'curso', 'unidade', 'ano', 'cargo', 'empresa', 'relacao')),
    forca text not null check (forca in ('fraca', 'media', 'forte')),
    termo text,
    coletada_em timestamptz not null,
    fato_em text check (fato_em is null or fato_em ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'),
    versao_regras integer not null check (versao_regras > 0),
    localizador text check (localizador is null or length(trim(localizador)) > 0),
    ref_origem text check (ref_origem is null or length(trim(ref_origem)) > 0),
    chave_dedup text generated always as (
        pessoa_id::text || '|' || fonte || '|' || coalesce(url, '') || '|' ||
        coalesce(consulta_id::text, '') || '|' || prova ||
        case when ref_origem is null then '' else '|' || ref_origem end
    ) stored
);

-- Transições de status da pessoa, gravadas por gatilho na mesma transação.
create table banco_central.transicoes (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    de text,
    para text not null check (para in (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    motivo text,
    motivo_valor text,
    em timestamptz not null
);

-- Transições por lista: mudança de status e abordagem. O "para" aceita os dois
-- vocabulários de pessoa_lista.status (o do crawler e o do banco_central),
-- porque as cargas do banco_central também mudam o status.
create table banco_central.transicoes_lista (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    evento text not null check (evento in ('status', 'abordagem')),
    de text,
    para text not null check (para in (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado',
        'na_fila', 'fora_da_fila', 'abordado', 'convertido')),
    motivo text,
    motivo_valor text,
    hubspot_id text,
    em timestamptz not null,
    -- Abordagem registra o id do HubSpot.
    constraint transicoes_lista_abordagem_check check (evento <> 'abordagem' or (hubspot_id is not null and length(trim(hubspot_id)) > 0))
);

-- Terceira camada: a situação da pessoa na fila de cada lista, recalculada
-- pelo gate a cada rodada.
create table banco_central.elegibilidade_lista (
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    situacao text not null,
    motivo text,
    disparados jsonb not null default '[]'::jsonb check (jsonb_typeof(disparados) = 'array'),
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    avaliada_em timestamptz not null,
    primary key (pessoa_id, lista_id),
    constraint elegibilidade_lista_situacao_check check (situacao in (
        'elegivel', 'aguarda_confirmacao', 'pendente', 'vetada', 'fora_do_recorte', 'pausada', 'ja_abordada')),
    -- Na fila, ou ainda sem confirmação: sem motivo. Toda saída da fila: com motivo da categoria certa.
    constraint elegibilidade_lista_sem_motivo_check check (situacao not in ('elegivel', 'aguarda_confirmacao') or motivo is null),
    constraint elegibilidade_lista_pendente_check check (situacao <> 'pendente' or (motivo is not null and motivo in (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    constraint elegibilidade_lista_vetada_check check (situacao <> 'vetada' or (motivo is not null and motivo in (
        'cliente', 'contato_piloto', 'eliminacao_lgpd', 'evidencia_contraria', 'ex_cliente', 'nao_usp',
        'negociacao_aberta', 'obituario', 'outro_curso', 'pediu_nao_abordar', 'proximo_demais',
        'ribeirao_preto_confirmada', 'so_pos'))),
    constraint elegibilidade_lista_fora_do_recorte_check check (situacao <> 'fora_do_recorte' or (motivo is not null and motivo in (
        'abaixo_nivel_decisao', 'academia', 'empresa_fora_da_lista', 'empresa_parceira',
        'escritorio_advocacia', 'fora_da_empresa_alvo', 'setor_publico'))),
    constraint elegibilidade_lista_pausada_check check (situacao <> 'pausada' or (motivo is not null and motivo in ('posicao_nova_fora_do_perfil'))),
    constraint elegibilidade_lista_ja_abordada_check check (situacao <> 'ja_abordada' or (motivo is not null and motivo in ('ja_abordado')))
);

create table banco_central.transicoes_elegibilidade (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    de text,
    para text not null check (para in (
        'elegivel', 'aguarda_confirmacao', 'pendente', 'vetada', 'fora_do_recorte', 'pausada', 'ja_abordada')),
    motivo text,
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    em timestamptz not null
);

-- Identificadores por pessoa: slug atual e antigos, Sales Navigator, Apollo,
-- CVM, HubSpot. chave_hash é o HMAC de "tipo:valor" na versao_hash, calculado
-- pelo cliente com o segredo local (lapide.hash_chave); o banco nunca vê o
-- segredo. Sem o hash, o insert falha no not null.
create table banco_central.identificadores (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    tipo text not null check (tipo in ('linkedin_slug', 'sales_navigator', 'apollo', 'cvm', 'hubspot')),
    valor text not null check (length(valor) > 0),
    versao_chave integer not null check (versao_chave > 0),
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    desde timestamptz not null,
    ate timestamptz,
    chave_hash banco_central.hash_hex64 not null,
    versao_hash integer not null check (versao_hash > 0),
    unique (tipo, valor),
    constraint identificadores_ate_check check (ate is null or ate >= desde)
);

-- Exclusões: quem não abordar, com a data da sincronização que as trouxe.
create table banco_central.exclusoes (
    id bigint generated always as identity primary key,
    tipo text not null check (tipo in ('pessoa', 'empresa')),
    pessoa_id bigint references banco_central.pessoas (id) on delete restrict,
    empresa text,
    motivo text not null check (motivo in (
        'pediu_nao_abordar', 'eliminacao_lgpd', 'proximo_demais', 'contato_piloto',
        'cliente', 'ex_cliente', 'negociacao_aberta')),
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    sincronizada_em timestamptz not null,
    criada_em timestamptz not null,
    empresa_chave text check (empresa_chave is null or (tipo = 'empresa' and length(trim(empresa_chave)) > 0)),
    hubspot_id text check (hubspot_id is null or length(trim(hubspot_id)) > 0),
    constraint exclusoes_alvo_check check ((tipo = 'pessoa' and pessoa_id is not null and empresa is null)
        or (tipo = 'empresa' and empresa is not null and pessoa_id is null))
);

-- Sincronizações de exclusões que deram certo (só a carga inteira grava).
create table banco_central.sincronizacoes_exclusoes (
    id bigint generated always as identity primary key,
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    sincronizada_em timestamptz not null,
    empresas_lidas integer not null check (empresas_lidas > 0),
    negocios_lidos integer not null check (negocios_lidos >= 0),
    exclusoes_gravadas integer not null check (exclusoes_gravadas >= 0),
    chamadas integer not null check (chamadas >= 0)
);

-- Intenção de abordagem no HubSpot, gravada antes de chamar a API. Não é a
-- tabela abordagens do banco_central (os toques de cada campanha).
create table banco_central.hubspot_abordagens (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    estado text not null check (estado in ('iniciada', 'contato_ok', 'negocio_ok', 'concluida', 'cancelada')),
    contato_id text check (contato_id is null or length(trim(contato_id)) > 0),
    contato_criado smallint check (contato_criado is null or contato_criado in (0, 1)),
    negocio_id text check (negocio_id is null or length(trim(negocio_id)) > 0),
    negocio_criado smallint check (negocio_criado is null or negocio_criado in (0, 1)),
    iniciada_em timestamptz not null,
    atualizada_em timestamptz not null,
    constraint hubspot_abordagens_contato_check check (estado not in ('contato_ok', 'negocio_ok', 'concluida') or (contato_id is not null and contato_criado is not null)),
    constraint hubspot_abordagens_negocio_check check (estado not in ('negocio_ok', 'concluida') or (negocio_id is not null and negocio_criado is not null)),
    constraint hubspot_abordagens_datas_check check (atualizada_em >= iniciada_em)
);

-- Relações conhecidas: o 1º grau do CEO pelo export do LinkedIn, uma linha por
-- perfil, com ou sem pessoa no banco, com a presença em cada export (visto_em,
-- ausente_desde). A relacao_ceo (por pessoa) já guarda a data da conexão e o
-- resumo das conversas, pela carga_export_linkedin; esta fica enquanto o
-- código do crawler a usa (ver o mapa, conflito 11).
create table banco_central.relacoes_conhecidas (
    id bigint generated always as identity primary key,
    tipo_chave text not null check (tipo_chave = 'linkedin_slug'),
    chave text not null check (length(chave) > 0),
    relacao text not null check (relacao = 'primeiro_grau'),
    com text not null check (com = 'ceo'),
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    conectado_em date,
    visto_em date not null,
    ausente_desde date check (ausente_desde is null or ausente_desde > visto_em),
    unique (tipo_chave, chave, relacao, com)
);

-- Contatos por perfil (decisão 34): e-mail e telefone pela chave do perfil,
-- com ou sem pessoa no banco. A tabela contatos (por pessoa) recebe os mesmos
-- contatos pela carga_export_linkedin, com as mesmas origens export_ceo_*;
-- esta fica enquanto o código do crawler a usa (ver o mapa, conflito 10).
-- chave_hash é o HMAC de "tipo_chave:chave", do cliente.
create table banco_central.contatos_pessoa (
    id bigint generated always as identity primary key,
    tipo_chave text not null check (tipo_chave = 'linkedin_slug'),
    chave text not null check (length(chave) > 0),
    tipo text not null check (tipo in ('email', 'telefone')),
    valor text not null check (length(valor) > 0),
    origem text not null check (origem in ('export_ceo_conexoes', 'export_ceo_mensagens', 'fonte_publica')),
    visto_em date not null,
    rodada_id bigint references banco_central.rodadas (id) on delete restrict,
    chave_hash banco_central.hash_hex64 not null,
    versao_hash integer not null check (versao_hash > 0),
    -- A forma do valor: e-mail em minúsculas, sem espaço, com um @ e um ponto
    -- no domínio; telefone com +, de 8 a 15 dígitos, sem zero no começo do DDI.
    constraint contatos_pessoa_forma_check check (
        (tipo = 'email' and valor = lower(valor) and valor ~ '^.+@.+\..+$' and valor !~ '@.*@'
         and valor !~ '[ ,;<>()]')
        or
        (tipo = 'telefone' and valor ~ '^\+[1-9][0-9]{7,14}$')
    ),
    -- O export de conexões só traz e-mail. Das mensagens, o telefone e o e-mail
    -- que a própria pessoa mandou ao CEO (ampliação da decisão 34 em
    -- 18/11/2026), com o mesmo limite: só para a abordagem pela caixa pessoal.
    constraint contatos_pessoa_conexoes_check check (origem <> 'export_ceo_conexoes' or tipo = 'email'),
    unique (tipo_chave, chave, tipo, valor)
);

-- Formação lida de um trecho (enriquecimento). É a "formacoes" do crawler, com
-- outro nome: a formacoes do banco_central tem uma linha por pessoa,
-- instituição, curso e grau, e esta tem uma por trecho lido (ver o mapa).
create table banco_central.formacoes_lidas (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    evidencia_id bigint references banco_central.evidencias (id) on delete restrict,
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    trecho text not null check (length(trim(trecho)) > 0),
    url text,
    nivel text not null check (nivel in ('graduacao', 'pos', 'mestrado', 'doutorado', 'llm')),
    nivel_termo text,
    unidade text check (unidade is null or unidade in ('largo', 'ribeirao_preto')),
    ano integer check (ano is null or ano between 1800 and 2200),
    origem text not null check (origem in ('regra', 'ia')),
    qualifica smallint not null check (qualifica in (0, 1)),
    motivo text check (motivo is null or motivo in ('so_pos')),
    coletada_em timestamptz not null,
    -- Só a graduação qualifica, e o que não qualifica diz por quê.
    constraint formacoes_lidas_qualifica_graduacao_check check ((qualifica = 1) = (nivel = 'graduacao')),
    constraint formacoes_lidas_motivo_exigido_check check ((qualifica = 1) = (motivo is null)),
    unique (pessoa_id, trecho, nivel)
);

-- Cobertura de cada campo do enriquecimento, por pessoa.
create table banco_central.campos_enriquecimento (
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    campo text not null check (campo in (
        'escola', 'curso', 'unidade', 'ano', 'nivel', 'papel', 'epoca', 'pais', 'setor', 'porte')),
    estado text not null check (estado in ('coberto', 'nao_coberto', 'erro')),
    valor text,
    termo text,
    origem text not null check (origem in ('regra', 'derivado', 'ia', 'apollo')),
    motivo text,
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    avaliado_em timestamptz not null,
    primary key (pessoa_id, campo),
    -- Coberto tem valor; não coberto e erro, nunca, e dizem por quê.
    constraint campos_enriquecimento_valor_check check ((estado = 'coberto') = (valor is not null)),
    constraint campos_enriquecimento_motivo_check check (estado = 'coberto' or (motivo is not null and length(trim(motivo)) > 0)),
    -- Campo só literal exige o termo literal.
    constraint campos_enriquecimento_termo_check check (estado <> 'coberto' or campo not in ('escola', 'curso', 'unidade', 'ano')
           or (termo is not null and length(trim(termo)) > 0)),
    -- Campo literal nunca é derivado nem vem do Apollo.
    constraint campos_enriquecimento_literal_check check (campo not in ('escola', 'curso', 'unidade', 'ano') or origem in ('regra', 'ia')),
    -- Vocabulário fechado dos campos que têm um.
    constraint campos_enriquecimento_escola_check check (valor is null or campo <> 'escola' or valor in ('usp')),
    constraint campos_enriquecimento_curso_check check (valor is null or campo <> 'curso' or valor in ('direito')),
    constraint campos_enriquecimento_unidade_check check (valor is null or campo <> 'unidade' or valor in ('largo', 'ribeirao_preto')),
    constraint campos_enriquecimento_nivel_check check (valor is null or campo <> 'nivel' or valor in ('graduacao', 'pos', 'mestrado', 'doutorado', 'llm')),
    constraint campos_enriquecimento_papel_check check (valor is null or campo <> 'papel' or valor in ('decisor', 'ponte', 'fora', 'a_classificar')),
    constraint campos_enriquecimento_ano_check check (valor is null or campo <> 'ano' or valor ~ '^[0-9]{4}$'),
    constraint campos_enriquecimento_pais_check check (valor is null or campo <> 'pais' or valor ~ '^[A-Z]{2}$')
);

-- Desfecho do enriquecimento por pessoa.
create table banco_central.enriquecimentos (
    pessoa_id bigint primary key references banco_central.pessoas (id) on delete restrict,
    tentativas integer not null default 0 check (tentativas >= 0),
    desfecho text not null check (desfecho in ('em_analise', 'abaixo_do_criterio', 'teto_de_tentativas',
                                              'descartado_so_pos', 'erro')),
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    avaliado_em timestamptz not null,
    constraint enriquecimentos_teto_check check (desfecho <> 'teto_de_tentativas' or tentativas > 0)
);

-- Respostas da IA, com o desfecho e o consumo.
create table banco_central.respostas_ia (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    evidencia_id bigint references banco_central.evidencias (id) on delete restrict,
    desfecho text not null check (desfecho in ('recebida', 'valida', 'invalida', 'transitorio', 'erro_conta', 'truncada')),
    resposta_bruta text,
    modelo text,
    tokens_entrada integer check (tokens_entrada is null or tokens_entrada >= 0),
    tokens_saida integer check (tokens_saida is null or tokens_saida >= 0),
    criada_em timestamptz not null,
    -- Resposta recebida, válida ou inválida tem corpo.
    constraint respostas_ia_corpo_check check (desfecho not in ('recebida', 'valida', 'invalida') or resposta_bruta is not null)
);

-- Conferência perfil a perfil pelo Cowork, na conta do CEO.
create table banco_central.conferencias (
    id bigint generated always as identity primary key,
    pessoa_id bigint not null references banco_central.pessoas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    data date not null,
    tipo text not null check (tipo in ('reconfirmar', 'confirmar')),
    ordem integer not null check (ordem > 0),
    estado text not null default 'pendente' check (estado in ('pendente', 'conferida', 'inconclusiva', 'nao_aberta')),
    resultado text check (resultado is null or resultado in ('confere', 'nao_confere', 'inconclusivo', 'nao_abriu')),
    tentativas integer not null default 0 check (tentativas >= 0),
    rodada_id bigint references banco_central.rodadas (id) on delete restrict,
    criada_em timestamptz not null,
    conferida_em timestamptz,
    unique (pessoa_id, data),
    unique (lista_id, data, ordem),
    -- Pendente não tem resultado nem data de conferência; concluída tem os dois.
    constraint conferencias_resultado_pendente_check check ((estado = 'pendente') = (resultado is null)),
    constraint conferencias_data_check check ((estado = 'pendente') = (conferida_em is null)),
    constraint conferencias_ordem_datas_check check (conferida_em is null or conferida_em >= criada_em),
    -- O estado acompanha o resultado.
    constraint conferencias_conferida_check check (estado <> 'conferida' or resultado in ('confere', 'nao_confere')),
    constraint conferencias_inconclusiva_check check (estado <> 'inconclusiva' or resultado = 'inconclusivo'),
    constraint conferencias_nao_aberta_check check (estado <> 'nao_aberta' or resultado = 'nao_abriu')
);

-- Cada levantamento da empresa (warm leads), com fonte e data, sem apagar o anterior.
create table banco_central.dados_empresa (
    id bigint generated always as identity primary key,
    empresa_id bigint not null references banco_central.empresas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    fonte text not null references banco_central.fontes (codigo) on delete restrict,
    rodada_id bigint not null references banco_central.rodadas (id) on delete restrict,
    arquivo text not null check (length(trim(arquivo)) > 0),
    linha integer not null check (linha > 0),
    levantado_em date,
    prioridade text not null check (prioridade in ('P1', 'P2', 'P3')),
    situacao_funil text,
    rotulo text not null check (rotulo in ('a_confirmar', 'cliente_ativo', 'ex_cliente', 'fora_da_lista', 'grupo_cliente', 'possivel_parceira', 'sem_rotulo')),
    sinais jsonb not null check (jsonb_typeof(sinais) = 'object'),
    gatilhos text,
    cargos_decisores text,
    caminho_apresentacao text,
    fundador_ou_ceo text,
    por_onde_entrar text,
    conteudo_hash banco_central.hash_hex64 not null,
    importado_em timestamptz not null,
    unique (empresa_id, lista_id, fonte, conteudo_hash)
);

-- Levantamento de pessoas de uma empresa pelo Cowork.
create table banco_central.levantamentos (
    id bigint generated always as identity primary key,
    empresa_id bigint not null references banco_central.empresas (id) on delete restrict,
    lista_id bigint not null references banco_central.listas (id) on delete restrict,
    data date not null,
    ordem integer not null check (ordem > 0),
    vagas integer not null check (vagas between 1 and 2),
    estado text not null default 'pendente' check (estado in ('pendente', 'concluido', 'sem_resultado')),
    achadas integer check (achadas is null or (achadas >= 0 and achadas <= vagas)),
    rodada_id bigint references banco_central.rodadas (id) on delete restrict,
    criado_em timestamptz not null,
    concluido_em timestamptz,
    unique (empresa_id, data),
    unique (data, ordem),
    -- Pendente não tem resultado; concluído tem os dois.
    constraint levantamentos_achadas_pendente_check check ((estado = 'pendente') = (achadas is null)),
    constraint levantamentos_concluido_check check ((estado = 'pendente') = (concluido_em is null)),
    constraint levantamentos_concluido_achou_check check (estado <> 'concluido' or achadas > 0),
    constraint levantamentos_sem_resultado_check check (estado <> 'sem_resultado' or achadas = 0),
    constraint levantamentos_datas_check check (concluido_em is null or concluido_em >= criado_em)
);

-- 5. Tabelas que já existiam: as colunas que faltam ao crawler. Nenhuma coluna
-- existente muda de nome ou de tipo.

-- pessoas: status, motivo e nota do crawler. papel ganha indefinido, do
-- crawler; o nao_decisor do crawler é o fora do banco_central (o backend
-- traduz na escrita e na leitura). status não tem padrão: só a pessoa que o
-- crawler descobriu na busca aberta tem status (o crawler grava "candidato"
-- explicitamente); quem veio de relação real ou de lista (export do LinkedIn
-- do CEO, HubSpot, Cowork, Apollo, warm leads) fica com status nulo, fora da
-- retenção de 180 dias. As linhas que já existem ficam com status nulo.
alter table banco_central.pessoas
    add column nome_canonico text,
    add column cargo_fonte text,
    add column empresa text,
    add column funcoes jsonb not null default '[]'::jsonb,
    add column marcas jsonb not null default '[]'::jsonb,
    add column unidade text,
    add column evidencia_contraria smallint not null default 0,
    add column status text,
    add column motivo text,
    add column motivo_valor text,
    add column motivos_disparados jsonb not null default '[]'::jsonb,
    add column nota integer,
    add column nota_detalhe jsonb,
    add column nota_versao integer,
    add column mesclada_em bigint references banco_central.pessoas (id) on delete restrict,
    add column confirmado_em timestamptz,
    add column cargo_conferido_em timestamptz;

alter table banco_central.pessoas
    drop constraint pessoas_papel_check,
    add constraint pessoas_papel_check check (papel is null or papel in (
        'decisor', 'ponte', 'fora', 'a_classificar', 'indefinido')),
    add constraint pessoas_funcoes_check check (jsonb_typeof(funcoes) = 'array'),
    add constraint pessoas_marcas_check check (jsonb_typeof(marcas) = 'array'),
    add constraint pessoas_motivos_disparados_check check (jsonb_typeof(motivos_disparados) = 'array'),
    add constraint pessoas_unidade_check check (unidade is null or unidade in ('largo', 'ribeirao_preto')),
    add constraint pessoas_evidencia_contraria_check check (evidencia_contraria in (0, 1)),
    add constraint pessoas_nota_check check (nota is null or nota between 0 and 100),
    add constraint pessoas_nota_versao_check check (nota_versao is null or nota_versao > 0),
    add constraint pessoas_status_check check (status is null or status in (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado')),
    -- Motivo do vocabulário fechado.
    add constraint pessoas_motivo_check check (motivo is null or motivo in (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cargo_desatualizado', 'cliente',
        'conferencia_inconclusiva', 'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_a_confirmar',
        'empresa_fora_da_lista', 'empresa_parceira', 'erro_api', 'escritorio_advocacia',
        'evidencia_contraria', 'ex_cliente', 'falta_curso', 'falta_empresa', 'falta_unidade',
        'fora_da_empresa_alvo', 'nao_usp', 'negociacao_aberta', 'obituario', 'outro_curso',
        'papel_a_classificar', 'pediu_nao_abordar', 'posicao_nova_fora_do_perfil', 'proximo_demais',
        'ribeirao_preto_confirmada', 'setor_publico', 'so_pos')),
    -- Todo status fora da fila exige motivo da categoria certa; os demais, nenhum.
    -- Só a âncora descarta.
    add constraint pessoas_descartado_check check (status <> 'descartado' or (motivo is not null and motivo in (
        'evidencia_contraria', 'nao_usp', 'obituario', 'outro_curso', 'ribeirao_preto_confirmada', 'so_pos'))),
    add constraint pessoas_a_confirmar_check check (status <> 'a_confirmar' or (motivo is not null and motivo in (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    -- Veto, cargo fora do recorte, rótulo da empresa e CRM estacionam (reversível).
    add constraint pessoas_estacionado_check check (status <> 'estacionado' or (motivo is not null and motivo in (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_fora_da_lista', 'empresa_parceira', 'erro_api',
        'escritorio_advocacia', 'ex_cliente', 'fora_da_empresa_alvo', 'negociacao_aberta',
        'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
    add constraint pessoas_pausado_check check (status <> 'pausado' or (motivo is not null and motivo in ('posicao_nova_fora_do_perfil'))),
    -- Sem status (pessoa fora da descoberta do crawler), sem motivo.
    add constraint pessoas_sem_motivo_check check ((status is not null and status in ('descartado', 'a_confirmar', 'estacionado', 'pausado')) or motivo is null),
    -- Confirmado tem data de confirmação.
    add constraint pessoas_confirmado_check check (status <> 'confirmado' or confirmado_em is not null);

-- pessoa_lista: o status do crawler convive com o do banco_central na mesma
-- coluna (união dos vocabulários, ver o mapa); motivo e motivo_valor são do
-- crawler e não se confundem com motivo_saida. atualizado_em nasce da data de
-- entrada nas linhas que já existem.
alter table banco_central.pessoa_lista
    add column motivo text,
    add column motivo_valor text,
    add column atualizado_em timestamptz not null default now();

update banco_central.pessoa_lista set atualizado_em = entrou_em;

alter table banco_central.pessoa_lista
    drop constraint pessoa_lista_status_check,
    add constraint pessoa_lista_status_check check (status in (
        'candidato', 'em_analise', 'qualificado', 'a_confirmar',
        'confirmado', 'descartado', 'estacionado', 'pausado',
        'na_fila', 'fora_da_fila', 'abordado', 'convertido')),
    add constraint pessoa_lista_descartado_check check (status <> 'descartado' or (motivo is not null and motivo in (
        'evidencia_contraria', 'nao_usp', 'obituario', 'outro_curso', 'ribeirao_preto_confirmada', 'so_pos'))),
    add constraint pessoa_lista_a_confirmar_check check (status <> 'a_confirmar' or (motivo is not null and motivo in (
        'adiado_por_teto', 'cargo_desatualizado', 'conferencia_inconclusiva', 'cota', 'empresa_a_confirmar',
        'erro_api', 'falta_curso', 'falta_empresa', 'falta_unidade', 'papel_a_classificar'))),
    add constraint pessoa_lista_estacionado_check check (status <> 'estacionado' or (motivo is not null and motivo in (
        'abaixo_nivel_decisao', 'academia', 'adiado_por_teto', 'cliente', 'conferencia_inconclusiva',
        'contato_piloto', 'cota', 'eliminacao_lgpd', 'empresa_fora_da_lista', 'empresa_parceira', 'erro_api',
        'escritorio_advocacia', 'ex_cliente', 'fora_da_empresa_alvo', 'negociacao_aberta',
        'pediu_nao_abordar', 'proximo_demais', 'setor_publico'))),
    add constraint pessoa_lista_pausado_check check (status <> 'pausado' or (motivo is not null and motivo in ('posicao_nova_fora_do_perfil'))),
    add constraint pessoa_lista_sem_motivo_check check (status in ('descartado', 'a_confirmar', 'estacionado', 'pausado') or motivo is null),
    -- Quem foi abordado tem data e id no HubSpot; quem não foi, nenhum dos dois.
    add constraint pessoa_lista_hubspot_id_check check (hubspot_id is null or length(trim(hubspot_id)) > 0),
    add constraint pessoa_lista_abordagem_check check ((hubspot_id is null) = (abordado_em is null));

-- empresas: o tipo da chave, o nome canônico e a origem do crawler. A chave do
-- banco_central já leva o tipo no prefixo ("linkedin:", "nome:"); o crawler
-- grava a dele com o prefixo do tipo. As regras do crawler valem para a linha
-- dele (tipo_chave preenchido); as linhas antigas ficam como estão.
alter table banco_central.empresas
    add column tipo_chave text,
    add column nome_canonico text,
    add column origem text;

alter table banco_central.empresas
    add constraint empresas_tipo_chave_check check (tipo_chave is null or tipo_chave in ('linkedin_empresa', 'dominio', 'nome')),
    add constraint empresas_origem_check check (origem is null or origem in ('warm_leads')),
    add constraint empresas_crawler_check check (tipo_chave is null or (
        nome_canonico is not null and length(trim(nome_canonico)) > 0
        and origem is not null
        and length(trim(nome)) > 0
        and chave = lower(chave)
        and chave_fraca = (tipo_chave = 'nome')
        and chave like (case tipo_chave when 'linkedin_empresa' then 'linkedin:' when 'dominio' then 'dominio:' else 'nome:' end) || '_%'
        and atualizado_em >= criado_em));

-- empresa_lista: o levantamento que pôs a empresa na lista, a última
-- atualização e a saída. rotulo e prioridade já existiam como texto livre; o
-- vocabulário do crawler vale para a linha dele (dados_id preenchido).
alter table banco_central.empresa_lista
    add column dados_id bigint references banco_central.dados_empresa (id) on delete restrict,
    add column atualizada_em timestamptz,
    add column ausente_desde timestamptz;

alter table banco_central.empresa_lista
    add constraint empresa_lista_crawler_check check (dados_id is null or (
        rotulo is not null and rotulo in ('a_confirmar', 'cliente_ativo', 'ex_cliente', 'fora_da_lista', 'grupo_cliente', 'possivel_parceira', 'sem_rotulo')
        and prioridade is not null and prioridade in ('P1', 'P2', 'P3')
        and atualizada_em is not null and atualizada_em >= entrou_em));

-- vinculos: a rodada, o fim visto pelo crawler (ate) e a precisão do início.
-- O crawler fecha o vínculo com ate; as cargas do banco_central, com
-- atual = false e fim. O gatilho vinculos_sincroniza_fim mantém os dois jeitos
-- iguais, e as linhas antigas já fechadas ganham ate aqui.
alter table banco_central.vinculos
    add column rodada_id bigint references banco_central.rodadas (id) on delete restrict,
    add column ate timestamptz,
    add column inicio_precisao text;

update banco_central.vinculos
   set ate = greatest(coalesce(fim::timestamp at time zone 'UTC', visto_em), visto_em)
 where not atual and ate is null;

alter table banco_central.vinculos
    add constraint vinculos_ate_check check (ate is null or ate >= visto_em),
    add constraint vinculos_ate_atual_check check ((ate is null) = atual),
    add constraint vinculos_inicio_precisao_check check (inicio_precisao is null or (
        inicio is not null and inicio_precisao in ('mes', 'dia')
        and (inicio_precisao <> 'mes' or extract(day from inicio) = 1)));

-- lapides: a versão do hash e o motivo so_pos. A versão é obrigatória na
-- lápide nova (restrição not valid: vale para o que entra e para o que muda);
-- a lápide antiga sem versão fica como está até ser revista, e enquanto
-- existir o barra_lapide falha fechado (ver a função).
alter table banco_central.lapides
    add column versao_hash integer;

alter table banco_central.lapides
    add constraint lapides_versao_hash_check check (versao_hash is null or versao_hash > 0),
    add constraint lapides_versao_hash_obrigatoria check (versao_hash is not null) not valid,
    drop constraint lapides_motivo_check,
    add constraint lapides_motivo_check check (motivo in ('pediu_nao_abordar', 'eliminacao_lgpd', 'so_pos'));

-- relacao_ceo: a presença da conexão em cada export (como em
-- relacoes_conhecidas), para o backend gravar a relação direto aqui.
alter table banco_central.relacao_ceo
    add column visto_em date,
    add column ausente_desde date;

alter table banco_central.relacao_ceo
    add constraint relacao_ceo_ausente_desde_check check (ausente_desde is null or visto_em is null or ausente_desde > visto_em);

comment on column banco_central.relacao_ceo.visto_em is 'Data do export mais novo em que a conexão apareceu.';
comment on column banco_central.relacao_ceo.ausente_desde is 'Data do primeiro export completo, mais novo que visto_em, em que a conexão não apareceu (fim da relação). Nula enquanto vale.';

-- 6. Linhas-semente: o catálogo de fontes da versão 10 do SQLite e as duas
-- listas de afinidade do crawler (sem efeito se a lista já existe).
insert into banco_central.fontes (codigo, nome, tipo, prova, forca, validade_dias, ia_permitida, verificavel_por_robo, enabled, motivo_desligada) values
    ('brave_search', 'Brave Search API', 'termo', '["escola","curso","cargo","empresa"]', 'fraca', 60, 1, 1, 0, 'cliente pronto; liga depois da F0, com sondagem datada e caso conhecido'),
    ('cvm', 'CVM, formulário de referência', 'conjunto', '["escola_curso","cargo","empresa"]', 'forte', 365, 1, 1, 0, 'conjunto inteiro: entra pelo comando importar cvm, não pela descoberta'),
    ('apollo', 'Apollo, busca sem crédito', 'termo', '["cargo","empresa"]', 'fraca', 90, 0, 1, 0, 'sem cliente: entra depois da F0'),
    ('linkedin_export', 'Export oficial do LinkedIn do CEO', 'conjunto', '["relacao","cargo","empresa"]', 'forte', null, 0, 0, 0, 'conjunto inteiro: entra pelo comando importar connections, não pela descoberta'),
    ('sales_navigator', 'Sales Navigator, export em baixo volume', 'conjunto', '["cargo","empresa","relacao"]', 'fraca', 90, 0, 0, 0, 'conjunto inteiro: entra pelo comando importar warm-leads, não pela descoberta'),
    ('hubspot', 'HubSpot (CRM)', 'conjunto', '["exclusao"]', 'fraca', 1, 0, 1, 0, 'não é fonte de descoberta: sincroniza exclusões e cria a abordagem pelo comando hubspot'),
    ('manual', 'Indicação manual (entra pela descoberta)', 'manual', '[]', 'fraca', null, 0, 0, 1, null),
    ('cowork', 'Cowork na conta do CEO, com o CEO revisando', 'manual', '["escola_curso","escola","curso","unidade","ano","cargo","empresa"]', 'forte', null, 0, 0, 0, 'não é fonte de descoberta: entra pelo comando cowork importar'),
    ('pagina_web', 'Página do resultado fora do LinkedIn, por GET simples', 'termo', '["escola_curso","cargo","empresa"]', 'fraca', null, 1, 1, 0, 'nasce desligada: roda só quando nomeada, até a precisão ser medida');

insert into banco_central.listas (codigo, nome, tipo, descricao, criada_em) values
    ('direito_usp', 'Direito USP', 'afinidade', 'Ex-alunos da Faculdade de Direito da USP (Largo São Francisco)', '2026-11-13T00:00:00Z'),
    ('warm_leads', 'Warm leads', 'afinidade', 'Empresas aquecidas pelo LinkedIn Ads (decisão 35): a pessoa entra pela empresa e pelo cargo', '2026-11-17T00:00:00Z')
on conflict (codigo) do nothing;

-- As fontes que as cargas do banco_central gravam na coluna fonte das tabelas
-- dele. Não são fontes de descoberta do crawler: nascem desligadas.
insert into banco_central.fontes (codigo, nome, tipo, prova, forca, validade_dias, ia_permitida, verificavel_por_robo, enabled, motivo_desligada) values
    ('cowork_sales_navigator', 'Sales Navigator pelo Cowork, planilha de coleta (carga_cowork_1o_grau)', 'conjunto', '["escola_curso","cargo","empresa","relacao"]', 'fraca', null, 0, 0, 0, 'carga do banco_central, não é fonte de descoberta do crawler'),
    ('export_linkedin_ceo', 'Export oficial do LinkedIn do CEO (carga_export_linkedin)', 'conjunto', '["relacao","cargo","empresa"]', 'fraca', null, 0, 0, 0, 'carga do banco_central, não é fonte de descoberta do crawler'),
    ('warm_leads', 'Warm leads, planilhas do LinkedIn Ads', 'conjunto', '["empresa"]', 'fraca', null, 0, 0, 0, 'carga do banco_central, não é fonte de descoberta do crawler'),
    ('v0', 'Base v0 do banco central', 'conjunto', '[]', 'fraca', null, 0, 0, 0, 'carga do banco_central, não é fonte de descoberta do crawler');

-- A coluna fonte das tabelas do banco_central passa a apontar para o
-- catálogo. Restrição not valid: vale para o que entra e para o que muda de
-- fonte; a linha antiga com valor fora do catálogo fica até ser revista, e
-- então "validate constraint" (consulta no mapa, conflito 12).
alter table banco_central.formacoes add constraint formacoes_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.perfil_profissional add constraint perfil_profissional_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.registros_fonte add constraint registros_fonte_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.relacao_ceo add constraint relacao_ceo_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.responsaveis_marketing add constraint responsaveis_marketing_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.sinais add constraint sinais_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;
alter table banco_central.vinculos add constraint vinculos_fonte_fkey
    foreign key (fonte) references banco_central.fontes (codigo) not valid;

-- 7. Funções e gatilhos. Toda função tem search_path fixo. Os gatilhos que
-- recusam usam o código 23514 (check_violation), que o driver entrega como
-- erro de integridade, com a mesma mensagem do SQLite.

-- Datas protegidas contra reescrita: criado_em nunca muda; confirmado_em,
-- uma vez escrito, também não.
create function banco_central.protege_criado_em() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    raise exception 'criado_em é protegido contra reescrita' using errcode = 'check_violation';
end $$;

create trigger pessoas_protege_criado_em
    before update of criado_em on banco_central.pessoas
    for each row when (new.criado_em is distinct from old.criado_em)
    execute function banco_central.protege_criado_em();

create function banco_central.protege_confirmado_em() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    raise exception 'confirmado_em é protegido contra reescrita' using errcode = 'check_violation';
end $$;

create trigger pessoas_protege_confirmado_em
    before update of confirmado_em on banco_central.pessoas
    for each row when (old.confirmado_em is not null and new.confirmado_em is distinct from old.confirmado_em)
    execute function banco_central.protege_confirmado_em();

-- A abordagem só anda para a frente.
create function banco_central.protege_abordado_em() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    raise exception 'abordado_em só anda para a frente' using errcode = 'check_violation';
end $$;

create trigger pessoa_lista_protege_abordado_em
    before update of abordado_em, hubspot_id on banco_central.pessoa_lista
    for each row when (old.abordado_em is not null and (new.abordado_em is null or new.abordado_em < old.abordado_em))
    execute function banco_central.protege_abordado_em();

-- Transições de status da pessoa.
create function banco_central.registra_transicao() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    insert into banco_central.transicoes (pessoa_id, de, para, motivo, motivo_valor, em)
    values (new.id, case when tg_op = 'UPDATE' then old.status end, new.status, new.motivo, new.motivo_valor, new.atualizado_em);
    return null;
end $$;

-- Só pessoa com status do crawler tem transição: as cargas do banco_central
-- gravam pessoa sem status e não geram transição.
create trigger pessoas_transicao_insert
    after insert on banco_central.pessoas
    for each row when (new.status is not null)
    execute function banco_central.registra_transicao();

create trigger pessoas_transicao_update
    after update of status, motivo on banco_central.pessoas
    for each row when (new.status is not null
        and (new.status is distinct from old.status or new.motivo is distinct from old.motivo))
    execute function banco_central.registra_transicao();

-- Transições por lista: mudança de status.
create function banco_central.registra_transicao_lista_status() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    insert into banco_central.transicoes_lista (pessoa_id, lista_id, evento, de, para, motivo, motivo_valor, em)
    values (new.pessoa_id, new.lista_id, 'status', old.status, new.status, new.motivo, new.motivo_valor, new.atualizado_em);
    return null;
end $$;

create trigger pessoa_lista_transicao_status
    after update of status, motivo on banco_central.pessoa_lista
    for each row when (new.status is distinct from old.status or new.motivo is distinct from old.motivo)
    execute function banco_central.registra_transicao_lista_status();

-- Transições por lista: abordagem (na entrada já abordada e a cada nova data ou id).
create function banco_central.registra_transicao_lista_abordagem() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    insert into banco_central.transicoes_lista (pessoa_id, lista_id, evento, de, para, hubspot_id, em)
    values (new.pessoa_id, new.lista_id, 'abordagem', case when tg_op = 'UPDATE' then old.status end,
            new.status, new.hubspot_id, new.abordado_em);
    return null;
end $$;

create trigger pessoa_lista_transicao_abordagem_insert
    after insert on banco_central.pessoa_lista
    for each row when (new.abordado_em is not null)
    execute function banco_central.registra_transicao_lista_abordagem();

create trigger pessoa_lista_transicao_abordagem_update
    after update of abordado_em, hubspot_id on banco_central.pessoa_lista
    for each row when (new.abordado_em is not null
        and (new.abordado_em is distinct from old.abordado_em or new.hubspot_id is distinct from old.hubspot_id))
    execute function banco_central.registra_transicao_lista_abordagem();

-- Transições da terceira camada.
create function banco_central.registra_transicao_elegibilidade() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    insert into banco_central.transicoes_elegibilidade (pessoa_id, lista_id, de, para, motivo, rodada_id, em)
    values (new.pessoa_id, new.lista_id, case when tg_op = 'UPDATE' then old.situacao end,
            new.situacao, new.motivo, new.rodada_id, new.avaliada_em);
    return null;
end $$;

create trigger elegibilidade_lista_transicao_insert
    after insert on banco_central.elegibilidade_lista
    for each row execute function banco_central.registra_transicao_elegibilidade();

create trigger elegibilidade_lista_transicao_update
    after update of situacao, motivo on banco_central.elegibilidade_lista
    for each row when (new.situacao is distinct from old.situacao or new.motivo is distinct from old.motivo)
    execute function banco_central.registra_transicao_elegibilidade();

-- Segunda barreira da lápide: chave com lápide não entra, nem por SQL solto.
-- O hash vem do cliente (o segredo nunca vem ao banco). Falha fechado também
-- quando há lápide numa versão de hash diferente da que veio, porque a chave
-- não se compara entre versões: o cliente tem de recalcular na versão delas.
-- A mensagem da recusa por lápide é o argumento do gatilho; a da versão não
-- tem a palavra "lápide", para o código não confundir com uma recusa da
-- pessoa (etapas.py procura "lápide" na mensagem).
create function banco_central.barra_lapide() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    if exists (select 1 from banco_central.lapides l where l.chave_hash = new.chave_hash) then
        raise exception '%', tg_argv[0] using errcode = 'check_violation';
    end if;
    if exists (select 1 from banco_central.lapides l where l.versao_hash is distinct from new.versao_hash) then
        raise exception 'versao_hash % diferente da versão das lapides gravadas: recalcule a chave na versão delas', new.versao_hash
            using errcode = 'check_violation';
    end if;
    return new;
end $$;

create trigger barra_lapide
    before insert on banco_central.identificadores
    for each row execute function banco_central.barra_lapide('chave com lápide');

create trigger barra_lapide
    before insert on banco_central.contatos_pessoa
    for each row execute function banco_central.barra_lapide('contato de chave com lápide');

-- Lápide nova apaga o contato da mesma chave.
create function banco_central.lapide_apaga_contatos() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    delete from banco_central.contatos_pessoa where chave_hash = new.chave_hash;
    return null;
end $$;

create trigger lapides_apagam_contatos
    after insert on banco_central.lapides
    for each row execute function banco_central.lapide_apaga_contatos();

-- Vínculo: ate (crawler) e atual com fim (cargas do banco_central) contam a
-- mesma coisa. Quem fecha por um lado fecha pelo outro.
create function banco_central.vinculos_sincroniza_fim() returns trigger
    language plpgsql set search_path = banco_central, pg_temp as $$
begin
    -- Reabertura pelo lado do banco_central: atual volta a true sem mexer em ate.
    if tg_op = 'UPDATE' and new.atual and not old.atual and new.ate is not distinct from old.ate then
        new.ate := null;
    end if;
    if new.ate is not null then
        new.atual := false;
        new.fim := coalesce(new.fim, (new.ate at time zone 'UTC')::date);
    elsif not new.atual then
        new.ate := greatest(coalesce(new.fim::timestamp at time zone 'UTC', now()), new.visto_em);
    end if;
    return new;
end $$;

create trigger vinculos_sincroniza_fim
    before insert or update on banco_central.vinculos
    for each row execute function banco_central.vinculos_sincroniza_fim();

-- Expurgo de uma pessoa (pedido para não ser abordada ou eliminação pela LGPD),
-- numa chamada só: grava a lápide e apaga a pessoa de toda tabela que guarda
-- dado dela, na ordem das chaves estrangeiras, e por fim a linha de pessoas.
-- As tabelas do crawler continuam com on delete restrict: apagar uma pessoa
-- passa por aqui. O hash vem do cliente (o segredo nunca vem ao banco); as
-- chaves que a pessoa já tem em identificadores também viram lápide, porque o
-- hash delas já está gravado. Devolve quantas linhas saíram de cada tabela.
create function banco_central.expurgar_pessoa(
    p_pessoa_id bigint, p_chave_hash text, p_versao_hash integer, p_motivo text
) returns jsonb
    language plpgsql set search_path = banco_central, pg_temp as $$
declare
    v_slugs text[];
    v_contagem jsonb := '{}'::jsonb;
    n bigint;
begin
    if p_motivo is null or p_motivo not in ('pediu_nao_abordar', 'eliminacao_lgpd') then
        raise exception 'motivo de expurgo inválido: %', p_motivo using errcode = 'check_violation';
    end if;
    if p_chave_hash is null or p_chave_hash !~ '^[0-9a-f]{64}$' or p_versao_hash is null or p_versao_hash <= 0 then
        raise exception 'hash da lápide inválido' using errcode = 'check_violation';
    end if;
    perform 1 from banco_central.pessoas where id = p_pessoa_id for update;
    if not found then
        raise exception 'pessoa % não existe', p_pessoa_id using errcode = 'no_data_found';
    end if;

    -- Lápides: a chave que veio e as que a pessoa já tem.
    insert into banco_central.lapides (chave_hash, versao_hash, motivo)
    select h, v, p_motivo
      from (select p_chave_hash as h, p_versao_hash as v
            union
            select chave_hash, versao_hash from banco_central.identificadores where pessoa_id = p_pessoa_id) k
    on conflict (chave_hash) do nothing;
    get diagnostics n = row_count;
    v_contagem := v_contagem || jsonb_build_object('lapides_gravadas', n);

    -- Perfis da pessoa, para as tabelas que guardam pela chave do perfil.
    select coalesce(array_agg(valor), '{}') into v_slugs
      from banco_central.identificadores where pessoa_id = p_pessoa_id and tipo = 'linkedin_slug';

    -- Crawler. Linha de outra pessoa que aponta para evidência desta perde só o apontador.
    update banco_central.respostas_ia set evidencia_id = null
     where pessoa_id <> p_pessoa_id and evidencia_id in (select id from banco_central.evidencias where pessoa_id = p_pessoa_id);
    update banco_central.formacoes_lidas set evidencia_id = null
     where pessoa_id <> p_pessoa_id and evidencia_id in (select id from banco_central.evidencias where pessoa_id = p_pessoa_id);
    delete from banco_central.respostas_ia where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('respostas_ia', n);
    delete from banco_central.formacoes_lidas where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('formacoes_lidas', n);
    delete from banco_central.evidencias where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('evidencias', n);
    delete from banco_central.campos_enriquecimento where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('campos_enriquecimento', n);
    delete from banco_central.enriquecimentos where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('enriquecimentos', n);
    delete from banco_central.elegibilidade_lista where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('elegibilidade_lista', n);
    delete from banco_central.transicoes_elegibilidade where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('transicoes_elegibilidade', n);
    delete from banco_central.conferencias where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('conferencias', n);
    delete from banco_central.hubspot_abordagens where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('hubspot_abordagens', n);
    delete from banco_central.exclusoes where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('exclusoes', n);
    delete from banco_central.identificadores where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('identificadores', n);
    delete from banco_central.contatos_pessoa
     where chave_hash = p_chave_hash or (tipo_chave = 'linkedin_slug' and chave = any (v_slugs));
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('contatos_pessoa', n);
    delete from banco_central.relacoes_conhecidas where tipo_chave = 'linkedin_slug' and chave = any (v_slugs);
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('relacoes_conhecidas', n);

    -- banco_central (inclusive as de on delete set null, que guardam dado da pessoa).
    delete from banco_central.abordagens where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('abordagens', n);
    delete from banco_central.contatos where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('contatos', n);
    delete from banco_central.formacoes where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('formacoes', n);
    delete from banco_central.marcacoes_v0 where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('marcacoes_v0', n);
    delete from banco_central.perfil_profissional where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('perfil_profissional', n);
    delete from banco_central.pessoa_lista where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('pessoa_lista', n);
    delete from banco_central.transicoes_lista where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('transicoes_lista', n);
    delete from banco_central.registros_fonte where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('registros_fonte', n);
    delete from banco_central.relacao_ceo where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('relacao_ceo', n);
    delete from banco_central.responsaveis_marketing where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('responsaveis_marketing', n);
    delete from banco_central.sinais where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('sinais', n);
    delete from banco_central.vinculos where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('vinculos', n);

    -- Por último a pessoa. Quem foi mesclado nela perde o apontador; as
    -- transições de status saem junto.
    update banco_central.pessoas set mesclada_em = null where mesclada_em = p_pessoa_id;
    delete from banco_central.transicoes where pessoa_id = p_pessoa_id;
    get diagnostics n = row_count; v_contagem := v_contagem || jsonb_build_object('transicoes', n);
    delete from banco_central.pessoas where id = p_pessoa_id;
    return v_contagem;
end $$;

comment on function banco_central.expurgar_pessoa(bigint, text, integer, text) is 'Expurgo de uma pessoa: grava a lápide (hash do cliente) e apaga a pessoa de toda tabela, numa chamada só. Único caminho para apagar pessoa com linha do crawler.';

-- 8. Índices (os do SQLite v10, com os mesmos nomes).
create index conferencias_data on banco_central.conferencias (data, estado);
create unique index conferencias_uma_pendente on banco_central.conferencias (pessoa_id) where estado = 'pendente';
create unique index consultas_registro_id on banco_central.consultas (registro_id) where registro_id is not null;
create index contatos_pessoa_origem on banco_central.contatos_pessoa (origem, visto_em);
create index dados_empresa_empresa on banco_central.dados_empresa (empresa_id, lista_id);
create index elegibilidade_lista_situacao on banco_central.elegibilidade_lista (lista_id, situacao);
create index empresa_lista_lista on banco_central.empresa_lista (lista_id, rotulo);
create index empresas_nome_canonico on banco_central.empresas (nome_canonico) where nome_canonico is not null;
create unique index evidencias_dedup on banco_central.evidencias (chave_dedup);
create index evidencias_pessoa on banco_central.evidencias (pessoa_id);
create index exclusoes_empresa_chave on banco_central.exclusoes (empresa_chave) where empresa_chave is not null;
create index exclusoes_pessoa on banco_central.exclusoes (pessoa_id) where pessoa_id is not null;
create index formacoes_lidas_pessoa on banco_central.formacoes_lidas (pessoa_id);
create unique index hubspot_abordagens_aberta on banco_central.hubspot_abordagens (pessoa_id, lista_id)
    where estado not in ('concluida', 'cancelada');
create index identificadores_pessoa on banco_central.identificadores (pessoa_id);
create index identificadores_chave_hash on banco_central.identificadores (chave_hash);
create index contatos_pessoa_chave_hash on banco_central.contatos_pessoa (chave_hash);
create unique index levantamentos_um_pendente on banco_central.levantamentos (empresa_id) where estado = 'pendente';
create index pessoa_lista_abordado on banco_central.pessoa_lista (abordado_em) where abordado_em is not null;
create index pessoas_nome_canonico on banco_central.pessoas (nome_canonico) where nome_canonico is not null;
create index pessoas_status on banco_central.pessoas (status);
create index relacoes_conhecidas_presentes on banco_central.relacoes_conhecidas (chave) where ausente_desde is null;
create index respostas_ia_pessoa on banco_central.respostas_ia (pessoa_id);
create index rodadas_etapa on banco_central.rodadas (etapa, status);
create index sincronizacoes_exclusoes_em on banco_central.sincronizacoes_exclusoes (fonte, sincronizada_em);
create index transicoes_elegibilidade_pessoa on banco_central.transicoes_elegibilidade (pessoa_id);
create index transicoes_lista_pessoa on banco_central.transicoes_lista (pessoa_id);
create index transicoes_pessoa on banco_central.transicoes (pessoa_id);
-- Um vínculo aberto por pessoa e empresa, como no crawler, mas só entre as
-- linhas do crawler (que sempre têm rodada_id): as cargas do banco_central
-- abrem um vínculo por cargo, e a v_pessoas_completo mostra o mais novo.
create unique index vinculos_aberto on banco_central.vinculos (pessoa_id, empresa_id) where ate is null and rodada_id is not null;
create index vinculos_empresa on banco_central.vinculos (empresa_id);

-- 9. Comentários.
comment on table banco_central.fontes is 'Crawler: catálogo de fontes, com o que cada uma prova, a força e a validade.';
comment on table banco_central.consultas is 'Crawler: registro de consultas; a definição versionada (sem nomes) fica no código.';
comment on table banco_central.rodadas is 'Crawler: toda execução de etapa com --apply, inclusive a vazia, a que falha e a interrompida.';
comment on table banco_central.rodada_consulta is 'Crawler: uma linha por rodada e consulta (a série); ordem é a ordem de inserção.';
comment on table banco_central.sondagem_consulta is 'Crawler: ficha de sondagem da F0 por rodada e consulta, só com números.';
comment on table banco_central.cota_uso is 'Crawler: chamadas por fonte e mês.';
comment on table banco_central.evidencias is 'Crawler: o trecho que prova cada atributo. A consulta que achou a pessoa nunca vira evidência.';
comment on table banco_central.transicoes is 'Crawler: cada mudança de pessoas.status, gravada por gatilho.';
comment on table banco_central.transicoes_lista is 'Crawler: cada mudança de pessoa_lista.status e cada abordagem, gravadas por gatilho.';
comment on table banco_central.elegibilidade_lista is 'Crawler: situação da pessoa na fila de cada lista (terceira camada), recalculada pelo gate.';
comment on table banco_central.transicoes_elegibilidade is 'Crawler: cada mudança de elegibilidade_lista, gravada por gatilho.';
comment on table banco_central.identificadores is 'Crawler: as chaves de cada pessoa por fonte. chave_hash e versao_hash vêm do cliente; o gatilho barra_lapide recusa chave com lápide.';
comment on table banco_central.exclusoes is 'Crawler: clientes, ex-clientes, negociação aberta e pedidos de saída lidos do HubSpot. Sem sincronização fresca, a fila não sai.';
comment on table banco_central.sincronizacoes_exclusoes is 'Crawler: cada carga inteira de exclusões que deu certo.';
comment on table banco_central.hubspot_abordagens is 'Crawler: intenção de abordagem no HubSpot, gravada antes de chamar a API, para retomar sem duplicar.';
comment on table banco_central.relacoes_conhecidas is 'Crawler: 1º grau do CEO pelo export do LinkedIn, por perfil, com ou sem pessoa no banco.';
comment on table banco_central.contatos_pessoa is 'Crawler: e-mail e telefone por perfil (decisão 34). Lápide nova apaga o contato da mesma chave.';
comment on table banco_central.formacoes_lidas is 'Crawler: cada formação lida de um trecho pelo enriquecimento. É a tabela formacoes do SQLite do crawler.';
comment on table banco_central.campos_enriquecimento is 'Crawler: cobertura de cada campo do enriquecimento por pessoa.';
comment on table banco_central.enriquecimentos is 'Crawler: desfecho do enriquecimento por pessoa.';
comment on table banco_central.respostas_ia is 'Crawler: respostas da IA com desfecho e consumo de tokens.';
comment on table banco_central.conferencias is 'Crawler: conferência perfil a perfil pelo Cowork, na conta do CEO.';
comment on table banco_central.dados_empresa is 'Crawler: cada levantamento da empresa com fonte e data, sem apagar o anterior.';
comment on table banco_central.levantamentos is 'Crawler: levantamento de pessoas de uma empresa pelo Cowork.';
comment on column banco_central.pessoas.status is 'Crawler: status geral da pessoa descoberta pelo crawler na busca aberta; status fora da fila exige motivo da categoria certa. Nulo para quem veio de relação real ou de lista, que fica fora da retenção de 180 dias.';
comment on column banco_central.pessoa_lista.status is 'Dois vocabulários na mesma coluna: o do crawler (candidato a pausado, com motivo) e o do banco_central (na_fila, fora_da_fila, abordado, convertido, com motivo_saida).';
comment on column banco_central.empresas.tipo_chave is 'Crawler: tipo da chave (linkedin_empresa, dominio, nome). Preenchido, a chave leva o prefixo do tipo e valem as regras do crawler.';
comment on column banco_central.empresa_lista.dados_id is 'Crawler: o levantamento que pôs a empresa na lista. Preenchido, rotulo e prioridade seguem o vocabulário do crawler.';
comment on column banco_central.vinculos.ate is 'Crawler: quando o vínculo foi visto fechado. Nulo se e só se atual; o gatilho vinculos_sincroniza_fim mantém ate, atual e fim de acordo.';
comment on column banco_central.vinculos.inicio_precisao is 'Crawler: mes quando o início é só ano e mês (gravado no dia 1), dia quando é a data inteira.';
comment on column banco_central.lapides.versao_hash is 'Versão do HMAC da chave. Obrigatória na lápide nova; lápide sem versão faz o barra_lapide recusar tudo até ser revista.';

-- 10. Segurança: RLS ligada e forçada em toda tabela nova, sem política, e
-- nenhum privilégio para public, anon, authenticated e service_role.
alter table banco_central.versao_esquema enable row level security;
alter table banco_central.versao_esquema force row level security;
alter table banco_central.fontes enable row level security;
alter table banco_central.fontes force row level security;
alter table banco_central.consultas enable row level security;
alter table banco_central.consultas force row level security;
alter table banco_central.rodadas enable row level security;
alter table banco_central.rodadas force row level security;
alter table banco_central.rodada_consulta enable row level security;
alter table banco_central.rodada_consulta force row level security;
alter table banco_central.sondagem_consulta enable row level security;
alter table banco_central.sondagem_consulta force row level security;
alter table banco_central.cota_uso enable row level security;
alter table banco_central.cota_uso force row level security;
alter table banco_central.evidencias enable row level security;
alter table banco_central.evidencias force row level security;
alter table banco_central.transicoes enable row level security;
alter table banco_central.transicoes force row level security;
alter table banco_central.transicoes_lista enable row level security;
alter table banco_central.transicoes_lista force row level security;
alter table banco_central.elegibilidade_lista enable row level security;
alter table banco_central.elegibilidade_lista force row level security;
alter table banco_central.transicoes_elegibilidade enable row level security;
alter table banco_central.transicoes_elegibilidade force row level security;
alter table banco_central.identificadores enable row level security;
alter table banco_central.identificadores force row level security;
alter table banco_central.exclusoes enable row level security;
alter table banco_central.exclusoes force row level security;
alter table banco_central.sincronizacoes_exclusoes enable row level security;
alter table banco_central.sincronizacoes_exclusoes force row level security;
alter table banco_central.hubspot_abordagens enable row level security;
alter table banco_central.hubspot_abordagens force row level security;
alter table banco_central.relacoes_conhecidas enable row level security;
alter table banco_central.relacoes_conhecidas force row level security;
alter table banco_central.contatos_pessoa enable row level security;
alter table banco_central.contatos_pessoa force row level security;
alter table banco_central.formacoes_lidas enable row level security;
alter table banco_central.formacoes_lidas force row level security;
alter table banco_central.campos_enriquecimento enable row level security;
alter table banco_central.campos_enriquecimento force row level security;
alter table banco_central.enriquecimentos enable row level security;
alter table banco_central.enriquecimentos force row level security;
alter table banco_central.respostas_ia enable row level security;
alter table banco_central.respostas_ia force row level security;
alter table banco_central.conferencias enable row level security;
alter table banco_central.conferencias force row level security;
alter table banco_central.dados_empresa enable row level security;
alter table banco_central.dados_empresa force row level security;
alter table banco_central.levantamentos enable row level security;
alter table banco_central.levantamentos force row level security;

revoke all on schema banco_central from public, anon, authenticated, service_role;
revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all sequences in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
-- Explícito, além do revoke em lote: o expurgo apaga dado de pessoa.
revoke all on function banco_central.expurgar_pessoa(bigint, text, integer, text) from public, anon, authenticated, service_role;
revoke all on domain banco_central.mes from public, anon, authenticated, service_role;
revoke all on domain banco_central.hash_hex64 from public, anon, authenticated, service_role;
