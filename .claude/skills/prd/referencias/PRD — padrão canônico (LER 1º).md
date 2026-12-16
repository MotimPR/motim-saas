# PRD: padrão canônico (fonte única)

Um único padrão de PRD (Product Requirements Document) para quatro contextos: trabalho (Collinson), Corre Digital, Corre Talent e o curso de Gestão de Produto do ciclo básico. O PRD alinha o porquê, o o quê e a medida de sucesso de uma iniciativa ANTES de construir. É um contrato de entendimento entre produto, time e stakeholders, não burocracia.

Este documento é a fonte única. A skill `prd` (`C:\Users\felip\.claude\skills\prd\SKILL.md`) é a cópia operacional que o Claude aplica; se divergirem, este documento manda e a skill deve ser atualizada. Camada didática: [[PRD — guia de ensino (curso ciclo básico)]]. Template em branco: [[PRD — template puro]]. Exemplos reais: nível funcionalidade em [[PRD — exemplo preenchido (Corre Talent, filtro de habilidades)]]; nível produto no PRD fundador do CorreTalent OS (`vault-corre-digital/02 - Corre Talent/Produto/PRD — CorreTalent OS (fundador, v.final).md`). Processo irmão: [[User Story — padrão canônico (LER 1º)]].

## A filosofia: modular e guiado por perguntas

Duas ideias definem este padrão:

1. Modularidade total. São 13 seções; duplique o template e selecione as que fazem sentido para a iniciativa. Nenhuma seção é obrigatória. Uma funcionalidade pequena usa 5 ou 6 seções; um produto novo usa quase todas. Seção cortada não fica vazia no doc: some, ou vira uma linha dizendo por que não se aplica.
2. Perguntas norteadoras como método. Cada seção é um conjunto de perguntas, não uma caixa pra preencher. O PRD se escreve respondendo as perguntas que se aplicam e cortando as que não.

## Antes de escrever: 3 decisões

1. Língua. Corre Digital, Corre Talent e curso: português. Collinson e trabalho: inglês.
2. Seções. Selecione pelo tamanho e natureza da iniciativa. Combos de partida (ajuste livre): funcionalidade em produto existente = 1, 2, 3, 4, 5, 7, 8; produto novo = quase todas, incluindo 12 e 13; iniciativa com rollout arriscado = inclua 10 e 11.
3. Audiência. Quem precisa se alinhar por este doc (time, stakeholders, cliente)? A seção 11 se escreve pensando neles.

## As 13 seções e suas perguntas norteadoras

### 1. Visão Geral & Contexto

Por que você está resolvendo esse problema? Como isso impacta o negócio? Para quem você está resolvendo? Qual é o estado atual do programa (no prazo, em risco, atrasado, adiado)?

Em produto com mais de um lado (jovem/empresa, comprador/vendedor), subdivida o porquê por lado do mercado: a dor de cada ator, separada.

Cabeçalho de metadados:

| Campo | Valor |
| --- | --- |
| Nome do épico | |
| Status do documento | Rascunho / Em revisão / Aprovado / Entregue |
| Produto (PM) | |
| Designer | |
| Tech Lead | |
| Desenvolvedores | |
| Redatores técnicos | |
| QA | |

### 2. Objetivos (Alinhamento Estratégico)

Quais são os resultados desejados? Seja específico. Defina como será o sucesso. Como isso se conecta com os objetivos gerais da empresa? Resuma o escopo deste projeto. Quais são os objetivos do time?

### 3. Entendimento do Contexto do Problema (Pesquisa)

Traga insights de pesquisas com clientes e dados de uso. Quais são os principais pontos de dor (por lado do mercado, quando houver mais de um)? Liste as premissas técnicas, de negócio e de usuário que estão sendo consideradas. Entender as necessidades reais evita desalinhamento futuro.

Se houve protótipo ou teste antes deste PRD, inclua "Aprendizados incorporados como requisitos": o que o protótipo ensinou e agora é requisito, não sugestão.

### 4. Jornada do Usuário

Mostre como será a jornada do usuário após a implementação. O que o usuário poderá fazer e quais os benefícios?

Jobs to Be Done (um bloco por job relevante):

| Camada | Descrição |
| --- | --- |
| Job principal | |
| Job funcional | |
| Job emocional | |
| Job social | |
| Job relacionado | |

User Stories: em RESUMO, nunca duplicadas. O detalhe completo de cada US (Gherkin, UI/UX, regras) vive no doc de US seguindo o padrão canônico. Dois níveis:

- PRD de funcionalidade: uma ou duas linhas por US (ator, objetivo, valor), com Definition of Ready, Definition of Done e possíveis subtarefas. O épico do cabeçalho das US é este PRD.
- PRD de produto: mapa por ÉPICO. Cada épico com nome, o que entrega em bullets curtos e um "Objetivo estratégico:" de uma linha, mais o link pro documento oficial de US. Feche com uma síntese estratégica das camadas do produto.

### 5. Métricas de Sucesso

Como você irá acompanhar o sucesso? Quais métricas medem o sucesso do produto ou funcionalidade? Métrica de verdade tem número, baseline e prazo. Em produto multi-lado, agrupe as métricas por stakeholder (negócio, usuário de cada lado).

### 6. Recursos Necessários

O que é necessário para viabilizar o projeto? Quais os possíveis bloqueios?

### 7. Dependências & Riscos

Liste as premissas feitas pelo time para garantir alinhamento. Destaque os riscos, cada um com plano B ou dono.

### 8. Fora do Escopo

Defina explicitamente o que NÃO será abordado. É a seção mais barata do PRD e a que mais evita retrabalho.

### 9. Interação do Usuário (Wireframes / Protótipo)

Aponte para o Figma ou protótipo (mesma regra da US: VER FIGMA, não descreva a tela). Sem design ainda: FALTA DESIGN, e isso vira item de descoberta.

### 10. Critérios de Release (Rollout) / Plano de Execução

Prazos e requisitos para o lançamento. O que precisa ser feito para implementar e executar? Fases de rollout quando houver, cada fase com critério de entrada. Feche com a "Condição de lançamento (mínimo aceitável)": a lista verificável do que TEM que estar funcionando pra apertar o botão.

### 11. Perguntas & Objeções

Quais perguntas stakeholders ou o time podem ter? Antecipe e responda para minimizar atrasos. Agrupe as perguntas por stakeholder (cliente/negócio, time interno, tech). Qual framework ou metodologia você sugere para o desenvolvimento? Quais perguntas você faria ao time de desenvolvimento e/ou ao cliente para fechar o plano?

Tabela de itens a decidir ou pesquisar, cada item com o porquê e um dono:

| Item | Por que importa | Dono | Status |
| --- | --- | --- | --- |
| | | | A decidir / A pesquisar / Decidido |

### 12. Roadmap & Iteração

Um produto está sempre evoluindo. Qual a visão de longo prazo e o escopo futuro?

### 13. Oportunidades de Adoção

Como incentivar adoção e ativação? Implicações comerciais e estratégia de go-to-market.

## Regras de escrita

1. O PRD diz por quê e o quê; o como detalhado é do time. Mesma altitude da US: solução que é restrição real entra como premissa ou dependência.
2. Sucesso se define ANTES de construir. Métrica com número, baseline e prazo. "Melhorar a experiência" não é métrica.
3. Dado real vence opinião: traga números medidos (baseline atual, pesquisa, probe), não achismo. Medir, não supor.
4. US em resumo + link, nunca duplicadas dentro do PRD. Duplicação diverge (lição do Waitlist).
5. Decisão pendente vira linha na tabela da seção 11, com dono. Não deixe frases soltas ("depois definimos").
6. Premissa é diferente de fato: rotule. Risco sem plano B é um desejo.
7. Wireframe aponta pro Figma; FALTA DESIGN quando não existe.
8. Curto e vivo: PRD de funcionalidade cabe em 2 a 4 páginas; atualize o status do documento conforme evolui. PRD que ninguém lê não alinha ninguém.
9. Nunca use travessão (em dash). Sem negrito na prosa; negrito só nos rótulos. Bullets e tabelas em vez de parágrafos longos.

## Relação PRD ↔ User Story

- PRD = a iniciativa ou épico: por quê, o quê, medida de sucesso, riscos, rollout.
- US = a unidade de desenvolvimento: um comportamento testável de um ator.
- O PRD lista as US em resumo (seção 4); cada US detalhada segue o padrão canônico de US, com o épico apontando de volta pro PRD.
- Fora do Escopo do PRD e Dependências das US devem contar a mesma história.

## Antes de publicar (checklist)

- Alguém de fora do time entende o porquê em 2 minutos?
- O sucesso tem número, baseline e prazo?
- O que NÃO será feito está escrito?
- Todo risco tem plano B ou dono?
- As perguntas prováveis dos stakeholders já têm resposta na seção 11?
- As US resumidas batem com o backlog, sem duplicação?
- Status do documento e squad atualizados?
