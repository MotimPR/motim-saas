# S10: migrações da camada de captura (rascunho)

Dois arquivos, para o esquema `banco_central`. **Nenhum foi aplicado.**

- `s10_captura_rascunho.sql`: as tabelas `s10_materias`, `s10_operacoes` e
  `s10_operacao_partes`, as visões `v_s10_operacoes` e `v_s10_qualificacao` e a
  função de carga `s10_carga`.
- `s10_papel_captura_rascunho.sql`: o papel restrito `s10_captura`, que só
  executa a função de carga. Fica à parte porque é aprovado à parte.

Ficam fora da pasta das migrações de propósito. Pelo contrato entre os chats
(vault, "Motor de sinais - contrato entre os chats do S01 e do S10", seções 6,
8 e 10), a ordem é: a migração base do motor de sinais (a do S01) é aplicada;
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
- Exclusão como marcação nas três, com o gatilho `b_exclusao`.
- A função marca quem gravou (`app.usuario`), a origem (`app.origem`) e a carga
  (`app.carga_id`), para a auditoria.

## O que foi conferido

Num Postgres 16 descartável, sobre a 0001 e sobre uma cópia local da tabela
`cargas`, da tabela `auditoria` e das funções `fn_carimbo`, `fn_auditar`,
`chave_da_linha`, `fn_excluir_como_marcacao` e `ligar_auditoria`, com o texto
lido do banco em 24/11/2026:

- a carga roda duas vezes com a mesma operação sem duplicar, puxa a data para a
  matéria mais antiga e baixa a confiança quando o valor diverge;
- domínio igual casa a empresa; nome igual só vira candidata a revisar, e nome
  repetido no banco fica sem candidata;
- cada carga abre e fecha uma linha em `cargas`, e a auditoria registra cada
  inclusão e alteração com quem gravou, a origem e a carga;
- apagar uma matéria vira marcação, com quem apagou e o motivo;
- fonte fora do vocabulário, data sem origem e carga sem lote são recusadas;
- o papel `s10_captura` executa a carga e não lê pessoas, as tabelas do S10, as
  visões, as cargas nem a auditoria.

## O que não foi conferido

- A migração não rodou no banco de verdade nem junto com a migração base do
  motor, que ainda não está no repositório.
- O teste foi manual. Não há teste dele no repositório
  (`tests/pg_descartavel.py` pede o psycopg, que não estava instalado).
- A migração seguinte, que transforma a parte confirmada como ICP em linha de
  `sinais` e de `sinal_evidencias`, ainda não foi escrita.

O formato do lote que a função recebe é o que
`motim_crawler.s10.simulacao.montar_lote` escreve em `lote.json`.
