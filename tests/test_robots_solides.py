"""O robô de vagas da Sólides e o robots.txt que o leitor padrão leria como permissão (MOT-582).

Só dado inventado. O robô da Sólides lê o robots.txt pelo cliente de feeds do S10, com o leitor comum dos robôs. Aqui
se confere que a busca, um POST, não sai quando o site escreveu a proibição com a versão do robô no nome, com uma
letra que não se vê ao lado do ``*`` ou da ``/``, ou com a grafia ``Disallows``.
"""

from __future__ import annotations

from datetime import date

import pytest

from motim_crawler.paginas.cliente import CRAWL_DELAY_MAXIMO_SEGUNDOS
from motim_crawler.paginas.transporte import Requisicao, RespostaPagina
from motim_crawler.s16.solides import Solides

BUSCA = "https://exemplo.test/busca"
ROBOTS = "https://exemplo.test/robots.txt"


class Servico:
    """Devolve o robots.txt no GET e anota cada POST. O corpo do POST não imita o serviço: basta saber se ele saiu."""

    def __init__(self, robots: bytes) -> None:
        self.robots, self.gets, self.posts = robots, [], []

    def get(self, requisicao: Requisicao) -> RespostaPagina:
        self.gets.append(requisicao.url)
        return RespostaPagina(200, requisicao.url, {"Content-Type": "text/plain"}, self.robots)

    def post(self, requisicao: Requisicao, corpo: bytes) -> RespostaPagina:
        self.posts.append(requisicao.url)
        return RespostaPagina(200, requisicao.url, {}, b"{}")


def le(robots: bytes, esperas: list[float]):
    servico = Servico(robots)
    solides = Solides(BUSCA, contato="contato@motim.example", por_pagina=50, teto_paginas=5, falta_maxima=0.1,
                      get=servico.get, post=servico.post, dormir=esperas.append, agora=lambda: 0.0)
    return servico, solides.ler(["marketing"], hoje=date(2026, 12, 25), dias=90)


FORMAS = {
    "nome do robô com a versão": (b"User-agent: MotimNews/0.1.0\nDisallow: /\n", "robots.txt proíbe"),
    "nome do robô com a versão, e outro grupo que libera": (
        b"User-agent: *\nAllow: /\n\nUser-agent: MotimNews/0.1.0\nDisallow: /busca\n", "robots.txt proíbe"),
    "letra invisível depois do *": ("User-agent: *\u200b\nDisallow: /\n".encode(), "robots.txt proíbe"),
    "letra invisível antes do *": ("User-agent: \u200b*\nDisallow: /\n".encode(), "robots.txt proíbe"),
    "letra invisível depois da /": ("User-agent: *\nDisallow: /\u200b\n".encode(), "robots.txt proíbe"),
    "letra invisível antes da /": ("User-agent: *\nDisallow: \u200b/\n".encode(), "robots.txt proíbe"),
    "Disallows, com um s a mais": (b"User-agent: *\nDisallows: /\n", "robots.txt ilegível: na dúvida, não pede"),
}


@pytest.mark.parametrize("forma", FORMAS)
def test_a_busca_nao_sai(forma):
    robots, detalhe = FORMAS[forma]
    servico, leitura = le(robots, [])
    assert (leitura.situacao, leitura.detalhe) == ("falhou", detalhe) and not leitura.vagas
    assert servico.gets == [ROBOTS] and servico.posts == []


def test_a_busca_sai_quando_o_grupo_com_a_versao_do_robo_nao_a_proibe():
    """O controle: com o mesmo arranjo, o POST sai, e só depois da espera que o grupo pede."""
    esperas: list[float] = []
    servico, leitura = le(b"User-agent: MotimNews/0.1.0\nCrawl-delay: 97\nDisallow: /privado\n", esperas)
    assert servico.gets == [ROBOTS] and servico.posts == [BUSCA] and esperas == [97.0]
    assert (leitura.situacao, leitura.detalhe) == ("falhou", "resposta fora do formato")


def test_a_espera_tem_o_mesmo_limite_dos_outros_robos():
    esperas: list[float] = []
    servico, _ = le(b"User-agent: *\nCrawl-delay: 99999\nDisallow: /privado\n", esperas)
    assert servico.posts == [BUSCA] and esperas == [CRAWL_DELAY_MAXIMO_SEGUNDOS]
