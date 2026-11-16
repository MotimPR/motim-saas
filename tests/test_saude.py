"""Verificador independente: lê só o banco e alerta quando a rodada para ou falha. Sem rede."""

import io
import json
from datetime import timedelta

from conftest import MOMENTO, inserir_pessoa
from motim_crawler.agenda_config import SAUDE_RESERVA
from motim_crawler.alerta import RespostaSlack
from motim_crawler.cli import SAIDA_ALERTA, SAIDA_FALHA, SAIDA_OK, main
from motim_crawler.relogio import iso, relogio_fixo
from motim_crawler.saude import diagnosticar

AMBIENTE = {"MOTIM_SLACK_WEBHOOK": "https://hooks.slack.com/services/T0/B0/sintetico",
            "MOTIM_SLACK_MENCAO": "U0SINTETICO"}


def rodada(conn, status, horas_atras, etapa="repontuar", erro=None, duracao_min=5, ciclo=True, parametros=None):
    """Por padrão, rodada aberta pelo ciclo agendado (com a marca); ``ciclo=False`` é a manual."""
    fim = MOMENTO - timedelta(hours=horas_atras)
    inicio = fim - timedelta(minutes=duracao_min)
    dados = dict(parametros or {})
    if ciclo:
        dados["ciclo"] = iso(inicio)
    cursor = conn.execute(
        "INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, terminada_em, "
        "erro) VALUES (?, ?, 'teste', ?, '0', 1, ?, ?, ?) RETURNING id",
        (etapa, status, json.dumps(dados), iso(inicio), None if status == "em_andamento" else iso(fim), erro))
    return int(cursor.fetchone()[0])


def sondagem(conn, horas_atras, status="ok"):
    """Sondagem manual da Brave: descoberta avulsa, sem a marca do ciclo."""
    return rodada(conn, status, horas_atras, etapa="descoberta", ciclo=False,
                  parametros={"fonte": "brave", "lista": "direito_usp", "teto_chamadas": 1})


def importacao(conn, horas_atras, status="ok"):
    return rodada(conn, status, horas_atras, etapa="importacao", ciclo=False,
                  parametros={"fonte": "linkedin_export", "arquivo": "Connections.csv"})


class SlackFalso:
    def __init__(self, status=200, corpo=b"ok"):
        self.status, self.corpo, self.textos = status, corpo, []

    def __call__(self, url, corpo, timeout):
        self.textos.append(json.loads(corpo)["text"])
        return RespostaSlack(self.status, self.corpo)


def verificar(caminho, *extra, ambiente=AMBIENTE, slack=None, relogio=None):
    saida = io.StringIO()
    codigo = main(["--db", str(caminho), "saude", "verificar", *extra], relogio=relogio or relogio_fixo(MOMENTO),
                  saida=saida, ambiente=ambiente, transporte_slack=slack or SlackFalso())
    return codigo, saida.getvalue()


def chaves(conn):
    return [p.chave for p in diagnosticar(conn, relogio_fixo(MOMENTO), SAUDE_RESERVA).problemas]


def test_rodada_ok_recente_e_saudavel(conn):
    rodada(conn, "ok", 2)
    rodada(conn, "parcial", 1, etapa="gate")
    assert chaves(conn) == []


def test_rodada_ok_velha_alerta(conn):
    rodada(conn, "ok", 37)
    assert chaves(conn) == ["atrasada"]


def test_prazo_e_configuravel(conn):
    rodada(conn, "ok", 30)
    config = type(SAUDE_RESERVA)(prazo_horas=24, teto_em_andamento_horas=6, teto_segundos=60)
    assert [p.chave for p in diagnosticar(conn, relogio_fixo(MOMENTO), config).problemas] == ["atrasada"]


def test_sem_nenhuma_rodada_alerta(conn):
    assert chaves(conn) == ["sem_rodada_ok"]


def test_so_rodadas_em_erro_alerta(conn):
    rodada(conn, "abortada", 3, etapa="descoberta")
    falha = rodada(conn, "interrompida", 2, etapa="descoberta")
    rodada(conn, "parcial", 1, etapa="gate")
    assert chaves(conn) == ["sem_rodada_ok", f"falha:{falha}"]


def test_status_diferente_de_ok_nao_e_sinal_de_vida(conn):
    rodada(conn, "ok", 40)
    rodada(conn, "parcial", 1)
    rodada(conn, "em_andamento", 0.1)
    assert chaves(conn) == ["atrasada"]


def test_falha_depois_da_ultima_ok_alerta(conn):
    rodada(conn, "ok", 3)
    falha = rodada(conn, "abortada", 2, etapa="descoberta")
    rodada(conn, "parcial", 1, etapa="gate")
    assert chaves(conn) == [f"falha:{falha}"]


def test_falha_antiga_coberta_por_ok_mais_nova_nao_alerta(conn):
    rodada(conn, "abortada", 5, etapa="descoberta")
    rodada(conn, "ok", 2)
    assert chaves(conn) == []


def test_sondagem_ok_recente_nao_esconde_ciclo_velho(conn):
    rodada(conn, "ok", 40, etapa="descoberta")
    sondagem(conn, 1)
    assert chaves(conn) == ["atrasada"]
    descricao = diagnosticar(conn, relogio_fixo(MOMENTO), SAUDE_RESERVA).problemas[0].descricao
    assert "há 40 h" in descricao


def test_importacao_ok_recente_nao_esconde_ciclo_velho(conn):
    rodada(conn, "ok", 37)
    importacao(conn, 0.5)
    rodada(conn, "ok", 2, etapa="repontuar", ciclo=False)
    assert chaves(conn) == ["atrasada"]


def test_ciclo_ok_recente_nao_alerta(conn):
    sondagem(conn, 50)
    importacao(conn, 45)
    rodada(conn, "ok", 3, etapa="descoberta")
    rodada(conn, "parcial", 2.9, etapa="enriquecimento")
    rodada(conn, "ok", 2.8, etapa="repontuar")
    assert chaves(conn) == []


def test_nenhum_ciclo_alerta_mesmo_com_manuais_ok(conn):
    sondagem(conn, 1)
    importacao(conn, 0.5)
    assert chaves(conn) == ["sem_rodada_ok"]
    descricao = diagnosticar(conn, relogio_fixo(MOMENTO), SAUDE_RESERVA).problemas[0].descricao
    assert "ciclo agendado" in descricao and "2 rodada(s)" in descricao


def test_falha_manual_depois_do_ciclo_ok_alerta_e_ok_manual_nao_cobre(conn):
    rodada(conn, "ok", 5)
    falha = sondagem(conn, 3, status="abortada")
    sondagem(conn, 1)
    assert chaves(conn) == [f"falha:{falha}"]


def test_manual_travada_tambem_alerta(conn):
    rodada(conn, "ok", 2)
    parada = rodada(conn, "em_andamento", 0, etapa="importacao", duracao_min=7 * 60, ciclo=False)
    assert chaves(conn) == [f"em_andamento:{parada}"]


def test_rodada_em_andamento_alem_do_teto_alerta(conn):
    rodada(conn, "ok", 2)
    parada = rodada(conn, "em_andamento", 0, duracao_min=7 * 60)
    rodada(conn, "em_andamento", 0, duracao_min=30)
    assert chaves(conn) == [f"em_andamento:{parada}"]


def test_cli_saudavel_sai_zero_sem_mandar(caminho_banco, conn):
    rodada(conn, "ok", 1)
    slack = SlackFalso()
    codigo, texto = verificar(caminho_banco, "--apply", slack=slack)
    assert codigo == SAIDA_OK and slack.textos == []
    assert "saudável" in texto


def test_cli_simulacao_mostra_e_nao_manda(caminho_banco, conn):
    rodada(conn, "ok", 48)
    slack = SlackFalso()
    codigo, texto = verificar(caminho_banco, slack=slack)
    assert codigo == SAIDA_ALERTA and slack.textos == []
    assert "[simulação] alertaria" in texto
    assert not (caminho_banco.parent / "alerta-estado.json").exists()


def test_cli_alerta_e_nao_repete_dentro_da_janela(caminho_banco, conn):
    rodada(conn, "ok", 48)
    slack = SlackFalso()
    assert verificar(caminho_banco, "--apply", slack=slack)[0] == SAIDA_ALERTA
    assert len(slack.textos) == 1 and slack.textos[0].startswith("<@U0SINTETICO>")
    seis_horas = relogio_fixo(MOMENTO + timedelta(hours=6))
    codigo, texto = verificar(caminho_banco, "--apply", slack=slack, relogio=seis_horas)
    assert codigo == SAIDA_ALERTA and len(slack.textos) == 1
    assert "não repetido" in texto


def test_cli_banco_ausente_alerta(tmp_path):
    slack = SlackFalso()
    codigo, texto = verificar(tmp_path / "data" / "sumiu.db", "--apply", slack=slack)
    assert codigo == SAIDA_ALERTA
    assert "banco ilegível" in slack.textos[0]
    assert str(tmp_path) not in slack.textos[0]


def test_cli_falha_nos_dois_canais_sai_com_erro(caminho_banco, conn):
    rodada(conn, "ok", 48)
    codigo, texto = verificar(caminho_banco, "--apply", slack=SlackFalso(status=500, corpo=b""))
    assert codigo == SAIDA_FALHA
    assert "não foi entregue em nenhum canal" in texto
    estado = json.loads((caminho_banco.parent / "alerta-estado.json").read_text(encoding="utf-8"))
    assert estado["falhas_entrega"][-1]["chaves"] == ["atrasada"]


def test_cli_sem_canal_e_erro_mesmo_saudavel(caminho_banco, conn):
    rodada(conn, "ok", 1)
    codigo, texto = verificar(caminho_banco, "--apply", ambiente={})
    assert codigo == SAIDA_FALHA and "nenhum canal" in texto


def test_cli_config_quebrada_ainda_alerta(caminho_banco, conn, tmp_path):
    rodada(conn, "ok", 48)
    quebrada = tmp_path / "agenda.toml"
    quebrada.write_text("[ciclo]\n", encoding="utf-8")
    slack = SlackFalso()
    saida = io.StringIO()
    codigo = main(["--db", str(caminho_banco), "--config-agenda", str(quebrada), "saude", "verificar", "--apply"],
                  relogio=relogio_fixo(MOMENTO), saida=saida, ambiente=AMBIENTE, transporte_slack=slack)
    assert codigo == SAIDA_ALERTA
    assert "rodada parada" in slack.textos[0] and "configuração da agenda ilegível" in slack.textos[0]


def test_cli_limite_de_tempo_proprio(caminho_banco, conn):
    rodada(conn, "ok", 48)
    relogios = iter([0.0] + [500.0] * 10)
    slack = SlackFalso()
    saida = io.StringIO()
    codigo = main(["--db", str(caminho_banco), "saude", "verificar", "--apply"], relogio=relogio_fixo(MOMENTO),
                  saida=saida, ambiente=AMBIENTE, transporte_slack=slack, monotonico=lambda: next(relogios))
    assert codigo == SAIDA_FALHA and slack.textos == []
    assert "sem tempo" in saida.getvalue()


def test_testar_alerta(caminho_banco):
    slack = SlackFalso()
    saida = io.StringIO()
    assert main(["--db", str(caminho_banco), "saude", "testar-alerta"], saida=saida, ambiente=AMBIENTE,
                transporte_slack=slack) == SAIDA_OK
    assert slack.textos == []
    for _ in range(2):
        assert main(["--db", str(caminho_banco), "saude", "testar-alerta", "--apply"], saida=saida,
                    ambiente=AMBIENTE, transporte_slack=slack) == SAIDA_OK
    assert len(slack.textos) == 2 and "alerta de teste" in slack.textos[0]


def test_mensagem_sem_dado_pessoal(caminho_banco, conn):
    nome = "Fulana Sintética da Silva"
    inserir_pessoa(conn, nome=nome)
    rodada(conn, "ok", 48)
    rodada(conn, "abortada", 1, etapa="descoberta", erro=f"ValueError: perfil de {nome} sem trecho")
    slack = SlackFalso()
    assert verificar(caminho_banco, "--apply", slack=slack)[0] == SAIDA_ALERTA
    texto = slack.textos[0]
    assert "rodada parada" in texto and "rodada em falha" in texto
    for proibido in (nome, "Fulana", "ValueError", "perfil", "linkedin", "@"):
        assert proibido not in texto.replace("<@U0SINTETICO>", "")
