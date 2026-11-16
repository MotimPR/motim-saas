import sqlite3
from pathlib import Path

import pytest

from conftest import AGORA, SEGREDO_TESTE, inserir_consulta, inserir_pessoa
from motim_crawler import banco


def test_migracoes_numeradas_e_versao(conn):
    migracoes = banco.listar_migracoes()
    assert [m.numero for m in migracoes] == list(range(1, len(migracoes) + 1))
    assert banco.versao_atual(conn) == banco.versao_esperada()


def test_foreign_keys_ligadas(conn):
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    with pytest.raises(banco.ErroIntegridade):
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
    with pytest.raises(banco.ErroOperacional, match="readonly"):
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
    conn.execute("UPDATE pessoas SET status = 'estacionado', motivo = 'setor_publico', motivo_valor = 'cargo=juiz', "
                 "atualizado_em = '2026-11-14T08:00:00Z' WHERE id = ?", (pid,))
    conn.execute("UPDATE pessoas SET cidade = 'São Paulo' WHERE id = ?", (pid,))  # não é transição
    linhas = conn.execute("SELECT de, para, motivo, motivo_valor, em FROM transicoes WHERE pessoa_id = ? ORDER BY id",
                          (pid,)).fetchall()
    assert [tuple(l) for l in linhas] == [
        (None, "candidato", None, None, AGORA),
        ("candidato", "estacionado", "setor_publico", "cargo=juiz", "2026-11-14T08:00:00Z"),
    ]


def test_datas_protegidas(conn):
    pid = inserir_pessoa(conn, status="confirmado", confirmado_em=AGORA)
    with pytest.raises(banco.ErroIntegridade, match="criado_em"):
        conn.execute("UPDATE pessoas SET criado_em = '2020-01-01T00:00:00Z' WHERE id = ?", (pid,))
    with pytest.raises(banco.ErroIntegridade, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = '2027-01-01T00:00:00Z' WHERE id = ?", (pid,))
    with pytest.raises(banco.ErroIntegridade, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = NULL, status = 'candidato' WHERE id = ?", (pid,))
    # Primeira escrita de confirmado_em é permitida.
    outra = inserir_pessoa(conn)
    conn.execute("UPDATE pessoas SET confirmado_em = ? WHERE id = ?", (AGORA, outra))


def test_identificador_unico_por_tipo_e_valor(conn):
    a, b = inserir_pessoa(conn), inserir_pessoa(conn)
    sql = "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (?, 'linkedin_slug', 'slug-x', 1, 'manual', ?)"
    conn.execute(sql, (a, AGORA))
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql, (b, AGORA))


def test_dedup_de_evidencia_nao_depende_de_coluna_nula(conn):
    pid = inserir_pessoa(conn)
    sql = ("INSERT INTO evidencias (pessoa_id, fonte, consulta_id, url, trecho, prova, forca, coletada_em, versao_regras) "
           "VALUES (?, 'manual', NULL, NULL, 'Direito pela USP', 'escola_curso', 'forte', ?, 1)")
    conn.execute(sql, (pid, AGORA))
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql, (pid, AGORA))
    assert conn.execute("SELECT chave_dedup FROM evidencias").fetchone()[0] == f"{pid}|manual|||escola_curso"


def test_lapide_barra_identificador_por_gatilho(conn):
    banco.gravar_lapide(conn, "linkedin_slug", "slug-com-lapide", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    pid = inserir_pessoa(conn)
    with pytest.raises(banco.ErroIntegridade, match="lápide"):
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (?, 'linkedin_slug', 'slug-com-lapide', 1, 'manual', ?)", (pid, AGORA))
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', 'outro-slug', 1, 'manual', ?)", (pid, AGORA))


def test_lapide_sem_segredo_falha_fechado(caminho_banco, conn):
    banco.gravar_lapide(conn, "linkedin_slug", "slug-com-lapide", "eliminacao_lgpd", AGORA, SEGREDO_TESTE)
    sem_segredo = banco.abrir(caminho_banco, segredo=None)
    pid = inserir_pessoa(sem_segredo)
    with pytest.raises(banco.ErroDados):
        sem_segredo.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                            "VALUES (?, 'linkedin_slug', 'qualquer', 1, 'manual', ?)", (pid, AGORA))
    sem_segredo.close()


def test_rodada_contadores_sempre_escritos(conn):
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('descoberta', 'em_andamento', 'x', '{}', '0.1.0', 1, ?)", (AGORA,))
    linha = conn.execute("SELECT chamadas, buscados, novos, duplicados, descartados, erros, pendentes FROM rodadas").fetchone()
    assert tuple(linha) == (0, 0, 0, 0, 0, 0, 0)
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("UPDATE rodadas SET chamadas = NULL")


def test_consulta_desligada_exige_motivo(conn):
    cid = inserir_consulta(conn)
    with pytest.raises(banco.ErroIntegridade):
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
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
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
    with pytest.raises(banco.ErroIntegridade, match="só anda para a frente"):
        conn.execute("UPDATE pessoa_lista SET abordado_em = NULL, hubspot_id = NULL WHERE pessoa_id = ?", (pid,))
    with pytest.raises(banco.ErroIntegridade, match="só anda para a frente"):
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
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql, (pid, "iniciada", AGORA, AGORA))
    # Fechada a primeira, uma nova pode abrir (reabordagem depois da janela).
    conn.execute("UPDATE hubspot_abordagens SET estado = 'cancelada' WHERE pessoa_id = ?", (pid,))
    conn.execute(sql, (pid, "iniciada", AGORA, AGORA))


# Migração 0004: importadores (recria rodadas e evidencias com as chaves desligadas)

def _banco_na_versao(caminho, versao):
    antigo = sqlite3.connect(caminho, isolation_level=None)
    antigo.execute("PRAGMA foreign_keys = ON")
    antigo.create_function("motim_lapide_hash", 3, lambda v, t, x: "0" * 64, deterministic=True)
    for migracao in banco.listar_migracoes()[:versao]:
        banco.aplicar_migracao(antigo, migracao)
    return antigo


def test_migracao_0004_preserva_rodadas_evidencias_e_sequencia(tmp_path):
    caminho = tmp_path / "v3.db"
    antigo = _banco_na_versao(caminho, 3)
    antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Pessoa Sintética', ?, ?)", (AGORA, AGORA))
    antigo.execute("INSERT INTO consultas (fonte, texto, criada_em) VALUES ('manual', 'consulta sintética', ?)", (AGORA,))
    for _ in range(3):
        antigo.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                       "VALUES ('descoberta', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,))
    # A rodada de id mais alto some (sem filhos): o id dela não pode voltar.
    antigo.execute("DELETE FROM rodadas WHERE id = 3")
    antigo.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (2, 1, 'ok')")
    antigo.execute("INSERT INTO evidencias (pessoa_id, fonte, consulta_id, rodada_id, url, trecho, prova, forca, "
                   "coletada_em, versao_regras) VALUES (1, 'manual', 1, 2, 'https://x.example/a', 'Direito pela USP', "
                   "'escola_curso', 'forte', ?, 1)", (AGORA,))
    chave_antes = antigo.execute("SELECT chave_dedup FROM evidencias").fetchone()[0]
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (3, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    assert [r[0] for r in conn.execute("SELECT id FROM rodadas ORDER BY id")] == [1, 2]
    assert conn.execute("SELECT rodada_id FROM rodada_consulta").fetchone()[0] == 2
    assert conn.execute("SELECT chave_dedup FROM evidencias").fetchone()[0] == chave_antes
    # A chave estrangeira segue valendo nas tabelas recriadas.
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("DELETE FROM rodadas WHERE id = 2")
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                     "VALUES (999, 'manual', 't', 'cargo', 'forte', ?, 1)", (AGORA,))
    # A sequência não andou para trás.
    nova = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                        "VALUES ('importacao', 'em_andamento', 'x', '{}', 'v', 1, ?) RETURNING id",
                        (AGORA,)).fetchone()[0]
    assert nova == 4
    fontes = {r["codigo"]: r for r in conn.execute("SELECT * FROM fontes WHERE codigo IN ('cvm', 'linkedin_export')")}
    assert fontes["cvm"]["prova"] == '["escola_curso","cargo","empresa"]' and fontes["cvm"]["forca"] == "forte"
    assert fontes["linkedin_export"]["prova"] == '["relacao","cargo","empresa"]'
    conn.close()


def test_evidencia_com_ref_origem_dedup_pela_referencia(conn):
    pid = inserir_pessoa(conn)
    sql = ("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras, ref_origem, "
           "localizador) VALUES (?, 'cvm', 'Conselheiro', 'cargo', 'forte', ?, 1, ?, ?)")
    conn.execute(sql, (pid, AGORA, "2026|1", "linha 2"))
    # A mesma referência em outra linha (arquivo reordenado) é a mesma evidência.
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql, (pid, AGORA, "2026|1", "linha 9"))
    conn.execute(sql, (pid, AGORA, "2027|1", "linha 2"))
    assert conn.execute("SELECT count(*) FROM evidencias").fetchone()[0] == 2


def test_migracao_sem_chaves_que_deixa_orfa_desfaz_tudo(tmp_path):
    caminho = tmp_path / "orfa.db"
    conn = _banco_na_versao(caminho, banco.versao_esperada())
    conn.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Pessoa Sintética', ?, ?)", (AGORA, AGORA))
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (1, 'manual', 't', 'cargo', 'forte', ?, 1)", (AGORA,))
    ruim = banco.Migracao(banco.versao_esperada() + 1, "9999_ruim.sql",
                          f"{banco.MARCA_SEM_CHAVES_ESTRANGEIRAS}\nDELETE FROM pessoas;\n")
    with pytest.raises(banco.ErroBanco, match="órfã"):
        banco.aplicar_migracao(conn, ruim)
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    assert banco.versao_atual(conn) == banco.versao_esperada()
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    conn.close()


# Migração 0005: Cowork (recria pessoas e pessoa_lista com os motivos novos)

def test_migracao_0005_preserva_pessoas_listas_gatilhos_e_sequencia(tmp_path):
    caminho = tmp_path / "v4.db"
    antigo = _banco_na_versao(caminho, 4)
    for nome in ("Pessoa Um", "Pessoa Dois", "Pessoa Três"):
        antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES (?, ?, ?)", (nome, AGORA, AGORA))
    # A pessoa de id mais alto some (sem filhos): o id dela não pode voltar.
    antigo.execute("DELETE FROM transicoes WHERE pessoa_id = 3")
    antigo.execute("DELETE FROM pessoas WHERE id = 3")
    antigo.execute("UPDATE pessoas SET status = 'confirmado', confirmado_em = ? WHERE id = 1", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'confirmado', ?)",
                   (AGORA,))
    antigo.execute("UPDATE pessoa_lista SET abordado_em = ?, hubspot_id = 'hs-1' WHERE pessoa_id = 1", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) "
                   "VALUES (2, 1, 'a_confirmar', 'falta_curso', ?)", (AGORA,))
    antigo.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                   "VALUES (2, 'manual', 'Direito pela USP', 'escola_curso', 'forte', ?, 1)", (AGORA,))
    transicoes_antes = antigo.execute("SELECT count(*) FROM transicoes").fetchone()[0]
    lista_antes = [tuple(r) for r in antigo.execute("SELECT * FROM pessoa_lista ORDER BY pessoa_id")]
    pessoas_antes = [tuple(r) for r in antigo.execute("SELECT * FROM pessoas ORDER BY id")]
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (4, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    assert [tuple(r) for r in conn.execute("SELECT * FROM pessoas ORDER BY id")] == pessoas_antes
    assert [tuple(r) for r in conn.execute("SELECT * FROM pessoa_lista ORDER BY pessoa_id")] == lista_antes
    assert conn.execute("SELECT count(*) FROM transicoes").fetchone()[0] == transicoes_antes
    # A sequência não andou para trás: o id 3 não volta.
    novo = conn.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Nova', ?, ?) RETURNING id",
                        (AGORA, AGORA)).fetchone()[0]
    assert novo == 4
    # Os gatilhos voltaram: transição na inserção e na mudança, datas protegidas.
    assert conn.execute("SELECT count(*) FROM transicoes WHERE pessoa_id = 4").fetchone()[0] == 1
    with pytest.raises(banco.ErroIntegridade, match="criado_em"):
        conn.execute("UPDATE pessoas SET criado_em = '2020-01-01T00:00:00Z' WHERE id = 1")
    with pytest.raises(banco.ErroIntegridade, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = '2027-01-01T00:00:00Z' WHERE id = 1")
    with pytest.raises(banco.ErroIntegridade, match="só anda para a frente"):
        conn.execute("UPDATE pessoa_lista SET abordado_em = '2020-01-01T00:00:00Z' WHERE pessoa_id = 1")
    conn.execute("UPDATE pessoa_lista SET status = 'descartado', motivo = 'so_pos', atualizado_em = ? "
                 "WHERE pessoa_id = 2", (AGORA,))
    assert conn.execute("SELECT para, motivo FROM transicoes_lista WHERE pessoa_id = 2 AND evento = 'status'"
                        ).fetchone()[:] == ("descartado", "so_pos")
    conn.execute("UPDATE pessoas SET status = 'descartado', motivo = 'nao_usp', atualizado_em = ? WHERE id = 2",
                 (AGORA,))
    assert conn.execute("SELECT para FROM transicoes WHERE pessoa_id = 2 ORDER BY id DESC").fetchone()[0] == "descartado"
    # As chaves estrangeiras seguem valendo nas tabelas recriadas.
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("DELETE FROM pessoas WHERE id = 2")
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, atualizado_em) VALUES (999, 1, ?)", (AGORA,))
    nomes = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type IN ('index', 'trigger')")}
    assert {"pessoas_status", "pessoas_nome_canonico", "pessoa_lista_abordado", "pessoas_protege_criado_em",
            "pessoas_protege_confirmado_em", "pessoas_transicao_insert", "pessoas_transicao_update",
            "pessoa_lista_protege_abordado_em", "pessoa_lista_transicao_status",
            "pessoa_lista_transicao_abordagem_insert", "pessoa_lista_transicao_abordagem_update",
            "conferencias_uma_pendente"} <= nomes
    fonte = conn.execute("SELECT * FROM fontes WHERE codigo = 'cowork'").fetchone()
    assert fonte["forca"] == "forte" and fonte["enabled"] == 0
    conn.close()


def test_conferencia_uma_pendente_por_pessoa(conn):
    pid = inserir_pessoa(conn)
    sql = "INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) VALUES (?, 1, ?, 'confirmar', ?, ?)"
    conn.execute(sql, (pid, "2026-11-13", 1, AGORA))
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql, (pid, "2026-11-14", 1, AGORA))
    conn.execute("UPDATE conferencias SET estado = 'inconclusiva', resultado = 'inconclusivo', conferida_em = ?",
                 (AGORA,))
    conn.execute(sql, (pid, "2026-11-14", 1, AGORA))
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(sql.replace("'confirmar'", "'reconfirmar'"), (pid, "2026-11-14", 2, AGORA))


# Migração da Brave e da F0 (refaz rodadas de novo, depois da 0004)

def _numero_da_migracao(sufixo):
    return next(m.numero for m in banco.listar_migracoes() if m.nome.endswith(sufixo))


def test_migracao_brave_f0_preserva_rodadas_chaves_e_sequencia(tmp_path):
    numero = _numero_da_migracao("_brave_f0.sql")
    caminho = tmp_path / "antes_da_brave.db"
    antigo = _banco_na_versao(caminho, numero - 1)
    antigo.execute("INSERT INTO consultas (fonte, texto, criada_em) VALUES ('brave_search', 'consulta sintética', ?)",
                   (AGORA,))
    for etapa in ("descoberta", "importacao", "descoberta"):
        antigo.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                       "terminada_em, chamadas) VALUES (?, 'ok', 'x', '{}', 'v', 1, ?, ?, 7)", (etapa, AGORA, AGORA))
    # A rodada de id mais alto some (sem filhos): o id dela não pode voltar.
    antigo.execute("DELETE FROM rodadas WHERE id = 3")
    antigo.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, chamadas) VALUES (1, 1, 'ok', 7)")
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (numero - 1, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert [tuple(r) for r in conn.execute("SELECT id, etapa, chamadas FROM rodadas ORDER BY id")] == [
        (1, "descoberta", 7), (2, "importacao", 7)]
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    # As chaves estrangeiras seguem apontando para a tabela refeita.
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (99, 1, 'ok')")
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("DELETE FROM rodadas WHERE id = 1")
    # As etapas das duas migrações valem; a sequência não anda para trás.
    sql = ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
           "VALUES (?, 'em_andamento', 'x', '{}', 'v', 1, ?) RETURNING id")
    assert conn.execute(sql, ("sondagem", AGORA)).fetchone()[0] == 4
    assert conn.execute(sql, ("importacao", AGORA)).fetchone()[0] == 5
    fonte = conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = 'brave_search'").fetchone()
    assert fonte[0] == 0 and "F0" in fonte[1]
    conn.close()


# Migração 0006 sobre a 0005: a Brave refaz rodadas depois do Cowork, sem apagar
# nada do que a 0005 criou.

def _esquema(conn, excluir=()):
    return {(r[0], r[1]): r[2] for r in conn.execute(
        "SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'") if r[1] not in excluir}


def _so_ate(monkeypatch, numero):
    """O mundo em que a migração ``numero`` era a última: as seguintes ficam de fora."""
    todas = banco.listar_migracoes()
    monkeypatch.setattr(banco, "listar_migracoes", lambda: todas[:numero])


def test_migracao_0006_preserva_o_que_a_0005_criou(tmp_path, monkeypatch):
    numero_cowork = _numero_da_migracao("_cowork.sql")
    numero_brave = _numero_da_migracao("_brave_f0.sql")
    assert numero_brave == numero_cowork + 1
    # Só a 0006: o que vem depois dela (a 0007 refaz lapides) tem o próprio teste.
    _so_ate(monkeypatch, numero_brave)
    caminho = tmp_path / "v5.db"
    antigo = _banco_na_versao(caminho, numero_cowork)
    for nome in ("Pessoa Um", "Pessoa Dois", "Pessoa Três"):
        antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES (?, ?, ?)", (nome, AGORA, AGORA))
    # Motivo novo da 0005, já gravado antes da 0006.
    antigo.execute("UPDATE pessoas SET status = 'descartado', motivo = 'nao_usp', atualizado_em = ? WHERE id = 3",
                   (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) "
                   "VALUES (3, 1, 'descartado', 'so_pos', ?)", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'candidato', ?)",
                   (AGORA,))
    # Rodada de confirmação do Cowork, com uma conferência importada por ela e uma pendente.
    antigo.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                   "terminada_em) VALUES ('confirmacao', 'ok', 'cowork', '{\"data\": \"2026-11-13\"}', 'v', 1, ?, ?)",
                   (AGORA, AGORA))
    antigo.execute("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, estado, resultado, tentativas, "
                   "rodada_id, criada_em, conferida_em) VALUES (2, 1, '2026-11-13', 'confirmar', 1, 'inconclusiva', "
                   "'inconclusivo', 1, 1, ?, ?)", (AGORA, AGORA))
    antigo.execute("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) "
                   "VALUES (1, 1, '2026-11-14', 'confirmar', 1, ?)", (AGORA,))
    # A 0006 refaz rodadas e acrescenta colunas a consultas; o resto não muda.
    refeitas = ("rodadas", "rodadas_etapa", "consultas")
    esquema_antes = _esquema(antigo, excluir=refeitas)
    colunas_antes = {t: [r[1] for r in antigo.execute(f"PRAGMA table_info({t})")] for t in ("rodadas", "consultas")}
    etapas_antes = antigo.execute("SELECT sql FROM sqlite_master WHERE name = 'rodadas'").fetchone()[0]
    dados_antes = {t: [tuple(r) for r in antigo.execute(f"SELECT * FROM {t} ORDER BY rowid")]
                   for t in ("pessoas", "pessoa_lista", "conferencias", "transicoes", "transicoes_lista", "fontes")}
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (numero_cowork, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    # Tabelas, colunas, CHECK, índices e gatilhos da 0005 (e de antes) seguem
    # iguais, texto a texto; a 0006 só acrescenta.
    esquema_depois = _esquema(conn, excluir=refeitas)
    for chave, sql in esquema_antes.items():
        assert esquema_depois.get(chave) == sql, chave
    for tabela, colunas in colunas_antes.items():
        assert [r[1] for r in conn.execute(f"PRAGMA table_info({tabela})")][:len(colunas)] == colunas, tabela
    assert {("table", "cota_uso"), ("table", "sondagem_consulta")} <= set(esquema_depois)
    assert conn.execute("SELECT count(*) FROM sqlite_master WHERE name = 'consultas_registro_id'").fetchone()[0] == 1
    # Os dados da 0005 passam inteiros (fontes muda só a linha da Brave).
    for tabela, linhas in dados_antes.items():
        depois_linhas = [tuple(r) for r in conn.execute(f"SELECT * FROM {tabela} ORDER BY rowid")]
        if tabela == "fontes":
            cowork = [r for r in linhas if r[0] == "cowork"]
            assert cowork and cowork == [r for r in depois_linhas if r[0] == "cowork"]
            assert len(depois_linhas) == len(linhas)
        else:
            assert depois_linhas == linhas, tabela
    # Toda etapa que o CHECK aceitava antes continua aceita, mais a sondagem.
    etapas = ("descoberta", "enriquecimento", "gate", "confirmacao", "repontuar", "importacao")
    assert all(f"'{e}'" in etapas_antes for e in etapas)
    sql = ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
           "VALUES (?, 'em_andamento', 'x', '{}', 'v', 1, ?) RETURNING id")
    for etapa in etapas + ("sondagem",):
        conn.execute("SAVEPOINT s")
        conn.execute(sql, (etapa, AGORA))
        conn.execute("ROLLBACK TO s")
        conn.execute("RELEASE s")
    with pytest.raises(banco.ErroIntegridade, match="CHECK"):
        conn.execute(sql, ("etapa_inventada", AGORA))
    # A referência de conferencias a rodadas segue valendo na tabela refeita.
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("DELETE FROM rodadas WHERE id = 1")
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("UPDATE conferencias SET rodada_id = 99 WHERE pessoa_id = 2")
    # A sequência de rodadas não volta.
    assert conn.execute(sql, ("sondagem", AGORA)).fetchone()[0] == 2
    # Os motivos da 0005 continuam aceitos; motivo fora do vocabulário, não.
    conn.execute("UPDATE pessoas SET status = 'descartado', motivo = 'outro_curso', atualizado_em = ? WHERE id = 2",
                 (AGORA,))
    with pytest.raises(banco.ErroIntegridade, match="CHECK"):
        conn.execute("UPDATE pessoas SET motivo = 'motivo_inventado' WHERE id = 2")
    assert conn.execute("SELECT para, motivo FROM transicoes WHERE pessoa_id = 2 ORDER BY id DESC").fetchone()[:] == (
        "descartado", "outro_curso")
    # Uma pendente por pessoa, como na 0005.
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute("INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, criada_em) "
                     "VALUES (1, 1, '2026-11-15', 'confirmar', 1, ?)", (AGORA,))
    conn.close()


# Migração 0007: enriquecimento, logo depois da 0006 da Brave

def test_0007_vem_logo_depois_da_0006():
    numero_brave = _numero_da_migracao("_brave_f0.sql")
    numero_enriq = _numero_da_migracao("_enriquecimento.sql")
    assert (numero_brave, numero_enriq) == (6, 7)


def test_migracao_0007_sobre_a_0006_nao_perde_nada(tmp_path, monkeypatch):
    numero = _numero_da_migracao("_enriquecimento.sql")
    # Só a 0007: a 0008 recria pessoas e pessoa_lista e tem o próprio teste.
    _so_ate(monkeypatch, numero)
    caminho = tmp_path / "v6.db"
    antigo = _banco_na_versao(caminho, numero - 1)
    antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Pessoa Sintética', ?, ?)", (AGORA, AGORA))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (1, 1, 'candidato', ?)",
                   (AGORA,))
    antigo.execute("INSERT INTO consultas (fonte, texto, registro_id, lista, criada_em) "
                   "VALUES ('brave_search', 'consulta sintética', 'c-1', 'direito_usp', ?)", (AGORA,))
    for etapa in ("sondagem", "descoberta"):
        antigo.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                       "terminada_em) VALUES (?, 'ok', 'x', '{\"ciclo\": \"c1\"}', 'v', 1, ?, ?)", (etapa, AGORA, AGORA))
    antigo.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, chamadas) VALUES (1, 1, 'ok', 2)")
    antigo.execute("INSERT INTO cota_uso (fonte, mes, chamadas, atualizada_em) VALUES ('brave_search', '2026-11', 2, ?)",
                   (AGORA,))
    # Duas lápides; a de id mais alto some: o id dela não pode voltar.
    for letra, motivo in (("a", "pediu_nao_abordar"), ("b", "eliminacao_lgpd"), ("c", "pediu_nao_abordar")):
        antigo.execute("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, ?, ?)",
                       (letra * 64, motivo, AGORA))
    antigo.execute("DELETE FROM lapides WHERE id = 3")
    # A 0007 recria só lapides (e devolve o gatilho que a lê, igual).
    refeitas = ("lapides",)
    esquema_antes = _esquema(antigo, excluir=refeitas)
    colunas_lapides = [r[1] for r in antigo.execute("PRAGMA table_info(lapides)")]
    dados_antes = {t: [tuple(r) for r in antigo.execute(f"SELECT * FROM {t} ORDER BY rowid")]
                   for t in ("pessoas", "pessoa_lista", "consultas", "rodadas", "rodada_consulta", "cota_uso",
                             "fontes", "transicoes", "lapides")}
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (numero - 1, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    esquema = _esquema(conn, excluir=refeitas)
    # Nada do que a 0006 (e as anteriores) criou mudou de texto, nem o gatilho
    # da lápide, que saiu e voltou.
    for chave, sql in esquema_antes.items():
        assert esquema.get(chave) == sql, chave
    assert ("trigger", "identificadores_barra_lapide") in esquema_antes
    assert {nome for tipo, nome in set(esquema) - set(esquema_antes) if tipo == "table"} == {
        "enriquecimentos", "campos_enriquecimento", "formacoes", "respostas_ia"}
    assert [r[1] for r in conn.execute("PRAGMA table_info(lapides)")] == colunas_lapides
    # Os dados passam inteiros; fontes só ganha a pagina_web.
    for tabela, linhas in dados_antes.items():
        depois_linhas = [tuple(r) for r in conn.execute(f"SELECT * FROM {tabela} ORDER BY rowid")]
        if tabela == "fontes":
            assert depois_linhas[:len(linhas)] == linhas and len(depois_linhas) == len(linhas) + 1
        else:
            assert depois_linhas == linhas, tabela
    fonte = conn.execute("SELECT * FROM fontes WHERE codigo = 'pagina_web'").fetchone()
    assert (fonte["forca"], fonte["enabled"], fonte["ia_permitida"]) == ("fraca", 0, 1)
    # A sequência de rodadas e a de lápides não voltam; a etapa da 0006 segue aceita.
    sql = ("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
           "VALUES (?, 'em_andamento', 'x', '{}', 'v', 1, ?) RETURNING id")
    assert conn.execute(sql, ("sondagem", AGORA)).fetchone()[0] == 3
    conn.execute("INSERT INTO enriquecimentos (pessoa_id, tentativas, desfecho, rodada_id, avaliado_em) "
                 "VALUES (1, 1, 'descartado_so_pos', 3, ?)", (AGORA,))
    # lapides aceita so_pos (decisão 26) e nada fora do vocabulário.
    banco.gravar_lapide(conn, "linkedin_slug", "slug-so-pos", "so_pos", AGORA, SEGREDO_TESTE)
    assert conn.execute("SELECT max(id) FROM lapides").fetchone()[0] == 4
    with pytest.raises(banco.ErroIntegridade, match="CHECK"):
        conn.execute("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, 1, 'outro', ?)",
                     ("d" * 64, AGORA))
    # O gatilho continua barrando a chave com lápide.
    with pytest.raises(banco.ErroIntegridade, match="chave com lápide"):
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (1, 'linkedin_slug', 'slug-so-pos', 1, 'manual', ?)", (AGORA,))
    conn.close()


# Migração 0008: gate e fila (só a âncora descarta, terceira camada)

def test_0008_vem_logo_depois_da_0007():
    assert _numero_da_migracao("_gate_e_fila.sql") == _numero_da_migracao("_enriquecimento.sql") + 1 == 8


def test_migracao_0008_converte_veto_em_estacionado_e_preserva_o_resto(tmp_path):
    numero = _numero_da_migracao("_gate_e_fila.sql")
    caminho = tmp_path / "v7.db"
    antigo = _banco_na_versao(caminho, numero - 1)
    for nome in ("Um", "Dois", "Três", "Quatro"):
        antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES (?, ?, ?)", (nome, AGORA, AGORA))
    antigo.execute("DELETE FROM transicoes WHERE pessoa_id = 4")
    antigo.execute("DELETE FROM pessoas WHERE id = 4")
    # Descarte por veto (o mesmo nome de status servia ao recorte) e descarte pela âncora.
    antigo.execute("UPDATE pessoas SET status = 'descartado', motivo = 'cliente' WHERE id = 1")
    antigo.execute("UPDATE pessoas SET status = 'descartado', motivo = 'so_pos' WHERE id = 2")
    antigo.execute("UPDATE pessoas SET status = 'confirmado', confirmado_em = ? WHERE id = 3", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) "
                   "VALUES (1, 1, 'descartado', 'academia', ?)", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) "
                   "VALUES (2, 1, 'descartado', 'so_pos', ?)", (AGORA,))
    antigo.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em, abordado_em, hubspot_id) "
                   "VALUES (3, 1, 'confirmado', ?, ?, 'hs-3')", (AGORA, AGORA))
    pessoas_antes = [tuple(r) for r in antigo.execute("SELECT * FROM pessoas ORDER BY id")]
    lista_antes = [tuple(r) for r in antigo.execute("SELECT * FROM pessoa_lista ORDER BY pessoa_id")]
    transicoes_antes = antigo.execute("SELECT count(*) FROM transicoes").fetchone()[0]
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (numero - 1, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    assert conn.execute("PRAGMA foreign_key_check").fetchall() == []
    # Só o descarte por veto muda: vira estacionado, com o mesmo motivo; o resto passa igual.
    pessoas = [tuple(r) for r in conn.execute("SELECT * FROM pessoas ORDER BY id")]
    assert pessoas[1:] == pessoas_antes[1:]
    assert (pessoas[0][12], pessoas[0][13]) == ("estacionado", "cliente")
    assert pessoas[0][:12] == pessoas_antes[0][:12] and pessoas[0][14:] == pessoas_antes[0][14:]
    lista = [tuple(r) for r in conn.execute("SELECT * FROM pessoa_lista ORDER BY pessoa_id")]
    assert lista[1:] == lista_antes[1:]
    assert lista[0][2:4] == ("estacionado", "academia")
    # A conversão fica nas transições.
    assert conn.execute("SELECT count(*) FROM transicoes").fetchone()[0] == transicoes_antes + 1
    assert conn.execute("SELECT de, para, motivo FROM transicoes ORDER BY id DESC").fetchone()[:] == (
        "descartado", "estacionado", "cliente")
    assert conn.execute("SELECT de, para, motivo FROM transicoes_lista WHERE evento = 'status'").fetchone()[:] == (
        "descartado", "estacionado", "academia")
    # Só a âncora descarta daqui em diante; o veto estaciona.
    with pytest.raises(banco.ErroIntegridade, match="CHECK"):
        conn.execute("UPDATE pessoas SET status = 'descartado', motivo = 'cliente' WHERE id = 1")
    conn.execute("UPDATE pessoa_lista SET status = 'a_confirmar', motivo = 'falta_empresa' WHERE pessoa_id = 1")
    conn.execute("UPDATE pessoa_lista SET status = 'a_confirmar', motivo = 'conferencia_inconclusiva' "
                 "WHERE pessoa_id = 1")
    # A sequência não volta, e os gatilhos e índices voltaram.
    novo = conn.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Nova', ?, ?) RETURNING id",
                        (AGORA, AGORA)).fetchone()[0]
    assert novo == 5
    with pytest.raises(banco.ErroIntegridade, match="confirmado_em"):
        conn.execute("UPDATE pessoas SET confirmado_em = '2027-01-01T00:00:00Z' WHERE id = 3")
    with pytest.raises(banco.ErroIntegridade, match="só anda para a frente"):
        conn.execute("UPDATE pessoa_lista SET abordado_em = '2020-01-01T00:00:00Z' WHERE pessoa_id = 3")
    nomes = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type IN ('index', 'trigger', 'table')")}
    assert {"pessoas_status", "pessoas_nome_canonico", "pessoa_lista_abordado", "pessoas_protege_criado_em",
            "pessoas_protege_confirmado_em", "pessoas_transicao_insert", "pessoas_transicao_update",
            "pessoa_lista_protege_abordado_em", "pessoa_lista_transicao_status",
            "pessoa_lista_transicao_abordagem_insert", "pessoa_lista_transicao_abordagem_update",
            "elegibilidade_lista", "transicoes_elegibilidade", "elegibilidade_lista_transicao_insert",
            "elegibilidade_lista_transicao_update"} <= nomes
    assert not {n for n in nomes if n.startswith("_")}
    # As referências a pessoas seguem valendo.
    with pytest.raises(banco.ErroIntegridade):
        conn.execute("DELETE FROM pessoas WHERE id = 2")
    conn.close()


# Migração 0009: contatos das conexões do Gaba (decisão 34)

def test_0009_vem_logo_depois_da_0008():
    assert _numero_da_migracao("_contatos_pessoa.sql") == _numero_da_migracao("_gate_e_fila.sql") + 1 == 9


def test_migracao_0009_cria_contatos_e_os_gatilhos_da_lapide(tmp_path):
    numero = _numero_da_migracao("_contatos_pessoa.sql")
    caminho = tmp_path / "v8.db"
    antigo = _banco_na_versao(caminho, numero - 1)
    antigo.execute("INSERT INTO pessoas (nome, criado_em, atualizado_em) VALUES ('Pessoa Sintética', ?, ?)",
                   (AGORA, AGORA))
    pessoas_antes = [tuple(r) for r in antigo.execute("SELECT * FROM pessoas ORDER BY id")]
    antigo.close()

    antes, depois = banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    assert (antes, depois) == (numero - 1, banco.versao_esperada())
    conn = banco.abrir(caminho, segredo=SEGREDO_TESTE)
    assert [tuple(r) for r in conn.execute("SELECT * FROM pessoas ORDER BY id")] == pessoas_antes
    nomes = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type IN ('index', 'trigger', 'table')")}
    assert {"contatos_pessoa", "contatos_pessoa_origem", "contatos_pessoa_barra_lapide",
            "lapides_apagam_contatos"} <= nomes
    inserir = ("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) "
               "VALUES ('linkedin_slug', ?, ?, ?, ?, '2026-11-12')")
    conn.execute(inserir, ("perfil-sintetico", "email", "perfil@exemplo.invalid", "export_gaba_conexoes"))
    conn.execute(inserir, ("perfil-sintetico", "telefone", "+5511987654321", "export_gaba_mensagens"))
    conn.execute(inserir, ("outro-perfil", "telefone", "+5521987654321", "export_gaba_mensagens"))
    # Unicidade por chave, tipo e valor.
    with pytest.raises(banco.ErroIntegridade, match="UNIQUE"):
        conn.execute(inserir, ("perfil-sintetico", "email", "perfil@exemplo.invalid", "fonte_publica"))
    # A lápide nova apaga os contatos da chave, e só dela.
    banco.gravar_lapide(conn, "linkedin_slug", "perfil-sintetico", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    assert [r[0] for r in conn.execute("SELECT chave FROM contatos_pessoa")] == ["outro-perfil"]
    # E a chave com lápide não recebe contato de novo.
    with pytest.raises(banco.ErroIntegridade, match="lápide"):
        conn.execute(inserir, ("perfil-sintetico", "email", "perfil@exemplo.invalid", "export_gaba_conexoes"))
    conn.close()
