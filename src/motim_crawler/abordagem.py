"""Abordagem: o momento em que a pessoa passa para o HubSpot.

Decisão de 13/11/2026: o HubSpot é o CRM. A pessoa entra lá só quando é
abordada, e daí em diante o relacionamento mora lá. O banco local guarda a
ligação por id e a data da abordagem, que a janela de reabordagem e o teto
por empresa usam.

- ``marcar_abordado`` é pura: confere que a pessoa está confirmada e elegível
  na lista e devolve a abordagem a gravar, ou levanta ``AbordagemRecusada``.
- ``gravar_abordagem`` grava numa transação: data e id na linha da lista (o
  gatilho registra a transição) e o id em ``identificadores``.

O id vem de fora (importação manual ou o comando ``abordado`` da CLI) ou do
cliente do HubSpot (``motim_crawler.hubspot.abordagem``), que cria o contato e
o negócio e grava por aqui.
"""

from __future__ import annotations

import sqlite3
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime

from motim_crawler.chave import VERSAO_CHAVE
from motim_crawler.fila import HORAS_VALIDADE_EXCLUSOES, Lista, PessoaParaFila, elegivel_para_abordar
from motim_crawler.motivos import Motivo, Status
from motim_crawler.relogio import iso, relogio_fixo

TIPO_ID_HUBSPOT = "hubspot"
FONTE_HUBSPOT = "hubspot"


@dataclass(frozen=True)
class Abordagem:
    lista: str
    hubspot_id: str
    # ISO 8601 UTC, o formato que o banco aceita.
    abordado_em: str


class AbordagemRecusada(ValueError):
    """A abordagem não pode ser gravada. ``motivo`` é o da elegibilidade, quando houver."""

    def __init__(self, texto: str, motivo: Motivo | None = None) -> None:
        super().__init__(texto)
        self.motivo = motivo


def conferir_abordavel(pessoa: PessoaParaFila, lista: Lista, quando: datetime, *,
                       horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> None:
    """Levanta ``AbordagemRecusada`` se a pessoa não está confirmada e elegível na lista."""
    if quando.tzinfo is None:
        raise ValueError("a data da abordagem precisa de fuso horário")
    if pessoa.status_lista != Status.CONFIRMADO:
        raise AbordagemRecusada(f"status {pessoa.status_lista.value} na lista {lista.codigo}; só confirmado é abordado")
    elegibilidade = elegivel_para_abordar(pessoa, lista, relogio=relogio_fixo(quando),
                                          horas_validade_exclusoes=horas_validade_exclusoes)
    if not elegibilidade.elegivel:
        motivo = elegibilidade.motivo
        raise AbordagemRecusada(f"não elegível na lista {lista.codigo}: {motivo.value if motivo else 'sem motivo'}",
                                motivo)


def marcar_abordado(pessoa: PessoaParaFila, lista: Lista, hubspot_id: str, quando: datetime, *,
                    horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Abordagem:
    """Decide a abordagem sem tocar no banco. Só vale para quem está confirmado e elegível."""
    if quando.tzinfo is None:
        raise ValueError("a data da abordagem precisa de fuso horário")
    hubspot_id = (hubspot_id or "").strip()
    if not hubspot_id:
        raise AbordagemRecusada("id do HubSpot vazio")
    conferir_abordavel(pessoa, lista, quando, horas_validade_exclusoes=horas_validade_exclusoes)
    return Abordagem(lista.codigo, hubspot_id, iso(quando))


def gravar_abordagem(conn: sqlite3.Connection, pessoa_id: int, abordagem: Abordagem, *,
                     antes_do_commit: Callable[[sqlite3.Connection], None] | None = None) -> None:
    """Grava a abordagem numa transação só. Falha inteira se algo não bater.

    ``antes_do_commit`` roda dentro da mesma transação (o cliente do HubSpot
    fecha ali a intenção de abordagem, para as duas coisas irem juntas).
    """
    conn.execute("BEGIN")
    try:
        cursor = conn.execute(
            """
            UPDATE pessoa_lista
               SET abordado_em = ?, hubspot_id = ?, atualizado_em = ?
             WHERE pessoa_id = ? AND status = 'confirmado'
               AND lista_id = (SELECT id FROM listas WHERE codigo = ?)
            """,
            (abordagem.abordado_em, abordagem.hubspot_id, abordagem.abordado_em, pessoa_id, abordagem.lista),
        )
        if cursor.rowcount != 1:
            raise AbordagemRecusada(f"pessoa {pessoa_id} não está confirmada na lista {abordagem.lista}")
        dono = conn.execute("SELECT pessoa_id FROM identificadores WHERE tipo = ? AND valor = ?",
                            (TIPO_ID_HUBSPOT, abordagem.hubspot_id)).fetchone()
        if dono is None:
            conn.execute(
                "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                "VALUES (?, ?, ?, ?, ?, ?)",
                (pessoa_id, TIPO_ID_HUBSPOT, abordagem.hubspot_id, VERSAO_CHAVE, FONTE_HUBSPOT, abordagem.abordado_em),
            )
        elif dono[0] != pessoa_id:
            raise AbordagemRecusada(f"o id do HubSpot já está ligado à pessoa {dono[0]}")
        if antes_do_commit is not None:
            antes_do_commit(conn)
        conn.execute("COMMIT")
    except BaseException:
        if conn.in_transaction:
            conn.execute("ROLLBACK")
        raise
