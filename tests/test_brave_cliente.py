"""Cliente da Brave: chamada, desfechos com tipo, repetição, disjuntor, teto, cota, paginação e saída."""

import logging
from pathlib import Path

import pytest

from brave_falso import (
    API_TESTE,
    TOKEN_FALSO,
    BraveFalsa,
    FilaDeRespostas,
    erro_brave,
    pagina,
    parametros,
    resposta,
    resultado,
)
from motim_crawler.adaptadores import (
    AdaptadorFonte,
    Consulta,
    ErroConta,
    ErroCota,
    ErroEstrutura,
    ErroTransitorio,
    conferir_estrutura,
)
from motim_crawler.brave import cliente as mod
from motim_crawler.brave.cliente import (
    AdaptadorBrave,
    ClienteBrave,
    ErroConfiguracaoBrave,
    ErroCotaMensal,
    ErroDisjuntor,
    ErroRequisicao,
    ErroTetoRodada,
    ItemBrave,
    limpar_texto,
    motivo_descarte_url,
)
from motim_crawler.brave.config import ConfigApi, ErroConfigBrave, carregar_config
from motim_crawler.brave.cota import ControleCota, usadas_no_mes
from motim_crawler.http import FalhaRede, RespostaHttp
from motim_crawler.relogio import relogio_fixo

CONSULTA = Consulta(id=7, fonte="brave_search", texto='site:linkedin.com/in "Direito" "USP" diretor', tier=1)
RAIZ = Path(__file__).resolve().parents[1]


def _cliente(transporte, *, teto=50, api=API_TESTE, reservar=None, **opcoes):
    esperas: list[float] = []
    c = ClienteBrave(TOKEN_FALSO, api=api, teto_chamadas=teto, transporte=transporte, dormir=esperas.append,
                     monotonico=lambda: 0.0, reservar_chamada=reservar, **opcoes)
    return c, esperas


def _perfis(n, prefixo="perfil"):
    return [resultado(f"{prefixo}-{i}", f"Pessoa {i} - Diretor - Empresa {i} | LinkedIn", "Direito pela USP")
            for i in range(n)]


# Chamada

def test_chamada_vai_ao_endpoint_com_a_chave_no_cabecalho_e_nunca_na_url():
    fila = FilaDeRespostas(resposta(200, pagina([], False)))
    c, _ = _cliente(fila)
    c.pagina(CONSULTA.texto, 0, "rotulo")
    req = fila.requisicoes[0]
    assert req.metodo == "GET"
    assert req.url.startswith("https://api.search.brave.com/res/v1/web/search?")
    assert req.cabecalhos["X-Subscription-Token"] == TOKEN_FALSO
    assert TOKEN_FALSO not in req.url
    assert parametros(req) == {"q": CONSULTA.texto, "count": "3", "offset": "0", "result_filter": "web"}
    assert req.timeout == API_TESTE.timeout_segundos


def test_token_ausente_ou_malformado_nao_chama():
    with pytest.raises(ErroConfiguracaoBrave, match="MOTIM_BRAVE_TOKEN"):
        ClienteBrave.do_ambiente(api=API_TESTE, teto_chamadas=1)
    for ruim in ("", "   ", "chave\ncom-quebra", "com espaco"):
        with pytest.raises(ErroConfiguracaoBrave):
            ClienteBrave(ruim, api=API_TESTE, teto_chamadas=1)


def test_token_do_ambiente(monkeypatch):
    monkeypatch.setenv("MOTIM_BRAVE_TOKEN", f"  {TOKEN_FALSO}  ")
    assert ClienteBrave.do_ambiente(api=API_TESTE, teto_chamadas=1).token == TOKEN_FALSO


def test_repr_nao_mostra_a_chave():
    c, _ = _cliente(FilaDeRespostas())
    assert TOKEN_FALSO not in repr(c) and TOKEN_FALSO not in str(c)


def test_cliente_padrao_usa_o_transporte_urllib():
    c = ClienteBrave(TOKEN_FALSO, api=API_TESTE, teto_chamadas=1)
    assert c.transporte is mod.transporte_urllib


def test_urllib_real_esta_barrado_nos_testes():
    req = mod.Requisicao("GET", "https://api.search.brave.com/res/v1/web/search?q=x", {}, None, 1.0)
    with pytest.raises(AssertionError, match="urllib real"):
        mod.transporte_urllib(req)


def test_adaptador_segue_o_protocolo():
    c, _ = _cliente(FilaDeRespostas())
    assert isinstance(AdaptadorBrave(c), AdaptadorFonte)
    assert AdaptadorBrave(c).codigo == "brave_search"


# Paginação

def test_paginacao_ate_o_sinal_de_fim():
    brave = BraveFalsa({CONSULTA.texto: _perfis(7)})
    c, _ = _cliente(brave)
    r = AdaptadorBrave(c).buscar(CONSULTA)
    assert [p["offset"] for p in brave.chamadas()] == ["0", "1", "2"]
    assert (r.paginas, r.chamadas, r.resultados_brutos, len(r.itens)) == (3, 3, 7, 7)
    assert r.parada == "fim" and not r.saturada
    assert conferir_estrutura(r) is r


def test_pagina_curta_nao_encerra_sem_o_sinal_de_fim():
    # Veio menos que o pedido, mas a API diz que há mais: segue para a próxima.
    fila = FilaDeRespostas(
        resposta(200, pagina(_perfis(1, "a"), True)),
        resposta(200, pagina(_perfis(2, "b"), False)),
    )
    c, _ = _cliente(fila)
    r = AdaptadorBrave(c).buscar(CONSULTA)
    assert r.paginas == 2 and len(r.itens) == 3 and r.parada == "fim"


def test_saturacao_no_teto_de_offset():
    brave = BraveFalsa({CONSULTA.texto: _perfis(20)})
    c, _ = _cliente(brave)
    r = AdaptadorBrave(c).buscar(CONSULTA)
    # offset_max 2: lê 3 páginas de 3 e para com resultado sobrando.
    assert [p["offset"] for p in brave.chamadas()] == ["0", "1", "2"]
    assert r.saturada and r.parada == "teto" and len(r.itens) == 9


def test_pagina_repetida_encerra_com_motivo():
    mesma = _perfis(3)
    fila = FilaDeRespostas(resposta(200, pagina(mesma, True)), resposta(200, pagina(mesma, True)))
    c, _ = _cliente(fila)
    r = AdaptadorBrave(c).buscar(CONSULTA)
    assert r.parada == "pagina_repetida" and not r.saturada and len(r.itens) == 3 and r.paginas == 2


def test_pagina_vazia_com_mais_resultados_e_resposta_invalida():
    fila = FilaDeRespostas(resposta(200, pagina([], True)))
    c, _ = _cliente(fila)
    with pytest.raises(ErroEstrutura, match="página vazia"):
        AdaptadorBrave(c).buscar(CONSULTA)


def test_consulta_sem_resultado_com_estrutura_e_vazio_legitimo():
    c, _ = _cliente(FilaDeRespostas(resposta(200, pagina([], False))))
    r = AdaptadorBrave(c).buscar(CONSULTA)
    assert r.itens == [] and r.resultados_brutos == 0 and r.parada == "fim"


def test_offset_fora_do_limite_configurado_e_recusado_sem_chamar():
    fila = FilaDeRespostas()
    c, _ = _cliente(fila)
    with pytest.raises(ValueError):
        c.pagina("x", API_TESTE.offset_max + 1, "rotulo")
    assert fila.requisicoes == []


# Estrutura

@pytest.mark.parametrize("corpo", [
    {"type": "search", "query": {"more_results_available": False}},  # sem web
    {"type": "search", "query": {"more_results_available": False}, "web": {"results": "x"}},
    {"type": "search", "web": {"results": []}},  # sem o sinal de fim
    {"type": "search", "query": {"more_results_available": "nao"}, "web": {"results": []}},
    {"type": "search", "query": {"more_results_available": False}, "web": {"results": [{"title": "t"}]}},
    {"type": "search", "query": {"more_results_available": False}, "web": {"results": [{"url": 1, "title": "t"}]}},
    [],
])
def test_resposta_200_sem_estrutura_e_erro_nunca_vazio(corpo):
    c, _ = _cliente(FilaDeRespostas(resposta(200, corpo)))
    with pytest.raises(ErroEstrutura) as exc:
        AdaptadorBrave(c).buscar(CONSULTA)
    assert exc.value.chamadas == 1


def test_corpo_que_nao_e_json_e_erro_de_estrutura():
    c, _ = _cliente(FilaDeRespostas(RespostaHttp(200, {}, b"<html>desafio</html>")))
    with pytest.raises(ErroEstrutura):
        c.pagina("x", 0, "rotulo")


def test_redirecionamento_e_erro_de_estrutura():
    c, _ = _cliente(FilaDeRespostas(resposta(302, None, {"Location": "https://outro.exemplo/"})))
    with pytest.raises(ErroEstrutura, match="redirecionamento"):
        c.pagina("x", 0, "rotulo")


# 429, Retry-After, conta, transitório

def test_429_respeita_o_retry_after_e_repete():
    fila = FilaDeRespostas(erro_brave(429, cabecalhos={"Retry-After": "2"}), resposta(200, pagina([], False)))
    c, esperas = _cliente(fila)
    c.pagina("x", 0, "rotulo")
    assert esperas == [2.0] and len(fila.requisicoes) == 2


def test_429_sem_retry_after_espera_crescente():
    fila = FilaDeRespostas(erro_brave(429), erro_brave(429), resposta(200, pagina([], False)))
    c, esperas = _cliente(fila)
    c.pagina("x", 0, "rotulo")
    assert esperas == [1.0, 2.0]


def test_429_insistente_vira_cota_e_para_a_fonte():
    fila = FilaDeRespostas(*[erro_brave(429, cabecalhos={"Retry-After": "1"}) for _ in range(mod.TENTATIVAS)])
    c, _ = _cliente(fila)
    with pytest.raises(ErroCota) as exc:
        AdaptadorBrave(c).buscar(CONSULTA)
    assert exc.value.chamadas == mod.TENTATIVAS and exc.value.http_status == 429


def test_429_com_retry_after_longo_desiste_sem_esperar():
    fila = FilaDeRespostas(erro_brave(429, cabecalhos={"Retry-After": "3600"}))
    c, esperas = _cliente(fila)
    with pytest.raises(ErroCota, match="Retry-After"):
        c.pagina("x", 0, "rotulo")
    assert esperas == [] and len(fila.requisicoes) == 1


def test_429_de_cota_do_plano_nao_repete():
    fila = FilaDeRespostas(erro_brave(429, codigo="QUOTA_LIMITED", cabecalhos={"Retry-After": "1"}))
    c, esperas = _cliente(fila)
    with pytest.raises(ErroCota, match="QUOTA_LIMITED"):
        c.pagina("x", 0, "rotulo")
    assert esperas == [] and len(fila.requisicoes) == 1


@pytest.mark.parametrize("status", [401, 402, 403])
def test_erro_de_conta_aborta_e_o_cliente_para(status):
    fila = FilaDeRespostas(erro_brave(status, codigo="SUBSCRIPTION_TOKEN_INVALID"))
    c, _ = _cliente(fila)
    with pytest.raises(ErroConta) as exc:
        AdaptadorBrave(c).buscar(CONSULTA)
    assert exc.value.http_status == status and exc.value.chamadas == 1
    with pytest.raises(ErroConta, match="parado"):
        c.pagina("x", 0, "rotulo")
    assert len(fila.requisicoes) == 1


def test_5xx_e_rede_repetem_e_depois_desistem():
    fila = FilaDeRespostas(erro_brave(503, codigo="X"), FalhaRede("TimeoutError"), resposta(200, pagina([], False)))
    c, esperas = _cliente(fila)
    c.pagina("x", 0, "rotulo")
    assert esperas == [1.0, 2.0]
    fila = FilaDeRespostas(*[erro_brave(500, codigo="X") for _ in range(mod.TENTATIVAS)])
    c, _ = _cliente(fila)
    with pytest.raises(ErroTransitorio):
        c.pagina("x", 0, "rotulo")


def test_outro_4xx_nao_repete():
    fila = FilaDeRespostas(erro_brave(422, codigo="VALIDATION"))
    c, _ = _cliente(fila)
    with pytest.raises(ErroRequisicao, match="422"):
        c.pagina("x", 0, "rotulo")
    assert len(fila.requisicoes) == 1


def test_disjuntor_abre_depois_de_falhas_seguidas():
    fila = FilaDeRespostas(*[erro_brave(500, codigo="X") for _ in range(6)])
    c, _ = _cliente(fila, falhas_para_abrir=4)
    with pytest.raises(ErroTransitorio):
        c.pagina("x", 0, "rotulo")
    with pytest.raises(ErroDisjuntor):
        c.pagina("x", 0, "rotulo")
    assert len(fila.requisicoes) == 4 and c.disjuntor_aberto


def test_teto_de_chamadas_da_rodada():
    brave = BraveFalsa({CONSULTA.texto: _perfis(20)})
    c, _ = _cliente(brave, teto=2)
    with pytest.raises(ErroTetoRodada) as exc:
        AdaptadorBrave(c).buscar(CONSULTA)
    assert len(brave.requisicoes) == 2 and exc.value.chamadas == 2


def test_ritmo_respeita_o_intervalo_minimo():
    # Fim da 1ª; antes da 2ª (espera 0,8); fim da 2ª; antes da 3ª (espera 0,7); fim da 3ª.
    relogio = iter([0.0, 0.2, 1.0, 1.3, 2.0])
    api = ConfigApi(count_max=3, offset_max=2, intervalo_minimo_segundos=1.0, timeout_segundos=5.0)
    brave = BraveFalsa({CONSULTA.texto: _perfis(7)})
    esperas: list[float] = []
    c = ClienteBrave(TOKEN_FALSO, api=api, teto_chamadas=10, transporte=brave, dormir=esperas.append,
                     monotonico=lambda: next(relogio))
    AdaptadorBrave(c).buscar(CONSULTA)
    assert esperas == [pytest.approx(0.8), pytest.approx(0.7)]


# Cota do mês

def test_cota_mensal_soma_no_banco_e_nunca_fica_negativa(conn, relogio):
    cota = ControleCota(conn, "brave_search", 3, relogio)
    assert [cota.reservar() for _ in range(5)] == [True, True, True, False, False]
    assert cota.usadas() == 3 and cota.restante() == 0
    assert usadas_no_mes(conn, "brave_search", "2026-11") == 3
    # Outro mês tem a sua conta.
    from datetime import datetime, timezone
    dezembro = ControleCota(conn, "brave_search", 3, relogio_fixo(datetime(2026, 12, 1, tzinfo=timezone.utc)))
    assert dezembro.restante() == 3


def test_cota_zero_nunca_reserva(conn, relogio):
    assert ControleCota(conn, "brave_search", 0, relogio).reservar() is False


def test_cota_esgotada_no_meio_da_paginacao_para_sem_chamar(conn, relogio):
    cota = ControleCota(conn, "brave_search", 2, relogio)
    brave = BraveFalsa({CONSULTA.texto: _perfis(9)})
    c, _ = _cliente(brave, reservar=cota.reservar)
    with pytest.raises(ErroCotaMensal) as exc:
        AdaptadorBrave(c).buscar(CONSULTA)
    assert isinstance(exc.value, ErroCota)
    assert len(brave.requisicoes) == 2 and exc.value.chamadas == 2
    assert cota.usadas() == 2 and cota.restante() == 0


# Saída do adaptador

def test_saida_com_fonte_consulta_url_titulo_trecho_e_data():
    brave = BraveFalsa({CONSULTA.texto: [resultado(
        "fulana-exemplo", "<strong>Fulana</strong> Exemplo - Diretora - Alfa &amp; Beta | LinkedIn",
        "Formação: Faculdade de <strong>Direito</strong> da <b>USP</b> &#x27;92 &middot; S&atilde;o Paulo")]})
    c, _ = _cliente(brave)
    item = AdaptadorBrave(c).buscar(CONSULTA).itens[0]
    assert isinstance(item, ItemBrave)
    assert item.titulo == "Fulana Exemplo - Diretora - Alfa & Beta | LinkedIn"
    assert item.trecho == "Formação: Faculdade de Direito da USP '92 · São Paulo"
    assert (item.fonte, item.consulta_id, item.url, item.data) == (
        "brave_search", 7, "https://br.linkedin.com/in/fulana-exemplo", "2026-10-01T00:00:00")


def test_limpar_texto_desfaz_entidade_que_vira_tag():
    assert limpar_texto("a &lt;strong&gt;b&lt;/strong&gt; &quot;c&quot;") == 'a b "c"'


@pytest.mark.parametrize("url, motivo", [
    ("https://br.linkedin.com/in/fulana", None),
    ("https://linkedin.com/in/fulana/", None),
    ("https://www.linkedin.com/company/alfa", "url_nao_perfil"),
    ("https://www.linkedin.com/pub/dir/fulana", "url_nao_perfil"),
    ("https://www.linkedin.com/posts/fulana_x", "url_nao_perfil"),
    ("https://linkedin.com.exemplo.net/in/fulana", "host_fora_do_linkedin"),
    ("https://falsolinkedin.com/in/fulana", "host_fora_do_linkedin"),
    ("https://linkedin.com@exemplo.net/in/fulana", "host_fora_do_linkedin"),
    ("https://exemplo.com.br/equipe/fulana", "host_fora_do_linkedin"),
    ("ftp://linkedin.com/in/fulana", "url_invalida"),
    ("https://[::1/in/x", "url_invalida"),
])
def test_motivo_de_descarte_da_url(url, motivo):
    assert motivo_descarte_url(url) == motivo


def test_url_que_nao_e_perfil_e_host_falso_sao_descartados_com_motivo():
    brave = BraveFalsa({CONSULTA.texto: [
        resultado("ok", "Pessoa Ok - CEO - Alfa | LinkedIn", "Direito pela USP"),
        resultado("x", "Empresa Alfa | LinkedIn", url="https://www.linkedin.com/company/alfa"),
        resultado("y", "Pessoa Falsa - CEO | LinkedIn", url="https://linkedin.com.exemplo.net/in/pessoa-falsa"),
    ]})
    c, _ = _cliente(brave)
    r = AdaptadorBrave(c).buscar(CONSULTA)
    assert [i.url for i in r.itens] == ["https://br.linkedin.com/in/ok"]
    assert r.descartes == {"host_fora_do_linkedin": 1, "url_nao_perfil": 1}
    assert r.resultados_brutos == 3


# Nenhuma chave em mensagem nem log

def test_chave_ausente_de_mensagens_e_logs(caplog):
    caplog.set_level(logging.DEBUG, logger="motim_crawler")
    casos = [
        FilaDeRespostas(erro_brave(401)),
        FilaDeRespostas(*[erro_brave(429) for _ in range(mod.TENTATIVAS)]),
        FilaDeRespostas(*[erro_brave(500) for _ in range(mod.TENTATIVAS)]),
        FilaDeRespostas(*[FalhaRede("URLError") for _ in range(mod.TENTATIVAS)]),
        FilaDeRespostas(resposta(200, {"x": 1})),
        FilaDeRespostas(erro_brave(422)),
    ]
    mensagens = []
    for fila in casos:
        c, _ = _cliente(fila)
        with pytest.raises(Exception) as exc:
            AdaptadorBrave(c).buscar(CONSULTA)
        mensagens.append(str(exc.value))
        mensagens.append(repr(exc.value))
    texto = " ".join(mensagens) + " ".join(r.getMessage() for r in caplog.records)
    assert TOKEN_FALSO not in texto
    # Nem o texto da consulta, nem o detalhe do erro da Brave (que pode ecoá-la).
    assert "diretor" not in texto and "detalhe sintético" not in texto
    assert "consulta 7" in texto


# Config

def test_config_versionada_carrega():
    config = carregar_config(RAIZ / "config" / "brave.toml")
    assert config.api.count_max == 20 and config.api.offset_max == 9
    assert config.cota_mensal > 0 and config.sondagem.teto_chamadas > 0


def test_config_recusa_chave_desconhecida_e_falta(tmp_path):
    base = (RAIZ / "config" / "brave.toml").read_text(encoding="utf-8")
    arquivo = tmp_path / "brave.toml"
    arquivo.write_text(base.replace("count_max = 20", "count_max = 20\ncont_max = 20"), encoding="utf-8")
    with pytest.raises(ErroConfigBrave, match="desconhecidas"):
        carregar_config(arquivo)
    arquivo.write_text(base.replace("cota_mensal = 1000", ""), encoding="utf-8")
    with pytest.raises(ErroConfigBrave, match="cota_mensal"):
        carregar_config(arquivo)
    arquivo.write_text(base.replace("count_max = 20", "count_max = 0"), encoding="utf-8")
    with pytest.raises(ErroConfigBrave, match="count_max"):
        carregar_config(arquivo)
    with pytest.raises(ErroConfigBrave, match="não encontrada"):
        carregar_config(tmp_path / "nao-existe.toml")
