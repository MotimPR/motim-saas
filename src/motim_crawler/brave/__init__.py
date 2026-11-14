"""Brave Search API, fonte de descoberta por termo (decisão 21: só na cota gratuita).

- ``cliente``: cliente HTTP da busca web e o adaptador de fonte.
- ``config``: leitura do ``config/brave.toml`` (limites da API e cota do mês,
  provisórios até a conferência na documentação e no plano).
- ``cota``: cota do mês somada no banco, entre todas as rodadas e etapas.
- ``registro``: o registro versionado de consultas (``config/consultas.toml``).
- ``sondagem``: a F0, que mede uma amostra de consultas sem gravar pessoa.
"""
