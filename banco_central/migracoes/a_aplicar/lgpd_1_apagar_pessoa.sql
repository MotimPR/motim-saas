-- Migração lgpd_1_apagar_pessoa (MOT-292). A aplicar depois da revisão e do OK do growth.
--
-- Exclusão de pessoa por LGPD no banco central. Desenho: vault, Outbound e Vendas/Cockpit
-- de pré-vendas/Repositório de dados - modelo das tabelas do outbound.md, seção 10, com as
-- decisões do growth de 26/11/2026:
--   1. A lápide guarda um hash por chave da pessoa: perfil do LinkedIn (o formato de
--      pessoas.chave), cada e-mail, id do Apollo, id do HubSpot e cada registro do histórico
--      de abordagens. Nunca o dado.
--   2. Toda carga respeita a lápide por uma trava no banco: pessoas, contatos e
--      historico_contatos recusam linha com lápide. A carga para com aviso, sem mostrar o
--      dado, e quem carregou tira a pessoa do lote. A carga do histórico continua pulando a
--      linha e contando, antes de chegar na trava.
--   3. No histórico de 2023 a 2026, a linha da pessoa fica só com o bloqueio
--      (eliminacao_lgpd): saem perfil, e-mails, ids, empresa e as datas de abordagem.
--   4. A função não tem acesso para nenhum papel de fora. Só a sessão do repositório chama,
--      caso a caso, com o OK do growth.
--
-- Trava de ordem: precisa do histórico de abordagens (historico_1 e historico_2) aplicado.

do $$
begin
  if to_regclass('banco_central.historico_contatos') is null
     or to_regprocedure('banco_central.carga_abordagens_historicas(jsonb,bigint,text)') is null
     or position('''hubspot''' in pg_get_functiondef('banco_central.carga_abordagens_historicas(jsonb,bigint,text)'::regprocedure)) = 0 then
    raise exception 'lgpd_1: aplique antes historico_1_abordagens_historicas e historico_2_optout_hubspot';
  end if;
  if to_regprocedure('banco_central.apagar_pessoa_lgpd(bigint,text,text)') is not null then
    raise exception 'lgpd_1: já aplicada';
  end if;
end $$;

-- 1. Chaves e hash da lápide ------------------------------------------------------------

create function banco_central.hash_lapide(p text)
returns text language sql immutable set search_path = pg_catalog as $$
  select case when nullif(btrim(p), '') is null then null
              else encode(sha256(convert_to(p, 'UTF8')), 'hex') end;
$$;
comment on function banco_central.hash_lapide(text) is 'Hash (sha256, hexadecimal) de uma chave da lápide. A chave já vem no formato canônico (ver chaves_lapide).';

-- Formato canônico, igual ao que o histórico já usava:
--   linkedin:<slug>   o mesmo texto de pessoas.chave e de historico_contatos.chave_linkedin
--   email:<endereço>  minúsculas, sem espaço
--   apollo:<id>, hubspot:<id>
--   historico:<fonte>:<id na fonte>  um registro do histórico de abordagens
create function banco_central.chaves_lapide(p_chave text, p_emails text[], p_apollo text, p_hubspot text,
                                            p_extra text[] default '{}')
returns text[] language sql immutable set search_path = pg_catalog as $$
  select coalesce(array_agg(distinct k order by k) filter (where k is not null), '{}')
  from (
    select case when p_chave ilike 'email:%' then 'email:' || lower(btrim(substr(p_chave, 7)))
                else nullif(btrim(p_chave), '') end as k
    union all
    select 'email:' || lower(btrim(e)) from unnest(coalesce(p_emails, '{}')) e where nullif(btrim(e), '') is not null
    union all
    select 'apollo:' || btrim(p_apollo) where nullif(btrim(p_apollo), '') is not null
    union all
    select 'hubspot:' || btrim(p_hubspot) where nullif(btrim(p_hubspot), '') is not null
    union all
    select btrim(x) from unnest(coalesce(p_extra, '{}')) x where nullif(btrim(x), '') is not null
  ) s;
$$;
comment on function banco_central.chaves_lapide(text, text[], text, text, text[]) is 'Monta as chaves da lápide no formato canônico: o perfil como em pessoas.chave, email:<endereço em minúsculas>, apollo:<id>, hubspot:<id> e as chaves extras (historico:<fonte>:<id>).';

create function banco_central.tem_lapide(p_chaves text[])
returns boolean language sql stable security definer set search_path = pg_catalog as $$
  select exists (select 1 from banco_central.lapides l
                  where l.chave_hash in (select banco_central.hash_lapide(k) from unnest(p_chaves) k));
$$;
comment on function banco_central.tem_lapide(text[]) is 'Diz se alguma das chaves (formato de chaves_lapide) tem lápide. Não devolve qual.';

-- 2. A trava: nenhuma carga recria pessoa, e-mail ou histórico de quem tem lápide ---------

create function banco_central.fn_barra_lapide()
returns trigger language plpgsql security definer set search_path = pg_catalog as $$
declare v text[];
begin
  if tg_table_name = 'pessoas' then
    v := banco_central.chaves_lapide(new.chave, null, new.apollo_id, new.hubspot_id,
           case when new.linkedin_url ~ '/in/'
                then array['linkedin:' || banco_central.slug_pct(substring(new.linkedin_url from '/in/([^/?#[:space:]]+)'))]
                else '{}' end);
  elsif tg_table_name = 'contatos' then
    if new.tipo is distinct from 'email' then return new; end if;
    v := banco_central.chaves_lapide(null, array[new.valor], null, null);
  elsif tg_table_name = 'historico_contatos' then
    v := banco_central.chaves_lapide(new.chave_linkedin, new.emails, new.apollo_id, new.hubspot_id,
           array['historico:' || new.fonte || ':' || btrim(new.id_na_fonte)]);
  else
    return new;
  end if;
  if banco_central.tem_lapide(v) then
    raise exception 'Lápide: a pessoa foi excluída por LGPD e não pode voltar ao banco (tabela %). Tire a pessoa do lote e carregue de novo.', tg_table_name
      using errcode = 'check_violation';
  end if;
  return new;
end $$;
comment on function banco_central.fn_barra_lapide() is 'Trava da lápide (MOT-292): recusa criar ou mudar para uma chave com lápide em pessoas, contatos (e-mail) e historico_contatos. A mensagem não mostra o dado.';

create trigger a_lapide before insert or update of chave, linkedin_url, apollo_id, hubspot_id
  on banco_central.pessoas for each row execute function banco_central.fn_barra_lapide();
create trigger a_lapide before insert or update of tipo, valor
  on banco_central.contatos for each row execute function banco_central.fn_barra_lapide();
create trigger a_lapide before insert or update of chave_linkedin, emails, apollo_id, hubspot_id, fonte, id_na_fonte
  on banco_central.historico_contatos for each row execute function banco_central.fn_barra_lapide();

-- 3. Histórico: bloqueio novo e a carga confere a lápide no formato canônico -------------

alter table banco_central.historico_contatos drop constraint historico_contatos_bloqueio_check;
alter table banco_central.historico_contatos add constraint historico_contatos_bloqueio_check
  check (bloqueio in ('descadastro', 'recusou_comunicacao', 'eliminacao_lgpd'));
comment on column banco_central.historico_contatos.bloqueio is 'descadastro (pediu para sair de uma sequência, de um envio ou dos e-mails do HubSpot), recusou_comunicacao (base legal Recusado na RD Station) ou eliminacao_lgpd (a pessoa foi excluída por LGPD: a linha fica só com o bloqueio, sem chave, empresa nem datas). Vale como opt-out: tira a pessoa de qualquer fila, sem prazo.';

-- Troca a conferência da lápide da carga do histórico pelo formato canônico (agora também
-- pelo id do Apollo, pelo id do HubSpot e pelo registro na fonte). Altera o texto que está
-- no banco, com trava: o trecho tem de aparecer uma vez só.
do $$
declare
  d text := pg_get_functiondef('banco_central.carga_abordagens_historicas(jsonb,bigint,text)'::regprocedure);
  velho text := $v$    if exists (select 1 from banco_central.lapides l
                where l.chave_hash = encode(sha256(convert_to(coalesce(v_chave, ''), 'UTF8')), 'hex')
                   or l.chave_hash in (select encode(sha256(convert_to('email:' || e, 'UTF8')), 'hex') from unnest(v_emails) e)) then$v$;
  novo text := $n$    if banco_central.tem_lapide(banco_central.chaves_lapide(v_chave, v_emails, c ->> 'apollo_id', c ->> 'hubspot_id',
                                  array['historico:' || v_fonte || ':' || btrim(c ->> 'id')])) then$n$;
  n int;
begin
  n := (length(d) - length(replace(d, velho, ''))) / length(velho);
  if n <> 1 then
    raise exception 'lgpd_1: o trecho da lápide na carga do histórico aparece % vez(es), esperado 1', n;
  end if;
  execute replace(d, velho, novo);
end $$;

-- 4. A exclusão ---------------------------------------------------------------------------

-- Troca por [removido] o texto que identifica a pessoa num conteúdo jsonb (as fotos da
-- Central): o valor igual ao nome, ou que contém um e-mail, o perfil ou a chave.
create function banco_central.jsonb_tira_pessoa(j jsonb, p_nome text, p_termos text[])
returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
declare s text;
begin
  case jsonb_typeof(j)
    when 'object' then
      return (select coalesce(jsonb_object_agg(e.key, banco_central.jsonb_tira_pessoa(e.value, p_nome, p_termos)), '{}'::jsonb)
                from jsonb_each(j) e);
    when 'array' then
      return (select coalesce(jsonb_agg(banco_central.jsonb_tira_pessoa(e.value, p_nome, p_termos) order by e.o), '[]'::jsonb)
                from jsonb_array_elements(j) with ordinality e(value, o));
    when 'string' then
      s := lower(btrim(j #>> '{}'));
      if (nullif(btrim(p_nome), '') is not null and s = lower(btrim(p_nome)))
         or exists (select 1 from unnest(p_termos) t where length(t) >= 5 and position(t in s) > 0) then
        return to_jsonb('[removido]'::text);
      end if;
      return j;
    else
      return j;
  end case;
end $$;
comment on function banco_central.jsonb_tira_pessoa(jsonb, text, text[]) is 'Troca por [removido] os textos de um jsonb iguais ao nome da pessoa ou que contêm um dos termos (e-mail, /in/<perfil>, chave). Usada pela exclusão por LGPD nas fotos da Central.';

create function banco_central.apagar_pessoa_lgpd(p_pessoa_id bigint, p_motivo text, p_por text)
returns jsonb language plpgsql security definer set search_path = banco_central, pg_catalog as $$
declare
  vp pessoas%rowtype;
  v_emails text[]; v_hist bigint[]; v_extra text[]; v_chaves text[]; v_slugs text[]; v_termos text[];
  v_ins bigint[]; v_sin bigint[]; v_toq bigint[]; v_resp bigint[]; v_reu bigint[];
  v_rel bigint[]; v_int bigint[]; v_par bigint[]; v_reg bigint[]; v_rm bigint[]; v_con bigint[];
  n jsonb := '{}'::jsonb; k int;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Informe o motivo, sem dado pessoal'; end if;
  if coalesce(btrim(p_por), '') = '' then raise exception 'Informe quem autorizou a exclusão'; end if;
  select * into vp from pessoas where id = p_pessoa_id for update;
  if not found then raise exception 'Pessoa % não existe', p_pessoa_id; end if;

  perform set_config('app.apagar_de_vez', 'on', true);
  perform set_config('app.destravar', 'on', true);
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', 'apagar_pessoa_lgpd', true);

  -- 1. As chaves da pessoa: perfil, e-mails do banco e do histórico, ids do Apollo e do
  --    HubSpot, e cada registro do histórico que casa com ela (pela visão do histórico).
  select coalesce(array_agg(distinct lower(btrim(valor))), '{}') into v_emails
    from contatos where pessoa_id = vp.id and tipo = 'email' and nullif(btrim(valor), '') is not null;
  select coalesce(array_agg(distinct hp.contato_id), '{}') into v_hist
    from v_historico_pessoa hp where hp.pessoa_id = vp.id;
  select v_emails || coalesce(array_agg(distinct e), '{}') into v_emails
    from historico_contatos h, unnest(h.emails) e where h.id = any(v_hist);
  select coalesce(array_agg(x), '{}') into v_extra from (
    select 'historico:' || h.fonte || ':' || btrim(h.id_na_fonte) from historico_contatos h where h.id = any(v_hist)
    union select 'apollo:' || btrim(h.apollo_id) from historico_contatos h where h.id = any(v_hist) and nullif(btrim(h.apollo_id), '') is not null
    union select 'hubspot:' || btrim(h.hubspot_id) from historico_contatos h where h.id = any(v_hist) and nullif(btrim(h.hubspot_id), '') is not null
    union select h.chave_linkedin from historico_contatos h where h.id = any(v_hist) and h.chave_linkedin is not null
    union select 'linkedin:' || slug_pct(substring(vp.linkedin_url from '/in/([^/?#[:space:]]+)')) where vp.linkedin_url ~ '/in/'
  ) s(x);
  v_chaves := chaves_lapide(vp.chave, v_emails, vp.apollo_id, vp.hubspot_id, v_extra);

  -- 2. A lápide: só o hash de cada chave.
  insert into lapides (chave_hash, motivo)
  select distinct hash_lapide(c), 'eliminacao_lgpd' from unnest(v_chaves) c where hash_lapide(c) is not null
  on conflict (chave_hash) do nothing;
  n := n || jsonb_build_object('chaves_na_lapide', cardinality(v_chaves));

  -- 3. Os ids de tudo o que sai, antes de apagar (servem também para limpar a auditoria).
  select coalesce(array_agg(distinct x), '{}') into v_slugs from (
    select lower(substr(c, 10)) from unnest(v_chaves) c where c like 'linkedin:%'
    union select lower(substring(vp.linkedin_url from '/in/([^/?#[:space:]]+)'))
  ) s(x) where x is not null and x <> '';
  select coalesce(array_agg(id), '{}') into v_ins from inscricoes where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_sin from sinais where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_toq from toques where inscricao_id = any(v_ins) or sinal_id = any(v_sin);
  select coalesce(array_agg(id), '{}') into v_resp from respostas where inscricao_id = any(v_ins) or toque_id = any(v_toq);
  select coalesce(array_agg(id), '{}') into v_reu from reunioes
   where inscricao_id = any(v_ins) or toque_id = any(v_toq) or resposta_id = any(v_resp);
  select coalesce(array_agg(id), '{}') into v_rel from relacionamentos where pessoa_id = vp.id or inscricao_id = any(v_ins);
  select coalesce(array_agg(id), '{}') into v_int from relacionamento_interacoes where relacionamento_id = any(v_rel);
  select coalesce(array_agg(id), '{}') into v_par from s10_operacao_partes
   where sinal_id = any(v_sin)
      or lower(substring(linkedin_url from '/in/([^/?#[:space:]]+)')) = any(v_slugs)
      or slug_pct(substring(linkedin_url from '/in/([^/?#[:space:]]+)')) = any(v_slugs);
  select coalesce(array_agg(id), '{}') into v_reg from registros_fonte where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_rm from responsaveis_marketing where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_con from contatos where pessoa_id = vp.id;

  -- 4. Apaga de vez, na ordem das chaves (as tabelas do outbound não são em cascata).
  delete from relacionamento_interacoes where id = any(v_int); get diagnostics k = row_count; n := n || jsonb_build_object('relacionamento_interacoes', k);
  delete from relacionamentos where id = any(v_rel);           get diagnostics k = row_count; n := n || jsonb_build_object('relacionamentos', k);
  delete from reunioes where id = any(v_reu);                  get diagnostics k = row_count; n := n || jsonb_build_object('reunioes', k);
  delete from respostas where id = any(v_resp);                get diagnostics k = row_count; n := n || jsonb_build_object('respostas', k);
  delete from toques where id = any(v_toq);                    get diagnostics k = row_count; n := n || jsonb_build_object('toques', k);
  delete from inscricoes where id = any(v_ins);                get diagnostics k = row_count; n := n || jsonb_build_object('inscricoes', k);
  delete from s10_operacao_partes where id = any(v_par);       get diagnostics k = row_count; n := n || jsonb_build_object('s10_operacao_partes', k);
  delete from registros_fonte where id = any(v_reg);           get diagnostics k = row_count; n := n || jsonb_build_object('registros_fonte', k);
  delete from responsaveis_marketing where id = any(v_rm);     get diagnostics k = row_count; n := n || jsonb_build_object('responsaveis_marketing', k);
  -- a pessoa por último: a cascata leva contatos, sinais (com evidências e rascunhos),
  -- listas, formações, vínculos, relação com o CEO, perfil, seleção de campanha e a v0
  n := n || jsonb_build_object('sinais', cardinality(v_sin), 'contatos', cardinality(v_con));
  delete from pessoas where id = vp.id;                        get diagnostics k = row_count; n := n || jsonb_build_object('pessoas', k);

  -- 5. Histórico de 2023 a 2026: fica só o bloqueio. Saem as datas, as chaves e a empresa;
  --    o id na fonte vira hash, para a linha não apontar mais para o registro de lá.
  delete from abordagens_historicas where contato_id = any(v_hist); get diagnostics k = row_count; n := n || jsonb_build_object('abordagens_historicas', k);
  update historico_contatos
     set chave_linkedin = null, emails = '{}', apollo_id = null, hubspot_id = null,
         empresa_nome = null, empresa_dominio = null, empresa_linkedin = null,
         id_na_fonte = 'lgpd:' || hash_lapide('historico:' || fonte || ':' || btrim(id_na_fonte)),
         bloqueio = 'eliminacao_lgpd', atualizado_em = now()
   where id = any(v_hist);
  get diagnostics k = row_count; n := n || jsonb_build_object('historico_so_bloqueio', k);

  -- 6. Fotos da Central: nome, perfil e e-mail viram [removido].
  v_termos := array(select distinct t from (
      select unnest(v_emails) t
      union all select '/in/' || unnest(v_slugs)
      union all select lower(c) from unnest(v_chaves) c where c like 'linkedin:%' or c like 'linkedin_md5:%'
    ) s where t is not null);
  with novo as (
    select f.id, jsonb_tira_pessoa(f.conteudo, vp.nome, v_termos) as conteudo from central_fotos f
  )
  update central_fotos f set conteudo = novo.conteudo, assinatura = md5(novo.conteudo::text)
    from novo where novo.id = f.id and novo.conteudo is distinct from f.conteudo;
  get diagnostics k = row_count; n := n || jsonb_build_object('fotos', k);

  -- 7. Auditoria: sai tudo o que guarda dado da pessoa, inclusive o que esta exclusão gerou
  --    e os registros antigos de uma pessoa juntada a ela. Fica um registro só com contagens.
  delete from auditoria a
   where (a.tabela = 'pessoas' and a.chave ->> 'id' = vp.id::text)
      or a.antes ->> 'pessoa_id' = vp.id::text or a.depois ->> 'pessoa_id' = vp.id::text
      or a.antes ->> 'inscricao_id' = any(v_ins::text[]) or a.depois ->> 'inscricao_id' = any(v_ins::text[])
      or a.antes ->> 'sinal_id' = any(v_sin::text[]) or a.depois ->> 'sinal_id' = any(v_sin::text[])
      or a.antes ->> 'relacionamento_id' = any(v_rel::text[]) or a.depois ->> 'relacionamento_id' = any(v_rel::text[])
      or (a.tabela = 'inscricoes' and a.chave ->> 'id' = any(v_ins::text[]))
      or (a.tabela = 'toques' and a.chave ->> 'id' = any(v_toq::text[]))
      or (a.tabela = 'respostas' and a.chave ->> 'id' = any(v_resp::text[]))
      or (a.tabela = 'reunioes' and a.chave ->> 'id' = any(v_reu::text[]))
      or (a.tabela = 'relacionamentos' and a.chave ->> 'id' = any(v_rel::text[]))
      or (a.tabela = 'relacionamento_interacoes' and a.chave ->> 'id' = any(v_int::text[]))
      or (a.tabela = 'sinais' and a.chave ->> 'id' = any(v_sin::text[]))
      or (a.tabela = 's10_operacao_partes' and a.chave ->> 'id' = any(v_par::text[]))
      or (a.tabela = 'registros_fonte' and a.chave ->> 'id' = any(v_reg::text[]))
      or (a.tabela = 'responsaveis_marketing' and a.chave ->> 'id' = any(v_rm::text[]))
      or (a.tabela = 'contatos' and a.chave ->> 'id' = any(v_con::text[]))
      or (a.tabela = 'pessoas' and (tem_lapide(chaves_lapide(a.antes ->> 'chave', null, a.antes ->> 'apollo_id', a.antes ->> 'hubspot_id'))
                                 or tem_lapide(chaves_lapide(a.depois ->> 'chave', null, a.depois ->> 'apollo_id', a.depois ->> 'hubspot_id'))))
      or (a.tabela = 'contatos' and (tem_lapide(chaves_lapide(null, array[a.antes ->> 'valor'], null, null))
                                  or tem_lapide(chaves_lapide(null, array[a.depois ->> 'valor'], null, null))));
  get diagnostics k = row_count; n := n || jsonb_build_object('auditoria_limpa', k);

  insert into auditoria (tabela, chave, operacao, antes, depois, feito_por, origem)
  values ('pessoas', jsonb_build_object('id', vp.id), 'DELETE', null, n, p_por, 'apagar_pessoa_lgpd: ' || p_motivo);

  return n;
end $$;
comment on function banco_central.apagar_pessoa_lgpd(bigint, text, text) is 'Exclusão de pessoa por LGPD (MOT-292). Numa transação: grava a lápide só com hash, apaga de vez inscrições, toques, respostas, reuniões, relacionamentos, partes do S10, registros de fonte, responsáveis de marketing e a pessoa (a cascata leva contatos, sinais e o resto), deixa o histórico de 2023 a 2026 só com o bloqueio, tira nome, perfil e e-mail das fotos da Central, limpa a auditoria e deixa nela um registro só com contagens. Devolve só contagens. O motivo não pode ter dado pessoal.';

-- 5. Segurança ----------------------------------------------------------------------------

revoke all on function banco_central.hash_lapide(text) from public, anon, authenticated, service_role;
revoke all on function banco_central.chaves_lapide(text, text[], text, text, text[]) from public, anon, authenticated, service_role;
revoke all on function banco_central.tem_lapide(text[]) from public, anon, authenticated, service_role;
revoke all on function banco_central.fn_barra_lapide() from public, anon, authenticated, service_role;
revoke all on function banco_central.jsonb_tira_pessoa(jsonb, text, text[]) from public, anon, authenticated, service_role;
revoke all on function banco_central.apagar_pessoa_lgpd(bigint, text, text) from public, anon, authenticated, service_role;
