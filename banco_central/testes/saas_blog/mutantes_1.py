"""Mutantes da saas_blog_1 (MOT-584): cada troca estraga uma proteção, e o ensaio tem de acusar no caso dito.

Uso, da raiz do repositório: python -I -X utf8 banco_central/testes/saas_blog/mutantes_1.py [palavra para filtrar]
Reparte os mutantes por 4 containers descartáveis (o papel blog_publicador é do servidor inteiro, então dois mutantes não
dividem um). PARTES=2 numa máquina ocupada. Cada troca tem de achar o trecho exatamente uma vez; um mutante que não aplica,
que aborta o ensaio ou que morre só em outro caso conta como erro do teste. No fim, o arquivo original roda de novo e tem
de passar em tudo.
"""

import os
import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_1 as e  # noqa: E402

PARTES = int(os.environ.get("PARTES", "4"))
ISOLAMENTO = ("  if current_setting('transaction_isolation') <> 'read committed' then\n"
              "    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n"
              "  end if;\n")

# trechos que mais de um mutante troca
NASCEU = "  if f.texto_nasceu_daqui and (f.decisao is not null or p_decisao is distinct from 'novo') then"
MARCA = "      update blog.textos x set conferir_com_o_site = true where x.id = s.id;"
FORA = "    atualizado = p.atualizado, arquivo_sha = p_arquivo_sha, conferir_com_o_site = v_fora"
CANCELA = "  if p.situacao = 'publicando' then\n    update blog.textos x set conferir_com_o_site = true where x.id = v_texto;"
OUTRO = "        where k.de_texto_id = l.de_texto_id and k.id <> l.id and k.situacao = 'aceito'\n"

# (nome, caso que tem de falhar, [(de, para), ...])
M = [
    # quem entra
    ("anon usa o esquema", "a1", [("revoke all on schema blog from public, anon, authenticated, service_role;", "revoke all on schema blog from public;")]),
    ("a conta usa o esquema do robô", "a1", [("grant usage on schema blog_publicacao to blog_publicador;", "grant usage on schema blog_publicacao to blog_publicador, authenticated;")]),
    ("privilégio padrão fica nas funções", "a2", [("revoke all on function %s from public, anon, authenticated, service_role", "revoke all on function %s from public")]),
    ("a conta executa a função do robô", "a2", [("blog_publicacao.falhar_pedido(bigint, text, text)\nto blog_publicador;", "blog_publicacao.falhar_pedido(bigint, text, text)\nto blog_publicador, authenticated;")]),
    ("service_role lê o registro", "a2", [("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated, service_role;")]),
    ("anon lê a lista", "a2", [("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated;\ngrant execute on function blog.listar_textos() to anon;")]),
    ("a conta carrega as peças", "a2", [("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated;\ngrant execute on function blog.carregar_fichas_planejadas(jsonb) to authenticated;")]),
    ("função sem search_path", "a3", [("create function blog.listar_textos() returns jsonb\nlanguage plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$",
                                       "create function blog.listar_textos() returns jsonb\nlanguage plpgsql stable security definer as $$")]),
    ("função com search_path vazio", "a3", [("create function blog.ler_texto(p_texto bigint) returns jsonb\nlanguage plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$",
                                             "create function blog.ler_texto(p_texto bigint) returns jsonb\nlanguage plpgsql stable security definer set search_path = '' as $$")]),
    ("tipo temporário sequestra a função do robô", "x5", [("create function blog_publicacao.falhar_pedido(p_pedido bigint, p_etapa text, p_motivo text) returns void\nlanguage plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$",
                                                          "create function blog_publicacao.falhar_pedido(p_pedido bigint, p_etapa text, p_motivo text) returns void\nlanguage plpgsql volatile security definer set search_path = '' as $$")]),
    ("a conta importa texto como se estivesse no ar", "a2", [("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated;\ngrant execute on function blog.importar_do_site(text, jsonb, text) to authenticated;")]),
    ("a importação volta a ser da tela", "t5", [("create function blog.importar_do_site(p_endereco text, p_campos jsonb, p_arquivo_sha text) returns jsonb\nlanguage plpgsql volatile set search_path = pg_catalog, pg_temp as $$",
                                                 "create function blog.importar_do_site(p_endereco text, p_campos jsonb, p_arquivo_sha text) returns jsonb\nlanguage plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$"),
                                                ("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated;\ngrant execute on function blog.importar_do_site(text, jsonb, text) to authenticated;")]),
    ("peça interna vira security definer", "a3", [("create function blog.exigir_membro() returns uuid\nlanguage plpgsql stable set search_path = pg_catalog, pg_temp as $$",
                                                   "create function blog.exigir_membro() returns uuid\nlanguage plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$")]),
    ("privilégio padrão fica nas tabelas", "a4", [("revoke all on table blog.%I from public, anon, authenticated, service_role", "revoke all on table blog.%I from public")]),
    ("privilégio padrão fica nas sequências", "a4", [("revoke all on sequence blog.%I from public, anon, authenticated, service_role", "revoke all on sequence blog.%I from public")]),
    ("RLS não forçada", "a4", [("    execute format('alter table blog.%I force row level security', t);\n", "")]),
    ("RLS desligada", "a4", [("    execute format('alter table blog.%I enable row level security', t);\n", "")]),
    ("a conta lê a tabela de textos", "a5", [("-- 3. Gatilhos: o que nenhuma função", "grant select on table blog.textos to authenticated;\n-- 3. Gatilhos: o que nenhuma função")]),
    ("qualquer conta logada entra", "a6", [("  if v_uid is null or not coalesce((select saas.e_membro()), false) then", "  if v_uid is null then")]),
    ("lista sem conferir a conta", "a6", [("  perform blog.exigir_membro();\n  return coalesce((\n    select jsonb_agg(x.j order by x.ordem desc, x.id desc)",
                                           "  return coalesce((\n    select jsonb_agg(x.j order by x.ordem desc, x.id desc)")]),
    ("a conta chama a peça interna", "a7", [("blog.listar_registro(bigint, integer)\nto authenticated;", "blog.listar_registro(bigint, integer)\nto authenticated;\ngrant execute on function blog.exigir_membro() to authenticated;")]),
    ("robô com login", "a8", [("create role blog_publicador nologin noinherit;", "create role blog_publicador login noinherit;")]),
    ("robô usa o esquema da tela", "a1", [("grant usage on schema blog_publicacao to blog_publicador;", "grant usage on schema blog_publicacao to blog_publicador;\ngrant usage on schema blog to blog_publicador;")]),
    ("robô herda papel", "a8", [("create role blog_publicador nologin noinherit;", "create role blog_publicador nologin inherit;")]),
    # fichas
    ("ficha reduzida para qualquer tipo", "f1", [("    case when f.tipo_texto is distinct from 'noticia_da_casa' and cardinality(f.perguntas) = 0 then 'perguntas' end,\n", "")]),
    ("ficha sem pedir a decisão", "f2", [("    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.decisao is null then 'decisao_sobre_parecido' end\n", "    null\n")]),
    ("texto nasce de ficha incompleta", "f3", [("    raise exception 'blog: a ficha está incompleta' using errcode = 'MB008', detail = array_to_string(v_falta, ', ');\n  end if;\n  insert into blog.textos",
                                                "    null;\n  end if;\n  insert into blog.textos")]),
    ("a carga muda ficha que já entrou", "f4", [("    on conflict (chave_planejamento) do nothing;", "    on conflict (chave_planejamento) do update set titulo_provisorio = excluded.titulo_provisorio;")]),
    # rascunho e versões
    ("o título entra aparado", "t1", [("  if p_campos ? 'titulo' then n.titulo := blog.txt_cru(p_campos, 'titulo', 300); end if;", "  if p_campos ? 'titulo' then n.titulo := blog.txt(p_campos, 'titulo', 300); end if;")]),
    ("outra pessoa escreve por cima da versão", "t3", [("  v_nova := v.congelada_em is not null or v.criada_por is distinct from v_uid or coalesce(p_nova_versao, false)", "  v_nova := v.congelada_em is not null or coalesce(p_nova_versao, false)")]),
    ("quem sumiu continua no aviso", "t4", [("                    where p.texto_id = p_texto and p.usuario <> v_uid and p.visto_em > now() - interval '2 minutes'),", "                    where p.texto_id = p_texto and p.usuario <> v_uid),")]),
    ("gravação atrasada entra", "t2", [("  if p_versao is distinct from v.id or p_revisao is distinct from v.revisao then\n    raise exception 'blog: outra gravação chegou antes",
                                        "  if false then\n    raise exception 'blog: outra gravação chegou antes")]),
    ("endereço com maiúscula", "t5", [("check (endereco ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(endereco) <= 120)", "check (endereco ~ '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$' and length(endereco) <= 120)")]),
    ("endereço com sublinhado e ponto", "t5", [("check (endereco ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(endereco) <= 120)", "check (endereco ~ '^[a-z0-9._-]+$' and length(endereco) <= 120)")]),
    ("hora fora do formato", "t5", [("constraint textos_hora check (hora ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),", "constraint textos_hora check (hora ~ '^[0-9]+[:h][0-9]+$'),")]),
    # checagem e leitura
    ("checagem de revisão velha", "k1", [("  if p_revisao is distinct from v.revisao then\n    raise exception 'blog: a versão foi salva de novo depois da checagem",
                                          "  if false then\n    raise exception 'blog: a versão foi salva de novo depois da checagem")]),
    ("a versão checada não congela", "k1", [("    update blog.versoes x set congelada_em = now(), congelada_por = 'checagem' where x.id = p_versao;", "    null;")]),
    ("item de checagem com nível livre", "k1", [("-- 3. Gatilhos: o que nenhuma função", "alter table blog.checagem_itens drop constraint checagem_itens_nivel;\n-- 3. Gatilhos: o que nenhuma função")]),
    ("leitura assinada pela metade", "k2", [("  if v_marcados <> v_lista or array_position(p_codigos, null) is not null then", "  if not (v_marcados <@ v_lista) or array_position(p_codigos, null) is not null then")]),
    # as regras de publicar
    ("pedido sem endereço", "p1", [("  if t.endereco is null then\n    raise exception 'blog: o texto ainda não tem endereço'", "  if false then\n    raise exception 'blog: o texto ainda não tem endereço'")]),
    ("correção em texto que nunca foi ao ar", "p1", [("  if p_modo = 'correcao' and v_tipo = 'publicar' then", "  if false then")]),
    ("checagem que barra vira pedido", "p2", [("  if exists (select 1 from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'barra') then\n    raise exception",
                                               "  if false then\n    raise exception")]),
    ("vale a checagem mais antiga", "p2", [("  select * into c from blog.checagens x where x.versao_id = p_versao and x.modo = p_modo order by x.id desc limit 1;",
                                            "  select * into c from blog.checagens x where x.versao_id = p_versao and x.modo = p_modo order by x.id limit 1;")]),
    ("assinatura de outra pessoa vale", "p3", [("  select l.id into v_leitura from blog.leituras l where l.checagem_id = c.id and l.assinada_por = v_uid;",
                                                "  select l.id into v_leitura from blog.leituras l where l.checagem_id = c.id order by l.id limit 1;")]),
    ("ficha incompleta vira pedido", "p4", [("    if cardinality(v_falta) > 0 then\n      raise exception 'blog: a ficha está incompleta'", "    if false then\n      raise exception 'blog: a ficha está incompleta'")]),
    ("publicação sem link", "p5", [("     and not exists (select 1 from blog.links_de_entrada(p_texto)) then", "     and false then")]),
    ("link só sugerido conta", "p5", [("     and l.situacao = 'aceito'\n     and l.aplicado_em is null", "     and l.situacao in ('aceito', 'sugerido')\n     and l.aplicado_em is null")]),
    ("link sem troca de frase conta", "p5", [("     and l.trecho_antes is not null\n     and de.situacao = 'no_ar'\n     and para.endereco is not null\n     and blog.ocorrencias(v.corpo, l.trecho_antes) = 1\n     and position('/blog/' || para.endereco || '/' in l.trecho_depois) > 0\n     and position('/blog/' || para.endereco || '/' in l.trecho_antes) = 0\n",
                                              "     and de.situacao = 'no_ar'\n     and para.endereco is not null\n")]),
    ("link que aponta para outro lugar conta", "p5", [("     and position('/blog/' || para.endereco || '/' in l.trecho_depois) > 0\n", "")]),
    ("aceita trecho que aparece duas vezes", "p5", [("        where t.id = l.de_texto_id and t.situacao = 'no_ar'), 0) <> 1 then", "        where t.id = l.de_texto_id and t.situacao = 'no_ar'), 0) < 1 then")]),
    ("autor sem o OK dele", "p6", [("  if v.autor is not null and not exists (", "  if false and not exists (")]),
    ("OK de outro autor vale", "p6", [("        where a.texto_id = p_texto and a.autor = v.autor and a.revogada_em is null) then", "        where a.texto_id = p_texto and a.revogada_em is null) then")]),
    ("OK revogado vale", "p6", [("        where a.texto_id = p_texto and a.autor = v.autor and a.revogada_em is null) then", "        where a.texto_id = p_texto and a.autor = v.autor) then")]),
    ("imagem sem descrição publica", "p7", [("                and (i.descricao is null or i.origem_tipo is null", "                and (i.origem_tipo is null")]),
    ("SVG entra", "p7", [("check (tipo_mime in ('image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/gif'))", "check (tipo_mime like 'image/%')")]),
    ("o pedido devolve o título", "p8", [("  return jsonb_build_object('pedido', v_pedido, 'texto', p_texto, 'tipo', v_tipo);", "  return jsonb_build_object('pedido', v_pedido, 'texto', p_texto, 'tipo', v_tipo, 'titulo', v.titulo);")]),
    ("versão que não é a mais nova", "p9", [("  if p_versao is distinct from t.versao_atual_id then\n    raise exception 'blog: a versão pedida não é a mais nova do texto'",
                                             "  if false then\n    raise exception 'blog: a versão pedida não é a mais nova do texto'")]),
    ("notícia da casa pede link", "p10", [("  if v_tipo = 'publicar' and f.tipo_texto is distinct from 'noticia_da_casa'\n", "  if v_tipo = 'publicar'\n")]),
    # o robô
    ("outra execução pega o pedido", "r1", [("    if p.execucao is distinct from p_execucao then", "    if false then")]),
    ("concluir pedido que não está publicando", "r2", [("  if p.situacao <> 'publicando' then\n    raise exception 'blog: o pedido % não está publicando (%)'", "  if false then\n    raise exception 'blog: o pedido % não está publicando (%)'")]),
    ("link aplicado duas vezes", "u1", [("       and x.trecho_antes is not null and x.aplicado_em is null\n     for update;", "       and x.trecho_antes is not null\n     for update;")]),
    ("pedido atrasado apaga a troca do link", "r3", [("      when not blog.rascunho_em_dia(v, t.versao_no_ar_id) then 'base_desatualizada'", "      when false then 'base_desatualizada'")]),
    ("texto novo vai ao ar sem o link que deixou de valer", "r6", [("           and not exists (select 1 from blog.links_de_entrada(t.id)) then 'sem_link'", "           and false then 'sem_link'")]),
    ("execução fora do formato chega à tabela", "r1", [("  if p_execucao is null or p_execucao !~ '^[A-Za-z0-9._:/-]{1,200}$' then", "  if p_execucao is null then")]),
    # o que o pedido conferiu não muda com ele aberto
    ("link recusado com pedido aberto", "p9", [("  perform blog.travar_sem_pedido(v_para);\n", "")]),
    ("OK revogado com pedido aberto", "p9", [("  select a.texto_id into v_texto from blog.autorizacoes_de_autoria a where a.id = p_autorizacao;\n  if found then\n    perform blog.travar_sem_pedido(v_texto);\n  end if;\n", "")]),
    ("imagem corrigida com pedido aberto", "p9", [("  perform blog.so_chaves(p_campos, array['descricao', 'origem_tipo', 'origem', 'largura', 'altura']);\n  select i.texto_id into v_texto from blog.imagens i where i.id = p_imagem;\n  if found then\n    perform blog.travar_sem_pedido(v_texto);\n  end if;\n",
                                                   "  perform blog.so_chaves(p_campos, array['descricao', 'origem_tipo', 'origem', 'largura', 'altura']);\n")]),
    ("imagem removida com pedido aberto", "p9", [("  v_texto bigint;\nbegin\n  select i.texto_id into v_texto from blog.imagens i where i.id = p_imagem;\n  if found then\n    perform blog.travar_sem_pedido(v_texto);\n  end if;\n  update blog.imagens i set removida_em",
                                                  "  v_texto bigint;\nbegin\n  update blog.imagens i set removida_em")]),
    ("imagem nova com pedido aberto", "p9", [("  perform blog.travar_sem_pedido(p_texto);\n", "")]),
    ("a trava não olha o pedido", "p9", [("  if exists (select 1 from blog.pedidos p where p.texto_id = p_texto and p.situacao in ('na_fila', 'publicando')) then\n    raise exception 'blog: o texto % tem pedido de publicação aberto",
                                           "  if false then\n    raise exception 'blog: o texto % tem pedido de publicação aberto")]),
    ("ficha mexida com pedido aberto", "p9", [("    if exists (select 1 from blog.pedidos p where p.ficha_id = p_id and p.situacao in ('na_fila', 'publicando')) then", "    if false then")]),
    ("ficha apontada para outro texto com pedido aberto", "u2", [("  if exists (select 1 from blog.pedidos p where p.ficha_id = p_ficha and p.situacao in ('na_fila', 'publicando')) then\n    raise exception 'blog: há pedido de publicação aberto com esta ficha' using errcode = 'MB002';\n  end if;\n  if p_decisao is null",
                                                                  "  if p_decisao is null")]),
    ("capa sem descrição passa", "r6", [("     and (v.imagem_descricao is null\n          or not exists", "     and (false\n          or not exists")]),
    ("capa sem registro passa", "r6", [("     and (v.imagem_descricao is null\n          or not exists (select 1 from blog.imagens i\n                          where i.texto_id = p_texto and i.caminho = v.imagem and i.removida_em is null)) then",
                                        "     and (v.imagem_descricao is null) then")]),
    ("capa antiga barra a correção", "r6", [("     and v.imagem is distinct from (select a.imagem from blog.versoes a where a.id = t.versao_no_ar_id)\n", "")]),
    ("o motivo do descarte vai ao registro", "f3", [("  perform blog.registrar('conta', 'ficha_descartada', f.texto_id, jsonb_build_object('ficha', p_ficha));",
                                                     "  perform blog.registrar('conta', 'ficha_descartada', f.texto_id, jsonb_build_object('ficha', p_ficha, 'motivo', p_motivo));")]),
    ("rascunho para trás vira pedido", "r3", [("  if not blog.rascunho_em_dia(v, t.versao_no_ar_id) then\n    raise exception 'blog: o texto no ar mudou depois que este rascunho começou",
                                               "  if false then\n    raise exception 'blog: o texto no ar mudou depois que este rascunho começou")]),
    ("cancelar com a publicação rodando", "r4", [("  if p.situacao = 'publicando' and p.iniciado_em > clock_timestamp() - interval '30 minutes' then", "  if false then")]),
    ("correção muda a data", "r4", [("      atualizado = case when t.publicado is null or p.modo = 'texto' then v_agora::date else t.atualizado end", "      atualizado = v_agora::date")]),
    ("publicar de novo troca a data de publicação", "r4", [("      publicado = coalesce(t.publicado, v_agora::date),", "      publicado = v_agora::date,")]),
    ("falha em pedido que já está no ar", "r5", [("  if p.situacao = 'no_ar' then\n    raise exception 'blog: o pedido % já está no ar'", "  if false then\n    raise exception 'blog: o pedido % já está no ar'")]),
    # correção e atualização
    ("atualização sem dizer o que mudou", "u2", [("    if p_modo = 'texto' and v_o_que is null then", "    if false then")]),
    ("publica igual ao que está no ar", "u2", [("    if not exists (select 1 from blog.links_de_entrada(p_texto) e)\n       and v.conteudo_sha256 = (select a.conteudo_sha256 from blog.versoes a where a.id = t.versao_no_ar_id) then", "    if false then")]),
    # gatilhos
    ("pedido fechado muda", "g1", [("  if old.situacao in ('no_ar', 'falhou') then\n    raise exception 'blog: o pedido % já fechou", "  if false then\n    raise exception 'blog: o pedido % já fechou")]),
    ("versão congelada muda", "g1", [("    if old.congelada_em is not null then\n      raise exception 'blog: a versão % está congelada", "    if false then\n      raise exception 'blog: a versão % está congelada")]),
    ("registro apagável", "g1", [("create trigger registro_so_acrescenta before update or delete on blog.registro", "create trigger registro_so_acrescenta before update on blog.registro")]),
    ("registro com truncate", "g1", [("create trigger registro_sem_truncate before truncate on blog.registro\n  for each statement execute function blog.so_acrescenta();\n", "")]),
    ("versão apagável", "g1", [("create trigger versoes_nao_apaga before delete on blog.versoes\n  for each row execute function blog.so_acrescenta();\n", "")]),
    ("endereço muda depois de publicado", "g1", [("    if old.publicado is not null and (new.endereco is distinct from old.endereco or new.publicado is distinct from old.publicado",
                                                  "    if false and (new.endereco is distinct from old.endereco or new.publicado is distinct from old.publicado")]),
    ("texto aponta versão de outro texto", "g1", [("      and not exists (select 1 from blog.versoes v where v.id = new.versao_atual_id and v.texto_id = new.id))",
                                                   "      and not exists (select 1 from blog.versoes v where v.id = new.versao_atual_id))")]),
    # números, leituras da tela e registro
    ("dado de cliente sem autorização", "n1", [("    case when n.fonte_tipo in ('propria', 'cliente') and n.autorizado_por is null then 'autorizado_por' end,\n", "")]),
    ("exemplo de conta pede fonte", "n1", [("  select case when n.exemplo_de_conta then '{}'::text[] else array_remove(array[", "  select case when false then '{}'::text[] else array_remove(array[")]),
    ("a lista traz o corpo", "l1", [("                     'titulo', va.titulo, 'titulo_seo', va.titulo_seo, 'descricao', va.descricao, 'autor', va.autor,",
                                     "                     'titulo', va.titulo, 'titulo_seo', va.titulo_seo, 'descricao', va.descricao, 'autor', va.autor, 'corpo', va.corpo,")]),
    ("o registro guarda o nome de quem deu o OK", "l1", [("  perform blog.registrar('conta', 'autoria_ok', p_texto, jsonb_build_object('autorizacao', v_id));",
                                                          "  perform blog.registrar('conta', 'autoria_ok', p_texto, jsonb_build_object('autorizacao', v_id, 'ok_de', p_ok_de));")]),
    # a ficha de onde o texto nasceu, quando o tipo muda depois
    ("a decisão da ficha de onde o texto nasceu muda", "c1", [(NASCEU, "  if f.texto_nasceu_daqui and p_decisao is distinct from 'novo' then")]),
    ("a ficha de onde o texto nasceu aceita atualizar", "c1", [(NASCEU, "  if f.texto_nasceu_daqui and f.decisao is not null then")]),
    ("a ficha de onde o texto nasceu nunca recebe a decisão", "c1", [(NASCEU, "  if f.texto_nasceu_daqui then")]),
    ("a decisão solta a ficha do texto", "c1", [("      texto_id = case when f.texto_nasceu_daqui then x.texto_id else p_texto end,", "      texto_id = p_texto,")]),
    ("a decisão sai do registro do texto", "c1", [("  perform blog.registrar('conta', 'ficha_decisao', case when f.texto_nasceu_daqui then f.texto_id else p_texto end,", "  perform blog.registrar('conta', 'ficha_decisao', p_texto,")]),
    # o rascunho pela metade, e o formato cobrado no pedido e na importação
    ("o formato do grupo volta a barrar o rascunho", "c2", [("  constraint versoes_grupo check (length(grupo) <= 60),", "  constraint versoes_grupo check (grupo ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(grupo) <= 60),")]),
    ("a imagem com espaço volta a barrar o rascunho", "c2", [("  constraint versoes_imagem check (length(imagem) <= 500),", "  constraint versoes_imagem check (length(imagem) <= 500 and imagem !~ '[[:space:][:cntrl:]]'),")]),
    ("a pergunta sem resposta volta a barrar o rascunho", "c2", [("check (blog.faq_de_rascunho(faq));", "check (blog.faq_valida(faq));")]),
    ("a lista vazia de perguntas não vira nulo no rascunho", "c2", [("  if p_campos ? 'faq' then n.faq := nullif(nullif(p_campos -> 'faq', 'null'::jsonb), '[]'::jsonb); end if;", "  if p_campos ? 'faq' then n.faq := nullif(p_campos -> 'faq', 'null'::jsonb); end if;")]),
    ("a lista vazia de perguntas não vira nulo na importação", "c2", [("            nullif(nullif(p_campos -> 'faq', 'null'::jsonb), '[]'::jsonb), v_uid, v_email, repeat('0', 64), now(),", "            nullif(p_campos -> 'faq', 'null'::jsonb), v_uid, v_email, repeat('0', 64), now(),")]),
    ("o pedido não cobra o formato", "c2", [("  if cardinality(v_falta) > 0 then\n    raise exception 'blog: há campo do post fora do formato' using errcode = 'MB016'", "  if false then\n    raise exception 'blog: há campo do post fora do formato' using errcode = 'MB016'")]),
    ("a importação não cobra o formato", "c2", [("  if cardinality(v_fora) > 0 then\n    raise exception 'blog: há campo do post fora do formato' using errcode = '23514'", "  if false then\n    raise exception 'blog: há campo do post fora do formato' using errcode = '23514'")]),
    ("imagem com espaço vai ao pedido", "c2", [("    case when v.imagem ~ '[[:space:][:cntrl:]]' then 'imagem' end,\n", "")]),
    ("grupo fora do formato vai ao pedido", "c2", [("    case when v.grupo !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'grupo' end,\n", "")]),
    ("guia fora do formato vai ao pedido", "c2", [("    case when v.guia !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'guia' end,\n", "")]),
    ("serviço fora do formato vai ao pedido", "c2", [("    case when v.servico !~ '^/[a-z0-9-]+(/[a-z0-9-]+)*/$' then 'servico' end,\n", "")]),
    ("autor fora do formato vai ao pedido", "c2", [("    case when v.autor !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'autor' end,\n", "")]),
    ("pergunta sem resposta vai ao pedido", "c2", [("    case when not blog.faq_valida(v.faq) then 'faq' end\n", "    null\n")]),
    ("o rascunho guarda pergunta com chave que não existe", "t1", [("                                where c.key not in ('pergunta', 'resposta')\n                                   or jsonb_typeof(c.value)", "                                where jsonb_typeof(c.value)")]),
    ("o rascunho guarda pergunta que não é texto", "c2", [("\n                                   or jsonb_typeof(c.value) not in ('string', 'null'))", ")")]),
    ("o rascunho guarda item de pergunta que não é objeto", "c2", [("       where case when jsonb_typeof(e) <> 'object' then true", "       where case when jsonb_typeof(e) <> 'object' then false")]),
    ("o rascunho guarda pergunta maior que o limite", "c2", [("                    or length(coalesce(e ->> 'pergunta', '')) > 500\n", "")]),
    ("o rascunho guarda resposta maior que o limite", "c2", [("                    or length(coalesce(e ->> 'resposta', '')) > 5000\n", "")]),
    ("o rascunho guarda mais de vinte perguntas", "c2", [("between 1 and 20\n    and not exists (\n      select 1 from jsonb_array_elements(p) e\n       where case when", "between 1 and 2000\n    and not exists (\n      select 1 from jsonb_array_elements(p) e\n       where case when")]),
    # a imagem removida
    ("a imagem removida segura o caminho", "c3", [("on blog.imagens (texto_id, caminho) where removida_em is null;", "on blog.imagens (texto_id, caminho);")]),
    ("duas imagens que valem no mesmo caminho", "c3", [("create unique index imagens_caminho_unico on", "create index imagens_caminho_unico on")]),
    # a conclusão que não repete a troca no banco
    ("a troca que passa do tamanho aborta a conclusão", "c4", [("    if found and blog.ocorrencias(sv.corpo, l.trecho_antes) = 1\n       and length(replace(sv.corpo, l.trecho_antes, l.trecho_depois)) <= 600000 then", "    if found and blog.ocorrencias(sv.corpo, l.trecho_antes) = 1 then")]),
    ("a troca que o banco não repete não marca a origem", "c4", [(MARCA, "      null;")]),
    ("a marca da origem vem com o sha novo", "c4", [(MARCA, "      update blog.textos x set conferir_com_o_site = true, arquivo_sha = coalesce(e ->> 'arquivo_sha', x.arquivo_sha) where x.id = s.id;")]),
    ("a origem a conferir não vai na resposta", "c4", [("      v_conferir := v_conferir || to_jsonb(s.id);", "      null;")]),
    ("a publicação que saiu sem a troca não marca o texto", "c4", [(FORA, "    atualizado = p.atualizado, arquivo_sha = p_arquivo_sha, conferir_com_o_site = false")]),
    ("o texto a conferir não vai na resposta", "c4", [("    v_conferir := v_conferir || to_jsonb(v_texto);", "    null;")]),
    # cancelar com a publicação em andamento
    ("a publicação que termina não tira a marca", "c5", [(FORA, "    atualizado = p.atualizado, arquivo_sha = p_arquivo_sha, conferir_com_o_site = (v_fora or x.conferir_com_o_site)")]),
    ("cancelar publicando não marca o texto", "c5", [(CANCELA, "  if false then\n    update blog.textos x set conferir_com_o_site = true where x.id = v_texto;")]),
    ("cancelar na fila marca o texto", "c5", [(CANCELA, "  if true then\n    update blog.textos x set conferir_com_o_site = true where x.id = v_texto;")]),
    ("o endereço muda com o texto marcado", "c5", [("  if t.conferir_com_o_site then\n    raise exception 'blog: o texto está marcado", "  if false then\n    raise exception 'blog: o texto está marcado")]),
    ("a retomada não renova o prazo de cancelar", "c5", [("    update blog.pedidos x set iniciado_em = clock_timestamp() where x.id = p.id returning * into p;\n", "")]),
    # duas trocas no mesmo trecho
    ("duas trocas aceitas no mesmo trecho", "c6", [("    raise exception 'blog: outro link aceito já troca este mesmo trecho do texto de origem' using errcode = 'MB052';", "    null;")]),
    ("link recusado ou só sugerido segura o trecho", "c6", [(OUTRO, "        where k.de_texto_id = l.de_texto_id and k.id <> l.id\n")]),
    ("o mesmo trecho em outra origem é barrado", "c6", [(OUTRO, "        where k.id <> l.id and k.situacao = 'aceito'\n")]),
    ("aceitar de novo o mesmo link é barrado", "c6", [(OUTRO, "        where k.de_texto_id = l.de_texto_id and k.situacao = 'aceito'\n")]),
    ("a troca que já foi ao site deixa de segurar o trecho", "c6", [("          and k.trecho_antes = l.trecho_antes) then", "          and k.trecho_antes = l.trecho_antes and k.aplicado_em is null) then")]),
    ("outro trecho da mesma origem é barrado", "c6", [("        where k.de_texto_id = l.de_texto_id and k.id <> l.id and k.situacao = 'aceito'\n          and k.trecho_antes = l.trecho_antes) then", "        where k.de_texto_id = l.de_texto_id and k.id <> l.id and k.situacao = 'aceito') then")]),
    # o link de entrada e o texto que não mudou
    ("link aceito não sai sem mudança no texto", "c7", [("    if not exists (select 1 from blog.links_de_entrada(p_texto) e)\n       and v.conteudo_sha256 =", "    if v.conteudo_sha256 =")]),
    ("link que já foi ao site volta a valer", "c8", [("     and l.aplicado_em is null\n     and l.trecho_antes is not null", "     and l.trecho_antes is not null")]),
    # ao mesmo tempo
    ("gravação sem trava no texto", "x1", [("    'grupo', 'guia', 'servico', 'autor', 'faq', 'teve_ia', 'relacao_comercial']);\n  select * into t from blog.textos x where x.id = p_texto for no key update;",
                                            "    'grupo', 'guia', 'servico', 'autor', 'faq', 'teve_ia', 'relacao_comercial']);\n  select * into t from blog.textos x where x.id = p_texto;")]),
    ("pedido sem trava no texto", "x2", [("  select * into t from blog.textos x where x.id = p_texto for no key update;\n  if not found then\n    raise exception 'blog: texto inexistente' using errcode = 'P0002';\n  end if;\n  if p_versao is distinct from t.versao_atual_id then",
                                          "  select * into t from blog.textos x where x.id = p_texto;\n  if not found then\n    raise exception 'blog: texto inexistente' using errcode = 'P0002';\n  end if;\n  if p_versao is distinct from t.versao_atual_id then")]),
    ("robô sem trava no texto", "x3", [("  select * into t from blog.textos x where x.id = p_texto for no key update;\n  if not found then\n    raise exception 'blog: texto inexistente' using errcode = 'P0002';\n  end if;\n  select * into p from blog.pedidos x where x.texto_id = p_texto and x.situacao in ('na_fila', 'publicando') for update;",
                                        "  select * into t from blog.textos x where x.id = p_texto;\n  if not found then\n    raise exception 'blog: texto inexistente' using errcode = 'P0002';\n  end if;\n  select * into p from blog.pedidos x where x.texto_id = p_texto and x.situacao in ('na_fila', 'publicando');")]),
    ("gravar em isolamento alto", "x4", [("  if current_setting('transaction_isolation') <> 'read committed' then\n    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n  end if;\n  return v_uid;",
                                          "  return v_uid;")]),
    ("robô conclui em isolamento alto", "x4", [(ISOLAMENTO + "  if p_links is null", "  if p_links is null")]),
    ("a trava comum não trava o texto", "x6", [("  perform 1 from blog.textos x where x.id = p_texto for no key update;\n  if exists", "  perform 1 from blog.textos x where x.id = p_texto;\n  if exists")]),
    ("gravar a ficha sem travar a ficha", "x7", [("    select * into f from blog.fichas x where x.id = p_id for update;", "    select * into f from blog.fichas x where x.id = p_id;")]),
    ("pedir sem travar a ficha", "x8", [("x.texto_id = p_texto and x.fechada_em is null for update;", "x.texto_id = p_texto and x.fechada_em is null;")]),
    ("checagem sem travar o texto", "x9", [("  select * into t from blog.textos x where x.id = v_texto for no key update;\n  select * into v from blog.versoes x where x.id = p_versao;",
                                           "  select * into t from blog.textos x where x.id = v_texto;\n  select * into v from blog.versoes x where x.id = p_versao;")]),
    ("cancelar sem travar o texto e o pedido", "x10", [("  perform 1 from blog.textos x where x.id = v_texto for no key update;\n  select * into p from blog.pedidos x where x.id = p_pedido for update;\n  if p.situacao in",
                                                        "  select * into p from blog.pedidos x where x.id = p_pedido;\n  if p.situacao in")]),
    ("aceitar o link sem travar o texto de origem", "x11", [("  perform 1 from blog.textos x where x.id in (v_de, v_para) order by x.id for no key update;\n", "")]),
    # travas da aplicação
    ("aplica duas vezes", "z1", [("  if to_regnamespace('blog') is not null or to_regnamespace('blog_publicacao') is not null then", "  if false then")]),
    ("aplica sem bypassrls", "z2", [("  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then", "  if false then")]),
    ("aproveita um papel que já existia", "z3", [("  if exists (select 1 from pg_catalog.pg_roles where rolname = 'blog_publicador') then", "  if false then")]),
    ("aplica sem a saas_geo", "z4", [("  if to_regprocedure('saas.e_membro()') is null then", "  if false then")]),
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
    for nome, _, trocas in lista:   # trecho velho falha antes de subir container
        mutar(sql, trocas, nome)
    filhos = [subprocess.Popen([sys.executable, "-I", "-X", "utf8", __file__, "--parte", str(i), *args[:1]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
              for i in range(PARTES)]
    saidas = [f.communicate()[0].decode("utf-8", "replace") for f in filhos]
    linhas = [x for s in saidas for x in s.splitlines() if x.startswith(("MUT ", "ORIGINAL"))]
    for x in linhas:
        if "morreu" not in x:
            print(x)
    mortos = sum(": morreu" in x for x in linhas)
    print(f"mutantes da saas_blog_1: {mortos} de {len(lista)} mortos, cada um no caso esperado")
    if any(f.returncode for f in filhos):
        for i, f in enumerate(filhos):
            if f.returncode and "MUT " not in saidas[i]:
                print(f"parte {i} saiu {f.returncode}: {saidas[i][-800:]}")
        return 1
    return 0 if mortos == len(lista) else 1


if __name__ == "__main__":
    sys.exit(main())
