"""A régua de um resultado de busca: as regras puras, numa função só.

A descoberta (que grava) e a sondagem da F0 (que só mede) chamam a mesma
``avaliar_item``. Medir com uma cópia das regras daria uma F0 que não
descreve a produção; um teste garante que as duas passam por aqui.

Aqui fica só o que não depende do banco. A lápide e a dedup, que leem o
banco, ficam com quem chama, na ordem da descoberta: identidade (URL,
título, membro oculto), lápide, dedup, admissão (obituário, sem escola e
curso, estudante).
"""

from __future__ import annotations

from dataclasses import dataclass

from motim_crawler.adaptadores import ItemBusca
from motim_crawler.chave import chave_forte
from motim_crawler.evidencia import AvaliacaoEscola, Forca, avaliar_escola_curso
from motim_crawler.motivos import Motivo
from motim_crawler.papel import ClassificacaoPapel, classificar_papel
from motim_crawler.prefiltro import ResultadoPreFiltro, marcar
from motim_crawler.titulo import TituloLinkedIn, parse_titulo

_ORDEM_FORCA = {Forca.FORTE: 3, Forca.MEDIA: 2, Forca.FRACA: 1, None: 0}


@dataclass(frozen=True)
class AvaliacaoItem:
    # Chave forte do perfil (None quando a URL não é perfil).
    slug: str | None
    titulo: TituloLinkedIn | None
    # Descarte antes de olhar o banco: URL, título ilegível, membro oculto.
    descarte_identidade: Motivo | None
    # A melhor evidência de escola e curso entre o título e o trecho.
    texto_evidencia: str
    escola: AvaliacaoEscola
    marcas: ResultadoPreFiltro | None
    # Descarte de admissão no banco, depois da dedup: obituário, sem escola e
    # curso, estudante. Quem já está no banco não passa por ele.
    descarte_admissao: Motivo | None
    papel: ClassificacaoPapel | None

    @property
    def admissivel(self) -> bool:
        """Passaria no gate de entrada do banco (sem contar lápide e dedup)."""
        return self.descarte_identidade is None and self.descarte_admissao is None


_VAZIA = AvaliacaoEscola(None, None, (), False)


def melhor_evidencia(item: ItemBusca) -> tuple[str, AvaliacaoEscola]:
    """Só o trecho e o título provam; a consulta nunca vira evidência."""
    melhor_texto, melhor = item.titulo, avaliar_escola_curso(item.titulo)
    pelo_trecho = avaliar_escola_curso(item.trecho)
    if _ORDEM_FORCA[pelo_trecho.forca] > _ORDEM_FORCA[melhor.forca]:
        melhor_texto, melhor = item.trecho, pelo_trecho
    return melhor_texto, melhor


def avaliar_item(item: ItemBusca) -> AvaliacaoItem:
    slug = chave_forte(item.url)
    if slug is None:
        return AvaliacaoItem(None, None, Motivo.URL_NAO_PERFIL, "", _VAZIA, None, None, None)
    titulo = parse_titulo(item.titulo)
    if titulo is None:
        return AvaliacaoItem(slug, None, Motivo.TITULO_ILEGIVEL, "", _VAZIA, None, None, None)
    if titulo.membro_linkedin:
        return AvaliacaoItem(slug, titulo, Motivo.MEMBRO_LINKEDIN, "", _VAZIA, None, None, None)

    texto, escola = melhor_evidencia(item)
    marcas = marcar(titulo, item.trecho)
    descarte: Motivo | None = None
    if "obituario" in {m.categoria for m in marcas.marcas}:
        descarte = Motivo.OBITUARIO
    elif escola.forca is None:
        descarte = Motivo.SEM_ESCOLA_CURSO
    elif any(m.categoria == "estudante" and m.atual and m.campo == "cargo" for m in marcas.marcas):
        descarte = Motivo.ESTUDANTE
    return AvaliacaoItem(slug, titulo, None, texto, escola, marcas, descarte, classificar_papel(titulo.cargo))
