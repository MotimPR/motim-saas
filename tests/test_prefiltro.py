import dataclasses

import pytest

from motim_crawler.motivos import Status
from motim_crawler.prefiltro import ResultadoPreFiltro, marcar
from motim_crawler.titulo import parse_titulo


@pytest.mark.parametrize("titulo, categoria, termo", [
    ("Fulana Teste - Juíza de Direito - Tribunal Exemplo | LinkedIn", "magistratura_mp", "juiza de direito"),
    ("Fulano Teste - Promotor de Justiça | LinkedIn", "magistratura_mp", "promotor de justica"),
    ("Fulano Teste - Advogado - Exemplo Advogados | LinkedIn", "advocacia", "advogado"),
    ("Fulana Teste - Professora Titular | LinkedIn", "academia", "professora titular"),
    ("Fulano Teste - Estudante de Direito | LinkedIn", "estudante", "estudante"),
])
def test_marca_com_o_termo(titulo, categoria, termo):
    r = marcar(parse_titulo(titulo), None)
    marcas = [m for m in r.marcas if m.categoria == categoria]
    assert marcas and marcas[0].termo == termo and marcas[0].atual


def test_nunca_descarta():
    casos = [
        "Fulana - Juíza de Direito | LinkedIn",
        "Fulano - Advogado | LinkedIn",
        "Fulano - Gerente Jurídico | LinkedIn",
        "Fulano - CEO e Professor | LinkedIn",
    ]
    for titulo in casos:
        r = marcar(parse_titulo(titulo), "Faculdade de Direito da USP")
        assert r.status == Status.CANDIDATO
    # O tipo não tem como carregar descarte nem motivo.
    campos = {f.name for f in dataclasses.fields(ResultadoPreFiltro)}
    assert campos == {"marcas", "status"}


def test_ex_marca_mas_nao_atual():
    r = marcar(parse_titulo("Fulano - Ex-Juiz | Diretor Jurídico - Alfa | LinkedIn"), None)
    juiz = [m for m in r.marcas if m.categoria == "magistratura_mp"][0]
    assert not juiz.atual
    assert "magistratura_mp" not in r.categorias_atuais()


def test_marca_no_trecho_e_na_empresa():
    r = marcar(parse_titulo("Fulana - Sócia - Exemplo Advogados | LinkedIn"),
               "Professora convidada. Direito pela USP.")
    campos = {(m.categoria, m.campo) for m in r.marcas}
    assert ("advocacia", "empresa") in campos
    assert ("academia", "trecho") in campos


def test_sem_titulo_nem_trecho():
    assert marcar(None, None).marcas == ()
