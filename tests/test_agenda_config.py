"""Configuração da agenda: o arquivo versionado carrega e erro de digitação é erro."""

import smtplib
import urllib.request

import pytest

from motim_crawler.agenda_config import CAMINHO_PADRAO, ETAPAS_DO_CICLO, ErroConfigAgenda, carregar_config
from motim_crawler.arquivos import escrever_atomico

BASE = CAMINHO_PADRAO.read_text(encoding="utf-8")


def _config(tmp_path, texto):
    destino = tmp_path / "agenda.toml"
    destino.write_text(texto, encoding="utf-8")
    return carregar_config(destino)


def test_arquivo_versionado_carrega():
    config = carregar_config()
    assert config.ciclo.teto_da_etapa("descoberta") == 7200
    assert config.ciclo.teto_da_etapa("enriquecimento") == config.ciclo.teto_etapa_segundos
    assert config.saude.prazo_horas == 36
    assert config.agendador.horario_ciclo == "06:47"
    assert set(config.ciclo.tetos_por_etapa) <= set(ETAPAS_DO_CICLO)


@pytest.mark.parametrize("trocar, para, trecho", [
    ("prazo_horas = 36", "prazo_horas = 0", "prazo_horas"),
    ("prazo_horas = 36", "prazo_hora = 36", "prazo_horas"),
    ("descoberta = 7200", "descobrir = 7200", "etapas desconhecidas"),
    ("descoberta = 7200", "descoberta = 99999", "passa do teto total"),
    ("teto_em_andamento_horas = 6", "teto_em_andamento_horas = 4", "maior que o teto total"),
    ('horario_ciclo = "06:47"', 'horario_ciclo = "6h47"', "HH:MM"),
    ("intervalo_saude_horas = 6", "intervalo_saude_horas = 25", "1 a 24"),
    ('pasta = "Motim"', 'pasta = "Motim\\\\Sub"', "nome simples"),
    ("timeout_segundos = 20", "timeout_segundos = 500", "menor que o teto"),
])
def test_valor_errado_e_erro(tmp_path, trocar, para, trecho):
    assert trocar in BASE
    with pytest.raises(ErroConfigAgenda, match=trecho):
        _config(tmp_path, BASE.replace(trocar, para))


def test_secao_desconhecida_e_erro(tmp_path):
    with pytest.raises(ErroConfigAgenda, match="seções desconhecidas"):
        _config(tmp_path, BASE + "\n[extra]\nx = 1\n")


def test_arquivo_ausente_e_erro(tmp_path):
    with pytest.raises(ErroConfigAgenda, match="não encontrada"):
        carregar_config(tmp_path / "nao-existe.toml")


def test_escrita_atomica_em_utf16(tmp_path):
    destino = tmp_path / "tarefa.xml"
    escrever_atomico(destino, "<?xml version=\"1.0\" encoding=\"UTF-16\"?>\n<a>ç</a>\n", encoding="utf-16")
    bruto = destino.read_bytes()
    assert bruto[:2] in (b"\xff\xfe", b"\xfe\xff")
    assert destino.read_text(encoding="utf-16").endswith("<a>ç</a>\n")


def test_fixture_barra_smtp_e_urllib_reais():
    with pytest.raises(AssertionError, match="smtplib real"):
        smtplib.SMTP("localhost", 25)
    with pytest.raises(AssertionError, match="smtplib real"):
        smtplib.SMTP_SSL("localhost", 465)
    with pytest.raises(AssertionError, match="urllib real"):
        urllib.request.urlopen("https://hooks.slack.com/services/x")


def test_reserva_do_verificador_igual_ao_arquivo():
    from motim_crawler.agenda_config import ALERTA_RESERVA, SAUDE_RESERVA

    config = carregar_config()
    assert config.saude == SAUDE_RESERVA and config.alerta == ALERTA_RESERVA
