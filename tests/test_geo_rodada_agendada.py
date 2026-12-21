"""A rodada agendada leva o dia da hora MARCADA, e não o da hora em que roda (MOT-445).

O agendador do GitHub atrasou de 13,2 a 21,6 h em 8 das 15 execuções agendadas do S10 (25/11 a 16/12/2026). Com o
cron às 12h17 de Brasília, sem este cálculo, mais da metade das rodadas ganharia a data do dia seguinte, e a de sexta
cairia num sábado.
"""

from __future__ import annotations

import io
from datetime import datetime, timedelta, timezone
from pathlib import Path

import geo_falso as falso
import pytest

from motim_crawler.geo import rodadas
from motim_crawler.geo.__main__ import SAIDA_ARGUMENTO, SAIDA_OK, main
from motim_crawler.relogio import relogio_fixo

AGENDA = "17 15 * * 1-5"  # dias úteis, 15h17 UTC = 12h17 de Brasília (o cron do geo-monitor.yml até 21/12/2026)
UTC = timezone.utc
QUARTA = datetime(2026, 12, 16, 15, 17, tzinfo=UTC)  # a hora marcada de quarta, 16/12/2026
SEXTA = datetime(2026, 12, 18, 15, 17, tzinfo=UTC)


@pytest.mark.parametrize("atraso", [0, 11, 13.2, 21, 21.6, 23.99])
def test_o_atraso_de_ate_24_horas_numa_quarta_fica_na_quarta(atraso):
    assert rodadas.rodada_agendada(QUARTA + timedelta(hours=atraso), AGENDA) == "2026-12-16"


def test_o_atraso_de_21_horas_cai_no_dia_seguinte_pela_hora_em_que_roda():
    # O que o MOT-445 conserta: pela hora em que roda, a de quarta seria gravada como quinta.
    atrasada = QUARTA + timedelta(hours=21)
    assert rodadas.rodada_do_dia(atrasada) == "2026-12-17"
    assert rodadas.rodada_agendada(atrasada, AGENDA) == "2026-12-16"


def test_a_de_sexta_com_15_horas_de_atraso_ja_no_sabado_fica_na_sexta():
    atrasada = SEXTA + timedelta(hours=15)
    assert atrasada.astimezone(rodadas.BRASILIA).strftime("%A %Y-%m-%d") == "Saturday 2026-12-19"
    assert rodadas.rodada_agendada(atrasada, AGENDA) == "2026-12-18"


def test_a_virada_e_na_hora_marcada_seguinte():
    quinta = QUARTA + timedelta(days=1)
    assert rodadas.rodada_agendada(quinta - timedelta(seconds=1), AGENDA) == "2026-12-16"
    assert rodadas.rodada_agendada(quinta, AGENDA) == "2026-12-17"


def test_o_fim_de_semana_nao_tem_hora_marcada():
    segunda_cedo = datetime(2026, 12, 21, 10, 0, tzinfo=UTC)  # antes da hora marcada de segunda
    assert rodadas.rodada_agendada(segunda_cedo, AGENDA) == "2026-12-18"


def test_o_momento_em_outro_fuso_da_o_mesmo_dia():
    atrasada = (QUARTA + timedelta(hours=21)).astimezone(rodadas.BRASILIA)
    assert rodadas.rodada_agendada(atrasada, AGENDA) == "2026-12-16"


def test_o_dia_e_o_de_brasilia_da_hora_marcada_e_o_cron_e_em_utc():
    # 0h10 de Brasília (o horário antigo) é 3h10 UTC do mesmo dia; 1h UTC de segunda ainda é domingo em Brasília.
    assert rodadas.rodada_agendada(datetime(2026, 12, 16, 5, 0, tzinfo=UTC), "10 3 * * 1-5") == "2026-12-16"
    assert rodadas.rodada_agendada(datetime(2026, 12, 21, 1, 30, tzinfo=UTC), "0 1 * * 1") == "2026-12-20"


@pytest.mark.parametrize("dias", ["0", "7", "0,6", "6-7", "*"])
def test_domingo_e_0_e_7_lista_intervalo_e_asterisco(dias):
    domingo = datetime(2026, 12, 20, 16, 0, tzinfo=UTC)
    assert rodadas.rodada_agendada(domingo, f"17 15 * * {dias}") == "2026-12-20"


@pytest.mark.parametrize("agenda", ["", "17 15 * *", "17 15 * * 1-5 2026", "*/5 * * * *", "17 * * * 1-5",
                                    "17 15 1 * 1-5", "17 15 * 12 1-5", "17 15 * * MON-FRI", "60 15 * * 1-5",
                                    "17 24 * * 1-5", "17 15 * * 5-1", "17 15 * * 8", "17 15 * * 1-5/2",
                                    "١٧ 15 * * 1-5", "-1 15 * * 1-5"])
def test_agenda_fora_da_forma_e_recusada(agenda):
    with pytest.raises(rodadas.ErroAgenda):
        rodadas.rodada_agendada(QUARTA, agenda)


def test_momento_sem_fuso_e_recusado():
    with pytest.raises(ValueError):
        rodadas.rodada_agendada(datetime(2026, 12, 16, 15, 17), AGENDA)


@pytest.fixture
def rodar(tmp_path: Path):
    """A CLI em simulação (sem --apply): nenhuma API é chamada, e a saída diz o nome da rodada."""
    falso.escrever_pool(tmp_path / "pools")

    def _rodar(agora: datetime, *argumentos: str):
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main(["rodada", "--pools", str(tmp_path / "pools"), "--dados", str(tmp_path / "dados"),
                       "--motor", "claude", *argumentos], transporte=falso.TransporteGeoFalso(),
                      relogio=relogio_fixo(agora), saida=saida, erro=erro, dormir=lambda _: None)
        return codigo, saida.getvalue(), erro.getvalue()

    return _rodar


def test_cli_a_execucao_agendada_atrasada_leva_o_dia_da_hora_marcada(rodar):
    codigo, saida, _ = rodar(SEXTA + timedelta(hours=15), "--agenda", AGENDA)
    assert codigo == SAIDA_OK and "rodada 2026-12-18 em" in saida and "rodada agendada (17 15 * * 1-5, UTC)" in saida


def test_cli_o_disparo_manual_sem_rodada_segue_a_data_de_hoje(rodar):
    codigo, saida, _ = rodar(SEXTA + timedelta(hours=15))
    assert codigo == SAIDA_OK and "rodada 2026-12-19 em" in saida and "rodada agendada" not in saida


def test_cli_agenda_que_nao_se_entende_fica_vermelha_e_nao_chama_nada(rodar, tmp_path):
    for agenda in ("", "*/5 * * * *"):
        codigo, saida, erro = rodar(QUARTA, "--agenda", agenda)
        assert codigo == SAIDA_ARGUMENTO and "agenda" in erro and "chamadas a fazer" not in saida
    assert not (tmp_path / "dados").exists()


def test_cli_rodada_e_agenda_juntas_sao_recusadas(rodar):
    codigo, saida, erro = rodar(QUARTA, "--rodada", "2026-12-16", "--agenda", AGENDA)
    assert codigo == SAIDA_ARGUMENTO and "não andam juntas" in erro and "chamadas a fazer" not in saida
