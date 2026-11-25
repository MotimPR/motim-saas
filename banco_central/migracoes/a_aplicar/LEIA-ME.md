# Migrações a aplicar

Migrações aprovadas no desenho e ainda não aplicadas no banco. Quem aplica é a sessão do repositório, pelo conector do Supabase, depois do OK do growth. Depois de aplicada, cada uma vai para `banco_central/migracoes/<versão>_<nome>.sql`, com a versão que o Supabase devolver, e sai daqui.

| Ordem | Arquivo | Nome no Supabase | O que faz |
|---|---|---|---|
| 4 | `4_s01_porte_canal_e_perfil_publico.sql` | `s01_porte_canal_e_perfil_publico` | Leitura do porte em mil; cortar um rascunho corta só o canal, e descartar o sinal vira `sinal_descarta`; pessoa sem perfil público lido fica fora da fila e da aprovação |

Vem depois de `s01_correcoes_da_revisao` (20261125000745). Não altera tabela do repositório do outbound nem coluna de visão.

O que muda:

- `s01_porte_faixa` lê "1,5 mil funcionários" e "+ de 10.000". Na primeira carga (carga 6, 25/11/2026), "1,5 mil" virou 15, e cinco empresas grandes entraram como pequenas. Os dados já foram corrigidos; a migração corrige a função, antes da próxima carga.
- Cortar um rascunho não descarta mais o sinal, nem quando todos os canais com rascunho foram cortados: o sinal fica em `ajustar`. O descarte do sinal inteiro é `sinal_descarta(sinal, motivo, por)`, com o porquê, e não volta sozinho. Decisão do growth em 25/11/2026.
- `v_s01_avaliacao` ganha o motivo de saída `sem_perfil_publico_lido`, para a pessoa que só tem a chave `salesnav:`. Como `sinal_bloqueio` lê essa visão, o rascunho dela não pode ser aprovado, conferido nem enviado. O sinal continua somando pontos na conta. Decisão do growth em 25/11/2026.
- Na carga, quando o perfil público lido é de quem pediu para não ser abordado e a pessoa já tinha entrado só pelo Sales Navigator, esse registro ganha a marca de opt-out e o sinal dele sai, como marcação.

Antes de aplicar: o banco tem 43 sinais do S01 (carga 6) e 0 rascunhos. Nenhuma pessoa tem chave `salesnav:`, então o motivo novo não muda nenhum dos 43.
