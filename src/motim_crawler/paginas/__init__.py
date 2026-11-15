"""Página do resultado fora do LinkedIn, por GET simples (decisão 11 de 13/11/2026).

- ``transporte``: o GET em si, só com urllib, sem seguir redirecionamento.
  Injetável: os testes usam um falso em memória.
- ``cliente``: as regras de conduta (host, robots.txt, tetos, parada no
  primeiro 403 ou 429, página de bloqueio).
- ``extrator``: o JSON-LD ``Person`` e o texto limpo, com o bloco do nome.

Nunca LinkedIn, nunca navegador, nunca fallback.
"""
