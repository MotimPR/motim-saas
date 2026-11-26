"""Busca de notícias da Brave para o S10 (MOT-267), só com a biblioteca padrão.

Cobre os veículos sem feed próprio e os que não aceitam robô no feed, já que o
Google News recusa robôs. É uma API contratada: a Brave devolve o título, o
resumo, o endereço, o veículo e a data, e o robô nunca abre a matéria.

Regras:
- ``GET https://api.search.brave.com/res/v1/news/search``, com a chave no
  cabeçalho ``X-Subscription-Token``, lida de ``MOTIM_BRAVE_TOKEN``. Nas sessões
  do Claude a chave fica no cofre do ambiente e o proxy a injeta; a variável só
  precisa existir (``proxy-injected``). Sem a variável, a fonte não roda e o
  relatório diz isso, sem contar como falha.
- A chave nunca vai na URL, nem em mensagem, log ou relatório.
- Uma consulta por termo e por rodada, com o período inteiro em ``freshness``.
  Decisão 21: só a cota gratuita, dividida com o robô de ex-alunos. O teto de
  consultas por rodada fica no ``config/s10.toml``.
- 401, 402 e 403 param a fonte (chave ou plano); 429 também (cota ou ritmo).
  Os termos que sobram ficam como pendentes no relatório.
"""

from __future__ import annotations

import json
import os
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import date
from urllib.parse import urlencode

from motim_crawler.paginas.transporte import FalhaRede, Requisicao, Transporte
from motim_crawler.s10.feeds import LIMITE_TRECHO, Materia, _data
from motim_crawler.s10.texto import fonte_do_veiculo, sem_html

URL_BUSCA = "https://api.search.brave.com/res/v1/news/search"
VARIAVEL_TOKEN = "MOTIM_BRAVE_TOKEN"
FONTE = "brave_news"
TETO_BYTES = 2_000_000


class RespostaIlegivel(ValueError):
    """Status 200 com uma forma que não é a da busca de notícias. Nunca vale como "nada achado"."""


@dataclass
class SituacaoBrave:
    pedidos: int = 0
    lidos: int = 0
    materias: int = 0
    falhas: list[str] = field(default_factory=list)
    pendentes: int = 0
    sem_chave: bool = False


def token_do_ambiente() -> str | None:
    valor = os.environ.get(VARIAVEL_TOKEN, "").strip()
    return valor or None


def url_busca(termo: str, *, desde: date, ate: date, quantos: int) -> str:
    """A consulta, em português do Brasil, com o período inteiro (datas inclusivas)."""
    return URL_BUSCA + "?" + urlencode({
        "q": termo, "country": "BR", "search_lang": "pt-br", "count": quantos,
        "freshness": f"{desde.isoformat()}to{ate.isoformat()}", "spellcheck": 0,
    })


def ler_resposta(corpo: bytes, *, consulta: str) -> list[Materia]:
    """Itens da busca de notícias. O veículo vem do perfil do resultado; a data, do metadado da página."""
    try:
        dados = json.loads(corpo.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise RespostaIlegivel(f"JSON ilegível: {type(exc).__name__}") from None
    if not isinstance(dados, dict) or not isinstance(dados.get("results", []), list):
        raise RespostaIlegivel("sem a lista results")
    materias: list[Materia] = []
    for item in dados.get("results", []):
        if not isinstance(item, dict):
            continue
        perfil = item.get("profile") if isinstance(item.get("profile"), dict) else {}
        meta = item.get("meta_url") if isinstance(item.get("meta_url"), dict) else {}
        veiculo = str(perfil.get("name") or meta.get("hostname") or "").strip()
        titulo = sem_html(str(item.get("title") or ""), 300)
        if veiculo and titulo.endswith(f" - {veiculo}"):
            titulo = titulo[: -len(veiculo) - 3].strip()
        url = str(item.get("url") or "").strip()
        if not titulo or not url.startswith("https://"):
            continue
        publicado = _data(str(item.get("page_age") or ""))
        materias.append(Materia(fonte_do_veiculo(veiculo), "brave", url, titulo, veiculo or "desconhecido",
                                sem_html(str(item.get("description") or ""), LIMITE_TRECHO), publicado,
                                "metadado_pagina" if publicado else "sem_data", consulta))
    return materias


def buscar(transporte: Transporte, termos: tuple[str, ...], *, desde: date, ate: date, quantos: int,
           teto_consultas: int, user_agent: str, timeout: float = 15.0, intervalo: float = 1.0,
           token: str | None = None, dormir: Callable[[float], None] = time.sleep) -> tuple[list[Materia], SituacaoBrave]:
    """Uma consulta por termo, até o teto. Nunca levanta por causa da fonte: a situação diz o que houve."""
    situacao = SituacaoBrave()
    chave = token if token is not None else token_do_ambiente()
    if not chave:
        situacao.sem_chave = True
        situacao.pendentes = len(termos)
        return [], situacao
    materias: list[Materia] = []
    for i, termo in enumerate(termos):
        if situacao.pedidos >= teto_consultas:
            situacao.pendentes = len(termos) - i
            situacao.falhas.append(f"teto de {teto_consultas} consultas por rodada")
            break
        if situacao.pedidos:
            dormir(intervalo)
        situacao.pedidos += 1
        cabecalhos = {"User-Agent": user_agent, "Accept": "application/json", "X-Subscription-Token": chave}
        try:
            resposta = transporte(Requisicao(url_busca(termo, desde=desde, ate=ate, quantos=quantos), cabecalhos,
                                             timeout, TETO_BYTES))
        except FalhaRede as exc:
            situacao.falhas.append(f"falha de rede: {exc}")
            continue
        if resposta.status in (401, 402, 403, 429):
            motivo = "cota ou ritmo (http 429)" if resposta.status == 429 else f"chave ou plano (http {resposta.status})"
            situacao.falhas.append(motivo)
            situacao.pendentes = len(termos) - i - 1
            break
        if resposta.status != 200 or resposta.truncada:
            situacao.falhas.append(f"http {resposta.status}" if resposta.status != 200 else "resposta maior que o teto")
            continue
        try:
            itens = ler_resposta(resposta.corpo, consulta=termo)
        except RespostaIlegivel as exc:
            situacao.falhas.append(str(exc))
            continue
        situacao.lidos += 1
        situacao.materias += len(itens)
        materias.extend(itens)
    return materias, situacao
