"""Os dois transportes de verdade contra um servidor em 127.0.0.1 que responde fora do padrão HTTP (MOT-579).

O repositório e o log do Actions são públicos. O erro do ``http.client`` repete um pedaço da resposta, e nada dele
pode chegar ao traceback. Só dado inventado: o que não pode aparecer é a palavra SENTINELA.
"""

from __future__ import annotations

import re
import socket
import threading
import traceback
import urllib.request
from urllib.parse import urlsplit

import pytest

from motim_crawler import http as api
from motim_crawler.paginas import transporte as paginas
from motim_crawler.s10 import cliente as feeds

# O urllib e o socket de verdade, guardados antes de a conftest os trocar em cada teste.
REDE = [(alvo, nome, getattr(alvo, nome)) for alvo, nome in
        ((urllib.request.OpenerDirector, "open"), (socket.socket, "connect"), (socket, "create_connection"))]
BOA = b"HTTP/1.1 200 OK\r\n"
S = b"SENTINELA"
PRAZO = 60.0  # folgado: nenhum teste espera o prazo vencer, e a máquina carregada demora a acordar o servidor


@pytest.fixture
def servidor(monkeypatch):
    """Sobe servidores em 127.0.0.1 que respondem os bytes dados e guardam os pedidos. O urllib de verdade volta,
    mas só chega a esta máquina."""
    conecta = REDE[1][2]

    def so_local(sock, endereco):
        assert endereco[0] == "127.0.0.1", "teste tentou sair desta máquina"
        return conecta(sock, endereco)
    for alvo, nome, original in REDE:
        monkeypatch.setattr(alvo, nome, so_local if nome == "connect" else original)
    abertos = []

    def sobe(resposta: bytes):
        escuta, pedidos = socket.create_server(("127.0.0.1", 0)), []
        abertos.append(escuta)

        def atende():
            while True:
                try:
                    conexao, _ = escuta.accept()
                except OSError:
                    return
                with conexao, conexao.makefile("rb") as entrada:
                    cabeca = []
                    while (linha := entrada.readline()) not in (b"\r\n", b""):
                        cabeca.append(linha)
                    if not cabeca:
                        continue
                    corpo = next((int(x.split(b":")[1]) for x in cabeca if x.lower().startswith(b"content-length")), 0)
                    entrada.read(corpo)
                    pedidos.append(cabeca[0].decode().strip())
                    try:
                        conexao.sendall(resposta)
                    except OSError:
                        pass  # o robô desligou antes de ler tudo
        threading.Thread(target=atende, daemon=True).start()
        return f"http://127.0.0.1:{escuta.getsockname()[1]}/busca", pedidos
    yield sobe
    for escuta in abertos:
        escuta.close()


CHAMADAS = {
    "paginas": lambda url: paginas.transporte_urllib(paginas.Requisicao(url, {"User-Agent": "MotimNews/teste"}, PRAZO, 1000)),
    "api, GET": lambda url: api.transporte_urllib(api.Requisicao("GET", url, {"User-Agent": "MotimNews/teste"}, None, PRAZO)),
    "api, POST": lambda url: api.transporte_urllib(api.Requisicao("POST", url, {"content-type": "application/json"}, b"{}", PRAZO)),
}
TORTAS = {
    "linha de status": S + b" Nome Inventado\r\n\r\n",
    "status sem numero": b"HTTP/1.1 abc " + S + b"\r\n\r\n",
    "status fora da faixa": b"HTTP/1.1 099 " + S + b"\r\n\r\n",
    "versao que nao existe": b"HTTX/9 200 " + S + b"\r\n\r\n",
    "linha de status gigante": b"HTTP/1.1 200 " + S * 9000 + b"\r\n\r\n",
    "100 e depois lixo": b"HTTP/1.1 100 Continue\r\n\r\n" + S + b"\r\n\r\n",
    "cabecalho gigante": BOA + b"X: " + S * 8000 + b"\r\n\r\n",
    "cabecalhos demais": BOA + b"".join(b"X-%d: %s\r\n" % (i, S) for i in range(150)) + b"\r\n",
    "bloco com tamanho torto": BOA + b"Transfer-Encoding: chunked\r\n\r\nZZ" + S + b"\r\n",
    "bloco negativo": BOA + b"Transfer-Encoding: chunked\r\n\r\n-5\r\n" + S + b"\r\n",
    "bloco cortado": BOA + b"Transfer-Encoding: chunked\r\n\r\n50\r\n" + S,
    "bloco sem fim de linha": BOA + b"Transfer-Encoding: chunked\r\n\r\n3\r\nabc" + S + b"\r\n0\r\n\r\n",
    "tamanho de bloco gigante": BOA + b"Transfer-Encoding: chunked\r\n\r\n" + S * 9000 + b"\r\n",
    "rodape gigante": BOA + b"Transfer-Encoding: chunked\r\n\r\n0\r\n" + S * 9000 + b"\r\n\r\n",
    "destino de redirecionamento que nao se le": b"HTTP/1.1 302 Found\r\nLocation: http://[" + S + b"]/\r\nContent-Length: 0\r\n\r\n",
}
# O GET de páginas lê até o teto de bytes e devolve o que veio: o corpo cortado é conferido na leitura do robots.txt.
SO_NA_API = {"corpo cortado": BOA + b"Content-Length: 5000\r\n\r\n" + S,
             "tamanho declarado impossivel": BOA + b"Content-Length: 1000000000000000000000000000000\r\n\r\n" + S}


def _falha(chamada: str, url: str):
    with pytest.raises(paginas.FalhaRede if chamada == "paginas" else api.FalhaRede) as erro:
        CHAMADAS[chamada](url)
    return erro.value


@pytest.mark.parametrize("chamada", CHAMADAS)
@pytest.mark.parametrize("torta", [*TORTAS, *SO_NA_API])
def test_resposta_malformada_vira_falha_so_com_o_tipo(torta, chamada, servidor):
    if torta in SO_NA_API and chamada == "paginas":
        pytest.skip("no GET de páginas esta resposta é lida até onde veio")
    url, pedidos = servidor((TORTAS | SO_NA_API)[torta])
    falha = _falha(chamada, url)
    assert re.fullmatch(r"[A-Za-z]+", str(falha)), "a mensagem é só o tipo do erro"
    assert falha.__cause__ is None and falha.__suppress_context__, "o erro original não vai encadeado"
    assert "SENTINELA" not in "".join(traceback.format_exception(falha)) + repr(falha)
    assert len(pedidos) == 1, "sem segundo pedido"
    # Quem paga por chamada precisa separar a resposta malformada, que pode ter sido cobrada, da queda de rede.
    assert chamada == "paginas" or type(falha) is api.RespostaMalformada


@pytest.mark.parametrize("chamada", CHAMADAS)
def test_queda_de_rede_continua_sendo_so_falha_de_rede(chamada, servidor):
    url, _ = servidor(b"")  # o servidor aceita, lê o pedido e fecha sem responder
    falha = _falha(chamada, url)
    assert type(falha) in (paginas.FalhaRede, api.FalhaRede) and str(falha) == "RemoteDisconnected"
    with socket.create_server(("127.0.0.1", 0)) as livre:
        fechada = f"http://127.0.0.1:{livre.getsockname()[1]}/SENTINELA"
    falha = _falha(chamada, fechada)
    assert type(falha) in (paginas.FalhaRede, api.FalhaRede) and str(falha) == "URLError"


def test_resposta_dentro_do_padrao_continua_lida(servidor):
    url, _ = servidor(BOA + b"Content-Length: 9\r\n\r\n" + S)
    assert [(r.status, r.corpo) for r in (chama(url) for chama in CHAMADAS.values())] == [(200, S)] * 3
    outro, visitas = servidor(BOA + b"Content-Length: 0\r\n\r\n")
    desvia, _ = servidor(b"HTTP/1.1 302 Found\r\nLocation: " + outro.encode() + b"\r\nContent-Length: 0\r\n\r\n")
    assert [chama(desvia).status for chama in CHAMADAS.values()] == [302] * 3 and visitas == []  # não segue
    erro, _ = servidor(b"HTTP/1.1 500 Erro\r\nContent-Length: 9\r\n\r\n" + S)
    assert [chama(erro).status for chama in CHAMADAS.values()] == [500] * 3


def _robots(corpo: bytes, tamanho: int | None = None) -> bytes:
    return BOA + b"Content-Type: text/plain\r\nContent-Length: %d\r\n\r\n" % (len(corpo) if tamanho is None else tamanho) + corpo


def _feeds_por(url: str) -> feeds.ClienteFeeds:
    """O cliente de feeds do S10 e do S16 com o transporte de verdade, levado ao servidor desta máquina."""
    base = url.rsplit("/", 1)[0]

    def transporte(r):
        return paginas.transporte_urllib(paginas.Requisicao(base + urlsplit(r.url).path, r.cabecalhos, PRAZO, r.max_bytes))
    return feeds.ClienteFeeds(transporte, contato="contato@motim.example", dormir=lambda s: None)


@pytest.mark.parametrize("resposta", [
    _robots(b"\xef\xbb\xbfUser-agent: *\nDisallow: /\n"),
    _robots(b"User-agent: *\nAllow: /\n", tamanho=5000),
    BOA + b"Transfer-Encoding: chunked\r\n\r\n50\r\nUser-agent: *\nAllow: /\n",
    BOA + b"Transfer-Encoding: chunked\r\n\r\nZZ" + S + b"\r\n",
    S + b" Nome Inventado\r\n\r\n",
], ids=["com BOM", "cortado no meio", "bloco cortado", "bloco com tamanho torto", "linha de status torta"])
def test_robots_com_bom_cortado_ou_malformado_nao_gera_nenhum_pedido(resposta, servidor, capsys):
    url, pedidos = servidor(resposta)
    lido = _feeds_por(url).ler("https://gazeta.example/feed/")
    assert lido.desfecho in (feeds.ROBOTS_PROIBE, feeds.ERRO) and pedidos == ["GET /robots.txt HTTP/1.1"]
    assert "SENTINELA" not in f"{lido.detalhe}{capsys.readouterr()}"


def test_com_o_robots_bem_escrito_o_feed_e_pedido(servidor):
    """O controle do teste acima: com o mesmo arranjo e um robots.txt que libera, o segundo pedido sai."""
    url, pedidos = servidor(_robots(b"\xef\xbb\xbfUser-agent: *\nAllow: /\n"))
    assert _feeds_por(url).ler("https://gazeta.example/feed/").desfecho == feeds.LIDA
    assert pedidos == ["GET /robots.txt HTTP/1.1", "GET /feed/ HTTP/1.1"]
