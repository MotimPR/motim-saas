"""Leitura do serviço público de vagas da Sólides (JSON-RPC por POST, sem login), só com a busca de vagas.

As regras de conduta são as do ClienteFeeds do S10: robô identificado, robots.txt, pausa entre pedidos, tetos, nenhum
redirecionamento e parada no primeiro 403 ou 429. Aqui entram o corpo do pedido e a sessão que o serviço devolve.
"""

from __future__ import annotations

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


def post_urllib(requisicao: Requisicao, corpo: bytes) -> RespostaPagina:
    """O POST de produção, com as regras do transporte_urllib. Nunca roda nos testes."""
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


@dataclass
class Leitura:
    """O que a rodada leu. situacao: lida, recusou (403 ou 429) ou falhou; só a lida diz que uma vaga saiu do ar."""
    situacao: str = "lida"
    detalhe: str = ""
    vagas: dict[str, dict] = field(default_factory=dict)
    termos: list[tuple[str, int, int]] = field(default_factory=list)  # termo, páginas lidas, vagas da busca inteira


class Solides:
    def __init__(self, url: str, *, contato: str, por_pagina: int, teto_paginas: int, get=transporte_urllib, post=post_urllib, **limites) -> None:
        self._url, self._por_pagina, self._teto_paginas, self._get, self._post = url, por_pagina, teto_paginas, get, post
        self._corpo, self._sessao = b"", ""
        self.cliente = ClienteFeeds(self._transporte, contato=contato, **limites)
        self.cliente.user_agent = f"{NOME_ROBO}/{__version__} (+{contato}; leitor de vagas da Motim; respeita robots.txt)"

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
        except (ValueError, KeyError, TypeError):
            raise _Parou("falhou", "resposta fora do formato") from None

    def ler(self, termos: list[str], *, hoje: date, dias: int) -> Leitura:
        """Lê cada termo, da vaga mais nova para a mais velha, até passar do prazo. Qualquer falha para a rodada."""
        saida, limite = Leitura(), (hoje - timedelta(days=dias)).isoformat()
        try:
            self._chama("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                                       "clientInfo": {"name": NOME_ROBO, "version": __version__}})
            for termo in termos:
                pagina, paginas, total = 0, 1, 0
                while pagina < paginas:
                    pagina += 1
                    if pagina > self._teto_paginas:
                        raise _Parou("falhou", "teto de páginas de um termo")
                    r = self._chama("tools/call", {"name": "buscar_vagas", "arguments": {"title": termo, "take": self._por_pagina, "page": pagina}})
                    try:
                        bloco = json.loads(r["content"][0]["text"])
                        paginas, total, vagas = int(bloco["total_paginas"]), int(bloco["total_vagas"]), list(bloco["vagas"])
                        # Só os campos usados saem daqui: a descrição, onde pode haver contato de gente, não é guardada.
                        lidas = [{c: str(v.get(c) or "").strip() for c in ("id", "titulo", "empresa", "local", "publicado_em", "link_candidatura")}
                                 for v in vagas]
                    except (ValueError, KeyError, TypeError, IndexError, AttributeError):
                        raise _Parou("falhou", "resposta fora do formato") from None
                    if not lidas and pagina < paginas:
                        raise _Parou("falhou", "página vazia no meio da busca")
                    saida.vagas.update({v["id"] or v["link_candidatura"]: v for v in lidas})
                    datas = [v["publicado_em"][:10] for v in lidas]
                    # Só para antes do fim se a página veio mesmo em ordem de data, e a última já passou do prazo.
                    if datas and all(datas) and datas == sorted(datas, reverse=True) and datas[-1] < limite:
                        break
                saida.termos.append((termo, pagina, total))
            if not saida.vagas:
                raise _Parou("falhou", "a busca inteira voltou vazia")
        except _Parou as exc:
            saida.situacao, saida.detalhe = exc.args
        return saida


class _Parou(Exception):
    """(situação, detalhe). O detalhe nunca leva texto da resposta: o log do Actions é público."""
