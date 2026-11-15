"""Etapa do gate: grava o status da lista e a terceira camada (passo 4 do crawler).

O gate é a etapa 3 do pipeline da proposta e também a reconfirmação de cargo:

- em análise vai a qualificado, a confirmar (falta campo mínimo), estacionado
  (veto, cargo fora do recorte, CRM: reversível) ou descartado (só a âncora);
- quem já está em qualificado, a confirmar ou estacionado é reavaliado, e
  volta quando o motivo some (o veto saiu do HubSpot, o cargo mudou);
- confirmado é o fim da linha: só sai pela reconfirmação de cargo, para
  a_confirmar (cargo conferido há mais de ``DIAS_VALIDADE_CARGO`` dias, que é
  o que manda a pessoa para a lista de reconfirmação do Cowork) ou pausado;
- pausado não volta pelo gate: volta pela lista de reconfirmação do Cowork,
  depois do prazo (``fila.pausado_volta_a_reconfirmar``);
- a confirmar com motivo inconclusivo (a conferência não concluiu, erro de
  fonte) fica como está: só evidência nova, pela conferência, o tira dali;
- candidato é do enriquecimento, e descartado não volta.

A decisão é sempre ``fila.elegivel_para_abordar`` (status pela
``status_a_gravar``, terceira camada pela ``situacao_na_fila``): a mesma
função que decide a fila, a leva, a lista do Cowork e a abordagem. A terceira
camada vai para ``elegibilidade_lista``, uma linha por pessoa e lista, e toda
saída da fila leva motivo do vocabulário fechado (CHECK no banco).

Sem exclusões frescas do HubSpot, o gate não grava nada: a rodada é abortada
antes de olhar qualquer pessoa (falha fechado, como a fila). Simulação por
padrão; ``--apply`` grava, pessoa a pessoa, e falha numa pessoa conta como
erro sem parar o laço.
"""

from __future__ import annotations

import json
import sqlite3
from collections import Counter
from dataclasses import dataclass, replace

from motim_crawler.fila import (
    HORAS_VALIDADE_EXCLUSOES,
    MOTIVO_VALOR_GATE,
    Lista,
    bloqueio_por_exclusoes,
    carregar_para_fila,
    elegivel_para_abordar,
    fila_de_abordagem,
    montar_leva_do_banco,
    mudar_status_na_lista,
    situacao_na_fila,
    status_a_gravar,
    ultima_sincronizacao_exclusoes,
)
from motim_crawler.motivos import CATEGORIA, Categoria, Motivo, SituacaoFila, Status
from motim_crawler.relogio import Relogio, agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada

ETAPA_GATE = "gate"

# Status que o gate move por conta própria (além da reconfirmação de cargo do
# confirmado). Candidato é do enriquecimento; descartado (a âncora) e pausado
# (posição nova fora do perfil) não voltam pelo gate.
STATUS_DO_GATE: frozenset[Status] = frozenset({
    Status.EM_ANALISE, Status.QUALIFICADO, Status.A_CONFIRMAR, Status.ESTACIONADO,
})

# MOTIVO_VALOR_GATE mora em fila.py, com quem pausa (PAUSAS_DA_AUTOMACAO); o
# import acima o deixa disponível daqui para quem já o usava.
_REEXPORTADAS = (MOTIVO_VALOR_GATE,)


class ExclusoesNaoFrescas(RuntimeError):
    """Sem exclusões frescas do HubSpot, o gate não grava status (falha fechado)."""


@dataclass(frozen=True)
class DecisaoGate:
    pessoa_id: int
    status: Status
    motivo: Motivo | None
    # Status e motivo novos na lista; None quando o status fica.
    novo: tuple[Status, Motivo | None] | None
    situacao: SituacaoFila
    motivo_situacao: Motivo | None
    disparados: tuple[Motivo, ...]


def _espera_evidencia_nova(status: Status, motivo: Motivo | None) -> bool:
    return status in (Status.A_CONFIRMAR, Status.ESTACIONADO) and motivo is not None \
        and CATEGORIA[motivo] == Categoria.INCONCLUSIVO


def decidir(conn: sqlite3.Connection, pessoa_id: int, lista: Lista, *, relogio: Relogio,
            horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> DecisaoGate:
    """O que o gate gravaria para uma pessoa numa lista, sem gravar nada."""
    linha = conn.execute(
        "SELECT pl.status, pl.motivo FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "WHERE pl.pessoa_id = ? AND l.codigo = ?", (pessoa_id, lista.codigo)).fetchone()
    status = Status(linha["status"])
    motivo = Motivo(linha["motivo"]) if linha["motivo"] else None
    pessoa = carregar_para_fila(conn, pessoa_id, lista)
    elegibilidade = elegivel_para_abordar(pessoa, lista, relogio=relogio,
                                          horas_validade_exclusoes=horas_validade_exclusoes)
    novo: tuple[Status, Motivo | None] | None = None
    if status == Status.CONFIRMADO or (status in STATUS_DO_GATE and not _espera_evidencia_nova(status, motivo)):
        novo = status_a_gravar(status, elegibilidade)
        if novo == (status, motivo):
            novo = None
    final_status, final_motivo = novo if novo is not None else (status, motivo)
    if novo is not None:
        # A terceira camada olha o status que fica gravado.
        elegibilidade = elegivel_para_abordar(replace(pessoa, status_lista=final_status), lista, relogio=relogio,
                                              horas_validade_exclusoes=horas_validade_exclusoes)
    situacao, motivo_situacao, disparados = situacao_na_fila(final_status, final_motivo, elegibilidade)
    return DecisaoGate(pessoa_id, status, motivo, novo, situacao, motivo_situacao, disparados)


def _pessoas_da_lista(conn: sqlite3.Connection, lista: Lista) -> list[int]:
    return [r[0] for r in conn.execute(
        "SELECT pl.pessoa_id FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "JOIN pessoas p ON p.id = pl.pessoa_id "
        "WHERE l.codigo = ? AND pl.status <> ? AND p.mesclada_em IS NULL ORDER BY pl.pessoa_id",
        (lista.codigo, Status.CANDIDATO.value))]


def _id_lista(conn: sqlite3.Connection, lista: Lista) -> int:
    linha = conn.execute("SELECT id FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone()
    if linha is None:
        raise ValueError(f"lista desconhecida: {lista.codigo}")
    return int(linha[0])


def _gravar_situacao(conn: sqlite3.Connection, decisao: DecisaoGate, lista_id: int, rodada_id: int,
                     agora: str) -> bool:
    """Grava a terceira camada. Devolve True se a situação ou o motivo mudaram."""
    antes = conn.execute("SELECT situacao, motivo FROM elegibilidade_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (decisao.pessoa_id, lista_id)).fetchone()
    motivo = decisao.motivo_situacao.value if decisao.motivo_situacao else None
    conn.execute(
        """
        INSERT INTO elegibilidade_lista (pessoa_id, lista_id, situacao, motivo, disparados, rodada_id, avaliada_em)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (pessoa_id, lista_id) DO UPDATE SET
            situacao = excluded.situacao, motivo = excluded.motivo, disparados = excluded.disparados,
            rodada_id = excluded.rodada_id, avaliada_em = excluded.avaliada_em
        """,
        (decisao.pessoa_id, lista_id, decisao.situacao.value, motivo,
         json.dumps([m.value for m in decisao.disparados]), rodada_id, agora))
    return antes is None or (antes["situacao"], antes["motivo"]) != (decisao.situacao.value, motivo)


class Gate:
    """Etapa ``gate``: grava o status da lista e a terceira camada, pela função única de elegibilidade."""

    nome = ETAPA_GATE

    def escopo(self, ctx: Contexto) -> str:
        return f"lista={ctx.parametros.get('lista', 'direito_usp')}"

    @staticmethod
    def _lista(ctx: Contexto) -> Lista:
        return Lista(str(ctx.parametros.get("lista") or "direito_usp"))

    @staticmethod
    def _horas(ctx: Contexto) -> int:
        return int(ctx.parametros.get("horas_validade_exclusoes") or HORAS_VALIDADE_EXCLUSOES)

    def _bloqueio(self, ctx: Contexto) -> Motivo | None:
        return bloqueio_por_exclusoes(ultima_sincronizacao_exclusoes(ctx.conn), ctx.relogio(), self._horas(ctx))

    def planejar(self, ctx: Contexto) -> Plano:
        """Simulação: lê o banco e decide, sem gravar nada."""
        lista = self._lista(ctx)
        _id_lista(ctx.conn, lista)
        bloqueio = self._bloqueio(ctx)
        if bloqueio is not None:
            return Plano([f"sem exclusões frescas do HubSpot ({bloqueio.value}): o gate não gravaria nada "
                          "(rode antes hubspot sincronizar-exclusoes --apply)."])
        transicoes: Counter[str] = Counter()
        situacoes: Counter[str] = Counter()
        for pessoa_id in _pessoas_da_lista(ctx.conn, lista):
            d = decidir(ctx.conn, pessoa_id, lista, relogio=ctx.relogio, horas_validade_exclusoes=self._horas(ctx))
            situacoes[d.situacao.value] += 1
            if d.novo is not None:
                para = d.novo[0].value + (f" ({d.novo[1].value})" if d.novo[1] else "")
                transicoes[f"{d.status.value} -> {para}"] += 1
        linhas = [f"lista {lista.codigo}: {sum(situacoes.values())} pessoa(s) avaliadas (candidatos ficam para "
                  "o enriquecimento)."]
        linhas += [f"mudaria: {chave}: {n}" for chave, n in sorted(transicoes.items())] or ["nenhum status mudaria."]
        linhas.append("terceira camada: " + (", ".join(f"{s}={n}" for s, n in sorted(situacoes.items())) or "vazia"))
        return Plano(linhas)

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        lista = self._lista(ctx)
        lista_id = _id_lista(conn, lista)
        bloqueio = self._bloqueio(ctx)
        if bloqueio is not None:
            raise ExclusoesNaoFrescas(f"sem exclusões frescas do HubSpot ({bloqueio.value}): o gate não grava status")
        agora = agora_iso(ctx.relogio)
        horas = self._horas(ctx)
        resultado: Counter[str] = Counter()
        for pessoa_id in _pessoas_da_lista(conn, lista):
            c.buscados += 1
            try:
                conn.execute("BEGIN")
                d = decidir(conn, pessoa_id, lista, relogio=ctx.relogio, horas_validade_exclusoes=horas)
                if d.novo is not None:
                    novo, motivo = d.novo
                    mudar_status_na_lista(conn, pessoa_id, lista_id, novo, motivo,
                                          MOTIVO_VALOR_GATE if motivo else None, agora)
                    resultado[f"status_{d.status.value}_para_{novo.value}"] += 1
                if _gravar_situacao(conn, d, lista_id, rodada_id, agora):
                    resultado["situacoes_mudadas"] += 1
                conn.execute("COMMIT")
            except Exception:
                # Falha numa pessoa é erro da rodada, nunca veto: o laço segue.
                if conn.in_transaction:
                    conn.execute("ROLLBACK")
                c.erros += 1
                continue
            resultado[f"situacao_{d.situacao.value}"] += 1
            if d.motivo_situacao is not None:
                resultado[f"saida_{d.motivo_situacao.value}"] += 1
            if d.novo is None:
                c.duplicados += 1
            elif d.novo[0] == Status.DESCARTADO and d.novo[1] is not None:
                c.descartar(d.novo[1])
            else:
                c.alterados += 1
        resultado["fila"] = len(fila_de_abordagem(conn, lista, relogio=ctx.relogio, horas_validade_exclusoes=horas))
        resultado["leva"] = len(montar_leva_do_banco(conn, lista, relogio=ctx.relogio,
                                                     horas_validade_exclusoes=horas).entram)
        conn.execute("UPDATE rodadas SET parametros = json_set(parametros, '$.resultado', json(?)) WHERE id = ?",
                     (json.dumps(dict(sorted(resultado.items()))), rodada_id))
        return StatusRodada.PARCIAL if c.erros else StatusRodada.OK
