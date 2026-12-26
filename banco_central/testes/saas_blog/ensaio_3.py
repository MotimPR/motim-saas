"""Ensaio da saas_blog_3 (MOT-584) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/ensaio_3.py
Monta o banco modelo do ensaio_2.py (saas_blog_1 aplicada e o Storage mínimo), aplica a saas_blog_2 e a saas_blog_3, e roda:
  - 3_publicar.sql, numa sessão só (o que cada caso prova está no topo daquele arquivo);
  - v1: os casos do 1_textos_fichas_e_publicacao.sql por cima da saas_blog_3. Todos seguem passando, menos o a2, o a3 e o
    a4, que contam as funções e as tabelas da saas_blog_1. No r4 e no c5, a marca de conferência sai antes (ver CASOS_1);
  - x1: duas execuções pegam o próximo da fila ao mesmo tempo: uma leva, a outra recebe MB072;
  - z1 e z2: aplicar de novo e aplicar sem a saas_blog_2 são recusados.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só se todos os casos derem "ok". Todo dado do ensaio é inventado.
"""

import json
import os
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_1 as e1  # noqa: E402
import ensaio_2 as e2  # noqa: E402

AQUI = pathlib.Path(__file__).resolve().parent
CASOS = "a1 a2 a3 i1 i2 p1 p2 p3 p4 c1 s1 s2 s3 s4 s5 n1 e1 v1 x1 z1 z2".split()
DE_UMA_SESSAO = CASOS[:CASOS.index("v1")]
SQL_2 = e1.ler(e1.achar("saas_blog_2_imagens_e_indice"))
ARQ = pathlib.Path(os.environ.get("MIGRACAO") or e1.achar("saas_blog_3_publicar"))
CASOS_1 = e1.ler(AQUI / "1_textos_fichas_e_publicacao.sql")
# r4 e c5 publicam de novo um texto cancelado no meio. Agora quem tira a marca é o robô, ao acertar o banco com o site, e não
# a publicação seguinte: aqui a marca sai à mão antes de pegar o pedido, e o resto dos dois casos fica igual.
for texto, pega in (("sx", "  x := pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-6')$q$, sx));"),
                    ("ca", "  j := pg_temp.pegar(ca, 'execucao-c5b');")):
    assert CASOS_1.count(pega) == 1, pega
    CASOS_1 = CASOS_1.replace(pega, f"  update blog.textos set conferir_com_o_site = false where id = {texto};\n{pega}")
APOIO = CASOS_1[:CASOS_1.index("do $t$")]
psql = e1.psql


def rodar(sql, n):
    s = psql(sql)
    m = re.search(rf"ENSAIO saas_blog_{n}: (\{{.*\}})", s.stdout + s.stderr)
    v = re.search(r"VERIFICACOES (\d+)", s.stderr)
    return (json.loads(m.group(1)) if m else {}), " ".join(s.stderr.split())[-900:], v and int(v.group(1))


def casos(sql):
    """Aplica as duas migrações num banco novo e devolve o resultado dos casos de uma sessão."""
    a = e2.aplicar(SQL_2 + "\n" + sql)
    if a.returncode:
        return {"aplicar": f"FALHOU: {a.stderr[-600:]}"}, None
    r, erro, n = rodar(APOIO + e1.ler(AQUI / "3_publicar.sql"), 3)
    return r or {"casos": f"FALHOU: {erro}"}, n


def main():
    sql = e1.ler(ARQ)
    e2.subir()
    try:
        e2.modelo_1()
        r, n = casos(sql)
        if "aplicar" not in r:
            velhos, erro, _ = rodar(CASOS_1, 1)
            ruins = {k: x for k, x in velhos.items() if x != "ok" and k not in ("a2", "a3", "a4")}
            r["v1"] = "ok" if len(velhos) > 40 and not ruins else f"FALHOU: {ruins or erro}"
            psql(e1.PREPARO + e1.CHECAR, checar=True)
            pedir()
            pegar = "begin; set local role blog_publicador; select 'LEVOU ' || (blog_publicacao.pegar_proximo('execucao-{}') ->> 'situacao'); select pg_sleep(1) \\g /dev/null\ncommit;"
            s = e1.em_paralelo([pegar.format(1), pegar.format(2)])
            r["x1"] = "ok" if sorted(("LEVOU publicando" in x, "MB072" in x) for x in s) == [(False, True), (True, False)] else f"FALHOU: {[' '.join(x.split())[:200] for x in s]}"
            z = psql(sql, "ensaio", "-1")
            r["z1"] = "ok" if "já aplicada" in z.stderr else f"FALHOU: {z.stderr[-300:]}"
            z = e2.aplicar(sql)
            r["z2"] = "ok" if "aplique antes a saas_blog_2" in z.stderr else f"FALHOU: {z.stderr[-300:]}"
        for c in CASOS + sorted(set(r) - set(CASOS)):
            print(f"{c:8} {r.get(c, 'FALTOU')}")
        print(f"verificações numa sessão: {n}")
        return 0 if all(r.get(c) == "ok" for c in CASOS) else 1
    finally:
        e2.descer()


def pedir():
    """O texto do PREPARO na fila, pedido pela conta um. A leitura das tabelas é do dono; o pedido, da conta."""
    ids = psql("select texto || ' ' || versao from public.ensaio_ids", "ensaio", "-At", checar=True).stdout.split()
    return psql(f"begin;\n{e1.como(e1.U1)}select blog.pedir_publicacao({ids[0]}, {ids[1]}, 'texto');\ncommit;", "ensaio", checar=True)


if __name__ == "__main__":
    sys.exit(main())
