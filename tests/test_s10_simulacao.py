"""Junção das matérias em operações e a simulação de ponta a ponta, sem rede."""

from __future__ import annotations

import json
from datetime import date

from motim_crawler.s10.__main__ import SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_PARCIAL, main
from motim_crawler.s10.dedup import Lida, juntar
from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.regra import ler_materia
from motim_crawler.s10.simulacao import faixa_idade, janela_dias
from tests.paginas_falsas import TransporteFalso
from tests.s10_falsos import CONFIG_TOML, google_news, ipe_zip, resposta, rss, url_google_news

HOJE = date(2026, 11, 24)


def _lida(titulo: str, dia: date | None, url: str, da_lista: bool = True, resumo: str = "") -> Lida:
    materia = Materia("portal_gazeta_ficticia", "rss", url, titulo, "Gazeta Fictícia", resumo, dia, "rss" if dia else "sem_data")
    return Lida(materia, ler_materia(titulo, resumo), da_lista)


def test_varias_materias_da_mesma_rodada_viram_uma_operacao_com_a_data_da_primeira():
    operacoes, sobra = juntar([
        _lida("Acme capta R$ 180 milhões em extensão da Série A", date(2026, 11, 6), "https://a.example/1"),
        _lida("Acme levanta R$ 80 milhões em Série A", date(2026, 11, 4), "https://b.example/2"),
        _lida("Acme recebe aporte", date(2026, 11, 9), "https://c.example/3"),
    ])
    (operacao,) = operacoes
    assert not sobra
    assert (operacao.chave, operacao.data_primeira_materia, len(operacao.lidas)) == ("investimento|acme|2026-11", date(2026, 11, 4), 3)
    assert (operacao.subtipo, operacao.origem, operacao.extensao) == ("serie_a", "dito", True)
    # R$ 180 milhões contra R$ 80 milhões: diverge, e a confiança cai de alta para média.
    assert operacao.valor_divergente and operacao.confianca == "media"
    assert operacao.primeira_com_valor.valor == 80e6  # fica o valor da primeira matéria


def test_tipos_ditos_diferentes_baixam_a_confianca_e_vale_o_mais_citado():
    (operacao,) = juntar([
        _lida("Acme capta Série A", date(2026, 11, 4), "https://a.example/1"),
        _lida("Acme capta Série A de R$ 40 milhões", date(2026, 11, 5), "https://a.example/2"),
        _lida("Acme capta rodada seed", date(2026, 11, 6), "https://a.example/3"),
    ])[0]
    assert (operacao.subtipo, operacao.confianca) == ("serie_a", "baixa")


def test_familias_diferentes_e_rodadas_distantes_sao_operacoes_separadas():
    operacoes, _ = juntar([
        _lida("Acme capta Série A de R$ 40 milhões", date(2026, 1, 10), "https://a.example/1"),
        _lida("Acme capta Série B de R$ 200 milhões", date(2026, 11, 10), "https://a.example/2"),
        _lida("Acme capta R$ 500 milhões em FIDC", date(2026, 11, 12), "https://a.example/3"),
        _lida("Acme capta Série B", date(2026, 12, 20), "https://a.example/4"),  # 40 dias depois: mesma operação
    ])
    assert sorted(o.chave for o in operacoes) == ["divida|acme|2026-11", "investimento|acme|2026-01", "investimento|acme|2026-11"]
    assert len(next(o for o in operacoes if o.chave == "investimento|acme|2026-11").lidas) == 2


def test_ma_usa_a_comprada_como_empresa_principal_e_guarda_a_compradora():
    (operacao,) = juntar([
        _lida("Orbe compra Acme por US$ 71 milhões", date(2026, 10, 1), "https://a.example/1"),
        _lida("Acme é comprada pela Orbe", date(2026, 10, 3), "https://a.example/2"),
    ])[0]
    assert (operacao.chave, operacao.empresa, operacao.contraparte, operacao.subtipo) == ("ma|acme|2026-10", "Acme", "Orbe", "ma_aquisicao")


def test_inferida_so_pelo_valor_fica_com_confianca_baixa_e_fonte_fora_da_lista_fica_media():
    (pelo_valor,) = juntar([_lida("Acme recebe aporte de R$ 2 milhões", date(2026, 11, 4), "https://a.example/1")])[0]
    assert (pelo_valor.subtipo, pelo_valor.origem, pelo_valor.inferido_por, pelo_valor.confianca) == ("pre_semente", "inferido", "valor", "baixa")
    (fora_da_lista,) = juntar([_lida("Acme capta Série A", date(2026, 11, 4), "https://a.example/1", da_lista=False)])[0]
    assert fora_da_lista.confianca == "media"


def test_materia_sem_data_ou_sem_empresa_nao_cria_operacao_e_boato_fica_de_fora():
    operacoes, sobra = juntar([
        _lida("Acme capta Série A", None, "https://a.example/1"),
        _lida("Com aporte de R$ 10 milhões, startup quer crescer", date(2026, 11, 4), "https://a.example/2"),
        _lida("Acme negocia rodada", date(2026, 11, 4), "https://a.example/3"),
    ])
    assert not operacoes and len(sobra) == 2


def test_faixas_de_idade_e_janela():
    assert [faixa_idade(d) for d in (0, 7, 8, 30, 31, 60, 61, 90, 91, 365, 366)] == [
        "1. até 7 dias", "1. até 7 dias", "2. de 8 a 30 dias", "2. de 8 a 30 dias", "3. de 31 a 60 dias", "3. de 31 a 60 dias",
        "4. de 61 a 90 dias", "4. de 61 a 90 dias", "5. de 91 a 365 dias", "5. de 91 a 365 dias", "6. mais de 365 dias"]
    assert (janela_dias("ma"), janela_dias("investimento"), janela_dias("divida")) == (60, 30, 30)


def _mundo(tmp_path, feed_status: int = 200):
    """Um portal, uma busca e a CVM, com a mesma rodada em três lugares."""
    config = tmp_path / "s10.toml"
    config.write_text(CONFIG_TOML, encoding="utf-8")
    t = TransporteFalso()
    for host in ("gazeta.example", "news.google.com", "dados.example"):
        t.robots(host)
    feed = rss([
        ("Acme capta R$ 180 milhões em extensão da Série A", "https://gazeta.example/acme-serie-a?utm_source=rss", "A rodada foi liderada pelo fundo Orbe.", "Fri, 06 Nov 2026 12:00:00 -0300"),
        ("Orbe compra Lumen por US$ 71 milhões", "https://gazeta.example/orbe-lumen", "", "Mon, 05 Oct 2026 12:00:00 -0300"),
        ("Vitta negocia rodada de R$ 50 milhões", "https://gazeta.example/vitta", "", "Tue, 10 Nov 2026 12:00:00 -0300"),
        ("Gestora Orbe capta fundo de R$ 500 milhões", "https://gazeta.example/fundo", "", "Wed, 11 Nov 2026 12:00:00 -0300"),
        ("Acme capta seed", "https://gazeta.example/antiga", "", "Thu, 01 Jan 2026 12:00:00 -0300"),
    ])
    t.respostas["https://gazeta.example/feed/"] = resposta("https://gazeta.example/feed/", feed, feed_status)
    busca = url_google_news("startup capta rodada", desde=date(2026, 9, 25), ate=date(2026, 10, 26))
    t.respostas[busca] = resposta(busca, google_news([]))
    busca2 = url_google_news("startup capta rodada", desde=date(2026, 10, 26), ate=date(2026, 11, 25))
    t.respostas[busca2] = resposta(busca2, google_news([
        ("Acme levanta R$ 80 milhões em Série A", "Diário Fictício", "https://news.google.com/rss/articles/abc?oc=5", "Wed, 04 Nov 2026 10:00:00 GMT")]))
    cvm = "https://dados.example/ipe_cia_aberta_2026.zip"
    t.respostas[cvm] = resposta(cvm, ipe_zip(2026, [
        ("00.000.000/0001-00", "NORTE S.A.", "Fato Relevante", "Emissão de debêntures de R$ 500 milhões", "2026-11-12", "https://cvm.example/1")]),
        cabecalhos={"Content-Type": "application/zip"})
    return config, t


def test_simulacao_de_ponta_a_ponta_escreve_relatorio_e_lote(tmp_path, capsys):
    config, t = _mundo(tmp_path)
    saida = tmp_path / "saida"
    codigo = main(["simular", "--dias", "60", "--saida", str(saida), "--config", str(config)],
                  transporte=t, hoje=HOJE, dormir=lambda s: None)
    assert codigo == SAIDA_OK, capsys.readouterr()
    lote = json.loads((saida / "lote.json").read_text(encoding="utf-8"))
    operacoes = {o["chave"]: o for o in lote["operacoes"]}
    assert sorted(operacoes) == ["divida|nortesa|2026-11", "investimento|acme|2026-11", "ma|lumen|2026-10"]

    acme = operacoes["investimento|acme|2026-11"]
    # A matéria da busca saiu antes: a operação vale pela data dela, e o valor é o dela.
    assert (acme["subtipo"], acme["data_primeira_materia"], acme["confianca"], acme["extensao"]) == ("serie_a", "2026-11-04", "media", True)
    assert (acme["valor"], acme["moeda"], acme["partes"]) == (80e6, "BRL", [{"nome": "Acme", "papel": "captou"}])
    assert operacoes["ma|lumen|2026-10"]["partes"] == [{"nome": "Lumen", "papel": "comprada"}, {"nome": "Orbe", "papel": "compradora"}]
    norte = operacoes["divida|nortesa|2026-11"]
    assert (norte["subtipo"], norte["partes"]) == ("divida", [{"nome": "NORTE S.A.", "cnpj": "00.000.000/0001-00", "papel": "captou"}])

    materias = {m["url_chave"]: m for m in lote["materias"]}
    assert len(materias) == 6  # a de janeiro ficou fora do período
    assert materias["gazeta.example/acme-serie-a"]["operacao_chave"] == "investimento|acme|2026-11"
    assert materias["news.google.com/rss/articles/abc?oc=5"]["fonte"] == "portal_diario_ficticio"
    assert (materias["gazeta.example/vitta"]["leitura"], materias["gazeta.example/vitta"]["operacao_chave"]) == ("boato", None)
    assert materias["gazeta.example/fundo"]["leitura"] == "fora_do_tema"
    assert materias["cvm.example/1"]["publicado_em_origem"] == "registro_oficial"
    assert all(m["publicado_em"] for m in materias.values())

    texto = (saida / "relatorio.md").read_text(encoding="utf-8")
    assert "3 operações únicas, 3 dentro da janela" in texto
    assert "| serie_a | abordar | 0 | 1 | 0 | 0 | 0 | 0 | 1 |" in texto
    assert "| portal_gazeta_ficticia | 1 | 1 | 5 | nenhuma |" in texto
    assert "—" not in texto


def test_fonte_que_falha_aparece_no_relatorio_e_a_rodada_sai_parcial(tmp_path):
    config, t = _mundo(tmp_path, feed_status=403)
    saida = tmp_path / "saida"
    codigo = main(["simular", "--dias", "60", "--saida", str(saida), "--config", str(config)], transporte=t, hoje=HOJE, dormir=lambda s: None)
    assert codigo == SAIDA_PARCIAL
    assert "| portal_gazeta_ficticia | 1 | 0 | 0 | bloqueada: http 403 |" in (saida / "relatorio.md").read_text(encoding="utf-8")


def test_sem_nenhuma_fonte_lida_a_rodada_falha(tmp_path):
    config, t = _mundo(tmp_path)
    for url in list(t.respostas):
        if "robots.txt" not in url:
            t.respostas[url] = resposta(url, b"", 500)
    assert main(["simular", "--dias", "60", "--saida", str(tmp_path / "s"), "--config", str(config)], transporte=t, hoje=HOJE,
                dormir=lambda s: None) == SAIDA_FALHA


def test_sem_a_pagina_do_crawler_nenhum_pedido_sai(tmp_path, capsys):
    config = tmp_path / "s10.toml"
    config.write_text(CONFIG_TOML.replace('url_sobre = "https://motim.example/crawler"', 'url_sobre = "a definir"'), encoding="utf-8")
    t = TransporteFalso()
    assert main(["simular", "--saida", str(tmp_path / "s"), "--config", str(config)], transporte=t, hoje=HOJE) == SAIDA_ARGUMENTO
    assert not t.pedidos and "a definir" in capsys.readouterr().err


def test_argumento_invalido(tmp_path):
    assert main(["simular", "--dias", "0", "--saida", str(tmp_path)]) == SAIDA_ARGUMENTO
    assert main(["simular"]) == SAIDA_ARGUMENTO
