"""Lê as rodadas gravadas e calcula a presença de cada marca.

Cada resposta vira uma célula (marca, pergunta, motor, rodada) com as três
leituras de ``mencao``: a marca no texto, o domínio dela entre as fontes
consultadas e entre as fontes citadas. A menção é calculada aqui, com o pool
de hoje.

A presença é contada sobre as respostas que existem. Pergunta sem resposta
(falhou, ou o motor não rodou) não entra no denominador e é contada à parte:
"sem resposta" não é "não aparece".
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Iterable, Mapping
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.geo.mencao import Mencao, ler_mencoes
from motim_crawler.geo.pool import Pool
from motim_crawler.geo.rodadas import ler_rodada, listar_rodadas


@dataclass(frozen=True)
class Celula:
    linha: dict
    mencoes: tuple[Mencao, ...]

    @property
    def marca(self) -> Mencao:
        return self.mencoes[0]

    @property
    def mencionada(self) -> bool:
        return self.marca.ocorrencias > 0

    @property
    def concorrentes(self) -> tuple[Mencao, ...]:
        return tuple(m for m in self.mencoes[1:] if m.ocorrencias > 0)


def celula(linha: dict, pool: Pool) -> Celula:
    fontes = [f for f in linha.get("fontes") or [] if isinstance(f, dict)]
    return Celula(linha, tuple(ler_mencoes(str(linha.get("texto") or ""), fontes, pool)))


def celulas_da_rodada(dados: Path, rodada: str, pools: Mapping[str, Pool]) -> tuple[list[Celula], int, int]:
    """As células da rodada, quantas linhas eram de marca sem pool hoje e quantas estavam ilegíveis."""
    linhas, ilegiveis = ler_rodada(dados, rodada)
    celulas = [celula(l, pools[l["marca"]]) for l in linhas if l["marca"] in pools]
    return celulas, len(linhas) - len(celulas), ilegiveis


def ultima_rodada(dados: Path) -> str | None:
    rodadas = listar_rodadas(dados)
    return rodadas[-1] if rodadas else None


@dataclass(frozen=True)
class Placar:
    """A presença de uma marca num recorte (um motor, uma rodada, ou tudo)."""

    respostas: int
    mencionada: int
    nas_fontes: int
    citada: int
    sem_busca: int
    custo_usd: float
    concorrentes: tuple[tuple[str, int], ...]

    def taxa(self, quantos: int) -> float | None:
        return quantos / self.respostas if self.respostas else None


def placar(celulas: Iterable[Celula]) -> Placar:
    lista = list(celulas)
    concorrentes: Counter = Counter()
    for c in lista:
        concorrentes.update(m.nome for m in c.concorrentes)
    return Placar(
        respostas=len(lista), mencionada=sum(c.mencionada for c in lista),
        nas_fontes=sum(c.marca.nas_fontes for c in lista), citada=sum(c.marca.citada for c in lista),
        sem_busca=sum(1 for c in lista if not c.linha.get("buscas")),
        custo_usd=round(sum(c.linha.get("custo_usd") or 0.0 for c in lista), 4),
        concorrentes=tuple(concorrentes.most_common()))
