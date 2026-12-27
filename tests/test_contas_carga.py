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
        contas = [{**ITEM, "linha": n, **item} for n, item in enumerate(vez, 1)]
        gravado = corpo["p_gravar"] and all(c["em"] != "com_erro" for c in contas)
        return RespostaHttp(200, {}, json.dumps({"gravado": gravado, "contas": contas, **self.troca}).encode())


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


RECUSADA = [{}, {"em": "com_erro", "erro": "nome_com_outra_marca"}, {"em": "fora"}]


@pytest.mark.parametrize("antes, codigo, aviso, outro", [
    ([], 1, "nada foi gravado", "pode ter sido gravada"),
    ([FalhaRede("caiu")], 3, "pode ter sido gravada", "nada foi gravado"),  # a primeira tentativa pode ter gravado
    ([RespostaHttp(500, {}, b"{}")], 3, "pode ter sido gravada", "nada foi gravado"),
])
def test_recusada_na_gravacao_diz_qual_conta_e_se_gravou(tmp_path, antes, codigo, aviso, outro):
    """Entre a simulação e a gravação, alguém criou o mesmo cliente com outra marca."""
    banco = BancoFalso(TRES, *antes, RECUSADA)
    achado, saida, erro = _rodar(tmp_path, "--gravar", banco=banco)
    assert [p["p_gravar"] for p in banco.pedidos] == [False, True] + [True] * len(antes)
    assert "Conta Beta (conta-beta): com erro\n    recusada pelo banco: nome_com_outra_marca" in saida[saida.index("o banco recusou a gravação"):]
    assert achado == codigo and "não gravou o que simulou" in erro and aviso in erro and outro not in erro


def test_falha_na_simulacao_nao_conta_como_tentativa_de_gravar(tmp_path):
    codigo, _, erro = _rodar(tmp_path, "--gravar", banco=BancoFalso(FalhaRede("caiu"), TRES, RECUSADA))
    assert codigo == 1 and "nada foi gravado" in erro


RECUSA = RespostaHttp(404, {}, b'{"code": "PGRST202", "message": "sem a rota"}')


@pytest.mark.parametrize("vezes, troca, codigo, aviso", [
    ([RECUSA], {}, 1, "nada foi gravado"),
    ([FalhaRede("caiu")], {}, 1, "nada foi gravado"),
    ([TRES[:2]], {}, 1, "resposta fora do formato"),
    ([[{"em": "outra"}] * 3], {}, 1, "resposta fora do formato"),
    ([[{"linha": 2}, {"linha": 1}, {}]], {}, 1, "resposta fora do formato"),
    ([RespostaHttp(200, {}, b"<html>")], {}, 1, "resposta fora do formato"),
    ([RespostaHttp(200, {}, json.dumps({"contas": [{"linha": n, "em": "nova"} for n in (1, 2, 3)]}).encode())], {}, 1, "resposta fora do formato"),
    ([RespostaHttp(200, {}, json.dumps({"contas": [{"linha": n, "em": "com_erro"} for n in (1, 2, 3)]}).encode())], {}, 1, "resposta fora do formato"),
    ([TRES, RespostaHttp(200, {}, b"<html>")], {}, 3, "pode ter sido gravada"),
    ([TRES, FalhaRede("caiu")], {}, 3, "pode ter sido gravada"),
    ([TRES, TRES, FalhaRede("caiu")], {}, 3, "pode ter sido gravada"),
    ([TRES], {"gravado": False}, 1, "não gravou o que simulou"),
    ([TRES], {}, 3, "ainda teria o que gravar"),
])
def test_falha_diz_se_pode_ter_gravado(tmp_path, vezes, troca, codigo, aviso):
    achado, _, erro = _rodar(tmp_path, "--gravar", banco=BancoFalso(*vezes, **troca))
    assert achado == codigo and aviso in erro and CHAVE not in erro


@pytest.mark.parametrize("troca, motivo", [
    ({"nome": " "}, "sem marca ou nome"), ({"nome": "\u200b"}, "sem marca ou nome"), ({"marca": None}, "sem marca ou nome"),
    ({"saida": ""}, "saida tem de ser null"), ({"saida": False}, "saida tem de ser null"),
    ({"cidade": "Recife/PE"}, "campo desconhecido: cidade"), ({"quem_atende": "Pessoa A"}, "campo desconhecido: quem_atende"),
    ({"setores": "Saúde"}, "setores com valor de outro tipo"), ({"cidades": [7]}, "cidades com valor de outro tipo"), ({"escopo": ["X"]}, "escopo com valor de outro tipo"),
])
def test_conta_fora_do_formato_para_a_carga(tmp_path, troca, motivo):
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=[ALFA, {**BETA, **troca}])
    assert codigo == 2 and f"contas.json, conta 2: {motivo}" in erro


@pytest.mark.parametrize("campo", ["cidade", "setores", "saida"])
def test_o_valor_recusado_nao_sai_na_mensagem(tmp_path, campo):
    codigo, saida, erro = _rodar(tmp_path, contas=[{**ALFA, campo: {"a": "Texto Reservado"}}])
    assert codigo == 2 and "Reservado" not in saida + erro


@pytest.mark.parametrize("fim, repetidas", [
    ('"saida": "Contrato encerrado", "saida": null', "saida"),
    ('"saida": null, "escopo": "um", "escopo": "dois", "saida": null', "saida, escopo"),
])
def test_chave_repetida_no_json_para_a_carga(tmp_path, fim, repetidas):
    """Valeria a última: a conta que saiu entraria como ativa."""
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas='[{"marca": "conta-alfa", "nome": "Conta Alfa", ' + fim + "}]")
    assert codigo == 2 and f"contas.json, conta conta-alfa: chave repetida: {repetidas}\n" in erro


@pytest.mark.parametrize("outra", [
    {**BETA, "marca": "Conta-Alfa"}, {**BETA, "nome": "conta  alfa"}, {**BETA, "nome": "Conta Alfa", "saida": "Encerrou"},
])
def test_marca_ou_nome_repetido_no_json_para_a_carga(tmp_path, outra):
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=[ALFA, outra], atendimento="conta;quem atende\n")
    assert codigo == 2 and "contas.json, conta 2: marca ou nome repetido" in erro


def test_uma_linha_do_atendimento_nao_serve_a_duas_contas(tmp_path):
    """A marca de uma é o nome da outra: quem atende uma iria para as duas, sem aviso."""
    contas = [{"marca": "alfa", "nome": "Alfa Brasil", "saida": None}, {"marca": "alfa-educa", "nome": "Alfa", "saida": None}]
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=contas, atendimento="conta;quem atende\nAlfa;Pessoa A\n")
    assert codigo == 2 and "contas.json, conta 2: a linha Alfa da lista do atendimento já serviu a outra conta" in erro
    banco = BancoFalso([{}, {}])
    codigo, _, _ = _rodar(tmp_path, "--no-banco", contas=contas, atendimento="conta;quem atende\nAlfa Brasil;Pessoa A\nalfa-educa;Pessoa B\n", banco=banco)
    assert codigo == 0 and [c["perfil"]["quem_atende"] for c in banco.pedidos[0]["p_contas"]] == ["Pessoa A", "Pessoa B"]


@pytest.mark.parametrize("na_lista", ["E\u0301psilon", "\u00c9psi\u200blon", "\u00e9PSILON\u00a0"])
def test_a_conta_casa_mesmo_com_o_nome_escrito_de_outro_jeito(tmp_path, na_lista):
    codigo, saida, _ = _rodar(tmp_path, contas=[{**BETA, "nome": "\u00c9psilon"}], atendimento=f"conta;quem atende\n{na_lista};Pessoa A\n")
    assert codigo == 0 and "sem linha" not in saida and "sem conta" not in saida


def test_conta_sem_dizer_se_saiu_para_a_carga(tmp_path):
    codigo, _, erro = _rodar(tmp_path, contas=[{"marca": "conta-alfa", "nome": "Conta Alfa"}])
    assert codigo == 2 and "saida tem de ser null" in erro


@pytest.mark.parametrize("contas, atendimento, motivo", [
    ("{", ATENDIMENTO, "contas.json: não deu para ler o arquivo"),
    ("[]", ATENDIMENTO, "contas.json: esperava uma lista"),
    ([ALFA], "conta,quem atende\nConta Alfa,Pessoa A\n", "faltam as colunas"),
    ([ALFA], "conta;quem atende;quem atende\nConta Alfa;Pessoa A;Pessoa B\n", "atendimento.csv: coluna repetida"),
    ([ALFA], "conta;quem atende;;conta\nConta Alfa;Pessoa A;;Conta Beta\n", "atendimento.csv: coluna repetida"),
    ([ALFA], "conta;quem atende;;\nConta;Alfa;Pessoa A;\n", "atendimento.csv, linha 2: sem conta ou com número de colunas errado"),
    ([ALFA], 'conta;quem atende\nConta Alfa;"Pessoa A\nConta Beta;Pessoa B"\n', "linha 3: quebra de linha dentro do campo"),
    ([ALFA], "conta;quem atende\nConta Alfa\n", "linha 2: sem conta ou com número de colunas errado"),
    ([ALFA], "conta;quem atende\n;Pessoa A\n", "linha 2: sem conta"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A;Pessoa B\n", "linha 2: sem conta ou com número de colunas errado"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A\nconta alfa;Pessoa B\n", "linha 3: conta repetida"),
    ([ALFA], "conta;quem atende\nConta Alfa;Pessoa A\nconta-alfa;Pessoa B\n", "duas linhas na lista do atendimento"),
])
def test_arquivo_fora_do_formato(tmp_path, contas, atendimento, motivo):
    codigo, _, erro = _rodar(tmp_path, "--gravar", contas=contas, atendimento=atendimento)
    assert codigo == 2 and motivo in erro


def test_json_aninhado_demais_nao_derruba_o_programa(tmp_path):
    codigo, _, erro = _rodar(tmp_path, contas="[" * 200_000)
    assert codigo == 2 and "contas.json: não deu para ler o arquivo (RecursionError)" in erro


def test_arquivo_que_nao_existe_e_argumento_errado(tmp_path, capsys):
    erro = io.StringIO()
    assert main(["carregar", "--contas", str(tmp_path / "x.json"), "--atendimento", str(tmp_path / "x.csv")], ambiente={}, erro=erro) == 2
    assert "x.csv: não deu para ler o arquivo (FileNotFoundError)" in erro.getvalue()
    assert main(["carregar"]) == 2 and main(["--help"]) == 0


@pytest.mark.parametrize("atendimento", ["conta;quem atende;;\nConta Alfa;Pessoa A;;\n", "conta;quem atende; ;\nConta Alfa;Pessoa A\n",
                                         "conta;quem atende\nConta Alfa;Pessoa A;;\n"])
def test_colunas_vazias_do_excel_nao_param_a_carga(tmp_path, atendimento):
    banco = BancoFalso([{}])
    codigo, _, _ = _rodar(tmp_path, "--no-banco", contas=[ALFA], atendimento=atendimento, banco=banco)
    assert codigo == 0 and banco.pedidos[0]["p_contas"][0]["perfil"]["quem_atende"] == "Pessoa A"


@pytest.mark.parametrize("quebra, codigo, aviso", [("simulação no banco", 1, "nada foi gravado"), ("gravado, igual", 3, "pode ter sido gravada"), (None, 3, "pode ter sido gravada")])
def test_saida_que_fecha_diz_se_pode_ter_gravado(tmp_path, quebra, codigo, aviso):
    """Cano fechado ou disco cheio: ao escrever, ou só no fim, ao esvaziar o que ficou na memória."""
    class Saida(io.StringIO):
        def write(self, texto):
            if quebra and quebra in texto:
                raise BrokenPipeError("cano fechado")
            return super().write(texto)

        def flush(self):
            if quebra is None:
                raise BrokenPipeError("cano fechado")

    (tmp_path / "c.json").write_text(json.dumps([BETA]), encoding="utf-8")
    (tmp_path / "a.csv").write_text("conta;quem atende\n", encoding="utf-8")
    saida, erro = Saida(), io.StringIO()
    achado = main(["carregar", "--contas", str(tmp_path / "c.json"), "--atendimento", str(tmp_path / "a.csv"), "--gravar"], ambiente=AMBIENTE, saida=saida, erro=erro,
                  transporte=BancoFalso([{}], [{}], [{"em": "igual"}]), dormir=lambda s: None)
    assert achado == codigo and aviso in erro.getvalue()
    assert saida.closed  # aberta, o Python tentaria esvaziar de novo ao terminar, e o código viraria 120


def test_saida_e_erro_no_mesmo_cano_fechado_nao_mudam_o_codigo(tmp_path):
    """Com ``--gravar > log 2>&1``, dizer o erro também falha."""
    class Cano(io.StringIO):
        def write(self, texto):
            if "gravado, igual" in texto:
                raise BrokenPipeError("cano fechado")
            return super().write(texto)

    (tmp_path / "c.json").write_text(json.dumps([BETA]), encoding="utf-8")
    (tmp_path / "a.csv").write_text("conta;quem atende\n", encoding="utf-8")

    class Erro(io.StringIO):
        def write(self, texto):
            raise BrokenPipeError("cano fechado")

    saida, erro = Cano(), Erro()
    achado = main(["carregar", "--contas", str(tmp_path / "c.json"), "--atendimento", str(tmp_path / "a.csv"), "--gravar"], ambiente=AMBIENTE, saida=saida, erro=erro,
                  transporte=BancoFalso([{}], [{}], [{"em": "igual"}]), dormir=lambda s: None)
    assert achado == 3 and saida.closed and erro.closed


def test_nome_que_a_saida_nao_sabe_escrever_nao_derruba_a_carga(tmp_path):
    """A saída redirecionada no Windows é cp1252."""
    (tmp_path / "c.json").write_text(json.dumps([{**BETA, "nome": "E\u0301psilon"}]), encoding="utf-8")
    (tmp_path / "a.csv").write_text("conta;quem atende\n", encoding="utf-8")
    saida = io.TextIOWrapper(io.BytesIO(), encoding="cp1252")
    codigo = main(["carregar", "--contas", str(tmp_path / "c.json"), "--atendimento", str(tmp_path / "a.csv"), "--gravar"], ambiente=AMBIENTE, saida=saida,
                  transporte=BancoFalso([{}], [{}], [{"em": "igual"}]), dormir=lambda s: None)
    saida.flush()
    assert codigo == 0 and b"psilon (conta-beta): nova" in saida.buffer.getvalue()


def test_nao_roda_no_actions_nem_sem_a_chave(tmp_path):
    codigo, saida, erro = _rodar(tmp_path, "--no-banco", ambiente={**AMBIENTE, "GITHUB_ACTIONS": "true"})
    assert (codigo, saida) == (7, "") and "público" in erro
    codigo, _, erro = _rodar(tmp_path, "--no-banco", ambiente={})
    assert codigo == 7 and "SUPABASE_SECRET_KEY" in erro
