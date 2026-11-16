"""Abertura do banco, migrações e o embrulho de conexão que o resto do código usa.

- O resto do código só fala com ``Conexao``, ``Linha``, ``transacao`` e os
  erros deste módulo (``ErroDados`` e filhos). Nada fora daqui importa
  ``sqlite3``: é o que deixa trocar o banco (o Postgres do plano) mexendo só
  neste arquivo. Um teste de guarda (``test_banco_portavel.py``) confere isso.
- O SQL do código usa o marcador ``?`` e só construções que o Postgres
  também aceita (``RETURNING``, ``ON CONFLICT``, ``->>``, ``CASE``,
  ``NULLS FIRST``/``LAST``). O que é só do SQLite mora aqui.
- Só ``criar_ou_migrar`` (o comando ``init --apply``) cria o arquivo. Os
  demais abrem com ``mode=rw`` (ou ``mode=ro`` em simulação): um caminho
  errado falha com aviso, em vez de criar um banco vazio calado.
- ``PRAGMA foreign_keys=ON`` em toda conexão, conferido.
- Migrações numeradas em ``migracoes/NNNN_nome.sql``, aplicadas por
  ``PRAGMA user_version``, que é conferido na largada.
"""

from __future__ import annotations

import itertools
import re
import sqlite3
from collections.abc import Iterable, Iterator, Mapping, Sequence
from contextlib import contextmanager
from dataclasses import dataclass
from functools import lru_cache
from importlib import resources
from pathlib import Path

from motim_crawler.lapide import SegredoAusente, hash_chave, segredo_do_ambiente

_NOME_MIGRACAO = re.compile(r"^(\d{4})_[a-z0-9_]+\.sql$")

# O SQL do código usa o operador ->> (SQLite 3.38 ou mais novo).
SQLITE_MINIMO = (3, 38, 0)


class ErroBanco(RuntimeError):
    """Falha de abertura ou de versão do banco. A CLI sai com código 3."""


# Erros do banco, sem a classe do driver. O texto da mensagem é o do driver
# (o código procura "lápide" na mensagem do gatilho).


class ErroDados(Exception):
    """Erro devolvido pelo banco ao executar um comando."""


class ErroIntegridade(ErroDados):
    """Restrição violada: CHECK, NOT NULL, UNIQUE, chave estrangeira ou gatilho."""


class ErroOperacional(ErroDados):
    """Banco travado, arquivo ilegível, SQL que o banco recusou."""


def _traduzir_erro(exc: sqlite3.Error) -> ErroDados:
    if isinstance(exc, sqlite3.IntegrityError):
        return ErroIntegridade(str(exc))
    if isinstance(exc, sqlite3.OperationalError):
        return ErroOperacional(str(exc))
    return ErroDados(str(exc))


# Fábrica de linha


@lru_cache(maxsize=256)
def _indices(nomes: tuple[str, ...]) -> tuple[dict[str, int], dict[str, int]]:
    exatos: dict[str, int] = {}
    sem_caixa: dict[str, int] = {}
    for i, nome in enumerate(nomes):
        exatos.setdefault(nome, i)
        sem_caixa.setdefault(nome.lower(), i)
    return exatos, sem_caixa


class Linha:
    """Linha de resultado: ``linha[0]`` e ``linha["coluna"]``, como a ``sqlite3.Row``.

    O nome da coluna vale sem diferença de caixa; com nome repetido, vale a
    primeira coluna. ``tuple(linha)``, ``dict(linha)`` e ``linha.keys()``
    funcionam. A mesma classe serve a qualquer driver.
    """

    __slots__ = ("_valores", "_nomes")

    def __init__(self, valores: Sequence[object], nomes: Sequence[str]) -> None:
        self._valores = tuple(valores)
        self._nomes = tuple(nomes)

    def __getitem__(self, chave: int | slice | str):
        if isinstance(chave, str):
            exatos, sem_caixa = _indices(self._nomes)
            indice = exatos.get(chave)
            if indice is None:
                indice = sem_caixa.get(chave.lower())
            if indice is None:
                raise IndexError(f"coluna inexistente na linha: {chave!r}")
            return self._valores[indice]
        return self._valores[chave]

    def keys(self) -> list[str]:
        return list(self._nomes)

    def __len__(self) -> int:
        return len(self._valores)

    def __iter__(self) -> Iterator[object]:
        return iter(self._valores)

    def __eq__(self, outra: object) -> bool:
        if not isinstance(outra, Linha):
            return NotImplemented
        return self._nomes == outra._nomes and self._valores == outra._valores

    def __hash__(self) -> int:
        return hash((self._nomes, self._valores))

    def __repr__(self) -> str:
        return f"Linha({dict(zip(self._nomes, self._valores))!r})"


def _fabrica_linha(cursor: sqlite3.Cursor, valores: tuple) -> Linha:
    return Linha(valores, tuple(d[0] for d in cursor.description))


# Marcador


def traduzir_marcadores(sql: str) -> str:
    """Troca o marcador ``?`` por ``%s`` e dobra o ``%`` literal, para driver de estilo ``format``.

    É o que o backend do Postgres (psycopg) faz com o SQL do código. O ``?``
    dentro de texto entre aspas simples, de identificador entre aspas duplas
    ou de comentário fica como está; o ``%`` dobra em todo lugar, porque o
    psycopg lê o texto inteiro procurando marcador. O SQLite usa o ``?``
    direto e não passa por aqui.
    """
    saida: list[str] = []
    i, n = 0, len(sql)
    while i < n:
        ch = sql[i]
        if ch in ("'", '"'):
            fim = i + 1
            while fim < n:
                if sql[fim] == ch:
                    if fim + 1 < n and sql[fim + 1] == ch:
                        fim += 2
                        continue
                    break
                fim += 1
            saida.append(sql[i:fim + 1].replace("%", "%%"))
            i = fim + 1
        elif sql.startswith("--", i):
            fim = sql.find("\n", i)
            fim = n if fim < 0 else fim
            saida.append(sql[i:fim].replace("%", "%%"))
            i = fim
        elif sql.startswith("/*", i):
            fim = sql.find("*/", i + 2)
            fim = n if fim < 0 else fim + 2
            saida.append(sql[i:fim].replace("%", "%%"))
            i = fim
        elif ch == "?":
            saida.append("%s")
            i += 1
        elif ch == "%":
            saida.append("%%")
            i += 1
        else:
            saida.append(ch)
            i += 1
    return "".join(saida)


# Conexão


class Cursor:
    """Resultado de um comando: ``fetchone``, ``fetchall``, iteração e ``rowcount``.

    Não tem ``lastrowid``: o id de uma linha nova vem do ``RETURNING id``.
    """

    __slots__ = ("_bruto",)

    def __init__(self, bruto: sqlite3.Cursor) -> None:
        self._bruto = bruto

    @property
    def rowcount(self) -> int:
        return self._bruto.rowcount

    def fetchone(self) -> Linha | None:
        try:
            return self._bruto.fetchone()
        except sqlite3.Error as exc:
            raise _traduzir_erro(exc) from exc

    def fetchall(self) -> list[Linha]:
        try:
            return self._bruto.fetchall()
        except sqlite3.Error as exc:
            raise _traduzir_erro(exc) from exc

    def __iter__(self) -> Iterator[Linha]:
        while True:
            linha = self.fetchone()
            if linha is None:
                return
            yield linha


class Conexao:
    """Conexão com o banco, em modo autocommit: transação só com ``transacao``.

    Os comandos usam o marcador ``?``. Erro do banco sai como ``ErroDados``
    (ou ``ErroIntegridade``, ``ErroOperacional``), nunca como a classe do
    driver.
    """

    def __init__(self, bruta: sqlite3.Connection) -> None:
        self._bruta = bruta
        self._savepoints = itertools.count(1)

    def execute(self, sql: str, parametros: Sequence[object] | Mapping[str, object] = ()) -> Cursor:
        try:
            return Cursor(self._bruta.execute(sql, parametros))
        except sqlite3.Error as exc:
            raise _traduzir_erro(exc) from exc

    def executemany(self, sql: str, sequencia: Iterable[Sequence[object]]) -> Cursor:
        try:
            return Cursor(self._bruta.executemany(sql, sequencia))
        except sqlite3.Error as exc:
            raise _traduzir_erro(exc) from exc

    @property
    def em_transacao(self) -> bool:
        return self._bruta.in_transaction

    def close(self) -> None:
        self._bruta.close()


def _bruta(conn: Conexao | sqlite3.Connection) -> sqlite3.Connection:
    return conn._bruta if isinstance(conn, Conexao) else conn


@contextmanager
def transacao(conn: Conexao, *, imediata: bool = False) -> Iterator[Conexao]:
    """Bloco numa transação: confirma no fim, desfaz em qualquer exceção (Ctrl+C inclusive).

    Dentro de outra transação, vira um savepoint: o bloco de dentro desfaz só
    o que fez. ``imediata`` pega a trava de escrita já na largada (no SQLite,
    ``BEGIN IMMEDIATE``); em banco que trava por linha, é um começo comum.
    """
    if conn.em_transacao:
        nome = f"motim_sp_{next(conn._savepoints)}"
        conn.execute(f"SAVEPOINT {nome}")
        try:
            yield conn
        except BaseException:
            if conn.em_transacao:
                conn.execute(f"ROLLBACK TO SAVEPOINT {nome}")
                conn.execute(f"RELEASE SAVEPOINT {nome}")
            raise
        conn.execute(f"RELEASE SAVEPOINT {nome}")
        return
    conn.execute("BEGIN IMMEDIATE" if imediata else "BEGIN")
    try:
        yield conn
        conn.execute("COMMIT")
    except BaseException:
        if conn.em_transacao:
            conn.execute("ROLLBACK")
        raise


def desfazer_se_aberta(conn: Conexao) -> None:
    """Desfaz a transação que ficou aberta (o que estava no meio volta)."""
    if conn.em_transacao:
        conn.execute("ROLLBACK")


def mesclar_na_rodada(conn: Conexao, rodada_id: int, valores: Mapping[str, str]) -> None:
    """Grava chaves no JSON de ``rodadas.parametros``; a chave que já existe é trocada.

    Cada valor chega já serializado em JSON, do jeito que quem chama escolheu
    (``sort_keys``, ``ensure_ascii``). As outras chaves ficam como estão.
    """
    if not valores:
        return
    caminhos: list[object] = []
    for chave, texto in valores.items():
        if not re.fullmatch(r"[a-z_][a-z0-9_]*", chave):
            raise ValueError(f"chave fora do padrão para os parâmetros da rodada: {chave!r}")
        caminhos += [f"$.{chave}", texto]
    pares = ", ".join("?, json(?)" for _ in valores)
    conn.execute(f"UPDATE rodadas SET parametros = json_set(parametros, {pares}) WHERE id = ?",
                 (*caminhos, rodada_id))


# Migrações (SQLite)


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


def conferir_versao_sqlite(versao: tuple[int, int, int] | None = None) -> None:
    """Recusa SQLite mais velho que ``SQLITE_MINIMO`` (o SQL do código usa ``->>``)."""
    atual = versao if versao is not None else sqlite3.sqlite_version_info
    if tuple(atual) < SQLITE_MINIMO:
        raise ErroBanco(
            f"SQLite {'.'.join(map(str, atual))} é velho demais: o crawler pede "
            f"{'.'.join(map(str, SQLITE_MINIMO))} ou mais novo. Atualize o Python."
        )


def _configurar(bruta: sqlite3.Connection, segredo: bytes | None) -> Conexao:
    bruta.row_factory = _fabrica_linha
    bruta.execute("PRAGMA foreign_keys = ON")
    if bruta.execute("PRAGMA foreign_keys").fetchone()[0] != 1:
        raise ErroBanco("não consegui ligar foreign_keys")
    bruta.execute("PRAGMA busy_timeout = 5000")
    _registrar_funcoes(bruta, segredo)
    return Conexao(bruta)


def _uri(caminho: Path, modo: str) -> str:
    return f"{caminho.resolve().as_uri()}?mode={modo}"


def versao_atual(conn: Conexao | sqlite3.Connection) -> int:
    return int(_bruta(conn).execute("PRAGMA user_version").fetchone()[0])


def abrir(caminho: Path, *, somente_leitura: bool = False, segredo: bytes | None = None) -> Conexao:
    """Abre um banco que JÁ existe e confere a versão do esquema.

    Nunca cria arquivo. Em simulação, abre só para leitura.
    """
    conferir_versao_sqlite()
    if segredo is None:
        segredo = segredo_do_ambiente()
    modo = "ro" if somente_leitura else "rw"
    if not caminho.exists():
        raise ErroBanco(f"banco não encontrado em {caminho}. Confira o caminho ou rode 'init --apply'.")
    try:
        bruta = sqlite3.connect(_uri(caminho, modo), uri=True, isolation_level=None)
    except sqlite3.OperationalError as exc:
        raise ErroBanco(f"não consegui abrir {caminho} ({modo}): {exc}") from exc
    try:
        conn = _configurar(bruta, segredo)
        atual, esperada = versao_atual(conn), versao_esperada()
        if atual != esperada:
            raise ErroBanco(
                f"esquema na versão {atual}, o código espera {esperada}. "
                + ("Rode 'init --apply' para migrar." if atual < esperada else "Atualize o código.")
            )
    except sqlite3.Error as exc:
        bruta.close()
        raise _traduzir_erro(exc) from exc
    except Exception:
        bruta.close()
        raise
    return conn


def abrir_sem_conferir(caminho: Path) -> Conexao:
    """Só leitura e sem conferir a versão: o ``init`` em simulação lê o que falta migrar."""
    return Conexao(sqlite3.connect(_uri(caminho, "ro"), uri=True, isolation_level=None))


def _copiar_para_memoria(conn: Conexao, *, segredo: bytes | None) -> Conexao:
    """Cópia do banco em memória, com a mesma configuração (chaves estrangeiras, função da lápide)."""
    memoria = sqlite3.connect(":memory:", isolation_level=None)
    try:
        _bruta(conn).backup(memoria)
        return _configurar(memoria, segredo)
    except Exception:
        memoria.close()
        raise


@contextmanager
def simulacao(caminho: Path, *, segredo: bytes | None = None) -> Iterator[Conexao]:
    """Conexão para a simulação rodar o caminho real do ``--apply`` sem gravar nada.

    O banco abre só para leitura e é copiado para a memória; a cópia some no
    fim do bloco. Confere a versão do esquema como ``abrir``.
    """
    if segredo is None:
        segredo = segredo_do_ambiente()
    origem = abrir(caminho, somente_leitura=True, segredo=segredo)
    try:
        memoria = _copiar_para_memoria(origem, segredo=segredo)
    finally:
        origem.close()
    try:
        yield memoria
    finally:
        memoria.close()


def pendentes(conn: Conexao | sqlite3.Connection | None) -> list[Migracao]:
    atual = versao_atual(conn) if conn is not None else 0
    return [m for m in listar_migracoes() if m.numero > atual]


def criar_ou_migrar(caminho: Path, *, segredo: bytes | None = None) -> tuple[int, int]:
    """Cria o arquivo se faltar e aplica as migrações pendentes. Devolve (antes, depois)."""
    conferir_versao_sqlite()
    if segredo is None:
        segredo = segredo_do_ambiente()
    caminho.parent.mkdir(parents=True, exist_ok=True)
    bruta = sqlite3.connect(_uri(caminho, "rwc"), uri=True, isolation_level=None)
    try:
        conn = _configurar(bruta, segredo)
        antes = versao_atual(conn)
        esperada = versao_esperada()
        if antes > esperada:
            raise ErroBanco(f"esquema na versão {antes}, mais nova que o código ({esperada}).")
        try:
            for migracao in pendentes(conn):
                aplicar_migracao(conn, migracao)
        except sqlite3.Error as exc:
            raise _traduzir_erro(exc) from exc
        return antes, versao_atual(conn)
    finally:
        bruta.close()


# Primeira linha da migração que recria uma tabela-pai (ver aplicar_migracao).
MARCA_SEM_CHAVES_ESTRANGEIRAS = "-- motim: foreign_keys=off"


def aplicar_migracao(conn: Conexao | sqlite3.Connection, migracao: Migracao) -> None:
    """Aplica uma migração e o novo user_version na mesma transação.

    Migração que começa com ``MARCA_SEM_CHAVES_ESTRANGEIRAS`` roda com as
    chaves estrangeiras desligadas, como manda a documentação do SQLite para
    recriar uma tabela que outras referenciam: o PRAGMA só muda fora de
    transação, e com as chaves ligadas o DROP da tabela-pai falha. Antes do
    COMMIT, ``PRAGMA foreign_key_check`` confere que nada ficou órfão; se
    ficou, tudo é desfeito. As chaves voltam ligadas em qualquer desfecho.
    """
    conn = _bruta(conn)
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


def contar_por_status(conn: Conexao) -> dict[str, int]:
    linhas = conn.execute("SELECT status, count(*) AS n FROM pessoas GROUP BY status").fetchall()
    return {linha["status"]: linha["n"] for linha in linhas}


def gravar_lapide(conn: Conexao, tipo: str, valor: str, motivo: str, criada_em: str,
                  segredo: bytes | None) -> None:
    from motim_crawler.lapide import VERSAO_HASH_LAPIDE

    conn.execute(
        "INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, ?, ?, ?)",
        (hash_chave(tipo, valor, segredo), VERSAO_HASH_LAPIDE, motivo, criada_em),
    )


def gravar_lapides_da_pessoa(conn: Conexao, pessoa_id: int, motivo: str, criada_em: str,
                             segredo: bytes | None) -> int:
    """Lápide de cada chave da pessoa (identificadores). A que já existe fica como está.

    Apaga também o e-mail e o telefone guardados da pessoa (decisão 34).
    Devolve quantas lápides novas entraram. Sem segredo, falha (SegredoAusente).
    """
    from motim_crawler.lapide import VERSAO_HASH_LAPIDE

    novas = 0
    for tipo, valor in conn.execute("SELECT tipo, valor FROM identificadores WHERE pessoa_id = ? ORDER BY id",
                                    (pessoa_id,)).fetchall():
        cursor = conn.execute(
            "INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, ?, ?, ?) "
            "ON CONFLICT (chave_hash) DO NOTHING",
            (hash_chave(tipo, valor, segredo), VERSAO_HASH_LAPIDE, motivo, criada_em),
        )
        novas += cursor.rowcount
    # O gatilho da 0009 já apaga o contato de cada chave que ganhou lápide; a
    # chamada explícita cobre a chave que já tinha lápide antes.
    apagar_contatos_da_pessoa(conn, pessoa_id)
    return novas


def apagar_contatos_da_pessoa(conn: Conexao, pessoa_id: int) -> int:
    """Apaga e-mail e telefone guardados pelas chaves fortes da pessoa (decisão 34).

    Opt-out, eliminação e expurgo passam por aqui ou pela lápide (o gatilho da
    0009 apaga os contatos da chave que ganha lápide). Devolve quantos saíram.
    """
    return conn.execute(
        "DELETE FROM contatos_pessoa WHERE EXISTS (SELECT 1 FROM identificadores i WHERE i.pessoa_id = ? "
        "AND i.tipo = contatos_pessoa.tipo_chave AND i.valor = contatos_pessoa.chave)",
        (pessoa_id,)).rowcount


def tem_lapide(conn: Conexao, tipo: str, valor: str, segredo: bytes | None) -> bool:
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
