"""Abordagem: marcar_abordado (pura), gravação e comando abordado da CLI."""

from datetime import datetime, timedelta

import pytest

from conftest import AGORA, MOMENTO
from motim_crawler.abordagem import AbordagemRecusada, gravar_abordagem, marcar_abordado
from motim_crawler.cli import main
from motim_crawler.fila import LISTA_DIREITO_USP, carregar_para_fila, fila_de_abordagem
from motim_crawler.motivos import Motivo, Status
from test_fila import BOA, _com, _no_banco


def test_marca_quem_esta_confirmado_e_elegivel():
    a = marcar_abordado(BOA, LISTA_DIREITO_USP, " hs-1 ", MOMENTO)
    assert (a.lista, a.hubspot_id, a.abordado_em) == ("direito_usp", "hs-1", AGORA)


@pytest.mark.parametrize("status", [s for s in Status if s != Status.CONFIRMADO])
def test_recusa_quem_nao_esta_confirmado(status):
    with pytest.raises(AbordagemRecusada, match="só confirmado"):
        marcar_abordado(_com(status_lista=status), LISTA_DIREITO_USP, "hs-1", MOMENTO)


@pytest.mark.parametrize("mudancas, motivo", [
    ({"exclusoes": frozenset({Motivo.PEDIU_NAO_ABORDAR})}, Motivo.PEDIU_NAO_ABORDAR),
    ({"cargo_conferido_em": None}, Motivo.CARGO_DESATUALIZADO),
    ({"abordagens": (MOMENTO - timedelta(days=30),)}, Motivo.JA_ABORDADO),
])
def test_recusa_quem_nao_esta_elegivel(mudancas, motivo):
    with pytest.raises(AbordagemRecusada) as exc:
        marcar_abordado(_com(**mudancas), LISTA_DIREITO_USP, "hs-1", MOMENTO)
    assert exc.value.motivo == motivo


def test_reabordagem_depois_da_janela_vale():
    pessoa = _com(abordagens=(MOMENTO - timedelta(days=181),))
    assert marcar_abordado(pessoa, LISTA_DIREITO_USP, "hs-1", MOMENTO).hubspot_id == "hs-1"


def test_recusa_id_vazio_e_data_sem_fuso():
    with pytest.raises(AbordagemRecusada, match="vazio"):
        marcar_abordado(BOA, LISTA_DIREITO_USP, "   ", MOMENTO)
    with pytest.raises(ValueError, match="fuso"):
        marcar_abordado(BOA, LISTA_DIREITO_USP, "hs-1", datetime(2026, 11, 13, 12, 0, 0))


def test_gravar_abordagem_grava_id_data_e_transicao(conn, relogio):
    pid = _no_banco(conn)
    abordagem = marcar_abordado(carregar_para_fila(conn, pid, LISTA_DIREITO_USP), LISTA_DIREITO_USP, "hs-1", MOMENTO)
    gravar_abordagem(conn, pid, abordagem)
    linha = conn.execute("SELECT status, abordado_em, hubspot_id FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    assert tuple(linha) == ("confirmado", AGORA, "hs-1")
    ident = conn.execute("SELECT pessoa_id, fonte FROM identificadores WHERE tipo = 'hubspot' AND valor = 'hs-1'").fetchone()
    assert tuple(ident) == (pid, "hubspot")
    transicao = conn.execute("SELECT evento, de, para, hubspot_id FROM transicoes_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    assert tuple(transicao) == ("abordagem", "confirmado", "confirmado", "hs-1")
    # Abordado sai da fila.
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []


def test_gravar_recusa_id_de_outra_pessoa_sem_gravar_nada(conn):
    a, b = _no_banco(conn), _no_banco(conn)
    gravar_abordagem(conn, a, marcar_abordado(carregar_para_fila(conn, a, LISTA_DIREITO_USP), LISTA_DIREITO_USP,
                                              "hs-1", MOMENTO))
    abordagem_b = marcar_abordado(carregar_para_fila(conn, b, LISTA_DIREITO_USP), LISTA_DIREITO_USP, "hs-1", MOMENTO)
    with pytest.raises(AbordagemRecusada, match="outra|pessoa"):
        gravar_abordagem(conn, b, abordagem_b)
    assert conn.execute("SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ?", (b,)).fetchone()[0] is None
    assert not conn.in_transaction


def test_gravar_recusa_quem_nao_esta_confirmado_no_banco(conn):
    pid = _no_banco(conn, status_lista="qualificado")
    abordagem = marcar_abordado(BOA, LISTA_DIREITO_USP, "hs-1", MOMENTO)
    with pytest.raises(AbordagemRecusada, match="não está confirmada"):
        gravar_abordagem(conn, pid, abordagem)
    assert conn.execute("SELECT count(*) FROM identificadores WHERE tipo = 'hubspot'").fetchone()[0] == 0


# CLI

def _abordado(caminho, relogio, saida, *extra):
    return main(["--db", str(caminho), "abordado", *extra], relogio=relogio, saida=saida)


def test_cli_abordado_simula_por_padrao(caminho_banco, conn, relogio, saida):
    pid = _no_banco(conn)
    assert _abordado(caminho_banco, relogio, saida, "--pessoa", str(pid), "--lista", "direito_usp",
                     "--hubspot-id", "hs-1") == 0
    assert "[simulação] gravaria" in saida.getvalue()
    assert conn.execute("SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] is None
    assert conn.execute("SELECT count(*) FROM identificadores WHERE tipo = 'hubspot'").fetchone()[0] == 0


def test_cli_abordado_grava_com_apply(caminho_banco, conn, relogio, saida):
    pid = _no_banco(conn)
    assert _abordado(caminho_banco, relogio, saida, "--pessoa", str(pid), "--lista", "direito_usp",
                     "--hubspot-id", "hs-1", "--apply") == 0
    assert "abordagem gravada" in saida.getvalue()
    assert conn.execute("SELECT abordado_em, hubspot_id FROM pessoa_lista WHERE pessoa_id = ?",
                        (pid,)).fetchone()[:] == (AGORA, "hs-1")


@pytest.mark.parametrize("apply", [False, True])
def test_cli_abordado_recusa_nao_elegivel(caminho_banco, conn, relogio, saida, apply):
    pid = _no_banco(conn, status_lista="qualificado")
    extra = ["--apply"] if apply else []
    assert _abordado(caminho_banco, relogio, saida, "--pessoa", str(pid), "--lista", "direito_usp",
                     "--hubspot-id", "hs-1", *extra) == 1
    assert "RECUSADO" in saida.getvalue()
    assert conn.execute("SELECT count(*) FROM transicoes_lista").fetchone()[0] == 0


def test_cli_abordado_pessoa_fora_da_lista(caminho_banco, relogio, saida):
    assert _abordado(caminho_banco, relogio, saida, "--pessoa", "999", "--lista", "direito_usp",
                     "--hubspot-id", "hs-1", "--apply") == 1
    assert "fora da lista" in saida.getvalue()


def test_cli_abordado_exige_os_tres_argumentos(caminho_banco, relogio, saida):
    with pytest.raises(SystemExit) as exc:
        _abordado(caminho_banco, relogio, saida, "--pessoa", "1", "--lista", "direito_usp")
    assert exc.value.code == 2
