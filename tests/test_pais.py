"""País como rótulo ISO, lido só da localização declarada."""

import pytest

from motim_crawler.pais import pais_do_trecho


@pytest.mark.parametrize("trecho, iso", [
    ("Diretora Jurídica · Localidade: São Paulo, SP", "BR"),
    ("Location: London, England, United Kingdom", "GB"),
    ("CFO na Alfa. Baseado em Nova York", "US"),
    ("São Paulo, São Paulo, Brasil · 500+ conexões", "BR"),
    ("New York, New York, United States · Diretor", "US"),
    ("Localização: Região Metropolitana de São Paulo", "BR"),
    ("Location: Greater Lisbon", "PT"),
    ("Localidade: Rio de Janeiro, RJ", "BR"),
])
def test_pais_da_localidade_declarada(trecho, iso):
    achado = pais_do_trecho(trecho)
    assert achado is not None and achado.iso == iso


def test_universidade_de_sao_paulo_nao_e_cidade():
    assert pais_do_trecho("Direito pela Universidade de São Paulo · Diretor na Alfa") is None
    assert pais_do_trecho("Localidade: Universidade de São Paulo") is None
    assert pais_do_trecho("Location: University of São Paulo, USP") is None


def test_pos_no_exterior_nao_diz_onde_mora():
    assert pais_do_trecho("LL.M., Columbia University, Estados Unidos · Diretora na Alfa") is None


def test_sem_localidade_e_neutro():
    assert pais_do_trecho("Diretor Financeiro na Alfa") is None
    assert pais_do_trecho("") is None and pais_do_trecho(None) is None


def test_sigla_de_estado_sozinha_nao_e_pais():
    assert pais_do_trecho("Localidade: SP") is None


def test_pais_fora_da_tabela_fica_nulo():
    assert pais_do_trecho("Location: Ulan Bator, Mongolia") is None
