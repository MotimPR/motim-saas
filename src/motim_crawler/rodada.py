"""Motor de rodada: simulação por padrão, gravação com --apply.

- Simulação: só ``planejar``. Nada é gravado e nenhum adaptador é chamado.
- Gravação: abre a linha da rodada (``em_andamento``), executa, e fecha a
  linha no ``finally`` com status e contadores, inclusive em erro e em Ctrl+C
  (``interrompida``).
- Na largada de todo comando que grava, logo depois da trava, as linhas que
  ficaram ``em_andamento`` viram ``interrompida``: queda, kill e reinício não
  rodam tratador nenhum, e o Ctrl+C sozinho não cobre esses casos.
"""

from __future__ import annotations

import json
from collections import Counter
from collections.abc import Mapping
from dataclasses import dataclass, field
from enum import StrEnum
from typing import Protocol

from motim_crawler import VERSAO_REGRAS, __version__
from motim_crawler.adaptadores import AdaptadorFonte
from motim_crawler.banco import Conexao, desfazer_se_aberta
from motim_crawler.motivos import Motivo
from motim_crawler.relogio import Relogio, agora_iso


class StatusRodada(StrEnum):
    EM_ANDAMENTO = "em_andamento"
    OK = "ok"
    PARCIAL = "parcial"
    ABORTADA = "abortada"
    INTERROMPIDA = "interrompida"


@dataclass
class Contadores:
    chamadas: int = 0
    buscados: int = 0
    novos: int = 0
    duplicados: int = 0
    descartados: int = 0
    alterados: int = 0
    erros: int = 0
    pendentes: int = 0
    descartes_por_motivo: Counter[Motivo] = field(default_factory=Counter)

    def descartar(self, motivo: Motivo) -> None:
        # Todo descarte passa por aqui e leva um Motivo do enum.
        if not isinstance(motivo, Motivo):
            raise TypeError(f"descarte sem motivo do vocabulário: {motivo!r}")
        self.descartados += 1
        self.descartes_por_motivo[motivo] += 1


@dataclass
class Contexto:
    conn: Conexao
    relogio: Relogio
    parametros: dict[str, object]
    adaptadores: Mapping[str, AdaptadorFonte] = field(default_factory=dict)
    segredo: bytes | None = None


@dataclass(frozen=True)
class Plano:
    linhas: list[str]
    chamadas_estimadas: int = 0


class Etapa(Protocol):
    nome: str

    def escopo(self, ctx: Contexto) -> str: ...

    def planejar(self, ctx: Contexto) -> Plano: ...

    def executar(self, ctx: Contexto, rodada_id: int, contadores: Contadores) -> StatusRodada: ...


class RodadaInterrompida(Exception):
    def __init__(self, rodada_id: int) -> None:
        super().__init__(f"rodada {rodada_id} interrompida")
        self.rodada_id = rodada_id


class RodadaAbortada(Exception):
    def __init__(self, rodada_id: int, erro: str) -> None:
        super().__init__(f"rodada {rodada_id} abortada: {erro}")
        self.rodada_id = rodada_id
        self.erro = erro


@dataclass(frozen=True)
class ResultadoRodada:
    rodada_id: int
    status: StatusRodada
    contadores: Contadores


def reconciliar_orfas(conn: Conexao, relogio: Relogio) -> list[int]:
    """Fecha como ``interrompida`` toda rodada que ficou aberta. Chamar depois da trava."""
    agora = agora_iso(relogio)
    ids = [r[0] for r in conn.execute("SELECT id FROM rodadas WHERE status = 'em_andamento' ORDER BY id")]
    if ids:
        conn.execute(
            """
            UPDATE rodadas
               SET status = 'interrompida',
                   terminada_em = CASE WHEN ? > iniciada_em THEN ? ELSE iniciada_em END,
                   erro = coalesce(erro, 'rodada órfã: o processo terminou sem fechar a linha; fechada na largada seguinte')
             WHERE status = 'em_andamento'
            """,
            (agora, agora),
        )
    return ids


def _abrir_linha(ctx: Contexto, etapa: Etapa) -> int:
    cursor = ctx.conn.execute(
        """
        INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em)
        VALUES (?, 'em_andamento', ?, ?, ?, ?, ?)
        RETURNING id
        """,
        (etapa.nome, etapa.escopo(ctx), json.dumps(ctx.parametros, sort_keys=True, default=str),
         __version__, VERSAO_REGRAS, agora_iso(ctx.relogio)),
    )
    return int(cursor.fetchone()[0])


def _fechar_linha(ctx: Contexto, rodada_id: int, status: StatusRodada, c: Contadores, erro: str | None) -> None:
    # terminada_em é o maior entre o agora e o início: relógio que volta não grava fim antes do início.
    agora = agora_iso(ctx.relogio)
    ctx.conn.execute(
        """
        UPDATE rodadas
           SET status = ?, terminada_em = CASE WHEN ? > iniciada_em THEN ? ELSE iniciada_em END,
               chamadas = ?, buscados = ?, novos = ?,
               duplicados = ?, descartados = ?, alterados = ?, erros = ?, pendentes = ?,
               descartes_por_motivo = ?, erro = ?
         WHERE id = ?
        """,
        (status.value, agora, agora, c.chamadas, c.buscados, c.novos, c.duplicados,
         c.descartados, c.alterados, c.erros, c.pendentes,
         json.dumps({m.value: n for m, n in sorted(c.descartes_por_motivo.items())}),
         erro, rodada_id),
    )


def simular(ctx: Contexto, etapa: Etapa) -> Plano:
    return etapa.planejar(ctx)


def executar(ctx: Contexto, etapa: Etapa) -> ResultadoRodada:
    rodada_id = _abrir_linha(ctx, etapa)
    contadores = Contadores()
    status = StatusRodada.ABORTADA
    erro: str | None = None
    try:
        status = etapa.executar(ctx, rodada_id, contadores)
    except KeyboardInterrupt:
        status = StatusRodada.INTERROMPIDA
        erro = "Ctrl+C"
        raise RodadaInterrompida(rodada_id) from None
    except Exception as exc:
        status = StatusRodada.ABORTADA
        erro = f"{type(exc).__name__}: {exc}"[:500]
        raise RodadaAbortada(rodada_id, erro) from exc
    finally:
        # O que estava no meio de uma pessoa volta; o que já foi gravado fica.
        desfazer_se_aberta(ctx.conn)
        _fechar_linha(ctx, rodada_id, status, contadores, erro)
    return ResultadoRodada(rodada_id, status, contadores)


def resumo_markdown(conn: Conexao, rodada_id: int) -> str:
    """Resumo da rodada, lido só da tabela de rodadas. Números agregados, sem nomes."""
    r = conn.execute("SELECT * FROM rodadas WHERE id = ?", (rodada_id,)).fetchone()
    motivos = json.loads(r["descartes_por_motivo"])
    linhas = [
        f"# Rodada {r['id']}: {r['etapa']}",
        "",
        f"- Status: {r['status']}",
        f"- Escopo: {r['escopo']}",
        f"- Início: {r['iniciada_em']}; fim: {r['terminada_em']}",
        f"- Versão do código: {r['versao']}; versão das regras: {r['versao_regras']}",
        "",
        "Medido nesta rodada:",
        "",
    ]
    if r["etapa"] == "importacao":
        # Importação de conjunto inteiro: cada linha lida chega a um destino só.
        parametros = json.loads(r["parametros"])
        linhas += [
            f"- Linhas lidas: {r['buscados']}",
            f"- Pessoas novas: {r['novos']}",
            f"- Atualizadas: {r['alterados']}",
            f"- Reencontradas sem mudança: {r['duplicados']}",
            f"- Ignoradas: {r['descartados']}",
        ]
        for arquivo in parametros.get("arquivos", []):
            linhas.append(f"- Arquivo: {arquivo['nome']}, {arquivo['linhas']} linha(s), sha256 {arquivo['sha256'][:16]}")
        resultado = parametros.get("resultado", {})
        if resultado:
            linhas += ["", "Resultado da carga:", ""]
            linhas += [f"- {chave}: {valor}" for chave, valor in sorted(resultado.items())]
        titulo_motivos = "Ignoradas por motivo:"
    else:
        linhas += [
            f"- Chamadas: {r['chamadas']}",
            f"- Resultados buscados: {r['buscados']}",
            f"- Novos: {r['novos']}",
            f"- Duplicados: {r['duplicados']}",
            f"- Descartados: {r['descartados']}",
            f"- Alterados: {r['alterados']}",
            f"- Erros: {r['erros']}",
            f"- Pendentes: {r['pendentes']}",
        ]
        titulo_motivos = "Descartes por motivo:"
        resultado = json.loads(r["parametros"]).get("resultado", {})
        if resultado:
            linhas += ["", "Resultado:", ""]
            linhas += [f"- {chave}: {valor}" for chave, valor in sorted(resultado.items())]
    if motivos:
        linhas += ["", titulo_motivos, ""]
        linhas += [f"- {motivo}: {n}" for motivo, n in motivos.items()]
    if r["erro"]:
        linhas += ["", f"Erro: {r['erro']}"]
    return "\n".join(linhas) + "\n"
