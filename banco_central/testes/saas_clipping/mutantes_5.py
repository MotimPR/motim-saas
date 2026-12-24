"""Mutantes da saas_clipping_5 (MOT-512): cada um tira ou afrouxa uma guarda da migração (a guarda de membro, um revoke,
um check, uma chave estrangeira, uma regra de p_indicadores) e tem de morrer no ensaio 5: alguma chave diferente de "ok",
ou o ensaio abortando. Mutante que não aplica (erro de SQL na migração) conta como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_5.py [nome ...]
Com nomes, roda só esses mutantes ("original" sozinho roda só o arquivo original). Sobe um Postgres 17 descartável (--rm) só, monta um banco com tudo o que produção tinha antes dela (a 1, a 2, a 3, a 6, a 7 e a 4, nessa ordem) e clona esse banco para cada
mutante (create database ... template), 4 por vez. O arquivo original passa pelo mesmo caminho e tem de dar tudo "ok".
Sai 0 só se todos os mutantes morrerem e o original passar.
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
GEO = RAIZ / "banco_central/testes/saas_geo"
ARQ = MIG / "20261224175929_saas_clipping_5_entrevista_porta_voz_pauta.sql"
ENSAIO = AQUI / "5_entrevista_porta_voz_pauta.sql"
NOME = f"saas-clipping-mutantes5-{os.getpid()}"
CASOS = 12
DETALHE = {}

# O mesmo caminho do run_local.sh até a saas_clipping_4, na ordem em que produção recebeu as migrações.
BASE = [GEO / "0_auth_minimo_local.sql", *(next(MIG.glob(f"*_saas_geo_{n}_*.sql")) for n in range(1, 5)),
        AQUI / "0_privilegio_padrao_hostil.sql", next(MIG.glob("*_saas_clipping_1_*.sql")),
        GEO / "5_privilegio_padrao_hostil_service_role.sql", next(MIG.glob("*_saas_clipping_2_*.sql")),
        AQUI / "3_semente_veiculos.sql", *(next(MIG.glob(f"*_saas_clipping_{n}_*.sql")) for n in (3, 6, 7, 4))]


def guarda(texto):
    return (f"  if not (select saas.e_membro()) then\n    raise exception '{texto}'",
            f"  if false then\n    raise exception '{texto}'")


FIM = "-- O ensaio (banco_central/testes/saas_clipping/5_entrevista_porta_voz_pauta.sql) confere"
AI = "clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)"
AC = "clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)"


def extra(sql):
    return FIM, sql + "\n" + FIM



# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # quem escreve e quem lê
    ("incluir_materia_sem_guarda", *guarda("só membro lança matéria")),
    ("corrigir_materia_sem_guarda", *guarda("só membro corrige matéria")),
    ("incluir_porta_voz_sem_guarda", *guarda("só membro cadastra porta-voz")),
    ("corrigir_porta_voz_sem_guarda", *guarda("só membro corrige porta-voz")),
    ("incluir_pauta_sem_guarda", *guarda("só membro cadastra pauta")),
    ("corrigir_pauta_sem_guarda", *guarda("só membro corrige pauta")),
    ("listar_porta_vozes_sem_guarda", "    from clipping.porta_vozes p\n   where (select saas.e_membro())",
     "    from clipping.porta_vozes p\n   where true"),
    ("listar_pautas_sem_guarda", "    from clipping.pautas p\n   where (select saas.e_membro())",
     "    from clipping.pautas p\n   where true"),
    ("listar_participacoes_sem_guarda", "    from clipping.materias m\n   where (select saas.e_membro())",
     "    from clipping.materias m\n   where true"),
    ("tabelas_sem_revoke_authenticated", "clipping.materia_porta_vozes\n  from public, anon, authenticated, service_role;",
     "clipping.materia_porta_vozes\n  from public, anon, service_role;"),
    ("tabelas_sem_revoke_service_role", "clipping.materia_porta_vozes\n  from public, anon, authenticated, service_role;",
     "clipping.materia_porta_vozes\n  from public, anon, authenticated;"),
    ("sequencias_sem_revoke", "clipping.pautas_id_seq from public, anon, authenticated, service_role;",
     "clipping.pautas_id_seq from public, anon;"),
    ("interna_exposta", "clipping.gravar_indicadores(bigint, text, jsonb) from public, anon, authenticated, service_role;",
     "clipping.gravar_indicadores(bigint, text, jsonb) from public, anon, service_role;"),
    *((f"{f.split('(')[0]}_sem_revoke_{papel}", f"revoke all on function clipping.{f} from public, anon, service_role;",
       f"revoke all on function clipping.{f} from {resto};")
      for f in ("incluir_porta_voz(text, text, text)", "corrigir_porta_voz(bigint, text, text, boolean)",
                "incluir_pauta(text, text, text)", "corrigir_pauta(bigint, text, text, boolean)",
                "listar_porta_vozes(text)", "listar_pautas(text)", "listar_participacoes(text)")
      for papel, resto in (("anon", "public, service_role"), ("service_role", "public, anon"))),
    ("incluir_materia_sem_revoke", "revoke all on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)\n  from public, anon, service_role;", ""),
    ("corrigir_materia_sem_revoke", "revoke all on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)\n  from public, anon, service_role;", ""),
    *((f"{tab}_sem_{o}_rls", f"alter table clipping.{tab} {o} row level security;", "")
      for tab in ("porta_vozes", "pautas", "materia_porta_vozes") for o in ("enable", "force")),
    ("politica_aberta", "create policy porta_vozes_leitura_membro on clipping.porta_vozes\n  for select to authenticated using ((select saas.e_membro()));",
     "create policy porta_vozes_leitura_membro on clipping.porta_vozes\n  for select to authenticated using (true);"),
    # a assinatura: sem o drop, a chamada do app fica ambígua
    ("duas_incluir_materia", "drop function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean);", ""),
    ("duas_corrigir_materia", "drop function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean);", ""),
    # p_indicadores
    ("incluir_nao_grava", "  perform clipping.gravar_indicadores(v_id, p_marca, p_indicadores);\n", ""),
    ("corrigir_nao_grava", "  perform clipping.gravar_indicadores(p_id, v_marca, p_indicadores);\n", ""),
    ("ausente_apaga_participacao", "  if p_indicadores ? 'participacao' then", "  if true then"),
    ("ausente_apaga_pauta", "  if p_indicadores ? 'pauta_id' then", "  if true then"),
    ("ausente_apaga_porta_vozes", "  if p_indicadores ? 'porta_vozes' then", "  if true then"),
    ("lista_acrescenta", "    delete from clipping.materia_porta_vozes where materia_id = p_materia_id;\n", ""),
    ("null_do_json_recusado", "  if p_indicadores is null or jsonb_typeof(p_indicadores) = 'null' then", "  if p_indicadores is null then"),
    ("nao_objeto_passa", "  if jsonb_typeof(p_indicadores) <> 'object' then", "  if false then"),
    ("chave_desconhecida_passa", "  if p_indicadores - array['participacao', 'pauta_id', 'porta_vozes'] <> '{}'::jsonb then", "  if false then"),
    ("participacao_de_qualquer_tipo", "    if jsonb_typeof(p_indicadores -> 'participacao') not in ('string', 'null') then", "    if false then"),
    ("pauta_de_outro_cliente", "where p.id = v_pauta and p.marca = p_marca)", "where p.id = v_pauta)"),
    ("pauta_id_em_texto", "      if jsonb_typeof(p_indicadores -> 'pauta_id') <> 'number' or", "      if"),
    ("pauta_id_quebrado", " or p_indicadores ->> 'pauta_id' !~ '^\\d{1,18}$' then", " then"),
    ("porta_voz_de_outro_cliente", "where p.id = (v_item ->> 'id')::bigint and p.marca = p_marca)", "where p.id = (v_item ->> 'id')::bigint)"),
    ("porta_vozes_nao_lista", "      if jsonb_typeof(p_indicadores -> 'porta_vozes') <> 'array' then", "      if false then"),
    ("sem_teto_de_porta_vozes", "      if jsonb_array_length(p_indicadores -> 'porta_vozes') > 50 then", "      if false then"),
    ("item_sem_forma", "and v_item ->> 'id' ~ '^\\d{1,18}$' and jsonb_typeof(v_item -> 'papel') = 'string', false) then",
     "and v_item ->> 'id' ~ '^\\d{1,18}$' and jsonb_typeof(v_item -> 'papel') = 'string', true) then"),
    ("item_id_em_texto", " and jsonb_typeof(v_item -> 'id') = 'number'\n", "\n"),
    ("item_id_quebrado", "                        and v_item ->> 'id' ~ '^\\d{1,18}$' and", "                        and"),
    ("repetido_passa", "        if not found then\n          raise exception 'o mesmo porta-voz", "        if false then\n          raise exception 'o mesmo porta-voz"),
    ("entrevistado_sem_entrevista", "is distinct from 'entrevista' then", "is distinct from 'entrevista' and false then"),
    ("entrevistado_com_nulo", "is distinct from 'entrevista' then", "<> 'entrevista' then"),
    ("excluida_se_corrige", "where m.id = p_id and m.excluida_em is null for update;", "where m.id = p_id for update;"),
    ("excluida_aparece", "     and m.marca = p_marca\n     and m.excluida_em is null\n", "     and m.marca = p_marca\n"),
    # os cadastros
    ("porta_voz_repetido_por_caixa", "p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));\n  if v_id is not null then\n    raise exception 'este porta-voz",
     "p.marca = p_marca and p.nome = clipping.nome_limpo(p_nome);\n  if v_id is not null then\n    raise exception 'este porta-voz"),
    ("pauta_repetida_por_caixa", "p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));\n  if v_id is not null then\n    raise exception 'esta pauta",
     "p.marca = p_marca and p.nome = clipping.nome_limpo(p_nome);\n  if v_id is not null then\n    raise exception 'esta pauta"),
    ("indice_do_porta_voz_com_caixa", "on clipping.porta_vozes (marca, lower(nome));", "on clipping.porta_vozes (marca, nome);"),
    ("porta_voz_unico_entre_clientes", "on clipping.porta_vozes (marca, lower(nome));", "on clipping.porta_vozes (lower(nome));"),
    ("pauta_unica_entre_clientes", "on clipping.pautas (marca, lower(nome));", "on clipping.pautas (lower(nome));"),
    ("origem_livre", "  constraint pautas_origem check (origem in ('proativa', 'reativa', 'oportunidade', 'espontanea'))", "  constraint pautas_origem check (true)"),
    ("participacao_livre", "    participacao in ('entrevista', 'citacao_de_material', 'mencao', 'artigo_assinado')),", "    true),"),
    ("papel_livre", "check (papel in ('entrevistado', 'citado_de_material', 'autor', 'mencionado'))", "check (true)"),
    ("nome_do_porta_voz_sem_teto", "constraint porta_vozes_nome check (nome = clipping.nome_limpo(nome) and nome <> '' and length(nome) <= 200)",
     "constraint porta_vozes_nome check (nome = clipping.nome_limpo(nome) and nome <> '')"),
    ("cargo_sem_teto", " and cargo <> '' and length(cargo) <= 200)", " and cargo <> '')"),
    ("nome_da_pauta_sem_teto", " and nome <> '' and length(nome) <= 300)", " and nome <> '')"),
    ("corrigir_porta_voz_inexistente", "  if not found then\n    raise exception 'porta-voz inexistente'", "  if false then\n    raise exception 'porta-voz inexistente'"),
    ("corrigir_pauta_inexistente", "  if not found then\n    raise exception 'pauta inexistente'", "  if false then\n    raise exception 'pauta inexistente'"),
    ("corrigir_porta_voz_sem_autor", "ativo = p_ativo, atualizado_por = auth.uid()", "ativo = p_ativo"),
    ("corrigir_pauta_sem_autor", "ativa = p_ativa, atualizado_por = auth.uid()", "ativa = p_ativa"),
    ("sem_gatilho_porta_vozes", "create trigger porta_vozes_atualizado_em before update on clipping.porta_vozes\n  for each row execute function clipping.marcar_atualizado_em();", ""),
    ("sem_gatilho_pautas", "create trigger pautas_atualizado_em before update on clipping.pautas\n  for each row execute function clipping.marcar_atualizado_em();", ""),
    # as chaves estrangeiras
    ("pauta_sem_marca_na_fk", "foreign key (marca, pauta_id) references clipping.pautas (marca, id)", "foreign key (pauta_id) references clipping.pautas (id)"),
    ("porta_voz_sem_marca_na_fk", "foreign key (marca, porta_voz_id)\n    references clipping.porta_vozes (marca, id)", "foreign key (porta_voz_id)\n    references clipping.porta_vozes (id)"),
    ("materia_sem_marca_na_fk", "foreign key (marca, materia_id) references clipping.materias (marca, id)", "foreign key (materia_id) references clipping.materias (id)"),
    ("sem_cascata", "references clipping.porta_vozes (marca, id) on delete cascade", "references clipping.porta_vozes (marca, id)"),
    # os da revisão da #163: a matéria irmã, a chave da pauta, a leitura, os limites e o que não podia mudar
    ("lista_apaga_de_todas_as_materias","    delete from clipping.materia_porta_vozes where materia_id = p_materia_id;","    delete from clipping.materia_porta_vozes;"),
    ("lista_apaga_do_cliente_todo","    delete from clipping.materia_porta_vozes where materia_id = p_materia_id;","    delete from clipping.materia_porta_vozes where marca = p_marca;"),
    ("participacao_no_cliente_todo","p_indicadores ->> 'participacao' where id = p_materia_id;","p_indicadores ->> 'participacao' where marca = p_marca;"),
    ("participacao_em_todas","p_indicadores ->> 'participacao' where id = p_materia_id;","p_indicadores ->> 'participacao';"),
    ("pauta_no_cliente_todo","set pauta_id = v_pauta where id = p_materia_id;","set pauta_id = v_pauta where marca = p_marca;"),
    ("regra_so_com_chave_participacao","  if exists (select 1 from clipping.materia_porta_vozes l where","  if p_indicadores ? 'participacao' and exists (select 1 from clipping.materia_porta_vozes l where"),
    ("regra_so_com_chave_porta_vozes","  if exists (select 1 from clipping.materia_porta_vozes l where","  if p_indicadores ? 'porta_vozes' and exists (select 1 from clipping.materia_porta_vozes l where"),
    ("regra_olha_outra_materia","l.materia_id = p_materia_id and l.papel = 'entrevistado')","l.marca = p_marca and l.papel = 'entrevistado')"),
    ("regra_inversa_exige_porta_voz","  -- D5: quem tem","  if (select m.participacao from clipping.materias m where m.id = p_materia_id) = 'entrevista' and not exists (select 1 from clipping.materia_porta_vozes l where l.materia_id = p_materia_id) then raise exception 'x' using errcode='23514'; end if;\n  -- D5: quem tem"),
    ("incluir_materia_revoke_sem_anon","revoke all on function "+AI+"\n  from public, anon, service_role;","revoke all on function "+AI+"\n  from public, service_role;"),
    ("incluir_materia_revoke_sem_public","revoke all on function "+AI+"\n  from public, anon, service_role;","revoke all on function "+AI+"\n  from anon, service_role;"),
    ("incluir_materia_revoke_sem_service","revoke all on function "+AI+"\n  from public, anon, service_role;","revoke all on function "+AI+"\n  from public, anon;"),
    ("corrigir_materia_revoke_sem_anon","revoke all on function "+AC+"\n  from public, anon, service_role;","revoke all on function "+AC+"\n  from public, service_role;"),
    ("corrigir_materia_revoke_sem_service","revoke all on function "+AC+"\n  from public, anon, service_role;","revoke all on function "+AC+"\n  from public, anon;"),
    ("interna_revoke_sem_service","clipping.gravar_indicadores(bigint, text, jsonb) from public, anon, authenticated, service_role;","clipping.gravar_indicadores(bigint, text, jsonb) from public, anon, authenticated;"),
    ("pauta_fk_set_null","references clipping.pautas (marca, id);","references clipping.pautas (marca, id) on delete set null (pauta_id);"),
    ("pauta_fk_cascade","references clipping.pautas (marca, id);","references clipping.pautas (marca, id) on delete cascade;"),
    ("grant_authenticated_select",*extra("grant select on clipping.porta_vozes to authenticated;")),
    ("grant_authenticated_coluna",*extra("grant select (nome) on clipping.pautas to authenticated;")),
    ("grant_service_coluna",*extra("grant select (nome) on clipping.porta_vozes to service_role;")),
    ("grant_service_seq_select",*extra("grant select, update on sequence clipping.porta_vozes_id_seq to service_role;")),
    ("porta_vozes_sem_ordem","   order by p.nome collate \"C\", p.id;\n$$;\n\ncreate function clipping.listar_pautas","   order by p.id;\n$$;\n\ncreate function clipping.listar_pautas"),
    # tirar o collate "C" da ordem não entra: na imagem do ensaio a ordem padrão já é a do "C", e o mutante seria igual ao original
    ("pautas_ordem_por_id_desc","   order by p.nome collate \"C\", p.id;\n$$;\n\ncreate function clipping.listar_participacoes","   order by p.id desc;\n$$;\n\ncreate function clipping.listar_participacoes"),
    ("participacoes_ordem_desc","   order by m.id;","   order by m.id desc;"),
    ("participacoes_sem_ordem_interna"," order by l.porta_voz_id)"," order by l.porta_voz_id desc)"),
    ("participacoes_sem_filtro_de_cliente","     and m.marca = p_marca\n     and m.excluida_em is null\n   order","     and m.excluida_em is null\n   order"),
    ("porta_vozes_so_ativos","    from clipping.porta_vozes p\n   where (select saas.e_membro())","    from clipping.porta_vozes p\n   where p.ativo and (select saas.e_membro())"),
    ("pautas_so_ativas","    from clipping.pautas p\n   where (select saas.e_membro())","    from clipping.pautas p\n   where p.ativa and (select saas.e_membro())"),
    ("porta_vozes_ativo_constante","select p.id, p.nome, p.cargo, p.ativo\n","select p.id, p.nome, p.cargo, true\n"),
    ("indice_da_pauta_com_caixa","on clipping.pautas (marca, lower(nome));","on clipping.pautas (marca, nome);"),
    ("sem_indice_da_pauta","create unique index pautas_nome_unico on","create index pautas_nome_unico on"),
    ("nome_porta_voz_sem_btrim_no_check","constraint porta_vozes_nome check (nome = clipping.nome_limpo(nome) and","constraint porta_vozes_nome check ("),
    ("cargo_incluir_sem_btrim","values (p_marca, clipping.nome_limpo(p_nome), nullif(clipping.nome_limpo(p_cargo), ''), auth.uid())","values (p_marca, clipping.nome_limpo(p_nome), p_cargo, auth.uid())"),
    ("cargo_vazio_incluir","values (p_marca, clipping.nome_limpo(p_nome), nullif(clipping.nome_limpo(p_cargo), ''), auth.uid())","values (p_marca, clipping.nome_limpo(p_nome), clipping.nome_limpo(p_cargo), auth.uid())"),
    ("cargo_vazio_corrigir","cargo = nullif(clipping.nome_limpo(p_cargo), ''), ativo","cargo = clipping.nome_limpo(p_cargo), ativo"),
    ("teto_49","'porta_vozes') > 50 then","'porta_vozes') > 49 then"),
    ("teto_3","'porta_vozes') > 50 then","'porta_vozes') > 3 then"),
    ("teto_51","'porta_vozes') > 50 then","'porta_vozes') > 51 then"),
    ("participacao_vazia_vira_nulo","set participacao = p_indicadores ->> 'participacao'","set participacao = nullif(p_indicadores ->> 'participacao', '')"),
    ("sem_citacao_de_material","'entrevista', 'citacao_de_material', 'mencao', 'artigo_assinado')","'entrevista', 'mencao', 'artigo_assinado')"),
    ("sem_reativa","check (origem in ('proativa', 'reativa', ","check (origem in ('proativa', "),
    ("inativo_recusado","where p.id = (v_item ->> 'id')::bigint and p.marca = p_marca)","where p.id = (v_item ->> 'id')::bigint and p.marca = p_marca and p.ativo)"),
    ("pauta_inativa_recusada","where p.id = v_pauta and p.marca = p_marca)","where p.id = v_pauta and p.marca = p_marca and p.ativa)"),
    ("corrigir_tier_nulo_mantem","tier = p_tier, alcance = p_alcance","tier = coalesce(p_tier, tier), alcance = p_alcance"),
    ("corrigir_midia_nula_mantem","midia = nullif(btrim(p_midia), ''), tier","midia = coalesce(nullif(btrim(p_midia), ''), midia), tier"),
    ("corrigir_backlink_fora","backlink = p_backlink, atualizado_por","atualizado_por"),
    ("corrigir_materia_sem_autor","backlink = p_backlink, atualizado_por = auth.uid()","backlink = p_backlink"),
    ("incluir_tier_fora","nullif(btrim(p_midia), ''), p_tier, p_alcance","nullif(btrim(p_midia), ''), null, p_alcance"),
    ("guarda_depois_do_repetido_pauta","  if not (select saas.e_membro()) then\n    raise exception 'só membro cadastra pauta' using errcode = '42501';\n  end if;\n  select p.id into v_id from clipping.pautas p where p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));\n  if v_id is not null then\n    raise exception 'esta pauta já está cadastrada neste cliente' using errcode = '23505', detail = 'id ' || v_id;\n  end if;","  select p.id into v_id from clipping.pautas p where p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));\n  if v_id is not null then\n    raise exception 'esta pauta já está cadastrada neste cliente' using errcode = '23505', detail = 'id ' || v_id;\n  end if;\n  if not (select saas.e_membro()) then\n    raise exception 'só membro cadastra pauta' using errcode = '42501';\n  end if;"),
    ("corrigir_pauta_reativa","origem = p_origem, ativa = p_ativa","origem = p_origem, ativa = false"),
    ("corrigir_porta_voz_ativo_fixo","ativo = p_ativo, atualizado_por","ativo = false, atualizado_por"),
    # clipping.nome_limpo: a mesma pessoa não entra duas vezes por espaço invisível ou acento
    ("nome_limpo_exposta", "clipping.nome_limpo(text) from public, anon, authenticated, service_role;", "clipping.nome_limpo(text) from public, anon, service_role;"),
    ("nome_limpo_na_service_role", "clipping.nome_limpo(text) from public, anon, authenticated, service_role;", "clipping.nome_limpo(text) from public, anon, authenticated;"),
    ("nome_limpo_sem_nfc", "'', 'g'), NFC),", "'', 'g'), NFD),"),
    ("nome_limpo_so_espaco_comum", "'[\\s\\u0085\\u00a0", "'[ \\u0085\\u00a0"),
    ("nome_limpo_sem_nao_separavel", "\\u0085\\u00a0\\u1680", "\\u0085\\u1680"),
    ("nome_limpo_largura_zero_vira_espaco", "+', '', 'g'), NFC)", "+', ' ', 'g'), NFC)"),
    ("nome_limpo_sem_largura_zero", "\\u00ad\\u200b\\u200e", "\\u00ad\\u200e"),
    ("nome_limpo_sem_marca_de_direcao", "\\u200b\\u200e\\u200f\\u202a-\\u202e\\u2060", "\\u200b\\u2060"),
    ("nome_limpo_sem_isolador", "\\u2060\\u2066-\\u2069", "\\u2060"),
    ("nome_limpo_sem_juntor_de_palavra", "\\u202e\\u2060", "\\u202e"),
    ("nome_limpo_sem_hifen_opcional", "'[\\u00ad\\u200b", "'[\\u200b"),
    ("nome_limpo_sem_bom", "\\u2069\\ufeff]", "\\u2069]"),
    ("nome_limpo_nao_junta", "\\u3000]+', ' ', 'g')", "\\u3000]', ' ', 'g')"),
    ("nome_limpo_so_o_primeiro", "\\u3000]+', ' ', 'g')", "\\u3000]+', ' ')"),
    ("nome_limpo_definer", "language sql\nimmutable\nset search_path = ''", "language sql\nimmutable\nsecurity definer\nset search_path = ''"),
    ("nome_limpo_stable", "language sql\nimmutable\nset search_path = ''", "language sql\nstable\nset search_path = ''"),
    ("nome_limpo_sem_search_path", "language sql\nimmutable\nset search_path = ''", "language sql\nimmutable"),
    ("check_do_nome_com_btrim", "porta_vozes_nome check (nome = clipping.nome_limpo(nome)", "porta_vozes_nome check (nome = btrim(nome)"),
    ("check_do_cargo_com_btrim", "check (cargo = clipping.nome_limpo(cargo)", "check (cargo = btrim(cargo)"),
    ("check_da_pauta_com_btrim", "pautas_nome check (nome = clipping.nome_limpo(nome)", "pautas_nome check (nome = btrim(nome)"),
    ("incluir_porta_voz_com_btrim", "values (p_marca, clipping.nome_limpo(p_nome), nullif(", "values (p_marca, btrim(p_nome), nullif("),
    ("incluir_porta_voz_cargo_com_btrim", "p_nome), nullif(clipping.nome_limpo(p_cargo), '')", "p_nome), nullif(btrim(p_cargo), '')"),
    ("corrigir_porta_voz_com_btrim", "set nome = clipping.nome_limpo(p_nome), cargo", "set nome = btrim(p_nome), cargo"),
    ("corrigir_porta_voz_cargo_com_btrim", "cargo = nullif(clipping.nome_limpo(p_cargo), '')", "cargo = nullif(btrim(p_cargo), '')"),
    ("incluir_pauta_com_btrim", "values (p_marca, clipping.nome_limpo(p_nome), p_origem", "values (p_marca, btrim(p_nome), p_origem"),
    ("corrigir_pauta_com_btrim", "set nome = clipping.nome_limpo(p_nome), origem", "set nome = btrim(p_nome), origem"),
]


def psql(sql, banco="postgres"):
    r = subprocess.run(["docker", "exec", "-i", NOME, "psql", "-U", "postgres", "-d", banco, "-v", "ON_ERROR_STOP=1", "-q"],
                       input=sql.encode("utf-8"), capture_output=True)
    return r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")


def subir():
    subprocess.run(["docker", "run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine",
                    "postgres", "-c", "jit=off", "-c", "fsync=off"], check=True, capture_output=True)
    # a imagem sobe um servidor temporário para o initdb e o derruba: só o definitivo escuta em TCP
    for _ in range(90):
        if subprocess.run(["docker", "exec", NOME, "pg_isready", "-h", "127.0.0.1", "-U", "postgres", "-q"], capture_output=True).returncode == 0:
            break
        time.sleep(1)
    # numa chamada só: com a máquina carregada, o custo está em cada docker exec
    rc, saida = psql("\n".join(f"\\echo {a.name}\nbegin;\n{a.read_text(encoding='utf-8')}\n;commit;" for a in BASE))
    if rc:
        raise SystemExit(f"a base não montou: {saida[-600:]}")


def provar(item):
    """(nome, erro, onde morreu); onde morreu vazio = vivo."""
    i, (nome, sql) = item
    banco = f"m{i}"
    _, saida = psql(f"create database {banco} template postgres;\n\\c {banco}\nbegin;\n{sql}\n;commit;\n\\echo APLICOU\n"
                    f"\\set ON_ERROR_STOP 0\n{ENSAIO.read_text(encoding='utf-8')}\n\\c template1\ndrop database {banco};\n", "template1")
    if "APLICOU" not in saida:
        return nome, f"não aplicou: {' '.join(saida.split())[-200:]}", []
    m = re.search(r"ENSAIO saas_clipping_5: (\{.*\})", saida)
    if not m:
        return nome, None, ["ensaio abortou: " + " ".join(saida.split())[:160]]
    r = json.loads(m.group(1))
    DETALHE[nome] = "\n".join(f"  {k}: {v}" for k, v in r.items() if v != "ok")
    return nome, None, [k for k, v in r.items() if v != "ok"] + [f"c{n} faltou" for n in range(1, CASOS + 1) if f"c{n}" not in r]


def main():
    global MUTANTES
    if len(sys.argv) > 1:
        MUTANTES = [m for m in MUTANTES if m[0] in sys.argv[1:]]
    original = ARQ.read_text(encoding="utf-8")
    erros = [f"{n}: trecho aparece {original.count(a)} vezes" for n, a, _ in MUTANTES if original.count(a) != 1]
    fila = [("original", original)] + [(n, original.replace(a, d)) for n, a, d in MUTANTES if original.count(a) == 1]
    vivos, original_ok = [], False
    try:
        subir()
        with ThreadPoolExecutor(4) as ex:
            for nome, erro, mortes in ex.map(provar, enumerate(fila)):
                print(f"{nome}: {'ERRO, ' + erro if erro else ', '.join(mortes) or 'tudo ok'}", flush=True)
                if nome == "original":
                    original_ok = not erro and not mortes
                    if not original_ok:
                        print(DETALHE.get("original", ""), flush=True)
                elif erro:
                    erros.append(f"{nome}: {erro}")
                elif not mortes:
                    vivos.append(nome)
    finally:
        subprocess.run(["docker", "rm", "-fv", NOME], capture_output=True)
    print(f"original: {'ok' if original_ok else 'FALHOU'}; mutantes: {len(MUTANTES)}; "
          f"mortos: {len(MUTANTES) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
    return 0 if original_ok and not vivos and not erros else 1


if __name__ == "__main__":
    sys.exit(main())
