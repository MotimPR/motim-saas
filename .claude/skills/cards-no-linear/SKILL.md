---
name: cards-no-linear
description: Padrão da MOTIM para criar, editar e organizar cards e projetos no Linear (time MOTIM, chave MOT). Use sempre que for criar ou editar issues, projetos, labels, responsáveis ou ligações no Linear da MOTIM, venha o pedido de uma reunião, de um estudo, do vault ou de um pedido direto ("cria um card", "joga no Linear", "quebra em tarefas").
---

# Cards no Linear da MOTIM

A fonte é o `Planejamento e Roadmap/Linear/Playbook MOTIM de Linear e reuniões.md` no vault, seção 3. Leia antes de começar. **Se esta skill e o playbook divergirem, vale o playbook.** Esta skill traz só os gatilhos e os passos e aponta para o playbook. O mesmo playbook serve as skills `reuniao-para-vault-e-linear`, `cards-no-linear` e `linear-registro-arquivados` (exceção registrada à regra "um playbook, uma skill": três passos do mesmo processo).

## Passos

0. Permissão: o Claude cria e edita no Linear sem pedir confirmação a cada card, mas pergunta quando a decisão de conteúdo é do usuário (`Memórias/Linear - livre para criar e editar.md`). Estrutura do Linear: `Planejamento e Roadmap/Linear/Linear da Motim.md`.
1. **Antes de criar** (3.2): buscar duplicados com `list_issues` (`query`); conferir projetos com `list_projects`; ler o que o vault já tem; na dúvida, perguntar com opções de clique (tarefa ou exemplo, nome genérico, responsável, prazo, card novo ou comentário).
2. **Escrever o card** (3.3): título com verbo no infinitivo; descrição com Problema ou Contexto, O que fazer, Pronto quando e Fonte; Agent notes recolhível no fim.
3. **Campos** (3.4): time MOT; projeto sempre; um label de cada grupo (Área, Tipo, Cliente; cliente novo com `save_issue_label`, `parent: "Cliente"`); responsável Felipe ("me") ou Gaba; status; prioridade; prazo só com data combinada.
4. **Executor fora do Linear** (3.5): Michel, Danilo e Tupi ficam com o Gaba como responsável, com prefixo `[Nome]`, label `Executor-Nome` e linha "Quem faz".
5. **Ligações e projetos** (3.6 e 3.7): `blocks`, `blockedBy`, `relatedTo`; projeto novo só para demanda grande, com label de Frente, e aviso no fim. O projeto é o épico: não criar card épico nem card que só junta outros; o épico vai como seção "Épico: ..." no fim da descrição do projeto (`save_project` com `patch`).
6. **Depois de criar** (3.8): registrar no vault o que for regra ou decisão; responder com os IDs, os comentários, as ligações e o que ficou de fora.

Regras de dados e pessoas: seção 5 do playbook.
