"""Leitura do ``config/geo.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro. O caminho vem, nesta
ordem, do argumento da CLI, de ``MOTIM_GEO_CONFIG`` e do ``config/geo.toml``
na raiz do repositório. Nada é lido na importação do módulo.

A versão da configuração cobre só o que muda a resposta das IAs (MOT-432):
a instrução, o país, o fuso e o teto de saída, e o modelo, as buscas e as
opções de cada IA ligada. Cada resposta gravada a leva, para que uma troca
desses valores apareça como mudança de configuração, e não como efeito. Preço,
selo, timeout, tentativas, paralelo, comentários e os campos de uma IA
desligada ficam fora: mexer neles não muda a versão. Até o MOT-432 a versão
era o hash do arquivo inteiro; ``VERSOES_DO_ARQUIVO`` traduz as que foram
gravadas assim.
"""

from __future__ import annotations

import hashlib
import json
import os
import tomllib
from dataclasses import dataclass, replace
from pathlib import Path
from types import MappingProxyType
from typing import Mapping

from motim_crawler.config import RAIZ_REPOSITORIO
from motim_crawler.geo.pool import ErroPool

VARIAVEL_CONFIG = "MOTIM_GEO_CONFIG"
VARIAVEL_DADOS = "MOTIM_GEO_DADOS"
VARIAVEL_CADASTRO = "MOTIM_GEO_CADASTRO"
CAMINHO_PADRAO = RAIZ_REPOSITORIO / "config" / "geo.toml"
PASTA_POOLS_PADRAO = RAIZ_REPOSITORIO / "config" / "geo"
# O alfinete do cadastro privado (MOT-538): o repositório e o commit que a produção lê. Lido em ``alfinete.py``.
CAMINHO_ALFINETE = RAIZ_REPOSITORIO / "config" / "geo-cadastro.toml"
PASTA_DADOS_PADRAO = RAIZ_REPOSITORIO / "data" / "geo"

# Os motores que o monitor conhece e a variável de ambiente da chave de cada um.
VARIAVEIS_MOTOR: Mapping[str, str] = MappingProxyType({
    "claude": "MOTIM_ANTHROPIC_TOKEN",
    "chatgpt": "MOTIM_OPENAI_TOKEN",
    "perplexity": "MOTIM_PERPLEXITY_TOKEN",
    "gemini": "MOTIM_GEMINI_TOKEN",
})
MOTORES = tuple(VARIAVEIS_MOTOR)
SELOS = ("hipótese", "medido", "decisão")

# As opções que cada motor aceita em ``opcoes``; todas são opcionais (sem ela, vale o padrão da API).
_NIVEIS = ("none", "minimal", "low", "medium", "high", "xhigh", "max")
OPCOES_MOTOR: Mapping[str, Mapping[str, object]] = MappingProxyType({
    "claude": {"esforco": ("low", "medium", "high", "xhigh", "max")},
    "chatgpt": {"esforco": _NIVEIS, "forcar_busca": bool, "contexto_busca": ("low", "medium", "high")},
    "perplexity": {},
    "gemini": {"raciocinio": ("minimal", "low", "medium", "high")},
})

# As versões gravadas no tempo do hash do arquivo inteiro (antes do MOT-432), traduzidas para a regra nova. São as
# cinco versões que o config/geo.toml teve no git, todas de 15/12/2026; a regra nova foi calculada sobre o arquivo de
# cada commit. Tabela fechada: valor fora dela segue como está.
VERSOES_DO_ARQUIVO: Mapping[str, str] = MappingProxyType({
    "9ecc66c5aa52": "8a49234aa921",  # 97b5c46: só o Claude ligado
    "099db70f68cb": "679be4008f3c",  # 1ce1b32: Claude e ChatGPT
    "b8cf21da249a": "679be4008f3c",  # edb90dc: Claude e ChatGPT (só o Gemini desligado mudou de modelo)
    "bd1f25c44097": "f0978f54dee9",  # 5994854: Claude, ChatGPT e Perplexity
    "123259360a33": "5c89f61f4a5e",  # 623b48b: as quatro
})

_CHAVES_COLETA = {"instrucao", "pais", "fuso", "max_tokens", "timeout_segundos", "tentativas", "paralelo"}
_CHAVES_MOTOR = {"ativo", "modelo", "selo", "buscas_max", "preco_entrada", "preco_saida", "preco_busca", "opcoes"}


class ErroConfigGeo(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigMotor:
    nome: str
    ativo: bool
    modelo: str
    selo: str
    buscas_max: int
    preco_entrada: float
    preco_saida: float
    preco_busca: float
    opcoes: Mapping[str, object]

    def custo(self, tokens_entrada: int | None, tokens_saida: int | None, buscas: int | None) -> float | None:
        """Custo estimado da resposta, em dólar. Sem contagem de token não há estimativa."""
        if tokens_entrada is None or tokens_saida is None:
            return None
        total = tokens_entrada * self.preco_entrada / 1e6 + tokens_saida * self.preco_saida / 1e6
        return round(total + (buscas or 0) * self.preco_busca, 6)


@dataclass(frozen=True)
class ConfigGeo:
    instrucao: str
    pais: str
    fuso: str
    max_tokens: int
    timeout_segundos: float
    tentativas: int
    paralelo: int
    motores: Mapping[str, ConfigMotor]
    versao: str

    def ativos(self) -> tuple[ConfigMotor, ...]:
        return tuple(m for m in self.motores.values() if m.ativo)


def versao_da_configuracao(config: ConfigGeo) -> str:
    """O hash do que muda a resposta, num JSON canônico; o campo ``versao`` do próprio ``config`` não entra."""
    canonico = {
        "coleta": {"instrucao": config.instrucao, "pais": config.pais, "fuso": config.fuso,
                   "max_tokens": config.max_tokens},
        "motores": {m.nome: {"modelo": m.modelo, "buscas_max": m.buscas_max, "opcoes": dict(m.opcoes)}
                    for m in config.ativos()},
    }
    bruto = json.dumps(canonico, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(bruto).hexdigest()[:12]


def versao_comparavel(valor: str) -> str:
    """A versão gravada numa linha, traduzida para a regra nova quando ela é do tempo do hash do arquivo."""
    return VERSOES_DO_ARQUIVO.get(valor, valor)


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    return Path(do_ambiente) if do_ambiente else CAMINHO_PADRAO


def pasta_dados(argumento: str | None = None) -> Path:
    """O argumento da CLI vence; depois ``MOTIM_GEO_DADOS``; depois ``data/geo`` na raiz do clone."""
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_DADOS, "").strip()
    return Path(do_ambiente) if do_ambiente else PASTA_DADOS_PADRAO


def pastas_do_cadastro(pasta_pools: Path | str) -> tuple[Path, ...]:
    """As pastas do cadastro das marcas: a dos pools e, com ``MOTIM_GEO_CADASTRO``, a pasta a mais (MOT-538).

    A pasta dos pools é a de ``--pools`` ou ``config/geo``, neste repositório, que é público. A pasta a mais guarda as
    marcas que não podem estar aqui e vem só do ambiente, para valer em toda chamada de uma execução sem depender de
    cada linha de comando lembrar dela. As regras da pasta a mais estão em ``pool.py``.

    No GitHub Actions (``GITHUB_ACTIONS=true``) a variável é obrigatória e absoluta: sem ela, ``ErroPool``.
    """
    a_mais = os.environ.get(VARIAVEL_CADASTRO, "").strip()
    if os.environ.get("GITHUB_ACTIONS") == "true":
        # No Actions a origem é explícita: um passo que esquecesse a pasta a mais rodaria só com as marcas daqui, com
        # as posições trocadas e o cadastro pela metade. Quem a declara é o passo "cadastro" de cada job (``alfinete``).
        if not a_mais:
            raise ErroPool(f"origem do cadastro não declarada: no Actions, {VARIAVEL_CADASTRO} é obrigatória")
        if not Path(a_mais).is_absolute():
            raise ErroPool(f"origem do cadastro fora do formato: no Actions, {VARIAVEL_CADASTRO} é um caminho absoluto")
    return (Path(pasta_pools), Path(a_mais)) if a_mais else (Path(pasta_pools),)


def _conferir_chaves(onde: str, secao: object, chaves: set[str]) -> dict:
    if not isinstance(secao, dict):
        raise ErroConfigGeo(f"falta a seção {onde}")
    faltam, desconhecidas = chaves - set(secao), set(secao) - chaves
    if faltam:
        raise ErroConfigGeo(f"{onde} sem as chaves: {', '.join(sorted(faltam))}")
    if desconhecidas:
        raise ErroConfigGeo(f"{onde} com chaves desconhecidas: {', '.join(sorted(desconhecidas))}")
    return secao


def _inteiro(onde: str, valor: object, minimo: int, maximo: int) -> int:
    if isinstance(valor, bool) or not isinstance(valor, int) or not minimo <= valor <= maximo:
        raise ErroConfigGeo(f"{onde} precisa ser inteiro entre {minimo} e {maximo}")
    return valor


def _numero(onde: str, valor: object) -> float:
    if isinstance(valor, bool) or not isinstance(valor, (int, float)) or valor < 0:
        raise ErroConfigGeo(f"{onde} precisa ser número maior ou igual a zero")
    return float(valor)


def _texto(onde: str, valor: object, *, sem_espaco: bool = False) -> str:
    if not isinstance(valor, str) or not valor.strip():
        raise ErroConfigGeo(f"{onde} precisa ser texto não vazio")
    limpo = valor.strip()
    if sem_espaco and any(c.isspace() or ord(c) < 33 for c in limpo):
        raise ErroConfigGeo(f"{onde} não pode ter espaço nem caractere de controle")
    return limpo


def _motor(nome: str, secao: object) -> ConfigMotor:
    onde = f"[motores.{nome}]"
    dados = _conferir_chaves(onde, secao, _CHAVES_MOTOR)
    if not isinstance(dados["ativo"], bool):
        raise ErroConfigGeo(f"{onde} ativo precisa ser true ou false")
    if dados["selo"] not in SELOS:
        raise ErroConfigGeo(f"{onde} selo precisa ser um de: {', '.join(SELOS)}")
    opcoes = dados["opcoes"]
    if not isinstance(opcoes, dict):
        raise ErroConfigGeo(f"{onde} opcoes precisa ser uma tabela")
    aceitas = OPCOES_MOTOR[nome]
    for chave, valor in opcoes.items():
        if chave not in aceitas:
            raise ErroConfigGeo(f"{onde} opção desconhecida: {chave} (aceitas: {', '.join(aceitas) or 'nenhuma'})")
        regra = aceitas[chave]
        if regra is bool and not isinstance(valor, bool):
            raise ErroConfigGeo(f"{onde} opção {chave} precisa ser true ou false")
        if isinstance(regra, tuple) and valor not in regra:
            raise ErroConfigGeo(f"{onde} opção {chave} precisa ser uma de: {', '.join(regra)}")
    return ConfigMotor(
        nome=nome, ativo=dados["ativo"], modelo=_texto(f"{onde} modelo", dados["modelo"], sem_espaco=True),
        selo=dados["selo"], buscas_max=_inteiro(f"{onde} buscas_max", dados["buscas_max"], 1, 10),
        preco_entrada=_numero(f"{onde} preco_entrada", dados["preco_entrada"]),
        preco_saida=_numero(f"{onde} preco_saida", dados["preco_saida"]),
        preco_busca=_numero(f"{onde} preco_busca", dados["preco_busca"]),
        opcoes=MappingProxyType(dict(opcoes)))


def carregar_config(caminho: Path | str | None = None) -> ConfigGeo:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        bruto = destino.read_bytes()
    except FileNotFoundError:
        raise ErroConfigGeo(f"configuração do monitor de GEO não encontrada em {destino}") from None
    try:
        dados = tomllib.loads(bruto.decode("utf-8"))
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroConfigGeo(f"configuração do monitor de GEO ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"coleta", "motores"}
    if sobram:
        raise ErroConfigGeo(f"seções desconhecidas: {', '.join(sorted(sobram))}")
    coleta = _conferir_chaves("[coleta]", dados.get("coleta"), _CHAVES_COLETA)
    motores = dados.get("motores")
    if not isinstance(motores, dict) or not motores:
        raise ErroConfigGeo("falta a seção [motores]")
    desconhecidos = set(motores) - set(MOTORES)
    if desconhecidos:
        raise ErroConfigGeo(f"motores desconhecidos: {', '.join(sorted(desconhecidos))} "
                            f"(conhecidos: {', '.join(MOTORES)})")
    if not isinstance(coleta["instrucao"], str):
        raise ErroConfigGeo("[coleta] instrucao precisa ser texto (pode ser vazio)")
    config = ConfigGeo(
        instrucao=coleta["instrucao"].strip(),
        pais=_texto("[coleta] pais", coleta["pais"], sem_espaco=True).upper(),
        fuso=_texto("[coleta] fuso", coleta["fuso"], sem_espaco=True),
        max_tokens=_inteiro("[coleta] max_tokens", coleta["max_tokens"], 256, 64000),
        timeout_segundos=float(_inteiro("[coleta] timeout_segundos", coleta["timeout_segundos"], 5, 900)),
        tentativas=_inteiro("[coleta] tentativas", coleta["tentativas"], 1, 6),
        paralelo=_inteiro("[coleta] paralelo", coleta["paralelo"], 1, 16),
        motores=MappingProxyType({nome: _motor(nome, motores[nome]) for nome in MOTORES if nome in motores}),
        versao="")
    return replace(config, versao=versao_da_configuracao(config))
