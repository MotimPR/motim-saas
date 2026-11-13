"""Nota de prioridade: só ordena, nunca descarta e nunca paga invenção.

- Componente sem insumo fica nulo (desconhecido), não zero.
- Campo preenchido não vale ponto: só conta o que a evidência prova.
- A fórmula tem versão. Re-pontuar recalcula do zero, nunca soma por cima.
- Os pesos são hipótese, provisórios como todo número do GTM.
"""

from __future__ import annotations

import json
from dataclasses import dataclass

from motim_crawler.evidencia import Forca
from motim_crawler.papel import Papel

VERSAO_NOTA = 1

PESOS: dict[str, int] = {"evidencia": 30, "papel": 25, "relacao": 20, "icp": 10, "momento": 10, "epoca": 5}

_EVIDENCIA = {Forca.FORTE: 30, Forca.MEDIA: 20, Forca.FRACA: 10}
_PAPEL = {Papel.DECISOR: 25, Papel.PONTE: 15, Papel.NAO_DECISOR: 0}


@dataclass(frozen=True)
class Nota:
    total: int | None
    detalhe: dict[str, int | None]
    versao: int = VERSAO_NOTA

    def detalhe_json(self) -> str:
        return json.dumps({"versao": self.versao, "componentes": self.detalhe}, sort_keys=True)


def calcular_nota(*, forca_escola: Forca | None, papel: Papel | None) -> Nota:
    detalhe: dict[str, int | None] = {
        "evidencia": _EVIDENCIA.get(forca_escola) if forca_escola else None,
        "papel": _PAPEL.get(papel) if papel else None,
        # Sem insumo neste PR: relação com o Gaba, ICP, sinais de momento, época.
        "relacao": None,
        "icp": None,
        "momento": None,
        "epoca": None,
    }
    conhecidos = [v for v in detalhe.values() if v is not None]
    total = sum(conhecidos) if conhecidos else None
    return Nota(total, detalhe)
