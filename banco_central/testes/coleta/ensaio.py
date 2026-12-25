"""Ensaio e mutantes da saas_coleta_1 (MOT-533) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/coleta/ensaio.py             # os casos, os simultâneos, as travas e o outro dono
  python -I banco_central/testes/coleta/ensaio.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), sem as
saas_coleta_*, e ensaia a saas_coleta_1 em cópias desse banco, 4 ao mesmo tempo no mesmo container. Cada migração entra numa
transação só, como o conector aplica. Além do 2_casos.sql, numa sessão:
  - x4: duas aprovações ao mesmo tempo que só cabem uma no mês: uma passa, a outra é recusada e fica registrada;
  - x9: planejar, aprovar e iniciar recusam isolamento acima de read committed (25001);
  - x15: parar não espera a fila do dinheiro;
  - x16: planejar, aprovar e iniciar esperam o cancelamento em andamento, e recusam o estudo que ele encerrou;
  - x17: dois inícios ao mesmo tempo que só cabem um no mês: um roda, o outro é recusado e fica registrado;
  - t1, t2 e t3: as travas da aplicação (já aplicada, sem a saas.e_membro(), sem bypassrls);
  - d1: os casos de uma sessão com a migração aplicada por um dono sem superusuário, como o postgres do Supabase.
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

e.NOME = f"saas-coleta-ensaio-{os.getpid()}"
SQL = pathlib.Path(os.environ.get("MIGRACAO") or e.achar("saas_coleta_1_estudo_e_gasto")).read_text(encoding="utf-8")
APOIO, TESTE = ((AQUI / n).read_text(encoding="utf-8") for n in ("1_apoio.sql", "2_casos.sql"))
UNICOS = "a0 a1 a2 a3 a4 a5 b1 b3 b4 b7 c1 c2 c5 e6 g1 h1 h2 h5 h6 i1 i4 i9 j1 k1 k2 k3".split()
SIMULTANEOS = "x4 x9 x15 x16 x17".split()
CASOS = [*UNICOS, *SIMULTANEOS, "t1", "t2", "t3", "d1"]
APROVADOR, SOLICITANTE = ("00000000-0000-4000-8000-00000000000" + n for n in "12")


def arvore():
    """A pasta banco_central em tar, com LF, sem as saas_coleta_* e sem os casos do S01 (só o preparo da cadeia)."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((e.RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(e.RAIZ).as_posix()
            if not f.is_file() or "saas_coleta_" in rel or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes().replace(b"\r\n", b"\n") if f.suffix in (".sql", ".sh") else f.read_bytes()
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def novo(b, *partes, dono="postgres"):
    """Um psql só: banco novo, copiado da cadeia, a migração numa transação (como o dono dito) e o que vier depois."""
    antes = "" if dono == "postgres" else e.TROCAR_DONO
    return e.psql(f"drop database if exists {b} (force);\ncreate database {b} template s01_teste_base;\n\\c {b}\n{antes}\n\\c {b} {dono}\n"
                  + "\n".join(partes), "postgres", "-At")


def apagar(b):
    e.psql(f"drop database if exists {b} (force);", "postgres")


def unicos(sql, b, dono="postgres"):
    s = novo(b, f"begin;\n{sql}\ncommit;\n\\c {b} postgres", APOIO, TESTE, dono=dono)
    m = re.search(r"ENSAIO coleta_1: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


def esperar(cond):
    """Espera até 30 s pela outra sessão deste banco; se ela não chegar, erro: seguir deixaria o caso passar sem a corrida."""
    return ("do $w$ begin for i in 1..600 loop perform pg_stat_clear_snapshot(); exit when " + cond + "; perform pg_sleep(0.05); "
            "if i = 600 then raise exception 'a outra sessão não chegou'; end if; end loop; end $w$;\n")


OUTRA = "exists (select 1 from pg_stat_activity a where a.datname = current_database() and a.pid <> pg_backend_pid() and {})"
PRESA = OUTRA.format("a.wait_event_type = 'Lock'")
SEGURANDO = OUTRA.format("a.state <> 'idle' and a.wait_event = 'PgSleep'")
ACABOU = "exists (select 1 from teste.acabou)"


def como(uid):
    return f"set local request.jwt.claims = '{{\"sub\": \"{uid}\"}}';\nset local role authenticated;\n"


def juntas(b, *sessoes):
    with ThreadPoolExecutor(2) as fila:
        return list(fila.map(lambda q: e.psql(q, b, "-At", "-v", "VERBOSITY=verbose"), sessoes))


def simultaneos(sql, b, quais=SIMULTANEOS):
    s = novo(b, f"begin;\n{sql}\ncommit;", APOIO, "select teste.zera();")
    if s.returncode != 0:
        return {"abortou": s.stderr[-900:]}
    r = {}

    def uma(q):
        return e.psql(q, b, "-At").stdout.strip()

    if "x4" in quais:
        uma("select teste.zera(); update coleta.config set limite_mensal_usd = 1.00; select teste.estudo(1, 1, null, 'estimado'), teste.estudo(1, 1, null, 'estimado');")
        ids = uma("select string_agg(id || ',' || estimativa_id, ' ' order by id) from coleta.estudos").split()
        um, dois = ("begin;\n" + como(APROVADOR) + f"select 'A ' || (coleta.aprovar({i}, 0.60) ->> 'ok');\nreset role;\n" for i in ids)
        s = juntas(b, um + esperar(f"{PRESA} or {ACABOU}") + "commit;",
                   esperar(SEGURANDO) + dois + "insert into teste.acabou values (1);\ncommit;")
        ok = [re.findall(r"A (\w+)", x.stdout) for x in s]
        n = uma("select (select count(*) from coleta.aprovacoes) || ' ' || (select count(*) from coleta.eventos where tipo = 'recusado' and detalhe ->> 'motivo' = 'limite_mensal')")
        r["x4"] = "ok" if ok == [["true"], ["false"]] and n == "1 1" else f"FALHOU: respostas {ok}, aprovações e recusas gravadas {n} {[x.stderr[-200:] for x in s]}"
    if "x9" in quais:
        uma("select teste.zera(); select teste.estudo(1, 1, null, 'estimado');")
        i, est = uma("select id || ',' || estimativa_id from coleta.estudos").split(",")
        chamadas = {"planejar": como(SOLICITANTE) + f"select coleta.planejar({i});", "aprovar": como(APROVADOR) + f"select coleta.aprovar({i}, {est}, 0.20);",
                    "iniciar": como(SOLICITANTE) + f"select coleta.iniciar({i});"}
        passou = [f"{k} em {nivel}" for k, c in chamadas.items() for nivel in ("repeatable read", "serializable")
                  if "25001" not in e.psql(f"begin isolation level {nivel};\n{c}\ncommit;", b, "-At", "-v", "VERBOSITY=verbose").stderr]
        n = uma("select (select count(*) from coleta.aprovacoes) || ' ' || (select count(*) from coleta.estimativas) || ' ' || (select count(*) from coleta.eventos)")
        r["x9"] = "ok" if not passou and n == "0 1 2" else f"FALHOU: aceitou {passou}; aprovações, estimativas e eventos {n}"
    if "x15" in quais:
        uma("select teste.zera(); truncate teste.acabou; select teste.estudo(1, 1);")
        i = uma("select id from coleta.estudos")
        s = juntas(b, "begin;\nselect 1 from coleta.config for update;\n" + esperar(ACABOU) + "commit;",
                   esperar(SEGURANDO) + "\\set ON_ERROR_STOP 0\nset lock_timeout = '2s';\nbegin;\n" + como(SOLICITANTE)
                   + f"select coleta.parar({i});\ncommit;\ninsert into teste.acabou values (1);")
        n = uma("select situacao from coleta.estudos")
        r["x15"] = "ok" if [x.returncode for x in s] == [0, 0] and n == "parado" else f"FALHOU: {n} {[x.stderr[-200:] for x in s]}"
    if "x16" in quais:
        r["x16"] = ""
        for k, ate, quem in (("planejar({i})", "estimado", SOLICITANTE), ("aprovar({i}, {est}, 0.20)", "estimado", APROVADOR), ("iniciar({i})", "aprovado", SOLICITANTE)):
            uma(f"select teste.zera(); truncate teste.acabou; select teste.estudo(1, 1, null, '{ate}');")
            i, est = uma("select id || ',' || estimativa_id from coleta.estudos").split(",")
            s = juntas(b, "begin;\n" + como(SOLICITANTE) + f"select coleta.cancelar({i});\nreset role;\n" + esperar(f"{PRESA} or {ACABOU}") + "commit;",
                       esperar(SEGURANDO) + "\\set ON_ERROR_STOP 0\nbegin;\n" + como(quem) + f"select coleta.{k.format(i=i, est=est)};\ncommit;\ninsert into teste.acabou values (1);")
            n = uma("select situacao from coleta.estudos")
            if s[0].returncode != 0 or "55000" not in s[1].stderr or n != "cancelado":
                r["x16"] += f"{k}: {n} {[x.stderr[-200:] for x in s]}; "
        r["x16"] = "FALHOU: " + r["x16"] if r["x16"] else "ok"
    if "x17" in quais:
        uma("select teste.zera(); truncate teste.acabou; update coleta.config set limite_mensal_usd = 1.00;")
        for _ in range(2):  # aprovado e parado: o teto de 0,80 só volta a contar quando o estudo inicia
            uma("select teste.estudo(1, 1, null, 'aprovado');")
            uma("begin;\n" + como(SOLICITANTE) + "select coleta.parar(x.id) from coleta.listar_estudos() x where x.situacao = 'aprovado';\ncommit;")
        ids = uma("select string_agg(id::text, ' ' order by id) from coleta.estudos where situacao = 'parado'").split()
        um, dois = ("begin;\n" + como(SOLICITANTE) + f"select 'A ' || (coleta.iniciar({i}) ->> 'ok');\nreset role;\n" for i in ids)
        s = juntas(b, um + esperar(f"{PRESA} or {ACABOU}") + "commit;",
                   esperar(SEGURANDO) + dois + "insert into teste.acabou values (1);\ncommit;")
        ok = [re.findall(r"A (\w+)", x.stdout) for x in s]
        n = uma("select (select count(*) from coleta.estudos where situacao = 'rodando') || ' ' || (select count(*) from coleta.eventos where tipo = 'recusado' and detalhe ->> 'motivo' = 'limite_mensal')")
        r["x17"] = "ok" if ok == [["true"], ["false"]] and n == "1 1" else f"FALHOU: respostas {ok}, rodando e recusas gravadas {n} {[x.stderr[-200:] for x in s]}"
    apagar(b)
    return r


def travas(sql, b):
    aplicar = f"begin;\n{sql}\ncommit;"
    papel = f"create role {b}_p; grant create on database {b} to {b}_p; set local role {b}_p;\n"
    s = {"t1": (novo(b, aplicar, aplicar), "saas_coleta_1: já aplicada"),
         "t2": (novo(b, "alter function saas.e_membro() rename to e_membro_antes;", aplicar), "aplique antes a saas_geo_4"),
         "t3": (novo(b, "begin;\n" + papel + sql + "\ncommit;"), "que tenha bypassrls")}
    apagar(b)
    return {k: "ok" if x.returncode != 0 and m in x.stderr else f"FALHOU: {x.stderr[-300:]}" for k, (x, m) in s.items()}


def outro_dono(sql, b):
    r = unicos(sql, b, e.DONO)
    dono = e.psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)",
                  b, "-At").stdout.strip()
    apagar(b)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in UNICOS if r.get(k) != "ok"}
    return {"d1": "ok" if not ruins and dono == e.DONO else f"FALHOU: dono {dono} {ruins}"}


def rodar(sql, b, caso=None):
    """Os casos de que o mutante precisa (ou todos, sem caso): cada grupo no seu banco."""
    if caso in SIMULTANEOS:
        return simultaneos(sql, b, [caso])
    if caso and caso[0] == "t":
        return travas(sql, b)
    r = unicos(sql, b)
    apagar(b)
    return r


# (nome, caso que tem de falhar, função em que se troca (None = no arquivo inteiro), trecho, o que entra no lugar)
EXIGE = "  perform coleta_interno.exigir({});\n"
EXISTE = "  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;\n"
ISOLA = "  perform coleta_interno.exigir_isolamento();\n"
MES = "coalesce((select sum(g.usd) from coleta.gastos_fixos g where g.mes = p_mes), 0)"
VIGENTE = "if p_estimativa is null or e.estimativa_id is distinct from p_estimativa then"
TETO = "if p_teto_usd is null or not (p_teto_usd > 0 and p_teto_usd <= s.custo_maximo_usd) then"
RECUSA = ("    perform coleta_interno.registrar(e.id, 'recusado', jsonb_build_object('motivo', 'limite_mensal', 'limite_usd', cfg.limite_mensal_usd,\n"
          "      'gasto_do_mes_usd', v_gasto, 'comprometido_usd', v_comp, 'teto_pedido_usd', p_teto_usd));\n")
TRAVA_ESTUDO = "  select * into e from coleta.estudos where id = p_estudo for update;\n"
TRAVA_CONFIG = "from coleta.config for update;"
DONO_DO_PEDIDO = "if e.pedido_por is distinct from auth.uid() and coleta.nivel_de_acesso() < 3 then"
M = [
    ("config nasce com fornecedor", "a0", None, "insert into coleta.config default values;", "insert into coleta.config (fornecedor_de_busca) values ('alfa');"),
    ("a conta logada fica com as tabelas", "a1", None, "revoke all on table coleta.%I from public, anon, authenticated, service_role", "revoke all on table coleta.%I from public, anon, service_role"),
    ("a service_role fica com as tabelas", "a1", None, "revoke all on table coleta.%I from public, anon, authenticated, service_role", "revoke all on table coleta.%I from public, anon, authenticated"),
    ("sem ligar a RLS", "a1", None, "    execute format('alter table coleta.%I enable row level security', t);\n", ""),
    ("RLS sem force", "a1", None, "    execute format('alter table coleta.%I force row level security', t);\n", ""),
    ("sequências sem revoke", "a1", None, "    execute format('revoke all on sequence coleta.%I from public, anon, authenticated, service_role', t);\n", ""),
    ("uma view aberta à conta logada", "a1", None, "-- 8. As leituras da conta logada", "create view coleta.v as select * from coleta.estudos;\ngrant select on coleta.v to authenticated;\n-- 8. As leituras da conta logada"),
    ("funções abertas ao anon", "a2", None, "revoke all on function %s from public, anon, authenticated, service_role", "revoke all on function %s from public, authenticated, service_role"),
    ("a conta logada executa as peças internas", "a2", None, "revoke all on function %s from public, anon, authenticated, service_role", "revoke all on function %s from public, anon, service_role"),
    ("leitura sem security definer", "a2", "coleta.listar_estudos", "security definer ", ""),
    ("função sem search_path", "a2", "coleta_interno.registrar", " set search_path = pg_catalog, pg_temp", ""),
    ("a conta logada entra no esquema interno", "a3", None, "grant usage on schema coleta to authenticated;", "grant usage on schema coleta, coleta_interno to authenticated;"),
    ("esquemas sem revoke", "a3", None, "revoke all on schema coleta, coleta_interno from public, anon, authenticated, service_role;", ""),
    ("linha inativa em acessos vale", "a4", "coleta.nivel_de_acesso", " and a.ativo", ""),
    ("não exige ser membro do SaaS", "a4", "coleta.nivel_de_acesso", " and coalesce((select saas.e_membro()), false)", ""),
    ("solicitante aprova gasto", "a4", "coleta.aprovar", EXIGE.format(3), EXIGE.format(2)),
    ("leitor pede", "a4", "coleta.pedir_estudo", EXIGE.format(2), EXIGE.format(1)),
    ("leitor planeja", "a4", "coleta.planejar", EXIGE.format(2), EXIGE.format(1)),
    ("leitor inicia", "a4", "coleta.iniciar", EXIGE.format(2), EXIGE.format(1)),
    ("leitor para", "a4", "coleta.parar", EXIGE.format(2), EXIGE.format(1)),
    ("o gasto não confere o acesso", "a4", "coleta.gasto_do_mes", EXIGE.format(1), ""),
    ("a lista de estudos não confere o acesso", "a4", "coleta.listar_estudos", EXIGE.format(1), ""),
    ("a história não confere o acesso", "a4", "coleta.listar_eventos", EXIGE.format(1), ""),
    ("estudo com custo inicia sem aprovação", "b1", "coleta.iniciar", "elsif s.custo_maximo_usd > 0 then", "elsif false then"),
    ("a recusa do início não fica registrada", "b1", "coleta.iniciar", "    perform coleta_interno.registrar(e.id, 'recusado', jsonb_build_object('motivo', v_motivo) || v_detalhe);\n", ""),
    ("retoma com a aprovação antiga", "b3", "coleta.iniciar", "where x.estimativa_id = e.estimativa_id;", "where x.estudo_id = e.id order by x.id desc limit 1;"),
    ("planejar não troca a estimativa vigente", "b3", "coleta.planejar", "set estimativa_id = v_est,", "set estimativa_id = coalesce(estimativa_id, v_est),"),
    ("aprova estimativa que não é a vigente", "b4", "coleta.aprovar", VIGENTE, "if p_estimativa is null then"),
    ("aprova teto acima do custo máximo", "b4", "coleta.aprovar", TETO, "if p_teto_usd is null or not (p_teto_usd > 0) then"),
    ("aprova teto zero", "b4", "coleta.aprovar", TETO, TETO.replace("> 0", ">= 0")),
    ("aprova duas vezes", "b4", "coleta.aprovar", "if exists (select 1 from coleta.aprovacoes a where a.estimativa_id = p_estimativa) then", "if false then"),
    ("a aprovação pode ser alterada", "b7", None, "create trigger aprovacoes_so_cresce before update or delete on coleta.aprovacoes for each row execute function coleta_interno.so_cresce();\n", ""),
    ("a estimativa pode ser apagada", "b7", None, "before update or delete on coleta.estimativas", "before update on coleta.estimativas"),
    ("o evento pode ser apagado", "b7", None, "before update or delete on coleta.eventos", "before update on coleta.eventos"),
    ("a tabela de eventos pode ser esvaziada", "b7", None, "create trigger eventos_sem_truncate before truncate on coleta.eventos for each statement execute function coleta_interno.so_cresce();\n", ""),
    ("a tabela de estimativas pode ser esvaziada", "b7", None, "create trigger estimativas_sem_truncate before truncate on coleta.estimativas for each statement execute function coleta_interno.so_cresce();\n", ""),
    ("a tabela de aprovações pode ser esvaziada", "b7", None, "create trigger aprovacoes_sem_truncate before truncate on coleta.aprovacoes for each statement execute function coleta_interno.so_cresce();\n", ""),
    ("a aprovação ignora os outros estudos", "c1", "coleta.aprovar", "if v_gasto + v_comp + p_teto_usd > cfg", "if v_gasto + p_teto_usd > cfg"),
    ("a aprovação ignora o gasto do mês", "c1", "coleta.aprovar", "if v_gasto + v_comp + p_teto_usd > cfg", "if v_comp + p_teto_usd > cfg"),
    ("a aprovação ignora o próprio teto", "c1", "coleta.aprovar", "if v_gasto + v_comp + p_teto_usd > cfg", "if v_gasto + v_comp > cfg"),
    ("o que cabe justo é recusado", "c1", "coleta.aprovar", "+ p_teto_usd > cfg", "+ p_teto_usd >= cfg"),
    ("os custos fixos não contam", "c1", "coleta_interno.gasto_do_mes", MES, "0::numeric"),
    ("a recusa da aprovação não fica registrada", "c1", "coleta.aprovar", RECUSA, ""),
    ("a retomada não confere o mês", "c2", "coleta.iniciar", "if v_gasto + v_comp + v_resta > cfg.limite_mensal_usd then", "if false then"),
    ("a retomada ignora os outros estudos", "c2", "coleta.iniciar", "if v_gasto + v_comp + v_resta > cfg", "if v_gasto + v_resta > cfg"),
    ("a retomada ignora o gasto do mês", "c2", "coleta.iniciar", "if v_gasto + v_comp + v_resta > cfg", "if v_comp + v_resta > cfg"),
    ("o próprio teto conta duas vezes", "c2", "coleta_interno.comprometido", " and e.id is distinct from p_exceto", ""),
    ("o parado segura o mês", "c2", "coleta_interno.comprometido", "in ('aprovado', 'rodando')", "in ('aprovado', 'rodando', 'parado')"),
    ("o cancelado segura o mês", "c2", "coleta_interno.comprometido", "in ('aprovado', 'rodando')", "in ('aprovado', 'rodando', 'cancelado')"),
    ("o estudo rodando não conta como comprometido", "c2", "coleta_interno.comprometido", "in ('aprovado', 'rodando')", "in ('aprovado')"),
    ("o mês vira em UTC", "c5", "coleta_interno.mes_de", "America/Sao_Paulo", "UTC"),
    ("o custo fixo de todo mês conta", "c5", "coleta_interno.gasto_do_mes", " where g.mes = p_mes", ""),
    ("parado sem motivo", "e6", None, "  constraint estudos_parada check ((situacao = 'parado') = (parada_motivo is not null)),\n", ""),
    ("fornecedor fixo no código", "g1", "coleta.pedir_estudo", "select c.fornecedor_de_busca into", "select 'alfa' into"),
    ("pede sem fornecedor", "g1", "coleta.pedir_estudo", "if v_fornecedor is null then", "if false then"),
    ("cancelar deixa as tarefas abertas", "h1", "coleta.cancelar", "where estudo_id = p_estudo and situacao <> 'encerrada'", "where false"),
    ("cancela duas vezes", "h1", "coleta.cancelar", "if not found or e.situacao in ('concluido', 'cancelado') then", "if not found then"),
    ("planeja estudo rodando", "h1", "coleta.planejar", "('rascunho', 'estimado', 'parado')", "('rascunho', 'estimado', 'parado', 'rodando')"),
    ("planeja estudo aprovado", "h1", "coleta.planejar", "('rascunho', 'estimado', 'parado')", "('rascunho', 'estimado', 'parado', 'aprovado')"),
    ("aprova estudo cancelado", "h1", "coleta.aprovar", "not in ('estimado', 'parado')", "not in ('estimado', 'parado', 'cancelado')"),
    ("parar mexe em rascunho", "h1", "coleta.parar", " and situacao in ('aprovado', 'rodando')", ""),
    ("mais de 12 meses", "h2", None, "janela_fim - janela_inicio <= 365)", "janela_fim - janela_inicio <= 3650)"),
    ("marca repetida", "h2", None, "create unique index estudo_marcas_nome_unico on coleta.estudo_marcas (estudo_id, lower(nome));\n", ""),
    ("12 marcas", "h2", "coleta.pedir_estudo", "not between 1 and 11 then", "not between 1 and 12 then"),
    ("201 consultas", "h2", "coleta.pedir_estudo", "> 200 then", "> 201 then"),
    ("a lista de homônimos se perde", "h2", "coleta.pedir_estudo", "coalesce(array(select jsonb_array_elements_text(q -> 'excluir')), '{}')", "'{}'"),
    ("janelas que se sobrepõem um dia", "h5", "coleta.planejar", "(g + interval '1 month' - interval '1 day')::date", "(g + interval '1 month')::date"),
    ("a última janela passa do fim", "h5", "coleta.planejar", "least((g + interval '1 month' - interval '1 day')::date, e.janela_fim)", "(g + interval '1 month' - interval '1 day')::date"),
    ("o custo máximo esquece a página vazia", "h5", "coleta.planejar", "coalesce(sum((t.paginas_max - t.pagina + 1) * (1 + cfg.vazias_max) * o.reserva_usd), 0)", "coalesce(sum((t.paginas_max - t.pagina + 1) * o.reserva_usd), 0)"),
    ("a conta não desconta a página já lida", "h5", "coleta.planejar", "coalesce(sum((t.paginas_max - t.pagina + 1) * (1 + cfg.vazias_max)) filter", "coalesce(sum(t.paginas_max * (1 + cfg.vazias_max)) filter"),
    ("solicitante cancela o estudo de outro", "h6", "coleta.cancelar", DONO_DO_PEDIDO, "if false then"),
    ("só quem pediu cancela", "h6", "coleta.cancelar", DONO_DO_PEDIDO, "if e.pedido_por is distinct from auth.uid() then"),
    ("só o aprovador cancela", "h6", "coleta.cancelar", DONO_DO_PEDIDO, "if coleta.nivel_de_acesso() < 3 then"),
    ("quem virou leitor cancela", "h6", "coleta.cancelar", EXIGE.format(2), EXIGE.format(1)),
    ("parar também é só de quem pediu", "h6", "coleta.parar", "perform 1 from coleta.estudos where id = p_estudo for update;", "perform 1 from coleta.estudos where id = p_estudo and pedido_por = auth.uid() for update;"),
    ("estudo sem consulta vira plano", "i1", "coleta.planejar", "if not exists (select 1 from coleta.tarefas t where t.estudo_id = e.id) then", "if false then"),
    ("custo acima da reserva retoma sem OK novo", "i4", "coleta.iniciar", "if e.exige_ok_novo then", "if false then"),
    ("o OK novo não destrava", "i4", "coleta.aprovar", ", exige_ok_novo = false", ""),
    ("custo zero inicia com o mês estourado", "i4", "coleta.iniciar", "elsif v_gasto > cfg.limite_mensal_usd then", "elsif false then"),
    ("termo com outra caixa é outra busca", "i9", None, "(estudo_id, marca_ordem, lower(termo), busca)", "(estudo_id, marca_ordem, termo, busca)"),
    ("parar estudo que não existe passa", "i9", "coleta.parar", EXISTE, ""),
    ("o leitor não vê os estudos dos outros", "j1", "coleta.listar_estudos", "from coleta.estudos e order", "from coleta.estudos e where e.pedido_por = auth.uid() order"),
    ("a história mistura os estudos", "j1", "coleta.listar_eventos", " where v.estudo_id = p_estudo", ""),
    ("o comprometido some da leitura", "j1", "coleta.gasto_do_mes", "coleta_interno.comprometido(null)", "0"),
    ("iniciar não olha o preço de novo", "k1", "coleta.iniciar", "elsif exists (select 1 from coleta.tarefas t", "elsif false and exists (select 1 from coleta.tarefas t"),
    ("só o estudo com custo olha o preço", "k1", "coleta.iniciar", "elsif exists (select 1 from coleta.tarefas t", "elsif s.custo_maximo_usd > 0 and exists (select 1 from coleta.tarefas t"),
    ("só o estudo de custo zero olha o preço", "k1", "coleta.iniciar", "elsif exists (select 1 from coleta.tarefas t", "elsif s.custo_maximo_usd = 0 and exists (select 1 from coleta.tarefas t"),
    ("preço que cai também recusa", "k1", "coleta.iniciar", "and o.reserva_usd > coalesce(", "and o.reserva_usd <> coalesce("),
    ("o preço da tarefa encerrada conta", "k1", "coleta.iniciar", " and t.situacao <> 'encerrada'", ""),
    ("o preço de outro fornecedor conta", "k1", "coleta.iniciar", "on o.fornecedor = t.fornecedor and o.operacao = t.operacao", "on o.operacao = t.operacao"),
    ("o custo máximo não sobe para 4 casas", "k2", "coleta.planejar", "  v_maximo := round(ceil(v_maximo * 10000) / 10000, 4);\n", ""),
    ("o custo esperado não sobe para 4 casas", "k2", "coleta.planejar", "  v_esperado := round(ceil(v_esperado * 10000) / 10000, 4);\n", ""),
    ("o teto fica gravado com arredondamento", "k2", "coleta.aprovar", "  p_teto_usd := trunc(p_teto_usd, 4);", ""),
    ("planeja sem a config", "k3", "coleta.planejar", "into strict cfg", "into cfg"),
    ("aprova sem a config", "k3", "coleta.aprovar", "into strict cfg", "into cfg"),
    ("inicia sem a config", "k3", "coleta.iniciar", "into strict cfg", "into cfg"),
    ("a aprovação não passa pela fila do dinheiro", "x4", "coleta.aprovar", TRAVA_CONFIG, "from coleta.config;"),
    ("o início não passa pela fila do dinheiro", "x17", "coleta.iniciar", TRAVA_CONFIG, "from coleta.config;"),
    ("planejar não trava o estudo", "x16", "coleta.planejar", TRAVA_ESTUDO, TRAVA_ESTUDO.replace(" for update", "")),
    ("aprovar não trava o estudo", "x16", "coleta.aprovar", TRAVA_ESTUDO, TRAVA_ESTUDO.replace(" for update", "")),
    ("iniciar não trava o estudo", "x16", "coleta.iniciar", TRAVA_ESTUDO, TRAVA_ESTUDO.replace(" for update", "")),
    ("planejar aceita qualquer isolamento", "x9", "coleta.planejar", ISOLA, ""),
    ("aprovar aceita qualquer isolamento", "x9", "coleta.aprovar", ISOLA, ""),
    ("iniciar aceita qualquer isolamento", "x9", "coleta.iniciar", ISOLA, ""),
    ("parar espera a fila do dinheiro", "x15", "coleta.parar", EXIGE.format(2), EXIGE.format(2) + "  perform 1 from coleta.config for update;\n"),
    ("aplica de novo sem a trava", "t1", None, "  if to_regnamespace('coleta') is not null or to_regnamespace('coleta_interno') is not null then", "  if false then"),
    ("aplica sem a e_membro", "t2", None, "if to_regprocedure('saas.e_membro()') is null then", "if false then"),
    ("aplica sem bypassrls", "t3", None, "if not (select r.rolbypassrls or r.rolsuper from", "if false and not (select r.rolbypassrls or r.rolsuper from"),
]


def mutar(nome, funcao, de, para):
    a, b = 0, len(SQL)
    if funcao:
        a = SQL.index(f"create function {funcao}(")
        b = min(SQL.index(fim, a) for fim in ("\n$$;\n", "\nend $$;\n") if fim in SQL[a:])
    if SQL[a:b].count(de) != 1:
        sys.exit(f"mutante {nome}: o trecho aparece {SQL[a:b].count(de)} vezes")
    return SQL[:a] + SQL[a:b].replace(de, para) + SQL[b:]


def main():
    trocas = [(n, k, mutar(n, f, de, para)) for n, k, f, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = arvore
    try:
        e.subir()
        with ThreadPoolExecutor(4) as fila:
            grupos = [fila.submit(f, SQL, b) for f, b in ((rodar, "orig_u"), (simultaneos, "orig_x"), (travas, "orig_t"), (outro_dono, "orig_d"))]
            r = {k: v for g in grupos for k, v in g.result().items()}
        for k in [*CASOS, *(k for k in r if k not in CASOS)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"saas_coleta_1: {certos} de {len(CASOS)} casos ok")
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
            print(f"mutantes da saas_coleta_1: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
