# S10: migração da camada de captura (rascunho)

`s10_captura_rascunho.sql` cria as tabelas `s10_materias`, `s10_operacoes` e
`s10_operacao_partes`, as visões `v_s10_operacoes` e `v_s10_qualificacao`, a
função de carga `s10_carga` e o papel restrito `s10_captura`, no esquema
`banco_central`.

**Não foi aplicada e ainda não tem número.** Fica fora de `migracoes_pg/` de
propósito: o aplicador roda o que está lá, e o número só sai depois de a
migração base do motor de sinais (a do S01) entrar e ser aplicada, como manda o
contrato entre os chats (vault, "Motor de sinais - contrato entre os chats do
S01 e do S10", seções 6 e 8).

O que já foi conferido, num Postgres 16 descartável, sobre a 0001:
- a carga roda duas vezes com a mesma operação sem duplicar, puxa a data para a
  matéria mais antiga e baixa a confiança quando o valor diverge;
- domínio igual casa a empresa; nome igual só vira candidata a revisar;
- fonte fora do vocabulário, data sem origem e carga sem identificação são
  recusadas;
- o papel `s10_captura` executa a carga e não lê pessoas, operações nem as
  visões.

O que falta: testar junto com a migração base do motor; um teste no
repositório com o Postgres descartável (`tests/pg_descartavel.py`); e a
migração seguinte, que transforma a parte confirmada como ICP em linha de
`sinais` e de `sinal_evidencias`.

O formato do lote que a função recebe é o que `motim_crawler.s10.simulacao.montar_lote`
escreve em `lote.json`.
