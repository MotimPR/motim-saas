"""Leitura do ``config/hubspot.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro: um erro de digitação
não pode virar padrão calado. O caminho vem, nesta ordem, do argumento da CLI,
de ``MOTIM_HUBSPOT_CONFIG`` e do ``config/hubspot.toml`` na raiz do repositório.
"""

from __future__ import annotations

import os
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

VARIAVEL_CONFIG = "MOTIM_HUBSPOT_CONFIG"
# src/motim_crawler/hubspot/config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "hubspot.toml"

_NOME_PROPRIEDADE = re.compile(r"^[a-z0-9_]+$")


class ErroConfigHubSpot(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigExclusoes:
    horas_validade: int
    piso_empresas: int
    estagios_cliente: frozenset[str]
    propriedades_cliente: tuple[str, ...]
    propriedades_ex_cliente: tuple[str, ...]
    estagios_fechados: frozenset[str]


@dataclass(frozen=True)
class ConfigAbordagem:
    propriedades_linkedin: tuple[str, ...]
    propriedade_linkedin_gravar: str
    # Vazia: a origem não é gravada no contato, só no nome do negócio.
    propriedade_origem: str
    valor_origem: str
    pipeline: str
    estagio: str


@dataclass(frozen=True)
class ConfigHubSpot:
    exclusoes: ConfigExclusoes
    abordagem: ConfigAbordagem


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def _secao(dados: dict[str, Any], nome: str, chaves: set[str]) -> dict[str, Any]:
    secao = dados.get(nome)
    if not isinstance(secao, dict):
        raise ErroConfigHubSpot(f"falta a seção [{nome}]")
    faltam = chaves - set(secao)
    sobram = set(secao) - chaves
    if faltam:
        raise ErroConfigHubSpot(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigHubSpot(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def _inteiro_positivo(secao: dict[str, Any], nome: str) -> int:
    valor = secao[nome]
    if not isinstance(valor, int) or isinstance(valor, bool) or valor <= 0:
        raise ErroConfigHubSpot(f"{nome} precisa ser um inteiro positivo")
    return valor


def _texto(secao: dict[str, Any], nome: str, *, vazio: bool = False) -> str:
    valor = secao[nome]
    if not isinstance(valor, str) or (not vazio and not valor.strip()):
        raise ErroConfigHubSpot(f"{nome} precisa ser um texto{' ' if vazio else ' não vazio'}")
    return valor.strip()


def _propriedade(secao: dict[str, Any], nome: str, *, vazio: bool = False) -> str:
    valor = _texto(secao, nome, vazio=vazio)
    if valor and not _NOME_PROPRIEDADE.match(valor):
        raise ErroConfigHubSpot(f"{nome}: nome interno de propriedade fora do formato ({valor!r})")
    return valor


def _lista(secao: dict[str, Any], nome: str, *, propriedade: bool = False) -> tuple[str, ...]:
    valor = secao[nome]
    if not isinstance(valor, list) or not valor or not all(isinstance(v, str) and v.strip() for v in valor):
        raise ErroConfigHubSpot(f"{nome} precisa ser uma lista não vazia de textos")
    itens = tuple(v.strip() for v in valor)
    if len(set(itens)) != len(itens):
        raise ErroConfigHubSpot(f"{nome} tem valor repetido")
    if propriedade and not all(_NOME_PROPRIEDADE.match(v) for v in itens):
        raise ErroConfigHubSpot(f"{nome}: nome interno de propriedade fora do formato")
    return itens


def carregar_config(caminho: Path | str | None = None) -> ConfigHubSpot:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigHubSpot(f"configuração do HubSpot não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigHubSpot(f"configuração do HubSpot ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"exclusoes", "abordagem"}
    if sobram:
        raise ErroConfigHubSpot(f"seções desconhecidas: {', '.join(sorted(sobram))}")

    e = _secao(dados, "exclusoes", {"horas_validade", "piso_empresas", "estagios_cliente", "propriedades_cliente",
                                     "propriedades_ex_cliente", "estagios_fechados"})
    exclusoes = ConfigExclusoes(
        horas_validade=_inteiro_positivo(e, "horas_validade"),
        piso_empresas=_inteiro_positivo(e, "piso_empresas"),
        estagios_cliente=frozenset(v.lower() for v in _lista(e, "estagios_cliente")),
        propriedades_cliente=_lista(e, "propriedades_cliente", propriedade=True),
        propriedades_ex_cliente=_lista(e, "propriedades_ex_cliente", propriedade=True),
        estagios_fechados=frozenset(_lista(e, "estagios_fechados")),
    )

    a = _secao(dados, "abordagem", {"propriedades_linkedin", "propriedade_linkedin_gravar", "propriedade_origem",
                                     "valor_origem", "pipeline", "estagio"})
    abordagem = ConfigAbordagem(
        propriedades_linkedin=_lista(a, "propriedades_linkedin", propriedade=True),
        propriedade_linkedin_gravar=_propriedade(a, "propriedade_linkedin_gravar"),
        propriedade_origem=_propriedade(a, "propriedade_origem", vazio=True),
        valor_origem=_texto(a, "valor_origem"),
        pipeline=_texto(a, "pipeline"),
        estagio=_texto(a, "estagio"),
    )
    if abordagem.propriedade_linkedin_gravar not in abordagem.propriedades_linkedin:
        raise ErroConfigHubSpot("propriedade_linkedin_gravar precisa estar em propriedades_linkedin")
    if abordagem.estagio in exclusoes.estagios_fechados:
        raise ErroConfigHubSpot("o estágio do negócio criado na abordagem não pode ser um estágio fechado")
    return ConfigHubSpot(exclusoes, abordagem)
