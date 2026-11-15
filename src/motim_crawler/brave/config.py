"""Leitura do ``config/brave.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da CLI, de ``MOTIM_BRAVE_CONFIG`` e do
``config/brave.toml`` na raiz do repositório. Os limites da API e a cota do
mês são provisórios até a conferência na documentação e no plano da Brave.
"""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

VARIAVEL_CONFIG = "MOTIM_BRAVE_CONFIG"
# src/motim_crawler/brave/config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "brave.toml"


class ErroConfigBrave(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigApi:
    count_max: int
    offset_max: int
    intervalo_minimo_segundos: float
    timeout_segundos: float


@dataclass(frozen=True)
class ConfigSondagem:
    amostra: int
    teto_chamadas: int


@dataclass(frozen=True)
class ConfigBrave:
    api: ConfigApi
    cota_mensal: int
    sondagem: ConfigSondagem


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
        raise ErroConfigBrave(f"falta a seção [{nome}]")
    faltam = chaves - set(secao)
    sobram = set(secao) - chaves
    if faltam:
        raise ErroConfigBrave(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigBrave(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def _inteiro(secao: dict[str, Any], nome: str, *, minimo: int) -> int:
    valor = secao[nome]
    if not isinstance(valor, int) or isinstance(valor, bool) or valor < minimo:
        raise ErroConfigBrave(f"{nome} precisa ser um inteiro maior ou igual a {minimo}")
    return valor


def _numero(secao: dict[str, Any], nome: str, *, positivo: bool) -> float:
    valor = secao[nome]
    if not isinstance(valor, (int, float)) or isinstance(valor, bool) or valor < 0 or (positivo and valor == 0):
        raise ErroConfigBrave(f"{nome} precisa ser um número {'positivo' if positivo else 'maior ou igual a zero'}")
    return float(valor)


def carregar_config(caminho: Path | str | None = None) -> ConfigBrave:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigBrave(f"configuração da Brave não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigBrave(f"configuração da Brave ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"api", "plano", "sondagem"}
    if sobram:
        raise ErroConfigBrave(f"seções desconhecidas: {', '.join(sorted(sobram))}")

    a = _secao(dados, "api", {"count_max", "offset_max", "intervalo_minimo_segundos", "timeout_segundos"})
    api = ConfigApi(
        count_max=_inteiro(a, "count_max", minimo=1),
        offset_max=_inteiro(a, "offset_max", minimo=0),
        intervalo_minimo_segundos=_numero(a, "intervalo_minimo_segundos", positivo=False),
        timeout_segundos=_numero(a, "timeout_segundos", positivo=True),
    )
    c = _secao(dados, "plano", {"cota_mensal"})
    s = _secao(dados, "sondagem", {"amostra", "teto_chamadas"})
    return ConfigBrave(
        api=api,
        cota_mensal=_inteiro(c, "cota_mensal", minimo=0),
        sondagem=ConfigSondagem(amostra=_inteiro(s, "amostra", minimo=1),
                                teto_chamadas=_inteiro(s, "teto_chamadas", minimo=1)),
    )
