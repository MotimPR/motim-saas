"""Ensaio e mutantes da repositorio_22 (MOT-571, a ordem dos canais de três cadências) num Postgres 17 descartável
(Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/repositorio/ensaio_22.py             # os casos do 22_ordem_dos_canais.sql
  python -I banco_central/testes/repositorio/ensaio_22.py mutantes    # e cada mutante, que tem de morrer em algum caso
Monta a cadeia inteira de migrações com o testes/s01/roda.sh, sem a repositorio_22 e sem as saas_clipping_* e as
saas_eventos_* (que a Fila não usa), e roda o ensaio em cópias desse banco, 4 ao mesmo tempo. Queda do banco e tempo estourado contam como erro, e
não como mutante morto. MIGRACAO=<arquivo> troca a migração ensaiada. CONTAINER=<nome> deixa o banco de pé
com a cadeia montada (a parte lenta) para a rodada seguinte; no fim, docker rm -fv <nome>. Sai 0 só com tudo certo.
Fora da lista: o lock_timeout, que não é medido.
"""

import io
import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import time

RAIZ = pathlib.Path(__file__).resolve().parents[3]
MIG = RAIZ / "banco_central/migracoes"
ARQ = os.environ.get("MIGRACAO") or next(iter(sorted(MIG.glob("*_repositorio_22_*.sql"))), MIG / "a_aplicar/repositorio_22_ordem_dos_canais.sql")
SQL = pathlib.Path(ARQ).read_text(encoding="utf-8")
FIXO = os.environ.get("CONTAINER")
NOME = FIXO or f"repo22-ensaio-{os.getpid()}"
CASOS = "v1 t1 t2 t3 t4 t5 t6 t7 t8 t8b aplica o1 o2 o3 o4 o5 o6 o7 o8".split()
INFRA = re.compile(r"[^\n]*(?:statement timeout|server closed the connection|connection to server|terminating connection|No space left)[^\n]*")

APAS, USP = "'WhatsApp', 'E-mail', 'WhatsApp']),\n      (12", "'LinkedIn', 'LinkedIn', 'E-mail', 'WhatsApp', 'LinkedIn', 'E-mail', 'LinkedIn']"
GRAVA = "set ordem_canais = c.ordem, n_toques = cardinality(c.ordem)"
# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    ("apas_passo_6", APAS, APAS.replace("'E-mail'", "'LinkedIn'")),
    ("apas_sem_o_ultimo", APAS, APAS.replace(", 'WhatsApp'])", "])")),
    ("minas_telefone_no_lugar_errado", "'Telefone', 'LinkedIn',\n", "'LinkedIn', 'Telefone',\n"),
    ("minas_passo_10", "'E-mail', 'Telefone', 'LinkedIn', 'E-mail'", "'E-mail', 'WhatsApp', 'LinkedIn', 'E-mail'"),
    ("minas_um_a_mais", "'LinkedIn', 'E-mail', 'WhatsApp']),\n      (19", "'LinkedIn', 'E-mail', 'WhatsApp', 'WhatsApp']),\n      (19"),
    ("usp_com_o_convite", USP, "'LinkedIn', " + USP),
    ("usp_ordem_da_apas", USP, "'LinkedIn', 'E-mail', 'LinkedIn', 'E-mail', 'WhatsApp', 'E-mail', 'WhatsApp']"),
    ("grafia_do_canal", USP, USP.replace("WhatsApp", "Whatsapp")),
    ("so_a_ordem", GRAVA, "set ordem_canais = c.ordem"),
    ("so_o_total", GRAVA, "set n_toques = cardinality(c.ordem)"),
    ("total_um_a_menos", GRAVA, GRAVA + " - 1"),
    ("total_um_a_mais", GRAVA, GRAVA + " + 1"),
    ("grava_dias", GRAVA, GRAVA + ", dias = '{1,2,3,4,5,6,7}'"),
    ("muda_a_situacao", GRAVA, GRAVA + ", situacao = 'em_pausa'"),
    ("todas_as_cadencias", "x.id = c.id and e.id = x.estrategia_id and e.codigo = c.estrategia", "e.id = x.estrategia_id"),
    ("sem_a_estrategia", " and e.codigo = c.estrategia", ""),
    ("sem_a_principal", " and x.codigo = 'principal'", ""),
    ("aceita_excluida", "x.excluido_em is null and x.ordem", "x.ordem"),
    ("sobrescreve_a_ordem", " and x.ordem_canais is null", ""),
    ("sobrescreve_o_total", " and x.n_toques is null", ""),
    ("sobrescreve_os_dois", " and x.ordem_canais is null and x.n_toques is null", ""),
    ("segue_sem_achar", "    if not found then", "    if false then"),
    ("sem_a_trava_da_copy", "    if exists (select 1 from banco_central.copies", "    if false and exists (select 1 from banco_central.copies"),
    ("trava_conta_copy_excluida", " and cp.excluido_em is null", ""),
    ("trava_de_qualquer_cadencia", "cp.cadencia_id = c.id and ", ""),
    ("trava_um_antes", "cp.toque_n > cardinality", "cp.toque_n >= cardinality"),
    ("trava_um_depois", "cp.toque_n > cardinality(c.ordem)", "cp.toque_n > cardinality(c.ordem) + 1"),
    ("banco_vazio_da_erro", "    return;\n", ""),
    ("sai_sempre", "if not exists (select 1 from banco_central.cadencias where id in (11, 12, 19)) then", "if true then"),
    ("destrava_a_fechada", "  perform set_config('app.origem'", "  perform set_config('app.destravar', 'on', true);\n  perform set_config('app.origem'"),
    ("sem_usuario", "  perform set_config('app.usuario', 'migração repositorio_22 (MOT-571)', true);\n", ""),
    ("sem_origem", "  perform set_config('app.origem', 'repositorio_22: ordem dos canais', true);\n", ""),
]

UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=60s' MIGRACAO_22=$d/mig.sql
psql -U postgres -q -c "create database $n template s01_teste_base" > $d/saida.txt 2>&1 &&
psql -U postgres -d $n -qAt -f /e/ensaio.sql >> $d/saida.txt 2>&1
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1
"""


def docker(*args, entrada=None, checar=True):
    r = subprocess.run(["docker", *args], input=entrada, capture_output=True)
    if checar and r.returncode:
        raise RuntimeError(r.stderr.decode(errors="replace")[-600:])
    return r.returncode, (r.stdout + r.stderr).decode(errors="replace")


def tar(arqs):
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w") as t:
        for nome, dado in arqs.items():
            info = tarfile.TarInfo(nome)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return b.getvalue()


def lf(f):
    return f.read_bytes().replace(b"\r\n", b"\n")


def arvore():
    """A pasta banco_central com LF, sem os casos do S01, sem a repositorio_22 e sem as saas_clipping_* nem as saas_eventos_*, que precisam delas."""
    return {"w/" + rel: lf(f) for f in sorted((RAIZ / "banco_central").rglob("*")) if f.suffix in (".sql", ".sh")
            for rel in [f.relative_to(RAIZ).as_posix()]
            if not re.search(r"testes/s01/[1-9]\d*_|migracoes/.*(saas_clipping_|saas_eventos_|repositorio_22_)", rel)}


def subir():
    if FIXO and docker("exec", NOME, "test", "-f", "/pronto", checar=False)[0] == 0:
        docker("exec", NOME, "rm", "-rf", "/b", "/e")
        return
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "postgres:17", "-c", "jit=off", "-c", "fsync=off")
    for _ in range(120):
        if "init process complete" in docker("logs", NOME)[1] and docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False)[0] == 0:
            break
        time.sleep(1)
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=tar(arvore()))
    rc, saida = docker("exec", "-e", "PSQL=psql -U postgres", "-e", "MANTER=1", NOME, "bash", "/w/banco_central/testes/s01/roda.sh", checar=False)
    if rc:
        raise RuntimeError("a cadeia não subiu: " + saida[-600:])
    docker("exec", NOME, "touch", "/pronto")


def rodar(bancos):
    """{nome: sql} -> {nome: o que saiu}. 4 bancos por vez dentro do container."""
    arqs = {"e/um.sh": UM.encode(), "e/ensaio.sql": lf(pathlib.Path(__file__).with_name("22_ordem_dos_canais.sql"))}
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=tar(arqs | {f"b/{n}/mig.sql": s.encode() for n, s in bancos.items()}))
    _, saida = docker("exec", NOME, "sh", "-c", "ls -d /b/* | xargs -P 4 -n 1 bash /e/um.sh; for d in /b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done")
    partes = re.split(r"^=====(\w+)\n", saida, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


def ler(texto):
    """(erro que impede a leitura ou '', os casos que não deram ok)."""
    if INFRA.search(texto):
        return "o banco falhou: " + INFRA.search(texto).group(0)[:300], {}
    m = re.search(r"ENSAIO repositorio_22: (\{.*\})", texto)
    if not m:
        return "o ensaio parou: " + " ".join(texto.split())[-400:], {}
    r = json.loads(m.group(1))
    return "", {c: r.get(c, "NÃO RODOU") for c in CASOS if r.get(c) != "ok"}


def main():
    trocas = MUTANTES if sys.argv[1:] == ["mutantes"] else []
    erros = [f"{n}: o trecho aparece {SQL.count(a)} vezes" for n, a, d in MUTANTES if SQL.count(a) != 1 or a == d]
    if erros or len({n for n, _, _ in MUTANTES}) != len(MUTANTES):
        print("\n".join(erros) or "nome de mutante repetido")
        return 1
    try:
        subir()
        saida = rodar({"original": SQL, **{f"m_{i}": SQL.replace(a, d) for i, (_, a, d) in enumerate(trocas)}})
    finally:
        if not FIXO:
            docker("rm", "-fv", NOME, checar=False)
    falha, ruins = ler(saida["original"])
    print(f"repositorio_22: {0 if falha else len(CASOS) - len(ruins)} de {len(CASOS)} casos ok {falha or ruins or ''}")
    vivos = []
    for i, (nome, _, _) in enumerate(trocas):
        erro, em = ler(saida[f"m_{i}"])
        (erros if erro else vivos).extend([f"{nome}: {erro}"] if erro else [] if em else [nome])
        print(f"  {nome}: {erro or ('morreu em ' + ', '.join(em) if em else 'VIVO')}")
    if trocas:
        print(f"mutantes: {len(trocas)}; mortos: {len(trocas) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
    return 1 if falha or ruins or vivos or erros else 0


if __name__ == "__main__":
    sys.exit(main())
