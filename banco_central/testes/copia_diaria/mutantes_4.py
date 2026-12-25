"""Mutantes da repositorio_20 (MOT-560): cada um tira ou afrouxa uma regra da fila de cadência (a leitura do texto, quem é
a pessoa, quem vence, o que não se grava, o sinal, a conferência, os elegíveis do S01) e tem de morrer no ensaio
4_fila_de_cadencia.sql, com uma mensagem FALHOU. O motor é o do mutantes_3.py: um Postgres 17 descartável, a cadeia montada
uma vez sem a migração, e uma cópia dela por mutante.
Uso, da raiz do repositório: python -I banco_central/testes/copia_diaria/mutantes_4.py
Fora da lista, por serem equivalentes ou não medidos aqui: o prazo do lock_timeout, o índice e o texto dos comentários.
"""

import importlib.util
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
MIG = AQUI.parents[1] / "migracoes"
spec = importlib.util.spec_from_file_location("motor", AQUI / "mutantes_3.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)

EXCLUIDA = "n := jsonb_set(n, '{inscricao_excluida}', to_jsonb((n->>'inscricao_excluida')::int + 1)); continue;"
TROCA_RESPOSTA = "delete from respostas where id = q.id;"
A_MESMA = "where y.toque_id = x.toque_id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana'\n"
NAO_SEM_A_MESMA = "if q.interesse = 'nao' and q.la is null then\n"
PASSA_O_NAO = "if q.interesse = 'nao' and q.interesse_la is distinct from 'interessado' then\n"
SEM_DATA_DA_FILA = "where x.inscricao_id = v_ins and x.toque_id = v_ult_toque and x.fonte = c_origem and x.excluido_em is null and x.recebida_em is null;"
SO_A_DA_FILA = """           or exists (select 1 from toques t where t.inscricao_id = vi.id and t.excluido_em is null
                       and (t.fonte = 'central' or (t.fonte = c_origem and t.fonte_ref is distinct from p_aba)))) then"""

# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    # a leitura do texto
    ("so_o_ano_corrente", "array[extract(year from p_hoje)::int, extract(year from p_hoje)::int - 1]", "array[extract(year from p_hoje)::int]"),
    ("aceita_futuro", "if v_dia <= p_hoje then dia := v_dia; exit; end if;", "dia := v_dia; exit;"),
    ("nao_enviado_vira_toque", "if substr(v_resto, length(v_chave) + 1) ~ '^enviad[oa]'", "if substr(v_resto, length(v_chave) + 1) ~ 'enviad[oa]'"),
    ("toque_sem_enviado", "if substr(v_resto, length(v_chave) + 1) ~ '^enviad[oa]'", "if true"),
    ("com_acento_e_caixa", "lower(normalize(coalesce(p_texto, ''), NFD))", "coalesce(p_texto, '')"),
    ("sem_parecido", "then tipo := 'parecido'; end if;", "then tipo := 'outra'; end if;"),
    ("espaco_duro", "replace(coalesce(p_texto, ''), chr(160), ' ')", "coalesce(p_texto, '')"),
    ("quebra_do_windows", "'\\r?\\n'", "'\\n\\n'"),
    # quem é a pessoa
    ("id_e_link_diferentes_passa", "if v_slug is not null and v_por_link is distinct from v_id\n", "if false and v_por_link is distinct from v_id\n"),
    ("sem_slug_pct", "where chave = 'linkedin:' || slug_pct(v_slug);", "where chave = 'linkedin:' || lower(v_slug);"),
    ("sem_lapide", "if tem_lapide(chaves_lapide(", "if false and tem_lapide(chaves_lapide("),
    ("sem_bloqueio", "if v_id = any (v_bloqueadas) then", "if false then"),
    ("acha_so_pela_chave", "(i.pessoa_id = v_id or i.chave_contato = vp.chave)", "(i.chave_contato = vp.chave)"),
    ("acha_so_pela_pessoa", "(i.pessoa_id = v_id or i.chave_contato = vp.chave)", "(i.pessoa_id = v_id)"),
    ("a_classificar_so_as_de_hoje", "select count(*) into v_n from respostas x join inscricoes i on i.id = x.inscricao_id\n", "select count(*) into v_n from respostas x join inscricoes i on i.id = x.inscricao_id and x.carga_id = p_carga_id\n"),
    ("a_classificar_com_interesse", "and x.fonte_ref = p_aba and x.interesse is null and x.excluido_em is null", "and x.fonte_ref = p_aba and x.excluido_em is null"),
    ("a_classificar_excluida", "and x.interesse is null and x.excluido_em is null and i.excluido_em is null", "and x.interesse is null and i.excluido_em is null"),
    ("a_classificar_inscricao_excluida", "and x.interesse is null and x.excluido_em is null and i.excluido_em is null", "and x.interesse is null and x.excluido_em is null"),
    ("a_classificar_da_copies", "where x.fonte = c_origem and x.fonte_ref = p_aba and x.interesse", "where x.fonte_ref = p_aba and x.interesse"),
    ("a_classificar_conferencia", "if v_conferir then v_n := v_n + (n->>'respostas_novas')::int; end if;", "null;"),
    ("a_classificar_sem_aviso", "avisos := avisos || jsonb_build_object('tipo', 'resposta_a_classificar'", "ids_antes := avisos || jsonb_build_object('tipo', 'resposta_a_classificar'"),
    ("sem_perfil_publico_passa", "if not starts_with(vp.chave, 'linkedin:') then\n", "if false then\n"),
    ("sem_perfil_publico_so_salesnav_sem_link", "if not starts_with(vp.chave, 'linkedin:') then\n", "if vp.linkedin_url is null then\n"),
    ("link_de_ninguem_passa", "           and (v_por_link is not null\n", "           and (v_por_link is not null) and (true\n"),
    # a recusa marcada na resposta da fila, quando a Copies assume
    ("nao_quero_nao_passa", "update respostas set interesse = 'nao' where id = q.la;", "null;"),
    ("nao_quero_vence_interessado", PASSA_O_NAO, "if q.interesse = 'nao' then\n"),
    ("nao_quero_perde_do_indicou", PASSA_O_NAO, "if q.interesse = 'nao' and q.interesse_la is null then\n"),
    ("nao_quero_sem_ninguem_marcar", PASSA_O_NAO, "if q.interesse_la is distinct from 'interessado' then\n"),
    ("nao_quero_de_outro_toque", A_MESMA, A_MESMA.replace("y.toque_id = x.toque_id", "y.inscricao_id = x.inscricao_id")),
    ("nao_quero_da_excluida", A_MESMA, A_MESMA.replace("y.excluido_em is null and ", "")),
    ("nao_quero_da_automatica", A_MESMA, A_MESMA.replace(" and y.tipo = 'humana'", "")),
    ("nao_quero_da_propria_fila", A_MESMA, A_MESMA.replace("y.fonte = 'central' and ", "")),
    ("nao_quero_sem_olhar_a_data", "and y.recebida_em >= x.recebida_em\n", "\n"),
    ("nao_quero_so_data_maior", "and y.recebida_em >= x.recebida_em\n", "and y.recebida_em > x.recebida_em\n"),
    ("nao_quero_sem_data_passa", "and y.recebida_em >= x.recebida_em\n", "and coalesce(y.recebida_em >= x.recebida_em, true)\n"),
    ("nao_quero_vai_para_a_antiga", "order by y.recebida_em desc, y.id desc limit 1) m on true", "order by y.recebida_em, y.id limit 1) m on true"),
    ("nao_quero_nao_fica", NAO_SEM_A_MESMA, "if false then\n"),
    ("resposta_sem_recusa_fica", NAO_SEM_A_MESMA, "if q.la is null then\n"),
    ("nao_quero_mantido_sem_contar", "to_jsonb((n->>'nao_quero_mantido')::int + 1)", "to_jsonb((n->>'nao_quero_mantido')::int)"),
    ("troca_conta_a_que_fica", "'{nao_quero_mantido}', to_jsonb((n->>'nao_quero_mantido')::int + 1)); continue;",
     "'{nao_quero_mantido}', to_jsonb((n->>'nao_quero_mantido')::int + 1)); n := jsonb_set(n, '{respostas_trocadas}', to_jsonb((n->>'respostas_trocadas')::int + 1)); continue;"),
    ("troca_sem_resposta_de_gente", "y.inscricao_id = vi.id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana') loop",
     "y.inscricao_id = vi.id and y.excluido_em is null and y.fonte = 'central') loop"),
    ("troca_na_aba_desligada", "          continue when v_conferir;\n", "          continue when p_conferir;\n"),
    ("troca_na_conferencia", "          continue when v_conferir;\n", "          continue when not cfg.ligada;\n"),
    ("repetida_passa", "if v_id = any (v_vistos) then", "if false then"),
    ("nao_devolve_id", "ids := ids || jsonb_build_object('link', r#>>'{campos,linkedin}', 'id', v_id);", "null;"),
    # quem vence
    ("fila_manda_na_central", "if v_tem_insc and (vi.fonte is distinct from c_origem or vi.fonte_ref is distinct from p_aba\n", "if v_tem_insc and (false\n"),
    ("nao_ve_o_andamento_da_copies", " or vi.fonte_ref is distinct from p_aba\n", "\n"),
    ("nao_ve_a_copies_assumir", SO_A_DA_FILA, "           ) then"),
    ("origem_central", "c_origem constant text := 'central_fila';", "c_origem constant text := 'central';"),
    # o envio anotado errado (ensaio 7b)
    ("nao_enviado_desfaz_o_envio", "        n := jsonb_set(n, '{toque_sumiu_do_texto}',",
     "        update toques t set envio = 'nao_enviado', enviado_em = null where t.inscricao_id = vi.id and t.fonte = c_origem and exists (select 1 from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o where o.tipo = 'nao_enviado' and o.toque_n = t.toque_n);\n        n := jsonb_set(n, '{toque_sumiu_do_texto}',"),
    ("linha_corrigida_muda_a_copies", "        n := jsonb_set(n, '{toques_so_na_fila}',",
     "        update toques t set enviado_em = o.dia::timestamp at time zone 'America/Sao_Paulo' from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o where o.tipo = 'toque' and o.toque_n = t.toque_n and t.toque_n > 0 and t.inscricao_id = vi.id and t.envio = 'enviado';\n        n := jsonb_set(n, '{toques_so_na_fila}',"),
    ("excluida_volta", EXCLUIDA, EXCLUIDA.replace(" continue;", "")),
    ("resposta_em_dobro", TROCA_RESPOSTA, "null;"),
    ("homonimo_cria_outra", "continue when not v_tem_insc;", "null;"),
    ("homonimo_para_a_fila", "continue when not v_tem_insc;", "continue;"),
    # o andamento
    ("cortado_em_trabalho", "when 'cortado' then 'Retirar da cadência' end;", "when 'cortado' then 'Em trabalho' end;"),
    ("reuniao_em_trabalho", "when 'reuniao' then 'Reunião marcada'", "when 'reuniao' then 'Em trabalho'"),
    ("sem_resposta_desconhecido", "when 'semresposta' then 'Em trabalho'", "when 'sem resposta' then 'Em trabalho'"),
    ("desconhecido_grava", "if v_situacao is null then\n", "if false then\n"),
    ("a_fazer_grava", "if v_and in ('', 'afazer') or v_and like 'aguardando%' then", "if v_and = '' or v_and like 'aguardando%' then"),
    ("reuniao_realizada_volta", "and not (v_and = 'reuniao' and vi.andamento like 'Reunião%') then", "then"),
    ("andamento_nao_atualiza", "update inscricoes set andamento = v_situacao, carga_id = p_carga_id where id = vi.id;", "null;"),
    # os toques
    ("sem_prazo", "c_prazo_dias constant int := 90;", "c_prazo_dias constant int := 9000;"),
    ("inscreve_sem_toque", "        if v_n = 0 then\n", "        if false then\n"),
    ("sinal_mais_velho", "order by s.criado_em desc, s.id desc limit 1;", "order by s.criado_em, s.id limit 1;"),
    ("sinal_excluido_vale", "and s.codigo_sinal = cfg.codigo_sinal and s.excluido_em is null\n", "and s.codigo_sinal = cfg.codigo_sinal\n"),
    ("sinal_de_outro_codigo", "and s.codigo_sinal = cfg.codigo_sinal and s.excluido_em is null\n", "and s.excluido_em is null\n"),
    ("sinal_nao_gravado", "'enviado', q.dia::timestamp at time zone 'America/Sao_Paulo', v_sinal,", "'enviado', q.dia::timestamp at time zone 'America/Sao_Paulo', null,"),
    ("sinal_nao_preenche", "           or (vt.sinal_id is null and v_sinal is not null) then", "           then"),
    ("sinal_troca", "sinal_id = coalesce(sinal_id, v_sinal), carga_id", "sinal_id = v_sinal, carga_id"),
    ("ano_troca", "elsif to_char(vt.enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') is distinct from to_char(q.dia, 'DD/MM')",
     "elsif (vt.enviado_em at time zone 'America/Sao_Paulo')::date is distinct from q.dia"),
    ("ano_troca_com_o_sinal", "then enviado_em else q.dia::timestamp at time zone 'America/Sao_Paulo' end,", "then q.dia::timestamp at time zone 'America/Sao_Paulo' else q.dia::timestamp at time zone 'America/Sao_Paulo' end,"),
    ("data_nao_corrige", "else q.dia::timestamp at time zone 'America/Sao_Paulo' end,", "else enviado_em end,"),
    ("toque_excluido_muda", "elsif vt.excluido_em is not null then", "elsif false then"),
    ("ultima_linha_vale", "order by o.toque_n, o.ordem loop", "order by o.toque_n, o.ordem desc loop"),
    # a resposta
    ("resposta_guarda_texto", "'Respondeu (anotado na fila; o texto fica na planilha)', c_origem", "r#>>'{campos,observacao}', c_origem"),
    ("resposta_repete", "((x.excluido_em is null and x.tipo = 'humana') or x.fonte = c_origem)", "false"),
    ("resposta_excluida_volta", "((x.excluido_em is null and x.tipo = 'humana') or x.fonte = c_origem)", "(x.excluido_em is null and x.tipo = 'humana')"),
    ("resposta_com_data_do_toque", "select o.dia into v_resp_dia from", "select v_ult_dia into v_resp_dia from"),
    ("resposta_do_reuniao_falta", "if v_and in ('respondeu', 'reuniao') and not v_tem_resp then", "if v_and in ('respondeu') and not v_tem_resp then"),
    ("data_da_resposta_nao_entra", "update respostas set recebida_em = v_resp_dia::timestamp at time zone 'America/Sao_Paulo', carga_id = p_carga_id\n",
     "update respostas set recebida_em = recebida_em\n"),
    ("data_da_resposta_de_outro_toque", SEM_DATA_DA_FILA, SEM_DATA_DA_FILA.replace(" and x.toque_id = v_ult_toque", "")),
    ("data_da_resposta_troca", SEM_DATA_DA_FILA, SEM_DATA_DA_FILA.replace(" and x.recebida_em is null", "")),
    ("cortado_sempre_a_conferir", "elsif v_and = 'cortado' and v_resp_dia is not null and not v_tem_resp then", "elsif v_and = 'cortado' and not v_tem_resp then"),
    ("cortado_de_quem_respondeu", "elsif v_and = 'cortado' and v_resp_dia is not null and not v_tem_resp then", "elsif v_and = 'cortado' and v_resp_dia is not null then"),
    ("cortado_sem_aviso", "avisos := avisos || jsonb_build_object('tipo', 'cortado_a_conferir'", "ids_antes := avisos || jsonb_build_object('tipo', 'cortado_a_conferir'"),
    # a conferência, o erro e as contagens
    ("desligada_grava", "v_conferir := p_conferir or not cfg.ligada;", "v_conferir := p_conferir;"),
    ("conferencia_grava", "v_conferir := p_conferir or not cfg.ligada;", "v_conferir := not cfg.ligada;"),
    ("conferencia_devolve_id", "case when v_conferir then '[]'::jsonb else ids end", "ids"),
    ("erro_mostra_mensagem", "'codigo', sqlstate)", "'codigo', sqlerrm)"),
    ("erro_mantem_contagem", "n := jsonb_set(n_antes, '{erro_na_linha}'", "n := jsonb_set(n, '{erro_na_linha}'"),
    ("erro_mantem_id", " ids := ids_antes;\n", "\n"),
    ("contagens_fora_da_carga", "if p_carga_id is not null and not p_conferir then\n    update cargas", "if false then\n    update cargas"),
    ("apaga_o_resumo_da_carga", "resumo = jsonb_set(coalesce(resumo, '{}'::jsonb), '{filas}',", "resumo = jsonb_set('{}'::jsonb, '{filas}',"),
    ("fora_da_aba_nao_conta", "n := jsonb_set(n, '{fora_da_aba}', to_jsonb(v_n));", "null;"),
    ("cadencia_fechada_passa", "if cadencia_fechada(cfg.cadencia_id)\n", "if false\n"),
    ("cadencia_excluida_passa", "(c.excluido_em is not null or e.excluido_em is not null)", "(e.excluido_em is not null)"),
    ("estrategia_excluida_passa", "(c.excluido_em is not null or e.excluido_em is not null)", "(c.excluido_em is not null)"),
    ("hoje_e_amanha", "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;", "v_hoje date := (now() at time zone 'America/Sao_Paulo')::date + 1;"),
    ("aba_de_selecao_passa", "if not found or cfg.tipo <> 'cadencia' then", "if not found then"),
    ("sem_autor", "    perform set_config('app.usuario', 'cópia diária da Central (' || p_aba || ')', true);\n", ""),
    # o cadastro, o acesso e a visão do S01
    ("nasce_ligada", "         false, 'Fila do S01.", "         true, 'Fila do S01."),
    ("cadastro_sem_trava", "(tipo = 'cadencia' and cadencia_id is not null and passos is not null", "(tipo = 'cadencia'"),
    ("cadastro_passos_vazios", "and passos @? '$[0]' and not", "and not"),
    ("cadastro_passo_sem_numero", "|| !exists(@.toque_n ? (@.type() == \"number\"))", ""),
    ("cadastro_passo_sem_rotulo", "!exists(@.rotulo ? (@.type() == \"string\" && @ != \"\"))\n                                                   || ", ""),
    ("cadastro_rotulo_vazio", " && @ != \"\"", ""),
    ("acesso_chave", "revoke all on function banco_central.fila_chave(text) from public, anon, authenticated, service_role;\n", ""),
    ("acesso_leitura", "revoke all on function banco_central.fila_le_observacao(text, jsonb, date) from public, anon, authenticated, service_role;\n", ""),
    ("acesso_gravacao", "revoke all on function banco_central.fila_grava_cadencia(text, jsonb, bigint, boolean) from public, anon, authenticated, service_role;\n", ""),
    ("visao_sem_security_invoker", "v_s01_avaliacao with (security_invoker = true) as '", "v_s01_avaliacao with (security_invoker = false) as '"),
    ("visao_como_antes", "d := replace(d, c_trocas[i], c_trocas[i + 1]);", "null;"),
    ("visao_planilha_como_formal", "ARRAY[''central''::text, ''central_fila''::text]", "ARRAY[''nenhuma''::text]"),
    ("visao_esquece_a_central", "ARRAY[''central''::text, ''central_fila''::text]", "ARRAY[''central_fila''::text]"),
    ("visao_esquece_a_fila", "ARRAY[''central''::text, ''central_fila''::text]", "ARRAY[''central''::text]"),
    ("visao_sem_exigir_aprovado", "OR (s.situacao <> ''aprovado''::text))'", "OR (s.situacao IS NULL))'"),
    ("visao_barra_o_aprovado", "OR (s.situacao <> ''aprovado''::text))'", "OR (s.situacao IS NOT NULL))'"),
]

motor.ARQ = next(iter(sorted(MIG.glob("*_repositorio_20_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_20_*.sql"))
motor.FORA = motor.fora_da_cadeia(motor.ARQ)
motor.NOME = motor.NOME.replace("copia3", "copia4")
motor.MUTANTES = MUTANTES
motor.UM = motor.UM.replace("MIGRACAO_19=", "MIGRACAO_20=").replace("3_sem_conexao.sql", "4_fila_de_cadencia.sql")

if __name__ == "__main__":
    sys.exit(motor.main())
