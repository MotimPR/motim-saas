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
from motim_crawler.eventos import carga
from motim_crawler.eventos.__main__ import main
from motim_crawler.http import RespostaHttp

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
        corpo = json.loads(req.corpo.decode("utf-8"))
        assert set(corpo) == {"p_eventos", "p_gravar"}
        self.pedidos.append(corpo)
        ids = list(range(1, len(corpo["p_eventos"]) + 1))
        saida = {r: [] for r in ("novo", "atualizado", "igual", "mantido", "excluido", "repetido", "recusado")}
        saida |= {"novo": ids[self.gravados:], "igual": ids[:self.gravados], "gravado": corpo["p_gravar"], **self.troca}
        if saida["gravado"] and "novo" not in self.troca:
            self.gravados = len(ids)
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
        "Organizador": "Entidade A", "Chamada de palestrantes": "https://alfa.exemplo.test/palestre", "Chamada até": "2027-01-15",
        "Nº de fontes": "2", "Fontes": "Fonte A, Fonte B", "Observação": "Nota"}))
    assert leitura.eventos == [
        {"nome": "Evento Alfa", "inicio": "2027-04-10", "fim": "2027-04-12", "cidade": "Recife", "uf": "PE", "local": "Pavilhão A",
         "modalidade": "presencial", "segmento": "Saúde", "outros_segmentos": ["IA e dados", "RH e liderança"], "formato": "Outro",
         "perfil": "academico", "organizador": "Entidade A", "link": "https://alfa.exemplo.test/", "data_origem": "site oficial",
         "fontes": ["Fonte A", "Fonte B"], "observacao": "Nota", "porta": "candidatura", "porta_link": "https://alfa.exemplo.test/palestre",
         "prazo": "2027-01-15"},
        {"nome": "Evento Vigia", "link": "https://vigia.exemplo.test/", "fontes": ["Lista sem data de 2027"],
         "observacao": "Última edição conhecida: 3 e 4/05/2026, Centro A, Recife. Sem data de 2027 achada"}]
    assert leitura.origens == ["base.csv, linha 2", "semdata.txt, linha 1"]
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


@pytest.mark.parametrize("texto", ["Moda", "Saúde, Moda", "Saúde Educação", "Saúdes", "imóveis e arquitetura"])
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


@pytest.mark.parametrize("troca, motivo", [
    ({"Evento": ""}, "Evento vazio"), ({"Link": ""}, "Link vazio"), ({"Link": "ftp://x.test"}, "Link vazio"), ({"Link": "https://x.test/a b"}, "Link vazio"),
    ({"Chamada de palestrantes": "por e-mail"}, "Chamada de palestrantes vazio"), ({"Início": "10/04/2027"}, "data de inicio"),
    ({"Fim": "12/04/2027"}, "data de fim"), ({"Chamada até": "janeiro"}, "data de prazo"), ({"Perfil": "Social"}, "Perfil fora"),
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
    base, lista = _arquivos(tmp_path, {}, sem_data="Evento Vigia|3/05/2026|Sem data|vigia\n")
    assert _rodar((base, lista))[2] == "erro: semdata.txt, linha 1: link vazio ou fora do formato http(s)://\n"
    base.write_text(base.read_text(encoding="utf-8") + "Evento Solto;2027-01-01\n", encoding="utf-8")
    assert _rodar((base, lista))[2] == "erro: base.csv, linha 3: número de colunas errado\n"
    base.write_bytes("Evento;Início\nCafé".encode("latin-1"))
    assert _rodar((base, lista))[2] == "erro: arquivo ilegível (UnicodeDecodeError)\n"
    assert _rodar((tmp_path / "nada.csv", lista))[2] == "erro: arquivo não encontrado: nada.csv\n"


# --- linha de comando -----------------------------------------------------------------------------------------------

def test_por_padrao_simula_sem_conexao_e_conta_tudo(tmp_path):
    arquivos = _arquivos(tmp_path, {}, {"Evento": "Evento Beta", "Início": "", "Fim": "", "Link": "#https://beta.exemplo.test/"})
    codigo, saida, erro = _rodar(arquivos, ambiente={})
    assert (codigo, erro) == (0, "")
    assert "lido: 2 linhas na base e 1 na lista sem data, 3 ao todo" in saida and "eventos a carregar: 3 (0 " in saida
    assert "1 com dia, 1 só com o mês, 1 sem data" in saida and "1 links sem o #" in saida and "nada foi gravado" in saida


def test_no_banco_simula_e_nao_grava(tmp_path):
    banco = BancoFalso()
    codigo, saida, _ = _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=banco)
    assert codigo == 0 and [p["p_gravar"] for p in banco.pedidos] == [False]
    assert "no banco, sem gravar:\n  2 novos\n" in saida


def test_gravar_grava_uma_vez_e_confere(tmp_path):
    banco = BancoFalso()
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=banco)
    assert (codigo, erro) == (0, "") and [p["p_gravar"] for p in banco.pedidos] == [True, False]
    assert banco.pedidos[0]["p_eventos"] == banco.pedidos[1]["p_eventos"] and len(banco.pedidos[0]["p_eventos"]) == 2
    assert "no banco, gravado:\n  2 novos\nconferido: a mesma carga de novo não muda nada\n" in saida


def test_a_saida_traz_ids_e_nunca_o_evento(tmp_path):
    banco = BancoFalso(novo=[], igual=[], mantido=[7], excluido=[9])
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=banco)
    assert codigo == 0 and "1 com valor do banco mantido (alguém mudou depois da carga): ids 7" in saida and "excluídos por uma pessoa, que não voltam: ids 9" in saida
    assert not re.search(r"Alfa|Vigia|Recife|exemplo\.test", saida + erro)


def test_linha_recusada_pelo_banco_e_falha_e_diz_onde(tmp_path):
    banco = BancoFalso(novo=[1], recusado=[{"linha": 2, "erro": "eventos_link"}], gravado=False)
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=banco)
    assert codigo == 1 and "recusado: semdata.txt, linha 1 (eventos_link)" in saida and "nada foi gravado" in erro and len(banco.pedidos) == 1


@pytest.mark.parametrize("opcao, troca, motivo", [
    ("--gravar", {"novo": [1]}, "2 eventos mandados e 1 contados"),  # perdeu uma linha
    ("--gravar", {"gravado": False}, "não fez o que foi pedido"),
    ("--no-banco", {"gravado": True}, "não fez o que foi pedido"),
    ("--gravar", {"novo": [], "atualizado": [1, 2]}, "ainda teria o que gravar"),
    ("--gravar", {"mantido": None}, "fora do formato"),
])
def test_resposta_que_nao_bate_e_falha(tmp_path, opcao, troca, motivo):
    codigo, saida, erro = _rodar(_arquivos(tmp_path, {}), opcao, banco=BancoFalso(**troca))
    assert codigo == 1 and motivo in erro and "conferido" not in saida


def test_erro_da_api_sai_so_com_o_codigo(tmp_path):
    corpo = json.dumps({"code": "PGRST106", "message": "Evento Alfa", "details": "Evento Alfa"}).encode()
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), "--gravar", banco=lambda req: RespostaHttp(406, {}, corpo))
    assert (codigo, erro) == (1, "erro: gravar a carga: HTTP 406 PGRST106\n")
    codigo, _, erro = _rodar(_arquivos(tmp_path, {}), "--no-banco", banco=lambda req: RespostaHttp(200, {}, b"<html>"))
    assert (codigo, erro) == (1, "erro: simular a carga: resposta que não é JSON\n")


def test_sem_ambiente_ou_com_as_duas_opcoes_nao_abre_conexao(tmp_path):
    arquivos = _arquivos(tmp_path, {})
    assert _rodar(arquivos, "--gravar", ambiente={})[0] == 7
    assert _rodar(arquivos, "--gravar", "--no-banco")[0] == 2
