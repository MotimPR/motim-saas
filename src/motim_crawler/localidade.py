"""Localidade declarada no trecho do perfil: Brasil, exterior ou sem localidade.

Decisão de 13/11/2026: quem mora no exterior entra, com o país como rótulo.
Esta regra só lê o campo de localidade que o trecho do LinkedIn costuma trazer
("Localidade: São Paulo", "Location: London"), nunca o resto do texto: uma
pós no exterior ou uma empresa estrangeira não dizem onde a pessoa mora.

As listas são HIPÓTESE até a F0 medir: localidade que não casa com nenhuma
das duas listas conta como sem localidade, nunca como exterior.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.termos import primeiro_que_casa


class Lugar(StrEnum):
    BRASIL = "brasil"
    EXTERIOR = "exterior"
    SEM_LOCALIDADE = "sem_localidade"


# O campo de localidade, até o próximo separador do trecho.
_CAMPO = re.compile(r"(?<![a-z])(?:localidade|localizacao|location)\s*:\s*([^|;·•\n]+)")

BRASIL: tuple[str, ...] = (
    "brasil", "brazil", "sao paulo", "rio de janeiro", "brasilia", "belo horizonte", "curitiba",
    "porto alegre", "campinas", "recife", "salvador", "fortaleza", "florianopolis", "goiania",
    "ribeirao preto", "santos", "sorocaba", "barueri", "osasco", "sao jose dos campos", "niteroi",
    "vitoria", "manaus", "belem", "joinville", "londrina", "maringa", "campo grande", "cuiaba",
)

EXTERIOR: tuple[str, ...] = (
    "estados unidos", "united states", "eua", "reino unido", "united kingdom", "inglaterra", "england",
    "portugal", "espanha", "spain", "france", "alemanha", "germany", "suica", "switzerland", "italia",
    "italy", "holanda", "netherlands", "belgica", "belgium", "luxemburgo", "luxembourg", "irlanda",
    "ireland", "canada", "argentina", "chile", "uruguai", "uruguay", "colombia", "peru", "mexico",
    "japao", "japan", "china", "singapura", "singapore", "emirados arabes", "united arab emirates",
    "new york", "nova york", "nova iorque", "london", "londres", "paris", "lisboa", "lisbon", "madrid",
    "miami", "boston", "chicago", "washington", "toronto", "zurich", "zurique", "genebra", "geneva",
    "frankfurt", "dubai", "buenos aires", "hong kong", "tokyo", "toquio",
)


@dataclass(frozen=True)
class Localidade:
    lugar: Lugar
    termo: str | None


def localidade_do_trecho(trecho: str | None) -> Localidade:
    if not trecho:
        return Localidade(Lugar.SEM_LOCALIDADE, None)
    casou = _CAMPO.search(normalizar_regra(trecho))
    if casou is None:
        return Localidade(Lugar.SEM_LOCALIDADE, None)
    campo = casou.group(1)
    # Brasil primeiro: "Grande São Paulo, Brasil" não vira exterior por acaso.
    termo = primeiro_que_casa(BRASIL, campo)
    if termo is not None:
        return Localidade(Lugar.BRASIL, termo)
    termo = primeiro_que_casa(EXTERIOR, campo)
    if termo is not None:
        return Localidade(Lugar.EXTERIOR, termo)
    return Localidade(Lugar.SEM_LOCALIDADE, None)
