"""O transporte comum que só chega a endereço público, e a trava da casa (MOT-582).

As regras de endereço, o prazo e a conexão têm os testes na checagem de links, de onde o código veio
(``test_clipping_checagem.py``). Aqui ficam: a checagem usa o mesmo código, sem cópia, e segue saltando de host; e a
trava, que ela não usa, não deixa sair pedido nenhum para fora do domínio da conta. Só dado inventado, sem rede.
"""

from __future__ import annotations

import ast
import http.client
import inspect
import traceback
from pathlib import Path

import pytest
from clipping_falso import SitesFalsos, pagina, redireciona, robots

from motim_crawler.clipping import checagem
from motim_crawler.paginas import transporte_publico as comum
from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina

SRC = Path(__file__).resolve().parents[1] / "src" / "motim_crawler"
CASA = "conta.test"
MUDARAM_DE_LUGAR = (
    "EnderecoNaoPublico", "_UNICAST_GLOBAL_V6", "endereco_publico", "host_interno", "conectar_so_publico", "_ConexaoHttp",
    "_ConexaoHttps", "_Http", "_Https", "_SemRedirecionar", "abridor", "nome_da_falha", "ler_com_prazo",
    "PRAZO_PEDIDO_SEGUNDOS", "PEDACO_BYTES", "transporte_checagem", "_FALHAS_DO_SITE")


def pedido(url: str) -> Requisicao:
    return Requisicao(url, {"User-Agent": "MotimNews/teste"}, 5.0, 1000)


def _cliente(sites) -> checagem.ClienteLinks:
    return checagem.ClienteLinks(sites, contato="https://motim.example/robo", dormir=lambda s: None, agora=lambda: 1000.0)


# --- a checagem de links continua como era --------------------------------------------------------------------------

@pytest.mark.parametrize("nome", MUDARAM_DE_LUGAR)
def test_a_checagem_usa_o_mesmo_objeto_do_modulo_comum(nome):
    assert getattr(checagem, nome) is getattr(comum, nome)


def _importados(arquivo: Path) -> set[str]:
    saida: set[str] = set()
    for no in ast.walk(ast.parse(arquivo.read_text(encoding="utf-8"))):
        if isinstance(no, ast.Import):
            saida |= {a.name for a in no.names}
        elif isinstance(no, ast.ImportFrom):
            saida |= {f"{no.module}.{a.name}" for a in no.names}
    return saida


def test_o_modulo_comum_so_depende_do_transporte_de_paginas():
    """Quem vem da casa é só o ``paginas.transporte``: nada de ``clipping``, para outro robô usar sem levar a checagem."""
    da_casa = {n for n in _importados(SRC / "paginas/transporte_publico.py") if n.startswith("motim_crawler")}
    assert da_casa and {n.rpartition(".")[0] for n in da_casa} == {"motim_crawler.paginas.transporte"}


def test_a_checagem_segue_o_salto_para_outro_host_na_pagina_e_no_robots():
    """Link de matéria e robots.txt vão para outro domínio sem nada de errado: na checagem, a trava da casa não vale."""
    sites = SitesFalsos({
        "https://veiculo.test/robots.txt": redireciona("https://veiculo.test/robots.txt", "https://rede.example/robots.txt"),
        "https://rede.example/robots.txt": robots("https://rede.example/robots.txt"),
        "https://veiculo.test/materia": redireciona("https://veiculo.test/materia", "https://novo.example/materia"),
        "https://novo.example/materia": pagina("https://novo.example/materia")})
    r = _cliente(sites).checar("https://veiculo.test/materia")
    assert (r.resultado, r.url_final) == (checagem.REDIRECIONADA, "https://novo.example/materia")
    assert sites.urls() == ["https://veiculo.test/robots.txt", "https://rede.example/robots.txt",
                            "https://veiculo.test/materia", "https://novo.example/robots.txt",
                            "https://novo.example/materia"]


def test_nada_no_clipping_usa_a_trava_da_casa():
    arquivos = sorted((SRC / "clipping").glob("*.py"))
    assert SRC / "clipping/checagem.py" in arquivos
    for arquivo in arquivos:
        texto = arquivo.read_text(encoding="utf-8")
        assert "da_casa" not in texto and "ForaDaCasa" not in texto, arquivo.name


# --- a trava da casa ------------------------------------------------------------------------------------------------

DENTRO = ["https://conta.test", "https://conta.test/vagas?area=1#fim", "https://www.conta.test/", "http://a.b.conta.test:8080/x",
          "https://CONTA.Test.:443/x"]
FORA = {
    "outro domínio": "https://fora.test/",
    "domínio que termina com as mesmas letras": "https://naoconta.test/",
    "domínio da conta no começo do outro": "https://conta.test.fora.test/",
    "domínio da conta no lugar do usuário": "https://conta.test@fora.test/",
    "outro domínio no lugar do usuário": "https://fora.test@conta.test/",
    "barra escondida no host": "http://fora.test%2F.conta.test/",
    "porta escondida no host": "http://fora.test%3A80.conta.test/",
    "byte nulo escondido no host": "http://fora.test%00.conta.test/",
    "barra invertida": "http://fora.test\\.conta.test/",
    "tabulação no host": "http://fora.test\t.conta.test/",
    "domínio da conta depois do #": "http://fora.test#.conta.test/",
    "domínio da conta depois do ?": "http://fora.test?.conta.test/",
    "IP": "http://203.0.113.5/",
    "porta que não é número": "http://conta.test:80a/",
    "porta em algarismo de outro alfabeto": "http://conta.test:\uff18\uff10/",
    "outro esquema": "ftp://conta.test/",
    "arquivo": "file:///conta.test",
    "sem esquema": "//conta.test/",
    "sem host": "http:///vagas",
    "vazio": "",
}


@pytest.mark.parametrize("url", DENTRO)
def test_a_trava_deixa_passar_o_dominio_da_conta_e_os_subdominios(url):
    chegou = []

    def transporte(requisicao):
        chegou.append(requisicao)
        return RespostaPagina(200, requisicao.url, {}, b"ok")
    enviado = pedido(url)
    assert comum.transporte_da_casa(CASA, transporte)(enviado).corpo == b"ok" and chegou == [enviado]


@pytest.mark.parametrize("caso", FORA)
def test_a_trava_nao_deixa_sair_pedido_para_fora_da_casa(caso):
    def transporte(requisicao):
        raise AssertionError("o pedido saiu")
    with pytest.raises(comum.ForaDaCasa) as erro:
        comum.transporte_da_casa(CASA, transporte)(pedido(FORA[caso]))
    assert isinstance(erro.value, FalhaRede) and str(erro.value) == "endereço fora do domínio da conta"


def test_o_transporte_da_trava_e_o_que_so_chega_a_endereco_publico():
    assert inspect.signature(comum.transporte_da_casa).parameters["transporte"].default is comum.transporte_checagem


@pytest.mark.parametrize(("escrito", "casa"), [
    ("conta.test", "conta.test"), (" WWW.Empresa-Inventada.com.br. ", "empresa-inventada.com.br"),
    ("loja.empresa-inventada.com.br", "loja.empresa-inventada.com.br"), ("empresa-inventada.com", "empresa-inventada.com"),
    ("empresa-inventada.co", "empresa-inventada.co"), ("empresa-inventada.co.uk", "empresa-inventada.co.uk"),
    ("ação.test", "xn--ao-siap.test"), ("org.test", "org.test"),
])
def test_dominio_que_a_trava_aceita(escrito, casa):
    assert comum.dominio_da_casa(escrito) == casa


@pytest.mark.parametrize("dominio", [
    "", "   ", None, ".", "www.", "br", "com", "localhost",                       # vazio ou sem ponto
    "com.br", "www.com.br", "COM.BR.", "ind.br", "co.uk", "com.ar", "gob.mx",     # só um sufixo
    "10.0.0.1", "127.1", "2130706433", "0x7f.0x1", "::1", "[::1]",                # IP
    "https://conta.test", "conta.test/vagas", "conta.test:443", "a@conta.test", "*.conta.test", "conta..test", "conta .test",
])
def test_dominio_que_abriria_a_trava_e_recusado(dominio):
    with pytest.raises(ValueError, match="^domínio da conta") as erro:
        comum.transporte_da_casa(dominio, lambda requisicao: None)
    # Quem chama pode registrar a recusa, e o log é público: a mensagem não repete o cadastro.
    assert "conta.test" not in str(erro.value) and erro.value.__context__ is None


@pytest.mark.parametrize("exc", [http.client.BadStatusLine("SENTINELA"), http.client.InvalidURL("SENTINELA"),
                                 ValueError("SENTINELA"), OverflowError("SENTINELA")], ids=lambda e: type(e).__name__)
def test_a_trava_transforma_a_resposta_malformada_em_falha_so_com_o_tipo(exc):
    def transporte(requisicao):
        raise exc
    with pytest.raises(FalhaRede) as erro:
        comum.transporte_da_casa(CASA, transporte)(pedido("https://conta.test/"))
    assert str(erro.value) == type(exc).__name__ and type(erro.value) is FalhaRede
    assert "SENTINELA" not in "".join(traceback.format_exception(erro.value))


@pytest.mark.parametrize("exc", [comum.EnderecoNaoPublico("endereço que não é público"), FalhaRede("TimeoutError")],
                         ids=["endereço que não é público", "queda de rede"])
def test_a_trava_nao_troca_a_falha_que_o_transporte_ja_nomeou(exc):
    def transporte(requisicao):
        raise exc
    with pytest.raises(FalhaRede) as erro:
        comum.transporte_da_casa(CASA, transporte)(pedido("https://conta.test/"))
    assert erro.value is exc
