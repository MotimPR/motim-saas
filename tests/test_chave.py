import pytest

from motim_crawler.chave import chave_forte


@pytest.mark.parametrize("url", [
    "https://www.linkedin.com/in/fulana-exemplo",
    "https://br.linkedin.com/in/fulana-exemplo/",
    "https://pt.linkedin.com/in/Fulana-Exemplo?trk=public_profile",
    "http://linkedin.com/in/fulana-exemplo#experiencia",
    "br.linkedin.com/in/fulana-exemplo",
    "https://www.linkedin.com/in/fulana-exemplo/pt?originalSubdomain=br",
])
def test_formas_da_mesma_chave(url):
    assert chave_forte(url) == "fulana-exemplo"


def test_nao_tira_acento():
    assert chave_forte("https://www.linkedin.com/in/josé-exemplo") == "josé-exemplo"
    assert chave_forte("https://www.linkedin.com/in/jos%C3%A9-exemplo") == "josé-exemplo"
    assert chave_forte("https://www.linkedin.com/in/jose-exemplo") != chave_forte(
        "https://www.linkedin.com/in/josé-exemplo")


@pytest.mark.parametrize("url", [
    "https://www.linkedin.com/company/empresa-alfa",
    "https://www.linkedin.com/school/universidade-exemplo",
    "https://www.linkedin.com/pub/dir/fulana/exemplo",
    "https://www.linkedin.com/posts/fulana-exemplo_post",
    "https://www.linkedin.com/pulse/artigo-exemplo",
    "https://www.linkedin.com/in/",
    "https://exemplo.com.br/in/fulana",
    "ftp://www.linkedin.com/in/fulana",
    "",
])
def test_nao_e_perfil(url):
    assert chave_forte(url) is None


@pytest.mark.parametrize("url", [
    "https://linkedin.com.exemplo.net/in/fulana",
    "https://www.linkedin.com.exemplo.net/in/fulana",
    "https://falsolinkedin.com/in/fulana",
    "https://exemplo.net/linkedin.com/in/fulana",
    "https://linkedin.com@exemplo.net/in/fulana",
    "https://exemplo.net/?u=https://www.linkedin.com/in/fulana",
])
def test_host_por_sufixo_exato_nunca_substring(url):
    assert chave_forte(url) is None
