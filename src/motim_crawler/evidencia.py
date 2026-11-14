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


# Fonte de conjunto inteiro (CVM, formulário de referência): a formação vem em
# prosa livre, com várias formações e cargos no mesmo parágrafo. A âncora de
# ex-aluno exige, dentro de UMA frase, a evidência forte (o par ligado de
# PARES_FORTES) ou "Arcadas" junto de "Direito", sem sinal negativo (Ribeirão
# Preto, Universidade São Francisco) e sem a USP como empregadora. "USP" e
# "Direito" em frases ou itens diferentes não ancoram: "Direito pela PUC-SP ·
# MBA pela USP" não é ex-aluno da Faculdade de Direito.
APELIDOS_ESCOLA_CONJUNTO: tuple[str, ...] = ("arcadas",)

# Fim de frase: ponto, exclamação ou interrogação, espaço e maiúscula ou
# dígito. Abreviação no meio ("Univ. de São Paulo") parte a frase e perde a
# âncora, o que é o lado seguro do erro.
_FIM_DE_FRASE = re.compile(r"(?<=[.!?])\s+(?=[A-ZÀ-Ý0-9])")

TAMANHO_MAXIMO_TRECHO = 400


@dataclass(frozen=True)
class AncoraConjunto:
    termo: str
    # A frase que prova, como veio (cortada em TAMANHO_MAXIMO_TRECHO).
    frase: str


def frases(texto: str) -> list[str]:
    partes: list[str] = []
    for bloco in _SEGMENTO.split(texto):
        partes.extend(p.strip() for p in _FIM_DE_FRASE.split(bloco))
    return [p for p in partes if p]


def avaliar_ancora_conjunto(texto: str | None) -> AncoraConjunto | None:
    """Âncora de ex-aluno num texto de formação de fonte de conjunto, ou None."""
    if not texto:
        return None
    for frase in frases(texto):
        avaliacao = avaliar_escola_curso(frase)
        if avaliacao.negativos or avaliacao.usp_empregadora:
            continue
        if avaliacao.forca == Forca.FORTE and avaliacao.termo:
            return AncoraConjunto(avaliacao.termo, frase[:TAMANHO_MAXIMO_TRECHO])
        normalizado = normalizar_regra(frase)
        apelido = primeiro_que_casa(APELIDOS_ESCOLA_CONJUNTO, normalizado)
        if apelido and casa("direito", normalizado) and primeiro_que_casa(_EMPREGO, normalizado) is None:
            return AncoraConjunto(f"{apelido} + direito", frase[:TAMANHO_MAXIMO_TRECHO])
    return None
