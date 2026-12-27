"""O robots.txt por origem, com os redirecionamentos (MOT-582): o que cada resposta quer dizer e o motivo que fica.

O mesmo código tem os testes da checagem de links, de onde saiu (``test_clipping_checagem.py``). Aqui ele é chamado
sozinho, com o estado da rodada de quem chama, e junto com a trava da casa. Só dado inventado, sem rede.
"""

from __future__ import annotations

from urllib.parse import urlsplit

import pytest
from clipping_falso import SitesFalsos, pagina, redireciona, robots

from motim_crawler.clipping.checagem import NAO_PEDIDA, VIVA, ClienteLinks
from motim_crawler.paginas.robots_por_origem import MAX_REDIRECIONAMENTOS, TETO_BYTES_ROBOTS, ler_robots_da_origem
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina
from motim_crawler.paginas.transporte_publico import EnderecoNaoPublico, transporte_da_casa

CASA = "conta.test"
RAIZ = "https://conta.test/robots.txt"
FORA = "https://fora.test/robots.txt"


def ler(sites, *, desligados: dict[str, str] | None = None, teto: int = 100):
    """(regras, motivo, hosts desligados, pedidos) do robots.txt de ``https://conta.test``."""
    desligados = {} if desligados is None else desligados
    feitos: list[tuple[str, str, int]] = []

    def pedir(url: str, host: str, teto_bytes: int) -> RespostaPagina:
        feitos.append((url, host, teto_bytes))
        return sites(Requisicao(url, {}, 5.0, teto_bytes))
    regras, motivo = ler_robots_da_origem(("https", CASA, 443), CASA, pedir=pedir, desligados=desligados,
                                          desligar=desligados.setdefault, acabou_o_teto=lambda: len(feitos) >= teto)
    return regras, motivo, desligados, feitos


def pode(regras) -> bool | None:
    return None if regras is None else regras.can_fetch("MotimNews", "https://conta.test/vagas")


@pytest.mark.parametrize(("resposta", "libera", "motivo"), [
    (robots(RAIZ), True, None),
    (robots(RAIZ, b"User-agent: *\nDisallow: /\n"), False, None),
    (robots(RAIZ, status=401), False, "http 401 no robots.txt"),
    (robots(RAIZ, status=404), True, None),
    (robots(RAIZ, status=410), True, None),
    (robots(RAIZ, status=500), None, "http 500"),
    (robots(RAIZ, status=600), None, "http 600"),
    (robots(RAIZ, b"\x00"), None, "arquivo cortado ou que não se lê"),
    (redireciona(RAIZ, None), None, "http 301 sem destino"),
    (redireciona(RAIZ, "http://[torto"), None, "http 301 com destino que não se lê"),
    (redireciona(RAIZ, "http://127.0.0.1/robots.txt"), None, "redirecionamento para endereço barrado"),
    (redireciona(RAIZ, "ftp://conta.test/robots.txt"), None, "redirecionamento para endereço barrado"),
    (redireciona(RAIZ, "/robots.txt"), None, "redirecionamentos demais"),
    (FalhaRede("TimeoutError"), None, "falha de rede: TimeoutError"),
    (EnderecoNaoPublico("endereço que não é público"), None, "falha de rede: endereço que não é público"),
    (OverflowError("SENTINELA"), None, "falha de rede: OverflowError"),
], ids=lambda v: v if isinstance(v, str) else None)
def test_o_que_cada_resposta_quer_dizer(resposta, libera, motivo):
    regras, lido, desligados, feitos = ler(SitesFalsos({RAIZ: resposta}))
    assert (pode(regras), lido, desligados) == (libera, motivo, {})
    assert feitos[0] == (RAIZ, CASA, TETO_BYTES_ROBOTS) and len(feitos) <= MAX_REDIRECIONAMENTOS + 1


@pytest.mark.parametrize("status", [403, 429])
def test_bloqueio_desliga_a_origem_e_o_host_que_respondeu(status):
    sites = SitesFalsos({RAIZ: redireciona(RAIZ, FORA), FORA: robots(FORA, status=status)})
    regras, motivo, desligados, _ = ler(sites)
    assert regras is None and motivo == f"http {status}"
    assert desligados == {CASA: f"http {status} no robots.txt", "fora.test": f"http {status} no robots.txt"}


def test_host_desligado_nao_e_pedido_e_guarda_o_primeiro_motivo():
    regras, motivo, desligados, feitos = ler(SitesFalsos({RAIZ: redireciona(RAIZ, FORA)}), desligados={"fora.test": "http 403"})
    assert (regras, motivo, desligados) == (None, "redirecionamento para host desligado", {"fora.test": "http 403"})
    assert [u for u, _, _ in feitos] == [RAIZ]


def test_teto_de_pedidos_vale_entre_os_saltos():
    regras, motivo, _, feitos = ler(SitesFalsos({RAIZ: redireciona(RAIZ, "/robots.txt?1")}), teto=1)
    assert (regras, motivo, len(feitos)) == (None, "teto de pedidos da rodada", 1)


# --- com a trava da casa --------------------------------------------------------------------------------------------

def test_robots_que_sai_da_casa_e_ilegivel_e_nunca_libera():
    """O destino de fora responde 404. Sem a trava, isso quer dizer "sem robots.txt", e libera o site. Com ela, o
    pedido não sai, e o robots.txt conta como ilegível."""
    respostas = {RAIZ: redireciona(RAIZ, FORA), FORA: robots(FORA, status=404)}
    solto = SitesFalsos(respostas)
    assert pode(ler(solto)[0]) is True and solto.urls() == [RAIZ, FORA]
    preso = SitesFalsos(respostas)
    regras, motivo, desligados, _ = ler(transporte_da_casa(CASA, preso))
    assert (regras, motivo, desligados) == (None, "falha de rede: endereço fora do domínio da conta", {})
    assert preso.urls() == [RAIZ]


def test_robots_que_salta_dentro_da_casa_continua_lido():
    www = "https://www.conta.test/robots.txt"
    sites = SitesFalsos({RAIZ: redireciona(RAIZ, www), www: robots(www, b"User-agent: *\nDisallow: /vagas\n")})
    regras, motivo, _, _ = ler(transporte_da_casa(CASA, sites))
    assert pode(regras) is False and motivo is None and sites.urls() == [RAIZ, www]


def test_com_a_trava_a_pagina_nao_e_pedida_quando_o_robots_sai_da_casa():
    """De ponta a ponta, com o único cliente que já usa as duas peças. Em produção ele não recebe a trava."""
    def cliente(sites):
        return ClienteLinks(transporte_da_casa(CASA, sites), contato="https://motim.example/robo", dormir=lambda s: None,
                            agora=lambda: 1000.0)
    vagas = "https://conta.test/vagas"
    sites = SitesFalsos({RAIZ: redireciona(RAIZ, FORA), FORA: robots(FORA, status=404), vagas: pagina(vagas)})
    r = cliente(sites).checar(vagas)
    assert r.resultado == NAO_PEDIDA and "robots.txt ilegível" in r.detalhe and sites.urls() == [RAIZ]
    # O controle: com o robots.txt em casa, a página é pedida, e o salto dela para fora não.
    em_casa = SitesFalsos({RAIZ: robots(RAIZ), vagas: pagina(vagas)})
    assert cliente(em_casa).checar(vagas).resultado == VIVA
    sai = SitesFalsos({RAIZ: robots(RAIZ), vagas: redireciona(vagas, "https://fora.test/vagas")})
    assert cliente(sai).checar(vagas).resultado == NAO_PEDIDA
    assert {urlsplit(u).hostname for u in sai.urls()} == {CASA}
