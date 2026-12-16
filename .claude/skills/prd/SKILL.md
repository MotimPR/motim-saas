---
name: prd
description: Padrão canônico do Felipe para elaborar, revisar ou estruturar o PRD (Product Requirements Document) de um produto ou funcionalidade. Um único padrão para o trabalho (Collinson), Corre Digital, Corre Talent e o curso de Gestão de Produto do ciclo básico. Dispara com qualquer menção a 'PRD', 'product requirements', 'documento de requisitos', 'spec de produto', 'documento de produto', 'especificar a funcionalidade/produto', 'vamos montar o doc da iniciativa', ou quando o usuário descreve uma iniciativa com múltiplas user stories ou stakeholders que precisa de alinhamento antes de construir. Use também quando o usuário cola um rascunho de PRD pra revisar ou alinhar ao template. Bilíngue: PT para Corre e curso, EN para o trabalho.
---

# PRD (padrão canônico Felipe)

Um padrão único de PRD para quatro contextos: trabalho (Collinson), Corre Digital, Corre Talent e o curso de Gestão de Produto do ciclo básico. O PRD alinha o porquê, o o quê e a medida de sucesso ANTES de construir.

FONTE ÚNICA: a pasta `C:\Users\felip\Desktop\Obsidian Vault\fm-vault\03 - Processos de PM\PRD\`. Este SKILL.md é a cópia operacional do doc `PRD — padrão canônico (LER 1º).md`; se divergirem, o vault manda e este arquivo deve ser atualizado. Template em branco: `PRD — template puro.md`. Camada didática pro curso: `PRD — guia de ensino (curso ciclo básico).md`. Exemplos reais: nível funcionalidade em `PRD — exemplo preenchido (Corre Talent, filtro de habilidades).md`; nível produto no PRD fundador do CorreTalent OS (`vault-corre-digital/02 - Corre Talent/Produto/PRD — CorreTalent OS (fundador, v.final).md`). Processo irmão: skill `user-story` (as US do PRD seguem aquele padrão).

## Filosofia

1. **Modularidade total.** São 13 seções; selecione as que fazem sentido para a iniciativa. Nenhuma é obrigatória. Seção cortada some do doc (ou vira uma linha explicando o porquê). Combos de partida: funcionalidade em produto existente = 1, 2, 3, 4, 5, 7, 8; produto novo = quase todas; rollout arriscado = inclua 10 e 11.
2. **Perguntas norteadoras como método.** Cada seção é um conjunto de perguntas. O PRD se escreve respondendo as que se aplicam.

## Fluxo operacional

1. **Elicite antes de escrever.** Percorra as perguntas norteadoras (abaixo) e identifique o que o Felipe ainda não respondeu no contexto. Pergunte o que falta ANTES de redigir; não invente resposta de produto. Pergunta sem resposta que se aplica vira item da tabela da seção 11 (a decidir/pesquisar, com dono).
2. **Selecione as seções** pelo tamanho da iniciativa e diga quais cortou e por quê.
3. **Escreva o PRD em arquivo** (nunca inline no chat, regra global): no vault do produto correspondente (Corre: `vault-corre-digital/<produto>/Produto/`; trabalho: onde o Felipe indicar).
4. **Rode o checklist** antes de entregar.
5. Língua: PT para Corre e curso, EN para o trabalho. Sem travessão. Sem negrito na prosa. Bullets e tabelas.

## As 13 seções e suas perguntas norteadoras

1. **Visão Geral & Contexto**: por que resolver esse problema? Impacto no negócio? Para quem? Estado atual do programa? Em produto multi-lado, subdivida o porquê por lado do mercado (a dor de cada ator, separada). Cabeçalho de metadados: épico, status do documento (Rascunho/Em revisão/Aprovado/Entregue), PM, designer, tech lead, devs, redatores, QA.
2. **Objetivos (Alinhamento Estratégico)**: resultados desejados (específicos)? Como será o sucesso? Conexão com objetivos da empresa? Escopo resumido? Objetivos do time?
3. **Entendimento do Contexto do Problema**: insights de pesquisa e dados de uso? Pontos de dor (por lado do mercado)? Premissas técnicas, de negócio e de usuário (rotuladas como premissas)? Se houve protótipo antes, "Aprendizados incorporados como requisitos".
4. **Jornada do Usuário**: jornada pós-implementação? JTBD em 5 camadas (principal, funcional, emocional, social, relacionado; um JTBD por capacidade central, seguido de "o que o ator consegue fazer"). User Stories em RESUMO, nunca duplicadas: PRD de funcionalidade = 1-2 linhas por US (ator, objetivo, valor + DoR, DoD, subtarefas); PRD de produto = mapa por ÉPICO (nome, entregas em bullets, "Objetivo estratégico:" de uma linha, link pro doc oficial de US, síntese estratégica no fim). O épico das US = este PRD.
5. **Métricas de Sucesso**: tabela Métrica | Baseline | Alvo | Prazo/Como medir. Métrica tem número, baseline e prazo; "melhorar a experiência" não é métrica. Multi-lado: agrupe por stakeholder.
6. **Recursos Necessários**: o que viabiliza? Bloqueios?
7. **Dependências & Riscos**: premissas do time; riscos, cada um com plano B ou dono. Risco sem plano B é um desejo.
8. **Fora do Escopo**: o que NÃO será feito, explícito. A seção mais barata e a que mais evita retrabalho.
9. **Interação do Usuário**: VER FIGMA (não descreva a tela). Sem design: FALTA DESIGN, item de descoberta.
10. **Critérios de Release / Plano de Execução**: prazos, requisitos de lançamento, fases de rollout com critério de entrada. Feche com "Condição de lançamento (mínimo aceitável)": a lista verificável do que TEM que funcionar pra apertar o botão.
11. **Perguntas & Objeções**: perguntas prováveis AGRUPADAS por stakeholder (cliente/negócio, time interno, tech), respondidas antes; framework/metodologia sugerida; perguntas pro time de dev/cliente; tabela Item | Por que importa | Dono | Status.
12. **Roadmap & Iteração**: visão de longo prazo, escopo futuro.
13. **Oportunidades de Adoção**: ativação, implicações comerciais, go-to-market.

## Regras de escrita

1. O PRD diz por quê e o quê; o como detalhado é do time.
2. Sucesso definido ANTES de construir, com número medido (dado real vence opinião; medir, não supor).
3. US em resumo + link, nunca duplicadas (duplicação diverge).
4. Decisão pendente vira linha na tabela da seção 11 com dono; nunca "depois definimos" solto no texto.
5. Premissa é diferente de fato: rotule.
6. Curto e vivo: PRD de funcionalidade cabe em 2 a 4 páginas; atualize o status do documento.
7. Nunca use travessão. Sem negrito na prosa.

## Relação PRD ↔ User Story

PRD = iniciativa/épico (por quê, o quê, medida). US = unidade de desenvolvimento (comportamento testável de um ator, skill `user-story`). O PRD lista resumos; o detalhe vive nas US; o épico das US aponta de volta. Fora do Escopo do PRD e Dependências das US contam a mesma história.

## Antes de entregar (checklist)

Rode e conserte o que falhar. Não mostre o checklist, só aplique.

- Alguém de fora do time entende o porquê em 2 minutos?
- O sucesso tem número, baseline e prazo?
- O que NÃO será feito está escrito?
- Todo risco tem plano B ou dono?
- As perguntas prováveis dos stakeholders já têm resposta na seção 11?
- As US resumidas batem com o backlog, sem duplicação?
- Status do documento e squad atualizados?
