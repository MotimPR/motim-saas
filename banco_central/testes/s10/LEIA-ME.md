# Testes das migrações do S10

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

Ordem, num banco vazio com os papéis `anon`, `authenticated` e `service_role` criados:

1. `migracoes_pg/0001_banco_central_v1.sql` (linha de base do esquema)
2. `banco_central/testes/s01/0_simulacro_do_repositorio.sql` (o mínimo do repositório do outbound, com `cargas` e a auditoria como no banco; vem com as migrações do S01)
3. As duas migrações do S01: `banco_central/migracoes/20261124214449_motor_sinais_base_e_s01.sql` e `banco_central/migracoes/20261124214625_s01_carga_e_classificacao.sql`
4. `design/s10/s10_captura_rascunho.sql` e `design/s10/s10_papel_captura_rascunho.sql`
5. `1_captura_e_decisao.sql`

O simulacro é um só, o do S01: este roteiro só roda com as migrações e os testes do S01 na árvore, ou seja, depois de o PR do S01 entrar na main. **O simulacro precisa aceitar o tipo de carga `motor_sinais`**, que o banco real já tem; enquanto ele não aceitar, a carga do S10 falha no passo 5.

O teste para no primeiro erro e escreve um aviso por bloco que passou. Cobre: a chave de nome (os mesmos pares que o teste do Python lê deste arquivo), a carga repetida, o casamento com o banco, a linha em `cargas`, a auditoria, a chave do coletor que muda entre rodadas, duas rodadas da mesma empresa, o dado melhor que entra depois, as duas compradoras, a operação excluída que não volta, as restrições, a decisão de ICP, a confirmação da empresa candidata, o apagamento direto e em cascata e o papel restrito.

Conferido em 24/11/2026 com o simulacro e as duas migrações do S01 tirados do ramo delas: os 40 blocos passaram, e o teste de fluxo do sinal do S01 continuou passando com as tabelas do S10 no banco. Nessa rodada o tipo `motor_sinais` foi acrescentado ao simulacro à mão, porque o arquivo do S01 ainda não o tinha.

O que o simulacro não cobre: as tabelas reais do repositório têm mais colunas e gatilhos de trava. A primeira aplicação no banco de verdade é a conferência final.
