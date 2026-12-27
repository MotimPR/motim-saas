"""Leitura do serviço público de vagas da Sólides (JSON-RPC por POST, sem login), só com a busca de vagas.

As regras de conduta são as do ClienteFeeds do S10: robô identificado, robots.txt, pausa entre pedidos, tetos, nenhum
redirecionamento e parada no primeiro 403 ou 429. Aqui entram o corpo do pedido e a sessão que o serviço devolve.
"""

from __future__ import annotations

import http.client
import json
import re
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from datetime import date, timedelta

from motim_crawler import __version__
from motim_crawler.paginas.cliente import NOME_ROBO
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, _SemRedirecionar, transporte_urllib
from motim_crawler.s10.cliente import BLOQUEADA, LIDA, REDIRECIONADA, ClienteFeeds

# Controle e meio emoji viram espaço: com um só, o lote.json não é escrito ou o Postgres recusa o lote inteiro
_SUJO = re.compile(r"[\x00-\x1f\x7f-\x9f\ud800-\udfff]")
_CAMPOS = ("id", "titulo", "empresa", "local", "publicado_em", "link_candidatura")
_DIA = re.compile(r"20[0-9]{2}-[01][0-9]-[0-3][0-9]")


def post_urllib(requisicao: Requisicao, corpo: bytes) -> RespostaPagina:
    """O POST de produção, com as regras do transporte_urllib. Nos testes, só contra um servidor em 127.0.0.1."""
    pedido = urllib.request.Request(requisicao.url, data=corpo, headers=dict(requisicao.cabecalhos), method="POST")
    try:
        with urllib.request.build_opener(_SemRedirecionar).open(pedido, timeout=requisicao.timeout) as resposta:
            lido = resposta.read(requisicao.max_bytes + 1)
            return RespostaPagina(resposta.status, requisicao.url, dict(resposta.headers.items()),
                                  lido[:requisicao.max_bytes], len(lido) > requisicao.max_bytes)
    except urllib.error.HTTPError as exc:
        return RespostaPagina(exc.code, requisicao.url)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise FalhaRede(type(exc).__name__) from None


@dataclass(frozen=True)
class Termo:
    """O que uma busca trouxe. recebidas: vagas diferentes. esperadas: as que cabem nas páginas lidas. repetidas: as que vieram
    de novo em outra página, no lugar de vagas que podem não ter vindo."""
    termo: str
    paginas: int
    recebidas: int
    esperadas: int
    anunciadas: int
    repetidas: int
    no_prazo: bool


@dataclass
class Leitura:
    """O que a rodada leu. situacao: lida, recusou (403 ou 429) ou falhou; só a lida diz que uma vaga saiu do ar."""
    situacao: str = "lida"
    detalhe: str = ""
    vagas: dict[tuple[str, ...], dict] = field(default_factory=dict)  # pela _chave
    termos: list[Termo] = field(default_factory=list)


def _chave(v: dict) -> tuple[str, ...]:
    """O número e o link: o mesmo número em duas empresas são duas vagas. Sem link, só a vaga inteira diz qual ela é."""
    link = v["link_candidatura"].split("?")[0]
    return (v["id"], link) if link else tuple(v.values())


def cabem(total: int, paginas: int, lidas: int, por_pagina: int) -> int:
    """Quantas vagas cabem nas páginas lidas. O tamanho da página é o pedido; se o serviço dividiu o total de outro jeito,
    o menor que dá o número de páginas que ele diz ter."""
    if lidas >= paginas:
        return total
    return min(total, lidas * (por_pagina if -(-total // por_pagina) == paginas else -(-total // paginas)))


class Solides:
    def __init__(self, url: str, *, contato: str, por_pagina: int, teto_paginas: int, falta_maxima: float,
                 get=transporte_urllib, post=post_urllib, **limites) -> None:
        self._url, self._por_pagina, self._teto_paginas, self._get, self._post = url, por_pagina, teto_paginas, get, post
        self._falta_maxima, self._corpo, self._sessao = falta_maxima, b"", ""
        self.cliente = ClienteFeeds(self._sem_texto, contato=contato, **limites)
        self.cliente.user_agent = f"{NOME_ROBO}/{__version__} (+{contato}; leitor de vagas da Motim; respeita robots.txt)"

    def _sem_texto(self, requisicao: Requisicao) -> RespostaPagina:
        """Resposta HTTP malformada, na busca ou no robots.txt, é falha de rede: a mensagem do erro traz texto da resposta."""
        try:
            return self._transporte(requisicao)
        except (http.client.HTTPException, ValueError) as exc:
            raise FalhaRede(type(exc).__name__) from None

    def _transporte(self, requisicao: Requisicao) -> RespostaPagina:
        if requisicao.url != self._url:  # o robots.txt
            return self._get(requisicao)
        cabecalhos = {**requisicao.cabecalhos, "Accept": "application/json, text/event-stream", "Content-Type": "application/json"}
        if self._sessao:
            cabecalhos["Mcp-Session-Id"] = self._sessao
        resposta = self._post(Requisicao(requisicao.url, cabecalhos, requisicao.timeout, requisicao.max_bytes), self._corpo)
        self._sessao = next((v for k, v in resposta.cabecalhos.items() if k.lower() == "mcp-session-id"), self._sessao)
        return resposta

    def _chama(self, metodo: str, parametros: dict) -> dict:
        self._corpo = json.dumps({"jsonrpc": "2.0", "id": self.cliente.pedidos + 1, "method": metodo, "params": parametros}).encode()
        r = self.cliente.ler(self._url)
        if r.desfecho != LIDA:
            # O detalhe do redirecionamento traz o endereço de destino, que é texto da resposta: fica só o código
            detalhe = f"http {r.http_status}, redirecionada" if r.desfecho == REDIRECIONADA else r.detalhe or r.desfecho
            raise _Parou("recusou" if r.desfecho == BLOQUEADA else "falhou", detalhe)
        try:
            texto = r.corpo.decode("utf-8")
            evento = re.search(r"(?m)^data: (\{.*)$", texto)
            return json.loads(evento.group(1) if evento else texto)["result"]
        except (ValueError, KeyError, TypeError, RecursionError):
            raise _Parou("falhou", "resposta fora do formato") from None

    def ler(self, termos: list[str], *, hoje: date, dias: int) -> Leitura:
        """Lê cada termo, da vaga mais nova para a mais velha, até passar do prazo. Qualquer falha para a rodada.

        Com tudo lido, a leitura incompleta também é falhou: as vagas que vieram entram no lote, e nenhum sinal encerra."""
        saida, limite = Leitura(), (hoje - timedelta(days=dias)).isoformat()
        por_termo: list[set[tuple[str, ...]]] = []
        try:
            self._chama("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                                       "clientInfo": {"name": NOME_ROBO, "version": __version__}})
            for termo in termos:
                pagina, paginas, total, vieram, recebidas, no_prazo = 0, 1, 0, 0, set(), False
                while pagina < paginas:
                    pagina += 1
                    if pagina > self._teto_paginas:
                        raise _Parou("falhou", "teto de páginas de um termo")
                    r = self._chama("tools/call", {"name": "buscar_vagas", "arguments": {"title": termo, "take": self._por_pagina, "page": pagina}})
                    try:
                        if r.get("isError"):
                            raise _Parou("falhou", "o serviço respondeu com erro")
                        bloco = json.loads(r["content"][0]["text"])
                        # O maior total visto: uma página que diga menos não encurta a busca
                        paginas, total = max(paginas, int(bloco["total_paginas"])), max(total, int(bloco["total_vagas"]))
                        # Só os campos usados saem daqui: a descrição, onde pode haver contato de gente, não é guardada.
                        # Campo que não veio é formato novo, e a rodada falha; campo vazio passa.
                        lidas = [{c: _SUJO.sub(" ", str(v[c] or "")).strip() for c in _CAMPOS} for v in list(bloco["vagas"])]
                    except (ValueError, KeyError, TypeError, IndexError, AttributeError, OverflowError, RecursionError):
                        raise _Parou("falhou", "resposta fora do formato") from None
                    if not lidas and pagina < paginas:
                        raise _Parou("falhou", "página vazia no meio da busca")
                    novas = {_chave(v): v for v in lidas}
                    saida.vagas.update(novas)
                    vieram, recebidas = vieram + len(lidas), recebidas | novas.keys()
                    datas = [v["publicado_em"][:10] for v in lidas]
                    # Só para antes do fim se todas as datas são ano-mês-dia, a página veio mesmo em ordem, e a última já passou do prazo.
                    if datas and all(map(_DIA.fullmatch, datas)) and datas == sorted(datas, reverse=True) and datas[-1] < limite:
                        no_prazo = True
                        break
                saida.termos.append(Termo(termo, pagina, len(recebidas), cabem(total, paginas, pagina, self._por_pagina), total,
                                          vieram - len(recebidas), no_prazo))
                por_termo.append(recebidas)
            if not saida.vagas:
                raise _Parou("falhou", "a busca inteira voltou vazia")
            for t, dele in zip(saida.termos, por_termo, strict=True):  # o nome do termo é da nossa configuração, não da resposta
                if t.esperadas - t.recebidas > self._falta_maxima * t.esperadas:
                    raise _Parou("falhou", f"leitura incompleta em '{t.termo}'")
                # Com o acento que o termo tem: a busca pode não achar "midias" quando se pede "mídias"
                no_titulo = re.compile(rf"\b{re.escape(t.termo)}\b", re.I)
                com_ele = {k: v["publicado_em"][:10] for k, v in saida.vagas.items() if no_titulo.search(v["titulo"])}
                if not t.anunciadas and com_ele:
                    raise _Parou("falhou", f"'{t.termo}' voltou vazio, e outra busca trouxe vaga com ele no título")
                # A busca que parou no prazo só responde pelas vagas de dentro dele
                faltam = sum(k not in dele and (not t.no_prazo or bool(_DIA.fullmatch(dia)) and dia >= limite) for k, dia in com_ele.items())
                if faltam > self._falta_maxima * (t.recebidas + faltam):
                    raise _Parou("falhou", f"'{t.termo}' veio incompleto: outra busca trouxe vaga com ele no título")
        except _Parou as exc:
            saida.situacao, saida.detalhe = exc.args
        return saida


class _Parou(Exception):
    """(situação, detalhe). O detalhe nunca leva texto da resposta: o log do Actions é público."""
