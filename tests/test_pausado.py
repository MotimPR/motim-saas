"""Pausado volta para a reconfirmação do Cowork: prazo, motivo e quem pausou.

Dados sintéticos, sem rede. A volta usa a mesma lista do dia
(``montar_lista_do_dia`` e ``chave_de_ordem``) e a mesma regra de status
(``status_a_gravar``); toda mudança de status passa pelos gatilhos de
transição.
"""

import csv
import io
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, inserir_pessoa
from motim_crawler import cowork
from motim_crawler.cli import main
from motim_crawler.fila import (
    DIAS_PARA_REVER_PAUSADO,
    LISTA_DIREITO_USP,
    MOTIVO_VALOR_GATE,
    MOTIVO_VALOR_RECONFIRMACAO,
    PAUSAS_DA_AUTOMACAO,
    mudar_status_na_lista,
    pausado_volta_a_reconfirmar,
)
from motim_crawler.motivos import Motivo, Status
from motim_crawler.relogio import iso, relogio_fixo

POSICAO = Motivo.POSICAO_NOVA_FORA_DO_PERFIL
CARGO_VELHO = "2026-01-02T00:00:00Z"
FORA_DO_PERFIL = {"cargo_atual": "Advogado", "empresa_atual": "Gama Advogados", "resultado": "não confere"}


# Regra pura

def test_prazo_e_hipotese_da_revisao_anual():
    assert DIAS_PARA_REVER_PAUSADO == 365
    assert PAUSAS_DA_AUTOMACAO == {MOTIVO_VALOR_GATE, MOTIVO_VALOR_RECONFIRMACAO}


@pytest.mark.parametrize("dias, volta", [(1, False), (365, False), (366, True)])
def test_o_ultimo_dia_do_prazo_ainda_conta_como_pausa(dias, volta):
    pausado_em = MOMENTO - timedelta(days=dias)
    assert pausado_volta_a_reconfirmar(POSICAO, MOTIVO_VALOR_GATE, pausado_em, None, MOMENTO) is volta


def test_a_reconfirmacao_concluida_recomeca_o_prazo():
    velho = MOMENTO - timedelta(days=800)
    assert pausado_volta_a_reconfirmar(POSICAO, MOTIVO_VALOR_RECONFIRMACAO, velho, None, MOMENTO)
    assert not pausado_volta_a_reconfirmar(POSICAO, MOTIVO_VALOR_RECONFIRMACAO, velho,
                                           MOMENTO - timedelta(days=10), MOMENTO)


@pytest.mark.parametrize("motivo, valor", [
    (POSICAO, "marcado à mão pelo Gaba"),
    (POSICAO, None),
    (None, MOTIVO_VALOR_GATE),
    (Motivo.ACADEMIA, MOTIVO_VALOR_GATE),
])
def test_so_volta_a_pausa_da_automacao_pela_posicao_nova(motivo, valor):
    assert not pausado_volta_a_reconfirmar(motivo, valor, MOMENTO - timedelta(days=900), None, MOMENTO)


def test_sem_data_nao_volta_e_prazo_precisa_ser_positivo():
    assert not pausado_volta_a_reconfirmar(POSICAO, MOTIVO_VALOR_GATE, None, None, MOMENTO)
    with pytest.raises(ValueError):
        pausado_volta_a_reconfirmar(POSICAO, MOTIVO_VALOR_GATE, MOMENTO, None, MOMENTO, dias=0)


# Pelo banco e pela CLI

def _pessoa(conn, slug, *, nota=50, status="confirmado", cargo="Diretora Financeira", empresa=None,
            papel="decisor", cargo_conferido_em=CARGO_VELHO):
    pid = inserir_pessoa(conn, nome=f"Pessoa {slug}", cargo=cargo, empresa=empresa or f"Empresa {slug}",
                         papel=papel, nota=nota, confirmado_em=AGORA, cargo_conferido_em=cargo_conferido_em,
                         status=status)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'manual', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, ?, ?)",
                 (pid, status, AGORA))
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', 'forte', ?, 1)", (pid, AGORA))
    return pid


def _pausar(conn, pid, quando, valor=MOTIVO_VALOR_GATE):
    """Pausa pelo caminho de quem grava status (o gatilho registra a transição)."""
    mudar_status_na_lista(conn, pid, 1, Status.PAUSADO, POSICAO, valor, quando)


def _dia(dias):
    return MOMENTO + timedelta(days=dias)


def _rodar(caminho, *args, quando=MOMENTO):
    saida = io.StringIO()
    codigo = main(["--db", str(caminho), *args], relogio=relogio_fixo(quando), saida=saida)
    return codigo, saida.getvalue()


def _gerar(caminho, quando=MOMENTO):
    codigo, texto = _rodar(caminho, "cowork", "gerar", "--data", quando.date().isoformat(), "--apply", quando=quando)
    assert codigo == 0, texto
    return caminho.parent / "cowork" / f"cowork-direito_usp-{quando.date().isoformat()}.csv"


def _importar(caminho, arquivo_gerado, destino, resultados, quando=MOMENTO):
    linhas = list(csv.DictReader(io.StringIO(arquivo_gerado.read_text(encoding="utf-8-sig"))))
    for linha in linhas:
        linha.update(resultados[int(linha["pessoa_id"])])
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=cowork.COLUNAS, lineterminator="\n")
    escritor.writeheader()
    escritor.writerows(linhas)
    destino.write_text(buffer.getvalue(), encoding="utf-8")
    codigo, texto = _rodar(caminho, "cowork", "importar", "--arquivo", str(destino), "--apply", quando=quando)
    assert codigo == 0, texto


def _lista_do_dia(conn, quando):
    planejada = cowork.planejar_lista(conn, LISTA_DIREITO_USP, quando.date(), relogio=relogio_fixo(quando))
    return [(linha.pessoa_id, linha.tipo.value) for linha in planejada.linhas]


def _status(conn, pid):
    pl = conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    p = conn.execute("SELECT status, motivo FROM pessoas WHERE id = ?", (pid,)).fetchone()
    assert tuple(pl) == tuple(p)
    return tuple(pl)


def _transicoes(conn, pid):
    return [tuple(r) for r in conn.execute(
        "SELECT de, para, motivo, motivo_valor FROM transicoes_lista WHERE pessoa_id = ? AND evento = 'status' "
        "ORDER BY id", (pid,))]


def test_pausado_pela_reconfirmacao_volta_depois_do_prazo_e_a_transicao_fica_registrada(tmp_path, caminho_banco,
                                                                                         conn):
    pid = _pessoa(conn, "pausada", empresa="Alfa S.A.")
    gerado = _gerar(caminho_banco)
    _importar(caminho_banco, gerado, tmp_path / "d0.csv", {pid: FORA_DO_PERFIL})
    assert _status(conn, pid) == ("pausado", "posicao_nova_fora_do_perfil")
    assert _transicoes(conn, pid)[-1] == ("confirmado", "pausado", "posicao_nova_fora_do_perfil",
                                          MOTIVO_VALOR_RECONFIRMACAO)

    # Dentro do prazo, não volta; no dia seguinte ao prazo, volta como reconfirmação.
    assert _lista_do_dia(conn, _dia(DIAS_PARA_REVER_PAUSADO)) == []
    volta = _dia(DIAS_PARA_REVER_PAUSADO + 1)
    assert _lista_do_dia(conn, volta) == [(pid, "reconfirmar")]

    # Cargo mudou para um que serve: a mesma regra reabre o gate, pelo gatilho.
    gerado = _gerar(caminho_banco, volta)
    serve = {"cargo_atual": "CEO", "empresa_atual": "Beta Ltda", "resultado": "não confere"}
    _importar(caminho_banco, gerado, tmp_path / "d366.csv", {pid: serve}, volta)
    assert _status(conn, pid) == ("a_confirmar", "cargo_desatualizado")
    assert _transicoes(conn, pid)[-1] == ("pausado", "a_confirmar", "cargo_desatualizado", MOTIVO_VALOR_RECONFIRMACAO)
    geral = conn.execute("SELECT de, para FROM transicoes WHERE pessoa_id = ? ORDER BY id DESC LIMIT 1",
                         (pid,)).fetchone()
    assert tuple(geral) == ("pausado", "a_confirmar")

    # E no dia seguinte entra na reconfirmação de quem vai receber mensagem.
    assert _lista_do_dia(conn, volta + timedelta(days=1)) == [(pid, "reconfirmar")]


def test_pausado_que_confere_ainda_fora_do_perfil_segue_pausado_e_o_prazo_recomeca(tmp_path, caminho_banco, conn):
    pid = _pessoa(conn, "segue", empresa="Alfa S.A.")
    _importar(caminho_banco, _gerar(caminho_banco), tmp_path / "d0.csv", {pid: FORA_DO_PERFIL})
    volta = _dia(DIAS_PARA_REVER_PAUSADO + 1)
    gerado = _gerar(caminho_banco, volta)
    antes = _transicoes(conn, pid)
    _importar(caminho_banco, gerado, tmp_path / "d366.csv", {pid: {"resultado": "confere"}}, volta)
    assert _status(conn, pid) == ("pausado", "posicao_nova_fora_do_perfil")
    assert _transicoes(conn, pid) == antes  # nada mudou, nenhuma transição
    assert conn.execute("SELECT cargo_conferido_em FROM pessoas WHERE id = ?", (pid,)).fetchone()[0] == iso(volta)
    # O prazo conta da reconfirmação concluída.
    assert _lista_do_dia(conn, volta + timedelta(days=DIAS_PARA_REVER_PAUSADO)) == []
    assert _lista_do_dia(conn, volta + timedelta(days=DIAS_PARA_REVER_PAUSADO + 1)) == [(pid, "reconfirmar")]


def test_pausado_cujo_cargo_agora_serve_volta_a_confirmado_pela_mesma_regra(tmp_path, caminho_banco, conn):
    pid = _pessoa(conn, "serve")
    _pausar(conn, pid, CARGO_VELHO)
    volta = _dia(DIAS_PARA_REVER_PAUSADO + 1)
    gerado = _gerar(caminho_banco, volta)
    _importar(caminho_banco, gerado, tmp_path / "r.csv", {pid: {"resultado": "confere"}}, volta)
    assert _status(conn, pid) == ("confirmado", None)
    assert _transicoes(conn, pid)[-1] == ("pausado", "confirmado", None, None)


def test_pausa_marcada_por_uma_pessoa_nao_volta_sozinha(conn):
    pid = _pessoa(conn, "manual")
    _pausar(conn, pid, CARGO_VELHO, valor="marcado à mão pelo Gaba")
    assert _lista_do_dia(conn, _dia(DIAS_PARA_REVER_PAUSADO * 3)) == []


def test_pausado_com_veto_que_a_conferencia_nao_resolve_nao_volta(conn):
    pid = _pessoa(conn, "cliente")
    _pausar(conn, pid, CARGO_VELHO)
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'cliente', 'manual', ?, ?)", (pid, AGORA, AGORA))
    assert _lista_do_dia(conn, _dia(DIAS_PARA_REVER_PAUSADO + 1)) == []


def test_pausado_so_ocupa_a_vaga_de_reconfirmacao_que_sobra(conn):
    quando = _dia(DIAS_PARA_REVER_PAUSADO + 1)
    pausados = [_pessoa(conn, f"pausado{i}", nota=90) for i in range(2)]
    for pid in pausados:
        _pausar(conn, pid, CARGO_VELHO)
    # Quem vai receber mensagem vem antes, mesmo com nota menor.
    mensagem = [_pessoa(conn, f"mensagem{i}", nota=40) for i in range(2)]
    lista = _lista_do_dia(conn, quando)
    reconfirmar = [pid for pid, tipo in lista if tipo == "reconfirmar"]
    assert reconfirmar == [*mensagem, pausados[0]]
    assert len(reconfirmar) == cowork.CAPACIDADE_DIARIA.reconfirmacoes


def test_pausado_segue_o_teto_por_empresa_do_dia(conn):
    quando = _dia(DIAS_PARA_REVER_PAUSADO + 1)
    ids = [_pessoa(conn, f"mesma{i}", empresa="Alfa S.A.", nota=90 - i) for i in range(3)]
    for pid in ids:
        _pausar(conn, pid, CARGO_VELHO)
    assert _lista_do_dia(conn, quando) == [(ids[0], "reconfirmar"), (ids[1], "reconfirmar")]
