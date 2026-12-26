"""Ensaio e mutantes da saas_eventos_1 (P-MOT-28) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/eventos/ensaio.py             # os casos, os simultâneos, as travas e o outro dono
  python -I banco_central/testes/eventos/ensaio.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), sem as
saas_eventos_*, e ensaia a migração em cópias desse banco, 4 ao mesmo tempo. Além do 1_casos.sql, numa sessão:
  - x1: duas marcações ao mesmo tempo com uma vaga só nos 30 acompanhados: uma passa, a outra é recusada;
  - x2: duas correções ao mesmo tempo, em campos diferentes do mesmo evento: ficam as duas;
  - x3: duas inclusões ao mesmo tempo do mesmo evento: entra uma;
  - t1 a t4: as travas da aplicação (já aplicada, sem a saas.e_membro(), sem a clipping.nome_limpo(), sem bypassrls);
  - o1: os casos de uma sessão com a migração aplicada por um dono sem superusuário, como o postgres do Supabase.
Um mutante só conta como morto se o caso dito rodou e falhou: banco que não subiu ou ensaio abortado aparece como vivo.
Sai 0 só com tudo certo.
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

e.NOME = f"saas-eventos-ensaio-{os.getpid()}"
SQL = pathlib.Path(e.achar("saas_eventos_1_base_porta_e_historico")).read_text(encoding="utf-8")
TESTE = (AQUI / "1_casos.sql").read_text(encoding="utf-8")
APOIO = TESTE[:TESTE.index("-- a0:")]
UNICOS = "a0 a1 a2 a3 b1 b2 b3 b4 b5 c1 d1 e1 e2".split()
SIMULTANEOS = "x1 x2 x3".split()
CASOS = [*UNICOS, *SIMULTANEOS, "t1", "t2", "t3", "t4", "o1"]


def arvore():
    """A pasta banco_central em tar, com LF, sem as saas_eventos_* e sem os casos do S01 (só o preparo da cadeia)."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((e.RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(e.RAIZ).as_posix()
            if not f.is_file() or "saas_eventos_" in rel or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes().replace(b"\r\n", b"\n") if f.suffix in (".sql", ".sh") else f.read_bytes()
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def novo(b, *partes, dono="postgres"):
    """Um psql só: banco novo, copiado da cadeia, e o que vier depois, começando como o dono dito."""
    antes = "" if dono == "postgres" else e.TROCAR_DONO
    return e.psql(f"drop database if exists {b} (force);\ncreate database {b} template s01_teste_base;\n\\c {b}\n{antes}\n\\c {b} {dono}\n"
                  + "\n".join(partes), "postgres", "-At")


def apagar(b):
    e.psql(f"drop database if exists {b} (force);", "postgres")


def unicos(sql, b, dono="postgres"):
    s = novo(b, f"begin;\n{sql}\ncommit;\n\\c {b} postgres", TESTE, dono=dono)
    m = re.search(r"ENSAIO eventos_1: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


# A segunda sessão só começa com a primeira segurando a transação, e a primeira só fecha com a segunda presa ou acabada:
# sem isso o caso passaria sem a corrida. Se a outra não chegar em 30 s, dá erro.
def esperar(cond):
    return ("do $w$ begin for i in 1..600 loop perform pg_stat_clear_snapshot(); exit when " + cond + "; perform pg_sleep(0.05); "
            "if i = 600 then raise exception 'a outra sessão não chegou'; end if; end loop; end $w$;\n")


OUTRA = "exists (select 1 from pg_stat_activity a where a.datname = current_database() and a.pid <> pg_backend_pid() and {})"
PRESA = OUTRA.format("a.wait_event_type = 'Lock'")
SEGURANDO = OUTRA.format("a.state <> 'idle' and a.wait_event = 'PgSleep'")


def simultaneos(sql, b, quais=SIMULTANEOS):
    s = novo(b, f"begin;\n{sql}\ncommit;", APOIO, "create table teste.acabou (n int);")
    if s.returncode != 0:
        return {"abortou": s.stderr[-900:]}
    r = {}

    def corrida(preparo, um, dois, conta, espera):
        e.psql(f"truncate teste.acabou; select teste.zera(); {preparo}", b, checar=True)
        chamadas = [f"select 'R ' || teste.faz('{q}@motim.cc', $q${c}$q$);\n" for q, c in (("ana", um), ("bia", dois))]
        sessoes = ("begin;\n" + chamadas[0] + esperar(f"{PRESA} or exists (select 1 from teste.acabou)") + "commit;",
                   esperar(SEGURANDO) + "begin;\n" + chamadas[1] + "insert into teste.acabou values (1);\ncommit;")
        with ThreadPoolExecutor(2) as fila:
            saidas = list(fila.map(lambda q: e.psql(q, b, "-At"), sessoes))
        achado = " ".join(m for x in saidas for m in re.findall(r"R (\S+)", x.stdout)) + " / " + e.psql(conta, b, "-At").stdout.strip()
        return "ok" if achado == espera else f"FALHOU: {achado} {[x.stderr[-200:] for x in saidas]}"

    semear = "insert into eventos.eventos (id, nome, link, acompanhado) overriding system value select x, 'Evento ' || x, 'https://exemplo.com', x <= 29 from generate_series(1, 31) x;"
    if "x1" in quais:
        r["x1"] = corrida(semear, "select eventos.acompanhar_evento(30, true)", "select eventos.acompanhar_evento(31, true)",
                          "select count(*) from eventos.eventos where acompanhado", "30 54000 / 30")
    if "x2" in quais:
        r["x2"] = corrida(semear, """select eventos.corrigir_evento(1, '{"cidade": "Natal"}')""", """select eventos.corrigir_evento(1, '{"uf": "RN"}')""",
                          "select cidade || ' ' || uf from eventos.eventos where id = 1", "1 1 / Natal RN")
    if "x3" in quais:
        inclui = """select 'entrou' from eventos.incluir_evento('{"nome": "Evento Novo", "link": "https://exemplo.com"}')"""
        r["x3"] = corrida("", inclui, inclui, "select count(*) from eventos.eventos", "entrou 23505 / 1")
    apagar(b)
    return r


def travas(sql, b):
    aplicar = f"begin;\n{sql}\ncommit;"
    papel = f"create role {b}_p; grant create on database {b} to {b}_p; set local role {b}_p;\n"
    s = {"t1": (novo(b, aplicar, aplicar), "saas_eventos_1: já aplicada"),
         "t2": (novo(b, "alter function saas.e_membro() rename to e_membro_antes;", aplicar), "aplique antes a saas_geo_4"),
         "t3": (novo(b, "alter function clipping.nome_limpo(text) rename to nome_limpo_antes;", aplicar), "aplique antes a saas_clipping_5"),
         "t4": (novo(b, "begin;\n" + papel + sql + "\ncommit;"), "que tenha bypassrls")}
    apagar(b)
    return {k: "ok" if x.returncode != 0 and m in x.stderr else f"FALHOU: {x.stderr[-300:]}" for k, (x, m) in s.items()}


def outro_dono(sql, b):
    r = unicos(sql, b, e.DONO)
    dono = e.psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace = 'eventos'::regnamespace", b, "-At").stdout.strip()
    apagar(b)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in UNICOS if r.get(k) != "ok"}
    return {"o1": "ok" if not ruins and dono == e.DONO else f"FALHOU: dono {dono} {ruins}"}


def rodar(sql, b, caso):
    """Só o grupo de casos de que o mutante precisa."""
    if caso in SIMULTANEOS:
        return simultaneos(sql, b, [caso])
    if caso[0] == "t":
        return travas(sql, b)
    r = unicos(sql, b)
    apagar(b)
    return r


# (nome, caso que tem de falhar, função em que se troca (None = no arquivo inteiro), trecho, o que entra no lugar)
MEMBRO = "  perform eventos.exigir_membro();\n"
REPETIDO = "perform eventos.recusar_repetido(v);"
SEARCH = " set search_path = pg_catalog, pg_temp"
REVOGA_TABELA = "revoke all on table eventos.eventos, eventos.mudancas from public, anon, authenticated, service_role;"
REVOGA_FUNCAO = "revoke all on function %s from public, anon, authenticated, service_role"
ROTAS = "listar_eventos listar_mudancas incluir_evento corrigir_evento acompanhar_evento excluir_evento restaurar_evento".split()
M = [
    ("a conta logada fica com as tabelas", "a1", None, REVOGA_TABELA, REVOGA_TABELA.replace("authenticated, ", "")),
    ("a service_role fica com as tabelas", "a1", None, REVOGA_TABELA, REVOGA_TABELA.replace(", service_role", "")),
    ("sequências sem revoke", "a1", None, "revoke all on sequence eventos.eventos_id_seq, eventos.mudancas_id_seq from public, anon, authenticated, service_role;", ""),
    ("evento sem RLS", "a1", None, "alter table eventos.eventos enable row level security;", ""),
    ("histórico com RLS sem force", "a1", None, "alter table eventos.mudancas force row level security;", ""),
    ("funções abertas ao anon", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace("anon, ", "")),
    ("funções abertas à service_role", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace(", service_role", "")),
    ("a conta logada executa as peças internas", "a2", None, REVOGA_FUNCAO, REVOGA_FUNCAO.replace("authenticated, ", "")),
    ("função sem search_path", "a2", "eventos.com_dados", SEARCH, ""),
    ("rota sem security definer", "a2", "eventos.listar_mudancas", " security definer", ""),
    ("esquema sem revoke", "a2", None, "revoke all on schema eventos from public, anon, authenticated, service_role;", ""),
    *((f"{r} não confere o acesso", "a3", f"eventos.{r}", MEMBRO, "") for r in ROTAS),
    ("acesso sem resposta passa", "a3", "eventos.exigir_membro", "if not coalesce((select saas.e_membro()), false) then", "if false then"),
    ("perfil sem valor de partida", "b1", "eventos.incluir_evento", "  v.perfil := 'mercado';\n", ""),
    ("a inclusão troca a cidade pelo local", "b2", "eventos.incluir_evento", "v.previsto, v.cidade, v.uf, v.local,", "v.previsto, v.local, v.uf, v.cidade,"),
    ("a correção esquece o prazo", "b2", "eventos.corrigir_evento", "v.porta_link, v.prazo, v.porta_conferida_em)", "v.porta_link, prazo, v.porta_conferida_em)"),
    ("o texto entra sem limpar", "b2", "eventos.com_dados", "clipping.nome_limpo(d.value #>> '{}')", "d.value #>> '{}'"),
    ("texto vazio não vira nulo", "b3", "eventos.com_dados", "to_jsonb(nullif(clipping.nome_limpo(d.value #>> '{}'), ''))", "to_jsonb(clipping.nome_limpo(d.value #>> '{}'))"),
    ("data em qualquer formato", "b3", "eventos.com_dados", "and d.value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'", "and false"),
    ("campo desconhecido passa calado", "b3", "eventos.com_dados", "'porta_conferida_em'] <> '{}' then", "'porta_conferida_em'] is null then"),
    ("p_dados em lista passa", "b3", "eventos.com_dados", "if jsonb_typeof(p_dados) is distinct from 'object' then", "if false then"),
    ("link de qualquer tipo", "b3", None, "link ~ '^https?://[^[:space:]]+$' and length(link) <= 2000),\n  constraint eventos_data", "length(link) <= 2000),\n  constraint eventos_data"),
    ("link da porta de qualquer tipo", "b3", None, "porta_link ~ '^https?://[^[:space:]]+$' and ", ""),
    ("prazo sem porta", "b3", None, " and prazo is null)", ")"),
    ("situação sem porta: chamada fechada que ninguém achou", "b3", None, "(porta_situacao is null and porta_link", "(porta_link"),
    ("fim sem início", "b3", None, "  constraint eventos_fim check (fim is null or inicio is not null),\n", ""),
    ("fim antes do início", "b3", None, "fim between inicio and '2039-12-31'", "fim <= '2039-12-31'"),
    ("outro segmento fora da lista", "b3", None, "check (outros_segmentos <@ array[", "check (true or outros_segmentos <@ array["),
    ("a inclusão não procura o repetido", "b4", "eventos.incluir_evento", REPETIDO, ""),
    ("a correção não procura o repetido", "b4", "eventos.corrigir_evento", REPETIDO, ""),
    ("a restauração não procura o repetido", "e2", "eventos.restaurar_evento", REPETIDO, ""),
    ("o par antigo trava qualquer correção", "b4", "eventos.corrigir_evento", "(lower(v_antes.nome), v_antes.inicio, v_antes.previsto, lower(v_antes.cidade))", "(null::text, null::date, null::text, null::text)"),
    ("o evento é repetido dele mesmo", "b4", "eventos.recusar_repetido", "e.id is distinct from p_evento.id and ", ""),
    ("repetido só com a mesma caixa", "b4", "eventos.recusar_repetido", "lower(e.nome) = lower(p_evento.nome)", "e.nome = p_evento.nome"),
    ("cidade não informada deixa repetir", "b4", "eventos.recusar_repetido", "e.cidade is null or p_evento.cidade is null or ", ""),
    ("a cidade não separa os eventos", "b4", "eventos.recusar_repetido", "     and (e.cidade is null or p_evento.cidade is null or lower(e.cidade) = lower(p_evento.cidade))\n", ""),
    ("a data não separa as edições", "b4", "eventos.recusar_repetido", "     and e.inicio is not distinct from p_evento.inicio and", "     and"),
    ("o índice do repetido some", "b5", None, "create unique index eventos_sem_repetir", "create index eventos_sem_repetir"),
    ("o índice deixa repetir o nome em outra caixa", "b5", None, "eventos.eventos (lower(nome), inicio", "eventos.eventos (nome, inicio"),
    ("o índice deixa repetir a cidade em outra caixa", "b5", None, "previsto, lower(cidade)) nulls", "previsto, cidade) nulls"),
    ("cidade sem limpar por fora das rotas", "b5", None, "cidade = clipping.nome_limpo(cidade) and ", ""),
    ("dia e previsão juntos", "b5", None, "check (inicio is null or previsto is null)", "check (true)"),
    ("excluído segue acompanhado por fora das rotas", "b5", None, " and not (acompanhado and excluido_em is not null)", ""),
    ("nome sem limpar por fora das rotas", "b5", None, "check (nome = clipping.nome_limpo(nome) and ", "check ("),
    ("nome sem limite de tamanho", "b5", None, " and length(nome) between 1 and 300)", ")"),
    ("excluído sem motivo por fora das rotas", "b5", None, "(excluido_em is null) = (motivo_exclusao is null) and ", ""),
    ("porta procurada e não achada é recusada", "b3", None, "check (porta_conferida_em between", "check ((porta is not null or porta_conferida_em is null) and porta_conferida_em between"),
    ("lista em campo de texto", "b3", "eventos.com_dados", "  if exists (select 1 from jsonb_each(p_dados) d\n", "  if false and exists (select 1 from jsonb_each(p_dados) d\n"),
    ("fim em outro formato", "b3", "eventos.com_dados", "d.key in ('inicio', 'fim', 'prazo',", "d.key in ('inicio', 'prazo',"),
    ("ano trocado no prazo", "b3", None, "check (prazo between '2020-01-01' and '2039-12-31')", "check (true)"),
    ("ano trocado na conferência", "b3", None, "check (porta_conferida_em between '2020-01-01' and '2039-12-31')", "check (true)"),
    ("falta uma UF", "b3", None, "'SC', ", ""),
    ("a previsão sobrevive ao dia publicado", "c1", "eventos.com_dados", """'{"previsto": null}' || v_limpos""", "v_limpos"),
    ("a previsão mandada com o dia some calada", "c1", "eventos.com_dados", """'{"previsto": null}' || v_limpos""", """v_limpos || '{"previsto": null}'"""),
    ("a previsão sobre o dia some calada", "c1", "eventos.com_dados", "  return v;", "  if v.inicio is not null then v.previsto := null; end if;\n  return v;"),
    ("tirar o início deixa o fim", "c1", "eventos.com_dados", """'{"fim": null}' || v_limpos""", "v_limpos"),
    ("tirar a porta deixa o prazo", "c1", "eventos.com_dados", """, "prazo": null}' || v_limpos""", """}' || v_limpos"""),
    ("o prazo mandado sem porta some calado", "c1", "eventos.com_dados", """'{"porta_situacao": null, "porta_link": null, "prazo": null}' || v_limpos""", """v_limpos || '{"porta_situacao": null, "porta_link": null, "prazo": null}'"""),
    ("corrige o excluído", "c1", "eventos.corrigir_evento", " and e.excluido_em is null for update", " for update"),
    ("restaura quem está em uso", "e2", "eventos.restaurar_evento", " and e.excluido_em is not null for update", " for update"),
    ("null em outros segmentos dá erro", "c1", "eventos.com_dados", "  v.outros_segmentos := coalesce(v.outros_segmentos, '{}');\n", ""),
    ("a história grava mesmo sem mudança", "d1", "eventos.registrar_mudanca", "    if v_campos = '{}' then", "    if false then"),
    ("a história grava o que não mudou", "d1", "eventos.registrar_mudanca", "     where n.value is distinct from a.value;", "    ;"),
    ("a história não diz quem", "d1", "eventos.registrar_mudanca", "(select lower(u.email) from auth.users u where u.id = auth.uid())", "null"),
    ("a mudança não fica na história", "d1", None, "after insert or update on eventos.eventos", "after insert on eventos.eventos"),
    ("a história mistura os eventos", "d1", "eventos.listar_mudancas", " where m.evento_id = p_evento", ""),
    ("31 acompanhados", "e1", "eventos.acompanhar_evento", ">= 30 then", ">= 31 then"),
    ("marcar de novo conta duas vezes", "e1", "eventos.acompanhar_evento", " and e.id <> p_id", ""),
    ("acompanha o excluído", "e1", "eventos.acompanhar_evento", " where id = p_id and excluido_em is null;", " where id = p_id;"),
    ("excluir não tira do acompanhamento", "e2", "eventos.excluir_evento", ", acompanhado = false", ""),
    ("exclui sem motivo", "e2", None, "  constraint eventos_motivo check (length(motivo_exclusao) between 3 and 300)", "  constraint eventos_motivo check (true)"),
    ("exclui duas vezes", "e2", "eventos.excluir_evento", " and excluido_em is null;", ";"),
    ("a lista mostra o excluído", "e2", "eventos.listar_eventos", " where (e.excluido_em is not null) = coalesce(p_excluidos, false)", ""),
    ("a lista com nulo vem vazia", "e2", "eventos.listar_eventos", "coalesce(p_excluidos, false)", "p_excluidos"),
    ("o excluído conta como repetido", "e2", "eventos.recusar_repetido", "where e.excluido_em is null and ", "where "),
    ("a lista sem ordem", "e2", "eventos.listar_eventos", " order by e.id;", ";"),
    ("a contagem não espera a outra marcação", "x1", "eventos.acompanhar_evento", "    perform pg_advisory_xact_lock(hashtextextended('eventos.acompanhar_evento', 0));\n", ""),
    ("a correção não trava a linha", "x2", "eventos.corrigir_evento", " and e.excluido_em is null for update;", " and e.excluido_em is null;"),
    ("dois sem data entram juntos", "x3", None, " nulls not distinct", ""),
    ("aplica de novo sem a trava", "t1", None, "  if to_regnamespace('eventos') is not null then", "  if false then"),
    ("aplica sem a e_membro", "t2", None, "if to_regprocedure('saas.e_membro()') is null then", "if false then"),
    ("aplica sem a nome_limpo", "t3", None, "if to_regprocedure('clipping.nome_limpo(text)') is null then", "if false then"),
    ("aplica sem bypassrls", "t4", None, "if not (select r.rolbypassrls or r.rolsuper from", "if false and not (select r.rolbypassrls or r.rolsuper from"),
]


def mutar(nome, funcao, de, para):
    a, b = 0, len(SQL)
    if funcao:
        a = SQL.index(f"create function {funcao}(")
        b = SQL.index("\nend $$;\n", a)
    if SQL[a:b].count(de) != 1:
        sys.exit(f"mutante {nome}: o trecho aparece {SQL[a:b].count(de)} vezes")
    return SQL[:a] + SQL[a:b].replace(de, para) + SQL[b:]


def main():
    trocas = [(n, k, mutar(n, f, de, para)) for n, k, f, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = arvore
    try:
        e.subir()
        with ThreadPoolExecutor(4) as fila:
            grupos = [fila.submit(f, SQL, b) for f, b in ((unicos, "orig_u"), (simultaneos, "orig_x"), (travas, "orig_t"), (outro_dono, "orig_o"))]
            r = {k: v for g in grupos for k, v in g.result().items()}
        for k in [*CASOS, *(k for k in r if k not in CASOS)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_eventos_1: {certos} de {len(CASOS)} casos ok")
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
            print(f"mutantes da saas_eventos_1: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
