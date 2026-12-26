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


@pytest.fixture(autouse=True)
def fora_do_actions(monkeypatch: pytest.MonkeyPatch) -> None:
    """A suíte roda como na máquina de quem desenvolve, também no CI.

    No GitHub Actions a origem do cadastro do GEO é obrigatória (``MOTIM_GEO_CADASTRO``, MOT-538), e o CI roda com
    ``GITHUB_ACTIONS=true``. O teste que confere essa regra liga a variável ele mesmo.
    """
    monkeypatch.delenv("GITHUB_ACTIONS", raising=False)
    monkeypatch.delenv("MOTIM_GEO_CADASTRO", raising=False)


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
    cursor = conn.execute(f"INSERT INTO pessoas ({colunas}) VALUES ({marcadores}) RETURNING id", tuple(base.values()))
    return int(cursor.fetchone()[0])


def despejar(conn) -> str:
    """Todo o conteúdo das tabelas, como texto: para conferir o que nunca pode chegar ao banco."""
    tabelas = [r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")]
    return "\n".join(f"{tabela}: " + " | ".join(str(valor) for valor in linha)
                     for tabela in tabelas for linha in conn.execute(f'SELECT * FROM "{tabela}"'))


def registrar_sincronizacao(conn, quando: str = AGORA, empresas: int = 50) -> None:
    """Marca uma sincronização de exclusões do HubSpot que deu certo (destrava a fila)."""
    conn.execute(
        "INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, "
        "exclusoes_gravadas, chamadas) VALUES ('hubspot', ?, ?, 0, 0, 1)", (quando, empresas))


def inserir_consulta(conn, fonte: str = "brave_search", texto: str = "consulta sintética", tier: int = 1) -> int:
    cursor = conn.execute(
        "INSERT INTO consultas (fonte, texto, tier, criada_em) VALUES (?, ?, ?, ?) RETURNING id",
        (fonte, texto, tier, AGORA))
    return int(cursor.fetchone()[0])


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


@pytest.fixture
def pythonw_existente(tmp_path: Path) -> str:
    """Um pythonw.exe que existe de verdade. No Windows, `agenda instalar` recusa um caminho
    inexistente (cli.py); um caminho inventado só passava no Linux, onde essa conferência não roda."""
    caminho = tmp_path / "venv" / "Scripts" / "pythonw.exe"
    caminho.parent.mkdir(parents=True)
    caminho.write_bytes(b"")
    return str(caminho)


# Postgres descartável (tests/pg_descartavel.py), para os testes do esquema
# banco_central. Pulado sem psycopg ou sem os binários do Postgres.


@pytest.fixture(scope="session")
def pg_servidor():
    import pg_descartavel

    motivo = pg_descartavel.motivo_para_pular()
    if motivo:
        pytest.skip(motivo)
    servidor = pg_descartavel.PostgresDescartavel()
    servidor.subir()
    yield servidor
    servidor.parar()


@pytest.fixture(scope="session")
def pg_modelo(pg_servidor) -> str:
    """Banco-modelo com as migrações de migracoes_pg/ aplicadas pelo aplicador, uma vez por sessão."""
    from motim_crawler import pg_migracoes

    nome = pg_servidor.banco_novo()
    with pg_servidor.conectar(nome) as conexao:
        pg_migracoes.aplicar_pendentes(conexao)
    return nome


@pytest.fixture
def banco_pg(pg_servidor, pg_modelo, monkeypatch: pytest.MonkeyPatch):
    """Conexão (autocommit) com um banco novo, copiado do modelo: migrações aplicadas, sem dado de teste."""
    for nome in list(os.environ):
        if nome.startswith("PG"):
            monkeypatch.delenv(nome, raising=False)
    nome = pg_servidor.banco_novo(modelo=pg_modelo)
    conexao = pg_servidor.conectar(nome)
    yield conexao
    conexao.close()
