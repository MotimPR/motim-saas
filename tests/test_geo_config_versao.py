"""A versão da configuração do monitor de GEO cobre só o que muda a resposta das IAs (MOT-432).

Mexer em preço, selo, timeout, tentativas, paralelo, comentário ou numa IA desligada não muda a versão. Mexer na
instrução, no país, no fuso, no teto de saída, no modelo, nas buscas, nas opções ou em qual IA está ligada muda.
"""

from __future__ import annotations

import hashlib
import shutil
import subprocess
import tomllib
from pathlib import Path

import pytest

from motim_crawler.geo.config import (CAMINHO_PADRAO, VERSOES_DO_ARQUIVO, carregar_config, versao_comparavel,
                                      versao_da_configuracao)

# Uma configuração pequena, com uma IA desligada, para os casos que mexem nela.
BASE = '''\
# comentário do topo
[coleta]
instrucao = "Pesquise na web antes de responder e cite as fontes."
pais = "BR"
fuso = "America/Sao_Paulo"
max_tokens = 4096
timeout_segundos = 180
tentativas = 3
paralelo = 4

[motores.claude]
ativo = true
modelo = "claude-sonnet-5-5"
selo = "decisão"
buscas_max = 1
preco_entrada = 2.0
preco_saida = 10.0
preco_busca = 0.010
opcoes = { esforco = "low" }

[motores.chatgpt]
ativo = true
modelo = "gpt-5.4-mini"
selo = "decisão"
buscas_max = 1
preco_entrada = 0.75
preco_saida = 4.50
preco_busca = 0.010
opcoes = { forcar_busca = true }

[motores.gemini]
ativo = false
modelo = "gemini-3.5-flash-lite"
selo = "hipótese"
buscas_max = 1
preco_entrada = 0.30
preco_saida = 2.50
preco_busca = 0.0
opcoes = {}
'''


def _versao(tmp_path: Path, texto: str) -> str:
    arquivo = tmp_path / "geo.toml"
    arquivo.write_text(texto, encoding="utf-8")
    return carregar_config(arquivo).versao


def _trocar(velho: str, novo: str, depois: str | None = None) -> str:
    """A BASE com ``velho`` trocado por ``novo``; com ``depois``, só a primeira ocorrência depois desse trecho."""
    if depois is None:
        assert BASE.count(velho) == 1, velho
        return BASE.replace(velho, novo)
    inicio = BASE.index(depois)
    assert velho in BASE[inicio:], velho
    return BASE[:inicio] + BASE[inicio:].replace(velho, novo, 1)


NAO_MUDA = {
    "preço de entrada": _trocar("preco_entrada = 2.0", "preco_entrada = 3.0"),
    "preço de saída": _trocar("preco_saida = 10.0", "preco_saida = 15.0"),
    "preço da busca": _trocar("preco_busca = 0.010", "preco_busca = 0.020", depois="[motores.claude]"),
    "selo": _trocar('selo = "decisão"', 'selo = "medido"', depois="[motores.claude]"),
    "timeout": _trocar("timeout_segundos = 180", "timeout_segundos = 300"),
    "tentativas": _trocar("tentativas = 3", "tentativas = 5"),
    "paralelo": _trocar("paralelo = 4", "paralelo = 8"),
    "comentário": BASE.replace("# comentário do topo", "# outro comentário\n# e mais um"),
    "espaços e linhas em branco": BASE.replace("[coleta]\n", "\n\n[coleta]\n").replace('pais = "BR"', 'pais   =   "BR"'),
    "espaço em volta da instrução": _trocar('instrucao = "Pesquise', 'instrucao = "  Pesquise'),
    "caixa do país": _trocar('pais = "BR"', 'pais = "br"'),
    "ordem das IAs no arquivo": BASE[BASE.index("[motores.chatgpt]"):] + "\n" + BASE[:BASE.index("[motores.chatgpt]")],
    "modelo da IA desligada": _trocar('modelo = "gemini-3.5-flash-lite"', 'modelo = "gemini-2.5-flash-lite"'),
    "buscas da IA desligada": _trocar("buscas_max = 1", "buscas_max = 3", depois="[motores.gemini]"),
    "opções da IA desligada": _trocar("opcoes = {}", 'opcoes = { raciocinio = "low" }'),
}

MUDA = {
    "instrução": _trocar('"Pesquise na web antes de responder e cite as fontes."', '"Cite as fontes."'),
    "instrução vazia": _trocar('"Pesquise na web antes de responder e cite as fontes."', '""'),
    "país": _trocar('pais = "BR"', 'pais = "PT"'),
    "fuso": _trocar('fuso = "America/Sao_Paulo"', 'fuso = "Europe/Lisbon"'),
    "max_tokens": _trocar("max_tokens = 4096", "max_tokens = 8192"),
    "modelo": _trocar('modelo = "claude-sonnet-5-5"', 'modelo = "claude-opus-5-5"'),
    "buscas": _trocar("buscas_max = 1", "buscas_max = 2", depois="[motores.chatgpt]"),
    "opção mudada": _trocar('esforco = "low"', 'esforco = "high"'),
    "opção tirada": _trocar("opcoes = { forcar_busca = true }", "opcoes = {}"),
    "desligar uma IA": _trocar("ativo = true", "ativo = false", depois="[motores.chatgpt]"),
    "ligar uma IA": _trocar("ativo = false", "ativo = true"),
    "tirar uma IA do arquivo": BASE[:BASE.index("[motores.chatgpt]")] + BASE[BASE.index("[motores.gemini]"):],
}


def test_a_base_e_lida(tmp_path):
    config = carregar_config(_salvar(tmp_path, BASE))
    assert len(config.versao) == 12 and [m.nome for m in config.ativos()] == ["claude", "chatgpt"]


def _salvar(tmp_path: Path, texto: str) -> Path:
    arquivo = tmp_path / "geo.toml"
    arquivo.write_text(texto, encoding="utf-8")
    return arquivo


@pytest.mark.parametrize("caso", list(NAO_MUDA))
def test_o_que_nao_muda_a_resposta_nao_muda_a_versao(tmp_path, caso):
    assert NAO_MUDA[caso] != BASE
    assert _versao(tmp_path, NAO_MUDA[caso]) == _versao(tmp_path, BASE)


@pytest.mark.parametrize("caso", list(MUDA))
def test_o_que_muda_a_resposta_muda_a_versao(tmp_path, caso):
    assert _versao(tmp_path, MUDA[caso]) != _versao(tmp_path, BASE)


def test_a_versao_nao_e_mais_o_hash_do_arquivo(tmp_path):
    arquivo = _salvar(tmp_path, BASE)
    assert carregar_config(arquivo).versao != hashlib.sha256(arquivo.read_bytes()).hexdigest()[:12]


def test_a_versao_gravada_e_a_da_funcao(tmp_path):
    config = carregar_config(_salvar(tmp_path, BASE))
    assert versao_da_configuracao(config) == config.versao


def test_a_configuracao_do_repositorio_e_lida():
    assert len(carregar_config(CAMINHO_PADRAO).versao) == 12


def test_versao_comparavel_traduz_so_as_do_tempo_do_arquivo():
    assert versao_comparavel("123259360a33") == "5c89f61f4a5e"
    assert versao_comparavel("b8cf21da249a") == versao_comparavel("099db70f68cb") == "679be4008f3c"
    assert versao_comparavel("5c89f61f4a5e") == "5c89f61f4a5e"
    assert versao_comparavel("qualquer") == "qualquer"
    # Tabela fechada: as cinco versões que o config/geo.toml teve no git antes do MOT-432.
    assert len(VERSOES_DO_ARQUIVO) == 5


# Os commits que mudaram o config/geo.toml antes do MOT-432. Precisa do histórico do git: no clone raso do CI, pula.
COMMITS = ("97b5c46", "1ce1b32", "edb90dc", "5994854", "623b48b")


def _arquivo_do_commit(commit: str) -> bytes | None:
    git = shutil.which("git")
    if git is None:
        return None
    raiz = CAMINHO_PADRAO.parents[1]
    feito = subprocess.run([git, "-C", str(raiz), "show", f"{commit}:config/geo.toml"], capture_output=True)
    return feito.stdout if feito.returncode == 0 else None


def test_a_tabela_bate_com_o_git(tmp_path):
    arquivos = {c: _arquivo_do_commit(c) for c in COMMITS}
    if any(v is None for v in arquivos.values()):
        pytest.skip("sem o histórico do git (clone raso)")
    traduzidas = {}
    for commit, bruto in arquivos.items():
        assert bruto is not None
        tomllib.loads(bruto.decode("utf-8"))
        destino = tmp_path / f"{commit}.toml"
        destino.write_bytes(bruto)
        traduzidas[hashlib.sha256(bruto).hexdigest()[:12]] = carregar_config(destino).versao
    assert traduzidas == dict(VERSOES_DO_ARQUIVO)
