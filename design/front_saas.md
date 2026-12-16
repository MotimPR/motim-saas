# Front do SaaS da MOTIM: casca e módulo Presença em IA

> Última atualização: 16/12/2026, seção 3: o app lê só por funções do banco (decisão do Felipe, MOT-419).
> 16/12/2026, seção 3 alinhada à migração da PR do banco (quem é membro exige identidade do Google).
> 16/12/2026, respostas do Felipe à seção 5: a primeira lista de membros é só ele; o endereço é `saas.motim.cc`, no ar desde 16/12.
> 16/12/2026, decisão do Felipe pelo caminho B (seção 2): as sete perguntas em React, lendo do banco a leitura calculada pelo Python.
> 16/12/2026, criação (MOT-417). Desenho das telas da primeira versão do front, com o protótipo em `design/front_saas_prototipo.html`.

O SaaS da MOTIM (PRD no vault-motim, `Produto/PRD do SaaS da MOTIM - visão única e módulos.md`) junta quatro módulos: Cockpit de pré-vendas, Presença em IA, Links de PR e Radar de pautas. Até aqui não havia front: só o painel do monitor de GEO, um HTML gerado a cada rodada e guardado como artefato do GitHub.

**Decisões do Felipe em 16/12/2026 (MOT-417):**

- banco de todos os módulos: o Supabase, no mesmo projeto do banco central;
- login: o do Supabase, com a conta Google @motim.cc, e as permissões por pessoa guardadas no banco;
- app React (Vite) no Cloudflare Pages, lendo o Supabase direto, sem servidor próprio;
- começa pela casca (login, menu dos módulos, layout) com o módulo Presença em IA funcionando.

## 1. Telas da primeira versão

| Tela | Quem vê | O que tem |
|---|---|---|
| Entrar | quem não está logado | logo, uma frase do que é, botão "Entrar com o Google", aviso "só contas @motim.cc" |
| Sem acesso | conta logada que não é @motim.cc ou não está na lista do time | quem está logado, o motivo e o que fazer ("peça acesso ao Felipe"), botão "Sair" |
| Casca | membro do time | barra do topo, menu dos módulos e a área do módulo |
| Presença em IA | membro do time | o painel de GEO da última rodada, dentro da casca |
| Módulo sem tela | membro do time | nome do módulo, uma frase do que ele vai fazer e onde está o trabalho hoje |

O protótipo mostra as cinco, com dados de demonstração. Para abrir:

```bash
python tests/geo_demo.py ../geo-trabalho/demo
PYTHONPATH=src python -m motim_crawler.geo painel --dados ../geo-trabalho/demo/dados --pools ../geo-trabalho/demo/pools --saida ../geo-trabalho/demo/painel-demo.html --aviso "Dados de demonstração, inventados."
python -m http.server 8772 --bind 127.0.0.1 --directory ..
```

e abrir `http://127.0.0.1:8772/motim-saas-geo/design/front_saas_prototipo.html` (o nome da pasta do clone entra no caminho; `?painel=<caminho>` troca o painel mostrado). A faixa preta do topo e os links dela só existem no protótipo.

### 1.1 Entrar

- Fundo branco, logo da MOTIM em preto, título "SaaS da MOTIM" e a frase "Os dados de PR, GEO e pré-vendas do time, num lugar só."
- Um botão só, roxo da marca: "Entrar com o Google".
- Abaixo, em texto de apoio: "Só para contas @motim.cc."
- O login pede ao Google a conta do domínio `motim.cc` (parâmetro `hd`). Isso só filtra a escolha da conta; quem decide o acesso é o banco (seção 3).

### 1.2 Sem acesso

Duas situações, com texto próprio:

- **Conta de fora do domínio:** "Esta conta (fulano@gmail.com) não é da MOTIM. Entre com o seu e-mail @motim.cc."
- **Conta @motim.cc fora da lista do time:** "Sua conta ainda não está liberada. Peça acesso ao Felipe." Nenhum dado aparece; o banco devolve vazio para essa conta.

### 1.3 Casca

- **Barra do topo** (64 px, fundo branco, linha de baixo em `--cinza-claro`): logo da MOTIM à esquerda; no meio, nada; à direita, o nome da pessoa e um menu com "Sair".
- **Menu dos módulos** (coluna à esquerda, 232 px, fundo `--fundo-cinza`):
  - Presença em IA
  - Cockpit de pré-vendas (selo "em breve")
  - Links de PR (selo "em breve")
  - Radar de pautas (selo "em breve")
- O módulo aberto fica marcado com uma barra roxa à esquerda e texto em peso 700. Os módulos "em breve" abrem a tela do módulo sem tela (1.5), para o time saber o que vem.
- **Celular (abaixo de 768 px):** o menu vira um botão "Módulos" na barra do topo, que abre uma lista por cima da página.
- O endereço muda com o módulo (`/presenca-em-ia`, `/cockpit`, `/links-de-pr`, `/radar-de-pautas`), para dar para mandar o link.

### 1.4 Presença em IA

- Abaixo da barra, a linha do módulo: título "Presença em IA", a marca (hoje só MOTIM; vira um seletor quando houver cliente monitorado) e "Atualizado em 16/12/2026, rodada 16/12".
- O corpo são as sete perguntas da leitura guiada, com o mesmo visual e o mesmo texto do painel v2 (`design/painel_geo.md`), desenhadas em React (seção 2). A barra própria do painel (logo e data) não existe no app: a casca já mostra as duas coisas.
- No protótipo, essa área mostra o painel HTML de demonstração dentro de um quadro, só para dar a ideia do conteúdo; por isso o topo aparece repetido ali.

### 1.5 Módulo sem tela

Exemplo, Cockpit de pré-vendas:

- título e selo "em breve";
- "Fila do dia, follow-ups, copies e relacionamentos do time de pré-vendas, sobre o banco central.";
- "As telas de referência são as do Danilo (25/11/2026). O trabalho está no MOT-212."

## 2. Como o painel chega à casca

**Decisão do Felipe em 16/12/2026: caminho B.** O módulo Presença em IA é desenhado em React, lendo do banco a leitura que a rodada calcula. O caminho A (o HTML pronto no Storage privado, mostrado dentro da casca) ficou de fora.

Como o painel funciona hoje, medido no main `c55d069`:

- **O cálculo é do Python:** `painel.py`, `painel_leitura.py` e `estatistica.py` (cerca de 2.100 linhas, com testes) calculam, para cada recorte (período, conjunto de perguntas e IA), os números, as faixas de incerteza, os selos e as frases das sete perguntas. O resultado vai embutido na página como dados.
- **O desenho é do JavaScript da página:** `painel_pagina.html` (cerca de 200 funções) só escolhe o recorte pedido nos seletores e desenha seções, réguas, gráficos, tabelas e dicas.

No caminho B, essa divisão fica igual:

| Parte | Hoje | No app |
|---|---|---|
| Cálculo da leitura | Python, na rodada | o mesmo Python, na rodada; grava os dados de cada recorte em `geo.paineis` (um registro por marca e rodada, em JSON) |
| Desenho | JavaScript da página HTML | componentes React, um por seção (as sete perguntas, "Por onde começar", os seletores do topo e as tabelas) |
| Frases e selos | Python | Python; o React só mostra o texto que vem pronto, sem montar frase |

Consequências:

- **O cálculo continua num lugar só.** O React não refaz estatística nem frase; teste de tela compara o que aparece com os dados do registro.
- **O desenho existe em dois lugares enquanto o HTML estático continuar** (artefato da rodada). Ele sai quando o app estiver em uso; até lá, mudança de seção vale para os dois, e o teste de paridade (mesma rodada, mesmos números nas duas telas) fica na PR do app.
- **O trabalho cresce:** a PR do app passa de "casca e um quadro" para "casca e as sete seções em componentes". Vale dividir em duas: casca com a seção 1 ("As IAs falam da MOTIM?") e os seletores; depois as outras seis.
- As respostas brutas (rodadas, respostas e fontes) também entram no banco, para "Abra cada pergunta para ler o que a IA respondeu" e para os outros módulos.

## 3. Acesso e dados

Esboço para a PR do banco (a PR terá o desenho completo e a revisão adversarial).

- **Esquema `saas`:** a tabela `membros` (e-mail, nome, papel, ativo, desde quando) e a função `saas.e_membro()`, que devolve verdadeiro só para conta logada com identidade do Google, e-mail verificado pelo Google, @motim.cc e com linha ativa em `membros`. O e-mail confirmado da conta não basta: o projeto já tem contas por e-mail e senha. A migração está em `banco_central/migracoes/20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql`; a `saas_geo_2` (chave única de `respostas` com a hora da coleta), em `banco_central/migracoes/20261216200755_saas_geo_2_toda_coleta_em_respostas.sql`.
- **Esquema `geo`:** `rodadas`, `respostas` (com a linha inteira do `.jsonl` da rodada), `fontes` e `paineis` (rodada, versão do cálculo, leitura em JSON, gerado em).
- **Leitura:** toda tabela de `geo` e `saas` com regra de acesso por linha: só lê quem passa em `saas.e_membro()`. A chave pública do Supabase fica no navegador, então essa regra é a única barreira; o teste da PR tenta ler com uma conta de fora e com a chave pública direto na API.
- **Leitura só por funções (decisão do Felipe em 16/12/2026, MOT-419):** a conta logada não tem select direto em tabela nenhuma de `saas` e `geo`. O app lê só por `geo.listar_rodadas()` e `geo.ler_painel(marca, rodada)`, que devolvem zero linhas para quem não é membro, e chama `saas.e_membro()` para decidir entre a casca e a tela "Sem acesso". Assim, a estimativa de contagem do PostgREST não mostra nem o total de linhas a quem não é membro (achado 2 da revisão da PR 61). Migração `saas_geo_3_leitura_por_funcao` (MOT-422).
- **Escrita:** só a rodada agendada, com a chave de serviço como segredo do GitHub. Nenhuma tela escreve no `geo`.
  - **Como grava (PR 3a do MOT-418, decisões do Felipe em 16/12/2026):** `python -m motim_crawler.geo.banco`, num job próprio do `geo-monitor.yml` (`gravar`), grava a rodada em `rodadas`, `respostas` e `fontes` pela API do Supabase. Regra do Felipe: **tudo sempre é gravado no banco**. Toda coleta entra, com qualquer desfecho e o custo. A pergunta que ficou sem resposta (erro, falta de crédito, erro passageiro esgotado, motor parado, erro interno) vai num arquivo próprio da rodada (`<rodada>.falhas.jsonl`, no mesmo artefato) e entra em `respostas` com o desfecho, o motivo e o custo perdido, sem texto e sem fontes; quem lê conta como resposta só `recebida`, `truncada` e `recusada` (decisão do Felipe na revisão da #65). A reexecução de uma rodada vira outra linha, porque a chave única de `respostas` inclui a hora da coleta (migração `saas_geo_2`). Gravar de novo a mesma linha não duplica nem muda o que já está lá, e no fim o que foi gravado é lido de volta e conferido. Falha na gravação, ou linha que o banco não consegue guardar, deixa a execução vermelha.
  - **A chave:** uma `sb_secret_` só da rodada (segredo `SUPABASE_SECRET_KEY`), que vai só no cabeçalho `apikey`. Só o job `gravar` a recebe; ele roda só na `main` e não instala nada do PyPI. No plano gratuito do GitHub o segredo não fica preso à `main`, e quem tem escrita no repositório consegue lê-lo de outra branch: risco aceito pelo Felipe em 16/12/2026, com a chave revogável sozinha.
  - **Rodada já guardada:** o disparo manual "só gravar" grava rodadas que estão nos artefatos, sem chamar as IAs. Só entram artefatos de execução da `main`, com o arquivo de falhas de cada rodada. Fora da `main`, esse disparo fica vermelho sem gravar, e a rodada coletada fora da `main` avisa que não vai ao banco.
  - **`paineis`:** PR 3b, com a leitura do painel em JSON.
- **Cadastro:** só o Felipe inclui e tira pessoas de `membros` (primeira versão por SQL; tela de membros depois).
- **Primeira lista (decisão do Felipe, 16/12/2026):** só `felipe.morgan@motim.cc`, com o papel `admin`. Os outros papéis e o fechamento de módulo por papel ficam para quando a segunda pessoa entrar; até lá, todo membro vê todos os módulos.
- **Esquema `banco_central`:** não se mexe nesta frente.

## 4. Visual

- Design system da MOTIM v1.3.0 (`MotimPR/motim-design-system`, `fb49aaf`), pelo pacote npm numa versão fixa, sem cópia dos tokens (o app usa npm; a exceção do painel continua só no painel).
- Lato embutida, sem Google Fonts. Só tema claro.
- Botão principal em `--roxo-motim` com texto branco; texto em `--tinta`; linhas em `--cinza-claro`. `--cinza-texto` só a partir de 24 px.
- Foco visível em todo controle; a casca funciona só com o teclado (menu, sair, troca de módulo).
- Português, sem travessão, para público não técnico.

## 5. Decidido com o Felipe

1. **Painel no app:** caminho B (seção 2), 16/12/2026.
2. **Primeira lista de membros:** só `felipe.morgan@motim.cc`, papel `admin` (seção 3), 16/12/2026. Fechar módulo por papel fica para quando houver mais de uma pessoa.
3. **Endereço:** `saas.motim.cc`, um CNAME no DNS atual do motim.cc para o projeto `motim-saas` do Cloudflare Pages, no ar desde 16/12/2026 com uma página de teste (MOT-416). O Access da Cloudflare não é usado: quem protege os dados é o login do Supabase com as regras de acesso no banco.
