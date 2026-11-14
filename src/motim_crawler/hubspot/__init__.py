"""Integração com o HubSpot, o CRM da Motim (decisões de 13/11/2026).

- ``cliente``: cliente HTTP da API de CRM v3, só com a biblioteca padrão.
- ``config``: leitura do ``config/hubspot.toml``.
- ``exclusoes``: sincronização das exclusões (clientes, ex-clientes e
  negociação aberta), tudo ou nada.
- ``abordagem``: criação do contato e do negócio de quem é abordado, com
  intenção gravada antes e reconciliação depois de queda.
"""
