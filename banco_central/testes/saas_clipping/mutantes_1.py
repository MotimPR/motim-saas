"""Mutantes da saas_clipping_1 (MOT-430): cada um tira ou afrouxa uma guarda da migração (grant, RLS, política, a
função de leitura ou um check) e tem de morrer no ensaio 1 (alguma chave do ENSAIO saas_clipping_1 diferente de "ok", ou
o ensaio abortar). Mutante que não aplica (erro de SQL) conta como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_1.py
Sobe um Postgres 17 descartável (Docker, --rm), aplica uma vez o auth mínimo, a saas_geo_1 a 4 e o privilégio padrão
hostil (como o run_local.sh), e, para cada mutante, apaga o esquema clipping, aplica o arquivo da saas_clipping_1 mutado
e roda o ensaio. No fim aplica o arquivo original e confere que o ensaio volta a dar tudo "ok". Sai 0 só se todos os
mutantes morrerem e o original passar.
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
ARQ = MIG / "20261217144216_saas_clipping_1_materias_e_checagens.sql"
NOME = f"saas-clipping-mutantes-{os.getpid()}"
CASOS = 12

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # esquema, grants e sequências
    ("sem_revoke_esquema", "revoke all on schema clipping from public, anon, authenticated;\n", ""),
    ("revoke_esquema_sem_authenticated", "revoke all on schema clipping from public, anon, authenticated;",
     "revoke all on schema clipping from public, anon;"),
    ("anon_usage", "grant usage on schema clipping to authenticated, service_role;",
     "grant usage on schema clipping to authenticated, service_role, anon;"),
    ("authenticated_select_materias", "grant select, insert, update on table clipping.materias to service_role;",
     "grant select, insert, update on table clipping.materias to service_role, authenticated;"),
    ("authenticated_select_coluna", "grant select, insert on table clipping.checagens to service_role;",
     "grant select, insert on table clipping.checagens to service_role;\n"
     "grant select (titulo) on table clipping.materias to authenticated;"),
    ("sem_revoke_veiculos", "revoke all on table clipping.veiculos from public, anon, authenticated;\n", ""),
    ("sem_revoke_materias", "revoke all on table clipping.materias from public, anon, authenticated;\n", ""),
    ("sem_revoke_checagens", "revoke all on table clipping.checagens from public, anon, authenticated;\n", ""),
    ("revoke_sem_anon", "revoke all on table clipping.materias from public, anon, authenticated;",
     "revoke all on table clipping.materias from public, authenticated;"),
    ("sem_revoke_sequencia", "revoke all on sequence clipping.materias_id_seq from public, anon, authenticated;\n", ""),
    ("service_role_apaga", "grant select, insert on table clipping.checagens to service_role;",
     "grant select, insert, delete on table clipping.checagens to service_role;"),
    ("service_role_atualiza_checagem", "grant select, insert on table clipping.checagens to service_role;",
     "grant select, insert, update on table clipping.checagens to service_role;"),
    ("service_role_sem_insert", "grant select, insert, update on table clipping.materias to service_role;",
     "grant select, update on table clipping.materias to service_role;"),
    # RLS e políticas
    ("sem_rls_materias", "alter table clipping.materias enable row level security;\n", ""),
    ("sem_force_checagens", "alter table clipping.checagens force row level security;\n", ""),
    ("politica_para_public", "on clipping.materias for select to authenticated",
     "on clipping.materias for select to public"),
    ("politica_sem_membro", "on clipping.materias for select to authenticated using ((select saas.e_membro()));",
     "on clipping.materias for select to authenticated using (true);"),
    ("politica_de_escrita", "on clipping.veiculos for select to authenticated",
     "on clipping.veiculos for all to authenticated"),
    # a função de leitura
    ("funcao_sem_membro", "  where (select saas.e_membro())\n    and m.marca = p_marca",
     "  where true\n    and m.marca = p_marca"),
    ("funcao_sem_marca", "\n    and m.marca = p_marca", ""),
    ("funcao_com_excluida", "\n    and m.excluida_em is null", ""),
    ("ultima_checagem_por_id", "order by ch.checada_em desc, ch.id desc", "order by ch.id desc"),
    ("ultima_checagem_mais_velha", "order by ch.checada_em desc, ch.id desc", "order by ch.checada_em, ch.id desc"),
    ("lista_mais_velha_primeiro", "order by m.publicado_em desc, m.id desc;", "order by m.publicado_em, m.id desc;"),
    ("funcao_invoker", "stable\nsecurity definer\nset search_path = ''\nas $$\n  select m.id",
     "stable\nsecurity invoker\nset search_path = ''\nas $$\n  select m.id"),
    ("funcao_sem_search_path", "security definer\nset search_path = ''\nas $$\n  select m.id",
     "security definer\nas $$\n  select m.id"),
    ("funcao_volatil", "language sql\nstable\nsecurity definer", "language sql\nvolatile\nsecurity definer"),
    ("anon_executa", "grant execute on function clipping.listar_materias(text) to authenticated;",
     "grant execute on function clipping.listar_materias(text) to authenticated, anon;"),
    ("revoke_funcao_sem_public", "revoke all on function clipping.listar_materias(text) from public, anon;",
     "revoke all on function clipping.listar_materias(text) from anon;"),
    ("gatilho_executavel", "revoke all on function clipping.marcar_atualizado_em() from public, anon, authenticated;\n", ""),
    # checks
    ("marca_maiuscula", "marca ~ '^[a-z0-9-]+$'", "marca ~ '^[A-Za-z0-9-]+$'"),
    ("url_original_sem_host", "url_original ~ '^https?://[^\\s/?#]+'", "url_original ~ '^https?://'"),
    ("url_canonica_http", "url_canonica ~ '^https://[a-z0-9]'", "url_canonica ~ '^https?://'"),
    ("url_canonica_maiuscula", "url_canonica ~ '^https://[a-z0-9]'", "url_canonica ~ '^https://[A-Za-z0-9]'"),
    ("url_canonica_com_espaco", " and url_canonica !~ '\\s'", ""),
    ("titulo_sem_teto", " and length(titulo) <= 1000", ""),
    ("titulo_em_branco", "check (btrim(titulo) <> '' and", "check ("),
    ("publicado_sem_piso", "publicado_em >= date '1990-01-01'", "publicado_em >= date '1900-01-01'"),
    ("tipo_conteudo_livre", "'release', 'post_do_veiculo'))", "'release', 'post_do_veiculo', 'nota'))"),
    ("tier_zero", "check (tier between 1 and 3)", "check (tier between 0 and 3)"),
    ("tier_quatro", "check (tier between 1 and 3)", "check (tier between 1 and 4)"),
    ("alcance_sem_fonte", " and alcance_fonte is not null and btrim(alcance_fonte) <> '')),", ")),"),
    ("alcance_fonte_em_branco", " and btrim(alcance_fonte) <> '')),", ")),"),
    ("fonte_sem_alcance", "(alcance is null and alcance_fonte is null)", "(alcance is null)"),
    ("alcance_negativo", "alcance >= 0 and ", ""),
    ("tipo_presenca_livre", "'patrocinio', 'passagem'))", "'patrocinio', 'passagem', 'outro'))"),
    ("divulgada_em_materia", "(tipo_conteudo = 'post_do_veiculo' and materia_divulgada_id <> id)",
     "materia_divulgada_id <> id"),
    ("divulgada_ela_mesma", " and materia_divulgada_id <> id)", ")"),
    ("origem_em_branco", "constraint materias_origem check (btrim(origem) <> '')",
     "constraint materias_origem check (true)"),
    ("exclusao_sem_motivo", "(excluida_em is not null and motivo_exclusao is not null and btrim(motivo_exclusao) <> '')",
     "(excluida_em is not null)"),
    ("motivo_sem_exclusao", "(excluida_em is null and motivo_exclusao is null)", "(excluida_em is null)"),
    ("motivo_em_branco", " and btrim(motivo_exclusao) <> ''))", "))"),
    ("veiculo_com_espaco", "check (nome = btrim(nome) and nome <> ''", "check (nome <> ''"),
    ("veiculo_vazio", "nome = btrim(nome) and nome <> '' and", "nome = btrim(nome) and"),
    ("veiculo_tier_livre", "check (tier_padrao between 1 and 3)", "check (tier_padrao between 1 and 5)"),
    ("resultado_livre", "'erro_rede', 'redirecionamentos_demais'))", "'erro_rede', 'redirecionamentos_demais', 'morta'))"),
    ("status_livre", "check (status_http between 100 and 599)", "check (status_http between 100 and 999)"),
    ("abriu_sem_200", "coalesce(status_http = 200, false)", "coalesce(status_http < 500, false)"),
    ("abriu_status_nulo", "coalesce(status_http = 200, false)", "coalesce(status_http = 200, true)"),
    ("abriu_sem_url", " and url_final is not null and hash_conteudo", " and hash_conteudo"),
    ("abriu_sem_hash", " and hash_conteudo is not null)", ")"),
    ("url_final_livre", "check (url_final ~ '^https?://' and", "check ("),
    ("hash_livre", "hash_conteudo ~ '^[0-9a-f]{64}$'", "hash_conteudo ~ '^[0-9a-f]+$'"),
    ("robo_livre", "robo ~ '^[A-Za-z]+/[0-9][0-9A-Za-z.+-]*$'", "robo <> ''"),
    ("titulo_lido_sem_teto", "check (length(titulo_lido) <= 1000)", "check (true)"),
    ("detalhe_sem_teto", "check (length(detalhe) <= 500)", "check (true)"),
    # unicidade e gatilho
    ("materia_unica_frouxa", "unique (marca, url_canonica),", "unique (marca, url_canonica, titulo),"),
    ("checagem_unica_frouxa", "unique (materia_id, checada_em),", "unique (materia_id, checada_em, resultado),"),
    ("gatilho_materias_depois", "create trigger materias_atualizado_em before update",
     "create trigger materias_atualizado_em after update"),
    ("gatilho_veiculos_depois", "create trigger veiculos_atualizado_em before update",
     "create trigger veiculos_atualizado_em after update"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {}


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
    saida = psql((AQUI / "1_materias_e_checagens.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO saas_clipping_1: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    s = psql("drop schema if exists clipping cascade;")
    if s.returncode != 0:
        return s
    return psql(sql)


def main():
    original = ARQ.read_text(encoding="utf-8")
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
           "postgres", "-c", "jit=off")  # jit=off como na produção (MOT-447)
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
                AQUI / "0_privilegio_padrao_hostil.sql"]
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
