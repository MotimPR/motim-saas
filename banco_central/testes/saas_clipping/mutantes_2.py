"""Mutantes da saas_clipping_2 (MOT-479): cada um tira ou afrouxa uma guarda da migração (grant, RLS, política, a
regra de membro, a recusa de duplicado, quem lançou, a URL canônica ou um check) e tem de morrer no ensaio 2 (alguma
chave do ENSAIO saas_clipping_2 diferente de "ok", ou o ensaio abortar). Mutante que não aplica (erro de SQL) conta
como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_2.py
Sobe um Postgres 17 descartável (Docker, --rm), aplica uma vez o auth mínimo, a saas_geo_1 a 4 e o privilégio padrão
hostil (como o run_local.sh), e, para cada mutante, apaga o esquema clipping, aplica a saas_clipping_1 e o arquivo da
saas_clipping_2 mutado e roda o ensaio 2 com a tabela casos_url_canonica.json. No fim aplica o arquivo original e
confere que o ensaio volta a dar tudo "ok". Sai 0 só se todos os mutantes morrerem e o original passar.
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
ARQ_1 = MIG / "20261217144216_saas_clipping_1_materias_e_checagens.sql"
ARQ = MIG / "20261218003953_saas_clipping_2_gravar_por_cliente.sql"
NOME = f"saas-clipping2-mutantes-{os.getpid()}"
CASOS = 12

# A classe de espaços que a url_limpa tira das pontas (os do str.isspace do Python), como está na migração. U monta a
# barra invertida seguida de u sem escrever o escape aqui.
U = "\\" + "u"
CLASSE = (f"[\\t\\n\\v\\f\\r\\x1c-\\x20{U}0085{U}00a0{U}1680{U}2000-{U}200a{U}2028{U}2029{U}202f{U}205f"
          f"{U}3000]")

INCLUIR = "clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean)"

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # clientes
    ("sem_motim", "insert into clipping.clientes (marca, nome) values ('motim', 'MOTIM');\n", ""),
    ("sem_revoke_clientes", "revoke all on table clipping.clientes from public, anon, authenticated, service_role;\n", ""),
    ("clientes_service_role_herda", "clipping.clientes from public, anon, authenticated, service_role;",
     "clipping.clientes from public, anon, authenticated;"),
    ("service_role_apaga_cliente", "grant select, insert, update on table clipping.clientes to service_role;",
     "grant select, insert, update, delete on table clipping.clientes to service_role;"),
    ("politica_clientes_sem_membro",
     "on clipping.clientes for select to authenticated using ((select saas.e_membro()));",
     "on clipping.clientes for select to authenticated using (true);"),
    ("clientes_sem_force", "alter table clipping.clientes force row level security;\n", ""),
    ("sem_chave_estrangeira",
     "alter table clipping.materias\n  add constraint materias_cliente foreign key (marca) references clipping.clientes (marca);\n",
     ""),
    ("clientes_marca_livre", "check (marca ~ '^[a-z0-9-]+$' and length(marca) <= 60)", "check (true)"),
    ("clientes_nome_repetido", ",\n  constraint clientes_nome_unico unique (nome)", ""),
    ("clientes_gatilho_depois", "create trigger clientes_atualizado_em before update",
     "create trigger clientes_atualizado_em after update"),
    ("midia_sem_teto", "length(midia) <= 100 and ", ""),
    # url_canonica e recodificar_consulta
    ("com_www", "if host like 'www.%' then", "if false then"),
    ("host_maiusculo", "host := rtrim(lower(autoridade), '.');", "host := rtrim(autoridade, '.');"),
    ("com_porta", "  autoridade := regexp_replace(autoridade, ':.*$', '');          -- sem porta", "  null;  --"),
    ("porta_so_numerica", "regexp_replace(autoridade, ':.*$', '')", "regexp_replace(autoridade, ':[0-9]*$', '')"),
    ("confere_so_espaco_ascii", "[^\\s\\x1c-\\x1f\\u0085\\u00a0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000]*$'", "[^\\s]*$'"),
    ("com_usuario", "  autoridade := regexp_replace(autoridade, '^.*@', '');          -- sem usuário e senha\n", ""),
    ("barra_no_fim", "caminho := rtrim(m[2], '/');", "caminho := m[2];"),
    ("com_utm", "      continue when lower(chave) like 'utm\\_%';\n", ""),
    ("utm_maiusculo_fica", "continue when lower(chave) like", "continue when chave like"),
    ("valor_sem_recodificar", "chave || '=' || clipping.recodificar_consulta(valor)", "chave || '=' || valor"),
    ("sem_decodificar",
     "d := d || decode(encode(substring(b from i + 2 for 2), 'escape'), 'hex');\n      i := i + 3;",
     "d := d || substring(b from i + 1 for 1);\n      i := i + 1;"),
    ("mais_nao_e_espaco", "convert_to(replace(p, '+', ' '), 'UTF8')", "convert_to(p, 'UTF8')"),
    ("pedaco_vazio_fica", "      continue when par = '';\n", ""),
    ("qualquer_esquema", "'^[Hh][Tt][Tt][Pp][Ss]?://", "'^[A-Za-z]+://"),
    ("url_canonica_executavel",
     "revoke all on function clipping.url_canonica(text) from public, anon, authenticated, service_role;\n", ""),
    ("url_canonica_service_role",
     "url_canonica(text) from public, anon, authenticated, service_role;", "url_canonica(text) from public, anon, authenticated;"),
    ("recodificar_executavel",
     "revoke all on function clipping.recodificar_consulta(text) from public, anon, authenticated, service_role;\n", ""),
    ("veiculo_por_nome_executavel",
     "revoke all on function clipping.veiculo_por_nome(text) from public, anon, authenticated, service_role;\n", ""),
    ("veiculo_por_nome_definer", "volatile\nsecurity invoker\n", "volatile\nsecurity definer\n"),
    # url_limpa e o teto da url_canonica (rodada 2 da revisão)
    ("url_limpa_executavel",
     "revoke all on function clipping.url_limpa(text) from public, anon, authenticated, service_role;\n", ""),
    ("trim_por_espaco_ascii", f"'^{CLASSE}+'\n    '|{CLASSE}+$'", "'^\\s+|\\s+$'"),
    ("controle_na_frente_fica", "  limpa := regexp_replace(limpa, '^[\\x01-\\x20]+', '');\n", ""),
    ("tab_no_meio_fica", "  return regexp_replace(limpa, '[\\t\\r\\n]', '', 'g');", "  return limpa;"),
    ("sem_teto_antes_do_laco",
     "  if length(p_url) > 2000 then\n    raise exception 'endereço longo demais' using errcode = '22023';\n  end if;\n", ""),
    ("url_original_sem_limpar", "clipping.url_limpa(p_url), v_canonica", "btrim(p_url), v_canonica"),
    ("corrigir_url_original_sem_limpar", "url_original = clipping.url_limpa(p_url)", "url_original = btrim(p_url)"),
    # listar_clientes
    ("listar_clientes_sem_membro", "  where (select saas.e_membro())\n  order by c.nome", "  where true\n  order by c.nome"),
    ("listar_clientes_conta_excluida", "where m.marca = c.marca and m.excluida_em is null)", "where m.marca = c.marca)"),
    ("listar_clientes_anon", "grant execute on function clipping.listar_clientes() to authenticated;",
     "grant execute on function clipping.listar_clientes() to authenticated, anon;"),
    ("listar_clientes_revoke_sem_public", "revoke all on function clipping.listar_clientes() from public, anon;",
     "revoke all on function clipping.listar_clientes() from anon;"),
    ("listar_clientes_invoker", "stable\nsecurity definer\nset search_path = ''\nas $$\n  select c.marca",
     "stable\nsecurity invoker\nset search_path = ''\nas $$\n  select c.marca"),
    # veículo
    ("veiculo_diferencia_maiuscula",
     "    select id into v_id from clipping.veiculos where lower(nome) = lower(v_nome) order by id limit 1;\n", ""),
    # incluir_materia
    ("incluir_sem_membro", "    raise exception 'só membro lança matéria' using errcode = '42501';", "    null;"),
    ("incluir_sem_duplicado",
     "select m.id into v_existente from clipping.materias m where m.marca = p_marca and m.url_canonica = v_canonica;",
     "v_existente := null;"),
    ("incluir_sem_criado_por", "p_backlink, 'app', auth.uid())", "p_backlink, 'app', null)"),
    ("incluir_sem_btrim_titulo", "btrim(p_titulo), p_publicado_em,\n            p_tipo_conteudo",
     "p_titulo, p_publicado_em,\n            p_tipo_conteudo"),
    ("incluir_anon", f"grant execute on function {INCLUIR}\n  to authenticated;",
     f"grant execute on function {INCLUIR}\n  to authenticated, anon;"),
    ("incluir_service_role", f"grant execute on function {INCLUIR}\n  to authenticated;",
     f"grant execute on function {INCLUIR}\n  to authenticated, service_role;"),
    ("incluir_revoke_sem_service_role", f"revoke all on function {INCLUIR}\n  from public, anon, service_role;",
     f"revoke all on function {INCLUIR}\n  from public, anon;"),
    ("incluir_revoke_sem_public", f"revoke all on function {INCLUIR}\n  from public, anon, service_role;",
     f"revoke all on function {INCLUIR}\n  from anon;"),
    ("incluir_invoker", "volatile\nsecurity definer\nset search_path = ''\nas $$\ndeclare\n  v_canonica text;\n  v_id bigint;",
     "volatile\nsecurity invoker\nset search_path = ''\nas $$\ndeclare\n  v_canonica text;\n  v_id bigint;"),
    ("incluir_sem_search_path", "volatile\nsecurity definer\nset search_path = ''\nas $$\ndeclare\n  v_canonica text;\n  v_id bigint;",
     "volatile\nsecurity definer\nas $$\ndeclare\n  v_canonica text;\n  v_id bigint;"),
    ("cliente_sem_conferir",
     "  if not exists (select 1 from clipping.clientes c where c.marca = p_marca) then\n"
     "    raise exception 'cliente inexistente' using errcode = '23503';\n  end if;\n", ""),
    # corrigir_materia
    ("corrigir_sem_membro", "    raise exception 'só membro corrige matéria' using errcode = '42501';", "    null;"),
    ("corrigir_conflita_consigo", "and m.id <> p_id;", ";"),
    ("corrigir_excluida", "where m.id = p_id and m.excluida_em is null for update;", "where m.id = p_id for update;"),
    ("corrigir_revoke_sem_service_role",
     "smallint, bigint, text, boolean)\n  from public, anon, service_role;\ngrant execute on function clipping.corrigir_materia",
     "smallint, bigint, text, boolean)\n  from public, anon;\ngrant execute on function clipping.corrigir_materia"),
    ("corrigir_sem_atualizado_por", "backlink = p_backlink, atualizado_por = auth.uid()", "backlink = p_backlink"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {
    "cliente_sem_conferir": "a chave estrangeira materias_cliente recusa o cliente inexistente (não é adiável, é NO "
                            "ACTION e a marca é not null); o código do erro pode mudar (marca nula dá 23502, marca "
                            "fora do formato dá 23514), mas a recusa é a mesma: nenhum caminho grava cliente que "
                            "não existe",
}


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql, *extra):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-q", *extra, entrada=sql,
                  checar=False)


ultimo_erro = [""]
CASOS_URL = json.dumps(json.loads((AQUI / "casos_url_canonica.json").read_text(encoding="utf-8")), ensure_ascii=True)


def ensaio():
    sql = ("select set_config('ensaio.casos_url', :'casos', false);\n"
           + (AQUI / "2_gravar_por_cliente.sql").read_text(encoding="utf-8"))
    saida = psql(sql, "-v", f"casos={CASOS_URL}")
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO saas_clipping_2: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    for passo in ("drop schema if exists clipping cascade;", ARQ_1.read_text(encoding="utf-8"), sql):
        s = psql(passo)
        if s.returncode != 0:
            return s
    return s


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
                AQUI / "0_privilegio_padrao_hostil.sql",
                RAIZ / "banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql"]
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
                print(f"{nome}: morreu, o ensaio abortou: {ultimo_erro[0][:160]}")
                continue
            mortos_em = sorted((k for k, v in r.items() if v != "ok"), key=lambda k: int(k[1:]))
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
