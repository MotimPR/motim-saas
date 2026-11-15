"""País de residência declarado no trecho, em código ISO de duas letras.

Decisão de 13/11/2026 (decisão 5): quem mora no exterior entra, com o país como
rótulo. Universo fechado não inventa: país fora da tabela fica nulo.

Regras:
- Só a localização declarada conta: o campo de localidade ("Localidade: X",
  "Location: X", "baseado em X") ou um segmento de localidade no formato do
  LinkedIn ("São Paulo, São Paulo, Brasil"). Uma pós no exterior ou uma
  empresa estrangeira no resto do trecho não dizem onde a pessoa mora.
- A localização se lê do fim para o começo: país, depois estado, depois
  cidade. Sigla de estado de duas letras só vale como Brasil no fim do campo.
  Nome de estado nunca é procurado em texto livre.
- "Universidade de São Paulo" (e as outras grafias da escola) não é cidade:
  sai do campo antes de procurar cidade.
- "Região de", "Grande" e "Região Metropolitana" são região: a cidade dentro
  delas ainda dá o país.
- As tabelas são HIPÓTESE até a F0 medir: a Brave pode trazer outro formato.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from motim_crawler.normalizacao import normalizar_regra

PAISES: dict[str, str] = {
    "brasil": "BR", "brazil": "BR",
    "estados unidos": "US", "united states": "US", "united states of america": "US", "eua": "US", "usa": "US",
    "reino unido": "GB", "united kingdom": "GB", "inglaterra": "GB", "england": "GB", "escocia": "GB",
    "scotland": "GB",
    "portugal": "PT", "espanha": "ES", "spain": "ES", "espana": "ES", "franca": "FR", "france": "FR",
    "alemanha": "DE", "germany": "DE", "deutschland": "DE", "suica": "CH", "switzerland": "CH",
    "italia": "IT", "italy": "IT", "holanda": "NL", "paises baixos": "NL", "netherlands": "NL",
    "belgica": "BE", "belgium": "BE", "luxemburgo": "LU", "luxembourg": "LU", "irlanda": "IE", "ireland": "IE",
    "canada": "CA", "argentina": "AR", "chile": "CL", "uruguai": "UY", "uruguay": "UY", "paraguai": "PY",
    "paraguay": "PY", "colombia": "CO", "peru": "PE", "mexico": "MX", "japao": "JP", "japan": "JP",
    "china": "CN", "singapura": "SG", "singapore": "SG", "emirados arabes unidos": "AE",
    "united arab emirates": "AE", "australia": "AU", "israel": "IL", "india": "IN",
}

CIDADES: dict[str, str] = {
    "sao paulo": "BR", "rio de janeiro": "BR", "brasilia": "BR", "belo horizonte": "BR", "curitiba": "BR",
    "porto alegre": "BR", "campinas": "BR", "recife": "BR", "salvador": "BR", "fortaleza": "BR",
    "florianopolis": "BR", "goiania": "BR", "ribeirao preto": "BR", "santos": "BR", "barueri": "BR",
    "new york": "US", "nova york": "US", "nova iorque": "US", "miami": "US", "boston": "US", "chicago": "US",
    "washington": "US", "london": "GB", "londres": "GB", "paris": "FR", "lisboa": "PT", "lisbon": "PT",
    "madrid": "ES", "madri": "ES", "barcelona": "ES", "zurich": "CH", "zurique": "CH", "genebra": "CH",
    "geneva": "CH", "frankfurt": "DE", "berlim": "DE", "berlin": "DE", "munique": "DE", "munich": "DE",
    "dubai": "AE", "buenos aires": "AR", "toronto": "CA", "toquio": "JP", "tokyo": "JP", "hong kong": "HK",
}

SIGLAS_ESTADO_BR: frozenset[str] = frozenset({
    "ac", "al", "ap", "am", "ba", "ce", "df", "es", "go", "ma", "mt", "ms", "mg", "pa", "pb", "pr", "pe",
    "pi", "rj", "rn", "rs", "ro", "rr", "sc", "sp", "se", "to",
})

# Escola e instituição com nome de cidade: não é cidade.
_INSTITUICAO = re.compile(
    r"(?<![a-z0-9])(?:universidade|university|faculdade|faculty|escola|school|instituto|fundacao)"
    r"(?:\s+(?:de|da|do|of))?\s+sao\s+paulo(?![a-z0-9])"
)
_USP = re.compile(r"(?<![a-z0-9])usp(?![a-z0-9])")

# Campo de localidade declarado, até o próximo separador.
_CAMPO = re.compile(
    r"(?<![a-z0-9])(?:localidade|localizacao|location|baseado em|baseada em|based in|reside em|residente em|"
    r"mora em|lives in)\s*:?\s*([^|;·•\n]+)"
)
_SEPARADOR_SEGMENTO = re.compile(r"[|;·•\n]")
# Segmento que fala de formação ou emprego não é localidade.
_NAO_LOCALIDADE = re.compile(
    r"(?<![a-z0-9])(?:universidade|university|faculdade|escola|school|college|instituto|mestrado|master|"
    r"ll\.?m|mba|doutorado|phd|graduacao|bacharel|pos-graduacao|diretor|diretora|ceo|socio|socia|advogado|"
    r"advogada|gerente|head)(?![a-z0-9])"
)
_REGIAO = re.compile(
    r"^(?:regiao metropolitana de|regiao metropolitana do|regiao de|regiao do|grande|greater|area metropolitana de)\s+"
    r"|\s+(?:e regiao|area|metropolitan area|metro area|region|metropolitan region)$"
)


@dataclass(frozen=True)
class Pais:
    iso: str
    # O termo da localização que decidiu (país, sigla de estado ou cidade).
    termo: str
    # De onde saiu: o campo declarado ou o segmento de localidade.
    origem: str


def _limpar_parte(parte: str) -> str:
    anterior = None
    parte = parte.strip(" .()-")
    while anterior != parte:
        anterior = parte
        parte = _REGIAO.sub("", parte).strip(" .()-")
    return parte


def _ler_do_fim(campo: str) -> tuple[str, str] | None:
    """País, depois sigla de estado, depois cidade, do fim do campo para o começo."""
    campo = _USP.sub(" ", _INSTITUICAO.sub(" ", campo))
    partes = [_limpar_parte(p) for p in campo.split(",")]
    partes = [p for p in partes if p]
    if not partes:
        return None
    for parte in reversed(partes):
        if parte in PAISES:
            return PAISES[parte], parte
    if partes[-1] in SIGLAS_ESTADO_BR and len(partes) > 1:
        return "BR", partes[-1]
    for parte in reversed(partes):
        if parte in CIDADES:
            return CIDADES[parte], parte
    return None


def pais_do_trecho(trecho: str | None) -> Pais | None:
    """O país declarado no trecho, ou None (não coberto)."""
    if not trecho:
        return None
    normalizado = normalizar_regra(trecho)
    for casou in _CAMPO.finditer(normalizado):
        achado = _ler_do_fim(casou.group(1))
        if achado is not None:
            return Pais(achado[0], achado[1], "campo")
    for segmento in _SEPARADOR_SEGMENTO.split(normalizado):
        segmento = segmento.strip()
        if segmento.count(",") < 1 or _NAO_LOCALIDADE.search(segmento):
            continue
        ultima = _limpar_parte(segmento.rsplit(",", 1)[1])
        if ultima in PAISES:
            return Pais(PAISES[ultima], ultima, "segmento")
    return None
