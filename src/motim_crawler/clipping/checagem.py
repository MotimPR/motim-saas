"""Checagem de link vivo: abre o link de cada matéria, com conduta, e diz se a página ainda existe.

``python -m motim_crawler.clipping checar --marca SLUG [--limite N] [--abrir --contato URL_OU_EMAIL]``

Conduta, a mesma do cliente de feeds do S10 (``s10.cliente``), com o seguimento de redirecionamento feito aqui:
- o User-Agent identifica o robô (``MotimNews``), a versão e um contato; sem contato o cliente nem nasce;
- o robots.txt de cada origem (esquema, host e porta) é lido antes do primeiro pedido e obedecido, também na origem
  para onde um redirecionamento leva. O pedido do robots.txt segue até 5 redirecionamentos (RFC 9309), cada salto
  pelas mesmas regras; robots.txt ilegível (erro de rede, 5xx, redirecionamento demais ou para fora) conta como
  proibido, e o link fica sem ser pedido. O detalhe diz por que o robots.txt foi ilegível (MOT-472), e o proíbe que
  veio de um 401 no robots.txt diz isso também;
- só endereço público: antes de cada pedido e de cada salto, o do robots.txt incluído, host que é IP de loopback, de
  rede privada, link-local, reservado ou multicast, ou ``localhost``, não é pedido (``nao_pedida``). Nome de host passa
  pela mesma regra na hora da conexão (``transporte_checagem``): todo endereço que o DNS devolve é conferido, e a
  conexão vai ao endereço conferido, sem nova resolução no meio. Sem proxy;
- nada que venha do site derruba a rodada: exceção da conexão ou do protocolo vira ``erro_rede``, e o lote de
  checagens já feitas é gravado mesmo quando a rodada para no meio;
- 403 ou 429 (também no robots.txt) desliga o host na rodada inteira, sem nova tentativa e sem troca de User-Agent;
- ritmo baixo: intervalo mínimo por host (10 s, ou o Crawl-delay do robots.txt quando maior) e entre dois pedidos
  quaisquer (1 s); os links são abertos alternando os hosts, para o intervalo por host não virar fila;
- só GET, sem cookie, sem Referer, sem disfarce de navegador; timeout explícito por operação e prazo do corpo inteiro
  (60 s, contados da abertura); teto de bytes por página e tetos de pedidos e de bytes da rodada. Batido o teto, nenhum pedido sai;
- redirecionamento é seguido aqui, um salto por vez (até 5), cada salto passando pelas mesmas regras.

O que se guarda de cada página (decisão do Felipe, 17/12/2026): só metadados. O status HTTP, a URL final, o título lido
e o sha256 do que foi lido; o texto da página não sai daqui.

Resultado de cada link (o check de clipping.checagens.resultado):
- ``viva``: 200, e a URL final é a mesma página (mesma chave do painel) que a original;
- ``redirecionada``: 200 noutro endereço;
- ``inicio``: o redirecionamento terminou na página inicial do site, com a original fora dela (matéria tirada);
- ``nao_encontrada``: 404 ou 410; ``erro_http``: outro status, 3xx sem destino, ou status fora de 100 a 599 (gravado
  sem ``status_http``, com o número no detalhe);
- ``bloqueada``: 403 ou 429; ``robots_proibe``; ``nao_pedida``: teto da rodada, host já desligado, robots.txt ilegível,
  endereço que não é http(s), endereço com porta inválida ou endereço que não é público;
- ``erro_rede``; ``redirecionamentos_demais``.

Sem ``--abrir`` é simulação: lê do banco os links da marca, diz quantos seriam abertos e em quantos hosts, e não abre
nenhum. A primeira rodada nos links reais só com o OK do Felipe.

Códigos de saída: 0 certo (link morto é resultado, não falha); 1 falha da API; 2 argumento; 7 variável de ambiente.
"""

from __future__ import annotations

import hashlib
import html
import http.client
import ipaddress
import re
import socket
import time
import urllib.error
import urllib.request
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from datetime import datetime
from typing import Any, TextIO
from urllib.parse import SplitResult, urljoin, urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

from motim_crawler import __version__
from motim_crawler.clipping.api import ClienteApi
from motim_crawler.geo.painel import chave_de_url
from motim_crawler.paginas.cliente import NOME_ROBO
from motim_crawler.paginas.robots import ler_robots
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, Transporte
from motim_crawler.relogio import Relogio

TIMEOUT_SEGUNDOS = 20.0
# O prazo do pedido inteiro (MOT-484, ponto 1 da revisão da PR 90). O TIMEOUT_SEGUNDOS vale por operação no socket: um
# site que manda um byte a cada 19 s segurava o pedido até o teto de bytes. O corpo é lido em pedaços e, passado este
# prazo desde a abertura, o pedido vira falha de rede.
PRAZO_PEDIDO_SEGUNDOS = 60.0
PEDACO_BYTES = 65_536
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

_CONTROLE = re.compile("[\x00-\x1f\x7f\ud800-\udfff]")
# Contato do User-Agent: URL http(s) ou e-mail, só ASCII visível (o cabeçalho vai em latin-1, e o contato tem de servir
# para alguém achar quem pediu).
_CONTATO = re.compile(r"^(https?://[!-~]+|[!-~]+@[!-~]+\.[!-~]+)$")


def user_agent(contato: str) -> str:
    """O User-Agent da checagem: nome, versão e contato (URL da página sobre o robô ou e-mail da empresa)."""
    if not contato or not _CONTATO.match(contato) or any(c in "();" for c in contato):
        raise ValueError("contato do User-Agent precisa ser URL http(s) ou e-mail, em ASCII, sem espaço, parêntese "
                         "ou ponto e vírgula")
    return f"{ROBO} (+{contato}; {FINALIDADE}; respeita robots.txt)"


# A finalidade que o robô declara no User-Agent (MOT-470). A frase antiga, "conferência de links de matérias da Motim",
# levava 406 de firewall de aplicação em alguns sites: a regra casa com a sequência "de links de" no User-Agent (medido em
# 17/12/2026; o Accept, o Accept-Language e o acento não mudavam nada). A frase nova diz a mesma coisa, só em ASCII (o
# cabeçalho vai em latin-1), e sem esse padrão. Nome, versão e contato não mudam, e nada aqui imita navegador.
FINALIDADE = "checagem de materias publicadas da Motim"


# --- só endereço público --------------------------------------------------------------------------------------------

class EnderecoNaoPublico(FalhaRede):
    """O host resolveu para endereço que não é público (loopback, privado, link-local, reservado, multicast)."""


_UNICAST_GLOBAL_V6 = ipaddress.ip_network("2000::/3")


def endereco_publico(ip: str) -> bool:
    """Se o endereço IP pode receber o pedido: global e não multicast (o ``ipaddress`` conta multicast como global).

    IPv6 com IPv4 mapeado (``::ffff:a.b.c.d``) vale pelo IPv4. Os outros IPv6 precisam estar no unicast global
    (``2000::/3``): fora dele, o ``ipaddress`` conta como global formas que carregam um IPv4 interno (NAT64
    ``64:ff9b::``, compatível ``::a.b.c.d``, ``::ffff:0:a.b.c.d``) e o site-local ``fec0::/10``. Numa rede só IPv6
    com NAT64, isso recusa também o site público que chega por NAT64: na dúvida, não pede.
    """
    try:
        endereco = ipaddress.ip_address(ip.split("%", 1)[0])
    except ValueError:
        return False
    if isinstance(endereco, ipaddress.IPv6Address):
        if endereco.ipv4_mapped is not None:
            endereco = endereco.ipv4_mapped
        elif endereco not in _UNICAST_GLOBAL_V6 or endereco.sixtofour is not None or endereco.teredo is not None:
            # 6to4 (2002::/16) e Teredo (2001::/32) carregam um IPv4 qualquer: recusados aqui, sem depender de a
            # versão do Python os contar como não globais (versões antigas da 3.12 contavam o 6to4 como global).
            return False
    return endereco.is_global and not endereco.is_multicast


def host_interno(host: str) -> bool:
    """Se o host aponta para dentro sem precisar de DNS: ``localhost`` ou IP que não é público.

    Nome de host comum passa aqui e é conferido na conexão (``conectar_so_publico``), com o endereço que o DNS devolver.
    """
    nome = host.strip("[]").rstrip(".").lower()
    if nome == "localhost" or nome.endswith(".localhost"):
        return True
    try:
        ipaddress.ip_address(nome.split("%", 1)[0])
    except ValueError:
        return False
    return not endereco_publico(nome)


def conectar_so_publico(endereco: tuple[str, int], timeout: object = socket._GLOBAL_DEFAULT_TIMEOUT,
                        source_address: tuple[str, int] | None = None, *, all_errors: bool = False,
                        getaddrinfo: Callable | None = None, criar: Callable | None = None) -> socket.socket:
    """O ``socket.create_connection`` da checagem: resolve uma vez, recusa se algum endereço não for público e conecta
    a um endereço conferido, sem nova resolução (o DNS não troca o endereço entre a conferência e a conexão)."""
    getaddrinfo = getaddrinfo or socket.getaddrinfo
    criar = criar or socket.create_connection
    host, porta = endereco
    infos = getaddrinfo(host, porta, 0, socket.SOCK_STREAM)
    if not infos:
        raise OSError("nome sem endereço")
    if not all(endereco_publico(str(info[4][0])) for info in infos):
        raise EnderecoNaoPublico("endereço que não é público")
    ultimo: OSError | None = None
    for info in infos:
        try:
            return criar((info[4][0], info[4][1]), timeout, source_address)
        except OSError as exc:
            ultimo = exc
    raise ultimo or OSError("sem conexão")


class _ConexaoHttp(http.client.HTTPConnection):
    def __init__(self, *args, **kwargs) -> None:
        super().__init__(*args, **kwargs)
        self._create_connection = conectar_so_publico


class _ConexaoHttps(http.client.HTTPSConnection):
    def __init__(self, *args, **kwargs) -> None:
        super().__init__(*args, **kwargs)
        self._create_connection = conectar_so_publico


class _Http(urllib.request.HTTPHandler):
    def http_open(self, req):
        return self.do_open(_ConexaoHttp, req)


class _Https(urllib.request.HTTPSHandler):
    def https_open(self, req):
        return self.do_open(_ConexaoHttps, req, context=self._context)


class _SemRedirecionar(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: D401
        return None  # o 3xx volta como HTTPError, e a checagem segue o salto ela mesma


def abridor() -> urllib.request.OpenerDirector:
    """O abridor da checagem: sem proxy (a conferência do endereço vale para a conexão de verdade), sem seguir
    redirecionamento, e com as conexões que só vão a endereço público."""
    return urllib.request.build_opener(urllib.request.ProxyHandler({}), _Http, _Https, _SemRedirecionar)


def nome_da_falha(exc: BaseException) -> str:
    """O nome da falha de rede para o detalhe: o tipo, e a causa de dentro do ``URLError`` quando houver (o
    ``URLError`` sozinho não diz se foi DNS, conexão recusada ou certificado). Do certificado, só o código numérico do
    OpenSSL: a mensagem pode repetir o nome do host."""
    nome = type(exc).__name__
    causa = getattr(exc, "reason", None)
    partes = []
    if isinstance(causa, BaseException):
        partes.append(type(causa).__name__)
    else:
        causa = exc
    codigo = getattr(causa, "verify_code", None)
    if type(codigo) is int:
        partes.append(f"código {codigo}")
    return f"{nome} ({', '.join(partes)})" if partes else nome


def ler_com_prazo(resposta: Any, max_bytes: int, prazo: float, agora: Callable[[], float]) -> bytes:
    """O corpo em pedaços, até ``max_bytes`` ou o fim. Passado o ``prazo`` (no relógio de ``agora``), ``FalhaRede``:
    o pedido inteiro tem teto de tempo, não só cada leitura do socket.

    Lê com ``read1``: uma volta no socket por chamada. O ``read(n)`` do ``http.client`` repete o recv até juntar
    ``n`` bytes ou chegar ao fim, e aí o prazo nunca seria conferido enquanto o site pinga (revisão da #130)."""
    ler = getattr(resposta, "read1", None) or resposta.read
    partes: list[bytes] = []
    lidos = 0
    while lidos < max_bytes:
        if agora() > prazo:
            raise FalhaRede("prazo do pedido inteiro estourado")
        pedaco = ler(min(PEDACO_BYTES, max_bytes - lidos))
        if not pedaco:
            break
        partes.append(pedaco)
        lidos += len(pedaco)
    if agora() > prazo:
        raise FalhaRede("prazo do pedido inteiro estourado")
    return b"".join(partes)


def transporte_checagem(requisicao: Requisicao) -> RespostaPagina:
    """O GET de produção da checagem. Como o ``paginas.transporte``, mais a regra de endereço público e sem proxy.
    Nunca roda nos testes (a fixture barra a rede)."""
    pedido = urllib.request.Request(requisicao.url, headers=dict(requisicao.cabecalhos), method="GET")
    try:
        inicio = time.monotonic()
        with abridor().open(pedido, timeout=requisicao.timeout) as resposta:
            corpo = ler_com_prazo(resposta, requisicao.max_bytes + 1, inicio + PRAZO_PEDIDO_SEGUNDOS, time.monotonic)
            return RespostaPagina(resposta.status, resposta.geturl(), dict(resposta.headers.items()),
                                  corpo[:requisicao.max_bytes], len(corpo) > requisicao.max_bytes)
    except urllib.error.HTTPError as exc:
        cabecalhos = dict(exc.headers.items()) if exc.headers else {}
        return RespostaPagina(exc.code, requisicao.url, cabecalhos, b"", False)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        if isinstance(getattr(exc, "reason", None), EnderecoNaoPublico):
            raise EnderecoNaoPublico("endereço que não é público") from None
        raise FalhaRede(nome_da_falha(exc)) from None


# O que um site consegue fazer o transporte levantar: falha de rede, protocolo HTTP fora do padrão (IncompleteRead,
# LineTooLong, cabeçalhos demais, InvalidURL), porta fora da faixa (OverflowError) e texto que não codifica (ValueError).
_FALHAS_DO_SITE = (FalhaRede, http.client.HTTPException, ValueError, OverflowError)


def _falha(exc: BaseException) -> Checagem:
    if isinstance(exc, EnderecoNaoPublico):
        return Checagem(NAO_PEDIDA, detalhe="endereço que não é público")
    if isinstance(exc, FalhaRede):
        return Checagem(ERRO_REDE, detalhe=f"falha de rede: {exc}"[:500])
    # Só o tipo: a mensagem de InvalidURL e companhia repete pedaços do endereço.
    return Checagem(ERRO_REDE, detalhe=f"falha de rede: {type(exc).__name__}")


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
    except (LookupError, ValueError):
        # Codec que não existe, que não é de texto, ou que não aceita "replace" (idna): lê como utf-8.
        return corpo.decode("utf-8", errors="replace")


def titulo_da_pagina(resposta: RespostaPagina) -> str | None:
    """O <title> da página HTML, sem entidade, espaço repetido nem caractere de controle, até 1000 caracteres."""
    tipo = _cabecalho(resposta, "content-type").split(";")[0].strip().lower()
    if tipo not in ("", "text/html", "application/xhtml+xml"):
        return None
    trecho = _trecho_do_titulo(_texto(resposta.corpo[:300_000], resposta))
    if trecho is None:
        return None
    titulo = " ".join(_CONTROLE.sub(" ", html.unescape(trecho)).split())
    return titulo[:1000] or None


_MINUSCULA_ASCII = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")


def _trecho_do_titulo(texto: str) -> str | None:
    """O que está entre a primeira ``<title ...>`` e o ``</title`` seguinte, achado com ``str.find``: tempo linear no
    tamanho da página (o regex com ``.*?`` era quadrático numa página com ``<title>`` repetido). Só o ASCII vai para
    minúscula, para os índices valerem no texto original."""
    baixo = texto.translate(_MINUSCULA_ASCII)
    inicio = baixo.find("<title")
    while inicio != -1:
        # O caractere seguinte é testado antes de procurar o ">": "<titlea" repetido não faz cada ocorrência varrer
        # o resto da página.
        seguinte = baixo[inicio + 6:inicio + 7]
        if seguinte in (">", "/") or seguinte.isspace():
            fim_da_tag = baixo.find(">", inicio)
            if fim_da_tag == -1:
                return None
            fecha = baixo.find("</title", fim_da_tag + 1)
            return None if fecha == -1 else texto[fim_da_tag + 1:fecha]
        inicio = baixo.find("<title", inicio + 6)
    return None


def _limpa(url: str) -> str:
    """O endereço sem o fragmento, que não vai ao servidor."""
    partes = urlsplit(url)
    return urlunsplit((partes.scheme, partes.netloc, partes.path, partes.query, ""))


def _e_inicio(original: str, final: str) -> bool:
    fim = urlsplit(final)
    return fim.path in ("", "/") and not fim.query and urlsplit(original).path not in ("", "/")


Origem = tuple[str, str, int]


def _origem(partes: SplitResult) -> Origem:
    """(esquema, host, porta) do endereço: a chave do robots.txt. ``ValueError`` se a porta for inválida."""
    porta = partes.port or (443 if partes.scheme == "https" else 80)
    return partes.scheme, (partes.hostname or "").lower(), porta


def _barrado(partes: SplitResult) -> Checagem | None:
    """O endereço que não sai daqui: esquema que não é http(s), sem host, porta inválida ou host interno."""
    if partes.scheme not in ("http", "https") or not partes.hostname:
        return Checagem(NAO_PEDIDA, detalhe="endereço que não é http ou https")
    try:
        partes.port
    except ValueError:
        return Checagem(NAO_PEDIDA, detalhe="endereço com porta inválida")
    if host_interno(partes.hostname):
        return Checagem(NAO_PEDIDA, detalhe="endereço que não é público")
    return None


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
        self._robots: dict[Origem, RobotFileParser | None] = {}
        # Por que o robots.txt da origem não serviu (ilegível) ou proibiu tudo (401): vai para o detalhe (MOT-472).
        self._motivo_robots: dict[Origem, str] = {}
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

    def _ler_robots(self, origem: Origem, netloc: str) -> tuple[RobotFileParser | None, str | None]:
        """O robots.txt da origem, seguindo até 5 redirecionamentos, cada salto com as regras de endereço e de ritmo, e
        o motivo para o detalhe. Parser ``None`` quando ilegível: falha, 5xx, salto demais, salto barrado, ou 403/429
        (que também desliga o host). O motivo nunca traz o endereço nem a mensagem do site."""
        esquema, host, _ = origem
        alvo = urlunsplit((esquema, netloc, "/robots.txt", "", ""))
        for _ in range(MAX_REDIRECIONAMENTOS + 1):
            partes = urlsplit(alvo)
            salto = (partes.hostname or "").lower()
            if _barrado(partes) is not None:
                return None, "redirecionamento para endereço barrado"
            if salto in self.desligados:
                return None, "redirecionamento para host desligado"
            if self.pedidos >= self.teto_pedidos:
                return None, "teto de pedidos da rodada"
            try:
                resposta = self._pedir(alvo, salto, TETO_BYTES_ROBOTS)
            except FalhaRede as exc:
                return None, f"falha de rede: {exc}"[:200]
            except _FALHAS_DO_SITE as exc:
                return None, f"falha de rede: {type(exc).__name__}"
            status = resposta.status
            if 300 <= status < 400:
                destino = _cabecalho(resposta, "location").strip()
                if not destino:
                    return None, f"http {status} sem destino"
                try:
                    alvo = _limpa(urljoin(alvo, destino))
                except ValueError:
                    return None, f"http {status} com destino que não se lê"
                continue
            if status in (403, 429):
                # Desliga a origem e o host que respondeu, quando o salto levou a outro.
                for desligar in {host, salto}:
                    self.desligados.setdefault(desligar, f"http {status} no robots.txt")
                return None, f"http {status}"
            parser = RobotFileParser()
            if status == 200:
                lido = ler_robots(resposta)
                if lido is None:
                    return None, "arquivo cortado ou que não se lê"
                parser = lido
            elif status == 401:
                parser.disallow_all = True
                return parser, "http 401 no robots.txt"
            elif 400 <= status < 500:
                parser.allow_all = True
            else:
                return None, f"http {status}"  # 5xx e status fora da faixa: ilegível, conta como proibido
            return parser, None
        return None, "redirecionamentos demais"

    def _robots_da_origem(self, partes: SplitResult) -> RobotFileParser | None:
        origem = _origem(partes)
        if origem in self._robots:
            return self._robots[origem]
        parser, motivo = self._ler_robots(origem, partes.netloc)
        if motivo:
            self._motivo_robots[origem] = motivo
        if parser is not None:
            atraso = parser.crawl_delay(NOME_ROBO)
            if atraso:
                host = origem[1]
                self._intervalo[host] = min(max(self.intervalo_host, float(atraso)), CRAWL_DELAY_MAXIMO_SEGUNDOS)
        self._robots[origem] = parser
        return parser

    def checar(self, url: str) -> Checagem:
        """Abre o link e diz o que houve. Nunca levanta por causa do site: o resultado diz."""
        try:
            return self._checar(url)
        except _FALHAS_DO_SITE as exc:
            return _falha(exc)

    def _checar(self, url: str) -> Checagem:
        atual = _limpa(url.strip())
        for _ in range(MAX_REDIRECIONAMENTOS + 1):
            partes = urlsplit(atual)
            barrado = _barrado(partes)
            if barrado is not None:
                return barrado
            host = (partes.hostname or "").lower()
            if host in self.desligados:
                return Checagem(NAO_PEDIDA, detalhe=f"host desligado na rodada ({self.desligados[host]})")
            precisa = 1 if _origem(partes) in self._robots else 2
            if self.pedidos + precisa > self.teto_pedidos or self.bytes_lidos >= self.teto_bytes:
                return Checagem(NAO_PEDIDA, detalhe="teto de pedidos ou de bytes da rodada")
            robots = self._robots_da_origem(partes)
            if host in self.desligados:
                status = 429 if "429" in self.desligados[host] else 403
                return Checagem(BLOQUEADA, status, detalhe=self.desligados[host])
            motivo = self._motivo_robots.get(_origem(partes))
            if robots is None:
                return Checagem(NAO_PEDIDA,
                                detalhe=f"robots.txt ilegível ({motivo or 'sem motivo'}): na dúvida, não pede")
            if not robots.can_fetch(NOME_ROBO, atual):
                return Checagem(ROBOTS_PROIBE, detalhe=f"robots.txt proíbe ({motivo})" if motivo else "robots.txt proíbe")
            if self.pedidos >= self.teto_pedidos:
                # O robots.txt pode ter gasto mais de um pedido (redirecionamento): o teto vale mesmo assim.
                return Checagem(NAO_PEDIDA, detalhe="teto de pedidos ou de bytes da rodada")
            try:
                resposta = self._pedir(atual, host, self.teto_bytes_pagina)
            except _FALHAS_DO_SITE as exc:
                return _falha(exc)
            status = resposta.status
            if not 100 <= status <= 599:
                return Checagem(ERRO_HTTP, detalhe=f"status HTTP fora da faixa: {status}"[:500])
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


def host_de(url: str) -> str:
    """O host do endereço em minúsculas, ou "" quando o endereço nem se lê (o link malformado vai para a checagem, que
    o registra, em vez de derrubar a rodada aqui)."""
    try:
        return (urlsplit(url).hostname or "").lower()
    except ValueError:
        return ""


def alternar_hosts(links: Iterable[tuple[int, str]]) -> list[tuple[int, str]]:
    """Os links na ordem em que saem: um de cada host por volta, para o intervalo por host não virar fila."""
    por_host: dict[str, list[tuple[int, str]]] = {}
    for materia_id, url in links:
        por_host.setdefault(host_de(url), []).append((materia_id, url))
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
    try:
        for i, (materia_id, url) in enumerate(alternar_hosts(links), 1):
            checagem = cliente.checar(url)
            checada_em = relogio()
            # Duas checagens da mesma matéria nunca caem no mesmo instante (chave única), e o relógio parado dos testes
            # também não as junta.
            if ultima is not None and checada_em <= ultima:
                checada_em = (ultima.replace(microsecond=ultima.microsecond + 1) if ultima.microsecond < 999_999
                              else ultima)
            ultima = checada_em
            lote.append(linha_de_checagem(materia_id, checada_em, checagem))
            contagem[checagem.resultado] = contagem.get(checagem.resultado, 0) + 1
            if len(lote) >= gravar_a_cada:
                # O lote sai da fila antes de gravar: se a gravação falha, o finally não manda o mesmo lote de novo.
                pendente, lote = lote, []
                api.inserir("checagens", pendente, "materia_id,checada_em", "gravar checagens")
                print(f"checagem: {i} de {len(links)} links", file=saida)
    except BaseException as exc:
        # A rodada que para no meio (erro inesperado, Ctrl+C) não perde as checagens já feitas. Se gravar também
        # falha, a exceção que sobe continua sendo a original, com a falha da gravação anotada nela.
        if lote:
            try:
                api.inserir("checagens", lote, "materia_id,checada_em", "gravar checagens")
            except Exception as falha:
                exc.add_note(f"e as {len(lote)} checagens do lote pendente não foram gravadas: {falha}")
        raise
    if lote:
        api.inserir("checagens", lote, "materia_id,checada_em", "gravar checagens")
    return contagem
