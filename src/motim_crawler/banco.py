"""Abertura do banco SQLite e migrações.

- Só ``criar_ou_migrar`` (o comando ``init --apply``) cria o arquivo. Os
  demais abrem com ``mode=rw`` (ou ``mode=ro`` em simulação): um caminho
  errado falha com aviso, em vez de criar um banco vazio calado.
- ``PRAGMA foreign_keys=ON`` em toda conexão, conferido.
- Migrações numeradas em ``migracoes/NNNN_nome.sql``, aplicadas por
  ``PRAGMA user_version``, que é conferido na largada.
"""

from __future__ import annotations

import re
import sqlite3
from dataclasses import dataclass
from importlib import resources
from pathlib import Path

from motim_crawler.lapide import SegredoAusente, hash_chave, segredo_do_ambiente

_NOME_MIGRACAO = re.compile(r"^(\d{4})_[a-z0-9_]+\.sql$")


class ErroBanco(RuntimeError):
    """Falha de abertura ou de versão do banco. A CLI sai com código 3."""


@dataclass(frozen=True)
class Migracao:
    numero: int
    nome: str
    sql: str


def listar_migracoes() -> list[Migracao]:
    """Lê as migrações do pacote e confere a numeração (1, 2, 3, sem buraco)."""
    pasta = resources.files("motim_crawler") / "migracoes"
    migracoes: list[Migracao] = []
    for item in pasta.iterdir():
        if not item.name.endswith(".sql"):
            continue
        casou = _NOME_MIGRACAO.match(item.name)
        if not casou:
            raise ErroBanco(f"nome de migração fora do padrão NNNN_nome.sql: {item.name}")
        migracoes.append(Migracao(int(casou.group(1)), item.name, item.read_text(encoding="utf-8")))
    migracoes.sort(key=lambda m: m.numero)
    numeros = [m.numero for m in migracoes]
    if numeros != list(range(1, len(numeros) + 1)):
        raise ErroBanco(f"numeração de migrações com buraco ou repetição: {numeros}")
    return migracoes


def versao_esperada() -> int:
    return len(listar_migracoes())


def _registrar_funcoes(conn: sqlite3.Connection, segredo: bytes | None) -> None:
    def _lapide(versao: int, tipo: str, valor: str) -> str:
        # Sem segredo, a função falha e o INSERT que a disparou também:
        # falha fechado, nunca deixa passar uma chave com lápide.
        return hash_chave(tipo, valor, segredo, versao)

    conn.create_function("motim_lapide_hash", 3, _lapide, deterministic=True)


def _configurar(conn: sqlite3.Connection, segredo: bytes | None) -> sqlite3.Connection:
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    if conn.execute("PRAGMA foreign_keys").fetchone()[0] != 1:
        raise ErroBanco("não consegui ligar foreign_keys")
    conn.execute("PRAGMA busy_timeout = 5000")
    _registrar_funcoes(conn, segredo)
    return conn


def _uri(caminho: Path, modo: str) -> str:
    return f"{caminho.resolve().as_uri()}?mode={modo}"


def versao_atual(conn: sqlite3.Connection) -> int:
    return int(conn.execute("PRAGMA user_version").fetchone()[0])


def abrir(caminho: Path, *, somente_leitura: bool = False, segredo: bytes | None = None) -> sqlite3.Connection:
    """Abre um banco que JÁ existe e confere a versão do esquema.

    Nunca cria arquivo. Em simulação, abre só para leitura.
    """
    if segredo is None:
        segredo = segredo_do_ambiente()
    modo = "ro" if somente_leitura else "rw"
    if not caminho.exists():
        raise ErroBanco(f"banco não encontrado em {caminho}. Confira o caminho ou rode 'init --apply'.")
    try:
        conn = sqlite3.connect(_uri(caminho, modo), uri=True, isolation_level=None)
    except sqlite3.OperationalError as exc:
        raise ErroBanco(f"não consegui abrir {caminho} ({modo}): {exc}") from exc
    try:
        _configurar(conn, segredo)
        atual, esperada = versao_atual(conn), versao_esperada()
        if atual != esperada:
            raise ErroBanco(
                f"esquema na versão {atual}, o código espera {esperada}. "
                + ("Rode 'init --apply' para migrar." if atual < esperada else "Atualize o código.")
            )
    except Exception:
        conn.close()
        raise
    return conn


def copiar_para_memoria(conn: sqlite3.Connection, *, segredo: bytes | None) -> sqlite3.Connection:
    """Cópia do banco em memória, para a simulação rodar o caminho real sem tocar o arquivo.

    A origem pode estar aberta só para leitura. A cópia nasce com a mesma
    configuração (chaves estrangeiras, função da lápide) e some ao fechar.
    """
    memoria = sqlite3.connect(":memory:", isolation_level=None)
    try:
        conn.backup(memoria)
        _configurar(memoria, segredo)
    except Exception:
        memoria.close()
        raise
    return memoria


def pendentes(conn: sqlite3.Connection | None) -> list[Migracao]:
    atual = versao_atual(conn) if conn is not None else 0
    return [m for m in listar_migracoes() if m.numero > atual]


def criar_ou_migrar(caminho: Path, *, segredo: bytes | None = None) -> tuple[int, int]:
    """Cria o arquivo se faltar e aplica as migrações pendentes. Devolve (antes, depois)."""
    if segredo is None:
        segredo = segredo_do_ambiente()
    caminho.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(_uri(caminho, "rwc"), uri=True, isolation_level=None)
    try:
        _configurar(conn, segredo)
        antes = versao_atual(conn)
        esperada = versao_esperada()
        if antes > esperada:
            raise ErroBanco(f"esquema na versão {antes}, mais nova que o código ({esperada}).")
        for migracao in pendentes(conn):
            aplicar_migracao(conn, migracao)
        return antes, versao_atual(conn)
    finally:
        conn.close()


# Primeira linha da migração que recria uma tabela-pai (ver aplicar_migracao).
MARCA_SEM_CHAVES_ESTRANGEIRAS = "-- motim: foreign_keys=off"


def aplicar_migracao(conn: sqlite3.Connection, migracao: Migracao) -> None:
    """Aplica uma migração e o novo user_version na mesma transação.

    Migração que começa com ``MARCA_SEM_CHAVES_ESTRANGEIRAS`` roda com as
    chaves estrangeiras desligadas, como manda a documentação do SQLite para
    recriar uma tabela que outras referenciam: o PRAGMA só muda fora de
    transação, e com as chaves ligadas o DROP da tabela-pai falha. Antes do
    COMMIT, ``PRAGMA foreign_key_check`` confere que nada ficou órfão; se
    ficou, tudo é desfeito. As chaves voltam ligadas em qualquer desfecho.
    """
    sem_chaves = migracao.sql.lstrip().startswith(MARCA_SEM_CHAVES_ESTRANGEIRAS)
    if not sem_chaves:
        script = f"BEGIN;\n{migracao.sql}\nPRAGMA user_version = {migracao.numero};\nCOMMIT;"
        try:
            conn.executescript(script)
        except sqlite3.Error:
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            raise
        return
    ligadas = conn.execute("PRAGMA foreign_keys").fetchone()[0] == 1
    conn.execute("PRAGMA foreign_keys = OFF")
    try:
        conn.executescript(f"BEGIN;\n{migracao.sql}\nPRAGMA user_version = {migracao.numero};")
        orfas = conn.execute("PRAGMA foreign_key_check").fetchall()
        if orfas:
            raise ErroBanco(f"migração {migracao.nome} deixaria {len(orfas)} referência(s) órfã(s); nada aplicado")
        conn.execute("COMMIT")
    except BaseException:
        if conn.in_transaction:
            conn.execute("ROLLBACK")
        raise
    finally:
        if ligadas:
            conn.execute("PRAGMA foreign_keys = ON")
            if conn.execute("PRAGMA foreign_keys").fetchone()[0] != 1:
                raise ErroBanco("não consegui religar foreign_keys depois da migração")


def contar_por_status(conn: sqlite3.Connection) -> dict[str, int]:
    linhas = conn.execute("SELECT status, count(*) AS n FROM pessoas GROUP BY status").fetchall()
    return {linha["status"]: linha["n"] for linha in linhas}


def gravar_lapide(conn: sqlite3.Connection, tipo: str, valor: str, motivo: str, criada_em: str,
                  segredo: bytes | None) -> None:
    from motim_crawler.lapide import VERSAO_HASH_LAPIDE

    conn.execute(
        "INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, ?, ?, ?)",
        (hash_chave(tipo, valor, segredo), VERSAO_HASH_LAPIDE, motivo, criada_em),
    )


def gravar_lapides_da_pessoa(conn: sqlite3.Connection, pessoa_id: int, motivo: str, criada_em: str,
                             segredo: bytes | None) -> int:
    """Lápide de cada chave da pessoa (identificadores). A que já existe fica como está.

    Devolve quantas lápides novas entraram. Sem segredo, falha (SegredoAusente).
    """
    from motim_crawler.lapide import VERSAO_HASH_LAPIDE

    novas = 0
    for tipo, valor in conn.execute("SELECT tipo, valor FROM identificadores WHERE pessoa_id = ? ORDER BY id",
                                    (pessoa_id,)).fetchall():
        cursor = conn.execute(
            "INSERT OR IGNORE INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, ?, ?, ?)",
            (hash_chave(tipo, valor, segredo), VERSAO_HASH_LAPIDE, motivo, criada_em),
        )
        novas += cursor.rowcount
    return novas


def tem_lapide(conn: sqlite3.Connection, tipo: str, valor: str, segredo: bytes | None) -> bool:
    """Confere a chave contra todas as lápides, cada uma na sua versão de hash."""
    versoes = [r[0] for r in conn.execute("SELECT DISTINCT versao_hash FROM lapides")]
    if not versoes:
        return False
    if not segredo:
        raise SegredoAusente("há lápides no banco e o segredo não está definido")
    for versao in versoes:
        alvo = hash_chave(tipo, valor, segredo, versao)
        if conn.execute("SELECT 1 FROM lapides WHERE chave_hash = ? AND versao_hash = ?", (alvo, versao)).fetchone():
            return True
    return False
