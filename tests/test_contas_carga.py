"""Carga das contas do Porta-vozes (MOT-587): leitura dos dois arquivos, relatório e linha de comando. Sem rede, só dados inventados.

As regras da gravação (não duplicar, não apagar o que uma pessoa conferiu) são do banco: ver banco_central/testes/eventos/ensaio_3.py.
"""

from __future__ import annotations

import io
import json
from pathlib import Path

import pytest

from clipping_falso import AMBIENTE, CHAVE, URL
from motim_crawler.contas.__main__ import main
from motim_crawler.http import FalhaRede, RespostaHttp

ALFA = {"marca": "conta-alfa", "nome": "Conta Alfa", "saida": None, "setores": ["Tecnologia e software"], "setor_na_ficha": "SaaS de gestão",
        "setores_de_quem_compra": [], "cidades": ["Recife/PE"], "concorrentes": ["Rival A"], "escopo": "Não cobre eventos", "renovacao": "2027-05-10"}
BETA = {"marca": "conta-beta", "nome": "Conta Beta", "saida": None}
GAMA = {"marca": "conta-gama", "nome": "Conta Gama", "saida": "Fim previsto em janeiro"}
ATENDIMENTO = "conta;quem atende\nconta  ALFA;Pessoa A\nconta-beta;\nConta Gama;Pessoa C\n"
ITEM = {"em": "nova", "ja_no_saas": False, "conferida": False, "nao_encontrados": [], "mudaram": [], "mantidos": []}


class BancoFalso:
    """Responde à eventos.carregar_contas: a cada pedido, o próximo item da lista de resultados. O último se repete."""

    def __init__(self, *vezes: list[dict], **troca) -> None:
        self.vezes, self.troca, self.pedidos = list(vezes), troca, []

    def __call__(self, req) -> RespostaHttp:
        assert (req.metodo, req.url) == ("POST", f"{URL}/rest/v1/rpc/carregar_contas")
        assert req.cabecalhos["apikey"] == CHAVE and req.cabecalhos["content-profile"] == "eventos"
        corpo = json.loads(req.corpo.decode("utf-8"))
        assert set(corpo) == {"p_contas", "p_gravar"}
        self.pedidos.append(corpo)
        vez = self.vezes.pop(0) if len(self.vezes) > 1 else self.vezes[0]
        if isinstance(vez, Exception):
            raise vez
        if isinstance(vez, RespostaHttp):
            return vez
        contas = [{**ITEM, **item, "linha": n} for n, item in enumerate(vez, 1)]
        return RespostaHttp(200, {}, json.dumps({"gravado": corpo["p_gravar"], "contas": contas, **self.troca}).encode())


def _rodar(pasta: Path, *opcoes: str, contas: object = (ALFA, BETA, GAMA), atendimento: str = ATENDIMENTO, banco=None, ambiente=AMBIENTE):
    def sem_banco(req):
        raise AssertionError("abriu conexão")
    (pasta / "contas.json").write_text(contas if isinstance(contas, str) else json.dumps(contas, ensure_ascii=False), encoding="utf-8-sig")
    (pasta / "atendimento.csv").write_text(atendimento, encoding="utf-8-sig")
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(["carregar", "--contas", str(pasta / "contas.json"), "--atendimento", str(pasta / "atendimento.csv"), *opcoes],
                  transporte=banco or sem_banco, ambiente=ambiente, saida=saida, erro=erro, dormir=lambda s: None)
    return codigo, saida.getvalue(), erro.getvalue()


TRES = [{}, {}, {"em": "fora"}]
DE_NOVO = [{"em": "igual"}, {"em": "mantida", "mantidos": ["escopo"]}, {"em": "fora"}]


def test_manda_o_perfil_com_quem_atende_e_a_saida(tmp_path):
    banco = BancoFalso(TRES)
    codigo, _, erro = _rodar(tmp_path, "--no-banco", banco=banco)
    assert (codigo, erro) == (0, "")
    perfil = {c: v for c, v in ALFA.items() if c not in ("marca", "nome", "saida")}
    assert banco.pedidos == [{"p_gravar": False, "p_contas": [
        {"marca": "conta-alfa", "nome": "Conta Alfa", "perfil": {**perfil, "quem_atende": "Pessoa A"}},
        {"marca": "conta-beta", "nome": "Conta Beta", "perfil": {"quem_atende": ""}},
        {"marca": "conta-gama", "nome": "Conta Gama", "perfil": {"quem_atende": "Pessoa C"}, "saida": "Fim previsto em janeiro"}]}]


def test_sem_opcao_nao_abre_conexao_e_diz_o_que_um_arquivo_tem_e_o_outro_nao(tmp_path):
    codigo, saida, erro = _rodar(tmp_path, atendimento="conta;quem atende\nConta Alfa;Pessoa A\nConta Delta;Pessoa D\n", ambiente={})
    assert (codigo, erro) == (0, "")
    assert saida.splitlines() == [
        "lidas: 3 contas em contas.json, 1 delas com saída, e 2 linhas em atendimento.csv",
        "  1 contas sem linha na lista do atendimento: Conta Beta",
        "  1 linhas do atendimento sem conta nesta carga: Conta Delta",
        "nada foi gravado, e o banco não foi lido (--no-banco compara com ele; --gravar grava)"]


def test_relatorio_conta_por_conta(tmp_path):
    codigo, saida, _ = _rodar(tmp_path, "--no-banco", contas=[ALFA, BETA, GAMA, {**BETA, "marca": "conta-delta", "nome": "Conta Delta"}], banco=BancoFalso([
        {"ja_no_saas": True, "nao_encontrados": ["concorrentes", "renovacao", "quem_atende"]},
        {"em": "atualizada", "conferida": True, "mudaram": ["quem_atende"], "mantidos": ["escopo", "setores"]},
        {"em": "fora", "ja_no_saas": True}, {}]))
    assert codigo == 0
    assert saida[saida.index("simulação no banco"):].splitlines() == [
        "simulação no banco, nada gravado:",
        "  2 novas, 1 atualizadas, 1 de fora, com saída",
        "  Conta Alfa (conta-alfa): nova",
        "    já estava no SaaS: recebe só o perfil",
        "    não encontrado: concorrentes, próxima renovação",
        "    quem atende: não informado",
        "    perfil não conferido",
        "  Conta Beta (conta-beta): atualizada",
        "    mudou: quem atende",
        "    o arquivo traz outro valor, e ficou o da pessoa: escopo, setores",
        "    perfil já conferido por uma pessoa",
        "  Conta Gama (conta-gama): fora",
        "    motivo: Fim previsto em janeiro",
        "    continua no SaaS, como estava: a carga não tira conta",
        "  Conta Delta (conta-delta): nova",
        "    cliente novo no SaaS: passa a aparecer também nos Links de PR. Confira se já não está lá com outro nome",
        "    perfil não conferido"]


def test_gravar_simula_grava_e_confere(tmp_path):
    banco = BancoFalso(TRES, TRES, DE_NOVO)
    codigo, saida, erro = _rodar(tmp_path, "--gravar", banco=banco)
    assert (codigo, erro) == (0, "")
    assert [p["p_gravar"] for p in banco.pedidos] == [False, True, False]
    assert saida.endswith("gravado, igual à simulação\nconferido: a mesma carga de novo não muda nada\n")


def test_gravou_diferente_da_simulacao_mostra_o_que_gravou(tmp_path):
    codigo, saida, _ = _rodar(tmp_path, "--gravar", banco=BancoFalso(TRES, DE_NOVO, DE_NOVO))
    assert codigo == 0
    assert "o arquivo traz outro valor, e ficou o da pessoa: escopo" in saida[saida.index("gravado, com diferença da simulação"):]


def test_conta_recusada_para_antes_de_gravar(tmp_path):
    banco = BancoFalso([{}, {"em": "com_erro", "erro": "contas_setores"}, {"em": "fora"}])
    codigo, saida, erro = _rodar(tmp_path, "--gravar", banco=banco)
    assert codigo == 1 and len(banco.pedidos) == 1
    assert "  Conta Beta (conta-beta): com erro\n    recusada pelo banco: contas_setores\n" in saida
    assert "nenhuma é gravada" in erro


RECUSA = RespostaHttp(404, {}, b'{"code": "PGRST202", "message": "sem a rota"}')


@pytest.mark.parametrize("vezes, troca, codigo, aviso", [
    ([RECUSA], {}, 1, "nada foi gravado"),
    ([FalhaRede("caiu")], {}, 1, "nada foi gravado"),
    ([TRES[:2]], {}, 1, "resposta fora do formato"),
    ([[{"em": "outra"}] * 3], {}, 1, "resposta fora do formato"),
    ([TRES, FalhaRede("caiu")], {}, 3, "pode ter sido gravada"),
    ([TRES, TRES, FalhaRede("caiu")], {}, 3, "pode ter sido gravada"),
    ([TRES], {"gravado": False}, 3, "não gravou o que simulou"),
    ([TRES], {}, 3, "ainda teria o que gravar"),
])
def test_falha_diz_se_pode_ter_gravado(tmp_path, vezes, troca, codigo, aviso):
    achado, _, erro = _rodar(tmp_path, "--gravar", banco=BancoFalso(*vezes, **troca))
    assert achado == codigo and aviso in erro and CHAVE not in erro


@pytest.mark.parametrize("troca, motivo", [
    ({"nome": " "}, "sem marca ou nome"), ({"marca": None}, "sem marca ou nome"),
    ({"saida": ""}, "saida tem de ser null"), ({"saida": False}, "saida tem de ser null"),
    ({"cidade": "Recife/PE"}, "campo desconhecido: cidade"), ({"quem_atende": "Pessoa A"}, "campo desconhecido: quem_atende"),
    ({"setores": "Saúde"}, "setores com valor de outro tipo"), ({"cidades": [7]}, "cidades com valor de outro tipo"), ({"escopo": ["X"]}, "escopo com valor de outro tipo"),
])
def test_conta_fora_do_formato_para_a_carga(tmp_path, troca, motivo):
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=[ALFA, {**BETA, **troca}])
    assert codigo == 2 and f"contas.json, conta 2: {motivo}" in erro


def test_conta_sem_dizer_se_saiu_para_a_carga(tmp_path):
    codigo, _, erro = _rodar(tmp_path, contas=[{"marca": "conta-alfa", "nome": "Conta Alfa"}])
    assert codigo == 2 and "saida tem de ser null" in erro


@pytest.mark.parametrize("contas, atendimento, motivo", [
    ("{", ATENDIMENTO, "contas.json: não deu para ler o arquivo"),
    ("[]", ATENDIMENTO, "contas.json: esperava uma lista"),
    ([ALFA], "conta,quem atende\nConta Alfa,Pessoa A\n", "faltam as colunas"),
    ([ALFA], "conta;quem atende\nConta Alfa\n", "linha 2: sem conta ou com número de colunas errado"),
    ([ALFA], "conta;quem atende\n;Pessoa A\n", "linha 2: sem conta"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A;Pessoa B\n", "linha 2: sem conta ou com número de colunas errado"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A\nconta alfa;Pessoa B\n", "linha 3: conta repetida"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A\nconta-alfa;Pessoa B\n", "duas linhas na lista do atendimento"),
])
def test_arquivo_fora_do_formato(tmp_path, contas, atendimento, motivo):
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=contas, atendimento=atendimento)
    assert codigo == 2 and motivo in erro


def test_arquivo_que_nao_existe_e_argumento_errado(tmp_path, capsys):
    erro = io.StringIO()
    assert main(["carregar", "--contas", str(tmp_path / "x.json"), "--atendimento", str(tmp_path / "x.csv")], ambiente={}, erro=erro) == 2
    assert "x.csv: não deu para ler o arquivo (FileNotFoundError)" in erro.getvalue()
    assert main(["carregar"]) == 2 and main(["--help"]) == 0


def test_nao_roda_no_actions_nem_sem_a_chave(tmp_path):
    codigo, saida, erro = _rodar(tmp_path, "--no-banco", ambiente={**AMBIENTE, "GITHUB_ACTIONS": "true"})
    assert (codigo, saida) == (7, "") and "público" in erro
    codigo, _, erro = _rodar(tmp_path, "--no-banco", ambiente={})
    assert codigo == 7 and "SUPABASE_SECRET_KEY" in erro
