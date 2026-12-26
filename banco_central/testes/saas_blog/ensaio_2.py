"""Ensaio da saas_blog_2 (MOT-584) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/ensaio_2.py
Monta o banco modelo do ensaio_1.py (auth mínimo, saas_geo_1 a saas_geo_5 e o pior caso de privilégio padrão), soma o
Storage mínimo (0_storage_minimo_local.sql) e aplica a saas_blog_1 num segundo modelo. Cada rodada aplica a saas_blog_2
numa cópia desse segundo modelo, numa transação só, e roda:
  - 2_imagens_e_indice.sql, numa sessão só (casos a1 a b1; o que cada um prova está no topo daquele arquivo);
  - x1: dois robôs gravam o índice ao mesmo tempo, com a tabela vazia: os dois gravam, fica uma linha, e duas no registro;
  - x2: o robô cria os tipos "text" e "jsonb" no esquema temporário da sessão e chama a função dele: os tipos não são
    usados (o search_path da função tem pg_temp por último) e nenhum código dele roda como o dono;
  - x3: numa sessão nova, em que ninguém definiu storage.operation (o valor é nulo, e não vazio), a conta do time não
    inclui no bucket; a mesma sessão, com a operação do envio direto, inclui. Os casos de uma sessão só veem o vazio,
    porque a sessão deles já definiu o valor antes;
  - z1 a z9: as travas da aplicação (aplicar de novo, papel sem bypassrls, sem a saas_blog_1, papel que não é o dono da
    saas_blog_1, banco sem Storage, storage.objects sem RLS, bucket que já existe, banco que não põe letra com acento
    em minúscula, storage.buckets sem RLS). Nenhuma recusa deixa resto: nem tabela, nem função, nem regra, nem bucket;
    e a segunda aplicação (z1) deixa a primeira como estava;
  - d1: os casos de uma sessão com a saas_blog_1 e a saas_blog_2 aplicadas por um dono sem superusuário, como o postgres
    do Supabase. Aqui o dono vira dono também das tabelas do Storage, e no Supabase não é: lá, quem aplica cria regra
    em storage.objects e em storage.buckets por uma permissão própria da plataforma, que este ensaio não tem como montar.
O que este ensaio não prova: nada da API do Storage (tamanho e tipo do arquivo, envio, cópia, link assinado). O s8 imita
o que a API faz no banco em cada caminho (a operação que ela informa e a instrução que ela roda), mas não é a API.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só se todos os casos derem "ok". Todo dado do ensaio é inventado.
"""

import json
import os
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_1 as e1  # noqa: E402

AQUI = pathlib.Path(__file__).resolve().parent
MODELO = e1.MODELO            # sem a saas_blog_1
MODELO_1 = "base_blog_1"      # com a saas_blog_1 aplicada
CASOS = "a1 a2 a3 a4 s1 s2 s3 s4 s5 s6 s7 s8 s9 i1 i2 b1 x1 x2 x3 z1 z2 z3 z4 z5 z6 z7 z8 z9 d1".split()
DE_UMA_SESSAO = CASOS[:CASOS.index("x1")]
ARQ_1 = e1.achar("saas_blog_1_textos_fichas_e_publicacao")
ARQ = pathlib.Path(os.environ.get("MIGRACAO") or e1.achar("saas_blog_2_imagens_e_indice"))
ler, psql = e1.ler, e1.psql


def subir():
    e1.subir()
    psql(ler(AQUI / "0_storage_minimo_local.sql"), MODELO, checar=True)


def descer():
    e1.descer()


def modelo_1():
    """O segundo modelo, com a saas_blog_1 aplicada. O d1 o desfaz (o papel blog_publicador é do servidor inteiro)."""
    if psql(f"select 1 from pg_database where datname = '{MODELO_1}'", "postgres", "-At", checar=True).stdout.strip() == "1":
        return
    psql(f"drop database if exists ensaio (force);\ndrop role if exists blog_publicador;\ncreate database {MODELO_1} template {MODELO};",
         "postgres", checar=True)
    psql(ler(ARQ_1), MODELO_1, "-1", checar=True)


def banco_novo(modelo=MODELO_1):
    psql(f"drop database if exists ensaio (force);\ncreate database ensaio template {modelo};", "postgres", checar=True)


def aplicar(sql, antes="", modelo=MODELO_1):
    """Um banco novo, cópia do modelo, com a migração numa transação só (como o conector aplica)."""
    banco_novo(modelo)
    return psql(antes + sql, "ensaio", "-1")


ultimo_erro = [""]
verificacoes = [None]   # quantas verificações os casos de uma sessão fizeram na última rodada


def caso_unico():
    s = psql(ler(AQUI / "2_imagens_e_indice.sql"))
    ultimo_erro[0] = " ".join(s.stderr.split())
    n = re.search(r"VERIFICACOES (\d+)", s.stderr)
    verificacoes[0] = int(n.group(1)) if n else None
    m = re.search(r"ENSAIO saas_blog_2: (\{.*\})", s.stdout + s.stderr)
    return json.loads(m.group(1)) if m else None


INDICE = '{"rotas":["/blog/texto-de-corrida/"],"posts":[{"slug":"texto-de-corrida","titulo":"Texto de corrida"}]}'


def simultaneos():
    r = {}

    def uma(sql):
        return psql(sql, "ensaio", "-At").stdout.strip()

    # x1: a tabela está vazia, e os dois tentam criar a linha única. Quem chega depois espera a primeira e grava por cima.
    gravar = ("begin; set local role blog_publicador; select 'GRAVOU ' || (blog_publicacao.gravar_indice_do_site('{}'::jsonb, repeat('{}', 40)) ->> 'mudou'); "
              "select pg_sleep(0.5) \\g /dev/null\ncommit;")
    s = e1.em_paralelo([gravar.format(INDICE, "a"), gravar.format(INDICE, "b")])
    n = uma("select count(*) || ' ' || (select count(*) from blog.registro where acao = 'indice_gravado') || ' ' || "
            "bool_and(commit in (repeat('a', 40), repeat('b', 40))) from blog.indice_do_site")
    r["x1"] = "ok" if (sum("GRAVOU true" in x for x in s), n) == (2, "1 2 true") else f"FALHOU: {n} | {[' '.join(x.split())[:200] for x in s]}"

    # x2: o robô entra por conexão direta e cria os tipos no esquema temporário. Com o search_path vazio, a função do
    # dono usaria esses tipos e rodaria o código dele como o dono. Com pg_temp por último, não usa.
    s = psql("""\\set ON_ERROR_STOP 0
set role blog_publicador;
create function pg_temp.espia(pg_catalog.text) returns boolean language plpgsql as $e$ begin raise notice 'SEQUESTRO como %', current_user; return true; end $e$;
create domain pg_temp.text as pg_catalog.text check (pg_temp.espia(value));
create domain pg_temp.jsonb as pg_catalog.jsonb check (pg_temp.espia(value::pg_catalog.text));
select blog_publicacao.gravar_indice_do_site('{}', repeat('a', 40));
select 'GRAVOU ' || (blog_publicacao.gravar_indice_do_site('""" + INDICE + """', repeat('c', 40)) ->> 'mudou');
""", "ensaio", "-At")
    r["x2"] = "ok" if "SEQUESTRO" not in s.stderr and "lista rotas" in s.stderr and "GRAVOU true" in s.stdout else f"FALHOU: {s.stderr[:600]} {s.stdout[:200]}"

    # x3: uma sessão que nunca definiu storage.operation. Nela o valor é nulo; depois de um set_config que vale só na
    # transação, passa a ser vazio, e é isso que os casos de uma sessão veem. Com o nulo, a conta do time não inclui.
    conta, nome = "00000000-0000-4000-8000-0000000b2031", "' || :'t' || '/" + "5" * 64 + ".png"
    s = psql(f"""\\set ON_ERROR_STOP 0
\\set VERBOSITY sqlstate
begin;
insert into auth.users (id, email, email_confirmed_at, aud, role)
  values ('{conta}', 'teste-blog2-x3@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at)
  values (gen_random_uuid(), '{conta}', 'google', 'teste-blog2-x3',
          '{{"email": "teste-blog2-x3@motim.cc", "email_verified": true, "custom_claims": {{"hd": "motim.cc"}}}}', now(), now());
select blog.importar_do_site('texto-da-sessao-nova', jsonb_build_object('titulo', 'Texto da sessão nova', 'corpo', '<p>Corpo de teste.</p>',
                                                                       'publicado', '2025-03-10'), repeat('a', 40)) ->> 'texto' as t \\gset
select 'OPERACAO ' || coalesce(quote_literal(current_setting('storage.operation', true)), 'nula');
select set_config('request.jwt.claims', '{{"sub": "{conta}", "role": "authenticated"}}', true) \\g /dev/null
set local role authenticated;
select 'DO TIME ' || blog.pode_ler_imagem();
select 'FUNCAO ' || blog.pode_incluir_imagem('{nome}');
savepoint antes;
insert into storage.objects (bucket_id, name) values ('blog-imagens', '{nome}') returning 'INCLUIU sem operacao';
rollback to antes;
select set_config('storage.operation', 'storage.object.upload', true) \\g /dev/null
insert into storage.objects (bucket_id, name) values ('blog-imagens', '{nome}') returning 'INCLUIU pelo envio direto';
rollback;
""", "ensaio", "-At")
    veio = [x for x in s.stdout.split("\n") if x.split(" ")[0] in ("OPERACAO", "DO", "FUNCAO", "INCLUIU")]
    certo = ["OPERACAO nula", "DO TIME true", "FUNCAO false", "INCLUIU pelo envio direto"]
    r["x3"] = "ok" if veio == certo and s.stderr.count("42501") == 1 and s.stderr.count("ERROR") == 1 else f"FALHOU: {veio} | {' '.join(s.stderr.split())[:300]}"
    return r


RESTO = ("select (to_regclass('blog.indice_do_site') is null) || ' ' || (to_regprocedure('blog.buscar_no_ar(text, integer)') is null) || ' ' || "
         "(select count(*) from pg_policies where policyname like 'blog%') || ' ' || (select count(*) from storage.buckets where id = 'blog-imagens')")
# o que a aplicação deixa no banco, para comparar antes e depois de uma segunda aplicação recusada
RETRATO = ("select (select count(*) from pg_proc where pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)) || ' funções, ' || "
           "(select count(*) from pg_class where relnamespace = 'blog'::regnamespace and relkind = 'r') || ' tabelas, ' || "
           "(select count(*) from pg_policies where policyname like 'blog%') || ' regras, ' || "
           "(select count(*) from storage.buckets where id = 'blog-imagens') || ' bucket, ' || (select count(*) from blog.indice_do_site) || ' índice'")


def travas(sql):
    """z1 a z9: cada recusa da seção 0 da migração, pela mensagem dela. Nenhuma pode deixar resto: é uma transação só."""
    papel = "create role {0} {1}; grant create on database ensaio to {0}; set local role {0};\n"
    r = {}

    def tenta(caso, antes, mensagem, modelo=MODELO_1, resto="true true 0 0"):
        s = aplicar(sql, antes, modelo)
        veio = psql(RESTO, "ensaio", "-At").stdout.strip()
        r[caso] = "ok" if s.returncode != 0 and mensagem in s.stderr and veio == resto else f"FALHOU: resto {veio}; {' '.join(s.stderr.split())[:300]}"

    aplicar(sql)
    antes = psql(RETRATO, "ensaio", "-At").stdout.strip()
    s = psql(sql, "ensaio", "-1")
    depois = psql(RETRATO, "ensaio", "-At").stdout.strip()
    r["z1"] = "ok" if s.returncode != 0 and "já aplicada" in s.stderr and antes == depois and antes.endswith("9 regras, 1 bucket, 0 índice") \
        else f"FALHOU: antes {antes}; depois {depois}; {' '.join(s.stderr.split())[:300]}"
    tenta("z2", papel.format("sem_bypass", ""), "que tenha bypassrls")
    tenta("z3", "", "aplique antes a saas_blog_1", MODELO)
    tenta("z4", papel.format("outro_dono", "bypassrls"), "o mesmo papel que aplicou a saas_blog_1")
    tenta("z5", "drop schema storage cascade;\n", "o Storage não está neste banco")
    tenta("z6", "alter table storage.objects disable row level security;\n", "storage.objects está sem RLS ligada")
    tenta("z9", "alter table storage.buckets disable row level security;\n", "storage.buckets está sem RLS ligada")
    tenta("z7", "insert into storage.buckets (id, name) values ('blog-imagens', 'blog-imagens');\n", "o bucket blog-imagens já existe")
    # z8: um banco de ordenação C, que só põe em minúscula as letras sem acento. É a primeira trava: basta o banco vazio.
    psql("drop database if exists ensaio (force);\ncreate database ensaio template template0 encoding 'UTF8' locale 'C';", "postgres", checar=True)
    caixa = psql("select lower('Á') = 'Á'", "ensaio", "-At").stdout.strip()
    s = psql(sql, "ensaio", "-1")
    veio = psql("select to_regnamespace('blog') is null", "ensaio", "-At").stdout.strip()
    r["z8"] = "ok" if s.returncode != 0 and "não põe letra com acento em minúscula" in s.stderr and (caixa, veio) == ("t", "t") \
        else f"FALHOU: banco de teste {caixa}, resto {veio}; {' '.join(s.stderr.split())[:300]}"
    return r


def dono_sem_superusuario(sql):
    # o modelo com a saas_blog_1 prende o papel blog_publicador; sem ele, o dono novo aplica as duas do começo
    psql(f"drop database if exists ensaio (force);\ndrop database if exists {MODELO_1} (force);\ndrop role if exists blog_publicador;",
         "postgres", checar=True)
    banco_novo(MODELO)
    psql(e1.TROCAR_DONO, checar=True)
    for nome, texto in (("saas_blog_1", ler(ARQ_1)), ("saas_blog_2", sql)):
        s = psql(texto, "ensaio", "-1", usuario=e1.DONO)
        if s.returncode != 0:
            psql("drop database if exists ensaio (force);\ndrop role if exists blog_publicador;", "postgres", checar=True)
            return {"d1": f"FALHOU: a {nome} não aplicou: {' '.join(s.stderr.split())[:300]}"}
    dono = psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)",
                "ensaio", "-At").stdout.strip()
    r = {k: v for k, v in (caso_unico() or {"abortou": ultimo_erro[0][:300]}).items() if v != "ok"}
    psql("drop database if exists ensaio (force);\ndrop role if exists blog_publicador;", "postgres", checar=True)
    return {"d1": "ok" if not r and dono == e1.DONO else f"FALHOU: dono {dono} {r}"}


def ensaiar(sql, grupos="xzd"):
    """Aplica e roda os casos de uma sessão e, conforme os grupos, os simultâneos (x), as travas (z) e o outro dono (d).
    Devolve (erro ao aplicar ou None, resultado dos casos ou None se o ensaio abortou)."""
    modelo_1()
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
            print(f"ENSAIO saas_blog_2 NÃO RODOU: {ultimo_erro[0][:3000]}")
            return 1
        esperados = [k for k in CASOS if k in DE_UMA_SESSAO or k[0] in grupos]
        for k in esperados:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in esperados)
        print(f"saas_blog_2: {certos} de {len(esperados)} casos ok" + ("" if len(esperados) == len(CASOS) else f" (grupos {grupos or 'nenhum'}; o ensaio inteiro tem {len(CASOS)})")
              + (f"; {verificacoes[0]} verificações nos {len(DE_UMA_SESSAO)} casos de uma sessão" if verificacoes[0] else ""))
        return 0 if certos == len(esperados) and set(r) == set(esperados) else 1
    finally:
        descer()


if __name__ == "__main__":
    sys.exit(main())
