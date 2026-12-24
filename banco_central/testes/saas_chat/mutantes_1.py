"""Mutantes da saas_chat_1 (MOT-539) e da saas_chat_2 (MOT-543): cada troca estraga uma proteção, e o ensaio tem de acusar no caso dito.

Uso, da raiz do repositório: python -I banco_central/testes/saas_chat/mutantes_1.py [palavra para filtrar]
Reparte os mutantes por 4 containers descartáveis (os papéis do Postgres são do servidor inteiro, então dois mutantes não
dividem um). PARTES=2 numa máquina ocupada. Cada troca vale na saas_chat_2, se o trecho está nela, e senão na saas_chat_1, e tem de achar
o trecho exatamente uma vez; um mutante que não aplica, que aborta o ensaio ou que morre só em outro caso conta como erro do teste. No fim, o arquivo original roda de novo e tem de passar em tudo.
"""

import os
import pathlib
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import ensaio_1 as e  # noqa: E402

PARTES = int(os.environ.get("PARTES", "4"))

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
    ("a que chega no limite é recusada", "b4", [("v_gasto + v_reserva > v_limite", "v_gasto + v_reserva >= v_limite")]),
    ("a reserva da própria pergunta não conta", "b4", [("v_gasto + v_reserva > v_limite", "v_gasto > v_limite")]),
    ("a aberta não conta", "b4", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(u.custo_usd)")]),
    ("a fechada conta pela reserva", "b5", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(u.reserva_usd)")]),
    ("o real nunca passa da reserva", "b5", [("sum(coalesce(u.custo_usd, u.reserva_usd))", "sum(least(u.custo_usd, u.reserva_usd))")]),
    ("a aberta vence em 1 hora", "b6", [("u.usuario = v_uid and u.dia = v_dia;", "u.usuario = v_uid and u.dia = v_dia and (u.situacao <> 'aberta' or u.aberta_em > now() - interval '1 hour');")]),
    ("o limite é do time", "b4", [("where u.usuario = v_uid and u.dia = v_dia", "where u.dia = v_dia")]),
    ("o limite é de sempre", "b4", [("where u.usuario = v_uid and u.dia = v_dia", "where u.usuario = v_uid")]),
    ("continua a conversa de outra pessoa", "b2", [("where c.id = p_conversa and c.criada_por = v_uid", "where c.id = p_conversa")]),
    ("pergunta com e-mail de excluído fica", "l7", [("  v_mascara := banco_central.tem_lapide(banco_central.chaves_do_texto(v_texto));", "  v_mascara := false;")]),
    ("título com e-mail de excluído fica", "l7", [("values (v_uid, case when v_mascara then", "values (v_uid, case when false then")]),
    ("pergunta aceita repeatable read", "x4", [("  -- a soma do dia precisa enxergar o que a pergunta anterior da mesma pessoa gravou antes de soltar a trava\n  if current_setting('transaction_isolation') <> 'read committed'", "  if false")]),
    ("exclusão aceita repeatable read", "x4", [("  if current_setting('transaction_isolation') <> 'read committed' then\n    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n  end if;\n  -- a mesma ordem", "  -- a mesma ordem")]),
    ("uso fechado é reescrito", "c3", [("  if v_situacao <> 'aberta' then\n", "  if v_situacao <> 'aberta' and v_situacao <> p_situacao then\n")]),
    ("falha troca a resposta", "c3", [("    raise exception 'chat: pergunta % já fechada como %', p_pergunta, v_situacao using errcode = '55000';\n", "")]),
    ("ferramenta com campo a mais", "c4", [("(f - array['nome', 'duracao_ms', 'ok']) = '{}'::jsonb", "true")]),
    ("ferramenta com nome livre", "c4", [(" and f ->> 'nome' ~ '^[a-z0-9_]{1,60}$'", "")]),
    ("duração em texto", "c4", [("jsonb_typeof(f -> 'duracao_ms') = 'number'", "true")]),
    ("ok em texto", "c4", [("jsonb_typeof(f -> 'ok') = 'boolean'", "true")]),
    ("tokens negativos", "c4", [("check (coalesce(tokens_entrada, 0) >= 0 and", "check (")]),
    ("modelo livre", "c4", [("check (modelo ~ '^[a-z0-9][a-z0-9._:-]{0,99}$')", "check (modelo <> '')")]),
    ("stop_reason livre", "c4", [("check (stop_reason ~ '^[a-z_]{1,40}$')", "check (stop_reason <> '')")]),
    ("resposta sem as pessoas", "c2", [("select v_resposta, x from unnest(v_pessoas) x;", "select v_resposta, x from unnest(v_pessoas) x where false;")]),
    ("resposta com pessoa que sumiu fica", "l6", [("exists (select 1 from unnest(v_pessoas) x where not exists (select 1 from banco_central.pessoas p where p.id = x))", "false")]),
    ("resposta com perfil de excluído fica", "l7", [("    or banco_central.tem_lapide(banco_central.chaves_do_texto(p_texto));", "    or false;")]),
    ("não procura pela ligação", "l1", [("(exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id and mp.pessoa_id = any (p_ids))", "(false")]),
    ("não procura por e-mail nem perfil", "l1", [("or coalesce(t.n ~ r_chave, false)", "")]),
    ("não procura por telefone", "l1", [(" or coalesce(m.texto ~ r_tel, false))", ")")]),
    ("não procura pelo nome", "l1", [("coalesce(saas_chat.texto_norm(m.texto) ~ r_nome, false);", "false;")]),
    ("o primeiro nome solto fica na conversa atingida", "l1", [("coalesce(saas_chat.texto_norm(m.texto) ~ r_fraca, false)", "false")]),
    ("o nome solto sai de toda conversa", "l3", [("where m.conversa_id = any (v_conv) and m.mascarada_em is null and not m.id = any (v_ids)", "where m.mascarada_em is null")]),
    ("o título fica", "l3", [("     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);", "     and false;")]),
    ("o título sai se qualquer mensagem saiu", "l3", [("     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);", "     and c.id = any (v_conv);")]),
    ("a ligação fica", "l2", [("  delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);\n", "")]),
    ("a ligação dos outros sai", "l3", [("delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);", "delete from saas.chat_mensagem_pessoas mp;")]),
    ("não conta o nome em comum", "l4", [("'chat_pessoas_com_o_mesmo_nome', v_homonimos", "'chat_pessoas_com_o_mesmo_nome', 0")]),
    ("não conta as só pelo nome", "l4", [("'chat_mensagens_so_pelo_nome', v_so_nome", "'chat_mensagens_so_pelo_nome', 0")]),
    ("contagens fora da devolução", "l4", [("  n := n || (v_chat -> 'contagens');\n", "")]),
    ("sem os e-mails", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    v_emp_nome, '{}', v_slugs,\n")]),
    ("sem os perfis", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    v_emp_nome, v_emails, '{}',\n")]),
    ("sem a empresa", "l1", [("    v_emp_nome, v_emails, v_slugs,\n", "    null, v_emails, v_slugs,\n")]),
    ("telefone da central conta", "l3", [(" and status is distinct from 'work_hq'", "")]),
    ("com acento não acha", "l8", [("normalize(coalesce(t, ''), NFKD)", "coalesce(t, '')")]),
    ("com caractere invisível não acha", "l8", [("\\u00ad\\u200b-\\u200f", "")]),
    ("perfil com % não acha", "l8", [("lateral (values (x), (saas_chat.sem_pct(x))) y(z)", "lateral (values (x)) y(z)")]),
    ("perfil de uma palavra vale sozinho", "l8", [("    if position(' ' in v_n) > 0 or (length(v_n) >= 5", "    if true or (length(v_n) >= 5")]),
    ("sem fila de perguntas", "x1", [("from saas.chat_config c for update;", "from saas.chat_config c;")]),
    ("pergunta não espera a exclusão", "x2", [("  lock table saas.chat_conversas in row exclusive mode;\n  v_agora", "  v_agora")]),
    ("gravação não espera a exclusão", "x2", [("  lock table saas.chat_conversas in row exclusive mode;\n  select m.conversa_id", "  select m.conversa_id")]),
    ("exclusão não espera a gravação", "x3", [("    lock table saas.chat_conversas in share row exclusive mode;\n    lock table saas.chat_mensagens in share row exclusive mode;\n", "    null;\n")]),
    ("gravação aceita repeatable read", "x4", [("  if current_setting('transaction_isolation') <> 'read committed' then\n    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';\n  end if;\n  select u.situacao", "  select u.situacao")]),
    ("repetição segura a exclusão", "x5", [("  select u.situacao into v_situacao", "  lock table saas.chat_conversas in row exclusive mode;\n  select u.situacao into v_situacao")]),
    ("prazo estourado sem dizer o que fazer", "x5", [("  exception when lock_not_available then", "  exception when division_by_zero then")]),
    ("sem prazo para a trava", "a2", [(" set lock_timeout = '10s' as $$", " as $$")]),
    ("erro da gravação devolve a linha", "c4", [("  exception when check_violation then", "  exception when division_by_zero then")]),
    ("resposta de conversa mascarada fica", "l6", [("exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.mascarada_em >= m.criada_em)", "m.mascarada_em is not null")]),
    ("conversa mascarada uma vez não responde mais", "l6", [("o.mascarada_em >= m.criada_em", "o.mascarada_em is not null")]),
    ("palavras do nome só coladas ou vizinhas", "l1", [("'( ([^ ]+ ){0,3})?'", "'( )?'")]),
    ("nome colado fica", "l1", [("'( ([^ ]+ ){0,3})?'", "' ([^ ]+ ){0,3}'")]),
    ("só o nome na ordem", "l1", [(", v_s || '( [^ ]+)? ' || v_pal[i]];", "];")]),
    ("só o primeiro nome com outra palavra", "l1", [("for i in 1 .. cardinality(v_pal) - 1 loop", "for i in 1 .. least(1, cardinality(v_pal) - 1) loop")]),
    ("nome e empresa ficam", "l1", [("v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp) || ", "v_fortes := v_fortes || ")]),
    ("empresa e nome ficam", "l1", [("v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp) || (v_emp || '( [^ ]+){0,8} ' || v_s)", "v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp)")]),
    ("empresa a qualquer distância", "l9", [("v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp)", "v_fortes := v_fortes || (v_s || ' (.* )?' || v_emp)")]),
    ("nome de 2 letras com a empresa", "l9", [("v_s := '(' || array_to_string(array(select distinct x from unnest(v_fracas) x)", "v_s := '(' || array_to_string(array(select distinct x from unnest(v_todas) x)"), ("if length(v_emp) >= 3 and cardinality(v_fracas) > 0", "if length(v_emp) >= 3")]),
    ("nome antigo nunca vale em partes", "l9", [("(cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or v_pal && v_atual)", "(v_pal = v_atual)")]),
    ("letra de 2 fora da revisão", "l9", [("from unnest(v_todas || v_rever) x)", "from unnest(v_todas || v_rever) x where length(x) >= 3)")]),
    ("sem ø nem ł", "l9", [("'øłđðı', 'olddi'", "'', ''")]),
    ("telefone no meio de outro número", "l9", [("r_tel := '(^|[^0-9])('", "r_tel := '('")]),
    ("telefone seguido de dígito", "l9", [("|| ')($|[^0-9])';", "|| ')';")]),
    ("telefone gravado sem DDD só vale sem DDD", "l9", [("then '([0-9]_[0-9]_)?' else", "then '' else")]),
    ("telefone nulo derruba", "l9", [("regexp_replace(coalesce(v_s, ''), '[^0-9]'", "regexp_replace(v_s, '[^0-9]'")]),
    ("telefone curto vale", "l8", [("    if length(v_n) < 8 then continue; end if;\n", "")]),
    ("tratamento conta como nome", "l8", [("'dr', 'dra', 'me', 'sr'", "'me', 'sr'")]),
    ("sem configuração passa", "b7", [("  if not found then\n    raise exception 'chat: falta a configuração", "  if false then\n    raise exception 'chat: falta a configuração"), ("sha256(uuid_send(v_chave)), v_uid, v_dia, v_reserva)", "sha256(uuid_send(v_chave)), v_uid, v_dia, coalesce(v_reserva, 0))")]),
    ("custo NaN", "c4", [("check (custo_usd >= 0 and custo_usd <= 100)", "check (custo_usd >= 0)")]),
    ("custo negativo", "c4", [("check (custo_usd >= 0 and custo_usd <= 100)", "check (custo_usd <= 100)")]),
    ("texto nulo", "c4", [("if p_texto is null or btrim(p_texto)", "if btrim(p_texto)")]),
    ("texto sem teto próprio", "c4", [(" or length(p_texto) > 200000 then", " then")]),
    ("grava sem conferir a chave", "c5", [(" and u.chave_hash = sha256(uuid_send(p_chave)) for update", " for update")]),
    ("chave nula passa", "c5", [("u.chave_hash = sha256(uuid_send(p_chave))", "u.chave_hash = coalesce(sha256(uuid_send(p_chave)), u.chave_hash)")]),
    ("a chave fica legível na tabela", "c5", [("sha256(uuid_send(v_chave)), v_uid", "uuid_send(v_chave), v_uid"), ("u.chave_hash = sha256(uuid_send(p_chave))", "u.chave_hash = uuid_send(p_chave)")]),
    ("sem travar a linha do uso", "x6", [("sha256(uuid_send(p_chave)) for update;", "sha256(uuid_send(p_chave));")]),
    ("devolve a reserva errada", "b5", [("'reserva_usd', v_reserva,", "'reserva_usd', 0,")]),
    ("devolve o gasto errado", "b5", [("'gasto_hoje_usd', v_gasto, 'limite_usd', v_limite, 'mascarada'", "'gasto_hoje_usd', 0, 'limite_usd', v_limite, 'mascarada'")]),
    ("nome antigo alheio vale em partes", "l9", [("(cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or v_pal && v_atual)", "true")]),
    ("nome antigo alheio fora da revisão", "l9", [("    v_todas := v_todas || case", "    if not (cardinality(v_atual) > 0 and not v_pal && v_atual) then v_todas := v_todas || case"), ("then v_cheias else v_achadas end;", "then v_cheias else v_achadas end; end if;")]),
    ("depois do parêntese fora da revisão", "l9", [("v_pal || saas_chat.palavras_do_nome(translate(v_nome, ',(|/-–—', '       '))", "v_pal")]),
    ("telefone sem 0, operadora nem 55", "l9", [("replace('((0_0_)?5_5_)?(0_([0-9]_[0-9]_)?)?' || v_ini", "replace('' || v_ini")]),
    ("telefone sem a operadora", "l9", [("(0_([0-9]_[0-9]_)?)?", "(0_)?")]),
    ("sem os nomes antigos", "l1", [("           where a.tabela = 'pessoas' and a.chave ->> 'id' = vp.id::text and v.x is not null),", "           where false),")]),
    ("sem os nomes dos registros juntados", "l1", [("a.chave ->> 'id' = any(v_ids::text[]) and a.chave ->> 'id' <> vp.id::text and v.x is not null),", "false),")]),
    ("sem os ids dos registros juntados", "l1", [("saas_chat.mascarar_pessoa(v_ids,", "saas_chat.mascarar_pessoa(array[vp.id],")]),
    ("telefone antigo fica", "l1", [("where a.tabela = 'contatos' and v.l ->> 'pessoa_id'", "where false and v.l ->> 'pessoa_id'")]),
    ("telefone do registro juntado fica", "l1", [("v.l ->> 'pessoa_id' = any(v_ids::text[]) and v.l ->> 'tipo'", "v.l ->> 'pessoa_id' = vp.id::text and v.l ->> 'tipo'")]),
    ("a resposta de seguimento fica", "l1", [("where m.papel = 'resposta' and m.mascarada_em is null", "where false and m.mascarada_em is null")]),
    ("a resposta de antes também sai", "l3", [("o.id < m.id and o.id = any (v_ids)));\n  -- d.", "o.id = any (v_ids)));\n  -- d.")]),
    ("a resposta ligada a outra pessoa sai", "l3", [("                             and not exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id)\n", "")]),
    ("a resposta da pergunta mascarada fica", "l1", [("  -- d. a resposta de cada pergunta mascarada\n  v_ids := v_ids || array(select m.id from saas.chat_mensagens m\n                           where m.pergunta_id = any (v_ids)", "  v_ids := v_ids || array(select m.id from saas.chat_mensagens m\n                           where false")]),
    ("o seguimento que ficou não vai para revisão", "l5", [("                             or exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.id < m.id and o.id = any (v_segue)))\n                      order by", "                             or false)\n                      order by")]),
    ("sem a lista de revisão", "l5", [("  if jsonb_array_length(v_chat -> 'revisar') > 0 then", "  if false then")]),
    ("lista de revisão cortada em 100", "l5", [("'ids', v_chat -> 'revisar'));", "'ids', (select jsonb_agg(x order by o) from jsonb_array_elements(v_chat -> 'revisar') with ordinality j(x, o) where o <= 100)));")]),
    # saas_chat_2 (MOT-543) -------------------------------------------------------------------------------------------------
    # 74: o nome do registro juntado
    ("juntado vale em partes", "l10", [("v_parte := v_tipo <> 'juntado' and not v_igual and (", "v_parte := v_tipo = 'juntado' or not v_igual and ("), ("v_parte and (cardinality(v_atual) = 0 or x = any (v_atual))", "v_parte and (v_tipo = 'juntado' or cardinality(v_atual) = 0 or x = any (v_atual))")]),
    ("juntado que divide palavra vale em partes", "l10", [("v_parte := v_tipo <> 'juntado' and not v_igual and (", "v_parte := (v_tipo <> 'juntado' or v_pal && v_atual) and not v_igual and (")]),
    ("juntado como nome de hoje", "l10", [("$n$    array[vp.nome],\n    array(select distinct v.x from auditoria a,$n$", "$n$    vp.nome || array(select distinct v.x from auditoria a, lateral (values (a.antes ->> 'nome'), (a.depois ->> 'nome')) v(x) where a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]) and a.chave ->> 'id' <> vp.id::text and v.x is not null),\n    array(select distinct v.x from auditoria a,$n$")]),
    ("juntado igual a uma empresa sai inteiro", "l10", [("                    where regexp_replace(saas_chat.texto_norm(e.nome)", "                    where false and regexp_replace(saas_chat.texto_norm(e.nome)")]),
    ("juntado igual a uma empresa com Ltda. sai inteiro", "l10", [("where regexp_replace(saas_chat.texto_norm(e.nome), v_sufixo, '')", "where saas_chat.texto_norm(e.nome)")]),
    ("juntado igual a uma empresa fora da revisão", "l10", [("      v_rever := v_rever || v_n;\n", "      null;\n")]),
    ("juntado igual a um cargo sai inteiro", "l10", [("or exists (select 1 from banco_central.pessoas p where starts_with(saas_chat.texto_norm(p.cargo) || ' ', v_n || ' '))", "")]),
    ("juntado igual ao começo de um cargo sai inteiro", "l10", [("starts_with(saas_chat.texto_norm(p.cargo) || ' ', v_n || ' ')", "saas_chat.texto_norm(p.cargo) = v_n")]),
    ("nome antigo igual a um cargo sai inteiro", "l10", [("v_igual := v_tipo <> 'hoje' and", "v_igual := v_tipo = 'juntado' and")]),
    ("nome de hoje igual a uma empresa não sai inteiro", "l9", [("v_igual := v_tipo <> 'hoje' and", "v_igual :=")]),
    ("juntado nunca vale inteiro", "l10", [("    else\n      v_fortes := v_fortes || v_n;", "    elsif v_tipo <> 'juntado' then\n      v_fortes := v_fortes || v_n;")]),
    ("juntado de uma palavra puxa a conversa inteira", "l9", [("if position(' ' in v_n) = 0 then null;", "if false then null;")]),
    ("título fora da comparação", "l9", [("    if v_n = '' then continue; end if;\n    -- uma palavra", "    if v_n = '' then continue; end if;\n    v_s := regexp_replace(v_n, '^((dr|dra|me|sr|sra|prof|profa|eng) )+', ''); if position(' ' in v_s) > 0 then v_n := v_s; end if;\n    -- uma palavra")]),
    ("palavra vazia forma par", "l9", [("    if cardinality(v_cheias) >= 2 then v_pal := v_cheias; end if;\n", "")]),
    ("nome de hoje sem palavra e o antigo vale mesmo com juntado", "l9", [("cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or", "cardinality(v_atual) = 0 or")]),
    ("nome de hoje sem palavra e o antigo não vale", "l9", [("cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or", "")]),
    ("o que vem depois do juntado na conversa fica fora", "l10", [("v_segue := v_ids || array(select min(m.id) from saas.chat_mensagens m", "v_segue := v_ids || array(select min(m.id) from saas.chat_mensagens m join pg_catalog.pg_class k on false")]),
    ("juntado em partes fora da revisão", "l10", [("    v_todas := v_todas || case", "    if v_tipo <> 'juntado' then v_todas := v_todas || case"), ("then v_cheias else v_achadas end;", "then v_cheias else v_achadas end; end if;")]),
    ("juntado colado fora da revisão", "l10", [("else v_rever := v_rever || v_pares; end if;", "end if;")]),
    ("perfil do juntado sem as palavras dele", "l10", [("    if v_parte or v_tipo = 'juntado' then", "    if v_parte then")]),
    ("juntado fora da conta do nome em comum", "l4", [("unnest(p_nomes || p_juntados || p_antigos) x where btrim(", "unnest(p_antigos) x where false and btrim(")]),
    ("privilégio padrão fica na função nova", "a2", [("text[], text[], text[]) from public, anon, authenticated, service_role;", "text[], text[], text[]) from public;")]),
    # a volta da revisão: o nome corrigido, a continuação que sumia e a palavra vazia que abre o nome
    ("antigo que divide palavra vale em todos os pares", "l11", [("v_parte and (cardinality(v_atual) = 0 or x = any (v_atual))", "v_parte")]),
    ("antigo igual a uma empresa vale em partes", "l11", [("v_tipo <> 'juntado' and not v_igual and (", "v_tipo <> 'juntado' and (")]),
    ("antigo nunca vale em partes, nem com a palavra comum", "l11", [("v_tipo <> 'juntado' and not v_igual and (cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or v_pal && v_atual)", "v_tipo = 'hoje'")]),
    ("par sem âncora fora da continuação", "l11", [("else v_rever := v_rever || v_pares; end if;\n      end loop;", "end if;\n      end loop;")]),
    ("cargo que só o próprio registro teve não conta", "l11", [("a.chave ->> 'id' = any (p_ids::text[])\n", "a.chave ->> 'id' = any (p_ids[2:]::text[])\n")]),
    ("cargo que só o juntado teve não conta", "l11", [("a.chave ->> 'id' = any (p_ids::text[])\n", "a.chave ->> 'id' = any (p_ids[:1]::text[])\n")]),
    ("só o tipo Ltda. sai do nome da empresa", "l9", [("'( (ltda|s a|sa|eireli|inc|llc|me|epp))+$'", "'( (ltda))+$'")]),
    ("o tipo da empresa não sai do nome do registro", "l11", [("= regexp_replace(v_n, v_sufixo, '')", "= v_n")]),
    ("cargo que só começa com as mesmas letras conta", "l9", [("from banco_central.pessoas p where starts_with(saas_chat.texto_norm(p.cargo) || ' ', v_n || ' ')", "from banco_central.pessoas p where starts_with(saas_chat.texto_norm(p.cargo), v_n)")]),
    ("cargo que tem o nome no meio conta", "l9", [("from banco_central.pessoas p where starts_with(saas_chat.texto_norm(p.cargo) || ' ', v_n || ' ')", "from banco_central.pessoas p where position(v_n in saas_chat.texto_norm(p.cargo)) > 0")]),
    ("palavra vazia que é o nome não forma par", "l9", [("if cardinality(v_cheias) >= 2 then v_pal := v_cheias; end if;", "if cardinality(v_cheias) >= 1 then v_pal := v_cheias; end if;")]),
    ("a continuação começa na última citação", "l9", [("v_segue := v_ids || array(select min(m.id)", "v_segue := v_ids || array(select max(m.id)")]),
    ("juntado e depois a empresa sem a continuação", "l11", [("v_rever := v_rever || (v_s || '( [^ ]+){0,8} ' || v_emp) || ", "v_rever := v_rever || ")]),
    ("empresa e depois o juntado sem a continuação", "l11", [("v_rever := v_rever || (v_s || '( [^ ]+){0,8} ' || v_emp) || (v_emp || '( [^ ]+){0,8} ' || v_s)", "v_rever := v_rever || (v_s || '( [^ ]+){0,8} ' || v_emp)")]),
    ("palavra solta do juntado sem a continuação", "l11", [("unnest(v_rever || v_fracas || v_soltas) x", "unnest(v_rever || v_fracas) x")]),
    ("palavra solta da pessoa sem a continuação", "l11", [("unnest(v_rever || v_fracas || v_soltas) x", "unnest(v_rever || v_soltas) x")]),
    ("conversa que só cita em partes não conta como atingida", "l11", [("  v_conv := v_conv || array(select distinct m.conversa_id from saas.chat_mensagens m\n                             where m.id = any (v_citam)", "  v_conv := v_conv || array(select distinct m.conversa_id from saas.chat_mensagens m\n                             where m.id = any (v_ids)")]),
    ("palavra solta puxa a conversa de outra gente", "l11", [("where m.conversa_id = any (v_conv) and m.mascarada_em is null and coalesce(saas_chat.texto_norm(m.texto) ~ r_segue", "where m.mascarada_em is null and coalesce(saas_chat.texto_norm(m.texto) ~ r_segue")]),
    ("palavra vazia que abre o nome não vale", "l11", [("if v_tipo = 'hoje' then v_fortes := v_fortes || v_s; else", "if v_tipo <> 'hoje' then")]),
    ("palavra vazia que abre o juntado mascara", "l11", [("if v_tipo = 'hoje' then v_fortes := v_fortes || v_s; else v_rever := v_rever || v_s; end if;", "v_fortes := v_fortes || v_s;")]),
    ("palavra vazia que abre o juntado sem a continuação", "l11", [("if v_tipo = 'hoje' then v_fortes := v_fortes || v_s; else v_rever := v_rever || v_s; end if;", "if v_tipo = 'hoje' then v_fortes := v_fortes || v_s; end if;")]),
    # 45
    ("a resposta da pergunta em revisão fica fora", "l10", [("(m.id = any (v_citam) or m.pergunta_id = any (v_citam)\n", "(m.id = any (v_citam)\n")]),
    # 38
    ("teto do custo volta a US$ 5", "c4", [("custo_usd >= 0 and custo_usd <= 100)", "custo_usd >= 0 and custo_usd <= 5)")]),
    ("mensagem separa id inexistente de chave errada", "c5", [("    raise exception 'chat: pergunta % inexistente ou chave errada', p_pergunta using errcode = '22023';", "    if exists (select 1 from saas.chat_uso u where u.pergunta_id = p_pergunta) then raise exception 'chat: chave errada' using errcode = '22023'; end if;\n    raise exception 'chat: pergunta % inexistente ou chave errada', p_pergunta using errcode = '22023';")]),
    ("pergunta fechada aceita qualquer chave", "c5", [("u.chave_hash = sha256(uuid_send(p_chave)) for update", "(u.chave_hash = sha256(uuid_send(p_chave)) or u.situacao <> 'aberta') for update")]),
    ("chave montada com o id", "c5", [("  insert into saas.chat_uso (pergunta_id, chave_hash", "  v_chave := md5(v_pergunta::text)::uuid;\n  insert into saas.chat_uso (pergunta_id, chave_hash")]),
    ("pergunta mascarada sem chave", "l7", [("'chave', v_chave,", "'chave', case when not v_mascara then v_chave end,")]),
    ("cargo antigo do próprio registro vale em partes", "l10", [("$n$    array[vp.nome],", "$n$    vp.nome || array(select distinct v.x from auditoria a, lateral (values (a.antes ->> 'nome'), (a.depois ->> 'nome')) v(x) where a.tabela = 'pessoas' and a.chave ->> 'id' = vp.id::text and v.x is not null),")]),
    ("depois da vírgula fora da revisão", "l9", [("translate(v_nome, ',(|/-–—', '       ')", "translate(v_nome, '(|/-–—', '      ')")]),
    ("depois da barra fora da revisão", "l9", [("translate(v_nome, ',(|/-–—', '       ')", "translate(v_nome, ',(|-–—', '      ')")]),
    ("depois da barra em pé fora da revisão", "l9", [("translate(v_nome, ',(|/-–—', '       ')", "translate(v_nome, ',(/-–—', '      ')")]),
    ("depois do hífen fora da revisão", "l9", [("translate(v_nome, ',(|/-–—', '       ')", "translate(v_nome, ',(|/–—', '      ')")]),
    ("depois do travessão fora da revisão", "l9", [("translate(v_nome, ',(|/-–—', '       ')", "translate(v_nome, ',(|/-–', '      ')")]),
    # 35
    ("palavra vazia na revisão", "l9", [("case when cardinality(v_cheias) >= 2 then v_cheias else v_achadas end", "v_achadas")]),
    ("palavra vazia que é o nome fora da revisão", "l9", [("case when cardinality(v_cheias) >= 2 then v_cheias else v_achadas end", "v_cheias")]),
    ("palavra vazia em inglês na revisão", "l9", [("'at', 'of', 'in',", "'in',")]),
    # 30
    ("telefone com 0055 gravado sem 55", "l9", [("((0_0_)?5_5_)?", "(5_5_)?")]),
    ("00 solto antes do telefone vale", "l9", [("((0_0_)?5_5_)?", "(0_0_)?(5_5_)?")]),
    # 28
    ("resposta só com quebra de linha", "c4", [("$n$p_texto !~ '[^[:space:]\\u0001-\\u001f\\u007f-\\u00a0\\u00ad\\u034f\\u061c\\u115f\\u1160\\u17b4\\u17b5\\u180b-\\u180e\\u2000-\\u200f\\u2028-\\u202f\\u205f-\\u206f\\u2800\\u3000\\u3164\\ufe00-\\ufe0f\\ufeff\\uffa0\\U000e0000-\\U000e0fff]'$n$", "$n$btrim(p_texto) = ''$n$")]),
    ("resposta só com caractere invisível", "c4", [("[^[:space:]\\u0001-\\u001f\\u007f-\\u00a0\\u00ad\\u034f\\u061c\\u115f\\u1160\\u17b4\\u17b5\\u180b-\\u180e\\u2000-\\u200f\\u2028-\\u202f\\u205f-\\u206f\\u2800\\u3000\\u3164\\ufe00-\\ufe0f\\ufeff\\uffa0\\U000e0000-\\U000e0fff]", "[^[:space:]]")]),
    # as travas
    ("a 2 aplica de novo", "t6", [("    raise exception 'saas_chat_2: já aplicada, ou falta a saas_chat_1';", "    null;")]),
    ("a 2 aplica sobre outra versão", "t8", [("      raise exception 'saas_chat_2: a % não é a versão conferida; releia antes de mudar', r.funcao;", "      null;")]),
    ("a 2 aplica sem ser o dono", "t9", [("      raise exception 'saas_chat_2: aplique como o dono da %, não como %', r.funcao, current_user;", "      null;")]),
    ("aplica de novo", "t1", [("    raise exception 'saas_chat_1: já aplicada';", "    null;")]),
    ("aplica sobre outra versão da exclusão", "t2", [("    raise exception 'saas_chat_1: a apagar_pessoa_lgpd não é a versão conferida; releia antes de mudar';", "    null;")]),
    ("aplica sem bypassrls", "t3", [("  if not (select r.rolbypassrls or r.rolsuper", "  if false and not (select r.rolbypassrls or r.rolsuper")]),
    ("aplica com o papel já criado", "t4", [("  if exists (select 1 from pg_catalog.pg_roles where rolname = 'chat_registro') then", "  if false then")]),
    ("aplica sem ser o dono", "t5", [("::regprocedure) is distinct from current_user then", "::regprocedure) is null then")]),
]


def mutar(sql, sql_2, trocas, nome):
    for de, para in trocas:
        na_2 = de in sql_2
        alvo = sql_2 if na_2 else sql
        assert alvo.count(de) == 1, f"{nome}: o trecho aparece {alvo.count(de)} vez(es): {de[:80]!r}"
        alvo = alvo.replace(de, para)
        sql, sql_2 = (sql, alvo) if na_2 else (alvo, sql_2)
    return sql, sql_2


def migracoes():
    return tuple(a.read_text(encoding="utf-8") for a in (e.ARQ_1, e.ARQ_2))


def parte(i, lista):
    """Roda uma fatia num container próprio. Uma linha por mutante; sai 1 se algum sobreviveu ou não valeu."""
    ruins = 0
    sql, sql_2 = migracoes()
    e.subir()
    try:
        for nome, caso, trocas in lista[i::PARTES]:
            m1, m2 = mutar(sql, sql_2, trocas, nome)
            erro, r = e.ensaiar(m1, m2, grupos=caso[0], refazer_md5=m1 != sql and caso[0] != "t")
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
            erro, r = e.ensaiar(sql, sql_2)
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
    sql, sql_2 = migracoes()
    for nome, _, trocas in lista:   # trecho velho falha antes de subir container
        mutar(sql, sql_2, trocas, nome)
    filhos = [subprocess.Popen([sys.executable, "-I", "-X", "utf8", __file__, "--parte", str(i), *args[:1]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
              for i in range(PARTES)]
    saidas = [f.communicate()[0].decode("utf-8", "replace") for f in filhos]
    linhas = [x for s in saidas for x in s.splitlines() if x.startswith(("MUT ", "ORIGINAL"))]
    for x in linhas:
        if "morreu" not in x:
            print(x)
    mortos = sum(": morreu" in x for x in linhas)
    print(f"mutantes da saas_chat_1 e da saas_chat_2: {mortos} de {len(lista)} mortos, cada um no caso esperado")
    if any(f.returncode for f in filhos):
        for i, f in enumerate(filhos):
            if f.returncode and "MUT " not in saidas[i]:
                print(f"parte {i} saiu {f.returncode}: {saidas[i][-800:]}")
        return 1
    return 0 if mortos == len(lista) else 1


if __name__ == "__main__":
    sys.exit(main())
