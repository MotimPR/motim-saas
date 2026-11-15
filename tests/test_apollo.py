"""Apollo sem crédito: só a busca de empresas, nenhuma operação que gaste crédito."""

import inspect
import re

import pytest

from apollo_falso import ApolloFalso
from motim_crawler import apollo
from motim_crawler.apollo import (
    OPERACOES_PERMITIDAS,
    BuscaEmpresasApollo,
    EmpresaApollo,
    faixa_de_porte,
    setor_e_porte,
)

PROIBIDO = re.compile(r"reveal|revelar|email|e_mail|phone|telefone|contato|contact|people|pessoa|person|"
                      r"enrich|match|credit|credito|unlock", re.IGNORECASE)


def _metodos(classe) -> set[str]:
    return {n for n, _ in inspect.getmembers(classe, callable) if not n.startswith("_")}


def test_protocolo_so_tem_a_busca_de_empresas():
    publicos = {n for n in vars(BuscaEmpresasApollo) if not n.startswith("_")}
    assert publicos == set(OPERACOES_PERMITIDAS) == {"buscar_empresas"}


def test_metodo_de_revelar_email_nao_existe_em_lugar_nenhum():
    for alvo in (BuscaEmpresasApollo, ApolloFalso):
        assert not [m for m in _metodos(alvo) if PROIBIDO.search(m)], alvo
    funcoes_do_modulo = {n for n, v in vars(apollo).items() if callable(v) and not n.startswith("_")}
    assert not [n for n in funcoes_do_modulo if PROIBIDO.search(n)]
    for nome in ("revelar_email", "reveal_email", "reveal_personal_emails", "people_match", "enriquecer_pessoa"):
        assert not hasattr(apollo, nome) and not hasattr(BuscaEmpresasApollo, nome)


def test_fonte_sem_endpoint_que_gasta_credito():
    fonte = inspect.getsource(apollo)
    for endpoint in ("people/match", "bulk_match", "reveal_personal", "reveal_phone", "people/bulk"):
        assert endpoint not in fonte


def test_empresa_com_chave_igual_da_setor_e_porte():
    busca = ApolloFalso([EmpresaApollo("ALFA S.A.", "Bancos", 1200), EmpresaApollo("Alfa Seguros", "Seguros", 30)])
    assert isinstance(busca, BuscaEmpresasApollo)
    r = setor_e_porte(busca, "Alfa SA")
    assert (r.setor, r.porte, r.motivo) == ("Bancos", "1001-5000", None)
    assert busca.buscas == ["Alfa SA"]


def test_nenhuma_igual_nao_cobre_e_nunca_pega_a_mais_parecida():
    r = setor_e_porte(ApolloFalso([EmpresaApollo("Alfa Seguros", "Seguros", 30)]), "Alfa")
    assert (r.setor, r.porte) == (None, None) and "nenhuma" in r.motivo


def test_mais_de_uma_igual_e_ambigua():
    r = setor_e_porte(ApolloFalso([EmpresaApollo("Alfa", "A", 10), EmpresaApollo("Alfa Ltda", "B", 20)]), "Alfa")
    assert r.setor is None and "mais de uma" in r.motivo


def test_sem_empresa_nem_busca():
    busca = ApolloFalso()
    assert setor_e_porte(busca, "Autônomo").motivo == "pessoa sem empresa conhecida"
    assert busca.buscas == []


@pytest.mark.parametrize("n, faixa", [(None, None), (0, None), (5, "1-10"), (200, "51-200"), (20000, "10001+")])
def test_faixa_de_porte(n, faixa):
    assert faixa_de_porte(n) == faixa
