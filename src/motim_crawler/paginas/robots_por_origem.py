"""O robots.txt por origem (esquema, host e porta), com os redirecionamentos dele, comum aos robôs que abrem site de fora.

Saiu da checagem de links (``clipping.checagem``), que o usa daqui. Quem chama traz o estado da rodada: como se pede uma
página (com o ritmo e a contagem), quais hosts estão desligados, como se desliga um e se o teto de pedidos acabou. Aqui
fica o que cada resposta quer dizer:

- 200: vale o que ``paginas.robots.ler_robots`` leu; o que ele não lê com segurança é ilegível;
- 401: proíbe tudo. 403 e 429: desligam a origem e o host que respondeu. Outro 4xx: o site não tem robots.txt, e libera;
- 5xx, falha de rede, redirecionamento demais, sem destino ou para endereço barrado: ilegível.

Ilegível é ``None``, e quem chama não pede a página. O motivo nunca traz o endereço nem a mensagem do site: ele vai para
o log, que é público, e para o banco, onde uma rodada é comparada com a outra por ele. Não mude um texto sem avisar.
"""

from __future__ import annotations

from collections.abc import Callable, Mapping
from urllib.parse import SplitResult, urljoin, urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

from motim_crawler.paginas.robots import ler_robots
from motim_crawler.paginas.transporte import FalhaRede, RespostaPagina
from motim_crawler.paginas.transporte_publico import _FALHAS_DO_SITE, host_interno

TETO_BYTES_ROBOTS = 500_000
MAX_REDIRECIONAMENTOS = 5


def _cabecalho(resposta: RespostaPagina, nome: str) -> str:
    return next((v for k, v in resposta.cabecalhos.items() if k.lower() == nome), "")


def _limpa(url: str) -> str:
    """O endereço sem o fragmento, que não vai ao servidor."""
    partes = urlsplit(url)
    return urlunsplit((partes.scheme, partes.netloc, partes.path, partes.query, ""))


Origem = tuple[str, str, int]


def _origem(partes: SplitResult) -> Origem:
    """(esquema, host, porta) do endereço: a chave do robots.txt. ``ValueError`` se a porta for inválida."""
    porta = partes.port or (443 if partes.scheme == "https" else 80)
    return partes.scheme, (partes.hostname or "").lower(), porta


def motivo_de_barrar(partes: SplitResult) -> str | None:
    """Por que o endereço não pode ser pedido, ou ``None``: esquema que não é http(s), sem host, porta inválida ou host
    interno."""
    if partes.scheme not in ("http", "https") or not partes.hostname:
        return "endereço que não é http ou https"
    try:
        partes.port
    except ValueError:
        return "endereço com porta inválida"
    if host_interno(partes.hostname):
        return "endereço que não é público"
    return None


def ler_robots_da_origem(origem: Origem, netloc: str, *, pedir: Callable[[str, str, int], RespostaPagina],
                         desligados: Mapping[str, str], desligar: Callable[[str, str], object],
                         acabou_o_teto: Callable[[], bool]) -> tuple[RobotFileParser | None, str | None]:
    """O robots.txt da origem, seguindo até 5 redirecionamentos, cada salto com as regras de endereço e de ritmo, e
    o motivo para o detalhe. Parser ``None`` quando ilegível: falha, 5xx, salto demais, salto barrado, ou 403/429
    (que também desliga o host). O motivo nunca traz o endereço nem a mensagem do site.

    ``pedir(url, host, teto_de_bytes)`` faz o pedido; ``desligar(host, motivo)`` registra o host que não se pede mais, e
    não troca o motivo do que já estava desligado.
    """
    esquema, host, _ = origem
    alvo = urlunsplit((esquema, netloc, "/robots.txt", "", ""))
    for _ in range(MAX_REDIRECIONAMENTOS + 1):
        partes = urlsplit(alvo)
        salto = (partes.hostname or "").lower()
        if motivo_de_barrar(partes) is not None:
            return None, "redirecionamento para endereço barrado"
        if salto in desligados:
            return None, "redirecionamento para host desligado"
        if acabou_o_teto():
            return None, "teto de pedidos da rodada"
        try:
            resposta = pedir(alvo, salto, TETO_BYTES_ROBOTS)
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
            for desligado in {host, salto}:
                desligar(desligado, f"http {status} no robots.txt")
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
