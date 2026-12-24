"""Linha de comando do clipping (MOT-430).

``python -m motim_crawler.clipping carregar --marca SLUG [--links ARQ] [--gravar]``
``python -m motim_crawler.clipping checar --marca SLUG [--limite N] [--abrir --contato URL_OU_EMAIL]``
``python -m motim_crawler.clipping carregar-planilha --marca SLUG --planilha ANO=ARQ.csv [...] [--nome NOME] [--fora ARQ]
[--rotulos ARQ] [--gravar]``
``python -m motim_crawler.clipping carregar-matriz --arquivo ARQ.csv [--sem-tier ARQ.csv] [--gravar]``

Os quatro são simulação por padrão: ``carregar`` sem ``--gravar`` não abre conexão, e ``checar`` sem ``--abrir`` lê os
links do banco e não abre nenhum, e ``carregar-planilha`` sem ``--gravar`` não abre conexão; ``carregar-matriz`` sem
``--gravar`` só lê os veículos do banco. Variáveis de ambiente para gravar ou ler: ``SUPABASE_URL`` e ``SUPABASE_SECRET_KEY``
(a chave secreta, ``sb_secret_…``). Detalhes em ``carga`` e em ``checagem``.
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path
from typing import TextIO

from motim_crawler.clipping import carga, carga_matriz, carga_planilha, checagem
from motim_crawler.clipping.api import ClienteApi, ErroApi, conferir_ambiente
from motim_crawler.http import Transporte, transporte_urllib
from motim_crawler.paginas.transporte import Transporte as TransportePaginas
from motim_crawler.relogio import Relogio, relogio_sistema

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 7
LINKS_PADRAO = Path("config/geo/links")


def _argumentos() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.clipping")
    sub = parser.add_subparsers(dest="comando", required=True)
    p = sub.add_parser("carregar", help="carrega o cadastro de links de PR da marca no esquema clipping")
    p.add_argument("--marca", required=True)
    p.add_argument("--links", help="arquivo de links (padrão: config/geo/links/<marca>.toml)")
    p.add_argument("--gravar", action="store_true", help="grava no banco (sem ele, só simula)")
    p = sub.add_parser("carregar-planilha", help="carrega as planilhas de resultados de um cliente (só o que é novo)")
    p.add_argument("--marca", required=True, help="o slug do cliente em clipping.clientes")
    p.add_argument("--planilha", action="append", required=True, metavar="ANO=ARQ.csv",
                   help="a aba de mensuração de um ano, em CSV, com a coluna link (repita para cada ano)")
    p.add_argument("--nome", default="", help="o nome do cliente na tela, só para criar o cliente (fica no banco)")
    p.add_argument("--fora", help="grava neste CSV a lista do que ficou de fora (ano, linha, motivo, link)")
    p.add_argument("--rotulos", help="grava neste CSV o conteúdo original de cada matéria (entrevista, artigo...)")
    p.add_argument("--gravar", action="store_true", help="grava no banco (sem ele, só simula)")
    p = sub.add_parser("carregar-matriz", help="carrega a matriz de veículos da operação no tier dos veículos")
    p.add_argument("--arquivo", required=True, help="CSV com veiculo,tier,subtipo,situacao (fora do repositório)")
    p.add_argument("--sem-tier", help="grava neste CSV os veículos do banco que ficam sem tier")
    p.add_argument("--gravar", action="store_true", help="grava no banco (sem ele, só lê o banco e simula)")
    p = sub.add_parser("checar", help="abre os links das matérias da marca e grava se a página existe")
    p.add_argument("--marca", required=True)
    p.add_argument("--limite", type=int, help="abre no máximo N links (os de menor id)")
    p.add_argument("--abrir", action="store_true", help="abre os links de verdade (sem ele, só simula)")
    p.add_argument("--contato", help="URL da página sobre o robô ou e-mail da empresa, para o User-Agent")
    return parser


def _cliente_api(ambiente: Mapping[str, str], transporte: Transporte, dormir: Callable[[float], None],
                 erro: TextIO) -> ClienteApi | None:
    conferido = conferir_ambiente(ambiente)
    if isinstance(conferido, str):
        print(conferido, file=erro)
        return None
    url, chave = conferido
    return ClienteApi(url, chave, transporte, dormir)


def _carregar(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte,
              dormir: Callable[[float], None], saida: TextIO, erro: TextIO) -> int:
    caminho = Path(args.links) if args.links else LINKS_PADRAO / f"{args.marca}.toml"
    try:  # ler_cadastro recusa o arquivo que não se chama <marca>.toml, antes de qualquer pedido
        materias = carga.ler_cadastro(caminho, args.marca)
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    if not args.gravar:
        carga.relatar_simulacao(materias, saida)
        return SAIDA_OK
    api = _cliente_api(ambiente, transporte, dormir, erro)
    if api is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        resultado = carga.carregar(api, materias, args.marca)
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    carga.relatar(resultado, len(materias), saida)
    return SAIDA_OK


def _planilhas(valores: Sequence[str]) -> list[tuple[int, Path]]:
    saida = []
    for valor in valores:
        ano, sep, caminho = valor.partition("=")
        if not sep or not ano.isdigit() or not 1990 <= int(ano) <= 2100 or not caminho:
            raise carga.ErroCarga(f"--planilha fora do formato ANO=ARQ.csv: {valor.split('=')[0]}")
        saida.append((int(ano), Path(caminho)))
    return saida


def _carregar_planilha(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte,
                       dormir: Callable[[float], None], saida: TextIO, erro: TextIO) -> int:
    try:
        if not carga.MARCA.match(args.marca):
            raise carga.ErroCarga("marca precisa ser um slug (minúsculas, dígitos e hífen)")
        leitura = carga_planilha.ler_planilhas(_planilhas(args.planilha))
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    carga_planilha.relatar_leitura(leitura, saida)
    if args.fora:
        carga_planilha.gravar_fora(leitura, Path(args.fora))
    if args.rotulos:
        carga_planilha.gravar_rotulos(leitura, Path(args.rotulos))
    if not args.gravar:
        print("simulação: nada foi gravado (passe --gravar para gravar só o que é novo)", file=saida)
        return SAIDA_OK
    api = _cliente_api(ambiente, transporte, dormir, erro)
    if api is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        resultado = carga_planilha.carregar(api, leitura.materias, args.marca, args.nome)
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    carga_planilha.relatar(resultado, len(leitura.materias), saida)
    return SAIDA_OK


def _carregar_matriz(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte,
                     dormir: Callable[[float], None], saida: TextIO, erro: TextIO) -> int:
    try:
        matriz = carga_matriz.ler_matriz(Path(args.arquivo))
        if args.sem_tier:
            carga_matriz.conferir_destino(Path(args.sem_tier), Path(args.arquivo))
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    api = _cliente_api(ambiente, transporte, dormir, erro)
    if api is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        if args.gravar:
            plano = carga_matriz.carregar(api, matriz)
        else:
            plano = carga_matriz.planejar(matriz, carga_matriz.ler_banco(api))
    except carga.ErroCarga as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    carga_matriz.relatar(matriz, plano, args.gravar, saida)
    if args.sem_tier:
        try:
            carga_matriz.gravar_sem_tier(plano, Path(args.sem_tier))
        except carga.ErroCarga as exc:
            print(f"erro: {exc}", file=erro)
            return SAIDA_FALHA
    return SAIDA_OK


def _checar(args: argparse.Namespace, ambiente: Mapping[str, str], transporte: Transporte,
            transporte_links: TransportePaginas, dormir: Callable[[float], None], relogio: Relogio,
            saida: TextIO, erro: TextIO) -> int:
    if args.limite is not None and args.limite < 1:
        print("erro: --limite precisa ser 1 ou mais", file=erro)
        return SAIDA_ARGUMENTO
    if args.abrir:
        try:
            checagem.user_agent(args.contato or "")
        except ValueError:
            print("erro: --abrir pede --contato (URL http(s) da página sobre o robô ou e-mail da empresa, em ASCII, "
                  "sem espaço)", file=erro)
            return SAIDA_ARGUMENTO
    if not carga.MARCA.match(args.marca):
        print("erro: marca precisa ser um slug (minúsculas, dígitos e hífen)", file=erro)
        return SAIDA_ARGUMENTO
    api = _cliente_api(ambiente, transporte, dormir, erro)
    if api is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        links = checagem.links_da_marca(api, args.marca)
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    if args.limite is not None:
        links = links[:args.limite]
    hosts = {checagem.host_de(url) for _, url in links}
    if not args.abrir:
        print(f"simulação: {len(links)} links da marca {args.marca} seriam abertos, em {len(hosts)} hosts; nenhum foi "
              "aberto (passe --abrir e --contato para abrir)", file=saida)
        return SAIDA_OK
    cliente = checagem.ClienteLinks(transporte_links, contato=args.contato, dormir=dormir)
    try:
        contagem = checagem.rodar(api, cliente, links, relogio, saida)
    except ErroApi as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    partes = ", ".join(f"{r} {contagem[r]}" for r in checagem.RESULTADOS if r in contagem)
    print(f"checagem: {len(links)} links em {len(hosts)} hosts; {partes}; {cliente.pedidos} pedidos; gravado no banco",
          file=saida)
    return SAIDA_OK


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         transporte_links: TransportePaginas = checagem.transporte_checagem, ambiente: Mapping[str, str] | None = None,
         saida: TextIO | None = None, erro: TextIO | None = None, dormir: Callable[[float], None] | None = None,
         relogio: Relogio = relogio_sistema) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    dormir = dormir or time.sleep
    if args.comando == "carregar":
        return _carregar(args, ambiente, transporte, dormir, saida, erro)
    if args.comando == "carregar-planilha":
        return _carregar_planilha(args, ambiente, transporte, dormir, saida, erro)
    if args.comando == "carregar-matriz":
        return _carregar_matriz(args, ambiente, transporte, dormir, saida, erro)
    return _checar(args, ambiente, transporte, transporte_links, dormir, relogio, saida, erro)


if __name__ == "__main__":
    raise SystemExit(main())
