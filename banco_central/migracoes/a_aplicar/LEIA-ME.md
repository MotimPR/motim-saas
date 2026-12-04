# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

Espera aplicação:

- `repositorio_12_abas_fila_por_nome.sql`: abas [Fila] com prefixo `[Fila] ` ou `Fila | `, cabeçalhos da visão em `abas_fila.cabecalhos` e o cadastro da Direito USP renomeado para `Fila | Direito USP`. Tem trava: para sem mudar nada se a visão não devolver 79 colunas. Ensaiada em produção em 04/12/2026 (`banco_central/testes/repositorio/12_abas_fila_por_nome.sql`). Vai junto com a função `copia-central` nova e o `apps_script.gs` novo, nesta ordem.

- `lgpd_1_apagar_pessoa.sql` (MOT-292): a exclusão de pessoa por LGPD (`banco_central.apagar_pessoa_lgpd`), a lápide no formato canônico (perfil, e-mails, ids do Apollo e do HubSpot e registros do histórico, só hash) e a trava que impede qualquer carga de recriar a pessoa. Depende de `historico_1` e `historico_2`, já aplicadas; tem trava de ordem e altera a carga do histórico pelo texto que está no banco, com trava de trecho. Testada em `banco_central/testes/s01/10_exclusao_lgpd.sql`.

Aplicadas em 25/11/2026, com o OK do growth, nesta ordem, e conferidas por md5 contra o arquivo: `s01_optout_vaga_e_porte` (20261125142130, PR 32), `historico_1_abordagens_historicas` (20261125145347) e `historico_2_optout_hubspot` (20261125150019, PR 33). A `v_s01_avaliacao` passou a ter as colunas `historico_pessoa` e `historico_empresa`; uma migração nova que mexa nela parte do texto que está no banco, sem tirar essas colunas.
