"""Formação por regra: nível, campos literais, cláusulas e empregadora."""

import pytest

from motim_crawler.formacao import Nivel, avaliar_formacao, clausulas, epoca
from motim_crawler.normalizacao import dobrar

ANO = 2026


def avaliar(texto):
    return avaliar_formacao(texto, ano_atual=ANO)


def test_graduacao_ligada_prova_a_ancora_com_campos_literais():
    a = avaliar("Bacharel em Direito pela Universidade de São Paulo (Largo de São Francisco), 1998")
    g = a.graduacao
    assert g is not None and g.ligada
    assert (g.nivel, g.nivel_termo) == (Nivel.GRADUACAO, "bacharel")
    assert g.escola_termo == "universidade de sao paulo" and g.curso_termo == "direito"
    assert (g.unidade, g.unidade_termo) == ("largo", "largo de sao francisco")
    assert g.ano == 1998


def test_sem_termo_de_nivel_e_graduacao_presumida_sem_termo():
    g = avaliar("Direito pela USP").graduacao
    assert g is not None and g.nivel_termo is None


def test_puc_e_mba_na_fea_nao_vira_ancora():
    a = avaliar("Direito pela PUC-SP · MBA pela FEA-USP")
    assert a.formacoes == () and a.ambiguas == ()
    assert a.graduacao is None and a.separadas


def test_bacharel_na_puc_e_mestre_na_usp_na_mesma_frase_nao_prova_graduacao():
    a = avaliar("Bacharel em Direito pela PUC e Mestre em Direito pela USP")
    assert [f.nivel for f in a.formacoes] == [Nivel.MESTRADO]
    assert a.graduacao is None and a.so_pos


def test_professor_titular_da_usp_nao_prova_formacao():
    a = avaliar("Professor Titular da Faculdade de Direito da USP")
    assert a.empregadora and a.formacoes == () and a.ambiguas == ()


@pytest.mark.parametrize("texto, nivel", [
    ("Mestre em Direito pela USP", Nivel.MESTRADO),
    ("Doutora em Direito pela Universidade de São Paulo", Nivel.DOUTORADO),
    ("LL.M. em Direito pela USP", Nivel.LLM),
    ("Pós-graduação em Direito Tributário pela USP", Nivel.POS),
    ("Especialização em Direito pela USP", Nivel.POS),
    ("Direito pela USP (mestrado)", Nivel.MESTRADO),
])
def test_so_pos_nao_qualifica(texto, nivel):
    a = avaliar(texto)
    assert [f.nivel for f in a.formacoes] == [nivel]
    assert a.so_pos and a.graduacao is None and not a.formacoes[0].qualifica


def test_graduacao_e_pos_em_itens_separados_qualifica():
    a = avaliar("Direito pela USP (1995) · Mestrado em Direito pela USP (2001)")
    assert a.graduacao is not None and a.graduacao.ano == 1995
    assert not a.so_pos


def test_escola_e_curso_soltos_na_mesma_clausula_sao_ambiguos():
    a = avaliar("Formada pela USP em 1998, onde estudou Direito")
    assert a.formacoes == ()
    assert len(a.ambiguas) == 1 and a.ambiguas[0].nivel == Nivel.GRADUACAO


def test_ribeirao_preto_vira_unidade_literal():
    g = avaliar("Direito pela USP, campus de Ribeirão Preto").graduacao
    assert g is not None and g.unidade == "ribeirao_preto"


def test_morar_em_ribeirao_nao_e_unidade():
    g = avaliar("Direito pela USP, mora em Ribeirão Preto").graduacao
    assert g is not None and g.unidade is None


def test_universidade_sao_francisco_nao_e_usp():
    assert avaliar("Direito pela Universidade São Francisco").formacoes == ()


@pytest.mark.parametrize("texto, motivo", [
    ("Direito pela USP", "sem_ano_no_trecho"),
    ("Direito pela USP, 2031", "ano_implausivel"),
    ("Direito pela USP, 1820", "ano_implausivel"),
    ("Direito pela USP, 1990 a 1994", "mais_de_um_ano"),
])
def test_ano_so_literal_e_plausivel(texto, motivo):
    g = avaliar(texto).graduacao
    assert g.ano is None and g.motivo_ano == motivo


def test_clausulas_cortam_no_segundo_termo_de_nivel():
    assert clausulas("Bacharel em Direito pela PUC e Mestre em Direito pela USP") == [
        "Bacharel em Direito pela PUC e", "Mestre em Direito pela USP"]


def test_dobrar_preserva_o_comprimento():
    texto = "Pós-graduação—São Paulo  ÇÃ"
    assert len(dobrar(texto)) == len(texto)
    assert dobrar(texto) == "pos-graduacao-sao paulo  ca"


def test_epoca_derivada_do_ano():
    assert epoca(1998) == "1990s" and epoca(2000) == "2000s"
