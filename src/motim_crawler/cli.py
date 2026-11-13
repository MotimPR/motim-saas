"""CLI: ``python -m motim_crawler <comando>``.

Todo comando roda em simulação por padrão. Gravar exige ``--apply``.

Códigos de saída:
  0 ok
  1 falha (rodada abortada, erro inesperado)
  2 argumento inválido
  3 banco ausente ou em versão errada
  4 trava ocupada (outra rodada)
  5 rodada parcial
  130 interrompida (Ctrl+C)
"""

from __future__ import annotations

import argparse
import sqlite3
import sys
from collections.abc import Mapping
from datetime import timedelta
from pathlib import Path
from typing import TextIO

from motim_crawler import __version__
from motim_crawler.abordagem import AbordagemRecusada, gravar_abordagem, marcar_abordado
from motim_crawler.adaptadores import AdaptadorFonte
from motim_crawler.arquivos import escrever_atomico
from motim_crawler.banco import ErroBanco, abrir, contar_por_status, criar_ou_migrar, listar_migracoes, pendentes
from motim_crawler.config import caminho_banco
from motim_crawler.etapas import ETAPAS, TETO_CHAMADAS_PADRAO
from motim_crawler.fila import (
    LISTA_DIREITO_USP,
    ForaDaLeva,
    Lista,
    carregar_para_fila,
    fila_de_abordagem,
    montar_leva_do_banco,
)
from motim_crawler.lapide import SegredoAusente, segredo_do_ambiente
from motim_crawler.motivos import Status
from motim_crawler.relogio import Relogio, ler_iso, relogio_sistema
from motim_crawler import rodada as motor
from motim_crawler.trava import TravaBanco, TravaOcupada

SAIDA_OK = 0
SAIDA_FALHA = 1
SAIDA_BANCO = 3
SAIDA_TRAVA = 4
SAIDA_PARCIAL = 5
SAIDA_INTERROMPIDA = 130


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="motim_crawler", description="Crawler do banco de relacionamento da Motim.")
    p.add_argument("--db", help="caminho do banco SQLite (padrão: MOTIM_DB ou data/motim.db)")
    p.add_argument("--version", action="version", version=__version__)
    sub = p.add_subparsers(dest="comando", required=True)

    init = sub.add_parser("init", help="cria o banco e aplica as migrações")
    init.add_argument("--apply", action="store_true", help="grava de verdade (sem isto, só simula)")

    sub.add_parser("status", help="mostra o estado do banco (só leitura)")

    rod = sub.add_parser("rodada", help="roda uma etapa")
    rod.add_argument("--etapa", required=True, choices=sorted(ETAPAS))
    rod.add_argument("--apply", action="store_true", help="grava e chama as fontes (sem isto, só simula)")
    rod.add_argument("--fonte", help="só esta fonte (fonte desligada só roda quando nomeada)")
    rod.add_argument("--lista", default="direito_usp")
    rod.add_argument("--teto-chamadas", type=int, default=TETO_CHAMADAS_PADRAO)

    rep = sub.add_parser("repontuar", help="recalcula a nota de todos do zero")
    rep.add_argument("--apply", action="store_true", help="grava (sem isto, só simula)")

    abo = sub.add_parser("abordado", help="registra a abordagem de quem está confirmado (o id vem do HubSpot)")
    abo.add_argument("--pessoa", type=int, required=True, help="id da pessoa no banco local")
    abo.add_argument("--lista", required=True, help="código da lista (ex.: direito_usp)")
    abo.add_argument("--hubspot-id", required=True, help="id do contato no HubSpot")
    abo.add_argument("--apply", action="store_true", help="grava (sem isto, só simula)")
    return p


def main(
    argv: list[str] | None = None,
    *,
    relogio: Relogio = relogio_sistema,
    adaptadores: Mapping[str, AdaptadorFonte] | None = None,
    saida: TextIO | None = None,
) -> int:
    saida = saida or sys.stdout
    args = _parser().parse_args(argv)
    banco = caminho_banco(args.db)

    def dizer(texto: str) -> None:
        print(texto, file=saida)

    try:
        if args.comando == "init":
            return _init(banco, args.apply, relogio, dizer)
        if args.comando == "status":
            return _status(banco, relogio, dizer)
        if args.comando == "abordado":
            return _abordado(banco, args.pessoa, args.lista, args.hubspot_id, args.apply, relogio, dizer)
        if args.comando == "repontuar":
            return _rodada(banco, "repontuar", args.apply, {}, relogio, adaptadores or {}, dizer)
        parametros = {"fonte": args.fonte, "lista": args.lista, "teto_chamadas": args.teto_chamadas}
        return _rodada(banco, args.etapa, args.apply, parametros, relogio, adaptadores or {}, dizer)
    except ErroBanco as exc:
        dizer(f"ERRO de banco: {exc}")
        return SAIDA_BANCO
    except TravaOcupada as exc:
        dizer(f"RECUSADO: {exc}")
        return SAIDA_TRAVA
    except SegredoAusente as exc:
        dizer(f"ERRO: {exc}")
        return SAIDA_FALHA


def _init(banco: Path, aplicar: bool, relogio: Relogio, dizer) -> int:
    if not aplicar:
        if banco.exists():
            conn = abrir_sem_conferir(banco)
            try:
                faltam = pendentes(conn)
            finally:
                conn.close()
        else:
            faltam = listar_migracoes()
            dizer(f"[simulação] criaria o banco em {banco}")
        nomes = ", ".join(m.nome for m in faltam) or "nenhuma"
        dizer(f"[simulação] migrações a aplicar: {nomes}. Use --apply para gravar.")
        return SAIDA_OK
    banco.parent.mkdir(parents=True, exist_ok=True)
    with TravaBanco(banco):
        antes, depois = criar_ou_migrar(banco)
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
        finally:
            conn.close()
    dizer(f"banco em {banco}: esquema {antes} -> {depois}.")
    if orfas:
        dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
    return SAIDA_OK


def abrir_sem_conferir(banco: Path) -> sqlite3.Connection:
    """Leitura da versão para o init em simulação, sem exigir esquema atual."""
    return sqlite3.connect(f"{banco.resolve().as_uri()}?mode=ro", uri=True)


def _status(banco: Path, relogio: Relogio, dizer) -> int:
    conn = abrir(banco, somente_leitura=True)
    try:
        por_status = contar_por_status(conn)
        total = conn.execute("SELECT count(*) FROM pessoas").fetchone()[0]
        dizer(f"banco: {banco}")
        dizer(f"pessoas: {total}")
        for status in Status:
            dizer(f"  {status.value}: {por_status.get(status.value, 0)}")
        soma = sum(por_status.values())
        dizer(f"total bate com a soma por status: {'sim' if soma == total else 'NÃO'} ({soma} de {total})")
        fila = fila_de_abordagem(conn, LISTA_DIREITO_USP, relogio=relogio)
        dizer(f"fila de abordagem ({LISTA_DIREITO_USP.codigo}): {len(fila)}")
        leva = montar_leva_do_banco(conn, LISTA_DIREITO_USP, relogio=relogio)
        fora = {razao: sum(1 for _, r in leva.ficam if r == razao) for razao in ForaDaLeva}
        dizer(f"próxima leva: {len(leva.entram)} (ficam para depois: {fora[ForaDaLeva.TETO_EMPRESA]} pelo teto "
              f"por empresa, {fora[ForaDaLeva.SEM_EMPRESA]} sem empresa)")
        abertas = conn.execute("SELECT count(*) FROM rodadas WHERE status = 'em_andamento'").fetchone()[0]
        dizer(f"rodadas em andamento: {abertas}")
        ultima_ok = conn.execute(
            "SELECT max(terminada_em) FROM rodadas WHERE status = 'ok' AND etapa = 'descoberta'").fetchone()[0]
        if ultima_ok:
            dias = (relogio() - ler_iso(ultima_ok)) // timedelta(days=1)
            dizer(f"dias desde a última descoberta ok: {dias}")
        else:
            dizer("dias desde a última descoberta ok: nenhuma descoberta ok ainda")
    finally:
        conn.close()
    return SAIDA_OK if soma == total else SAIDA_FALHA


def _abordado(banco: Path, pessoa_id: int, codigo_lista: str, hubspot_id: str, aplicar: bool, relogio: Relogio,
              dizer) -> int:
    lista = Lista(codigo_lista)
    quando = relogio()
    if not aplicar:
        conn = abrir(banco, somente_leitura=True)
        try:
            abordagem = marcar_abordado(carregar_para_fila(conn, pessoa_id, lista), lista, hubspot_id, quando)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
        dizer(f"[simulação] gravaria a abordagem da pessoa {pessoa_id} na lista {lista.codigo} "
              f"(HubSpot {abordagem.hubspot_id}, em {abordagem.abordado_em}).")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            abordagem = marcar_abordado(carregar_para_fila(conn, pessoa_id, lista), lista, hubspot_id, quando)
            gravar_abordagem(conn, pessoa_id, abordagem)
        except (LookupError, AbordagemRecusada) as exc:
            dizer(f"RECUSADO: {exc}")
            return SAIDA_FALHA
        finally:
            conn.close()
    dizer(f"abordagem gravada: pessoa {pessoa_id}, lista {lista.codigo}, HubSpot {abordagem.hubspot_id}, "
          f"em {abordagem.abordado_em}.")
    return SAIDA_OK


def _caminho_relatorio(banco: Path, rodada_id: int, etapa: str) -> Path:
    # Ao lado do banco (data/, fora do git e do vault).
    return banco.resolve().parent / "relatorios" / f"rodada-{rodada_id:05d}-{etapa}.md"


def _rodada(banco: Path, nome_etapa: str, aplicar: bool, parametros: dict, relogio: Relogio,
            adaptadores: Mapping[str, AdaptadorFonte], dizer) -> int:
    etapa = ETAPAS[nome_etapa]
    segredo = segredo_do_ambiente()
    if not aplicar:
        # Simulação: banco só leitura e nenhum adaptador chamado.
        conn = abrir(banco, somente_leitura=True, segredo=segredo)
        try:
            ctx = motor.Contexto(conn, relogio, parametros, adaptadores, segredo)
            plano = motor.simular(ctx, etapa)
        finally:
            conn.close()
        dizer(f"[simulação] etapa {nome_etapa}")
        for linha in plano.linhas:
            dizer(f"[simulação] {linha}")
        dizer("[simulação] nada gravado. Use --apply para gravar.")
        return SAIDA_OK

    with TravaBanco(banco):
        conn = abrir(banco, segredo=segredo)
        try:
            orfas = motor.reconciliar_orfas(conn, relogio)
            if orfas:
                dizer(f"{len(orfas)} rodada(s) órfã(s) fechada(s) como interrompida: {orfas}")
            ctx = motor.Contexto(conn, relogio, parametros, adaptadores, segredo)
            try:
                resultado = motor.executar(ctx, etapa)
            except motor.RodadaInterrompida as exc:
                _relatorio(conn, banco, exc.rodada_id, nome_etapa, dizer)
                dizer(f"rodada {exc.rodada_id} interrompida (Ctrl+C); gravada como interrompida.")
                return SAIDA_INTERROMPIDA
            except motor.RodadaAbortada as exc:
                _relatorio(conn, banco, exc.rodada_id, nome_etapa, dizer)
                dizer(f"rodada {exc.rodada_id} abortada: {exc.erro}")
                return SAIDA_FALHA
            _relatorio(conn, banco, resultado.rodada_id, nome_etapa, dizer)
        finally:
            conn.close()
    c = resultado.contadores
    dizer(
        f"rodada {resultado.rodada_id} ({nome_etapa}): {resultado.status.value}; chamadas={c.chamadas} "
        f"buscados={c.buscados} novos={c.novos} duplicados={c.duplicados} descartados={c.descartados} "
        f"alterados={c.alterados} erros={c.erros} pendentes={c.pendentes}"
    )
    return {
        motor.StatusRodada.OK: SAIDA_OK,
        motor.StatusRodada.PARCIAL: SAIDA_PARCIAL,
    }.get(resultado.status, SAIDA_FALHA)


def _relatorio(conn, banco: Path, rodada_id: int, etapa: str, dizer) -> None:
    destino = _caminho_relatorio(banco, rodada_id, etapa)
    escrever_atomico(destino, motor.resumo_markdown(conn, rodada_id))
    dizer(f"resumo em {destino}")
