"""Busca de notícias da Brave no S10: leitura da resposta, chave, cota e erros. Nunca toca a rede."""

from __future__ import annotations

import json
from datetime import date
from urllib.parse import parse_qs, urlsplit

import pytest

from motim_crawler.paginas.transporte import FalhaRede, RespostaPagina
from motim_crawler.s10 import brave_news as bn
from motim_crawler.s10.config import ErroConfigS10, carregar_config
from motim_crawler.s10.simulacao import coletar
from tests.s10_falsos import CONFIG_TOML

HOJE = date(2026, 11, 25)
DESDE = date(2026, 10, 26)


def corpo(resultados: list[dict]) -> bytes:
    return json.dumps({"type": "news", "query": {"original": "x"}, "results": resultados}).encode()


def item(titulo="Fintech Alfa capta R$ 40 milhões em série A - Gazeta", url="https://gazeta.example/alfa",
         veiculo="Gazeta", page_age="2026-11-24T18:09:17", descricao="A <b>Alfa</b> captou."):
    return {"type": "news_result", "title": titulo, "url": url, "description": descricao, "page_age": page_age,
            "profile": {"name": veiculo}, "meta_url": {"hostname": "gazeta.example"}}


class Transporte:
    def __init__(self, respostas):
        self.respostas = list(respostas)
        self.pedidos = []

    def __call__(self, req):
        self.pedidos.append(req)
        r = self.respostas.pop(0)
        if isinstance(r, Exception):
            raise r
        return r


def ok(c: bytes, status: int = 200) -> RespostaPagina:
    return RespostaPagina(status, bn.URL_BUSCA, {}, c)


def buscar(t, termos=("a", "b"), teto=13, token="proxy-injected"):
    return bn.buscar(t, termos, desde=DESDE, ate=HOJE, quantos=20, teto_consultas=teto, user_agent="MotimNews/0.1",
                     token=token, dormir=lambda s: None)


def test_le_titulo_sem_o_veiculo_data_do_metadado_e_fonte_do_veiculo():
    [m] = bn.ler_resposta(corpo([item()]), consulta="startup capta rodada")
    assert m.titulo == "Fintech Alfa capta R$ 40 milhões em série A"
    assert m.fonte == "portal_gazeta" and m.descoberta == "brave" and m.veiculo == "Gazeta"
    assert m.publicado_em == date(2026, 11, 24) and m.publicado_em_origem == "metadado_pagina"
    assert m.trecho == "A Alfa captou." and m.consulta == "startup capta rodada"


def test_sem_data_sem_titulo_e_sem_https():
    lidas = bn.ler_resposta(corpo([item(page_age=""), item(titulo=""), item(url="http://gazeta.example/x")]), consulta="x")
    assert len(lidas) == 1 and lidas[0].publicado_em is None and lidas[0].publicado_em_origem == "sem_data"


@pytest.mark.parametrize("bruto", [b"nao e json", b"[1, 2]", b'{"results": "x"}'])
def test_resposta_ilegivel_nao_vale_como_nada_achado(bruto):
    with pytest.raises(bn.RespostaIlegivel):
        bn.ler_resposta(bruto, consulta="x")


def test_url_tem_o_periodo_inteiro_e_o_pais_e_nunca_a_chave():
    t = Transporte([ok(corpo([item()])), ok(corpo([]))])
    materias, s = buscar(t)
    assert (s.pedidos, s.lidos, s.materias, s.falhas, s.pendentes) == (2, 2, 1, [], 0) and len(materias) == 1
    req = t.pedidos[0]
    q = parse_qs(urlsplit(req.url).query)
    assert q["freshness"] == ["2026-10-26to2026-11-25"] and q["country"] == ["BR"] and q["count"] == ["20"]
    assert "proxy-injected" not in req.url and req.cabecalhos["X-Subscription-Token"] == "proxy-injected"
    assert req.cabecalhos["User-Agent"] == "MotimNews/0.1"


def test_sem_chave_nao_pede_nada(monkeypatch):
    monkeypatch.delenv(bn.VARIAVEL_TOKEN, raising=False)
    t = Transporte([])
    materias, s = bn.buscar(t, ("a",), desde=DESDE, ate=HOJE, quantos=20, teto_consultas=13, user_agent="x")
    assert s.sem_chave and s.pendentes == 1 and not t.pedidos and not materias


@pytest.mark.parametrize("status, motivo", [(401, "chave ou plano"), (402, "chave ou plano"), (403, "chave ou plano"),
                                            (429, "cota ou ritmo")])
def test_chave_plano_ou_cota_param_a_fonte(status, motivo):
    t = Transporte([ok(b"{}", status)])
    _, s = buscar(t, termos=("a", "b", "c"))
    assert len(t.pedidos) == 1 and motivo in s.falhas[0] and s.pendentes == 2


def test_erro_de_um_termo_nao_para_os_outros():
    t = Transporte([FalhaRede("caiu"), ok(b"", 500), ok(b"xx"), ok(corpo([item()]))])
    materias, s = buscar(t, termos=("a", "b", "c", "d"))
    assert s.pedidos == 4 and s.lidos == 1 and len(materias) == 1 and len(s.falhas) == 3


def test_teto_de_consultas_deixa_termos_pendentes():
    t = Transporte([ok(corpo([])), ok(corpo([]))])
    _, s = buscar(t, termos=("a", "b", "c"), teto=2)
    assert s.pedidos == 2 and s.pendentes == 1 and "teto" in s.falhas[0]


def _config(tmp_path, texto):
    caminho = tmp_path / "s10.toml"
    caminho.write_text(texto, encoding="utf-8")
    return carregar_config(caminho)


@pytest.mark.parametrize("de, para", [("quantos = 20", "quantos = 80"), ("quantos = 20", "quantos = 0"),
                                      ("teto_consultas_rodada = 13", "teto_consultas_rodada = -1")])
def test_config_recusa_valores_fora(tmp_path, de, para):
    assert de in CONFIG_TOML
    with pytest.raises(ErroConfigS10, match="brave_news"):
        _config(tmp_path, CONFIG_TOML.replace(de, para))


def test_config_padrao_liga_a_brave_com_teto_para_todos_os_termos():
    config = carregar_config()
    assert config.brave_ligada and 1 <= config.brave_quantos <= 50
    assert config.brave_teto_consultas >= len(config.termos)


class ClienteFalso:
    def __init__(self, transporte):
        self.transporte = transporte
        self.user_agent = "MotimNews/0.1"
        self.timeout = 15.0
        self.dormir = lambda s: None


def test_coletar_sem_chave_avisa_e_nao_conta_como_falha(tmp_path, monkeypatch):
    monkeypatch.delenv(bn.VARIAVEL_TOKEN, raising=False)
    texto = (CONFIG_TOML.replace("[brave_news]\nligada = false", "[brave_news]\nligada = true")
             .replace("[google_news]\nligada = true", "[google_news]\nligada = false")
             .replace("[cvm]\nligada = true", "[cvm]\nligada = false"))
    config = _config(tmp_path, texto)
    config = type(config)(**{**config.__dict__, "portais": ()})
    materias, situacoes = coletar(ClienteFalso(Transporte([])), config, hoje=HOJE, dias=30)
    [s] = situacoes
    assert "não rodou" in s.fonte and not s.falhas and not materias


def test_coletar_com_chave_le_a_brave(tmp_path, monkeypatch):
    monkeypatch.setenv(bn.VARIAVEL_TOKEN, "proxy-injected")
    texto = (CONFIG_TOML.replace("[brave_news]\nligada = false", "[brave_news]\nligada = true")
             .replace("[google_news]\nligada = true", "[google_news]\nligada = false")
             .replace("[cvm]\nligada = true", "[cvm]\nligada = false"))
    config = _config(tmp_path, texto)
    config = type(config)(**{**config.__dict__, "portais": ()})
    t = Transporte([ok(corpo([item()]))])
    materias, situacoes = coletar(ClienteFalso(t), config, hoje=HOJE, dias=30)
    [s] = situacoes
    assert s.fonte == "brave_news" and (s.pedidos, s.lidos, s.materias) == (1, 1, 1) and not s.falhas
    assert materias[0].descoberta == "brave"
