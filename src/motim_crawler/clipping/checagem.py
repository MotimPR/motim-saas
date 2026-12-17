"""Checagem de link vivo: abre o link de cada matéria, com conduta, e diz se a página ainda existe.

``python -m motim_crawler.clipping checar --marca SLUG [--limite N] [--abrir --contato URL_OU_EMAIL]``

Conduta, a mesma do cliente de feeds do S10 (``s10.cliente``), com o seguimento de redirecionamento feito aqui:
- o User-Agent identifica o robô (``MotimNews``), a versão e um contato; sem contato o cliente nem nasce;
- o robots.txt de cada host é lido antes do primeiro pedido e obedecido, também no host para onde um redirecionamento
  leva; robots.txt ilegível (erro de rede, 3xx, 5xx) conta como proibido, e o link fica sem ser pedido;
- 403 ou 429 (também no robots.txt) desliga o host na rodada inteira, sem nova tentativa e sem troca de User-Agent;
- ritmo baixo: intervalo mínimo por host (10 s, ou o Crawl-delay do robots.txt quando maior) e entre dois pedidos
  quaisquer (1 s); os links são abertos alternando os hosts, para o intervalo por host não virar fila;
- só GET, sem cookie, sem Referer, sem disfarce de navegador; timeout explícito; teto de bytes por página e tetos de
  pedidos e de bytes da rodada. Batido o teto, nenhum pedido sai;
- redirecionamento é seguido aqui, um salto por vez (até 5), cada salto passando pelas mesmas regras.

O que se guarda de cada página (decisão do Felipe, 17/12/2026): só metadados. O status HTTP, a URL final, o título lido
e o sha256 do que foi lido; o texto da página não sai daqui.

Resultado de cada link (o check de clipping.checagens.resultado):
- ``viva``: 200, e a URL final é a mesma página (mesma chave do painel) que a original;
- ``redirecionada``: 200 noutro endereço;
- ``inicio``: o redirecionamento terminou na página inicial do site, com a original fora dela (matéria tirada);
- ``nao_encontrada``: 404 ou 410; ``erro_http``: outro status, ou 3xx sem destino;
- ``bloqueada``: 403 ou 429; ``robots_proibe``; ``nao_pedida``: teto da rodada, host já desligado, robots.txt ilegível
  ou endereço que não é http(s);
- ``erro_rede``; ``redirecionamentos_demais``.

Sem ``--abrir`` é simulação: lê do banco os links da marca, diz quantos seriam abertos e em quantos hosts, e não abre
nenhum. A primeira rodada nos links reais só com o OK do Felipe.

Códigos de saída: 0 certo (link morto é resultado, não falha); 1 falha da API; 2 argumento; 7 variável de ambiente.
"""

from __future__ import annotations

import hashlib
import html
import re
import time
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from datetime import datetime
from typing import TextIO
from urllib.parse import urljoin, urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

from motim_crawler import __version__
from motim_crawler.clipping.api import ClienteApi
from motim_crawler.geo.painel import chave_de_url
from motim_crawler.paginas.cliente import NOME_ROBO
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, Transporte
from motim_crawler.relogio import Relogio

TIMEOUT_SEGUNDOS = 20.0
INTERVALO_MINIMO_HOST_SEGUNDOS = 10.0
INTERVALO_MINIMO_GERAL_SEGUNDOS = 1.0
CRAWL_DELAY_MAXIMO_SEGUNDOS = 120.0
TETO_BYTES_PAGINA = 2_000_000
TETO_BYTES_ROBOTS = 500_000
TETO_PEDIDOS_RODADA = 3000
TETO_BYTES_RODADA = 500_000_000
MAX_REDIRECIONAMENTOS = 5
ACEITA = "text/html, application/xhtml+xml;q=0.9, */*;q=0.1"
ROBO = f"{NOME_ROBO}/{__version__}"

VIVA = "viva"
REDIRECIONADA = "redirecionada"
INICIO = "inicio"
NAO_ENCONTRADA = "nao_encontrada"
ERRO_HTTP = "erro_http"
BLOQUEADA = "bloqueada"
ROBOTS_PROIBE = "robots_proibe"
NAO_PEDIDA = "nao_pedida"
ERRO_REDE = "erro_rede"
REDIRECIONAMENTOS_DEMAIS = "redirecionamentos_demais"
RESULTADOS = (VIVA, REDIRECIONADA, INICIO, NAO_ENCONTRADA, ERRO_HTTP, BLOQUEADA, ROBOTS_PROIBE, NAO_PEDIDA, ERRO_REDE,
              REDIRECIONAMENTOS_DEMAIS)

_TITULO = re.compile(r"<title[^>]*>(.*?)</title\s*>", re.IGNORECASE | re.DOTALL)
_CONTROLE = re.compile("[\x00-\x1f\x7f\ud800-\udfff]")


def user_agent(contato: str) -> str:
    """O User-Agent da checagem: nome, versão e contato (URL da página sobre o robô ou e-mail da empresa)."""
    if not contato or any(c.isspace() or ord(c) < 33 or c in "();" for c in contato):
        raise ValueError("contato do User-Agent vazio ou com espaço, parêntese ou ponto e vírgula")
    return f"{ROBO} (+{contato}; conferência de links de matérias da Motim; respeita robots.txt)"


@dataclass(frozen=True)
class Checagem:
    resultado: str
    status_http: int | None = None
    url_final: str | None = None
    titulo_lido: str | None = None
    hash_conteudo: str | None = None
    detalhe: str | None = None


def _cabecalho(resposta: RespostaPagina, nome: str) -> str:
    return next((v for k, v in resposta.cabecalhos.items() if k.lower() == nome), "")


def _texto(corpo: bytes, resposta: RespostaPagina) -> str:
    charset = "utf-8"
    for parte in _cabecalho(resposta, "content-type").split(";")[1:]:
        chave, _, valor = parte.strip().partition("=")
        if chave.lower() == "charset" and valor:
            charset = valor.strip("\"' ")
    try:
        return corpo.decode(charset, errors="replace")
    except LookupError:
        return corpo.decode("utf-8", errors="replace")


def titulo_da_pagina(resposta: RespostaPagina) -> str | None:
    """O <title> da página HTML, sem entidade, espaço repetido nem caractere de controle, até 1000 caracteres."""
    tipo = _cabecalho(resposta, "content-type").split(";")[0].strip().lower()
    if tipo not in ("", "text/html", "application/xhtml+xml"):
        return None
    achado = _TITULO.search(_texto(resposta.corpo[:300_000], resposta))
    if not achado:
        return None
    titulo = " ".join(_CONTROLE.sub(" ", html.unescape(achado.group(1))).split())
    return titulo[:1000] or None


def _limpa(url: str) -> str:
    """O endereço sem o fragmento, que não vai ao servidor."""
    partes = urlsplit(url)
    return urlunsplit((partes.scheme, partes.netloc, partes.path, partes.query, ""))


def _e_inicio(original: str, final: str) -> bool:
    fim = urlsplit(final)
    return fim.path in ("", "/") and not fim.query and urlsplit(original).path not in ("", "/")


class ClienteLinks:
    """Um por rodada: guarda o robots.txt lido, o ritmo, os tetos e os hosts desligados."""

    def __init__(self, transporte: Transporte, *, contato: str, timeout: float = TIMEOUT_SEGUNDOS,
                 intervalo_host: float = INTERVALO_MINIMO_HOST_SEGUNDOS,
                 intervalo_geral: float = INTERVALO_MINIMO_GERAL_SEGUNDOS,
                 teto_pedidos: int = TETO_PEDIDOS_RODADA, teto_bytes: int = TETO_BYTES_RODADA,
                 teto_bytes_pagina: int = TETO_BYTES_PAGINA,
                 dormir: Callable[[float], None] = time.sleep, agora: Callable[[], float] = time.monotonic) -> None:
        self._transporte = transporte
        self.user_agent = user_agent(contato)
        self.timeout = timeout
        self.intervalo_host = intervalo_host
        self.intervalo_geral = intervalo_geral
        self.teto_pedidos = teto_pedidos
        self.teto_bytes = teto_bytes
        self.teto_bytes_pagina = teto_bytes_pagina
        self._dormir = dormir
        self._agora = agora
        self.pedidos = 0
        self.bytes_lidos = 0
        self.desligados: dict[str, str] = {}
        self._robots: dict[str, RobotFileParser | None] = {}
        self._intervalo: dict[str, float] = {}
        self._ultimo: dict[str, float] = {}
        self._ultimo_geral: float | None = None

    def _esperar(self, host: str) -> None:
        agora = self._agora()
        espera = 0.0
        if self._ultimo_geral is not None:
            espera = self.intervalo_geral - (agora - self._ultimo_geral)
        ultimo = self._ultimo.get(host)
        if ultimo is not None:
            espera = max(espera, self._intervalo.get(host, self.intervalo_host) - (agora - ultimo))
        if espera > 0:
            self._dormir(espera)

    def _pedir(self, url: str, host: str, teto_bytes: int) -> RespostaPagina:
        self._esperar(host)
        self.pedidos += 1
        try:
            resposta = self._transporte(Requisicao(url, {"User-Agent": self.user_agent, "Accept": ACEITA},
                                                   self.timeout, teto_bytes))
        finally:
            self._ultimo[host] = self._ultimo_geral = self._agora()
        self.bytes_lidos += len(resposta.corpo)
        return resposta

    def _robots_do_host(self, esquema: str, host: str, netloc: str) -> RobotFileParser | None:
        if host in self._robots:
            return self._robots[host]
        parser: RobotFileParser | None = RobotFileParser()
        try:
            resposta = self._pedir(urlunsplit((esquema, netloc, "/robots.txt", "", "")), host, TETO_BYTES_ROBOTS)
        except FalhaRede:
            parser = None
        else:
            if resposta.status in (403, 429):
                self.desligados[host] = f"http {resposta.status} no robots.txt"
                parser = None
            elif resposta.status == 200:
                parser.parse(resposta.corpo.decode("utf-8", errors="replace").splitlines())
            elif resposta.status == 401:
                parser.disallow_all = True
            elif 400 <= resposta.status < 500:
                parser.allow_all = True
            else:
                parser = None  # 3xx (não seguido) e 5xx: ilegível, conta como proibido
        if parser is not None:
            atraso = parser.crawl_delay(NOME_ROBO)
            if atraso:
                self._intervalo[host] = min(max(self.intervalo_host, float(atraso)), CRAWL_DELAY_MAXIMO_SEGUNDOS)
        self._robots[host] = parser
        return parser

    def checar(self, url: str) -> Checagem:
        """Abre o link e diz o que houve. Nunca levanta por causa do site: o resultado diz."""
        atual = _limpa(url.strip())
        for _ in range(MAX_REDIRECIONAMENTOS + 1):
            partes = urlsplit(atual)
            host = (partes.hostname or "").lower()
            if partes.scheme not in ("http", "https") or not host:
                return Checagem(NAO_PEDIDA, detalhe="endereço que não é http ou https")
            if host in self.desligados:
                return Checagem(NAO_PEDIDA, detalhe=f"host desligado na rodada ({self.desligados[host]})")
            precisa = 1 if host in self._robots else 2
            if self.pedidos + precisa > self.teto_pedidos or self.bytes_lidos >= self.teto_bytes:
                return Checagem(NAO_PEDIDA, detalhe="teto de pedidos ou de bytes da rodada")
            robots = self._robots_do_host(partes.scheme, host, partes.netloc)
            if host in self.desligados:
                status = 429 if "429" in self.desligados[host] else 403
                return Checagem(BLOQUEADA, status, detalhe=self.desligados[host])
            if robots is None:
                return Checagem(NAO_PEDIDA, detalhe="robots.txt ilegível: na dúvida, não pede")
            if not robots.can_fetch(NOME_ROBO, atual):
                return Checagem(ROBOTS_PROIBE, detalhe="robots.txt proíbe")
            try:
                resposta = self._pedir(atual, host, self.teto_bytes_pagina)
            except FalhaRede as exc:
                return Checagem(ERRO_REDE, detalhe=f"falha de rede: {exc}"[:500])
            status = resposta.status
            if status in (403, 429):
                self.desligados[host] = f"http {status}"
                return Checagem(BLOQUEADA, status, detalhe=self.desligados[host])
            if 300 <= status < 400:
                destino = _cabecalho(resposta, "location").strip()
                if not destino:
                    return Checagem(ERRO_HTTP, status, detalhe="redirecionamento sem destino")
                atual = _limpa(urljoin(atual, destino))
                continue
            if status in (404, 410):
                return Checagem(NAO_ENCONTRADA, status)
            if status != 200:
                return Checagem(ERRO_HTTP, status)
            if chave_de_url(atual) == chave_de_url(url):
                resultado = VIVA
            elif _e_inicio(url, atual):
                resultado = INICIO
            else:
                resultado = REDIRECIONADA
            detalhe = "página maior que o teto de bytes: título e hash da parte lida" if resposta.truncada else None
            return Checagem(resultado, 200, atual[:2000], titulo_da_pagina(resposta),
                            hashlib.sha256(resposta.corpo).hexdigest(), detalhe)
        return Checagem(REDIRECIONAMENTOS_DEMAIS, detalhe=f"mais de {MAX_REDIRECIONAMENTOS} redirecionamentos")


def alternar_hosts(links: Iterable[tuple[int, str]]) -> list[tuple[int, str]]:
    """Os links na ordem em que saem: um de cada host por volta, para o intervalo por host não virar fila."""
    por_host: dict[str, list[tuple[int, str]]] = {}
    for materia_id, url in links:
        por_host.setdefault((urlsplit(url).hostname or "").lower(), []).append((materia_id, url))
    filas = list(por_host.values())
    saida: list[tuple[int, str]] = []
    volta = 0
    while len(saida) < sum(len(f) for f in filas):
        for fila in filas:
            if volta < len(fila):
                saida.append(fila[volta])
        volta += 1
    return saida


def links_da_marca(api: ClienteApi, marca: str) -> list[tuple[int, str]]:
    """(id, url original) das matérias não excluídas da marca, em ordem de id."""
    linhas = api.ler("materias", "id,url_original", [("marca", f"eq.{marca}"), ("excluida_em", "is.null")],
                     "ler os links da marca")
    return [(linha["id"], linha["url_original"]) for linha in linhas
            if isinstance(linha.get("id"), int) and isinstance(linha.get("url_original"), str)]


def linha_de_checagem(materia_id: int, checada_em: datetime, checagem: Checagem) -> dict:
    return {"materia_id": materia_id, "checada_em": checada_em.isoformat(), "resultado": checagem.resultado,
            "status_http": checagem.status_http, "url_final": checagem.url_final, "titulo_lido": checagem.titulo_lido,
            "hash_conteudo": checagem.hash_conteudo, "detalhe": checagem.detalhe, "robo": ROBO}


def rodar(api: ClienteApi, cliente: ClienteLinks, links: Sequence[tuple[int, str]], relogio: Relogio,
          saida: TextIO, *, gravar_a_cada: int = 20) -> dict[str, int]:
    """Abre cada link, grava as checagens em lotes e devolve a contagem por resultado. Levanta ``ErroApi``."""
    contagem: dict[str, int] = {}
    lote: list[dict] = []
    ultima: datetime | None = None
    for i, (materia_id, url) in enumerate(alternar_hosts(links), 1):
        checagem = cliente.checar(url)
        checada_em = relogio()
        # Duas checagens da mesma matéria nunca caem no mesmo instante (chave única), e o relógio parado dos testes
        # também não as junta.
        if ultima is not None and checada_em <= ultima:
            checada_em = ultima.replace(microsecond=ultima.microsecond + 1) if ultima.microsecond < 999_999 else ultima
        ultima = checada_em
        lote.append(linha_de_checagem(materia_id, checada_em, checagem))
        contagem[checagem.resultado] = contagem.get(checagem.resultado, 0) + 1
        if len(lote) >= gravar_a_cada:
            api.inserir("checagens", lote, "materia_id,checada_em", "gravar checagens")
            lote = []
            print(f"checagem: {i} de {len(links)} links", file=saida)
    api.inserir("checagens", lote, "materia_id,checada_em", "gravar checagens")
    return contagem
