"""Gate da lista guiada pela empresa (warm leads, decisão 35). Dados sintéticos, sem rede."""

import itertools
import json
from dataclasses import replace
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, SEGREDO_TESTE, inserir_pessoa, registrar_sincronizacao
from motim_crawler import rodada as motor
from motim_crawler.empresas import EmpresaAlvo, Rotulo, Sinais, garantir_empresa, gravar_vinculo
from motim_crawler.evidencia import Forca
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    LISTA_WARM_LEADS,
    PessoaParaFila,
    carregar_para_fila,
    elegivel_para_abordar,
    fila_de_abordagem,
    lista_pelo_codigo,
    montar_leva_do_banco,
    status_a_gravar,
)
from motim_crawler.gate import Gate
from motim_crawler.motivos import Motivo, Status
from motim_crawler.papel import Papel, classificar_papel, classificar_papel_por_area
from motim_crawler.relogio import relogio_fixo

# Régua do guia

@pytest.mark.parametrize("cargo, com_marketing, sem_marketing", [
    ("Head of Marketing", "decisor", "decisor"),
    ("Coordenadora de marketing", "decisor", "decisor"),
    ("Gerente de Comunicação e Marketing", "decisor", "decisor"),
    ("CMO", "decisor", "decisor"),
    ("Chief Marketing Officer", "decisor", "decisor"),
    ("Head of PR", "decisor", "decisor"),
    ("Diretora de Marca", "decisor", "decisor"),
    ("Gerente de Imprensa", "decisor", "decisor"),
    # Cargo da área sem nível, abaixo de coordenador, retail media e parcerias não decidem.
    ("Marketing", "nao_decisor", "nao_decisor"),
    ("Content Lead", "nao_decisor", "nao_decisor"),
    ("Marketing Leader", "nao_decisor", "nao_decisor"),
    ("Líder de Comunicação", "nao_decisor", "nao_decisor"),
    ("Analista de Marketing", "nao_decisor", "nao_decisor"),
    ("Especialista em Comunicação", "nao_decisor", "nao_decisor"),
    ("Assessora de Imprensa", "nao_decisor", "nao_decisor"),
    ("Head of Retail Media", "ponte", "ponte"),
    ("Head de Parcerias", "ponte", "ponte"),
    # O topo só decide sem marketing acima de analista; com marketing, é ponte.
    ("CEO", "ponte", "decisor"),
    ("Fundador e CEO", "ponte", "decisor"),
    ("Sócio fundador e Diretor Geral", "ponte", "decisor"),
    ("Proprietária", "ponte", "decisor"),
    # Liderança de outra área é ponte; "PR" do Paraná não é a área.
    ("CFO", "ponte", "ponte"),
    ("Diretor Financeiro", "ponte", "ponte"),
    ("Gerente Comercial - PR", "ponte", "ponte"),
    ("Engenheiro de Software", "indefinido", "indefinido"),
    ("", "indefinido", "indefinido"),
])
def test_regua_do_guia(cargo, com_marketing, sem_marketing):
    assert classificar_papel_por_area(cargo, True).papel.value == com_marketing
    assert classificar_papel_por_area(cargo, False).papel.value == sem_marketing


# A régua geral, a da Direito USP, como estava antes desta lista (não muda).
REGUA_DIREITO_USP = {
    "Head of Marketing": Papel.DECISOR, "Coordenadora de marketing": Papel.PONTE, "CMO": Papel.DECISOR,
    "Marketing": Papel.INDEFINIDO, "Content Lead": Papel.INDEFINIDO, "Analista de Marketing": Papel.NAO_DECISOR,
    "CEO": Papel.DECISOR, "CFO": Papel.DECISOR, "Diretor Jurídico": Papel.PONTE, "Gerente de Imprensa": Papel.PONTE,
    "Marketing Manager": Papel.INDEFINIDO, "Founder": Papel.INDEFINIDO, "Proprietária": Papel.INDEFINIDO,
}


def test_regra_da_direito_usp_nao_muda_o_classificador_geral():
    assert {cargo: classificar_papel(cargo).papel for cargo in REGUA_DIREITO_USP} == REGUA_DIREITO_USP


def _sinais(marketing=True):
    return Sinais(marketing_acima_de_analista=marketing, grau_decisor=2)


def _alvo(rotulo=Rotulo.SEM_ROTULO, ausente=False, marketing=True):
    return EmpresaAlvo(7, rotulo, "P1", _sinais(marketing), ausente)


def _warm(**campos):
    base = dict(status_lista=Status.CONFIRMADO, papel=Papel.DECISOR, cargo="Head of Marketing", empresa="Alfa",
                empresa_alvo=_alvo(), ja_confirmada=True, cargo_conferido_em=MOMENTO,
                exclusoes_sincronizadas_em=MOMENTO)
    base.update(campos)
    return PessoaParaFila(**base)


def _eleg(pessoa, lista=LISTA_WARM_LEADS):
    return elegivel_para_abordar(pessoa, lista, relogio=relogio_fixo(MOMENTO))


def test_lista_pelo_codigo_aceita_o_traco():
    assert lista_pelo_codigo("warm-leads") == LISTA_WARM_LEADS and LISTA_WARM_LEADS.guiada_por_empresa
    assert not LISTA_DIREITO_USP.guiada_por_empresa


def test_decisor_na_empresa_alvo_confirmado_entra_na_fila_sem_curso_nem_unidade():
    e = _eleg(_warm())
    assert e.elegivel and e.disparados == ()


@pytest.mark.parametrize("campos, motivo", [
    ({"empresa_alvo": None}, Motivo.POSICAO_NOVA_FORA_DO_PERFIL),
    ({"empresa_alvo": None, "ja_confirmada": False, "status_lista": Status.QUALIFICADO}, Motivo.FORA_DA_EMPRESA_ALVO),
    ({"cargo": "Analista de Marketing", "ja_confirmada": False, "status_lista": Status.QUALIFICADO},
     Motivo.ABAIXO_NIVEL_DECISAO),
    ({"empresa_alvo": _alvo(Rotulo.CLIENTE_ATIVO)}, Motivo.CLIENTE),
    ({"empresa_alvo": _alvo(Rotulo.GRUPO_CLIENTE)}, Motivo.CLIENTE),
    ({"empresa_alvo": _alvo(Rotulo.POSSIVEL_PARCEIRA)}, Motivo.EMPRESA_PARCEIRA),
    ({"empresa_alvo": _alvo(Rotulo.FORA_DA_LISTA)}, Motivo.EMPRESA_FORA_DA_LISTA),
    ({"empresa_alvo": _alvo(ausente=True)}, Motivo.EMPRESA_FORA_DA_LISTA),
    ({"empresa_alvo": _alvo(Rotulo.A_CONFIRMAR)}, Motivo.EMPRESA_A_CONFIRMAR),
    ({"exclusoes": frozenset({Motivo.NEGOCIACAO_ABERTA})}, Motivo.NEGOCIACAO_ABERTA),
    ({"exclusoes": frozenset({Motivo.EX_CLIENTE})}, Motivo.EX_CLIENTE),
    ({"cargo": "Engenheiro de Software"}, Motivo.PAPEL_A_CLASSIFICAR),
    ({"cargo_conferido_em": MOMENTO - timedelta(days=61)}, Motivo.CARGO_DESATUALIZADO),
])
def test_cada_regra_da_lista_tem_seu_motivo(campos, motivo):
    e = _eleg(_warm(**campos))
    assert not e.elegivel and e.motivo == motivo


def test_ex_cliente_do_levantamento_entra_marcado_como_reativacao():
    # O rótulo não veta: só a exclusão do HubSpot, por cima, tiraria da fila.
    assert _eleg(_warm(empresa_alvo=_alvo(Rotulo.EX_CLIENTE))).elegivel


def test_ceo_decide_so_sem_marketing_acima_de_analista():
    com = _warm(cargo="CEO", empresa_alvo=_alvo(marketing=True))
    sem = _warm(cargo="CEO", empresa_alvo=_alvo(marketing=False))
    assert _eleg(com).elegivel and _eleg(sem).elegivel  # ponte e decisor entram os dois


def test_rotulo_da_empresa_nao_pausa_quem_ja_foi_confirmado():
    for rotulo in (Rotulo.POSSIVEL_PARCEIRA, Rotulo.FORA_DA_LISTA):
        e = _eleg(_warm(empresa_alvo=_alvo(rotulo)))
        assert Motivo.POSICAO_NOVA_FORA_DO_PERFIL not in e.disparados
        assert status_a_gravar(Status.CONFIRMADO, e) is None


def test_quem_saiu_da_empresa_alvo_depois_de_confirmado_e_pausado():
    e = _eleg(_warm(empresa_alvo=None))
    assert status_a_gravar(Status.CONFIRMADO, e) == (Status.PAUSADO, Motivo.POSICAO_NOVA_FORA_DO_PERFIL)


def test_regra_da_direito_usp_nao_muda_com_os_campos_dos_warm_leads():
    """Para a direito_usp, cargo e empresa-alvo não pesam: a elegibilidade é a mesma, em todas as combinações."""
    relogio = relogio_fixo(MOMENTO)
    grade = itertools.product(
        [Status.EM_ANALISE, Status.CONFIRMADO], [Papel.DECISOR, Papel.NAO_DECISOR, None],
        [None, Forca.FRACA, Forca.FORTE], [None, "largo", "ribeirao_preto"], [frozenset(), frozenset({Motivo.CLIENTE})],
        [MOMENTO, MOMENTO - timedelta(days=90)])
    for status, papel, forca, unidade, exclusoes, conferido in grade:
        base = PessoaParaFila(status_lista=status, papel=papel, forca_escola=forca, unidade=unidade, empresa="Alfa",
                              exclusoes=exclusoes, ja_confirmada=status == Status.CONFIRMADO,
                              cargo_conferido_em=conferido, exclusoes_sincronizadas_em=MOMENTO)
        for cargo, alvo in ((None, None), ("Analista de Marketing", _alvo(Rotulo.CLIENTE_ATIVO)),
                            ("CEO", _alvo(Rotulo.POSSIVEL_PARCEIRA))):
            com_warm = replace(base, cargo=cargo, empresa_alvo=alvo)
            assert elegivel_para_abordar(com_warm, LISTA_DIREITO_USP, relogio=relogio) == \
                elegivel_para_abordar(base, LISTA_DIREITO_USP, relogio=relogio)


# Gate no banco

def _id_warm(conn):
    return conn.execute("SELECT id FROM listas WHERE codigo = 'warm_leads'").fetchone()[0]


def empresa_na_lista(conn, nome, *, rotulo="sem_rotulo", prioridade="P1", sinais=None):
    eid, _ = garantir_empresa(conn, nome, "warm_leads", AGORA)
    rodada = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                          "VALUES ('importacao', 'em_andamento', 'x', '{}', 'v', 1, ?) RETURNING id",
                          (AGORA,)).fetchone()[0]
    did = conn.execute(
        "INSERT INTO dados_empresa (empresa_id, lista_id, fonte, rodada_id, arquivo, linha, prioridade, rotulo, sinais, "
        "conteudo_hash, importado_em) VALUES (?, ?, 'sales_navigator', ?, 'a.csv', 2, ?, ?, ?, ?, ?) RETURNING id",
        (eid, _id_warm(conn), rodada, prioridade, rotulo, (sinais or _sinais()).como_json(),
         f"{eid:064x}", AGORA)).fetchone()[0]
    conn.execute("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, "
                 "atualizada_em) VALUES (?, ?, ?, ?, ?, ?, ?)", (eid, _id_warm(conn), rotulo, prioridade, did, AGORA, AGORA))
    return eid


def pessoa_warm(conn, slug, empresa_id, empresa, *, cargo="Head de Marketing", status="confirmado",
                conferido=AGORA):
    pid = inserir_pessoa(conn, nome=f"Pessoa {slug}", cargo=cargo, empresa=empresa, papel="decisor", status=status,
                         confirmado_em=AGORA if status == "confirmado" else None, cargo_conferido_em=conferido)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'cowork', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, ?, ?, ?)",
                 (pid, _id_warm(conn), status, AGORA))
    gravar_vinculo(conn, pid, empresa_id, cargo=cargo, empresa_texto=empresa, inicio=None, fonte="cowork",
                   rodada_id=None, agora=AGORA)
    return pid


def _situacao(conn, pid):
    linha = conn.execute("SELECT situacao, motivo FROM elegibilidade_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (pid, _id_warm(conn))).fetchone()
    return linha["situacao"], linha["motivo"]


def _status_warm(conn, pid):
    linha = conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (pid, _id_warm(conn))).fetchone()
    return linha["status"], linha["motivo"]


def test_gate_sem_lista_roda_as_duas_e_grava_a_terceira_camada_da_warm_leads(conn, relogio):
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    parceira = empresa_na_lista(conn, "Beta Sintética", rotulo="possivel_parceira")
    duvida = empresa_na_lista(conn, "Gama Sintética", rotulo="a_confirmar")
    boa = pessoa_warm(conn, "boa", alfa, "Alfa Sintética S.A.")
    analista = pessoa_warm(conn, "analista", alfa, "Alfa Sintética", cargo="Analista de Marketing", status="em_analise",
                           conferido=None)
    na_parceira = pessoa_warm(conn, "parceira", parceira, "Beta Sintética")
    na_duvida = pessoa_warm(conn, "duvida", duvida, "Gama Sintética")
    resultado = motor.executar(motor.Contexto(conn, relogio, {"lista": None}, {}, SEGREDO_TESTE), Gate())
    assert resultado.status == motor.StatusRodada.OK
    parametros = json.loads(conn.execute("SELECT parametros, escopo FROM rodadas ORDER BY id DESC").fetchone()[0])
    assert set(parametros["resultado"]) == {"direito_usp", "warm_leads"}
    assert _situacao(conn, boa) == ("elegivel", None)
    assert _status_warm(conn, analista) == ("estacionado", "abaixo_nivel_decisao")
    assert _situacao(conn, analista) == ("fora_do_recorte", "abaixo_nivel_decisao")
    assert _situacao(conn, na_parceira) == ("fora_do_recorte", "empresa_parceira")
    assert _status_warm(conn, na_parceira) == ("confirmado", None)
    assert _situacao(conn, na_duvida) == ("pendente", "empresa_a_confirmar")
    assert fila_de_abordagem(conn, LISTA_WARM_LEADS, relogio=relogio) == [boa]


def test_exclusao_do_hubspot_vale_pelo_nome_da_empresa_alvo(conn, relogio):
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    pid = pessoa_warm(conn, "boa", alfa, "Alfa Sintética")
    conn.execute("INSERT INTO exclusoes (tipo, empresa, empresa_chave, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('empresa', 'ALFA SINTETICA LTDA', 'alfa sintetica', 'cliente', 'hubspot', ?, ?)", (AGORA, AGORA))
    e = elegivel_para_abordar(carregar_para_fila(conn, pid, LISTA_WARM_LEADS), LISTA_WARM_LEADS, relogio=relogio)
    assert not e.elegivel and e.motivo == Motivo.CLIENTE


def test_quem_mudou_de_empresa_na_reconfirmacao_sai_da_empresa_alvo_e_pausa(conn, relogio):
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    pid = pessoa_warm(conn, "boa", alfa, "Alfa Sintética")
    conn.execute("UPDATE pessoas SET empresa = 'Outra Empresa Sintética' WHERE id = ?", (pid,))
    motor.executar(motor.Contexto(conn, relogio, {"lista": "warm_leads"}, {}, SEGREDO_TESTE), Gate())
    assert _status_warm(conn, pid) == ("pausado", "posicao_nova_fora_do_perfil")


def test_leva_da_warm_leads_um_decisor_e_uma_ponte_por_empresa_na_ordem_da_empresa(conn, relogio):
    registrar_sincronizacao(conn)
    p1 = empresa_na_lista(conn, "Alfa Sintética", prioridade="P1")
    p2 = empresa_na_lista(conn, "Beta Sintética", prioridade="P2", sinais=Sinais(viu_perfil_ceo=True))
    d1 = pessoa_warm(conn, "d1", p1, "Alfa Sintética", cargo="Head of Marketing")
    d2 = pessoa_warm(conn, "d2", p1, "Alfa Sintética", cargo="Gerente de Marketing")
    ponte = pessoa_warm(conn, "ponte", p1, "Alfa Sintética", cargo="CFO")
    outra = pessoa_warm(conn, "outra", p2, "Beta Sintética", cargo="CMO")
    leva = montar_leva_do_banco(conn, LISTA_WARM_LEADS, relogio=relogio)
    assert leva.entram == (d1, ponte, outra)
    assert dict(leva.ficam)[d2].value == "teto_empresa"
