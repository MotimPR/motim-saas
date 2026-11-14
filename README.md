# motim-saas

Código da Motim. O primeiro módulo é o crawler do banco de dados de relacionamento: ele começa pelos ex-alunos da Faculdade de Direito da USP com peso de decisão em empresas.

- Toda mudança de código entra por pull request.
- A documentação, o desenho e as decisões ficam no vault (`MotimPR/vault-motim`), em `Tecnologia/`:
  - [Crawler de ex-alunos da Direito USP - proposta](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20proposta.md);
  - [Crawler de ex-alunos da Direito USP - lições do crawler de referência](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20li%C3%A7%C3%B5es%20do%20crawler%20de%20refer%C3%AAncia.md). Onde os dois divergem, vale este.
- Nenhum dado de pessoa entra neste repositório. O banco local, os relatórios por rodada e o `.env` ficam fora do git.

## O crawler (`src/motim_crawler/`)

Estado atual: regras puras, o banco SQLite, a CLI, o protocolo de adaptador de fonte e o **cliente do HubSpot** (exclusões e criação na abordagem, ver [Integração com o HubSpot](#integração-com-o-hubspot)). Os clientes de descoberta (Brave, Apollo, IA) entram nos próximos PRs, atrás do protocolo `AdaptadorFonte`.

Princípios que o código já segue:

- **Simulação por padrão.** Todo comando só simula; gravar ou chamar fonte exige `--apply`. A simulação abre o banco só para leitura e não chama adaptador nenhum (provado por teste). A única exceção é a simulação de `hubspot sincronizar-exclusoes`, que lê o HubSpot (só GET) para mostrar os totais, sem gravar nada.
- **Nenhuma pessoa some sem registro.** Status em vocabulário fechado; todo status fora da fila (descartado, estacionado, pausado, a confirmar) exige motivo da categoria certa, com CHECK no banco.
- **Dois gates separados.** Entrar no banco: só a âncora de ex-aluno descarta (escola e curso no trecho, perfil de verdade, sem lápide); cargo, setor e escritório viram rótulo. Entrar na fila de abordagem: uma única função, `fila.elegivel_para_abordar(pessoa, lista)`. Alargar o banco não alarga a fila.
- **O HubSpot é o CRM; o banco local só descobre e qualifica** (decisão de 13/11/2026). A pessoa entra no HubSpot só quando é abordada; daí em diante o relacionamento mora lá, e o banco guarda a ligação por id e a data da abordagem. `confirmado` é o fim da linha: nenhuma etapa muda esse status por conta própria, exceto a reconfirmação de cargo (para `pausado` ou `a_confirmar`), regra que mora em `fila.status_a_gravar`.
- **Exclusão ausente bloqueia a abordagem** (falha fechado, decisão de 13/11/2026). O crawler lê do HubSpot clientes, ex-clientes e negociação aberta. Sem nenhuma sincronização, ou com a última mais velha que 24 horas (`horas_validade` no `config/hubspot.toml`), `elegivel_para_abordar` recusa com `exclusoes_ausentes` ou `exclusoes_desatualizadas` e `montar_leva` não deixa ninguém entrar. O bloqueio não muda status.
- **Janela de reabordagem de 180 dias** (`JANELA_REABORDAGEM_DIAS`): quem foi abordado em qualquer lista há 180 dias ou menos é recusado na fila com `ja_abordado`; abordado sem data conhecida conta como dentro.
- **No máximo 2 pessoas da mesma empresa por leva**, um decisor e uma ponte (`TETO_POR_EMPRESA_NA_LEVA`), pela chave canônica de empresa e contando quem foi abordado na mesma empresa dentro da janela. Quem sobra fica para a leva seguinte; sem empresa conhecida, a pessoa não entra.
- **Só o trecho prova.** A consulta que achou a pessoa nunca vira evidência.
- **Erro nunca vira zero.** Erro de fonte fica gravado na série por consulta; cota esgotada deixa a consulta pendente e a rodada seguinte começa por ela; erro de conta aborta.
- **Toda rodada com `--apply` é gravada**, inclusive a vazia, a que falha e a interrompida por Ctrl+C. Na largada de todo comando que grava, depois da trava, as rodadas que ficaram abertas (queda, kill) viram `interrompida`.
- **Só a biblioteca padrão** no código; pytest só nos testes.

## Como rodar

Requer Python 3.12 ou mais novo. No Windows, rode com `PYTHONUTF8=1`.

```bash
python -m venv .venv
# Linux e macOS
.venv/bin/python -m pip install -e ".[teste]"
# Windows
.venv\Scripts\python -m pip install -e ".[teste]"
```

Copie `.env.example` para `.env` (fora do git e fora do vault). A única chave de API usada hoje é `MOTIM_HUBSPOT_TOKEN`, e só pelos comandos do HubSpot com `--apply` (e pela simulação da sincronização, que lê). `MOTIM_LAPIDE_SEGREDO` só é exigido quando houver lápide no banco.

```bash
python -m motim_crawler init                  # simula: mostra onde criaria e que migrações aplicaria
python -m motim_crawler init --apply          # cria data/motim.db e aplica as migrações
python -m motim_crawler status                # contagem por status, fila de abordagem, rodadas abertas
python -m motim_crawler rodada --etapa descoberta              # simula: consultas e chamadas estimadas
python -m motim_crawler rodada --etapa descoberta --apply      # grava (sem adaptador, as consultas ficam puladas)
python -m motim_crawler repontuar             # simula quantas notas mudariam
python -m motim_crawler repontuar --apply     # recalcula a nota de todos do zero
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --hubspot-id 987   # simula a abordagem
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --hubspot-id 987 --apply
python -m motim_crawler hubspot sincronizar-exclusoes            # lê o HubSpot e mostra os totais, sem gravar
python -m motim_crawler hubspot sincronizar-exclusoes --apply    # troca as exclusões, tudo ou nada
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --criar-no-hubspot           # mostra o que criaria, sem chamada
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --criar-no-hubspot --apply   # cria contato e negócio
```

O `abordado` só aceita quem está `confirmado` e elegível na lista. O id do contato vem de fora (`--hubspot-id`, para quem já foi criado à mão) ou da API (`--criar-no-hubspot`). Com `--apply`, grava a data e o id na linha da lista, o id em `identificadores` e a transição em `transicoes_lista`, numa transação só.

Opções úteis: `--db <caminho>` (ou `MOTIM_DB`), `--config-hubspot <caminho>` (ou `MOTIM_HUBSPOT_CONFIG`; padrão `config/hubspot.toml`), `--fonte <codigo>` (fonte desligada só roda quando nomeada), `--teto-chamadas N` (o que passar do teto fica pendente).

Só o `init --apply` cria o arquivo do banco. Os outros comandos abrem com `mode=rw` (ou `mode=ro` em simulação) e falham com aviso se o caminho estiver errado, em vez de criar um banco vazio.

O resumo de cada rodada vai para `data/relatorios/rodada-NNNNN-<etapa>.md`, escrito de forma atômica, só com números agregados.

### Códigos de saída

| Código | Significado |
|---|---|
| 0 | ok |
| 1 | falha (rodada abortada, erro inesperado) |
| 2 | argumento inválido |
| 3 | banco ausente ou em versão errada |
| 4 | trava ocupada: outra rodada usa o mesmo banco |
| 5 | rodada parcial (consulta com erro, pendente ou pulada) |
| 130 | interrompida (Ctrl+C) |

### Testes

```bash
python -m pytest -q
```

Sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente, bloqueia conexões e falha se o `urllib` real for chamado. O HubSpot dos testes é um transporte falso em memória (`tests/hubspot_falso.py`) com respostas no formato da API de CRM v3. As fixtures são sintéticas, sem nome real.

## Integração com o HubSpot

Decisões de 13/11/2026: o HubSpot é o CRM da Motim e o banco local só descobre e qualifica. O crawler lê do HubSpot as exclusões e, na abordagem, cria pela API o contato e o negócio de quem foi abordado, com a origem "Direito USP", e guarda o id de volta. Nada além disso é escrito.

### Criar o app privado

1. No HubSpot da Motim, com usuário super admin: Configurações, Integrações, Aplicativos privados (em contas novas, "Apps legados" ou o projeto de app com distribuição privada), Criar aplicativo privado.
2. Nome sugerido: "Motim crawler". Na aba de escopos, marque só estes (a conferir na conta):
   - `crm.objects.contacts.read` e `crm.objects.contacts.write`: procurar e criar o contato;
   - `crm.objects.deals.read` e `crm.objects.deals.write`: ler os negócios (exclusões) e criar o negócio da abordagem;
   - `crm.objects.companies.read`: ler as empresas (clientes e ex-clientes);
   - `crm.schemas.contacts.read`: conferir que as propriedades do contato usadas na busca existem antes de buscar.
3. Crie o app, copie o token de acesso e grave em `MOTIM_HUBSPOT_TOKEN` no `.env`, fora do git e do vault. O token nunca entra em mensagem, log, relatório ou neste repositório. Se vazar, gire o token no próprio app.

### Como o cliente se comporta

- Só `urllib`, base `https://api.hubapi.com`, timeout de 20 s em toda chamada, redirecionamento não seguido.
- 429 respeita o `Retry-After` (acima de 60 s, desiste); sem ele, espera crescente com teto. No máximo 3 tentativas. 5xx e falha de rede repetem só em leitura: criação não repete, porque um timeout depois de criar pode ter criado.
- 401 e 403 abortam. Cinco falhas seguidas abrem o disjuntor; 300 chamadas é o teto por execução.
- Lista paginada só vale inteira; falha em qualquer página invalida a carga.

### Exclusões (`hubspot sincronizar-exclusoes`)

Lê todas as empresas e todos os negócios (com as associações a empresas e contatos), monta as exclusões e, com `--apply`, troca as exclusões de fonte `hubspot` (motivos `cliente`, `ex_cliente`, `negociacao_aberta`) numa transação só, junto com a linha em `sincronizacoes_exclusoes`. Carga com menos empresas que o piso, associação incompleta ou negócio ligado a empresa que não veio na listagem é erro e não grava nada. A exclusão de empresa casa pela chave canônica (`normalizar_empresa`); a de pessoa, pelo id do contato em `identificadores`.

### Abordagem (`abordado --criar-no-hubspot`)

Confere a elegibilidade, confere as propriedades no esquema, grava a intenção em `hubspot_abordagens` antes de chamar a API, procura o contato pelo perfil do LinkedIn e depois pelo nome com a empresa, cria só se não achar, procura um negócio aberto do contato no pipeline configurado, cria só se não houver, e grava a abordagem. Achado ambíguo recusa. Se cair no meio, o mesmo comando retoma do passo seguinte sem duplicar. O contato leva só nome, sobrenome, empresa, cargo e URL do perfil; nunca e-mail ou telefone.

### O que conferir no HubSpot da Motim

Os padrões ficam no `config/hubspot.toml`. Foram conferidos na conta em 14/11/2026 (leitura); revise antes do primeiro `--apply`:

| Item | Valor no config | Situação |
|---|---|---|
| Cliente | `lifecyclestage` = `customer` ou `hs_current_customer` = true | conferido em 14/11/2026 |
| Ex-cliente | `hs_v2_date_exited_customer` preenchida (não existe propriedade própria) | conferido em 14/11/2026 |
| Estágios fechados | `1427905134` (Negócio Perdido, pré-vendas), `1428877474` (Ganho), `1428877475` (Perdido), `closedwon`, `closedlost`; qualquer outro é negociação aberta | conferido em 14/11/2026 |
| Pipelines | pré-vendas `930425192`, vendas 2026 `930504363`, Base Legada 2025 `default` | conferido em 14/11/2026 |
| Negócio criado | pipeline `930425192`, estágio `1427905126` (Leads, decisão de 14/11/2026), nome "Direito USP - <empresa>" | conferido em 14/11/2026 |
| URL do LinkedIn no contato | busca em `hs_linkedin_url`, `linkedin_profile_link`, `heyreachliurl`, `lemlistlinkedinurl`; grava em `hs_linkedin_url` | conferido em 14/11/2026 |
| Origem no contato | propriedade `origem_da_prospeccao` (valor "Direito USP"), a criar pelo admin do HubSpot; vazia na configuração até existir | decisão de 14/11/2026 |
| Piso de empresas | 20 | a conferir: perto do total real, com folga |
| Escopos do app | lista acima | a conferir ao criar o app |
| Busca pelo perfil | operador `CONTAINS_TOKEN` com o slug; a decisão é da chave forte, aqui | a conferir com um contato real: se a busca não achar slug com hífen, a busca por nome com empresa ainda evita a duplicata |

O crawler não cria propriedade, pipeline nem estágio: a chave só escreve contato e negócio.

## Estrutura

```
src/motim_crawler/
  __main__.py      python -m motim_crawler
  cli.py           comandos init, status, rodada, repontuar, abordado, hubspot
  banco.py         abertura (mode=rw), migrações por PRAGMA user_version
  migracoes/       0001_inicial.sql, 0002_hubspot_crm.sql, 0003_hubspot_integracao.sql (migração aplicada não se edita)
  rodada.py        motor de rodada, rodadas órfãs, resumo
  etapas.py        descoberta (gate de entrada no banco) e repontuar
  fila.py          gate de entrada na fila (elegivel_para_abordar), status_a_gravar e a leva com teto por empresa
  abordagem.py     marcar_abordado (pura) e a gravação da abordagem com o id do HubSpot
  hubspot/         cliente HTTP (cliente.py), config (config.py), exclusões (exclusoes.py), criação na abordagem (abordagem.py)
  adaptadores.py   protocolo de adaptador de fonte e erros com tipo
  trava.py         trava do sistema operacional (msvcrt no Windows, fcntl no Linux)
  arquivos.py      escrita atômica de relatório
  titulo.py        parser de "Nome - Cargo - Empresa | LinkedIn"
  normalizacao.py  normalização para regra e para chave; nome; chave canônica de empresa
  chave.py         chave forte a partir da URL do perfil
  termos.py        casamento por fronteira de palavra; "ex-"
  papel.py         classificação de papel em ordem fixa
  prefiltro.py     pré-filtro que só marca
  evidencia.py     evidência literal de escola e curso
  nota.py          nota de prioridade com versão
  lapide.py        HMAC-SHA256 das chaves da lápide
  motivos.py       status e motivos em enum fechado
  relogio.py       relógio injetável
config/hubspot.toml  critérios de exclusão, propriedades, pipeline e estágio do HubSpot (versionado, sem chave)
tests/             suíte pytest
```

## Banco

SQLite local, com `PRAGMA foreign_keys=ON`, tabelas `STRICT` e CHECK em todo vocabulário fechado. O esquema está na versão 3 (`PRAGMA user_version`, conferido na largada de todo comando):

- `0001_inicial.sql`: o esquema inicial.
- `0002_hubspot_crm.sql`: `abordado_em` e `hubspot_id` em `pessoa_lista` (só se preenchem juntos, e a data só anda para a frente) e a tabela `transicoes_lista`. O tipo `hubspot` já estava no CHECK de `identificadores` desde a 0001.
- `0003_hubspot_integracao.sql`: `empresa_chave` e `hubspot_id` em `exclusoes`, a tabela `sincronizacoes_exclusoes` (uma linha por sincronização que deu certo) e a tabela `hubspot_abordagens` (intenção de abordagem, gravada antes de chamar a API).

| Tabela | Uma linha por |
|---|---|
| `pessoas` | pessoa (id nunca reaproveitado; `criado_em` e `confirmado_em` protegidos por gatilho) |
| `identificadores` | chave de uma pessoa numa fonte (`UNIQUE` em tipo e valor), inclusive o id do HubSpot |
| `evidencias` | trecho literal que prova algo (dedup por chave gerada sem coluna nula) |
| `fontes` | fonte, com o que prova, a força e se a IA e o robô são permitidos |
| `consultas` | consulta do registro |
| `rodadas` | execução de etapa com `--apply` |
| `rodada_consulta` | a série por rodada e consulta |
| `transicoes` | mudança de status, gravada por gatilho |
| `lapides` | HMAC da chave de quem pediu para sair ou foi eliminado |
| `exclusoes` | pessoa ou empresa a não abordar, com a data da sincronização |
| `listas` e `pessoa_lista` | listas de afinidade e o status da pessoa em cada uma, com a data da abordagem e o id do HubSpot |
| `transicoes_lista` | mudança de status ou abordagem numa lista, gravada por gatilho |
| `sincronizacoes_exclusoes` | sincronização de exclusões do HubSpot que deu certo, com os totais |
| `hubspot_abordagens` | intenção de abordagem no HubSpot, com o id do contato e do negócio a cada passo |

## Próximos passos

- Cliente da Brave Search API atrás de `AdaptadorFonte`, com teto por rodada e erros com tipo.
- Registro de consultas versionado (definição sem nomes) e carga validada.
- Importadores: export do LinkedIn do Gaba, CVM.
- HubSpot: importar as abordagens já feitas (com data, ou sem data, que conta como dentro da janela); preencher `propriedade_origem` quando o admin criar a propriedade.
- Etapas de enriquecimento, gate (grava pelo `status_a_gravar` o que `elegivel_para_abordar` decidir) e confirmação.
- Exclusão por empresa pela chave canônica também nas exclusões manuais (as do HubSpot já casam pela chave).
- Fusão de pessoas, conflitos de valor e histórico de cargos.
