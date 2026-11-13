import pytest

from motim_crawler.normalizacao import normalizar_regra
from motim_crawler.termos import casa, remover_ex


@pytest.mark.parametrize("termo, texto", [
    ("juiza", "Juíza de Direito"),
    ("promotora", "Promotora de Justiça"),
    ("diretora", "Diretora Financeira"),
    ("socia", "Sócia-Fundadora"),
    ("conselheira", "Conselheira de Administração"),
    ("juiz", "Juiz Federal"),
    ("promotor", "Promotor"),
    ("diretor", "Diretor Comercial"),
    ("socio", "Sócio"),
    ("conselheiro", "Conselheiro Independente"),
    ("Sócia", "socia administradora"),  # o termo também é normalizado
])
def test_formas_masculina_e_feminina(termo, texto):
    assert casa(termo, normalizar_regra(texto))


@pytest.mark.parametrize("termo, texto", [
    ("coo", "Coordenador de Projetos"),
    ("head", "Headhunter Executivo"),
    ("socio", "Analista Socioambiental"),
    ("cto", "Diretor de Contratos"),
    ("vp", "VPN Engineer"),
    ("juiz", "Juizado Especial"),
])
def test_lista_de_contraste(termo, texto):
    assert not casa(termo, normalizar_regra(texto))


def test_fronteira_aceita_pontuacao():
    assert casa("ceo", normalizar_regra("CEO/Fundador"))
    assert casa("ceo", normalizar_regra("(CEO)"))


@pytest.mark.parametrize("texto, atual, havia", [
    ("Ex-CEO da Alfa | Consultor", " |  | consultor", True),
    ("ex diretor, conselheiro", " | , conselheiro", True),
    ("Former CEO", " | ", True),
    ("Executive Director", "executive director", False),
    ("Diretor Executivo", "diretor executivo", False),
])
def test_remover_ex(texto, atual, havia):
    resultado, tinha = remover_ex(normalizar_regra(texto))
    assert tinha is havia
    assert resultado.strip(" |,") == atual.strip(" |,")
