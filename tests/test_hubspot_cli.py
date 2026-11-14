"""CLI do HubSpot: sincronizar-exclusoes e abordado --criar-no-hubspot."""

import pytest

from conftest import AGORA
from hubspot_falso import TOKEN_FALSO, HubSpotFalso, empresa, erro_hubspot
from motim_crawler.cli import main
from test_fila import _no_banco


def _conta() -> HubSpotFalso:
    return HubSpotFalso(empresas=[empresa(i, f"Empresa {i}", lifecyclestage="customer" if i == 1 else "lead")
                                  for i in range(1, 26)], tamanho_pagina=10)


def _rodar(caminho, relogio, saida, *args, transporte=None):
    return main(["--db", str(caminho), *args], relogio=relogio, saida=saida,
                transporte_hubspot=transporte, dormir=lambda s: None)


def _pessoa(conn):
    pid = _no_banco(conn, nome="Fulana Sintética", empresa="Empresa Zeta", cargo="CFO")
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', 'fulana-sintetica', 1, 'manual', ?)", (pid, AGORA))
    return pid


# sincronizar-exclusoes

def test_sincronizar_simula_por_padrao_e_mostra_totais(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    hs = _conta()
    assert _rodar(caminho_banco, relogio, saida, "hubspot", "sincronizar-exclusoes", transporte=hs) == 0
    texto = saida.getvalue()
    assert "[simulação] empresas lidas: 25" in texto and "cliente=1" in texto and "nada gravado" in texto
    assert conn.execute("SELECT count(*) FROM sincronizacoes_exclusoes").fetchone()[0] == 0
    assert {r.metodo for r in hs.requisicoes} == {"GET"}
    assert TOKEN_FALSO not in texto and "Empresa 1" not in texto


def test_sincronizar_grava_com_apply_e_destrava_a_fila(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    pid = _no_banco(conn, empresa="Empresa Zeta", sincronizar=False)
    assert _rodar(caminho_banco, relogio, saida, "status") == 0
    assert "FILA BLOQUEADA: exclusoes_ausentes" in saida.getvalue()
    assert _rodar(caminho_banco, relogio, saida, "hubspot", "sincronizar-exclusoes", "--apply",
                  transporte=_conta()) == 0
    assert "exclusões do HubSpot gravadas" in saida.getvalue()
    assert conn.execute("SELECT sincronizada_em, empresas_lidas FROM sincronizacoes_exclusoes").fetchone()[:] == (AGORA, 25)
    saida.truncate(0)
    saida.seek(0)
    assert _rodar(caminho_banco, relogio, saida, "status") == 0
    assert "BLOQUEADA" not in saida.getvalue() and "fila de abordagem (direito_usp): 1" in saida.getvalue()
    assert pid


def test_sincronizar_sem_token_falha_sem_chamar(caminho_banco, relogio, saida):
    hs = _conta()
    assert _rodar(caminho_banco, relogio, saida, "hubspot", "sincronizar-exclusoes", "--apply", transporte=hs) == 1
    assert "MOTIM_HUBSPOT_TOKEN" in saida.getvalue()
    assert hs.requisicoes == []


@pytest.mark.parametrize("apply", [False, True])
def test_sincronizar_com_falha_nao_grava(caminho_banco, conn, relogio, saida, monkeypatch, apply):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    hs = _conta()
    hs.antes = lambda req: erro_hubspot(401, "INVALID_AUTHENTICATION") if "after=10" in req.url else None
    extra = ["--apply"] if apply else []
    assert _rodar(caminho_banco, relogio, saida, "hubspot", "sincronizar-exclusoes", *extra, transporte=hs) == 1
    assert "ErroConta" in saida.getvalue() and TOKEN_FALSO not in saida.getvalue()
    assert conn.execute("SELECT count(*) FROM sincronizacoes_exclusoes").fetchone()[0] == 0


def test_sincronizar_abaixo_do_piso_falha(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    hs = _conta()
    hs.empresas = hs.empresas[:3]
    assert _rodar(caminho_banco, relogio, saida, "hubspot", "sincronizar-exclusoes", "--apply", transporte=hs) == 1
    assert "piso" in saida.getvalue()


def test_config_invalida_falha(caminho_banco, relogio, saida, tmp_path):
    (tmp_path / "h.toml").write_text("[exclusoes]\n", encoding="utf-8")
    assert _rodar(caminho_banco, relogio, saida, "--config-hubspot", str(tmp_path / "h.toml"), "status") == 1
    assert "configuração do HubSpot" in saida.getvalue()


# abordado --criar-no-hubspot

def _abordado(caminho, relogio, saida, pid, *extra, transporte=None):
    return _rodar(caminho, relogio, saida, "abordado", "--pessoa", str(pid), "--lista", "direito_usp",
                  "--criar-no-hubspot", *extra, transporte=transporte)


def test_dry_run_da_abordagem_nao_faz_nenhuma_chamada(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    assert _abordado(caminho_banco, relogio, saida, pid, transporte=hs) == 0
    texto = saida.getvalue()
    assert hs.requisicoes == []
    assert "nenhuma chamada feita" in texto
    assert "firstname, lastname, company, jobtitle, hs_linkedin_url" in texto
    assert "pipeline 930425192, estágio 1427905126" in texto
    # Só nomes de propriedade: nenhum dado da pessoa na saída.
    assert "Fulana" not in texto and "fulana-sintetica" not in texto
    assert conn.execute("SELECT count(*) FROM hubspot_abordagens").fetchone()[0] == 0
    assert conn.execute("SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] is None


def test_dry_run_da_abordagem_nem_exige_token(caminho_banco, conn, relogio, saida):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    assert _abordado(caminho_banco, relogio, saida, pid, transporte=hs) == 0
    assert hs.requisicoes == []


def test_abordagem_com_apply_cria_e_grava(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    assert _abordado(caminho_banco, relogio, saida, pid, "--apply", transporte=hs) == 0
    texto = saida.getvalue()
    assert "abordagem gravada" in texto and "(criado)" in texto
    assert (len(hs.contatos), len(hs.negocios)) == (1, 1)
    assert conn.execute("SELECT hubspot_id FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] == hs.contatos[0]["id"]
    assert "Fulana" not in texto and TOKEN_FALSO not in texto
    # De novo: recusado pela janela de reabordagem, sem chamada nova.
    antes = len(hs.requisicoes)
    assert _abordado(caminho_banco, relogio, saida, pid, "--apply", transporte=hs) == 1
    assert "ja_abordado" in saida.getvalue() and len(hs.requisicoes) == antes


def test_abordagem_com_apply_sem_token_nao_grava(caminho_banco, conn, relogio, saida):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    assert _abordado(caminho_banco, relogio, saida, pid, "--apply", transporte=hs) == 1
    assert "MOTIM_HUBSPOT_TOKEN" in saida.getvalue()
    assert hs.requisicoes == []
    assert conn.execute("SELECT count(*) FROM hubspot_abordagens").fetchone()[0] == 0


def test_abordagem_com_erro_do_hubspot_avisa_que_da_para_retomar(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    hs.antes = lambda req: erro_hubspot(500) if req.url.endswith("/crm/v3/objects/deals") else None
    assert _abordado(caminho_banco, relogio, saida, pid, "--apply", transporte=hs) == 1
    assert "retomar" in saida.getvalue()
    hs.antes = None
    assert _abordado(caminho_banco, relogio, saida, pid, "--apply", transporte=hs) == 0
    assert (len(hs.contatos), len(hs.negocios)) == (1, 1)
    assert "(retomada)" in saida.getvalue()


def test_abordagem_recusa_sem_exclusoes(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_HUBSPOT_TOKEN", TOKEN_FALSO)
    pid = _pessoa(conn)
    conn.execute("DELETE FROM sincronizacoes_exclusoes")
    hs = HubSpotFalso()
    for extra in ([], ["--apply"]):
        assert _abordado(caminho_banco, relogio, saida, pid, *extra, transporte=hs) == 1
    assert "exclusoes_ausentes" in saida.getvalue() and hs.requisicoes == []


def test_hubspot_id_e_criar_no_hubspot_sao_exclusivos(caminho_banco, relogio, saida):
    with pytest.raises(SystemExit) as exc:
        _rodar(caminho_banco, relogio, saida, "abordado", "--pessoa", "1", "--lista", "direito_usp",
               "--hubspot-id", "1", "--criar-no-hubspot")
    assert exc.value.code == 2
