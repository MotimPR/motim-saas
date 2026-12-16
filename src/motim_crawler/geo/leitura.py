"""Lê as rodadas gravadas e calcula a presença de cada marca.

Cada resposta vira uma célula (marca, pergunta, motor, rodada) com as três
leituras de ``mencao``: a marca no texto, o domínio dela entre as fontes
consultadas e entre as fontes citadas. A menção é calculada aqui, com o pool
de hoje.

A presença é contada sobre as respostas que existem. Pergunta sem resposta
(falhou, ou o motor não rodou) não entra no denominador: "sem resposta" não é
"não aparece". A recusa também não entra: a IA não respondeu, e contá-la seria
contar "a marca não aparece". Ela é contada à parte. A resposta truncada no
teto de saída entra, porque tem o texto que a IA escreveu até ali.

Cada (marca, pergunta, motor) conta uma vez por rodada: se o arquivo tiver a
mesma chave em duas linhas, vale a primeira.
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Iterable, Mapping
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.geo.mencao import Mencao, ler_mencoes
from motim_crawler.geo.pool import Pool
from motim_crawler.geo.rodadas import chave, ler_rodada, listar_rodadas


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
    todas, ilegiveis = ler_rodada(dados, rodada)
    primeiras: dict = {}
    for linha in todas:
        primeiras.setdefault(chave(linha), linha)  # vale a primeira, na ordem do arquivo
    linhas = list(primeiras.values())
    celulas = [celula(l, pools[l["marca"]]) for l in linhas if l["marca"] in pools]
    return celulas, len(linhas) - len(celulas), ilegiveis


def ultima_rodada(dados: Path) -> str | None:
    """A rodada do dia mais recente. No mesmo dia, a sem sufixo (AAAA-MM-DD) vence a de sufixo, que é conferência."""
    rodadas = listar_rodadas(dados)
    if not rodadas:
        return None
    dia = max(r[:10] for r in rodadas)
    return dia if dia in rodadas else max(r for r in rodadas if r[:10] == dia)


@dataclass(frozen=True)
class Placar:
    """A presença de uma marca num recorte (um motor, uma rodada, ou tudo)."""

    respostas: int
    recusadas: int
    mencionada: int
    nas_fontes: int
    citada: int
    sem_busca: int
    custo_usd: float
    concorrentes: tuple[tuple[str, int], ...]

    def taxa(self, quantos: int) -> float | None:
        return quantos / self.respostas if self.respostas else None


def placar(celulas: Iterable[Celula]) -> Placar:
    todas = list(celulas)
    lista = [c for c in todas if c.linha.get("desfecho") != "recusada"]
    concorrentes: Counter = Counter()
    for c in lista:
        concorrentes.update(m.nome for m in c.concorrentes)
    return Placar(
        respostas=len(lista), recusadas=len(todas) - len(lista), mencionada=sum(c.mencionada for c in lista),
        nas_fontes=sum(c.marca.nas_fontes for c in lista), citada=sum(c.marca.citada for c in lista),
        sem_busca=sum(1 for c in lista if not c.linha.get("buscas")),
        custo_usd=round(sum(c.linha.get("custo_usd") or 0.0 for c in todas), 4),
        concorrentes=tuple(concorrentes.most_common()))
