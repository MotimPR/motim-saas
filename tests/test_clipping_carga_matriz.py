"""Carga da matriz de veículos (MOT-517), contra o PostgREST falso. Sem rede e sem dado real: os veículos são
inventados."""

from __future__ import annotations

import hashlib
import io
from pathlib import Path

import pytest

from clipping_falso import AMBIENTE, CHAVE, URL, PostgrestFalso
from motim_crawler.clipping import carga_matriz as cm
from motim_crawler.clipping.__main__ import main
from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.carga import ErroCarga

CABECALHO = "veiculo,tier,subtipo,situacao"
LINHAS = ["Gazeta Inventada,1,,existente", "Portal Fictício,2,especializado,novo", "Folha de Mentira (XX),2,regional_premium,novo",
          "blog imaginário,3,,existente"]


def _arquivo(tmp_path: Path, linhas: list[str], cabecalho: str = CABECALHO) -> Path:
    caminho = tmp_path / "matriz.csv"
    caminho.write_text("\n".join([cabecalho, *linhas]) + "\n", encoding="utf-8")
    return caminho


def _banco(*nomes: str) -> PostgrestFalso:
    falso = PostgrestFalso()
    for i, nome in enumerate(nomes, 1):
        falso.tabelas["veiculos"].append({"id": i, "nome": nome, "tier_padrao": None, "subtipo_tier2": None})
    falso._id = len(nomes)
    return falso


def _cliente(falso: PostgrestFalso) -> ClienteApi:
    return ClienteApi(URL, CHAVE, falso, lambda s: None)


def _tiers(falso: PostgrestFalso) -> dict[str, tuple]:
    return {v["nome"]: (v["tier_padrao"], v["subtipo_tier2"]) for v in falso.tabelas["veiculos"]}


@pytest.fixture
def matriz(tmp_path) -> Path:
    return _arquivo(tmp_path, LINHAS)


@pytest.fixture
def falso() -> PostgrestFalso:
    return _banco("Gazeta Inventada", "Blog Imaginário", "Fora da Matriz")


def test_cria_preenche_e_nao_toca_o_resto(matriz, falso):
    plano = cm.carregar(_cliente(falso), cm.ler_matriz(matriz))
    assert _tiers(falso) == {"Gazeta Inventada": (1, None), "Blog Imaginário": (3, None), "Fora da Matriz": (None, None),
                             "Portal Fictício": (2, "especializado"), "Folha de Mentira (XX)": (2, "regional_premium")}
    assert (len(plano.criar), len(plano.preencher), plano.iguais) == (2, 2, 0)
    assert [v.nome for v in plano.sem_tier] == ["Fora da Matriz"]


def test_segunda_carga_nao_manda_nada(matriz, falso):
    cm.carregar(_cliente(falso), cm.ler_matriz(matriz))
    posts = falso.posts("veiculos")
    plano = cm.carregar(_cliente(falso), cm.ler_matriz(matriz))
    assert falso.posts("veiculos") == posts
    assert (plano.criar, plano.preencher, plano.iguais) == ((), (), 4)


def test_carga_que_caiu_no_meio_se_completa(tmp_path, monkeypatch):
    monkeypatch.setattr("motim_crawler.clipping.carga.POR_PEDIDO", 2)
    falso = _banco()
    arquivo = _arquivo(tmp_path, [f"Inventado {n},1,,novo" for n in range(5)])
    cliente, inserir, chamadas = _cliente(falso), ClienteApi.inserir, []

    def cai_no_segundo(self, *args, **kwargs):
        chamadas.append(1)
        if len(chamadas) == 2:
            raise ErroApi("queda")
        return inserir(self, *args, **kwargs)

    monkeypatch.setattr(ClienteApi, "inserir", cai_no_segundo)
    with pytest.raises(ErroApi, match="queda"):
        cm.carregar(cliente, cm.ler_matriz(arquivo))
    assert set(_tiers(falso).values()) == {(1, None)} and len(_tiers(falso)) == 2
    plano = cm.carregar(cliente, cm.ler_matriz(arquivo))
    assert (len(plano.criar), plano.iguais, len(_tiers(falso))) == (3, 2, 5)


@pytest.mark.parametrize("linha, banco, trecho", [
    ("Gazeta Inventda,1,,existente", ["Gazeta Inventada"], "existente que não estão no banco (linhas 2)"),
    ("Gazeta-Inventada,1,,novo", ["Gazeta Inventada"], "grafia parecida no banco ou no arquivo (linhas 2)"),
    ("Agencia & Cia,1,,novo", ["Agência e Cia"], "grafia parecida"),
])
def test_para_antes_de_gravar_quando_a_grafia_nao_combina(tmp_path, linha, banco, trecho):
    falso = _banco(*banco)
    arquivo = _arquivo(tmp_path, [linha, "Outro Inventado,1,,novo"])
    with pytest.raises(ErroCarga) as erro:
        cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))
    assert trecho in str(erro.value) and "nada foi gravado" in str(erro.value)
    assert falso.posts("veiculos") == 0


def test_dois_novos_parecidos_no_arquivo_param(tmp_path):
    falso = _banco()
    arquivo = _arquivo(tmp_path, ["Rádio Mentira,1,,novo", "Radio Mentira,1,,novo"])
    with pytest.raises(ErroCarga, match=r"linhas 2, 3"):
        cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))
    assert falso.posts("veiculos") == 0


def test_novo_parecido_com_existente_do_arquivo_para(tmp_path):
    falso = _banco("Rádio Mentira")
    arquivo = _arquivo(tmp_path, ["Rádio Mentira,1,,existente", "RadioMentira,1,,novo"])
    with pytest.raises(ErroCarga, match=r"1 linhas de veículo novo .*linhas 3"):
        cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))


def test_duas_grafias_que_ja_estao_no_banco_recebem_o_tier(tmp_path):
    falso = _banco("Rádio Mentira", "Radio Mentira")
    arquivo = _arquivo(tmp_path, ["Rádio Mentira,3,,existente", "Radio Mentira,3,,existente"])
    cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))
    assert set(_tiers(falso).values()) == {(3, None)}


@pytest.mark.parametrize("tier, subtipo", [(3, None), (2, "regional_premium")])
def test_tier_diferente_no_banco_para_sem_trocar(tmp_path, tier, subtipo):
    falso = _banco("Gazeta Inventada")
    falso.tabelas["veiculos"][0].update(tier_padrao=tier, subtipo_tier2=subtipo)
    arquivo = _arquivo(tmp_path, ["Gazeta Inventada,2,especializado,existente", "Outro Inventado,1,,novo"])
    with pytest.raises(ErroCarga, match=r"tier diferente do arquivo \(linha 2 e id 1\)"):
        cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))
    assert _tiers(falso) == {"Gazeta Inventada": (tier, subtipo)}


def test_avisa_sem_tier_parecido_com_linha_do_arquivo(tmp_path):
    falso = _banco("Gazeta Inventada", "GazetaInventada", "Sem Parecido")
    arquivo = _arquivo(tmp_path, ["Gazeta Inventada,1,,existente"])
    matriz = cm.ler_matriz(arquivo)
    plano = cm.planejar(matriz, cm.ler_banco(_cliente(falso)))
    assert plano.esquecidos == (2,)
    saida = io.StringIO()
    cm.relatar(matriz, plano, False, saida)
    assert "aviso: 1 dos sem tier" in saida.getvalue() and "(ids 2)" in saida.getvalue()


def test_conferencia_falha_quando_o_banco_nao_grava(matriz, falso):
    falso.ignorar_gravacao.add("veiculos")
    with pytest.raises(ErroApi, match=r"conferência: 4 linhas .*linhas 2, 3, 4, 5"):
        cm.carregar(_cliente(falso), cm.ler_matriz(matriz))


def test_conferencia_pega_subtipo_trocado(tmp_path, monkeypatch):
    falso = _banco()
    inserir = ClienteApi.inserir

    def troca_o_subtipo(self, tabela, linhas, *args, **kwargs):
        return inserir(self, tabela, [{**linha, "subtipo_tier2": "regional_premium"} for linha in linhas], *args, **kwargs)

    monkeypatch.setattr(ClienteApi, "inserir", troca_o_subtipo)
    with pytest.raises(ErroApi, match=r"conferência: 1 linhas .*linhas 2"):
        cm.carregar(_cliente(falso), cm.ler_matriz(_arquivo(tmp_path, ["Portal Fictício,2,especializado,novo"])))


def test_quem_ja_tem_tier_fora_do_arquivo_nao_entra_na_lista(matriz, falso):
    falso.tabelas["veiculos"][2]["tier_padrao"] = 1  # Fora da Matriz
    plano = cm.carregar(_cliente(falso), cm.ler_matriz(matriz))
    assert plano.sem_tier == () and _tiers(falso)["Fora da Matriz"] == (1, None)


def test_arquivo_salvo_pelo_excel_com_bom(tmp_path):
    (tmp_path / "bom.csv").write_bytes(f"{CABECALHO}\nFictício,1,,novo\n".encode("utf-8-sig"))
    assert cm.ler_matriz(tmp_path / "bom.csv").linhas == (cm.Linha(2, "Fictício", 1, None, "novo"),)


@pytest.mark.parametrize("linha, trecho", [
    ("X,4,,novo", "tier precisa ser"), ("X,2,,novo", "tier 2 pede subtipo"), ("X,2,premium,novo", "tier 2 pede subtipo"),
    ("X,1,especializado,novo", "subtipo só existe"), ("X,1,,talvez", "situacao precisa ser"), (" ,1,,novo", "veículo vazio"),
    ("X\u200bY,1,,novo", "caractere invisível"), ("X" * 201 + ",1,,novo", "mais de 200"), ("X,1", "número de colunas"),
    ("X,1,,novo,sobra", "número de colunas"),
])
def test_linha_fora_do_formato(tmp_path, linha, trecho):
    with pytest.raises(ErroCarga) as erro:
        cm.ler_matriz(_arquivo(tmp_path, ["Bom Inventado,1,,novo", linha]))
    assert "linha 3: " in str(erro.value) and trecho in str(erro.value)


def test_nome_repetido_em_outra_caixa(tmp_path):
    with pytest.raises(ErroCarga, match="linha 3: o mesmo veículo da linha 2"):
        cm.ler_matriz(_arquivo(tmp_path, ["Inventado,1,,novo", "INVENTADO,3,,novo"]))


def test_arquivo_ruim(tmp_path):
    with pytest.raises(ErroCarga, match="cabeçalho"):
        cm.ler_matriz(_arquivo(tmp_path, LINHAS, "veiculo;tier;subtipo;situacao"))
    with pytest.raises(ErroCarga, match="nenhum veículo"):
        cm.ler_matriz(_arquivo(tmp_path, []))
    with pytest.raises(ErroCarga, match="não encontrado"):
        cm.ler_matriz(tmp_path / "nao-existe.csv")
    (tmp_path / "latin.csv").write_bytes(f"{CABECALHO}\nFictício,1,,novo\n".encode("latin-1"))
    with pytest.raises(ErroCarga, match="UTF-8"):
        cm.ler_matriz(tmp_path / "latin.csv")


def test_chave_frouxa():
    assert cm.chave_frouxa("Agência & Cia.") == cm.chave_frouxa("agencia e cia") == "agenciaecia"
    assert cm.chave_frouxa("Folha (XX)") != cm.chave_frouxa("Folha (YY)")
    assert cm.chave_frouxa("Газета") != cm.chave_frouxa("新聞") != ""


def _rodar(argv: list[str], falso, ambiente=AMBIENTE) -> tuple[int, str, str]:
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(argv, transporte=falso, ambiente=ambiente, saida=saida, erro=erro, dormir=lambda s: None)
    return codigo, saida.getvalue(), erro.getvalue()


def test_cli_simula_so_lendo_e_nao_mostra_nome(matriz, falso, tmp_path):
    lista = tmp_path / "sem-tier.csv"
    codigo, saida, erro = _rodar(["carregar-matriz", "--arquivo", str(matriz), "--sem-tier", str(lista)], falso)
    assert (codigo, erro) == (0, "") and {metodo for metodo, *_ in falso.pedidos} == {"GET"}
    assert hashlib.sha256(matriz.read_bytes()).hexdigest() in saida
    assert "2 veículos novos, 2 do banco receberiam tier, 0 já estavam iguais; 1 do banco ficariam sem tier" in saida
    assert "tier 1: 1, tier 2 especializado: 1, tier 2 regional premium: 1, tier 3: 1" in saida
    assert "nada foi gravado" in saida
    assert not any(nome in saida for nome in ("Inventada", "Fictício", "Mentira", "maginário", "Fora da Matriz"))
    assert lista.read_text(encoding="utf-8").splitlines() == ["id,veiculo", "3,Fora da Matriz"]


def test_cli_grava(matriz, falso):
    codigo, saida, _ = _rodar(["carregar-matriz", "--arquivo", str(matriz), "--gravar"], falso)
    assert codigo == 0 and "conferido no banco" in saida
    assert [p for p in falso.pedidos if p[0] != "GET"] == [("POST", "veiculos", 2), ("PATCH", "veiculos", 0),
                                                           ("PATCH", "veiculos", 0)]


def test_cli_erros_sem_nome_do_veiculo(tmp_path, matriz, falso):
    codigo, _, erro = _rodar(["carregar-matriz", "--arquivo", str(_arquivo(tmp_path, ["Sigiloso,9,,novo"]))], falso)
    assert codigo == 2 and "Sigiloso" not in erro and falso.pedidos == []
    codigo, _, erro = _rodar(["carregar-matriz", "--arquivo", str(_arquivo(tmp_path, ["Sigiloso,1,,existente"])),
                              "--gravar"], falso)
    assert codigo == 2 and "Sigiloso" not in erro and falso.posts("veiculos") == 0
    codigo, _, erro = _rodar(["carregar-matriz", "--arquivo", str(_arquivo(tmp_path, LINHAS))], falso, ambiente={})
    assert codigo == 7 and "SUPABASE_URL" in erro
    falso.ignorar_gravacao.add("veiculos")
    codigo, _, erro = _rodar(["carregar-matriz", "--arquivo", str(_arquivo(tmp_path, LINHAS)), "--gravar"], falso)
    assert codigo == 1 and "conferência" in erro


def test_tier_definido_por_uma_pessoa_durante_a_carga_fica(tmp_path, monkeypatch):
    falso = _banco("Gazeta Inventada", "Blog Imaginário")
    arquivo = _arquivo(tmp_path, ["Gazeta Inventada,1,,existente", "Blog Imaginário,1,,existente", "Portal Fictício,1,,novo"])
    ler, leituras = cm.ler_banco, []

    def le_e_alguem_grava(cliente):
        lido = ler(cliente)
        if not leituras:  # logo depois da primeira leitura
            falso.tabelas["veiculos"][0]["tier_padrao"] = 3
            falso.tabelas["veiculos"].append({"id": 3, "nome": "Portal Fictício", "tier_padrao": 3, "subtipo_tier2": None})
        leituras.append(1)
        return lido

    monkeypatch.setattr(cm, "ler_banco", le_e_alguem_grava)
    with pytest.raises(ErroApi, match=r"conferência: 2 linhas .*linhas 2, 4"):
        cm.carregar(_cliente(falso), cm.ler_matriz(arquivo))
    assert _tiers(falso) == {"Gazeta Inventada": (3, None), "Blog Imaginário": (1, None), "Portal Fictício": (3, None)}


def test_preenche_mais_veiculos_que_um_pedido(tmp_path, monkeypatch):
    monkeypatch.setattr("motim_crawler.clipping.carga.POR_PEDIDO", 2)
    falso = _banco(*(f"Inventado {n}" for n in range(5)))
    cm.carregar(_cliente(falso), cm.ler_matriz(_arquivo(tmp_path, [f"Inventado {n},1,,existente" for n in range(5)])))
    assert set(_tiers(falso).values()) == {(1, None)}
    assert sum(1 for metodo, *_ in falso.pedidos if metodo == "PATCH") == 3


def test_existentes_do_tier_2_recebem_cada_um_o_seu_subtipo(tmp_path):
    falso = _banco("Portal Fictício", "Folha de Mentira")
    cm.carregar(_cliente(falso), cm.ler_matriz(_arquivo(tmp_path, [
        "Portal Fictício,2,especializado,existente", "Folha de Mentira,2,regional_premium,existente"])))
    assert _tiers(falso) == {"Portal Fictício": (2, "especializado"), "Folha de Mentira": (2, "regional_premium")}


def test_novo_distinto_passa_e_libera_o_parecido(tmp_path):
    falso = _banco("Rádio-Mentira")
    arquivo = _arquivo(tmp_path, ["Rádio Mentira,1,,novo-distinto", "Jornal Falso,1,,novo", "Jornal-Falso,3,,novo-distinto"])
    matriz = cm.ler_matriz(arquivo)
    plano = cm.carregar(_cliente(falso), matriz)
    assert len(plano.criar) == 3 and plano.esquecidos == ()
    # A rodada que caiu depois de criar só o distinto se completa.
    falso.tabelas["veiculos"] = [v for v in falso.tabelas["veiculos"] if v["nome"] != "Jornal Falso"]
    assert [linha.veiculo for linha in cm.carregar(_cliente(falso), matriz).criar] == ["Jornal Falso"]


def test_novo_distinto_nao_libera_os_outros_parecidos(tmp_path):
    arquivo = _arquivo(tmp_path, ["Jornal Falso,1,,novo", "Jornal-Falso,3,,novo-distinto", "JornalFalso,3,,novo"])
    with pytest.raises(ErroCarga, match=r"linhas 2, 4\)"):
        cm.planejar(cm.ler_matriz(arquivo), [])


@pytest.mark.parametrize("gravar", [[], ["--gravar"]])
def test_cli_recusa_destino_ruim_antes_de_ler_o_banco(tmp_path, matriz, falso, gravar):
    antes = matriz.read_bytes()
    for destino, trecho in ((matriz, "apagaria a matriz"), (tmp_path / "." / "MATRIZ.csv", None),
                            (tmp_path / "nao-existe" / "x.csv", "pasta que existe"), (tmp_path, "pasta que existe")):
        if trecho is None:  # outra caixa só é o mesmo arquivo onde o disco não diferencia
            if not destino.exists():
                continue
            trecho = "apagaria a matriz"
        codigo, _, erro = _rodar(["carregar-matriz", "--arquivo", str(matriz), "--sem-tier", str(destino), *gravar], falso)
        assert codigo == 2 and trecho in erro
    assert matriz.read_bytes() == antes and falso.pedidos == []


def test_cli_avisa_quando_a_lista_nao_grava(tmp_path, matriz, falso):
    lista = tmp_path / "protegida.csv"
    lista.touch()
    lista.chmod(0o444)
    codigo, saida, erro = _rodar(["carregar-matriz", "--arquivo", str(matriz), "--sem-tier", str(lista), "--gravar"], falso)
    lista.chmod(0o644)
    assert codigo == 1 and "conferido no banco" in saida and "não foi gravada" in erro


def test_atualizar_sem_filtro_e_erro(falso):
    with pytest.raises(ValueError, match="filtro"):
        _cliente(falso).atualizar("veiculos", {"tier_padrao": 1}, [], "t")
    assert falso.pedidos == []


def test_falso_recusa_subtipo_como_o_banco():
    falso = _banco()
    for tier, subtipo in ((2, None), (1, "especializado"), (None, "especializado")):
        with pytest.raises(ErroApi, match="23514"):
            _cliente(falso).inserir("veiculos", [{"nome": "X", "tier_padrao": tier, "subtipo_tier2": subtipo}], "nome", "t")
    assert falso.tabelas["veiculos"] == []
