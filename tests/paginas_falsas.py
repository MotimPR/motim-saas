"""Transporte falso do GET simples: respostas em memória, por URL, sem rede.

As páginas são sintéticas, sem nome real.
"""

from __future__ import annotations

from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina

HTML = {"Content-Type": "text/html; charset=utf-8"}
# URL sintética (domínio reservado .example) no lugar da página da Motim sobre o
# crawler, que ainda está "a definir" (decisão 28).
URL_SOBRE = "https://motim.example/crawler"
ROBOTS_LIVRE = "User-agent: *\nAllow: /\n"


class TransporteFalso:
    """Responde por URL exata. URL sem resposta registrada é erro do teste."""

    def __init__(self, respostas: dict[str, RespostaPagina | Exception] | None = None) -> None:
        self.respostas = dict(respostas or {})
        self.pedidos: list[Requisicao] = []

    def robots(self, host: str, texto: str = ROBOTS_LIVRE, status: int = 200, esquema: str = "https") -> None:
        url = f"{esquema}://{host}/robots.txt"
        self.respostas[url] = RespostaPagina(status, url, {"Content-Type": "text/plain"}, texto.encode())

    def pagina(self, url: str, html: str, status: int = 200, url_final: str | None = None,
               cabecalhos: dict | None = None) -> None:
        self.respostas[url] = RespostaPagina(status, url_final or url, cabecalhos or HTML, html.encode("utf-8"))

    def __call__(self, requisicao: Requisicao) -> RespostaPagina:
        self.pedidos.append(requisicao)
        resposta = self.respostas.get(requisicao.url)
        if resposta is None:
            raise AssertionError(f"pedido sem resposta registrada: {requisicao.url}")
        if isinstance(resposta, Exception):
            raise resposta
        return resposta

    @property
    def urls(self) -> list[str]:
        return [r.url for r in self.pedidos]


__all__ = ["TransporteFalso", "FalhaRede", "HTML", "ROBOTS_LIVRE", "URL_SOBRE"]
