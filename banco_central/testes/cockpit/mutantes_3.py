"""Mutantes da cockpit_3 (MOT-496): cada um tira ou afrouxa uma guarda da migração (grant, a conferência de membro, o
security definer, um filtro de LGPD ou de "não quero", uma regra das abas ou a lista do que sai no JSON) e tem de
morrer no ensaio 3 (alguma chave do ENSAIO cockpit_3 diferente de "ok", ou o ensaio abortar). Mutante que não aplica
(erro de SQL) conta como erro do mutante, não como morto.
Uso, da raiz do repositório: python -I banco_central/testes/cockpit/mutantes_3.py
Sobe um Postgres 17 descartável (Docker, --rm, jit desligado), aplica uma vez o auth mínimo, a saas_geo_1 a 4, o
banco_central mínimo das três etapas e o privilégio padrão hostil (como o run_local_3.sh), e, para cada mutante, apaga
o esquema cockpit, tira de novo todo grant do banco_central, aplica a cockpit_1 e a cockpit_2 originais e o arquivo da
cockpit_3 mutado, e roda o ensaio. No fim aplica o arquivo original e confere que o ensaio volta a dar tudo "ok". Sai 0
só se todos os mutantes morrerem e o original passar.
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
NOME = f"cockpit3-mutantes-{os.getpid()}"
CASOS = 12


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


COCKPIT_1 = achar("cockpit_1_painel_e_atividades")
COCKPIT_2 = achar("cockpit_2_fila_de_hoje")
ARQ = achar("cockpit_3_relacionamentos")

FIM = "      'reuniao_hubspot', 'falta: reunião realizada no HubSpot'));"
GRANT = "grant execute on function cockpit.ler_relacionamentos(date) to authenticated;"


def vaza(expr):
    """Mutante que pendura um texto no último rótulo do JSON: só o caso da sentinela (ou do marcador) mata."""
    return FIM, f"      'reuniao_hubspot', 'falta: reunião realizada no HubSpot' || coalesce(({expr})::text, '')));"


# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # grants
    ("sem_revoke_funcao",
     "revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;\n", ""),
    ("anon_executa", GRANT, GRANT.replace("to authenticated;", "to authenticated, anon;")),
    ("service_role_executa", GRANT, GRANT.replace("to authenticated;", "to authenticated, service_role;")),
    ("public_executa", GRANT, GRANT.replace("to authenticated;", "to public;")),
    ("anon_usage_esquema", GRANT, GRANT + "\ngrant usage on schema cockpit to anon;"),
    ("grant_nas_tabelas", GRANT, GRANT + "\ngrant usage on schema banco_central to authenticated;\n"
     "grant select on table banco_central.v_relacionamentos to authenticated;"),
    # a função
    ("funcao_sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("funcao_invoker", "stable\nsecurity definer\nset search_path = ''\nas $f$",
     "stable\nsecurity invoker\nset search_path = ''\nas $f$"),
    ("funcao_sem_search_path", "security definer\nset search_path = ''\nas $f$", "security definer\nas $f$"),
    ("funcao_volatil", "language plpgsql\nstable", "language plpgsql\nvolatile"),
    ("dia_sem_teto", "v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);", "v_dia date := coalesce(p_dia, v_hoje);"),
    ("dia_padrao_ontem", "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;",
     "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date - 1;"),
    # LGPD
    ("sem_opt_out", "    where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "    where p.excluido_motivo is not null\n"),
    ("sem_excluido_motivo", "    where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "    where coalesce(p.opt_out, false)\n"),
    ("sem_bloqueio_historico", "    where hc.bloqueio is not null\n", "    where false\n"),
    ("bloqueio_so_descadastro", "    where hc.bloqueio is not null\n", "    where hc.bloqueio = 'descadastro'\n"),
    ("bloqueio_sem_eliminacao", "    where hc.bloqueio is not null\n",
     "    where hc.bloqueio in ('descadastro', 'recusou_comunicacao')\n"),
    ("bloqueio_qualquer_historico", "    where hc.bloqueio is not null\n", "    where true\n"),
    ("sem_filtro_bloqueadas", "      and not exists (select 1 from bloqueadas b where b.pessoa_id = r.pessoa_id)),", "      ),"),
    ("sem_excluido_relacionamento",
     "    where r.excluido_em is null  -- a v_relacionamentos já tira; a função não depende disso\n      and r.situacao",
     "    where r.situacao"),
    ("pessoa_apagada_entra", "    from rels rl\n    join banco_central.pessoas p on p.id = rl.pessoa_id\n",
     "    from rels rl\n    left join banco_central.pessoas p on p.id = rl.pessoa_id\n"),
    # "não quero"
    ("sem_nao_quero", "    where x.excluido_em is null and x.interesse = 'nao'),", "    where false),"),
    ("nao_quero_excluido_conta", "    where x.excluido_em is null and x.interesse = 'nao'),", "    where x.interesse = 'nao'),"),
    ("nao_quero_qualquer_interesse", "    where x.excluido_em is null and x.interesse = 'nao'),",
     "    where x.excluido_em is null and x.interesse is not null),"),
    ("nao_quero_so_inscricao_ativa", "    where x.excluido_em is null and x.interesse = 'nao'),",
     "    where x.excluido_em is null and x.interesse = 'nao' and i.excluido_em is null),"),
    ("nao_quero_so_do_relacionamento", "    join banco_central.v_respostas x on x.inscricao_id = i.id\n",
     "    join banco_central.v_respostas x on x.inscricao_id = i.id\n"
     "    join banco_central.v_relacionamentos rr on rr.inscricao_id = i.id\n"),
    # abas
    ("concluido_fora", "when 'historico' then 'historico' when 'concluido' then 'historico' end aba",
     "when 'historico' then 'historico' end aba"),
    ("concluido_em_vendas", "when 'historico' then 'historico' when 'concluido' then 'historico' end aba",
     "when 'historico' then 'historico' when 'concluido' then 'com_vendas' end aba"),
    ("situacao_qualquer", "      and r.situacao in ('retomar', 'com_vendas', 'historico', 'concluido')\n", ""),
    # faixa e data
    ("faixa_fora_de_retomar", "           case when rl.aba <> 'retomar' then null\n", "           case when false then null\n"),
    ("faixa_hoje_agendado", "when rl.retomar_em is not null and rl.retomar_em <= v_dia then 'ate_hoje'",
     "when rl.retomar_em is not null and rl.retomar_em < v_dia then 'ate_hoje'"),
    ("faixa_mes_ignorado", "                     and rl.retomar_mes <= date_trunc('month', v_dia)::date then 'ate_hoje'",
     "                     and false then 'ate_hoje'"),
    ("faixa_mes_sempre_hoje", "                     and rl.retomar_mes <= date_trunc('month', v_dia)::date then 'ate_hoje'",
     "                     then 'ate_hoje'"),
    ("dias_de_atraso_ao_contrario", "then v_dia - i.retomar_em end,", "then i.retomar_em - v_dia end,"),
    ("dias_de_atraso_sempre", "'dias_de_atraso', case when i.faixa = 'ate_hoje' and i.retomar_em is not null",
     "'dias_de_atraso', case when i.retomar_em is not null"),
    ("atualizado_em_utc", "'atualizado_em', (i.mexido_em at time zone 'America/Sao_Paulo')::date,",
     "'atualizado_em', (i.mexido_em at time zone 'UTC')::date,"),
    ("atualizado_sem_criado", "coalesce(rl.atualizado_em, rl.criado_em) mexido_em", "rl.atualizado_em mexido_em"),
    # ordem
    ("ordem_retomar_sem_faixa", "                           array_position(array['ate_hoje', 'agendado', 'sem_data'], o.faixa),\n", ""),
    ("ordem_retomar_data_desc", "                           o.data_efetiva nulls last, o.id)",
                                "                           o.data_efetiva desc nulls last, o.id)"),
    ("ordem_retomar_id_desc", "                           o.data_efetiva nulls last, o.id)",
                              "                           o.data_efetiva nulls last, o.id desc)"),
    ("ordem_vendas_reuniao_asc", "jsonb_agg(o.j order by o.data_reuniao desc nulls last, o.id)",
     "jsonb_agg(o.j order by o.data_reuniao nulls last, o.id)"),
    ("ordem_historico_asc", "jsonb_agg(o.j order by o.mexido_em desc nulls last, o.id)",
     "jsonb_agg(o.j order by o.mexido_em nulls last, o.id)"),
    # reunião
    ("reuniao_mais_antiga", "      order by r2.data_reuniao desc nulls last, r2.id desc\n",
     "      order by r2.data_reuniao nulls last, r2.id desc\n"),
    ("reuniao_sem_data_primeiro", "      order by r2.data_reuniao desc nulls last, r2.id desc\n",
     "      order by r2.data_reuniao desc nulls first, r2.id desc\n"),
    ("reuniao_excluida_conta", "      where r2.inscricao_id = rl.inscricao_id and r2.excluido_em is null\n",
     "      where r2.inscricao_id = rl.inscricao_id\n"),
    ("reuniao_em_utc", "'reuniao_em', (i.data_reuniao at time zone 'America/Sao_Paulo')::date,",
     "'reuniao_em', (i.data_reuniao at time zone 'UTC')::date,"),
    # histórico da conversa
    ("historico_sem_teto", "                           limit 20) h), '[]'::jsonb) historico,",
     "                           limit 30) h), '[]'::jsonb) historico,"),
    ("historico_teto_dos_velhos", "                           order by ri.em desc, ri.id desc\n                           limit 20) h)",
     "                           order by ri.em, ri.id\n                           limit 20) h)"),
    ("historico_excluida_conta", "where ri.relacionamento_id = rl.id and ri.excluido_em is null\n",
     "where ri.relacionamento_id = rl.id\n"),
    ("historico_desempate_id_asc", "'resumo', h.resumo) order by h.em desc, h.id desc)",
     "'resumo', h.resumo) order by h.em desc, h.id)"),
    ("historico_vazio_nulo", "                           limit 20) h), '[]'::jsonb) historico,",
     "                           limit 20) h), null) historico,"),
    ("historico_em_utc", "'em', (h.em at time zone 'America/Sao_Paulo')::date, 'canal', h.canal,",
     "'em', (h.em at time zone 'UTC')::date, 'canal', h.canal,"),
    # contato e pessoa
    ("email_com_adivinhado", "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')",
     "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil', 'extrapolated')"),
    ("email_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status)",
     "array_position(array['verified', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)"),
    ("telefone_qualquer_status", "               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')\n", ""),
    ("telefone_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status)",
     "array_position(array['work_hq', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)"),
    ("email_em_branco_conta",
     "where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null",
     "where ct.pessoa_id = p.id and ct.tipo = 'email'"),
    ("empresa_da_pessoa_primeiro", "coalesce(nullif(btrim(er.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(nullif(btrim(ep.nome), ''), nullif(btrim(er.nome), '')) empresa"),
    ("cargo_sem_trim", "nullif(btrim(p.cargo), '') cargo", "p.cargo cargo"),
    ("prometido_sem_trim", "nullif(btrim(rl.prometido), '') prometido", "rl.prometido prometido"),
    ("responsavel_sem_trim", "nullif(btrim(rl.responsavel), '') responsavel", "rl.responsavel responsavel"),
    # coluna além da lista (texto, data, número)
    ("vaza_chave_extra", "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin) j",
     "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin, 'pessoa', i.inscricao_id) j"),
    ("vaza_hubspot_deal", "nullif(btrim(rl.responsavel), '') responsavel",
     "coalesce(rl.hubspot_deal_id, rl.responsavel) responsavel"),
    ("vaza_quem_da_interacao", "select ri.id, ri.em, ri.canal, ri.resumo\n",
     "select ri.id, ri.em, ri.canal, ri.resumo || coalesce(ri.quem, '') resumo\n"),
    ("vaza_versao_numero", "    select rl.aba, rl.id,\n", "    select rl.aba, coalesce(rl.versao, rl.id) id,\n"),
    ("vaza_carga_id", "rl.retomar_em, rl.retomar_mes, e.codigo estrategia, rl.inscricao_id,",
     "rl.retomar_em, rl.retomar_mes, e.codigo estrategia, coalesce(rl.carga_id, rl.inscricao_id) inscricao_id,"),
    ("vaza_criacao_da_interacao", "select ri.id, ri.em, ri.canal, ri.resumo\n",
     "select ri.id, coalesce(ri.criado_em, ri.em) em, ri.canal, ri.resumo\n"),
    ("vaza_conexao_em_da_inscricao",) + vaza("select max(i.conexao_em) from banco_central.inscricoes i"),
    ("vaza_turma_numero",) + vaza("select max(p.direito_usp_turma) from banco_central.pessoas p"),
    ("vaza_fonte_relacionamento",) + vaza("select string_agg(r.fonte, ',') from banco_central.v_relacionamentos r"),
    ("vaza_motivo_exclusao",) + vaza(
        "select string_agg(r.motivo_exclusao, ',') from banco_central.v_relacionamentos r where r.situacao = 'concluido'"),
    ("vaza_email_adivinhado",) + vaza(
        "select string_agg(ct.valor, ',') from banco_central.contatos ct where ct.status = 'extrapolated'"),
    ("vaza_nome_bloqueada",) + vaza(
        "select string_agg(p.nome, ',') from banco_central.pessoas p where p.opt_out"),
    ("vaza_historico_apollo",) + vaza(
        "select string_agg(hc.id_na_fonte, ',') from banco_central.historico_contatos hc where hc.fonte = 'apollo'"),
    ("vaza_reuniao_cancelada",) + vaza(
        "select string_agg(r.responsavel, ',') from banco_central.v_reunioes r where r.situacao = 'cancelada'"),
    ("vaza_resposta_neutra",) + vaza(
        "select string_agg(x.resumo, ',') from banco_central.v_respostas x where x.interesse = 'neutro'"),
    ("vaza_booleano_da_pessoa", "nullif(btrim(p.cargo), '') cargo",
     "nullif(btrim(p.cargo), '') || case when p.direito_usp then '' else '.' end cargo"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {
    "situacao_qualquer": "a situacao tem check com os 4 valores, e uma situacao fora deles cairia com aba nula, que "
                         "nenhuma lista nem contagem lê; o filtro fica como defesa se a tabela ganhar um valor novo",
    "ordem_retomar_sem_faixa": "a faixa é monótona na data efetiva (até hoje <= dia < agendado; sem data = nula, por "
                               "último), então ordenar pela data já ordena pela faixa; a faixa fica na ordem por clareza",
}

LIMPA = """
drop schema if exists cockpit cascade;
revoke all on schema banco_central from public, anon, authenticated;
revoke all on all tables in schema banco_central from public, anon, authenticated;
"""


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-q", entrada=sql, checar=False)


ultimo_erro = [""]


def ensaio():
    saida = psql((AQUI / "3_relacionamentos.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO cockpit_3: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    for parte in (LIMPA, COCKPIT_1.read_text(encoding="utf-8"), COCKPIT_2.read_text(encoding="utf-8")):
        s = psql(parte)
        if s.returncode != 0:
            return s
    return psql(sql)


def main():
    original = ARQ.read_text(encoding="utf-8")
    nomes = [m[0] for m in MUTANTES]
    if len(nomes) != len(set(nomes)):
        print("MUTANTES com nome repetido")
        return 1
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine", "-c", "jit=off")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        base = [RAIZ / "banco_central/testes/saas_geo/0_auth_minimo_local.sql",
                MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
                MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
                AQUI / "0_banco_central_minimo_local.sql",
                AQUI / "0_fila_minimo_local.sql",
                AQUI / "0_relacionamentos_minimo_local.sql",
                RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql"]
        for arq in base:
            s = psql(arq.read_text(encoding="utf-8"))
            if s.returncode != 0:
                print(f"BASE NÃO SUBIU: {arq.name}: {s.stderr.strip()}")
                return 1
        vivos, erros = [], []
        for nome, antes, depois in MUTANTES:
            if original.count(antes) != 1:
                erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
                continue
            s = aplicar(original.replace(antes, depois))
            if s.returncode != 0:
                erros.append(f"{nome}: não aplicou: {s.stderr.strip()[:200]}")
                continue
            r = ensaio()
            if r is None:
                # O ensaio abortou com erro: a regra mutada foi pega.
                print(f"{nome}: morreu, o ensaio abortou: {ultimo_erro[0][:160]}")
                continue
            mortos_em = sorted(k for k, v in r.items() if v != "ok")
            if nome in EQUIVALENTES:
                print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome] if not mortos_em else 'MORREU, revisar a lista de equivalentes'}")
                if mortos_em:
                    erros.append(f"{nome}: equivalente que morreu em {mortos_em}")
                continue
            print(f"{nome}: {'morreu em ' + ', '.join(mortos_em) if mortos_em else 'VIVO'}")
            if not mortos_em:
                vivos.append(nome)
        s = aplicar(original)
        r = ensaio() if s.returncode == 0 else None
        original_ok = r is not None and all(v == "ok" for v in r.values()) and len(r) == CASOS
        print(f"original: {'ok, ' + str(len(r)) + ' de ' + str(CASOS) if original_ok else 'FALHOU ' + str(r)}")
        print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
              f"mortos: {len(MUTANTES) - len(EQUIVALENTES) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original_ok and not vivos and not erros else 1
    finally:
        docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
