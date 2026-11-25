# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 6 | `6_s01_cadencia_motor.sql` | `s01_cadencia_motor` | Cria a função `s01_cadencia_motor()` e, com ela, a cadência `motor_s01` da estratégia `sinais_novas_liderancas_marketing`: planejada, vazia e com fonte `motor_sinais` |

Vem depois de `s01_resumo_do_dia` (20261125032202). Não altera tabela, visão nem outra função.

O que a migração grava no banco de verdade: uma linha em `cadencias`, na estratégia que já veio da Central, com o código `motor_s01`, a situação `planejada`, a fonte `motor_sinais` e a referência `S01`. Número de toques, dias, ordem dos canais e quem envia ficam sem valor até o CEO escolher a cadência (decisão do growth em 25/11/2026). Nenhuma inscrição e nenhum toque são criados, e nada é enviado.

Depois da revisão da sessão do repositório (25/11/2026), a função marca o autor na auditoria (`motor_sinais`, com a origem `s01_cadencia_motor`, quando quem chama não disse quem é), tem o acesso revogado como as outras funções do banco central e recusa devolver a cadência se ela tiver sido excluída.

Por que não colide com a cópia diária (combinado com a sessão do repositório em 25/11/2026): a cópia só cria e atualiza cadências com o código que vem da planilha, o código é único por estratégia, e o aviso "sumiu da aba" só olha inscrições com fonte `central`.

Antes de aplicar: a estratégia `sinais_novas_liderancas_marketing` tem id 9 e uma cadência, a `principal` (id 15), com 10 inscrições [medido, 25/11/2026]. Depois de aplicar, ela deve ter duas cadências, e a `principal` deve continuar igual.
