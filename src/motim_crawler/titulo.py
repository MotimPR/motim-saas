"""Parser do título de resultado de busca no formato do LinkedIn.

Formato: ``Nome - Cargo - Empresa | LinkedIn``. Os campos se separam ANTES de
normalizar: a normalização mexe em traços, e normalizar primeiro poderia
colar ou partir campos. Os campos saem crus, como vieram.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from motim_crawler.normalizacao import normalizar_regra

# Sufixo do site: "| LinkedIn", "- LinkedIn".
_SUFIXO = re.compile(r"\s*[|\-\u2013\u2014]\s*linkedin\s*$", re.IGNORECASE)
# Separador de campo: traço (ou meia-risca, travessão) cercado de espaço.
# Traço sem espaço ("Souza-Lima", "Sócio-fundador") fica dentro do campo.
_SEPARADOR = re.compile(r"\s+[\-\u2013\u2014]\s+")
_RETICENCIAS = re.compile(r"\s*(\.\.\.|\u2026)\s*$")

_NOMES_OCULTOS = frozenset({"membro do linkedin", "linkedin member"})


@dataclass(frozen=True)
class TituloLinkedIn:
    nome: str
    cargo: str | None
    empresa: str | None
    truncado: bool

    @property
    def membro_linkedin(self) -> bool:
        """Perfil fora da rede, sem nome visível."""
        return normalizar_regra(self.nome) in _NOMES_OCULTOS


def parse_titulo(titulo: str) -> TituloLinkedIn | None:
    texto = titulo.strip()
    texto = _SUFIXO.sub("", texto)
    truncado = bool(_RETICENCIAS.search(texto))
    texto = _RETICENCIAS.sub("", texto)
    partes = [p.strip() for p in _SEPARADOR.split(texto) if p.strip()]
    if not partes:
        return None
    nome = partes[0]
    cargo: str | None = None
    empresa: str | None = None
    if len(partes) == 2:
        cargo = partes[1]
    elif len(partes) >= 3:
        # O último campo é a empresa; o que sobra no meio é o cargo.
        cargo = " - ".join(partes[1:-1])
        empresa = partes[-1]
    return TituloLinkedIn(nome=nome, cargo=cargo, empresa=empresa, truncado=truncado)
