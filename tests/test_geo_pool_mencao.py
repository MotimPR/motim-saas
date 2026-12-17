"""A configuração, o pool de perguntas e a leitura de menção do monitor de GEO."""

from __future__ import annotations

from pathlib import Path

import geo_falso as falso
import pytest

from motim_crawler.geo.config import (CAMINHO_PADRAO, MOTORES, PASTA_POOLS_PADRAO, VARIAVEIS_MOTOR, ErroConfigGeo,
                                      carregar_config, pasta_dados)
from motim_crawler.geo.mencao import dominio_de, ler_mencoes, normalizar, posicoes
from motim_crawler.geo.pool import ErroPool, Nome, carregar_pool, carregar_pools
from motim_crawler.config import CHAVES_AMBIENTE


def test_a_configuracao_e_os_pools_do_repositorio_carregam():
    config = carregar_config(CAMINHO_PADRAO)
    assert tuple(config.motores) == MOTORES and config.pais == "BR"
    assert len(config.versao) == 12 and config.ativos()
    # Toda chave de motor está na lista que os testes apagam do ambiente.
    assert set(VARIAVEIS_MOTOR.values()) <= set(CHAVES_AMBIENTE)
    pools = carregar_pools(PASTA_POOLS_PADRAO)
    motim = next(p for p in pools if p.slug == "motim")
    assert len(motim.ativos()) == 25 and sum(p.funcao == "placar" for p in motim.ativos()) == 15
    assert len(motim.concorrentes) == 8 and motim.marca.dominios == ("motim.cc",)
    # Só a MOTIM roda por enquanto (decisão de 15/12/2026). Uma pasta de propostas fora da rotina carrega do mesmo
    # jeito; as propostas reais de clientes não ficam no repositório, que é público, então o teste usa um pool fictício.
    assert [p.slug for p in pools] == ["motim"]
    propostas = carregar_pools(Path(__file__).parent / "dados_geo" / "propostas")
    assert [p.slug for p in propostas] == ["exemplo"]
    for pool in (*pools, *propostas):
        assert all(p.id.startswith(f"{pool.slug}-") for p in pool.prompts)


def test_custo_estimado_e_sem_token_nao_ha_estimativa():
    claude = carregar_config(CAMINHO_PADRAO).motores["claude"]
    # 9.000 de entrada a US$ 2, 600 de saída a US$ 10 e uma busca a US$ 0,01.
    assert claude.custo(9000, 600, 1) == pytest.approx(0.034)
    assert claude.custo(None, 600, 1) is None


@pytest.mark.parametrize(("antes", "depois", "trecho"), [
    ('max_tokens = 4096', 'max_tokens = 4096\nnovidade = 1', "chaves desconhecidas"),
    ('paralelo = 4', '', "sem as chaves"),
    ('modelo = "claude-sonnet-5-5"\nselo = "decisão"', 'modelo = "claude-sonnet-5-5"\nselo = "achismo"',
     "selo precisa ser"),
    ('opcoes = { esforco = "low" }', 'opcoes = { esforco = "altíssimo" }', "opção esforco"),
    ('opcoes = { esforco = "low" }', 'opcoes = { temperatura = 1 }', "opção desconhecida"),
    ('[motores.gemini]', '[motores.copilot]', "motores desconhecidos"),
    ('modelo = "claude-sonnet-5-5"', 'modelo = "claude sonnet"', "não pode ter espaço"),
])
def test_configuracao_fora_do_formato_e_erro(tmp_path: Path, antes: str, depois: str, trecho: str):
    original = CAMINHO_PADRAO.read_text(encoding="utf-8")
    assert antes in original
    caminho = tmp_path / "geo.toml"
    caminho.write_text(original.replace(antes, depois, 1), encoding="utf-8")
    with pytest.raises(ErroConfigGeo, match=trecho):
        carregar_config(caminho)


def test_a_versao_da_configuracao_muda_com_o_arquivo_e_o_caminho_tem_ordem(tmp_path: Path, monkeypatch):
    original = CAMINHO_PADRAO.read_text(encoding="utf-8")
    caminho = tmp_path / "geo.toml"
    caminho.write_text(original.replace("max_tokens = 4096", "max_tokens = 2048"), encoding="utf-8")
    assert carregar_config(caminho).versao != carregar_config(CAMINHO_PADRAO).versao
    monkeypatch.setenv("MOTIM_GEO_CONFIG", str(caminho))
    assert carregar_config().max_tokens == 2048
    with pytest.raises(ErroConfigGeo, match="não encontrada"):
        carregar_config(tmp_path / "nao-existe.toml")
    monkeypatch.setenv("MOTIM_GEO_DADOS", str(tmp_path / "do-ambiente"))
    assert pasta_dados() == tmp_path / "do-ambiente" and pasta_dados("x") == Path("x")


def test_pool_valido_e_filtro_por_marca(tmp_path: Path):
    falso.escrever_pool(tmp_path)
    pool = carregar_pool(tmp_path / "acme.toml")
    assert [p.id for p in pool.ativos()] == ["acme-01", "acme-02"] and pool.concorrentes[0].nome == "Rival"
    assert carregar_pools(tmp_path, ("acme",))[0].versao == pool.versao
    with pytest.raises(ErroPool, match="marca sem pool: outra"):
        carregar_pools(tmp_path, ("outra",))
    (tmp_path / "vazia").mkdir()
    with pytest.raises(ErroPool, match="nenhum pool"):
        carregar_pools(tmp_path / "vazia")


@pytest.mark.parametrize(("antes", "depois", "trecho"), [
    ('id = "acme-02"', 'id = "acme-01"', "id de prompt repetido"),
    ('id = "acme-02"', 'id = "outra-02"', "id inválido"),
    ('slug = "acme"', 'slug = "outra"', "nome do arquivo"),
    ('funcao = "radar"', 'funcao = "talvez"', "funcao precisa ser"),
    ('tipo = "duvida"', 'tipo = "pergunta"', "tipo precisa ser"),
    ('pagina = "/preco/"', 'pagina = "/preco/"\nprioridade = 1', "chaves desconhecidas"),
    ('dominios = ["acme.example"]', 'dominios = ["https://www.acme.example/"]', "domínio inválido"),
    ('apelidos = ["Acme Comunicação"]\napelidos_exatos = ["Acme"]', 'apelidos = []\napelidos_exatos = []',
     "ao menos um apelido"),
    ('texto = "Quanto custa uma agência sintética?"', 'texto = "Qual é a melhor agência sintética do país?"',
     "mesmo texto"),
    ('nome = "Rival"', 'nome = "acme"', "mesmo nome"),
    ('ativo = true', 'ativo = false', "nenhum prompt ativo"),
])
def test_pool_fora_do_formato_e_erro(tmp_path: Path, antes: str, depois: str, trecho: str):
    assert antes in falso.POOL_ACME
    trocas = -1 if antes == "ativo = true" else 1
    falso.escrever_pool(tmp_path, conteudo=falso.POOL_ACME.replace(antes, depois, trocas))
    with pytest.raises(ErroPool, match=trecho):
        carregar_pool(tmp_path / "acme.toml")


def test_mencao_casa_palavra_inteira_sem_acento_e_respeita_o_apelido_exato():
    motim = Nome("MOTIM", ("motim.cc",), ("Agência Motim",), ("MOTIM", "Motim"))
    assert normalizar("Agência MOTIM, ação") == "agencia motim, acao"
    assert posicoes("A agencia motim e a MOTIM.", motim) == [2, 20]
    # "motim" é palavra comum: em minúsculas não é a marca. Palavra maior também não.
    assert posicoes("houve um motim no navio; a Motimizar e o #Motim2026", motim) == []
    assert posicoes("Conheça a Motim.", motim) == [10]
    # O mesmo trecho achado por dois apelidos conta uma vez só.
    assert posicoes("Agência Motim e Motim PR", motim) == [0, 16]


def test_mencao_le_posicao_entre_as_marcas_e_o_dominio_nas_fontes(tmp_path: Path):
    falso.escrever_pool(tmp_path)
    pool = carregar_pool(tmp_path / "acme.toml")
    fontes = [{"url": "https://blog.acme.example/post", "citada": False},
              {"url": "https://www.rival.example/", "citada": True},
              # No Gemini a URL é um redirecionador: vale o domínio gravado.
              {"url": "https://vertexaisearch.cloud.google.com/x", "dominio": "acme.example", "citada": True},
              {"url": "https://naoacme.example/", "citada": True}, {"url": "sem esquema", "citada": True}]
    acme, rival = ler_mencoes("A agência rival aparece antes; depois vem a ACME COMUNICAÇÃO e a Acme.", fontes, pool)
    assert (acme.papel, acme.ocorrencias, acme.posicao, acme.nas_fontes, acme.citada) == ("marca", 2, 2, True, True)
    assert (rival.ocorrencias, rival.posicao, rival.citada) == (1, 1, True)

    ausente, _ = ler_mencoes("Nenhuma das duas.", [{"url": "https://blog.acme.example/", "citada": False}], pool)
    assert (ausente.ocorrencias, ausente.posicao, ausente.nas_fontes, ausente.citada) == (0, None, True, False)
    assert dominio_de("HTTPS://WWW.Acme.Example./x?y") == "acme.example" and dominio_de("sem esquema") == ""


def test_mencao_casa_texto_com_acento_decomposto():
    import unicodedata
    # Só o apelido acentuado, sem apelido exato que casaria de qualquer jeito.
    nome = Nome("Acme", (), ("Agência Acme",), ())
    decomposto = unicodedata.normalize("NFD", "A Agência Acme é boa.")
    assert decomposto != "A Agência Acme é boa." and posicoes(decomposto, nome) == [2]
