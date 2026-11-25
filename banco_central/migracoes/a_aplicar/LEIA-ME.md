# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

Nenhuma migração espera aplicação agora.

Aplicadas em 25/11/2026, com o OK do growth, nesta ordem, e conferidas por md5 contra o arquivo: `s01_optout_vaga_e_porte` (20261125142130, PR 32), `historico_1_abordagens_historicas` (20261125145347) e `historico_2_optout_hubspot` (20261125150019, PR 33). A `v_s01_avaliacao` passou a ter as colunas `historico_pessoa` e `historico_empresa`; uma migração nova que mexa nela parte do texto que está no banco, sem tirar essas colunas.
