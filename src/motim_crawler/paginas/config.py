"""Leitura do ``config/paginas.toml`` (versionado, lido com tomllib).

Decisões 27 e 28 (15/11/2026):

- 27: a busca de páginas fora do LinkedIn fica DESLIGADA até a F0 mostrar
  que o trecho da busca não basta para provar a formação. Desligada, a CLI
  nem cria o cliente: nenhuma chamada sai, nem com ``--fonte pagina_web``,
  e a etapa de enriquecimento roda só com o resto.
- 28: o User-Agent leva a URL de uma página do site da Motim que explica o
  crawler e como pedir para sair, sem e-mail pessoal. Enquanto a página não
  existir, a URL fica ``"a definir"`` e ligar a busca é recusado.

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da CLI, de ``MOTIM_PAGINAS_CONFIG`` e do
``config/paginas.toml`` na raiz do repositório.
"""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

VARIAVEL_CONFIG = "MOTIM_PAGINAS_CONFIG"
# src/motim_crawler/paginas/config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "paginas.toml"

# Valor da URL enquanto a página da Motim sobre o crawler não existe.
A_DEFINIR = "a definir"


class ErroConfigPaginas(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigPaginas:
    ligada: bool
    # URL da página da Motim sobre o crawler, ou None enquanto "a definir".
    url_sobre: str | None


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def validar_url_sobre(valor: str) -> str:
    """A URL do User-Agent: https, com host, sem credencial, sem espaço nem e-mail."""
    url = valor.strip()
    try:
        partes = urlsplit(url)
    except ValueError:
        raise ErroConfigPaginas("url_sobre ilegível") from None
    if partes.scheme != "https" or not partes.hostname:
        raise ErroConfigPaginas("url_sobre precisa ser uma URL https da página da Motim sobre o crawler")
    if partes.username or partes.password or "@" in url or any(c.isspace() or ord(c) < 33 for c in url):
        raise ErroConfigPaginas("url_sobre não pode ter credencial, e-mail, espaço nem caractere de controle")
    return url


def _secao(dados: dict[str, Any], nome: str, chaves: set[str]) -> dict[str, Any]:
    secao = dados.get(nome)
    if not isinstance(secao, dict):
        raise ErroConfigPaginas(f"falta a seção [{nome}]")
    faltam = chaves - set(secao)
    sobram = set(secao) - chaves
    if faltam:
        raise ErroConfigPaginas(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigPaginas(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def carregar_config(caminho: Path | str | None = None) -> ConfigPaginas:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigPaginas(f"configuração das páginas não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigPaginas(f"configuração das páginas ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"busca", "user_agent"}
    if sobram:
        raise ErroConfigPaginas(f"seções desconhecidas: {', '.join(sorted(sobram))}")
    busca = _secao(dados, "busca", {"ligada"})
    ua = _secao(dados, "user_agent", {"url_sobre"})
    ligada = busca["ligada"]
    if not isinstance(ligada, bool):
        raise ErroConfigPaginas("ligada precisa ser true ou false")
    bruta = ua["url_sobre"]
    if not isinstance(bruta, str):
        raise ErroConfigPaginas(f"url_sobre precisa ser texto: a URL ou \"{A_DEFINIR}\"")
    url = None if bruta.strip() == A_DEFINIR else validar_url_sobre(bruta)
    if ligada and url is None:
        raise ErroConfigPaginas(
            f"a busca de páginas não liga com url_sobre \"{A_DEFINIR}\": o User-Agent precisa da URL da página "
            "da Motim sobre o crawler (decisão 28)")
    return ConfigPaginas(ligada=ligada, url_sobre=url)
