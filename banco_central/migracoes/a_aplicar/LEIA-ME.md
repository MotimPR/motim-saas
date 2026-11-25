# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 5 | `5_s01_resumo_do_dia.sql` | `s01_resumo_do_dia` | Cria a visão `v_s01_resumo`: uma linha, só com contagens, para o bloco do S01 na rotina diária das cadências |

Vem depois de `s01_porte_canal_e_perfil_publico` (20261125025512). Só cria uma visão: não muda dado, regra, tabela nem visão que já existe.

O que a visão lê: a `v_s01_avaliacao`, os rascunhos, a `v_s01_classificacao_icp` e a `v_performance_sinal`. Não tem nome de pessoa, de empresa, cargo nem link: só data, número e dois objetos de contagem (por nível e por motivo de saída).

Conferência antes de aplicar: o mesmo select, rodado no banco em 25/11/2026 sem criar a visão, devolveu 109 sinais, 61 elegíveis, 27 vencendo em 7 dias, 48 fora pela regra e 19 empresas a classificar, os mesmos números das contas feitas à mão no dia.

Depois de aplicada, o bloco do S01 entra na tarefa agendada "Rotina diária das cadências", que já roda só com select no banco.
