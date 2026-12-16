# Painel do monitor de GEO: extensões ao design system

Última atualização: 15/12/2026 (primeira versão do painel, branch `feat/geo-painel`).

O painel do monitor de GEO (`python -m motim_crawler.geo painel`) segue o design system da MOTIM, `MotimPR/motim-design-system` versão 1.3.0, commit `fb49aaf`. Como a página é um arquivo só, sem requisição externa, e este repositório não usa npm, os tokens estão copiados em `src/motim_crawler/geo/painel_tokens.css` (com a versão e o commit de origem, sem edição à mão) e a Lato em `src/motim_crawler/geo/fontes/` (WOFF2 400, 700 e 900, sem modificação, licença OFL). Isso contraria a frase "Não guarde cópia de tokens ou de marca aqui" do `design/README.md`: é a exceção do painel, porque o arquivo HTML precisa levar tudo dentro dele. O teste `test_cores_so_dos_tokens_do_design_system_e_das_extensoes_declaradas` falha se a página usar cor em hexadecimal fora dos tokens e das extensões abaixo.

Este arquivo lista o que o painel precisou e o design system ainda não tem, como proposta para subir ao design system depois. O contraste foi medido com a fórmula do `scripts/check-contrast.mjs` (WCAG 2.1: texto pequeno pede 4,5:1, texto grande 3:1; para marca gráfica sem texto, o painel usa 3:1).

## Tokens usados como estão

| Token | Uso no painel |
|---|---|
| `branco` | fundo da página, dos cartões e da célula "sem resposta" |
| `fundo-cinza` | bloco de limites, fundo de resposta expandida, linhas de grade, célula "não apareceu" |
| `tinta` | texto principal (19:1 sobre branco, 15,5:1 sobre fundo-cinza) |
| `roxo-motim` | primeira série de gráfico, link, chip selecionado, célula "apareceu", seta de subida (5,9:1) |
| `rosa-canto` | segunda série ("com link de PR"), só como marca gráfica, nunca como texto (3,2:1) |
| `cinza-legenda` | texto de apoio pequeno (5,3:1), linha de evento, célula "recusada" |
| `cinza-claro` | contornos, eixo, borda de chip e de cartão; nunca texto |
| `lilas-faixa` | faixa de aviso do topo (dados de demonstração), com filete roxo-motim à esquerda e texto tinta (16,2:1) |
| `degrade-marca` | filete curto acima do título |
| `fonte-lato` e a reserva "Lato Reserva" | toda a página |
| `espaco-1` a `espaco-4`, `raio-medio`, `raio-reto` | espaços; cartões e chips com raio médio; barras e células do mapa com raio reto ("barras de gráfico" no `tokens.json`) |
| `.titulo`, `.rotulo` | título da página e rótulo dos grupos de filtro |

Não usados: `roxo-foto` (só no degradê sobre foto), `detalhe-verde` (não vira texto nem área; não houve detalhe pontual que pedisse), `cinza-texto` (só texto de 24px ou mais), `grafite`.

## Extensões declaradas (bloco "Extensões do painel de GEO" no CSS da página)

| Extensão | Valor | Deriva de | Uso | Contraste medido |
|---|---|---|---|---|
| `--painel-faixa-incerteza` | `#ecd8ff` | roxo-motim a 16% sobre branco | faixa de 95% atrás da média móvel e na barra de intervalo | roxo-motim sobre ela 4,5:1 (a linha e o ponto continuam visíveis); tinta sobre ela 14,5:1; ela sobre branco 1,3:1 (é área de fundo, não marca) |
| `--painel-queda` | `#930791` | rosa-canto 55% + tinta 45% | texto "▼ caiu" na comparação entre janelas (sempre com seta e palavra) | 7,8:1 sobre branco; 6,3:1 sobre fundo-cinza |
| `--painel-titulo-secao` | Lato 900, 20px/28px | `.titulo` (mesmo peso) em tamanho de seção | título das seis visões | tinta sobre branco 19:1 |
| `--painel-texto-tabela` | Lato 400, 13px/18px | `.corpo` em tamanho de tabela densa | tabelas, notas, chips, dica do ponteiro | tinta 19:1 e cinza-legenda 5,3:1 sobre branco |

## Componentes novos, montados só com tokens

- **Chip de filtro**: botão com borda cinza-claro e raio médio; selecionado com fundo roxo-motim e texto branco (5,9:1), e `aria-pressed`.
- **Cartão de número**: valor em tinta, Lato 900 20px, com "x de n respostas" e a faixa de 95% em cinza-legenda, e a barra de intervalo (ponto roxo-motim sobre a faixa).
- **Linha de evento**: tracejada, 1,5px, cinza-legenda (5,3:1), com sigla (M modelo, P pool, C configuração) e a data.
- **Mapa pergunta por dia**: os estados não dependem só de cor. Apareceu: quadrado roxo-motim com ponto branco (5,9:1). Não apareceu: quadrado fundo-cinza com contorno cinza-claro. Sem resposta: quadrado branco com contorno cinza-claro e um traço diagonal cinza-legenda. Recusada: quadrado cinza-legenda com "R" branco (5,3:1). O "não apareceu" tem pouco contraste com o branco (contorno de 2,0:1); ele se distingue dos outros pela forma (sem ponto, sem traço, sem letra) e pela dica ao passar o ponteiro.
- **Tabela densa**: texto-tabela, números alinhados (`tabular-nums`), linhas de grade em fundo-cinza.

## O que ficou de fora e por quê

- **Quatro cores de série, uma por motor**: proposta, sem uso no painel. O design system define só duas séries (roxo-motim e rosa-canto). Testei com o validador da skill de visualização (`validate_palette.js --mode light --pairs all`, o modo de quadros pequenos) misturas de tokens a 30%, 50% e 70%. Grafite como série falha (é cinza: sem croma e fora da faixa de luminosidade). O conjunto que passa em todas as checagens obrigatórias: roxo-motim, rosa-canto, `#069f6a` (detalhe-verde 60% + tinta 40%, 3,4:1 sobre branco) e `#8080d1` (rosa-canto 50% + detalhe-verde 50%, 3,5:1 sobre branco). Fica um aviso, o mesmo do par roxo-motim e rosa-canto (abaixo), que pede codificação secundária. O painel não usa cor por motor: cada motor tem o seu quadro, com o nome escrito, e as tabelas nomeiam o motor em texto. Proposta: decidir no design system se essas duas entram como terceira e quarta série.
- **Roxo-motim e rosa-canto lado a lado** ficam perto para quem tem protanopia (diferença de 6,2 no validador, abaixo do alvo de 8). Por isso a segunda série tem forma própria: linha tracejada e quadrado vazado, além da cor.
- **Tema escuro**: o design system não tem; a página fica só no tema claro.
- **Peso 300 da Lato** (`.subtitulo`) não foi embutido porque a página não usa; embutir os três pesos usados soma cerca de 92 KB ao arquivo.
