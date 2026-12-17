"""O bloco ``relatorio`` que a tela do relatório usa na demonstração e nos testes do app (app/src/demo/relatorio.json)
é a saída do Python para uma marca fictícia, com concorrentes fictícios. Este teste gera de novo e compara: mudança no
Python sem gerar o arquivo de novo quebra aqui, em vez de o app seguir testando com o bloco velho (MOT-429).

Para gerar o arquivo de novo: GERAR_RELATORIO_DO_APP=1 python -m pytest tests/test_geo_painel_relatorio_do_app.py
"""

from __future__ import annotations

import dataclasses
import json
import os
import tempfile
from pathlib import Path

import geo_demo

from motim_crawler.geo import painel
from motim_crawler.geo.painel_leitura import TextoDaMarca
from motim_crawler.geo.pool import carregar_pool

ARQUIVO = Path(__file__).resolve().parents[1] / "app" / "src" / "demo" / "relatorio.json"
MARCA = TextoDaMarca("Marca Exemplo", "a", False, "marca", "marcas", "a")
CONCORRENTES = ("Concorrente Alfa", "Concorrente Beta", "Concorrente Gama", "Concorrente Delta", "Concorrente Épsilon",
                "Concorrente Zeta", "Concorrente Eta", "Concorrente Teta", "Concorrente Iota", "Concorrente Capa")


def _pool_ficticio(pool):
    """Os mesmos apelidos (as respostas da demonstração continuam reconhecidas), com nomes fictícios na tela."""
    assert len(pool.concorrentes) <= len(CONCORRENTES)
    return dataclasses.replace(
        pool,
        marca=dataclasses.replace(pool.marca, nome=MARCA.nome),
        concorrentes=tuple(dataclasses.replace(c, nome=n) for c, n in zip(pool.concorrentes, CONCORRENTES)),
    )


def _relatorio_do_app(relogio) -> tuple[dict, list[str]]:
    with tempfile.TemporaryDirectory() as pasta_tmp:
        pasta = Path(pasta_tmp)
        geo_demo.gerar(pasta)
        pool = carregar_pool(pasta / "pools" / "motim.toml")
        tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
        links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
        dados = painel.montar_dados(pasta / "dados", _pool_ficticio(pool), tipos, links, relogio=relogio, texto=MARCA)
    reais = [pool.marca.nome, *(c.nome for c in pool.concorrentes)]
    return dados["relatorio"], reais


def test_relatorio_da_demonstracao_do_app_e_o_do_python(relogio):
    gerado, _ = _relatorio_do_app(relogio)
    if os.environ.get("GERAR_RELATORIO_DO_APP") == "1":
        ARQUIVO.write_text(json.dumps(gerado, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
    assert json.loads(ARQUIVO.read_text(encoding="utf-8")) == gerado, (
        "app/src/demo/relatorio.json está velho: gere de novo com "
        "GERAR_RELATORIO_DO_APP=1 python -m pytest tests/test_geo_painel_relatorio_do_app.py"
    )


def test_relatorio_da_demonstracao_nao_tem_nome_de_marca_de_verdade(relogio):
    """Só a MOTIM, que assina o relatório ("Medido pela MOTIM"), aparece; nenhum nome do pool da demonstração."""
    _, reais = _relatorio_do_app(relogio)
    texto = ARQUIVO.read_text(encoding="utf-8")
    assert "Marca Exemplo" in texto
    for nome in reais:
        if nome != "MOTIM":
            assert nome not in texto, nome
    assert "a marca MOTIM" not in texto and "MOTIM + Marca Exemplo" in texto
