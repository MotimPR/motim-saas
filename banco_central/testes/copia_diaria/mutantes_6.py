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

COMECO = r"'^\s*(interesse\M(?!\s+(nenhum|algum|zero|baixo|pouco)\M)|interessad[oa]s?\M|reuni[aã]o (confirmada|agendada|marcada)|aceitou\M(?!\s+((a\s+)?conex|o\s+convite\s+(de\s+conex|(no|do)\s+linkedin))))'"
CLARO = "(t#>>'{resposta,analise}' ~* c_claro) is not true"
SOLTA = "(t#>>'{resposta,analise}' ~* c_claro and t#>>'{resposta,analise}' !~* c_recusa and t#>>'{resposta,analise}' !~* c_duvida) is not true"
JA_CLARO = "\n" + " " * 63 + "or vr.analise ~* c_claro and vr.analise !~* c_recusa and vr.analise !~* c_duvida"
SAI = f"when vr.interesse = 'nao' and ({SOLTA}{JA_CLARO}) then vr.interesse"
A_MAO = "when vr.tipo = 'registro_time' and texto_sem_conexao(vr.resumo) and not$n$"
DUVIDA = (r"'^[^.,;/\n]{0,40}\m((n[aã]o|nunca|nem|sem|nenhuma?|zero)\M|m[ií]nimo|baix|pouc|pequen|frac|limitad|inexist|perdid|outra\s+ag[eê]ncia)"
          r"|\m(desist|cancel|desmarc|bloque|parar\M|descadastr|remov(er|id)|sa(ir|[ií]da)\s+d[aeo]\s+(lista|base|cad[eê]ncia)|sumiu\M|engano\M|(mas|agora|por[eé]m)\s+(n[aã]o|sem)\M|depois\M.*\mn[aã]o\M|n[aã]o\s+(compare|aparec)|sem\s+(respo|retorno))"
          r"|^\s*aceitou\M(?!\s+((a|uma)\s+)?(convers|fal|marc|bat|reuni|call|particip)).*\m(conex|conect|linkedin|rede\M|pedido|solicita|convite\M(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo)))'")
NEGA = (r"'(nenhum|zero|falta(\s+de)?|perd(eu|eram)(\s+o)?|deix(ou|aram)\s+de\s+ter|sem(\s+(qualquer|o\s+menor|muito|mais|real|demonstrar|mostrar))?"
        r"|(n[aã]o|ñ|n|nunca|nem)([^\S\n]+(?!(mas|por[eé]m|e|se\s+(h[aá]|tem|existe))\M)[^\s,.;:/()?!–—-]+){0,4})[^\S\n]+'")
RECUSA = (r"'\m(recus|declin|rejeit|dispens(ou|aram)|negou|negativ|desinteress|' || c_nega || 'interess(e\M|ad[oa])|interesse\s+(nenhum|zero)\M|"
          r"n[aã]o\s+(quer|quis|desej|gostari|se\s+interess|v(ai|[aã]o)\s+seguir|aceit(ou|aram)\M(?!\s+(a\s+)?conex))|"
          r"pedi(u|ram)\s+(para|pra)\s+(sair|parar|remover|n[aã]o\s+(ser|enviar|receber))|(?<!agora\s+)n[aã]o,?\s+(muito\s+)?obrigad)'")
VERBOS = "(convers|fal|marc|bat|reuni|call|particip)"   # aceitou conversar, falar... não é só a conexão
PARA = "(reuni|convers|call|caf|papo)"
SO_LEITOR = "v_int = 'interessado' and vr.interesse = 'nao' "
INTERESSE = r"('(?<!\m' || c_nega || ')\m(interesse\M(?!\s+(nenhum|zero)\M)|interessad[oa]|reuni[aã]o\s+(confirmada|agendada|marcada)|aceitou)')"
RECUSA_LIDA = "if v_int is distinct from 'nao'\n"
INTERESSE_LIDO = "if v_int is distinct from 'nao' and (v_int"
SEM_CLARO = f"or {CLARO}\n                     and t#>>"
LIGACAO = "join respostas r on r.toque_id = (x.fala->>'toque')::bigint and r.fonte = 'central' and r.excluido_em is null\n"
DATA = "(coalesce(r.atualizado_em, r.criado_em) at time zone 'America/Sao_Paulo')::date > v_hoje - p_prazo_aviso"
SO_ELE = "case when x.fala->>'tipo' = 'possivel_interesse' and r.interesse = 'nao'\n"
PRECISA_LER = "then (r.analise ~* c_claro) is not true or r.atualizado_por = current_setting('app.usuario', true)"
JA_LIDO = "when x.fala->>'tipo' = 'possivel_interesse' and r.interesse is not null then false"
PELA_PESSOA = "not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = ix.pessoa_id)"
PELA_CHAVE = "where ix.pessoa_id is null and iy.chave_contato = ix.chave_contato and ry.excluido_em is null and ry.interesse = 'nao')"


def sem(nome, inteiro, *pedacos):
    """Um mutante por palavra: a expressão sem aquele pedaço."""
    return [(f"{nome}_{k}", inteiro, inteiro.replace(p, "", 1)) for k, p in enumerate(pedacos, 1)]


# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    # o "não quero"
    ("sai_com_indicou", SAI, SAI.replace(SOLTA, "v_int is null")),
    ("sai_com_o_que_so_o_leitor_diz", SAI, SAI.replace(SOLTA, "v_int is distinct from 'interessado'")),
    ("so_guarda_a_recusa_que_a_analise_dizia", SAI, SAI.replace("vr.interesse = 'nao'", r"vr.interesse = 'nao' and vr.analise ~* '^\s*(recus|declin|sem\s+interesse|n[aã]o)'")),
    ("sai_com_analise_apagada", SAI, SAI.replace("is not true", "= false")),
    ("nunca_sai", SAI, SAI.replace(f" and ({SOLTA}{JA_CLARO})", "")),
    ("sai_so_com_indicou", SAI, SAI.replace(SOLTA, "v_int is distinct from 'indicou'")),
    ("interesse_que_fala_em_recusa_solta", SAI, SAI.replace(" and t#>>'{resposta,analise}' !~* c_recusa", "")),
    ("interesse_em_duvida_solta", SAI, SAI.replace(" and t#>>'{resposta,analise}' !~* c_duvida", "")),
    ("duvida_diferencia_caixa", SAI, SAI.replace("t#>>'{resposta,analise}' !~* c_duvida", "t#>>'{resposta,analise}' !~ c_duvida")),
    ("duvida_que_a_central_disse_vira_marca_a_mao", SAI, SAI.replace(" and vr.analise !~* c_duvida", "")),
    ("recusa_que_a_central_disse_vira_marca_a_mao", SAI, SAI.replace(" and vr.analise !~* c_recusa", "")),
    ("marca_a_mao_sai_com_a_analise", SAI, SAI.replace(JA_CLARO, "")),
    ("todo_interesse_congela", SAI, SAI.replace("vr.interesse = 'nao'", "vr.interesse is not null")),
    ("interessado_nao_conta", COMECO, COMECO.replace(r"interessad[oa]s?\M|", "")),
    ("interessada_nao_conta", COMECO, COMECO.replace("[oa]s?", "os?")),
    ("interessado_no_meio_conta", COMECO, COMECO.replace("^", "")),
    *[(f"reuniao_{n}", COMECO, COMECO.replace(de, para)) for n, de, para in (
        ("confirmada_nao_conta", "confirmada|", ""), ("agendada_nao_conta", "agendada|", ""), ("marcada_nao_conta", "|marcada", ""), ("so_com_acento", "reuni[aã]o", "reunião"), ("so_sem_acento", "reuni[aã]o", "reuniao"))],
    ("aceitou_o_convite_do_linkedin_e_claro", COMECO, COMECO.replace("(no|do)", "no")),
    ("interessados_nao_conta", COMECO, COMECO.replace("s?", "")),
    *[(f"interesse_{p}_e_claro", COMECO, COMECO.replace(p + "|", "").replace("|" + p, "")) for p in ("nenhum", "algum", "zero", "baixo", "pouco")],
    *[(f"aceitou_{n}_e_claro", COMECO, COMECO.replace(de, para)) for n, de, para in (
        ("a_conexao", r"(a\s+)?conex|", ""), ("conexao_sem_artigo", r"(a\s+)?conex|", r"a\s+conex|"), ("o_convite_de_conexao", r"de\s+conex|", ""), ("o_convite_no_linkedin", r"|(no|do)\s+linkedin", ""),
        ("nenhum_convite", r"\s+(de\s+conex|(no|do)\s+linkedin)", ""))],
    # o tipo ajustado à mão
    ("anotacao_a_mao_vira_resposta", A_MAO, A_MAO.replace("texto_sem_conexao(vr.resumo) and ", "")),
    ("a_mao_se_perde", A_MAO, A_MAO.replace("vr.tipo = 'registro_time' and ", "")),
    ("anotacao_nunca_vira_resposta", A_MAO, A_MAO.replace("vr.tipo = 'registro_time'", "false")),
    # o que põe o interesse em dúvida
    *sem("duvida_sem", DUVIDA, "^", "nem|", "sem|", "nenhuma?|", "|zero", r"m[ií]nimo|", "baix|", "pouc|", "pequen|", "frac|", "limitad|", "inexist|", "perdid|", r"|outra\s+ag[eê]ncia",
         "desist|", "cancel|", "desmarc|", "bloque|", r"parar\M|", "descadastr|", r"remov(er|id)|", "er|", "|id", "ir|", "|[ií]da", "lista|", "base|", r"|cad[eê]ncia", r"\s+(lista|base|cad[eê]ncia)",
         r"sumiu\M|", r"engano\M|", "mas|", "agora|", r"|por[eé]m", r"depois\M.*\mn[aã]o\M|", r".*\mn[aã]o\M", "compare|", "|aparec", "respo|", "|retorno",
         "conex|", "conect|", "linkedin|", r"rede\M|", "pedido|", "solicita|", r"((a|uma)\s+)?", "|uma",
         r"|convite\M(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo))", r"(?!\s+(para|pra|d[aeo])\s+((a|uma|o|um)\s+)?(reuni|convers|call|caf|papo))", "para|", "|pra", "|d[aeo]"),
    *[(f"duvida_{n}", DUVIDA, DUVIDA.replace(de, para, 1)) for n, de, para in (
        ("sem_nao", "((n[aã]o|", "(("), ("so_nao_sem_acento", "((n[aã]o|", "((nao|"), ("so_nao_com_acento", "((n[aã]o|", "((não|"), ("sem_nunca", "|nunca|nem", "|nem"), ("sem_nenhuma", "nenhuma?", "nenhum"), ("com_semana", r"|zero)\M", "|zero)"),
        ("mas_nao", r"\s+(n[aã]o|sem)\M", r"\s+(sem)\M"), ("mas_sem", r"\s+(n[aã]o|sem)\M", r"\s+(n[aã]o)\M"), ("aceitou_no_meio", r"^\s*aceitou", "aceitou"),
        ("longe_do_comeco", "{0,40}", "*"), ("so_no_comeco", "{0,40}", "{0,19}"),
        *[(f"passa_por_{k}", r"[^.,;/\n]", f"[^{resto}]") for k, resto in (("ponto", r",;/\n"), ("virgula", r".;/\n"), ("ponto_e_virgula", r".,/\n"), ("barra", r".,;\n"), ("linha", ".,;/"))],
        *[(f"aceitou_{v}", VERBOS, VERBOS.replace(v + "|", "").replace("|" + v, "")) for v in VERBOS.strip("()").split("|")],
        *[(f"convite_para_{v}", PARA, PARA.replace(v + "|", "").replace("|" + v, "")) for v in PARA.strip("()").split("|")],
        *[(f"convite_artigo_{v}", "(a|uma|o|um)", "(" + "|".join(a for a in ("a", "uma", "o", "um") if a != v) + ")") for v in ("a", "uma", "o", "um")])],
    # o que nega o interesse
    *sem("nega_sem", NEGA, "nenhum|", "zero|", r"falta(\s+de)?|", r"(\s+de)?", r"perd(eu|eram)(\s+o)?|", "|eram", r"(\s+o)?", r"deix(ou|aram)\s+de\s+ter|", "|aram", r"sem(\s+(qualquer|o\s+menor|muito|mais|real|demonstrar|mostrar))?|",
         "qualquer|", r"o\s+menor|", "muito|", "mais|", "real|", "demonstrar|", "|mostrar", "|ñ", "nunca|", "|nem", "mas|", r"por[eé]m|", r"|se\s+(h[aá]|tem|existe)", "h[aá]|", "|tem", "|existe", "/", "()", "–—-"),
    *[(f"nega_{n}", NEGA, NEGA.replace(de, para, 1)) for n, de, para in (
        ("sem_n", "|n|", "|"), ("passa_por_e", "|e|", "|"), ("passa_por_virgula", ",.;:", ".;:"), ("passa_por_ponto", ",.;:", ",;:"), ("passa_por_ponto_e_virgula", ",.;:", ",.:"), ("passa_por_dois_pontos", ",.;:", ",.;"), ("passa_por_pergunta_e_exclamacao", "()?!–", "()–"), ("passa_de_linha", r"([^\S\n]+(?!", r"(\s+(?!"), ("na_outra_linha", r")[^\S\n]+'", r")\s+'"),
        ("so_espaco_comum", r")[^\S\n]+'", ") +'"), ("um_espaco_so", r")[^\S\n]+'", ") '"), ("com_tres_palavras", "{0,4}", "{0,3}"), ("com_cinco_palavras", "{0,4}", "{0,5}"))],
    # as palavras que avisam recusa
    *sem("recusa_sem_a_palavra", RECUSA, "recus|", "declin|", "rejeit|", "dispens(ou|aram)|", "|aram", "negou|", "negativ|", "desinteress|", r"' || c_nega || 'interess(e\M|ad[oa])|",
         r"|ad[oa]", r"interesse\s+(nenhum|zero)\M|", "quer|", "quis|", "desej|", "gostari|", r"se\s+interess|", r"v(ai|[aã]o)\s+seguir|", "|[aã]o",
         r"|aceit(ou|aram)\M(?!\s+(a\s+)?conex)", r"(?!\s+(a\s+)?conex)", r"(a\s+)?", "|ram", "|pra", "sair|", "parar|", "remover|", "ser|", "enviar|", "|receber",
         r"|n[aã]o\s+(ser|enviar|receber)", r"(?<!agora\s+)", ",?", r"(muito\s+)?", r"|(?<!agora\s+)n[aã]o,?\s+(muito\s+)?obrigad"),
    ("recusa_nao_aceitaram_nao_conta", RECUSA, RECUSA.replace("aceit(ou|aram)", "aceit(ou)")),
    ("recusa_nao_aceitou_a_conexao_com_artigo", RECUSA, RECUSA.replace(r"(a\s+)?conex", r"a\s+conex")),
    ("recusa_com_pediu_para_qualquer_coisa", RECUSA, RECUSA.replace("(sair|", "(retornar|sair|")),
    ("recusa_com_nao_atendeu", RECUSA, RECUSA.replace("(quer|", "(atend|quer|")),
    ("interesse_nenhum_nao_avisa_recusa", RECUSA, RECUSA.replace(r"interesse\s+(nenhum|zero)", r"interesse\s+(zero)")),
    ("interesse_zero_nao_avisa_recusa", RECUSA, RECUSA.replace(r"interesse\s+(nenhum|zero)", r"interesse\s+(nenhum)")),
    ("recusa_com_encerrar", RECUSA, RECUSA.replace("recus|", "recus|encerr|")),
    ("recusa_com_suspender", RECUSA, RECUSA.replace("recus|", "recus|suspen|")),
    ("recusa_com_agencia", RECUSA, RECUSA.replace("recus|", "recus|ag[eê]ncia|")),
    ("recusa_com_agora_nao", RECUSA, RECUSA.replace("recus|", r"recus|agora\s+n[aã]o|")),
    ("recusa_diferencia_caixa", "~* c_recusa then", "~ c_recusa then"),
    ("recusa_so_sem_acento", RECUSA, RECUSA.replace(r"|n[aã]o\s+(quer", r"|nao\s+(quer")),
    ("recusa_ja_lida_avisa", RECUSA_LIDA, "if true\n"),
    ("recusa_so_sem_interesse_lido", RECUSA_LIDA, "if v_int is null\n"),
    # as palavras que avisam interesse
    *sem("interesse_sem_a_palavra", INTERESSE, r"interesse\M(?!\s+(nenhum|zero)\M)|", "interessad[oa]|", r"reuni[aã]o\s+(confirmada|agendada|marcada)|", "|aceitou"),
    ("interesse_sem_marcada", INTERESSE, INTERESSE.replace("|marcada", "")),
    ("interesse_sem_agendada", INTERESSE, INTERESSE.replace("|agendada", "")),
    ("interesse_sem_confirmada", INTERESSE, INTERESSE.replace("confirmada|", "")),
    ("interesse_reuniao_com_acento", INTERESSE, INTERESSE.replace("reuni[aã]o", "reunião")),
    ("interesse_reuniao_um_espaco", INTERESSE, INTERESSE.replace(r"o\s+(confirmada", "o (confirmada")),
    ("interesse_negado_avisa", INTERESSE, INTERESSE.replace(r"(?<!\m' || c_nega || ')", "")),
    ("interesse_nenhum_avisa", INTERESSE, INTERESSE.replace(r"(?!\s+(nenhum|zero)\M)", "")),
    ("so_o_leitor_nao_avisa", SO_LEITOR, "false "),
    ("so_o_leitor_avisa_quem_alguem_leu", SO_LEITOR, SO_LEITOR.replace(" and vr.interesse = 'nao'", "")),
    ("interesse_no_plural", INTERESSE, INTERESSE.replace(r"interesse\M(", "interesse(")),
    ("interesse_dentro_da_palavra", INTERESSE, INTERESSE.replace(r"\m(interesse", "(interesse")),
    ("interesse_diferencia_caixa", "~* ('(?<!", "~ ('(?<!"),
    ("interesse_com_recusa_no_comeco", INTERESSE_LIDO, INTERESSE_LIDO.replace("v_int is distinct from 'nao' and ", "")),
    ("interesse_ja_lido_avisa", SEM_CLARO, SEM_CLARO.replace(f"{CLARO}\n                     and ", "")),
    ("interesse_que_so_o_leitor_diz_cala", SEM_CLARO, SEM_CLARO.replace(CLARO, "v_int is distinct from 'interessado'")),
    ("interesse_so_sem_nada_lido", INTERESSE_LIDO, "if v_int is null and (v_int"),
    # quem recebe o aviso
    ("so_ele_desbloqueia_nao_avisa", PRECISA_LER, "then false"),
    ("nao_quero_avisa_recusa", SO_ELE, "case when r.interesse = 'nao'\n"),
    ("marca_a_mao_contradita_nao_avisa", PRECISA_LER, PRECISA_LER.split(" or ")[0]),
    ("marca_a_mao_avisa_quem_marcou", PRECISA_LER, "then true"),
    ("so_avisa_se_a_copia_mexeu_por_ultimo", PRECISA_LER, PRECISA_LER.replace("(r.analise ~* c_claro) is not true or ", "")),
    ("avisa_com_outra_rotina", PRECISA_LER, PRECISA_LER.replace("= current_setting('app.usuario', true)", "like 'cópia diária%'")),
    ("avisa_com_qualquer_copia", PRECISA_LER, PRECISA_LER.replace("= current_setting('app.usuario', true)", "is not null")),
    ("interesse_ja_registrado_avisa", JA_LIDO, "when false then false"),
    ("recusa_com_interesse_registrado_cala", JA_LIDO, "when r.interesse is not null then false"),
    ("bloqueio_da_pessoa_ignorado", PELA_PESSOA, "true"),
    ("bloqueio_pela_chave_ignorado", PELA_CHAVE, PELA_CHAVE.replace("where ", "where false and ")),
    ("bloqueio_pela_chave_com_pessoa_ligada", PELA_CHAVE, PELA_CHAVE.replace("ix.pessoa_id is null and ", "")),
    ("bloqueio_so_pela_central", PELA_CHAVE, PELA_CHAVE.replace("ry.excluido_em is null", "ry.fonte = 'central' and ry.excluido_em is null")),
    ("bloqueio_ignora_inscricao_excluida", PELA_CHAVE, PELA_CHAVE.replace("ry.excluido_em is null", "iy.excluido_em is null and ry.excluido_em is null")),
    ("bloqueio_so_na_mesma_inscricao", PELA_CHAVE, PELA_CHAVE.replace("iy.chave_contato = ix.chave_contato", "iy.id = ix.id")),
    ("bloqueio_por_recusa_excluida", PELA_CHAVE, PELA_CHAVE.replace("ry.excluido_em is null and ", "")),
    ("bloqueio_por_qualquer_resposta", PELA_CHAVE, PELA_CHAVE.replace(" and ry.interesse = 'nao'", "")),
    ("neutro_a_mao_avisa", "       and r.interesse is distinct from 'neutro' ", ""),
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
    ("trecho_repetido_passa", "if n <> 1 then", "if n < 1 then"),
]

motor.ARQ = next(iter(sorted(MIG.glob("*_repositorio_23_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_23_*.sql"))
motor.FORA = motor.fora_da_cadeia(motor.ARQ)
motor.NOME = motor.NOME.replace("copia3", "copia6")
motor.MUTANTES = MUTANTES
motor.UM = motor.UM.replace("MIGRACAO_19=", "MIGRACAO_23=").replace("3_sem_conexao.sql", "6_nao_quero_e_aviso.sql")

if __name__ == "__main__":
    sys.exit(motor.main())
