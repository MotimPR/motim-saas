"""Mutantes da repositorio_23 (MOT-545): cada um tira ou afrouxa uma regra (com que análise o "não quero" sai, cada palavra
que avisa, quem já está bloqueado, o prazo, o tipo ajustado à mão, o que vai no aviso, as travas) e tem de morrer no ensaio
6_nao_quero_e_aviso.sql, com uma mensagem FALHOU. O motor é o do mutantes_3.py: um Postgres 17 descartável, a cadeia montada
uma vez sem a migração, e uma cópia dela por mutante.
Uso, da raiz do repositório: python -I banco_central/testes/copia_diaria/mutantes_6.py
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

COMECO = r"'^\s*(interesse|interessad[oa]|reuni"
SAI = "when vr.interesse = 'nao' and v_int is distinct from 'interessado' then vr.interesse"
A_MAO = "when vr.tipo = 'registro_time' and texto_sem_conexao(vr.resumo) and not$n$"
RECUSA = r"'\m(recusou|declinou|sem\s+interesse|n[aã]o\s+(tem|h[aá])\s+interesse|falta\s+de\s+interesse|n[aã]o\s+quer)'"
NEGA = r"(?<!\m(sem|falta\s+de|n[aã]o(\s+(tem|h[aá]))?)\s+)"
INTERESSE = NEGA + r"\m(interesse\M|interessad[oa]|reuni[aã]o\s+(confirmada|agendada|marcada)|aceitou)'"
RECUSA_LIDA = "if v_int is distinct from 'nao'\n"
INTERESSE_LIDO = "if coalesce(v_int, '') not in ('nao', 'interessado')\n"
LIGACAO = "join respostas r on r.toque_id = (x.fala->>'toque')::bigint and r.fonte = 'central' and r.excluido_em is null\n"
DATA = "(coalesce(r.atualizado_em, r.criado_em) at time zone 'America/Sao_Paulo')::date > v_hoje - p_prazo_aviso"
SO_ELE = "case when x.fala->>'tipo' = 'possivel_interesse' and r.interesse = 'nao' then true "
JA_LIDO = "when x.fala->>'tipo' = 'possivel_interesse' and r.interesse is not null then false"
PELA_PESSOA = "not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = ix.pessoa_id)"
PELA_CHAVE = "where iy.chave_contato = ix.chave_contato and ry.excluido_em is null and ry.interesse = 'nao')"


def sem(nome, inteiro, *pedacos):
    """Um mutante por palavra: a expressão sem aquele pedaço."""
    return [(f"{nome}_{k}", inteiro, inteiro.replace(p, "", 1)) for k, p in enumerate(pedacos, 1)]


# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    # o "não quero"
    ("sai_com_indicou", SAI, SAI.replace("is distinct from 'interessado'", "is null")),
    ("so_guarda_a_recusa_que_a_analise_dizia", SAI, SAI.replace("vr.interesse = 'nao'", r"vr.interesse = 'nao' and vr.analise ~* '^\s*(recus|declin|sem\s+interesse|n[aã]o)'")),
    ("sai_com_analise_apagada", SAI, SAI.replace("is distinct from", "<>")),
    ("nunca_sai", SAI, SAI.replace(" and v_int is distinct from 'interessado'", "")),
    ("sai_so_com_indicou", SAI, SAI.replace("'interessado'", "'indicou'")),
    ("todo_interesse_congela", SAI, SAI.replace("vr.interesse = 'nao'", "vr.interesse is not null")),
    ("interessado_nao_conta", COMECO, r"'^\s*(interesse|reuni"),
    ("interessada_nao_conta", COMECO, COMECO.replace("[oa]", "o")),
    ("interessado_no_meio_conta", COMECO, COMECO.replace("^", "")),
    # o tipo ajustado à mão
    ("a_mao_se_perde", A_MAO, A_MAO.replace("vr.tipo = 'registro_time' and ", "")),
    ("anotacao_nunca_vira_resposta", A_MAO, A_MAO.replace("vr.tipo = 'registro_time'", "false")),
    # as palavras que avisam recusa
    *sem("recusa_sem_a_palavra", RECUSA, "recusou|", "declinou|", r"sem\s+interesse|", r"n[aã]o\s+(tem|h[aá])\s+interesse|", "tem|", "|h[aá]",
         r"falta\s+de\s+interesse|", r"|n[aã]o\s+quer"),
    ("recusa_com_encerrar", RECUSA, RECUSA.replace("recusou|", "recusou|encerr|")),
    ("recusa_com_suspender", RECUSA, RECUSA.replace("recusou|", "recusou|suspen|")),
    ("recusa_com_agencia", RECUSA, RECUSA.replace("recusou|", "recusou|ag[eê]ncia|")),
    ("recusa_com_agora_nao", RECUSA, RECUSA.replace("recusou|", r"recusou|agora\s+n[aã]o|")),
    ("recusa_um_espaco_so", RECUSA, RECUSA.replace(r"sem\s+interesse", "sem interesse")),
    ("recusa_diferencia_caixa", "~* " + RECUSA, "~ " + RECUSA),
    ("recusa_so_sem_acento", RECUSA, RECUSA.replace(r"|n[aã]o\s+quer", r"|nao\s+quer")),
    ("recusa_ja_lida_avisa", RECUSA_LIDA, "if true\n"),
    ("recusa_so_sem_interesse_lido", RECUSA_LIDA, "if v_int is null\n"),
    # as palavras que avisam interesse
    *sem("interesse_sem_a_palavra", INTERESSE, r"interesse\M|", "interessad[oa]|", r"reuni[aã]o\s+(confirmada|agendada|marcada)|", "|aceitou"),
    ("interesse_sem_marcada", INTERESSE, INTERESSE.replace("|marcada", "")),
    ("interesse_negado_avisa", INTERESSE, INTERESSE.replace(NEGA, "")),
    *sem("interesse_negado_por", INTERESSE, "sem|", r"falta\s+de|", r"|n[aã]o(\s+(tem|h[aá]))?", r"(\s+(tem|h[aá]))?"),
    ("interesse_no_plural", INTERESSE, INTERESSE.replace(r"interesse\M", "interesse")),
    ("interesse_dentro_da_palavra", INTERESSE, INTERESSE.replace(r"\m(interesse", "(interesse")),
    ("interesse_diferencia_caixa", "~* '(?<!", "~ '(?<!"),
    ("interesse_com_recusa_no_comeco", INTERESSE_LIDO, INTERESSE_LIDO.replace("'nao', ", "")),
    ("interesse_ja_lido_avisa", INTERESSE_LIDO, INTERESSE_LIDO.replace(", 'interessado'", "")),
    ("interesse_so_sem_nada_lido", INTERESSE_LIDO, "if v_int is null\n"),
    # quem recebe o aviso
    ("so_ele_desbloqueia_nao_avisa", SO_ELE, SO_ELE.replace("then true", "then false")),
    ("nao_quero_avisa_recusa", SO_ELE, "case when r.interesse = 'nao' then true "),
    ("interesse_ja_registrado_avisa", JA_LIDO, "when false then false"),
    ("recusa_com_interesse_registrado_cala", JA_LIDO, "when r.interesse is not null then false"),
    ("bloqueio_da_pessoa_ignorado", PELA_PESSOA, "true"),
    ("bloqueio_pela_chave_ignorado", PELA_CHAVE, PELA_CHAVE.replace("where ", "where false and ")),
    ("bloqueio_so_na_mesma_inscricao", PELA_CHAVE, PELA_CHAVE.replace("iy.chave_contato = ix.chave_contato", "iy.id = ix.id")),
    ("bloqueio_por_recusa_excluida", PELA_CHAVE, PELA_CHAVE.replace("ry.excluido_em is null and ", "")),
    ("bloqueio_por_qualquer_resposta", PELA_CHAVE, PELA_CHAVE.replace(" and ry.interesse = 'nao'", "")),
    ("automatica_avisa", "where r.tipo = 'humana'\n", "where true\n"),
    ("falha_avisa", "where r.tipo = 'humana'\n", "where r.tipo <> 'automatica'\n"),
    ("outra_fonte_avisa", LIGACAO, LIGACAO.replace("r.fonte = 'central' and ", "")),
    ("resposta_excluida_avisa", LIGACAO, LIGACAO.replace(" and r.excluido_em is null", "")),
    # o prazo
    ("sem_prazo", DATA, "true"),
    ("so_no_dia", DATA, DATA.replace("> v_hoje - p_prazo_aviso", "= v_hoje")),
    ("um_dia_a_mais", DATA, DATA.replace("> v_hoje", ">= v_hoje")),
    ("prazo_fixo", DATA, DATA.replace("p_prazo_aviso", "7")),
    ("prazo_em_utc", DATA, DATA.replace("America/Sao_Paulo", "UTC")),
    ("so_a_entrada", DATA, DATA.replace("coalesce(r.atualizado_em, r.criado_em)", "r.criado_em")),
    ("so_a_mudanca", DATA, DATA.replace("coalesce(r.atualizado_em, r.criado_em)", "r.atualizado_em")),
    # o que vai no aviso
    ("aviso_com_o_toque", "jsonb_agg(x.fala - 'toque' order by x.n)", "jsonb_agg(x.fala order by x.n)"),
    ("aviso_com_a_celula_antiga", "jsonb_agg(x.fala - 'toque' order by x.n)", "jsonb_agg(jsonb_build_object('tipo', x.fala->>'tipo', 'ref', r.fonte_ref) order by x.n)"),
    ("tipo_trocado_recusa", "jsonb_build_object('tipo', 'possivel_recusa', ", "jsonb_build_object('tipo', 'possivel_interesse', "),
    ("apaga_os_outros_avisos", "avisos := avisos || coalesce((\n", "avisos := coalesce((\n"),
    # as travas da migração
    ("sem_exigir_a_21", "if position('MOT-562' in d) = 0 then", "if false then"),
    ("aplica_duas_vezes", "if position('MOT-545' in d) > 0 then", "if false then"),
    ("trecho_que_falta_passa", "if n <> 1 then", "if n > 1 then"),
]

motor.ARQ = next(iter(sorted(MIG.glob("*_repositorio_23_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_23_*.sql"))
motor.FORA = motor.fora_da_cadeia(motor.ARQ)
motor.NOME = motor.NOME.replace("copia3", "copia6")
motor.MUTANTES = MUTANTES
motor.UM = motor.UM.replace("MIGRACAO_19=", "MIGRACAO_23=").replace("3_sem_conexao.sql", "6_nao_quero_e_aviso.sql")

if __name__ == "__main__":
    sys.exit(motor.main())
