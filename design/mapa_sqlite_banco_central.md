# Mapa do SQLite (versão 10) para o banco_central

Tabela a tabela e coluna a coluna, de onde cada coisa do banco SQLite do crawler (migrações 0001 a 0010 de `src/motim_crawler/migracoes/`) vai morar no esquema `banco_central` do Postgres, com os conflitos e a escolha feita em cada um. Sem nenhum dado de pessoa: só estrutura.

- A linha de base do `banco_central`, como está em produção desde 18/11/2026, é a `migracoes_pg/0001_banco_central_v1.sql`. O que o crawler acrescenta está na `migracoes_pg/0002_crawler_operacao.sql`.
- Por quê: a decisão 43 (18/11/2026) manda o crawler gravar no `banco_central`, e não num esquema próprio `crawler` como previa o plano da troca para o Supabase. As tabelas de operação entram nele por migração, revisada por PR.
- O teste `tests/test_pg_esquema.py` lê este arquivo: toda tabela e toda coluna do SQLite v10 tem de ter uma linha aqui, a coluna de destino tem de existir no `banco_central` com o tipo escrito, e toda coluna das tabelas novas tem de aparecer. Mudou o esquema, muda o mapa no mesmo PR.

## 1. Regras gerais

| No SQLite | No banco_central | Por quê |
|---|---|---|
| `INTEGER PRIMARY KEY AUTOINCREMENT` | `bigint generated always as identity` | como as tabelas do banco_central; id apagado não volta |
| `INTEGER` de chave estrangeira | `bigint` | |
| `INTEGER` de contador | `integer` | |
| instante em `TEXT` (`AAAA-MM-DDTHH:MM:SSZ`, com GLOB) | `timestamp with time zone` | é o tipo das datas do banco_central, e as visões e as cargas fazem conta com data; ver o conflito 3 |
| dia em `TEXT` (`AAAA-MM-DD`) | `date` | idem |
| mês em `TEXT` (`AAAA-MM`) | domínio `banco_central.mes` (texto com expressão regular) | o Postgres não tem tipo de mês |
| hash em `TEXT` (64 hexadecimais) | domínio `banco_central.hash_hex64` | |
| JSON em `TEXT` com `json_valid` e `json_type` | `jsonb` com `jsonb_typeof` | |
| booleano em `INTEGER CHECK (x IN (0, 1))` | `smallint` com o mesmo CHECK | o SQL do crawler compara com `= 1`; `boolean` fica para depois (plano da troca, seção 3) |
| `GLOB` nos CHECK | expressão regular ancorada | |
| chave estrangeira `ON DELETE RESTRICT` | `on delete restrict` | igual ao crawler; ver o conflito 13 |
| gatilho `SELECT RAISE(ABORT, ...)` | função plpgsql com `raise exception ... using errcode = 'check_violation'`, mesma mensagem | o driver entrega como erro de integridade |
| gatilho da lápide com `motim_lapide_hash` (segredo na conexão) | `chave_hash` e `versao_hash` calculados pelo cliente; o gatilho `barra_lapide` só compara | o segredo nunca vai ao banco (plano da troca, seção 5) |
| `PRAGMA user_version` | `banco_central.versao_esquema` (número, nome, sha256, data) | o aplicador recusa arquivo aplicado com sha256 mudado |

Toda tabela nova tem RLS ligada e forçada, sem política, e nenhum privilégio para `public`, `anon`, `authenticated` e `service_role`, como as da 0001. Toda função tem `search_path` fixo em `banco_central, pg_temp`.

## 2. Tabela por tabela

Das 31 tabelas do SQLite v10, 7 já existiam no `banco_central` e ganharam colunas, e 24 entraram novas (uma delas, `formacoes`, com outro nome). A `versao_esquema` é só do Postgres. Ficam só no `banco_central`, sem par direto no crawler: `abordagens`, `cargas_temporarias` (o hash de um código de carga, com validade, sem dado de pessoa), `contatos`, `formacoes`, `marcacoes_v0`, `perfil_profissional`, `registros_fonte`, `relacao_ceo`, `responsaveis_marketing` e `sinais`. A linha de base é o dump de 18/11/2026 depois da carga do export do LinkedIn do CEO (17 tabelas), mais a visão `v_pessoas_completo`, criada depois dele. Um teste roda as cargas do banco_central e as três visões, com dados fictícios, depois da 0002.

### `pessoas` → `banco_central.pessoas`

Já existia no banco_central. As colunas do crawler entram ao lado das do banco_central; nenhuma muda. Ficam só no banco_central: `chave`, `empresa_id`, `linkedin_url`, `pais`, `senioridade`, `departamento`, `contexto`, as `direito_usp*`, as `*_ceo`, `hubspot_id`, `apollo_id`, `piloto_usp`, `opt_out`, `excluido_motivo`, `fontes`, `listas_apollo`, `papel_fonte` e `area`. Conflitos 1, 2, 3 e 13; apagar uma pessoa passa pela função `expurgar_pessoa`.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` | identidade nos dois lados |
| `nome` | `nome` | `text` | `not null` no banco_central; o crawler sempre grava nome |
| `nome_canonico` | `nome_canonico` | `text` |  |
| `cargo` | `cargo` | `text` |  |
| `cargo_fonte` | `cargo_fonte` | `text` |  |
| `empresa` | `empresa` | `text` | texto da empresa como veio da fonte; `empresa_id` (banco_central) é a ligação |
| `cidade` | `cidade` | `text` |  |
| `papel` | `papel` | `text` | decisor, ponte, fora, a_classificar, indefinido; o `nao_decisor` do crawler é gravado como `fora` (conflito 2) |
| `funcoes` | `funcoes` | `jsonb` | `jsonb`, só lista |
| `marcas` | `marcas` | `jsonb` | `jsonb`, só lista |
| `unidade` | `unidade` | `text` |  |
| `evidencia_contraria` | `evidencia_contraria` | `smallint` |  |
| `status` | `status` | `text` | nova, sem padrão: só a pessoa da descoberta do crawler tem status; nula para relação real e lista, fora da retenção (conflito 18) |
| `motivo` | `motivo` | `text` | CHECK com o vocabulário de motivos.py, por status |
| `motivo_valor` | `motivo_valor` | `text` |  |
| `motivos_disparados` | `motivos_disparados` | `jsonb` | `jsonb`, só lista |
| `nota` | `nota` | `integer` | nota do crawler; não é a nota calculada da `v_fila_direito_usp` |
| `nota_detalhe` | `nota_detalhe` | `jsonb` | `jsonb` de qualquer forma, como o `json_valid` do SQLite |
| `nota_versao` | `nota_versao` | `integer` |  |
| `mesclada_em` | `mesclada_em` | `bigint` | chave estrangeira para a própria `pessoas` |
| `criado_em` | `criado_em` | `timestamp with time zone` | já existia, em `timestamptz` com padrão `now()`; protegido contra reescrita |
| `atualizado_em` | `atualizado_em` | `timestamp with time zone` | já existia, em `timestamptz`; é o `em` da transição |
| `confirmado_em` | `confirmado_em` | `timestamp with time zone` | protegido contra reescrita depois de escrito |
| `cargo_conferido_em` | `cargo_conferido_em` | `timestamp with time zone` |  |

### `empresas` → `banco_central.empresas`

Já existia no banco_central. A chave do banco_central já leva o tipo no prefixo; o crawler passa a gravar a dele assim (conflito 5). As regras do crawler valem só para a linha dele, marcada por `tipo_chave`. Ficam só no banco_central: `dominio`, `linkedin_url`, porte, setor, cidade, país, `icp`, ids do HubSpot e do Apollo, situação no HubSpot, `warm_leads_*`, `agencia_ou_time_pr`, `observacoes` e `crescimento_12m`.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` | identidade nos dois lados |
| `tipo_chave` | `tipo_chave` | `text` | nova; nula nas linhas antigas |
| `chave` | `chave` | `text` | já existia, única; o crawler grava com o prefixo do tipo (`linkedin:`, `dominio:`, `nome:`) |
| `chave_fraca` | `chave_fraca` | `boolean` | já existia em `boolean`; na linha do crawler vale `chave_fraca = (tipo_chave = 'nome')` |
| `nome` | `nome` | `text` |  |
| `nome_canonico` | `nome_canonico` | `text` | nova; obrigatória na linha do crawler |
| `origem` | `origem` | `text` | nova; obrigatória na linha do crawler |
| `criada_em` | `criado_em` | `timestamp with time zone` | vira `criado_em`, que já existia (conflito 5) |
| `atualizada_em` | `atualizado_em` | `timestamp with time zone` | vira `atualizado_em`, que já existia (conflito 5) |

### `listas` → `banco_central.listas`

Já existia no banco_central. Mesmo desenho. O banco_central tem `tipo` (afinidade, origem, campanha), obrigatório; as duas listas do crawler entram como afinidade, pela semente da 0002, sem efeito se já existirem.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `codigo` | `codigo` | `text` |  |
| `nome` | `nome` | `text` |  |
| `descricao` | `descricao` | `text` |  |
| `criada_em` | `criada_em` | `timestamp with time zone` | já existia, em `timestamptz` |

### `pessoa_lista` → `banco_central.pessoa_lista`

Já existia no banco_central. A mesma tabela, com dois vocabulários de status na mesma coluna (conflito 4). `motivo_saida` (banco_central) e `motivo` (crawler) convivem: cada um vale para o seu vocabulário.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `status` | `status` | `text` | união: os 8 do crawler e na_fila, fora_da_fila, abordado, convertido (conflito 4) |
| `motivo` | `motivo` | `text` | do crawler; os status do banco_central levam `motivo_saida`, nunca `motivo` |
| `motivo_valor` | `motivo_valor` | `text` |  |
| `atualizado_em` | `atualizado_em` | `timestamp with time zone` | nova, padrão `now()`; nas linhas antigas, a data de entrada |
| `abordado_em` | `abordado_em` | `timestamp with time zone` | já existia em `timestamptz`; só anda para a frente |
| `hubspot_id` | `hubspot_id` | `text` | já existia; agora preenchido se e só se `abordado_em` está preenchido |

### `empresa_lista` → `banco_central.empresa_lista`

Já existia no banco_central. O banco_central já tinha `rotulo` e `prioridade` como texto livre. O vocabulário fechado do crawler vale para a linha dele, marcada por `dados_id` (conflito 6).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `empresa_id` | `empresa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `rotulo` | `rotulo` | `text` | já existia, texto livre; vocabulário do crawler na linha do crawler |
| `prioridade` | `prioridade` | `text` | já existia, texto livre; P1, P2 ou P3 na linha do crawler |
| `dados_id` | `dados_id` | `bigint` | nova; marca a linha do crawler |
| `entrou_em` | `entrou_em` | `timestamp with time zone` | já existia, em `timestamptz` |
| `atualizada_em` | `atualizada_em` | `timestamp with time zone` |  |
| `ausente_desde` | `ausente_desde` | `timestamp with time zone` |  |

### `vinculos` → `banco_central.vinculos`

Já existia no banco_central. O mesmo fato: a pessoa na empresa, com cargo. O crawler fecha o vínculo com `ate`; as cargas do banco_central, com `atual = false` e `fim`. O gatilho `vinculos_sincroniza_fim` mantém os dois jeitos de acordo (conflito 7). Ficam só no banco_central: `fim` e `atual`.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `empresa_id` | `empresa_id` | `bigint` | nula no banco_central; o crawler sempre grava |
| `cargo` | `cargo` | `text` |  |
| `empresa_texto` | `empresa_texto` | `text` |  |
| `inicio` | `inicio` | `date` | já existia em `date`; o mês do crawler (AAAA-MM) vira o dia 1, com `inicio_precisao = 'mes'` (conflito 7) |
| `fonte` | `fonte` | `text` | texto no banco_central, agora com chave estrangeira `not valid` para `fontes` (conflito 12) |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `visto_em` | `visto_em` | `timestamp with time zone` | já existia, em `timestamptz` |
| `ate` | `ate` | `timestamp with time zone` | nova; nula se e só se `atual` |

### `lapides` → `banco_central.lapides`

Já existia no banco_central. Mesmo desenho, sem a versão do hash no banco_central (conflito 8).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `chave_hash` | `chave_hash` | `text` | já existia, com o mesmo formato |
| `versao_hash` | `versao_hash` | `integer` | nova; obrigatória na lápide nova (restrição `not valid`), nula na antiga (conflito 8) |
| `motivo` | `motivo` | `text` | união: pediu_nao_abordar, eliminacao_lgpd, so_pos |
| `criada_em` | `criada_em` | `timestamp with time zone` | já existia, em `timestamptz` |

### `formacoes` → `banco_central.formacoes_lidas`

Nova no banco_central. Vai para uma tabela nova, `formacoes_lidas`: a `formacoes` do banco_central tem uma linha por pessoa, instituição, curso e grau (o fato consolidado, com o unique que as cargas usam), e a do crawler tem uma linha por trecho lido (conflito 9).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `evidencia_id` | `evidencia_id` | `bigint` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `trecho` | `trecho` | `text` |  |
| `url` | `url` | `text` |  |
| `nivel` | `nivel` | `text` |  |
| `nivel_termo` | `nivel_termo` | `text` |  |
| `unidade` | `unidade` | `text` |  |
| `ano` | `ano` | `integer` | faixa do crawler (1800 a 2200) |
| `origem` | `origem` | `text` |  |
| `qualifica` | `qualifica` | `smallint` |  |
| `motivo` | `motivo` | `text` |  |
| `coletada_em` | `coletada_em` | `timestamp with time zone` |  |

### `contatos_pessoa` → `banco_central.contatos_pessoa`

Nova no banco_central. Fica ao lado da `contatos` do banco_central: a do crawler é pela chave do perfil, com ou sem pessoa no banco, e a `contatos` exige `pessoa_id`. Desde 18/11/2026 a `carga_export_linkedin` grava na `contatos` os contatos do export do CEO, com as mesmas origens `export_ceo_conexoes` e `export_ceo_mensagens` (conflito 10). Ganha `chave_hash` e `versao_hash` do cliente, para o `barra_lapide` e para a lápide nova apagar o contato.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `tipo_chave` | `tipo_chave` | `text` |  |
| `chave` | `chave` | `text` |  |
| `tipo` | `tipo` | `text` |  |
| `valor` | `valor` | `text` |  |
| `origem` | `origem` | `text` | `export_ceo_conexoes` (só e-mail), `export_ceo_mensagens` (e-mail ou telefone), `fonte_publica`; os dois primeiros são traduzidos pelo backend (conflitos 10 e 17) |
| `visto_em` | `visto_em` | `date` | dia, em `date` |
| `rodada_id` | `rodada_id` | `bigint` |  |
| (só no Postgres) | `chave_hash` | `banco_central.hash_hex64` | HMAC de `tipo_chave:chave`, do cliente |
| (só no Postgres) | `versao_hash` | `integer` | versão do HMAC |

### `relacoes_conhecidas` → `banco_central.relacoes_conhecidas`

Nova no banco_central. Fica ao lado da `relacao_ceo` do banco_central, que guarda, por pessoa, a data da conexão e o resumo das conversas do export do CEO, e que pela 0002 ganha `visto_em` e `ausente_desde`. A relação se unifica na `relacao_ceo`; esta tabela fica até o código do crawler deixar de usá-la (conflito 11). O `com` vira `ceo` (conflito 17).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `tipo_chave` | `tipo_chave` | `text` |  |
| `chave` | `chave` | `text` | slug do perfil; na `relacao_ceo`, a pessoa (`pessoa_id`), achada pela chave `linkedin:<slug>` |
| `relacao` | `relacao` | `text` |  |
| `com` | `com` | `text` | `ceo`; o valor do crawler, que leva o nome da pessoa, é traduzido pelo backend (conflito 17) |
| `fonte` | `fonte` | `text` |  |
| `conectado_em` | `conectado_em` | `date` | dia, em `date`; na `relacao_ceo`, `conectados_desde` |
| `visto_em` | `visto_em` | `date` | dia, em `date`; na `relacao_ceo`, `visto_em` (nova) |
| `ausente_desde` | `ausente_desde` | `date` | dia, em `date`; na `relacao_ceo`, `ausente_desde` (nova) |

### `fontes` → `banco_central.fontes`

Nova no banco_central. Catálogo do crawler, com as 9 fontes da versão 10 como semente, mais as 4 que as cargas do banco_central gravam (`cowork_sales_navigator`, `export_linkedin_ceo`, `warm_leads`, `v0`), desligadas para a descoberta. A coluna `fonte` das tabelas do banco_central aponta para cá (conflito 12).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `codigo` | `codigo` | `text` |  |
| `nome` | `nome` | `text` | na semente, o nome das fontes do export e do Cowork cita o papel (CEO), não a pessoa |
| `tipo` | `tipo` | `text` |  |
| `prova` | `prova` | `jsonb` | `jsonb`, só lista |
| `forca` | `forca` | `text` |  |
| `validade_dias` | `validade_dias` | `integer` |  |
| `ia_permitida` | `ia_permitida` | `smallint` | booleano em `smallint` 0 ou 1 |
| `verificavel_por_robo` | `verificavel_por_robo` | `smallint` | booleano em `smallint` 0 ou 1 |
| `enabled` | `enabled` | `smallint` | booleano em `smallint` 0 ou 1 |
| `motivo_desligada` | `motivo_desligada` | `text` |  |

### `consultas` → `banco_central.consultas`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `fonte` | `fonte` | `text` |  |
| `texto` | `texto` | `text` |  |
| `tier` | `tier` | `integer` |  |
| `enabled` | `enabled` | `smallint` |  |
| `motivo_desligada` | `motivo_desligada` | `text` |  |
| `fixa_por_estrategia` | `fixa_por_estrategia` | `smallint` |  |
| `criada_em` | `criada_em` | `timestamp with time zone` |  |
| `registro_id` | `registro_id` | `text` |  |
| `lista` | `lista` | `text` |  |
| `critica` | `critica` | `smallint` |  |
| `caso_esperado` | `caso_esperado` | `text` |  |

### `rodadas` → `banco_central.rodadas`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `etapa` | `etapa` | `text` |  |
| `status` | `status` | `text` |  |
| `escopo` | `escopo` | `text` |  |
| `parametros` | `parametros` | `jsonb` | `jsonb`, só objeto |
| `versao` | `versao` | `text` |  |
| `versao_regras` | `versao_regras` | `integer` |  |
| `iniciada_em` | `iniciada_em` | `timestamp with time zone` |  |
| `terminada_em` | `terminada_em` | `timestamp with time zone` |  |
| `chamadas` | `chamadas` | `integer` |  |
| `buscados` | `buscados` | `integer` |  |
| `novos` | `novos` | `integer` |  |
| `duplicados` | `duplicados` | `integer` |  |
| `descartados` | `descartados` | `integer` |  |
| `alterados` | `alterados` | `integer` |  |
| `erros` | `erros` | `integer` |  |
| `pendentes` | `pendentes` | `integer` |  |
| `descartes_por_motivo` | `descartes_por_motivo` | `jsonb` | `jsonb`, só objeto |
| `erro` | `erro` | `text` |  |

### `rodada_consulta` → `banco_central.rodada_consulta`

Nova no banco_central. Ganha a coluna `ordem`, identidade, que substitui o `rowid` que a sondagem usava como ordem de inserção.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `rodada_id` | `rodada_id` | `bigint` |  |
| `consulta_id` | `consulta_id` | `bigint` |  |
| `status` | `status` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `detalhe` | `detalhe` | `text` |  |
| `http_status` | `http_status` | `integer` |  |
| `chamadas` | `chamadas` | `integer` |  |
| `resultados` | `resultados` | `integer` |  |
| `novos_unicos` | `novos_unicos` | `integer` |  |
| `duplicados` | `duplicados` | `integer` |  |
| `descartados` | `descartados` | `integer` |  |
| (só no Postgres) | `ordem` | `bigint` | nova: ordem de inserção, no lugar do `rowid` |

### `sondagem_consulta` → `banco_central.sondagem_consulta`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `rodada_id` | `rodada_id` | `bigint` |  |
| `consulta_id` | `consulta_id` | `bigint` |  |
| `paginas` | `paginas` | `integer` |  |
| `resultados` | `resultados` | `integer` |  |
| `perfis` | `perfis` | `integer` |  |
| `escola_curso_ligados` | `escola_curso_ligados` | `integer` |  |
| `escola_curso_soltos` | `escola_curso_soltos` | `integer` |  |
| `admissiveis` | `admissiveis` | `integer` |  |
| `decisor_ou_ponte` | `decisor_ou_ponte` | `integer` |  |
| `ja_no_banco` | `ja_no_banco` | `integer` |  |
| `novos_unicos` | `novos_unicos` | `integer` |  |
| `exclusivos` | `exclusivos` | `integer` |  |
| `exterior` | `exterior` | `integer` |  |
| `brasil` | `brasil` | `integer` |  |
| `sem_localidade` | `sem_localidade` | `integer` |  |
| `lapide` | `lapide` | `integer` |  |
| `saturada` | `saturada` | `smallint` |  |
| `parada` | `parada` | `text` |  |
| `descartes` | `descartes` | `jsonb` | `jsonb`, só objeto |
| `consulta_enviada` | `consulta_enviada` | `text` |  |

### `cota_uso` → `banco_central.cota_uso`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `fonte` | `fonte` | `text` |  |
| `mes` | `mes` | `banco_central.mes` | domínio `banco_central.mes` (AAAA-MM) |
| `chamadas` | `chamadas` | `integer` |  |
| `atualizada_em` | `atualizada_em` | `timestamp with time zone` |  |

### `evidencias` → `banco_central.evidencias`

Nova no banco_central. A chave de dedup gerada dá o mesmo texto do SQLite (um teste confere).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `fonte` | `fonte` | `text` |  |
| `consulta_id` | `consulta_id` | `bigint` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `url` | `url` | `text` |  |
| `dominio` | `dominio` | `text` |  |
| `trecho` | `trecho` | `text` |  |
| `prova` | `prova` | `text` |  |
| `forca` | `forca` | `text` |  |
| `termo` | `termo` | `text` |  |
| `coletada_em` | `coletada_em` | `timestamp with time zone` |  |
| `fato_em` | `fato_em` | `text` | texto que começa por AAAA-MM-DD, como o GLOB do SQLite |
| `versao_regras` | `versao_regras` | `integer` |  |
| `localizador` | `localizador` | `text` |  |
| `ref_origem` | `ref_origem` | `text` |  |
| (só no Postgres) | `chave_dedup` | `text` | gerada, com conversão explícita para texto; mesmo valor do SQLite |

### `transicoes` → `banco_central.transicoes`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `de` | `de` | `text` |  |
| `para` | `para` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `motivo_valor` | `motivo_valor` | `text` |  |
| `em` | `em` | `timestamp with time zone` |  |

### `transicoes_lista` → `banco_central.transicoes_lista`

Nova no banco_central. O `para` aceita os dois vocabulários de `pessoa_lista.status`, porque as cargas do banco_central também mudam o status e o gatilho registra.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `evento` | `evento` | `text` |  |
| `de` | `de` | `text` |  |
| `para` | `para` | `text` | aceita os dois vocabulários de `pessoa_lista.status` |
| `motivo` | `motivo` | `text` |  |
| `motivo_valor` | `motivo_valor` | `text` |  |
| `hubspot_id` | `hubspot_id` | `text` |  |
| `em` | `em` | `timestamp with time zone` |  |

### `elegibilidade_lista` → `banco_central.elegibilidade_lista`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `situacao` | `situacao` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `disparados` | `disparados` | `jsonb` | `jsonb`, só lista |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `avaliada_em` | `avaliada_em` | `timestamp with time zone` |  |

### `transicoes_elegibilidade` → `banco_central.transicoes_elegibilidade`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `de` | `de` | `text` |  |
| `para` | `para` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `em` | `em` | `timestamp with time zone` |  |

### `identificadores` → `banco_central.identificadores`

Nova no banco_central. Ganha `chave_hash` e `versao_hash`, calculados pelo cliente com o segredo local; o gatilho `barra_lapide` só compara (conflito 8). Sobrepõe `pessoas.linkedin_url`, `pessoas.hubspot_id` e `pessoas.apollo_id` do banco_central, sem sincronia por enquanto (pergunta 4).

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `tipo` | `tipo` | `text` |  |
| `valor` | `valor` | `text` |  |
| `versao_chave` | `versao_chave` | `integer` |  |
| `fonte` | `fonte` | `text` |  |
| `desde` | `desde` | `timestamp with time zone` |  |
| `ate` | `ate` | `timestamp with time zone` |  |
| (só no Postgres) | `chave_hash` | `banco_central.hash_hex64` | HMAC de `tipo:valor`, do cliente (domínio `hash_hex64`) |
| (só no Postgres) | `versao_hash` | `integer` | versão do HMAC |

### `exclusoes` → `banco_central.exclusoes`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `tipo` | `tipo` | `text` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `empresa` | `empresa` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `fonte` | `fonte` | `text` |  |
| `sincronizada_em` | `sincronizada_em` | `timestamp with time zone` |  |
| `criada_em` | `criada_em` | `timestamp with time zone` |  |
| `empresa_chave` | `empresa_chave` | `text` |  |
| `hubspot_id` | `hubspot_id` | `text` |  |

### `sincronizacoes_exclusoes` → `banco_central.sincronizacoes_exclusoes`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `fonte` | `fonte` | `text` |  |
| `sincronizada_em` | `sincronizada_em` | `timestamp with time zone` |  |
| `empresas_lidas` | `empresas_lidas` | `integer` |  |
| `negocios_lidos` | `negocios_lidos` | `integer` |  |
| `exclusoes_gravadas` | `exclusoes_gravadas` | `integer` |  |
| `chamadas` | `chamadas` | `integer` |  |

### `hubspot_abordagens` → `banco_central.hubspot_abordagens`

Nova no banco_central. Não é a `abordagens` do banco_central (cada toque de cada campanha): é a intenção de criar contato e negócio no HubSpot, gravada antes de chamar a API.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `estado` | `estado` | `text` |  |
| `contato_id` | `contato_id` | `text` |  |
| `contato_criado` | `contato_criado` | `smallint` |  |
| `negocio_id` | `negocio_id` | `text` |  |
| `negocio_criado` | `negocio_criado` | `smallint` |  |
| `iniciada_em` | `iniciada_em` | `timestamp with time zone` |  |
| `atualizada_em` | `atualizada_em` | `timestamp with time zone` |  |

### `campos_enriquecimento` → `banco_central.campos_enriquecimento`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `campo` | `campo` | `text` |  |
| `estado` | `estado` | `text` |  |
| `valor` | `valor` | `text` | no campo `papel`, `fora` no lugar de `nao_decisor` (conflito 2) |
| `termo` | `termo` | `text` |  |
| `origem` | `origem` | `text` |  |
| `motivo` | `motivo` | `text` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `avaliado_em` | `avaliado_em` | `timestamp with time zone` |  |

### `enriquecimentos` → `banco_central.enriquecimentos`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `tentativas` | `tentativas` | `integer` |  |
| `desfecho` | `desfecho` | `text` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `avaliado_em` | `avaliado_em` | `timestamp with time zone` |  |

### `respostas_ia` → `banco_central.respostas_ia`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `evidencia_id` | `evidencia_id` | `bigint` |  |
| `desfecho` | `desfecho` | `text` |  |
| `resposta_bruta` | `resposta_bruta` | `text` |  |
| `modelo` | `modelo` | `text` |  |
| `tokens_entrada` | `tokens_entrada` | `integer` |  |
| `tokens_saida` | `tokens_saida` | `integer` |  |
| `criada_em` | `criada_em` | `timestamp with time zone` |  |

### `conferencias` → `banco_central.conferencias`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `pessoa_id` | `pessoa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `data` | `data` | `date` | dia, em `date` |
| `tipo` | `tipo` | `text` |  |
| `ordem` | `ordem` | `integer` |  |
| `estado` | `estado` | `text` |  |
| `resultado` | `resultado` | `text` |  |
| `tentativas` | `tentativas` | `integer` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `criada_em` | `criada_em` | `timestamp with time zone` |  |
| `conferida_em` | `conferida_em` | `timestamp with time zone` |  |

### `dados_empresa` → `banco_central.dados_empresa`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `empresa_id` | `empresa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `fonte` | `fonte` | `text` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `arquivo` | `arquivo` | `text` |  |
| `linha` | `linha` | `integer` |  |
| `levantado_em` | `levantado_em` | `date` | dia, em `date` |
| `prioridade` | `prioridade` | `text` |  |
| `situacao_funil` | `situacao_funil` | `text` |  |
| `rotulo` | `rotulo` | `text` |  |
| `sinais` | `sinais` | `jsonb` | `jsonb`, só objeto |
| `gatilhos` | `gatilhos` | `text` |  |
| `cargos_decisores` | `cargos_decisores` | `text` |  |
| `caminho_apresentacao` | `caminho_apresentacao` | `text` |  |
| `fundador_ou_ceo` | `fundador_ou_ceo` | `text` |  |
| `por_onde_entrar` | `por_onde_entrar` | `text` |  |
| `conteudo_hash` | `conteudo_hash` | `banco_central.hash_hex64` | domínio `hash_hex64` |
| `importado_em` | `importado_em` | `timestamp with time zone` |  |

### `levantamentos` → `banco_central.levantamentos`

Nova no banco_central.

| SQLite (v10) | banco_central | Tipo no banco_central | Nota |
|---|---|---|---|
| `id` | `id` | `bigint` |  |
| `empresa_id` | `empresa_id` | `bigint` |  |
| `lista_id` | `lista_id` | `bigint` |  |
| `data` | `data` | `date` | dia, em `date` |
| `ordem` | `ordem` | `integer` |  |
| `vagas` | `vagas` | `integer` |  |
| `estado` | `estado` | `text` |  |
| `achadas` | `achadas` | `integer` |  |
| `rodada_id` | `rodada_id` | `bigint` |  |
| `criado_em` | `criado_em` | `timestamp with time zone` |  |
| `concluido_em` | `concluido_em` | `timestamp with time zone` |  |

## 3. Conflitos e escolhas

1. **`pessoas.chave` e `pessoas.nome` são obrigatórios no banco_central.** O crawler não tem `chave` (as chaves dele ficam em `identificadores`) e aceitava `nome` nulo no esquema, embora todo `INSERT` do código grave nome. Escolha: as duas colunas continuam `not null`. O backend do crawler grava `chave` no formato do banco_central (`linkedin:<slug>` quando tem o slug, como a `carga_cowork_1o_grau`). Relaxar o `not null` tiraria a garantia de que toda pessoa da base tem chave forte.
2. **`pessoas.papel` tem vocabulários diferentes.** banco_central: decisor, ponte, fora, a_classificar. Crawler: decisor, ponte, nao_decisor, a_classificar, indefinido. Decisão do Felipe (18/11/2026): `nao_decisor` e `fora` são o mesmo valor, e fica `fora`. O CHECK aceita decisor, ponte, fora, a_classificar e indefinido. Até o código do crawler ser trocado, o backend Postgres (PR seguinte) traduz o `nao_decisor` do crawler para `fora` na escrita e de volta na leitura; um teste confere que, com essa tradução, todo papel do crawler cabe no CHECK e volta sem perda. O mesmo vale no campo `papel` de `campos_enriquecimento`, que aceita decisor, ponte, fora e a_classificar, com a mesma tradução no backend.
3. **Datas e booleanos.** O plano da troca previa datas em texto (`AAAA-MM-DDTHH:MM:SSZ`) na v1. No banco_central, as datas são `timestamptz` e `date`, e as colunas que já existiam e que o crawler usa (`pessoas.criado_em`, `pessoas.atualizado_em`, `pessoa_lista.abordado_em`, `empresas.criado_em`, `vinculos.inicio` e outras) não podem mudar de tipo sem mexer nas cargas e nas visões. Escolha: instante em `timestamptz` e dia em `date` também nas tabelas novas, para o esquema ficar de um jeito só. O backend do crawler (PR seguinte) entrega as datas ao código como o texto ISO de hoje, com um conversor do driver no `banco.py`, e grava o texto ISO, que o Postgres converte sozinho. O crawler grava sempre em segundos inteiros, então o texto volta igual. Booleano do crawler fica `smallint` 0 ou 1 (o SQL compara com `= 1`); a exceção é `empresas.chave_fraca`, que já era `boolean`.
4. **`pessoa_lista.status` tem dois vocabulários com o mesmo nome.** banco_central: candidato, na_fila, fora_da_fila, abordado, convertido, com `motivo_saida`. Crawler: candidato, em_analise, qualificado, a_confirmar, confirmado, descartado, estacionado, pausado, com `motivo`. Renomear qualquer um dos dois quebraria as cargas e as visões ou o código do crawler. Escolha: a coluna aceita a união; as regras de motivo do crawler valem para os status dele, e os status do banco_central exigem `motivo` nulo (usam `motivo_saida`). Os dois começam em `candidato`. Decisão do Felipe (18/11/2026): os dois vocabulários ficam juntos por enquanto. A unificação fica para um PR próprio, quando o crawler gravar no banco_central, com a fila calculando o status a partir de `elegibilidade_lista`, que é o que mais se parece com `na_fila` e `fora_da_fila`.
5. **`empresas.chave`, `criada_em` e `atualizada_em`.** No crawler a chave é o valor puro, com `tipo_chave` ao lado e `unique (tipo_chave, chave)`; no banco_central a chave é única e já leva o tipo no prefixo (`linkedin:`, `nome:`). Escolha: `tipo_chave` entra como coluna nova e, na linha do crawler, a chave tem de começar pelo prefixo do tipo (`linkedin_empresa` vira `linkedin:`, `dominio` vira `dominio:`, `nome` vira `nome:`), o que dá a mesma unicidade. O prefixo `dominio:` é o que as cargas de produção usam para empresa por domínio (36 empresas em 18/11/2026). As linhas antigas ficam com `tipo_chave` nulo, sem as regras do crawler, até alguém conferir os dados e preencher. `criada_em` e `atualizada_em` do crawler viram `criado_em` e `atualizado_em`, que já existiam, em vez de duplicar a data.
6. **`empresa_lista.rotulo` e `prioridade`.** Texto livre no banco_central, vocabulário fechado e obrigatório no crawler. Escolha: o vocabulário vale só na linha do crawler, marcada por `dados_id`, para não recusar o dado que já está lá.
7. **`vinculos`: fim, início e um vínculo aberto por empresa.** O crawler fecha o vínculo com `ate` (instante); as cargas do banco_central, com `atual = false` e `fim` (dia). Escolha: `ate` entra, e o gatilho `vinculos_sincroniza_fim` mantém `(ate is null) = atual` e preenche `fim`; as linhas antigas já fechadas ganham `ate` na migração. O início do crawler pode ser só ano e mês: vira o dia 1 em `inicio` (`date`), com `inicio_precisao = 'mes'`. O índice único `vinculos_aberto` (um vínculo aberto por pessoa e empresa) vale só entre as linhas do crawler, que sempre têm `rodada_id`. Na primeira versão ele valia para todas, e a `carga_apollo`, que grava vínculo com `on conflict do nothing`, deixava de abrir o vínculo do cargo novo; a `v_pessoas_completo`, que mostra o vínculo atual mais novo, ficava com o cargo velho. As cargas do banco_central continuam abrindo um vínculo por cargo (o índice `vinculos_atual_unico`, que já existia), e o backend, ao procurar o vínculo aberto do crawler, prefere a linha com `rodada_id`.
8. **`lapides` e o hash no cliente.** O banco_central não tem `versao_hash`, e o gatilho do SQLite calcula o HMAC no banco com o segredo da conexão, o que não pode ir ao Postgres. Escolha: `identificadores` e `contatos_pessoa` ganham `chave_hash` e `versao_hash`, obrigatórios, calculados pelo cliente; o gatilho `barra_lapide` recusa a linha cujo `chave_hash` tem lápide, e também recusa qualquer linha enquanto existir lápide de outra versão de hash (ou sem versão), porque aí a comparação não vale (falha fechado). A mensagem dessa segunda recusa não tem a palavra "lápide", para o código não ler como lápide da pessoa. `lapides.versao_hash` entra nula nas linhas antigas e obrigatória nas novas (restrição `not valid`). Produção não tem nenhuma lápide hoje (0 linhas em 18/11/2026), então a falha fechada não dispara na largada. A lápide nova apaga o contato da mesma chave em `contatos_pessoa` pelo `chave_hash`.
9. **`formacoes` com o mesmo nome e outro desenho.** banco_central: uma linha por pessoa, instituição, curso e grau, com `unique` que a `carga_cowork_1o_grau` usa no `on conflict`. Crawler: uma linha por trecho lido, várias por pessoa e nível. Juntar quebraria o `unique` ou a carga. Escolha: a tabela do crawler vira `formacoes_lidas`. A consolidação do que o crawler leu na `formacoes` do banco_central (que a `v_fila_direito_usp` usa) é pendência do PR do backend.
10. **`contatos_pessoa` e `contatos`.** O crawler guarda o contato pela chave do perfil, com ou sem pessoa no banco, com lápide e prazo de retenção; a `contatos` exige `pessoa_id`. Desde 18/11/2026, a `carga_export_linkedin` de produção cria uma pessoa para cada linha do export do CEO e grava os contatos dela na `contatos`, com as mesmas origens que a 0002 usa em `contatos_pessoa` (`export_ceo_conexoes` e `export_ceo_mensagens`; a `contatos` não tem CHECK de origem, e o de `contatos_pessoa` aceita as duas).
    - **E-mail mandado numa mensagem ao CEO** (decisão do Felipe de 18/11/2026, ampliação da decisão 34): guarda-se, com o mesmo limite do telefone, só para a abordagem pela caixa pessoal do CEO. O CHECK de `contatos_pessoa` aceita e-mail e telefone com origem `export_ceo_mensagens`; `export_ceo_conexoes` continua só e-mail. O importador do crawler (SQLite) ainda lê só o telefone das mensagens; passar a ler o e-mail é do PR do backend ou de um PR do importador.
    - As duas tabelas convivem por enquanto, porque o importador do crawler grava em `contatos_pessoa` e a lápide apaga por ela. Recomendação: no PR do backend, o crawler passa a gravar na `contatos` quando a pessoa existe, e `contatos_pessoa` fica só para o perfil sem pessoa no banco.
11. **`relacoes_conhecidas` e `relacao_ceo`.** Desde 18/11/2026 a `relacao_ceo` de produção cobre boa parte do que o crawler guarda em `relacoes_conhecidas`: a `carga_export_linkedin` cria uma pessoa para cada conexão do CEO e grava, por pessoa, o grau (1), a data da conexão (`conectados_desde`, o `conectado_em` do crawler), o resumo das conversas, convite, endossos e recomendação; o e-mail da conexão vai para a `contatos`. Como se relacionam:
    - `relacoes_conhecidas.chave` (slug) corresponde à pessoa de chave `linkedin:<slug>`, e uma relação presente (`ausente_desde` nulo) corresponde a `relacao_ceo.grau = 1`;
    - `conectado_em` corresponde a `conectados_desde`;
    - `visto_em` e `ausente_desde` (a presença em cada export, que diz quando a conexão acabou) entram na `relacao_ceo` pela 0002, com a mesma regra (`ausente_desde` depois de `visto_em`);
    - só a do crawler guarda o perfil sem pessoa no banco, o que a carga de produção já não deixa acontecer.

    Decisão do Felipe (18/11/2026): a relação se unifica na `relacao_ceo`. A 0002 deixa o caminho pronto (as duas colunas novas); o backend (PR seguinte) grava a relação direto nela; `relacoes_conhecidas` fica por ora, porque o importador de Connections e a evidência de relação do crawler a usam, e sai num PR próprio depois.
12. **Coluna `fonte` das tabelas do banco_central.** Era texto livre, com valores como `cowork_sales_navigator`, fora do catálogo `fontes`. Decisão do Felipe (18/11/2026): catalogar e ligar a chave estrangeira onde não quebra as cargas.
    - Entram em `fontes`, desligadas para a descoberta, as fontes que as cargas e a `v_pessoas_completo` citam e que o catálogo do crawler não tinha: `cowork_sales_navigator`, `export_linkedin_ceo`, `warm_leads` e `v0`. `apollo`, `hubspot` e `sales_navigator` já estavam.
    - `formacoes`, `perfil_profissional`, `registros_fonte`, `relacao_ceo`, `responsaveis_marketing`, `sinais` e `vinculos` ganham chave estrangeira de `fonte` para `fontes`, `not valid`: vale para o que entra e para o que muda de fonte, e a linha antiga com valor fora do catálogo fica até ser revista. As cargas passam nos testes com a chave ligada.
    - Ficam sem chave: `contatos.origem` (origem do contato, outro vocabulário, como `linkedin_contato_1o_grau`), `pessoas.fontes` (lista) e as colunas `*_fonte` de `pessoas` e `empresas` (valores como `regra_cargo_v1_2026-11-18`).
    - Para validar depois de conferir a produção: `select distinct fonte from banco_central.<tabela> except select codigo from banco_central.fontes;` vazio em cada tabela, e então `alter table banco_central.<tabela> validate constraint <tabela>_fonte_fkey;`.
13. **`on delete restrict` contra `on delete cascade`.** As tabelas do banco_central apagam em cascata a partir de `pessoas`; as do crawler recusam, para nenhuma pessoa sumir sem registro. Decisão do Felipe (18/11/2026): sem cascata. As tabelas novas ficam com `restrict`, e apagar uma pessoa passa pela função `banco_central.expurgar_pessoa(p_pessoa_id, p_chave_hash, p_versao_hash, p_motivo)`, numa chamada só:
    - recusa motivo fora de `pediu_nao_abordar` e `eliminacao_lgpd`, hash fora do formato e pessoa que não existe, sem apagar nada;
    - grava a lápide com o hash que veio do cliente (o segredo nunca vai ao banco) e também uma lápide para cada chave que a pessoa já tem em `identificadores`, cujo hash já está gravado;
    - apaga a pessoa de toda tabela que aponta para `pessoas`, as do crawler e as do banco_central (inclusive `registros_fonte` e `responsaveis_marketing`, que eram `on delete set null` mas guardam dado dela), e de `contatos_pessoa` e `relacoes_conhecidas` pela chave do perfil;
    - linha de outra pessoa que apontava para algo dela (resposta da IA ou formação lida apontando para uma evidência dela, pessoa mesclada nela) perde só o apontador;
    - apaga por último a linha de `pessoas` e devolve quantas linhas saíram de cada tabela.

    A função não tem privilégio para `public`, `anon`, `authenticated` e `service_role`. Um teste confere que toda tabela com chave para `pessoas` está na função e que toda tabela do esquema tem lugar: aponta para `pessoas` e está no expurgo, guarda pela chave do perfil e o expurgo apaga pelo slug, ou não guarda dado de pessoa (a `cargas_temporarias`, que só tem o hash de um código de carga, fica neste grupo e fora do expurgo). Tabela nova obriga a decidir.
14. **Os gatilhos de transição e as cargas do banco_central.** Só pessoa com status do crawler tem transição (conflito 18): as cargas gravam pessoa sem status e não geram linha em `transicoes`. A mudança de status de `pessoa_lista` pela `carga_cowork_1o_grau` grava em `transicoes_lista`, com o `em` igual ao `atualizado_em` da linha, que as cargas não mudam.
15. **Conferência antes de mudar.** A 0002 começa conferindo a regra nova que vale para toda linha antiga: `hubspot_id` preenchido se e só se `abordado_em` está preenchido em `pessoa_lista`. Se o dado de produção não cumprir, a migração para com o motivo e nada muda. Em 18/11/2026, dá zero problemas em produção. A conferência de um vínculo atual por pessoa e empresa saiu junto com a mudança do conflito 7, porque o índice já não vale para as linhas antigas.
16. **Índice sobre texto longo.** `evidencias_dedup` (a chave de dedup tem a URL) e o `unique (pessoa_id, trecho, nivel)` de `formacoes_lidas` são B-tree sobre texto, que recusa entrada acima de cerca de 2,7 kB. Ficam iguais ao SQLite, porque o código usa esses alvos no `on conflict`; se aparecer URL ou trecho desse tamanho, o índice passa a usar `md5` e o alvo muda junto.
17. **Valor que leva o nome de uma pessoa.** No crawler, `relacoes_conhecidas.com` e duas origens de `contatos_pessoa.origem` levam o nome do CEO, e a semente de `fontes` cita o nome dele em duas fontes. Nenhum texto deste esquema cita o nome: o `com` vira `ceo`, as origens viram `export_ceo_conexoes` e `export_ceo_mensagens`, e os nomes das fontes citam o papel (CEO). Até o código do crawler ser trocado, o backend traduz esses valores na escrita e na leitura, como no conflito 2. O nome de uma lista do Apollo que tem o nome de uma pessoa continua só como dado em produção (a carga acha a lista por ele), nunca em texto do repositório.

18. **Retenção de 180 dias e `pessoas.status`.** Decisão do Felipe (18/11/2026): só é candidato quem o crawler descobriu na busca aberta. Quem vem de relação real (export de conexões e conversas do CEO, HubSpot, Cowork) ou de lista (Apollo, warm leads) entra sem status de candidato e fica fora do apagamento de 180 dias. Escolha: `pessoas.status` não tem padrão; o crawler grava `candidato` explicitamente, as cargas do banco_central gravam pessoa com status nulo, e a 0002 não marca nenhuma linha existente. Pessoa sem status não tem motivo nem transição; quando o crawler adota uma pessoa que já estava no banco (primeiro status), nasce a transição de entrada. **A retenção de 180 dias vale só para linhas com status do crawler** (`pessoas.status` não nulo), nunca pelo `candidato` de `pessoa_lista`, que também é o padrão do banco_central nessa coluna.

## 4. O que o backend do crawler (PR seguinte) precisa adaptar

- Traduzir na escrita e na leitura: `nao_decisor` para `fora` em `pessoas.papel` e no campo `papel` de `campos_enriquecimento` (conflito 2), e os valores com nome de pessoa em `relacoes_conhecidas.com` e `contatos_pessoa.origem` (conflito 17).
- Gravar `pessoas.chave` (conflito 1) e a chave da empresa com prefixo (conflito 5), e ler `criado_em` e `atualizado_em` em `empresas`.
- Ler e gravar `formacoes_lidas` no lugar de `formacoes` (conflito 9).
- Calcular `chave_hash` e `versao_hash` em todo insert de `identificadores` e `contatos_pessoa`, numa função única do `banco.py` (conflito 8).
- Converter datas na fronteira do driver (conflito 3) e o mês de `vinculos.inicio` (conflito 7).
- Gravar `empresas.chave_fraca` como booleano.
- Fechar vínculo por `ate` continua valendo; o gatilho cuida de `atual` e `fim`. Ao procurar o vínculo aberto da pessoa na empresa, preferir a linha com `rodada_id`, porque as cargas do banco_central podem ter outras abertas (conflito 7).
- Usar `rodada_consulta.ordem` no lugar do `rowid` na sondagem.
- Apagar pessoa só por `expurgar_pessoa` (conflito 13).
- Gravar `candidato` explicitamente na pessoa que a descoberta cria, e aplicar a retenção de 180 dias só a pessoa com status (conflito 18).
- Gravar a relação com o CEO direto na `relacao_ceo`, com `visto_em` e `ausente_desde` (conflito 11), e o contato na `contatos` quando a pessoa existe (conflito 10).
- Sincronizar `identificadores` com `pessoas.linkedin_url`, `hubspot_id` e `apollo_id` (tarefa do backend; esta migração não tem gatilho para isso).
- Pendência: alimentar `formacoes` (que a `v_fila_direito_usp` usa) a partir de `formacoes_lidas` (conflito 9).

## 5. Perguntas em aberto

1. As linhas antigas com `fonte` fora do catálogo: quais valores existem em produção, e entram no catálogo ou são corrigidas antes de validar as chaves (conflito 12)?
2. A unificação de `pessoa_lista.status` e a saída de `relacoes_conhecidas` ficam para PRs próprios, depois do backend (conflitos 4 e 11).

**Respondidas pelo Felipe em 18/11/2026:**

- `pessoa_lista.status`: os dois vocabulários ficam; a unificação vem num PR próprio, com a fila calculada a partir de `elegibilidade_lista` (conflito 4).
- `pessoas.papel` e o campo `papel` de `campos_enriquecimento`: `nao_decisor` vira `fora` (conflito 2).
- Prefixo de empresa por domínio: `dominio:`, 36 empresas (conflito 5).
- Lápides em produção: nenhuma (conflito 8).
- Conferências da 0002 em produção: zero problemas (conflito 15; a de vínculos saiu depois, com o conflito 7).
- Apagar pessoa: sem cascata, pela função `expurgar_pessoa` (conflito 13).
- Retenção: só o candidato da busca aberta do crawler; quem vem de relação real ou de lista fica sem status e fora dos 180 dias (conflito 18).
- E-mail mandado numa mensagem ao CEO: guardado, com o limite do telefone (conflito 10).
- Relação com o CEO: unificada na `relacao_ceo`; `relacoes_conhecidas` sai depois (conflito 11).
- Sincronizar `identificadores` com as colunas de `pessoas`: tarefa do backend (seção 4).
- Fontes das cargas: catalogadas, com chave estrangeira `not valid` (conflito 12).
- Quem alimenta `formacoes`, `contatos` e `relacao_ceo` a partir das tabelas do crawler: o backend (seção 4).
