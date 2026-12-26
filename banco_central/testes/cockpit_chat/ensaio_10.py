"""Ensaio e mutantes da cockpit_10 (MOT-563) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit_chat/ensaio_10.py             # os casos e as travas da aplicação
  python -I banco_central/testes/cockpit_chat/ensaio_10.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), aplica a
saas_chat_1 até a saas_chat_4, como em produção, e ensaia a cockpit_10 em cópias desse banco, PARTES ao mesmo
tempo no mesmo container (padrão 3).
Os casos estão no 10_conferir_contatos_do_hubspot.sql. Aqui entram mais quatro tipos:
  j1  a pergunta vale no banco (os 3 minutos da função) por mais tempo do que a function leva para respondê-la (o
      PRAZO_MS do atender.ts mais o TETO_GRAVACAO_MS do registro.ts), com 30 s de folga
  x1  a migração não muda nada que já existia: funções (corpo, dono e acesso), tabelas, visões, colunas, políticas e
      esquemas de cockpit, banco_central, saas e saas_chat são os mesmos antes e depois
  l5  o plano da consulta, com 1.000 contatos e massa do tamanho da produção: cada passo é calculado uma vez, nenhum é
      relido por contato e nenhuma tabela é varrida inteira mais de uma vez (buscar pelo índice a cada contato pode). É o
      plano da função de verdade, que o auto_explain escreve; o tempo não é prova
  t   as travas: já aplicada (t1), sem a saas_chat_1 (t2), sem a cockpit_4 (t3), outro dono (t4), sem bypassrls (t5) e sem
      as funções da lápide (t6)
Um mutante só conta como morto se a migração trocada aplicou, o ensaio rodou até o fim e o caso dito falhou. O que não
aplicou ou abortou aparece à parte e faz o ensaio sair 1. A massa grande só entra no ensaio original e nos mutantes do l4 e
do l5.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import json
import os
import pathlib
import re
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
import ensaio_1 as e  # noqa: E402

e.NOME = f"cockpit-10-ensaio-{os.getpid()}"
PARTES = int(os.environ.get("PARTES", "3"))
CASOS = "g1 g2 p1 j1 f1 c1 c2 c3 b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 d1 d2 d3 d4 d5 n1 l1 l2 l3 l4 l5 x1".split()
TRAVAS = "t1 t2 t3 t4 t5 t6".split()
ESCALA = ("l4", "l5")
SQL = pathlib.Path(os.environ.get("MIGRACAO") or e.achar("cockpit_10_conferir_contatos_do_hubspot")).read_text(encoding="utf-8")
TESTE = (AQUI / "10_conferir_contatos_do_hubspot.sql").read_text(encoding="utf-8")

# Tudo o que já existia nos quatro esquemas, numa linha por objeto. A função nova fica de fora.
ESQUEMAS = "('cockpit', 'banco_central', 'saas', 'saas_chat')"
FOTO = f"""
select md5(coalesce(string_agg(x.l, E'\\n' order by x.l), '')) from (
  select 'f ' || p.oid::regprocedure::text || ' ' || md5(pg_get_functiondef(p.oid)) || ' ' || coalesce(p.proacl::text, '-') || ' ' || p.proowner::regrole::text l
    from pg_proc p
   where p.pronamespace::regnamespace::text in {ESQUEMAS} and p.prokind in ('f', 'p')
     and p.oid is distinct from to_regprocedure('cockpit.conferir_contatos_do_hubspot(bigint,jsonb)')
  union all
  select 'r ' || c.oid::regclass::text || ' ' || c.relkind::text || ' ' || coalesce(c.relacl::text, '-') || ' ' || c.relowner::regrole::text || ' ' || c.relrowsecurity::text || c.relforcerowsecurity::text
    from pg_class c where c.relnamespace::regnamespace::text in {ESQUEMAS}
  union all
  select 'c ' || a.attrelid::regclass::text || '.' || a.attname || ' ' || a.atttypid::regtype::text || ' ' || coalesce(a.attacl::text, '-')
    from pg_attribute a join pg_class c on c.oid = a.attrelid
   where c.relnamespace::regnamespace::text in {ESQUEMAS} and a.attnum > 0 and not a.attisdropped
  union all
  select 'v ' || v.schemaname || '.' || v.viewname || ' ' || md5(v.definition) from pg_views v where v.schemaname in {ESQUEMAS}
  union all
  select 'p ' || o.schemaname || '.' || o.tablename || ' ' || o.policyname || ' ' || o.cmd || ' ' || o.roles::text || ' ' || coalesce(o.qual, '-') || ' ' || coalesce(o.with_check, '-')
    from pg_policies o where o.schemaname in {ESQUEMAS}
  union all
  select 'n ' || n.nspname || ' ' || coalesce(n.nspacl::text, '-') from pg_namespace n where n.nspname in {ESQUEMAS}) x
"""
foto_antes = [""]

F = "cockpit.conferir_contatos_do_hubspot(bigint, jsonb)"
GRANT = f"grant execute on function {F} to authenticated;"
BLOQUEADAS = "select b.pessoa_id from cockpit.pessoas_bloqueadas() b where b.pessoa_id is not null"
PELA_PESSOA = "select k.n from casou k where exists (select 1 from bloqueadas b where b.pessoa_id = k.pessoa_id)"
CHAVES = "banco_central.chaves_lapide(null, x.emails, null, o.c ->> 'id',"
V1 = "    select h.n from hashes h cross join lateral unnest(h.v1) x(hash)\n      join banco_central.lapides l on l.versao_hash = 1 and l.chave_hash = x.hash\n"
NAO = "where r.excluido_em is null and r.interesse = 'nao'),"
CONTA = "count(*) filter (where not v.bloqueado and "
# o motivo 7: o outro cadastro da mesma pessoa
DIVIDE = "where k.pessoa_id in (select k1.pessoa_id from direto d1 join casou k1 on k1.n = d1.n)\n"
PELA_PESSOA_EM_COMUM = "    select k.n from casou k " + DIVIDE + "    union\n"
COMENTARIO = "    -- a chave em comum, mesmo que ela não seja de ninguém do banco\n"
EM_COMUM = "where k.chave in (select k1.chave from direto d1 join c_chave k1 on k1.n = d1.n)),"
PELA_CHAVE_EM_COMUM = "    union\n" + COMENTARIO + "    select k.n from c_chave k " + EM_COMUM
# o endereço dobrado e o slug que não é de perfil
DOBRADO = "regexp_replace(v #>> '{}', '^.*/in/(https?:)', '\\1', 'i')"
GRAVADO = "regexp_replace(p.linkedin_url, '^.*/in/(https?:)', '\\1', 'i')"
PERFIL = "'^([a-z0-9_-]|%[89a-f][0-9a-f])+$'"
INVISIVEIS = "'%c2%([89]|a[0d])|%e2%80%(8[0-9abef]|a[89a-f]|8[cd]$)|%e2%81%(9f|a)|%e3%80%80|%ef%bb%bf'"
JUNTA = "from c left join par q on q.n = c.n left join fora f on f.n = c.n)"
VISTO = SQL.replace("\r\n", "\n")
VISTO = VISTO[VISTO.index("  visto as materialized ("):VISTO.index("  select jsonb_build_object(\n    'contatos'")]
# a forma do head 9e85746: a conta de cada contato refeita na leitura dele
VISTO_POR_CONTATO = """  visto as (
    select c.n, c.id, exists (select 1 from fora f where f.n = c.n) bloqueado,
           (select count(distinct k.pessoa_id) from casou k where k.n = c.n) pessoas,
           (select min(k.pessoa_id) from casou k where k.n = c.n) pessoa_id,
           exists (select 1 from casou k where k.n = c.n and k.por = 'hubspot_id') por_hubspot,
           exists (select 1 from casou k where k.n = c.n and k.por = 'email') por_email,
           exists (select 1 from casou k where k.n = c.n and k.por = 'linkedin') por_linkedin
    from c)
"""
# (nome, caso que tem de falhar, de, para)
M = [
    # acesso
    ("privilégio padrão fica na função", "g1", f"revoke all on function {F} from public, anon, authenticated, service_role;", ""),
    ("sem o acesso da conta logada", "g1", GRANT, ""),
    ("abre a lapide_contem para a conta logada", "g1", GRANT, GRANT + "\ngrant execute on function banco_central.lapide_contem(text[]) to authenticated;"),
    ("definer vira invoker", "g1", "security definer\n", "security invoker\n"),
    ("search_path solto", "g1", "set search_path = pg_catalog, pg_temp\n", ""),
    ("search_path em outra ordem", "g1", "set search_path = pg_catalog, pg_temp\n", "set search_path = pg_temp, pg_catalog\n"),
    ("search_path diferente do das funções mais novas", "g1", "set search_path = pg_catalog, pg_temp\n", "set search_path = ''\n"),
    ("sem conferir o membro", "g2", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("pergunta de outra pessoa", "p1", " and m.autor = auth.uid()", ""),
    ("pergunta fechada", "p1", " and u.situacao = 'aberta'", ""),
    ("pergunta mascarada", "p1", " and m.mascarada_em is null", ""),
    ("pergunta aberta para sempre", "p1", "\n      and u.aberta_em > now() - interval '3 minutes'", ""),
    ("pergunta vale 5 minutos", "p1", "interval '3 minutes'", "interval '5 minutes'"),
    ("pergunta vale 1 minuto", "p1", "interval '3 minutes'", "interval '1 minute'"),
    ("pergunta vale menos que o prazo da function", "j1", "interval '3 minutes'", "interval '2 minutes'"),
    ("sem conferir a pergunta", "p1", "  if not found then\n    return;\n  end if;\n", ""),
    # formato
    ("1.001 contatos", "f1", "jsonb_array_length(p_contatos) > 1000", "jsonb_array_length(p_contatos) > 1001"),
    ("só 999 contatos", "f1", "jsonb_array_length(p_contatos) > 1000", "jsonb_array_length(p_contatos) > 999"),
    ("campo a mais", "f1", "                         when (c - array['id', 'emails', 'linkedin', 'bloqueado']) <> '{}'::jsonb then true\n", ""),
    ("id com letra", "f1", "'^[0-9]{1,20}$'", "'^[0-9a-z]{1,20}$'"),
    ("id com 21 dígitos", "f1", "'^[0-9]{1,20}$'", "'^[0-9]{1,21}$'"),
    ("id com espaço", "f1", "'^[0-9]{1,20}$'", "'^[0-9 ]{1,20}$'"),
    ("id repetido", "f1", "\n     or (select count(distinct c ->> 'id') from jsonb_array_elements(p_contatos) c) <> jsonb_array_length(p_contatos) then", " then"),
    ("lista faltando", "f1", "                         when jsonb_typeof(c -> 'emails') is distinct from 'array'\n                           or jsonb_typeof(c -> 'linkedin') is distinct from 'array' then true\n", ""),
    ("51 e-mails", "f1", "jsonb_array_length(c -> 'emails') > 50", "jsonb_array_length(c -> 'emails') > 51"),
    ("só 49 e-mails", "f1", "jsonb_array_length(c -> 'emails') > 50", "jsonb_array_length(c -> 'emails') > 49"),
    ("11 perfis", "f1", "jsonb_array_length(c -> 'linkedin') > 10", "jsonb_array_length(c -> 'linkedin') > 11"),
    ("texto de 501 caracteres", "f1", "length(v #>> '{}') > 500", "length(v #>> '{}') > 501"),
    ("item que não é texto", "f1", "where jsonb_typeof(v) <> 'string' or length", "where length"),
    # sem a conferência, o texto, o número e o nulo ainda dão 22023 na conversão para boolean: quem mata é a chave que falta
    ("bloqueado deixa de ser obrigatório", "f1", "                         when jsonb_typeof(c -> 'bloqueado') is distinct from 'boolean' then true\n", ""),
    # casamento
    ("sem casar pelo id do HubSpot", "c1", "on btrim(p.hubspot_id) = c.id", "on false"),
    ("id do HubSpot gravado com espaço não casa", "c1", "on btrim(p.hubspot_id) = c.id", "on p.hubspot_id = c.id"),
    ("sem casar pelo e-mail de contatos", "c1", "on lower(btrim(ct.valor)) = e.email", "on false"),
    ("e-mail gravado com maiúscula não casa", "c1", "on lower(btrim(ct.valor)) = e.email", "on btrim(ct.valor) = e.email"),
    ("e-mail gravado com espaço não casa", "c1", "on lower(btrim(ct.valor)) = e.email", "on lower(ct.valor) = e.email"),
    ("telefone casa como e-mail", "c1", "where ct.tipo = 'email' and ct.pessoa_id is not null", "where ct.pessoa_id is not null"),
    ("sem casar pelo e-mail da chave", "c1", "on lower(btrim(substr(p.chave, 7))) = e.email", "on false"),
    ("sem casar pelo perfil da chave", "c1", "join banco_central.pessoas p on p.chave = s.chave\n", "join banco_central.pessoas p on false\n"),
    ("sem casar pelo perfil gravado", "c1", "     where p.chave not like 'linkedin:%' and p.linkedin_url ~* '/in/'),", "     where false),"),
    ("perfil gravado em maiúsculas não casa", "c1", "from '(?i)/in/([^/?#[:space:]]+)')) = s.slug", "from '/in/([^/?#[:space:]]+)')) = s.slug"),
    ("perfil gravado em maiúsculas fica de fora", "c1", "and p.linkedin_url ~* '/in/'),", "and p.linkedin_url ~ '/in/'),"),
    ("sem casar pela chave do id do HubSpot", "c1", "     where k.chave like 'hubspot:%' or k.chave like 'linkedin_md5:%'", "     where k.chave like 'linkedin_md5:%'"),
    ("sem casar pela chave do perfil com símbolo", "c1", "     where k.chave like 'hubspot:%' or k.chave like 'linkedin_md5:%'", "     where k.chave like 'hubspot:%'"),
    ("a chave do id do HubSpot conta como perfil", "c2", "case when k.chave like 'hubspot:%' then 'hubspot_id' else 'linkedin' end", "'linkedin'"),
    ("e-mail do contato sem normalizar", "c1", "select array(select distinct banco_central.email_lapide(v #>> '{}') from", "select array(select distinct v #>> '{}' from"),
    ("perfil do contato sem normalizar", "c1", "from (select banco_central.slug_pct(substring(", "from (select (substring("),
    ("endereço em maiúsculas não vira perfil", "c1", "from '(?i)/in/([^/?#[:space:]]+)')) slug", "from '/in/([^/?#[:space:]]+)')) slug"),
    ("saída fora da ordem", "c1", "end order by v.n), '[]'::jsonb),", "end order by v.id), '[]'::jsonb),"),
    ("duas pessoas e mostra uma", "c2", "when v.pessoas = 1 then jsonb_build_object(", "when v.pessoas >= 1 then jsonb_build_object("),
    ("a pessoa dos dois casamentos conta só no e-mail", "c2", "not v.por_hubspot and v.por_email and not v.por_linkedin)", "not v.por_hubspot and v.por_email)"),
    ("duas pessoas contam como sem par", "c2", CONTA + "v.pessoas = 0)", CONTA + "v.pessoas <> 1)"),
    ("o bloqueado entra na contagem por e-mail", "c2", "'por_email', " + CONTA, "'por_email', count(*) filter (where "),
    ("nome sem corte", "c3", "nullif(left(btrim(p.nome), 200), '')", "nullif(btrim(p.nome), '')"),
    ("cargo sem corte", "c3", "nullif(left(btrim(p.cargo), 200), '')", "nullif(btrim(p.cargo), '')"),
    ("o motivo do bloqueio na saída", "c3", "jsonb_build_object('id', v.id, 'situacao', 'bloqueada')", "jsonb_build_object('id', v.id, 'situacao', 'bloqueada', 'motivo', 'filtro')"),
    ("os e-mails mandados voltam", "c3", "else jsonb_build_object('id', v.id, 'situacao', 'sem_par')",
     "else jsonb_build_object('id', v.id, 'situacao', 'sem_par', 'emails', (select to_jsonb(c.emails) from c where c.n = v.n))"),
    # o filtro único, pela pessoa
    ("sem o filtro único", "b1", "    " + PELA_PESSOA + "\n    union\n", ""),
    ("filtro só com o opt-out", "b2", BLOQUEADAS, "select p.id pessoa_id from banco_central.pessoas p where p.opt_out"),
    ("filtro sem o não quero", "b3", BLOQUEADAS, "select p.id pessoa_id from banco_central.pessoas p where p.opt_out or p.excluido_motivo is not null"),
    ("filtro sem o histórico", "b4", BLOQUEADAS, BLOQUEADAS + " and not exists (select 1 from banco_central.v_historico_pessoa hp where hp.pessoa_id = b.pessoa_id)"),
    ("bloqueio só quando casa com uma pessoa", "b5", PELA_PESSOA, "select k.n from casou k where (select count(distinct k2.pessoa_id) from casou k2 where k2.n = k.n) = 1 and exists (select 1 from bloqueadas b where b.pessoa_id = k.pessoa_id)"),
    # a lápide
    ("sem a lápide da versão 1", "b6", "on l.versao_hash = 1 and l.chave_hash = x.hash\n", "on false\n"),
    ("sem a lápide da versão 0", "b6", "on l.versao_hash = 0 and l.chave_hash = x.hash\n", "on false\n"),
    ("versão 0 conferida como versão 1", "l1", "on l.versao_hash = 0 and l.chave_hash = x.hash\n", "on l.versao_hash = 1 and l.chave_hash = x.hash\n"),
    ("lápide sem o id do HubSpot", "b6", CHAVES, "banco_central.chaves_lapide(null, x.emails, null, null,"),
    ("lápide sem os e-mails", "b6", CHAVES, "banco_central.chaves_lapide(null, null, null, o.c ->> 'id',"),
    ("lápide sem os perfis", "b6", "array(select 'linkedin:' || s from unnest(y.slugs) s)) chaves", "'{}'::text[]) chaves"),
    ("lê o segredo mesmo sem lápide", "l2", "    from c\n    where exists (select 1 from banco_central.lapides)),", "    from c),"),
    ("o hash refeito a cada lápide, como na tem_lapide", "l3", V1, "    select c.n from c join banco_central.lapides l on l.versao_hash = 1 and l.chave_hash = any(banco_central.hashes_lapide(c.chaves))\n"),
    # histórico e inscrição, sem pessoa no banco
    ("sem o histórico pelo id", "b7", "    select c.n from c join banco_central.historico_contatos hc on hc.hubspot_id = c.id where hc.bloqueio is not null\n    union\n", ""),
    ("sem o histórico pelo e-mail", "b7", "    select e.n from c_email e join banco_central.historico_contatos hc on hc.emails @> array[e.email]\n     where hc.bloqueio is not null\n    union\n", ""),
    ("sem o histórico pelo perfil", "b7", "    select s.n from c_perfil s join banco_central.historico_contatos hc on hc.chave_linkedin = s.chave\n     where hc.bloqueio is not null\n    union\n", ""),
    ("histórico sem bloqueio bloqueia pelo id", "b7", "on hc.hubspot_id = c.id where hc.bloqueio is not null", "on hc.hubspot_id = c.id"),
    ("histórico sem bloqueio bloqueia pelo e-mail", "b7", "on hc.emails @> array[e.email]\n     where hc.bloqueio is not null", "on hc.emails @> array[e.email]"),
    ("histórico sem bloqueio bloqueia pelo perfil", "b7", "on hc.chave_linkedin = s.chave\n     where hc.bloqueio is not null", "on hc.chave_linkedin = s.chave"),
    ("sem o não quero pela chave de contato", "b8", "\n    union\n    select k.n from c_chave k\n      join banco_central.inscricoes i on i.chave_contato = k.chave\n      join banco_central.v_respostas r on r.inscricao_id = i.id\n     " + NAO, "),"),
    # tirar só o "excluido_em is null" não muda nada, porque a v_respostas já deixa as excluídas de fora (mutante
    # equivalente, visto em 25/12: sobreviveu sem caso nenhum falhar). O que tem de morrer é ler as respostas sem a
    # visão e sem o filtro
    ("resposta excluída bloqueia", "b8", "join banco_central.v_respostas r on r.inscricao_id = i.id\n     " + NAO,
     "join banco_central.respostas r on r.inscricao_id = i.id\n     where r.interesse = 'nao'),"),
    ("qualquer resposta bloqueia", "b8", NAO, "where r.excluido_em is null),"),
    ("endereço que não é perfil passa", "b9", "    select c.n from c where c.sem_perfil\n    union\n", ""),
    ("endereço em branco bloqueia", "b9", "from jsonb_array_elements(o.c -> 'linkedin') v where btrim(v #>> '{}') <> '') z) s) y),", "from jsonb_array_elements(o.c -> 'linkedin') v) z) s) y),"),
    # o endereço dobrado e o slug torto
    ("o endereço dobrado vale pelo de fora", "b10", DOBRADO, "(v #>> '{}')"),
    ("o dobrado em maiúsculas vale pelo de fora", "b10", DOBRADO, DOBRADO.replace(", 'i')", ")")),
    ("só o dobrado com http vale pelo de dentro", "b10", DOBRADO, DOBRADO.replace("https?:", "http:")),
    ("o dobrado duas vezes vale pelo do meio", "b10", DOBRADO, DOBRADO.replace("^.*/in/", "^.*?/in/")),
    ("o perfil gravado dobrado vale pelo de fora", "b10", GRAVADO, "p.linkedin_url"),
    ("o perfil gravado dobrado em maiúsculas vale pelo de fora", "b10", GRAVADO, GRAVADO.replace(", 'i')", ")")),
    ("sem a trava do slug torto", "b10", "coalesce(z.slug ~ " + PERFIL, "coalesce(z.slug ~ '.'"),
    ("a trava só olha o http codificado", "b10", "coalesce(z.slug ~ " + PERFIL, "coalesce(z.slug !~ '^https?%3a'"),
    ("a trava não olha o http codificado", "b10", "coalesce(z.slug ~ " + PERFIL, "coalesce(z.slug ~ '^([a-z0-9_-]|%[89a-f][0-9a-f]|%3a.*)+$'"),
    ("ponto no slug passa", "b10", PERFIL, PERFIL.replace("[a-z0-9_-]", "[a-z0-9_.-]")),
    ("letra comum codificada passa", "b10", PERFIL, PERFIL.replace("%[89a-f]", "%[0-9a-f]")),
    ("% solto passa", "b10", PERFIL, PERFIL.replace(")+$", "|%$)+$")),
    ("só letra sem acento é perfil", "b10", PERFIL, "'^[a-z0-9_-]+$'"),
    ("sublinhado não é perfil", "b10", PERFIL, PERFIL.replace("0-9_-]", "0-9-]")),
    ("invisível passa", "b10", INVISIVEIS, "'^$'"),
    ("controle e espaço que não quebra passam", "b10", INVISIVEIS, INVISIVEIS.replace("%c2%([89]|a[0d])|", "")),
    ("espaço de largura zero passa", "b10", INVISIVEIS, INVISIVEIS.replace("8[0-9abef]|", "")),
    ("fim de direção passa", "b10", INVISIVEIS, INVISIVEIS.replace("a[89a-f]|", "")),
    ("juntador de emoji no fim passa", "b10", INVISIVEIS, INVISIVEIS.replace("|8[cd]$)", ")")),
    ("juntador de emoji bloqueia também no meio", "b10", INVISIVEIS, INVISIVEIS.replace("8[cd]$)", "8[cd])")),
    ("juntador de palavra passa", "b10", INVISIVEIS, INVISIVEIS.replace("|%e2%81%(9f|a)", "")),
    ("espaço largo passa", "b10", INVISIVEIS, INVISIVEIS.replace("|%e3%80%80", "")),
    ("BOM passa", "b10", INVISIVEIS, INVISIVEIS.replace("|%ef%bb%bf", "")),
    ("o slug torto casa com a chave torta", "b10", "array_agg(distinct s.slug) filter (where s.perfil)", "array_agg(distinct s.slug) filter (where s.slug is not null)"),
    # o sinal do HubSpot e o outro cadastro da mesma pessoa
    ("sem o sinal do HubSpot", "d1", "    select c.n from c where c.bloqueado\n    union\n", ""),
    ("sinal lido sempre como falso", "d1", "(o.c -> 'bloqueado')::boolean bloqueado,", "false bloqueado,"),
    ("o outro cadastro da pessoa passa", "d2", PELA_PESSOA_EM_COMUM, ""),
    ("só o sinal do HubSpot tira o outro cadastro", "d2", DIVIDE, "where k.pessoa_id in (select k1.pessoa_id from c d1 join casou k1 on k1.n = d1.n where d1.bloqueado)\n"),
    ("o outro cadastro só sai se o bloqueado casa com uma pessoa", "d3", DIVIDE,
     "where k.pessoa_id in (select min(k1.pessoa_id) from direto d1 join casou k1 on k1.n = d1.n group by k1.n having count(distinct k1.pessoa_id) = 1)\n"),
    ("o outro cadastro só sai pela primeira pessoa do bloqueado", "d3", DIVIDE,
     "where k.pessoa_id in (select min(k1.pessoa_id) from direto d1 join casou k1 on k1.n = d1.n group by k1.n)\n"),
    ("o cadastro que casa com duas pessoas não sai", "d4", DIVIDE,
     "where (select count(distinct k2.pessoa_id) from casou k2 where k2.n = k.n) = 1 and k.pessoa_id in (select k1.pessoa_id from direto d1 join casou k1 on k1.n = d1.n)\n"),
    ("dois níveis: quem saiu tira um terceiro", "d4", DIVIDE,
     "where k.pessoa_id in (select q2.pessoa_id from direto d1 join casou k1 on k1.n = d1.n join casou q1 on q1.pessoa_id = k1.pessoa_id join casou q2 on q2.n = q1.n)\n"),
    ("um bloqueado tira todo mundo que casa", "d4", DIVIDE, "where exists (select 1 from direto)\n"),
    # a chave em comum que não é de ninguém do banco
    ("a chave em comum não liga ninguém", "d5", PELA_CHAVE_EM_COMUM, "    ),"),
    ("só o sinal do HubSpot passa pela chave em comum", "d5", EM_COMUM, "where k.chave in (select k1.chave from c d1 join c_chave k1 on k1.n = d1.n where d1.bloqueado)),"),
    ("só o e-mail em comum liga", "d5", EM_COMUM, EM_COMUM.replace("on k1.n = d1.n)", "on k1.n = d1.n where k1.chave like 'email:%')")),
    ("só o perfil em comum liga", "d5", EM_COMUM, EM_COMUM.replace("on k1.n = d1.n)", "on k1.n = d1.n where k1.chave like 'linkedin%')")),
    ("a chave em comum só tira quem casa com uma pessoa", "d5", EM_COMUM, "where k.n in (select n from casou) and " + EM_COMUM[6:]),
    ("a chave em comum só tira quem não casa com ninguém", "d5", EM_COMUM, "where k.n not in (select n from casou) and " + EM_COMUM[6:]),
    ("dois níveis pela chave", "d5", EM_COMUM, "where k.chave in (select q2.chave from direto d1 join c_chave k1 on k1.n = d1.n join c_chave q1 on q1.chave = k1.chave join c_chave q2 on q2.n = q1.n)),"),
    ("da chave em comum para a pessoa em comum", "d5", DIVIDE, "where k.pessoa_id in (select q2.pessoa_id from direto d1 join c_chave k1 on k1.n = d1.n join c_chave q1 on q1.chave = k1.chave join casou q2 on q2.n = q1.n union select k1.pessoa_id from direto d1 join casou k1 on k1.n = d1.n)\n"),
    ("um bloqueado tira todo mundo que tem chave", "d5", EM_COMUM, "where exists (select 1 from direto)),"),
    # a conta por contato
    ("a mesma pessoa por duas chaves conta como duas", "c1", "count(distinct k.pessoa_id) pessoas,", "count(*) pessoas,"),
    ("a pessoa mostrada não é a que casou", "c1", "min(k.pessoa_id) pessoa_id,", "min(k.pessoa_id) + 1 pessoa_id,"),
    ("quem casa pelo id e por outra chave não conta no id", "c2", "bool_or(k.por = 'hubspot_id') por_hubspot,", "bool_and(k.por = 'hubspot_id') por_hubspot,"),
    ("quem casa pelo e-mail e pelo perfil não conta no e-mail", "c2", "bool_or(k.por = 'email') por_email,", "bool_and(k.por = 'email') por_email,"),
    ("quem casa pelo e-mail e pelo perfil não conta no perfil", "c2", "bool_or(k.por = 'linkedin') por_linkedin\n", "bool_and(k.por = 'linkedin') por_linkedin\n"),
    ("quem não casa com ninguém some da contagem", "c2", "coalesce(q.pessoas, 0) pessoas,", "q.pessoas,"),
    ("quem não casa com ninguém some da resposta", "c2", JUNTA, JUNTA.replace("left join par", "join par")),
    ("a leitura ignora a lista de bloqueados", "b1", "f.n is not null bloqueado,", "false bloqueado,"),
    ("a leitura só olha os bloqueados diretos", "d2", JUNTA, JUNTA.replace("left join fora f", "left join direto f")),
    # a escala: o plano. Só a fora, a par e a visto têm mutante do "materialized": cada uma é lida uma vez só, e sem a
    # palavra o Postgres a embute em quem lê. A direto é lida duas vezes (na fora) e a casou, em três passos (direto, fora e
    # par): com mais de uma leitura ele já calcula uma vez só, e tirar a palavra delas não muda nada (mutante equivalente)
    ("a conta refeita a cada contato", "l5", VISTO, VISTO_POR_CONTATO),
    ("a lista de bloqueados sem conta própria", "l5", "  fora as materialized (", "  fora as ("),
    ("a conta por contato sem passo próprio", "l5", "  par as materialized (", "  par as ("),
    ("a leitura dos contatos sem passo próprio", "l5", "  visto as materialized (", "  visto as ("),
    # uma tabela varrida inteira a cada contato: nenhum passo é relido, e o resultado é o mesmo
    ("o banco inteiro lido a cada contato", "l5", "    select c.n, p.id pessoa_id, 'hubspot_id'::text por\n      from c join banco_central.pessoas p on btrim(p.hubspot_id) = c.id\n",
     "    select c.n, p.id pessoa_id, 'hubspot_id'::text por\n      from c cross join lateral (select x.id from banco_central.pessoas x where btrim(x.hubspot_id) = c.id offset 0) p\n"),
    # não interferência
    ("o bloqueado conta como sem par", "n1", "'sem_par', " + CONTA, "'sem_par', count(*) filter (where "),
    ("o bloqueado conta nas duas pessoas", "n1", "'mais_de_uma_pessoa', " + CONTA, "'mais_de_uma_pessoa', count(*) filter (where "),
    ("o bloqueado conta no perfil", "n1", "'por_linkedin', " + CONTA, "'por_linkedin', count(*) filter (where "),
    # nada que existia muda
    ("troca a pessoas_bloqueadas", "x1", GRANT, GRANT + "\ncreate or replace function cockpit.pessoas_bloqueadas() returns table (pessoa_id bigint) language sql stable security invoker set search_path = '' as $x$\n"
     "  select b.pessoa_id from (select p.id pessoa_id from banco_central.pessoas p where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n"
     "    union select hp.pessoa_id from banco_central.v_historico_pessoa hp join banco_central.historico_contatos hc on hc.id = hp.contato_id where hc.bloqueio is not null\n"
     "    union select i.pessoa_id from banco_central.inscricoes i join banco_central.v_respostas x on x.inscricao_id = i.id where x.excluido_em is null and x.interesse = 'nao') b $x$;"),
    ("dá leitura de uma tabela à conta logada", "x1", GRANT, GRANT + "\ngrant select on banco_central.historico_contatos to authenticated;"),
    # as travas da aplicação
    ("aplica duas vezes", "t1", "    raise exception 'cockpit_10: já aplicada';", "    null;"),
    ("aplica sem a saas_chat_1", "t2", "    raise exception 'cockpit_10: aplique antes a saas_chat_1_historico_e_registro';", "    null;"),
    ("aplica sem a cockpit_4", "t3", "    raise exception 'cockpit_10: aplique antes a cockpit_4_fila_ajustes';", "    null;"),
    ("aplica com outro dono", "t4", "    raise exception 'cockpit_10: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;", "    null;"),
    ("aplica sem bypassrls", "t5", "    raise exception 'cockpit_10: aplique com um papel que tenha bypassrls, não como %', current_user;", "    null;"),
    ("aplica sem as funções da lápide", "t6", "    raise exception 'cockpit_10: faltam as funções da lápide (lgpd_1_apagar_pessoa)';", "    null;"),
]


def janela_cabe(sql):
    """j1: os minutos da pergunta na função do banco cobrem o prazo da function, com 30 s de folga."""
    function = AQUI.parents[2] / "supabase" / "functions" / "cockpit-chat"

    def ms(arquivo, nome):
        return int(re.search(rf"\b{nome} = ([\d_]+);", (function / arquivo).read_text(encoding="utf-8")).group(1).replace("_", ""))

    m = re.search(r"u\.aberta_em > now\(\) - interval '(\d+) minutes'", sql)
    return bool(m) and int(m.group(1)) * 60_000 >= ms("atender.ts", "PRAZO_MS") + ms("registro.ts", "TETO_GRAVACAO_MS") + 30_000


def nos(no):
    yield no
    for filho in no.get("Plans", []):
        yield from nos(filho)


def uma_vez(saida):
    """l5: no plano da consulta da função, com 1.000 contatos, cada passo é calculado uma vez, nenhum é relido por contato e
    nenhuma tabela é varrida inteira mais de uma vez."""
    planos = []
    for i in re.finditer(r"plan:\s*(?=\{)", saida):
        plano, _ = json.JSONDecoder().raw_decode(saida, i.end())
        if "conferir_contatos" not in plano["Query Text"] and "casou as materialized" in plano["Query Text"]:
            planos.append(plano["Plan"])
    if len(planos) != 1:
        return f"FALHOU: {len(planos)} planos da consulta, esperava 1"
    todos = list(nos(planos[0]))
    for passo in ("c", "casou", "direto", "fora", "par", "visto"):
        voltas = [n["Actual Loops"] for n in todos if n.get("Subplan Name") == f"CTE {passo}"]
        if voltas != [1]:
            return f"FALHOU: o passo {passo} foi calculado {voltas or 'dentro de outro passo'}, esperava [1]"
    lidos = sorted({(n["Actual Loops"], n["CTE Name"]) for n in todos if n.get("CTE Name") and n["Actual Loops"] > 1}, reverse=True)
    if lidos:
        return f"FALHOU: passos lidos mais de uma vez (vezes, passo): {lidos}"
    varridas = sorted({(n["Actual Loops"], n["Relation Name"]) for n in todos if n["Node Type"] == "Seq Scan" and n["Actual Loops"] > 1}, reverse=True)
    return "ok" if not varridas else f"FALHOU: tabelas varridas inteiras mais de uma vez (vezes, tabela): {varridas}"


def mutar(nome, de, para):
    assert SQL.count(de) == 1, f"{nome}: o trecho aparece {SQL.count(de)} vez(es): {de[:80]!r}"
    return SQL.replace(de, para)


def banco(nome, base="chat_base"):
    e.psql(f"drop database if exists {nome} (force)", "postgres", checar=True)
    e.psql(f"create database {nome} template {base}", "postgres", checar=True)


def casos(sql, b, escala=True):
    """Um banco novo, a migração numa transação e os casos. Devolve os casos e as medidas."""
    banco(b)
    s = e.psql(sql, b, "-1")
    if s.returncode != 0:
        return {"aplicar": s.stderr[:400]}, {}
    foto = e.psql(FOTO, b, "-At", checar=True).stdout.strip()
    s = e.psql(TESTE, b, "-At", "-v", f"escala={int(escala)}")
    m = re.search(r"ENSAIO cockpit_10: (\{.*\})", s.stdout)
    if not m:
        return {"abortou": (s.stderr or s.stdout)[-600:]}, {}
    r = json.loads(m.group(1))
    r["x1"] = "ok" if foto == foto_antes[0] else "FALHOU: a migração mudou algo que já existia"
    r["j1"] = "ok" if janela_cabe(sql) else "FALHOU: a pergunta vale no banco menos tempo do que a function leva"
    if escala:
        r["l5"] = uma_vez(s.stderr)
    n = re.search(r"NOTAS cockpit_10: (\{.*\})", s.stdout)
    return r, json.loads(n.group(1)) if n else {}


def trava(k, sql, b):
    papel = "create schema if not exists x; grant usage, create on schema cockpit to {0}; grant usage on schema saas, saas_chat, banco_central to {0}; set local role {0};\n"
    base, antes, msg = {
        "t1": ("chat_base", SQL, "já aplicada"),
        "t2": ("s01_teste_base", "", "aplique antes a saas_chat_1"),
        "t3": ("chat_base", "alter function cockpit.pessoas_bloqueadas() rename to outra;\n", "aplique antes a cockpit_4"),
        "t4": ("chat_base", papel.format("outro_dono"), "aplique como o dono"),
        "t5": ("chat_base", "alter function cockpit.pessoas_bloqueadas() owner to sem_bypass;\n" + papel.format("sem_bypass"), "que tenha bypassrls"),
        "t6": ("chat_base", "alter function banco_central.hashes_lapide(text[]) rename to outra;\n", "faltam as funções da lápide"),
    }[k]
    banco(b, base)
    s = e.psql(antes + sql, b, "-1")
    return "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300]}"


def tudo(sql, b, k=None):
    """k nulo: os casos e as travas. k = uma trava: só ela. k = um caso: só os casos."""
    r, notas = ({}, {}) if k in TRAVAS else casos(sql, b, k is None or k in ESCALA)
    for t in TRAVAS if k is None else [k] if k in TRAVAS else []:
        r[t] = trava(t, sql, b)
    return r, notas


def main():
    assert len({n for n, *_ in M}) == len(M), "nome de mutante repetido"
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.subir()
    try:
        banco("chat_base", "s01_teste_base")
        for m in ("saas_chat_1_historico_e_registro", "saas_chat_2_exclusao_ressalvas", "saas_chat_3_ferramentas_de_leitura", "saas_chat_4_configuracao_das_funcoes"):
            s = e.psql(e.achar(m).read_text(encoding="utf-8"), "chat_base", "-1")
            if s.returncode != 0:
                print(f"a {m} não aplicou: {s.stderr[:500]}")
                return 1
        e.psql("create role outro_dono bypassrls; create role sem_bypass;", "postgres", checar=True)
        foto_antes[0] = e.psql(FOTO, "chat_base", "-At", checar=True).stdout.strip()
        r, notas = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS + TRAVAS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        for k, v in notas.items():
            print(f"  medida ({k}): {v}")
        certos = sum(r.get(k) == "ok" for k in CASOS + TRAVAS)
        print(f"cockpit_10: {certos} de {len(CASOS + TRAVAS)} casos ok")
        if certos != len(CASOS + TRAVAS) or set(r) - set(CASOS + TRAVAS):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            r, _ = tudo(sql, f"mut_{i}", caso)
            e.psql(f"drop database if exists mut_{i} (force)", "postgres")
            return nome, caso, r

        with ThreadPoolExecutor(PARTES) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        mortos = 0
        for nome, caso, r in saida:
            if "aplicar" in r or "abortou" in r:
                print(f"  MUTANTE NÃO RODOU ({caso}): {nome}: {r}")
            elif r.get(caso, "faltou") == "ok" or caso not in r:
                print(f"  MUTANTE VIVO no {caso}: {nome} (falharam: {sorted(k for k, v in r.items() if v != 'ok') or 'nenhum'})")
            else:
                mortos += 1
        if trocas:
            print(f"mutantes da cockpit_10: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
