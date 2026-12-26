"""Monta o SQL que traz os textos antigos do site para o módulo Blog. Só monta os arquivos: não conecta em banco nenhum.

Uso: python -I -X utf8 banco_central/cargas/blog/monta_carga.py --site <clone do motim-site> --enderecos <lista.txt> --saida <pasta>
     [--todos]            no lugar de --enderecos: todos os posts do site
     [--commit <ref>]     de que ponto do site ler (padrão: origin/main)

Lê do git, e não da pasta de trabalho: o que ainda não entrou no site não entra na carga, e o sha gravado é o do arquivo no git.
Cada arquivo de saída traz até 20 textos num comando só, que entra inteiro ou não entra. Rodar de novo não duplica nem
mexe em texto que já está no banco. A saída fica fora de qualquer repositório git: este é público.
Quem roda o SQL é o dono do banco (blog.importar_do_site não tem execute para ninguém), com o OK do growth. Ver o LEIA-ME.md.
"""

import argparse
import hashlib
import json
import pathlib
import subprocess
import sys

REPO = pathlib.Path(__file__).resolve().parents[3]
PASTA = "src/data/posts/"
POR_ARQUIVO = 20
# campo do arquivo do site -> campo do banco
CAMPOS = {"titulo": "titulo", "tituloSeo": "titulo_seo", "descricao": "descricao", "resumo": "resumo", "corpo": "corpo",
          "imagem": "imagem", "imagemDescricao": "imagem_descricao", "grupo": "grupo", "guia": "guia", "servico": "servico",
          "autor": "autor", "faq": "faq", "publicado": "publicado", "atualizado": "atualizado", "hora": "hora"}

SQL = """\
-- Textos antigos do blog, do motim-site no commit {commit}: {quantos} textos. Montado por banco_central/cargas/blog/monta_carga.py.
do ${fora}$
declare
  p constant jsonb := ${dentro}${posts}${dentro}$;
  x jsonb;
  v_novos bigint[] := '{{}}';
  v_ruins text;
begin
  select string_agg(t.endereco, ', ' order by t.endereco) into v_ruins
    from jsonb_array_elements(p) e join blog.textos t on t.endereco = e ->> 'endereco' where t.origem <> 'site' and t.situacao <> 'no_ar';
  if v_ruins is not null then
    raise exception 'carga do blog: endereço em uso por um rascunho que nasceu no editor: %', v_ruins;
  end if;
  for x in select e from jsonb_array_elements(p) e loop
    if not exists (select 1 from blog.textos t where t.endereco = x ->> 'endereco') then
      v_novos := v_novos || (blog.importar_do_site(x ->> 'endereco', x -> 'campos', x ->> 'sha') ->> 'texto')::bigint;
    end if;
  end loop;
  -- o que ficou no banco tem de ser o que veio do site, campo a campo; senão, nada entra
  select string_agg(t.endereco, ', ' order by t.endereco) into v_ruins
    from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id
    join jsonb_array_elements(p) e on e ->> 'endereco' = t.endereco
   where t.id = any (v_novos)
     and (t.arquivo_sha is distinct from e ->> 'sha' or e -> 'campos' is distinct from jsonb_strip_nulls(jsonb_build_object(
       'titulo', v.titulo, 'titulo_seo', v.titulo_seo, 'descricao', v.descricao, 'resumo', v.resumo, 'corpo', v.corpo,
       'imagem', v.imagem, 'imagem_descricao', v.imagem_descricao, 'grupo', v.grupo, 'guia', v.guia, 'servico', v.servico,
       'autor', v.autor, 'faq', v.faq, 'publicado', to_char(t.publicado, 'YYYY-MM-DD'),
       'atualizado', to_char(t.atualizado, 'YYYY-MM-DD'), 'hora', t.hora)));
  if v_ruins is not null then
    raise exception 'carga do blog: texto gravado diferente do site: %', v_ruins;
  end if;
end ${fora}$;
select e ->> 0 as endereco, t.id as texto, t.situacao,
       case when t.id is null then 'não está no banco' when t.arquivo_sha = e ->> 1 then 'igual ao site' else 'diferente do site' end as arquivo
  from jsonb_array_elements('{resumo}'::jsonb) e left join blog.textos t on t.endereco = e ->> 0 order by 1;
"""


class Erro(Exception):
    pass


def git(site, *args, entrada=None):
    r = subprocess.run(["git", "-C", str(site), *args], input=entrada, capture_output=True, check=False)
    if r.returncode != 0:
        raise Erro(f"git {args[0]}: {r.stderr.decode('utf-8', 'replace').strip()}")
    return r.stdout


def ler_site(site, ref):
    """O commit e os posts dele: {endereço: (sha do arquivo, conteúdo)}."""
    commit = git(site, "rev-parse", "--verify", f"{ref}^{{commit}}").decode().strip()
    shas = {}
    for linha in git(site, "ls-tree", "-z", commit, PASTA).decode("utf-8").split("\0"):
        meta, _, caminho = linha.partition("\t")
        if caminho.endswith(".json"):
            shas[caminho[len(PASTA):-5]] = meta.split()[2]
    if not shas:
        raise Erro(f"nenhum post em {PASTA} no commit {commit}")
    saida, posts = git(site, "cat-file", "--batch", entrada="".join(f"{s}\n" for s in shas.values()).encode()), {}
    for endereco, sha in shas.items():
        cabeca, _, saida = saida.partition(b"\n")
        if cabeca.split()[:2] != [sha.encode(), b"blob"]:
            raise Erro(f"o git não devolveu o arquivo de {endereco}")
        n = int(cabeca.split()[2])
        posts[endereco], saida = (sha, saida[:n]), saida[n + 1:]
    return commit, posts


def campos_do_post(endereco, bruto):
    """Os campos com o nome do banco. Vazio não vai: no banco, vazio é nulo."""
    post = json.loads(bruto.decode("utf-8"))
    if sobra := sorted(set(post) - set(CAMPOS)):
        raise Erro(f"{endereco}: campo que o banco não conhece: {', '.join(sobra)}")
    return {CAMPOS[k]: v for k, v in post.items() if v not in (None, "", [])}


def montar(commit, textos):
    """O SQL de um lote. Os textos saem só com ASCII (acento vira \\u00e7), para nenhum programa do caminho trocar a acentuação."""
    posts = json.dumps(textos, ensure_ascii=True, separators=(",", ":"))
    marca = hashlib.sha256(posts.encode()).hexdigest()[:12]
    resumo = json.dumps([[t["endereco"], t["sha"]] for t in textos])
    if f"${'posts_' + marca}$" in posts or f"${'carga_' + marca}$" in posts or "'" in resumo:
        raise Erro("um texto traz a marca que separa os dados no SQL")
    return SQL.format(commit=commit, quantos=len(textos), fora=f"carga_{marca}", dentro=f"posts_{marca}", posts=posts, resumo=resumo)


def principal(argv=None):
    a = argparse.ArgumentParser(description="Monta o SQL que traz os textos antigos do site para o módulo Blog.")
    a.add_argument("--site", required=True, type=pathlib.Path)
    quais = a.add_mutually_exclusive_group(required=True)
    quais.add_argument("--enderecos", type=pathlib.Path)
    quais.add_argument("--todos", action="store_true")
    a.add_argument("--commit", default="origin/main")
    a.add_argument("--saida", required=True, type=pathlib.Path)
    o = a.parse_args(argv)
    try:
        saida = o.saida.resolve()
        if saida.is_relative_to(REPO) or any((p / ".git").exists() for p in (saida, *saida.parents)):
            raise Erro("a saída tem de ficar fora de qualquer repositório git: este é público, e outro clone dele também")
        if o.saida.exists() and any(o.saida.iterdir()):
            raise Erro("a pasta de saída já tem arquivos: use uma pasta vazia")
        commit, posts = ler_site(o.site, o.commit)
        pedidos = sorted(posts) if o.todos else o.enderecos.read_text(encoding="utf-8-sig").split()
        if not pedidos or len(set(pedidos)) != len(pedidos):
            raise Erro("a lista de endereços está vazia ou tem endereço repetido")
        if faltam := [e for e in pedidos if e not in posts]:
            raise Erro(f"fora do site: {', '.join(faltam)}")
        textos = [{"endereco": e, "sha": posts[e][0], "campos": campos_do_post(e, posts[e][1])} for e in pedidos]
        lotes = [montar(commit, textos[i:i + POR_ARQUIVO]) for i in range(0, len(textos), POR_ARQUIVO)]
    except (Erro, OSError, ValueError) as x:
        print(f"nada foi montado: {x}", file=sys.stderr)
        return 2
    o.saida.mkdir(parents=True, exist_ok=True)
    print(f"site no commit {commit}: {len(textos)} textos em {len(lotes)} arquivo(s)")
    for i, sql in enumerate(lotes, 1):
        arquivo = o.saida / f"carga-{i:02d}.sql"
        dados = sql.encode("utf-8")
        arquivo.write_bytes(dados)
        print(f"{arquivo} | {len(dados)} bytes | md5 {hashlib.md5(dados).hexdigest()}")
    return 0


if __name__ == "__main__":
    sys.exit(principal())
