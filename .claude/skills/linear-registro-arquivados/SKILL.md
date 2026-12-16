---
name: linear-registro-arquivados
description: Registra no vault tudo o que sai do Linear da MOTIM. Confere os abertos já entregues, leva os cards épicos para a descrição do projeto (o projeto é o épico), lê os cards nas colunas Done, Canceled e Duplicate, escreve um documento por rodada em Planejamento e Roadmap/Linear/Linear - registro dos cards arquivados/ (tabela resumo e um resumo de 2 ou 3 frases por card), faz commit e push e avisa no Slack #management-growth-produto com o link do documento no GitHub. Use quando o usuário pedir "registrar os arquivados", "fazer o registro do Linear", "antes de arquivar os cards", "limpar o Linear" ou rodar a rotina de arquivamento.
---

# Registro dos cards arquivados do Linear

A fonte é o `Planejamento e Roadmap/Linear/Playbook MOTIM de Linear e reuniões.md` no vault, seção 4. Leia antes de começar. **Se esta skill e o playbook divergirem, vale o playbook.** Esta skill traz só os gatilhos e os passos e aponta para o playbook. O mesmo playbook serve as skills `reuniao-para-vault-e-linear`, `cards-no-linear` e `linear-registro-arquivados` (exceção registrada à regra "um playbook, uma skill": três passos do mesmo processo).

## Passos

0. **Antes:** ler as memórias de estilo de trabalho e do Slack sem emoticon e a nota `Planejamento e Roadmap/Linear/Linear da Motim.md`.
1a. **Conferir os abertos já entregues** (4.0): varrer os cards abertos (descrição e comentários) contra o "Pronto quando"; mostrar ao Felipe os entregues, com a prova, e os parciais; com o OK dele, os entregues vão para Done com um comentário que cita a prova e entram na rodada.
1b. **Cards épicos viram projeto** (4.0b): o projeto é o épico; cada card em status de épico (Epic, Epic in Progress) tem as sub-issues conferidas, o conteúdo levado para uma seção "Épico: ..." no fim da descrição do projeto, um comentário dizendo para onde foi, e vai para Done como "Encerrado como épico".
1. **Ler os cards** (4.1): `list_issues` no time MOT, status Done, Canceled, Duplicate e coluna Arquivar, paginando até o fim; tirar os já registrados; mostrar a contagem por status e perguntar se segue com todos.
2. **Escrever o documento** (4.2): `Planejamento e Roadmap/Linear/Linear - registro dos cards arquivados/AAAA-MM-DD Registro.md`, no modelo do playbook.
3. **Índices, commit e push** (4.3).
4. **Avisar no Slack** (4.4): canal #management-growth-produto (ID `C0CGPCAKASK`), com `slack_send_message`, sem emoticon, com o link do GitHub conferido e os números conferidos por script.
5. **Arquivar** (4.5): é sempre do Felipe, pela tela do Linear; tudo o que sai fica junto na coluna Done (a Arquivar não é mais usada), depois de guardar o conteúdo integral de cada card. Arquivar, não excluir; depois que o Felipe arquivar, conferir o `archivedAt` com `get_issue`.
6. **Fechar** (4.6).

Regras de dados e pessoas: seção 5 do playbook.
