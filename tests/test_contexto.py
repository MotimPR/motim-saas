"""Contexto do vínculo atual e o efeito no gate da Direito USP (decisão 37). Dados sintéticos, sem rede."""

import io
import json
from dataclasses import replace
from datetime import timedelta

import pytest

from conftest import AGORA, MOMENTO, SEGREDO_TESTE, inserir_pessoa, registrar_sincronizacao
from motim_crawler import rodada as motor
from motim_crawler.cli import main
from motim_crawler.contexto import Campo, Contexto, classificar_contexto
from motim_crawler.empresas import empresa_alvo_de_venda
from motim_crawler.evidencia import Forca
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    LISTA_WARM_LEADS,
    PessoaParaFila,
    carregar_para_fila,
    elegivel_para_abordar,
    fila_de_abordagem,
    papel_na_lista,
    status_a_gravar,
)
from motim_crawler.gate import Gate
from motim_crawler.motivos import Motivo, Status
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.relogio import relogio_fixo
from test_warm_leads_gate import empresa_na_lista

# Classificação

E, P, A, M = Contexto.ESCRITORIO, Contexto.SETOR_PUBLICO, Contexto.ACADEMIA, Contexto.MERCADO


@pytest.mark.parametrize("cargo, empresa, contexto", [
    # Escritório de advocacia: pela empresa, ou pelo cargo que nomeia o escritório.
    ("Sócio", "Sintético Advogados", E),
    ("Sócia", "Sintético e Fictício Advogados Associados", E),
    ("Associate", "Sintético Sociedade de Advogados", E),
    ("Advogado", "Sintético Advocacia", E),
    ("Partner", "Sintético Law Firm", E),
    ("Head Jurídico", "Escritório de Advocacia Sintético", E),
    ("Sócio do Sintético Advogados", None, E),
    ("Advogada autônoma", None, E),
    # Academia.
    ("Professor Doutor", "Universidade Sintética", A),
    ("Pesquisadora", "Faculdade Sintética", A),
    ("Diretor da Faculdade de Direito", "Universidade Sintética", A),
    ("Professora", None, A),
    ("Docente", "Empresa Sintética", A),
    ("Reitor", "Centro Universitário Sintético", A),
    # Judiciário e setor público.
    ("Juiz de Direito", "Tribunal de Justiça de São Paulo", P),
    ("Juíza Federal", "TRF3", P),
    ("Analista", "TJSP", P),
    ("Desembargador", None, P),
    ("Promotora de Justiça", "Ministério Público do Estado de São Paulo", P),
    ("Procurador da República", "MPF", P),
    ("Procuradora do Estado", None, P),
    ("Defensora Pública", "Defensoria Pública", P),
    ("Servidor", "Prefeitura de São Paulo", P),
    ("Assessor", "Secretaria da Fazenda", P),
    ("Diretor", "Governo do Estado de São Paulo", P),
    ("Coordenador", "Ministério da Justiça", P),
    ("Ministro do STF", None, P),
    # A Advocacia-Geral da União é setor público, não escritório.
    ("Advogado da União", "Advocacia-Geral da União", P),
    ("Diretor", "OAB SP", P),
    # Mercado: os falsos positivos que a regra evita.
    ("Diretor Jurídico", "Empresa Sintética S.A.", M),
    ("Diretora Jurídica", "Empresa Sintética", M),
    ("Head of Legal", "Empresa Sintética", M),
    ("General Counsel", "Empresa Sintética", M),
    ("Advogado interno", "Empresa Sintética", M),
    ("Procurement Director", "Empresa Sintética", M),
    ("Head of Procurement", "Empresa Sintética", M),
    ("Secretária Executiva", "Empresa Sintética", M),
    ("Head de Relações com Governo", "Empresa Sintética", M),
    ("Diretor de Relações Governamentais", "Empresa Sintética", M),
    ("Gerente do escritório regional", "Empresa Sintética", M),
    ("Advogado | OAB/SP 123456", "Empresa Sintética", M),
    ("Conselheiro", "Associação dos Advogados Sintética", M),
    ("Head of Trends", "Empresa Sintética", M),
    ("Diretor de Servidores e Infraestrutura", "Empresa Sintética", M),
    ("CEO", "Empresa Sintética", M),
    # O último campo do título às vezes é a escola: o decisor de mercado fica.
    ("Diretor Financeiro", "Universidade de São Paulo", M),
    ("CEO | Professor", "Empresa Sintética", M),
    # O cargo antigo não conta.
    ("Ex-juiz de direito | Diretor Executivo", "Empresa Sintética", M),
    ("Diretora Executiva, ex-sócia do Sintético Advogados", "Empresa Sintética", M),
    (None, None, M),
    ("", "", M),
])
def test_classificacao_do_contexto(cargo, empresa, contexto):
    assert classificar_contexto(cargo, empresa).contexto == contexto


def test_empresa_decide_antes_do_cargo():
    r = classificar_contexto("Professor | Sócio", "Sintético Advogados")
    assert (r.contexto, r.campo, r.termo) == (Contexto.ESCRITORIO, Campo.EMPRESA, "advogados")
    r = classificar_contexto("Juiz de Direito", None)
    assert (r.contexto, r.campo, r.termo) == (Contexto.SETOR_PUBLICO, Campo.CARGO, "juiz")


def test_c_level_e_decisor():
    assert classificar_papel("C-level").papel == Papel.DECISOR


# Efeito no gate (funções puras)

BOA = PessoaParaFila(
    status_lista=Status.CONFIRMADO, papel=Papel.DECISOR, forca_escola=Forca.FORTE, unidade="largo",
    cargo_conferido_em=MOMENTO - timedelta(days=10), exclusoes_sincronizadas_em=MOMENTO - timedelta(hours=1),
    empresa="Empresa Sintética", cargo="Diretora Financeira",
)


@pytest.mark.parametrize("cargo, empresa, motivo", [
    ("Sócio", "Sintético Advogados", Motivo.ESCRITORIO_ADVOCACIA),
    ("Professora Doutora", "Universidade Sintética", Motivo.ACADEMIA),
    ("Juiz de Direito", "TJSP", Motivo.SETOR_PUBLICO),
])
def test_contexto_estaciona_sem_descartar(relogio, cargo, empresa, motivo):
    pessoa = replace(BOA, status_lista=Status.QUALIFICADO, cargo=cargo, empresa=empresa)
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio)
    assert not r.elegivel and r.motivo == motivo
    assert status_a_gravar(Status.QUALIFICADO, r) == (Status.ESTACIONADO, motivo)


def test_escritorio_fica_como_ponte(relogio):
    socio = replace(BOA, cargo="Sócio", empresa="Sintético Advogados")
    assert papel_na_lista(socio, LISTA_DIREITO_USP) == Papel.PONTE
    # Sem papel conhecido, o escritório também é ponte, e não vai para a conferência.
    advogado = replace(socio, papel=Papel.INDEFINIDO, cargo="Advogado")
    r = elegivel_para_abordar(advogado, LISTA_DIREITO_USP, relogio=relogio)
    assert papel_na_lista(advogado, LISTA_DIREITO_USP) == Papel.PONTE
    assert r.motivo == Motivo.ESCRITORIO_ADVOCACIA and Motivo.PAPEL_A_CLASSIFICAR not in r.disparados
    # Abaixo do nível de decisão continua abaixo.
    estagiario = replace(socio, papel=Papel.NAO_DECISOR, cargo="Estagiário")
    assert papel_na_lista(estagiario, LISTA_DIREITO_USP) == Papel.NAO_DECISOR
    # Academia e setor público não viram ponte: o papel é o gravado.
    juiz = replace(BOA, cargo="Juiz de Direito", empresa="TJSP")
    assert papel_na_lista(juiz, LISTA_DIREITO_USP) == Papel.DECISOR


def test_escritorio_que_e_alvo_de_venda_segue_a_regra_normal(relogio):
    socio = replace(BOA, cargo="Sócio", empresa="Sintético Advogados", empresa_alvo_de_venda=True)
    assert elegivel_para_abordar(socio, LISTA_DIREITO_USP, relogio=relogio).elegivel
    assert papel_na_lista(socio, LISTA_DIREITO_USP) == Papel.DECISOR
    # A exceção é só do escritório: academia e setor público ficam fora de qualquer fila de venda.
    juiz = replace(BOA, cargo="Juiz de Direito", empresa="TJSP", empresa_alvo_de_venda=True)
    assert elegivel_para_abordar(juiz, LISTA_DIREITO_USP, relogio=relogio).motivo == Motivo.SETOR_PUBLICO


def test_ancora_nao_muda(relogio):
    # A âncora contrariada continua descartando; o contexto só estaciona.
    pessoa = replace(BOA, status_lista=Status.QUALIFICADO, cargo="Sócio", empresa="Sintético Advogados",
                     unidade="ribeirao_preto")
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio)
    assert (r.status_sugerido, r.motivo_status) == (Status.DESCARTADO, Motivo.RIBEIRAO_PRETO_CONFIRMADA)


def test_confirmado_que_mudou_para_escritorio_pausa(relogio):
    pessoa = replace(BOA, cargo="Sócia", empresa="Sintético Advogados", ja_confirmada=True)
    r = elegivel_para_abordar(pessoa, LISTA_DIREITO_USP, relogio=relogio)
    assert status_a_gravar(Status.CONFIRMADO, r) == (Status.PAUSADO, Motivo.POSICAO_NOVA_FORA_DO_PERFIL)


def test_warm_leads_nao_usa_o_contexto(relogio):
    # O contexto é só da fila de venda da Direito USP.
    pessoa = replace(BOA, cargo="Sócio", empresa="Sintético Advogados")
    r = elegivel_para_abordar(pessoa, LISTA_WARM_LEADS, relogio=relogio)
    assert Motivo.ESCRITORIO_ADVOCACIA not in r.disparados


# No banco

def _pessoa(conn, slug, *, cargo, empresa, status="em_analise", papel="decisor"):
    pid = inserir_pessoa(conn, nome=f"Pessoa {slug}", cargo=cargo, empresa=empresa, papel=papel, nota=50,
                         unidade="largo", status=status, confirmado_em=AGORA if status == "confirmado" else None,
                         cargo_conferido_em=AGORA)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'manual', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, trecho, prova, forca, coletada_em, versao_regras) "
                 "VALUES (?, 'manual', 'Direito pela USP', 'escola_curso', 'forte', ?, 1)", (pid, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, ?, ?)",
                 (pid, status, AGORA))
    return pid


def _gate(conn):
    ctx = motor.Contexto(conn, relogio_fixo(MOMENTO), {"lista": "direito_usp"}, {}, SEGREDO_TESTE)
    return motor.executar(ctx, Gate())


def _lista(conn, pid):
    return tuple(conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone())


def test_empresa_alvo_de_venda_so_na_fila_de_venda_dos_warm_leads(conn):
    empresa_na_lista(conn, "Venda Advogados")
    empresa_na_lista(conn, "Reativação Advogados", rotulo="ex_cliente")
    empresa_na_lista(conn, "Cliente Advogados", rotulo="cliente_ativo")
    empresa_na_lista(conn, "Parceira Advogados", rotulo="possivel_parceira")
    ausente = empresa_na_lista(conn, "Ausente Advogados")
    conn.execute("UPDATE empresa_lista SET ausente_desde = ? WHERE empresa_id = ?", (AGORA, ausente))
    assert empresa_alvo_de_venda(conn, "Venda Advogados")
    assert empresa_alvo_de_venda(conn, "venda advogados ltda")
    assert empresa_alvo_de_venda(conn, "Reativação Advogados")
    for nome in ("Cliente Advogados", "Parceira Advogados", "Ausente Advogados", "Outro Advogados", None, ""):
        assert not empresa_alvo_de_venda(conn, nome), nome


def test_gate_grava_contexto_reversivel_e_com_a_excecao(conn):
    registrar_sincronizacao(conn)
    empresa_na_lista(conn, "Alvo Advogados")
    boa = _pessoa(conn, "boa", cargo="Diretora Financeira", empresa="Empresa Sintética")
    socio = _pessoa(conn, "socio", cargo="Sócio", empresa="Sintético Advogados")
    alvo = _pessoa(conn, "alvo", cargo="Sócio", empresa="Alvo Advogados")
    professora = _pessoa(conn, "professora", cargo="Professora Doutora", empresa="Universidade Sintética")
    juiz = _pessoa(conn, "juiz", cargo="Juiz de Direito", empresa="TJSP")
    juridico = _pessoa(conn, "juridico", cargo="Diretor Jurídico", empresa="Empresa Sintética", papel="ponte")

    resultado = _gate(conn)
    assert resultado.status == motor.StatusRodada.OK
    assert _lista(conn, boa) == ("qualificado", None)
    assert _lista(conn, socio) == ("estacionado", "escritorio_advocacia")
    assert _lista(conn, alvo) == ("qualificado", None)
    assert _lista(conn, professora) == ("estacionado", "academia")
    assert _lista(conn, juiz) == ("estacionado", "setor_publico")
    assert _lista(conn, juridico) == ("qualificado", None)
    assert carregar_para_fila(conn, socio, LISTA_DIREITO_USP).empresa_alvo_de_venda is False
    assert carregar_para_fila(conn, alvo, LISTA_DIREITO_USP).empresa_alvo_de_venda is True
    # Ninguém é descartado nem sai do banco.
    assert conn.execute("SELECT count(*) FROM pessoa_lista WHERE status = 'descartado'").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 6
    camada = conn.execute("SELECT situacao, motivo FROM elegibilidade_lista WHERE pessoa_id = ?", (juiz,)).fetchone()
    assert tuple(camada) == ("fora_do_recorte", "setor_publico")

    r = json.loads(conn.execute("SELECT parametros FROM rodadas WHERE etapa = 'gate'").fetchone()[0])["resultado"]
    assert (r["contexto_escritorio_advocacia"], r["contexto_academia"], r["contexto_setor_publico"]) == (1, 1, 1)
    assert r["contexto_escritorio_alvo_de_venda"] == 1

    # Reversível: o juiz que vai para uma empresa volta ao recorte no gate seguinte.
    conn.execute("UPDATE pessoas SET cargo = 'Diretor Executivo', empresa = 'Empresa Nova' WHERE id = ?", (juiz,))
    _gate(conn)
    assert _lista(conn, juiz) == ("qualificado", None)


def test_alargar_o_banco_com_escritorios_academia_e_setor_publico_nao_alarga_a_fila(conn, relogio):
    registrar_sincronizacao(conn)
    boa = _pessoa(conn, "boa", cargo="Diretora Financeira", empresa="Empresa Sintética", status="confirmado")
    _gate(conn)
    fila = fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio)
    assert fila == [boa]
    for i in range(20):
        for slug, cargo, empresa in (("socio", "Sócio", f"Sintético {i} Advogados"),
                                     ("prof", "Professor", f"Universidade Sintética {i}"),
                                     ("juiz", "Juiz de Direito", f"TJSP {i}")):
            _pessoa(conn, f"{slug}-{i}", cargo=cargo, empresa=empresa, status="confirmado")
    _gate(conn)
    assert fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio) == fila


def test_status_conta_os_motivos_de_contexto(caminho_banco, conn):
    registrar_sincronizacao(conn)
    _pessoa(conn, "socio", cargo="Sócio", empresa="Sintético Advogados")
    _pessoa(conn, "juiz", cargo="Juiz de Direito", empresa="TJSP")
    _pessoa(conn, "juiza", cargo="Juíza", empresa="TRF3")
    _gate(conn)
    saida = io.StringIO()
    main(["--db", str(caminho_banco), "status"], relogio=relogio_fixo(MOMENTO), saida=saida)
    assert ("fora da fila de venda pelo contexto do vínculo (direito_usp, último gate, decisão 37): "
            "academia=0, escritorio_advocacia=1, setor_publico=2") in saida.getvalue()
