"""Casamento de termos por fronteira de palavra, sobre texto normalizado.

O termo e o texto passam pela mesma ``normalizar_regra``. A fronteira é
"nenhuma letra ou dígito colado", então "coo" não casa "coordenador",
"head" não casa "headhunter" e "socio" não casa "socioambiental".
"""

from __future__ import annotations

import re
from functools import lru_cache

from motim_crawler.normalizacao import normalizar_regra


@lru_cache(maxsize=1024)
def _padrao(termo_normalizado: str) -> re.Pattern[str]:
    return re.compile(rf"(?<![a-z0-9]){re.escape(termo_normalizado)}(?![a-z0-9])")


def casa(termo: str, texto_normalizado: str) -> bool:
    """True se o termo aparece inteiro no texto já normalizado."""
    alvo = normalizar_regra(termo)
    if not alvo:
        return False
    return _padrao(alvo).search(texto_normalizado) is not None


def primeiro_que_casa(termos: tuple[str, ...], texto_normalizado: str) -> str | None:
    """O primeiro termo da lista (na ordem dada) que casa, ou None."""
    for termo in termos:
        if casa(termo, texto_normalizado):
            return termo
    return None


# "ex-diretor", "ex diretor", "ex.diretor", "former CEO": o trecho até o
# próximo separador de cargo não é cargo atual.
_EX = re.compile(r"(?<![a-z0-9])(?:ex|former)(?:-|\.|\s+)[^|;,/\u00b7\u2022]*")


def remover_ex(texto_normalizado: str) -> tuple[str, bool]:
    """Tira os trechos de cargo antigo. Devolve o texto atual e se havia "ex-"."""
    atual, n = _EX.subn(" | ", texto_normalizado)
    return atual, n > 0
