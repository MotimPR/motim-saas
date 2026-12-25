"""Mutantes da saas_clipping_6 (MOT-514): cada um tira ou afrouxa uma guarda da migração (um check, a chave única, um
revoke, um grant, a RLS, um filtro da leitura) e tem de morrer no ensaio 6_audiencia_dos_veiculos.sql: alguma chave do
ENSAIO saas_clipping_6 diferente de "ok", ou o ensaio abortando. Mutante que não aplica conta como erro, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_6.py
Diferente do mutantes_4.py, sobe um Postgres 17 descartável só (--rm): monta a base (a saas_geo_1 a saas_geo_4 e a
saas_clipping_1 a saas_clipping_3, como o run_local.sh 6) num banco modelo e roda cada mutante numa cópia dele, dois por
vez. O arquivo original roda junto e tem de dar "ok" nos 10 casos.
Sai 0 só se todos os mutantes morrerem e o original passar.
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
GEO = RAIZ / "banco_central/testes/saas_geo"
ARQ = MIG / "20261224004810_saas_clipping_6_audiencia_dos_veiculos.sql"
ENSAIO = AQUI / "6_audiencia_dos_veiculos.sql"
NOME = f"saas-clipping-mutantes6-{os.getpid()}"
NUMERO = 6
CASOS = {f"c{i}" for i in range(1, 11)}
BASE = [
    GEO / "0_auth_minimo_local.sql",
    MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
    MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
    MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
    MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
    AQUI / "0_privilegio_padrao_hostil.sql",
    MIG / "20261217144216_saas_clipping_1_materias_e_checagens.sql",
    GEO / "5_privilegio_padrao_hostil_service_role.sql",
    MIG / "20261218003953_saas_clipping_2_gravar_por_cliente.sql",
    AQUI / "3_semente_veiculos.sql",
    MIG / "20261218130224_saas_clipping_3_veiculos_sem_caixa.sql",
]
SOLTAS = 10

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # os checks e a chave
    ("fonte_planilha", "'ivc', 'midia_kit')", "'ivc', 'midia_kit', 'planilha')"),
    ("fonte_manual", "'ivc', 'midia_kit')", "'ivc', 'midia_kit', 'manual')"),
    ("sem_lista_de_metricas", "  constraint veiculo_audiencia_metrica check (metrica in ('trafego_de_busca', 'visitantes_unicos', 'visitas', 'circulacao')),\n", ""),
    ("sem_trafego_de_busca", "'trafego_de_busca', 'visitantes_unicos'", "'visitantes_unicos'"),
    ("valor_zero", "check (valor > 0)", "check (valor >= 0)"),
    ("qualquer_dia", "  constraint veiculo_audiencia_dia_1 check (extract(day from mes_referencia) = 1),\n", ""),
    ("mes_futuro", "check (mes_referencia <= (criado_em at time zone 'UTC')::date)", "check (true)"),
    ("sem_mes_corrente", "check (mes_referencia <= (criado_em", "check (mes_referencia + 31 < (criado_em"),
    ("sem_chave_unica", "  constraint veiculo_audiencia_uma_por_mes unique (veiculo_id, metrica, fonte, mes_referencia),\n", ""),
    ("chave_sem_fonte", "unique (veiculo_id, metrica, fonte, mes_referencia)", "unique (veiculo_id, metrica, mes_referencia)"),
    ("chave_sem_metrica", "unique (veiculo_id, metrica, fonte, mes_referencia)", "unique (veiculo_id, fonte, mes_referencia)"),
    ("chave_sem_mes", "unique (veiculo_id, metrica, fonte, mes_referencia)", "unique (veiculo_id, metrica, fonte)"),
    ("sem_piso", "  constraint veiculo_audiencia_piso check (mes_referencia >= date '2000-01-01'),\n", ""),
    ("fk_em_cascata", "references clipping.veiculos (id)", "references clipping.veiculos (id) on delete cascade"),
    ("valor_curto", "  valor          bigint not null,", "  valor          integer not null,"),
    ("sem_fk", "bigint not null references clipping.veiculos (id)", "bigint not null"),
    ("metrica_nula", "  metrica        text not null,", "  metrica        text,"),
    ("fonte_nula", "  fonte          text not null,", "  fonte          text,"),
    ("valor_nulo", "  valor          bigint not null,", "  valor          bigint,"),
    ("mes_nulo", "  mes_referencia date not null,", "  mes_referencia date,"),
    # o acesso
    ("sem_rls", "alter table clipping.veiculo_audiencia enable row level security;\n", ""),
    ("sem_force_rls", "alter table clipping.veiculo_audiencia force row level security;\n", ""),
    ("sem_revoke_tabela", "revoke all on table clipping.veiculo_audiencia from public, anon, authenticated, service_role;\n", ""),
    ("sem_revoke_sequencia", "revoke all on sequence clipping.veiculo_audiencia_id_seq from public, anon, authenticated, service_role;\n", ""),
    ("service_role_atualiza", "grant select on table clipping.veiculo_audiencia to", "grant select, update on table clipping.veiculo_audiencia to"),
    ("service_role_apaga", "grant select on table clipping.veiculo_audiencia to", "grant select, delete on table clipping.veiculo_audiencia to"),
    ("service_role_grava_criado_em", "grant insert (veiculo_id, metrica, mes_referencia, valor, fonte)",
     "grant insert (veiculo_id, metrica, mes_referencia, valor, fonte, criado_em)"),
    ("sem_revoke_funcao", "revoke all on function clipping.listar_audiencias(text) from public, anon, service_role;\n", ""),
    ("funcao_para_service_role", "from public, anon, service_role;\ngrant execute", "from public, anon;\ngrant execute"),
    ("sem_grant_funcao", "grant execute on function clipping.listar_audiencias(text) to authenticated;\n",
     "revoke all on function clipping.listar_audiencias(text) from authenticated;\n"),
    # a leitura
    ("invoker", "stable\nsecurity definer", "stable\nsecurity invoker"),
    ("volatile", "language sql\nstable", "language sql\nvolatile"),
    ("sem_search_path", "set search_path = ''\n", ""),
    ("sem_membro", "where (select saas.e_membro())", "where true"),
    ("todas_as_marcas", "          and m.marca = p_marca\n", ""),
    ("com_excluida", "          and m.excluida_em is null\n", ""),
    ("uma_linha_por_materia",
     "    join clipping.veiculos v on v.id = a.veiculo_id\n",
     "    join clipping.veiculos v on v.id = a.veiculo_id\n    join clipping.materias mm on mm.veiculo_id = v.id\n"),
    ("ordem_trocada", "order by a.mes_referencia desc, a.id desc", "order by a.mes_referencia, a.id"),
    ("ordem_sem_desempate", "order by a.mes_referencia desc, a.id desc", "order by a.mes_referencia desc"),
]
# nome: (original, mutado, por que nenhum ensaio separa)
EQUIVALENTES = {
    "sem_trava_bypassrls": ("  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then",
                            "  if false then", "o ensaio aplica como postgres, superusuário: a trava nunca dispara aqui"),
}


def psql(banco, sql, *args):
    r = subprocess.run(["docker", "exec", "-i", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q", *args],
                       input=sql.encode("utf-8"), capture_output=True)
    return r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")


def exigir(banco, sql, *args):
    rc, saida = psql(banco, sql, *args)
    if rc:
        raise SystemExit("a base não montou: " + saida[-600:])


def ensaiar(item):
    """(nome, aplicou, mortes): mortes vazio = todos os casos ok."""
    i, (nome, sql) = item
    banco = f"m{i}"
    exigir("postgres", f"create database {banco} template base strategy file_copy;")
    rc, saida = psql(banco, sql, "-1")
    if rc:
        return nome, False, [" ".join(saida.split())[-200:]]
    _, saida = psql(banco, ENSAIO.read_text(encoding="utf-8"))
    exigir("postgres", f"drop database {banco};")
    m = re.search(rf"ENSAIO saas_clipping_{NUMERO}: (\{{.*\}})", saida)
    if not m:
        return nome, True, ["ensaio abortou: " + " ".join(saida.split())[-160:]]
    r = json.loads(m.group(1))
    return nome, True, sorted(k for k in CASOS if r.get(k) != "ok")


def main():
    original = ARQ.read_text(encoding="utf-8")
    ensaio, erros, vivos = [("original", original)], [], []
    for nome, antes, depois in MUTANTES + [(n, a, d) for n, (a, d, _) in EQUIVALENTES.items()]:
        if original.count(antes) != 1:
            erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
        else:
            ensaio.append((nome, original.replace(antes, depois)))
    subprocess.run(["docker", "run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
                    "postgres", "-c", "jit=off", "-c", "fsync=off"], check=True, capture_output=True)
    try:
        # a imagem sobe um servidor provisório antes do definitivo, sem TCP: -h 127.0.0.1 só responde no definitivo
        for _ in range(90):
            if subprocess.run(["docker", "exec", NOME, "pg_isready", "-h", "127.0.0.1", "-U", "postgres", "-q"]).returncode == 0:
                break
            time.sleep(1)
        exigir("postgres", "create database base;")
        # a saas_clipping_3 tem lock table e pede uma transação só; as que vêm depois dela (mutantes_7.py) também
        exigir("base", "\n".join(p.read_text(encoding="utf-8") for p in BASE[:SOLTAS]))
        for p in BASE[SOLTAS:]:
            exigir("base", p.read_text(encoding="utf-8"), "-1")
        original_ok = False
        with ThreadPoolExecutor(2) as fila:
            for nome, aplicou, mortes in fila.map(ensaiar, enumerate(ensaio)):
                if nome == "original":
                    original_ok = aplicou and not mortes
                    print(f"original: {f'ok, {len(CASOS)} de {len(CASOS)}' if original_ok else 'FALHOU ' + str(mortes)}", flush=True)
                elif not aplicou:
                    erros.append(f"{nome}: não aplicou: {mortes[0]}")
                elif nome in EQUIVALENTES:
                    print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome][2] if not mortes else 'MORREU em ' + str(mortes)}", flush=True)
                    if mortes:
                        erros.append(f"{nome}: equivalente que morreu")
                else:
                    print(f"{nome}: {'morreu em ' + ', '.join(mortes) if mortes else 'VIVO'}", flush=True)
                    if not mortes:
                        vivos.append(nome)
    finally:
        subprocess.run(["docker", "rm", "-fv", NOME], capture_output=True)
    print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; vivos: {vivos or 0}; erros: {erros or 0}")
    return 0 if original_ok and not vivos and not erros else 1


if __name__ == "__main__":
    sys.exit(main())
