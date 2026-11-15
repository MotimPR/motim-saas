"""Duas formas de normalizar texto.

- ``normalizar_regra``: para casar termos. Tira acento e caixa e PRESERVA os
  separadores (traço, barra, barra vertical, vírgula), porque o "ex-" e a
  divisão entre cargos dependem deles.
- ``normalizar_chave``: para a chave canônica. Tira acento e caixa e troca
  todo separador por um espaço, sem colar palavras: "Souza-Lima" vira
  "souza lima", nunca "souzalima".

O nome passa por ``normalizar_nome``, que tira ruído por lista fechada
(tratamento, pós-nominais, número da OAB) e mantém Filho, Júnior, Neto e
Sobrinho, que distinguem pessoas da mesma família.

A empresa passa por ``normalizar_empresa``, a chave canônica usada para
contar pessoas da mesma empresa por leva.
"""

from __future__ import annotations

import re
import unicodedata

# Variações de traço e espaço que viram a forma simples.
_TRACOS = str.maketrans({
    "\u2010": "-", "\u2011": "-", "\u2012": "-", "\u2013": "-",
    "\u2014": "-", "\u2015": "-", "\u2212": "-",
    "\u00a0": " ", "\u2007": " ", "\u202f": " ",
})

_ESPACOS = re.compile(r"\s+")
_NAO_ALFANUMERICO = re.compile(r"[^a-z0-9]+")


def sem_acento(texto: str) -> str:
    decomposto = unicodedata.normalize("NFKD", texto)
    return "".join(c for c in decomposto if not unicodedata.combining(c))


def normalizar_regra(texto: str) -> str:
    """Sem acento, minúsculo, separadores preservados, espaços colapsados."""
    t = sem_acento(texto.translate(_TRACOS)).casefold()
    return _ESPACOS.sub(" ", t).strip()


def normalizar_chave(texto: str) -> str:
    """Sem acento, minúsculo, cada separador vira um espaço (tokens preservados)."""
    t = sem_acento(texto.translate(_TRACOS)).casefold()
    return _NAO_ALFANUMERICO.sub(" ", t).strip()


# Ruído do nome, por lista fechada.
_TRATAMENTOS = frozenset({"dr", "dra", "sr", "sra", "prof", "profa", "exmo", "exma"})
_POS_NOMINAIS = frozenset({"mba", "phd", "msc", "llm", "ll m", "cfa", "cpa"})
_OAB = re.compile(r"\bOAB\s*[/\-]?\s*[A-Za-z]{0,2}\s*[\d.\-]*", re.IGNORECASE)
# Sufixos de família que ficam. "Jr" vira "junior" para casar as duas grafias.
_SUFIXOS_FAMILIA = {"filho": "filho", "junior": "junior", "jr": "junior", "neto": "neto", "sobrinho": "sobrinho"}


def normalizar_nome(nome: str) -> str:
    """Forma canônica e legível do nome, para casamento (nunca identidade)."""
    sem_oab = _OAB.sub(" ", nome)
    # Pós-nominais com ponto ("LL.M.") colam antes de virar token.
    sem_oab = re.sub(r"\bLL\.?\s?M\.?", " llm ", sem_oab, flags=re.IGNORECASE)
    tokens = normalizar_chave(sem_oab).split()
    while tokens and tokens[0] in _TRATAMENTOS:
        tokens.pop(0)
    saida = []
    for token in tokens:
        if token in _POS_NOMINAIS or token == "oab":
            continue
        saida.append(_SUFIXOS_FAMILIA.get(token, token))
    return " ".join(saida)


# Forma societária no fim do nome da empresa, por lista fechada. "S.A." e
# "S/A" viram os tokens "s a" e saem juntos.
_FORMAS_SOCIETARIAS = frozenset({"sa", "ltda", "ltd", "eireli", "epp", "inc", "llc", "plc", "corp"})


def normalizar_empresa(empresa: str | None) -> str | None:
    """Chave canônica da empresa, para contar pessoas por empresa.

    Tira acento, caixa, pontuação e a forma societária do fim ("Alfa S.A.",
    "ALFA SA" e "Alfa Ltda." viram "alfa"). Empresa vazia ou só com forma
    societária volta como None: empresa desconhecida.
    """
    if empresa is None:
        return None
    tokens = normalizar_chave(empresa).split()
    while tokens:
        if tokens[-1] in _FORMAS_SOCIETARIAS:
            tokens.pop()
        elif tokens[-2:] == ["s", "a"]:
            del tokens[-2:]
        else:
            break
    return " ".join(tokens) or None


# Empresa que não distingue ninguém ("balde"): conta como sem empresa para a
# chave canônica, senão homônimos "autônomos" virariam a mesma pessoa.
EMPRESAS_BALDE = frozenset({
    "autonomo", "autonoma", "confidencial", "self employed", "freelancer", "freelance",
    "linkedin", "nenhuma", "n a", "na", "desempregado", "desempregada",
})


def empresa_para_chave(empresa: str | None) -> str | None:
    """Chave canônica da empresa para casar pessoas, ou None (desconhecida ou balde)."""
    chave = normalizar_empresa(empresa)
    if chave is None or chave in EMPRESAS_BALDE:
        return None
    return chave


def chave_canonica(nome: str | None, empresa: str | None) -> str | None:
    """Nome normalizado com a empresa canônica: sinal de casamento, nunca identidade.

    Sem empresa, sem canônica: nenhum par mais fraco (só o nome) entra no
    lugar. Nome com menos de dois termos úteis também não gera chave.
    """
    if not nome:
        return None
    nome_normalizado = normalizar_nome(nome)
    if len(nome_normalizado.split()) < 2:
        return None
    empresa_chave = empresa_para_chave(empresa)
    if empresa_chave is None:
        return None
    return f"{nome_normalizado}|{empresa_chave}"


def dobrar(texto: str) -> str:
    """Sem acento e minúsculo, caractere a caractere, com o MESMO comprimento.

    Serve para achar um termo e devolver o trecho original na mesma posição
    (cortar cláusulas, mascarar o nome). Não colapsa espaços, ao contrário de
    ``normalizar_regra``; quem usa casa com ``\\s+`` no padrão.
    """
    saida = []
    for c in texto.translate(_TRACOS):
        base = sem_acento(c)[:1] or c
        minuscula = base.lower()
        saida.append(minuscula if len(minuscula) == 1 else base)
    return "".join(saida)
