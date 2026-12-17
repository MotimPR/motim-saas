"""Mutantes da saas_geo_5 (MOT-436): cada um tira ou afrouxa uma guarda da migração (grant, RLS, política, check, chave
única ou chave estrangeira) e tem de morrer no ensaio 5 (alguma chave do ENSAIO saas_geo_5 diferente de "ok", ou o
ensaio abortar). Mutante que não aplica (erro de SQL) conta como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_geo/mutantes_5.py
Sobe um Postgres 17 descartável (Docker, --rm), aplica uma vez o auth mínimo, a saas_geo_1 a 4 e o privilégio padrão
hostil (como a etapa 4 do run_local.sh), e, para cada mutante, apaga as duas tabelas novas (e a função que um mutante
cria), aplica o arquivo da saas_geo_5 mutado e roda o ensaio. No fim aplica o arquivo original e confere que o ensaio
volta a dar tudo "ok". Sai 0 só se todos os mutantes morrerem e o original passar.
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
ARQ = MIG / "a_aplicar/saas_geo_5_classificacoes_e_rotulos.sql"
NOME = f"saas-geo5-mutantes-{os.getpid()}"
CASOS = 8

C_REC = ("constraint classificacoes_recomendacao check (\n"
         "    recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),")
R_REC = ("constraint rotulos_recomendacao check (\n"
         "    recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),")
R_TOM = ("    or (recomendacao <> 'nao_e_a_marca' and tom is not null and tom in ('positivo', 'neutro', 'negativo', 'misto')))\n);")

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # grants e sequências
    ("sem_revoke_classificacoes", "revoke all on table geo.classificacoes from public, anon, authenticated;\n", ""),
    ("sem_revoke_rotulos", "revoke all on table geo.rotulos from public, anon, authenticated;\n", ""),
    ("revoke_sem_anon", "revoke all on table geo.rotulos from public, anon, authenticated;",
     "revoke all on table geo.rotulos from public, authenticated;"),
    ("revoke_sem_authenticated", "revoke all on table geo.classificacoes from public, anon, authenticated;",
     "revoke all on table geo.classificacoes from public, anon;"),
    ("sem_revoke_sequencia", "revoke all on sequence geo.classificacoes_id_seq from public, anon, authenticated;\n", ""),
    ("sem_revoke_sequencia_rotulos", "revoke all on sequence geo.rotulos_id_seq from public, anon, authenticated;\n", ""),
    ("authenticated_select", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select, insert on table geo.classificacoes to service_role, authenticated;"),
    ("authenticated_select_coluna", "grant select, insert on table geo.rotulos to service_role;",
     "grant select, insert on table geo.rotulos to service_role;\n"
     "grant select (nome) on table geo.rotulos to authenticated;"),
    ("service_role_atualiza_classificacao", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select, insert, update on table geo.classificacoes to service_role;"),
    ("service_role_apaga_rotulo", "grant select, insert on table geo.rotulos to service_role;",
     "grant select, insert, delete on table geo.rotulos to service_role;"),
    ("service_role_sem_insert", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select on table geo.classificacoes to service_role;"),
    ("update_rotulo_inteiro", "grant update (recomendacao, tom, rotulado_em) on table geo.rotulos to service_role;",
     "grant update on table geo.rotulos to service_role;"),
    ("update_rotulo_resposta", "grant update (recomendacao, tom, rotulado_em) on table geo.rotulos",
     "grant update (resposta_id, recomendacao, tom, rotulado_em) on table geo.rotulos"),
    ("funcao_nova_aberta", "create policy membros_leem on geo.rotulos",
     "create function geo.vaza() returns int language sql as $$ select 1 $$;\n"
     "create policy membros_leem on geo.rotulos"),
    # RLS e políticas
    ("sem_rls_classificacoes", "alter table geo.classificacoes enable row level security;\n", ""),
    ("sem_force_rotulos", "alter table geo.rotulos force row level security;\n", ""),
    ("politica_para_public", "on geo.classificacoes for select to authenticated",
     "on geo.classificacoes for select to public"),
    ("politica_sem_membro", "on geo.rotulos for select to authenticated using ((select saas.e_membro()));",
     "on geo.rotulos for select to authenticated using (true);"),
    ("politica_de_escrita", "on geo.rotulos for select to authenticated", "on geo.rotulos for all to authenticated"),
    ("sem_politica", "create policy membros_leem on geo.classificacoes for select to authenticated using "
     "((select saas.e_membro()));\n", ""),
    # chaves
    ("classificacao_unica_frouxa", "unique (resposta_id, nome, classificador, versao_regra),",
     "unique (resposta_id, nome, classificador, versao_regra, recomendacao),"),
    ("classificacao_unica_sem_versao", "unique (resposta_id, nome, classificador, versao_regra),",
     "unique (resposta_id, nome, classificador),"),
    ("rotulo_unico_frouxo", "unique (resposta_id, nome, rotulador),", "unique (resposta_id, nome, rotulador, recomendacao),"),
    ("classificacao_sem_cascade",
     "resposta_id             bigint not null references geo.respostas (id) on delete cascade,",
     "resposta_id             bigint not null references geo.respostas (id),"),
    ("rotulo_sem_chave_estrangeira",
     "resposta_id   bigint not null references geo.respostas (id) on delete cascade,",
     "resposta_id   bigint not null,"),
    # checks de geo.classificacoes
    ("nome_com_espaco", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> ''",
     "constraint classificacoes_nome check (nome <> ''"),
    ("nome_vazio", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and",
     "constraint classificacoes_nome check (nome = btrim(nome) and"),
    ("nome_sem_teto", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200)",
     "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '')"),
    ("papel_livre", "check (papel in ('marca', 'concorrente'))", "check (papel in ('marca', 'concorrente', 'fonte'))"),
    ("classificador_maiusculo", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'"),
    ("classificador_vazio", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[a-z0-9._-]{0,64}$'"),
    ("classificador_sem_teto", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,64}$'"),
    ("modelo_com_espaco", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/ -]{0,99}$'"),
    ("modelo_sem_teto", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,100}$'"),
    ("versao_maiuscula", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-fA-F]{12}$'"),
    ("versao_curta", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-f]{6,12}$'"),
    ("versao_longa", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-f]{12}'"),
    ("recomendacao_livre", C_REC, C_REC.replace("'nao_e_a_marca'))", "'nao_e_a_marca', 'indicada'))")),
    ("tom_livre", "check (tom in ('positivo', 'neutro', 'negativo', 'misto')),",
     "check (tom in ('positivo', 'neutro', 'negativo', 'misto', 'otimo')),"),
    ("valor_sem_recomendacao", "(erro is null and recomendacao is not null and trecho is not null",
     "(erro is null and trecho is not null"),
    ("valor_sem_trecho", "(erro is null and recomendacao is not null and trecho is not null",
     "(erro is null and recomendacao is not null"),
    ("valor_sem_tom", "(recomendacao <> 'nao_e_a_marca' and tom is not null)))", "(recomendacao <> 'nao_e_a_marca')))"),
    ("nao_marca_com_tom", "((recomendacao = 'nao_e_a_marca' and tom is null) or (recomendacao <> 'nao_e_a_marca' and tom is not null))",
     "(recomendacao = 'nao_e_a_marca' or (recomendacao <> 'nao_e_a_marca' and tom is not null))"),
    ("erro_com_recomendacao", "(erro is not null and recomendacao is null and tom is null and trecho is null)",
     "(erro is not null and tom is null and trecho is null)"),
    ("erro_com_tom", "(erro is not null and recomendacao is null and tom is null and trecho is null)",
     "(erro is not null and recomendacao is null and trecho is null)"),
    ("erro_com_trecho", "(erro is not null and recomendacao is null and tom is null and trecho is null)",
     "(erro is not null and recomendacao is null and tom is null)"),
    ("trecho_curto", "char_length(trecho) between 12 and 200", "char_length(trecho) between 11 and 200"),
    ("trecho_longo", "char_length(trecho) between 12 and 200", "char_length(trecho) between 12 and 201"),
    ("trecho_com_espaco", " and btrim(trecho) = trecho)", ")"),
    ("erro_branco", "check (btrim(erro) <> '' and char_length(erro) <= 500)", "check (char_length(erro) <= 500)"),
    ("erro_sem_teto", "check (btrim(erro) <> '' and char_length(erro) <= 500)", "check (btrim(erro) <> '')"),
    ("tokens_entrada_negativos", "check (chamada_tokens_entrada >= 0 and chamada_tokens_saida >= 0)",
     "check (chamada_tokens_saida >= 0)"),
    ("tokens_saida_negativos", "check (chamada_tokens_entrada >= 0 and chamada_tokens_saida >= 0)",
     "check (chamada_tokens_entrada >= 0)"),
    ("custo_negativo", "check (chamada_custo_usd >= 0)", "check (true)"),
    # checks de geo.rotulos
    ("rotulo_nome_com_espaco", "constraint rotulos_nome check (nome = btrim(nome) and nome <> ''",
     "constraint rotulos_nome check (nome <> ''"),
    ("rotulador_email", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_@.-]{1,39}$'"),
    ("rotulador_maiusculo", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[A-Za-z0-9][A-Za-z0-9_-]{1,39}$'"),
    ("rotulador_curto", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_-]{0,39}$'"),
    ("rotulador_longo", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,40}$'"),
    ("rotulo_recomendacao_livre", R_REC, R_REC.replace("'nao_e_a_marca'))", "'nao_e_a_marca', 'indicada'))")),
    ("rotulo_tom_nulo", R_TOM, R_TOM.replace("tom is not null and ", "")),
    ("rotulo_tom_livre", R_TOM, R_TOM.replace("'misto')))", "'misto', 'otimo')))")),
    ("rotulo_nao_marca_com_tom", "(recomendacao = 'nao_e_a_marca' and tom is null)\n    -- tom is not null",
     "(recomendacao = 'nao_e_a_marca')\n    -- tom is not null"),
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
    saida = psql((AQUI / "5_classificacoes_e_rotulos.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO saas_geo_5: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    s = psql("drop table if exists geo.rotulos, geo.classificacoes cascade; drop function if exists geo.vaza();")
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
        base = [AQUI / "0_auth_minimo_local.sql",
                MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
                MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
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
