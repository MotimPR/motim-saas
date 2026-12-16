---
name: deck-de-cases-motim
description: Padrão da MOTIM para montar e deixar no visual certo um deck de cases no Google Slides, por setor (vários cases, um slide por case) ou de um case só, a partir da v2 do deck de fintech: perguntas de largada, cópia da base, grade e layouts, tipografia e tokens de cor, biblioteca de componentes com medidas (capa, frase de impacto, editorial, big numbers, slide de case, mural de logos, escala, contato), esqueletos, limites de texto por caixa, números e rótulos, logos, montagem pelo conector, verificador visual, render, PDF e checklist. Use sempre que alguém pedir para montar, adaptar, revisar ou conferir o visual de um deck de cases ("monta o deck de cases de saúde", "deck do case da Conta Simples", "faz um deck por setor", "confere o visual do deck", "adapta o deck de fintech para outro setor"). Não escolhe cases nem números: isso fica nas notas de cases e nas fichas.
---

# Deck de cases na MOTIM

As medidas e a escala de texto estão no design system (`MotimPR/motim-design-system`, `tokens.json`: seção `deck` e grupo de texto Deck, desde a v1.3.0). O processo completo é a nota `1. Revenue/Cases MOTIM/Playbook MOTIM de deck de cases.md` no vault, com as medidas de cada componente. Leia a nota antes de começar. Se esta skill e a nota divergirem, vale a nota. O verificador visual fica nesta pasta: `checar_visual.py`.

## 1. Antes de tudo

1. **Perguntar muito, com opções de clique e uma recomendada** (memória de prioridade máxima do vault). Começar por quem está digitando. Perguntas de largada na seção 2 da nota: para quem é, tipo de deck (por setor ou de um case só), setor ou cliente, quantos cases (4 a 8), números já aprovados, data da capa, quem assina o contato, quem aprova.
2. **Este playbook é só montagem e visual.** Se a lista de cases ou os números não estiverem fechados, parar e fechar antes, nas notas de cases, nas abas "Cases Fintech" e "Cases Tecnologia" da planilha "Cases MOTIM - rótulos" (coluna A é o "Bloco do deck", escrito à mão; o público revisado está nas colunas L e M; nos BIs, a tabela 10 dá o case certo por perfil e a 13 o público do Catálogo), na planilha de match e nas fichas (seção 15 da nota). Só case com uso "Externo (autorizado)" ou "Externo com cuidado". Não inventar número; cada número precisa de fonte.
3. **Conteúdo proibido em todo deck:** Share of Voice (sem base auditada; na Conta Simples, só "74 Tier 1 de pauta de negócio no H1 2026, sem o patrocínio esportivo"), cliente que pediu para sair (Yuno), documento interno de cliente e e-mail ou telefone fora do slide de contato.
4. **Ler as memórias de deck:** `Memórias/Decks - padrão visual de deck, checklist antes de enviar.md`, `Memórias/Decks - link do Google Slides sempre, PDF só para prospect.md` e `Memórias/Cases - decks novos somam, nunca apagam.md`. E a `Memórias/Decks - logos dos clientes pesquisados na internet, em todo deck.md`. E a `Memórias/Decks - pedidos do Gaba viram padrão (layout, design, texto e organização).md`: tudo o que o Gaba já pediu vale em todo deck novo, e pedido novo dele entra nela no mesmo dia.
5. **Report comercial ou outro deck interno:** mesmo visual, com a estrutura e as regras de texto da seção 20 da nota.

## 2. Base e visual

- **Todo deck nasce de uma cópia da v2 de fintech** (`MOTIM - PR para fintechs - cases (v2, 03-12)`, id `1A4pvCiBfiMz8ae-X-KO_gR6w6c1QIwu8LnqRDDj44Nk`), na pasta "Cases pelo Claude Code". Nunca editar a v2 para fazer outro deck. O modelo antigo em Raleway (`Modelo visual - Cases PR.md`) é só referência.
- **Grade:** slide de 10 x 5,625 pol; margem esquerda 0,45 a 0,48; borda direita 9,56; título em y 0,50; número de página em todos os slides.
- **Fonte:** só Lato, mínimo de 9 pt. Pesos: 300 títulos e frases, 400 texto, 700 rótulos e números, 900 nome de cliente e mural.
- **Cores:** só tokens do design system: tinta #0f0f0f, roxo-motim #8a0bfc, cinza-legenda #6b6b6b, fundo-cinza #e7e7e7, branco, lilas-faixa #f3e8ff (faixas), grafite #2a2a2a (método). Sem cor de tema (DARK1, HYPERLINK).
- **Componentes, posições e limites de texto:** seções 6 e 9 da nota. Passou do limite, corta o texto; não diminui a letra.

## 3. Esqueletos

- **Deck por setor** (seção 7): capa, frase de impacto, editorial do setor com faixa O QUE MUDOU, big numbers com faixa RESULTADO e nota de fonte, divisória "Cases", um slide por case, divisória "Por que a MOTIM?", método, mural de logos, escala de posicionamento, contato. Com 7 cases, 17 slides.
- **Deck de um case só** (seção 8): proposta ainda sem deck feito, só com os mesmos componentes. Avisar o Felipe que é o primeiro e, depois de aprovado, atualizar a seção 8 da nota com as medidas reais.

## 4. Montagem pelo conector (seção 12 da nota)

0. **Deck que já existe:** ler o estado atual e as revisões do Drive (`get_file_metadata`, `list_file_revisions`) antes de editar. Outras pessoas (o Gaba, o Head de Produto) editam a v2: nunca desfazer a edição delas sem perguntar. Mudança na v2 não vai sozinha para as cópias (tecnologia, alimentos, SND, decks de um cliente): perguntar quais recebem.
1. `copy_file` da v2 para a pasta, com o nome `MOTIM - PR para <setor> - cases (vN, DD-MM)` ou `MOTIM - case <Cliente> (vN, DD-MM)`.
2. `read_presentation` com a máscara: `pageSize`, `slides(objectId,slideProperties(notesPage(pageElements(objectId,shape(text)))),pageElements(objectId,size,transform,elementGroup,shape(shapeType,shapeProperties(shapeBackgroundFill,outline),text)))`. Ler o arquivo salvo com python e mapear os ids (são os mesmos da v2).
3. Apagar todas as notas do apresentador.
4. `duplicateObject` do slide de case para cada case a mais; `deleteObject` do que sobra; `updateSlidesPosition` para ordenar.
5. Trocar texto caixa por caixa (`deleteText` e `insertText` no objectId) e reaplicar o estilo com `updateTextStyle` (por trecho, com `FIXED_RANGE`, nas caixas de dois estilos). **Nunca `replaceAllText` amplo.**
6. **Logos, passo obrigatório (seção 11 da nota):** o Claude pesquisa na internet o logo oficial de cada cliente do deck (PNG, JPG ou GIF, fundo transparente ou branco, versão horizontal), confere que é a empresa certa e insere com `createImage` pelo link público do arquivo: altura 0,30 e borda direita em 9,56, y 0,24 no slide de case; no máximo w 1,10 h 0,40, centralizado na coluna, no mural. Logo que já existe no arquivo é duplicado com `duplicateObject`. A caixa de nome substituída sai. Nome em Lato Black 17 só quando o logo não existe na internet, e o Felipe fica sabendo. Não perguntar se usa logo e não deixar como pendência para alguém pôr à mão.
7. **Padrão do slide de case (13/12/2026):** legenda do número em Lato 11 tinta (x 6,96 w 2,47) e lista da estratégia com recuo pendurado de 4,5 pt e 10 pt depois de cada item. Deck copiado da v2 já nasce assim; deck antigo vai ao padrão com `padrao_slide_de_case.py`, nesta pasta (seção 12 da nota).
7. **Faixa VEÍCULOS = logos de todos os veículos do case** (seções 6.5 e 11.1 da nota; decisão do Felipe em 10/12/2026). A caixa fica só com o rótulo. Cada veículo citado vira logo, na ordem da lista, sem limite e sem nome escrito. A área é de 0,13 pol² por logo (0,7 x para selo com fundo), com teto de h 0,28 e w 1,15, entre x 1,55 e 9,40 e espaço de 0,18 a 0,45. Ordem de busca: Wikimedia (`thumb.wikimedia.org`, 960 px), arquivo do site via weserv, e por fim recorte básico (cartão `og:image` recortado pelo weserv, SVG embutido rasterizado com PyMuPDF, nome em fonte capturado no Chrome). Sem URL pública, sobe pelo Chrome (seção 12, passo 11 da nota). O mapa de logos já verificado está na seção 11.1.
8. **Superlativo e número do slide 4:** "a maior", "a primeira" só com fonte que diga isso (seção 10). O card CAPTAÇÕES soma anúncios públicos com fonte, arredondando para baixo com "+ R$ " (seção 6.6).

## 5. Conferência (sempre os três passos)

1. Reler o arquivo com a mesma máscara e rodar o verificador:

   ```bash
   python3 -I .claude/skills/deck-de-cases-motim/checar_visual.py <arquivo-da-leitura> --proibidos "Empresa do deck de origem,Outro nome"
   ```

   Ele acusa fonte fora da Lato, texto abaixo de 9 pt, cor fora dos tokens, nota com texto, nome proibido, caixa de uma linha que quebrou, rótulo em duas linhas e texto que passa muito da caixa. Precisa da Lato em `~/.fonts`. Num deck novo, todo achado é para corrigir, menos o falso positivo do número com prefixo em Bold 13 ("+ R$ 1,4 bi"), em que o render decide. Achado em caixa que outra pessoa editou: avisar, não corrigir sem perguntar.
2. Exportar o PDF só para conferir (`download_file_content`, `application/pdf`; não subir no Drive), renderizar com PyMuPDF (`fitz`, em `python -I`; não há `pdftoppm` na máquina) e olhar **todos** os slides.
3. Ler todo o texto, slide por slide, atrás de erro de digitação (o verificador não pega).
4. Passar o checklist da seção 16 da nota.

## 6. Comentários no Slides (seção 19 da nota)

- **Ler:** `read_file_content` do conector do Drive com `includeComments: true` traz todos os fios (autor, data, status, respostas e trecho marcado). O `read_presentation` do Slides não traz. (Até a v1.5 da nota estava escrito que nenhum conector lia; corrigido em 10/12/2026.)
- Para cada comentário: comparar com o estado atual e as revisões (histórico de versões pelo ícone de relógio no Chrome), propor com opções de clique, aplicar pelo conector e conferir.
- **Responder sem resolver:** o texto passa pelo Felipe antes. Nenhum conector responde, então vai pelo Chrome, numa sessão local: card, "Responder", texto, botão azul "Responder" (o visto resolve: não clicar nele). Depois, conferir pelo Drive que a resposta ficou.

## 7. Entrega

- Entregar sempre o link do Google Slides, nunca PDF (decisão do Felipe em 07/12/2026). O Slides fica só com a equipe até o Felipe pedir o link externo.
- O PDF exportado no passo de conferência serve só para ver o render e não sobe no Drive.
- Mudança de conteúdo aprovada vira versão nova (v2, v3); a anterior fica.
- Case com página no site novo: número igual ao da página (lista em `docs/cases.md` do `MotimPR/motim-site`). Divergiu, avisar o Felipe; a página muda pela skill `editar-case` do site.
- Registrar no vault: linha de data na nota do setor e no `Cases MOTIM.md`, com os links. Nunca copiar e-mail ou telefone do slide de contato para o vault.
- Commit e push direto na main do vault, com `git pull --rebase` antes.
