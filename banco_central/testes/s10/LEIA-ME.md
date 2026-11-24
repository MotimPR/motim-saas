# Testes das migrações do S10

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

Ordem, num banco vazio com os papéis `anon`, `authenticated` e `service_role` criados:

1. `migracoes_pg/0001_banco_central_v1.sql` (linha de base do esquema)
2. `banco_central/testes/s01/0_simulacro_do_repositorio.sql` (o mínimo do repositório do outbound; vem com as migrações do S01)
3. `0_complemento_do_simulacro.sql` (o que a carga do S10 usa a mais: as colunas de `cargas` e a auditoria com chave, carga e origem)
4. As duas migrações do S01: `motor_sinais_base_e_s01` e `s01_carga_e_classificacao`
5. `design/s10/s10_captura_rascunho.sql` e `design/s10/s10_papel_captura_rascunho.sql`
6. `1_captura_e_decisao.sql`

O teste para no primeiro erro e escreve um aviso por bloco que passou. Cobre: a carga repetida sem duplicar, a data da primeira matéria, o valor divergente, o casamento com o banco, a linha em `cargas`, a auditoria, a exclusão como marcação, as restrições, a decisão de ICP (na parte e, quando a parte tem empresa, pela função comum `empresa_decide_icp`) e o papel restrito.

Conferido em 24/11/2026 com as duas migrações do S01 tiradas do ramo delas: os 13 blocos passaram, e o teste de fluxo do sinal do S01 continuou passando com as tabelas do S10 no banco.

O que o simulacro não cobre: as tabelas reais do repositório têm mais colunas e gatilhos de trava. A primeira aplicação no banco de verdade é a conferência final.
