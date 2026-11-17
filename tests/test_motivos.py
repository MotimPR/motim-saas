"""Contrato dos motivos: código, enum e banco nos dois sentidos."""

import ast
import re
from pathlib import Path

import pytest

from conftest import AGORA
from motim_crawler.banco import ErroIntegridade
from motim_crawler.motivos import (
    CATEGORIA,
    CATEGORIAS_FORA_DO_BANCO,
    CATEGORIAS_POR_STATUS,
    SITUACAO_POR_CATEGORIA,
    STATUS_FORA_DA_FILA,
    STATUS_POR_CATEGORIA,
    Categoria,
    Motivo,
    SituacaoFila,
    Status,
    motivo_aceito,
    situacao_aceita,
)
from motim_crawler.empresas import Rotulo
from motim_crawler.papel import FUNCOES
from motim_crawler.prefiltro import TERMOS_MARCA
from motim_crawler.rodada import Contadores

SRC = Path(__file__).resolve().parents[1] / "src" / "motim_crawler"


def _referencias_no_codigo() -> dict[str, set[str]]:
    """Nome de membro -> arquivos que o usam como Motivo.X, fora de motivos.py."""
    usos: dict[str, set[str]] = {}
    for arquivo in SRC.rglob("*.py"):
        if arquivo.name == "motivos.py":
            continue
        for no in ast.walk(ast.parse(arquivo.read_text(encoding="utf-8"))):
            if isinstance(no, ast.Attribute) and isinstance(no.value, ast.Name) and no.value.id == "Motivo":
                usos.setdefault(no.attr, set()).add(arquivo.name)
    return usos


def test_todo_motivo_que_o_codigo_produz_esta_no_enum():
    usados = set(_referencias_no_codigo())
    assert usados, "nenhum produtor encontrado: o teste não alcançou o alvo"
    assert usados <= {m.name for m in Motivo}


def test_todo_valor_do_enum_tem_quem_o_produza():
    usados = set(_referencias_no_codigo())
    sem_produtor = {m.name for m in Motivo} - usados
    assert not sem_produtor, f"motivo sem produtor: {sorted(sem_produtor)}"


def test_codigo_nao_escreve_motivo_como_texto_solto():
    # Motivo só entra como Motivo.X; texto solto escaparia do enum.
    # Rótulos de pré-filtro e de função podem ter o mesmo nome de um motivo
    # ("academia", "obituario"); eles são marcas, não motivos.
    # O rótulo da empresa no levantamento dos warm leads ("ex_cliente") também
    # é rótulo, não motivo: decide a fila da empresa, nunca o status da pessoa.
    rotulos = {nome for nome, _ in TERMOS_MARCA} | {nome for nome, _ in FUNCOES} | {r.value for r in Rotulo}
    valores = {m.value for m in Motivo} - rotulos
    for arquivo in SRC.rglob("*.py"):
        if arquivo.name == "motivos.py":
            continue
        arvore = ast.parse(arquivo.read_text(encoding="utf-8"))
        # Nome de coluna lido da linha (linha["evidencia_contraria"]) não é motivo.
        chaves = {id(n.slice) for n in ast.walk(arvore) if isinstance(n, ast.Subscript)}
        for no in ast.walk(arvore):
            if isinstance(no, ast.Constant) and isinstance(no.value, str) and id(no) not in chaves:
                assert no.value not in valores, f"{arquivo.name}: motivo como texto solto {no.value!r}"


def test_toda_categoria_e_status_estao_mapeados():
    assert set(CATEGORIA) == set(Motivo)
    assert set(CATEGORIAS_POR_STATUS) == STATUS_FORA_DA_FILA
    assert set(STATUS_POR_CATEGORIA) == set(Categoria) - CATEGORIAS_FORA_DO_BANCO


def test_descarte_sem_motivo_do_enum_e_recusado():
    c = Contadores()
    with pytest.raises(TypeError):
        c.descartar("sem_escola_curso")  # type: ignore[arg-type]
    with pytest.raises(TypeError):
        c.descartar(None)  # type: ignore[arg-type]
    c.descartar(Motivo.SEM_ESCOLA_CURSO)
    assert c.descartes_por_motivo[Motivo.SEM_ESCOLA_CURSO] == 1


@pytest.mark.parametrize("tabela", ["pessoas", "pessoa_lista"])
def test_banco_e_codigo_concordam_status_por_motivo(conn, tabela):
    """Para cada status e cada motivo (e nulo), o banco aceita sse o código aceita."""
    conn.execute("INSERT INTO pessoas (criado_em, atualizado_em) VALUES (?, ?)", (AGORA, AGORA))
    for status in Status:
        for motivo in [None, *Motivo]:
            conn.execute("SAVEPOINT s")
            try:
                if tabela == "pessoas":
                    extra = AGORA if status == Status.CONFIRMADO else None
                    conn.execute("INSERT INTO pessoas (status, motivo, confirmado_em, criado_em, atualizado_em) "
                                 "VALUES (?, ?, ?, ?, ?)", (status.value, motivo and motivo.value, extra, AGORA, AGORA))
                else:
                    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) "
                                 "VALUES (1, 1, ?, ?, ?)", (status.value, motivo and motivo.value, AGORA))
                aceitou = True
            except ErroIntegridade:
                aceitou = False
            conn.execute("ROLLBACK TO s")
            conn.execute("RELEASE s")
            assert aceitou == motivo_aceito(status, motivo), (tabela, status, motivo)


def test_vocabulario_do_banco_igual_ao_enum(conn):
    sql = conn.execute("SELECT sql FROM sqlite_master WHERE name = 'pessoas'").fetchone()[0]
    bloco = re.search(r"CHECK \(motivo IS NULL OR motivo IN \((.*?)\)\)", sql, re.S).group(1)
    no_banco = set(re.findall(r"'([a-z_]+)'", bloco))
    gravaveis = {m.value for m in Motivo if CATEGORIA[m] not in CATEGORIAS_FORA_DO_BANCO}
    assert no_banco == gravaveis
    status_banco = set(re.findall(r"'([a-z_]+)'", re.search(r"status TEXT NOT NULL DEFAULT 'candidato' CHECK \(status IN \((.*?)\)\)", sql, re.S).group(1)))
    assert status_banco == {s.value for s in Status}


def test_so_a_ancora_descarta():
    assert CATEGORIAS_POR_STATUS[Status.DESCARTADO] == {Categoria.ANCORA}
    assert {m for m in Motivo if CATEGORIA[m] == Categoria.ANCORA} == {
        Motivo.RIBEIRAO_PRETO_CONFIRMADA, Motivo.EVIDENCIA_CONTRARIA, Motivo.OBITUARIO,
        Motivo.NAO_USP, Motivo.SO_POS, Motivo.OUTRO_CURSO}
    for categoria in (Categoria.PERMANENTE, Categoria.CARGO_ATUAL, Categoria.CRM):
        assert STATUS_POR_CATEGORIA[categoria] == Status.ESTACIONADO


def test_toda_categoria_gravavel_tem_situacao_na_terceira_camada():
    assert set(SITUACAO_POR_CATEGORIA) == set(Categoria) - {Categoria.ADMISSAO, Categoria.SINCRONIA_CRM}
    assert set(SITUACAO_POR_CATEGORIA.values()) | {SituacaoFila.ELEGIVEL, SituacaoFila.AGUARDA_CONFIRMACAO} == set(
        SituacaoFila)


def test_banco_e_codigo_concordam_situacao_por_motivo(conn):
    """Terceira camada: para cada situação e cada motivo (e nulo), o banco aceita sse o código aceita."""
    conn.execute("INSERT INTO pessoas (criado_em, atualizado_em) VALUES (?, ?)", (AGORA, AGORA))
    conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                 "VALUES ('gate', 'em_andamento', 'x', '{}', 'v', 1, ?)", (AGORA,))
    for situacao in SituacaoFila:
        for motivo in [None, *Motivo]:
            conn.execute("SAVEPOINT s")
            try:
                conn.execute("INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, motivo, rodada_id, "
                             "avaliada_em) VALUES (1, 1, ?, ?, 1, ?)", (situacao.value, motivo and motivo.value, AGORA))
                aceitou = True
            except ErroIntegridade:
                aceitou = False
            conn.execute("ROLLBACK TO s")
            conn.execute("RELEASE s")
            assert aceitou == situacao_aceita(situacao, motivo), (situacao, motivo)
