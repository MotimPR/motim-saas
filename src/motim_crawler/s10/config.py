"""Leitura do ``config/s10.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da linha de comando, de ``MOTIM_S10_CONFIG`` e do
``config/s10.toml`` na raiz do repositório.
"""

from __future__ import annotations

import os
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from motim_crawler.paginas.config import A_DEFINIR, ErroConfigPaginas, validar_url_sobre
from motim_crawler.s10.cvm import LayoutIpe
from motim_crawler.s10.regra import Faixas

VARIAVEL_CONFIG = "MOTIM_S10_CONFIG"
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "s10.toml"
_EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")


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
    # Contato que o robô informa no User-Agent: e-mail da empresa ou URL https, ou None enquanto "a definir".
    contato: str | None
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
    brave_ligada: bool = False
    brave_quantos: int = 20
    brave_teto_consultas: int = 0
    ia_ligada: bool = False
    ia_tamanho_lote: int = 25
    ia_teto_chamadas: int = 0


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


def _contato(bruto: Any) -> str | None:
    """E-mail da empresa ou URL https. Decisão do growth em 25/11/2026: o S10 se identifica sem página."""
    if not isinstance(bruto, str):
        raise ErroConfigS10(f"[user_agent] contato precisa ser texto: um e-mail, uma URL https ou \"{A_DEFINIR}\"")
    valor = bruto.strip()
    if valor == A_DEFINIR:
        return None
    if "@" in valor and "://" not in valor:
        if not _EMAIL.fullmatch(valor):
            raise ErroConfigS10("[user_agent] contato com e-mail ilegível")
        return valor
    try:
        return validar_url_sobre(valor)
    except ErroConfigPaginas:
        raise ErroConfigS10("[user_agent] contato precisa ser um e-mail ou uma URL https") from None


def carregar_config(caminho: Path | str | None = None) -> ConfigS10:
    destino = Path(caminho) if caminho else Path(os.environ.get(VARIAVEL_CONFIG, "").strip() or CAMINHO_PADRAO)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigS10(f"configuração do S10 não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigS10(f"configuração do S10 ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"user_agent", "coleta", "regra", "portal", "google_news", "brave_news", "leitura_ia", "cvm", "cade"}
    if sobram:
        raise ErroConfigS10(f"seções desconhecidas: {', '.join(sorted(sobram))}")

    contato = _contato(_secao(dados, "user_agent", {"contato"})["contato"])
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
    brave = _secao(dados, "brave_news", {"ligada", "quantos", "teto_consultas_rodada"})
    if not (isinstance(brave["quantos"], int) and 1 <= brave["quantos"] <= 50
            and isinstance(brave["teto_consultas_rodada"], int) and brave["teto_consultas_rodada"] >= 0):
        raise ErroConfigS10("[brave_news] quantos vai de 1 a 50 e teto_consultas_rodada é um inteiro de 0 para cima")
    ia = _secao(dados, "leitura_ia", {"ligada", "tamanho_lote", "teto_chamadas_rodada"})
    if not (isinstance(ia["tamanho_lote"], int) and 1 <= ia["tamanho_lote"] <= 50
            and isinstance(ia["teto_chamadas_rodada"], int) and ia["teto_chamadas_rodada"] >= 0):
        raise ErroConfigS10("[leitura_ia] tamanho_lote vai de 1 a 50 e teto_chamadas_rodada é um inteiro de 0 para cima")
    cade = _secao(dados, "cade", {"ligada", "url"})
    if cade["ligada"]:
        raise ErroConfigS10("[cade] não liga: ainda não há leitor do CADE")
    layout = LayoutIpe(cvm["arquivo"], cvm["codificacao"], cvm["separador"], cvm["coluna_empresa"], cvm["coluna_cnpj"],
                       cvm["coluna_categoria"], cvm["coluna_assunto"], cvm["coluna_data"], cvm["coluna_link"],
                       tuple(cvm["categorias"]), tuple(cvm["termos_assunto"]))
    return ConfigS10(contato, float(coleta["intervalo_host_segundos"]), float(coleta["timeout_segundos"]),
                     coleta["teto_pedidos"], coleta["teto_bytes"], faixas,
                     tuple(portais), bool(gn["ligada"]), tuple(t.strip() for t in gn["termos"]), bool(cvm["ligada"]),
                     _https(cvm["url"], "[cvm] url"), int(cvm["teto_bytes"]), layout, False,
                     bool(brave["ligada"]), brave["quantos"], brave["teto_consultas_rodada"],
                     bool(ia["ligada"]), ia["tamanho_lote"], ia["teto_chamadas_rodada"])
