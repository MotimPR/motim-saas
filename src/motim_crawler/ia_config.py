"""Leitura do ``config/ia.toml`` (versionado, lido com tomllib).

Decisão 25 (15/11/2026): Claude pela API paga da Anthropic, o modelo mais
barato que der conta, com o custo medido por rodada. O modelo vem daqui, com
o selo do número ("hipótese" até a medição). A chave da API não mora aqui:
vem de ``MOTIM_ANTHROPIC_TOKEN``.

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da CLI, de ``MOTIM_IA_CONFIG`` e do ``config/ia.toml`` na
raiz do repositório. Nada é lido na importação do módulo.
"""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path

VARIAVEL_CONFIG = "MOTIM_IA_CONFIG"
# src/motim_crawler/ia_config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[2] / "config" / "ia.toml"

# Selos aceitos, os mesmos da regra de números do vault.
SELOS = ("hipótese", "medido", "decisão")


class ErroConfigIA(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigIA:
    modelo: str
    selo: str


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def carregar_config(caminho: Path | str | None = None) -> ConfigIA:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigIA(f"configuração da IA não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigIA(f"configuração da IA ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"modelo"}
    if sobram:
        raise ErroConfigIA(f"seções desconhecidas: {', '.join(sorted(sobram))}")
    secao = dados.get("modelo")
    if not isinstance(secao, dict):
        raise ErroConfigIA("falta a seção [modelo]")
    chaves = {"nome", "selo"}
    faltam, desconhecidas = chaves - set(secao), set(secao) - chaves
    if faltam:
        raise ErroConfigIA(f"[modelo] sem as chaves: {', '.join(sorted(faltam))}")
    if desconhecidas:
        raise ErroConfigIA(f"[modelo] com chaves desconhecidas: {', '.join(sorted(desconhecidas))}")
    nome, selo = secao["nome"], secao["selo"]
    if not isinstance(nome, str) or not nome.strip() or any(c.isspace() or ord(c) < 33 for c in nome.strip()):
        raise ErroConfigIA("nome do modelo precisa ser texto sem espaço (ex.: claude-haiku-5-5)")
    if selo not in SELOS:
        raise ErroConfigIA(f"selo precisa ser um de: {', '.join(SELOS)}")
    return ConfigIA(modelo=nome.strip(), selo=selo)
