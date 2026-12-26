"""Mutantes da saas_blog_2 (MOT-584): cada troca estraga uma proteção, e o ensaio tem de acusar no caso dito.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/mutantes_2.py [palavra para filtrar]
Reparte os mutantes por 4 containers descartáveis (o papel blog_publicador é do servidor inteiro, então dois mutantes não
dividem um). PARTES=2 numa máquina ocupada. Cada troca tem de achar o trecho exatamente uma vez; um mutante que não aplica,
que aborta o ensaio ou que morre só em outro caso conta como erro do teste. No fim, o arquivo original roda de novo e tem
de passar em tudo.
As regras do Storage têm duas camadas, e cada uma tem os seus mutantes: os das regras que abrem morrem no s2, no s3 ou no
s7 (que roda sem as restritivas), e os das restritivas morrem no s5 (que roda com uma regra larga de outro módulo). Os da
operação que a API informa morrem no s8, e os do cadastro do bucket, no s9. O que tira o tratamento do valor nulo da operação
só morre no x3, que roda numa sessão nova.
"""

import os
import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_2 as e  # noqa: E402

PARTES = int(os.environ.get("PARTES", "4"))

# trechos que mais de um mutante troca
TELA = "  blog.buscar_no_ar(text, integer)\nto authenticated;"
NOME = "  if p_nome is null or p_nome !~ '^[1-9][0-9]{0,17}/[0-9a-f]{64}\\.(jpg|png|webp|avif|gif)$' then"
SO_BLOG = "(bucket_id is distinct from 'blog-imagens')"
TROCA = f"as restrictive for update to authenticated\n  using {SO_BLOG} with check {SO_BLOG};"
APAGA = f"as restrictive for delete to authenticated\n  using {SO_BLOG};"
ANON = f"as restrictive for all to anon\n  using {SO_BLOG} with check {SO_BLOG};"
LE = "  using (bucket_id is distinct from 'blog-imagens' or (select blog.pode_ler_imagem()));"
INCLUI = "  with check (bucket_id is distinct from 'blog-imagens' or blog.pode_incluir_imagem(name));"
MUDOU = "   where i.indice is distinct from excluded.indice or i.commit is distinct from excluded.commit\n"
ONDE = "              from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id\n             where t.situacao = 'no_ar' and position(lower(p_termo) in lower(v.corpo)) > 0\n"
ORDEM_DE_DENTRO = "             order by t.publicado desc, t.hora desc nulls last, t.id desc\n"
ORDEM_DE_FORA = "jsonb_agg(x.j order by x.publicado desc, x.hora desc nulls last, x.id desc)"
LIMITE = "limit least(greatest(coalesce(p_limite, 40), 1), 100)"
TAMANHO = "    when octet_length(p::text) > 3145728 then 'o índice passa de 3 MB'\n"
DIRETO = "not in ('storage.object.upload', 'object.upload') then"
SO_O_DIRETO = ("  if coalesce(current_setting('storage.operation', true), '') " + DIRETO + "\n    return false;\n  end if;\n")
NAO_E_O_BLOG = "(id is distinct from 'blog-imagens')"
CADASTRO_MUDA = ("create policy blog_imagens_bucket_nao_muda on storage.buckets as restrictive for update to anon, authenticated\n"
                 f"  using {NAO_E_O_BLOG} with check {NAO_E_O_BLOG};\n")
CADASTRO_APAGA = ("create policy blog_imagens_bucket_nao_apaga on storage.buckets as restrictive for delete to anon, authenticated\n"
                  f"  using {NAO_E_O_BLOG};\n")
ROTA_TEXTO = ("    when exists (select 1 from jsonb_array_elements(p -> 'rotas') r(item) where jsonb_typeof(r.item) <> 'string')\n"
              "      then 'cada item da lista rotas do índice tem de ser um texto'\n")
POST_SLUG = ("    when exists (select 1 from jsonb_array_elements(p -> 'posts') x(item)\n"
             "                  where coalesce(jsonb_typeof(x.item -> 'slug') <> 'string', true) or x.item ->> 'slug' = '')\n"
             "      then 'cada item da lista posts do índice pede o slug'\n")
CONTAS = "'rotas', jsonb_array_length(p_indice -> 'rotas'), 'posts', jsonb_array_length(p_indice -> 'posts'),"
DEVOLVE = "jsonb_build_object('id', t.id, 'endereco', t.endereco, 'titulo', v.titulo, 'corpo', v.corpo) j"


def aceita(operacao):
    return [(DIRETO, DIRETO.replace("'object.upload')", f"'object.upload', '{operacao}')"))]


def cabecalho(nome, resto):
    return f"create function {nome}\nlanguage {resto} security definer set search_path = pg_catalog, pg_temp as $$"


# (nome, caso que tem de falhar, [(de, para), ...])
M = [
    # quem executa
    ("service_role busca", "a1", [(TELA, TELA.replace("to authenticated;", "to authenticated, service_role;"))]),
    ("anon lê o índice", "a1", [(TELA, TELA + "\ngrant execute on function blog.ler_indice_do_site() to anon;")]),
    ("a conta grava o índice", "a1", [("  blog_publicacao.gravar_indice_do_site(jsonb, text)\nto blog_publicador;",
                                       "  blog_publicacao.gravar_indice_do_site(jsonb, text)\nto blog_publicador, authenticated;")]),
    ("o robô busca", "a1", [(TELA, TELA.replace("to authenticated;", "to authenticated, blog_publicador;"))]),
    ("privilégio padrão fica na busca", "a1", [("revoke all on function blog.buscar_no_ar(text, integer) from public, anon, authenticated, service_role;",
                                                "revoke all on function blog.buscar_no_ar(text, integer) from public;")]),
    ("privilégio padrão fica na leitura do índice", "a1", [("revoke all on function blog.ler_indice_do_site() from public, anon, authenticated, service_role;", "")]),
    ("privilégio padrão fica na função do robô", "a1", [("revoke all on function blog_publicacao.gravar_indice_do_site(jsonb, text) from public, anon, authenticated, service_role;",
                                                         "revoke all on function blog_publicacao.gravar_indice_do_site(jsonb, text) from public;")]),
    ("privilégio padrão fica na peça interna", "a1", [("revoke all on function blog.indice_fora_da_forma(jsonb) from public, anon, authenticated, service_role;\n", "")]),
    ("privilégio padrão fica na função da regra de ler", "a1", [("revoke all on function blog.pode_ler_imagem() from public, anon, authenticated, service_role;",
                                                                 "revoke all on function blog.pode_ler_imagem() from public, authenticated;")]),
    ("privilégio padrão fica na função da regra de incluir", "a1", [("revoke all on function blog.pode_incluir_imagem(text) from public, anon, authenticated, service_role;",
                                                                     "revoke all on function blog.pode_incluir_imagem(text) from authenticated;")]),
    # como as funções rodam
    ("busca sem search_path", "a2", [(cabecalho("blog.buscar_no_ar(p_termo text, p_limite integer default 40) returns jsonb", "plpgsql stable"),
                                      "create function blog.buscar_no_ar(p_termo text, p_limite integer default 40) returns jsonb\nlanguage plpgsql stable security definer as $$")]),
    ("função da regra com search_path vazio", "a2", [(cabecalho("blog.pode_ler_imagem() returns boolean", "sql stable"),
                                                      "create function blog.pode_ler_imagem() returns boolean\nlanguage sql stable security definer set search_path = '' as $$")]),
    ("peça interna com search_path só de catálogo", "a2", [("create function blog.indice_fora_da_forma(p jsonb) returns text\nlanguage sql immutable set search_path = pg_catalog, pg_temp as $$",
                                                            "create function blog.indice_fora_da_forma(p jsonb) returns text\nlanguage sql immutable set search_path = pg_catalog as $$")]),
    ("peça interna vira security definer", "a2", [("create function blog.indice_fora_da_forma(p jsonb) returns text\nlanguage sql immutable set search_path = pg_catalog, pg_temp as $$",
                                                   "create function blog.indice_fora_da_forma(p jsonb) returns text\nlanguage sql immutable security definer set search_path = pg_catalog, pg_temp as $$")]),
    ("tipo temporário sequestra a função do robô", "x2", [(cabecalho("blog_publicacao.gravar_indice_do_site(p_indice jsonb, p_commit text) returns jsonb", "plpgsql volatile"),
                                                           "create function blog_publicacao.gravar_indice_do_site(p_indice jsonb, p_commit text) returns jsonb\nlanguage plpgsql volatile security definer set search_path = '' as $$")]),
    # a tabela do índice
    ("índice sem RLS", "a3", [("alter table blog.indice_do_site enable row level security;\n", "")]),
    ("índice sem RLS forçada", "a3", [("alter table blog.indice_do_site force row level security;\n", "")]),
    ("privilégio padrão fica na tabela do índice", "a3", [("revoke all on table blog.indice_do_site from public, anon, authenticated, service_role;\n", "")]),
    ("authenticated segue com a tabela do índice", "a3", [("revoke all on table blog.indice_do_site from public, anon, authenticated, service_role;",
                                                          "revoke all on table blog.indice_do_site from public, anon, service_role;")]),
    # quem é do time
    ("qualquer conta lê o índice", "a4", [("  perform blog.exigir_membro();\n  return (select jsonb_build_object('gravado_em'", "  return (select jsonb_build_object('gravado_em'")]),
    ("qualquer conta busca", "a4", [("  perform blog.exigir_membro();\n  if p_termo is null", "  if p_termo is null")]),
    # o bucket
    ("bucket público", "s1", [("values ('blog-imagens', 'blog-imagens', false, 5242880,", "values ('blog-imagens', 'blog-imagens', true, 5242880,")]),
    ("bucket sem limite de tamanho", "s1", [("values ('blog-imagens', 'blog-imagens', false, 5242880,", "values ('blog-imagens', 'blog-imagens', false, null,")]),
    ("bucket de 50 MB", "s1", [("values ('blog-imagens', 'blog-imagens', false, 5242880,", "values ('blog-imagens', 'blog-imagens', false, 52428800,")]),
    ("bucket aceita SVG", "s1", [("'image/webp', 'image/avif', 'image/gif']);", "'image/webp', 'image/avif', 'image/gif', 'image/svg+xml']);")]),
    ("bucket sem lista de tipos", "s1", [("        array['image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/gif']);", "        null);")]),
    ("a regra de incluir vale também para trocar", "s1", [("create policy blog_imagens_incluir on storage.objects for insert to authenticated\n  with check (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name));",
                                                           "create policy blog_imagens_incluir on storage.objects for all to authenticated\n  using (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name)) with check (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name));")]),
    # as regras que abrem (o s7 roda sem as restritivas)
    ("regra de ler sem conferir o time", "s7", [("  using (bucket_id = 'blog-imagens' and (select blog.pode_ler_imagem()));", "  using (bucket_id = 'blog-imagens');")]),
    ("regra de ler vale para todo bucket", "s4", [("  using (bucket_id = 'blog-imagens' and (select blog.pode_ler_imagem()));", "  using ((select blog.pode_ler_imagem()));")]),
    ("regra de incluir sem conferir o nome", "s7", [("  with check (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name));", "  with check (bucket_id = 'blog-imagens');")]),
    ("regra de incluir vale para todo bucket", "s3", [("  with check (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name));", "  with check (blog.pode_incluir_imagem(name));")]),
    ("regra de ler aberta a anon", "s7", [("create policy blog_imagens_ler on storage.objects for select to authenticated\n  using (bucket_id = 'blog-imagens' and (select blog.pode_ler_imagem()));",
                                           "create policy blog_imagens_ler on storage.objects for select to authenticated, anon\n  using (bucket_id = 'blog-imagens');")]),
    ("o membro troca o objeto, sem as restritivas", "s7", [("create policy blog_imagens_ler on storage.objects for select to authenticated\n",
                                                            "create policy blog_imagens_trocar on storage.objects for update to authenticated\n  using (bucket_id = 'blog-imagens') with check (bucket_id = 'blog-imagens');\ncreate policy blog_imagens_ler on storage.objects for select to authenticated\n")]),
    # as funções das regras
    ("função de ler sem conferir o time", "s2", [("  select auth.uid() is not null and coalesce((select saas.e_membro()), false);", "  select auth.uid() is not null;")]),
    ("função de incluir sem conferir o time", "s2", [("  if not blog.pode_ler_imagem() then\n    return false;\n  end if;\n", "")]),
    ("nome sem conferir o texto", "s3", [("  return exists (select 1 from blog.textos t where t.id = split_part(p_nome, '/', 1)::bigint);", "  return true;")]),
    ("nome aceita SVG", "s3", [(NOME, NOME.replace("avif|gif)", "avif|gif|svg)"))]),
    ("nome aceita jpeg por extenso", "s3", [(NOME, NOME.replace("(jpg|", "(jpe?g|"))]),
    ("nome aceita zero à esquerda", "s3", [(NOME, NOME.replace("^[1-9][0-9]{0,17}/", "^[0-9]{1,18}/"))]),
    ("nome aceita sha256 em maiúscula", "s3", [(NOME, NOME.replace("[0-9a-f]{64}", "[0-9a-fA-F]{64}"))]),
    ("nome aceita sha256 de qualquer tamanho", "s3", [(NOME, NOME.replace("[0-9a-f]{64}", "[0-9a-f]+"))]),
    ("nome aceita qualquer letra no sha256", "s3", [(NOME, NOME.replace("[0-9a-f]{64}", "[0-9a-z]{64}"))]),
    ("nome sem âncora no fim", "s3", [(NOME, NOME.replace("gif)$'", "gif)'"))]),
    ("nome sem âncora no começo", "s3", [(NOME, NOME.replace("'^[1-9]", "'[1-9]"))]),
    ("nome aceita pasta a mais", "s3", [(NOME, NOME.replace("{0,17}/[0-9a-f]", "{0,17}/(.*/)?[0-9a-f]"))]),
    ("nome nulo passa", "s3", [(NOME, NOME.replace("p_nome is null or ", "")),
                               ("  return exists (select 1 from blog.textos t where t.id = split_part(p_nome, '/', 1)::bigint);",
                                "  return coalesce(exists (select 1 from blog.textos t where t.id = split_part(p_nome, '/', 1)::bigint), true) or p_nome is null;")]),
    # as restritivas (o s5 roda com uma regra larga de outro módulo)
    ("sem a restritiva de leitura", "s5", [("create policy blog_imagens_so_o_time_le on storage.objects as restrictive for select to authenticated\n" + LE + "\n", "")]),
    ("restritiva de leitura sem conferir o time", "s5", [(LE, "  using (true);")]),
    ("restritiva de leitura fecha os outros buckets", "s5", [(LE, "  using ((select blog.pode_ler_imagem()));")]),
    ("sem a restritiva de incluir", "s5", [("create policy blog_imagens_so_nome_certo on storage.objects as restrictive for insert to authenticated\n" + INCLUI + "\n", "")]),
    ("restritiva de incluir sem conferir o nome", "s5", [(INCLUI, "  with check (true);")]),
    ("restritiva de incluir fecha os outros buckets", "s5", [(INCLUI, "  with check (blog.pode_incluir_imagem(name));")]),
    ("o membro troca o objeto", "s5", [(TROCA, TROCA.replace(f"using {SO_BLOG} with check {SO_BLOG}", "using (true) with check (true)"))]),
    ("o membro traz objeto de fora", "s5", [(TROCA, TROCA.replace(f"with check {SO_BLOG}", "with check (true)"))]),
    ("sem a restritiva de trocar", "s5", [("create policy blog_imagens_nao_troca on storage.objects " + TROCA + "\n", "")]),
    ("restritiva de trocar fecha os outros buckets", "s5", [(TROCA, TROCA.replace(f"using {SO_BLOG}", "using (false)"))]),
    ("o membro apaga o objeto", "s5", [(APAGA, APAGA.replace(f"using {SO_BLOG}", "using (true)"))]),
    ("sem a restritiva de apagar", "s5", [("create policy blog_imagens_nao_apaga on storage.objects " + APAGA + "\n", "")]),
    ("restritiva de apagar fecha os outros buckets", "s5", [(APAGA, APAGA.replace(f"using {SO_BLOG}", "using (false)"))]),
    ("anon lê com a regra larga", "s5", [(ANON, ANON.replace(f"using {SO_BLOG} with", "using (true) with"))]),
    ("anon inclui com a regra larga", "s5", [(ANON, ANON.replace(f"with check {SO_BLOG}", "with check (true)"))]),
    ("a restritiva de anon vale só para ler", "s5", [(ANON, f"as restrictive for select to anon\n  using {SO_BLOG};")]),
    ("sem a restritiva de anon", "s5", [("create policy blog_imagens_fechado_para_anon on storage.objects " + ANON + "\n", "")]),
    ("a restritiva de anon chama função do blog", "s5", [(ANON, ANON.replace(f"using {SO_BLOG} with", "using (bucket_id is distinct from 'blog-imagens' or (select blog.pode_ler_imagem())) with"))]),
    ("restritiva de leitura alcança objeto sem bucket", "s5", [(LE, LE.replace("is distinct from", "<>"))]),
    ("restritiva de incluir alcança objeto sem bucket", "s5", [(INCLUI, INCLUI.replace("is distinct from", "<>"))]),
    ("restritiva de anon alcança objeto sem bucket", "s5", [(ANON, ANON.replace("using (bucket_id is distinct from", "using (bucket_id <>"))]),
    ("nome só com texto de 1 algarismo", "s3", [(NOME, NOME.replace("{0,17}", "{0,0}"))]),
    ("nome só com texto de até 17 algarismos", "s3", [(NOME, NOME.replace("{0,17}", "{0,16}"))]),
    ("nome com texto de 19 algarismos", "s3", [(NOME, NOME.replace("{0,17}", "{0,18}"))]),
    # só o envio direto inclui (o s8 troca a operação que a API informa)
    ("inclui sem olhar a operação", "s8", [(SO_O_DIRETO, "")]),
    ("inclui em sessão que nunca definiu a operação", "x3", [(SO_O_DIRETO, SO_O_DIRETO.replace(
        "coalesce(current_setting('storage.operation', true), '')", "current_setting('storage.operation', true)"))]),
    ("inclui sem operação informada", "s8", [(DIRETO, DIRETO.replace("'object.upload')", "'object.upload', '')"))]),
    ("o link de envio assinado inclui", "s8", aceita("storage.object.sign_upload_url")),
    ("a cópia inclui", "s8", aceita("storage.object.copy")),
    ("a cópia pelo S3 inclui", "s8", aceita("storage.s3.object.copy")),
    ("a cópia em partes inclui", "s8", aceita("storage.s3.upload.part_copy")),
    ("o mover inclui", "s8", aceita("storage.object.move")),
    ("o PUT inclui", "s8", aceita("storage.object.upload_update")),
    ("o envio pelo S3 inclui", "s8", aceita("storage.s3.upload")),
    ("o envio em partes inclui", "s8", aceita("storage.tus.upload.create")),
    ("só a cópia e o link assinado são recusados", "s8", [(SO_O_DIRETO, SO_O_DIRETO.replace(
        "'') " + DIRETO, "'') ~ '(object\\.sign_upload_url|object\\.copy|upload\\.part_copy)$' then"))]),
    ("a operação vale pelo fim do nome", "s8", [(SO_O_DIRETO, SO_O_DIRETO.replace("'') " + DIRETO, "'') !~ 'object\\.upload$' then"))]),
    ("a operação vale pelo começo do nome", "s8", [(SO_O_DIRETO, SO_O_DIRETO.replace("'') " + DIRETO, "'') !~ '^(storage\\.)?object\\.upload' then"))]),
    ("a operação sem diferenciar maiúscula", "s8", [(SO_O_DIRETO, SO_O_DIRETO.replace("'') " + DIRETO, "'') !~* '^(storage\\.)?object\\.upload$' then"))]),
    ("o envio direto sem o prefixo não inclui", "s8", [(DIRETO, "<> 'storage.object.upload' then")]),
    ("o membro troca pelo upsert do envio direto", "s8", [("create policy blog_imagens_nao_troca on storage.objects " + TROCA + "\n",
        "create policy blog_imagens_trocar on storage.objects for update to authenticated\n  using (bucket_id = 'blog-imagens') with check (bucket_id = 'blog-imagens');\n")]),
    # o cadastro do bucket (o s9 roda com uma regra larga de outro módulo em storage.buckets)
    ("sem a restritiva de mudar o cadastro", "s9", [(CADASTRO_MUDA, "")]),
    ("sem a restritiva de apagar o cadastro", "s9", [(CADASTRO_APAGA, "")]),
    ("anon muda o cadastro", "s9", [(CADASTRO_MUDA, CADASTRO_MUDA.replace("to anon, authenticated", "to authenticated"))]),
    ("a conta logada muda o cadastro", "s9", [(CADASTRO_MUDA, CADASTRO_MUDA.replace("to anon, authenticated", "to anon"))]),
    ("anon apaga o cadastro", "s9", [(CADASTRO_APAGA, CADASTRO_APAGA.replace("to anon, authenticated", "to authenticated"))]),
    ("a conta logada apaga o cadastro", "s9", [(CADASTRO_APAGA, CADASTRO_APAGA.replace("to anon, authenticated", "to anon"))]),
    ("o cadastro muda de qualquer jeito", "s9", [(CADASTRO_MUDA, CADASTRO_MUDA.replace(f"using {NAO_E_O_BLOG} with check {NAO_E_O_BLOG}", "using (true) with check (true)"))]),
    ("a restritiva de mudar o cadastro fecha os outros buckets", "s9", [(CADASTRO_MUDA, CADASTRO_MUDA.replace(f"using {NAO_E_O_BLOG} with", "using (false) with"))]),
    ("a restritiva de apagar o cadastro fecha os outros buckets", "s9", [(CADASTRO_APAGA, CADASTRO_APAGA.replace(f"using {NAO_E_O_BLOG}", "using (false)"))]),
    ("as regras do cadastro não são restritivas", "s1", [(CADASTRO_MUDA, CADASTRO_MUDA.replace(" as restrictive", "")), (CADASTRO_APAGA, CADASTRO_APAGA.replace(" as restrictive", ""))]),
    # as funções das regras, chamadas direto
    ("função de incluir diz se o texto existe a quem não é do time", "s6", [("  if not blog.pode_ler_imagem() then\n    return false;\n  end if;\n", "  if auth.uid() is null then\n    return false;\n  end if;\n")]),
    # o índice
    ("índice sem a lista rotas", "i1", [("    when coalesce(jsonb_typeof(p -> 'rotas') <> 'array', true) then 'o índice pede a lista rotas'\n    when jsonb_array_length(p -> 'rotas') = 0 then 'a lista rotas do índice está vazia'\n", "")]),
    ("índice com rotas vazia", "i1", [("    when jsonb_array_length(p -> 'rotas') = 0 then 'a lista rotas do índice está vazia'\n", "")]),
    ("índice sem a lista posts", "i1", [("    when coalesce(jsonb_typeof(p -> 'posts') <> 'array', true) then 'o índice pede a lista posts'\n    when jsonb_array_length(p -> 'posts') = 0 then 'a lista posts do índice está vazia'\n", "")]),
    ("índice com posts vazia", "i1", [("    when jsonb_array_length(p -> 'posts') = 0 then 'a lista posts do índice está vazia'\n", "")]),
    ("rota que não é texto passa", "i1", [(ROTA_TEXTO, "")]),
    ("só a primeira rota é conferida", "i1", [(ROTA_TEXTO, ROTA_TEXTO.replace(
        "exists (select 1 from jsonb_array_elements(p -> 'rotas') r(item) where jsonb_typeof(r.item) <> 'string')", "jsonb_typeof(p -> 'rotas' -> 0) <> 'string'"))]),
    ("rota nula passa", "i1", [(ROTA_TEXTO, ROTA_TEXTO.replace("jsonb_typeof(r.item) <> 'string'", "jsonb_typeof(r.item) not in ('string', 'null')"))]),
    ("post sem slug passa", "i1", [(POST_SLUG, "")]),
    ("só o primeiro post é conferido", "i1", [(POST_SLUG, "    when coalesce(jsonb_typeof(p -> 'posts' -> 0 -> 'slug') <> 'string', true) or p -> 'posts' -> 0 ->> 'slug' = ''\n"
                                                         "      then 'cada item da lista posts do índice pede o slug'\n")]),
    ("slug que não é texto passa", "i1", [(POST_SLUG, POST_SLUG.replace("coalesce(jsonb_typeof(x.item -> 'slug') <> 'string', true)", "x.item -> 'slug' is null"))]),
    ("slug nulo passa", "i1", [(POST_SLUG, POST_SLUG.replace("coalesce(jsonb_typeof(x.item -> 'slug') <> 'string', true)", "jsonb_typeof(x.item -> 'slug') <> 'string'"))]),
    ("slug vazio passa", "i1", [(POST_SLUG, POST_SLUG.replace(" or x.item ->> 'slug' = ''", ""))]),
    ("basta um post com slug", "i1", [(POST_SLUG, POST_SLUG.replace("when exists (select 1 from", "when not exists (select 1 from").replace(
        "where coalesce(jsonb_typeof(x.item -> 'slug') <> 'string', true) or x.item ->> 'slug' = '')", "where jsonb_typeof(x.item -> 'slug') = 'string' and x.item ->> 'slug' <> '')"))]),
    ("a tabela aceita a forma que a tela não lê", "i2", [("  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null),\n",
        "  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null or jsonb_typeof(indice -> 'posts') = 'array'),\n")]),
    ("o registro troca rotas por posts", "i2", [(CONTAS, "'rotas', jsonb_array_length(p_indice -> 'posts'), 'posts', jsonb_array_length(p_indice -> 'rotas'),")]),
    ("gravar sem conferir a forma", "i1", [("  if v_fora is not null then\n    raise exception 'blog: %', v_fora using errcode = '22023';\n  end if;\n", "")]),
    ("gravar sem conferir o commit", "i1", [("  if p_commit is null or p_commit !~ '^[0-9a-f]{40}([0-9a-f]{24})?$' then\n    raise exception 'blog: o índice pede o commit do site de onde saiu' using errcode = '22023';\n  end if;\n", "")]),
    ("commit em maiúscula", "i1", [("  if p_commit is null or p_commit !~ '^[0-9a-f]{40}([0-9a-f]{24})?$' then", "  if p_commit is null or p_commit !~* '^[0-9a-f]{40}([0-9a-f]{24})?$' then"),
                                    ("  constraint indice_do_site_commit check (commit ~ '^[0-9a-f]{40}([0-9a-f]{24})?$')", "  constraint indice_do_site_commit check (commit ~* '^[0-9a-f]{40}([0-9a-f]{24})?$')")]),
    ("a leitura não traz o commit", "i1", [("jsonb_build_object('gravado_em', i.gravado_em, 'commit', i.commit, 'indice', i.indice)", "jsonb_build_object('gravado_em', i.gravado_em, 'indice', i.indice)")]),
    ("índice sem limite de tamanho", "i2", [(TAMANHO, "")]),
    ("limite do índice em caracteres", "i2", [(TAMANHO, TAMANHO.replace("octet_length(p::text)", "length(p::text)"))]),
    ("limite do índice um byte abaixo", "i2", [(TAMANHO, TAMANHO.replace("> 3145728", ">= 3145728"))]),
    ("limite do índice um byte acima", "i2", [(TAMANHO, TAMANHO.replace("> 3145728", "> 3145729"))]),
    ("gravar igual regrava", "i2", [(MUDOU, "")]),
    ("gravar ignora o commit novo", "i2", [(MUDOU, "   where i.indice is distinct from excluded.indice\n")]),
    ("gravar ignora o índice novo", "i2", [(MUDOU, "   where i.commit is distinct from excluded.commit\n")]),
    ("gravar não troca a hora", "i2", [("     set indice = excluded.indice, commit = excluded.commit, gravado_em = excluded.gravado_em\n", "     set indice = excluded.indice, commit = excluded.commit\n")]),
    ("gravar sem tratar a linha que já existe", "i2", [("  on conflict (unica) do update\n     set indice = excluded.indice, commit = excluded.commit, gravado_em = excluded.gravado_em\n" + MUDOU, "")]),
    ("gravar não deixa registro", "i2", [("  perform blog.registrar('robo', 'indice_gravado', null, jsonb_build_object(", "  perform pg_catalog.jsonb_build_object('robo', 'indice_gravado', 'nada', jsonb_build_object(")]),
    ("o registro guarda o índice", "i2", [("    'bytes', octet_length(p_indice::text)));", "    'bytes', octet_length(p_indice::text), 'indice', p_indice));")]),
    ("o registro vai em nome de conta", "i2", [("  perform blog.registrar('robo', 'indice_gravado', null,", "  perform blog.registrar('carga', 'indice_gravado', null,")]),
    ("tabela aceita segunda linha", "i2", [("  constraint indice_do_site_uma_linha check (unica),\n", "")]),
    ("tabela sem conferir a forma", "i2", [("  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null),\n", "")]),
    ("tabela sem conferir o commit", "i2", [("  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null),\n  constraint indice_do_site_commit check (commit ~ '^[0-9a-f]{40}([0-9a-f]{24})?$')\n",
                                             "  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null)\n")]),
    # a busca
    ("busca como padrão", "b1", [("position(lower(p_termo) in lower(v.corpo)) > 0", "v.corpo ilike '%' || p_termo || '%'")]),
    ("busca diferencia maiúscula", "b1", [("position(lower(p_termo) in lower(v.corpo)) > 0", "position(p_termo in v.corpo) > 0")]),
    ("busca tira o espaço do termo", "b1", [("position(lower(p_termo) in lower(v.corpo)) > 0", "position(lower(btrim(p_termo)) in lower(v.corpo)) > 0")]),
    ("busca olha o título", "b1", [("position(lower(p_termo) in lower(v.corpo)) > 0", "position(lower(p_termo) in lower(v.titulo || v.corpo)) > 0")]),
    ("busca acha rascunho", "b1", [(ONDE, ONDE.replace("t.versao_no_ar_id", "t.versao_atual_id").replace("t.situacao = 'no_ar' and ", ""))]),
    ("busca olha a mudança não publicada", "b1", [(ONDE, ONDE.replace("t.versao_no_ar_id", "t.versao_atual_id"))]),
    ("busca sem mínimo no termo", "b1", [("length(p_termo) not between 3 and 200", "length(p_termo) not between 1 and 200")]),
    ("busca sem máximo no termo", "b1", [("length(p_termo) not between 3 and 200", "length(p_termo) < 3")]),
    ("busca aceita termo nulo", "b1", [("  if p_termo is null or length(p_termo) not between 3 and 200 then", "  if length(p_termo) not between 3 and 200 then")]),
    ("busca sem teto no limite", "b1", [(LIMITE, "limit greatest(coalesce(p_limite, 40), 1)")]),
    ("busca sem piso no limite", "b1", [(LIMITE, "limit least(coalesce(p_limite, 40), 100)")]),
    ("busca com limite nulo sem padrão", "b1", [(LIMITE, "limit least(greatest(coalesce(p_limite, 100), 1), 100)")]),
    ("busca com outro padrão de limite", "b1", [("create function blog.buscar_no_ar(p_termo text, p_limite integer default 40) returns jsonb", "create function blog.buscar_no_ar(p_termo text, p_limite integer default 100) returns jsonb")]),
    ("busca corta sem ordenar", "b1", [(ORDEM_DE_DENTRO, "")]),
    ("busca sem a hora na ordem", "b1", [(ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace("t.hora desc nulls last, ", "")), (ORDEM_DE_FORA, ORDEM_DE_FORA.replace("x.hora desc nulls last, ", ""))]),
    ("busca com o texto sem hora primeiro", "b1", [(ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace(" nulls last", "")), (ORDEM_DE_FORA, ORDEM_DE_FORA.replace(" nulls last", ""))]),
    ("busca do mais antigo para o mais novo", "b1", [(ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace("t.publicado desc", "t.publicado")), (ORDEM_DE_FORA, ORDEM_DE_FORA.replace("x.publicado desc", "x.publicado"))]),
    ("busca não devolve o corpo", "b1", [(DEVOLVE, DEVOLVE.replace(", 'corpo', v.corpo", ""))]),
    ("busca devolve o número da versão", "b1", [(DEVOLVE, DEVOLVE.replace("'id', t.id", "'id', v.id"))]),
    ("busca ordena pela data de atualização", "b1", [("from (select t.id, t.publicado, t.hora,", "from (select t.id, coalesce(t.atualizado, t.publicado) publicado, t.hora,"),
                                                     (ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace("t.publicado desc", "coalesce(t.atualizado, t.publicado) desc"))]),
    ("o corte do limite sem desempate", "b1", [(ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace(", t.id desc", ""))]),
    ("o corte do limite fica com o mais antigo", "b1", [(ORDEM_DE_DENTRO, ORDEM_DE_DENTRO.replace("t.id desc", "t.id"))]),
    ("tamanho do termo em bytes", "b1", [("length(p_termo) not between 3 and 200", "octet_length(p_termo) not between 3 and 200")]),
    # travas da aplicação
    ("aplica duas vezes", "z1", [("  if exists (select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace\n              where n.nspname = 'blog' and c.relname = 'indice_do_site') then", "  if false then")]),
    ("aplica sem bypassrls", "z2", [("  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then", "  if false then")]),
    ("aplica sem a saas_blog_1", "z3", [("  if v_dono is null\n     or not exists (select 1 from pg_catalog.pg_namespace n where n.nspname = 'blog_publicacao')\n     or not exists (select 1 from pg_catalog.pg_roles r where r.rolname = 'blog_publicador') then", "  if false then")]),
    ("aplica com outro papel", "z4", [("  if v_dono <> (select r.oid from pg_catalog.pg_roles r where r.rolname = current_user) then", "  if false then")]),
    ("aplica sem o Storage", "z5", [("  if to_regclass('storage.objects') is null or to_regclass('storage.buckets') is null then", "  if false then")]),
    ("aplica com o storage.objects sem RLS", "z6", [("  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = to_regclass('storage.objects')) then", "  if false then")]),
    ("aplica com o storage.buckets sem RLS", "z9", [("  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = to_regclass('storage.buckets')) then", "  if false then")]),
    ("aplica em banco que não põe acento em minúscula", "z8", [("  if pg_catalog.lower('ÁÉÇÃ') <> 'áéçã' then", "  if false then")]),
    ("aproveita um bucket que já existia", "z7", [("  if exists (select 1 from storage.buckets b where b.id = 'blog-imagens' or b.name = 'blog-imagens') then", "  if false then")]),
]


def mutar(sql, trocas, nome):
    for de, para in trocas:
        assert sql.count(de) == 1, f"{nome}: o trecho aparece {sql.count(de)} vez(es): {de[:80]!r}"
        sql = sql.replace(de, para)
    return sql


def parte(i, lista):
    """Roda uma fatia num container próprio. Uma linha por mutante; sai 1 se algum sobreviveu ou não valeu."""
    ruins = 0
    sql = e.ler(e.ARQ)
    e.subir()
    try:
        for nome, caso, trocas in lista[i::PARTES]:
            try:
                erro, r = e.ensaiar(mutar(sql, trocas, nome), grupos=caso[0] if caso[0] in "xzd" else "")
            except RuntimeError as x:   # um passo de preparo do ensaio quebrou com o mutante: conta como erro do teste
                erro, r = None, None
                e.ultimo_erro[0] = " ".join(str(x).split())
            falhos = [k for k, v in (r or {}).items() if v != "ok"]
            if erro:
                fim = f"INVÁLIDO, não aplicou: {erro[:200]}"
            elif r is None:
                fim = f"INVÁLIDO, o ensaio abortou: {e.ultimo_erro[0][:300]}"
            elif caso not in falhos:
                fim = f"SOBREVIVEU no {caso} (falharam: {' '.join(falhos) or 'nenhum'})"
            else:
                fim = f"morreu ({' '.join(falhos)})"
            ruins += not fim.startswith("morreu")
            print(f"MUT {nome}: {fim}", flush=True)
        if i == 0:
            erro, r = e.ensaiar(sql)
            certos = sum(v == "ok" for v in (r or {}).values())
            print(f"ORIGINAL: {certos} de {len(e.CASOS)} ok {erro or ''}", flush=True)
            ruins += certos != len(e.CASOS)
    finally:
        e.descer()
    return 1 if ruins else 0


def main():
    args = sys.argv[1:]
    if args[:1] == ["--parte"]:
        return parte(int(args[1]), [m for m in M if len(args) < 3 or args[2] in m[0]])
    lista = [m for m in M if not args or args[0] in m[0]]
    sql = e.ler(e.ARQ)
    nomes = [m[0] for m in M]
    assert len(nomes) == len(set(nomes)), "há dois mutantes com o mesmo nome"
    for nome, _, trocas in lista:   # trecho velho falha antes de subir container
        mutar(sql, trocas, nome)
    if os.environ.get("SO_CONFERIR"):
        print(f"{len(lista)} mutantes; trechos conferidos; {len(e.CASOS)} casos")
        return 0
    filhos = [subprocess.Popen([sys.executable, "-I", "-X", "utf8", __file__, "--parte", str(i), *args[:1]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
              for i in range(PARTES)]
    saidas = [f.communicate()[0].decode("utf-8", "replace") for f in filhos]
    linhas = [x for s in saidas for x in s.splitlines() if x.startswith(("MUT ", "ORIGINAL"))]
    for x in linhas:
        if "morreu" not in x:
            print(x)
    mortos = sum(": morreu" in x for x in linhas)
    print(f"mutantes da saas_blog_2: {mortos} de {len(lista)} mortos, cada um no caso esperado")
    if any(f.returncode for f in filhos):
        for i, f in enumerate(filhos):
            if f.returncode and "MUT " not in saidas[i]:
                print(f"parte {i} saiu {f.returncode}: {saidas[i][-800:]}")
        return 1
    return 0 if mortos == len(lista) else 1


if __name__ == "__main__":
    sys.exit(main())
