"""Importadores de conjunto inteiro com filtro local.

Duas fontes, cada uma com um adaptador (só ele lê o arquivo) e uma etapa de
importação (decide quem vira pessoa, quem só soma evidência e quem fica de
fora, numa transação só):
- ``connections``: o Connections.csv do export do LinkedIn do Gaba;
- ``cvm``: o quadro dos administradores e conselheiros do formulário de
  referência da CVM.
"""
