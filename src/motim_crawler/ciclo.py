"""Ciclo diário: as etapas do dia em ordem, cada uma atrás da sua guarda.

Decisões de 14/11/2026: a descoberta roda todo dia, agendada na máquina do
Felipe pelo Agendador de Tarefas do Windows, com trava contra duas rodadas.

- Simula por padrão: avalia as guardas lendo o banco e mostra o que rodaria,
  sem gravar nada e sem abrir processo nenhum. Com ``--apply``, roda e grava.
- Cada etapa implementada roda num processo filho (``python -m motim_crawler``
  com o mesmo banco e ``--apply``), que grava a própria rodada. O processo
  filho é o que permite o teto de tempo: passou do teto, o ciclo mata o filho
  e fecha a linha dele como ``interrompida``.
- Toda etapa do ciclo deixa uma linha em ``rodadas``, inclusive a pulada e a
  que não rodou. As etapas do ciclo são justamente as do vocabulário da
  tabela, então nenhuma migração é necessária. A linha que o próprio ciclo grava
  leva ``escopo = 'ciclo'``, o motivo em ``erro`` e a situação em
  ``parametros``. Etapa pulada (pela guarda ou por falta de implementação) e
  etapa que não rodou ficam ``parcial``, nunca ``ok``: só uma rodada que fez o
  trabalho conta como sinal de vida para o verificador.
- Marca do ciclo: o filho recebe o id do ciclo na variável ``MOTIM_CICLO`` e
  grava ``"ciclo": <id>`` nos ``parametros`` da própria rodada, como as linhas
  que o ciclo grava. O verificador (``saude verificar``) só conta como sinal de
  vida a rodada ``ok`` com essa marca: rodada manual (sondagem, importação,
  Cowork, comando avulso) é gravada do mesmo jeito, mas sem a marca, e não
  esconde um agendador parado.
- Guarda por pré-condição de dado: sem consulta ativa (a Brave nasce
  desligada e liga com ``fonte ligar brave_search``), ou com a Brave ligada e
  sem ``MOTIM_BRAVE_TOKEN``, a descoberta não roda;
  sem exclusões frescas do HubSpot, a fila não é montada; sem o gate ok neste
  ciclo, a confirmação não roda.
- Falha (código diferente de 0 e de 5, código negativo, morte por sinal, teto
  estourado) para o ciclo ali: as etapas seguintes ficam gravadas como "não
  rodou", e o ciclo sai com código 1. Ctrl+C grava a etapa em curso como
  interrompida e sai com 130.
- Trava: o ciclo segura a sua própria trava (``<banco>.ciclo.lock``) do começo
  ao fim, contra dois ciclos. A trava do banco fica livre para o filho, e o
  ciclo só a pega por instantes, para gravar as linhas dele.
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum
from pathlib import Path
from typing import Protocol

from motim_crawler import VERSAO_REGRAS, __version__
from motim_crawler.agenda_config import ETAPAS_DO_CICLO, ConfigCiclo
from motim_crawler.banco import Conexao, Linha, abrir
from motim_crawler.brave.cliente import FONTE as FONTE_BRAVE
from motim_crawler.brave.cliente import VARIAVEL_TOKEN as VARIAVEL_TOKEN_BRAVE
from motim_crawler.fila import bloqueio_por_exclusoes, ultima_sincronizacao_exclusoes
from motim_crawler.relogio import Relogio, agora_iso
from motim_crawler.rodada import StatusRodada, reconciliar_orfas
from motim_crawler.trava import TravaBanco, TravaOcupada

# Bandeira do Windows que impede o processo filho de abrir janela de console.
CREATE_NO_WINDOW = 0x08000000

# Códigos de saída do processo filho, os mesmos da CLI.
CODIGO_OK = 0
CODIGO_BANCO = 3
CODIGO_TRAVA = 4
CODIGO_PARCIAL = 5
CODIGO_INTERROMPIDA = 130

# Tempo para o filho fechar a própria linha depois do pedido de término.
SEGUNDOS_PARA_TERMINAR = 10
VARIAVEL_TOKEN_HUBSPOT = "MOTIM_HUBSPOT_TOKEN"
# O ciclo passa o seu id ao filho por esta variável; o filho grava o id em
# ``parametros`` com a chave CHAVE_CICLO, e o verificador conta só essas rodadas.
VARIAVEL_CICLO = "MOTIM_CICLO"
CHAVE_CICLO = "ciclo"


class Situacao(StrEnum):
    OK = "ok"
    PARCIAL = "parcial"
    PULADA_GUARDA = "pulada_guarda"
    PULADA_SEM_IMPLEMENTACAO = "pulada_sem_implementacao"
    FALHA = "falha"
    INTERROMPIDA = "interrompida"
    NAO_RODOU = "nao_rodou"


ROTULOS = {
    Situacao.OK: "ok",
    Situacao.PARCIAL: "parcial",
    Situacao.PULADA_GUARDA: "pulada pela guarda",
    Situacao.PULADA_SEM_IMPLEMENTACAO: "pulada, sem implementação",
    Situacao.FALHA: "falha",
    Situacao.INTERROMPIDA: "interrompida",
    Situacao.NAO_RODOU: "não rodou",
}

SITUACOES_DE_FALHA = (Situacao.FALHA, Situacao.INTERROMPIDA)


# Guardas

@dataclass(frozen=True)
class ContextoGuarda:
    conn: Conexao
    agora: datetime
    horas_validade_exclusoes: int
    ambiente: Mapping[str, str]
    # Situação das etapas já feitas neste ciclo.
    anteriores: Mapping[str, Situacao]


# Fonte de termo que só busca com chave: ligada e sem a chave, a descoberta
# não teria como chamar, e a guarda pula a etapa com o motivo.
CHAVES_DAS_FONTES = {FONTE_BRAVE: VARIAVEL_TOKEN_BRAVE}


def guarda_descoberta(g: ContextoGuarda) -> str | None:
    def fontes(ligada: int) -> list[str]:
        return [r[0] for r in g.conn.execute(
            "SELECT DISTINCT c.fonte FROM consultas c JOIN fontes f ON f.codigo = c.fonte "
            "WHERE c.enabled = 1 AND f.enabled = ? ORDER BY c.fonte", (ligada,))]

    ativas = fontes(1)
    if not ativas:
        desligadas = fontes(0)
        extra = f" (fonte desligada: {', '.join(desligadas)})" if desligadas else ""
        return f"nenhuma consulta ativa no registro{extra}"
    sem_chave = [f"{fonte} sem {CHAVES_DAS_FONTES[fonte]}" for fonte in ativas
                 if fonte in CHAVES_DAS_FONTES and not (g.ambiente.get(CHAVES_DAS_FONTES[fonte]) or "").strip()]
    if len(sem_chave) == len(ativas):
        return f"fonte ligada sem chave ({'; '.join(sem_chave)}): a descoberta não tem como buscar"
    return None


def guarda_enriquecimento(g: ContextoGuarda) -> str | None:
    candidatos = g.conn.execute("SELECT count(*) FROM pessoas WHERE status = 'candidato'").fetchone()[0]
    return None if candidatos else "nenhuma pessoa candidata para enriquecer"


def guarda_repontuar(g: ContextoGuarda) -> str | None:
    # Recalcular a nota não depende de dado novo: com o banco vazio, termina ok
    # com zero alterações. É o sinal de vida de que a máquina, o ambiente
    # virtual e o banco funcionam.
    return None


def guarda_gate(g: ContextoGuarda) -> str | None:
    bloqueio = bloqueio_por_exclusoes(ultima_sincronizacao_exclusoes(g.conn), g.agora, g.horas_validade_exclusoes)
    if bloqueio is None:
        return None
    return f"sem exclusões frescas do HubSpot ({bloqueio.value}): a fila não é montada"


def guarda_confirmacao(g: ContextoGuarda) -> str | None:
    if g.anteriores.get("gate") == Situacao.OK:
        return None
    return "o gate deste ciclo não terminou ok: não há fila nova para confirmar"


def preparo_gate(g: ContextoGuarda) -> tuple[str, ...] | None:
    """Antes da guarda do gate, sincroniza as exclusões do HubSpot, se houver token."""
    if (g.ambiente.get(VARIAVEL_TOKEN_HUBSPOT) or "").strip():
        return ("hubspot", "sincronizar-exclusoes", "--apply")
    return None


@dataclass(frozen=True)
class EtapaCiclo:
    nome: str
    # Argumentos da CLI que rodam a etapa com --apply; None quando ainda não há implementação.
    comando: tuple[str, ...] | None
    guarda: Callable[[ContextoGuarda], str | None]
    # Comando prévio, que produz o dado de que a guarda depende.
    preparo: Callable[[ContextoGuarda], tuple[str, ...] | None] | None = None
    descricao_preparo: str = ""


ETAPAS_CICLO: tuple[EtapaCiclo, ...] = (
    EtapaCiclo("descoberta", ("rodada", "--etapa", "descoberta", "--apply"), guarda_descoberta),
    EtapaCiclo("enriquecimento", ("rodada", "--etapa", "enriquecimento", "--apply"), guarda_enriquecimento),
    EtapaCiclo("repontuar", ("repontuar", "--apply"), guarda_repontuar),
    EtapaCiclo("gate", ("rodada", "--etapa", "gate", "--apply"), guarda_gate, preparo_gate,
               "a sincronização das exclusões do HubSpot"),
    EtapaCiclo("confirmacao", None, guarda_confirmacao),
)
assert tuple(e.nome for e in ETAPAS_CICLO) == ETAPAS_DO_CICLO


# Processos

class Processo(Protocol):
    returncode: int | None

    def wait(self, timeout: float | None = None) -> int: ...

    def kill(self) -> None: ...

    def terminate(self) -> None: ...


Lancar = Callable[[list[str], dict[str, str]], Processo]


def lancar_sem_janela(argv: list[str], ambiente: dict[str, str]) -> Processo:
    """Abre o filho sem janela: CREATE_NO_WINDOW no Windows; a saída vai para a do pai (o log do lançador)."""
    bandeiras = CREATE_NO_WINDOW if sys.platform == "win32" else 0
    return subprocess.Popen(argv, env=ambiente, stdin=subprocess.DEVNULL, creationflags=bandeiras)


def argv_base_padrao(banco: Path, *, config_hubspot: str | None = None) -> list[str]:
    """O filho roda com o mesmo interpretador do pai (o pythonw do ambiente virtual, no Windows)."""
    argv = [sys.executable, "-m", "motim_crawler", "--db", str(banco)]
    if config_hubspot:
        argv += ["--config-hubspot", config_hubspot]
    return argv


def ambiente_do_filho(ambiente: Mapping[str, str], id_ciclo: str = "") -> dict[str, str]:
    """O filho importa o mesmo código do pai, escreve em UTF-8 e leva a marca do ciclo."""
    filho = dict(ambiente)
    filho.pop(VARIAVEL_CICLO, None)
    if id_ciclo:
        filho[VARIAVEL_CICLO] = id_ciclo
    raiz = str(Path(__file__).resolve().parents[1])
    atual = filho.get("PYTHONPATH", "")
    filho["PYTHONPATH"] = raiz + (os.pathsep + atual if atual else "")
    filho["PYTHONUTF8"] = "1"
    return filho


@dataclass(frozen=True)
class FimDoFilho:
    codigo: int | None
    estourou: bool


def _esperar(processo: Processo, teto: float) -> FimDoFilho:
    try:
        return FimDoFilho(processo.wait(timeout=teto), False)
    except subprocess.TimeoutExpired:
        processo.kill()
        processo.wait()
        return FimDoFilho(processo.returncode, True)
    except KeyboardInterrupt:
        _encerrar(processo)
        raise


def _encerrar(processo: Processo) -> None:
    try:
        processo.terminate()
        processo.wait(timeout=SEGUNDOS_PARA_TERMINAR)
    except subprocess.TimeoutExpired:
        processo.kill()
        processo.wait()


def _nome_do_sinal(numero: int) -> str:
    try:
        return signal.Signals(numero).name
    except ValueError:
        return "desconhecido"


# Resultado

@dataclass
class ResultadoEtapa:
    nome: str
    situacao: Situacao
    detalhe: str = ""
    rodadas: list[int] = field(default_factory=list)

    def linha(self) -> str:
        texto = f"{self.nome}: {ROTULOS[self.situacao]}"
        if self.detalhe:
            texto += f" ({self.detalhe})"
        if self.rodadas:
            texto += f"; rodada(s) {', '.join(map(str, self.rodadas))}"
        return texto


@dataclass
class ResultadoCiclo:
    etapas: list[ResultadoEtapa] = field(default_factory=list)
    interrompido: bool = False
    orfas: list[int] = field(default_factory=list)

    def codigo_saida(self) -> int:
        if self.interrompido:
            return CODIGO_INTERROMPIDA
        if any(e.situacao in SITUACOES_DE_FALHA for e in self.etapas):
            return 1
        if any(e.situacao == Situacao.PARCIAL for e in self.etapas):
            return CODIGO_PARCIAL
        return CODIGO_OK

    def resumo(self) -> str:
        contagem: dict[Situacao, int] = {}
        for etapa in self.etapas:
            contagem[etapa.situacao] = contagem.get(etapa.situacao, 0) + 1
        partes = [f"{n} {ROTULOS[s]}" for s, n in contagem.items()]
        return "ciclo: " + ", ".join(partes)


# O ciclo

class Ciclo:
    def __init__(
        self,
        banco: Path,
        config: ConfigCiclo,
        *,
        horas_validade_exclusoes: int,
        relogio: Relogio,
        monotonico: Callable[[], float],
        dormir: Callable[[float], None],
        ambiente: Mapping[str, str],
        argv_base: Sequence[str],
        lancar: Lancar = lancar_sem_janela,
        etapas: Sequence[EtapaCiclo] = ETAPAS_CICLO,
        dizer: Callable[[str], None] = print,
    ) -> None:
        nomes = [e.nome for e in etapas]
        if len(set(nomes)) != len(nomes) or not set(nomes) <= set(ETAPAS_DO_CICLO):
            raise ValueError(f"etapas do ciclo fora do vocabulário ou repetidas: {nomes}")
        self.banco = banco
        self.config = config
        self.horas_validade = horas_validade_exclusoes
        self.relogio = relogio
        self.monotonico = monotonico
        self.dormir = dormir
        self.ambiente = ambiente
        self.argv_base = list(argv_base)
        self.lancar = lancar
        self.etapas = list(etapas)
        self.dizer = dizer
        self.id_ciclo = ""
        self._inicio = 0.0

    # Leitura e escrita no banco

    def _guarda(self, etapa: EtapaCiclo, anteriores: Mapping[str, Situacao]) -> tuple[str | None, tuple | None]:
        conn = abrir(self.banco, somente_leitura=True)
        try:
            contexto = ContextoGuarda(conn, self.relogio(), self.horas_validade, self.ambiente, anteriores)
            return etapa.guarda(contexto), (etapa.preparo(contexto) if etapa.preparo else None)
        finally:
            conn.close()

    def _so_guarda(self, etapa: EtapaCiclo, anteriores: Mapping[str, Situacao]) -> str | None:
        return self._guarda(etapa, anteriores)[0]

    def _max_id(self) -> int:
        conn = abrir(self.banco, somente_leitura=True)
        try:
            return int(conn.execute("SELECT coalesce(max(id), 0) FROM rodadas").fetchone()[0])
        finally:
            conn.close()

    def _com_trava(self, funcao: Callable[[Conexao], object]) -> object:
        """Pega a trava do banco por instantes (esperando outro comando terminar) e grava."""
        limite = self.monotonico() + self.config.espera_trava_segundos
        while True:
            try:
                with TravaBanco(self.banco):
                    conn = abrir(self.banco)
                    try:
                        return funcao(conn)
                    finally:
                        conn.close()
            except TravaOcupada:
                if self.monotonico() >= limite:
                    raise
                self.dormir(1.0)

    def _inserir(self, conn: Conexao, nome: str, status: StatusRodada, situacao: Situacao,
                 motivo: str, iniciada_em: str) -> int:
        parametros = {CHAVE_CICLO: self.id_ciclo, "situacao": situacao.value}
        # O fim nunca antes do início, mesmo com o relógio voltando (textos ISO comparam como datas).
        terminada_em = max(agora_iso(self.relogio), iniciada_em)
        cursor = conn.execute(
            """
            INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em,
                                 terminada_em, erro)
            VALUES (?, ?, 'ciclo', ?, ?, ?, ?, ?, ?)
            RETURNING id
            """,
            (nome, status.value, json.dumps(parametros, sort_keys=True), __version__, VERSAO_REGRAS, iniciada_em,
             terminada_em, motivo),
        )
        return int(cursor.fetchone()[0])

    def _gravar(self, nome: str, status: StatusRodada, situacao: Situacao, motivo: str, iniciada_em: str) -> int:
        return int(self._com_trava(lambda conn: self._inserir(conn, nome, status, situacao, motivo, iniciada_em)))

    def _fechar_ou_gravar(self, nome: str, antes: int, status: StatusRodada, situacao: Situacao, motivo: str,
                          iniciada_em: str) -> list[int]:
        """Fecha a linha que o filho deixou aberta; se ele não gravou nenhuma, grava uma."""
        def _fazer(conn: Conexao) -> list[int]:
            # Com a trava do banco na mão, nenhuma outra rodada está viva: linha aberta é do filho morto.
            abertas = [r[0] for r in conn.execute(
                "SELECT id FROM rodadas WHERE id > ? AND etapa = ? AND status = 'em_andamento' ORDER BY id",
                (antes, nome))]
            if abertas:
                agora = agora_iso(self.relogio)
                conn.execute(
                    f"""
                    UPDATE rodadas
                       SET status = ?, terminada_em = CASE WHEN ? > iniciada_em THEN ? ELSE iniciada_em END, erro = ?
                     WHERE id IN ({','.join('?' for _ in abertas)})
                    """,
                    (status.value, agora, agora, motivo, *abertas),
                )
                return abertas
            existentes = [r[0] for r in conn.execute(
                "SELECT id FROM rodadas WHERE id > ? AND etapa = ? ORDER BY id", (antes, nome))]
            if existentes:
                # O filho fechou a própria linha antes de morrer; ela fica como ele gravou.
                return existentes
            return [self._inserir(conn, nome, status, situacao, motivo, iniciada_em)]

        return list(self._com_trava(_fazer))  # type: ignore[arg-type]

    def _linhas_do_filho(self, nome: str, antes: int) -> list[Linha]:
        conn = abrir(self.banco, somente_leitura=True)
        try:
            return conn.execute("SELECT id, status FROM rodadas WHERE id > ? AND etapa = ? ORDER BY id",
                                (antes, nome)).fetchall()
        finally:
            conn.close()

    # Execução

    def _restante(self) -> float:
        return self.config.teto_total_segundos - (self.monotonico() - self._inicio)

    def _rodar_filho(self, argumentos: Sequence[str], teto: float) -> FimDoFilho:
        argv = [*self.argv_base, *argumentos]
        processo = self.lancar(argv, ambiente_do_filho(self.ambiente, self.id_ciclo))
        return _esperar(processo, teto)

    def _descrever_fim(self, fim: FimDoFilho, teto_etapa: int, pelo_total: bool,
                       o_que: str) -> tuple[StatusRodada, str] | None:
        """Motivo da falha do filho, ou None se ele terminou com 0 ou 5."""
        if fim.estourou:
            qual, teto = (("total do ciclo", self.config.teto_total_segundos) if pelo_total
                          else ("da etapa", teto_etapa))
            return StatusRodada.INTERROMPIDA, f"{o_que} passou do teto de tempo {qual} ({teto} s) e foi morta"
        codigo = fim.codigo if fim.codigo is not None else -1
        if codigo < 0:
            numero = -codigo
            return StatusRodada.ABORTADA, f"{o_que} morreu pelo sinal {numero} ({_nome_do_sinal(numero)})"
        if codigo in (CODIGO_OK, CODIGO_PARCIAL):
            return None
        extra = {CODIGO_BANCO: " (banco ausente ou em versão errada)",
                 CODIGO_TRAVA: " (trava ocupada: outra rodada usava o banco)",
                 CODIGO_INTERROMPIDA: " (interrompida)"}.get(codigo, "")
        return StatusRodada.ABORTADA, f"{o_que} terminou com código {codigo}{extra}"

    def _rodar_etapa(self, etapa: EtapaCiclo, anteriores: Mapping[str, Situacao], antes: int,
                     iniciada_em: str) -> ResultadoEtapa:
        teto_etapa = self.config.teto_da_etapa(etapa.nome)
        restante = self._restante()
        if restante <= 0:
            motivo = f"o teto total do ciclo ({self.config.teto_total_segundos} s) estourou antes desta etapa"
            rodada = self._gravar(etapa.nome, StatusRodada.INTERROMPIDA, Situacao.INTERROMPIDA, motivo, iniciada_em)
            return ResultadoEtapa(etapa.nome, Situacao.INTERROMPIDA, motivo, [rodada])
        inicio_etapa = self.monotonico()

        def teto_agora() -> tuple[float, bool]:
            sobra_etapa = teto_etapa - (self.monotonico() - inicio_etapa)
            sobra_total = self._restante()
            return max(min(sobra_etapa, sobra_total), 0.001), sobra_total < sobra_etapa

        guarda, preparo = self._guarda(etapa, anteriores)
        detalhe_preparo = ""
        if preparo:
            teto, pelo_total = teto_agora()
            fim = self._rodar_filho(preparo, teto)
            falha = self._descrever_fim(fim, teto_etapa, pelo_total, etapa.descricao_preparo or "o preparo")
            if falha is None and fim.codigo != CODIGO_OK:
                falha = (StatusRodada.ABORTADA, f"{etapa.descricao_preparo} terminou com código {fim.codigo}")
            if falha:
                status, motivo = falha
                rodada = self._gravar(etapa.nome, status, Situacao.FALHA, motivo, iniciada_em)
                return ResultadoEtapa(etapa.nome, Situacao.FALHA, motivo, [rodada])
            detalhe_preparo = f"{etapa.descricao_preparo} terminou ok; "
            # A guarda olha o dado que o preparo acabou de gravar.
            guarda = self._so_guarda(etapa, anteriores)

        if guarda:
            motivo = f"{detalhe_preparo}pulada pela guarda: {guarda}"
            rodada = self._gravar(etapa.nome, StatusRodada.PARCIAL, Situacao.PULADA_GUARDA, motivo, iniciada_em)
            return ResultadoEtapa(etapa.nome, Situacao.PULADA_GUARDA, f"{detalhe_preparo}{guarda}", [rodada])
        if etapa.comando is None:
            motivo = f"{detalhe_preparo}pulada, sem implementação"
            rodada = self._gravar(etapa.nome, StatusRodada.PARCIAL, Situacao.PULADA_SEM_IMPLEMENTACAO, motivo,
                                  iniciada_em)
            return ResultadoEtapa(etapa.nome, Situacao.PULADA_SEM_IMPLEMENTACAO, detalhe_preparo.rstrip("; "),
                                  [rodada])

        teto, pelo_total = teto_agora()
        fim = self._rodar_filho(etapa.comando, teto)
        falha = self._descrever_fim(fim, teto_etapa, pelo_total, "a etapa")
        if falha:
            status, motivo = falha
            situacao = Situacao.INTERROMPIDA if status == StatusRodada.INTERROMPIDA else Situacao.FALHA
            rodadas = self._fechar_ou_gravar(etapa.nome, antes, status, situacao, motivo, iniciada_em)
            return ResultadoEtapa(etapa.nome, situacao, motivo, rodadas)

        linhas = self._linhas_do_filho(etapa.nome, antes)
        if not linhas:
            motivo = f"a etapa terminou com código {fim.codigo} sem gravar a rodada"
            rodada = self._gravar(etapa.nome, StatusRodada.ABORTADA, Situacao.FALHA, motivo, iniciada_em)
            return ResultadoEtapa(etapa.nome, Situacao.FALHA, motivo, [rodada])
        ids = [linha["id"] for linha in linhas]
        estados = {linha["status"] for linha in linhas}
        if estados == {StatusRodada.OK.value} and fim.codigo == CODIGO_OK:
            return ResultadoEtapa(etapa.nome, Situacao.OK, "", ids)
        if estados <= {StatusRodada.OK.value, StatusRodada.PARCIAL.value}:
            return ResultadoEtapa(etapa.nome, Situacao.PARCIAL, f"código {fim.codigo}", ids)
        return ResultadoEtapa(etapa.nome, Situacao.FALHA,
                              f"código {fim.codigo} com rodada {', '.join(sorted(estados))}", ids)

    def executar(self) -> ResultadoCiclo:
        """Roda o ciclo e grava cada etapa. Chamar com a trava do ciclo na mão."""
        self._inicio = self.monotonico()
        self.id_ciclo = agora_iso(self.relogio)
        resultado = ResultadoCiclo()
        resultado.orfas = list(self._com_trava(lambda conn: reconciliar_orfas(conn, self.relogio)))  # type: ignore
        anteriores: dict[str, Situacao] = {}
        parado: str | None = None
        for etapa in self.etapas:
            iniciada_em = agora_iso(self.relogio)
            if parado:
                motivo = f"não rodou: {parado}"
                rodada = self._gravar(etapa.nome, StatusRodada.PARCIAL, Situacao.NAO_RODOU, motivo, iniciada_em)
                feito = ResultadoEtapa(etapa.nome, Situacao.NAO_RODOU, motivo, [rodada])
            else:
                antes = self._max_id()
                try:
                    feito = self._rodar_etapa(etapa, anteriores, antes, iniciada_em)
                except KeyboardInterrupt:
                    resultado.interrompido = True
                    motivo = "Ctrl+C"
                    rodadas = self._fechar_ou_gravar(etapa.nome, antes, StatusRodada.INTERROMPIDA,
                                                     Situacao.INTERROMPIDA, motivo, iniciada_em)
                    feito = ResultadoEtapa(etapa.nome, Situacao.INTERROMPIDA, motivo, rodadas)
                    parado = "o ciclo foi interrompido (Ctrl+C)"
                if feito.situacao in SITUACOES_DE_FALHA and parado is None:
                    parado = f"o ciclo parou na falha da etapa {etapa.nome}"
            anteriores[etapa.nome] = feito.situacao
            resultado.etapas.append(feito)
            self.dizer(feito.linha())
        return resultado

    def simular(self) -> ResultadoCiclo:
        """Só lê o banco: avalia as guardas e mostra o que rodaria. Nenhum processo, nenhuma gravação."""
        resultado = ResultadoCiclo()
        anteriores: dict[str, Situacao] = {}
        for etapa in self.etapas:
            guarda, preparo = self._guarda(etapa, anteriores)
            prefixo = ""
            if preparo:
                prefixo = f"rodaria antes {' '.join(preparo)}; "
                if guarda:
                    guarda += " (avaliada antes da sincronização)"
            teto = self.config.teto_da_etapa(etapa.nome)
            if guarda:
                feito = ResultadoEtapa(etapa.nome, Situacao.PULADA_GUARDA, f"{prefixo}{guarda}")
            elif etapa.comando is None:
                feito = ResultadoEtapa(etapa.nome, Situacao.PULADA_SEM_IMPLEMENTACAO, prefixo.rstrip("; "))
            else:
                # Na simulação, a etapa que rodaria conta como ok para as guardas seguintes.
                feito = ResultadoEtapa(etapa.nome, Situacao.OK,
                                       f"{prefixo}rodaria {' '.join(etapa.comando)}, teto de {teto} s")
            anteriores[etapa.nome] = feito.situacao
            resultado.etapas.append(feito)
            texto = feito.linha()
            if feito.situacao == Situacao.OK:
                texto = f"{etapa.nome}: {feito.detalhe}"
            self.dizer(f"[simulação] {texto}")
        return resultado


def caminho_trava_ciclo(banco: Path) -> Path:
    """O ciclo trava ``<banco>.ciclo``, que vira o arquivo ``<banco>.ciclo.lock``."""
    return banco.with_name(banco.name + ".ciclo")
