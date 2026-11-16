"""Leva de abordagem: teto por empresa (decisão 13/11/2026)."""

from datetime import timedelta

from conftest import AGORA, MOMENTO, registrar_sincronizacao
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    TETO_POR_EMPRESA_NA_LEVA,
    TETO_POR_EMPRESA_NO_DIA,
    AbordadoRecente,
    CandidatoLeva,
    CapacidadeDiaria,
    ForaDaLeva,
    chave_de_ordem,
    montar_leva,
    montar_leva_do_banco,
    montar_lista_do_dia,
)
from motim_crawler.motivos import Motivo
from motim_crawler.papel import Papel
from motim_crawler.relogio import iso, relogio_fixo
from test_fila import _no_banco

D, P = Papel.DECISOR, Papel.PONTE


def _leva(*args, **kwargs):
    # Exclusões frescas: o teto por empresa é o que se testa aqui.
    return montar_leva(*args, exclusoes_sincronizadas_em=MOMENTO, agora=MOMENTO, **kwargs)


def _c(pessoa_id, papel, nota, empresa="Empresa Alfa"):
    return CandidatoLeva(pessoa_id, empresa, papel, nota)


def test_teto_e_um_decisor_e_uma_ponte():
    assert dict(TETO_POR_EMPRESA_NA_LEVA) == {D: 1, P: 1}


def test_dois_decisores_da_mesma_empresa_fica_o_de_maior_nota():
    leva = _leva([_c(1, D, 40), _c(2, D, 55)])
    assert leva.entram == (2,)
    assert leva.ficam == ((1, ForaDaLeva.TETO_EMPRESA),)


def test_decisor_e_ponte_da_mesma_empresa_entram_os_dois():
    assert _leva([_c(1, D, 40), _c(2, P, 30)]).entram == (1, 2)


def test_tres_da_mesma_empresa_entram_dois():
    leva = _leva([_c(1, D, 50), _c(2, P, 45), _c(3, D, 40)])
    assert leva.entram == (1, 2)
    # Quem sobra fica para a próxima leva, não é descartado.
    assert leva.ficam == ((3, ForaDaLeva.TETO_EMPRESA),)


def test_abordado_recente_bloqueia_outro_do_mesmo_papel():
    leva = _leva([_c(1, D, 50), _c(2, P, 40)], [AbordadoRecente("Empresa Alfa", D)])
    assert leva.entram == (2,)
    assert leva.ficam == ((1, ForaDaLeva.TETO_EMPRESA),)


def test_grafias_diferentes_da_mesma_empresa_contam_juntas():
    leva = _leva([_c(1, D, 50, "Empresa Alfa S.A."), _c(2, D, 40, "EMPRESA ÁLFA LTDA")],
                       [AbordadoRecente("empresa alfa", P)])
    assert leva.entram == (1,)
    assert _leva([_c(3, P, 10, "Empresa-Alfa SA")], [AbordadoRecente("Empresa Alfa", P)]).entram == ()


def test_empresas_diferentes_nao_se_bloqueiam():
    assert _leva([_c(1, D, 50), _c(2, D, 40, "Empresa Beta")]).entram == (1, 2)


def test_sem_empresa_nao_entra():
    leva = _leva([_c(1, D, 50, None), _c(2, D, 40, "  ")])
    assert leva.entram == ()
    assert leva.ficam == ((1, ForaDaLeva.SEM_EMPRESA), (2, ForaDaLeva.SEM_EMPRESA))


def test_ordem_pela_nota_com_desconhecida_no_fim_e_empate_pelo_id():
    leva = _leva([_c(5, D, None, "A"), _c(4, D, 30, "B"), _c(3, D, 30, "C"), _c(9, D, 80, "D")])
    assert leva.entram == (9, 3, 4, 5)


# No banco

def _abordar(conn, pid, quando):
    conn.execute("UPDATE pessoa_lista SET abordado_em = ?, hubspot_id = ? WHERE pessoa_id = ?",
                 (iso(quando), f"hs-{pid}", pid))


def test_leva_do_banco_aplica_teto_e_janela(conn, relogio):
    a = _no_banco(conn, empresa="Empresa Alfa", nota=60)
    b = _no_banco(conn, empresa="Empresa Alfa S.A.", nota=50)
    c = _no_banco(conn, empresa="Empresa Alfa", papel="ponte", nota=40)
    leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio)
    assert leva.entram == (a, c)
    assert leva.ficam == ((b, ForaDaLeva.TETO_EMPRESA),)

    # O decisor A é abordado: B continua bloqueado pela janela, não pela leva.
    _abordar(conn, a, MOMENTO - timedelta(days=10))
    assert montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio).entram == (c,)

    # Fora da janela, a vaga do decisor volta, e A (maior nota) pode ser reabordado.
    depois = relogio_fixo(MOMENTO + timedelta(days=200))
    registrar_sincronizacao(conn, iso(MOMENTO + timedelta(days=200)))
    conn.execute("UPDATE pessoas SET cargo_conferido_em = ?", (iso(MOMENTO + timedelta(days=199)),))
    leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=depois)
    assert leva.entram == (a, c)
    assert leva.ficam == ((b, ForaDaLeva.TETO_EMPRESA),)


def test_hubspot_sem_data_conta_na_empresa(conn, relogio):
    abordado = _no_banco(conn, empresa="Empresa Alfa", status_lista="qualificado")
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'hubspot', 'hs-77', 1, 'hubspot', ?)", (abordado, AGORA))
    outro = _no_banco(conn, empresa="Empresa Alfa")
    leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio)
    assert leva.entram == ()
    assert leva.ficam == ((outro, ForaDaLeva.TETO_EMPRESA),)


# Exclusões do CRM: sem sincronização fresca, a leva inteira fica bloqueada

def test_leva_sem_exclusoes_bloqueia_todos():
    candidatos = [_c(2, D, 50), _c(1, P, 40, "Empresa Beta")]
    leva = montar_leva(candidatos, exclusoes_sincronizadas_em=None, agora=MOMENTO)
    assert leva.entram == ()
    assert leva.ficam == ((1, ForaDaLeva.SEM_EXCLUSOES), (2, ForaDaLeva.SEM_EXCLUSOES))
    assert leva.bloqueio == Motivo.EXCLUSOES_AUSENTES


def test_leva_com_exclusoes_velhas_bloqueia_todos():
    leva = montar_leva([_c(1, D, 50)], exclusoes_sincronizadas_em=MOMENTO - timedelta(hours=25), agora=MOMENTO)
    assert (leva.entram, leva.bloqueio) == ((), Motivo.EXCLUSOES_DESATUALIZADAS)
    leva = montar_leva([_c(1, D, 50)], exclusoes_sincronizadas_em=MOMENTO - timedelta(hours=25), agora=MOMENTO,
                       horas_validade_exclusoes=48)
    assert (leva.entram, leva.bloqueio) == ((1,), None)


def test_leva_do_banco_sem_sincronizacao_e_bloqueada(conn, relogio):
    _no_banco(conn, empresa="Empresa Alfa", sincronizar=False)
    leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio)
    assert (leva.entram, leva.bloqueio) == ((), Motivo.EXCLUSOES_AUSENTES)


# Ordem única da fila: Brasil antes do exterior, depois a nota (decisão 5 da segunda rodada)

def test_brasil_antes_do_exterior_e_sem_pais_no_meio():
    candidatos = [
        CandidatoLeva(1, "Empresa Um", D, 90, "US"),
        CandidatoLeva(2, "Empresa Dois", D, 10, "BR"),
        CandidatoLeva(3, "Empresa Três", D, 50, None),
        CandidatoLeva(4, "Empresa Quatro", D, 80, "BR"),
    ]
    assert _leva(candidatos).entram == (4, 2, 3, 1)
    assert [c.pessoa_id for c in sorted(candidatos, key=chave_de_ordem)] == [4, 2, 3, 1]


def test_lista_do_dia_reconfirmacoes_primeiro_e_teto_de_duas_por_empresa():
    recon = [CandidatoLeva(1, "Alfa S.A.", D, 90), CandidatoLeva(2, "Beta", D, 80)]
    novos = [CandidatoLeva(10, "ALFA LTDA", D, 99), CandidatoLeva(11, "Alfa", P, 98), CandidatoLeva(12, "Gama", D, 1),
             CandidatoLeva(13, "Confidencial", D, 1), CandidatoLeva(14, "Confidencial", D, 1),
             CandidatoLeva(15, "Confidencial", D, 1)]
    s = montar_lista_do_dia(recon, novos)
    # A reconfirmação de Alfa já ocupa uma das duas vagas da empresa no dia.
    assert s.reconfirmar == (1, 2)
    assert s.confirmar == (10, 12, 13, 14, 15)
    assert TETO_POR_EMPRESA_NO_DIA == 2


def test_lista_do_dia_respeita_a_capacidade():
    novos = [CandidatoLeva(i, f"Empresa {i}", D, 50) for i in range(1, 30)]
    s = montar_lista_do_dia([], novos, CapacidadeDiaria(total=10, reconfirmacoes=3))
    assert len(s.ids) == 10


def test_leva_do_banco_brasil_primeiro_pelo_pais_do_enriquecimento(conn, relogio):
    exterior = _no_banco(conn, empresa="Empresa Um", nota=90)
    brasil = _no_banco(conn, empresa="Empresa Dois", nota=10)
    rodada = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                          "terminada_em) VALUES ('enriquecimento', 'ok', 'x', '{}', 'v', 1, ?, ?) RETURNING id",
                          (AGORA, AGORA)).fetchone()[0]
    for pid, pais in ((exterior, "PT"), (brasil, "BR")):
        conn.execute("INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, origem, rodada_id, "
                     "avaliado_em) VALUES (?, 'pais', 'coberto', ?, 'regra', ?, ?)", (pid, pais, rodada, AGORA))
    assert montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio).entram == (brasil, exterior)
