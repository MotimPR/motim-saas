"""Arquivos do Agendador de Tarefas do Windows (``agenda instalar``).

Decisões de 14/11/2026: a descoberta roda todo dia na máquina do Felipe, pelo
Agendador de Tarefas, e nada pode abrir janela de terminal na frente dele.

O comando só escreve arquivos; não executa nenhum e não registra tarefa:

- ``motim_lancador.pyw``: o lançador. A tarefa chama o ``pythonw.exe`` do
  ambiente virtual (sem console) com este arquivo, e ele abre o comando com
  ``CREATE_NO_WINDOW``, gravando a saída num log em ``data/logs``. Não usa
  ``powershell`` nem arquivo de lote, não esconde janela depois de aberta e
  não atualiza o código: roda o que está no disco;
- ``motim-ciclo.xml``: a tarefa do ciclo diário;
- ``motim-saude.xml``: a tarefa do verificador, à parte do ciclo, para alertar
  mesmo quando o ciclo nem começa.

O registro é à mão, com ``schtasks /Create /XML`` (ver README). O XML sai em
UTF-16, que o ``schtasks`` lê sem reclamar do encoding.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date
from pathlib import PurePath, PurePosixPath, PureWindowsPath
from xml.sax.saxutils import escape

from motim_crawler.agenda_config import ConfigAgenda

NOME_LANCADOR = "motim_lancador.pyw"
NOME_XML = {"ciclo": "motim-ciclo.xml", "saude": "motim-saude.xml"}
NOME_TAREFA = {"ciclo": "Ciclo diario", "saude": "Verificador"}
# "teste" não vira tarefa: serve para conferir o canal do alerta à mão, com o .env lido pelo lançador.
COMANDOS = {"ciclo": ("ciclo", "--apply"), "saude": ("saude", "verificar", "--apply"),
            "teste": ("saude", "testar-alerta", "--apply")}

# Folgas sobre os tetos do próprio código. O código se corta primeiro; o
# lançador mata o processo se o código não se cortou; o Agendador encerra a
# tarefa se nem o lançador respondeu.
FOLGA_LANCADOR_CICLO = 15 * 60
FOLGA_AGENDADOR_CICLO = 30 * 60
FOLGA_LANCADOR_SAUDE = 60
FOLGA_AGENDADOR_SAUDE = 5 * 60


_CAMINHO_WINDOWS = re.compile(r"^([A-Za-z]:[\\/]|\\\\)")


def _caminho(texto: str) -> PurePath:
    """Caminho no formato de quem vai usar o arquivo: Windows quando parece Windows."""
    return PureWindowsPath(texto) if _CAMINHO_WINDOWS.match(texto) else PurePosixPath(texto)


class ErroAgenda(ValueError):
    """Caminho ou argumento que tornaria a tarefa errada (ex.: python.exe, que abre janela)."""


@dataclass(frozen=True)
class Instalacao:
    pythonw: str
    repo: str
    banco: str
    pasta: str
    usuario: str | None = None

    def __post_init__(self) -> None:
        if not self.pythonw.lower().endswith("pythonw.exe"):
            raise ErroAgenda("o interpretador da tarefa precisa ser o pythonw.exe do ambiente virtual: "
                             "o python.exe abre uma janela de console")
        for nome, valor in (("repo", self.repo), ("banco", self.banco), ("pasta", self.pasta)):
            if not valor or '"' in valor:
                raise ErroAgenda(f"caminho de {nome} vazio ou com aspas")
        if self.usuario is not None and ('"' in self.usuario or "<" in self.usuario or not self.usuario.strip()):
            raise ErroAgenda("usuário fora do formato DOMINIO\\usuario")

    @property
    def lancador(self) -> str:
        return str(_caminho(self.pasta) / NOME_LANCADOR)

    @property
    def pasta_logs(self) -> str:
        return str(_caminho(self.banco).parent / "logs")


@dataclass(frozen=True)
class ArquivoGerado:
    nome: str
    conteudo: str
    encoding: str


def _duracao(segundos: int) -> str:
    """Duração no formato do Agendador (ISO 8601), ex.: PT4H30M."""
    horas, resto = divmod(segundos, 3600)
    minutos, seg = divmod(resto, 60)
    texto = "PT" + (f"{horas}H" if horas else "") + (f"{minutos}M" if minutos else "") + (f"{seg}S" if seg else "")
    return texto if texto != "PT" else "PT0S"


def tetos_do_lancador(config: ConfigAgenda) -> dict[str, int]:
    saude = config.saude.teto_segundos + FOLGA_LANCADOR_SAUDE
    return {"ciclo": config.ciclo.teto_total_segundos + FOLGA_LANCADOR_CICLO, "saude": saude, "teste": saude}


def limites_do_agendador(config: ConfigAgenda) -> dict[str, int]:
    return {"ciclo": config.ciclo.teto_total_segundos + FOLGA_AGENDADOR_CICLO,
            "saude": config.saude.teto_segundos + FOLGA_AGENDADOR_SAUDE}


def caminho_tarefa(config: ConfigAgenda, tarefa: str) -> str:
    return f"{config.agendador.pasta}\\{NOME_TAREFA[tarefa]}"


_LANCADOR = '''# Lançador da Motim para o Agendador de Tarefas do Windows.
# Gerado por "python -m motim_crawler agenda instalar" em {gerado_em}.
# Não edite à mão: gere de novo com o mesmo comando.
#
# A tarefa roda este arquivo pelo pythonw.exe do ambiente virtual, que não
# tem console, e ele abre o comando com CREATE_NO_WINDOW: nenhuma janela
# aparece na frente de quem usa a máquina. Ele não atualiza o código nem
# baixa nada: roda o que está no disco. A saída vai para um log por mês.
#
# Uso: pythonw.exe motim_lancador.pyw ciclo|saude|teste

import os
import subprocess
import sys
from datetime import datetime

PYTHONW = {pythonw!r}
REPO = {repo!r}
BANCO = {banco!r}
PASTA_LOGS = {pasta_logs!r}
COMANDOS = {comandos!r}
# Teto de segurança do processo inteiro, em segundos. O próprio comando se
# corta antes, pelos tetos do config/agenda.toml.
TETOS = {tetos!r}
CREATE_NO_WINDOW = 0x08000000


def ler_env(caminho):
    """Lê o .env do repositório (CHAVE=valor). O que já está no ambiente vence."""
    valores = {{}}
    try:
        with open(caminho, encoding="utf-8") as arquivo:
            linhas = arquivo.read().splitlines()
    except FileNotFoundError:
        return valores
    for linha in linhas:
        linha = linha.strip()
        if not linha or linha.startswith("#") or "=" not in linha:
            continue
        chave, valor = linha.split("=", 1)
        chave, valor = chave.strip(), valor.strip()
        if chave.startswith("export "):
            chave = chave[len("export "):].strip()
        if len(valor) >= 2 and valor[0] == valor[-1] and valor[0] in "\\"'":
            valor = valor[1:-1]
        if chave and valor:
            valores[chave] = valor
    return valores


def main(argv):
    if len(argv) != 2 or argv[1] not in COMANDOS:
        return 2
    tarefa = argv[1]
    ambiente = dict(os.environ)
    for chave, valor in ler_env(os.path.join(REPO, ".env")).items():
        ambiente.setdefault(chave, valor)
    ambiente["PYTHONUTF8"] = "1"
    ambiente["PYTHONPATH"] = os.path.join(REPO, "src")
    os.makedirs(PASTA_LOGS, exist_ok=True)
    caminho_log = os.path.join(PASTA_LOGS, "motim-%s-%s.log" % (tarefa, datetime.now().strftime("%Y-%m")))
    bandeiras = CREATE_NO_WINDOW if sys.platform == "win32" else 0
    comando = [PYTHONW, "-m", "motim_crawler", "--db", BANCO] + list(COMANDOS[tarefa])
    with open(caminho_log, "a", encoding="utf-8") as log:
        log.write("--- %s início: %s\\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), tarefa))
        log.flush()
        try:
            processo = subprocess.run(comando, cwd=REPO, env=ambiente, stdin=subprocess.DEVNULL, stdout=log,
                                      stderr=subprocess.STDOUT, creationflags=bandeiras, timeout=TETOS[tarefa])
            codigo = processo.returncode
        except subprocess.TimeoutExpired:
            log.write("teto do lançador (%s s) estourado: processo morto\\n" % TETOS[tarefa])
            codigo = 1
        except OSError as exc:
            log.write("não consegui abrir o comando (%s)\\n" % type(exc).__name__)
            codigo = 1
        if codigo < 0:
            # Morte por sinal conta como falha, com código positivo para o Agendador.
            codigo = 1
        log.write("--- %s fim: %s, código %s\\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), tarefa, codigo))
    return codigo


if __name__ == "__main__":
    sys.exit(main(sys.argv))
'''


def lancador(inst: Instalacao, config: ConfigAgenda, hoje: date) -> str:
    return _LANCADOR.format(
        gerado_em=hoje.isoformat(), pythonw=inst.pythonw, repo=inst.repo, banco=inst.banco,
        pasta_logs=inst.pasta_logs, comandos={k: list(v) for k, v in COMANDOS.items()},
        tetos=tetos_do_lancador(config),
    )


def _gatilho(tarefa: str, config: ConfigAgenda, hoje: date) -> str:
    agendador = config.agendador
    horario = agendador.horario_ciclo if tarefa == "ciclo" else agendador.horario_saude
    repeticao = ""
    if tarefa == "saude" and agendador.intervalo_saude_horas < 24:
        repeticao = (
            "      <Repetition>\n"
            f"        <Interval>PT{agendador.intervalo_saude_horas}H</Interval>\n"
            "        <Duration>P1D</Duration>\n"
            "        <StopAtDurationEnd>false</StopAtDurationEnd>\n"
            "      </Repetition>\n"
        )
    return (
        "    <CalendarTrigger>\n"
        f"{repeticao}"
        f"      <StartBoundary>{hoje.isoformat()}T{horario}:00</StartBoundary>\n"
        "      <Enabled>true</Enabled>\n"
        "      <ScheduleByDay>\n"
        "        <DaysInterval>1</DaysInterval>\n"
        "      </ScheduleByDay>\n"
        "    </CalendarTrigger>\n"
    )


_DESCRICOES = {
    "ciclo": "Motim: ciclo diário do crawler (descoberta e etapas seguintes), sem janela. "
             "Gerado por agenda instalar.",
    "saude": "Motim: verificador independente da rodada diária; alerta no Slack (e-mail de reserva) "
             "se a rodada parar ou falhar. Gerado por agenda instalar.",
}


def xml_tarefa(tarefa: str, inst: Instalacao, config: ConfigAgenda, hoje: date) -> str:
    usuario = f"      <UserId>{escape(inst.usuario)}</UserId>\n" if inst.usuario else ""
    argumentos = f'"{inst.lancador}" {tarefa}'
    return (
        '<?xml version="1.0" encoding="UTF-16"?>\n'
        '<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">\n'
        "  <RegistrationInfo>\n"
        f"    <Description>{escape(_DESCRICOES[tarefa])}</Description>\n"
        f"    <URI>\\{escape(caminho_tarefa(config, tarefa))}</URI>\n"
        "  </RegistrationInfo>\n"
        "  <Triggers>\n"
        f"{_gatilho(tarefa, config, hoje)}"
        "  </Triggers>\n"
        "  <Principals>\n"
        '    <Principal id="Autor">\n'
        f"{usuario}"
        # Roda na sessão de quem está logado, sem pedir senha e sem privilégio
        # elevado. Sem console (pythonw) e com CREATE_NO_WINDOW, nada aparece.
        "      <LogonType>InteractiveToken</LogonType>\n"
        "      <RunLevel>LeastPrivilege</RunLevel>\n"
        "    </Principal>\n"
        "  </Principals>\n"
        "  <Settings>\n"
        # Nunca duas instâncias da mesma tarefa: a segunda é ignorada.
        "    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>\n"
        "    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>\n"
        "    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>\n"
        # Máquina desligada na hora: roda assim que der.
        "    <StartWhenAvailable>true</StartWhenAvailable>\n"
        "    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>\n"
        "    <IdleSettings>\n"
        "      <StopOnIdleEnd>false</StopOnIdleEnd>\n"
        "      <RestartOnIdle>false</RestartOnIdle>\n"
        "    </IdleSettings>\n"
        "    <AllowStartOnDemand>true</AllowStartOnDemand>\n"
        "    <Enabled>true</Enabled>\n"
        "    <Hidden>false</Hidden>\n"
        "    <WakeToRun>false</WakeToRun>\n"
        f"    <ExecutionTimeLimit>{_duracao(limites_do_agendador(config)[tarefa])}</ExecutionTimeLimit>\n"
        "    <Priority>7</Priority>\n"
        "  </Settings>\n"
        '  <Actions Context="Autor">\n'
        "    <Exec>\n"
        f"      <Command>{escape(inst.pythonw)}</Command>\n"
        f"      <Arguments>{escape(argumentos)}</Arguments>\n"
        f"      <WorkingDirectory>{escape(inst.repo)}</WorkingDirectory>\n"
        "    </Exec>\n"
        "  </Actions>\n"
        "</Task>\n"
    )


def gerar(inst: Instalacao, config: ConfigAgenda, hoje: date) -> list[ArquivoGerado]:
    return [
        ArquivoGerado(NOME_LANCADOR, lancador(inst, config, hoje), "utf-8"),
        ArquivoGerado(NOME_XML["ciclo"], xml_tarefa("ciclo", inst, config, hoje), "utf-16"),
        ArquivoGerado(NOME_XML["saude"], xml_tarefa("saude", inst, config, hoje), "utf-16"),
    ]


def comandos_de_registro(inst: Instalacao, config: ConfigAgenda) -> list[str]:
    """Os comandos que o Felipe roda à mão para registrar as duas tarefas."""
    return [f'schtasks /Create /TN "{caminho_tarefa(config, t)}" /XML "{_caminho(inst.pasta) / NOME_XML[t]}"'
            for t in ("ciclo", "saude")]
