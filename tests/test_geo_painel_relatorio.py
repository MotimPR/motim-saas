"""O bloco ``relatorio`` do painel (MOT-429): só o que pode ir ao cliente no PDF, no recorte fixo."""

from __future__ import annotations

import copy
import json
import re

import geo_demo
import pytest

from motim_crawler.geo import painel, painel_relatorio
from motim_crawler.geo.painel_leitura import TextoDaMarca
from motim_crawler.geo.pool import carregar_pool

SENTINELA = "SENTINELA-NAO-PODE-SAIR"
CUSTO_SENTINELA = 98765.4321
J, F = painel_relatorio.JANELA, painel_relatorio.FILTRO


@pytest.fixture(scope="module")
def demo(tmp_path_factory):
    from conftest import MOMENTO
    from motim_crawler.relogio import relogio_fixo

    pasta = tmp_path_factory.mktemp("demo_relatorio")
    geo_demo.gerar(pasta)
    pool = carregar_pool(pasta / "pools" / "motim.toml")
    tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
    dados = painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio_fixo(MOMENTO),
                                aviso="Aviso interno da demonstração.")
    return {"dados": dados, "texto": TextoDaMarca(pool.marca.nome)}


@pytest.fixture(scope="module")
def inicio(tmp_path_factory):
    """O painel do começo da coleta: só as 10 últimas rodadas, sem as 4 semanas anteriores para comparar."""
    from conftest import MOMENTO
    from motim_crawler.relogio import relogio_fixo

    pasta = tmp_path_factory.mktemp("inicio_relatorio")
    geo_demo.gerar(pasta)
    rodadas = sorted((pasta / "dados" / "rodadas").glob("*.jsonl"))
    for arquivo in rodadas[:-10]:
        arquivo.unlink()
    pool = carregar_pool(pasta / "pools" / "motim.toml")
    tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
    dados = painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio_fixo(MOMENTO))
    return {"dados": dados, "texto": TextoDaMarca(pool.marca.nome)}


# Palavra que manda o leitor para uma parte da tela (revisão da PR 2). "Os gráficos da evolução" e "marcada nos
# gráficos" ficam: o relatório tem os gráficos da evolução, com a troca de modelo marcada.
TELA = re.compile(r"\b(veja|confira|clique|abaixo|acima|aqui|ao lado|passe o mouse|escolha)\b", re.IGNORECASE)


def _sem_marca_nenhuma(dados: dict) -> dict:
    """O recorte em que nenhuma marca da lista aparece: a frase da leitura manda ver a seção de fontes."""
    dados = copy.deepcopy(dados)
    for m in dados["concorrentes"][J][F]["soma"]["marcas"]:
        m["aparicoes"] = 0
    return dados


def _textos(valor) -> list[str]:
    if isinstance(valor, str):
        return [valor]
    if isinstance(valor, dict):
        return [t for v in valor.values() for t in _textos(v)]
    if isinstance(valor, list):
        return [t for v in valor for t in _textos(v)]
    return []


def _marcar(valor):
    """Troca todo texto de ``valor`` pela sentinela, mantendo a forma."""
    if isinstance(valor, str):
        return f"{SENTINELA} {valor}"
    if isinstance(valor, dict):
        return {k: _marcar(v) for k, v in valor.items()}
    if isinstance(valor, list):
        return [_marcar(v) for v in valor]
    return valor


def test_o_painel_leva_o_bloco_e_a_versao_5(demo):
    dados = demo["dados"]
    assert dados["versao"] == painel.VERSAO_DADOS == 5
    assert dados["relatorio"]["versao"] == painel_relatorio.VERSAO_RELATORIO


def test_o_bloco_tem_so_as_chaves_da_lista(demo):
    """Lista do que entra: chave nova no bloco pede mudar este teste, de propósito."""
    rel = demo["dados"]["relatorio"]
    assert set(rel) == {"versao", "recorte", "marca", "motores", "dias", "presenca", "evolucao", "concorrentes",
                        "materias", "confianca", "textos"}
    assert rel["recorte"] == {"janela": "4sem", "filtro": "sem_marca"}
    assert set(rel["textos"]) == {"titulo", "marca", "periodo", "rodada", "recorte", "metodo", "por_que_o_recorte",
                                  "incerteza", "ias", "metricas", "secoes", "limites", "glossario", "rotulos",
                                  "rodape"}
    assert tuple(rel["textos"]["secoes"]) == painel_relatorio.SECOES
    assert set(rel["confianca"]) == {"esperadas", "recebidas", "faltas", "rodadas"}
    for bloco in rel["presenca"].values():
        assert set(bloco) == {"respostas", "recusadas", "sem_medida", "metricas", "comparacao"}


def test_os_numeros_sao_os_do_painel_no_mesmo_recorte(demo):
    dados = demo["dados"]
    rel = dados["relatorio"]
    assert rel["dias"] == dados["janelas"][J]["dias"]
    for motor in [*dados["motores"], "soma"]:
        vg = dados["visao_geral"][J][F][motor]
        assert rel["presenca"][motor]["respostas"] == vg["respostas"]
        for m, iv in rel["presenca"][motor]["metricas"].items():
            assert iv == {k: vg["metricas"][m][k] for k in ("est", "baixo", "alto", "x", "n")}
        for m, c in rel["presenca"][motor]["comparacao"].items():
            assert (c["est"], c["direcao"]) == (vg["comparacao"][m]["est"], vg["comparacao"][m]["direcao"])
        bloco = dados["concorrentes"][J][F][motor]
        fatias = {m["nome"]: m["fatia_de_mencoes"]["est"] for m in bloco["marcas"]}
        assert {m["nome"]: m["fatia_de_mencoes"]["est"] for m in rel["concorrentes"][motor]["marcas"]} == fatias
        lido = dados["leitura"][J][F][motor]["secoes"]
        if motor == "soma":
            for secao in painel_relatorio.SECOES:
                assert rel["textos"]["secoes"][secao]["resposta"] == lido[secao]["resposta"]
        else:
            assert rel["textos"]["secoes"]["presenca"]["por_ia"][motor]["resposta"] == lido["presenca"]["resposta"]


def test_a_evolucao_cobre_o_periodo_e_o_anterior(demo):
    dados = demo["dados"]
    janela = dados["janelas"][J]
    for motor, pontos in dados["relatorio"]["evolucao"]["ias"].items():
        dias = [p["dia"] for p in pontos]
        assert set(dias) <= set(janela["dias"]) | set(janela["anteriores"])
        assert dias[-1] == janela["dias"][-1] and dias == sorted(dias)
    # A demonstração troca o modelo do ChatGPT no começo do período: o gráfico do relatório marca o dia.
    trocas = dados["relatorio"]["evolucao"]["trocas_de_modelo"]
    esperado = [e["dia"] for e in dados["eventos"]["por_motor"]["chatgpt"] if e["tipo"] == "modelo"]
    assert trocas["chatgpt"] == esperado and esperado


def test_as_materias_sao_so_as_lidas_e_os_indices_batem(demo):
    rel = demo["dados"]["relatorio"]["materias"]
    for bloco in rel["por_ia"].values():
        for uso in bloco.get("usos", []):
            assert 0 <= uso["materia"] < len(rel["lista"])
    for item in rel["lista"]:
        assert set(item) == set(painel_relatorio.CAMPOS_DA_MATERIA)
    assert rel["por_ia"]["gemini"] == {"sem_medida": True}


def test_nada_fora_da_lista_chega_ao_relatorio(demo):
    """Frases-sentinela em tudo o que não pode sair: nenhuma aparece no bloco."""
    dados = copy.deepcopy(demo["dados"])
    for chave in ("perguntas", "mapa", "fontes", "saude", "parametros", "aviso", "concorrentes_semanas",
                  "tipos_de_fonte", "eventos"):
        dados[chave] = _marcar(dados[chave])
    dados["marca"]["dominios"] = _marcar(dados["marca"]["dominios"])
    dados["materias"]["sem_url"] = _marcar(dados["materias"]["sem_url"])
    for item in dados["materias"]["cadastro"]:
        item["tempo"] = _marcar(item["tempo"])
    dados["textos"]["pagina"]["materias"] = _marcar(dados["textos"]["pagina"]["materias"])
    for por_filtro in dados["leitura"].values():
        for por_motor in por_filtro.values():
            for lido in por_motor.values():
                lido["coleta"]["custo_usd"] = CUSTO_SENTINELA
                lido["coleta"]["itens"] = _marcar(lido["coleta"]["itens"])
                lido["comecar"] = _marcar(lido["comecar"])
                for secao in ("perguntas", "fontes"):
                    lido["secoes"][secao] = _marcar(lido["secoes"][secao])
                for secao in ("materias", "confianca"):
                    lido["secoes"][secao]["apoio"] = _marcar(lido["secoes"][secao]["apoio"])
    # Uma marca que não está no pool (outro cliente monitorado, por exemplo) e um papel desconhecido.
    for bloco in dados["concorrentes"][J][F].values():
        intruso = copy.deepcopy(bloco["marcas"][0])
        bloco["marcas"].append({**intruso, "nome": f"{SENTINELA} Outra Marca", "papel": "concorrente"})
        bloco["marcas"].append({**intruso, "nome": dados["marca"]["concorrentes"][0], "papel": SENTINELA})
    texto = json.dumps(painel_relatorio.montar_relatorio(dados, demo["texto"]), ensure_ascii=False)
    assert SENTINELA not in texto
    assert str(CUSTO_SENTINELA) not in texto and "custo" not in texto and "token" not in texto


def test_o_relatorio_sem_o_bloco_de_controle_tem_as_sentinelas(demo):
    """Controle do teste anterior: as sentinelas estão mesmo no painel, então o teste acima prova algo."""
    dados = copy.deepcopy(demo["dados"])
    dados["perguntas"] = _marcar(dados["perguntas"])
    assert SENTINELA in json.dumps(dados["perguntas"], ensure_ascii=False)
    assert "custo_usd" in json.dumps(dados["leitura"][J][F]["soma"]["coleta"])


def test_texto_pronto_sem_marcador_nem_caminho(demo):
    textos = copy.deepcopy(demo["dados"]["relatorio"]["textos"])
    moldes = textos["rotulos"].pop("moldes")
    assert {k: sorted(re.findall(r"\{([a-z_]+)\}", v)) for k, v in moldes.items()} == {
        "faixa": ["alto", "baixo"], "oscilacao": ["mudanca"]}
    for frase in _textos(textos):
        assert "{" not in frase and "}" not in frase, frase
        assert "config/" not in frase and ".toml" not in frase, frase
        assert "abaixo" not in frase.lower() and "clique" not in frase.lower(), frase
        assert "—" not in frase, frase


def test_textos_levam_a_marca_e_o_periodo(demo):
    dados = demo["dados"]
    t = dados["relatorio"]["textos"]
    dias = dados["janelas"][J]["dias"]
    assert t["marca"] == "MOTIM"
    assert f"{dias[0][8:10]}/{dias[0][5:7]}/{dias[0][:4]}" in t["periodo"]
    assert "não citam a marca MOTIM" in t["recorte"]
    outra = painel_relatorio.textos_do_relatorio(dados, TextoDaMarca("Marca Exemplo"))
    assert outra["marca"] == "MOTIM + Marca Exemplo"


def test_sem_materia_cadastrada_a_frase_nao_mostra_caminho(demo):
    dados = copy.deepcopy(demo["dados"])
    dados["links_cadastrados"] = 0
    dados["materias"] = {"cadastro": [], "recortes": {}, "sem_url": []}
    rel = painel_relatorio.montar_relatorio(dados, demo["texto"])
    assert rel["materias"] == {"cadastradas": 0, "lista": [], "por_ia": {}}
    assert rel["textos"]["secoes"]["materias"]["resposta"] == (
        "A marca MOTIM ainda não tem matérias de PR cadastradas para medir.")


def test_o_bloco_e_pequeno_perto_do_painel(demo):
    dados = demo["dados"]
    rel = len(json.dumps(dados["relatorio"], ensure_ascii=False))
    assert rel < 150_000 and rel < len(json.dumps(dados, ensure_ascii=False)) / 8


def test_nome_fora_do_pool_nao_chega_nem_pela_frase(demo):
    """Revisão da PR 2: uma marca fora do pool injetada ANTES da leitura vai para a frase da leitura do painel. O
    relatório escreve a frase da seção 4 de novo sobre o bloco filtrado, então ela não sai nem na tabela nem no texto."""
    from motim_crawler.geo.painel_leitura import montar_leitura

    dados = copy.deepcopy(demo["dados"])
    for bloco in dados["concorrentes"][J][F].values():
        bloco["marcas"].insert(0, {**copy.deepcopy(bloco["marcas"][0]), "nome": "INTRUSA", "papel": "concorrente",
                                   "aparicoes": 10 ** 6})
    dados["leitura"] = montar_leitura(dados, demo["texto"])
    assert "INTRUSA" in dados["leitura"][J][F]["soma"]["secoes"]["concorrentes"]["resposta"]  # controle
    rel = painel_relatorio.montar_relatorio(dados, demo["texto"])
    assert "INTRUSA" not in json.dumps(rel, ensure_ascii=False)
    tabela = [m["nome"] for m in sorted(rel["concorrentes"]["soma"]["marcas"], key=lambda m: -m["aparicoes"])]
    assert rel["textos"]["secoes"]["concorrentes"]["resposta"].startswith(tabela[0])


def test_ninguem_aparece_sem_mandar_ver_fontes(demo):
    dados = _sem_marca_nenhuma(demo["dados"])
    secao = painel_relatorio.montar_relatorio(dados, demo["texto"])["textos"]["secoes"]["concorrentes"]
    assert secao["resposta"].startswith("Ninguém")
    assert "Fontes" not in secao["apoio"] and secao["apoio"].startswith("A IA responde sem citar")


@pytest.mark.parametrize("cenario", ["completo", "inicio", "sem_marca_nenhuma"])
def test_nenhuma_frase_manda_para_a_tela(cenario, demo, inicio):
    """O texto do relatório roda nos casos em que a leitura escreve para a tela: o começo da coleta (sem 4 semanas
    anteriores) e o recorte sem marca nenhuma, além do painel completo."""
    base = inicio if cenario == "inicio" else demo
    dados = _sem_marca_nenhuma(base["dados"]) if cenario == "sem_marca_nenhuma" else base["dados"]
    textos = painel_relatorio.montar_relatorio(dados, base["texto"])["textos"]
    if cenario == "inicio":
        assert textos["secoes"]["evolucao"]["resposta"].startswith("Ainda não dá para dizer")  # o caso existe
    achados = [frase for frase in _textos(textos) if TELA.search(frase)]
    assert achados == []
