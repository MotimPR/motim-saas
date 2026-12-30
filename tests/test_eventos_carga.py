"""Carga da base de eventos do Porta-vozes (P-MOT-28): leitura dos arquivos e linha de comando. Sem rede, só dados inventados.

As regras da gravação (não duplicar, não apagar correção) são do banco: ver banco_central/testes/eventos/ensaio_2.py.
"""

from __future__ import annotations

import csv
import io
import json
import re
from pathlib import Path

import pytest

from clipping_falso import AMBIENTE, CHAVE, URL
from motim_crawler.clipping.api import ClienteApi, ErroApi, PedidoRecusado
from motim_crawler.eventos import carga
from motim_crawler.eventos.__main__ import main
from motim_crawler.http import FalhaRede, RespostaHttp

RAIZ = Path(__file__).resolve().parents[1]
COLUNAS = ["Evento", "Início", "Fim", "Mês", "Cidade", "UF", "Local", "Modalidade", "Segmento", "Outros segmentos", "Formato", "Perfil",
           "Organizador", "Chamada de palestrantes", "Chamada até", "De onde vem a data", "Nº de fontes", "Fontes", "Link", "Observação"]
LINHA = {"Evento": "Evento Alfa", "Início": "2027-04-10", "Fim": "2027-04-12", "Mês": "2027-04", "Cidade": "Recife", "UF": "PE",
         "Segmento": "Saúde", "Formato": "Outro", "Perfil": "Mercado", "De onde vem a data": "site oficial", "Nº de fontes": "1",
         "Fontes": "Fonte A", "Link": "https://alfa.exemplo.test/"}
SEM_DATA = "Evento Vigia|3 e 4/05/2026, Centro A, Recife|Sem data de 2027 achada|https://vigia.exemplo.test/\n"


def _arquivos(pasta: Path, *trocas: dict, sem_data: str = SEM_DATA, colunas: list[str] = COLUNAS) -> tuple[Path, Path]:
    base, lista = pasta / "base.csv", pasta / "semdata.txt"
    with base.open("w", encoding="utf-8-sig", newline="") as arquivo:
        escritor = csv.DictWriter(arquivo, colunas, delimiter=";", restval="", extrasaction="ignore")
        escritor.writeheader()
        escritor.writerows({**LINHA, **t} for t in trocas)
    lista.write_text(sem_data, encoding="utf-8")
    return base, lista


class BancoFalso:
    """Responde à eventos.carregar_eventos. Guarda só quantos eventos já entraram: a regra de verdade está no ensaio do banco."""

    def __init__(self, **troca) -> None:
        self.pedidos: list[dict] = []
        self.gravados = 0
        self.troca = troca

    def __call__(self, req) -> RespostaHttp:
        assert (req.metodo, req.url) == ("POST", f"{URL}/rest/v1/rpc/carregar_eventos")
        assert req.cabecalhos["apikey"] == CHAVE and req.cabecalhos["content-profile"] == "eventos"
        assert req.cabecalhos["content-type"] == "application/json"
        corpo = json.loads(req.corpo.decode("utf-8"))
        assert set(corpo) == {"p_eventos", "p_gravar"}
        self.pedidos.append(corpo)
        itens = [{"linha": n, "id": n + 100} for n in range(1, len(corpo["p_eventos"]) + 1)]
        saida = {r: [] for r in ("novo", "atualizado", "igual", "mantido", "excluido", "repetido", "recusado", "fora_do_arquivo")}
        saida |= {"novo": itens[self.gravados:], "igual": itens[:self.gravados], "gravado": corpo["p_gravar"], **self.troca}
        if saida["gravado"] and "novo" not in self.troca:
            self.gravados = len(itens)
        return RespostaHttp(200, {}, json.dumps(saida).encode())


def _rodar(arquivos: tuple[Path, Path], *opcoes: str, banco=None, ambiente=AMBIENTE) -> tuple[int, str, str]:
    def sem_banco(req):
        raise AssertionError("abriu conexão")
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(["carregar", "--base", str(arquivos[0]), "--sem-data", str(arquivos[1]), *opcoes], transporte=banco or sem_banco,
                  ambiente=ambiente, saida=saida, erro=erro, dormir=lambda s: None)
    return codigo, saida.getvalue(), erro.getvalue()


# --- leitura --------------------------------------------------------------------------------------------------------

def test_linha_inteira_vira_evento(tmp_path):
    leitura = carga.ler(*_arquivos(tmp_path, {
        "Local": " Pavilhão A ", "Modalidade": "presencial", "Outros segmentos": "IA e dados, RH e liderança", "Perfil": "Acadêmico ou científico",
        "Organizador": "Entidade A", "Chamada de palestrantes": "#https://alfa.exemplo.test/palestre", "Chamada até": "2027-01-15",
        "Nº de fontes": "2", "Fontes": "Fonte A, Fonte B", "Observação": "Nota"}))
    assert leitura.eventos == [
        {"nome": "Evento Alfa", "inicio": "2027-04-10", "fim": "2027-04-12", "cidade": "Recife", "uf": "PE", "local": "Pavilhão A",
         "modalidade": "presencial", "segmento": "Saúde", "outros_segmentos": ["IA e dados", "RH e liderança"], "formato": "Outro",
         "perfil": "academico", "organizador": "Entidade A", "link": "https://alfa.exemplo.test/", "data_origem": "site oficial",
         "fontes": ["Fonte A", "Fonte B"], "observacao": "Nota", "porta": "candidatura", "porta_link": "https://alfa.exemplo.test/palestre",
         "prazo": "2027-01-15"},
        {"nome": "Evento Vigia", "link": "https://vigia.exemplo.test/", "fontes": ["Lista sem data de 2027"],
         "observacao": "Última edição conhecida: 3 e 4/05/2026, Centro A, Recife. Sem data de 2027 achada"}]
    assert leitura.origens == [("base.csv", 2), ("semdata.txt", 1)]
    assert (leitura.na_base, leitura.sem_data, leitura.ja_na_base) == (1, 1, 0)


def test_vazio_fica_fora_e_nao_vira_valor(tmp_path):
    evento = carga.ler(*_arquivos(tmp_path, {"Início": "", "Fim": "", "Cidade": "", "UF": "", "Segmento": "Sem segmento definido"})).eventos[0]
    assert evento == {"nome": "Evento Alfa", "previsto": "2027-04", "formato": "Outro", "perfil": "mercado", "link": "https://alfa.exemplo.test/",
                      "data_origem": "site oficial", "fontes": ["Fonte A"]}


def test_link_perde_a_cerquilha_da_frente(tmp_path):
    leitura = carga.ler(*_arquivos(tmp_path, {"Link": "#https://alfa.exemplo.test/a#b"}, {"Evento": "Evento Beta"}))
    assert leitura.eventos[0]["link"] == "https://alfa.exemplo.test/a#b"
    assert leitura.links_limpos == 1


@pytest.mark.parametrize("texto, esperado", [
    ("", []),
    ("Construção, imóveis e arquitetura", ["Construção, imóveis e arquitetura"]),
    ("Indústria, energia e logística, Marketing, vendas e comunicação, Educação",
     ["Indústria, energia e logística", "Marketing, vendas e comunicação", "Educação"]),
    (", ".join(carga.SEGMENTOS), list(carga.SEGMENTOS)),
])
def test_outros_segmentos_casam_pela_lista(texto, esperado):
    assert carga.separar_segmentos(texto) == esperado


@pytest.mark.parametrize("texto", ["Moda", "Saúde, Moda", "Saúde Educação", "SaúdeEducação", "Saúdes", "imóveis e arquitetura"])
def test_segmento_fora_da_lista_para_a_carga(texto):
    with pytest.raises(carga.ErroCarga):
        carga.separar_segmentos(texto)


def test_a_lista_de_segmentos_e_a_do_banco():
    arquivo = next((RAIZ / "banco_central/migracoes").rglob("*saas_eventos_1_base_porta_e_historico.sql"))
    regra = re.search(r"eventos_segmento check \(segmento in \((.*?)\)\)", arquivo.read_text(encoding="utf-8"), re.S)[1]
    assert re.findall(r"'([^']+)'", regra) == list(carga.SEGMENTOS)


def test_evento_nas_duas_listas_entra_uma_vez_e_nada_se_perde(tmp_path):
    lista = SEM_DATA + "\nEVENTO  alfa|1/05/2026, Recife|Data a confirmar|https://oficial.exemplo.test/\n"
    leitura = carga.ler(*_arquivos(tmp_path, {"Observação": "Nota"}, sem_data=lista))
    assert [e["nome"] for e in leitura.eventos] == ["Evento Alfa", "Evento Vigia"]
    assert leitura.eventos[0]["observacao"] == "Nota. Última edição conhecida: 1/05/2026, Recife. Data a confirmar. Site: https://oficial.exemplo.test/"
    assert (leitura.sem_data, leitura.ja_na_base) == (2, 1)


def test_nome_em_mais_de_uma_data_da_base_nao_decide_qual_e_o_sem_data(tmp_path):
    lista = "Evento Alfa|1/05/2026, Recife|Sem data|https://oficial.exemplo.test/\n"
    leitura = carga.ler(*_arquivos(tmp_path, {}, {"Cidade": "Natal", "Link": "https://alfa.exemplo.test/natal"}, sem_data=lista))
    assert len(leitura.eventos) == 3 and leitura.ja_na_base == 0


@pytest.mark.parametrize("data, juntos", [
    ({"Início": "2026-04-10", "Fim": "", "Mês": "2026-04"}, False),  # a edição que a lista já conhece não é a que falta
    ({"Início": "", "Fim": "", "Mês": "2026-04"}, False), ({"Início": "", "Fim": "", "Mês": "2027-04"}, True), ({"Início": "", "Fim": "", "Mês": ""}, True), ({"Início": "2028-04-10", "Fim": ""}, True),
])
def test_so_a_edicao_seguinte_responde_pela_lista_sem_data(tmp_path, data, juntos):
    leitura = carga.ler(*_arquivos(tmp_path, data, sem_data="Evento Alfa|30/12/2025 a 2/01/2026, Recife|Sem data|https://oficial.exemplo.test/\n"))
    assert (len(leitura.eventos), leitura.ja_na_base) == ((1, 1) if juntos else (2, 0))


@pytest.mark.parametrize("edicao, conhecida", [
    ("3 e 4/05/26, Recife", 2026), ("05/26", 2026), ("maio de 2026", 2026), ("Rua A, 9000, 1/05/2026", 2026), ("1/05/2026, sala 2799, CEP 52030-000", 2026),
    ("30/12/25 a 2/01/26", 2026), ("1/12/2025 e 05/26", 2026), ("26/05/2025", 2025),
])
def test_o_ano_da_ultima_edicao_sai_de_qualquer_formato(tmp_path, edicao, conhecida):
    for ano, juntos in ((conhecida, 0), (conhecida + 1, 1)):
        base = _arquivos(tmp_path, {"Início": f"{ano}-04-10", "Fim": ""}, sem_data=f"Evento Alfa|{edicao}|Sem data|https://oficial.exemplo.test/\n")
        assert carga.ler(*base).ja_na_base == juntos, (edicao, ano)


def test_entre_duas_edicoes_a_lista_vai_para_a_seguinte(tmp_path):
    lista = "Evento Alfa|1/05/2026, Recife|Sem data|https://oficial.exemplo.test/\n"
    leitura = carga.ler(*_arquivos(tmp_path, {"Início": "2026-05-01", "Fim": ""}, {}, sem_data=lista))
    assert len(leitura.eventos) == 2 and "observacao" not in leitura.eventos[0] and "1/05/2026" in leitura.eventos[1]["observacao"]


@pytest.mark.parametrize("troca, motivo", [
    ({"Evento": ""}, "Evento vazio"), ({"Link": ""}, "Link vazio"), ({"Link": "ftp://x.test"}, "Link vazio"), ({"Link": "https://x.test/a b"}, "Link vazio"),
    ({"Chamada de palestrantes": "por e-mail"}, "Chamada de palestrantes vazio"), ({"Início": "10/04/2027"}, "data de inicio"),
    ({"Fim": "12/04/2027"}, "data de fim"), ({"Chamada até": "janeiro"}, "data de prazo"), ({"Início": "2027-04-10 09:00"}, "data de inicio"), ({"Perfil": "Social"}, "Perfil fora"),
    ({"Outros segmentos": "Moda"}, "segmento fora"), ({"Nº de fontes": "3"}, "Fontes não bate"),
])
def test_linha_ilegivel_para_tudo_e_diz_onde_sem_o_nome(tmp_path, troca, motivo):
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}, troca), "--gravar")
    assert codigo == 2 and saida == ""
    assert erro.startswith(f"erro: base.csv, linha 3: {motivo}") and "Alfa" not in erro


def test_arquivo_errado_para_a_carga(tmp_path):
    base, lista = _arquivos(tmp_path, {}, colunas=[c for c in COLUNAS if c not in ("UF", "Link")])
    assert _rodar((base, lista))[0::2] == (2, "erro: base.csv: faltam as colunas Link, UF\n")
    base, lista = _arquivos(tmp_path, {}, sem_data="Evento Vigia|3/05/2026|https://vigia.exemplo.test/\n")
    assert _rodar((base, lista))[2].startswith("erro: semdata.txt, linha 1: esperava nome")
    base, lista = _arquivos(tmp_path, {}, sem_data="|3/05/2026|Sem data|https://vigia.exemplo.test/\n")
    assert _rodar((base, lista))[2].startswith("erro: semdata.txt, linha 1: esperava nome")
    base, lista = _arquivos(tmp_path, {}, sem_data="Evento Vigia|3/05/2026|Sem data|vigia\n")
    assert _rodar((base, lista))[2] == "erro: semdata.txt, linha 1: link vazio ou fora do formato http(s)://\n"
    base.write_text(base.read_text(encoding="utf-8") + "Evento Solto;2027-01-01\n", encoding="utf-8")
    assert _rodar((base, lista))[2] == "erro: base.csv, linha 3: número de colunas errado\n"


def test_arquivo_que_nao_abre_diz_qual(tmp_path):
    ruim = "não deu para ler o arquivo"
    base, lista = _arquivos(tmp_path, {})
    assert _rodar((tmp_path / "nada.csv", lista))[2] == f"erro: nada.csv: {ruim} (FileNotFoundError)\n"
    assert _rodar((base, tmp_path / "nada.txt"))[2] == f"erro: nada.txt: {ruim} (FileNotFoundError)\n"
    assert _rodar((tmp_path, lista))[2].startswith(f"erro: {tmp_path.name}: {ruim}")  # uma pasta no lugar do arquivo
    lista.write_bytes("Café|1/05/2026|Sem data|https://x.test/".encode("cp1252"))
    assert _rodar((base, lista))[0::2] == (2, f"erro: semdata.txt: {ruim} (UnicodeDecodeError)\n")
    base.write_bytes("Evento;Início\nCafé".encode("cp1252"))
    assert _rodar((base, lista))[2] == f"erro: base.csv: {ruim} (UnicodeDecodeError)\n"
    base.write_text(";".join(COLUNAS) + '\n"Evento"x;', encoding="utf-8")
    assert _rodar((base, lista))[0::2] == (2, f"erro: base.csv: {ruim} (Error)\n")


def test_base_sem_evento_nao_e_carga(tmp_path):
    banco = BancoFalso()
    assert _rodar(_arquivos(tmp_path), "--gravar", banco=banco) == (2, "", "erro: base.csv: nenhum evento no arquivo\n") and not banco.pedidos


def test_a_lista_sem_data_pode_ter_bom(tmp_path):
    base, lista = _arquivos(tmp_path, {})
    lista.write_text(SEM_DATA, encoding="utf-8-sig")
    assert carga.ler(base, lista).eventos[1]["nome"] == "Evento Vigia"


# --- linha de comando -----------------------------------------------------------------------------------------------

def test_por_padrao_simula_sem_conexao_e_conta_tudo(tmp_path):
    arquivos = _arquivos(tmp_path, {}, {"Evento": "Evento Beta", "Início": "", "Fim": "", "Link": "#https://beta.exemplo.test/"})
    codigo, saida, erro = _rodar(arquivos, ambiente={})
    assert (codigo, erro) == (0, "")
    assert "lido: 2 linhas na base e 1 na lista sem data, 3 ao todo" in saida and "eventos a carregar: 3 (0 " in saida
    assert "1 com dia, 1 só com o mês, 1 sem data" in saida and "1 links sem o #" in saida and "nada foi gravado" in saida


def test_o_que_a_base_ja_traz_nao_conta_como_sem_data(tmp_path):
    lista = SEM_DATA + "Evento Alfa|3/05/2026|Sem data|https://alfa.exemplo.test/\n"
    saida = _rodar(_arquivos(tmp_path, {}, sem_data=lista))[1]
    assert "e 2 na lista sem data, 3 ao todo" in saida and "eventos a carregar: 2 (1 da lista sem data" in saida and "0 só com o mês, 1 sem data;" in saida


def test_no_banco_simula_e_nao_grava(tmp_path):
    banco = BancoFalso()
    codigo, saida, _ = _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=banco)
    assert codigo == 0 and [p["p_gravar"] for p in banco.pedidos] == [False]
    assert "no banco, sem gravar:\n  2 novos\n  novos em base.csv: linhas 2\n  novos em semdata.txt: linhas 1\n" in saida


def test_gravar_grava_uma_vez_e_confere(tmp_path):
    banco = BancoFalso()
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=banco)
    assert (codigo, erro) == (0, "") and [p["p_gravar"] for p in banco.pedidos] == [True, False]
    assert banco.pedidos[0]["p_eventos"] == banco.pedidos[1]["p_eventos"] and len(banco.pedidos[0]["p_eventos"]) == 2
    assert "no banco, gravado:\n  2 novos\n" in saida and saida.endswith("conferido: a mesma carga de novo não muda nada\n")


def test_a_saida_diz_onde_olhar_e_nunca_o_evento(tmp_path):
    fora = [{"linha": n, "id": i} for n, i in ((1, 7), (2, 8), (3, 11), (4, 5), (5, 6), (6, 9), (8, 10))]
    banco = BancoFalso(novo=[], igual=[], atualizado=[fora[0] | {"ficou": ["fim", "inicio"]}, fora[1] | {"continua": True}], mantido=[fora[2] | {"ficou": ["organizador"], "continua": True}],
                       excluido=fora[3:5], repetido=[fora[5]], fora_do_arquivo=[40, 2, 41, 44, 42])
    banco.troca["novo"] = [{"linha": 7, "id": 12}, fora[6], {"linha": 10, "id": 13}, {"linha": 9, "id": 14}]
    codigo, saida, erro = _rodar(_arquivos(tmp_path, *({"Evento": f"Evento Alfa {n}"} for n in range(9))), "--no-banco", banco=banco)
    assert (codigo, erro) == (0, "") and saida.split("sem gravar:\n")[1] == (
        "  4 novos\n  2 atualizados\n  1 com o valor do banco mantido\n  2 excluídos por uma pessoa, que não voltam: ids 5 a 6\n"
        "  1 que ficariam iguais a outro evento, sem mudança: ids 9\n"
        "  novos em base.csv: linhas 8 a 10\n  novos em semdata.txt: linhas 1\n"
        "  com outro link ou data nova, no evento que já estava, em base.csv: linhas 3 a 4 (ids 8, 11)\n"
        "  o arquivo traz outro valor, e ficou o do banco: id 7, base.csv, linha 2: fim, inicio\n"
        "  o arquivo traz outro valor, e ficou o do banco: id 11, base.csv, linha 4: organizador\n"
        "  5 de cargas anteriores fora do arquivo, sem mudança: ids 2, 40 a 42, 44\n"
        "    se um deles é o mesmo evento de outro, refaça no outro o que alguém corrigiu e exclua o que saiu do arquivo\n"
        "    o que não tem data não se exclui: é ele que recebe a edição seguinte\n")
    assert not re.search(r"Alfa|Vigia|Recife|exemplo\.test", saida + erro)


def test_linha_recusada_pelo_banco_e_falha_e_diz_onde(tmp_path):
    banco = BancoFalso(novo=[{"linha": 1, "id": 1}], recusado=[{"linha": 2, "erro": "eventos_link"}], fora_do_arquivo=[3], gravado=False)
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=banco)
    assert codigo == 1 and "recusado: semdata.txt, linha 1 (eventos_link)" in saida and "nada foi gravado" in erro and len(banco.pedidos) == 1
    assert "fora do arquivo" not in saida  # a linha recusada parece fora do arquivo, e não está
    assert _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=banco)[0] == 1


def test_a_conferencia_ve_a_linha_recusada(tmp_path):
    banco = BancoFalso()

    def recusa_na_segunda(req):
        if banco.pedidos:
            banco.troca = {"igual": [{"linha": 1, "id": 1}], "recusado": [{"linha": 2, "erro": "eventos_link"}]}
        return banco(req)
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=recusa_na_segunda)
    assert codigo == 3 and "ainda teria o que gravar" in erro and "conferido" not in saida


DUAS = [{"linha": 1, "id": 1}, {"linha": 2, "id": 2}]
GRAVOU, NAO_GRAVOU, NAO_SE_SABE = (3, "a carga foi gravada; a falha veio depois"), (1, "nada foi gravado"), (3, "não dá para saber se a carga foi gravada")


@pytest.mark.parametrize("opcao, troca, motivo, fim", [
    ("--gravar", {"novo": DUAS[:1]}, "2 eventos mandados e 1 contados", NAO_SE_SABE),  # perdeu uma linha
    ("--gravar", {"gravado": False}, "não fez o que foi pedido", NAO_GRAVOU),
    ("--no-banco", {"gravado": True}, "não fez o que foi pedido", GRAVOU),
    ("--gravar", {"novo": [], "atualizado": DUAS}, "ainda teria o que gravar", GRAVOU),
    ("--gravar", {"novo": DUAS}, "ainda teria o que gravar", GRAVOU),
    ("--gravar", {"mantido": None}, "fora do formato", NAO_SE_SABE),
    ("--gravar", {"fora_do_arquivo": None}, "fora do formato", NAO_SE_SABE),
    ("--no-banco", {"mantido": None}, "fora do formato", NAO_GRAVOU),
])
def test_resposta_que_nao_bate_e_falha_e_diz_se_gravou(tmp_path, opcao, troca, motivo, fim):
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), opcao, banco=BancoFalso(**troca))
    assert (codigo, erro.splitlines()[1].split(". Confira")[0]) == fim and motivo in erro and "conferido" not in saida


@pytest.mark.parametrize("opcao, antes, status, codigo_api, pedidos, fim", [
    ("--gravar", 0, 500, "57014", 1, NAO_GRAVOU),  # passou do limite de tempo: de novo passaria
    ("--gravar", 0, 500, "55P03", 3, NAO_GRAVOU),  # outra carga ou correção em curso: espera e tenta de novo
    ("--gravar", 0, 503, "PGRST002", 3, NAO_SE_SABE), ("--gravar", 0, 401, "PGRST301", 1, NAO_GRAVOU),
    ("--gravar", 1, 503, "PGRST002", 3, GRAVOU), ("--gravar", 1, 401, "PGRST301", 1, GRAVOU), ("--no-banco", 0, 503, "PGRST002", 3, NAO_GRAVOU),
])
def test_falha_da_api_diz_se_gravou(tmp_path, opcao, antes, status, codigo_api, pedidos, fim):
    banco, falhas = BancoFalso(), []

    def api(req):
        if len(banco.pedidos) < antes:
            return banco(req)
        falhas.append(req)
        return RespostaHttp(status, {}, json.dumps({"code": codigo_api}).encode())
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), opcao, banco=api)
    assert (codigo, erro.splitlines()[1].split(". Confira")[0]) == fim and codigo_api in erro and len(falhas) == pedidos


@pytest.mark.parametrize("respostas, fim", [
    # a primeira pode ter gravado sem conseguir responder: a recusa da segunda não diz que nada foi gravado
    ([504, (500, "57014")], NAO_SE_SABE), ([504, 401], NAO_SE_SABE), ([None, 404], NAO_SE_SABE), ([429, None, (500, "57014")], NAO_SE_SABE),
    ([None, None, None], NAO_SE_SABE), ([429, 504, 429], NAO_SE_SABE), ([504, 429, 429], NAO_SE_SABE),
    # recusado a cada tentativa
    ([429, 401], NAO_GRAVOU), ([429, 429, 429], NAO_GRAVOU), ([429, (500, "57014")], NAO_GRAVOU), ([(500, "55P03"), 429, (500, "55P03")], NAO_GRAVOU),
    # a conexão do banco caiu: pode ter sido depois de gravar
    ([(500, "55P03"), 504, (500, "55P03")], NAO_SE_SABE), ([(503, "08006"), 401], NAO_SE_SABE), ([(500, "57P01"), 401], NAO_SE_SABE),
])
def test_falhas_diferentes_a_cada_tentativa(tmp_path, respostas, fim):
    faltam = list(respostas)

    def api(req):
        falha = faltam.pop(0)
        if falha is None:
            raise FalhaRede("tempo esgotado")
        status, codigo_api = falha if isinstance(falha, tuple) else (falha, "X")
        return RespostaHttp(status, {}, json.dumps({"code": codigo_api}).encode())
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=api)
    assert (codigo, erro.splitlines()[1].split(". Confira")[0]) == fim and not faltam
    faltam = list(respostas)
    assert _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=api)[0] == 1  # simular nunca grava


@pytest.mark.parametrize("primeira, avisa", [(504, True), (None, True), (429, False), ("55P03", False)])
def test_gravou_so_na_segunda_resposta_avisa_que_os_numeros_podem_ser_da_repeticao(tmp_path, primeira, avisa):
    banco, falhou = BancoFalso(), []

    def api(req):
        if falhou:
            return banco(req)
        falhou.append(req)
        if primeira not in (429, "55P03"):
            banco(req)  # gravou, e a resposta se perdeu
        if primeira is None:
            raise FalhaRede("tempo esgotado")
        return RespostaHttp(primeira, {}, b"{}") if primeira != "55P03" else RespostaHttp(500, {}, b'{"code": "55P03"}')
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=api)
    assert (codigo, erro) == (0, "") and ("uma tentativa anterior ficou sem resposta" in saida) is avisa
    assert ("2 iguais" if avisa else "2 novos") in saida and saida.endswith("conferido: a mesma carga de novo não muda nada\n")
    falhou.clear()
    assert "uma tentativa anterior" not in _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=api)[1]  # simular nunca grava


def test_a_recusa_so_e_certa_se_nenhuma_tentativa_do_mesmo_pedido_ficou_sem_resposta():
    respostas = [504, 200, 401, 504, 401]
    api = ClienteApi(URL, CHAVE, lambda req: RespostaHttp(respostas.pop(0), {}, b"{}"), lambda s: None)
    api.executar("f", {}, "x")
    with pytest.raises(PedidoRecusado):  # a tentativa perdida era do pedido anterior
        api.executar("f", {}, "x")
    with pytest.raises(ErroApi) as falha:
        api.executar("f", {}, "x")
    assert type(falha.value) is ErroApi and not respostas


def test_erro_da_api_sai_so_com_o_codigo(tmp_path):
    corpo = json.dumps({"code": "PGRST106", "message": "Evento Alfa", "details": "Evento Alfa"}).encode()
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=lambda req: RespostaHttp(406, {}, corpo))
    assert (codigo, erro) == (1, "erro: gravar a carga: HTTP 406 PGRST106\nnada foi gravado\n")
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=lambda req: RespostaHttp(200, {}, b"<html>"))
    assert (codigo, erro) == (1, "erro: simular a carga: resposta que não é JSON\nnada foi gravado\n")


def test_sem_ambiente_ou_com_as_duas_opcoes_nao_abre_conexao(tmp_path):
    arquivos = _arquivos(tmp_path, {})
    assert _rodar(arquivos, "--gravar", ambiente={})[0] == 7
    assert _rodar(arquivos, "--gravar", "--no-banco")[0] == 2
