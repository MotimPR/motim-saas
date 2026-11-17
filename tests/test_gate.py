"""Etapa do gate (passo 4): grava o status da lista e a terceira camada. Sem rede, dados sintéticos."""

import io
import json
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, SEGREDO_TESTE, inserir_pessoa, registrar_sincronizacao
from motim_crawler import cowork, gate as modulo_gate
from motim_crawler import rodada as motor
from motim_crawler.cli import main
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    fila_de_abordagem,
    montar_leva_do_banco,
)
from motim_crawler.gate import Gate
from motim_crawler.motivos import SITUACOES_SEM_MOTIVO, Motivo, SituacaoFila, Status
from motim_crawler.relogio import iso, relogio_fixo

CARGO_VELHO = "2026-01-02T00:00:00Z"


def _pessoa(conn, slug, *, status="em_analise", motivo=None, papel="decisor", empresa=None, nota=50,
            confirmada=False, cargo_conferido_em=None, marcas=(), unidade="largo", forca="forte",
            cargo="Diretora Financeira"):
    pid = inserir_pessoa(conn, nome=f"Pessoa {slug}", cargo=cargo,
                         empresa=f"Empresa {slug}" if empresa is None else (empresa or None),
                         papel=papel, nota=nota, unidade=unidade, marcas=json.dumps(list(marcas)),
                         status=status, motivo=motivo, confirmado_em=AGORA if confirmada else None,
                         cargo_conferido_em=cargo_conferido_em)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'manual', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', ?, ?, 1)", (pid, forca, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, motivo, atualizado_em) VALUES (?, 1, ?, ?, ?)",
                 (pid, status, motivo, AGORA))
    return pid


def _confirmada(conn, slug, **campos):
    campos.setdefault("cargo_conferido_em", AGORA)
    return _pessoa(conn, slug, status="confirmado", confirmada=True, **campos)


def _rodar_gate(conn, relogio, parametros=None):
    ctx = motor.Contexto(conn, relogio, {"lista": "direito_usp", **(parametros or {})}, {}, SEGREDO_TESTE)
    return motor.executar(ctx, Gate())


def _lista(conn, pid):
    linha = conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    return linha["status"], linha["motivo"]


def _camada(conn, pid):
    linha = conn.execute("SELECT situacao, motivo, disparados FROM elegibilidade_lista WHERE pessoa_id = ?",
                         (pid,)).fetchone()
    return None if linha is None else (linha["situacao"], linha["motivo"], json.loads(linha["disparados"]))


# O contexto do vínculo sai da empresa e do cargo (decisão 37).
ESCRITORIO = {"cargo": "Sócio", "empresa": "Sintético Advogados Associados"}
JUIZ = {"cargo": "Juiz de Direito", "empresa": "Tribunal de Justiça de São Paulo"}


@pytest.fixture
def sincronizado(conn):
    registrar_sincronizacao(conn)
    return conn


def test_gate_grava_status_e_terceira_camada(sincronizado, relogio):
    conn = sincronizado
    boa = _pessoa(conn, "boa")
    cliente = _pessoa(conn, "cliente")
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'cliente', 'hubspot', ?, ?)", (cliente, AGORA, AGORA))
    advogado = _pessoa(conn, "advogado", **ESCRITORIO)
    ribeirao = _pessoa(conn, "ribeirao", unidade="ribeirao_preto")
    sem_empresa = _pessoa(conn, "sem-empresa", empresa="")
    confirmada = _confirmada(conn, "confirmada")
    velha = _confirmada(conn, "velha", cargo_conferido_em=CARGO_VELHO)
    candidato = _pessoa(conn, "candidato", status="candidato")

    resultado = _rodar_gate(conn, relogio)
    assert resultado.status == motor.StatusRodada.OK

    assert _lista(conn, boa) == ("qualificado", None)
    assert _camada(conn, boa)[:2] == ("aguarda_confirmacao", None)
    # Veto e cargo fora do recorte estacionam (reversível), com a terceira camada própria.
    assert _lista(conn, cliente) == ("estacionado", "cliente")
    assert _camada(conn, cliente)[:2] == ("vetada", "cliente")
    assert _lista(conn, advogado) == ("estacionado", "escritorio_advocacia")
    assert _camada(conn, advogado)[:2] == ("fora_do_recorte", "escritorio_advocacia")
    # Só a âncora descarta.
    assert _lista(conn, ribeirao) == ("descartado", "ribeirao_preto_confirmada")
    assert _camada(conn, ribeirao)[:2] == ("vetada", "ribeirao_preto_confirmada")
    # Campo mínimo: empresa atual.
    assert _lista(conn, sem_empresa) == ("a_confirmar", "falta_empresa")
    assert _camada(conn, sem_empresa)[:2] == ("pendente", "falta_empresa")
    # Confirmado com o cargo conferido há pouco: na fila.
    assert _lista(conn, confirmada) == ("confirmado", None)
    assert _camada(conn, confirmada) == ("elegivel", None, [])
    # Reconfirmação de cargo: passou do prazo, volta para a reconfirmação.
    assert _lista(conn, velha) == ("a_confirmar", "cargo_desatualizado")
    assert _camada(conn, velha)[:2] == ("pendente", "cargo_desatualizado")
    # Candidato é do enriquecimento: nem status nem terceira camada.
    assert _lista(conn, candidato) == ("candidato", None)
    assert _camada(conn, candidato) is None

    # O status geral anda junto, com transição registrada.
    pessoa = conn.execute("SELECT status, motivo FROM pessoas WHERE id = ?", (cliente,)).fetchone()
    assert tuple(pessoa) == ("estacionado", "cliente")
    assert conn.execute("SELECT para, motivo, motivo_valor FROM transicoes_lista WHERE pessoa_id = ?",
                        (cliente,)).fetchone()[:] == ("estacionado", "cliente", "gate da lista")
    c = resultado.contadores
    assert (c.buscados, c.descartados, c.alterados, c.duplicados, c.erros) == (7, 1, 5, 1, 0)
    assert json.loads(conn.execute("SELECT descartes_por_motivo FROM rodadas").fetchone()[0]) == {
        "ribeirao_preto_confirmada": 1}
    parametros = json.loads(conn.execute("SELECT parametros FROM rodadas").fetchone()[0])
    assert parametros["resultado"]["fila"] == 1 and parametros["resultado"]["leva"] == 1
    assert parametros["resultado"]["status_em_analise_para_estacionado"] == 2


def test_toda_saida_da_fila_leva_motivo(sincronizado, relogio):
    conn = sincronizado
    _pessoa(conn, "a")
    _pessoa(conn, "b", **ESCRITORIO)
    _pessoa(conn, "c", papel="nao_decisor")
    _pessoa(conn, "d", status="descartado", motivo="so_pos")
    _confirmada(conn, "e", cargo_conferido_em=CARGO_VELHO)
    _confirmada(conn, "f")
    _rodar_gate(conn, relogio)
    linhas = conn.execute("SELECT situacao, motivo FROM elegibilidade_lista").fetchall()
    assert len(linhas) == 6
    for situacao, motivo in linhas:
        assert (motivo is None) == (SituacaoFila(situacao) in SITUACOES_SEM_MOTIVO), (situacao, motivo)
    # Descartado pela conferência ou pelo enriquecimento aparece como vetado, com o motivo dele.
    assert ("vetada", "so_pos") in {tuple(r) for r in linhas}


def test_veto_que_some_devolve_a_pessoa(sincronizado, relogio):
    conn = sincronizado
    pid = _pessoa(conn, "volta")
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'negociacao_aberta', 'hubspot', ?, ?)", (pid, AGORA, AGORA))
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("estacionado", "negociacao_aberta")
    conn.execute("DELETE FROM exclusoes")
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("qualificado", None)
    trilha = conn.execute("SELECT de, para, motivo FROM transicoes_elegibilidade WHERE pessoa_id = ? ORDER BY id",
                          (pid,)).fetchall()
    assert [tuple(t) for t in trilha] == [(None, "vetada", "negociacao_aberta"),
                                         ("vetada", "aguarda_confirmacao", None)]


def test_rodar_de_novo_nao_muda_nada(sincronizado, relogio):
    conn = sincronizado
    _pessoa(conn, "a")
    _pessoa(conn, "b", **ESCRITORIO)
    _confirmada(conn, "c")
    _rodar_gate(conn, relogio)
    transicoes = conn.execute("SELECT count(*) FROM transicoes_lista").fetchone()[0]
    segunda = _rodar_gate(conn, relogio)
    assert (segunda.contadores.alterados, segunda.contadores.duplicados) == (0, 3)
    assert conn.execute("SELECT count(*) FROM transicoes_lista").fetchone()[0] == transicoes
    assert conn.execute("SELECT count(*) FROM transicoes_elegibilidade").fetchone()[0] == 3


def test_confirmado_com_veto_fica_confirmado_e_sai_da_fila(sincronizado, relogio):
    conn = sincronizado
    pid = _confirmada(conn, "confirmada")
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'cliente', 'hubspot', ?, ?)", (pid, AGORA, AGORA))
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("confirmado", None)
    assert _camada(conn, pid)[:2] == ("vetada", "cliente")


def test_ja_abordado_e_terceira_camada_sem_mudar_status(sincronizado, relogio):
    conn = sincronizado
    pid = _confirmada(conn, "abordada")
    conn.execute("UPDATE pessoa_lista SET abordado_em = ?, hubspot_id = 'hs-1' WHERE pessoa_id = ?",
                 (iso(MOMENTO - timedelta(days=30)), pid))
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("confirmado", None)
    assert _camada(conn, pid)[:2] == ("ja_abordada", "ja_abordado")


def test_reconfirmacao_vencida_vai_para_a_lista_do_cowork(sincronizado, relogio):
    conn = sincronizado
    velha = _confirmada(conn, "velha", cargo_conferido_em=CARGO_VELHO)
    _rodar_gate(conn, relogio)
    assert _lista(conn, velha) == ("a_confirmar", "cargo_desatualizado")
    lista_do_dia = cowork.planejar_lista(conn, LISTA_DIREITO_USP, MOMENTO.date(), relogio=relogio)
    assert [(l.pessoa_id, l.tipo) for l in lista_do_dia.linhas] == [(velha, cowork.Tipo.RECONFIRMAR)]


def test_teto_do_enriquecimento_nao_vira_qualificado(sincronizado, relogio):
    # A evidência do trecho de busca existe, mas o enriquecimento não provou a graduação.
    conn = sincronizado
    pid = _pessoa(conn, "teto", status="a_confirmar", motivo="falta_curso")
    rodada = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                          "terminada_em) VALUES ('enriquecimento', 'ok', 'x', '{}', 'v', 1, ?, ?) RETURNING id",
                          (AGORA, AGORA)).fetchone()[0]
    conn.execute("INSERT INTO enriquecimentos (pessoa_id, tentativas, desfecho, rodada_id, avaliado_em) "
                 "VALUES (?, 3, 'teto_de_tentativas', ?, ?)", (pid, rodada, AGORA))
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("a_confirmar", "falta_curso")
    # Com a graduação provada pelo enriquecimento, passa.
    conn.execute("INSERT INTO formacoes (pessoa_id, rodada_id, trecho, nivel, origem, qualifica, coletada_em) "
                 "VALUES (?, ?, 'Bacharel em Direito pela USP', 'graduacao', 'regra', 1, ?)", (pid, rodada, AGORA))
    _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("qualificado", None)


def test_sem_exclusoes_frescas_aborta_sem_gravar(conn, relogio):
    pid = _pessoa(conn, "a")
    with pytest.raises(motor.RodadaAbortada, match="exclusoes_ausentes"):
        _rodar_gate(conn, relogio)
    assert _lista(conn, pid) == ("em_analise", None)
    assert conn.execute("SELECT count(*) FROM elegibilidade_lista").fetchone()[0] == 0
    registrar_sincronizacao(conn, "2026-11-12T11:00:00Z")
    with pytest.raises(motor.RodadaAbortada, match="exclusoes_desatualizadas"):
        _rodar_gate(conn, relogio)
    # A validade vem da configuração do HubSpot, como na fila.
    assert _rodar_gate(conn, relogio, {"horas_validade_exclusoes": 48}).status == motor.StatusRodada.OK


def test_falha_numa_pessoa_e_erro_e_o_laco_segue(sincronizado, relogio, monkeypatch):
    conn = sincronizado
    a = _pessoa(conn, "a")
    b = _pessoa(conn, "b")
    original = modulo_gate.decidir

    def decidir(conn_, pessoa_id, *args, **kwargs):
        if pessoa_id == a:
            raise RuntimeError("falha sintética")
        return original(conn_, pessoa_id, *args, **kwargs)

    monkeypatch.setattr(modulo_gate, "decidir", decidir)
    resultado = _rodar_gate(conn, relogio)
    assert resultado.status == motor.StatusRodada.PARCIAL and resultado.contadores.erros == 1
    assert _lista(conn, a) == ("em_analise", None) and _camada(conn, a) is None
    assert _lista(conn, b) == ("qualificado", None)


# Garantia da proposta: alargar o banco não alarga a fila.

def test_alargar_o_banco_nao_alarga_a_fila_nem_a_leva_nem_o_dia(sincronizado, relogio):
    conn = sincronizado
    elegiveis = [_confirmada(conn, f"elegivel-{i}", nota=80 - i) for i in range(2)]
    velhas = [_confirmada(conn, f"velha-{i}", nota=70 - i, cargo_conferido_em=CARGO_VELHO) for i in range(2)]
    _rodar_gate(conn, relogio)
    fila = fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio)
    leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio)
    reconfirmar = [c.pessoa_id for c in cowork.candidatos_reconfirmar(conn, LISTA_DIREITO_USP, relogio=relogio)]
    assert fila == elegiveis and leva.entram == tuple(elegiveis) and reconfirmar == velhas

    # O banco é largo: advogados, juízes, professores, não decisores, clientes,
    # descartados pela âncora, gente sem empresa e muita gente em análise.
    for i in range(30):
        _pessoa(conn, f"advogado-{i}", **ESCRITORIO, nota=99)
        _pessoa(conn, f"juiz-{i}", **JUIZ, nota=99)
        _pessoa(conn, f"professor-{i}", cargo="Professora Doutora", empresa="Universidade Sintética", nota=99)
        _pessoa(conn, f"nao-decisor-{i}", papel="nao_decisor", nota=99)
        _pessoa(conn, f"sem-empresa-{i}", empresa="", nota=99)
        _pessoa(conn, f"so-pos-{i}", status="descartado", motivo="so_pos", nota=99)
        _confirmada(conn, f"advogada-confirmada-{i}", **ESCRITORIO, nota=99)
        cliente = _confirmada(conn, f"cliente-{i}", nota=99)
        conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                     "VALUES ('pessoa', ?, 'cliente', 'hubspot', ?, ?)", (cliente, AGORA, AGORA))
        _pessoa(conn, f"em-analise-{i}", nota=99)
    _rodar_gate(conn, relogio)

    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == fila
    assert montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio).entram == leva.entram
    assert [c.pessoa_id for c in cowork.candidatos_reconfirmar(conn, LISTA_DIREITO_USP, relogio=relogio)] == velhas
    assert conn.execute("SELECT count(*) FROM elegibilidade_lista WHERE situacao = 'elegivel'").fetchone()[0] == 2
    # A lista do dia continua com 10 perfis no máximo, as reconfirmações primeiro.
    lista_do_dia = cowork.planejar_lista(conn, LISTA_DIREITO_USP, MOMENTO.date(), relogio=relogio)
    assert len(lista_do_dia.linhas) == cowork.CAPACIDADE_DIARIA.total
    assert [l.pessoa_id for l in lista_do_dia.linhas[:2]] == velhas
    assert lista_do_dia.contar(cowork.Tipo.RECONFIRMAR) == 2


# CLI e ciclo

def _cli(caminho, *args, ambiente=None):
    saida = io.StringIO()
    codigo = main(["--db", str(caminho), *args], relogio=relogio_fixo(MOMENTO), saida=saida, ambiente=ambiente)
    return codigo, saida.getvalue()


def test_cli_simula_por_padrao_e_grava_com_apply(caminho_banco, sincronizado):
    conn = sincronizado
    pid = _pessoa(conn, "a")
    antes = caminho_banco.read_bytes()
    codigo, texto = _cli(caminho_banco, "rodada", "--etapa", "gate")
    assert codigo == 0 and "[simulação]" in texto and "em_analise -> qualificado: 1" in texto
    assert caminho_banco.read_bytes() == antes
    codigo, texto = _cli(caminho_banco, "rodada", "--etapa", "gate", "--apply", ambiente={"MOTIM_CICLO": "c-1"})
    assert codigo == 0, texto
    assert _lista(conn, pid) == ("qualificado", None)
    rodada = conn.execute("SELECT etapa, status, parametros FROM rodadas").fetchone()
    assert (rodada["etapa"], rodada["status"]) == ("gate", "ok")
    parametros = json.loads(rodada["parametros"])
    assert parametros["ciclo"] == "c-1" and parametros["horas_validade_exclusoes"] == 24


def test_cli_sem_exclusoes_simula_o_aviso_e_apply_falha(caminho_banco, conn):
    _pessoa(conn, "a")
    codigo, texto = _cli(caminho_banco, "rodada", "--etapa", "gate")
    assert codigo == 0 and "o gate não gravaria nada" in texto
    codigo, texto = _cli(caminho_banco, "rodada", "--etapa", "gate", "--apply")
    assert codigo == 1 and "exclusoes_ausentes" in texto
    assert conn.execute("SELECT status FROM rodadas").fetchone()[0] == "abortada"


def test_ciclo_roda_o_gate_e_a_rodada_leva_a_marca(caminho_banco, conn, relogio):
    import os
    import time

    from motim_crawler.agenda_config import ConfigCiclo
    from motim_crawler.ciclo import Ciclo, Situacao, argv_base_padrao
    from motim_crawler.relogio import agora_iso, relogio_sistema

    pid = _pessoa(conn, "a")
    # O filho roda com o relógio do sistema.
    registrar_sincronizacao(conn, agora_iso(relogio_sistema))
    config = ConfigCiclo(teto_total_segundos=120, teto_etapa_segundos=60, tetos_por_etapa={}, espera_trava_segundos=1)
    ciclo = Ciclo(caminho_banco, config, horas_validade_exclusoes=24, relogio=relogio, monotonico=time.monotonic,
                  dormir=lambda s: None, ambiente={"PATH": os.environ.get("PATH", "")},
                  argv_base=argv_base_padrao(caminho_banco), dizer=lambda t: None)
    resultado = ciclo.executar()
    assert dict((e.nome, e.situacao) for e in resultado.etapas)["gate"] == Situacao.OK
    rodada = conn.execute("SELECT parametros FROM rodadas WHERE etapa = 'gate' AND escopo <> 'ciclo'").fetchone()
    assert json.loads(rodada[0])["ciclo"]
    assert _lista(conn, pid) == ("qualificado", None)
    assert _camada(conn, pid)[0] == "aguarda_confirmacao"


def test_situacao_e_status_nao_usam_estado_de_fora_do_vocabulario(sincronizado, relogio):
    # Nenhum status gravado pelo gate fica fora do que o banco aceita (contrato).
    conn = sincronizado
    for i, motivo in enumerate([Motivo.CLIENTE, Motivo.NEGOCIACAO_ABERTA, Motivo.PEDIU_NAO_ABORDAR]):
        pid = _pessoa(conn, f"p{i}")
        conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                     "VALUES ('pessoa', ?, ?, 'hubspot', ?, ?)", (pid, motivo.value, AGORA, AGORA))
    _rodar_gate(conn, relogio)
    estados = {tuple(r) for r in conn.execute("SELECT status, motivo FROM pessoa_lista")}
    assert estados == {("estacionado", "cliente"), ("estacionado", "negociacao_aberta"),
                       ("estacionado", "pediu_nao_abordar")}
    assert all(Status(s) == Status.ESTACIONADO for s, _ in estados)
