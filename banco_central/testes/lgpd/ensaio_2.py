"""Ensaio e mutantes da lgpd_2 (MOT-573, a exclusão por LGPD limpa a auditoria do que foi desfeito) num Postgres 17
descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/lgpd/ensaio_2.py             # os casos do 2_auditoria_do_que_foi_desfeito.sql
  python -I banco_central/testes/lgpd/ensaio_2.py mutantes    # e cada mutante, que tem de morrer em algum caso
Monta a cadeia inteira de migrações com o testes/s01/roda.sh, sem a lgpd_2 e sem as saas_clipping_* e as saas_eventos_*
(que a exclusão não usa), e roda o ensaio em cópias desse banco, 4 ao mesmo tempo. Queda do banco e tempo estourado contam como erro, e não
como mutante morto. MIGRACAO=<arquivo> troca a migração ensaiada. CONTAINER=<nome> deixa o banco de pé com a cadeia
montada (a parte lenta) para a rodada seguinte, e o ensaio para se a cadeia mudou; no fim, docker rm -fv <nome>. Sai 0 só
com tudo certo.
Fora da lista, por serem equivalentes:
  - tirar o filtro de tabela do relacionamento_id. Só a relacionamento_interacoes tem essa coluna; o filtro fica para o dia
    em que outra tabela a tiver;
  - tirar o operacao = 'DELETE' dos pais desfeitos. O pai não está mais na tabela, então a última linha dele é um DELETE, e
    a condição do último DELETE já descarta as anteriores.
"""

import hashlib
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
ARQ = os.environ.get("MIGRACAO") or next(iter(sorted(MIG.glob("*_lgpd_2_*.sql"))), MIG / "a_aplicar/lgpd_2_auditoria_do_que_foi_desfeito.sql")
SQL = pathlib.Path(ARQ).read_text(encoding="utf-8")
FIXO = os.environ.get("CONTAINER")
NOME = FIXO or f"lgpd2-ensaio-{os.getpid()}"
FILHAS = "toques respostas reunioes sinal_evidencias sinal_rascunhos relacionamento_interacoes".split()
CASOS = ("a0 aplica normal b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 s1 f1 f2 f3 f4 f5".split() + [f"{c}_{t}" for c in ("vivo", "desfeito") for t in FILHAS]
         + [f"chave_{t}" for t in FILHAS[:3]])
INFRA = re.compile(r"[^\n]*(?:statement timeout|server closed the connection|connection to server|terminating connection|No space left)[^\n]*")

DELETA = "a.tabela = '{}' and a.operacao = 'DELETE'"
FORA = "\n      and not exists (select 1 from {} x where x.id = (a.chave ->> 'id')::bigint)"
ULTIMO = "\n      and not exists (select 1 from auditoria u where u.tabela = a.tabela and u.chave = a.chave and u.operacao = 'DELETE' and u.id > a.id)"
DONO = "a.tabela = '{}' and a.operacao = 'DELETE' and a.antes ->> 'pessoa_id' = any(v_ids::text[])"
CHAVE = "\n           or (a.antes ->> 'pessoa_id' is null and chave_lapide(a.antes ->> 'chave_contato') = any(v_lap))"
PELA_CHAVE = "(a.antes ->> 'pessoa_id' = any(v_ids::text[])" + CHAVE + ")"
SO_A_PESSOA = "((a.antes ->> 'pessoa_id' = any(v_ids::text[]){})" + CHAVE + ")"   # a condição vale só no ramo da pessoa
LADOS = "(a.antes ->> '{0}' = any({1}::text[]) or a.depois ->> '{0}' = any({1}::text[]))"
GRUPOS = [("inscricoes", "inscricao_id", "v_ins", "a.tabela in ('toques', 'respostas', 'reunioes')"),
          ("sinais", "sinal_id", "v_sin", "a.tabela in ('sinal_evidencias', 'sinal_rascunhos')"),
          ("relacionamentos", "relacionamento_id", "v_rel", "a.tabela = 'relacionamento_interacoes'")]
# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    ("controle_negativo_funcao_de_antes", "execute replace(d, c_de, c_para);", "execute d;"),
    ("sem_toques", "in ('toques', 'respostas', 'reunioes')", "in ('respostas', 'reunioes')"),
    ("sem_respostas", "in ('toques', 'respostas', 'reunioes')", "in ('toques', 'reunioes')"),
    ("sem_reunioes", "in ('toques', 'respostas', 'reunioes')", "in ('toques', 'respostas')"),
    ("sem_evidencias", "in ('sinal_evidencias', 'sinal_rascunhos')", "in ('sinal_rascunhos')"),
    ("sem_rascunhos", "in ('sinal_evidencias', 'sinal_rascunhos')", "in ('sinal_evidencias')"),
    ("sem_conversas", GRUPOS[2][3], "false"),
    ("inscricao_so_com_pessoa", CHAVE, ""),
    ("inscricao_sem_pessoa_de_qualquer_um", CHAVE, "\n           or a.antes ->> 'pessoa_id' is null"),
    ("inscricao_so_pela_chave", "(a.antes ->> 'pessoa_id' = any(v_ids::text[])\n           or ", "(false or "),
    ("sem_a_versao_conferida", "if md5(d) <> 'd2c04ef496cd081b71da2a62d7290a72' then", "if false then"),
    ("so_a_ja_aplicada", "if md5(d) <> 'd2c04ef496cd081b71da2a62d7290a72' then", "if position('MOT-573' in d) > 0 then"),
    ("sem_o_dono", "where oid = c_funcao) <> current_user then", "where oid = c_funcao) is null then"),
    ("sem_o_trecho_uma_vez_so", "if (length(d) - length(replace(d, c_de, ''))) <> length(c_de) then", "if false then"),
    ("chave_dela_na_inscricao_de_outra", "(a.antes ->> 'pessoa_id' is null and chave_lapide(", "(chave_lapide("),
    ("chave_com_a_grafia_original", "chave_lapide(a.antes ->> 'chave_contato')", "a.antes ->> 'chave_contato'"),
    ("chave_que_o_banco_nao_atesta", "a.antes ->> 'chave_contato') = any(v_lap)", "a.antes ->> 'chave_contato') = any(v_chaves)"),
    ("chave_sem_o_ultimo_delete", PELA_CHAVE + FORA.format("inscricoes") + ULTIMO, SO_A_PESSOA.format(ULTIMO) + FORA.format("inscricoes")),
    ("chave_mesmo_se_voltou", PELA_CHAVE + FORA.format("inscricoes") + ULTIMO, SO_A_PESSOA.format(FORA.format("inscricoes")) + ULTIMO),
    ("apaga_rascunho_vivo_da_outra", "  delete from auditoria a\n   where (a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]))\n      or (a.tabela in",
     "  delete from sinal_rascunhos where sinal_id <> all(v_sin) and texto like 'marca:%';\n  delete from auditoria a\n   where (a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]))\n      or (a.tabela in"),
]
for tab, col, var, onde in GRUPOS:
    lados = LADOS.format(col, var)
    MUTANTES += [
        (f"{tab}_so_o_antes", lados, f"a.antes ->> '{col}' = any({var}::text[])"),
        (f"{tab}_so_o_depois", lados, f"a.depois ->> '{col}' = any({var}::text[])"),
        (f"{tab}_desfeitos_nao_contam", DELETA.format(tab), "false"),
        (f"{tab}_mesmo_se_voltou", FORA.format(tab), ""),
        (f"{tab}_nao_so_o_ultimo_delete", FORA.format(tab) + ULTIMO, FORA.format(tab)),
    ]
    if tab != "relacionamentos":
        MUTANTES.append((f"{tab}_em_qualquer_tabela", onde + "\n", "true\n"))
    if tab != "inscricoes":
        MUTANTES += [(f"{tab}_sem_os_juntados", DONO.format(tab), DONO.format(tab).replace("any(v_ids::text[])", "vp.id::text")),
                     (f"{tab}_de_qualquer_pessoa", DONO.format(tab), DELETA.format(tab))]
    else:
        MUTANTES.append((f"{tab}_sem_os_juntados", "and (a.antes ->> 'pessoa_id' = any(v_ids::text[])\n", "and (a.antes ->> 'pessoa_id' = vp.id::text\n"))

UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=60s' MIGRACAO_LGPD_2=$d/mig.sql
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
    """A pasta banco_central com LF, sem os casos do S01, sem a lgpd_2 e sem as saas_clipping_* nem as saas_eventos_*, que precisam delas."""
    return {"w/" + rel: lf(f) for f in sorted((RAIZ / "banco_central").rglob("*")) if f.suffix in (".sql", ".sh")
            for rel in [f.relative_to(RAIZ).as_posix()]
            if not re.search(r"testes/s01/[1-9]\d*_|migracoes/.*(saas_clipping_|saas_eventos_|lgpd_2_)", rel)}


def subir():
    marca = hashlib.sha256(tar({k: v for k, v in arvore().items() if "testes/lgpd/" not in k})).hexdigest()
    if FIXO and docker("exec", NOME, "test", "-f", "/pronto", checar=False)[0] == 0:
        if docker("exec", NOME, "cat", "/pronto")[1].strip() != marca:
            raise RuntimeError(f"o {NOME} foi montado com outra cadeia; rode docker rm -fv {NOME} e de novo")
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
    docker("exec", NOME, "sh", "-c", f"echo {marca} > /pronto")


def rodar(bancos):
    """{nome: sql} -> {nome: o que saiu}. 4 bancos por vez dentro do container."""
    arqs = {"e/um.sh": UM.encode(), "e/ensaio.sql": lf(pathlib.Path(__file__).with_name("2_auditoria_do_que_foi_desfeito.sql"))}
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=tar(arqs | {f"b/{n}/mig.sql": s.encode() for n, s in bancos.items()}))
    _, saida = docker("exec", NOME, "sh", "-c", "ls -d /b/* | xargs -P 4 -n 1 bash /e/um.sh; for d in /b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done")
    partes = re.split(r"^=====(\w+)\n", saida, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


def ler(texto):
    """(erro que impede a leitura ou '', os casos que não deram ok)."""
    if INFRA.search(texto):
        return "o banco falhou: " + INFRA.search(texto).group(0)[:300], {}
    m = re.search(r"ENSAIO lgpd_2: (\{.*\})", texto)
    if not m:
        return "o ensaio parou: " + " ".join(texto.split())[-400:], {}
    r = json.loads(m.group(1))
    return "", {c: r.get(c, "NÃO RODOU") if c in CASOS else "FORA DA LISTA CASOS" for c in [*CASOS, *(set(r) - set(CASOS))] if r.get(c) != "ok" or c not in CASOS}


def main():
    if sys.argv[1:] not in ([], ["mutantes"]):
        print(f"argumento desconhecido: {sys.argv[1:]}")
        return 2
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
    print(f"lgpd_2: {0 if falha else len(CASOS) - len(ruins)} de {len(CASOS)} casos ok {falha or ruins or ''}")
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
