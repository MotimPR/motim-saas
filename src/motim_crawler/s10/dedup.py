"""Junção das matérias do S10 em operações (contrato do motor, seção 8).

- A chave da operação é a família, a empresa principal e o mês da primeira
  matéria. Subtipo e valor ficam fora da chave, porque os veículos divergem.
- Matéria nova entra numa operação que já existe quando é da mesma empresa e
  da mesma família e saiu até ``JANELA_JUNCAO_DIAS`` depois da primeira.
- A data da operação é a da primeira matéria. Matéria sem data não cria
  operação: fica na lista para revisão.
- Valor que diverge mais de 15% entre matérias marca ``valor_divergente`` e
  baixa a confiança de alta para média. Subtipos ditos diferentes baixam para
  baixa.
"""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass, field
from datetime import date, timedelta

from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.regra import MA, Leitura, confianca
from motim_crawler.s10.texto import nome_chave

JANELA_JUNCAO_DIAS = 45
DIVERGENCIA_VALOR = 0.15
_ORDEM = {"alta": 0, "media": 1, "baixa": 2}


@dataclass(frozen=True)
class Lida:
    """Uma matéria com a leitura da regra e se o veículo é da lista de fontes."""

    materia: Materia
    leitura: Leitura
    fonte_da_lista: bool


@dataclass
class Operacao:
    chave: str
    familia: str
    empresa: str
    contraparte: str | None
    data_primeira_materia: date
    lidas: list[Lida] = field(default_factory=list)

    @property
    def _ditos(self) -> Counter[str]:
        return Counter(l.leitura.subtipo for l in self.lidas if l.leitura.origem == "dito" and l.leitura.subtipo)

    @property
    def subtipo(self) -> str | None:
        ditos = self._ditos
        if ditos:
            return ditos.most_common(1)[0][0]
        inferidos = Counter(l.leitura.subtipo for l in self.lidas if l.leitura.subtipo)
        return inferidos.most_common(1)[0][0] if inferidos else None

    @property
    def origem(self) -> str:
        if self._ditos:
            return "dito"
        return "inferido" if self.subtipo else "sem_base"

    @property
    def inferido_por(self) -> str | None:
        if self.origem != "inferido":
            return None
        return next((l.leitura.inferido_por for l in self.lidas if l.leitura.subtipo == self.subtipo), None)

    @property
    def tipo_dito(self) -> str | None:
        return next((l.leitura.tipo_dito for l in self.lidas if l.leitura.origem == "dito" and l.leitura.subtipo == self.subtipo), None)

    @property
    def valores_brl(self) -> list[float]:
        return [l.leitura.valor_brl for l in self.lidas if l.leitura.valor_brl]

    @property
    def valor_divergente(self) -> bool:
        valores = self.valores_brl
        return bool(valores) and (max(valores) - min(valores)) > DIVERGENCIA_VALOR * max(valores)

    @property
    def primeira_com_valor(self) -> Leitura | None:
        return next((l.leitura for l in self.lidas if l.leitura.valor is not None), None)

    @property
    def extensao(self) -> bool:
        return any(l.leitura.extensao for l in self.lidas)

    @property
    def confianca(self) -> str:
        if self.subtipo is None or len(self._ditos) > 1:
            return "baixa"
        melhor = min((confianca(l.leitura, l.fonte_da_lista) for l in self.lidas if l.leitura.subtipo == self.subtipo),
                     key=_ORDEM.__getitem__)
        return "media" if melhor == "alta" and self.valor_divergente else melhor


def juntar(lidas: list[Lida]) -> tuple[list[Operacao], list[Lida]]:
    """Agrupa as matérias de operação. Devolve as operações e as matérias que ficaram de fora
    (sem data ou sem empresa identificada), para revisão."""
    operacoes: list[Operacao] = []
    abertas: dict[tuple[str, str], Operacao] = {}
    sobra: list[Lida] = []
    datadas = [l for l in lidas if l.leitura.conta and l.materia.publicado_em and (l.materia.empresa or l.leitura.empresa)]
    sobra.extend(l for l in lidas if l.leitura.conta and l not in datadas)
    for lida in sorted(datadas, key=lambda l: (l.materia.publicado_em, l.materia.url)):
        empresa = lida.materia.empresa or lida.leitura.empresa
        base = (lida.leitura.familia, nome_chave(empresa))
        quando = lida.materia.publicado_em
        operacao = abertas.get(base)
        if operacao is None or quando - operacao.data_primeira_materia > timedelta(days=JANELA_JUNCAO_DIAS):
            operacao = Operacao(f"{base[0]}|{base[1]}|{quando:%Y-%m}", base[0], empresa,
                                lida.leitura.contraparte if lida.leitura.familia == MA or lida.leitura.contraparte else None,
                                quando)
            abertas[base] = operacao
            operacoes.append(operacao)
        elif operacao.contraparte is None and lida.leitura.contraparte:
            operacao.contraparte = lida.leitura.contraparte
        operacao.lidas.append(lida)
    return operacoes, sobra
