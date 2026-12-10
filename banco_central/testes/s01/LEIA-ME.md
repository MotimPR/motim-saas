# Testes das migrações do S01

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

## Como rodar

Os testes rodam sobre a cadeia real de migrações do banco central: todos os arquivos de `banco_central/migracoes/`, em ordem de versão, e depois os de `banco_central/migracoes/a_aplicar/`.

```bash
PSQL="psql -h /caminho/do/socket" banco_central/testes/s01/roda.sh
```

`PSQL` é o comando do psql com a conexão de um superusuário local. O roteiro cria os papéis `anon`, `authenticated` e `service_role` se faltarem, monta um banco com a cadeia, roda cada arquivo de teste numa cópia nova dele e apaga tudo no fim (`MANTER=1` deixa o banco `s01_teste_base` para inspeção).

Enquanto o PR 23 (as migrações do banco central) não entra na main, as migrações dele vêm de uma pasta à parte:

```bash
git archive origin/feat/banco-central-migracoes banco_central/migracoes | tar -x -C /tmp/cadeia
PSQL="psql -h /caminho/do/socket" banco_central/testes/s01/roda.sh /tmp/cadeia/banco_central/migracoes
```

Alguns valores reais foram tirados do repositório e viraram marcador nas migrações do PR 23 (o hash da carga temporária, a turma e os anos da janela de época). O roteiro põe um valor de teste onde o marcador não é texto, só na cópia temporária. Se um marcador novo aparecer, a cadeia para naquele arquivo e o roteiro diz qual.

## O que cada arquivo confere

| Arquivo | O que confere |
|---|---|
| `1_regra_de_cargo.sql` | A regra de cargo, caso a caso, inclusive "pr" como Paraná e "chefe de marketing" |
| `2_fluxo_do_sinal.sql` | Os motivos de saída da regra do S01, a deduplicação entre fontes, a pontuação (só o que passa na regra), a aprovação por canal com as travas, o envio com rascunho e toque, a exclusão como marcação e em cascata |
| `3_carga_da_coleta.sql` | A carga da aba "Coleta S01": linhas puladas, data estimada, post, casamento de empresa, opt-out, recarga sem duplicar, troca de chave e pessoa em dobro, classificação de ICP |
| `4_correcoes_da_revisao.sql` | Os cenários que a revisão do PR 24 reproduziu: sinal apagado e recarga, colisão de chave na troca de mês, 2 por empresa, opt-out e vencido, post distante |
| `5_resumo_do_dia.sql` | A visão `v_s01_resumo`: linha zerada com o banco vazio, sem coluna de texto, elegíveis por nível, vencimento em 7 dias, fora pela regra por motivo e cada passo do rascunho até o envio |
| `6_cadencia_motor.sql` | A cadência `motor_s01`: a função falha sem a estratégia, cria a cadência planejada e vazia com fonte própria, não duplica e não mexe na cadência que vem da Central; marca o autor na auditoria, tem o acesso revogado e recusa a cadência excluída |
| `7_optout_vaga_e_porte.sql` | MOT-294: porte na borda ("1 mil", "10 mil", seguidores no mesmo texto); sinal com todos os canais cortados solta a vaga e volta com versão nova; opt-out do registro do Sales Navigator vale para o do perfil público; pedido de exclusão junta os dois registros e não deixa a trava aberta |
| `8_historico_de_abordagens.sql` | O histórico de abordagens de 2023 a 2026 (migração `historico_1`): a carga (chaves no formato do banco, recarga sem duplicar, bloqueio que não se desfaz, lápide), a ligação com pessoas e empresas feita na leitura, os 180 dias e o bloqueio no S01, o teto de 2 por empresa sem o histórico, a fila da Direito USP com os toques da Central e o aviso na coluna de andamento da aba | Depende da migração `s01_optout_vaga_e_porte` (versão 20261125142130), que vem antes na cadeia. |
| `9_optout_hubspot.sql` | O opt-out de e-mail do HubSpot (migração `historico_2`): vira bloqueio com o aviso "HubSpot", tira a pessoa do S01 e da fila da Direito USP, não vira aviso de empresa, e fonte desconhecida continua recusada |
| `10_exclusao_lgpd.sql` | A exclusão por LGPD (migração `lgpd_1`, MOT-292). Para antes de mudar qualquer coisa quando há chave em comum com outra pessoa (mostra ids e tipo, sem o valor), quando o motivo tem dado e quando falta o segredo. Apaga outbound (inclusive a inscrição sem pessoa), sinais, S10, fontes, o registro juntado e a pessoa. O que é de outra pessoa e aponta para a apagada perde só o ponteiro. O histórico fica só com o bloqueio, inclusive o de segundo grau. A linha da pessoa sai da foto, mas e-mail e perfil parecidos de outra pessoa ficam. A auditoria fica limpa. A lápide guarda hash com segredo de toda chave. A trava recusa a volta por qualquer chave e grafia. A carga do histórico e a cópia diária pulam e contam. Linhas de outras pessoas que citam a apagada vão para revisão. |

Cada arquivo para no primeiro erro e escreve um aviso por bloco que passou. Toda data é relativa ao dia em que o teste roda.

## O simulacro

`0_simulacro_do_repositorio.sql` é o mínimo do repositório do outbound sobre a linha de base antiga (`migracoes_pg/0001_banco_central_v1.sql`). Os testes do S01 não o usam mais; ele fica para o teste do S10 (`banco_central/testes/s10/`) enquanto aquele não passa para a cadeia real. As três migrações do S01 aplicam por cima dele.

## O que os testes não cobrem

- O banco de verdade é Postgres 17; o teste local roda em 16.
- O volume real: a avaliação do S01 e a `v_lideres_marketing` não foram medidas com as pessoas e empresas de verdade.
