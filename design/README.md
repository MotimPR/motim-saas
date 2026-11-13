# Design system da MOTIM

Base visual da MOTIM em código, para qualquer interface que este repositório venha a ter. A fonte da verdade é o manual da marca no vault (`Posicionamento e Marca/Manual da marca MOTIM.md`) e a página "Design System MOTIM" no Claude. Os nomes dos tokens são os mesmos nos três lugares.

## Arquivos

| Arquivo | O que é |
|---|---|
| `tokens.json` | Cores, tipografia, espaços e raios, com a nota de uso de cada um |
| `tokens.css` | Variáveis CSS e classes de texto geradas do `tokens.json`. Não editar à mão |
| `marca/` | Logo, símbolo, grafismos do X, textura de fundo e a apresentação de marca da diretoria |

## Cores

| Token | Cor | Uso |
|---|---|---|
| `--branco` | `#ffffff` | Fundo principal |
| `--fundo-cinza` | `#e7e7e7` | Fundo alternativo |
| `--tinta` | `#0f0f0f` | Texto e logo em fundo claro; nunca cor dominante |
| `--roxo-motim` | `#8a0bfc` | Cor da marca: destaques, links, botões, primeira série de gráfico |
| `--rosa-canto` | `#ff00fb` | Canto, ponta do degradê, segunda série de gráfico; texto só a partir de 24px |
| `--roxo-foto` | `#2a085e` | Só no degradê sobre fotos |
| `--detalhe-verde` | `#00ffa7` | Detalhe pontual; nunca texto sobre branco |
| `--cinza-texto` | `#999999` | Texto de apoio só a partir de 24px |
| `--cinza-claro` | `#b7b7b7` | Linhas e contornos |
| `--cinza-legenda` | `#6b6b6b` | Legendas e rodapés pequenos (adição: o cinza da apresentação não tem contraste para texto pequeno) |

Degradê da marca: `--degrade-marca`, de `--roxo-motim` a `--rosa-canto`.

## Tipografia

Lato (Google Fonts), uma família só. Classes: `.display` e `.titulo` (Lato Black), `.subtitulo` (Lato Light), `.rotulo` (caixa alta), `.corpo`, `.corpo-forte` e `.legenda`. Carregar a fonte com:

```html
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Lato:wght@300;400;700;900&display=swap">
```

## Para atualizar

Mude o `tokens.json` e gere de novo o `tokens.css`, mantendo os mesmos nomes do manual no vault e da página do design system.
