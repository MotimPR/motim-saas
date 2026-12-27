"""Casos da revisão da #230: o que a limpeza não pode fechar, e o que ela tem de continuar pegando.

Só dado inventado. Os dois primeiros testes são os 14 casos propostos na revisão; um deles só roda do Python 3.14 em
diante. Os demais entraram na conferência do conserto: o nome de outro robô fica como veio, e do caminho e do nome
deste robô sai também o que não se vê e o Python chama de imprimível.
"""

import sys

import pytest
from test_robots import pode, resposta

INVISIVEL = "\u200b"
# No Python 3.12, o do CI, o leitor padrão para na primeira regra que casa, na ordem do arquivo; no 3.14, o dos
# workflows, ganha a regra mais longa. A marca é a mesma de tests/test_robots.py.
SO_REGRA_MAIS_LONGA = pytest.mark.skipif(
    sys.version_info < (3, 14), reason="o leitor padrão só segue a RFC 9309 do Python 3.14 em diante, o dos workflows")


@pytest.mark.parametrize(("corpo", "caminho"), [
    ("User-agent: *\nDisallow: /*…\n".encode(), "/vagas"),
    ("User-agent: *\nDisallow: /blog/★\n".encode(), "/blog/x"),
    ("User-agent: *\nDisallow: /marca®\n".encode(), "/marcas/x"),
    ("User-agent: *\nDisallow: /cafe\u0301\n".encode(), "/cafeteria"),
    ("User-agent: *\nDisallow: /é\n".encode("latin-1"), "/vagas"),
    ("User-agent: *\nDisallow: /pré\n".encode("latin-1"), "/press"),
    pytest.param(f"User-agent: *\nDisallow: /{INVISIVEL}\nAllow: /vagas/{INVISIVEL}\n".encode(), "/vagas/x",
                 marks=SO_REGRA_MAIS_LONGA),
    ("User-agent: N/A\nDisallow: /\n\nUser-agent: *\nDisallow:\n".encode(), "/vagas"),
    ("User-agent: ★\nDisallow: /\n\nUser-agent: *\nDisallow:\n".encode(), "/vagas"),
    (f"User-agent: *{INVISIVEL}\nDisallow: */admin\n".encode(), "/vagas"),
])
def test_a_limpeza_nao_fecha_o_que_o_site_libera(corpo, caminho):
    assert pode(resposta(corpo), caminho)


@pytest.mark.parametrize("corpo", [
    b"User-agent: MotimNews/0.1.0 (+https://exemplo.test/robo)\nDisallow: /\n",
    b"User-agent: */1.0\nDisallow: /\n",
    b"User-agent: *\nDisallow: /\xa0\n",
    "User-agent: *\nDisallow: /pré\n".encode("latin-1"),
])
def test_a_proibicao_continua_valendo(corpo):
    assert not pode(resposta(corpo), "/pr%C3%A9")


@pytest.mark.parametrize("nome", [
    "e★".encode(), f"ne{INVISIVEL}ws".encode(), "News/1.0".encode(), "n\u00e9".encode("latin-1"),
])
def test_o_nome_de_outro_robo_fica_como_veio(nome):
    """O grupo de outro robô proíbe tudo e o ``*`` libera: o grupo dele não passa a valer para este robô."""
    assert pode(resposta(b"User-agent: " + nome + b"\nDisallow: /\n\nUser-agent: *\nDisallow:\n"))


def test_o_grupo_de_outro_robo_nao_esconde_a_proibicao_do_asterisco():
    corpo = f"User-agent: ne{INVISIVEL}ws\nAllow: /\n\nUser-agent: *{INVISIVEL}\nDisallow: /\n".encode()
    assert not pode(resposta(corpo))


@pytest.mark.parametrize("invisivel", ["\u034f", "\u3164", "\ufe0f", "\U000e0100"])
def test_o_que_nao_se_ve_e_o_python_chama_de_imprimivel_sai_do_caminho_e_do_nome(invisivel):
    """Junção de grafema, preenchimento de hangul e seletor de variação: ``str.isprintable`` diz que se veem."""
    assert invisivel.isprintable()
    assert not pode(resposta(f"User-agent: *\nDisallow: /{invisivel}\n".encode()))
    assert not pode(resposta(f"User-agent: *{invisivel}\nDisallow: /\n".encode()))
    assert pode(resposta(f"User-agent: *\nDisallow: /privado{invisivel}\n".encode()))


def test_o_byte_que_nao_e_utf8_e_lido_como_windows_1252():
    """O byte 80 é o sinal do euro, um símbolo, que fica no caminho. Em latin-1 seria um controle, que não se vê."""
    assert pode(resposta(b"User-agent: *\nDisallow: /\x80\n"))


def test_o_allow_limpo_vale_nas_duas_regras_de_precedencia():
    """Com o ``Allow`` escrito antes do ``Disallow``, a exceção limpa vale na primeira regra que casa e na mais longa."""
    lida = resposta(f"User-agent: *\nAllow: /vagas/{INVISIVEL}\nDisallow: /{INVISIVEL}\n".encode())
    assert pode(lida, "/vagas/x") and not pode(lida, "/blog")


def test_o_allow_cortado_no_teto_de_bytes_sai_das_duas_leituras():
    """A regra cortada sai e o resto do arquivo segue lido, com ou sem a segunda leitura."""
    cortado = b"User-agent: *\nDisallow: /privado\nAllow: /priv"
    for corpo in (cortado, cortado.replace(b"*", f"*{INVISIVEL}".encode())):
        lida = resposta(corpo, tamanho=900_000, truncada=True)
        assert pode(lida) and not pode(lida, "/privado/x")


@pytest.mark.parametrize("corpo", [
    f"\ufeffUser-agent: *{INVISIVEL}\nDisallow: /\n".encode(),
    f"User-agent: *{INVISIVEL}  # todos\nDisallow: /{INVISIVEL}  # tudo\n".encode(),
    "User-agent: Motim★News\nDisallow: /\n".encode(),
], ids=["caso 1", "caso 2", "caso 3"])
def test_a_proibicao_do_site_inteiro_vale(corpo):
    """O site proíbe tudo: nenhuma página pode ser pedida."""
    assert not pode(resposta(corpo)) and not pode(resposta(corpo), "/")


def test_caminho_so_com_um_caractere_que_este_python_nao_conhece_proibe_o_site():
    """Um emoji mais novo que a tabela do Python em uso conta como letra que não se vê, e o caminho vira ``/``.

    Fica assim de propósito. É raro e erra para o lado de não pedir. Deixar no caminho o que a tabela não conhece
    deixaria também a letra que não se vê e ainda não está nela. O caractere daqui nunca terá nome: é um dos pontos que
    a Unicode reserva para sempre, então o teste não muda com a versão do Python.
    """
    desconhecido = "\U0001ffff"
    assert not desconhecido.isprintable()
    assert not pode(resposta(f"User-agent: *\nDisallow: /{desconhecido}\n".encode()))
    assert pode(resposta(f"User-agent: *\nDisallow: /privado{desconhecido}\n".encode()))
