"""Ensaio da carga dos textos antigos do blog (cargas/blog/monta_carga.py) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/ensaio_carga.py
Aplica a saas_blog_1 com um dono sem superusuário, como o postgres do Supabase, e roda com ele a carga montada de um site
inventado (um repositório git de três posts, criado na hora):
  - k1: os três entram no ar, sem ficha, com cada campo igual ao do arquivo e o sha do git; campo vazio vira nulo;
  - k2: a mesma carga de novo não muda nada;
  - k3: a conta do time abre e salva o texto sem mexer: o banco vê o mesmo conteúdo do que está no ar. Com uma mudança,
    vê outro. A carga de novo não toca no rascunho;
  - k4: um dos endereços já é de um rascunho do editor: a carga para, e nenhum dos outros textos entra.
    A tabela do fim, rodada sozinha, diz quem não está no banco;
  - k5: o arquivo mudou no site depois da carga: o texto fica como está, e a saída diz "diferente do site";
  - k6: o banco grava um texto diferente do que veio (gatilho posto só para o caso): a carga para, e nada entra;
  - k7: a conta do time não consegue rodar a carga (42501), e nada entra;
  - k8: um dos endereços é de um texto do editor que já foi ao ar: ele fica como está, e a carga não para.
SITE=<clone do motim-site> acrescenta o r1: todos os posts de verdade, lidos de volta e comparados fora do banco.
Sai 0 só se todos os casos derem "ok". Só conta e endereço saem na tela; texto, não.
"""

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile

AQUI = pathlib.Path(__file__).resolve().parent


def carregar(nome, arquivo):
    m = importlib.util.module_from_spec(importlib.util.spec_from_file_location(nome, arquivo))
    sys.modules[nome] = m
    m.__spec__.loader.exec_module(m)
    return m


e1 = carregar("ensaio_1", AQUI / "ensaio_1.py")
monta = carregar("monta_carga", AQUI.parents[1] / "cargas/blog/monta_carga.py")
CONTA = "00000000-0000-4000-8000-0000000b7001"
COMUM = {"titulo": "Título com acento, “aspas” e R$ 1", "tituloSeo": "Título", "descricao": "Descrição", "imagem": "", "publicado": "2025-03-10",
         "atualizado": "", "grupo": "grupo-de-teste", "guia": "guia-de-teste", "servico": "/servico-de-teste/",
         "corpo": "<p>Primeiro  parágrafo\u00a0com 100% $1 e :variavel.</p>\n<p>It''s \\n 'aspas' $$ &amp; 😀</p>\n"}
POSTS = {"antigo-um": COMUM, "antigo-dois": COMUM | {"titulo": " Com espaço na ponta ", "atualizado": "2026-04-17", "imagem": "/img/capa.webp"},
         "antigo-tres": COMUM | {"hora": "09:30", "resumo": "Resumo", "imagemDescricao": "Capa", "faq": [{"pergunta": "Pergunta?", "resposta": "Resposta"}]}}


def site_inventado(pasta, posts):
    (pasta / monta.PASTA).mkdir(parents=True, exist_ok=True)
    for endereco, post in posts.items():
        (pasta / monta.PASTA / f"{endereco}.json").write_bytes((json.dumps(post, ensure_ascii=False, indent=2) + "\n").encode())
    for args in (["init", "-q"], ["config", "core.autocrlf", "false"], ["add", "."],
                 ["-c", "user.name=ensaio", "-c", "user.email=ensaio@exemplo.test", "commit", "-q", "-m", "posts"]):
        subprocess.run(["git", "-C", str(pasta), *args], check=True, capture_output=True)


def montar(site, ref="HEAD"):
    """Os arquivos SQL da carga, pela linha de comando de verdade."""
    with tempfile.TemporaryDirectory() as t, contextlib.redirect_stdout(io.StringIO()):
        saida = pathlib.Path(t) / "saida"
        if monta.principal(["--site", str(site), "--todos", "--commit", ref, "--saida", str(saida)]) != 0:
            raise RuntimeError("a carga não foi montada")
        return [a.read_bytes().decode("utf-8") for a in sorted(saida.glob("*.sql"))]


def psql(sql, usuario=e1.DONO):
    return e1.psql(sql, "ensaio", "-At", usuario=usuario)


def uma(sql):
    r = psql(sql)
    return r.stdout.strip() if r.returncode == 0 else f"ERRO {r.stderr.strip()[:300]}"


def conta(sql):
    """Roda como a conta do time e devolve o último resultado."""
    r = psql(f"begin; select set_config('request.jwt.claims', '{{\"sub\":\"{CONTA}\",\"role\":\"authenticated\"}}', true) \\g /dev/null\n"
             f"set local role authenticated; {sql} commit;", "postgres")
    return r.stdout.strip() if r.returncode == 0 else f"ERRO {r.stderr.strip()[:300]}"


def banco():
    e1.banco_novo()
    e1.psql(e1.TROCAR_DONO, checar=True)
    r = e1.psql(e1.ler(e1.ARQ), "ensaio", "-1", usuario=e1.DONO)
    if r.returncode != 0:
        raise RuntimeError(f"a migração não aplicou: {r.stderr[:500]}")
    e1.psql(f"""insert into auth.users (id, email, email_confirmed_at, aud, role) values ('{CONTA}', 'teste-carga@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values (gen_random_uuid(), '{CONTA}', 'google', 'teste-carga',
  '{{"email":"teste-carga@motim.cc","email_verified":true,"custom_claims":{{"hd":"motim.cc"}}}}', now(), now());""", checar=True)


TUDO = "select md5(coalesce(string_agg(x, '|' order by x), '')) from (select t::text x from blog.textos t union all select v::text from blog.versoes v union all select r::text from blog.registro r) y"
QUANTOS = "select count(*) || ' ' || (select count(*) from blog.versoes) from blog.textos"
NO_BANCO = """select jsonb_object_agg(t.endereco, jsonb_build_object('sha', t.arquivo_sha, 'fica', t.situacao || ' ' || t.origem || ' ' || (t.versao_atual_id = t.versao_no_ar_id) || ' '
  || (v.congelada_em is not null) || ' ' || not exists (select 1 from blog.fichas f where f.texto_id = t.id), 'post', to_jsonb(v) || to_jsonb(t))) from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id"""


def diferencas(site, ref="HEAD"):
    """Compara, fora do banco, o que ficou nele com os arquivos do site. Devolve (quantos leu, o que não bate)."""
    _, posts = monta.ler_site(site, ref)
    lidos, ruins = json.loads(uma(NO_BANCO)), []
    for endereco, (sha, bruto) in posts.items():
        post, b = json.loads(bruto.decode("utf-8")), lidos.pop(endereco, None)
        if b is None or b["sha"] != sha or b["fica"] != "no_ar site true true true":
            ruins.append(endereco)
        ruins += [f"{endereco}.{k}" for k, no_banco in monta.CAMPOS.items() if b and (post.get(k) or None) != b["post"][no_banco]]
    return len(posts), ruins + [f"{k} a mais" for k in lidos]


def casos(site, sqls):
    r = {}
    sql, = sqls

    banco()
    s = psql(sql)
    n, ruins = diferencas(site)
    r["k1"] = "ok" if s.returncode == 0 and n == 3 and not ruins and s.stdout.count("|no_ar|igual ao site") == 3 else f"FALHOU: {ruins} {s.stderr[:300]} {s.stdout[:300]}"

    antes = uma(TUDO)
    s = psql(sql)
    r["k2"] = "ok" if s.returncode == 0 and uma(TUDO) == antes else f"FALHOU: {s.stderr[:300]}"

    abrir = "select t.id as t, v.id as v, v.revisao as rev from blog.textos t join blog.versoes v on v.id = t.versao_atual_id where t.endereco = 'antigo-um' \\gset\n"
    como = f"\\set ON_ERROR_STOP 1\n{abrir}set role authenticated; select set_config('request.jwt.claims', '{{\"sub\":\"{CONTA}\",\"role\":\"authenticated\"}}', false) \\g /dev/null\n"
    salvar = ("select blog.salvar_rascunho(:t, :v, :rev, (select {} from (select blog.ler_texto(:t) -> 'versao' j) y)) \\g /dev/null\nreset role;\n"
              "select a.id <> n.id, a.conteudo_sha256 = n.conteudo_sha256 from blog.textos t join blog.versoes a on a.id = t.versao_atual_id "
              "join blog.versoes n on n.id = t.versao_no_ar_id where t.id = :t;")
    tela = ", ".join(f"'{k}', j -> '{k}'" for k in monta.CAMPOS.values() if k not in ("publicado", "atualizado", "hora"))
    igual = psql(como + salvar.format(f"jsonb_build_object({tela})"), "postgres")
    outro = psql(como + salvar.format("jsonb_build_object('corpo', '<p>Outro.</p>')"), "postgres")
    antes = uma(TUDO)
    s = psql(sql)
    r["k3"] = "ok" if (igual.stdout.strip(), outro.stdout.strip()) == ("t|t", "t|f") and s.returncode == 0 and uma(TUDO) == antes \
        else f"FALHOU: {igual.stdout!r} {igual.stderr[:300]} {outro.stdout!r} {outro.stderr[:300]} {s.stderr[:200]}"

    banco()
    f = conta("select blog.salvar_ficha(null, '{\"tipo_texto\":\"noticia_da_casa\",\"natureza\":\"novo\",\"angulo\":\"a\",\"prova\":\"p\"}');")
    t = conta(f"select blog.criar_texto({f}) ->> 'texto';")
    conta(f"select blog.definir_endereco({t}, 'antigo-tres');")
    s = psql(sql)
    fim = psql(sql[sql.rindex("select e ->> 0"):]).stdout
    r["k4"] = "ok" if s.returncode != 0 and "antigo-tres" in s.stderr and uma(QUANTOS) == "1 1" and fim.count("|não está no banco") == 2 \
        and "|rascunho|diferente do site" in fim else f"FALHOU: {f} {t} {uma(QUANTOS)} {s.stderr[:300]} {fim[:300]}"

    banco()
    psql(sql)
    antes = uma(TUDO)
    s = psql(sql.replace(monta.ler_site(site, "HEAD")[1]["antigo-dois"][0], "d" * 40))
    r["k5"] = "ok" if uma(TUDO) == antes and "|no_ar|diferente do site" in s.stdout and s.stdout.count("|igual ao site") == 2 else f"FALHOU: {s.stdout[:300]} {s.stderr[:300]}"

    banco()
    psql("create function public.estraga() returns trigger language plpgsql as $$ begin new.titulo := btrim(new.titulo); return new; end $$;\n"
         "create trigger a_estraga before insert on blog.versoes for each row execute function public.estraga();")
    s = psql(sql)
    r["k6"] = "ok" if s.returncode != 0 and "diferente do site: antigo-dois" in s.stderr and uma(QUANTOS) == "0 0" else f"FALHOU: {uma(QUANTOS)} {s.stderr[:300]}"

    banco()
    s = conta(sql)
    r["k7"] = "ok" if s.startswith("ERRO") and "permission denied" in s and uma(QUANTOS) == "0 0" else f"FALHOU: {uma(QUANTOS)} {s[:300]}"

    banco()
    psql(sql)
    m = psql("set session_replication_role = replica; update blog.textos set origem = 'saas' where endereco = 'antigo-dois' returning origem || ' ' || situacao;", "postgres")
    antes = uma(TUDO)
    s = psql(sql)
    r["k8"] = "ok" if m.stdout.strip() == "saas no_ar" and s.returncode == 0 and uma(TUDO) == antes else f"FALHOU: {m.stdout} {m.stderr[:200]} {s.stderr[:300]}"
    return r


def main():
    e1.subir()
    try:
        with tempfile.TemporaryDirectory() as t:
            site = pathlib.Path(t)
            site_inventado(site, POSTS)
            r = casos(site, montar(site))
        if os.environ.get("SITE"):
            banco()
            erros = [s.stderr[:300] for s in map(psql, montar(os.environ["SITE"], "origin/main")) if s.returncode != 0]
            n, ruins = diferencas(os.environ["SITE"], "origin/main")
            r["r1"] = f"ok, {n} textos" if not erros and not ruins else f"FALHOU: {erros} {ruins[:20]}"
    finally:
        e1.descer()
    for k, v in r.items():
        print(f"{k}: {v}")
    return 0 if all(v.startswith("ok") for v in r.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
