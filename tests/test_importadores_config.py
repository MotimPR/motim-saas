"""Config dos importadores: toda chave obrigatória, chave desconhecida é erro."""

import pytest

from dados_importadores import CONFIG_REAL
from motim_crawler.importadores.config import ErroConfigImportadores, carregar_config
from motim_crawler.importadores.leitura import sujo


def _com(tmp_path, de: str, para: str):
    texto = CONFIG_REAL.read_text(encoding="utf-8")
    assert de in texto
    destino = tmp_path / "importadores.toml"
    destino.write_text(texto.replace(de, para, 1), encoding="utf-8")
    return str(destino)


def test_config_versionado_e_valido():
    config = carregar_config(str(CONFIG_REAL))
    assert config.cvm.encoding == "latin-1" and config.cvm.separador == ";"
    assert config.cvm.nome_arquivo(2026).endswith("_2026.csv")
    assert "CPF" not in config.cvm.colunas.todas()


@pytest.mark.parametrize("de, para, erro", [
    ("piso_linhas = 100", "piso_lnhas = 100", "chaves"),
    ('encoding = "latin-1"', 'encoding = "latin-9000"', "encoding desconhecido"),
    ('separador = ";"', 'separador = ";;"', "um caractere"),
    ("fracao_minima_anterior = 0.5", "fracao_minima_anterior = 0", "entre 0 e 1"),
    ('nome = "Nome"', 'nome = ""', "não vazio"),
    ('formacao = ["Experiencia_Profissional"]', "formacao = []", "formacao"),
    ('"Outros Diretores" = "decisor"', '"Outros Diretores" = "chefe"', "papel desconhecido"),
    ('cnpj = "CNPJ_Companhia"', 'cnpj = "Nome"', "duas vezes"),
    ("fre_cia_aberta_administrador_membro_conselho_fiscal_{ano}.csv", "sem_ano.csv", "{ano}"),
])
def test_config_invalido_e_erro(tmp_path, de, para, erro):
    with pytest.raises(ErroConfigImportadores, match=erro):
        carregar_config(_com(tmp_path, de, para))


def test_config_ausente_e_erro(tmp_path):
    with pytest.raises(ErroConfigImportadores, match="não encontrado"):
        carregar_config(str(tmp_path / "nao-existe.toml"))


@pytest.mark.parametrize("texto, esperado", [
    ("São Paulo", False),
    ("SÃO PAULO", False),
    ("SÃ£o Paulo", True),
    ("FunÃ§Ã£o", True),
    ("valor � perdido", True),
    ("ï¿½", True),
    ("", False),
    (None, False),
])
def test_sujeira_de_encoding(texto, esperado):
    assert sujo(texto) is esperado
