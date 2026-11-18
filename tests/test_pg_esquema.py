"""Esquema banco_central no Postgres (migracoes_pg/ 0001 e 0002), contra um Postgres descartável local.

Contrato com o SQLite v10 pelo mapa (design/mapa_sqlite_banco_central.md),
vocabulário de motivos.py nos CHECK, RLS e privilégios, a lápide com hash do
cliente, os gatilhos de transição e as cargas do banco_central depois da 0002.
Pulado sem psycopg ou sem os binários do Postgres. Dados fictícios.
"""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from pathlib import Path

import pytest

from conftest import AGORA, SEGREDO_TESTE, inserir_consulta, inserir_pessoa
from motim_crawler import banco, pg_migracoes
from motim_crawler.motivos import (
    CATEGORIA,
    CATEGORIAS_FORA_DO_BANCO,
    CATEGORIAS_POR_STATUS,
    SITUACAO_POR_CATEGORIA,
    SITUACOES_SEM_MOTIVO,
    STATUS_FORA_DA_FILA,
    Motivo,
    SituacaoFila,
    Status,
    motivo_aceito,
    situacao_aceita,
)
from motim_crawler.papel import Papel

psycopg = pytest.importorskip("psycopg")
from psycopg.errors import CheckViolation, IntegrityError, NotNullViolation, UniqueViolation  # noqa: E402

RAIZ = Path(__file__).resolve().parents[1]
MAPA = RAIZ / "design" / "mapa_sqlite_banco_central.md"
PAPEIS_API = ("anon", "authenticated", "service_role")
STATUS_DO_BANCO_CENTRAL = {"na_fila", "fora_da_fila", "abordado", "convertido"}


def _hash(texto: str) -> str:
    """Hash de mentira, no formato do HMAC: o banco não confere o valor, só compara."""
    return hashlib.sha256(texto.encode("utf-8")).hexdigest()


def _um(conn, sql: str, parametros=()):
    return conn.execute(sql, parametros).fetchone()[0]


def _pessoa(conn, chave: str = "linkedin:pessoa-ficticia-1", **campos) -> int:
    base = {"chave": chave, "nome": "Pessoa Fictícia"}
    base.update(campos)
    colunas = ", ".join(base)
    marcadores = ", ".join(["%s"] * len(base))
    return _um(conn, f"insert into banco_central.pessoas ({colunas}) values ({marcadores}) returning id",
               list(base.values()))


def _lista(conn, codigo: str = "direito_usp") -> int:
    return _um(conn, "select id from banco_central.listas where codigo = %s", (codigo,))


def _rodada(conn) -> int:
    return _um(conn, "insert into banco_central.rodadas (etapa, status, escopo, parametros, versao, versao_regras, "
                     "iniciada_em) values ('gate', 'em_andamento', 'x', '{}', 'v', 1, now()) returning id")


def _aceita(conn, sql: str, parametros=()) -> bool:
    try:
        with conn.transaction(force_rollback=True):
            conn.execute(sql, parametros)
        return True
    except IntegrityError:
        return False


# O mapa


_SECAO = re.compile(r"^### `(\w+)` → `banco_central\.(\w+)`", re.M)


def ler_mapa() -> dict[str, tuple[str, list[tuple[str | None, str, str]]]]:
    """Tabela do SQLite -> (tabela do banco_central, [(coluna SQLite ou None, coluna, tipo)])."""
    partes = _SECAO.split(MAPA.read_text(encoding="utf-8"))
    mapa = {}
    for i in range(1, len(partes), 3):
        linhas = []
        for linha in partes[i + 2].splitlines():
            celulas = [c.strip() for c in linha.strip().strip("|").split("|")]
            if len(celulas) < 3 or not celulas[1].startswith("`"):
                continue
            origem = None if celulas[0] == "(só no Postgres)" else celulas[0].strip("`")
            linhas.append((origem, celulas[1].strip("`"), celulas[2].strip("`")))
        mapa[partes[i]] = (partes[i + 1], linhas)
    return mapa


def esquema_sqlite_v10(pasta: Path) -> dict[str, list[str]]:
    caminho = pasta / "v10.db"
    banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    bruta = sqlite3.connect(caminho)
    try:
        assert bruta.execute("PRAGMA user_version").fetchone()[0] == banco.versao_esperada() == 10
        tabelas = [r[0] for r in bruta.execute(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")]
        return {t: [r[1] for r in bruta.execute(f'PRAGMA table_info("{t}")')] for t in tabelas}
    finally:
        bruta.close()


def colunas_pg(conn) -> dict[str, dict[str, str]]:
    linhas = conn.execute("""
        select c.relname, a.attname, format_type(a.atttypid, a.atttypmod)
          from pg_attribute a
          join pg_class c on c.oid = a.attrelid
          join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'banco_central' and c.relkind = 'r' and a.attnum > 0 and not a.attisdropped
    """).fetchall()
    saida: dict[str, dict[str, str]] = {}
    for tabela, coluna, tipo in linhas:
        saida.setdefault(tabela, {})[coluna] = tipo
    return saida


def tabelas_da_base() -> set[str]:
    return set(re.findall(r"^create table banco_central\.(\w+)", pg_migracoes.listar()[0].sql, re.M))


def test_a_base_tem_as_16_tabelas_do_dump():
    assert len(tabelas_da_base()) == 16


def test_mapa_cobre_toda_tabela_e_coluna_do_sqlite_v10(tmp_path, banco_pg):
    sqlite_v10 = esquema_sqlite_v10(tmp_path)
    mapa = ler_mapa()
    pg = colunas_pg(banco_pg)
    assert len(sqlite_v10) == 31
    assert set(mapa) == set(sqlite_v10)
    for tabela, colunas in sqlite_v10.items():
        destino, linhas = mapa[tabela]
        assert destino in pg, tabela
        # Toda coluna do SQLite, na mesma ordem, e nenhuma a mais.
        assert [origem for origem, _, _ in linhas if origem is not None] == colunas, tabela
        for origem, coluna, tipo in linhas:
            assert coluna in pg[destino], (tabela, origem, coluna)
            assert pg[destino][coluna] == tipo, (tabela, coluna, pg[destino][coluna], tipo)
        # Tabela nova: o mapa mostra toda coluna dela, inclusive as só do Postgres.
        if destino not in tabelas_da_base():
            assert {coluna for _, coluna, _ in linhas} == set(pg[destino]), destino


def test_o_esquema_tem_a_base_as_tabelas_do_mapa_e_a_de_versao(banco_pg):
    destinos = {destino for destino, _ in ler_mapa().values()}
    assert set(colunas_pg(banco_pg)) == tabelas_da_base() | destinos | {"versao_esquema"}


# Vocabulário de motivos.py nos CHECK


def _vocabulario(conn, tabela: str, restricao: str) -> set[str]:
    definicao = _um(conn, """
        select pg_get_constraintdef(c.oid)
          from pg_constraint c
          join pg_class t on t.oid = c.conrelid
          join pg_namespace n on n.oid = t.relnamespace
         where n.nspname = 'banco_central' and t.relname = %s and c.conname = %s
    """, (tabela, restricao))
    return set(re.findall(r"'([a-z_]+)'::text", definicao))


def test_vocabulario_do_banco_igual_ao_enum(banco_pg):
    gravaveis = {m.value for m in Motivo if CATEGORIA[m] not in CATEGORIAS_FORA_DO_BANCO}
    assert _vocabulario(banco_pg, "pessoas", "pessoas_motivo_check") == gravaveis
    assert _vocabulario(banco_pg, "pessoas", "pessoas_status_check") == {s.value for s in Status}
    assert _vocabulario(banco_pg, "transicoes", "transicoes_para_check") == {s.value for s in Status}
    # pessoa_lista: o vocabulário do crawler mais o do banco_central (mapa, conflito 4).
    assert _vocabulario(banco_pg, "pessoa_lista", "pessoa_lista_status_check") == (
        {s.value for s in Status} | STATUS_DO_BANCO_CENTRAL)
    assert _vocabulario(banco_pg, "transicoes_lista", "transicoes_lista_para_check") == (
        {s.value for s in Status} | STATUS_DO_BANCO_CENTRAL)
    situacoes = {s.value for s in SituacaoFila}
    assert _vocabulario(banco_pg, "elegibilidade_lista", "elegibilidade_lista_situacao_check") == situacoes
    assert _vocabulario(banco_pg, "transicoes_elegibilidade", "transicoes_elegibilidade_para_check") == situacoes


@pytest.mark.parametrize("tabela", ["pessoas", "pessoa_lista"])
def test_cada_status_fora_da_fila_aceita_so_os_motivos_da_categoria(banco_pg, tabela):
    for status in STATUS_FORA_DA_FILA:
        esperado = {m.value for m in Motivo if CATEGORIA[m] in CATEGORIAS_POR_STATUS[status]}
        assert _vocabulario(banco_pg, tabela, f"{tabela}_{status.value}_check") - {status.value} == esperado


def test_cada_situacao_aceita_so_os_motivos_da_categoria(banco_pg):
    for situacao in set(SituacaoFila) - SITUACOES_SEM_MOTIVO:
        esperado = {m.value for m in Motivo if SITUACAO_POR_CATEGORIA.get(CATEGORIA[m]) == situacao}
        restricao = f"elegibilidade_lista_{situacao.value}_check"
        assert _vocabulario(banco_pg, "elegibilidade_lista", restricao) - {situacao.value} == esperado


@pytest.mark.parametrize("tabela", ["pessoas", "pessoa_lista"])
def test_banco_e_codigo_concordam_status_por_motivo(banco_pg, tabela):
    """Para cada status e cada motivo (e nulo), o Postgres aceita sse o código aceita."""
    pessoa_id = _pessoa(banco_pg)
    lista_id = _lista(banco_pg)
    for status in Status:
        for motivo in [None, *Motivo]:
            valor = motivo and motivo.value
            if tabela == "pessoas":
                confirmado = AGORA if status == Status.CONFIRMADO else None
                aceitou = _aceita(banco_pg, "insert into banco_central.pessoas (chave, nome, status, motivo, "
                                            "confirmado_em) values ('linkedin:outra', 'Outra', %s, %s, %s)",
                                  (status.value, valor, confirmado))
            else:
                aceitou = _aceita(banco_pg, "insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, "
                                            "motivo) values (%s, %s, %s, %s)", (pessoa_id, lista_id, status.value, valor))
            assert aceitou == motivo_aceito(status, motivo), (tabela, status, motivo)


def test_status_do_banco_central_em_pessoa_lista_nao_leva_motivo_do_crawler(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    lista_id = _lista(banco_pg)
    sql = "insert into banco_central.pessoa_lista (pessoa_id, lista_id, status, motivo) values (%s, %s, %s, %s)"
    for status in STATUS_DO_BANCO_CENTRAL:
        assert _aceita(banco_pg, sql, (pessoa_id, lista_id, status, None))
        assert not _aceita(banco_pg, sql, (pessoa_id, lista_id, status, Motivo.COTA.value))


def test_banco_e_codigo_concordam_situacao_por_motivo(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    lista_id = _lista(banco_pg)
    rodada_id = _rodada(banco_pg)
    for situacao in SituacaoFila:
        for motivo in [None, *Motivo]:
            aceitou = _aceita(banco_pg, "insert into banco_central.elegibilidade_lista (pessoa_id, lista_id, situacao, "
                                        "motivo, rodada_id, avaliada_em) values (%s, %s, %s, %s, %s, now())",
                              (pessoa_id, lista_id, situacao.value, motivo and motivo.value, rodada_id))
            assert aceitou == situacao_aceita(situacao, motivo), (situacao, motivo)


def test_papel_aceita_os_dois_vocabularios(banco_pg):
    sql = "insert into banco_central.pessoas (chave, nome, papel) values ('linkedin:p', 'P', %s)"
    for papel in [*(p.value for p in Papel), "fora"]:
        assert _aceita(banco_pg, sql, (papel,)), papel
    assert not _aceita(banco_pg, sql, ("chefe",))


# Segurança


def test_rls_ligada_e_forcada_em_toda_tabela(banco_pg):
    linhas = banco_pg.execute("""
        select c.relname, c.relrowsecurity, c.relforcerowsecurity
          from pg_class c join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'banco_central' and c.relkind in ('r', 'p')
    """).fetchall()
    assert len(linhas) == 41
    assert [t for t, ligada, forcada in linhas if not (ligada and forcada)] == []


def test_o_teste_parte_do_pior_caso_de_privilegio_padrao(banco_pg):
    # Sem os revokes das migrações, objeto novo daria tudo aos papéis da API.
    banco_pg.execute("create table public.sonda (id integer)")
    assert _um(banco_pg, "select has_table_privilege('anon', 'public.sonda', 'SELECT')")


def test_papeis_da_api_nao_alcancam_nada_do_esquema(banco_pg):
    for papel in PAPEIS_API:
        assert not _um(banco_pg, "select has_schema_privilege(%s, 'banco_central', 'USAGE')", (papel,))
        assert not _um(banco_pg, "select has_schema_privilege(%s, 'banco_central', 'CREATE')", (papel,))
    papeis = list(PAPEIS_API)
    relacoes = banco_pg.execute("""
        select r.papel, c.relname, p.priv
          from pg_class c join pg_namespace n on n.oid = c.relnamespace
         cross join unnest(%s::text[]) as r(papel)
         cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) as p(priv)
         where n.nspname = 'banco_central' and c.relkind in ('r', 'p', 'v', 'm')
           and has_table_privilege(r.papel, c.oid, p.priv)
    """, (papeis,)).fetchall()
    assert relacoes == []
    sequencias = banco_pg.execute("""
        select r.papel, c.relname
          from pg_class c join pg_namespace n on n.oid = c.relnamespace
         cross join unnest(%s::text[]) as r(papel)
         where n.nspname = 'banco_central' and c.relkind = 'S'
           and (has_sequence_privilege(r.papel, c.oid, 'USAGE') or has_sequence_privilege(r.papel, c.oid, 'SELECT')
                or has_sequence_privilege(r.papel, c.oid, 'UPDATE'))
    """, (papeis,)).fetchall()
    assert sequencias == []
    funcoes = banco_pg.execute("""
        select r.papel, f.proname
          from pg_proc f join pg_namespace n on n.oid = f.pronamespace
         cross join unnest(%s::text[]) as r(papel)
         where n.nspname = 'banco_central' and has_function_privilege(r.papel, f.oid, 'EXECUTE')
    """, (papeis,)).fetchall()
    assert funcoes == []
    tipos = banco_pg.execute("""
        select r.papel, t.typname
          from pg_type t join pg_namespace n on n.oid = t.typnamespace
         cross join unnest(%s::text[]) as r(papel)
         where n.nspname = 'banco_central' and t.typtype = 'd' and has_type_privilege(r.papel, t.oid, 'USAGE')
    """, (papeis,)).fetchall()
    assert tipos == []
    # E as contagens provam que a busca alcançou os objetos.
    assert _um(banco_pg, "select count(*) from pg_proc f join pg_namespace n on n.oid = f.pronamespace "
                         "where n.nspname = 'banco_central'") >= 14
    assert _um(banco_pg, "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace "
                         "where n.nspname = 'banco_central' and c.relkind = 'v'") == 2


def test_nenhuma_politica_de_rls(banco_pg):
    # Como em produção: sem política, só quem passa por cima da RLS lê.
    assert _um(banco_pg, "select count(*) from pg_policies where schemaname = 'banco_central'") == 0


# Lápide com hash do cliente


def _identificador(conn, pessoa_id: int, valor: str, chave_hash: str, versao_hash: int = 1) -> None:
    conn.execute("insert into banco_central.identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde, "
                 "chave_hash, versao_hash) values (%s, 'linkedin_slug', %s, 1, 'manual', now(), %s, %s)",
                 (pessoa_id, valor, chave_hash, versao_hash))


def _contato(conn, chave: str, chave_hash: str, versao_hash: int = 1) -> None:
    conn.execute("insert into banco_central.contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em, "
                 "chave_hash, versao_hash) values ('linkedin_slug', %s, 'email', 'ficticio@exemplo.test', "
                 "'export_gaba_conexoes', current_date, %s, %s)", (chave, chave_hash, versao_hash))


def _lapide(conn, chave_hash: str, versao_hash: int | None = 1) -> None:
    conn.execute("insert into banco_central.lapides (chave_hash, motivo, versao_hash) values (%s, 'pediu_nao_abordar', %s)",
                 (chave_hash, versao_hash))


def test_barra_lapide_recusa_identificador_com_lapide(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    _lapide(banco_pg, _hash("linkedin_slug:com-lapide"))
    with pytest.raises(CheckViolation, match="chave com lápide"):
        _identificador(banco_pg, pessoa_id, "com-lapide", _hash("linkedin_slug:com-lapide"))
    _identificador(banco_pg, pessoa_id, "sem-lapide", _hash("linkedin_slug:sem-lapide"))
    assert _um(banco_pg, "select count(*) from banco_central.identificadores") == 1


def test_barra_lapide_recusa_contato_com_lapide(banco_pg):
    _lapide(banco_pg, _hash("linkedin_slug:com-lapide"))
    with pytest.raises(CheckViolation, match="contato de chave com lápide"):
        _contato(banco_pg, "com-lapide", _hash("linkedin_slug:com-lapide"))


def test_barra_lapide_falha_fechado_com_lapide_de_outra_versao(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    _lapide(banco_pg, _hash("v2:outra"), versao_hash=2)
    with pytest.raises(CheckViolation) as erro:
        _identificador(banco_pg, pessoa_id, "qualquer", _hash("linkedin_slug:qualquer"), versao_hash=1)
    mensagem = str(erro.value)
    assert "versao_hash 1" in mensagem
    # O código lê "lápide" na mensagem como recusa da pessoa; esta não é.
    assert "lápide" not in mensagem


def test_identificador_sem_hash_nao_entra(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    with pytest.raises(NotNullViolation):
        banco_pg.execute("insert into banco_central.identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                         "values (%s, 'apollo', 'x', 1, 'manual', now())", (pessoa_id,))


def test_hash_fora_do_formato_nao_entra(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    with pytest.raises(CheckViolation):
        _identificador(banco_pg, pessoa_id, "x", "ABC")


def test_lapide_nova_apaga_contato_da_mesma_chave(banco_pg):
    _contato(banco_pg, "vai-sair", _hash("linkedin_slug:vai-sair"))
    _contato(banco_pg, "fica", _hash("linkedin_slug:fica"))
    _lapide(banco_pg, _hash("linkedin_slug:vai-sair"))
    assert banco_pg.execute("select chave from banco_central.contatos_pessoa").fetchall() == [("fica",)]


def test_lapide_nova_exige_versao(banco_pg):
    with pytest.raises(CheckViolation, match="lapides_versao_hash_obrigatoria"):
        _lapide(banco_pg, _hash("sem-versao"), versao_hash=None)
    assert not _aceita(banco_pg, "insert into banco_central.lapides (chave_hash, motivo, versao_hash) "
                                 "values (%s, 'outro_motivo', 1)", (_hash("x"),))
    assert _aceita(banco_pg, "insert into banco_central.lapides (chave_hash, motivo, versao_hash) "
                             "values (%s, 'so_pos', 1)", (_hash("x"),))


# Gatilhos de transição e datas protegidas


def test_transicoes_de_pessoa(banco_pg):
    pessoa_id = _pessoa(banco_pg, atualizado_em=AGORA)
    banco_pg.execute("update banco_central.pessoas set status = 'a_confirmar', motivo = 'falta_curso', "
                     "atualizado_em = '2026-11-14T08:00:00Z' where id = %s", (pessoa_id,))
    banco_pg.execute("update banco_central.pessoas set cargo = 'Diretora' where id = %s", (pessoa_id,))
    banco_pg.execute("update banco_central.pessoas set motivo = 'cota' where id = %s", (pessoa_id,))
    linhas = banco_pg.execute("select de, para, motivo, to_char(em at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') "
                              "from banco_central.transicoes where pessoa_id = %s order by id", (pessoa_id,)).fetchall()
    assert linhas == [
        (None, "candidato", None, AGORA),
        ("candidato", "a_confirmar", "falta_curso", "2026-11-14T08:00:00Z"),
        ("a_confirmar", "a_confirmar", "cota", "2026-11-14T08:00:00Z"),
    ]


def test_transicoes_de_lista_status_e_abordagem(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    lista_id = _lista(banco_pg)
    banco_pg.execute("insert into banco_central.pessoa_lista (pessoa_id, lista_id) values (%s, %s)", (pessoa_id, lista_id))
    chave = (pessoa_id, lista_id)
    banco_pg.execute("update banco_central.pessoa_lista set status = 'em_analise' where pessoa_id = %s and lista_id = %s", chave)
    banco_pg.execute("update banco_central.pessoa_lista set abordado_em = %s, hubspot_id = '101' "
                     "where pessoa_id = %s and lista_id = %s", (AGORA, *chave))
    # Status do banco_central (carga do Cowork) também vira transição.
    banco_pg.execute("update banco_central.pessoa_lista set status = 'fora_da_fila' where pessoa_id = %s and lista_id = %s", chave)
    linhas = banco_pg.execute("select evento, de, para, hubspot_id from banco_central.transicoes_lista "
                              "where pessoa_id = %s order by id", (pessoa_id,)).fetchall()
    assert linhas == [
        ("status", "candidato", "em_analise", None),
        ("abordagem", "em_analise", "em_analise", "101"),
        ("status", "em_analise", "fora_da_fila", None),
    ]
    with pytest.raises(CheckViolation, match="abordado_em só anda para a frente"):
        banco_pg.execute("update banco_central.pessoa_lista set abordado_em = '2026-01-01T00:00:00Z' "
                         "where pessoa_id = %s and lista_id = %s", chave)
    with pytest.raises(CheckViolation):
        banco_pg.execute("update banco_central.pessoa_lista set hubspot_id = null where pessoa_id = %s and lista_id = %s", chave)


def test_entrada_ja_abordada_vira_transicao_de_abordagem(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    banco_pg.execute("insert into banco_central.pessoa_lista (pessoa_id, lista_id, abordado_em, hubspot_id) "
                     "values (%s, %s, now(), '202')", (pessoa_id, _lista(banco_pg, "warm_leads")))
    assert banco_pg.execute("select evento, de, para, hubspot_id from banco_central.transicoes_lista").fetchall() == [
        ("abordagem", None, "candidato", "202")]


def test_transicoes_de_elegibilidade(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    lista_id = _lista(banco_pg)
    rodada_id = _rodada(banco_pg)
    banco_pg.execute("insert into banco_central.elegibilidade_lista (pessoa_id, lista_id, situacao, rodada_id, avaliada_em) "
                     "values (%s, %s, 'elegivel', %s, now())", (pessoa_id, lista_id, rodada_id))
    banco_pg.execute("update banco_central.elegibilidade_lista set situacao = 'pendente', motivo = 'falta_curso' "
                     "where pessoa_id = %s", (pessoa_id,))
    banco_pg.execute("update banco_central.elegibilidade_lista set disparados = '[\"falta_curso\"]' where pessoa_id = %s",
                     (pessoa_id,))
    linhas = banco_pg.execute("select de, para, motivo, rodada_id from banco_central.transicoes_elegibilidade "
                              "order by id").fetchall()
    assert linhas == [(None, "elegivel", None, rodada_id), ("elegivel", "pendente", "falta_curso", rodada_id)]


def test_datas_da_pessoa_protegidas_contra_reescrita(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    with pytest.raises(CheckViolation, match="criado_em é protegido contra reescrita"):
        banco_pg.execute("update banco_central.pessoas set criado_em = now() - interval '1 day' where id = %s", (pessoa_id,))
    banco_pg.execute("update banco_central.pessoas set confirmado_em = %s where id = %s", (AGORA, pessoa_id))
    with pytest.raises(CheckViolation, match="confirmado_em é protegido contra reescrita"):
        banco_pg.execute("update banco_central.pessoas set confirmado_em = now() where id = %s", (pessoa_id,))


# Vínculos, empresas e evidências


def test_vinculo_ate_e_atual_andam_juntos(banco_pg):
    pessoa_id = _pessoa(banco_pg)
    empresa_id = _um(banco_pg, "insert into banco_central.empresas (chave, nome) values ('nome:empresa ficticia', "
                               "'Empresa Fictícia') returning id")
    # Pelo crawler: abre e fecha com ate.
    vinculo = _um(banco_pg, "insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, fonte) "
                            "values (%s, %s, 'Diretora', 'manual') returning id", (pessoa_id, empresa_id))
    with pytest.raises(UniqueViolation):
        banco_pg.execute("insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, fonte) "
                         "values (%s, %s, 'Outra', 'manual')", (pessoa_id, empresa_id))
    banco_pg.execute("update banco_central.vinculos set ate = now() + interval '1 hour' where id = %s", (vinculo,))
    assert banco_pg.execute("select atual, fim is not null from banco_central.vinculos where id = %s",
                            (vinculo,)).fetchone() == (False, True)
    # Pelo banco_central: abre e fecha com atual e fim.
    outro = _um(banco_pg, "insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, fonte) "
                          "values (%s, %s, 'Head', 'cowork_sales_navigator') returning id", (pessoa_id, empresa_id))
    banco_pg.execute("update banco_central.vinculos set atual = false, fim = current_date where id = %s", (outro,))
    assert _um(banco_pg, "select ate >= visto_em from banco_central.vinculos where id = %s", (outro,))
    # Mês do crawler: dia 1, com a precisão.
    assert _aceita(banco_pg, "update banco_central.vinculos set inicio = '2024-03-01', inicio_precisao = 'mes' "
                             "where id = %s", (outro,))
    assert not _aceita(banco_pg, "update banco_central.vinculos set inicio = '2024-03-15', inicio_precisao = 'mes' "
                                 "where id = %s", (outro,))


def test_empresa_do_crawler_segue_as_regras_dele_e_a_antiga_nao_muda(banco_pg):
    sql = ("insert into banco_central.empresas (tipo_chave, chave, chave_fraca, nome, nome_canonico, origem) "
           "values (%s, %s, %s, 'Empresa Fictícia', 'empresa ficticia', 'warm_leads')")
    assert _aceita(banco_pg, sql, ("linkedin_empresa", "linkedin:empresa-ficticia", False))
    assert _aceita(banco_pg, sql, ("nome", "nome:empresa ficticia", True))
    assert not _aceita(banco_pg, sql, ("linkedin_empresa", "empresa-ficticia", False))  # sem o prefixo
    assert not _aceita(banco_pg, sql, ("nome", "nome:empresa ficticia", False))  # nome é chave fraca
    assert not _aceita(banco_pg, sql, ("dominio", "dominio:Exemplo.test", False))  # caixa alta
    # Linha antiga (sem tipo_chave): nada do crawler é exigido.
    assert _aceita(banco_pg, "insert into banco_central.empresas (chave, nome) values ('qualquer-coisa', 'X')")
    empresa_id = _um(banco_pg, "insert into banco_central.empresas (chave, nome) values ('nome:x', 'X') returning id")
    assert _aceita(banco_pg, "insert into banco_central.empresa_lista (empresa_id, lista_id, rotulo, prioridade) "
                             "values (%s, %s, 'texto livre', 'alta')", (empresa_id, _lista(banco_pg, "warm_leads")))


def test_chave_dedup_igual_a_do_sqlite(conn, banco_pg):
    """A chave de dedup gerada no Postgres dá o mesmo texto da do SQLite, com e sem as partes opcionais."""
    pessoa_sq = inserir_pessoa(conn)
    consulta_sq = inserir_consulta(conn)
    pessoa_pg = _pessoa(banco_pg)
    consulta_pg = _um(banco_pg, "insert into banco_central.consultas (fonte, texto, criada_em) "
                                "values ('manual', 'consulta ficticia', now()) returning id")
    casos = [(None, False, None), ("https://exemplo.test/a", True, None), ("https://exemplo.test/b", False, "export-2026")]
    for url, com_consulta, ref in casos:
        sq = conn.execute(
            "INSERT INTO evidencias (pessoa_id, fonte, consulta_id, url, trecho, prova, forca, coletada_em, versao_regras, "
            "ref_origem) VALUES (?, 'manual', ?, ?, 'trecho', 'cargo', 'fraca', ?, 1, ?) RETURNING chave_dedup",
            (pessoa_sq, consulta_sq if com_consulta else None, url, AGORA, ref)).fetchone()[0]
        pg = _um(banco_pg,
                 "insert into banco_central.evidencias (pessoa_id, fonte, consulta_id, url, trecho, prova, forca, "
                 "coletada_em, versao_regras, ref_origem) values (%s, 'manual', %s, %s, 'trecho', 'cargo', 'fraca', "
                 "now(), 1, %s) returning chave_dedup",
                 (pessoa_pg, consulta_pg if com_consulta else None, url, ref))
        trocar = {str(pessoa_sq): "P", str(consulta_sq): "C"}
        normal_sq = "|".join(trocar.get(p, p) if i in (0, 3) else p for i, p in enumerate(sq.split("|")))
        trocar = {str(pessoa_pg): "P", str(consulta_pg): "C"}
        normal_pg = "|".join(trocar.get(p, p) if i in (0, 3) else p for i, p in enumerate(pg.split("|")))
        assert normal_pg == normal_sq, (url, com_consulta, ref)


# As cargas do banco_central continuam funcionando depois da 0002


def _apollo(cargo: str) -> str:
    return json.dumps([{
        "l": "D", "cid": "apl-ficticio-1", "pch": "linkedin:pessoa-ficticia-a", "n": "Pessoa Fictícia A", "t": cargo,
        "ci": "São Paulo", "pa": "Brazil", "se": "director", "de": "legal", "ech": "linkedin:empresa-ficticia-a",
        "ef": False, "en": "Empresa Fictícia A", "ed": "exemplo.test", "emp": 300, "ind": "software",
        "em": [["ficticia-a@exemplo.test", "verified"]], "ph": [],
    }])


def _cowork(*linhas: list[str]) -> str:
    cabecalho = ["url_perfil", "nome", "cargo", "empresa", "url_empresa_linkedin", "funcionarios", "turma",
                 "ano_conclusao", "papel_sugerido", "tempo_no_cargo", "grau", "conversou_com_ceo"]
    return json.dumps([cabecalho, *linhas])


def test_cargas_e_visoes_do_banco_central_continuam_funcionando(banco_pg):
    assert _um(banco_pg, "select banco_central.carga_apollo(%s::jsonb)", (_apollo("Diretora Jurídica"),)) == 1
    # De novo, com outro cargo: não duplica, e o vínculo aberto na mesma empresa fica um só.
    assert _um(banco_pg, "select banco_central.carga_apollo(%s::jsonb)", (_apollo("Diretora Executiva"),)) == 1
    assert _um(banco_pg, "select count(*) from banco_central.vinculos where ate is null") == 1

    banco_pg.execute("insert into banco_central.listas (codigo, nome, tipo) values "
                     "('sales_navigator_1o_grau', 'Sales Navigator 1º grau', 'origem')")
    linha_b = ["https://www.linkedin.com/in/pessoa-ficticia-b", "Pessoa Fictícia B", "Head de Marketing",
               "Empresa Fictícia B", "https://www.linkedin.com/company/empresa-ficticia-b", "201-500", "2008", "2012",
               "decisor", "2 anos 3 meses", "1", "sim"]
    assert _um(banco_pg, "select banco_central.carga_cowork_1o_grau(%s::jsonb)", (_cowork(linha_b),)) == {
        "carregadas": 1, "fora_sem_graduacao": 0}
    # Mudou de cargo: a carga fecha o vínculo antigo (o gatilho preenche ate) e abre outro.
    linha_b2 = [*linha_b[:2], "Diretora de Marketing", *linha_b[3:]]
    banco_pg.execute("select banco_central.carga_cowork_1o_grau(%s::jsonb)", (_cowork(linha_b2),))
    pessoa_b = _um(banco_pg, "select id from banco_central.pessoas where chave = 'linkedin:pessoa-ficticia-b'")
    vinculos = banco_pg.execute("select cargo, atual, ate is not null from banco_central.vinculos "
                                "where pessoa_id = %s order by id", (pessoa_b,)).fetchall()
    assert vinculos == [("Head de Marketing", False, True), ("Diretora de Marketing", True, False)]
    # Só pós: sai da fila pela carga, e a mudança de status vira transição.
    linha_pos = [*linha_b2[:6], "só pós", *linha_b2[7:]]
    assert _um(banco_pg, "select banco_central.carga_cowork_1o_grau(%s::jsonb)", (_cowork(linha_pos),)) == {
        "carregadas": 0, "fora_sem_graduacao": 1}
    assert banco_pg.execute("select de, para from banco_central.transicoes_lista where pessoa_id = %s "
                            "and evento = 'status'", (pessoa_b,)).fetchall() == [("candidato", "fora_da_fila")]

    # Toda pessoa nova ganhou status candidato e a transição de entrada.
    assert banco_pg.execute("select distinct status from banco_central.pessoas").fetchall() == [("candidato",)]
    assert _um(banco_pg, "select count(*) from banco_central.transicoes") == _um(
        banco_pg, "select count(*) from banco_central.pessoas") == 2
    assert _um(banco_pg, "select count(*) from banco_central.v_contatos") == 2
    fila = banco_pg.execute("select nome, status_lista, motivo_saida from banco_central.v_fila_direito_usp "
                            "order by nome").fetchall()
    assert fila == [("Pessoa Fictícia A", "candidato", None), ("Pessoa Fictícia B", "fora_da_fila", "sem_graduacao")]
