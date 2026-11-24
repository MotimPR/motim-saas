"""S10 do motor de sinais: captação de investimento e de M&A.

Camada de captura (contrato do motor de sinais, seção 8): lê matérias e
registros oficiais de qualquer empresa, guarda a data de cada matéria,
classifica a operação por tipo e junta as matérias da mesma operação. Só
depois de a empresa ser confirmada como ICP a operação vira sinal, e isso não
acontece aqui.

Nada neste pacote grava no banco central: o comando ``simular`` produz um
relatório e o lote que a função ``banco_central.s10_carga`` vai receber.

Sobre nome de pessoa: o coletor não busca dado de pessoa, mas o que ele lê é
título e resumo de matéria pública, que podem citar executivo, fundador ou
investidor. O título e o trecho ficam no lote como estão. Nos campos
estruturados (empresa, contraparte, investidores), nome com cara de pessoa
física sai: a contraparte fica vazia, o investidor vira "investidores-anjo" e a
empresa fica sem identificar. É um filtro por lista de prenomes, que reduz o
risco e não o elimina (``texto.parece_pessoa``). O relatório não leva título,
trecho nem contraparte.

O desenho está no vault, na nota "Motor de sinais - captação do S10".
"""

# Versão da regra de classificação. Toda operação grava a versão que a produziu.
VERSAO_REGRA = "s10-v1"
