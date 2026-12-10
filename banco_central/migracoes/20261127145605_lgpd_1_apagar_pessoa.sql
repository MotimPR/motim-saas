-- Migração lgpd_1_apagar_pessoa (versão 20261127145605).
-- Aplicada no Supabase (projeto do banco central) pelo conector em 27/11/2026, com o OK do growth; o corpo abaixo é o
-- texto gravado em supabase_migrations.schema_migrations (md5 de12bbd68fcf3be421a9c642b97bc2fb).

-- Migração lgpd_1_apagar_pessoa (MOT-292). A aplicar depois da revisão e do OK do growth.
--
-- Exclusão de pessoa por LGPD no banco central. Desenho: vault, Outbound e Vendas/Cockpit
-- de pré-vendas/Repositório de dados - modelo das tabelas do outbound.md, seção 10.
-- Decisões do growth em 26/11/2026 (duas rodadas, a segunda depois da revisão independente):
--   1. A lápide guarda, por chave da pessoa, um hash com segredo (HMAC-SHA256 de
--      "v1|<chave>", o mesmo formato do crawler local), nunca o dado. O segredo fica no
--      Vault do Supabase, com o nome motim_lapide_segredo; sem ele, nada se grava nem se
--      confere (com zero lápides, as cargas seguem sem pedir o segredo).
--      Chaves: o perfil (formato de pessoas.chave), toda chave antiga do registro (Sales
--      Navigator, perfil anterior, registros juntados), cada e-mail, ids do Apollo e do
--      HubSpot, a chave de nome e empresa da Central e cada registro do histórico.
--   2. A cópia diária da Central pula o contato com lápide e conta (fora_por_lapide), e a
--      foto do dia sai sem a linha dele. As outras cargas são recusadas por uma trava em
--      pessoas, contatos, inscricoes e historico_contatos (a do histórico pula e conta).
--   3. No histórico de 2023 a 2026, a linha da pessoa fica só com o bloqueio
--      eliminacao_lgpd, com um id aleatório no lugar do id da fonte.
--   4. Se outro registro tiver uma chave igual (registro em dobro, e-mail em comum,
--      registro misturado na fonte), a exclusão para sem apagar nada e devolve os ids e o
--      tipo da chave, sem o valor. Junte com juntar_pessoas ou confira antes.
--   5. A exclusão devolve, por tabela, os ids das linhas de outras pessoas cujo texto cita
--      o nome completo, o e-mail ou o perfil, para revisão manual. Não devolve o texto.
--   6. Terceira rodada (depois da segunda revisão): a chave que aparece também num registro
--      do histórico de outra pessoa não entra na lápide e não é seguida (conta como
--      chave pulada); nome e empresa iguais (normalizados) a outro registro param a
--      exclusão, como a chave em comum; a migração exige o segredo no Vault.
--   7. A função não tem acesso para nenhum papel de fora. Só a sessão do repositório chama,
--      caso a caso, com o OK do growth.

-- 0. Travas de ordem ---------------------------------------------------------------------

do $$
begin
  if to_regprocedure('banco_central.carga_abordagens_historicas(jsonb,bigint,text)') is null
     or position('''hubspot''' in pg_get_functiondef('banco_central.carga_abordagens_historicas(jsonb,bigint,text)'::regprocedure)) = 0 then
    raise exception 'lgpd_1: aplique antes historico_1_abordagens_historicas e historico_2_optout_hubspot';
  end if;
  if to_regprocedure('banco_central.carga_central_diaria(jsonb,text,integer)') is null then
    raise exception 'lgpd_1: falta a cópia diária da Central (repositorio_8)';
  end if;
  if to_regprocedure('extensions.hmac(bytea,bytea,text)') is null then
    raise exception 'lgpd_1: falta o pgcrypto no schema extensions';
  end if;
  if to_regclass('vault.decrypted_secrets') is null then
    raise exception 'lgpd_1: falta o Vault do Supabase (vault.decrypted_secrets)';
  end if;
  if to_regprocedure('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])') is not null then
    raise exception 'lgpd_1: já aplicada';
  end if;
  if not exists (select 1 from vault.decrypted_secrets where name = 'motim_lapide_segredo' and coalesce(decrypted_secret, '') <> '') then
    raise exception 'lgpd_1: crie antes o segredo motim_lapide_segredo no Vault do Supabase (decisão do growth: a migração exige o segredo)';
  end if;
end $$;

-- 1. Chaves, segredo e hash da lápide ----------------------------------------------------

alter table banco_central.lapides add column versao_hash smallint not null default 0;
alter table banco_central.lapides alter column versao_hash set default 1;
comment on column banco_central.lapides.versao_hash is 'Versão do hash: 0 = sha256 puro da chave (lápides gravadas antes da lgpd_1, continuam valendo); 1 = HMAC-SHA256 de "v1|<chave>" com o segredo motim_lapide_segredo do Vault (o mesmo formato do crawler local). Trocar o segredo invalida as lápides de versão 1: não troque sem plano.';

-- E-mail no formato da lápide: minúsculas, sem "mailto:" e sem o nome antes de <...>.
create function banco_central.email_lapide(t text)
returns text language sql immutable set search_path = pg_catalog as $$
  select nullif(lower(btrim(regexp_replace(coalesce(substring(t from '<([^<>]+)>'), t), '^\s*mailto:', '', 'i'))), '');
$$;

-- Nome e empresa para comparar: minúsculas, sem acento, sem emoji e só letras e números;
-- na empresa, sem o sufixo societário (Ltda, S.A., Eireli, ME, EPP).
create function banco_central.nome_norm_lapide(t text)
returns text language sql immutable set search_path = pg_catalog as $$
  select banco_central.nome_empresa_norm(t);
$$;
create function banco_central.empresa_norm_lapide(t text)
returns text language sql immutable set search_path = pg_catalog as $$
  select coalesce(banco_central.nome_empresa_norm(
           regexp_replace(lower(btrim(coalesce(t, ''))), '([\s,.-]+(ltda|limitada|eireli|epp|me|s\s*[./]?\s*a)\.?)+$', '')), '');
$$;

-- Formato canônico, igual ao que o histórico já usava:
--   linkedin:<slug>   como pessoas.chave (slug_pct); outras chaves (salesnav:, linkedin_md5:,
--                     nome:) entram como estão
--   email:<endereço>  ver email_lapide
--   apollo:<id>, hubspot:<id>, historico:<fonte>:<id na fonte>
create function banco_central.chave_lapide(k text)
returns text language sql immutable set search_path = pg_catalog as $$
  select case
    when nullif(btrim(k), '') is null then null
    when btrim(k) ilike 'email:%' then 'email:' || banco_central.email_lapide(substr(btrim(k), 7))
    when btrim(k) ilike 'linkedin:%' then 'linkedin:' || banco_central.slug_pct(substr(btrim(k), 10))
    when btrim(k) ilike 'nome:%' then 'nome:' || coalesce(banco_central.nome_norm_lapide(split_part(substr(btrim(k), 6), '|', 1)), '')
                                      || '|' || banco_central.empresa_norm_lapide(split_part(substr(btrim(k), 6), '|', 2))
    else btrim(k) end;
$$;

create function banco_central.chaves_lapide(p_chave text, p_emails text[], p_apollo text, p_hubspot text,
                                            p_extra text[] default '{}')
returns text[] language sql immutable set search_path = pg_catalog as $$
  select coalesce(array_agg(distinct s.k order by s.k) filter (where s.k is not null and s.k not in ('email:', 'linkedin:', 'nome:|')), '{}')
  from (
    select banco_central.chave_lapide(p_chave) as k
    union all
    select 'email:' || banco_central.email_lapide(e) from unnest(coalesce(p_emails, '{}')) e where banco_central.email_lapide(e) is not null
    union all
    select 'apollo:' || btrim(p_apollo) where nullif(btrim(p_apollo), '') is not null
    union all
    select 'hubspot:' || btrim(p_hubspot) where nullif(btrim(p_hubspot), '') is not null
    union all
    select banco_central.chave_lapide(x) from unnest(coalesce(p_extra, '{}')) x
  ) s0
  -- perfil com símbolo sensível: pessoas_limpa_nome grava linkedin_md5:md5(chave original)
  cross join lateral (select s0.k union all
                      select 'linkedin_md5:' || md5(s0.k) where s0.k like 'linkedin:%' and s0.k ~* '%f0%9f%8f%b3|%e2%9c%8a|%e2%88%b4|🏳|✊|∴') s(k);
$$;
comment on function banco_central.chaves_lapide(text, text[], text, text, text[]) is 'Monta as chaves da lápide no formato canônico (ver chave_lapide e email_lapide). Não calcula hash.';

create function banco_central.segredo_lapide()
returns bytea language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare s text;
begin
  select ds.decrypted_secret into s from vault.decrypted_secrets ds where ds.name = 'motim_lapide_segredo' limit 1;
  if coalesce(s, '') = '' then
    raise exception 'Lápide: falta o segredo motim_lapide_segredo no Vault do Supabase';
  end if;
  return convert_to(s, 'UTF8');
end $$;

create function banco_central.hashes_lapide(p_chaves text[])
returns text[] language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare k bytea;
begin
  if coalesce(cardinality(p_chaves), 0) = 0 then return '{}'; end if;
  k := banco_central.segredo_lapide();
  return array(select distinct encode(extensions.hmac(convert_to('v1|' || c, 'UTF8'), k, 'sha256'), 'hex')
                 from unnest(p_chaves) c where nullif(btrim(c), '') is not null);
end $$;
comment on function banco_central.hashes_lapide(text[]) is 'HMAC-SHA256 de "v1|<chave>" com o segredo do Vault, uma por chave já no formato canônico.';

create function banco_central.tem_lapide(p_chaves text[])
returns boolean language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  if coalesce(cardinality(p_chaves), 0) = 0 or not exists (select 1 from banco_central.lapides) then
    return false;
  end if;
  p_chaves := banco_central.chaves_lapide(null, null, null, null, p_chaves);   -- normaliza o que vier
  return exists (select 1 from banco_central.lapides l
                  where (l.versao_hash = 1 and l.chave_hash = any(banco_central.hashes_lapide(p_chaves)))
                     or (l.versao_hash = 0 and l.chave_hash = any(array(select encode(sha256(convert_to(c, 'UTF8')), 'hex') from unnest(p_chaves) c))));
end $$;
comment on function banco_central.tem_lapide(text[]) is 'Diz se alguma das chaves tem lápide (normaliza antes, como chaves_lapide). Não devolve qual. Sem lápide nenhuma, não pede o segredo.';

-- 2. A trava: nenhuma carga recria pessoa, e-mail, inscrição ou histórico com lápide -----

create function banco_central.fn_barra_lapide()
returns trigger language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare v text[];
begin
  if not exists (select 1 from banco_central.lapides) then return new; end if;
  if tg_table_name = 'pessoas' then
    v := banco_central.chaves_lapide(new.chave, null, new.apollo_id, new.hubspot_id,
           case when new.linkedin_url ~* '/in/'
                then array['linkedin:' || substring(new.linkedin_url from '(?i)/in/([^/?#[:space:]]+)')]
                else '{}' end);
  elsif tg_table_name = 'contatos' then
    if new.tipo is distinct from 'email' then return new; end if;
    v := banco_central.chaves_lapide(null, array[new.valor], null, null);
  elsif tg_table_name = 'inscricoes' then
    v := banco_central.chaves_lapide(new.chave_contato, null, null, null);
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
comment on function banco_central.fn_barra_lapide() is 'Trava da lápide (MOT-292): recusa criar ou mudar para uma chave com lápide em pessoas, contatos (e-mail), inscricoes e historico_contatos. A mensagem não mostra o dado.';

-- y_: em pessoas, roda depois de pessoas_limpa_nome, que pode trocar a chave
create trigger y_lapide before insert or update of chave, linkedin_url, apollo_id, hubspot_id
  on banco_central.pessoas for each row execute function banco_central.fn_barra_lapide();
create trigger y_lapide before insert or update of tipo, valor
  on banco_central.contatos for each row execute function banco_central.fn_barra_lapide();
create trigger y_lapide before insert or update of chave_contato
  on banco_central.inscricoes for each row execute function banco_central.fn_barra_lapide();
create trigger y_lapide before insert or update of chave_linkedin, emails, apollo_id, hubspot_id, fonte, id_na_fonte
  on banco_central.historico_contatos for each row execute function banco_central.fn_barra_lapide();

-- 3. Fotos: tirar a pessoa sem levar dado de outras pessoas ------------------------------

-- Escapa texto para usar dentro de uma expressão regular.
create function banco_central.regex_literal(t text)
returns text language sql immutable set search_path = pg_catalog as $$
  select regexp_replace(t, '([.^$*+?()\[\]{}|\\/-])', '\\\1', 'g');
$$;

-- A chave que a célula inteira é: um e-mail (também "mailto:" e "Nome <e-mail>"), o
-- endereço de um perfil, ou uma chave do banco. Texto que só cita não é chave.
create function banco_central.celula_chave(s text)
returns text language sql immutable set search_path = pg_catalog as $$
  select case
    when s ~* '^\s*(mailto:)?[^@\s<>"]+@[^@\s<>"]+\.[a-z]{2,}\s*$' or s ~* '^[^<>]*<\s*[^@\s<>]+@[^@\s<>]+\.[a-z]{2,}\s*>\s*$'
      then 'email:' || banco_central.email_lapide(s)
    when s ~* '^\s*(https?://)?([a-z0-9-]+\.)?linkedin\.com/in/[^/?#[:space:]]+/?([?#]\S*)?\s*$'
      then 'linkedin:' || banco_central.slug_pct(substring(s from '(?i)/in/([^/?#[:space:]]+)'))
    when btrim(s) ~* '^(linkedin|salesnav|linkedin_md5|nome):\S'
      then banco_central.chave_lapide(s)
  end;
$$;

-- Expressão que acha a citação de um e-mail ou perfil dentro de um texto, com borda:
-- fulana@ não casa ana@, e /in/fulana não casa /in/fulana-2.
create function banco_central.padrao_citacao(p_chaves text[], p_slugs text[] default '{}')
returns text language sql immutable set search_path = pg_catalog as $$
  select nullif(array_to_string(array(
    select distinct x from (
      select '(?<![a-z0-9._%+-])' || banco_central.regex_literal(substr(c, 7)) || '(?![a-z0-9_-])(?!\.[a-z0-9])'
        from unnest(coalesce(p_chaves, '{}')) c where c like 'email:%' and length(c) > 9
      union all
      select '/in/' || banco_central.regex_literal(substr(c, 10)) || '(?![a-z0-9%_.~-])'
        from unnest(coalesce(p_chaves, '{}')) c where c like 'linkedin:%' and length(c) > 11
      union all
      select '/in/' || banco_central.regex_literal(lower(g)) || '(?![a-z0-9%_.~-])'
        from unnest(coalesce(p_slugs, '{}')) g where length(g) > 2
    ) z(x)), '|'), '');
$$;

-- Aba de cadência da Central: uma grade (array de linhas) em que a coluna A tem os rótulos
-- (Nome, Empresa, LinkedIn, Cargo, Copy...) e cada coluna seguinte é um contato.
create function banco_central.jsonb_eh_grade(j jsonb)
returns boolean language sql immutable set search_path = pg_catalog as $$
  select jsonb_typeof(j) = 'array' and jsonb_array_length(j) > 0
     and not exists (select 1 from jsonb_array_elements(j) r where jsonb_typeof(r) <> 'array')
     and exists (select 1 from jsonb_array_elements(j) r where lower(btrim(r ->> 0)) in ('linkedin', 'cargo', 'copy'));
$$;

-- Troca por [removido] os textos das colunas indicadas (0 é a coluna A, que nunca sai).
create function banco_central.jsonb_tira_colunas(j jsonb, p_cols int[])
returns jsonb language sql immutable set search_path = pg_catalog as $$
  select case when coalesce(cardinality(p_cols), 0) = 0 or jsonb_typeof(j) <> 'array' then j else
    (select coalesce(jsonb_agg(
       case when jsonb_typeof(r.l) <> 'array' then r.l else
         (select coalesce(jsonb_agg(case when c.o - 1 = any(p_cols) and c.o > 1 and jsonb_typeof(c.v) = 'string' and btrim(c.v #>> '{}') <> ''
                                         then to_jsonb('[removido]'::text) else c.v end order by c.o), '[]'::jsonb)
            from jsonb_array_elements(r.l) with ordinality c(v, o)) end order by r.o), '[]'::jsonb)
       from jsonb_array_elements(j) with ordinality r(l, o)) end;
$$;

-- Letra da coluna ("B", "AA") para o índice que jsonb_tira_colunas usa (A = 0).
create function banco_central.indice_coluna(p text)
returns int language sql immutable set search_path = pg_catalog as $$
  select sum((ascii(substr(upper(p), i, 1)) - 64) * (26 ^ (length(p) - i)))::int - 1
    from generate_series(1, length(p)) i where p ~* '^[a-z]{1,3}$';
$$;

-- Limpa um conteúdo jsonb (foto da Central). Uma "linha" é um array ou objeto só de
-- valores simples, dentro de outro (o nível de cima nunca é linha).
-- - Linha que é da pessoa (uma célula inteira é chave dela, ou a primeira célula de texto é
--   o nome completo dela e nenhuma célula é e-mail ou perfil de outra pessoa): todos os
--   textos viram [removido].
-- - Nas outras, só a célula que cita a pessoa vira [removido].
create function banco_central.jsonb_limpa_pessoa(j jsonb, p_nivel int, p_chaves text[], p_padrao text, p_nome text)
returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
declare
  v_nome text := case when btrim(coalesce(p_nome, '')) ~ '\S\s+\S' then lower(btrim(p_nome)) end;
  v_txt text;
  e_linha boolean; da_pessoa boolean;
begin
  if jsonb_typeof(j) not in ('array', 'object', 'string') then return j; end if;
  -- descarte rápido: o trecho não cita e-mail, perfil, chave nem o nome completo
  v_txt := lower(j::text);
  if not ((p_padrao is not null and v_txt ~ p_padrao)
          or (v_nome is not null and position(v_nome in v_txt) > 0)
          or exists (select 1 from unnest(p_chaves) c where c ~ '^(linkedin|salesnav|linkedin_md5|nome):' and position(lower(c) in v_txt) > 0)) then
    return j;
  end if;

  if jsonb_typeof(j) = 'string' then
    if (v_nome is not null and lower(btrim(j #>> '{}')) = v_nome)
       or (p_padrao is not null and lower(j #>> '{}') ~ p_padrao)
       or banco_central.celula_chave(j #>> '{}') = any(p_chaves) then
      return to_jsonb('[removido]'::text);
    end if;
    return j;
  end if;

  -- aba de cadência (um contato por coluna): sai a coluna inteira da pessoa (a segunda linha
  -- tem o nome completo dela, ou a linha LinkedIn ou e-mail tem a chave dela); nas outras
  -- colunas, só a célula que é chave ou nome exato dela
  if p_nivel = 0 and banco_central.jsonb_eh_grade(j) then
    return banco_central.jsonb_tira_colunas(
      (select coalesce(jsonb_agg(
         (select coalesce(jsonb_agg(case when c.o > 1 and jsonb_typeof(c.v) = 'string'
                                          and ((v_nome is not null and lower(btrim(c.v #>> '{}')) = v_nome)
                                               or (p_padrao is not null and lower(c.v #>> '{}') ~ p_padrao)
                                               or banco_central.celula_chave(c.v #>> '{}') = any(p_chaves))
                                         then to_jsonb('[removido]'::text) else c.v end order by c.o), '[]'::jsonb)
            from jsonb_array_elements(r.l) with ordinality c(v, o)) order by r.o), '[]'::jsonb)
         from jsonb_array_elements(j) with ordinality r(l, o)),
      array(select distinct (c.o - 1)::int
              from jsonb_array_elements(j) with ordinality r(l, o), jsonb_array_elements(r.l) with ordinality c(v, o)
             where c.o > 1 and jsonb_typeof(c.v) = 'string'
               -- só as linhas que identificam o contato: a segunda (o nome, como no parser
               -- da cópia diária) e as de LinkedIn e e-mail; nas outras sai só a célula
               and ((lower(btrim(r.l ->> 0)) in ('linkedin', 'e-mail', 'email') and banco_central.celula_chave(c.v #>> '{}') = any(p_chaves))
                    or (r.o = 2 and (banco_central.celula_chave(c.v #>> '{}') = any(p_chaves)
                                     or (v_nome is not null and lower(btrim(c.v #>> '{}')) = v_nome))))));
  end if;

  -- uma linha: array ou objeto só de valores simples, abaixo do nível de cima
  select coalesce(bool_and(jsonb_typeof(v) not in ('array', 'object')), true) and p_nivel >= 1,
         coalesce(bool_or(ck = any(p_chaves)), false)
         or (v_nome is not null
             and lower(btrim((array_agg(v #>> '{}' order by o) filter (where jsonb_typeof(v) = 'string' and btrim(v #>> '{}') <> ''))[1])) = v_nome
             and not coalesce(bool_or(ck ~ '^(email|linkedin):' and not ck = any(p_chaves)), false))
    into e_linha, da_pessoa
    from (select v, o, case when jsonb_typeof(v) = 'string' then banco_central.celula_chave(v #>> '{}') end as ck
            from (select value v, o from jsonb_array_elements(case when jsonb_typeof(j) = 'array' then j else '[]' end) with ordinality a(value, o)
                  union all select value, row_number() over () from jsonb_each(case when jsonb_typeof(j) = 'object' then j else '{}' end)) x0) x;

  if e_linha then
    -- linha da pessoa: todos os textos saem; linha de outra pessoa: só a célula que cita
    if jsonb_typeof(j) = 'array' then
      return (select jsonb_agg(case when jsonb_typeof(e.value) = 'string'
                                     and (da_pessoa or (v_nome is not null and lower(btrim(e.value #>> '{}')) = v_nome)
                                          or (p_padrao is not null and lower(e.value #>> '{}') ~ p_padrao))
                                    then to_jsonb('[removido]'::text) else e.value end order by e.o)
                from jsonb_array_elements(j) with ordinality e(value, o));
    end if;
    return (select jsonb_object_agg(e.key, case when jsonb_typeof(e.value) = 'string'
                                                 and (da_pessoa or (v_nome is not null and lower(btrim(e.value #>> '{}')) = v_nome)
                                                      or (p_padrao is not null and lower(e.value #>> '{}') ~ p_padrao))
                                                then to_jsonb('[removido]'::text) else e.value end)
              from jsonb_each(j) e);
  end if;
  if jsonb_typeof(j) = 'array' then
    return (select coalesce(jsonb_agg(banco_central.jsonb_limpa_pessoa(e.value, p_nivel + 1, p_chaves, p_padrao, p_nome) order by e.o), '[]'::jsonb)
              from jsonb_array_elements(j) with ordinality e(value, o));
  end if;
  return (select coalesce(jsonb_object_agg(e.key, banco_central.jsonb_limpa_pessoa(e.value, p_nivel + 1, p_chaves, p_padrao, p_nome)), '{}'::jsonb)
            from jsonb_each(j) e);
end $$;
comment on function banco_central.jsonb_limpa_pessoa(jsonb, int, text[], text, text) is 'Tira de um conteúdo jsonb (foto da Central) a linha da pessoa (célula inteira com chave dela, ou o nome completo sem e-mail ou perfil de outra pessoa) e, nas outras linhas, só as células que a citam.';

-- As chaves (e-mail, perfil, chave do banco) que aparecem num texto.
create function banco_central.chaves_do_texto(s text)
returns text[] language sql immutable set search_path = pg_catalog as $$
  select coalesce(array_agg(distinct k) filter (where k is not null), '{}') from (
    select 'email:' || lower(m[1]) as k
      from regexp_matches(coalesce(s, ''), '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})', 'g') m
    union all
    select 'linkedin:' || banco_central.slug_pct(rtrim(m[1], '.'))
      from regexp_matches(coalesce(s, ''), '(?i)/in/([^/?#[:space:]"''(),;<>]+)', 'g') m
    union all
    select banco_central.chave_lapide(m[1])
      from regexp_matches(coalesce(s, ''), '(?i)((?:linkedin|salesnav|linkedin_md5):[^\s",|]+)', 'g') m
  ) x;
$$;

-- Para a cópia diária, que não conhece mais o dado: acha no conteúdo as chaves com lápide
-- (um HMAC por chave distinta) e limpa com elas, pela mesma regra.
create function banco_central.jsonb_tira_lapide(j jsonb)
returns jsonb language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_seg bytea; v_bad text[];
begin
  if j is null or not exists (select 1 from banco_central.lapides) then return j; end if;
  v_seg := banco_central.segredo_lapide();
  select coalesce(array_agg(distinct k.k), '{}') into v_bad
    from unnest(banco_central.chaves_do_texto(j::text)) k(k)
   where exists (select 1 from unnest(banco_central.chaves_lapide(null, null, null, null, array[k.k])) v(v)
                  join banco_central.lapides l
                    on (l.versao_hash = 1 and l.chave_hash = encode(extensions.hmac(convert_to('v1|' || v.v, 'UTF8'), v_seg, 'sha256'), 'hex'))
                    or (l.versao_hash = 0 and l.chave_hash = encode(sha256(convert_to(v.v, 'UTF8')), 'hex')));
  if cardinality(v_bad) = 0 then return j; end if;
  return banco_central.jsonb_limpa_pessoa(j, 0, v_bad, banco_central.padrao_citacao(v_bad), null);
end $$;
comment on function banco_central.jsonb_tira_lapide(jsonb) is 'Tira de um conteúdo jsonb (foto da Central) a linha de quem tem lápide e as células que citam o e-mail ou o perfil dessa pessoa nas outras linhas.';

-- 4. As cargas: histórico e cópia diária da Central ---------------------------------------

alter table banco_central.historico_contatos drop constraint historico_contatos_bloqueio_check;
alter table banco_central.historico_contatos add constraint historico_contatos_bloqueio_check
  check (bloqueio in ('descadastro', 'recusou_comunicacao', 'eliminacao_lgpd'));
comment on column banco_central.historico_contatos.bloqueio is 'descadastro (pediu para sair de uma sequência, de um envio ou dos e-mails do HubSpot), recusou_comunicacao (base legal Recusado na RD Station) ou eliminacao_lgpd (a pessoa foi excluída por LGPD: a linha fica só com o bloqueio, sem chave, empresa nem datas). Vale como opt-out: tira a pessoa de qualquer fila, sem prazo.';

-- Altera o texto que está no banco, com trava: cada trecho tem de aparecer uma vez só.
create function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'lgpd_1: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

-- carga do histórico: a lápide no formato canônico, também pelos ids e pelo registro
select pg_temp.trocar_trecho('banco_central.carga_abordagens_historicas(jsonb,bigint,text)'::regprocedure, array[[
$v$    if exists (select 1 from banco_central.lapides l
                where l.chave_hash = encode(sha256(convert_to(coalesce(v_chave, ''), 'UTF8')), 'hex')
                   or l.chave_hash in (select encode(sha256(convert_to('email:' || e, 'UTF8')), 'hex') from unnest(v_emails) e)) then$v$,
$n$    if banco_central.tem_lapide(banco_central.chaves_lapide(v_chave, v_emails, c ->> 'apollo_id', c ->> 'hubspot_id',
                                  array['historico:' || v_fonte || ':' || btrim(c ->> 'id')])) then$n$]]);

-- cópia diária da Central: a foto do dia sai sem a linha de quem tem lápide; o contato com
-- lápide (pelo perfil ou pela chave de nome e empresa) é pulado e contado
select pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure, array[
  [$v$  for f in select * from jsonb_array_elements(coalesce(p->'fotos', '[]'::jsonb)) loop
$v$,
   $n$  for f in select * from jsonb_array_elements(coalesce(p->'fotos', '[]'::jsonb)) loop
    -- quem tem lápide (exclusão por LGPD) sai da foto, a linha inteira
    f := jsonb_set(f, '{conteudo}', coalesce(banco_central.jsonb_tira_lapide(f->'conteudo'), 'null'::jsonb));
$n$],
  [$v$  chaves_vistas text[];
begin
$v$,
   $n$  chaves_vistas text[];
  v_pulados text[] := '{}';       -- nomes dos contatos pulados pela lápide (para a foto do dia)
  v_pulados_ref text[] := '{}';   -- referências (aba!coluna) dos contatos pulados
begin
$n$],
  [$v$      chaves_vistas := chaves_vistas || (v_cad::text || '|' || v_chave);
$v$,
   $n$      -- quem tem lápide (exclusão por LGPD) não volta: pula e conta
      if banco_central.tem_lapide(banco_central.chaves_lapide(v_chave, null, null, null,
           array['linkedin:' || substring(i->>'linkedin_url' from '(?i)/in/([^/?#[:space:]]+)')])) then
        n := jsonb_set(n, '{fora_por_lapide}', to_jsonb(coalesce((n->>'fora_por_lapide')::int, 0) + 1));
        v_pulados := v_pulados || (i->>'nome');
        v_pulados_ref := v_pulados_ref || (i->>'ref');
        continue;
      end if;
      chaves_vistas := chaves_vistas || (v_cad::text || '|' || v_chave);
$n$],
  [$v$  update cargas set terminada_em = now(),
$v$,
   $n$  -- a foto do dia sai sem a linha de quem foi pulado pela lápide, também quando a linha
  -- não tem e-mail nem perfil (pelo nome completo na primeira célula)
  -- (a assinatura continua a da foto recebida, para a foto do dia seguinte bater com ela)
  if cardinality(v_pulados) > 0 then
    -- aba de cadência: a coluna do contato pulado, pela referência (aba!coluna)
    update central_fotos cf
       set conteudo = banco_central.jsonb_tira_colunas(cf.conteudo,
             array(select banco_central.indice_coluna(substring(r from '!([A-Za-z]{1,3})$')) from unnest(v_pulados_ref) r
                    where split_part(r, '!', 1) = cf.aba and r ~ '![A-Za-z]{1,3}$'))
     where cf.carga_id = v_carga and banco_central.jsonb_eh_grade(cf.conteudo);
    -- outras abas: a linha pelo nome completo na primeira célula
    for i in select to_jsonb(nm) from unnest(array(select distinct x from unnest(v_pulados) x where x is not null)) nm loop
      update central_fotos cf set conteudo = banco_central.jsonb_limpa_pessoa(cf.conteudo, 0, '{}', null, i #>> '{}')
       where cf.carga_id = v_carga and not banco_central.jsonb_eh_grade(cf.conteudo);
    end loop;
  end if;
  update cargas set terminada_em = now(),
$n$]]);

-- juntar_pessoas passa a gravar o par na origem da auditoria ("juntar_pessoas: <fica> <-
-- <sai>: <motivo>"), para a exclusão achar os registros juntados sem confundir duas junções
-- feitas na mesma transação
select pg_temp.trocar_trecho('banco_central.juntar_pessoas(bigint,bigint,text,text)'::regprocedure, array[[
$v$  perform set_config('app.origem', 'juntar_pessoas: ' || p_motivo, true);$v$,
$n$  perform set_config('app.origem', 'juntar_pessoas: ' || p_fica || ' <- ' || p_sai || ': ' || p_motivo, true);$n$]]);

-- 5. Texto livre de outras linhas: o que fica para revisão manual ------------------------

create function banco_central.citacoes_da_pessoa(p_nome text, p_chaves text[], p_slugs text[])
returns jsonb language plpgsql volatile security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
  padrao text; t record; ids bigint[]; r jsonb := '{}'::jsonb;
begin
  padrao := concat_ws('|',
    case when btrim(coalesce(p_nome, '')) ~ '\S\s+\S' then '\m' || regex_literal(lower(btrim(p_nome))) || '\M' end,
    padrao_citacao(p_chaves, p_slugs));
  if coalesce(padrao, '') = '' then return r; end if;
  for t in
    select c.relname from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped
     where c.relnamespace = 'banco_central'::regnamespace and c.relkind = 'r'
       and c.relname not in ('lapides', 'cargas_temporarias')
     order by c.relname
  loop
    execute format('select array_agg(x.id order by x.id) from banco_central.%I x where lower(row_to_json(x)::text) ~ $1', t.relname)
      into ids using padrao;
    if ids is not null then
      r := r || jsonb_build_object(t.relname, jsonb_build_object('quantidade', cardinality(ids), 'ids', to_jsonb(ids[1:100])));
    end if;
  end loop;
  return r;
end $$;
comment on function banco_central.citacoes_da_pessoa(text, text[], text[]) is 'Lista, por tabela, os ids (até 100) das linhas cujo texto cita o nome completo, um e-mail ou o perfil. Não devolve o texto. Usada no fim da exclusão por LGPD, para revisão manual.';

-- Depois da revisão manual: apaga da auditoria as linhas que guardam a citação (a tabela
-- não se edita à mão). Deixa um registro só com a contagem.
create function banco_central.apagar_auditoria_citada(p_ids bigint[], p_motivo text, p_por text)
returns int language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare k int;
begin
  if coalesce(btrim(p_motivo), '') = '' or coalesce(btrim(p_por), '') = '' then
    raise exception 'Informe o motivo (sem dado pessoal) e quem autorizou';
  end if;
  if coalesce(cardinality(p_ids), 0) = 0 or cardinality(p_ids) > 100 then
    raise exception 'Passe de 1 a 100 ids, os que a exclusão listou para revisão';
  end if;
  delete from auditoria where id = any(p_ids) and coalesce(origem, '') not like 'apagar_pessoa_lgpd:%';
  get diagnostics k = row_count;
  insert into auditoria (tabela, chave, operacao, antes, depois, feito_por, origem)
  values ('auditoria', jsonb_build_object('ids', cardinality(p_ids)), 'DELETE', null, jsonb_build_object('apagados', k), p_por,
          'apagar_auditoria_citada: ' || p_motivo);
  return k;
end $$;
comment on function banco_central.apagar_auditoria_citada(bigint[], text, text) is 'Depois da revisão manual de uma exclusão por LGPD: apaga da auditoria as linhas indicadas (as que citam a pessoa apagada). Deixa um registro só com a contagem.';

-- 6. A exclusão ---------------------------------------------------------------------------

-- As chaves de um registro do histórico, no formato canônico.
create function banco_central.chaves_do_historico(h banco_central.historico_contatos)
returns text[] language sql immutable set search_path = pg_catalog as $$
  select banco_central.chaves_lapide(h.chave_linkedin, h.emails, h.apollo_id, h.hubspot_id,
                                     array['historico:' || h.fonte || ':' || btrim(h.id_na_fonte)]);
$$;

create function banco_central.apagar_pessoa_lgpd(p_pessoa_id bigint, p_motivo text, p_por text,
                                                  p_outras_pessoas bigint[] default '{}')
returns jsonb language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
  vp pessoas%rowtype;
  v_emp_nome text;
  v_ids bigint[];          -- a pessoa e os registros juntados a ela
  v_novos bigint[];
  v_k0 text[];             -- chaves que o banco atesta (a pessoa, os juntados, a auditoria)
  v_chaves text[];         -- v_k0 mais as do histórico tomado
  v_lap text[];            -- as que vão para a lápide (sem as compartilhadas)
  v_compart text[];
  v_li text[];
  v_hist bigint[] := '{}'; v_cand bigint[]; v_hist_rev bigint[];
  v_emails text[]; v_slugs text[]; v_padrao text;
  v_conflito jsonb;
  v_ins bigint[]; v_sin bigint[]; v_toq bigint[]; v_resp bigint[]; v_reu bigint[];
  v_rel bigint[]; v_int bigint[]; v_par bigint[]; v_reg bigint[]; v_rm bigint[]; v_con bigint[];
  v_evi bigint[]; v_ras bigint[];
  n jsonb := '{}'::jsonb; k int; v_cit jsonb;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Informe o motivo, sem dado pessoal'; end if;
  if coalesce(btrim(p_por), '') = '' then raise exception 'Informe quem autorizou a exclusão'; end if;
  select * into vp from pessoas where id = p_pessoa_id for update;
  if not found then raise exception 'Pessoa % não existe', p_pessoa_id; end if;
  perform segredo_lapide();   -- sem o segredo, para antes de mudar qualquer coisa
  select e.nome into v_emp_nome from empresas e where e.id = vp.empresa_id;

  -- 1. Os registros juntados a ela (juntar_pessoas), em cadeia: pelo par gravado na origem
  --    e, nas junções antigas, pelas linhas que passaram do registro que saiu para ela.
  v_ids := array[vp.id];
  loop
    select coalesce(array_agg(distinct x), '{}') into v_novos from (
      select substring(a.origem from '^juntar_pessoas: [0-9]+ <- ([0-9]+):')::bigint x from auditoria a
       where a.origem ~ '^juntar_pessoas: [0-9]+ <- [0-9]+:'
         and substring(a.origem from '^juntar_pessoas: ([0-9]+) <-') = any(v_ids::text[])
      union
      select (a.antes ->> 'pessoa_id')::bigint from auditoria a
       where a.origem like 'juntar_pessoas:%' and a.operacao = 'UPDATE'
         and a.depois ->> 'pessoa_id' = any(v_ids::text[]) and a.antes ->> 'pessoa_id' is distinct from a.depois ->> 'pessoa_id'
    ) z where x is not null and not x = any(v_ids);
    exit when cardinality(v_novos) = 0;
    v_ids := v_ids || v_novos;
  end loop;

  -- 2. As chaves que o banco atesta: as de hoje, as antigas (auditoria), as dos registros
  --    juntados, a de nome e empresa e as das inscrições.
  select chaves_lapide(vp.chave, array(select valor from contatos where pessoa_id = vp.id and tipo = 'email'),
                       vp.apollo_id, vp.hubspot_id,
                       array_remove(array[
                         case when vp.linkedin_url ~* '/in/' then 'linkedin:' || substring(vp.linkedin_url from '(?i)/in/([^/?#[:space:]]+)') end,
                         case when nullif(btrim(vp.nome), '') is not null then 'nome:' || vp.nome || '|' || coalesce(v_emp_nome, '') end], null)
                       || array(select chave_contato from inscricoes where pessoa_id = vp.id)
                       || array(select x from auditoria a, lateral (values (a.antes ->> 'chave'), (a.depois ->> 'chave'),
                                     ('apollo:' || (a.antes ->> 'apollo_id')), ('apollo:' || (a.depois ->> 'apollo_id')),
                                     ('hubspot:' || (a.antes ->> 'hubspot_id')), ('hubspot:' || (a.depois ->> 'hubspot_id')),
                                     ('linkedin:' || substring(a.antes ->> 'linkedin_url' from '(?i)/in/([^/?#[:space:]]+)')),
                                     ('linkedin:' || substring(a.depois ->> 'linkedin_url' from '(?i)/in/([^/?#[:space:]]+)'))) v(x)
                                 where a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]) and x is not null)
                       || array(select 'email:' || x from auditoria a, lateral (values (a.antes ->> 'valor'), (a.depois ->> 'valor')) v(x)
                                 where a.tabela = 'contatos' and x is not null
                                   and coalesce(a.antes ->> 'tipo', a.depois ->> 'tipo') = 'email'
                                   and coalesce(a.antes ->> 'pessoa_id', a.depois ->> 'pessoa_id') = any(v_ids::text[])))
    into v_k0;
  v_chaves := v_k0;

  -- 3. Histórico de 2023 a 2026, em cadeia. Um registro é da pessoa quando não tem perfil de
  --    outra pessoa e casa por uma chave que o banco atesta, por perfil, id ou registro, ou
  --    por e-mail pessoal (gmail e afins). E-mail de empresa que vem de outro registro do
  --    histórico não basta: pode ser de outra pessoa (marketing@).
  loop
    v_li := array(select c from unnest(v_chaves) c where c like 'linkedin:%');
    select coalesce(array_agg(h.id), '{}') into v_cand
      from historico_contatos h
     where not h.id = any(v_hist)
       and (h.chave_linkedin is null or h.chave_linkedin = any(v_li))
       and exists (select 1 from unnest(chaves_do_historico(h)) c
                    where c = any(v_chaves)
                      and (c = any(v_k0) or c like 'linkedin:%'
                           or (c like 'email:%' and dominio_pessoal(split_part(c, '@', 2)))));
    exit when cardinality(v_cand) = 0;
    v_hist := v_hist || v_cand;
    select chaves_lapide(null, null, null, null, v_chaves || coalesce(array_agg(c), '{}')) into v_chaves
      from historico_contatos h, unnest(chaves_do_historico(h)) c where h.id = any(v_cand);
  end loop;

  -- Chave compartilhada: aparece também num registro do histórico que não é da pessoa. Não
  -- entra na lápide (decisão do growth). Perfil, ids e registros que o banco atesta ficam.
  v_compart := array(
    select c from unnest(v_chaves) c
     where not c = any(v_k0)
       and exists (select 1 from historico_contatos h
                    where not h.id = any(v_hist)
                      and (h.chave_linkedin = c or h.emails @> array[substr(c, 7)]
                           or 'apollo:' || h.apollo_id = c or 'hubspot:' || h.hubspot_id = c)));
  v_lap := array(select c from unnest(v_chaves) c where not c = any(v_compart));
  -- registros do histórico que não foram tomados como dela mas têm uma chave dela (inclusive
  -- uma que o banco atesta): ficam intactos e vão para revisão manual
  select coalesce(array_agg(h.id order by h.id), '{}') into v_hist_rev
    from historico_contatos h
   where not h.id = any(v_hist) and chaves_do_historico(h) && v_chaves;

  -- 4. Conflito: outro registro do banco com chave igual, ou com nome e empresa iguais.
  --    Para sem apagar nada; devolve os ids e o tipo, sem o valor.
  select jsonb_agg(jsonb_build_object('pessoa_id', q.id, 'chaves', q.tipos) order by q.id) into v_conflito
    from (
      select o.id, array_agg(distinct t order by t) as tipos
        from pessoas o
        left join empresas oe on oe.id = o.empresa_id,
             lateral (
               select split_part(c, ':', 1) as t
                 from unnest(chaves_lapide(o.chave, array(select ct.valor from contatos ct where ct.pessoa_id = o.id and ct.tipo = 'email'),
                                           o.apollo_id, o.hubspot_id,
                                           case when o.linkedin_url ~* '/in/' then array['linkedin:' || substring(o.linkedin_url from '(?i)/in/([^/?#[:space:]]+)')] else '{}' end)) c
                where c = any(v_chaves) and c not like 'nome:%'
               union all
               select 'nome_e_empresa'
                where btrim(coalesce(vp.nome, '')) ~ '\S\s+\S'
                  and nome_norm_lapide(o.nome) = nome_norm_lapide(vp.nome)
                  and empresa_norm_lapide(v_emp_nome) <> '' and empresa_norm_lapide(oe.nome) = empresa_norm_lapide(v_emp_nome)
                  -- dois perfis do LinkedIn diferentes: são pessoas diferentes
                  and not (o.chave like 'linkedin:%' and vp.chave like 'linkedin:%' and o.chave <> vp.chave)
                  and not o.id = any(coalesce(p_outras_pessoas, '{}'))
             ) m
       where o.id <> all(v_ids)
       group by o.id) q;
  if v_conflito is not null then
    raise exception 'Exclusão parada, nada foi apagado: outros registros têm chave igual à desta pessoa: %. Se for a mesma pessoa, junte antes com juntar_pessoas. Se for outra pessoa com chave em comum, confira a chave na fonte. Se for só nome e empresa iguais e você conferiu que é outra pessoa, passe o id em p_outras_pessoas.', v_conflito
      using errcode = 'check_violation';
  end if;

  v_emails := array(select substr(c, 7) from unnest(v_lap) c where c like 'email:%');
  v_slugs := array(select distinct x from (
      select lower(substr(c, 10)) x from unnest(v_lap) c where c like 'linkedin:%'
      union select lower(substring(vp.linkedin_url from '(?i)/in/([^/?#[:space:]]+)'))) s where x is not null and x <> '');
  if exists (select 1 from unnest(v_emails || v_slugs) x where length(x) >= 4 and position(x in lower(p_motivo)) > 0)
     or (btrim(coalesce(vp.nome, '')) ~ '\S\s+\S' and position(lower(btrim(vp.nome)) in lower(p_motivo)) > 0) then
    raise exception 'O motivo não pode ter o nome, o e-mail nem o perfil da pessoa';
  end if;

  perform set_config('app.apagar_de_vez', 'on', true);
  perform set_config('app.destravar', 'on', true);
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', 'apagar_pessoa_lgpd', true);

  -- 5. A lápide: só o hash com segredo de cada chave.
  insert into lapides (chave_hash, motivo, versao_hash)
  select h, 'eliminacao_lgpd', 1 from unnest(hashes_lapide(v_lap)) h
  on conflict (chave_hash) do nothing;
  n := n || jsonb_build_object('chaves_na_lapide', cardinality(v_lap), 'chaves_compartilhadas_puladas', cardinality(v_compart));

  -- 6. Os ids de tudo o que sai. Outbound só a partir das inscrições da própria pessoa
  --    (pelo id ou pela chave, quando a inscrição veio sem pessoa).
  select coalesce(array_agg(id), '{}') into v_ins from inscricoes
   where pessoa_id = vp.id or (pessoa_id is null and chave_lapide(chave_contato) = any(v_lap));
  select coalesce(array_agg(id), '{}') into v_sin from sinais where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_evi from sinal_evidencias where sinal_id = any(v_sin);
  select coalesce(array_agg(id), '{}') into v_ras from sinal_rascunhos where sinal_id = any(v_sin);
  select coalesce(array_agg(id), '{}') into v_toq from toques where inscricao_id = any(v_ins);
  select coalesce(array_agg(id), '{}') into v_resp from respostas where inscricao_id = any(v_ins);
  select coalesce(array_agg(id), '{}') into v_reu from reunioes where inscricao_id = any(v_ins);
  select coalesce(array_agg(id), '{}') into v_rel from relacionamentos where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_int from relacionamento_interacoes where relacionamento_id = any(v_rel);
  select coalesce(array_agg(id), '{}') into v_par from s10_operacao_partes
   where lower(substring(linkedin_url from '(?i)/in/([^/?#[:space:]]+)')) = any(v_slugs)
      or slug_pct(substring(linkedin_url from '(?i)/in/([^/?#[:space:]]+)')) = any(v_slugs);
  select coalesce(array_agg(id), '{}') into v_reg from registros_fonte where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_rm from responsaveis_marketing where pessoa_id = vp.id;
  select coalesce(array_agg(id), '{}') into v_con from contatos where pessoa_id = vp.id;

  -- 7. O que é de outra pessoa e só aponta para cá perde o ponteiro, não a linha.
  update toques set sinal_id = null where sinal_id = any(v_sin) and not id = any(v_toq);
  get diagnostics k = row_count; n := n || jsonb_build_object('toques_de_outros_sem_sinal', k);
  update relacionamentos set inscricao_id = null where inscricao_id = any(v_ins) and not id = any(v_rel);
  get diagnostics k = row_count; n := n || jsonb_build_object('relacionamentos_de_outros_sem_inscricao', k);
  update reunioes set toque_id = null where toque_id = any(v_toq) and not id = any(v_reu);
  update reunioes set resposta_id = null where resposta_id = any(v_resp) and not id = any(v_reu);
  update respostas set toque_id = null where toque_id = any(v_toq) and not id = any(v_resp);

  -- 8. Apaga de vez, na ordem das chaves (as tabelas do outbound não são em cascata).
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

  -- 9. Histórico de 2023 a 2026: os registros da pessoa ficam só com o bloqueio e um id
  --    aleatório. Os registros de outras pessoas com uma chave em comum ficam intactos.
  delete from abordagens_historicas where contato_id = any(v_hist); get diagnostics k = row_count; n := n || jsonb_build_object('abordagens_historicas', k);
  update historico_contatos
     set chave_linkedin = null, emails = '{}', apollo_id = null, hubspot_id = null,
         empresa_nome = null, empresa_dominio = null, empresa_linkedin = null,
         id_na_fonte = 'lgpd:' || gen_random_uuid()::text,
         bloqueio = 'eliminacao_lgpd', atualizado_em = now()
   where id = any(v_hist);
  get diagnostics k = row_count; n := n || jsonb_build_object('historico_so_bloqueio', k);

  -- 10. Fotos da Central: a linha da pessoa sai; nas outras, só a célula que a cita.
  v_padrao := padrao_citacao(v_lap, v_slugs);
  update central_fotos f set conteudo = x.novo, assinatura = md5(x.novo::text)
    from (select f2.id, jsonb_limpa_pessoa(f2.conteudo, 0, v_lap, v_padrao, vp.nome) as novo
            from central_fotos f2
           where (v_padrao is not null and lower(f2.conteudo::text) ~ v_padrao)
              or (btrim(coalesce(vp.nome, '')) ~ '\S\s+\S' and position(lower(btrim(vp.nome)) in lower(f2.conteudo::text)) > 0)
              or exists (select 1 from unnest(v_lap) c where c ~ '^(linkedin|salesnav|linkedin_md5):' and position(lower(c) in lower(f2.conteudo::text)) > 0)) x
   where x.id = f.id and x.novo is distinct from f.conteudo;
  get diagnostics k = row_count; n := n || jsonb_build_object('fotos', k);

  -- 11. Auditoria: sai tudo o que é da pessoa e dos registros juntados, inclusive o que esta
  --     exclusão gerou. Compara direto com as chaves dela (sem normalizar linha a linha).
  delete from auditoria a
   where (a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]))
      or a.antes ->> 'pessoa_id' = any(v_ids::text[]) or a.depois ->> 'pessoa_id' = any(v_ids::text[])
      or (a.tabela = 'inscricoes' and a.chave ->> 'id' = any(v_ins::text[]))
      or (a.tabela = 'toques' and a.chave ->> 'id' = any(v_toq::text[]))
      or (a.tabela = 'respostas' and a.chave ->> 'id' = any(v_resp::text[]))
      or (a.tabela = 'reunioes' and a.chave ->> 'id' = any(v_reu::text[]))
      or (a.tabela = 'relacionamentos' and a.chave ->> 'id' = any(v_rel::text[]))
      or (a.tabela = 'relacionamento_interacoes' and a.chave ->> 'id' = any(v_int::text[]))
      or (a.tabela = 'sinais' and a.chave ->> 'id' = any(v_sin::text[]))
      or (a.tabela = 'sinal_evidencias' and a.chave ->> 'id' = any(v_evi::text[]))
      or (a.tabela = 'sinal_rascunhos' and a.chave ->> 'id' = any(v_ras::text[]))
      or (a.tabela = 's10_operacao_partes' and a.chave ->> 'id' = any(v_par::text[]))
      or (a.tabela = 'registros_fonte' and a.chave ->> 'id' = any(v_reg::text[]))
      or (a.tabela = 'responsaveis_marketing' and a.chave ->> 'id' = any(v_rm::text[]))
      or (a.tabela = 'contatos' and a.chave ->> 'id' = any(v_con::text[]))
      or (a.tabela = 'pessoas' and (a.antes ->> 'chave' = any(v_lap) or a.depois ->> 'chave' = any(v_lap)
                                 or 'apollo:' || (a.antes ->> 'apollo_id') = any(v_lap) or 'apollo:' || (a.depois ->> 'apollo_id') = any(v_lap)
                                 or 'hubspot:' || (a.antes ->> 'hubspot_id') = any(v_lap) or 'hubspot:' || (a.depois ->> 'hubspot_id') = any(v_lap)))
      or (a.tabela = 'contatos' and ('email:' || lower(btrim(a.antes ->> 'valor')) = any(v_lap)
                                  or 'email:' || lower(btrim(a.depois ->> 'valor')) = any(v_lap)))
      or (a.tabela = 'inscricoes' and a.chave ->> 'id' <> all(v_ins::text[])
          and (a.antes ->> 'pessoa_id' is null and a.depois ->> 'pessoa_id' is null)
          and (chave_lapide(a.antes ->> 'chave_contato') = any(v_lap) or chave_lapide(a.depois ->> 'chave_contato') = any(v_lap)));
  get diagnostics k = row_count; n := n || jsonb_build_object('auditoria_limpa', k);

  -- 12. O que fica para revisão manual: linhas de outras pessoas que citam esta.
  v_cit := citacoes_da_pessoa(vp.nome, v_lap, v_slugs);
  if cardinality(v_hist_rev) > 0 then
    v_cit := v_cit || jsonb_build_object('historico_contatos_com_chave_dela',
                        jsonb_build_object('quantidade', cardinality(v_hist_rev), 'ids', to_jsonb(v_hist_rev[1:100])));
  end if;

  insert into auditoria (tabela, chave, operacao, antes, depois, feito_por, origem)
  values ('pessoas', jsonb_build_object('id', vp.id), 'DELETE', null,
          n || jsonb_build_object('registros_juntados', cardinality(v_ids) - 1, 'outras_pessoas_conferidas', cardinality(coalesce(p_outras_pessoas, '{}')),
                                  'tabelas_para_revisar', (select coalesce(jsonb_agg(x order by x), '[]') from jsonb_object_keys(v_cit) x)),
          p_por, 'apagar_pessoa_lgpd: ' || p_motivo);

  perform set_config('app.apagar_de_vez', '', true);
  perform set_config('app.destravar', '', true);
  perform set_config('app.origem', '', true);
  perform set_config('app.usuario', '', true);

  return n || jsonb_build_object('registros_juntados', cardinality(v_ids) - 1, 'citacoes_para_revisar', v_cit);
end $$;
comment on function banco_central.apagar_pessoa_lgpd(bigint, text, text, bigint[]) is 'Exclusão de pessoa por LGPD (MOT-292). Numa transação: para se outro registro do banco tiver chave igual, ou nome e empresa iguais (empresa dos dois lados, sem perfis do LinkedIn diferentes e fora de p_outras_pessoas, os ids já conferidos como outra pessoa); grava a lápide com hash e segredo (chaves de hoje, antigas, de registros juntados e do histórico da pessoa, sem as que outra pessoa do histórico também tem); apaga de vez o outbound da pessoa, relacionamentos, partes do S10 com o perfil, registros de fonte, responsáveis de marketing e a pessoa (a cascata leva o resto); deixa os registros do histórico da pessoa só com o bloqueio (os de outro perfil com uma chave dela ficam intactos e vão para revisão); tira a linha da pessoa das fotos da Central e, nas outras linhas, só a célula que a cita; limpa a auditoria e deixa um registro só com contagens; devolve só contagens e os ids das linhas de outras pessoas que a citam, para revisão manual. O motivo não pode ter dado pessoal.';

-- 7. Segurança ----------------------------------------------------------------------------

do $$
declare f text;
begin
  foreach f in array array[
    'banco_central.email_lapide(text)', 'banco_central.nome_norm_lapide(text)', 'banco_central.empresa_norm_lapide(text)',
    'banco_central.chave_lapide(text)', 'banco_central.chaves_lapide(text,text[],text,text,text[])', 'banco_central.segredo_lapide()',
    'banco_central.hashes_lapide(text[])', 'banco_central.tem_lapide(text[])', 'banco_central.fn_barra_lapide()',
    'banco_central.regex_literal(text)', 'banco_central.celula_chave(text)', 'banco_central.padrao_citacao(text[],text[])',
    'banco_central.jsonb_limpa_pessoa(jsonb,integer,text[],text,text)', 'banco_central.jsonb_eh_grade(jsonb)',
    'banco_central.jsonb_tira_colunas(jsonb,integer[])', 'banco_central.indice_coluna(text)', 'banco_central.chaves_do_texto(text)',
    'banco_central.jsonb_tira_lapide(jsonb)', 'banco_central.citacoes_da_pessoa(text,text[],text[])',
    'banco_central.apagar_auditoria_citada(bigint[],text,text)', 'banco_central.chaves_do_historico(banco_central.historico_contatos)',
    'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])']
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;
