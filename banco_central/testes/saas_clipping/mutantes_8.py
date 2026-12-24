"""Mutantes da saas_clipping_8 (MOT-519): cada um tira ou afrouxa uma guarda e tem de morrer no ensaio 8_tier_em_lote.sql.
O motor é o do mutantes_6.py (um Postgres 17 descartável, um banco clonado por mutante); aqui mudam a migração, o ensaio, a
base (com a 6, a 7, a 4 e a 5 aplicadas, a ordem de produção) e a lista.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_8.py
Sai 0 só se todos os mutantes morrerem e o original passar.
"""
import importlib.util
import os
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("mutantes_6", AQUI / "mutantes_6.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)

motor.BASE = [*motor.BASE, motor.ARQ, *(next(motor.MIG.glob(f"*_saas_clipping_{n}_*.sql")) for n in (7, 4, 5))]
NOME_DA_8 = "saas_clipping_8_tier_em_lote.sql"  # com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/
motor.ARQ = next(motor.MIG.glob(f"*_{NOME_DA_8}"), motor.MIG / "a_aplicar" / NOME_DA_8)
motor.ENSAIO = AQUI / "8_tier_em_lote.sql"
motor.NOME = f"saas-clipping-mutantes8-{os.getpid()}"
motor.NUMERO = 8
motor.CASOS = {f"c{i}" for i in range(1, 7)}

REVOKE = "revoke all on function clipping.listar_tiers(text) from public, anon, authenticated, service_role;\n"
GRANT = "grant execute on function clipping.listar_tiers(text) to authenticated;\n"
motor.MUTANTES = [
    ("sem_revoke", REVOKE, ""),
    ("service_role_executa", "authenticated, service_role;\n", "authenticated;\n"),
    ("anon_executa", "from public, anon, authenticated", "from public, authenticated"),
    ("public_executa", "from public, anon", "from anon"),
    ("sem_grant", GRANT, ""),
    ("grant_para_anon", "(text) to authenticated;", "(text) to authenticated, anon;"),
    ("invoker", "security definer", "security invoker"),
    ("volatile", "language sql\nstable", "language sql\nvolatile"),
    ("sem_search_path", "set search_path = ''\n", ""),
    ("sem_membro", "where (select saas.e_membro())", "where true"),
    ("todas_as_marcas", "     and m.marca = p_marca\n", ""),
    ("com_excluida", "     and m.excluida_em is null\n", ""),
    ("sem_ordem", "   order by m.id;", ";"),
    ("ordem_trocada", "order by m.id", "order by m.id desc"),
    ("sem_o_tier_da_materia", "m.veiculo_id, m.tier) t", "m.veiculo_id, null) t"),
    ("sem_o_cliente", "tier_calculado(m.marca,", "tier_calculado(null,"),
    ("so_com_tier", "     and m.excluida_em is null\n", "     and m.excluida_em is null and t.tier is not null\n"),
    ("so_tipo_materia", "     and m.excluida_em is null\n", "     and m.excluida_em is null and m.tipo_conteudo = 'materia'\n"),
    ("tier_da_tela_antiga", "select m.id, t.tier, t.subtipo_tier2, t.camada\n",
     "select m.id, coalesce(m.tier, (select v.tier_padrao from clipping.veiculos v where v.id = m.veiculo_id)), t.subtipo_tier2, t.camada\n"),
]
motor.MUTANTES += [
    ("so_ultimos_12_meses", "     and m.excluida_em is null\n", "     and m.excluida_em is null and m.publicado_em > date '2025-12-01'\n"),
    ("sem_o_tier_1_da_materia", "m.veiculo_id, m.tier) t", "m.veiculo_id, nullif(m.tier, 1::smallint)) t"),
    ("so_as_da_carga", "     and m.excluida_em is null\n", "     and m.excluida_em is null and m.criado_por is null\n"),
    ("so_a_repetida_fora", "m.excluida_em is null", "m.motivo_exclusao is distinct from 'repetida'"),
    ("ordem_por_data", "order by m.id", "order by m.publicado_em, m.id"),
    ("id_curto", "(materia_id bigint,", "(materia_id integer,"),
]
motor.EQUIVALENTES = {}

if __name__ == "__main__":
    sys.exit(motor.main())
