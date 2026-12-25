"""Ensaio e mutantes da s16_1 (MOT-575) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/s16/ensaio.py             # os casos e a carga simultânea
  python -I banco_central/testes/s16/ensaio.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), sem a
s16_1, e ensaia a s16_1 em cópias desse banco, 4 ao mesmo tempo no mesmo container.
Fora do 1_carga.sql, com duas conexões: s1, duas cargas do mesmo lote ao mesmo tempo dão um sinal só, e nenhuma falha; s2, a
ligação recusada durante a carga espera por ela e tira de vigor o sinal que ela gravou.
Um mutante só conta como morto se o caso dito rodou e falhou: banco que não subiu ou ensaio abortado aparece como vivo.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import io
import json
import os
import pathlib
import re
import sys
import tarfile
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
import ensaio_1 as e  # noqa: E402

e.NOME = f"s16-ensaio-{os.getpid()}"
SQL = pathlib.Path(os.environ.get("MIGRACAO") or e.achar("s16_1_vaga_como_sinal")).read_text(encoding="utf-8")
TESTE = (AQUI / "1_carga.sql").read_text(encoding="utf-8")
CASOS = [*re.findall(r"^create function pg_temp\.caso_(\w+)\(", TESTE, re.M), "s1", "s2"]


def arvore():
    """A pasta banco_central em tar, com LF, sem a s16_1 e sem os casos do S01 (só o preparo da cadeia)."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((e.RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(e.RAIZ).as_posix()
            if not f.is_file() or "s16_1_" in rel or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes().replace(b"\r\n", b"\n") if f.suffix in (".sql", ".sh") else f.read_bytes()
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def num_banco(b, sql, *extra):
    """Um psql só (cada docker exec custa caro): banco novo, copiado da cadeia, a migração numa transação e o que vier depois.

    O papel é do servidor inteiro, não do banco: cada banco usa o seu, para a criação dele ser ensaiada toda vez.
    """
    todo = (f"drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;\n"
            f"\\c {b}\nbegin;\n{sql}\ncommit;\n" + "".join(extra) + f"\n\\c postgres\ndrop database {b} (force);\n")
    return e.psql(todo.replace("s16_captura", f"s16_captura_{b}"), "postgres", "-At")


def casos(sql, b):
    s = num_banco(b, sql, TESTE)
    m = re.search(r"ENSAIO s16_1: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


def simultaneas(sql, b, k):
    """A segunda conexão começa com a carga da primeira ainda aberta, e a primeira só confirma quando a segunda está parada numa
    trava. s1: a segunda é outra carga do mesmo lote. s2: a segunda recusa a ligação."""
    lote = ("select banco_central.s16_carga(jsonb_build_object('formato', 's16-1', 'lido_em', (now() at time zone 'America/Sao_Paulo')::date, 'leituras', "
            "'[{\"fonte\": \"portal_solides\", \"situacao\": \"lida\"}]'::jsonb, 'vagas', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', "
            "'identificador', 'aurora', 'empresa', 'Aurora', 'numero', '1', 'titulo', 'Redator', 'pais', 'BR', 'grupo', 'conteudo', 'nivel', 4, "
            "'link', 'https://aurora.vagas.solides.com.br/vaga/1')))) - 'carga_id';")
    esperar = ("do $$ begin for i in 1..300 loop perform pg_stat_clear_snapshot(); exit when {}; perform pg_sleep(0.1); "
               "if i = 300 then raise exception 'a outra sessão não chegou'; end if; end loop; end $$;")
    aqui = "a.datname = current_database() and a.pid <> pg_backend_pid()"
    antes = f"""drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;
\\c {b}\nbegin;\n{sql}\ncommit;\ninsert into banco_central.empresas (chave, nome, icp) values ('nome:aurora', 'Aurora', 'sim');
insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, situacao, decidida_por, decidida_em)
select id, 'portal_solides', 'aurora', 'Aurora', 'confirmada', 'x', now() from banco_central.empresas where chave = 'nome:aurora';"""
    r = e.psql(antes.replace("s16_captura", f"s16_captura_{b}"), "postgres", "-At")
    if r.returncode != 0:
        return "não rodou: " + r.stderr[-300:]
    um = "begin;\n" + lote + "\n" + esperar.format(f"exists (select 1 from pg_stat_activity a where {aqui} and a.wait_event_type = 'Lock')") + "\ncommit;"
    dois = esperar.format(f"exists (select 1 from pg_stat_activity a where {aqui} and a.state <> 'idle' and a.wait_event = 'PgSleep')") + "\n" + (
        lote if k == "s1" else "select banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes), 'recusada', 'x');")
    with ThreadPoolExecutor(2) as fila:
        s = list(fila.map(lambda q: e.psql(q, b, "-At"), (um, dois)))
    n = e.psql(f"select count(*) || ' ' || max(situacao) from banco_central.sinais where codigo_sinal = 'S16'; \\c postgres\ndrop database {b} (force);", b, "-At").stdout.split("\n")[0]
    certo = [x.returncode for x in s] == [0, 0] and '"nova": 1' in s[0].stdout and (
        '"conhecida": 1' in s[1].stdout and n == "1 novo" if k == "s1" else n == "1 expirado")
    return "ok" if certo else "FALHOU: " + " | ".join((x.stderr or x.stdout)[-200:] for x in s) + f" sinais={n}"


# (nome, caso em que tem de morrer, trecho, o que entra no lugar)
CONTATO_TITULO = "regexp_replace(r.titulo, c_anos, '', 'g') ~* c_contato"
CONTATO_CIDADE = "coalesce(r.cidade, '') ~* (c_contato || '|[0-9]')"
CONTATO = CONTATO_TITULO + " or " + CONTATO_CIDADE
LIDA = "coalesce(x.situacao, 'falhou') = 'lida' and not array"
ABERTOS = "v_recusadas) i where not i.inteira)"
FIM = "       and not exists (select 1 from sinal_evidencias e join abertos a on a.empresa_id = g.empresa_id and a.fonte = e.fonte\n"
DO_ENDERECO = "                         and s16_link_valido(e.fonte, a.identificador, case when e.fonte = 'portal_solides' then regexp_replace(e.url, '^.*/', '') end, e.url)\n"
NO_AR = "where v_no_ar ? (y.empresa_id || '|' || x.url) and x.excluido_em is null\n"
TROCA = " and g.situacao <> 'descartado'\n     and (g.detalhes ->> 'ultima_vez_vista')::date = v_lido and e.url <> g.evidencia_url;"
SEGURA = "(v_motivo = 'fora_do_brasil' and r.pais ~ '^[A-Z]{2}$' and r.pais <> 'BR') is not true"
TRAVA = "  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));"
CONFIRMADA = "l.fonte = r.fonte and l.identificador = r.identificador and l.situacao = 'confirmada' and l.excluido_em is null"
TITULO = "s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave"
M = [
    ("sem o revoke das tabelas", "g1", "revoke all on banco_central.s16_ligacoes, banco_central.s16_leituras from public, anon, authenticated, service_role;", ""),
    ("sem o revoke das funções", "g1", "  banco_central.s16_carga(jsonb) from public, anon, authenticated, service_role;", "  banco_central.s16_carga(jsonb) from anon;"),
    ("sem o revoke da carga do coletor", "g1", "revoke all on function s16_coletor.carga(jsonb) from public, anon, authenticated, service_role;", ""),
    ("RLS sem force", "g1", "alter table banco_central.s16_leituras force row level security;", ""),
    ("papel com login", "g2", "create role s16_captura nologin;", "create role s16_captura login;"),
    ("papel usa o banco_central", "g2", "grant usage on schema s16_coletor to s16_captura;", "grant usage on schema s16_coletor, banco_central to s16_captura;"),
    ("carga do coletor sem definer", "g2", "language sql security definer set search_path = '' as $$ select banco_central.s16_carga(p) $$", "language sql set search_path = '' as $$ select banco_central.s16_carga(p) $$"),
    ("genéricas contam", "c1", "  where x.w <> '' and x.w <> all (", "  where x.w <> '' or x.w = any ("),
    ("o que está entre parênteses conta", "c1", r"regexp_replace(coalesce(p_nome, ''), '\([^)]*\)', ' ', 'g')", "coalesce(p_nome, '')"),
    ("entre parênteses na fonte não conta", "c1", "translate(n.nome, '()', '  ')", "n.nome"),
    ("sem comparar o domínio", "c1", "when length(c.dominio) >= 5 and f.endereco = c.dominio then 'endereco'", "when false then 'endereco'"),
    ("compara com toda empresa", "c1", "from banco_central.v_pool_icp po cross join lateral (select banco_central.s16_palavras(po.nome) p) x),", "from (select z.id empresa_id, z.nome, z.dominio from banco_central.empresas z) po cross join lateral (select banco_central.s16_palavras(po.nome) p) x),"),
    ("uma palavra em qualquer lugar do nome", "c1", "c.junto = any (f.palavras[1:2])", "c.junto = any (f.palavras)"),
    ("parte das palavras basta", "c1", "f.palavras @> c.palavras", "f.palavras && c.palavras"),
    ("recusada volta a ser sugerida", "c2", "and r.identificador = n.identificador and r.situacao = 'recusada' and r.excluido_em is null)", "and false)"),
    ("situação errada ao nascer", "n1", "0, v_ate, 'novo', v_chave, v_carga)", "0, v_ate, 'registrado', v_chave, v_carga)"),
    ("chave sem a fonte", "n1", "v_empresa || '|' || r.fonte || '|' || coalesce", "v_empresa || '|' || coalesce"),
    ("chave sem o endereço", "u1", "coalesce(r.identificador || '|' || r.numero, r.link)", "coalesce(r.numero, r.link)"),
    ("a mesma cidade em outra UF é a mesma", "u1", "and (g.detalhes ->> 'uf' <> r.uf) is not true ", ""),
    ("sem UF conta como outra cidade", "u1", "(g.detalhes ->> 'uf' <> r.uf) is not true", "g.detalhes ->> 'uf' is not distinct from r.uf"),
    ("sem o trecho da cidade", "n1", "coalesce(' (' || nullif(concat_ws('/', r.cidade, r.uf), '') || ')', '')", "''"),
    ("ligação a confirmar já vira sinal", "n2", CONFIRMADA, CONFIRMADA.replace("= 'confirmada'", "<> 'recusada'")),
    ("a carga confirma sozinha", "n2", "insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id)\n  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga",
     "insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id, situacao, decidida_por, decidida_em)\n  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga, 'confirmada', 'robô', now()"),
    ("ligação duplicada a cada carga", "n2", "     and not exists (select 1 from s16_ligacoes l where l.empresa_id = c.empresa_id and l.fonte = c.fonte\n                       and l.identificador = c.identificador);", ";"),
    ("recusada vira sinal", "n3", CONFIRMADA, CONFIRMADA.replace("= 'confirmada'", "<> 'a_confirmar'")),
    ("conta fora do pool ganha sinal", "n4", "if not exists (select 1 from v_pool_icp po where po.empresa_id = v_empresa) then", "if false then"),
    ("atualiza sem precisar", "r1", "         and (g.valido_ate < v_ate or (g.situacao = 'expirado'", "         and (true or g.valido_ate < v_ate or (g.situacao = 'expirado'"),
    ("regrava a leitura igual", "r1", "       and (t.situacao, t.vagas, t.lida_em) is distinct from (a.situacao, a.vagas, v_lido))", ")"),
    ("regrava os pontos iguais", "r1", "where a.id = g.id and g.pontos is distinct from a.pontos;", "where a.id = g.id;"),
    ("republicada vira outro sinal", "r2", TITULO, "false"),
    ("sem a cidade na repetição", "r2", " and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave", ""),
    ("repetição sem prazo", "r2", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90", "true"),
    ("repetição em até 91 dias", "r2", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 91"),
    ("título comparado como está", "r2", "s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave", "g.detalhes ->> 'titulo' = r.titulo"),
    ("republicada sem evidência", "r2", "     where not exists (select 1 from sinal_evidencias x where", "     where s.id is null and not exists (select 1 from sinal_evidencias x where"),
    ("prova excluída volta", "e5", "x.fonte = r.fonte and x.url = r.link);", "x.fonte = r.fonte and x.url = r.link and x.excluido_em is null);"),
    ("a outra fonte não é anotada", "r3", "else g.fontes_extra || r.fonte end", "else g.fontes_extra end"),
    ("sem número, chave vazia", "r3", "coalesce(r.identificador || '|' || r.numero, r.link);", "coalesce(r.identificador || '|' || r.numero, '');"),
    ("a evidência não reconhece a vaga", "r4", "or e.data_lida is not null\n            or", "\n            or"),
    ("sem data conta como publicada hoje", "d1", "coalesce(r.publicada::date, s.data_lida, v_lido)", "coalesce(r.publicada::date, v_lido)"),
    ("sem data entra como certa", "d1", "case when r.publicada is null then 'inferido' else 'dito' end", "'dito'"),
    ("prazo de 91 dias", "d2", "not between 0 and 90 then", "not between 0 and 91 then"),
    ("prazo de 89 dias", "d2", "not between 0 and 90 then", "not between 0 and 89 then"),
    ("publicada no futuro entra", "d2", "not between 0 and 90 then", "> 90 then"),
    ("conta a vaga fora do prazo", "d2", "    if v_lido - v_base not between", "    v_vistas := v_vistas || (r.fonte || '|' || v_empresa);\n    if v_lido - v_base not between"),
    ("validade de 16 dias", "n1", "least(v_lido + 17, v_base + 90)", "least(v_lido + 16, v_base + 90)"),
    ("validade passa dos 90 dias", "d3", "least(v_lido + 17, v_base + 90)", "v_lido + 17"),
    ("leitura antiga encurta a última vez", "d3", "greatest((g.detalhes ->> 'ultima_vez_vista')::date, v_lido))\n       where g.id = v_id\n", "v_lido)\n       where g.id = v_id and v_lido <> (g.detalhes ->> 'ultima_vez_vista')::date or g.id = v_id\n"),
    ("país não é lido", "b1", "r.pais is distinct from 'BR' or ", ""),
    ("sem país conta como Brasil", "b1", "r.pais is distinct from 'BR'", "r.pais <> 'BR'"),
    ("UF não é lida", "b1", " or r.uf <> all (c_ufs)", ""),
    ("qualquer link serve de prova", "l1", "when not s16_link_valido(r.fonte, r.identificador, r.numero, r.link) then", "when r.link is null then"),
    ("outro endereço dentro do caminho", "l1", r"      and substr(p_link, 9) !~* '//|:|%3a|%2f%2f|linkedin(\.|%2e)|lnkd(\.|%2e)'" + "\n", ""),
    ("perfil no caminho, sem https", "l1", r"|linkedin(\.|%2e)|lnkd(\.|%2e)'", "'"),
    ("endereço codificado no caminho", "l1", r"|%3a|%2f%2f|", "|"),
    ("rede social vale como site", "l1", "      and p_identificador !~ '(^|", "      and p_identificador !~ 'nunca(^|"),
    ("link do site sem âncora no começo", "l1", "p_link ~ ('^https://([a-z0-9-]+", "p_link ~ ('([a-z0-9-]+"),
    ("link da Sólides só pelo começo do endereço", "l2", "p_link = 'https://' || p_identificador || '.vagas.solides.com.br/vaga/' || p_numero", "starts_with(p_link, 'https://' || p_identificador || '.vagas.solides.com.br/vaga/')"),
    ("link de outra empresa", "l2", "p_link = 'https://' || p_identificador || '.vagas.solides.com.br/vaga/' || p_numero", "p_link ~ ('^https://[a-z0-9-]+\\.vagas\\.solides\\.com\\.br/vaga/' || p_numero || '$')"),
    ("contato no título passa", "l2", CONTATO, CONTATO_CIDADE),
    ("contato na cidade passa", "l2", CONTATO, CONTATO_TITULO),
    ("cidade sem o filtro de e-mail e link", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~ '[0-9]'"),
    ("cidade sem o filtro de número", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~* c_contato"),
    ("cidade só com o filtro antigo", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~ '[0-9@]'"),
    ("link sem www e sem https no título passa", "l2", r"|[a-z0-9-]\.(com|br|net|org|io|ly|me|in|ee|app|link|site)/", ""),
    (".NET/ conta como link", "l2", r"|[a-z0-9-]\.(com", r"|\.(com"),
    ("2026-2027 conta como telefone", "l2", CONTATO_TITULO, "r.titulo ~* c_contato"),
    ("telefone que parece ano passa, pelo começo", "l2", "'(?<![0-9)+-] ?)\\m20", "'\\m20"),
    ("telefone que parece ano passa, pelo fim", "l2", "\\M(?![ ().+-]{0,3}[0-9])'", "\\M'"),
    ("campo a mais fica guardado", "l2", "              r.link, v_trecho, jsonb_strip_nulls(jsonb_build_object(", "              r.link, v_trecho, coalesce((select jsonb_object_agg(k, w) from jsonb_each(v_vagas -> (r.o::int - 1)) z(k, w) where k in ('recrutador', 'email')), '{}') || jsonb_strip_nulls(jsonb_build_object("),
    ("nunca encerra", "e1", "where g.codigo_sinal = 'S16' and (g.detalhes ->> 'ultima_vez_vista')::date < v_lido", "where false"),
    ("encerra e deixa a validade", "e1", "set valido_ate = p_dia - 1, detalhes", "set detalhes"),
    ("fonte recusada encerra", "e2", LIDA, "x.situacao is not null and not array"),
    ("endereço fora do lote encerra", "e2", LIDA, LIDA.replace("falhou", "lida")),
    ("encerra sem olhar a leitura", "e2", FIM, FIM.replace("a.empresa_id = g.empresa_id", "false")),
    ("a prova excluída não segura o sinal", "e6", "                        where e.sinal_id = g.id)), v_lido);", "                        where e.sinal_id = g.id and e.excluido_em is null)), v_lido);"),
    ("leitura de outra empresa vale", "e2", "and coalesce(e ->> 'identificador', l.identificador) = l.identificador", ""),
    ("uma fonte lida basta", "e3", ABERTOS, "v_recusadas) i where not i.inteira and i.fonte = 'portal_solides')"),
    ("a leitura da fonte vence a da lista", "e3", "order by e ->> 'identificador' nulls last limit 1", "order by e ->> 'identificador' nulls first limit 1"),
    ("a vaga que volta não reabre", "e4", "when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end", "else g.situacao end"),
    ("quem volta perde o acompanhar", "e7", "when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end", "else 'novo' end"),
    ("quem volta perde o rascunho aprovado", "e7", "      if s.situacao = 'expirado' then perform sinal_situacao_recalcula(v_id); end if;", ""),
    ("a marca do acompanhar fica", "e7", "'{encerrada_em,acompanhava}'", "'{encerrada_em}'"),
    ("lote antigo reabre", "e4", "elsif v_lido < (s.detalhes ->> 'encerrada_em')::date then", "elsif false then"),
    ("enviado vira expirado", "e5", "case when situacao = 'enviado' then situacao else 'expirado' end", "'expirado'"),
    ("descartado volta", "e5", "elsif s.situacao = 'descartado' then", "elsif false then"),
    ("excluído volta", "e5", "     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16'\n", "     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16' and g.excluido_em is null\n"),
    ("15 em todas", "p1", "= 1 then 15 else 0 end pontos", ">= 1 then 15 else 0 end pontos"),
    ("15 na mais nova", "p1", "order by coalesce((x.detalhes ->> 'nivel')::int, 0) desc, x.data desc", "order by x.data desc"),
    ("empate pela mais antiga", "p1", "x.data desc, x.id) = 1", "x.data, x.id) = 1"),
    ("um 15 para o pool inteiro", "p1", "row_number() over (partition by x.empresa_id", "row_number() over (partition by true"),
    ("encerrada segura os 15", "p1", "and x.excluido_em is null and x.situacao not in ('descartado', 'expirado')\n             and x.valido_ate >= v_hoje) a", "and x.excluido_em is null) a"),
    ("falha vira zero vaga", "t1", "bool_and(i.inteira) inteira", "true inteira"),
    ("quem recusou conta como falha", "t1", " when l.recusou then 'site_recusou'", ""),
    ("não achada conta como não tem vaga", "t1", "    when 'lista_zero_vaga' then 'nao_tem_vaga'", "    when 'lista_zero_vaga' then 'nao_tem_vaga' when 'pagina_nao_achada' then 'nao_tem_vaga'"),
    ("lote antigo escreve por cima", "t1", " and t.lida_em <= v_lido\n", "\n"),
    ("a última lista some na falha", "t1", "case when a.vagas is not null then v_lido else t.ultima_lista_em end", "case when a.vagas is not null then v_lido end"),
    ("chave única com a conta trava a junção", "j1", "create index s16_leituras_empresa_idx on", "create unique index s16_leituras_empresa_idx on"),
    ("leitura dobrada depois da junção", "j1", "  delete from s16_leituras a using s16_leituras b\n", "  delete from s16_leituras a using (select * from s16_leituras where false) b\n"),
    ("decide sem quem", "k1", "  if coalesce(btrim(p_por), '') = '' then raise exception 's16_decide_ligacao: falta quem decidiu'; end if;\n", ""),
    ("sem a chave do endereço confirmado", "k1", "create unique index s16_ligacoes_confirmada_key", "create index s16_ligacoes_confirmada_key"),
    ("sem conferir o outro dono", "k1", "if p_decisao = 'confirmada' and exists (", "if false and exists ("),
    ("decisão sem carimbo de quem", "k1", "else coalesce(btrim(decidida_por), '') <> '' and decidida_em is not null end)", "else true end)"),
    ("recusar deixa o sinal vivo", "k1", "  if l.situacao = 'confirmada' then  --", "  if false then  --"),
    ("ligação sem auditoria", "k1", "select banco_central.ligar_auditoria('s16_ligacoes');", ""),
    ("aceita leitura do futuro", "x1", "not between v_hoje - 10 and v_hoje then", "< v_hoje - 10 then"),
    ("aceita leitura antiga", "x1", "not between v_hoje - 10 and v_hoje then", "> v_hoje then"),
    ("fonte vazia encerra tudo", "x1", "where e ->> 'situacao' = 'lida' and e ->> 'identificador' is null\n               and not exists", "where false and not exists"),
    ("aceita a Gupy", "x1", "(e ->> 'fonte' in ('portal_solides', 'portal_site_empresa')\n", "(e ->> 'fonte' in ('portal_solides', 'portal_site_empresa', 'portal_gupy')\n"),
    ("aceita leitura repetida", "x1", "     or (select count(*) <> count(distinct (e ->> 'fonte', e ->> 'identificador')) from jsonb_array_elements(v_leituras) e) then", " then"),
    ("a mensagem repete o lote", "x1", "raise exception 's16_carga: formato desconhecido';", "raise exception 's16_carga: formato desconhecido %', p ->> 'formato';"),
    ("sem a trava da carga simultânea", "s1", TRAVA + "\n", "\n"),
    ("a decisão não espera a carga", "s2", TRAVA + "  --", "  --"),
    ("sem o revoke das sequências", "g1", "revoke all on sequence banco_central.s16_ligacoes_id_seq, banco_central.s16_leituras_id_seq from public, anon, authenticated, service_role;", ""),
    ("recusada pela validação encerra", "b2", SEGURA, "false"),
    ("vaga de outro país segura o sinal", "b2", SEGURA, "true"),
    ("qualquer fora do Brasil encerra", "b2", SEGURA, "v_motivo <> 'fora_do_brasil'"),
    ("país por extenso encerra", "b2", "r.pais ~ '^[A-Z]{2}$' and ", ""),
    ("UF torta encerra", "b2", " and r.pais <> 'BR') is not true", ") is not true"),
    ("publicada no futuro encerra", "b2", "      if v_base > v_lido then v_recusadas := v_recusadas || (r.fonte || '|' || r.identificador); end if;", ""),
    ("vaga velha segura o sinal", "r1", "      if v_base > v_lido then v_recusadas", "      if true then v_recusadas"),
    ("recusada segura a fonte toda", "b2", "then r.identificador else '' end);", "then '' else '' end);"),
    ("sem endereço legível, encerra", "b2", "array['|', l.fonte || '|', l.fonte || '|' || l.identificador]", "array['|', l.fonte || '|' || l.identificador]"),
    ("sem a fonte, encerra", "b2", "array['|', l.fonte || '|', ", "array[l.fonte || '|', "),
    ("recusada conta como não tem vaga", "b2", "bool_and(i.inteira) inteira", "bool_and(coalesce(i.situacao, 'falhou') = 'lida') inteira"),
    ("recusada conta zero vaga", "b2", "when v.n > 0 then v.n when l.inteira then 0 end::int vagas", "when true then coalesce(v.n, 0) end::int vagas"),
    ("data que não existe derruba o lote", "d4", "            and pg_input_is_valid(coalesce(r.publicada, '2000-01-01'), 'date')) is not true", "            ) is not true"),
    ("dia da leitura que não existe repete o texto", "d4", " or not pg_input_is_valid(p ->> 'lido_em', 'date') then", " then"),
    ("a tela fica com o link antigo", "v1", TROCA, TROCA.replace("e.url <> g.evidencia_url", "false")),
    ("o link vai e volta", "v1", "x.url = y.evidencia_url desc, ", ""),
    ("regrava o link igual", "r1", TROCA, TROCA.replace(" and e.url <> g.evidencia_url", "")),
    ("lote antigo troca o link", "v1", TROCA, " and g.situacao <> 'descartado' and e.url <> g.evidencia_url;"),
    ("entra a republicada mais velha", "v1", "desc, x.data_lida desc, x.id) e", "desc, x.data_lida, x.id) e"),
    ("a prova excluída vai para a tela", "v1", NO_AR, NO_AR.replace(" and x.excluido_em is null", "")),
    ("a fonte não acompanha o link", "v3", "set fonte = e.fonte, evidencia_url", "set evidencia_url"),
    ("o trecho não acompanha o link", "v1", "evidencia_url = e.url, evidencia_trecho = e.trecho,", "evidencia_url = e.url,"),
    ("o endereço não acompanha o link", "v2", "detalhes = (g.detalhes - 'numero') || (v_no_ar -> (g.empresa_id || '|' || e.url))", "detalhes = g.detalhes"),
    ("o número antigo fica", "v3", "(g.detalhes - 'numero') || (v_no_ar", "g.detalhes || (v_no_ar"),
    ("a fonte antiga some", "v3", "array_remove(g.fontes_extra || g.fonte, e.fonte)", "array_remove(g.fontes_extra, e.fonte)"),
    ("recusar tira o sinal de outra fonte", "k1", "              and s.fonte = l.fonte and s.detalhes", "              and s.detalhes"),
    ("recusar tira o sinal de outro endereço", "u1", " and s.detalhes ->> 'identificador' = l.identificador),", "),"),
    ("chave de outra conta derruba o lote", "j2", "      on conflict (chave_dedup) where excluido_em is null do nothing\n", ""),
    ("a vaga de outra conta conta como no ar", "v4", NO_AR, "where exists (select 1 from jsonb_object_keys(v_no_ar) k where k like '%|' || x.url) and x.excluido_em is null\n"),
    ("o endereço de outra conta segura o sinal", "v5", "a.empresa_id = g.empresa_id and a.fonte", "a.fonte"),
    ("a prova excluída fica na tela", "v6", " and e.url <> g.evidencia_url;", " and not v_no_ar ? (g.empresa_id || '|' || g.evidencia_url);"),
    ("a troca de link mexe no descartado", "v7", TROCA, TROCA.replace(" and g.situacao <> 'descartado'", "")),
    ("a troca de link pula o enviado", "v7", TROCA, TROCA.replace("<> 'descartado'", "not in ('descartado', 'enviado')")),
    ("a troca de link pula o aprovado", "v7", TROCA, TROCA.replace("<> 'descartado'", "not in ('descartado', 'aprovado')")),
    ("a vaga da prova excluída segura e reabre", "v8", "elsif s.prova_excluida then", "elsif false then"),
    ("toda prova conta como excluída", "r1", "v.excluido_em is not null prova_excluida", "true prova_excluida"),
    ("a recusada de um endereço segura o outro", "e8", DO_ENDERECO, ""),
    ("a prova de um endereço recusado segura", "e8", ABERTOS, ABERTOS[:-1] + " union all select l.empresa_id, l.fonte, l.identificador from s16_ligacoes l where l.situacao = 'recusada')"),
    ("um endereço lido basta para dizer que não tem vaga", "e8", "bool_and(i.inteira) inteira", "bool_or(i.inteira) inteira"),
    ("um endereço que falhou não conta", "t1", "bool_and(i.inteira) inteira", "bool_and(i.inteira) filter (where i.situacao = 'lida') inteira"),
    ("a falha esconde a vaga vista", "t2", "case when v.n > 0 then 'lista_com_vagas'", "case when v.n > 0 and l.inteira then 'lista_com_vagas'"),
    ("a recusa esconde a vaga vista", "t2", "case when v.n > 0 then 'lista_com_vagas' when l.recusou then 'site_recusou'", "case when l.recusou then 'site_recusou' when v.n > 0 then 'lista_com_vagas'"),
    ("a leitura parcial perde a contagem", "t2", "case when v.n > 0 then v.n when l.inteira then 0 end", "case when l.inteira then coalesce(v.n, 0) end"),
    ("o lote vencido reabre", "e9", " or v_ate < v_hoje then g.situacao", " then g.situacao"),
    ("o lote vencido apaga o acompanhar", "e9", "case when g.situacao = 'expirado' and v_ate < v_hoje then '{encerrada_em}' else", "case when false then '{encerrada_em}' else"),
    ("o lote vencido repetido regrava", "e9", "v_ate < v_hoje then '{encerrada_em}' else", "v_ate < v_hoje then '{}' else"),
    ("contato no nome da empresa passa", "n2", " and c.nome_na_fonte !~* c_contato", ""),
]


def mutar(nome, de, para):
    assert SQL.count(de) == 1, f"{nome}: o trecho aparece {SQL.count(de)} vez(es): {de[:80]!r}"
    return SQL.replace(de, para)


def tudo(sql, b, k=None):
    """k nulo: tudo. k = s1 ou s2: só esse, com as duas conexões. k = outro caso: só o 1_carga.sql."""
    r = {} if k in ("s1", "s2") else casos(sql, b)
    for x in ("s1", "s2"):
        if k in (None, x):
            v = simultaneas(sql, b + "_s", x)
            r[f"{x} não rodou" if v.startswith("não rodou") else x] = v
    return r


def main():
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = arvore
    try:
        e.subir()
        r = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"s16_1: {certos} de {len(CASOS)} casos ok")
        if certos != len(CASOS):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            return nome, caso, {k: v for k, v in tudo(sql, f"mut_{i}", caso).items() if v != "ok"}

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da s16_1: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
