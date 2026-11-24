# S10: migrações da camada de captura (rascunho)

Dois arquivos, para o esquema `banco_central`. **Nenhum foi aplicado.**

- `s10_captura_rascunho.sql`: as tabelas `s10_materias`, `s10_operacoes` e
  `s10_operacao_partes`, as visões `v_s10_operacoes` e `v_s10_qualificacao`, a
  função de carga `s10_carga` e a função `s10_decide_icp`, que grava a decisão
  de ICP de cada empresa de operação.
- `s10_papel_captura_rascunho.sql`: o papel restrito `s10_captura`, que só
  executa a função de carga. Fica à parte porque é aprovado à parte.

Ficam fora da pasta das migrações de propósito. Pelo contrato entre os chats
(vault, "Motor de sinais - contrato entre os chats do S01 e do S10", seções 6,
8 a 10), a ordem é: as duas migrações do S01 (`motor_sinais_base_e_s01` e
`s01_carga_e_classificacao`) são aplicadas;
o Felipe aprova estas; elas são aplicadas pelo conector do Supabase; e o
arquivo entra em `banco_central/migracoes/<versão>_<nome>.sql`, com a versão
que o Supabase devolver.

## Convenções do repositório do outbound que a migração segue

- `carga_id` numérico, com chave para `banco_central.cargas(id)`. A função de
  carga abre a linha da carga e a fecha com o resumo. O tipo é `manual`, o
  único da lista de `cargas` que serve; um tipo próprio do motor de sinais é
  proposta para o contrato.
- `criado_por` pelo padrão do repositório, e `atualizado_em` e `atualizado_por`
  pelo gatilho `c_carimbo`, com `fn_carimbo()`.
- Auditoria ligada nas três tabelas, com `ligar_auditoria`.
- Exclusão como marcação nas três, com o gatilho `b_exclusao`, só no apagamento
  direto (`pg_trigger_depth() = 0`), como na base do motor. A única cascata de
  apagamento é da operação para as partes dela. Apagar uma empresa ou um sinal
  não apaga nada do S10: a parte perde a ligação e continua com o nome da
  empresa, que veio de matéria pública.
- A função marca quem gravou (`app.usuario`), a origem (`app.origem`) e a carga
  (`app.carga_id`), para a auditoria.

## Decisão de ICP

A fila de qualificação (`v_s10_qualificacao`) tem as mesmas colunas centrais da
fila do S01: proposta, motivo, decisão e observação. A decisão aceita os três
valores do S01 (`ICP`, `não é ICP`, `conferir porte`) e mais `acompanhar`, que
vale para anjo e semente e não põe a empresa no pool. Exceção não é valor: a
proposta explica no motivo e a decisão é `ICP` ou `não é ICP`. Quando a parte
tem empresa no banco, a decisão também vai pela função comum
`empresa_decide_icp`.

## O que foi conferido

Num Postgres 16 descartável, sobre a 0001, o simulacro do repositório do S01
e **as duas migrações do S01, tiradas do ramo delas** (commit 3c759f9). O roteiro está em `banco_central/testes/s10/` e usa o simulacro do
S01, sem arquivo próprio do S10:

- a carga roda duas vezes com a mesma operação sem duplicar, puxa a data para a
  matéria mais antiga e baixa a confiança quando o valor diverge;
- domínio igual casa a empresa; nome igual só vira candidata a revisar, e nome
  repetido no banco fica sem candidata;
- cada carga abre e fecha uma linha em `cargas`, e a auditoria registra cada
  inclusão e alteração com quem gravou, a origem e a carga;
- apagar uma matéria ou uma operação direto vira marcação, com quem apagou e o
  motivo; apagar a operação de vez leva as partes em cascata e solta as
  matérias; empresa apagada solta a ligação e a parte continua;
- fonte fora do vocabulário, data sem origem e carga sem lote são recusadas;
- a decisão de ICP de parte casada grava em `empresas` pela função comum, a de
  parte sem empresa fica só na parte, e decisão fora do vocabulário é recusada;
- o papel `s10_captura` executa a carga e não lê pessoas, as tabelas do S10, as
  visões, as cargas nem a auditoria, e não consegue decidir ICP;
- o teste de fluxo do sinal do S01 continua passando com as tabelas do S10 no
  banco.

## O que não foi conferido

- A migração não rodou no banco de verdade. O simulacro tem menos colunas e
  gatilhos que o repositório real.
- A rotina que preenche a proposta de ICP ainda não existe: toda parte nasce
  com a proposta "sem porte".
- A migração seguinte, que transforma a parte confirmada como ICP em linha de
  `sinais` e de `sinal_evidencias`, ainda não foi escrita.
  Cuidado para ela: apagar um sinal direto só marca `excluido_em`, e o
  `sinal_id` da parte continua preenchido. Toda leitura do sinal a partir da
  parte passa pela `v_sinais_ativos` ou filtra `excluido_em is null`, e parte
  cujo sinal foi excluído conta como parte sem sinal.

O formato do lote que a função recebe é o que
`motim_crawler.s10.simulacao.montar_lote` escreve em `lote.json`.
