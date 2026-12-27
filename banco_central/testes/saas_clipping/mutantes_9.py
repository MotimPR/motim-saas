"""Mutantes da saas_clipping_9 (MOT-515): cada um tira ou afrouxa uma guarda da migração (um check, uma chave, um gatilho,
um revoke, um grant, a RLS, a guarda de membro, um pedaço da regra do ritmo ou do histórico) e tem de morrer no ensaio
9_metas_por_ciclo.sql. O motor é o do mutantes_6.py (um Postgres 17 descartável, um banco clonado por mutante); aqui mudam
a migração, o ensaio, a base (com a 6, a 7, a 4, a 5 e a 8 aplicadas, a ordem de produção) e a lista.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_9.py
Sai 0 só se todos os mutantes morrerem, os equivalentes seguirem vivos e o original passar.
"""
import importlib.util
import os
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("mutantes_6", AQUI / "mutantes_6.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)

motor.BASE = [*motor.BASE, motor.ARQ, *(next(motor.MIG.glob(f"*_saas_clipping_{n}_*.sql")) for n in (7, 4, 5, 8))]
NOME_DA_9 = "saas_clipping_9_metas_por_ciclo.sql"  # com data em migracoes/ ou, se ainda não aplicada, em a_aplicar/
motor.ARQ = next(motor.MIG.glob(f"*_{NOME_DA_9}"), motor.MIG / "a_aplicar" / NOME_DA_9)
motor.ENSAIO = AQUI / "9_metas_por_ciclo.sql"
motor.NOME = f"saas-clipping-mutantes9-{os.getpid()}"
motor.NUMERO = 9
motor.CASOS = {f"c{i}" for i in range(1, 17)}

ROTAS = {
    "definir_ciclo": "(text, date, date)",
    "corrigir_ciclo": "(bigint, date, date, text)",
    "excluir_ciclo": "(bigint, text)",
    "definir_meta": "(bigint, text, integer, text)",
    "listar_metas": "(text)",
    "listar_historico_de_metas": "(text)",
}
INTERNAS = {
    "manter_ciclo_meses": "()",
    "gravar_meta_historico": "()",
    "guardar_historico_das_metas": "()",
    "motivo_da_mudanca": "(text, boolean)",
    "marcar_quem_mudou": "()",
}
CABECALHO = {
    "definir_ciclo": "create function clipping.definir_ciclo(p_marca text, p_inicio date, p_fim date) returns bigint\nlanguage plpgsql\nvolatile\n",
    "corrigir_ciclo": "create function clipping.corrigir_ciclo(p_id bigint, p_inicio date, p_fim date, p_motivo text) returns bigint\nlanguage plpgsql\nvolatile\n",
    "excluir_ciclo": "create function clipping.excluir_ciclo(p_id bigint, p_motivo text) returns void\nlanguage plpgsql\nvolatile\n",
    "definir_meta": "create function clipping.definir_meta(p_ciclo_id bigint, p_indicador text, p_valor integer, p_motivo text default null)\nreturns void\nlanguage plpgsql\nvolatile\n",
    "manter_ciclo_meses": "create function clipping.manter_ciclo_meses() returns trigger\nlanguage plpgsql\n",
    "gravar_meta_historico": "create function clipping.gravar_meta_historico() returns trigger\nlanguage plpgsql\n",
}
SO_MEMBRO = {
    "definir_ciclo": "raise exception 'só membro cadastra ciclo'",
    "corrigir_ciclo": "raise exception 'só membro corrige ciclo'",
    "excluir_ciclo": "raise exception 'só membro exclui ciclo'",
    "definir_meta": "raise exception 'só membro cadastra meta'",
}
TABELAS = ["ciclos", "ciclo_meses", "metas", "meta_historico"]
GUARDA = "  if not (select saas.e_membro()) then\n    "
REINICIA = "  perform clipping.motivo_da_mudanca(null, false);\n"

M = []

# ---- a forma do ciclo
M += [
    ("ciclo_qualquer_dia_de_fim", "  constraint ciclos_fim_ultimo_dia check (extract(day from fim + 1) = 1),\n", ""),
    ("ciclo_fim_a_partir_do_28", "check (extract(day from fim + 1) = 1)", "check (extract(day from fim) >= 28)"),
    ("ciclo_fim_no_dia_1", "check (extract(day from fim + 1) = 1)", "check (extract(day from fim + 1) = 1 or extract(day from fim) = 1)"),
    ("ciclo_sem_duracao", "check (meses is not null and meses between 1 and 24)", "check (true)"),
    ("ciclo_de_25_meses", "meses between 1 and 24)", "meses between 1 and 25)"),
    ("ciclo_de_zero_mes", "meses between 1 and 24)", "meses between 0 and 24)"),
    ("ciclo_minimo_de_2_meses", "meses between 1 and 24)", "meses between 2 and 24)"),
    ("ciclo_sem_teto", "check (inicio >= date '2020-01-01' and fim < date '2101-01-01')", "check (inicio >= date '2020-01-01')"),
    ("ciclo_sem_piso", "check (inicio >= date '2020-01-01' and fim < date '2101-01-01')", "check (fim < date '2101-01-01')"),
    ("meses_um_a_mais", "- extract(month from inicio) + 1)::integer", "- extract(month from inicio) + 2)::integer"),
    ("meses_sem_o_ano", "((extract(year from fim) - extract(year from inicio)) * 12 + extract(month from fim)", "(extract(month from fim)"),
    ("meses_ano_de_10_meses", "extract(year from inicio)) * 12 +", "extract(year from inicio)) * 10 +"),
]

# ---- um ciclo por vez
M += [
    ("sem_chave_dos_meses", "  primary key (marca, mes),\n", ""),
    ("chave_dos_meses_com_o_ciclo", "primary key (marca, mes),", "primary key (marca, mes, ciclo_id),"),
    ("chave_dos_meses_sem_cliente", "primary key (marca, mes),", "primary key (mes),"),
    ("meses_so_no_insert", "create trigger ciclos_meses after insert or update on clipping.ciclos", "create trigger ciclos_meses after insert on clipping.ciclos"),
    ("meses_so_no_update", "create trigger ciclos_meses after insert or update on clipping.ciclos", "create trigger ciclos_meses after update on clipping.ciclos"),
    ("sem_gatilho_dos_meses", "create trigger ciclos_meses after insert or update on clipping.ciclos\n  for each row execute function clipping.manter_ciclo_meses();\n", ""),
    ("correcao_nao_limpa_os_meses", "    delete from clipping.ciclo_meses where ciclo_id = old.id;\n", ""),
    ("so_o_primeiro_mes", "generate_series(new.inicio::timestamp, new.fim::timestamp, interval '1 month') g(mes);", "generate_series(new.inicio::timestamp, new.inicio::timestamp, interval '1 month') g(mes);"),
    ("sem_o_ultimo_mes", "generate_series(new.inicio::timestamp, new.fim::timestamp, interval '1 month') g(mes);", "generate_series(new.inicio::timestamp, new.fim::timestamp - interval '1 month', interval '1 month') g(mes);"),
    ("meses_de_dois_em_dois", "new.fim::timestamp, interval '1 month') g(mes);", "new.fim::timestamp, interval '2 month') g(mes);"),
    ("conflito_sem_o_id_do_outro", "detail = 'ciclo ' || coalesce(v_outro::text, '?');", "detail = 'ciclo';"),
    ("conflito_com_o_ultimo_mes", "order by cm.mes limit 1;", "order by cm.mes desc limit 1;"),
    ("conflito_com_outro_codigo", "using errcode = '23505', detail = 'ciclo '", "using errcode = '23514', detail = 'ciclo '"),
    ("meses_sem_cascata", "on delete cascade,\n  constraint ciclo_meses_dia_1", ",\n  constraint ciclo_meses_dia_1"),
    ("meses_sem_cliente_na_chave_estrangeira", "constraint ciclo_meses_ciclo foreign key (marca, ciclo_id) references clipping.ciclos (marca, id) on delete cascade",
     "constraint ciclo_meses_ciclo foreign key (ciclo_id) references clipping.ciclos (id) on delete cascade"),
    ("mes_em_qualquer_dia", "  constraint ciclo_meses_dia_1 check (extract(day from mes) = 1)\n", "  constraint ciclo_meses_dia_1 check (true)\n"),
    ("ciclo_sem_cliente_na_chave_estrangeira", "  marca          text not null references clipping.clientes (marca),\n  inicio ", "  marca          text not null,\n  inicio "),
]

# ---- as metas
M += [
    ("meta_repetida_no_ciclo", "  constraint metas_uma_por_indicador unique (ciclo_id, indicador),\n", ""),
    ("meta_unica_por_cliente", "unique (ciclo_id, indicador),", "unique (marca, indicador),"),
    ("meta_unica_por_ciclo", "unique (ciclo_id, indicador),", "unique (ciclo_id),"),
    ("meta_sem_cliente_na_chave_estrangeira", "constraint metas_ciclo foreign key (marca, ciclo_id) references clipping.ciclos (marca, id) on delete cascade",
     "constraint metas_ciclo foreign key (ciclo_id) references clipping.ciclos (id) on delete cascade"),
    ("meta_sem_cascata", "on delete cascade,\n  constraint metas_indicador", ",\n  constraint metas_indicador"),
    ("indicador_a_mais", "'entrevistas', 'backlinks')),", "'entrevistas', 'backlinks', 'porta_voz')),"),
    ("indicador_qualquer", "constraint metas_indicador check (indicador in (", "constraint metas_indicador check (true or indicador in ("),
    ("indicador_sem_caixa", "constraint metas_indicador check (indicador in (", "constraint metas_indicador check (lower(indicador) in ("),
    ("indicador_com_espaco", "constraint metas_indicador check (indicador in (", "constraint metas_indicador check (btrim(indicador) in ("),
    ("indicador_vazio", "constraint metas_indicador check (indicador in (\n    'total',", "constraint metas_indicador check (indicador in (\n    '', 'total',"),
    ("sem_o_regional", "'tier_2_especializado', 'tier_2_regional', 'tier_3'", "'tier_2_especializado', 'tier_3'"),
    ("sem_o_especializado", "'tier_2', 'tier_2_especializado', 'tier_2_regional'", "'tier_2', 'tier_2_regional'"),
    ("sem_backlinks", "'entrevistas', 'backlinks')),", "'entrevistas')),"),
    ("sem_tier_3", "'tier_2_regional', 'tier_3', 'entrevistas'", "'tier_2_regional', 'entrevistas'"),
    ("meta_zero", "check (valor between 1 and 100000)", "check (valor between 0 and 100000)"),
    ("meta_negativa", "check (valor between 1 and 100000)", "check (valor <= 100000)"),
    ("meta_sem_teto", "check (valor between 1 and 100000)", "check (valor >= 1)"),
    ("meta_teto_baixo", "check (valor between 1 and 100000)", "check (valor between 1 and 99999)"),
    ("meta_minima_de_2", "check (valor between 1 and 100000)", "check (valor between 2 and 100000)"),
    ("aceita_o_mesmo_valor", "    if p_valor = v_atual then\n      raise exception 'a meta já é esta' using errcode = '23514';\n    end if;\n", ""),
    ("tirar_o_que_nao_existe", "    if p_valor is null then\n      raise exception 'não há meta deste indicador para tirar' using errcode = 'P0002';\n    end if;\n", ""),
    ("meta_em_ciclo_inexistente", "  if v_marca is null then\n    raise exception 'ciclo inexistente' using errcode = 'P0002';\n  end if;\n", ""),
    ("troca_vira_retirada", "      update clipping.metas set valor = p_valor\n       where ciclo_id = p_ciclo_id and indicador = p_indicador;",
     "      delete from clipping.metas where ciclo_id = p_ciclo_id and indicador = p_indicador;"),
    ("troca_em_todos_os_indicadores", "valor = p_valor\n       where ciclo_id = p_ciclo_id and indicador = p_indicador;", "valor = p_valor\n       where ciclo_id = p_ciclo_id;"),
    ("retirada_de_todos_os_indicadores", "      delete from clipping.metas where ciclo_id = p_ciclo_id and indicador = p_indicador;", "      delete from clipping.metas where ciclo_id = p_ciclo_id;"),
    ("meta_muda_de_indicador", "    if tg_op = 'UPDATE' and (new.indicador <> old.indicador or new.ciclo_id <> old.ciclo_id) then\n"
     "      raise exception 'a meta não muda de indicador nem de ciclo: tire uma e cadastre a outra' using errcode = '23514';\n    end if;\n", ""),
    ("meta_muda_de_ciclo", "and (new.indicador <> old.indicador or new.ciclo_id <> old.ciclo_id) then", "and (new.indicador <> old.indicador) then"),
    ("meta_sem_autor", "      values (p_ciclo_id, v_marca, p_indicador, p_valor, auth.uid());", "      values (p_ciclo_id, v_marca, p_indicador, p_valor, null);"),
]

# ---- os ciclos pelas rotas
M += [
    ("ciclo_sem_autor", "values (p_marca, p_inicio, p_fim, auth.uid())", "values (p_marca, p_inicio, p_fim, null)"),
    ("correcao_so_do_fim", "update clipping.ciclos set inicio = p_inicio, fim = p_fim where", "update clipping.ciclos set fim = p_fim where"),
    ("correcao_do_mesmo_periodo", "  if v_ciclo.inicio = p_inicio and v_ciclo.fim = p_fim then\n    raise exception 'o período já é este' using errcode = '23514';\n  end if;\n", ""),
    ("correcao_de_ciclo_inexistente", "  if v_ciclo.id is null then\n    raise exception 'ciclo inexistente' using errcode = 'P0002';\n  end if;\n", ""),
    ("exclusao_de_ciclo_inexistente", "  delete from clipping.ciclos where id = p_id;\n  if not found then\n    raise exception 'ciclo inexistente' using errcode = 'P0002';\n  end if;\n",
     "  delete from clipping.ciclos where id = p_id;\n"),
    ("exclusao_nao_exclui", "  delete from clipping.ciclos where id = p_id;\n  if not found then", "  perform 1 from clipping.ciclos where id = p_id;\n  if not found then"),
]

# ---- o motivo
M += [
    ("troca_sem_motivo", "    perform clipping.motivo_da_mudanca(p_motivo, true);\n    if p_valor is null then", "    perform clipping.motivo_da_mudanca(p_motivo, false);\n    if p_valor is null then"),
    ("correcao_sem_motivo", "  perform clipping.motivo_da_mudanca(p_motivo, true);\n  update clipping.ciclos", "  perform clipping.motivo_da_mudanca(p_motivo, false);\n  update clipping.ciclos"),
    ("exclusao_sem_motivo", "  perform clipping.motivo_da_mudanca(p_motivo, true);\n  delete from clipping.ciclos", "  perform clipping.motivo_da_mudanca(p_motivo, false);\n  delete from clipping.ciclos"),
    ("primeira_meta_pede_motivo", "    perform clipping.motivo_da_mudanca(p_motivo, false);\n    insert into clipping.metas", "    perform clipping.motivo_da_mudanca(p_motivo, true);\n    insert into clipping.metas"),
    ("primeira_meta_perde_o_motivo", "    perform clipping.motivo_da_mudanca(p_motivo, false);\n    insert into clipping.metas", "    perform clipping.motivo_da_mudanca(null, false);\n    insert into clipping.metas"),
    ("primeira_meta_herda_o_motivo", "    perform clipping.motivo_da_mudanca(p_motivo, false);\n    insert into clipping.metas", "    insert into clipping.metas"),
    ("ciclo_novo_herda_o_motivo", REINICIA + "  insert into clipping.ciclos", "  insert into clipping.ciclos"),
    ("motivo_fica_depois_da_correcao", "where id = p_id;\n" + REINICIA + "  return p_id;", "where id = p_id;\n  return p_id;"),
    ("motivo_fica_depois_da_exclusao", "  end if;\n" + REINICIA + "end;\n$$;\n\ncomment on function clipping.excluir_ciclo", "  end if;\nend;\n$$;\n\ncomment on function clipping.excluir_ciclo"),
    ("motivo_fica_depois_da_meta", "  end if;\n" + REINICIA + "end;\n$$;\n\ncomment on function clipping.definir_meta", "  end if;\nend;\n$$;\n\ncomment on function clipping.definir_meta"),
    ("motivo_sem_limite", "  if length(v_motivo) > 500 then", "  if length(v_motivo) > 5000 then"),
    ("motivo_limite_de_499", "  if length(v_motivo) > 500 then", "  if length(v_motivo) > 499 then"),
    ("motivo_so_de_espaco", "  v_motivo text := coalesce(btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), '');", "  v_motivo text := coalesce(p_motivo, '');"),
    ("motivo_so_de_espaco_comum", "  v_motivo text := coalesce(btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), '');", "  v_motivo text := coalesce(btrim(p_motivo), '');"),
    ("motivo_nao_e_gravado", "  perform set_config('clipping.motivo', v_motivo, true);", "  perform set_config('clipping.motivo', '', true);"),
    ("motivo_da_sessao_inteira", "  perform set_config('clipping.motivo', v_motivo, true);", "  perform set_config('clipping.motivo_outro', v_motivo, true);"),
]

# ---- o histórico
M += [
    ("sem_historico_do_ciclo", "create trigger ciclos_historico after insert or update or delete on clipping.ciclos\n  for each row execute function clipping.gravar_meta_historico();\n", ""),
    ("sem_historico_da_meta", "create trigger metas_historico after insert or update or delete on clipping.metas\n  for each row execute function clipping.gravar_meta_historico();\n", ""),
    ("historico_sem_ciclo_criado", "create trigger ciclos_historico after insert or update or delete on", "create trigger ciclos_historico after update or delete on"),
    ("historico_sem_ciclo_corrigido", "create trigger ciclos_historico after insert or update or delete on", "create trigger ciclos_historico after insert or delete on"),
    ("historico_sem_ciclo_excluido", "create trigger ciclos_historico after insert or update or delete on", "create trigger ciclos_historico after insert or update on"),
    ("historico_sem_meta_criada", "create trigger metas_historico after insert or update or delete on", "create trigger metas_historico after update or delete on"),
    ("historico_sem_meta_trocada", "create trigger metas_historico after insert or update or delete on", "create trigger metas_historico after insert or delete on"),
    ("historico_sem_meta_tirada", "create trigger metas_historico after insert or update or delete on", "create trigger metas_historico after insert or update on"),
    ("historico_sem_motivo", "  v_motivo text := nullif(left(btrim(coalesce(current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), 500), '');", "  v_motivo text := null;"),
    ("historico_com_motivo_so_de_branco", "  v_motivo text := nullif(left(btrim(coalesce(current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), 500), '');", "  v_motivo text := nullif(left(btrim(coalesce(current_setting('clipping.motivo', true), '')), 500), '');"),
    ("historico_com_motivo_vazio", "  v_motivo text := nullif(left(btrim(coalesce(current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), 500), '');",
     "  v_motivo text := left(btrim(coalesce(current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'), 500);"),
    ("historico_sem_autor", "  v_por uuid := auth.uid();\n", "  v_por uuid := null;\n"),
    ("historico_sempre_app", "  v_origem text := case when auth.uid() is not null then 'app' else 'direto' end;", "  v_origem text := 'app';"),
    ("historico_sempre_direto", "  v_origem text := case when auth.uid() is not null then 'app' else 'direto' end;", "  v_origem text := 'direto';"),
    ("historico_sem_o_valor_de_antes", "              case when tg_op <> 'INSERT' then old.valor end, case when tg_op <> 'DELETE' then new.valor end, v_motivo);",
     "              null, case when tg_op <> 'DELETE' then new.valor end, v_motivo);"),
    ("historico_sem_o_valor_de_depois", "              case when tg_op <> 'INSERT' then old.valor end, case when tg_op <> 'DELETE' then new.valor end, v_motivo);",
     "              case when tg_op <> 'INSERT' then old.valor end, null, v_motivo);"),
    ("historico_sem_o_periodo_de_antes", "              case when tg_op <> 'INSERT' then old.inicio end, case when tg_op <> 'INSERT' then old.fim end,\n", "              null, null,\n"),
    ("historico_sem_o_periodo_de_depois", "              case when tg_op <> 'DELETE' then new.inicio end, case when tg_op <> 'DELETE' then new.fim end, v_motivo);", "              null, null, v_motivo);"),
    ("historico_de_ciclo_que_nao_mudou", "    if tg_op = 'UPDATE' and new.inicio = old.inicio and new.fim = old.fim then\n      return null;\n    end if;\n    insert into clipping.meta_historico", "    insert into clipping.meta_historico"),
    ("historico_de_meta_que_nao_mudou", "    if tg_op = 'UPDATE' and new.valor = old.valor and new.indicador = old.indicador and new.ciclo_id = old.ciclo_id then\n      return null;\n    end if;\n", ""),
    ("historico_aceita_update", "create trigger meta_historico_so_cresce before update or delete on", "create trigger meta_historico_so_cresce before delete on"),
    ("historico_aceita_delete", "create trigger meta_historico_so_cresce before update or delete on", "create trigger meta_historico_so_cresce before update on"),
    ("historico_aceita_truncate", "create trigger meta_historico_sem_truncate before truncate on clipping.meta_historico\n  for each statement execute function clipping.guardar_historico_das_metas();\n", ""),
    ("metas_aceitam_truncate", "create trigger metas_sem_truncate before truncate on clipping.metas\n  for each statement execute function clipping.guardar_historico_das_metas();\n", ""),
    ("meses_aceitam_truncate", "create trigger ciclo_meses_sem_truncate before truncate on clipping.ciclo_meses\n  for each statement execute function clipping.guardar_historico_das_metas();\n", ""),
    ("guarda_com_outro_codigo", "raise exception 'o histórico das metas só cresce' using errcode = '42501';", "raise exception 'o histórico das metas só cresce' using errcode = '23514';"),
    ("historico_com_indicador_no_ciclo", "  constraint meta_historico_indicador check ((objeto = 'meta') = (indicador is not null))\n", "  constraint meta_historico_indicador check (true)\n"),
    ("sem_atualizado_em_do_ciclo", "create trigger ciclos_atualizado_em before update on clipping.ciclos\n  for each row execute function clipping.marcar_atualizado_em();\n", ""),
    ("sem_atualizado_em_da_meta", "create trigger metas_atualizado_em before update on clipping.metas\n  for each row execute function clipping.marcar_atualizado_em();\n", ""),
]

# ---- o acesso às tabelas
for tab in TABELAS:
    M += [
        (f"sem_rls_{tab}", f"alter table clipping.{tab} enable row level security;\n", ""),
        (f"rls_nao_forcada_{tab}", f"alter table clipping.{tab} force row level security;\n", ""),
        (f"sem_politica_{tab}", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to authenticated using ((select saas.e_membro()));\n", ""),
        (f"politica_para_todos_{tab}", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to authenticated using ((select saas.e_membro()));",
         f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to authenticated using (true);"),
        (f"politica_de_escrita_{tab}", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to authenticated", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for all to authenticated"),
        (f"politica_para_anon_{tab}", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to authenticated", f"create policy {tab}_leitura_membro on clipping.{tab}\n  for select to anon, authenticated"),
        (f"authenticated_le_{tab}", "create policy ciclos_leitura_membro on clipping.ciclos\n", f"grant select on clipping.{tab} to authenticated;\ncreate policy ciclos_leitura_membro on clipping.ciclos\n"),
        (f"service_role_le_{tab}", "create policy ciclos_leitura_membro on clipping.ciclos\n", f"grant select on clipping.{tab} to service_role;\ncreate policy ciclos_leitura_membro on clipping.ciclos\n"),
        (f"service_role_grava_{tab}", "create policy ciclos_leitura_membro on clipping.ciclos\n", f"grant insert, update on clipping.{tab} to service_role;\ncreate policy ciclos_leitura_membro on clipping.ciclos\n"),
    ]
REVOKE_TAB = "revoke all on table clipping.ciclos, clipping.ciclo_meses, clipping.metas, clipping.meta_historico\n  from public, anon, authenticated, service_role;\n"
REVOKE_SEQ = "revoke all on sequence clipping.ciclos_id_seq, clipping.metas_id_seq, clipping.meta_historico_id_seq\n  from public, anon, authenticated, service_role;\n"
M += [
    ("sem_revoke_das_tabelas", REVOKE_TAB, ""),
    ("sem_revoke_das_sequencias", REVOKE_SEQ, ""),
    ("tabelas_para_service_role", "clipping.meta_historico\n  from public, anon, authenticated, service_role;", "clipping.meta_historico\n  from public, anon, authenticated;"),
    ("tabelas_para_authenticated", "clipping.meta_historico\n  from public, anon, authenticated, service_role;", "clipping.meta_historico\n  from public, anon, service_role;"),
    ("tabelas_para_anon", "clipping.meta_historico\n  from public, anon, authenticated, service_role;", "clipping.meta_historico\n  from public, authenticated, service_role;"),
    ("sequencias_para_service_role", "clipping.meta_historico_id_seq\n  from public, anon, authenticated, service_role;", "clipping.meta_historico_id_seq\n  from public, anon, authenticated;"),
    ("sequencias_para_authenticated", "clipping.meta_historico_id_seq\n  from public, anon, authenticated, service_role;", "clipping.meta_historico_id_seq\n  from public, anon, service_role;"),
    ("revoke_sem_as_metas", "clipping.ciclo_meses, clipping.metas, clipping.meta_historico\n", "clipping.ciclo_meses, clipping.meta_historico\n"),
    ("revoke_sem_o_historico", "clipping.metas, clipping.meta_historico\n  from", "clipping.metas\n  from"),
    ("revoke_sem_os_meses", "clipping.ciclos, clipping.ciclo_meses, clipping.metas,", "clipping.ciclos, clipping.metas,"),
    ("revoke_sem_os_ciclos", "revoke all on table clipping.ciclos, clipping.ciclo_meses,", "revoke all on table clipping.ciclo_meses,"),
]

# ---- o acesso às funções
for fn, args in ROTAS.items():
    revoke = f"revoke all on function clipping.{fn}{args} from public, anon, service_role;\n"
    grant = f"grant execute on function clipping.{fn}{args} to authenticated;\n"
    M += [
        (f"sem_revoke_{fn}", revoke, ""),
        (f"service_role_executa_{fn}", revoke, revoke.replace(", service_role", "")),
        (f"anon_executa_{fn}", revoke, revoke.replace("public, anon,", "public,")),
        (f"public_executa_{fn}", revoke, revoke.replace("from public, anon,", "from anon,")),
        # o ensaio parte de privilégio padrão hostil, que dá execute a authenticated: tirar o grant só aparece com o revoke (como no mutantes_6)
        (f"sem_grant_{fn}", grant, grant.replace("grant execute", "revoke all").replace("to authenticated;", "from authenticated;")),
        (f"grant_para_anon_{fn}", grant, grant.replace("to authenticated;", "to authenticated, anon;")),
    ]
for fn, args in INTERNAS.items():
    revoke = f"revoke all on function clipping.{fn}{args} from public, anon, authenticated, service_role;\n"
    M += [
        (f"sem_revoke_{fn}", revoke, ""),
        (f"authenticated_executa_{fn}", revoke, revoke.replace("anon, authenticated, service_role", "anon, service_role")),
        (f"service_role_executa_{fn}", revoke, revoke.replace(", service_role", "")),
    ]
for fn, cab in CABECALHO.items():
    M += [
        (f"invoker_{fn}", cab + "security definer\n", cab + "security invoker\n"),
        (f"sem_search_path_{fn}", cab + "security definer\nset search_path = pg_catalog, pg_temp\n", cab + "security definer\n"),
    ]
LEITURAS = {
    "listar_metas": "               ritmo_mensal numeric, em_contagem boolean, criado_em timestamptz, atualizado_em timestamptz,\n               criado_por_email text, atualizado_por_email text)\nlanguage sql\n",
    "listar_historico_de_metas": "               valor_depois integer, inicio_antes date, fim_antes date, inicio_depois date, fim_depois date, motivo text,\n               mudado_por_email text)\nlanguage sql\n",
}
for fn, cab in LEITURAS.items():
    M += [
        (f"invoker_{fn}", cab + "stable\nsecurity definer\n", cab + "stable\nsecurity invoker\n"),
        (f"volatile_{fn}", cab + "stable\n", cab + "volatile\n"),
        (f"sem_search_path_{fn}", cab + "stable\nsecurity definer\nset search_path = pg_catalog, pg_temp\n", cab + "stable\nsecurity definer\n"),
    ]
M += [
    ("definer_motivo_da_mudanca", "language plpgsql\nvolatile\nsecurity invoker\nset search_path = pg_catalog, pg_temp\n", "language plpgsql\nvolatile\nsecurity definer\nset search_path = pg_catalog, pg_temp\n"),
    ("sem_search_path_motivo_da_mudanca", "language plpgsql\nvolatile\nsecurity invoker\nset search_path = pg_catalog, pg_temp\n", "language plpgsql\nvolatile\nsecurity invoker\n"),
    ("sem_search_path_guardar_historico_das_metas", "create function clipping.guardar_historico_das_metas() returns trigger\nlanguage plpgsql\nset search_path = pg_catalog, pg_temp\n",
     "create function clipping.guardar_historico_das_metas() returns trigger\nlanguage plpgsql\n"),
]

# ---- a guarda de membro
for fn, frase in SO_MEMBRO.items():
    M.append((f"sem_membro_{fn}", GUARDA + frase, "  if false then\n    " + frase))
M += [
    ("sem_membro_listar_metas", "   where (select saas.e_membro())\n     and c.marca = p_marca\n", "   where c.marca = p_marca\n"),
    ("sem_membro_listar_historico_de_metas", "   where (select saas.e_membro())\n     and h.marca = p_marca\n", "   where h.marca = p_marca\n"),
]

# ---- a leitura e o ritmo
M += [
    ("metas_de_todos_os_clientes", "     and c.marca = p_marca\n", ""),
    ("historico_de_todos_os_clientes", "     and h.marca = p_marca\n", ""),
    ("so_ciclo_com_meta", "    left join clipping.metas m on m.ciclo_id = c.id\n", "    join clipping.metas m on m.ciclo_id = c.id\n"),
    ("metas_de_qualquer_ciclo", "    left join clipping.metas m on m.ciclo_id = c.id\n", "    left join clipping.metas m on m.marca = c.marca\n"),
    ("ritmo_sem_arredondar", "round(m.valor::numeric / c.meses, 4)", "m.valor::numeric / c.meses"),
    ("ritmo_com_2_casas", "round(m.valor::numeric / c.meses, 4)", "round(m.valor::numeric / c.meses, 2)"),
    ("ritmo_em_inteiro", "round(m.valor::numeric / c.meses, 4)", "round((m.valor / c.meses)::numeric, 4)"),
    ("ritmo_truncado", "round(m.valor::numeric / c.meses, 4)", "trunc(m.valor::numeric / c.meses, 4)"),
    ("ritmo_por_12", "round(m.valor::numeric / c.meses, 4)", "round(m.valor::numeric / 12, 4)"),
    ("ritmo_e_a_meta", "round(m.valor::numeric / c.meses, 4)", "round(m.valor::numeric, 4)"),
    ("contagem_ate_2", "m.valor < 2 * c.meses,", "m.valor <= 2 * c.meses,"),
    ("contagem_abaixo_de_1", "m.valor < 2 * c.meses,", "m.valor < c.meses,"),
    ("contagem_abaixo_de_3", "m.valor < 2 * c.meses,", "m.valor < 3 * c.meses,"),
    ("contagem_pela_meta", "m.valor < 2 * c.meses,", "m.valor < 2,"),
    ("contagem_ao_contrario", "m.valor < 2 * c.meses,", "m.valor >= 2 * c.meses,"),
    ("contagem_pelo_ritmo_arredondado_para_cima", "m.valor < 2 * c.meses,", "ceil(m.valor::numeric / c.meses) < 2,"),
    ("metas_sem_ordem", "   order by c.inicio, c.id, m.indicador collate \"C\";", ";"),
    ("ciclo_mais_novo_primeiro", "   order by c.inicio, c.id, m.indicador collate \"C\";", "   order by c.inicio desc, c.id, m.indicador collate \"C\";"),
    ("indicador_de_tras_para_frente", "m.indicador collate \"C\";", "m.indicador collate \"C\" desc;"),
    ("historico_de_tras_para_frente", "   order by h.id;", "   order by h.id desc;"),
    ("datas_da_meta_trocadas", "m.valor < 2 * c.meses, m.criado_em, m.atualizado_em,\n", "m.valor < 2 * c.meses, m.atualizado_em, m.criado_em,\n"),
    ("datas_do_ciclo_no_lugar_das_da_meta", "m.valor < 2 * c.meses, m.criado_em, m.atualizado_em,\n", "m.valor < 2 * c.meses, c.criado_em, c.atualizado_em,\n"),
    ("sem_checagem_do_cliente", "  if not exists (select 1 from clipping.clientes c where c.marca = p_marca) then\n    raise exception 'cliente inexistente' using errcode = '23503';\n  end if;\n", ""),
]
# quem cadastrou e quem corrigiu, na leitura (c15)
M += [
    ('autores_da_meta_trocados', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null),\n         (select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null),\n         (select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)'),
    ('quem_cadastrou_e_o_do_ciclo', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = c.criado_por and u.deleted_at is null)'),
    ('quem_corrigiu_e_o_do_ciclo', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = c.atualizado_por and u.deleted_at is null)'),
    ('quem_corrigiu_repete_quem_cadastrou', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)'),
    ('quem_cadastrou_sem_minusculas', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)', '(select u.email from auth.users u where u.id = m.criado_por and u.deleted_at is null)'),
    ('quem_corrigiu_sem_minusculas', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', '(select u.email from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)'),
    ('quem_mudou_sem_minusculas', '(select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)', '(select u.email from auth.users u where u.id = h.mudado_por and u.deleted_at is null)'),
    ('metas_sem_quem_cadastrou', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)', 'null::text'),
    ('metas_sem_quem_corrigiu', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', 'null::text'),
    ('historico_sem_quem_mudou', '(select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)', 'null::text'),
    ('quem_cadastrou_pelo_id', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)', 'm.criado_por::text'),
    ('quem_corrigiu_pelo_id', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', 'm.atualizado_por::text'),
    ('quem_mudou_pelo_id', '(select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)', 'h.mudado_por::text'),
    ('quem_cadastrou_e_quem_le', '(select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = auth.uid() and u.deleted_at is null)'),
    ('quem_corrigiu_e_quem_le', '(select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = auth.uid() and u.deleted_at is null)'),
    ('quem_mudou_e_quem_le', '(select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u where u.id = auth.uid() and u.deleted_at is null)'),
    ('historico_com_quem_criou_o_ciclo', '(select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)', '(select lower(u.email) from auth.users u join clipping.ciclos c on c.criado_por = u.id where c.id = h.ciclo_id)'),
]
# ---- revisão N3, 1ª rodada: quem corrigiu por gatilho (c16) e as guardas que faltavam no c9, c10 e c13
M += [
    ('metas_sem_gatilho_de_quem_mudou', 'create trigger metas_quem_mudou before update on clipping.metas\n  for each row execute function clipping.marcar_quem_mudou();\n', ''),
    ('ciclos_sem_gatilho_de_quem_mudou', 'create trigger ciclos_quem_mudou before update on clipping.ciclos\n  for each row execute function clipping.marcar_quem_mudou();\n', ''),
    ('ciclos_quem_mudou_so_no_fim', 'create trigger ciclos_quem_mudou before update on clipping.ciclos\n  for each row execute function clipping.marcar_quem_mudou();\n', 'create trigger ciclos_quem_mudou before update of fim on clipping.ciclos\n  for each row execute function clipping.marcar_quem_mudou();\n'),
    ('quem_mudou_so_se_vazio', '  new.atualizado_por := auth.uid();', '  new.atualizado_por := coalesce(new.atualizado_por, auth.uid());'),
    ('quem_mudou_guarda_o_anterior_sem_conta', '  new.atualizado_por := auth.uid();', '  new.atualizado_por := coalesce(auth.uid(), new.atualizado_por);'),
    ('quem_mudou_e_o_que_veio_na_escrita', '  new.atualizado_por := auth.uid();', '  new.atualizado_por := coalesce(auth.uid(), old.atualizado_por);'),
    ('quem_mudou_repete_quem_cadastrou', '  new.atualizado_por := auth.uid();', '  new.atualizado_por := new.criado_por;'),
    ('quem_mudou_troca_quem_cadastrou', '  new.atualizado_por := auth.uid();', '  new.atualizado_por := auth.uid();\n  new.criado_por := auth.uid();'),
    ('corrigir_ciclo_troca_quem_cadastrou', '  update clipping.ciclos set inicio = p_inicio, fim = p_fim where id = p_id;', '  update clipping.ciclos set inicio = p_inicio, fim = p_fim, criado_por = auth.uid() where id = p_id;'),
    ('trocar_meta_troca_quem_cadastrou', '      update clipping.metas set valor = p_valor\n', '      update clipping.metas set valor = p_valor, criado_por = auth.uid()\n'),
    ('definer_marcar_quem_mudou', "create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\nset search_path = pg_catalog, pg_temp\n", "create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\nsecurity definer\nset search_path = pg_catalog, pg_temp\n"),
    ('sem_search_path_marcar_quem_mudou', "create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\nset search_path = pg_catalog, pg_temp\n", 'create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\n'),
    ('search_path_vazio_marcar_quem_mudou', "create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\nset search_path = pg_catalog, pg_temp\n", "create function clipping.marcar_quem_mudou() returns trigger\nlanguage plpgsql\nset search_path = ''\n"),
    ('corrigir_ciclo_reinicia_a_data_do_cadastro', '  update clipping.ciclos set inicio = p_inicio, fim = p_fim where id = p_id;', '  update clipping.ciclos set inicio = p_inicio, fim = p_fim, criado_em = now() where id = p_id;'),
    ('trocar_meta_reinicia_a_data_do_cadastro', '      update clipping.metas set valor = p_valor\n', '      update clipping.metas set valor = p_valor, criado_em = now()\n'),
    ('quem_cadastrou_de_conta_marcada_como_apagada', 'where u.id = m.criado_por and u.deleted_at is null)', 'where u.id = m.criado_por)'),
    ('quem_corrigiu_de_conta_marcada_como_apagada', 'where u.id = m.atualizado_por and u.deleted_at is null)', 'where u.id = m.atualizado_por)'),
    ('quem_mudou_de_conta_marcada_como_apagada', 'where u.id = h.mudado_por and u.deleted_at is null)', 'where u.id = h.mudado_por)'),
    ('excluir_leva_os_ciclos_seguintes', '  delete from clipping.ciclos where id = p_id;', '  delete from clipping.ciclos where id >= p_id and marca = (select c.marca from clipping.ciclos c where c.id = p_id);'),
    ('excluir_leva_os_ciclos_posteriores_no_tempo', '  delete from clipping.ciclos where id = p_id;', '  delete from clipping.ciclos c using clipping.ciclos a where a.id = p_id and c.marca = a.marca and c.inicio >= a.inicio;'),
    ('excluir_leva_todos_do_cliente', '  delete from clipping.ciclos where id = p_id;', '  delete from clipping.ciclos where marca = (select c.marca from clipping.ciclos c where c.id = p_id);'),
    ('tirar_meta_de_todos_os_clientes', '      delete from clipping.metas where ciclo_id = p_ciclo_id and indicador = p_indicador;', '      delete from clipping.metas where indicador = p_indicador;'),
    ('tirar_meta_de_todos_os_ciclos_do_cliente', '      delete from clipping.metas where ciclo_id = p_ciclo_id and indicador = p_indicador;', '      delete from clipping.metas where marca = v_marca and indicador = p_indicador;'),
    ('trocar_meta_em_todos_os_ciclos_do_cliente', '\n       where ciclo_id = p_ciclo_id and indicador = p_indicador;', '\n       where marca = v_marca and indicador = p_indicador;'),
    ('trocar_meta_em_todos_os_clientes', '\n       where ciclo_id = p_ciclo_id and indicador = p_indicador;', '\n       where indicador = p_indicador;'),
    ('historico_lido_sem_o_quando', '  select h.mudado_em, h.origem, h.objeto,', '  select null::timestamptz, h.origem, h.objeto,'),
    ('historico_lido_com_a_hora_de_agora', '  select h.mudado_em, h.origem, h.objeto,', '  select now(), h.origem, h.objeto,'),
    ('historico_com_a_hora_do_relogio', '  mudado_em     timestamptz not null default now(),', '  mudado_em     timestamptz not null default clock_timestamp(),'),
    ('historico_ignora_correcao_so_do_inicio', "    if tg_op = 'UPDATE' and new.inicio = old.inicio and new.fim = old.fim then", "    if tg_op = 'UPDATE' and new.fim = old.fim then"),
    ('historico_ignora_correcao_so_do_fim', "    if tg_op = 'UPDATE' and new.inicio = old.inicio and new.fim = old.fim then", "    if tg_op = 'UPDATE' and new.inicio = old.inicio then"),
    ('historico_corta_o_motivo_em_50', "), 500), '');", "), 50), '');"),
    ('historico_sem_cortar_o_motivo', "), 500), '');", "), 5000), '');"),
    ('historico_sem_check_de_origem', "  constraint meta_historico_origem check (origem in ('app', 'direto')),\n", ''),
    ('historico_sem_check_de_objeto', "  constraint meta_historico_objeto check (objeto in ('ciclo', 'meta')),\n", ''),
    ('motivo_so_com_marca_de_direcao', "btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'", "btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'"),
    ('motivo_so_com_marcas_invisiveis', "btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'", "btrim(p_motivo, E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u200E'"),
    ('historico_com_motivo_so_de_marca_de_direcao', "current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200E\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'", "current_setting('clipping.motivo', true), ''), E' \\t\\n\\r\\u000B\\u000C\\u0085\\u00A0\\u1680\\u2000\\u2001\\u2002\\u2003\\u2004\\u2005\\u2006\\u2007\\u2008\\u2009\\u200A\\u200B\\u2028\\u2029\\u202F\\u205F\\u2060\\u3000\\uFEFF\\u00AD\\u180E\\u200C\\u200D\\u200F\\u202A\\u202B\\u202C\\u202D\\u202E\\u2061\\u2062\\u2063\\u2064\\u2066\\u2067\\u2068\\u2069'"),
]
motor.MUTANTES = M

# nome: (original, mutado, por que nenhum ensaio separa)
# As travas de linha de corrigir_ciclo e de definir_meta ("for update" no ciclo) não entram aqui nem na matriz: o ensaio roda
# numa transação só e não as enxerga. Quem as cobre são as corridas "trava da meta" e "trava do período" do run_local.sh,
# que dão FALHOU com MIGRACAO9=<a migração sem o "for update">.
motor.EQUIVALENTES = {
    "ciclo_qualquer_dia_de_inicio": ("  constraint ciclos_inicio_dia_1 check (extract(day from inicio) = 1),\n", "",
                                     "o primeiro mês gravado em ciclo_meses é o próprio início, e o check de lá (dia 1) recusa com o mesmo 23514"),
    "ciclo_com_meses_nulo": ("check (meses is not null and meses between", "check (meses between",
                             "meses só fica nulo com data infinita, e ciclos_piso já recusa data infinita com o mesmo 23514"),
    "conflito_sem_excluir_o_proprio_ciclo": ("and cm.ciclo_id <> new.id\n     order by cm.mes limit 1;", "\n     order by cm.mes limit 1;",
                                             "quando o conflito estoura, os meses do próprio ciclo já não estão na tabela (inserção desfeita; na correção, apagados antes)"),
    "sem_trava_bypassrls": ("  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then",
                            "  if false then", "o ensaio aplica como postgres, superusuário: a trava nunca dispara aqui"),
    "ciclos_aceitam_truncate": ("create trigger ciclos_sem_truncate before truncate on clipping.ciclos\n  for each statement execute function clipping.guardar_historico_das_metas();\n", "",
                                "truncar ciclos obriga a truncar ciclo_meses e metas juntos (chave estrangeira), e os gatilhos delas recusam"),
    "sem_trava_do_cliente": ("  perform 1 from clipping.clientes c where c.marca = new.marca for no key update;\n", "",
                             "evita travamento mútuo (40P01) entre correções quase juntas de ciclos do mesmo cliente; o ensaio roda numa transação só, e só uma rajada de corridas mostra a diferença"),
    "trava_do_cliente_for_update": ("  perform 1 from clipping.clientes c where c.marca = new.marca for no key update;\n",
                                    "  perform 1 from clipping.clientes c where c.marca = new.marca for update;\n",
                                    "o modo mais forte só atrapalha quem grava ao mesmo tempo no mesmo cliente (40P01); o ensaio roda numa transação só, e só uma rajada de corridas mostra a diferença"),
    "meses_sem_a_volta_antecipada": ("    if new.inicio = old.inicio and new.fim = old.fim then\n      return null;\n    end if;\n    delete from clipping.ciclo_meses where ciclo_id = old.id;",
                                     "    delete from clipping.ciclo_meses where ciclo_id = old.id;", "sem ela, o gatilho apaga e regrava os mesmos meses: o resultado é igual"),
}

# MUTANTES_FATIA=a:b roda só M[a:b] (a máquina não aguenta a matriz inteira de uma vez); MUTANTES_EQUIV=0 pula os equivalentes
if os.environ.get("MUTANTES_FATIA"):
    _a, _b = (int(x) if x else None for x in os.environ["MUTANTES_FATIA"].split(":"))
    motor.MUTANTES = M[_a:_b]
# MUTANTES_SO=nome,nome roda só esses, para conferir um conserto do ensaio antes da matriz inteira
if os.environ.get("MUTANTES_SO"):
    motor.MUTANTES = [m for m in M if m[0] in os.environ["MUTANTES_SO"].split(",")]
if os.environ.get("MUTANTES_EQUIV") == "0":
    motor.EQUIVALENTES = {}

if __name__ == "__main__":
    sys.exit(motor.main())
