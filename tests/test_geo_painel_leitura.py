"""A leitura guiada do painel de GEO: frases e força do sinal por regra fixa, e os casos de borda."""

from __future__ import annotations

import copy
import json
import re
from pathlib import Path

import geo_demo
import pytest

from motim_crawler.geo import painel
from motim_crawler.geo import painel_leitura as pl
from motim_crawler.geo.config import PASTA_POOLS_PADRAO
from motim_crawler.geo.pool import carregar_pool

MOTIM = pl.TextoDaMarca("MOTIM", "a", False, "agência", "agências", "a")


@pytest.fixture(scope="module")
def relogio_modulo():
    from conftest import MOMENTO
    from motim_crawler.relogio import relogio_fixo

    return relogio_fixo(MOMENTO)


@pytest.fixture(scope="module")
def demo(tmp_path_factory, relogio_modulo):
    pasta = tmp_path_factory.mktemp("demo_leitura")
    geo_demo.gerar(pasta)
    pool = carregar_pool(pasta / "pools" / "motim.toml")
    tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
    texto = pl.carregar_texto_da_marca(pasta / "pools" / "painel" / "motim.toml", pool.marca.nome)
    dados = painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio_modulo, texto=texto)
    return {"pasta": pasta, "pool": pool, "tipos": tipos, "links": links, "dados": dados}


def _textos(no) -> list[str]:
    """Todas as strings de uma estrutura, para varrer o texto que vai para a tela."""
    if isinstance(no, str):
        return [no]
    if isinstance(no, dict):
        return [s for v in no.values() for s in _textos(v)]
    if isinstance(no, (list, tuple)):
        return [s for v in no for s in _textos(v)]
    return []


# --------------------------------------------------------------------------- força do sinal


def _iv(est: float, meia: float) -> dict:
    return {"est": est, "baixo": est - meia, "alto": est + meia}


@pytest.mark.parametrize(("meia", "rodadas", "nivel"), [
    (0.08, 10, "firme"),          # nas duas bordas do firme
    (0.081, 10, "indicativo"),    # margem um pouco acima de 8 pontos
    (0.05, 9, "indicativo"),      # margem boa, rodadas de menos para firme
    (0.15, 5, "indicativo"),      # nas duas bordas do indicativo
    (0.151, 30, "cedo"),          # margem larga demais, mesmo com muitas rodadas
    (0.02, 4, "cedo"),            # margem estreita, rodadas de menos
])
def test_regra_da_forca_do_sinal(meia, rodadas, nivel):
    s = pl.sinal(_iv(0.4, meia), rodadas)
    assert s["nivel"] == nivel
    assert s["barras"] == {"firme": 3, "indicativo": 2, "cedo": 1}[nivel]
    assert s["texto"].startswith(pl.ROTULOS[nivel][0])


def test_sinal_sem_dado_e_rebaixar():
    assert pl.sinal(None, 20)["nivel"] == "sem_dado"
    assert pl.sinal({"est": None, "baixo": None, "alto": None}, 20)["barras"] == 0
    assert pl.sinal_por_rodadas(0)["nivel"] == "sem_dado"
    assert [pl.sinal_por_rodadas(n)["nivel"] for n in (1, 5, 10)] == ["cedo", "indicativo", "firme"]
    firme = pl.sinal(_iv(0.4, 0.02), 20)
    assert pl.rebaixar(firme, "motivo") == {**pl.rebaixar(firme, "motivo"), "nivel": "indicativo"}
    assert pl.rebaixar(firme, "motivo")["texto"] == "indicativo: motivo"
    cedo = pl.sinal(_iv(0.4, 0.3), 20)
    assert pl.rebaixar(cedo, "motivo") is cedo


def test_porcentagem_arredonda_para_cima_no_meio_como_a_pagina():
    assert pl.pct(0.245) == "25%" and pl.pct(0.255) == "26%"
    assert pl.pct(0.0525) == "5,3%" and pl.pct(0.05) == "5%" and pl.pct(0.099) == "9,9%"
    assert pl.pct(0.0004) == "menos de 0,1%" and pl.pct(0) == "0%" and pl.pct(None) == "sem dado"
    assert pl.pontos(0.125) == "13 pontos" and pl.pontos(-0.01) == "1 ponto"
    # A página imita o Python: a mesma regra está no JavaScript.
    pagina = painel.pagina()
    assert "Math.floor(v * f + 0.5 + 1e-9) / f" in pagina and "menos de 0,1%" in pagina


# --------------------------------------------------------------------------- texto da marca


def test_texto_da_marca_neutro_sem_arquivo_e_erro_com_arquivo_ruim(tmp_path: Path):
    neutro = pl.carregar_texto_da_marca(tmp_path / "nao_existe.toml", "Acme")
    assert neutro.neutro and neutro.sujeito == "a marca Acme" and neutro.de == "da marca Acme"
    assert neutro.categoria_plural == "marcas" and neutro.ordinal(3) == "a 3ª"
    repo = pl.carregar_texto_da_marca(PASTA_POOLS_PADRAO / "painel" / "motim.toml", "MOTIM")
    assert repo == MOTIM and repo.sujeito == "a MOTIM" and repo.Sujeito == "A MOTIM"
    masculino = pl.TextoDaMarca("Itaú", "o", False, "banco", "bancos", "o")
    assert (masculino.de, masculino.pronome, masculino.ordinal(2)) == ("do Itaú", "ele", "o 2º")
    ruins = {
        'artigo = "a"\n': "faltam",
        'artigo = "x"\ncategoria = "a"\ncategoria_plural = "b"\nartigo_categoria = "a"\n': "artigo precisa",
        'artigo = "a"\ncategoria = " "\ncategoria_plural = "b"\nartigo_categoria = "a"\n': "texto não vazio",
        'artigo = "a"\ncategoria = "a"\ncategoria_plural = "b"\nartigo_categoria = "a"\nnome = "x"\n': "desconhecidas",
        "artigo = \n": "ilegível",
    }
    for conteudo, trecho in ruins.items():
        (tmp_path / "t.toml").write_text(conteudo, encoding="utf-8")
        with pytest.raises(pl.ErroTextoDaMarca, match=trecho):
            pl.carregar_texto_da_marca(tmp_path / "t.toml", "Acme")


def test_pagina_sem_nome_de_marca_fixo():
    # O nome da marca chega só pelos dados: a página serve para qualquer marca.
    assert not re.search(r"\bMOTIM\b", painel.pagina())


def test_leitura_para_marca_sem_arquivo_de_texto(demo, relogio_modulo):
    dados = painel.montar_dados(demo["pasta"] / "dados", demo["pool"], demo["tipos"], demo["links"],
                                relogio=relogio_modulo)
    assert dados["textos"]["titulo"] == "A marca MOTIM nas respostas das IAs"
    assert dados["textos"]["marca"]["neutro"] is True
    textos = _textos(dados["leitura"])
    assert any("a marca MOTIM" in t for t in textos)
    assert not any("agência" in t for t in textos)


# --------------------------------------------------------------------------- frases da demonstração


def test_toda_leitura_tem_as_sete_secoes_sem_travessao_nem_valor_vazio(demo):
    dados = demo["dados"]
    leitura = dados["leitura"]
    assert set(leitura) == set(pl.JANELAS)
    for janela in pl.JANELAS:
        assert set(leitura[janela]) == set(pl.FILTROS)
        for filtro in pl.FILTROS:
            assert set(leitura[janela][filtro]) == {*dados["motores"], pl.SOMA}
            for rec in leitura[janela][filtro].values():
                assert list(rec["secoes"]) == ["presenca", "evolucao", "perguntas", "concorrentes", "fontes",
                                               "materias", "confianca"]
                for s in rec["secoes"].values():
                    assert s["resposta"].endswith(".") and s["sinal"]["nivel"] in pl.ROTULOS
                assert 1 <= len(rec["comecar"]) <= 3
    sem_pagina = {k: v for k, v in dados["textos"].items() if k != "pagina"}
    textos = _textos(leitura) + _textos(sem_pagina) + _textos(dados["glossario"]) + _textos(dados["limites"])
    proibidos = re.compile(r"—|–|\bnão é\b[^.]*, é\b|NaN|None|undefined|\{|\}")
    ruins = [t for t in textos if proibidos.search(t)]
    # Os moldes de textos.pagina têm marcadores {nome} de propósito (test_marcador_so_onde_a_pagina_e_o_app_trocam, em
    # test_geo_painel.py); o resto da regra vale para eles também.
    sem_chaves = re.compile(r"—|–|\bnão é\b[^.]*, é\b|NaN|None|undefined")
    ruins += [t for t in _textos(dados["textos"]["pagina"]) if sem_chaves.search(t)]
    assert not ruins, ruins[:5]
    # Concordância: nada de "1 respostas", "1 aparições", "faltaram 1".
    assert not [t for t in textos if re.search(r"(?<![\d.,])1 (respostas|aparições|perguntas|rodadas|dias)\b", t)]
    assert not [t for t in textos if re.search(r"[Ff]altaram 1\b", t)]


def test_os_filtros_mudam_as_frases(demo):
    leitura = demo["dados"]["leitura"]
    respostas = {(j, f, m): r["secoes"]["presenca"]["resposta"] + r["secoes"]["concorrentes"]["resposta"]
                 for j, porf in leitura.items() for f, porm in porf.items() for m, r in porm.items()}
    assert len(set(respostas.values())) > len(respostas) // 2
    soma = leitura["4sem"]["sem_marca"]["soma"]["secoes"]["presenca"]
    assert soma["resposta"] == "Falam em 3 de cada 10 respostas."
    assert soma["sinal"]["nivel"] == "firme"


def test_gemini_sem_medida_em_materia_de_pr(demo):
    dados = demo["dados"]
    gemini = dados["leitura"]["4sem"]["todas"]["gemini"]["secoes"]["materias"]
    assert gemini["resposta"] == "Sem medida no Gemini: ele não mostra o endereço das páginas que lê."
    assert gemini["sinal"]["nivel"] == "sem_dado"
    soma = dados["leitura"]["4sem"]["todas"]["soma"]["secoes"]["materias"]
    assert soma["resposta"].startswith("Chega:") and "O Gemini fica fora desta conta" in soma["apoio"]
    assert "link_pr" in dados["visao_geral"]["4sem"]["todas"]["gemini"]["sem_medida"]


def test_marca_sem_cadastro_de_links(demo, relogio_modulo):
    dados = painel.montar_dados(demo["pasta"] / "dados", demo["pool"], demo["tipos"], (), relogio=relogio_modulo,
                                texto=MOTIM)
    s = dados["leitura"]["4sem"]["sem_marca"]["soma"]["secoes"]["materias"]
    assert s["resposta"] == "Sem cadastro de matérias: ainda não dá para medir."
    assert s["sinal"]["nivel"] == "sem_dado" and "cadastro da MOTIM" in s["apoio"]
    assert not any(c["ancora"] == "materias" and "cadastr" not in c["texto"]
                   for c in dados["leitura"]["4sem"]["sem_marca"]["soma"]["comecar"])


def test_uma_rodada_so(tmp_path: Path, demo, relogio_modulo):
    origem = demo["pasta"] / "dados" / "rodadas" / f"{demo['dados']['dias'][-1]}.jsonl"
    (tmp_path / "rodadas").mkdir()
    (tmp_path / "rodadas" / origem.name).write_bytes(origem.read_bytes())
    dados = painel.montar_dados(tmp_path, demo["pool"], demo["tipos"], demo["links"], relogio=relogio_modulo,
                                texto=MOTIM)
    for janela in pl.JANELAS:
        rec = dados["leitura"][janela]["sem_marca"]["soma"]["secoes"]
        assert rec["evolucao"]["sinal"]["nivel"] == "sem_dado"
        assert rec["presenca"]["sinal"]["nivel"] in ("cedo", "sem_dado")
        assert rec["perguntas"]["sinal"]["nivel"] == "cedo"
    assert dados["leitura"]["ultima"]["todas"]["soma"]["secoes"]["evolucao"]["resposta"] == \
        "Ainda não dá para dizer: falta outra rodada para comparar."
    assert dados["leitura"]["tudo"]["todas"]["soma"]["secoes"]["evolucao"]["resposta"] == \
        "Com todo o período escolhido, não há período anterior para comparar."
    assert dados["leitura"]["4sem"]["todas"]["soma"]["secoes"]["evolucao"]["resposta"].startswith(
        "Ainda não dá para dizer: as 4 semanas anteriores")
    confianca = dados["leitura"]["ultima"]["todas"]["soma"]["secoes"]["confianca"]
    # Leitura real de 16/12: "Dá." ao lado do selo "cedo para dizer". Com poucas rodadas, a frase segue o selo.
    assert confianca["resposta"].startswith("Ainda é cedo: 1 rodada no período. ")
    assert "Dá" not in confianca["resposta"] and confianca["sinal"]["nivel"] == "cedo"


def _coleta(esperadas: int, faltas: int, rodadas: int, sem_rodada: int = 0) -> dict:
    return {"esperadas": esperadas, "recebidas": esperadas - faltas, "faltas": faltas, "rodadas": rodadas,
            "sem_rodada": ["x"] * sem_rodada, "trocas": [], "recusadas": 0, "cortadas": 0, "custo": 0.0}


@pytest.mark.parametrize(("coleta", "resposta", "nivel"), [
    (_coleta(100, 0, 1), "Ainda é cedo: 1 rodada no período. A coleta veio completa, 100 de 100 respostas.", "cedo"),
    (_coleta(400, 1, 4), "Ainda é cedo: 4 rodadas no período. Na coleta, faltou 1 de 400 respostas.", "cedo"),
    (_coleta(200, 3, 2, sem_rodada=1),
     "Ainda é cedo: 2 rodadas no período. Na coleta, faltaram 3 de 200 respostas e 1 dia útil ficou sem coleta.",
     "cedo"),
    (_coleta(500, 0, 5), "Dá. Nenhuma resposta faltou em 5 dias de coleta.", "indicativo"),
    (_coleta(1000, 0, 10), "Dá. Nenhuma resposta faltou em 10 dias de coleta.", "firme"),
])
def test_confianca_segue_o_selo(demo, coleta, resposta, nivel):
    s = pl.frase_confianca(demo["dados"], pl.Recorte("4sem", "todas", "soma"), MOTIM, coleta)
    assert s["resposta"] == resposta and s["sinal"]["nivel"] == nivel
    # "Dá" só ao lado de selo que não é "cedo para dizer".
    assert not (s["resposta"].startswith("Dá") and s["sinal"]["nivel"] == "cedo")


@pytest.mark.parametrize(("lidas", "citadas", "inicio"), [
    (1, 0, "Só como leitura: 1 das {n} matérias foi lida e nenhuma citada."),
    (2, 0, "Só como leitura: 2 das {n} matérias foram lidas e nenhuma citada."),
    (1, 1, "Chega: 1 das {n} matérias foi lida, 1 citada."),
    (3, 2, "Chega: 3 das {n} matérias foram lidas, 2 citadas."),
])
def test_materias_concordancia(demo, lidas, citadas, inicio):
    # Leitura real de 16/12: "1 das 650 matérias foram lidas".
    d = copy.deepcopy(demo["dados"])
    rec = d["materias"]["recortes"]["4sem"]["todas"]["soma"]
    rec.update({"lidas": lidas, "citadas": citadas})
    s = pl.frase_materias(d, pl.Recorte("4sem", "todas", "soma"), MOTIM)
    assert s["resposta"] == inicio.format(n=pl.num(len(d["materias"]["cadastro"])))


@pytest.mark.parametrize(("lidas", "citadas", "resposta"), [
    (1, 1, "Chega: a única matéria do cadastro foi lida e citada."),
    (1, 0, "Só como leitura: a única matéria do cadastro foi lida e não foi citada."),
    (0, 0, "Ainda não: a única matéria do cadastro não apareceu entre as fontes."),
])
def test_materias_cadastro_de_uma_so(demo, lidas, citadas, resposta):
    # Achado B da revisão da #64: "1 das 1 matérias".
    d = copy.deepcopy(demo["dados"])
    d["materias"]["cadastro"] = d["materias"]["cadastro"][:1]
    d["materias"]["recortes"]["4sem"]["todas"]["soma"].update({"lidas": lidas, "citadas": citadas,
                                                               "usos": [[0, 1, 1, ["claude"], 0]] if citadas else []})
    assert pl.frase_materias(d, pl.Recorte("4sem", "todas", "soma"), MOTIM)["resposta"] == resposta


# --------------------------------------------------------------------------- casos montados à mão


def _recorte_de(dados: dict, motor: str = "claude", janela: str = "4sem", filtro: str = "todas") -> pl.Recorte:
    return pl.Recorte(janela, filtro, motor)


def _com_comparacao(dados: dict, motor: str, est: float, meia: float, antes: float, agora: float,
                    significativa: bool) -> dict:
    d = copy.deepcopy(dados)
    item = d["visao_geral"]["4sem"]["todas"][motor]
    item["comparacao"] = {"mencionada": {"est": est, "baixo": est - meia, "alto": est + meia, "n": 22,
                                         "significativa": significativa,
                                         "anterior": {"dias": "x a y", "taxa": antes, "rodadas": 20}}}
    item["metricas"]["mencionada"] = {**item["metricas"]["mencionada"], "est": agora}
    return d


def test_queda_subida_e_oscilacao(demo):
    dados = demo["dados"]
    caiu = pl.frase_evolucao(_com_comparacao(dados, "claude", -0.10, 0.04, 0.30, 0.20, True),
                             _recorte_de(dados), MOTIM)
    assert caiu["resposta"] == "Não, caiu: de 30% para 20%." and caiu["sinal"]["nivel"] == "firme"
    indicativo = pl.frase_evolucao(_com_comparacao(dados, "claude", -0.10, 0.09, 0.30, 0.20, True),
                                   _recorte_de(dados), MOTIM)
    assert indicativo["resposta"] == "Não, caiu: de 30% para 20%." and indicativo["sinal"]["nivel"] == "indicativo"
    # Queda clara, mas com a faixa larga demais: a frase não afirma.
    cedo = pl.frase_evolucao(_com_comparacao(dados, "claude", -0.20, 0.17, 0.40, 0.20, True),
                             _recorte_de(dados), MOTIM)
    assert cedo["resposta"] == "Parece que caiu, mas ainda é cedo: de 40% para 20%." and cedo["sinal"]["nivel"] == "cedo"
    subiu = pl.frase_evolucao(_com_comparacao(dados, "claude", 0.03, 0.02, 0.20, 0.23, True),
                              _recorte_de(dados), MOTIM)
    assert subiu["resposta"] == "Sim, devagar: de 20% para 23%."
    parado = pl.frase_evolucao(_com_comparacao(dados, "claude", 0.01, 0.03, 0.20, 0.21, False),
                               _recorte_de(dados), MOTIM)
    assert parado["resposta"] == "Está estável: de 20% para 21%, dentro da oscilação normal."
    largo = pl.frase_evolucao(_com_comparacao(dados, "claude", 0.01, 0.12, 0.20, 0.21, False),
                              _recorte_de(dados), MOTIM)
    assert largo["resposta"].startswith("Ainda não dá para dizer") and largo["sinal"]["nivel"] == "cedo"


def test_faixas_que_se_cruzam_rebaixam_o_ranking(demo):
    dados = copy.deepcopy(demo["dados"])
    bloco = dados["concorrentes"]["4sem"]["todas"]["claude"]
    for i, m in enumerate(bloco["marcas"]):
        m["aparicoes"] = 100 - i * 10 if m["papel"] != "marca" else 75
        m["fatia_de_mencoes"] = {"est": 0.1, "baixo": 0.08, "alto": 0.12} if m["papel"] != "marca" else \
            {"est": 0.11, "baixo": 0.10, "alto": 0.12}
    bloco["respostas"] = 400
    f = pl.frase_concorrentes(dados, _recorte_de(dados), MOTIM)
    assert f["sinal"]["nivel"] in ("indicativo", "cedo")
    assert "se cruza com a de" in f["sinal"]["texto"] or f["sinal"]["nivel"] == "cedo"
    assert re.match(r"^[^.]+\. A MOTIM é a \dª entre \d+ agências\.$", f["resposta"])
    assert pl.faixas_se_cruzam({"baixo": 0.1, "alto": 0.2}, {"baixo": 0.2, "alto": 0.3})
    assert not pl.faixas_se_cruzam({"baixo": 0.1, "alto": 0.19}, {"baixo": 0.2, "alto": 0.3})


def test_sem_dado_no_recorte(demo):
    dados = copy.deepcopy(demo["dados"])
    item = dados["visao_geral"]["4sem"]["todas"]["claude"]
    item["metricas"]["mencionada"] = {"est": None, "baixo": None, "alto": None, "n": 0, "x": 0}
    item["recusadas"] = 0
    f = pl.frase_presenca(dados, _recorte_de(dados), MOTIM)
    assert f["resposta"] == "Sem dado: nenhuma resposta válida neste recorte." and f["sinal"]["nivel"] == "sem_dado"
    bloco = dados["concorrentes"]["4sem"]["todas"]["claude"]
    bloco["respostas"] = 0
    assert pl.frase_concorrentes(dados, _recorte_de(dados), MOTIM)["resposta"].startswith("Sem dado")
    mix = dados["fontes"]["mix"]["4sem"]["todas"]["claude"]
    mix["total"] = [0, 0]
    assert pl.frase_fontes(dados, _recorte_de(dados), MOTIM)["resposta"].startswith("Sem dado")
    for p in dados["perguntas"]:
        p["por_janela"]["4sem"]["claude"] = {**p["por_janela"]["4sem"]["claude"], "n": 0, "x": 0}
    grupos = pl.classificar_perguntas(dados, _recorte_de(dados))
    assert not grupos["aparece"] and grupos["sem_resposta"]
    assert pl.frase_perguntas(dados, _recorte_de(dados), MOTIM, grupos)["resposta"].startswith("Sem dado")


def test_a_pagina_leva_a_leitura_e_a_regra(demo):
    html = painel.montar_html(demo["dados"])
    dados = json.loads(re.search(r'<script type="application/json" id="dados">(.*?)</script>', html, re.S).group(1))
    assert dados["textos"]["regra_sinal"] == {"firme_margem": 0.08, "firme_rodadas": 10, "indicativo_margem": 0.15,
                                              "indicativo_rodadas": 5}
    assert "<title>A MOTIM nas respostas das IAs</title>" in html
    for secao in ("presenca", "evolucao", "perguntas", "concorrentes", "fontes", "materias", "confianca"):
        assert f'"{secao}"' in html
    glossario = {g["termo"]: g for g in dados["glossario"]}
    assert "8 pontos" in glossario["Força do sinal"]["conta"] and glossario["Presença no texto"]["definicao"]
