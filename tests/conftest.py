"""Fixtures comuns. Sem rede, sem credencial e sem nome real."""

from __future__ import annotations

import io
import os
import re
import smtplib
import socket
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

import pytest

from motim_crawler import banco
from motim_crawler.adaptadores import Consulta, ItemBusca, ResultadoBusca
from motim_crawler.config import CHAVES_AMBIENTE
from motim_crawler.relogio import relogio_fixo

SEGREDO_TESTE = b"segredo-sintetico-so-para-teste"
MOMENTO = datetime(2026, 11, 13, 12, 0, 0, tzinfo=timezone.utc)
AGORA = "2026-11-13T12:00:00Z"

_CHAVE_SUSPEITA = re.compile(r"(_API_KEY|_TOKEN|_SECRET|_SEGREDO)$")


@pytest.fixture(autouse=True)
def sem_credencial_nem_rede(monkeypatch: pytest.MonkeyPatch) -> None:
    """Apaga as chaves do ambiente e bloqueia qualquer conexão de rede."""
    for nome in list(os.environ):
        if nome in CHAVES_AMBIENTE or _CHAVE_SUSPEITA.search(nome) or nome == "MOTIM_DB":
            monkeypatch.delenv(nome, raising=False)

    def _sem_rede(*args, **kwargs):
        raise AssertionError("teste tentou abrir conexão de rede")

    monkeypatch.setattr(socket, "create_connection", _sem_rede)
    monkeypatch.setattr(socket.socket, "connect", _sem_rede)

    # O urllib real (o transporte de produção dos clientes do HubSpot e da Brave) nunca
    # roda em teste: os testes usam transporte falso.
    def _sem_urllib(*args, **kwargs):
        raise AssertionError("teste tentou usar o urllib real")

    monkeypatch.setattr(urllib.request, "urlopen", _sem_urllib)
    monkeypatch.setattr(urllib.request.OpenerDirector, "open", _sem_urllib)

    # O SMTP real (o e-mail de reserva do alerta) também nunca roda em teste.
    def _sem_smtp(*args, **kwargs):
        raise AssertionError("teste tentou usar o smtplib real")

    monkeypatch.setattr(smtplib, "SMTP", _sem_smtp)
    monkeypatch.setattr(smtplib, "SMTP_SSL", _sem_smtp)


# Lacuna da migração 0006, TEMPORÁRIA. A 0006 é do PR da Brave, ainda aberto,
# e este PR trouxe a 0007 (enriquecimento). O banco.py recusa buraco na
# numeração, de propósito, então só os testes preenchem a lacuna com uma 0006
# vazia. Quando a 0006 de verdade entrar na main, a lacuna some, este bloco
# para de agir sozinho e pode ser apagado junto com o marcador aguarda_0006.
NUMERO_LACUNA = 6


def listar_migracoes_com_lacuna() -> list[banco.Migracao]:
    """As migrações do pacote, com uma 0006 vazia se só ela faltar."""
    try:
        return _LISTAR_ORIGINAL()
    except banco.ErroBanco:
        pasta = Path(banco.__file__).parent / "migracoes"
        migracoes = [banco.Migracao(int(p.name[:4]), p.name, p.read_text(encoding="utf-8"))
                     for p in pasta.glob("[0-9][0-9][0-9][0-9]_*.sql")]
        numeros = sorted(m.numero for m in migracoes)
        if numeros != [n for n in range(1, numeros[-1] + 1) if n != NUMERO_LACUNA]:
            raise
        vazia = banco.Migracao(NUMERO_LACUNA, "0006_lacuna_so_nos_testes.sql",
                               "-- lacuna da 0006 (PR da Brave), só nos testes\n")
        return sorted(migracoes + [vazia], key=lambda m: m.numero)


_LISTAR_ORIGINAL = banco.listar_migracoes


@pytest.fixture(autouse=True)
def lacuna_0006(monkeypatch: pytest.MonkeyPatch) -> None:
    from motim_crawler import cli

    monkeypatch.setattr(banco, "listar_migracoes", listar_migracoes_com_lacuna)
    monkeypatch.setattr(cli, "listar_migracoes", listar_migracoes_com_lacuna)


@pytest.fixture
def relogio():
    return relogio_fixo(MOMENTO)


@pytest.fixture
def caminho_banco(tmp_path: Path) -> Path:
    caminho = tmp_path / "dados" / "motim.db"
    banco.criar_ou_migrar(caminho, segredo=SEGREDO_TESTE)
    return caminho


@pytest.fixture
def conn(caminho_banco: Path):
    conexao = banco.abrir(caminho_banco, segredo=SEGREDO_TESTE)
    yield conexao
    conexao.close()


def inserir_pessoa(conn, **campos) -> int:
    base = {"nome": "Pessoa Sintética", "status": "candidato", "criado_em": AGORA, "atualizado_em": AGORA}
    base.update(campos)
    colunas = ", ".join(base)
    marcadores = ", ".join("?" for _ in base)
    cursor = conn.execute(f"INSERT INTO pessoas ({colunas}) VALUES ({marcadores})", tuple(base.values()))
    return int(cursor.lastrowid)


def registrar_sincronizacao(conn, quando: str = AGORA, empresas: int = 50) -> None:
    """Marca uma sincronização de exclusões do HubSpot que deu certo (destrava a fila)."""
    conn.execute(
        "INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, "
        "exclusoes_gravadas, chamadas) VALUES ('hubspot', ?, ?, 0, 0, 1)", (quando, empresas))


def inserir_consulta(conn, fonte: str = "brave_search", texto: str = "consulta sintética", tier: int = 1) -> int:
    cursor = conn.execute(
        "INSERT INTO consultas (fonte, texto, tier, criada_em) VALUES (?, ?, ?, ?)", (fonte, texto, tier, AGORA))
    return int(cursor.lastrowid)


class AdaptadorFalso:
    """Adaptador de teste: conta as chamadas e devolve itens sintéticos."""

    def __init__(self, codigo: str = "brave_search", itens=None, erro: BaseException | None = None) -> None:
        self.codigo = codigo
        self.itens = list(itens or [])
        self.erro = erro
        self.chamadas: list[Consulta] = []

    def buscar(self, consulta: Consulta) -> ResultadoBusca:
        self.chamadas.append(consulta)
        if self.erro is not None:
            raise self.erro
        return ResultadoBusca(itens=list(self.itens), chamadas=1, http_status=200)


def item(slug: str, titulo: str, trecho: str) -> ItemBusca:
    return ItemBusca(titulo=titulo, trecho=trecho, url=f"https://br.linkedin.com/in/{slug}?trk=x")


@pytest.fixture
def saida():
    return io.StringIO()
