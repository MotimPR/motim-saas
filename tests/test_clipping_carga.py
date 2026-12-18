"""Carga do cadastro de links de PR no esquema clipping (MOT-430), contra o PostgREST falso. Sem rede."""

from __future__ import annotations

import io
from datetime import date
from pathlib import Path

import pytest

from clipping_falso import AMBIENTE, CHAVE, PostgrestFalso
from motim_crawler.clipping import carga
from motim_crawler.clipping.__main__ import main
from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.geo.painel import LinkDePr, carregar_links, chave_de_url
from motim_crawler.http import RespostaHttp

RAIZ = Path(__file__).resolve().parents[1]
CADASTRO_REAL = RAIZ / "config/geo/links/motim.toml"

TOML = """
[[links]]
url = "https://www.veiculo-um.test/noticias/materia-a/?utm_source=x&id=7"
veiculo = "Veículo Um"
tipo = "materia"
publicado = 2025-03-01
titulo = "Matéria A"

[[links]]
url = "http://veiculo-dois.test/b"
veiculo = "Veículo Dois"
tipo = "conteudo_de_marca"
publicado = 2025-04-02
titulo = "Matéria B"

[[links]]
url = "https://veiculo-um.test/c"
veiculo = "Veículo Um"
tipo = "release"
publicado = 2025-05-03
titulo = "Matéria C"
"""


def _cadastro(tmp_path: Path, texto: str = TOML, marca: str = "acme") -> Path:
    arquivo = tmp_path / f"{marca}.toml"
    arquivo.write_text(texto, encoding="utf-8")
    return arquivo


def _api(falso: PostgrestFalso) -> ClienteApi:
    return ClienteApi(AMBIENTE["SUPABASE_URL"], CHAVE, falso, lambda s: None)


# --- URL canônica ---------------------------------------------------------------------------------------------------

@pytest.mark.parametrize("url, esperada", [
    ("https://www.exemplo.test/a/b/", "https://exemplo.test/a/b"),
    ("http://Exemplo.TEST/a", "https://exemplo.test/a"),
    ("https://exemplo.test/a?utm_source=x&UTM_medium=y&id=3", "https://exemplo.test/a?id=3"),
    ("https://exemplo.test/a?utm_source=x", "https://exemplo.test/a"),
    ("https://exemplo.test/a#comentarios", "https://exemplo.test/a"),
    ("https://exemplo.test:8443/a", "https://exemplo.test/a"),
    ("https://exemplo.test/", "https://exemplo.test"),
])
def test_url_canonica(url, esperada):
    assert carga.url_canonica(url) == esperada
    # a mesma chave do painel, para a original e para a canônica
    assert chave_de_url(carga.url_canonica(url)) == chave_de_url(url)


@pytest.mark.parametrize("url", ["https://", "https://exemplo .test/a", "https://exemplo.test/" + "a" * 2000])
def test_url_canonica_recusa(url):
    with pytest.raises(carga.ErroCarga):
        carga.url_canonica(url)


def test_cadastro_real_vira_linhas_sem_perder_link(monkeypatch):
    """Os 650 links do main viram linhas válidas, e a URL canônica dá a mesma chave do painel para cada um."""
    monkeypatch.chdir(RAIZ)
    links = carregar_links(CADASTRO_REAL)
    materias = carga.materias_do_cadastro(links, "motim", carga.origem_de(CADASTRO_REAL))
    assert len(materias) == len(links) >= 650
    assert len({m.url_canonica for m in materias}) == len(materias)
    for link, materia in zip(links, materias):
        assert chave_de_url(materia.url_canonica) == chave_de_url(link.url)
        assert materia.url_original == link.url
        assert materia.tipo_conteudo in ("materia", "conteudo_de_marca", "release")
        assert materia.origem == "toml:config/geo/links/motim.toml"


def test_marca_fora_do_slug_para_a_carga():
    with pytest.raises(carga.ErroCarga, match="slug"):
        carga.materias_do_cadastro([], "Acme", "toml:x")


def test_data_antes_de_1990_para_a_carga():
    link = LinkDePr("https://exemplo.test/a", "V", "materia", date(1985, 1, 1), "T")
    with pytest.raises(carga.ErroCarga, match="1990"):
        carga.materias_do_cadastro([link], "acme", "toml:x")


# --- carga contra o PostgREST falso ---------------------------------------------------------------------------------

def test_carga_grava_e_confere(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    (tmp_path / "config/geo/links").mkdir(parents=True)
    falso = PostgrestFalso()
    materias = carga.ler_cadastro(_cadastro(tmp_path / "config/geo/links"), "acme")
    resultado = carga.carregar(_api(falso), materias, "acme")
    assert (resultado.novas, resultado.atualizadas, resultado.iguais, resultado.veiculos_novos) == (3, 0, 0, 2)
    assert sorted(v["nome"] for v in falso.tabelas["veiculos"]) == ["Veículo Dois", "Veículo Um"]
    gravadas = {m["url_canonica"]: m for m in falso.tabelas["materias"]}
    a = gravadas["https://veiculo-um.test/noticias/materia-a?id=7"]
    assert a["url_original"] == "https://www.veiculo-um.test/noticias/materia-a/?utm_source=x&id=7"
    assert a["publicado_em"] == "2025-03-01" and a["tipo_conteudo"] == "materia" and a["marca"] == "acme"
    assert a["origem"] == "toml:config/geo/links/acme.toml"
    um = next(v["id"] for v in falso.tabelas["veiculos"] if v["nome"] == "Veículo Um")
    assert a["veiculo_id"] == um


def test_segunda_carga_nao_manda_nada(tmp_path):
    falso = PostgrestFalso()
    materias = carga.ler_cadastro(_cadastro(tmp_path), "acme")
    carga.carregar(_api(falso), materias, "acme")
    antes = (falso.posts("veiculos"), falso.posts("materias"))
    resultado = carga.carregar(_api(falso), materias, "acme")
    assert (falso.posts("veiculos"), falso.posts("materias")) == antes
    assert (resultado.novas, resultado.atualizadas, resultado.iguais, resultado.veiculos_novos) == (0, 0, 3, 0)


def test_titulo_mudado_atualiza_so_a_linha_e_preserva_o_resto(tmp_path):
    falso = PostgrestFalso()
    carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    # alguém gravou o tier e o porta-voz no banco; a carga não manda esses campos
    alvo = next(m for m in falso.tabelas["materias"] if m["url_canonica"] == "https://veiculo-dois.test/b")
    alvo.update(tier=1, porta_voz="Porta-voz de teste")
    novo = TOML.replace('titulo = "Matéria B"', 'titulo = "Matéria B, título novo"')
    falso.pedidos.clear()
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path, novo), "acme"), "acme")
    assert (resultado.novas, resultado.atualizadas, resultado.iguais) == (0, 1, 2)
    assert [linhas for metodo, tabela, linhas in falso.pedidos if metodo == "POST"] == [1]
    assert alvo["titulo"] == "Matéria B, título novo" and alvo["tier"] == 1 and alvo["porta_voz"] == "Porta-voz de teste"


def test_materia_fora_do_arquivo_fica_e_e_avisada(tmp_path):
    falso = PostgrestFalso()
    carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    sem_c = TOML.split("[[links]]\nurl = \"https://veiculo-um.test/c\"")[0]
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path, sem_c), "acme"), "acme")
    c = next(m for m in falso.tabelas["materias"] if m["url_canonica"] == "https://veiculo-um.test/c")
    assert resultado.fora_do_arquivo == (c["id"],)
    assert len(falso.tabelas["materias"]) == 3
    saida = io.StringIO()
    carga.relatar(resultado, 2, saida)
    assert f"ids {c['id']}" in saida.getvalue() and "nada foi apagado" in saida.getvalue()


def test_outra_marca_nao_entra_na_conta(tmp_path):
    falso = PostgrestFalso()
    carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path, marca="outra"), "outra"), "outra")
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    assert resultado.novas == 3 and resultado.fora_do_arquivo == ()
    assert len(falso.tabelas["materias"]) == 6


def test_gravacao_que_nao_pegou_e_falha_da_conferencia(tmp_path):
    falso = PostgrestFalso()
    falso.ignorar_gravacao.add("materias")
    with pytest.raises(ErroApi, match="conferência: 3 matérias"):
        carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")


def test_veiculo_que_ja_existe_em_outra_caixa_e_usado(tmp_path):
    # MOT-490: o banco tem um veículo por lower(nome); a carga casa o nome do arquivo sem diferenciar maiúscula
    falso = PostgrestFalso()
    falso.tabelas["veiculos"].append({"id": 900, "nome": "VEÍCULO UM"})
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    assert resultado.veiculos_novos == 1
    assert sorted(v["nome"] for v in falso.tabelas["veiculos"]) == ["VEÍCULO UM", "Veículo Dois"]
    um = [m for m in falso.tabelas["materias"] if "veiculo-um" in m["url_canonica"]]
    assert len(um) == 2 and all(m["veiculo_id"] == 900 for m in um)
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    assert (resultado.iguais, resultado.veiculos_novos) == (3, 0)


def test_duas_grafias_do_mesmo_veiculo_no_arquivo_viram_um(tmp_path):
    falso = PostgrestFalso()
    texto = TOML.replace('url = "https://veiculo-um.test/c"\nveiculo = "Veículo Um"',
                         'url = "https://veiculo-um.test/c"\nveiculo = "veículo UM"')
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path, texto), "acme"), "acme")
    assert resultado.veiculos_novos == 2
    assert sorted(v["nome"] for v in falso.tabelas["veiculos"]) == ["Veículo Dois", "Veículo Um"]
    um = {m["veiculo_id"] for m in falso.tabelas["materias"] if "veiculo-um" in m["url_canonica"]}
    assert len(um) == 1


def test_falso_recusa_o_mesmo_veiculo_em_outra_caixa():
    # o falso imita o índice único em lower(nome): é este teste que segura a imitação (os dois de cima falham com a
    # carga antiga pelas contagens)
    falso = PostgrestFalso()
    api = _api(falso)
    api.inserir("veiculos", [{"nome": "Veículo Um"}], "nome", "gravar veículos")
    api.inserir("veiculos", [{"nome": "Veículo Um"}], "nome", "gravar veículos")
    with pytest.raises(ErroApi, match="23505|duplicate"):
        api.inserir("veiculos", [{"nome": "VEÍCULO UM"}], "nome", "gravar veículos")
    assert [v["nome"] for v in falso.tabelas["veiculos"]] == ["Veículo Um"]


def test_veiculo_gravado_e_nao_lido_e_falha(tmp_path):
    falso = PostgrestFalso()
    falso.ignorar_gravacao.add("veiculos")
    with pytest.raises(ErroApi, match="veículos gravados e não lidos"):
        carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")


def test_paginas_de_leitura_e_pedacos_de_gravacao(tmp_path, monkeypatch):
    monkeypatch.setattr(carga, "POR_PEDIDO", 2)
    monkeypatch.setattr("motim_crawler.clipping.api.POR_PAGINA", 2)
    falso = PostgrestFalso()
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    assert resultado.novas == 3
    assert [linhas for metodo, tabela, linhas in falso.pedidos if metodo == "POST" and tabela == "materias"] == [2, 1]


# --- linha de comando -----------------------------------------------------------------------------------------------

def _rodar(argv, falso=None, ambiente=None):
    saida, erro = io.StringIO(), io.StringIO()
    falso = falso if falso is not None else PostgrestFalso()
    codigo = main(argv, transporte=falso, ambiente=AMBIENTE if ambiente is None else ambiente, saida=saida, erro=erro,
                  dormir=lambda s: None)
    return codigo, saida.getvalue(), erro.getvalue(), falso


def test_sem_gravar_e_simulacao_sem_pedido(tmp_path):
    codigo, saida, erro, falso = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path))])
    assert codigo == 0 and falso.pedidos == []
    assert "simulação: 3 matérias e 2 veículos" in saida


def test_gravar_pela_linha_de_comando(tmp_path):
    codigo, saida, erro, falso = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path)), "--gravar"])
    assert codigo == 0, erro
    assert "3 novas, 0 atualizadas, 0 iguais; 2 veículos novos; conferido no banco" in saida
    assert CHAVE not in saida + erro


def test_gravar_sem_ambiente_sai_7(tmp_path):
    codigo, _, erro, falso = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path)), "--gravar"],
                                    ambiente={})
    assert codigo == 7 and "SUPABASE_URL" in erro and falso.pedidos == []


@pytest.mark.parametrize("ambiente", [
    {"SUPABASE_URL": "https://exemplo.test", "SUPABASE_SECRET_KEY": CHAVE},
    {"SUPABASE_URL": AMBIENTE["SUPABASE_URL"], "SUPABASE_SECRET_KEY": "sb_publishable_xyz"},
    {"SUPABASE_URL": AMBIENTE["SUPABASE_URL"], "SUPABASE_SECRET_KEY": "sb_secret_com espaço"},
])
def test_ambiente_fora_do_formato_sai_7(tmp_path, ambiente):
    codigo, _, _, falso = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path)), "--gravar"],
                                 ambiente=ambiente)
    assert codigo == 7 and falso.pedidos == []


def test_arquivo_fora_do_formato_sai_2_antes_de_qualquer_pedido(tmp_path):
    ruim = TOML.replace('tipo = "release"', 'tipo = "nota"')
    codigo, _, erro, falso = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path, ruim)), "--gravar"])
    assert codigo == 2 and "tipo" in erro and falso.pedidos == []


def test_arquivo_ausente_sai_2(tmp_path):
    codigo, _, erro, _ = _rodar(["carregar", "--marca", "acme", "--links", str(tmp_path / "acme.toml"), "--gravar"])
    assert codigo == 2 and "não encontrado" in erro


def test_erro_da_api_sai_1_sem_a_chave(tmp_path):
    falso = PostgrestFalso()
    falso.falhas.append(RespostaHttp(401, {}, f'{{"code": "PGRST301", "message": "chave {CHAVE} recusada"}}'.encode()))
    codigo, saida, erro, _ = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path)), "--gravar"],
                                    falso=falso)
    assert codigo == 1 and "HTTP 401 PGRST301" in erro
    assert CHAVE not in saida + erro


def test_erro_passageiro_tenta_de_novo(tmp_path):
    falso = PostgrestFalso()
    falso.falhas.append(RespostaHttp(503, {}, b""))
    codigo, saida, erro, _ = _rodar(["carregar", "--marca", "acme", "--links", str(_cadastro(tmp_path)), "--gravar"],
                                    falso=falso)
    assert codigo == 0, erro


# --- reentrega da revisão N3 (achados 45 e 35) ----------------------------------------------------------------------

def test_arquivo_de_outra_marca_para_a_carga(tmp_path):
    with pytest.raises(carga.ErroCarga, match="acme.toml"):
        carga.ler_cadastro(_cadastro(tmp_path, marca="outra"), "acme")


def test_links_de_outra_marca_sai_2_sem_pedido(tmp_path):
    falso = PostgrestFalso()
    arquivo = _cadastro(tmp_path, marca="cliente-b")
    codigo, _, erro, _ = _rodar(["carregar", "--marca", "acme", "--links", str(arquivo), "--gravar"], falso)
    assert codigo == 2 and "acme.toml" in erro and falso.pedidos == []


def test_origem_e_o_caminho_real(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    pasta = tmp_path / "outra" / "pasta"
    pasta.mkdir(parents=True)
    materias = carga.ler_cadastro(_cadastro(pasta), "acme")
    assert {m.origem for m in materias} == {"toml:outra/pasta/acme.toml"}


def test_materia_excluida_no_banco_e_no_arquivo_e_avisada_e_nao_volta(tmp_path):
    falso = PostgrestFalso()
    materias = carga.ler_cadastro(_cadastro(tmp_path), "acme")
    carga.carregar(_api(falso), materias, "acme")
    b = next(m for m in falso.tabelas["materias"] if m["url_canonica"] == "https://veiculo-dois.test/b")
    b.update(excluida_em="2026-12-17T12:00:00+00:00", motivo_exclusao="duplicada")
    resultado = carga.carregar(_api(falso), materias, "acme")
    assert resultado.excluidas_no_arquivo == (b["id"],)
    assert b["excluida_em"] is not None and b["motivo_exclusao"] == "duplicada"
    saida = io.StringIO()
    carga.relatar(resultado, 3, saida)
    assert f"ids {b['id']}" in saida.getvalue() and "excluídas no banco" in saida.getvalue()


def test_materia_excluida_fora_do_arquivo_nao_e_avisada(tmp_path):
    falso = PostgrestFalso()
    carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path), "acme"), "acme")
    c = next(m for m in falso.tabelas["materias"] if m["url_canonica"] == "https://veiculo-um.test/c")
    c.update(excluida_em="2026-12-17T12:00:00+00:00", motivo_exclusao="saiu do clipping")
    sem_c = TOML.split("[[links]]\nurl = \"https://veiculo-um.test/c\"")[0]
    resultado = carga.carregar(_api(falso), carga.ler_cadastro(_cadastro(tmp_path, sem_c), "acme"), "acme")
    assert resultado.fora_do_arquivo == () and resultado.excluidas_no_arquivo == ()


def test_origem_fora_da_pasta_e_do_repositorio_e_so_o_nome(tmp_path, monkeypatch):
    fora = tmp_path / "fora"
    fora.mkdir()
    monkeypatch.chdir(tmp_path / "fora")
    pasta = tmp_path / "outra"
    pasta.mkdir()
    materias = carga.ler_cadastro(_cadastro(pasta), "acme")
    assert {m.origem for m in materias} == {"toml:acme.toml"}
