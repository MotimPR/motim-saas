"""Ensaio e mutantes da saas_eventos_2 (P-MOT-28), a carga, com o motor do ensaio.py. Postgres 17 descartável, sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/eventos/ensaio_2.py             # os casos, os simultâneos, as travas e o outro dono
  python -I banco_central/testes/eventos/ensaio_2.py mutantes    # e cada mutante, que tem de morrer no caso dito
Aplica a saas_eventos_1 e a 2, cada uma na sua transação, e roda o 2_casos.sql, numa sessão. Além dele:
  - x1: a mesma carga duas vezes ao mesmo tempo: uma inclui, a outra acha tudo igual;
  - x2: a carga chega com a correção de uma pessoa ainda aberta: espera, e a correção fica;
  - t1 a t3: as travas da aplicação (sem a saas_eventos_1, já aplicada, sem bypassrls);
  - o1: os casos de uma sessão com as migrações aplicadas por um dono sem superusuário, como o postgres do Supabase.
Um mutante só conta como morto se o caso dito rodou e falhou, ou se foi ele que passou de LIMITE: há mutante que põe a rota em laço.
Sai 0 só com tudo certo.
"""

import json
import pathlib
import re
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import ensaio as t  # noqa: E402

e = t.e
SQL_1 = t.SQL
SQL_2 = pathlib.Path(e.achar("saas_eventos_2_carga")).read_text(encoding="utf-8")
TESTE = (AQUI / "2_casos.sql").read_text(encoding="utf-8")
APOIO = t.APOIO + TESTE[:TESTE.index("-- a1:")]
UNICOS = "a1 a2 b1 b2 b3 c1 c2 c3 c4 c5 c6 c7 c8 d1 d2 d3 d4 d5 d6 d7 d8 d9 d10 d11 d12 d13 d14 e1".split()
SIMULTANEOS = "x1 x2".split()
CASOS = [*UNICOS, *SIMULTANEOS, "t1", "t2", "t3", "o1"]
LIMITE = "120s"  # por caso


def transacao(sql):
    return f"begin;\n{sql}\ncommit;"


def unicos(sql, b, dono="postgres"):
    s = t.novo(b, transacao(SQL_1), transacao(sql), f"\\c {b} postgres", t.APOIO, f"set statement_timeout = '{LIMITE}';", TESTE, dono=dono)
    m = re.search(r"ENSAIO eventos_2: (\{.*\})", s.stdout)
    if not m and "due to statement timeout" in s.stderr:  # os casos rodam na ordem de UNICOS: parou no primeiro sem resultado
        feitos = dict(x.split("|", 1) for x in e.psql("select caso, resultado from teste.r", b, "-At").stdout.splitlines())
        return {**feitos, next(k for k in UNICOS if k not in feitos): f"PASSOU DO LIMITE de {LIMITE}"}
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


def simultaneos(sql, b, quais=SIMULTANEOS):
    s = t.novo(b, transacao(SQL_1), transacao(sql), APOIO, "create table teste.acabou (n int);")
    if s.returncode != 0:
        return {"abortou": s.stderr[-900:]}
    r = {}

    def corrida(preparo, um, dois, conta, espera):
        """A segunda só começa com a primeira segurando a transação, que só fecha com a segunda presa ou acabada."""
        e.psql(f"truncate teste.acabou; select teste.zera(); {preparo}", b, checar=True)
        sessoes = (f"begin;\nselect 'R ' || ({um})::text;\n" + t.esperar(f"{t.PRESA} or exists (select 1 from teste.acabou)") + "commit;",
                   t.esperar(t.SEGURANDO) + f"begin;\nselect 'R ' || ({dois})::text;\ninsert into teste.acabou values (1);\ncommit;")
        with ThreadPoolExecutor(2) as fila:
            saidas = list(fila.map(lambda q: e.psql(q, b, "-At"), sessoes))
        achado = " / ".join([m for x in saidas for m in re.findall(r"R (.+)", x.stdout)] + [e.psql(conta, b, "-At").stdout.strip()])
        return "ok" if achado == espera else f"FALHOU: {achado} {[x.stderr[-200:] for x in saidas]}"

    carga = "teste.conta(teste.carrega(jsonb_build_array(teste.linha(1{}), teste.linha(2))))"
    if "x1" in quais:
        r["x1"] = corrida("", carga.format(""), carga.format(""), "select count(*) from eventos.eventos", "novo 2 / igual 2 / 2")
    if "x2" in quais:
        r["x2"] = corrida(f"select {carga.format('')};", """teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade Certa"}') = teste.id('Evento 1')""",
                          carga.format(""", '{"organizador": "Entidade C", "modalidade": "online"}'"""),
                          "select organizador || ' ' || modalidade from eventos.eventos where nome = 'Evento 1'",
                          "true / atualizado 1, igual 1 / Entidade Certa online")
    t.apagar(b)
    return r


def travas(sql, b):
    papel = f"create role {b}_p; grant create on database {b} to {b}_p; set local role {b}_p;\n"
    s = {"t1": (t.novo(b, transacao(sql)), "aplique antes a saas_eventos_1"),
         "t2": (t.novo(b, transacao(SQL_1), transacao(sql), transacao(sql)), "saas_eventos_2: já aplicada"),
         "t3": (t.novo(b, transacao(SQL_1), transacao(papel + sql)), "saas_eventos_2: aplique com um papel que tenha bypassrls")}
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
    if caso[0] == "t":
        return travas(sql, b)
    r = unicos(sql, b)
    t.apagar(b)
    return r


# (nome, caso que tem de falhar, função em que se troca (None = no arquivo inteiro), trecho, o que entra no lugar)
UM, ROTA, LER, COM, RELIGA, SOLTA, IGUAL, GRUPOS = (
    f"eventos.{f}" for f in ("carregar_um", "carregar_eventos", "ler_linha", "com_carga", "religar", "soltar", "achar_igual", "grupos_que_mudam"))
REVOGA = "revoke all on function eventos.{} from public, anon, authenticated, service_role;"
SEARCH = " set search_path = pg_catalog, pg_temp"
REGRA = "coalesce(nullif(v_regra, ''), v_estado)"
ERRO = f"jsonb_build_object('em', 'recusado', 'erro', {REGRA});\n"
M = [
    ("a service_role fica com a tabela da carga", "a1", None, "revoke all on table eventos.cargas, eventos.marcas from public, anon, authenticated, service_role;", "revoke all on table eventos.cargas, eventos.marcas from public, anon, authenticated;"),
    ("a conta logada fica com a tabela da carga", "a1", None, "revoke all on table eventos.cargas, eventos.marcas from public, anon, authenticated, service_role;", "revoke all on table eventos.cargas, eventos.marcas from public, anon, service_role;"),
    ("a service_role fica com a tabela das marcas", "a1", None, "revoke all on table eventos.cargas, eventos.marcas from public, anon, authenticated, service_role;", "revoke all on table eventos.cargas from public, anon, authenticated, service_role;"),
    ("a conta logada fica com a sequência", "a1", None, "revoke all on sequence eventos.cargas_vez_seq from public, anon, authenticated, service_role;", "grant usage on sequence eventos.cargas_vez_seq to authenticated;"),
    ("a tabela da carga sem RLS", "a1", None, "alter table eventos.cargas enable row level security;", ""),
    ("a tabela da carga com RLS sem force", "a1", None, "alter table eventos.cargas force row level security;", ""),
    ("a tabela das marcas sem RLS", "a1", None, "alter table eventos.marcas enable row level security;", ""),
    ("a tabela das marcas com RLS sem force", "a1", None, "alter table eventos.marcas force row level security;", ""),
    ("a peça de uma linha aberta", "a2", None, REVOGA.format("carregar_um(jsonb, text[], bigint[], boolean)"), ""),
    ("a peça que lê a linha aberta", "a2", None, REVOGA.format("ler_linha(jsonb)"), ""),
    ("a peça que religa aberta", "a2", None, REVOGA.format("religar(jsonb[])"), ""),
    ("a peça das fontes aberta", "a2", None, REVOGA.format("com_carga(jsonb, jsonb, text[])"), ""),
    ("a peça que solta aberta", "a2", None, REVOGA.format("soltar(jsonb[], jsonb[], text[], bigint[], boolean)"), ""),
    ("a peça que acha o igual aberta", "a2", None, REVOGA.format("achar_igual(jsonb)"), ""),
    ("a peça dos grupos aberta", "a2", None, REVOGA.format("grupos_que_mudam(jsonb, jsonb)"), ""),
    ("a rota aberta à conta logada", "a2", None, REVOGA.format("carregar_eventos(jsonb, boolean)"), REVOGA.format("carregar_eventos(jsonb, boolean)").replace("authenticated, ", "")),
    ("a rota aberta ao anon", "a2", None, REVOGA.format("carregar_eventos(jsonb, boolean)"), REVOGA.format("carregar_eventos(jsonb, boolean)").replace("anon, ", "")),
    ("a rota sem security definer", "a2", ROTA, " security definer", ""),
    ("a rota sem search_path", "a2", ROTA, SEARCH, ""),
    ("a rota sem limite de tempo próprio", "a2", ROTA, " set statement_timeout = '45s'", ""),
    ("a rota pode ler a tabela inteira a cada linha", "a2", ROTA, " set enable_seqscan = off", ""),
    ("a peça de uma linha sem search_path", "a2", UM, SEARCH, ""),
    ("a service_role não entra no esquema", "a2", None, "grant usage on schema eventos to service_role;", ""),
    ("a service_role não executa a rota", "a2", None, "grant execute on function eventos.carregar_eventos(jsonb, boolean) to service_role;", ""),
    ("as fontes se perdem", "b1", LER, "if p_dados ? 'fontes' then", "if false then"),
    ("o perfil fica sem valor de partida", "b1", UM, "  v.perfil := 'mercado';\n", ""),
    ("a lista de segmentos fica sem valor de partida", "b1", UM, "      v.outros_segmentos := '{}';\n", ""),
    ("a inclusão troca a cidade pelo local", "b1", UM, "v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,\n          v_novo.segmento", "v_novo.previsto, v_novo.local, v_novo.uf, v_novo.cidade, v_novo.modalidade,\n          v_novo.segmento"),
    ("a chave guarda o nome", "b1", LER, "'chave', md5(concat_ws(", "'chave', (concat_ws("),
    ("o nome da linha fica em texto", "b1", LER, "'nome', md5(lower(j ->> 'nome'))", "'nome', lower(j ->> 'nome')"),
    ("a cidade da linha fica em texto", "b1", LER, "'cidade', md5(lower(j ->> 'cidade'))", "'cidade', lower(j ->> 'cidade')"),
    ("as marcas guardam o texto", "b1", UM, "select p_id, jsonb_object_agg(n.key, md5(n.value)) from", "select p_id, jsonb_object_agg(n.key, n.value) from"),
    ("grava sem pedir", "b2", ROTA, "p_gravar boolean default false", "p_gravar boolean default true"),
    ("a simulação grava", "b2", ROTA, "if p_gravar is not true or", "if"),
    ("p_gravar nulo grava", "b2", ROTA, "p_gravar is not true", "p_gravar is false"),
    ("a segunda carga inclui de novo", "b3", UM, "where c.chave = p_linha ->> 'chave';\n  if p_id", "where false;\n  if p_id"),
    ("a marca vazia é regravada a cada carga", "b3", UM, "n.value <> '[]' and md5(n.value) is distinct from v_eram ->> n.key", "n.value <> '[]' and md5(n.value) is distinct from v_eram ->> n.key or n.key = 'fontes'"),
    ("a carga não respeita a mudança depois dela", "c3", UM, "v_dona and coalesce(md5(v_atual ->> c.campo) = v_marcas ->> c.campo, false)", "v_dona"),
    ("a carga não olha quem mexeu", "c2", UM, "c.campo <> all (v_pessoa)\n           and (", "("),
    ("a mudança da própria carga conta como de gente", "c5", UM, " and m.por is not null", ""),
    ("a história de outro evento prende o campo", "c1", UM, "where m.evento_id = p_id and m.por is not null", "where m.por is not null"),
    ("a correção some do aviso", "c1", UM, "p_resultado := 'mantido';", "p_resultado := 'igual';"),
    ("o igual sai como mantido", "b3", UM, "if v_atual || v_dados = v_atual then", "if false then"),
    ("o grupo preso perde o resto", "c4", UM, "array(select m from unnest(v_mudam) m where m = any (v_livres))", "v_mudam"),
    ("o atualizado em parte não diz o que ficou", "c1", ROTA, "case when r.p_ficou <> '{}' then", "case when false then"),
    ("o corrigido se mistura com o do arquivo", "c4", UM, "where x.grupo = c.grupo and not x.livre", "where x.campo = c.campo and not x.livre and false"),
    ("a previsão aposentada prende a data", "c5", UM, "where n.key = any (v_livres))", "where n.key = any (v_livres) and v_dados ? n.key)"),
    ("a marca não acompanha a atualização", "c5", UM, "from jsonb_each_text(v_depois) n where", "from jsonb_each_text(v_atual) n where"),
    ("a previsão sobre o dia derruba a carga", "c5", UM, "else v_dados ? c.grupo end", "else true end"),
    ("a previsão nova não entra", "c5", UM, "then p.livre or not v_dados ? c.grupo else", "then v_dados ? c.grupo else"),
    ("o vazio mandado apaga", "c5", LER, "d.value not in ('null', '[]')", "d.value <> '[]'"),
    ("a lista vazia mandada apaga", "c5", LER, "d.value not in ('null', '[]')", "d.value <> 'null'"),
    ("o perfil de partida passa por cima", "c5", LER, "p_dados ? d.key and ", ""),
    ("a chave olha o dia inteiro", "c5", LER, "j ->> 'link', left(v_data, 4)", "j ->> 'link', v_data"),
    ("o que sai do grupo passa por cima do que veio", "c5", COM, "|| p_vem;", "|| (p_vem - case when 'inicio' = any (p_mudam) then '{fim,data_origem}'::text[] else '{}' end);"),
    ("o fim do outro dia fica", "c6", COM, '{"fim": null, "data_origem": null}', '{"data_origem": null}'),
    ("a origem da outra data fica", "c6", COM, '{"fim": null, "data_origem": null}', '{"fim": null}'),
    ("a origem de quem não tinha data fica", "c6", GRUPOS, "p_tem ->> 'previsto', '')", "p_tem ->> 'previsto')"),
    ("a previsão não conta como data", "c6", GRUPOS, "coalesce(p_tem ->> 'inicio', p_tem ->> 'previsto', '')", "p_tem ->> 'inicio'"),
    ("a UF da outra cidade fica", "c6", COM, '{"uf": null, "local": null}', '{"local": null}'),
    ("o local da outra cidade fica", "c6", COM, '{"uf": null, "local": null}', '{"uf": null}'),
    ("outra UF não é outro lugar", "c6", GRUPOS, "\n           or p_vem ->> 'uf' <> p_tem ->> 'uf' and (p_vem ->> 'cidade' is null or p_tem ->> 'cidade' is null)", ""),
    ("a UF corrigida tira o local", "c6", GRUPOS, " and (p_vem ->> 'cidade' is null or p_tem ->> 'cidade' is null)", ""),
    ("a caixa da cidade muda o lugar", "c6", GRUPOS, "lower(p_vem ->> 'cidade') <> lower(p_tem ->> 'cidade')", "p_vem ->> 'cidade' <> p_tem ->> 'cidade'"),
    ("os outros do outro segmento ficam", "c6", COM, "case when 'segmento' = any (p_mudam)", "case when false"),
    ("outra porta não tira o resto", "c6", GRUPOS, "p_vem ->> 'porta' <> p_tem ->> 'porta' or ", ""),
    ("outro link da porta não tira o resto", "c6", GRUPOS, " or p_vem ->> 'porta_link' <> p_tem ->> 'porta_link'", ""),
    ("a situação da outra porta fica", "c6", COM, '"porta_situacao": null, ', ""),
    ("o link da outra porta fica", "c6", COM, '"porta_link": null, ', ""),
    ("o prazo da outra porta fica", "c6", COM, '"prazo": null, ', ""),
    ("a conferência da outra porta fica", "c6", COM, ', "porta_conferida_em": null', ""),
    ("o grupo sem o principal se mistura", "c6", UM, "then p.livre or not v_dados ? c.grupo else", "then true else"),
    ("o texto que outro escreveu volta depois de apagado", "c7", UM, "(select coalesce(jsonb_object_agg(n.key, ''), '{}') from jsonb_each_text(v_atual) n", "(select '{}'::jsonb from jsonb_each_text(v_atual) n"),
    ("o excluído não é visto", "c7", UM, "  if v_marcas is distinct from v_eram then", "  if v_marcas is distinct from v_eram and v.excluido_em is null then"),
    ("o texto apagado da carga volta", "c7", UM, "coalesce(v_marcas ->> c.campo, v_vazio) = v_vazio\n", "true\n"),
    ("a segunda linha apaga a marca da primeira", "c7", UM, "v_marcas := coalesce(v_eram, '{}') ||", "v_marcas :="),
    ("a segunda linha muda o evento", "c8", UM, "v_dona and coalesce(", "coalesce("),
    ("a primeira linha que saiu do arquivo ainda é a que muda", "c8", UM, " and c.chave = any (p_chaves)", ""),
    ("a que muda o evento é a mais nova", "c8", UM, "c.vez < v_vez", "c.vez > v_vez"),
    ("a linha de outro evento tira a vez", "c8", UM, "c.evento_id = p_id and c.vez < v_vez", "c.vez < v_vez"),
    ("a linha de outra data fica com o evento", "c8", SOLTA, "(x.data is distinct from x.data_dona or x.cidade <> x.cidade_dona)", "(x.cidade <> x.cidade_dona)"),
    ("a linha de outra cidade fica com o evento", "c8", SOLTA, "(x.data is distinct from x.data_dona or x.cidade <> x.cidade_dona)", "(x.data is distinct from x.data_dona)"),
    ("a linha da data que uma pessoa pôs perde o evento", "c8", SOLTA, " and (x.data is distinct from x.data_hoje or x.cidade <> x.cidade_hoje)", ""),
    ("a linha da cidade que uma pessoa pôs perde o evento", "c8", SOLTA, "(x.data is distinct from x.data_hoje or x.cidade <> x.cidade_hoje)", "(x.data is distinct from x.data_hoje or x.cidade <> x.cidade_dona)"),
    ("a segunda linha do excluído vira evento novo", "c8", SOLTA, "x.em_uso and ", ""),
    ("o excluído é atualizado", "d1", UM, "  if v.excluido_em is not null then", "  if false then"),
    ("o excluído à mão volta", "d1", IGUAL, "   where lower(e.nome) = lower(p_dados ->> 'nome')", "   where e.excluido_em is null and lower(e.nome) = lower(p_dados ->> 'nome')"),
    ("liga ao excluído com outro em uso", "d1", IGUAL, "order by e.excluido_em is not null, ", "order by "),
    ("repetido só com a mesma caixa", "d2", IGUAL, "   where lower(e.nome) = lower(p_dados ->> 'nome')", "   where e.nome = p_dados ->> 'nome'"),
    ("cidade não informada duplica", "d2", IGUAL, "e.cidade is null or p_dados ->> 'cidade' is null or ", ""),
    ("o da mesma cidade não vem antes", "d2", IGUAL, "lower(e.cidade) is distinct from lower(p_dados ->> 'cidade'), e.id", "e.id"),
    ("a lista vazia de quem incluiu à mão não enche", "d2", UM, "coalesce(v_atual ->> c.campo, '[]') = '[]'", "v_atual ->> c.campo is null"),
    ("a lista esvaziada enche de novo", "d2", UM, "coalesce(v_marcas ->> c.campo, v_vazio) = v_vazio\n", "(coalesce(v_marcas ->> c.campo, v_vazio) = v_vazio or v_atual ->> c.campo = '[]')\n"),
    ("o que depende do dia não entra no incluído à mão", "d2", UM, "and not (c.grupo = any (v_mudam) and exists (", "and not (exists ("),
    ("o igual a outro derruba a carga", "d3", UM, "  exception when unique_violation then\n    p_resultado := 'repetido';", "  exception when division_by_zero then\n    p_resultado := 'repetido';"),
    ("a carga cria um repetido sem cidade", "d3", UM, "perform eventos.recusar_repetido(v_novo);", "null;"),
    ("o par antigo trava os outros campos", "d2", UM, "is distinct from (lower(v.nome), v.inicio, v.previsto, lower(v.cidade))", "is distinct from (null::text, null::date, null::text, null::text)"),
    ("a chave é só o link", "d4", LER, "lower(j ->> 'nome'), j ->> 'link', left", "j ->> 'link', left"),
    ("a chave não olha o link", "d4", LER, "lower(j ->> 'nome'), j ->> 'link', left", "lower(j ->> 'nome'), left"),
    ("a chave não olha o ano", "d4", LER, "j ->> 'link', left(v_data, 4)", "j ->> 'link'"),
    ("a chave não olha o ano da previsão", "d4", LER, "coalesce(j ->> 'inicio', j ->> 'previsto')", "j ->> 'inicio'"),
    ("a lista dos resultados começa onde se grava primeiro", "d8", ROTA, "  v_itens := v_lidas;\n", "  v_itens := '{}';\n"),
    ("a lista das linhas começa onde se grava primeiro", "e1", ROTA, "  v_itens := v_lidas;\n", "  v_itens := v_lidas; v_lidas := '{}';\n"),
    ("a cidade não separa os eventos", "c8", IGUAL, "     and (e.cidade is null or p_dados ->> 'cidade' is null or lower(e.cidade) = lower(p_dados ->> 'cidade'))\n", ""),
    ("largar o mesmo evento de novo derruba a carga", "c8", SOLTA, "    delete from eventos.cargas c where c.chave = r.chave and exists (select 1 from eventos.cargas k where k.evento_id = c.evento_id and k.chave <> c.chave);\n", ""),
    ("a linha que mudou de chave é sempre nova", "d5", ROTA, "    v_lidas := eventos.religar(v_lidas);\n", ""),
    ("a data nova não religa", "d5", RELIGA, "or starts_with(n.data, coalesce(c.data, ''))", "or false"),
    ("só o sem data ganha data", "d5", RELIGA, "or starts_with(n.data, coalesce(c.data, ''))", "or c.data is null"),
    ("a data igual depende do ano que a pessoa pôs", "d5", RELIGA, "c.data is not distinct from n.data\n", "false\n"),
    ("o sem data que só mudou de link é outro", "d5", RELIGA, "c.data is not distinct from n.data\n", "c.data = n.data\n"),
    ("a cidade que entrou separa", "d5", RELIGA, " or c.cidade is null and c.cidade_hoje is null", ""),
    ("a cidade que saiu separa", "d5", RELIGA, "n.cidade is null or ", ""),
    ("a data da linha não acompanha o arquivo", "d5", ROTA, "data = u.l ->> 'data', ", ""),
    ("a cidade da linha não acompanha o arquivo", "d5", ROTA, ", cidade = u.l ->> 'cidade' from", " from"),
    ("o que veio no arquivo sai como fora dele", "d5", ROTA, " and c.chave = any (v_chaves)", " and false"),
    ("a linha que segue no arquivo perde o evento", "d6", RELIGA, "not exists (select 1 from linhas x where x.chave = c.chave)", "true"),
    ("a edição seguinte toma a anterior", "d6", RELIGA, " and left(n.data, 4) = coalesce(left(c.data_hoje, 4), left(n.data, 4))", ""),
    ("a edição seguinte toma a que a pessoa previu", "d6", RELIGA, "coalesce(e.inicio::text, e.previsto) as data_hoje", "e.inicio::text as data_hoje"),
    ("com o link novo, outra cidade é o mesmo evento", "d6", RELIGA, "(n.cidade is null or n.cidade in (c.cidade, c.cidade_hoje) or c.cidade is null and c.cidade_hoje is null)", "true"),
    ("a linha sem data ganha da mesma data", "d6", RELIGA, "length(c.data) desc nulls last,\n", "\n"),
    ("o ano ganha do mês", "d6", RELIGA, "length(c.data) desc nulls last", "length(c.data)"),
    ("a mesma cidade não ganha", "d6", RELIGA, "coalesce(n.cidade in (c.cidade, c.cidade_hoje), false) desc, ", ""),
    ("o mesmo link não ganha", "d6", RELIGA, "c.chave <> n.sem_ano, ", ""),
    ("duas linhas antigas para uma nova derrubam a carga", "d6", RELIGA, " and not exists (select 1 from eventos.cargas x where x.chave = r.chave)", ""),
    ("o excluído sai como fora do arquivo", "d6", ROTA, "e.excluido_em is null and ", ""),
    ("o incluído à mão sai como fora do arquivo", "d6", ROTA, "exists (select 1 from eventos.cargas c where c.evento_id = e.id)\n        and ", ""),
    ("a repetida não volta à fila", "d7", ROTA, "exit when cardinality(v_repetidas) in (0, cardinality(v_fila));", "exit;"),
    ("a repetida não espera as novas", "d7", ROTA, "where u.i <> all (v_soltas) order by u.o)", "where false order by u.o)"),
    ("as novas vão antes das que já têm evento", "d7", ROTA, "where x.vez = x.primeira order by x.vez);", "where false order by x.vez);"),
    ("a linha que mudaria um evento repetido fica com ele", "d8", SOLTA, " or x.em = 'repetido' and x.l ? 'continua'", ""),
    ("a linha do excluído fica com ele", "d8", SOLTA, "or x.em = 'excluido' or", "or"),
    ("a linha que não mudou de chave larga o evento dela", "d8", SOLTA, " and x.l ? 'continua' or", " or"),
    ("o evento que a linha largou some do que saiu do arquivo", "d8", SOLTA, "c.chave = r.chave and exists (select 1 from eventos.cargas k where k.evento_id = c.evento_id and k.chave <> c.chave);", "c.chave = r.chave;"),
    ("a linha que passou para outro ainda diz que continua", "d8", ROTA, "'{exata,continua}'", "'{exata}'"),
    ("a linha solta não é carregada de novo", "d8", ROTA, "where s.i = any (v_resto || v_soltas) or", "where s.i = any (v_resto) or"),
    ("o excluído toma o lugar de quem quer sair", "d8", SOLTA, " and a.p_id <> all (p_presos)", ""),
    ("a linha nova fica com quem quer sair", "d8", UM, "if p_id = any (p_presos) then", "if false then"),
    ("a linha nova que espera não volta à fila", "d8", ROTA, "            if r.p_resultado = 'repetido' then", "            if r.p_resultado = 'repetido' and r.p_id is null then"),
    ("a edição mais próxima não vem antes", "d9", RELIGA, "n.data, n.chave, c.vez", "n.i, c.vez"),
    ("a data que uma pessoa pôs não vem antes", "d9", RELIGA, "n.data is distinct from c.data_hoje,", ""),
    ("a cidade que uma pessoa pôs não conta", "d9", RELIGA, "n.cidade in (c.cidade, c.cidade_hoje) or c.cidade is null and c.cidade_hoje is null", "n.cidade = c.cidade or c.cidade is null"),
    ("a nova sem cidade vai na frente", "d9", ROTA, "v_lidas[s.i] ->> 'cidade' is null, ", ""),
    ("as novas vão na ordem do arquivo", "d9", ROTA, "order by c.vez, v_lidas[s.i] ->> 'cidade' is null, v_lidas[s.i] ->> 'data', v_chaves[s.i]);", "order by c.vez, v_lidas[s.i] ->> 'cidade' is null, s.i);"),
    ("a linha recusada tira as chaves do lugar", "e1", ROTA, "v_chaves[i] := v_dados ->> 'chave';", "v_chaves := v_chaves || (v_dados ->> 'chave');"),
    ("a linha recusada não para a carga", "e1", ROTA, " or v_saida -> 'recusado' <> '[]' then", " then"),
    ("duas linhas com a mesma chave passam", "e1", ROTA, "if v_dados ->> 'chave' = any (v_chaves) then", "if false then"),
    ("a recusa conta errado a linha", "e1", ROTA, "'linha', u.linha", "'linha', u.linha - 1"),
    ("a recusa da leitura não diz a regra", "e1", ROTA, ERRO + "      end;", ERRO.replace(REGRA, "v_estado") + "      end;"),
    ("a recusa da gravação não diz a regra", "e1", ROTA, ERRO + "          end;", ERRO.replace(REGRA, "v_estado") + "          end;"),
    ("a recusa da leitura mostra o texto do evento", "e1", ROTA, ERRO + "      end;", ERRO.replace(REGRA, "sqlerrm") + "      end;"),
    ("o mês que vira dia não olha o igual", "d10", RELIGA, "where length(x.l ->> 'data') > least(length(coalesce(c.data, '')), length(coalesce(e.inicio::text, e.previsto, '')))", "where false"),
    ("a mesma, quando a linha muda de chave", "d10", RELIGA, ", 'exata', r.exata", ""),
    ("só conta a data que o evento tem", "d10", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(e.inicio::text, e.previsto, '')))", "length(coalesce(e.inicio::text, e.previsto, ''))"),
    ("só conta a data que a linha dizia", "d10", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(e.inicio::text, e.previsto, '')))", "length(coalesce(c.data, ''))"),
    ("com outra chave, só conta a data que o evento tem", "d10", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(c.data_hoje, '')))", "length(coalesce(c.data_hoje, ''))"),
    ("com outra chave, só conta a data que a linha dizia", "d10", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(c.data_hoje, '')))", "length(coalesce(c.data, ''))"),
    ("a linha sem data não conta como menos exata", "d10", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(c.data_hoje, '')))", "least(length(c.data), length(c.data_hoje))"),
    ("a mesma linha larga dois eventos com a mesma chave", "d10", SOLTA, "md5(c.chave || '|' || c.evento_id)", "md5(c.chave)"),
    ("o corrigido fica com a edição que já tem evento", "d10", RELIGA, "coalesce((select a.p_em_uso and a.p_id <> c.evento_id from eventos.achar_igual(jsonb_build_object('cidade', c.cidade_evento) || (p_linhas[n.i] -> 'dados')) a), false),", ""),
    ("o evento dela conta como outro", "d10", RELIGA, "a.p_em_uso and a.p_id <> c.evento_id from", "a.p_em_uso from"),
    ("o excluído conta como outro evento", "d10", RELIGA, "a.p_em_uso and a.p_id <> c.evento_id from", "a.p_id <> c.evento_id from"),
    ("sem outro evento, a linha vai por último", "d10", RELIGA, "|| (p_linhas[n.i] -> 'dados')) a), false),", "|| (p_linhas[n.i] -> 'dados')) a), true),"),
    ("na ordem, a linha sem cidade casa com a de outra", "d10", RELIGA, "jsonb_build_object('cidade', c.cidade_evento) || ", ""),
    ("a mais exata não passa para o igual", "d10", SOLTA, " or (x.l ->> 'exata')::boolean\n", "\n"),
    ("a linha sem cidade passa para o evento de outra", "d10", SOLTA, "jsonb_build_object('cidade', r.cidade_evento) || (r.l -> 'dados')", "r.l -> 'dados'"),
    ("a edição nova entra no evento da outra antes de passar", "d10", UM, "if (p_linha ->> 'exata')::boolean\n", "if false\n"),
    ("a linha espera o excluído igual a ela", "d13", UM, "a.p_em_uso and a.p_id <> v.id from", "a.p_id <> v.id from"),
    ("a linha espera o próprio evento", "d13", UM, "a.p_em_uso and a.p_id <> v.id from", "a.p_em_uso from"),
    ("a linha sem cidade espera o evento de outra", "d13", UM, "jsonb_build_object('cidade', v.cidade) || v_dados", "v_dados"),
    ("a que saiu do arquivo não perde a vez", "d11", ROTA, "update eventos.cargas c set vez = default where c.chave = r.chave;", "null;"),
    ("só perde a vez a mais antiga que todas", "d11", ROTA, "max(k.vez) as ultima", "min(k.vez) as ultima"),
    ("a que saiu perde a vez a cada carga", "d11", ROTA, "where c.vez < d.ultima and c.chave <> all", "where c.chave <> all"),
    ("a que segue no arquivo também perde a vez", "d11", ROTA, "c.vez < d.ultima and c.chave <> all (v_chaves)", "c.vez < d.ultima"),
    ("as que saíram trocam de ordem", "d11", ROTA, "c.chave <> all (v_chaves) order by c.vez loop", "c.chave <> all (v_chaves) order by c.vez desc loop"),
    ("sem a cidade da primeira, as outras não se separam", "d11", SOLTA, "order by u.l ->> 'cidade' is null, c.vez) as cidade_dona", "order by c.vez) as cidade_dona"),
    ("a cidade de referência é a da linha mais nova", "d11", SOLTA, "order by u.l ->> 'cidade' is null, c.vez) as cidade_dona", "order by u.l ->> 'cidade' is null, c.vez desc) as cidade_dona"),
    ("a carga repetida troca a vez das que saíram", "d11", ROTA, "from eventos.cargas k where k.chave = any (v_chaves) group", "from eventos.cargas k group"),
    ("a que sai não preenche antes a que diz a cidade", "d12", SOLTA, "x.cidade is null, x.chave\n", "x.chave\n"),
    ("as que saem vão na ordem do arquivo", "d9", SOLTA, "x.cidade is null, x.chave\n", "x.cidade is null, x.i\n"),
    ("o que sobrou recebe a edição seguinte", "d12", SOLTA, "set nome = '', chave", "set chave"),
    ("o que sobrou com a linha que já tinha saído recebe a edição seguinte", "d12", SOLTA, " and k.chave = any (p_chaves));", ");"),
    ("a linha que volta ao evento dela não muda mais de link", "d12", ROTA, "set nome = u.l ->> 'nome', data", "set data"),
    ("a linha sem cidade escolhe de novo o evento", "d12", SOLTA, "      insert into eventos.cargas (chave, evento_id, nome, data, cidade) values (r.chave, v_outro, r.l ->> 'nome', r.data, r.cidade);\n", "      null;\n"),
    ("a linha passa para o excluído igual a ela", "d13", SOLTA, "where a.p_em_uso and a.p_id <> r.evento_id", "where a.p_id <> r.evento_id"),
    ("a linha passa para o evento dela mesma", "d10", SOLTA, "where a.p_em_uso and a.p_id <> r.evento_id and", "where a.p_em_uso and"),
    ("a linha não espera o igual nascer", "d13", UM, "or p_espera and p_linha ? 'par'", "or false"),
    ("a linha espera sem haver outra igual a ela no arquivo", "d14", UM, "p_espera and p_linha ? 'par'", "p_espera"),
    ("a linha não espera no evento de outro nome", "d14", UM, "(lower(v_depois ->> 'nome'), ", "(lower(v_dados ->> 'nome'), "),
    ("a linha não espera no evento de outro dia", "d13", UM, "v_depois ->> 'inicio', ", "v_dados ->> 'inicio', "),
    ("a linha não espera no evento de outra previsão", "d14", UM, ", v_depois ->> 'previsto')", ", v_dados ->> 'previsto')"),
    ("a linha não espera no evento de outra cidade", "d13", UM, "or (p_linha ->> 'par')::boolean and", "or false and"),
    ("a caixa do nome é outro nome", "d14", UM, "(lower(v_depois ->> 'nome'), ", "(v_depois ->> 'nome', "),
    ("a caixa da cidade é outra cidade", "d14", UM, "lower(v_depois ->> 'cidade') <> lower(v_dados ->> 'cidade')", "v_depois ->> 'cidade' <> v_dados ->> 'cidade'"),
    ("a linha espera a que não diz a cidade e serve ao evento dela", "d14", UM, "or (p_linha ->> 'par')::boolean and", "or"),
    ("a linha espera a outra do mesmo evento", "d14", ROTA, "b.evento_id is distinct from a.evento_id and ", ""),
    ("a linha espera a de um excluído", "d14", ROTA, " and b.excluido_em is null\n", "\n"),
    ("a linha espera a de outra cidade", "d14", ROTA, "and coalesce(b.cidade = coalesce(a.cidade, a.cidade_hoje), true)", ""),
    ("a linha sem cidade espera a de qualquer uma", "d14", ROTA, "coalesce(a.cidade, a.cidade_hoje)", "a.cidade"),
    ("a linha não espera a que não diz a cidade", "d14", ROTA, "coalesce(b.cidade = coalesce(a.cidade, a.cidade_hoje), true)", "b.cidade = coalesce(a.cidade, a.cidade_hoje)"),
    ("a linha espera a de outra data", "d14", ROTA, "b.nome = a.nome and b.data = a.data", "b.nome = a.nome"),
    ("a sem data que faltou uma carga volta como nova", "d14", RELIGA, "case when c.nome = '' then c.chave else c.nome end as procura", "c.nome as procura"),
    ("a resposta fala do evento que a linha deixou", "d14", ROTA, "'atualizado', 'id', r.p_id)", "'atualizado')"),
    ("a linha que esperou não fica com o evento dela", "d13", ROTA, "exit when v_repetidas = '{}' or v_fase = 3;", "exit;"),
    ("na carga seguinte, a que espera já não é a mais exata", "d13", ROTA, "\n       and ((u.l ->> 'exata')::boolean and u.item ->> 'em' = 'repetido') is not true;", ";"),
    ("a que espera sem data anterior já não é a mais exata", "d13", RELIGA, "least(length(coalesce(c.data, '')), length(coalesce(e", "least(length(c.data), length(coalesce(e"),
    ("a que fica só muda o evento na carga seguinte", "d13", ROTA, "or s.i <> all (v_repetidas) and v_itens[s.i] ? 'ficou'\n", "or false\n"),
    ("a que mudou o evento e voltou à fila diz que ele ficou igual", "d13", ROTA, "in ('igual', 'mantido') and v_itens[i] @>", "is null and v_itens[i] @>"),
    ("a que fica se compara com a que sai", "d13", SOLTA, "(not r.separa or r.evento_id = any (v_deixados))", "not r.separa"),
    ("a que fica se compara com a que espera", "d13", SOLTA, " or p_espera and (r.l ->> 'exata')::boolean and r.em = 'repetido') then", ") then"),
    ("a que fica nunca se separa da que espera", "d13", SOLTA, " or p_espera and (r.l", " or (r.l"),
    ("a que espera escreve antes de as outras se separarem", "d13", ROTA, "v_fase < 3", "v_fase < 2"),
    ("a que fica se compara antes de a outra sair", "d13", SOLTA, "order by x.separa, ", "order by "),
    ("as outras esperam a que não vai sair", "d13", SOLTA, "(r.l ->> 'exata')::boolean and r.em = 'repetido') then", "(r.l ->> 'exata')::boolean) then"),
    ("a recusa da gravação mostra o texto do evento", "e1", ROTA, ERRO + "          end;", ERRO.replace(REGRA, "sqlerrm") + "          end;"),
    ("aceita o que não é lista", "e1", ROTA, "if jsonb_typeof(p_eventos) is distinct from 'array' then", "if false then"),
    ("duas cargas não se esperam", "x1", ROTA, "  lock table eventos.eventos in exclusive mode;\n", ""),
    ("a carga não espera a correção aberta", "x2", ROTA, "in exclusive mode", "in share update exclusive mode"),
    ("aplica sem a saas_eventos_1", "t1", None, "if to_regprocedure('eventos.recusar_repetido(eventos.eventos)') is null then", "if false then"),
    ("aplica de novo sem a trava", "t2", None, "if to_regclass('eventos.cargas') is not null then", "if false then"),
    ("aplica sem bypassrls", "t3", None, "if not (select r.rolbypassrls or r.rolsuper from", "if false and not (select r.rolbypassrls or r.rolsuper from"),
]


def main():
    t.SQL = SQL_2  # a t.mutar troca o trecho na migração deste ensaio
    trocas = [(n, k, t.mutar(n, f, de, para)) for n, k, f, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = t.arvore
    try:
        e.subir()
        with ThreadPoolExecutor(4) as fila:
            grupos = [fila.submit(f, SQL_2, b) for f, b in ((unicos, "orig_u"), (simultaneos, "orig_x"), (travas, "orig_t"), (outro_dono, "orig_o"))]
            r = {k: v for g in grupos for k, v in g.result().items()}
        for k in [*CASOS, *(k for k in r if k not in CASOS)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_eventos_2: {certos} de {len(CASOS)} casos ok")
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
            elif "PASSOU" in falhos[caso]:
                print(f"  morto pelo limite no {caso}: {nome}")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da saas_eventos_2: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
