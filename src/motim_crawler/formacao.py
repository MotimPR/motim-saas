"""Formação no trecho: escola, curso, unidade, ano e nível, por regra.

Decisões de 13/11/2026: só a graduação no Largo conta (decisão 4); pós,
mestrado, doutorado e LL.M. viram evidência que não qualifica, com motivo
próprio. Regras deste módulo, sem banco nem rede:

- O texto é cortado em cláusulas: primeiro pelos separadores e fins de frase
  (``evidencia.frases``), depois a cada novo termo de nível na mesma frase
  ("Bacharel em Direito pela PUC e Mestre em Direito pela USP" vira duas
  cláusulas). Escola e curso só se ligam DENTRO de uma cláusula: "Direito pela
  PUC-SP · MBA pela FEA-USP" não prova nada.
- Escola, curso, unidade e ano são só literais: cada um guarda o termo que
  está no trecho. Nada é deduzido por similaridade.
- O nível sai por regra: o termo mais específico da cláusula decide; sem
  termo de nível, a cláusula é graduação presumida (sem termo). "Mestre em
  Direito pela USP" é mestrado e não prova graduação.
- A USP como empregadora ("Professor Titular da Faculdade de Direito da USP")
  não prova formação.
- Escola e curso soltos na mesma cláusula, sem o par ligado ("Formada pela
  USP, onde estudou Direito"), é ambíguo: é o caso que pode ir à IA. Solta e
  com termo de pós não vai: ligada ou não, ela não qualifica.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from enum import StrEnum

from motim_crawler.evidencia import CURSO_SOLTO, PARES_FORTES, TAMANHO_MAXIMO_TRECHO, frases
from motim_crawler.normalizacao import dobrar, normalizar_regra
from motim_crawler.termos import primeiro_que_casa


class Nivel(StrEnum):
    GRADUACAO = "graduacao"
    POS = "pos"
    MESTRADO = "mestrado"
    DOUTORADO = "doutorado"
    LLM = "llm"


# Do mais específico ao mais genérico: o primeiro nível que casa decide.
TERMOS_NIVEL: tuple[tuple[Nivel, tuple[str, ...]], ...] = (
    (Nivel.LLM, ("ll.m", "ll. m", "llm", "master of laws", "master in laws")),
    (Nivel.DOUTORADO, ("pos-doutorado", "pos doutorado", "doutorado", "doutor em", "doutora em", "doutor pela",
                       "doutora pela", "phd", "ph.d", "doctorate", "doctor of", "livre-docencia", "livre docencia",
                       "livre-docente", "livre docente", "sjd", "jsd")),
    (Nivel.MESTRADO, ("mestrado", "mestre", "mestra", "master", "masters", "msc", "m.sc", "lsm")),
    (Nivel.POS, ("pos-graduacao", "pos graduacao", "posgraduacao", "pos-graduado", "pos-graduada",
                 "especializacao", "especialista em", "mba", "extensao", "lato sensu", "stricto sensu",
                 "certificate", "certificado em")),
    (Nivel.GRADUACAO, ("graduacao", "graduado em", "graduada em", "graduado pela", "graduada pela", "graduou-se",
                       "bacharel", "bacharela", "bacharelado", "bacharelou-se", "formado em", "formada em",
                       "formado pela", "formada pela", "formou-se", "bachelor", "llb", "ll.b", "undergraduate")),
)

# Escola: só a USP interessa à lista Direito USP. O par ligado de PARES_FORTES
# continua sendo a prova forte; aqui ficam os termos que nomeiam a escola.
ESCOLA_LITERAL: tuple[str, ...] = (
    "universidade de sao paulo", "university of sao paulo", "fdusp", "largo de sao francisco",
    "largo sao francisco", "usp",
)

# Unidade, só com o termo literal. Ribeirão Preto vem primeiro: "Faculdade de
# Direito da USP de Ribeirão Preto" é Ribeirão, não Largo.
# "Ribeirão Preto" sozinho não conta: pode ser onde a pessoa mora.
UNIDADE_RIBEIRAO: tuple[str, ...] = (
    "faculdade de direito de ribeirao preto", "direito de ribeirao preto", "usp ribeirao preto",
    "usp de ribeirao preto", "campus de ribeirao preto", "campus ribeirao preto", "fdrp",
)
UNIDADE_LARGO: tuple[str, ...] = (
    "largo de sao francisco", "largo sao francisco", "fdusp", "arcadas",
    "faculdade de direito da universidade de sao paulo", "faculdade de direito da usp",
)

# A USP como empregadora, na mesma cláusula: não prova formação.
TERMOS_EMPREGO: tuple[str, ...] = (
    "professor", "professora", "docente", "pesquisador", "pesquisadora", "leciona", "lecionou",
)

# Homônimo que não é a USP.
NAO_E_USP: tuple[str, ...] = ("universidade sao francisco",)

# Primeira turma formada no Largo (a faculdade abriu em 1828). Ano antes disso
# ou no futuro é implausível e vira nulo com motivo.
ANO_MINIMO_FORMATURA = 1832

_ANO = re.compile(r"(?<!\d)(1[89]\d{2}|2[01]\d{2})(?!\d)")


def _padrao_niveis() -> re.Pattern[str]:
    termos = sorted({t for _, ts in TERMOS_NIVEL for t in ts}, key=len, reverse=True)
    corpo = "|".join(re.escape(t).replace(r"\ ", r"\s+") for t in termos)
    return re.compile(rf"(?<![a-z0-9])(?:{corpo})(?![a-z0-9])")


_NIVEIS = _padrao_niveis()


@dataclass(frozen=True)
class Formacao:
    """Uma cláusula que nomeia a USP e o Direito, com o nível."""

    clausula: str
    escola_termo: str
    curso_termo: str
    # Par ligado (PARES_FORTES) na cláusula; sem ele, escola e curso estão só
    # soltos, e a cláusula é ambígua.
    ligada: bool
    nivel: Nivel
    nivel_termo: str | None
    unidade: str | None = None
    unidade_termo: str | None = None
    ano: int | None = None
    motivo_ano: str | None = None

    @property
    def qualifica(self) -> bool:
        return self.nivel == Nivel.GRADUACAO


@dataclass(frozen=True)
class AvaliacaoFormacao:
    # Cláusulas com o par ligado: decididas pela regra.
    formacoes: tuple[Formacao, ...] = ()
    # Escola e curso soltos na mesma cláusula: podem ir à IA.
    ambiguas: tuple[Formacao, ...] = ()
    # A USP apareceu como empregadora (professor, docente, pesquisador).
    empregadora: bool = False
    # USP e Direito aparecem, mas em cláusulas diferentes: não é âncora.
    separadas: bool = False

    @property
    def graduacao(self) -> Formacao | None:
        return next((f for f in self.formacoes if f.qualifica), None)

    @property
    def so_pos(self) -> bool:
        return bool(self.formacoes) and not any(f.qualifica for f in self.formacoes)


def clausulas(texto: str) -> list[str]:
    """Frases do texto, cortadas de novo a cada termo de nível a partir do segundo."""
    saida: list[str] = []
    for frase in frases(texto):
        inicios = [m.start() for m in _NIVEIS.finditer(dobrar(frase))]
        cortes = [0, *inicios[1:], len(frase)]
        for a, b in zip(cortes, cortes[1:]):
            pedaco = frase[a:b].strip(" ,;:-–")
            if pedaco:
                saida.append(pedaco)
    return saida


def nivel_da_clausula(normalizado: str) -> tuple[Nivel, str | None]:
    """O nível mais específico que casa, com o termo; sem termo, graduação presumida."""
    for nivel, termos in TERMOS_NIVEL:
        termo = primeiro_que_casa(termos, normalizado)
        if termo is not None:
            return nivel, termo
    return Nivel.GRADUACAO, None


def ano_da_clausula(clausula: str, ano_atual: int) -> tuple[int | None, str | None]:
    """O ano literal da cláusula, ou None com o motivo."""
    anos = {int(m.group(1)) for m in _ANO.finditer(clausula)}
    if not anos:
        return None, "sem_ano_no_trecho"
    plausiveis = {a for a in anos if ANO_MINIMO_FORMATURA <= a <= ano_atual}
    if not plausiveis:
        return None, "ano_implausivel"
    if len(plausiveis) > 1:
        return None, "mais_de_um_ano"
    return plausiveis.pop(), None


def _unidade(normalizado: str) -> tuple[str | None, str | None]:
    termo = primeiro_que_casa(UNIDADE_RIBEIRAO, normalizado)
    if termo is not None:
        return "ribeirao_preto", termo
    termo = primeiro_que_casa(UNIDADE_LARGO, normalizado)
    if termo is not None:
        return "largo", termo
    return None, None


def avaliar_formacao(texto: str | None, *, ano_atual: int) -> AvaliacaoFormacao:
    if not texto:
        return AvaliacaoFormacao()
    formacoes: list[Formacao] = []
    ambiguas: list[Formacao] = []
    empregadora = False
    viu_escola = viu_curso = False
    for clausula in clausulas(texto):
        normalizado = normalizar_regra(clausula)
        if primeiro_que_casa(NAO_E_USP, normalizado) is not None:
            continue
        escola = primeiro_que_casa(ESCOLA_LITERAL, normalizado)
        curso = primeiro_que_casa(CURSO_SOLTO, normalizado)
        viu_escola = viu_escola or escola is not None
        viu_curso = viu_curso or curso is not None
        if escola is None or curso is None:
            continue
        if primeiro_que_casa(TERMOS_EMPREGO, normalizado) is not None:
            empregadora = True
            continue
        ligada = primeiro_que_casa(PARES_FORTES, normalizado) is not None
        nivel, nivel_termo = nivel_da_clausula(normalizado)
        unidade, unidade_termo = _unidade(normalizado)
        ano, motivo_ano = ano_da_clausula(clausula, ano_atual)
        formacao = Formacao(clausula[:TAMANHO_MAXIMO_TRECHO], escola, curso, ligada, nivel, nivel_termo,
                            unidade, unidade_termo, ano, motivo_ano)
        # Solta e de pós não vai à IA: ligada ou não, não qualifica.
        decidida = ligada or nivel != Nivel.GRADUACAO
        (formacoes if decidida else ambiguas).append(formacao)
    separadas = viu_escola and viu_curso and not formacoes and not ambiguas and not empregadora
    return AvaliacaoFormacao(tuple(formacoes), tuple(ambiguas), empregadora, separadas)


def epoca(ano: int) -> str:
    """Época derivada do ano de formatura: a década ("1990s")."""
    return f"{ano // 10 * 10}s"
