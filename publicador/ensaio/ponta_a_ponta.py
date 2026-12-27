"""O robô da publicação do blog (MOT-584) de ponta a ponta, sem tocar o Supabase, o GitHub nem a prévia.

Uso, da raiz do repositório: python -I -X utf8 publicador/ensaio/ponta_a_ponta.py <clone do motim-site> [docker]
Monta um Postgres 17 descartável com as três migrações do blog e os textos do clone, e uma cópia local do repositório do site.
Uma conta de teste pede três publicações, e o robô de verdade as leva até a cópia, com o papel blog_publicador:
  - um texto novo (notícia da casa), com imagem e com um link que entra num texto antigo;
  - uma correção pequena num texto antigo;
  - uma correção com link para uma página que não existe, que a checagem tem de barrar.
Antes da fila, um texto está com o sha errado no banco, e o robô o acerta. Uma segunda execução, com a fila vazia, não muda nada.
Sem "docker", o site é gerado nesta máquina, com o node_modules do clone. Com "docker", no container que o workflow usa.
Os textos antigos são escolhidos pela forma, na hora: nenhum título nem endereço do site está neste arquivo.
"""

import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zlib

RAIZ = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(RAIZ / "banco_central/testes/saas_blog"))
import ensaio_1 as e1  # noqa: E402
import ensaio_2 as e2  # noqa: E402
import ensaio_3 as e3  # noqa: E402

NOVO = "texto-de-ensaio-do-robo"
CAMPOS = dict(titulo="titulo", tituloSeo="titulo_seo", descricao="descricao", imagem="imagem", capaAlt="imagem_descricao", publicado="publicado",
              hora="hora", atualizado="atualizado", grupo="grupo", corpo="corpo", guia="guia", servico="servico", autor="autor", resumo="resumo", faq="faq")


def git(pasta, *args, checar=True):
    r = subprocess.run(["git", "-c", "core.autocrlf=false", "-c", "core.longpaths=true", "-c", "user.name=ensaio", "-c", "user.email=e@e.test", *args],
                       cwd=pasta, capture_output=True, check=False)
    if checar and r.returncode:
        raise RuntimeError(f"git {args[0]}: {r.stderr.decode('utf-8', 'replace')[-800:]}")
    return r.stdout.decode("utf-8", "replace")


def lit(v):
    return "'" + (v if isinstance(v, str) else json.dumps(v, ensure_ascii=False)).replace("'", "''") + "'"


def png(largura=1200, altura=630):
    def bloco(tipo, dado):
        return len(dado).to_bytes(4, "big") + tipo + dado + zlib.crc32(tipo + dado).to_bytes(4, "big")
    linhas = (b"\0" + b"\x20\x40\xc0" * largura) * altura
    return (b"\x89PNG\r\n\x1a\n" + bloco(b"IHDR", largura.to_bytes(4, "big") + altura.to_bytes(4, "big") + b"\x08\x02\0\0\0")
            + bloco(b"IDAT", zlib.compress(linhas)) + bloco(b"IEND", b""))


def uma(sql):
    return e1.psql(sql, "ensaio", "-At", checar=True).stdout.strip()


def main():
    clone, construtor = pathlib.Path(sys.argv[1]).resolve(), (sys.argv[2:] or ["local"])[0]
    pasta = pathlib.Path(tempfile.mkdtemp(prefix="ponta-"))
    origem = pasta / "origem.git"
    ruins = []

    def conferir(nome, veio, esperado):
        certo = veio == esperado
        print(f"{'ok    ' if certo else 'FALHOU'} {nome}{'' if certo else f': veio {str(veio)[:300]}, esperava {str(esperado)[:300]}'}", flush=True)
        if not certo:
            ruins.append(nome)

    e2.subir()
    try:
        # o repositório do site, com a main do clone e o branch da prévia vazio
        git(pasta, "init", "--quiet", "--bare", "--initial-branch=main", str(origem))
        git(clone, "push", "--quiet", str(origem), "origin/main:refs/heads/main")
        vazio = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
        git(origem, "update-ref", "refs/heads/publicar-previa", git(origem, "commit-tree", vazio, "-m", "prévia vazia").strip())
        antes = git(origem, "rev-parse", "main").strip()
        shas = {m[1]: m[0] for m in re.findall(r"blob ([0-9a-f]+)\tsrc/data/posts/(.+)\.json", git(origem, "ls-tree", "main", "src/data/posts/"))}
        git(origem, "archive", "--output", str(pasta / "posts.tar"), "main", "src/data/posts")
        with tarfile.open(pasta / "posts.tar") as tar:
            posts = {pathlib.PurePosixPath(m.name).stem: json.load(tar.extractfile(m)) for m in tar if m.name.endswith(".json")}
        assert posts.keys() == shas.keys(), "a lista de textos não bate"
        if construtor != "docker":  # o robô reinstala o que não tem a marca do lockfile, e aqui a pasta é do clone
            if (clone / "package-lock.json").read_bytes().replace(b"\r\n", b"\n") != git(origem, "show", "main:package-lock.json").encode():
                raise RuntimeError("rode npm ci no clone do site: o lockfile dele não é o da main")
            (clone / "node_modules/.pronto").write_bytes(git(origem, "show", "main:package-lock.json").encode())

        # o banco com os mesmos textos
        e2.modelo_1()
        a = e2.aplicar(e3.SQL_2 + "\n" + e1.ler(e3.ARQ))
        if a.returncode:
            raise RuntimeError(a.stderr[-900:])
        e1.psql("begin;\n" + "".join(
            f"select blog.importar_do_site({lit(s)}, {lit({CAMPOS[k]: v for k, v in p.items() if v not in ('', [], None)})}, {lit(shas[s])}) \\g /dev/null\n"
            for s, p in posts.items()) + "commit;\nalter role blog_publicador login password 'senha-de-ensaio';", "ensaio", checar=True)

        # escolhe pela forma: um parágrafo só de texto, com uma frase que aparece uma vez no corpo
        simples = [(s, m[1]) for s, p in sorted(posts.items()) for m in [re.search(r"<p>([^<>&]{120,400})</p>", p["corpo"])] if m and p["corpo"].count(m[1]) == 1]
        (de, par), (corrigido, par_c), (barrado, _), (velho, _) = simples[0], simples[1], simples[2], simples[3]
        palavras = " ".join(par.split()[2:6])
        assert posts[de]["corpo"].count(palavras) == 1, "a frase escolhida se repete"
        com_link = f'<a href="/blog/{NOVO}/">{palavras}</a>'
        corpo_corrigido = posts[corrigido]["corpo"].replace(par_c, par_c + " Frase acrescentada no ensaio.")
        imagem = png()
        sha = hashlib.sha256(imagem).hexdigest()
        (pasta / "imagem.png").write_bytes(imagem)
        src = f"/wp-content/uploads/2026/12/imagem-do-ensaio-{sha[:8]}.png"
        modelo = posts[de]
        corpo = ("<p>A casa abriu uma nova frente de trabalho, e este texto de ensaio conta como ela funciona para quem acompanha a rotina da equipe.</p>"
                 f'<h2>O que muda na rotina</h2><p>O time passa a escrever e publicar no mesmo lugar, como mostra <a href="/blog/{de}/">um texto que já está no blog</a>.</p>'
                 f'<p><img src="{src}" alt="Retângulo azul de ensaio" width="1200" height="630"></p><h2>O que segue igual</h2><p>A leitura e a revisão continuam com uma pessoa.</p>')
        campos = dict(titulo="A casa publica pelo próprio sistema", titulo_seo="A casa publica pelo próprio sistema", corpo=corpo, grupo=modelo["grupo"], guia=modelo["guia"],
                      servico=modelo["servico"], descricao="A equipe passa a escrever, conferir e publicar os textos do blog num lugar só. Veja o que muda e o que segue igual na rotina.",
                      imagem=src, imagem_descricao="Retângulo azul de ensaio")
        ficha_img = dict(caminho=src, descricao="Retângulo azul de ensaio", origem_tipo="propria", largura=1200, altura=630, bytes=len(imagem), sha256=sha, tipo_mime="image/png")
        s = e1.psql(e3.APOIO + f"""
insert into auth.users (id, email, email_confirmed_at, aud, role) values ('00000000-0000-4000-8000-0000000b1001', 'teste-blog-um@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values (gen_random_uuid(), '00000000-0000-4000-8000-0000000b1001', 'google', 'teste-blog-1',
  '{{"email": "teste-blog-um@motim.cc", "email_verified": true, "custom_claims": {{"hd": "motim.cc"}}}}', now(), now());
create function pg_temp.tx(e text) returns bigint language sql as $$ select id from blog.textos where endereco = e $$;
select 'novo ' || pg_temp.novo({lit(NOVO)}, 'noticia_da_casa');
select 'imagem ' || pg_temp.m1(format('select blog.registrar_imagem(%s, %L)', pg_temp.tx({lit(NOVO)}), {lit(ficha_img)}));
select 'link ' || pg_temp.m1(format('select blog.decidir_link(%s, true)', pg_temp.link(pg_temp.tx({lit(de)}), pg_temp.tx({lit(NOVO)}), {lit(palavras)}, {lit(com_link)})));
select 'pedido ' || pg_temp.pedir(pg_temp.tx({lit(NOVO)}), 'texto', {lit(campos)});
select 'pedido ' || pg_temp.pedir(pg_temp.tx({lit(barrado)}), 'correcao', {lit(dict(corpo=posts[barrado]["corpo"] + '<p>Veja <a href="/pagina-que-nao-existe/">esta página</a>.</p>'))});
select 'pedido ' || pg_temp.pedir(pg_temp.tx({lit(corrigido)}), 'correcao', {lit(dict(corpo=corpo_corrigido))});
select 'preparo ' || pg_temp.m1('select blog.preparar_publicacao()');
select 'guardar ' || pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)', (select jsonb_agg(jsonb_build_object('id', x ->> 'id', 'caminho', '/object/sign/blog-imagens/' || (x ->> 'objeto') || '?token=' || repeat('Ab1-', 10)))
  from jsonb_array_elements(pg_temp.m1('select blog.preparar_publicacao()')::jsonb -> 'imagens') x)::text));
update blog.textos set arquivo_sha = repeat('0', 40) where endereco = {lit(velho)};
""", "ensaio", "-At", checar=True).stdout
        linhas = [x for x in s.splitlines() if x.strip()]
        conferir("a tela prepara tudo sem erro", [x[:120] for x in linhas if "ERRO" in x or "nao_e_json" in x], [])
        conferir("um link de imagem guardado", linhas[-1], "guardar 1")

        def robo(vez):
            trabalho = pasta / f"trabalho-{vez}"
            trabalho.mkdir()
            passar = [x for v in ("PGHOST", "PGPORT", "PGUSER", "PGPASSWORD", "PGDATABASE", "PGSSLMODE", "PGAPPNAME") for x in ("-e", v)]
            (pasta / "config.json").write_text(json.dumps(dict(
                url="postgresql://blog_publicador:senha-de-ensaio@localhost:5432/ensaio?sslmode=disable", comando=["docker", "exec", "-i", *passar, e1.NOME, "psql"],
                origem=str(origem), trabalho=str(trabalho), storage="https://storage.test", imagem=str(pasta / "imagem.png"), construtor=construtor,
                modulos=None if construtor == "docker" else str(clone / "node_modules"))), encoding="utf-8")
            r = subprocess.run(["node", str(RAIZ / "publicador/ensaio/rodar.mjs"), str(pasta / "config.json")], capture_output=True, check=False)
            log = (r.stdout + r.stderr).decode("utf-8", "replace")
            print("\n".join("    " + x for x in log.splitlines()), flush=True)
            return r.returncode, log

        saiu, log = robo(1)
        conferir("o robô termina verde", saiu, 0)
        for motivo in uma("select concat_ws(' ', 'pedido', id, etapa_falha || ':', motivo_falha) from blog.pedidos where situacao = 'falhou' order by id").splitlines():
            print("    " + motivo, flush=True)  # só aqui: no GitHub o motivo não vai ao log
        conferir("log sem título nem endereço", [x for x in (NOVO, de, corrigido, barrado, velho, campos["titulo"]) if x in log], [])
        ver = lambda e: json.loads(git(origem, "show", f"main:src/data/posts/{e}.json", checar=False) or "{}")  # noqa: E731
        conferir("dois commits na main", git(origem, "rev-list", "--count", f"{antes}..main").strip(), "2")
        conferir("só os arquivos previstos mudaram", sorted(git(origem, "diff", "--name-only", antes, "main").split()),
                 sorted([f"public{src}", *(f"src/data/posts/{x}.json" for x in (NOVO, de, corrigido))]))
        conferir("o texto novo está inteiro", {k: ver(NOVO).get(k) for k in ("titulo", "corpo", "imagem", "capaAlt")},
                 dict(titulo=campos["titulo"], corpo=corpo, imagem=src, capaAlt=campos["imagem_descricao"]))
        conferir("no texto antigo só a frase mudou", ver(de), {**posts[de], "corpo": posts[de]["corpo"].replace(palavras, com_link)})
        conferir("na correção só o corpo mudou", ver(corrigido), {**posts[corrigido], "corpo": corpo_corrigido})
        conferir("banco: situação, confirmação e sha", uma(f"""select string_agg(concat_ws(' ', p.situacao, coalesce(p.etapa_falha, 'sem falha'), (p.confirmado_em is not null)::text), ', ' order by p.id) from blog.pedidos p"""),
                 "no_ar sem falha true, falhou checagem false, no_ar sem falha true")
        do_banco = dict(x.split("|") for x in uma("select endereco || '|' || arquivo_sha from blog.textos where situacao = 'no_ar'").split())
        do_site = {m[1]: m[0] for m in re.findall(r"blob ([0-9a-f]+)\tsrc/data/posts/(.+)\.json", git(origem, "ls-tree", "main", "src/data/posts/"))}
        conferir("banco e site com o mesmo sha em todos os textos", do_banco == do_site and len(do_banco) == len(posts) + 1, True)
        topo = git(origem, "rev-parse", "main").strip()
        conferir("índice do commit do topo, com o texto novo", uma(f"select commit || ' ' || (indice -> 'rotas' ? '/blog/{NOVO}/')::text from blog.indice_do_site"), f"{topo} true")
        conferir("prévia gerada do topo, com a página nova", (git(origem, "log", "-1", "--format=%s", "publicar-previa").strip(),
                 bool(git(origem, "ls-tree", "publicar-previa", f"blog/{NOVO}/index.html").strip())), (f"Site gerado a partir de {topo}", True))

        saiu, log = robo(2)
        conferir("segunda execução, fila vazia: nada muda", (saiu, git(origem, "rev-parse", "main").strip(), "gravado" in log or "prévia" in log), (0, topo, False))
        return 1 if ruins else 0
    finally:
        e2.descer()
        shutil.rmtree(pasta, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
