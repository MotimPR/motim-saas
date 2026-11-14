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


# Migração 0002: HubSpot como CRM

def _banco_na_versao_1(caminho):
    conn = sqlite3.connect(caminho, isolation_level=None)
    conn.create_function("motim_lapide_hash", 3, lambda v, t, x: "0" * 64, deterministic=True)
    banco.aplicar_migracao(conn, banco.listar_migracoes()[0])
    return conn


def test_migracao_0002_preserva_os_dados(tmp_path):
    caminho = tmp_path / "v1.db"
    antigo = _banco_na_versao_1(caminho)
    assert banco.versao_atual(antigo) == 1
    antigo.execute("INSERT INTO pessoas (nome, status, empresa, criado_em, atualizado_em) "
                   "VALUES ('Pessoa Sintética', 'candidato', 'Empresa Alfa', ?, ?)", (AGORA, AGORA))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'candidato', ?)",
                   (AGORA,))
    antigo.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                   "VALUES (1, 'linkedin_slug', 'slug-sintetico', 1, 'manual', ?)", (AGORA,))
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (1, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    linha = conn.execute("SELECT pessoa_id, status, abordado_em, hubspot_id FROM pessoa_lista").fetchone()
    assert tuple(linha) == (1, "candidato", None, None)
    assert conn.execute("SELECT tipo, valor FROM identificadores").fetchone()[:] == ("linkedin_slug", "slug-sintetico")
    assert conn.execute("SELECT empresa FROM pessoas WHERE id = 1").fetchone()[0] == "Empresa Alfa"
    conn.close()


def test_identificador_hubspot_aceito(conn):
    pid = inserir_pessoa(conn)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'hubspot', 'hs-123', 1, 'hubspot', ?)", (pid, AGORA))
    with pytest.raises(sqlite3.IntegrityError, match="UNIQUE"):
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (?, 'hubspot', 'hs-123', 1, 'hubspot', ?)", (inserir_pessoa(conn), AGORA))


def test_abordagem_vira_transicao_e_so_anda_para_a_frente(conn):
    pid = inserir_pessoa(conn, status="confirmado", confirmado_em=AGORA)
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, 'confirmado', ?)",
                 (pid, AGORA))
    conn.execute("UPDATE pessoa_lista SET abordado_em = ?, hubspot_id = 'hs-1' WHERE pessoa_id = ?", (AGORA, pid))
    linhas = conn.execute("SELECT evento, de, para, hubspot_id, em FROM transicoes_lista WHERE pessoa_id = ?",
                          (pid,)).fetchall()
    assert [tuple(l) for l in linhas] == [("abordagem", "confirmado", "confirmado", "hs-1", AGORA)]
    with pytest.raises(sqlite3.IntegrityError, match="só anda para a frente"):
        conn.execute("UPDATE pessoa_lista SET abordado_em = NULL, hubspot_id = NULL WHERE pessoa_id = ?", (pid,))
    with pytest.raises(sqlite3.IntegrityError, match="só anda para a frente"):
        conn.execute("UPDATE pessoa_lista SET abordado_em = '2026-01-01T00:00:00Z' WHERE pessoa_id = ?", (pid,))
    # Reabordagem: data mais nova, nova transição.
    conn.execute("UPDATE pessoa_lista SET abordado_em = '2027-06-01T00:00:00Z' WHERE pessoa_id = ?", (pid,))
    assert conn.execute("SELECT count(*) FROM transicoes_lista WHERE evento = 'abordagem'").fetchone()[0] == 2


def test_status_por_lista_vira_transicao(conn):
    pid = inserir_pessoa(conn)
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, 'candidato', ?)",
                 (pid, AGORA))
    conn.execute("UPDATE pessoa_lista SET status = 'a_confirmar', motivo = 'falta_curso', "
                 "atualizado_em = '2026-11-14T08:00:00Z' WHERE pessoa_id = ?", (pid,))
    linha = conn.execute("SELECT evento, de, para, motivo, em FROM transicoes_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    assert tuple(linha) == ("status", "candidato", "a_confirmar", "falta_curso", "2026-11-14T08:00:00Z")


# Migração 0003: integração com o HubSpot

def test_migracao_0003_preserva_exclusoes_e_acrescenta_colunas(tmp_path):
    caminho = tmp_path / "v2.db"
    antigo = sqlite3.connect(caminho, isolation_level=None)
    antigo.create_function("motim_lapide_hash", 3, lambda v, t, x: "0" * 64, deterministic=True)
    for migracao in banco.listar_migracoes()[:2]:
        banco.aplicar_migracao(antigo, migracao)
    antigo.execute("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em) "
                   "VALUES ('empresa', 'Empresa Alfa', 'cliente', 'manual', ?, ?)", (AGORA, AGORA))
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (2, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    linha = conn.execute("SELECT empresa, motivo, fonte, empresa_chave, hubspot_id FROM exclusoes").fetchone()
    assert tuple(linha) == ("Empresa Alfa", "cliente", "manual", None, None)
    assert conn.execute("SELECT count(*) FROM sincronizacoes_exclusoes").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM hubspot_abordagens").fetchone()[0] == 0
    # A fonte hubspot segue desligada para a descoberta, com o motivo novo.
    fonte = conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = 'hubspot'").fetchone()
    assert fonte[0] == 0 and "não é fonte de descoberta" in fonte[1]
    conn.close()


def test_uma_abordagem_aberta_por_pessoa_e_lista(conn):
    pid = inserir_pessoa(conn)
    sql = ("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) "
           "VALUES (?, 1, ?, ?, ?)")
    conn.execute(sql, (pid, "iniciada", AGORA, AGORA))
    with pytest.raises(sqlite3.IntegrityError, match="UNIQUE"):
        conn.execute(sql, (pid, "iniciada", AGORA, AGORA))
    # Fechada a primeira, uma nova pode abrir (reabordagem depois da janela).
    conn.execute("UPDATE hubspot_abordagens SET estado = 'cancelada' WHERE pessoa_id = ?", (pid,))
    conn.execute(sql, (pid, "iniciada", AGORA, AGORA))


def test_migracao_0004_refaz_rodadas_sem_perder_dados_nem_chaves(tmp_path):
    caminho = tmp_path / "v3.db"
    antigo = sqlite3.connect(caminho, isolation_level=None)
    antigo.create_function("motim_lapide_hash", 3, lambda v, t, x: "0" * 64, deterministic=True)
    antigo.execute("PRAGMA foreign_keys = ON")
    for migracao in banco.listar_migracoes()[:3]:
        banco.aplicar_migracao(antigo, migracao)
    antigo.execute("INSERT INTO consultas (fonte, texto, criada_em) VALUES ('brave_search', 'consulta sintética', ?)",
                   (AGORA,))
    antigo.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                   "terminada_em, chamadas) VALUES ('descoberta', 'ok', 'x', '{}', 'v', 1, ?, ?, 7)", (AGORA, AGORA))
    antigo.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, chamadas) VALUES (1, 1, 'ok', 7)")
    antigo.execute("INSERT INTO pessoas (nome, status, criado_em, atualizado_em) VALUES ('Pessoa Sintética', "
                   "'candidato', ?, ?)", (AGORA, AGORA))
    antigo.execute("INSERT INTO evidencias (pessoa_id, fonte, consulta_id, rodada_id, trecho, prova, forca, "
                   "coletada_em, versao_regras) VALUES (1, 'brave_search', 1, 1, 't', 'escola_curso', 'forte', ?, 1)",
                   (AGORA,))
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (3, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("SELECT id, etapa, chamadas FROM rodadas").fetchone()[:] == (1, "descoberta", 7)
    assert conn.execute("SELECT count(*) FROM rodada_consulta").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    # As chaves estrangeiras seguem apontando para a tabela refeita.
    with pytest.raises(sqlite3.IntegrityError):
        conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (99, 1, 'ok')")
    with pytest.raises(sqlite3.IntegrityError):
        conn.execute("DELETE FROM rodadas WHERE id = 1")
    # A etapa nova é aceita; o AUTOINCREMENT continua de onde parou.
    cursor = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, "
                          "iniciada_em) VALUES ('sondagem', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,))
    assert cursor.lastrowid == 2
    fonte = conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = 'brave_search'").fetchone()
    assert fonte[0] == 0 and "F0" in fonte[1]
    conn.close()


def test_migracao_sem_chaves_com_violacao_nao_aplica_e_religa_as_chaves(tmp_path):
    caminho = tmp_path / "v.db"
    conn = sqlite3.connect(caminho, isolation_level=None)
    conn.execute("PRAGMA foreign_keys = ON")
    ruim = banco.Migracao(1, "0001_ruim.sql", banco.MARCA_SEM_CHAVES + "\n"
                          "CREATE TABLE pai (id INTEGER PRIMARY KEY);\n"
                          "CREATE TABLE filho (pai_id INTEGER REFERENCES pai (id));\n"
                          "INSERT INTO filho VALUES (42);\n")
    with pytest.raises(banco.ErroBanco, match="violação"):
        banco.aplicar_migracao(conn, ruim)
    assert banco.versao_atual(conn) == 0
    assert conn.execute("SELECT count(*) FROM sqlite_master WHERE name = 'filho'").fetchone()[0] == 0
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    conn.close()
