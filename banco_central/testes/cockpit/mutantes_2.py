"""Mutantes da cockpit_2 (MOT-477): cada um tira ou afrouxa uma guarda da migração (grant, a conferência de membro, o
security definer, um filtro de LGPD, uma regra da Fila ou a lista do que sai no JSON) e tem de morrer no ensaio 2
(alguma chave do ENSAIO cockpit_2 diferente de "ok", ou o ensaio abortar). Mutante que não aplica (erro de SQL) conta
como erro do mutante, não como morto.
Uso, da raiz do repositório: python -I banco_central/testes/cockpit/mutantes_2.py
Sobe um Postgres 17 descartável (Docker, --rm, jit desligado), aplica uma vez o auth mínimo, a saas_geo_1 a 4, o
banco_central mínimo das duas etapas e o privilégio padrão hostil (como o run_local_2.sh), e, para cada mutante, apaga
o esquema cockpit, tira de novo todo grant do banco_central, aplica a cockpit_1 original e o arquivo da cockpit_2
mutado, e roda o ensaio. No fim aplica o arquivo original e confere que o ensaio volta a dar tudo "ok". Sai 0 só se
todos os mutantes morrerem e o original passar.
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
ARQ = MIG / "20261218000509_cockpit_2_fila_de_hoje.sql"
NOME = f"cockpit2-mutantes-{os.getpid()}"
CASOS = 11

# A cockpit_1 vale de onde estiver: em migracoes/ com data (depois da #122) ou ainda em a_aplicar/.
COCKPIT_1 = next(iter(sorted(MIG.glob("*_cockpit_1_painel_e_atividades.sql"))), MIG / "a_aplicar/cockpit_1_painel_e_atividades.sql")

FIM = "      'tarefas_hubspot', 'falta: HubSpot'));"


def vaza(expr):
    """Mutante que pendura um texto no último rótulo do JSON: só o caso da sentinela (ou do marcador) mata."""
    return FIM, f"      'tarefas_hubspot', 'falta: HubSpot' || coalesce(({expr}), '')));"


# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # grants
    ("sem_revoke_funcao",
     "revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;\n", ""),
    ("anon_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated, anon;"),
    ("service_role_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated, service_role;"),
    ("public_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to public;"),
    ("anon_usage_esquema", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;\n"
     "grant usage on schema cockpit to anon;"),
    ("grant_nas_tabelas", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;\n"
     "grant usage on schema banco_central to authenticated;\n"
     "grant select on table banco_central.pessoas to authenticated;"),
    # a função
    ("funcao_sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("funcao_invoker", "stable\nsecurity definer\nset search_path = ''\nas $f$",
     "stable\nsecurity invoker\nset search_path = ''\nas $f$"),
    ("funcao_sem_search_path", "security definer\nset search_path = ''\nas $f$", "security definer\nas $f$"),
    ("funcao_volatil", "language plpgsql\nstable", "language plpgsql\nvolatile"),
    ("dia_padrao_ontem", "(now() at time zone 'America/Sao_Paulo')::date);",
     "(now() at time zone 'America/Sao_Paulo')::date - 1);"),
    # LGPD
    ("sem_opt_out", "    where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "    where p.excluido_motivo is not null\n"),
    ("sem_excluido_motivo", "    where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "    where coalesce(p.opt_out, false)\n"),
    ("sem_bloqueio_historico", "    where hc.bloqueio is not null),", "    where false),"),
    ("bloqueio_so_descadastro", "    where hc.bloqueio is not null),", "    where hc.bloqueio = 'descadastro'),"),
    ("bloqueio_sem_eliminacao", "    where hc.bloqueio is not null),",
     "    where hc.bloqueio in ('descadastro', 'recusou_comunicacao')),"),
    ("bloqueio_qualquer_historico", "    where hc.bloqueio is not null),", "    where true),"),
    ("sem_filtro_bloqueadas", "      and not exists (select 1 from bloqueadas b where b.pessoa_id = i.pessoa_id)),", "      ),"),
    ("sem_excluido_inscricao", "    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso\n      and c.situacao",
     "    where c.situacao"),
    # regras da Fila
    ("sem_filtro_andamento", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n", ""),
    ("andamento_nulo_entra", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n",
     "      and coalesce(i.andamento, 'Em trabalho') in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n"),
    ("andamento_finalizou_entra", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n",
     "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta', 'Finalizou')\n"),
    ("cadencia_em_pausa_entra", "      and c.situacao = 'em_andamento'\n", "      and c.situacao in ('em_andamento', 'em_pausa')\n"),
    ("cadencia_qualquer", "      and c.situacao = 'em_andamento'\n", "      and true\n"),
    ("toque_qualquer_envio", "and t.envio = 'planejado' and t.enviado_em is not null",
     "and t.envio <> 'enviado' and t.enviado_em is not null"),
    ("toque_excluido_entra", "    where t.excluido_em is null and t.envio = 'planejado'", "    where t.envio = 'planejado'"),
    ("vence_em_utc", "t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date vence_em",
     "t.canal, (t.enviado_em at time zone 'UTC')::date vence_em"),
    ("proximo_mais_novo", "    order by t.inscricao_id, t.enviado_em, t.toque_n nulls last, t.id),",
     "    order by t.inscricao_id, t.enviado_em desc, t.toque_n nulls last, t.id),"),
    ("futuras_entram", "    where pr.vence_em <= v_dia),", "    where true),"),
    ("so_hoje", "    where pr.vence_em <= v_dia),", "    where pr.vence_em = v_dia),"),
    ("atrasada_vira_hoje", "    select i.vence_em = v_dia hoje, jsonb_agg", "    select i.vence_em <= v_dia hoje, jsonb_agg"),
    ("respondeu_qualquer_tipo", "                                                          and r.tipo = 'humana') respondeu",
     "                                                          and true) respondeu"),
    ("respondeu_excluida_conta", "where r.inscricao_id = a.id and r.excluido_em is null\n",
     "where r.inscricao_id = a.id\n"),
    ("ultimo_toque_qualquer_envio", "and t.excluido_em is null and t.envio = 'enviado') ultimo_toque_em",
     "and t.excluido_em is null) ultimo_toque_em"),
    ("ultimo_toque_excluido_conta", "and t.excluido_em is null and t.envio = 'enviado') ultimo_toque_em",
     "and t.envio = 'enviado') ultimo_toque_em"),
    ("sem_canal_vira_nulo", "coalesce(pr.canal, 'sem canal') canal", "pr.canal canal"),
    ("ordem_sem_respondeu", "order by i.respondeu desc, i.vence_em,", "order by i.vence_em,"),
    ("dias_de_atraso_ao_contrario", "v_dia - pr.vence_em dias_de_atraso", "pr.vence_em - v_dia dias_de_atraso"),
    # contato
    ("email_com_adivinhado", "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')",
     "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil', 'extrapolated')"),
    ("email_qualquer_status", "               and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')\n", ""),
    ("email_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status)",
     "array_position(array['verified', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)"),
    ("telefone_qualquer_status", "               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')\n", ""),
    ("telefone_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status)",
     "array_position(array['work_hq', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)"),
    ("email_em_branco_conta",
     "where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null",
     "where ct.pessoa_id = p.id and ct.tipo = 'email'"),
    ("email_vira_telefone", "where ct.pessoa_id = p.id and ct.tipo = 'email' and",
     "where ct.pessoa_id = p.id and ct.tipo = 'telefone' and"),
    ("empresa_da_pessoa_primeiro", "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(nullif(btrim(ep.nome), ''), nullif(btrim(ei.nome), '')) empresa"),
    ("cargo_sem_trim", "nullif(btrim(p.cargo), '') cargo", "p.cargo cargo"),
    ("linkedin_sem_trim", "nullif(btrim(p.linkedin_url), '') linkedin", "p.linkedin_url linkedin"),
    # linha sem dado não vira zero
    ("sem_data_zero", "'data_do_proximo_toque', 'falta: data do próximo toque',", "'data_do_proximo_toque', 0,"),
    # coluna além da lista
    ("vaza_chave_extra", "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin)",
     "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin, 'pessoa', i.inscricao)"),
    ("vaza_hubspot_id", "nullif(btrim(p.linkedin_url), '') linkedin", "coalesce(p.hubspot_id, p.linkedin_url) linkedin"),
    ("vaza_chave_da_pessoa", "nullif(btrim(p.cargo), '') cargo", "coalesce(p.chave || p.cargo, p.cargo) cargo"),
    ("vaza_origem_do_contato", "    (select ct.valor from banco_central.contatos ct\n             where ct.pessoa_id = p.id and ct.tipo = 'email'",
     "    (select ct.valor || coalesce(ct.origem, '') from banco_central.contatos ct\n             where ct.pessoa_id = p.id and ct.tipo = 'email'"),
    ("vaza_dominio_da_empresa", "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(ei.dominio, ei.nome) empresa"),
    ("vaza_resumo_resposta",) + vaza("select string_agg(r.resumo, ',') from banco_central.v_respostas r"),
    ("vaza_texto_toque_suspenso",) + vaza(
        "select string_agg(t.texto, ',') from banco_central.v_toques t where t.envio = 'suspenso'"),
    ("vaza_email_adivinhado",) + vaza(
        "select string_agg(ct.valor, ',') from banco_central.contatos ct where ct.status = 'extrapolated'"),
    ("vaza_email_status_novo",) + vaza(
        "select string_agg(ct.valor, ',') from banco_central.contatos ct where ct.status = 'status_novo'"),
    ("vaza_nome_bloqueada",) + vaza(
        "select string_agg(p.nome, ',') from banco_central.pessoas p where p.opt_out"),
    ("vaza_historico_apollo",) + vaza(
        "select string_agg(hc.id_na_fonte, ',') from banco_central.historico_contatos hc where hc.fonte = 'apollo'"),
    ("vaza_empresa_icp_sim",) + vaza(
        "select string_agg(e.observacoes, ',') from banco_central.empresas e where e.icp = 'sim'"),
    ("vaza_pessoa_imprensa",) + vaza(
        "select string_agg(p.cidade, ',') from banco_central.pessoas p where p.contexto = 'imprensa'"),
    ("vaza_cadencia_planejada",) + vaza(
        "select string_agg(c.nome, ',') from banco_central.v_cadencias c where c.situacao = 'planejada'"),
    ("vaza_fontes_da_pessoa",) + vaza(
        "select string_agg(array_to_string(p.fontes, ','), ',') from banco_central.pessoas p where p.id = 1"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {}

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
    saida = psql((AQUI / "2_fila_do_dia.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO cockpit_2: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def aplicar(sql):
    for parte in (LIMPA, COCKPIT_1.read_text(encoding="utf-8")):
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
