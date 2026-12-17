"""O artefato do dia, cifrado: leva a rodada do job ``rodar`` ao job ``gravar`` sem nada aberto no repositório público.

``python -m motim_crawler.geo.artefato cifrar --dados DIR --saida ARQUIVO.gpg``
``python -m motim_crawler.geo.artefato decifrar --arquivo ARQUIVO.gpg --destino DIR``
``python -m motim_crawler.geo.artefato conferir-chave``

- ``cifrar`` (job ``rodar``): empacota ``DIR/rodadas/*.jsonl`` (respostas, falhas e classificações) num tar, com um ``execucao.json``
  que prende o pacote à execução (``GITHUB_RUN_ID``, ``GITHUB_RUN_ATTEMPT`` e ``GITHUB_SHA``), e cifra com a chave
  PÚBLICA de ``GEO_ARTEFATO_CHAVE_PUBLICA`` (uma variável do repositório, não um segredo). Quem roda o pool não tem
  como abrir o que cifrou. Antes de cifrar, confere que a impressão digital dessa chave é a fixada no repositório, em
  ``config/geo-artefato.toml`` (MOT-433): quem pode editar a variável trocaria a chave pela de outra pessoa, e a rodada
  do dia, num artefato público, sairia cifrada para ela. Chave diferente, ou arquivo ausente ou fora do formato: saída
  7, e nada é cifrado;
- ``conferir-chave`` (job ``rodar``, ANTES de chamar as IAs): a mesma conferência da impressão digital, sem cifrar
  nada. Com a chave trocada, a execução para antes da rodada paga, e não só no ``cifrar``, depois de pagar
  (revisão da #106, achado 40). Saída 7 se a chave não é a fixada, ou se ela não cifra mais (MOT-454);
- nos dois (``cifrar`` e ``conferir-chave``), a chave fixada também tem que poder cifrar HOJE: expirada, revogada ou
  sem subchave de cifra válida, a conferência para com saída 7 (MOT-454, decisão do Felipe de 17/12/2026: falhar
  antes de pagar). Quem decide é o próprio gpg: o ``E`` maiúsculo nas capacidades da chave principal, que ele só
  põe quando a chave inteira tem como cifrar;
- ``decifrar`` (job ``gravar``, só na main): abre com a chave PRIVADA de ``GEO_ARTEFATO_CHAVE_PRIVADA`` (segredo do
  environment ``geo-banco``), exige que o gpg diga que decifrou com verificação de integridade, confere que o
  ``execucao.json`` é desta execução e deste commit e só aceita, dentro do tar, arquivos de rodada com nome válido.

Sem a chave, os três falham fechados: ``cifrar`` não escreve nada (e o passo de upload, que só sobe ``*.gpg``, não
tem o que subir), ``decifrar`` não escreve nada e ``conferir-chave`` para a rodada antes das IAs. O gpg já vem na
máquina do Actions; nada é instalado. O gpg roda num ``GNUPGHOME`` temporário, apagado no fim, e as chaves entram por
stdin, nunca por argumento.

Códigos de saída: 0 certo; 1 falha (gpg, pacote fora do formato, execução diferente; no ``conferir-chave``, chave
que o gpg não importa ou variável com mais de uma chave); 2 argumento; 7 sem a chave, sem o ambiente do Actions (só
``cifrar`` e ``decifrar``), ou (no ``cifrar`` e no ``conferir-chave``) chave pública que não é a fixada em
``config/geo-artefato.toml`` ou que não cifra mais.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
from collections.abc import Mapping, Sequence
from contextlib import contextmanager
from pathlib import Path
from typing import TextIO

from motim_crawler.config import RAIZ_REPOSITORIO
from motim_crawler.geo import rodadas

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 7

EXECUCAO = "execucao.json"
# Uma rodada inteira tem ~20 MiB (100 respostas com o corpo cru da API); o teto deixa folga e barra a bomba de tar.
TETO_BYTES = 512 * 1024 * 1024
TETO_ARQUIVOS = 2000
_SHA = re.compile(r"^[0-9a-f]{40}$")
_NUMERO = re.compile(r"^[0-9]{1,18}$")
# A impressão digital da única chave pública que pode cifrar a rodada (MOT-433). Versionada: muda só por PR.
ARQUIVO_IMPRESSAO = RAIZ_REPOSITORIO / "config" / "geo-artefato.toml"
_IMPRESSAO = re.compile(r"^[0-9A-F]{40}$")
TIMEOUT_GPG = 300


class ErroArtefato(Exception):
    """O pacote não pode ser montado ou não pode ser aceito. A mensagem não leva chave nem conteúdo."""


class ChaveNaoFixada(ErroArtefato):
    """A chave pública da variável não é a fixada no repositório, a fixada não pôde ser lida, ou ela não cifra mais
    (expirada, revogada, sem subchave de cifra). Saída 7, no ``cifrar`` e no ``conferir-chave``."""


def impressao_fixada(arquivo: Path) -> str:
    """A impressão digital de ``config/geo-artefato.toml``. Ausente, ilegível ou fora do formato: ``ChaveNaoFixada``."""
    try:
        lido = tomllib.loads(Path(arquivo).read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, tomllib.TOMLDecodeError):
        raise ChaveNaoFixada(f"{Path(arquivo).name} ausente ou ilegível: sem a impressão digital fixada, nada é "
                             "cifrado e a rodada não roda") from None
    valor = lido.get("impressao_digital")
    if not isinstance(valor, str) or not _IMPRESSAO.fullmatch(valor):
        raise ChaveNaoFixada(f"{Path(arquivo).name}: impressao_digital fora do formato (40 hexadecimais, em "
                             "maiúsculas)")
    return valor


def _gpg() -> str:
    caminho = shutil.which("gpg")
    if not caminho:
        raise ErroArtefato("gpg não encontrado")
    return caminho


def _pasta_para_gpg(pasta: str) -> str:
    """No Windows, o gpg é o do Git (msys), que só acha o próprio agente com a pasta no formato ``/c/...``."""
    if sys.platform != "win32":
        return pasta
    absoluta = os.path.abspath(pasta)
    unidade, resto = os.path.splitdrive(absoluta)
    return f"/{unidade[0].lower()}{resto.replace(os.sep, '/')}" if unidade.endswith(":") else absoluta


def _rodar_gpg(pasta: str, argumentos: Sequence[str], entrada: bytes) -> subprocess.CompletedProcess:
    comando = [_gpg(), "--homedir", _pasta_para_gpg(pasta), "--batch", "--no-tty", "--no-options", "--status-fd", "2", *argumentos]
    # O gpg e o agente que ele sobe não herdam as chaves do ambiente: a privada já entra por stdin no --import.
    ambiente = {k: v for k, v in os.environ.items() if not k.startswith("GEO_ARTEFATO_CHAVE")}
    try:
        return subprocess.run(comando, input=entrada, capture_output=True, timeout=TIMEOUT_GPG, check=False, env=ambiente)
    except subprocess.TimeoutExpired:
        raise ErroArtefato("o gpg passou do tempo") from None


@contextmanager
def _pasta_gpg():
    """Um GNUPGHOME temporário; no fim, o agente que o gpg subiu para ele é desligado antes de a pasta sumir."""
    with tempfile.TemporaryDirectory(prefix="geo-gpg-") as pasta:
        try:
            yield pasta
        finally:
            gpgconf = shutil.which("gpgconf")
            if gpgconf:
                try:
                    subprocess.run([gpgconf, "--homedir", _pasta_para_gpg(pasta), "--kill", "all"],
                                   capture_output=True, timeout=30, check=False)
                except (OSError, subprocess.TimeoutExpired):
                    pass


def _status(processo: subprocess.CompletedProcess) -> set[str]:
    """As palavras de status do gpg (``[GNUPG:] PALAVRA ...``). Só elas são lidas: o resto da saída não decide nada."""
    linhas = processo.stderr.decode("utf-8", "replace").splitlines()
    return {linha.split()[1] for linha in linhas if linha.startswith("[GNUPG:] ") and len(linha.split()) > 1}


def _importar(pasta: str, chave: str, onde: str) -> None:
    processo = _rodar_gpg(pasta, ["--import"], chave.encode("utf-8"))
    if processo.returncode != 0 or "IMPORT_OK" not in _status(processo):
        raise ErroArtefato(f"{onde}: o gpg não importou a chave (código {processo.returncode})")


def _impressao_unica(pasta: str, onde: str) -> str:
    processo = _rodar_gpg(pasta, ["--with-colons", "--list-keys"], b"")
    if processo.returncode != 0:
        raise ErroArtefato(f"{onde}: o gpg não listou a chave (código {processo.returncode})")
    principais, impressoes, anterior = 0, [], ""
    for linha in processo.stdout.decode("utf-8", "replace").splitlines():
        campos = linha.split(":")
        if campos[0] == "pub":
            principais += 1
        if campos[0] == "fpr" and anterior == "pub" and len(campos) > 9:
            impressoes.append(campos[9])
        if campos[0] in ("pub", "sub"):
            anterior = campos[0]
    if principais != 1 or len(impressoes) != 1:
        raise ErroArtefato(f"{onde}: a variável tem que ter exatamente uma chave pública")
    return impressoes[0]


def _execucao(ambiente: Mapping[str, str]) -> dict[str, str]:
    run_id = ambiente.get("GITHUB_RUN_ID", "").strip()
    tentativa = ambiente.get("GITHUB_RUN_ATTEMPT", "").strip()
    sha = ambiente.get("GITHUB_SHA", "").strip()
    if not _NUMERO.match(run_id) or not _NUMERO.match(tentativa) or not _SHA.match(sha):
        raise ErroArtefato("GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT e GITHUB_SHA têm que estar no ambiente, no formato")
    return {"run_id": run_id, "run_attempt": tentativa, "sha": sha}


def _nome_de_rodada(nome: str) -> bool:
    if not nome.endswith(".jsonl"):
        return False
    base = nome[:-len(".jsonl")]
    for sufixo in rodadas.SUFIXOS:
        if base.endswith(sufixo):
            base = base[:-len(sufixo)]
            break
    try:
        rodadas.conferir_rodada(base)
    except rodadas.ErroRodada:
        return False
    return True


def empacotar(dados: Path, execucao: Mapping[str, str]) -> bytes:
    """O tar (gzip) com ``execucao.json`` e ``rodadas/<rodada>[.falhas|.classificacoes].jsonl``. Sem nenhuma rodada, é erro."""
    pasta = Path(dados) / "rodadas"
    arquivos = sorted(p for p in pasta.glob("*.jsonl") if p.is_file()) if pasta.is_dir() else []
    fora = [p.name for p in arquivos if not _nome_de_rodada(p.name)]
    if fora or not arquivos:
        raise ErroArtefato("nenhuma rodada para empacotar" if not arquivos else "arquivo de rodada com nome inválido")
    memoria = io.BytesIO()
    with tarfile.open(fileobj=memoria, mode="w:gz", format=tarfile.PAX_FORMAT) as tar:
        for nome, conteudo in [(EXECUCAO, json.dumps(dict(execucao), sort_keys=True).encode("utf-8")),
                               *((f"rodadas/{p.name}", p.read_bytes()) for p in arquivos)]:
            info = tarfile.TarInfo(nome)
            info.size, info.mode, info.mtime = len(conteudo), 0o644, 0
            tar.addfile(info, io.BytesIO(conteudo))
    return memoria.getvalue()


def _cifra_hoje(pasta: str, onde: str, consequencia: str) -> None:
    """A chave importada tem como cifrar agora; senão, ``ChaveNaoFixada`` (MOT-454).

    Lê o ``E`` maiúsculo nas capacidades da linha ``pub``: o gpg só o põe quando a chave inteira tem uma (sub)chave de
    cifra utilizável. Some na chave expirada, na revogada, na sem subchave de cifra e na que só tem a subchave de cifra
    expirada (medido no gpg 2.4.9 em 17/12/2026: ``scESC`` numa chave boa, ``sc`` ou ``scSC`` nas outras).
    """
    processo = _rodar_gpg(pasta, ["--with-colons", "--list-keys"], b"")
    if processo.returncode != 0:
        raise ErroArtefato(f"{onde}: o gpg não listou a chave (código {processo.returncode})")
    linhas = processo.stdout.decode("utf-8", "replace").splitlines()
    capacidades = [campos[11] for campos in (linha.split(":") for linha in linhas)
                   if campos[0] == "pub" and len(campos) > 11]
    if len(capacidades) != 1 or "E" not in capacidades[0]:
        raise ChaveNaoFixada(f"{onde}: a chave fixada não cifra mais (expirada, revogada ou sem subchave de cifra "
                             f"válida): {consequencia}. Gere um par novo e troque a variável e a impressão por PR")


def _impressao_conferida(pasta: str, chave_publica: str, impressao_esperada: str, onde: str, consequencia: str) -> str:
    """Importa a chave pública e devolve a impressão dela, se for a fixada; senão, ``ChaveNaoFixada``."""
    _importar(pasta, chave_publica, onde)
    impressao = _impressao_unica(pasta, onde)
    # A impressão digital não é segredo: mostrar a da variável ajuda a achar a troca, e não abre nada.
    if impressao.upper() != impressao_esperada.upper():
        raise ChaveNaoFixada(f"{onde}: a chave de GEO_ARTEFATO_CHAVE_PUBLICA ({impressao}) não é a fixada em "
                             f"{ARQUIVO_IMPRESSAO.name}: {consequencia}. Se o par foi trocado, a impressão nova entra "
                             "no arquivo por PR")
    _cifra_hoje(pasta, onde, consequencia)
    return impressao


def conferir_chave(chave_publica: str, impressao_esperada: str) -> str:
    """A impressão da chave pública, se for a fixada. Não cifra nada: é o passo antes da rodada paga."""
    with _pasta_gpg() as pasta:
        return _impressao_conferida(pasta, chave_publica, impressao_esperada, "conferir-chave",
                                    "a rodada não roda, e nenhuma IA é chamada")


def cifrar(dados: Path, saida: Path, chave_publica: str, execucao: Mapping[str, str], impressao_esperada: str) -> None:
    pacote = empacotar(dados, execucao)
    with _pasta_gpg() as pasta:
        impressao = _impressao_conferida(pasta, chave_publica, impressao_esperada, "cifrar", "nada foi cifrado")
        # Grava numa pasta temporária e só move no fim: o caminho do upload nunca vê um .gpg pela metade.
        temporario = Path(pasta) / "pacote.gpg"
        processo = _rodar_gpg(pasta, ["--trust-model", "always", "--recipient", impressao, "--cipher-algo", "AES256",
                                      "--output", str(temporario), "--encrypt"], pacote)
        if processo.returncode != 0 or not temporario.is_file():
            raise ErroArtefato(f"cifrar: o gpg falhou (código {processo.returncode})")
        Path(saida).parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(temporario), str(saida))


def abrir(arquivo: Path, chave_privada: str) -> bytes:
    """O tar decifrado. Só aceita mensagem cifrada para a chave, com verificação de integridade."""
    with _pasta_gpg() as pasta:
        _importar(pasta, chave_privada, "decifrar")
        # --max-output: a compressão do OpenPGP expande à vontade; o gpg para antes de o pacote encher a memória.
        processo = _rodar_gpg(pasta, ["--pinentry-mode", "loopback", "--passphrase", "", "--max-output", str(TETO_BYTES),
                                      "--output", "-", "--decrypt", str(arquivo)], b"")
    status = _status(processo)
    # BEGIN_DECRYPTION + DECRYPTION_OKAY: era mensagem cifrada e decifrou; um pacote literal sem cifra não passa.
    # GOODMDC: a integridade foi verificada (o gpg 2.4 já recusa mensagem sem MDC; aqui não se depende disso).
    # DECRYPTION_FAILED ou um aviso de integridade ausente derrubam, mesmo que o código de saída fosse 0.
    if (processo.returncode != 0 or not {"BEGIN_DECRYPTION", "DECRYPTION_OKAY", "GOODMDC"} <= status
            or status & {"DECRYPTION_FAILED", "NO_SECKEY", "BADMDC", "ERROR"}):
        raise ErroArtefato(f"decifrar: o gpg recusou o artefato (código {processo.returncode})")
    return processo.stdout


def desempacotar(pacote: bytes, execucao: Mapping[str, str], destino: Path) -> list[str]:
    """Confere o pacote e grava as rodadas em ``destino/rodadas``. Devolve os nomes gravados.

    Só passa: arquivo comum, sem pasta nem link, com nome ``execucao.json`` ou ``rodadas/<rodada válida>[.falhas|.classificacoes].jsonl``,
    sem repetição, dentro dos tetos, e com o ``execucao.json`` desta execução (run_id e sha). A tentativa pode ser
    outra: o "Re-run job" do gravar (só dele; o "Re-run failed jobs" repetiria o rodar pago) roda numa tentativa nova
    e abre o pacote da tentativa do rodar.
    """
    conteudos: dict[str, bytes] = {}
    total = 0
    try:
        with tarfile.open(fileobj=io.BytesIO(pacote), mode="r:gz") as tar:
            for membro in tar:
                if len(conteudos) >= TETO_ARQUIVOS:
                    raise ErroArtefato("pacote com arquivos demais")
                nome = membro.name
                valido = nome == EXECUCAO or (nome.startswith("rodadas/") and nome.count("/") == 1
                                              and _nome_de_rodada(nome.split("/", 1)[1]))
                if not membro.isfile() or not valido or nome in conteudos:
                    raise ErroArtefato("pacote com arquivo fora do formato")
                total += membro.size
                if total > TETO_BYTES:
                    raise ErroArtefato("pacote acima do teto")
                lido = tar.extractfile(membro)
                conteudos[nome] = lido.read() if lido else b""
    except (tarfile.TarError, OSError, EOFError):
        raise ErroArtefato("pacote ilegível") from None
    try:
        gravado = json.loads(conteudos.pop(EXECUCAO).decode("utf-8"))
    except (KeyError, UnicodeDecodeError, ValueError):
        raise ErroArtefato("pacote sem execucao.json legível") from None
    if not isinstance(gravado, dict) or gravado.get("run_id") != execucao["run_id"] or gravado.get("sha") != execucao["sha"]:
        raise ErroArtefato("o pacote não é desta execução: nada foi gravado")
    if not conteudos:
        raise ErroArtefato("pacote sem nenhuma rodada")
    pasta = Path(destino) / "rodadas"
    if pasta.exists() and any(pasta.iterdir()):
        raise ErroArtefato(f"{pasta} já tem arquivos")
    pasta.mkdir(parents=True, exist_ok=True)
    for nome, conteudo in sorted(conteudos.items()):
        (pasta / nome.split("/", 1)[1]).write_bytes(conteudo)
    return sorted(n.split("/", 1)[1] for n in conteudos)


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.artefato",
                                         description="Cifra e decifra o artefato do dia do monitor de GEO e confere a chave que "
                                                     "cifra (conferir-chave).")
    comandos = analisador.add_subparsers(dest="comando", required=True)
    cifra = comandos.add_parser("cifrar", help="empacota e cifra as rodadas (job rodar)")
    cifra.add_argument("--dados", required=True, help="pasta com rodadas/")
    cifra.add_argument("--saida", required=True, help="arquivo .gpg a gravar")
    decifra = comandos.add_parser("decifrar", help="decifra, confere e grava as rodadas (job gravar)")
    decifra.add_argument("--arquivo", required=True, help="o .gpg baixado desta execução")
    decifra.add_argument("--destino", required=True, help="pasta que recebe rodadas/")
    comandos.add_parser("conferir-chave", help="confere a chave pública contra a fixada, sem cifrar (job rodar, antes "
                        "das IAs)")
    return analisador


def main(argv: Sequence[str] | None = None, *, ambiente: Mapping[str, str] | None = None,
         saida: TextIO | None = None, erro: TextIO | None = None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    variavel = "GEO_ARTEFATO_CHAVE_PRIVADA" if args.comando == "decifrar" else "GEO_ARTEFATO_CHAVE_PUBLICA"
    chave = ambiente.get(variavel, "").strip()
    if not chave:
        efeito = {"cifrar": "nada foi cifrado", "decifrar": "nada foi decifrado",
                  "conferir-chave": "a rodada não roda"}[args.comando]
        print(f"erro: {variavel} ausente: {efeito}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    if args.comando == "conferir-chave":
        try:
            impressao = conferir_chave(chave, impressao_fixada(ARQUIVO_IMPRESSAO))
        except ErroArtefato as exc:
            print(f"erro: {exc}", file=erro)
            return SAIDA_SEM_CONFIGURAR if isinstance(exc, ChaveNaoFixada) else SAIDA_FALHA
        print(f"chave pública conferida: {impressao}, a fixada em {ARQUIVO_IMPRESSAO.name}", file=saida)
        return SAIDA_OK
    try:
        execucao = _execucao(ambiente)
    except ErroArtefato as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    try:
        if args.comando == "cifrar":
            if not args.saida.endswith(".gpg"):
                print("erro: --saida tem que terminar em .gpg", file=erro)
                return SAIDA_ARGUMENTO
            cifrar(Path(args.dados), Path(args.saida), chave, execucao, impressao_fixada(ARQUIVO_IMPRESSAO))
            print(f"artefato cifrado em {args.saida}", file=saida)
        else:
            nomes = desempacotar(abrir(Path(args.arquivo), chave), execucao, Path(args.destino))
            print(f"artefato desta execução decifrado: {len(nomes)} arquivos de rodada", file=saida)
    except ErroArtefato as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_SEM_CONFIGURAR if isinstance(exc, ChaveNaoFixada) else SAIDA_FALHA
    return SAIDA_OK


if __name__ == "__main__":
    raise SystemExit(main())
