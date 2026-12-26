"""Ensaio da saas_blog_1 (MOT-584) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/ensaio_1.py
Monta um banco modelo com o auth mínimo, a saas_geo_1 a saas_geo_5 (de onde vem a saas.e_membro) e o pior caso de privilégio
padrão; aplica a saas_blog_1 numa cópia dele, numa transação só, e roda:
  - 1_textos_fichas_e_publicacao.sql, numa sessão só (casos a1 a c8; o que cada um prova está no topo daquele arquivo);
  - x1: duas gravações do mesmo rascunho ao mesmo tempo, com a mesma versão e revisão: uma entra, a outra recebe MB020;
  - x2: dois pedidos de publicação do mesmo texto ao mesmo tempo: um pedido, o outro recebe MB002;
  - x3: dois robôs pegam o mesmo pedido ao mesmo tempo: um leva, o outro recebe MB072;
  - x4: gravar, pedir, pegar, concluir e falhar recusam isolamento acima de read committed (25001);
  - x5: o robô cria um tipo "text" no esquema temporário da sessão e chama as três funções dele: o tipo não é usado
    (o search_path das funções tem pg_temp por último) e nenhum código dele roda como o dono;
  - x6 a x11: corridas em que a primeira sessão segura a transação e a segunda espera a trava dela:
    x6 pedir e registrar imagem: a imagem não entra com o pedido aberto (MB002);
    x7 pedir e esvaziar a prova da ficha: a ficha não muda com o pedido aberto (MB002);
    x8 esvaziar a prova da ficha e pedir: o pedido vê a ficha incompleta (MB008);
    x9 salvar o rascunho e registrar a checagem da revisão de antes: a checagem é recusada (MB020) e a versão não congela;
    x10 o robô pega o pedido e a conta cancela: o cancelamento vê a publicação em andamento (MB070);
    x11 dois aceites de troca no mesmo trecho da mesma origem, para destinos diferentes: só um entra (MB052);
  - z1 a z4: as travas da aplicação (aplicar de novo, papel sem bypassrls, papel blog_publicador já existente, sem a saas_geo);
  - d1: os casos de uma sessão com tudo aplicado por um dono sem superusuário, como o postgres do Supabase.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só se todos os casos derem "ok". Todo dado do ensaio é inventado.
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
NOME = f"saas-blog-ensaio-{os.getpid()}"
MODELO = "base_blog"
CASOS = ("a1 a2 a3 a4 a5 a6 a7 a8 f1 f2 f3 f4 t1 t2 t3 t4 t5 k1 k2 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 r1 r2 r3 r4 r5 r6 u1 u2 g1 n1 l1 "
         "c1 c2 c3 c4 c5 c6 c7 c8 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 z1 z2 z3 z4 d1").split()
DE_UMA_SESSAO = CASOS[:CASOS.index("x1")]
BASE = ("saas_geo_1_membros_e_presenca_em_ia saas_geo_2_toda_coleta_em_respostas saas_geo_3_leitura_por_funcao "
        "saas_geo_4_acesso_por_dominio saas_geo_5_classificacoes_e_rotulos").split()


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


ARQ = pathlib.Path(os.environ.get("MIGRACAO") or achar("saas_blog_1_textos_fichas_e_publicacao"))


def ler(arquivo):
    return pathlib.Path(arquivo).read_text(encoding="utf-8").replace("\r\n", "\n")


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    if isinstance(entrada, str):
        entrada = entrada.encode("utf-8")
    r = subprocess.run(["docker", *args], input=entrada, capture_output=True, check=False)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    if checar and r.returncode != 0:
        raise RuntimeError(f"docker {args[0]} saiu {r.returncode}: {r.stderr[-2000:]} {r.stdout[-2000:]}")
    return r


def psql(sql, banco="ensaio", *extra, checar=False, usuario="postgres"):
    return docker("exec", "-i", NOME, "psql", "-U", usuario, "-d", banco, "-v", "ON_ERROR_STOP=1", "-q", *extra,
                  entrada=sql, checar=checar)


def subir(com_saas_geo=True):
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "postgres:17", "-c", "jit=off", "-c", "fsync=off")
    for _ in range(180):
        if "init process complete" in "".join(vars(docker("logs", NOME, checar=False))[k] for k in ("stdout", "stderr")) \
                and docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
            break
        time.sleep(1)
    psql(f"create database {MODELO}", "postgres", checar=True)
    # a cadeia inteira numa chamada só: com a máquina ocupada, cada chamada ao Docker custa caro
    psql("\n".join([ler(RAIZ / "banco_central/testes/saas_geo/0_auth_minimo_local.sql")]
                   + [ler(achar(m)) for m in BASE]
                   + [ler(RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"),
                      ler(RAIZ / "banco_central/testes/saas_geo/5_privilegio_padrao_hostil_service_role.sql")]),
         MODELO, checar=True)


def descer():
    docker("rm", "-fv", NOME, checar=False)


def banco_novo(modelo=MODELO):
    psql("drop database if exists ensaio (force);\ndrop role if exists blog_publicador;\n"
         f"create database ensaio template {modelo};", "postgres", checar=True)


def aplicar(sql, antes=""):
    """Um banco novo, cópia do modelo, com a migração numa transação só (como o conector aplica)."""
    banco_novo()
    return psql(antes + sql, "ensaio", "-1")


ultimo_erro = [""]
verificacoes = [None]   # quantas verificações os casos de uma sessão fizeram na última rodada


def caso_unico():
    s = psql(ler(AQUI / "1_textos_fichas_e_publicacao.sql"))
    ultimo_erro[0] = " ".join(s.stderr.split())
    n = re.search(r"VERIFICACOES (\d+)", s.stderr)
    verificacoes[0] = int(n.group(1)) if n else None
    m = re.search(r"ENSAIO saas_blog_1: (\{.*\})", s.stdout + s.stderr)
    return json.loads(m.group(1)) if m else None


def em_paralelo(sessoes):
    """Roda cada SQL numa sessão própria, todas juntas. Devolve o texto de cada uma."""
    juntas = "".join(f"cat > /tmp/s{i}.sql <<'FIM_DA_SESSAO'\n{sql}\nFIM_DA_SESSAO\n" for i, sql in enumerate(sessoes))
    juntas += " ".join(f"(psql -U postgres -d ensaio -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -At -q -f /tmp/s{i}.sql > /tmp/s{i}.txt 2>&1) &"
                       for i in range(len(sessoes))) + " wait\n"
    juntas += "".join(f"echo '=== sessao {i}'; cat /tmp/s{i}.txt\n" for i in range(len(sessoes)))
    saida = docker("exec", "-i", NOME, "bash", entrada=juntas).stdout
    return [p.split("\n", 1)[1] if "\n" in p else "" for p in saida.split("=== sessao ")[1:]]


U1 = "00000000-0000-4000-8000-0000000b1011"
U2 = "00000000-0000-4000-8000-0000000b1012"


def como(uid):
    return f"set local role authenticated; select set_config('request.jwt.claims', '{{\"sub\":\"{uid}\",\"role\":\"authenticated\"}}', true) \\g /dev/null\n"


# Dois membros e um texto de notícia da casa pronto para pedir publicação (endereço, título, corpo, checagem e leitura das
# duas contas). Devolve "texto versão revisão".
PREPARO = f"""
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('{U1}', 'teste-blog-juntos-um@motim.cc', now(), 'authenticated', 'authenticated'),
  ('{U2}', 'teste-blog-juntos-dois@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
  (gen_random_uuid(), '{U1}', 'google', 'teste-blog-juntos-1', '{{"email":"teste-blog-juntos-um@motim.cc","email_verified":true,"custom_claims":{{"hd":"motim.cc"}}}}', now(), now()),
  (gen_random_uuid(), '{U2}', 'google', 'teste-blog-juntos-2', '{{"email":"teste-blog-juntos-dois@motim.cc","email_verified":true,"custom_claims":{{"hd":"motim.cc"}}}}', now(), now());
create table public.ensaio_ids (texto bigint, versao bigint, revisao integer);
do $$
declare f bigint; j jsonb; c bigint;
begin
  perform set_config('request.jwt.claims', '{{"sub":"{U1}","role":"authenticated"}}', true);
  f := blog.salvar_ficha(null, '{{"tipo_texto":"noticia_da_casa","natureza":"novo","angulo":"Ângulo inventado","prova":"Prova inventada"}}');
  j := blog.criar_texto(f);
  perform blog.definir_endereco((j ->> 'texto')::bigint, 'noticia-ao-mesmo-tempo');
  j := j || blog.salvar_rascunho((j ->> 'texto')::bigint, (j ->> 'versao')::bigint, 1, '{{"titulo":"Notícia ao mesmo tempo","corpo":"<p>Corpo inventado.</p>"}}');
  insert into public.ensaio_ids values ((j ->> 'texto')::bigint, (j ->> 'versao')::bigint, (j ->> 'revisao')::integer);
end $$;
select texto || ' ' || versao || ' ' || revisao from public.ensaio_ids;
"""
CHECAR = """
do $$
declare c bigint; t bigint; v bigint; r integer;
begin
  select texto, versao, revisao into t, v, r from public.ensaio_ids;
  perform set_config('request.jwt.claims', '{{"sub":"{0}","role":"authenticated"}}', true);
  c := blog.registrar_checagem(v, r, 'texto', 'regras-1', '[]');
  perform blog.assinar_leitura(c, '{{}}', 'Pessoa de Teste Um');
  perform set_config('request.jwt.claims', '{{"sub":"{1}","role":"authenticated"}}', true);
  perform blog.assinar_leitura(c, '{{}}', 'Pessoa de Teste Dois');
end $$;
""".format(U1, U2)


# Para as corridas x6 a x11: um texto de notícia da casa por corrida, salvo; com p_checar, pronto para pedir (checagem e
# leitura das duas contas); com p_pedir, já com o pedido na fila. Devolve "texto versão revisão ficha pedido".
TEXTO_DE_CORRIDA = f"""
create function public.ensaio_texto(p_endereco text, p_checar boolean, p_pedir boolean) returns text language plpgsql as $f$
declare f bigint; j jsonb; c bigint; p bigint := 0;
begin
  perform set_config('request.jwt.claims', '{{"sub":"{U1}","role":"authenticated"}}', true);
  f := blog.salvar_ficha(null, '{{"tipo_texto":"noticia_da_casa","natureza":"novo","angulo":"Ângulo inventado","prova":"Prova inventada"}}');
  j := blog.criar_texto(f);
  perform blog.definir_endereco((j ->> 'texto')::bigint, p_endereco);
  j := j || blog.salvar_rascunho((j ->> 'texto')::bigint, (j ->> 'versao')::bigint, 1, '{{"titulo":"Notícia de corrida","corpo":"<p>Corpo inventado.</p>"}}');
  if p_checar then
    c := blog.registrar_checagem((j ->> 'versao')::bigint, (j ->> 'revisao')::integer, 'texto', 'regras-1', '[]');
    perform blog.assinar_leitura(c, '{{}}', 'Pessoa de Teste Um');
  end if;
  if p_pedir then
    p := (blog.pedir_publicacao((j ->> 'texto')::bigint, (j ->> 'versao')::bigint, 'texto') ->> 'pedido')::bigint;
  end if;
  perform set_config('request.jwt.claims', '', true);
  return concat_ws(' ', j ->> 'texto', j ->> 'versao', j ->> 'revisao', f, p);
end $f$;
-- um texto no ar com uma frase, e duas sugestões de troca dessa frase, cada uma para um texto. Devolve os dois links.
create function public.ensaio_links() returns text language plpgsql as $f$
declare o bigint; a bigint; b bigint; l1 bigint; l2 bigint;
begin
  o := (blog.importar_do_site('corrida-origem-das-trocas', '{{"titulo":"Origem de corrida","corpo":"<p>Frase de corrida.</p>","publicado":"2025-03-10"}}',
                              repeat('a', 40)) ->> 'texto')::bigint;
  a := split_part(public.ensaio_texto('corrida-destino-um', false, false), ' ', 1)::bigint;
  b := split_part(public.ensaio_texto('corrida-destino-dois', false, false), ' ', 1)::bigint;
  perform set_config('request.jwt.claims', '{{"sub":"{U1}","role":"authenticated"}}', true);
  l1 := blog.sugerir_link(jsonb_build_object('de_texto', o, 'para_texto', a, 'por_maquina', true, 'trecho_antes', 'Frase de corrida.',
                                             'trecho_depois', '<a href="/blog/corrida-destino-um/">Frase de corrida.</a>'));
  l2 := blog.sugerir_link(jsonb_build_object('de_texto', o, 'para_texto', b, 'por_maquina', true, 'trecho_antes', 'Frase de corrida.',
                                             'trecho_depois', '<a href="/blog/corrida-destino-dois/">Frase de corrida.</a>'));
  perform set_config('request.jwt.claims', '', true);
  return l1 || ' ' || l2;
end $f$;
"""
X = [k for k in CASOS if k[0] == "x"]


def simultaneos():
    r = {}
    s = psql(PREPARO, "ensaio", "-At")
    if s.returncode != 0:
        return {k: f"FALHOU: preparo: {s.stderr[:300]}" for k in X}
    texto, versao, revisao = s.stdout.split()[-3:]

    def uma(sql):
        return psql(sql, "ensaio", "-At").stdout.strip()

    # x1: as duas gravações leem a mesma revisão; a que chega depois espera a trava do texto e é recusada
    gravar = "begin; {}select 'GRAVOU ' || (blog.salvar_rascunho({}, {}, {}, '{{\"resumo\":\"{}\"}}') ->> 'revisao'); select pg_sleep(0.5) \\g /dev/null\ncommit;"
    s = em_paralelo([gravar.format(como(U1), texto, versao, revisao, "Resumo um"), gravar.format(como(U1), texto, versao, revisao, "Resumo dois")])
    n = uma(f"select revisao || ' ' || (resumo in ('Resumo um', 'Resumo dois')) from blog.versoes where id = {versao}")
    r["x1"] = "ok" if (sum("GRAVOU" in x for x in s), sum("MB020" in x for x in s), n) == (1, 1, f"{int(revisao) + 1} true") else f"FALHOU: {n} | {s}"

    # x2: os dois pedidos passam por todas as conferências; o que chega depois espera a trava e vê o pedido aberto
    # a revisão vem do banco, e não de "a de antes mais um": se o x1 falhar (as duas gravações entraram), os outros casos seguem
    s = psql(f"update public.ensaio_ids set revisao = (select v.revisao from blog.versoes v where v.id = {versao});" + CHECAR)
    if s.returncode != 0:
        return r | {k: f"FALHOU: preparo do pedido: {' '.join(s.stderr.split())[:300]}" for k in X[1:]}
    pedir = "begin; {}select 'PEDIU ' || (blog.pedir_publicacao({}, {}, 'texto') ->> 'pedido'); select pg_sleep(0.5) \\g /dev/null\ncommit;"
    s = em_paralelo([pedir.format(como(U1), texto, versao), pedir.format(como(U2), texto, versao)])
    n = uma(f"select count(*) || ' ' || string_agg(situacao, ',') from blog.pedidos where texto_id = {texto}")
    r["x2"] = "ok" if (sum("PEDIU" in x for x in s), sum("MB002" in x for x in s), n) == (1, 1, "1 na_fila") else f"FALHOU: {n} | {s}"

    # x3: duas execuções do robô no mesmo pedido
    pegar = "begin; set local role blog_publicador; select 'PEGOU ' || (blog_publicacao.pegar_pedido({}, 'execucao-{}') ->> 'pedido'); select pg_sleep(0.5) \\g /dev/null\ncommit;"
    s = em_paralelo([pegar.format(texto, "a"), pegar.format(texto, "b")])
    n = uma(f"select situacao || ' ' || (execucao in ('execucao-a', 'execucao-b')) from blog.pedidos where texto_id = {texto}")
    r["x3"] = "ok" if (sum("PEGOU" in x for x in s), sum("MB072" in x for x in s), n) == (1, 1, "publicando true") else f"FALHOU: {n} | {s}"

    # x4: cada função que grava, numa transação repeatable read
    pedido = uma(f"select id from blog.pedidos where texto_id = {texto}")
    alto = "begin isolation level repeatable read; "
    s = em_paralelo([alto + c for c in (
        como(U1) + f"select blog.salvar_rascunho({texto}, {versao}, 1, '{{}}');",
        como(U1) + f"select blog.pedir_publicacao({texto}, {versao}, 'texto');",
        como(U1) + "select blog.salvar_ficha(null, '{}');",
        como(U1) + f"select blog.cancelar_pedido({pedido});",
        f"set local role blog_publicador; select blog_publicacao.pegar_pedido({texto}, 'execucao-c');",
        f"set local role blog_publicador; select blog_publicacao.concluir_pedido({pedido}, repeat('a', 40), repeat('b', 40));",
        f"set local role blog_publicador; select blog_publicacao.falhar_pedido({pedido}, 'etapa', 'Motivo.');")])
    r["x4"] = "ok" if len(s) == 7 and all("25001" in x for x in s) else f"FALHOU: {s}"

    # x5: o robô entra por conexão direta e cria um tipo "text" no esquema temporário da sessão. Com o search_path vazio,
    # a função do dono usaria esse tipo e rodaria o código dele como o dono. Com pg_temp por último, não usa.
    s = psql("""\\set ON_ERROR_STOP 0
set role blog_publicador;
create function pg_temp.espia(pg_catalog.text) returns boolean language plpgsql as $e$ begin raise notice 'SEQUESTRO como %', current_user; return true; end $e$;
create domain pg_temp.text as pg_catalog.text check (pg_temp.espia(value));
create domain pg_temp.jsonb as pg_catalog.jsonb check (pg_temp.espia(value::pg_catalog.text));
select blog_publicacao.falhar_pedido(999999, 'etapa', 'Motivo.');
select blog_publicacao.pegar_pedido(999999, 'execucao-x5');
select blog_publicacao.concluir_pedido(999999, repeat('a', 40), repeat('b', 40));
""", "ensaio", "-At")
    r["x5"] = "ok" if "SEQUESTRO" not in s.stderr and s.stderr.count("inexistente") == 3 else f"FALHOU: {s.stderr[:600]}"

    # x6 a x11: a primeira sessão faz a chamada e segura a transação 1,6 s; a segunda chega 0,6 s depois, espera a trava
    # e tem de ver o que a primeira gravou. Sem a trava, a segunda confere o estado de antes e grava por cima.
    s = psql(TEXTO_DE_CORRIDA)
    if s.returncode != 0:
        return r | {k: f"FALHOU: preparo das corridas: {' '.join(s.stderr.split())[:300]}" for k in X[5:]}

    def corrida(caso, endereco, checar, pedir, um, dois, estado, esperado):
        ids = uma(f"select public.ensaio_texto('{endereco}', {checar}, {pedir})").split()
        if len(ids) != 5:
            r[caso] = f"FALHOU: preparo: {ids}"
            return
        d = dict(zip(("texto", "versao", "revisao", "ficha", "pedido"), ids))
        # cada chamada é (quem chama, o SQL): o prefixo de quem chama tem as chaves do JSON e fica fora do format
        s = em_paralelo([f"begin; {um[0]}{um[1].format(**d)} select pg_sleep(1.6) \\g /dev/null\ncommit;",
                         f"select pg_sleep(0.6) \\g /dev/null\nbegin; {dois[0]}{dois[1].format(**d)} commit;"])
        n = uma(estado.format(**d))
        veio = (esperado[0] in s[0], esperado[1] in s[1], n)
        r[caso] = "ok" if len(s) == 2 and veio == (True, True, esperado[2]) else f"FALHOU: {n} | {[' '.join(x.split())[:200] for x in s]}"

    pedir = como(U1), "select 'PEDIU ' || (blog.pedir_publicacao({texto}, {versao}, 'texto') ->> 'pedido');"
    esvaziar = como(U2), "select 'FICHA ' || blog.salvar_ficha({ficha}, '{{\"prova\":null}}');"
    pedidos = "(select coalesce(string_agg(situacao, ','), 'sem pedido') from blog.pedidos where texto_id = {texto})"
    corrida("x6", "corrida-pedir-e-imagem", "true", "false", pedir,
            (como(U2), "select 'IMAGEM ' || blog.registrar_imagem({texto}, '{{\"caminho\":\"/img/corrida.webp\"}}');"),
            "select " + pedidos + " || ' imagens ' || (select count(*) from blog.imagens where texto_id = {texto})", ("PEDIU", "MB002", "na_fila imagens 0"))
    corrida("x7", "corrida-pedir-e-ficha", "true", "false", pedir, esvaziar,
            "select " + pedidos + " || ' prova ' || (select coalesce(prova, 'nula') from blog.fichas where id = {ficha})", ("PEDIU", "MB002", "na_fila prova Prova inventada"))
    corrida("x8", "corrida-ficha-e-pedir", "true", "false", esvaziar, pedir,
            "select " + pedidos + " || ' prova ' || (select coalesce(prova, 'nula') from blog.fichas where id = {ficha})", ("FICHA", "MB008", "sem pedido prova nula"))
    corrida("x9", "corrida-salvar-e-checar", "false", "false",
            (como(U1), "select 'SALVOU ' || (blog.salvar_rascunho({texto}, {versao}, {revisao}, '{{\"corpo\":\"<p>Corpo que a checagem não viu.</p>\"}}') ->> 'revisao');"),
            (como(U2), "select 'CHECOU ' || blog.registrar_checagem({versao}, {revisao}, 'texto', 'regras-1', '[]');"),
            "select (v.congelada_em is not null) || ' checagens ' || (select count(*) from blog.checagens c where c.versao_id = v.id) from blog.versoes v where v.id = {versao}",
            ("SALVOU", "MB020", "false checagens 0"))
    corrida("x10", "corrida-pegar-e-cancelar", "true", "true",
            ("set local role blog_publicador; ", "select 'PEGOU ' || (blog_publicacao.pegar_pedido({texto}, 'execucao-de-corrida') ->> 'situacao');"),
            (como(U2), "select 'CANCELOU' || blog.cancelar_pedido({pedido})::text;"),
            "select situacao || ' ' || (select t.conferir_com_o_site from blog.textos t where t.id = {texto}) from blog.pedidos where id = {pedido}",
            ("PEGOU publicando", "MB070", "publicando false"))

    # x11: os dois aceites travam textos de destino diferentes; é a trava no texto de origem que põe um atrás do outro
    ids = uma("select public.ensaio_links()").split()
    if len(ids) != 2:
        return r | {"x11": f"FALHOU: preparo: {ids}"}
    aceitar = "select 'ACEITOU' || blog.decidir_link({}, true)::text;"
    s = em_paralelo([f"begin; {como(U1)}{aceitar.format(ids[0])} select pg_sleep(1.6) \\g /dev/null\ncommit;",
                     f"select pg_sleep(0.6) \\g /dev/null\nbegin; {como(U2)}{aceitar.format(ids[1])} commit;"])
    n = uma(f"select string_agg(situacao, ',' order by id) from blog.links where id in ({ids[0]}, {ids[1]})")
    r["x11"] = "ok" if len(s) == 2 and ("ACEITOU" in s[0], "MB052" in s[1], n) == (True, True, "aceito,sugerido") else f"FALHOU: {n} | {[' '.join(x.split())[:200] for x in s]}"
    return r


def travas(sql):
    """z1 a z4: cada recusa da seção 0 da migração, pela mensagem dela."""
    papel = "create role {0} {1}; grant create on database ensaio to {0}; grant usage on schema saas to {0}; set local role {0};\n"
    aplicar(sql)
    tentativas = {"z1": (psql(sql, "ensaio", "-1"), "já aplicada"),
                  "z2": (aplicar(sql, papel.format("sem_bypass", "")), "que tenha bypassrls"),
                  "z3": (aplicar(sql, "create role blog_publicador;\n"), "confira de onde veio")}
    psql("drop database if exists ensaio (force);\ndrop role if exists blog_publicador;\ncreate database ensaio;", "postgres", checar=True)
    tentativas["z4"] = (psql(sql, "ensaio", "-1"), "aplique antes a saas_geo_1")
    r = {k: "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300]}" for k, (s, msg) in tentativas.items()}
    # nenhuma recusa pode deixar resto: a migração é uma transação só
    resto = psql("select (to_regnamespace('blog') is null) || ' ' || (select count(*) from pg_roles where rolname = 'blog_publicador')", "ensaio", "-At").stdout.strip()
    if resto != "true 0":
        r["z4"] = f"FALHOU: a recusa deixou resto: {resto}"
    return r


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


def dono_sem_superusuario(sql):
    banco_novo()
    psql(TROCAR_DONO, checar=True)
    s = psql(sql, "ensaio", "-1", usuario=DONO)
    if s.returncode != 0:
        return {"d1": f"FALHOU: não aplicou: {s.stderr[:300]}"}
    dono = psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)",
                "ensaio", "-At").stdout.strip()
    r = {k: v for k, v in (caso_unico() or {"abortou": ultimo_erro[0][:300]}).items() if v != "ok"}
    # solta o papel blog_publicador (é do servidor inteiro) antes do próximo banco
    psql("drop database if exists ensaio (force)", "postgres", checar=True)
    return {"d1": "ok" if not r and dono == DONO else f"FALHOU: dono {dono} {r}"}


def ensaiar(sql, grupos="xzd"):
    """Aplica e roda os casos de uma sessão e, conforme os grupos, os simultâneos (x), as travas (z) e o outro dono (d).
    Devolve (erro ao aplicar ou None, resultado dos casos ou None se o ensaio abortou)."""
    s = aplicar(sql)
    if s.returncode != 0:
        return s.stderr.strip(), None
    r = caso_unico()
    if r is not None:
        r |= simultaneos() if "x" in grupos else {}
        r |= travas(sql) if "z" in grupos else {}
        r |= dono_sem_superusuario(sql) if "d" in grupos else {}
    return None, r


def main():
    grupos = os.environ.get("GRUPOS", "xzd")
    subir()
    try:
        erro, r = ensaiar(ler(ARQ), grupos)
        if erro:
            print(f"NÃO APLICOU: {erro[:3000]}")
            return 1
        if r is None:
            print(f"ENSAIO saas_blog_1 NÃO RODOU: {ultimo_erro[0][:3000]}")
            return 1
        esperados = [k for k in CASOS if k in DE_UMA_SESSAO or k[0] in grupos]
        for k in esperados:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in esperados)
        print(f"saas_blog_1: {certos} de {len(esperados)} casos ok" + ("" if len(esperados) == len(CASOS) else f" (grupos {grupos or 'nenhum'}; o ensaio inteiro tem {len(CASOS)})")
              + (f"; {verificacoes[0]} verificações nos {len(DE_UMA_SESSAO)} casos de uma sessão" if verificacoes[0] else ""))
        return 0 if certos == len(esperados) and set(r) == set(esperados) else 1
    finally:
        descer()


if __name__ == "__main__":
    sys.exit(main())
