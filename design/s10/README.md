# S10: migrações da camada de captura (rascunho)

Dois arquivos, para o esquema `banco_central`. **Nenhum foi aplicado, e os dois
esperam o OK do growth.**

- `s10_captura_rascunho.sql`: as tabelas `s10_materias`, `s10_operacoes` e
  `s10_operacao_partes`, as visões `v_s10_operacoes` e `v_s10_qualificacao`, a
  função de carga `s10_carga` e as funções `s10_decide_icp` e
  `s10_confirma_empresa`.
- `s10_papel_captura_rascunho.sql`: o papel restrito `s10_captura` e o esquema
  `s10_coletor`, com a única função que o papel executa. Fica à parte porque é
  aprovado à parte.

Ficam fora da pasta das migrações de propósito. A ordem, pelo contrato entre os
chats (vault, "Motor de sinais - contrato entre os chats do S01 e do S10",
seções 6 e 8 a 11): o growth aprova; a sessão do repositório aplica pelo
conector do Supabase, depois das duas migrações do S01, que já estão no banco;
e cada arquivo entra direto como `banco_central/migracoes/<versão>_<nome>.sql`,
com a versão que o Supabase devolver.

## O que a migração segue do repositório do outbound

- `carga_id` numérico, com chave para `banco_central.cargas(id)`. A função de
  carga abre a linha da carga, com o tipo `motor_sinais`, e a fecha com o resumo.
- `criado_por` pelo padrão do repositório, e `atualizado_em` e `atualizado_por`
  pelo gatilho `c_carimbo`, com `fn_carimbo()`.
- Auditoria só em `s10_operacoes` e `s10_operacao_partes`, onde ficam as
  decisões de pessoa. Matéria é notícia pública, que dá para coletar de novo.
- Exclusão como marcação nas três, com o gatilho `b_exclusao`, só no apagamento
  direto (`pg_trigger_depth() = 0`), como na base do motor. A única cascata de
  apagamento é da operação para as partes dela. Apagar uma empresa ou um sinal
  não apaga nada do S10: a parte perde a ligação e continua com o nome da
  empresa, que veio de matéria pública.
- O vocabulário de fonte é o do motor, pela função `sinal_fonte_valida`.
- RLS ligada e forçada nas três tabelas.

## Como a carga acha a operação que já existe

1. Pela chave do lote, inclusive operação excluída. **Operação excluída não
   volta**: é o falso positivo que alguém apagou. As matérias novas ficam
   ligadas a ela, fora das filas, e nada mais muda.
2. Sem a chave, por família, empresa e data da primeira matéria a até 45 dias,
   só entre as não excluídas. A chave do coletor leva o mês da primeira matéria
   que ele viu, e esse mês muda quando a matéria mais antiga sai da janela de
   leitura. Não vale como a mesma operação quando as duas dizem o tipo, os tipos
   são diferentes e as datas estão a mais de 10 dias: semente em novembro e
   série A em dezembro são duas rodadas.

Dado melhor numa rodada seguinte entra: subtipo vazio é preenchido, e o tipo
dito pela matéria vence o inferido. Dois tipos ditos diferentes para a mesma
operação, ou duas compradoras diferentes, baixam a confiança ou pedem revisão.
Revisão feita por pessoa não é desfeita.

Quem gravou é sempre `coletor_s10`: o autor não vem do lote.

## Decisão de ICP e casamento com o banco

A fila de qualificação (`v_s10_qualificacao`) tem as mesmas colunas centrais da
fila do S01: proposta, motivo, decisão e observação. A decisão aceita os três
valores do S01 (`ICP`, `não é ICP`, `conferir porte`) e mais `acompanhar`, que
vale para anjo e semente e não põe a empresa no pool. Exceção não é valor: a
proposta explica no motivo e a decisão é `ICP` ou `não é ICP`. Quando a parte
tem empresa no banco, a decisão também vai pela função comum
`empresa_decide_icp`.

A carga só casa a parte com o banco por domínio ou por página do LinkedIn. O
lote do coletor ainda não manda nenhum dos dois, então hoje toda parte nasce
como candidata (`nome_a_revisar`) ou sem par, e quem casa é uma pessoa, pela
função `s10_confirma_empresa`.

## O papel restrito

O papel `s10_captura` nasce sem login e **não recebe uso do esquema
`banco_central`**. Ele só enxerga o esquema `s10_coletor`, com a função
`s10_coletor.carga`, que repassa o lote para a `banco_central.s10_carga`. Assim
ele não executa nenhuma função do `banco_central`, nem as que forem criadas
depois sem o revoke.

O revoke de privilégio padrão por esquema, sugerido na revisão, não tem efeito
no Postgres: o EXECUTE que toda função nova dá a PUBLIC só sai com o revoke
global, sem `in schema`, que vale para o banco inteiro e é decisão do
repositório. Conferido num Postgres 16.

## Sobre nome de pessoa

Estas tabelas não têm coluna de pessoa, mas o título e o trecho de matéria
pública podem citar executivo, fundador ou investidor, e ficam guardados como
vieram. Nos campos estruturados (nome da parte, investidores), o coletor tira o
nome com cara de pessoa física por um filtro de prenomes, que reduz o risco e
não o elimina.

## O que foi conferido

Num Postgres 16 descartável, sobre a 0001, o simulacro do repositório do S01 e
as duas migrações do S01, com o roteiro de `banco_central/testes/s10/`. Os 40
blocos passaram, e o teste de fluxo do sinal do S01 continuou passando com as
tabelas do S10 no banco. O roteiro cobre: a chave de nome igual à do Python, a
carga repetida, o casamento, `cargas` e auditoria, a chave que muda entre
rodadas, duas rodadas da mesma empresa, o dado melhor que entra depois, as duas
compradoras, a operação excluída que não volta, as restrições, a decisão de
ICP, a confirmação da candidata, o apagamento e o papel restrito.

No banco real (Postgres 17.6), conferido por consulta: o tipo `motor_sinais`
existe em `cargas`, as duas migrações do S01 estão aplicadas, e as funções
`sinal_fonte_valida` e `empresa_decide_icp` existem com a assinatura usada.

## O que não foi conferido

- A migração não rodou no banco de verdade. O simulacro tem menos colunas e
  gatilhos que o repositório real.
- O roteiro é manual: não roda na suíte do Python, porque pede um Postgres.
- A rotina que preenche a proposta de ICP ainda não existe: toda parte nasce
  com a proposta "sem porte".
- A migração seguinte, que transforma a parte decidida como ICP em linha de
  `sinais` e de `sinal_evidencias`, ainda não foi escrita. Cuidado para ela:
  apagar um sinal direto só marca `excluido_em`, e o `sinal_id` da parte
  continua preenchido. Toda leitura do sinal a partir da parte passa pela
  `v_sinais_ativos`, e parte cujo sinal foi excluído conta como parte sem sinal.

O formato do lote que a função recebe é o que
`motim_crawler.s10.simulacao.montar_lote` escreve em `lote.json`.
