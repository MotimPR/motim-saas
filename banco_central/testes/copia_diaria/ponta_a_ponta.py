"""A copia-central de ponta a ponta (MOT-580): a function real, com o driver dela, num Postgres 17 descartável (Docker, --rm).

Uso, da raiz do repositório (Docker e Deno 2): python -I banco_central/testes/copia_diaria/ponta_a_ponta.py [index.ts de antes]
Sobe a cadeia inteira de migrações (com as de a_aplicar/) e manda a planilha pelo mesmo pedido do Apps Script, dia a dia. Com
o argumento, roda outra versão da function (numa pasta com o parser.ts e o filas.ts dela), para ver o que ela fazia.
O que isto não prova: o pooler do Supabase e o Apps Script de verdade.
"""

import os
import pathlib
import subprocess
import sys

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
import ensaio_1 as e  # noqa: E402

e.NOME = f"copia-central-ponta-{os.getpid()}"
FUNCAO = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else e.RAIZ / "supabase/functions/copia-central/index.ts").resolve()


def main():
    original = e.docker
    e.docker = lambda *a, **k: original(a[0], "-p", "127.0.0.1::5432", *a[1:], **k) if a[0] == "run" else original(*a, **k)
    try:
        e.subir()
        e.psql("create database copia_ponta template s01_teste_base", "postgres", checar=True)
        porta = original("port", e.NOME, "5432").stdout.split()[0].rsplit(":", 1)[1]
        amb = {**os.environ, "NO_COLOR": "1", "ENSAIO_FUNCAO": FUNCAO.as_uri(), "SUPABASE_DB_URL": f"postgres://postgres@127.0.0.1:{porta}/copia_ponta"}
        return subprocess.run(["deno", "test", "--allow-net=127.0.0.1", "--allow-env", "--allow-read", str(AQUI / "ponta_a_ponta_test.ts")],
                              env=amb, check=False, timeout=180).returncode
    finally:
        original("rm", "-fv", e.NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
