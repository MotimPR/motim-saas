# Testes das migrações do S01

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

Ordem, num banco vazio com os papéis `anon`, `authenticated` e `service_role` criados:

1. `migracoes_pg/0001_banco_central_v1.sql` (linha de base do esquema)
2. `0_simulacro_do_repositorio.sql` (o mínimo do repositório do outbound que a base usa)
3. `banco_central/migracoes/a_aplicar/1_motor_sinais_base_e_s01.sql`
4. `1_regra_de_cargo.sql` e `2_fluxo_do_sinal.sql`

Para a carga da coleta, num banco novo: passos 1 a 3, depois `banco_central/migracoes/a_aplicar/2_s01_carga_e_classificacao.sql` e `3_carga_da_coleta.sql`.

Cada arquivo de teste para no primeiro erro e escreve um aviso por bloco que passou.

O que o simulacro não cobre: as tabelas reais do repositório têm mais colunas, gatilhos de trava e a auditoria completa. A primeira aplicação no banco de verdade é a conferência final.
