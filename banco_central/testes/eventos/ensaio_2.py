"""Ensaio e mutantes da saas_eventos_2 (P-MOT-28), a carga, com o motor do ensaio.py. Postgres 17 descartável, sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/eventos/ensaio_2.py             # os casos, os simultâneos, as travas e o outro dono
  python -I banco_central/testes/eventos/ensaio_2.py mutantes    # e cada mutante, que tem de morrer no caso dito
Aplica a saas_eventos_1 e a 2, cada uma na sua transação, e roda o 2_casos.sql, numa sessão. Além dele:
  - x1: a mesma carga duas vezes ao mesmo tempo: uma inclui, a outra acha tudo igual;
  - x2: a carga chega com a correção de uma pessoa ainda aberta: espera, e a correção fica;
  - t1 a t3: as travas da aplicação (sem a saas_eventos_1, já aplicada, sem bypassrls);
  - o1: os casos de uma sessão com as migrações aplicadas por um dono sem superusuário, como o postgres do Supabase.
Um mutante só conta como morto se o caso dito rodou e falhou. Sai 0 só com tudo certo.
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
UNICOS = "a1 a2 b1 b2 b3 c1 c2 c3 c4 c5 c6 d1 d2 d3 d4 d5 d6 d7 e1".split()
SIMULTANEOS = "x1 x2".split()
CASOS = [*UNICOS, *SIMULTANEOS, "t1", "t2", "t3", "o1"]


def transacao(sql):
    return f"begin;\n{sql}\ncommit;"


def unicos(sql, b, dono="postgres"):
    s = t.novo(b, transacao(SQL_1), transacao(sql), f"\\c {b} postgres", t.APOIO, TESTE, dono=dono)
    m = re.search(r"ENSAIO eventos_2: (\{.*\})", s.stdout)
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
UM, ROTA, LER, COM, RELIGA = (f"eventos.{f}" for f in ("carregar_um", "carregar_eventos", "ler_linha", "com_carga", "religar"))
REVOGA = "revoke all on function eventos.{} from public, anon, authenticated, service_role;"
SEARCH = " set search_path = pg_catalog, pg_temp"
REGRA = "coalesce(nullif(v_regra, ''), v_estado)"
ERRO = f"jsonb_build_object('em', 'recusado', 'erro', {REGRA});\n"
M = [
    ("a service_role fica com a tabela da carga", "a1", None, "revoke all on table eventos.cargas from public, anon, authenticated, service_role;", "revoke all on table eventos.cargas from public, anon, authenticated;"),
    ("a conta logada fica com a tabela da carga", "a1", None, "revoke all on table eventos.cargas from public, anon, authenticated, service_role;", "revoke all on table eventos.cargas from public, anon, service_role;"),
    ("a tabela da carga sem RLS", "a1", None, "alter table eventos.cargas enable row level security;", ""),
    ("a tabela da carga com RLS sem force", "a1", None, "alter table eventos.cargas force row level security;", ""),
    ("a peça de uma linha aberta", "a2", None, REVOGA.format("carregar_um(jsonb)"), ""),
    ("a peça que lê a linha aberta", "a2", None, REVOGA.format("ler_linha(jsonb)"), ""),
    ("a peça que religa aberta", "a2", None, REVOGA.format("religar(jsonb[])"), ""),
    ("a peça das fontes aberta", "a2", None, REVOGA.format("com_carga(eventos.eventos, jsonb)"), ""),
    ("a rota aberta à conta logada", "a2", None, REVOGA.format("carregar_eventos(jsonb, boolean)"), REVOGA.format("carregar_eventos(jsonb, boolean)").replace("authenticated, ", "")),
    ("a rota aberta ao anon", "a2", None, REVOGA.format("carregar_eventos(jsonb, boolean)"), REVOGA.format("carregar_eventos(jsonb, boolean)").replace("anon, ", "")),
    ("a rota sem security definer", "a2", ROTA, " security definer", ""),
    ("a rota sem search_path", "a2", ROTA, SEARCH, ""),
    ("a rota sem limite de tempo próprio", "a2", ROTA, " set statement_timeout = '30s'", ""),
    ("a peça de uma linha sem search_path", "a2", UM, SEARCH, ""),
    ("a service_role não entra no esquema", "a2", None, "grant usage on schema eventos to service_role;", ""),
    ("a service_role não executa a rota", "a2", None, "grant execute on function eventos.carregar_eventos(jsonb, boolean) to service_role;", ""),
    ("as fontes se perdem", "b1", COM, "if p_dados ? 'fontes' then", "if false then"),
    ("o perfil fica sem valor de partida", "b1", UM, "  v.perfil := 'mercado';\n", ""),
    ("a inclusão troca a cidade pelo local", "b1", UM, "v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,\n          v_novo.segmento", "v_novo.previsto, v_novo.local, v_novo.uf, v_novo.cidade, v_novo.modalidade,\n          v_novo.segmento"),
    ("a chave guarda o nome", "b1", LER, "'chave', md5(concat_ws(", "'chave', (concat_ws("),
    ("o nome da linha fica em texto", "b1", LER, "'nome', md5(lower(j ->> 'nome'))", "'nome', lower(j ->> 'nome')"),
    ("a cidade da linha fica em texto", "b1", LER, "'cidade', md5(lower(j ->> 'cidade'))", "'cidade', lower(j ->> 'cidade')"),
    ("as marcas guardam o texto", "b1", UM, "v_marcas := (select jsonb_object_agg(n.key, md5(n.value))", "v_marcas := (select jsonb_object_agg(n.key, n.value)"),
    ("grava sem pedir", "b2", ROTA, "p_gravar boolean default false", "p_gravar boolean default true"),
    ("a simulação grava", "b2", ROTA, "if p_gravar is not true or", "if"),
    ("p_gravar nulo grava", "b2", ROTA, "p_gravar is not true", "p_gravar is false"),
    ("a segunda carga inclui de novo", "b3", UM, "where c.chave = v_chave;\n  if p_id", "where false;\n  if p_id"),
    ("a carga não respeita a mudança depois dela", "c3", UM, "md5(v_atual ->> c.campo) is not distinct from v_marcas ->> c.campo or", "true or"),
    ("a carga não olha quem mexeu", "c2", UM, "c.campo <> all (v_pessoa)\n           and (", "("),
    ("a mudança da própria carga conta como de gente", "c5", UM, " and m.por is not null", ""),
    ("a história de outro evento prende o campo", "c1", UM, "where m.evento_id = p_id and m.por is not null", "where m.por is not null"),
    ("a correção some do aviso", "c1", UM, "else 'mantido' end", "else 'igual' end"),
    ("o atualizado em parte não diz o que ficou", "c1", ROTA, "case when r.p_ficou <> '{}' then", "case when false then"),
    ("o corrigido se mistura com o do arquivo", "c4", UM, "where x.grupo = c.grupo and not x.livre", "where x.campo = c.campo and not x.livre"),
    ("a previsão aposentada prende a data", "c5", UM, "where n.key = any (v_livres))", "where n.key = any (v_livres) and v_dados ? n.key)"),
    ("a marca não acompanha a atualização", "c5", UM, "from jsonb_each_text(v_depois) n where", "from jsonb_each_text(v_atual) n where"),
    ("a previsão sobre o dia derruba a carga", "c5", UM, "\n     and (v_atual ->> c.grupo is null or v_dados ? c.grupo)", "\n     and true"),
    ("a previsão nova não entra", "c5", UM, "v_atual ->> c.grupo is null or v_dados ? c.grupo", "v_dados ? c.grupo"),
    ("a previsão mandada com o dia some calada", "c5", UM, "v_atual ->> c.grupo is null or v_dados ? c.grupo", "v_atual ->> c.grupo is null"),
    ("o vazio mandado apaga", "c5", LER, "d.value not in ('null', '[]')", "d.value <> '[]'"),
    ("a lista vazia mandada apaga", "c5", LER, "d.value not in ('null', '[]')", "d.value <> 'null'"),
    ("o perfil de partida passa por cima", "c5", LER, "p_dados ? d.key and ", ""),
    ("a chave olha o dia inteiro", "c5", LER, "j ->> 'link', left(v_data, 4)", "j ->> 'link', v_data"),
    ("o que sai do grupo passa por cima do que veio", "c5", COM, "v_saem || n)", "n || v_saem)"),
    ("o fim do outro dia fica", "c6", COM, '{"fim": null, "data_origem": null}', '{"data_origem": null}'),
    ("a origem da outra data fica", "c6", COM, '{"fim": null, "data_origem": null}', '{"fim": null}'),
    ("a origem de quem não tinha data fica", "c6", COM, "a ->> 'previsto', '')", "a ->> 'previsto')"),
    ("a previsão não conta como data", "c6", COM, "coalesce(a ->> 'inicio', a ->> 'previsto', '')", "a ->> 'inicio'"),
    ("a UF da outra cidade fica", "c6", COM, '{"uf": null, "local": null}', '{"local": null}'),
    ("o local da outra cidade fica", "c6", COM, '{"uf": null, "local": null}', '{"uf": null}'),
    ("outra UF não é outro lugar", "c6", COM, " or n ->> 'uf' <> a ->> 'uf'", ""),
    ("a caixa da cidade muda o lugar", "c6", COM, "lower(n ->> 'cidade') <> lower(a ->> 'cidade')", "n ->> 'cidade' <> a ->> 'cidade'"),
    ("os outros do outro segmento ficam", "c6", COM, "if n ->> 'segmento' <> a ->> 'segmento' then", "if false then"),
    ("outra porta não tira o resto", "c6", COM, "n ->> 'porta' <> a ->> 'porta' or ", ""),
    ("outro link da porta não tira o resto", "c6", COM, " or n ->> 'porta_link' <> a ->> 'porta_link'", ""),
    ("a situação da outra porta fica", "c6", COM, '"porta_situacao": null, ', ""),
    ("o link da outra porta fica", "c6", COM, '"porta_link": null, ', ""),
    ("o prazo da outra porta fica", "c6", COM, '"prazo": null, ', ""),
    ("a conferência da outra porta fica", "c6", COM, ', "porta_conferida_em": null', ""),
    ("o grupo sem o principal se mistura", "c6", UM, "\n     and (v_atual ->> c.grupo is null or v_dados ? c.grupo)", "\n     and true"),
    ("o excluído é atualizado", "d1", UM, "  if v.excluido_em is not null then", "  if false then"),
    ("o excluído à mão volta", "d1", UM, "     where lower(e.nome) = lower(v_novo.nome)", "     where e.excluido_em is null and lower(e.nome) = lower(v_novo.nome)"),
    ("liga ao excluído com outro em uso", "d1", UM, "order by e.excluido_em is not null, ", "order by "),
    ("repetido só com a mesma caixa", "d2", UM, "     where lower(e.nome) = lower(v_novo.nome)", "     where e.nome = v_novo.nome"),
    ("cidade não informada duplica", "d2", UM, "e.cidade is null or v_novo.cidade is null or ", ""),
    ("o da mesma cidade não vem antes", "d2", UM, "lower(e.cidade) is distinct from lower(v_novo.cidade), e.id", "e.id"),
    ("a ligação com o incluído à mão não fica", "d2", UM, "values (v_chave, p_id, p_linha ->> 'nome', p_linha ->> 'data', p_linha ->> 'cidade', v_marcas);", "select v_chave, p_id, p_linha ->> 'nome', p_linha ->> 'data', p_linha ->> 'cidade', v_marcas where p_resultado = 'novo';"),
    ("a lista vazia de quem incluiu à mão não enche", "d2", UM, " or v_atual ->> c.campo = '[]' and not v_marcas ? c.campo", ""),
    ("a lista esvaziada enche de novo", "d2", UM, " and not v_marcas ? c.campo", ""),
    ("o igual a outro derruba a carga", "d3", UM, "  exception when unique_violation then\n    p_resultado := 'repetido';", "  exception when division_by_zero then\n    p_resultado := 'repetido';"),
    ("a carga cria um repetido sem cidade", "d3", UM, "perform eventos.recusar_repetido(v_novo);", "null;"),
    ("o par antigo trava os outros campos", "d2", UM, "is distinct from (lower(v.nome), v.inicio, v.previsto, lower(v.cidade))", "is distinct from (null::text, null::date, null::text, null::text)"),
    ("a chave é só o link", "d4", LER, "lower(j ->> 'nome'), j ->> 'link', left", "j ->> 'link', left"),
    ("a chave não olha o link", "d4", LER, "lower(j ->> 'nome'), j ->> 'link', left", "lower(j ->> 'nome'), left"),
    ("a chave não olha o ano", "d4", LER, "j ->> 'link', left(v_data, 4)", "j ->> 'link'"),
    ("a chave não olha o ano da previsão", "d4", LER, "coalesce(j ->> 'inicio', j ->> 'previsto')", "j ->> 'inicio'"),
    ("a cidade não separa os eventos", "d4", UM, "       and (e.cidade is null or v_novo.cidade is null or lower(e.cidade) = lower(v_novo.cidade))\n", ""),
    ("a linha que mudou de chave é sempre nova", "d5", ROTA, "    perform eventos.religar(v_lidas);\n", ""),
    ("a linha que mudou de chave perde as marcas", "d5", RELIGA, "set chave = r.chave", "set marcas = '{}', chave = r.chave"),
    ("a data nova não religa", "d5", RELIGA, "or starts_with(n.data, coalesce(c.data, ''))", "or false"),
    ("só o sem data ganha data", "d5", RELIGA, "or starts_with(n.data, coalesce(c.data, ''))", "or c.data is null"),
    ("a data igual depende do ano que a pessoa pôs", "d5", RELIGA, "c.data is not distinct from n.data\n", "false\n"),
    ("o sem data que só mudou de link é outro", "d5", RELIGA, "c.data is not distinct from n.data\n", "c.data = n.data\n"),
    ("a cidade que entrou separa", "d5", RELIGA, "c.cidade is null or ", ""),
    ("a cidade que saiu separa", "d5", RELIGA, "n.cidade is null or ", ""),
    ("a data da linha não acompanha o arquivo", "d5", UM, "set data = p_linha ->> 'data', cidade", "set cidade"),
    ("a cidade da linha não acompanha o arquivo", "d5", UM, ", cidade = p_linha ->> 'cidade'\n", "\n"),
    ("o que veio no arquivo sai como fora dele", "d5", ROTA, " and c.chave = any (v_chaves)", " and false"),
    ("a linha que segue no arquivo perde o evento", "d6", RELIGA, "not exists (select 1 from linhas x where x.chave = c.chave)", "true"),
    ("a edição seguinte toma a anterior", "d6", RELIGA, "\n               and left(n.data, 4) = coalesce(extract(year from e.inicio)::text, left(e.previsto, 4), left(n.data, 4))", ""),
    ("a edição seguinte toma a que a pessoa previu", "d6", RELIGA, "left(e.previsto, 4), ", ""),
    ("com o link novo, outra cidade é o mesmo evento", "d6", RELIGA, "       and (c.cidade is null or n.cidade is null or c.cidade = n.cidade)\n", ""),
    ("a linha sem data ganha da mesma data", "d6", RELIGA, "length(c.data) desc nulls last, ", ""),
    ("o ano ganha do mês", "d6", RELIGA, "length(c.data) desc nulls last", "length(c.data)"),
    ("a mesma cidade não ganha", "d6", RELIGA, "c.cidade is distinct from n.cidade, ", ""),
    ("o mesmo link não ganha", "d6", RELIGA, "c.chave <> n.sem_ano, ", ""),
    ("duas linhas antigas para uma nova derrubam a carga", "d6", RELIGA, " and not exists (select 1 from eventos.cargas x where x.chave = r.chave)", ""),
    ("o excluído sai como fora do arquivo", "d6", ROTA, "e.excluido_em is null and ", ""),
    ("o incluído à mão sai como fora do arquivo", "d6", ROTA, "exists (select 1 from eventos.cargas c where c.evento_id = e.id)\n        and ", ""),
    ("a repetida não volta à fila", "d7", ROTA, "exit when cardinality(v_repetidas) in (0, cardinality(v_fila));", "exit;"),
    ("a repetida não espera as novas", "d7", ROTA, "v_fila := v_repetidas || array(", "v_fila := array("),
    ("as novas vão antes das que já têm evento", "d7", ROTA, "array[true, false]", "array[false, true]"),
    ("a linha recusada tira as chaves do lugar", "e1", ROTA, "v_chaves[i] := v_dados ->> 'chave';", "v_chaves := v_chaves || (v_dados ->> 'chave');"),
    ("a linha recusada não para a carga", "e1", ROTA, " or v_saida -> 'recusado' <> '[]' then", " then"),
    ("duas linhas com a mesma chave passam", "e1", ROTA, "if v_dados ->> 'chave' = any (v_chaves) then", "if false then"),
    ("a recusa conta errado a linha", "e1", ROTA, "'linha', u.linha", "'linha', u.linha - 1"),
    ("a recusa da leitura não diz a regra", "e1", ROTA, ERRO + "      end;", ERRO.replace(REGRA, "v_estado") + "      end;"),
    ("a recusa da gravação não diz a regra", "e1", ROTA, ERRO + "          end;", ERRO.replace(REGRA, "v_estado") + "          end;"),
    ("a recusa da leitura mostra o texto do evento", "e1", ROTA, ERRO + "      end;", ERRO.replace(REGRA, "sqlerrm") + "      end;"),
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
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da saas_eventos_2: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
