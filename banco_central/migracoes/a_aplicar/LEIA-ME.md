# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

Espera aplicação:

- `repositorio_12_abas_fila_por_nome.sql`: abas [Fila] com prefixo `[Fila] ` ou `Fila | `, cabeçalhos da visão em `abas_fila.cabecalhos` e o cadastro da Direito USP renomeado para `Fila | Direito USP`. Tem trava: para sem mudar nada se a visão não devolver 79 colunas. Ensaiada em produção em 04/12/2026 (`banco_central/testes/repositorio/12_abas_fila_por_nome.sql`). Vai junto com a função `copia-central` nova e o `apps_script.gs` novo, nesta ordem.

- `lgpd_1_apagar_pessoa.sql` (MOT-292): a exclusão de pessoa por LGPD (`banco_central.apagar_pessoa_lgpd`), a lápide no formato canônico (perfil, e-mails, ids do Apollo e do HubSpot e registros do histórico, só hash) e a trava que impede qualquer carga de recriar a pessoa. Depende de `historico_1` e `historico_2`, já aplicadas; tem trava de ordem e altera a carga do histórico pelo texto que está no banco, com trava de trecho. Testada em `banco_central/testes/s01/10_exclusao_lgpd.sql`.

- `repositorio_14_perfil_nao_achado.sql` (espera aplicação; rascunho de 10/12/2026, a aprovar pelo growth): motivo de saída novo `perfil_nao_achado` (status `fora_da_fila`, reversível) com o detalhe `cvm_perfil_nao_achado`, marcado em 26 elegíveis da checagem da CVM sem perfil achado com certeza (checagens de 05 e 06/12/2026); a `v_fila_direito_usp_aba` deixa de devolver esse motivo; o rótulo de graduação "a confirmar" passa a dizer a origem real (lista do Apollo, CVM, Sales Navigator); e as duas visões voltam a ter `security_invoker = true`. Depende da `repositorio_13`, já aplicada; tem trava de ordem, de trecho e de contagem. Ensaio em `banco_central/testes/repositorio/14_perfil_nao_achado.sql`, ainda não rodado.

Aplicada em 06/12/2026, com o OK do growth (Felipe), e conferida por md5 contra o arquivo: `repositorio_13_nao_e_direito_usp` (20261206041152, PR 44). Resultado conferido depois: nenhuma pessoa com `sem_graduacao`, 252 com `nao_e_direito_usp` (outra universidade 105, outro curso na USP 60, não informado 47, só pós na USP 38, não concluiu 1, Direito em Ribeirão Preto 1), a função de carga e a visão com o texto novo, e a visão da aba (573 linhas) sem nenhuma pessoa `nao_e_direito_usp`.

Aplicadas em 25/11/2026, com o OK do growth, nesta ordem, e conferidas por md5 contra o arquivo: `s01_optout_vaga_e_porte` (20261125142130, PR 32), `historico_1_abordagens_historicas` (20261125145347) e `historico_2_optout_hubspot` (20261125150019, PR 33). A `v_s01_avaliacao` passou a ter as colunas `historico_pessoa` e `historico_empresa`; uma migração nova que mexa nela parte do texto que está no banco, sem tirar essas colunas.
