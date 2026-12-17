"""Os textos das seções 2 a 7 que o app usa na demonstração e nos testes (app/src/demo/textos_secoes.json) são a saída
do Python para a marca fictícia do app. Este teste gera de novo e compara: frase mudada no Python sem gerar o arquivo
de novo quebra aqui, em vez de o app seguir testando com o texto velho (MOT-420).

Para gerar o arquivo de novo: GERAR_TEXTOS_DO_APP=1 python -m pytest tests/test_geo_painel_textos_do_app.py
"""

from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path

import geo_demo

from motim_crawler.geo import painel
from motim_crawler.geo.painel_leitura import TIPOS, TextoDaMarca, perguntas_da_pagina, textos_das_secoes
from motim_crawler.geo.pool import carregar_pool

ARQUIVO = Path(__file__).resolve().parents[1] / "app" / "src" / "demo" / "textos_secoes.json"
# A marca fictícia do app (app/src/demo/dados.ts): nome, artigo, plural, categoria no singular e no plural, gênero.
MARCA = TextoDaMarca("Marca Exemplo", "a", False, "marca", "marcas", "a")


def _textos_do_app(relogio) -> dict:
    with tempfile.TemporaryDirectory() as pasta_tmp:
        pasta = Path(pasta_tmp)
        geo_demo.gerar(pasta)
        pool = carregar_pool(pasta / "pools" / "motim.toml")
        tipos = painel.carregar_tipos(pasta / "pools" / "tipos_de_fonte.toml")
        links = painel.carregar_links(pasta / "pools" / "links" / "motim.toml")
        dados = painel.montar_dados(pasta / "dados", pool, tipos, links, relogio=relogio)
    dados["marca"]["slug"] = "marca-exemplo"
    return {
        "pagina": textos_das_secoes(dados, MARCA),
        "tipos": {k: v[0].replace("Site da marca", f"Site {MARCA.de}") for k, v in TIPOS.items()},
        "perguntas": perguntas_da_pagina(MARCA),
    }


def test_textos_da_demonstracao_do_app_sao_os_do_python(relogio):
    gerado = _textos_do_app(relogio)
    if os.environ.get("GERAR_TEXTOS_DO_APP") == "1":
        ARQUIVO.write_text(json.dumps(gerado, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
    assert json.loads(ARQUIVO.read_text(encoding="utf-8")) == gerado, (
        "app/src/demo/textos_secoes.json está velho: gere de novo com "
        "GERAR_TEXTOS_DO_APP=1 python -m pytest tests/test_geo_painel_textos_do_app.py"
    )


def test_textos_da_demonstracao_do_app_nao_citam_a_motim():
    texto = ARQUIVO.read_text(encoding="utf-8").lower()
    assert "motim" not in texto
