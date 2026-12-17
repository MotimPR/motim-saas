-- Só para o ensaio fora do Supabase (run_local.sh, etapa 4, e mutantes_5.py), logo antes da saas_geo_5. Nunca rodar no
-- Supabase.
-- Tira uma foto do catálogo: tabelas, views, sequências e índices com o acl, colunas com acl, funções com o acl e o
-- security definer, políticas, gatilhos que não são internos, privilégios padrão e o acl dos esquemas. O caso k9 do
-- ensaio 5 compara a foto de depois com esta e confere que a diferença é exatamente o que a saas_geo_5 cria (revisão
-- da PR 104: view, matview, função ou gatilho criados fora das três tabelas passavam pelo ensaio).
-- O esquema ensaio_foto fica fora da foto.
create schema ensaio_foto;

create function ensaio_foto.foto() returns setof text language sql stable as $f$
  select format('class %s.%s %s %s', n.nspname, c.relname, c.relkind, coalesce(c.relacl::text, '-'))
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast', 'ensaio_foto')
      and n.nspname !~ '^pg_(temp|toast_temp)_'
  union all
  select format('coluna %s.%s.%s %s', n.nspname, c.relname, a.attname, a.attacl::text)
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
    where a.attacl is not null and n.nspname not in ('pg_catalog', 'information_schema', 'ensaio_foto')
  union all
  select format('funcao %s %s %s', p.oid::regprocedure, coalesce(p.proacl::text, '-'), p.prosecdef)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname not in ('pg_catalog', 'information_schema', 'ensaio_foto')
  union all
  select format('politica %s.%s %s %s %s %s', pl.polrelid::regclass, pl.polname, pl.polcmd, pl.polpermissive,
                pl.polroles::regrole[]::text, coalesce(pg_get_expr(pl.polqual, pl.polrelid), '-'))
    from pg_policy pl
  union all
  select format('gatilho %s.%s %s', t.tgrelid::regclass, t.tgname, t.tgfoid::regprocedure)
    from pg_trigger t where not t.tgisinternal
  union all
  select format('padrao %s %s %s %s', d.defaclrole::regrole, coalesce(d.defaclnamespace::regnamespace::text, '*'),
                d.defaclobjtype, d.defaclacl::text)
    from pg_default_acl d
  union all
  select format('esquema %s %s', n.nspname, coalesce(n.nspacl::text, '-'))
    from pg_namespace n where n.nspname <> 'ensaio_foto'
$f$;

create table ensaio_foto.antes as select linha from ensaio_foto.foto() as linha;
