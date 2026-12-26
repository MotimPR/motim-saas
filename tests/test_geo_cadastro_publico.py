"""O cadastro público das marcas do GEO é só o da marca da casa (MOT-538).

Este repositório é público. O arquivo de uma marca em ``config/geo`` diz quem é cliente, quem são os concorrentes dela e
quais são as perguntas. Por isso ``config/geo`` é uma lista fechada: os três arquivos da marca da casa e a tabela de
tipos de fonte. O cadastro de qualquer outra marca vai para o repositório privado que ``config/geo-cadastro.toml``
fixa por commit (``motim_crawler.geo.alfinete``).

Arquivo novo em ``config/geo`` reprova aqui. Se for mesmo da marca da casa, ou uma tabela sem nome de cliente, a lista
abaixo muda na mesma PR, à vista de quem revisa.
"""

from __future__ import annotations

from motim_crawler.geo import config
from motim_crawler.geo.alfinete import ler_alfinete
from motim_crawler.geo.pool import LISTA_DE_MARCAS, carregar_pools, posicoes

DA_CASA = "motim"
ARQUIVOS = {f"{DA_CASA}.toml", f"links/{DA_CASA}.toml", f"painel/{DA_CASA}.toml", "tipos_de_fonte.toml"}
# A versão das perguntas da marca da casa (pool_versao). Muda quando uma pergunta ativa muda, e aí a série dela começa
# de novo: a troca tem de ser de propósito.
VERSAO_DAS_PERGUNTAS = "5cb90e37e9fd"


def test_config_geo_so_tem_os_arquivos_da_marca_da_casa():
    pasta = config.PASTA_POOLS_PADRAO
    achados = {p.relative_to(pasta).as_posix() for p in pasta.rglob("*") if p.is_file()}
    assert achados == ARQUIVOS, "config/geo é lista fechada: cadastro de outra marca vai para o repositório privado"
    # Nem pasta vazia a mais (o git não a guarda, mas ela diria que alguém preparou um lugar aqui).
    assert {p.relative_to(pasta).as_posix() for p in pasta.rglob("*") if p.is_dir()} == {"links", "painel"}
    # A pasta pública não tem lista de marcas: a lista é da pasta a mais.
    assert LISTA_DE_MARCAS not in achados


def test_a_marca_da_casa_segue_sozinha_na_posicao_1_e_com_as_mesmas_perguntas():
    assert posicoes((config.PASTA_POOLS_PADRAO,)) == {DA_CASA: 1}
    (pool,) = carregar_pools((config.PASTA_POOLS_PADRAO,))
    assert (pool.slug, pool.versao) == (DA_CASA, VERSAO_DAS_PERGUNTAS)


def test_o_alfinete_fica_fora_de_config_geo_e_esta_no_formato():
    # Dentro de config/geo, cada troca de alfinete mudaria a árvore do cadastro público.
    assert config.CAMINHO_ALFINETE == config.PASTA_POOLS_PADRAO.parent / "geo-cadastro.toml"
    assert config.CAMINHO_ALFINETE.is_file()
    alfinete = ler_alfinete(config.CAMINHO_ALFINETE)
    assert alfinete is None or len(alfinete.commit) == 40
