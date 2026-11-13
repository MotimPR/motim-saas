"""Pré-filtro da descoberta: só MARCA, nunca descarta.

"Advogado" ou "Professor" no título derrubariam o gerente jurídico e o CEO que
dá aula. Por isso o pré-filtro devolve as marcas, com o termo que casou e o
campo, e a pessoa segue candidata. O veto mora no gate, que exige cargo atual
explícito ou setor. Marca vinda de trecho com "ex-" sai com ``atual=False``.
"""

from __future__ import annotations

from dataclasses import dataclass

from motim_crawler.motivos import Status
from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.termos import casa, remover_ex
from motim_crawler.titulo import TituloLinkedIn

TERMOS_MARCA: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("magistratura_mp", (
        "juiz de direito", "juiza de direito", "juiz", "juiza",
        "desembargador", "desembargadora", "promotor de justica",
        "promotora de justica", "promotor", "promotora",
        "procurador", "procuradora", "defensor publico", "defensora publica",
    )),
    ("advocacia", (
        "socio de escritorio", "socia de escritorio", "sociedade de advogados",
        "advogados", "advogado", "advogada",
    )),
    ("academia", ("professor titular", "professora titular", "professor", "professora", "docente")),
    ("estudante", ("estudante", "graduando", "graduanda", "bacharelando", "bacharelanda")),
    ("obituario", ("falecimento", "in memoriam", "obituario", "faleceu")),
)


@dataclass(frozen=True)
class Marca:
    categoria: str
    termo: str
    campo: str
    atual: bool


@dataclass(frozen=True)
class ResultadoPreFiltro:
    marcas: tuple[Marca, ...]
    # O pré-filtro não tem como mudar o status: ele é sempre candidato.
    status: Status = Status.CANDIDATO

    def categorias_atuais(self) -> frozenset[str]:
        return frozenset(m.categoria for m in self.marcas if m.atual)


def marcar(titulo: TituloLinkedIn | None, trecho: str | None) -> ResultadoPreFiltro:
    campos: list[tuple[str, str]] = []
    if titulo is not None:
        if titulo.cargo:
            campos.append(("cargo", titulo.cargo))
        if titulo.empresa:
            campos.append(("empresa", titulo.empresa))
    if trecho:
        campos.append(("trecho", trecho))
    marcas: list[Marca] = []
    for campo, texto in campos:
        normalizado = normalizar_regra(texto)
        atual_texto, _ = remover_ex(normalizado)
        for categoria, termos in TERMOS_MARCA:
            for termo in termos:
                if casa(termo, normalizado):
                    marcas.append(Marca(categoria, termo, campo, casa(termo, atual_texto)))
                    break  # um termo por categoria e campo, o mais específico
    return ResultadoPreFiltro(tuple(marcas))
