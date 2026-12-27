"""Ensaio e mutantes da cockpit_9 (MOT-561, escolher as aberturas que viram relacionamento) num Postgres 17 descartável
(Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit/ensaio_9.py             # os casos, as corridas e as travas da aplicação
  python -I banco_central/testes/cockpit/ensaio_9.py mutantes    # e cada mutante, que tem de morrer em algum caso
  python -I banco_central/testes/cockpit/ensaio_9.py mutantes <nome> <nome>    # só os mutantes com esses nomes
Monta a cadeia inteira de migrações com o testes/s01/roda.sh (sem a cockpit_9 e sem as saas_clipping_* e as
saas_eventos_*, que o Cockpit não usa), põe o pior caso de privilégio padrão e, em cópias desse banco, 4 ao mesmo tempo, aplica a migração e roda:
  - 9_escolher_aberturas.sql, numa sessão só;
  - x1: duas pessoas criam da mesma abertura ao mesmo tempo: a segunda espera e recebe o que a primeira criou;
  - x2: a exclusão por LGPD começa com uma criação não confirmada: espera, e apaga o relacionamento e a trilha dele;
  - x3: a criação chega com a exclusão por LGPD em andamento: espera, é recusada e nada fica;
  - x4: a criação chega com o opt-out gravado e não confirmado: espera e é recusada;
  - x5: a inscrição muda de pessoa enquanto a criação espera: ela é recusada, e a tentativa seguinte cria para a pessoa nova;
  - x6: duas inscrições da mesma pessoa e estratégia ao mesmo tempo viram um relacionamento só;
  - x7: a criação chega no meio da juntar_empresas: espera sem travar em círculo, e grava a empresa que ficou;
  - x8: igual, com a junção já gravada e não confirmada, e só a inscrição apontando para a empresa que sai.
Nas corridas, uma sessão espera pelo estado da outra (pg_stat_activity e uma trava consultiva), nunca pelo relógio.
As travas da migração: já aplicada (t1), sem a cockpit_8 (t2), outro dono (t3), sem a auditoria (t4) e sem o índice único (t5).
E r8: os casos do 8_escrever_nos_relacionamentos.sql, das escritas da cockpit_8, seguem passando com o filtro novo.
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
NOME = FIXO or f"cockpit9-ensaio-{os.getpid()}"
CASOS = ("a1 a2 a3 b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 b12 b13 b14 b15 b16 c1 c2 c3 c4 c5 c6 c7 c8 c9 c10 "
         "l1 l2 l3 l4 l5 l6 montagem n1 n2 n3 u1 u2 v1 v2 v3 x1 x2 x3 x4 x5 x6 x7 x8").split()
CASOS_8 = "a1 a2 a3 b1 b2 b3 b4 b5 b6 b7 b8 b9 g1 g2 g3 g4 g5 g6 g7 g8 i1 i2 i3 i4 l1 u1".split()


def achar(nome):
    """A migração com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/."""
    return next(iter(sorted(MIG.glob(f"*_{nome}.sql"))), MIG / f"a_aplicar/{nome}.sql")


SQL = pathlib.Path(os.environ.get("MIGRACAO") or achar("cockpit_9_escolher_aberturas")).read_text(encoding="utf-8")
# O que fica fora da cadeia, e o grant a mais que a migração tem de tirar do filtro que ela troca. O ensaio_12.py usa este motor com os dele
FORA = r"testes/s01/[1-9]\d*_|migracoes/.*(saas_clipping_|saas_eventos_|cockpit_(9|11|12)_)"
DERIVA = "grant execute on function cockpit.relacionamentos_bloqueados() to public, anon, authenticated, service_role;\n"
REGIOES = {"con": "create function cockpit.contatos_bloqueados(", "insc": "create function cockpit.inscricoes_bloqueadas(", "rel": "create or replace function cockpit.relacionamentos_bloqueados(",
           "abr": "create function cockpit.aberturas(", "ler": "create function cockpit.ler_aberturas(",
           "criar": "create function cockpit.criar_relacionamento(", None: None}

# A leitura de antes que o caso l1 do ensaio 8 compara: a da cockpit_8 sem o campo que ela pôs
LER_ANTES = """do $g$ begin
  execute replace(replace(pg_get_functiondef('cockpit.ler_relacionamentos(date)'::regprocedure), 'FUNCTION cockpit.ler_relacionamentos', 'FUNCTION public.ler_antes'),
                  $v$'versao_do_registro', i.versao, $v$, '');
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


def corrida(n, a, b, depois=()):
    """(sql da sessão A, sql da B): A faz a parte dela, espera a B parar numa trava, faz o que vem depois e só então confirma."""
    guarda = "insert into public.saidas values ('x{}', '{}', {});\n"
    return ("begin;\n" + "".join(guarda.format(n, "a", x) for x in a) + SEGUREI.format(n=n) + ATE_ESPERAR
            + "".join(guarda.format(n, "a", x) for x in depois) + "commit;\n",
            QUANDO_SEGURAR.format(n=n) + "".join(guarda.format(n, "b", x) for x in b))


def pessoa(k):
    return f"(select id from banco_central.pessoas where chave = 'linkedin:abr-{k}')"


APAGAR = "(select banco_central.apagar_pessoa_lgpd({}, 'pedido', 'teste') ->> 'pessoas')"
CRIAR = "public.criar(public.{}(), '{}', '{}')"
CORRIDAS = [
    corrida(1, [CRIAR.format("um", "corrida", "retomar")], [CRIAR.format("dois", "corrida", "historico")]),
    corrida(2, [CRIAR.format("um", "apagada", "retomar")], [APAGAR.format(pessoa("apagada"))]),
    corrida(3, [APAGAR.format(pessoa("apagada2"))],
            ["public.como(public.um(), 'select cockpit.criar_relacionamento(' || (select i2 from public.alvo) || ', ''retomar'', null)')"]),
    corrida(4, ["(select public.marcar_opt_out('linkedin:abr-saiu'))"], [CRIAR.format("um", "saiu", "retomar")]),
    corrida(5, ["(select public.trocar_pessoa())"], [CRIAR.format("um", "trocada", "retomar")] * 2),
    corrida(6, [CRIAR.format("um", "corrida2", "retomar")], [CRIAR.format("dois", "corrida2-b", "historico")]),
    # a primeira coisa que a juntar_empresas faz é travar as empresas; o resto dela vem quando a criação já está esperando
    corrida(7, ["public.segurar_empresa('x7-sai')"], [CRIAR.format("um", "empresa7", "retomar")], ["public.juntar('x7')"]),
    corrida(8, ["public.juntar('x8')"], [CRIAR.format("um", "empresa8", "retomar")]),
]
PREPARO_X = APOIO + """
create table public.alvo as select public.insc('apagada') i1, public.insc('apagada2') i2;
create function public.marcar_opt_out(k text) returns text language sql as $$ update banco_central.pessoas set opt_out = true where chave = k returning 'opt-out' $$;
-- como a juntar_pessoas: segura a pessoa antiga e leva a inscrição para a nova
create function public.trocar_pessoa() returns text language plpgsql as $$ begin
  update banco_central.pessoas set cargo = 'saiu' where chave = 'linkedin:abr-trocada';
  update banco_central.inscricoes set pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:abr-nova') where fonte_ref = 'trocada';
  return 'trocou';
end $$;
create function public.segurar_empresa(k text) returns text language plpgsql as $$ begin
  perform 1 from banco_central.empresas where chave = 'nome:' || k for update; return 'segurou';
end $$;
create function public.juntar(k text) returns text language sql as $$
  select case when banco_central.juntar_empresas((select id from banco_central.empresas where chave = 'nome:' || k || '-fica'), (select id from banco_central.empresas where chave = 'nome:' || k || '-sai'),
                                                 'em dobro', 'teste') ? 'saiu' then 'juntou' end $$;
insert into banco_central.empresas (chave, chave_fraca, nome) select 'nome:' || k, true, 'Empresa ' || k from unnest(array['x7-fica', 'x7-sai', 'x8-fica', 'x8-sai']) k;
-- na x7 a empresa vem da pessoa; na x8, só da inscrição
select public.nova('empresa7', 'C-ABR', 'interessado', null, 'Empresa x7-sai'), public.nova('empresa8', 'C-ABR', 'interessado') \\g /dev/null
update banco_central.inscricoes set empresa_id = (select id from banco_central.empresas where chave = 'nome:x8-sai') where fonte_ref = 'empresa8';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, fonte_ref)
select c.id, p.id, p.chave, 'corrida2-b' from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-ABR-B' and p.chave = 'linkedin:abr-corrida2';
insert into banco_central.respostas (inscricao_id, tipo, interesse) values (public.insc('corrida2-b'), 'humana', 'indicou');
"""
FIM_X = """
do $$
declare r jsonb := '{}'; s jsonb; n int; k text;
begin
  select jsonb_object_agg(corrida || sessao, v) into s from (select corrida, sessao, string_agg(v, ' // ') v from public.saidas group by 1, 2) z;
  -- x1 e x6: o mesmo relacionamento nas duas respostas, uma linha só, com a situação de quem criou
  foreach k in array array['x1 corrida', 'x6 corrida2'] loop
    select count(*) into n from banco_central.relacionamentos q join banco_central.pessoas p on p.id = q.pessoa_id
    where p.chave = 'linkedin:abr-' || split_part(k, ' ', 2) and q.situacao = 'retomar' and q.criado_por = 'qualificadora.um@motim.cc';
    r := r || jsonb_build_object(split_part(k, ' ', 1), case when n = 1 and s ->> (split_part(k, ' ', 1) || 'a') like '{%"criado": true%' and s ->> (split_part(k, ' ', 1) || 'b') like '{%"criado": false%'
           and (s ->> (split_part(k, ' ', 1) || 'a'))::jsonb - 'criado' = (s ->> (split_part(k, ' ', 1) || 'b'))::jsonb - 'criado'
           and (select count(*) from banco_central.relacionamentos q join banco_central.pessoas p on p.id = q.pessoa_id where p.chave = 'linkedin:abr-' || split_part(k, ' ', 2)) = 1
           then 'ok' else 'FALHOU ' || n || ' linhas ' || coalesce(s ->> (split_part(k, ' ', 1) || 'a'), '-') || ' ' || coalesce(s ->> (split_part(k, ' ', 1) || 'b'), '-') end);
  end loop;
  select count(*) into n from banco_central.auditoria where tabela = 'relacionamentos' and coalesce(antes, depois)::text || coalesce(depois::text, '') like '%Análise de apagada"%';
  r := r || jsonb_build_object('x2', case when s ->> 'x2a' like '{%"criado": true%' and s ->> 'x2b' = '1' and n = 0
         and not exists (select 1 from banco_central.relacionamentos where id = ((s ->> 'x2a')::jsonb ->> 'relacionamento')::bigint)
         then 'ok' else 'FALHOU trilha ' || n || ' ' || coalesce(s ->> 'x2a', '-') || ' ' || coalesce(s ->> 'x2b', '-') end);
  select count(*) into n from banco_central.auditoria where tabela = 'relacionamentos' and depois::text like '%Análise de apagada2%';
  r := r || jsonb_build_object('x3', case when s ->> 'x3a' = '1' and s ->> 'x3b' like 'P0002|%' and n = 0
         and not exists (select 1 from banco_central.relacionamentos where contexto = 'Análise de apagada2')
         then 'ok' else 'FALHOU trilha ' || n || ' ' || coalesce(s ->> 'x3a', '-') || ' ' || coalesce(s ->> 'x3b', '-') end);
  r := r || jsonb_build_object('x4', case when s ->> 'x4a' = 'opt-out' and s ->> 'x4b' like 'P0002|%' and public.rel('saiu') is null
         then 'ok' else 'FALHOU ' || coalesce(s ->> 'x4a', '-') || ' ' || coalesce(s ->> 'x4b', '-') end);
  select string_agg(p.chave, ' ') into k from banco_central.relacionamentos q join banco_central.pessoas p on p.id = q.pessoa_id where q.inscricao_id = public.insc('trocada');
  r := r || jsonb_build_object('x5', case when s ->> 'x5a' = 'trocou' and s ->> 'x5b' ~ '^P0002.* // [{].*"criado": true' and k = 'linkedin:abr-nova'
         then 'ok' else 'FALHOU ' || coalesce(k, 'nenhum') || ' ' || coalesce(s ->> 'x5a', '-') || ' ' || coalesce(s ->> 'x5b', '-') end);
  foreach k in array array['7', '8'] loop
    r := r || jsonb_build_object('x' || k, case when s ->> ('x' || k || 'a') = case k when '7' then 'segurou // juntou' else 'juntou' end and s ->> ('x' || k || 'b') like '{%"criado": true%'
           and (select e.chave from banco_central.relacionamentos q join banco_central.empresas e on e.id = q.empresa_id where q.id = public.rel('empresa' || k)) = 'nome:x' || k || '-fica'
           then 'ok' else 'FALHOU ' || coalesce(s ->> ('x' || k || 'a'), '-') || ' ' || coalesce(s ->> ('x' || k || 'b'), '-') end);
  end loop;
  raise notice 'ENSAIO corridas: %', r;
end $$;
"""

# (nome, região, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez na região.
K, I, R, A, L, C = "con", "insc", "rel", "abr", "ler", "criar"
MEMBRO = "  if not coalesce((select saas.e_membro()), false) then\n    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';\n  end if;\n"
TRAVA = "  perform 1 from banco_central.pessoas p where p.id = v_pessoa for share;\n"
TRAVA_E = """  perform 1 from banco_central.empresas e
   where e.id = (select coalesce(i.empresa_id, p.empresa_id) from banco_central.inscricoes i
                 left join banco_central.pessoas p on p.id = i.pessoa_id where i.id = p_inscricao) for key share;
"""
NAO = "x.excluido_em is null and x.interesse = 'nao'"
POR_NOME = """
    union
    select p.id from banco_central.pessoas p join banco_central.empresas e on e.id = p.empresa_id
    join k on k.chave = 'nome:' || lower(p.nome) || '|' || lower(e.nome)"""
BLOQ_A = "    and not exists (select 1 from cockpit.inscricoes_bloqueadas() b where b.inscricao_id = i.id)\n"
VIVO = "(r.inscricao_id = i.id or (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id))"
JA = "r.inscricao_id = i.id or (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id)"
BLOQ_C = "\n    and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)"
EMAIL = "  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());\n"
USUARIO = "set_config('app.usuario', v_email, true)"
ORDEM = "order by i.id, x.recebida_em desc nulls last, x.id desc"
ORDEM_L = "order by a.respondeu_em desc nulls last, a.inscricao_id desc"
ASSIN = {K: "contatos_bloqueados()", I: "inscricoes_bloqueadas()", R: "relacionamentos_bloqueados()", A: "aberturas()", L: "ler_aberturas()", C: "criar_relacionamento(bigint, text, text)"}
MUTANTES = [
    ("k_sem_nao_quero", K, "x.interesse = 'nao'", "false"),
    ("k_nao_quero_excluido", K, "x.excluido_em is null and ", ""),
    ("k_qualquer_interesse", K, "x.interesse = 'nao'", "x.interesse is not null"),
    ("k_neutro_bloqueia", K, "x.interesse = 'nao'", "x.interesse in ('nao', 'neutro')"),
    ("k_nao_quero_so_de_resposta_humana", K, NAO, NAO + " and x.tipo = 'humana'"),
    ("k_interessado_depois_desbloqueia", K, NAO, NAO + " and not exists (select 1 from banco_central.respostas y where y.inscricao_id = i.id and y.interesse = 'interessado' and y.id > x.id)"),
    ("k_so_inscricao_ativa", K, NAO, NAO + " and i.excluido_em is null"),
    ("k_so_a_mesma_cadencia", K, NAO, NAO + " and i.cadencia_id = (select min(c.id) from banco_central.cadencias c)"),
    ("k_sem_a_chave_do_bloqueado", K, "join b on b.pessoa_id = p.id", "join b on false"),
    ("k_sem_as_inscricoes_do_bloqueado", K, "join b on b.pessoa_id = i.pessoa_id", "join b on false"),
    ("k_sem_pessoas_bloqueadas", K, "from cockpit.pessoas_bloqueadas() x", "from cockpit.pessoas_bloqueadas() x where false"),
    ("k_sem_a_chave_da_pessoa", K, "join k on k.chave = p.chave", "join k on false"),
    ("k_sem_as_chaves_das_inscricoes", K, "join k on k.chave = i.chave_contato", "join k on false"),
    ("k_sem_o_historico", K, "hc.bloqueio is not null and hc.chave_linkedin is not null", "false"),
    ("k_historico_sem_bloqueio", K, "hc.bloqueio is not null and ", ""),
    ("k_historico_sem_perfil", K, " and hc.chave_linkedin is not null", ""),
    ("k_so_inscricao_ativa_do_bloqueado", K, "join b on b.pessoa_id = i.pessoa_id)", "join b on b.pessoa_id = i.pessoa_id where i.excluido_em is null)"),
    ("k_so_inscricao_ativa_da_pessoa", K, " where i.pessoa_id is not null", " where i.pessoa_id is not null and i.excluido_em is null"),
    ("k_linha_vazia", K, " where i.pessoa_id is not null", ""),
    ("k_bloqueia_todas", K, "join k on k.chave = p.chave", "join k on true"),
    ("k_bloqueia_por_nome", K, " where i.pessoa_id is not null", " where i.pessoa_id is not null" + POR_NOME),
    ("i_sem_pessoa", I, "b.pessoa_id = i.pessoa_id", "false"),
    ("i_sem_a_propria_chave", I, "b.chave = i.chave_contato", "false"),
    ("i_bloqueia_todas", I, "b.chave = i.chave_contato", "true"),
    ("i_so_pessoas_bloqueadas", I, "join b on b.pessoa_id = i.pessoa_id", "join cockpit.pessoas_bloqueadas() b on b.pessoa_id = i.pessoa_id"),
    ("r_sem_pessoa", R, "b.pessoa_id = r.pessoa_id", "false"),
    ("r_so_pessoas_bloqueadas", R, "cockpit.contatos_bloqueados()", "cockpit.pessoas_bloqueadas()"),
    ("r_sem_inscricao", R, "b.inscricao_id = r.inscricao_id", "false"),
    ("r_como_a_cockpit_7", R, "join cockpit.inscricoes_bloqueadas() b on b.inscricao_id = r.inscricao_id",
     "join banco_central.v_respostas x on x.inscricao_id = r.inscricao_id where x.interesse = 'nao'"),
    ("r_inscricao_de_qualquer_um", R, "b.inscricao_id = r.inscricao_id", "true"),
    ("a_inscricao_excluida", A, "i.excluido_em is null and x.excluido_em is null", "x.excluido_em is null"),
    ("a_resposta_excluida", A, "i.excluido_em is null and x.excluido_em is null", "i.excluido_em is null"),
    ("a_qualquer_tipo", A, "x.tipo = 'humana' and ", ""),
    ("a_registro_do_time", A, "x.tipo = 'humana'", "x.tipo in ('humana', 'registro_time')"),
    ("a_qualquer_interesse", A, "x.interesse in ('interessado', 'indicou')", "x.interesse is not null"),
    ("a_neutro_abre", A, "'indicou')", "'indicou', 'neutro')"),
    ("a_sem_indicou", A, "('interessado', 'indicou')", "('interessado')"), ("a_sem_interessado", A, "('interessado', 'indicou')", "('indicou')"),
    ("a_sem_bloqueio", A, BLOQ_A, ""),
    ("a_bloqueio_so_da_pessoa", A, BLOQ_A, "    and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)\n"),
    ("a_vivo_so_pela_inscricao", A, VIVO, "r.inscricao_id = i.id"),
    ("a_vivo_so_pela_pessoa", A, VIVO, "(r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id)"),
    ("a_vivo_em_qualquer_estrategia", A, " and r.estrategia_id = c.estrategia_id))", "))"),
    ("a_vivo_estrategia_nula_conta", A, "r.estrategia_id = c.estrategia_id", "coalesce(r.estrategia_id, c.estrategia_id) = c.estrategia_id"),
    *((f"a_vivo_sem_{x}", A, "where r.excluido_em is null\n", f"where r.excluido_em is null and r.situacao <> '{x}'\n") for x in ("concluido", "com_vendas", "historico", "retomar")),
    ("a_excluido_conta", A, "r.excluido_em is null\n                      and ", ""),
    ("a_resposta_mais_velha", A, ORDEM, ORDEM.replace("recebida_em desc", "recebida_em")),
    ("a_sem_data_primeiro", A, ORDEM, ORDEM.replace(" nulls last", "")),
    ("a_empate_pela_primeira", A, ORDEM, ORDEM.replace("x.id desc", "x.id")),
    ("a_todas_as_respostas", A, "select distinct on (i.id) i.id", "select i.id"),
    ("a_perde_sem_pessoa", A, "  left join banco_central.pessoas p", "  join banco_central.pessoas p"),
    ("a_empresa_so_da_inscricao", A, "coalesce(i.empresa_id, p.empresa_id)", "i.empresa_id"),
    ("a_empresa_da_pessoa", A, "coalesce(i.empresa_id, p.empresa_id)", "p.empresa_id"),
    ("a_analise_crua", A, "nullif(btrim(x.analise, E' \\t\\r\\n'), '')", "x.analise"),
    ("a_analise_apara_so_espaco", A, "btrim(x.analise, E' \\t\\r\\n')", "btrim(x.analise)"),
    ("a_resumo_no_lugar", A, "x.analise", "x.resumo"),
    *((f"a_canal_sem_{c}", A, f"when '{o}' then '{c}'", f"when '{o}' then null") for o, c in
      (("linkedin", "linkedin"), ("e-mail", "email"), ("whatsapp", "whatsapp"), ("telefone", "telefone"))),
    ("a_canal_uma_grafia_so", A, "lower(x.canal)", "case x.canal when 'Whatsapp' then null else lower(x.canal) end"),
    ("l_sem_membro", L, "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n", ""),
    ("l_membro_sem_coalesce", L, "if not coalesce((select saas.e_membro()), false) then", "if not (select nullif(saas.e_membro(), false)) then"),
    ("l_conta_as_sem_pessoa", L, "'aberturas', (select count(*) from a where a.pessoa_id is not null)", "'aberturas', (select count(*) from a)"),
    ("l_sem_pessoa_conta_todas", L, "'sem_pessoa', (select count(*) from a where a.pessoa_id is null)", "'sem_pessoa', (select count(*) from a)"),
    ("l_dia_em_utc", L, "(a.respondeu_em at time zone 'America/Sao_Paulo')::date", "(a.respondeu_em at time zone 'UTC')::date"),
    ("l_mais_velha_primeiro", L, ORDEM_L, ORDEM_L.replace("respondeu_em desc", "respondeu_em")),
    ("l_sem_data_primeiro", L, ORDEM_L, ORDEM_L.replace(" nulls last", "")), ("l_empate_crescente", L, ORDEM_L, ORDEM_L.replace("inscricao_id desc", "inscricao_id")),
    ("l_lista_nula", L, ", '[]'::jsonb)", ", null)"),
    ("l_com_linkedin", L, "'interesse', a.interesse,", "'interesse', a.interesse, 'linkedin', p.linkedin_url,"),
    ("l_nome_da_empresa", L, "'nome', p.nome", "'nome', m.nome"), ("l_cargo_cru", L, "nullif(btrim(p.cargo), '')", "p.cargo"),
    ("l_empresa_crua", L, "nullif(btrim(m.nome), '')", "m.nome"),
    ("c_sem_membro", C, MEMBRO, ""),
    ("c_membro_sem_coalesce", C, "if not coalesce((select saas.e_membro()), false) then", "if not (select nullif(saas.e_membro(), false)) then"),
    ("c_membro_depois", C, MEMBRO, "", "\n  select i.pessoa_id into v_pessoa", "\n" + MEMBRO + "  select i.pessoa_id into v_pessoa"),
    ("c_situacao_livre", C, "p_situacao is null or p_situacao not in ('retomar', 'historico')", "false"),
    ("c_situacao_nula", C, "p_situacao is null or ", ""),
    ("c_situacao_com_vendas", C, "('retomar', 'historico')", "('retomar', 'historico', 'com_vendas')"),
    ("c_situacao_concluido", C, "('retomar', 'historico')", "('retomar', 'historico', 'concluido')"),
    ("c_sem_historico", C, "('retomar', 'historico')", "('retomar')"),
    ("c_motivo_livre", C, "p_motivo not in ('pediu_material', 'indicou', 'pediu_reuniao', 'reuniao_realizada', 'mais_para_frente', 'outro')", "false"),
    ("c_motivo_obrigatorio", C, "if p_motivo not in", "if p_motivo is null or p_motivo not in"),
    *((f"c_motivo_sem_{m}", C, f"'{m}'", "'x'") for m in ("pediu_material", "indicou", "pediu_reuniao", "reuniao_realizada", "mais_para_frente", "outro")),
    ("c_erro_com_a_situacao", C, "raise exception 'cockpit: situação fora da lista'", "raise exception 'cockpit: % fora da lista', p_situacao"),
    ("c_erro_com_o_motivo", C, "raise exception 'cockpit: motivo fora da lista'", "raise exception 'cockpit: % fora da lista', p_motivo"),
    ("c_pessoa_sem_trava", C, TRAVA, ""), ("c_pessoa_key_share", C, "for share", "for key share"),
    ("c_empresa_sem_trava", C, TRAVA_E, ""), ("c_empresa_depois_da_pessoa", C, TRAVA_E, "", TRAVA, TRAVA + TRAVA_E),
    ("c_trava_so_a_empresa_da_inscricao", C, "coalesce(i.empresa_id, p.empresa_id)", "i.empresa_id"),
    ("c_trava_so_a_empresa_da_pessoa", C, "coalesce(i.empresa_id, p.empresa_id)", "p.empresa_id"),
    ("c_pessoa_trocada_passa", C, " and a.pessoa_id = v_pessoa", " and a.pessoa_id is not null"),
    ("c_sem_a_pessoa_na_guarda", C, " and a.pessoa_id = v_pessoa", ""),
    ("c_todas_as_aberturas", C, "a.inscricao_id = p_inscricao and ", ""),
    ("c_sem_on_conflict", C, "  on conflict do nothing\n", ""),
    ("c_email_como_esta", C, "lower(u.email)", "u.email"), ("c_email_do_jwt", C, EMAIL, "  v_email := lower(auth.jwt() ->> 'email');\n"),
    ("c_sem_app_usuario", C, USUARIO + ", ", ""),
    ("c_app_usuario_so_se_vazio", C, USUARIO, "set_config('app.usuario', coalesce(nullif(current_setting('app.usuario', true), ''), v_email), true)"),
    ("c_app_usuario_na_conexao", C, USUARIO, "set_config('app.usuario', v_email, false)"),
    ("c_app_origem_na_conexao", C, "set_config('app.origem', 'cockpit', true)", "set_config('app.origem', 'cockpit', false)"),
    ("c_sem_origem", C, ", set_config('app.origem', 'cockpit', true)", ""),
    ("c_sempre_retomar", C, "a.inscricao_id, p_situacao, p_motivo", "a.inscricao_id, 'retomar', p_motivo"),
    ("c_sem_motivo", C, "a.inscricao_id, p_situacao, p_motivo", "a.inscricao_id, p_situacao, null"),
    ("c_sem_inscricao", C, "a.estrategia_id, a.inscricao_id, p_situacao", "a.estrategia_id, null, p_situacao"),
    ("c_sem_estrategia", C, "a.empresa_id, a.estrategia_id,", "a.empresa_id, null,"), ("c_sem_empresa", C, "a.empresa_id, a.estrategia_id,", "null, a.estrategia_id,"),
    ("c_sem_contexto", C, "p_motivo, a.analise,", "p_motivo, null,"), ("c_canal_telefone", C, "nullif(a.canal, 'telefone')", "a.canal"),
    ("c_sem_canal", C, "nullif(a.canal, 'telefone')", "null"), ("c_sem_fonte", C, "         'cockpit'\n", "         null\n"),
    ("c_diz_que_nao_criou", C, "'criado', true)", "'criado', false)"), ("c_diz_que_criou", C, "'criado', false)", "'criado', true)"),
    ("c_situacao_do_pedido", C, "'situacao', v_situacao, 'criado', false)", "'situacao', p_situacao, 'criado', false)"),
    ("c_ja_so_pela_inscricao", C, JA, "r.inscricao_id = i.id"),
    ("c_ja_so_pela_pessoa", C, JA, "r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id"),
    ("c_ja_em_qualquer_estrategia", C, JA, "r.inscricao_id = i.id or r.pessoa_id = i.pessoa_id"),
    ("c_ja_o_de_menor_id", C, "order by (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id) is true desc, r.id", "order by r.id"),
    ("c_ja_sem_estrategia_primeiro", C, " is true desc", " desc"),
    *((f"c_ja_sem_{x}", C, "and r.excluido_em is null\n", f"and r.excluido_em is null and r.situacao <> '{x}'\n") for x in ("concluido", "com_vendas", "historico", "retomar")),
    ("c_ja_excluido", C, " and r.excluido_em is null", ""), ("c_ja_bloqueado", C, BLOQ_C, ""),
    ("c_indisponivel_calada", C, "  if v_id is null then\n    raise exception 'cockpit: esta abertura não está mais disponível' using errcode = 'P0002';\n  end if;\n", ""),
    ("c_erro_diz_o_motivo", C, "não está mais disponível' using", "não está mais disponível' using detail = case when v_pessoa is null then 'sem pessoa' else '' end,"),
    *((f"{r}_definer", r, "security invoker", "security definer") for r in (K, I, R, A)),
    *((f"{r}_invoker", r, "security definer", "security invoker") for r in (L, C)),
    *((f"{r}_volatil", r, "\nstable\n", "\nvolatile\n") for r in (K, I, R, A, L)), ("criar_estavel", C, "\nvolatile\n", "\nstable\n"),
    *((f"{r}_sem_search_path", r, "\nset search_path = pg_catalog, pg_temp\n", "\n") for r in (K, I, R, A, L, C)),
    *((f"{r}_{p}_executa", None, "FIM", f"\ngrant execute on function cockpit.{ASSIN[r]} to {p};\n") for r in (K, I, R, A, L, C) for p in ("anon", "service_role", "public")),
    *((f"{r}_authenticated_executa", None, "FIM", f"\ngrant execute on function cockpit.{ASSIN[r]} to authenticated;\n") for r in (K, I, R, A)),
    # sem o revoke, vale o privilégio padrão hostil que o ensaio põe no banco
    *((f"{r}_sem_revoke", None, f"revoke all on function cockpit.{ASSIN[r]} from public, anon, authenticated, service_role;\n", "") for r in (K, I, R, A, L, C)),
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
    """A pasta banco_central com LF, sem os casos do S01 e sem as migrações do FORA: a ensaiada, as que precisam dela e as que o Cockpit não usa."""
    arqs = {}
    for f in sorted((RAIZ / "banco_central").rglob("*")):
        rel = f.relative_to(RAIZ).as_posix()
        if not f.is_file() or f.suffix not in (".sql", ".sh") or re.search(FORA, rel):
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
    hostil += DERIVA + "create role outro_dono;\n"
    docker("exec", "-i", NOME, "psql", "-U", "postgres", "-d", "s01_teste_base", "-v", "ON_ERROR_STOP=1", "-q", entrada=LER_ANTES + hostil)
    docker("exec", NOME, "touch", "/pronto")


# Cada pasta /b/<nome> tem o aplicar.sql; roda num banco próprio e deixa o que saiu em saida.txt
UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=60s'
p="psql -U postgres -v ON_ERROR_STOP=1 -q"
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1  # o que sobrou de uma rodada interrompida
psql -U postgres -q -c "create database $n template s01_teste_base" > $d/saida.txt 2>&1
if $p -d $n -1 -f $d/aplicar.sql > $d/aplicou.txt 2>&1; then
  echo APLICOU >> $d/saida.txt
  if [ -f $d/casos_8 ]; then $p -d $n -f /e/casos_8.sql >> $d/saida.txt 2>&1
  elif [ ! -f $d/so_aplicar ]; then
    $p -d $n -f /e/casos.sql >> $d/saida.txt 2>&1
    $p -d $n -f /e/preparo_x.sql >> $d/saida.txt 2>&1
    for c in 1 2 3 4 5 6 7 8; do
      $p -d $n -f /e/x$c.a.sql >> $d/saida.txt 2>&1 & a=$!
      $p -d $n -f /e/x$c.b.sql >> $d/saida.txt 2>&1
      wait $a
    done
    $p -d $n -f /e/fim_x.sql >> $d/saida.txt 2>&1
  fi
else cat $d/aplicou.txt >> $d/saida.txt; fi
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1
"""


def rodar(bancos, so_aplicar=(), casos_8=()):
    """{nome: sql} -> {nome: o que saiu}. 4 bancos por vez dentro do container."""
    arqs = {"e/um.sh": UM, "e/casos.sql": (AQUI / "9_escolher_aberturas.sql").read_text(encoding="utf-8"),
            "e/casos_8.sql": (AQUI / "8_escrever_nos_relacionamentos.sql").read_text(encoding="utf-8"),
            "e/preparo_x.sql": PREPARO_X, "e/fim_x.sql": FIM_X}
    for i, (a, b) in enumerate(CORRIDAS, 1):
        arqs |= {f"e/x{i}.a.sql": a, f"e/x{i}.b.sql": b}
    for n, sql in bancos.items():
        arqs[f"b/{n}/aplicar.sql"] = sql
        if n in so_aplicar:
            arqs[f"b/{n}/so_aplicar"] = ""
        if n in casos_8:
            arqs[f"b/{n}/casos_8"] = ""
    docker("exec", "-i", NOME, "tar", "-x", "-C", "/", entrada=tar(arqs))
    r = docker("exec", NOME, "sh", "-c", "ls -d /b/* | xargs -P 4 -n 1 bash /e/um.sh; "
               "for d in /b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done", checar=False)
    partes = re.split(r"^=====(\w+)\n", r.stdout, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


# O banco caiu, recusou a conexão ou estourou o tempo: não diz nada sobre o mutante, e não pode contar como morte
INFRA = re.compile(r"statement timeout|server closed the connection|connection to server|terminating connection|No space left")


def ler(texto, casos=CASOS):
    """(erro ao aplicar ou '', {caso: resultado})."""
    caiu = next((x for x in texto.splitlines() if INFRA.search(x)), None)
    if caiu:
        return "o banco falhou: " + caiu[:300], {}
    if "APLICOU\n" not in texto:
        return " ".join(texto.split())[-300:] or "sem saída", {}
    r = {}
    for m in re.finditer(r"ENSAIO (?:cockpit_[89]|corridas): (\{.*\})", texto):
        r |= json.loads(m.group(1))
    erros = " ".join(x for x in texto.splitlines() if "ERROR" in x)[:300]
    return "", {c: r.get(c, "NÃO RODOU: " + erros) for c in casos}


def main():
    trocas = [m for m in MUTANTES if sys.argv[1:2] == ["mutantes"] and (not sys.argv[2:] or m[0] in sys.argv[2:])]
    nomes = [m[0] for m in MUTANTES]
    erros = [f"{m[0]}: {e}" for m in MUTANTES for _, e in [mutar(m)] if e]
    erros += [f"nome repetido: {n}" for n in set(nomes) if nomes.count(n) > 1] + [f"equivalente sem mutante: {n}" for n in EQUIVALENTES if n not in nomes]
    if erros:
        print("\n".join(erros))
        return 1
    try:
        subir()
        papel = "grant usage, create on schema cockpit to outro_dono; grant usage on schema banco_central to outro_dono; set local role outro_dono;\n"
        travas = {"t1": (SQL + SQL, "cockpit_9: já aplicada"),
                  "t2": ("alter function cockpit.travar_relacionamento(bigint) rename to outra;\n" + SQL, "aplique antes a cockpit_8"),
                  "t3": (papel + SQL, "cockpit_9: aplique como o dono"),
                  "t4": ("alter table banco_central.relacionamentos disable trigger zz_auditoria;\n" + SQL, "falta o gatilho de auditoria"),
                  "t5": ("drop index banco_central.relacionamentos_pessoa_estrategia_ativo;\n" + SQL, "falta o índice único")}
        saida = rodar({"original": SQL, "r8": SQL, **{k: v[0] for k, v in travas.items()}, **{f"m_{i}": mutar(m)[0] for i, m in enumerate(trocas)}}, travas, ["r8"])
        boas = [k for k, (_, msg) in travas.items() if msg in saida[k] and "APLICOU" not in saida[k]]
        falha, r = ler(saida["original"])
        falha_8, r8 = ler(saida["r8"], CASOS_8)
        original = not falha and not falha_8 and all(v == "ok" for v in [*r.values(), *r8.values()])
        print(f"cockpit_9: {sum(v == 'ok' for v in r.values())} de {len(CASOS)} casos ok; travas {len(boas)} de {len(travas)}; "
              f"casos da cockpit_8 com o filtro novo: {sum(v == 'ok' for v in r8.values())} de {len(CASOS_8)}")
        for k, v in [*r.items(), *((f"r8 {k}", v) for k, v in r8.items())]:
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
