"""S16: as listas da regra de palavras, uma palavra por vez: sem uma delas, um teste daqui cai. Títulos inventados."""

import pytest

from motim_crawler.s16.regra import classifica, nivel

OFICIOS = ["Analista", "Analyst", "Assessor", "Assessora", "Assessores", "Assessoras", "Redator", "Redatora", "Jornalista", "Copywriter", "Publicitário", "Publicitária",
           "Designer", "Produtor", "Produtora"]
POSTOS = {"Diretor": 9, "Diretora": 9, "Diretores": 9, "Diretoras": 9, "Director": 9, "Head": 9, "Chefe": 8, "Gerente": 8, "Manager": 8, "Coordenador": 7, "Coordenadora": 7,
          "Coordinator": 7, "Supervisor": 7, "Supervisora": 7, "Líder": 7, "Lead": 7, "Especialista": 6, "Specialist": 6, "Assistente": 2, "Assistant": 2, "Auxiliar": 1,
          "Trainee": 0, "Intern": 0}
SENIORIDADES = ["Sênior", "Sr", "Sr.", "Pleno", "Pl", "Pl.", "Júnior", "Jr", "Jr."]
CARGOS = ["Analista", "Gerente", "Coordenador", "Coordenadora", "Especialista", "Assistente", "Assessor", "Assessora", "Diretor", "Diretora", "Head", "Líder", "Estagiário", "Estagiária"]
ESTADOS = "AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PE PI RJ RN RS RO RR SC SP SE TO".split()


def grupo(titulo):
    achado, motivo = classifica(titulo)
    return achado or motivo


@pytest.mark.parametrize("oficio", OFICIOS)
def test_oficio_sozinho_vale_analista(oficio):
    titulos = [f"{oficio} - Diretoria", f"{oficio} Internacional e Gerente", f"{oficio} Sênior - Gerência", f"{oficio} Jr - Gerência"]
    assert [nivel(t) for t in titulos] == [4, 4, 5, 3]


@pytest.mark.parametrize(("titulo", "esperado"), [
    ("VP de Marketing", 9), ("CMO", 9), ("Chief Marketing Officer", 9), ("Gestor de Marketing", 8), ("Gestora de Marca", 8), ("Coord. de Imprensa", 7), ("Liderança de Marketing", 7),
    ("Programa de Estágio em Marketing", 0), ("Vaga de Aprendiz", 0), ("Programa de Aprendizes", 0),
    # A palavra inteira: um pedaço dela não é cargo
    ("Headhunter de Marketing", 4), ("Overhead de Marketing", 4),
])
def test_cargo_sem_oficio(titulo, esperado):
    assert nivel(titulo) == esperado


@pytest.mark.parametrize(("posto", "esperado"), POSTOS.items())
def test_posto_logo_depois_do_oficio_e_o_que_vale(posto, esperado):
    """"Redator Auxiliar" é auxiliar e vai para o fim da fila; "Redator-chefe" é chefe."""
    assert nivel(posto) == esperado
    for oficio in OFICIOS:
        assert [nivel(t) for t in (f"{oficio} {posto}", f"{oficio}-{posto}", f"{oficio} ({posto})", f"{oficio} {posto} de Marketing")] == [esperado] * 4, oficio


@pytest.mark.parametrize(("titulo", "esperado"), [
    ("Redator Auxiliar", 1), ("Redatora Trainee", 0), ("Designer Assistente - Marketing", 2), ("Redator-chefe", 8), ("Redator(a) Auxiliar", 1), ("Produtor(a) Assistente de Conteúdo", 2),
    # Longe do ofício, o que vem depois é o setor ou o chefe dele
    ("Redator - Gerência de Comunicação", 4), ("Assessor da Diretora de Marketing", 4), ("Designer para a Coordenadora", 4),
    # Antes do ofício, o posto já era o primeiro cargo do título
    ("Assistente de Redator", 2), ("Auxiliar do Designer", 1), ("Head Designer", 9),
])
def test_posto_e_oficio_no_mesmo_titulo(titulo, esperado):
    assert nivel(titulo) == esperado


@pytest.mark.parametrize("cargo", CARGOS)
def test_pr_e_rp_logo_depois_do_cargo(cargo):
    assert [grupo(f"{cargo} {x}") for x in ("PR", "RP", "de PR", "em RP", "PR, SC", "RP/SP", "de PR e SC")] == ["comunicacao"] * 4 + ["sem_termo"] * 3


@pytest.mark.parametrize("cargo", ["Auxiliar", "Aprendiz", "Trainee", "Consultor", "Consultora"])
def test_cargo_que_so_vale_com_a_preposicao(cargo):
    assert [grupo(f"{cargo} {x}") for x in ("de PR", "Jr. em RP", "PR", "RP", "Jr RP")] == ["comunicacao"] * 2 + ["sem_termo"] * 3


@pytest.mark.parametrize("cargo", [*CARGOS, "Auxiliar", "Aprendiz", "Trainee", "Consultor", "Consultora"])
def test_endomarketing_em_cargo_de_rh_nao_conta(cargo):
    titulos = [f"{cargo} de RH - Endomarketing", f"{cargo} em Recursos Humanos - Endomarketing", *(f"{cargo} {s} de RH - Endomarketing" for s in SENIORIDADES)]
    assert [grupo(t) for t in titulos] == ["parece_mas_nao_e"] * len(titulos)
    assert grupo(f"{cargo} RH - Endomarketing") == ("parece_mas_nao_e" if cargo in CARGOS else "comunicacao")


@pytest.mark.parametrize("senioridade", SENIORIDADES)
def test_senioridade_antes_da_sigla(senioridade):
    """Sem "de", só RP: "Analista Jr PR" é o Paraná."""
    assert [grupo(f"Analista {senioridade} {x}") for x in ("RP", "de RP", "de PR", "PR", "RP/SP", "RP, SP", "RP e SP")] == ["comunicacao"] * 3 + ["sem_termo"] * 4


@pytest.mark.parametrize(("titulo", "esperado"), [
    ("Coordenador(a) RP", "comunicacao"), ("Estagiário(a) RP", "comunicacao"), ("Coordenadora (o) RP", "comunicacao"), ("Analista Pleno RP", "comunicacao"),
    ("Analista Júnior RP", "comunicacao"), ("Analista-RP", "comunicacao"), ("Coordenador(a) Pleno RP", "comunicacao"),
    ("Coordenador(a) PR", "sem_termo"), ("Analista-PR", "sem_termo"), ("Analista Pleno PR", "sem_termo"), ("Coordenador(a) RP/SP", "sem_termo"), ("Vendedor(a) RP", "sem_termo"),
    ("Coordenadora(o) PR", "sem_termo"), ("Coordenadores(as) PR", "sem_termo"), ("Coordenadoras (os) PR", "sem_termo"), ("Coordenadores(as) RP", "comunicacao"),
    ("Coordenadoras (os) de PR", "comunicacao"), ("Analista - RP", "sem_termo"), ("Analista Pleno - RP", "sem_termo"), ("Analista Pleno de Vendas RP", "sem_termo"),
])
def test_rp_colado_no_cargo_conta_e_pr_e_o_parana(titulo, esperado):
    assert grupo(titulo) == esperado


@pytest.mark.parametrize("uf", ESTADOS)
def test_estados_que_o_cargo_atende(uf):
    titulos = [f"Gerente PR, {uf}", f"Gerente PR e {uf}", f"Gerente PR, e {uf}", f"Gerente RP, {uf}", f"Gerente de PR e {uf}", f"Gerente de PR/{uf}", f"Gerente de PR / {uf}",
               f"Gerente de PR, {uf} e SC", f"Gerente de PR, SC e {uf}", f"Gerente de PR, SC, {uf}", f"Gerente de PR, SC, e {uf}"]
    assert [grupo(t) for t in titulos] == ["sem_termo"] * len(titulos)
    assert grupo(f"Gerente de PR, {uf}") == grupo(f"Gerente de PR - {uf}") == "comunicacao"  # uma sigla só, no fim, é o lugar da vaga


@pytest.mark.parametrize("cargo", ["Manager", "Analyst", "Specialist", "Lead", "Director", "Assistant", "Intern"])
def test_pr_antes_do_cargo_em_ingles(cargo):
    assert grupo(f"PR {cargo}") == "comunicacao" and grupo(f"PR-{cargo}") == "comunicacao"


def test_o_cargo_em_ingles_depois_de_pr_e_uma_palavra_inteira():
    assert grupo("PR Leader") == grupo("PR Internacional") == grupo("RP Manager") == grupo("Empr Manager") == "sem_termo"


@pytest.mark.parametrize(("titulo", "esperado"), [
    # Cargo, sigla e estado são palavras inteiras
    ("Analista de Processos", "sem_termo"), ("Analista Programador", "sem_termo"), ("Overhead de PR", "sem_termo"), ("Overhead RP", "sem_termo"), ("Auxiliar de Imprensagem", "sem_termo"),
    ("Analista de PR e Cerimonial", "comunicacao"), ("Analista de PR, SP e Cerimonial", "comunicacao"), ("Analista PR e Cerimonial", "comunicacao"),
    ("Gerente PR / SC", "sem_termo"), ("Gerente RP / SP", "sem_termo"), ("Analista de Comunicações", "comunicacao"), ("Internal Communication Analyst", "comunicacao"),
])
def test_palavra_inteira_e_grafias_de_comunicacao(titulo, esperado):
    assert grupo(titulo) == esperado
