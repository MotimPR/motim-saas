# motim-saas

Código da Motim. O primeiro módulo é o crawler do banco de dados de relacionamento: ele começa pelos ex-alunos da Faculdade de Direito da USP com peso de decisão em empresas.

- Toda mudança de código entra por pull request.
- A documentação, o desenho e as decisões ficam no vault (`MotimPR/vault-motim`), em `Tecnologia/`:
  - [Crawler de ex-alunos da Direito USP - proposta](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20proposta.md);
  - [Crawler de ex-alunos da Direito USP - lições do crawler de referência](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20li%C3%A7%C3%B5es%20do%20crawler%20de%20refer%C3%AAncia.md). Onde os dois divergem, vale este.
- Nenhum dado de pessoa entra neste repositório. O banco local, os relatórios por rodada e o `.env` ficam fora do git.

## O crawler (`src/motim_crawler/`)

Estado atual: regras puras, o banco SQLite, a CLI, o protocolo de adaptador de fonte, o **cliente do HubSpot** (exclusões e criação na abordagem, ver [Integração com o HubSpot](#integração-com-o-hubspot)) os **importadores de conjunto inteiro**: o Connections.csv do Gaba e o formulário de referência da CVM (ver [Importadores](#importadores-connectionscsv-e-cvm)), a **conferência pelo Cowork**: a lista diária de perfis para conferir na conta do Gaba e a importação do resultado (ver [Conferência pelo Cowork](#conferência-pelo-cowork)), e o **enriquecimento**, que move pessoas de `candidato` para `em_analise` (ver [Enriquecimento](#enriquecimento)). O cliente da Brave entra pelo PR da F0; os provedores de IA e o cliente HTTP do Apollo ainda não existem: o enriquecimento tem só as interfaces deles.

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

Copie `.env.example` para `.env` (fora do git e fora do vault). A única chave de API usada hoje é `MOTIM_HUBSPOT_TOKEN`, e só pelos comandos do HubSpot com `--apply` (e pela simulação da sincronização, que lê). `MOTIM_LAPIDE_SEGREDO` só é exigido quando houver lápide no banco.

```bash
python -m motim_crawler init                  # simula: mostra onde criaria e que migrações aplicaria
python -m motim_crawler init --apply          # cria data/motim.db e aplica as migrações
python -m motim_crawler status                # contagem por status, fila de abordagem, rodadas abertas
python -m motim_crawler rodada --etapa descoberta              # simula: consultas e chamadas estimadas
python -m motim_crawler rodada --etapa descoberta --apply      # grava (sem adaptador, as consultas ficam puladas)
python -m motim_crawler rodada --etapa enriquecimento          # simula: quantos atingiriam o critério, quantos iriam à IA, zero chamadas
python -m motim_crawler rodada --etapa enriquecimento --apply  # grava, só com as regras (página, IA e Apollo desligados)
python -m motim_crawler rodada --etapa enriquecimento --fonte pagina_web --apply   # abre as páginas fora do LinkedIn (GET simples)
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
python -m motim_crawler cowork gerar --data 2026-11-16            # simula a lista do dia do Cowork
python -m motim_crawler cowork gerar --data 2026-11-16 --apply    # grava a lista e o CSV em data/cowork/
python -m motim_crawler cowork importar --arquivo data/cowork/cowork-direito_usp-2026-11-16.csv            # simula
python -m motim_crawler cowork importar --arquivo data/cowork/cowork-direito_usp-2026-11-16.csv --apply    # grava, tudo ou nada
```

O `abordado` só aceita quem está `confirmado` e elegível na lista. O id do contato vem de fora (`--hubspot-id`, para quem já foi criado à mão) ou da API (`--criar-no-hubspot`). Com `--apply`, grava a data e o id na linha da lista, o id em `identificadores` e a transição em `transicoes_lista`, numa transação só.

Opções úteis: `--db <caminho>` (ou `MOTIM_DB`), `--config-hubspot <caminho>` (ou `MOTIM_HUBSPOT_CONFIG`; padrão `config/hubspot.toml`), `--config-importadores <caminho>` (ou `MOTIM_IMPORTADORES_CONFIG`; padrão `config/importadores.toml`), `--fonte <codigo>` (fonte desligada só roda quando nomeada), `--teto-chamadas N` (o que passar do teto fica pendente).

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
| 130 | interrompida (Ctrl+C) |

### Testes

```bash
python -m pytest -q
```

Sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente, bloqueia conexões e falha se o `urllib` real for chamado. O HubSpot dos testes é um transporte falso em memória (`tests/hubspot_falso.py`) com respostas no formato da API de CRM v3. O enriquecimento usa um transporte de páginas falso (`tests/paginas_falsas.py`), uma IA falsa e uma que falha se for chamada (`tests/ia_falsa.py`) e uma busca do Apollo falsa (`tests/apollo_falso.py`).

**Lacuna da migração 0006, temporária.** A 0006 é do PR da Brave, ainda aberto, e este PR trouxe a 0007. O `banco.py` continua recusando buraco na numeração; só os testes preenchem a lacuna com uma 0006 vazia (`tests/conftest.py`, fixture `lacuna_0006`). Os testes que dependem disso levam o marcador `aguarda_0006`. Quando a 0006 entrar na main, a fixture para de agir sozinha e pode ser apagada junto com o marcador, e o teste da trava entre processos volta a chamar `python -m motim_crawler`. Os arquivos do Connections.csv e da CVM são gerados pelos testes no formato real (`tests/dados_importadores.py`). As fixtures são sintéticas, sem nome real.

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

## Conferência pelo Cowork

Decisões de 13 e 14/11/2026: a conferência perfil a perfil é feita pelo **Cowork, na conta do LinkedIn do Gaba, com o Gaba revisando**. É uma etapa supervisionada, fora do código do crawler: o crawler só gera a lista de trabalho e importa o resultado. **Nenhum código do crawler abre o LinkedIn.**

### O fluxo diário

1. **Gerar** (`cowork gerar --data AAAA-MM-DD --apply`): grava a lista do dia na tabela `conferencias` e escreve `data/cowork/cowork-<lista>-<data>.csv` (fora do git e do vault), de forma atômica. Sem `--apply`, só mostra quem entraria.
2. **Conferir:** o Cowork abre cada URL na conta do Gaba e preenche as colunas de resultado; o Gaba revisa linha a linha antes de devolver o arquivo.
3. **Importar** (`cowork importar --arquivo <csv> --apply`): grava o resultado numa transação só, como rodada da etapa `confirmacao`, com o resumo em `data/relatorios/`. Sem `--apply`, roda tudo numa cópia do banco em memória e mostra o que faria.

### A lista do dia

- **10 perfis por dia, sempre nesta ordem:** primeiro até 3 reconfirmações de cargo de quem vai receber mensagem, depois as confirmações novas pela nota. A divisão e o total ficam em `cowork.CAPACIDADE_DIARIA` (decisão 13/11/2026). Sem reconfirmação pendente, as vagas vão para os novos; a sobra dos novos não vai para as reconfirmações, porque a leva leva no máximo uma pessoa por reconfirmação do dia.
- **Reconfirmar:** quem já foi confirmado na lista e passaria na fila de abordagem em tudo, menos na validade do cargo (60 dias), na ordem da leva (nota e teto por empresa). A sincronia das exclusões não pesa na escolha: a abordagem confere de novo.
- **Confirmar:** quem ainda não foi confirmado, pela nota (maior primeiro, sem nota no fim, empate pelo id). Fica de fora quem dispara um veto que a conferência não resolve: exclusão, veto permanente, cargo fora do recorte, negociação aberta ou abordagem dentro da janela.
- Só entra quem tem perfil do LinkedIn conhecido. Quem já está numa lista em aberto não entra de novo, e quem teve conferência sem efeito (inconclusivo, perfil que não abriu, ou confirmação sem cargo e empresa) fica fora até chegar evidência nova de outra fonte.
- **Idempotente:** gerar de novo a mesma data devolve a mesma lista e reescreve o mesmo arquivo, sem acrescentar ninguém. Não se gera lista para uma data que já passou.

### O arquivo

Uma linha por pessoa, só com o necessário: `data`, `pessoa_id` (o id interno), `tipo` (`reconfirmar` ou `confirmar`), `url_perfil`, `conferir` (o que olhar), `cargo_declarado`, `empresa_declarada` e `declarado_em` (o que o banco já sabe, para comparar), e as colunas vazias de resultado. Nada de nome, e-mail, telefone ou trecho longo. UTF-8 com BOM, para a planilha do Windows ler os acentos.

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
| confirmar, `não confere` | descarte com o motivo próprio: `ribeirao_preto_confirmada`, `nao_usp`, `outro_curso` (curso que não é Direito, ou outra unidade da USP) ou `so_pos`. Sem motivo, a linha é erro e nada é descartado |
| reconfirmar, `confere` (cargo igual) | atualiza a data da última conferência do cargo; quem estava em `a_confirmar` por cargo desatualizado volta a `confirmado`. Cargo ou empresa preenchidos têm de repetir o que o banco sabe |
| reconfirmar, `não confere` (cargo mudado) | grava o cargo e a empresa novos (papel e nota recalculados) e reabre o gate pela regra que já existe: `a_confirmar` (cargo desatualizado) ou `pausado` (posição nova fora do perfil). A data não muda |
| `inconclusivo` ou `perfil não abriu` | soma tentativa; não muda a data nem o status e nunca descarta. A pessoa sai da lista diária até chegar evidência nova |

A data de conferência só muda com conferência bem-sucedida. Status que mudou desde a geração (descartado, pausado, estacionado) não é atropelado: fica só a evidência.

**Validação, tudo ou nada.** Valor fora da lista, resultado vazio ou combinação incoerente é erro da linha, contado e listado; com qualquer erro, nada é gravado. O arquivo é recusado inteiro se misturar datas, se tiver pessoa que não está em aberto na lista daquela data, pessoa repetida, tipo diferente do gerado, ou se faltar alguém da lista. Uma lista já importada não se importa de novo.

### Rampa

O total diário é teto, não meta. **Não há subida automática:** subir é decisão manual do Felipe, depois de algumas semanas sem aviso do LinkedIn, e entra trocando `CAPACIDADE_DIARIA` por pull request.

### Risco registrado

O Cowork é **automação na conta pessoal do LinkedIn do Gaba**, que é o canal do outbound: há risco de aviso ou restrição da conta. O risco foi aceito por decisão do Felipe (14/11/2026) e fica registrado aqui, com as salvaguardas combinadas: o Gaba revisa cada linha, o volume fica em 10 perfis por dia e a rampa só sobe depois de algumas semanas sem aviso do LinkedIn. Todo aviso recebido deve ser anotado, porque é ele que decide a rampa. O crawler continua sem nenhum código que abra o LinkedIn.

## Enriquecimento

Etapa 2 do pipeline (passo 3 das fases da proposta): move pessoas de `candidato` para `em_analise`. Nada aqui descarta ninguém. Decisões que ela segue: só graduação (4), exterior como rótulo (5), IA só no ambíguo (6), GET simples fora do LinkedIn (11) e zero crédito no Apollo (14), todas de 13/11/2026.

**Ordem, do barato ao caro.**

1. Exclusão (pessoa ou empresa, pela chave canônica) e lápide são conferidas na entrada. Quem tem uma delas não abre página, não vai à IA nem ao Apollo; as regras sobre o que já está guardado rodam igual.
2. Página fora do LinkedIn (`paginas/`), só para as URLs que já estão nas evidências, e só com a fonte `pagina_web` ligada ou nomeada em `--fonte`.
3. Regras sobre todos os trechos guardados e os blocos das páginas.
4. IA só no ambíguo, e só se a regra não achou a graduação.
5. Setor e porte pelo Apollo sem crédito, com a fonte `apollo` ligada ou nomeada.

**Regras (`formacao.py`, `pais.py`, `papel.py`).**

- O trecho é cortado em cláusulas (separadores, fins de frase e cada novo termo de nível). Escola e curso só se ligam dentro de uma cláusula: "Direito pela PUC-SP · MBA pela FEA-USP" não vira âncora, nem "Bacharel em Direito pela PUC e Mestre em Direito pela USP".
- Escola, curso, unidade e ano só valem com o termo literal no trecho, gravado junto (CHECK no banco). Papel sai do cargo e época (a década) do ano: são os deriváveis.
- Nível por regra: o termo mais específico da cláusula decide (LL.M., doutorado, mestrado, pós, graduação); sem termo, graduação presumida, sem termo gravado. "Mestre em Direito pela USP" não prova graduação. Pós, mestrado, doutorado e LL.M. ficam em `formacoes` com `qualifica = 0` e motivo `so_pos`, e nunca viram evidência de escola e curso (que contaria no gate).
- A USP como empregadora ("Professor Titular da Faculdade de Direito da USP") não prova formação. "Ribeirão Preto" sozinho não é unidade.
- País em ISO de duas letras, só da localidade declarada ("Localidade:", "Location:", "baseado em" ou o segmento "Cidade, Estado, País"), lida do fim para o começo. "Universidade de São Paulo" não é cidade. Países em conflito ficam não cobertos.
- Cada campo tem três estados: sem linha em `campos_enriquecimento` é nunca avaliado; `nao_coberto` é avaliado sem resposta, com motivo; `erro` é falha de fonte ou de IA, com motivo.

**Critério de saída.** `CRITERIO_EM_ANALISE` (em `enriquecimento.py`): a graduação em Direito na USP provada por cláusula literal, pela regra ou pela IA conferida (escola `usp`, curso `direito`, nível `graduacao`). Hipótese, a revisar depois da F0. Abaixo dele, a pessoa continua `candidato` e soma uma tentativa; no teto (`TETO_TENTATIVAS_ENRIQUECIMENTO`, 3) vai para `a_confirmar` com `falta_curso` (`MOTIVO_NO_TETO`), um motivo transitório que já existia. Erro de fonte ou de IA, bloqueio da fonte e resposta truncada não somam tentativa. Quem dependia de página ou IA e não coube no teto de chamadas fica pendente, sem gravar nada.

**Página fora do LinkedIn (`paginas/`).**

- Nunca LinkedIn: o host é conferido com sufixo exato antes de qualquer pedido.
- O robots.txt de cada host é lido antes, com `urllib.robotparser`, e obedecido para o `MotimCrawler`; ilegível conta como proibido. O `Crawl-delay` dele vira o intervalo do host.
- Sem navegador, sem fallback e sem seguir redirecionamento. Para no primeiro 403 ou 429 (e na página de bloqueio com 200) e desliga a fonte na rodada. Redirecionamento para outro domínio ou para a raiz é inconclusivo; 404 é "cargo a reverificar".
- User-Agent `MotimCrawler/<versão> (crawler de pesquisa da Motim; respeita robots.txt)`, timeout de 10 s, teto de 50 páginas e 20 MB por rodada, 1 MB por página, 3 páginas por host.
- O JSON-LD `Person` (`alumniOf`, `jobTitle`, `worksFor`) sai antes de limpar o HTML e só vale sem redirecionamento e com o nome da pessoa. No texto, escola e curso só valem no bloco do nome (a seção do título com o nome, ou o parágrafo).
- A evidência é o trecho literal, com URL, domínio e data, da fonte `pagina_web` (força fraca, desligada até a precisão ser medida). Página já lida não é pedida de novo.

**IA (`ia.py`).** Neste PR não há provedor nenhum: só o protocolo `ClienteIA` e os falsos dos testes. O provedor escolhido tem de ser pago e não treinar com o dado, ou ser um modelo local.

- Vai à IA só a cláusula com escola e curso soltos (sem o par ligado), de fonte com `ia_permitida`, sem cara de injeção de prompt ("ignore as instruções"), no máximo duas por pessoa.
- Máscara em duas camadas antes de sair: e-mail, CPF, número da OAB (até 6 dígitos) e telefone; depois o nome conhecido, cada termo, sem acento e as iniciais. Lugares como "São Paulo" ficam, para a escola sobreviver.
- O pedido tem só as instruções e o trecho cercado por delimitadores, com o de fechamento neutralizado dentro do texto. Nunca a consulta de origem, a URL ou o nome.
- A resposta é um JSON com chaves exatas e valores de enumeração fechada. A regra confere o termo citado no trecho, no vocabulário do valor e, para escola e curso, na mesma cláusula; sem isso, o campo fica não coberto e conta como invenção.
- A resposta crua vai para `respostas_ia` antes de qualquer campo derivado. Desfechos: válida, inválida (gasta tentativa), transitório e truncada (não gastam), erro de conta (aborta a rodada).
- A fração de pessoas que foi à IA fica no resultado da rodada (`fracao_ia`), com as invenções e as cláusulas com cara de injeção.

**Apollo (`apollo.py`).** Só a interface da busca de empresas, que não gasta crédito, e um falso nos testes. A empresa só vale com a chave canônica igual à da pessoa; nunca a mais parecida. Um teste garante que nenhum método de revelar e-mail ou de enriquecer pessoa existe.

## Estrutura

```
src/motim_crawler/
  __main__.py      python -m motim_crawler
  cli.py           comandos init, status, rodada, repontuar, abordado, hubspot, importar, cowork
  banco.py         abertura (mode=rw), migrações por PRAGMA user_version
  migracoes/       0001_inicial.sql a 0007_enriquecimento.sql, com a 0006 no PR da Brave (migração aplicada não se edita)
  rodada.py        motor de rodada, rodadas órfãs, resumo
  etapas.py        descoberta (gate de entrada no banco) e repontuar
  enriquecimento.py  etapa 2: de candidato para em_analise, com o critério e o teto de tentativas
  formacao.py      cláusulas, nível (só a graduação qualifica) e campos literais de formação
  pais.py          país declarado no trecho, em ISO
  paginas/         GET simples fora do LinkedIn: transporte (transporte.py), conduta (cliente.py), JSON-LD e bloco do nome (extrator.py)
  ia.py            interface da IA, máscara, delimitadores, enumeração fechada e citação conferida
  apollo.py        interface da busca de empresas do Apollo sem crédito (setor e porte)
  fila.py          gate de entrada na fila (elegivel_para_abordar), status_a_gravar e a leva com teto por empresa
  cowork.py        lista do dia do Cowork (reconfirmações e novos) e importação do resultado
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
tests/             suíte pytest
```

## Banco

SQLite local, com `PRAGMA foreign_keys=ON`, tabelas `STRICT` e CHECK em todo vocabulário fechado. O esquema vai para a versão 7 (`PRAGMA user_version`, conferido na largada de todo comando) quando a 0006 do PR da Brave entrar; até lá, só os testes rodam, com a lacuna preenchida:

- `0001_inicial.sql`: o esquema inicial.
- `0002_hubspot_crm.sql`: `abordado_em` e `hubspot_id` em `pessoa_lista` (só se preenchem juntos, e a data só anda para a frente) e a tabela `transicoes_lista`. O tipo `hubspot` já estava no CHECK de `identificadores` desde a 0001.
- `0003_hubspot_integracao.sql`: `empresa_chave` e `hubspot_id` em `exclusoes`, a tabela `sincronizacoes_exclusoes` (uma linha por sincronização que deu certo) e a tabela `hubspot_abordagens` (intenção de abordagem, gravada antes de chamar a API).
- `0004_importadores.sql`: a etapa `importacao` em `rodadas`; a prova `relacao`, o `localizador` e a `ref_origem` (que entra na chave de dedup) em `evidencias`; a tabela `relacoes_conhecidas`; o índice da chave canônica; e o que a CVM e o export provam na tabela `fontes`. Ela recria `rodadas` e `evidencias`, então começa com `-- motim: foreign_keys=off`: o aplicador desliga as chaves estrangeiras só durante ela, confere com `PRAGMA foreign_key_check` antes do COMMIT (desfaz tudo se houver órfã) e religa, como manda a documentação do SQLite. A sequência do AUTOINCREMENT é preservada.
- `0005_cowork.sql`: a tabela `conferencias` (lista do dia do Cowork, uma pendente por pessoa), a fonte `cowork` e os motivos de descarte pela âncora `nao_usp`, `so_pos` e `outro_curso`. Para acrescentar motivo ao CHECK, recria `pessoas` e `pessoa_lista` pelo mesmo procedimento da 0004, com os gatilhos, os índices e a sequência preservados.
- `0006`: do PR da Brave (etapa `sondagem`, registro de consultas, cota e sondagem), ainda fora da main.
- `0007_enriquecimento.sql`: a fonte `pagina_web` (força fraca, desligada) e as tabelas `enriquecimentos`, `campos_enriquecimento`, `formacoes` e `respostas_ia`. Só acrescenta: não recria tabela nenhuma nem depende do que a 0006 muda. Motivo novo não entra (o teto usa `falta_curso`).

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
| `conferencias` | pessoa numa lista do dia do Cowork: tipo, ordem, estado, resultado e tentativas |
| `enriquecimentos` | pessoa avaliada pelo enriquecimento: tentativas e desfecho da última avaliação |
| `campos_enriquecimento` | pessoa e campo (escola, curso, unidade, ano, nível, papel, época, país, setor, porte): estado, valor, termo literal, origem e motivo |
| `formacoes` | cláusula que liga a USP ao Direito, com o nível; só a graduação qualifica, a pós leva `so_pos` |
| `respostas_ia` | resposta crua da IA, gravada antes dos campos derivados, com o desfecho |

## Próximos passos

- Cliente da Brave Search API atrás de `AdaptadorFonte`, com teto por rodada e erros com tipo.
- Registro de consultas versionado (definição sem nomes) e carga validada.
- Importadores: conferir o layout da CVM num arquivo real (colunas, encoding, separador, vocabulário de cargos, data de referência) e o formato do Connections.csv num export real do Gaba; ajustar os pisos ao volume real; ler o zip da CVM direto, conferindo a integridade; casamento aproximado de nome (o nome civil da CVM difere do nome curto do LinkedIn) e fusão; lápide também pela chave da CVM; a relação com o Gaba na nota (o componente `relacao` ainda está sem insumo); importador do Sales Navigator.
- HubSpot: importar as abordagens já feitas (com data, ou sem data, que conta como dentro da janela); preencher `propriedade_origem` quando o admin criar a propriedade.
- Etapa do gate (grava pelo `status_a_gravar` o que `elegivel_para_abordar` decidir), lendo os campos do enriquecimento.
- Enriquecimento: escolher o provedor de IA (pago e sem treino com o dado, ou modelo local) e escrever o cliente atrás de `ClienteIA`; o cliente HTTP do Apollo atrás de `BuscaEmpresasApollo`, com o endpoint sem crédito conferido; o contato institucional no User-Agent; ligar `pagina_web` depois de medir a precisão; levar as respostas cruas da IA e os campos para o expurgo; unificar `pais.py` com o `localidade.py` da Brave; conferir o critério de saída e o teto de tentativas depois da F0.
- Cowork: cancelar uma lista do dia que não volta (hoje a pendente segura a pessoa até a importação); alerta se o fluxo de conferências ficar em zero por dias.
- Exclusão por empresa pela chave canônica também nas exclusões manuais (as do HubSpot já casam pela chave).
- Fusão de pessoas, conflitos de valor e histórico de cargos.
