"""Junção das matérias do S10 em operações (contrato do motor, seção 8).

- A chave da operação é a família, a empresa principal e o mês da primeira
  matéria. Subtipo e valor ficam fora da chave, porque os veículos divergem.
- Matéria nova entra numa operação que já existe quando é da mesma empresa e
  da mesma família e saiu até ``JANELA_JUNCAO_DIAS`` depois da primeira.
- Dentro dessa janela, a matéria abre outra operação quando sai mais de
  ``DIAS_MESMO_CICLO`` depois da primeira e diz um tipo diferente do tipo dito
  da operação (semente em novembro e série A em dezembro são duas rodadas), ou,
  no M&A, traz outra compradora. No mesmo ciclo de notícia, tipo diferente
  fica na mesma operação, com confiança baixa, para revisão.
- A data da operação é a da primeira matéria. Matéria sem data não cria
  operação: fica na lista para revisão.
- Valor que diverge mais de 15% entre matérias marca ``valor_divergente`` e
  baixa a confiança de alta para média. Subtipos ditos diferentes baixam para
  baixa.
- A mais de ``DIAS_MESMO_CICLO`` um do outro, ficam na mesma operação, que vai
  para revisão com o motivo escrito (``revisao_motivo``): tipo inferido e tipo
  dito diferentes, dois tipos inferidos diferentes, e matéria sem tipo junto
  de matéria com tipo. As mesmas regras valem na função de carga do banco.
- Empresa cujo nome não vira chave (alfabeto não latino) não cria operação:
  a matéria fica na lista para revisão.
"""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass, field
from datetime import date, timedelta

from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.regra import MA, Leitura, confianca
from motim_crawler.s10.texto import nome_chave

JANELA_JUNCAO_DIAS = 45
DIAS_MESMO_CICLO = 10
DIVERGENCIA_VALOR = 0.15
_ORDEM = {"alta": 0, "media": 1, "baixa": 2}
MOTIVO_TIPOS_DITOS = "as matérias dizem tipos diferentes"
MOTIVO_INFERIDO_E_DITO = "tipo inferido diferente do tipo dito"
MOTIVO_TIPOS_INFERIDOS = "tipos inferidos diferentes"
MOTIVO_TIPO_DISTANTE = "operação sem tipo recebeu o tipo de matéria a mais de 10 dias"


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
    def empresa_chave(self) -> str:
        return nome_chave(self.empresa)

    @property
    def investidor_pessoa(self) -> bool:
        """Alguma matéria trazia investidor ou compradora com cara de pessoa física, sem o nome guardado."""
        return any(l.leitura.contraparte_pessoa for l in self.lidas)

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

    @property
    def revisao_motivo(self) -> str | None:
        """Por que a operação pede revisão, nos mesmos termos da função de carga, ou None."""
        ditos = self._ditos
        if len(ditos) > 1:
            return MOTIVO_TIPOS_DITOS
        tipo = self.subtipo
        if tipo is None:
            return None
        dias_do_tipo = [l.materia.publicado_em for l in self.lidas
                        if l.leitura.subtipo == tipo and (not ditos or l.leitura.origem == "dito")]
        longe = lambda lida: all(abs((lida.materia.publicado_em - dia).days) > DIAS_MESMO_CICLO for dia in dias_do_tipo)  # noqa: E731
        # Matéria sem tipo só conta quando vem antes das que têm tipo: é a operação que nasceu sem
        # tipo e recebeu o tipo depois. Matéria de acompanhamento sem tipo, semanas depois de uma com
        # tipo, é comum e não pede revisão (na carga, lote sem tipo não mexe em operação que já tem tipo).
        bem_antes = lambda lida: all((dia - lida.materia.publicado_em).days > DIAS_MESMO_CICLO for dia in dias_do_tipo)  # noqa: E731
        sem_tipo = False
        for lida in self.lidas:
            outro = lida.leitura.subtipo
            if lida.leitura.origem == "dito":
                continue
            if outro and outro != tipo and longe(lida):
                return MOTIVO_INFERIDO_E_DITO if ditos else MOTIVO_TIPOS_INFERIDOS
            sem_tipo = sem_tipo or (not outro and bem_antes(lida))
        return MOTIVO_TIPO_DISTANTE if sem_tipo else None


def _outra_operacao(operacao: Operacao, lida: Lida, quando: date) -> str | None:
    """O sufixo da chave se a matéria é de outra operação da mesma empresa, ou None."""
    if (quando - operacao.data_primeira_materia).days <= DIAS_MESMO_CICLO:
        return None
    dito_da_operacao = operacao._ditos.most_common(1)[0][0] if operacao._ditos else None
    dito_novo = lida.leitura.subtipo if lida.leitura.origem == "dito" else None
    if lida.leitura.familia != MA and dito_novo and dito_da_operacao and dito_novo != dito_da_operacao:
        return dito_novo
    if lida.leitura.familia == MA and lida.leitura.contraparte and operacao.contraparte \
            and nome_chave(lida.leitura.contraparte) != nome_chave(operacao.contraparte):
        return nome_chave(lida.leitura.contraparte)
    return None


def juntar(lidas: list[Lida]) -> tuple[list[Operacao], list[Lida]]:
    """Agrupa as matérias de operação. Devolve as operações e as matérias que ficaram de fora
    (sem data, sem empresa identificada ou com nome que não vira chave), para revisão."""
    operacoes: list[Operacao] = []
    abertas: dict[tuple[str, str], Operacao] = {}
    chaves: set[str] = set()
    sobra: list[Lida] = []
    # Fica de fora, para revisão: sem data, sem empresa, ou com empresa cujo nome não vira chave
    # (alfabeto não latino). Operação sem chave de empresa faria a carga recusar o lote inteiro.
    datadas = [l for l in lidas if l.leitura.conta and l.materia.publicado_em
               and nome_chave(l.materia.empresa or l.leitura.empresa or "")]
    sobra.extend(l for l in lidas if l.leitura.conta and l not in datadas)
    for lida in sorted(datadas, key=lambda l: (l.materia.publicado_em, l.materia.url)):
        empresa = lida.materia.empresa or lida.leitura.empresa
        base = (lida.leitura.familia, nome_chave(empresa))
        quando = lida.materia.publicado_em
        operacao = abertas.get(base)
        sufixo = None
        if operacao is not None and quando - operacao.data_primeira_materia <= timedelta(days=JANELA_JUNCAO_DIAS):
            sufixo = _outra_operacao(operacao, lida, quando)
        if operacao is None or sufixo or quando - operacao.data_primeira_materia > timedelta(days=JANELA_JUNCAO_DIAS):
            chave = f"{base[0]}|{base[1]}|{quando:%Y-%m}"
            if chave in chaves:
                chave = f"{chave}|{sufixo or len(chaves)}"
            chaves.add(chave)
            operacao = Operacao(chave, base[0], empresa, lida.leitura.contraparte, quando)
            abertas[base] = operacao
            operacoes.append(operacao)
        elif operacao.contraparte is None and lida.leitura.contraparte:
            operacao.contraparte = lida.leitura.contraparte
        operacao.lidas.append(lida)
    return operacoes, sobra
