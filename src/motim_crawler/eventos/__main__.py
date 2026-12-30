"""Linha de comando do Porta-vozes (P-MOT-28).

``python -m motim_crawler.eventos carregar --base ARQ.csv --sem-data ARQ.txt [--no-banco | --gravar]``

- Sem opção, é simulação sem conexão: lê os dois arquivos e diz quantos eventos sairiam deles.
- Com ``--no-banco``, a simulação roda no banco: diz o que é novo, o que mudaria e o que fica como está, e não grava.
- Com ``--gravar``, grava e simula de novo para conferir: a segunda vez não pode ter nada novo nem a atualizar.

A saída traz só contagens, ids, números de linha e nomes de campo, nunca o nome de um evento. ``--no-banco`` e ``--gravar`` pedem
``SUPABASE_URL`` e ``SUPABASE_SECRET_KEY`` no ambiente, a saas_eventos_2 aplicada e o esquema ``eventos`` nos "Exposed schemas".
As regras da carga estão na ``eventos.carregar_eventos``; as dos arquivos, em ``carga``.

Saídas: 0 certo; 1 falha, e nada foi gravado; 2 argumento ou arquivo fora do formato; 3 falha depois de gravar, ou sem resposta que
diga se gravou; 7 variável de ambiente.
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from collections.abc import Callable, Iterable, Mapping, Sequence
from pathlib import Path
from typing import TextIO

from motim_crawler.clipping.api import ClienteApi, ErroApi, PedidoRecusado, conferir_ambiente
from motim_crawler.eventos import carga
from motim_crawler.http import Transporte, transporte_urllib

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_GRAVOU_OU_NAO_SE_SABE, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 3, 7
RESULTADOS = {"novo": "novos", "atualizado": "atualizados", "igual": "iguais", "mantido": "com o valor do banco mantido",
              "excluido": "excluídos por uma pessoa, que não voltam",
              "repetido": "que ficariam iguais a outro evento, sem mudança"}


def _argumentos() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.eventos")
    p = parser.add_subparsers(dest="comando", required=True).add_parser("carregar", help="carrega a base de eventos (simulação por padrão)")
    p.add_argument("--base", required=True, type=Path, help="o CSV da base de eventos do Brasil (fora do repositório)")
    p.add_argument("--sem-data", required=True, type=Path, help="a lista dos eventos sem data publicada (fora do repositório)")
    modo = p.add_mutually_exclusive_group()
    modo.add_argument("--no-banco", action="store_true", help="simula no banco, sem gravar")
    modo.add_argument("--gravar", action="store_true", help="grava no banco e confere")
    return parser


def _mandar(api: ClienteApi, leitura: carga.Leitura, gravar: bool) -> dict:
    onde = "gravar a carga" if gravar else "simular a carga"
    resposta = api.executar("carregar_eventos", {"p_eventos": leitura.eventos, "p_gravar": gravar}, onde, esquema="eventos")
    if not isinstance(resposta, dict) or not all(isinstance(resposta.get(r), list) for r in (*RESULTADOS, "recusado", "fora_do_arquivo")):
        raise ErroApi(f"{onde}: resposta fora do formato")
    contadas = sum(len(resposta[r]) for r in (*RESULTADOS, "recusado"))
    if contadas != len(leitura.eventos):
        raise ErroApi(f"{onde}: {len(leitura.eventos)} eventos mandados e {contadas} contados na resposta")
    return resposta


def _faixas(numeros: Iterable[int]) -> str:
    """``1 a 3, 7``: a lista inteira, sem ocupar uma tela na primeira carga."""
    faixas: list[list[int]] = []
    for n in sorted(numeros):
        if faixas and n == faixas[-1][1] + 1:
            faixas[-1][1] = n
        else:
            faixas.append([n, n])
    return ", ".join(str(a) if a == b else f"{a} a {b}" for a, b in faixas)


def _relatar_banco(resposta: dict, leitura: carga.Leitura, saida: TextIO) -> None:
    def origem(item: dict) -> str:
        arquivo, linha = leitura.origens[item["linha"] - 1]
        return f"{arquivo}, linha {linha}"

    for resultado, texto in RESULTADOS.items():
        if resposta[resultado]:
            lista = f": ids {_faixas(int(i['id']) for i in resposta[resultado])}" if resultado in ("excluido", "repetido") else ""
            print(f"  {len(resposta[resultado])} {texto}{lista}", file=saida)
    continua = [item for resultado in RESULTADOS for item in resposta[resultado] if item.get("continua")]
    for texto, itens in (("novos", resposta["novo"]), ("com outro link ou data nova, no evento que já estava,", continua)):
        por_arquivo: dict[str, list[tuple[int, int]]] = {}
        for item in itens:
            arquivo, linha = leitura.origens[item["linha"] - 1]
            por_arquivo.setdefault(arquivo, []).append((linha, int(item["id"])))
        for arquivo, achados in por_arquivo.items():
            ids = f" (ids {_faixas(i for _, i in achados)})" if itens is continua else ""
            print(f"  {texto} em {arquivo}: linhas {_faixas(n for n, _ in achados)}{ids}", file=saida)
    for item in resposta["atualizado"] + resposta["mantido"]:
        if item.get("ficou"):
            campos = ", ".join(item["ficou"])
            print(f"  o arquivo traz outro valor, e ficou o do banco: id {int(item['id'])}, {origem(item)}: {campos}", file=saida)
    if resposta["fora_do_arquivo"] and not resposta["recusado"]:
        fora = [int(i) for i in resposta["fora_do_arquivo"]]
        print(f"  {len(fora)} de cargas anteriores fora do arquivo, sem mudança: ids {_faixas(fora)}\n"
              "    se um deles é o mesmo evento de outro, refaça no outro o que alguém corrigiu e exclua o que saiu do arquivo\n"
              "    o que não tem data não se exclui: é ele que recebe a edição seguinte", file=saida)
    for item in resposta["recusado"]:
        print(f"  recusado: {origem(item)} ({item['erro']})", file=saida)


def _carregar(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte, dormir: Callable[[float], None],
              saida: TextIO, erro: TextIO) -> int:
    try:
        leitura = carga.ler(args.base, args.sem_data)
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    campos = carga.contar(leitura.eventos)
    sem_data = len(leitura.eventos) - campos["inicio"] - campos["previsto"]
    print(f"lido: {leitura.na_base} linhas na base e {leitura.sem_data} na lista sem data, {leitura.na_base + leitura.sem_data} ao todo\n"
          f"eventos a carregar: {len(leitura.eventos)} ({leitura.ja_na_base} da lista sem data já na base, com data: vira observação)\n"
          f"  {campos['inicio']} com dia, {campos['previsto']} só com o mês, {sem_data} sem data; "
          f"{campos['segmento']} com segmento; {campos['porta']} com porta, {campos['prazo']} com prazo; {leitura.links_limpos} links sem o # da frente",
          file=saida)
    if not (args.gravar or args.no_banco):
        print("simulação: nada foi gravado, e o banco não foi lido (--no-banco compara com ele; --gravar grava)", file=saida)
        return SAIDA_OK
    conferido = conferir_ambiente(ambiente)
    if isinstance(conferido, str):
        print(conferido, file=erro)
        return SAIDA_SEM_CONFIGURAR
    api = ClienteApi(*conferido, transporte, dormir, agente="motim-eventos")
    gravado = None if args.gravar else False  # None: não se sabe
    try:
        resposta = _mandar(api, leitura, args.gravar)
        gravado = resposta.get("gravado") is True
        print("no banco, gravado:" if gravado else "no banco, sem gravar:", file=saida)
        _relatar_banco(resposta, leitura, saida)
        if gravado and api.sem_resposta:
            print("  aviso: uma tentativa anterior ficou sem resposta e pode ter gravado; se gravou, os números acima são os da carga de novo, "
                  "e a lista dos novos é a do --no-banco de antes", file=saida)
        if resposta["recusado"]:
            print("erro: o banco recusou linhas, e nada foi gravado", file=erro)
            return SAIDA_FALHA
        if gravado is not args.gravar:
            raise ErroApi("o banco não fez o que foi pedido")
        if gravado:
            de_novo = _mandar(api, leitura, False)
            if de_novo["novo"] or de_novo["atualizado"] or de_novo["recusado"]:
                raise ErroApi("conferência: a mesma carga ainda teria o que gravar")
            print("conferido: a mesma carga de novo não muda nada", file=saida)
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        if gravado is False or gravado is None and isinstance(exc, PedidoRecusado):
            print("nada foi gravado", file=erro)
            return SAIDA_FALHA
        situacao = "a carga foi gravada; a falha veio depois" if gravado else "não dá para saber se a carga foi gravada"
        print(f"{situacao}. Confira com --no-banco", file=erro)
        return SAIDA_GRAVOU_OU_NAO_SE_SABE
    return SAIDA_OK


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib, ambiente: Mapping[str, str] | None = None,
         saida: TextIO | None = None, erro: TextIO | None = None, dormir: Callable[[float], None] = time.sleep) -> int:
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    return _carregar(args, os.environ if ambiente is None else ambiente, transporte, dormir, saida or sys.stdout, erro or sys.stderr)


if __name__ == "__main__":
    raise SystemExit(main())
