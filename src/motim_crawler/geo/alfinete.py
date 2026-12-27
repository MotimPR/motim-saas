"""O alfinete do cadastro privado das marcas e a busca desse cadastro (MOT-538).

Este repositório é público. O cadastro de uma marca (pool, texto do painel e links) diz quem é cliente, quem são os
concorrentes e quais são as perguntas, então só o da marca da casa fica em ``config/geo``. O das outras fica num
repositório privado, com o mesmo formato e a lista de marcas (``cadastro.toml``, ver ``pool.py``).

``config/geo-cadastro.toml`` é o alfinete: o repositório e o commit de 40 caracteres que a produção lê. Só muda por PR
neste repositório, então um push no repositório privado não muda nada até o alfinete ser mergeado, e todos os jobs de uma
execução, e o "Re-run" de dias depois, leem o mesmo cadastro. Os dois campos vazios dizem que não há cadastro privado.

``python -m motim_crawler.geo.alfinete --destino <pasta>`` é o passo "cadastro" de cada job do ``geo-monitor.yml``. Ele
deixa em ``<pasta>`` a pasta a mais do cadastro e confere que o cadastro inteiro fecha (``pool.conferir_cadastro``). Os
passos seguintes declaram essa pasta em ``MOTIM_GEO_CADASTRO``:

- alfinete vazio: a pasta nasce com a lista vazia (``marcas = []``), e o monitor roda só com ``config/geo``;
- fora da ``main``: também a lista vazia, com aviso. A chave de leitura mora em environments presos à ``main``; se ela
  aparecer fora da ``main``, o passo para vermelho, porque o segredo está visível a qualquer branch;
- na ``main``, com alfinete: busca o commit com a chave de leitura (``GEO_CADASTRO_CHAVE``) e apaga o ``.git``.

Qualquer falha sai com 1 e nunca cai para "só a pasta pública". No ``conferir`` e no ``rodar`` isso é antes de qualquer
passo pago. No ``gravar`` a coleta já foi paga: se a busca falhar ali, nada vai ao banco, e o conserto é o "Re-run" do
job ``gravar`` antes da próxima execução. Por isso a busca tenta de novo quando a falha é de rede
(``TENTATIVAS_DA_BUSCA``), e só nesse caso: chave recusada, commit ausente ou identidade errada não mudam na segunda vez.

O que o git escreve não vai ao log, que é público: o assunto de um commit ou um nome de arquivo diria quem é cliente. A
mensagem daqui é fixa e diz só a causa. O commit do alfinete precisa estar numa branch do repositório privado: o GitHub
não garante a busca de um commit que ficou sem branch.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import tomllib
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TextIO

from motim_crawler.geo import config
from motim_crawler.geo.log_publico import executar, motivo_ilegivel
from motim_crawler.geo.pool import LISTA_DE_MARCAS, ErroPool, conferir_cadastro, posicoes

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO = 0, 1, 2
VARIAVEL_CHAVE = "GEO_CADASTRO_CHAVE"
RAMO_DA_PRODUCAO = "refs/heads/main"
LISTA_VAZIA = "marcas = []\n"
PRAZO_GIT = 120
# A busca na rede (o fetch) é tentada até este número de vezes, com estas esperas, em segundos, entre uma e outra.
TENTATIVAS_DA_BUSCA = 3
ESPERAS_DA_BUSCA = (5, 20)

_CHAVES = {"repositorio", "commit"}
_REPOSITORIO = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?/[A-Za-z0-9_.-]{1,100}")
_COMMIT = re.compile(r"[0-9a-f]{40}")

# As chaves públicas do github.com (https://api.github.com/meta, campo ssh_keys, lidas em 25/12/2026). Fixadas aqui para
# a busca não confiar no que a rede disser na hora. Se o GitHub trocar as dele, a busca falha fechada até esta lista ser
# atualizada.
HOSTS_DO_GITHUB = (
    "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl",
    "github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=",
    "github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=",
)

# O que o git e o ssh dizem em cada falha conhecida, e a causa que vai ao log. A ordem importa: a primeira que casa vale.
_CAUSAS = (
    ("host key verification failed", "a identidade do github.com não bateu com a fixada"),
    ("permission denied", "a chave de leitura foi recusada"),
    ("repository not found", "o repositório do cadastro não foi achado com esta chave"),
    ("not our ref", "o commit do alfinete não está no repositório do cadastro"),
    ("couldn't find remote ref", "o commit do alfinete não está no repositório do cadastro"),
    ("unadvertised object", "o commit do alfinete não está no repositório do cadastro"),
    ("could not resolve hostname", "o github.com não respondeu"),
    ("connection timed out", "o github.com não respondeu"),
    ("connection refused", "o github.com não respondeu"),
    ("network is unreachable", "o github.com não respondeu"),
    ("no route to host", "o github.com não respondeu"),
    ("connection reset", "a conexão com o github.com caiu"),
    ("connection closed by", "a conexão com o github.com caiu"),
    ("remote end hung up", "a conexão com o github.com caiu"),
    # A queda depois de o ssh entrar, com o download já começado.
    ("closed by remote host", "a conexão com o github.com caiu"),
    ("unexpected disconnect", "a conexão com o github.com caiu"),
    ("early eof", "a conexão com o github.com caiu"),
)
# As causas de rede, as únicas que valem outra tentativa. Ficam no fim de _CAUSAS: uma recusa do GitHub que também
# derruba a conexão ("not our ref" seguido de "remote end hung up") casa antes com a causa dela.
_DE_REDE = frozenset({"o github.com não respondeu", "a conexão com o github.com caiu"})

Git = Callable[[Sequence[str], Mapping[str, str]], tuple[int, str, str]]


class ErroAlfinete(ValueError):
    """Alfinete ausente ou fora do formato, ou cadastro que não pôde ser buscado. A mensagem não cita marca."""


@dataclass(frozen=True)
class Alfinete:
    repositorio: str
    commit: str


def ler_alfinete(caminho: Path | str) -> Alfinete | None:
    """O alfinete de ``caminho``, ou ``None`` quando os dois campos estão vazios (não há cadastro privado)."""
    try:
        dados = tomllib.loads(Path(caminho).read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroAlfinete("alfinete do cadastro não encontrado") from None
    except OSError as exc:
        raise ErroAlfinete(f"alfinete do cadastro ilegível: {type(exc).__name__}") from None
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroAlfinete(f"alfinete do cadastro ilegível: {motivo_ilegivel(exc)}") from None
    if set(dados) != _CHAVES or not all(isinstance(dados[c], str) for c in _CHAVES):
        raise ErroAlfinete("alfinete do cadastro fora do formato: só repositorio e commit, os dois em texto")
    repositorio, commit = dados["repositorio"], dados["commit"]
    if not repositorio and not commit:
        return None
    if not _REPOSITORIO.fullmatch(repositorio) or repositorio.endswith((".git", ".")):
        raise ErroAlfinete("alfinete do cadastro: repositorio fora do formato dono/nome")
    if not _COMMIT.fullmatch(commit):
        raise ErroAlfinete("alfinete do cadastro: commit precisa ter os 40 caracteres, em minúsculas")
    return Alfinete(repositorio, commit)


def _git_do_sistema(argumentos: Sequence[str], ambiente: Mapping[str, str]) -> tuple[int, str, str]:
    """Roda o git e devolve o código, a saída e os avisos (o que ele escreve no erro). Nada vai ao terminal."""
    try:
        feito = subprocess.run(["git", *argumentos], env=dict(ambiente), capture_output=True, timeout=PRAZO_GIT,
                               check=False, stdin=subprocess.DEVNULL)
    except FileNotFoundError:
        return 127, "", ""
    except subprocess.TimeoutExpired:
        return 124, "", "connection timed out"
    return feito.returncode, feito.stdout.decode("utf-8", "replace"), feito.stderr.decode("utf-8", "replace")


def _causa(codigo: int, escrito: str) -> str:
    texto = escrito.casefold()
    for trecho, causa in _CAUSAS:
        if trecho in texto:
            return causa
    return f"o git terminou com o código {codigo}"


def _apagar(pasta: Path) -> None:
    def soltar(funcao, caminho, _):
        # No Windows, os objetos do git ficam só para leitura.
        os.chmod(caminho, 0o700)
        funcao(caminho)
    shutil.rmtree(pasta, onexc=soltar)


def buscar(alfinete: Alfinete, chave: str, destino: Path, *, git: Git = _git_do_sistema,
           ambiente: Mapping[str, str] | None = None) -> int:
    """Deixa em ``destino`` os arquivos do commit do alfinete, sem o ``.git``. Falhou: ``destino`` não fica.

    A chave vai para um arquivo de uma pasta só do dono, ao lado de ``destino``, e some no fim, com erro ou sem. O git
    roda sem a configuração da máquina nem a do usuário, com a identidade do github.com fixada e sem perguntar nada.
    Devolve em que tentativa o fetch deu certo: só ele fala com a rede, e só a falha de rede é tentada de novo.
    """
    ambiente = os.environ if ambiente is None else ambiente
    destino = Path(destino)
    if destino.exists():
        raise ErroAlfinete("a pasta de destino do cadastro já existe")
    destino.parent.mkdir(parents=True, exist_ok=True)
    segredo = Path(tempfile.mkdtemp(prefix="geo-cadastro-", dir=destino.parent))
    try:
        os.chmod(segredo, 0o700)
        arquivo_da_chave, hosts, sem_config = segredo / "chave", segredo / "hosts", segredo / "gitconfig"
        descritor = os.open(arquivo_da_chave, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descritor, "w", encoding="utf-8", newline="\n") as arquivo:
            arquivo.write(chave.replace("\r\n", "\n").strip() + "\n")
        hosts.write_text("".join(f"{linha}\n" for linha in HOSTS_DO_GITHUB), encoding="utf-8", newline="\n")
        sem_config.write_text("", encoding="utf-8")
        ssh = (f'ssh -F /dev/null -i "{arquivo_da_chave.as_posix()}" -o IdentitiesOnly=yes -o IdentityAgent=none '
               f'-o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="{hosts.as_posix()}" '
               "-o GlobalKnownHostsFile=/dev/null -o ConnectTimeout=30")
        do_git = {nome: ambiente[nome] for nome in ("PATH", "HOME", "SYSTEMROOT", "USERPROFILE", "TEMP", "TMP")
                  if nome in ambiente}
        do_git |= {"GIT_SSH_COMMAND": ssh, "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_NOSYSTEM": "1",
                   "GIT_CONFIG_GLOBAL": sem_config.as_posix(), "LC_ALL": "C", "LANG": "C"}
        onde = destino.as_posix()
        passos = (
            ("init", "--quiet", onde),
            ("-C", onde, "fetch", "--quiet", "--depth=1", "--no-tags", "--no-recurse-submodules",
             f"git@github.com:{alfinete.repositorio}.git", alfinete.commit),
            ("-C", onde, "-c", "advice.detachedHead=false", "-c", "core.symlinks=false", "checkout", "--quiet",
             "--detach", "FETCH_HEAD"),
        )
        tentativa = 1
        for passo in passos:
            while True:
                codigo, saida, avisos = git(passo, do_git)
                if codigo == 0:
                    break
                causa = _causa(codigo, saida + avisos)
                if "fetch" not in passo or causa not in _DE_REDE or tentativa >= TENTATIVAS_DA_BUSCA:
                    raise ErroAlfinete(f"o cadastro das marcas não foi buscado: {causa}")
                time.sleep(ESPERAS_DA_BUSCA[tentativa - 1])
                tentativa += 1
                # O git morto pelo prazo no meio do download deixa a trava dele (.git/shallow.lock), e o fetch seguinte
                # pararia nela. A pasta é só desta busca: não há outro git usando a trava.
                for trava in (destino / ".git").glob("*.lock"):
                    trava.unlink(missing_ok=True)
        # Só a saída: um aviso do git vai ao erro, e junto do commit reprovaria uma busca certa.
        codigo, saida, _ = git(("-C", onde, "rev-parse", "--verify", "HEAD"), do_git)
        if codigo != 0 or saida.strip() != alfinete.commit:
            raise ErroAlfinete("o cadastro das marcas não foi buscado: o commit lido não é o do alfinete")
        _apagar(destino / ".git")
        return tentativa
    except BaseException:
        # BaseException: a interrupção que chega ao Python também não deixa o cadastro no disco. O cancelamento do job
        # pode não chegar: o GitHub avisa o bash do passo. Aí quem apaga é o descarte da máquina, no fim do job.
        if destino.exists():
            _apagar(destino)
        raise
    finally:
        _apagar(segredo)


def _dentro(pasta: Path, de: Path) -> bool:
    try:
        pasta.resolve().relative_to(de.resolve())
    except ValueError:
        return False
    return True


def preparar(destino: Path, ambiente: Mapping[str, str], erro: TextIO, *, git: Git = _git_do_sistema) -> str:
    """Deixa em ``destino`` a pasta a mais do cadastro, com o cadastro inteiro conferido, e devolve a linha do log.

    Levanta em qualquer falha. A linha diz só quantas marcas há em cada pasta e de onde veio a pasta a mais.
    """
    alfinete = ler_alfinete(config.CAMINHO_ALFINETE)
    chave = ambiente.get(VARIAVEL_CHAVE, "").strip()
    na_producao = ambiente.get("GITHUB_REF", "") == RAMO_DA_PRODUCAO
    if not destino.is_absolute():
        raise ErroAlfinete("a pasta de destino do cadastro precisa ser um caminho absoluto")
    area = ambiente.get("GITHUB_WORKSPACE", "").strip()
    if area and _dentro(destino, Path(area)):
        # Dentro da área de trabalho, o cadastro ficaria ao alcance do hashFiles, do upload de artefato e do pip.
        raise ErroAlfinete("a pasta de destino do cadastro não pode ficar dentro da área de trabalho")
    if chave and not na_producao:
        raise ErroAlfinete("a chave de leitura do cadastro está visível fora da main: confira no Settings os segredos "
                           "do repositório e os environments. Nada foi lido")
    if alfinete is not None and na_producao:
        if not chave:
            raise ErroAlfinete(f"falta a chave de leitura do cadastro ({VARIAVEL_CHAVE})")
        tentativa = buscar(alfinete, chave, destino, git=git, ambiente=ambiente)
        origem = f"commit {alfinete.commit[:12]} do alfinete"
        if tentativa > 1:
            origem += f", na tentativa {tentativa} da busca"
    else:
        if destino.exists():
            raise ErroAlfinete("a pasta de destino do cadastro já existe")
        destino.mkdir(parents=True)
        (destino / LISTA_DE_MARCAS).write_text(LISTA_VAZIA, encoding="utf-8", newline="\n")
        if alfinete is None:
            origem = "alfinete vazio, não há cadastro privado"
        else:
            origem = "fora da main o cadastro privado não é lido"
            print("::warning::Execução fora da main: o cadastro privado não é lido, e só as marcas de config/geo rodam.",
                  file=erro)
    cadastro = (config.PASTA_POOLS_PADRAO, destino)
    try:
        conferir_cadastro(cadastro)
    except BaseException:
        # Cadastro que não fecha não fica no runner: um passo seguinte que rodasse mesmo assim não acha pasta nenhuma.
        # BaseException: vale também para o erro que ninguém previu e para a interrupção.
        _apagar(destino)
        raise
    daqui = len(posicoes((config.PASTA_POOLS_PADRAO,)))
    return f"cadastro das marcas: {daqui} em config/geo e {len(posicoes(cadastro)) - daqui} no cadastro privado ({origem})"


def main(argv: Sequence[str] | None = None, *, ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None,
         erro: TextIO | None = None, git: Git = _git_do_sistema) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.alfinete",
                                         description="Busca o cadastro privado das marcas no commit do alfinete.")
    analisador.add_argument("--destino", required=True, help="pasta nova, fora da área de trabalho")
    try:
        args = analisador.parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    try:
        linha = preparar(Path(args.destino), ambiente, erro, git=git)
    except (ErroAlfinete, ErroPool) as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    print(linha, file=saida)
    return SAIDA_OK


if __name__ == "__main__":
    raise SystemExit(executar(main))
