---
name: checar-geo-cliente
description: Checagem de GEO de um texto escrito para um cliente da MOTIM (blog, página ou artigo), antes de enviar para aprovação, e conferência da página depois de publicada, contra o rascunho aprovado. Use sempre que alguém pedir para checar, revisar para GEO, conferir se um texto de cliente está pronto para as IAs citarem ou conferir se o texto foi ao ar como planejado. Para textos do site da própria MOTIM, a rotina é a skill checar-geo do repositório motim-site.
---

# Checar um texto de cliente para GEO

Nasceu do pedido do Thiago na reunião de 24/11/2026 (`Reuniões/2026-11-24 Thiago e Felipe.md`; card MOT-306). A estratégia está em `SEO e GEO/Estratégia de produção de texto da Motim - site novo, SEO e GEO.md`, seção 10.

**Lugar no processo:** é a ferramenta de um passo da operação mensal do playbook de análise (`SEO e GEO/Playbook MOTIM de análise, auditoria e relatório de SEO e GEO.md`, seção 15.1, passo 6, e seção 15.2, conferência no ar a cada publicação). O processo inteiro está lá; se esta skill e o playbook divergirem no processo, vale o playbook. A irmã para o texto da própria MOTIM é a `checar-geo` do `motim-site`.

Quem usa: a pessoa de conteúdo que escreve para o cliente, pela conta do Claude da MOTIM. Fale em português simples, sem termo de programação.

## O que muda em relação à checagem da MOTIM

A checagem do site da MOTIM lê os dados do próprio site. Esta roda sozinha, com dois arquivos: o rascunho do texto e a ficha do cliente. Saem as regras que são só da MOTIM (fichas de case do vault, mídia conquistada, estrutura de serviço, guia e case). Entram as regras de cada cliente, pela ficha.

## 1. A ficha do cliente

Cada cliente tem uma ficha em `fichas/<cliente>.json`, nesta pasta. Modelo: `modelo-de-ficha.json`. As fichas de cliente não vão para o git: o repositório é público desde 17/12/2026, e elas ficam na máquina e no vault-motim.

| Campo | Para que serve |
|---|---|
| `marca` e `oQueFaz` | O nome e uma frase sobre o que a empresa faz e para quem |
| `dominio` | O endereço do site, para reconhecer os links internos |
| `sufixoDoTitulo` | O que o site põe depois do título da página (conta nos 65 caracteres) |
| `paginas` | Endereço e título das páginas do site. Com a lista, a checagem confere os links e aponta páginas de tema parecido |
| `paginasDeReferencia` | Páginas de que só se sabe o título, sem o endereço final. Servem para apontar tema parecido, sem barrar links |
| `autoriaSoPelaMarca` | Verdadeiro quando o cliente assina pela marca, sem nome de pessoa |
| `emResumo` e `exigirFontes` | Blocos que o modelo de post do cliente exige: tópicos de resumo (com mínimo e máximo) e seção de fontes |
| `paginasDeConversao` | As páginas em que o cliente quer que o leitor chegue: contato, produto, demonstração |
| `termos` | O jeito certo de escrever cada termo e as variações a evitar |
| `termosProibidos` e `jargao` | Palavras que o cliente não usa e jargão que o leitor dele não entende |
| `fontesDeDados` | As fontes que o cliente aprovou para números |
| `conferirQuandoAparecer` | Regras do cliente que pedem leitura humana, como citar parceiros |
| `proibirTravessao` | Se o cliente segue a regra de escrever sem travessão |

Sem ficha, monte uma com o atendimento da conta antes de checar o primeiro texto. Não invente página, termo nem fonte: o que não se sabe fica vazio, e a checagem avisa.

A ficha fica no vault, que toda a equipe lê. Não ponha nela contato de pessoas, valor de contrato nem dado confidencial do cliente.

## 2. O rascunho

Um arquivo de texto no formato do `modelo-de-rascunho.md`: um cabeçalho com `titulo`, `tituloSeo` (opcional), `descricao`, `resumo` (opcional), `autor` e `data`; o corpo com subtítulos em `##`; e as perguntas frequentes numa seção `## Perguntas frequentes`, cada pergunta em `###`.

Monte o arquivo fora do vault, na pasta de rascunho da sessão. Rascunho de cliente não entra no vault. Não mude o texto de quem escreveu ao montar o arquivo; se faltar um campo, pergunte.

## 3. Rode a checagem

```bash
node .claude/skills/checar-geo-cliente/checar.mjs /caminho/do/rascunho.md .claude/skills/checar-geo-cliente/fichas/<cliente>.json
```

Ela devolve quatro listas: BARRA, AVISA, CONFERIR e PASSOU.

### O que barra

| # | Critério |
|---|---|
| 1 | As 2 ou 3 primeiras frases respondem a pergunta do título e se sustentam sozinhas |
| 2 | Há pelo menos um dado, com fonte e período |
| 5 | Nenhum termo proibido pelo cliente |
| 6 | Pelo menos 3 perguntas frequentes, com resposta de 2 a 3 frases |
| 6 | Os blocos que o modelo do cliente exige, como "Em resumo" e "Fontes", quando a ficha pede |
| 7 | Título da página com até 65 caracteres e descrição de 120 a 160, em frase inteira |
| 8 | Um só título principal |
| 9 | Links para o site do cliente, todos para páginas que existem, e um para uma página que converte |
| 11 | Autor e data preenchidos |
| 12 | Sem travessão, quando o cliente pede |
| 13 | Nenhum título vazio (marcação de título sem texto) |

### O que avisa

Mais da metade das respostas de pergunta frequente sem número (6), abertura que repete a descrição (7), subtítulos em pergunta e blocos de 200 a 300 palavras (13), ordem dos títulos sem salto de nível (13), comparações em tabela ou lista (14), a marca citada com o que faz (15), datas antigas (16), uma chamada só (17), o mesmo termo para a mesma coisa (18), imagens com descrição (19) e jargão (20).

## 4. Faça a leitura que a máquina não faz

| Item | Como conferir |
|---|---|
| 1. A abertura responde a pergunta do título? | Leia só a abertura. Se não responde sozinha, barra |
| 2 e 3. Os números batem? | Confira cada número na fonte que o cliente aprovou. Número sem fonte barra |
| 4. Regras do cliente | O que a ficha manda conferir, como autorização para citar parceiros |
| 10. Página principal | Se já existe página do cliente sobre o mesmo tema, o certo é atualizar aquela página. Avise |
| 11. Assinatura | Só entra autor com o OK de quem assina |
| 12. Preço, prazo e promessa | Só o que o cliente autorizou publicar |

## 5. Devolva o resultado

Nesta ordem, em linguagem simples:

1. **Resultado:** barrado ou liberado para enviar ao cliente.
2. **O que barra:** cada item, com o trecho e uma sugestão de correção.
3. **O que vale melhorar.**
4. **O que você conferiu à mão** e o que achou.

Não reescreva o texto por conta própria: sugira e deixe quem escreveu decidir. Texto com item barrado não vai para o cliente.

## 6. Depois de publicado: conferência no ar

Quem publica no site do cliente nem sempre é quem escreveu, e o texto muda no caminho. Depois que a página for ao ar, compare com o rascunho aprovado:

```bash
node .claude/skills/checar-geo-cliente/conferir-no-ar.mjs caminho/do/rascunho.md .claude/skills/checar-geo-cliente/fichas/<cliente>.json https://site-do-cliente/pagina/
```

No lugar do endereço vale o caminho de um arquivo `.html` salvo da página, quando o site não abre daqui. Nesse caso os links não são testados.

| # | O que confere | Resultado |
|---|---|---|
| 1 | Título da página igual ao planejado (com o sufixo da ficha) | Barra |
| 2 | Um só H1, igual ao título do rascunho | Barra |
| 3 | Descrição igual à planejada | Barra |
| 4 | Nenhum título vazio no código | Barra |
| 5 | Subtítulo ou trecho visível que repete a descrição | Avisa |
| 6 | Subtítulos do rascunho na página, na ordem, e sem salto de nível | Barra se faltar; avisa na ordem |
| 7 | Parágrafos do rascunho inteiros na página (quebrado avisa; sumido ou mudado barra) | Barra ou avisa |
| 8 | Links internos do rascunho na página, e respondendo | Barra |

Devolva a lista de ajustes para quem cuida do site do cliente, dizendo o tamanho do conserto: quase tudo se resolve no editor do site, sem reescrever o texto. A contagem por tipo de ajuste entra no relatório mensal do cliente, no bloco de produção (`SEO e GEO/Modelo de relatório mensal de SEO e GEO.md`).

A lista veio do método lido em `SEO e GEO/Referência - Relatório mensal de SEO e GEO da Conversion (método).md`, seção 2.9.

## Nunca

- Inventar número, fonte, página ou pergunta frequente.
- Guardar no vault o rascunho ou material confidencial do cliente.
- Enviar o texto ao cliente: quem envia é o atendimento da conta.

## Manutenção

Dois arquivos: `checar.mjs` (antes de enviar) e `conferir-no-ar.mjs` (depois de publicado). Os critérios são os mesmos da checagem do site da MOTIM (`scripts/checar-geo.mjs` e `docs/checagem-geo.md`, no repositório `motim-site`). Mudou um critério lá, mude aqui, e o contrário.
