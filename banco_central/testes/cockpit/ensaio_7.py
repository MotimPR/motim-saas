"""Ensaio e mutantes da cockpit_7 (MOT-523, o "não quero" da inscrição do próprio relacionamento) num Postgres 17
descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit/ensaio_7.py             # os casos e as travas da aplicação
  python -I banco_central/testes/cockpit/ensaio_7.py mutantes    # e cada mutante, que tem de morrer em algum caso
Monta a base do mutantes_2.py até a cockpit_4, põe a cockpit_6 e uma deriva de grant na leitura, e roda o ensaio 3 (os
Relacionamentos, que a cockpit_7 redefine) e o ensaio 7 em cópias desse banco, 4 ao mesmo tempo. Tudo roda dentro do
container em duas chamadas (a base e os bancos), porque cada docker exec custa de 1 a 3 s com a máquina ocupada.
As travas: já aplicada (t1), sem a cockpit_4 (t2) e outro dono (t3).
Os mutantes do corpo da ler_relacionamentos são os do mutantes_3.py, menos os da CTE de bloqueio que ela não tem mais.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import io
import json
import os
import pathlib
import re
import sys
import tarfile
import time

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import mutantes_2 as b  # noqa: E402
import mutantes_3 as m3  # noqa: E402

b.NOME = f"cockpit7-ensaio-{os.getpid()}"
b.ENSAIOS = [("3_relacionamentos.sql", "cockpit_3", 12), ("7_nao_quero_da_inscricao.sql", "cockpit_7", 7)]
SQL = pathlib.Path(os.environ.get("MIGRACAO") or b.achar("cockpit_7_nao_quero_da_inscricao")).read_text(encoding="utf-8")
DERIVA = "grant execute on function cockpit.ler_relacionamentos(date) to public, anon, service_role;\n"
REGIOES = {"bloq": "create function cockpit.relacionamentos_bloqueados()",
           "rel": "create or replace function cockpit.ler_relacionamentos", None: None}

# Os da CTE bloqueadas da cockpit_3: o filtro saiu do corpo na cockpit_4 (os mutantes da pessoas_bloqueadas() estão no
# mutantes_2.py) e virou o relacionamentos_bloqueados() aqui (mutantes abaixo).
DA_CTE = {"sem_opt_out", "sem_excluido_motivo", "sem_bloqueio_historico", "bloqueio_so_descadastro",
          "bloqueio_sem_eliminacao", "bloqueio_qualquer_historico", "sem_filtro_bloqueadas", "sem_nao_quero",
          "nao_quero_excluido_conta", "nao_quero_qualquer_interesse", "nao_quero_so_inscricao_ativa",
          "nao_quero_so_do_relacionamento"}
# Os que mexem em grant, fora do corpo da função
DE_GRANT = {"sem_revoke_funcao", "anon_executa", "service_role_executa", "public_executa", "anon_usage_esquema",
            "grant_nas_tabelas"}
REVOKE = "revoke all on function cockpit.relacionamentos_bloqueados() from public, anon, authenticated, service_role;\n"
PESSOA = "  join cockpit.pessoas_bloqueadas() b on b.pessoa_id = r.pessoa_id\n"
RESPOSTA = "  join banco_central.v_respostas x on x.inscricao_id = r.inscricao_id\n"
NAO = "  where x.excluido_em is null and x.interesse = 'nao'\n"
FILTRO = "      and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)),"
CONTAGEM = "'retomar_{}', (select count(*) from objetos where aba = 'retomar' and faixa = '{}')"
INSC = "  join banco_central.inscricoes i on i.id = r.inscricao_id{}\n"

# (nome, trecho original, trecho mutado, região). O trecho original tem de aparecer exatamente uma vez na região.
MUTANTES = [(n, de, para, None if n in DE_GRANT else "rel") for n, de, para in m3.MUTANTES if n not in DA_CTE] + [
    ("rel_sem_filtro", FILTRO, "      ),", "rel"),
    ("rel_filtro_so_de_pessoa", FILTRO,
     "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = r.pessoa_id)),", "rel"),
    ("rel_filtro_pela_pessoa", FILTRO, FILTRO.replace("= r.id", "= r.pessoa_id"), "rel"),
    ("rel_filtro_not_in_nulo", FILTRO,
     "      and r.pessoa_id not in (select b.pessoa_id from cockpit.pessoas_bloqueadas() b)),", "rel"),
    ("bloq_sem_pessoa", PESSOA, PESSOA.rstrip("\n") + " and false\n", "bloq"),
    ("bloq_sem_inscricao", NAO, "  where false\n", "bloq"),
    ("bloq_nao_quero_excluido_conta", NAO, "  where x.interesse = 'nao'\n", "bloq"),
    ("bloq_qualquer_interesse", NAO, "  where x.excluido_em is null and x.interesse is not null\n", "bloq"),
    ("bloq_qualquer_resposta", NAO, "  where x.excluido_em is null\n", "bloq"),
    ("bloq_so_resposta_humana", NAO, NAO.rstrip("\n") + " and x.tipo = 'humana'\n", "bloq"),
    ("bloq_so_inscricao_ativa", RESPOSTA, RESPOSTA + INSC.format(" and i.excluido_em is null"), "bloq"),
    ("bloq_so_da_propria_pessoa", RESPOSTA, RESPOSTA + INSC.format(" and i.pessoa_id = r.pessoa_id"), "bloq"),
    ("bloq_so_com_pessoa", RESPOSTA, RESPOSTA + INSC.format(" and i.pessoa_id is not null"), "bloq"),
    ("bloq_so_sem_pessoa", RESPOSTA, RESPOSTA + INSC.format(" and i.pessoa_id is null"), "bloq"),
    ("bloq_sem_inscricao_casa", RESPOSTA, RESPOSTA.replace("x.inscricao_id = r.inscricao_id",
                                                           "x.inscricao_id is not distinct from r.inscricao_id"), "bloq"),
    ("bloq_de_qualquer_inscricao", RESPOSTA, "  join banco_central.v_respostas x on true\n", "bloq"),
    # as lacunas que a revisão da #184 achou: a pessoa bloqueada sem inscrição, com a inscrição de outra pessoa ou com o
    # relacionamento concluído, e as contagens que não vêm da lista
    ("bloq_pessoa_so_com_inscricao", PESSOA, PESSOA + "  where r.inscricao_id is not null\n", "bloq"),
    ("bloq_pessoa_so_da_propria_inscricao", PESSOA, PESSOA + "  where not exists (select 1 from banco_central.inscricoes i "
     "where i.id = r.inscricao_id and i.pessoa_id <> r.pessoa_id)\n", "bloq"),
    ("bloq_pessoa_menos_concluido", PESSOA, PESSOA + "  where r.situacao <> 'concluido'\n", "bloq"),
    ("bloq_resposta_menos_concluido", NAO, NAO.rstrip("\n") + " and r.situacao <> 'concluido'\n", "bloq"),
    ("rel_agendados_com_bloqueados", CONTAGEM.format("agendados", "agendado"), "'retomar_agendados', (select count(*) from "
     "banco_central.v_relacionamentos r where r.situacao = 'retomar' and coalesce(r.retomar_em, r.retomar_mes) > v_dia)", "rel"),
    ("rel_sem_data_com_bloqueados", CONTAGEM.format("sem_data", "sem_data"), "'retomar_sem_data', (select count(*) from "
     "banco_central.v_relacionamentos r where r.situacao = 'retomar' and coalesce(r.retomar_em, r.retomar_mes) is null)", "rel"),
    ("bloq_definer", "security invoker", "security definer", "bloq"),
    ("bloq_volatil", "language sql\nstable", "language sql\nvolatile", "bloq"),
    ("bloq_sem_search_path", "security invoker\nset search_path = ''\n", "security invoker\n", "bloq"),
    ("bloq_sem_revoke", REVOKE, "", None),
    *((f"bloq_{p}_executa", REVOKE, REVOKE + f"grant execute on function cockpit.relacionamentos_bloqueados() to {p};\n", None)
      for p in ("anon", "authenticated", "service_role")),
]
EQUIVALENTES = m3.EQUIVALENTES


def mutar(antes, depois, reg):
    i, j = 0, len(SQL)
    if REGIOES[reg]:
        i = SQL.index(REGIOES[reg])
        j = SQL.index("\n$f$;", i) + len("\n$f$;")
    n = SQL[i:j].count(antes)
    return (SQL[:i] + SQL[i:j].replace(antes, depois) + SQL[j:] if n == 1 and antes != depois else None), n


def base():
    """Os bancos ate_3 (sem a cockpit_4) e ate_6 (até a cockpit_6, com a deriva de grant); devolve o erro, ou ''."""
    testes, mig = b.RAIZ / "banco_central/testes", b.MIG
    ate_3 = [testes / "saas_geo/0_auth_minimo_local.sql", mig / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
             mig / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
             mig / "20261216220343_saas_geo_3_leitura_por_funcao.sql", mig / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
             *(AQUI / f"0_{n}_minimo_local.sql" for n in ("banco_central", "fila", "relacionamentos", "lapide", "sem_conexao")),
             testes / "saas_clipping/0_privilegio_padrao_hostil.sql", b.COCKPIT_1, b.COCKPIT_2, b.COCKPIT_3]
    ler = lambda arqs: "\n".join(a.read_text(encoding="utf-8") for a in arqs)  # noqa: E731
    s = b.psql(f"create role outro_dono;\ncreate database ate_3;\n\\connect ate_3\n{ler(ate_3)}\n\\connect postgres\n"
               f"create database ate_6 template ate_3;\n\\connect ate_6\n{ler([b.COCKPIT_4, b.COCKPIT_6])}\n{DERIVA}")
    return s.stderr.strip() if s.returncode else ""


# Cada pasta /w/<nome> tem o modelo e o aplicar.sql; roda num banco próprio e deixa o que saiu em saida.txt
UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=60s'
psql -U postgres -q -c "create database $n template $(cat $d/modelo)" > $d/saida.txt 2>&1
if psql -U postgres -d $n -v ON_ERROR_STOP=1 -q -f $d/aplicar.sql > $d/aplicou.txt 2>&1; then
  echo APLICOU >> $d/saida.txt
  for e in /w/ensaios/*.sql; do psql -U postgres -d $n -v ON_ERROR_STOP=1 -q -f $e >> $d/saida.txt 2>&1; done
else cat $d/aplicou.txt >> $d/saida.txt; fi
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1
"""


def rodar(bancos):
    """{nome: (modelo, sql)} -> {nome: o que saiu}. Uma chamada só, 4 bancos por vez dentro do container."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        arqs = {"um.sh": UM, **{f"ensaios/{a}": (AQUI / a).read_text(encoding="utf-8") for a, _, _ in b.ENSAIOS}}
        for n, (modelo, sql) in bancos.items():
            arqs |= {f"b/{n}/modelo": modelo, f"b/{n}/aplicar.sql": sql}
        for nome, texto in arqs.items():
            info = tarfile.TarInfo(f"w/{nome}")
            info.size, info.mode = len(texto.encode()), 0o755
            t.addfile(info, io.BytesIO(texto.encode()))
    b.subprocess.run(["docker", "exec", "-i", b.NOME, "tar", "-x", "-C", "/"], input=saida.getvalue(), check=True)
    r = b.docker("exec", b.NOME, "sh", "-c", "ls -d /w/b/* | xargs -P 4 -n 1 sh /w/um.sh; "
                 "for d in /w/b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done", checar=False)
    partes = re.split(r"^=====(\w+)\n", r.stdout, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


# O banco caiu, recusou a conexão ou estourou o tempo: não diz nada sobre o mutante, e não pode contar como morte
INFRA = re.compile(r"statement timeout|server closed the connection|connection to server|terminating connection|No space left")


def ler(texto):
    """(erro ao aplicar, resultado dos ensaios ou None, erro do ensaio que abortou)."""
    if "APLICOU\n" not in texto:
        return " ".join(texto.split())[-300:] or "sem saída", None, ""
    todos = {}
    for arq, rotulo, _ in b.ENSAIOS:
        m = re.search(rf"ENSAIO {rotulo}: (\{{.*\}})", texto)
        if not m:
            return "", None, f"{arq}: " + " ".join(texto.split())
        todos.update(json.loads(m.group(1)))
    return "", todos, ""


def main():
    trocas = MUTANTES if sys.argv[1:] == ["mutantes"] else []
    erros = [f"{n}: o trecho aparece {k} vezes na região {reg}" for n, de, para, reg in MUTANTES
             for sql, k in [mutar(de, para, reg)] if sql is None]
    nomes = [m[0] for m in MUTANTES]
    erros += [f"nome repetido: {n}" for n in set(nomes) if nomes.count(n) > 1]
    erros += [f"equivalente sem mutante: {n}" for n in EQUIVALENTES if n not in nomes]
    if erros:
        print("\n".join(erros))
        return 1
    b.docker("run", "-d", "--rm", "--name", b.NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
             "-c", "jit=off", "-c", "fsync=off")
    try:
        for _ in range(60):
            if b.docker("exec", b.NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        falha = base()
        if falha:
            print(f"BASE NÃO SUBIU: {falha}")
            return 1
        papel = "grant usage, create on schema cockpit to outro_dono; set role outro_dono;\n"
        travas = {"t1": (("ate_6", SQL + SQL), "já aplicada"), "t2": (("ate_3", SQL), "aplique antes a cockpit_4"),
                  "t3": (("ate_6", papel + SQL), "aplique como o dono")}
        saida = rodar({"original": ("ate_6", SQL), **{k: v[0] for k, v in travas.items()},
                       **{f"m_{i}": ("ate_6", mutar(*m[1:])[0]) for i, m in enumerate(trocas)}})
        travas = [k for k, (_, msg) in travas.items() if msg in saida[k] and "APLICOU" not in saida[k]]
        falha, r, abortou = ler(saida["original"])
        total = sum(n for _, _, n in b.ENSAIOS)
        original = not falha and r is not None and len(r) == total and all(v == "ok" for v in r.values())
        print(f"cockpit_7: {sum(v == 'ok' for v in (r or {}).values())} de {total} casos ok; travas {len(travas)} de 3"
              + ("" if original else f"; FALHOU {falha} {abortou[:400]} { {k: v for k, v in (r or {}).items() if v != 'ok'} }"))
        vivos, mortos = [], 0
        for (nome, *_), (falha, r, abortou) in zip(trocas, (ler(saida[f"m_{i}"]) for i in range(len(trocas)))):
            if falha or INFRA.search(abortou):
                erros.append(f"{nome}: não aplicou: {falha}" if falha else f"{nome}: o banco falhou: {abortou[:300]}")
                continue
            em = sorted(k for k, v in r.items() if v != "ok") if r is not None else [f"ensaio abortou: {abortou[:160]}"]
            if (nome in EQUIVALENTES) == bool(em):
                (erros if em else vivos).append(f"{nome} (equivalente que morreu em {em})" if em else nome)
            else:
                mortos += bool(em)
            print(f"  {nome}: {'morreu em ' + ', '.join(em) if em else 'VIVO' + (', equivalente' if nome in EQUIVALENTES else '')}")
        if trocas:
            print(f"mutantes: {len(trocas)}; mortos: {mortos}; equivalentes: {len(EQUIVALENTES)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original and len(travas) == 3 and not vivos and not erros else 1
    finally:
        b.docker("rm", "-fv", b.NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
