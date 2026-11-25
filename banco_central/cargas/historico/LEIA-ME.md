# Carga do histórico de abordagens de 2023 a 2026

O banco central passa a saber quem já foi abordado pelo Pipedrive, pela RD Station e pelo Apollo antigo, para ninguém ser abordado de novo sem querer. O levantamento, as decisões e os números estão no vault: `Outbound e Vendas/Cockpit de pré-vendas/Histórico de abordagens de 2023 a 2026 - levantamento e desenho.md`.

## O que tem aqui

- `monta_lotes.py`: lê os arquivos originais de cada fonte e escreve os lotes em JSON, no formato da função `banco_central.carga_abordagens_historicas`. Na tela saem só contagens.

A estrutura (tabelas `historico_contatos` e `abordagens_historicas`, as visões e a função de carga) está na migração `historico_1_abordagens_historicas`. O teste é o `banco_central/testes/s01/8_historico_de_abordagens.sql`.

## Dado pessoal

Os arquivos de origem e os lotes têm e-mail e perfil de pessoas. **Nada disso entra neste repositório, no vault, no Slack ou no chat.** As duas pastas (a de origem e a de saída) ficam fora do repositório, no espaço temporário de quem roda, e são apagadas no fim.

## De onde vem cada fonte

| Fonte | Origem | O que conta |
|---|---|---|
| Pipedrive | A cópia de segurança de 19/10/2026 (pasta Bases do drive `1. Revenue`): `activities`, `people`, `organizations`, `deals` e `deal_participants` | Atividades concluídas com pessoa (e-mail, Snov.io, FUP, chamada, WhatsApp, LinkedIn, reuniões, no-show e proposta), a pessoa que esteve num negócio e o último e-mail enviado pela caixa sincronizada. Tarefa e Lembrete não contam |
| RD Station | A exportação de todos os leads de 19/11/2026 e a lista dos envios dos últimos 12 meses | E-mail marketing. A RD não exporta quem recebeu cada envio: entram os envios para a base inteira (3.000 enviados ou mais), para quem estava apto a e-mail e já era lead na data, com a precisão `estimada`. Base legal Recusado vira bloqueio |
| Apollo | A leitura pelo conector, sem gastar crédito: sequências, contatos inscritos, tarefas concluídas, descadastros e os e-mails 1:1 dos últimos 180 dias (`emails_avulsos.jsonl`) | Inscrição em sequência com envio (a data é a de entrada na sequência), convite e mensagem de LinkedIn das tarefas e e-mail 1:1 enviado pela caixa sincronizada. Ver perfil e interagir com post não contam, nem as ligações baixadas em lote em 08/01/2026. Descadastro vira bloqueio |
| HubSpot | O opt-out de e-mail (`hs_email_optout`), lido pelo conector em `optout.jsonl` (migração `historico_2`, card MOT-308) | Só o bloqueio, sem abordagem: vira descadastro. O bounce não entra |

## Como rodar

```bash
python3 -I monta_lotes.py pipedrive <pasta da cópia do Pipedrive> <pasta de saída>
```

```bash
python3 -I monta_lotes.py rd <csv dos leads> <csv dos envios> <pasta de saída>
```

```bash
python3 -I monta_lotes.py apollo <pasta com a leitura do Apollo> <pasta de saída>
```

```bash
python3 -I monta_lotes.py hubspot <pasta com optout.jsonl> <pasta de saída>
```

Cada lote tem até 1.500 contatos. A carga chama a função uma vez por lote e pode repetir sem duplicar:

```sql
select banco_central.carga_abordagens_historicas('<lote em json>'::jsonb, null, '<quem está carregando>');
```

Depois da carga, `select * from banco_central.v_historico_resumo;` dá as contagens por fonte. As duas tabelas ficam fora da auditoria (decisão de 25/11/2026): cada lote fica registrado em `cargas`, com as contagens no resumo.

## Ordem com o PR 32

A migração do histórico altera a regra do S01 a partir do texto que está no banco e só acrescenta o que é dela. Ela vem depois da `s01_optout_vaga_e_porte` (PR 32), que reescreve a mesma visão inteira: se o PR 32 ainda não estiver aplicado, a migração do histórico para com um aviso e não muda nada.

Aplicadas no banco em 25/11/2026, nesta ordem: `s01_optout_vaga_e_porte` (20261125142130), `historico_1_abordagens_historicas` (20261125145347) e `historico_2_optout_hubspot` (20261125150019), cada uma conferida por md5 contra o arquivo. A carga dos lotes é um passo à parte.

## Limites conhecidos

- **RD Station:** os destinatários são estimados. Sem data de criação nem de conversão, vale a etiqueta de importação mais antiga (`importacao-AAAA-MM-DD`); o lead sem nenhuma das três fica fora da estimativa, e o script diz quantos (4 na exportação de 19/11/2026). Os envios com "Envio inteligente" para parte da base (de 1.200 a 1.400 por envio) ficam de fora, porque não se sabe quem recebeu.
- **Apollo:** o conector devolve no máximo 1.500 tarefas; das 2.862 de LinkedIn concluídas, entraram as 1.500 lidas. Quem ficou de fora já está no histórico pela inscrição na sequência.
- **Pipedrive:** 622 atividades concluídas não têm pessoa, e a caixa sincronizada só guarda a data do último e-mail.
