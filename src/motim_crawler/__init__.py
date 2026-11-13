"""Crawler do banco de relacionamento da Motim.

Esqueleto sem rede: regras puras, banco SQLite e a CLI. Os clientes de API
entram em PRs seguintes, atrás do protocolo de adaptador de fonte.
"""

__version__ = "0.1.0"

# Versão das regras de texto (parser, normalização, termos, evidência).
# Toda evidência grava a versão que a produziu.
VERSAO_REGRAS = 1
