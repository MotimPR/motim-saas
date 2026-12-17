"""Links de PR e clipping no banco (módulo 3 do SaaS, MOT-430).

- ``api``: as chamadas ao PostgREST do projeto, no esquema ``clipping``, com a chave secreta;
- ``carga``: o cadastro de links de PR (``config/geo/links/<marca>.toml``) para as tabelas;
- ``checagem``: abre cada link com conduta e diz se a página ainda existe.

Uso: ``python -m motim_crawler.clipping carregar|checar --help``.
"""
