# Front do SaaS da MOTIM: casca e módulo Presença em IA

> Última atualização: 16/12/2026, criação (MOT-417). Desenho das telas da primeira versão do front, com o protótipo em `design/front_saas_prototipo.html`.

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
- O corpo é o painel de GEO da última rodada, com as sete perguntas da leitura guiada, como é hoje (`design/painel_geo.md`).
- O painel ganha um modo "dentro da casca", que esconde a barra própria dele (logo e data), para a página não repetir o topo.

### 1.5 Módulo sem tela

Exemplo, Cockpit de pré-vendas:

- título e selo "em breve";
- "Fila do dia, follow-ups, copies e relacionamentos do time de pré-vendas, sobre o banco central.";
- "As telas de referência são as do Danilo (25/11/2026). O trabalho está no MOT-212."

## 2. Como o painel chega à casca

Hoje o painel é calculado em Python (`painel.py` e `painel_leitura.py`, com a estatística, as frases e os selos testados). Há dois caminhos para levá-lo ao app:

| | A. Painel pronto no banco (recomendado para a v1) | B. Leitura em dados e tela em React |
|---|---|---|
| Como | a rodada gera o HTML como hoje e grava no Storage privado do Supabase; o app pede um link assinado de curta duração e mostra o HTML na área do módulo | a rodada grava a leitura (frases, números, selos) em JSON; o React desenha as sete perguntas |
| Lógica | uma só, a do Python já testado | o desenho passa a existir duas vezes (Python para gerar, React para mostrar) |
| Trabalho | pequeno: gravar o arquivo, pedir o link, mostrar | grande: reescrever as sete seções em componentes |
| Quando faz sentido | agora, para o time usar já | quando o módulo precisar de interação que o HTML não tem (filtro salvo, comentário, alerta) |

**Recomendação:** A na v1. As respostas brutas (rodadas, respostas e fontes) entram no banco junto, em tabelas próprias, para o B e para os outros módulos lerem depois.

## 3. Acesso e dados

Esboço para a PR do banco (a PR terá o desenho completo e a revisão adversarial).

- **Esquema `saas`:** a tabela `membros` (e-mail, nome, papel, ativo, desde quando) e a função `saas.e_membro()`, que devolve verdadeiro só para conta logada, com e-mail @motim.cc confirmado pelo Google e linha ativa em `membros`.
- **Esquema `geo`:** `rodadas`, `respostas`, `fontes` e `paineis` (marca, rodada, caminho do arquivo no Storage, gerado em).
- **Leitura:** toda tabela de `geo` e `saas` com regra de acesso por linha: só lê quem passa em `saas.e_membro()`. A chave pública do Supabase fica no navegador, então essa regra é a única barreira; o teste da PR tenta ler com uma conta de fora e com a chave pública direto na API.
- **Escrita:** só a rodada agendada, com a chave de serviço como segredo do GitHub. Nenhuma tela escreve no `geo`.
- **Storage:** bucket privado `paineis`; leitura só por link assinado pedido por membro.
- **Cadastro:** só o Felipe inclui e tira pessoas de `membros` (primeira versão por SQL; tela de membros depois).
- **Esquema `banco_central`:** não se mexe nesta frente.

## 4. Visual

- Design system da MOTIM v1.3.0 (`MotimPR/motim-design-system`, `fb49aaf`), pelo pacote npm numa versão fixa, sem cópia dos tokens (o app usa npm; a exceção do painel continua só no painel).
- Lato embutida, sem Google Fonts. Só tema claro.
- Botão principal em `--roxo-motim` com texto branco; texto em `--tinta`; linhas em `--cinza-claro`. `--cinza-texto` só a partir de 24 px.
- Foco visível em todo controle; a casca funciona só com o teclado (menu, sair, troca de módulo).
- Português, sem travessão, para público não técnico.

## 5. Em aberto com o Felipe

1. Quem entra na primeira lista de `membros` e com que papel.
2. Se algum módulo fica fechado para algum papel (por exemplo, o Cockpit só para pré-vendas e vendas).
3. Caminho A ou B para o painel na v1 (recomendação: A).
4. Endereço: `motim-saas.pages.dev` agora; o domínio próprio fica para quando o DNS do motim.cc for para a Cloudflare (MOT-416, MOT-236).
