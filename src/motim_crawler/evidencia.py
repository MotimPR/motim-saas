"""Evidência de escola e curso, por conferência literal do trecho.

Só o trecho prova. A consulta que achou a pessoa nunca vira evidência, porque
toda consulta já tem "Direito" e "USP". A evidência forte exige o par ligado
("Direito pela USP", "Faculdade de Direito da USP", "Largo São Francisco").
"USP" e "Direito" soltos no mesmo texto valem evidência fraca.

Sinais negativos: homônimos de escola (Universidade São Francisco, "São
Francisco" sem "Largo") e a Faculdade de Direito de Ribeirão Preto. A USP no
mesmo trecho de "professor" é empregadora, não escola.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.termos import casa, primeiro_que_casa


class Forca(StrEnum):
    FRACA = "fraca"
    MEDIA = "media"
    FORTE = "forte"


PARES_FORTES: tuple[str, ...] = (
    "faculdade de direito da universidade de sao paulo",
    "faculdade de direito da usp",
    "direito pela universidade de sao paulo",
    "direito na universidade de sao paulo",
    "direito pela usp",
    "direito na usp",
    "direito - usp",
    "direito (usp)",
    "direito, usp",
    "law, university of sao paulo",
    "largo de sao francisco",
    "largo sao francisco",
    "fdusp",
)

ESCOLA_SOLTA: tuple[str, ...] = ("usp", "universidade de sao paulo", "university of sao paulo")
CURSO_SOLTO: tuple[str, ...] = ("direito", "law", "ciencias juridicas", "bacharel em direito")

NEGATIVOS: tuple[str, ...] = (
    "faculdade de direito de ribeirao preto",
    "usp ribeirao preto",
    "usp de ribeirao preto",
    "fdrp",
    "universidade sao francisco",
)

_EMPREGO = ("professor", "professora", "docente", "pesquisador", "pesquisadora")
_SEGMENTO = re.compile(r"[|;\u00b7\u2022\n]")


@dataclass(frozen=True)
class AvaliacaoEscola:
    forca: Forca | None
    termo: str | None
    negativos: tuple[str, ...]
    usp_empregadora: bool


def avaliar_escola_curso(texto: str | None) -> AvaliacaoEscola:
    if not texto:
        return AvaliacaoEscola(None, None, (), False)
    normalizado = normalizar_regra(texto)
    negativos = tuple(t for t in NEGATIVOS if casa(t, normalizado))
    empregadora = False
    melhor: tuple[Forca, str] | None = None
    for segmento in _SEGMENTO.split(normalizado):
        termo = primeiro_que_casa(PARES_FORTES, segmento)
        if termo is None:
            continue
        if primeiro_que_casa(_EMPREGO, segmento) is not None:
            empregadora = True
            continue
        melhor = (Forca.FORTE, termo)
        break
    if melhor is None and not empregadora:
        escola = primeiro_que_casa(ESCOLA_SOLTA, normalizado)
        curso = primeiro_que_casa(CURSO_SOLTO, normalizado)
        if escola and curso and not negativos:
            melhor = (Forca.FRACA, f"{escola} + {curso}")
    if melhor is None:
        return AvaliacaoEscola(None, None, negativos, empregadora)
    return AvaliacaoEscola(melhor[0], melhor[1], negativos, empregadora)
