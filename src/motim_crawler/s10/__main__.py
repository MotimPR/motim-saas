"""Linha de comando do S10: ``python -m motim_crawler.s10 simular``.

Só existe a simulação: lê as fontes e escreve o relatório e o lote numa pasta.
Nada grava no banco central.

Códigos de saída, como os da CLI do crawler:
  0 ok
  1 falha (nenhuma fonte foi lida, ou erro não previsto: o log traz só o tipo e o lugar)
  2 argumento ou configuração inválida
  5 rodada parcial (alguma fonte falhou; o relatório diz qual)
  7 não configurado (falta a página da Motim sobre o crawler): nada rodou
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import traceback
from datetime import date, datetime, timezone
from pathlib import Path

from motim_crawler import ia as ia_cliente
from motim_crawler.ia_config import ErroConfigIA
from motim_crawler.ia_config import carregar_config as carregar_config_ia
from motim_crawler.paginas.transporte import transporte_urllib
from motim_crawler.s10 import gravar as gravacao
from motim_crawler.s10.cliente import ClienteFeeds
from motim_crawler.s10.config import ErroConfigS10, carregar_config
from motim_crawler.s10.feeds import BRASILIA
from motim_crawler.s10.simulacao import montar_lote, relatorio, simular

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_PARCIAL, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 5, 7


def main(argv: list[str] | None = None, *, transporte=transporte_urllib, hoje: date | None = None,
         dormir=None, saida=None, erro=None, cliente_ia_pronto=None, conexao_pronta=None) -> int:
    # A saída é resolvida na chamada, não na definição, para valer a do momento.
    saida, erro = saida or sys.stdout, erro or sys.stderr
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.s10", description="S10: captação de investimento e M&A")
    sub = parser.add_subparsers(dest="comando", required=True)
    sim = sub.add_parser("simular", help="lê as fontes, classifica e escreve o relatório; não grava em banco")
    sim.add_argument("--dias", type=int, default=30, help="quantos dias para trás (padrão: 30; histórico: 365)")
    sim.add_argument("--saida", required=True, help="pasta onde ficam relatorio.md e lote.json")
    sim.add_argument("--config", help="caminho do s10.toml (padrão: config/s10.toml)")
    grv = sub.add_parser("gravar", help=f"grava o lote no banco central pela conexão de {gravacao.VARIAVEL_URL}")
    grv.add_argument("--lote", required=True, help="o lote.json escrito pela simulação")
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code == 0 else SAIDA_ARGUMENTO
    if args.comando == "gravar":
        return _gravar(args.lote, conexao_pronta, saida, erro)
    if not 1 <= args.dias <= 730:
        print("erro: --dias precisa ficar entre 1 e 730", file=erro)
        return SAIDA_ARGUMENTO
    try:
        config = carregar_config(args.config)
    except ErroConfigS10 as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    if config.contato is None:
        print("erro: [user_agent] contato está \"a definir\" no s10.toml. Sem um contato no User-Agent "
              "nenhum pedido sai.", file=erro)
        return SAIDA_SEM_CONFIGURAR

    hoje = hoje or datetime.now(timezone.utc).astimezone(BRASILIA).date()
    extras = {"dormir": dormir} if dormir else {}
    cliente = ClienteFeeds(transporte, contato=config.contato, timeout=config.timeout,
                           intervalo_host=config.intervalo_host, teto_pedidos=config.teto_pedidos,
                           teto_bytes=config.teto_bytes, **extras)
    cliente_ia, ia_sem_chave = None, False
    if config.ia_ligada:
        if cliente_ia_pronto is not None:
            cliente_ia = cliente_ia_pronto
        elif os.environ.get(ia_cliente.VARIAVEL_TOKEN, "").strip():
            try:
                cliente_ia = ia_cliente.ClienteAnthropic(modelo=carregar_config_ia().modelo, max_tokens=8000,
                                                         timeout=120.0)
            except (ErroConfigIA, ia_cliente.ErroConfiguracaoIA) as exc:
                print(f"aviso: leitura por IA desligada nesta rodada: {exc}", file=erro)
        else:
            ia_sem_chave = True
    resultado = simular(cliente, config, hoje=hoje, dias=args.dias, cliente_ia=cliente_ia, ia_sem_chave=ia_sem_chave)

    pasta = Path(args.saida)
    pasta.mkdir(parents=True, exist_ok=True)
    (pasta / "relatorio.md").write_text(relatorio(resultado), encoding="utf-8")
    lote = montar_lote(resultado, lote=f"s10-simulacao-{hoje.isoformat()}")
    (pasta / "lote.json").write_text(json.dumps(lote, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"simulação: {len(resultado.lidas)} matérias, {len(resultado.operacoes)} operações, "
          f"{cliente.pedidos} pedidos. Relatório em {pasta / 'relatorio.md'}.", file=saida)
    if resultado.nada_lido:
        print("erro: nenhuma fonte foi lida", file=erro)
        return SAIDA_FALHA
    if resultado.houve_falha:
        print("aviso: alguma fonte falhou; veja a seção Fontes do relatório", file=erro)
        return SAIDA_PARCIAL
    return SAIDA_OK


def _gravar(caminho: str, conexao_pronta, saida, erro) -> int:
    try:
        lote = gravacao.ler_lote(caminho)
    except gravacao.ErroGravacao as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    conexao = conexao_pronta
    if conexao is None:
        url = gravacao.url_do_ambiente()
        if url is None:
            print(f"erro: {gravacao.VARIAVEL_URL} não definido: a gravação está desligada e nada foi gravado.", file=erro)
            return SAIDA_SEM_CONFIGURAR
        try:
            conexao = gravacao.conectar(url)
        except gravacao.ErroGravacao as exc:
            print(f"erro: {exc}", file=erro)
            return SAIDA_FALHA
    try:
        resumo = gravacao.gravar(lote, conexao)
    except gravacao.ErroGravacao as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    finally:
        if conexao_pronta is None:
            conexao.close()
    print("gravação: " + json.dumps(resumo, ensure_ascii=False, sort_keys=True), file=saida)
    return SAIDA_OK


def executar(argv: list[str] | None = None) -> int:
    """A entrada da linha de comando. O log do Actions é público, e a mensagem de um erro não previsto pode levar
    texto de um feed (um número que não se lê, uma data fora da faixa): saem só o tipo e o lugar."""
    try:
        return main(argv)
    except Exception as exc:  # noqa: BLE001
        onde = traceback.extract_tb(exc.__traceback__)[-1]
        print(f"erro: {type(exc).__name__} em {Path(onde.filename).name}, linha {onde.lineno}", file=sys.stderr)
        return SAIDA_FALHA


if __name__ == "__main__":
    raise SystemExit(executar())
