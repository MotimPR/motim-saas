"""Ensaio e mutantes da cockpit_12 (MOT-569, a reunião que não aconteceu) num Postgres 17 descartável (Docker, --rm), sem tocar
o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/cockpit/ensaio_12.py             # os casos, as corridas, as travas e os ensaios de antes
  python -I banco_central/testes/cockpit/ensaio_12.py mutantes    # e cada mutante, que tem de morrer em algum caso (para no primeiro)
  python -I banco_central/testes/cockpit/ensaio_12.py mutantes <nome> <nome>    # só os mutantes com esses nomes
O motor é o do ensaio_9.py: a cadeia inteira de migrações, o pior caso de privilégio padrão e, em cópias desse banco, 4 ao
mesmo tempo, a migração e:
  - 12_reuniao_nao_realizada.sql, numa sessão só, depois das funções de apoio do 9_escolher_aberturas.sql;
  - x1: duas pessoas marcam a mesma reunião ao mesmo tempo: a segunda espera e recebe PT409, e vale o que a primeira gravou;
  - x2: a edição do relacionamento (cockpit_8) chega com a marcação não confirmada: espera e recebe PT409;
  - x3: a marcação chega com a edição não confirmada: espera, recebe PT409, e a reunião também não muda;
  - x4: a exclusão por LGPD começa com a marcação não confirmada: espera, e apaga o relacionamento, a reunião e a trilha;
  - x5: a marcação chega com a exclusão por LGPD em andamento: espera, é recusada e nada fica;
  - x6: a marcação chega com o opt-out gravado e não confirmado: espera, marca a reunião e não grava o próximo passo;
  - x7: a reunião muda no banco e não foi confirmada: a marcação espera, recebe PT409 e nada fica;
  - x8: a inscrição e o relacionamento mudam de pessoa enquanto a marcação espera: ela é recusada e nada fica;
  - x9: outra sessão segura o relacionamento e depois mexe na reunião, na ordem da exclusão por LGPD: não há impasse, e a
    marcação recebe PT409;
  - x10: a reunião é excluída e não foi confirmada, e a pessoa já voltaria à Fila por outra falta: a marcação espera, é
    recusada e nada fica;
  - x11: a reunião vai para um dia que ainda não chegou, e a mudança não foi confirmada: quem marca "não compareceu"
    espera, é recusada e nada fica.
Nas corridas, uma sessão espera pelo estado da outra (pg_stat_activity e uma trava consultiva), nunca pelo relógio.
As travas da migração: já aplicada (t1), função trocada com outro corpo (t2 a t4), função que falta (t5), outro dono (t6) e
gatilho desligado (t7 e t8).
A leitura recusada: os mesmos casos, num banco em que o time não pode ler a Fila. Todo caso que a lê tem de falhar.
Os ensaios de antes rodam num banco sem a cockpit_12 e noutro com ela, e têm de dar o mesmo resultado, todo ele "ok": os
casos das escritas (8) e das aberturas (9) na cadeia inteira; os da Fila (2 e 6) e dos Relacionamentos (3) na base mínima do
run_local_2.sh, que é a deles, com a cockpit_7 e as funções da cockpit_12 (sem as conferências do começo, que são da cadeia).
Só mudam nesses casos o que eles anotam da configuração das funções e, no 3, os dois campos que o item ganhou depois dele.
As taxas (5) ficam de fora, porque a cockpit_12 não troca a função delas: o caso t1 as lê antes e depois.
MIGRACAO=<arquivo> e CONTAINER=<nome> valem como no ensaio_9.py. Sai 0 só com tudo certo.
"""

import importlib.util
import json
import os
import pathlib
import re
import sys

AQUI = pathlib.Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("motor", AQUI / "ensaio_9.py")
motor = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(motor)

CASOS = "a1 a2 a3 b1 b2 b3 b4 b5 b6 b7 b8 c1 d1 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 m1 m2 m3 m4 m5 m6 m7 m8 r1 r2 t1 u1 u2 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11".split()
SQL = pathlib.Path(os.environ.get("MIGRACAO") or motor.achar("cockpit_12_reuniao_nao_realizada")).read_text(encoding="utf-8")
# os que leem a Fila: com a leitura recusada, nenhum deles pode dar "ok"
LEEM_A_FILA = "b1 b2 b3 b4 b5 b6 b7 b8 c1 d1 f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 m5 r2 t1".split()
CASOS_9 = (AQUI / "9_escolher_aberturas.sql").read_text(encoding="utf-8")
APOIO_9 = CASOS_9[: CASOS_9.index("-- Dados ---")]
ANTIGOS = {"2": "2_fila_do_dia.sql", "3": "3_relacionamentos.sql", "6": "6_data_do_proximo_toque.sql",
           "8": "8_escrever_nos_relacionamentos.sql", "9": "9_escolher_aberturas.sql"}
NA_BASE_MINIMA = {"2", "3", "6"}

motor.SQL = SQL
motor.NOME = motor.FIXO or f"cockpit12-ensaio-{os.getpid()}"
motor.FORA = r"testes/s01/[1-9]\d*_|migracoes/.*(saas_clipping_|saas_eventos_|cockpit_12_)"
TROCADAS = ["ler_fila_do_dia(date)", "ler_fila_do_chat(date)", "ler_relacionamentos(date)"]
# o grant a mais que a migração tem de tirar das funções que ela troca
motor.DERIVA = "".join(f"grant execute on function cockpit.{f} to public, anon, service_role;\n" for f in TROCADAS)
# as três leituras de antes, para o caso f9 comparar
motor.LER_ANTES = """do $g$ begin
  execute replace(pg_get_functiondef('cockpit.ler_fila_do_dia(date)'::regprocedure), 'FUNCTION cockpit.ler_fila_do_dia', 'FUNCTION public.fila_antes');
  execute replace(replace(pg_get_functiondef('cockpit.ler_fila_do_chat(date)'::regprocedure), 'FUNCTION cockpit.ler_fila_do_chat', 'FUNCTION public.chat_antes'),
                  'cockpit.ler_fila_do_dia', 'public.fila_antes');
  execute replace(pg_get_functiondef('cockpit.ler_relacionamentos(date)'::regprocedure), 'FUNCTION cockpit.ler_relacionamentos', 'FUNCTION public.rel_antes');
end $g$;
"""
# a leitura que o caso l1 do ensaio 8 compara: a de agora sem o campo que a cockpit_8 pôs
L1_DO_8 = """do $g$ begin
  execute replace(replace(pg_get_functiondef('cockpit.ler_relacionamentos(date)'::regprocedure), 'FUNCTION cockpit.ler_relacionamentos', 'FUNCTION public.ler_antes'),
                  $v$'versao_do_registro', i.versao, $v$, '');
end $g$;
"""

EDITAR = "public.como(public.{}(), format('select cockpit.gravar_relacionamento(%s, 0, ''historico'', ''Editado'', null, null, null, null)', (select {} from public.alvo)))"
MARCAR = ("public.como(public.{0}(), format('select cockpit.marcar_reuniao_nao_realizada(%s, ''marcada'', ''{2}'', %s, 0, ''{3}'', %L)', "
          "(select m_{1} from public.alvo), (select r_{1} from public.alvo), public.hoje()))")
# A base mínima dos ensaios 2, 3 e 6, na ordem do run_local_2.sh, com a cockpit_7. Os papéis já existem no servidor
def base_minima():
    geo, aqui = AQUI.parent / "saas_geo", AQUI
    arqs = [geo / "0_auth_minimo_local.sql", *(motor.achar(f"saas_geo_{n}") for n in ("1_membros_e_presenca_em_ia", "2_toda_coleta_em_respostas", "3_leitura_por_funcao", "4_acesso_por_dominio")),
            *(aqui / f"0_{n}_minimo_local.sql" for n in ("banco_central", "fila", "relacionamentos", "lapide", "sem_conexao")), AQUI.parent / "saas_clipping/0_privilegio_padrao_hostil.sql",
            *(motor.achar(f"cockpit_{n}") for n in ("1_painel_e_atividades", "2_fila_de_hoje", "3_relacionamentos")), aqui / "0_deriva_de_grant.sql",
            *(motor.achar(f"cockpit_{n}") for n in ("4_fila_ajustes", "6_data_do_proximo_toque", "7_nao_quero_da_inscricao"))]
    return re.sub(r"^create role .*;$", "", "\n".join(a.read_text(encoding="utf-8") for a in arqs), flags=re.M)


# no ensaio 3, o item sem os dois campos que ganhou depois dele (cockpit_8 e cockpit_12)
SEM_NOVOS = """create function public.sem_novos(j jsonb) returns jsonb language sql as $$
  select j || (select jsonb_object_agg(l.k, coalesce((select jsonb_agg(z.v - 'reuniao' - 'versao_do_registro' order by z.o) from jsonb_array_elements(j -> l.k) with ordinality z(v, o)), '[]'::jsonb))
               from (values ('retomar'), ('com_vendas'), ('historico')) l(k)) $$;
"""


def trocar(t, *pares):
    for a, b, vezes in pares:
        if t.count(a) != vezes:
            raise RuntimeError(f"o ensaio antigo mudou: {a[:60]!r} aparece {t.count(a)} vezes")
        t = t.replace(a, b)
    return t


def caso_antigo(k, depois):
    """O arquivo do ensaio antigo, com a configuração que as funções têm hoje e o que mudou de propósito depois dele."""
    t, vazio, nova = (AQUI / ANTIGOS[k]).read_text(encoding="utf-8"), 'search_path=""', "search_path=pg_catalog, pg_temp"
    conf = [(f"array['{vazio}']\n             and (select", f"array['{nova}']\n             and (select", 1)] if depois else []
    if k == "8":
        return t.replace(vazio, nova)
    if k == "2":  # desde a cockpit_7, quem lê o filtro da pessoa nos Relacionamentos é a relacionamentos_bloqueados()
        return trocar(t, *conf, ("array['cockpit.ler_fila_do_dia(date)', 'cockpit.ler_relacionamentos(date)']", "array['cockpit.ler_fila_do_dia(date)']", 1))
    if k == "3" and depois:
        return trocar(t, *conf, ("max(x.relacionamentos::text)::jsonb", "public.sem_novos(max(x.relacionamentos::text)::jsonb)", 2))
    return t


def par_antigo(k):
    """O que aplicar no banco de antes e no de depois."""
    if k in NA_BASE_MINIMA:  # sem as conferências do começo, que são da cadeia, e sem as duas funções que esta base não tem o que chamar
        return "", SQL[SQL.index(motor.REGIOES[V]):] + "".join(f"drop function cockpit.{ASSIN[r]};\n" for r in (M, C)) + SEM_NOVOS
    # o grant a mais que o ensaio põe sai antes, porque o a3 do ensaio 8 confere quem executa
    return motor.DERIVA.replace("grant ", "revoke ").replace(" to ", " from ") + L1_DO_8, SQL + L1_DO_8


CORRIDAS = [
    motor.corrida(1, [MARCAR.format("um", "x1", "nao_compareceu", "Primeiro")], [MARCAR.format("dois", "x1", "cancelada", "Segundo")]),
    motor.corrida(2, [MARCAR.format("um", "x2", "nao_compareceu", "Primeiro")], [EDITAR.format("dois", "r_x2")]),
    motor.corrida(3, [EDITAR.format("dois", "r_x3")], [MARCAR.format("um", "x3", "nao_compareceu", "Segundo")]),
    motor.corrida(4, [MARCAR.format("um", "x4", "nao_compareceu", "SEGREDO-X4")], [motor.APAGAR.format(motor.pessoa("x4"))]),
    motor.corrida(5, [motor.APAGAR.format(motor.pessoa("x5"))], [MARCAR.format("um", "x5", "nao_compareceu", "SEGREDO-X5")]),
    motor.corrida(6, ["(select public.marcar_opt_out('linkedin:abr-x6'))"], [MARCAR.format("um", "x6", "nao_compareceu", "SEGREDO-X6")]),
    motor.corrida(7, ["(select public.mexer_na_reuniao())"], [MARCAR.format("um", "x7", "nao_compareceu", "Segundo")]),
    motor.corrida(8, ["(select public.trocar_pessoa())"], [MARCAR.format("um", "x8", "nao_compareceu", "Segundo")]),
    motor.corrida(9, ["(select public.mexer_no_relacionamento())"], [MARCAR.format("um", "x9", "nao_compareceu", "Segundo")], ["(select public.mexer_na_outra())"]),
    motor.corrida(10, ["(select public.excluir_a_reuniao())"], [MARCAR.format("um", "x10", "nao_compareceu", "Segundo")]),
    motor.corrida(11, ["(select public.adiar_a_reuniao())"], [MARCAR.format("um", "x11", "nao_compareceu", "Segundo")]),
]
PREPARO_X = motor.APOIO + """
select public.montar('x' || n) from generate_series(1, 11) n \\g /dev/null
select public.nova('x8-nova', 'C-REU2', null) \\g /dev/null
create table public.alvo as select """ + ", ".join(f"public.reu('x{n}') m_x{n}, public.rel('x{n}') r_x{n}" for n in range(1, 12)) + """;
-- a de número 10 tem outra falta, com data: a pessoa já voltaria à Fila por ela
insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('x10'), 'nao_compareceu', '2026-06-10 15:00-03');
create function public.excluir_a_reuniao() returns text language sql as $$ update banco_central.reunioes set excluido_em = now() where id = (select m_x10 from public.alvo) returning 'excluída' $$;
create function public.adiar_a_reuniao() returns text language sql as $$ update banco_central.reunioes set data_reuniao = now() + interval '5 days' where id = (select m_x11 from public.alvo) returning 'adiada' $$;
-- como a apagar_pessoa_lgpd nas linhas de outras pessoas: primeiro o relacionamento, depois a reunião
create function public.mexer_no_relacionamento() returns text language sql as $$ update banco_central.relacionamentos set contexto = 'Outro' where id = (select r_x9 from public.alvo) returning 'relacionamento' $$;
create function public.mexer_na_outra() returns text language sql as $$ update banco_central.reunioes set responsavel = 'Outra pessoa' where id = (select m_x9 from public.alvo) returning 'reunião' $$;
create function public.marcar_opt_out(k text) returns text language sql as $$ update banco_central.pessoas set opt_out = true where chave = k returning 'opt-out' $$;
create function public.mexer_na_reuniao() returns text language sql as $$ update banco_central.reunioes set situacao = 'realizada' where id = (select m_x7 from public.alvo) returning 'realizada' $$;
-- como a juntar_pessoas: segura a pessoa antiga e leva a inscrição e o relacionamento para a nova
create function public.trocar_pessoa() returns text language plpgsql as $$
declare v bigint := (select id from banco_central.pessoas where chave = 'linkedin:abr-x8-nova'); begin
  update banco_central.pessoas set cargo = 'saiu' where chave = 'linkedin:abr-x8';
  update banco_central.inscricoes set pessoa_id = v where fonte_ref = 'x8';
  update banco_central.relacionamentos set pessoa_id = v where id = (select r_x8 from public.alvo);
  return 'trocou';
end $$;
"""
FIM_X = """
create function public.ficou(k text) returns text language plpgsql as $$
declare v text; begin
  execute format('select concat_ws(''/'', m.situacao, r.situacao, r.proximo_passo, r.versao) from public.alvo a left join banco_central.reunioes m on m.id = a.m_%1$s left join banco_central.relacionamentos r on r.id = a.r_%1$s', k) into v;
  return v;
end $$;
do $$
declare r jsonb := '{}'; s jsonb; v record; n int;
begin
  select jsonb_object_agg(z.corrida || z.sessao, z.saiu) into s from (select d.corrida, d.sessao, string_agg(d.v, ' // ') saiu from public.saidas d group by 1, 2) z;
  for v in select * from (values
      ('x1', '^true$', '^PT409[|]', 'nao_compareceu/retomar/Primeiro/1'), ('x2', '^true$', '^PT409[|]', 'nao_compareceu/retomar/Primeiro/1'), ('x3', '^1$', '^PT409[|]', 'marcada/historico/Editado/1'),
      ('x4', '^true$', '^1$', ''), ('x5', '^1$', '^P0002[|]', ''), ('x6', '^opt-out$', '^false$', 'nao_compareceu/retomar/Passo antigo de x6/0'),
      ('x7', '^realizada$', '^PT409[|]', 'realizada/retomar/Passo antigo de x7/0'), ('x8', '^trocou$', '^P0002[|]', 'marcada/retomar/Passo antigo de x8/1'),
      ('x9', '^relacionamento // reunião$', '^PT409[|]', 'marcada/retomar/Passo antigo de x9/1'), ('x10', '^excluída$', '^P0002[|]', 'marcada/retomar/Passo antigo de x10/0'),
      ('x11', '^adiada$', '^22023[|]', 'marcada/retomar/Passo antigo de x11/0')) z(k, a, b, fica) loop
    r := r || jsonb_build_object(v.k, case when s ->> (v.k || 'a') ~ v.a and s ->> (v.k || 'b') ~ v.b and public.ficou(v.k) = v.fica
      then 'ok' else concat_ws(' ', 'FALHOU', public.ficou(v.k), 'a:', coalesce(s ->> (v.k || 'a'), '-'), 'b:', coalesce(s ->> (v.k || 'b'), '-')) end);
  end loop;
  select count(*) into n from banco_central.auditoria where concat(antes, depois) ~ 'SEGREDO-X[456]|Passo antigo de x[45]';
  if n > 0 then r := r || jsonb_build_object('x4', 'FALHOU a trilha guarda ' || n || ' linhas com o texto'); end if;
  raise notice 'ENSAIO corridas: %', r;
end $$;
"""

# (nome, região, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez na região.
V, M, F, C, L = "voltas", "marcar", "fila", "chat", "rel"
motor.REGIOES = {V: "create function cockpit.voltas_a_fila(", M: "create function cockpit.marcar_reuniao_nao_realizada(", F: "create or replace function cockpit.ler_fila_do_dia(",
                 C: "create or replace function cockpit.ler_fila_do_chat(", L: "create or replace function cockpit.ler_relacionamentos(", None: None}
ASSIN = {V: "voltas_a_fila()", M: "marcar_reuniao_nao_realizada(bigint, text, text, bigint, integer, text, date)", F: "ler_fila_do_dia(date)", C: "ler_fila_do_chat(date)", L: "ler_relacionamentos(date)"}
MEMBRO = "  if not coalesce((select saas.e_membro()), false) then\n    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';\n  end if;\n"
BLOQUEIO = "  if exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = p_relacionamento) then\n    return false;\n  end if;\n"
REUNIAO = "  update banco_central.reunioes m set situacao = p_motivo where m.id = p_reuniao and m.situacao = p_situacao_lida\n  returning m.data_reuniao into v_quando;\n  if not found then\n    raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';\n  end if;\n"
FUTURA = "  if p_motivo = 'nao_compareceu' and (v_quando at time zone 'America/Sao_Paulo')::date > v_hoje then\n    raise exception 'cockpit: a reunião ainda não aconteceu' using errcode = '22023';\n  end if;\n"
PROMESSA = "  if not exists (select 1 from cockpit.voltas_a_fila() v where v.inscricao_id = v_inscricao) then\n    raise exception 'cockpit: esta reunião não está mais disponível' using errcode = 'P0002';\n  end if;\n"
TRAVA_P = "  perform 1 from banco_central.pessoas p where p.id = v_pessoa for share;\n"
EMAIL = "  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());\n"
USUARIO = "set_config('app.usuario', v_email, true)"
NOVA = SQL[SQL.index("\n    and not exists (  -- já há outra"):SQL.index("\n    and not exists (select 1 from cockpit.relacionamentos_bloqueados()")]
ORDEM = "order by r2.data_reuniao desc nulls last, r2.id desc"
MUTANTES = [
    ("v_dia_sem_ajuste", V, "cockpit.somar_dias_uteis(r.retomar_em, 0)", "r.retomar_em"),
    *((f"v_sem_canal_{c}", V, f"when '{c}' then '{n}'", f"when '{c}' then null") for c, n in (("linkedin", "LinkedIn"), ("email", "E-mail"), ("whatsapp", "WhatsApp"))),
    ("v_passo_cru", V, "nullif(btrim(r.proximo_passo), '')", "r.proximo_passo"),
    ("v_relacionamento_excluido", V, "banco_central.v_relacionamentos r", "banco_central.relacionamentos r"),
    ("v_inscricao_excluida", V, "banco_central.v_inscricoes i", "banco_central.inscricoes i"),
    ("v_inscricao_de_outra_pessoa", V, " and i.pessoa_id = r.pessoa_id", ""),
    ("v_cadencia_excluida", V, "  join banco_central.v_cadencias c on c.id = i.cadencia_id\n", ""),
    ("v_so_cadencia_em_andamento", V, "c.id = i.cadencia_id", "c.id = i.cadencia_id and c.situacao = 'em_andamento'"),
    ("v_so_andamento_reuniao_marcada", V, "i.pessoa_id = r.pessoa_id", "i.pessoa_id = r.pessoa_id and i.andamento = 'Reunião marcada'"),
    ("v_reuniao_excluida", V, "from banco_central.v_reunioes r2", "from banco_central.reunioes r2"),
    ("v_reuniao_mais_velha", V, ORDEM, ORDEM.replace("data_reuniao desc", "data_reuniao")),
    ("v_reuniao_sem_data_primeiro", V, ORDEM, ORDEM.replace(" nulls last", "")),
    ("v_empate_pela_primeira", V, ORDEM, ORDEM.replace("r2.id desc", "r2.id")),
    ("v_sem_a_reuniao_nova", V, NOVA, ""), ("v_nova_sem_em_agendamento", V, "n.situacao in ('em_agendamento', 'marcada')", "n.situacao in ('marcada')"),
    ("v_nova_sem_marcada", V, "n.situacao in ('em_agendamento', 'marcada')", "n.situacao in ('em_agendamento')"),
    ("v_nova_so_sem_data", V, "n.situacao in ('em_agendamento', 'marcada')", "n.situacao in ('em_agendamento', 'marcada') and n.data_reuniao is null"),
    ("v_nova_sem_a_realizada", V, "\n             or (n.situacao = 'realizada' and n.data_reuniao is null and n.id > re.id)", ""),
    ("v_nova_realizada_de_antes", V, " and n.data_reuniao is null and n.id > re.id", " and n.id > re.id"), ("v_nova_realizada_sem_ordem", V, " and n.id > re.id", ""),
    ("v_nova_excluida", V, "from banco_central.v_reunioes n", "from banco_central.reunioes n"), ("v_nova_de_qualquer_um", V, "where n.inscricao_id = i.id\n        and", "where"),
    ("v_qualquer_reuniao", V, "    limit 1) re", "    ) re"),
    ("v_qualquer_situacao", V, "r.situacao = 'retomar' and ", ""),
    ("v_sem_dia", V, " and r.retomar_em is not null", ""),
    ("v_so_nao_compareceu", V, "('nao_compareceu', 'cancelada')", "('nao_compareceu')"), ("v_so_cancelada", V, "('nao_compareceu', 'cancelada')", "('cancelada')"),
    *((f"v_{s}_volta", V, "('nao_compareceu', 'cancelada')", f"('nao_compareceu', 'cancelada', '{s}')") for s in ("realizada", "marcada", "em_agendamento")),
    ("v_sem_bloqueio", V, "\n    and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)", ""),
    ("v_bloqueio_so_da_pessoa", V, "cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id", "cockpit.pessoas_bloqueadas() b where b.pessoa_id = r.pessoa_id"),
    ("v_dia_mais_tarde", V, "order by i.id, r.retomar_em, r.id", "order by i.id, r.retomar_em desc, r.id"),
    ("v_uma_linha_por_relacionamento", V, "select distinct on (i.id) i.id", "select i.id"),

    ("m_sem_membro", M, MEMBRO, ""), ("m_membro_sem_coalesce", M, "if not coalesce((select saas.e_membro()), false) then", "if not (select nullif(saas.e_membro(), false)) then"),
    ("m_membro_depois", M, MEMBRO, "", "\n  -- as travas da", "\n" + MEMBRO + "  -- as travas da"),
    ("m_motivo_livre", M, "p_motivo is null or p_motivo not in ('nao_compareceu', 'cancelada')", "false"), ("m_motivo_nulo", M, "p_motivo is null or ", ""),
    ("m_motivo_realizada", M, "p_motivo not in ('nao_compareceu', 'cancelada')", "p_motivo not in ('nao_compareceu', 'cancelada', 'realizada')"),
    ("m_sem_cancelada", M, "p_motivo not in ('nao_compareceu', 'cancelada')", "p_motivo not in ('nao_compareceu')"),
    ("m_sem_nao_compareceu", M, "p_motivo not in ('nao_compareceu', 'cancelada')", "p_motivo not in ('cancelada')"),
    ("m_lida_livre", M, "p_situacao_lida is null or p_situacao_lida not in ('em_agendamento', 'marcada', 'realizada')", "false"), ("m_lida_nula", M, "p_situacao_lida is null or ", ""),
    *((f"m_lida_sem_{s}", M, f"'{s}'", "'x'") for s in ("em_agendamento", "marcada", "realizada")),
    *((f"m_lida_{s}", M, "('em_agendamento', 'marcada', 'realizada')", f"('em_agendamento', 'marcada', 'realizada', '{s}')") for s in ("nao_compareceu", "cancelada")),
    ("m_sem_passo", M, "v_passo is null or ", ""), ("m_passo_2001", M, "> 2000", "> 2001"), ("m_passo_1999", M, "> 2000", "> 1999"),
    ("m_passo_apara_so_espaco", M, "btrim(p_proximo_passo, E' \\t\\r\\n')", "btrim(p_proximo_passo)"),
    ("m_erro_com_o_motivo", M, "raise exception 'cockpit: motivo fora da lista'", "raise exception 'cockpit: % fora da lista', p_motivo"),
    ("m_erro_com_a_lida", M, "raise exception 'cockpit: situação da reunião fora da lista'", "raise exception 'cockpit: % fora da lista', p_situacao_lida"),
    ("m_erro_com_o_passo", M, "using errcode = '22023';\n  end if;\n  if p_retomar_em", "using errcode = '22023', detail = p_proximo_passo;\n  end if;\n  if p_retomar_em"),
    ("m_sem_o_dia", M, "p_retomar_em is null or ", ""), ("m_dia_ontem", M, "between v_hoje and", "between v_hoje - 1 and"), ("m_dia_so_amanha", M, "between v_hoje and", "between v_hoje + 1 and"),
    ("m_dia_sem_teto", M, "'2099-12-31'", "'infinity'"), ("m_dia_2098", M, "'2099-12-31'", "'2098-12-31'"),
    ("m_pessoa_sem_trava", M, TRAVA_P, ""), ("m_pessoa_key_share", M, "for share", "for key share"),
    ("m_relacionamento_sem_trava", M, "r.excluido_em is null for update", "r.excluido_em is null"), ("m_reuniao_sem_trava", M, "m.excluido_em is null for update", "m.excluido_em is null"),
    ("m_pessoa_trocada_passa", M, " and r.pessoa_id = v_pessoa", ""), ("m_relacionamento_excluido", M, " and r.excluido_em is null", ""),
    ("m_reuniao_de_outra", M, " and m.inscricao_id = v_inscricao", ""), ("m_reuniao_excluida", M, " and m.excluido_em is null", ""),
    ("m_indisponivel_calada", M, "  if not found then\n    raise exception 'cockpit: esta reunião não está mais disponível' using errcode = 'P0002';\n  end if;\n", ""),
    ("m_erro_diz_o_motivo", M, "não está mais disponível' using errcode = 'P0002';\n  end if;\n  select lower", "não está mais disponível' using errcode = 'P0002', detail = coalesce(v_pessoa::text, '');\n  end if;\n  select lower"),
    ("m_email_como_esta", M, "lower(u.email)", "u.email"), ("m_email_do_jwt", M, EMAIL, "  v_email := lower(auth.jwt() ->> 'email');\n"),
    ("m_sem_app_usuario", M, USUARIO + ", ", ""), ("m_app_usuario_so_se_vazio", M, USUARIO, "set_config('app.usuario', coalesce(nullif(current_setting('app.usuario', true), ''), v_email), true)"),
    ("m_app_usuario_na_conexao", M, USUARIO, "set_config('app.usuario', v_email, false)"), ("m_app_origem_na_conexao", M, "set_config('app.origem', 'cockpit', true)", "set_config('app.origem', 'cockpit', false)"),
    ("m_sem_origem", M, ", set_config('app.origem', 'cockpit', true)", ""),
    ("m_situacao_lida_nao_trava", M, " and m.situacao = p_situacao_lida", ""), ("m_reuniao_calada", M, REUNIAO, REUNIAO.split("  if not found")[0]),
    ("m_sempre_nao_compareceu", M, "set situacao = p_motivo", "set situacao = 'nao_compareceu'"),
    ("m_bloqueio_antes_da_reuniao", M, REUNIAO, "", BLOQUEIO, BLOQUEIO + REUNIAO),
    ("m_sem_bloqueio", M, BLOQUEIO, ""), ("m_bloqueado_diz_que_gravou", M, "return false", "return true"), ("m_gravou_diz_bloqueado", M, "return true", "return false"),
    ("m_sem_mudar_a_situacao", M, "set situacao = 'retomar', proximo_passo", "set proximo_passo"), ("m_sem_gravar_o_passo", M, " proximo_passo = v_passo,", ""),
    ("m_passo_cru", M, "proximo_passo = v_passo", "proximo_passo = p_proximo_passo"), ("m_sem_gravar_o_dia", M, " retomar_em = p_retomar_em,", ""), ("m_deixa_o_mes", M, ", retomar_mes = null", ""),
    ("m_versao_nao_trava", M, " and r.versao = p_versao", ""),
    ("m_futura_passa", M, FUTURA, ""), ("m_futura_recusa_hoje", M, "::date > v_hoje then", "::date >= v_hoje then"), ("m_futura_so_depois_de_amanha", M, "::date > v_hoje then", "::date > v_hoje + 1 then"),
    ("m_futura_no_dia_de_londres", M, "(v_quando at time zone 'America/Sao_Paulo')", "(v_quando at time zone 'UTC')"), ("m_futura_recusa_cancelada", M, "p_motivo = 'nao_compareceu' and (v_quando", "(v_quando"),
    ("m_futura_sem_data_recusa", M, "::date > v_hoje then", "::date > v_hoje is not false then"), ("m_futura_so_para_quem_nao_esta_bloqueado", M, FUTURA, "", "    return false;\n  end if;\n", "    return false;\n  end if;\n" + FUTURA),
    ("m_futura_com_a_data_de_antes_das_travas", M, "\n  returning m.data_reuniao into v_quando;", ";", "\n  -- as travas da", "\n  select m.data_reuniao into v_quando from banco_central.reunioes m where m.id = p_reuniao;\n  -- as travas da"),
    ("m_sem_a_promessa", M, PROMESSA, ""), ("m_promessa_de_qualquer_um", M, " where v.inscricao_id = v_inscricao)", ")"),

    ("f_volta_nao_entra", F, "(v.inscricao_id is not null\n", "(false\n"),
    ("f_volta_repete_o_enviado", F, "      and a.volta_em is null  -- com o retorno marcado, o dia dele vale no lugar do toque da cadência\n", ""),
    ("f_volta_repete_o_planejado", F, "      and a.volta_em is null\n      -- só vale", "      -- só vale"),
    ("f_sem_o_dia_marcado", F, "\n    union all\n    select a.id, null, a.volta_canal, a.volta_em from ativas a where a.volta_em is not null", ""),
    ("f_dia_para_todas", F, " from ativas a where a.volta_em is not null", " from ativas a"),
    ("f_sem_o_canal", F, "select a.id, null, a.volta_canal,", "select a.id, null, null,"), ("f_com_passo", F, "select a.id, null, a.volta_canal,", "select a.id, 1, a.volta_canal,"),
    ("f_chaves_em_todos", F, "case when i.reuniao is null then '{}'::jsonb\n                     else ", "case when true then "),
    ("f_sem_o_motivo", F, "'reuniao_nao_realizada', i.reuniao, ", ""), ("f_sem_o_passo", F, ", 'proximo_passo', i.proximo_passo", ""),
    ("f_outra_versao", F, "'versao', 'cockpit_2'", "'versao', 'cockpit_12'"),
    ("c_com_o_passo", C, "x.v - 'proximo_passo'", "x.v"), ("c_sem_o_motivo", C, "x.v - 'proximo_passo'", "x.v - 'proximo_passo' - 'reuniao_nao_realizada'"),
    ("c_outra_ordem", C, "order by x.o", "order by x.o desc"), ("c_lista_nula", C, "coalesce(jsonb_agg(x.v - 'proximo_passo' order by x.o), '[]'::jsonb)", "jsonb_agg(x.v - 'proximo_passo' order by x.o)"),
    ("c_so_as_de_hoje", C, "(values ('vence_hoje'), ('atrasadas')) l(k)", "(values ('vence_hoje')) l(k)"), ("c_so_as_atrasadas", C, "(values ('vence_hoje'), ('atrasadas')) l(k)", "(values ('atrasadas')) l(k)"),
    ("l_sem_a_reuniao", L, "'reuniao', i.reuniao, ", ""), ("l_reuniao_e_o_relacionamento", L, "'reuniao', i.reuniao, ", "'reuniao', i.id, "),

    *((f"{r}_definer", r, "security invoker", "security definer") for r in (V,)), *((f"{r}_invoker", r, "security definer", "security invoker") for r in (M, F, C, L)),
    *((f"{r}_volatil", r, "\nstable\n", "\nvolatile\n") for r in (V, F, C, L)), ("marcar_estavel", M, "\nvolatile\n", "\nstable\n"),
    *((f"{r}_sem_search_path", r, "\nset search_path = pg_catalog, pg_temp\n", "\n") for r in (V, M, F, C, L)),
    *((f"{r}_{p}_executa", None, "FIM", f"\ngrant execute on function cockpit.{ASSIN[r]} to {p};\n") for r in (V, M, F, C, L) for p in ("anon", "service_role", "public")),
    ("voltas_authenticated_executa", None, "FIM", "\ngrant execute on function cockpit.voltas_a_fila() to authenticated;\n"),
    # sem o revoke, vale o privilégio padrão hostil, ou o grant a mais, que o ensaio põe no banco
    *((f"{r}_sem_revoke", None, f"revoke all on function cockpit.{ASSIN[r]} from public, anon, authenticated, service_role;\n", "") for r in (V, F, C, L)),
    ("marcar_sem_revoke", None, f"revoke all on function cockpit.{ASSIN[M]}\n  from public, anon, authenticated, service_role;\n", ""),
    *((f"{r}_sem_grant", None, f"grant execute on function cockpit.{ASSIN[r]} to authenticated;\n", "") for r in (M, F, C, L)),
]
EQUIVALENTES = {
    "v_marcada_volta": "a reunião em aberto já tira a pessoa pela regra da reunião nova, que a encontra também quando é a última",
    "v_em_agendamento_volta": "o mesmo da v_marcada_volta",
}

# Cada pasta /b/<nome> tem o aplicar.sql e o roteiro; roda num banco próprio e deixa o que saiu em saida.txt
UM = """d=$1; n=$(basename $d); export PGOPTIONS='-c statement_timeout=300s'
p="psql -U postgres -v ON_ERROR_STOP=1 -q"
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1  # o que sobrou de uma rodada interrompida
psql -U postgres -q -c "create database $n template $(cat $d/base)" > $d/saida.txt 2>&1
if $p -d $n -1 -f $d/aplicar.sql > $d/aplicou.txt 2>&1; then
  echo APLICOU >> $d/saida.txt
  for f in $(cat $d/roteiro); do
    if [ $f != corridas ]; then
      if $p -d $n -f /e/$f.sql >> $d/saida.txt 2>&1 || [ $f != casos_do_mutante ]; then continue; else break; fi
    fi
    $p -d $n -f /e/preparo_x.sql >> $d/saida.txt 2>&1
    for c in 1 2 3 4 5 6 7 8 9 10 11; do
      $p -d $n -f /e/x$c.a.sql >> $d/saida.txt 2>&1 & a=$!
      $p -d $n -f /e/x$c.b.sql >> $d/saida.txt 2>&1
      wait $a
    done
    $p -d $n -f /e/fim_x.sql >> $d/saida.txt 2>&1
  done
else cat $d/aplicou.txt >> $d/saida.txt; fi
psql -U postgres -q -c "drop database if exists $n (force)" > /dev/null 2>&1
"""


# O mutante morto num caso para ali: a chamada que anota o caso com falha derruba o arquivo, e as corridas só rodam para quem passou por todos
PARA = """create or replace procedure public.caso(p_k text, p_falhas text) language plpgsql as $$ begin
  insert into public.casos values (p_k, coalesce(nullif(p_falhas, ''), 'ok'));
  if p_falhas <> '' then raise notice 'ENSAIO mutante: %', jsonb_build_object(p_k, left(p_falhas, 300)); raise exception 'parou no primeiro caso com falha'; end if;
end $$;
"""


def rodar(bancos):
    """{nome: (sql, roteiro)} -> {nome: o que saiu}. 4 bancos por vez dentro do container."""
    casos = (AQUI / "12_reuniao_nao_realizada.sql").read_text(encoding="utf-8")
    arqs = {"e/um.sh": UM, "e/casos.sql": APOIO_9 + casos, "e/casos_do_mutante.sql": APOIO_9 + PARA + re.sub(r"^\\set ON_ERROR_STOP.*$", "", casos, flags=re.M), "e/preparo_x.sql": PREPARO_X, "e/fim_x.sql": FIM_X}
    arqs |= {f"e/c{k}_{q}.sql": caso_antigo(k, q == "depois") for k in ANTIGOS for q in ("antes", "depois")}
    for i, (a, b) in enumerate(CORRIDAS, 1):
        arqs |= {f"e/x{i}.a.sql": a, f"e/x{i}.b.sql": b}
    for n, (sql, roteiro) in bancos.items():
        arqs |= {f"b/{n}/aplicar.sql": sql, f"b/{n}/roteiro": roteiro, f"b/{n}/base": "base_minima" if n.split("_")[-1] in NA_BASE_MINIMA and n[0] in "ad" else "s01_teste_base"}
    motor.docker("exec", "-i", motor.NOME, "tar", "-x", "-C", "/", entrada=motor.tar(arqs))
    r = motor.docker("exec", motor.NOME, "sh", "-c", "ls -d /b/* | xargs -P 4 -n 1 bash /e/um.sh; "
                     "for d in /b/*; do echo \"=====$(basename $d)\"; cat $d/saida.txt; done", checar=False)
    partes = re.split(r"^=====(\w+)\n", r.stdout, flags=re.M)
    return dict(zip(partes[1::2], partes[2::2]))


def ler(texto, casos=CASOS):
    """(erro ao aplicar ou '', {caso: resultado}). Sem a lista de casos, os que saíram."""
    # tempo esgotado também é do banco: não conta como caso que falhou nem como mutante morto
    caiu = next((x for x in texto.splitlines() if motor.INFRA.search(x) or "statement timeout" in x), None)
    if caiu:
        return "o banco falhou: " + caiu[:300], {}
    if "APLICOU\n" not in texto:
        return " ".join(texto.split())[-300:] or "sem saída", {}
    r = {}
    for m in re.finditer(r"ENSAIO \w+: (\{.*\})", texto):
        r |= json.loads(m.group(1))
    erros = " ".join(x for x in texto.splitlines() if "ERROR" in x)[:1500]
    return "", {c: r.get(c, "NÃO RODOU: " + erros) for c in casos or r or ["nenhum"]}


def main():
    trocas = [m for m in MUTANTES if sys.argv[1:2] == ["mutantes"] and (not sys.argv[2:] or m[0] in sys.argv[2:])]
    nomes = [m[0] for m in MUTANTES]
    erros = [f"{m[0]}: {e}" for m in MUTANTES for _, e in [motor.mutar(m)] if e]
    erros += [f"nome repetido: {n}" for n in set(nomes) if nomes.count(n) > 1] + [f"equivalente sem mutante: {n}" for n in EQUIVALENTES if n not in nomes]
    if erros:
        print("\n".join(erros))
        return 1
    try:
        motor.subir()
        if "1" not in motor.docker("exec", motor.NOME, "psql", "-U", "postgres", "-tAc", "select 1 from pg_database where datname = 'base_minima'").stdout:
            motor.docker("exec", motor.NOME, "psql", "-U", "postgres", "-q", "-c", "create database base_minima")
            motor.docker("exec", "-i", motor.NOME, "psql", "-U", "postgres", "-d", "base_minima", "-v", "ON_ERROR_STOP=1", "-q", "-1", entrada=base_minima())
        papel = "grant usage, create on schema cockpit to outro_dono; grant usage on schema banco_central to outro_dono; set local role outro_dono;\n"
        outro = "do $g$ begin execute replace(pg_get_functiondef('cockpit.{0}'::regprocedure), 'begin', 'begin /* mexida */'); end $g$;\n"
        travas = {"t1": (SQL + SQL, "cockpit_12: já aplicada"),
                  **{f"t{i}": (outro.format(f) + SQL, f"a cockpit.{f} não é a versão conferida") for i, f in enumerate(TROCADAS, 2)},
                  "t5": ("alter function cockpit.somar_dias_uteis(date, integer) rename to outra;\n" + SQL, "falta a cockpit.somar_dias_uteis"),
                  "t6": (papel + SQL, "cockpit_12: aplique como o dono"),
                  "t7": ("alter table banco_central.reunioes disable trigger zz_auditoria;\n" + SQL, "falta um gatilho"),
                  "t8": ("alter table banco_central.relacionamentos disable trigger d_versao;\n" + SQL, "falta um gatilho")}
        recusa = SQL + "revoke execute on function cockpit.ler_fila_do_dia(date) from authenticated;\n"
        bancos = {"original": (SQL, "casos corridas"), "recusada": (recusa, "casos"), **{k: (v[0], "") for k, v in travas.items()}, **{f"m_{i}": (motor.mutar(m)[0], "casos_do_mutante corridas") for i, m in enumerate(trocas)}}
        for k in ANTIGOS:
            antes, depois = par_antigo(k)
            bancos |= {f"antes_{k}": (antes, f"c{k}_antes"), f"depois_{k}": (depois, f"c{k}_depois")}
        saida = rodar(bancos)
        boas = [k for k, (_, msg) in travas.items() if msg in saida[k] and "APLICOU" not in saida[k]]
        falha, r = ler(saida["original"])
        ok = not falha and len(boas) == len(travas) and all(v == "ok" for v in r.values())
        print(f"cockpit_12: {sum(v == 'ok' for v in r.values())} de {len(CASOS)} casos ok; travas {len(boas)} de {len(travas)}")
        for m in re.finditer(r"NOTAS cockpit_12: (\{.*\})", saida["original"]):
            notas = json.loads(m.group(1))
            print("  antes e depois de marcar 2 de 3 reuniões realizadas: " + "; ".join(f"{k} {v} -> {notas['depois'][k]}" for k, v in notas["antes"].items()))
        for k, v in r.items():
            if v != "ok":
                print(f"  {k}: {v[:1500]}")
        if falha:
            print(f"  NÃO APLICOU: {falha}")
        for k in travas:
            if k not in boas:
                print(f"  {k}: {saida[k][:300]}")
        falha_r, lidos = ler(saida["recusada"])
        passaram = [k for k in LEEM_A_FILA if lidos.get(k) == "ok"]
        outros = [k for k in ("m1", "m4", "m8") if lidos.get(k) != "ok"]  # o resto do banco segue de pé: a falha é da leitura
        ok = ok and not falha_r and not passaram and not outros
        print(f"  com a leitura da Fila recusada: {len(LEEM_A_FILA) - len(passaram)} de {len(LEEM_A_FILA)} casos que a leem falham" + (f"; passaram: {passaram}; {falha_r} {outros}" if falha_r or passaram or outros else ""))
        for k, arq in ANTIGOS.items():
            (fa, a), (fd, d) = ler(saida[f"antes_{k}"], None), ler(saida[f"depois_{k}"], None)
            igual = not fa and not fd and a == d and all(str(v).startswith("ok") for v in a.values())
            ok = ok and igual
            print(f"  {arq}: {len(a)} casos, {'ok e iguais antes e depois' if igual else 'DIFERENTE OU COM FALHA'}")
            if not igual:
                print("\n".join(f"    {c}: antes {str(a.get(c))[:400]} | depois {str(d.get(c))[:400]}" for c in sorted({*a, *d}) if a.get(c) != d.get(c) or not str(a.get(c)).startswith("ok")) or f"    {fa} | {fd}")
        vivos, mortos = [], 0
        for i, (nome, *_) in enumerate(trocas):
            falha, r = ler(saida[f"m_{i}"])
            if falha:
                erros.append(f"{nome}: não aplicou: {falha}")
                continue
            em = sorted(k for k, v in r.items() if v != "ok" and not v.startswith("NÃO RODOU")) or [v[:160] for v in r.values() if v != "ok"][:1]
            if (nome in EQUIVALENTES) == bool(em):
                (erros if em else vivos).append(f"{nome} (equivalente que morreu em {em})" if em else nome)
            else:
                mortos += bool(em)
            print(f"  {nome}: {'morreu em ' + ', '.join(em) if em else 'VIVO' + (', equivalente' if nome in EQUIVALENTES else '')}")
        if trocas:
            print(f"mutantes: {len(trocas)}; mortos: {mortos}; equivalentes: {len(EQUIVALENTES)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if ok and not vivos and not erros else 1
    finally:
        if not motor.FIXO:
            motor.docker("rm", "-fv", motor.NOME, checar=False)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
