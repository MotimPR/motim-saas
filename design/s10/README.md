# S10: migrações da camada de captura

Aplicadas no banco em 25/11/2026, com o OK do growth, depois de quatro revisões do PR 22:

- `banco_central/migracoes/20261125024852_s10_captura.sql` (nome no Supabase `s10_captura`): as tabelas `s10_materias`, `s10_operacoes` e `s10_operacao_partes`, as visões `v_s10_operacoes` e `v_s10_qualificacao`, a função de carga `s10_carga` e as funções `s10_decide_icp` e `s10_confirma_empresa`;
- `banco_central/migracoes/20261125024907_s10_papel_captura.sql` (nome `s10_papel_captura`): o papel restrito `s10_captura`, sem login, e o esquema `s10_coletor`, com a única função que o papel executa.

O papel bate com o banco por md5. Na captura, a única diferença é de grafia: no banco, o intervalo `\u0300-\u036F` da `s10_nome_chave` ficou gravado com os próprios caracteres (U+0300 e U+036F), e não com o escape; trocando-os pelo escape, o md5 é o do arquivo (5cf79408). O efeito é o mesmo (conferido: "São Paulo Ação" vira `saopauloacao`).

Condição do OK: a gravação (senha do papel, segredo no GitHub, passo de carga no workflow) só liga depois de corrigir NOVO-1 (coletor) e NOVO-3 (carga) e de decidir o NOVO-2 (carga), da quarta revisão. As correções na carga entram numa migração seguinte. Até a função da fila (MOT-288), quem fecha uma revisão muda só `revisao` e nunca edita `revisao_motivo`.

## A correção da carga (aplicada em 25/11/2026)

A migração de correção da carga foi aplicada em 25/11/2026, com o OK do growth depois da revisão do PR 29: `banco_central/migracoes/20261125040309_s10_carga_correcoes.sql` (nome no Supabase `s10_carga_correcoes`). O conteúdo gravado bate com o arquivo por md5 (3e7a09f8), inclusive a linha com as sequências `\u`, e os 21 caracteres de espaço e de largura zero da lista foram testados um a um no banco. Ela só troca o corpo da `banco_central.s10_carga`. Esta pasta não tem mais rascunho; se voltar a ter, o `roda.sh` aplica por cima da cadeia todo `*_rascunho.sql` que estiver aqui. A condição das revisões para ligar a gravação está cumprida; ligar (senha do papel, segredo no GitHub, passo de carga no workflow) continua sendo decisão do growth.

O que ela corrige:

- **Chave do lote que acha uma operação viva de outro tipo (NOVO-2):** quando as duas dizem o tipo, os tipos são diferentes e as datas estão a mais de 10 dias, é outra operação, como já valia na busca por família, empresa e data e para a excluída. A operação nova entra com a chave do lote mais o tipo e a data. Vale também para a operação com revisão feita ou reaberta: a revista fica intacta, e a outra nasce ao lado.
- **Guarda dessa separação (F1):** só separa da operação viva quando nenhuma matéria do lote, para essa operação, já está ligada a ela. Se alguma está, é a mesma operação lida de novo com a janela de leitura mais curta, em que a data e o tipo do lote mudam porque as matérias antigas saíram. Sem a guarda, nascia uma operação duplicada, sem matéria e sem pedido de revisão.
- **Matéria presa na operação excluída (NOVO-3):** a matéria que caiu numa operação excluída depois de ela ser apagada passa para a operação viva quando o lote a manda para lá. A matéria que já era da operação quando ela foi apagada é a do próprio falso positivo e não migra. A regra compara a hora em que a matéria entrou com a hora da exclusão.
- **Operação sem tipo (NOVO-1, lado da carga):** só pede revisão quando o tipo chega de matéria mais de 10 dias depois, não antes. O coletor segue a mesma regra. Efeito: a operação sem tipo, que estava pendente, passa a `nao_precisa` quando o tipo vem de uma matéria mais antiga.
- **Nome invisível (F3):** nome de parte que fica vazio depois de tirar espaço, espaço especial (NBSP, U+2028, U+3000 e outros) e caractere de largura zero é ignorado.

Limites conhecidos, que ficam para depois:

- A regra da matéria presa não migra: a matéria real que o coletor juntou com a do falso positivo antes de a operação ser apagada; a matéria que entrou sem operação antes da exclusão e só depois foi ligada à excluída; e a matéria que entrou na mesma transação da exclusão, em que as duas horas são iguais.
- A guarda percorre as matérias do lote uma vez por operação que cai nesse caso. Com o tamanho de lote de hoje, o custo é aceitável.

O que ela não muda, por decisão do growth em 25/11/2026: no M&A, uma segunda aquisição da mesma empresa por outra compradora, a mais de 10 dias, continua entrando na primeira operação, com o motivo "compradora nova: <chave>" e revisão pendente ou reaberta. A leitura do nome da empresa ainda erra muito, e separar pela compradora poderia partir a mesma aquisição em duas. Rever depois da leitura do nome por IA (MOT-289).

As seções abaixo descrevem as migrações aplicadas. Onde o rascunho muda a regra, vale o que está nesta seção, depois de aplicado.

## A parte confirmada vira sinal (MOT-288), aplicada

`banco_central/migracoes/20261126174516_s10_sinal.sql` (nome no Supabase `s10_sinal`) **foi aplicada em 26/11/2026**, depois da revisão da sessão do repositório (PR 41) e do OK do growth, e o arquivo é idêntico ao que ficou gravado no banco (md5 f8023c06518a19b6e43f8ff50794b7c1, do arquivo sem a quebra de linha final). Depende da `s10_revisao_e_limites`.

- `s10_tipos_rodada`: pontos, ação, família e janela de cada tipo, espelho da aba Tipos de rodada da planilha do motor (a fonte). Pontos e ações são hipótese até a revisão do CEO. Abertura de capital fica em abordar (decisão do growth de 25/11).
- `s10_registra_sinal(parte, por)`: a parte com decisão ICP ou acompanhar vira linha em `sinais` (`codigo_sinal = S10`, `tipo = rodada_ou_ma`), com a matéria mais antiga como evidência principal e todas as matérias em `sinal_evidencias`. Situação: abordar vira `novo`; corporate sem parceria anunciada e a decisão acompanhar viram `acompanhar` (a decisão acompanhar vale 5 pontos); dívida vira `registrado`. Chave `S10|empresa|família|mês`. Recusa parte sem empresa confirmada, operação com revisão aberta, sem tipo, sem matéria ou fora da janela. Roda de novo sem duplicar.
- `s10_corrige_tipo(parte, tipo, por)`: o tipo é da operação, então a correção vale para todas as partes: descarta e exclui (marcação) os sinais de todas elas, fecha a revisão com o tipo certo e devolve todas à qualificação, sem decisão. Recusa se alguma parte tem sinal enviado.
- `s10_fecha_revisao` refeita: confere o tipo contra `s10_tipos_rodada`, com mensagem própria, e, quando a pessoa troca o tipo, grava a origem `inferido` (sem `inferido_por`); o `tipo_dito` fica como registro do que o texto dizia. Correções da revisão da sessão do repositório de 26/11/2026.
- Caso conhecido, aceito pelo growth (MOT-311, prioridade baixa): quando duas operações da mesma empresa, família e mês caem na mesma chave e dividem o sinal, corrigir o tipo de uma delas descarta e exclui o sinal compartilhado, e a parte da outra operação fica apontando para ele com a decisão ICP. Recupera chamando `s10_registra_sinal` de novo nessa parte. A próxima migração do S10 trata o caso.
- Tipo confirmado por pessoa sem o texto dizer entra como `inferido`, com `detalhes.tipo_confirmado_por_pessoa`.
- Nenhuma das funções é executável pelo papel `s10_captura`.

## A migração s10_revisao_e_limites (MOT-295), aplicada

`banco_central/migracoes/20261126161627_s10_revisao_e_limites.sql` (nome no Supabase: `s10_revisao_e_limites`) **foi aplicada em 26/11/2026**, depois da revisão da sessão do repositório e do OK do growth, e o arquivo é idêntico ao que ficou gravado no banco (md5 6bfa09ffc044c1d5c0698c3e6352ce8a, do arquivo sem a quebra de linha final). Com ela, a condição das revisões para ligar a gravação está cumprida; ligar continua sendo decisão do growth. Não cria nem altera tabela, visão ou índice: cria duas funções e troca o corpo da `banco_central.s10_carga`. Fecha os três achados baixos da revisão do PR 29, que são a condição para ligar a gravação, e dá a função para fechar a revisão.

- **`s10_nome_visivel(texto)`:** tira do texto o que não se vê: os espaços, os controles e os caracteres que o Unicode manda ignorar na exibição (hífen suave, seletores de variação, marcas de direção, junções de largura zero e os demais), além dos outros de formato. A lista é por intervalo de código, e não por classe como `[[:space:]]`, para não depender da configuração regional do servidor. Os códigos vão em literal `U&`, e não no escape de barra e letra u, que o conector de migração converte.
- **Invisíveis raros (N2):** nome de parte sem letra latina nem número usa como chave o nome em minúsculas depois de `s10_nome_visivel`. Se nada sobra, a parte é ignorada.
- **Matéria sem a chave da operação (N3):** a guarda contra a operação duplicada olha também a matéria do lote que veio sem a chave. Se ela já está ligada à operação viva, o lote não é separado dela.
- **Operação sem matéria (N4):** a operação que nasce na carga e fica sem nenhuma matéria pede revisão, com o motivo "operação sem matéria". O resumo da carga conta essas operações em `operacoes_sem_materia`.
- **`s10_fecha_revisao(operação, quem, tipo)`:** fecha a revisão. Muda só o estado e, se a pessoa informar, o tipo. Nunca mexe em `revisao_motivo`. Recusa fechar operação que continua sem tipo: sem tipo ela não vira sinal, e o caminho é informar o tipo ou excluir a operação. Quem fechou fica na auditoria.

Para decidir na revisão: a regra de recusar o fechamento de operação sem tipo é uma escolha de produto, e não um pedido do MOT-295.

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

1. Pela chave do lote.
2. Sem a chave, por família, empresa e data da primeira matéria a até 45 dias,
   a mais próxima. A chave do coletor leva o mês da primeira matéria que ele
   viu, e esse mês muda quando a matéria mais antiga sai da janela de leitura.
   Não vale como a mesma operação quando as duas dizem o tipo, os tipos são
   diferentes e as datas estão a mais de 10 dias: semente em novembro e série A
   em dezembro são duas rodadas.

Os dois passos olham também as operações excluídas. **Operação excluída não
volta**, nem quando a chave do coletor muda de mês: é o falso positivo que
alguém apagou. Nada nela muda, nenhuma parte entra, e as matérias novas ficam
ligadas a ela, fora das filas. A operação viva vem sempre antes: a carga só cai
na excluída quando nenhuma viva serve.

A excluída não engole operação de outro tipo. Se o lote diz um tipo diferente
do dela, a mais de 10 dias, é outra operação, seja o tipo da excluída dito,
inferido ou vazio, e mesmo que a chave do lote seja a dela. Nesse último caso a
operação nova entra com a chave do lote mais o tipo e a data.

A consequência que fica: por 45 dias, uma operação nova da mesma família e da
mesma empresa cai na excluída quando não diz o tipo, diz o mesmo tipo, ou está
a até 10 dias dela. Isso inclui a rodada em que o coletor ainda lê a matéria do
falso positivo e a junta com a nova: a operação real só aparece quando a
matéria antiga sai da janela de leitura. Para ela voltar antes, uma pessoa
restaura a operação excluída.

Dado melhor numa rodada seguinte entra: subtipo vazio é preenchido, e o tipo
dito pela matéria vence o inferido. Pedem revisão, com o motivo escrito em
`revisao_motivo`:

- dois tipos ditos diferentes para a mesma operação (a confiança cai para baixa);
- a mais de 10 dias um do outro: tipo inferido e tipo dito diferentes, dois
  tipos inferidos diferentes, e tipo que chega para uma operação sem tipo;
- compradora nova numa operação que já tem outra. Cada compradora nova tem o
  seu motivo, com a chave do nome dela.

O coletor aplica as mesmas regras quando junta as matérias de um lote e manda o
motivo no campo `revisao_motivo` da operação.

## A revisão de uma pessoa

`revisao` tem quatro estados: `nao_precisa`, `pendente` (a carga pede), `feita`
(uma pessoa reviu) e `reaberta` (uma pessoa reviu e apareceu uma contradição
nova). Com a revisão `feita` ou `reaberta`, a carga não troca o tipo, a origem
nem a confiança: o que a pessoa corrigiu fica. Uma contradição nova grava o
motivo e passa a revisão para `reaberta`, para a pessoa olhar o que mudou.

`revisao_motivo` guarda todos os motivos já levantados, separados por `; `. É
por ele que a carga sabe se uma contradição é nova. Quem marca a revisão como
feita não apaga o motivo; se apagar, a mesma contradição reabre mais uma vez.
A função que a fila de revisão vai usar para fechar a revisão ainda não existe
(MOT-288): hoje é um `update` direto.

## Auditoria sem ruído e índices

A carga só grava a operação ou a parte quando algum campo muda. Uma carga
idêntica repetida não escreve nenhuma linha na auditoria, que fica para as
mudanças de verdade e para as decisões de pessoa.

A migração cria três índices de expressão em `banco_central.empresas`, para o
casamento não varrer a tabela por parte: `lower(dominio)`,
`lower(linkedin_url)` e `s10_nome_chave(nome)`.

Quem gravou é sempre `coletor_s10`: o autor não vem do lote.

## Decisão de ICP e casamento com o banco

A fila de qualificação (`v_s10_qualificacao`) tem as mesmas colunas centrais da
fila do S01: proposta, motivo, decisão e observação. A decisão aceita os três
valores do S01 (`ICP`, `não é ICP`, `conferir porte`) e mais `acompanhar`, que
vale para anjo e semente e não põe a empresa no pool. Exceção não é valor: a
proposta explica no motivo e a decisão é `ICP` ou `não é ICP`. Quando a parte
tem empresa no banco, a decisão também vai pela função comum
`empresa_decide_icp`.

A fila mostra também a revisão da operação (`revisao` e `revisao_motivo`), para
ninguém decidir o ICP de uma parte sem ver que a operação está pendente ou
reaberta.

Parte cujo nome não vira chave (alfabeto não latino) tem como chave o nome em
minúsculas e não ganha candidata por nome. No coletor, empresa principal sem
chave não cria operação: a matéria fica na lista para revisão.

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
repositório. Conferido num Postgres 16. Ficou decidido o esquema `s10_coletor`.

Cuidado: pelo mesmo EXECUTE padrão, toda função criada no futuro dentro de
`s10_coletor` fica executável pelo `s10_captura`. O esquema guarda só a função
`carga`; função nova ali precisa de `revoke ... from public` explícito.

## Sobre nome de pessoa

Estas tabelas não têm coluna de pessoa, mas o título e o trecho de matéria
pública podem citar executivo, fundador ou investidor, e ficam guardados como
vieram. Nos campos estruturados (nome da parte, investidores), o coletor tira o
nome com cara de pessoa física por um filtro de prenomes e de cargos antes do
nome ("empresário", "investidora"), que reduz o risco e não o elimina: passam o
prenome raro, o prenome sozinho e o sobrenome sozinho.

## O que foi conferido

Num Postgres 16 descartável, sobre a cadeia real de migrações do banco central
(os 43 arquivos de `banco_central/migracoes/` em 25/11/2026, com as três do
S10) e o rascunho da migração seguinte por cima, com o
roteiro de `banco_central/testes/s10/` (`roda.sh`). As 69 conferências passaram
em 25/11/2026, e os cinco arquivos de teste do S01 continuaram passando com as
tabelas do S10 no banco. O que o roteiro cobre está no LEIA-ME de lá.

No banco real (Postgres 17.6), conferido por consulta: o tipo `motor_sinais`
existe em `cargas`, as duas migrações do S01 estão aplicadas, e as funções
`sinal_fonte_valida` e `empresa_decide_icp` existem com a assinatura usada.

## O que não foi conferido

- A migração não rodou no banco de verdade, que é Postgres 17.6; o teste local
  é 16.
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
