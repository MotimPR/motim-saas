# motim-saas

Código da Motim. O primeiro módulo é o crawler do banco de dados de relacionamento, um banco central de contatos consultável pela empresa e pela pessoa. Ele começa pelos ex-alunos da Faculdade de Direito da USP com peso de decisão em empresas (lista `direito_usp`); a segunda lista é a dos warm leads do LinkedIn Ads (`warm_leads`, decisão 35), guiada pela empresa.

- Toda mudança de código entra por pull request.
- A documentação, o desenho e as decisões ficam no vault (`MotimPR/vault-motim`), em `Tecnologia/`:
  - [Crawler de ex-alunos da Direito USP - proposta](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20proposta.md);
  - [Crawler de ex-alunos da Direito USP - lições do crawler de referência](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20li%C3%A7%C3%B5es%20do%20crawler%20de%20refer%C3%AAncia.md). Onde os dois divergem, vale este.
- Nenhum dado de pessoa entra neste repositório. O banco local, os relatórios por rodada e o `.env` ficam fora do git.

## O crawler (`src/motim_crawler/`)

Estado atual: regras puras, o banco SQLite, a CLI, o protocolo de adaptador de fonte, o **cliente do HubSpot** (exclusões e criação na abordagem, ver [Integração com o HubSpot](#integração-com-o-hubspot)), os **importadores de conjunto inteiro**: o Connections.csv do Gaba (com o e-mail das conexões e, opcional, o telefone que elas mandaram ao Gaba pelo messages.csv, decisão 34) e o formulário de referência da CVM (ver [Importadores](#importadores-connectionscsv-e-cvm)), a **conferência pelo Cowork**: a lista diária de perfis para conferir na conta do Gaba e a importação do resultado (ver [Conferência pelo Cowork](#conferência-pelo-cowork)), e o **cliente da Brave Search API** com o registro versionado de consultas e a **sondagem da F0** (ver [Brave Search API e a F0](#brave-search-api-e-a-f0)). A **rodada diária** roda sozinha na máquina do Felipe, pelo Agendador de Tarefas do Windows, com um verificador à parte que alerta no Slack (ver [Rodada diária agendada e alerta](#rodada-diária-agendada-e-alerta)). A **descoberta** usa a Brave todo dia, no ciclo, quando a fonte `brave_search` está ligada e há `MOTIM_BRAVE_TOKEN` (ver [A Brave na descoberta](#a-brave-na-descoberta)); a fonte nasce desligada e o Felipe a liga depois da F0. A sondagem da F0 é manual: não entra no ciclo diário. O **enriquecimento** move pessoas de `candidato` para `em_analise`, descarta quem tem só pós e roda no ciclo (ver [Enriquecimento](#enriquecimento)). O **gate** grava o status da lista e a terceira camada (a abordagem naquela lista), manda o confirmado com o cargo vencido de volta para a reconfirmação e roda no ciclo; a leva e a lista diária do Cowork saem de uma regra só (ver [Gate e fila](#gate-e-fila)). A **segunda lista, `warm_leads`** (decisão 35), entra pelas empresas-alvo dos levantamentos do Sales Navigator e acha as pessoas pelo Cowork, nas vagas do dia que a Direito USP não usou (ver [Warm leads](#warm-leads-a-segunda-lista)). A CLI monta o cliente da IA (Claude pela API da Anthropic) no enriquecimento quando há `MOTIM_ANTHROPIC_TOKEN`, e só o chama com `--apply`; o do Apollo existe só como interface; a busca de páginas fora do LinkedIn fica desligada até a F0. Os testes não fazem chamada real a nenhum deles.

Princípios que o código já segue:

- **Simulação por padrão.** Todo comando só simula; gravar ou chamar fonte exige `--apply`. A simulação abre o banco só para leitura e não chama adaptador nenhum (provado por teste). Duas exceções: a simulação de `hubspot sincronizar-exclusoes`, que lê o HubSpot (só GET) para mostrar os totais, sem gravar nada; e a de `importar`, que lê o arquivo local da fonte (sem rede) e roda a carga inteira numa cópia do banco em memória, pelo mesmo caminho do `--apply`, sem tocar o arquivo do banco.
- **Nenhuma pessoa some sem registro.** Status em vocabulário fechado; todo status fora da fila (descartado, estacionado, pausado, a confirmar) exige motivo da categoria certa, com CHECK no banco.
- **Dois gates separados.** Entrar no banco: só a âncora de ex-aluno descarta (escola e curso no trecho, perfil de verdade, sem lápide); cargo, setor e escritório viram rótulo. Entrar na fila de abordagem: uma única função, `fila.elegivel_para_abordar(pessoa, lista)`. Alargar o banco não alarga a fila (provado por teste, também com o gate gravando).
- **Só a âncora descarta; o resto é reversível** (migração 0008). `descartado` aceita só a âncora contrariada (Ribeirão Preto confirmada, evidência contrária, obituário, fora da USP, só pós, outro curso). Veto, cargo fora do recorte e negociação aberta estacionam a pessoa na lista. A abordagem naquela lista é uma terceira camada separada (`elegibilidade_lista`), e toda saída da fila leva motivo do vocabulário fechado.
- **O HubSpot é o CRM; o banco local só descobre e qualifica** (decisão de 13/11/2026). A pessoa entra no HubSpot só quando é abordada; daí em diante o relacionamento mora lá, e o banco guarda a ligação por id e a data da abordagem. `confirmado` é o fim da linha: nenhuma etapa muda esse status por conta própria, exceto a reconfirmação de cargo (para `pausado` ou `a_confirmar`), regra que mora em `fila.status_a_gravar`.
- **Exclusão ausente bloqueia a abordagem** (falha fechado, decisão de 13/11/2026). O crawler lê do HubSpot clientes, ex-clientes e negociação aberta. Sem nenhuma sincronização, ou com a última mais velha que 24 horas (`horas_validade` no `config/hubspot.toml`), `elegivel_para_abordar` recusa com `exclusoes_ausentes` ou `exclusoes_desatualizadas` e `montar_leva` não deixa ninguém entrar. O bloqueio não muda status.
- **Janela de reabordagem de 180 dias** (`JANELA_REABORDAGEM_DIAS`): quem foi abordado em qualquer lista há 180 dias ou menos é recusado na fila com `ja_abordado`; abordado sem data conhecida conta como dentro.
- **No máximo 2 pessoas da mesma empresa por leva**, um decisor e uma ponte (`TETO_POR_EMPRESA_NA_LEVA`), pela chave canônica de empresa e contando quem foi abordado na mesma empresa dentro da janela. Quem sobra fica para a leva seguinte; sem empresa conhecida, a pessoa não entra.
- **Só o trecho prova.** A consulta que achou a pessoa nunca vira evidência.
- **Erro nunca vira zero.** Erro de fonte fica gravado na série por consulta; cota esgotada deixa a consulta pendente e a rodada seguinte começa por ela; erro de conta aborta. Resposta 200 sem a estrutura esperada é erro, não "ninguém".
- **Cota do mês somada no banco** (`cota_uso`), entre todas as rodadas e etapas, conferida antes de cada requisição. Quando acaba, a rodada para limpo, com o motivo gravado, e o restante nunca fica negativo.
- **Uma régua só.** As regras puras de um resultado de busca moram em `regua.avaliar_item`; a descoberta e a sondagem da F0 chamam a mesma função.
- **Toda rodada com `--apply` é gravada**, inclusive a vazia, a que falha e a interrompida por Ctrl+C. Na largada de todo comando que grava, depois da trava, as rodadas que ficaram abertas (queda, kill) viram `interrompida`.
- **Só a biblioteca padrão** no código; pytest só nos testes.

## Como rodar

Requer Python 3.12 ou mais novo, com SQLite 3.38 ou mais novo (o do instalador oficial do Python 3.12 já serve; versão mais velha é recusada na abertura do banco, com aviso). No Windows, rode com `PYTHONUTF8=1`.

```bash
python -m venv .venv
# Linux e macOS
.venv/bin/python -m pip install -e ".[teste]"
# Windows
.venv\Scripts\python -m pip install -e ".[teste]"
```

Copie `.env.example` para `.env` (fora do git e fora do vault). As chaves de API usadas hoje são `MOTIM_HUBSPOT_TOKEN`, só pelos comandos do HubSpot com `--apply` (e pela simulação da sincronização, que lê), e `MOTIM_BRAVE_TOKEN`, só pelo `sondar --apply` e pela descoberta com `--apply` e a fonte `brave_search` ligada (sem a chave, a descoberta pula as consultas da Brave com o motivo). `MOTIM_ANTHROPIC_TOKEN` é opcional: com ele, a etapa de enriquecimento monta o cliente da IA e só o chama com `--apply`; sem ele, a etapa roda sem IA. `MOTIM_LAPIDE_SEGREDO` só é exigido quando houver lápide no banco. Os canais do alerta (`MOTIM_SLACK_WEBHOOK` e o SMTP de reserva) só valem para `saude verificar --apply`. A CLI lê as variáveis do ambiente; quem lê o `.env` sozinho é o lançador das tarefas agendadas.

```bash
python -m motim_crawler init                  # simula: mostra onde criaria e que migrações aplicaria
python -m motim_crawler init --apply          # cria data/motim.db e aplica as migrações
python -m motim_crawler status                # contagem por status, fila de abordagem, rodadas abertas
python -m motim_crawler rodada --etapa descoberta              # simula: consultas, chamadas estimadas e cota da Brave, sem chamar
python -m motim_crawler rodada --etapa descoberta --apply      # chama a Brave (fonte ligada e chave presente) e grava
python -m motim_crawler fonte ligar brave_search               # simula: mostra o estado da fonte e o registro que sincronizaria
python -m motim_crawler fonte ligar brave_search --apply       # liga a Brave na descoberta e sincroniza o registro de consultas
python -m motim_crawler fonte desligar brave_search --motivo "pausa da F0" --apply   # desliga, com o motivo gravado
python -m motim_crawler rodada --etapa enriquecimento          # simula: quantos atingiriam o critério, quantos iriam à IA, zero chamadas
python -m motim_crawler rodada --etapa enriquecimento --apply  # grava; a IA só no ambíguo e com MOTIM_ANTHROPIC_TOKEN (página e Apollo desligados)
python -m motim_crawler rodada --etapa enriquecimento --fonte pagina_web --apply   # páginas fora do LinkedIn: sem efeito até ligar config/paginas.toml (depois da F0)
python -m motim_crawler rodada --etapa gate                    # simula: quantos mudariam de status e a terceira camada
python -m motim_crawler rodada --etapa gate --apply            # grava o status da lista e a terceira camada (exige exclusões frescas)
python -m motim_crawler repontuar             # simula quantas notas mudariam
python -m motim_crawler repontuar --apply     # recalcula a nota de todos do zero
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --hubspot-id 987   # simula a abordagem
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --hubspot-id 987 --apply
python -m motim_crawler hubspot sincronizar-exclusoes            # lê o HubSpot e mostra os totais, sem gravar
python -m motim_crawler hubspot sincronizar-exclusoes --apply    # troca as exclusões, tudo ou nada
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --criar-no-hubspot           # mostra o que criaria, sem chamada
python -m motim_crawler abordado --pessoa 12 --lista direito_usp --criar-no-hubspot --apply   # cria contato e negócio
python -m motim_crawler importar connections --arquivo data/importacoes/Connections.csv --data-export 2026-11-14            # simula
python -m motim_crawler importar connections --arquivo data/importacoes/Connections.csv --data-export 2026-11-14 --apply    # grava, tudo ou nada
python -m motim_crawler importar connections --arquivo data/importacoes/Connections.csv --data-export 2026-11-14 --mensagens data/importacoes/messages.csv --perfil data/importacoes/Profile.csv   # simula, com os telefones das mensagens
python -m motim_crawler importar cvm --pasta data/importacoes/cvm --ano 2026            # simula
python -m motim_crawler importar cvm --pasta data/importacoes/cvm --ano 2026 --apply    # grava, tudo ou nada
python -m motim_crawler ciclo                 # simula: avalia as guardas e mostra o que rodaria
python -m motim_crawler ciclo --apply         # roda as etapas do dia e grava cada uma em rodadas
python -m motim_crawler saude verificar       # mostra o diagnóstico, sem alertar
python -m motim_crawler saude verificar --apply        # alerta no Slack (e-mail de reserva) se a rodada parou ou falhou
python -m motim_crawler saude testar-alerta --apply    # manda uma mensagem de teste pelos canais
python -m motim_crawler agenda instalar       # simula: mostra os arquivos que escreveria
python -m motim_crawler agenda instalar --apply        # escreve o lançador e o XML das duas tarefas, sem registrar
python -m motim_crawler importar warm-leads --arquivo "data/importacoes/Warm leads P1.csv" --arquivo "data/importacoes/Warm leads P2 e P3.csv" --arquivo "data/importacoes/Warm leads P2 lote 2.csv"            # simula: empresas por rótulo e por prioridade
python -m motim_crawler importar warm-leads --arquivo ... --arquivo ... --arquivo ... --apply    # grava as empresas, tudo ou nada
python -m motim_crawler empresas fila --lista warm-leads --fila parceria   # a fila de parceria, na ordem (só empresas)
python -m motim_crawler cowork gerar --data 2026-11-16            # simula o dia do Cowork (direito_usp primeiro, warm_leads nas vagas que sobram)
python -m motim_crawler cowork gerar --data 2026-11-16 --apply    # grava o dia e os CSVs em data/cowork/
python -m motim_crawler cowork importar --arquivo data/cowork/cowork-2026-11-16.csv            # simula
python -m motim_crawler cowork importar --arquivo data/cowork/cowork-2026-11-16.csv --apply    # grava, tudo ou nada
python -m motim_crawler cowork importar --arquivo data/cowork/cowork-levantamento-2026-11-16.csv --apply   # o levantamento das empresas sem pessoa
python -m motim_crawler sondar                                   # F0 simulada: consultas, chamadas e cota, sem chamar
python -m motim_crawler sondar --apply                           # F0: chama a Brave dentro do teto e da cota
```

A lista aceita o traço na linha de comando (`--lista warm-leads` é `warm_leads`). O `rodada --etapa gate` sem `--lista` roda todas as listas (é assim que o ciclo o chama); com `--lista`, só aquela.

O `abordado` só aceita quem está `confirmado` e elegível na lista. Na abordagem pelo HubSpot, a origem é a da lista: a `direito_usp` usa o `valor_origem` do config, e as outras, o nome da lista no banco ("Warm leads"). O id do contato vem de fora (`--hubspot-id`, para quem já foi criado à mão) ou da API (`--criar-no-hubspot`). Com `--apply`, grava a data e o id na linha da lista, o id em `identificadores` e a transição em `transicoes_lista`, numa transação só.

Opções úteis: `--db <caminho>` (ou `MOTIM_DB`; sem os dois, `data/motim.db` na raiz do clone), `--config-hubspot <caminho>` (ou `MOTIM_HUBSPOT_CONFIG`; padrão `config/hubspot.toml`), `--config-importadores <caminho>` (ou `MOTIM_IMPORTADORES_CONFIG`; padrão `config/importadores.toml`), `--config-agenda <caminho>` (ou `MOTIM_AGENDA_CONFIG`; padrão `config/agenda.toml`), `--fonte <codigo>` (fonte desligada só roda quando nomeada), `--teto-chamadas N` (o que passar do teto fica pendente), e, na descoberta, `--config-brave` e `--registro` (os mesmos padrões do `sondar`).

**O banco padrão é ancorado na raiz do clone** (`<clone>/data/motim.db`, ao lado do `.env` que o lançador lê), e não na pasta de onde o comando roda: o terminal, o Agendador e o lançador acham o mesmo banco de qualquer pasta (seção "Onde roda" da proposta). `--db` e `MOTIM_DB` continuam vencendo, nessa ordem; o `ciclo` passa aos filhos o caminho absoluto, e o `agenda instalar` grava esse mesmo caminho no lançador.

Só o `init --apply` cria o arquivo do banco. Os outros comandos abrem com `mode=rw` (ou `mode=ro` em simulação) e falham com aviso se o caminho estiver errado, em vez de criar um banco vazio.

O resumo de cada rodada vai para `data/relatorios/rodada-NNNNN-<etapa>.md`, escrito de forma atômica, só com números agregados (a importação grava como etapa `importacao`).

### Códigos de saída

| Código | Significado |
|---|---|
| 0 | ok |
| 1 | falha (rodada abortada, erro inesperado) |
| 2 | argumento inválido (inclui consulta ou lista desconhecida e consulta desligada sem `--forcar`) |
| 3 | banco ausente ou em versão errada |
| 4 | trava ocupada: outra rodada usa o mesmo banco |
| 5 | rodada parcial (consulta com erro, pendente ou pulada) |
| 6 | `saude verificar`: problema achado e avisado (alerta entregue ou já enviado dentro da janela) |
| 130 | interrompida (Ctrl+C) |

### Testes

```bash
python -m pytest -q
```

O workflow `.github/workflows/testes.yml` roda a suíte em todo pull request e em todo push na main, no Linux e no Windows, sem nenhum segredo. PR com teste vermelho não se mescla.

Sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente, bloqueia conexões e falha se o `urllib` ou o `smtplib` reais forem chamados. O Slack e o SMTP dos testes são falsos em memória; o ciclo abre processos filhos de verdade (o próprio `python -m motim_crawler` e scripts curtos que falham, morrem por sinal ou passam do teto), e nenhum teste chama o `schtasks`. O HubSpot e a Brave dos testes são transportes falsos em memória (`tests/hubspot_falso.py`, `tests/brave_falso.py`) com respostas no formato das APIs (CRM v3; busca web da Brave). O enriquecimento usa um transporte de páginas falso (`tests/paginas_falsas.py`), uma IA falsa e uma que falha se for chamada (`tests/ia_falsa.py`), um transporte falso da API da Anthropic e uma busca do Apollo falsa (`tests/apollo_falso.py`). Os arquivos do Connections.csv, do messages.csv e da CVM são gerados pelos testes no formato real (`tests/dados_importadores.py`), com e-mails no domínio reservado `.invalid` e telefones fictícios. As fixtures são sintéticas, sem nome real.

Os testes do esquema Postgres (`tests/test_pg_*.py`) sobem um Postgres descartável numa pasta temporária (`tests/pg_descartavel.py`: `initdb` e `pg_ctl`, só por socket Unix, sem porta TCP, com `fsync` desligado) e são pulados sem o extra `[postgres]` ou sem os binários (pasta em `MOTIM_PG_BIN`, no PATH ou em `/usr/lib/postgresql/<versão>/bin`). Nenhum fala com o Supabase.

## Esquema Postgres (`migracoes_pg/`)

> **Desatualizada.** Esta pasta foi escrita contra o estado do banco de 18/11/2026 e nunca foi aplicada em produção. A trilha que vale para o esquema é `banco_central/migracoes/` (ver `banco_central/README.md`); quando o crawler for gravar no banco, o que a `0002` traz entra como migração nova lá. Detalhe em `migracoes_pg/LEIA-ME.md`.

Pela decisão 43 (18/11/2026), o crawler vai gravar no esquema `banco_central` do Supabase da Motim. Por enquanto ele continua no SQLite; o que existe é o esquema:

- `migracoes_pg/0001_banco_central_v1.sql`: a linha de base (tabelas, funções de carga, visões, RLS forçada e revokes), escrita para reproduzir o `banco_central` como estava em produção em 18/11/2026. O banco não foi montado à mão: veio das migrações aplicadas pelo conector do Supabase, versionadas em `banco_central/migracoes/`;
- `migracoes_pg/0002_crawler_operacao.sql`: o que o crawler (SQLite v10) precisa e o `banco_central` não tem;
- `design/mapa_sqlite_banco_central.md`: o mapa tabela a tabela e coluna a coluna, com cada conflito e a escolha feita (um teste confere o mapa contra os dois esquemas).

O aplicador (`python -m motim_crawler.pg_migracoes`, com `pip install -e ".[postgres]"`) roda cada arquivo pendente numa transação, grava número, nome e sha256 em `banco_central.versao_esquema` e recusa arquivo aplicado que mudou. `listar` mostra os arquivos com o sha256; `aplicar` lê `MOTIM_PG_URL` e só simula sem `--apply`; num banco onde o esquema já existe, `--adotar-base` registra a 0001 sem rodar. Aplicar em produção é passo à parte, depois da revisão.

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

Confere a elegibilidade, confere as propriedades no esquema, grava a intenção em `hubspot_abordagens` antes de chamar a API, procura o contato pelo perfil do LinkedIn, depois pelo e-mail guardado (o HubSpot não aceita dois contatos com o mesmo e-mail) e depois pelo nome com a empresa, cria só se não achar, procura um negócio aberto do contato no pipeline configurado, cria só se não houver, e grava a abordagem. Achado ambíguo recusa, e e-mail que já está num contato com outro perfil do LinkedIn também. Se cair no meio, o mesmo comando retoma do passo seguinte sem duplicar. O contato leva nome, sobrenome, empresa, cargo, URL do perfil e, pela decisão 34, o e-mail e o telefone guardados em `contatos_pessoa` (o mais recente de cada tipo, por todas as chaves fortes da pessoa), nas propriedades padrão `email` e `phone`; o que não está guardado não vai. Contato que já existia no HubSpot não é alterado: se ele tem outro e-mail, o nosso não sobrescreve, a abordagem registra no log (sem os valores) e na saída do comando, e segue.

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

## Importadores (Connections.csv e CVM)

As duas fontes de "conjunto inteiro com filtro local". Cada uma tem um adaptador (`AdaptadorConjunto`, a única peça que lê o arquivo) e uma etapa de importação, que decide quem vira pessoa, quem só soma evidência e quem fica de fora. Regras comuns:

- **Tudo ou nada.** A carga roda numa transação só; qualquer erro desfaz tudo e a rodada fica `abortada`, com o erro. Erro de leitura (arquivo truncado, coluna faltando, encoding errado) recusa a carga antes de gravar.
- **Conjunto inteiro só vale inteiro.** Arquivo ausente, vazio, abaixo do piso (`piso_linhas`) ou com menos linhas que metade da última carga ok da mesma fonte (`fracao_minima_anterior`) é indisponível, nunca "ninguém". Linha com número errado de colunas, ou aspas sem fim, invalida a carga.
- **Leitura estrita no encoding declarado**, sem `errors="replace"`. A sujeira (caractere de substituição e sinais de dupla codificação, como "Ã£") é medida por linha: acima de `limite_linhas_sujas` a carga é erro; abaixo, só as linhas sujas são ignoradas, com motivo. Nada é consertado no chute.
- **Dedup pelas duas chaves antes de criar pessoa:** a chave forte da fonte (o perfil do LinkedIn; na CVM, CNPJ com o nome) e a chave canônica (nome normalizado com uma das empresas já vistas da pessoa). Canônica que casa com mais de uma pessoa é ignorada (`canonica_ambigua`); canônica igual com chave forte diferente vai para revisão (`conflito_de_chave`).
- **Atualizar não é trocar.** Reencontrar quem já existe grava evidência nova e liga a chave que faltava; nome, cargo e empresa só se preenchem quando vazios. O valor diferente fica como evidência datada (contado em `cargos_divergentes`) para a reconfirmação de cargo decidir. Nenhuma importação muda status: evidência velha não rebaixa ninguém.
- **Idempotente.** A evidência tem uma referência estável na origem (o export de uma data, o formulário de um ano de uma companhia) na chave de dedup; rodar o mesmo arquivo de novo não grava nada novo.
- **A fonte está na tabela `fontes`**, com o que prova e a força. O importador só grava evidência de prova que a fonte declara, e a força da evidência nunca passa da força da fonte.
- **A rodada grava os totais** (linhas lidas, novas, atualizadas, reencontradas sem mudança e ignoradas por motivo), os arquivos lidos (nome, sha256, linhas) e o resultado da carga; toda linha lida chega a um destino só, e a soma é conferida.

### Connections.csv (export do LinkedIn do Gaba)

**Como baixar:** na conta do Gaba, LinkedIn, Configurações e privacidade, Privacidade de dados, Obter uma cópia dos seus dados, marcar só "Conexões" e pedir o arquivo. O LinkedIn manda o link por e-mail em alguns minutos; o zip traz o `Connections.csv`. Guarde em `data/importacoes/` (fora do git e do vault; `data/` e `*.csv` estão no `.gitignore`) e anote a data do export, que vai em `--data-export`.

**Formato lido:** linhas de aviso antes do cabeçalho (a primeira começa por "Notes:"), colunas `First Name`, `Last Name`, `URL`, `Email Address`, `Company`, `Position`, `Connected On`, data como `14 Nov 2026`, UTF-8 com ou sem BOM. A coluna `Email Address` é opcional no cabeçalho.

**E-mail (decisão 34, 16/11/2026):** a coluna `Email Address` vem preenchida só para quem liberou o e-mail às conexões. Antes (PR #6) ela era descartada na leitura; agora o e-mail é normalizado em minúsculas, conferido por forma simples e guardado em `contatos_pessoa`, pela chave forte do perfil, com a origem `export_gaba_conexoes`, a data do export e a rodada. Como a relação, ele não abre pessoa: liga à mesma chave, com ou sem pessoa no banco, e a pessoa que a descoberta criar depois acha o e-mail pela chave dela. O export é o conjunto inteiro: e-mail que some num export mais novo (a pessoa tirou a permissão, trocou de e-mail ou deixou de ser conexão) sai do banco; export mais velho que o último lido não mexe nos e-mails. Perfil com lápide não tem o e-mail guardado.

**O que prova:** a relação de 1º grau com o Gaba (evidência `relacao`, força forte, com a data da conexão), a chave forte pela URL e o nome, a empresa e o cargo declarados (evidências `cargo` e `empresa`, força média, com a data do export como data de referência e origem "export do Gaba"). **Não prova escola nem curso.**

**Decisão sobre quem só vem do export** (14/11/2026): pela regra dos dois gates, só a âncora de ex-aluno põe alguém no banco, então o export nunca cria pessoa.
- Quem já existe pela chave forte (ou pela canônica, sem outra chave forte) ganha a relação e as evidências.
- Quem não existe entra como **relação conhecida**, na tabela `relacoes_conhecidas`: só a chave do perfil, a data da conexão e a data do export, sem nome, empresa ou cargo. Não é pessoa, não está em lista nenhuma e por isso não chega a nenhum dos dois gates. Quando a descoberta cria a pessoa pela âncora, a relação guardada vira evidência dela na mesma transação.
- A relação vale por presença: quem estava num export e não está num export completo mais novo ganha `ausente_desde` (fim da relação com data). Export mais velho que o último não encerra ninguém nem recua datas. Perfil com lápide não fica guardado nem como relação.

### Telefone pelas mensagens (`--mensagens`, decisão 34)

O Felipe decidiu (16/11/2026) guardar o telefone que a própria conexão escreveu numa mensagem que mandou ao Gaba. O Claude registrou que não recomendava ler as mensagens (conversa privada, risco maior na LGPD e na relação do Gaba com essas pessoas). **O relatório de impacto do legítimo interesse precisa citar o export de conexões e as mensagens antes de rodar com `--apply`.**

**Como baixar:** na conta do Gaba, Obter uma cópia dos seus dados, pedir o **arquivo completo** (não só "Conexões"); o LinkedIn pode levar até 24 horas. O zip traz o `messages.csv` e o `Profile.csv`. Guarde os dois em `data/importacoes/`, ao lado do `Connections.csv` do mesmo pedido, e apague o zip e o `messages.csv` depois da importação: o arquivo tem as conversas inteiras.

**Uso:** o `messages.csv` é opcional e entra na mesma carga do `Connections.csv`, tudo ou nada. É preciso dizer quem é o dono do export, para as mensagens dele serem ignoradas: `--dono-url https://www.linkedin.com/in/<perfil-do-gaba>` ou `--perfil data/importacoes/Profile.csv` (do Profile.csv só a URL do perfil é lida, nas colunas `Profile URL`, `Public Profile Url`, `URL` ou `Websites`; sem URL lá, o comando pede `--dono-url`). Simula por padrão; `--apply` grava.

**Formato lido:** colunas `CONVERSATION ID`, `CONVERSATION TITLE`, `FROM`, `SENDER PROFILE URL`, `TO`, `RECIPIENT PROFILE URLS`, `DATE`, `SUBJECT`, `CONTENT` e `FOLDER`; data como `2026-11-10 14:32:11 UTC`; UTF-8 com ou sem BOM; o conteúdo pode ter quebra de linha entre aspas. Faltando qualquer uma dessas colunas, o formato é desconhecido e a importação inteira para, com o nome das colunas que faltam e mais nada. Se o dono não aparece em conversa nenhuma, a importação também para (a URL do dono está errada).

**O que entra:**
- só mensagem cujo remetente **não** é o dono; a do Gaba nem tem o texto lido;
- o telefone é ligado ao remetente pela chave forte da `SENDER PROFILE URL`, a mesma `/in/` do resto, com a origem `export_gaba_mensagens` e a data da mensagem;
- remetente sem URL, com lápide, ou fora das conexões valendo e do banco é descartado;
- conversa com mais de 2 participantes (todos os remetentes e destinatários da conversa) é pulada inteira: o número pode ser de outra pessoa.

**O que conta como telefone** (`telefones.py`): brasileiro com DDD válido, celular de 11 dígitos (com o 9) ou fixo de 10, com ou sem +55 e o 0 de longa distância; internacional só com o DDI explícito (`+` ou `00`), de 8 a 15 dígitos; tudo em E.164 (`+5511987654321`). Antes de procurar telefone, CPF, CNPJ, CEP, datas e valores em dinheiro são mascarados. Número depois de palavra que diz o que ele é (CPF, CNPJ, CEP, pedido, protocolo, processo, nota, boleto, conta, agência, matrícula, PIX...) não entra, nem 11 dígitos colados que fecham como CPF, nem fixo de 10 dígitos colados (parece código). Número depois de palavra que diz que é de outra pessoa, na mesma frase (dele, dela, sócio, secretária, assistente, esposa...), não entra.

**Salvaguardas:**
- **Nada da mensagem é guardado:** nem `CONTENT`, nem `SUBJECT`, nem o título, nem trecho. O texto é lido no adaptador, passa pelo extrator na mesma linha e o registro só leva os números. Nada da mensagem vai a log, relatório, exceção ou saída do comando; um teste procura o texto da mensagem de teste no banco inteiro, na saída, no relatório e no log, inclusive quando a importação aborta.
- **Só contagens no relatório:** e-mails achados, novos, inválidos, removidos e descartados pela lápide; mensagens lidas e do dono ignoradas; conversas lidas e em grupo puladas; telefones achados, novos e já guardados; descartes por motivo (`telefones_descartados_<motivo>` e `numeros_descartados_<motivo>`).
- **Lápide e opt-out:** contato de chave com lápide é recusado na importação, e o gatilho `contatos_pessoa_barra_lapide` é a segunda barreira. A lápide nova apaga os contatos da chave (gatilho `lapides_apagam_contatos`), então opt-out, eliminação e só pós apagam e-mail e telefone. `banco.gravar_lapides_da_pessoa` também apaga, e `banco.apagar_contatos_da_pessoa` é o caminho do expurgo de quem não ganha lápide (retenção).
- **Higienizador da saída** (`higiene.py`, os mesmos padrões da máscara da IA): toda saída da CLI, o `status` (que mostra só quantos e-mails e telefones estão guardados), o resumo e o relatório de cada rodada, os campos de texto livre do CSV do Cowork e o log do HubSpot e da Brave passam por ele, e e-mail ou telefone que escape sai como `[EMAIL]` ou `[TELEFONE]`. O CSV do Cowork não tem coluna de contato. E-mail e telefone saem do banco só para o HubSpot, na abordagem.

### CVM (formulário de referência)

**Como baixar:** no portal de dados abertos da CVM (`dados.cvm.gov.br`), conjunto "Companhias Abertas: Documentos: Formulário de Referência (FRE)", baixe o zip do ano (`fre_cia_aberta_<ano>.zip`) e extraia o CSV dos administradores e conselheiros (`fre_cia_aberta_administrador_membro_conselho_fiscal_<ano>.csv`) em `data/importacoes/cvm/`. O `--ano` escolhe o arquivo.

**A conferir no layout atual da CVM:** o nome do arquivo, o separador (`;`), o encoding (`latin-1`), os nomes das colunas e o vocabulário de cargos ficam em `config/importadores.toml`, todos marcados "a conferir". Nada disso foi conferido num arquivo real: o portal não estava acessível quando o importador foi escrito. Antes do primeiro `--apply`, abra o CSV baixado, confira cada coluna mapeada e rode a simulação; coluna mapeada que falta no arquivo recusa a carga com o nome dela.

**Minimização:** só as colunas mapeadas são lidas. CPF, nascimento e endereço nunca entram, nem em memória; do texto de formação, só a frase que prova a âncora é gravada.

**O que prova:** a âncora de ex-aluno (evidência `escola_curso`, força forte) só quando o texto de formação tem, numa mesma frase, "Direito" ligado à USP ("Direito pela Universidade de São Paulo", "Faculdade de Direito da USP", "Largo de São Francisco") ou "Direito" com "Arcadas", sem Ribeirão Preto e sem a USP como empregadora (`evidencia.avaliar_ancora_conjunto`, sobre as regras de termos e evidência que já existiam). "Direito pela PUC-SP · MBA pela USP" não é âncora. Prova também o cargo estruturado e a empresa (força forte). A evidência aponta o arquivo, a linha, o CNPJ, o documento e a versão (`localizador`), com a data de referência do formulário em `fato_em`, separada da data da coleta.
- Com âncora e sem pessoa no banco: vira `candidato` na lista `direito_usp`, com a chave da CVM, nota e papel (pela tabela de correspondência de cargos do config; cargo fora dela é contado em `cargos_fora_da_tabela`, e o parser de cargo decide).
- Sem âncora: ignorado com motivo (`sem_ancora`), sem gravar nada; se a pessoa já existe pela chave da CVM ou pela canônica, só ganha evidência de cargo e empresa.
- Vale a última versão do formulário de cada companhia (`versao_superada` para as anteriores). O mesmo nome em companhias diferentes é contado (`nomes_em_mais_de_uma_companhia`), nunca fundido.

## Conferência pelo Cowork

Decisões de 13 e 14/11/2026: a conferência perfil a perfil é feita pelo **Cowork, na conta do LinkedIn do Gaba, com o Gaba revisando**. É uma etapa supervisionada, fora do código do crawler: o crawler só gera a lista de trabalho e importa o resultado. **Nenhum código do crawler abre o LinkedIn.**

### O fluxo diário

1. **Gerar** (`cowork gerar --data AAAA-MM-DD --apply`): grava o dia nas tabelas `conferencias` e `levantamentos` e escreve `data/cowork/cowork-<data>.csv` (os perfis das duas listas) e, quando há, `data/cowork/cowork-levantamento-<data>.csv` (as empresas dos warm leads sem pessoa), fora do git e do vault, de forma atômica. Com `--lista <codigo>`, só aquela lista, em `cowork-<lista>-<data>.csv`. Sem `--apply`, só mostra quem entraria.
2. **Conferir:** o Cowork abre cada URL na conta do Gaba e preenche as colunas de resultado; o Gaba revisa linha a linha antes de devolver o arquivo.
3. **Importar** (`cowork importar --arquivo <csv> --apply`): reconhece pelo cabeçalho se o arquivo é o dos perfis ou o do levantamento e grava o resultado numa transação só, como rodada da etapa `confirmacao`, com o resumo em `data/relatorios/`. Sem `--apply`, roda tudo numa cópia do banco em memória e mostra o que faria.

### A lista do dia

- **A Direito USP primeiro** (decisão 35): o dia monta a lista da `direito_usp` como abaixo e só as vagas que sobrarem vão para a `warm_leads` (ver [Warm leads](#warm-leads-a-segunda-lista)).
- **10 perfis por dia, sempre nesta ordem:** primeiro até 3 reconfirmações de cargo de quem vai receber mensagem, depois as confirmações novas. A divisão e o total ficam em `fila.CAPACIDADE_DIARIA` (decisão 13/11/2026; reexportada por `cowork`). Sem reconfirmação pendente, as vagas vão para os novos; a sobra dos novos não vai para as reconfirmações, porque a leva leva no máximo uma pessoa por reconfirmação do dia.
- **Uma regra só com a leva** (`fila.montar_lista_do_dia` e `fila.chave_de_ordem`): Brasil antes do exterior (sem país conhecido no meio, pelo país do enriquecimento), depois a nota (maior primeiro, sem nota no fim) e o id; no máximo 2 pessoas da mesma empresa no dia (`TETO_POR_EMPRESA_NO_DIA`), somando reconfirmações e confirmações, pela chave canônica ("Confidencial" e "Autônomo" não contam como empresa).
- **Reconfirmar:** quem já foi confirmado na lista e passaria na fila de abordagem em tudo, menos na validade do cargo (60 dias), na ordem da leva (teto de um decisor e uma ponte por empresa, contando os abordados na janela de 180 dias). Quem o gate tirou de `confirmado` por cargo vencido (`a_confirmar` com `cargo_desatualizado`) entra aqui. A sincronia das exclusões não pesa na escolha: a abordagem confere de novo.
- **Pausado de volta:** depois de quem vai receber mensagem, e só nas vagas de reconfirmação que sobrarem, entra o `pausado` cujo prazo venceu, na ordem única da fila (`fila.pausado_volta_a_reconfirmar` e `cowork.candidatos_pausados_de_volta`). A regra segue a proposta: o motivo é `posicao_nova_fora_do_perfil`; só volta sozinho o que a automação pausou (o gate ou a regra aplicada à reconfirmação do Cowork, pelo `motivo_valor`), e a pausa marcada por uma pessoa fica; o prazo, `DIAS_PARA_REVER_PAUSADO`, conta da pausa (a última transição para `pausado`, gravada pelo gatilho) ou da última reconfirmação concluída, a mais nova. **O prazo é de 365 dias** (decisão 31 da proposta), seguindo a revisão anual do confirmado não abordado. Fica de fora, como na confirmação, quem dispara um veto que a conferência não resolve, menos o cargo fora do recorte, que é o que a reconfirmação vem conferir.
- **Confirmar:** quem ainda não foi confirmado. Fica de fora quem dispara um veto que a conferência não resolve: exclusão, veto permanente, âncora contrariada, cargo fora do recorte, negociação aberta ou abordagem dentro da janela.
- Só entra quem tem perfil do LinkedIn conhecido. Quem já está numa lista em aberto não entra de novo, e quem teve conferência sem efeito (inconclusivo, perfil que não abriu, ou confirmação sem cargo e empresa) fica fora até chegar evidência nova de outra fonte.
- **Idempotente:** gerar de novo a mesma data devolve a mesma lista e reescreve o mesmo arquivo, sem acrescentar ninguém. Não se gera lista para uma data que já passou.

### O arquivo

Uma linha por pessoa, só com o necessário: `data`, `pessoa_id` (o id interno), `tipo` (`reconfirmar` ou `confirmar`), `url_perfil`, `conferir` (o que olhar), `cargo_declarado`, `empresa_declarada` e `declarado_em` (o que o banco já sabe, para comparar), e as colunas vazias de resultado. Nada de nome, e-mail, telefone ou trecho longo; o cargo e a empresa passam pelo higienizador, para e-mail ou telefone digitado no cargo não chegar à planilha. UTF-8 com BOM, para a planilha do Windows ler os acentos.

| Coluna | Valores aceitos |
|---|---|
| `curso` | `Direito`, `outro` |
| `unidade` | `Largo`, `Ribeirão Preto`, `outra USP`, `não USP` |
| `nivel` | `graduação`, `pós` |
| `ano` | AAAA (opcional) |
| `cargo_atual`, `empresa_atual` | texto, até 120 caracteres |
| `resultado` | `confere`, `não confere`, `inconclusivo`, `perfil não abriu` |

Maiúsculas e acentos não importam. Os campos mínimos para a fila de abordagem são curso e unidade confirmados, cargo e empresa atuais; só a graduação no Largo conta.

### O que a importação faz

| Linha | Efeito |
|---|---|
| confirmar, `confere` (Direito, Largo, graduação) | evidência do Cowork com força forte (`escola_curso`, ano, cargo, empresa); a pessoa vai para `confirmado` por transição registrada, só se cargo e empresa vierem preenchidos. Sem eles, fica a evidência e o status não muda |
| confirmar, `não confere` | descarte com o motivo próprio: `ribeirao_preto_confirmada`, `nao_usp`, `outro_curso` (curso que não é Direito, ou outra unidade da USP) ou `so_pos`. Sem motivo, a linha é erro e nada é descartado. Só pós deixa a lápide de cada identificador da pessoa (decisão 26), pelo mesmo caminho do enriquecimento (`banco.gravar_lapides_da_pessoa`), na mesma transação; sem `MOTIM_LAPIDE_SEGREDO`, a importação inteira é recusada |
| reconfirmar, `confere` (cargo igual) | atualiza a data da última conferência do cargo; quem estava em `a_confirmar` por cargo desatualizado volta a `confirmado`. O `pausado` passa pela mesma `status_a_gravar`: ainda fora do perfil, segue `pausado` e o prazo recomeça; com o cargo que agora serve, volta a `confirmado`. Cargo ou empresa preenchidos têm de repetir o que o banco sabe |
| reconfirmar, `não confere` (cargo mudado) | grava o cargo e a empresa novos (papel e nota recalculados) e reabre o gate pela regra que já existe: `a_confirmar` (cargo desatualizado) ou `pausado` (posição nova fora do perfil). Vale também para o `pausado` de volta. A data não muda |
| `inconclusivo` ou `perfil não abriu` | soma tentativa; não muda a data e nunca descarta. Na confirmação, quem estava `em_analise` ou `qualificado` vai para `a_confirmar` com `conferencia_inconclusiva` (o gate não desfaz); candidato, quem já estava em `a_confirmar` e a reconfirmação ficam com o status que tinham. A pessoa sai da lista diária até chegar evidência nova |

A data de conferência só muda com conferência bem-sucedida. Status que mudou desde a geração (descartado, estacionado e, na confirmação, pausado) não é atropelado: fica só a evidência. Toda mudança de status passa por `fila.mudar_status_na_lista`, e os gatilhos gravam a transição em `transicoes_lista` e `transicoes`.

**Validação, tudo ou nada.** Valor fora da lista, resultado vazio ou combinação incoerente é erro da linha, contado e listado; com qualquer erro, nada é gravado. O arquivo é recusado inteiro se misturar datas, se tiver pessoa que não está em aberto na lista daquela data, pessoa repetida, tipo diferente do gerado, ou se faltar alguém da lista. Uma lista já importada não se importa de novo.

### Rampa

O total diário é teto, não meta. **Não há subida automática:** subir é decisão manual do Felipe, depois de algumas semanas sem aviso do LinkedIn, e entra trocando `CAPACIDADE_DIARIA` por pull request.

### Risco registrado

O Cowork é **automação na conta pessoal do LinkedIn do Gaba**, que é o canal do outbound: há risco de aviso ou restrição da conta. O risco foi aceito por decisão do Felipe (14/11/2026) e fica registrado aqui, com as salvaguardas combinadas: o Gaba revisa cada linha, o volume fica em 10 perfis por dia e a rampa só sobe depois de algumas semanas sem aviso do LinkedIn. Todo aviso recebido deve ser anotado, porque é ele que decide a rampa. O crawler continua sem nenhum código que abra o LinkedIn.

## Brave Search API e a F0

Decisão 21 (13/11/2026): a Brave entra **só na cota gratuita**. Nenhuma chamada paga sem aprovação do Felipe. Nenhum robô abre perfil do LinkedIn: da busca, o crawler usa só o título e o trecho que a API devolve.

### Obter a chave no plano gratuito

1. Com uma conta da Motim (não pessoal), entre no painel da Brave Search API (`api-dashboard.search.brave.com`, a partir de `brave.com/search/api`).
2. Assine **só o plano gratuito** da busca web. Se o cadastro pedir cartão, confira no painel se há cobrança por excedente e, se houver um limite de gasto, deixe em zero. Plano pago não se assina sem aprovação.
3. Em "API Keys", crie uma chave só para o crawler (nome sugerido: "motim-crawler"). A chave não é partilhada com outros usos.
4. Grave a chave em `MOTIM_BRAVE_TOKEN` no `.env`, fora do git e do vault. Ela vai só no cabeçalho `X-Subscription-Token`, nunca na URL, e não aparece em mensagem, log, relatório nem no banco. Se vazar, gire a chave no painel.
5. Confira no painel os limites da tabela abaixo e ajuste o `config/brave.toml` antes do primeiro `--apply`.

### Limites a conferir

Os padrões ficam no `config/brave.toml` e são provisórios:

| Item | Valor no config | Onde conferir |
|---|---|---|
| Resultados por página (`count_max`) | 20 | documentação da Brave (busca web) |
| Maior offset (`offset_max`, em páginas, a partir de 0) | 9 (até 10 páginas por consulta) | documentação da Brave |
| Cota do mês (`cota_mensal`) | 1000 chamadas, de propósito abaixo do plano | plano gratuito no painel |
| Intervalo entre requisições (`intervalo_minimo_segundos`) | 1 s | plano gratuito (requisições por segundo) |
| Sinal de fim | `query.more_results_available` | documentação; uma consulta sem resultado precisa vir com `web.results` vazio, senão o cliente a trata como resposta inválida |
| 429 de cota do plano | código de erro com "QUOTA" para a fonte sem repetir | conferir o código real de erro da Brave |
| `X-RateLimit-Remaining` | só anotado no relatório | conferir o formato e o que cada número conta |
| `result_filter=web` | enviado em toda chamada | documentação |

Contagem: cada requisição conta uma chamada na cota local, inclusive a nova tentativa depois de 429 ou 5xx, porque a Brave pode contá-la. A conta erra para o lado seguro.

### Como o cliente se comporta

- Só `urllib` (transporte comum em `http.py`), timeout explícito, redirecionamento não seguido.
- 429 respeita o `Retry-After` (acima de 60 s, desiste); sem ele, espera crescente. No máximo 3 tentativas; o 429 que não passa, ou o de cota do plano, para a fonte e deixa as consultas pendentes. 5xx e rede repetem; outro 4xx não.
- 401, 402 e 403 abortam a rodada, e o cliente se recusa a chamar de novo. Cinco falhas seguidas abrem o disjuntor.
- Paginação pelo `offset` até o sinal de fim ou o teto, nunca só porque veio menos que o pedido. Bater no teto com resultado sobrando marca a consulta como **saturada** (a contagem dela é piso, nunca volume). Página repetida encerra com motivo; página vazia com "há mais" é resposta inválida.
- Saída do adaptador: fonte, consulta, URL, título, trecho e data. Título e trecho passam por `html.unescape` e perdem as tags de destaque. URL que não é perfil `/in/` é descartada com motivo, e o host é conferido por sufixo exato (`linkedin.com.exemplo.net` cai).

### Registro de consultas (`config/consultas.toml`)

Versionado, sem nomes. Cada consulta tem id estável, texto, lista de afinidade, tier, `enabled` (com motivo quando desligada), `critica`, `fixa_por_estrategia`, o caso conhecido esperado (descrito por padrão, nunca por nome real) e `hipotese`. As consultas da lista `direito_usp` combinam "Direito" com "USP", "Universidade de São Paulo" ou "Largo São Francisco" e cargos de decisão nas duas formas de gênero, com `site:linkedin.com/in`; todas são hipótese até a F0 da Brave.

**Decisão 37 (17/11/2026):** a F0 no Sales Navigator mostrou que o recorte bruto é quase todo academia e advocacia, e as consultas passaram a mirar o decisor de mercado. As 16 ligadas viraram versões `-v2` com as exclusões `-escritório -advogados -tribunal -professor -professora -juiz -juíza -promotor -promotora` (a Brave aceita o `-` antes do termo; o cliente manda o texto como está, sem tratar operador), e as antigas ficaram desligadas com o motivo, porque consulta alterada é consulta nova. Entraram 6 consultas de termos de mercado: head, "C-level", VP, gerente, fundador e fundadora (o classificador de papel passou a reconhecer "C-level" como decisor). A exclusão de "universidade" ficou de fora de propósito: "Universidade de São Paulo" é o nome da escola e aparece na formação do próprio ex-aluno, e excluí-la cortaria a âncora. A exclusão só poupa a cota; quem tira esses grupos da fila de venda é o gate (ver [Contexto do vínculo](#contexto-do-vínculo-decisão-37)).

A carga recusa chave desconhecida, chave ausente, id repetido e texto repetido. Texto mudado com o mesmo id é recusado ao sincronizar com o banco: consulta alterada é consulta nova. Consulta que sai do arquivo fica desligada no banco, com motivo. Testes de espelho conferem que o cargo de cada consulta é reconhecido pelo classificador de papel e que a régua de escola e curso reconhece os termos dela.

### Como rodar a F0

```bash
python -m motim_crawler sondar                                   # simula: amostra, chamadas e cota, sem chamar
python -m motim_crawler sondar --consulta dusp-diretor --consulta largo-diretor   # simula só estas
python -m motim_crawler sondar --amostra 4 --teto-chamadas 20 --apply              # chama a Brave
python -m motim_crawler sondar --consulta largo-de-diretor --forcar --apply        # desligada, forçada
```

- Sem `--consulta`, entra a amostra do config (8), com as pendentes da rodada anterior primeiro, depois por tier. Desligada só roda nomeada **e** com `--forcar`, que fica gravado na rodada.
- Com `--apply`, cada consulta mede: resultados, perfis, escola e curso ligados (evidência forte) ou soltos (fraca), admissíveis (passariam no gate de entrada do banco), decisor ou ponte, já no banco, novos únicos (na primeira consulta que os trouxe), exclusivos ("deixa um de fora": só esta consulta trouxe), exterior, Brasil e sem localidade (pelo campo de localidade do trecho, listas em hipótese) e saturação.
- A sondagem não grava pessoa nem evidência. Ficam no banco a rodada (`rodadas`, etapa `sondagem`), a série (`rodada_consulta`), os números (`sondagem_consulta`) e o uso da cota (`cota_uso`). O relatório agregado, sem nomes, vai para `data/sondagens/sondagem-NNNNN.md`, com escrita atômica.
- Consulta que não coube na cota ou no teto fica pendente, nunca zero, e a sondagem seguinte começa por ela. Saída 5 quando a rodada fica parcial.
- A F0 deve rodar com as exclusões do HubSpot, o export do Gaba e as chaves de dedup carregados; sem eles, "novos únicos" sai inflado.

### A Brave na descoberta

Decisão 18: a descoberta roda todo dia, no ciclo. Com a fonte `brave_search` ligada e `MOTIM_BRAVE_TOKEN` no `.env`, a etapa `descoberta` monta o adaptador da Brave (`brave/descoberta.py`) com o mesmo cliente da sondagem:

- **Registro sincronizado** na largada da rodada com `--apply` (`registro.sincronizar_registro`, o mesmo da F0), antes de ler as consultas; a consulta pendente da rodada anterior (descoberta ou sondagem) vem primeiro.
- **Cota do mês no banco** (`cota_uso`), conferida antes de cada requisição. Cota esgotada, teto de chamadas da rodada (`--teto-chamadas`, 100 por padrão) ou disjuntor aberto deixam a consulta em curso e as restantes pendentes, pela mesma regra da sondagem (`cliente.motivo_da_parada`), e a rodada sai parcial (código 5).
- **Gate 1:** cada resultado passa por `regua.avaliar_item`; só entra no banco quem tem a âncora (escola e curso no título ou no trecho). Perfil com lápide é descartado com `lapide`.
- **Sem `--apply`, nenhuma chamada sai**, e o adaptador nem é montado: a simulação mostra as consultas, a cota do mês e as consultas do registro ainda fora do banco.
- **Ligada e sem a chave**, a etapa pula as consultas da Brave com o motivo (`MOTIM_BRAVE_TOKEN não definido`), sem erro fatal, e a rodada fica parcial; no ciclo, a guarda pula a etapa com o mesmo motivo. Chave presente e malformada é erro (código 1).

**Como ligar.** A fonte nasce desligada (migrações 0001 e 0006) e o Felipe a liga depois da F0, com a ficha de sondagem datada:

```bash
python -m motim_crawler fonte ligar brave_search             # simula: estado atual e o registro que sincronizaria
python -m motim_crawler fonte ligar brave_search --apply     # liga e leva o registro de consultas para o banco
python -m motim_crawler fonte desligar brave_search --motivo "motivo da pausa" --apply   # desliga de novo
```

O comando muda a linha da fonte na tabela `fontes` (o mesmo `enabled` que a descoberta e a guarda do ciclo já leem) e, ao ligar, sincroniza o registro, porque é dele que a guarda lê as consultas ativas. Desligar exige motivo, que fica gravado. Com a fonte desligada, `rodada --etapa descoberta --fonte brave_search` ainda roda à mão, como antes.

## Rodada diária agendada e alerta

Decisões de 14/11/2026: a descoberta roda todo dia na máquina do Felipe (Windows), pelo Agendador de Tarefas, com trava contra duas rodadas; o alerta de rodada parada ou de falha vai para o Slack da Motim, com menção ao Felipe, e o e-mail é a reserva; o alerta de "dias desde a última rodada ok" funciona mesmo quando a rodada nem começa, por um verificador independente; e nada abre janela de terminal na frente do Felipe. Os tetos, o prazo, a janela do alerta e os horários ficam no `config/agenda.toml`, com toda chave obrigatória.

### O ciclo (`ciclo`)

Roda as etapas do dia em ordem, cada uma atrás da sua guarda por pré-condição de dado:

| Etapa | Guarda | Hoje |
|---|---|---|
| `descoberta` | há consulta ativa no registro (a Brave nasce desligada: liga com `fonte ligar brave_search --apply`); com a Brave ligada, exige `MOTIM_BRAVE_TOKEN` | roda `rodada --etapa descoberta --apply`, que chama a Brave dentro do teto e da cota |
| `enriquecimento` | há pessoa candidata | roda `rodada --etapa enriquecimento --apply` (só regras: páginas desligadas, sem IA nem Apollo) |
| `repontuar` | nenhuma (com o banco vazio, termina ok com zero alterações) | roda `repontuar --apply` |
| `gate` | exclusões frescas do HubSpot: sem elas, a fila não é montada. Com `MOTIM_HUBSPOT_TOKEN`, sincroniza as exclusões antes de conferir | roda `rodada --etapa gate --apply` |
| `confirmacao` | o gate deste ciclo terminou ok | pulada, sem implementação: é a conferência supervisionada do Cowork |

- **Simula por padrão:** avalia as guardas lendo o banco e mostra o que rodaria, sem gravar e sem abrir processo. Com `--apply`, roda.
- **A sondagem da F0 fica fora do ciclo.** O `sondar` é manual, e a etapa `sondagem` (migração 0006) não está em `ETAPAS_CICLO`. O ciclo só lê e grava as linhas de `rodadas` das próprias etapas (filtra por `etapa`), então uma sondagem no mesmo banco não muda a decisão dele. O verificador olha todas as etapas: uma sondagem `ok` conta como sinal de vida, e uma `abortada` ou `interrompida` depois da última ok gera alerta, como a importação e o Cowork.
- **Cada etapa deixa uma linha em `rodadas`**, inclusive a pulada e a que não rodou. A etapa implementada grava a própria rodada; a linha que o ciclo grava leva `escopo = 'ciclo'`, o motivo em `erro` e a situação em `parametros`. Pulada (pela guarda ou por falta de implementação) e "não rodou" ficam `parcial`, **nunca `ok`**. As etapas do ciclo são as do vocabulário da tabela, então não houve migração.
- **Marca do ciclo:** o filho recebe o id do ciclo na variável `MOTIM_CICLO` e grava `"ciclo": <id>` nos `parametros` da própria rodada, como as linhas que o ciclo grava. É por essa marca que o verificador separa a rodada do ciclo da manual. Não houve migração: a marca vai no campo `parametros`, que já existia.
- **Teto de tempo:** a etapa implementada roda num processo filho, com teto por etapa e teto total do ciclo. Passou do teto, o filho é morto e a linha dele vira `interrompida`, com o motivo.
- **Falha para o ciclo:** código diferente de 0 e de 5, código negativo, morte por sinal e teto estourado são falha. As etapas seguintes ficam gravadas como "não rodou" e o ciclo sai com 1 (5 se alguma etapa terminou parcial, 0 se tudo o que rodou terminou ok). Etapa que termina com 0 sem gravar a rodada também é falha.
- **Ctrl+C** grava a etapa em curso como `interrompida` e sai com 130.
- **Trava:** o ciclo segura `<banco>.ciclo.lock` do começo ao fim (um segundo ciclo sai com 4) e pega a trava do banco só por instantes, para gravar; ela fica livre para o filho.

### O verificador (`saude verificar`)

Agendado à parte, como uma segunda tarefa, para alertar mesmo quando o ciclo nem começa. Só lê o banco e alerta quando:

- a última rodada `ok` aberta pelo ciclo agendado (pelo `terminada_em`) passou do prazo, 36 horas por padrão; qualquer outro status não conta como sinal de vida;
- não há nenhuma rodada `ok` do ciclo;
- alguma rodada, do ciclo ou manual, terminou `abortada` ou `interrompida` depois da última ok do ciclo (a falha não fica escondida por uma etapa pulada, por uma ok anterior do mesmo ciclo nem por uma rodada manual ok);
- há rodada `em_andamento`, do ciclo ou manual, há mais que o teto (6 horas por padrão, maior que o teto total do ciclo);
- o banco não abre.

**Só o ciclo é sinal de vida.** Rodada manual (sondagem da Brave, importação, Cowork, `rodada` ou `repontuar` avulsos) continua gravada em `rodadas` como sempre, mas não leva a marca do ciclo e não reinicia o prazo: senão um comando avulso esconderia um agendador parado. Na troca de versão, as rodadas ok de ciclos antigos não têm a marca, então o verificador pode alertar "nenhum ciclo ok" até o primeiro ciclo depois da atualização.

Tem limite de tempo próprio (120 s, somando leitura e envio), que corta as tentativas de envio. Com o `config/agenda.toml` quebrado, usa os valores de reserva e avisa disso no alerta. Sem `--apply`, só mostra o diagnóstico. Com `--apply` e sem nenhum canal configurado, sai com 1 mesmo saudável: um verificador que não consegue alertar tem de aparecer já.

### O alerta

- **Slack:** webhook de entrada (`MOTIM_SLACK_WEBHOOK`, só `https://hooks.slack.com/`), com menção pelo ID de membro (`MOTIM_SLACK_MENCAO`). Só conta como entregue com HTTP 200 e corpo `ok`.
- **E-mail de reserva:** `smtplib`, com `starttls` por padrão. Só conta como entregue sem destinatário recusado.
- **Nunca em silêncio:** falha no Slack tenta o e-mail; falha nos dois fica gravada em `data/alerta-estado.json` (as 50 mais novas) e o comando sai com 1.
- **Sem repetição:** o mesmo alerta não sai de novo dentro de 12 horas (`janela_repeticao_horas`). Uma falha nova (outra rodada) sai na hora. O estado fica em `data/alerta-estado.json`, escrito de forma atômica; ilegível, recomeça (repetir é melhor que calar).
- **Conteúdo:** só contagens, etapa, status, motivo e data. O texto livre da coluna `erro`, que pode trazer dado de pessoa, não vai na mensagem; a URL do webhook e a senha nunca aparecem em mensagem nem em log.

### Criar o webhook no Slack

1. Em `api.slack.com/apps`, com a conta da Motim: Create New App, From scratch. Nome sugerido: "Motim alertas"; workspace: o da Motim. Se o workspace exigir aprovação de app, um admin aprova.
2. No app, Incoming Webhooks: ligue "Activate Incoming Webhooks" e clique em "Add New Webhook to Workspace". Escolha o canal do alerta (um canal de operação, que o Felipe acompanhe) e autorize.
3. Copie a URL (`https://hooks.slack.com/services/...`) para `MOTIM_SLACK_WEBHOOK` no `.env`. Ela é segredo: quem tem a URL posta no canal. Se vazar, apague o webhook no app e crie outro.
4. O ID do Felipe: no Slack, abra o perfil dele, menu de três pontos, "Copiar ID de membro" (formato `U0123ABCD`). Grave em `MOTIM_SLACK_MENCAO`.
5. E-mail de reserva: preencha `MOTIM_SMTP_SERVIDOR`, `MOTIM_ALERTA_REMETENTE` e `MOTIM_ALERTA_DESTINATARIO` (e, se o servidor pedir, `MOTIM_SMTP_USUARIO` e `MOTIM_SMTP_SENHA`; no Google Workspace, uma senha de app).

### Variáveis de ambiente do alerta

| Variável | Para quê | Obrigatória |
|---|---|---|
| `MOTIM_SLACK_WEBHOOK` | URL do webhook de entrada (segredo) | para o Slack |
| `MOTIM_SLACK_MENCAO` | ID de membro do Felipe | não; sem ela, o alerta sai sem menção e o comando avisa |
| `MOTIM_SMTP_SERVIDOR` | servidor SMTP | para o e-mail |
| `MOTIM_SMTP_PORTA` | porta; padrão 587 (`starttls`), 465 (`ssl`) ou 25 (`nenhuma`) | não |
| `MOTIM_SMTP_SEGURANCA` | `starttls` (padrão), `ssl` ou `nenhuma` (só sem senha) | não |
| `MOTIM_SMTP_USUARIO` e `MOTIM_SMTP_SENHA` | login no SMTP (a senha é segredo); vão juntos | se o servidor pedir |
| `MOTIM_ALERTA_REMETENTE` e `MOTIM_ALERTA_DESTINATARIO` | endereços do e-mail | para o e-mail |

Valor malformado desliga o canal com aviso, sem mostrar o valor.

### Instalar as duas tarefas no Windows

1. Com o ambiente virtual criado e o `.env` preenchido, na raiz do repositório:

   ```
   .venv\Scripts\python -m motim_crawler agenda instalar           # mostra o que escreveria
   .venv\Scripts\python -m motim_crawler agenda instalar --apply   # escreve em data\agenda\
   ```

   O comando só escreve três arquivos, sem executar nenhum: `motim_lancador.pyw` (o lançador), `motim-ciclo.xml` (o ciclo, todo dia às 06:47) e `motim-saude.xml` (o verificador, às 07:43 e a cada 6 horas). Ele usa o `pythonw.exe` do ambiente virtual atual (ou `--pythonw`) e recusa o `python.exe`, que abre janela.
2. Confira o canal do alerta antes de agendar: `.venv\Scripts\pythonw.exe data\agenda\motim_lancador.pyw teste` manda uma mensagem de teste, com o `.env` lido pelo lançador; o resultado fica em `data\logs\motim-teste-AAAA-MM.log`.
3. Registre as duas tarefas, num Prompt de Comando aberto por você (o `agenda instalar --apply` imprime os caminhos certos):

   ```
   schtasks /Create /TN "Motim\Ciclo diario" /XML "C:\...\motim-saas\data\agenda\motim-ciclo.xml"
   schtasks /Create /TN "Motim\Verificador" /XML "C:\...\motim-saas\data\agenda\motim-saude.xml"
   ```

   Alternativa sem linha de comando: no Agendador de Tarefas, Ação, Importar tarefa, um XML de cada vez.
4. Para testar na hora: `schtasks /Run /TN "Motim\Verificador"` e `schtasks /Query /TN "Motim\Verificador" /V /FO LIST` (o "Último resultado" é o código de saída da tabela acima). A saída de cada execução vai para `data\logs\motim-<tarefa>-AAAA-MM.log`.

Como ficam as tarefas e o lançador:

- A tarefa chama o `pythonw.exe` do ambiente virtual, que não tem console, e o lançador abre o comando com `CREATE_NO_WINDOW`. Nada de `powershell`, `-WindowStyle Hidden` ou arquivo `.cmd`: nenhuma janela abre na frente de quem usa a máquina.
- Roda com o usuário logado, sem senha guardada e sem privilégio elevado. Máquina desligada na hora: roda assim que der (`StartWhenAvailable`). Nunca duas instâncias da mesma tarefa (`IgnoreNew`).
- O lançador lê o `.env` do repositório (o que já está no ambiente vence), não atualiza o código nem baixa nada: roda o que está no disco. Depois de atualizar o repositório, rode `agenda instalar --apply` de novo só se o caminho, os tetos ou os horários mudaram.
- Três tetos em camadas: o código se corta pelo `config/agenda.toml`, o lançador mata o processo 15 minutos depois (1 minuto no verificador) e o Agendador encerra a tarefa 30 minutos depois (5 no verificador).
- Para tirar: `schtasks /Delete /TN "Motim\Ciclo diario"` e `schtasks /Delete /TN "Motim\Verificador"`.

## Enriquecimento

Etapa 2 do pipeline (passo 3 das fases da proposta): move pessoas de `candidato` para `em_analise`. O único descarte é o de quem tem só pós. Decisões que ela segue: só graduação (4), exterior como rótulo (5), IA só no ambíguo (6), GET simples fora do LinkedIn (11) e zero crédito no Apollo (14), de 13/11/2026; e a sexta rodada, de 15/11/2026: IA pela API paga da Anthropic (25), só pós descartado com motivo e lápide (26), páginas fora do LinkedIn desligadas até a F0 (27) e User-Agent com a página da Motim (28). Roda no ciclo diário, atrás da guarda "há pessoa candidata", e a rodada leva a marca do ciclo.

**Ordem, do barato ao caro.**

1. Exclusão (pessoa ou empresa, pela chave canônica) e lápide são conferidas na entrada. Quem tem uma delas não abre página, não vai à IA nem ao Apollo; as regras sobre o que já está guardado rodam igual.
2. Página fora do LinkedIn (`paginas/`), só para as URLs que já estão nas evidências, só com a busca ligada em `config/paginas.toml` e a fonte `pagina_web` ligada ou nomeada em `--fonte`. Hoje desligada (decisão 27).
3. Regras sobre todos os trechos guardados e os blocos das páginas.
4. IA só no ambíguo, e só se a regra não achou a graduação.
5. Setor e porte pelo Apollo sem crédito, com a fonte `apollo` ligada ou nomeada, e nunca para quem vai ser descartado.

**Regras (`formacao.py`, `pais.py`, `papel.py`).**

- O trecho é cortado em cláusulas (separadores, fins de frase e cada novo termo de nível). Escola e curso só se ligam dentro de uma cláusula: "Direito pela PUC-SP · MBA pela FEA-USP" não vira âncora, nem "Bacharel em Direito pela PUC e Mestre em Direito pela USP".
- Escola, curso, unidade e ano só valem com o termo literal no trecho, gravado junto (CHECK no banco). Papel sai do cargo e época (a década) do ano: são os deriváveis.
- Nível por regra: o termo mais específico da cláusula decide (LL.M., doutorado, mestrado, pós, graduação); sem termo, graduação presumida, sem termo gravado. "Mestre em Direito pela USP" não prova graduação. Pós, mestrado, doutorado e LL.M. ficam em `formacoes` com `qualifica = 0` e motivo `so_pos`, e nunca viram evidência de escola e curso (que contaria no gate).
- A USP como empregadora ("Professor Titular da Faculdade de Direito da USP") não prova formação. "Ribeirão Preto" sozinho não é unidade.
- País em ISO de duas letras, só da localidade declarada ("Localidade:", "Location:", "baseado em" ou o segmento "Cidade, Estado, País"), lida do fim para o começo. "Universidade de São Paulo" não é cidade. Países em conflito ficam não cobertos.
- Cada campo tem três estados: sem linha em `campos_enriquecimento` é nunca avaliado; `nao_coberto` é avaliado sem resposta, com motivo; `erro` é falha de fonte ou de IA, com motivo.

**Critério de saída.** `CRITERIO_EM_ANALISE` (em `enriquecimento.py`): a graduação em Direito na USP provada por cláusula literal, pela regra ou pela IA conferida (escola `usp`, curso `direito`, nível `graduacao`). Hipótese, a revisar depois da F0. Abaixo dele, a pessoa continua `candidato` e soma uma tentativa; no teto (`TETO_TENTATIVAS_ENRIQUECIMENTO`, 3) vai para `a_confirmar` com `falta_curso` (`MOTIVO_NO_TETO`), um motivo transitório que já existia. Erro de fonte ou de IA, bloqueio da fonte e resposta truncada não somam tentativa. Quem dependia de página ou IA e não coube no teto de chamadas fica pendente, sem gravar nada.

**Só pós (decisão 26).** Quem tem pós, mestrado, doutorado ou LL.M. na Faculdade de Direito da USP provada (cláusula com o par ligado, ou conferida da IA) e nenhuma graduação é **descartado** com `so_pos`: não é estacionado nem segue adiante, e não gasta tentativa (desfecho `descartado_so_pos`, contado em `descartes_por_motivo`). Na mesma transação fica a **lápide** de cada identificador da pessoa, com o motivo `so_pos` (a lápide que já existia fica como está), para ela não ser redescoberta. O descarte é irreversível, então só acontece sem dúvida pendente (`so_pos_provada`): cláusula ambígua sem resposta válida da IA (inclusive sem IA), escola e curso em cláusulas diferentes, pós com escola e curso soltos, erro de fonte ou de IA e o teto de chamadas deixam a pessoa como `candidato`. Sem `MOTIM_LAPIDE_SEGREDO`, a lápide não se calcula: o descarte espera e a pessoa conta como erro. Pessoa sem identificador é descartada sem lápide, e isso fica contado (`so_pos_sem_chave_para_lapide`). A simulação mostra quantos seriam descartados.

**Página fora do LinkedIn (`paginas/`).**

- Nunca LinkedIn: o host é conferido com sufixo exato antes de qualquer pedido.
- O robots.txt de cada host é lido antes, com `urllib.robotparser`, e obedecido para o `MotimNews`; ilegível conta como proibido. O `Crawl-delay` dele vira o intervalo do host.
- Sem navegador, sem fallback e sem seguir redirecionamento. Para no primeiro 403 ou 429 (e na página de bloqueio com 200) e desliga a fonte na rodada. Redirecionamento para outro domínio ou para a raiz é inconclusivo; 404 é "cargo a reverificar".
- User-Agent `MotimNews/<versão> (+<url_sobre>; crawler de pesquisa da Motim; respeita robots.txt)`, com a URL da página da Motim que explica o crawler e como pedir para sair, sem e-mail pessoal (decisão 28). O cliente não nasce sem uma URL https. Timeout de 10 s, teto de 50 páginas e 20 MB por rodada, 1 MB por página, 3 páginas por host.
- O JSON-LD `Person` (`alumniOf`, `jobTitle`, `worksFor`) sai antes de limpar o HTML e só vale sem redirecionamento e com o nome da pessoa. No texto, escola e curso só valem no bloco do nome (a seção do título com o nome, ou o parágrafo).
- A evidência é o trecho literal, com URL, domínio e data, da fonte `pagina_web` (força fraca, desligada até a precisão ser medida). Página já lida não é pedida de novo.

**Configuração das páginas (`config/paginas.toml`, decisões 27 e 28).** Lida por `paginas/config.py`; o caminho vem de `--config-paginas`, de `MOTIM_PAGINAS_CONFIG` ou do arquivo versionado. Toda chave é obrigatória e chave desconhecida é erro.

| Chave | Hoje | O que faz |
|---|---|---|
| `[busca] ligada` | `false` | Desligada até a F0 mostrar que o trecho da busca não basta para provar a formação. Desligada, a CLI nem cria o cliente: nenhuma página é pedida, nem com `--fonte pagina_web` (a CLI avisa), e a etapa roda com o resto. A rodada leva `"paginas": "desligada_na_configuracao"` nos parâmetros e no resultado. |
| `[user_agent] url_sobre` | `"a definir"` | A URL https da página do site da Motim sobre o crawler, que vai no User-Agent. A página ainda não existe: enquanto o valor for "a definir", ligar a busca é recusado (saída 1). |

Para ligar depois da F0: publicar a página da Motim, trocar `url_sobre` pela URL dela, pôr `ligada = true` e, até a precisão ser medida, rodar com `--fonte pagina_web`.

**IA (`ia.py`).** O provedor é Claude pela API paga da Anthropic (decisão 25), que pelos termos comerciais não treina com o dado enviado. `ClienteAnthropic` cumpre o protocolo `ClienteIA` e chama a Messages API; a chave vem de `MOTIM_ANTHROPIC_TOKEN` e vai só no cabeçalho `x-api-key`, nunca em log, resposta gravada ou parâmetro da rodada. Os testes usam um transporte falso (`tests/anthropic_falso.py`) e a fixture barra o urllib.

- **A CLI monta o cliente** na etapa `enriquecimento` quando `MOTIM_ANTHROPIC_TOKEN` está definido, com o modelo de `config/ia.toml`. Montar não chama nada: a simulação (sem `--apply`) nunca chama a IA, e um teste confere que nenhuma requisição sai. Com `--apply`, a IA só entra no caso ambíguo e dentro do teto de chamadas da rodada (`--teto-chamadas`, 100 por padrão), o mesmo das páginas e do Apollo; quem não coube fica pendente.
- **Sem a chave**, a etapa segue sem IA e sem erro: o caso ambíguo fica como antes (`ambíguo, sem IA disponível`), a CLI avisa e a rodada grava `"ia": "sem_chave"` nos parâmetros e no resultado. Chave presente e mal formada é erro de configuração (saída 1), sem rodada.
- **O modelo vem de `config/ia.toml`** (lido por `ia_config.py`; o caminho vem de `--config-ia`, de `MOTIM_IA_CONFIG` ou do arquivo versionado; toda chave é obrigatória e chave desconhecida é erro). Hoje `nome = "claude-haiku-5-5"`, o mais barato da tabela de 11/2026, com esforço baixo, e `selo = "hipótese"`: se ele dá conta é medido pela fração de inválidas e de invenções e pelos tokens de cada rodada. O resultado da rodada leva `ia_modelo` e `ia_modelo_selo`.

- Desfechos do transporte: 429, 408, 409, 5xx e falha de rede são transitórios (não gastam tentativa); 400, 401, 403 e 404 são erro de conta (a rodada para); `stop_reason` `max_tokens` é truncada; a recusa do modelo vira inválida pela regra.
- Custo por rodada: os tokens de entrada e de saída que a API informa vão para `respostas_ia`, e o total, com o modelo, para o resultado da rodada (`ia_modelo`, `ia_tokens_entrada`, `ia_tokens_saida`).
- Vai à IA só a cláusula com escola e curso soltos (sem o par ligado), de fonte com `ia_permitida`, sem cara de injeção de prompt ("ignore as instruções"), no máximo duas por pessoa.
- Máscara em duas camadas antes de sair: e-mail, CPF, número da OAB (até 6 dígitos) e telefone; depois o nome conhecido, cada termo, sem acento e as iniciais. Lugares como "São Paulo" ficam, para a escola sobreviver.
- O pedido tem só as instruções e o trecho cercado por delimitadores, com o de fechamento neutralizado dentro do texto. Nunca a consulta de origem, a URL ou o nome.
- A resposta é um JSON com chaves exatas e valores de enumeração fechada. A regra confere o termo citado no trecho, no vocabulário do valor e, para escola e curso, na mesma cláusula; sem isso, o campo fica não coberto e conta como invenção.
- A resposta crua vai para `respostas_ia` antes de qualquer campo derivado. Desfechos: válida, inválida (gasta tentativa), transitório e truncada (não gastam), erro de conta (aborta a rodada).
- A fração de pessoas que foi à IA fica no resultado da rodada (`fracao_ia`), com as invenções e as cláusulas com cara de injeção.

**Apollo (`apollo.py`).** Só a interface da busca de empresas, que não gasta crédito, e um falso nos testes. A empresa só vale com a chave canônica igual à da pessoa; nunca a mais parecida. Um teste garante que nenhum método de revelar e-mail ou de enriquecer pessoa existe.

## Warm leads: a segunda lista

Decisão 35 (décima rodada, 17/11/2026): as empresas dos warm leads do LinkedIn Ads (o guia é a nota "Warm leads - guia dos dados do Sales Navigator" no vault) entram como a lista `warm_leads`, ao lado da `direito_usp`. É uma lista **guiada pela empresa**, não pela formação, e a empresa passa a ser entidade de primeira classe no banco.

**A empresa (`empresas.py`, migração 0010).** Uma linha por empresa em `empresas`, com chave estável: a página da empresa no LinkedIn (`/company/`), senão o domínio, senão o nome normalizado (chave fraca, marcada). Guarda a origem e as listas a que pertence (`empresa_lista`, com o rótulo e a prioridade que valem). Os dados de cada levantamento (prioridade, situação no funil, sinais, gatilhos, cargos dos decisores sem nome, caminho de apresentação, fundador ou CEO, por onde entrar) ficam em `dados_empresa`, com a fonte, o arquivo, a linha e a data: um levantamento novo é uma linha nova, e o anterior fica. A pessoa se liga à empresa por vínculo (`vinculos`: cargo, a empresa como a fonte escreveu, desde quando e fonte); vínculo de outra empresa fecha quando o cargo muda (o histórico de cargos completo é o passo 6).

**O importador (`importar warm-leads`).** Lê os CSVs do guia (35 colunas, `;`, UTF-8 com BOM), só no nível da empresa; os arquivos ficam em `data/`, fora do git, e o caminho vem pela linha de comando. Simula por padrão, numa cópia do banco em memória; `--apply` grava, tudo ou nada. Os arquivos passados juntos são a base inteira da lista: recarregar é idempotente (o mesmo conteúdo não vira linha nova), e a empresa que some da carga não é apagada, só ganha `ausente_desde` e sai das filas. Cabeçalho diferente, prioridade fora de P1 a P3, número ilegível ou rótulo em caixa alta desconhecido recusam a carga inteira; carga menor que o piso ou que 80% da anterior é indisponível (`[warm_leads]` no `config/importadores.toml`). Nenhuma pessoa é criada aqui.

| Rótulo em `por_onde_entrar` | Tratamento |
|---|---|
| sem rótulo | fila de venda |
| `EX-CLIENTE:` | fila de venda, marcado como reativação |
| `POSSÍVEL PARCEIRA:` | fila de parceria, separada da de venda |
| `A CONFIRMAR:` | entra e espera a conferência antes de qualquer fila (`empresa_a_confirmar`, pendente) |
| `CLIENTE ATIVO:` e `GRUPO CLIENTE:` | entram marcados e ficam fora da fila (como `cliente`) |
| `FORA DA LISTA:` | guardada e marcada, fora de qualquer fila |

As exclusões do HubSpot valem por cima: empresa excluída (pelo nome ou pela chave canônica) não entra em fila nem em levantamento, e a pessoa dela é vetada como sempre.

**O gate da lista (`fila._elegivel_por_empresa`).** A mesma função de sempre, `elegivel_para_abordar`, com outra âncora: estar numa empresa-alvo da lista (vínculo aberto e a empresa atual da pessoa igual à do vínculo, pela chave canônica) com cargo de decisor ou de ponte pela régua do guia (`papel.classificar_papel_por_area`):

- decisor: gerente, head, diretor, C-level, VP ou coordenador de marketing, comunicação, PR ou marca (o coordenador conta sempre);
- CEO, fundador, sócio, proprietário ou diretor-geral: decisor só quando a empresa não tem marketing acima de analista; com marketing, é ponte;
- não contam: cargo da área sem nível ("Marketing", "Content Lead", "Marketing Leader", "Líder"), analista, especialista e assessor (`abaixo_nivel_decisao`); retail media e parcerias valem como outra área, e a liderança de outra área é ponte.

Fora da empresa-alvo é `fora_da_empresa_alvo`; quem já foi confirmado e saiu da empresa, ou mudou para um cargo fora da régua, vai para `pausado`, como na Direito USP. O rótulo da empresa tira da fila de venda sem pausar (`empresa_parceira`, `empresa_fora_da_lista`; categoria nova `empresa`, que estaciona e é `fora_do_recorte` na terceira camada). Curso e unidade não valem nesta lista. **A regra da Direito USP não muda**: ela continua em `fila._elegivel_por_formacao`, e um teste prova, numa grade de combinações, que os campos dos warm leads não mudam a elegibilidade dela; o classificador geral (`classificar_papel`) também não mudou.

**O dia do Cowork (`dia_cowork.py`).** A `direito_usp` vem primeiro nos 10 perfis do dia; a `warm_leads` só usa as vagas que sobrarem: primeiro as reconfirmações de quem já foi achado (dentro do que sobrou do teto de 3 reconfirmações), depois o levantamento das empresas sem pessoa. O teto de 2 por empresa vale para as duas listas juntas. Dentro dos warm leads, a ordem é a prioridade (P1, P2, P3), depois os sinais (viu o perfil do CEO, histórico na caixa, gatilho, decisor ativo) e depois o grau do decisor; a mesma ordem vale para a leva.

**O levantamento.** Para cada empresa da fila de venda sem pessoa achada, o Cowork recebe uma tarefa: achar no Sales Navigator, pela empresa e pelo cargo, o decisor (vaga 1) e a ponte (vaga 2). Cada vaga é um perfil do dia. O arquivo traz a empresa, a prioridade, os cargos dos decisores, o caminho de apresentação e o fundador ou CEO, e o Cowork preenche `url_perfil`, `nome`, `cargo_atual`, `empresa_atual`, `no_cargo_desde` (AAAA-MM ou MM/AAAA, opcional) e `resultado` (`achado` ou `não achado`). Na volta, a importação, tudo ou nada:

- cria a pessoa (ou acha a que já existe) pela chave forte do perfil (`/in/`), com evidências do Cowork de cargo e empresa, o vínculo com a empresa e a linha na lista `warm_leads`; perfil com lápide é ignorado;
- confirma pela conferência do próprio Cowork (ele viu o perfil na empresa, com o cargo), salvo veto, cargo fora da régua ou rótulo da empresa, que seguem a regra da lista; quem já está noutra lista sem confirmação fica `qualificado`, para não pular a confirmação da formação;
- fecha a tarefa como `concluido` ou `sem_resultado`; a empresa sem resultado só volta ao levantamento depois de 90 dias (`DIAS_ENTRE_LEVANTAMENTOS`, provisório).

**A fila de parceria.** São as empresas com `POSSÍVEL PARCEIRA:`, na mesma ordem dos warm leads (`empresas.fila_de_parceria`, `empresas fila --fila parceria`). Ela fica no nível da empresa: não gera levantamento, não ocupa vaga do Cowork nem vaga de venda, e quem trabalha a parceria parte do caminho de apresentação do levantamento. Uma pessoa já achada numa empresa que vira parceira sai da fila de venda (`empresa_parceira`).

**Status.** `status` mostra, por lista, as pessoas por status, a terceira camada, a fila e a leva, e a visão por empresa: empresas no banco, por lista, por rótulo, por prioridade e por fila, com e sem pessoa achada, ausentes da última carga e levantamentos em aberto. Só contagens.

## Gate e fila

Passo 4 da proposta (decisão 30: antes da fusão de pessoas e do histórico de cargos). Decisões que ele segue, de 13/11/2026: campos mínimos (15), teto de 2 por empresa (7), Brasil primeiro (5), janela de reabordagem de 180 dias (9), 3 mais 7 perfis por dia (10) e "na dúvida, o reversível".

**A etapa `gate` (`gate.py`).** Uma rodada como as outras: simula por padrão, grava com `--apply`, roda no ciclo depois da sincronização das exclusões e leva a marca do ciclo. A decisão é sempre a de `fila.elegivel_para_abordar`: o status pela `status_a_gravar` e a terceira camada pela `situacao_na_fila`.

| Status na lista | O que o gate faz |
|---|---|
| `candidato` | nada: é do enriquecimento |
| `em_analise`, `qualificado`, `a_confirmar`, `estacionado` | reavalia: `qualificado` (passou em tudo, falta a conferência), `a_confirmar` (falta campo mínimo), `estacionado` (veto, cargo fora do recorte, negociação aberta) ou `descartado` (só a âncora). Quando o motivo some (a exclusão saiu do HubSpot, o cargo mudou), a pessoa volta |
| `a_confirmar` ou `estacionado` com motivo inconclusivo | nada: só evidência nova, pela conferência, tira a pessoa dali |
| `confirmado` | fim da linha; só a reconfirmação de cargo: cargo conferido há mais de 60 dias vai para `a_confirmar` com `cargo_desatualizado`, que põe a pessoa na lista de reconfirmação do Cowork; posição nova fora do perfil vai para `pausado` |
| `descartado`, `pausado` | nada no status; a terceira camada mostra `vetada` ou `pausada` com o motivo. O `pausado` volta pela lista de reconfirmação do Cowork, depois do prazo (ver [A lista do dia](#a-lista-do-dia)) |

- **Sem exclusões frescas do HubSpot, a rodada é abortada** antes de olhar qualquer pessoa (a validade é a do `config/hubspot.toml`). Pessoa a pessoa, cada uma na própria transação; falha numa pessoa conta como erro e a rodada fica parcial.
- **Campos mínimos** (decisão 15): curso (a graduação provada; depois que o enriquecimento avaliou a pessoa, o trecho da busca sozinho não basta, vale a formação que qualifica ou a conferência do Cowork), unidade (a do banco ou o Largo provado no trecho; Ribeirão Preto só pela conferência), empresa atual (`falta_empresa`, novo; "Confidencial" e "Autônomo" contam como sem empresa) e cargo atual (papel classificável; validade de 60 dias para quem já foi confirmado, porque antes disso quem confere o cargo é a própria confirmação).
- **A âncora descarta mesmo atrás de um veto:** o decisivo da fila segue a ordem fixa, mas o status da lista é o da âncora.
- **O resultado da rodada** traz as mudanças de status (`status_<de>_para_<para>`), a contagem por situação, as saídas da fila por motivo, a contagem por motivo de contexto do vínculo (`contexto_escritorio_advocacia`, `contexto_academia`, `contexto_setor_publico`, decisivo ou não, e `contexto_escritorio_alvo_de_venda`, os escritórios que ficaram na regra normal) e o tamanho da fila e da leva depois do gate. `status` mostra a terceira camada da última rodada e, para a Direito USP, a contagem por motivo de contexto do vínculo.

**A terceira camada (`elegibilidade_lista`).** Uma linha por pessoa e lista, com a situação, o motivo decisivo e todos os que dispararam, na ordem fixa. CHECK no banco, conferido contra `motivos.situacao_aceita` por teste de contrato; as mudanças ficam em `transicoes_elegibilidade`, por gatilho.

| Situação | Motivo |
|---|---|
| `elegivel` | nenhum: está na fila |
| `aguarda_confirmacao` | nenhum: passou em tudo, falta a conferência humana |
| `pendente` | transitório ou inconclusivo (falta campo mínimo, cargo vencido, conferência inconclusiva) |
| `vetada` | exclusão, veto permanente, negociação aberta ou âncora contrariada |
| `fora_do_recorte` | cargo atual: contexto do vínculo (escritório, academia, setor público) ou abaixo do nível de decisão |
| `pausada` | posição nova fora do perfil |
| `ja_abordada` | abordada nos últimos 180 dias, em qualquer lista |

### Contexto do vínculo (decisão 37)

Só na fila de venda da Direito USP. `contexto.classificar_contexto(cargo, empresa)` diz se o vínculo atual é de escritório de advocacia, academia, Judiciário e setor público, ou mercado, por fronteira de palavra sobre o texto normalizado e sem o trecho "ex-". A empresa decide primeiro, porque é o vínculo, e depois o cargo, sempre na ordem setor público, escritório, academia (a "Advocacia-Geral da União" é setor público).

| Contexto | Pela empresa | Pelo cargo |
|---|---|---|
| Setor público | tribunal, Ministério Público, Defensoria, procuradoria, prefeitura, secretaria, ministério, governo, OAB e as siglas (TJ e TJSP, TRF3, TRT2, STJ, STF, MPF, AGU, PGFN, TCE-SP...) | juiz, desembargador, promotor, procurador, defensor público, servidor, as instituições e as siglas; "secretaria" e "governo" não contam no cargo |
| Escritório de advocacia | advogados, advocacia, sociedade de advogados, Advogados Associados, law firm | o cargo que nomeia o escritório ("Sócio do X Advogados", "advocacia", "advogada autônoma"); o cargo de advogado, sócio ou associate conta quando a empresa é escritório |
| Academia | universidade, faculdade, centro universitário, law school, quando o cargo não é de decisão nem de ponte ou é acadêmico (o último campo do título às vezes é a escola, não o empregador) | professor, docente, pesquisador, reitor, para quem não tem papel de decisão nem de ponte (o CEO que dá aula fica) |

Falsos positivos cobertos por teste: "Diretor Jurídico", "Head of Legal" e "Advogado interno" de empresa, "Procurement", "Secretária Executiva", "Relações com Governo", "Gerente do escritório regional", "OAB/SP 123" no cargo, associação "dos Advogados" e "Diretor Financeiro" com a USP no lugar da empresa.

**Efeito no gate** (`fila._vetos_de_cargo`, que antes lia as marcas do pré-filtro e as funções do papel):

- **Escritório de advocacia:** a pessoa fica na lista com papel de ponte (`fila.papel_na_lista`), estacionada com `escritorio_advocacia`. A exceção é o escritório que já é alvo de venda nos warm leads (`empresas.empresa_alvo_de_venda`: empresa da lista `warm_leads` na fila de venda, sem rótulo ou ex-cliente, presente na última carga, pela chave canônica); aí vale a regra normal.
- **Academia, Judiciário e setor público:** estacionada com `academia` ou `setor_publico`, fora de qualquer fila de venda, sem exceção.
- Os três motivos já estavam no vocabulário fechado, na categoria de cargo atual: estacionam, reversível, e a pessoa volta quando o vínculo muda. Não houve migração. A âncora não muda e ninguém é descartado por isso; quem já foi confirmado e muda para um desses contextos vai para `pausado`, como em qualquer posição nova fora do perfil.

**A leva e a lista do dia** usam a mesma ordem (`fila.chave_de_ordem`: Brasil, sem país, exterior; depois a nota e o id). A leva (`montar_leva`) aplica um decisor e uma ponte por empresa, contando os abordados na janela; a lista diária do Cowork (`montar_lista_do_dia`) leva 10 perfis, as 3 reconfirmações primeiro, e no máximo 2 pessoas da mesma empresa no dia (ver [Conferência pelo Cowork](#conferência-pelo-cowork)).

## S10: captação de investimento e M&A (`src/motim_crawler/s10/`)

O S10 é um sinal do motor de sinais do cockpit de pré-vendas: toda rodada de investimento, oferta, dívida e operação de M&A anunciada, de qualquer empresa. O desenho, a regra de classificação e as decisões estão no vault ("Motor de sinais - captação do S10" e "Motor de sinais - contrato entre os chats do S01 e do S10").

Este pacote é a camada de captura, e por enquanto só simula:

```
python -m motim_crawler.s10 simular --dias 30 --saida saida_s10
```

- Lê os feeds públicos dos portais, a busca do Google News em RSS e os documentos da CVM (IPE), todos listados em `config/s10.toml`. Guarda de cada matéria só o título, o resumo do feed, o link e **a data de publicação da própria matéria**.
- Classifica cada matéria (`regra.py`): operação, boato, fora do tema ou sem trecho; e, na operação, o subtipo dito ou inferido pelo valor.
- Junta as matérias da mesma operação (`dedup.py`): chave por família, empresa e mês da primeira matéria; a operação vale pela data da primeira matéria. Quando os tipos divergem entre as matérias, a operação leva o motivo de revisão.
- Escreve `relatorio.md` (fontes, matérias por leitura, operações por tipo e por idade, operações na janela) e `lote.json`, no formato da função `banco_central.s10_carga`.

Regras de conduta, as mesmas do GET simples: User-Agent `MotimNews/<versão> (+<contato>; leitor de notícias da Motim; respeita robots.txt)`, com o contato de `[user_agent] contato` no `config/s10.toml` (o e-mail geral da empresa ou uma URL https; decisão do growth em 25/11/2026: o S10 se identifica sem página própria; com `contato = "a definir"` nenhum pedido sai, e o comando termina com o código 7), robots.txt lido e obedecido, parada do host no primeiro 403 ou 429, redirecionamento não seguido, intervalo por host e teto de pedidos e de bytes por rodada. O texto inteiro da matéria nunca é lido, e nada contorna paywall.

Sobre nome de pessoa: o coletor não busca dado de pessoa, mas título e resumo de matéria pública podem citar executivo, fundador ou investidor, e ficam no lote como vieram. Nos campos estruturados (empresa, contraparte, investidores), nome com cara de pessoa física sai, por um filtro de prenomes e de cargos antes do nome que reduz o risco e não o elimina. O relatório, que vai para o resumo do GitHub Actions, só leva a empresa principal, o tipo, o valor, a data e o link.

O que ainda não foi conferido numa rodada real: o endereço de cada feed, os termos de uso de cada site e do RSS do Google News, e o layout do arquivo da CVM. A primeira simulação mede cada fonte, e a falha aparece no relatório com o motivo. O CADE está desligado e não tem leitor.

Limite conhecido da regra: o nome da empresa sai do título por posição (o que vem logo antes do verbo). Nos 391 trechos da prévia por busca de 24/11/2026, a regra reconheceu 293 das 348 operações e achou a empresa certa em 69 delas, com 168 sem empresa identificada e 56 com o nome errado. Trecho de busca não é título de matéria, então o número com os feeds deve ser outro e ainda não foi medido. Matéria sem empresa identificada não cria operação: fica para revisão.

O workflow `.github/workflows/s10-simulacao.yml` roda a simulação nos dias úteis e por disparo manual, sem segredo e sem gravar em banco. As duas migrações da camada de captura foram aplicadas em 25/11/2026 (`banco_central/migracoes/20261125024852_s10_captura.sql` e `20261125024907_s10_papel_captura.sql`), e o roteiro de teste delas está em `banco_central/testes/s10/`. Nada grava por elas ainda: a gravação só liga depois das correções NOVO-1, NOVO-2 e NOVO-3 da quarta revisão do PR 22.

## Monitor de GEO (`src/motim_crawler/geo/`)

O monitor de GEO faz as mesmas perguntas, todo dia útil, ao Claude, ao ChatGPT, à Perplexity e ao Gemini, pela API e com a busca na web ligada, e guarda a resposta inteira e as fontes de cada uma (MOT-241). Substitui a pergunta feita à mão, uma por uma, no chat de cada IA. O desenho e as decisões estão no vault ("Plano do MVT GEO" e "Estratégia dos prompts do monitor de IA").

```
python -m motim_crawler.geo validar
python -m motim_crawler.geo rodada --marca motim --limite 2          # simulação: mostra o plano, não chama nada
python -m motim_crawler.geo rodada --marca motim --apply             # chama as APIs, que são pagas
python -m motim_crawler.geo resumo
```

- **Pool de perguntas**: um arquivo por marca em `config/geo/<marca>.toml`, de tamanho livre. Por enquanto só a MOTIM roda (decisão de 15/12/2026); as propostas de US Media, Uliving e Ayra ficam em `config/geo/propostas/`, fora da rotina, e uma marca entra quando o arquivo dela sobe para `config/geo/`. Cada pergunta tem um `id` que não muda, a função (placar fixo ou radar que gira), o tipo, a origem do texto e a página que deveria responder. Mudar o texto é começar outra série: a pergunta antiga sai (`ativo = false`) e a nova entra com outro `id`. O arquivo também lista os apelidos e os domínios da marca e dos concorrentes. Os campos `territorio` e `grupo` são os do experimento do MVT GEO e ficam vazios até ele começar.
- **Motores** (`config/geo.toml`): modelo, teto de buscas, preços e se o motor está ligado. A instrução de sistema, o país da busca e o teto de saída são iguais para todos. Cada resposta gravada leva a versão da configuração e a do pool (um hash do arquivo), para que uma troca de modelo ou de pergunta apareça como quebra da série.
- **Chaves**: `MOTIM_ANTHROPIC_TOKEN`, `MOTIM_OPENAI_TOKEN`, `MOTIM_PERPLEXITY_TOKEN` e `MOTIM_GEMINI_TOKEN`, só lidas com `--apply`. Sem a chave de um motor pedido, o comando sai com o código 7 antes da primeira chamada.
- **O que é gravado**: uma linha JSON por resposta em `data/geo/rodadas/<rodada>.jsonl` (fora do git; `--dados` ou `MOTIM_GEO_DADOS` trocam a pasta). A rodada é o dia em Brasília. A linha tem o texto da pergunta, o modelo pedido e o que respondeu, o texto da resposta, as fontes (consultadas e citadas), as consultas de busca, os tokens, o custo estimado e o corpo cru da API, sem os campos cifrados. A origem é sempre `api`: a resposta da API não é a da tela do app.
- **Presença** (`leitura.py` e `mencao.py`): três leituras por resposta, calculadas na leitura com o pool de hoje: a marca no texto, o domínio dela entre as fontes consultadas e entre as fontes citadas. É regra, sem IA: apelido por palavra inteira, sem diferença de caixa nem de acento, e apelido exato para o nome que também é palavra comum. "Recomendada" e o tom dependem de leitura e ficam para a classificação por modelo.
- **Falha não vira zero**: erro transitório (429, 5xx, rede) tem nova tentativa; erro de conta (chave, saldo, corpo recusado) para o motor na rodada, e três perguntas seguidas sem resposta também (cota vencida chega como erro passageiro; resposta vazia e busca que não termina são cobradas). Pergunta que falhou não ganha linha, e repetir o comando com a mesma pasta de dados faz só o que falta. Resposta vazia e busca que não terminou não são resposta. A presença é contada sobre as respostas que existem; a recusa da IA fica fora da conta e aparece à parte.
- **Códigos de saída da rodada**: 0, tudo gravado; 5, parcial (todo motor tem resposta na rodada e parte das perguntas ficou sem); 1, nada gravado, motor parado ou motor sem nenhuma resposta na rodada; 2, argumento; 7, chave ausente. No workflow o 5 fica verde com aviso e o 1 fica vermelho, com as respostas gravadas no artefato do mesmo jeito.
- **Sem troca de modelo**: o modelo que responde é o que foi pedido. Uma recusa é gravada como recusa.

O workflow `.github/workflows/geo-monitor.yml` roda o pool nos dias úteis e por disparo manual, com as chaves nos segredos do repositório (`CLAUDE_API_KEY`, `CHATGPT_API_KEY`, `PERPLEXITY_API_KEY` e `GEMINI_API_KEY`). As respostas saem como artefato da execução, guardado por 90 dias.

O que já foi conferido numa chamada real, com uma pergunta da MOTIM cada: o Claude e o ChatGPT (15/12/2026) e a Perplexity e o Gemini (16/12/2026). Os quatro estão ligados. A Perplexity e o Gemini só responderam com crédito pago na conta: a API de agente da Perplexity não aceita o crédito de cadastro nem a assinatura Pro, e a busca do Google não existe no plano gratuito dos modelos 3.x do Gemini (a API devolve 429 de cota). Na Perplexity o formato bateu com a documentação menos num ponto: a resposta cita as fontes como link no texto, e não em anotação nem em marcador numerado, e a leitura passou a contar o link como fonte citada. No Gemini o formato bateu; o endereço de cada fonte vem como redirecionador do Google e o domínio de verdade vem no título. A busca do Gemini entra a custo zero na estimativa porque a rotina fica dentro da franquia mensal do projeto (5 mil consultas; a conta está em `config/geo.toml`). Para conferir um motor sem rodar o pool inteiro: disparo manual do workflow com o motor, limite 1 e uma rodada com sufixo. O que falta: gravar no banco central (hoje é arquivo), a classificação de recomendação e tom, e o AI Overviews do Google.

### Painel

```
python -m motim_crawler.geo painel --dados data/geo --saida painel.html
python -m motim_crawler.geo painel --dados <pasta> --saida demo.html --aviso "Dados de demonstração"
```

Gera uma página HTML, num arquivo só, com todas as rodadas gravadas de uma marca (`--marca` quando houver mais de um pool). A página não faz nenhuma requisição externa: os gráficos são SVG desenhados por JavaScript puro, a fonte Lato vai embutida e a política de conteúdo bloqueia qualquer acesso de fora. A estatística e a agregação são feitas no Python (`painel.py` e `estatistica.py`, testadas); o JavaScript só desenha e filtra. `--aviso` põe uma faixa fixa no topo (para dados de demonstração). Códigos de saída: 0 gerou; 2 argumento inválido (inclusive `--saida` sem `.html`, marca sem pool ou mais de uma marca); 1 nenhuma rodada legível da marca, e nesse caso nenhuma página é gravada.

O que mostra, com filtros de janela (última rodada, 4 semanas, todo o período), de perguntas (sem o nome da marca, que é o padrão; com o nome; todas) e de motor:

1. **Visão geral**: por motor, presença no texto, site consultado e site citado, com a comparação com a janela anterior de mesmo tamanho, pareada por pergunta.
2. **Evolução**: um quadro por motor, com o ponto de cada dia, a média móvel de 5 dias úteis com faixa, e as linhas de evento (troca do campo `modelo` do motor, mudança de `pool_versao` e de `config_versao`). Com link de PR cadastrado, uma segunda linha "com link de PR".
3. **Perguntas**: mapa pergunta por dia de cada motor (apareceu, não apareceu, sem resposta, recusada, com forma além da cor) e tabela por pergunta com a taxa, a classe (sempre, às vezes, nunca), os concorrentes que aparecem quando a marca não aparece, as consultas de busca e a resposta mais recente de cada motor.
4. **Concorrentes**: fatia de menções de cada marca acompanhada e a posição como dado secundário.
5. **Fontes**: mix por tipo de fonte (consultada e citada), fatia de citações, tabela por domínio, tabela por link e os quatro quadrantes de marca mencionada x site citado, com a razão de chances.
6. **Saúde da coleta**: por rodada e motor, respostas esperadas e recebidas, sem resposta, recusadas, truncadas, sem fonte, sem busca, modelo, consultas, tokens e custo; dias úteis sem rodada; rodadas de teste; linhas ilegíveis.

Definições (todas sobre as respostas válidas, que são as gravadas menos as recusadas; pergunta sem resposta fica fora do denominador e aparece na saúde da coleta):

| Métrica | Numerador | Denominador |
|---|---|---|
| Presença no texto | respostas com a marca no texto | respostas válidas |
| Site consultado | respostas com o domínio da marca entre as fontes | respostas válidas |
| Site citado | respostas com o domínio da marca entre as fontes citadas | respostas válidas |
| Com link de PR | respostas com a marca no texto e algum link do cadastro entre as fontes | respostas válidas (as mesmas da presença) |
| Fatia de menções | respostas em que a marca aparece | soma, sobre a marca e os concorrentes do pool, das respostas em que cada um aparece (no máximo 1 por resposta) |
| Fatia de citações | fontes citadas do domínio da marca | todas as fontes citadas (cada página conta uma vez por resposta) |
| Posição | ordem da marca entre as marcas do pool no texto | respostas em que ela aparece; só com 10 aparições e mais de 10% de presença |

A faixa de 95% de uma taxa de um dia é o intervalo de Wilson; de qualquer janela com mais de um dia, bootstrap por pergunta (2.000 reamostras das perguntas, com reposição e semente fixa), porque as mesmas perguntas se repetem todo dia. A comparação entre janelas é a média, entre as perguntas com resposta nas duas, da diferença de taxa de cada pergunta, com bootstrap pareado; ela só ganha cor quando a faixa da diferença não inclui zero, e avisa quando o modelo do motor mudou entre as janelas. A razão de chances usa o intervalo de Woolf, com 0,5 somado a cada célula quando alguma é zero. A série usa só as rodadas sem sufixo; a rodada com sufixo é teste manual e aparece só na saúde. Com poucos dados a tela diz "dados insuficientes" e quanto falta, nunca zero. Os números da última rodada são os mesmos do `resumo`: o painel usa `leitura.celulas_da_rodada` e `leitura.placar`.

Configuração lida pelo painel:

- `config/geo/tipos_de_fonte.toml`: dicionário domínio → tipo, versionado. Site próprio e concorrente saem dos domínios do pool; domínio fora do dicionário aparece como "não classificado", com a contagem. O arquivo fica na pasta dos pools e é ignorado como pool.
- `config/geo/links/<marca>.toml`: cadastro dos links de PR da marca (`url`, `veiculo`, `tipo` = materia, conteudo_de_marca ou release, `publicado`, `titulo`). Fica fora do pool de propósito: mexer no pool muda o `pool_versao` e criaria uma falsa mudança de pool. O da MOTIM nasce vazio. O tempo entre a publicação e a primeira citação só é medido para link publicado depois da primeira rodada da série.

Visual: os tokens do design system da MOTIM (`MotimPR/motim-design-system`), copiados em `src/motim_crawler/geo/painel_tokens.css` com a versão e o commit de origem, e a Lato em `src/motim_crawler/geo/fontes/` (licença OFL). O que o painel precisou e o design system ainda não tem está em `design/painel_geo.md`. Só tema claro, porque o design system não tem tema escuro.

Limites, que a página também mostra: a coleta é pela API, com busca na web, e pode diferir do que a pessoa vê no aplicativo; 25 perguntas dão resultado exploratório; uma execução por pergunta por dia pede leitura de tendência de 4 semanas; a posição entre marcas é instável; troca de modelo reinicia a comparação. "Recomendada" não entra: depende de classificar se a IA recomenda ou só menciona. No Gemini a URL de cada fonte é um redirecionador do Google, diferente a cada resposta: a tabela por domínio usa o domínio do título, e a tabela por link não inclui o Gemini. As tabelas por domínio e por link mostram os 120 domínios e os 150 links mais frequentes.

Para ver a página com dados de demonstração (sorteados, com textos fictícios, gravados fora do repositório):

```
python tests/geo_demo.py <pasta>
python -m motim_crawler.geo painel --dados <pasta>/dados --pools <pasta>/pools --saida <pasta>/painel.html --aviso "Dados de demonstração, gerados por sorteio. Não são resultado real."
```

**Histórico no workflow.** Cada execução do workflow começa sem as respostas das anteriores, então o histórico é remontado do zero a cada dia, sem estado e sem dado no git: `python -m motim_crawler.geo.historico --destino historico_geo --juntar saida_geo --ignorar-artefato "geo-rodada-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"` lista pela API do GitHub os artefatos `geo-rodada-*` do repositório que ainda não expiraram, baixa cada um em ordem de criação, grava as rodadas em `historico_geo/rodadas/` e junta a rodada do dia por último (a da tentativa corrente entra pela pasta local, e não pelo artefato dela; o artefato de uma tentativa anterior da mesma execução entra). A mesma rodada em mais de um artefato (reexecução do mesmo dia) é anexada, e a leitura fica com a primeira resposta de cada marca, pergunta e motor, como na retomada de uma rodada na mesma pasta: só resposta (recebida, truncada ou recusada) vira linha, pergunta que falhou não grava nada. Em seguida `python -m motim_crawler.geo painel` gera um HTML por marca, que sobe como artefato `geo-painel-<execução>-<tentativa>`, por 90 dias. O workflow precisa da permissão `actions: read` para isso.

- **Horizonte de 90 dias**: é a validade dos artefatos. O que tem mais de 90 dias expirou e some do painel. A série longa depende do banco central, que ainda não existe.
- **Quando um download falha**: erro passageiro (429, 5xx, rede) tem até 3 tentativas. Se ainda assim um artefato não baixa, ou vem com zip inválido, o comando sai com 1 e não deixa histórico nenhum: o painel não é gerado naquele dia, porque um painel com dias faltando passaria por completo. Como não há estado, a execução seguinte reconstrói tudo. A falha do histórico não esconde a da rodada: o job fica vermelho nos dois casos.
- **Segurança**: o token só vai para `api.github.com`. O download do artefato redireciona para o armazenamento do GitHub com URL assinada, e esse segundo pedido sai sem o token. Do zip só sai arquivo com nome de rodada (`AAAA-MM-DD[-sufixo].jsonl`), gravado pelo nome, e nunca pelo caminho que veio no zip. O log mostra contagens e datas, nunca o token, a assinatura da URL nem o texto das respostas.
- **Códigos de saída do histórico**: 0, certo; 1, falha de listagem, download ou zip, ou nenhuma rodada no fim (zero artefatos não é erro: no primeiro dia o histórico é só a rodada local); 2, argumento ou `--destino` que não está vazio; 7, `GITHUB_REPOSITORY` ou `GITHUB_TOKEN` ausente.

## Estrutura

```
src/motim_crawler/
  __main__.py      python -m motim_crawler
  cli.py           comandos init, status, rodada, repontuar, abordado, fonte, hubspot, importar, cowork, empresas, sondar, ciclo, saude, agenda
  banco.py         abertura (mode=rw), migrações por PRAGMA user_version
  migracoes/       0001_inicial.sql a 0010_warm_leads.sql (migração aplicada não se edita)
  rodada.py        motor de rodada, rodadas órfãs, resumo
  ciclo.py         ciclo diário: etapas em ordem, guardas, processo filho com teto, uma linha por etapa
  saude.py         verificador independente: prazo da última rodada ok, falha, rodada travada
  alerta.py        Slack com prova de entrega, e-mail de reserva, janela sem repetição
  agenda.py        lançador sem janela e XML das tarefas do Agendador de Tarefas do Windows
  agenda_config.py leitura do config/agenda.toml
  etapas.py        descoberta (gate de entrada no banco, com a Brave quando ligada) e repontuar
  gate.py          etapa gate: status da lista e terceira camada, pela função única de elegibilidade
  regua.py         as regras puras de um resultado de busca (avaliar_item), usadas pela descoberta e pela F0
  enriquecimento.py  etapa 2: de candidato para em_analise, com o critério e o teto de tentativas
  formacao.py      cláusulas, nível (só a graduação qualifica) e campos literais de formação
  pais.py          país declarado no trecho, em ISO
  paginas/         GET simples fora do LinkedIn: transporte (transporte.py), conduta e User-Agent (cliente.py), JSON-LD e bloco do nome (extrator.py), config (config.py)
  ia.py            interface da IA, máscara, delimitadores, enumeração fechada, citação conferida e o cliente da API da Anthropic
  ia_config.py     leitura do config/ia.toml (o modelo e o selo)
  apollo.py        interface da busca de empresas do Apollo sem crédito (setor e porte)
  fila.py          gate de entrada na fila (elegivel_para_abordar), status_a_gravar, situacao_na_fila, a ordem única, a leva, a lista do dia e a volta do pausado
  cowork.py        lista do dia do Cowork (reconfirmações e novos) e importação do resultado
  dia_cowork.py    o dia com as duas listas (direito_usp primeiro), o levantamento das empresas sem pessoa e a importação dele
  empresas.py      empresa como entidade: chave estável, rótulos e filas, sinais e ordem dos warm leads, vínculos
  abordagem.py     marcar_abordado (pura) e a gravação da abordagem com o id do HubSpot
  hubspot/         cliente HTTP (cliente.py), config (config.py), exclusões (exclusoes.py), criação na abordagem (abordagem.py)
  adaptadores.py   protocolos de adaptador (termo e conjunto inteiro) e erros com tipo
  importadores/    Connections.csv (connections.py), telefones do messages.csv (mensagens.py), CVM (cvm.py), empresas dos warm leads (warm_leads.py), leitura estrita (leitura.py), peças comuns (comum.py), config (config.py)
  relacoes.py      relações conhecidas: o 1º grau do Gaba por presença no export
  contatos.py      e-mail e telefone das conexões do Gaba (decisão 34): forma, gravação pela chave forte, leitura para o HubSpot
  telefones.py     telefone com forma de telefone no texto da mensagem, em E.164, sem CPF, CNPJ, CEP, data nem valor
  higiene.py       higienizador da saída: e-mail e telefone mascarados na CLI, no relatório, no CSV do Cowork e no log
  brave/           cliente e adaptador (cliente.py), config (config.py), cota do mês (cota.py), F0 (sondagem.py), a fonte da descoberta (descoberta.py)
  registro.py      registro versionado de consultas: carga validada e sincronização com o banco
  http.py          transporte urllib comum aos clientes (timeout, sem redirecionamento)
  localidade.py    Brasil, exterior ou sem localidade, pelo campo de localidade do trecho
  trava.py         trava do sistema operacional (msvcrt no Windows, fcntl no Linux)
  arquivos.py      escrita atômica de relatório
  titulo.py        parser de "Nome - Cargo - Empresa | LinkedIn"
  normalizacao.py  normalização para regra e para chave; nome; chave canônica de empresa
  chave.py         chave forte a partir da URL do perfil
  termos.py        casamento por fronteira de palavra; "ex-"
  papel.py         classificação de papel em ordem fixa
  contexto.py      contexto do vínculo atual (escritório, academia, setor público ou mercado), decisão 37
  prefiltro.py     pré-filtro que só marca
  evidencia.py     evidência literal de escola e curso
  nota.py          nota de prioridade com versão
  lapide.py        HMAC-SHA256 das chaves da lápide
  motivos.py       status e motivos em enum fechado
  relogio.py       relógio injetável
  geo/             monitor de GEO: config (config.py), pool de perguntas (pool.py), clientes das quatro IAs (motores.py), menção (mencao.py), rodadas em JSONL (rodadas.py), coleta (coleta.py), presença (leitura.py), estatística (estatistica.py), painel HTML (painel.py, painel_pagina.html, painel_tokens.css, fontes/)
config/hubspot.toml  critérios de exclusão, propriedades, pipeline e estágio do HubSpot (versionado, sem chave)
config/importadores.toml  pisos, limites e o layout da CVM, a conferir (versionado, sem dado de pessoa)
config/brave.toml    limites da API, cota do mês e padrões da sondagem (provisórios, sem chave)
config/consultas.toml  registro de consultas (sem nomes)
config/paginas.toml  páginas fora do LinkedIn: ligada ou não (decisão 27) e a URL do User-Agent, "a definir" (decisão 28)
config/ia.toml       modelo da IA (decisão 25), com o selo "hipótese" até a medição (versionado, sem chave)
config/geo.toml      motores, modelos, preços e instrução do monitor de GEO (versionado, sem chave)
config/geo/          um pool de perguntas por marca do monitor de GEO (versionado, sem dado de pessoa); propostas/ fica fora da rotina; tipos_de_fonte.toml e links/ são do painel
config/agenda.toml   tetos do ciclo, prazo do verificador, janela do alerta e horários das tarefas (versionado, sem segredo)
tests/             suíte pytest
```

## Banco

SQLite local, com `PRAGMA foreign_keys=ON`, tabelas `STRICT` e CHECK em todo vocabulário fechado. O esquema está na versão 10 (`PRAGMA user_version`, conferido na largada de todo comando):

- `0001_inicial.sql`: o esquema inicial.
- `0002_hubspot_crm.sql`: `abordado_em` e `hubspot_id` em `pessoa_lista` (só se preenchem juntos, e a data só anda para a frente) e a tabela `transicoes_lista`. O tipo `hubspot` já estava no CHECK de `identificadores` desde a 0001.
- `0003_hubspot_integracao.sql`: `empresa_chave` e `hubspot_id` em `exclusoes`, a tabela `sincronizacoes_exclusoes` (uma linha por sincronização que deu certo) e a tabela `hubspot_abordagens` (intenção de abordagem, gravada antes de chamar a API).
- `0004_importadores.sql`: a etapa `importacao` em `rodadas`; a prova `relacao`, o `localizador` e a `ref_origem` (que entra na chave de dedup) em `evidencias`; a tabela `relacoes_conhecidas`; o índice da chave canônica; e o que a CVM e o export provam na tabela `fontes`. Ela recria `rodadas` e `evidencias`, então começa com `-- motim: foreign_keys=off`: o aplicador desliga as chaves estrangeiras só durante ela, confere com `PRAGMA foreign_key_check` antes do COMMIT (desfaz tudo se houver órfã) e religa, como manda a documentação do SQLite. A sequência do AUTOINCREMENT é preservada.
- `0005_cowork.sql`: a tabela `conferencias` (lista do dia do Cowork, uma pendente por pessoa), a fonte `cowork` e os motivos de descarte pela âncora `nao_usp`, `so_pos` e `outro_curso`. Para acrescentar motivo ao CHECK, recria `pessoas` e `pessoa_lista` pelo mesmo procedimento da 0004, com os gatilhos, os índices e a sequência preservados.
- `0006_brave_f0.sql` (depois da 0005): `rodadas` refeita de novo, com as etapas `importacao` e `sondagem` (mesmo roteiro, com as chaves estrangeiras desligadas e a sequência preservada; a referência de `conferencias` a `rodadas`, da 0005, continua valendo), `registro_id`, `lista`, `critica` e `caso_esperado` em `consultas`, e as tabelas `cota_uso` e `sondagem_consulta`. Não toca `pessoas`, `pessoa_lista` nem `conferencias`.
- `0007_enriquecimento.sql` (logo depois da 0006): a fonte `pagina_web` (força fraca, desligada) e as tabelas `enriquecimentos` (com o desfecho `descartado_so_pos`), `campos_enriquecimento`, `formacoes` e `respostas_ia` (com os tokens de entrada e de saída). Recria só `lapides`, para aceitar o motivo `so_pos` (decisão 26), com a sequência guardada e o gatilho `identificadores_barra_lapide` devolvido igual; `lapides` não tem chave estrangeira, então as chaves seguem ligadas. Não toca o que a 0006 mudou. Motivo novo de pessoa não entra: o teto usa `falta_curso` e o descarte, `so_pos`, que já estavam no CHECK.
- `0008_gate_e_fila.sql` (logo depois da 0007): só a âncora descarta. Recria `pessoas` e `pessoa_lista` pelo roteiro da 0005 (chaves estrangeiras desligadas, gatilhos, índices e sequência preservados, colunas iguais): `descartado` aceita só a âncora contrariada, `estacionado` passa a aceitar veto e cargo fora do recorte, e entram os motivos `falta_empresa` e `conferencia_inconclusiva`. Linha que estivesse descartada por veto ou recorte vira `estacionado` com o mesmo motivo, e a mudança fica nas transições. Cria `elegibilidade_lista` (a terceira camada) e `transicoes_elegibilidade`, com os gatilhos.
- `0009_contatos_pessoa.sql` (logo depois da 0008): a tabela `contatos_pessoa` (decisão 34), com CHECK no tipo (`email`, `telefone`), na origem (`export_gaba_conexoes`, `export_gaba_mensagens`, `fonte_publica`), na forma do valor e na data, e `UNIQUE` em chave, tipo e valor; o gatilho que recusa contato de chave com lápide e o que apaga os contatos da chave quando entra lápide nova (os dois usam `motim_lapide_hash`, como o de `identificadores`, e entram no inventário do que é específico do SQLite para a troca). Só cria; não recria tabela nenhuma.
- `0010_warm_leads.sql` (logo depois da 0009): a lista `warm_leads` (decisão 35), a fonte `sales_navigator` pelo comando `importar warm-leads`, e as tabelas `empresas`, `dados_empresa`, `empresa_lista`, `vinculos` e `levantamentos`. Os motivos novos `fora_da_empresa_alvo`, `empresa_fora_da_lista`, `empresa_parceira` e `empresa_a_confirmar` pedem que `pessoas`, `pessoa_lista` e `elegibilidade_lista` sejam recriadas pelo roteiro da 0008 (chaves estrangeiras desligadas, gatilhos, índices e sequência preservados, colunas iguais).

| Tabela | Uma linha por |
|---|---|
| `pessoas` | pessoa (id nunca reaproveitado; `criado_em` e `confirmado_em` protegidos por gatilho) |
| `identificadores` | chave de uma pessoa numa fonte (`UNIQUE` em tipo e valor), inclusive o id do HubSpot |
| `evidencias` | trecho literal que prova algo, com o localizador na origem (dedup por chave gerada sem coluna nula) |
| `fontes` | fonte, com o que prova, a força e se a IA e o robô são permitidos |
| `consultas` | consulta do registro |
| `rodadas` | execução de etapa ou importação com `--apply` |
| `rodada_consulta` | a série por rodada e consulta |
| `transicoes` | mudança de status, gravada por gatilho |
| `lapides` | HMAC da chave de quem pediu para sair, foi eliminado ou foi descartado por só ter pós |
| `exclusoes` | pessoa ou empresa a não abordar, com a data da sincronização |
| `listas` e `pessoa_lista` | listas de afinidade e o status da pessoa em cada uma, com a data da abordagem e o id do HubSpot |
| `transicoes_lista` | mudança de status ou abordagem numa lista, gravada por gatilho |
| `sincronizacoes_exclusoes` | sincronização de exclusões do HubSpot que deu certo, com os totais |
| `hubspot_abordagens` | intenção de abordagem no HubSpot, com o id do contato e do negócio a cada passo |
| `relacoes_conhecidas` | perfil do export do Gaba (1º grau), com ou sem pessoa no banco: só a chave e as datas |
| `conferencias` | pessoa numa lista do dia do Cowork: tipo, ordem, estado, resultado e tentativas |
| `enriquecimentos` | pessoa avaliada pelo enriquecimento: tentativas e desfecho da última avaliação |
| `campos_enriquecimento` | pessoa e campo (escola, curso, unidade, ano, nível, papel, época, país, setor, porte): estado, valor, termo literal, origem e motivo |
| `formacoes` | cláusula que liga a USP ao Direito, com o nível; só a graduação qualifica, a pós leva `so_pos` |
| `respostas_ia` | resposta crua da IA, gravada antes dos campos derivados, com o desfecho, o modelo e os tokens |
| `cota_uso` | fonte e mês, com as chamadas gastas (somadas entre rodadas e etapas) |
| `sondagem_consulta` | os números da F0 por rodada e consulta, sem nome |
| `elegibilidade_lista` | pessoa e lista: a situação da abordagem (terceira camada), o motivo decisivo e os disparados, da última rodada do gate |
| `transicoes_elegibilidade` | mudança de situação na terceira camada, gravada por gatilho |
| `empresas` | empresa, pela chave estável (página do LinkedIn, domínio ou nome normalizado, marcado como chave fraca), com a origem |
| `empresa_lista` | empresa numa lista: o rótulo e a prioridade que valem, o levantamento que vale e `ausente_desde` quando sumiu da carga |
| `dados_empresa` | levantamento de uma empresa por fonte: prioridade, situação no funil, sinais, gatilhos, cargos sem nome, caminho de apresentação, rótulo, arquivo, linha e data |
| `vinculos` | pessoa numa empresa: cargo, a empresa como a fonte escreveu, desde quando, fonte, visto em e até quando |
| `levantamentos` | tarefa do Cowork de achar o decisor e a ponte de uma empresa sem pessoa: data, vagas, estado e quantas achou |
| `contatos_pessoa` | e-mail ou telefone de um perfil, pela chave forte (com ou sem pessoa no banco): valor normalizado, origem, data em que foi visto e rodada; sai do banco só para o HubSpot |

## Próximos passos

- Conferir os limites da Brave (tabela acima), criar a chave e rodar a F0; com a ficha de sondagem datada e o caso conhecido, ligar a Brave na descoberta (`fonte ligar brave_search --apply`).
- Parcial retomado da página onde parou (hoje a consulta pendente recomeça da página 0) e disjuntor gravado no banco.
- Importadores: conferir o layout da CVM num arquivo real (colunas, encoding, separador, vocabulário de cargos, data de referência) e o formato do Connections.csv num export real do Gaba; ajustar os pisos ao volume real; ler o zip da CVM direto, conferindo a integridade; casamento aproximado de nome (o nome civil da CVM difere do nome curto do LinkedIn) e fusão; lápide também pela chave da CVM; a relação com o Gaba na nota (o componente `relacao` ainda está sem insumo); importador do Sales Navigator.
- HubSpot: importar as abordagens já feitas (com data, ou sem data, que conta como dentro da janela); preencher `propriedade_origem` quando o admin criar a propriedade.
- Ciclo diário: a `confirmacao` segue sem comando: a conferência é o fluxo supervisionado do Cowork (`cowork gerar` e `cowork importar`), e gerar a lista sozinho todo dia depende de cancelar a lista que não volta.
- Gate: a revisão anual do confirmado não abordado e o expurgo do candidato em 180 dias seguem por fazer. Revisar os campos mínimos depois da F0 (decisão 15).
- Enriquecimento: criar a chave da API da Anthropic e medir se o `claude-haiku-5-5` dá conta (inválidas, invenções, tokens por rodada), trocando o selo de `config/ia.toml` depois da medição; o cliente HTTP do Apollo atrás de `BuscaEmpresasApollo`, com o endpoint sem crédito conferido; publicar a página da Motim sobre o crawler e trocar o `url_sobre` "a definir" de `config/paginas.toml`; ligar a busca de páginas só se a F0 mostrar que o trecho não basta; levar as respostas cruas da IA e os campos para o expurgo; unificar `pais.py` com o `localidade.py` da Brave; conferir o critério de saída e o teto de tentativas depois da F0.
- Cowork: cancelar uma lista do dia que não volta (hoje a pendente segura a pessoa até a importação); alerta se o fluxo de conferências ficar em zero por dias.
- Warm leads: as 219 P3 que faltam levantar (próxima onda); a passada do painel do Sales Navigator; fundir a empresa de chave fraca quando chegar a página do LinkedIn ou o domínio; cancelar o levantamento que não volta; a data de confirmação é da pessoa, não da lista (por isso quem já está na Direito USP sem confirmação fica `qualificado` na `warm_leads`); medir se a vazão das sobras basta, já que os sinais perdem força com o tempo.
- Exclusão por empresa pela chave canônica também nas exclusões manuais (as do HubSpot já casam pela chave).
- Fusão de pessoas, conflitos de valor e histórico de cargos (com ele, o cargo novo vindo de outra fonte também pode trazer o `pausado` de volta antes do prazo).
