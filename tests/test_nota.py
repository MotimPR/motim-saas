import json

from conftest import AdaptadorFalso, inserir_consulta, item
from motim_crawler.cli import main
from motim_crawler.etapas import nota_a_partir_do_banco
from motim_crawler.evidencia import Forca
from motim_crawler.nota import VERSAO_NOTA, calcular_nota
from motim_crawler.papel import Papel


def test_componente_desconhecido_e_nulo_nao_zero():
    n = calcular_nota(forca_escola=None, papel=None)
    assert n.total is None
    assert all(v is None for v in n.detalhe.values())
    n = calcular_nota(forca_escola=Forca.FORTE, papel=None)
    assert n.total == 30 and n.detalhe["papel"] is None and n.detalhe["relacao"] is None


def test_nao_decisor_vale_zero_conhecido():
    assert calcular_nota(forca_escola=None, papel=Papel.NAO_DECISOR).detalhe["papel"] == 0


def test_versao_no_detalhe():
    detalhe = json.loads(calcular_nota(forca_escola=Forca.FRACA, papel=Papel.PONTE).detalhe_json())
    assert detalhe["versao"] == VERSAO_NOTA and detalhe["componentes"]["evidencia"] == 10


def _popular(caminho_banco, conn, relogio, saida):
    cid = inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=[
        item("pessoa-a", "Pessoa A - CEO - Alfa | LinkedIn", "Direito pela USP"),
        item("pessoa-b", "Pessoa B - Gerente de Vendas - Beta | LinkedIn", "Mestrado USP, Direito"),
    ])
    assert main(["--db", str(caminho_banco), "rodada", "--etapa", "descoberta", "--fonte", "brave_search", "--apply"],
                relogio=relogio, adaptadores={"brave_search": adaptador}, saida=saida) == 0
    return cid


def test_recalcular_do_banco_da_o_valor_gravado(caminho_banco, conn, relogio, saida):
    _popular(caminho_banco, conn, relogio, saida)
    for linha in conn.execute("SELECT id, nota, nota_detalhe FROM pessoas"):
        nova = nota_a_partir_do_banco(conn, linha["id"])
        assert (nova.total, nova.detalhe_json()) == (linha["nota"], linha["nota_detalhe"])


def test_repontuar_recalcula_do_zero_e_e_idempotente(caminho_banco, conn, relogio, saida):
    _popular(caminho_banco, conn, relogio, saida)
    antes = conn.execute("SELECT id, nota FROM pessoas ORDER BY id").fetchall()
    # Bagunça a nota gravada: re-pontuar tem que voltar ao valor certo, não somar.
    conn.execute("UPDATE pessoas SET nota = 99")
    args = ["--db", str(caminho_banco), "repontuar"]
    assert main(args, relogio=relogio, saida=saida) == 0  # simulação
    assert conn.execute("SELECT count(*) FROM pessoas WHERE nota = 99").fetchone()[0] == len(antes)
    assert main(args + ["--apply"], relogio=relogio, saida=saida) == 0
    assert conn.execute("SELECT id, nota FROM pessoas ORDER BY id").fetchall() == antes
    assert main(args + ["--apply"], relogio=relogio, saida=saida) == 0
    assert conn.execute("SELECT id, nota FROM pessoas ORDER BY id").fetchall() == antes
    alterados = [r[0] for r in conn.execute("SELECT alterados FROM rodadas WHERE etapa = 'repontuar' ORDER BY id")]
    assert alterados == [len(antes), 0]
