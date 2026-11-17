"""Contexto do vínculo atual: escritório, academia, setor público ou mercado (decisão 37).

A F0 no Sales Navigator (17/11/2026) mostrou que o recorte bruto da Direito
USP é quase todo academia e advocacia. A decisão 37 tira esses grupos da fila
de venda da lista, sem tirar do banco. Esta classificação diz em que contexto
está o vínculo atual da pessoa, pela empresa e pelo cargo do trecho. Quem
decide o que fazer com isso é o gate (``fila.elegivel_para_abordar``).

Regras, todas por fronteira de palavra sobre o texto normalizado (como o
resto do código), e sempre sem o trecho de cargo antigo ("ex-"):

1. A empresa decide primeiro, porque é o vínculo. Na ordem: setor público
   (antes de escritório, por causa da "Advocacia-Geral da União"), escritório
   de advocacia e academia.
2. Depois o cargo, na mesma ordem.
3. Nada casou: mercado.

Cuidados com falso positivo, cada um com teste:

- "Diretor Jurídico", "Head of Legal" e "Advogado interno" de empresa são
  mercado: "jurídico" e "advogado" sozinhos não fazem escritório. O cargo de
  advogado, sócio ou associate só conta como escritório quando a empresa é um
  escritório (regra 1), ou quando o próprio cargo nomeia o escritório
  ("Sócio do X Advogados", "advocacia").
- Ordem, instituto, associação e sindicato "dos Advogados" não são escritório.
- "Procurement" não é "procurador" (fronteira de palavra).
- "Secretária executiva" e "Relações com Governo" são cargos de mercado:
  "secretaria" e "governo" só contam na empresa.
- "escritório" sozinho não é escritório de advocacia ("Gerente do escritório
  regional"): só "escritório de advocacia".
- Academia pela empresa precisa de um cargo que não seja de decisão nem de
  ponte, ou de um cargo acadêmico. O último campo do título do LinkedIn às
  vezes é a escola, e não o empregador: "Diretor Financeiro" com "Universidade
  de São Paulo" no lugar da empresa é, quase sempre, o ex-aluno mostrando a
  formação. Pelo mesmo motivo, academia só pelo cargo vale para quem não tem
  papel de decisão nem de ponte: o CEO que dá aula fica no mercado.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.termos import primeiro_que_casa, remover_ex


class Contexto(StrEnum):
    MERCADO = "mercado"
    ESCRITORIO = "escritorio"
    ACADEMIA = "academia"
    # Judiciário e setor público.
    SETOR_PUBLICO = "publico"


class Campo(StrEnum):
    EMPRESA = "empresa"
    CARGO = "cargo"


# Judiciário e setor público. Os da empresa valem também no cargo, menos os
# que, no cargo, são de mercado ("secretaria", "governo").
PUBLICO_INSTITUICAO: tuple[str, ...] = (
    "tribunal", "poder judiciario", "justica federal", "justica estadual", "justica do trabalho",
    "justica eleitoral", "ministerio publico", "defensoria", "procuradoria",
    "advocacia-geral", "advocacia geral", "advocacia publica",
    "prefeitura", "ministerio", "camara municipal", "camara dos deputados", "assembleia legislativa",
    "senado federal", "receita federal", "policia federal", "policia civil", "policia militar",
)
# A OAB só pela empresa: no cargo, "OAB/SP 123" é o número do advogado.
PUBLICO_SO_NA_EMPRESA: tuple[str, ...] = ("secretaria", "governo", "government", "ordem dos advogados", "oab")
PUBLICO_CARGO: tuple[str, ...] = (
    "juiz", "juiza", "desembargador", "desembargadora", "magistrado", "magistrada",
    "promotor", "promotora", "procurador", "procuradora", "defensor publico", "defensora publica",
    "delegado de policia", "delegada de policia", "servidor", "servidora", "servidor publico",
    "servidora publica", "analista judiciario", "tecnico judiciario", "oficial de justica",
    "ministro do", "ministra do", "secretario de estado", "secretaria de estado",
    "secretario municipal", "secretaria municipal", "secretario estadual", "secretaria estadual",
    "prefeito", "prefeita", "vereador", "vereadora", "deputado", "deputada", "senador", "senadora",
)
# Siglas de tribunais e órgãos: TJ e TJSP, TRF3, TRT2, STJ, STF, TST, TSE,
# TRE-SP, MPF, MPSP, MPT, AGU, PGFN, PGE, PGM, TCU, TCE-SP. Com dígito ou
# UF colada, que a fronteira simples de ``casa`` não aceitaria. O sufixo é
# só uma UF de verdade: "trend" não é TRE com "nd".
_UF = ("ac|al|ap|am|ba|ce|df|es|go|ma|mt|ms|mg|pa|pb|pr|pe|pi|rj|rn|rs|ro|rr|sc|sp|se|to")
_SIGLAS_PUBLICAS = re.compile(
    rf"(?<![a-z0-9])(?:tj(?:-?(?:{_UF}))?|trf\d?|trt\d{{0,2}}|stj|stf|tst|tse|tre(?:-?(?:{_UF}))?|mpf|mpt"
    rf"|mp-?(?:{_UF})|agu|pgfn|pge|pgm|tcu|tce(?:-?(?:{_UF}))?)(?![a-z0-9])")

# Escritório de advocacia.
ESCRITORIO: tuple[str, ...] = (
    "sociedade de advogados", "advogados associados", "advogadas associadas", "advogados", "advogadas",
    "advocacia", "escritorio de advocacia", "law firm", "law offices", "law office", "attorneys at law",
    "advogado autonomo", "advogada autonoma",
)
# Entidades "dos Advogados" que não são escritório (tiradas antes de casar).
_NAO_E_ESCRITORIO = re.compile(
    r"(?<![a-z0-9])(?:ordem|instituto|associacao|sindicato|caixa de assistencia|conselho)"
    r" (?:dos|das) advogad[oa]s(?![a-z0-9])")

# Academia: a instituição e o cargo acadêmico.
ACADEMIA_INSTITUICAO: tuple[str, ...] = (
    "universidade", "faculdade", "faculdades", "university", "universidad", "centro universitario",
    "law school", "business school", "school of law", "escola de direito", "escola de administracao",
)
ACADEMIA_CARGO: tuple[str, ...] = (
    "professor", "professora", "professor titular", "professora titular", "livre-docente", "docente",
    "pesquisador", "pesquisadora", "researcher", "lecturer", "reitor", "reitora", "vice-reitor", "vice-reitora",
)

_PAPEIS_DE_MERCADO: frozenset[Papel] = frozenset({Papel.DECISOR, Papel.PONTE})


@dataclass(frozen=True)
class ContextoVinculo:
    contexto: Contexto
    campo: Campo | None = None
    termo: str | None = None


MERCADO = ContextoVinculo(Contexto.MERCADO)


def _atual(texto: str | None) -> str:
    if not texto or not texto.strip():
        return ""
    return remover_ex(normalizar_regra(texto))[0]


def _publico(texto: str, *, empresa: bool) -> str | None:
    termos = PUBLICO_INSTITUICAO + (PUBLICO_SO_NA_EMPRESA if empresa else PUBLICO_CARGO)
    termo = primeiro_que_casa(termos, texto)
    if termo is not None:
        return termo
    sigla = _SIGLAS_PUBLICAS.search(texto)
    return sigla.group(0) if sigla else None


def _escritorio(texto: str) -> str | None:
    return primeiro_que_casa(ESCRITORIO, _NAO_E_ESCRITORIO.sub(" ", texto))


def classificar_contexto(cargo: str | None, empresa: str | None) -> ContextoVinculo:
    """O contexto do vínculo atual, pela empresa e pelo cargo (regras no topo do módulo)."""
    texto_empresa = _atual(empresa)
    texto_cargo = _atual(cargo)
    if not texto_empresa and not texto_cargo:
        return MERCADO
    papel = classificar_papel(cargo).papel if texto_cargo else Papel.INDEFINIDO
    de_mercado = papel in _PAPEIS_DE_MERCADO
    cargo_academico = primeiro_que_casa(ACADEMIA_CARGO + ACADEMIA_INSTITUICAO, texto_cargo) if texto_cargo else None

    if texto_empresa:
        termo = _publico(texto_empresa, empresa=True)
        if termo is not None:
            return ContextoVinculo(Contexto.SETOR_PUBLICO, Campo.EMPRESA, termo)
        termo = _escritorio(texto_empresa)
        if termo is not None:
            return ContextoVinculo(Contexto.ESCRITORIO, Campo.EMPRESA, termo)
        termo = primeiro_que_casa(ACADEMIA_INSTITUICAO, texto_empresa)
        if termo is not None and (not de_mercado or cargo_academico is not None):
            return ContextoVinculo(Contexto.ACADEMIA, Campo.EMPRESA, termo)

    if texto_cargo:
        termo = _publico(texto_cargo, empresa=False)
        if termo is not None:
            return ContextoVinculo(Contexto.SETOR_PUBLICO, Campo.CARGO, termo)
        termo = _escritorio(texto_cargo)
        if termo is not None:
            return ContextoVinculo(Contexto.ESCRITORIO, Campo.CARGO, termo)
        if cargo_academico is not None and not de_mercado:
            return ContextoVinculo(Contexto.ACADEMIA, Campo.CARGO, cargo_academico)
    return MERCADO
