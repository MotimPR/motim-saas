"""agenda instalar: o XML das duas tarefas e o lançador, conferidos pelo conteúdo.

Nenhum teste chama o schtasks nem registra tarefa. O lançador gerado é
executado com o subprocess trocado por um falso, para provar o que ele abriria.
"""

import re
import runpy
import subprocess
import xml.etree.ElementTree as ET
from datetime import date

import pytest

from motim_crawler.agenda import (
    NOME_LANCADOR,
    ErroAgenda,
    Instalacao,
    comandos_de_registro,
    gerar,
    lancador,
    xml_tarefa,
)
from motim_crawler.agenda_config import carregar_config
from motim_crawler.cli import main

NS = {"t": "http://schemas.microsoft.com/windows/2004/02/mit/task"}
PYTHONW = r"C:\Users\operador\motim-saas\.venv\Scripts\pythonw.exe"
WINDOWS = Instalacao(PYTHONW, r"C:\Users\operador\motim-saas", r"C:\Users\operador\motim-saas\data\motim.db",
                     r"C:\Users\operador\motim-saas\data\agenda", r"MAQUINA\operador")
HOJE = date(2026, 11, 15)
CONFIG = carregar_config()
PROIBIDOS = [r"powershell", r"-windowstyle", r"\.cmd\b", r"cmd\.exe", r"\.bat\b", r"\bgit\b", r"\bpull\b",
             r"start-process", r"conhost", r"create_new_console"]


def _sem_proibidos(texto):
    for padrao in PROIBIDOS:
        assert re.search(padrao, texto, re.IGNORECASE) is None, padrao


def _xml(tarefa):
    texto = xml_tarefa(tarefa, WINDOWS, CONFIG, HOJE)
    return texto, ET.fromstring(texto.encode("utf-16"))


@pytest.mark.parametrize("tarefa", ["ciclo", "saude"])
def test_xml_da_tarefa_chama_o_pythonw_com_o_lancador(tarefa):
    texto, raiz = _xml(tarefa)
    _sem_proibidos(texto)
    acao = raiz.find("t:Actions/t:Exec", NS)
    assert acao.find("t:Command", NS).text == PYTHONW
    lancador_win = r"C:\Users\operador\motim-saas\data\agenda" + "\\" + NOME_LANCADOR
    assert acao.find("t:Arguments", NS).text == f'"{lancador_win}" {tarefa}'
    assert acao.find("t:WorkingDirectory", NS).text == r"C:\Users\operador\motim-saas"
    configuracao = raiz.find("t:Settings", NS)
    assert configuracao.find("t:MultipleInstancesPolicy", NS).text == "IgnoreNew"
    assert configuracao.find("t:StartWhenAvailable", NS).text == "true"
    assert configuracao.find("t:Hidden", NS).text == "false"
    principal = raiz.find("t:Principals/t:Principal", NS)
    assert principal.find("t:LogonType", NS).text == "InteractiveToken"
    assert principal.find("t:RunLevel", NS).text == "LeastPrivilege"
    assert principal.find("t:UserId", NS).text == r"MAQUINA\operador"


def test_xml_do_ciclo_diario_e_do_verificador_a_parte():
    _, ciclo = _xml("ciclo")
    _, saude = _xml("saude")
    gatilho_ciclo = ciclo.find("t:Triggers/t:CalendarTrigger", NS)
    assert gatilho_ciclo.find("t:StartBoundary", NS).text == "2026-11-15T06:47:00"
    assert gatilho_ciclo.find("t:ScheduleByDay/t:DaysInterval", NS).text == "1"
    assert gatilho_ciclo.find("t:Repetition", NS) is None
    gatilho_saude = saude.find("t:Triggers/t:CalendarTrigger", NS)
    assert gatilho_saude.find("t:StartBoundary", NS).text == "2026-11-15T07:43:00"
    assert gatilho_saude.find("t:Repetition/t:Interval", NS).text == "PT6H"
    assert gatilho_saude.find("t:Repetition/t:Duration", NS).text == "P1D"
    # Limite do Agendador acima do teto do próprio código.
    assert ciclo.find("t:Settings/t:ExecutionTimeLimit", NS).text == "PT4H30M"
    assert saude.find("t:Settings/t:ExecutionTimeLimit", NS).text == "PT7M"
    assert ciclo.find("t:RegistrationInfo/t:URI", NS).text == r"\Motim\Ciclo diario"
    assert saude.find("t:RegistrationInfo/t:URI", NS).text == r"\Motim\Verificador"


def test_lancador_sem_janela_sem_atualizar_sozinho():
    texto = lancador(WINDOWS, CONFIG, HOJE)
    _sem_proibidos(texto)
    assert "CREATE_NO_WINDOW = 0x08000000" in texto
    assert "creationflags=bandeiras" in texto
    assert f"PYTHONW = {PYTHONW!r}" in texto
    assert "WindowStyle" not in texto and "Hidden" not in texto
    compile(texto, NOME_LANCADOR, "exec")


def test_arquivos_gerados_e_comandos_de_registro():
    arquivos = gerar(WINDOWS, CONFIG, HOJE)
    assert [(a.nome, a.encoding) for a in arquivos] == [
        ("motim_lancador.pyw", "utf-8"), ("motim-ciclo.xml", "utf-16"), ("motim-saude.xml", "utf-16")]
    for arquivo in arquivos:
        _sem_proibidos(arquivo.conteudo)
    assert comandos_de_registro(WINDOWS, CONFIG) == [
        r'schtasks /Create /TN "Motim\Ciclo diario" /XML "C:\Users\operador\motim-saas\data\agenda\motim-ciclo.xml"',
        r'schtasks /Create /TN "Motim\Verificador" /XML "C:\Users\operador\motim-saas\data\agenda\motim-saude.xml"',
    ]


@pytest.mark.parametrize("pythonw", [r"C:\x\.venv\Scripts\python.exe", r"C:\x\.venv\Scripts\pythonw.cmd",
                                     "powershell.exe"])
def test_interpretador_com_janela_e_recusado(pythonw):
    with pytest.raises(ErroAgenda, match="pythonw.exe"):
        Instalacao(pythonw, r"C:\x", r"C:\x\data\motim.db", r"C:\x\data\agenda")


def test_lancador_gerado_abre_o_comando_sem_janela_e_registra_no_log(tmp_path, monkeypatch):
    repo = tmp_path / "repo"
    repo.mkdir()
    (repo / ".env").write_text("# comentário\nMOTIM_SLACK_MENCAO=U0SINTETICO\nexport OUTRA='valor x'\n"
                               "MOTIM_SLACK_WEBHOOK=\n", encoding="utf-8")
    banco = repo / "data" / "motim.db"
    instalacao = Instalacao(str(tmp_path / "venv" / "pythonw.exe"), str(repo), str(banco), str(repo / "agenda"))
    destino = tmp_path / NOME_LANCADOR
    destino.write_text(lancador(instalacao, CONFIG, HOJE), encoding="utf-8")
    vistos = []

    def run_falso(comando, **opcoes):
        vistos.append((comando, opcoes))
        opcoes["stdout"].write("saida do comando\n")
        return subprocess.CompletedProcess(comando, 6)

    monkeypatch.setattr(subprocess, "run", run_falso)
    monkeypatch.setenv("OUTRA", "do ambiente")
    modulo = runpy.run_path(str(destino))
    assert modulo["main"](["lancador", "nao-existe"]) == 2
    assert modulo["main"](["lancador", "saude"]) == 6
    comando, opcoes = vistos[0]
    assert comando == [instalacao.pythonw, "-m", "motim_crawler", "--db", str(banco), "saude", "verificar", "--apply"]
    assert opcoes["cwd"] == str(repo) and opcoes["stdin"] == subprocess.DEVNULL
    assert opcoes["timeout"] == CONFIG.saude.teto_segundos + 60
    ambiente = opcoes["env"]
    assert ambiente["MOTIM_SLACK_MENCAO"] == "U0SINTETICO"
    assert ambiente["OUTRA"] == "do ambiente"
    assert "MOTIM_SLACK_WEBHOOK" not in ambiente
    assert ambiente["PYTHONUTF8"] == "1" and ambiente["PYTHONPATH"] == str(repo / "src")
    log = next((repo / "data" / "logs").iterdir()).read_text(encoding="utf-8")
    assert "início: saude" in log and "saida do comando" in log and "código 6" in log


def test_lancador_gerado_converte_sinal_e_teto_em_falha(tmp_path, monkeypatch):
    instalacao = Instalacao(str(tmp_path / "pythonw.exe"), str(tmp_path), str(tmp_path / "data" / "motim.db"),
                            str(tmp_path))
    destino = tmp_path / NOME_LANCADOR
    destino.write_text(lancador(instalacao, CONFIG, HOJE), encoding="utf-8")
    respostas = iter([subprocess.CompletedProcess([], -9), subprocess.TimeoutExpired("x", 1)])

    def run_falso(comando, **opcoes):
        resposta = next(respostas)
        if isinstance(resposta, Exception):
            raise resposta
        return resposta

    monkeypatch.setattr(subprocess, "run", run_falso)
    modulo = runpy.run_path(str(destino))
    assert modulo["main"](["lancador", "ciclo"]) == 1
    assert modulo["main"](["lancador", "ciclo"]) == 1


def test_cli_simula_por_padrao_e_escreve_com_apply(caminho_banco, relogio, saida, tmp_path, pythonw_existente):
    pasta = tmp_path / "agenda"
    argumentos = ["--db", str(caminho_banco), "agenda", "instalar", "--pythonw", pythonw_existente,
                  "--saida", str(pasta)]
    assert main(argumentos, relogio=relogio, saida=saida, ambiente={}) == 0
    assert not pasta.exists()
    assert "[simulação] escreveria" in saida.getvalue()
    assert main([*argumentos, "--apply"], relogio=relogio, saida=saida, ambiente={}) == 0
    assert sorted(p.name for p in pasta.iterdir()) == ["motim-ciclo.xml", "motim-saude.xml", "motim_lancador.pyw"]
    xml = (pasta / "motim-ciclo.xml").read_bytes()
    assert xml[:2] == b"\xff\xfe"
    raiz = ET.fromstring(xml)
    assert raiz.find("t:Actions/t:Exec/t:Command", NS).text == pythonw_existente
    assert raiz.find("t:Principals/t:Principal/t:UserId", NS) is None
    assert "schtasks /Create" in saida.getvalue()


def test_cli_usuario_do_ambiente(caminho_banco, relogio, saida, tmp_path, pythonw_existente):
    pasta = tmp_path / "agenda"
    assert main(["--db", str(caminho_banco), "agenda", "instalar", "--pythonw", pythonw_existente, "--saida",
                 str(pasta), "--apply"],
                relogio=relogio, saida=saida, ambiente={"USERDOMAIN": "MAQUINA", "USERNAME": "operador"}) == 0
    raiz = ET.fromstring((pasta / "motim-saude.xml").read_bytes())
    assert raiz.find("t:Principals/t:Principal/t:UserId", NS).text == r"MAQUINA\operador"


def test_cli_recusa_pythonw_inexistente_no_windows(caminho_banco, relogio, saida, tmp_path, monkeypatch):
    # A conferência só roda no Windows; aqui ela é forçada para valer também no Linux do CI.
    monkeypatch.setattr("motim_crawler.cli.sys.platform", "win32")
    codigo = main(["--db", str(caminho_banco), "agenda", "instalar", "--pythonw",
                   str(tmp_path / "nao_existe" / "pythonw.exe"), "--saida", str(tmp_path / "agenda"), "--apply"],
                  relogio=relogio, saida=saida, ambiente={})
    assert codigo == 2 and not (tmp_path / "agenda").exists()
    assert "não existe" in saida.getvalue()


def test_cli_recusa_python_com_janela(caminho_banco, relogio, saida, tmp_path):
    codigo = main(["--db", str(caminho_banco), "agenda", "instalar", "--pythonw", r"C:\x\python.exe", "--saida",
                   str(tmp_path / "agenda"), "--apply"], relogio=relogio, saida=saida, ambiente={})
    assert codigo == 2 and not (tmp_path / "agenda").exists()


def test_lancador_tem_o_teste_do_canal(tmp_path, monkeypatch):
    instalacao = Instalacao(str(tmp_path / "pythonw.exe"), str(tmp_path), str(tmp_path / "data" / "motim.db"),
                            str(tmp_path))
    destino = tmp_path / NOME_LANCADOR
    destino.write_text(lancador(instalacao, CONFIG, HOJE), encoding="utf-8")
    vistos = []
    monkeypatch.setattr(subprocess, "run", lambda comando, **o: vistos.append(comando) or
                        subprocess.CompletedProcess(comando, 0))
    assert runpy.run_path(str(destino))["main"](["lancador", "teste"]) == 0
    assert vistos[0][-3:] == ["saude", "testar-alerta", "--apply"]
