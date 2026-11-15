# motim-saas

Código da Motim. O primeiro módulo é o crawler do banco de dados de relacionamento: ele começa pelos ex-alunos da Faculdade de Direito da USP com peso de decisão em empresas.

- Toda mudança de código entra por pull request.
- A documentação, o desenho e as decisões ficam no vault (`MotimPR/vault-motim`), em `Tecnologia/`:
  - [Crawler de ex-alunos da Direito USP - proposta](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20proposta.md);
  - [Crawler de ex-alunos da Direito USP - lições do crawler de referência](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20li%C3%A7%C3%B5es%20do%20crawler%20de%20refer%C3%AAncia.md). Onde os dois divergem, vale este.
- Nenhum dado de pessoa entra neste repositório. O banco local, os relatórios por rodada e o `.env` ficam fora do git.

## O crawler (`src/motim_crawler/`)

Estado atual: regras puras, o banco SQLite, a CLI, o protocolo de adaptador de fonte, o **cliente do HubSpot** (exclusões e criação na abordagem, ver [Integração com o HubSpot](#integração-com-o-hubspot)) e os **importadores de conjunto inteiro**: o Connections.csv do Gaba e o formulário de referência da CVM (ver [Importadores](#importadores-connectionscsv-e-cvm)). A **rodada diária** roda sozinha na máquina do Felipe, pelo Agendador de Tarefas do Windows, com um verificador à parte que alerta no Slack (ver [Rodada diária agendada e alerta](#rodada-diária-agendada-e-alerta)). Os clientes de descoberta (Brave, Apollo, IA) entram nos próximos PRs, atrás do protocolo `AdaptadorFonte`.

Princípios que o código já segue:

- **Simulação por padrão.** Todo comando só simula; gravar ou chamar fonte exige `--apply`. A simulação abre o banco só para leitura e não chama adaptador nenhum (provado por teste). Duas exceções: a simulação de `hubspot sincronizar-exclusoes`, que lê o HubSpot (só GET) para mostrar os totais, sem gravar nada; e a de `importar`, que lê o arquivo local da fonte (sem rede) e roda a carga inteira numa cópia do banco em memória, pelo mesmo caminho do `--apply`, sem tocar o arquivo do banco.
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

Copie `.env.example` para `.env` (fora do git e fora do vault). A única chave de API usada hoje é `MOTIM_HUBSPOT_TOKEN`, e só pelos comandos do HubSpot com `--apply` (e pela simulação da sincronização, que lê). `MOTIM_LAPIDE_SEGREDO` só é exigido quando houver lápide no banco. Os canais do alerta (`MOTIM_SLACK_WEBHOOK` e o SMTP de reserva) só valem para `saude verificar --apply`. A CLI lê as variáveis do ambiente; quem lê o `.env` sozinho é o lançador das tarefas agendadas.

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
python -m motim_crawler importar connections --arquivo data/importacoes/Connections.csv --data-export 2026-11-14            # simula
python -m motim_crawler importar connections --arquivo data/importacoes/Connections.csv --data-export 2026-11-14 --apply    # grava, tudo ou nada
python -m motim_crawler importar cvm --pasta data/importacoes/cvm --ano 2026            # simula
python -m motim_crawler importar cvm --pasta data/importacoes/cvm --ano 2026 --apply    # grava, tudo ou nada
python -m motim_crawler ciclo                 # simula: avalia as guardas e mostra o que rodaria
python -m motim_crawler ciclo --apply         # roda as etapas do dia e grava cada uma em rodadas
python -m motim_crawler saude verificar       # mostra o diagnóstico, sem alertar
python -m motim_crawler saude verificar --apply        # alerta no Slack (e-mail de reserva) se a rodada parou ou falhou
python -m motim_crawler saude testar-alerta --apply    # manda uma mensagem de teste pelos canais
python -m motim_crawler agenda instalar       # simula: mostra os arquivos que escreveria
python -m motim_crawler agenda instalar --apply        # escreve o lançador e o XML das duas tarefas, sem registrar
```

O `abordado` só aceita quem está `confirmado` e elegível na lista. O id do contato vem de fora (`--hubspot-id`, para quem já foi criado à mão) ou da API (`--criar-no-hubspot`). Com `--apply`, grava a data e o id na linha da lista, o id em `identificadores` e a transição em `transicoes_lista`, numa transação só.

Opções úteis: `--db <caminho>` (ou `MOTIM_DB`), `--config-hubspot <caminho>` (ou `MOTIM_HUBSPOT_CONFIG`; padrão `config/hubspot.toml`), `--config-importadores <caminho>` (ou `MOTIM_IMPORTADORES_CONFIG`; padrão `config/importadores.toml`), `--config-agenda <caminho>` (ou `MOTIM_AGENDA_CONFIG`; padrão `config/agenda.toml`), `--fonte <codigo>` (fonte desligada só roda quando nomeada), `--teto-chamadas N` (o que passar do teto fica pendente).

Só o `init --apply` cria o arquivo do banco. Os outros comandos abrem com `mode=rw` (ou `mode=ro` em simulação) e falham com aviso se o caminho estiver errado, em vez de criar um banco vazio.

O resumo de cada rodada vai para `data/relatorios/rodada-NNNNN-<etapa>.md`, escrito de forma atômica, só com números agregados (a importação grava como etapa `importacao`).

### Códigos de saída

| Código | Significado |
|---|---|
| 0 | ok |
| 1 | falha (rodada abortada, erro inesperado) |
| 2 | argumento inválido |
| 3 | banco ausente ou em versão errada |
| 4 | trava ocupada: outra rodada usa o mesmo banco |
| 5 | rodada parcial (consulta com erro, pendente ou pulada) |
| 6 | `saude verificar`: problema achado e avisado (alerta entregue ou já enviado dentro da janela) |
| 130 | interrompida (Ctrl+C) |

### Testes

```bash
python -m pytest -q
```

Sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente, bloqueia conexões e falha se o `urllib` ou o `smtplib` reais forem chamados. O Slack e o SMTP dos testes são falsos em memória; o ciclo abre processos filhos de verdade (o próprio `python -m motim_crawler` e scripts curtos que falham, morrem por sinal ou passam do teto), e nenhum teste chama o `schtasks`. O HubSpot dos testes é um transporte falso em memória (`tests/hubspot_falso.py`) com respostas no formato da API de CRM v3. Os arquivos do Connections.csv e da CVM são gerados pelos testes no formato real (`tests/dados_importadores.py`). As fixtures são sintéticas, sem nome real.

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

**Formato lido:** linhas de aviso antes do cabeçalho (a primeira começa por "Notes:"), colunas `First Name`, `Last Name`, `URL`, `Email Address`, `Company`, `Position`, `Connected On`, data como `14 Nov 2026`, UTF-8 com ou sem BOM. A coluna `Email Address` é descartada na borda: o parser nem guarda o índice dela, e um teste prova que nenhum e-mail chega ao banco.

**O que prova:** a relação de 1º grau com o Gaba (evidência `relacao`, força forte, com a data da conexão), a chave forte pela URL e o nome, a empresa e o cargo declarados (evidências `cargo` e `empresa`, força média, com a data do export como data de referência e origem "export do Gaba"). **Não prova escola nem curso.**

**Decisão sobre quem só vem do export** (14/11/2026): pela regra dos dois gates, só a âncora de ex-aluno põe alguém no banco, então o export nunca cria pessoa.
- Quem já existe pela chave forte (ou pela canônica, sem outra chave forte) ganha a relação e as evidências.
- Quem não existe entra como **relação conhecida**, na tabela `relacoes_conhecidas`: só a chave do perfil, a data da conexão e a data do export, sem nome, empresa ou cargo. Não é pessoa, não está em lista nenhuma e por isso não chega a nenhum dos dois gates. Quando a descoberta cria a pessoa pela âncora, a relação guardada vira evidência dela na mesma transação.
- A relação vale por presença: quem estava num export e não está num export completo mais novo ganha `ausente_desde` (fim da relação com data). Export mais velho que o último não encerra ninguém nem recua datas. Perfil com lápide não fica guardado nem como relação.

### CVM (formulário de referência)

**Como baixar:** no portal de dados abertos da CVM (`dados.cvm.gov.br`), conjunto "Companhias Abertas: Documentos: Formulário de Referência (FRE)", baixe o zip do ano (`fre_cia_aberta_<ano>.zip`) e extraia o CSV dos administradores e conselheiros (`fre_cia_aberta_administrador_membro_conselho_fiscal_<ano>.csv`) em `data/importacoes/cvm/`. O `--ano` escolhe o arquivo.

**A conferir no layout atual da CVM:** o nome do arquivo, o separador (`;`), o encoding (`latin-1`), os nomes das colunas e o vocabulário de cargos ficam em `config/importadores.toml`, todos marcados "a conferir". Nada disso foi conferido num arquivo real: o portal não estava acessível quando o importador foi escrito. Antes do primeiro `--apply`, abra o CSV baixado, confira cada coluna mapeada e rode a simulação; coluna mapeada que falta no arquivo recusa a carga com o nome dela.

**Minimização:** só as colunas mapeadas são lidas. CPF, nascimento e endereço nunca entram, nem em memória; do texto de formação, só a frase que prova a âncora é gravada.

**O que prova:** a âncora de ex-aluno (evidência `escola_curso`, força forte) só quando o texto de formação tem, numa mesma frase, "Direito" ligado à USP ("Direito pela Universidade de São Paulo", "Faculdade de Direito da USP", "Largo de São Francisco") ou "Direito" com "Arcadas", sem Ribeirão Preto e sem a USP como empregadora (`evidencia.avaliar_ancora_conjunto`, sobre as regras de termos e evidência que já existiam). "Direito pela PUC-SP · MBA pela USP" não é âncora. Prova também o cargo estruturado e a empresa (força forte). A evidência aponta o arquivo, a linha, o CNPJ, o documento e a versão (`localizador`), com a data de referência do formulário em `fato_em`, separada da data da coleta.
- Com âncora e sem pessoa no banco: vira `candidato` na lista `direito_usp`, com a chave da CVM, nota e papel (pela tabela de correspondência de cargos do config; cargo fora dela é contado em `cargos_fora_da_tabela`, e o parser de cargo decide).
- Sem âncora: ignorado com motivo (`sem_ancora`), sem gravar nada; se a pessoa já existe pela chave da CVM ou pela canônica, só ganha evidência de cargo e empresa.
- Vale a última versão do formulário de cada companhia (`versao_superada` para as anteriores). O mesmo nome em companhias diferentes é contado (`nomes_em_mais_de_uma_companhia`), nunca fundido.

## Rodada diária agendada e alerta

Decisões de 14/11/2026: a descoberta roda todo dia na máquina do Felipe (Windows), pelo Agendador de Tarefas, com trava contra duas rodadas; o alerta de rodada parada ou de falha vai para o Slack da Motim, com menção ao Felipe, e o e-mail é a reserva; o alerta de "dias desde a última rodada ok" funciona mesmo quando a rodada nem começa, por um verificador independente; e nada abre janela de terminal na frente do Felipe. Os tetos, o prazo, a janela do alerta e os horários ficam no `config/agenda.toml`, com toda chave obrigatória.

### O ciclo (`ciclo`)

Roda as etapas do dia em ordem, cada uma atrás da sua guarda por pré-condição de dado:

| Etapa | Guarda | Hoje |
|---|---|---|
| `descoberta` | há consulta ativa no registro | roda `rodada --etapa descoberta --apply` |
| `enriquecimento` | há pessoa candidata | pulada, sem implementação |
| `repontuar` | nenhuma (com o banco vazio, termina ok com zero alterações) | roda `repontuar --apply` |
| `gate` | exclusões frescas do HubSpot: sem elas, a fila não é montada. Com `MOTIM_HUBSPOT_TOKEN`, sincroniza as exclusões antes de conferir | pulada, sem implementação |
| `confirmacao` | o gate deste ciclo terminou ok | pulada, sem implementação |

- **Simula por padrão:** avalia as guardas lendo o banco e mostra o que rodaria, sem gravar e sem abrir processo. Com `--apply`, roda.
- **Cada etapa deixa uma linha em `rodadas`**, inclusive a pulada e a que não rodou. A etapa implementada grava a própria rodada; a linha que o ciclo grava leva `escopo = 'ciclo'`, o motivo em `erro` e a situação em `parametros`. Pulada (pela guarda ou por falta de implementação) e "não rodou" ficam `parcial`, **nunca `ok`**. As etapas do ciclo são as do vocabulário da tabela, então não houve migração.
- **Teto de tempo:** a etapa implementada roda num processo filho, com teto por etapa e teto total do ciclo. Passou do teto, o filho é morto e a linha dele vira `interrompida`, com o motivo.
- **Falha para o ciclo:** código diferente de 0 e de 5, código negativo, morte por sinal e teto estourado são falha. As etapas seguintes ficam gravadas como "não rodou" e o ciclo sai com 1 (5 se alguma etapa terminou parcial, 0 se tudo o que rodou terminou ok). Etapa que termina com 0 sem gravar a rodada também é falha.
- **Ctrl+C** grava a etapa em curso como `interrompida` e sai com 130.
- **Trava:** o ciclo segura `<banco>.ciclo.lock` do começo ao fim (um segundo ciclo sai com 4) e pega a trava do banco só por instantes, para gravar; ela fica livre para o filho.

### O verificador (`saude verificar`)

Agendado à parte, como uma segunda tarefa, para alertar mesmo quando o ciclo nem começa. Só lê o banco e alerta quando:

- a última rodada `ok` (pelo `terminada_em`) passou do prazo, 36 horas por padrão; qualquer outro status não conta como sinal de vida;
- não há nenhuma rodada `ok`;
- alguma rodada terminou `abortada` ou `interrompida` depois da última ok (a falha não fica escondida por uma etapa pulada ou por uma ok anterior do mesmo ciclo);
- há rodada `em_andamento` há mais que o teto (6 horas por padrão, maior que o teto total do ciclo);
- o banco não abre.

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

## Estrutura

```
src/motim_crawler/
  __main__.py      python -m motim_crawler
  cli.py           comandos init, status, rodada, repontuar, abordado, hubspot, importar, ciclo, saude, agenda
  banco.py         abertura (mode=rw), migrações por PRAGMA user_version
  migracoes/       0001_inicial.sql a 0004_importadores.sql (migração aplicada não se edita)
  rodada.py        motor de rodada, rodadas órfãs, resumo
  ciclo.py         ciclo diário: etapas em ordem, guardas, processo filho com teto, uma linha por etapa
  saude.py         verificador independente: prazo da última rodada ok, falha, rodada travada
  alerta.py        Slack com prova de entrega, e-mail de reserva, janela sem repetição
  agenda.py        lançador sem janela e XML das tarefas do Agendador de Tarefas do Windows
  agenda_config.py leitura do config/agenda.toml
  etapas.py        descoberta (gate de entrada no banco) e repontuar
  fila.py          gate de entrada na fila (elegivel_para_abordar), status_a_gravar e a leva com teto por empresa
  abordagem.py     marcar_abordado (pura) e a gravação da abordagem com o id do HubSpot
  hubspot/         cliente HTTP (cliente.py), config (config.py), exclusões (exclusoes.py), criação na abordagem (abordagem.py)
  adaptadores.py   protocolos de adaptador (termo e conjunto inteiro) e erros com tipo
  importadores/    Connections.csv (connections.py), CVM (cvm.py), leitura estrita (leitura.py), peças comuns (comum.py), config (config.py)
  relacoes.py      relações conhecidas: o 1º grau do Gaba por presença no export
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
config/importadores.toml  pisos, limites e o layout da CVM, a conferir (versionado, sem dado de pessoa)
config/agenda.toml   tetos do ciclo, prazo do verificador, janela do alerta e horários das tarefas (versionado, sem segredo)
tests/             suíte pytest
```

## Banco

SQLite local, com `PRAGMA foreign_keys=ON`, tabelas `STRICT` e CHECK em todo vocabulário fechado. O esquema está na versão 4 (`PRAGMA user_version`, conferido na largada de todo comando):

- `0001_inicial.sql`: o esquema inicial.
- `0002_hubspot_crm.sql`: `abordado_em` e `hubspot_id` em `pessoa_lista` (só se preenchem juntos, e a data só anda para a frente) e a tabela `transicoes_lista`. O tipo `hubspot` já estava no CHECK de `identificadores` desde a 0001.
- `0003_hubspot_integracao.sql`: `empresa_chave` e `hubspot_id` em `exclusoes`, a tabela `sincronizacoes_exclusoes` (uma linha por sincronização que deu certo) e a tabela `hubspot_abordagens` (intenção de abordagem, gravada antes de chamar a API).
- `0004_importadores.sql`: a etapa `importacao` em `rodadas`; a prova `relacao`, o `localizador` e a `ref_origem` (que entra na chave de dedup) em `evidencias`; a tabela `relacoes_conhecidas`; o índice da chave canônica; e o que a CVM e o export provam na tabela `fontes`. Ela recria `rodadas` e `evidencias`, então começa com `-- motim: foreign_keys=off`: o aplicador desliga as chaves estrangeiras só durante ela, confere com `PRAGMA foreign_key_check` antes do COMMIT (desfaz tudo se houver órfã) e religa, como manda a documentação do SQLite. A sequência do AUTOINCREMENT é preservada.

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
| `lapides` | HMAC da chave de quem pediu para sair ou foi eliminado |
| `exclusoes` | pessoa ou empresa a não abordar, com a data da sincronização |
| `listas` e `pessoa_lista` | listas de afinidade e o status da pessoa em cada uma, com a data da abordagem e o id do HubSpot |
| `transicoes_lista` | mudança de status ou abordagem numa lista, gravada por gatilho |
| `sincronizacoes_exclusoes` | sincronização de exclusões do HubSpot que deu certo, com os totais |
| `hubspot_abordagens` | intenção de abordagem no HubSpot, com o id do contato e do negócio a cada passo |
| `relacoes_conhecidas` | perfil do export do Gaba (1º grau), com ou sem pessoa no banco: só a chave e as datas |

## Próximos passos

- Cliente da Brave Search API atrás de `AdaptadorFonte`, com teto por rodada e erros com tipo.
- Registro de consultas versionado (definição sem nomes) e carga validada.
- Importadores: conferir o layout da CVM num arquivo real (colunas, encoding, separador, vocabulário de cargos, data de referência) e o formato do Connections.csv num export real do Gaba; ajustar os pisos ao volume real; ler o zip da CVM direto, conferindo a integridade; casamento aproximado de nome (o nome civil da CVM difere do nome curto do LinkedIn) e fusão; lápide também pela chave da CVM; a relação com o Gaba na nota (o componente `relacao` ainda está sem insumo); importador do Sales Navigator.
- HubSpot: importar as abordagens já feitas (com data, ou sem data, que conta como dentro da janela); preencher `propriedade_origem` quando o admin criar a propriedade.
- Etapas de enriquecimento, gate (grava pelo `status_a_gravar` o que `elegivel_para_abordar` decidir) e confirmação.
- Ciclo diário: quando essas etapas existirem, ligar o comando de cada uma em `ETAPAS_CICLO` (`ciclo.py`), que hoje as grava como "pulada, sem implementação".
- Exclusão por empresa pela chave canônica também nas exclusões manuais (as do HubSpot já casam pela chave).
- Fusão de pessoas, conflitos de valor e histórico de cargos.
