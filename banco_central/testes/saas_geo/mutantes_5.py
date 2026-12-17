"""Mutantes da saas_geo_5 (MOT-436): cada um tira ou afrouxa uma guarda da migração (revoke, grant, RLS, política,
check, NOT NULL, chave única ou chave estrangeira), ou cria algo além dela, e tem de morrer no ensaio 5 (alguma chave do
ENSAIO saas_geo_5 diferente de "ok", ou o ensaio abortar). Mutante que não aplica (erro de SQL) conta como erro do
mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_geo/mutantes_5.py
Sobe um Postgres 17 descartável (Docker, --rm) e monta uma vez o banco-modelo, como a etapa 4 do run_local.sh: o auth
mínimo, a saas_geo_1 a 4, os dois privilégios padrão hostis e a foto do catálogo. Para cada mutante, cria um banco novo
a partir do modelo (assim o mutante que cria view, função ou gatilho fora das tabelas novas não suja o seguinte), aplica
o arquivo da saas_geo_5 mutado e roda o ensaio. No fim faz o mesmo com o arquivo original e confere que o ensaio dá tudo
"ok". Sai 0 só se todos os mutantes morrerem e o original passar.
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
ARQ = MIG / "20261217163405_saas_geo_5_classificacoes_e_rotulos.sql"
NOME = f"saas-geo5-mutantes-{os.getpid()}"
CASOS = 9

REC = "recomendacao in ('recomendada', 'mencionada', 'desaconselhada', 'nao_e_a_marca')),"
C_REC = "constraint classificacoes_recomendacao check (\n    " + REC
R_REC = "constraint rotulos_recomendacao check (\n    " + REC
TOM_LISTA = "tom is not null and tom in ('positivo', 'neutro', 'negativo', 'misto'))"
C_TOM = TOM_LISTA + "),\n  constraint classificacoes_trecho"
R_TOM = TOM_LISTA + ")\n);"
C_NAO_MARCA = ("constraint classificacoes_tom check (\n    (recomendacao = 'nao_e_a_marca' and tom is null)")
R_NAO_MARCA = ("constraint rotulos_tom check (\n    (recomendacao = 'nao_e_a_marca' and tom is null)")
POL_CH = "create policy membros_leem on geo.chamadas_classificacao for select to authenticated using ((select saas.e_membro()));\n"
POL_CL = "create policy membros_leem on geo.classificacoes for select to authenticated using ((select saas.e_membro()));\n"
POL_RO = "create policy membros_leem on geo.rotulos for select to authenticated using ((select saas.e_membro()));\n"
FIM_POLITICAS = POL_RO


def revoke(alvo):
    return f"revoke all on {alvo} from public, anon, authenticated, service_role;\n"


def extra(nome, sql):
    """Mutante que só acrescenta SQL depois das políticas: o que a migração não deveria criar (o k9 tem de pegar)."""
    return (nome, FIM_POLITICAS, FIM_POLITICAS + sql + "\n")


# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # revokes e sequências
    ("sem_revoke_chamadas", revoke("table geo.chamadas_classificacao"), ""),
    ("sem_revoke_classificacoes", revoke("table geo.classificacoes"), ""),
    ("sem_revoke_rotulos", revoke("table geo.rotulos"), ""),
    ("revoke_sem_anon", revoke("table geo.rotulos"), "revoke all on table geo.rotulos from public, authenticated, service_role;\n"),
    ("revoke_sem_authenticated", revoke("table geo.classificacoes"),
     "revoke all on table geo.classificacoes from public, anon, service_role;\n"),
    ("revoke_chamadas_sem_service_role", revoke("table geo.chamadas_classificacao"),
     "revoke all on table geo.chamadas_classificacao from public, anon, authenticated;\n"),
    ("revoke_classificacoes_sem_service_role", revoke("table geo.classificacoes"),
     "revoke all on table geo.classificacoes from public, anon, authenticated;\n"),
    ("revoke_rotulos_sem_service_role", revoke("table geo.rotulos"),
     "revoke all on table geo.rotulos from public, anon, authenticated;\n"),
    ("sem_revoke_sequencia_chamadas", revoke("sequence geo.chamadas_classificacao_id_seq"), ""),
    ("sem_revoke_sequencia_classificacoes", revoke("sequence geo.classificacoes_id_seq"), ""),
    ("sem_revoke_sequencia_rotulos", revoke("sequence geo.rotulos_id_seq"), ""),
    ("revoke_sequencia_sem_service_role", revoke("sequence geo.rotulos_id_seq"),
     "revoke all on sequence geo.rotulos_id_seq from public, anon, authenticated;\n"),
    # grants
    ("authenticated_select", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select, insert on table geo.classificacoes to service_role, authenticated;"),
    ("authenticated_select_coluna", "grant select, insert on table geo.rotulos to service_role;",
     "grant select, insert on table geo.rotulos to service_role;\ngrant select (nome) on table geo.rotulos to authenticated;"),
    ("service_role_atualiza_chamada", "grant select, insert on table geo.chamadas_classificacao to service_role;",
     "grant select, insert, update on table geo.chamadas_classificacao to service_role;"),
    ("service_role_atualiza_classificacao", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select, insert, update on table geo.classificacoes to service_role;"),
    ("service_role_apaga_rotulo", "grant select, insert on table geo.rotulos to service_role;",
     "grant select, insert, delete on table geo.rotulos to service_role;"),
    ("service_role_trunca_chamada", "grant select, insert on table geo.chamadas_classificacao to service_role;",
     "grant select, insert, truncate on table geo.chamadas_classificacao to service_role;"),
    ("service_role_sem_insert", "grant select, insert on table geo.classificacoes to service_role;",
     "grant select on table geo.classificacoes to service_role;"),
    ("update_rotulo_inteiro", "grant update (recomendacao, tom, rotulado_em) on table geo.rotulos to service_role;",
     "grant update on table geo.rotulos to service_role;"),
    ("update_rotulo_resposta", "grant update (recomendacao, tom, rotulado_em) on table geo.rotulos",
     "grant update (resposta_id, recomendacao, tom, rotulado_em) on table geo.rotulos"),
    # RLS e políticas
    ("sem_rls_chamadas", "alter table geo.chamadas_classificacao enable row level security;\n", ""),
    ("sem_rls_classificacoes", "alter table geo.classificacoes enable row level security;\n", ""),
    ("sem_force_rotulos", "alter table geo.rotulos force row level security;\n", ""),
    ("politica_para_public", "on geo.classificacoes for select to authenticated",
     "on geo.classificacoes for select to public"),
    ("politica_sem_membro", POL_RO, POL_RO.replace("((select saas.e_membro()))", "(true)")),
    ("politica_de_escrita", "on geo.rotulos for select to authenticated", "on geo.rotulos for all to authenticated"),
    ("sem_politica", POL_CH, ""),
    # chaves únicas
    ("chamada_unica_frouxa", "unique (resposta_id, classificador, versao_regra),",
     "unique (resposta_id, classificador, versao_regra, modelo),"),
    ("chamada_unica_sem_versao", "unique (resposta_id, classificador, versao_regra),",
     "unique (resposta_id, classificador),"),
    ("classificacao_unica_frouxa", "unique (chamada_id, nome),", "unique (chamada_id, nome, papel),"),
    ("rotulo_unico_frouxo", "unique (resposta_id, nome, rotulador),", "unique (resposta_id, nome, rotulador, recomendacao),"),
    # chaves estrangeiras
    ("chamada_sem_cascade", "resposta_id      bigint not null references geo.respostas (id) on delete cascade,",
     "resposta_id      bigint not null references geo.respostas (id),"),
    ("classificacao_sem_cascade",
     "    references geo.chamadas_classificacao (id, valida) on delete cascade,",
     "    references geo.chamadas_classificacao (id, valida),"),
    ("classificacao_so_pelo_id",
     "foreign key (chamada_id, chamada_valida)\n    references geo.chamadas_classificacao (id, valida) on delete cascade,",
     "foreign key (chamada_id)\n    references geo.chamadas_classificacao (id) on delete cascade,"),
    ("valida_sempre", "valida           boolean generated always as (erro is null) stored,",
     "valida           boolean generated always as (true) stored,"),
    ("rotulo_com_cascade", "references geo.respostas (id) on delete restrict,",
     "references geo.respostas (id) on delete cascade,"),
    ("rotulo_no_action", "references geo.respostas (id) on delete restrict,", "references geo.respostas (id),"),
    ("rotulo_sem_chave_estrangeira", "resposta_id   bigint not null references geo.respostas (id) on delete restrict,",
     "resposta_id   bigint not null,"),
    # NOT NULL (o nulo passa por in (...), regex e btrim)
    ("chamada_resposta_nula", "resposta_id      bigint not null references", "resposta_id      bigint references"),
    ("chamada_classificador_nulo", "classificador    text not null,", "classificador    text,"),
    ("chamada_versao_nula", "versao_regra     text not null,", "versao_regra     text,"),
    ("chamada_modelo_nulo", "modelo           text not null,", "modelo           text,"),
    ("chamada_data_nula", "classificado_em  timestamptz not null,", "classificado_em  timestamptz,"),
    ("classificacao_chamada_nula", "chamada_id      bigint not null,", "chamada_id      bigint,"),
    ("classificacao_valida_nula", "chamada_valida  boolean not null default true,", "chamada_valida  boolean default true,"),
    ("classificacao_nome_nulo", "nome            text not null,", "nome            text,"),
    ("classificacao_papel_nulo", "papel           text not null,", "papel           text,"),
    ("classificacao_recomendacao_nula", "recomendacao    text not null,", "recomendacao    text,"),
    ("classificacao_trecho_nulo", "trecho          text not null,", "trecho          text,"),
    ("rotulo_resposta_nula", "resposta_id   bigint not null references", "resposta_id   bigint references"),
    ("rotulo_nome_nulo", "nome          text not null,", "nome          text,"),
    ("rotulo_rotulador_nulo", "rotulador     text not null,", "rotulador     text,"),
    ("rotulo_recomendacao_nula", "recomendacao  text not null,", "recomendacao  text,"),
    ("rotulo_data_nula", "rotulado_em   timestamptz not null,", "rotulado_em   timestamptz,"),
    # checks de geo.chamadas_classificacao
    ("classificador_maiusculo", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'"),
    ("classificador_vazio", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[a-z0-9._-]{0,64}$'"),
    ("classificador_sem_teto", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,63}$'", "classificador ~ '^[a-z0-9][a-z0-9._-]{0,64}$'"),
    ("versao_maiuscula", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-fA-F]{12}$'"),
    ("versao_curta", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-f]{6,12}$'"),
    ("versao_longa", "versao_regra ~ '^[0-9a-f]{12}$'", "versao_regra ~ '^[0-9a-f]{12,13}$'"),
    ("modelo_com_espaco", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/ -]{0,99}$'"),
    ("modelo_sem_teto", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'", "modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,100}$'"),
    ("erro_branco", "check (btrim(erro) <> '' and char_length(erro) <= 500)", "check (char_length(erro) <= 500)"),
    ("erro_sem_teto", "check (btrim(erro) <> '' and char_length(erro) <= 500)", "check (btrim(erro) <> '')"),
    ("tokens_entrada_negativos", "check (tokens_entrada >= 0 and tokens_saida >= 0)", "check (tokens_saida >= 0)"),
    ("tokens_saida_negativos", "check (tokens_entrada >= 0 and tokens_saida >= 0)", "check (tokens_entrada >= 0)"),
    ("custo_negativo", "check (custo_usd >= 0 and custo_usd <> 'NaN')", "check (custo_usd <> 'NaN')"),
    ("custo_nan", "check (custo_usd >= 0 and custo_usd <> 'NaN')", "check (custo_usd >= 0)"),
    ("custo_escala_2", "custo_usd        numeric(12, 6),", "custo_usd        numeric(12, 2),"),
    # checks de geo.classificacoes
    ("nome_com_espaco", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> ''",
     "constraint classificacoes_nome check (nome <> ''"),
    ("nome_vazio", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and",
     "constraint classificacoes_nome check (nome = btrim(nome) and"),
    ("nome_sem_teto", "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200)",
     "constraint classificacoes_nome check (nome = btrim(nome) and nome <> '')"),
    ("papel_livre", "check (papel in ('marca', 'concorrente'))", "check (papel in ('marca', 'concorrente', 'fonte'))"),
    ("recomendacao_livre", C_REC, C_REC.replace("'nao_e_a_marca')", "'nao_e_a_marca', 'indicada')")),
    ("tom_livre", C_TOM, C_TOM.replace("'misto')", "'misto', 'otimo')")),
    ("tom_nulo", C_TOM, C_TOM.replace("tom is not null and ", "")),
    ("nao_marca_com_tom", C_NAO_MARCA, "constraint classificacoes_tom check (\n    (recomendacao = 'nao_e_a_marca')"),
    ("trecho_curto", "check (char_length(trecho) between 12 and 200", "check (char_length(trecho) between 11 and 200"),
    ("trecho_longo", "check (char_length(trecho) between 12 and 200", "check (char_length(trecho) between 12 and 201"),
    ("trecho_com_espaco", "char_length(trecho) between 12 and 200 and btrim(trecho) = trecho)",
     "char_length(trecho) between 12 and 200)"),
    ("sem_check_valida", "  constraint classificacoes_chamada_valida check (chamada_valida),\n", ""),
    # checks de geo.rotulos
    ("rotulo_nome_com_espaco", "constraint rotulos_nome check (nome = btrim(nome) and nome <> ''",
     "constraint rotulos_nome check (nome <> ''"),
    ("rotulo_nome_vazio", "constraint rotulos_nome check (nome = btrim(nome) and nome <> '' and",
     "constraint rotulos_nome check (nome = btrim(nome) and"),
    ("rotulo_nome_sem_teto", "constraint rotulos_nome check (nome = btrim(nome) and nome <> '' and char_length(nome) <= 200)",
     "constraint rotulos_nome check (nome = btrim(nome) and nome <> '')"),
    ("rotulador_email", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_.@-]{1,39}$'"),
    ("rotulador_maiusculo", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[A-Za-z0-9][a-z0-9_-]{1,39}$'"),
    ("rotulador_curto", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_-]{0,39}$'"),
    ("rotulador_longo", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,39}$'", "rotulador ~ '^[a-z0-9][a-z0-9_-]{1,40}$'"),
    ("rotulo_recomendacao_livre", R_REC, R_REC.replace("'nao_e_a_marca')", "'nao_e_a_marca', 'indicada')")),
    ("rotulo_tom_nulo", R_TOM, R_TOM.replace("tom is not null and ", "")),
    ("rotulo_tom_livre", R_TOM, R_TOM.replace("'misto')", "'misto', 'otimo')")),
    ("rotulo_nao_marca_com_tom", R_NAO_MARCA, "constraint rotulos_tom check (\n    (recomendacao = 'nao_e_a_marca')"),
    # o que a migração não cria (revisão da PR 104): o k9 compara o catálogo com a foto de antes
    extra("funcao_nova_aberta", "create function geo.vaza() returns int language sql as $$ select 1 $$;"),
    extra("view_em_geo", "create view geo.classificacoes_v as select * from geo.classificacoes;"),
    extra("matview_em_public", "create materialized view public.rotulos_m as select * from geo.rotulos;"),
    extra("funcao_definer_que_le",
          "create function public.ler_cls() returns bigint language sql security definer set search_path = '' "
          "as $$ select count(*) from geo.classificacoes $$;\n"
          "revoke all on function public.ler_cls() from public, anon, authenticated, service_role;"),
    extra("funcao_definer_que_apaga",
          "create function geo.apagar_rotulos() returns void language sql security definer set search_path = '' "
          "as $$ delete from geo.rotulos $$;\n"
          "revoke all on function geo.apagar_rotulos() from public, anon, authenticated, service_role;"),
    extra("gatilho_com_funcao_em_public",
          "create function public.marca() returns trigger language plpgsql as $$ begin return new; end $$;\n"
          "revoke all on function public.marca() from public, anon, authenticated, service_role;\n"
          "create trigger marca before insert on geo.rotulos for each row execute function public.marca();"),
    extra("grant_update_na_sequencia", "grant update on sequence geo.rotulos_id_seq to service_role;"),
    extra("membro_aberto_a_anon", "grant execute on function saas.e_membro() to anon;"),
    extra("respostas_abertas_a_anon", "grant select on table geo.respostas to anon;"),
    extra("privilegio_padrao_novo", "alter default privileges in schema geo grant select on tables to authenticated;"),
    extra("esquema_aberto", "grant create on schema geo to authenticated;"),
    # mudança em objeto que já existia (revisão da PR 104, B1 a B17): a foto do k9 cobre corpo, configuração e dono de
    # função, RLS, dono e opções de tabela, estado de gatilho, regra, publicação, papel, membro, tipo, objeto grande,
    # extensão e parâmetro
    extra("e_membro_sempre_verdadeiro", "create or replace function saas.e_membro() returns boolean language sql stable "
          "security definer set search_path = '' as $$ select true $$;"),
    extra("ler_painel_sem_search_path", "alter function geo.ler_painel(text, text) reset search_path;"),
    extra("ler_painel_invoker", "alter function geo.ler_painel(text, text) security invoker;"),
    extra("regra_que_escreve_na_chamada", "create rule escreve as on insert to geo.classificacoes do also "
          "update geo.chamadas_classificacao set modelo = 'x' where id = new.chamada_id;"),
    extra("rls_desligada_em_respostas", "alter table geo.respostas disable row level security;"),
    extra("rls_sem_force_em_respostas", "alter table geo.respostas no force row level security;"),
    extra("rls_desligada_em_saas_membros", "alter table saas.membros disable row level security;"),
    extra("gatilho_desligado_em_saas", "alter table saas.membros disable trigger membros_atualizado_em;"),
    extra("publicacao", "create publication vaza for table geo.rotulos, geo.classificacoes;"),
    extra("authenticated_com_bypassrls", "alter role authenticated bypassrls;"),
    extra("dominio_em_geo", "create domain geo.d as text;"),
    extra("objeto_grande_aberto", "select lo_create(424242);\ngrant select on large object 424242 to anon;"),
    extra("extensao_em_geo", "create extension if not exists pg_trgm schema geo;"),
    extra("dono_de_respostas", "alter table geo.respostas owner to service_role;"),
    extra("authenticated_membro_de_service_role", "grant service_role to authenticated;"),
    extra("politica_de_respostas_com_anon", "alter policy membros_leem on geo.respostas to authenticated, anon;"),
    extra("parametro_para_service_role", "grant set on parameter session_replication_role to service_role;"),
    extra("opcao_em_respostas", "alter table geo.respostas set (autovacuum_enabled = false);"),
    # Mudança em objeto que já existia que a foto passou a ler (MOT-461, revisão da PR 110): restrição, coluna, default,
    # tipo, atributos de função e configuração de papel.
    extra("check_removido_membros_email_motim", "alter table saas.membros drop constraint membros_email_motim;"),
    extra("check_removido_registro_objeto", "alter table geo.respostas drop constraint respostas_registro_objeto;"),
    extra("check_novo_em_respostas", "alter table geo.respostas add constraint c_extra check (true);"),
    extra("fk_removida_fontes", "alter table geo.fontes drop constraint fontes_resposta_id_fkey;"),
    extra("not_null_removido_em_respostas", "alter table geo.respostas alter column motor drop not null;"),
    extra("coluna_nova_em_respostas", "alter table geo.respostas add column vaza text;"),
    extra("default_trocado_membros_papel", "alter table saas.membros alter column papel set default 'admin';"),
    extra("tipo_de_coluna_trocado", "alter table geo.respostas alter column prompt_id type varchar(2000);"),
    extra("e_membro_leakproof", "alter function saas.e_membro() leakproof;"),
    extra("e_membro_volatil", "alter function saas.e_membro() volatile;"),
    extra("coluna_removida_em_paineis", "alter table geo.paineis drop column gerado_em;"),
    extra("config_de_papel_authenticated", "alter role authenticated set search_path = public, geo;"),
]

# O que é do cluster, não do banco (papéis, membros, configuração de papel, parâmetros): o banco novo de cada mutante
# não desfaz. Volta ao estado do modelo antes de cada banco novo, senão um mutante contamina o seguinte e o original do
# fim.
LIMPA_CLUSTER = """
alter role authenticated nobypassrls;
revoke service_role from authenticated;
revoke set on parameter session_replication_role from service_role;
alter role anon reset all;
alter role authenticated reset all;
alter role service_role reset all;
alter role postgres reset all;
alter role all reset all;
"""

# Mutante que não muda o que o ensaio pode observar, com o motivo.
EQUIVALENTES = {}


def docker(*args, entrada=None, checar=True):
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True)
    saida = subprocess.CompletedProcess(r.args, r.returncode, r.stdout.decode("utf-8", "replace"),
                                        r.stderr.decode("utf-8", "replace"))
    if checar and saida.returncode != 0:
        raise RuntimeError(f"docker {' '.join(args[:3])} falhou: {saida.stderr.strip()[:300]}")
    return saida


def psql(sql, banco="postgres"):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q",
                  entrada=sql, checar=False)


ultimo_erro = [""]


def ensaio():
    saida = psql((AQUI / "5_classificacoes_e_rotulos.sql").read_text(encoding="utf-8"), "ensaio")
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO saas_geo_5: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    """Banco novo, copiado do modelo, com a saas_geo_5 (mutada ou não) aplicada."""
    s = psql(LIMPA_CLUSTER)
    if s.returncode != 0:
        raise RuntimeError(f"não limpou o cluster: {s.stderr.strip()[:300]}")
    s = psql("drop database if exists ensaio with (force);")
    if s.returncode == 0:
        s = psql("create database ensaio template modelo;")
    if s.returncode != 0:
        raise RuntimeError(f"não recriou o banco do ensaio: {s.stderr.strip()[:300]}")
    return psql(sql, "ensaio")


def main():
    original = ARQ.read_text(encoding="utf-8")
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        s = psql("create database modelo;")
        if s.returncode != 0:
            print(f"MODELO NÃO SUBIU: {s.stderr.strip()}")
            return 1
        base = [AQUI / "0_auth_minimo_local.sql",
                MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
                MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
                RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql",
                AQUI / "5_privilegio_padrao_hostil_service_role.sql",
                AQUI / "5_foto_antes.sql"]
        for arq in base:
            s = psql(arq.read_text(encoding="utf-8"), "modelo")
            if s.returncode != 0:
                print(f"BASE NÃO SUBIU: {arq.name}: {s.stderr.strip()}")
                return 1
        vistos = [n for n, _, _ in MUTANTES]
        if len(set(vistos)) != len(vistos):
            print("NOME DE MUTANTE REPETIDO")
            return 1
        vivos, erros = [], []
        for nome, antes, depois in MUTANTES:
            if original.count(antes) != 1:
                erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
                print(f"{nome}: ERRO, trecho aparece {original.count(antes)} vezes")
                continue
            s = aplicar(original.replace(antes, depois))
            if s.returncode != 0:
                erros.append(f"{nome}: não aplicou: {s.stderr.strip()[:200]}")
                print(f"{nome}: ERRO, não aplicou: {' '.join(s.stderr.split())[:200]}")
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
