-- Chat do Cockpit, PR 2: histórico das conversas, registro de uso, limite por pessoa por dia e exclusão pela LGPD
-- (MOT-539, filho do MOT-497, épico MOT-212).
-- Nome no Supabase: saas_chat_1_historico_e_registro. Vem depois da lgpd_1 e da saas_geo_4. Só o banco: o chat ainda não
-- aparece na tela, e nenhuma função daqui chama a API da Anthropic.
--
-- Decisões do Felipe em 18/12/2026 (MOT-497, comentários a12a435d e 3b95e19b):
--   - o time vê todas as conversas, com o autor de cada pergunta;
--   - o histórico fica sem prazo, mas a exclusão pela LGPD apaga ou mascara;
--   - o uso é gravado por um papel Postgres próprio, chat_registro, nunca com service_role;
--   - US$ 2 por pessoa por dia, com o dia de America/Sao_Paulo.
--
-- O que cria:
--   1. saas.chat_config, chat_conversas, chat_mensagens, chat_mensagem_pessoas e chat_uso. A conta logada só tem select, e
--      a regra por linha devolve linha só para membro (saas.e_membro). Nenhum insert, update ou delete direto para
--      ninguém de fora. O anon e a service_role não têm nada.
--   2. saas.chat_abrir_pergunta(conversa, texto): a única escrita do membro. Confere o membro e o limite, grava a
--      pergunta e reserva o custo dela. É a edge function (PR 3) que a chama, com o JWT de quem perguntou.
--   3. O esquema saas_chat, que não vai para os "Exposed schemas" da API: as funções chat_gravar_resposta e
--      chat_gravar_falha, que o papel chat_registro executa, e as peças internas, que ninguém de fora executa.
--   4. O papel chat_registro, sem login e sem senha. Ele só tem usage no esquema saas_chat e execute nas duas funções de
--      gravação (o mesmo desenho do s10_captura). A senha entra na hora da aplicação, fora daqui: o repositório é público.
--   5. Um passo novo na banco_central.apagar_pessoa_lgpd: mascara o que cita a pessoa nas conversas e nos títulos.
--
-- O limite e as perguntas em andamento: o custo de uma pergunta só se sabe no fim. Ao abrir, a pergunta reserva
-- chat_config.reserva_por_pergunta_usd. O gasto do dia soma o custo real das fechadas e a reserva das abertas, e a
-- pergunta que passaria do limite é recusada (PT429, que o PostgREST devolve como HTTP 429). Perguntas simultâneas da
-- mesma pessoa entram uma de cada vez (trava na linha da chat_config), então cada uma enxerga a reserva da outra. A que nunca
-- fechou (a edge function caiu no meio) segue contando pela reserva até a meia-noite: o gasto dela não é conhecido, e
-- soltar a reserva por tempo abriria um jeito de furar o limite. A reserva volta para quem chama: a edge function para
-- o laço quando o custo da pergunta chega nela. Se o custo real passar da reserva, vale o real.
--
-- A exclusão e o nome em comum: a mensagem com o nome da pessoa é mascarada mesmo que o nome seja também de outra gente
-- (em 23/12/2026, 139 das 6.807 pessoas dividem o nome completo com alguém). Mascarar a mais custa uma linha de
-- histórico, que se pergunta de novo; mascarar a menos descumpre o pedido. A exclusão devolve quantas mensagens saíram
-- só pelo nome e quantas pessoas do banco têm o mesmo nome.

-- 0. Travas de ordem -----------------------------------------------------------------------------------------------

do $$
begin
  -- as tabelas do chat têm RLS forçada, sem regra de escrita: as funções só gravam se o dono delas passa por cima da RLS
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_chat_1: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('saas.e_membro()') is null then
    raise exception 'saas_chat_1: aplique antes a saas_geo_1 e a saas_geo_4';
  end if;
  if to_regprocedure('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])') is null
     or to_regprocedure('banco_central.tem_lapide(text[])') is null
     or to_regprocedure('banco_central.chaves_do_texto(text)') is null then
    raise exception 'saas_chat_1: aplique antes a lgpd_1_apagar_pessoa';
  end if;
  if to_regclass('saas.chat_conversas') is not null or to_regnamespace('saas_chat') is not null then
    raise exception 'saas_chat_1: já aplicada';
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname = 'chat_registro') then
    raise exception 'saas_chat_1: o papel chat_registro já existe; confira de onde veio antes de aplicar';
  end if;
  -- o passo novo entra na definição que está em produção (lida em 23/12/2026). Se ela mudou, pare e refaça o passo.
  if md5(pg_get_functiondef('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure))
     <> '1e7cdca664f788f5c59044c83855df24' then
    raise exception 'saas_chat_1: a apagar_pessoa_lgpd não é a versão conferida; releia antes de mudar';
  end if;
  -- as peças internas são security invoker e só funcionam chamadas por funções do mesmo dono
  if (select pg_get_userbyid(f.proowner) from pg_proc f
       where f.oid = 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure) is distinct from current_user then
    raise exception 'saas_chat_1: aplique como o dono da apagar_pessoa_lgpd, não como %', current_user;
  end if;
end $$;

-- 1. Tabelas ---------------------------------------------------------------------------------------------------------

create table saas.chat_config (
  unica                     boolean primary key default true,
  limite_diario_usd         numeric(8, 2) not null default 2.00,
  reserva_por_pergunta_usd  numeric(8, 4) not null default 0.20,
  atualizado_em             timestamptz not null default now(),
  constraint chat_config_uma_linha check (unica),
  constraint chat_config_limite check (limite_diario_usd >= 0 and limite_diario_usd <= 100),
  constraint chat_config_reserva check (reserva_por_pergunta_usd > 0 and reserva_por_pergunta_usd <= 5)
);
comment on table saas.chat_config is
  'Uma linha só: o limite do chat por pessoa por dia e a reserva de cada pergunta aberta, em US$. Só o Felipe muda, por SQL. Limite 0 desliga o chat.';
insert into saas.chat_config default values;

create table saas.chat_conversas (
  id          bigint generated always as identity primary key,
  criada_por  uuid not null,
  criada_em   timestamptz not null default now(),
  titulo      text not null,
  constraint chat_conversas_titulo check (length(titulo) between 1 and 80)
);
comment on table saas.chat_conversas is
  'Conversas do chat do Cockpit. O time vê todas; só quem criou continua a conversa. O título é o começo da primeira pergunta.';

create table saas.chat_mensagens (
  id            bigint generated always as identity primary key,
  conversa_id   bigint not null references saas.chat_conversas (id) on delete cascade,
  papel         text not null,
  pergunta_id   bigint references saas.chat_mensagens (id) on delete cascade,
  autor         uuid,
  autor_email   text,
  texto         text not null,
  criada_em     timestamptz not null default clock_timestamp(),   -- a hora de depois da trava, não a do começo da transação
  mascarada_em  timestamptz,
  constraint chat_mensagens_papel check (papel in ('pergunta', 'resposta')),
  constraint chat_mensagens_forma check (
    case papel when 'pergunta' then pergunta_id is null and autor is not null and autor_email is not null
               else pergunta_id is not null and autor is null and autor_email is null end),
  constraint chat_mensagens_uma_resposta unique (pergunta_id),
  constraint chat_mensagens_texto check (length(texto) between 1 and 200000)
);
create index chat_mensagens_conversa on saas.chat_mensagens (conversa_id, id);
comment on table saas.chat_mensagens is
  'Perguntas (com o autor: a conta e o e-mail de trabalho) e respostas do modelo (ligadas à pergunta). mascarada_em: o texto foi trocado por causa de uma exclusão pela LGPD.';

-- Sem chave estrangeira para banco_central.pessoas, de propósito: a juntar_pessoas apaga o registro que sai, e a ligação
-- precisa sobreviver para a exclusão achar a mensagem (ela conhece os ids dos registros juntados).
create table saas.chat_mensagem_pessoas (
  mensagem_id  bigint not null references saas.chat_mensagens (id) on delete cascade,
  pessoa_id    bigint not null,
  primary key (mensagem_id, pessoa_id)
);
create index chat_mensagem_pessoas_pessoa on saas.chat_mensagem_pessoas (pessoa_id);
comment on table saas.chat_mensagem_pessoas is
  'As pessoas do banco central que as ferramentas devolveram em cada resposta. Serve para a exclusão pela LGPD achar as mensagens.';

create table saas.chat_uso (
  pergunta_id            bigint primary key references saas.chat_mensagens (id) on delete cascade,
  usuario                uuid not null,
  dia                    date not null,
  chave_hash             bytea not null,
  situacao               text not null default 'aberta',
  reserva_usd            numeric(8, 4) not null,
  custo_usd              numeric(12, 6),
  ferramentas            jsonb not null default '[]',
  tokens_entrada         bigint,
  tokens_cache_leitura   bigint,
  tokens_cache_escrita   bigint,
  tokens_saida           bigint,
  modelo                 text,
  stop_reason            text,
  aberta_em              timestamptz not null default now(),
  fechada_em             timestamptz,
  constraint chat_uso_situacao check (situacao in ('aberta', 'respondida', 'falhou')),
  constraint chat_uso_fechada check ((situacao = 'aberta') = (custo_usd is null) and (situacao = 'aberta') = (fechada_em is null)),
  constraint chat_uso_reserva check (reserva_usd >= 0 and reserva_usd <= 5),
  -- o teto também barra 'NaN', que o numeric aceita e que é maior que qualquer número
  constraint chat_uso_custo check (custo_usd >= 0 and custo_usd <= 100),
  constraint chat_uso_tokens check (coalesce(tokens_entrada, 0) >= 0 and coalesce(tokens_cache_leitura, 0) >= 0
                                    and coalesce(tokens_cache_escrita, 0) >= 0 and coalesce(tokens_saida, 0) >= 0),
  constraint chat_uso_ferramentas check (jsonb_typeof(ferramentas) = 'array'),
  constraint chat_uso_modelo check (modelo ~ '^[a-z0-9][a-z0-9._:-]{0,99}$'),
  constraint chat_uso_stop_reason check (stop_reason ~ '^[a-z_]{1,40}$')
);
create index chat_uso_pessoa_dia on saas.chat_uso (usuario, dia);
comment on table saas.chat_uso is
  'O registro de cada pergunta: quem, o dia em São Paulo, a reserva, o custo real, os tokens, o modelo que respondeu e as ferramentas chamadas (só nome, duração e se deu certo, nunca o que receberam ou devolveram). chave_hash: o sha256 da chave que a chat_abrir_pergunta devolve e a gravação exige; a chave em si não se guarda, porque todo membro lê esta tabela. Aberta = ainda sem custo: conta no limite pela reserva.';

-- 2. Acesso às tabelas -----------------------------------------------------------------------------------------------

do $$
declare t text; c text;
begin
  foreach t in array array['chat_config', 'chat_conversas', 'chat_mensagens', 'chat_mensagem_pessoas', 'chat_uso'] loop
    execute format('revoke all on table saas.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on table saas.%I to authenticated', t);
    execute format('alter table saas.%I enable row level security', t);
    execute format('alter table saas.%I force row level security', t);
    execute format('create policy membros_leem on saas.%I for select to authenticated using ((select saas.e_membro()))', t);
    -- a contagem estimada do PostgREST é calculada antes da regra por linha: sem estatística, chutar um valor não diz se
    -- ele existe (mesma defesa da saas_geo_1)
    for c in select a.attname from pg_catalog.pg_attribute a
              where a.attrelid = format('saas.%I', t)::regclass and a.attnum > 0 and not a.attisdropped loop
      execute format('alter table saas.%I alter column %I set statistics 0', t, c);
    end loop;
  end loop;
  for t in select s.relname from pg_catalog.pg_class s
            where s.relnamespace = 'saas'::regnamespace and s.relkind = 'S' and s.relname like 'chat\_%' loop
    execute format('revoke all on sequence saas.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;

-- 3. O esquema interno e a normalização do texto ---------------------------------------------------------------------

create schema saas_chat;
revoke all on schema saas_chat from public, anon, authenticated, service_role;
comment on schema saas_chat is
  'Peças internas do chat do Cockpit (MOT-539). Não expor na API. Só o papel chat_registro tem usage, e só executa chat_gravar_resposta e chat_gravar_falha. Função nova aqui leva revoke de public.';

create function saas_chat.texto_removido() returns text
language sql immutable set search_path = '' as $$
  select '[removido por pedido de exclusão]'::text;
$$;

-- Texto para comparar: sem acento, sem letra estilizada, sem caractere invisível, com ø, ł, ß e parecidas em letra comum, em minúsculas, e tudo o que não é letra
-- nem número vira um espaço. Assim "Fulána  APAGAR", "fulana-apagar" e "fulana.apagar@x.com" se comparam por palavra.
create function saas_chat.texto_norm(t text) returns text
language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(replace(replace(replace(translate(lower(regexp_replace(normalize(coalesce(t, ''), NFKD),
                 '[\u0300-\u036f\u00ad\u200b-\u200f\u2060\ufeff]', '', 'g')), 'øłđðı', 'olddi'),
                 'ß', 'ss'), 'æ', 'ae'), 'œ', 'oe'), '[^[:alnum:]]+', ' ', 'g'));
$$;

-- "jo%c3%a3o-silva" -> "joão-silva". O que não for UTF-8 válido volta como veio.
create function saas_chat.sem_pct(t text) returns text
language plpgsql immutable set search_path = '' as $$
begin
  if t is null or position('%' in t) = 0 then return t; end if;
  return convert_from(decode((select string_agg(case when m[1] ~ '^%[0-9A-Fa-f]{2}$' then substr(m[1], 2)
                                                     else encode(convert_to(m[1], 'UTF8'), 'hex') end, '' order by o)
                                from regexp_matches(t, '(%[0-9A-Fa-f]{2}|.)', 'g') with ordinality x(m, o)), 'hex'), 'UTF8');
exception when others then
  return t;
end $$;

-- As palavras que identificam alguém pelo nome: sem o que vem depois de vírgula, parêntese ou barra, sem preposição,
-- tratamento nem título.
create function saas_chat.palavras_do_nome(p_nome text) returns text[]
language sql immutable set search_path = '' as $$
  with cortes(corte, prefere) as (
    values (regexp_replace(coalesce(p_nome, ''), '\s*([,(|/]|\s[-–—]\s).*$', ''), 1), (coalesce(p_nome, ''), 2)),
  listas as (
    select c.prefere, array(select w.w from regexp_split_to_table(saas_chat.texto_norm(c.corte), ' ') with ordinality w(w, o)
                             where length(w.w) >= 2
                               and w.w <> all (array['de', 'da', 'do', 'das', 'dos', 'del', 'della', 'di', 'du', 'la', 'van', 'von', 'der', 'den',
                                                     'dr', 'dra', 'me', 'sr', 'sra', 'prof', 'profa', 'eng', 'mba', 'phd', 'msc', 'ma', 'jr', 'junior',
                                                     'filho', 'neto', 'sobrinho', 'ii', 'iii'])
                             order by w.o) as l
      from cortes c)
  select coalesce((select l from listas where cardinality(l) >= 2 order by prefere limit 1),
                  (select l from listas where cardinality(l) = 1 order by prefere limit 1), '{}'::text[]);
$$;

-- 4. A pergunta: a única escrita do membro ---------------------------------------------------------------------------

create function saas.chat_abrir_pergunta(p_conversa bigint, p_texto text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_texto text := btrim(coalesce(p_texto, ''), E' \t\r\n');
  v_dia date;
  v_limite numeric; v_reserva numeric; v_gasto numeric;
  v_conversa bigint; v_pergunta bigint; v_mascara boolean; v_agora timestamptz; v_chave uuid := gen_random_uuid();
begin
  if v_uid is null or not coalesce((select saas.e_membro()), false) then
    raise exception 'chat: só para membro do SaaS' using errcode = '42501';
  end if;
  if length(v_texto) not between 1 and 4000 then
    raise exception 'chat: a pergunta tem de ter de 1 a 4000 caracteres' using errcode = '22023';
  end if;
  -- a soma do dia precisa enxergar o que a pergunta anterior da mesma pessoa gravou antes de soltar a trava
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;

  -- a fila: uma pergunta de cada vez (o time é pequeno e isto dura milissegundos). Na linha da configuração, e não numa
  -- trava consultiva, porque trava consultiva qualquer papel do banco consegue segurar
  select c.limite_diario_usd, c.reserva_por_pergunta_usd into v_limite, v_reserva from saas.chat_config c for update;
  if not found then
    raise exception 'chat: falta a configuração do limite (saas.chat_config)' using errcode = '55000';
  end if;
  v_dia := (clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  select coalesce(sum(coalesce(u.custo_usd, u.reserva_usd)), 0) into v_gasto
    from saas.chat_uso u where u.usuario = v_uid and u.dia = v_dia;
  if v_gasto + v_reserva > v_limite then
    raise exception 'chat: limite de hoje atingido' using errcode = 'PT429',
      detail = jsonb_build_object('limite_usd', v_limite, 'gasto_hoje_usd', v_gasto)::text;
  end if;

  -- a mesma ordem de travas da exclusão (conversas, depois mensagens): ou a exclusão vê esta pergunta, ou esta pergunta
  -- já encontra a lápide
  lock table saas.chat_conversas in row exclusive mode;
  v_agora := clock_timestamp();
  v_mascara := banco_central.tem_lapide(banco_central.chaves_do_texto(v_texto));
  select lower(u.email) into v_email from auth.users u where u.id = v_uid;

  if p_conversa is null then
    insert into saas.chat_conversas (criada_por, titulo)
    values (v_uid, case when v_mascara then saas_chat.texto_removido()
                        else coalesce(nullif(btrim(left(regexp_replace(v_texto, '\s+', ' ', 'g'), 80)), ''), '(sem título)') end)
    returning id into v_conversa;
  else
    select c.id into v_conversa from saas.chat_conversas c where c.id = p_conversa and c.criada_por = v_uid;
    if not found then
      raise exception 'chat: conversa inexistente ou de outra pessoa' using errcode = '42501';
    end if;
  end if;

  insert into saas.chat_mensagens (conversa_id, papel, autor, autor_email, texto, criada_em, mascarada_em)
  values (v_conversa, 'pergunta', v_uid, v_email, case when v_mascara then saas_chat.texto_removido() else v_texto end,
          v_agora, case when v_mascara then v_agora end)
  returning id into v_pergunta;
  insert into saas.chat_uso (pergunta_id, chave_hash, usuario, dia, reserva_usd)
  values (v_pergunta, sha256(uuid_send(v_chave)), v_uid, v_dia, v_reserva);

  return jsonb_build_object('conversa', v_conversa, 'pergunta', v_pergunta, 'chave', v_chave, 'reserva_usd', v_reserva,
                            'gasto_hoje_usd', v_gasto, 'limite_usd', v_limite, 'mascarada', v_mascara);
end $$;
comment on function saas.chat_abrir_pergunta(bigint, text) is
  'Abre uma pergunta do chat do Cockpit para o membro logado (conversa nula = conversa nova; só quem criou continua uma conversa). Confere o limite do dia em São Paulo, contando a reserva das perguntas em andamento, grava a pergunta e a reserva e devolve os ids e a chave da pergunta, que a gravação exige. PT429 (HTTP 429) quando passaria do limite; 42501 para quem não é membro. mascarada = o texto cita o e-mail ou o perfil de alguém já excluído pela LGPD: quem chama não manda a pergunta ao modelo. MOT-539.';

-- 5. A gravação do uso: só o papel chat_registro ---------------------------------------------------------------------

-- Fecha o uso de uma pergunta aberta. A chave é a que a chat_abrir_pergunta devolveu a quem perguntou: a credencial do
-- chat_registro sozinha não fecha a pergunta de ninguém (os ids são em sequência) nem chega na trava das conversas. Devolve falso quando ela já estava fechada na mesma situação (repetição da
-- chamada): nada muda. Um uso fechado nunca é reescrito.
create function saas_chat.fechar_uso(p_pergunta bigint, p_chave uuid, p_situacao text, p_ferramentas jsonb, p_tokens_entrada bigint,
  p_tokens_cache_leitura bigint, p_tokens_cache_escrita bigint, p_tokens_saida bigint, p_custo_usd numeric, p_modelo text,
  p_stop_reason text) returns boolean
language plpgsql volatile set search_path = '' as $$
declare v_situacao text; v_ferramentas jsonb;
begin
  -- num isolamento mais alto, a consulta de depois da trava ainda veria o banco de antes da exclusão
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  select u.situacao into v_situacao from saas.chat_uso u
   where u.pergunta_id = p_pergunta and u.chave_hash = sha256(uuid_send(p_chave)) for update;
  if not found then
    raise exception 'chat: pergunta % inexistente ou chave errada', p_pergunta using errcode = '22023';
  end if;
  if v_situacao <> 'aberta' then
    if v_situacao = p_situacao then return false; end if;
    raise exception 'chat: pergunta % já fechada como %', p_pergunta, v_situacao using errcode = '55000';
  end if;
  if p_custo_usd is null then
    raise exception 'chat: falta o custo' using errcode = '22023';
  end if;
  -- só nome, duração e se deu certo: o que a ferramenta recebeu ou devolveu pode ter dado pessoal e é recusado
  v_ferramentas := coalesce(p_ferramentas, '[]'::jsonb);
  if jsonb_typeof(v_ferramentas) <> 'array' or jsonb_array_length(v_ferramentas) > 100
     or exists (select 1 from jsonb_array_elements(v_ferramentas) f
                 where case when jsonb_typeof(f) <> 'object' then true
                            else not coalesce((f - array['nome', 'duracao_ms', 'ok']) = '{}'::jsonb
                                              and jsonb_typeof(f -> 'nome') = 'string' and f ->> 'nome' ~ '^[a-z0-9_]{1,60}$'
                                              and jsonb_typeof(f -> 'duracao_ms') = 'number'
                                              and jsonb_typeof(f -> 'ok') = 'boolean', false) end) then
    raise exception 'chat: ferramentas fora do formato [{nome, duracao_ms, ok}]' using errcode = '22023';
  end if;
  begin
    update saas.chat_uso u
       set situacao = p_situacao, custo_usd = p_custo_usd, ferramentas = v_ferramentas,
           tokens_entrada = p_tokens_entrada, tokens_cache_leitura = p_tokens_cache_leitura,
           tokens_cache_escrita = p_tokens_cache_escrita, tokens_saida = p_tokens_saida,
           modelo = p_modelo, stop_reason = p_stop_reason, fechada_em = now()
     where u.pergunta_id = p_pergunta;
  exception when check_violation then
    -- o erro do Postgres traz a linha inteira, com o uuid de quem perguntou: quem grava não o recebe
    raise exception 'chat: custo, tokens, modelo ou stop_reason fora do formato' using errcode = '22023';
  end;
  return true;
end $$;

create function saas_chat.chat_gravar_resposta(p_pergunta bigint, p_chave uuid, p_texto text, p_pessoas bigint[], p_ferramentas jsonb,
  p_tokens_entrada bigint, p_tokens_cache_leitura bigint, p_tokens_cache_escrita bigint, p_tokens_saida bigint,
  p_custo_usd numeric, p_modelo text, p_stop_reason text) returns bigint
language plpgsql volatile security definer set search_path = '' as $$
declare v_resposta bigint; v_conversa bigint; v_mascara boolean; v_pessoas bigint[];
begin
  if p_texto is null or btrim(p_texto) = '' or length(p_texto) > 200000 then
    raise exception 'chat: a resposta tem de ter de 1 a 200000 caracteres; sem resposta, use a chat_gravar_falha' using errcode = '22023';
  end if;
  v_pessoas := array(select distinct x from unnest(p_pessoas) x where x is not null);
  if cardinality(v_pessoas) > 5000 then
    raise exception 'chat: no máximo 5000 pessoas por resposta' using errcode = '22023';
  end if;
  if not saas_chat.fechar_uso(p_pergunta, p_chave, 'respondida', p_ferramentas, p_tokens_entrada, p_tokens_cache_leitura,
                              p_tokens_cache_escrita, p_tokens_saida, p_custo_usd, p_modelo, p_stop_reason) then
    select m.id into v_resposta from saas.chat_mensagens m where m.pergunta_id = p_pergunta;
    return v_resposta;
  end if;
  -- A exclusão pela LGPD pode ter rodado entre a pergunta e a resposta. A resposta nasce mascarada se alguma mensagem da
  -- conversa (a pergunta inclusive) foi mascarada depois que a pergunta abriu, porque o modelo pode ter lido o texto de
  -- antes; se alguma pessoa que as ferramentas devolveram não existe mais no banco (inclusive por
  -- junção com outro registro: sai a mais, e a pergunta se refaz); ou se o texto traz o e-mail ou o perfil
  -- de quem tem lápide. Com a trava, na mesma ordem da exclusão, a exclusão ou já terminou ou verá esta linha.
  lock table saas.chat_conversas in row exclusive mode;
  select m.conversa_id, exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.mascarada_em >= m.criada_em)
    into v_conversa, v_mascara from saas.chat_mensagens m where m.id = p_pergunta;
  v_mascara := v_mascara
    or exists (select 1 from unnest(v_pessoas) x where not exists (select 1 from banco_central.pessoas p where p.id = x))
    or banco_central.tem_lapide(banco_central.chaves_do_texto(p_texto));
  insert into saas.chat_mensagens (conversa_id, papel, pergunta_id, texto, mascarada_em)
  values (v_conversa, 'resposta', p_pergunta, case when v_mascara then saas_chat.texto_removido() else p_texto end,
          case when v_mascara then clock_timestamp() end)
  returning id into v_resposta;
  if not v_mascara then
    insert into saas.chat_mensagem_pessoas (mensagem_id, pessoa_id) select v_resposta, x from unnest(v_pessoas) x;
  end if;
  return v_resposta;
end $$;
comment on function saas_chat.chat_gravar_resposta(bigint, uuid, text, bigint[], jsonb, bigint, bigint, bigint, bigint, numeric, text, text) is
  'Grava a resposta do modelo, as pessoas do banco que as ferramentas devolveram e o uso real, e fecha a pergunta. p_pessoas tem de trazer TODA pessoa devolvida ao modelo nesta pergunta: é por ela que a exclusão pela LGPD acha a resposta. Repetir a chamada não muda nada e devolve o mesmo id. Só o papel chat_registro executa. MOT-539.';

create function saas_chat.chat_gravar_falha(p_pergunta bigint, p_chave uuid, p_ferramentas jsonb, p_tokens_entrada bigint,
  p_tokens_cache_leitura bigint, p_tokens_cache_escrita bigint, p_tokens_saida bigint, p_custo_usd numeric, p_modelo text,
  p_stop_reason text) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform saas_chat.fechar_uso(p_pergunta, p_chave, 'falhou', p_ferramentas, p_tokens_entrada, p_tokens_cache_leitura,
                               p_tokens_cache_escrita, p_tokens_saida, p_custo_usd, p_modelo, p_stop_reason);
end $$;
comment on function saas_chat.chat_gravar_falha(bigint, uuid, jsonb, bigint, bigint, bigint, bigint, numeric, text, text) is
  'Fecha uma pergunta que ficou sem resposta (erro, recusa ou cancelamento), com o custo que ela teve, inclusive zero. Só o papel chat_registro executa. MOT-539.';

-- 6. A exclusão pela LGPD --------------------------------------------------------------------------------------------

-- Mascara o que cita a pessoa, em quatro voltas:
--   a. as respostas em que as ferramentas devolveram a pessoa, e toda mensagem com o nome (duas palavras quaisquer do nome,
--      juntas ou a até 3 palavras; ou uma delas a até 8 palavras do nome da empresa), o e-mail, o perfil do LinkedIn ou o
--      telefone;
--   b. nas conversas atingidas, também a mensagem que só tem uma palavra do nome;
--   c. nas mesmas conversas, a resposta posterior sem pessoa ligada (as ferramentas não devolveram ninguém, ou não houve
--      ferramenta): ela pode falar da pessoa sem o nome;
--   d. a resposta de cada pergunta mascarada.
-- O título é o começo da primeira pergunta, às vezes cortado no meio do nome: sai quando ela sai.
-- Devolve só contagens, e os ids para revisão manual: as mensagens que têm só uma palavra do nome e, nas conversas atingidas,
-- o que veio depois e ficou (pergunta sem o nome, resposta ligada só a outra pessoa).
-- p_nomes: o nome de hoje e os dos registros juntados. p_antigos: os que este registro já teve; o que não divide palavra
-- com nenhum de p_nomes (um cargo gravado no lugar do nome, por exemplo) só sai inteiro, e em partes vai para revisão.
create function saas_chat.mascarar_pessoa(p_ids bigint[], p_nomes text[], p_antigos text[], p_empresa text, p_emails text[], p_slugs text[],
                                          p_telefones text[]) returns jsonb
language plpgsql volatile set search_path = '' set lock_timeout = '10s' as $$
declare
  v_nome text; v_pal text[]; v_atual text[]; v_emp text; v_n text; v_s text; v_ini text; i int;
  v_fortes text[] := '{}';     -- só pelo nome
  v_chaves text[] := '{}';     -- e-mail e perfil
  v_fracas text[] := '{}';     -- palavras soltas do nome, de 3 letras ou mais
  v_todas text[] := '{}';      -- as mesmas, também as de 2
  v_tels text[] := '{}';
  r_nome text; r_chave text; r_tel text; r_fraca text; r_parte text;
  v_ids bigint[]; v_ligadas bigint[]; v_so_nome int; v_conv bigint[]; v_titulos int; v_revisar bigint[]; v_homonimos int;
begin
  -- num isolamento mais alto, a consulta de depois da trava ainda veria o banco de antes da exclusão
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  -- a mesma ordem de travas da pergunta e da gravação: nenhuma mensagem entra entre a busca e o fim da exclusão
  -- O prazo (10 s) existe porque uma sessão presa do chat_registro seguraria a exclusão, e com ela todo o chat.
  begin
    lock table saas.chat_conversas in share row exclusive mode;
    lock table saas.chat_mensagens in share row exclusive mode;
  exception when lock_not_available then
    raise exception 'chat: outra sessão segura as conversas há mais que o prazo; nada foi excluído' using errcode = '55P03',
      hint = 'Ache a sessão em pg_locks e pg_stat_activity, encerre com pg_terminate_backend e repita. Se for do chat_registro, tire o login dele antes.';
  end;

  v_emp := saas_chat.texto_norm(p_empresa);
  v_atual := array(select w from unnest(p_nomes) x, unnest(saas_chat.palavras_do_nome(x)) w);
  foreach v_nome in array coalesce(p_nomes, '{}') || coalesce(p_antigos, '{}') loop
    v_n := saas_chat.texto_norm(v_nome);
    if v_n = '' then continue; end if;
    if position(' ' in v_n) > 0 then v_fortes := v_fortes || v_n; end if;
    v_pal := saas_chat.palavras_do_nome(v_nome);
    -- para a revisão, também o que vem depois de vírgula, parêntese ou barra: "José (Zeca) Dias", "Prado, Zulmira"
    v_todas := v_todas || v_pal || saas_chat.palavras_do_nome(translate(v_nome, ',(|/-–—', '       '));
    if cardinality(v_pal) = 0 or (cardinality(v_atual) > 0 and not v_pal && v_atual) then continue; end if;
    v_fracas := v_fracas || array(select x from unnest(v_pal) x where length(x) >= 3);
    -- cada palavra com as que vêm depois dela no nome: na ordem (também coladas, "#FulanaApagar") e na ordem trocada
    for i in 1 .. cardinality(v_pal) - 1 loop
      v_s := '(' || array_to_string(v_pal[i + 1:], '|') || ')';
      v_fortes := v_fortes || (v_pal[i] || '( ([^ ]+ ){0,3})?' || v_s) || (v_s || '( [^ ]+)? ' || v_pal[i]);
    end loop;
  end loop;
  if length(v_emp) >= 3 and cardinality(v_fracas) > 0 then
    v_s := '(' || array_to_string(array(select distinct x from unnest(v_fracas) x), '|') || ')';
    v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp) || (v_emp || '( [^ ]+){0,8} ' || v_s);
  end if;
  foreach v_s in array coalesce(p_emails, '{}') loop
    v_n := saas_chat.texto_norm(v_s);
    if position(' ' in v_n) > 0 then v_chaves := v_chaves || v_n; end if;
  end loop;
  for v_s in select distinct z from unnest(coalesce(p_slugs, '{}')) x, lateral (values (x), (saas_chat.sem_pct(x))) y(z) loop
    v_n := saas_chat.texto_norm(v_s);
    if v_n = '' then continue; end if;
    v_chaves := v_chaves || ('in ' || v_n);
    -- fora do endereço, um perfil de uma palavra só ("mariana") seria um nome comum: só vale com número ou se
    -- junta uma palavra do nome com mais alguma coisa ("fulanaapagar")
    if position(' ' in v_n) > 0 or (length(v_n) >= 5 and v_n ~ '[0-9]')
       or exists (select 1 from unnest(v_fracas) f where length(v_n) >= length(f) + 3 and position(f in v_n) > 0) then
      v_chaves := v_chaves || v_n;
    end if;
  end loop;

  r_nome := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_fortes) x), '|'), '') || ')( |$)';
  r_chave := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_chaves) x), '|'), '') || ')( |$)';
  r_fraca := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_fracas) x), '|'), '') || ')( |$)';
  r_parte := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_todas) x), '|'), '') || ')( |$)';
  -- telefone: os 8 últimos dígitos, com até 3 sinais entre eles. Antes deles só pode vir o começo do próprio número, com ou
  -- sem 0, operadora e 55, para "pedido 4412345678" não valer pelo telefone 1234-5678 de outro DDD.
  foreach v_s in array coalesce(p_telefones, '{}') loop
    v_n := regexp_replace(coalesce(v_s, ''), '[^0-9]', '', 'g');
    if length(v_n) < 8 then continue; end if;
    v_ini := case when length(v_n) <= 9 then '([0-9]_[0-9]_)?' else '' end;   -- gravado sem o DDD: qualquer um
    for i in 1 .. length(v_n) - 8 loop
      v_ini := '(' || v_ini || substr(v_n, i, 1) || '_)?';
    end loop;
    v_tels := v_tels || replace('(5_5_)?(0_([0-9]_[0-9]_)?)?' || v_ini || array_to_string(regexp_split_to_array(right(v_n, 8), ''), '_'),
                                '_', '[^0-9[:alpha:]]{0,3}');
  end loop;
  r_tel := '(^|[^0-9])(' || nullif(array_to_string(array(select distinct x from unnest(v_tels) x), '|'), '') || ')($|[^0-9])';

  -- a. ligadas às ferramentas, por chave ou telefone, e pelo nome
  select coalesce(array_agg(m.id), '{}') into v_ligadas
    from saas.chat_mensagens m, lateral (select saas_chat.texto_norm(m.texto) n) t
   where m.mascarada_em is null
     and (exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id and mp.pessoa_id = any (p_ids))
          or coalesce(t.n ~ r_chave, false) or coalesce(m.texto ~ r_tel, false));
  select v_ligadas || coalesce(array_agg(m.id), '{}'), count(*) into v_ids, v_so_nome
    from saas.chat_mensagens m
   where m.mascarada_em is null and not m.id = any (v_ligadas) and coalesce(saas_chat.texto_norm(m.texto) ~ r_nome, false);
  -- b. nas conversas atingidas, as palavras soltas do nome
  v_conv := array(select distinct m.conversa_id from saas.chat_mensagens m where m.id = any (v_ids));
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.conversa_id = any (v_conv) and m.mascarada_em is null and not m.id = any (v_ids)
                             and coalesce(saas_chat.texto_norm(m.texto) ~ r_fraca, false));
  -- c. a resposta que veio depois, sem pessoa ligada: o modelo respondeu com o que já estava na conversa ("Ela se formou em...")
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.papel = 'resposta' and m.mascarada_em is null and not m.id = any (v_ids)
                             and not exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id)
                             and exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.id < m.id and o.id = any (v_ids)));
  -- d. a resposta de cada pergunta mascarada
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.pergunta_id = any (v_ids) and m.mascarada_em is null and not m.id = any (v_ids));

  update saas.chat_mensagens m set texto = saas_chat.texto_removido(), mascarada_em = clock_timestamp() where m.id = any (v_ids);
  update saas.chat_conversas c set titulo = saas_chat.texto_removido()
   where c.titulo <> saas_chat.texto_removido()
     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);
  get diagnostics v_titulos = row_count;
  delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);

  v_revisar := array(select m.id from saas.chat_mensagens m
                      where m.mascarada_em is null
                        and (coalesce(saas_chat.texto_norm(m.texto) ~ r_parte, false)
                             or exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.id < m.id and o.id = any (v_ids)))
                      order by m.id);
  select count(*) into v_homonimos from banco_central.pessoas o
   where not o.id = any (p_ids)
     and saas_chat.texto_norm(o.nome) = any (array(select saas_chat.texto_norm(x) from unnest(p_nomes || p_antigos) x where btrim(coalesce(x, '')) ~ '\s'));

  return jsonb_build_object(
    'contagens', jsonb_build_object('chat_mensagens', cardinality(v_ids), 'chat_mensagens_so_pelo_nome', v_so_nome,
                                    'chat_titulos', v_titulos, 'chat_pessoas_com_o_mesmo_nome', v_homonimos),
    'revisar', to_jsonb(v_revisar));
end $$;
comment on function saas_chat.mascarar_pessoa(bigint[], text[], text[], text, text[], text[], text[]) is
  'O passo do chat na exclusão pela LGPD: troca por "[removido por pedido de exclusão]" toda mensagem e todo título que cita a pessoa. Só a banco_central.apagar_pessoa_lgpd chama. Devolve contagens e ids, nunca o texto. MOT-539.';

-- O passo entra no texto que está no banco (conferido pelo md5 lá em cima); cada trecho tem de aparecer uma vez só.
create function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'saas_chat_1: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

select pg_temp.trocar_trecho('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure, array[
  [$v$  n jsonb := '{}'::jsonb; k int; v_cit jsonb;
begin
$v$,
   $n$  n jsonb := '{}'::jsonb; k int; v_cit jsonb;
  v_chat jsonb;            -- o que saiu das conversas do chat do Cockpit
begin
$n$],
  [$v$  -- 8. Apaga de vez, na ordem das chaves (as tabelas do outbound não são em cascata).
$v$,
   $n$  -- 7b. Conversas do chat do Cockpit (MOT-539), enquanto o nome, os telefones e a auditoria ainda existem: mascara as
  --     mensagens e os títulos que citam a pessoa, com os nomes de hoje, os antigos e os dos registros juntados.
  v_chat := saas_chat.mascarar_pessoa(v_ids,
    vp.nome || array(select distinct v.x from auditoria a, lateral (values (a.antes ->> 'nome'), (a.depois ->> 'nome')) v(x)
                      where a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]) and a.chave ->> 'id' <> vp.id::text and v.x is not null),
    array(select distinct v.x from auditoria a, lateral (values (a.antes ->> 'nome'), (a.depois ->> 'nome')) v(x)
           where a.tabela = 'pessoas' and a.chave ->> 'id' = vp.id::text and v.x is not null),
    v_emp_nome, v_emails, v_slugs,
    array(select valor from contatos where pessoa_id = vp.id and tipo = 'telefone' and status is distinct from 'work_hq'
          union select v.l ->> 'valor' from auditoria a, lateral (values (a.antes), (a.depois)) v(l)
           where a.tabela = 'contatos' and v.l ->> 'pessoa_id' = any(v_ids::text[]) and v.l ->> 'tipo' = 'telefone'
             and v.l ->> 'status' is distinct from 'work_hq' and v.l ->> 'valor' is not null));
  n := n || (v_chat -> 'contagens');

  -- 8. Apaga de vez, na ordem das chaves (as tabelas do outbound não são em cascata).
$n$],
  [$v$  v_cit := citacoes_da_pessoa(vp.nome, v_lap, v_slugs);
$v$,
   $n$  v_cit := citacoes_da_pessoa(vp.nome, v_lap, v_slugs);
  if jsonb_array_length(v_chat -> 'revisar') > 0 then
    v_cit := v_cit || jsonb_build_object('chat_mensagens_a_conferir',
                        jsonb_build_object('quantidade', jsonb_array_length(v_chat -> 'revisar'),
                                           'ids', v_chat -> 'revisar'));   -- todos: a lista cortada esconderia a citação real
  end if;
$n$]]);

do $$
begin
  execute format('comment on function banco_central.apagar_pessoa_lgpd(bigint, text, text, bigint[]) is %L',
    obj_description('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure, 'pg_proc')
    || ' Desde a saas_chat_1 (MOT-539), também mascara as mensagens e os títulos do chat do Cockpit que citam a pessoa, inclusive quando o nome é também de outra gente.');
end $$;

-- 7. O papel chat_registro e o acesso às funções ---------------------------------------------------------------------

-- Nasce sem login e sem senha. Na aplicação, com o Felipe, o login entra com a senha já em SCRAM (nunca em texto: o banco
-- registra comando DDL no log). O passo a passo está na PR.
create role chat_registro nologin noinherit connection limit 20;
-- Os dois prazos são só o valor inicial: quem tem a credencial pode mudá-los, na sessão e no próprio
-- papel (alter role), e também trocar a própria senha. Não contam como controle. Depois de um vazamento: nologin, encerrar as
-- sessões, alter role chat_registro reset all, alter role chat_registro in database postgres reset all (o primeiro não tira o
-- que foi gravado por banco, e esse vence), conferir na pg_db_role_setting, repor os dois prazos e só então a senha nova.
alter role chat_registro set statement_timeout = '15s';
alter role chat_registro set idle_in_transaction_session_timeout = '15s';

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p where p.pronamespace = 'saas_chat'::regnamespace loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;
revoke all on function saas.chat_abrir_pergunta(bigint, text) from public, anon, authenticated, service_role;
revoke all on function banco_central.apagar_pessoa_lgpd(bigint, text, text, bigint[]) from public, anon, authenticated, service_role;

grant execute on function saas.chat_abrir_pergunta(bigint, text) to authenticated;
grant usage on schema saas_chat to chat_registro;
grant execute on function saas_chat.chat_gravar_resposta(bigint, uuid, text, bigint[], jsonb, bigint, bigint, bigint, bigint, numeric, text, text) to chat_registro;
grant execute on function saas_chat.chat_gravar_falha(bigint, uuid, jsonb, bigint, bigint, bigint, bigint, numeric, text, text) to chat_registro;
