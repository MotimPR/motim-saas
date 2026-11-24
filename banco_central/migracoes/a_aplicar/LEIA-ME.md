# Migrações do motor de sinais, a aplicar

Duas migrações do sinal S01 (troca do CMO ou da liderança de marketing ou comunicação), aprovadas em 24/11/2026 e ainda não aplicadas no banco. A base recebeu uma correção depois da aprovação, também aprovada em 24/11: o apagamento em cascata (pessoa ou empresa apagada) leva junto sinal, evidências e rascunhos, em vez de virar marcação.

| Ordem | Arquivo | Nome da migração no Supabase |
|---|---|---|
| 1 | `1_motor_sinais_base_e_s01.sql` | `motor_sinais_base_e_s01` |
| 2 | `2_s01_carga_e_classificacao.sql` | `s01_carga_e_classificacao` |

Depois de aplicar cada uma pelo conector do Supabase, mover o arquivo para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o banco gravar em `supabase_migrations.schema_migrations`, e apagar esta pasta.

A primeira é a base comum do motor de sinais: o chat do S10 só grava depois dela. O desenho e as decisões estão no vault, em "Motor de sinais - contrato entre os chats do S01 e do S10" (seções 2, 9 e 10) e em "Motor de sinais - captação do S01".

Os testes estão em `banco_central/testes/s01/` e rodam num Postgres local e descartável, sobre a linha de base `migracoes_pg/0001_banco_central_v1.sql` e um simulacro das tabelas e funções do repositório do outbound. Nenhum teste fala com o banco de verdade.
