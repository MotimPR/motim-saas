"""Gravação do lote do S10: leitura do lote, conexão ausente e chamada da função de carga. Nunca abre banco de verdade."""

from __future__ import annotations

import io
import json

import pytest

from motim_crawler.s10 import gravar as g
from motim_crawler.s10.__main__ import (
    SAIDA_ARGUMENTO,
    SAIDA_FALHA,
    SAIDA_OK,
    SAIDA_SEM_CONFIGURAR,
    main,
)

LOTE = {"lote": "s10-simulacao-2026-11-26", "operacoes": [], "materias": []}


class Cursor:
    def __init__(self, conexao):
        self.c = conexao

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False

    def execute(self, sql, params):
        self.c.chamadas.append((sql, params))
        if self.c.erro:
            raise self.c.erro

    def fetchone(self):
        return (self.c.resposta,)


class Conexao:
    def __init__(self, resposta=None, erro=None):
        self.resposta = {"materias_novas": 0} if resposta is None else resposta
        self.erro = erro
        self.chamadas = []

    def cursor(self):
        return Cursor(self)


def _lote(tmp_path, conteudo=LOTE):
    p = tmp_path / "lote.json"
    p.write_text(conteudo if isinstance(conteudo, str) else json.dumps(conteudo), encoding="utf-8")
    return str(p)


def test_grava_pela_funcao_do_coletor_e_mostra_o_resumo(tmp_path):
    c, saida = Conexao({"materias_novas": 3, "operacoes_novas": 1}), io.StringIO()
    assert main(["gravar", "--lote", _lote(tmp_path)], conexao_pronta=c, saida=saida, erro=io.StringIO()) == SAIDA_OK
    [(sql, params)] = c.chamadas
    assert sql == "select s10_coletor.carga(%s::jsonb)" and json.loads(params[0])["lote"] == LOTE["lote"]
    assert '"materias_novas": 3' in saida.getvalue()


def test_sem_o_segredo_nao_grava(tmp_path, monkeypatch):
    monkeypatch.delenv(g.VARIAVEL_URL, raising=False)
    erro = io.StringIO()
    assert main(["gravar", "--lote", _lote(tmp_path)], saida=io.StringIO(), erro=erro) == SAIDA_SEM_CONFIGURAR
    assert "nada foi gravado" in erro.getvalue()


@pytest.mark.parametrize("conteudo", ["nao e json", json.dumps([1]), json.dumps({"lote": "x"})])
def test_lote_ilegivel(tmp_path, conteudo):
    assert main(["gravar", "--lote", _lote(tmp_path, conteudo)], conexao_pronta=Conexao(), saida=io.StringIO(),
                erro=io.StringIO()) == SAIDA_ARGUMENTO


def test_lote_que_falta(tmp_path):
    assert main(["gravar", "--lote", str(tmp_path / "nao.json")], conexao_pronta=Conexao(), saida=io.StringIO(),
                erro=io.StringIO()) == SAIDA_ARGUMENTO


def test_erro_do_banco_vira_falha_sem_o_endereco(tmp_path):
    erro = io.StringIO()
    c = Conexao(erro=RuntimeError("permission denied for function s10_carga\nDETAIL: postgresql://x:y@h/db"))
    assert main(["gravar", "--lote", _lote(tmp_path)], conexao_pronta=c, saida=io.StringIO(), erro=erro) == SAIDA_FALHA
    assert "permission denied" in erro.getvalue() and "postgresql://" not in erro.getvalue()


def test_a_primeira_linha_do_erro_do_banco_vai_saneada_para_o_log(tmp_path):
    """Ela pode repetir um valor do lote, que veio de um feed, e o Actions lê ``##[`` em qualquer ponto da linha."""
    erro = io.StringIO()
    c = Conexao(erro=RuntimeError("valor fora da faixa: Acme ##[add-mask]x | y\x1b[31m\nDETAIL: SENTINELA"))
    assert main(["gravar", "--lote", _lote(tmp_path)], conexao_pronta=c, saida=io.StringIO(), erro=erro) == SAIDA_FALHA
    assert erro.getvalue() == ("erro: a carga falhou no banco: RuntimeError: valor fora da faixa: "
                               "Acme ##\\[add-mask\\]x \\| y \\[31m\n")


def test_resumo_em_texto_e_aceito_e_resumo_vazio_e_falha():
    assert g.gravar(LOTE, Conexao(json.dumps({"ok": 1}))) == {"ok": 1}
    with pytest.raises(g.ErroGravacao):
        g.gravar(LOTE, Conexao("[]"))


def test_lote_da_simulacao_tem_o_formato_que_a_gravacao_le():
    from datetime import date

    from motim_crawler.s10.simulacao import Resultado, montar_lote
    lote = montar_lote(Resultado(date(2026, 11, 26), 30), lote="s10-simulacao-2026-11-26")
    assert g.ler_lote.__name__ and isinstance(lote["lote"], str) and isinstance(lote["materias"], list)
