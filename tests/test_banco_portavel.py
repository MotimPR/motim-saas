"""Camada de banco portável: o embrulho de conexão e a guarda contra SQL só do SQLite.

O resto do código fala com o banco só por ``banco.py`` (``Conexao``, ``Linha``,
``transacao``, ``simulacao`` e os erros próprios), com SQL que o Postgres
também aceita. A guarda daqui recusa ``sqlite3`` e as construções só do
SQLite fora de ``banco.py`` (as migrações SQLite são ``.sql`` e ficam fora).
"""

from __future__ import annotations

import ast
import json
import re
import sqlite3
from pathlib import Path

import pytest

from conftest import AGORA, SEGREDO_TESTE, inserir_consulta, inserir_pessoa
from motim_crawler import banco
from motim_crawler.banco import (
    ErroBanco,
    ErroDados,
    ErroIntegridade,
    ErroOperacional,
    Linha,
    mesclar_na_rodada,
    simulacao,
    transacao,
    traduzir_marcadores,
)

PACOTE = Path(banco.__file__).resolve().parent

# Guarda


# Nome de atributo de conexão ou cursor que só o sqlite3 tem.
ATRIBUTOS_SO_DO_SQLITE = {
    "lastrowid", "in_transaction", "executescript", "create_function", "create_aggregate", "row_factory",
    "backup", "iterdump", "total_changes", "isolation_level", "enable_load_extension",
}

# Construção de SQL só do SQLite, procurada nas strings do código (fora das docstrings).
SQL_SO_DO_SQLITE = {
    "INSERT OR IGNORE/REPLACE (use ON CONFLICT)": r"\bINSERT\s+OR\s+\w+",
    "REPLACE INTO": r"\bREPLACE\s+INTO\b",
    "funções JSON do SQLite (use ->> ou banco.mesclar_na_rodada)": r"\bjson(_[a-z_]+)?\s*\(",
    "PRAGMA": r"\bPRAGMA\b",
    "rowid": r"\b(rowid|_rowid_|oid)\b",
    "GLOB": r"\bGLOB\b",
    "BEGIN IMMEDIATE/EXCLUSIVE (use transacao(imediata=True))": r"\bBEGIN\s+(IMMEDIATE|EXCLUSIVE|DEFERRED)\b",
    "controle de transação à mão (use banco.transacao)": r"(?-i:^\s*(BEGIN|COMMIT|ROLLBACK)(\s+TRANSACTION)?\s*;?\s*$)",
    "tabela interna do SQLite": r"\bsqlite_[a-z_]+\b",
    "AUTOINCREMENT": r"\bAUTOINCREMENT\b",
    "max()/min() de dois argumentos (use CASE)": r"\b(max|min)\s*\([^()]*,",
    "funções de data do SQLite": r"(?<![.\w])(strftime|julianday|unixepoch)\s*\(|\bdatetime\s*\(\s*'now'",
    "funções só do SQLite": r"\b(ifnull|iif|instr|printf|group_concat|total|typeof|randomblob|zeroblob)\s*\(",
    "IS com valor (use IS DISTINCT FROM ou =)": r"\bIS\s+(NOT\s+)?\?",
}

# Exceções aceitas, com o motivo e o PR que tira cada uma.
EXCECOES = {
    ("brave/sondagem.py", "rowid"): "ordem de inserção de rodada_consulta; a coluna de ordem própria entra com o "
                                    "esquema Postgres (PR 2), porque pede migração",
}


def _docstrings(arvore: ast.AST) -> set[int]:
    ids = set()
    for no in ast.walk(arvore):
        if isinstance(no, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)) and no.body:
            primeiro = no.body[0]
            if isinstance(primeiro, ast.Expr) and isinstance(primeiro.value, ast.Constant):
                ids.add(id(primeiro.value))
    return ids


def achados(fonte: str, nome: str) -> list[tuple[str, int, str]]:
    """(arquivo, linha, o que achou) para cada uso de sqlite3 ou de SQL só do SQLite."""
    arvore = ast.parse(fonte)
    docs = _docstrings(arvore)
    saida: list[tuple[str, int, str]] = []
    for no in ast.walk(arvore):
        if isinstance(no, ast.Import) and any(a.name.split(".")[0] == "sqlite3" for a in no.names):
            saida.append((nome, no.lineno, "import sqlite3"))
        elif isinstance(no, ast.ImportFrom) and (no.module or "").split(".")[0] == "sqlite3":
            saida.append((nome, no.lineno, "import sqlite3"))
        elif isinstance(no, ast.Name) and no.id == "sqlite3":
            saida.append((nome, no.lineno, "sqlite3"))
        elif isinstance(no, ast.Attribute) and no.attr in ATRIBUTOS_SO_DO_SQLITE:
            saida.append((nome, no.lineno, f".{no.attr}"))
        elif isinstance(no, ast.Constant) and isinstance(no.value, str) and id(no) not in docs:
            for rotulo, padrao in SQL_SO_DO_SQLITE.items():
                if re.search(padrao, no.value, re.IGNORECASE | re.MULTILINE):
                    saida.append((nome, no.lineno, rotulo))
    return saida


def _arquivos_fora_do_banco() -> list[Path]:
    return sorted(p for p in PACOTE.rglob("*.py") if p.name != "banco.py" and "__pycache__" not in p.parts)


def test_nada_fora_do_banco_usa_sqlite3_nem_sql_so_do_sqlite():
    arquivos = _arquivos_fora_do_banco()
    assert len(arquivos) > 30
    proibidos = []
    usadas = set()
    for arquivo in arquivos:
        nome = arquivo.relative_to(PACOTE).as_posix()
        for achado in achados(arquivo.read_text(encoding="utf-8"), nome):
            chave = (nome, achado[2])
            if chave in EXCECOES:
                usadas.add(chave)
                continue
            proibidos.append(achado)
    assert proibidos == []
    # Exceção que deixou de ser usada sai da lista.
    assert usadas == set(EXCECOES)


@pytest.mark.parametrize("trecho, esperado", [
    ("import sqlite3", "import sqlite3"),
    ("from sqlite3 import Row", "import sqlite3"),
    ("def f(c): return c.lastrowid", ".lastrowid"),
    ("def f(c): return c.in_transaction", ".in_transaction"),
    ("def f(c): c.executescript('x')", ".executescript"),
    ("SQL = 'INSERT OR IGNORE INTO t VALUES (?)'", "INSERT OR IGNORE/REPLACE (use ON CONFLICT)"),
    ("SQL = \"SELECT json_extract(p, '$.a') FROM t\"", "funções JSON do SQLite (use ->> ou banco.mesclar_na_rodada)"),
    ("SQL = \"UPDATE t SET p = json_set(p, '$.a', json(?))\"",
     "funções JSON do SQLite (use ->> ou banco.mesclar_na_rodada)"),
    ("SQL = 'UPDATE r SET fim = max(?, inicio)'", "max()/min() de dois argumentos (use CASE)"),
    ("SQL = 'PRAGMA user_version'", "PRAGMA"),
    ("SQL = 'SELECT * FROM t ORDER BY rowid'", "rowid"),
    ("SQL = 'BEGIN IMMEDIATE'", "BEGIN IMMEDIATE/EXCLUSIVE (use transacao(imediata=True))"),
    ("SQL = 'COMMIT'", "controle de transação à mão (use banco.transacao)"),
    ("SQL = \"SELECT name FROM sqlite_master\"", "tabela interna do SQLite"),
    ("SQL = \"SELECT strftime('%Y', 'now')\"", "funções de data do SQLite"),
    ("SQL = 'SELECT ifnull(a, 0) FROM t'", "funções só do SQLite"),
    ("SQL = 'SELECT 1 FROM t WHERE a IS ?'", "IS com valor (use IS DISTINCT FROM ou =)"),
])
def test_a_guarda_pega_cada_construcao(trecho, esperado):
    assert esperado in [a[2] for a in achados(trecho, "exemplo.py")]


@pytest.mark.parametrize("trecho", [
    '"""Docstring que cita INSERT OR IGNORE e PRAGMA não conta."""',
    "x = max(1, 2)",
    "x = momento.strftime('%Y-%m-%d')",
    "SQL = 'SELECT coalesce(max(id), 0) FROM rodadas'",
    "SQL = \"SELECT 1 FROM rodadas WHERE parametros ->> 'ciclo' IS NOT NULL\"",
    "SQL = 'INSERT INTO t (a) VALUES (?) ON CONFLICT (a) DO NOTHING RETURNING id'",
    "SQL = 'UPDATE r SET fim = CASE WHEN ? > inicio THEN ? ELSE inicio END'",
    "SQL = 'SELECT 1 FROM t ORDER BY fim DESC NULLS LAST, id'",
])
def test_a_guarda_aceita_o_sql_portavel(trecho):
    assert achados(trecho, "exemplo.py") == []


# Linha


def _linha(conn, sql: str, parametros=()) -> Linha:
    linha = conn.execute(sql, parametros).fetchone()
    assert isinstance(linha, Linha)
    return linha


def test_linha_por_posicao_por_nome_e_como_mapa(conn):
    linha = _linha(conn, "SELECT 1 AS um, 'dois' AS Dois, NULL AS tres")
    assert linha[0] == 1 and linha[1] == "dois" and linha[2] is None
    assert linha["um"] == 1 and linha["dois"] == "dois" and linha["DOIS"] == "dois"
    assert linha[-1] is None and linha[0:2] == (1, "dois")
    assert linha.keys() == ["um", "Dois", "tres"]
    assert tuple(linha) == (1, "dois", None) and len(linha) == 3
    assert dict(linha) == {"um": 1, "Dois": "dois", "tres": None}
    um, dois, tres = linha
    assert (um, dois, tres) == (1, "dois", None)
    with pytest.raises(IndexError):
        linha["quatro"]


def test_linha_com_nome_repetido_vale_a_primeira_coluna(conn):
    assert _linha(conn, "SELECT 1 AS x, 2 AS x")["x"] == 1


def test_linha_compara_por_colunas_e_valores(conn):
    a = _linha(conn, "SELECT 1 AS x")
    assert a == _linha(conn, "SELECT 1 AS x")
    assert a != _linha(conn, "SELECT 1 AS y")
    assert a != (1,)
    assert hash(a) == hash(_linha(conn, "SELECT 1 AS x"))


# Erros próprios


def test_restricao_violada_sai_como_erro_integridade_com_a_mensagem_do_banco(conn):
    with pytest.raises(ErroIntegridade, match="CHECK") as info:
        conn.execute("INSERT INTO pessoas (nota, criado_em, atualizado_em) VALUES (101, ?, ?)", (AGORA, AGORA))
    assert isinstance(info.value, ErroDados)
    assert isinstance(info.value.__cause__, sqlite3.IntegrityError)


def test_sql_recusado_sai_como_erro_operacional(conn):
    with pytest.raises(ErroOperacional, match="no such table"):
        conn.execute("SELECT * FROM tabela_que_nao_existe")


def test_abertura_errada_continua_erro_banco(tmp_path):
    with pytest.raises(ErroBanco, match="não encontrado"):
        banco.abrir(tmp_path / "nao_existe.db", segredo=SEGREDO_TESTE)


def test_sqlite_velho_demais_e_recusado_com_aviso():
    with pytest.raises(ErroBanco, match="3.37.2 é velho demais"):
        banco.conferir_versao_sqlite((3, 37, 2))
    banco.conferir_versao_sqlite(banco.SQLITE_MINIMO)


# transacao


def _pessoas(conn) -> int:
    return conn.execute("SELECT count(*) FROM pessoas").fetchone()[0]


def test_transacao_confirma_no_fim(caminho_banco, conn):
    with transacao(conn):
        inserir_pessoa(conn)
        assert conn.em_transacao
    assert not conn.em_transacao
    outra = banco.abrir(caminho_banco, somente_leitura=True, segredo=SEGREDO_TESTE)
    try:
        assert _pessoas(outra) == 1
    finally:
        outra.close()


@pytest.mark.parametrize("erro", [RuntimeError("falhou"), KeyboardInterrupt()])
def test_transacao_desfaz_em_qualquer_excecao(conn, erro):
    with pytest.raises(type(erro)):
        with transacao(conn):
            inserir_pessoa(conn)
            raise erro
    assert not conn.em_transacao
    assert _pessoas(conn) == 0


def test_transacao_imediata_grava_igual(conn):
    with transacao(conn, imediata=True):
        inserir_pessoa(conn)
    assert _pessoas(conn) == 1


def test_transacao_aninhada_vira_savepoint_e_desfaz_so_o_de_dentro(conn):
    with transacao(conn):
        inserir_pessoa(conn, nome="Fora")
        with pytest.raises(RuntimeError):
            with transacao(conn):
                inserir_pessoa(conn, nome="Dentro")
                raise RuntimeError("falhou dentro")
        assert conn.em_transacao
        with transacao(conn):
            inserir_pessoa(conn, nome="Dentro de novo")
    nomes = [r[0] for r in conn.execute("SELECT nome FROM pessoas ORDER BY id")]
    assert nomes == ["Fora", "Dentro de novo"]


def test_erro_do_banco_dentro_da_transacao_desfaz_tudo(conn):
    with pytest.raises(ErroIntegridade):
        with transacao(conn):
            inserir_pessoa(conn)
            conn.execute("INSERT INTO pessoas (nota, criado_em, atualizado_em) VALUES (101, ?, ?)", (AGORA, AGORA))
    assert _pessoas(conn) == 0 and not conn.em_transacao


def test_desfazer_se_aberta(conn):
    banco.desfazer_se_aberta(conn)
    conn.execute("BEGIN")
    inserir_pessoa(conn)
    banco.desfazer_se_aberta(conn)
    assert not conn.em_transacao and _pessoas(conn) == 0


# simulacao


def test_simulacao_roda_o_caminho_real_sem_tocar_o_arquivo(caminho_banco, conn):
    inserir_pessoa(conn, nome="Antes")
    antes = caminho_banco.read_bytes()
    with simulacao(caminho_banco, segredo=SEGREDO_TESTE) as copia:
        with transacao(copia):
            inserir_pessoa(copia, nome="Só na simulação")
        assert _pessoas(copia) == 2
        # A função da lápide existe na cópia, como no banco de verdade.
        banco.gravar_lapide(copia, "linkedin_slug", "slug-x", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
        with pytest.raises(ErroIntegridade, match="lápide"):
            copia.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                          "VALUES (1, 'linkedin_slug', 'slug-x', 1, 'manual', ?)", (AGORA,))
    assert caminho_banco.read_bytes() == antes
    assert _pessoas(conn) == 1


def test_simulacao_confere_a_versao_e_nao_cria_arquivo(tmp_path):
    with pytest.raises(ErroBanco):
        with simulacao(tmp_path / "nao_existe.db", segredo=SEGREDO_TESTE):
            pass
    assert not (tmp_path / "nao_existe.db").exists()


# Marcador


@pytest.mark.parametrize("sql, esperado", [
    ("SELECT * FROM t WHERE a = ? AND b = ?", "SELECT * FROM t WHERE a = %s AND b = %s"),
    ("SELECT '?' AS q, ? AS p", "SELECT '?' AS q, %s AS p"),
    ("SELECT 'it''s ?' FROM t WHERE a = ?", "SELECT 'it''s ?' FROM t WHERE a = %s"),
    ('SELECT "col?" FROM t WHERE a = ?', 'SELECT "col?" FROM t WHERE a = %s'),
    ("SELECT 1 -- e o ?\nWHERE a = ?", "SELECT 1 -- e o ?\nWHERE a = %s"),
    ("SELECT /* ? */ ? ", "SELECT /* ? */ %s "),
    ("SELECT * FROM t WHERE a LIKE '%x%' AND b = ?", "SELECT * FROM t WHERE a LIKE '%%x%%' AND b = %s"),
    ("SELECT 10 % 3", "SELECT 10 %% 3"),
    ("SELECT p ->> 'ciclo' FROM rodadas", "SELECT p ->> 'ciclo' FROM rodadas"),
])
def test_traduzir_marcadores_para_o_estilo_do_psycopg(sql, esperado):
    assert traduzir_marcadores(sql) == esperado


# SQL portável no SQLite de hoje


def test_insert_returning_id_e_on_conflict_do_nothing(conn):
    pid = inserir_pessoa(conn)
    cid = inserir_consulta(conn)
    assert (pid, cid) == (1, 1)
    sql = ("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, 'pediu_nao_abordar', ?) "
           "ON CONFLICT (chave_hash) DO NOTHING RETURNING id")
    assert conn.execute(sql, ("a" * 64, AGORA)).fetchone()[0] == 1
    assert conn.execute(sql, ("a" * 64, AGORA)).fetchone() is None
    assert not conn.em_transacao


def test_on_conflict_nao_engole_check_como_o_insert_or_ignore_engolia(conn):
    # Item 7 dos riscos do plano: o OR IGNORE do SQLite também calava CHECK e
    # NOT NULL. O ON CONFLICT só trata unicidade: linha inválida dá erro.
    pid = inserir_pessoa(conn)
    valores = (pid, "manual", "", "cargo", "forte", AGORA, 1)
    sql = ("INSERT {} INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
           "VALUES (?, ?, ?, ?, ?, ?, ?) {}")
    conn.execute(sql.format("OR IGNORE", ""), valores)
    with pytest.raises(ErroIntegridade, match="CHECK"):
        conn.execute(sql.format("", "ON CONFLICT (chave_dedup) DO NOTHING"), valores)
    assert conn.execute("SELECT count(*) FROM evidencias").fetchone()[0] == 0


def test_seta_dupla_le_o_json_como_o_json_extract(conn):
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('descoberta', 'em_andamento', 'x', ?, 'v', 1, ?)",
                 (json.dumps({"ciclo": "2026-11-13T12:00:00Z", "n": 3, "nada": None}), AGORA))
    linha = _linha(conn, "SELECT parametros ->> 'ciclo', parametros ->> 'n', parametros ->> 'nada', "
                         "parametros ->> 'falta' FROM rodadas")
    assert tuple(linha) == ("2026-11-13T12:00:00Z", 3, None, None)


def test_case_no_lugar_do_max_de_dois_argumentos(conn):
    for agora, inicio in (("2026-11-13T12:00:00Z", "2026-11-13T11:00:00Z"),
                          ("2026-11-13T10:00:00Z", "2026-11-13T11:00:00Z"),
                          ("2026-11-13T11:00:00Z", "2026-11-13T11:00:00Z")):
        antigo = conn.execute("SELECT max(?, ?)", (agora, inicio)).fetchone()[0]
        novo = conn.execute("SELECT CASE WHEN ? > ? THEN ? ELSE ? END", (agora, inicio, agora, inicio)).fetchone()[0]
        assert novo == antigo


def test_nulls_explicito_mantem_a_ordem_de_hoje_do_sqlite(conn):
    for i, fim in enumerate(("2026-11-13T10:00:00Z", None, "2026-11-13T12:00:00Z"), start=1):
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                     "terminada_em) VALUES ('descoberta', ?, 'x', '{}', 'v', 1, ?, ?)",
                     ("em_andamento" if fim is None else "interrompida", "2026-11-13T09:00:00Z", fim))

    def ordem(sql):
        return [r[0] for r in conn.execute(sql)]
    assert ordem("SELECT id FROM rodadas ORDER BY terminada_em DESC NULLS LAST, id DESC") == \
        ordem("SELECT id FROM rodadas ORDER BY terminada_em DESC, id DESC") == [3, 1, 2]
    assert ordem("SELECT id FROM rodadas ORDER BY terminada_em NULLS FIRST, id") == \
        ordem("SELECT id FROM rodadas ORDER BY terminada_em, id") == [2, 1, 3]


# mesclar_na_rodada


def test_mesclar_na_rodada_troca_so_as_chaves_dadas(conn):
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('importacao', 'em_andamento', 'x', ?, 'v', 1, ?)",
                 (json.dumps({"fonte": "cvm", "resultado": {"velho": 1}}, sort_keys=True), AGORA))
    mesclar_na_rodada(conn, 1, {"resultado": json.dumps({"novos": 2, "ação": "sim"}, ensure_ascii=False,
                                                        sort_keys=True),
                                "data": json.dumps("2026-11-13")})
    parametros = json.loads(conn.execute("SELECT parametros FROM rodadas WHERE id = 1").fetchone()[0])
    assert parametros == {"fonte": "cvm", "resultado": {"ação": "sim", "novos": 2}, "data": "2026-11-13"}
    mesclar_na_rodada(conn, 1, {})
    with pytest.raises(ValueError):
        mesclar_na_rodada(conn, 1, {"chave com espaço": "1"})


def test_mesclar_na_rodada_grava_o_mesmo_texto_que_o_json_set_gravava(conn):
    inicial = json.dumps({"fonte": "cvm", "resultado": 0}, sort_keys=True)
    for _ in range(2):
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                     "VALUES ('importacao', 'em_andamento', 'x', ?, 'v', 1, ?)", (inicial, AGORA))
    valor = json.dumps({"b": 1, "a": "é"}, ensure_ascii=False, sort_keys=True)
    conn.execute("UPDATE rodadas SET parametros = json_set(parametros, '$.resultado', json(?)) WHERE id = 1", (valor,))
    mesclar_na_rodada(conn, 2, {"resultado": valor})
    textos = [r[0] for r in conn.execute("SELECT parametros FROM rodadas ORDER BY id")]
    assert textos[0] == textos[1]
