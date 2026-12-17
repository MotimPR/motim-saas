"""Tipo de link (MOT-483): Drive, encurtador e post de rede social, numa regra só para a carga e para a tela."""

from __future__ import annotations

import json
from datetime import date
from pathlib import Path

import pytest

from motim_crawler.clipping import tipos_de_link as t
from motim_crawler.clipping.carga import ErroCarga, materias_do_cadastro
from motim_crawler.geo.painel import LinkDePr, carregar_links

DADOS = json.loads(t.ARQUIVO.read_text(encoding="utf-8"))
EXEMPLOS = json.loads((Path(__file__).with_name("tipos_de_link_exemplos.json")).read_text(encoding="utf-8"))["exemplos"]
RAIZ = Path(__file__).resolve().parents[1]


@pytest.mark.parametrize(("url", "esperado"), sorted(EXEMPLOS.items()))
def test_exemplos_do_arquivo(url, esperado):
    # Os mesmos exemplos rodam no vitest (app/src/links/tiposDeLink.test.ts): as duas linguagens dão o mesmo tipo.
    assert t.tipo_de_link(url) == esperado


def test_cada_tipo_tem_exemplo_e_nenhum_dominio_em_dois_tipos():
    assert set(EXEMPLOS.values()) == {*t.TIPOS, t.MATERIA}
    todos = [d for tipo in t.TIPOS for d in DADOS[tipo]]
    assert len(todos) == len(set(todos))
    assert all(d == d.lower() and not d.startswith("www.") and "/" not in d for d in todos)


def test_a_tela_le_o_mesmo_arquivo():
    tela = (RAIZ / "app" / "src" / "links" / "tiposDeLink.ts").read_text(encoding="utf-8")
    assert "src/motim_crawler/clipping/tipos_de_link.json" in tela


def _link(url: str) -> LinkDePr:
    return LinkDePr(url, "Veículo", "materia", date(2026, 12, 1), "Título")


@pytest.mark.parametrize("url", ["https://drive.google.com/file/d/x/view", "https://bit.ly/abc"])
def test_carga_recusa_drive_e_encurtador(url):
    with pytest.raises(ErroCarga, match="link 2: é link de .*matéria no veículo"):
        materias_do_cadastro([_link("https://veiculo.example/a"), _link(url)], "motim", "x.toml")


def test_carga_aceita_post_de_rede_social():
    materias = materias_do_cadastro([_link("https://www.instagram.com/p/abc/")], "motim", "x.toml")
    assert len(materias) == 1


def test_o_cadastro_da_motim_passa_pela_regra():
    # A carga do cadastro de hoje não pode quebrar: nenhum link dele é Drive ou encurtador (medido em 17/12/2026: 0 de
    # 650 no banco, e 0 de cada tipo).
    links = carregar_links(RAIZ / "config" / "geo" / "links" / "motim.toml")
    assert links
    assert [link.url for link in links if t.recusado(link.url)] == []


def test_a_regra_nao_leva_url_para_o_build_do_app():
    # O app importa a regra, e o build (app/scripts/conferir_build.mjs) recusa endereço com esquema no pacote.
    assert "://" not in t.ARQUIVO.read_text(encoding="utf-8")
