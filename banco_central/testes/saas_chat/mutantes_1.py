"""Mutantes da saas_chat_1 (MOT-539): cada troca estraga uma proteção, e o ensaio tem de acusar no caso dito.

Uso, da raiz do repositório: python -I banco_central/testes/saas_chat/mutantes_1.py [palavra para filtrar]
Reparte os mutantes por 4 containers descartáveis (os papéis do Postgres são do servidor inteiro, então dois mutantes não
dividem um). Cada troca tem de achar o trecho exatamente uma vez; um mutante que não aplica, que aborta o ensaio ou que
morre só em outro caso conta como erro do teste. No fim, o arquivo original roda de novo e tem de passar em tudo.
"""

import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_1 as e  # noqa: E402

PARTES = 4

# (nome, caso que tem de falhar, [(de, para), ...])
M = [
    ("anon com select", "a1", [("grant select on table saas.%I to authenticated'", "grant select on table saas.%I to authenticated, anon'")]),
    ("privilégio padrão fica nas tabelas", "a1", [("revoke all on table saas.%I from public, anon, authenticated, service_role", "revoke all on table saas.%I from public")]),
    ("privilégio padrão fica nas sequências", "a1", [("revoke all on sequence saas.%I from public, anon, authenticated, service_role", "revoke all on sequence saas.%I from public")]),
    ("membro escreve direto", "a6", [("grant select on table saas.%I to authenticated'", "grant select, insert, update, delete on table saas.%I to authenticated'")]),
    ("privilégio padrão fica nas funções internas", "a2", [("revoke all on function %s from public, anon, authenticated, service_role", "revoke all on function %s from public")]),
    ("service_role abre pergunta", "a2", [("revoke all on function saas.chat_abrir_pergunta(bigint, text) from public, anon, authenticated, service_role", "revoke all on function saas.chat_abrir_pergunta(bigint, text) from public, anon, authenticated")]),
    ("anon executa a pergunta", "a2", [("chat_abrir_pergunta(bigint, text) to authenticated", "chat_abrir_pergunta(bigint, text) to authenticated, anon")]),
    ("membro usa o esquema interno", "a2", [("grant usage on schema saas_chat to chat_registro", "grant usage on schema saas_chat to chat_registro, authenticated")]),
    ("membro grava o uso", "a6", [("grant usage on schema saas_chat to chat_registro", "grant usage on schema saas_chat to chat_registro, authenticated"),
                                  ("numeric, text, text) to chat_registro;\ngrant", "numeric, text, text) to chat_registro, authenticated;\ngrant")]),
    ("regra por linha aberta", "a4", [("using ((select saas.e_membro()))", "using (true or saas.e_membro())")]),
    ("RLS desligada", "a4", [("enable row level security", "disable row level security")]),
    ("RLS sem forçar", "a7", [("force row level security", "no force row level security")]),
    ("estatística ligada", "a7", [("set statistics 0", "set statistics -1")]),
    ("papel com login", "c1", [("chat_registro nologin", "chat_registro login")]),
    ("papel herda", "c1", [("nologin noinherit", "nologin inherit")]),
    ("papel sem teto de conexão", "c1", [(" connection limit 20", "")]),
    ("papel lê o uso", "c1", [("grant usage on schema saas_chat to chat_registro;", "grant usage on schema saas_chat, saas to chat_registro; grant select on saas.chat_uso to chat_registro;")]),
    ("papel mascara", "c1", [("grant usage on schema saas_chat to chat_registro;", "grant usage on schema saas_chat to chat_registro; grant execute on all functions in schema saas_chat to chat_registro;")]),
    ("não membro pergunta", "a4", [(" or not coalesce((select saas.e_membro()), false)", "")]),
    ("pergunta de 4001", "b3", [("between 1 and 4000 then", "between 1 and 4001 then")]),
    ("pergunta em branco", "b3", [("not between 1 and 4000 then", "not between 0 and 4000 then"), ("length(texto) between 1", "length(texto) between 0")]),
    ("dia em UTC", "b1", [("(clock_timestamp() at time zone 'America/Sao_Paulo')", "(clock_timestamp() at time zone 'UTC')")]),
    ("e-mail do autor como veio", "b1", [("select lower(u.email) into", "select u.email into")]),
    ("limite padrão de US$ 3", "b1", [("not null default 2.00", "not null default 3.00")]),
    ("sem trava por pessoa", "x1", [("  perform pg_advisory_xact_lock(hashtextextended('saas.chat_abrir_pergunta:' || v_uid::text, 0));\n", "")]),
    ("a que chega no limite é recusada", "b4", [("v_gasto + v_reserva > v_limite", "v_gasto + v_reserva >= v_limite")]),
    ("a reserva da própria pergunta não conta", "b4", [("v_gasto + v_reserva > v_limite", "v_gasto > v_limite")]),
    ("a aberta não conta", "b4", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(u.custo_usd)")]),
    ("a fechada conta pela reserva", "b5", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(u.reserva_usd)")]),
    ("o real nunca passa da reserva", "b5", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(least(u.custo_usd, u.reserva_usd))")]),
    ("a aberta vence em 1 hora", "b6", [("u.usuario = v_uid and u.dia = v_dia;", "u.usuario = v_uid and u.dia = v_dia and (u.situacao <> 'aberta' or u.aberta_em > now() - interval '1 hour');")]),
    ("o limite é do time", "b4", [("where u.usuario = v_uid and u.dia = v_dia", "where u.dia = v_dia")]),
    ("o limite é de sempre", "b4", [("where u.usuario = v_uid and u.dia = v_dia", "where u.usuario = v_uid")]),
    ("sem configuração passa", "b7", [("  if not found then\n    raise exception 'chat: falta a configuração", "  if false then\n    raise exception 'chat: falta a configuração"), ("  insert into saas.chat_uso (pergunta_id, usuario, dia, reserva_usd) values (v_pergunta, v_uid, v_dia, v_reserva)", "  insert into saas.chat_uso (pergunta_id, usuario, dia, reserva_usd) values (v_pergunta, v_uid, v_dia, coalesce(v_reserva, 0))")]),
    ("continua a conversa de outra pessoa", "b2", [("where c.id = p_conversa and c.criada_por = v_uid", "where c.id = p_conversa")]),
    ("pergunta com e-mail de excluído fica", "l7", [("  v_mascara := banco_central.tem_lapide(banco_central.chaves_do_texto(v_texto));", "  v_mascara := false;")]),
    ("título com e-mail de excluído fica", "l7", [("values (v_uid, case when v_mascara then", "values (v_uid, case when false then")]),
    ("pergunta não espera a exclusão", "x2", [("  lock table saas.chat_conversas in row exclusive mode;\n  v_mascara", "  v_mascara")]),
    ("gravação não espera a exclusão", "x2", [("  lock table saas.chat_conversas in row exclusive mode;   -- a mesma ordem da exclusão\n", "")]),
    ("exclusão não espera a gravação", "x3", [("  lock table saas.chat_conversas in share row exclusive mode;\n  lock table saas.chat_mensagens in share row exclusive mode;\n", "")]),
    ("pergunta aceita repeatable read", "x4", [("  -- a soma do dia precisa enxergar o que a pergunta anterior da mesma pessoa gravou antes de soltar a trava\n  if current_setting('transaction_isolation') <> 'read committed'", "  if false")]),
    ("gravação aceita repeatable read", "x4", [("  if current_setting('transaction_isolation') <> 'read committed' then\n    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n  end if;\n  lock table saas.chat_conversas in row exclusive mode;   --", "  lock table saas.chat_conversas in row exclusive mode;   --")]),
    ("exclusão aceita repeatable read", "x4", [("  if current_setting('transaction_isolation') <> 'read committed' then\n    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n  end if;\n  -- a mesma ordem", "  -- a mesma ordem")]),
    ("uso fechado é reescrito", "c3", [("  if v_situacao <> 'aberta' then\n", "  if v_situacao <> 'aberta' and v_situacao <> p_situacao then\n")]),
    ("falha troca a resposta", "c3", [("    raise exception 'chat: pergunta % já fechada como %', p_pergunta, v_situacao using errcode = '55000';\n", "")]),
    ("ferramenta com campo a mais", "c4", [("(f - array['nome', 'duracao_ms', 'ok']) = '{}'::jsonb", "true")]),
    ("ferramenta com nome livre", "c4", [(" and f ->> 'nome' ~ '^[a-z0-9_]{1,60}$'", "")]),
    ("duração em texto", "c4", [("jsonb_typeof(f -> 'duracao_ms') = 'number'", "true")]),
    ("ok em texto", "c4", [("jsonb_typeof(f -> 'ok') = 'boolean'", "true")]),
    ("custo NaN", "c4", [("check (custo_usd >= 0 and custo_usd <= 100)", "check (custo_usd >= 0)")]),
    ("custo negativo", "c4", [("check (custo_usd >= 0 and custo_usd <= 100)", "check (custo_usd <= 100)")]),
    ("tokens negativos", "c4", [("check (coalesce(tokens_entrada, 0) >= 0 and", "check (")]),
    ("modelo livre", "c4", [("check (modelo ~ '^[a-z0-9][a-z0-9._:-]{0,99}$')", "check (modelo <> '')")]),
    ("stop_reason livre", "c4", [("check (stop_reason ~ '^[a-z_]{1,40}$')", "check (stop_reason <> '')")]),
    ("resposta sem as pessoas", "c2", [("select v_resposta, x from unnest(v_pessoas) x;", "select v_resposta, x from unnest(v_pessoas) x where false;")]),
    ("resposta de pergunta mascarada fica", "l6", [("select m.conversa_id, m.mascarada_em is not null into", "select m.conversa_id, false into")]),
    ("resposta com pessoa que sumiu fica", "l6", [("exists (select 1 from unnest(v_pessoas) x where not exists (select 1 from banco_central.pessoas p where p.id = x))", "false")]),
    ("resposta com perfil de excluído fica", "l7", [("    or banco_central.tem_lapide(banco_central.chaves_do_texto(p_texto));", "    or false;")]),
    ("não procura pela ligação", "l1", [("(exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id and mp.pessoa_id = any (p_ids))", "(false")]),
    ("não procura por e-mail nem perfil", "l1", [("or coalesce(t.n ~ r_chave, false)", "")]),
    ("não procura por telefone", "l1", [(" or coalesce(m.texto ~ r_tel, false))", ")")]),
    ("não procura pelo nome", "l1", [("coalesce(saas_chat.texto_norm(m.texto) ~ r_nome, false);", "false;")]),
    ("só o nome colado", "l1", [("'( [^ ]+){0,3} '", "' '")]),
    ("só o nome na ordem", "l1", [(" || (v_outras || '( [^ ]+){0,1} ' || v_prim)", "")]),
    ("primeiro nome e empresa ficam", "l1", [("(v_prim || ' (.* )?' || v_emp) || ", "")]),
    ("empresa e primeiro nome ficam", "l1", [("(v_prim || ' (.* )?' || v_emp) || (v_emp || ' (.* )?' || v_prim)", "(v_prim || ' (.* )?' || v_emp)")]),
    ("a resposta da pergunta mascarada fica", "l1", [("  v_ids := v_ids || array(select m.id from saas.chat_mensagens m\n                           where m.pergunta_id = any (v_ids) and m.mascarada_em is null and not m.id = any (v_ids));\n", "")]),
    ("o primeiro nome solto fica na conversa atingida", "l1", [("coalesce(saas_chat.texto_norm(m.texto) ~ r_fraca, false)", "false")]),
    ("o nome solto sai de toda conversa", "l3", [("where m.conversa_id = any (v_conv) and m.mascarada_em is null", "where m.mascarada_em is null")]),
    ("o título fica", "l3", [("     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);", "     and false;")]),
    ("o título sai se qualquer mensagem saiu", "l3", [("     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);", "     and c.id = any (v_conv);")]),
    ("a ligação fica", "l2", [("  delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);\n", "")]),
    ("a ligação dos outros sai", "l3", [("delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);", "delete from saas.chat_mensagem_pessoas mp;")]),
    ("não conta o nome em comum", "l4", [("'chat_pessoas_com_o_mesmo_nome', v_homonimos", "'chat_pessoas_com_o_mesmo_nome', 0")]),
    ("não conta as só pelo nome", "l4", [("'chat_mensagens_so_pelo_nome', v_so_nome", "'chat_mensagens_so_pelo_nome', 0")]),
    ("contagens fora da devolução", "l4", [("  n := n || (v_chat -> 'contagens');\n", "")]),
    ("sem a lista de revisão", "l5", [("  if jsonb_array_length(v_chat -> 'revisar') > 0 then", "  if false then")]),
    ("sem os nomes antigos", "l1", [("       where a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[])) s(x)", "       where false) s(x)")]),
    ("sem os registros juntados", "l1", [("saas_chat.mascarar_pessoa(v_ids,", "saas_chat.mascarar_pessoa(array[vp.id],")]),
    ("sem os e-mails", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    v_emp_nome, '{}', v_slugs,\n")]),
    ("sem os perfis", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    v_emp_nome, v_emails, '{}',\n")]),
    ("sem a empresa", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    null, v_emails, v_slugs,\n")]),
    ("telefone da central conta", "l3", [(" and status is distinct from 'work_hq'", "")]),
    ("telefone no meio de outro número", "l3", [("|| ')(?![0-9])'", "|| ')'")]),
    ("com acento não acha", "l8", [("normalize(coalesce(t, ''), NFKD)", "coalesce(t, '')")]),
    ("com caractere invisível não acha", "l8", [("\\u00ad\\u200b-\\u200f", "")]),
    ("perfil com % não acha", "l8", [("lateral (values (x), (saas_chat.sem_pct(x))) y(z)", "lateral (values (x)) y(z)")]),
    ("perfil de uma palavra vale sozinho", "l8", [("    if position(' ' in v_n) > 0 or (length(v_n) >= 5", "    if true or (length(v_n) >= 5")]),
    ("tratamento conta como nome", "l8", [("'dr', 'dra', 'sr'", "'sr'")]),
    ("telefone curto vale", "l8", [("              where length(d.d) >= 8)", "              where length(d.d) >= 1)")]),
]


def mutar(sql, trocas, nome):
    for de, para in trocas:
        assert sql.count(de) == 1, f"{nome}: o trecho aparece {sql.count(de)} vez(es): {de[:80]!r}"
        sql = sql.replace(de, para)
    return sql


def parte(i, lista):
    """Roda uma fatia num container próprio. Uma linha por mutante; sai 1 se algum sobreviveu ou não valeu."""
    ruins = 0
    sql = e.ARQ.read_text(encoding="utf-8")
    e.subir()
    try:
        for nome, caso, trocas in lista[i::PARTES]:
            erro, r = e.ensaiar(mutar(sql, trocas, nome), com_simultaneos=caso[0] == "x")
            falhos = [k for k, v in (r or {}).items() if v != "ok"]
            if erro:
                fim = f"INVÁLIDO, não aplicou: {erro[:200]}"
            elif r is None:
                fim = f"INVÁLIDO, o ensaio abortou: {e.ultimo_erro[0][:300]}"
            elif caso not in falhos:
                fim = f"SOBREVIVEU no {caso} (falharam: {' '.join(falhos) or 'nenhum'})"
            else:
                fim = f"morreu ({' '.join(falhos)})"
            ruins += not fim.startswith("morreu")
            print(f"MUT {nome}: {fim}", flush=True)
        if i == 0:
            erro, r = e.ensaiar(sql)
            certos = sum(v == "ok" for v in (r or {}).values())
            print(f"ORIGINAL: {certos} de {len(e.CASOS)} ok {erro or ''}", flush=True)
            ruins += certos != len(e.CASOS)
    finally:
        e.descer()
    return 1 if ruins else 0


def main():
    args = sys.argv[1:]
    if args[:1] == ["--parte"]:
        return parte(int(args[1]), [m for m in M if len(args) < 3 or args[2] in m[0]])
    lista = [m for m in M if not args or args[0] in m[0]]
    sql = e.ARQ.read_text(encoding="utf-8")
    for nome, _, trocas in lista:   # trecho velho falha antes de subir container
        mutar(sql, trocas, nome)
    filhos = [subprocess.Popen([sys.executable, "-I", "-X", "utf8", __file__, "--parte", str(i), *args[:1]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
              for i in range(PARTES)]
    saidas = [f.communicate()[0].decode("utf-8", "replace") for f in filhos]
    linhas = [x for s in saidas for x in s.splitlines() if x.startswith(("MUT ", "ORIGINAL"))]
    for x in linhas:
        if "morreu" not in x:
            print(x)
    mortos = sum(": morreu" in x for x in linhas)
    print(f"mutantes da saas_chat_1: {mortos} de {len(lista)} mortos, cada um no caso esperado")
    if any(f.returncode for f in filhos):
        for i, f in enumerate(filhos):
            if f.returncode and "MUT " not in saidas[i]:
                print(f"parte {i} saiu {f.returncode}: {saidas[i][-800:]}")
        return 1
    return 0 if mortos == len(lista) else 1


if __name__ == "__main__":
    sys.exit(main())
