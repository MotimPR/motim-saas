"""Leitura do ``config/importadores.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro, como no config do
HubSpot. O caminho vem, nesta ordem, do argumento da CLI, de
``MOTIM_IMPORTADORES_CONFIG`` e do ``config/importadores.toml`` na raiz do
repositório.
"""

from __future__ import annotations

import codecs
import os
import tomllib
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from types import MappingProxyType
from typing import Any

from motim_crawler.normalizacao import normalizar_chave
from motim_crawler.papel import Papel

VARIAVEL_CONFIG = "MOTIM_IMPORTADORES_CONFIG"
# src/motim_crawler/importadores/config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[3] / "config" / "importadores.toml"

_CHAVES_CARGA = {"piso_linhas", "fracao_minima_anterior", "limite_linhas_sujas"}
_COLUNAS_OBRIGATORIAS = ("cnpj", "empresa", "nome", "cargo")
_COLUNAS_OPCIONAIS = ("codigo_cvm", "data_referencia", "versao", "id_documento", "orgao", "complemento_cargo",
                      "data_eleicao")


class ErroConfigImportadores(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigCarga:
    piso_linhas: int
    fracao_minima_anterior: float
    limite_linhas_sujas: float


@dataclass(frozen=True)
class ColunasCvm:
    cnpj: str
    empresa: str
    nome: str
    cargo: str
    formacao: tuple[str, ...]
    # Opcionais: vazio é coluna que não existe no layout.
    codigo_cvm: str = ""
    data_referencia: str = ""
    versao: str = ""
    id_documento: str = ""
    orgao: str = ""
    complemento_cargo: str = ""
    data_eleicao: str = ""

    def todas(self) -> tuple[str, ...]:
        nomes = [self.cnpj, self.empresa, self.nome, self.cargo, *self.formacao]
        nomes += [getattr(self, c) for c in _COLUNAS_OPCIONAIS]
        return tuple(n for n in nomes if n)


@dataclass(frozen=True)
class ConfigCvm:
    carga: ConfigCarga
    encoding: str
    separador: str
    arquivo: str
    url_conjunto: str
    colunas: ColunasCvm
    # Cargo sem código, normalizado por normalizar_chave -> papel.
    papel_por_cargo: Mapping[str, Papel]

    def nome_arquivo(self, ano: int) -> str:
        return self.arquivo.format(ano=ano)

    def url(self, ano: int) -> str:
        return self.url_conjunto.format(ano=ano)


@dataclass(frozen=True)
class ConfigImportadores:
    connections: ConfigCarga
    cvm: ConfigCvm
    # Empresas dos warm leads (decisão 35): os levantamentos do Sales Navigator.
    warm_leads: ConfigCarga


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def _secao(dados: dict[str, Any], nome: str, chaves: set[str]) -> dict[str, Any]:
    secao = dados
    for parte in nome.split("."):
        secao = secao.get(parte) if isinstance(secao, dict) else None
    if not isinstance(secao, dict):
        raise ErroConfigImportadores(f"falta a seção [{nome}]")
    faltam = chaves - set(secao)
    sobram = set(secao) - chaves
    if faltam:
        raise ErroConfigImportadores(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigImportadores(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def _texto(secao: dict[str, Any], nome: str, *, vazio: bool = False) -> str:
    valor = secao[nome]
    if not isinstance(valor, str) or (not vazio and not valor.strip()):
        raise ErroConfigImportadores(f"{nome} precisa ser um texto{'' if vazio else ' não vazio'}")
    return valor.strip()


def _fracao(secao: dict[str, Any], nome: str, *, zero: bool) -> float:
    valor = secao[nome]
    if isinstance(valor, bool) or not isinstance(valor, (int, float)):
        raise ErroConfigImportadores(f"{nome} precisa ser um número")
    valor = float(valor)
    if not ((0.0 <= valor if zero else 0.0 < valor) and valor <= 1.0):
        raise ErroConfigImportadores(f"{nome} precisa estar entre 0 e 1")
    return valor


def _carga(secao: dict[str, Any]) -> ConfigCarga:
    piso = secao["piso_linhas"]
    if isinstance(piso, bool) or not isinstance(piso, int) or piso <= 0:
        raise ErroConfigImportadores("piso_linhas precisa ser um inteiro positivo")
    limite = _fracao(secao, "limite_linhas_sujas", zero=True)
    if limite >= 1.0:
        raise ErroConfigImportadores("limite_linhas_sujas precisa ser menor que 1")
    return ConfigCarga(piso, _fracao(secao, "fracao_minima_anterior", zero=False), limite)


def _colunas(secao: dict[str, Any]) -> ColunasCvm:
    valores = {nome: _texto(secao, nome) for nome in _COLUNAS_OBRIGATORIAS}
    valores.update({nome: _texto(secao, nome, vazio=True) for nome in _COLUNAS_OPCIONAIS})
    formacao = secao["formacao"]
    if not isinstance(formacao, list) or not formacao or not all(isinstance(v, str) and v.strip() for v in formacao):
        raise ErroConfigImportadores("formacao precisa ser uma lista não vazia de nomes de coluna")
    colunas = ColunasCvm(formacao=tuple(v.strip() for v in formacao), **valores)
    if len(set(colunas.todas())) != len(colunas.todas()):
        raise ErroConfigImportadores("[cvm.colunas] mapeia a mesma coluna duas vezes")
    return colunas


def _papel_por_cargo(secao: Any) -> Mapping[str, Papel]:
    if not isinstance(secao, dict) or not secao:
        raise ErroConfigImportadores("[cvm.papel_por_cargo] precisa ter ao menos um cargo")
    tabela: dict[str, Papel] = {}
    for cargo, papel in secao.items():
        chave = normalizar_chave(cargo)
        if not chave:
            raise ErroConfigImportadores("[cvm.papel_por_cargo] com cargo vazio")
        try:
            tabela[chave] = Papel(papel)
        except ValueError:
            raise ErroConfigImportadores(f"[cvm.papel_por_cargo] papel desconhecido: {papel!r}") from None
    return MappingProxyType(tabela)


def carregar_config(argumento: str | None = None) -> ConfigImportadores:
    caminho = caminho_config(argumento)
    try:
        dados = tomllib.loads(caminho.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigImportadores(f"config dos importadores não encontrado em {caminho}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigImportadores(f"config dos importadores ilegível ({caminho}): {exc}") from None
    sobram = set(dados) - {"connections", "cvm", "warm_leads"}
    if sobram:
        raise ErroConfigImportadores(f"seções desconhecidas: {', '.join(sorted(sobram))}")
    connections = _carga(_secao(dados, "connections", _CHAVES_CARGA))
    warm_leads = _carga(_secao(dados, "warm_leads", _CHAVES_CARGA))
    cvm = _secao(dados, "cvm", _CHAVES_CARGA | {"encoding", "separador", "arquivo", "url_conjunto", "colunas",
                                                "papel_por_cargo"})
    encoding = _texto(cvm, "encoding")
    try:
        codecs.lookup(encoding)
    except LookupError:
        raise ErroConfigImportadores(f"encoding desconhecido: {encoding!r}") from None
    separador = cvm["separador"]
    if not isinstance(separador, str) or len(separador) != 1:
        raise ErroConfigImportadores("separador precisa ser um caractere")
    arquivo, url = _texto(cvm, "arquivo"), _texto(cvm, "url_conjunto")
    for nome, valor in (("arquivo", arquivo), ("url_conjunto", url)):
        if "{ano}" not in valor:
            raise ErroConfigImportadores(f"{nome} precisa ter {{ano}}")
    if any(c in arquivo for c in "/\\"):
        raise ErroConfigImportadores("arquivo é só o nome, sem pasta")
    colunas = _colunas(_secao(dados, "cvm.colunas", set(_COLUNAS_OBRIGATORIAS) | set(_COLUNAS_OPCIONAIS) | {"formacao"}))
    return ConfigImportadores(
        connections=connections,
        cvm=ConfigCvm(_carga(cvm), encoding, separador, arquivo, url, colunas, _papel_por_cargo(cvm["papel_por_cargo"])),
        warm_leads=warm_leads,
    )
