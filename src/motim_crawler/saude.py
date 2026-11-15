"""Verificador independente da rodada diária (``saude verificar``).

Agendado à parte do ciclo, como uma segunda tarefa do Agendador de Tarefas,
para alertar mesmo quando o ciclo nem começa (máquina desligada na hora,
tarefa desabilitada, ambiente virtual quebrado). Só lê o banco:

- o sinal de vida é o ``terminada_em`` da última rodada ``ok``; qualquer outro
  status (parcial, abortada, interrompida, em andamento) não conta;
- passou do prazo (36 horas por padrão) sem rodada ok: alerta;
- nenhuma rodada ok registrada: alerta;
- rodada em falha (abortada ou interrompida) que terminou depois da última ok:
  alerta. Assim a falha de uma etapa não fica escondida pela etapa seguinte do
  mesmo ciclo que terminou ok antes dela, nem por uma etapa pulada;
- rodada em andamento há mais que o teto: alerta (processo travado ou morto
  sem ninguém fechar a linha);
- banco que não abre: alerta.

A mensagem leva só contagens, etapa, status e data. O texto livre da coluna
``erro`` fica de fora, porque pode trazer dado de pessoa.
"""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from motim_crawler.agenda_config import ConfigSaude
from motim_crawler.alerta import Alerta
from motim_crawler.relogio import Relogio, iso, ler_iso

STATUS_DE_FALHA = ("abortada", "interrompida")


@dataclass(frozen=True)
class Problema:
    # Chave estável para a janela sem repetição: a mesma falha não repete,
    # uma falha nova (outro id de rodada) sai na hora.
    chave: str
    titulo: str
    descricao: str


@dataclass(frozen=True)
class Diagnostico:
    agora: datetime
    problemas: tuple[Problema, ...]
    linhas: tuple[str, ...] = field(default=())

    @property
    def saudavel(self) -> bool:
        return not self.problemas

    def alerta(self) -> Alerta:
        titulos = []
        for p in self.problemas:
            if p.titulo not in titulos:
                titulos.append(p.titulo)
        corpo = [p.descricao for p in self.problemas] + list(self.linhas)
        corpo.append(f"Verificado em {_data(self.agora)}.")
        return Alerta(tuple(p.chave for p in self.problemas), "; ".join(titulos), tuple(corpo))


def _data(momento: datetime) -> str:
    return momento.strftime("%Y-%m-%d %H:%M UTC")


def _horas(delta: timedelta) -> int:
    return int(delta.total_seconds() // 3600)


def diagnosticar(conn: sqlite3.Connection, relogio: Relogio, config: ConfigSaude) -> Diagnostico:
    agora = relogio()
    problemas: list[Problema] = []
    total = conn.execute("SELECT count(*) FROM rodadas").fetchone()[0]

    ok = conn.execute(
        "SELECT id, etapa, terminada_em FROM rodadas WHERE status = 'ok' ORDER BY terminada_em DESC, id DESC LIMIT 1"
    ).fetchone()
    if ok is None:
        problemas.append(Problema(
            "sem_rodada_ok", "nenhuma rodada ok",
            f"Nenhuma rodada terminou ok até agora ({total} rodada(s) registrada(s)).",
        ))
        ultima_ok = None
    else:
        ultima_ok = ler_iso(ok["terminada_em"])
        idade = agora - ultima_ok
        if idade > timedelta(hours=config.prazo_horas):
            problemas.append(Problema(
                "atrasada", "rodada parada",
                f"A última rodada ok ({ok['etapa']}, rodada {ok['id']}) terminou em {_data(ultima_ok)}, há "
                f"{_horas(idade)} h; o prazo é {config.prazo_horas} h.",
            ))

    marcadores = ",".join("?" for _ in STATUS_DE_FALHA)
    if ok is None:
        falhas = conn.execute(
            f"SELECT id, etapa, status, terminada_em FROM rodadas WHERE status IN ({marcadores}) "
            "ORDER BY terminada_em DESC, id DESC", STATUS_DE_FALHA).fetchall()
    else:
        falhas = conn.execute(
            f"SELECT id, etapa, status, terminada_em FROM rodadas WHERE status IN ({marcadores}) "
            "AND (terminada_em > ? OR (terminada_em = ? AND id > ?)) ORDER BY terminada_em DESC, id DESC",
            (*STATUS_DE_FALHA, ok["terminada_em"], ok["terminada_em"], ok["id"])).fetchall()
    if falhas:
        recente = falhas[0]
        depois = "depois da última ok" if ok is not None else "e nenhuma terminou ok"
        problemas.append(Problema(
            f"falha:{recente['id']}", "rodada em falha",
            f"{len(falhas)} rodada(s) terminaram em falha {depois}; a mais recente: etapa {recente['etapa']}, "
            f"{recente['status']}, rodada {recente['id']}, em {_data(ler_iso(recente['terminada_em']))}.",
        ))

    limite = iso(agora - timedelta(hours=config.teto_em_andamento_horas))
    paradas = conn.execute(
        "SELECT id, etapa, iniciada_em FROM rodadas WHERE status = 'em_andamento' AND iniciada_em < ? ORDER BY id",
        (limite,)).fetchall()
    if paradas:
        antiga = paradas[0]
        problemas.append(Problema(
            f"em_andamento:{antiga['id']}", "rodada travada",
            f"{len(paradas)} rodada(s) em andamento há mais de {config.teto_em_andamento_horas} h; a mais antiga: "
            f"etapa {antiga['etapa']}, rodada {antiga['id']}, desde {_data(ler_iso(antiga['iniciada_em']))}.",
        ))

    abertas = conn.execute("SELECT count(*) FROM rodadas WHERE status = 'em_andamento'").fetchone()[0]
    linhas = [
        f"Última rodada ok: {_data(ultima_ok) if ultima_ok else 'nenhuma'}.",
        f"Rodadas registradas: {total}; em andamento: {abertas}; em falha depois da última ok: {len(falhas)}.",
    ]
    return Diagnostico(agora, tuple(problemas), tuple(linhas))


def diagnostico_sem_banco(relogio: Relogio, tipo_erro: str) -> Diagnostico:
    """O banco não abriu: isso também é rodada parada, e alerta."""
    agora = relogio()
    return Diagnostico(agora, (Problema(
        "banco_ilegivel", "banco ilegível",
        f"O verificador não conseguiu ler o banco ({tipo_erro}); nenhuma rodada pôde ser conferida.",
    ),))


def com_aviso_de_config(diagnostico: Diagnostico, tipo_erro: str) -> Diagnostico:
    """A configuração da agenda não carregou: o verificador usou a reserva e avisa."""
    problema = Problema(
        "config_agenda_ilegivel", "configuração da agenda ilegível",
        f"O config/agenda.toml não carregou ({tipo_erro}); o verificador usou os valores de reserva.",
    )
    return Diagnostico(diagnostico.agora, (*diagnostico.problemas, problema), diagnostico.linhas)
