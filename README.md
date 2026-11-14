# motim-saas

Código da Motim. O primeiro módulo é o crawler do banco de dados de relacionamento: ele começa pelos ex-alunos da Faculdade de Direito da USP com peso de decisão em empresas.

- Toda mudança de código entra por pull request.
- A documentação, o desenho e as decisões ficam no vault (`MotimPR/vault-motim`), em `Tecnologia/`:
  - [Crawler de ex-alunos da Direito USP - proposta](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20proposta.md);
  - [Crawler de ex-alunos da Direito USP - lições do crawler de referência](https://github.com/MotimPR/vault-motim/blob/main/Tecnologia/Crawler%20de%20ex-alunos%20da%20Direito%20USP%20-%20li%C3%A7%C3%B5es%20do%20crawler%20de%20refer%C3%AAncia.md). Onde os dois divergem, vale este.
- Nenhum dado de pessoa entra neste repositório. O banco local, os relatórios por rodada e o `.env` ficam fora do git.

## O crawler (`src/motim_crawler/`)

Estado atual: **esqueleto sem rede**. Há regras puras, o banco SQLite, a CLI e o protocolo de adaptador de fonte. Não há cliente de API nenhum (Brave, Apollo, HubSpot, IA): eles entram nos próximos PRs, atrás do protocolo `AdaptadorFonte`.

Princípios que o código já segue:

- **Simulação por padrão.** Todo comando só simula; gravar ou chamar fonte exige `--apply`. A simulação abre o banco só para leitura e não chama adaptador nenhum (provado por teste).
- **Nenhuma pessoa some sem registro.** Status em vocabulário fechado; todo status fora da fila (descartado, estacionado, pausado, a confirmar) exige motivo da categoria certa, com CHECK no banco.
- **Dois gates separados.** Entrar no banco: só a âncora de ex-aluno descarta (escola e curso no trecho, perfil de verdade, sem lápide); cargo, setor e escritório viram rótulo. Entrar na fila de abordagem: uma única função, `fila.elegivel_para_abordar(pessoa, lista)`. Alargar o banco não alarga a fila.
- **O HubSpot é o CRM; o banco local só descobre e qualifica** (decisão de 13/11/2026). A pessoa entra no HubSpot só quando é abordada; daí em diante o relacionamento mora lá, e o banco guarda a ligação por id e a data da abordagem. `confirmado` é o fim da linha: nenhuma etapa muda esse status por conta própria, exceto a reconfirmação de cargo (para `pausado` ou `a_confirmar`), regra que mora em `fila.status_a_gravar`.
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

Copie `.env.example` para `.env` (fora do git e fora do vault). Neste PR nenhuma chave de API é usada. `MOTIM_LAPIDE_SEGREDO` só é exigido quando houver lápide no banco.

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
```

O `abordado` só aceita quem está `confirmado` e elegível na lista. Ainda não há cliente do HubSpot: o id do contato vem de fora (importação manual ou este comando). Com `--apply`, grava a data e o id na linha da lista, o id em `identificadores` e a transição em `transicoes_lista`, numa transação só.

Opções úteis: `--db <caminho>` (ou `MOTIM_DB`), `--fonte <codigo>` (fonte desligada só roda quando nomeada), `--teto-chamadas N` (o que passar do teto fica pendente).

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

Sem rede e sem credencial: uma fixture automática apaga as chaves do ambiente e bloqueia conexões. As fixtures são sintéticas, sem nome real.

## Estrutura

```
src/motim_crawler/
  __main__.py      python -m motim_crawler
  cli.py           comandos init, status, rodada, repontuar, abordado
  banco.py         abertura (mode=rw), migrações por PRAGMA user_version
  migracoes/       0001_inicial.sql, 0002_hubspot_crm.sql (migração aplicada não se edita)
  rodada.py        motor de rodada, rodadas órfãs, resumo
  etapas.py        descoberta (gate de entrada no banco) e repontuar
  fila.py          gate de entrada na fila (elegivel_para_abordar), status_a_gravar e a leva com teto por empresa
  abordagem.py     marcar_abordado (pura) e a gravação da abordagem com o id do HubSpot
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
tests/             suíte pytest
```

## Banco

SQLite local, com `PRAGMA foreign_keys=ON`, tabelas `STRICT` e CHECK em todo vocabulário fechado. O esquema está na versão 2 (`PRAGMA user_version`, conferido na largada de todo comando):

- `0001_inicial.sql`: o esquema inicial.
- `0002_hubspot_crm.sql`: `abordado_em` e `hubspot_id` em `pessoa_lista` (só se preenchem juntos, e a data só anda para a frente) e a tabela `transicoes_lista`. O tipo `hubspot` já estava no CHECK de `identificadores` desde a 0001.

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

## Próximos passos

- Cliente da Brave Search API atrás de `AdaptadorFonte`, com teto por rodada e erros com tipo.
- Registro de consultas versionado (definição sem nomes) e carga validada.
- Importadores: export do LinkedIn do Gaba, exclusões do HubSpot, CVM.
- Cliente do HubSpot: criar o contato na abordagem e devolver o id que hoje vem de fora; importar as abordagens já feitas (com data, ou sem data, que conta como dentro da janela).
- Etapas de enriquecimento, gate (grava pelo `status_a_gravar` o que `elegivel_para_abordar` decidir) e confirmação.
- Exclusão por empresa pela chave canônica de empresa (hoje compara o texto exato).
- Fusão de pessoas, conflitos de valor e histórico de cargos.
