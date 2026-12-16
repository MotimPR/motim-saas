---
name: espelho-direito-usp
description: Compara a aba "Fila | Direito USP" da Central de Controle com a aba espelho de mesmo nome na planilha "Base Direito USP - coleta (restrita)", acerta as colunas da espelho para ficarem exatamente iguais e acrescenta uma foto das linhas (histórico mestre). Use quando alguém pedir para comparar, sincronizar, espelhar ou guardar o histórico da Direito USP ("compara a Central com a coleta", "atualiza a espelho", "tira a foto da fila").
---

# Espelho da Direito USP: Central de Controle e coleta restrita

Regras de origem: `Memórias/Central de Controle e coleta da Direito USP - mesmas colunas e histórico mestre.md`. Leia antes.

- Central de Controle: planilha `1roiF0ABK8zSma3Tg6vilSiBpPvVoZrm6J2rbGusCFJ0`, aba `Fila | Direito USP`. O time edita esta aba todo dia: colunas entram, saem e mudam de lugar.
- Coleta restrita: planilha `1BppV4lI7GWpowvFlfkz0UrCzOEnubPbPSt0sHncX7Xk` ("Base Direito USP - coleta (restrita)"), aba `Fila | Direito USP`. É o histórico mestre: só recebe linhas acrescentadas, nunca apaga, nunca sobrescreve, nunca é esvaziada.
- As duas abas têm exatamente as mesmas colunas, na mesma ordem e com os mesmos nomes (linhas 1 e 2). A última coluna é "Registrado em (rotina)".
- As duas têm dado pessoal. Nada delas vai para o chat, o vault, o Linear ou o Slack; nas respostas, só contagens e nomes de colunas.

## 1. Comparar os cabeçalhos

1. Leia a linha 2 das duas abas (`get_values`, faixa larga, por exemplo `A2:ZZ2`).
2. Liste as diferenças pela posição e pelo nome:
   - coluna que existe na Central e não na espelho;
   - coluna que existe na espelho e não na Central;
   - mesma coluna em posição diferente;
   - nome trocado.
3. Mostre a lista a quem pediu (só nomes de colunas) e pergunte, com opções de clique, antes de mexer.

## 2. Acertar a espelho (nunca a Central)

- **Coluna nova na Central:** insira a coluna na espelho na mesma posição (`insertDimension`) e copie os cabeçalhos das linhas 1 e 2. As linhas antigas ficam vazias nessa coluna: o histórico não ganha dado que não tinha.
- **Coluna que saiu da Central:** não apague na espelho, porque ela guarda histórico. Mova a coluna para o fim da espelho (`moveDimension`), depois de "Registrado em (rotina)", e renomeie para "(fora da Central desde DD/MM/AAAA) <nome antigo>". Avise quem pediu: as colunas ficam iguais até "Registrado em", e o que vem depois é só arquivo.
- **Coluna mudou de lugar:** mova na espelho (`moveDimension`) para a mesma posição.
- **Nome trocado:** troque o nome na espelho e registre o nome antigo na nota da célula do cabeçalho.
- Depois de acertar, leia de novo as duas linhas 2 e confirme que são iguais até "Registrado em (rotina)".

## 3. Tirar a foto (acrescentar linhas)

1. Na Central, preencha "Registrado em (rotina)" com a data de hoje nas linhas que vão para a foto (todas, ou só as que mudaram, conforme pedido).
2. Copie as linhas da Central para o fim da espelho como valores. `copyPaste` não cruza planilhas: use `copy_sheet_to_another_spreadsheet` para levar a aba da Central para a coleta como aba temporária, `copyPaste` com `PASTE_VALUES` das linhas escolhidas para depois da última linha da espelho, e apague a aba temporária. Não use `get_values` com `append_values`: o dado pessoal passaria pelo chat.
3. Nunca escreva por cima de linhas antigas da espelho.
4. Confira pela coluna "ID no banco central": as linhas novas na espelho são as copiadas, na mesma ordem, e a "Registrado em (rotina)" delas é a data de hoje.

## 4. Antes de qualquer escrita na Central

- Releia os cabeçalhos logo antes de escrever, e escreva pela posição que acabou de ler. Em 04/12/2026, o time apagou duas colunas no meio de um trabalho, e uma fórmula escrita com as letras antigas caiu na coluna errada.
- Fórmula em coluna "(rotina)" usa as letras do momento. O Sheets ajusta as letras quando o time insere ou apaga colunas depois, mas não quando a fórmula é escrita com letras velhas.
- Colunas do time não podem ter nome começando com "Seleção", "Relação", "Comentário", "Onda" ou "Observação do time" (esses nomes voltam para o banco).

## 5. Responder

Só contagens e nomes de colunas: quantas diferenças, o que foi acertado, quantas linhas entraram na foto, e o que ficou para decidir. Fecha com a próxima rodada de perguntas.
