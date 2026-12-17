"""Que tipo de link é este (MOT-483; PRD do SaaS, funcionalidade 6): a matéria no veículo, ou outra coisa.

A regra mora em ``tipos_de_link.json``, ao lado deste arquivo, e a tela do app lê o mesmo arquivo
(``app/src/links/tiposDeLink.ts``): uma regra só para a carga e para a tela. O host casa sem ``www.``, igual ao
domínio da lista ou como subdomínio dele.

- ``drive`` (Drive, Dropbox, OneDrive e afins) e ``encurtador`` (bit.ly e afins) não servem para cruzar com as fontes
  das IAs: a carga recusa como matéria e pede o link do veículo;
- ``rede_social`` é o post do veículo divulgando a matéria: entra, com a marca na tela;
- o resto é ``materia``.
"""

from __future__ import annotations

import json
from functools import cache
from pathlib import Path

from motim_crawler.geo.mencao import dominio_casa, dominio_de

ARQUIVO = Path(__file__).with_name("tipos_de_link.json")
TIPOS = ("drive", "encurtador", "rede_social")
RECUSADOS = ("drive", "encurtador")
MATERIA = "materia"


@cache
def regra() -> dict[str, tuple[str, ...]]:
    dados = json.loads(ARQUIVO.read_text(encoding="utf-8"))
    return {t: tuple(d.lower() for d in dados[t]) for t in TIPOS}


def tipo_de_link(url: str) -> str:
    """``drive``, ``encurtador``, ``rede_social`` ou ``materia``. URL sem host é ``materia``: quem recusa URL torta é
    a validação da carga, não esta regra."""
    host = dominio_de(url)
    if not host:
        return MATERIA
    for tipo, dominios in regra().items():
        if dominio_casa(host, dominios):
            return tipo
    return MATERIA


def recusado(url: str) -> bool:
    return tipo_de_link(url) in RECUSADOS
