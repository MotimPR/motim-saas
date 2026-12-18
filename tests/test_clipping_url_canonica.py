"""A URL canônica da carga (Python) e a de clipping.url_canonica (SQL, saas_clipping_2, MOT-479) são a mesma chave.

Os dois lados leem a mesma tabela de casos, banco_central/testes/saas_clipping/casos_url_canonica.json: este teste
confere o Python; o ensaio 2 do clipping (run_local.sh 2) confere o SQL num Postgres descartável. Se a carga mudar a
regra, este teste quebra, e a tabela e a função SQL mudam juntas.
"""

import json
from pathlib import Path

import pytest

from motim_crawler.clipping.carga import url_canonica

CASOS = json.loads(
    (Path(__file__).resolve().parents[1] / "banco_central/testes/saas_clipping/casos_url_canonica.json")
    .read_text(encoding="utf-8"))["casos"]


def test_tabela_tem_casos_de_cada_regra():
    urls = [c["url"] for c in CASOS]
    assert len(urls) == len(set(urls)) >= 20
    assert any("utm_" in u.lower() for u in urls)
    assert any("www." in u.lower() for u in urls)
    assert any("#" in u for u in urls)
    assert any("%" in u for u in urls)


@pytest.mark.parametrize("caso", CASOS, ids=[c["url"] for c in CASOS])
def test_python_bate_com_a_tabela(caso):
    assert url_canonica(caso["url"]) == caso["canonica"]
