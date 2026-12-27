"""Ensaio e mutantes da saas_coleta_2 (MOT-533) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/coleta/ensaio_2.py                 # os casos, as corridas, as travas, a parte 1 e o outro dono
  python -I banco_central/testes/coleta/ensaio_2.py mutantes        # e cada mutante, que tem de morrer no caso dito
  python -I banco_central/testes/coleta/ensaio_2.py mutantes 1/3    # só um terço dos mutantes (para rodar em pedaços)
  python -I banco_central/testes/coleta/ensaio_2.py so n1 x18       # só os casos ditos
  python -I banco_central/testes/coleta/ensaio_2.py conferir        # só confere que cada troca de mutante acha o trecho (sem Docker)
A cadeia é a do ensaio.py desta pasta, com a saas_coleta_1 por cima; cada cópia aplica a saas_coleta_2 numa transação só, como o
conector faz. O papel do robô vale para o servidor inteiro, e as cópias rodam ao mesmo tempo: em cada uma o nome coleta_robo ganha
um sufixo, na migração e nos casos. A cópia "real" roda com o texto intacto. Além do 4_casos_fila.sql, numa sessão:
  - x1: 8 robôs de 2 estudos reservam juntos e só cabem 3 no mês; x18: o mesmo com o teto da aprovação;
  - x2: 6 robôs pedem 2 tarefas cada e há 5; x5: a mesma busca pedida duas vezes ao mesmo tempo;
  - x6: duas tarefas fecham juntas com as mesmas matérias; x7: a mesma busca fechada duas vezes ao mesmo tempo;
  - x8: o robô atrasado fecha no instante em que a fila ia reentregar; x9: isolamento acima de read committed é recusado;
  - x10 e x11: a conexão cai no meio do fechamento e no meio da reserva; x12: 6 robôs em laço, com pausas, e a conta fecha;
  - x13: entregar, cancelar e planejar passam pela fila do dinheiro; x14: parar não espera; x22: o envio e a divisão travam o estudo primeiro;
  - x23 e x24: o robô atrasado diz que falhou, ou devolve com uma hora de espera, no instante em que a fila ia reentregar;
  - x25: dois robôs fecham ao mesmo tempo as duas versões da mesma matéria, com link e sem;
  - x19: duas aprovações e quatro reservas ao mesmo tempo; x20 e x21: 8 robôs em laço até o limite do mês e até o teto do OK;
  - t1 a t7: as travas da aplicação; p1: os casos da parte 1 (menos a1, a2 e j1, refeitos aqui) e as corridas dela, com a parte 2
    aplicada; dono: os casos de uma sessão com as migrações aplicadas por um dono sem superusuário, como o postgres do Supabase.
Um mutante só conta como morto se o caso dito rodou e falhou. Corrida em que uma sessão não chegou a tempo é falha do ambiente: roda de
novo, até 3 vezes, e se não acontecer o mutante fica sem veredito, e a rodada sai com erro. MIGRACAO_2=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import json
import os
import pathlib
import re
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import ensaio as p1  # noqa: E402

e = p1.e
SQL_1 = p1.SQL
SQL = pathlib.Path(os.environ.get("MIGRACAO_2") or e.achar("saas_coleta_2_fila_e_gasto")).read_text(encoding="utf-8")
APOIO, FILA, TESTE = ((AQUI / n).read_text(encoding="utf-8") for n in ("1_apoio.sql", "3_apoio_fila.sql", "4_casos_fila.sql"))
BLOCO = {n: b for b, n in re.findall(r"^(do \$c\$ (?:(?!^do \$c\$ ).)*?^exception when others then perform teste\.anota\('(\w+)'[^\n]*\n)", TESTE, flags=re.S | re.M)}
UNICOS = ["a0", *BLOCO]
REFEITOS = {"a1", "a2", "j1"}  # os da parte 1 que contam tabelas, funções ou campos: a versão com a parte 2 está no 4_casos_fila.sql
APROVADOR, SOLICITANTE = p1.APROVADOR, p1.SOLICITANTE
ROBO = "begin;\nset local role coleta_robo;\n"
SEGURA = "select pg_sleep(0.4) \\g /dev/null\ncommit;\n"


def papel(b, texto):
    return texto if b == "real" else texto.replace("coleta_robo", f"coleta_robo_{b}")


def apagar(b):
    e.psql(f"drop database if exists {b} (force);\ndrop role if exists {papel(b, 'coleta_robo')};", "postgres")


def novo(b, *partes, molde="base_p1"):
    apagar(b)
    return e.psql(f"create database {b} template {molde};\n\\c {b}\n" + papel(b, "\n".join(partes)), "postgres", "-At")


def unicos(sql, b, quais=None):
    casos = TESTE if quais is None else "".join(BLOCO[k] for k in quais if k in BLOCO) + "select 'ENSAIO coleta_2: ' || jsonb_object_agg(caso, resultado)::text from teste.r;"
    return ler(novo(b, f"begin;\n{sql}\ncommit;", APOIO, FILA, casos))


def ler(s):
    m = re.search(r"ENSAIO coleta_\d: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


class Banco:
    """Um banco com a migração e o apoio, para as corridas."""

    def __init__(self, b, sql):
        self.b = b
        self.faltou = False
        s = novo(b, f"begin;\n{sql}\ncommit;", APOIO, FILA, "select teste.zera();")
        self.erro = s.stderr[-900:] if s.returncode else ""

    def psql(self, q, parar=True):
        s = e.psql(papel(self.b, q), self.b, "-At", "-v", "VERBOSITY=verbose", "-v", f"ON_ERROR_STOP={int(parar)}")
        return s.stdout + s.stderr

    def uma(self, q):
        linhas = [x for x in self.psql(q).splitlines() if x.strip()]
        return linhas[-1] if linhas else ""

    def paralelo(self, sessoes):
        """Cada SQL numa sessão própria, todas ao mesmo tempo, num docker exec só. Devolve a saída de cada uma."""
        d = f"/tmp/{self.b}"
        roteiro = f"rm -rf {d}; mkdir -p {d}\n"
        for i, q in enumerate(sessoes):
            roteiro += f"cat > {d}/{i}.sql <<'__FIM__'\n{papel(self.b, q)}\n__FIM__\n"
        for i in range(len(sessoes)):
            roteiro += f"psql -U postgres -d {self.b} -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -At -q -f {d}/{i}.sql > {d}/{i}.txt 2>&1 &\n"
        roteiro += "wait\n" + "".join(f"echo '__SAIDA__'; cat {d}/{i}.txt\n" for i in range(len(sessoes)))
        s = e.docker("exec", "-i", e.NOME, "bash", entrada=roteiro).stdout.split("__SAIDA__\n")[1:]
        self.faltou = self.faltou or any(AMBIENTE in x for x in s)
        return s

    def juntas(self, sessoes):
        """As sessões esperam a porteira e partem juntas; uma a mais abre a porteira quando todas chegaram (estado, não relógio)."""
        self.psql("truncate teste.cheguei; update teste.porteira set aberta = false;")
        corpo = [f"insert into teste.cheguei values ({i});\ncall teste.esperar('select aberta from teste.porteira');\n{q}" for i, q in enumerate(sessoes)]
        return self.paralelo([*corpo, f"call teste.esperar('select count(*) >= {len(sessoes)} from teste.cheguei');\nupdate teste.porteira set aberta = true;\n"])[:-1]


def objetos(saidas, marca):
    """Os JSON das linhas que começam com a marca, de todas as saídas."""
    return [json.loads(x[len(marca) + 1:]) for s in ([saidas] if isinstance(saidas, str) else saidas) for x in s.splitlines() if x.startswith(marca + " ")]


def itens(n, prefixo="Notícia"):
    return json.dumps([{"veiculo": f"Jornal {i}", "titulo": f"{prefixo} {i}", "url": f"https://jornal{i}.example/{prefixo.lower()}-{i}"} for i in range(1, n + 1)], ensure_ascii=False)


AMBIENTE = "a outra sessão não chegou"  # do teste.esperar: a corrida não aconteceu, e isso não prova nada, nem a favor nem contra


def veredito(falhas, saidas=()):
    if any(AMBIENTE in s for s in saidas):
        return "AMBIENTE: " + AMBIENTE
    erros = [x for s in saidas for x in s.splitlines() if "ERROR" in x or "FATAL" in x]
    falhas = [*falhas, *(["erro numa sessão: " + erros[0][:200]] if erros else [])]
    return "FALHOU: " + "; ".join(falhas) if falhas else "ok"


def membro(uid):
    return f"begin;\nset local request.jwt.claims = '{{\"sub\": \"{uid}\"}}';\nset local role authenticated;\n"


def abrir(p, marca="R"):
    return f"select '{marca} ' || coleta_interno.abrir_chamada({p['tarefa']}, '{p['token']}', 1)::text;\n"


def pegas(b, preparo, n):
    return objetos(b.psql(preparo + f"\nselect 'P ' || teste.pega('robo-' || i)::text from generate_series(1, {n}) i;"), "P")


def aberta(b, estudo="teste.estudo(1, 3)", n=1):
    return objetos(b.psql(f"select teste.zera(); select {estudo};\nselect 'X ' || jsonb_build_object('p', p, 'c', teste.abre(p))::text "
                          f"from (select teste.pega('robo-' || i) p from generate_series(1, {n}) i) z;"), "X")


def fechar(x, n, mais="false"):
    return f"select 'F ' || coleta_interno.fechar_chamada({x['c']['chamada']}, '{x['p']['token']}', 'ok', 0.10, '{itens(n)}', {mais})::text;\n"


def limite_de_tres(b, preparo, motivo):
    p = pegas(b, preparo, 8)
    s = b.juntas([ROBO + abrir(x) + SEGURA for x in p])
    r = objetos(s, "R")
    motivos = {x["motivo"] for x in r if not x["ok"]}
    n = b.uma(f"select count(*) || ' ' || teste.gasto() || ' ' || (select count(*) > 0 from coleta.estudos where parada_motivo = '{motivo}') from coleta.chamadas")
    f = []
    if len(p) != 8 or len(r) != 8 or sum(x["ok"] for x in r) != 3:
        f.append(f"{len(p)} tarefas, {len(r)} respostas, passaram {sum(x['ok'] for x in r)} reservas (deviam ser 3)")
    if not motivos <= {motivo, "estudo_parado"} or motivo not in motivos:
        f.append(f"motivos das recusas: {motivos}")
    if n != "3 0.600000 true":
        f.append(f"chamadas, gasto e parada pelo motivo: {n}")
    return veredito(f, s)


def x1(b):
    return limite_de_tres(b, "select teste.zera(); select teste.estudo(4, 1), teste.estudo(4, 1); update coleta.config set limite_mensal_usd = 0.60;", "limite_mensal")


def x18(b):
    return limite_de_tres(b, "select teste.zera(); select teste.estudo(8, 1, 0.60);", "teto_do_estudo")


def x2(b):
    b.psql("select teste.zera(); select teste.estudo(5, 1);")
    s = b.juntas([ROBO + f"select 'P ' || x::text from coleta_interno.pegar('robo-{i}', 2) x;\n" + SEGURA for i in range(6)])
    p = objetos(s, "P")
    n = b.uma("select count(*) filter (where situacao = 'em_andamento') || ' ' || max(entregas) || ' ' || count(distinct token_hash) from coleta.tarefas")
    return veredito([] if len(p) == 5 and n == "5 1 5" else [f"{len(p)} entregas; em andamento, máximo de entregas e tokens: {n}"], s)


def x5(b):
    p = pegas(b, "select teste.zera(); select teste.estudo(1, 3);", 1)[0]
    s = b.juntas([ROBO + abrir(p) + SEGURA] * 2)
    r = objetos(s, "R")
    n = b.uma("select count(*) || ' ' || teste.gasto() from coleta.chamadas")
    certo = len(r) == 2 and all(x["ok"] for x in r) and len({x["chamada"] for x in r}) == 1 and sorted(x["nova"] for x in r) == [False, True] and n == "1 0.200000"
    return veredito([] if certo else [f"respostas {r}; chamadas e gasto {n}"], s)


def x6(b):
    s = b.juntas([ROBO + fechar(x, 3) + SEGURA for x in aberta(b, "teste.estudo(2, 1)", 2)])
    r = objetos(s, "F")
    n = b.uma("select count(*) || ' ' || (select count(*) from coleta.achado_ocorrencias) || ' ' || (select situacao from coleta.estudos) from coleta.achados")
    return veredito([] if [x.get("desfecho") for x in r] == ["lido", "lido"] and n == "3 6 concluido" else [f"respostas {r}; matérias, ocorrências e estudo: {n}"], s)


def x25(b):
    """Dois robôs fecham ao mesmo tempo as duas versões da mesma matéria: uma sem link, a outra com o link e os dois títulos. Tem de sobrar uma."""
    com_link = [{"veiculo": "Jornal A", "titulo": t, "url": "https://jornala.example/m1"} for t in ("Título novo", "Título velho")]
    versoes = [com_link, [{"veiculo": "Jornal A", "titulo": "Título velho", "publicado_em": "2026-05-10"}]]
    s = b.juntas([ROBO + f"select 'F ' || coleta_interno.fechar_chamada({x['c']['chamada']}, '{x['p']['token']}', 'ok', 0.10, '{json.dumps(v, ensure_ascii=False)}', false)::text;\n" + SEGURA
                  for x, v in zip(aberta(b, "teste.estudo(2, 1)", 2), versoes)])
    r = objetos(s, "F")
    n = b.uma("select count(*) || ' ' || count(url) || ' ' || min(publicado_em) || ' ' || (select count(*) from coleta.achado_ocorrencias) || ' ' || "
              "(select string_agg(achados::text, ',' order by id) from coleta.tarefas) || ' ' || (select situacao from coleta.estudos) from coleta.achados")
    return veredito([] if [x.get("desfecho") for x in r] == ["lido", "lido"] and n == "1 1 2026-05-10 3 1,1 concluido" else [f"respostas {r}; matérias, com link, data, ocorrências, contagem das tarefas e estudo: {n}"], s)


def x7(b):
    s = b.juntas([ROBO + fechar(aberta(b)[0], 2, "true") + SEGURA] * 2)
    r = sorted(x.get("efeito", "repetida" if x.get("repetida") else "?") for x in objetos(s, "F"))
    n = b.uma("select t.pagina || ' ' || c.custo_usd || ' ' || (select count(*) from coleta.achado_ocorrencias) from coleta.tarefas t, coleta.chamadas c")
    return veredito([] if r == ["continua", "repetida"] and n == "2 0.100000 2" else [f"respostas {r}; página, custo e ocorrências: {n}"], s)


def x8(b):
    x = aberta(b)[0]
    b.psql("select teste.vence(id) from coleta.tarefas;")
    s = b.paralelo([ROBO + fechar(x, 2) + "reset role;\nselect pg_advisory_xact_lock(533) \\g /dev/null\ncall teste.esperar('select teste.presa()');\ncommit;\n",
                    "call teste.esperar('select teste.aviso(533)');\n" + ROBO
                    + "select 'P ' || coalesce((select x::text from coleta_interno.pegar('robo-2', 1) x limit 1), '{\"tarefa\": null}');\ncommit;\n"])
    r, p = objetos(s, "F"), objetos(s, "P")
    n = b.uma("select situacao || ' ' || desfecho || ' ' || entregas from coleta.tarefas")
    certo = len(r) == 1 and r[0].get("desfecho") == "lido" and p == [{"tarefa": None}] and n == "encerrada lido 1"
    return veredito([] if certo else [f"fechamento {r}; a fila entregou {p}; tarefa: {n}"], s)


def espera_respeitada(b, primeira, resta):
    """A fila escolhe a tarefa vencida e espera; a primeira sessão, com a tarefa na mão, grava uma espera nova. A fila não pode entregar antes dela."""
    s = b.paralelo([ROBO + primeira + "reset role;\nselect pg_advisory_xact_lock(553) \\g /dev/null\ncall teste.esperar('select teste.presa()');\ncommit;\n",
                    "call teste.esperar('select teste.aviso(553)');\n" + ROBO
                    + "select 'P ' || coalesce((select x::text from coleta_interno.pegar('robo-2', 1) x limit 1), '{\"tarefa\": null}');\ncommit;\n"])
    p = objetos(s[1], "P")
    n = b.uma(f"select situacao || ' ' || (nao_antes_de > clock_timestamp() + interval '{resta}') || ' ' || entregas from coleta.tarefas")
    return veredito([] if p == [{"tarefa": None}] and n == "pendente true 1" else [f"a fila entregou {str(p)[:120]}; situação, espera de pé e entregas: {n}"], s)


def x23(b):
    x = aberta(b)[0]
    b.psql("select teste.vence(id) from coleta.tarefas;")
    return espera_respeitada(b, f"select 'F ' || coleta_interno.fechar_chamada({x['c']['chamada']}, '{x['p']['token']}', 'falhou', 0)::text;\n", "20 seconds")


def x24(b):
    p = pegas(b, "select teste.zera(); select teste.estudo(1, 3);", 1)[0]
    b.psql("select teste.vence(id) from coleta.tarefas;")
    return espera_respeitada(b, f"select coleta_interno.devolver({p['tarefa']}, '{p['token']}', 3600);\n", "50 minutes")


def x9(b):
    d = objetos(b.psql("select teste.zera(); select teste.estudo(2, 3); select teste.estudo(1, 1, null, 'estimado');\n"
                       "select 'X ' || jsonb_build_object('p', p, 'c', teste.abre(p), 'e', (select max(id) from coleta.estudos), "
                       "'s', (select estimativa_id from coleta.estudos order by id desc limit 1))::text from (select teste.pega('robo-1') p) z;"), "X")[0]
    robo = "set local role coleta_robo;\nselect coleta_interno."
    conta = "set local request.jwt.claims = '{{\"sub\": \"{}\"}}';\nset local role authenticated;\nselect coleta."
    chamadas = [robo + "pegar('robo-2', 1);", robo + f"abrir_chamada({d['p']['tarefa']}, '{d['p']['token']}', 1);",
                robo + f"fechar_chamada({d['c']['chamada']}, '{d['p']['token']}', 'ok', 0.10, '[]', false);",
                conta.format(SOLICITANTE) + f"planejar({d['e']});", conta.format(APROVADOR) + f"aprovar({d['e']}, {d['s']}, 0.20);",
                conta.format(SOLICITANTE) + f"iniciar({d['e']});"]
    saida = b.psql("".join(f"begin isolation level {nivel};\n{c}\nrollback;\n" for c in chamadas for nivel in ("repeatable read", "serializable")), parar=False)
    n = b.uma("select (select count(*) from coleta.chamadas where situacao = 'aberta') || ' ' || (select count(*) from coleta.aprovacoes) || ' ' || (select count(*) from coleta.estimativas)")
    return veredito([] if saida.count("25001") == 12 and n == "1 1 2" else [f"{saida.count('25001')} recusas de 12; chamadas, aprovações e estimativas: {n}"])


def queda(b, sql_do_robo):
    """Uma sessão faz a chamada, segura a transação aberta e é derrubada (pg_terminate_backend) antes de confirmar."""
    return b.paralelo([ROBO + sql_do_robo + "reset role;\nselect pg_advisory_xact_lock(534) \\g /dev/null\nselect pg_sleep(60) \\g /dev/null\ncommit;\n",
                       "call teste.esperar('select teste.aviso(534)');\n"
                       "select 'M ' || pg_terminate_backend(pid) from pg_locks where locktype = 'advisory' and objid = 534 and granted\n"
                       "   and database = (select oid from pg_database where datname = current_database());\n"
                       "call teste.esperar('select not teste.aviso(534)');\n"])


def x10(b):
    x = aberta(b)[0]
    foto = ("select c.situacao || ' ' || coalesce(c.custo_usd::text, 'sem custo') || ' ' || (select count(*) from coleta.achados) || ' ' || t.pagina || ' ' || teste.gasto() "
            "from coleta.chamadas c, coleta.tarefas t")
    s = queda(b, fechar(x, 2, "true"))
    antes = b.uma(foto)
    de_novo = objetos(b.psql(ROBO + fechar(x, 2, "true") + "commit;"), "F")
    depois = b.uma(foto)
    certo = "M true" in s[1] and objetos(s[0], "F") and antes == "aberta sem custo 0 1 0.200000" and de_novo and de_novo[0]["efeito"] == "continua" and depois == "ok 0.100000 2 2 0.100000"
    return veredito([] if certo else [f"queda {s[1][:80]}; antes {antes}; repetindo {de_novo}; depois {depois}"])


def x11(b):
    p = pegas(b, "select teste.zera(); select teste.estudo(1, 3);", 1)[0]
    foto = "select count(*) || ' ' || teste.gasto() from coleta.chamadas"
    s = queda(b, abrir(p))
    antes = b.uma(foto)
    de_novo = objetos(b.psql(ROBO + abrir(p) + "commit;"), "R")
    depois = b.uma(foto)
    certo = "M true" in s[1] and objetos(s[0], "R") and antes == "0 0" and de_novo and de_novo[0]["nova"] and depois == "1 0.200000"
    return veredito([] if certo else [f"queda {s[1][:80]}; antes {antes}; repetindo {de_novo}; depois {depois}"])


def x12(b):
    e1, e2 = b.psql("select teste.zera(); select teste.estudo(12, 3); select teste.estudo(12, 3);").split()[-2:]
    conta = f"set request.jwt.claims = '{{\"sub\": \"{SOLICITANTE}\"}}';\nset role authenticated;\nselect pg_sleep(0.15) \\g /dev/null\n"
    vai_e_volta = "".join(f"select coleta.parar({i}) \\g /dev/null\nselect pg_sleep(0.2) \\g /dev/null\n"
                          f"select coleta.iniciar(id) from coleta.listar_estudos() where id = {i} and situacao = 'parado' \\g /dev/null\n" for i in (e1, e2, e1))
    s = b.juntas([*(f"set role coleta_robo;\ncall teste.robo_em_laco('robo-{i}');\n" for i in range(6)), conta + vai_e_volta])
    c = b.uma("""select jsonb_build_object(
        'abertas', (select count(*) from coleta.tarefas where situacao <> 'encerrada'),
        'concluidos', (select count(*) from coleta.estudos where situacao = 'concluido'),
        'desfecho_errado', (select count(*) from coleta.tarefas where (case id % 4
            when 0 then desfecho = 'vazio_confirmado' and achados = 0 and not cortada
            when 1 then desfecho = 'lido' and achados = 9 and cortada
            when 2 then desfecho = 'recusado' and achados is null and not cortada
            else desfecho = 'lido' and achados = 2 and not cortada end) is not true),
        'chamadas', (select count(*) from coleta.chamadas),
        'em_voo_ou_perdidas', (select count(*) from coleta.chamadas where situacao in ('aberta', 'enviada', 'perdida')),
        'pagina_paga_duas_vezes', (select count(*) from (select 1 from coleta.chamadas where situacao = 'ok' group by tarefa_id, pagina having count(*) > 1) z),
        'gasto', teste.gasto(), 'soma_dos_custos', (select sum(custo_usd) from coleta.chamadas),
        'materias_comuns', (select count(*) from coleta.achados where titulo like 'Comum%'),
        'ocorrencias_comuns', (select count(*) from coleta.achado_ocorrencias o join coleta.achados h on h.id = o.achado_id where h.titulo like 'Comum%'),
        'houve_pausa', (select count(*) > 0 from coleta.eventos where tipo = 'parado'),
        'fecha', (select bool_and((coleta_interno.fechamento(id) ->> 'fecha')::boolean) from coleta.estudos))""")
    c = json.loads(c) if c.startswith("{") else {}
    esperado = {"abertas": 0, "concluidos": 2, "desfecho_errado": 0, "chamadas": 54, "em_voo_ou_perdidas": 0, "pagina_paga_duas_vezes": 0, "gasto": 5.4,
                "soma_dos_custos": 5.4, "materias_comuns": 4, "ocorrencias_comuns": 12, "houve_pausa": True, "fecha": True}
    return veredito([f"{k}: {c.get(k)} (esperado {v})" for k, v in esperado.items() if c.get(k) != v], s)


def espera_a_config(b, preparo, quem, chamada, preso):
    """Uma sessão segura a linha da config; a outra faz a chamada. Devolve erro se ela esperou (preso=False) ou não esperou (preso=True)."""
    b.psql(f"truncate teste.acabou; select teste.zera(); {preparo}")
    s = b.paralelo(["begin;\nselect 1 from coleta.config for update \\g /dev/null\nselect pg_advisory_xact_lock(541) \\g /dev/null\n"
                    "call teste.esperar('select teste.presa() or exists (select 1 from teste.acabou)');\nselect 'E ' || teste.presa();\ncommit;\n",
                    "call teste.esperar('select teste.aviso(541)');\n" + quem + chamada + "\ncommit;\ninsert into teste.acabou values (1);\n"])
    return veredito([] if f"E {str(preso).lower()}" in s[0] else [f"{chamada} esperou a fila do dinheiro? {s[0][:80]}"], s)


def x13(b):
    r = [espera_a_config(b, f"select teste.estudo(1, 1, null, '{situacao}');", *x, True) for situacao, *x in (
        ("rodando", ROBO, "select coleta_interno.pegar('robo-1', 1);"), ("rodando", membro(SOLICITANTE), "select coleta.cancelar(1);"),
        ("estimado", membro(SOLICITANTE), "select coleta.planejar(1);"))]
    return next((x for x in r if x != "ok"), "ok")


def x14(b):
    return espera_a_config(b, "select teste.estudo(1, 1);", membro(SOLICITANTE), "select coleta.parar(1);", False)


def x22(b):
    """Registrar o envio e dividir esperam o estudo ANTES de travar a chamada ou a tarefa: na ordem inversa, cruzariam com o fechamento e o cancelamento."""
    f = []
    metades = '[{"de": "2026-01-01", "ate": "2026-06-30"}, {"de": "2026-07-01", "ate": "2026-12-31"}]'
    for nome, tabela, com_busca in (("registrar_envio", "chamadas", True), ("dividir_tarefa", "tarefas", False)):
        if com_busca:
            x = aberta(b)[0]
            chamada = f"select coleta_interno.registrar_envio({x['c']['chamada']}, '{x['p']['token']}', 'pedido-1', 0.06);"
        else:
            p = pegas(b, "select teste.zera(); select teste.estudo(1, 3);", 1)[0]
            chamada = f"select coleta_interno.dividir_tarefa({p['tarefa']}, '{p['token']}', '{metades}');"
        b.psql("truncate teste.acabou;")
        s = b.paralelo(["begin;\nselect 1 from coleta.estudos for update \\g /dev/null\nselect pg_advisory_xact_lock(542) \\g /dev/null\n"
                        "call teste.esperar('select teste.presa() or exists (select 1 from teste.acabou)');\nselect 'E ' || teste.presa();\n"
                        f"select 'L ' || count(*) from (select 1 from coleta.{tabela} for update skip locked) z;\ncommit;\n",
                        "call teste.esperar('select teste.aviso(542)');\n" + ROBO + chamada + "\ncommit;\ninsert into teste.acabou values (1);\n"])
        if "E true" not in s[0] or "L 1" not in s[0] or veredito([], s) != "ok":
            f.append(f"{nome}: {s[0][:100]!r} {veredito([], s)}")
    return veredito(f)


def x19(b):
    """Limite de 1,00; um estudo rodando com 0,60 aprovados reserva 4 vezes enquanto dois outros pedem 0,30 cada: só um OK cabe."""
    p = pegas(b, "select teste.zera(); update coleta.config set limite_mensal_usd = 1.00; select teste.estudo(4, 1, 0.60), teste.estudo(1, 1, null, 'estimado'), teste.estudo(1, 1, null, 'estimado');", 4)
    s = b.juntas([ROBO + abrir(x) + SEGURA for x in p] + [membro(APROVADOR) + f"select 'A ' || coleta.aprovar({i}, {i}, 0.30)::text;\n" + SEGURA for i in (2, 3)])
    r, a = objetos(s, "R"), objetos(s, "A")
    n = b.uma("select teste.gasto() + coleta_interno.comprometido(null) <= 1.00 and teste.gasto() = 0.60")
    certo = sum(x["ok"] for x in r) == 3 and len(r) == 4 and sorted(x["ok"] for x in a) == [False, True] and n == "t"
    return veredito([] if certo else [f"reservas {[x['ok'] for x in r]}, aprovações {[x['ok'] for x in a]}, dentro do limite: {n}"], s)


def ate_o_fim(b, preparo, motivo, gasto):
    """8 robôs em laço, cada busca custando a reserva inteira: o gasto tem de parar exatamente no limite, sem passar e sem sobrar."""
    b.psql("select teste.zera(); " + preparo)
    s = b.juntas([f"set role coleta_robo;\ncall teste.robo_em_laco('robo-{i}', 0.20);\n" for i in range(8)])
    n = b.uma(f"select teste.gasto()::numeric(10,2) || ' ' || (select count(*) from coleta.chamadas) || ' ' || (select bool_and(situacao = 'parado' and parada_motivo = '{motivo}') from coleta.estudos) "
              "|| ' ' || (select count(*) from coleta.chamadas where situacao = 'aberta')")
    esperado = f"{gasto:.2f} {round(gasto / 0.2)} true 0"
    return veredito([] if n == esperado else [f"gasto, chamadas, todos parados pelo motivo e em voo: {n} (esperado {esperado})"], s)


def x20(b):
    return ate_o_fim(b, "select teste.estudo(12, 3), teste.estudo(12, 3); update coleta.config set limite_mensal_usd = 5.00;", "limite_mensal", 5.0)


def x21(b):
    return ate_o_fim(b, "select teste.estudo(24, 3, 4.60);", "teto_do_estudo", 4.6)


CORRIDAS = {f.__name__: f for f in (x1, x2, x5, x6, x7, x8, x9, x10, x11, x12, x13, x14, x18, x19, x20, x21, x22, x23, x24, x25)}


def corridas(sql, b, quais):
    banco = Banco(b, sql)
    r = {"abortou": banco.erro} if banco.erro else {}
    for k in quais if not banco.erro else ():
        try:
            r[k] = CORRIDAS[k](banco)
        except (IndexError, KeyError, ValueError) as erro:
            r[k] = f"FALHOU: {erro!r}"
        if banco.faltou:  # sem a corrida, o que o caso concluiu não vale
            r[k], banco.faltou = "AMBIENTE: " + AMBIENTE, False
    apagar(b)
    return r


def travas(sql, b):
    aplicar = f"begin;\n{sql}\ncommit;"
    p = f"{b}_p"
    dono = f"create role {p}; grant create on database {b} to {p}; set local role {p};\n"
    s = {"t1": (novo(b, aplicar, aplicar), "saas_coleta_2: já aplicada"),
         "t2": (novo(b, aplicar, molde="s01_teste_base"), "aplique antes a saas_coleta_1"),
         "t3": (novo(b, "begin;\n" + dono + sql + "\ncommit;"), "que tenha bypassrls"),
         "t4": (novo(b, "create role coleta_robo;", aplicar), "o papel coleta_robo"),
         "t5": (novo(b, "alter function clipping.url_canonica(text) rename to url_canonica_antes;", aplicar), "aplique antes a saas_clipping_2")}
    r = {k: "ok" if x.returncode != 0 and m in x.stderr else f"FALHOU: {x.stderr[-300:]}" for k, (x, m) in s.items()}
    velho = ("insert into coleta.estudos (tipo, titulo, fornecedor, janela_inicio, janela_fim, pedido_por, pedido_por_email) "
             "values ('por_nome', 'Antigo', 'alfa', '2026-01-01', '2027-01-01', gen_random_uuid(), 'pede@motim.cc');")
    x = novo(b, velho, aplicar)
    r["t7"] = "ok" if x.returncode != 0 and "saas_coleta_2: há estudo com período de mais de 12 meses" in x.stderr else f"FALHOU: {x.stderr[-300:]}"
    x = novo(b, "drop schema clipping cascade;", aplicar)
    r["t6"] = "FALHOU: " + x.stderr[-300:] if x.returncode else "ok"
    apagar(b)
    return r


def parte_1(sql, b):
    """Os casos e as corridas da parte 1, com a parte 2 por cima."""
    r = ler(novo(b, f"begin;\n{sql}\ncommit;", APOIO, p1.TESTE))
    apagar(b)
    ruins = {k: v for k, v in r.items() if v != "ok"}
    ruins |= {k: "devia ter mudado com a parte 2" for k in REFEITOS if r.get(k) == "ok"}
    juntas = SQL_1 + "\ncommit;\nbegin;\n" + papel(b, sql)
    s = p1.simultaneos(juntas, b)
    e.psql(f"drop role if exists {papel(b, 'coleta_robo')};", "postgres")
    ruins |= {k: s.get(k, s.get("abortou", "faltou")) for k in p1.SIMULTANEOS if s.get(k) != "ok"}
    certo = set(ruins) == REFEITOS and set(r) == set(p1.UNICOS) and not any("devia" in ruins[k] for k in REFEITOS)
    return {"p1": "ok" if certo else f"FALHOU: {ruins}"}


def outro_dono(sql, b):
    s = novo(b, e.TROCAR_DONO, f"\\c {b} {e.DONO}\nbegin;\n{SQL_1}\ncommit;\nbegin;\n{sql}\ncommit;\n\\c {b} postgres", APOIO, FILA, TESTE, molde="s01_teste_base")
    r = ler(s)
    dono = e.psql("select string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)",
                  b, "-At").stdout.strip()
    apagar(b)
    ruins = {k: r.get(k, r.get("abortou", "faltou")) for k in UNICOS if r.get(k) != "ok"}
    return {"dono": "ok" if not ruins and dono == e.DONO else f"FALHOU: dono {dono} {ruins}"}


def real(sql, b):
    """O texto intacto, com o papel de nome verdadeiro."""
    r = unicos(sql, "real", ["a0", "a1", "a2", "a3", "a5", "a6", "i9"])
    apagar("real")
    ruins = {k: v for k, v in r.items() if v != "ok"}
    return {"real": "ok" if not ruins and len(r) == 7 else f"FALHOU: {ruins or r}"}


def rodar(sql, b, caso):
    if caso in CORRIDAS:
        return corridas(sql, b, [caso])
    if caso[0] == "t":
        return travas(sql, b)
    if caso == "p1":
        return parte_1(sql, b)
    r = unicos(sql, b, [caso])
    apagar(b)
    return r


TRAVAS = ["t1", "t2", "t3", "t4", "t5", "t6", "t7"]
CASOS = [*UNICOS, *CORRIDAS, *TRAVAS, "p1", "dono", "real"]


def mutar(m):
    nome, _, funcao, *trocas = m
    a, b = 0, len(SQL)
    if funcao:
        a = re.search(rf"^create (?:or replace )?function {re.escape(funcao)}\(", SQL, flags=re.M).start()
        b = min(SQL.index(fim, a) for fim in ("\n$$;\n", "\nend $$;\n") if fim in SQL[a:])
    texto = SQL[a:b]
    for de, para in trocas:
        if texto.count(de) != 1:
            sys.exit(f"mutante {nome}: o trecho aparece {texto.count(de)} vezes: {de[:80]!r}")
        texto = texto.replace(de, para)
    return SQL[:a] + texto + SQL[b:]


def main():
    from mutantes_2 import M
    modo, *resto = sys.argv[1:] or ["casos"]
    trocas = [(m[0], m[1], mutar(m)) for m in M] if modo in ("mutantes", "conferir") else []
    if modo == "conferir":
        sem = [m[1] for m in M if m[1] not in CASOS]
        repetidos = sorted({k for k in CASOS if CASOS.count(k) > 1})  # dois casos de mesmo nome: a falha de um some atrás do outro
        print(f"{len(CASOS)} casos, nomes repetidos: {repetidos or 'nenhum'}; {len(M)} mutantes, todas as trocas acham o trecho uma vez; "
              f"casos desconhecidos: {sem or 'nenhum'}")
        return 1 if sem or repetidos else 0
    if resto and modo == "mutantes":
        i, n = map(int, resto[0].split("/"))
        trocas = trocas[i - 1::n]
    e.arvore = p1.arvore
    try:
        e.subir()
        s = e.psql(f"create database base_p1 template s01_teste_base;\n\\c base_p1\nbegin;\n{SQL_1}\ncommit;", "postgres")
        if s.returncode:
            sys.exit("a saas_coleta_1 não aplicou: " + s.stderr[-600:])
        casos = resto if modo == "so" else CASOS
        with ThreadPoolExecutor(4) as fila:
            if modo == "so":
                grupos = [fila.submit(rodar, SQL, f"so_{i}", k) for i, k in enumerate(casos)]
            else:
                laco = ["x12", "x20", "x21"]
                grupos = [fila.submit(f, SQL, b, *x) for f, b, *x in (
                    (unicos, "orig_u"), (corridas, "orig_x", [k for k in CORRIDAS if k not in laco]), (corridas, "orig_l", laco),
                    (parte_1, "orig_p"), (outro_dono, "orig_d"), (travas, "orig_t"), (real, "real"))]
            r = {k: v for g in grupos for k, v in g.result().items()}
        for k in [*casos, *(k for k in r if k not in casos and modo != "so")]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')} {r.get('abortou', '') if k not in r else ''}")
        certos = sum(r.get(k) == "ok" for k in casos)
        print(f"saas_coleta_2: {certos} de {len(casos)} casos ok", flush=True)
        if certos != len(casos) or (modo != "so" and set(r) != set(casos)):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            for _ in range(3):
                falhos = {k: v for k, v in rodar(sql, f"mut_{i}", caso).items() if v != "ok"}
                if AMBIENTE not in falhos.get(caso, ""):
                    break
            return nome, caso, falhos

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if AMBIENTE in falhos.get(caso, ""):
                print(f"  SEM VEREDITO no {caso}: {nome} ({AMBIENTE})")
            elif caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
            elif "-v" in resto:
                print(f"  morreu no {caso}: {nome}: {falhos[caso][:160]}")
        mortos = sum(caso in falhos and AMBIENTE not in falhos[caso] for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da saas_coleta_2: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
