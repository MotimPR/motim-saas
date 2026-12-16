"""Junta o histórico das rodadas a partir dos artefatos do GitHub Actions.

``python -m motim_crawler.geo.historico --destino DIR [--juntar DIR_LOCAL] [--ignorar-artefato NOME]
[--so-da-main] [--com-falhas]``

Cada execução do workflow começa sem as respostas das anteriores. Este comando
reconstrói o histórico do zero: lista os artefatos ``geo-rodada-*`` do
repositório que ainda não expiraram (90 dias), baixa cada um em ordem de
criação e grava as rodadas em ``DIR/rodadas/<rodada>.jsonl``. A rodada do dia
entra por ``--juntar``, por último; o artefato dela, já guardado pela mesma
execução, fica de fora por ``--ignorar-artefato`` (nome exato, com a
tentativa: a reexecução ainda aproveita o artefato da tentativa anterior). Não guarda estado: se um dia falhar, o
seguinte reconstrói tudo. Horizonte: o que tem mais de 90 dias já expirou e
não entra.

Regras:
- a mesma rodada em mais de um artefato (reexecução do mesmo dia) é anexada na
  ordem de criação; a leitura tira as repetidas (vale a primeira linha de cada
  marca, pergunta e motor);
- falha de listagem, de download ou zip inválido é falha do comando inteiro, e
  nada fica em ``DIR``: um histórico com dias faltando, passando por completo,
  enganaria o painel. O trabalho é feito numa pasta ao lado e só vai para
  ``DIR`` no fim;
- o token só vai para ``api.github.com``. O download do artefato responde com
  redirecionamento para o armazenamento de blobs, com URL assinada: o
  redirecionamento é seguido à mão, sem o cabeçalho de autorização;
- do zip só sai arquivo cujo nome base é rodada válida. O caminho que vem no
  zip nunca decide onde gravar;
- ``--com-falhas`` traz também o arquivo de falhas de cada rodada
  (``<rodada>.falhas.jsonl``), para o gravador do banco. O painel não usa;
- ``--so-da-main`` aceita só artefato de execução da branch ``main``: é o modo
  do gravador do banco, para coleta de teste numa branch não entrar como
  coleta real;
- nunca imprime o token, a consulta da URL assinada nem o conteúdo das
  respostas.

Códigos de saída: 0 certo; 1 falha (listagem, download, zip, ou nenhuma rodada
no fim); 2 argumento ou destino que não está vazio; 7 variável de ambiente
ausente (``GITHUB_REPOSITORY`` ou ``GITHUB_TOKEN``).
"""

from __future__ import annotations

import argparse
import io
import json
import os
import re
import shutil
import sys
import tempfile
import time
import zipfile
import zlib
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path
from typing import TextIO
from urllib.parse import urlsplit

from motim_crawler.geo import rodadas
# O mesmo ocultador de texto com cara de chave que os clientes das IAs usam na mensagem de erro da API.
from motim_crawler.geo.motores import _PARECE_CHAVE
from motim_crawler.http import (FalhaRede, Requisicao, RespostaHttp, Transporte, cabecalho, chave_bem_formada,
                                ler_retry_after, transporte_urllib)

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 7

API = "https://api.github.com"
HOST_API = "api.github.com"
PREFIXO = "geo-rodada-"
POR_PAGINA = 100
PAGINAS_MAX = 100  # 10 mil artefatos: além disso é laço, e não repositório
TIMEOUT = 60.0
TENTATIVAS = 3
ESPERA_MAXIMA = 60.0
# Uma rodada inteira (4 motores, pool de ~100 perguntas, corpo cru) fica perto de 20 MiB. Os tetos ficam bem acima e
# existem contra zip de tamanho absurdo (bomba de descompressão), e não para cortar dado legítimo.
TETO_ZIP = 200 * 1024 * 1024
TETO_ENTRADA = 200 * 1024 * 1024
TETO_DESCOMPACTADO = 500 * 1024 * 1024
_REPOSITORIO = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")


class ErroHistorico(Exception):
    """Falha que derruba o histórico inteiro. A mensagem já vem sem segredo."""


def sem_consulta(url: str) -> str:
    """O endereço sem a consulta nem o fragmento: na URL assinada a assinatura fica na consulta."""
    try:
        partes = urlsplit(url)
    except ValueError:
        return "[endereço ilegível]"
    return f"{partes.scheme}://{partes.netloc}{partes.path}"


def _mensagem_da_api(resposta: RespostaHttp) -> str:
    """``HTTP <status>``, e a mensagem da API do GitHub quando há, sem o que parece chave."""
    detalhe = f"HTTP {resposta.status}"
    try:
        lido = json.loads(resposta.corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return detalhe
    mensagem = lido.get("message") if isinstance(lido, dict) else None
    if isinstance(mensagem, str) and mensagem.strip():
        detalhe += ": " + _PARECE_CHAVE.sub("[oculto]", " ".join(mensagem.split()))[:300]
    return detalhe


class _Cliente:
    """As chamadas ao GitHub, com nova tentativa no erro passageiro."""

    def __init__(self, token: str, transporte: Transporte, dormir: Callable[[float], None]) -> None:
        self._token = token
        self._transporte = transporte
        self._dormir = dormir

    def _cabecalhos_api(self) -> dict[str, str]:
        return {"accept": "application/vnd.github+json", "authorization": f"Bearer {self._token}",
                "x-github-api-version": "2022-11-28", "user-agent": "motim-geo-historico"}

    def _chamar(self, url: str, cabecalhos: Mapping[str, str], onde: str) -> RespostaHttp:
        """GET com até ``TENTATIVAS`` tentativas em 429, 5xx e falha de rede. Devolve 2xx ou 3xx; o resto é erro."""
        motivo = ""
        for tentativa in range(1, TENTATIVAS + 1):
            espera: float | None = None
            try:
                resposta = self._transporte(Requisicao("GET", url, cabecalhos, None, TIMEOUT))
            except FalhaRede as exc:
                motivo = f"falha de rede: {exc}"
            else:
                if resposta.status < 400:
                    return resposta
                motivo = _mensagem_da_api(resposta)
                if resposta.status != 429 and resposta.status < 500:
                    raise ErroHistorico(f"{onde}: {motivo}")
                espera = ler_retry_after(cabecalho(resposta.cabecalhos, "retry-after"))
            if tentativa < TENTATIVAS:
                self._dormir(min(espera if espera is not None else 2.0 ** tentativa, ESPERA_MAXIMA))
        raise ErroHistorico(f"{onde}: {motivo} ({TENTATIVAS} tentativas)")

    def listar(self, repositorio: str) -> list[dict]:
        """Todos os artefatos do repositório, página por página até o fim."""
        artefatos: list[dict] = []
        for pagina in range(1, PAGINAS_MAX + 1):
            url = f"{API}/repos/{repositorio}/actions/artifacts?per_page={POR_PAGINA}&page={pagina}"
            resposta = self._chamar(url, self._cabecalhos_api(), f"listagem dos artefatos (página {pagina})")
            if resposta.status != 200:
                raise ErroHistorico(f"listagem dos artefatos (página {pagina}): HTTP {resposta.status} inesperado")
            try:
                lido = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroHistorico(f"listagem dos artefatos (página {pagina}): resposta que não é JSON") from None
            itens = lido.get("artifacts") if isinstance(lido, dict) else None
            if not isinstance(itens, list):
                raise ErroHistorico(f"listagem dos artefatos (página {pagina}): resposta fora do formato")
            artefatos.extend(i for i in itens if isinstance(i, dict))
            if len(itens) < POR_PAGINA:
                return artefatos
        raise ErroHistorico(f"listagem dos artefatos: mais de {PAGINAS_MAX} páginas")

    def baixar(self, url: str, onde: str) -> bytes:
        """O zip do artefato. O token vai só na chamada à API; o redirecionamento é seguido sem ele."""
        if urlsplit(url).scheme != "https" or urlsplit(url).hostname != HOST_API:
            raise ErroHistorico(f"{onde}: endereço de download fora de {HOST_API} ({sem_consulta(url)})")
        resposta = self._chamar(url, self._cabecalhos_api(), onde)
        if resposta.status in (301, 302, 303, 307, 308):
            destino = cabecalho(resposta.cabecalhos, "location") or ""
            if urlsplit(destino).scheme != "https":
                raise ErroHistorico(f"{onde}: redirecionamento sem endereço https")
            # Sem authorization: o endereço é de outro host e a assinatura já vem na consulta.
            resposta = self._chamar(destino, {"user-agent": "motim-geo-historico"},
                                    f"{onde} (armazenamento em {urlsplit(destino).hostname})")
        if resposta.status != 200:
            raise ErroHistorico(f"{onde}: HTTP {resposta.status} inesperado no download")
        if len(resposta.corpo) > TETO_ZIP:
            raise ErroHistorico(f"{onde}: zip com {len(resposta.corpo)} bytes, acima do teto de {TETO_ZIP}")
        return resposta.corpo


def _nome_base(nome: str) -> str:
    """O último pedaço do caminho que veio no zip, com barra normal ou invertida."""
    return re.split(r"[/\\]", nome)[-1]


def _classificar(base: str, com_falhas: bool) -> tuple[str, bool] | None:
    """A rodada e se é arquivo de falhas, para ``AAAA-MM-DD[-sufixo].jsonl`` e, com ``com_falhas``,
    ``AAAA-MM-DD[-sufixo].falhas.jsonl``, pela mesma validação do nome de rodada de ``rodadas.py``."""
    if not base.endswith(".jsonl"):
        return None
    nome, falhas = base[: -len(".jsonl")], False
    if com_falhas and nome.endswith(rodadas.SUFIXO_FALHAS):
        nome, falhas = nome[: -len(rodadas.SUFIXO_FALHAS)], True
    try:
        rodadas.conferir_rodada(nome)
    except rodadas.ErroRodada:
        return None
    return nome, falhas


def _e_rodada(base: str) -> bool:
    """``AAAA-MM-DD[-sufixo].jsonl``, pela mesma validação do nome de rodada de ``rodadas.py``."""
    return _classificar(base, False) is not None


def _rodadas_do_zip(conteudo: bytes, onde: str, com_falhas: bool = False) -> tuple[list[tuple[str, bool, bytes]], int]:
    """As rodadas de um zip (nome, se é arquivo de falhas, conteúdo), na ordem do zip, e quantas entradas foram
    ignoradas por não serem rodada."""
    achadas: list[tuple[str, bool, bytes]] = []
    ignoradas = total = 0
    try:
        with zipfile.ZipFile(io.BytesIO(conteudo)) as arquivo:
            for info in arquivo.infolist():
                if info.is_dir():
                    continue
                base = _nome_base(info.filename)
                classe = _classificar(base, com_falhas)
                if classe is None:
                    ignoradas += 1
                    continue
                if info.file_size > TETO_ENTRADA:
                    raise ErroHistorico(f"{onde}: entrada {base} com {info.file_size} bytes, acima do teto de "
                                        f"{TETO_ENTRADA}")
                # O tamanho declarado no zip pode mentir: a leitura para no teto, e passar dele é erro.
                with arquivo.open(info) as entrada:
                    dados = entrada.read(TETO_ENTRADA + 1)
                if len(dados) > TETO_ENTRADA:
                    raise ErroHistorico(f"{onde}: entrada {base} acima do teto de {TETO_ENTRADA} bytes")
                total += len(dados)
                if total > TETO_DESCOMPACTADO:
                    raise ErroHistorico(f"{onde}: zip acima do teto de {TETO_DESCOMPACTADO} bytes descompactados")
                achadas.append((classe[0], classe[1], dados))
    except ErroHistorico:
        raise
    except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, RuntimeError, NotImplementedError, EOFError,
            ValueError, OSError) as exc:
        raise ErroHistorico(f"{onde}: zip inválido ({type(exc).__name__})") from None
    return achadas, ignoradas


def _anexar(pasta: Path, rodada: str, dados: bytes, falhas: bool = False) -> None:
    """Acrescenta ao arquivo da rodada; uma linha sem quebra no fim não cola na primeira do próximo pedaço."""
    caminho = (rodadas.arquivo_de_falhas if falhas else rodadas.arquivo_da_rodada)(pasta, rodada)
    caminho.parent.mkdir(parents=True, exist_ok=True)
    falta_quebra = caminho.is_file() and caminho.stat().st_size > 0
    if falta_quebra:
        with caminho.open("rb") as existente:
            existente.seek(-1, 2)
            falta_quebra = existente.read(1) != b"\n"
    with caminho.open("ab") as arquivo:
        arquivo.write((b"\n" if falta_quebra else b"") + dados)


def _da_main(artefato: dict) -> bool:
    execucao = artefato.get("workflow_run")
    return isinstance(execucao, dict) and execucao.get("head_branch") == "main"


def _escolher(artefatos: list[dict], ignorar: str | None, so_da_main: bool = False) -> list[dict]:
    """Os ``geo-rodada-*`` não expirados, fora o artefato ignorado (nome exato), do mais antigo para o mais novo.

    Com ``so_da_main``, só os de execução da branch ``main``.
    """
    escolhidos = []
    for artefato in artefatos:
        nome = artefato.get("name")
        if not isinstance(nome, str) or not nome.startswith(PREFIXO) or artefato.get("expired") is not False:
            continue
        if ignorar is not None and nome == ignorar:
            continue
        if so_da_main and not _da_main(artefato):
            continue
        escolhidos.append(artefato)
    return sorted(escolhidos, key=lambda a: (str(a.get("created_at", "")), int(a.get("id") or 0)))


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.historico",
                                         description="Junta o histórico das rodadas a partir dos artefatos do Actions.")
    analisador.add_argument("--destino", required=True, help="pasta nova (ou vazia) que recebe rodadas/")
    analisador.add_argument("--juntar", help="pasta local cujas rodadas/ entram por último (a rodada do dia)")
    analisador.add_argument("--ignorar-artefato",
                            help="nome exato do artefato que fica de fora (o da rodada do dia, que entra por --juntar)")
    analisador.add_argument("--so-da-main", action="store_true",
                            help="só artefatos de execução da branch main (o modo do gravador do banco)")
    analisador.add_argument("--com-falhas", action="store_true",
                            help="traz também os arquivos de falhas das rodadas (<rodada>.falhas.jsonl)")
    return analisador


def _destino_livre(destino: Path) -> bool:
    if not destino.exists():
        return True
    return destino.is_dir() and not any(destino.iterdir())


def _juntar(args: argparse.Namespace, repositorio: str, token: str, transporte: Transporte,
            dormir: Callable[[float], None], saida: TextIO, erro: TextIO) -> int:
    destino = Path(args.destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    obra = Path(tempfile.mkdtemp(prefix=".historico-", dir=destino.parent))
    try:
        cliente = _Cliente(token, transporte, dormir)
        listados = cliente.listar(repositorio)
        artefatos = _escolher(listados, args.ignorar_artefato, args.so_da_main)
        fora_da_main = len(_escolher(listados, args.ignorar_artefato)) - len(artefatos) if args.so_da_main else 0
        print(f"{len(artefatos)} artefatos {PREFIXO}* não expirados a baixar"
              + (f" (fora o {args.ignorar_artefato})" if args.ignorar_artefato is not None else "")
              + (f"; {fora_da_main} de outra branch ficaram de fora" if fora_da_main else ""),
              file=saida)
        ignoradas = 0
        for artefato in artefatos:
            onde = f"artefato {artefato.get('name')} (id {artefato.get('id')})"
            tamanho = artefato.get("size_in_bytes")
            if isinstance(tamanho, int) and tamanho > TETO_ZIP:
                raise ErroHistorico(f"{onde}: {tamanho} bytes, acima do teto de {TETO_ZIP}")
            url = artefato.get("archive_download_url")
            if not isinstance(url, str):
                raise ErroHistorico(f"{onde}: sem endereço de download")
            achadas, fora = _rodadas_do_zip(cliente.baixar(url, onde), onde, args.com_falhas)
            ignoradas += fora
            if not achadas:
                print(f"aviso: {onde} não tem nenhum arquivo de rodada", file=erro)
            for rodada, de_falhas, dados in achadas:
                _anexar(obra, rodada, dados, de_falhas)
        locais = 0
        if args.juntar:
            for rodada in rodadas.listar_rodadas(Path(args.juntar)):
                _anexar(obra, rodada, rodadas.arquivo_da_rodada(Path(args.juntar), rodada).read_bytes())
                locais += 1
            if args.com_falhas:
                for rodada in rodadas.listar_falhas(Path(args.juntar)):
                    _anexar(obra, rodada, rodadas.arquivo_de_falhas(Path(args.juntar), rodada).read_bytes(), True)
        gravadas = rodadas.listar_rodadas(obra)
        so_falhas = sorted(set(rodadas.listar_falhas(obra)) - set(gravadas)) if args.com_falhas else []
        gravadas = sorted(set(gravadas) | set(so_falhas))
        if not gravadas:
            print("nenhuma rodada encontrada: nem artefato com rodada, nem rodada local para juntar", file=erro)
            return SAIDA_FALHA
        linhas = unicas = ilegiveis = 0
        for rodada in gravadas:
            lidas, ruins = rodadas.ler_rodada(obra, rodada)
            linhas += len(lidas)
            unicas += len({rodadas.chave(l) for l in lidas})
            ilegiveis += ruins
        # Só agora o histórico vai para o destino, inteiro.
        if not _destino_livre(destino):
            print(f"destino deixou de estar vazio durante a junção: {destino}", file=erro)
            return SAIDA_ARGUMENTO
        destino.mkdir(parents=True, exist_ok=True)
        os.replace(obra / "rodadas", destino / "rodadas")
        dias = sorted({r[:10] for r in gravadas})
        print(f"histórico em {destino}: {len(artefatos)} artefatos baixados, {locais} rodadas locais juntadas; "
              f"{len(gravadas)} rodadas, {linhas} linhas ({unicas} únicas por marca, pergunta e motor"
              + (f", {ilegiveis} ilegíveis" if ilegiveis else "") + f"); primeiro dia {dias[0]}, último dia {dias[-1]}"
              + (f"; {ignoradas} arquivos que não são rodada ignorados" if ignoradas else ""), file=saida)
        return SAIDA_OK
    except ErroHistorico as exc:
        print(f"erro: {exc}. Nenhum histórico gravado (um histórico com dias faltando passaria por completo).",
              file=erro)
        return SAIDA_FALHA
    finally:
        shutil.rmtree(obra, ignore_errors=True)


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir: Callable[[float], None] | None = None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    repositorio = ambiente.get("GITHUB_REPOSITORY", "").strip()
    token = ambiente.get("GITHUB_TOKEN", "").strip()
    faltam = [nome for nome, valor in (("GITHUB_REPOSITORY", repositorio), ("GITHUB_TOKEN", token)) if not valor]
    if faltam:
        print(f"variável de ambiente ausente: {', '.join(faltam)}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    if not chave_bem_formada(token):
        print("GITHUB_TOKEN malformado (espaço ou caractere de controle)", file=erro)
        return SAIDA_SEM_CONFIGURAR
    if not _REPOSITORIO.match(repositorio):
        print("GITHUB_REPOSITORY fora do formato dono/repositório", file=erro)
        return SAIDA_ARGUMENTO
    if not _destino_livre(Path(args.destino)):
        print(f"o destino precisa estar vazio ou não existir: {args.destino}", file=erro)
        return SAIDA_ARGUMENTO
    return _juntar(args, repositorio, token, transporte, dormir or time.sleep, saida, erro)


if __name__ == "__main__":
    raise SystemExit(main())
