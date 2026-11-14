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


# Âncora de fonte de conjunto inteiro (CVM)

from motim_crawler.evidencia import avaliar_ancora_conjunto  # noqa: E402


@pytest.mark.parametrize("texto, termo", [
    ("Graduado em Direito pela Universidade de São Paulo. Professor da FGV.", "direito pela universidade de sao paulo"),
    ("Bacharel em Direito pela Faculdade de Direito do Largo de São Francisco, MBA pelo Insper.", "largo de sao francisco"),
    ("Formada em Direito nas Arcadas em 1995.", "arcadas + direito"),
    ("Engenheira pela Escola Fictícia; Direito pela USP.", "direito pela usp"),
])
def test_ancora_de_conjunto_exige_o_par_na_mesma_frase(texto, termo):
    ancora = avaliar_ancora_conjunto(texto)
    assert ancora is not None and ancora.termo == termo
    # Só a frase que prova; a seguinte ("Professor da FGV.") fica de fora.
    assert "FGV" not in ancora.frase


@pytest.mark.parametrize("texto", [
    "Direito pela PUC-SP · MBA pela USP",
    "Direito pela PUC-SP. Mestrado em Administração pela USP.",
    "Professor da Faculdade de Direito da USP.",
    "Graduado em Direito pela USP de Ribeirão Preto.",
    "Arcadas Participações, conselheiro.",
    "",
    None,
])
def test_sem_ancora_de_conjunto(texto):
    assert avaliar_ancora_conjunto(texto) is None
