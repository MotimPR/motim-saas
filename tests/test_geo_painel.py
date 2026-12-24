"""O painel do monitor de GEO: os números da tela, a página e o comando ``painel``."""

from __future__ import annotations

import io
import json
import re
from pathlib import Path

import geo_demo
import geo_falso as falso
import pytest

from motim_crawler.geo import leitura, painel, painel_leitura
from motim_crawler.geo.__main__ import SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, main
from motim_crawler.geo.config import PASTA_POOLS_PADRAO
from motim_crawler.geo.pool import carregar_pool, carregar_pools

PAGINA = painel.pagina()
AVISO = "Dados de demonstração, gerados por sorteio. Não são resultado real."


@pytest.fixture(scope="module")
def demo(tmp_path_factory, relogio_modulo):
    pasta = tmp_path_factory.mktemp("demo")
    geo_demo.gerar(pasta)
    pool = carregar_pool(pasta / "pools" / "motim.toml")
    tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
    dados = painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio_modulo, aviso=AVISO)
    return {"pasta": pasta, "pool": pool, "dados": dados, "html": painel.montar_html(dados)}


@pytest.fixture(scope="module")
def relogio_modulo():
    from conftest import MOMENTO
    from motim_crawler.relogio import relogio_fixo

    return relogio_fixo(MOMENTO)


def _dados_da_pagina(html: str) -> dict:
    return json.loads(re.search(r'<script type="application/json" id="dados">(.*?)</script>', html, re.S).group(1))


def test_a_ultima_rodada_do_painel_bate_com_o_resumo(demo):
    dados, pool, pasta = demo["dados"], demo["pool"], demo["pasta"]
    ultima = dados["dias"][-1]
    celulas, _, _ = leitura.celulas_da_rodada(pasta / "dados", ultima, {"motim": pool})
    for motor in dados["motores"]:
        p = leitura.placar(c for c in celulas if c.linha["motor"] == motor)
        item = dados["visao_geral"]["ultima"]["todas"][motor]
        assert item["respostas"] == p.respostas and item["recusadas"] == p.recusadas
        metricas = item["metricas"]
        assert (metricas["mencionada"]["x"], metricas["nas_fontes"]["x"], metricas["citada"]["x"]) == (
            p.mencionada, p.nas_fontes, p.citada)
        assert metricas["mencionada"]["n"] == p.respostas and metricas["mencionada"]["metodo"] == "wilson"
    saida = io.StringIO()
    assert main(["resumo", "--dados", str(pasta / "dados"), "--pools", str(pasta / "pools")], saida=saida) == SAIDA_OK
    chatgpt = dados["visao_geral"]["ultima"]["todas"]["chatgpt"]["metricas"]["mencionada"]
    assert f"chatgpt: respostas {chatgpt['n']}; marca no texto {chatgpt['x']}/{chatgpt['n']}" in saida.getvalue()


def test_serie_janelas_e_eventos(demo):
    dados = demo["dados"]
    assert len(dados["dias"]) == 40 and all(len(d) == 10 for d in dados["dias"])
    assert dados["cobertura"]["rodadas"] == 40
    saude = dados["saude"]
    # A rodada de teste fica fora da série e aparece na saúde.
    assert saude["rodadas_de_teste"] == [f"{dados['dias'][-1]}-b"]
    assert len(saude["dias_sem_rodada"]) == 1 and saude["ilegiveis"] == 1
    parcial = next(r for r in saude["rodadas"] if r["rodada"] == dados["dias"][geo_demo.DIA_PARCIAL])
    chatgpt = next(m for m in parcial["motores"] if m["motor"] == "chatgpt")
    assert chatgpt["esperadas"] == 25 and chatgpt["recebidas"] <= 10 and chatgpt["sem_resposta"] >= 15
    # Mais de um dia: bootstrap; um dia: Wilson.
    assert dados["visao_geral"]["4sem"]["todas"]["claude"]["metricas"]["mencionada"]["metodo"] == "bootstrap"
    eventos = dados["eventos"]
    assert [e["dia"] for e in eventos["por_motor"]["chatgpt"]] == [dados["dias"][geo_demo.DIA_TROCA_MODELO]]
    assert eventos["por_motor"]["claude"] == [] and [e["tipo"] for e in eventos["gerais"]] == ["config_versao"]
    comp = dados["visao_geral"]["4sem"]["sem_marca"]["chatgpt"]["comparacao"]
    assert "aviso_modelo" in comp
    for metrica in ("mencionada", "nas_fontes", "citada"):
        c = comp[metrica]
        assert c["significativa"] == (c["baixo"] > 0 or c["alto"] < 0) and c["n"] == 22
    assert "insuficiente" in dados["visao_geral"]["tudo"]["todas"]["claude"]["comparacao"]


def _demo_com_versoes_do_pool(pasta: Path, relogio, versoes: dict[int, str], campo: str = "pool_versao") -> dict:
    """A demonstração com ``campo`` (``pool_versao`` ou ``config_versao``) regravado por dia (índice do dia na série ->
    versão gravada)."""
    geo_demo.gerar(pasta)
    pool = carregar_pool(pasta / "pools" / "motim.toml")
    dias = sorted(p.stem for p in (pasta / "dados" / "rodadas").glob("????-??-??.jsonl"))
    for indice, versao in versoes.items():
        arquivo = pasta / "dados" / "rodadas" / f"{dias[indice]}.jsonl"
        linhas = []
        for bruta in arquivo.read_text(encoding="utf-8").splitlines():
            try:
                linha = json.loads(bruta)
            except json.JSONDecodeError:
                linhas.append(bruta)
                continue
            if isinstance(linha, dict) and campo in linha:
                linha[campo] = versao
            linhas.append(json.dumps(linha, ensure_ascii=False))
        arquivo.write_text("\n".join(linhas) + "\n", encoding="utf-8", newline="\n")
    tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
    return painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio, aviso=AVISO)


def test_versao_do_arquivo_gravada_antes_do_mot423_nao_vira_troca_de_perguntas(tmp_path, relogio_modulo):
    # As rodadas gravadas com o hash do arquivo inteiro (as duas versões do motim.toml) seguidas das gravadas com a
    # versão das perguntas: as perguntas são as mesmas, então não há evento de pool nem "a comparação recomeça" por ele.
    from motim_crawler.geo.pool import VERSOES_DO_ARQUIVO

    antigas = list(VERSOES_DO_ARQUIVO)
    versoes = {i: antigas[0] for i in range(10)} | {i: antigas[1] for i in range(10, 20)}
    dados = _demo_com_versoes_do_pool(tmp_path, relogio_modulo, versoes)
    assert dados["marca"]["pool_versao"] == VERSOES_DO_ARQUIVO[antigas[0]]
    assert [e["tipo"] for e in dados["eventos"]["gerais"]] == ["config_versao"]
    assert "pool de perguntas" not in json.dumps(dados, ensure_ascii=False)


def test_troca_de_perguntas_de_verdade_continua_recomecando_a_comparacao(tmp_path, relogio_modulo):
    dados = _demo_com_versoes_do_pool(tmp_path, relogio_modulo, {i: "aaaaaaaaaaaa" for i in range(30)})
    gerais = dados["eventos"]["gerais"]
    pool = [e for e in gerais if e["tipo"] == "pool_versao"]
    assert [e["dia"] for e in pool] == [dados["dias"][30]]
    assert pool[0]["texto"] == f"pool de perguntas: aaaaaaaaaaaa para {dados['marca']['pool_versao']}"
    # A frase da leitura sai do mesmo evento, na janela que o contém.
    assert any("pool de perguntas: aaaaaaaaaaaa" in f and "podem não ser comparáveis" in f for f in _textos(dados))


def _todos_os_dias(versao_ate: str, ate: int, versao_depois: str, total: int = 40) -> dict[int, str]:
    return {i: versao_ate if i < ate else versao_depois for i in range(total)}


@pytest.mark.parametrize(("antiga", "nova"), [
    ("123259360a33", "5c89f61f4a5e"),  # a versão de 16/12 e a mesma configuração pela regra nova
    ("b8cf21da249a", "679be4008f3c"),
    ("099db70f68cb", "679be4008f3c"),  # só o modelo do Gemini desligado mudou entre as duas
])
def test_versao_da_configuracao_do_tempo_do_arquivo_nao_vira_evento(tmp_path, relogio_modulo, antiga, nova):
    # As rodadas gravadas com o hash do arquivo inteiro seguidas das gravadas com a regra do MOT-432, para a mesma
    # configuração: nenhum evento de configuração e nenhum aviso de mudança na leitura.
    dados = _demo_com_versoes_do_pool(tmp_path, relogio_modulo, _todos_os_dias(antiga, 20, nova), "config_versao")
    assert dados["eventos"]["gerais"] == []
    assert not any("configuração:" in f for f in _textos(dados))


def test_mudanca_de_configuracao_de_verdade_continua_virando_evento(tmp_path, relogio_modulo):
    # 123259360a33 (o tempo do arquivo) é a mesma configuração que 5c89f61f4a5e; a troca real é para 8a49234aa921.
    versoes = {i: "123259360a33" for i in range(10)} | {i: "5c89f61f4a5e" for i in range(10, 25)} | \
              {i: "8a49234aa921" for i in range(25, 40)}
    dados = _demo_com_versoes_do_pool(tmp_path, relogio_modulo, versoes, "config_versao")
    gerais = dados["eventos"]["gerais"]
    assert [(e["tipo"], e["dia"]) for e in gerais] == [("config_versao", dados["dias"][25])]
    assert gerais[0]["texto"] == "configuração: 5c89f61f4a5e para 8a49234aa921"
    frases = [f for f in _textos(dados) if "configuração: 5c89f61f4a5e" in f]
    # A frase da leitura sai do mesmo evento e diz o que o painel faz: marca o dia e não recomeça nada.
    assert any("podem não ser comparáveis" in f for f in frases) and not any("recomeça" in f for f in frases)


def test_evento_de_configuracao_nao_corta_a_media(demo):
    # O texto do painel diz que só a troca de modelo recomeça a média: o Claude não trocou de modelo, e a média dele
    # segue no dia da troca de configuração da demonstração.
    dados = demo["dados"]
    troca = geo_demo.DIA_TROCA_MODELO
    assert [e["dia"] for e in dados["eventos"]["gerais"]] == [dados["dias"][troca]]
    assert dados["eventos"]["por_motor"]["claude"] == []
    medias = dados["evolucao"]["todas"]["claude"]["medias"]["mencionada"]
    assert all(m is not None for m in medias[troca:troca + 4])
    assert any("Depois de uma troca de modelo, a média recomeça." in f for f in _textos(dados))
    assert not any("A comparação recomeça nessa data" in f and "configuração" in f for f in _textos(dados))


def _textos(valor) -> list[str]:
    if isinstance(valor, str):
        return [valor]
    if isinstance(valor, dict):
        return [t for v in valor.values() for t in _textos(v)]
    if isinstance(valor, list):
        return [t for v in valor for t in _textos(v)]
    return []


def test_media_movel_reinicia_na_troca_de_modelo(demo):
    dados = demo["dados"]
    troca = geo_demo.DIA_TROCA_MODELO
    medias = dados["evolucao"]["todas"]["chatgpt"]["medias"]["mencionada"]
    assert medias[:4] == [None] * 4 and medias[4] is not None
    assert medias[troca:troca + 4] == [None] * 4 and medias[troca + 4] is not None
    pontos = dados["evolucao"]["todas"]["chatgpt"]["pontos"]
    x = sum(p["mencionada"][0] for p in pontos[troca:troca + 5])
    n = sum(p["n"] for p in pontos[troca:troca + 5])
    est_, baixo, alto, mx, mn = medias[troca + 4]
    assert (mx, mn) == (x, n) and est_ == pytest.approx(x / n, abs=1e-4) and baixo <= est_ <= alto


def test_filtro_de_perguntas_com_e_sem_o_nome_da_marca(demo):
    grupos = demo["dados"]["grupos"]
    assert grupos["com_marca"] == ["motim-13", "motim-14", "motim-15"]
    assert len(grupos["sem_marca"]) == 22 and len(grupos["todas"]) == 25
    sem, todas = (demo["dados"]["visao_geral"]["tudo"][f]["claude"]["respostas"] for f in ("sem_marca", "todas"))
    assert 0 < sem < todas


def test_fatias_de_mencoes_e_de_citacoes(demo):
    dados, pool = demo["dados"], demo["pool"]
    bloco = dados["concorrentes"]["4sem"]["sem_marca"]["chatgpt"]
    assert len(bloco["marcas"]) == 1 + len(pool.concorrentes)
    soma = sum(m["aparicoes"] for m in bloco["marcas"])
    assert soma == bloco["aparicoes_total"]
    for m in bloco["marcas"]:
        f = m["fatia_de_mencoes"]
        assert f["x"] == m["aparicoes"] and f["n"] == soma and f["baixo"] <= f["est"] <= f["alto"]
        assert ("insuficiente" in m["posicao"]) == (m["aparicoes"] < 10 or m["aparicoes"] / m["respostas"] <= 0.10)
    linhas = dados["fontes"]["fatias_de_citacoes"]["4sem"]["todas"]["perplexity"]["linhas"]
    # Só quem tem domínio no pool (desde a #64, também Pine PR, NB Press, PiaR Group e Press Works).
    assert [l["nome"] for l in linhas] == [pool.marca.nome] + [c.nome for c in pool.concorrentes if c.dominios]
    assert {"Dialetto", "FSB", "MGAPress", "NB Press"} <= {l["nome"] for l in linhas}
    assert "Ideal Axicom" not in {l["nome"] for l in linhas}  # ainda sem domínio
    assert linhas[0]["fatia_de_citacoes"]["n"] == dados["fontes"]["fatias_de_citacoes"]["4sem"]["todas"]["perplexity"]["citacoes"]
    q = dados["fontes"]["quadrantes"]["tudo"]["todas"]["soma"]
    assert sum(q["tabela"]) == dados["visao_geral"]["tudo"]["todas"]["soma"]["respostas"]


def test_fontes_por_tipo_por_link_e_gemini(demo):
    dados = demo["dados"]
    mix = dados["fontes"]["mix"]["tudo"]["todas"]["gemini"]["tipos"]
    # No Gemini o domínio vem do título: o redirecionador não vira tipo.
    assert mix["site_proprio"][0] > 0 and mix["jornalismo"][0] > 0 and "sem_dominio" not in mix
    assert mix["nao_classificado"][0] > 0
    links = dados["fontes"]["links"]
    assert all("vertexaisearch" not in l["url"] for l in links["linhas"])
    assert all("gemini" not in l["motores"] for l in links["linhas"])
    cadastrados = {l["url"]: l["cadastro"] for l in links["linhas"] if "cadastro" in l}
    assert cadastrados[geo_demo.LINK_ANTIGO]["tempo"] == "já era citado quando a medição começou"
    novo = cadastrados[geo_demo.LINK_NOVO]
    assert novo["dias_ate_citacao"] > 0 and "dias entre a publicação e a primeira citação" in novo["tempo"]
    assert "link_pr" in dados["metricas_evolucao"]
    dominios = {l["dominio"]: l for l in dados["fontes"]["dominios"]["tudo"]["todas"]["linhas"]}
    assert dominios["pt.wikipedia.org"]["tipo"] == "enciclopedia" and "gemini" in dominios["pt.wikipedia.org"]["motores"]


def test_pagina_sem_requisicao_externa_e_sem_o_campo_cru(demo):
    html = demo["html"]
    assert "Content-Security-Policy" in html and "default-src 'none'" in html and "font-src data:" in html
    sem_dados = re.sub(r'<script type="application/json" id="dados">.*?</script>', "", html, flags=re.S)
    assert not re.search(r"""(src|href)\s*=\s*["']?https?:""", sem_dados)
    assert not re.search(r"url\(\s*[\"']?https?:", sem_dados) and "@import" not in sem_dados
    assert "innerHTML" not in PAGINA and "insertAdjacentHTML" not in PAGINA and "document.write" not in PAGINA
    assert '"cru"' not in html
    assert AVISO in _dados_da_pagina(html)["aviso"]


def test_texto_e_url_vindos_da_web_nao_viram_marcacao_nem_link(tmp_path: Path, relogio):
    falso.escrever_pool(tmp_path / "pools")
    pool = carregar_pool(tmp_path / "pools" / "acme.toml")
    perigoso = "Acme </script><script>alert(1)</script> & <b>negrito</b>   fim"
    linha = {"v": 1, "rodada": "2026-11-13", "marca": "acme", "prompt_id": "acme-01", "motor": "claude",
             "modelo": "m", "desfecho": "recebida", "texto": perigoso, "consultas": [], "buscas": 1,
             "fontes": [{"url": "javascript:alert(1)", "titulo": "<img src=x onerror=alert(1)>", "dominio": "",
                         "citada": True},
                        {"url": "https://acme.example/a\"><script>", "titulo": "ok", "dominio": "acme.example",
                         "citada": True}]}
    (tmp_path / "dados" / "rodadas").mkdir(parents=True)
    (tmp_path / "dados" / "rodadas" / "2026-11-13.jsonl").write_text(json.dumps(linha) + "\n", encoding="utf-8")
    tipos = painel.carregar_tipos(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml")
    html = painel.montar_html(painel.montar_dados(tmp_path / "dados", pool, tipos, relogio=relogio))
    # O JSON embutido não fecha o script nem abre tag: <, >, & e U+2028 vão escapados.
    bloco = re.search(r'<script type="application/json" id="dados">(.*?)</script>', html, re.S).group(1)
    assert "<" not in bloco and ">" not in bloco and "&" not in bloco and " " not in bloco
    assert html.count("</script>") == PAGINA.count("</script>")
    assert "alert(1)</script>" not in html and "<img src=x" not in html
    # O dado volta intacto ao ser lido pela página.
    recente = _dados_da_pagina(html)["perguntas"][0]["recentes"]["claude"]
    assert recente["texto"] == perigoso and recente["fontes"][0]["url"] == "javascript:alert(1)"
    # A página só cria link pela função que confere o esquema, e com rel e target.
    js = PAGINA[PAGINA.index('<script>\n(function'):]
    assert js.count("href: u.href") == 1
    criacao = js[js.index("function linkSeguro"):js.index("function pct")]
    assert 'u.protocol !== "http:" && u.protocol !== "https:"' in criacao
    assert 'rel: "noopener noreferrer", target: "_blank"' in criacao
    assert re.findall(r"""el\("a", \{href: (?!u\.href|"#)""", js) == []


def test_titulo_so_de_espacos_vira_sem_titulo(tmp_path: Path, relogio):
    """MOT-462: título da fonte só com espaços sai vazio do bloco, e o app cai para o domínio ou o endereço.

    Antes, o "   " ia cru para as seções 3 e 5 e virava um link invisível; na seção 5 ainda tomava o lugar do título real
    que o mesmo link trazia em outra resposta. O cadastro (seção 6) já recusa título em branco.
    """
    falso.escrever_pool(tmp_path / "pools")
    pool = carregar_pool(tmp_path / "pools" / "acme.toml")
    materia, revista = "https://jornal.example/materia", "https://revista.example/pagina"

    def linha(dia: str, fontes: list[dict]) -> str:
        return json.dumps({"v": 1, "rodada": dia, "marca": "acme", "prompt_id": "acme-01", "motor": "claude",
                           "modelo": "m", "desfecho": "recebida", "texto": "A Acme é uma agência.", "consultas": [],
                           "buscas": 1, "fontes": fontes}) + "\n"

    rodadas = tmp_path / "dados" / "rodadas"
    rodadas.mkdir(parents=True)
    (rodadas / "2026-11-12.jsonl").write_text(linha("2026-11-12", [
        {"url": materia, "titulo": "   ", "dominio": "jornal.example", "citada": True}]), encoding="utf-8")
    (rodadas / "2026-11-13.jsonl").write_text(linha("2026-11-13", [
        {"url": materia, "titulo": "  Matéria de exemplo  ", "dominio": "jornal.example", "citada": True},
        {"url": revista, "titulo": " \t\n ", "dominio": "revista.example", "citada": False}]), encoding="utf-8")
    tipos = painel.carregar_tipos(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml")
    dados = painel.montar_dados(tmp_path / "dados", pool, tipos, relogio=relogio)
    # Seção 3: as fontes de cada resposta.
    fontes = {f["url"]: f["titulo"] for f in dados["perguntas"][0]["recentes"]["claude"]["fontes"]}
    assert fontes == {materia: "Matéria de exemplo", revista: ""}
    # Seção 5: a lista de links. O "   " do dia 12 não toma o lugar do título do dia 13.
    links = {l["url"]: l["titulo"] for l in dados["fontes"]["links"]["linhas"]}
    assert links == {materia: "Matéria de exemplo", revista: ""}
    # A página estática lê o mesmo bloco.
    assert _dados_da_pagina(painel.montar_html(dados))["fontes"]["links"]["linhas"] == dados["fontes"]["links"]["linhas"]


def _hex(texto: str) -> list[str]:
    return re.findall(r"#[0-9a-fA-F]{3,8}\b", texto)


def test_cores_so_dos_tokens_do_design_system_e_das_extensoes_declaradas(demo):
    tokens = (painel.PASTA / "painel_tokens.css").read_text(encoding="utf-8")
    declaradas = dict(re.findall(r"--([a-z0-9-]+):\s*(#[0-9a-fA-F]{6});", tokens))
    assert {"roxo-motim", "rosa-canto", "tinta", "branco", "cinza-legenda", "cinza-claro"} <= set(declaradas)
    assert sorted(_hex(tokens)) == sorted(declaradas.values())  # nenhuma cor solta fora de declaração
    inicio = PAGINA.index("/* Extensões do painel de GEO")
    bloco = PAGINA[inicio:PAGINA.index("}", inicio)]
    extensoes = dict(re.findall(r"--(painel-[a-z0-9-]+):\s*(#[0-9a-fA-F]{6});", bloco))
    assert set(extensoes) == {"painel-faixa-incerteza", "painel-queda"}
    assert sorted(_hex(bloco)) == sorted(extensoes.values())
    fora = PAGINA.replace(bloco, "")
    assert _hex(fora) == [], "cor em hexadecimal fora dos tokens e das extensões declaradas"
    assert "prefers-color-scheme" not in PAGINA and "rgba(" not in PAGINA and "rgb(" not in PAGINA
    # Na página pronta, fora do JSON e das fontes embutidas, só as cores declaradas.
    html = re.sub(r'<script type="application/json" id="dados">.*?</script>', "", demo["html"], flags=re.S)
    html = re.sub(r"data:font/woff2;base64,[A-Za-z0-9+/=]+", "", html)
    assert set(c.lower() for c in _hex(html)) <= set(declaradas.values()) | set(extensoes.values())
    assert html.count("data:font/woff2") == 0 and demo["html"].count("data:font/woff2;base64,") == 3


def test_um_dia_so_mostra_o_dia_e_declara_dados_insuficientes(tmp_path: Path, demo, relogio):
    origem = demo["pasta"] / "dados" / "rodadas" / f"{demo['dados']['dias'][-1]}.jsonl"
    (tmp_path / "rodadas").mkdir()
    (tmp_path / "rodadas" / origem.name).write_bytes(origem.read_bytes())
    tipos = painel.carregar_tipos(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml")
    dados = painel.montar_dados(tmp_path, demo["pool"], tipos, relogio=relogio)
    assert dados["cobertura"]["rodadas"] == 1
    item = dados["visao_geral"]["4sem"]["todas"]["claude"]
    assert item["metricas"]["mencionada"]["metodo"] == "wilson"
    assert item["comparacao"]["insuficiente"].startswith("dados insuficientes")
    assert dados["visao_geral"]["ultima"]["todas"]["claude"]["comparacao"]["insuficiente"] == \
        "dados insuficientes: falta 1 rodada da série para comparar"
    assert dados["evolucao"]["todas"]["claude"]["falta_media"] == 4
    assert dados["evolucao"]["todas"]["claude"]["medias"]["mencionada"] == [None]
    assert "link_pr" not in dados["metricas_evolucao"] and dados["fontes"]["links"]["cadastro_vazio"]


def test_comando_painel_codigos_de_saida(tmp_path: Path, demo, relogio):
    def rodar(*args: str) -> tuple[int, str, str]:
        saida, erro = io.StringIO(), io.StringIO()
        # Sempre a pasta de pools do teste: com duas marcas na config/geo real, o comando pararia pedindo --marca.
        argumentos = ["painel", "--pools", str(demo["pasta"] / "pools"), *args]
        return main(argumentos, relogio=relogio, saida=saida, erro=erro), saida.getvalue(), erro.getvalue()

    destino = tmp_path / "painel.html"
    codigo, saida, _ = rodar("--dados", str(demo["pasta"] / "dados"), "--saida", str(destino), "--aviso", AVISO)
    assert codigo == SAIDA_OK and destino.is_file() and "40 rodadas" in saida
    assert AVISO in _dados_da_pagina(destino.read_text(encoding="utf-8"))["aviso"]
    vazio = tmp_path / "vazio.html"
    codigo, _, erro = rodar("--dados", str(tmp_path / "sem_dados"), "--saida", str(vazio))
    assert codigo == SAIDA_FALHA and "nenhuma rodada" in erro and not vazio.exists()
    # Só rodada de outra marca também não gera página.
    (tmp_path / "outra" / "rodadas").mkdir(parents=True)
    (tmp_path / "outra" / "rodadas" / "2026-11-13.jsonl").write_text(
        json.dumps({"marca": "acme", "prompt_id": "acme-01", "motor": "claude"}) + "\n", encoding="utf-8")
    assert rodar("--dados", str(tmp_path / "outra"), "--saida", str(vazio))[0] == SAIDA_FALHA and not vazio.exists()
    assert rodar("--dados", str(tmp_path), "--saida", str(tmp_path / "x.txt"))[0] == SAIDA_ARGUMENTO
    assert rodar("--dados", str(tmp_path), "--saida", str(vazio), "--marca", "nada")[0] == SAIDA_ARGUMENTO
    assert rodar("--dados", str(tmp_path), "--saida", str(vazio), "--marca", "motim", "--marca", "a")[0] == SAIDA_ARGUMENTO
    assert rodar("--dados", str(tmp_path))[0] == SAIDA_ARGUMENTO  # sem --saida


def test_configuracao_de_tipos_e_de_links(tmp_path: Path):
    tipos = painel.carregar_tipos(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml")
    assert tipos.tipo("g1.globo.com") == "jornalismo" and tipos.tipo("pt.wikipedia.org") == "enciclopedia"
    assert tipos.tipo("www.gov.br") == "governo_academia" and tipos.tipo("desconhecido.example") is None
    assert tipos.tipo("folha.uol.com.br") == "jornalismo"  # o domínio mais longo vence
    # Agência fora da lista de concorrentes tem tipo próprio; a que está no pool aparece como concorrente.
    assert tipos.tipo("www.grupoinpress.com.br") == "agencia"
    assert tipos.tipo("agencies.semrush.com") == "lista_ranking" and tipos.tipo("semrush.com") is None
    # Os 3 tipos da 2ª leva (Felipe, 16/12), com subdomínio coberto pelo domínio.
    assert tipos.tipo("jobs.prsa.org") == "associacao" and tipos.tipo("learn.meltwater.com") == "ferramenta"
    assert tipos.tipo("conversion.com.br") == "agencia_marketing"
    # Páginas do Google seguem fora do dicionário: cada uma é de um tipo diferente.
    assert tipos.tipo("sites.google.com") is None and tipos.tipo("services.google.com") is None
    pool = next(p for p in carregar_pools(PASTA_POOLS_PADRAO) if p.slug == "motim")
    assert painel._tipo("www.grupoinpress.com.br", pool, tipos) == "agencia"
    assert painel._tipo("dialetto.com.br", pool, tipos) == "concorrente"
    # Achado A da revisão da #64: concorrente do pool sem domínio saía como "agência". O site dele mora no pool.
    for host in ("nbpress.com.br", "www.pinepr.com.br", "piar.group", "pressworks.com.br"):
        assert painel._tipo(host, pool, tipos) == "concorrente", host
    # E o dicionário não repete domínio de concorrente de nenhum pool: quem é concorrente se cadastra no pool.
    for p in carregar_pools(PASTA_POOLS_PADRAO):
        for c in p.concorrentes:
            for d in c.dominios:
                assert tipos.tipo(d) is None, (p.slug, c.nome, d)
    # Todo tipo que o painel conhece tem nome na página: um tipo novo sem nome apareceria cru ("agencia").
    from motim_crawler.geo import painel_leitura
    assert set(painel.TIPOS_DE_FONTE) == set(painel_leitura.TIPOS)
    # O cadastro de links do repositório é legível pelo painel (o leitor recusa campo faltando e link repetido),
    # e o dicionário não é lido como pool.
    cadastro = painel.carregar_links(PASTA_POOLS_PADRAO / "links" / "motim.toml")
    assert cadastro and all(link.tipo in painel.TIPOS_DE_LINK for link in cadastro)
    assert "tipos_de_fonte" not in {p.slug for p in carregar_pools(PASTA_POOLS_PADRAO)}
    assert painel.carregar_links(tmp_path / "nao_existe.toml") == ()
    ruins = {
        'versao = "1"\n[dominios]\n"Exemplo.com" = "jornalismo"\n': "domínio inválido",
        'versao = "1"\n[dominios]\n"exemplo.com" = "site_proprio"\n': "tipo inválido",
        '[dominios]\n"exemplo.com" = "forum"\n': "versao",
        'versao = "1"\nextra = 1\n[dominios]\n': "chaves desconhecidas",
    }
    for conteudo, trecho in ruins.items():
        (tmp_path / "tipos.toml").write_text(conteudo, encoding="utf-8")
        with pytest.raises(painel.ErroPainel, match=trecho):
            painel.carregar_tipos(tmp_path / "tipos.toml")
    base = ('[[links]]\nurl = "https://veiculo.example/materia"\nveiculo = "Veículo"\ntipo = "materia"\n'
            'publicado = 2026-12-01\ntitulo = "Título"\n')
    (tmp_path / "links.toml").write_text(base, encoding="utf-8")
    (link,) = painel.carregar_links(tmp_path / "links.toml")
    assert link.publicado.isoformat() == "2026-12-01" and link.tipo == "materia"
    for antes, depois, trecho in (('tipo = "materia"', 'tipo = "post"', "tipo precisa"),
                                  ("publicado = 2026-12-01", 'publicado = "2026-12-01"', "data sem aspas"),
                                  ("https://veiculo", "javascript://veiculo", "url precisa"),
                                  ('titulo = "Título"', 'titulo = "Título"\nautor = "x"', "chaves desconhecidas")):
        (tmp_path / "links.toml").write_text(base.replace(antes, depois), encoding="utf-8")
        with pytest.raises(painel.ErroPainel, match=trecho):
            painel.carregar_links(tmp_path / "links.toml")
    (tmp_path / "links.toml").write_text(base + base.replace("/materia", "/materia/?utm_source=x"), encoding="utf-8")
    with pytest.raises(painel.ErroPainel, match="repetido"):
        painel.carregar_links(tmp_path / "links.toml")


def test_demonstracao_e_deterministica_e_fica_fora_do_repositorio(tmp_path: Path, demo):
    geo_demo.gerar(tmp_path)
    for arquivo in sorted((demo["pasta"] / "dados" / "rodadas").glob("*.jsonl")):
        assert (tmp_path / "dados" / "rodadas" / arquivo.name).read_bytes() == arquivo.read_bytes()
    with pytest.raises(SystemExit):
        geo_demo.gerar(geo_demo.RAIZ / "data" / "demo")


# ---------------------------------------------------------------------------------------------------------------------
# MOT-418, PR 3b: o que vai a geo.paineis


@pytest.mark.parametrize("comparacao, esperada", [
    ({"est": 0.12, "baixo": 0.03, "alto": 0.2, "significativa": True}, "sobe"),
    ({"est": -0.12, "baixo": -0.2, "alto": -0.03, "significativa": True}, "desce"),
    ({"est": 0.05, "baixo": -0.02, "alto": 0.1, "significativa": False}, "estavel"),
    ({"est": 0.0, "baixo": -0.1, "alto": 0.1, "significativa": False}, "estavel"),
    ({"insuficiente": "dados insuficientes: nenhuma pergunta com resposta nas duas janelas"}, "sem_comparacao"),
    ({"est": None, "significativa": False}, "sem_comparacao"),
    (None, "sem_comparacao"),
])
def test_direcao_pela_regra_da_frase(comparacao, esperada):
    assert painel.direcao(comparacao) == esperada


def test_toda_comparacao_leva_a_direcao(demo):
    vistas = set()
    for janela in demo["dados"]["visao_geral"].values():
        for filtro in janela.values():
            for item in filtro.values():
                comp = item["comparacao"]
                if "insuficiente" in comp:
                    # Sem período anterior inteiro: a falta fica um nível acima, e não há métrica para dar direção.
                    assert set(comp) == {"insuficiente"}
                    continue
                for metrica, c in comp.items():
                    if metrica == "aviso_modelo":
                        continue
                    assert c["direcao"] in painel.DIRECOES
                    if "insuficiente" in c:
                        assert c["direcao"] == "sem_comparacao"
                    else:
                        # A mesma regra que a página usava para pintar a mudança.
                        assert c["direcao"] == ("sobe" if c["significativa"] and c["est"] > 0 else
                                                "desce" if c["significativa"] and c["est"] < 0 else "estavel")
                    vistas.add(c["direcao"])
    assert {"sobe", "estavel"} <= vistas


DESFECHOS_SEM_RESPOSTA = ("erro", "erro_conta", "transitorio", "parado", "erro_interno")


def test_pergunta_sem_resposta_do_arquivo_de_falhas_nao_muda_o_painel(tmp_path: Path, demo, relogio):
    """Combinado com o MOT-419: o arquivo de falhas vai ao banco, mas não entra no painel (respostas e denominador)."""
    dia = demo["dados"]["dias"][-1]
    origem = demo["pasta"] / "dados" / "rodadas" / f"{dia}.jsonl"
    (tmp_path / "rodadas").mkdir()
    (tmp_path / "rodadas" / origem.name).write_bytes(origem.read_bytes())
    tipos = painel.carregar_tipos(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml")
    sem = painel.montar_dados(tmp_path, demo["pool"], tipos, relogio=relogio)
    modelo = json.loads(origem.read_text(encoding="utf-8").splitlines()[0])
    outra = next(p.id for p in demo["pool"].prompts if p.id != modelo["prompt_id"])
    linhas = []
    for prompt_id in (modelo["prompt_id"], outra, "pergunta-que-so-falhou"):
        for desfecho in DESFECHOS_SEM_RESPOSTA:
            linhas.append({**modelo, "prompt_id": prompt_id, "desfecho": desfecho, "detalhe": "sintético", "texto": None,
                           "fontes": [], "coletado_em": f"{dia}T09:00:00+00:00", "custo_usd": 0.01})
    (tmp_path / "rodadas" / f"{dia}.falhas.jsonl").write_text(
        "".join(json.dumps(l, ensure_ascii=False) + "\n" for l in linhas), encoding="utf-8")
    com = painel.montar_dados(tmp_path, demo["pool"], tipos, relogio=relogio)
    assert com == sem
    assert sem["cobertura"]["rodadas"] == 1 and "pergunta-que-so-falhou" not in json.dumps(sem)


def test_comando_painel_grava_o_json(tmp_path: Path, demo, relogio):
    def rodar(*args: str) -> tuple[int, str, str]:
        saida, erro = io.StringIO(), io.StringIO()
        return main(["painel", *args], relogio=relogio, saida=saida, erro=erro), saida.getvalue(), erro.getvalue()

    base = ("--dados", str(demo["pasta"] / "dados"), "--pools", str(demo["pasta"] / "pools"))
    so_json = tmp_path / "paineis" / "motim.json"
    codigo, saida, _ = rodar(*base, "--json", str(so_json))
    assert codigo == SAIDA_OK and so_json.is_file() and not list(tmp_path.glob("**/*.html"))
    assert "painel da marca 1 gravado em JSON: 40 rodadas" in saida and "motim" not in saida.lower()
    gravado = json.loads(so_json.read_text(encoding="utf-8"))
    pool = demo["pool"]
    tipos = painel.carregar_tipos(demo["pasta"] / "pools" / "tipos_de_fonte.toml")
    links = painel.carregar_links(demo["pasta"] / "pools" / "links" / "motim.toml")
    texto = painel_leitura.carregar_texto_da_marca(demo["pasta"] / "pools" / "painel" / "motim.toml", pool.marca.nome)
    assert gravado == painel.montar_dados(demo["pasta"] / "dados", pool, tipos, links, relogio=relogio, texto=texto)
    # HTML e JSON juntos: os mesmos dados nos dois.
    html = tmp_path / "motim.html"
    assert rodar(*base, "--json", str(tmp_path / "dois.json"), "--saida", str(html))[0] == SAIDA_OK
    assert _dados_da_pagina(html.read_text(encoding="utf-8")) == json.loads((tmp_path / "dois.json").read_text("utf-8"))
    assert rodar(*base, "--json", str(tmp_path / "painel.txt"))[0] == SAIDA_ARGUMENTO
    assert not (tmp_path / "painel.txt").exists()


TIPOS_DO_APP = Path(__file__).resolve().parents[1] / "app" / "src" / "painel" / "tipos.ts"


def test_a_versao_dos_dados_e_uma_que_o_app_sabe_mostrar():
    """O app recusa versão que não conhece (app/src/painel/tipos.ts). Subir VERSAO_DADOS pede subir o app junto."""
    conhecidas = re.search(r"VERSOES_CONHECIDAS = \[([0-9, ]*)\]", TIPOS_DO_APP.read_text(encoding="utf-8")).group(1)
    assert painel.VERSAO_DADOS in {int(v) for v in conhecidas.split(",") if v.strip()}


def _em(raiz: dict, caminho: str):
    v = raiz
    for parte in caminho.split("."):
        assert isinstance(v, dict) and parte in v, caminho
        v = v[parte]
    return v


def test_textos_da_pagina_tem_todo_caminho_que_o_app_confere(demo):
    """Espelho de conferirLeitura (app/src/painel/tipos.ts): falta de qualquer um vira erro na tela do app."""
    d = demo["dados"]
    assert d["versao"] == painel.VERSAO_DADOS == 5
    textos = lambda base, chaves: [_em(d, f"{base}.{c}") for c in chaves]
    assert all(isinstance(v, str) for v in [_em(d, "marca.nome"), _em(d, "textos.perguntas.presenca")])
    assert isinstance(_em(d, "textos.ias"), dict)
    R, P = "textos.pagina.recorte", "textos.pagina.presenca"
    assert all(isinstance(v, str) for v in [_em(d, f"{R}.frase"), *textos(f"{R}.rotulos", ["janela", "filtro", "motor"]),
                                            *textos(f"{R}.periodo", painel.JANELAS),
                                            *textos(f"{R}.por_que", ["titulo", "texto"]), _em(d, f"{R}.padrao.motor")])
    for campo in ("janela", "filtro", "motor"):
        opcoes = _em(d, f"{R}.opcoes.{campo}")
        assert opcoes and all(isinstance(o, list) and len(o) == 2 and all(isinstance(x, str) for x in o) for o in opcoes)
    assert [o[0] for o in _em(d, f"{R}.opcoes.janela")] == list(painel.JANELAS)
    assert [o[0] for o in _em(d, f"{R}.opcoes.filtro")] == list(painel.FILTROS)
    assert [o[0] for o in _em(d, f"{R}.opcoes.motor")] == ["cada", *d["motores"], "soma"]
    assert _em(d, f"{R}.padrao.janela") in painel.JANELAS and _em(d, f"{R}.padrao.filtro") in painel.FILTROS
    assert isinstance(_em(d, f"{P}.aba_rotulo"), str)
    usadas = {m for janela in d["visao_geral"].values() for filtro in janela.values() for item in filtro.values()
              for m in [*item["metricas"], *item["sem_medida"]]}
    assert usadas == {*painel.METRICAS, painel.METRICA_PR}
    for m in usadas:
        assert all(isinstance(v, str) and v for v in textos(f"{P}.metricas.{m}",
                                                            ["nome", "definicao", "mede", "conta", "fazer"]))
    assert all(isinstance(v, str) for v in textos(f"{P}.nota", painel.JANELAS))
    troca = _em(d, f"{P}.troca_modelo")
    assert set(troca) == set(d["motores"]) and all(isinstance(v, str) for v in troca.values())
    assert all(isinstance(v, str) for v in textos(f"{P}.como_ler", ["titulo", "mede", "conta", "fazer", "aqui"]))
    assert all(isinstance(v, str) for v in textos(f"{P}.tabela", ["titulo", "sem_modelo", "sem_medida", "oscilacao",
                                                                  "valor", "faixa", "mudanca", "anterior"]))
    colunas = _em(d, f"{P}.tabela.colunas")
    assert len(colunas) == 8 and all(isinstance(c, str) for c in colunas)
    assert all(isinstance(v, str) for v in textos("textos.pagina.regua", ["unidade", "aria", "sem_recorte",
                                                                         "sem_medida", "sem_valida", "somadas"]))
    assert all(isinstance(v, str) for v in textos("textos.pagina.mudanca", ["sobe", "desce", "estavel",
                                                                           "sem_anterior", "sem_comparacao", "dica"]))
    for unidade in ("ponto", "pergunta"):
        par = _em(d, f"textos.pagina.unidades.{unidade}")
        assert len(par) == 2 and all(isinstance(x, str) for x in par)


# Os marcadores que o painel estático e o app trocam por número formatado, por molde. Outro marcador ficaria cru na tela.
MARCADORES = {
    "recorte.frase": {"janela", "filtro", "motor"},
    "presenca.como_ler.aqui": {"x", "n"},
    "presenca.tabela.valor": {"est", "x", "n"}, "presenca.tabela.faixa": {"baixo", "alto"},
    "presenca.tabela.mudanca": {"est", "baixo", "alto"}, "presenca.tabela.anterior": {"taxa", "dias"},
    "regua.unidade": {"x", "n"}, "regua.aria": {"nome", "est", "baixo", "alto"},
    "mudanca.sobe": {"pontos"}, "mudanca.desce": {"pontos"}, "mudanca.dica": {"baixo", "alto", "n_perguntas"},
    # seções 2 a 7 (MOT-420)
    "comum.e_mais": {"n"},
    "evolucao.grafico_aria": {"nome", "metrica"}, "evolucao.dica.dia": {"dia", "nome"},
    "evolucao.dica.valor": {"metrica", "est", "x", "n", "baixo", "alto"}, "evolucao.dica.sem_valor": {"metrica"},
    "evolucao.dica.media": {"est", "x", "n", "baixo", "alto"}, "evolucao.dica.recusas": {"recusas"},
    "evolucao.legenda_mudanca": {"antes", "agora"}, "evolucao.legenda_media": {"est"}, "evolucao.falta.varios": {"n"},
    "evolucao.tabela.valor": {"est", "x", "n"}, "evolucao.tabela.media": {"est"},
    **{f"perguntas.grupos.{g}": {"n"} for g in ("todas", "aparece", "concorrentes", "ninguem", "sem_resposta")},
    "perguntas.celula": {"nome", "x", "respostas"}, "perguntas.celula_sem": {"nome"}, "perguntas.nota_ordem": {"ias"},
    "perguntas.aspa.cabeca": {"dia"}, "perguntas.aspa.leu": {"paginas", "citadas"}, "perguntas.aspa.modelo": {"modelo"},
    "perguntas.mapa.dia": {"dia", "estado"}, "perguntas.tabela.valor": {"est", "x", "n"},
    "perguntas.tabela.faixa": {"baixo", "alto"}, "perguntas.tabela.recusas": {"recusas"},
    "concorrentes.semanas.semana": {"dia"}, "concorrentes.fatia.definicao": {"n"},
    "concorrentes.completa.cabeca": {"nome", "respostas", "aparicoes"}, "concorrentes.completa.aparicoes": {"x", "n"},
    "concorrentes.completa.faixa": {"baixo", "alto"}, "concorrentes.completa.posicao_instavel": {"motivo"},
    "concorrentes.completa.posicao": {"media", "respostas", "primeiro"},
    "fontes.tipo_aria": {"lido", "citado"}, "fontes.tipo_valor": {"lido", "citado"},
    "fontes.nota": {"lidas", "citadas", "respostas"}, "fontes.sites.com_marca": {"x", "n"},
    "fontes.dominios.titulo": {"n"}, "fontes.dominios.nota": {"total", "sem_tipo"}, "fontes.dominios.nota_corte": {"n"},
    "fontes.dominios.celula": {"lidas", "citadas"}, "fontes.citacoes.cabeca": {"nome", "citacoes"},
    "fontes.citacoes.sem_dominio": {"n"}, "fontes.citacoes.valor": {"est", "x", "n"},
    "fontes.citacoes.faixa": {"baixo", "alto"}, "fontes.quadrantes.de_cada": {"n"}, "fontes.quadrantes.com": {"x", "n"},
    "fontes.quadrantes.sem": {"x", "n"}, "fontes.quadrantes.nota": {"razao"},
    "fontes.quadrantes.razao": {"razao", "baixo", "alto"}, "fontes.links.tabela": {"n", "total"},
    "fontes.links.citado": {"dia"}, "fontes.links.barras_aria": {"valores"}, "fontes.links.barras_dica": {"dia", "respostas"},
    "materias.fora": {"ias"}, "materias.usadas.com_marca": {"n"}, "materias.cadastro.titulo": {"n"},
    "materias.cadastro.uso": {"uso", "respostas"},
    "confianca.rodada_teste": {"rodada"}, "confianca.sem_contagem": {"n"}, "confianca.sem_estimativa": {"n"},
    "confianca.custo": {"custo"}, "confianca.custo_por_dia": {"por_dia"},
}


def test_marcador_so_onde_a_pagina_e_o_app_trocam(demo):
    pagina = demo["dados"]["textos"]["pagina"]
    achados: dict[str, set[str]] = {}

    def varrer(valor, caminho: str) -> None:
        if isinstance(valor, str):
            if re.findall(r"\{([a-z_]+)\}", valor):
                achados[caminho] = set(re.findall(r"\{([a-z_]+)\}", valor))
        elif isinstance(valor, dict):
            for k, v in valor.items():
                varrer(v, f"{caminho}.{k}" if caminho else k)
        elif isinstance(valor, list):
            for i, v in enumerate(valor):
                varrer(v, f"{caminho}.{i}")

    varrer(pagina, "")
    assert achados.pop("presenca.tabela.colunas.4") == {"metrica"}
    assert achados == MARCADORES


def test_textos_da_pagina_levam_a_marca_e_o_periodo(demo):
    r = demo["dados"]["textos"]["pagina"]["recorte"]
    dias = demo["dados"]["janelas"]
    assert r["periodo"]["ultima"] == f" (rodada de {painel_leitura.ddmm(dias['ultima']['dias'][0])})"
    assert r["periodo"]["4sem"].startswith(f" ({len(dias['4sem']['dias'])} dias de coleta, de ")
    assert r["opcoes"]["filtro"][0] == ["sem_marca", f"que não citam a marca MOTIM ({len(demo['dados']['grupos']['sem_marca'])})"]
    assert "a marca MOTIM" in r["por_que"]["texto"] and "{" not in r["por_que"]["texto"]
    presenca = demo["dados"]["textos"]["pagina"]["presenca"]
    assert presenca["metricas"]["mencionada"]["definicao"] == \
        "Presença no texto: respostas em que a marca MOTIM aparece pelo nome."
    assert presenca["troca_modelo"]["perplexity"].startswith("A Perplexity trocou de modelo")


SECOES_2_A_7 = ("evolucao", "perguntas", "concorrentes", "fontes", "materias", "confianca")


def _folhas(valor, caminho: str = ""):
    if isinstance(valor, str):
        yield caminho, valor
    elif isinstance(valor, dict):
        for k, v in valor.items():
            yield from _folhas(v, f"{caminho}.{k}" if caminho else k)
    elif isinstance(valor, list):
        for i, v in enumerate(valor):
            yield from _folhas(v, f"{caminho}.{i}")


def test_textos_das_secoes_2_a_7_prontos_e_com_a_marca(demo):
    """MOT-420: toda frase das seções 2 a 7 vem de textos.pagina, não vazia, com a marca e a série já escritas."""
    d = demo["dados"]
    pagina = d["textos"]["pagina"]
    for secao in (*SECOES_2_A_7, "comum"):
        folhas = list(_folhas(pagina[secao], secao))
        assert folhas and all(v for _, v in folhas), secao
    for secao in ("evolucao", "perguntas", "concorrentes", "fontes", "materias"):
        assert set(pagina[secao]["como_ler"]) == {"titulo", "itens"}
        assert all(len(item) == 2 for item in pagina[secao]["como_ler"]["itens"])
    assert set(pagina["evolucao"]["sem_medida"]) == set(d["motores"]) == set(pagina["materias"]["sem_medida"])
    assert set(pagina["perguntas"]["mapa"]["nota_uma_ia"]) == set(d["motores"])
    assert pagina["perguntas"]["grupos"]["aparece"] == "A marca MOTIM aparece ({n})"
    assert pagina["perguntas"]["mapa"]["nota_uma_ia"]["perplexity"].endswith(" na Perplexity.")
    assert pagina["evolucao"]["legenda"]["linha"] == f"média de {d['parametros']['media_movel']} dias"
    assert d["marca"]["slug"] in pagina["materias"]["sem_cadastro"]
    # A coluna das marcas leva a categoria da marca (a demonstração é neutra: "Marca"), não "Agência" fixo.
    assert pagina["concorrentes"]["semanas"]["marca"] == pagina["concorrentes"]["completa"]["colunas"][0] == "Marca"
    assert pagina["confianca"]["serie"].startswith("Em toda a série: ") and "{" not in pagina["confianca"]["serie"]
    for par in ("resposta", "resposta_valida", "recusa", "pagina", "dia", "aparicao", "fonte_citada",
                "linha_ilegivel", "linha_outra_marca", "ponto", "pergunta"):
        assert len(pagina["unidades"][par]) == 2


def test_nenhuma_frase_dos_textos_da_pagina_escrita_no_javascript(demo):
    """Frase que está em textos.pagina não pode estar também escrita na página: a página lê do JSON (MOT-420).
    Confere os pedaços entre marcadores com 12 letras ou mais, porque os curtos ("sem dado") podem repetir.
    Vale para os auxiliares e as seções 1 a 7; o topo, o índice, o glossário e o rodapé ainda têm texto na página
    e ficam fora até virem do JSON. Comentário do código não conta."""
    inicio = PAGINA.index('<script>')
    script = (PAGINA[inicio:PAGINA.index('function topo()')]
              + PAGINA[PAGINA.index('var DEF = P.presenca.metricas'):PAGINA.index('function metricasSecao()')])
    script = re.sub(r"(^|\s)//[^\n]*", r"\1", script)
    achados = []
    for caminho, texto in _folhas(demo["dados"]["textos"]["pagina"]):
        for pedaco in re.split(r"\{[a-z_]+\}", texto):
            pedaco = pedaco.strip(" .,;:()")
            if len(pedaco) >= 12 and pedaco in script:
                achados.append((caminho, pedaco))
    assert achados == []


# ------------------------------------------------------------- dias sem rodada (coleta diária desde 21/12, MOT-417)


@pytest.mark.parametrize(("dias", "faltam"), [
    # Sexta 18/12 e segunda 21/12, antes da coleta diária: o fim de semana não tinha rodada marcada.
    (["2026-12-18", "2026-12-21"], []),
    # Depois do marco, sábado e domingo sem rodada são falta como qualquer outro dia.
    (["2026-12-25", "2026-12-28"], ["2026-12-26", "2026-12-27"]),
    # Janela que cruza o marco: o fim de semana de antes fica fora; a terça de antes e o domingo de depois contam.
    (["2026-12-18", "2026-12-21", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-28"],
     ["2026-12-22", "2026-12-27"]),
    # Uma rodada só não tem janela.
    (["2026-12-26"], []),
])
def test_dias_sem_rodada_contam_todo_dia_desde_a_coleta_diaria(dias, faltam):
    assert painel.COLETA_DIARIA_DESDE.isoformat() == "2026-12-21"
    assert painel._dias_faltando(dias) == faltam


def test_dias_sem_rodada_o_dia_do_marco_ja_conta(monkeypatch):
    # Com o marco num sábado, o próprio sábado é dia de coleta, e o domingo da semana anterior não.
    monkeypatch.setattr(painel, "COLETA_DIARIA_DESDE", painel.date(2026, 12, 26))
    assert painel._dias_faltando(["2026-12-18", "2026-12-28"]) == [
        "2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27"]
