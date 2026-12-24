"""Mutantes da Fila de hoje e do filtro único de LGPD, na cockpit_4 (MOT-499) e na cockpit_6 (MOT-478, a data do próximo
toque; a Fila nasceu na cockpit_2, MOT-477): cada um tira ou afrouxa uma guarda da migração dele (grant, a conferência de
membro, o security definer, um filtro de LGPD ou do "não quero", uma regra da Fila, da data ou do dia útil, a lista do
que sai no JSON, a troca dos Relacionamentos para o filtro único, ou uma guarda da lapide_contem) e tem de morrer em
algum dos quatro ensaios: 2_fila_do_dia.sql, 3_relacionamentos.sql, 4_lapide_contem.sql e 6_data_do_proximo_toque.sql
(alguma chave diferente de "ok", ou o ensaio abortar). Mutante que não aplica (erro de SQL) conta como erro do mutante,
não como morto. A cockpit_6 troca a ler_fila_do_dia inteira: os mutantes da Fila são dela, e os do filtro único, dos
Relacionamentos e da lápide são da cockpit_4.
Uso, da raiz do repositório: python -I banco_central/testes/cockpit/mutantes_2.py
Sobe um Postgres 17 descartável (Docker, --rm, jit desligado) e monta dois bancos-modelo: um até a cockpit_3 e outro até
a cockpit_4 original, cada um com a deriva de grant antes da migração mutada (como o run_local_2.sh). Cada mutante roda
os quatro ensaios num banco copiado do modelo, 4 por vez. No fim confere que as migrações originais dão tudo "ok". Sai 0
só se todos os mutantes morrerem (fora os equivalentes listados, que têm de sobreviver) e o original passar.
--conferir: só confere que cada trecho aparece uma vez na região dele, sem Docker.
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
NOME = f"cockpit4-mutantes-{os.getpid()}"
ENSAIOS = [("2_fila_do_dia.sql", "cockpit_2", 14), ("3_relacionamentos.sql", "cockpit_3", 12),
           ("4_lapide_contem.sql", "cockpit_4", 7), ("6_data_do_proximo_toque.sql", "cockpit_6", 9)]


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


COCKPIT_1 = achar("cockpit_1_painel_e_atividades")
COCKPIT_2 = achar("cockpit_2_fila_de_hoje")
COCKPIT_3 = achar("cockpit_3_relacionamentos")
COCKPIT_4 = achar("cockpit_4_fila_ajustes")
COCKPIT_6 = achar("cockpit_6_data_do_proximo_toque")

# Região de cada mutante: o corpo de uma função, do começo dela até o "$f$;" que a fecha. None = o
# arquivo inteiro da cockpit_4; "c6", o da cockpit_6.
REGIOES = {
    "bloq": "create function cockpit.pessoas_bloqueadas()",
    "fila": "create or replace function cockpit.ler_fila_do_dia",
    "rel": "create or replace function cockpit.ler_relacionamentos",
    "lapide": "create function banco_central.lapide_contem",
    "util": "create function cockpit.dia_util",
    "somar": "create function cockpit.somar_dias_uteis",
    "c6": None,
}
DA_COCKPIT_6 = {"fila", "util", "somar", "c6"}

FIM = "      'tarefas_hubspot', 'falta: HubSpot'));"


def vaza(expr):
    """Mutante que pendura um texto no último rótulo do JSON: só o caso da sentinela (ou do marcador) mata."""
    return FIM, f"      'tarefas_hubspot', 'falta: HubSpot' || coalesce(({expr}), '')));", "fila"


# (nome, trecho original, trecho mutado, região). O trecho original tem de aparecer exatamente uma vez na região.
MUTANTES = [
    # grants da Fila
    ("sem_revoke_funcao",
     "revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;\n", "", "c6"),
    ("rel_sem_revoke_funcao",
     "revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;\n", "", None),
    ("anon_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated, anon;", "c6"),
    ("service_role_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated, service_role;", "c6"),
    ("public_executa", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to public;", "c6"),
    ("anon_usage_esquema", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;\n"
     "grant usage on schema cockpit to anon;", "c6"),
    ("grant_nas_tabelas", "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;",
     "grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;\n"
     "grant usage on schema banco_central to authenticated;\n"
     "grant select on table banco_central.pessoas to authenticated;", "c6"),
    # a função da Fila
    ("funcao_sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", "", "fila"),
    ("funcao_invoker", "stable\nsecurity definer\nset search_path = ''\nas $f$",
     "stable\nsecurity invoker\nset search_path = ''\nas $f$", "fila"),
    ("funcao_sem_search_path", "security definer\nset search_path = ''\nas $f$", "security definer\nas $f$", "fila"),
    ("funcao_volatil", "language plpgsql\nstable", "language plpgsql\nvolatile", "fila"),
    ("dia_padrao_ontem", "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;",
     "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date - 1;", "fila"),
    ("dia_futuro_livre", "v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);",
     "v_dia date := coalesce(p_dia, v_hoje);", "fila"),
    # o filtro único: a função
    ("bloq_definer", "stable\nsecurity invoker\nset search_path = ''", "stable\nsecurity definer\nset search_path = ''",
     "bloq"),
    ("bloq_sem_search_path", "security invoker\nset search_path = ''\nas $f$", "security invoker\nas $f$", "bloq"),
    ("bloq_volatil", "language sql\nstable", "language sql\nvolatile", "bloq"),
    ("bloq_sem_revoke", "revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;\n",
     "", None),
    ("bloq_authenticated_executa",
     "revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;\n",
     "revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;\n"
     "grant execute on function cockpit.pessoas_bloqueadas() to authenticated;\n", None),
    ("bloq_service_role_executa",
     "revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;\n",
     "revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;\n"
     "grant execute on function cockpit.pessoas_bloqueadas() to service_role;\n", None),
    # o filtro único: LGPD
    ("sem_opt_out", "  where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "  where p.excluido_motivo is not null\n", "bloq"),
    ("sem_excluido_motivo", "  where coalesce(p.opt_out, false) or p.excluido_motivo is not null\n",
     "  where coalesce(p.opt_out, false)\n", "bloq"),
    ("sem_bloqueio_historico", "  where hc.bloqueio is not null\n", "  where false\n", "bloq"),
    ("bloqueio_so_descadastro", "  where hc.bloqueio is not null\n", "  where hc.bloqueio = 'descadastro'\n", "bloq"),
    ("bloqueio_sem_eliminacao", "  where hc.bloqueio is not null\n",
     "  where hc.bloqueio in ('descadastro', 'recusou_comunicacao')\n", "bloq"),
    ("bloqueio_sem_recusou", "  where hc.bloqueio is not null\n",
     "  where hc.bloqueio in ('descadastro', 'eliminacao_lgpd')\n", "bloq"),
    ("bloqueio_qualquer_historico", "  where hc.bloqueio is not null\n", "  where true\n", "bloq"),
    ("historico_junta_pela_pessoa", "join banco_central.historico_contatos hc on hc.id = hp.contato_id",
     "join banco_central.historico_contatos hc on hc.id = hp.pessoa_id", "bloq"),
    # o filtro único: "não quero"
    ("sem_nao_quero", "  where x.excluido_em is null and x.interesse = 'nao'\n", "  where false\n", "bloq"),
    # o "não quero" da inscrição sem pessoa ligada (pré-revisão da #147)
    ("nao_sem_pessoa_pela_chave_fora", "  join banco_central.pessoas p on p.chave = i.chave_contato\n",
     "  join banco_central.pessoas p on false\n", "bloq"),
    ("nao_sem_pessoa_outra_inscricao_fora", "  join banco_central.inscricoes o on o.chave_contato = i.chave_contato\n",
     "  join banco_central.inscricoes o on false\n", "bloq"),
    ("nao_sem_pessoa_excluido_conta",
     "  where i.pessoa_id is null and x.excluido_em is null and x.interesse = 'nao'\n",
     "  where i.pessoa_id is null and x.interesse = 'nao'\n", "bloq"),
    ("nao_outra_inscricao_excluido_conta",
     "  where i.pessoa_id is null and o.pessoa_id is not null and x.excluido_em is null and x.interesse = 'nao'\n",
     "  where i.pessoa_id is null and o.pessoa_id is not null and x.interesse = 'nao'\n", "bloq"),
    ("nao_quero_excluido_conta", "  where x.excluido_em is null and x.interesse = 'nao'\n",
     "  where x.interesse = 'nao'\n", "bloq"),
    ("nao_quero_qualquer_interesse", "  where x.excluido_em is null and x.interesse = 'nao'\n",
     "  where x.excluido_em is null and x.interesse is not null\n", "bloq"),
    ("nao_quero_so_inscricao_viva", "select i.pessoa_id from banco_central.inscricoes i",
     "select i.pessoa_id from banco_central.v_inscricoes i", "bloq"),
    # a Fila usa o filtro
    ("sem_filtro_bloqueadas",
     "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),",
     "      ),", "fila"),
    ("filtro_pela_inscricao",
     "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),",
     "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.id)),", "fila"),
    ("sem_excluido_inscricao",
     "    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso\n      and c.situacao",
     "    where c.situacao", "fila"),
    ("ativas_left_join_pessoas", "    join banco_central.pessoas p on p.id = i.pessoa_id\n",
     "    left join banco_central.pessoas p on p.id = i.pessoa_id\n", "fila"),
    # regras da Fila
    ("sem_filtro_andamento", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n", "", "fila"),
    ("andamento_nulo_entra", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n",
     "      and coalesce(i.andamento, 'Em trabalho') in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n", "fila"),
    ("andamento_finalizou_entra", "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')\n",
     "      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta', 'Finalizou')\n", "fila"),
    ("cadencia_em_pausa_entra", "      and c.situacao = 'em_andamento'\n",
     "      and c.situacao in ('em_andamento', 'em_pausa')\n", "fila"),
    ("cadencia_qualquer", "      and c.situacao = 'em_andamento'\n", "      and true\n", "fila"),
    ("toque_qualquer_envio", "and t.envio = 'planejado' and t.enviado_em is not null",
     "and t.envio <> 'enviado' and t.enviado_em is not null", "fila"),
    ("toque_excluido_entra", "    where t.excluido_em is null and t.envio = 'planejado'", "    where t.envio = 'planejado'",
     "fila"),
    ("vence_em_utc", "t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date dia",
     "t.canal, (t.enviado_em at time zone 'UTC')::date dia", "fila"),
    ("proximo_mais_novo", "(t.enviado_em at time zone 'America/Sao_Paulo')::date, t.toque_n nulls last,",
     "(t.enviado_em at time zone 'America/Sao_Paulo')::date desc, t.toque_n nulls last,", "fila"),
    ("desempate_pelo_horario",
     "    order by t.inscricao_id, (t.enviado_em at time zone 'America/Sao_Paulo')::date, t.toque_n nulls last,\n"
     "             t.enviado_em, t.id),",
     "    order by t.inscricao_id, t.enviado_em, t.toque_n nulls last, t.id),", "fila"),
    ("desempate_dia_em_utc", "(t.enviado_em at time zone 'America/Sao_Paulo')::date, t.toque_n nulls last,",
     "(t.enviado_em at time zone 'UTC')::date, t.toque_n nulls last,", "fila"),
    ("desempate_maior_toque", "::date, t.toque_n nulls last,", "::date, t.toque_n desc nulls last,", "fila"),
    ("futuras_entram", "    where pr.vence_em <= v_dia),", "    where true),", "fila"),
    ("so_hoje", "    where pr.vence_em <= v_dia),", "    where pr.vence_em = v_dia),", "fila"),
    ("atrasada_vira_hoje", "    select i.vence_em = v_dia hoje, jsonb_agg", "    select i.vence_em <= v_dia hoje, jsonb_agg",
     "fila"),
    ("respondeu_qualquer_tipo", "                                                          and r.tipo = 'humana') respondeu",
     "                                                          and true) respondeu", "fila"),
    ("respondeu_excluida_conta", "where r.inscricao_id = a.id and r.excluido_em is null\n",
     "where r.inscricao_id = a.id\n", "fila"),
    ("ultimo_toque_qualquer_envio", "and t.excluido_em is null and t.envio = 'enviado') ultimo_toque_em",
     "and t.excluido_em is null) ultimo_toque_em", "fila"),
    ("ultimo_toque_excluido_conta", "and t.excluido_em is null and t.envio = 'enviado') ultimo_toque_em",
     "and t.envio = 'enviado') ultimo_toque_em", "fila"),
    ("sem_canal_vira_nulo", "coalesce(nullif(btrim(pr.canal), ''), 'sem canal') canal", "pr.canal canal", "fila"),
    ("canal_em_branco_passa", "coalesce(nullif(btrim(pr.canal), ''), 'sem canal') canal",
     "coalesce(pr.canal, 'sem canal') canal", "fila"),
    ("ordem_sem_respondeu", "order by i.respondeu desc, i.dias_de_atraso > 30,", "order by i.dias_de_atraso > 30,", "fila"),
    ("ordem_sem_paradas", "i.respondeu desc, i.dias_de_atraso > 30, i.vence_em,", "i.respondeu desc, i.vence_em,", "fila"),
    ("ordem_paradas_primeiro", "i.respondeu desc, i.dias_de_atraso > 30,", "i.respondeu desc, i.dias_de_atraso <= 30,",
     "fila"),
    ("ordem_paradas_antes_de_respondeu", "i.respondeu desc, i.dias_de_atraso > 30,",
     "i.dias_de_atraso > 30, i.respondeu desc,", "fila"),
    ("ordem_parada_em_30", "i.respondeu desc, i.dias_de_atraso > 30,", "i.respondeu desc, i.dias_de_atraso >= 30,", "fila"),
    ("ordem_parada_em_32", "i.respondeu desc, i.dias_de_atraso > 30,", "i.respondeu desc, i.dias_de_atraso > 31,", "fila"),
    ("dias_de_atraso_ao_contrario", "v_dia - pr.vence_em dias_de_atraso", "pr.vence_em - v_dia dias_de_atraso", "fila"),
    # a data do próximo toque (cockpit_6)
    ("envio_em_utc", "max((t.enviado_em at time zone 'America/Sao_Paulo')::date) dia",
     "max((t.enviado_em at time zone 'UTC')::date) dia", "fila"),
    ("envio_primeiro_dia", "max((t.enviado_em at time zone 'America/Sao_Paulo')::date) dia",
     "min((t.enviado_em at time zone 'America/Sao_Paulo')::date) dia", "fila"),
    ("envio_menor_toque", "max(t.toque_n)::int toque_n", "min(t.toque_n)::int toque_n", "fila"),
    ("envio_excluido_conta", "    where t.excluido_em is null and t.envio = 'enviado' and t.enviado_em is not null\n",
     "    where t.envio = 'enviado' and t.enviado_em is not null\n", "fila"),
    ("envio_qualquer", "and t.envio = 'enviado' and t.enviado_em is not null", "and t.enviado_em is not null", "fila"),
    ("planejado_velho_vale", "      and (e.inscricao_id is null\n", "      and (true\n", "fila"),
    ("planejado_sem_envio_nao_vale", "      and (e.inscricao_id is null\n", "      and (false\n", "fila"),
    ("planejado_depois_nao_vale", "::date > e.dia\n", "::date > e.dia + 10000\n", "fila"),
    ("planejado_mesmo_dia_nao_vale", "::date = e.dia and t.toque_n > e.toque_n)", "::date = e.dia and false)", "fila"),
    ("planejado_mesmo_dia_qualquer_toque", "::date = e.dia and t.toque_n > e.toque_n)", "::date = e.dia)", "fila"),
    ("sem_conexao_nao_vale", "           or exists (select 1 from banco_central.v_respostas r\n",
     "           or false and exists (select 1 from banco_central.v_respostas r\n", "fila"),
    ("sem_conexao_de_outro_toque", "where r.toque_id = t.id and r.excluido_em is null and r.tipo = 'registro_time'",
     "where r.inscricao_id = t.inscricao_id and r.excluido_em is null and r.tipo = 'registro_time'", "fila"),
    ("sem_conexao_excluida_vale", "where r.toque_id = t.id and r.excluido_em is null and", "where r.toque_id = t.id and",
     "fila"),
    ("sem_conexao_qualquer_tipo", "r.excluido_em is null and r.tipo = 'registro_time'\n", "r.excluido_em is null\n", "fila"),
    ("sem_conexao_qualquer_anotacao", "and banco_central.texto_sem_conexao(r.resumo)))", "and true))", "fila"),
    ("sem_ordem_canais", "coalesce(nullif(btrim(a.ordem_canais[s.passo]), ''),", "coalesce(null,", "fila"),
    ("ordem_canais_em_branco", "coalesce(nullif(btrim(a.ordem_canais[s.passo]), ''),", "coalesce(a.ordem_canais[s.passo],",
     "fila"),
    ("canal_de_outra_cadencia", "where cp.cadencia_id = a.cadencia_id and cp.toque_n = s.passo and cp.excluido_em is null",
     "where cp.toque_n = s.passo and cp.excluido_em is null", "fila"),
    ("canal_de_copy_excluida", "and cp.toque_n = s.passo and cp.excluido_em is null", "and cp.toque_n = s.passo", "fila"),
    ("canal_do_ultimo_toque", "and cp.toque_n = s.passo and", "and cp.toque_n = e.toque_n and", "fila"),
    ("canal_de_copy_em_branco", "                        and nullif(btrim(cp.canal), '') is not null\n", "", "fila"),
    ("quatro_dias", "between 1 and 60), 5) intervalo", "between 1 and 60), 4) intervalo", "fila"),
    ("dias_ignorado", "where x.n between 1 and 60), 5)", "where false), 5)", "fila"),
    ("dias_sem_minimo", "where x.n between 1 and 60), 5)", "where x.n <= 60), 5)", "fila"),
    ("dias_zero_vale", "where x.n between 1 and 60), 5)", "where x.n between 0 and 60), 5)", "fila"),
    ("dias_sem_maximo", "where x.n between 1 and 60), 5)", "where x.n >= 1), 5)", "fila"),
    ("dias_do_passo_inteiro", "a.dias[s.passo]::int - a.dias[e.toque_n]::int n", "a.dias[s.passo]::int n", "fila"),
    ("sem_fim_de_cadencia", "coalesce(s.passo > coalesce(a.n_toques,", "coalesce(false and s.passo > coalesce(a.n_toques,",
     "fila"),
    ("fim_um_antes", "coalesce(s.passo > coalesce(a.n_toques,", "coalesce(s.passo >= coalesce(a.n_toques,", "fila"),
    ("fim_sem_n_toques", "coalesce(s.passo > coalesce(a.n_toques,", "coalesce(s.passo > coalesce(null,", "fila"),
    ("fim_por_copy_excluida", "where cp.cadencia_id = a.cadencia_id and cp.excluido_em is null)),",
     "where cp.cadencia_id = a.cadencia_id)),", "fila"),
    ("fim_por_copy_de_outra", "where cp.cadencia_id = a.cadencia_id and cp.excluido_em is null)),",
     "where cp.excluido_em is null)),", "fila"),
    ("sem_copy_vira_fim", "                    false) terminou", "                    true) terminou", "fila"),
    ("nao_pula_passo", "                           and t.envio in ('nao_enviado', 'suspenso'))) s",
     "                           and false)) s", "fila"),
    ("nao_pula_nao_enviado", "and t.envio in ('nao_enviado', 'suspenso'))) s", "and t.envio in ('suspenso'))) s", "fila"),
    ("nao_pula_suspenso", "and t.envio in ('nao_enviado', 'suspenso'))) s", "and t.envio in ('nao_enviado'))) s", "fila"),
    ("pula_pelo_excluido", "and t.toque_n = m.n and t.excluido_em is null\n", "and t.toque_n = m.n\n", "fila"),
    ("pula_pelo_de_outra", "where t.inscricao_id = e.inscricao_id and t.toque_n = m.n", "where t.toque_n = m.n", "fila"),
    ("calcula_mesmo_com_planejado",
     "    where not exists (select 1 from planejado pl where pl.inscricao_id = e.inscricao_id)),", "    ),", "fila"),
    ("planejado_fica_no_sabado", "cockpit.somar_dias_uteis(pl.dia, 0) vence_em", "pl.dia vence_em", "fila"),
    ("cinco_dias_corridos", "cockpit.somar_dias_uteis(s.dia, s.intervalo)", "s.dia + s.intervalo", "fila"),
    ("terminada_na_lista", "    from seguinte s where not s.terminou),", "    from seguinte s),", "fila"),
    ("motivo_nenhum_conta_terminada",
     "\n                          and not exists (select 1 from seguinte s where s.inscricao_id = a.id)),", "),", "fila"),
    ("motivo_terminada_conta_todas", "(select count(*) from seguinte s where s.terminou))", "(select count(*) from seguinte s))",
     "fila"),
    # o dia útil
    ("sabado_conta", "extract(isodow from p_dia) < 6", "extract(isodow from p_dia) < 7", "util"),
    ("sexta_nao_conta", "extract(isodow from p_dia) < 6", "extract(isodow from p_dia) < 5", "util"),
    ("sem_moveis", "    and p_dia - v_pascoa not in (-48, -47, -2, 60);", "    ;", "util"),
    ("carnaval_conta", "(-48, -47, -2, 60)", "(-2, 60)", "util"),
    ("cinzas_nao_conta", "(-48, -47, -2, 60)", "(-48, -47, -46, -2, 60)", "util"),
    ("sexta_santa_conta", "(-48, -47, -2, 60)", "(-48, -47, 60)", "util"),
    ("corpus_conta", "(-48, -47, -2, 60)", "(-48, -47, -2)", "util"),
    *[(f"feriado_{d}_conta", lista, lista.replace(f"{d}, " if d != 1225 else ", 1225", "", 1), "util")
      for lista in ["(101, 421, 501, 907, 1012, 1102, 1115, 1120, 1225)"]
      for d in (101, 421, 501, 907, 1012, 1102, 1115, 1120, 1225)],
    ("pascoa_sem_m", "m int := (a + 11 * h + 22 * l) / 451;", "m int := 0;", "util"),
    ("pascoa_sem_bissexto", "2 * (c / 4)", "2 * (c / 5)", "util"),
    ("dia_util_estavel", "immutable", "stable", "util"),
    ("dia_util_definer", "security invoker", "security definer", "util"),
    ("dia_util_sem_revoke", "revoke all on function cockpit.dia_util(date) from public, anon, authenticated, service_role;\n",
     "", "c6"),
    ("somar_sem_revoke",
     "revoke all on function cockpit.somar_dias_uteis(date, integer) from public, anon, authenticated, service_role;\n",
     "", "c6"),
    ("somar_authenticated_executa",
     "revoke all on function cockpit.somar_dias_uteis(date, integer) from public, anon, authenticated, service_role;\n",
     "revoke all on function cockpit.somar_dias_uteis(date, integer) from public, anon, authenticated, service_role;\n"
     "grant execute on function cockpit.somar_dias_uteis(date, integer) to authenticated;\n", "c6"),
    ("somar_definer", "security invoker", "security definer", "somar"),
    ("somar_sem_search_path", "security invoker\nset search_path = ''\n", "security invoker\n", "somar"),
    ("somar_zero_fica", "  while p_dias = 0 and not cockpit.dia_util(v) loop", "  while false loop", "somar"),
    ("somar_ajusta_antes", "  while p_dias = 0 and not", "  while not", "somar"),
    ("somar_corridos", "      exit when cockpit.dia_util(v);", "      exit;", "somar"),
    ("somar_negativo", "p_dias < 0 or", "false or", "somar"),
    ("somar_sem_teto", "or p_dias > 366", "or false", "somar"),
    ("somar_teto_menor", "or p_dias > 366", "or p_dias > 365", "somar"),
    ("somar_nao_strict", "strict\n", "", "somar"),
    # contato
    ("email_com_adivinhado", "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')",
     "and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil', 'extrapolated')", "fila"),
    ("email_qualquer_status", "               and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')\n",
     "", "fila"),
    ("email_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status)",
     "array_position(array['verified', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)", "fila"),
    ("telefone_qualquer_status", "               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')\n",
     "", "fila"),
    ("telefone_ordem_trocada", "array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status)",
     "array_position(array['work_hq', 'mandado_pela_pessoa', 'visto_no_perfil'], ct.status)", "fila"),
    ("email_em_branco_conta",
     "where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null",
     "where ct.pessoa_id = p.id and ct.tipo = 'email'", "fila"),
    ("email_vira_telefone", "where ct.pessoa_id = p.id and ct.tipo = 'email' and",
     "where ct.pessoa_id = p.id and ct.tipo = 'telefone' and", "fila"),
    ("empresa_da_pessoa_primeiro", "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(nullif(btrim(ep.nome), ''), nullif(btrim(ei.nome), '')) empresa", "fila"),
    ("cargo_sem_trim", "nullif(btrim(p.cargo), '') cargo", "p.cargo cargo", "fila"),
    ("linkedin_sem_trim", "nullif(btrim(p.linkedin_url), '') linkedin", "p.linkedin_url linkedin", "fila"),
    # linha sem dado não vira zero
    ("sem_data_zero", "'data_do_proximo_toque', 'falta: data do próximo toque',", "'data_do_proximo_toque', 0,", "fila"),
    # coluna além da lista (texto, data, número)
    ("vaza_chave_extra", "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin)",
     "'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin, 'pessoa', i.inscricao)", "fila"),
    ("vaza_hubspot_id", "nullif(btrim(p.linkedin_url), '') linkedin", "coalesce(p.hubspot_id, p.linkedin_url) linkedin",
     "fila"),
    ("vaza_chave_da_pessoa", "nullif(btrim(p.cargo), '') cargo", "coalesce(p.chave || p.cargo, p.cargo) cargo", "fila"),
    ("vaza_origem_do_contato", "    (select ct.valor from banco_central.contatos ct\n             where ct.pessoa_id = p.id and ct.tipo = 'email'",
     "    (select ct.valor || coalesce(ct.origem, '') from banco_central.contatos ct\n             where ct.pessoa_id = p.id and ct.tipo = 'email'",
     "fila"),
    ("vaza_dominio_da_empresa", "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(ei.dominio, ei.nome) empresa", "fila"),
    ("vaza_visto_em_do_contato", "nullif(btrim(p.cargo), '') cargo",
     "coalesce(nullif(btrim(p.cargo), ''), (select max(ct.visto_em)::text from banco_central.contatos ct "
     "where ct.pessoa_id = p.id)) cargo", "fila"),
    ("vaza_turma_da_pessoa", "nullif(btrim(p.cargo), '') cargo",
     "coalesce(nullif(btrim(p.cargo), ''), p.direito_usp_turma::text) cargo", "fila"),
    ("vaza_funcionarios_da_empresa", "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa",
     "coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) || coalesce(ei.funcionarios::text, '') empresa",
     "fila"),
    ("vaza_booleano_piloto", "nullif(btrim(p.cargo), '') cargo",
     "coalesce(nullif(btrim(p.cargo), ''), case when p.piloto_usp then 'piloto' end) cargo", "fila"),
    ("vaza_resumo_resposta",) + vaza("select string_agg(r.resumo, ',') from banco_central.v_respostas r"),
    ("vaza_texto_toque_suspenso",) + vaza(
        "select string_agg(t.texto, ',') from banco_central.v_toques t where t.envio = 'suspenso'"),
    ("vaza_email_adivinhado",) + vaza(
        "select string_agg(ct.valor, ',') from banco_central.contatos ct where ct.status = 'extrapolated'"),
    ("vaza_email_status_novo",) + vaza(
        "select string_agg(ct.valor, ',') from banco_central.contatos ct where ct.status = 'status_novo'"),
    ("vaza_nome_bloqueada",) + vaza(
        "select string_agg(p.nome, ',') from banco_central.pessoas p where p.opt_out"),
    ("vaza_nome_nao_quero",) + vaza(
        "select string_agg(p.nome, ',') from banco_central.pessoas p where p.id in (select pessoa_id from "
        "cockpit.pessoas_bloqueadas())"),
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
    ("vaza_data_da_resposta",) + vaza(
        "select max(r.recebida_em)::text from banco_central.v_respostas r"),
    # Relacionamentos no filtro único
    ("rel_sem_filtro_bloqueadas",
     "      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = r.pessoa_id)),",
     "      ),", "rel"),
    ("rel_sem_membro", "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", "", "rel"),
    ("rel_dia_futuro_livre", "v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);", "v_dia date := coalesce(p_dia, v_hoje);",
     "rel"),
    ("rel_invoker", "stable\nsecurity definer\nset search_path = ''\nas $f$",
     "stable\nsecurity invoker\nset search_path = ''\nas $f$", "rel"),
    ("rel_anon_executa", "grant execute on function cockpit.ler_relacionamentos(date) to authenticated;",
     "grant execute on function cockpit.ler_relacionamentos(date) to authenticated, anon;", None),
    # a lápide
    ("lapide_authenticated_executa",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n"
     "grant execute on function banco_central.lapide_contem(text[]) to authenticated;\n", None),
    ("lapide_service_role_executa",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n"
     "grant execute on function banco_central.lapide_contem(text[]) to service_role;\n", None),
    ("lapide_sem_revoke",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n", "", None),
    ("lapide_usage_no_esquema",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n",
     "revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;\n"
     "grant usage on schema banco_central to authenticated;\n", None),
    ("lapide_invoker", "volatile\nsecurity definer\nset search_path = ''", "volatile\nsecurity invoker\nset search_path = ''",
     "lapide"),
    ("lapide_sem_search_path", "security definer\nset search_path = ''\nas $f$", "security definer\nas $f$", "lapide"),
    ("lapide_sem_teto", "  if cardinality(chaves) > 1000 then", "  if false then", "lapide"),
    ("lapide_teto_maior", "  if cardinality(chaves) > 1000 then", "  if cardinality(chaves) > 1001 then", "lapide"),
    ("lapide_sem_dimensao", "  if coalesce(array_ndims(chaves), 1) > 1 then", "  if false then", "lapide"),
    ("lapide_ordem_trocada", "    order by u.posicao);", "    order by u.posicao desc);", "lapide"),
    ("lapide_sem_ordem", "    order by u.posicao);", "    order by u.chave);", "lapide"),
    ("lapide_todas_juntas", "banco_central.tem_lapide(array[u.chave])", "banco_central.tem_lapide(chaves)", "lapide"),
    ("lapide_nula_vira_nulo", "    return '{}'::boolean[];", "    return null;", "lapide"),
    # chave que não dá para conferir: nula, nunca false (pré-revisão da #147)
    ("lapide_invalida_vira_false", "               then null\n", "               then false\n", "lapide"),
    ("lapide_formato_livre", "               or not (btrim(u.chave)", "               or false and not (btrim(u.chave)", "lapide"),
    ("lapide_sem_teto_de_tamanho", "length(u.chave) > 400", "length(u.chave) > 100000", "lapide"),
    ("lapide_teto_de_tamanho_maior", "length(u.chave) > 400", "length(u.chave) > 401", "lapide"),
    ("lapide_prefixo_sem_caixa", "btrim(u.chave) ~ '^(apollo|", "btrim(u.chave) ~* '^(apollo|", "lapide"),
    ("lapide_sem_prefixo_email", "~* '^(email|linkedin|nome)", "~* '^(linkedin|nome)", "lapide"),
    ("lapide_prefixo_vazio_passa", "|nome):\\s*\\S'", "|nome):'", "lapide"),
    ("lapide_sem_coalesce", "coalesce(banco_central.tem_lapide(array[u.chave]), false)",
     "banco_central.tem_lapide(array[u.chave])", "lapide"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES: dict[str, str] = {
    "lapide_sem_coalesce": "a tem_lapide (a da lgpd_1 e o substituto do ensaio) nunca devolve nulo: chave nula ou em "
                           "branco sai do chaves_lapide e vira false; o coalesce é só defesa",
}

DERIVA_FILA = "grant execute on function cockpit.ler_fila_do_dia(date) to public, anon, service_role;\n"


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql, banco="postgres"):
    # o limite de tempo mata o mutante que nunca sai do laço (o ensaio aborta)
    return docker("exec", "-i", "-e", "PGOPTIONS=-c statement_timeout=60s", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q", entrada=sql, checar=False)


def regiao(texto, nome):
    """(início, fim) do trecho onde o mutante vale: o corpo de uma função, ou o arquivo inteiro."""
    if nome is None or REGIOES[nome] is None:
        return 0, len(texto)
    i = texto.index(REGIOES[nome])
    return i, texto.index("\n$f$;", i) + len("\n$f$;")


def mutar(texto, antes, depois, nome_regiao):
    i, j = regiao(texto, nome_regiao)
    pedaco = texto[i:j]
    n = pedaco.count(antes)
    if n != 1:
        return None, n
    return texto[:i] + pedaco.replace(antes, depois) + texto[j:], 1


def ensaios(banco):
    """({caso: resultado} dos quatro ensaios juntos, "") ou (None, o erro) se algum abortou sem devolver o JSON."""
    todos = {}
    for arq, rotulo, _ in ENSAIOS:
        saida = psql((AQUI / arq).read_text(encoding="utf-8"), banco)
        m = re.search(rf"ENSAIO {rotulo}: (\{{.*\}})", saida.stdout + saida.stderr)
        if not m:
            return None, f"{arq}: " + " ".join(saida.stderr.split())
        todos.update(json.loads(m.group(1)))
    return todos, ""


def rodar(banco, sql_4, sql_6):
    """Aplica num banco novo e roda os ensaios: (erro ao aplicar, resultado, erro do ensaio). sql_4 None = a original,
    que já está no modelo ate_4."""
    s = psql(f"create database {banco} template {'ate_4' if sql_4 is None else 'ate_3'};")
    try:
        for sql in ([] if sql_4 is None else [sql_4, DERIVA_FILA]) + [sql_6]:
            if s.returncode == 0:
                s = psql(sql, banco)
        if s.returncode != 0:
            return s.stderr.strip()[:200] or "erro sem texto", None, ""
        return ("", *ensaios(banco))
    finally:
        psql(f"drop database if exists {banco} (force);")


def do_mutante(m):
    """O arquivo que o mutante muda."""
    return COCKPIT_6 if m[3] in DA_COCKPIT_6 else COCKPIT_4


def conferir():
    nomes = [m[0] for m in MUTANTES]
    erros = [f"nome repetido: {x}" for x in set(nomes) if nomes.count(x) > 1]
    for m in MUTANTES:
        nome, antes, depois, reg = m
        if antes == depois:
            erros.append(f"{nome}: o mutado é igual ao original")
        _, n = mutar(do_mutante(m).read_text(encoding="utf-8"), antes, depois, reg)
        if n != 1:
            erros.append(f"{nome}: trecho aparece {n} vezes na região {reg}")
    erros += [f"equivalente sem mutante: {x}" for x in EQUIVALENTES if x not in nomes]
    return erros


def modelos():
    """Os dois bancos-modelo; devolve o erro, ou ''."""
    passos = [("postgres", "create database ate_3;")]
    passos += [("ate_3", arq.read_text(encoding="utf-8")) for arq in (
        RAIZ / "banco_central/testes/saas_geo/0_auth_minimo_local.sql",
        MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
        MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
        MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql",
        MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql",
        AQUI / "0_banco_central_minimo_local.sql", AQUI / "0_fila_minimo_local.sql",
        AQUI / "0_relacionamentos_minimo_local.sql", AQUI / "0_lapide_minimo_local.sql",
        AQUI / "0_sem_conexao_minimo_local.sql",
        RAIZ / "banco_central/testes/saas_clipping/0_privilegio_padrao_hostil.sql",
        COCKPIT_1, COCKPIT_2, COCKPIT_3, AQUI / "0_deriva_de_grant.sql")]
    passos += [("postgres", "create database ate_4 template ate_3;"),
               ("ate_4", COCKPIT_4.read_text(encoding="utf-8")), ("ate_4", DERIVA_FILA)]
    for banco, sql in passos:
        s = psql(sql, banco)
        if s.returncode != 0:
            return f"{banco}: {sql[:80]!r}: {s.stderr.strip()}"
    return ""


def main():
    erros = conferir()
    if erros or "--conferir" in sys.argv:
        print(f"mutantes: {len(MUTANTES)}; erros de trecho: {erros or 0}")
        return 1 if erros else 0
    total = sum(n for _, _, n in ENSAIOS)
    original_4, original_6 = COCKPIT_4.read_text(encoding="utf-8"), COCKPIT_6.read_text(encoding="utf-8")
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
           "-c", "jit=off", "-c", "fsync=off")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        falha = modelos()
        if falha:
            print(f"BASE NÃO SUBIU: {falha}")
            return 1

        def um(item):
            i, m = item
            if m is None:
                return rodar(f"m_{i}", original_4, original_6)
            mutado, _ = mutar(do_mutante(m).read_text(encoding="utf-8"), *m[1:])
            return rodar(f"m_{i}", None, mutado) if do_mutante(m) == COCKPIT_6 else rodar(f"m_{i}", mutado, original_6)

        with ThreadPoolExecutor(4) as fila:
            resultados = list(fila.map(um, enumerate([*MUTANTES, None])))
        vivos = []
        for (nome, *_), (falha, r, abortou) in zip(MUTANTES, resultados):
            if falha:
                erros.append(f"{nome}: não aplicou: {falha}")
                continue
            # um ensaio que abortou com erro pegou a regra mutada
            mortos_em = sorted(k for k, v in r.items() if v != "ok") if r is not None else [f"ensaio abortou: {abortou[:160]}"]
            if nome in EQUIVALENTES:
                print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome] if not mortos_em else 'MORREU, revisar a lista de equivalentes'}")
                if mortos_em:
                    erros.append(f"{nome}: equivalente que morreu em {mortos_em}")
                continue
            print(f"{nome}: {'morreu em ' + ', '.join(mortos_em) if mortos_em else 'VIVO'}")
            if not mortos_em:
                vivos.append(nome)
        falha, r, abortou = resultados[-1]
        original_ok = not falha and r is not None and all(v == "ok" for v in r.values()) and len(r) == total
        print(f"original: {'ok, ' + str(len(r)) + ' de ' + str(total) if original_ok else f'FALHOU {falha} {r} {abortou[:300]}'}")
        print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
              f"mortos: {len(MUTANTES) - len(EQUIVALENTES) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original_ok and not vivos and not erros else 1
    finally:
        docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
