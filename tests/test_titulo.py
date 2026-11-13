import pytest

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.titulo import parse_titulo


def test_formato_completo():
    t = parse_titulo("Fulana de Tal - Diretora Jurídica - Empresa Alfa | LinkedIn")
    assert (t.nome, t.cargo, t.empresa) == ("Fulana de Tal", "Diretora Jurídica", "Empresa Alfa")
    assert not t.truncado


def test_campos_saem_crus_e_traco_sem_espaco_fica_no_campo():
    t = parse_titulo("Ana-Maria Souza-Lima - Sócia-Fundadora - Alfa & Beta Ltda. | LinkedIn")
    assert t.nome == "Ana-Maria Souza-Lima"
    assert t.cargo == "Sócia-Fundadora"  # acento e caixa preservados: ninguém normalizou antes
    assert t.empresa == "Alfa & Beta Ltda."


def test_separa_antes_de_normalizar():
    bruto = "Beltrano Exemplo \u2013 Head de Legal \u2013 Gama S.A. | LinkedIn"
    t = parse_titulo(bruto)
    assert (t.nome, t.cargo, t.empresa) == ("Beltrano Exemplo", "Head de Legal", "Gama S.A.")
    # A normalização troca a meia-risca por traço comum; o parser já tinha
    # separado os campos e não depende disso.
    assert "-" in normalizar_regra(bruto) and "\u2013" not in normalizar_regra(bruto)


@pytest.mark.parametrize("titulo, cargo, empresa", [
    ("Ciclano Teste - CEO | LinkedIn", "CEO", None),
    ("Ciclano Teste | LinkedIn", None, None),
    ("Ciclano Teste - VP - Vendas - Delta | LinkedIn", "VP - Vendas", "Delta"),
    ("Ciclano Teste \u2014 Conselheiro \u2014 Épsilon - LinkedIn", "Conselheiro", "Épsilon"),
])
def test_variacoes(titulo, cargo, empresa):
    t = parse_titulo(titulo)
    assert t.nome == "Ciclano Teste"
    assert (t.cargo, t.empresa) == (cargo, empresa)


def test_truncado():
    t = parse_titulo("Fulano Sintético - Diretor de Operações - Empresa Muito Lon...")
    assert t.truncado
    assert t.empresa == "Empresa Muito Lon"


def test_membro_linkedin():
    assert parse_titulo("Membro do LinkedIn - Diretor - Zeta | LinkedIn").membro_linkedin
    assert parse_titulo("LinkedIn Member | LinkedIn").membro_linkedin
    assert not parse_titulo("Fulano - Diretor | LinkedIn").membro_linkedin


def test_vazio():
    assert parse_titulo("   ") is None
    assert parse_titulo("| LinkedIn") is None
