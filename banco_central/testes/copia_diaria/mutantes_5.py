"""Mutantes da repositorio_21 (MOT-562): cada um tira ou afrouxa uma regra da marca do Cockpit (o que fica, o que volta a
aguardar, o que segue a Central, a trava da linha, as contagens, a aba de fila) e tem de morrer no ensaio
5_marca_do_cockpit.sql, com uma mensagem FALHOU. O motor é o do mutantes_3.py: um Postgres 17 descartável, a cadeia montada
uma vez sem a migração, e uma cópia dela por mutante.
Uso, da raiz do repositório: python -I banco_central/testes/copia_diaria/mutantes_5.py
Fora da lista, por serem equivalentes ou não medidos aqui: o prazo do lock_timeout, o revoke repetido (o create or replace
preserva os grants) e o texto dos comentários.
"""

import importlib.util
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
MIG = AQUI.parents[1] / "migracoes"
spec = importlib.util.spec_from_file_location("motor", AQUI / "mutantes_3.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)


def dos_dois(nome, molde, mutado):
    """O mesmo mutante na copy (vc, c) e no toque (vt, t)."""
    return [(f"{nome}_{tipo}", molde.replace("@v", v).replace("@l", linha), mutado.replace("@v", v).replace("@l", linha))
            for tipo, v, linha in (("copy", "vc", "c"), ("toque", "vt", "t"))]


# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    # a decisão do Cockpit
    *dos_dois("marca_nao_protege", "case when @v.aprovacao_cockpit_em is not null and not v_volta then @v.aprovacao\n", "case when false then @v.aprovacao\n"),
    ("texto_novo_continua_aprovado_copy", "v_volta := vc.aprovacao_cockpit_em is not null and vc.texto is distinct from c->>'texto';", "v_volta := false;"),
    ("texto_novo_continua_aprovado_toque", "and (vt.texto is distinct from t->>'texto' or coalesce(", "and (false or coalesce("),
    ("volta_sem_marca_copy", "v_volta := vc.aprovacao_cockpit_em is not null and vc.texto", "v_volta := vc.texto"),
    ("volta_sem_marca_toque", "v_volta := vt.aprovacao_cockpit_em is not null and v_env", "v_volta := v_env"),
    # a mensagem já enviada
    ("enviada_volta", "v_volta := vt.aprovacao_cockpit_em is not null and v_env is distinct from 'enviado'\n", "v_volta := vt.aprovacao_cockpit_em is not null\n"),
    ("enviada_pelo_que_estava_no_banco", "is not null and v_env is distinct from 'enviado'\n", "is not null and vt.envio is distinct from 'enviado'\n"),
    ("enviada_pela_central", "is not null and v_env is distinct from 'enviado'\n", "is not null and t->>'envio' is distinct from 'enviado'\n"),
    ("envio_desfeito_aprova_o_texto_novo", "coalesce(vt.texto_mudou_em > vt.aprovacao_cockpit_em, false)", "false"),
    ("envio_desfeito_ignora_a_decisao_nova", "coalesce(vt.texto_mudou_em > vt.aprovacao_cockpit_em, false)", "vt.texto_mudou_em is not null"),
    ("texto_que_nunca_mudou_perde_a_marca", "coalesce(vt.texto_mudou_em > vt.aprovacao_cockpit_em, false)", "vt.texto_mudou_em > vt.aprovacao_cockpit_em"),
    ("texto_mudou_na_hora_do_comeco", "then clock_timestamp() else texto_mudou_em end", "then now() else texto_mudou_em end"),
    ("texto_mudou_sempre", "texto_mudou_em = case when vt.texto is distinct from t->>'texto' then", "texto_mudou_em = case when true then"),
    ("texto_mudou_some", "then clock_timestamp() else texto_mudou_em end", "then clock_timestamp() end"),
    ("volta_dura_um_dia_copy", "v_vista := case when v_volta then c->>'aprovacao'\n", "v_vista := case when v_volta then null\n"),
    ("volta_dura_um_dia_toque", "v_vista := case when v_volta then coalesce(t->>'aprovacao', '')\n", "v_vista := case when v_volta then null\n"),
    ("vista_sem_celula_vazia", "v_vista := case when v_volta then coalesce(t->>'aprovacao', '')\n", "v_vista := case when v_volta then t->>'aprovacao'\n"),
    ("espera_para_sempre_copy", "or vc.aprovacao_vista = c->>'aprovacao' then", "or true then"),
    ("espera_para_sempre_toque", "or vt.aprovacao_vista = coalesce(t->>'aprovacao', '') then", "or true then"),
    ("vista_some_com_a_decisao_nova_copy", "when vc.aprovacao_cockpit_em is not null or vc.aprovacao_vista =", "when vc.aprovacao_cockpit_em is null and vc.aprovacao_vista ="),
    ("vista_some_com_a_decisao_nova_toque", "when vt.aprovacao_cockpit_em is not null or vt.aprovacao_vista =", "when vt.aprovacao_cockpit_em is null and vt.aprovacao_vista ="),
    ("aguardando_errado_copy", "then 'aguardando' else", "then 'pendente' else"),
    ("aguardando_errado_toque", "then 'Aguardando aprovação' else", "then 'aguardando' else"),
    ("marca_fica_no_texto_novo_copy", "          aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n          aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n$n$", "$n$"),
    ("marca_fica_no_texto_novo_toque", "            aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n            aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n            -- a hora", "            -- a hora"),
    ("marca_sempre_sai_copy", "          aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n          aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n$n$",
     "          aprovacao_cockpit_por = null, aprovacao_cockpit_em = null,\n$n$"),
    ("marca_sempre_sai_toque", "            aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n            aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n            -- a hora",
     "            aprovacao_cockpit_por = null, aprovacao_cockpit_em = null,\n            -- a hora"),
    # os das duas revisões da #190 que passavam (MOT-585): 7 e 10, com 3 iguais nas duas
    ("volta_so_do_planejado", "is not null and v_env is distinct from 'enviado'\n", "is not null and v_env = 'planejado'\n"),
    ("suspenso_nao_volta", "is not null and v_env is distinct from 'enviado'\n", "is not null and v_env not in ('enviado', 'suspenso')\n"),
    ("nao_enviado_nao_volta", "is not null and v_env is distinct from 'enviado'\n", "is not null and v_env not in ('enviado', 'nao_enviado')\n"),
    ("sem_texto_nao_volta", "and (vt.texto is distinct from t->>'texto' or coalesce(", "and (vt.texto <> t->>'texto' or coalesce("),
    ("sem_texto_nao_marca_a_mudanca", "texto_mudou_em = case when vt.texto is distinct from t->>'texto' then", "texto_mudou_em = case when vt.texto <> t->>'texto' then"),
    ("vista_nao_dispara_copy", "\n         or vc.aprovacao_vista is distinct from v_vista then", " then"),
    ("vista_nao_dispara_toque", "or vt.aprovacao_vista is distinct from v_vista ", ""),
    ("segunda_volta_guarda_a_vista_velha_copy", "v_vista := case when v_volta then c->>'aprovacao'\n", "v_vista := case when v_volta then coalesce(vc.aprovacao_vista, c->>'aprovacao')\n"),
    ("segunda_volta_guarda_a_vista_velha_toque", "v_vista := case when v_volta then coalesce(t->>'aprovacao', '')\n", "v_vista := case when v_volta then coalesce(vt.aprovacao_vista, t->>'aprovacao', '')\n"),
    ("dispara_pela_data_em_utc", "(vt.enviado_em at time zone 'America/Sao_Paulo')::date is distinct from (v_env_em at time zone 'America/Sao_Paulo')::date then\n$n$",
     "(vt.enviado_em at time zone 'UTC')::date is distinct from (v_env_em at time zone 'America/Sao_Paulo')::date then\n$n$"),
    ("texto_mudou_so_com_marca", "texto_mudou_em = case when vt.texto is", "texto_mudou_em = case when vt.aprovacao_cockpit_em is not null and vt.texto is"),
    ("texto_mudou_so_no_enviado", "texto_mudou_em = case when vt.texto is", "texto_mudou_em = case when v_env = 'enviado' and vt.texto is"),
    ("envio_planejado_nao_protege", "v_env := case when vt.envio_cockpit_em is not null or", "v_env := case when (vt.envio_cockpit_em is not null and vt.envio <> 'planejado') or"),
    ("marca_do_envio_sai_com_a_volta", "            envio = v_env, enviado_em = v_env_em,", "            envio_cockpit_por = case when not v_volta then envio_cockpit_por end, envio_cockpit_em = case when not v_volta then envio_cockpit_em end,\n            envio = v_env, enviado_em = v_env_em,"),
    # o que dispara a gravação
    ("dispara_pela_central_copy", "or vc.aprovacao is distinct from v_apr\n", "or vc.aprovacao is distinct from c->>'aprovacao'\n"),
    ("dispara_pela_central_toque", "or vt.aprovacao is distinct from v_apr or", "or vt.aprovacao is distinct from t->>'aprovacao' or"),
    ("dispara_pelo_envio_da_central", "or vt.envio is distinct from v_env\n", "or vt.envio is distinct from t->>'envio'\n"),
    ("dispara_pela_data_da_central", "is distinct from (v_env_em at time zone 'America/Sao_Paulo')::date then\n$n$", "is distinct from (t->>'enviado_em')::date then\n$n$"),
    # o envio
    ("envio_nao_protege", "v_env := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env := case when v_da_fila then"),
    ("data_nao_protege", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env_em := case when v_da_fila then"),
    ("envio_volta_com_o_texto", "v_env := case when vt.envio_cockpit_em is not null or", "v_env := case when (vt.envio_cockpit_em is not null and vt.texto is not distinct from t->>'texto') or"),
    ("envio_pela_marca_da_aprovacao", "v_env := case when vt.envio_cockpit_em is not null or", "v_env := case when vt.aprovacao_cockpit_em is not null or"),
    ("aprovacao_pela_marca_do_envio", "v_apr := case when vt.aprovacao_cockpit_em is not null and not v_volta then", "v_apr := case when coalesce(vt.aprovacao_cockpit_em, vt.envio_cockpit_em) is not null and not v_volta then"),
    # o envio que a fila gravou: fica até a Central confirmar com a data
    ("copies_desfaz_a_fila", "v_da_fila := vt.fonte = 'central_fila' and vt.envio = 'enviado' and not v_confirma;", "v_da_fila := false;"),
    ("copies_desfaz_so_o_envio", "v_env := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env := case when vt.envio_cockpit_em is not null then"),
    ("copies_desfaz_so_a_data", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env_em := case when vt.envio_cockpit_em is not null then"),
    ("protege_toque_da_central", "v_da_fila := vt.fonte = 'central_fila' and", "v_da_fila :="),
    ("protege_fila_sem_envio", "and vt.envio = 'enviado' and not v_confirma;", "and not v_confirma;"),
    ("fila_ganha_da_central", "and vt.envio = 'enviado' and not v_confirma;", "and vt.envio = 'enviado';"),
    ("protege_so_do_planejado", "and not v_confirma;", "and t->>'envio' = 'planejado';"),
    ("nao_protege_do_nao_enviado", "and not v_confirma;", "and not v_confirma and t->>'envio' <> 'nao_enviado';"),
    ("nao_protege_do_suspenso", "and not v_confirma;", "and not v_confirma and t->>'envio' <> 'suspenso';"),
    ("enviado_sem_data_apaga", "and not v_confirma;", "and t->>'envio' <> 'enviado';"),
    ("sem_data_fica_no_toque_da_central", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila or (t->>'envio' = 'enviado' and t->>'enviado_em' is null) then"),
    ("sem_data_fica_no_enviado_da_central", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila then", "v_env_em := case when vt.envio_cockpit_em is not null or v_da_fila or (vt.envio = 'enviado' and t->>'envio' = 'enviado' and t->>'enviado_em' is null) then"),
    # a origem do toque: vira a da Central quando ela confirma
    ("fonte_nao_troca", "v_fonte := case when vt.fonte = 'central_fila' and v_confirma and not v_cad_fechada then 'central' else vt.fonte end;", "v_fonte := vt.fonte;"),
    ("fonte_troca_sem_a_data", "'central_fila' and v_confirma and not v_cad_fechada", "'central_fila' and t->>'envio' = 'enviado' and not v_cad_fechada"),
    ("fonte_troca_sem_o_envio", "'central_fila' and v_confirma and not v_cad_fechada", "'central_fila' and t->>'enviado_em' is not null and not v_cad_fechada"),
    ("fonte_troca_sempre", "'central_fila' and v_confirma and not v_cad_fechada", "'central_fila' and not v_cad_fechada"),
    ("fonte_troca_so_a_enviada", "'central_fila' and v_confirma and not v_cad_fechada", "'central_fila' and vt.envio = 'enviado' and v_confirma and not v_cad_fechada"),
    ("fonte_troca_de_qualquer_origem", "v_fonte := case when vt.fonte = 'central_fila' and", "v_fonte := case when"),
    ("fonte_troca_em_cadencia_fechada", "and v_confirma and not v_cad_fechada then", "and v_confirma then"),
    ("fonte_nao_dispara", "or vt.fonte is distinct from v_fonte or (vt", "or (vt"),
    ("fonte_nao_grava", "fonte = v_fonte, fonte_ref", "fonte_ref"),
    # a marca feita durante a cópia
    ("sem_trava_copy", "order by id limit 1 for update;", "order by id limit 1;"),
    ("sem_trava_toque", "and excluido_em is null for update;", "and excluido_em is null;"),
    # as contagens
    ("conta_a_que_voltou_copy", "if vc.aprovacao_cockpit_em is not null and not v_volta then\n        n :=", "if vc.aprovacao_cockpit_em is not null then\n        n :="),
    ("conta_a_que_voltou_toque", "if (vt.aprovacao_cockpit_em is not null and not v_volta) or vt.envio_cockpit_em", "if vt.aprovacao_cockpit_em is not null or vt.envio_cockpit_em"),
    ("nao_conta_o_envio", "and not v_volta) or vt.envio_cockpit_em is not null then", "and not v_volta) then"),
    ("nao_conta_a_aprovacao", "if (vt.aprovacao_cockpit_em is not null and not v_volta) or vt.envio_cockpit_em is not null then", "if vt.envio_cockpit_em is not null then"),
    ("diferente_sem_aprovacao_copy", "if v_apr is distinct from c->>'aprovacao' then", "if false then"),
    ("diferente_sem_aprovacao_toque", "if v_apr is distinct from t->>'aprovacao' or v_env", "if v_env"),
    ("nega_conta_o_cockpit", "if v_da_fila and vt.envio_cockpit_em is null and", "if v_da_fila and"),
    ("nega_conta_a_da_central", "if v_da_fila and vt.envio_cockpit_em is null and", "if vt.envio_cockpit_em is null and"),
    ("nega_conta_tudo", "and t->>'envio' in ('nao_enviado', 'suspenso') then", "then"),
    ("nega_sem_suspenso", "in ('nao_enviado', 'suspenso') then", "in ('nao_enviado') then"),
    ("nega_sem_nao_enviado", "in ('nao_enviado', 'suspenso') then", "in ('suspenso') then"),
    ("voltaram_sempre_copy", "      if v_volta then\n        n := jsonb_set(n, '{copies_voltaram", "      if v_vista is not null then\n        n := jsonb_set(n, '{copies_voltaram"),
    ("voltaram_sempre_toque", "        if v_volta then\n          n := jsonb_set(n, '{toques_voltaram", "        if v_vista is not null then\n          n := jsonb_set(n, '{toques_voltaram"),
    # as colunas
    ("meia_marca_copy", "copies_aprovacao_cockpit_check check ((aprovacao_cockpit_por is null) = (aprovacao_cockpit_em is null))", "copies_aprovacao_cockpit_check check (true)"),
    ("meia_marca_toque", "toques_aprovacao_cockpit_check check ((aprovacao_cockpit_por is null) = (aprovacao_cockpit_em is null))", "toques_aprovacao_cockpit_check check (true)"),
    ("meia_marca_envio", "check ((envio_cockpit_por is null) = (envio_cockpit_em is null))", "check (true)"),
    # a aba de fila
    ("fila_regrava_sempre", "elsif (vt.envio_cockpit_em is null and (vt.envio is distinct", "elsif (true and (vt.envio is distinct"),
    ("fila_muda_o_envio", "envio = case when envio_cockpit_em is null then 'enviado' else envio end", "envio = 'enviado'"),
    ("fila_nao_devolve_o_envio", "envio = case when envio_cockpit_em is null then 'enviado' else envio end", "envio = envio"),
    ("fila_nao_ve_o_envio", "(vt.envio is distinct from 'enviado'\n               or ((vt.fonte", "(false\n               or ((vt.fonte"),
    ("fila_muda_a_data", "enviado_em = case when envio_cockpit_em is not null\n                                                  or (envio", "enviado_em = case when (envio"),
    ("fila_corrige_outra_origem", "or ((vt.fonte = c_origem or vt.enviado_em is null)\n                   and to_char", "or ((true)\n                   and to_char"),
    ("fila_nao_corrige_a_propria", "or ((vt.fonte = c_origem or vt.enviado_em is null)", "or ((vt.enviado_em is null)"),
    ("fila_nao_da_a_data_que_falta", "or ((vt.fonte = c_origem or vt.enviado_em is null)", "or ((vt.fonte = c_origem)"),
    ("fila_troca_a_data_de_outra_origem", "or (envio = 'enviado' and fonte is distinct from c_origem and enviado_em is not null)", "or false"),
    ("fila_guarda_a_data_do_que_nao_saiu", "or (envio = 'enviado' and fonte", "or (fonte"),
    ("fila_guarda_a_data_da_propria", "and fonte is distinct from c_origem and enviado_em is not null)", "and enviado_em is not null)"),
    ("fila_assume_outra_origem", "update toques set envio = case when envio_cockpit_em is null", "update toques set fonte = c_origem, envio = case when envio_cockpit_em is null"),
    ("fila_guarda_a_data_vazia", "and fonte is distinct from c_origem and enviado_em is not null)", "and fonte is distinct from c_origem)"),
    # as travas da migração
    ("sem_exigir_a_20", "if to_regprocedure('banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)') is null then", "if false then"),
    ("aplica_duas_vezes", "column_name = 'aprovacao_cockpit_em') then", "column_name = 'nenhuma') then"),
    ("trecho_que_falta_passa", "if n <> 1 then", "if n > 1 then"),
]

motor.ARQ = next(iter(sorted(MIG.glob("*_repositorio_21_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_21_*.sql"))
motor.FORA = motor.fora_da_cadeia(motor.ARQ)
motor.NOME = motor.NOME.replace("copia3", "copia5")
motor.MUTANTES = MUTANTES
motor.UM = motor.UM.replace("MIGRACAO_19=", "MIGRACAO_21=").replace("3_sem_conexao.sql", "5_marca_do_cockpit.sql")

if __name__ == "__main__":
    sys.exit(motor.main())
