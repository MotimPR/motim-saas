"""Mutantes da cockpit_5 (MOT-522, as taxas): cada um tira ou afrouxa uma guarda da migração (grant, a conferência de
membro, o security definer, a janela, a data da resposta, a regra da reunião, os cortes ou o que sai no JSON) e tem de
morrer no ensaio 5 (alguma chave do ENSAIO cockpit_5 diferente de "ok", ou o ensaio abortar). Mutante que não aplica
(erro de SQL) conta como erro do mutante, não como morto.
Uso, da raiz do repositório: python -I banco_central/testes/cockpit/mutantes_5.py
Sobe um Postgres 17 descartável (Docker, --rm, jit desligado), monta uma vez a base do run_local_5.sh até a cockpit_4 e
a copia (create database ... template) para cada mutante, em 3 filas paralelas. O arquivo original passa pelo mesmo
caminho e tem de dar tudo "ok". Sai 0 só se todos os mutantes morrerem e o original passar.
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
NOME = f"cockpit5-mutantes-{os.getpid()}"
CASOS = 10
FILAS = 3


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


ARQ = achar("cockpit_5_taxas")
GRANT = "grant execute on function cockpit.ler_taxas(date) to authenticated;"
FIM = "    'escopo', 'time inteiro',\n"
TOQUE = "    where t.excluido_em is null and i.excluido_em is null and t.envio = 'enviado'\n"
JANELA = "      and (t.enviado_em at time zone 'America/Sao_Paulo')::date <= v_dia),"
RESPOSTA = "          where r.excluido_em is null and r.tipo = 'humana') x\n"
LIGADO = "on t.id = r.toque_id and t.excluido_em is null and t.envio = 'enviado'\n"
DATA = "                 (coalesce(r.recebida_em, t.enviado_em) at time zone 'America/Sao_Paulo')::date d\n"
RESPONDEU = "coalesce(rs.ultima >= ct.d1, false)"
ULTIMA = "max(x.d) filter (where x.d between v_de and v_dia) ultima"
PRIMEIRO = {"time": ("null::text nome, tc.insc, tc.pes, min(tc.d) d1", "group by tc.insc, tc.pes having max(tc.d) >= v_de"),
            "cadencia": ("'cadencia', tc.cad, null, null, tc.insc, tc.pes, min(tc.d)",
                         "group by tc.cad, tc.insc, tc.pes having max(tc.d) >= v_de"),
            "qualificador": ("min(tc.quem collate \"C\"), tc.insc, tc.pes, min(tc.d)",
                             "group by lower(tc.quem), tc.insc, tc.pes having max(tc.d) >= v_de")}
REUNIAO = "                        and re.situacao in ('marcada', 'realizada')))),"
GUARDA = "case when q.nome !~ '[@0-9:/|<>]' and length(q.nome) <= 40 then q.nome end quem,"
PESSOA = "coalesce('p' || i.pessoa_id, 'c' || i.chave_contato, 'i' || i.id) pes"


def vaza(expr):
    """Mutante que pendura um texto no escopo: só o caso da sentinela (ou do JSON inteiro) mata."""
    return FIM, f"    'escopo', 'time inteiro' || coalesce(({expr})::text, ''),\n"


# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # grants e a função
    ("sem_revoke", "revoke all on function cockpit.ler_taxas(date) from public, anon, authenticated, service_role;\n", ""),
    ("anon_executa", GRANT, GRANT.replace("authenticated;", "authenticated, anon;")),
    ("service_role_executa", GRANT, GRANT.replace("authenticated;", "authenticated, service_role;")),
    ("public_executa", GRANT, GRANT.replace("authenticated;", "public;")),
    ("sem_grant", GRANT, ""),
    ("anon_usage_esquema", GRANT, GRANT + "\ngrant usage on schema cockpit to anon;"),
    ("grant_nas_visoes", GRANT, GRANT + "\ngrant usage on schema banco_central to authenticated;\n"
     "grant select on table banco_central.v_toques to authenticated;"),
    ("sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("invoker", "stable\nsecurity definer\n", "stable\nsecurity invoker\n"),
    ("sem_search_path", "security definer\nset search_path = ''\n", "security definer\n"),
    ("volatil", "language plpgsql\nstable", "language plpgsql\nvolatile"),
    # o dia e a janela
    ("dia_sem_teto", "least(coalesce(p_dia, v_hoje - 1), v_hoje)", "coalesce(p_dia, v_hoje - 1)"),
    ("dia_padrao_hoje", "coalesce(p_dia, v_hoje - 1)", "coalesce(p_dia, v_hoje)"),
    ("teto_ontem", "least(coalesce(p_dia, v_hoje - 1), v_hoje)", "least(coalesce(p_dia, v_hoje - 1), v_hoje - 1)"),
    ("janela_31_dias", "v_de date := v_dia - 29;", "v_de date := v_dia - 30;"),
    ("janela_29_dias", "v_de date := v_dia - 29;", "v_de date := v_dia - 28;"),
    ("janela_em_utc", JANELA, JANELA.replace("America/Sao_Paulo", "UTC")),
    ("janela_sem_fim", JANELA, JANELA.replace("::date <= v_dia", "::date is not null")),
    ("janela_corta_o_primeiro_toque", JANELA, JANELA.replace("<= v_dia", "between v_de and v_dia")),
    *[(f"primeiro_toque_da_janela_{c}", a, a.replace("min(tc.d)", "min(tc.d) filter (where tc.d >= v_de)"))
      for c, (a, _) in PRIMEIRO.items()],
    *[(f"janela_sem_inicio_{c}", g, g.replace(" having max(tc.d) >= v_de", "")) for c, (_, g) in PRIMEIRO.items()],
    # o toque
    ("toque_qualquer_envio", TOQUE, TOQUE.replace(" and t.envio = 'enviado'", "")),
    ("toque_excluido_conta", TOQUE, TOQUE.replace("t.excluido_em is null and ", "")),
    ("inscricao_excluida_conta", TOQUE, TOQUE.replace("i.excluido_em is null and ", "")),
    ("cadencia_excluida_some", TOQUE, TOQUE.rstrip("\n") + " and c.id is not null\n"),
    ("so_cadencia_viva", TOQUE, TOQUE.rstrip("\n") + " and c.situacao = 'em_andamento'\n"),
    # a pessoa
    ("conta_inscricao", PESSOA, "'i' || i.id pes"),
    ("sem_pessoa_some", PESSOA, "'p' || i.pessoa_id pes"),
    ("sem_chave_nao_separa", PESSOA, "coalesce('p' || i.pessoa_id, 'c' || i.chave_contato, 'i') pes"),
    ("chave_ignorada", PESSOA, "coalesce('p' || i.pessoa_id, 'i' || i.id) pes"),
    ("bloqueadas_fora", TOQUE, TOQUE.rstrip("\n") + "\n      and not exists (select 1 from cockpit.pessoas_bloqueadas() b"
     " where b.pessoa_id = i.pessoa_id)\n"),
    # a resposta
    ("resposta_qualquer_tipo", RESPOSTA, RESPOSTA.replace(" and r.tipo = 'humana'", "")),
    ("resposta_excluida_conta", RESPOSTA, RESPOSTA.replace("r.excluido_em is null and ", "")),
    ("nao_quero_fora", RESPOSTA, RESPOSTA.replace("'humana')", "'humana' and r.interesse is distinct from 'nao')")),
    ("sem_data_de_toque_planejado", LIGADO, "on t.id = r.toque_id and t.excluido_em is null\n"),
    ("sem_data_de_toque_excluido", LIGADO, "on t.id = r.toque_id and t.envio = 'enviado'\n"),
    ("sem_data_nunca_conta", DATA, DATA.replace("coalesce(r.recebida_em, t.enviado_em)", "r.recebida_em")),
    ("sem_data_sempre_conta", RESPONDEU, "coalesce(rs.ultima >= ct.d1, rs.sem_data, false)"),
    ("data_do_toque_primeiro", DATA, DATA.replace("coalesce(r.recebida_em, t.enviado_em)", "coalesce(t.enviado_em, r.recebida_em)")),
    ("data_da_resposta_em_utc", DATA, DATA.replace("America/Sao_Paulo", "UTC")),
    ("resposta_antes_do_toque", RESPONDEU, "(rs.ultima is not null)"),
    ("resposta_antes_da_janela", ULTIMA, ULTIMA.replace("between v_de and v_dia", "<= v_dia")),
    ("resposta_depois_do_dia", ULTIMA, ULTIMA.replace("between v_de and v_dia", ">= v_de")),
    ("resposta_no_dia_do_toque_fora", RESPONDEU, "coalesce(rs.ultima > ct.d1, false)"),
    ("primeira_resposta_no_lugar_da_ultima", ULTIMA, ULTIMA.replace("max(", "min(")),
    ("resposta_de_qualquer_um", "left join respostas rs on rs.insc = ct.insc", "left join respostas rs on true"),
    ("reuniao_de_qualquer_um", "left join marcadas m on m.insc = ct.insc", "left join marcadas m on true"),
    ("sem_data_inclui_quem_respondeu", "where ps.sem_data and not ps.respondeu", "where ps.sem_data or ps.respondeu"),
    # a reunião
    ("reuniao_sem_o_sim", "(i.gerou_reuniao = 'Sim'\n", "(false\n"),
    ("reuniao_em_agendamento_conta", "(i.gerou_reuniao = 'Sim'\n", "(i.gerou_reuniao in ('Sim', 'Em agendamento')\n"),
    ("reuniao_a_confirmar_conta", "(i.gerou_reuniao = 'Sim'\n", "(i.gerou_reuniao in ('Sim', 'A confirmar')\n"),
    ("reuniao_so_o_sim", REUNIAO, REUNIAO.replace("re.situacao in ('marcada', 'realizada')", "false")),
    ("reuniao_sem_marcada", REUNIAO, REUNIAO.replace("'marcada', ", "")),
    ("reuniao_sem_realizada", REUNIAO, REUNIAO.replace(", 'realizada'", "")),
    ("reuniao_nao_compareceu_conta", REUNIAO, REUNIAO.replace("'realizada')", "'realizada', 'nao_compareceu')")),
    ("reuniao_cancelada_conta", REUNIAO, REUNIAO.replace("'realizada')", "'realizada', 'cancelada')")),
    ("reuniao_agendando_conta", REUNIAO, REUNIAO.replace("'realizada')", "'realizada', 'em_agendamento')")),
    ("reuniao_excluida_conta", "where re.inscricao_id = i.id and re.excluido_em is null\n", "where re.inscricao_id = i.id\n"),
    # o qualificador
    ("qualificador_so_do_toque", "coalesce(nullif(btrim(t.enviado_por), ''), nullif(btrim(c.quem_envia), '')) nome",
     "nullif(btrim(t.enviado_por), '') nome"),
    ("qualificador_cadencia_primeiro", "coalesce(nullif(btrim(t.enviado_por), ''), nullif(btrim(c.quem_envia), '')) nome",
     "coalesce(nullif(btrim(c.quem_envia), ''), nullif(btrim(t.enviado_por), '')) nome"),
    ("qualificador_em_branco", "nullif(btrim(t.enviado_por), '')", "btrim(t.enviado_por)"),
    ("qualificador_sem_trim", "nullif(btrim(t.enviado_por), '')", "nullif(t.enviado_por, '')"),
    ("qualificador_com_caixa", "select 'qualificador', null, lower(tc.quem),", "select 'qualificador', null, min(tc.quem),"),
    ("qualificador_com_email", GUARDA, "case when length(q.nome) <= 40 then q.nome end quem,"),
    ("qualificador_com_algarismo", GUARDA, GUARDA.replace("@0-9", "@")),
    ("qualificador_com_endereco", GUARDA, GUARDA.replace(":/|<>", "")),
    ("qualificador_comprido", GUARDA, "case when q.nome !~ '[@0-9:/|<>]' then q.nome end quem,"),
    ("qualificador_minusculo", "'qualificador', x.nome,", "'qualificador', x.quem,"),
    ("sem_qualificador_some", "from contas x where x.corte = 'qualificador')",
     "from contas x where x.corte = 'qualificador' and x.quem is not null)"),
    ("primeiro_toque_do_time_no_qualificador", "min(tc.quem collate \"C\"), tc.insc, tc.pes, min(tc.d)",
     "min(tc.quem collate \"C\"), tc.insc, tc.pes, (select min(z.d) from tocados z where z.insc = tc.insc)"),
    # a ordem
    ("ordem_cadencia_por_id", "order by x.tocadas desc, x.cad)", "order by x.cad)"),
    ("ordem_cadencia_menor", "order by x.tocadas desc, x.cad)", "order by x.tocadas, x.cad)"),
    ("ordem_sem_qualificador_primeiro", "order by (x.quem is null), x.tocadas", "order by x.tocadas"),
    ("ordem_qualificador_por_nome", "order by (x.quem is null), x.tocadas desc, x.quem)", "order by (x.quem is null), x.quem)"),
    # nulo no lugar de zero ou de lista vazia
    ("lista_cadencia_nula", "      where x.corte = 'cadencia'), '[]'::jsonb),", "      where x.corte = 'cadencia'), null),"),
    ("time_nulo", "coalesce((select x.tocadas from contas x where x.corte = 'time'), 0)",
     "(select x.tocadas from contas x where x.corte = 'time')"),
    # dado de pessoa na saída
    ("vaza_chave",) + vaza("select string_agg(i.chave_contato, ',') from banco_central.v_inscricoes i"),
    ("vaza_pessoa_id",) + vaza("select max(i.pessoa_id) from banco_central.v_inscricoes i"),
    ("vaza_resumo",) + vaza("select string_agg(r.resumo, ',') from banco_central.v_respostas r"),
    ("vaza_campo_extra", "'com_reuniao', x.com_reuniao) order by (x.quem is null)",
     "'com_reuniao', x.com_reuniao, 'chave', x.quem) order by (x.quem is null)"),
]


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql, banco="postgres"):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q",
                  entrada=sql, checar=False)


ENSAIO = (AQUI / "5_taxas.sql").read_text(encoding="utf-8")

# Roda dentro do container, um banco por migração: uma chamada do docker para o lote todo, e não quatro por mutante. A
# cópia do template é serializada, porque duas ao mesmo tempo dão erro.
RODA_UM = r"""#!/bin/sh
i=$1; cd /lote
flock /lote/trava psql -U postgres -v ON_ERROR_STOP=1 -q -c "create database m$i template base" > $i.erro 2>&1 || exit 0
if psql -U postgres -d m$i -v ON_ERROR_STOP=1 -q -f $i.sql > $i.erro 2>&1; then
  rm $i.erro
  psql -U postgres -d m$i -v ON_ERROR_STOP=1 -q -f ensaio.sql > $i.saida 2>&1
fi
psql -U postgres -q -c "drop database m$i" > /dev/null 2>&1
exit 0
"""


def rodar_lote(sqls):
    """Para cada migração, na ordem: (erro ao aplicar, resultado do ensaio, erro do ensaio)."""
    with tempfile.TemporaryDirectory() as pasta:
        lote = pathlib.Path(pasta) / "lote"
        lote.mkdir()
        for nome, texto in [("ensaio.sql", ENSAIO), ("roda_um.sh", RODA_UM)] + [(f"{i}.sql", s) for i, s in enumerate(sqls)]:
            (lote / nome).write_bytes(texto.encode("utf-8"))
        docker("cp", str(lote), f"{NOME}:/lote")
        docker("exec", NOME, "sh", "-c", f"seq 0 {len(sqls) - 1} | xargs -P {FILAS} -n 1 sh /lote/roda_um.sh")
        docker("cp", f"{NOME}:/lote", str(pathlib.Path(pasta) / "volta"))
        saidas = []
        for i in range(len(sqls)):
            erro, saida = (pathlib.Path(pasta) / "volta" / f"{i}.{x}" for x in ("erro", "saida"))
            if erro.exists() or not saida.exists():
                saidas.append((erro.read_text(encoding="utf-8").strip() if erro.exists() else "sem saída", None, ""))
                continue
            texto = saida.read_text(encoding="utf-8")
            m = re.search(r"ENSAIO cockpit_5: (\{.*\})", texto)
            saidas.append((None, json.loads(m.group(1)) if m else None, " ".join(texto.split())))
        return saidas


def main():
    original = ARQ.read_text(encoding="utf-8")
    nomes = [m[0] for m in MUTANTES]
    if len(nomes) != len(set(nomes)):
        print("MUTANTES com nome repetido")
        return 1
    vivos, erros = [], []
    for nome, antes, depois in MUTANTES:
        if original.count(antes) != 1 or antes == depois:
            erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes, ou o mutante não muda nada")
    if erros:
        print("\n".join(erros))
        return 1
    # Dados em memória: o lote cria e apaga um banco por mutante.
    docker("run", "-d", "--rm", "--name", NOME, "--tmpfs", "/var/lib/postgresql/data", "-e",
           "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
           "-c", "jit=off", "-c", "fsync=off")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        psql("create database base;")
        for arq in [RAIZ / "banco_central/testes/saas_geo/0_auth_minimo_local.sql",
                    MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                    MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                    MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
                    MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
                    AQUI / "0_banco_central_minimo_local.sql", AQUI / "0_fila_minimo_local.sql",
                    AQUI / "0_relacionamentos_minimo_local.sql", AQUI / "0_lapide_minimo_local.sql",
                    RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql",
                    achar("cockpit_1_painel_e_atividades"), achar("cockpit_2_fila_de_hoje"),
                    achar("cockpit_3_relacionamentos"), achar("cockpit_4_fila_ajustes")]:
            s = psql(arq.read_text(encoding="utf-8"), "base")
            if s.returncode != 0:
                print(f"BASE NÃO SUBIU: {arq.name}: {s.stderr.strip()}")
                return 1
        lote = [("original", original)] + [(n, original.replace(a, d)) for n, a, d in MUTANTES]
        saidas = rodar_lote([sql for _, sql in lote])
        original_ok = False
        for (nome, _), (falha, r, erro) in zip(lote, saidas):
            if nome == "original":
                original_ok = r is not None and len(r) == CASOS and all(v == "ok" for v in r.values())
                print(f"original: {'ok, ' + str(len(r)) + ' de ' + str(CASOS) if original_ok else f'FALHOU {falha} {r} {erro}'}")
            elif falha is not None:
                erros.append(f"{nome}: não aplicou: {falha[:200]}")
            elif r is None:
                print(f"{nome}: morreu, o ensaio abortou: {erro[:160]}")
            else:
                mortos_em = sorted(k for k, v in r.items() if v != "ok")
                print(f"{nome}: {'morreu em ' + ', '.join(mortos_em) if mortos_em else 'VIVO'}")
                if not mortos_em:
                    vivos.append(nome)
        print(f"mutantes: {len(MUTANTES)}; mortos: {len(MUTANTES) - len(vivos) - len(erros)}; "
              f"vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original_ok and not vivos and not erros else 1
    finally:
        docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
