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
    *dos_dois("texto_novo_continua_aprovado", "v_volta := @v.aprovacao_cockpit_em is not null and @v.texto is distinct from @l->>'texto';", "v_volta := false;"),
    *dos_dois("volta_sem_marca", "v_volta := @v.aprovacao_cockpit_em is not null and @v.texto", "v_volta := @v.texto"),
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
    ("marca_fica_no_texto_novo_toque", "            aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n            aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n            envio", "            envio"),
    ("marca_sempre_sai_copy", "          aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n          aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n$n$",
     "          aprovacao_cockpit_por = null, aprovacao_cockpit_em = null,\n$n$"),
    ("marca_sempre_sai_toque", "            aprovacao_cockpit_por = case when not v_volta then aprovacao_cockpit_por end,\n            aprovacao_cockpit_em = case when not v_volta then aprovacao_cockpit_em end,\n            envio",
     "            aprovacao_cockpit_por = null, aprovacao_cockpit_em = null,\n            envio"),
    # o que dispara a gravação
    ("dispara_pela_central_copy", "or vc.aprovacao is distinct from v_apr\n", "or vc.aprovacao is distinct from c->>'aprovacao'\n"),
    ("dispara_pela_central_toque", "or vt.aprovacao is distinct from v_apr or", "or vt.aprovacao is distinct from t->>'aprovacao' or"),
    ("dispara_pelo_envio_da_central", "or vt.envio is distinct from v_env\n", "or vt.envio is distinct from t->>'envio'\n"),
    ("dispara_pela_data_da_central", "is distinct from (v_env_em at time zone 'America/Sao_Paulo')::date then\n$n$", "is distinct from (t->>'enviado_em')::date then\n$n$"),
    # o envio
    ("envio_nao_protege", "v_env := case when v_env_fica then", "v_env := case when v_env_fica and vt.envio_cockpit_em is null then"),
    ("data_nao_protege", "v_env_em := case when v_env_fica or", "v_env_em := case when (v_env_fica and vt.envio_cockpit_em is null) or"),
    ("envio_volta_com_o_texto", "v_env_fica := vt.envio_cockpit_em is not null\n", "v_env_fica := (vt.envio_cockpit_em is not null and not v_volta)\n"),
    ("envio_pela_marca_da_aprovacao", "v_env_fica := vt.envio_cockpit_em is not null\n", "v_env_fica := vt.aprovacao_cockpit_em is not null\n"),
    ("aprovacao_pela_marca_do_envio", "v_apr := case when vt.aprovacao_cockpit_em is not null and not v_volta then", "v_apr := case when coalesce(vt.aprovacao_cockpit_em, vt.envio_cockpit_em) is not null and not v_volta then"),
    # o envio que a fila gravou, quando a Copies assume; e o "enviado" da Central sem a data
    ("copies_desfaz_a_fila", "or (vt.fonte = 'central_fila' and vt.envio = 'enviado' and t->>'envio' is distinct from 'enviado');", ";"),
    ("copies_desfaz_so_o_envio", "v_env := case when v_env_fica then", "v_env := case when vt.envio_cockpit_em is not null then"),
    ("copies_desfaz_so_a_data", "v_env_em := case when v_env_fica or", "v_env_em := case when vt.envio_cockpit_em is not null or"),
    ("protege_toque_da_central", "or (vt.fonte = 'central_fila' and vt.envio", "or (vt.envio"),
    ("protege_fila_sem_envio", "vt.fonte = 'central_fila' and vt.envio = 'enviado' and", "vt.fonte = 'central_fila' and"),
    ("fila_ganha_da_central", "vt.envio = 'enviado' and t->>'envio' is distinct from 'enviado');", "vt.envio = 'enviado');"),
    ("protege_so_do_planejado", "t->>'envio' is distinct from 'enviado');", "t->>'envio' = 'planejado');"),
    ("nao_protege_do_suspenso", "t->>'envio' is distinct from 'enviado');", "t->>'envio' in ('planejado', 'nao_enviado'));"),
    ("nao_protege_do_nao_enviado", "t->>'envio' is distinct from 'enviado');", "t->>'envio' in ('planejado', 'suspenso'));"),
    ("enviado_sem_data_apaga", "or (t->>'envio' = 'enviado' and t->>'enviado_em' is null) then", "then"),
    ("enviado_sem_data_so_da_fila", "or (t->>'envio' = 'enviado' and t->>'enviado_em' is null)", "or (vt.fonte = 'central_fila' and t->>'envio' = 'enviado' and t->>'enviado_em' is null)"),
    ("sem_data_fica_sempre", "or (t->>'envio' = 'enviado' and t->>'enviado_em' is null)", "or t->>'enviado_em' is null"),
    ("data_do_banco_ganha", "or (t->>'envio' = 'enviado' and t->>'enviado_em' is null)", "or t->>'envio' = 'enviado'"),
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
    ("fila_nao_ve_o_envio", "(vt.envio is distinct from 'enviado'\n               or to_char", "(false\n               or to_char"),
    ("fila_muda_a_data", "enviado_em = case when envio_cockpit_em is not null\n                                                  or to_char", "enviado_em = case when to_char"),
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
