# Painel do monitor de GEO: extensões ao design system

Última atualização: 16/12/2026 (v2, leitura guiada por sete perguntas, MOT-414, branch `feat/mot-414-geo-painel-leitura`).
Atualização anterior: 15/12/2026 (primeira versão do painel, branch `feat/geo-painel`).

O painel do monitor de GEO (`python -m motim_crawler.geo painel`) segue o design system da MOTIM, `MotimPR/motim-design-system` versão 1.3.0, commit `fb49aaf`. Como a página é um arquivo só, sem requisição externa, e este repositório não usa npm, os tokens estão copiados em `src/motim_crawler/geo/painel_tokens.css` (com a versão e o commit de origem, sem edição à mão) e a Lato em `src/motim_crawler/geo/fontes/` (WOFF2 400, 700 e 900, sem modificação, licença OFL). Isso contraria a frase "Não guarde cópia de tokens ou de marca aqui" do `design/README.md`: é a exceção do painel, porque o arquivo HTML precisa levar tudo dentro dele. O teste `test_cores_so_dos_tokens_do_design_system_e_das_extensoes_declaradas` falha se a página usar cor em hexadecimal fora dos tokens e das extensões abaixo.

Este arquivo lista o que o painel precisou e o design system ainda não tem, como proposta para subir ao design system depois. O contraste foi medido com a fórmula do `scripts/check-contrast.mjs` (WCAG 2.1: texto pequeno pede 4,5:1, texto grande 3:1; para marca gráfica sem texto, o painel usa 3:1).

## A página na v2: leitura guiada

O público é o assessor de imprensa, sem formação técnica. A página abre com sete perguntas e a resposta de cada uma em uma frase; cada resposta leva à seção que a prova.

1. As IAs falam da marca? (presença no texto, site consultado, site citado, com matéria de PR)
2. Está melhorando? (evolução por IA, com média móvel, faixa e marca de troca de modelo)
3. Em quais perguntas ela aparece? (lista por pergunta, resposta mais recente com o nome destacado, fontes, consultas, mapa dia a dia)
4. Quem aparece no lugar dela? (ranking, semana a semana, fatia de menções)
5. De onde as IAs tiram as respostas? (tipos de site, sites mais usados, domínios, fatia de citações, razão de chances, links)
6. O trabalho de PR chega às respostas? (matérias do cadastro lidas e citadas)
7. Dá para confiar nesses números? (conferência da coleta, limites, saúde da coleta em 14 colunas)

Cada seção tem a mesma ordem: pergunta, resposta em uma frase, força do sinal, parágrafo de apoio, prova (gráfico ou tabela) e "Como ler" (o que mede, como é contado, o que fazer com isso). Depois das sete, "Por onde começar" traz até 3 prioridades. No fim, o glossário dá a definição simples e a conta de cada métrica.

**Frases por regra fixa.** As frases e a força do sinal saem de `src/motim_crawler/geo/painel_leitura.py`, sem modelo de linguagem, para cada recorte (período × perguntas × IA). Os testes estão em `tests/test_geo_painel_leitura.py`, com os casos de borda: sem dado, uma rodada só, faixas que se cruzam, queda, Gemini sem medida em matéria de PR e marca sem cadastro de links.

**Força do sinal** (decisão do Felipe, 16/12): firme quando a faixa provável vai até 8 pontos para cada lado e há 10 rodadas ou mais; indicativo até 15 pontos e 5 rodadas; o resto é "cedo para dizer". Algumas regras rebaixam o firme para indicativo: troca de modelo entre os períodos, faixas de marcas vizinhas que se cruzam no ranking, mais de 30% das páginas sem tipo, subida clara em só parte das IAs. A regra está nas constantes do topo de `painel_leitura.py`, e a página e o glossário a leem de lá.

**Texto por marca.** O arquivo opcional `config/geo/painel/<marca>.toml` diz o artigo e a categoria ("a MOTIM", "agência", "agências"). Sem ele, o texto sai neutro ("a marca X", "marca", "marcas"). A página não tem nome de marca fixo (teste `test_pagina_sem_nome_de_marca_fixo`).

**O recorte** é uma frase com três escolhas dentro ("Você está vendo as últimas 4 semanas, nas perguntas que não citam a marca, em cada IA, lado a lado"). Abre em "perguntas que não citam a marca", porque as que citam inflam o resultado. Fica preso no alto em tela larga e solto abaixo de 960 px. Todas as seções mudam com ele; as exceções estão escritas na própria seção (o semana a semana e a tabela por link não dependem do período).

## Tokens usados como estão

| Token | Uso no painel |
|---|---|
| `branco` | fundo da página e da célula "sem resposta" |
| `fundo-cinza` | linhas de grade, trilho das abas, célula "não apareceu", período escolhido no gráfico (a 55%), fundo da resposta inteira |
| `tinta` | texto principal (19:1 sobre branco), barra de citado como fonte, filete do recorte e do rodapé |
| `grafite` | texto das abas e das notas fortes (14,4:1 sobre branco, 11,6:1 sobre fundo-cinza), linha de evento |
| `roxo-motim` | escolhas do recorte, link, ponto da régua, média móvel, célula "apareceu", subida (5,9:1 sobre branco) |
| `cinza-legenda` | texto de apoio pequeno (5,3:1 sobre branco, 4,5:1 sobre lilas-faixa), célula "recusada" |
| `cinza-claro` | eixo, contornos, barra de lido pela IA; nunca texto (2,0:1) |
| `lilas-faixa` | caixa do "Como ler" (tinta sobre ela 16,2:1) |
| `roxo-foto` | texto da etiqueta de imprensa e site próprio, sobre a faixa de incerteza (12,2:1) |
| `fonte-lato` | toda a página |
| `raio-medio`, `raio-simbolo` | caixas e abas; células do mapa e das perguntas |

Não usados: `degrade-marca` (a v1 tinha um filete; a v2 usa o filete tinta do protótipo), `detalhe-verde`, `rosa-canto` (a v2 não tem segunda série de cor: cada IA tem o seu gráfico), `cinza-texto`.

## Extensões declaradas (bloco "Extensões do painel de GEO" no CSS da página)

| Extensão | Valor | Deriva de | Uso | Contraste medido |
|---|---|---|---|---|
| `--painel-faixa-incerteza` | `#ecd8ff` | roxo-motim a 16% sobre branco | faixa provável na régua e no gráfico, destaque do nome da marca na resposta, etiqueta de imprensa | roxo-motim sobre ela 4,5:1; tinta 14,5:1; roxo-foto 12,2:1; ela sobre branco 1,3:1 (área de fundo, não marca) |
| `--painel-queda` | `#930791` | rosa-canto 55% + tinta 45% | texto "caiu N pontos" e o círculo de atenção da conferência (sempre com palavra) | 7,8:1 sobre branco |
| `--t-pequeno` | Lato 400, 13px/18px | `.corpo` em tamanho de tabela | tabelas, notas, legendas, dica do gráfico | tinta 19:1, cinza-legenda 5,3:1 |
| `--t-corpo` | Lato 400, 15px/22px | `.corpo` | texto corrido | tinta 19:1 |
| `--t-apoio` | Lato 400, 18px/27px | `.corpo` maior | pergunta da seção e parágrafo de apoio | tinta 19:1, cinza-legenda 5,3:1 |
| `--t-resposta` | Lato 900, 24px/29px | `.titulo` em tamanho de linha | resposta na lista das sete perguntas | tinta 19:1 |
| `--t-titulo` | Lato 900, 32px/38px | `.titulo` | título da página e resposta de cada seção | tinta 19:1 |

Saíram da v1: `--painel-titulo-secao` e `--painel-texto-tabela`, trocados pela escala `--t-*` do protótipo aprovado.

## Componentes novos, montados só com tokens

- **Recorte como frase**: três `select` sem borda, sublinhado pontilhado roxo-motim e seta desenhada em CSS; o texto da escolha é roxo-motim 700 (5,9:1).
- **Força do sinal**: três barras de alturas crescentes, como sinal de celular; barra cheia em tinta, vazia em fundo-cinza, sempre com a palavra ao lado (firme, indicativo, cedo para dizer). A cor nunca carrega a informação sozinha.
- **Régua**: trilho cinza-claro, faixa provável na faixa de incerteza e ponto roxo-motim na estimativa; escala comum às linhas da mesma régua, arredondada para cima (5%, 10%, 20%, 30%...).
- **Como ler**: `details` com sinal de mais em círculo roxo-motim, abrindo uma caixa lilas-faixa com três colunas (uma em tela estreita).
- **Linha de pergunta**: `details` com o texto, um quadrado por IA (quatro níveis: vazio, 30%, 60% e 100% de roxo-motim; tracejado quando não houve resposta) e quem aparece no lugar da marca. A resposta só é montada quando a linha abre.
- **Mapa dia a dia**: os estados não dependem só de cor. Apareceu: quadrado roxo-motim com ponto branco. Não apareceu: fundo-cinza. Sem resposta: branco com contorno tracejado. Recusada: cinza-legenda com "R" branco. Cada quadrado tem a data e o estado na dica.
- **Par lido e citado**: duas barras finas por tipo de site, cinza-claro (lido) e tinta (citado); a imprensa em roxo-motim.
- **Pontos do cadastro**: um quadrado por matéria, agrupado por ano; lida em roxo-motim a 40%, citada em roxo-motim.
- **Conferência da coleta**: círculo cheio em tinta (ok) ou vazio com borda painel-queda (atenção), com título e texto.

## Acessibilidade e tela

- Conferido em 1280 px e 375 px: sem rolagem lateral (tabelas largas rolam dentro de uma caixa com `tabindex` e rótulo), sem erro de console, sem "NaN" ou "undefined" nos 54 recortes.
- O gráfico de evolução tem mira que segue o ponteiro e as setas do teclado; a dica repete o dia, o número, a faixa e os eventos.
- Respeita `prefers-reduced-motion` (sem rolagem suave e sem animação da seta).

## O que ficou de fora e por quê

- **Quatro cores de série, uma por IA**: segue como proposta (ver a versão de 15/12 no histórico do git). A v2 não precisa: cada IA tem o seu gráfico, e as tabelas nomeiam a IA em texto.
- **Tema escuro**: o design system não tem; a página fica só no tema claro.
- **Peso 300 da Lato**: não embutido, porque a página não usa.
- **Escala da régua em tela estreita**: abaixo de 960 px a linha de escala some, e o valor aparece escrito ao lado do nome. A faixa e o ponto continuam, mas sem as marcas de 0%, metade e máximo.
