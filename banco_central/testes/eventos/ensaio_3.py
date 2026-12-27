"""Ensaio e mutantes da saas_eventos_3 (MOT-587), o perfil das contas, com o motor do ensaio.py. Postgres 17 descartável, sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/eventos/ensaio_3.py             # os casos, os simultâneos, as travas e o outro dono
  python -I banco_central/testes/eventos/ensaio_3.py mutantes    # e cada mutante, que tem de morrer no caso dito
  python -I banco_central/testes/eventos/ensaio_3.py relatorio   # só o p1, com a saída do programa na tela
Aplica a saas_eventos_1 e a 3, cada uma na sua transação, e roda o 3_casos.sql, numa sessão. Além dele:
  - x1: a mesma carga duas vezes ao mesmo tempo: uma inclui, a outra acha tudo igual;
  - x2: a carga chega com a correção de uma pessoa ainda aberta: espera, e a correção fica;
  - x3: a pessoa confirma com a carga ainda aberta: espera, e é avisada de que o perfil mudou;
  - x4: duas pessoas corrigem a mesma versão ao mesmo tempo: a segunda é avisada, e nada dela é gravado;
  - x5: duas pessoas corrigem o mesmo porta-voz ao mesmo tempo: a segunda espera, e a história dela parte do que a primeira gravou;
  - p1: o programa de verdade, python -m motim_crawler.contas, contra a rota de verdade: duas cargas, com uma correção no meio;
  - t1 a t3: as travas da aplicação (sem a saas_eventos_1, já aplicada, sem bypassrls);
  - o1: os casos de uma sessão com as migrações aplicadas por um dono sem superusuário, como o postgres do Supabase.
Um mutante só conta como morto se o caso dito rodou e falhou. Sai 0 só com tudo certo.
"""

import io
import json
import pathlib
import re
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(AQUI), str(AQUI.parents[2] / "src")]
import ensaio as t  # noqa: E402
from motim_crawler.contas.__main__ import main as programa  # noqa: E402
from motim_crawler.http import RespostaHttp  # noqa: E402

e = t.e
SQL_1 = t.SQL
SQL_3 = pathlib.Path(e.achar("saas_eventos_3_perfil_das_contas")).read_text(encoding="utf-8")
TESTE = (AQUI / "3_casos.sql").read_text(encoding="utf-8")
APOIO = t.APOIO + TESTE[:TESTE.index("-- a1:")]
UNICOS = "a1 a2 a3 a4 b1 b2 b3 b4 b5 b6 b7 b8 b9 c1 c2 d1 d2 d3 d4 e1 e2".split()
SIMULTANEOS = "x1 x2 x3 x4 x5".split()
CASOS = [*UNICOS, *SIMULTANEOS, "p1", "t1", "t2", "t3", "o1"]


def transacao(sql):
    return f"begin;\n{sql}\ncommit;"


def receita(sql):
    """Os comandos da receita da LGPD, do cabeçalho da migração, na teste.receita(): o e2 roda o que está escrito lá."""
    comandos = "\n".join(re.findall(r"(?m)^--        (.+)$", sql)).split(";")
    return "create function teste.receita() returns text[] language sql as $f$ select array[" + ", ".join(f"$r${c.strip()}$r$" for c in comandos if c.strip()) + "] $f$;"


def unicos(sql, b, dono="postgres"):
    s = t.novo(b, transacao(SQL_1), transacao(sql), f"\\c {b} postgres", t.APOIO, receita(sql), "set statement_timeout = '120s';", TESTE, dono=dono)
    m = re.search(r"ENSAIO eventos_3: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


def simultaneos(sql, b, quais=SIMULTANEOS):
    s = t.novo(b, transacao(SQL_1), transacao(sql), APOIO, "create table teste.acabou (n int);")
    if s.returncode != 0:
        return {"abortou": s.stderr[-900:]}
    r = {}

    def corrida(preparo, um, dois, conta, espera):
        """A segunda só começa com a primeira segurando a transação, que só fecha com a segunda presa ou acabada."""
        e.psql(f"truncate teste.acabou; select teste.zera(); {preparo}", b, checar=True)
        sessoes = (f"begin;\nselect 'R ' || ({um});\n" + t.esperar(f"{t.PRESA} or exists (select 1 from teste.acabou)") + "commit;",
                   t.esperar(t.SEGURANDO) + f"begin;\nselect 'R ' || ({dois});\ninsert into teste.acabou values (1);\ncommit;")
        with ThreadPoolExecutor(2) as fila:
            saidas = list(fila.map(lambda q: e.psql(q, b, "-At"), sessoes))
        achado = " / ".join([m for x in saidas for m in re.findall(r"R (.+)", x.stdout)] + [e.psql(conta, b, "-At").stdout.strip()])
        return "ok" if achado == espera else f"FALHOU: {achado} {[x.stderr[-200:] for x in saidas]}"

    def carga(perfil="{}"):
        return f"teste.disse(teste.carrega(teste.linha(1, '{perfil}')))"

    semear, gravado = f"select {carga()};", "select concat_ws(' ', escopo, teste.conferida(1)) from eventos.contas"
    # A versão entra pronta, a de quando a pessoa abriu: procurada na hora de gravar, já seria a nova.
    aberta = semear + " create table if not exists teste.lida (v bigint); truncate teste.lida; insert into teste.lida select teste.versao(1);"
    lida = "p_versao => (select v from teste.lida)"
    if "x1" in quais:
        r["x1"] = corrida("", carga(), carga(), "select count(*) from eventos.contas", "nova / igual / 1")
    if "x2" in quais:
        r["x2"] = corrida(semear, """teste.muda(1, '{"escopo": "Da pessoa"}')""", carga('{"escopo": "Do arquivo"}'), gravado,
                          "ok / mantida mantidos escopo / Da pessoa Ana Exemplo")
    if "x3" in quais:
        r["x3"] = corrida(aberta, carga('{"escopo": "Do arquivo"}'), f"teste.confere(1, {lida})", gravado,
                          "atualizada mudaram escopo / PT409 / Do arquivo ninguém")
    if "x4" in quais:
        r["x4"] = corrida(aberta, f"""teste.muda(1, '{{"escopo": "Da Ana"}}', {lida})""",
                          f"""teste.muda(1, '{{"concorrentes": ["Da Bia"]}}', 'bia@motim.cc', {lida})""",
                          "select concat_ws(' ', escopo, concorrentes, teste.conferida(1)) from eventos.contas",
                          'ok / PT409 / Da Ana {"Rival A","Rival B"} Ana Exemplo')
    if "x5" in quais:
        def cargo(novo):
            corrigir = "'select eventos.corrigir_porta_voz(%s, %L, %L, true)', (select id from clipping.porta_vozes), 'Porta-voz A'"
            return f"regexp_replace(teste.faz('ana@motim.cc', format({corrigir}, '{novo}')), '^[0-9]+$', 'ok')"
        r["x5"] = corrida(semear + " select teste.faz('ana@motim.cc', $q$select clipping.incluir_porta_voz('conta-1', 'Porta-voz A', 'CEO')$q$);", cargo("CTO"), cargo("CFO"),
                          "select string_agg(concat_ws('>', m.campos #>> '{cargo,de}', m.campos #>> '{cargo,para}'), ', ' order by m.id) from eventos.porta_vozes_mudancas m",
                          "ok / ok / CEO>CTO, CTO>CFO")
    t.apagar(b)
    return r


# Contas inventadas: a completa, a que já estava no SaaS com matéria, a que saiu e a que não está na lista do atendimento
CONTAS = [
    {"marca": "conta-alfa", "nome": "Conta Alfa", "saida": None, "setores": ["Tecnologia e software", "IA e dados"], "setor_na_ficha": "SaaS de atendimento com IA",
     "setores_de_quem_compra": ["Varejo e e-commerce"], "cidades": ["São Paulo/SP", "Recife/PE"], "concorrentes": ["Rival A", "Rival B"],
     "escopo": "Assessoria de imprensa e porta-voz. Cobre eventos", "renovacao": "2027-05-10"},
    {"marca": "conta-beta", "nome": "Conta Beta", "saida": None, "setores": ["Cibersegurança"], "setor_na_ficha": "Segurança da informação",
     "cidades": ["Curitiba/PR"], "escopo": "Assessoria de imprensa. Não cobre eventos"},
    {"marca": "conta-gama", "nome": "Conta Gama", "saida": "Contrato encerrado em novembro"},
    {"marca": "conta-delta", "nome": "Conta Delta", "saida": None, "setor_na_ficha": "Outros", "setores_de_quem_compra": []},
]
ATENDIMENTO = "conta;quem atende\nConta Alfa;Pessoa A\nConta Beta;Pessoa B\nConta Gama;Pessoa A\nConta Épsilon;Pessoa C\n"


def ponta_a_ponta(sql, b, mostrar=False):
    t.novo(b, transacao(SQL_1), transacao(sql), APOIO, "insert into clipping.clientes (marca, nome) values ('conta-beta', 'Conta Beta');",
           "select teste.faz('ana@motim.cc', $q$select clipping.incluir_materia('conta-beta', 'Veículo A', 'https://exemplo.com/a', 'Título A', '2026-12-01', 'materia')$q$);")

    def api(pedido):
        corpo = json.loads(pedido.corpo)
        s = e.psql(f"set role service_role;\nselect eventos.carregar_contas($json${json.dumps(corpo['p_contas'])}$json$, {corpo['p_gravar']});", b, "-Atq")
        return RespostaHttp(200, {}, s.stdout.strip().encode()) if s.returncode == 0 and s.stdout else RespostaHttp(400, {}, b'{"message": "recusado"}')

    def rodar_programa(contas):
        saida = io.StringIO()
        with tempfile.TemporaryDirectory() as pasta:
            arquivos = pathlib.Path(pasta, "contas.json"), pathlib.Path(pasta, "atendimento.csv")
            arquivos[0].write_text(json.dumps(contas), encoding="utf-8")
            arquivos[1].write_text(ATENDIMENTO, encoding="utf-8")
            codigo = programa(["carregar", "--contas", str(arquivos[0]), "--atendimento", str(arquivos[1]), "--gravar"], transporte=api, saida=saida, erro=saida,
                              ambiente={"SUPABASE_URL": f"https://{'a' * 20}.supabase.co", "SUPABASE_SECRET_KEY": "sb_secret_inventada0para1o2ensaio"})
        return f"código {codigo}\n{saida.getvalue()}"

    primeira = rodar_programa(CONTAS)
    e.psql("select set_config('teste.v', max(id)::text, false) from eventos.contas_mudancas where marca = 'conta-alfa';\n"
           "select teste.faz('ana@motim.cc', format('select eventos.corrigir_conta(%L, %s, %L)', 'conta-alfa', current_setting('teste.v'), '{\"escopo\": \"Não cobre eventos\"}'));", b)
    segunda = rodar_programa([{**CONTAS[0], "concorrentes": ["Rival C"]}, {**CONTAS[1], "renovacao": "2027-08-01"}, *CONTAS[2:]])
    if mostrar:
        print(f"PRIMEIRA CARGA, {primeira}\nUMA PESSOA CORRIGE O ESCOPO DA CONTA ALFA, E O ARQUIVO MUDA EM DUAS CONTAS\nSEGUNDA CARGA, {segunda}")
    ficou = e.psql("select string_agg(concat_ws(' ', c.marca, c.escopo, c.renovacao, c.quem_atende, c.conferido_por_nome), '|' order by c.marca), "
                   "(select count(*) from clipping.materias) from eventos.contas c", b, "-At").stdout.strip()
    t.apagar(b)
    faltam = [x for texto, partes in (
        (primeira, ["código 0", "3 novas, 1 de fora, com saída", "motivo: Contrato encerrado em novembro", "já estava no SaaS: recebe só o perfil",
                    "não encontrado: setores, cidades, concorrentes, escopo, próxima renovação\n    quem atende: não informado", "gravado, igual à simulação", "conferido:"]),
        (segunda, ["código 0", "1 atualizadas, 1 iguais, 1 mantidas como a pessoa deixou, 1 de fora, com saída", "ficou o da pessoa: concorrentes, escopo", "mudou: próxima renovação", "conferido:"]),
        (ficou, ["conta-alfa Não cobre eventos 2027-05-10 Pessoa A Ana Exemplo|conta-beta Assessoria de imprensa. Não cobre eventos 2027-08-01 Pessoa B|conta-delta|1"]),
    ) for x in partes if x not in texto]
    return {"p1": "ok" if not faltam else f"FALHOU: sem {faltam} em:\n{primeira}\n{segunda}\n{ficou}"}


def travas(sql, b):
    papel = f"create role {b}_p; grant create on database {b} to {b}_p; set local role {b}_p;\n"
    s = {"t1": (t.novo(b, transacao(sql)), "aplique antes a saas_eventos_1"),
         "t2": (t.novo(b, transacao(SQL_1), transacao(sql), transacao(sql)), "saas_eventos_3: já aplicada"),
         "t3": (t.novo(b, transacao(SQL_1), transacao(papel + sql)), "saas_eventos_3: aplique com um papel que tenha bypassrls")}
    t.apagar(b)
    return {k: "ok" if x.returncode != 0 and m in x.stderr else f"FALHOU: {x.stderr[-300:]}" for k, (x, m) in s.items()}


def outro_dono(sql, b):
    r = unicos(sql, b, e.DONO)
    dono = e.psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace = 'eventos'::regnamespace", b, "-At").stdout.strip()
    t.apagar(b)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in UNICOS if r.get(k) != "ok"}
    return {"o1": "ok" if not ruins and dono == e.DONO else f"FALHOU: dono {dono} {ruins}"}


def rodar(sql, b, caso):
    """Só o grupo de casos de que o mutante precisa."""
    if caso in SIMULTANEOS:
        return simultaneos(sql, b, [caso])
    if caso[0] in "pt":
        return (travas if caso[0] == "t" else ponta_a_ponta)(sql, b)
    r = unicos(sql, b)
    t.apagar(b)
    return r


# (nome, caso que tem de falhar, função em que se troca (None = no arquivo inteiro), trecho, o que entra no lugar)
COM, GRAVAR, TRAVAR, UMA, ROTA = (f"eventos.{f}" for f in ("com_perfil", "gravar_conta", "travar_conta", "carregar_conta", "carregar_contas"))
MEMBRO = "  perform eventos.exigir_membro();\n"
SEARCH = " set search_path = pg_catalog, pg_temp"
REVOGA_TABELA = "revoke all on table eventos.%I from public, anon, authenticated, service_role"
REVOGA_FUNCAO = "revoke all on function %s from public, anon, authenticated, service_role"
NOME = "coalesce(nullif(left(clipping.nome_limpo(i.identity_data ->> 'full_name'), 200), ''), lower(u.email))"
QUEM = "(select lower(u.email) from auth.users u where u.id = auth.uid())"
SEM_REPETIR = """distinct on (lower(l.item)) l.item, l.n
                from (select clipping.nome_limpo(i.item) as item, i.n from jsonb_array_elements_text(j) with ordinality i(item, n)) l
               where l.item <> '' order by lower(l.item), l.n"""
PROCURA_PORTA_VOZ = ("\n--        union all select 'porta_vozes_mudancas', p.id::text, to_jsonb(p) from eventos.porta_vozes_mudancas p "
                     "where to_jsonb(p)::text ilike '%<padrão>%'")
PROCURA_EVENTOS = "\n--        union all select 'mudancas', d.id::text, to_jsonb(d) from eventos.mudancas d where d.por_email ilike '%<padrão>%';"
TROCA = " set campos = replace(campos::text, '<achado no jsonb>', '<troca>')::jsonb"
SEM_EMAIL = " set por_email = 'removido' where por_email = '<e-mail>';"
LIVRE = "and m.por is not null and m.campos ? 'quem_atende')"
M = [
    ("a conta logada fica com as tabelas", "a1", None, REVOGA_TABELA, REVOGA_TABELA.replace("authenticated, ", "")),
    ("a service_role fica com as tabelas", "a1", None, REVOGA_TABELA, REVOGA_TABELA.replace(", service_role", "")),
    ("tabela sem RLS", "a1", None, "execute format('alter table eventos.%I enable row level security', t);", ""),
    ("RLS sem force", "a1", None, "execute format('alter table eventos.%I force row level security', t);", ""),
    ("funções abertas ao anon", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace("anon, ", "")),
    ("a conta logada executa as peças internas", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace("authenticated, ", "")),
    ("a service_role executa as rotas da tela", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace(", service_role", "")),
    ("a conta logada carrega", "a2", None, "carregar_contas(jsonb, boolean) to service_role;", "carregar_contas(jsonb, boolean) to service_role, authenticated;"),
    ("a service_role não entra no esquema", "a2", None, "grant usage on schema eventos to service_role;", ""),
    ("peça sem search_path", "a2", COM, SEARCH, ""),
    ("a carga sem limite de tempo próprio", "a2", ROTA, " set statement_timeout = '45s'", ""),
    ("rota sem security definer", "a2", "eventos.listar_contas", " security definer", ""),
    *((f"{r} não confere o acesso", "a3", f"eventos.{r}", MEMBRO, "")
      for r in ("listar_contas", "listar_mudancas_da_conta", "conferir_conta", "corrigir_conta", "corrigir_porta_voz")),
    ("a lista não é a dos eventos", "a4", "eventos.segmentos", "'Saúde'", "'Saude'"),
    ("o cliente entra com o nome errado", "b1", UMA, "values (v_marca, v_nome)", "values (v_marca, v_marca)"),
    ("a carga nasce conferida", "b1", UMA, "    insert into eventos.contas select v.*;", "    v.conferido_em := now(); v.conferido_por := gen_random_uuid(); v.conferido_por_nome := 'X';\n    insert into eventos.contas select v.*;"),
    ("a carga não fica registrada", "b1", UMA, "if v_em in ('nova', 'atualizada') then", "if v_em = 'atualizada' then"),
    ("a lista troca as cidades pelos concorrentes", "b1", "eventos.listar_contas", "c.cidades, c.concorrentes,", "c.concorrentes, c.cidades,"),
    ("setor fora da lista", "b2", None, "check (setores <@ eventos.segmentos() and ", "check ("),
    ("setor de quem compra fora da lista", "b2", None, "check (setores_de_quem_compra <@ eventos.segmentos() and ", "check ("),
    ("o que faltou não é dito", "b3", UMA, "where to_jsonb(v) -> c = 'null'", "where false"),
    ("nenhum vira não encontrado", "b3", COM, "case when k = 'setores_de_quem_compra' and j = '[]' then j end, ", ""),
    ("toda lista vazia vira nenhum", "b3", COM, "case when k = 'setores_de_quem_compra' and j = '[]' then", "case when j = '[]' then"),
    ("item vazio vira nenhum", "b3", COM, " and j = '[]' then j end", " then '[]'::jsonb end"),
    ("o cliente entra com outra marca", "b4", UMA, "if exists (select 1 from clipping.clientes k where", "if exists (select 1 from clipping.clientes k where false and"),
    ("o perfil vai para outro cliente", "b4", UMA, "if v_no_saas is not null and lower(", "if false and lower("),
    ("a caixa do nome vira outro cliente", "b4", UMA, "lower(clipping.nome_limpo(v_no_saas)) is distinct from lower(v_nome)", "v_no_saas is distinct from v_nome"),
    ("não diz que já estava no SaaS", "b4", UMA, "jsonb_build_object('em', v_em, 'ja_no_saas', v_no_saas is not null", "jsonb_build_object('em', v_em, 'ja_no_saas', false"),
    ("o vazio apaga", "b5", UMA, "where d.value <> 'null' and d.value <> v_tem", "where d.value <> v_tem"),
    ("o igual vira atualizado", "b5", UMA, " and d.value <> v_tem -> d.key;", ";"),
    ("a ordem dos setores parece mudança", "b5", COM, """case when k like 'setores%' then x.item end collate "C", """, ""),
    ("a carga passa por cima do conferido", "b6", UMA, "else v.conferido_em is null end as livre", "else true end as livre"),
    ("a carga preenche o vazio do conferido", "b6", UMA, "else v.conferido_em is null end as livre", "else v.conferido_em is null or v_tem -> d.key = 'null' end as livre"),
    ("o que ficou não é dito", "b6", UMA, "'mantidos', v_ficam)", "'mantidos', '{}'::text[])"),
    ("a conta com saída entra", "b7", UMA, "if v_saida is not null then", "if false then"),
    ("o motivo da saída se perde", "b7", UMA, "values (v_marca, 'fora', v_saida);", "values (v_marca, 'fora', 'saiu');"),
    ("a mesma saída entra a cada carga", "b7", UMA, "order by g.id desc limit 1) is distinct from v_saida then", "order by g.id desc limit 1) is distinct from v_saida or true then"),
    ("o motivo novo não entra", "b7", UMA, "order by g.id desc limit 1) is distinct from v_saida then", "order by g.id desc limit 1) is null then"),
    ("a saída com a marca fora do formato", "b7", None, "constraint contas_cargas_marca check (marca ~ '^[a-z0-9-]+$' and ", "constraint contas_cargas_marca check ("),
    ("saída sem motivo passa", "b7", UMA, "p_linha ? 'saida' and v_saida is null or ", ""),
    ("não avisa que a que saiu segue no SaaS", "b7", UMA, "'ja_no_saas', v_no_saas is not null\n      or exists", "'ja_no_saas', exists"),
    ("não acha a que saiu e está com outra marca", "b7", UMA, "'ja_no_saas', v_no_saas is not null\n      or exists (", "'ja_no_saas', v_no_saas is not null\n      or false and exists ("),
    ("a carga troca quem a pessoa indicou", "b8", UMA, "then not exists (select 1 from eventos.contas_mudancas m", "then true or not exists (select 1 from eventos.contas_mudancas m"),
    ("a mudança da carga prende quem atende", "b8", UMA, LIVRE, "and m.campos ? 'quem_atende')"),
    ("qualquer correção prende quem atende", "b8", UMA, LIVRE, "and m.por is not null)"),
    ("a pessoa de outra conta prende quem atende", "b8", UMA, "where m.marca = v_marca " + LIVRE, "where " + LIVRE.removeprefix("and ")),
    ("grava sem pedir", "b9", ROTA, "if p_gravar is not true or v_erros > 0 then", "if v_erros > 0 then"),
    ("p_gravar nulo grava", "b9", ROTA, "p_gravar is not true", "p_gravar is false"),
    ("grava as certas e deixa as erradas", "b9", ROTA, " or v_erros > 0 then", " then"),
    ("a mesma conta duas vezes na carga", "b9", ROTA, "if v_linha ->> 'marca' = any (v_marcas) then", "if false then"),
    ("chave desconhecida na linha passa calada", "b9", UMA, "if p_linha - '{marca,nome,saida,perfil}'::text[] <> '{}' then", "if false then"),
    ("a data em outro formato entra", "b9", COM, "if k = 'renovacao' and", "if false and"),
    ("carga que não é lista", "b9", ROTA, "if jsonb_typeof(p_contas) is distinct from 'array' then", "if false then"),
    ("cidade sem UF", "c1", None, "check (eventos.lista_certa(cidades, 100, true) and", "check (eventos.lista_certa(cidades, 100) and"),
    ("item nulo na lista", "c1", "eventos.lista_certa", ", false)), true)", ", true)), true)"),
    ("lista sem limite de tamanho", "c1", "eventos.lista_certa", " and length(i) <= p_tamanho", ""),
    ("texto sem limpar por fora das rotas", "c1", "eventos.lista_certa", " and i = clipping.nome_limpo(i)", ""),
    ("concorrentes sem limite", "c1", None, "cardinality(concorrentes) between 1 and 50", "cardinality(concorrentes) >= 1"),
    ("lista de cidades vazia por fora das rotas", "c1", None, "cardinality(cidades) between 1 and 50", "cardinality(cidades) <= 50"),
    ("conferida sem setor por fora das rotas", "c1", None, " and (conferido_em is null or setores is not null)", ""),
    ("conferida sem dizer por quem", "c1", None, "num_nulls(conferido_em, conferido_por, conferido_por_nome) in (0, 3) and ", ""),
    ("ano trocado na renovação", "c1", None, "check (renovacao between '2020-01-01' and '2039-12-31')", "check (true)"),
    ("lista com repetido", "c1", COM, "distinct on (lower(l.item)) l.item", "l.item"),
    ("o repetido em outra caixa entra", "c1", COM, SEM_REPETIR, SEM_REPETIR.replace("lower(l.item)", "l.item")),
    ("a ordem dos concorrentes se perde", "c1", COM, "case when k like 'setores%' then x.item end", "x.item"),
    ("campo desconhecido passa calado", "c2", COM, "if k <> all (v_listas ||", "if false and k <> all (v_listas ||"),
    ("lista em campo de texto", "c2", COM, "case when k = any (v_listas) then 'array' else 'string' end)", "'array', 'string')"),
    ("número dentro da lista", "c2", COM, "where jsonb_typeof(i) <> 'string')", "where false)"),
    ("a pessoa muda o texto da ficha", "c2", "eventos.corrigir_conta", " or p_dados ? 'setor_na_ficha'", ""),
    ("correção vazia passa", "c2", "eventos.corrigir_conta", "p_dados = '{}' or ", ""),
    ("confirma sem setor", "d1", GRAVAR, "    if p_conta.setores is null then", "    if false then"),
    ("fica com o e-mail no lugar do nome", "d1", GRAVAR, NOME, "lower(u.email)"),
    ("quem não tem nome não confirma", "d1", GRAVAR, NOME, "clipping.nome_limpo(i.identity_data ->> 'full_name')"),
    ("trocar quem atende confere", "d2", "eventos.corrigir_conta", "p_dados - 'quem_atende' <> '{}'", "true"),
    ("corrigir não confere", "d2", "eventos.corrigir_conta", "p_dados - 'quem_atende' <> '{}'", "false"),
    ("quem atende não é gravado", "d2", GRAVAR, "p_conta.renovacao, p_conta.quem_atende,", "p_conta.renovacao, c.quem_atende,"),
    ("grava por cima de quem gravou antes", "d3", TRAVAR, "if eventos.versao_da_conta(p_marca) is distinct from p_versao then", "if false then"),
    ("sem versão grava por cima", "d3", TRAVAR, "is distinct from p_versao", "<> p_versao"),
    ("conta inexistente passa", "d3", TRAVAR, "  if not found then", "  if false then"),
    ("a lista do que mudou traz o que já foi lido", "d3", "eventos.listar_mudancas_da_conta", " and m.id > coalesce(p_depois_de, 0)", ""),
    ("a história não diz quem", "d4", "eventos.registrar_mudanca_da_conta", QUEM, "null"),
    ("a história grava o que não mudou", "d4", "eventos.diferenca", " where d.value is distinct from p_antes -> d.key", ""),
    ("a história mistura as contas", "d4", "eventos.listar_mudancas_da_conta", "m.marca = p_marca and ", ""),
    ("a inclusão não fica na história", "d4", None, "after insert or update on eventos.contas", "after update on eventos.contas"),
    ("a correção do porta-voz não fica na história", "e1", "eventos.corrigir_porta_voz", "if v_campos <> '{}' then", "if false then"),
    ("a história do porta-voz grava sem mudança", "e1", "eventos.corrigir_porta_voz", "if v_campos <> '{}' then", "if true then"),
    ("a história do porta-voz não diz quem", "e1", "eventos.corrigir_porta_voz", QUEM, "null"),
    ("a história prende o porta-voz apagado", "e1", None, " on delete cascade", ""),
    ("a receita da LGPD não procura na história do porta-voz", "e2", None, PROCURA_PORTA_VOZ, ""),
    ("a receita da LGPD não procura na história dos eventos", "e2", None, PROCURA_EVENTOS, ";"),
    ("a receita da LGPD deixa o nome de quem conferiu", "e2", None, "when '<achado>' then 'removido' else", "when '<achado>' then conferido_por_nome else"),
    ("a receita da LGPD anula o nome de quem conferiu", "e2", None, "when '<achado>' then 'removido' else", "when '<achado>' then null else"),
    ("a receita da LGPD corrige outra conta", "e2", None, " where marca in (<marcas conferidas>);", " where '' not in (<marcas conferidas>);"),
    *((f"a receita da LGPD troca em toda a {x}", "e2", None, f"eventos.{x}{TROCA} where id in (<ids conferidos>);", f"eventos.{x}{TROCA};")
      for x in ("contas_mudancas", "porta_vozes_mudancas")),
    ("a receita da LGPD troca em toda a contas_cargas", "e2", None, "'<achado>', 'removido') where id in (<ids conferidos>);", "'<achado>', 'removido');"),
    ("a receita da LGPD deixa o nome que o porta-voz já teve", "e2", None, f"eventos.porta_vozes_mudancas{TROCA}", "eventos.porta_vozes_mudancas set campos = campos"),
    *((f"a receita da LGPD {dano} na {x}", "e2", None, f"eventos.{x}{SEM_EMAIL}", f"eventos.{x} set por_email = {troca};")
      for x in ("contas_mudancas", "porta_vozes_mudancas", "mudancas")
      for dano, troca in (("deixa o e-mail", "por_email"), ("tira o e-mail de todos", "'removido'"), ("anula o e-mail", "null where por_email = '<e-mail>'"))),
    ("a receita da LGPD deixa o setor na ficha", "e2", None, "replace(setor_na_ficha, '<achado>', 'removido')", "setor_na_ficha"),
    ("a receita da LGPD deixa os concorrentes", "e2", None, "nullif(array_remove(concorrentes, '<achado>'), '{}')", "concorrentes"),
    ("a receita da LGPD deixa a lista vazia", "e2", None, "nullif(array_remove(concorrentes, '<achado>'), '{}')", "array_remove(concorrentes, '<achado>')"),
    ("a carga não espera a correção nem a outra carga", "x1", ROTA, "  lock table eventos.contas in exclusive mode;\n", ""),
    ("a carga não espera a correção aberta", "x2", ROTA, "in exclusive mode", "in share update exclusive mode"),
    ("a confirmação não espera a carga", "x3", TRAVAR, " for update;", ";"),
    ("a correção não trava a linha", "x4", TRAVAR, " for update;", ";"),
    ("a correção do porta-voz não espera a outra", "x5", "eventos.corrigir_porta_voz", " for update;", ";"),
    ("aplica sem a saas_eventos_1", "t1", None, "if to_regprocedure('eventos.exigir_membro()') is null then", "if false then"),
    ("aplica de novo sem a trava", "t2", None, "if to_regclass('eventos.contas') is not null then", "if false then"),
    ("aplica sem bypassrls", "t3", None, "if not (select r.rolbypassrls or r.rolsuper from", "if false and not (select r.rolbypassrls or r.rolsuper from"),
]


def mutar(nome, funcao, de, para):
    a, b = 0, len(SQL_3)
    if funcao:
        a = SQL_3.index(f"create function {funcao}(")
        b = min(x for x in (SQL_3.find(f, a) for f in ("\nend $$;\n", "\n$$;\n")) if x > 0)
    if SQL_3[a:b].count(de) != 1:
        sys.exit(f"mutante {nome}: o trecho aparece {SQL_3[a:b].count(de)} vezes")
    return SQL_3[:a] + SQL_3[a:b].replace(de, para) + SQL_3[b:]


def main():
    trocas = [(n, k, mutar(n, f, de, para)) for n, k, f, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = t.arvore
    try:
        e.subir()
        if sys.argv[1:] == ["relatorio"]:
            return 0 if ponta_a_ponta(SQL_3, "relatorio", mostrar=True)["p1"] == "ok" else 1
        with ThreadPoolExecutor(4) as fila:
            grupos = [fila.submit(f, SQL_3, b) for f, b in ((unicos, "orig_u"), (simultaneos, "orig_x"), (ponta_a_ponta, "orig_p"), (travas, "orig_t"),
                                                               (outro_dono, "orig_o"))]
            r = {k: v for g in grupos for k, v in g.result().items()}
        for k in [*CASOS, *(k for k in r if k not in CASOS)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_eventos_3: {certos} de {len(CASOS)} casos ok")
        if certos != len(CASOS) or set(r) != set(CASOS):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            return nome, caso, {k: v for k, v in rodar(sql, f"mut_{i}", caso).items() if v != "ok"}

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da saas_eventos_3: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
