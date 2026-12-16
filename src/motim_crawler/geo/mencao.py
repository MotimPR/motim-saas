"""Acha a marca e os concorrentes numa resposta, por regra, sem IA.

Três leituras por resposta, que não se somam:
- a marca é mencionada no texto, e em que lugar entre as marcas do pool;
- o domínio da marca está entre as fontes que a IA consultou;
- o domínio da marca está entre as fontes que a IA citou no texto.

"Recomendada" e o tom não saem daqui: dependem de leitura, e entram com a
classificação por modelo, com revisão manual de uma amostra (plano, seção 5).

O casamento é por palavra inteira. Apelido comum casa sem diferença de caixa
nem de acento; apelido exato casa como escrito.
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass
from functools import lru_cache
from urllib.parse import urlsplit

from motim_crawler.geo.pool import Nome, Pool

_LETRA = "0-9A-Za-zÀ-ÖØ-öø-ÿ"


@lru_cache(maxsize=8192)
def _normalizar_caractere(caractere: str) -> str:
    base = unicodedata.normalize("NFD", caractere)
    sem_marca = "".join(c for c in base if unicodedata.category(c) != "Mn")
    return (sem_marca or caractere)[0].lower() if len(sem_marca) != 1 else sem_marca.lower()


@lru_cache(maxsize=64)
def normalizar(texto: str) -> str:
    """Minúsculas e sem acento, com o mesmo número de caracteres do original.

    Com memória: a mesma resposta é normalizada uma vez por marca do pool, e o painel lê todas as rodadas.
    """
    return "".join(map(_normalizar_caractere, texto))


def dominio_de(url: str) -> str:
    """O host da URL, em minúsculas e sem ``www.``; vazio se a URL não tiver host."""
    try:
        host = urlsplit(url.strip()).hostname or ""
    except ValueError:
        return ""
    host = host.lower().rstrip(".")
    return host[4:] if host.startswith("www.") else host


def dominio_casa(host: str, dominios: tuple[str, ...]) -> bool:
    return any(host == d or host.endswith("." + d) for d in dominios)


def _padrao(apelido: str) -> re.Pattern[str]:
    return re.compile(rf"(?<![{_LETRA}]){re.escape(apelido)}(?![{_LETRA}])")


def posicoes(texto: str, nome: Nome) -> list[int]:
    """As posições, em caracteres, de cada menção do nome no texto, sem contar duas vezes o mesmo trecho."""
    return [inicio for inicio, _ in trechos(texto, nome)]


def trechos(texto: str, nome: Nome) -> list[tuple[int, int]]:
    """Início e fim de cada menção do nome no texto em NFC, com a mesma regra de ``posicoes``."""
    trechos: set[tuple[int, int]] = set()
    # Acento decomposto (NFD) vira o caractere composto, para casar com o apelido escrito no pool.
    texto = unicodedata.normalize("NFC", texto)
    plano = normalizar(texto)
    for apelido in nome.apelidos:
        trechos.update(m.span() for m in _padrao(normalizar(apelido)).finditer(plano))
    for apelido in nome.apelidos_exatos:
        trechos.update(m.span() for m in _padrao(apelido).finditer(texto))
    # "Agência Motim" casa o apelido longo e o curto: é uma menção só. O trecho que começa antes vence.
    achados, fim_anterior = [], -1
    for inicio, fim in sorted(trechos, key=lambda t: (t[0], -t[1])):
        if inicio >= fim_anterior:
            achados.append((inicio, fim))
            fim_anterior = fim
    return achados


@dataclass(frozen=True)
class Mencao:
    nome: str
    papel: str  # "marca" ou "concorrente"
    ocorrencias: int
    posicao: int | None  # 1 para a primeira marca a aparecer no texto; None se não aparece
    nas_fontes: bool
    citada: bool

    def como_dict(self) -> dict[str, object]:
        return {"nome": self.nome, "papel": self.papel, "ocorrencias": self.ocorrencias,
                "posicao": self.posicao, "nas_fontes": self.nas_fontes, "citada": self.citada}


def ler_mencoes(texto: str, fontes: list[dict[str, object]], pool: Pool) -> list[Mencao]:
    """A marca primeiro, depois os concorrentes na ordem do pool. ``fontes`` são as da resposta gravada."""
    nomes = [(pool.marca, "marca"), *((c, "concorrente") for c in pool.concorrentes)]
    primeira = {n.nome: (posicoes(texto, n) or [None]) for n, _ in nomes}
    ordem = sorted((p[0], nome) for nome, p in primeira.items() if p[0] is not None)
    lugar = {nome: i for i, (_, nome) in enumerate(ordem, 1)}
    # O domínio gravado vence o da URL: no Gemini a URL é um redirecionador do Google.
    hosts = [(str(f.get("dominio") or dominio_de(str(f.get("url", "")))), bool(f.get("citada"))) for f in fontes]
    saida = []
    for nome, papel in nomes:
        achadas = [p for p in primeira[nome.nome] if p is not None]
        saida.append(Mencao(
            nome=nome.nome, papel=papel, ocorrencias=len(achadas), posicao=lugar.get(nome.nome),
            nas_fontes=any(dominio_casa(h, nome.dominios) for h, _ in hosts if h),
            citada=any(dominio_casa(h, nome.dominios) for h, citada in hosts if h and citada)))
    return saida
