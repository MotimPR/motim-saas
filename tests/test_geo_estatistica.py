"""A estatística do painel do monitor de GEO: Wilson, bootstrap por pergunta, razão de chances e média móvel."""

from __future__ import annotations

import math

import pytest

from motim_crawler.geo import estatistica as est


def test_wilson_bate_com_o_valor_conhecido_e_sem_resposta_nao_vira_zero():
    # 5 de 25 (20%): o estudo cita 9% a 39%.
    iv = est.wilson(5, 25)
    assert iv.estimativa == pytest.approx(0.2) and iv.n == 25 and iv.numerador == 5
    assert iv.baixo == pytest.approx(0.0886, abs=1e-4) and iv.alto == pytest.approx(0.3913, abs=1e-4)
    # Nos extremos a faixa fica dentro de [0, 1] e não é degenerada.
    assert est.wilson(0, 10).baixo == 0.0 and est.wilson(0, 10).alto > 0.2
    assert est.wilson(10, 10).alto == pytest.approx(1.0) and est.wilson(10, 10).baixo < 0.8
    vazio = est.wilson(0, 0)
    assert (vazio.estimativa, vazio.baixo, vazio.alto, vazio.n) == (None, None, None, 0)
    with pytest.raises(ValueError):
        est.wilson(3, 2)


def test_bootstrap_por_pergunta_e_reprodutivel_e_devolve_o_n():
    contas = {"p1": (1, 5), "p2": (4, 5), "p3": (0, 5), "p4": (5, 5), "p5": (2, 4), "p6": (0, 0)}
    a, b = est.bootstrap_razao(contas), est.bootstrap_razao(dict(reversed(list(contas.items()))))
    assert a == b  # semente fixa e ordem das perguntas não importa
    assert a.estimativa == pytest.approx(12 / 24) and a.n == 24 and a.unidades == 5 and a.numerador == 12
    assert a.baixo < a.estimativa < a.alto
    # Outra semente muda a faixa, não a estimativa.
    variadas = {f"p{i}": (i % 7, 6 + i % 3) for i in range(30)}
    c, d = est.bootstrap_razao(variadas), est.bootstrap_razao(variadas, semente=7)
    assert c.estimativa == d.estimativa and (c.baixo, c.alto) != (d.baixo, d.alto)
    # Perguntas iguais entre si: a reamostra não varia.
    iguais = est.bootstrap_razao({"a": (2, 4), "b": (1, 2), "c": (3, 6)})
    assert iguais.baixo == pytest.approx(0.5) and iguais.alto == pytest.approx(0.5)
    sem_dado = est.bootstrap_razao({"a": (0, 0)})
    assert sem_dado.estimativa is None and sem_dado.n == 0
    with pytest.raises(ValueError):
        est.bootstrap_razao({"a": (3, 2)})


def test_bootstrap_e_mais_largo_que_o_wilson_quando_a_pergunta_explica_o_resultado():
    # Metade das perguntas sempre traz a marca e metade nunca: 20 dias de cada uma.
    contas = {f"p{i}": (20 if i % 2 else 0, 20) for i in range(10)}
    boot = est.bootstrap_razao(contas)
    wilson = est.wilson(100, 200)
    assert boot.estimativa == wilson.estimativa == pytest.approx(0.5)
    assert (boot.alto - boot.baixo) > 2 * (wilson.alto - wilson.baixo)


def test_diferenca_pareada_so_usa_pergunta_com_resposta_nas_duas_janelas():
    pares = {"a": (1, 4, 3, 4), "b": (0, 4, 2, 4), "c": (2, 4, 4, 4), "so_antes": (4, 4, 0, 0)}
    dif = est.bootstrap_diferenca(pares)
    assert dif.n == 3 and dif.estimativa == pytest.approx(0.5)
    assert dif.baixo == pytest.approx(0.5) and dif.alto == pytest.approx(0.5)
    misto = est.bootstrap_diferenca({"a": (0, 4, 4, 4), "b": (4, 4, 0, 4), "c": (2, 4, 2, 4)})
    assert misto.estimativa == pytest.approx(0.0) and misto.baixo < 0 < misto.alto
    assert est.bootstrap_diferenca({"a": (1, 4, 0, 0)}).estimativa is None


def test_razao_de_chances_com_woolf_e_correcao_de_celula_zero():
    rc = est.razao_de_chances(10, 5, 5, 10)
    erro = math.sqrt(1 / 10 + 1 / 5 + 1 / 5 + 1 / 10)
    assert rc.razao == pytest.approx(4.0) and rc.n == 30 and not rc.corrigida
    assert rc.baixo == pytest.approx(math.exp(math.log(4) - est.Z95 * erro))
    assert rc.alto == pytest.approx(math.exp(math.log(4) + est.Z95 * erro))
    zero = est.razao_de_chances(0, 5, 5, 10)
    assert zero.corrigida and zero.razao == pytest.approx((0.5 * 10.5) / (5.5 * 5.5))
    # Linha ou coluna inteira vazia: a tabela não informa associação.
    assert est.razao_de_chances(0, 0, 5, 10).razao is None
    assert est.razao_de_chances(0, 0, 0, 0).n == 0


def test_media_movel_espera_a_janela_e_reinicia_na_quebra():
    pontos = [(1, 2), (1, 2), (2, 2), None, (0, 2), (2, 2), (2, 2)]
    media = est.media_movel(pontos, janela=3)
    assert media[:2] == [None, None]
    assert media[2] == pytest.approx((4 / 6, 4, 6))
    assert media[3] is None and media[4] is None and media[5] is None  # a quebra reinicia a contagem
    assert media[6] == pytest.approx((4 / 6, 4, 6))
    assert est.media_movel([(0, 0)] * 3, janela=3) == [None, None, None]
    with pytest.raises(ValueError):
        est.media_movel([], janela=0)
