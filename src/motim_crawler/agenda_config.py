"""Leitura do ``config/agenda.toml`` (versionado, lido com tomllib).

Toda chave é obrigatória e chave desconhecida é erro: um erro de digitação não
pode virar padrão calado. O caminho vem, nesta ordem, do argumento da CLI, de
``MOTIM_AGENDA_CONFIG`` e do ``config/agenda.toml`` na raiz do repositório.
"""

from __future__ import annotations

import os
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

VARIAVEL_CONFIG = "MOTIM_AGENDA_CONFIG"
# src/motim_crawler/agenda_config.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[2] / "config" / "agenda.toml"

# As etapas do ciclo diário, na ordem em que rodam. Todas estão no vocabulário
# da tabela rodadas, então cada uma ganha a sua linha.
ETAPAS_DO_CICLO: tuple[str, ...] = ("descoberta", "enriquecimento", "repontuar", "gate", "confirmacao")

_HORARIO = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$")
_PASTA = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 _-]*$")


class ErroConfigAgenda(ValueError):
    """Configuração ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class ConfigCiclo:
    teto_total_segundos: int
    teto_etapa_segundos: int
    tetos_por_etapa: dict[str, int]
    espera_trava_segundos: int

    def teto_da_etapa(self, nome: str) -> int:
        return self.tetos_por_etapa.get(nome, self.teto_etapa_segundos)


@dataclass(frozen=True)
class ConfigSaude:
    prazo_horas: int
    teto_em_andamento_horas: int
    teto_segundos: int


@dataclass(frozen=True)
class ConfigAlerta:
    janela_repeticao_horas: int
    timeout_segundos: int


@dataclass(frozen=True)
class ConfigAgendador:
    horario_ciclo: str
    horario_saude: str
    intervalo_saude_horas: int
    pasta: str


@dataclass(frozen=True)
class ConfigAgenda:
    ciclo: ConfigCiclo
    saude: ConfigSaude
    alerta: ConfigAlerta
    agendador: ConfigAgendador


# Valores de reserva do verificador, iguais aos do arquivo versionado. Valem só
# quando o arquivo não carrega: o verificador ainda alerta, e avisa do arquivo.
SAUDE_RESERVA = ConfigSaude(prazo_horas=36, teto_em_andamento_horas=6, teto_segundos=120)
ALERTA_RESERVA = ConfigAlerta(janela_repeticao_horas=12, timeout_segundos=20)


def caminho_config(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_CONFIG, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def _secao(dados: dict[str, Any], nome: str, chaves: set[str]) -> dict[str, Any]:
    secao = dados.get(nome)
    if not isinstance(secao, dict):
        raise ErroConfigAgenda(f"falta a seção [{nome}]")
    faltam = chaves - set(secao)
    sobram = set(secao) - chaves
    if faltam:
        raise ErroConfigAgenda(f"[{nome}] sem as chaves: {', '.join(sorted(faltam))}")
    if sobram:
        raise ErroConfigAgenda(f"[{nome}] com chaves desconhecidas: {', '.join(sorted(sobram))}")
    return secao


def _inteiro_positivo(valor: Any, nome: str) -> int:
    if not isinstance(valor, int) or isinstance(valor, bool) or valor <= 0:
        raise ErroConfigAgenda(f"{nome} precisa ser um inteiro positivo")
    return valor


def _horario(valor: Any, nome: str) -> str:
    if not isinstance(valor, str) or not _HORARIO.match(valor):
        raise ErroConfigAgenda(f"{nome} precisa ser um horário HH:MM")
    return valor


def carregar_config(caminho: Path | str | None = None) -> ConfigAgenda:
    destino = caminho_config(str(caminho) if caminho else None)
    try:
        dados = tomllib.loads(destino.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroConfigAgenda(f"configuração da agenda não encontrada em {destino}") from None
    except tomllib.TOMLDecodeError as exc:
        raise ErroConfigAgenda(f"configuração da agenda ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"ciclo", "saude", "alerta", "agendador"}
    if sobram:
        raise ErroConfigAgenda(f"seções desconhecidas: {', '.join(sorted(sobram))}")

    c = _secao(dados, "ciclo", {"teto_total_segundos", "teto_etapa_segundos", "tetos_por_etapa",
                                 "espera_trava_segundos"})
    total = _inteiro_positivo(c["teto_total_segundos"], "teto_total_segundos")
    padrao = _inteiro_positivo(c["teto_etapa_segundos"], "teto_etapa_segundos")
    if not isinstance(c["tetos_por_etapa"], dict):
        raise ErroConfigAgenda("tetos_por_etapa precisa ser uma tabela")
    desconhecidas = set(c["tetos_por_etapa"]) - set(ETAPAS_DO_CICLO)
    if desconhecidas:
        raise ErroConfigAgenda(f"tetos_por_etapa com etapas desconhecidas: {', '.join(sorted(desconhecidas))}")
    tetos = {nome: _inteiro_positivo(v, f"tetos_por_etapa.{nome}") for nome, v in c["tetos_por_etapa"].items()}
    for nome, teto in [("teto_etapa_segundos", padrao), *((f"tetos_por_etapa.{n}", t) for n, t in tetos.items())]:
        if teto > total:
            raise ErroConfigAgenda(f"{nome} ({teto}) passa do teto total do ciclo ({total})")
    ciclo = ConfigCiclo(total, padrao, tetos, _inteiro_positivo(c["espera_trava_segundos"], "espera_trava_segundos"))

    s = _secao(dados, "saude", {"prazo_horas", "teto_em_andamento_horas", "teto_segundos"})
    saude = ConfigSaude(
        prazo_horas=_inteiro_positivo(s["prazo_horas"], "prazo_horas"),
        teto_em_andamento_horas=_inteiro_positivo(s["teto_em_andamento_horas"], "teto_em_andamento_horas"),
        teto_segundos=_inteiro_positivo(s["teto_segundos"], "teto_segundos"),
    )
    # Um ciclo saudável no fim do teto não pode parecer parado.
    if saude.teto_em_andamento_horas * 3600 <= ciclo.teto_total_segundos:
        raise ErroConfigAgenda("teto_em_andamento_horas precisa ser maior que o teto total do ciclo")

    a = _secao(dados, "alerta", {"janela_repeticao_horas", "timeout_segundos"})
    alerta = ConfigAlerta(
        janela_repeticao_horas=_inteiro_positivo(a["janela_repeticao_horas"], "janela_repeticao_horas"),
        timeout_segundos=_inteiro_positivo(a["timeout_segundos"], "timeout_segundos"),
    )
    if alerta.timeout_segundos >= saude.teto_segundos:
        raise ErroConfigAgenda("timeout_segundos do alerta precisa ser menor que o teto do verificador")

    g = _secao(dados, "agendador", {"horario_ciclo", "horario_saude", "intervalo_saude_horas", "pasta"})
    intervalo = _inteiro_positivo(g["intervalo_saude_horas"], "intervalo_saude_horas")
    if intervalo > 24:
        raise ErroConfigAgenda("intervalo_saude_horas vai de 1 a 24")
    if not isinstance(g["pasta"], str) or not _PASTA.match(g["pasta"]):
        raise ErroConfigAgenda("pasta precisa ser um nome simples (letras, números, espaço, _ e -)")
    agendador = ConfigAgendador(
        horario_ciclo=_horario(g["horario_ciclo"], "horario_ciclo"),
        horario_saude=_horario(g["horario_saude"], "horario_saude"),
        intervalo_saude_horas=intervalo,
        pasta=g["pasta"],
    )
    return ConfigAgenda(ciclo, saude, alerta, agendador)
