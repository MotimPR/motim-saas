# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 7 | `7_s01_optout_vaga_e_porte.sql` | `s01_optout_vaga_e_porte` | MOT-294: o pedido de um registro vale para os dois (opt-out nos dois; exclusão de dados junta os dois); o sinal com todos os canais cortados solta a vaga; a leitura do porte acerta a borda |

Vem depois de `s01_cadencia_motor` (20261125043311). Recria `s01_porte_faixa`, `v_s01_avaliacao` (mesmas colunas) e `s01_carga_coleta`. Não muda tabela, coluna de visão nem as funções comuns com o S10.

Medido em 25/11/2026, antes de aplicar: 0 opt-outs ou pedidos de exclusão, 0 chaves do Sales Navigator e 0 rascunhos no banco, então nenhum sinal muda de situação. A leitura nova do porte só vale para as próximas cargas; uma empresa já gravada leu "1 mil funcionários" e está na faixa de 501 a 1.000 (seria de 1.001 a 5.000), e continua fora do ICP nos dois casos.
