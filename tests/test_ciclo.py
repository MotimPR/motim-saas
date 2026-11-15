"""Ciclo diário: guardas, falha, sinal, teto de tempo, Ctrl+C e simulação. Sem rede.

Os processos filhos são de verdade: a etapa que roda chama ``python -m
motim_crawler`` no banco do teste, e as falhas são scripts curtos de Python que
saem com código, morrem por sinal ou dormem além do teto.
"""

import io
import json
import os
import signal
import sqlite3
import sys
import time

import pytest

from conftest import AGORA, inserir_consulta, inserir_pessoa, registrar_sincronizacao
from motim_crawler.agenda_config import ConfigCiclo
from motim_crawler.ciclo import (
    ETAPAS_CICLO,
    Ciclo,
    EtapaCiclo,
    Situacao,
    argv_base_padrao,
    caminho_trava_ciclo,
)
from motim_crawler.cli import main
from motim_crawler.trava import TravaBanco

CONFIG = ConfigCiclo(teto_total_segundos=120, teto_etapa_segundos=60, tetos_por_etapa={}, espera_trava_segundos=1)
SCRIPT = [sys.executable, "-c"]


def livre(_):
    return None


def etapa_script(nome, codigo_python):
    return EtapaCiclo(nome, (codigo_python,), livre)


def novo_ciclo(caminho, relogio, saida, *, etapas=ETAPAS_CICLO, argv_base=None, lancar=None, config=CONFIG,
               monotonico=time.monotonic, ambiente=None):
    extra = {"lancar": lancar} if lancar else {}
    return Ciclo(caminho, config, horas_validade_exclusoes=24, relogio=relogio, monotonico=monotonico,
                 dormir=lambda s: None, ambiente=ambiente or {"PATH": os.environ.get("PATH", "")},
                 argv_base=argv_base or argv_base_padrao(caminho), etapas=etapas,
                 dizer=lambda texto: print(texto, file=saida), **extra)


def linhas(conn):
    return [dict(r) for r in conn.execute("SELECT id, etapa, status, escopo, erro, parametros FROM rodadas ORDER BY id")]


def situacoes(resultado):
    return [(e.nome, e.situacao) for e in resultado.etapas]


class ProcessoFalso:
    def __init__(self, codigo=0, ao_esperar=None):
        self.codigo, self.ao_esperar = codigo, ao_esperar
        self.returncode = None
        self.passos = []

    def wait(self, timeout=None):
        if self.ao_esperar is not None:
            acao, self.ao_esperar = self.ao_esperar, None
            acao()
        self.returncode = self.codigo
        return self.codigo

    def kill(self):
        self.passos.append("kill")

    def terminate(self):
        self.passos.append("terminate")


def test_banco_vazio_so_repontuar_roda_e_as_puladas_nao_viram_ok(caminho_banco, conn, relogio, saida):
    resultado = novo_ciclo(caminho_banco, relogio, saida).executar()
    assert situacoes(resultado) == [
        ("descoberta", Situacao.PULADA_GUARDA),
        ("enriquecimento", Situacao.PULADA_GUARDA),
        ("repontuar", Situacao.OK),
        ("gate", Situacao.PULADA_GUARDA),
        ("confirmacao", Situacao.PULADA_GUARDA),
    ]
    assert resultado.codigo_saida() == 0
    gravadas = linhas(conn)
    assert [(r["etapa"], r["status"]) for r in gravadas] == [
        ("descoberta", "parcial"), ("enriquecimento", "parcial"), ("repontuar", "ok"), ("gate", "parcial"),
        ("confirmacao", "parcial")]
    assert "nenhuma consulta ativa" in gravadas[0]["erro"]
    assert "exclusoes_ausentes" in gravadas[3]["erro"] and "a fila não é montada" in gravadas[3]["erro"]
    assert gravadas[0]["escopo"] == "ciclo" and gravadas[2]["escopo"] != "ciclo"
    assert json.loads(gravadas[0]["parametros"])["situacao"] == "pulada_guarda"
    # A rodada que o filho gravou leva a marca do ciclo, a mesma das linhas do próprio ciclo.
    marcas = {json.loads(r["parametros"])["ciclo"] for r in gravadas}
    assert len(marcas) == 1 and marcas.pop()


def test_rodada_do_ciclo_conta_para_o_verificador_e_a_manual_nao(caminho_banco, conn, relogio, saida):
    from motim_crawler.agenda_config import SAUDE_RESERVA
    from motim_crawler.saude import diagnosticar

    assert main(["--db", str(caminho_banco), "repontuar", "--apply"], relogio=relogio, saida=saida,
                ambiente={}) == 0
    manual = linhas(conn)[-1]
    assert manual["status"] == "ok" and "ciclo" not in json.loads(manual["parametros"])
    assert [p.chave for p in diagnosticar(conn, relogio, SAUDE_RESERVA).problemas] == ["sem_rodada_ok"]

    novo_ciclo(caminho_banco, relogio, saida, ambiente={"PATH": os.environ.get("PATH", ""),
                                                        "MOTIM_CICLO": "valor-herdado"}).executar()
    do_ciclo = [r for r in linhas(conn) if r["etapa"] == "repontuar"][-1]
    assert do_ciclo["status"] == "ok" and do_ciclo["escopo"] != "ciclo"
    assert json.loads(do_ciclo["parametros"])["ciclo"] not in ("", "valor-herdado")
    assert diagnosticar(conn, relogio, SAUDE_RESERVA).problemas == ()


def test_etapa_sem_implementacao_aparece_pulada_nunca_ok(caminho_banco, conn, relogio, saida):
    from motim_crawler.relogio import agora_iso, relogio_sistema

    inserir_pessoa(conn)
    # O filho do gate roda com o relógio do sistema: as exclusões têm de estar frescas agora.
    registrar_sincronizacao(conn, agora_iso(relogio_sistema))
    resultado = novo_ciclo(caminho_banco, relogio, saida).executar()
    # O gate roda (passo 4); a confirmação é o fluxo supervisionado do Cowork.
    assert dict(situacoes(resultado))["gate"] == Situacao.OK
    assert dict(situacoes(resultado))["confirmacao"] == Situacao.PULADA_SEM_IMPLEMENTACAO
    gravadas = {r["etapa"]: r for r in linhas(conn)}
    assert gravadas["confirmacao"]["status"] == "parcial"
    assert gravadas["confirmacao"]["erro"] == "pulada, sem implementação"
    assert "pulada, sem implementação" in saida.getvalue()
    assert resultado.codigo_saida() == 0


def test_enriquecimento_roda_no_ciclo_e_a_rodada_leva_a_marca(caminho_banco, conn, relogio, saida):
    pid = inserir_pessoa(conn)
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, 'candidato', ?)",
                 (pid, AGORA))
    conn.execute("INSERT INTO evidencias (pessoa_id, fonte, url, trecho, prova, forca, coletada_em, versao_regras, "
                 "ref_origem) VALUES (?, 'brave_search', 'https://br.linkedin.com/in/x', "
                 "'Bacharel em Direito pela USP', 'escola_curso', 'fraca', ?, 1, 't0')", (pid, AGORA))
    resultado = novo_ciclo(caminho_banco, relogio, saida).executar()
    assert dict(situacoes(resultado))["enriquecimento"] == Situacao.OK
    rodadas = [r for r in linhas(conn) if r["etapa"] == "enriquecimento"]
    assert len(rodadas) == 1 and rodadas[0]["status"] == "ok" and rodadas[0]["escopo"] != "ciclo"
    parametros = json.loads(rodadas[0]["parametros"])
    # A marca do ciclo é a mesma das linhas que o próprio ciclo gravou.
    marcas = {json.loads(r["parametros"])["ciclo"] for r in linhas(conn)}
    assert parametros["ciclo"] and marcas == {parametros["ciclo"]}
    assert parametros["resultado"]["pessoas_avaliadas"] == 1
    assert conn.execute("SELECT status FROM pessoas WHERE id = ?", (pid,)).fetchone()[0] == "em_analise"


def test_etapa_que_falha_para_o_ciclo(caminho_banco, conn, relogio, saida):
    etapas = (etapa_script("descoberta", "import sys; sys.exit(3)"), etapa_script("repontuar", "pass"))
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, argv_base=SCRIPT).executar()
    assert situacoes(resultado) == [("descoberta", Situacao.FALHA), ("repontuar", Situacao.NAO_RODOU)]
    assert resultado.codigo_saida() == 1
    gravadas = linhas(conn)
    assert gravadas[0]["status"] == "abortada"
    assert gravadas[0]["erro"] == "a etapa terminou com código 3 (banco ausente ou em versão errada)"
    assert gravadas[1]["status"] == "parcial"
    assert gravadas[1]["erro"] == "não rodou: o ciclo parou na falha da etapa descoberta"


@pytest.mark.skipif(sys.platform == "win32", reason="sinal POSIX")
def test_etapa_morta_por_sinal_e_falha(caminho_banco, conn, relogio, saida):
    matar = "import os, signal; os.kill(os.getpid(), signal.SIGKILL)"
    etapas = (etapa_script("descoberta", matar), etapa_script("repontuar", "pass"))
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, argv_base=SCRIPT).executar()
    assert situacoes(resultado)[0] == ("descoberta", Situacao.FALHA)
    assert resultado.codigo_saida() == 1
    assert linhas(conn)[0]["erro"] == "a etapa morreu pelo sinal 9 (SIGKILL)"


def test_codigo_negativo_e_falha_e_fecha_a_linha_aberta(caminho_banco, conn, relogio, saida):
    def abrir_linha():
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                     "VALUES ('descoberta', 'em_andamento', 'x', '{}', '0', 1, ?)", (AGORA,))

    etapas = (etapa_script("descoberta", "ignorado"),)
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas,
                           lancar=lambda argv, amb: ProcessoFalso(-signal.SIGTERM, abrir_linha)).executar()
    assert situacoes(resultado) == [("descoberta", Situacao.FALHA)]
    gravadas = linhas(conn)
    assert len(gravadas) == 1 and gravadas[0]["status"] == "abortada"
    assert "sinal 15 (SIGTERM)" in gravadas[0]["erro"]


def test_teto_de_tempo_mata_a_etapa_e_fecha_a_linha_dela(caminho_banco, conn, relogio, saida):
    abre_e_dorme = (
        "import sqlite3, sys, time\n"
        f"c = sqlite3.connect({str(caminho_banco)!r}, isolation_level=None)\n"
        "c.execute(\"INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
        f"VALUES ('descoberta', 'em_andamento', 'x', '{{}}', '0', 1, '{AGORA}')\")\n"
        "c.close()\n"
        "time.sleep(60)\n"
    )
    config = ConfigCiclo(teto_total_segundos=120, teto_etapa_segundos=60, tetos_por_etapa={"descoberta": 2},
                         espera_trava_segundos=1)
    etapas = (etapa_script("descoberta", abre_e_dorme), etapa_script("repontuar", "pass"))
    inicio = time.monotonic()
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, argv_base=SCRIPT, config=config).executar()
    assert time.monotonic() - inicio < 30
    assert situacoes(resultado) == [("descoberta", Situacao.INTERROMPIDA), ("repontuar", Situacao.NAO_RODOU)]
    assert resultado.codigo_saida() == 1
    gravadas = linhas(conn)
    assert gravadas[0]["status"] == "interrompida" and gravadas[0]["escopo"] == "x"
    assert gravadas[0]["erro"] == "a etapa passou do teto de tempo da etapa (2 s) e foi morta"
    assert len(gravadas) == 2


def test_teto_total_do_ciclo(caminho_banco, conn, relogio, saida):
    marcas = iter([0.0])

    def monotonico():
        return next(marcas, 1000.0)

    etapas = (etapa_script("descoberta", "pass"), etapa_script("repontuar", "pass"))
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, argv_base=SCRIPT,
                           monotonico=monotonico).executar()
    assert situacoes(resultado) == [("descoberta", Situacao.INTERROMPIDA), ("repontuar", Situacao.NAO_RODOU)]
    gravadas = linhas(conn)
    assert gravadas[0]["status"] == "interrompida"
    assert "teto total do ciclo (120 s) estourou antes desta etapa" in gravadas[0]["erro"]


def test_codigo_zero_sem_gravar_a_rodada_e_falha(caminho_banco, conn, relogio, saida):
    etapas = (etapa_script("repontuar", "pass"),)
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, argv_base=SCRIPT).executar()
    assert situacoes(resultado) == [("repontuar", Situacao.FALHA)]
    assert linhas(conn)[0]["erro"] == "a etapa terminou com código 0 sem gravar a rodada"


def test_rodada_parcial_do_filho(caminho_banco, conn, relogio, saida):
    def parcial():
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                     "terminada_em) VALUES ('descoberta', 'parcial', 'x', '{}', '0', 1, ?, ?)", (AGORA, AGORA))

    etapas = (etapa_script("descoberta", "ignorado"),)
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas,
                           lancar=lambda argv, amb: ProcessoFalso(5, parcial)).executar()
    assert situacoes(resultado) == [("descoberta", Situacao.PARCIAL)]
    assert resultado.codigo_saida() == 5


def test_ctrl_c_grava_a_etapa_como_interrompida(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn, fonte="manual")
    processos = []

    def lancar(argv, ambiente):
        def interromper():
            raise KeyboardInterrupt

        processos.append(ProcessoFalso(130, interromper))
        return processos[-1]

    resultado = novo_ciclo(caminho_banco, relogio, saida, lancar=lancar).executar()
    assert resultado.interrompido and resultado.codigo_saida() == 130
    assert situacoes(resultado)[0] == ("descoberta", Situacao.INTERROMPIDA)
    assert all(s == Situacao.NAO_RODOU for _, s in situacoes(resultado)[1:])
    assert processos[0].passos == ["terminate"] and len(processos) == 1
    gravadas = linhas(conn)
    assert gravadas[0]["status"] == "interrompida" and gravadas[0]["erro"] == "Ctrl+C"
    assert len(gravadas) == 5


def test_gate_sincroniza_as_exclusoes_antes_da_guarda(caminho_banco, conn, relogio, saida):
    vistos = []

    def gate_gravou():
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                     "terminada_em) VALUES ('gate', 'ok', 'lista=direito_usp', '{}', 'v', 1, ?, ?)", (AGORA, AGORA))

    def lancar(argv, ambiente):
        vistos.append((argv, ambiente))
        if "sincronizar-exclusoes" in argv:
            return ProcessoFalso(0, lambda: registrar_sincronizacao(conn, AGORA))
        return ProcessoFalso(0, gate_gravou)

    etapas = ETAPAS_CICLO[3:]
    ambiente = {"MOTIM_HUBSPOT_TOKEN": "token-sintetico"}
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas, lancar=lancar,
                           ambiente=ambiente).executar()
    assert situacoes(resultado) == [("gate", Situacao.OK), ("confirmacao", Situacao.PULADA_SEM_IMPLEMENTACAO)]
    argv, ambiente_filho = vistos[0]
    assert argv[-3:] == ["hubspot", "sincronizar-exclusoes", "--apply"]
    assert argv[argv.index("--db") + 1] == str(caminho_banco)
    assert ambiente_filho["PYTHONUTF8"] == "1" and ambiente_filho["PYTHONPATH"]
    # Depois do preparo e da guarda, o próprio gate roda, com a marca do ciclo.
    argv_gate, ambiente_gate = vistos[1]
    assert argv_gate[-4:] == ["rodada", "--etapa", "gate", "--apply"]
    assert ambiente_gate["MOTIM_CICLO"]


def test_falha_na_sincronizacao_e_falha_do_gate(caminho_banco, conn, relogio, saida):
    etapas = ETAPAS_CICLO[3:]
    resultado = novo_ciclo(caminho_banco, relogio, saida, etapas=etapas,
                           lancar=lambda argv, amb: ProcessoFalso(1),
                           ambiente={"MOTIM_HUBSPOT_TOKEN": "token-sintetico"}).executar()
    assert situacoes(resultado) == [("gate", Situacao.FALHA), ("confirmacao", Situacao.NAO_RODOU)]
    assert linhas(conn)[0]["erro"] == "a sincronização das exclusões do HubSpot terminou com código 1"


def test_cli_simulacao_nao_grava_nem_abre_processo(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn, fonte="manual")

    def proibido(argv, ambiente):
        raise AssertionError("a simulação abriu processo")

    codigo = main(["--db", str(caminho_banco), "ciclo"], relogio=relogio, saida=saida, ambiente={},
                  lancar_processo=proibido)
    assert codigo == 0
    assert linhas(conn) == []
    texto = saida.getvalue()
    assert "[simulação] descoberta: rodaria rodada --etapa descoberta --apply, teto de 7200 s" in texto
    assert "[simulação] enriquecimento: pulada pela guarda" in texto
    assert "[simulação] gate: pulada pela guarda (sem exclusões frescas" in texto
    assert "nada gravado" in texto


def test_cli_apply_roda_e_resume(caminho_banco, conn, relogio, saida):
    codigo = main(["--db", str(caminho_banco), "ciclo", "--apply"], relogio=relogio, saida=saida,
                  ambiente={"PATH": os.environ.get("PATH", "")})
    assert codigo == 0
    assert "ciclo: 4 pulada pela guarda, 1 ok" in saida.getvalue()
    assert [r["status"] for r in linhas(conn)].count("ok") == 1


def test_cli_dois_ciclos_nao_rodam_juntos(caminho_banco, conn, relogio, saida):
    with TravaBanco(caminho_trava_ciclo(caminho_banco)):
        codigo = main(["--db", str(caminho_banco), "ciclo", "--apply"], relogio=relogio, saida=saida, ambiente={})
    assert codigo == 4
    assert "outro ciclo" in saida.getvalue()
    assert linhas(conn) == []


def test_cli_banco_ausente(tmp_path, relogio, saida):
    codigo = main(["--db", str(tmp_path / "nao" / "existe.db"), "ciclo", "--apply"], relogio=relogio, saida=saida,
                  ambiente={})
    assert codigo == 3
    assert not (tmp_path / "nao").exists()


def test_etapas_fora_do_vocabulario_recusadas(caminho_banco, relogio):
    with pytest.raises(ValueError):
        novo_ciclo(caminho_banco, relogio, io.StringIO(), etapas=(etapa_script("ciclo", "pass"),))


def test_trava_do_ciclo_nao_e_a_do_banco(caminho_banco):
    assert caminho_trava_ciclo(caminho_banco).name == "motim.db.ciclo"
    with TravaBanco(caminho_trava_ciclo(caminho_banco)):
        with TravaBanco(caminho_banco):
            pass
    assert sqlite3.connect(caminho_banco).execute("SELECT 1").fetchone() == (1,)


def test_sondagem_fica_fora_do_ciclo_e_nao_muda_a_decisao_dele(caminho_banco, conn, relogio, saida):
    # A etapa 'sondagem' (F0, migração 0006) é manual: não entra no ciclo diário,
    # e as linhas dela em rodadas não confundem as guardas nem a leitura do filho.
    assert "sondagem" not in [e.nome for e in ETAPAS_CICLO]
    with pytest.raises(ValueError):
        novo_ciclo(caminho_banco, relogio, io.StringIO(), etapas=(etapa_script("sondagem", "pass"),))
    for status in ("ok", "abortada"):
        conn.execute(
            "INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em)"
            " VALUES ('sondagem', ?, 'f0', '{}', 'teste', 1, '2026-11-14T10:00:00Z', '2026-11-14T10:05:00Z')",
            (status,))
    conn.commit()
    resultado = novo_ciclo(caminho_banco, relogio, saida).executar()
    assert situacoes(resultado) == [
        ("descoberta", Situacao.PULADA_GUARDA),
        ("enriquecimento", Situacao.PULADA_GUARDA),
        ("repontuar", Situacao.OK),
        ("gate", Situacao.PULADA_GUARDA),
        ("confirmacao", Situacao.PULADA_GUARDA),
    ]
    assert resultado.codigo_saida() == 0
    gravadas = linhas(conn)
    assert [(r["etapa"], r["status"]) for r in gravadas[:2]] == [("sondagem", "ok"), ("sondagem", "abortada")]
    assert all(r["etapa"] != "sondagem" for r in gravadas[2:])
