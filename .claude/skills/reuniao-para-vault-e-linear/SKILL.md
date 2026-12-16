---
name: reuniao-para-vault-e-linear
description: Processa a transcrição e as anotações de uma reunião da MOTIM (Gemini, Meet, .docx ou texto colado) e transforma em dores, demandas, cards no Linear e resumo revisado no vault. Use sempre que o usuário mandar uma transcrição ou anotações de reunião (daily de vendas, daily de pré-vendas, Gaba e Fe, weekly, reunião com cliente) ou pedir "entender as dores", "entender as demandas", "criar cards da reunião" ou "subir a reunião para o vault".
---

# Reunião para o vault e o Linear

A fonte é o `Planejamento e Roadmap/Linear/Playbook MOTIM de Linear e reuniões.md` no vault, seção 2. Leia antes de começar. **Se esta skill e o playbook divergirem, vale o playbook.** Esta skill traz só os gatilhos e os passos e aponta para o playbook. O mesmo playbook serve as skills `reuniao-para-vault-e-linear`, `cards-no-linear` e `linear-registro-arquivados` (exceção registrada à regra "um playbook, uma skill": três passos do mesmo processo).

**Regra de ouro: ler a transcrição inteira, do primeiro ao último minuto.** As anotações do Gemini são índice, nunca fonte única.

## Passos

0. **Antes** (2.0): ler as memórias de estilo de trabalho e do Linear; ver se a reunião já tem nota em `Reuniões/`; escolher a pasta pelo tipo.
1. **Ler tudo** (2.1): converter para texto no scratchpad (nunca no vault); anotações do Gemini primeiro, depois a transcrição inteira em blocos de cerca de 28 mil caracteres; anotar o que o Gemini não trouxe; sem transcrição, procurar o Google Doc e perguntar; exemplo não é tarefa; confirmar quem é quem.
2. **Conferir o que existe** (2.2): cards parecidos no Linear, notas no vault, tensões com decisões registradas.
3. **Propor e pedir aprovação** (2.3): dores, demandas e cards propostos; questionar cada tarefa de volta com a ferramenta de perguntas, em rodadas de até 4, antes de criar.
4. **Criar no Linear** (2.4), pela skill `cards-no-linear`.
5. **Escrever a nota no vault** (2.5), no modelo do playbook, com `_MOC`, commit e push.
6. **Checagem final e fechamento** (2.6 e 2.7).

Regras de dados e pessoas: seção 5 do playbook.
