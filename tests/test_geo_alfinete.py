"""O alfinete do cadastro privado das marcas e a busca desse cadastro (MOT-538).

O que estes testes fixam:

- o alfinete (``config/geo-cadastro.toml``) é o repositório e o commit de 40 caracteres, ou os dois vazios; nome de
  branch, tag, commit abreviado e qualquer chave a mais são recusados;
- a busca usa só o repositório e o commit do alfinete, com a chave num arquivo que some no fim, sem a configuração da
  máquina e com a identidade do github.com fixada; o que o git escreve nunca chega à mensagem;
- falha fechada: qualquer falha sai com 1, sem a pasta de destino, e nunca vira "só a pasta pública"; a interrupção
  e o erro que ninguém previu também não deixam a chave nem o cadastro no disco, e o erro não previsto sai sem a
  mensagem da exceção;
- só a falha de rede do fetch é tentada de novo, até ``TENTATIVAS_DA_BUSCA``; chave recusada, commit ausente e
  identidade errada falham na primeira;
- fora da ``main`` o cadastro privado não é lido, e a chave visível fora da ``main`` é erro;
- no GitHub Actions a origem do cadastro é obrigatória em toda CLI que o lê.

As marcas, o repositório e a chave aqui são inventados. Nenhum teste fala com o repositório privado de verdade.
"""

from __future__ import annotations

import base64
import hashlib
import io
import json
import os
import runpy
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path
from types import SimpleNamespace

import geo_falso as falso
import pytest
from test_geo_banco import AMBIENTE
from test_geo_cadastro_origens import NenhumaChamada

from motim_crawler.geo import __main__ as cli
from motim_crawler.geo import alfinete, banco, classificar_rodada, config, historico_banco
from motim_crawler.geo.alfinete import Alfinete, ErroAlfinete, ler_alfinete
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, VARIAVEL_CADASTRO, pastas_do_cadastro
from motim_crawler.geo.pool import LISTA_DE_MARCAS, ErroPool, posicoes

REPOSITORIO = "dono-inventado/cadastro-de-teste"
COMMIT = "abcdef0123456789abcdef0123456789abcdef01"
OUTRO_COMMIT = "1111111111111111111111111111111111111111"
CHAVE = "-----BEGIN OPENSSH PRIVATE KEY-----\nchave-de-mentira-so-para-teste\n-----END OPENSSH PRIVATE KEY-----"
MAIN = "refs/heads/main"
# Slugs que não aparecem em nenhuma palavra das mensagens: achar um deles numa mensagem é achar o nome da marca.
PUBLICA = "graviola"
PRIVADAS = ("cajarana", "pitombeira")


def _pool(slug: str) -> str:
    return falso.POOL_ACME.replace('slug = "acme"', f'slug = "{slug}"').replace('id = "acme-', f'id = "{slug}-')


def _arquivos_do_cadastro(marcas=PRIVADAS, lista=None) -> dict[str, str]:
    arquivos = {f"{slug}.toml": _pool(slug) for slug in marcas}
    arquivos[LISTA_DE_MARCAS] = f"marcas = {json.dumps(list(marcas if lista is None else lista))}\n"
    return arquivos


class GitFalso:
    """O git da busca: anota cada chamada e o que havia no disco naquele instante, e entrega os arquivos no checkout.

    ``falha``: o nome do passo (init, fetch, checkout, rev-parse) com o código e o texto que o git escreveria.
    ``antes``: o que o fetch escreve nas primeiras chamadas, uma por item, antes de passar a dar certo.
    ``levanta``: o nome do passo com a exceção que ele levanta (a interrupção no meio da busca).
    """

    def __init__(self, arquivos: dict[str, str] | None = None, *, lido: str = COMMIT,
                 falha: dict[str, tuple[int, str]] | None = None, avisos: str = "",
                 antes: list[tuple[int, str]] | None = None, levanta: dict[str, BaseException] | None = None) -> None:
        self.arquivos = _arquivos_do_cadastro() if arquivos is None else arquivos
        self.lido, self.falha, self.avisos = lido, falha or {}, avisos
        self.antes, self.levanta = list(antes or []), levanta or {}
        self.chamadas: list[tuple[str, ...]] = []
        self.ambientes: list[dict[str, str]] = []
        self.chave_no_disco: list[str] = []
        self.modo_da_chave: list[int] = []
        self.hosts_no_disco: list[str] = []

    def __call__(self, argumentos, ambiente) -> tuple[int, str, str]:
        argumentos = tuple(argumentos)
        self.chamadas.append(argumentos)
        self.ambientes.append(dict(ambiente))
        ssh = ambiente["GIT_SSH_COMMAND"]
        arquivo_da_chave = Path(ssh.split('-i "')[1].split('"')[0])
        self.chave_no_disco.append(arquivo_da_chave.read_text(encoding="utf-8"))
        self.modo_da_chave.append(stat.S_IMODE(arquivo_da_chave.stat().st_mode))
        self.hosts_no_disco.append(Path(ssh.split('UserKnownHostsFile="')[1].split('"')[0]).read_text(encoding="utf-8"))
        passo = next(p for p in ("init", "fetch", "checkout", "rev-parse") if p in argumentos)
        if passo in self.falha:
            codigo, escrito = self.falha[passo]
            return codigo, "", escrito
        if passo == "fetch" and self.antes:
            codigo, escrito = self.antes.pop(0)
            return codigo, "", escrito
        if passo == "init":
            (Path(argumentos[-1]) / ".git").mkdir(parents=True)
            (Path(argumentos[-1]) / ".git" / "HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")
        elif passo == "checkout":
            for nome, texto in self.arquivos.items():
                arquivo = Path(argumentos[1]) / nome
                arquivo.parent.mkdir(parents=True, exist_ok=True)
                arquivo.write_text(texto, encoding="utf-8")
        if passo in self.levanta:
            # Depois de escrever: a interrupção chega com a pasta e, no checkout, com os arquivos no disco.
            raise self.levanta[passo]
        if passo == "rev-parse":
            return 0, f"{self.lido}\n", self.avisos
        return 0, "", self.avisos

    @property
    def passos(self) -> list[str]:
        return [next(p for p in ("init", "fetch", "checkout", "rev-parse") if p in c) for c in self.chamadas]


@pytest.fixture(autouse=True)
def esperas(monkeypatch) -> list[float]:
    """As esperas entre as tentativas da busca, anotadas no lugar de dormir.

    Troca o ``time`` só dentro do alfinete. Trocar ``time.sleep`` valeria para o Python inteiro: no Linux, o
    ``subprocess`` dorme com ele enquanto espera um git com prazo, e essas esperas entrariam na lista.
    """
    anotadas: list[float] = []
    monkeypatch.setattr(alfinete, "time", SimpleNamespace(sleep=anotadas.append))
    return anotadas


def test_so_a_espera_da_busca_e_anotada(esperas):
    # O sleep de outro módulo (o do subprocess, no Linux) dorme de verdade e fica fora da lista.
    time.sleep(0)
    assert esperas == []
    alfinete.time.sleep(5)
    assert esperas == [5]


@pytest.fixture
def publica(tmp_path: Path, monkeypatch) -> Path:
    """A pasta pública, com uma marca, no lugar de ``config/geo``."""
    pasta = tmp_path / "config" / "geo"
    falso.escrever_pool(pasta, PUBLICA, _pool(PUBLICA))
    shutil.copy(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml", pasta / "tipos_de_fonte.toml")
    monkeypatch.setattr(config, "PASTA_POOLS_PADRAO", pasta)
    return pasta


def _alfinetar(tmp_path: Path, monkeypatch, texto: str) -> Path:
    arquivo = tmp_path / "config" / "geo-cadastro.toml"
    arquivo.parent.mkdir(parents=True, exist_ok=True)
    arquivo.write_text(texto, encoding="utf-8")
    monkeypatch.setattr(config, "CAMINHO_ALFINETE", arquivo)
    return arquivo


@pytest.fixture
def com_alfinete(tmp_path: Path, monkeypatch) -> Path:
    return _alfinetar(tmp_path, monkeypatch, f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\n')


@pytest.fixture
def sem_alfinete(tmp_path: Path, monkeypatch) -> Path:
    return _alfinetar(tmp_path, monkeypatch, 'repositorio = ""\ncommit = ""\n')


def _rodar(destino: Path, git: GitFalso | None = None, **ambiente: str):
    saida, erro = io.StringIO(), io.StringIO()
    git = git if git is not None else GitFalso()
    codigo = alfinete.main(["--destino", str(destino)], ambiente=ambiente, saida=saida, erro=erro, git=git)
    return codigo, saida.getvalue(), erro.getvalue(), git


def _sem_nome(texto: str) -> None:
    for slug in (PUBLICA, *PRIVADAS):
        assert slug not in texto, texto
    assert "chave-de-mentira" not in texto and "OPENSSH" not in texto, texto


# --- o arquivo do alfinete -----------------------------------------------------------------------------------------


def test_o_alfinete_do_repositorio_e_lido(tmp_path: Path):
    # O arquivo de verdade: vazio (não há cadastro privado) ou um repositório com o commit inteiro.
    lido = ler_alfinete(config.CAMINHO_ALFINETE)
    assert lido is None or (lido.repositorio and len(lido.commit) == 40)
    assert config.CAMINHO_ALFINETE == PASTA_POOLS_PADRAO.parent / "geo-cadastro.toml"
    # Fora de config/geo: lá dentro, a árvore do cadastro público mudaria a cada troca de alfinete.
    assert config.CAMINHO_ALFINETE.parent != PASTA_POOLS_PADRAO


def test_alfinete_vazio_e_alfinete_inteiro(tmp_path: Path):
    arquivo = tmp_path / "alfinete.toml"
    arquivo.write_text('repositorio = ""\ncommit = ""\n', encoding="utf-8")
    assert ler_alfinete(arquivo) is None
    arquivo.write_text(f'# comentário\nrepositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\n', encoding="utf-8")
    assert ler_alfinete(arquivo) == Alfinete(REPOSITORIO, COMMIT)
    assert ler_alfinete(str(arquivo)) == Alfinete(REPOSITORIO, COMMIT)


@pytest.mark.parametrize(("texto", "trecho"), [
    (f'repositorio = "{REPOSITORIO}"\n', "fora do formato"),                                   # falta o commit
    (f'commit = "{COMMIT}"\n', "fora do formato"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\nramo = "main"\n', "fora do formato"),  # chave a mais
    (f'repositorio = "{REPOSITORIO}"\ncommit = 123\n', "fora do formato"),
    (f'repositorio = ["{REPOSITORIO}"]\ncommit = "{COMMIT}"\n', "fora do formato"),
    (f'[cadastro]\nrepositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\n', "fora do formato"),
    # Um vazio e o outro não: nunca "sem cadastro privado" por engano.
    (f'repositorio = ""\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = ""\n', "commit precisa ter os 40"),
    # O commit inteiro, e nada que um push no repositório privado consiga mover.
    (f'repositorio = "{REPOSITORIO}"\ncommit = "main"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "v1.0"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT[:12]}"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT[:39]}"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}0"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT.upper()}"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = " {COMMIT}"\n', "commit precisa ter os 40"),
    (f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}\\n"\n', "commit precisa ter os 40"),
    (f'repositorio = "cadastro-de-teste"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "{REPOSITORIO}.git"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "{REPOSITORIO}/x"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "dono inventado/x"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "git@github.com:{REPOSITORIO}"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "https://github.com/{REPOSITORIO}"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "-dono/x"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    (f'repositorio = "dono/x --upload-pack=y"\ncommit = "{COMMIT}"\n', "repositorio fora do formato"),
    ('repositorio = "sem fechar\n', "ilegível"),
])
def test_alfinete_fora_do_formato_e_recusado_sem_repetir_o_conteudo(tmp_path: Path, texto: str, trecho: str):
    arquivo = tmp_path / "alfinete.toml"
    arquivo.write_text(texto, encoding="utf-8")
    with pytest.raises(ErroAlfinete, match=trecho) as erro:
        ler_alfinete(arquivo)
    assert "cadastro-de-teste" not in str(erro.value) and COMMIT[:12] not in str(erro.value)
    assert str(tmp_path) not in str(erro.value)


def test_alfinete_ausente_ou_ilegivel(tmp_path: Path):
    with pytest.raises(ErroAlfinete, match="não encontrado"):
        ler_alfinete(tmp_path / "nao-existe.toml")
    arquivo = tmp_path / "alfinete.toml"
    arquivo.write_bytes(b'repositorio = "\xff\xfe"\n')
    with pytest.raises(ErroAlfinete, match="ilegível"):
        ler_alfinete(arquivo)
    with pytest.raises(ErroAlfinete, match="ilegível"):
        ler_alfinete(tmp_path)  # uma pasta no lugar do arquivo


# --- a busca -------------------------------------------------------------------------------------------------------


def test_a_busca_usa_so_o_repositorio_e_o_commit_do_alfinete(tmp_path: Path):
    destino, git = tmp_path / "temp" / "geo-cadastro", GitFalso()
    alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git,
                    ambiente={"PATH": "/usr/bin", "HOME": "/home/x", "MOTIM_ANTHROPIC_TOKEN": "sk-nao-vai",
                              alfinete.VARIAVEL_CHAVE: CHAVE, "GITHUB_TOKEN": "nao-vai"})
    onde = destino.as_posix()
    assert git.chamadas == [
        ("init", "--quiet", onde),
        ("-C", onde, "fetch", "--quiet", "--depth=1", "--no-tags", "--no-recurse-submodules",
         f"git@github.com:{REPOSITORIO}.git", COMMIT),
        ("-C", onde, "-c", "advice.detachedHead=false", "-c", "core.symlinks=false", "checkout", "--quiet", "--detach",
         "FETCH_HEAD"),
        ("-C", onde, "rev-parse", "--verify", "HEAD"),
    ]
    # Os arquivos ficam, o .git não: nada do histórico do repositório privado sobra no runner.
    assert sorted(p.name for p in destino.iterdir()) == ["cadastro.toml", "cajarana.toml", "pitombeira.toml"]
    # Ao lado do destino não sobra a pasta da chave.
    assert [p.name for p in destino.parent.iterdir()] == ["geo-cadastro"]
    # Enquanto o git rodava: a chave inteira, com quebra de linha no fim, e a identidade do github.com fixada.
    assert set(git.chave_no_disco) == {CHAVE + "\n"}
    assert set(git.hosts_no_disco) == {"".join(f"{l}\n" for l in alfinete.HOSTS_DO_GITHUB)}
    if sys.platform != "win32":
        assert set(git.modo_da_chave) == {0o600}
    for ambiente in git.ambientes:
        # O git recebe o mínimo: nem a chave em variável, nem segredo nenhum do passo.
        assert set(ambiente) == {"PATH", "HOME", "GIT_SSH_COMMAND", "GIT_TERMINAL_PROMPT", "GIT_CONFIG_NOSYSTEM",
                                 "GIT_CONFIG_GLOBAL", "LC_ALL", "LANG"}
        assert ambiente["GIT_TERMINAL_PROMPT"] == "0" and ambiente["GIT_CONFIG_NOSYSTEM"] == "1"
        ssh = ambiente["GIT_SSH_COMMAND"]
        for opcao in ("-F /dev/null", "-o IdentitiesOnly=yes", "-o IdentityAgent=none", "-o BatchMode=yes",
                      "-o StrictHostKeyChecking=yes", "-o GlobalKnownHostsFile=/dev/null"):
            assert opcao in ssh, opcao
        assert "chave-de-mentira" not in ssh


# As impressões digitais SHA256 das chaves do github.com, como o GitHub as publica ("GitHub's SSH key fingerprints",
# na documentação dele). É a segunda escrita das mesmas três chaves: um caractere trocado em HOSTS_DO_GITHUB muda a
# impressão.
IMPRESSOES_DO_GITHUB = {
    "ssh-ed25519": "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU",
    "ecdsa-sha2-nistp256": "SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM",
    "ssh-rsa": "SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s",
}


def test_as_chaves_do_github_fixadas_sao_as_tres_do_github_com():
    assert len(alfinete.HOSTS_DO_GITHUB) == 3
    assert [l.split()[:2] for l in alfinete.HOSTS_DO_GITHUB] == [
        ["github.com", "ssh-ed25519"], ["github.com", "ecdsa-sha2-nistp256"], ["github.com", "ssh-rsa"]]
    impressoes = {}
    for linha in alfinete.HOSTS_DO_GITHUB:
        # Três campos, sem comentário no fim: o que o ssh lê é exatamente o que a impressão confere.
        _, tipo, chave = linha.split(" ")
        resumo = hashlib.sha256(base64.b64decode(chave, validate=True)).digest()
        impressoes[tipo] = "SHA256:" + base64.b64encode(resumo).decode("ascii").rstrip("=")
    assert impressoes == IMPRESSOES_DO_GITHUB


@pytest.mark.parametrize("passo", ["init", "fetch", "checkout"])
@pytest.mark.parametrize(("escrito", "causa"), [
    ("git@github.com: Permission denied (publickey).", "a chave de leitura foi recusada"),
    ("ERROR: Repository not found.\nfatal: Could not read from remote repository.",
     "o repositório do cadastro não foi achado com esta chave"),
    ("fatal: remote error: upload-pack: not our ref " + COMMIT, "o commit do alfinete não está no repositório do cadastro"),
    ("fatal: couldn't find remote ref " + COMMIT, "o commit do alfinete não está no repositório do cadastro"),
    ("Host key verification failed.", "a identidade do github.com não bateu com a fixada"),
    ("ssh: Could not resolve hostname github.com", "o github.com não respondeu"),
    # O que o git diria com um nome de arquivo, ou o assunto de um commit: fica fora da mensagem.
    ("error: unable to create file cajarana.toml: Filename too long", "o git terminou com o código 128"),
    ("HEAD is now at abcdef0 entra a pitombeira", "o git terminou com o código 128"),
    ("", "o git terminou com o código 128"),
])
def test_falha_do_git_vira_causa_fixa_e_nao_sobra_nada(tmp_path: Path, passo: str, escrito: str, causa: str):
    destino, git = tmp_path / "temp" / "geo-cadastro", GitFalso(falha={passo: (128, escrito)})
    with pytest.raises(ErroAlfinete) as erro:
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert str(erro.value) == f"o cadastro das marcas não foi buscado: {causa}"
    _sem_nome(str(erro.value))
    assert git.passos[-1] == passo and "rev-parse" not in git.passos
    # Nem a pasta do cadastro, nem a da chave.
    assert list(destino.parent.iterdir()) == []


# O que o ssh e o git escrevem quando a rede falha, e a causa fixa de cada um.
DE_REDE = [
    ("ssh: Could not resolve hostname github.com: Temporary failure in name resolution", "o github.com não respondeu"),
    ("ssh: connect to host github.com port 22: Connection timed out", "o github.com não respondeu"),
    ("ssh: connect to host github.com port 22: Connection refused", "o github.com não respondeu"),
    ("ssh: connect to host github.com port 22: Network is unreachable", "o github.com não respondeu"),
    ("ssh: connect to host github.com port 22: No route to host", "o github.com não respondeu"),
    ("Connection reset by 140.82.112.3 port 22", "a conexão com o github.com caiu"),
    ("kex_exchange_identification: Connection closed by remote host", "a conexão com o github.com caiu"),
    ("fatal: the remote end hung up unexpectedly", "a conexão com o github.com caiu"),
    # A queda com o download já começado: cada texto sozinho, porque o que vem junto muda com o ponto da queda.
    ("Connection to github.com closed by remote host.\nfatal: Could not read from remote repository.",
     "a conexão com o github.com caiu"),
    ("fetch-pack: unexpected disconnect while reading sideband packet\nfatal: protocol error: bad pack header",
     "a conexão com o github.com caiu"),
    ("fatal: early EOF\nfatal: unpack-objects failed", "a conexão com o github.com caiu"),
]


@pytest.mark.parametrize(("escrito", "causa"), DE_REDE)
def test_falha_de_rede_no_fetch_e_tentada_de_novo_e_a_busca_fecha(tmp_path: Path, esperas, escrito: str, causa: str):
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(antes=[(128, escrito), (128, escrito)])
    assert alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={}) == 3
    # O init e o checkout rodam uma vez só; só o fetch se repete, na mesma pasta e com a mesma chave.
    assert git.passos == ["init", "fetch", "fetch", "fetch", "checkout", "rev-parse"]
    assert esperas == list(alfinete.ESPERAS_DA_BUSCA) == [5, 20]
    assert len(set(git.chave_no_disco)) == 1 and git.chamadas[1] == git.chamadas[2] == git.chamadas[3]
    assert sorted(p.name for p in destino.iterdir()) == sorted(_arquivos_do_cadastro())
    assert [p.name for p in destino.parent.iterdir()] == ["geo-cadastro"]


def test_a_busca_que_da_certo_de_primeira_nao_espera(tmp_path: Path, esperas):
    destino = tmp_path / "temp" / "geo-cadastro"
    assert alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=GitFalso(), ambiente={}) == 1
    assert esperas == []


@pytest.mark.parametrize(("escrito", "causa"), DE_REDE)
def test_falha_de_rede_que_nao_passa_para_na_ultima_tentativa(tmp_path: Path, esperas, escrito: str, causa: str):
    assert alfinete.TENTATIVAS_DA_BUSCA == 3 and len(alfinete.ESPERAS_DA_BUSCA) == alfinete.TENTATIVAS_DA_BUSCA - 1
    destino, git = tmp_path / "temp" / "geo-cadastro", GitFalso(falha={"fetch": (128, escrito)})
    with pytest.raises(ErroAlfinete) as erro:
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert str(erro.value) == f"o cadastro das marcas não foi buscado: {causa}"
    assert git.passos == ["init", "fetch", "fetch", "fetch"] and esperas == [5, 20]
    assert list(destino.parent.iterdir()) == []


@pytest.mark.parametrize("escrito", [
    "git@github.com: Permission denied (publickey).",
    "ERROR: Repository not found.\nfatal: Could not read from remote repository.",
    # A recusa do GitHub que também derruba a conexão: vale a causa dela, que vem antes na lista.
    "fatal: remote error: upload-pack: not our ref " + COMMIT + "\nfatal: the remote end hung up unexpectedly",
    "Host key verification failed.\nfatal: Could not read from remote repository.",
    "git@github.com: Permission denied (publickey).\nConnection to github.com closed by remote host.",
    "fatal: remote error: upload-pack: not our ref " + COMMIT + "\nfetch-pack: unexpected disconnect\nfatal: early EOF",
    "error: qualquer outra coisa",
    "",
])
def test_falha_que_nao_e_de_rede_nao_e_tentada_de_novo(tmp_path: Path, esperas, escrito: str):
    destino, git = tmp_path / "temp" / "geo-cadastro", GitFalso(falha={"fetch": (128, escrito)})
    with pytest.raises(ErroAlfinete) as erro:
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert "não respondeu" not in str(erro.value) and "caiu" not in str(erro.value)
    assert git.passos == ["init", "fetch"] and esperas == []


@pytest.mark.parametrize("passo", ["init", "checkout"])
def test_so_o_fetch_e_tentado_de_novo(tmp_path: Path, esperas, passo: str):
    # O init e o checkout não falam com a rede: o mesmo texto neles não vale outra tentativa.
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(falha={passo: (128, "ssh: connect to host github.com port 22: Connection timed out")})
    with pytest.raises(ErroAlfinete, match="o github.com não respondeu"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert git.passos.count(passo) == 1 and git.passos[-1] == passo and esperas == []


@pytest.mark.parametrize("passo", ["init", "fetch", "checkout", "rev-parse"])
@pytest.mark.parametrize("interrupcao", [KeyboardInterrupt, SystemExit, RecursionError])
def test_interrupcao_no_meio_da_busca_nao_deixa_chave_nem_cadastro(tmp_path: Path, passo: str, interrupcao):
    # A interrupção que chega ao Python no meio da busca: nem a pasta do cadastro, já com os arquivos no checkout, nem a
    # da chave.
    destino, git = tmp_path / "temp" / "geo-cadastro", GitFalso(levanta={passo: interrupcao()})
    with pytest.raises(interrupcao):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert git.passos[-1] == passo
    assert list(destino.parent.iterdir()) == []


@pytest.mark.parametrize("lido", [OUTRO_COMMIT, COMMIT[:12], "", COMMIT + "\n" + OUTRO_COMMIT])
def test_commit_lido_diferente_do_alfinete_e_recusado(tmp_path: Path, lido: str):
    destino = tmp_path / "temp" / "geo-cadastro"
    with pytest.raises(ErroAlfinete, match="o commit lido não é o do alfinete"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=GitFalso(lido=lido), ambiente={})
    assert list(destino.parent.iterdir()) == []
    with pytest.raises(ErroAlfinete, match="o commit lido não é o do alfinete"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino,
                        git=GitFalso(falha={"rev-parse": (1, COMMIT)}), ambiente={})
    assert list(destino.parent.iterdir()) == []
    # O commit certo só nos avisos não vale: o que conta é a saída do rev-parse.
    with pytest.raises(ErroAlfinete, match="o commit lido não é o do alfinete"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=GitFalso(lido="", avisos=COMMIT + "\n"),
                        ambiente={})
    assert list(destino.parent.iterdir()) == []


def test_aviso_do_git_no_erro_nao_reprova_a_busca_certa(tmp_path: Path):
    # O git escreve avisos no erro mesmo quando dá certo (dono da pasta, versão do protocolo): só a saída é o commit.
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(avisos="warning: aviso qualquer do git\nhint: outra linha\n")
    alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    assert git.passos == ["init", "fetch", "checkout", "rev-parse"]
    assert sorted(p.name for p in destino.iterdir()) == sorted({n.split("/")[0] for n in _arquivos_do_cadastro()})


def test_destino_que_ja_existe_e_recusado_antes_do_git(tmp_path: Path):
    destino, git = tmp_path / "geo-cadastro", GitFalso()
    destino.mkdir()
    (destino / "de-antes.toml").write_text("x = 1\n", encoding="utf-8")
    with pytest.raises(ErroAlfinete, match="já existe"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, git=git, ambiente={})
    # Nada foi chamado, e o que estava lá não é apagado: não é desta execução.
    assert git.chamadas == [] and [p.name for p in destino.iterdir()] == ["de-antes.toml"]
    assert [p.name for p in tmp_path.iterdir()] == ["geo-cadastro"]


def test_sem_git_na_maquina_a_busca_falha_fechada(tmp_path: Path, monkeypatch):
    def sem_git(*_, **__):
        raise FileNotFoundError("git")
    monkeypatch.setattr(subprocess, "run", sem_git)
    destino = tmp_path / "temp" / "geo-cadastro"
    with pytest.raises(ErroAlfinete, match="o git terminou com o código 127"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, ambiente={})
    assert list(destino.parent.iterdir()) == []


def test_git_que_demora_demais_falha_fechada(tmp_path: Path, monkeypatch, esperas):
    prazos = []

    def demora(comando, **opcoes):
        prazos.append(opcoes["timeout"])
        raise subprocess.TimeoutExpired(comando, opcoes["timeout"])
    monkeypatch.setattr(subprocess, "run", demora)
    destino = tmp_path / "temp" / "geo-cadastro"
    with pytest.raises(ErroAlfinete, match="o github.com não respondeu"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, ambiente={})
    assert list(destino.parent.iterdir()) == []
    # O prazo vai ao git de verdade: sem ele, um git parado seguraria o job até o tempo limite do job.
    assert prazos == [alfinete.PRAZO_GIT] == [120] and esperas == []


def test_o_git_de_verdade_recebe_prazo_e_nao_le_o_terminal_e_o_fetch_parado_e_tentado_de_novo(tmp_path: Path,
                                                                                               monkeypatch, esperas):
    chamadas = []

    def roda(comando, **opcoes):
        chamadas.append((comando[0], next(p for p in ("init", "fetch") if p in comando), opcoes))
        if "fetch" in comando:
            raise subprocess.TimeoutExpired(comando, opcoes["timeout"])
        Path(comando[-1]).mkdir(parents=True)
        return subprocess.CompletedProcess(comando, 0, b"", b"")
    monkeypatch.setattr(subprocess, "run", roda)
    destino = tmp_path / "temp" / "geo-cadastro"
    with pytest.raises(ErroAlfinete, match="o github.com não respondeu"):
        alfinete.buscar(Alfinete(REPOSITORIO, COMMIT), CHAVE, destino, ambiente={})
    assert [(c[0], c[1]) for c in chamadas] == [("git", "init"), *[("git", "fetch")] * alfinete.TENTATIVAS_DA_BUSCA]
    for _, _, opcoes in chamadas:
        assert opcoes["timeout"] == alfinete.PRAZO_GIT and opcoes["stdin"] == subprocess.DEVNULL
        assert opcoes["capture_output"] is True and opcoes["check"] is False
    assert esperas == [5, 20] and list(destino.parent.iterdir()) == []


_GIT = shutil.which("git")


@pytest.mark.skipif(_GIT is None, reason="sem git")
def test_com_o_git_de_verdade_a_sequencia_busca_um_commit_que_nao_e_a_ponta(tmp_path: Path):
    """O dublê do git aceita qualquer sequência; este roda a de verdade, contra um repositório local.

    Só o endereço é trocado (o de verdade é por SSH). O commit do alfinete é o primeiro, e a branch já está no segundo:
    é o caso de toda execução entre um push no repositório privado e o merge do alfinete novo.
    """
    origem = tmp_path / "origem"
    origem.mkdir()

    def no_origem(*argumentos: str) -> str:
        feito = subprocess.run([_GIT, "-C", str(origem), "-c", "user.name=Teste", "-c", "user.email=teste@example.com",
                                "-c", "commit.gpgsign=false", *argumentos], capture_output=True, text=True, check=True)
        return feito.stdout.strip()

    no_origem("init", "--quiet", "--initial-branch=main")
    no_origem("config", "uploadpack.allowAnySHA1InWant", "true")
    for nome, texto in _arquivos_do_cadastro(("cajarana",)).items():
        (origem / nome).write_text(texto, encoding="utf-8")
    no_origem("add", "-A")
    no_origem("commit", "--quiet", "-m", "primeiro")
    primeiro = no_origem("rev-parse", "HEAD")
    for nome, texto in _arquivos_do_cadastro(PRIVADAS).items():
        (origem / nome).write_text(texto, encoding="utf-8")
    no_origem("add", "-A")
    no_origem("commit", "--quiet", "-m", "segundo")
    assert no_origem("rev-parse", "HEAD") != primeiro

    vistos = []

    def git_local(argumentos, ambiente):
        trocados = [origem.as_posix() if a == f"git@github.com:{REPOSITORIO}.git" else a for a in argumentos]
        codigo, saida, avisos = alfinete._git_do_sistema(trocados, ambiente)
        vistos.append((trocados, codigo, saida + avisos))
        return codigo, saida, avisos

    destino = tmp_path / "temp" / "geo-cadastro"
    alfinete.buscar(Alfinete(REPOSITORIO, primeiro), CHAVE, destino, git=git_local, ambiente=os.environ)
    assert [codigo for _, codigo, _ in vistos] == [0, 0, 0, 0], vistos
    # Os arquivos do primeiro commit, e só eles: a segunda marca entrou depois do alfinete.
    assert sorted(p.name for p in destino.iterdir()) == ["cadastro.toml", "cajarana.toml"]
    assert [p.name for p in destino.parent.iterdir()] == ["geo-cadastro"]
    # Com outro commit no alfinete, que o repositório não tem, nada fica.
    outro = tmp_path / "temp" / "outro"
    with pytest.raises(ErroAlfinete, match="não foi buscado"):
        alfinete.buscar(Alfinete(REPOSITORIO, OUTRO_COMMIT), CHAVE, outro, git=git_local, ambiente=os.environ)
    assert [p.name for p in destino.parent.iterdir()] == ["geo-cadastro"]


@pytest.mark.skipif(_GIT is None, reason="sem git")
def test_a_trava_do_fetch_morto_pelo_prazo_nao_para_a_tentativa_seguinte(tmp_path: Path, esperas):
    """O git morto no meio do download deixa ``.git/shallow.lock``, e o git de verdade recusa o fetch que a encontra.

    A primeira tentativa só deixa a trava e devolve o que o prazo devolve; a segunda é o git de verdade.
    """
    origem = tmp_path / "origem"
    origem.mkdir()

    def no_origem(*argumentos: str) -> str:
        feito = subprocess.run([_GIT, "-C", str(origem), "-c", "user.name=Teste", "-c", "user.email=teste@example.com",
                                "-c", "commit.gpgsign=false", *argumentos], capture_output=True, text=True, check=True)
        return feito.stdout.strip()

    no_origem("init", "--quiet", "--initial-branch=main")
    for nome, texto in _arquivos_do_cadastro(("cajarana",)).items():
        (origem / nome).write_text(texto, encoding="utf-8")
    no_origem("add", "-A")
    no_origem("commit", "--quiet", "-m", "primeiro")
    commit = no_origem("rev-parse", "HEAD")
    destino, buscas = tmp_path / "temp" / "geo-cadastro", []

    def git_local(argumentos, ambiente):
        trocados = [origem.as_uri() if a == f"git@github.com:{REPOSITORIO}.git" else a for a in argumentos]
        if "fetch" not in argumentos:
            return alfinete._git_do_sistema(trocados, ambiente)
        if not buscas:
            (destino / ".git" / "shallow.lock").write_text("", encoding="utf-8")
            # O git de verdade para na trava: é o que a tentativa seguinte veria sem a limpeza.
            codigo, _, avisos = alfinete._git_do_sistema(trocados, ambiente)
            assert codigo == 128 and "shallow.lock" in avisos, avisos
            buscas.append(124)
            return 124, "", "connection timed out"
        codigo, saida, avisos = alfinete._git_do_sistema(trocados, ambiente)
        buscas.append(codigo)
        return codigo, saida, avisos

    assert alfinete.buscar(Alfinete(REPOSITORIO, commit), CHAVE, destino, git=git_local, ambiente=os.environ) == 2
    assert buscas == [124, 0] and esperas == [5]
    assert sorted(p.name for p in destino.iterdir()) == ["cadastro.toml", "cajarana.toml"]
    assert [p.name for p in destino.parent.iterdir()] == ["geo-cadastro"]


# --- o passo "cadastro": de onde vem a pasta a mais ---------------------------------------------------------------


def test_na_main_com_alfinete_e_chave_busca_e_confere(tmp_path: Path, publica: Path, com_alfinete: Path):
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, git = _rodar(destino, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, erro) == (0, "")
    assert saida == f"cadastro das marcas: 1 em config/geo e 2 no cadastro privado (commit {COMMIT[:12]} do alfinete)\n"
    _sem_nome(saida)
    assert git.passos == ["init", "fetch", "checkout", "rev-parse"]
    assert posicoes((publica, destino)) == {"cajarana": 1, "graviola": 2, "pitombeira": 3}


@pytest.mark.parametrize("chave", ["", CHAVE])
def test_alfinete_vazio_nasce_a_lista_vazia_e_o_git_nem_roda(tmp_path: Path, publica: Path, sem_alfinete: Path, chave):
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, git = _rodar(destino, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: chave})
    assert (codigo, erro, git.chamadas) == (0, "", [])
    assert saida == ("cadastro das marcas: 1 em config/geo e 0 no cadastro privado (alfinete vazio, não há cadastro "
                     "privado)\n")
    assert {p.name: p.read_text(encoding="utf-8") for p in destino.iterdir()} == {"cadastro.toml": "marcas = []\n"}
    assert posicoes((publica, destino)) == {"graviola": 1}


@pytest.mark.parametrize("ramo", ["refs/heads/ensaio", "refs/heads/main2", "refs/heads/feat/main", "refs/tags/main",
                                  "main", "refs/heads/MAIN", "", " refs/heads/main"])
def test_fora_da_main_o_cadastro_privado_nao_e_lido(tmp_path: Path, publica: Path, com_alfinete: Path, ramo: str):
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, git = _rodar(destino, GITHUB_REF=ramo)
    assert (codigo, git.chamadas) == (0, [])
    assert saida == ("cadastro das marcas: 1 em config/geo e 0 no cadastro privado (fora da main o cadastro privado não "
                     "é lido)\n")
    assert erro == ("::warning::Execução fora da main: o cadastro privado não é lido, e só as marcas de config/geo "
                    "rodam.\n")
    assert [p.name for p in destino.iterdir()] == ["cadastro.toml"]


@pytest.mark.parametrize("vazio", [False, True])
def test_a_chave_visivel_fora_da_main_e_erro(tmp_path: Path, publica: Path, monkeypatch, vazio: bool):
    # Com ou sem alfinete: fora da main a chave só aparece se o segredo estiver no nível do repositório, ou num
    # environment sem regra de branch. Qualquer branch a leria.
    _alfinetar(tmp_path, monkeypatch, 'repositorio = ""\ncommit = ""\n' if vazio
               else f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\n')
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, git = _rodar(destino, GITHUB_REF="refs/heads/ensaio", **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, saida, git.chamadas) == (1, "", [])
    assert "a chave de leitura do cadastro está visível fora da main" in erro
    _sem_nome(erro)
    assert not destino.exists()


@pytest.mark.parametrize("chave", ["", "   ", "\n"])
def test_na_main_com_alfinete_e_sem_chave_para_sem_cair_para_a_pasta_publica(tmp_path: Path, publica: Path,
                                                                              com_alfinete: Path, chave: str):
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, git = _rodar(destino, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: chave})
    assert (codigo, saida, git.chamadas) == (1, "", [])
    assert erro == "erro: falta a chave de leitura do cadastro (GEO_CADASTRO_CHAVE)\n"
    # A pasta não nasce: um passo seguinte que a achasse vazia rodaria só com a marca pública.
    assert not destino.exists()


def test_a_busca_que_precisou_de_outra_tentativa_diz_qual_no_log(tmp_path: Path, publica: Path, com_alfinete: Path,
                                                                 esperas):
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(antes=[(128, "ssh: connect to host github.com port 22: Connection timed out")])
    codigo, saida, erro, _ = _rodar(destino, git, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, erro) == (0, "")
    assert saida == ("cadastro das marcas: 1 em config/geo e 2 no cadastro privado "
                     f"(commit {COMMIT[:12]} do alfinete, na tentativa 2 da busca)\n")
    assert git.passos == ["init", "fetch", "fetch", "checkout", "rev-parse"] and esperas == [5]


def test_falha_de_rede_esgotada_na_main_sai_com_1_e_sem_pasta(tmp_path: Path, publica: Path, com_alfinete: Path, esperas):
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(falha={"fetch": (255, "kex_exchange_identification: Connection closed by remote host")})
    codigo, saida, erro, _ = _rodar(destino, git, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, saida) == (1, "")
    assert erro == "erro: o cadastro das marcas não foi buscado: a conexão com o github.com caiu\n"
    assert git.passos.count("fetch") == 3 and esperas == [5, 20] and list(destino.parent.iterdir()) == []


@pytest.mark.parametrize("interrupcao", [KeyboardInterrupt, RecursionError])
@pytest.mark.parametrize("origem", ["alfinete", "vazio"])
def test_conferencia_interrompida_nao_deixa_o_cadastro_no_disco(tmp_path: Path, publica: Path, monkeypatch, interrupcao,
                                                                origem: str):
    # A interrupção e o erro que ninguém previu, na conferência: a pasta a mais não fica para o passo seguinte.
    texto = f'repositorio = "{REPOSITORIO}"\ncommit = "{COMMIT}"\n' if origem == "alfinete" else 'repositorio = ""\ncommit = ""\n'
    _alfinetar(tmp_path, monkeypatch, texto)

    def interrompe(_):
        raise interrupcao()
    monkeypatch.setattr(alfinete, "conferir_cadastro", interrompe)
    destino = tmp_path / "temp" / "geo-cadastro"
    with pytest.raises(interrupcao):
        alfinete.preparar(destino, {"GITHUB_REF": MAIN, alfinete.VARIAVEL_CHAVE: CHAVE if origem == "alfinete" else ""},
                          io.StringIO(), git=GitFalso())
    assert not destino.exists() and list(destino.parent.iterdir()) == []


@pytest.mark.filterwarnings("ignore::RuntimeWarning")
def test_erro_nao_previsto_na_linha_de_comando_sai_sem_a_mensagem_da_excecao(tmp_path: Path, publica: Path,
                                                                             sem_alfinete: Path, monkeypatch, capsys):
    # ``python -m motim_crawler.geo.alfinete``, como o passo "cadastro" chama. O traceback do Python terminaria com a
    # mensagem da exceção, que pode trazer o nome de uma marca: o log é público.
    def explode(*_, **__):
        # Nenhum dos tipos que a leitura do alfinete já trata (OSError, texto ou TOML inválido).
        try:
            raise KeyError(PRIVADAS[0])
        except KeyError as exc:
            raise RuntimeError(f"negado em {PRIVADAS[1]}.toml") from exc
    monkeypatch.setattr(alfinete.tomllib, "loads", explode)
    monkeypatch.setattr(sys, "argv", ["alfinete", "--destino", str(tmp_path / "temp" / "geo-cadastro")])
    with pytest.raises(SystemExit) as fim:
        runpy.run_module("motim_crawler.geo.alfinete", run_name="__main__")
    assert fim.value.code == 1
    lido = capsys.readouterr()
    assert lido.out == ""
    assert lido.err.startswith("erro não previsto: RuntimeError, causada por KeyError (")
    assert "Traceback" not in lido.err and "negado" not in lido.err
    _sem_nome(lido.err)
    assert not (tmp_path / "temp" / "geo-cadastro").exists()


def test_busca_que_falha_na_main_sai_com_1_e_sem_pasta(tmp_path: Path, publica: Path, com_alfinete: Path):
    destino = tmp_path / "temp" / "geo-cadastro"
    git = GitFalso(falha={"fetch": (128, "git@github.com: Permission denied (publickey).")})
    codigo, saida, erro, _ = _rodar(destino, git, GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, saida) == (1, "")
    assert erro == "erro: o cadastro das marcas não foi buscado: a chave de leitura foi recusada\n"
    assert not destino.exists()


@pytest.mark.parametrize(("arquivos", "trecho"), [
    ({"cajarana.toml": _pool("cajarana")}, "sem a lista de marcas"),
    (_arquivos_do_cadastro(PRIVADAS, lista=("cajarana",)), "a lista de marcas não bate com os arquivos"),
    (_arquivos_do_cadastro(("cajarana",), lista=PRIVADAS), "a lista de marcas não bate com os arquivos"),
    (_arquivos_do_cadastro((PUBLICA,)), "marcas que já estão em outra pasta do cadastro"),
    ({**_arquivos_do_cadastro(()), LISTA_DE_MARCAS: "marcas = [\n"}, "lista de marcas ilegível"),
])
def test_cadastro_buscado_que_nao_fecha_sai_com_1(tmp_path: Path, publica: Path, com_alfinete: Path, arquivos, trecho):
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, erro, _ = _rodar(destino, GitFalso(arquivos), GITHUB_REF=MAIN, **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert (codigo, saida) == (1, "")
    assert "pasta 2 do cadastro" in erro and trecho in erro
    _sem_nome(erro)
    assert str(destino) not in erro and destino.as_posix() not in erro
    # Cadastro que não fecha não fica no runner, nem a pasta da chave.
    assert list(destino.parent.iterdir()) == []


def test_cadastro_privado_sem_marca_nenhuma_e_valido(tmp_path: Path, publica: Path, com_alfinete: Path):
    # O primeiro alfinete de verdade aponta para um commit com a lista vazia: é o ensaio da chave e dos environments.
    destino = tmp_path / "temp" / "geo-cadastro"
    codigo, saida, _, _ = _rodar(destino, GitFalso(_arquivos_do_cadastro(())), GITHUB_REF=MAIN,
                                 **{alfinete.VARIAVEL_CHAVE: CHAVE})
    assert codigo == 0
    assert saida == f"cadastro das marcas: 1 em config/geo e 0 no cadastro privado (commit {COMMIT[:12]} do alfinete)\n"


def test_alfinete_malformado_para_antes_de_tudo(tmp_path: Path, publica: Path, monkeypatch):
    _alfinetar(tmp_path, monkeypatch, f'repositorio = "{REPOSITORIO}"\ncommit = "main"\n')
    destino = tmp_path / "temp" / "geo-cadastro"
    for ambiente in ({"GITHUB_REF": MAIN, alfinete.VARIAVEL_CHAVE: CHAVE}, {"GITHUB_REF": "refs/heads/ensaio"}, {}):
        codigo, saida, erro, git = _rodar(destino, **ambiente)
        assert (codigo, saida, git.chamadas) == (1, "", [])
        assert erro == "erro: alfinete do cadastro: commit precisa ter os 40 caracteres, em minúsculas\n"
        assert not destino.exists()


def test_o_destino_e_absoluto_novo_e_fora_da_area_de_trabalho(tmp_path: Path, publica: Path, sem_alfinete: Path,
                                                             monkeypatch):
    area = tmp_path / "work" / "repo"
    area.mkdir(parents=True)
    for destino, trecho in ((area / "geo-cadastro", "não pode ficar dentro da área de trabalho"),
                            (area / "a" / ".." / "b" / "geo-cadastro", "não pode ficar dentro da área de trabalho"),
                            (area, "não pode ficar dentro da área de trabalho")):
        codigo, saida, erro, _ = _rodar(destino, GITHUB_REF=MAIN, GITHUB_WORKSPACE=str(area))
        assert (codigo, saida) == (1, "") and trecho in erro, erro
        assert not (destino / LISTA_DE_MARCAS).exists()
    monkeypatch.chdir(tmp_path)
    codigo, _, erro, _ = _rodar(Path("geo-cadastro"), GITHUB_REF=MAIN)
    assert codigo == 1 and "precisa ser um caminho absoluto" in erro
    assert not (tmp_path / "geo-cadastro").exists()
    # Fora da área de trabalho, ao lado dela, vale; e a segunda vez na mesma pasta é recusada.
    destino = tmp_path / "work" / "_temp" / "geo-cadastro"
    assert _rodar(destino, GITHUB_REF=MAIN, GITHUB_WORKSPACE=str(area))[0] == 0
    codigo, _, erro, _ = _rodar(destino, GITHUB_REF=MAIN, GITHUB_WORKSPACE=str(area))
    assert codigo == 1 and "já existe" in erro


def test_argumento_errado_sai_com_2():
    assert alfinete.main([], ambiente={}, saida=io.StringIO(), erro=io.StringIO()) == 2
    assert alfinete.main(["--destino"], ambiente={}, saida=io.StringIO(), erro=io.StringIO()) == 2


# --- no Actions, a origem do cadastro é obrigatória ---------------------------------------------------------------


def test_fora_do_actions_a_variavel_segue_opcional(tmp_path: Path, monkeypatch):
    monkeypatch.delenv("GITHUB_ACTIONS", raising=False)
    monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
    assert pastas_do_cadastro(tmp_path) == (tmp_path,)
    monkeypatch.setenv("GITHUB_ACTIONS", "false")
    assert pastas_do_cadastro(tmp_path) == (tmp_path,)


def test_no_actions_sem_a_origem_declarada_e_erro(tmp_path: Path, monkeypatch):
    monkeypatch.setenv("GITHUB_ACTIONS", "true")
    for valor in (None, "", "   "):
        if valor is None:
            monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
        else:
            monkeypatch.setenv(VARIAVEL_CADASTRO, valor)
        with pytest.raises(ErroPool, match="origem do cadastro não declarada"):
            pastas_do_cadastro(tmp_path)
    monkeypatch.setenv(VARIAVEL_CADASTRO, "geo-cadastro")
    with pytest.raises(ErroPool, match="caminho absoluto"):
        pastas_do_cadastro(tmp_path)
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(tmp_path / "geo-cadastro"))
    assert pastas_do_cadastro(tmp_path) == (tmp_path, tmp_path / "geo-cadastro")


_AMBIENTE_DO_BANCO = {**AMBIENTE, "GITHUB_SHA": COMMIT, "MAIN_SHA": COMMIT}


def _geo(*argumentos: str):
    return lambda transporte, saida, erro: cli.main(list(argumentos), transporte=transporte, saida=saida, erro=erro,
                                                    dormir=lambda _: None)


def _do_banco(modulo, *argumentos: str):
    return lambda transporte, saida, erro: modulo.main(list(argumentos), transporte=transporte, saida=saida, erro=erro,
                                                       ambiente=_AMBIENTE_DO_BANCO, dormir=lambda _: None)


@pytest.mark.parametrize("chamada", [
    _geo("rodada", "--dados", "saida_geo"),
    _geo("rodada", "--dados", "saida_geo", "--apply"),
    _geo("contar"),
    _geo("painel", "--dados", "historico_geo", "--posicao", "1", "--json", "painel.json"),
    _do_banco(banco, "--ja-coletadas"),
    _do_banco(banco, "--dados", "saida_geo"),
    _do_banco(banco, "--paineis", "paineis_geo"),
    _do_banco(historico_banco, "--destino", "historico_geo"),
    _do_banco(classificar_rodada, "classificar", "--dados", "saida_geo", "--apply"),
    _do_banco(classificar_rodada, "gravar", "--dados", "saida_geo"),
], ids=["dia", "pago", "contar", "painel", "ja-coletadas", "gravar", "paineis", "historico", "classificar", "rotulos"])
def test_no_actions_toda_linha_do_workflow_que_le_o_cadastro_para_sem_a_origem(tmp_path: Path, monkeypatch, chamada):
    # As mesmas linhas do geo-monitor.yml, sem a MOTIM_GEO_CADASTRO do passo: saem com 1, sem chamar IA nem banco, e
    # sem escrever nada. Com a pasta pública de verdade no lugar: é ela que rodaria sozinha se a regra não existisse.
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("GITHUB_ACTIONS", "true")
    monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
    monkeypatch.setenv("MOTIM_ANTHROPIC_TOKEN", falso.CHAVE_FALSA)
    # Há um arquivo de classificações: sem ele, o "rotulos" sairia verde antes de ler o cadastro.
    (tmp_path / "saida_geo" / "rodadas").mkdir(parents=True)
    (tmp_path / "saida_geo" / "rodadas" / "2026-12-23.classificacoes.jsonl").write_text("{}\n", encoding="utf-8")
    (tmp_path / "paineis_geo").mkdir()
    saida, erro, transporte = io.StringIO(), io.StringIO(), NenhumaChamada()
    assert chamada(transporte, saida, erro) == 1, (saida.getvalue(), erro.getvalue())
    assert "origem do cadastro não declarada: no Actions, MOTIM_GEO_CADASTRO é obrigatória" in erro.getvalue()
    assert transporte.chamadas == []
    assert not (tmp_path / "historico_geo").exists() and not (tmp_path / "painel.json").exists()
    assert not list((tmp_path / "paineis_geo").iterdir())
