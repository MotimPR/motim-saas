# PRD: guia de ensino (curso de Gestão de Produto, ciclo básico)

Camada didática do padrão canônico de PRD. O padrão é o mesmo de [[PRD — padrão canônico (LER 1º)]], contado no ritmo de quem está aprendendo.

## O que é um PRD e por que existe

PRD (Product Requirements Document) é o documento que alinha três coisas ANTES de qualquer código: por que vamos construir isso, o que vamos construir e como saberemos que deu certo. Não é burocracia: é um contrato de entendimento. O custo de escrever é de horas; o custo de descobrir desalinhamento com o produto pronto é de semanas.

Teste rápido de quando escrever: a iniciativa envolve mais de 2 ou 3 user stories, mais de um stakeholder, ou qualquer risco de "não era isso que eu pedi"? Escreva o PRD. Mudança pequena e óbvia? Vá direto pra user story.

## O método: perguntas norteadoras

O PRD não é um formulário. Cada seção é um conjunto de perguntas norteadoras, e o documento se escreve respondendo as que se aplicam. Duas consequências práticas:

1. Se a pergunta não se aplica à sua iniciativa, corte a seção inteira. PRD de 13 seções preenchidas por obrigação ninguém lê.
2. Se você não sabe responder uma pergunta que se aplica, isso É a descoberta que falta fazer. Anote na tabela de "itens a decidir ou pesquisar" (seção 11) com um dono, e siga.

## As 13 seções em uma linha cada

1. Visão Geral & Contexto: por quê, pra quem, e quem está no time.
2. Objetivos: o resultado esperado e como será o sucesso.
3. Contexto do Problema: dados e pesquisa que provam a dor.
4. Jornada do Usuário: a vida do usuário depois da entrega (JTBD + user stories em resumo).
5. Métricas de Sucesso: os números que vão dizer se funcionou.
6. Recursos Necessários: o que precisa existir pra viabilizar.
7. Dependências & Riscos: premissas e o que pode dar errado (com plano B).
8. Fora do Escopo: o que NÃO vamos fazer, por escrito.
9. Interação do Usuário: wireframes e protótipo (aponte pro Figma).
10. Critérios de Release: o plano de lançamento.
11. Perguntas & Objeções: antecipe o que vão perguntar e responda antes.
12. Roadmap & Iteração: a visão de longo prazo.
13. Oportunidades de Adoção: como fazer o usuário de fato usar.

## Jobs to Be Done: as 5 camadas

O JTBD descreve o que o usuário está tentando realizar, em camadas. Exemplo com o jovem do Corre Talent se candidatando a uma vaga:

| Camada | Pergunta | Exemplo |
| --- | --- | --- |
| Job principal | O que a pessoa quer realizar na vida? | Conseguir a primeira oportunidade de emprego |
| Job funcional | O que ela precisa executar? | Encontrar e se candidatar a vagas compatíveis com o perfil |
| Job emocional | Como ela quer se sentir? | Confiante, tratada com dignidade no processo |
| Job social | Como ela quer ser vista? | Como profissional pronta pro mercado |
| Job relacionado | O que mais ela faz junto? | Montar o currículo, preparar-se pra entrevista |

O erro comum é parar no funcional. O emocional e o social costumam explicar por que produtos funcionalmente iguais têm adoção diferente.

## A ponte com o Projeto CD (Mapa do Negócio)

As abas da planilha que você já preencheu são insumo direto do PRD. Nada se escreve do zero:

| Aba do Mapa do Negócio | Alimenta a seção do PRD |
| --- | --- |
| Persona (Ativ. 1) | 1 (pra quem) e 4 (jornada, JTBD) |
| Jornada do usuário (Ativ. 2) | 4 (jornada) |
| Matriz CSD (Ativ. 4) | 3 e 7 (certezas viram fatos; suposições e dúvidas viram premissas e itens a pesquisar) |
| Proposta de valor (Ativ. 7) | 1 e 2 (por quê e objetivos) |
| Plano de métricas (Ativ. 11) | 5 (métricas de sucesso) |
| User Story (aba do template) | 4 (as US em resumo; o detalhe segue o padrão de US) |
| TAM SAM SOM (Ativ. 9) e GTM (Atv. 12) | 13 (adoção e go-to-market) |

## Dois níveis de PRD

O mesmo template serve dois tamanhos de iniciativa, e a diferença aparece na seção 4:

- PRD de funcionalidade: cada user story em 1 ou 2 linhas (ator, objetivo, valor + DoR/DoD). Ex.: o filtro de habilidades.
- PRD de produto: um mapa por épico. Cada épico com nome, o que entrega em bullets e um "Objetivo estratégico:" de uma linha, mais o link pro documento oficial de US. Ex.: o PRD fundador do CorreTalent OS tem 9 épicos (Entrada, Perfil, Experiência, Carreira, Aprender, Parceiros, Vagas x2, Home).

E na seção 10, todo PRD que lança algo fecha com a "Condição de lançamento (mínimo aceitável)": a lista verificável do que TEM que estar funcionando pra apertar o botão. É o contrato de qualidade do release.

## PRD e User Story: quem é quem

- O PRD é a iniciativa: por quê, o quê, medida de sucesso. É o épico.
- A user story é a unidade de desenvolvimento: um comportamento testável de um ator.
- No PRD, cada US aparece em 1 ou 2 linhas (ator, objetivo, valor, DoR/DoD). O detalhe (Gherkin, UI/UX, regras) vive no doc da US, seguindo [[User Story — guia de ensino (curso ciclo básico)]].
- Nunca copie a US inteira pra dentro do PRD: cópia dupla diverge com o tempo.

## Erros clássicos do iniciante

- PRD-romance: 15 páginas que ninguém lê. Um PRD de funcionalidade cabe em 2 a 4.
- Métrica vaga: "melhorar a experiência do usuário" não é métrica. Métrica tem número, baseline e prazo: "reduzir buscas com zero resultado de 12% pra menos de 2% em 60 dias".
- Pular o Fora do Escopo: é a seção mais barata do documento e a que mais evita retrabalho.
- PRD escrito depois de construir só pra constar: o alinhamento já não aconteceu.
- Copiar a solução que o stakeholder pediu sem registrar o porquê: quando a solução mudar (e muda), ninguém lembra o problema original.
- Responder "depois definimos" dentro do texto: pendência vai pra tabela da seção 11 com dono, ou não existe.

## Antes de publicar (checklist do aluno)

- Alguém de fora do time entende o porquê em 2 minutos?
- O sucesso tem número, baseline e prazo?
- O que NÃO será feito está escrito?
- Todo risco tem plano B ou dono?
- As perguntas prováveis dos stakeholders já têm resposta?

## Exemplo preenchido

Um PRD real de mercado, retroativo de uma funcionalidade entregue no Corre Talent, está em [[PRD — exemplo preenchido (Corre Talent, filtro de habilidades)]]. Repare em duas coisas: as seções cortadas (modularidade em ação) e as métricas com números medidos de verdade.
