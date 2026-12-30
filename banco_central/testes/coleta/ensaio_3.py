"""Ensaio e mutantes da saas_coleta_3 (MOT-533) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/coleta/ensaio_3.py             # os casos, as travas, os casos da parte 2 com a 3 por cima e o outro dono
  python -I banco_central/testes/coleta/ensaio_3.py mutantes    # e cada mutante, que tem de morrer no caso dito
  python -I banco_central/testes/coleta/ensaio_3.py conferir    # só confere que cada troca de mutante acha o trecho (sem Docker)
A cadeia e o apoio são os do ensaio_2.py. Além do 5_casos_leituras.sql: t1 a t3 = as travas da aplicação (já aplicada, sem a parte 2,
sem bypassrls); p2 = os casos de uma sessão da parte 2 com a 3 por cima (menos a2, refeito no l1); dono = os casos com as três
migrações aplicadas por um dono sem superusuário. MIGRACAO_3=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import os
import pathlib
import re
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import ensaio_2 as p2  # noqa: E402

e = p2.e
SQL = pathlib.Path(os.environ.get("MIGRACAO_3") or e.achar("saas_coleta_3_leituras_da_tela")).read_text(encoding="utf-8")
TESTE = (AQUI / "5_casos_leituras.sql").read_text(encoding="utf-8")
UNICOS = ["a0", *re.findall(r"^exception when others then perform teste\.anota\('(\w+)'", TESTE, flags=re.M)]
CASOS = [*UNICOS, "t1", "t2", "t3", "p2", "dono"]


def aplica(sql):
    return f"begin;\n{p2.SQL}\ncommit;\nbegin;\n{sql}\ncommit;"


def unicos(sql, b, casos=TESTE):
    r = p2.ler(p2.novo(b, aplica(sql), p2.APOIO, p2.FILA, casos))
    p2.apagar(b)
    return r


def travas(sql, b):
    dono = f"create role {b}_p; grant create on database {b} to {b}_p; set local role {b}_p;\n"
    s = {"t1": (p2.novo(b, aplica(sql), f"begin;\n{sql}\ncommit;"), "saas_coleta_3: já aplicada"),
         "t2": (p2.novo(b, f"begin;\n{sql}\ncommit;"), "aplique antes a saas_coleta_2"),
         "t3": (p2.novo(b, f"begin;\n{p2.SQL}\ncommit;\nbegin;\n{dono}{sql}\ncommit;"), "saas_coleta_3: aplique com um papel que tenha bypassrls")}
    p2.apagar(b)
    return {k: "ok" if x.returncode != 0 and m in x.stderr else f"FALHOU: {x.stderr[-300:]}" for k, (x, m) in s.items()}


def parte_2(sql, b):
    r = unicos(sql, b, p2.TESTE)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in p2.UNICOS if r.get(k) != "ok"}
    return {"p2": "ok" if set(ruins) == {"a2"} else f"FALHOU: {ruins}"}


def outro_dono(sql, b):
    s = p2.novo(b, e.TROCAR_DONO, f"\\c {b} {e.DONO}\nbegin;\n{p2.SQL_1}\ncommit;\n{aplica(sql)}\n\\c {b} postgres", p2.APOIO, p2.FILA, TESTE, molde="s01_teste_base")
    r = p2.ler(s)
    p2.apagar(b)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in UNICOS if r.get(k) != "ok"}
    return {"dono": f"FALHOU: {ruins}" if ruins else "ok"}


def rodar(sql, b, caso):
    return travas(sql, b) if caso[0] == "t" else unicos(sql, b)


def main():
    from mutantes_3 import M
    modo, *resto = sys.argv[1:] or ["casos"]
    guardado = p2.SQL
    p2.SQL = SQL  # mutar() troca no texto da migração desta parte
    trocas = [(m[0], m[1], p2.mutar(m)) for m in M]
    p2.SQL = guardado
    if modo == "conferir":
        sem = [m[1] for m in M if m[1] not in CASOS]
        print(f"{len(CASOS)} casos; {len(M)} mutantes, todas as trocas acham o trecho uma vez; casos desconhecidos: {sem or 'nenhum'}")
        return 1 if sem or len(set(CASOS)) != len(CASOS) else 0
    e.arvore = p2.p1.arvore
    try:
        e.subir()
        s = e.psql(f"create database base_p1 template s01_teste_base;\n\\c base_p1\nbegin;\n{p2.SQL_1}\ncommit;", "postgres")
        if s.returncode:
            sys.exit("a saas_coleta_1 não aplicou: " + s.stderr[-600:])
        with ThreadPoolExecutor(4) as fila:
            r = {k: v for g in [fila.submit(f, SQL, b) for f, b in ((unicos, "tela_u"), (travas, "tela_t"), (parte_2, "tela_p"), (outro_dono, "tela_d"))]
                 for k, v in g.result().items()}
        for k in [*CASOS, *(k for k in r if k not in CASOS)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_coleta_3: {certos} de {len(CASOS)} casos ok", flush=True)
        if certos != len(CASOS) or set(r) != set(CASOS):
            return 1
        if modo != "mutantes":
            return 0

        def um(x):
            i, (nome, caso, sql) = x
            return nome, caso, {k: v for k, v in rodar(sql, f"mut_{i}", caso).items() if v != "ok"}

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
            elif "-v" in resto:
                print(f"  morreu no {caso}: {nome}: {falhos[caso][:160]}")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        print(f"mutantes da saas_coleta_3: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
