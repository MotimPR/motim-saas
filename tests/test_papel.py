import pytest

from motim_crawler.papel import ANCORAS, PISO, Papel, Passo, classificar_papel
from motim_crawler.termos import casa


@pytest.mark.parametrize("cargo, papel, passo", [
    # Âncora
    ("CEO", Papel.DECISOR, Passo.ANCORA),
    ("Sócia-Fundadora", Papel.DECISOR, Passo.ANCORA),
    ("General Counsel", Papel.PONTE, Passo.ANCORA),
    # Piso absoluto: nada fura
    ("Assistente da Presidência", Papel.NAO_DECISOR, Passo.PISO),
    ("Assistente Executiva do CEO", Papel.NAO_DECISOR, Passo.PISO),
    ("Analista Sênior de Diretoria", Papel.NAO_DECISOR, Passo.PISO),
    ("Estagiária na Diretoria Jurídica", Papel.NAO_DECISOR, Passo.PISO),
    ("Presidente do Centro Acadêmico XI de Agosto", Papel.NAO_DECISOR, Passo.PISO),
    ("Headhunter", Papel.NAO_DECISOR, Passo.PISO),
    # Frase de cargo-alvo
    ("Diretor Jurídico", Papel.PONTE, Passo.FRASE),
    ("Diretora Jurídica", Papel.PONTE, Passo.FRASE),
    ("Head de Legal", Papel.PONTE, Passo.FRASE),
    ("Gerente Jurídica", Papel.PONTE, Passo.ANCORA),
    ("Gerente Jurídica Sênior", Papel.PONTE, Passo.FRASE),
    ("Diretor Financeiro", Papel.DECISOR, Passo.FRASE),
    ("Diretora de Operações", Papel.DECISOR, Passo.FRASE),
    ("Conselheira de Administração", Papel.DECISOR, Passo.FRASE),
    ("Managing Director", Papel.DECISOR, Passo.FRASE),
    ("Sócio-fundador e CEO", Papel.DECISOR, Passo.FRASE),
    ("Gerente de Vendas", Papel.PONTE, Passo.FRASE),
    ("Coordenadora de Marketing", Papel.PONTE, Passo.FRASE),
    ("Gerente Sr.", Papel.PONTE, Passo.FRASE),
    # Sigla ambígua sem contexto
    ("MD", Papel.A_CLASSIFICAR, Passo.SIGLA),
    ("PM", Papel.A_CLASSIFICAR, Passo.SIGLA),
    ("Sr.", Papel.A_CLASSIFICAR, Passo.SIGLA),
    ("MD na Empresa Alfa", Papel.A_CLASSIFICAR, Passo.SIGLA),
    # Só então a função
    ("Advogada", Papel.INDEFINIDO, Passo.FUNCAO),
    ("Professor", Papel.INDEFINIDO, Passo.FUNCAO),
    ("Consultor", Papel.INDEFINIDO, Passo.NENHUM),
    ("", Papel.INDEFINIDO, Passo.NENHUM),
    (None, Papel.INDEFINIDO, Passo.NENHUM),
])
def test_ordem_fixa(cargo, papel, passo):
    resultado = classificar_papel(cargo)
    assert (resultado.papel, resultado.passo) == (papel, passo)


def test_ex_nao_conta_como_cargo_atual():
    r = classificar_papel("Ex-CEO da Alfa")
    assert r.papel == Papel.INDEFINIDO and r.havia_ex
    r = classificar_papel("Ex-Diretor | Conselheira")
    assert r.papel == Papel.DECISOR and r.termo == "conselheira" and r.havia_ex


def test_funcao_nao_troca_nivel():
    r = classificar_papel("Diretor Financeiro e Professor")
    assert r.papel == Papel.DECISOR
    assert "academia" in r.funcoes
    r = classificar_papel("CEO da Sociedade de Advogados Exemplo")
    assert r.papel == Papel.DECISOR and "escritorio" in r.funcoes


def test_contraste_no_papel():
    assert classificar_papel("Coordenador de TI").termo == "coordenador"  # não "coo"
    assert classificar_papel("Head Hunter de Executivos").papel == Papel.NAO_DECISOR


def test_ancora_nao_contem_termo_de_piso():
    # O piso é absoluto: nenhuma âncora pode trazer um termo de piso.
    for ancora in ANCORAS:
        assert not any(casa(t, ancora) for t in PISO), ancora
