"""Higienizador da saída (decisão 34): e-mail e telefone nunca saem por relatório, CSV, status nem log."""

import logging

import pytest

from conftest import AGORA
from motim_crawler import contatos
from motim_crawler.higiene import MARCA_EMAIL, MARCA_TELEFONE, higienizar, registrador
from test_cowork import _arquivo, _gerar, _pessoa, _rodar

EMAIL = "fulana.sintetica@exemplo.invalid"
TELEFONE = "+5511987654321"


@pytest.mark.parametrize("texto, esperado", [
    (f"contato {EMAIL} ok", f"contato {MARCA_EMAIL} ok"),
    (f"tel {TELEFONE}.", f"tel {MARCA_TELEFONE}."),
    ("tel (11) 98765-4321", f"tel {MARCA_TELEFONE}"),
    ("tel 11 98765-4321", f"tel {MARCA_TELEFONE}"),
    ("+44 20 7946 0958", MARCA_TELEFONE),
])
def test_mascara_email_e_telefone(texto, esperado):
    assert higienizar(texto) == esperado


@pytest.mark.parametrize("texto", [
    "contato 12345678901 criado",                 # id do HubSpot: dígitos colados ficam
    "sha256 1234567890abcdef0011",                # hash
    "início 2026-11-16T10:00:00Z; fim 2026-11-16T10:01:00Z",
    "linhas lidas=1200 novas=3 rodada 00042",
    "",
])
def test_nao_estraga_id_hash_data_nem_contagem(texto):
    assert higienizar(texto) == texto


def test_filtro_de_log_mascara_a_mensagem_formatada(caplog):
    log = registrador("motim_crawler.teste_higiene")
    with caplog.at_level(logging.INFO, logger="motim_crawler.teste_higiene"):
        log.info("vazou %s e %s", EMAIL, TELEFONE)
    assert EMAIL not in caplog.text and TELEFONE not in caplog.text
    assert f"vazou {MARCA_EMAIL} e {MARCA_TELEFONE}" in caplog.text
    # Registrar de novo não duplica o filtro.
    assert registrador("motim_crawler.teste_higiene").filters.count(log.filters[0]) == 1


def test_loggers_do_pacote_tem_o_filtro():
    from motim_crawler.brave import cliente as brave
    from motim_crawler.hubspot import abordagem, cliente, exclusoes
    for modulo in (brave, abordagem, cliente, exclusoes):
        assert any(type(f).__name__ == "FiltroHigiene" for f in modulo.log.filters), modulo.__name__


def test_csv_do_cowork_e_status_nunca_levam_o_contato(caminho_banco, conn):
    # Pessoa da lista do dia com e-mail e telefone guardados, e um e-mail digitado no cargo.
    for i in range(3):
        _pessoa(conn, f"novo-{i}", nota=i, cargo=f"Diretora, fale em {i}@cargo.invalid ou (11) 98765-432{i}")
        contatos.gravar(conn, f"novo-{i}", "email", f"novo-{i}@exemplo.invalid", "export_gaba_conexoes",
                        AGORA[:10], None)
        contatos.gravar(conn, f"novo-{i}", "telefone", f"+55119876543{i}0", "export_gaba_mensagens", AGORA[:10], None)
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0
    planilha = _arquivo(caminho_banco).read_text(encoding="utf-8-sig")
    codigo, status = _rodar(caminho_banco, "status")
    assert codigo == 0 and "3 e-mail(s), 3 telefone(s)" in status
    for saida in (planilha, texto, status):
        assert "@" not in saida
        assert "98765" not in saida and "+5511" not in saida
    assert MARCA_EMAIL in planilha and MARCA_TELEFONE in planilha
