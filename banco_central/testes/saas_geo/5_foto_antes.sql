-- Só para o ensaio fora do Supabase (run_local.sh, etapa 4, e mutantes_5.py), logo antes da saas_geo_5. Nunca rodar no
-- Supabase.
-- Tira uma foto do catálogo. O caso k9 do ensaio 5 compara a foto de depois com esta e confere que a diferença é
-- exatamente o que a saas_geo_5 cria. A foto cobre o que a migração cria e também mudança em objeto que já existia
-- (revisões da PR 104):
--   - tabelas, views, sequências e índices: acl, dono, RLS ligada e forçada, opções de armazenamento;
--   - colunas com acl; colunas de tabelas, views e tipos compostos: tipo, not null, identidade, gerada e default;
--   - restrições (de tabela e de domínio): tipo, validada e a definição;
--   - funções: acl, security definer, dono, md5 do corpo, configuração (search_path), leakproof, volatilidade, strict,
--     paralelismo e o tipo de resultado;
--   - políticas (com o using e o with check); gatilhos (com o estado); regras; privilégios padrão;
--   - esquemas (dono e acl); tipos fora das tabelas (domínio, enum, intervalo), com dono e acl;
--   - publicações e o que elas publicam; gatilhos de evento; extensões; objetos grandes (dono e acl);
--   - papéis (atributos, como bypassrls), quem é membro de quem, a configuração de papel (alter role ... set) e o acl
--     de parâmetros.
-- O esquema ensaio_foto fica fora da foto.
create schema ensaio_foto;

create function ensaio_foto.foto() returns setof text language sql stable as $f$
  select format('class %s.%s %s %s dono=%s rls=%s/%s opc=%s', n.nspname, c.relname, c.relkind,
                coalesce(c.relacl::text, '-'), c.relowner::regrole, c.relrowsecurity, c.relforcerowsecurity,
                coalesce(c.reloptions::text, '-'))
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'ensaio_foto')
      and n.nspname !~ '^pg_(temp|toast_temp)_'
  union all
  select format('coluna %s.%s.%s %s', n.nspname, c.relname, a.attname, a.attacl::text)
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
    where a.attacl is not null and n.nspname not in ('pg_catalog', 'information_schema', 'ensaio_foto')
  union all
  select format('atributo %s.%s.%s %s notnull=%s ident=%s ger=%s padrao=%s', n.nspname, c.relname, a.attname,
                format_type(a.atttypid, a.atttypmod), a.attnotnull, coalesce(nullif(a.attidentity::text, ''), '-'),
                coalesce(nullif(a.attgenerated::text, ''), '-'), coalesce(pg_get_expr(ad.adbin, ad.adrelid), '-'))
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
    left join pg_attrdef ad on ad.adrelid = a.attrelid and ad.adnum = a.attnum
    where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v', 'm', 'f', 'c')
      and n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'ensaio_foto')
  union all
  select format('restricao %s %s %s validada=%s %s',
                case when co.conrelid <> 0 then co.conrelid::regclass::text else co.contypid::regtype::text end,
                co.conname, co.contype, co.convalidated, pg_get_constraintdef(co.oid))
    from pg_constraint co join pg_namespace n on n.oid = co.connamespace
    where n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'ensaio_foto')
  union all
  select format('funcao %s %s %s dono=%s corpo=%s conf=%s leakproof=%s vol=%s strict=%s par=%s ret=%s',
                p.oid::regprocedure, coalesce(p.proacl::text, '-'), p.prosecdef, p.proowner::regrole,
                md5(coalesce(p.prosrc, '')), coalesce(p.proconfig::text, '-'), p.proleakproof, p.provolatile,
                p.proisstrict, p.proparallel, coalesce(pg_get_function_result(p.oid), '-'))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname not in ('pg_catalog', 'information_schema', 'ensaio_foto')
  union all
  select format('politica %s.%s %s %s %s %s %s', pl.polrelid::regclass, pl.polname, pl.polcmd, pl.polpermissive,
                pl.polroles::regrole[]::text, coalesce(pg_get_expr(pl.polqual, pl.polrelid), '-'),
                coalesce(pg_get_expr(pl.polwithcheck, pl.polrelid), '-'))
    from pg_policy pl
  union all
  select format('gatilho %s.%s %s %s', t.tgrelid::regclass, t.tgname, t.tgfoid::regprocedure, t.tgenabled)
    from pg_trigger t where not t.tgisinternal
  union all
  select format('regra %s.%s %s %s', rw.ev_class::regclass, rw.rulename, rw.ev_type, rw.is_instead)
    from pg_rewrite rw join pg_class c on c.oid = rw.ev_class join pg_namespace n on n.oid = c.relnamespace
    where rw.rulename <> '_RETURN' and n.nspname not in ('pg_catalog', 'information_schema', 'ensaio_foto')
  union all
  select format('padrao %s %s %s %s', d.defaclrole::regrole, coalesce(d.defaclnamespace::regnamespace::text, '*'),
                d.defaclobjtype, d.defaclacl::text)
    from pg_default_acl d
  union all
  select format('esquema %s dono=%s %s', n.nspname, n.nspowner::regrole, coalesce(n.nspacl::text, '-'))
    from pg_namespace n where n.nspname <> 'ensaio_foto' and n.nspname !~ '^pg_(temp|toast_temp)_'
  union all
  -- Tipos fora do catálogo que não são a linha de uma tabela, de uma view ou de um índice, nem um array.
  select format('tipo %s.%s %s dono=%s %s', n.nspname, t.typname, t.typtype, t.typowner::regrole,
                coalesce(t.typacl::text, '-'))
    from pg_type t join pg_namespace n on n.oid = t.typnamespace
    left join pg_class c on c.oid = t.typrelid
    where n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'ensaio_foto')
      and t.typcategory <> 'A' and (t.typrelid = 0 or c.relkind = 'c')
  union all
  select format('publicacao %s dono=%s todas=%s %s%s%s%s', p.pubname, p.pubowner::regrole, p.puballtables,
                p.pubinsert, p.pubupdate, p.pubdelete, p.pubtruncate)
    from pg_publication p
  union all
  select format('publicacao_tabela %s %s', p.pubname, pr.prrelid::regclass)
    from pg_publication_rel pr join pg_publication p on p.oid = pr.prpubid
  union all
  select format('publicacao_esquema %s %s', p.pubname, pn.pnnspid::regnamespace)
    from pg_publication_namespace pn join pg_publication p on p.oid = pn.pnpubid
  union all
  select format('gatilho_evento %s %s %s %s', e.evtname, e.evtevent, e.evtfoid::regprocedure, e.evtenabled)
    from pg_event_trigger e
  union all
  select format('extensao %s %s %s dono=%s', x.extname, x.extversion, x.extnamespace::regnamespace,
                x.extowner::regrole)
    from pg_extension x
  union all
  select format('objeto_grande %s dono=%s %s', l.oid, l.lomowner::regrole, coalesce(l.lomacl::text, '-'))
    from pg_largeobject_metadata l
  union all
  select format('papel %s super=%s herda=%s cria_papel=%s cria_banco=%s login=%s replica=%s bypassrls=%s',
                r.rolname, r.rolsuper, r.rolinherit, r.rolcreaterole, r.rolcreatedb, r.rolcanlogin,
                r.rolreplication, r.rolbypassrls)
    from pg_roles r
  union all
  select format('membro %s em %s admin=%s herda=%s set=%s', m.member::regrole, m.roleid::regrole, m.admin_option,
                m.inherit_option, m.set_option)
    from pg_auth_members m
  union all
  select format('parametro %s %s', pa.parname, pa.paracl::text)
    from pg_parameter_acl pa
  union all
  -- O banco pelo nome: o oid muda a cada banco novo dos mutantes.
  select format('config_papel %s %s %s', case when s.setrole = 0 then '*' else s.setrole::regrole::text end,
                coalesce(d.datname, '*'), s.setconfig::text)
    from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase
$f$;

create table ensaio_foto.antes as select linha from ensaio_foto.foto() as linha;
