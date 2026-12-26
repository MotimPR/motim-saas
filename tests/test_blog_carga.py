"""O montador da carga dos textos antigos do blog (banco_central/cargas/blog), com um site inventado. O SQL é ensaiado no banco à parte."""

from __future__ import annotations

import importlib.util
import json
import re
import subprocess
from pathlib import Path

import pytest

ARQUIVO = Path(__file__).resolve().parents[1] / "banco_central/cargas/blog/monta_carga.py"
_spec = importlib.util.spec_from_file_location("monta_carga", ARQUIVO)
monta = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(monta)

POST = {"titulo": "Título", "tituloSeo": "Título curto", "descricao": "Descrição", "imagem": "", "publicado": "2025-03-10", "atualizado": "",
        "grupo": "grupo", "guia": "guia", "servico": "/servico/", "corpo": "<p>Olá,  “mundo” $$ 'a' 😀</p>\n", "faq": []}


def git(pasta, *args):
    return subprocess.run(["git", "-C", str(pasta), "-c", "user.name=t", "-c", "user.email=t@exemplo.test", *args],
                          check=True, capture_output=True).stdout.decode().strip()


@pytest.fixture
def site(tmp_path):
    """Um site com 21 posts, para dar dois arquivos."""
    pasta = tmp_path / "site"
    (pasta / monta.PASTA).mkdir(parents=True)
    for i in range(21):
        (pasta / monta.PASTA / f"texto-{i:02d}.json").write_bytes(json.dumps(POST, ensure_ascii=False).encode())
    git(pasta, "init", "-q")
    git(pasta, "config", "core.autocrlf", "false")
    git(pasta, "add", ".")
    git(pasta, "commit", "-q", "-m", "posts")
    return pasta


def rodar(site, saida, *mais, commit="HEAD"):
    return monta.principal(["--site", str(site), "--commit", commit, "--saida", str(saida), *mais])


def textos_do_sql(sql):
    return json.loads(re.search(r"\$(posts_\w+)\$(.*?)\$\1\$", sql, re.S).group(2))


def test_monta_em_lotes_com_o_sha_do_git_e_sem_campo_vazio(site, tmp_path, capsys):
    assert rodar(site, tmp_path / "s", "--todos") == 0
    arquivos = sorted((tmp_path / "s").glob("*.sql"))
    lotes = [textos_do_sql(a.read_text(encoding="utf-8")) for a in arquivos]
    assert [len(x) for x in lotes] == [20, 1]
    um = lotes[0][0]
    assert um["endereco"] == "texto-00"
    assert um["sha"] == git(site, "rev-parse", f"HEAD:{monta.PASTA}texto-00.json")
    assert um["campos"] == {"titulo": "Título", "titulo_seo": "Título curto", "descricao": "Descrição", "publicado": "2025-03-10",
                            "grupo": "grupo", "guia": "guia", "servico": "/servico/", "corpo": POST["corpo"]}
    # os dados saem só com ASCII; e a tela não mostra texto de post
    assert json.dumps(lotes[0], separators=(",", ":")) in arquivos[0].read_text(encoding="utf-8")
    assert "Olá" not in capsys.readouterr().out


def test_le_o_que_entrou_no_git_e_nao_a_pasta(site, tmp_path):
    (site / monta.PASTA / "texto-00.json").write_text('{"titulo": "Mudado na pasta"}', encoding="utf-8")
    (site / monta.PASTA / "so-na-pasta.json").write_text(json.dumps(POST), encoding="utf-8")
    assert rodar(site, tmp_path / "s", "--todos") == 0
    juntos = [t for a in (tmp_path / "s").glob("*.sql") for t in textos_do_sql(a.read_text(encoding="utf-8"))]
    assert len(juntos) == 21
    assert {t["campos"]["titulo"] for t in juntos} == {"Título"}


def test_so_os_enderecos_da_lista_na_ordem_dela(site, tmp_path):
    (tmp_path / "lista.txt").write_text("texto-07\ntexto-02\n", encoding="utf-8")
    assert rodar(site, tmp_path / "s", "--enderecos", str(tmp_path / "lista.txt")) == 0
    arquivo, = (tmp_path / "s").glob("*.sql")
    assert [t["endereco"] for t in textos_do_sql(arquivo.read_text(encoding="utf-8"))] == ["texto-07", "texto-02"]


@pytest.mark.parametrize("lista, motivo", [("texto-01 nao-existe", "fora do site: nao-existe"), ("texto-01 texto-01", "repetido"), ("", "vazia")])
def test_lista_errada_nao_monta_nada(site, tmp_path, capsys, lista, motivo):
    (tmp_path / "lista.txt").write_text(lista, encoding="utf-8")
    assert rodar(site, tmp_path / "s", "--enderecos", str(tmp_path / "lista.txt")) == 2
    assert motivo in capsys.readouterr().err
    assert not (tmp_path / "s").exists()


def test_campo_que_o_banco_nao_conhece_para_a_carga(site, tmp_path, capsys):
    (site / monta.PASTA / "texto-03.json").write_text(json.dumps(POST | {"novo": "x"}), encoding="utf-8")
    git(site, "commit", "-qam", "campo novo")
    assert rodar(site, tmp_path / "s", "--todos") == 2
    assert "texto-03: campo que o banco não conhece: novo" in capsys.readouterr().err


def test_cada_campo_do_site_vai_para_o_campo_certo_do_banco(site, tmp_path):
    faq = [{"pergunta": "P?", "resposta": "R"}]
    post = {"titulo": "1", "tituloSeo": "2", "descricao": "3", "resumo": "4", "corpo": "5", "imagem": "6", "imagemDescricao": "7", "grupo": "8",
            "guia": "9", "servico": "10", "autor": "11", "faq": faq, "publicado": "2025-03-10", "atualizado": "2026-04-17", "hora": "09:30"}
    (site / monta.PASTA / "texto-00.json").write_text(json.dumps(post), encoding="utf-8")
    git(site, "commit", "-qam", "todos os campos")
    assert rodar(site, tmp_path / "s", "--todos") == 0
    assert textos_do_sql((tmp_path / "s" / "carga-01.sql").read_text(encoding="utf-8"))[0]["campos"] == {
        "titulo": "1", "titulo_seo": "2", "descricao": "3", "resumo": "4", "corpo": "5", "imagem": "6", "imagem_descricao": "7", "grupo": "8",
        "guia": "9", "servico": "10", "autor": "11", "faq": faq, "publicado": "2025-03-10", "atualizado": "2026-04-17", "hora": "09:30"}


def test_a_saida_nao_fica_em_outro_clone(site, tmp_path, capsys):
    outro = tmp_path / "outro-clone"
    git(tmp_path, "init", "-q", str(outro))
    assert rodar(site, outro / "a" / "b", "--todos") == 2
    assert "fora de qualquer repositório" in capsys.readouterr().err
    assert not (outro / "a").exists()


def test_a_saida_nao_fica_no_repositorio_nem_por_cima_de_outra(site, tmp_path, capsys):
    dentro = ARQUIVO.parent / "saida-de-teste"
    assert rodar(site, dentro, "--todos") == 2
    assert not dentro.exists()
    (tmp_path / "s").mkdir()
    (tmp_path / "s" / "outra.txt").write_text("x", encoding="utf-8")
    assert rodar(site, tmp_path / "s", "--todos") == 2
    assert "pasta vazia" in capsys.readouterr().err


def test_commit_que_nao_existe(site, tmp_path, capsys):
    assert rodar(site, tmp_path / "s", "--todos", commit="nao-existe") == 2
    assert "nada foi montado" in capsys.readouterr().err
