"""Aplicador das migrações do Postgres (migracoes_pg/), contra um Postgres descartável local.

Os testes que precisam de banco usam o servidor de tests/pg_descartavel.py e
são pulados sem psycopg ou sem os binários do Postgres. Nenhum fala com o
Supabase.
"""

from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

from motim_crawler import pg_migracoes
from motim_crawler.banco import ErroBanco
from motim_crawler.pg_migracoes import ErroMigracaoPg

RAIZ = Path(__file__).resolve().parents[1]


@pytest.fixture
def pasta(tmp_path: Path) -> Path:
    """Cópia de migracoes_pg/ que o teste pode mexer."""
    destino = tmp_path / "migracoes_pg"
    shutil.copytree(pg_migracoes.PASTA_PADRAO, destino)
    return destino


@pytest.fixture
def banco_vazio(pg_servidor):
    nome = pg_servidor.banco_novo()
    conexao = pg_servidor.conectar(nome)
    yield conexao
    conexao.close()


def _versoes(conn) -> list[tuple]:
    return conn.execute("select numero, nome, sha256 from banco_central.versao_esquema order by numero").fetchall()


def _objetos(conn) -> int:
    return conn.execute("select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace "
                        "where n.nspname = 'banco_central'").fetchone()[0]


# Sem banco


def test_listar_numera_em_ordem_e_calcula_o_sha256():
    migracoes = pg_migracoes.listar()
    assert [m.nome for m in migracoes] == ["0001_banco_central_v1", "0002_crawler_operacao"]
    for m in migracoes:
        assert m.sha256 == hashlib.sha256(m.caminho.read_bytes()).hexdigest()
    assert pg_migracoes.PASTA_PADRAO == RAIZ / "migracoes_pg"


def test_listar_recusa_buraco_na_sequencia(pasta: Path):
    (pasta / "0004_pulou.sql").write_text("select 1;", encoding="utf-8")
    with pytest.raises(ErroMigracaoPg, match="fora de sequência"):
        pg_migracoes.listar(pasta)


def test_listar_recusa_nome_fora_do_padrao(pasta: Path):
    (pasta / "0003-Nome Ruim.sql").write_text("select 1;", encoding="utf-8")
    with pytest.raises(ErroMigracaoPg, match="fora do padrão"):
        pg_migracoes.listar(pasta)


def test_erro_do_aplicador_e_erro_de_banco():
    # A CLI do crawler sai com código 3 em ErroBanco.
    assert issubclass(ErroMigracaoPg, ErroBanco)


def test_ddl_da_tabela_de_versao_e_o_mesmo_da_0002():
    texto = (pg_migracoes.PASTA_PADRAO / "0002_crawler_operacao.sql").read_text(encoding="utf-8")
    assert pg_migracoes.DDL_VERSAO in texto


def test_conferir_recusa_migracao_editada_e_migracao_que_a_pasta_nao_tem():
    migracoes = pg_migracoes.listar()
    primeira = migracoes[0]
    with pytest.raises(ErroMigracaoPg, match="foi editada"):
        pg_migracoes.conferir({1: (primeira.nome, "0" * 64)}, migracoes)
    with pytest.raises(ErroMigracaoPg, match="a pasta não tem"):
        pg_migracoes.conferir({9: ("0009_x", "0" * 64)}, migracoes)
    with pytest.raises(ErroMigracaoPg, match="o banco tem"):
        pg_migracoes.conferir({1: ("0001_outro_nome", primeira.sha256)}, migracoes)
    assert pg_migracoes.conferir({1: (primeira.nome, primeira.sha256)}, migracoes) == migracoes[1:]


def test_main_listar_mostra_o_sha256(capsys):
    assert pg_migracoes.main(["listar"]) == 0
    saida = capsys.readouterr().out
    for m in pg_migracoes.listar():
        assert f"{m.sha256}  {m.caminho.name}" in saida


def test_main_aplicar_sem_url_nao_conecta(capsys, monkeypatch):
    monkeypatch.delenv(pg_migracoes.VARIAVEL_URL, raising=False)
    assert pg_migracoes.main(["aplicar", "--apply"]) == 2
    assert pg_migracoes.VARIAVEL_URL in capsys.readouterr().err


def test_o_pacote_funciona_sem_psycopg():
    # psycopg é extra opcional: o aplicador e a CLI importam sem ele.
    codigo = ("import sys; sys.modules['psycopg'] = None; "
              "import motim_crawler.pg_migracoes, motim_crawler.cli; "
              "assert len(motim_crawler.pg_migracoes.listar()) >= 2")
    ambiente = {**os.environ, "PYTHONPATH": str(RAIZ / "src")}
    subprocess.run([sys.executable, "-c", codigo], check=True, cwd=RAIZ, env=ambiente)


# Com banco


def test_as_duas_migracoes_aplicam_do_zero(banco_vazio):
    assert pg_migracoes.aplicar_pendentes(banco_vazio) == [1, 2]
    esperado = [(m.numero, m.nome, m.sha256) for m in pg_migracoes.listar()]
    assert _versoes(banco_vazio) == esperado
    assert pg_migracoes.pendentes(banco_vazio) == []


def test_aplicar_de_novo_nao_faz_nada(banco_vazio):
    pg_migracoes.aplicar_pendentes(banco_vazio)
    antes = (_versoes(banco_vazio), _objetos(banco_vazio))
    assert pg_migracoes.aplicar_pendentes(banco_vazio) == []
    assert (_versoes(banco_vazio), _objetos(banco_vazio)) == antes


def test_migracao_aplicada_e_editada_e_recusada(banco_vazio, pasta: Path):
    pg_migracoes.aplicar_pendentes(banco_vazio, pasta)
    arquivo = pasta / "0001_banco_central_v1.sql"
    arquivo.write_text(arquivo.read_text(encoding="utf-8") + "\n-- editada depois de aplicada\n", encoding="utf-8")
    with pytest.raises(ErroMigracaoPg, match="foi editada: 0001_banco_central_v1.sql"):
        pg_migracoes.aplicar_pendentes(banco_vazio, pasta)
    with pytest.raises(ErroMigracaoPg, match="foi editada"):
        pg_migracoes.pendentes(banco_vazio, pasta)


def test_migracao_nova_entra_depois_das_aplicadas(banco_vazio, pasta: Path):
    pg_migracoes.aplicar_pendentes(banco_vazio, pasta)
    (pasta / "0003_teste.sql").write_text("create table banco_central.so_teste (id integer);", encoding="utf-8")
    assert pg_migracoes.aplicar_pendentes(banco_vazio, pasta) == [3]
    assert [v[0] for v in _versoes(banco_vazio)] == [1, 2, 3]


def test_falha_no_meio_desfaz_o_arquivo_inteiro(banco_vazio, pasta: Path):
    pg_migracoes.aplicar_pendentes(banco_vazio, pasta)
    (pasta / "0003_quebrada.sql").write_text(
        "create table banco_central.metade (id integer);\nselect * from banco_central.nao_existe;", encoding="utf-8")
    with pytest.raises(Exception, match="nao_existe"):
        pg_migracoes.aplicar_pendentes(banco_vazio, pasta)
    assert banco_vazio.execute("select to_regclass('banco_central.metade')").fetchone()[0] is None
    assert [v[0] for v in _versoes(banco_vazio)] == [1, 2]


def test_esquema_feito_a_mao_so_entra_adotando_a_base(banco_vazio):
    # Como em produção: o banco_central já existe, montado sem o aplicador.
    base = pg_migracoes.listar()[0]
    banco_vazio.execute(base.sql)
    with pytest.raises(ErroMigracaoPg, match="adotar_base"):
        pg_migracoes.aplicar_pendentes(banco_vazio)
    assert pg_migracoes.aplicar_pendentes(banco_vazio, adotar_base=True) == [1, 2]
    assert [v[0] for v in _versoes(banco_vazio)] == [1, 2]
    assert banco_vazio.execute("select to_regclass('banco_central.fontes') is not null").fetchone()[0]


def test_adotar_base_recusa_esquema_que_nao_confere(banco_vazio):
    banco_vazio.execute("create schema banco_central; create table banco_central.pessoas (id bigint)")
    with pytest.raises(ErroMigracaoPg, match="faltam"):
        pg_migracoes.aplicar_pendentes(banco_vazio, adotar_base=True)
    assert banco_vazio.execute("select to_regclass('banco_central.versao_esquema')").fetchone()[0] is None


def test_0002_para_se_o_dado_existente_nao_cumpre_a_regra_nova(banco_vazio):
    base = pg_migracoes.listar()[0]
    banco_vazio.execute(base.sql)
    banco_vazio.execute("insert into banco_central.listas (codigo, nome, tipo) values ('lista_x', 'X', 'afinidade')")
    banco_vazio.execute("insert into banco_central.pessoas (chave, nome) values ('linkedin:pessoa-ficticia', 'Pessoa Fictícia')")
    banco_vazio.execute("insert into banco_central.pessoa_lista (pessoa_id, lista_id, abordado_em) "
                        "select p.id, l.id, now() from banco_central.pessoas p, banco_central.listas l")
    with pytest.raises(Exception, match="abordado_em sem hubspot_id"):
        pg_migracoes.aplicar_pendentes(banco_vazio, adotar_base=True)
    # A 0001 foi registrada (transação própria); da 0002, nada ficou.
    assert [v[0] for v in _versoes(banco_vazio)] == [1]
    assert banco_vazio.execute("select to_regclass('banco_central.fontes')").fetchone()[0] is None


def test_0002_aceita_fonte_antiga_fora_do_catalogo(banco_vazio):
    # A chave estrangeira de fonte é not valid: a linha antiga fica, e a carga que não muda a fonte dela segue.
    base = pg_migracoes.listar()[0]
    banco_vazio.execute(base.sql)
    banco_vazio.execute("insert into banco_central.pessoas (chave, nome) values ('linkedin:pessoa-ficticia', 'Pessoa Fictícia')")
    banco_vazio.execute("insert into banco_central.sinais (pessoa_id, tipo, fonte) "
                        "select id, 'outro', 'planilha_antiga' from banco_central.pessoas")
    assert pg_migracoes.aplicar_pendentes(banco_vazio, adotar_base=True) == [1, 2]
    banco_vazio.execute("update banco_central.sinais set valor = 'x'")
    assert banco_vazio.execute("select status from banco_central.pessoas").fetchall() == [(None,)]
    with pytest.raises(Exception, match="sinais_fonte_fkey"):
        banco_vazio.execute("alter table banco_central.sinais validate constraint sinais_fonte_fkey")
