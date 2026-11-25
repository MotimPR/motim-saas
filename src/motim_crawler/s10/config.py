"""Leitura do ``config/s10.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da linha de comando, de ``MOTIM_S10_CONFIG`` e do
``config/s10.toml`` na raiz do repositório.
"""

from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from motim_crawler.paginas.config import A_DEFINIR, ErroConfigPaginas, validar_url_sobre
from motim_crawler.s10.cvm import LayoutIpe
from motim_crawler.s10.regra import Faixas

VARIAVEL_CONFIG = "MOTIM_S10_CONFIG"
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "s10.toml"


class ErroConfigS10(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class Portal:
    codigo: str
    veiculo: str
    url: str
    conferida: bool


@dataclass(frozen=True)
class ConfigS10:
    # URL da página da Motim sobre o crawler, ou None enquanto "a definir".
    url_sobre: str | None
    intervalo_host: float
    timeout: float
    teto_pedidos: int
    teto_bytes: int
    faixas: Faixas
    portais: tuple[Portal, ...]
    google_news_ligada: bool
    termos: tuple[str, ...]
    cvm_ligada: bool
    cvm_url: str
    cvm_teto_bytes: int
    cvm_layout: LayoutIpe
    cade_ligada: bool


def _secao(dados: dict[str, Any], nome: str, chaves: set[str]) -> dict[str, Any]:
    secao = dados.get(nome)
    if not isinstance(secao, dict):
        raise ErroConfigS10(f"falta a seção [{nome}]")
    faltam, sobram = chaves - set(secao), set(secao) - chaves
    if faltam:
        raise ErroConfigS10(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigS10(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def _https(valor: Any, onde: str) -> str:
    if not isinstance(valor, str) or not valor.startswith("https://"):
        raise ErroConfigS10(f"{onde} precisa ser uma URL https")
    return valor


def carregar_config(caminho: Path | str | None = None) -> ConfigS10:
    destino = Path(caminho) if caminho else Path(os.environ.get(VARIAVEL_CONFIG, "").strip() or CAMINHO_PADRAO)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigS10(f"configuração do S10 não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigS10(f"configuração do S10 ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"user_agent", "coleta", "regra", "portal", "google_news", "cvm", "cade"}
    if sobram:
        raise ErroConfigS10(f"seções desconhecidas: {', '.join(sorted(sobram))}")

    bruta = _secao(dados, "user_agent", {"url_sobre"})["url_sobre"]
    try:
        url_sobre = None if isinstance(bruta, str) and bruta.strip() == A_DEFINIR else validar_url_sobre(str(bruta))
    except ErroConfigPaginas as exc:
        raise ErroConfigS10(str(exc)) from None
    coleta = _secao(dados, "coleta", {"intervalo_host_segundos", "timeout_segundos", "teto_pedidos", "teto_bytes"})
    if not (isinstance(coleta["teto_pedidos"], int) and isinstance(coleta["teto_bytes"], int)) \
            or coleta["teto_pedidos"] <= 0 or coleta["teto_bytes"] <= 0:
        raise ErroConfigS10("[coleta] teto_pedidos e teto_bytes precisam ser inteiros positivos")
    regra = _secao(dados, "regra", {"cambio_usd", "cambio_eur", "teto_pre_semente", "teto_semente", "teto_serie_a",
                                    "teto_serie_b"})
    tetos = [float(regra[c]) for c in ("teto_pre_semente", "teto_semente", "teto_serie_a", "teto_serie_b")]
    if tetos != sorted(tetos) or min(tetos) <= 0 or min(float(regra["cambio_usd"]), float(regra["cambio_eur"])) <= 0:
        raise ErroConfigS10("[regra] precisa de câmbio positivo e de tetos em ordem crescente")
    faixas = Faixas(cambio={"BRL": 1.0, "USD": float(regra["cambio_usd"]), "EUR": float(regra["cambio_eur"])},
                    tetos=tuple(zip(tetos + [float("inf")], ("pre_semente", "semente", "serie_a", "serie_b", "serie_c_mais"))))

    portais: list[Portal] = []
    for i, item in enumerate(dados.get("portal") or []):
        p = _secao({"p": item}, "p", {"codigo", "veiculo", "url", "conferida"})
        if not isinstance(p["codigo"], str) or not p["codigo"].startswith("portal_"):
            raise ErroConfigS10(f"portal {i + 1}: o código segue o vocabulário de fonte, portal_<nome>")
        portais.append(Portal(p["codigo"], str(p["veiculo"]), _https(p["url"], f"portal {p['codigo']}"), bool(p["conferida"])))
    if len({p.codigo for p in portais}) != len(portais):
        raise ErroConfigS10("portal com código repetido")

    gn = _secao(dados, "google_news", {"ligada", "termos"})
    if not isinstance(gn["termos"], list) or not all(isinstance(t, str) and t.strip() for t in gn["termos"]):
        raise ErroConfigS10("[google_news] termos precisa ser uma lista de textos")
    cvm = _secao(dados, "cvm", {"ligada", "url", "arquivo", "teto_bytes", "codificacao", "separador", "coluna_empresa",
                                "coluna_cnpj", "coluna_categoria", "coluna_assunto", "coluna_data", "coluna_link",
                                "categorias", "termos_assunto"})
    cade = _secao(dados, "cade", {"ligada", "url"})
    if cade["ligada"]:
        raise ErroConfigS10("[cade] não liga: ainda não há leitor do CADE")
    layout = LayoutIpe(cvm["arquivo"], cvm["codificacao"], cvm["separador"], cvm["coluna_empresa"], cvm["coluna_cnpj"],
                       cvm["coluna_categoria"], cvm["coluna_assunto"], cvm["coluna_data"], cvm["coluna_link"],
                       tuple(cvm["categorias"]), tuple(cvm["termos_assunto"]))
    return ConfigS10(url_sobre, float(coleta["intervalo_host_segundos"]), float(coleta["timeout_segundos"]),
                     coleta["teto_pedidos"], coleta["teto_bytes"], faixas,
                     tuple(portais), bool(gn["ligada"]), tuple(t.strip() for t in gn["termos"]), bool(cvm["ligada"]),
                     _https(cvm["url"], "[cvm] url"), int(cvm["teto_bytes"]), layout, False)
