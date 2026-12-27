"""Ensaio da saas_chat_1 (MOT-539), da saas_chat_2 (MOT-543) e da saas_chat_4 (MOT-212) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório: python -I banco_central/testes/saas_chat/ensaio_1.py
Monta a cadeia inteira de migrações com o próprio testes/s01/roda.sh (sem os casos do S01 e sem as saas_chat_*), põe o
pior caso de privilégio padrão, confere que a apagar_pessoa_lgpd é a que cada migração exige (pelo md5), aplica a saas_chat_1 e
a saas_chat_2 numa cópia do banco, com a saas_chat_4 (só configuração) por cima, cada uma na sua transação, e roda:
  - 1_historico_e_registro.sql, numa sessão só (casos a1 a l11);
  - x1: 8 perguntas ao mesmo tempo, da mesma pessoa, com vaga para 2;
  - x2: a resposta e uma pergunta com o perfil da pessoa chegam enquanto a exclusão roda, e esperam;
  - x3: a exclusão começa enquanto uma resposta está sendo gravada, e espera;
  - x4: a pergunta, a gravação e a exclusão recusam isolamento acima de read committed (25001);
  - x5: repetir uma gravação já feita não segura a exclusão, e uma transação presa a faz parar no prazo, com o que fazer;
  - x6: a falha que chega enquanto a resposta é gravada não apaga o custo dela;
  - d1: os casos de uma sessão com as migrações aplicadas por um dono sem superusuário, como o postgres do Supabase.
E as travas da aplicação. Da saas_chat_1: recusa ser aplicada de novo (t1), uma apagar_pessoa_lgpd diferente da conferida
(t2), quem não tem bypassrls (t3), um chat_registro que já existe (t4) e quem não é o dono da apagar_pessoa_lgpd (t5). Da
saas_chat_2: recusa ser aplicada de novo (t6), sem a saas_chat_1 (t7), sobre uma das três funções diferente da conferida (t8) e
por quem não é o dono delas (t9). Da saas_chat_4: recusa ser aplicada de novo (t10), sobre uma função com outro corpo (t11), por
quem não é o dono delas (t12), sem uma das funções (t13) e sobre uma função com outra configuração (t14). E o uso normal da public.rls_auto_enable depois da saas_chat_4: tabela nova em public nasce
com RLS (r1).
MIGRACAO_1=<arquivo>, MIGRACAO_2=<arquivo> e MIGRACAO_4=<arquivo> trocam as migrações ensaiadas. Sai 0 só se todos os casos derem "ok".
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import io
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
NOME = f"saas-chat-ensaio-{os.getpid()}"
CASOS = ("a1 a2 a3 a4 a5 a6 a7 b1 b2 b3 b4 b5 b6 b7 c1 c2 c3 c4 c5 l1 l2 l3 l4 l5 l6 l7 l8 l9 l10 l11 x1 x2 x3 x4 x5 x6 t1 t2 t3 t4 t5 t6 t7 t8 t9 t10 t11 t12 t13 t14 r1 d1").split()
APAGAR = "banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])"
MASCARAR_1 = "saas_chat.mascarar_pessoa(bigint[],text[],text[],text,text[],text[],text[])"
GRAVAR = "saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)"
# md5(pg_get_functiondef) lidos em produção: a apagar_pessoa_lgpd antes da saas_chat_1, e as três que a saas_chat_2 confere
MD5_ANTES_DA_1 = "1e7cdca664f788f5c59044c83855df24"
MD5_ANTES_DA_2 = {APAGAR: "2e3372094eea2591d1d197974b8631af", MASCARAR_1: "0937fd13786ef5dfbf008b4e24857bf7",
                  GRAVAR: "f82e078c8301e713bfb7af2f9254ad1d"}


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


ARQ_1 = pathlib.Path(os.environ.get("MIGRACAO_1") or achar("saas_chat_1_historico_e_registro"))
ARQ_2 = pathlib.Path(os.environ.get("MIGRACAO_2") or achar("saas_chat_2_exclusao_ressalvas"))
ARQ_4 = pathlib.Path(os.environ.get("MIGRACAO_4") or achar("saas_chat_4_configuracao_das_funcoes"))


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    if isinstance(entrada, str):
        entrada = entrada.encode("utf-8")
    r = subprocess.run(["docker", *args], input=entrada, capture_output=True, check=False)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    if checar and r.returncode != 0:
        raise RuntimeError(f"docker {args[0]} saiu {r.returncode}: {r.stderr[-2000:]} {r.stdout[-2000:]}")
    return r


def psql(sql, banco="ensaio", *extra, checar=False):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q", *extra,
                  entrada=sql, checar=checar)


def arvore():
    """A pasta banco_central em tar, com LF, sem as saas_chat_*, sem a lgpd_2 (que vem depois delas e confere a versão que
    a saas_chat_2 deixa), sem a cockpit_10 (MOT-563, que exige a saas_chat_1), sem a cockpit_11 e a cockpit_12 (que mexem também nas funções da saas_chat_3) e sem os casos do S01 (só o preparo da cadeia)."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(RAIZ).as_posix()
            if not f.is_file() or "saas_chat" in rel or "migracoes/" in rel and ("lgpd_2_" in rel or "cockpit_10_" in rel or "cockpit_11_" in rel or "cockpit_12_" in rel) or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes()
            if f.suffix in (".sql", ".sh"):
                dado = dado.replace(b"\r\n", b"\n")
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def subir():
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "postgres:17", "-c", "jit=off", "-c", "fsync=off")
    for _ in range(120):
        if "init process complete" in "".join(vars(docker("logs", NOME, checar=False))[k] for k in ("stdout", "stderr")) \
                and docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
            break
        time.sleep(1)
    docker("exec", "-i", NOME, "bash", "-c", "mkdir /w && tar -x -C /w", entrada=arvore())
    r = docker("exec", "-e", "PSQL=psql -U postgres", "-e", "MANTER=1", NOME, "bash", "/w/banco_central/testes/s01/roda.sh")
    print(r.stdout.strip().splitlines()[0])
    psql("alter role service_role bypassrls;\n"
         + (RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql").read_text(encoding="utf-8")
         + (RAIZ / "banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql").read_text(encoding="utf-8"),
         "s01_teste_base", checar=True)
    md5 = md5_de(APAGAR, "s01_teste_base")
    print(f"apagar_pessoa_lgpd da cadeia: {md5} ({'a que estava em produção antes da saas_chat_1' if md5 == MD5_ANTES_DA_1 else 'DIFERENTE da que estava em produção'})")


def md5_de(funcao, banco="ensaio"):
    return psql(f"select md5(pg_get_functiondef('{funcao}'::regprocedure))", banco, "-At", checar=True).stdout.strip()


def descer():
    docker("rm", "-fv", NOME, checar=False)


def banco_novo():
    psql("drop database if exists ensaio (force)", "postgres", checar=True)
    psql("drop role if exists chat_registro", "postgres", checar=True)
    psql("create database ensaio template s01_teste_base", "postgres", checar=True)


def aplicar(sql, sql_2=None, refazer_md5=False):
    """Um banco novo, cópia da cadeia, com cada migração numa transação só (como o conector aplica). refazer_md5: para um
    mutante da saas_chat_1, a saas_chat_2 confere o md5 das funções já estragadas (a trava em si é dos casos t)."""
    banco_novo()
    r = psql(sql, "ensaio", "-1")
    if r.returncode != 0 or sql_2 is None:
        return r
    if refazer_md5:
        for funcao, md5 in MD5_ANTES_DA_2.items():
            sql_2 = sql_2.replace(md5, md5_de(funcao))
    r = psql(sql_2, "ensaio", "-1")
    mudou = refazer_md5 or (sql, sql_2) != tuple(a.read_text(encoding="utf-8") for a in (ARQ_1, ARQ_2))
    return r if r.returncode != 0 else psql(sql_da_4(mudou), "ensaio", "-1")


def sql_da_4(refazer_md5=False):
    """A saas_chat_4. refazer_md5: com o corpo que cada função tem agora no banco (para um mutante das anteriores)."""
    sql = ARQ_4.read_text(encoding="utf-8")
    if refazer_md5:
        for funcao, md5 in re.findall(r"\('([^']+)', '([0-9a-f]{32})'", sql):
            sql = sql.replace(md5, psql(f"select md5(prosrc) from pg_proc where oid = '{funcao}'::regprocedure", "ensaio", "-At", checar=True).stdout.strip())
    return sql


# as três formas de criar tabela que o gatilho ensure_rls da produção cobre, uma tabela particionada e uma em outro esquema
TABELAS_NOVAS = """create table public.ensaio_rls_a (id int);
create table public.ensaio_rls_b as select 1 as id;
select 1 as id into public.ensaio_rls_c;
create table public.ensaio_rls_d (id int) partition by range (id);
create table saas.ensaio_rls_e (id int);
insert into public.ensaio_rls_a values (1);
select string_agg(right(relname, 1) || ':' || relrowsecurity, ' ' order by relname) from pg_class where relname ~ '^ensaio_rls_[a-e]$';
drop table public.ensaio_rls_a, public.ensaio_rls_b, public.ensaio_rls_c, public.ensaio_rls_d, saas.ensaio_rls_e;"""
COM_RLS = "a:true b:true c:true d:true e:false"
SEM_RLS = "a:false b:false c:false d:false e:false"


def tabelas_novas(usuario="postgres", gatilho=True):
    """Cria e apaga tabelas no banco do ensaio, com o gatilho ensure_rls como em produção ou sem ele: quais nascem com RLS."""
    if gatilho:
        psql("create event trigger ensure_rls on ddl_command_end when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') "
             "execute function public.rls_auto_enable()", checar=True)
    s = docker("exec", "-i", NOME, "psql", "-U", usuario, "-d", "ensaio", "-v", "ON_ERROR_STOP=1", "-q", "-At", entrada=TABELAS_NOVAS, checar=False)
    if gatilho:
        psql("drop event trigger ensure_rls", checar=True)
    return s.stdout.strip() if s.returncode == 0 else s.stderr.strip()[:300]


ultimo_erro = [""]


def caso_unico():
    s = psql((AQUI / "1_historico_e_registro.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(s.stderr.split())
    m = re.search(r"ENSAIO saas_chat: (\{.*\})", s.stdout + s.stderr)
    return json.loads(m.group(1)) if m else None


def em_paralelo(sessoes):
    """Roda cada SQL numa sessão própria, começando no atraso dado (s). Devolve o texto de cada uma."""
    partes = []
    for i, (atraso, sql) in enumerate(sessoes):
        docker("exec", "-i", NOME, "bash", "-c", f"cat > /tmp/s{i}.sql", entrada=sql)
        partes.append(f"(sleep {atraso}; psql -U postgres -d ensaio -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -At -q -f /tmp/s{i}.sql > /tmp/s{i}.txt 2>&1) &")
    docker("exec", NOME, "bash", "-c", " ".join(partes) + " wait")
    return [docker("exec", NOME, "cat", f"/tmp/s{i}.txt").stdout for i in range(len(sessoes))]


# As sessões dos casos x2, x3, x5 e x6 se esperam pelo estado da outra, nunca pelo relógio: com a máquina ocupada, a folga de 0,5 s
# sumia e a exclusão às vezes começava antes de a gravação segurar a trava (o x5 falhava; MOT-543). SEGUREI avisa, de dentro de
# uma transação aberta, que a gravação já foi feita (trava consultiva aparece na hora em pg_locks); a outra sessão começa em
# QUANDO_SEGURAR; e a primeira só confirma quando a outra terminou (ATE_ACABAR) ou está parada numa trava (ATE_ESPERAREM).
SEGUREI = "reset role; select pg_advisory_lock(543) \\g /dev/null\n"
QUANDO_SEGURAR = "call public.esperar($q$select exists (select 1 from pg_locks where locktype = 'advisory' and objid = 543 and granted)$q$);\n"
ATE_ACABAR = "call public.esperar('select exists (select 1 from public.acabou)');\n"
ATE_ESPERAREM = "call public.esperar('select exists (select 1 from pg_locks where not granted)');\n"
ATE_ESPERAREM_DUAS = "call public.esperar('select count(*) >= 2 from pg_locks where not granted');\n"
ACABEI = "\n\\set ON_ERROR_STOP 0\n{}\ninsert into public.acabou values (1);\n"

UID = "00000000-0000-4000-8000-00000000c009"
PREPARO = f"""
insert into auth.users (id, email, email_confirmed_at) values ('{UID}', 'ao.mesmo.tempo@motim.cc', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
values (gen_random_uuid(), '{UID}', 'google', '{UID}', '{{"email":"ao.mesmo.tempo@motim.cc","email_verified":true,"custom_claims":{{"hd":"motim.cc"}}}}', now());
insert into vault.decrypted_secrets values ('motim_lapide_segredo', 'segredo só de teste') on conflict do nothing;
insert into banco_central.pessoas (chave, nome) values ('linkedin:ciclana-simultanea', 'Ciclana Simultanea');
create table public.acabou (n int);
-- espera até 30 s a consulta dar verdadeiro; se não der, erro: seguir deixaria o caso passar sem a corrida
create procedure public.esperar(q text) language plpgsql as $$
declare ok boolean;
begin
  for i in 1 .. 1500 loop
    execute q into ok;
    if ok then return; end if;
    perform pg_sleep(0.02);
  end loop;
  raise exception 'a outra sessão não chegou: %', q;
end $$;
"""
COMO_MEMBRO = f"set local role authenticated; select set_config('request.jwt.claims', '{{\"sub\":\"{UID}\"}}', true) \\g /dev/null\n"


def gravar(pergunta, pessoas="'{}'"):
    """pergunta = "id, 'chave'", como o abrir_uma de simultaneos devolve."""
    return (f"select saas_chat.chat_gravar_resposta({pergunta}, 'Falei com Ciclana Simultanea.', {pessoas}, '[]', 1, 1, 1, 1, 0.01, 'claude-sonnet-5-5', 'end_turn')")


def simultaneos():
    r = {}
    if psql(PREPARO).returncode != 0:
        return {k: "FALHOU: preparo" for k in ("x1", "x2", "x3", "x4", "x5", "x6")}

    def uma(sql):
        return psql(sql, "ensaio", "-At").stdout.strip()

    # x1: limite 0,40 e reserva 0,20: das 8 ao mesmo tempo, 2 passam. Cada uma segura a transação por 0,4 s
    psql("update saas.chat_config set limite_diario_usd = 0.40, reserva_por_pergunta_usd = 0.20")
    abrir = "begin; " + COMO_MEMBRO + "select 'ABRIU ' || (saas.chat_abrir_pergunta(null, 'ao mesmo tempo') ->> 'pergunta'); select pg_sleep(0.4) \\g /dev/null\ncommit;"
    saidas = em_paralelo([(0, abrir)] * 8)
    abriu, recusou = sum("ABRIU" in s for s in saidas), sum("PT429" in s for s in saidas)
    n = uma("select count(*) || ' ' || sum(reserva_usd) from saas.chat_uso")
    r["x1"] = "ok" if (abriu, recusou, n) == (2, 6, "2 0.4000") else f"FALHOU: abriram {abriu}, recusadas {recusou}, gravadas {n}"

    psql("update saas.chat_config set limite_diario_usd = 100, reserva_por_pergunta_usd = 0.01")
    pessoa = uma("select id from banco_central.pessoas where chave = 'linkedin:ciclana-simultanea'")
    apagar = f"select 'APAGOU ' || (banco_central.apagar_pessoa_lgpd({pessoa}, 'pedido', 'teste') ->> 'pessoas')"
    def abrir_uma(texto):
        """Uma pergunta nova, confirmada: (id, "id, 'chave'")."""
        s = uma(f"select set_config('request.jwt.claims', '{{\"sub\":\"{UID}\"}}', false) is null; "
                f"select (j ->> 'pergunta') || ',' || (j ->> 'chave') from saas.chat_abrir_pergunta(null, '{texto}') j").split()[-1]
        i, chave = s.split(",")
        return i, f"{i}, '{chave}'"

    perguntas = [abrir_uma("Com quem falei?") for _ in range(2)]
    # x2: a exclusão roda e segura a transação; a resposta, com o nome e a pessoa, chega no meio
    s = em_paralelo([(0, f"begin; {apagar};" + SEGUREI + ATE_ESPERAREM_DUAS + "commit;"),
                     (0, QUANDO_SEGURAR + "set role chat_registro; " + gravar(perguntas[0][1], f"array[{pessoa}]") + ";"),
                     (0, QUANDO_SEGURAR + "begin; " + COMO_MEMBRO + "select 'P ' || (saas.chat_abrir_pergunta(null, 'E linkedin.com/in/ciclana-simultanea?') ->> 'pergunta'); commit;")])
    nova = (re.search(r"P (\d+)", s[2]) or [0, "0"])[1]
    texto = uma(f"select string_agg(texto, '|') from saas.chat_mensagens where pergunta_id = {perguntas[0][0]} or id = {nova}")
    r["x2"] = "ok" if "APAGOU 1" in s[0] and texto == "|".join(["[removido por pedido de exclusão]"] * 2) else f"FALHOU: {texto} | {s}"

    # x3: outra pessoa; a resposta está gravada mas ainda não confirmada quando a exclusão começa
    psql("insert into banco_central.pessoas (chave, nome) values ('linkedin:ciclana-segunda', 'Ciclana Simultanea')")
    pessoa = uma("select id from banco_central.pessoas where chave = 'linkedin:ciclana-segunda'")
    s = em_paralelo([(0, "begin; set local role chat_registro; " + gravar(perguntas[1][1], f"array[{pessoa}]") + ";" + SEGUREI + ATE_ESPERAREM + "commit;"),
                     (0, QUANDO_SEGURAR + f"select 'APAGOU ' || (banco_central.apagar_pessoa_lgpd({pessoa}, 'pedido', 'teste') ->> 'chat_mensagens');")])
    texto = uma(f"select texto from saas.chat_mensagens where pergunta_id = {perguntas[1][0]}")
    r["x3"] = "ok" if "APAGOU 1" in s[1] and texto == "[removido por pedido de exclusão]" else f"FALHOU: {texto} | {s}"

    # x4: cada função numa transação repeatable read
    s = em_paralelo([(0, "begin isolation level repeatable read; " + c) for c in (
        COMO_MEMBRO + "select saas.chat_abrir_pergunta(null, 'oi');", gravar(perguntas[0][1]) + ";",
        "select saas_chat.mascarar_pessoa('{}', '{}', '{}', '{}', null, '{}', '{}', '{}');")])
    r["x4"] = "ok" if all("25001" in x for x in s) else f"FALHOU: {s}"

    # x5: o prazo de 10 s encurtado para o ensaio; primeiro uma repetição, depois uma gravação de verdade, com a transação aberta
    # até a exclusão terminar
    psql("alter function saas_chat.mascarar_pessoa(bigint[],text[],text[],text[],text,text[],text[],text[]) set lock_timeout = '500ms'", checar=True)
    nova = abrir_uma("Presa?")[1]
    limpar = QUANDO_SEGURAR + ACABEI.format("select 'LIVRE' from saas_chat.mascarar_pessoa('{}', '{}', '{}', '{}', null, '{}', '{}', '{}');")
    presa = "begin; set local role chat_registro; {};" + SEGUREI + ATE_ACABAR + "commit;"
    a = em_paralelo([(0, presa.format(gravar(perguntas[0][1]))), (0, limpar)])
    psql("truncate public.acabou", checar=True)
    b = em_paralelo([(0, presa.format(gravar(nova))), (0, limpar)])
    r["x5"] = "ok" if "LIVRE" in a[1] and "55P03" in b[1] and "nada foi excluído" in b[1] else f"FALHOU: {a} | {b}"

    # x6: a resposta (US$ 0,01) está gravada e não confirmada quando chega uma falha com custo zero
    i, pk = abrir_uma("Falha no meio?")
    s = em_paralelo([(0, "begin; set local role chat_registro; " + gravar(pk) + ";" + SEGUREI + ATE_ESPERAREM + "commit;"),
                     (0, QUANDO_SEGURAR + f"set role chat_registro; select saas_chat.chat_gravar_falha({pk}, null, 0, 0, 0, 0, 0, null, null);")])
    uso = uma(f"select situacao || ' ' || custo_usd from saas.chat_uso where pergunta_id = {i}")
    r["x6"] = "ok" if uso == "respondida 0.010000" and "55000" in s[1] else f"FALHOU: {uso} | {s}"
    return r


def travas(sql, sql_2):
    """t1 a t9: cada recusa da seção 0 de cada migração, pela mensagem dela."""
    outra = "do $$ begin execute replace(pg_get_functiondef('{}'::regprocedure), '{}', '{}'); end $$;\n"
    papel = "create role {0} {1}; grant create on database ensaio to {0}; grant usage on schema saas, banco_central to {0}; set local role {0};\n"
    aplicar(sql)
    tentativas = {"t1": (psql(sql, "ensaio", "-1"), "já aplicada"),
                  "t2": (aplicar(outra.format(APAGAR, "-- 8. Apaga", "-- 8. apaga") + sql), "não é a versão conferida"),
                  "t3": (aplicar(papel.format("sem_bypass", "") + sql), "que tenha bypassrls"),
                  "t4": (aplicar("create role chat_registro;\n" + sql), "confira de onde veio"),
                  "t5": (aplicar(papel.format("outro_dono", "bypassrls") + sql), "aplique como o dono")}
    aplicar(sql, sql_2)
    tentativas["t6"] = psql(sql_2, "ensaio", "-1"), "saas_chat_2: já aplicada"
    banco_novo()
    tentativas["t7"] = psql(sql_2, "ensaio", "-1"), "falta a saas_chat_1"
    r = {}
    for funcao, de in ((APAGAR, "-- 8. Apaga"), (MASCARAR_1, "-- a. ligadas"), (GRAVAR, "-- A exclusão pela")):
        s = aplicar(sql, outra.format(funcao, de, "-- outra: " + de) + sql_2)
        if s.returncode == 0 or f"saas_chat_2: a {funcao} não é a versão conferida" not in s.stderr:
            r["t8"] = f"FALHOU: {funcao}: {s.stderr[:300]}"
    r.setdefault("t8", "ok")
    tentativas["t9"] = (aplicar(sql, "create role outro_dono_2 bypassrls; grant usage on schema saas_chat, banco_central to outro_dono_2; set local role outro_dono_2;\n" + sql_2),
                        "saas_chat_2: aplique como o dono")
    aplicar(sql, sql_2)
    tentativas["t10"] = psql(sql_da_4(), "ensaio", "-1"), "saas_chat_4: já aplicada"
    sem, com = tabelas_novas(gatilho=False), tabelas_novas()   # sem o gatilho é o controle: nenhuma pode nascer com RLS
    r["r1"] = "ok" if (sem, com) == (SEM_RLS, COM_RLS) else f"FALHOU: sem o gatilho {sem}; com ele {com}"
    for k, antes, msg in (("t11", outra.format("saas_chat.texto_removido()", "select", "select  "), "não é a versão conferida"),
                          ("t12", "create role outro_dono_4; grant usage on schema saas_chat, banco_central to outro_dono_4; set local role outro_dono_4;\n",
                           "saas_chat_4: aplique como o dono"),
                          ("t13", "alter function saas_chat.texto_removido() rename to texto_removido_2;\n", "saas_chat_4: falta a saas_chat.texto_removido()"),
                          ("t14", "alter function saas_chat.texto_removido() set search_path = pg_catalog;\n", "não tem a configuração conferida")):
        aplicar(sql)
        psql(sql_2, "ensaio", "-1", checar=True)
        tentativas[k] = psql(antes + sql_da_4(), "ensaio", "-1"), msg
    return r | {k: "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300]}" for k, (s, msg) in tentativas.items()}


# tudo o que é da cadeia passa para um papel sem superusuário, com os atributos do postgres do Supabase
DONO = "dono_np"
TROCAR_DONO = f"""
do $$ declare r record; begin
  if not exists (select 1 from pg_roles where rolname = '{DONO}') then create role {DONO} login createrole createdb bypassrls; end if;
  grant anon, authenticated, service_role to {DONO} with admin option;
  execute 'grant create on database ' || current_database() || ' to {DONO}';
  for r in select n.oid, n.nspname from pg_namespace n where n.nspname !~ '^pg_' and n.nspname <> 'information_schema' loop
    execute format('alter schema %I owner to {DONO}', r.nspname); end loop;
  for r in select c.oid::regclass::text n, c.relkind k from pg_class c join pg_namespace s on s.oid = c.relnamespace
            where s.nspname !~ '^pg_' and s.nspname <> 'information_schema' and c.relkind in ('r', 'v', 'm', 'p', 'f')
              and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e') loop
    execute format('alter %s %s owner to {DONO}', case r.k when 'v' then 'view' when 'm' then 'materialized view' else 'table' end, r.n); end loop;
  for r in select p.oid::regprocedure::text n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname !~ '^pg_' and s.nspname <> 'information_schema' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('alter routine %s owner to {DONO}', r.n); end loop;
end $$;
"""


def dono_sem_superusuario(sql, sql_2):
    banco_novo()
    psql(TROCAR_DONO, checar=True)
    for m in (sql, sql_2, sql_da_4()):
        s = docker("exec", "-i", NOME, "psql", "-U", DONO, "-d", "ensaio", "-v", "ON_ERROR_STOP=1", "-q", "-1", entrada=m, checar=False)
        if s.returncode != 0:
            return {"d1": f"FALHOU: não aplicou: {s.stderr[:300]}"}
    dono = psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace = 'saas_chat'::regnamespace", "ensaio", "-At").stdout.strip()
    r = {k: v for k, v in (caso_unico() or {"abortou": ultimo_erro[0][:300]}).items() if v != "ok"}
    com = tabelas_novas(DONO)
    if com != COM_RLS:
        r["r1"] = com
    # solta o papel chat_registro (é do servidor inteiro) antes do próximo banco
    psql("drop database if exists ensaio (force)", "postgres", checar=True)
    return {"d1": "ok" if not r and dono == DONO else f"FALHOU: dono {dono} {r}"}


def ensaiar(sql, sql_2, grupos="xtd", refazer_md5=False):
    """Aplica e roda os casos de uma sessão e, conforme os grupos, os simultâneos (x), as travas (t) e o outro dono (d).
    Devolve (erro ao aplicar ou None, resultado dos casos ou None se o ensaio abortou)."""
    s = aplicar(sql, sql_2, refazer_md5)
    if s.returncode != 0:
        return s.stderr.strip(), None
    r = caso_unico()
    if r is not None:
        r |= simultaneos() if "x" in grupos else {}
        r |= travas(sql, sql_2) if "t" in grupos else {}
        r |= dono_sem_superusuario(sql, sql_2) if "d" in grupos else {}
    return None, r


def main():
    subir()
    try:
        sql, sql_2 = (a.read_text(encoding="utf-8") for a in (ARQ_1, ARQ_2))
        aplicar(sql)
        for funcao, md5 in MD5_ANTES_DA_2.items():
            print(f"depois da saas_chat_1, {funcao.split('(')[0]}: {'igual à de produção' if md5_de(funcao) == md5 else 'DIFERENTE da de produção'}")
        aplicar(sql, sql_2)
        print(f"depois da saas_chat_2, apagar_pessoa_lgpd: {md5_de(APAGAR)}")
        erro, r = ensaiar(sql, sql_2)
        if erro:
            print(f"NÃO APLICOU: {erro}")
            return 1
        if r is None:
            print(f"ENSAIO saas_chat NÃO RODOU: {ultimo_erro[0][:2000]}")
            return 1
        for k in CASOS:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_chat_1, saas_chat_2 e saas_chat_4: {certos} de {len(CASOS)} casos ok")
        return 0 if certos == len(CASOS) and set(r) == set(CASOS) else 1
    finally:
        descer()


if __name__ == "__main__":
    sys.exit(main())
