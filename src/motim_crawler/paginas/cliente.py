"""Cliente do GET simples: as regras de conduta da página fora do LinkedIn.

Decisão 11 de 13/11/2026 e a seção "Páginas fora do LinkedIn" da proposta:

- Só a URL do resultado, já guardada na evidência. Sem seguir link nem
  rastrear o site.
- Nunca LinkedIn: o host é conferido com sufixo exato ("br.linkedin.com" é
  LinkedIn; "linkedin.com.exemplo.net" não é), antes de qualquer pedido.
- O robots.txt de cada host é lido antes da primeira página, com
  ``urllib.robotparser``, e obedecido para o nosso User-Agent. robots.txt que
  não se lê (erro, redirecionamento) conta como proibido: na dúvida, não pede.
  O ``Crawl-delay`` dele, se maior, vira o intervalo do host, com o mesmo
  limite da checagem de links.
- Para no primeiro 403 ou 429 (na página ou no robots.txt) e desliga a fonte
  na rodada inteira. Página de bloqueio com status 200 (captcha, desafio,
  "ative o JavaScript") também é bloqueio.
- Redirecionamento para outro domínio ou para a página inicial é
  inconclusivo. 404 e 410 dizem "cargo a reverificar", nunca descarte.
- Sem navegador e sem fallback: nenhuma URL de resgate, nenhuma troca de UA.
- O User-Agent leva a URL da página da Motim sobre o crawler (decisão 28 de
  15/11/2026): sem ela, o cliente nem nasce.
- Timeout explícito, teto de páginas e de bytes por rodada, teto de páginas
  e intervalo mínimo por host.
"""

from __future__ import annotations

import time
from collections.abc import Callable
from dataclasses import dataclass
from enum import StrEnum
from urllib.parse import urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

from motim_crawler import __version__
from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.paginas.config import validar_url_sobre
from motim_crawler.paginas.extrator import ConteudoPagina, extrair
from motim_crawler.paginas.robots import ler_robots
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, Transporte

FONTE_PAGINA = "pagina_web"

# O nome que o robots.txt enxerga. O User-Agent inteiro sai de user_agent():
# identifica o crawler e a Motim, com a URL da página que explica o crawler e
# como pedir para sair, sem disfarce de navegador e sem e-mail pessoal.
NOME_ROBO = "MotimNews"

TIMEOUT_SEGUNDOS = 10.0
# Tetos por rodada (hipótese até medir): cada página é um pedido; o robots.txt
# de cada host conta à parte em ``pedidos``, mas soma nos bytes.
TETO_PAGINAS_POR_RODADA = 50
TETO_BYTES_POR_RODADA = 20_000_000
TETO_BYTES_POR_PAGINA = 1_000_000
TETO_PAGINAS_POR_HOST = 3
INTERVALO_MINIMO_HOST_SEGUNDOS = 2.0
# O limite do ``Crawl-delay``, igual ao da checagem de links (clipping/checagem.py). O S10 e a Sólides usam este.
CRAWL_DELAY_MAXIMO_SEGUNDOS = 120.0

_HOSTS_LINKEDIN = ("linkedin.com", "lnkd.in")

# Sinais de página de bloqueio com status 200, no texto visível (normalizado)
# ou no HTML cru.
SINAIS_BLOQUEIO_TEXTO: tuple[str, ...] = (
    "captcha", "are you a robot", "voce e um robo", "access denied", "acesso negado", "attention required",
    "enable javascript", "ative o javascript", "habilite o javascript", "checking your browser",
    "verificando seu navegador", "just a moment", "request blocked", "requisicao bloqueada",
)
SINAIS_BLOQUEIO_HTML: tuple[str, ...] = ("cf-challenge", "challenge-platform", "cf_chl_", "g-recaptcha")


class Desfecho(StrEnum):
    LIDA = "lida"
    # Nunca pedida: LinkedIn, esquema que não é http(s), URL ilegível.
    RECUSADA = "recusada"
    ROBOTS_PROIBE = "robots_proibe"
    # 403, 429 ou página de bloqueio: a fonte para na rodada.
    BLOQUEADA = "bloqueada"
    # Para outro domínio ou para a página inicial: inconclusivo, não evidência.
    REDIRECIONADA = "redirecionada"
    # 404 ou 410: o sinal é "cargo a reverificar", nunca descarte.
    NAO_ENCONTRADA = "nao_encontrada"
    ERRO = "erro"
    # A fonte já tinha parado nesta rodada, ou o teto acabou: não pedida.
    FONTE_DESLIGADA = "fonte_desligada"
    TETO = "teto"


@dataclass(frozen=True)
class ResultadoPagina:
    desfecho: Desfecho
    url: str
    http_status: int | None = None
    conteudo: ConteudoPagina | None = None
    # O transporte entregou o corpo de outra URL do mesmo host: o texto vale,
    # o JSON-LD não (pode ser de outra entidade).
    redirecionada: bool = False
    detalhe: str | None = None

    @property
    def confia_jsonld(self) -> bool:
        return self.conteudo is not None and not self.redirecionada and not self.conteudo.jsonld_invalido


def user_agent(url_sobre: str) -> str:
    """O User-Agent, com a URL da página da Motim sobre o crawler (decisão 28)."""
    return f"{NOME_ROBO}/{__version__} (+{validar_url_sobre(url_sobre)}; crawler de pesquisa da Motim; respeita robots.txt)"


def host_e_linkedin(host: str) -> bool:
    """Host do LinkedIn por sufixo exato, nunca por substring."""
    host = host.lower().rstrip(".")
    return any(host == h or host.endswith("." + h) for h in _HOSTS_LINKEDIN)


def _host(url: str) -> tuple[str, str] | None:
    """(esquema, host) de uma URL http(s), ou None."""
    try:
        partes = urlsplit(url.strip())
        host = (partes.hostname or "").lower()
    except ValueError:
        return None
    if partes.scheme.lower() not in ("http", "https") or not host:
        return None
    return partes.scheme.lower(), host


def _e_raiz(url: str) -> bool:
    return urlsplit(url).path in ("", "/")


def _charset(cabecalhos) -> str:
    tipo = next((v for k, v in cabecalhos.items() if k.lower() == "content-type"), "")
    for parte in tipo.split(";")[1:]:
        chave, _, valor = parte.strip().partition("=")
        if chave.lower() == "charset" and valor:
            return valor.strip("\"' ")
    return "utf-8"


def _tipo_html(cabecalhos) -> bool:
    tipo = next((v for k, v in cabecalhos.items() if k.lower() == "content-type"), "")
    tipo = tipo.split(";")[0].strip().lower()
    return tipo in ("", "text/html", "application/xhtml+xml")


def _decodificar(corpo: bytes, cabecalhos) -> str:
    try:
        return corpo.decode(_charset(cabecalhos), errors="replace")
    except LookupError:
        return corpo.decode("utf-8", errors="replace")


def pagina_de_bloqueio(html_texto: str, conteudo: ConteudoPagina) -> bool:
    cru = html_texto[:20000].lower()
    if any(sinal in cru for sinal in SINAIS_BLOQUEIO_HTML):
        return True
    visivel = normalizar_regra(conteudo.texto()[:5000])
    return any(sinal in visivel for sinal in SINAIS_BLOQUEIO_TEXTO)


class ClientePaginas:
    """Um por rodada: guarda os tetos, o robots.txt lido e a fonte desligada."""

    codigo = FONTE_PAGINA

    def __init__(
        self,
        transporte: Transporte,
        *,
        url_sobre: str,
        teto_paginas: int = TETO_PAGINAS_POR_RODADA,
        teto_bytes: int = TETO_BYTES_POR_RODADA,
        teto_bytes_pagina: int = TETO_BYTES_POR_PAGINA,
        teto_por_host: int = TETO_PAGINAS_POR_HOST,
        timeout: float = TIMEOUT_SEGUNDOS,
        intervalo_host: float = INTERVALO_MINIMO_HOST_SEGUNDOS,
        dormir: Callable[[float], None] = time.sleep,
        agora: Callable[[], float] = time.monotonic,
    ) -> None:
        if timeout <= 0:
            raise ValueError("o timeout precisa ser positivo")
        self._transporte = transporte
        self.user_agent = user_agent(url_sobre)
        self.teto_paginas = teto_paginas
        self.teto_bytes = teto_bytes
        self.teto_bytes_pagina = teto_bytes_pagina
        self.teto_por_host = teto_por_host
        self.timeout = timeout
        self.intervalo_host = intervalo_host
        self._dormir = dormir
        self._agora = agora
        # Pedidos feitos (páginas e robots.txt), páginas pedidas e bytes lidos.
        self.pedidos = 0
        self.paginas = 0
        self.bytes_lidos = 0
        # Motivo da parada da fonte nesta rodada (403, 429, bloqueio), ou None.
        self.desligada: str | None = None
        self._robots: dict[str, RobotFileParser | None] = {}
        self._intervalo: dict[str, float] = {}
        self._ultimo: dict[str, float] = {}
        self._por_host: dict[str, int] = {}

    def _pedir(self, url: str, host: str) -> RespostaPagina:
        intervalo = self._intervalo.get(host, self.intervalo_host)
        ultimo = self._ultimo.get(host)
        if ultimo is not None:
            espera = intervalo - (self._agora() - ultimo)
            if espera > 0:
                self._dormir(espera)
        self.pedidos += 1
        try:
            resposta = self._transporte(Requisicao(
                url, {"User-Agent": self.user_agent, "Accept": "text/html,application/xhtml+xml"},
                self.timeout, self.teto_bytes_pagina))
        finally:
            self._ultimo[host] = self._agora()
        self.bytes_lidos += len(resposta.corpo)
        return resposta

    def _robots_do_host(self, esquema: str, host: str, porta_url: str) -> RobotFileParser | None | str:
        """O robots.txt do host (lido uma vez por rodada), None se ilegível, ou o motivo da parada."""
        if host in self._robots:
            return self._robots[host]
        url = urlunsplit((esquema, porta_url, "/robots.txt", "", ""))
        try:
            resposta = self._pedir(url, host)
        except FalhaRede:
            self._robots[host] = None
            return None
        if resposta.status == 429:
            return "http 429 no robots.txt"
        parser = RobotFileParser()
        if resposta.status == 200:
            lido = ler_robots(resposta)
            if lido is None:
                # Cortado, ou escrito de um jeito que não se lê: ilegível, conta como proibido.
                self._robots[host] = None
                return None
            parser = lido
        elif resposta.status in (401, 403):
            parser.disallow_all = True
        elif 400 <= resposta.status < 500:
            parser.allow_all = True
        else:
            # 3xx (não seguido) e 5xx: ilegível, conta como proibido.
            self._robots[host] = None
            return None
        atraso = parser.crawl_delay(NOME_ROBO)
        if atraso:
            self._intervalo[host] = max(self.intervalo_host, float(min(atraso, CRAWL_DELAY_MAXIMO_SEGUNDOS)))
        self._robots[host] = parser
        return parser

    def ler(self, url: str) -> ResultadoPagina:
        """Lê uma página. Nunca levanta por causa da página: o desfecho diz o que houve."""
        partes = _host(url)
        if partes is None:
            return ResultadoPagina(Desfecho.RECUSADA, url, detalhe="url que não é http(s)")
        esquema, host = partes
        if host_e_linkedin(host):
            return ResultadoPagina(Desfecho.RECUSADA, url, detalhe="LinkedIn: nenhum robô abre o LinkedIn")
        if self.desligada is not None:
            return ResultadoPagina(Desfecho.FONTE_DESLIGADA, url, detalhe=self.desligada)
        if self.paginas >= self.teto_paginas or self.bytes_lidos >= self.teto_bytes:
            return ResultadoPagina(Desfecho.TETO, url, detalhe="teto de páginas ou de bytes da rodada")
        if self._por_host.get(host, 0) >= self.teto_por_host:
            return ResultadoPagina(Desfecho.TETO, url, detalhe="teto de páginas do host")

        robots = self._robots_do_host(esquema, host, urlsplit(url).netloc)
        if isinstance(robots, str):
            self.desligada = robots
            return ResultadoPagina(Desfecho.BLOQUEADA, url, 429, detalhe=robots)
        if robots is None:
            return ResultadoPagina(Desfecho.ERRO, url, detalhe="robots.txt ilegível: na dúvida, não pede")
        if not robots.can_fetch(NOME_ROBO, url):
            return ResultadoPagina(Desfecho.ROBOTS_PROIBE, url, detalhe="robots.txt proíbe")

        self.paginas += 1
        self._por_host[host] = self._por_host.get(host, 0) + 1
        try:
            resposta = self._pedir(url, host)
        except FalhaRede as exc:
            return ResultadoPagina(Desfecho.ERRO, url, detalhe=f"falha de rede: {exc}")
        status = resposta.status
        if status in (403, 429):
            self.desligada = f"http {status}"
            return ResultadoPagina(Desfecho.BLOQUEADA, url, status, detalhe=self.desligada)
        if 300 <= status < 400:
            return ResultadoPagina(Desfecho.REDIRECIONADA, url, status, detalhe="redirecionamento não seguido")
        if status in (404, 410):
            return ResultadoPagina(Desfecho.NAO_ENCONTRADA, url, status, detalhe="cargo a reverificar")
        if status != 200:
            return ResultadoPagina(Desfecho.ERRO, url, status, detalhe=f"http {status}")
        if not _tipo_html(resposta.cabecalhos):
            return ResultadoPagina(Desfecho.ERRO, url, status, detalhe="conteúdo que não é HTML")

        redirecionada = resposta.url_final.rstrip("/") != url.strip().rstrip("/")
        if redirecionada:
            final = _host(resposta.url_final)
            if final is None or final[1] != host or _e_raiz(resposta.url_final):
                return ResultadoPagina(Desfecho.REDIRECIONADA, url, status,
                                       detalhe="redirecionada para outro domínio ou para a página inicial")
        texto = _decodificar(resposta.corpo, resposta.cabecalhos)
        conteudo = extrair(texto)
        if pagina_de_bloqueio(texto, conteudo):
            self.desligada = "página de bloqueio com status 200"
            return ResultadoPagina(Desfecho.BLOQUEADA, url, status, detalhe=self.desligada)
        detalhe = "cortada no teto de bytes da página" if resposta.truncada else None
        return ResultadoPagina(Desfecho.LIDA, url, status, conteudo, redirecionada, detalhe)
