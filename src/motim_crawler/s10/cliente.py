"""Cliente dos feeds do S10: as regras de conduta do GET simples, para feed e arquivo.

As mesmas regras do cliente de páginas (decisões 11, 27 e 28 da proposta do
crawler), aplicadas a RSS, Atom e ao zip de dados abertos:

- o User-Agent identifica o crawler e leva a URL da página da Motim sobre ele;
  sem essa URL o cliente nem nasce;
- o robots.txt de cada host é lido antes do primeiro pedido e obedecido;
  robots.txt ilegível conta como proibido;
- 403 ou 429 desliga o host na rodada inteira, sem nova tentativa e sem troca
  de User-Agent;
- redirecionamento não é seguido: o relatório traz só o código HTTP, sem o
  destino, que é texto do portal e iria para o log público;
- timeout explícito, intervalo mínimo por host (ou o ``Crawl-delay`` do
  robots.txt, se maior, com o mesmo limite da checagem de links), teto de bytes
  por pedido e teto de pedidos e de bytes por rodada. Batido o teto da rodada,
  nenhum pedido sai.
"""

from __future__ import annotations

import time
from collections.abc import Callable
from dataclasses import dataclass
from urllib.parse import urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

from motim_crawler import __version__
from motim_crawler.paginas.cliente import CRAWL_DELAY_MAXIMO_SEGUNDOS, NOME_ROBO
from motim_crawler.paginas.robots import ler_robots
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, Transporte

TIMEOUT_SEGUNDOS = 20.0
INTERVALO_MINIMO_HOST_SEGUNDOS = 2.0
TETO_BYTES_FEED = 2_000_000
# Tetos da rodada inteira (pedidos de feed, de arquivo e de robots.txt).
TETO_PEDIDOS_RODADA = 400
TETO_BYTES_RODADA = 300_000_000
ACEITA = "application/rss+xml, application/atom+xml, application/xml, text/xml, application/zip;q=0.9, */*;q=0.1"

LIDA = "lida"
ROBOTS_PROIBE = "robots_proibe"
BLOQUEADA = "bloqueada"
REDIRECIONADA = "redirecionada"
ERRO = "erro"
HOST_DESLIGADO = "host_desligado"
TETO = "teto"


def user_agent(contato: str) -> str:
    """O User-Agent do S10: nome, versão e contato (e-mail da empresa ou URL), sem página obrigatória."""
    if not contato or any(c.isspace() or ord(c) < 33 or c in "();" for c in contato):
        raise ValueError("contato do User-Agent vazio ou com espaço, parêntese ou ponto e vírgula")
    return f"{NOME_ROBO}/{__version__} (+{contato}; leitor de notícias da Motim; respeita robots.txt)"


@dataclass(frozen=True)
class ResultadoFeed:
    desfecho: str
    url: str
    http_status: int | None = None
    corpo: bytes = b""
    detalhe: str | None = None


class ClienteFeeds:
    """Um por rodada: guarda o robots.txt lido, o ritmo e os hosts desligados."""

    def __init__(self, transporte: Transporte, *, contato: str, timeout: float = TIMEOUT_SEGUNDOS,
                 intervalo_host: float = INTERVALO_MINIMO_HOST_SEGUNDOS,
                 teto_pedidos: int = TETO_PEDIDOS_RODADA, teto_bytes: int = TETO_BYTES_RODADA,
                 dormir: Callable[[float], None] = time.sleep, agora: Callable[[], float] = time.monotonic) -> None:
        self._transporte = transporte
        self.transporte = transporte
        self.user_agent = user_agent(contato)
        self.timeout = timeout
        self.intervalo_host = intervalo_host
        self.teto_pedidos = teto_pedidos
        self.teto_bytes = teto_bytes
        self._dormir = dormir
        self.dormir = dormir
        self._agora = agora
        self.pedidos = 0
        self.bytes_lidos = 0
        self.desligados: dict[str, str] = {}
        self._robots: dict[str, RobotFileParser | None] = {}
        self._intervalo: dict[str, float] = {}
        self._ultimo: dict[str, float] = {}

    def _pedir(self, url: str, host: str, teto_bytes: int) -> RespostaPagina:
        ultimo = self._ultimo.get(host)
        if ultimo is not None:
            espera = self._intervalo.get(host, self.intervalo_host) - (self._agora() - ultimo)
            if espera > 0:
                self._dormir(espera)
        self.pedidos += 1
        try:
            resposta = self._transporte(Requisicao(url, {"User-Agent": self.user_agent, "Accept": ACEITA},
                                                   self.timeout, teto_bytes))
        finally:
            self._ultimo[host] = self._agora()
        self.bytes_lidos += len(resposta.corpo)
        return resposta

    def _robots_do_host(self, esquema: str, host: str, netloc: str) -> RobotFileParser | None:
        if host in self._robots:
            return self._robots[host]
        parser: RobotFileParser | None = RobotFileParser()
        try:
            resposta = self._pedir(urlunsplit((esquema, netloc, "/robots.txt", "", "")), host, 500_000)
        except FalhaRede:
            parser = None
        else:
            if resposta.status == 429:
                self.desligados[host] = "http 429 no robots.txt"
                parser = None
            elif resposta.status == 200:
                parser = ler_robots(resposta)  # None: cortado ou escrito de um jeito que não se lê
            elif resposta.status in (401, 403):
                parser.disallow_all = True
            elif 400 <= resposta.status < 500:
                parser.allow_all = True
            else:
                parser = None  # 3xx (não seguido) e 5xx: ilegível, conta como proibido
        if parser is not None:
            atraso = parser.crawl_delay(NOME_ROBO)
            if atraso:
                self._intervalo[host] = max(self.intervalo_host, float(min(atraso, CRAWL_DELAY_MAXIMO_SEGUNDOS)))
        self._robots[host] = parser
        return parser

    def ler(self, url: str, *, teto_bytes: int = TETO_BYTES_FEED) -> ResultadoFeed:
        """Lê um feed ou arquivo. Nunca levanta por causa da fonte: o desfecho diz o que houve."""
        partes = urlsplit(url)
        host = (partes.hostname or "").lower()
        if partes.scheme != "https" or not host:
            return ResultadoFeed(ERRO, url, detalhe="a fonte precisa ser uma URL https")
        if host in self.desligados:
            return ResultadoFeed(HOST_DESLIGADO, url, detalhe=self.desligados[host])
        # O robots.txt de um host novo também é um pedido: sobra espaço para os dois?
        precisa = 1 if host in self._robots else 2
        if self.pedidos + precisa > self.teto_pedidos or self.bytes_lidos >= self.teto_bytes:
            return ResultadoFeed(TETO, url, detalhe="teto de pedidos ou de bytes da rodada")
        robots = self._robots_do_host(partes.scheme, host, partes.netloc)
        if host in self.desligados:
            return ResultadoFeed(BLOQUEADA, url, 429, detalhe=self.desligados[host])
        if robots is None:
            return ResultadoFeed(ERRO, url, detalhe="robots.txt ilegível: na dúvida, não pede")
        if not robots.can_fetch(NOME_ROBO, url):
            return ResultadoFeed(ROBOTS_PROIBE, url, detalhe="robots.txt proíbe")
        try:
            resposta = self._pedir(url, host, teto_bytes)
        except FalhaRede as exc:
            return ResultadoFeed(ERRO, url, detalhe=f"falha de rede: {exc}")
        if resposta.status in (403, 429):
            self.desligados[host] = f"http {resposta.status}"
            return ResultadoFeed(BLOQUEADA, url, resposta.status, detalhe=self.desligados[host])
        if 300 <= resposta.status < 400:
            # Só o código: o endereço de destino é texto do portal, e o relatório vai para o log público.
            return ResultadoFeed(REDIRECIONADA, url, resposta.status, detalhe=f"http {resposta.status}")
        if resposta.status != 200:
            return ResultadoFeed(ERRO, url, resposta.status, detalhe=f"http {resposta.status}")
        if resposta.truncada:
            return ResultadoFeed(ERRO, url, 200, detalhe="arquivo maior que o teto de bytes: lido pela metade não vale")
        return ResultadoFeed(LIDA, url, 200, resposta.corpo)
