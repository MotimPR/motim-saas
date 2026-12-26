-- Chat do Cockpit, PR 4: o chat lê o HubSpot (MOT-563, filho do MOT-497, épico MOT-212).
-- Nome no Supabase: cockpit_10_conferir_contatos_do_hubspot. Vem depois da saas_chat_1, da cockpit_4 e da lgpd_1.
--
-- O que cria: uma função, cockpit.conferir_contatos_do_hubspot(pergunta, contatos). Nenhuma tabela, visão, política ou
-- grant de tabela. Não escreve nada. Não muda nenhuma função que já existe (nem do banco_central, nem do saas_chat, nem a
-- cockpit.pessoas_bloqueadas()).
--
-- Para que serve: a edge function cockpit-chat lê tarefas no HubSpot e, antes de mandar qualquer coisa ao modelo,
-- pergunta aqui, de cada contato dessas tarefas, uma de três coisas:
--   pode        o contato é uma pessoa do banco e não está bloqueado: volta a pessoa (id, nome, cargo e empresa DO BANCO)
--   bloqueada   o contato não pode aparecer, nem em contagem. Sem dizer o motivo
--   sem_par     o contato não é ninguém do banco (ou casa com mais de uma pessoa): só conta, sem dado nenhum
-- A function manda só o id do contato no HubSpot, os e-mails e os endereços de LinkedIn dele, e se o HubSpot o bloqueia
-- (bloqueado: verdadeiro ou falso, sempre presente). A normalização e o hash da lápide são feitos aqui, no banco: o
-- segredo da lápide não sai daqui, e o nome nunca vem do HubSpot.
--
-- Quando o contato é BLOQUEADO (qualquer um destes; na dúvida, bloqueia):
--   1. casa com uma pessoa de cockpit.pessoas_bloqueadas() (opt-out, exclusão marcada, bloqueio no histórico, "não
--      quero"). Basta UMA das pessoas com que ele casa estar lá;
--   2. uma chave dele tem lápide da exclusão pela LGPD (hubspot:<id>, email:<endereço>, linkedin:<slug>), nas duas
--      versões do hash;
--   3. uma chave dele está no histórico de abordagens com bloqueio (banco_central.historico_contatos), mesmo sem pessoa
--      no banco;
--   4. uma chave dele é a chave de contato de uma inscrição com resposta "não quero", mesmo sem pessoa ligada;
--   5. veio um endereço de LinkedIn que não é um perfil (/in/<slug>): não dá para conferir a lápide por ele. O slug só
--      tem letra, número, hífen e sublinhado, e a letra com acento ou o símbolo vêm codificados. Com outra coisa
--      (ponto, vírgula, letra comum codificada, um endereço no lugar do nome, caractere invisível) ele não é de
--      ninguém: não casa com nada e bloqueia;
--   6. a function o mandou como bloqueado no HubSpot;
--   7. tem algo em comum com OUTRO contato da mesma chamada, bloqueado por um dos motivos acima: é o outro cadastro da
--      mesma pessoa no HubSpot. Basta UMA pessoa do banco com que os dois casam, ou UMA chave igual nos dois (e-mail ou
--      perfil), mesmo que ela não seja de ninguém do banco. Vale um nível só: o contato bloqueado por este motivo não
--      bloqueia um terceiro. Só enxerga os contatos da mesma chamada: por isso a function manda todos de uma vez, com
--      os que já leu na mesma pergunta, e não lê quando eles não cabem numa chamada.
--
-- O endereço dobrado: o HubSpot guarda muitos perfis como https://www.linkedin.com/in/http://www.linkedin.com/in/<slug>.
-- Vale o endereço de dentro, tanto no contato quanto no perfil gravado da pessoa.
--
-- Como casa com a pessoa do banco, só por chave forte (as mesmas da banco_central.v_historico_pessoa): o id do HubSpot
-- (gravado na pessoa, ou na chave hubspot:<id>), um e-mail (de contatos ou da chave da pessoa) e o perfil do LinkedIn (a
-- chave, também a linkedin_md5: do perfil com símbolo, ou o perfil gravado de quem tem outra chave).
-- Nome e empresa não casam ninguém. Limites conhecidos: a inscrição sem pessoa cuja chave de contato é
-- nome:<nome>|<empresa> não bloqueia por aqui (ressalva A1 da cockpit_4); e a pessoa de chave linkedin: cujo perfil
-- gravado é OUTRO perfil só casa pela chave (ler o perfil gravado de todas as pessoas a cada pergunta não cabe no tempo).
--
-- A lápide (ressalva A2 da cockpit_4): a banco_central.tem_lapide refaz o HMAC, e relê o segredo, a cada lápide da
-- tabela. Com centenas de lápides e centenas de contatos isso não cabe numa pergunta. Aqui o hash de cada contato é
-- calculado UMA vez, com as mesmas funções (chaves_lapide e hashes_lapide), e comparado com a tabela. O ensaio prova que
-- a resposta é igual à da tem_lapide e à da lapide_contem. Sem lápide nenhuma, o segredo nem é lido. Se o segredo
-- faltar, a chamada inteira dá erro (e a ferramenta do chat diz que não leu): nunca responde "sem lápide" por engano.
-- A banco_central.lapide_contem continua sem execute para papel de fora.
--
-- O tempo com muitos contatos: cada passo é calculado UMA vez, para todos os contatos juntos (as CTE são materialized, e a
-- "par" agrega por contato). Sem isso o Postgres embute a conta dos bloqueados na leitura de cada contato e a refaz a cada
-- um deles. O ensaio confere no plano da consulta, com massa do tamanho da produção, que cada passo é calculado uma vez, que
-- nenhum é relido por contato e que nenhuma tabela é varrida inteira mais de uma vez.
--
-- Acesso: só a conta logada (authenticated), e só quem é membro (saas.e_membro()). E só com uma pergunta do chat aberta
-- há menos de 3 minutos, de quem chama e não mascarada: fora de uma pergunta em andamento a função devolve zero linhas.
-- A pergunta dura até 125 s na function (110 s de prazo e 15 s da gravação); sem os 3 minutos, a pergunta que ninguém
-- fechou serviria para sempre. Até 1.000 contatos por chamada. O que sobra de risco: um membro, com o próprio login e uma
-- pergunta aberta, consegue perguntar se um e-mail está bloqueado (sem o motivo), por 3 minutos a cada pergunta. Cada
-- pergunta aberta gasta a reserva do limite diário dele e fica no registro.

do $$
begin
  if to_regprocedure('saas.chat_abrir_pergunta(bigint,text)') is null or to_regclass('saas.chat_mensagens') is null
     or to_regclass('saas.chat_uso') is null then
    raise exception 'cockpit_10: aplique antes a saas_chat_1_historico_e_registro';
  end if;
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null then
    raise exception 'cockpit_10: aplique antes a cockpit_4_fila_ajustes';
  end if;
  if to_regprocedure('banco_central.chaves_lapide(text,text[],text,text,text[])') is null
     or to_regprocedure('banco_central.hashes_lapide(text[])') is null then
    raise exception 'cockpit_10: faltam as funções da lápide (lgpd_1_apagar_pessoa)';
  end if;
  -- a pessoas_bloqueadas() é security invoker, sem execute para papel de fora: só o dono dela a chama
  if (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure)
     is distinct from current_user then
    raise exception 'cockpit_10: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;
  end if;
  -- as tabelas do chat têm RLS forçada
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'cockpit_10: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('cockpit.conferir_contatos_do_hubspot(bigint,jsonb)') is not null then
    raise exception 'cockpit_10: já aplicada';
  end if;
end $$;

create function cockpit.conferir_contatos_do_hubspot(p_pergunta bigint, p_contatos jsonb)
returns table (conferencia jsonb)
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $f$
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;
  -- só dentro de uma pergunta em andamento: aberta há menos de 3 minutos, de quem chama e não mascarada
  perform 1
     from saas.chat_mensagens m
     join saas.chat_uso u on u.pergunta_id = m.id
    where m.id = p_pergunta and m.autor = auth.uid() and m.mascarada_em is null and u.situacao = 'aberta'
      and u.aberta_em > now() - interval '3 minutes';
  if not found then
    return;
  end if;

  -- o formato: [{"id": "<só dígitos>", "emails": [texto, ...], "linkedin": [texto, ...], "bloqueado": true|false}],
  -- sem id repetido. O "bloqueado" é obrigatório: pedido sem ele não é lido como "não bloqueado"
  if p_contatos is null or jsonb_typeof(p_contatos) <> 'array' or jsonb_array_length(p_contatos) > 1000 then
    raise exception 'contatos do HubSpot: mande uma lista de até 1000 contatos' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_array_elements(p_contatos) c
              where case when jsonb_typeof(c) <> 'object' then true
                         when (c - array['id', 'emails', 'linkedin', 'bloqueado']) <> '{}'::jsonb then true
                         when jsonb_typeof(c -> 'bloqueado') is distinct from 'boolean' then true
                         when jsonb_typeof(c -> 'id') is distinct from 'string' or (c ->> 'id') !~ '^[0-9]{1,20}$' then true
                         when jsonb_typeof(c -> 'emails') is distinct from 'array'
                           or jsonb_typeof(c -> 'linkedin') is distinct from 'array' then true
                         when jsonb_array_length(c -> 'emails') > 50 or jsonb_array_length(c -> 'linkedin') > 10 then true
                         else exists (select 1 from jsonb_array_elements((c -> 'emails') || (c -> 'linkedin')) v
                                       where jsonb_typeof(v) <> 'string' or length(v #>> '{}') > 500)
                    end)
     or (select count(distinct c ->> 'id') from jsonb_array_elements(p_contatos) c) <> jsonb_array_length(p_contatos) then
    raise exception 'contatos do HubSpot: fora do formato [{id, emails, linkedin, bloqueado}]' using errcode = '22023';
  end if;

  -- uma consulta só: tudo é lido na mesma foto do banco
  return query
  with c as materialized (  -- cada contato, já com as chaves no formato do banco
    select o.n, o.c ->> 'id' id, (o.c -> 'bloqueado')::boolean bloqueado, x.emails, y.slugs, y.sem_perfil,
           banco_central.chaves_lapide(null, x.emails, null, o.c ->> 'id',
                                       array(select 'linkedin:' || s from unnest(y.slugs) s)) chaves
    from jsonb_array_elements(p_contatos) with ordinality o(c, n)
    cross join lateral (
      select array(select distinct banco_central.email_lapide(v #>> '{}') from jsonb_array_elements(o.c -> 'emails') v
                    where banco_central.email_lapide(v #>> '{}') like '%_@_%') emails) x
    cross join lateral (
      select coalesce(array_agg(distinct s.slug) filter (where s.perfil), '{}') slugs,
             -- endereço que não é um perfil (/in/<slug>): não dá para conferir a lápide por ele
             coalesce(bool_or(not s.perfil), false) sem_perfil
      from (select z.slug,
                   -- o slug_pct codifica tudo o que não é letra, número ou _ . ~ -: %00 a %7f é símbolo ou letra comum
                   -- codificada, que perfil não tem (é o que sobra de um endereço no lugar do nome: http%3a)
                   coalesce(z.slug ~ '^([a-z0-9_-]|%[89a-f][0-9a-f])+$'
                            -- os invisíveis. O de juntar emoji (%e2%80%8d) existe em perfil de verdade: só não vale no fim
                            and z.slug !~ '%c2%([89]|a[0d])|%e2%80%(8[0-9abef]|a[89a-f]|8[cd]$)|%e2%81%(9f|a)|%e3%80%80|%ef%bb%bf', false) perfil
              from (select banco_central.slug_pct(substring(regexp_replace(v #>> '{}', '^.*/in/(https?:)', '\1', 'i')
                                                            from '(?i)/in/([^/?#[:space:]]+)')) slug
                      from jsonb_array_elements(o.c -> 'linkedin') v where btrim(v #>> '{}') <> '') z) s) y),
  c_email as (select c.n, e.email from c cross join lateral unnest(c.emails) e(email)),
  c_perfil as (select c.n, 'linkedin:' || s.slug chave, s.slug from c cross join lateral unnest(c.slugs) s(slug)),
  c_chave as (select c.n, k.chave from c cross join lateral unnest(c.chaves) k(chave)),
  casou as materialized (  -- com que pessoa do banco o contato casa, e por qual chave
    select c.n, p.id pessoa_id, 'hubspot_id'::text por
      from c join banco_central.pessoas p on btrim(p.hubspot_id) = c.id
    union
    -- pessoa cuja chave é o próprio id do HubSpot, ou o perfil com símbolo (linkedin_md5:), no formato do banco
    select k.n, p.id, case when k.chave like 'hubspot:%' then 'hubspot_id' else 'linkedin' end
      from c_chave k join banco_central.pessoas p on p.chave = k.chave
     where k.chave like 'hubspot:%' or k.chave like 'linkedin_md5:%'
    union
    select e.n, ct.pessoa_id, 'email'
      from c_email e join banco_central.contatos ct on lower(btrim(ct.valor)) = e.email
     where ct.tipo = 'email' and ct.pessoa_id is not null
    union
    select e.n, p.id, 'email'
      from c_email e join banco_central.pessoas p on lower(btrim(substr(p.chave, 7))) = e.email
     where p.chave like 'email:%'
    union
    select s.n, p.id, 'linkedin'
      from c_perfil s join banco_central.pessoas p on p.chave = s.chave
    union
    -- pessoa cuja chave não é o perfil: casa pelo perfil gravado
    select s.n, p.id, 'linkedin'
      from c_perfil s
      join banco_central.pessoas p
        on banco_central.slug_pct(substring(regexp_replace(p.linkedin_url, '^.*/in/(https?:)', '\1', 'i')
                                            from '(?i)/in/([^/?#[:space:]]+)')) = s.slug
     where p.chave not like 'linkedin:%' and p.linkedin_url ~* '/in/'),
  bloqueadas as materialized (select b.pessoa_id from cockpit.pessoas_bloqueadas() b where b.pessoa_id is not null),
  hashes as materialized (  -- o hash das chaves, uma vez por contato; sem lápide nenhuma, nem lê o segredo
    select c.n, banco_central.hashes_lapide(c.chaves) v1,
           array(select encode(sha256(convert_to(k, 'UTF8')), 'hex') from unnest(c.chaves) k) v0
    from c
    where exists (select 1 from banco_central.lapides)),
  direto as materialized (  -- os contatos bloqueados por um motivo deles mesmos (1 a 6)
    select c.n from c where c.bloqueado
    union
    select c.n from c where c.sem_perfil
    union
    select k.n from casou k where exists (select 1 from bloqueadas b where b.pessoa_id = k.pessoa_id)
    union
    select h.n from hashes h cross join lateral unnest(h.v1) x(hash)
      join banco_central.lapides l on l.versao_hash = 1 and l.chave_hash = x.hash
    union
    select h.n from hashes h cross join lateral unnest(h.v0) x(hash)
      join banco_central.lapides l on l.versao_hash = 0 and l.chave_hash = x.hash
    union
    select c.n from c join banco_central.historico_contatos hc on hc.hubspot_id = c.id where hc.bloqueio is not null
    union
    select e.n from c_email e join banco_central.historico_contatos hc on hc.emails @> array[e.email]
     where hc.bloqueio is not null
    union
    select s.n from c_perfil s join banco_central.historico_contatos hc on hc.chave_linkedin = s.chave
     where hc.bloqueio is not null
    union
    select k.n from c_chave k
      join banco_central.inscricoes i on i.chave_contato = k.chave
      join banco_central.v_respostas r on r.inscricao_id = i.id
     where r.excluido_em is null and r.interesse = 'nao'),
  fora as materialized (  -- os contatos que não podem aparecer: os diretos e o outro cadastro da mesma pessoa (motivo 7)
    select d.n from direto d
    union
    select k.n from casou k where k.pessoa_id in (select k1.pessoa_id from direto d1 join casou k1 on k1.n = d1.n)
    union
    -- a chave em comum, mesmo que ela não seja de ninguém do banco
    select k.n from c_chave k where k.chave in (select k1.chave from direto d1 join c_chave k1 on k1.n = d1.n)),
  par as materialized (  -- por contato, uma vez: quantas pessoas e por quais chaves casou
    select k.n, count(distinct k.pessoa_id) pessoas, min(k.pessoa_id) pessoa_id, bool_or(k.por = 'hubspot_id') por_hubspot,
           bool_or(k.por = 'email') por_email, bool_or(k.por = 'linkedin') por_linkedin
      from casou k group by k.n),
  visto as materialized (  -- cada contato: bloqueado ou não, e com quem casou
    select c.n, c.id, f.n is not null bloqueado, coalesce(q.pessoas, 0) pessoas, q.pessoa_id, q.por_hubspot, q.por_email, q.por_linkedin
      from c left join par q on q.n = c.n left join fora f on f.n = c.n)
  select jsonb_build_object(
    'contatos', coalesce(jsonb_agg(
      case when v.bloqueado then jsonb_build_object('id', v.id, 'situacao', 'bloqueada')
           when v.pessoas = 1 then jsonb_build_object('id', v.id, 'situacao', 'pode', 'pessoa', jsonb_build_object(
             'id', p.id,
             'nome', coalesce(nullif(left(btrim(p.nome), 200), ''), 'sem nome'),
             'cargo', nullif(left(btrim(p.cargo), 200), ''),
             'empresa', nullif(left(btrim(e.nome), 200), '')))
           -- mais de uma pessoa: não dá para dizer quem é, então não mostra ninguém
           else jsonb_build_object('id', v.id, 'situacao', 'sem_par')
      end order by v.n), '[]'::jsonb),
    -- só contagens, para o log da function conferir o casamento; o contato bloqueado não entra em nenhuma
    'casamento', jsonb_build_object(
      'por_hubspot_id', count(*) filter (where not v.bloqueado and v.pessoas = 1 and v.por_hubspot),
      'por_email_e_linkedin', count(*) filter (where not v.bloqueado and v.pessoas = 1 and not v.por_hubspot and v.por_email and v.por_linkedin),
      'por_email', count(*) filter (where not v.bloqueado and v.pessoas = 1 and not v.por_hubspot and v.por_email and not v.por_linkedin),
      'por_linkedin', count(*) filter (where not v.bloqueado and v.pessoas = 1 and not v.por_hubspot and not v.por_email and v.por_linkedin),
      'sem_par', count(*) filter (where not v.bloqueado and v.pessoas = 0),
      'mais_de_uma_pessoa', count(*) filter (where not v.bloqueado and v.pessoas > 1)))
  from visto v
  left join banco_central.pessoas p on p.id = v.pessoa_id and v.pessoas = 1 and not v.bloqueado
  left join banco_central.empresas e on e.id = p.empresa_id;
end;
$f$;

comment on function cockpit.conferir_contatos_do_hubspot(bigint, jsonb) is
  'Filtro de LGPD das ferramentas do chat do Cockpit que leem o HubSpot (MOT-563). Recebe o id de uma pergunta aberta de quem chama e até 1.000 contatos do HubSpot ([{id, emails, linkedin, bloqueado}]) e devolve, de cada um: pode (com a pessoa do banco: id, nome, cargo e empresa), bloqueada (sem o motivo) ou sem_par; e as contagens do casamento. Bloqueia o contato que casa com alguém de cockpit.pessoas_bloqueadas(), o que tem lápide (as duas versões do hash), o que está no histórico com bloqueio, o da inscrição com "não quero", o que traz endereço de LinkedIn que não é um perfil, o que a function manda como bloqueado no HubSpot e o que tem uma pessoa, um e-mail ou um perfil em comum com outro contato bloqueado da mesma chamada (o outro cadastro da mesma pessoa). Casa só por chave forte: id do HubSpot, e-mail e perfil. Zero linhas para quem não é membro e fora de uma pergunta de quem chama, aberta há menos de 3 minutos. Não escreve nada.';

-- Acesso: só a conta logada, e a função confere o membro e a pergunta. A service_role fica de fora, como na cockpit_1.
revoke all on function cockpit.conferir_contatos_do_hubspot(bigint, jsonb) from public, anon, authenticated, service_role;
grant execute on function cockpit.conferir_contatos_do_hubspot(bigint, jsonb) to authenticated;
