"""Junção das matérias em operações e a simulação de ponta a ponta, sem rede."""

from __future__ import annotations

import json
import runpy
import sys
from datetime import date
from pathlib import Path

import pytest

from motim_crawler.s10 import __main__ as cli
from motim_crawler.s10.__main__ import SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_PARCIAL, SAIDA_SEM_CONFIGURAR, main
from motim_crawler.s10.dedup import Lida, juntar
from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.leitura_ia import SituacaoIA
from motim_crawler.s10.regra import ler_materia
from motim_crawler.s10.simulacao import Resultado, SituacaoFonte, faixa_idade, janela_dias, montar_lote, relatorio
from motim_crawler.s10.texto import para_o_log
from tests.paginas_falsas import TransporteFalso
from tests.s10_falsos import CONFIG_TOML, google_news, ipe_zip, resposta, rss, url_google_news

HOJE = date(2026, 11, 24)
RAIZ = Path(__file__).resolve().parents[1]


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


def test_semente_e_serie_a_em_meses_seguidos_sao_duas_operacoes():
    operacoes, _ = juntar([
        _lida("Acme capta R$ 5 milhões em seed", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta R$ 80 milhões em série A", date(2026, 12, 1), "https://a.example/2"),
    ])
    assert [(o.chave, o.subtipo, o.confianca) for o in operacoes] == [
        ("investimento|acme|2026-11", "semente", "alta"), ("investimento|acme|2026-12", "serie_a", "alta")]


def test_tipo_inferido_e_tipo_dito_a_mais_de_dez_dias_ficam_juntos_e_pedem_revisao():
    lidas = [
        _lida("Acme recebe aporte de R$ 5 milhões", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta R$ 80 milhões em série A", date(2026, 12, 1), "https://a.example/2"),
    ]
    operacoes, sobra = juntar(lidas)
    assert [(o.chave, o.subtipo, o.origem, o.revisao_motivo) for o in operacoes] == [
        ("investimento|acme|2026-11", "serie_a", "dito", "tipo inferido diferente do tipo dito")]
    lote = montar_lote(Resultado(HOJE, 60, [], lidas, operacoes, sobra), "teste")
    assert lote["operacoes"][0]["revisao_motivo"] == "tipo inferido diferente do tipo dito"


def test_dois_tipos_inferidos_distantes_e_tipo_que_chega_longe_pedem_revisao():
    (inferidos,) = juntar([
        _lida("Acme recebe aporte de R$ 5 milhões", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme recebe aporte de R$ 150 milhões", date(2026, 12, 1), "https://a.example/2"),
    ])[0]
    assert inferidos.origem == "inferido" and inferidos.revisao_motivo == "tipos inferidos diferentes"
    (sem_tipo,) = juntar([
        _lida("Acme recebe aporte", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta Série A", date(2026, 12, 1), "https://a.example/2"),
    ])[0]
    assert (sem_tipo.subtipo, sem_tipo.revisao_motivo) == ("serie_a", "operação sem tipo recebeu o tipo de matéria a mais de 10 dias")
    (perto,) = juntar([
        _lida("Acme recebe aporte", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta Série A", date(2026, 11, 5), "https://a.example/2"),
    ])[0]
    assert perto.revisao_motivo is None
    # Matéria de acompanhamento sem tipo, semanas depois da que tem tipo: não pede revisão.
    (depois,) = juntar([
        _lida("Acme capta R$ 80 milhões em Série A", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme recebe aporte", date(2026, 11, 20), "https://a.example/2"),
    ])[0]
    assert (depois.subtipo, depois.revisao_motivo) == ("serie_a", None)


def test_empresa_cujo_nome_nao_vira_chave_fica_na_sobra_e_nao_derruba_o_lote():
    lidas = [
        _lida("Мегаком capta R$ 10 milhões em série A", date(2026, 11, 3), "https://a.example/1"),
        _lida("Acme capta Série A", date(2026, 11, 4), "https://a.example/2"),
        _lida("Lumen é comprada pela Мегаком", date(2026, 11, 5), "https://a.example/3"),
    ]
    operacoes, sobra = juntar(lidas)
    assert [o.chave for o in operacoes] == ["investimento|acme|2026-11", "ma|lumen|2026-11"]
    assert [l.materia.url for l in sobra] == ["https://a.example/1"]
    lote = montar_lote(Resultado(HOJE, 30, [], lidas, operacoes, sobra), "teste")
    assert all(o["empresa_chave"] for o in lote["operacoes"])
    # a contraparte sem chave não vira parte, e a matéria continua no lote
    assert {o["chave"]: o["partes"] for o in lote["operacoes"]}["ma|lumen|2026-11"] == [{"nome": "Lumen", "papel": "comprada"}]
    assert len(lote["materias"]) == 3


def test_motivo_de_revisao_so_aparece_quando_os_tipos_divergem():
    (mesmo_ciclo,) = juntar([
        _lida("Acme recebe aporte de R$ 5 milhões", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta R$ 80 milhões em série A", date(2026, 11, 6), "https://a.example/2"),
    ])[0]
    assert (mesmo_ciclo.subtipo, mesmo_ciclo.revisao_motivo) == ("serie_a", None)
    (ditos,) = juntar([
        _lida("Acme capta rodada seed", date(2026, 11, 1), "https://a.example/1"),
        _lida("Acme capta Série A", date(2026, 11, 4), "https://a.example/2"),
    ])[0]
    assert (ditos.confianca, ditos.revisao_motivo) == ("baixa", "as matérias dizem tipos diferentes")
    (sem_divergir,) = juntar([_lida("Acme capta Série A", date(2026, 11, 4), "https://a.example/1")])[0]
    assert sem_divergir.revisao_motivo is None


def test_duas_rodadas_no_mesmo_mes_ganham_chaves_diferentes():
    operacoes, _ = juntar([
        _lida("Acme capta rodada seed", date(2026, 11, 2), "https://a.example/1"),
        _lida("Acme capta Série A de R$ 80 milhões", date(2026, 11, 20), "https://a.example/2"),
        _lida("Acme capta Série A", date(2026, 11, 22), "https://a.example/3"),
    ])
    assert [(o.chave, len(o.lidas)) for o in operacoes] == [("investimento|acme|2026-11", 1), ("investimento|acme|2026-11|serie_a", 2)]


def test_duas_compradoras_diferentes_da_mesma_empresa_sao_duas_operacoes():
    operacoes, _ = juntar([
        _lida("Orbe compra Acme", date(2026, 11, 1), "https://a.example/1"),
        _lida("Lumen compra Acme", date(2026, 11, 25), "https://a.example/2"),
    ])
    assert [(o.chave, o.contraparte) for o in operacoes] == [("ma|acme|2026-11", "Orbe"), ("ma|acme|2026-11|lumen", "Lumen")]


def test_nome_com_cara_de_pessoa_nao_vai_para_o_lote_nem_para_o_relatorio(tmp_path):
    lidas = [
        _lida("Fulano compra 30% da Acme", date(2026, 11, 3), "https://a.example/1"),
        _lida("Lumen é comprada por Maria Souza", date(2026, 11, 4), "https://a.example/2"),
        _lida("João Silva capta R$ 5 milhões", date(2026, 11, 5), "https://a.example/3"),
    ]
    assert [(l.leitura.empresa, l.leitura.contraparte, l.leitura.contraparte_pessoa) for l in lidas] == [
        ("Acme", None, True), ("Lumen", None, True), (None, None, False)]
    operacoes, sobra = juntar(lidas)
    resultado = Resultado(HOJE, 30, [], lidas, operacoes, sobra)
    lote = montar_lote(resultado, "teste")
    por_chave = {o["chave"]: o for o in lote["operacoes"]}
    # O investidor pessoa física vira "investidores-anjo"; a compradora pessoa física não vira parte.
    assert por_chave["investimento|acme|2026-11"]["investidores"] == ["investidores-anjo"]
    assert por_chave["ma|lumen|2026-11"]["partes"] == [{"nome": "Lumen", "papel": "comprada"}]
    assert len(sobra) == 1  # a matéria cujo sujeito é uma pessoa fica sem empresa, para revisão
    estruturado = json.dumps(lote["operacoes"], ensure_ascii=False) + relatorio(resultado)
    assert not any(nome in estruturado for nome in ("Fulano", "Maria", "Souza", "João", "Silva"))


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
    # Duas janelas de 31 dias, cada uma com um dia de folga de cada lado na consulta.
    busca = url_google_news("startup capta rodada", desde=date(2026, 9, 24), ate=date(2026, 10, 26))
    t.respostas[busca] = resposta(busca, google_news([]))
    busca2 = url_google_news("startup capta rodada", desde=date(2026, 10, 25), ate=date(2026, 11, 25))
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
    assert acme["empresa_chave"] == "acme" and "criado_por" not in lote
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
    # O relatório vai para o resumo do Actions: só a empresa principal, sem contraparte nem título.
    assert "Contraparte" not in texto and "Orbe" not in texto and "liderada" not in texto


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


def test_sem_contato_nenhum_pedido_sai(tmp_path, capsys):
    config = tmp_path / "s10.toml"
    config.write_text(CONFIG_TOML.replace('contato = "contato@motim.example"', 'contato = "a definir"'), encoding="utf-8")
    t = TransporteFalso()
    # Código próprio, para o workflow tratar como "não rodou" e não como falha.
    assert main(["simular", "--saida", str(tmp_path / "s"), "--config", str(config)], transporte=t, hoje=HOJE) == SAIDA_SEM_CONFIGURAR
    assert not t.pedidos and "a definir" in capsys.readouterr().err
    assert SAIDA_SEM_CONFIGURAR not in (SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_PARCIAL)


def test_argumento_invalido(tmp_path):
    assert main(["simular", "--dias", "0", "--saida", str(tmp_path)]) == SAIDA_ARGUMENTO
    assert main(["simular"]) == SAIDA_ARGUMENTO


# --- o relatório e o log são públicos: texto de fora nunca chega cru (MOT-579) ---------------------------------------

# O que um portal pode pôr num link, num nome ou numa mensagem: quebras de linha, comando do Actions nas duas formas,
# barra de tabela, HTML, link e código de Markdown, cor de terminal e letra invisível.
SUJO = ("Acme\n::error::SENTINELA\r\n  ::add-mask::a\u2028::warning::b\x0b##[error]c | d <img src=x> [e](https://f.example) `g`"
        " \x1b[31m\u202eh\u200b\x00")


def _sem_comando_nem_estrutura_nova(texto: str, limpo: str) -> None:
    assert not [linha for linha in texto.splitlines() if linha.lstrip().startswith("::")], "comando no começo da linha"
    assert "##[" not in texto, "comando no formato antigo, lido em qualquer ponto da linha"
    assert all(c == "\n" or c.isprintable() for c in texto), "caractere de controle ou invisível"
    assert not any(marca in texto.replace("\\" + marca, "") for marca in "[]`<>"), "link, código ou HTML sem escape"
    # As mesmas linhas e as mesmas colunas do relatório limpo: nada de fora abriu linha nem célula.
    assert [linha.replace("\\|", "").count("|") for linha in texto.splitlines()] == [l.count("|") for l in limpo.splitlines()]


@pytest.mark.parametrize("sujo", [SUJO, "\n::error::x", "##[add-mask]y", "a | b", "\\| c", "x" * 5000])
def test_para_o_log_deixa_o_texto_numa_linha_sem_comando_e_sem_marcacao(sujo):
    texto = para_o_log(sujo)
    _sem_comando_nem_estrutura_nova("| " + texto + " |", "| x |")
    assert len(texto) <= 1200 and para_o_log("Acme S.A. (https://gazeta.example/a_b?x=1&y=2)") == "Acme S.A. (https://gazeta.example/a_b?x=1&y=2)"


def test_texto_de_fora_nunca_chega_cru_ao_relatorio():
    def monta(link: str, falha: str, modelo: str) -> str:
        lidas = [_lida("Acme capta R$ 80 milhões em Série A", date(2026, 11, 4), link)]
        operacoes, sobra = juntar(lidas)
        ia = SituacaoIA(alvo=1, chamadas=1, falhas=[falha], modelo=modelo)
        return relatorio(Resultado(HOJE, 30, [SituacaoFonte("portal_gazeta_ficticia", 1, 0, 0, (falha,))], lidas, operacoes, sobra, ia))

    limpo = monta("https://gazeta.example/acme", "http 500", "modelo-ficticio")
    texto = monta("https://gazeta.example/acme" + SUJO, "feed ilegível: " + SUJO, SUJO)
    assert "| Acme | serie_a |" in limpo and "SENTINELA" in texto  # o texto de fora continua lá, saneado
    _sem_comando_nem_estrutura_nova(texto, limpo)


def test_link_com_quebra_de_linha_no_feed_nao_abre_linha_no_relatorio(tmp_path):
    """De ponta a ponta: o link de um item do feed é o texto de fora que o relatório mostra inteiro."""
    def roda(pasta, sufixo: str) -> str:
        pasta.mkdir()
        config, t = _mundo(pasta)
        url = "https://gazeta.example/feed/"
        feed = t.respostas[url].corpo.replace(b"https://gazeta.example/orbe-lumen", b"https://gazeta.example/orbe-lumen" + sufixo.encode())
        t.respostas[url] = resposta(url, feed)
        codigo = main(["simular", "--dias", "60", "--saida", str(pasta / "saida"), "--config", str(config)],
                      transporte=t, hoje=HOJE, dormir=lambda s: None)
        assert codigo == SAIDA_OK
        return (pasta / "saida" / "relatorio.md").read_text(encoding="utf-8")

    limpo, texto = roda(tmp_path / "limpo", ""), roda(tmp_path / "sujo", "\n::error::SENTINELA\n##[warning]x|y")
    assert "| https://gazeta.example/orbe-lumen ::error::SENTINELA ##\\[warning\\]x\\|y |" in texto
    _sem_comando_nem_estrutura_nova(texto, limpo)


def test_fonte_redirecionada_e_feed_ilegivel_aparecem_sem_texto_do_portal(tmp_path):
    config, t = _mundo(tmp_path)
    url = "https://gazeta.example/feed/"
    t.respostas[url] = resposta(url, b"", 302, {"Location": "https://gazeta.example/SENTINELA\n::error::x"})
    cvm = "https://dados.example/ipe_cia_aberta_2026.zip"
    t.respostas[cvm] = resposta(cvm, b"", 500)
    for busca in [u for u in t.respostas if "news.google.com/rss/search" in u]:
        t.respostas[busca] = resposta(busca, b'<SENTINELA xmlns="urn:SENTINELA&#10;::error::x"/>')
    assert main(["simular", "--dias", "60", "--saida", str(tmp_path / "s"), "--config", str(config)], transporte=t, hoje=HOJE,
                dormir=lambda s: None) == SAIDA_FALHA
    texto = (tmp_path / "s" / "relatorio.md").read_text(encoding="utf-8")
    assert "| portal_gazeta_ficticia | 1 | 0 | 0 | redirecionada: http 302 |" in texto
    assert "feed ilegível: raiz desconhecida: não é RSS nem Atom (2 pedidos)" in texto and "SENTINELA" not in texto


def test_erro_nao_previsto_sai_so_com_o_tipo_e_o_lugar(tmp_path, monkeypatch, capsys):
    """A mensagem de um erro que ninguém previu pode citar o feed. Pela linha de comando, o log leva o tipo e o lugar."""
    def quebra(*_args, **_kwargs):
        raise ValueError("could not convert string to float: 'SENTINELA'")

    monkeypatch.setattr(cli, "main", quebra)
    assert cli.executar(["simular", "--saida", str(tmp_path)]) == SAIDA_FALHA
    erro = capsys.readouterr().err
    assert erro == f"erro: ValueError em test_s10_simulacao.py, linha {quebra.__code__.co_firstlineno + 1}\n"

    # E é por ela que ``python -m motim_crawler.s10`` entra.
    monkeypatch.setattr("motim_crawler.s10.config.carregar_config", quebra)
    monkeypatch.setattr(sys, "argv", ["s10", "simular", "--saida", str(tmp_path)])
    with pytest.warns(RuntimeWarning), pytest.raises(SystemExit) as saida:
        runpy.run_module("motim_crawler.s10", run_name="__main__")
    erro = capsys.readouterr().err
    assert saida.value.code == SAIDA_FALHA and erro.startswith("erro: ValueError em ") and "SENTINELA" not in erro


def test_no_workflow_o_relatorio_passa_pelo_log_com_a_leitura_de_comandos_parada():
    """Segunda trava, depois do saneamento: enquanto o relatório passa, o Actions não lê comando nenhum. A senha é
    sorteada na hora, e a linha em branco antes dela garante que ela caia no começo de uma linha."""
    passo = (RAIZ / ".github/workflows/s10-simulacao.yml").read_text(encoding="utf-8")
    para, mostra, branco, volta = (passo.index(trecho) for trecho in (
        'echo "::stop-commands::$senha"\n', "\n            cat saida_s10/relatorio.md\n", "\n            echo\n", 'echo "::$senha::"\n'))
    assert para < mostra < branco < volta and "secrets.token_hex(16)" in passo
    # A outra cópia vai para o resumo, que é um arquivo: o Actions não lê comando nele.
    assert passo.count("cat saida_s10/relatorio.md") == 2 and 'cat saida_s10/relatorio.md >> "$GITHUB_STEP_SUMMARY"' in passo
