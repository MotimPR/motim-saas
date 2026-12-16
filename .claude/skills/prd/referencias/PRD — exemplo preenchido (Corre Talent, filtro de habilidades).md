# PRD: exemplo preenchido (Corre Talent, filtro de habilidades)

Exemplo real e retroativo: PRD escrito em 2026-07-15 sobre a iniciativa "Filtro de habilidades AND/OR ranqueado", decidida e entregue em 2026-07-12 no Corre Talent. Os números são medidos, não inventados. Note a modularidade: as seções 6, 12 e 13 foram cortadas de propósito (uma linha explica o porquê). Fonte técnica: spec no vault da Corre (`02 - Corre Talent/Produto/Spec — Filtro de habilidades AND-OR ranqueado (2026-07-12).md`).

---

# PRD: Filtro de habilidades AND/OR ranqueado (Corre Talent)

## 1. Visão Geral & Contexto

| Campo | Valor |
| --- | --- |
| Nome do épico | Vitrine de Vagas: filtros que ajudam, não punem |
| Status do documento | Entregue (PRD retroativo) |
| Produto (PM) | Felipe |
| Designer | Sem designer: a UI reusa o painel de filtros existente |
| Tech Lead / Desenvolvedores | Sessões de agente (clone por sessão, PR por onda) |
| Redatores técnicos | Não se aplica |
| QA | Verificação por probe anon + Playwright nas 2 superfícies |

Por que estamos resolvendo: o filtro de habilidades da vitrine é multi-select com lógica E (AND) pura. Marcar mais habilidades reduz o resultado até esvaziar a página: o comportamento que queremos incentivar (o jovem declarar mais habilidades) é exatamente o que o produto pune.

Impacto no negócio: página vazia na vitrine é beco sem saída na jornada de empregabilidade, o core do Talent.

Para quem: jovem logado buscando vaga (Lucas, Talita) e visitante da vitrine pública.

Estado atual: filtro multi-select E puro no ar desde o PR #631; seções por categoria desde #631/#632.

## 2. Objetivos (Alinhamento Estratégico)

Resultado desejado: selecionar MAIS habilidades nunca piora a experiência. Nenhuma combinação de filtros retorna página vazia quando existe match parcial.

Sucesso é: o jovem marca 3 ou 4 habilidades e continua vendo uma lista útil, com as vagas que casam tudo no topo.

Conexão com o objetivo da empresa: quanto mais habilidades declaradas e filtradas, melhor o matching vaga-aluno, mais rápido o jovem acha vaga compatível.

Escopo resumido: trocar o E puro por lista única ranqueada por quantidade de habilidades casadas (matched_count), com divisor visual e badge de contagem nos cards.

## 3. Entendimento do Contexto do Problema

Dados medidos (2026-07-09 a 07-12):

- excel + vendas com E puro: 21 a 25 vagas. As mesmas duas com OU: 1.923.
- excel sozinho: 919; vendas sozinho: 701. Ou seja, cada habilidade extra marcada derruba o resultado em ordem de grandeza.
- Cobertura do vocabulário de habilidades no matching: 74,1% das menções (pós ondas de canonização #626/#627).

Dor principal: o usuário que mais se engaja com o filtro é o que mais vê página vazia.

Premissas:

- Técnica: índice GIN nas tags já existe; o predicado de overlap precisa estar NA RPC (lição registrada: filtro pós-paginação esvazia a vitrine).
- Produto: ranking mantém a utilidade do E (quem casa tudo aparece primeiro) sem o custo do vazio.
- Usuário: badge "3 de 4" comunica match parcial sem explicação.

## 4. Jornada do Usuário

Depois da entrega: o jovem marca quantas habilidades quiser; a lista vem ranqueada, com "Com todas as N" no topo (divisor) e as demais na sequência, cada card com badge "X de N". Marcar mais habilidades refina o topo em vez de esvaziar a página.

### Job to Be Done

| Camada | Descrição |
| --- | --- |
| Job principal | Conseguir uma vaga compatível com o que sei fazer |
| Job funcional | Filtrar a vitrine pelas minhas habilidades e comparar opções |
| Job emocional | Sentir que declarar mais habilidades me ajuda, não me pune |
| Job social | Me apresentar como candidato qualificado no que marco |
| Job relacionado | Completar o perfil de habilidades (picker do perfil, outra frente) |

### User Stories (resumo + link)

- [US-01-JOVEM] Lista ranqueada na área logada: a fim de achar vaga compatível sem esvaziar a busca, quero ver as vagas ranqueadas por habilidades casadas. DoR: spec aprovada, RPC definida. DoD: divisor + badge no ar, desempate por Smart Match.
- [US-02-VISITANTE] Lista ranqueada na vitrine pública: mesmo comportamento, desempate por recência. DoR/DoD análogos.

Detalhe completo (Gherkin, UI/UX, regras): spec no vault da Corre; US seguem o padrão canônico com épico = este PRD. Regra aplicada: badge e divisor só com N≥2 habilidades selecionadas.

## 5. Métricas de Sucesso

| Métrica | Baseline (07-12) | Alvo | Como medir |
| --- | --- | --- | --- |
| Página vazia com match parcial existente | acontecia (E puro) | zero | combinações de teste na vitrine |
| Resultado excel+vendas | 25 (E) | 1.923 ranqueadas (topo = 25 com todas) | probe na RPC |
| Latência da RPC sob anon | ~0,15s | manter <0,5s | probe anon 5/5 |

## 7. Dependências & Riscos

Premissas do time:

- RPCs `list_public_jobs` e `get_student_jobs_with_match` recebem o predicado e o `matched_skill_count`; assinaturas preservadas.
- Guard de service_role e grants preservados na migration.

Riscos:

- Timeout de statement sob anon/PostgREST (já aconteceu na frente irmã: erro 57014 que o SQL direto mascara). Plano B: piso de contagem e verificação SEMPRE via PostgREST com anon key, não só SQL direto.
- Freeze de deploy (janelas operacionais): migration via MCP fora das janelas.

## 8. Fora do Escopo

- Outras facetas do filtro (Tipo e Modelo já têm multi-select próprio).
- Busca textual e relevância além de habilidades.
- O picker de habilidades do perfil do aluno (frente separada, já entregue).
- O algoritmo de matching em si (f_skills não muda).

## 10. Critérios de Release / Plano de Execução

1. Migration com as RPCs ranqueadas aplicada via MCP (`20260712200000`), com verificação: probe anon 5/5 em ~0,15s + simulação do JWT do cron.
2. Front no PR #669: divisores + badges nas 2 superfícies, N≥2, verificado com Playwright.
3. Rollout direto, sem feature flag: mudança é aditiva (E puro vira caso especial do topo do ranking).

Condição de lançamento (mínimo aceitável):

- Nenhuma combinação de habilidades com match parcial retorna página vazia.
- Probe anon 5/5 abaixo de 0,5s nas duas RPCs.
- Divisor e badge renderizando nas 2 superfícies (verificado com Playwright), só com N≥2.
- Grants e guard de service_role preservados (verificação pós-migration).

## 11. Perguntas & Objeções

- "Por que não manter o E com um aviso de poucos resultados?" O aviso não resolve a punição; o ranking preserva a utilidade do E (topo) e elimina o vazio.
- "Por que só com 2 ou mais habilidades?" Com 1 habilidade não existe match parcial; ranking e badge virariam ruído.
- "Por que desempates diferentes?" Logado tem Smart Match (personalização); público não tem perfil, recência é o melhor proxy de utilidade.

| Item | Por que importa | Dono | Status |
| --- | --- | --- | --- |
| Desempate na vitrine pública | Utilidade da lista sem perfil logado | Felipe | Decidido: recência |
| Estender ranking a outras facetas | Consistência da experiência de filtro | Felipe | A pesquisar (backlog) |

Seções cortadas nesta iniciativa: 6 (sem recurso novo: infra existente), 9 (sem tela nova: reusa o painel; divisor e badge especificados na spec), 12 e 13 (funcionalidade dentro de produto vivo; roadmap e adoção vivem no backlog canônico do Talent).
