"""Cliente da Brave Search API (busca web) e o adaptador de fonte, só com a biblioteca padrão.

Decisão 21 (13/11/2026): a Brave entra só na cota gratuita. Nenhum robô abre
perfil do LinkedIn: da busca, o crawler usa só o título e o trecho que a API
devolve.

Regras deste cliente (mesmo padrão do cliente do HubSpot):
- ``GET https://api.search.brave.com/res/v1/web/search``, com a chave no
  cabeçalho ``X-Subscription-Token``, lida de ``MOTIM_BRAVE_TOKEN``. A chave
  nunca vai na URL, nem em mensagem, log ou relatório. As mensagens levam o
  caminho sem parâmetros e o id da consulta, nunca o texto dela.
- Transporte injetável (os testes nunca tocam a rede), timeout explícito e
  redirecionamento não seguido.
- Desfechos com tipo, os do protocolo de adaptador: ``ErroConta`` (401, 402,
  403: aborta, e o cliente se recusa a chamar de novo), ``ErroCota`` (429
  que não passa com a espera, ou cota do mês esgotada: a fonte para e as
  consultas ficam pendentes), ``ErroTransitorio`` (5xx, rede), ``ErroEstrutura``
  (status bom com forma errada: nunca vale como "ninguém").
- 429 respeita o ``Retry-After`` (acima de ``RETRY_AFTER_MAXIMO_SEGUNDOS``,
  desiste com ``ErroCota``); sem ele, espera crescente com teto. Só 429, 5xx
  e falha de rede se repetem, até ``TENTATIVAS``: a busca é leitura.
- Disjuntor: ``FALHAS_PARA_ABRIR_DISJUNTOR`` falhas seguidas param o cliente
  na rodada.
- Teto de chamadas por rodada e cota do mês, conferida antes de cada
  requisição (cada tentativa conta, porque a Brave pode contá-la).
- Ritmo: intervalo mínimo entre requisições (plano gratuito, a conferir).
- Paginação por ``offset`` até o sinal de fim (``query.more_results_available``)
  ou até o teto de ``offset``; nunca para só porque veio menos que o pedido.
  Bater no teto com resultado sobrando é "saturada". Página repetida encerra
  com motivo.
"""

from __future__ import annotations

import html
import json
import os
import re
import time
import urllib.parse
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import urlsplit

from motim_crawler.adaptadores import (
    Consulta,
    ErroConta,
    ErroCota,
    ErroEstrutura,
    ErroFonte,
    ErroTransitorio,
    ItemBusca,
    ResultadoBusca,
)
from motim_crawler.brave.config import ConfigApi
from motim_crawler.chave import chave_forte
from motim_crawler.higiene import registrador
from motim_crawler.http import (
    FalhaRede,
    Requisicao,
    Transporte,
    cabecalho,
    chave_bem_formada,
    ler_retry_after,
    transporte_urllib,
)
from motim_crawler.motivos import Motivo

FONTE = "brave_search"
BASE_URL = "https://api.search.brave.com"
CAMINHO_BUSCA = "/res/v1/web/search"
VARIAVEL_TOKEN = "MOTIM_BRAVE_TOKEN"

TENTATIVAS = 3
ESPERA_INICIAL_SEGUNDOS = 1.0
ESPERA_TETO_SEGUNDOS = 30.0
RETRY_AFTER_MAXIMO_SEGUNDOS = 60.0
FALHAS_PARA_ABRIR_DISJUNTOR = 5

# Motivos de descarte do adaptador (resultado que nem chega à régua).
DESCARTE_HOST = "host_fora_do_linkedin"
DESCARTE_URL_INVALIDA = "url_invalida"
DESCARTE_NAO_PERFIL = Motivo.URL_NAO_PERFIL.value

log = registrador("motim_crawler.brave")


# Erros próprios (os demais vêm do protocolo de adaptador)

class ErroConfiguracaoBrave(Exception):
    """Token ausente ou malformado. Nenhuma chamada é feita."""


class ErroCotaMensal(ErroCota):
    """A cota do mês, somada no banco, acabou antes desta requisição. Nada foi chamado."""


class ErroDisjuntor(ErroFonte):
    """O disjuntor abriu nesta rodada: falhas seguidas demais."""


class ErroTetoRodada(ErroFonte):
    """O teto de chamadas da rodada acabou antes desta requisição."""


class ErroRequisicao(ErroFonte):
    """Outro 4xx (400, 404, 422): a API recusou o pedido. Não se repete."""


def motivo_da_parada(exc: ErroFonte) -> tuple[Motivo, str]:
    """Cota, teto ou disjuntor param a fonte na rodada: o motivo da consulta e o das que ficaram para trás.

    A descoberta e a sondagem da F0 usam a mesma regra: a consulta em curso e as
    restantes ficam pendentes, e a rodada seguinte começa por elas.
    """
    if isinstance(exc, ErroTetoRodada):
        return Motivo.ADIADO_POR_TETO, "teto de chamadas da rodada atingido antes desta consulta"
    if isinstance(exc, ErroDisjuntor):
        return Motivo.ERRO_API, "disjuntor aberto antes desta consulta"
    return Motivo.COTA, "cota esgotada antes desta consulta"


def token_do_ambiente() -> str:
    token = os.environ.get(VARIAVEL_TOKEN, "").strip()
    if not token:
        raise ErroConfiguracaoBrave(f"{VARIAVEL_TOKEN} não definido: gere a chave no plano gratuito da Brave e "
                                    "preencha o .env (README, \"Brave Search API\")")
    return token


def _codigo_de_erro(corpo: bytes) -> str:
    """Código de erro da Brave (ex.: RATE_LIMITED), nunca o detalhe, que pode ecoar a consulta."""
    try:
        dados = json.loads(corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return ""
    erro = dados.get("error") if isinstance(dados, dict) else None
    codigo = erro.get("code") if isinstance(erro, dict) else None
    if isinstance(codigo, str) and codigo.replace("_", "").isalnum() and len(codigo) <= 64:
        return codigo
    return ""


@dataclass(frozen=True)
class Pagina:
    resultados: list[dict[str, Any]]
    mais: bool


@dataclass(frozen=True)
class Paginacao:
    resultados: list[dict[str, Any]]
    paginas: int
    parada: str  # fim, teto ou pagina_repetida
    consulta_enviada: str

    @property
    def saturada(self) -> bool:
        return self.parada == "teto"


@dataclass
class ClienteBrave:
    """Cliente de uma rodada. Contadores, disjuntor e teto valem para a instância."""

    token: str
    api: ConfigApi
    teto_chamadas: int
    transporte: Transporte = transporte_urllib
    dormir: Callable[[float], None] = time.sleep
    monotonico: Callable[[], float] = time.monotonic
    # Chamada antes de cada requisição: devolve False quando a cota do mês acabou.
    reservar_chamada: Callable[[], bool] | None = None
    falhas_para_abrir: int = FALHAS_PARA_ABRIR_DISJUNTOR
    base_url: str = BASE_URL
    chamadas: int = field(default=0, init=False)
    falhas_seguidas: int = field(default=0, init=False)
    disjuntor_aberto: bool = field(default=False, init=False)
    conta_recusada: bool = field(default=False, init=False)
    # Último X-RateLimit-Remaining visto (ex.: "0, 998"), só para o relatório.
    limite_restante: str | None = field(default=None, init=False)
    _ultima: float | None = field(default=None, init=False, repr=False)

    def __post_init__(self) -> None:
        token = (self.token or "").strip()
        if not token:
            raise ErroConfiguracaoBrave(f"{VARIAVEL_TOKEN} vazio")
        if not chave_bem_formada(token):
            raise ErroConfiguracaoBrave(f"{VARIAVEL_TOKEN} malformado (tem espaço ou caractere de controle)")
        self.token = token
        if self.teto_chamadas < 0:
            raise ValueError("o teto de chamadas não pode ser negativo")

    @classmethod
    def do_ambiente(cls, **opcoes: Any) -> ClienteBrave:
        return cls(token_do_ambiente(), **opcoes)

    def __repr__(self) -> str:
        # Nunca mostra o token, nem em traceback de dataclass.
        return f"ClienteBrave(chamadas={self.chamadas}, disjuntor_aberto={self.disjuntor_aberto})"

    # Uma página, com repetição

    def pagina(self, texto: str, offset: int, rotulo: str) -> Pagina:
        if not 0 <= offset <= self.api.offset_max:
            raise ValueError(f"offset fora do limite configurado (0 a {self.api.offset_max})")
        parametros = [("q", texto), ("count", str(self.api.count_max)), ("offset", str(offset)),
                      ("result_filter", "web")]
        url = f"{self.base_url}{CAMINHO_BUSCA}?{urllib.parse.urlencode(parametros)}"
        cabecalhos = {"Accept": "application/json", "X-Subscription-Token": self.token}
        requisicao = Requisicao("GET", url, cabecalhos, None, self.api.timeout_segundos)
        espera = ESPERA_INICIAL_SEGUNDOS
        for tentativa in range(1, TENTATIVAS + 1):
            ultima = tentativa == TENTATIVAS
            try:
                dados = self._uma_tentativa(requisicao, rotulo)
                return _validar_pagina(dados, rotulo)
            except _Limite as exc:
                if exc.cota or ultima:
                    raise ErroCota(f"{rotulo}: {exc}; a fonte para nesta rodada", http_status=429, chamadas=0) from None
                if exc.retry_after is not None and exc.retry_after > RETRY_AFTER_MAXIMO_SEGUNDOS:
                    raise ErroCota(f"{rotulo}: HTTP 429 com Retry-After de {exc.retry_after:.0f} s, acima do máximo de "
                                   f"{RETRY_AFTER_MAXIMO_SEGUNDOS:.0f} s", http_status=429, chamadas=0) from None
                pausa = exc.retry_after if exc.retry_after is not None else min(espera, ESPERA_TETO_SEGUNDOS)
            except ErroTransitorio:
                if ultima:
                    raise
                pausa = min(espera, ESPERA_TETO_SEGUNDOS)
            log.info("%s: nova tentativa em %.1f s (%d de %d)", rotulo, pausa, tentativa + 1, TENTATIVAS)
            self.dormir(pausa)
            espera = min(espera * 2, ESPERA_TETO_SEGUNDOS)
        raise AssertionError("inalcançável")  # pragma: no cover

    def _esperar_ritmo(self) -> None:
        if self._ultima is None:
            return
        falta = self.api.intervalo_minimo_segundos - (self.monotonico() - self._ultima)
        if falta > 0:
            self.dormir(falta)

    def _uma_tentativa(self, requisicao: Requisicao, rotulo: str) -> Any:
        if self.conta_recusada:
            raise ErroConta(f"{rotulo}: cliente parado por erro de conta nesta rodada", chamadas=0)
        if self.disjuntor_aberto:
            raise ErroDisjuntor(f"{rotulo}: disjuntor aberto nesta rodada ({self.falhas_seguidas} falhas seguidas)",
                                chamadas=0)
        if self.chamadas >= self.teto_chamadas:
            raise ErroTetoRodada(f"{rotulo}: teto de {self.teto_chamadas} chamadas da rodada atingido", chamadas=0)
        if self.reservar_chamada is not None and not self.reservar_chamada():
            raise ErroCotaMensal(f"{rotulo}: cota do mês esgotada; nada chamado", chamadas=0)
        self._esperar_ritmo()
        self.chamadas += 1
        try:
            resposta = self.transporte(requisicao)
        except FalhaRede as exc:
            self._falhou()
            log.warning("%s: falha de rede (%s)", rotulo, exc)
            raise ErroTransitorio(f"{rotulo}: falha de rede ou timeout ({exc})", chamadas=0) from None
        finally:
            self._ultima = self.monotonico()
        status = resposta.status
        log.info("%s -> HTTP %d", rotulo, status)
        restante = cabecalho(resposta.cabecalhos, "X-RateLimit-Remaining")
        if restante is not None and re.fullmatch(r"[0-9 ,]{1,64}", restante):
            self.limite_restante = restante.strip()
        codigo = _codigo_de_erro(resposta.corpo) if status >= 400 else ""
        detalhe = f" ({codigo})" if codigo else ""
        if 200 <= status < 300:
            try:
                dados = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroEstrutura(f"{rotulo}: corpo que não é JSON", http_status=status, chamadas=0) from None
            self.falhas_seguidas = 0
            return dados
        if status == 429:
            self._falhou()
            raise _Limite(f"HTTP 429{detalhe}", retry_after=ler_retry_after(cabecalho(resposta.cabecalhos, "Retry-After")),
                          cota="QUOTA" in codigo.upper())
        if status in (401, 402, 403):
            self.conta_recusada = True
            raise ErroConta(f"{rotulo}: HTTP {status}{detalhe}; confira a chave e o plano da Brave",
                            http_status=status, chamadas=0)
        if status >= 500:
            self._falhou()
            raise ErroTransitorio(f"{rotulo}: HTTP {status}{detalhe}", http_status=status, chamadas=0)
        if 300 <= status < 400:
            raise ErroEstrutura(f"{rotulo}: HTTP {status} (redirecionamento não é seguido)", http_status=status,
                                chamadas=0)
        raise ErroRequisicao(f"{rotulo}: HTTP {status}{detalhe}", http_status=status, chamadas=0)

    def _falhou(self) -> None:
        self.falhas_seguidas += 1
        if self.falhas_seguidas >= self.falhas_para_abrir:
            self.disjuntor_aberto = True

    # Todas as páginas de uma consulta

    def paginar(self, texto: str, rotulo: str) -> Paginacao:
        """Lê da página 0 até o sinal de fim ou o teto de offset. Erro em qualquer página levanta."""
        enviada = urllib.parse.urlencode([("q", texto)])
        resultados: list[dict[str, Any]] = []
        vistas: set[str] = set()
        paginas = 0
        for offset in range(self.api.offset_max + 1):
            pagina = self.pagina(texto, offset, f"{rotulo}, offset {offset}")
            paginas += 1
            urls = [r["url"] for r in pagina.resultados]
            if offset > 0 and urls and all(u in vistas for u in urls):
                # A API devolveu de novo o que já veio: encerra com motivo, sem somar.
                return Paginacao(resultados, paginas, "pagina_repetida", enviada)
            if not pagina.resultados and pagina.mais:
                raise ErroEstrutura(f"{rotulo}, offset {offset}: página vazia com more_results_available",
                                    http_status=200, chamadas=0)
            for resultado in pagina.resultados:
                if resultado["url"] not in vistas:
                    vistas.add(resultado["url"])
                    resultados.append(resultado)
            if not pagina.mais:
                return Paginacao(resultados, paginas, "fim", enviada)
        return Paginacao(resultados, paginas, "teto", enviada)


class _Limite(Exception):
    """429 interno: o laço de repetição decide entre esperar e virar ErroCota."""

    def __init__(self, mensagem: str, *, retry_after: float | None, cota: bool) -> None:
        super().__init__(mensagem)
        self.retry_after = retry_after
        self.cota = cota


def _validar_pagina(dados: Any, rotulo: str) -> Pagina:
    """Confere a página pela estrutura esperada (web.results e o sinal de fim), não só pelo status."""
    if not isinstance(dados, dict):
        raise ErroEstrutura(f"{rotulo}: resposta que não é objeto", http_status=200, chamadas=0)
    web = dados.get("web")
    if not isinstance(web, dict) or not isinstance(web.get("results"), list):
        raise ErroEstrutura(f"{rotulo}: resposta sem web.results", http_status=200, chamadas=0)
    consulta = dados.get("query")
    mais = consulta.get("more_results_available") if isinstance(consulta, dict) else None
    if not isinstance(mais, bool):
        raise ErroEstrutura(f"{rotulo}: resposta sem query.more_results_available", http_status=200, chamadas=0)
    resultados = []
    for resultado in web["results"]:
        if (not isinstance(resultado, dict) or not isinstance(resultado.get("url"), str)
                or not isinstance(resultado.get("title"), str)
                or not isinstance(resultado.get("description", ""), str)):
            raise ErroEstrutura(f"{rotulo}: resultado fora do formato (url, title, description)",
                                http_status=200, chamadas=0)
        resultados.append(resultado)
    return Pagina(resultados, mais)


# Saída do adaptador

_DESTAQUE = re.compile(r"</?(?:strong|b|em|mark)\s*>", re.IGNORECASE)
_ESPACOS = re.compile(r"\s+")


def limpar_texto(texto: str) -> str:
    """Tira as tags de destaque e desfaz as entidades HTML (&amp;, &#x27;...)."""
    sem_tags = _DESTAQUE.sub("", texto)
    return _ESPACOS.sub(" ", _DESTAQUE.sub("", html.unescape(sem_tags))).strip()


def motivo_descarte_url(url: str) -> str | None:
    """None para perfil /in/ do LinkedIn; senão o motivo. Host por sufixo exato."""
    try:
        partes = urlsplit(url.strip())
        host = (partes.hostname or "").lower()
    except ValueError:
        return DESCARTE_URL_INVALIDA
    if partes.scheme.lower() not in ("http", "https") or not host:
        return DESCARTE_URL_INVALIDA
    if host != "linkedin.com" and not host.endswith(".linkedin.com"):
        return DESCARTE_HOST
    if chave_forte(url) is None:
        return DESCARTE_NAO_PERFIL
    return None


@dataclass(frozen=True)
class ItemBrave(ItemBusca):
    """Um resultado da Brave: fonte, consulta, URL, título, trecho e data."""

    fonte: str
    consulta_id: int
    data: str | None


@dataclass(frozen=True)
class ResultadoBrave(ResultadoBusca):
    resultados_brutos: int = 0
    paginas: int = 0
    parada: str = "fim"
    descartes: dict[str, int] = field(default_factory=dict)
    consulta_enviada: str = ""

    @property
    def saturada(self) -> bool:
        return self.parada == "teto"


def _data(resultado: dict[str, Any]) -> str | None:
    for chave in ("page_age", "age"):
        valor = resultado.get(chave)
        if isinstance(valor, str) and valor.strip():
            return valor.strip()[:40]
    return None


class AdaptadorBrave:
    """Adaptador de fonte (protocolo ``AdaptadorFonte``): uma consulta, todas as páginas."""

    codigo = FONTE

    def __init__(self, cliente: ClienteBrave) -> None:
        self.cliente = cliente

    @property
    def limite_restante(self) -> str | None:
        """Último X-RateLimit-Remaining que a Brave mandou (para o relatório)."""
        return self.cliente.limite_restante

    def buscar(self, consulta: Consulta) -> ResultadoBrave:
        rotulo = f"GET {CAMINHO_BUSCA} (consulta {consulta.id})"
        antes = self.cliente.chamadas
        try:
            paginacao = self.cliente.paginar(consulta.texto, rotulo)
        except ErroFonte as exc:
            # As chamadas gastas nesta consulta acompanham o erro.
            exc.chamadas = self.cliente.chamadas - antes
            raise
        itens: list[ItemBusca] = []
        descartes: Counter[str] = Counter()
        for resultado in paginacao.resultados:
            motivo = motivo_descarte_url(resultado["url"])
            if motivo is not None:
                descartes[motivo] += 1
                continue
            itens.append(ItemBrave(
                titulo=limpar_texto(resultado["title"]),
                trecho=limpar_texto(resultado.get("description", "")),
                url=resultado["url"].strip(),
                fonte=FONTE,
                consulta_id=consulta.id,
                data=_data(resultado),
            ))
        return ResultadoBrave(
            itens=itens, chamadas=self.cliente.chamadas - antes, http_status=200,
            resultados_brutos=len(paginacao.resultados), paginas=paginacao.paginas, parada=paginacao.parada,
            descartes=dict(sorted(descartes.items())), consulta_enviada=paginacao.consulta_enviada,
        )
