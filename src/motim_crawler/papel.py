"""Classificação de papel pelo cargo atual, em ordem fixa.

1. Âncora: o cargo inteiro bate com um cargo conhecido da tabela exata.
2. Piso absoluto: estagiário, assistente, analista e afins. Nada fura o piso:
   "Assistente da Presidência" não é decisor, "Analista Sênior de Diretoria"
   também não.
3. Frase de cargo-alvo, do específico ao genérico. A primeira que casa decide
   e libera o resto do texto: "Diretor Jurídico" é ponte (a frase jurídica vem
   antes de "diretor"), "Diretor Financeiro" é decisor.
4. Sigla ambígua sem contexto (MD, PM, Sr.): fica a classificar.
5. Só então a função ou organização (jurídico, academia, magistratura,
   escritório), que informa mas não define nível.

Cargo com "ex-" não conta como cargo atual. As funções saem sempre, para o
gate usar, porque a lista de função não se mistura com a de nível.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.termos import casa, primeiro_que_casa, remover_ex


class Papel(StrEnum):
    DECISOR = "decisor"
    PONTE = "ponte"
    NAO_DECISOR = "nao_decisor"
    A_CLASSIFICAR = "a_classificar"
    INDEFINIDO = "indefinido"


class Passo(StrEnum):
    ANCORA = "ancora"
    PISO = "piso"
    FRASE = "frase"
    SIGLA = "sigla"
    FUNCAO = "funcao"
    NENHUM = "nenhum"


# 1. Cargo inteiro, já normalizado, que decide sozinho.
ANCORAS: dict[str, Papel] = {
    "ceo": Papel.DECISOR,
    "chief executive officer": Papel.DECISOR,
    "socio-fundador": Papel.DECISOR,
    "socia-fundadora": Papel.DECISOR,
    "fundador": Papel.DECISOR,
    "fundadora": Papel.DECISOR,
    "presidente": Papel.DECISOR,
    "conselheiro": Papel.DECISOR,
    "conselheira": Papel.DECISOR,
    "general counsel": Papel.PONTE,
    "head juridico": Papel.PONTE,
    "gerente juridico": Papel.PONTE,
    "gerente juridica": Papel.PONTE,
}

# 2. Piso absoluto.
PISO: tuple[str, ...] = (
    "estagiario", "estagiaria", "assistente", "analista", "auxiliar", "trainee",
    "assessor", "assessora",
    # O objeto do cargo decide: representação estudantil não é empresa.
    "centro academico", "xi de agosto",
    "estudante", "graduando", "graduanda",
    # "head" dentro de outra profissão.
    "headhunter", "head hunter", "head-hunter",
)

# 3. Frases de cargo-alvo, do específico ao genérico. A liderança jurídica é
# ponte e por isso vem antes dos termos genéricos de decisão.
FRASES: tuple[tuple[str, Papel], ...] = (
    ("diretor juridico", Papel.PONTE),
    ("diretora juridica", Papel.PONTE),
    ("head juridico", Papel.PONTE),
    ("head de legal", Papel.PONTE),
    ("head of legal", Papel.PONTE),
    ("general counsel", Papel.PONTE),
    ("gerente juridico", Papel.PONTE),
    ("gerente juridica", Papel.PONTE),
    ("coordenador juridico", Papel.PONTE),
    ("coordenadora juridica", Papel.PONTE),
    ("legal counsel", Papel.PONTE),
    ("advogado interno", Papel.PONTE),
    ("advogada interna", Papel.PONTE),
    ("socio-fundador", Papel.DECISOR),
    ("socia-fundadora", Papel.DECISOR),
    ("cofundador", Papel.DECISOR),
    ("cofundadora", Papel.DECISOR),
    ("co-fundador", Papel.DECISOR),
    ("co-fundadora", Papel.DECISOR),
    ("fundador", Papel.DECISOR),
    ("fundadora", Papel.DECISOR),
    ("managing director", Papel.DECISOR),
    ("country manager", Papel.DECISOR),
    ("chief executive officer", Papel.DECISOR),
    ("ceo", Papel.DECISOR),
    ("coo", Papel.DECISOR),
    ("cfo", Papel.DECISOR),
    ("cto", Papel.DECISOR),
    ("cmo", Papel.DECISOR),
    ("vice-presidente", Papel.DECISOR),
    ("vice-presidenta", Papel.DECISOR),
    ("presidente", Papel.DECISOR),
    ("presidenta", Papel.DECISOR),
    ("vp", Papel.DECISOR),
    ("conselheiro", Papel.DECISOR),
    ("conselheira", Papel.DECISOR),
    ("diretor", Papel.DECISOR),
    ("diretora", Papel.DECISOR),
    ("superintendente", Papel.DECISOR),
    ("socio", Papel.DECISOR),
    ("socia", Papel.DECISOR),
    ("head", Papel.DECISOR),
    ("gerente", Papel.PONTE),
    ("coordenador", Papel.PONTE),
    ("coordenadora", Papel.PONTE),
)

# 4. Siglas que mudam de sentido conforme o contexto: MD (managing director ou
# médico), PM (product manager ou Polícia Militar), Sr. (sênior ou senhor).
SIGLAS_AMBIGUAS: tuple[str, ...] = ("md", "pm", "sr")

# 5. Função ou organização.
FUNCOES: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("magistratura_mp", (
        "juiz", "juiza", "desembargador", "desembargadora",
        "promotor", "promotora", "procurador", "procuradora",
        "defensor publico", "defensora publica", "delegado", "delegada",
    )),
    ("escritorio", ("sociedade de advogados", "advogados", "escritorio")),
    ("juridico", ("juridico", "juridica", "legal", "advogado", "advogada", "counsel")),
    ("academia", ("professor", "professora", "docente", "pesquisador", "pesquisadora")),
)


@dataclass(frozen=True)
class ClassificacaoPapel:
    papel: Papel
    passo: Passo
    termo: str | None
    funcoes: frozenset[str]
    havia_ex: bool


def _funcoes(texto: str) -> frozenset[str]:
    return frozenset(nome for nome, termos in FUNCOES if any(casa(t, texto) for t in termos))


def classificar_papel(cargo: str | None) -> ClassificacaoPapel:
    if not cargo or not cargo.strip():
        return ClassificacaoPapel(Papel.INDEFINIDO, Passo.NENHUM, None, frozenset(), False)
    atual, havia_ex = remover_ex(normalizar_regra(cargo))
    funcoes = _funcoes(atual)
    limpo = atual.strip(" |")

    papel_ancora = ANCORAS.get(limpo)
    if papel_ancora is not None:
        return ClassificacaoPapel(papel_ancora, Passo.ANCORA, limpo, funcoes, havia_ex)

    piso = primeiro_que_casa(PISO, atual)
    if piso is not None:
        return ClassificacaoPapel(Papel.NAO_DECISOR, Passo.PISO, piso, funcoes, havia_ex)

    for frase, papel in FRASES:
        if casa(frase, atual):
            return ClassificacaoPapel(papel, Passo.FRASE, frase, funcoes, havia_ex)

    sigla = primeiro_que_casa(SIGLAS_AMBIGUAS, atual)
    if sigla is not None:
        return ClassificacaoPapel(Papel.A_CLASSIFICAR, Passo.SIGLA, sigla, funcoes, havia_ex)

    if funcoes:
        return ClassificacaoPapel(Papel.INDEFINIDO, Passo.FUNCAO, None, funcoes, havia_ex)
    return ClassificacaoPapel(Papel.INDEFINIDO, Passo.NENHUM, None, funcoes, havia_ex)
