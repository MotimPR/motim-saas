"""Ensaio e mutantes da saas_sinais_1 (MOT-556) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/saas_sinais/ensaio.py             # os casos e as travas da aplicação
  python -I banco_central/testes/saas_sinais/ensaio.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele) e ensaia a
saas_sinais_1 em cópias desse banco, 4 ao mesmo tempo no mesmo container. Ficam fora da cadeia as saas_chat_*, as
saas_clipping_* (a 7 tem data e depende da 6, ainda em a_aplicar/), as saas_eventos_*, que precisam delas, e a própria
saas_sinais_1. A função não lê esses esquemas; mas o l3 roda a banco_central.apagar_pessoa_lgpd da lgpd_1, e não a versão que a saas_chat_1 redefine.
As travas: já aplicada (t1), sem a cockpit_4 (t2), outro dono (t3) e sem bypassrls (t4).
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

e.NOME = f"saas-sinais-ensaio-{os.getpid()}"
CASOS = "g1 g2 e1 e2 e3 e4 s1 s2 s3 s4 s5 l1 l2 l3 c1 v1".split()
TRAVAS = "t1 t2 t3 t4".split()
SQL = pathlib.Path(os.environ.get("MIGRACAO") or e.achar("saas_sinais_1_leitura")).read_text(encoding="utf-8")
TESTE = (AQUI / "1_leitura.sql").read_text(encoding="utf-8")

FILTRO = "where not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = s.pessoa_id)"
MEMBRO = "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n"
REVOKE = "revoke all on function cockpit.ler_sinais() from public, anon, authenticated, service_role;"
VISAO = "from banco_central.v_sinais_ativos s\n"
# a v_sinais_ativos com uma condição a menos, para provar que o ensaio olha cada uma
CONDICOES = {
    "sem código": "s.codigo_sinal is not null",
    "excluído": "s.excluido_em is null",
    "descartado": "s.situacao <> 'descartado'",
    "expirado": "s.situacao <> 'expirado'",
    "vencido": "s.valido_ate >= current_date",
}


def visao_sem(nome):
    return "from (select * from banco_central.sinais s where " + " and ".join(c for n, c in CONDICOES.items() if n != nome) + ") s\n"


# (nome, caso que tem de falhar, de, para)
M = [
    ("sem o revoke", "g1", REVOKE, ""),
    ("revoke sem a service_role", "g1", REVOKE, REVOKE.replace(", service_role", "")),
    ("revoke sem o anon", "g1", REVOKE, REVOKE.replace(" anon,", "")),
    ("security invoker", "g1", "security definer\nset", "security invoker\nset"),
    ("sem search_path", "g1", "set search_path = ''\n", ""),
    ("sem conferir o membro", "g2", MEMBRO, ""),
    ("ex-cliente na prospecção", "e1", "    where po.situacao_hubspot is distinct from 'ex_cliente'\n", ""),
    ("prospecção perde quem tem situação nula", "e1", "po.situacao_hubspot is distinct from 'ex_cliente'", "po.situacao_hubspot <> 'ex_cliente'"),
    ("negociação só do ICP", "e1", "where e.situacao_hubspot = 'negociacao_aberta'", "where e.situacao_hubspot = 'negociacao_aberta' and e.icp = 'sim'"),
    ("negociação perdida entra como negociação", "e1", "where e.situacao_hubspot = 'negociacao_aberta'", "where e.situacao_hubspot like 'negociacao%'"),
    ("cliente entra", "e1", "where e.situacao_hubspot = 'negociacao_aberta'", "where e.situacao_hubspot in ('negociacao_aberta', 'cliente')"),
    ("grupo trocado", "e1", "e.porte_faixa, 'negociacao'\n", "e.porte_faixa, 'prospeccao'\n"),
    ("trecho da evidência sai", "e2", "'evidencia', nullif(btrim(s.evidencia_url), ''),", "'evidencia', nullif(btrim(s.evidencia_url), ''), 'trecho', s.evidencia_trecho,"),
    ("id da pessoa sai", "e2", "'nome', nullif(btrim(p.nome), ''),\n", "'nome', nullif(btrim(p.nome), ''), 'id', p.id,\n"),
    ("id da empresa sai", "e2", "'grupo', m.grupo, 'sinais', coalesce(pe.j", "'grupo', m.grupo, 'id', m.id, 'sinais', coalesce(pe.j"),
    ("trecho no lugar do link", "e3", "nullif(btrim(s.evidencia_url), '')", "case when s.evidencia_trecho like 'SENTINELA t%' then s.evidencia_url else nullif(btrim(s.evidencia_trecho), '') end"),
    ("detalhes no lugar do cargo", "e3", "nullif(btrim(p.cargo), ''))", "coalesce(nullif(btrim(p.cargo), ''), s.detalhes ->> 'cargo_anterior')) || coalesce(s.detalhes ->> 'cargo_anterior', '')"),
    # campo que já existe não pode trazer outro dado
    ("e-mail no lugar do perfil", "e3", "nullif(btrim(p.linkedin_url), '')", "coalesce((select c.valor from banco_central.contatos c where c.pessoa_id = p.id and c.tipo = 'email' limit 1), nullif(btrim(p.linkedin_url), ''))"),
    ("perfil vazio cai para o e-mail", "e3", "nullif(btrim(p.linkedin_url), '')", "coalesce(nullif(btrim(p.linkedin_url), ''), (select c.valor from banco_central.contatos c where c.pessoa_id = p.id limit 1))"),
    ("trecho da sinal_evidencias no lugar da prova", "e3", "nullif(btrim(s.evidencia_url), '')", "coalesce((select v.trecho from banco_central.sinal_evidencias v where v.sinal_id = s.id limit 1), nullif(btrim(s.evidencia_url), ''))"),
    ("cargo vazio cai para a relação com o CEO", "e3", "nullif(btrim(p.cargo), ''))", "nullif(btrim(p.cargo), ''), p.relacao_ceo)"),
    ("cargo vazio cai para o cargo anterior", "e3", "nullif(btrim(p.cargo), ''))", "nullif(btrim(p.cargo), ''), s.detalhes ->> 'cargo_anterior')"),
    *((f"{c} vazio não vira nulo", "e4", de, para) for c, de, para in (
        ("setor", "nullif(btrim(m.setor), '')", "m.setor"),
        ("link da prova", "nullif(btrim(s.evidencia_url), '')", "s.evidencia_url"),
        ("nome da pessoa", "nullif(btrim(p.nome), '')", "p.nome"),
        ("cargo do sinal", "coalesce(nullif(btrim(s.detalhes ->> 'cargo_novo'), '')", "coalesce(s.detalhes ->> 'cargo_novo'"),
        ("cargo da pessoa", "nullif(btrim(p.cargo), '')", "p.cargo"),
        ("perfil", "nullif(btrim(p.linkedin_url), '')", "p.linkedin_url"))),
    *((f"sinal {n} entra", "s1", VISAO, visao_sem(n)) for n in CONDICOES),
    ("acompanhar não conta", "s1", VISAO, visao_sem("").replace("<> 'expirado'", "not in ('expirado', 'acompanhar')")),
    ("sem o fuso de São Paulo", "s2", "set timezone = 'America/Sao_Paulo'  -- o current_date daqui e o da v_sinais_ativos são o dia de São Paulo\n", ""),
    ("dia em UTC", "g1", "set timezone = 'America/Sao_Paulo'", "set timezone = 'UTC'"),
    ("sem sinal no topo", "s3", "pe.ultima desc nulls last", "pe.ultima desc"),
    ("a mais antiga primeiro", "s3", "pe.ultima desc nulls last", "pe.ultima nulls last"),
    ("ordem do nome vê a caixa", "s3", 'lower(btrim(m.nome)), m.id', 'm.nome collate "C", m.id'),
    ("sem ordem pelo nome", "s3", "lower(btrim(m.nome)), m.id", "m.id desc"),
    ("sinais do mais antigo para o mais novo", "s3", "order by v.data desc, v.id desc", "order by v.data, v.id desc"),
    ("empresas pela validade", "s3", "max(v.data) ultima", "max((v.j ->> 'valido_ate')::date) ultima"),
    ("sinais pela validade", "s3", "order by v.data desc, v.id desc", "order by (v.j ->> 'valido_ate')::date desc, v.id desc"),
    ("sinal sem pessoa some", "s4", "left join banco_central.pessoas p on", "join banco_central.pessoas p on"),
    ("sinal sem pessoa com pessoa de campos nulos", "s4", "case when s.pessoa_id is not null then jsonb_build_object(", "case when true then jsonb_build_object("),
    ("cargo da pessoa no lugar do cargo do sinal", "s4", "coalesce(nullif(btrim(s.detalhes ->> 'cargo_novo'), ''), nullif(btrim(p.cargo), ''))", "nullif(btrim(p.cargo), '')"),
    ("só o cargo do sinal", "s4", "coalesce(nullif(btrim(s.detalhes ->> 'cargo_novo'), ''), nullif(btrim(p.cargo), ''))", "nullif(btrim(s.detalhes ->> 'cargo_novo'), '')"),
    ("validade no lugar da data", "s4", "'data', s.data, 'valido_ate'", "'data', s.valido_ate, 'valido_ate'"),
    ("sinal de empresa não monitorada conta", "s5", "    join monitoradas m on m.id = s.empresa_id\n", ""),
    ("sem o filtro de LGPD", "l1", FILTRO, "where true"),
    ("filtro só no S01", "l1", FILTRO, FILTRO.replace("where not", "where s.codigo_sinal <> 'S01' or not")),
    ("filtro só na prospecção", "l1", FILTRO, FILTRO.replace("where not", "where m.grupo <> 'prospeccao' or not")),
    ("filtro só no sinal novo", "l1", FILTRO, FILTRO.replace("where not", "where s.situacao <> 'novo' or not")),
    ("o filtro com not in", "l1", FILTRO, "where s.pessoa_id is null or s.pessoa_id not in (select b.pessoa_id from cockpit.pessoas_bloqueadas() b)"),
    ("só opt-out e exclusão marcada", "l1", FILTRO, "where p.opt_out is not true and p.excluido_motivo is null"),
    ("sem o não quero", "l1", FILTRO, FILTRO.replace("b.pessoa_id = s.pessoa_id", "b.pessoa_id = s.pessoa_id and (p.opt_out or p.excluido_motivo is not null or exists (select 1 from banco_central.v_historico_pessoa h where h.pessoa_id = p.id))")),
    ("bloqueada aparece sem o nome", "l1", FILTRO + "),", "where true),"),
    ("empresa com sinal bloqueado sai da lista", "l1", "from monitoradas m left join por_empresa pe on pe.empresa_id = m.id), '[]'::jsonb));", "from monitoradas m left join por_empresa pe on pe.empresa_id = m.id where pe.empresa_id is not null or not exists (select 1 from banco_central.v_sinais_ativos z where z.empresa_id = m.id)), '[]'::jsonb));"),
    ("um bloqueado leva os outros sinais da empresa", "l2", FILTRO, "where not exists (select 1 from cockpit.pessoas_bloqueadas() b join banco_central.v_sinais_ativos z on z.pessoa_id = b.pessoa_id where z.empresa_id = s.empresa_id)"),
    ("grupo sem sinal some da contagem", "c1", "on pe.empresa_id = m.id group by 1) x), '[]'::jsonb),", "on pe.empresa_id = m.id group by 1 having count(pe.empresa_id) > 0) x), '[]'::jsonb),"),
    ("com_sinal conta os sinais", "c1", "count(pe.empresa_id) com", "coalesce(sum(jsonb_array_length(pe.j)), 0) com"),
    ("sem_sinal igual ao total", "c1", "'sem_sinal', x.n - x.com", "'sem_sinal', x.n"),
    ("empresas do sinal sem distinct", "c1", "count(distinct v.empresa_id) empresas", "count(v.empresa_id) empresas"),
    ("lista vazia sai nula", "v1", "coalesce((\n      select jsonb_agg(jsonb_build_object(\n               'nome'", "(select x from (\n      select jsonb_agg(jsonb_build_object(\n               'nome'"),
    ("por_sinal vazio sai nulo", "v1", "from validos v group by 1) x), '[]'::jsonb)),", "from validos v group by 1) x), null::jsonb)),"),
    ("por_grupo vazio sai nulo", "v1", "on pe.empresa_id = m.id group by 1) x), '[]'::jsonb),", "on pe.empresa_id = m.id group by 1) x), null::jsonb),"),
    ("aplica sem a cockpit_4", "t2", "    raise exception 'saas_sinais_1: aplique antes a cockpit_4_fila_ajustes';", "    null;"),
    ("aplica com outro dono", "t3", "    raise exception 'saas_sinais_1: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;", "    null;"),
    ("aplica sem bypassrls", "t4", "    raise exception 'saas_sinais_1: aplique com um papel que tenha bypassrls, não como %', current_user;", "    null;"),
    ("create or replace apaga a trava de já aplicada", "t1", "create function cockpit.ler_sinais()", "create or replace function cockpit.ler_sinais()"),
]


def mutar(nome, de, para):
    assert SQL.count(de) == 1, f"{nome}: o trecho aparece {SQL.count(de)} vez(es): {de[:80]!r}"
    sql = SQL.replace(de, para)
    if nome == "lista vazia sai nula":
        fim = "left join por_empresa pe on pe.empresa_id = m.id), '[]'::jsonb));\nend;"
        assert sql.count(fim) == 1, nome
        sql = sql.replace(fim, "left join por_empresa pe on pe.empresa_id = m.id) y(x)));\nend;")
    return sql


def sem_o_que_nao_entra(arvore):
    """A árvore do ensaio_1.py sem as saas_clipping_*, as saas_eventos_* (que precisam delas) nem a saas_sinais_1 na cadeia."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=io.BytesIO(arvore)) as de, tarfile.open(fileobj=saida, mode="w") as para:
        for m in de:
            if not re.search(r"migracoes/.*(saas_clipping|saas_eventos|saas_sinais)_|sementes/.*saas_clipping_", m.name):
                para.addfile(m, de.extractfile(m))
    return saida.getvalue()


def num_banco(b, sql, *extra):
    """Um psql só (cada docker exec custa caro): banco novo, copiado da cadeia, a migração numa transação e o que vier depois."""
    return e.psql(f"drop database if exists {b} (force);\ncreate database {b} template s01_teste_base;\n\\c {b}\nbegin;\n{sql}\ncommit;\n"
               + "".join(extra) + f"\n\\c postgres\ndrop database {b} (force);\n", "postgres", "-At")


def casos(sql, b):
    s = num_banco(b, sql, TESTE)
    m = re.search(r"ENSAIO saas_sinais_1: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


def trava(k, sql, b):
    papel = "grant usage, create on schema cockpit to {0}; grant usage on schema saas, banco_central to {0}; set local role {0};\n"
    antes, msg = {
        "t1": (SQL, "already exists"),
        "t2": ("alter function cockpit.pessoas_bloqueadas() rename to outra;\n", "aplique antes a cockpit_4"),
        "t3": (papel.format("outro_dono"), "aplique como o dono"),
        "t4": ("alter function cockpit.pessoas_bloqueadas() owner to sem_bypass;\n" + papel.format("sem_bypass"), "que tenha bypassrls"),
    }[k]
    s = num_banco(b, antes + sql)
    if s.returncode != 0 and "ERROR:" not in s.stderr:  # não foi o Postgres que recusou: a trava nem rodou
        return None
    return "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300]}"


def tudo(sql, b, k=None):
    """k nulo: os casos e as travas. k = uma trava: só ela. k = um caso: só os casos."""
    r = {} if k in TRAVAS else casos(sql, b)
    for t in TRAVAS if k is None else [k] if k in TRAVAS else []:
        v = trava(t, sql, b)
        r[t if v else f"{t} não rodou"] = v or "o banco não respondeu"
    return r


def main():
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    original = e.arvore
    e.arvore = lambda: sem_o_que_nao_entra(original())
    try:
        e.subir()
        e.psql("create role outro_dono bypassrls; create role sem_bypass;", "postgres", checar=True)
        r = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS + TRAVAS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS + TRAVAS)
        print(f"saas_sinais_1: {certos} de {len(CASOS + TRAVAS)} casos ok")
        if certos != len(CASOS + TRAVAS):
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
            print(f"mutantes da saas_sinais_1: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
