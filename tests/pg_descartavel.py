"""Postgres descartável para os testes do esquema banco_central.

Sobe um servidor local numa pasta temporária, com initdb e pg_ctl, só por
socket Unix (listen_addresses vazio: nenhuma porta TCP aberta), com fsync
desligado, porque o dado é jogado fora no fim. Nada aqui fala com o Supabase.

Os binários vêm de ``MOTIM_PG_BIN`` (pasta com initdb, pg_ctl e postgres), do
PATH ou de ``/usr/lib/postgresql/<versão>/bin``. Sem binário, sem psycopg, no
Windows (sem socket Unix) ou rodando como root sem o usuário ``postgres`` no
sistema, ``motivo_para_pular`` diz por quê e os testes são pulados.

Como root, o servidor roda pelo usuário ``postgres`` do sistema (o Postgres
recusa rodar como root), com ``runuser``.
"""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

# Os papéis que o Supabase já tem e que as migrações citam nos revokes.
PAPEIS_SUPABASE = ("anon", "authenticated", "service_role")

_BINARIOS = ("initdb", "pg_ctl", "postgres")


def pasta_binarios() -> Path | None:
    candidatas: list[str] = []
    if os.environ.get("MOTIM_PG_BIN"):
        candidatas.append(os.environ["MOTIM_PG_BIN"])
    no_path = shutil.which("pg_ctl")
    if no_path:
        candidatas.append(str(Path(no_path).parent))
    candidatas.extend(sorted(glob.glob("/usr/lib/postgresql/*/bin"), reverse=True))
    for pasta in candidatas:
        if all((Path(pasta) / b).exists() for b in _BINARIOS):
            return Path(pasta)
    return None


def _usuario_do_servidor() -> str | None:
    """None: roda como o usuário atual. Como root, o usuário ``postgres``."""
    if os.name != "posix" or os.geteuid() != 0:
        return None
    import pwd  # só existe no Unix

    try:
        pwd.getpwnam("postgres")
    except KeyError:
        return ""
    return "postgres" if shutil.which("runuser") else ""


def motivo_para_pular() -> str | None:
    try:
        import psycopg  # noqa: F401
    except ImportError:
        return "psycopg não instalado (extra [postgres])"
    if os.name != "posix":
        return "o Postgres descartável dos testes usa socket Unix"
    if pasta_binarios() is None:
        return "binários do Postgres (initdb, pg_ctl, postgres) não encontrados; defina MOTIM_PG_BIN"
    if _usuario_do_servidor() == "":
        return "rodando como root sem o usuário postgres (e runuser) para subir o servidor"
    return None


class PostgresDescartavel:
    """Um servidor por sessão de teste; um banco novo por teste que precisar."""

    def __init__(self) -> None:
        self.bin = pasta_binarios()
        assert self.bin is not None
        self.usuario = _usuario_do_servidor()
        # Caminho curto: o socket Unix tem limite de cerca de 100 caracteres.
        self.raiz = Path(tempfile.mkdtemp(prefix="motim-pg-"))
        self.dados = self.raiz / "dados"
        self.socket = self.raiz / "sock"
        self.socket.mkdir()
        self._contador = 0

    def _rodar(self, *args: str) -> None:
        comando = [str(a) for a in args]
        if self.usuario:
            comando = ["runuser", "-u", self.usuario, "--", *comando]
        subprocess.run(comando, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    def subir(self) -> None:
        if self.usuario:
            shutil.chown(self.raiz, user=self.usuario)
            shutil.chown(self.socket, user=self.usuario)
        self._rodar(self.bin / "initdb", "-D", self.dados, "-U", "postgres", "--auth=trust",
                    "--encoding=UTF8", "--locale=C.UTF-8", "--no-sync")
        opcoes = (f"-c listen_addresses='' -c unix_socket_directories='{self.socket}' "
                  "-c fsync=off -c synchronous_commit=off -c full_page_writes=off")
        self._rodar(self.bin / "pg_ctl", "-D", self.dados, "-o", opcoes, "-w", "-t", "60",
                    "-l", self.raiz / "servidor.log", "start")
        with self.conectar("postgres") as conn:
            for papel in PAPEIS_SUPABASE:
                conn.execute(f"CREATE ROLE {papel} NOLOGIN")
        # Privilégio padrão é por banco: gravado no template1, vale em todo
        # banco criado depois.
        with self.conectar("template1") as conn:
            # O pior caso do Supabase: privilégios padrão que dariam tudo aos
            # três papéis em todo objeto novo. As migrações têm de tirar.
            for objeto in ("TABLES", "SEQUENCES", "FUNCTIONS", "TYPES", "SCHEMAS"):
                conn.execute(f"ALTER DEFAULT PRIVILEGES GRANT ALL ON {objeto} TO {', '.join(PAPEIS_SUPABASE)}")

    def parar(self) -> None:
        try:
            self._rodar(self.bin / "pg_ctl", "-D", self.dados, "-m", "immediate", "-w", "stop")
        except subprocess.CalledProcessError:
            pass
        shutil.rmtree(self.raiz, ignore_errors=True)

    def conninfo(self, banco: str) -> str:
        return f"host={self.socket} dbname={banco} user=postgres"

    def conectar(self, banco: str, *, autocommit: bool = True):
        import psycopg

        return psycopg.connect(self.conninfo(banco), autocommit=autocommit)

    def banco_novo(self, modelo: str = "template1") -> str:
        """Cria um banco (vazio, ou cópia do modelo) e devolve o nome."""
        self._contador += 1
        nome = f"teste_{self._contador}"
        with self.conectar("postgres") as conn:
            conn.execute(f'CREATE DATABASE "{nome}" TEMPLATE "{modelo}"')
        return nome
