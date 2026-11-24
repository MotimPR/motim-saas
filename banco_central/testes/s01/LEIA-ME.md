# Testes das migrações do S01

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

Ordem, num banco vazio com os papéis `anon`, `authenticated` e `service_role` criados:

1. `migracoes_pg/0001_banco_central_v1.sql` (linha de base do esquema)
2. `0_simulacro_do_repositorio.sql` (o mínimo do repositório do outbound que a base usa)
3. `banco_central/migracoes/20261124214449_motor_sinais_base_e_s01.sql`
4. `1_regra_de_cargo.sql` e `2_fluxo_do_sinal.sql`

Para a carga da coleta, num banco novo: passos 1 a 3, depois `banco_central/migracoes/20261124214625_s01_carga_e_classificacao.sql` e `3_carga_da_coleta.sql`.

Cada arquivo de teste para no primeiro erro e escreve um aviso por bloco que passou.

O simulacro tem a tabela de cargas, a auditoria e as funções de carimbo, de exclusão como marcação e de auditoria como estavam no banco em 24/11/2026. O teste do S10 (`banco_central/testes/s10/`) usa o mesmo arquivo.

O que o simulacro não cobre: as tabelas reais de toques, inscrições, respostas e reuniões têm mais colunas e os gatilhos de trava. A primeira aplicação no banco de verdade é a conferência final.
