"""Mutantes da cockpit_1 (MOT-455): cada um tira ou afrouxa uma guarda da migração (grant, a conferência de membro, o
security definer, uma regra de contagem das skills ou a lista do que sai no JSON) e tem de morrer no ensaio 1 (alguma
chave do ENSAIO cockpit_1 diferente de "ok", ou o ensaio abortar). Mutante que não aplica (erro de SQL) conta como erro
do mutante, não como morto.
Uso, da raiz do repositório: python -I banco_central/testes/cockpit/mutantes_1.py
Sobe um Postgres 17 descartável (Docker, --rm), aplica uma vez o auth mínimo, a saas_geo_1 a 4, o banco_central mínimo
e o privilégio padrão hostil (como o run_local.sh), e, para cada mutante, apaga o esquema cockpit, tira de novo todo
grant do banco_central, aplica o arquivo da cockpit_1 mutado e roda o ensaio. No fim aplica o arquivo original e confere
que o ensaio volta a dar tudo "ok". Sai 0 só se todos os mutantes morrerem e o original passar.
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
ARQ = MIG / "20261217214704_cockpit_1_painel_e_atividades.sql"
NOME = f"cockpit-mutantes-{os.getpid()}"
CASOS = 9

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # esquema e grants
    ("sem_revoke_esquema", "revoke all on schema cockpit from public, anon, authenticated;\n", ""),
    ("anon_usage", "grant usage on schema cockpit to authenticated;",
     "grant usage on schema cockpit to authenticated, anon;"),
    ("authenticated_create", "grant usage on schema cockpit to authenticated;",
     "grant usage, create on schema cockpit to authenticated;"),
    ("sem_revoke_funcao",
     "revoke all on function cockpit.ler_painel_do_dia(date) from public, anon, authenticated, service_role;\n", ""),
    ("anon_executa", "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated, anon;"),
    ("service_role_executa", "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated, service_role;"),
    ("grant_nas_visoes", "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_painel_do_dia(date) to authenticated;\n"
     "grant usage on schema banco_central to authenticated;\n"
     "grant select on table banco_central.v_toques to authenticated;"),
    # a função
    ("funcao_sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("funcao_invoker", "stable\nsecurity definer\nset search_path = ''\nas $f$",
     "stable\nsecurity invoker\nset search_path = ''\nas $f$"),
    ("funcao_sem_search_path", "security definer\nset search_path = ''\nas $f$", "security definer\nas $f$"),
    ("funcao_volatil", "language plpgsql\nstable", "language plpgsql\nvolatile"),
    ("dia_padrao_hoje", "(now() at time zone 'America/Sao_Paulo')::date - 1);",
     "(now() at time zone 'America/Sao_Paulo')::date);"),
    # regras das skills
    ("toque_dia_em_utc", "select t.id, i.cadencia_id, (t.enviado_em at time zone 'America/Sao_Paulo')::date d",
     "select t.id, i.cadencia_id, (t.enviado_em at time zone 'UTC')::date d"),
    ("canal_dia_em_utc", "           (t.enviado_em at time zone 'America/Sao_Paulo')::date d",
     "           (t.enviado_em at time zone 'UTC')::date d"),
    ("toque_qualquer_envio", "    where t.envio = 'enviado'),\n  rr as", "    where true),\n  rr as"),
    ("canal_qualquer_envio", "    join escopo e on e.cadencia_id = i.cadencia_id\n    where t.envio = 'enviado'),",
     "    join escopo e on e.cadencia_id = i.cadencia_id\n    where true),"),
    ("resposta_qualquer_tipo", "    where r.tipo = 'humana'),", "    where true),"),
    ("funil_pela_estrategia",
     "where r.estrategia_id in (select estrategia_id from escopo where situacao in ('em_andamento', 'em_pausa'))",
     "where r.situacao in ('em_andamento', 'em_pausa')"),
    ("funil_sem_filtro",
     "where r.estrategia_id in (select estrategia_id from escopo where situacao in ('em_andamento', 'em_pausa'))",
     "where true"),
    ("sem_canal_vira_outro", "coalesce(t.canal, 'sem canal') canal", "coalesce(t.canal, 'outros') canal"),
    ("realizadas_desde_sempre", "between p.mes_ini and p.dia", "<= p.dia"),
    ("realizadas_sem_data_some", "where re.situacao = 'realizada' and re.data_reuniao is null",
     "where re.situacao = 'realizada' and re.data_reuniao is null and false"),
    ("serie_de_6_dias", "generate_series(0, 6)", "generate_series(1, 6)"),
    # linha sem dado não vira zero
    ("meta_diaria_zero", "'meta_diaria_por_canal', 'sem meta definida'", "'meta_diaria_por_canal', 0"),
    ("ligacao_zero", "'ligacao', 'falta: HubSpot',", "'ligacao', 0,"),
    ("realizada_oficial_zero", "'realizada_oficial', 'falta: HubSpot') j)", "'realizada_oficial', 0) j)"),
    # dado de pessoa saindo no JSON
    ("vaza_nome_da_estrategia", "'estrategia', r.codigo, 'situacao_estrategia'",
     "'estrategia', r.nome, 'situacao_estrategia'"),
    ("vaza_quem_envia", "    select c.id, e.codigo estrategia, c.situacao\n",
     "    select c.id, c.quem_envia estrategia, c.situacao\n"),
    ("vaza_responsavel", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot',\n      'responsaveis', (select jsonb_agg(re.responsavel) "
     "from banco_central.v_reunioes re)) j)"),
    ("vaza_avisos_da_copia", "'ultima_copia_divergencias', (select u.divergencias from",
     "'ultima_copia_divergencias', (select u.avisos from"),
    ("vaza_pessoa_id", "select coalesce(t.canal, 'sem canal') canal, i.cadencia_id,",
     "select coalesce(t.canal, 'sem canal') || i.pessoa_id canal, i.cadencia_id,"),
    # vazamentos condicionados a um valor de check (achado 3 da revisão da #116). Sem linha daquele valor, o coalesce
    # deixa o JSON idêntico e o k5 passa; só o k6, com a sentinela na linha do valor, mata.
    ("vaza_resumo_registro_time", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(r.resumo, ',') "
     "from banco_central.v_respostas r where r.tipo = 'registro_time'), '')) j)"),
    ("vaza_resumo_falha_entrega", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(r.resumo, ',') "
     "from banco_central.v_respostas r where r.tipo = 'falha_entrega'), '')) j)"),
    ("vaza_texto_toque_suspenso", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(t.texto, ',') "
     "from banco_central.v_toques t where t.envio = 'suspenso'), '')) j)"),
    ("vaza_texto_toque_nao_enviado", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(t.texto, ',') "
     "from banco_central.v_toques t where t.envio = 'nao_enviado'), '')) j)"),
    ("vaza_responsavel_cancelada", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(re.responsavel, ',') "
     "from banco_central.v_reunioes re where re.situacao in ('cancelada', 'nao_compareceu')), '')) j)"),
    ("vaza_nome_estrategia_planejada", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(e.nome, ',') "
     "from banco_central.v_estrategias e where e.situacao = 'planejada'), '')) j)"),
    ("vaza_nome_cadencia_planejada", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(c.nome, ',') "
     "from banco_central.v_cadencias c where c.situacao = 'planejada'), '')) j)"),
    ("vaza_nome_resumo_em_pausa", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(r.nome, ',') "
     "from banco_central.v_resumo_estrategia r where r.situacao = 'em_pausa'), '')) j)"),
    ("vaza_resumo_interessado", "'realizada_oficial', 'falta: HubSpot') j)",
     "'realizada_oficial', 'falta: HubSpot' || coalesce((select string_agg(r.resumo, ',') "
     "from banco_central.v_respostas r where r.interesse = 'interessado'), '')) j)"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {}

LIMPA = """
drop schema if exists cockpit cascade;
revoke all on schema banco_central from public, anon, authenticated;
revoke all on all tables in schema banco_central from public, anon, authenticated;
"""


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-q", entrada=sql, checar=False)


ultimo_erro = [""]


def ensaio():
    saida = psql((AQUI / "1_painel_do_dia.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO cockpit_1: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    s = psql(LIMPA)
    if s.returncode != 0:
        return s
    return psql(sql)


def main():
    original = ARQ.read_text(encoding="utf-8")
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        base = [RAIZ / "banco_central/testes/saas_geo/0_auth_minimo_local.sql",
                MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
                MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
                AQUI / "0_banco_central_minimo_local.sql",
                RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"]
        for arq in base:
            s = psql(arq.read_text(encoding="utf-8"))
            if s.returncode != 0:
                print(f"BASE NÃO SUBIU: {arq.name}: {s.stderr.strip()}")
                return 1
        vivos, erros = [], []
        for nome, antes, depois in MUTANTES:
            if original.count(antes) != 1:
                erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
                continue
            s = aplicar(original.replace(antes, depois))
            if s.returncode != 0:
                erros.append(f"{nome}: não aplicou: {s.stderr.strip()[:200]}")
                continue
            r = ensaio()
            if r is None:
                # O ensaio abortou com erro: a regra mutada foi pega.
                print(f"{nome}: morreu, o ensaio abortou: {ultimo_erro[0][:160]}")
                continue
            mortos_em = sorted(k for k, v in r.items() if v != "ok")
            if nome in EQUIVALENTES:
                print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome] if not mortos_em else 'MORREU, revisar a lista de equivalentes'}")
                if mortos_em:
                    erros.append(f"{nome}: equivalente que morreu em {mortos_em}")
                continue
            print(f"{nome}: {'morreu em ' + ', '.join(mortos_em) if mortos_em else 'VIVO'}")
            if not mortos_em:
                vivos.append(nome)
        s = aplicar(original)
        r = ensaio() if s.returncode == 0 else None
        original_ok = r is not None and all(v == "ok" for v in r.values()) and len(r) == CASOS
        print(f"original: {'ok, ' + str(len(r)) + ' de ' + str(CASOS) if original_ok else 'FALHOU ' + str(r)}")
        print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
              f"mortos: {len(MUTANTES) - len(EQUIVALENTES) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original_ok and not vivos and not erros else 1
    finally:
        docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
