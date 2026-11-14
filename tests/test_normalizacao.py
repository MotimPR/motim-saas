import pytest

from motim_crawler.normalizacao import normalizar_chave, normalizar_empresa, normalizar_nome, normalizar_regra


def test_regra_tira_acento_e_caixa_e_preserva_separadores():
    assert normalizar_regra("Ex-Diretora JURÍDICA | Sócia, Conselheira / Ação") == \
        "ex-diretora juridica | socia, conselheira / acao"


def test_regra_unifica_tracos_e_espacos():
    assert normalizar_regra("Sócio\u2013Fundador\u00a0\u00a0 CEO") == "socio-fundador ceo"


def test_chave_troca_separador_por_espaco_sem_colar():
    assert normalizar_chave("Souza-Lima/Ção") == "souza lima cao"
    assert "souzalima" not in normalizar_chave("Souza-Lima")


def test_as_duas_formas_diferem():
    texto = "Ex-CEO | Sócia"
    assert normalizar_regra(texto) != normalizar_chave(texto)


@pytest.mark.parametrize("nome, esperado", [
    ("Dr. José da Silva Filho", "jose da silva filho"),
    ("Dra. Maria Exemplo Neto, LL.M.", "maria exemplo neto"),
    ("Fulano Teste Júnior", "fulano teste junior"),
    ("Fulano Teste Jr.", "fulano teste junior"),
    ("Beltrano Exemplo Sobrinho MBA", "beltrano exemplo sobrinho"),
    ("Ciclana Sintética - OAB/SP 123.456", "ciclana sintetica"),
    ("Prof. Ana-Maria Souza-Lima PhD", "ana maria souza lima"),
])
def test_nome(nome, esperado):
    assert normalizar_nome(nome) == esperado


def test_nome_mantem_sufixos_de_familia():
    for sufixo in ("Filho", "Júnior", "Neto", "Sobrinho"):
        assert normalizar_nome(f"Pessoa Teste {sufixo}").split()[-1] in {"filho", "junior", "neto", "sobrinho"}
    assert normalizar_nome("Pessoa Teste Filho") != normalizar_nome("Pessoa Teste Neto")


@pytest.mark.parametrize("grafia", [
    "Empresa Alfa", "EMPRESA ALFA S.A.", "Empresa Álfa S/A", "empresa alfa ltda.", "Empresa-Alfa SA",
    "  Empresa   Alfa, Ltda  ",
])
def test_empresa_com_grafias_diferentes_normaliza_igual(grafia):
    assert normalizar_empresa(grafia) == "empresa alfa"


@pytest.mark.parametrize("vazia", [None, "", "   ", "S.A.", "Ltda"])
def test_empresa_desconhecida_vira_none(vazia):
    assert normalizar_empresa(vazia) is None


def test_empresa_nao_cola_palavras_nem_tira_sa_do_meio():
    assert normalizar_empresa("Souza-Lima Participações") == "souza lima participacoes"
    assert normalizar_empresa("Sa Beta") == "sa beta"


# Chave canônica (nome com empresa)

from motim_crawler.normalizacao import chave_canonica, empresa_para_chave  # noqa: E402


def test_chave_canonica_junta_nome_e_empresa_canonicos():
    assert chave_canonica("Dra. Fulana Exemplo", "Alfa S.A.") == "fulana exemplo|alfa"
    assert chave_canonica("FULANA EXEMPLO", "ALFA LTDA") == chave_canonica("Fulana Exemplo", "Alfa")


def test_sem_empresa_ou_nome_curto_nao_ha_canonica():
    assert chave_canonica("Fulana Exemplo", None) is None
    assert chave_canonica("Fulana Exemplo", "Autônomo") is None
    assert chave_canonica("Fulana Exemplo", "Confidencial") is None
    assert chave_canonica("Fulana", "Alfa") is None
    assert empresa_para_chave("Self-employed") is None


def test_canonica_preserva_sufixo_de_familia():
    assert chave_canonica("Fulano Exemplo Filho", "Alfa") != chave_canonica("Fulano Exemplo", "Alfa")
