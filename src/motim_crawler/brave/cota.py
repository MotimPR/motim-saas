"""Cota mensal de uma fonte, somada no banco entre todas as rodadas e etapas.

A tabela ``cota_uso`` guarda as chamadas por fonte e mês (AAAA-MM, em UTC).
``reservar`` soma uma chamada ANTES de a requisição sair, num UPDATE que só
soma enquanto houver cota: o restante nunca fica negativo, e uma queda depois
de reservar conta a chamada (a conta erra para o lado seguro).
"""

from __future__ import annotations

from dataclasses import dataclass

from motim_crawler.banco import Conexao
from motim_crawler.relogio import Relogio, agora_iso


def mes_de(relogio: Relogio) -> str:
    """O mês corrente em UTC, no formato da tabela (AAAA-MM)."""
    return agora_iso(relogio)[:7]


def usadas_no_mes(conn: Conexao, fonte: str, mes: str) -> int:
    """Chamadas já gastas no mês. Só lê (serve à simulação, com o banco em mode=ro)."""
    linha = conn.execute("SELECT chamadas FROM cota_uso WHERE fonte = ? AND mes = ?", (fonte, mes)).fetchone()
    return int(linha[0]) if linha else 0


@dataclass
class ControleCota:
    conn: Conexao
    fonte: str
    cota_mensal: int
    relogio: Relogio

    def mes(self) -> str:
        # O mês é o do momento da chamada: uma rodada que vira o mês passa a
        # contar no mês novo.
        return mes_de(self.relogio)

    def usadas(self) -> int:
        return usadas_no_mes(self.conn, self.fonte, self.mes())

    def restante(self) -> int:
        return max(0, self.cota_mensal - self.usadas())

    def reservar(self) -> bool:
        """Soma uma chamada se ainda couber. Devolve False quando a cota acabou."""
        if self.cota_mensal <= 0:
            return False
        cursor = self.conn.execute(
            """
            INSERT INTO cota_uso (fonte, mes, chamadas, atualizada_em) VALUES (?, ?, 1, ?)
            ON CONFLICT (fonte, mes) DO UPDATE
               SET chamadas = cota_uso.chamadas + 1, atualizada_em = excluded.atualizada_em
             WHERE cota_uso.chamadas < ?
            """,
            (self.fonte, self.mes(), agora_iso(self.relogio), self.cota_mensal),
        )
        return cursor.rowcount == 1
