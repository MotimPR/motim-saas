"""Mutantes da repositorio_24 (MOT-585): os seis primeiros grupos desfazem um conserto por vez (o ensaio tem de falhar na
função de antes), e os outros afrouxam uma regra dele. Cada um tem de morrer no ensaio 7_consertos_da_copia.sql, com uma
mensagem FALHOU. O motor é o do mutantes_3.py: um Postgres 17 descartável, a cadeia montada uma vez sem a migração, e uma
cópia dela por mutante.
Uso, da raiz do repositório: python -I banco_central/testes/copia_diaria/mutantes_7.py
Fora da lista, por serem equivalentes ou não medidos aqui: o prazo do lock_timeout, o revoke repetido nas duas funções que já
existiam (o create or replace preserva os grants), o texto dos comentários e as palavras em si, que são as da repositorio_23
(a parte 1 do ensaio compara os textos, e quem as prova é o mutantes_6.py).
"""

import importlib.util
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
MIG = AQUI.parents[1] / "migracoes"
spec = importlib.util.spec_from_file_location("motor", AQUI / "mutantes_3.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)

SOLTA = "if q.interesse = 'nao' and q.interesse_la = 'interessado' and interesse_claro(q.analise_la) then"
A_MAO = "or interesse_claro(vr.analise, vr.atualizado_por not like 'cópia diária da Central%')) then vr.interesse"
REPETE = "and cg.iniciada_em >= leitura_anterior_da_rotina(v_hoje)"
CORTADA = "or v_int is not null and t#>>'{resposta,analise}' ~* padrao_da_analise('recusa_que_segura')"

# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    # sem o conserto 1: o envio do Cockpit sem data
    ("sem_1_envio_sem_data", "check (envio_cockpit_em is null or envio <> 'enviado' or enviado_em is not null)", "check (true)"),
    ("exige_data_da_central", "check (envio_cockpit_em is null or envio", "check (envio"),
    ("exige_data_do_nao_enviado", "or envio <> 'enviado' or enviado_em", "or enviado_em"),
    # sem o conserto 2: a trava que segura quem grava uma linha filha
    ("sem_2_trava_copy", "$n$order by id limit 1 for no key update;$n$", "$n$order by id limit 1 for update;$n$"),
    ("sem_2_trava_toque", "$n$and excluido_em is null for no key update;$n$", "$n$and excluido_em is null for update;$n$"),
    # sem o conserto 3: a célula de aprovação vazia
    ("sem_3_celula_vazia_copy", "or c->>'aprovacao' = 'pendente' ", "or false "),
    ("sem_3_celula_vazia_toque", "or t->>'aprovacao' is null ", "or false "),
    ("celula_que_muda_nao_decide_copy", "or c->>'aprovacao' = 'pendente' ", "or true "),
    ("celula_que_muda_nao_decide_toque", "or t->>'aprovacao' is null ", "or true "),
    # sem o conserto 4: o "não quero" marcado durante a cópia
    ("sem_4_trava_resposta", "order by id limit 1 for no key update;\n          if vr.id", "order by id limit 1;\n          if vr.id"),
    ("sem_trava_resposta_da_fila", "for no key update of x loop", "loop"),
    # sem o conserto 6: o "não quero" da fila
    ("sem_6_qualquer_interessado_solta", SOLTA, "if q.interesse = 'nao' and q.interesse_la = 'interessado' then"),
    ("solta_pela_analise_sem_a_marca", SOLTA, "if q.interesse = 'nao' and interesse_claro(q.analise_la) then"),
    ("solta_mesmo_com_nao_na_copies", SOLTA, "if q.interesse = 'nao' and q.interesse_la is distinct from 'neutro' and interesse_claro(q.analise_la) then"),
    ("solta_na_duvida", "and interesse_claro(q.analise_la) then", "and interesse_claro(q.analise_la, true) then"),
    ("nada_solta", SOLTA, "if false then"),
    ("avisa_sem_nao_quero_na_fila", SOLTA, "if q.interesse_la = 'interessado' and interesse_claro(q.analise_la) then"),
    ("passa_sem_nao_quero_na_fila", "elsif q.interesse = 'nao' and q.interesse_la", "elsif q.interesse_la"),
    ("nao_passa_o_nao_quero", "elsif q.interesse = 'nao' and q.interesse_la is distinct from 'nao' then", "elsif false then"),
    ("nao_passa_sobre_o_vazio", "and q.interesse_la is distinct from 'nao' then", "and q.interesse_la <> 'nao' then"),
    ("regrava_o_que_ja_e_nao_quero", "elsif q.interesse = 'nao' and q.interesse_la is distinct from 'nao' then", "elsif q.interesse = 'nao' then"),
    ("contradicao_sem_aviso", "if q.interesse_la = 'interessado' then   -- as duas", "if false then   -- as duas"),
    ("contradicao_avisa_sempre", "if q.interesse_la = 'interessado' then   -- as duas", "if true then   -- as duas"),
    ("contradicao_com_o_tipo_errado", "'tipo', 'possivel_interesse', 'resposta', q.la", "'tipo', 'nao_quero_retirado', 'resposta', q.la"),
    ("retirada_na_fila_sem_aviso", "v_um_dia := v_um_dia || jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', q.la);", "null;"),
    ("aviso_com_o_id_da_fila", "jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', q.la)", "jsonb_build_object('tipo', 'nao_quero_retirado', 'resposta', q.id)"),
    ("erro_guarda_o_aviso", "ids := ids_antes; v_um_dia := um_dia_antes;", "ids := ids_antes;"),
    ("erro_apaga_os_avisos_de_antes", "ids := ids_antes; v_um_dia := um_dia_antes;", "ids := ids_antes; v_um_dia := '[]';"),
    # os avisos da fila na carga
    ("fila_nao_avisa", "if jsonb_array_length(v_um_dia) > 0 then", "if false then"),
    ("fila_nao_muda_a_situacao", "then 'com_aviso' else situacao end\n       where", "then situacao else situacao end\n       where"),
    ("fila_apaga_a_divergencia", "case when situacao = 'ok' and jsonb_array_length(v_novos) > 0 then", "case when jsonb_array_length(v_novos) > 0 then"),
    ("fila_apaga_os_avisos_da_carga", "jsonb_build_object('avisos', coalesce(v_resumo->'avisos', '[]'::jsonb) || v_novos,", "jsonb_build_object('avisos', v_novos,"),
    ("fila_nao_guarda_os_dela", "coalesce(v_resumo->'avisos_de_um_dia', '[]'::jsonb) || v_um_dia)", "coalesce(v_resumo->'avisos_de_um_dia', '[]'::jsonb))"),
    ("fila_apaga_os_guardados", "coalesce(v_resumo->'avisos_de_um_dia', '[]'::jsonb) || v_um_dia)", "v_um_dia)"),
    ("fila_repete_o_da_carga", "avisos_de_um_dia(v_um_dia, coalesce(v_resumo->'avisos', '[]'::jsonb), nullif", "avisos_de_um_dia(v_um_dia, '[]'::jsonb, nullif"),
    ("fila_com_a_celula_antiga", "nullif(current_setting('app.copia_refs', true), '')::jsonb", "null::jsonb"),
    ("carga_nao_passa_as_celulas", "perform set_config('app.copia_refs', v_refs::text, true);", "null;"),
    # a marca à mão, na cópia
    ("a_mao_so_sobre_o_claro", A_MAO, "or interesse_claro(vr.analise)) then vr.interesse"),
    ("a_da_fila_conta_como_a_mao", A_MAO, "or interesse_claro(vr.analise, true)) then vr.interesse"),
    ("a_mao_so_pelo_nome_exato", "not like 'cópia diária da Central%'", "<> 'cópia diária da Central'"),
    ("a_mao_ao_contrario", "vr.atualizado_por not like", "vr.atualizado_por like"),
    ("a_mao_nunca_cai", A_MAO, "or vr.atualizado_por not like 'cópia diária da Central%') then vr.interesse"),
    ("a_mao_sempre_cai", A_MAO, "or false) then vr.interesse"),
    ("duvida_solta_na_copia", "(not interesse_claro(t#>>'{resposta,analise}')\n", "(not interesse_claro(t#>>'{resposta,analise}', true)\n"),
    ("duvida_nova_solta_a_marca_a_mao", "(not interesse_claro(t#>>'{resposta,analise}')\n",
     "(not interesse_claro(t#>>'{resposta,analise}', vr.atualizado_por not like 'cópia diária da Central%')\n"),
    ("nao_quero_nunca_sai", "(not interesse_claro(t#>>'{resposta,analise}')\n", "(true\n"),
    # o que é interesse claro
    ("claro_sem_olhar_a_recusa", "and p_analise !~* banco_central.padrao_da_analise('recusa_que_segura')", "and true"),
    ("claro_com_o_corte_novo", "and p_analise !~* banco_central.padrao_da_analise('recusa_que_segura')", "and p_analise !~* banco_central.padrao_da_analise('recusa')"),
    ("claro_sem_olhar_a_duvida", "(p_aceita_duvida or p_analise !~* banco_central.padrao_da_analise('duvida'))", "true"),
    ("claro_ignora_o_parametro", "(p_aceita_duvida or p_analise !~*", "(p_analise !~*"),
    # "agora" e "hoje"
    ("sem_o_corte_novo_na_recusa", "x.recusa_ini || x.nega_ini || x.corte || '|agora|hoje' ||", "x.recusa_ini || x.nega_ini || x.corte ||"),
    ("sem_o_corte_novo_no_nega", "when 'nega' then x.nega_ini || x.corte || '|agora|hoje' ||", "when 'nega' then x.nega_ini || x.corte ||"),
    ("sem_o_agora_na_recusa", "x.recusa_ini || x.nega_ini || x.corte || '|agora|hoje' ||", "x.recusa_ini || x.nega_ini || x.corte || '|hoje' ||"),
    ("sem_o_hoje_na_recusa", "x.recusa_ini || x.nega_ini || x.corte || '|agora|hoje' ||", "x.recusa_ini || x.nega_ini || x.corte || '|agora' ||"),
    ("sem_o_agora_no_nega", "when 'nega' then x.nega_ini || x.corte || '|agora|hoje' ||", "when 'nega' then x.nega_ini || x.corte || '|hoje' ||"),
    ("sem_o_hoje_no_nega", "when 'nega' then x.nega_ini || x.corte || '|agora|hoje' ||", "when 'nega' then x.nega_ini || x.corte || '|agora' ||"),
    ("corte_novo_na_que_segura", "when 'recusa_que_segura' then x.recusa_ini || x.nega_ini || x.corte ||", "when 'recusa_que_segura' then x.recusa_ini || x.nega_ini || x.corte || '|agora|hoje' ||"),
    # a recusa cortada pelo "agora" ou pelo "hoje", em resposta com interesse lido
    ("recusa_cortada_sem_aviso", CORTADA, "or false"),
    ("recusa_cortada_com_o_corte_novo", CORTADA, CORTADA.replace("recusa_que_segura", "recusa")),
    ("recusa_cortada_sem_interesse_lido", CORTADA, CORTADA.replace("v_int is not null and ", "")),
    ("recusa_cortada_so_no_interessado", CORTADA, CORTADA.replace("v_int is not null", "v_int = 'interessado'")),
    ("recusa_cortada_so_no_comeco_claro", CORTADA, CORTADA.replace("v_int is not null", "t#>>'{resposta,analise}' ~* c_claro")),
    ("recusa_cortada_no_que_alguem_ja_leu", CORTADA, CORTADA.replace("v_int is not null", "coalesce(v_int, vr.interesse) is not null")),
    ("recusa_cortada_so_em_analise_igual", CORTADA,
     CORTADA.replace("v_int is not null", "v_int is not null and (vr.id is null or vr.analise is not distinct from t#>>'{resposta,analise}')")),
    ("recusa_inteira_so_com_interesse_lido", "and (t#>>'{resposta,analise}' ~* c_recusa\n", "and (false\n"),
    # o aviso de que a cópia tirou
    ("retirada_sem_aviso", "if vr.interesse = 'nao' and v_ficou is distinct from 'nao' then", "if false then"),
    ("avisa_toda_mudanca", "if vr.interesse = 'nao' and v_ficou is distinct from 'nao' then", "if v_ficou is distinct from vr.interesse then"),
    ("avisa_o_que_ficou", "if vr.interesse = 'nao' and v_ficou is distinct from 'nao' then", "if vr.interesse = 'nao' then"),
    # uma vez, e não por sete dias
    ("nao_repete_o_da_copia_anterior", "from cargas cg cross join", "from (select * from cargas where false) cg cross join"),
    ("repete_para_sempre", REPETE, "and true"),
    ("repete_so_o_de_hoje", REPETE, "and cg.iniciada_em >= v_hoje::timestamp at time zone 'America/Sao_Paulo'"),
    ("repete_o_da_hora_exata_nao", REPETE, "and cg.iniciada_em > leitura_anterior_da_rotina(v_hoje)"),
    ("repete_o_de_outra_carga", "where cg.tipo = 'copia_diaria' and cg.id <> v_carga", "where cg.id <> v_carga"),
    ("guarda_os_repetidos", "p_prazo_aviso, 'avisos_de_um_dia', v_um_dia)$n$", "p_prazo_aviso, 'avisos_de_um_dia', v_um_dia || coalesce((select jsonb_agg(x) from cargas cg cross join lateral jsonb_array_elements(cg.resumo->'avisos_de_um_dia') x where cg.tipo = 'copia_diaria' and cg.iniciada_em >= leitura_anterior_da_rotina(v_hoje)), '[]'::jsonb))$n$"),
    ("nao_guarda", "p_prazo_aviso, 'avisos_de_um_dia', v_um_dia)$n$", "p_prazo_aviso)$n$"),
    ("apaga_os_outros_avisos", "avisos := avisos || avisos_de_um_dia(v_um_dia || ", "avisos := avisos_de_um_dia(v_um_dia || "),
    ("segunda_le_a_quinta", "when 1 then 3 when", "when 1 then 4 when"),
    ("segunda_le_o_domingo", "when 1 then 3 when", "when 1 then 1 when"),
    ("domingo_le_o_sabado", "when 7 then 2 else", "when 7 then 1 else"),
    ("terca_le_o_domingo", "else 1 end)", "else 2 end)"),
    ("leitura_em_utc", "+ time '07:50') at time zone 'America/Sao_Paulo'", "+ time '07:50') at time zone 'UTC'"),
    ("leitura_sem_a_folga", "time '07:50'", "time '08:00'"),
    # o que vai no aviso
    ("avisa_a_excluida", "on r.id = x.resposta and r.excluido_em is null", "on r.id = x.resposta"),
    ("avisa_o_que_nao_vale_mais", "where (r.interesse is not distinct from 'nao') = (x.tipo = 'possivel_interesse')) y", ") y"),
    ("celula_antiga", "coalesce(p_refs->>r.id::text, r.fonte_ref)", "r.fonte_ref"),
    ("sem_celula_quando_saiu", "coalesce(p_refs->>r.id::text, r.fonte_ref)", "p_refs->>r.id::text"),
    ("aviso_com_o_id", "jsonb_build_object('tipo', x.tipo, 'ref', coalesce", "jsonb_build_object('resposta', r.id, 'tipo', x.tipo, 'ref', coalesce"),
    ("aviso_repetido", "where not p_ja @> jsonb_build_array(y.aviso)", "where true"),
    ("itens_repetidos", "from (select distinct r.id", "from (select r.id"),
    # o acesso
    *((f"acesso_{f.split('(')[0]}", f"revoke all on function banco_central.{f} from public, anon, authenticated, service_role;", "")
      for f in ("padrao_da_analise(text)", "interesse_claro(text, boolean)", "leitura_anterior_da_rotina(date)", "avisos_de_um_dia(jsonb, jsonb, jsonb)")),
    # as travas da migração
    ("sem_exigir_a_23", "if position('MOT-545' in d) = 0 then", "if false then"),
    ("aplica_duas_vezes", "if position('MOT-585' in d) > 0 then", "if false then"),
    ("trecho_que_falta_passa", "if n <> 1 then", "if n > 1 then"),
    ("trecho_repetido_passa", "if n <> 1 then", "if n < 1 then"),
]

motor.ARQ = next(iter(sorted(MIG.glob("*_repositorio_24_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_24_*.sql"))
motor.FORA = motor.fora_da_cadeia(motor.ARQ)
motor.NOME = motor.NOME.replace("copia3", "copia7")
motor.MUTANTES = MUTANTES
motor.UM = (motor.UM.replace("MIGRACAO_19=", 'MIGRACAO_23=$(ls banco_central/migracoes/*_repositorio_23_*.sql banco_central/migracoes/a_aplicar/repositorio_23_*.sql 2> /dev/null | head -1) MIGRACAO_24=')
            .replace("3_sem_conexao.sql", "7_consertos_da_copia.sql"))

if __name__ == "__main__":
    sys.exit(motor.main())
