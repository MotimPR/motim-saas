import hashlib

import pytest

from conftest import AGORA, SEGREDO_TESTE
from motim_crawler import banco
from motim_crawler.lapide import VERSAO_HASH_LAPIDE, SegredoAusente, hash_chave


def test_hmac_e_nao_hash_simples():
    h = hash_chave("linkedin_slug", "fulana-exemplo", SEGREDO_TESTE)
    assert len(h) == 64
    # Um dicionário de slugs com sha256 simples não acha a lápide.
    for candidato in ("fulana-exemplo", "linkedin_slug:fulana-exemplo", "v1|linkedin_slug:fulana-exemplo"):
        assert h != hashlib.sha256(candidato.encode()).hexdigest()


def test_segredo_diferente_da_hash_diferente():
    assert hash_chave("linkedin_slug", "x", b"um") != hash_chave("linkedin_slug", "x", b"outro")


def test_sem_segredo_falha():
    with pytest.raises(SegredoAusente):
        hash_chave("linkedin_slug", "x", None)
    with pytest.raises(SegredoAusente):
        hash_chave("linkedin_slug", "x", b"")


def test_versao_gravada_na_linha(conn):
    banco.gravar_lapide(conn, "linkedin_slug", "slug-x", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    linha = conn.execute("SELECT chave_hash, versao_hash FROM lapides").fetchone()
    assert linha["versao_hash"] == VERSAO_HASH_LAPIDE
    assert linha["chave_hash"] == hash_chave("linkedin_slug", "slug-x", SEGREDO_TESTE)
    assert "slug-x" not in linha["chave_hash"]


def test_tem_lapide(conn):
    assert not banco.tem_lapide(conn, "linkedin_slug", "slug-x", None)  # sem lápides, sem segredo: ok
    banco.gravar_lapide(conn, "linkedin_slug", "slug-x", "eliminacao_lgpd", AGORA, SEGREDO_TESTE)
    assert banco.tem_lapide(conn, "linkedin_slug", "slug-x", SEGREDO_TESTE)
    assert not banco.tem_lapide(conn, "linkedin_slug", "slug-y", SEGREDO_TESTE)
    with pytest.raises(SegredoAusente):
        banco.tem_lapide(conn, "linkedin_slug", "slug-x", None)
