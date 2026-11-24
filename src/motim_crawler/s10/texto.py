"""Texto do S10: chaves de nome e de URL, veículo e valor em dinheiro."""

from __future__ import annotations

import re
import unicodedata
from urllib.parse import urlsplit

_NAO_ALFANUMERICO = re.compile(r"[^a-z0-9]+")
_ESPACOS = re.compile(r"\s+")
_TAG = re.compile(r"<[^>]+>")


def plano(texto: str) -> str:
    """Minúsculo, sem acento e com um espaço só. É o texto que as regras leem."""
    decomposto = unicodedata.normalize("NFKD", texto or "")
    sem_acento = "".join(c for c in decomposto if not unicodedata.combining(c))
    return _ESPACOS.sub(" ", sem_acento.lower()).strip()


def nome_chave(nome: str) -> str:
    """A chave do nome da empresa: a mesma de ``banco_central.s10_nome_chave``."""
    return _NAO_ALFANUMERICO.sub("", plano(nome))


def url_chave(url: str) -> str:
    """Host e caminho, sem esquema, sem ``www``, sem parâmetros e sem barra final."""
    try:
        partes = urlsplit(url.strip())
    except ValueError:
        return url.strip().lower()
    host = (partes.hostname or "").lower().removeprefix("www.")
    caminho = partes.path.rstrip("/")
    # O Google News identifica a matéria por um parâmetro, não pelo caminho.
    extra = f"?{partes.query}" if host == "news.google.com" and partes.query else ""
    return f"{host}{caminho}{extra}"


def fonte_do_veiculo(veiculo: str) -> str:
    """O nome do veículo no vocabulário de fonte do contrato: ``portal_<nome>``."""
    slug = re.sub(r"[^a-z0-9]+", "_", plano(veiculo)).strip("_")
    return f"portal_{slug}" if slug else "portal_desconhecido"


def sem_html(texto: str, limite: int = 500) -> str:
    """Texto sem marcação, com um espaço só, cortado no limite."""
    limpo = _ESPACOS.sub(" ", _TAG.sub(" ", texto or "")).strip()
    for entidade, valor in (("&amp;", "&"), ("&quot;", '"'), ("&#8217;", "'"), ("&#8220;", '"'), ("&#8221;", '"'),
                            ("&nbsp;", " "), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">")):
        limpo = limpo.replace(entidade, valor)
    return limpo[:limite].strip()


_MULTIPLICADOR = {"mil": 1e3, "mi": 1e6, "milhao": 1e6, "milhoes": 1e6, "mm": 1e6,
                  "bi": 1e9, "bilhao": 1e9, "bilhoes": 1e9}
_MOEDA = {"r$": "BRL", "us$": "USD", "u$s": "USD", "usd": "USD", "eur": "EUR", "€": "EUR"}
_VALOR = re.compile(
    r"(r\$|us\$|u\$s|usd|eur|€)\s*([0-9][0-9\.,]*)\s*(milhoes|milhao|bilhoes|bilhao|mil|mi|mm|bi)\b")


def _numero(bruto: str) -> float | None:
    bruto = bruto.strip(".,")
    if not bruto:
        return None
    if "," in bruto:
        bruto = bruto.replace(".", "").replace(",", ".")
    elif bruto.count(".") == 1 and len(bruto.split(".")[1]) == 3:
        bruto = bruto.replace(".", "")  # 1.200 é mil e duzentos, não 1,2
    try:
        return float(bruto)
    except ValueError:
        return None


def valor_em_dinheiro(texto: str) -> tuple[float, str] | None:
    """O primeiro valor com moeda e ordem de grandeza do texto: (valor, moeda)."""
    achado = _VALOR.search(plano(texto))
    if not achado:
        return None
    numero = _numero(achado.group(2))
    if numero is None:
        return None
    return numero * _MULTIPLICADOR[achado.group(3)], _MOEDA[achado.group(1)]
