import pytest

from motim_crawler.evidencia import Forca, avaliar_escola_curso


@pytest.mark.parametrize("texto", [
    "Bacharel em Direito pela USP. São Paulo.",
    "Formada pela Faculdade de Direito da USP, turma de 2001.",
    "Estudou no Largo São Francisco",
    "Faculdade de Direito da Universidade de São Paulo \u00b7 1995",
    "FDUSP",
])
def test_par_ligado_e_forte(texto):
    assert avaliar_escola_curso(texto).forca == Forca.FORTE


def test_usp_e_direito_soltos_sao_fracos():
    a = avaliar_escola_curso("Mestrado na USP. Atua com Direito tributário.")
    assert a.forca == Forca.FRACA


@pytest.mark.parametrize("texto", [
    "Engenharia na Poli USP",
    "Administração na FEA-USP",
    "Direito pela Universidade São Francisco",
    "Faculdade de Direito de Ribeirão Preto da USP",
    "Direito na PUC-SP",
    "",
    None,
])
def test_sem_evidencia(texto):
    assert avaliar_escola_curso(texto).forca is None


def test_negativos_sao_sinalizados():
    a = avaliar_escola_curso("Faculdade de Direito de Ribeirão Preto")
    assert "faculdade de direito de ribeirao preto" in a.negativos


def test_usp_como_empregadora_nao_prova():
    a = avaliar_escola_curso("Professor Titular da Faculdade de Direito da USP")
    assert a.forca is None and a.usp_empregadora
    b = avaliar_escola_curso("Professor convidado no Insper | Direito pela USP")
    assert b.forca == Forca.FORTE
