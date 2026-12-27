"""Carga das contas do Porta-vozes, com o perfil em rascunho (MOT-587).

``python -m motim_crawler.contas carregar --contas ARQ.json --atendimento ARQ.csv [--no-banco | --gravar]``

- Sem opção, lê os dois arquivos e diz o que há neles, sem conexão.
- Com ``--no-banco``, simula no banco: diz, conta por conta, o que entraria, o que mudaria e o que ficaria, e não grava.
- Com ``--gravar``, simula, grava e simula de novo: a segunda vez não pode ter nada a gravar.

**--contas** é uma lista JSON, um objeto por conta. ``marca`` (o código dela no SaaS), ``nome`` e ``saida`` são obrigatórios: ``saida`` é
``null`` na conta ativa e o motivo, em texto, na que saiu. Do perfil, o que a ficha não traz fica fora ou ``null``: ``setores`` e
``setores_de_quem_compra`` (listas dos 16 segmentos da base de eventos; na segunda, ``[]`` é "nenhum"), ``setor_na_ficha`` (o texto
original), ``cidades`` (lista de ``Recife/PE``), ``concorrentes`` (lista), ``escopo`` e ``renovacao`` (AAAA-MM-DD).

**--atendimento** é um CSV separado por ponto e vírgula, com as colunas ``conta`` (o nome ou a marca) e ``quem atende``.

Os dois ficam fora do repositório, que é público, e a saída traz nome de conta: por isso o programa não roda no GitHub Actions.
``--no-banco`` e ``--gravar`` pedem ``SUPABASE_URL`` e ``SUPABASE_SECRET_KEY`` no ambiente, a saas_eventos_3 aplicada e o esquema
``eventos`` nos "Exposed schemas". As regras da gravação estão na ``eventos.carregar_contas``.

Saídas: 0 certo; 1 falha, e nada foi gravado; 2 argumento ou arquivo fora do formato; 3 falha depois de gravar, ou sem saber se uma das
tentativas gravou; 7 ambiente.
"""

from __future__ import annotations

import argparse
import contextlib
import csv
import json
import os
import re
import sys
import time
import unicodedata
from collections import Counter
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path
from typing import TextIO

from motim_crawler.clipping.api import ClienteApi, ErroApi, conferir_ambiente
from motim_crawler.http import Requisicao, RespostaHttp, Transporte, transporte_urllib

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_GRAVOU_OU_NAO_SE_SABE, SAIDA_AMBIENTE = 0, 1, 2, 3, 7
LISTAS = {"setores": "setores", "setores_de_quem_compra": "setores de quem compra", "cidades": "cidades", "concorrentes": "concorrentes"}
CAMPOS = {**LISTAS, "setor_na_ficha": "setor na ficha", "escopo": "escopo", "renovacao": "próxima renovação", "quem_atende": "quem atende"}
RESULTADOS = {"nova": "novas", "atualizada": "atualizadas", "igual": "iguais", "mantida": "mantidas como a pessoa deixou",
              "fora": "de fora, com saída", "com_erro": "com erro"}
# O que a resposta traz de cada conta, além de linha e em
DO_PERFIL = {"ja_no_saas", "conferida", "nao_encontrados", "mudaram", "mantidos"}
DA_RESPOSTA = {**dict.fromkeys(RESULTADOS, DO_PERFIL), "fora": {"ja_no_saas"}, "com_erro": {"erro"}}
# Os sinais que não aparecem na tela, os mesmos que a clipping.nome_limpo tira
INVISIVEIS = re.compile("[\u00ad\u200b\u200e\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff]")


class ErroArquivo(Exception):
    """Arquivo que não dá para ler."""


class ApiContas(ClienteApi):
    def carregar(self, contas: list[dict], gravar: bool) -> dict:
        """A resposta da ``eventos.carregar_contas``. Repetir o pedido não grava duas vezes."""
        onde = "gravar a carga" if gravar else "simular a carga"
        corpo = json.dumps({"p_contas": contas, "p_gravar": gravar}, ensure_ascii=False).encode("utf-8")
        resposta = self._chamar("POST", "rpc/carregar_contas", [], corpo,
                                {"content-type": "application/json", "content-profile": "eventos"}, onde)
        try:
            dados = json.loads(resposta.corpo.decode("utf-8"))
            certa = ([c["linha"] for c in dados["contas"]] == list(range(1, len(contas) + 1))
                     and all(DA_RESPOSTA[c["em"]] <= c.keys() for c in dados["contas"]))
        except (UnicodeDecodeError, ValueError, KeyError, TypeError):
            certa = False
        if not certa:
            raise ErroApi(f"{onde}: resposta fora do formato")
        return dados


def _chave(texto: str) -> str:
    """O nome como o banco o compara: sem olhar caixa, espaço a mais, acento em duas partes nem sinal invisível."""
    return " ".join(unicodedata.normalize("NFC", INVISIVEIS.sub("", texto)).split()).casefold()


def _sem_repetir(pares: list[tuple[str, object]], arquivo: str) -> dict:
    """Um objeto do JSON. Com a chave repetida valeria a última, e um "saida": null no fim traria de volta a conta que saiu."""
    objeto = dict(pares)
    if len(objeto) < len(pares):
        repetidas = [c for c, vezes in Counter(c for c, _ in pares).items() if vezes > 1]
        raise ErroArquivo(f"{arquivo}, conta {objeto.get('marca', 'sem marca')}: chave repetida: {', '.join(repetidas)}")
    return objeto


def _ler_atendimento(caminho: Path) -> dict[str, tuple[str, str]]:
    """``{conta sem caixa: (conta, quem atende)}``."""
    with caminho.open(encoding="utf-8-sig", newline="") as arquivo:
        leitor = csv.DictReader(arquivo, delimiter=";", strict=True)
        # O Excel salva também as colunas vazias do fim: cada uma leva um número, e tem de vir sem nada
        leitor.fieldnames = colunas = [c if c.strip() else n for n, c in enumerate(leitor.fieldnames or [])]
        if not {"conta", "quem atende"} <= set(colunas):
            raise ErroArquivo(f"{caminho.name}: faltam as colunas conta e quem atende, separadas por ponto e vírgula")
        if len(set(colunas)) < len(colunas):
            raise ErroArquivo(f"{caminho.name}: coluna repetida")
        lista: dict[str, tuple[str, str]] = {}
        for linha in leitor:
            conta, pessoa = linha["conta"], linha["quem atende"]
            sem_nome = [*linha.get(None, ()), *(v or "" for c, v in linha.items() if isinstance(c, int))]
            if "".join(sem_nome).strip() or not _chave(conta or "") or pessoa is None:
                raise ErroArquivo(f"{caminho.name}, linha {leitor.line_num}: sem conta ou com número de colunas errado")
            if len((conta + pessoa).splitlines()) > 1:
                raise ErroArquivo(f"{caminho.name}, linha {leitor.line_num}: quebra de linha dentro do campo. Confira as aspas")
            if _chave(conta) in lista:
                raise ErroArquivo(f"{caminho.name}, linha {leitor.line_num}: conta repetida")
            lista[_chave(conta)] = conta.strip(), pessoa.strip()
        return lista


def _ler_conta(conta: object) -> dict:
    """Uma conta do JSON no formato do banco, ainda sem quem atende."""
    if not isinstance(conta, dict) or not all(isinstance(conta.get(c), str) and _chave(conta[c]) for c in ("marca", "nome")):
        raise ErroArquivo("sem marca ou nome")
    if "saida" not in conta or not (conta["saida"] is None or isinstance(conta["saida"], str) and conta["saida"].strip()):
        raise ErroArquivo("saida tem de ser null, na conta ativa, ou o motivo")
    perfil = {c: v for c, v in conta.items() if c not in ("marca", "nome", "saida") and v is not None}
    for campo, valor in perfil.items():
        if campo not in CAMPOS or campo == "quem_atende":
            raise ErroArquivo(f"campo desconhecido: {campo}")
        if not (isinstance(valor, list) and all(isinstance(i, str) for i in valor) if campo in LISTAS else isinstance(valor, str)):
            raise ErroArquivo(f"{campo} com valor de outro tipo")
    return {"marca": conta["marca"], "nome": conta["nome"], "perfil": perfil, **({"saida": conta["saida"]} if conta["saida"] else {})}


def ler(caminho_contas: Path, caminho_atendimento: Path, saida: TextIO) -> list[dict]:
    """As contas a mandar, cada uma com quem atende. Diz o que há nos arquivos e o que um tem e o outro não."""
    caminho = caminho_atendimento
    try:
        atendimento = _ler_atendimento(caminho)
        caminho = caminho_contas
        brutas = json.loads(caminho.read_text(encoding="utf-8-sig"), object_pairs_hook=lambda pares: _sem_repetir(pares, caminho_contas.name))
    except (OSError, ValueError, RecursionError, csv.Error) as exc:
        raise ErroArquivo(f"{caminho.name}: não deu para ler o arquivo ({type(exc).__name__})") from None
    if not isinstance(brutas, list) or not brutas:
        raise ErroArquivo(f"{caminho.name}: esperava uma lista com pelo menos uma conta")
    contas, sem_linha, usadas, vistas = [], [], set(), set()
    for n, bruta in enumerate(brutas, 1):
        try:
            conta = _ler_conta(bruta)
        except ErroArquivo as exc:
            raise ErroArquivo(f"{caminho.name}, conta {n}: {exc}") from None
        nomes = {(campo, _chave(conta[campo])) for campo in ("marca", "nome")}
        if nomes & vistas:
            raise ErroArquivo(f"{caminho.name}, conta {n}: marca ou nome repetido, já é de outra conta do arquivo")
        vistas |= nomes
        achadas = {_chave(conta["marca"]), _chave(conta["nome"])} & atendimento.keys()
        if len(achadas) > 1:
            raise ErroArquivo(f"{caminho.name}, conta {n}: duas linhas na lista do atendimento, uma pela marca e outra pelo nome")
        if achadas & usadas:
            raise ErroArquivo(f"{caminho.name}, conta {n}: a linha {atendimento[min(achadas)][0]} da lista do atendimento já serviu a outra conta. "
                              "Use na lista a marca de uma e o nome da outra")
        usadas |= achadas
        for chave in achadas:
            conta["perfil"]["quem_atende"] = atendimento[chave][1]
        if not achadas and "saida" not in conta:
            sem_linha.append(conta["nome"])
        contas.append(conta)
    print(f"lidas: {len(contas)} contas em {caminho.name}, {sum('saida' in c for c in contas)} delas com saída, "
          f"e {len(atendimento)} linhas em {caminho_atendimento.name}", file=saida)
    for texto, nomes in (("contas sem linha na lista do atendimento", sem_linha),
                         ("linhas do atendimento sem conta nesta carga", [v[0] for c, v in atendimento.items() if c not in usadas])):
        if nomes:
            print(f"  {len(nomes)} {texto}: {', '.join(nomes)}", file=saida)
    return contas


def _relatar(contas: list[dict], resposta: dict, saida: TextIO) -> None:
    def campos(nomes: Sequence[str]) -> str:
        return ", ".join(CAMPOS[c] for c in nomes)

    quantas = Counter(item["em"] for item in resposta["contas"])
    print("  " + ", ".join(f"{quantas[r]} {texto}" for r, texto in RESULTADOS.items() if quantas[r]), file=saida)
    for item in resposta["contas"]:
        conta = contas[item["linha"] - 1]
        linhas = []
        if item["em"] == "fora":
            linhas.append(f"motivo: {conta['saida']}")
            if item["ja_no_saas"]:
                linhas.append("continua no SaaS, como estava: a carga não tira conta")
        elif item["em"] == "com_erro":
            linhas.append(f"recusada pelo banco: {item['erro']}")
        else:
            if item["em"] == "nova":
                linhas.append("já estava no SaaS: recebe só o perfil" if item["ja_no_saas"] else
                              "cliente novo no SaaS: passa a aparecer também nos Links de PR. Confira se já não está lá com outro nome")
            if item["mudaram"]:
                linhas.append(f"mudou: {campos(item['mudaram'])}")
            if item["mantidos"]:
                linhas.append(f"o arquivo traz outro valor, e ficou o da pessoa: {campos(item['mantidos'])}")
            if faltam := [c for c in item["nao_encontrados"] if c != "quem_atende"]:
                linhas.append(f"não encontrado: {campos(faltam)}")
            if "quem_atende" in item["nao_encontrados"]:
                linhas.append("quem atende: não informado")
            linhas.append("perfil já conferido por uma pessoa" if item["conferida"] else "perfil não conferido")
        print(f"  {conta['nome']} ({conta['marca']}): {item['em'].replace('_', ' ')}", *linhas, sep="\n    ", file=saida)


def _carregar(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte, dormir: Callable[[float], None],
              saida: TextIO, erro: TextIO) -> int:
    if ambiente.get("GITHUB_ACTIONS"):
        print("erro: a saída traz nome de conta, e o log do Actions deste repositório é público", file=erro)
        return SAIDA_AMBIENTE
    try:
        contas = ler(args.contas, args.atendimento, saida)
    except ErroArquivo as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    if not (args.gravar or args.no_banco):
        print("nada foi gravado, e o banco não foi lido (--no-banco compara com ele; --gravar grava)", file=saida)
        return SAIDA_OK
    conferido = conferir_ambiente(ambiente)
    if isinstance(conferido, str):
        print(conferido, file=erro)
        return SAIDA_AMBIENTE
    chamadas = 0

    def contado(pedido: Requisicao) -> RespostaHttp:
        nonlocal chamadas
        chamadas += 1
        return transporte(pedido)

    api = ApiContas(*conferido, contado, dormir, agente="motim-contas")
    pediu = False
    try:
        simulada = api.carregar(contas, False)
        print("simulação no banco, nada gravado:", file=saida)
        _relatar(contas, simulada, saida)
        if any(c["em"] == "com_erro" for c in simulada["contas"]):
            print("erro: com uma conta recusada, nenhuma é gravada", file=erro)
            return SAIDA_FALHA
        if args.gravar:
            pediu, antes = True, chamadas
            gravada = api.carregar(contas, True)
            if gravada.get("gravado") is not True:
                print("o banco recusou a gravação, e esta tentativa não gravou nada:", file=saida)
                _relatar(contas, gravada, saida)
                pediu = chamadas - antes > 1  # só houve outra tentativa se a primeira ficou sem resposta certa
                raise ErroApi("o banco não gravou o que simulou")
            if gravada["contas"] == simulada["contas"]:
                print("gravado, igual à simulação", file=saida)
            else:
                print("gravado, com diferença da simulação (alguém mexeu no meio, ou a resposta da primeira tentativa se perdeu):", file=saida)
                _relatar(contas, gravada, saida)
            if any(c["em"] in ("nova", "atualizada", "com_erro") for c in api.carregar(contas, False)["contas"]):
                raise ErroApi("conferência: a mesma carga ainda teria o que gravar")
            print("conferido: a mesma carga de novo não muda nada", file=saida)
        saida.flush()
    except (ErroApi, OSError) as exc:  # OSError: a saída fechou ou o disco encheu, e o relatório não saiu inteiro
        # Fechado, o Python não tenta de novo ao terminar: falharia, e trocaria o código por 120
        if isinstance(exc, OSError):
            with contextlib.suppress(OSError):
                saida.close()
        try:
            print(f"erro: {exc}", file=erro)
            print("a carga pode ter sido gravada. Confira com --no-banco" if pediu else "nada foi gravado", file=erro, flush=True)
        except OSError:  # com 2>&1, o cano é o mesmo
            with contextlib.suppress(OSError):
                erro.close()
        return SAIDA_GRAVOU_OU_NAO_SE_SABE if pediu else SAIDA_FALHA
    return SAIDA_OK


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib, ambiente: Mapping[str, str] | None = None,
         saida: TextIO | None = None, erro: TextIO | None = None, dormir: Callable[[float], None] = time.sleep) -> int:
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.contas")
    p = parser.add_subparsers(dest="comando", required=True).add_parser("carregar", help="carrega o perfil das contas (simulação por padrão)")
    p.add_argument("--contas", required=True, type=Path, help="o JSON das contas (fora do repositório)")
    p.add_argument("--atendimento", required=True, type=Path, help="o CSV de quem atende cada conta (fora do repositório)")
    modo = p.add_mutually_exclusive_group()
    modo.add_argument("--no-banco", action="store_true", help="simula no banco, sem gravar")
    modo.add_argument("--gravar", action="store_true", help="grava no banco e confere")
    saida, erro = saida or sys.stdout, erro or sys.stderr
    for fluxo in (saida, erro):
        if hasattr(fluxo, "reconfigure"):
            fluxo.reconfigure(errors="backslashreplace")  # no Windows, a saída redirecionada não tem todas as letras
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    return _carregar(args, os.environ if ambiente is None else ambiente, transporte, dormir, saida, erro)


if __name__ == "__main__":
    raise SystemExit(main())
