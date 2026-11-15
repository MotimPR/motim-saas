"""Cliente de IA falso: guarda os pedidos e devolve respostas prontas. Sem rede."""

from __future__ import annotations

import json

from motim_crawler.ia import DesfechoTransporte, PedidoIA, RespostaCliente


def resposta_json(escola=("usp", "USP"), curso=("direito", "Direito"), nivel=("graduacao", "Formada"),
                  unidade=("nao_coberto", None), ano=("nao_coberto", None)) -> str:
    campos = {"escola": escola, "curso": curso, "nivel": nivel, "unidade": unidade, "ano": ano}
    return json.dumps({k: {"valor": v, "termo": t} for k, (v, t) in campos.items()}, ensure_ascii=False)


class IAFalsa:
    modelo = "falso-local"

    def __init__(self, *respostas: RespostaCliente | str) -> None:
        self.respostas = [r if isinstance(r, RespostaCliente) else RespostaCliente(DesfechoTransporte.RECEBIDA, r)
                          for r in respostas]
        self.pedidos: list[PedidoIA] = []

    def classificar(self, pedido: PedidoIA) -> RespostaCliente:
        self.pedidos.append(pedido)
        if not self.respostas:
            raise AssertionError("IA chamada sem resposta preparada")
        return self.respostas.pop(0) if len(self.respostas) > 1 else self.respostas[0]


class IAProibida:
    """Falha se for chamada: prova que o caminho não chega à IA."""

    modelo = "proibida"

    def classificar(self, pedido: PedidoIA) -> RespostaCliente:
        raise AssertionError("a IA não podia ter sido chamada")
