"""Carga das planilhas de resultados de um cliente (MOT-480), contra o PostgREST falso. Sem rede e sem dado real:
veículos, títulos e links são sintéticos, em domínios ``.test``."""

from __future__ import annotations

import csv
import io
from pathlib import Path

import pytest

from clipping_falso import AMBIENTE, CHAVE, PostgrestFalso
from motim_crawler.clipping import carga_planilha as cp
from motim_crawler.clipping.__main__ import main
from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.carga import ErroCarga

CABECALHO_A = ["linha", "Dia", "Mês", "Veículo", "Mídia", "Tier", "Título/link", "Alcance", "Mensagem de valor",
               "Conteúdo", "Backlink", "link"]
CABECALHO_B = ["linha", "Data", "Mês", "Veículo", "Mídia", "Tier", "Título", "Alcance", "Conteúdo", "Backlink", "link"]

LINHAS_A = [  # o formato de um ano: tier "1", mensagem de valor
    ["2", "15", "01.janeiro", "Veículo Um ", "site", "3", "Matéria A", "6.500", "não", "matéria", "sim",
     "https://www.veiculo-um.test/a/?utm_source=x"],
    ["3", "20", "02.fevereiro", "Veículo Dois", "site", "1", "Matéria B", "25.000.000", "uma mensagem",
     "entrevista", "não", "https://veiculo-dois.test/b"],
    ["4", "3", "03.março", "Veículo Um", "rede social", "2", "Post C", "", "", "artigo", "",
     "https://www.instagram.com/p/sintetico/"],
    ["5", "4", "03.março", "Veículo Três", "site", "3", "Drive D", "100", "não", "nota", "não",
     "https://drive.google.com/file/d/sintetico/view"],
    ["6", "5", "03.março", "Veículo Um", "site", "3", "Repetida", "100", "não", "matéria", "não",
     "https://veiculo-um.test/a"],
    ["7", "", "", "", "", "", "", "0", "", "", "", ""],
]
LINHAS_B = [  # o formato do outro: "Tier 2", sem mensagem de valor, conteúdo "orgânico"
    ["2", "6", "01.janeiro", "VEÍCULO DOIS", "Site", "Tier 2", "Matéria E", "10.000", "Orgânico", "Sim",
     "https://veiculo-dois.test/e"],
    ["3", "7", "01.janeiro", "Veículo Quatro", "Site", "Tier 9", "Matéria F", "mil", "Matéria", "talvez",
     "https://veiculo-quatro.test/f"],
    ["4", "8", "01.janeiro", "Veículo Quatro", "Site", "Tier 1", "Encurtada", "1", "Matéria", "Não",
     "https://bit.ly/sintetico"],
    ["5", "", "01.janeiro", "Veículo Quatro", "Site", "Tier 1", "Sem dia", "1", "Matéria", "Não",
     "https://veiculo-quatro.test/g"],
    ["6", "31", "02.fevereiro", "Veículo Quatro", "Site", "Tier 1", "Dia inválido", "1", "Matéria", "Não",
     "https://veiculo-quatro.test/h"],
    ["7", "9", "01.janeiro", "Veículo Quatro", "Site", "Tier 1", "Podcast", "1", "Release", "Não",
     "https://veiculo-quatro.test/i"],
    ["8", "9", "01.janeiro", "Veículo Quatro", "Site", "Tier 1", "Sem link", "1", "Matéria", "Não", ""],
    ["9", "9", "01.janeiro", "Veículo Quatro", "Site", "Tier 1", "Ftp", "1", "Matéria", "Não", "ftp://x.test/a"],
    ["10", "9", "01.janeiro", "Veículo Um", "Site", "Tier 1", "Já do outro ano", "1", "Matéria", "Não",
     "https://veiculo-dois.test/b/"],
]


def _csv(caminho: Path, cabecalho: list[str], linhas: list[list[str]]) -> Path:
    with caminho.open("w", encoding="utf-8", newline="") as arquivo:
        escritor = csv.writer(arquivo)
        escritor.writerow(cabecalho)
        escritor.writerows(linhas)
    return caminho


@pytest.fixture
def planilhas(tmp_path: Path) -> list[tuple[int, Path]]:
    return [(2025, _csv(tmp_path / "a.csv", CABECALHO_A, LINHAS_A)),
            (2026, _csv(tmp_path / "b.csv", CABECALHO_B, LINHAS_B))]


def _api(falso: PostgrestFalso) -> ClienteApi:
    return ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)


# --- leitura e classificação -----------------------------------------------------------------------------------------

def test_classifica_linhas_e_motivos(planilhas):
    leitura = cp.ler_planilhas(planilhas)
    assert dict(leitura.lidas) == {2025: 6, 2026: 9}
    assert [(m.ano, m.numero) for m in leitura.materias] == [(2025, "2"), (2025, "3"), (2025, "4"), (2026, "2"),
                                                             (2026, "3")]
    assert [(f.ano, f.numero, f.motivo) for f in leitura.fora] == [
        (2025, "5", "drive"), (2025, "6", "repetida"), (2025, "7", "sem_veiculo"),
        (2026, "4", "encurtador"), (2026, "5", "sem_data"), (2026, "6", "sem_data"),
        (2026, "7", "conteudo_desconhecido"), (2026, "8", "sem_link"), (2026, "9", "link_nao_http"),
        (2026, "10", "repetida")]
    # lidas = matérias + fora, por ano
    for ano in (2025, 2026):
        assert leitura.lidas[ano] == (sum(m.ano == ano for m in leitura.materias)
                                      + sum(f.ano == ano for f in leitura.fora))


def test_campos_da_materia(planilhas):
    a, b, post, e, f = cp.ler_planilhas(planilhas).materias
    assert a.veiculo == "Veículo Um" and a.url_canonica == "https://veiculo-um.test/a"
    assert a.url_original == "https://www.veiculo-um.test/a/?utm_source=x"
    assert (a.publicado_em, a.tipo_conteudo, a.midia, a.tier, a.alcance, a.backlink, a.territorio) == (
        "2025-01-15", "materia", "site", 3, 6500, True, None)
    assert (b.tier, b.alcance, b.backlink, b.territorio) == (1, 25_000_000, False, "uma mensagem")
    # entrevista grava "materia" no banco, mas o rótulo original fica guardado (MOT-417, 18/12)
    assert (b.tipo_conteudo, b.conteudo_original) == ("materia", "entrevista")
    assert (a.conteudo_original, post.conteudo_original, e.conteudo_original) == ("materia", "artigo", "organico")
    assert post.tipo_conteudo == "post_do_veiculo" and post.alcance is None and post.backlink is None
    # a mídia entra como está na planilha, só sem os espaços das pontas, como o app grava
    assert (e.tipo_conteudo, e.tier, e.midia, e.publicado_em) == ("materia", 2, "Site", "2026-01-06")
    # valor ilegível fica nulo e conta como aviso
    assert (f.tier, f.alcance, f.backlink) == (None, None, None)
    # sem tier na planilha, fica nulo: a carga não deduz
    assert post.tier == 2 and cp.tier_de("") is None and cp.tier_de("Tier 4") == "ilegivel"
    linha = a.linha("cliente-x", 7)
    assert linha["alcance_fonte"] == "planilha de resultados 2025" and linha["origem"] == "planilha de resultados 2025"
    assert post.linha("cliente-x", 7)["alcance_fonte"] is None
    assert set(linha) == set(cp.COLUNAS_DA_CARGA)


def test_avisos_e_relatorio_com_lista_do_drive(planilhas, tmp_path):
    leitura = cp.ler_planilhas(planilhas)
    assert dict(leitura.avisos) == {"tier": 1, "alcance": 1, "backlink": 1}
    saida = io.StringIO()
    cp.relatar_leitura(leitura, saida)
    texto = saida.getvalue()
    assert "2025: 6 linhas lidas; 3 viram matéria (1 post do veículo); fora: 3" in texto
    assert "2026 linha 4 (link de encurtador): https://bit.ly/sintetico" in texto
    assert "2025 linha 5 (link do Drive ou de pasta compartilhada): https://drive.google.com/file/d/sintetico" in texto
    fora = tmp_path / "fora.csv"
    cp.gravar_fora(leitura, fora)
    assert len(list(csv.DictReader(fora.open(encoding="utf-8")))) == len(leitura.fora)
    assert "2025: conteúdo na planilha, das que entram: artigo 1, entrevista 1, materia 1" in texto
    rotulos = tmp_path / "rotulos.csv"
    cp.gravar_rotulos(leitura, rotulos)
    lidos = list(csv.DictReader(rotulos.open(encoding="utf-8")))
    assert [(r["ano"], r["linha"], r["conteudo"]) for r in lidos] == [
        ("2025", "2", "materia"), ("2025", "3", "entrevista"), ("2025", "4", "artigo"), ("2026", "2", "organico"),
        ("2026", "3", "materia")]


@pytest.mark.parametrize("texto, mes", [("01.janeiro", 1), ("Março", 3), ("12", 12), ("dezembro ", 12), ("", None),
                                        ("13", None), ("xyz", None)])
def test_mes_de(texto, mes):
    assert cp.mes_de(texto) == mes


def test_coluna_obrigatoria_faltando(tmp_path):
    arquivo = _csv(tmp_path / "x.csv", ["Dia", "Mês", "Veículo", "Título"], [])
    with pytest.raises(ErroCarga, match="conteudo, link"):
        cp.ler_csv(arquivo, 2025)
    with pytest.raises(ErroCarga, match="não encontrada"):
        cp.ler_csv(tmp_path / "nao-existe.csv", 2025)


# --- gravação --------------------------------------------------------------------------------------------------------

def test_carga_cria_cliente_veiculo_por_caixa_e_so_insere_o_novo(planilhas):
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 900, "marca": "motim", "nome": "MOTIM"})
    falso.tabelas["veiculos"].append({"id": 500, "nome": "veículo dois"})  # já existe, em outra caixa
    materias = cp.ler_planilhas(planilhas).materias
    resultado = cp.carregar(_api(falso), materias, "cliente-x", "Cliente X")
    assert resultado.cliente_novo and resultado.inseridas == 5 and resultado.ja_no_banco == 0
    assert {c["marca"]: c["nome"] for c in falso.tabelas["clientes"]} == {"motim": "MOTIM", "cliente-x": "Cliente X"}
    # Veículo Dois e VEÍCULO DOIS caem no 500; Veículo Um e Veículo Quatro são novos, sem espaço nas pontas
    assert sorted(v["nome"] for v in falso.tabelas["veiculos"]) == ["Veículo Quatro", "Veículo Um", "veículo dois"]
    assert resultado.veiculos_novos == 2
    por_url = {m["url_canonica"]: m for m in falso.tabelas["materias"]}
    assert por_url["https://veiculo-dois.test/b"]["veiculo_id"] == 500
    assert por_url["https://veiculo-dois.test/e"]["veiculo_id"] == 500
    assert all(m["marca"] == "cliente-x" for m in falso.tabelas["materias"])

    # segunda carga: nada gravado, tudo já no banco
    posts = len([p for p in falso.pedidos if p[0] == "POST"])
    de_novo = cp.carregar(_api(falso), materias, "cliente-x", "")
    assert (de_novo.cliente_novo, de_novo.inseridas, de_novo.ja_no_banco, de_novo.veiculos_novos) == (False, 0, 5, 0)
    assert len([p for p in falso.pedidos if p[0] == "POST"]) == posts


def test_nao_sobrescreve_correcao_do_app_nem_excluida(planilhas):
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "cliente-x", "nome": "Cliente X"})
    falso.tabelas["veiculos"].append({"id": 1002, "nome": "Outro nome"})
    corrigida = {"id": 1003, "marca": "cliente-x", "veiculo_id": 1002, "url_original": "https://veiculo-um.test/a",
                 "url_canonica": "https://veiculo-um.test/a", "titulo": "Título corrigido pelo app",
                 "publicado_em": "2025-01-16", "tipo_conteudo": "materia", "origem": "app",
                 "criado_por": None, "atualizado_por": "00000000-0000-0000-0000-000000000001"}
    excluida = {"id": 1004, "marca": "cliente-x", "veiculo_id": 1002, "url_original": "https://veiculo-dois.test/b",
                "url_canonica": "https://veiculo-dois.test/b", "titulo": "B", "publicado_em": "2025-02-20",
                "tipo_conteudo": "materia", "origem": "planilha de resultados 2025",
                "excluida_em": "2026-12-18T00:00:00Z", "motivo_exclusao": "teste"}
    falso.tabelas["materias"] += [dict(corrigida), dict(excluida)]
    resultado = cp.carregar(_api(falso), cp.ler_planilhas(planilhas).materias, "cliente-x", "")
    assert (resultado.inseridas, resultado.ja_no_banco, resultado.ja_no_banco_pelo_app,
            resultado.ja_no_banco_excluidas) == (3, 2, 1, 1)
    por_id = {m["id"]: m for m in falso.tabelas["materias"]}
    assert por_id[1003] == corrigida and por_id[1004] == excluida
    # o insert nunca pede para atualizar
    assert all("merge" not in str(p) for p in falso.pedidos)


def test_cliente_novo_pede_nome(planilhas):
    with pytest.raises(ErroCarga, match="--nome"):
        cp.carregar(_api(PostgrestFalso()), cp.ler_planilhas(planilhas).materias, "cliente-x", "  ")


def test_conferencia_falha_quando_o_banco_nao_grava(planilhas):
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1, "marca": "cliente-x", "nome": "Cliente X"})
    falso.ignorar_gravacao.add("materias")
    with pytest.raises(ErroApi, match="5 matérias faltando"):
        cp.carregar(_api(falso), cp.ler_planilhas(planilhas).materias, "cliente-x", "")


def test_lancada_por_outro_no_meio_da_carga_fica(planilhas, monkeypatch):
    """Alguém lança pelo app o mesmo link entre a leitura e a gravação: o ignore-duplicates deixa a linha dele, e a
    conferência conta como já no banco, sem falhar."""
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1, "marca": "cliente-x", "nome": "Cliente X"})
    original = falso._post

    def post_com_corrida(tabela, consulta, corpo, prefer):
        if tabela == "materias" and not falso.tabelas["materias"]:
            falso.tabelas["materias"].append({"id": 99, "marca": "cliente-x", "veiculo_id": 1,
                                              "url_canonica": "https://veiculo-dois.test/e", "origem": "app",
                                              "titulo": "do app"})
        return original(tabela, consulta, corpo, prefer)

    monkeypatch.setattr(falso, "_post", post_com_corrida)
    resultado = cp.carregar(_api(falso), cp.ler_planilhas(planilhas).materias, "cliente-x", "")
    assert (resultado.inseridas, resultado.ja_no_banco) == (4, 1)
    assert next(m for m in falso.tabelas["materias"] if m["id"] == 99)["titulo"] == "do app"


# --- linha de comando ------------------------------------------------------------------------------------------------

def test_cli_simulacao_nao_abre_conexao(planilhas, tmp_path):
    saida, erro = io.StringIO(), io.StringIO()

    def sem_rede(req):
        raise AssertionError("a simulação não pode abrir conexão")

    args = ["carregar-planilha", "--marca", "cliente-x", "--planilha", f"2025={planilhas[0][1]}",
            "--planilha", f"2026={planilhas[1][1]}", "--fora", str(tmp_path / "fora.csv"),
            "--rotulos", str(tmp_path / "rotulos.csv")]
    assert main(args, transporte=sem_rede, ambiente={}, saida=saida, erro=erro) == 0
    assert "simulação: nada foi gravado" in saida.getvalue()
    assert (tmp_path / "fora.csv").is_file() and (tmp_path / "rotulos.csv").is_file()


def test_cli_grava(planilhas):
    falso, saida, erro = PostgrestFalso(), io.StringIO(), io.StringIO()
    args = ["carregar-planilha", "--marca", "cliente-x", "--nome", "Cliente X", "--planilha",
            f"2025={planilhas[0][1]}", "--planilha", f"2026={planilhas[1][1]}", "--gravar"]
    assert main(args, transporte=falso, ambiente=AMBIENTE, saida=saida, erro=erro, dormir=lambda s: None) == 0
    assert "5 inseridas, 0 já no banco" in saida.getvalue() and "cliente criado" in saida.getvalue()


@pytest.mark.parametrize("planilha", ["2025", "abc=x.csv", "1800=x.csv", "2025="])
def test_cli_planilha_fora_do_formato(planilha):
    erro = io.StringIO()
    assert main(["carregar-planilha", "--marca", "cliente-x", "--planilha", planilha], ambiente={},
                saida=io.StringIO(), erro=erro) == 2
    assert "erro:" in erro.getvalue()


def test_cli_sem_ambiente(planilhas):
    erro = io.StringIO()
    args = ["carregar-planilha", "--marca", "cliente-x", "--planilha", f"2025={planilhas[0][1]}", "--gravar"]
    assert main(args, ambiente={}, saida=io.StringIO(), erro=erro) == 7


def test_mesmo_veiculo_em_caixas_diferentes_vira_um_so(tmp_path):
    """Com o índice único em lower(nome) (MOT-490), mandar o mesmo nome em outra caixa daria 23505: a carga casa por
    lower(nome) com o banco e entre as linhas, e manda cada veículo novo uma vez."""
    linhas = [["2", "1", "01.janeiro", "Veículo Cinco", "site", "1", "X", "1", "não", "matéria", "não",
               "https://cinco.test/x"],
              ["3", "2", "01.janeiro", "VEÍCULO CINCO", "site", "1", "Y", "1", "não", "matéria", "não",
               "https://cinco.test/y"],
              ["4", "3", "01.janeiro", "veículo seis", "site", "1", "Z", "1", "não", "matéria", "não",
               "https://seis.test/z"]]
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "cliente-x", "nome": "Cliente X"})
    falso.tabelas["veiculos"].append({"id": 1002, "nome": "Veículo Seis"})
    materias = cp.ler_planilhas([(2025, _csv(tmp_path / "c.csv", CABECALHO_A, linhas))]).materias
    resultado = cp.carregar(_api(falso), materias, "cliente-x", "")
    assert (resultado.veiculos_novos, resultado.inseridas) == (1, 3)
    assert sorted(v["nome"] for v in falso.tabelas["veiculos"]) == ["Veículo Cinco", "Veículo Seis"]
    ids = {m["url_canonica"]: m["veiculo_id"] for m in falso.tabelas["materias"]}
    assert ids["https://cinco.test/x"] == ids["https://cinco.test/y"] and ids["https://seis.test/z"] == 1002


# --- reentrega da 1ª rodada (revisão N3 de 18/12) --------------------------------------------------------------------

def _uma(url: str, veiculo: str = "Veículo Sete", titulo: str = "T", alcance: str = "1") -> list[str]:
    return ["2", "1", "01.janeiro", veiculo, "site", "1", titulo, alcance, "não", "matéria", "não", url]


def test_esquema_em_maiuscula_grava_em_minuscula_e_passa_no_check(tmp_path):
    """O check materias_url_original do banco diferencia a caixa: HTTPS:// gravado cru daria 23514 no meio da carga."""
    linhas = [_uma("HTTPS://veiculo.test/a"), _uma("Http://Veiculo.test/b"), _uma("https:// espaco.test/c"),
              _uma("HTTPS:/sem-barra.test/d")]
    linhas = [[str(i), *ln[1:]] for i, ln in enumerate(linhas, 2)]
    leitura = cp.ler_planilhas([(2025, _csv(tmp_path / "u.csv", CABECALHO_A, linhas))])
    assert [m.url_original for m in leitura.materias] == ["https://veiculo.test/a", "http://Veiculo.test/b"]
    assert [(f.numero, f.motivo) for f in leitura.fora] == [("4", "link_nao_http"), ("5", "link_nao_http")]
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "cliente-x", "nome": "Cliente X"})
    assert cp.carregar(_api(falso), leitura.materias, "cliente-x", "").inseridas == 2


def test_falso_recusa_url_original_fora_do_check():
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "cliente-x", "nome": "Cliente X"})
    with pytest.raises(ErroApi):
        _api(falso).inserir("materias", [{"marca": "cliente-x", "url_canonica": "x", "url_original": "HTTPS://a.test"}],
                            "marca,url_canonica", "gravar matérias")
    assert falso.tabelas["materias"] == []


def test_recusa_antes_da_saas_clipping_3_sem_gravar_nada(planilhas):
    """Dois veículos que só diferem na caixa = a migração do MOT-490 não foi aplicada: a carga recusa antes de
    qualquer escrita (rodar antes faria a conferência da migração abortar)."""
    falso = PostgrestFalso()
    falso.tabelas["veiculos"] += [{"id": 1002, "nome": "Veículo Dois"}, {"id": 1003, "nome": "VEÍCULO DOIS"}]
    with pytest.raises(ErroCarga, match="saas_clipping_3"):
        cp.carregar(_api(falso), cp.ler_planilhas(planilhas).materias, "cliente-x", "Cliente X")
    assert falso.posts("clientes") == falso.posts("veiculos") == falso.posts("materias") == 0


def test_cli_recusa_antes_da_saas_clipping_3(planilhas):
    falso, erro = PostgrestFalso(), io.StringIO()
    falso.tabelas["veiculos"] += [{"id": 1002, "nome": "Um"}, {"id": 1003, "nome": "um"}]
    args = ["carregar-planilha", "--marca", "cliente-x", "--nome", "Cliente X", "--planilha",
            f"2025={planilhas[0][1]}", "--gravar"]
    assert main(args, transporte=falso, ambiente=AMBIENTE, saida=io.StringIO(), erro=erro,
                dormir=lambda s: None) == 2
    assert "saas_clipping_3" in erro.getvalue() and not any(p[0] == "POST" for p in falso.pedidos)


@pytest.mark.parametrize("texto, valor", [("6.500", 6500), ("25.000.000", 25_000_000), ("12 000", 12000), ("7", 7),
                                          ("", None), ("-", None), ("1.5", "ilegivel"), ("12345.0", "ilegivel"),
                                          ("1.50", "ilegivel"), ("\u00b2", "ilegivel"), ("9" * 20, "ilegivel"),
                                          ("mil", "ilegivel"), (str(2**63 - 1), 2**63 - 1)])
def test_alcance_de(texto, valor):
    assert cp.alcance_de(texto) == valor


def test_csv_fora_de_utf8_da_erro_claro(tmp_path):
    arquivo = tmp_path / "cp1252.csv"
    arquivo.write_bytes(",".join(CABECALHO_A).encode("cp1252") + b"\r\n")
    with pytest.raises(ErroCarga, match="UTF-8"):
        cp.ler_csv(arquivo, 2025)


def test_caractere_nulo_sai_do_texto(tmp_path):
    leitura = cp.ler_planilhas([(2025, _csv(tmp_path / "n.csv", CABECALHO_A,
                                            [_uma("https://n.test/a", veiculo="Vei\x00culo", titulo="Tí\x00tulo")]))])
    (m,) = leitura.materias
    assert (m.veiculo, m.titulo) == ("Veiculo", "Título")


def test_espacos_de_dentro_do_veiculo_ficam_para_casar_com_o_banco(tmp_path):
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "cliente-x", "nome": "Cliente X"})
    falso.tabelas["veiculos"].append({"id": 1002, "nome": "Folha  SP"})
    materias = cp.ler_planilhas([(2025, _csv(tmp_path / "e.csv", CABECALHO_A,
                                             [_uma("https://f.test/a", veiculo=" folha  sp ")]))]).materias
    resultado = cp.carregar(_api(falso), materias, "cliente-x", "")
    assert resultado.veiculos_novos == 0 and falso.tabelas["materias"][0]["veiculo_id"] == 1002


def test_nome_de_cliente_repetido_para_sem_gravar_materia(planilhas):
    falso = PostgrestFalso()
    falso.tabelas["clientes"].append({"id": 1001, "marca": "outro", "nome": "Cliente X"})
    with pytest.raises(ErroApi):
        cp.carregar(_api(falso), cp.ler_planilhas(planilhas).materias, "cliente-x", "Cliente X")
    assert falso.posts("materias") == 0 and len(falso.tabelas["clientes"]) == 1
