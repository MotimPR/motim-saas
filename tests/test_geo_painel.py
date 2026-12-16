"""O painel do monitor de GEO: os números da tela, a página e o comando ``painel``."""

from __future__ import annotations

import io
import json
import re
from pathlib import Path

import geo_demo
import geo_falso as falso
import pytest

from motim_crawler.geo import leitura, painel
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
    assert len(saude["dias_uteis_sem_rodada"]) == 1 and saude["ilegiveis"] == 1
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
        return main(["painel", *args], relogio=relogio, saida=saida, erro=erro), saida.getvalue(), erro.getvalue()

    destino = tmp_path / "painel.html"
    codigo, saida, _ = rodar("--dados", str(demo["pasta"] / "dados"), "--pools", str(demo["pasta"] / "pools"),
                             "--saida", str(destino), "--aviso", AVISO)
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
    assert [p.slug for p in carregar_pools(PASTA_POOLS_PADRAO)] == ["motim"]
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
