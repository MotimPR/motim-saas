"""Ensaio e mutantes da saas_chat_3 (MOT-542) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit_chat/ensaio_3.py             # os casos e as travas da aplicação
  python -I banco_central/testes/cockpit_chat/ensaio_3.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), aplica a
saas_chat_1 e a saas_chat_2, como em produção, e ensaia a saas_chat_3 em cópias desse banco, 4 ao mesmo tempo no mesmo container.
As travas: já aplicada (t1), sem a saas_chat_1 (t2), sem a cockpit_4 (t3), outro dono (t4) e sem bypassrls (t5).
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

e.NOME = f"cockpit-chat-ensaio-{os.getpid()}"
CASOS = "g1 g2 a1 a2 a3 a4 a5 a6 f1 f2 h1 h2 h3 h4 h5 h6".split()
TRAVAS = "t1 t2 t3 t4 t5".split()
SQL = pathlib.Path(os.environ.get("MIGRACAO") or e.achar("saas_chat_3_ferramentas_de_leitura")).read_text(encoding="utf-8")
TESTE = (AQUI / "3_ferramentas_de_leitura.sql").read_text(encoding="utf-8")

BLOQ_ATIV = "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),\n  fatos"
INSC = """    from banco_central.{} i
    left join banco_central.v_cadencias c on c.id = i.cadencia_id
    left join banco_central.v_estrategias e on e.id = c.estrategia_id
    where {}
"""
FUNCOES = ["ler_atividades_por_estrategia(date, date, text)", "ler_fila_do_chat(date)", "ler_historico_do_chat(bigint)"]
DA_FILA = "from jsonb_array_elements((v_fila -> 'vence_hoje') || (v_fila -> 'atrasadas')) x"


def so_uma(lista):
    """As pessoas e a conta dos itens só com uma das duas listas da fila: a guarda da conta (f2) não vê, e só a lista de
    pessoas exata do f1 pega."""
    de = SQL[SQL.index(DA_FILA):SQL.index("    raise exception 'fila do chat: há item sem pessoa ligada'")]
    conta = "jsonb_array_length(v_fila -> 'vence_hoje') + jsonb_array_length(v_fila -> 'atrasadas')"
    assert de.count(conta) == 1
    return de, de.replace(DA_FILA, f"from jsonb_array_elements(v_fila -> '{lista}') x").replace(conta, f"jsonb_array_length(v_fila -> '{lista}')")


# (nome, caso que tem de falhar, de, para)
M = [(f"privilégio padrão fica na {f.split('(')[0]}", "g1", f"revoke all on function cockpit.{f} from public, anon, authenticated, service_role;", "") for f in FUNCOES] + [
    ("atividades sem conferir o membro", "g2", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n  if p_de", "  if p_de"),
    ("histórico sem conferir o membro nem o autor", "g2", None, None),
    ("dia em UTC no toque", "a1", "(t.enviado_em at time zone 'America/Sao_Paulo')::date d", "(t.enviado_em at time zone 'UTC')::date d"),
    ("toque planejado conta", "a1", "t.excluido_em is null and t.envio = 'enviado'", "t.excluido_em is null"),
    *((f"realizadas com o número das respostas {o}", "a1", f"'reunioes_realizadas', x.realizadas) order by {c}, x.canal)", f"'reunioes_realizadas', x.respostas) order by {c}, x.canal)") for o, c in (("por estratégia", "x.est"), ("por dia", "x.d"))),
    ("resposta automática conta", "a1", "r.excluido_em is null and r.tipo = 'humana'", "r.excluido_em is null"),
    *((f"reunião {s} conta como realizada", "a1", "re.situacao = 'realizada'", f"re.situacao in ('realizada', '{s}')") for s in ("em_agendamento", "marcada", "cancelada", "nao_compareceu")),
    *((f"{t} encerrada some da conta", "a1", "    where i.excluido_em is null\n      and (v_estrategia", f"    where i.excluido_em is null and {a}.situacao is distinct from 'encerrada'\n      and (v_estrategia") for t, a in (("cadência", "c"), ("estratégia", "e"))),
    ("duas grafias de WhatsApp", "a1", "when lower(btrim(f.canal)) = 'whatsapp'", "when false"),
    ("atividades sem o filtro de LGPD", "a2", BLOQ_ATIV, "),\n  fatos"),
    ("32 dias", "a3", "v_ate - p_de > 30", "v_ate - p_de > 31"),
    ("período nulo", "a3", "p_de is null or p_ate is null or ", ""),
    ("período invertido", "a3", "or p_de > v_ate or", "or"),
    ("fim no futuro", "a3", "least(p_ate, v_hoje)", "p_ate"),
    ("sem o filtro da estratégia", "a4", "      and (v_estrategia is null or lower(e.codigo) = v_estrategia)\n", ""),
    ("estratégia com maiúscula", "a4", "lower(nullif(btrim(p_estrategia), ''))", "nullif(btrim(p_estrategia), '')"),
    ("sem pessoa entra na conta", "a1", "where b.pes is not null and b.d between p_de and v_ate),", "where b.d between p_de and v_ate),"),
    ("sem pessoa não aparece à parte", "a5", "where b.pes is null and b.tipo = 'toque'", "where b.pes is not null and b.tipo = 'toque'"),
    ("a fila com o id da inscrição no lugar da pessoa", "f1", "array_agg(distinct i.pessoa_id)", "array_agg(distinct i.id)"),
    ("a fila sem as pessoas que vencem no dia", "f1", DA_FILA, "from jsonb_array_elements(v_fila -> 'atrasadas') x"),
    ("a fila sem as pessoas atrasadas", "f1", DA_FILA, "from jsonb_array_elements(v_fila -> 'vence_hoje') x"),
    ("a fila sem as pessoas que vencem no dia, e a conta dos itens também", "f1", *so_uma("atrasadas")),
    ("a fila sem as pessoas atrasadas, e a conta dos itens também", "f1", *so_uma("vence_hoje")),
    ("a fila ignora o dia pedido", "f1", "from cockpit.ler_fila_do_dia(p_dia) f;", "from cockpit.ler_fila_do_dia() f;"),
    ("a fila com pessoa faltando", "f2", "    raise exception 'fila do chat: há item sem pessoa ligada' using errcode = '55000';", "    null;"),
    ("histórico fora de ordem", "h1", "                                                   order by c.id)", "                                                   order by c.id desc)"),
    ("histórico de todas as conversas", "h1", "where q.conversa_id = v_conversa and q.id < p_pergunta", "where q.id < p_pergunta"),
    ("histórico sem as pessoas", "h1", "where mp.mensagem_id in (select c.resposta_id from recentes c)", "where false"),
    ("histórico de pergunta alheia", "h2", "and m.autor = auth.uid() ", ""),
    ("histórico de pergunta fechada", "h2", " and u.situacao = 'aberta'", ""),
    ("histórico de pergunta mascarada", "h2", "and m.mascarada_em is null and u.situacao", "and u.situacao"),
    ("histórico sem o filtro de LGPD", "h3", "or exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = mp.pessoa_id)", ""),
    ("histórico com pessoa que não existe mais", "h4", "not exists (select 1 from banco_central.pessoas p where p.id = mp.pessoa_id)", "false"),
    ("histórico com pergunta mascarada antes", "h4", "q.mascarada_em is not null or r.mascarada_em is not null", "r.mascarada_em is not null"),
    ("histórico com resposta mascarada", "h4", "q.mascarada_em is not null or r.mascarada_em is not null", "q.mascarada_em is not null"),
    ("histórico sem teto de pares", "h5", "x.n <= 10 and ", ""),
    ("histórico sem teto de caracteres", "h5", " and x.tam <= 40000", ""),
    ("dia em UTC na resposta", "a1", "(r.recebida_em at time zone 'America/Sao_Paulo')", "(r.recebida_em at time zone 'UTC')"),
    ("dia em UTC na reunião", "a1", "(re.data_reuniao at time zone 'America/Sao_Paulo')", "(re.data_reuniao at time zone 'UTC')"),
    ("canal em branco vira outro canal", "a1", "coalesce(nullif(btrim(f.canal), ''), 'sem canal')", "coalesce(f.canal, 'sem canal')"),
    ("cadência excluída some da conta", "a1", "left join banco_central.v_cadencias c on", "join banco_central.v_cadencias c on"),
    ("estratégia excluída some da conta", "a1", "left join banco_central.v_estrategias e on", "join banco_central.v_estrategias e on"),
    ("inscrição excluída conta", "a1", INSC.format("v_inscricoes", "i.excluido_em is null"), INSC.format("inscricoes", "true")),
    ("sem pessoa conta fora do período", "a5", "where b.pes is null and b.tipo = 'toque' and b.d between p_de and v_ate)", "where b.pes is null and b.tipo = 'toque')"),
    ("toque sem data some calado", "a5", "      'toques', (select count(*) from base b where b.pes is not null and b.d is null and b.tipo = 'toque'),\n", ""),
    *((f"{t} sem data e sem pessoa conta", "a5", f"b.pes is not null and b.d is null and b.tipo = '{t}'", f"b.d is null and b.tipo = '{t}'") for t in ("toque", "resposta", "reuniao")),
    ("fila vazia com pessoas nulo", "f1", "coalesce(array_agg(distinct i.pessoa_id), '{}'), count(*)", "array_agg(distinct i.pessoa_id), count(*)"),
    ("pessoa com dois itens derruba a fila", "f1", "'{}'), count(*) into v_pessoas", "'{}'), count(distinct i.pessoa_id) into v_pessoas"),
    ("primeira pergunta com pessoas nulo", "h1", "(select c.resposta_id from recentes c)), '{}'::bigint[]);", "(select c.resposta_id from recentes c)), null::bigint[]);"),
    ("primeira pergunta com mensagens nulo", "h1", "order by c.id) from recentes c), '[]'::jsonb),", "order by c.id) from recentes c), null::jsonb),"),
    ("histórico para quem deixou de ser membro", "g2", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n  select m.conversa_id", "  select m.conversa_id"),
    ("histórico só com o filtro do não quero", "h3", "exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = mp.pessoa_id)",
     "exists (select 1 from banco_central.inscricoes ix join banco_central.v_respostas rx on rx.inscricao_id = ix.id where ix.pessoa_id = mp.pessoa_id and rx.interesse = 'nao')"),
    ("par que não volta ocupa lugar", "h5", "from pares p where not p.fora) x\n    where x.n", "from pares p) x\n    where not (select y.fora from pares y where y.id = x.id) and x.n"),
    ("teto de caracteres sem a pergunta", "h5", "sum(length(p.pergunta) + length(p.resposta))", "sum(length(p.resposta))"),
    ("aplica duas vezes", "t1", "    raise exception 'saas_chat_3: já aplicada';", "    null;"),
    ("aplica sem a saas_chat_1", "t2", "    raise exception 'saas_chat_3: aplique antes a saas_chat_1_historico_e_registro';", "    null;"),
    ("aplica sem a cockpit_4", "t3", "    raise exception 'saas_chat_3: aplique antes a cockpit_4_fila_ajustes';", "    null;"),
    ("aplica com outro dono", "t4", "    raise exception 'saas_chat_3: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;", "    null;"),
    ("aplica sem bypassrls", "t5", "    raise exception 'saas_chat_3: aplique com um papel que tenha bypassrls, não como %', current_user;", "    null;"),
]


def mutar(nome, de, para):
    if de is None:   # os dois muros do histórico: o membro e o autor; com um só, o outro ainda segura quem é de fora
        s = SQL.replace("  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n  select m.conversa_id", "  select m.conversa_id")
        s = s.replace("and m.autor = auth.uid() ", "")
        assert len(s) < len(SQL) - 100, nome
        return s
    assert SQL.count(de) == 1, f"{nome}: o trecho aparece {SQL.count(de)} vez(es): {de[:80]!r}"
    return SQL.replace(de, para)


def banco(nome, base="chat_base"):
    e.psql(f"drop database if exists {nome} (force)", "postgres", checar=True)
    e.psql(f"create database {nome} template {base}", "postgres", checar=True)


def casos(sql, b):
    banco(b)
    s = e.psql(sql, b, "-1")
    if s.returncode != 0:
        return {"aplicar": s.stderr[:400]}
    s = e.psql(TESTE, b, "-At")
    m = re.search(r"ENSAIO saas_chat_3: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-600:]}


def trava(k, sql, b):
    papel = "create schema if not exists x; grant usage, create on schema cockpit to {0}; grant usage on schema saas, saas_chat, banco_central to {0}; set local role {0};\n"
    base, antes, msg = {
        "t1": ("chat_base", SQL, "já aplicada"),
        "t2": ("s01_teste_base", "", "aplique antes a saas_chat_1"),
        "t3": ("chat_base", "alter function cockpit.pessoas_bloqueadas() rename to outra;\n", "aplique antes a cockpit_4"),
        "t4": ("chat_base", papel.format("outro_dono"), "aplique como o dono"),
        "t5": ("chat_base", "alter function cockpit.pessoas_bloqueadas() owner to sem_bypass;\n" + papel.format("sem_bypass"), "que tenha bypassrls"),
    }[k]
    banco(b, base)
    s = e.psql(antes + sql, b, "-1")
    return "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300]}"


def tudo(sql, b, k=None):
    """k nulo: os casos e as travas. k = uma trava: só ela. k = um caso: só os casos."""
    r = {} if k in TRAVAS else casos(sql, b)
    for t in TRAVAS if k is None else [k] if k in TRAVAS else []:
        r[t] = trava(t, sql, b)
    return r


def main():
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.subir()
    try:
        banco("chat_base", "s01_teste_base")
        for m in ("saas_chat_1_historico_e_registro", "saas_chat_2_exclusao_ressalvas"):
            s = e.psql(e.achar(m).read_text(encoding="utf-8"), "chat_base", "-1")
            if s.returncode != 0:
                print(f"a {m} não aplicou: {s.stderr[:500]}")
                return 1
        e.psql("create role outro_dono bypassrls; create role sem_bypass;", "postgres", checar=True)
        r = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS + TRAVAS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS + TRAVAS)
        print(f"saas_chat_3: {certos} de {len(CASOS + TRAVAS)} casos ok")
        if certos != len(CASOS + TRAVAS):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            falhos = {k: v for k, v in tudo(sql, f"mut_{i}", caso).items() if v != "ok"}
            e.psql(f"drop database mut_{i} (force)", "postgres")
            return nome, caso, falhos

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da saas_chat_3: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
