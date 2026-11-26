# Testes das migrações do S10

Rodam num Postgres local e descartável, com dados inventados. Nenhuma pessoa ou empresa real, e nenhuma conexão com o Supabase.

## Como rodar

O roteiro roda sobre a cadeia real de migrações do banco central (todos os arquivos de `banco_central/migracoes/`, em ordem de versão, com as do S01 e as duas do S10, aplicadas em 25/11/2026) e, por fim, os roteiros numerados, em ordem, no mesmo banco: `1_captura_e_decisao.sql` (a camada de captura) e `2_sinal.sql` (a parte confirmada vira sinal, do rascunho `s10_sinal`). O `2_sinal.sql` roda numa transação desfeita no fim, para deixar o banco como o roteiro 1 deixou.

```bash
PSQL="psql -h /caminho/do/socket" banco_central/testes/s10/roda.sh [pasta_extra]
```

`PSQL` é o comando do psql com a conexão de um superusuário local. O script cria os papéis `anon`, `authenticated` e `service_role` se faltarem, monta o banco `s10_teste`, aplica a cadeia e os rascunhos, roda o roteiro e apaga o banco no fim (`MANTER=1` deixa o banco para inspeção). O papel `s10_captura` é do servidor e fica criado, sem login.

`pasta_extra` é opcional: serve para acrescentar migrações que ainda não estão em `banco_central/migracoes/` do ramo. Desde 25/11/2026 a cadeia inteira está no ramo, inclusive as três do S01, e o script roda sem argumento. Sem as do S01 na cadeia, ele para e diz.

Alguns valores reais foram tirados do repositório e viraram marcador nas migrações. O script põe um valor de teste onde o marcador não é texto, só na cópia temporária, como o roteiro do S01 faz.

## O que o roteiro confere

O teste para no primeiro erro e escreve um aviso por conferência que passou. Cobre:

- a chave de nome (os mesmos pares que o teste do Python lê deste arquivo);
- a carga repetida, o casamento com o banco, a linha em `cargas` e a auditoria;
- a carga repetida sem mudança, que não grava nenhuma linha na auditoria;
- os três índices de expressão em `empresas`;
- a chave do coletor que muda entre rodadas e duas rodadas da mesma empresa;
- o dado melhor que entra depois e as duas compradoras;
- a revisão de pessoa: o tipo corrigido não é trocado, contradição nova reabre uma vez com o motivo, contradição já vista não reabre;
- tipo inferido e tipo dito diferentes a mais de 10 dias, nas duas ordens e com o motivo vindo do coletor; dois tipos inferidos distantes; e tipo que chega de longe para operação sem tipo;
- a operação excluída, que não volta pela mesma chave nem pela chave do mês seguinte, e que não engole operação nova de outro tipo dito (seja a excluída inferida, sem tipo ou dona da mesma chave) nem de mais de 45 dias depois;
- a operação viva, que recebe a matéria mesmo com uma excluída mais perto;
- a chave do lote que acha uma operação viva de outro tipo dito, e a matéria que caiu na excluída e passa para a operação real (os dois dependem do rascunho da migração seguinte);
- a mesma operação lida de novo com a janela mais curta, que não vira duplicata, inclusive depois de uma correção de tipo feita por pessoa;
- o nome de parte só com espaço especial ou caractere invisível, que não vira parte, com cada código conferido um a um;
- a matéria que vem sem a chave da operação, que também segura a separação;
- a operação que nasce sem matéria, que pede revisão;
- a função de fechar a revisão, que não mexe no motivo e recusa operação sem tipo;
- a terceira compradora, que reabre a revisão com o motivo dela;
- o nome que não vira chave, e a revisão da operação na fila de qualificação;
- as restrições, a decisão de ICP, a confirmação da empresa candidata, o apagamento direto e em cascata e o papel restrito.

## Última conferência

Em 26/11/2026, depois de aplicar a `s10_sinal` no banco (versão 20261126174516) e mover o arquivo para `banco_central/migracoes/`: as 51 migrações da cadeia aplicaram, sem rascunho por cima, e as 81 conferências passaram.

Em 26/11/2026, depois das correções da revisão da `s10_sinal`, num Postgres 16 local: as 49 migrações de `banco_central/migracoes/` e os rascunhos `s10_revisao_e_limites` e `s10_sinal` aplicaram, as 81 conferências passaram (69 do roteiro 1 e 12 do roteiro 2), e os nove arquivos de teste do S01 continuaram passando. O roteiro 2 para quando se desliga a checagem da janela, quando a correção de tipo trata só a parte informada e quando a troca de tipo na revisão mantém a origem 'dito'.

Em 26/11/2026, na revisão da sessão do repositório, o mesmo resultado: 77 de 77 conferências, num Postgres 16 local, antes de aplicar a `s10_revisao_e_limites` no banco (versão 20261126161627).

Em 26/11/2026, num Postgres 16 local: as 49 migrações de `banco_central/migracoes/` e os rascunhos `s10_revisao_e_limites` e `s10_sinal` aplicaram, as 77 conferências passaram (69 do roteiro 1 e 8 do roteiro 2), e os nove arquivos de teste do S01 continuaram passando. Desligar a checagem da janela no rascunho faz o roteiro 2 parar.

Em 25/11/2026, num Postgres 16 local: as 43 migrações de `banco_central/migracoes/` (com as três do S10, já aplicadas no banco real) e o rascunho `design/s10/s10_revisao_e_limites_rascunho.sql` aplicaram, as 69 conferências passaram, e os cinco arquivos de teste do S01 continuaram passando com as tabelas do S10 no banco.

O script aplica por cima da cadeia todo arquivo `design/s10/*_rascunho.sql`. O roteiro pega os erros que o rascunho corrige (conferido, desligando uma correção de cada vez):

- sem a guarda para a matéria que vem sem a chave da operação, ele para na operação duplicada, que nasce sem matéria;
- sem a regra da operação sem matéria, ele para na operação que nasce sem matéria e sem pedido de revisão.

Como o coletor sempre manda as matérias de cada operação, toda operação de teste do roteiro leva pelo menos uma matéria. As que não tinham ganharam uma, com o endereço `exemplo.test/auto/<lote>/<n>`. Os casos de operação sem matéria são os que testam essa regra.

Medido em 25/11/2026, numa rodada anterior com 34 migrações, com 5.000 empresas e uma carga de 400 operações:

- recarga idêntica: nenhuma linha nova na auditoria;
- casamento por domínio: 0,3 s na primeira carga;
- casamento só pelo nome: 0,5 s com o índice de expressão e 11,5 s sem ele.

## O que este teste não cobre

- O banco real é Postgres 17.6; o teste local é 16.
- A primeira aplicação no banco de verdade é a conferência final.
