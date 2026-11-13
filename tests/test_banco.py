import sqlite3

import pytest

from conftest import AGORA, SEGREDO_TESTE, inserir_consulta, inserir_pessoa
from motim_crawler import banco


def test_migracoes_numeradas_e_versao(conn):
    migracoes = banco.listar_migracoes()
    assert [m.numero for m in migracoes] == list(range(1, len(migracoes) + 1))
    assert banco.versao_atual(conn) == banco.versao_esperada()


def test_foreign_keys_ligadas(conn):
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    with pytest.raises(sqlite3.IntegrityError):
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (999, 'apollo', 'x', 1, 'apollo', ?)", (AGORA,))


def test_abrir_nao_cria_arquivo(tmp_path):
    caminho = tmp_path / "errado" / "motim.db"
    with pytest.raises(banco.ErroBanco, match="não encontrado"):
        banco.abrir(caminho)
    assert not caminho.exists()
    assert not caminho.parent.exists()


def test_abrir_recusa_versao_diferente(tmp_path):
    caminho = tmp_path / "velho.db"
    sqlite3.connect(caminho).close()  # arquivo existe, versão 0
    with pytest.raises(banco.ErroBanco, match="versão 0"):
        banco.abrir(caminho)
    conn = sqlite3.connect(caminho)
    conn.execute(f"PRAGMA user_version = {banco.versao_esperada() + 1}")
    conn.close()
    with pytest.raises(banco.ErroBanco, match="Atualize o código"):
        banco.abrir(caminho)


def test_somente_leitura_nao_grava(caminho_banco):
    conn = banco.abrir(caminho_banco, somente_leitura=True)
    with pytest.raises(sqlite3.OperationalError, match="readonly"):
        inserir_pessoa(conn)
    conn.close()


def test_criar_ou_migrar_e_idempotente(caminho_banco):
    antes, depois = banco.criar_ou_migrar(caminho_banco, segredo=SEGREDO_TESTE)
    assert antes == depois == banco.versao_esperada()


def test_migracao_com_erro_nao_avanca_versao(tmp_path):
    caminho = tmp_path / "m.db"
    conn = sqlite3.connect(caminho, isolation_level=None)
    quebrada = banco.Migracao(1, "0001_quebrada.sql", "CREATE TABLE a (x INTEGER); CREATE TABLE a (y INTEGER);")
    with pytest.raises(sqlite3.Error):
        banco.aplicar_migracao(conn, quebrada)
    assert banco.versao_atual(conn) == 0
    assert conn.execute("SELECT count(*) FROM sqlite_master WHERE name = 'a'").fetchone()[0] == 0


def test_id_de_pessoa_nunca_reaproveitado(conn):
    a = inserir_pessoa(conn)
    conn.execute("DELETE FROM transicoes WHERE pessoa_id = ?", (a,))
    conn.execute("DELETE FROM pessoas WHERE id = ?", (a,))
    assert inserir_pessoa(conn) == a + 1


def test_transicoes_por_gatilho(conn):
    pid = inserir_pessoa(conn)
    conn.execute("UPDATE pessoas SET status = 'descartado', motivo = 'setor_publico', motivo_valor = 'cargo=juiz', "
                 "atualizado_em = '2026-11-14T08:00:00Z' WHERE id = ?", (pid,))
    conn.execute("UPDATE pessoas SET cidade = 'São Paulo' WHERE id = ?", (pid,))  # não é transição
    linhas = conn.execute("SELECT de, para, motivo, motivo_valor, em FROM transicoes WHERE pessoa_id = ? ORDER BY id",
                          (pid,)).fetchall()
    assert [tuple(l) for l in linhas] == [
        (None, "candidato", None, None, AGORA),
        ("candidato", "descartado", "setor_publico", "cargo=juiz", "2026-11-14T08:00:00Z"),
    ]


def test_datas_protegidas(conn):
    pid = inserir_pessoa(conn, status="confirmado", confirmado_em=AGORA)
    with pytest.raises(sqlite3.IntegrityError, match="criado_em"):
        conn.execute("UPDATE pessoas SET criado_em = '2020-01-01T00:00:00Z' WHERE id = ?", (pid,))
    with pytest.raises(sqlite3.IntegrityError, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = '2027-01-01T00:00:00Z' WHERE id = ?", (pid,))
    with pytest.raises(sqlite3.IntegrityError, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = NULL, status = 'candidato' WHERE id = ?", (pid,))
    # Primeira escrita de confirmado_em é permitida.
    outra = inserir_pessoa(conn)
    conn.execute("UPDATE pessoas SET confirmado_em = ? WHERE id = ?", (AGORA, outra))


def test_identificador_unico_por_tipo_e_valor(conn):
    a, b = inserir_pessoa(conn), inserir_pessoa(conn)
    sql = "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (?, 'linkedin_slug', 'slug-x', 1, 'manual', ?)"
    conn.execute(sql, (a, AGORA))
    with pytest.raises(sqlite3.IntegrityError, match="UNIQUE"):
        conn.execute(sql, (b, AGORA))


def test_dedup_de_evidencia_nao_depende_de_coluna_nula(conn):
    pid = inserir_pessoa(conn)
    sql = ("INSERT INTO evidencias (pessoa_id, fonte, consulta_id, url, trecho, prova, forca, coletada_em, versao_regras) "
           "VALUES (?, 'manual', NULL, NULL, 'Direito pela USP', 'escola_curso', 'forte', ?, 1)")
    conn.execute(sql, (pid, AGORA))
    with pytest.raises(sqlite3.IntegrityError, match="UNIQUE"):
        conn.execute(sql, (pid, AGORA))
    assert conn.execute("SELECT chave_dedup FROM evidencias").fetchone()[0] == f"{pid}|manual|||escola_curso"


def test_lapide_barra_identificador_por_gatilho(conn):
    banco.gravar_lapide(conn, "linkedin_slug", "slug-com-lapide", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    pid = inserir_pessoa(conn)
    with pytest.raises(sqlite3.IntegrityError, match="lápide"):
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (?, 'linkedin_slug', 'slug-com-lapide', 1, 'manual', ?)", (pid, AGORA))
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', 'outro-slug', 1, 'manual', ?)", (pid, AGORA))


def test_lapide_sem_segredo_falha_fechado(caminho_banco, conn):
    banco.gravar_lapide(conn, "linkedin_slug", "slug-com-lapide", "eliminacao_lgpd", AGORA, SEGREDO_TESTE)
    sem_segredo = banco.abrir(caminho_banco, segredo=None)
    pid = inserir_pessoa(sem_segredo)
    with pytest.raises(sqlite3.Error):
        sem_segredo.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                            "VALUES (?, 'linkedin_slug', 'qualquer', 1, 'manual', ?)", (pid, AGORA))
    sem_segredo.close()


def test_rodada_contadores_sempre_escritos(conn):
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('descoberta', 'em_andamento', 'x', '{}', '0.1.0', 1, ?)", (AGORA,))
    linha = conn.execute("SELECT chamadas, buscados, novos, duplicados, descartados, erros, pendentes FROM rodadas").fetchone()
    assert tuple(linha) == (0, 0, 0, 0, 0, 0, 0)
    with pytest.raises(sqlite3.IntegrityError):
        conn.execute("UPDATE rodadas SET chamadas = NULL")


def test_consulta_desligada_exige_motivo(conn):
    cid = inserir_consulta(conn)
    with pytest.raises(sqlite3.IntegrityError):
        conn.execute("UPDATE consultas SET enabled = 0 WHERE id = ?", (cid,))
    conn.execute("UPDATE consultas SET enabled = 0, motivo_desligada = 'zero novo único em 3 rodadas' WHERE id = ?", (cid,))
