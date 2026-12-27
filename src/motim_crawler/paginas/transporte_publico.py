"""Transporte do GET que só chega a endereço público, comum aos robôs que abrem site de fora.

Nasceu na checagem de links (``clipping.checagem``), que o importa daqui, e é a base de quem abre página de site: o que
ele traz a mais que o ``paginas.transporte`` é

- só endereço público: todo endereço que o DNS devolve é conferido, e a conexão vai ao endereço conferido, sem nova
  resolução no meio (``conectar_so_publico``). Sem proxy;
- prazo do pedido inteiro, e não só de cada leitura do socket (``ler_com_prazo``);
- a falha de rede com o tipo e a causa, sem a mensagem, que pode repetir o endereço (``nome_da_falha``).

O redirecionamento não é seguido: o 3xx volta como está, e quem chama decide o salto com as regras dele. A conduta
(robots.txt, ritmo, tetos, host desligado) também é de quem chama. Este módulo não importa nada de ``clipping``.
"""

from __future__ import annotations

import http.client
import ipaddress
import socket
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from typing import Any

from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina

# O prazo do pedido inteiro (MOT-484, ponto 1 da revisão da PR 90). O TIMEOUT_SEGUNDOS vale por operação no socket: um
# site que manda um byte a cada 19 s segurava o pedido até o teto de bytes. O corpo é lido em pedaços e, passado este
# prazo desde a abertura, o pedido vira falha de rede.
PRAZO_PEDIDO_SEGUNDOS = 60.0
PEDACO_BYTES = 65_536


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
