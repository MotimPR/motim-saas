import json
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, inserir_pessoa, registrar_sincronizacao
from motim_crawler.evidencia import Forca
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    Lista,
    PessoaParaFila,
    carregar_para_fila,
    elegivel_para_abordar,
    fila_de_abordagem,
    status_a_gravar,
)
from motim_crawler.motivos import Motivo, Status
from motim_crawler.papel import Papel

BOA = PessoaParaFila(
    status_lista=Status.CONFIRMADO,
    papel=Papel.DECISOR,
    forca_escola=Forca.FORTE,
    unidade="largo",
    cargo_conferido_em=MOMENTO - timedelta(days=10),
    exclusoes_sincronizadas_em=MOMENTO - timedelta(hours=1),
    empresa="Empresa Boa",
)


def _com(**mudancas) -> PessoaParaFila:
    campos = {**BOA.__dict__, **mudancas}
    return PessoaParaFila(**campos)


def test_pessoa_boa_e_elegivel(relogio):
    r = elegivel_para_abordar(BOA, LISTA_DIREITO_USP, relogio=relogio)
    assert r.elegivel and r.motivo is None and r.status_sugerido == Status.QUALIFICADO


def test_sem_confirmacao_nao_entra_mas_sem_motivo(relogio):
    r = elegivel_para_abordar(_com(status_lista=Status.CANDIDATO), LISTA_DIREITO_USP, relogio=relogio)
    assert not r.elegivel and r.motivo is None


# Só a âncora descarta; veto, cargo fora do recorte e CRM estacionam (migração 0008).
@pytest.mark.parametrize("mudancas, motivo, status", [
    ({"exclusoes": frozenset({Motivo.PEDIU_NAO_ABORDAR})}, Motivo.PEDIU_NAO_ABORDAR, Status.ESTACIONADO),
    ({"exclusoes": frozenset({Motivo.NEGOCIACAO_ABERTA})}, Motivo.NEGOCIACAO_ABERTA, Status.ESTACIONADO),
    ({"unidade": "ribeirao_preto"}, Motivo.RIBEIRAO_PRETO_CONFIRMADA, Status.DESCARTADO),
    ({"evidencia_contraria": True}, Motivo.EVIDENCIA_CONTRARIA, Status.DESCARTADO),
    ({"obituario": True}, Motivo.OBITUARIO, Status.DESCARTADO),
    ({"marcas_atuais": frozenset({"magistratura_mp"})}, Motivo.SETOR_PUBLICO, Status.ESTACIONADO),
    ({"marcas_atuais": frozenset({"advocacia"})}, Motivo.ESCRITORIO_ADVOCACIA, Status.ESTACIONADO),
    ({"funcoes": frozenset({"academia"}), "papel": Papel.INDEFINIDO}, Motivo.ACADEMIA, Status.ESTACIONADO),
    ({"papel": Papel.NAO_DECISOR}, Motivo.ABAIXO_NIVEL_DECISAO, Status.ESTACIONADO),
    ({"forca_escola": None}, Motivo.FALTA_CURSO, Status.A_CONFIRMAR),
    ({"forca_escola": Forca.FRACA, "unidade": None}, Motivo.FALTA_UNIDADE, Status.A_CONFIRMAR),
    ({"empresa": None}, Motivo.FALTA_EMPRESA, Status.A_CONFIRMAR),
    ({"empresa": "Confidencial"}, Motivo.FALTA_EMPRESA, Status.A_CONFIRMAR),
    ({"papel": Papel.A_CLASSIFICAR}, Motivo.PAPEL_A_CLASSIFICAR, Status.A_CONFIRMAR),
    ({"cargo_conferido_em": MOMENTO - timedelta(days=61)}, Motivo.CARGO_DESATUALIZADO, Status.A_CONFIRMAR),
    ({"cargo_conferido_em": None}, Motivo.CARGO_DESATUALIZADO, Status.A_CONFIRMAR),
    ({"papel": Papel.NAO_DECISOR, "ja_confirmada": True}, Motivo.POSICAO_NOVA_FORA_DO_PERFIL, Status.PAUSADO),
])
def test_cada_motivo(relogio, mudancas, motivo, status):
    r = elegivel_para_abordar(_com(**mudancas), LISTA_DIREITO_USP, relogio=relogio)
    assert not r.elegivel
    assert r.motivo == motivo
    assert r.status_sugerido == status
    assert motivo in r.disparados


def test_ancora_descarta_mesmo_atras_de_um_veto(relogio):
    # O decisivo da fila segue a ordem fixa (a exclusão vem antes), mas o
    # status da lista é o da âncora: o veto é da abordagem, a âncora é da lista.
    r = elegivel_para_abordar(_com(exclusoes=frozenset({Motivo.CLIENTE}), unidade="ribeirao_preto"),
                              LISTA_DIREITO_USP, relogio=relogio)
    assert r.motivo == Motivo.CLIENTE
    assert (r.status_sugerido, r.motivo_status) == (Status.DESCARTADO, Motivo.RIBEIRAO_PRETO_CONFIRMADA)
    assert status_a_gravar(Status.QUALIFICADO, r) == (Status.DESCARTADO, Motivo.RIBEIRAO_PRETO_CONFIRMADA)


def test_ordem_fixa_grava_decisivo_e_todos(relogio):
    pessoa = _com(exclusoes=frozenset({Motivo.CLIENTE}), papel=Papel.NAO_DECISOR, forca_escola=None)
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio)
    assert r.motivo == Motivo.CLIENTE
    assert r.disparados == (Motivo.CLIENTE, Motivo.ABAIXO_NIVEL_DECISAO, Motivo.FALTA_CURSO)


def test_academia_nao_veta_decisor(relogio):
    r = elegivel_para_abordar(_com(funcoes=frozenset({"academia"})), LISTA_DIREITO_USP, relogio=relogio)
    assert r.elegivel


def test_relogio_injetavel_decide_validade_do_cargo():
    from motim_crawler.relogio import relogio_fixo

    pessoa = _com(cargo_conferido_em=MOMENTO, exclusoes_sincronizadas_em=MOMENTO + timedelta(days=60))
    assert elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio_fixo(MOMENTO + timedelta(days=60))).elegivel
    assert not elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio_fixo(MOMENTO + timedelta(days=61))).elegivel


def test_lista_define_papeis_aceitos(relogio):
    so_decisor = Lista("so_decisor", frozenset({Papel.DECISOR}))
    ponte = _com(papel=Papel.PONTE, funcoes=frozenset({"academia"}))
    assert elegivel_para_abordar(ponte, LISTA_DIREITO_USP, relogio=relogio).elegivel
    assert not elegivel_para_abordar(ponte, so_decisor, relogio=relogio).elegivel


def _no_banco(conn, *, status_lista="confirmado", papel="decisor", marcas=(), forca="forte", unidade="largo",
              sincronizar=True, **campos) -> int:
    campos.setdefault("empresa", "Empresa Sintética")
    pid = inserir_pessoa(conn, papel=papel, marcas=json.dumps(list(marcas)), unidade=unidade,
                         cargo_conferido_em=AGORA, **campos)
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', ?, ?, 1)", (pid, forca, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, ?, ?)",
                 (pid, status_lista, AGORA))
    if sincronizar:
        registrar_sincronizacao(conn)
    return pid


def test_alargar_o_banco_nao_alarga_a_fila(conn, relogio):
    boa = _no_banco(conn)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [boa]
    # O gate do banco é largo: entram advogados, juízes, professores, não
    # confirmados e sem papel de decisão. Nenhum deles chega à fila.
    _no_banco(conn, marcas=[{"categoria": "advocacia", "termo": "advogado", "campo": "cargo", "atual": True}])
    _no_banco(conn, marcas=[{"categoria": "magistratura_mp", "termo": "juiz", "campo": "cargo", "atual": True}])
    _no_banco(conn, papel="indefinido", funcoes='["academia"]')
    _no_banco(conn, status_lista="candidato")
    _no_banco(conn, papel="nao_decisor")
    _no_banco(conn, forca="fraca", unidade=None)
    pid = _no_banco(conn)
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'cliente', 'hubspot', ?, ?)", (pid, AGORA, AGORA))
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [boa]


def test_exclusao_por_empresa(conn, relogio):
    pid = _no_banco(conn, empresa="Empresa Alfa")
    conn.execute("INSERT INTO exclusoes (tipo, empresa, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('empresa', 'Empresa Alfa', 'negociacao_aberta', 'hubspot', ?, ?)", (AGORA, AGORA))
    assert pid not in fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio)


def test_marca_com_ex_nao_veta(conn, relogio):
    pid = _no_banco(conn, marcas=[{"categoria": "magistratura_mp", "termo": "juiz", "campo": "cargo", "atual": False}])
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [pid]


# Janela de reabordagem (decisão 13/11/2026)

@pytest.mark.parametrize("dias, recusa", [(179, True), (180, True), (181, False)])
def test_janela_de_reabordagem_nas_bordas(dias, recusa):
    from motim_crawler.relogio import relogio_fixo

    pessoa = _com(abordagens=(MOMENTO,), cargo_conferido_em=MOMENTO + timedelta(days=dias),
                  exclusoes_sincronizadas_em=MOMENTO + timedelta(days=dias))
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio_fixo(MOMENTO + timedelta(days=dias)))
    assert r.elegivel is not recusa
    assert (r.motivo == Motivo.JA_ABORDADO) is recusa


def test_abordado_sem_data_conta_como_dentro_da_janela(relogio):
    r = elegivel_para_abordar(_com(abordagens=(None,)), LISTA_DIREITO_USP, relogio=relogio)
    assert not r.elegivel and r.motivo == Motivo.JA_ABORDADO


def test_ja_abordado_nao_muda_o_status(relogio):
    r = elegivel_para_abordar(_com(abordagens=(MOMENTO,)), LISTA_DIREITO_USP, relogio=relogio)
    assert r.status_sugerido == Status.CONFIRMADO
    r = elegivel_para_abordar(_com(abordagens=(MOMENTO,), status_lista=Status.QUALIFICADO), LISTA_DIREITO_USP,
                              relogio=relogio)
    assert r.motivo == Motivo.JA_ABORDADO and r.status_sugerido == Status.QUALIFICADO


def test_ja_abordado_vem_por_ultimo(relogio):
    r = elegivel_para_abordar(_com(abordagens=(MOMENTO,), forca_escola=None), LISTA_DIREITO_USP, relogio=relogio)
    assert r.motivo == Motivo.FALTA_CURSO
    assert r.disparados == (Motivo.FALTA_CURSO, Motivo.JA_ABORDADO)


def test_qualquer_abordagem_na_janela_recusa(relogio):
    pessoa = _com(abordagens=(MOMENTO - timedelta(days=400), MOMENTO - timedelta(days=10)))
    assert elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio).motivo == Motivo.JA_ABORDADO
    antiga = _com(abordagens=(MOMENTO - timedelta(days=400),))
    assert elegivel_para_abordar(antiga, LISTA_DIREITO_USP, relogio=relogio).elegivel


def test_abordagem_em_outra_lista_vale_na_fila(conn, relogio):
    pid = _no_banco(conn)
    conn.execute("INSERT INTO listas (codigo, nome, criada_em) VALUES ('outra_lista', 'Outra', ?)", (AGORA,))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, abordado_em, hubspot_id, atualizado_em) "
                 "VALUES (?, 2, 'confirmado', ?, 'hs-9', ?)", (pid, AGORA, AGORA))
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []


def test_id_do_hubspot_sem_linha_de_abordagem_e_abordado_sem_data(conn, relogio):
    pid = _no_banco(conn)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'hubspot', 'hs-7', 1, 'hubspot', ?)", (pid, AGORA))
    pessoa = carregar_para_fila(conn, pid, LISTA_DIREITO_USP)
    assert pessoa.abordagens == (None,)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []


# Confirmado é o fim da linha (decisão 13/11/2026)

@pytest.mark.parametrize("mudancas", [
    {"exclusoes": frozenset({Motivo.PEDIU_NAO_ABORDAR})},
    {"exclusoes": frozenset({Motivo.NEGOCIACAO_ABERTA})},
    {"forca_escola": None},
    {"papel": Papel.A_CLASSIFICAR},
    {"abordagens": (MOMENTO,)},
    {},
])
def test_confirmado_nao_muda_de_status_sozinho(relogio, mudancas):
    r = elegivel_para_abordar(_com(**mudancas), LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CONFIRMADO, r) is None


def test_confirmado_so_sai_pela_reconfirmacao_de_cargo(relogio):
    fora = elegivel_para_abordar(_com(papel=Papel.NAO_DECISOR, ja_confirmada=True,
                                      exclusoes=frozenset({Motivo.CLIENTE})), LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CONFIRMADO, fora) == (Status.PAUSADO, Motivo.POSICAO_NOVA_FORA_DO_PERFIL)
    velho = elegivel_para_abordar(_com(cargo_conferido_em=None), LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CONFIRMADO, velho) == (Status.A_CONFIRMAR, Motivo.CARGO_DESATUALIZADO)


def test_status_a_gravar_fora_de_confirmado(relogio):
    candidato = _com(status_lista=Status.CANDIDATO, exclusoes=frozenset({Motivo.CLIENTE}))
    r = elegivel_para_abordar(candidato, LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CANDIDATO, r) == (Status.ESTACIONADO, Motivo.CLIENTE)
    abordado = _com(status_lista=Status.QUALIFICADO, abordagens=(MOMENTO,))
    r = elegivel_para_abordar(abordado, LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.QUALIFICADO, r) is None
    pronto = elegivel_para_abordar(_com(status_lista=Status.CANDIDATO), LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CANDIDATO, pronto) == (Status.QUALIFICADO, None)
    assert status_a_gravar(Status.QUALIFICADO, pronto) is None


# Exclusões do CRM: ausente ou velha bloqueia a fila (decisão 13/11/2026)

@pytest.mark.parametrize("sincronizadas_em, motivo", [
    (None, Motivo.EXCLUSOES_AUSENTES),
    (MOMENTO - timedelta(hours=24, seconds=1), Motivo.EXCLUSOES_DESATUALIZADAS),
    (MOMENTO - timedelta(hours=24), None),
    (MOMENTO, None),
])
def test_exclusoes_ausentes_ou_velhas_bloqueiam(relogio, sincronizadas_em, motivo):
    r = elegivel_para_abordar(_com(exclusoes_sincronizadas_em=sincronizadas_em), LISTA_DIREITO_USP, relogio=relogio)
    assert r.elegivel is (motivo is None)
    assert r.motivo == motivo


def test_validade_das_exclusoes_e_configuravel(relogio):
    pessoa = _com(exclusoes_sincronizadas_em=MOMENTO - timedelta(hours=10))
    assert elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio).elegivel
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio, horas_validade_exclusoes=6)
    assert r.motivo == Motivo.EXCLUSOES_DESATUALIZADAS


def test_bloqueio_por_exclusoes_nao_muda_o_status(relogio):
    candidato = _com(status_lista=Status.CANDIDATO, exclusoes_sincronizadas_em=None)
    r = elegivel_para_abordar(candidato, LISTA_DIREITO_USP, relogio=relogio)
    assert r.motivo == Motivo.EXCLUSOES_AUSENTES and r.status_sugerido == Status.CANDIDATO
    assert status_a_gravar(Status.CANDIDATO, r) is None
    assert status_a_gravar(Status.CONFIRMADO, elegivel_para_abordar(
        _com(exclusoes_sincronizadas_em=None), LISTA_DIREITO_USP, relogio=relogio)) is None


def test_bloqueio_por_exclusoes_vem_por_ultimo(relogio):
    r = elegivel_para_abordar(_com(forca_escola=None, exclusoes_sincronizadas_em=None), LISTA_DIREITO_USP,
                              relogio=relogio)
    assert r.disparados == (Motivo.FALTA_CURSO, Motivo.EXCLUSOES_AUSENTES)


def test_fila_do_banco_sem_sincronizacao_fica_vazia(conn, relogio):
    pid = _no_banco(conn, sincronizar=False)
    assert carregar_para_fila(conn, pid, LISTA_DIREITO_USP).exclusoes_sincronizadas_em is None
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []
    registrar_sincronizacao(conn, "2026-11-12T11:59:59Z")
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []
    registrar_sincronizacao(conn, "2026-11-13T06:00:00Z")
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == [pid]


def test_exclusao_por_empresa_pela_chave_canonica(conn, relogio):
    pid = _no_banco(conn, empresa="Empresa Alfa S.A.")
    conn.execute("INSERT INTO exclusoes (tipo, empresa, empresa_chave, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('empresa', 'EMPRESA ÁLFA LTDA', 'empresa alfa', 'cliente', 'hubspot', ?, ?)", (AGORA, AGORA))
    assert carregar_para_fila(conn, pid, LISTA_DIREITO_USP).exclusoes == frozenset({Motivo.CLIENTE})
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == []
