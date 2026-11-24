# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 3 | `3_s01_correcoes_da_revisao.sql` | `s01_correcoes_da_revisao` | Correções da revisão do PR 24 nas duas migrações do S01 já aplicadas (`motor_sinais_base_e_s01` e `s01_carga_e_classificacao`): deduplicação, regra de 2 por empresa, travas de aprovação por canal, pontuação, casamento de empresa na carga, opt-out, líder antigo, recarga e regra de cargo |

Vem depois de `repositorio_5_correcoes_da_revisao` (20261124222930). Não altera tabela do repositório do outbound: `sinal_rascunhos.toque_id` aponta para `toques`, sem mexer em `toques`.

Antes de aplicar, vale conferir que o banco continua sem sinal do motor e sem rascunho (0 linhas em 24/11/2026): a migração troca a restrição única de `chave_dedup` por um índice parcial e cria travas em `sinal_rascunhos`.

Muda para quem usa a base do motor (aviso ao chat do S10):

- `chave_dedup` é única só entre os sinais não excluídos. Um `on conflict (chave_dedup)` precisa repetir o filtro: `on conflict (chave_dedup) where excluido_em is null`.
- `sinal_marca_enviado` mudou de assinatura: agora recebe o sinal, o rascunho que saiu, quem enviou e, opcional, o toque.
- A situação do sinal passa a sair dos rascunhos (`sinal_situacao_recalcula`), pela última versão de cada canal. Sinal `registrado`, `acompanhar`, `enviado`, `expirado` e `descartado` não é mexido.
- Rascunho nasce `pendente`: `insert` com outro status é recusado.
