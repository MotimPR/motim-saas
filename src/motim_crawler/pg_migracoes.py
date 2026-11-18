"""Aplicador das migrações do Postgres (``migracoes_pg/``) no esquema ``banco_central``.

- Cada arquivo ``NNNN_nome.sql`` pendente roda numa transação própria, junto
  com a linha dele em ``banco_central.versao_esquema`` (número, nome, sha256
  do arquivo e data). Falhou no meio, nada daquele arquivo fica.
- Arquivo já aplicado com sha256 diferente do gravado é recusado: migração
  aplicada não se edita. Também é recusado banco com migração que a pasta não
  tem, ou com nome trocado.
- A 0001 é a linha de base do ``banco_central``, que nasceu à mão em produção.
  Num banco onde o esquema já existe, ``adotar_base=True`` só registra a 0001
  (sem rodar), depois de conferir que as tabelas dela existem; as seguintes
  rodam normalmente. Num banco vazio, a 0001 roda inteira.
- Duas execuções ao mesmo tempo não se atropelam: cada transação pega uma
  trava de transação (``pg_advisory_xact_lock``) e confere de novo se o
  arquivo já entrou.
- O psycopg (extra ``[postgres]``) só é importado por ``conectar``. As outras
  funções recebem uma conexão do psycopg 3 já aberta, e o pacote e a suíte do
  SQLite funcionam sem ele.

Este PR só escreve e testa o esquema localmente: aplicar em produção é um
passo à parte, depois da revisão. O crawler continua gravando no SQLite.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.banco import ErroBanco

ESQUEMA = "banco_central"

# A pasta fica na raiz do repositório, ao lado de src/ (não vai no pacote).
PASTA_PADRAO = Path(__file__).resolve().parents[2] / "migracoes_pg"

VARIAVEL_URL = "MOTIM_PG_URL"

_NOME = re.compile(r"^(\d{4})_[a-z0-9_]+\.sql$")

# Trava de transação das migrações (número fixo, só deste aplicador).
_TRAVA = 7_302_026_0001

# A tabela de versão. A 0002 cria a mesma tabela com "if not exists"; o
# aplicador a cria antes, porque a 0001 vem antes dela e também é registrada.
# Um teste confere que este texto está na 0002.
DDL_VERSAO = """create table if not exists banco_central.versao_esquema (
    numero integer primary key,
    nome text not null,
    sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
    aplicada_em timestamptz not null default now()
);"""

# A tabela nasce trancada como as outras: RLS forçada e nenhum privilégio
# para os papéis da API do Supabase.
_SEGURANCA_VERSAO = (
    "alter table banco_central.versao_esquema enable row level security",
    "alter table banco_central.versao_esquema force row level security",
    "revoke all on banco_central.versao_esquema from public, anon, authenticated, service_role",
)


class ErroMigracaoPg(ErroBanco):
    """Pasta de migrações inválida, migração aplicada editada ou base que não confere."""


@dataclass(frozen=True)
class MigracaoPg:
    numero: int
    nome: str
    caminho: Path
    sql: str
    sha256: str


def listar(pasta: Path | None = None) -> list[MigracaoPg]:
    """As migrações da pasta, em ordem, numeradas de 1 em diante sem buraco."""
    pasta = PASTA_PADRAO if pasta is None else Path(pasta)
    if not pasta.is_dir():
        raise ErroMigracaoPg(f"pasta de migrações do Postgres não encontrada: {pasta}")
    migracoes = []
    for caminho in sorted(pasta.iterdir()):
        if caminho.suffix != ".sql":
            continue
        casou = _NOME.match(caminho.name)
        if not casou:
            raise ErroMigracaoPg(f"nome de migração fora do padrão NNNN_nome.sql: {caminho.name}")
        conteudo = caminho.read_bytes()
        migracoes.append(MigracaoPg(int(casou.group(1)), caminho.stem, caminho, conteudo.decode("utf-8"),
                                    hashlib.sha256(conteudo).hexdigest()))
    numeros = [m.numero for m in migracoes]
    if numeros != list(range(1, len(migracoes) + 1)):
        raise ErroMigracaoPg(f"migrações do Postgres fora de sequência: {numeros}")
    return migracoes


def _existe(conn, nome_qualificado: str) -> bool:
    return conn.execute("select to_regclass(%s) is not null", (nome_qualificado,)).fetchone()[0]


def _esquema_existe(conn) -> bool:
    return conn.execute("select exists (select 1 from pg_namespace where nspname = %s)", (ESQUEMA,)).fetchone()[0]


def aplicadas(conn) -> dict[int, tuple[str, str]]:
    """Número -> (nome, sha256) do que está em versao_esquema; vazio se a tabela não existe."""
    if not _existe(conn, f"{ESQUEMA}.versao_esquema"):
        return {}
    linhas = conn.execute(f"select numero, nome, sha256 from {ESQUEMA}.versao_esquema order by numero").fetchall()
    return {numero: (nome, sha) for numero, nome, sha in linhas}


def conferir(gravadas: dict[int, tuple[str, str]], migracoes: list[MigracaoPg]) -> list[MigracaoPg]:
    """Confere o que já foi aplicado contra a pasta e devolve as pendentes, em ordem."""
    por_numero = {m.numero: m for m in migracoes}
    for numero, (nome, sha) in sorted(gravadas.items()):
        migracao = por_numero.get(numero)
        if migracao is None:
            raise ErroMigracaoPg(f"o banco tem a migração {numero} ({nome}), que a pasta não tem")
        if migracao.nome != nome:
            raise ErroMigracaoPg(f"migração {numero}: o banco tem {nome}, a pasta tem {migracao.nome}")
        if migracao.sha256 != sha:
            raise ErroMigracaoPg(f"migração aplicada foi editada: {migracao.caminho.name} "
                                 f"(sha256 gravado {sha[:12]}, arquivo {migracao.sha256[:12]})")
    pendentes = [m for m in migracoes if m.numero not in gravadas]
    if pendentes and gravadas and pendentes[0].numero < max(gravadas):
        raise ErroMigracaoPg(f"migração {pendentes[0].numero} pendente antes de uma já aplicada")
    return pendentes


def pendentes(conn, pasta: Path | None = None) -> list[MigracaoPg]:
    return conferir(aplicadas(conn), listar(pasta))


def _tabelas_da_base(migracao: MigracaoPg) -> list[str]:
    return re.findall(rf"^create table {ESQUEMA}\.(\w+)", migracao.sql, re.M)


def _registrar(conn, migracao: MigracaoPg) -> None:
    conn.execute(DDL_VERSAO)
    for comando in _SEGURANCA_VERSAO:
        conn.execute(comando)
    conn.execute(f"insert into {ESQUEMA}.versao_esquema (numero, nome, sha256) values (%s, %s, %s)",
                 (migracao.numero, migracao.nome, migracao.sha256))


def _ja_entrou(conn, migracao: MigracaoPg) -> bool:
    """Dentro da trava: outra execução pode ter aplicado o arquivo entre a leitura e a trava."""
    gravada = aplicadas(conn).get(migracao.numero)
    if gravada is None:
        return False
    conferir({migracao.numero: gravada}, [migracao])
    return True


def aplicar_pendentes(conn, pasta: Path | None = None, *, adotar_base: bool = False) -> list[int]:
    """Aplica as migrações pendentes, uma transação por arquivo. Devolve os números aplicados.

    ``adotar_base``: o esquema já existe (produção) e versao_esquema está
    vazia; a 0001 é só registrada, depois de conferir que as tabelas dela
    existem. Sem a opção, esquema existente sem registro é recusado.
    """
    migracoes = listar(pasta)
    feitas: list[int] = []
    for migracao in conferir(aplicadas(conn), migracoes):
        with conn.transaction():
            conn.execute("select pg_advisory_xact_lock(%s)", (_TRAVA,))
            if _ja_entrou(conn, migracao):
                continue
            if migracao.numero == 1 and _esquema_existe(conn):
                if not adotar_base:
                    raise ErroMigracaoPg(f"o esquema {ESQUEMA} já existe sem registro de versão: "
                                         "para adotá-lo como linha de base, use adotar_base")
                faltando = [t for t in _tabelas_da_base(migracao) if not _existe(conn, f"{ESQUEMA}.{t}")]
                if faltando:
                    raise ErroMigracaoPg(f"o esquema existente não confere com a linha de base: faltam {faltando}")
            else:
                conn.execute(migracao.sql)
            _registrar(conn, migracao)
        feitas.append(migracao.numero)
    return feitas


def conectar(url: str):
    """Abre a conexão do psycopg 3 (importado só aqui)."""
    try:
        import psycopg
    except ImportError as exc:  # pragma: no cover - depende do ambiente
        raise ErroMigracaoPg("psycopg não instalado: pip install -e '.[postgres]'") from exc
    return psycopg.connect(url, autocommit=True)


def main(argv: list[str] | None = None) -> int:
    """``listar`` mostra arquivo e sha256; ``aplicar`` simula, e com ``--apply`` aplica."""
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.pg_migracoes",
                                     description="Migrações do Postgres no esquema banco_central.")
    sub = parser.add_subparsers(dest="comando", required=True)
    sub.add_parser("listar", help="arquivos da pasta com o sha256 (sem banco)")
    aplicar = sub.add_parser("aplicar", help=f"lê {VARIAVEL_URL}; sem --apply só mostra o que está pendente")
    aplicar.add_argument("--apply", action="store_true", help="aplica de verdade")
    aplicar.add_argument("--adotar-base", action="store_true",
                         help="o esquema já existe: registra a 0001 sem rodar")
    args = parser.parse_args(argv)
    try:
        if args.comando == "listar":
            for m in listar():
                print(f"{m.numero:04d}  {m.sha256}  {m.caminho.name}")
            return 0
        url = os.environ.get(VARIAVEL_URL)
        if not url:
            print(f"defina {VARIAVEL_URL}", file=sys.stderr)
            return 2
        with conectar(url) as conn:
            if not args.apply:
                for m in pendentes(conn):
                    print(f"pendente: {m.caminho.name}")
                print("simulação: nada foi aplicado (use --apply)")
                return 0
            feitas = aplicar_pendentes(conn, adotar_base=args.adotar_base)
            print(f"aplicadas: {feitas or 'nenhuma'}")
            return 0
    except ErroMigracaoPg as exc:
        print(f"erro: {exc}", file=sys.stderr)
        return 3


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
