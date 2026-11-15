"""Alerta: Slack com prova de entrega, e-mail de reserva, janela sem repetição. Sem rede."""

import json
import smtplib
from datetime import timedelta

import pytest

from conftest import MOMENTO
from motim_crawler import alerta as al
from motim_crawler.relogio import relogio_fixo

WEBHOOK = "https://hooks.slack.com/services/T000/B000/sintetico"
AMBIENTE_COMPLETO = {
    "MOTIM_SLACK_WEBHOOK": WEBHOOK,
    "MOTIM_SLACK_MENCAO": "U0SINTETICO",
    "MOTIM_SMTP_SERVIDOR": "smtp.exemplo.invalid",
    "MOTIM_SMTP_USUARIO": "robo",
    "MOTIM_SMTP_SENHA": "senha-sintetica",
    "MOTIM_ALERTA_REMETENTE": "robo@exemplo.invalid",
    "MOTIM_ALERTA_DESTINATARIO": "operacao@exemplo.invalid",
}
ALERTA = al.Alerta(("atrasada",), "rodada parada", ("a última rodada ok terminou em 2026-11-11 12:00 UTC, há 48 h",))


class SlackFalso:
    def __init__(self, status=200, corpo=b"ok", erro=None):
        self.status, self.corpo, self.erro = status, corpo, erro
        self.chamadas = []

    def __call__(self, url, corpo, timeout):
        self.chamadas.append((url, json.loads(corpo), timeout))
        if self.erro:
            raise self.erro
        return al.RespostaSlack(self.status, self.corpo)


class SmtpFalso:
    """Servidor SMTP em memória, no formato do smtplib.SMTP."""

    instancias = []

    def __init__(self, host, porta, timeout=None, context=None, recusar=None, erro=None):
        self.host, self.porta, self.timeout = host, porta, timeout
        self.recusar, self.erro = recusar or {}, erro
        self.enviadas, self.passos = [], []
        SmtpFalso.instancias.append(self)

    def starttls(self, context=None):
        self.passos.append("starttls")

    def login(self, usuario, senha):
        self.passos.append("login")

    def send_message(self, mensagem):
        if self.erro:
            raise self.erro
        self.enviadas.append(mensagem)
        return self.recusar

    def quit(self):
        self.passos.append("quit")

    def close(self):
        self.passos.append("close")


@pytest.fixture(autouse=True)
def limpar_smtp():
    SmtpFalso.instancias = []


def _entregar(tmp_path, ambiente=None, slack=None, smtp=SmtpFalso, relogio=None, restante=lambda: 100.0,
              **extra):
    return al.entregar(
        ALERTA, al.Canais.do_ambiente(AMBIENTE_COMPLETO if ambiente is None else ambiente),
        caminho=tmp_path / "data" / "alerta-estado.json", relogio=relogio or relogio_fixo(MOMENTO),
        janela_horas=12, timeout=20, restante=restante, transporte_slack=slack or SlackFalso(),
        fabrica_smtp=smtp, **extra)


def _estado(tmp_path):
    return json.loads((tmp_path / "data" / "alerta-estado.json").read_text(encoding="utf-8"))


def test_slack_entrega_com_mencao_e_confere_a_resposta(tmp_path):
    slack = SlackFalso()
    entrega = _entregar(tmp_path, slack=slack)
    assert entrega.situacao == "entregue" and entrega.canal == "slack"
    url, corpo, timeout = slack.chamadas[0]
    assert url == WEBHOOK and timeout == 20
    assert corpo["text"].startswith("<@U0SINTETICO> ")
    assert SmtpFalso.instancias == []
    assert _estado(tmp_path)["enviados"] == {"atrasada": "2026-11-13T12:00:00Z"}


@pytest.mark.parametrize("slack", [
    SlackFalso(status=404, corpo=b"no_service"),
    SlackFalso(status=200, corpo=b"invalid_payload"),
    SlackFalso(erro=al.ErroEntrega("Slack inacessível (URLError)")),
    SlackFalso(erro=OSError("rede caiu")),
])
def test_slack_falha_e_email_entrega(tmp_path, slack):
    entrega = _entregar(tmp_path, slack=slack)
    assert entrega.situacao == "entregue" and entrega.canal == "email"
    assert entrega.falhas and entrega.falhas[0].startswith("slack:")
    servidor = SmtpFalso.instancias[0]
    assert servidor.passos == ["starttls", "login", "quit"]
    mensagem = servidor.enviadas[0]
    assert mensagem["To"] == "operacao@exemplo.invalid"
    assert mensagem["Subject"] == "[Motim crawler] rodada parada"
    assert "e-mail de reserva" in mensagem.get_content()
    assert _estado(tmp_path)["ultimo_envio"]["canal"] == "email"


def test_falha_nos_dois_fica_gravada(tmp_path):
    def smtp_que_recusa(host, porta, timeout=None):
        return SmtpFalso(host, porta, timeout, recusar={"operacao@exemplo.invalid": (550, b"nao")})

    entrega = _entregar(tmp_path, slack=SlackFalso(status=500, corpo=b""), smtp=smtp_que_recusa)
    assert entrega.situacao == "falhou" and not entrega.ok
    assert entrega.falhas == ["slack: Slack respondeu HTTP 500",
                              "email: o servidor SMTP recusou 1 destinatário(s)"]
    estado = _estado(tmp_path)
    assert estado["enviados"] == {}
    assert estado["falhas_entrega"][-1]["chaves"] == ["atrasada"]
    assert len(estado["falhas_entrega"][-1]["falhas"]) == 2
    assert SmtpFalso.instancias[0].passos[-1] == "close"


def test_erro_de_smtp_vira_falha_sem_mensagem_do_sistema(tmp_path):
    def smtp_quebrado(host, porta, timeout=None):
        return SmtpFalso(host, porta, timeout, erro=smtplib.SMTPServerDisconnected("conexão com robo@x caiu"))

    entrega = _entregar(tmp_path, slack=SlackFalso(status=403, corpo=b"action_prohibited"), smtp=smtp_quebrado)
    assert entrega.situacao == "falhou"
    assert entrega.falhas[1] == "email: SMTP falhou (SMTPServerDisconnected)"


def test_sem_canal_configurado_falha(tmp_path):
    entrega = _entregar(tmp_path, ambiente={})
    assert entrega.situacao == "falhou"
    assert "não configurado" in entrega.falhas[0] and "não configurado" in entrega.falhas[1]
    assert _estado(tmp_path)["falhas_entrega"]


def test_sem_repeticao_dentro_da_janela(tmp_path):
    slack = SlackFalso()
    assert _entregar(tmp_path, slack=slack).situacao == "entregue"
    depois = relogio_fixo(MOMENTO + timedelta(hours=11, minutes=59))
    assert _entregar(tmp_path, slack=slack, relogio=depois).situacao == "suprimido"
    assert len(slack.chamadas) == 1
    passada = relogio_fixo(MOMENTO + timedelta(hours=12))
    assert _entregar(tmp_path, slack=slack, relogio=passada).situacao == "entregue"
    assert len(slack.chamadas) == 2


def test_alerta_novo_sai_mesmo_dentro_da_janela(tmp_path):
    slack = SlackFalso()
    _entregar(tmp_path, slack=slack)
    outro = al.Alerta(("atrasada", "falha:7"), "rodada parada e rodada em falha", ("x",))
    entrega = al.entregar(outro, al.Canais.do_ambiente(AMBIENTE_COMPLETO), caminho=tmp_path / "data" /
                          "alerta-estado.json", relogio=relogio_fixo(MOMENTO + timedelta(hours=1)), janela_horas=12,
                          timeout=20, restante=lambda: 100.0, transporte_slack=slack, fabrica_smtp=SmtpFalso)
    assert entrega.situacao == "entregue" and len(slack.chamadas) == 2


def test_falha_de_entrega_nao_conta_para_a_janela(tmp_path):
    assert _entregar(tmp_path, slack=SlackFalso(status=500), ambiente={**AMBIENTE_COMPLETO,
                     "MOTIM_SMTP_SERVIDOR": ""}).situacao == "falhou"
    slack = SlackFalso()
    assert _entregar(tmp_path, slack=slack).situacao == "entregue"


def test_estado_ilegivel_recomeca_e_avisa(tmp_path):
    destino = tmp_path / "data" / "alerta-estado.json"
    destino.parent.mkdir(parents=True)
    destino.write_text("{quebrado", encoding="utf-8")
    entrega = _entregar(tmp_path)
    assert entrega.situacao == "entregue"
    assert any("ilegível" in aviso for aviso in entrega.avisos)
    assert _estado(tmp_path)["enviados"]["atrasada"]


def test_sem_tempo_nao_tenta(tmp_path):
    slack = SlackFalso()
    entrega = _entregar(tmp_path, slack=slack, restante=lambda: 0.5)
    assert entrega.situacao == "falhou" and slack.chamadas == []
    assert all("sem tempo" in f for f in entrega.falhas)


def test_timeout_respeita_o_tempo_restante(tmp_path):
    slack = SlackFalso()
    _entregar(tmp_path, slack=slack, restante=lambda: 7.0)
    assert slack.chamadas[0][2] == 7.0


@pytest.mark.parametrize("ambiente, aviso", [
    ({"MOTIM_SLACK_WEBHOOK": "https://outro.exemplo.invalid/x"}, "não é um webhook do Slack"),
    ({"MOTIM_SLACK_WEBHOOK": WEBHOOK, "MOTIM_SLACK_MENCAO": "@felipe"}, "fora do formato"),
    ({"MOTIM_SLACK_WEBHOOK": WEBHOOK}, "sem mencionar ninguém"),
    ({**AMBIENTE_COMPLETO, "MOTIM_SMTP_PORTA": "abc"}, "número de porta"),
    ({**AMBIENTE_COMPLETO, "MOTIM_SMTP_SEGURANCA": "tls"}, "starttls, ssl, nenhuma"),
    ({**AMBIENTE_COMPLETO, "MOTIM_SMTP_SENHA": ""}, "vão juntos"),
    ({**AMBIENTE_COMPLETO, "MOTIM_SMTP_SEGURANCA": "nenhuma"}, "sem criptografia"),
])
def test_configuracao_malformada_avisa_sem_mostrar_o_valor(ambiente, aviso):
    canais = al.Canais.do_ambiente(ambiente)
    assert any(aviso in a for a in canais.avisos)
    for a in canais.avisos:
        assert "sintetico" not in a and "senha-sintetica" not in a and "outro.exemplo" not in a


def test_mensagem_nao_leva_segredo():
    texto = al.texto_slack(ALERTA, "U0SINTETICO")
    assert WEBHOOK not in texto and "senha" not in texto
