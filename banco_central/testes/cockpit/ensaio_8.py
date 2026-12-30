"""Ensaio e mutantes da cockpit_8 (MOT-510, escrever nos Relacionamentos) num Postgres 17 descartável (Docker, --rm), sem
tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit/ensaio_8.py             # os casos, as corridas e as travas da aplicação
  python -I banco_central/testes/cockpit/ensaio_8.py mutantes    # e cada mutante, que tem de morrer em algum caso
  python -I banco_central/testes/cockpit/ensaio_8.py mutantes <nome> <nome>    # só os mutantes com esses nomes
Monta a cadeia inteira de migrações com o testes/s01/roda.sh (sem a cockpit_8 e sem as saas_clipping_* e as
saas_eventos_*, que o Cockpit não usa), põe o pior caso de privilégio padrão e, em cópias desse banco, 4 ao mesmo tempo, aplica a migração e roda:
  - 8_escrever_nos_relacionamentos.sql, numa sessão só;
  - x1: duas edições da mesma versão ao mesmo tempo: a segunda espera a primeira, recebe PT409 e não sobrescreve;
  - x2: a exclusão por LGPD começa com uma conversa gravada e não confirmada: espera, e apaga a conversa e a trilha dela;
  - x3: a conversa e a edição chegam com a exclusão por LGPD em andamento: esperam, são recusadas e nada fica;
  - x4: a edição chega com o opt-out gravado e não confirmado: espera e é recusada;
  - x5: a mesma conversa mandada duas vezes ao mesmo tempo vira uma linha só;
  - x6: o relacionamento muda de pessoa enquanto a conversa espera: ela é recusada, e a tentativa seguinte entra.
Nas corridas, uma sessão espera pelo estado da outra (pg_stat_activity e uma trava consultiva), nunca pelo relógio.
As travas da migração: já aplicada (t1), sem a cockpit_7 (t2), outro dono (t3) e sem o gatilho de versão (t4).
E c1: tirando o campo novo, o corpo da ler_relacionamentos é, letra por letra, o da cockpit_7 (que o ensaio_7.py cobre).
MIGRACAO=<arquivo> troca a migração ensaiada. CONTAINER=<nome> monta a cadeia num container com esse nome e o deixa de pé, e
a rodada seguinte com o mesmo nome o reaproveita (a cadeia é a parte lenta); no fim, docker rm -fv <nome>. Sai 0 só com tudo certo.
"""

import io
import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
FIXO = os.environ.get("CONTAINER")
NOME = FIXO or f"cockpit8-ensaio-{os.getpid()}"
CASOS = "a1 a2 a3 b1 b2 b3 b4 b5 b6 b7 b8 b9 g1 g2 g3 g4 g5 g6 g7 g8 i1 i2 i3 i4 l1 u1 x1 x2 x3 x4 x5 x6".split()


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


SQL = pathlib.Path(os.environ.get("MIGRACAO") or achar("cockpit_8_escrever_nos_relacionamentos")).read_text(encoding="utf-8")
SQL_7 = achar("cockpit_7_nao_quero_da_inscricao").read_text(encoding="utf-8")
LER = "create or replace function cockpit.ler_relacionamentos("
REGIOES = {"trava": "create function cockpit.travar_relacionamento(", "gravar": "create function cockpit.gravar_relacionamento(",
           "conversa": "create function cockpit.registrar_interacao(", "ler": LER, None: None}

# A cópia da leitura de antes, para o caso l1
LER_ANTES = """do $g$ begin
  execute replace(pg_get_functiondef('cockpit.ler_relacionamentos(date)'::regprocedure), 'FUNCTION cockpit.ler_relacionamentos', 'FUNCTION public.ler_antes');
end $g$;
"""
# As duas sessões de cada corrida. SEGUREI: avisa, de dentro da transação aberta, que já gravou. ATE_ESPERAR: só segue
# quando a outra sessão estiver parada numa trava. QUANDO_SEGURAR: começa depois do aviso.
APOIO = """
create procedure public.esperar(q text) language plpgsql as $$
declare ok boolean;
begin
  for i in 1 .. 400 loop
    perform pg_stat_clear_snapshot();  -- sem isto, a pg_stat_activity fica congelada dentro da transação
    execute q into ok;
    if ok then return; end if;
    perform pg_sleep(0.02);
  end loop;
  raise exception 'a outra sessão não chegou: %', q;
end $$;
create table public.saidas (corrida text, sessao text, v text);
"""
SEGUREI = "select pg_advisory_lock({n}) \\g /dev/null\n"
QUANDO_SEGURAR = ("call public.esperar($q$select exists (select 1 from pg_locks where locktype = 'advisory' and objid = {n} and granted "
                  "and database = (select oid from pg_database where datname = current_database()))$q$);\n")
ATE_ESPERAR = ("call public.esperar($q$select exists (select 1 from pg_stat_activity where datname = current_database() "
               "and wait_event_type = 'Lock')$q$);\n")


def corrida(n, a, b):
    """(sql da sessão A, sql da B): A faz a parte dela e só confirma quando a B está esperando."""
    guarda = "insert into public.saidas values ('x{}', '{}', {});\n"
    return ("begin;\n" + "".join(guarda.format(n, "a", x) for x in a) + SEGUREI.format(n=n) + ATE_ESPERAR + "commit;\n",
            QUANDO_SEGURAR.format(n=n) + "".join(guarda.format(n, "b", x) for x in b))


def pessoa(k):
    return f"(select id from banco_central.pessoas where chave = 'linkedin:esc-{k}')"


APAGAR = "(select banco_central.apagar_pessoa_lgpd({}, 'pedido', 'teste') ->> 'pessoas')"
MESMA = "public.como({}, format('select cockpit.gravar_relacionamento(%s, 1, ''retomar'', %L, null, null, null, null)', public.rel('corrida'), {}))"
CORRIDAS = [
    corrida(1, [MESMA.format("public.um()", "'edição A'")], [MESMA.format("public.dois()", "'edição B'")]),
    corrida(2, ["public.conversar(public.um(), 'apagada', 'conversa no meio da exclusão')", "public.gravar(public.um(), 'apagada', 'passo no meio da exclusão')"],
            [APAGAR.format(pessoa("apagada"))]),
    corrida(3, [APAGAR.format(pessoa("apagada2"))], ["public.como(public.um(), 'select cockpit.registrar_interacao(' || (select id2 from public.alvo) || ', ''2026-12-01'', ''email'', ''conversa depois da exclusão'')')",
                                                    "public.como(public.um(), 'select cockpit.gravar_relacionamento(' || (select id2 from public.alvo) || ', 0, ''retomar'', ''passo depois da exclusão'', null, null, null, null)')"]),
    corrida(4, ["(select public.marcar_opt_out('linkedin:esc-saiu'))"], ["public.gravar(public.um(), 'saiu', 'passo depois do opt-out')"]),
    corrida(5, ["public.conversar(public.um(), 'clique', 'clique duplo')"], ["public.conversar(public.um(), 'clique', 'clique duplo')"]),
    corrida(6, ["(select public.trocar_pessoa())"], ["public.conversar(public.um(), 'trocada', 'conversa durante a troca')", "public.conversar(public.um(), 'trocada', 'conversa refeita')"]),
]
PREPARO_X = APOIO + """
create table public.alvo as select public.rel('apagada') id1, public.rel('apagada2') id2;
create function public.marcar_opt_out(k text) returns text language sql as $$ update banco_central.pessoas set opt_out = true where chave = k returning 'opt-out' $$;
insert into banco_central.pessoas (chave, nome, empresa_id)
select 'linkedin:esc-' || k, 'Pessoa Teste ' || k, (select id from banco_central.empresas where chave = 'linkedin:empresa-esc') from unnest(array['trocada', 'nova']) k;
insert into banco_central.relacionamentos (pessoa_id, empresa_id, estrategia_id, situacao, motivo_abertura, fonte, fonte_ref)
select p.id, p.empresa_id, (select id from banco_central.estrategias where codigo = 'E-ESC'), 'retomar', 'pediu_material', 'carga de teste', 'trocada'
from banco_central.pessoas p where p.chave = 'linkedin:esc-trocada';
create function public.trocar_pessoa() returns text language sql as $$ update banco_central.relacionamentos
  set pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:esc-nova') where fonte_ref = 'trocada' returning 'trocou' $$;
"""
FIM_X = """
do $$
declare r jsonb := '{}'; s jsonb; n int;
begin
  select jsonb_object_agg(corrida || sessao, v) into s from (select corrida, sessao, string_agg(v, ' // ') v from public.saidas group by 1, 2) z;
  r := r || jsonb_build_object('x1', case when s ->> 'x1a' = '2' and s ->> 'x1b' like 'PT409|%'
         and (select proximo_passo || versao || atualizado_por from banco_central.relacionamentos where fonte_ref = 'corrida') = 'edição A2qualificadora.um@motim.cc'
         and not exists (select 1 from banco_central.auditoria where depois::text like '%edição B%') then 'ok' else 'FALHOU ' || coalesce(s ->> 'x1a', '-') || ' ' || coalesce(s ->> 'x1b', '-') end);
  select count(*) into n from banco_central.auditoria where antes::text || coalesce(depois::text, '') like '%no meio da exclusão%' or depois::text like '%no meio da exclusão%';
  r := r || jsonb_build_object('x2', case when s ->> 'x2a' ~ '^[0-9]+ // [0-9]+$' and s ->> 'x2b' = '1' and n = 0
         and not exists (select 1 from banco_central.relacionamentos where id = (select id1 from public.alvo))
         and not exists (select 1 from banco_central.relacionamento_interacoes where relacionamento_id = (select id1 from public.alvo))
         then 'ok' else 'FALHOU trilha ' || n || ' ' || coalesce(s ->> 'x2a', '-') || ' ' || coalesce(s ->> 'x2b', '-') end);
  select count(*) into n from banco_central.auditoria where depois::text like '%depois da exclusão%';
  r := r || jsonb_build_object('x3', case when s ->> 'x3a' = '1' and s ->> 'x3b' ~ '^P0002.* // P0002' and n = 0
         and not exists (select 1 from banco_central.relacionamento_interacoes where relacionamento_id = (select id2 from public.alvo))
         then 'ok' else 'FALHOU trilha ' || n || ' ' || coalesce(s ->> 'x3a', '-') || ' ' || coalesce(s ->> 'x3b', '-') end);
  r := r || jsonb_build_object('x4', case when s ->> 'x4a' = 'opt-out' and s ->> 'x4b' like 'P0002|%' and public.versao('saiu') = 0
         then 'ok' else 'FALHOU ' || coalesce(s ->> 'x4a', '-') || ' ' || coalesce(s ->> 'x4b', '-') end);
  select count(*) into n from banco_central.relacionamento_interacoes where resumo = 'clique duplo';
  r := r || jsonb_build_object('x5', case when s ->> 'x5a' ~ '^[0-9]+$' and s ->> 'x5a' = s ->> 'x5b' and n = 1
         then 'ok' else 'FALHOU ' || n || ' linhas ' || coalesce(s ->> 'x5a', '-') || ' ' || coalesce(s ->> 'x5b', '-') end);
  select count(*) into n from banco_central.relacionamento_interacoes where relacionamento_id = public.rel('trocada');
  r := r || jsonb_build_object('x6', case when s ->> 'x6a' = 'trocou' and s ->> 'x6b' ~ '^P0002.* // [0-9]+$' and n = 1
         and not exists (select 1 from banco_central.auditoria where depois::text like '%conversa durante a troca%')
         then 'ok' else 'FALHOU ' || n || ' conversas ' || coalesce(s ->> 'x6a', '-') || ' ' || coalesce(s ->> 'x6b', '-') end);
  raise notice 'ENSAIO corridas: %', r;
end $$;
"""

# (nome, região, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez na região.
MEMBRO = "  if not coalesce((select saas.e_membro()), false) then\n    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';\n  end if;\n"
TRAVA_G, TRAVA_C = "  perform cockpit.travar_relacionamento(p_id);\n", "  v_quem := cockpit.travar_relacionamento(p_id);\n"
SEM_BLOQ = "exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = p_id)"
EMAIL = "  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());\n"
SET_USUARIO = "set_config('app.usuario', v_email, true)"
WHERE = "where r.id = p_id and r.versao = p_versao"
DATAS = ("p_retomar_em not between '2020-01-01' and '2099-12-31'", "p_retomar_mes not between '2020-01-01' and '2099-12-31'")
LIMPA = "nullif(btrim({}, E' \\t\\r\\n'), '')"
G, C, T = "gravar", "conversa", "trava"
ASSIN = {"gravar": "gravar_relacionamento(bigint, integer, text, text, text, text, date, date)",
         "conversa": "registrar_interacao(bigint, date, text, text)", "trava": "travar_relacionamento(bigint)"}
MUTANTES = [
    ("t_sem_bloqueio", T, f"not found or {SEM_BLOQ}", "not found"),
    ("t_bloqueio_so_da_pessoa", T, SEM_BLOQ, "exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = v_pessoa)"),
    ("t_bloqueio_de_qualquer_um", T, " b where b.relacionamento_id = p_id)", " b)"),
    ("t_pessoa_sem_trava", T, "p.id = v_pessoa for share", "p.id = v_pessoa"),
    ("t_pessoa_key_share", T, "p.id = v_pessoa for share", "p.id = v_pessoa for key share"),
    ("t_rel_sem_trava", T, "r.excluido_em is null for update", "r.excluido_em is null"),
    ("t_rel_for_share", T, "r.excluido_em is null for update", "r.excluido_em is null for share"),
    ("t_excluido_passa", T, "r.pessoa_id = v_pessoa and r.excluido_em is null for update", "r.pessoa_id = v_pessoa for update"),
    ("t_pessoa_trocada_passa", T, "r.id = p_id and r.pessoa_id = v_pessoa and", "r.id = p_id and"),
    ("t_inexistente_passa", T, f"if not found or {SEM_BLOQ}", f"if {SEM_BLOQ}"),
    ("t_bloqueio_antes_da_trava", T, "  select r.pessoa_id into v_pessoa", f"  if {SEM_BLOQ} then raise exception 'cockpit: este relacionamento não está mais disponível' using errcode = 'P0002'; end if;\n  select r.pessoa_id into v_pessoa",
     f"if not found or {SEM_BLOQ}", "if not found"),
    ("t_email_como_esta", T, "lower(u.email)", "u.email"),
    ("t_email_do_jwt", T, EMAIL, "  v_email := lower(auth.jwt() ->> 'email');\n"),
    ("t_sem_app_usuario", T, SET_USUARIO + ", ", ""),
    ("t_app_usuario_so_se_vazio", T, SET_USUARIO, "set_config('app.usuario', coalesce(nullif(current_setting('app.usuario', true), ''), v_email), true)"),
    ("t_sem_origem", T, ", set_config('app.origem', 'cockpit', true)", ""),
    ("t_erro_diz_o_motivo", T, "este relacionamento não está mais disponível' using", "este relacionamento não está mais disponível' using detail = case when found then 'bloqueado' else '' end,"),
    ("t_definer", T, "security invoker", "security definer"),
    ("t_estavel", T, "volatile\nsecurity", "stable\nsecurity"),
    ("t_sem_search_path", T, "security invoker\nset search_path = ''\n", "security invoker\n"),
    ("g_sem_membro", G, MEMBRO, ""), ("c_sem_membro", C, MEMBRO, ""),
    ("g_membro_sem_coalesce", G, "if not coalesce((select saas.e_membro()), false) then", "if not (select nullif(saas.e_membro(), false)) then"),
    ("c_membro_sem_coalesce", C, "if not coalesce((select saas.e_membro()), false) then", "if not (select nullif(saas.e_membro(), false)) then"),
    ("g_membro_depois", G, MEMBRO, "", "\n  perform cockpit.travar_relacionamento(p_id);\n", "\n" + MEMBRO + TRAVA_G),
    ("c_membro_depois", C, MEMBRO, "", "\n" + TRAVA_C, "\n" + MEMBRO + TRAVA_C),
    ("g_sem_guarda", G, TRAVA_G, ""),
    ("c_sem_guarda", C, TRAVA_C, "  select lower(u.email) into v_quem from auth.users u where u.id = auth.uid();\n"),
    ("g_sem_versao", G, WHERE, "where r.id = p_id"),
    ("g_versao_menor_ou_igual", G, WHERE, "where r.id = p_id and r.versao <= p_versao"),
    ("g_versao_maior_ou_igual", G, WHERE, "where r.id = p_id and r.versao >= p_versao"),
    ("g_versao_nula_passa", G, WHERE, "where r.id = p_id and r.versao = coalesce(p_versao, r.versao)"),
    ("g_todas_as_linhas", G, WHERE, "where r.versao = p_versao"),
    ("g_versao_velha_calada", G, "  if not found then\n    raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';\n  end if;\n", ""),
    ("g_versao_outro_codigo", G, "'PT409'", "'40001'"),
    ("g_devolve_a_velha", G, "return v_versao;", "return p_versao;"),
    ("g_situacao_livre", G, "p_situacao is null or p_situacao not in ('retomar', 'com_vendas', 'historico', 'concluido')", "false"),
    ("g_situacao_nula", G, "p_situacao is null or ", ""),
    ("g_situacao_sem_concluido", G, "'historico', 'concluido')", "'historico')"),
    ("g_limite_passo", G, "length(v_passo) > 2000", "false"), ("g_limite_prometido", G, "length(v_prometido) > 2000", "false"),
    ("g_limite_dono", G, "length(v_dono) > 200 ", "false "),
    ("g_limite_passo_menor", G, "length(v_passo) > 2000", "length(v_passo) >= 2000"),
    ("g_limite_prometido_menor", G, "length(v_prometido) > 2000", "length(v_prometido) >= 2000"),
    ("g_limite_dono_menor", G, "length(v_dono) > 200 ", "length(v_dono) >= 200 "),
    ("g_limite_em_bytes", G, "length(v_passo) > 2000", "octet_length(v_passo) > 2000"),
    ("g_dia_e_mes", G, "p_retomar_em is not null and p_retomar_mes is not null", "false"),
    ("g_dia_sem_limite", G, DATAS[0], "false"), ("g_mes_sem_limite", G, DATAS[1], "false"),
    ("g_dia_desde_2021", G, DATAS[0], DATAS[0].replace("2020", "2021")), ("g_mes_ate_2098", G, DATAS[1], DATAS[1].replace("2099", "2098")),
    ("g_mes_qualquer_dia", G, "p_retomar_mes <> date_trunc('month', p_retomar_mes)::date", "false"),
    ("g_erro_com_o_texto", G, "raise exception 'cockpit: texto longo demais'", "raise exception 'cockpit: texto longo demais: %', p_proximo_passo"),
    ("g_erro_com_a_situacao", G, "raise exception 'cockpit: situação fora da lista'", "raise exception 'cockpit: situação % fora da lista', p_situacao"),
    ("g_conflito_com_o_texto", G, "gravou antes; recarregue' using", "gravou antes; recarregue' using detail = p_proximo_passo,"),
    *((f"g_sem_{c}", G, de, para) for c, de, para in (
        ("situacao", "set situacao = p_situacao, ", "set "), ("passo", "proximo_passo = v_passo, ", ""), ("prometido", "prometido = v_prometido, ", ""),
        ("dono", ", responsavel = v_dono", ""), ("dia", "retomar_em = p_retomar_em, ", ""), ("mes", ", retomar_mes = p_retomar_mes", ""))),
    ("g_nulo_mantem_passo", G, "proximo_passo = v_passo", "proximo_passo = coalesce(v_passo, r.proximo_passo)"),
    ("g_nulo_mantem_prometido", G, "prometido = v_prometido", "prometido = coalesce(v_prometido, r.prometido)"),
    ("g_nulo_mantem_dono", G, "responsavel = v_dono", "responsavel = coalesce(v_dono, r.responsavel)"),
    ("g_nulo_mantem_dia", G, "retomar_em = p_retomar_em", "retomar_em = coalesce(p_retomar_em, r.retomar_em)"),
    ("g_troca_passo_e_prometido", G, "proximo_passo = v_passo, prometido = v_prometido", "proximo_passo = v_prometido, prometido = v_passo"),
    ("g_muda_contexto", G, "set situacao = p_situacao", "set contexto = null, situacao = p_situacao"),
    ("g_muda_fonte", G, "set situacao = p_situacao", "set fonte = 'cockpit', situacao = p_situacao"),
    *((f"g_{n}_sem_aparar", G, LIMPA.format(p), p) for n, p in (("passo", "p_proximo_passo"), ("prometido", "p_prometido"), ("dono", "p_responsavel"))),
    ("g_passo_apara_so_espaco", G, LIMPA.format("p_proximo_passo"), "nullif(btrim(p_proximo_passo), '')"),
    ("g_prometido_apara_so_espaco", G, LIMPA.format("p_prometido"), "nullif(btrim(p_prometido), '')"),
    ("c_canal_livre", C, "p_canal is null or p_canal not in ('linkedin', 'email', 'whatsapp', 'reuniao', 'telefone')", "false"),
    ("c_canal_nulo", C, "p_canal is null or ", ""), ("c_canal_sem_telefone", C, "'reuniao', 'telefone')", "'reuniao')"),
    ("c_resumo_vazio", C, "v_resumo is null or ", ""), ("c_resumo_sem_limite", C, " or length(v_resumo) > 4000", ""),
    ("c_resumo_limite_menor", C, "length(v_resumo) > 4000", "length(v_resumo) >= 4000"),
    ("c_resumo_apara_so_espaco", C, LIMPA.format("p_resumo"), "nullif(btrim(p_resumo), '')"),
    ("c_erro_com_o_resumo", C, "de 1 a 4000 caracteres' using", "de 1 a 4000 caracteres' using detail = left(p_resumo, 50),"),
    ("c_dia_nulo", C, "p_dia is null or ", ""), ("c_dia_futuro", C, "and v_hoje then", "and v_hoje + 1 then"),
    ("c_dia_antigo", C, "not between '2020-01-01'", "not between '2019-01-01'"), ("c_dia_sem_limite", C, "p_dia is null or p_dia not between '2020-01-01' and v_hoje", "p_dia > v_hoje"),
    ("c_hoje_em_utc", C, "(now() at time zone 'America/Sao_Paulo')::date;", "((now() + interval '1 day') at time zone 'America/Sao_Paulo')::date;"),
    ("c_sempre_agora", C, "case when p_dia = v_hoje then now() else (p_dia + time '12:00') at time zone 'America/Sao_Paulo' end", "now()"),
    ("c_hoje_ao_meio_dia", C, "case when p_dia = v_hoje then now() else (p_dia + time '12:00') at time zone 'America/Sao_Paulo' end", "(p_dia + time '12:00') at time zone 'America/Sao_Paulo'"),
    ("c_meia_noite_utc", C, "(p_dia + time '12:00') at time zone 'America/Sao_Paulo' end", "p_dia::timestamp at time zone 'UTC' end"),
    ("c_sem_quem", C, "p_canal, v_quem, v_resumo", "p_canal, null, v_resumo"), ("c_sem_fonte", C, "v_resumo, 'cockpit')", "v_resumo, null)"),
    ("c_repete", C, "  if v_id is null then\n", "  if true then\n"),
    ("c_dedup_excluida", C, " and h.excluido_em is null", ""), ("c_dedup_de_outro", C, " and h.quem = v_quem", ""),
    ("c_dedup_outro_canal", C, " and h.canal = p_canal", ""), ("c_dedup_outro_resumo", C, "\n    and h.resumo = v_resumo and ", "\n    and "),
    ("c_dedup_outro_dia", C, " and (h.em at time zone 'America/Sao_Paulo')::date = p_dia", ""),
    ("c_dedup_outro_relacionamento", C, "h.relacionamento_id = p_id and ", ""),
    ("l_sem_versao", "ler", "'versao_do_registro', i.versao, ", ""), ("l_versao_fixa", "ler", "'versao_do_registro', i.versao", "'versao_do_registro', 0"),
    ("l_versao_texto", "ler", "'versao_do_registro', i.versao", "'versao_do_registro', i.versao::text"),
    *((f"{r[0]}_invoker", r, "security definer", "security invoker") for r in (G, C)),
    *((f"{r[0]}_sem_search_path", r, "security definer\nset search_path = ''\n", "security definer\n") for r in (G, C)),
    *((f"{r[0]}_{p}_executa", None, "FIM", f"\ngrant execute on function cockpit.{ASSIN[r]} to {p};\n")
      for r in (G, C, T) for p in ("anon", "service_role", "public")),
    # sem o revoke, vale o privilégio padrão hostil que o ensaio põe no banco
    *((f"{n}_sem_revoke", None, f"revoke all on function cockpit.{f}{q}from public, anon, authenticated, service_role;\n", "")
      for n, f, q in (("g", ASSIN[G], "\n  "), ("c", ASSIN[C], " "), ("t", ASSIN[T], " "), ("l", "ler_relacionamentos(date)", " "))),
    ("t_authenticated_executa", None, "FIM", "\ngrant execute on function cockpit.travar_relacionamento(bigint) to authenticated;\n"),
]
EQUIVALENTES = {}


def mutar(m):
    """(sql mutado, erro). Cada par (de, para) é trocado uma vez, dentro da região."""
    _, reg, *trocas = m
    i, j = 0, len(SQL)
    if REGIOES[reg]:
        i = SQL.index(REGIOES[reg])
        j = SQL.index("\n$f$;", i) + len("\n$f$;")
    corpo = SQL[i:j]
    for de, para in zip(trocas[::2], trocas[1::2]):
        if de == "FIM":
            corpo += para
            continue
        if corpo.count(de) != 1 or de == para:
            return None, f"o trecho aparece {corpo.count(de)} vezes: {de[:60]!r}"
        corpo = corpo.replace(de, para)
    return SQL[:i] + corpo + SQL[j:], ""


def docker(*args, entrada=None, checar=True):
    if isinstance(entrada, str):
        entrada = entrada.encode("utf-8")
    r = subprocess.run(["docker", *args], input=entrada, capture_output=True, check=False)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    if checar and r.returncode != 0:
        raise RuntimeError(f"docker {args[0]} saiu {r.returncode}: {r.stderr[-2000:]} {r.stdout[-2000:]}")
    return r


def tar(arqs):
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for nome, texto in arqs.items():
            dado = texto if isinstance(texto, bytes) else texto.encode("utf-8")
            info = tarfile.TarInfo(nome)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def arvore():
    """A pasta banco_central com LF, sem os casos do S01, sem a cockpit_8 em diante e sem as saas_clipping_* nem as saas_eventos_*, que precisam delas."""
    arqs = {}
    for f in sorted((RAIZ / "banco_central").rglob("*")):
        rel = f.relative_to(RAIZ).as_posix()
        if not f.is_file() or f.suffix not in (".sql", ".sh") or re.search(r"testes/s01/[1-9]\d*_|migracoes/.*(saas_clipping_|saas_eventos_|cockpit_([89]|11|12)_)", rel):
            continue
        arqs["w/" + rel] = f.read_bytes().replace(b"\r\n", b"\n")
    return tar(arqs)


def subir():
    if FIXO and docker("exec", NOME, "test", "-f", "/pronto", checar=False).returncode == 0:
        docker("exec", NOME, "rm", "-rf", "/b", "/e")
        return
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "postgres:17", "-c", "jit=off", "-c", "fsync=off")
    for _ in range(120):
        s = docker("logs", NOME, checar=False)
        if "init process complete" in s.stdout + s.stderr and docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
            break
        time.sleep(1)
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=arvore())
    r = docker("exec", "-e", "PSQL=psql -U postgres", "-e", "MANTER=1", NOME, "bash", "/w/banco_central/testes/s01/roda.sh", checar=False)
    print(r.stdout.strip()[:600])
    if r.returncode:
        raise RuntimeError("a cadeia não subiu")
    hostil = "".join((RAIZ / "banco_central/testes" / a).read_text(encoding="utf-8")
                     for a in ("saas_clipping/0_privilegio_padrao_hostil.sql", "saas_geo/5_privilegio_padrao_hostil_service_role.sql"))
    # a deriva de grant: a migração tem de tirar o que alguém tenha dado a mais na leitura
    hostil += "grant execute on function cockpit.ler_relacionamentos(date) to public, anon, service_role;\ncreate role outro_dono;\n"
    docker("exec", "-i", NOME, "psql", "-U", "postgres", "-d", "s01_teste_base", "-v", "ON_ERROR_STOP=1", "-q", entrada=LER_ANTES + hostil)
    docker("exec", NOME, "touch", "/pronto")


# Cada pasta /b/<nome> tem o aplicar.sql; roda num banco próprio e deixa o que saiu em saida.txt
UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=60s'
p="psql -U postgres -v ON_ERROR_STOP=1 -q"
psql -U postgres -q -c "create database $n template s01_teste_base" > $d/saida.txt 2>&1
if $p -d $n -1 -f $d/aplicar.sql > $d/aplicou.txt 2>&1; then
  echo APLICOU >> $d/saida.txt
  if [ ! -f $d/so_aplicar ]; then
    $p -d $n -f /e/casos.sql >> $d/saida.txt 2>&1
    $p -d $n -f /e/preparo_x.sql >> $d/saida.txt 2>&1
    for c in 1 2 3 4 5 6; do
      $p -d $n -f /e/x$c.a.sql >> $d/saida.txt 2>&1 & a=$!
      $p -d $n -f /e/x$c.b.sql >> $d/saida.txt 2>&1
      wait $a
    done
    $p -d $n -f /e/fim_x.sql >> $d/saida.txt 2>&1
  fi
else cat $d/aplicou.txt >> $d/saida.txt; fi
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1
"""


def rodar(bancos, so_aplicar=()):
    """{nome: sql} -> {nome: o que saiu}. 4 bancos por vez dentro do container."""
    arqs = {"e/um.sh": UM, "e/casos.sql": (AQUI / "8_escrever_nos_relacionamentos.sql").read_text(encoding="utf-8"),
            "e/preparo_x.sql": PREPARO_X, "e/fim_x.sql": FIM_X}
    for i, (a, b) in enumerate(CORRIDAS, 1):
        arqs |= {f"e/x{i}.a.sql": a, f"e/x{i}.b.sql": b}
    for n, sql in bancos.items():
        arqs[f"b/{n}/aplicar.sql"] = sql
        if n in so_aplicar:
            arqs[f"b/{n}/so_aplicar"] = ""
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=tar(arqs))
    r = docker("exec", NOME, "sh", "-c", "ls -d /b/* | xargs -P 4 -n 1 bash /e/um.sh; "
               "for d in /b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done", checar=False)
    partes = re.split(r"^=====(\w+)\n", r.stdout, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


# O banco caiu, recusou a conexão ou estourou o tempo: não diz nada sobre o mutante, e não pode contar como morte
INFRA = re.compile(r"[^\n]*(?:statement timeout|server closed the connection|connection to server|terminating connection|No space left)[^\n]*")


def ler(texto):
    """(erro ao aplicar ou '', {caso: resultado})."""
    if INFRA.search(texto):
        return "o banco falhou: " + INFRA.search(texto).group(0)[:300], {}
    if "APLICOU\n" not in texto:
        return " ".join(texto.split())[-300:] or "sem saída", {}
    r = {}
    for m in re.finditer(r"ENSAIO (?:cockpit_8|corridas): (\{.*\})", texto):
        r |= json.loads(m.group(1))
    erros = " ".join(x for x in texto.splitlines() if "ERROR" in x)[:300]
    return "", {c: r.get(c, "NÃO RODOU: " + erros) for c in CASOS}


def corpo(sql):
    i = sql.index(LER)
    return sql[i:sql.index("\n$f$;", i)]


def main():
    trocas = [m for m in MUTANTES if sys.argv[1:2] == ["mutantes"] and (not sys.argv[2:] or m[0] in sys.argv[2:])]
    nomes = [m[0] for m in MUTANTES]
    erros = [f"{m[0]}: {e}" for m in MUTANTES for _, e in [mutar(m)] if e]
    erros += [f"nome repetido: {n}" for n in set(nomes) if nomes.count(n) > 1] + [f"equivalente sem mutante: {n}" for n in EQUIVALENTES if n not in nomes]
    if erros:
        print("\n".join(erros))
        return 1
    c1 = corpo(SQL).replace("'versao_do_registro', i.versao, ", "", 1).replace("rl.versao, rl.situacao", "rl.situacao", 1) == corpo(SQL_7)
    try:
        subir()
        papel = "grant usage, create on schema cockpit to outro_dono; grant usage on schema banco_central to outro_dono; set local role outro_dono;\n"
        travas = {"t1": (SQL + SQL, "cockpit_8: já aplicada"),
                  "t2": ("alter function cockpit.relacionamentos_bloqueados() rename to outra;\n" + SQL, "aplique antes a cockpit_7"),
                  "t3": (papel + SQL, "cockpit_8: aplique como o dono"),
                  "t4": ("alter table banco_central.relacionamentos disable trigger d_versao;\n" + SQL, "falta um gatilho")}
        saida = rodar({"original": SQL, **{k: v[0] for k, v in travas.items()}, **{f"m_{i}": mutar(m)[0] for i, m in enumerate(trocas)}}, travas)
        boas = [k for k, (_, msg) in travas.items() if msg in saida[k] and "APLICOU" not in saida[k]]
        falha, r = ler(saida["original"])
        original = not falha and all(v == "ok" for v in r.values()) and c1
        print(f"cockpit_8: {sum(v == 'ok' for v in r.values())} de {len(CASOS)} casos ok; travas {len(boas)} de {len(travas)}; corpo da leitura igual ao da cockpit_7: {'sim' if c1 else 'NÃO'}")
        for k, v in r.items():
            if v != "ok":
                print(f"  {k}: {v[:900]}")
        if falha:
            print(f"  NÃO APLICOU: {falha}")
        for k in travas:
            if k not in boas:
                print(f"  {k}: {saida[k][:300]}")
        vivos, mortos = [], 0
        for i, (nome, *_) in enumerate(trocas):
            falha, r = ler(saida[f"m_{i}"])
            if falha:
                erros.append(f"{nome}: não aplicou: {falha}")
                continue
            em = sorted(k for k, v in r.items() if v != "ok")
            if (nome in EQUIVALENTES) == bool(em):
                (erros if em else vivos).append(f"{nome} (equivalente que morreu em {em})" if em else nome)
            else:
                mortos += bool(em)
            print(f"  {nome}: {'morreu em ' + ', '.join(em) if em else 'VIVO' + (', equivalente' if nome in EQUIVALENTES else '')}")
        if trocas:
            print(f"mutantes: {len(trocas)}; mortos: {mortos}; equivalentes: {len(EQUIVALENTES)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original and len(boas) == len(travas) and not vivos and not erros else 1
    finally:
        if not FIXO:
            docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
