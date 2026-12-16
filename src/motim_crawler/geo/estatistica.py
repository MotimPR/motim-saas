"""Estatística do painel do monitor de GEO: funções puras, sem dependência de fora.

- ``wilson``: intervalo de 95% para uma proporção de um único dia.
- ``bootstrap_razao``: intervalo por bootstrap por pergunta para uma razão
  somada (taxa numa janela de mais de um dia, fatia de menções, fatia de
  citações). Reamostra as PERGUNTAS com reposição, porque as mesmas perguntas
  se repetem todo dia e as respostas de uma pergunta não são independentes.
- ``bootstrap_diferenca``: a diferença média por pergunta entre duas janelas,
  pareada (só entram as perguntas com resposta nas duas).
- ``razao_de_chances``: a razão de chances da tabela 2x2, com o intervalo de
  Woolf e a correção de 0,5 quando há célula zero.
- ``media_movel``: a razão somada dos últimos N pontos.

Toda função que devolve intervalo devolve também o n usado. Sem dado, a
estimativa é ``None``: nunca vira zero.

A semente é fixa: o mesmo dado gera o mesmo painel. As reamostras de um mesmo
número de perguntas são sorteadas uma vez e reaproveitadas entre as métricas
(números aleatórios comuns), o que deixa a geração rápida sem mudar o método.
"""

from __future__ import annotations

import math
import random
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from functools import lru_cache
from operator import mul

Z95 = 1.959963984540054
REAMOSTRAS = 2000
SEMENTE = 20261215


@dataclass(frozen=True)
class Intervalo:
    """Estimativa com faixa de 95%. ``n`` é o denominador usado; ``unidades`` é quantas perguntas entraram."""

    estimativa: float | None
    baixo: float | None
    alto: float | None
    n: int
    metodo: str
    unidades: int | None = None
    numerador: float | None = None

    def como_dict(self) -> dict[str, object]:
        def r(v: float | None) -> float | None:
            return None if v is None else round(v, 6)

        return {"est": r(self.estimativa), "baixo": r(self.baixo), "alto": r(self.alto), "n": self.n,
                "x": self.numerador, "metodo": self.metodo, "unidades": self.unidades}


def wilson(sucessos: int, n: int, z: float = Z95) -> Intervalo:
    """Intervalo de Wilson. Com n = 0 não há estimativa."""
    if n < 0 or sucessos < 0 or sucessos > n:
        raise ValueError(f"contagem inválida: {sucessos} de {n}")
    if n == 0:
        return Intervalo(None, None, None, 0, "wilson", numerador=0)
    p = sucessos / n
    z2 = z * z
    centro = (p + z2 / (2 * n)) / (1 + z2 / n)
    meia = z * math.sqrt(p * (1 - p) / n + z2 / (4 * n * n)) / (1 + z2 / n)
    return Intervalo(p, max(0.0, centro - meia), min(1.0, centro + meia), n, "wilson", numerador=sucessos)


@lru_cache(maxsize=256)
def _pesos(k: int, reamostras: int, semente: int) -> tuple[tuple[int, ...], ...]:
    """Quantas vezes cada uma das k perguntas entra em cada reamostra."""
    sorteio = random.Random(semente * 1_000_003 + k)
    linhas = []
    for _ in range(reamostras):
        contagem = [0] * k
        for _ in range(k):
            contagem[sorteio.randrange(k)] += 1
        linhas.append(tuple(contagem))
    return tuple(linhas)


def _percentil(ordenados: Sequence[float], q: float) -> float:
    """Percentil com interpolação linear (o tipo 7, padrão das planilhas)."""
    posicao = (len(ordenados) - 1) * q
    abaixo = math.floor(posicao)
    acima = min(abaixo + 1, len(ordenados) - 1)
    return ordenados[abaixo] + (ordenados[acima] - ordenados[abaixo]) * (posicao - abaixo)


def bootstrap_razao(por_pergunta: Mapping[str, tuple[float, float]], *, reamostras: int = REAMOSTRAS,
                    semente: int = SEMENTE) -> Intervalo:
    """Razão somada (soma dos numeradores sobre soma dos denominadores) com bootstrap por pergunta.

    ``por_pergunta`` leva, para cada pergunta, o numerador e o denominador somados na janela. Pergunta com
    denominador zero não entra. A reamostra que sorteia só perguntas de denominador zero não existe, porque
    essas perguntas já saíram antes do sorteio.
    """
    itens = [(por_pergunta[c][0], por_pergunta[c][1]) for c in sorted(por_pergunta) if por_pergunta[c][1] > 0]
    for x, n in itens:
        if x < 0 or n < 0 or x > n:
            raise ValueError(f"contagem inválida: {x} de {n}")
    k = len(itens)
    if k == 0:
        return Intervalo(None, None, None, 0, "bootstrap", unidades=0, numerador=0)
    xs = [x for x, _ in itens]
    ns = [n for _, n in itens]
    total_x, total_n = sum(xs), sum(ns)
    estimativa = total_x / total_n
    valores = []
    for pesos in _pesos(k, reamostras, semente):
        valores.append(sum(map(mul, pesos, xs)) / sum(map(mul, pesos, ns)))
    valores.sort()
    return Intervalo(estimativa, _percentil(valores, 0.025), _percentil(valores, 0.975), int(total_n), "bootstrap",
                     unidades=k, numerador=total_x)


def bootstrap_diferenca(pares: Mapping[str, tuple[int, int, int, int]], *, reamostras: int = REAMOSTRAS,
                        semente: int = SEMENTE) -> Intervalo:
    """Diferença média por pergunta entre a janela nova e a anterior, pareada.

    ``pares`` leva, para cada pergunta, (x da anterior, n da anterior, x da nova, n da nova). Só entram as
    perguntas com resposta nas duas janelas; ``n`` é o número dessas perguntas. A estimativa é a média, entre
    as perguntas, de (taxa nova - taxa anterior).
    """
    difs = []
    for chave in sorted(pares):
        xa, na, xb, nb = pares[chave]
        if na > 0 and nb > 0:
            if not (0 <= xa <= na and 0 <= xb <= nb):
                raise ValueError(f"contagem inválida em {chave}")
            difs.append(xb / nb - xa / na)
    k = len(difs)
    if k == 0:
        return Intervalo(None, None, None, 0, "bootstrap pareado", unidades=0)
    estimativa = sum(difs) / k
    valores = sorted(sum(map(mul, pesos, difs)) / k for pesos in _pesos(k, reamostras, semente))
    return Intervalo(estimativa, _percentil(valores, 0.025), _percentil(valores, 0.975), k, "bootstrap pareado",
                     unidades=k)


@dataclass(frozen=True)
class RazaoDeChances:
    razao: float | None
    baixo: float | None
    alto: float | None
    n: int
    corrigida: bool
    tabela: tuple[int, int, int, int]

    def como_dict(self) -> dict[str, object]:
        def r(v: float | None) -> float | None:
            return None if v is None else round(v, 6)

        return {"razao": r(self.razao), "baixo": r(self.baixo), "alto": r(self.alto), "n": self.n,
                "corrigida": self.corrigida, "tabela": list(self.tabela)}


def razao_de_chances(a: int, b: int, c: int, d: int, z: float = Z95) -> RazaoDeChances:
    """Tabela 2x2: a = os dois, b = só a linha, c = só a coluna, d = nenhum.

    Razão de chances (a·d)/(b·c) com o intervalo de Woolf. Com alguma célula zero, soma 0,5 a todas
    (correção de Haldane-Anscombe) e marca ``corrigida``. Sem nenhuma observação, não há estimativa. Com uma
    linha ou coluna inteira vazia a tabela não informa associação, e também não há estimativa.
    """
    tabela = (a, b, c, d)
    if any(v < 0 for v in tabela):
        raise ValueError("célula negativa na tabela 2x2")
    n = a + b + c + d
    if n == 0 or (a + b) == 0 or (c + d) == 0 or (a + c) == 0 or (b + d) == 0:
        return RazaoDeChances(None, None, None, n, False, tabela)
    corrigida = 0 in tabela
    fa, fb, fc, fd = (v + 0.5 for v in tabela) if corrigida else tabela
    log_or = math.log(fa * fd / (fb * fc))
    erro = math.sqrt(1 / fa + 1 / fb + 1 / fc + 1 / fd)
    return RazaoDeChances(math.exp(log_or), math.exp(log_or - z * erro), math.exp(log_or + z * erro), n, corrigida,
                          tabela)


def media_movel(pontos: Sequence[tuple[float, float] | None], janela: int = 5) -> list[tuple[float, float, float] | None]:
    """Para cada posição, a razão somada dos últimos ``janela`` pontos: (estimativa, numerador, denominador).

    Cada ponto é (numerador, denominador) ou ``None``, que quebra a série: a janela não atravessa um ``None``
    (usado para reiniciar a média depois de uma troca de modelo). Antes de juntar ``janela`` pontos com
    denominador, a posição fica ``None``: a média de menos dias não é mostrada como se fosse a de cinco.
    """
    if janela < 1:
        raise ValueError("janela precisa ser 1 ou mais")
    saida: list[tuple[float, float, float] | None] = []
    corrente: list[tuple[float, float]] = []
    for ponto in pontos:
        if ponto is None:
            corrente = []
            saida.append(None)
            continue
        corrente.append(ponto)
        ultimos = corrente[-janela:]
        if len(ultimos) < janela:
            saida.append(None)
            continue
        x = sum(p[0] for p in ultimos)
        n = sum(p[1] for p in ultimos)
        saida.append((x / n, x, n) if n else None)
    return saida
