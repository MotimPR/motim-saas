-- Só para o ensaio fora do Supabase (run_local.sh, etapa 4, e mutantes_5.py), depois do privilégio padrão hostil de
-- saas_clipping/ e antes da saas_geo_5. Nunca rodar no Supabase.
-- O formato do Supabase: o privilégio padrão dá tudo à service_role (medido em pg_default_acl, no esquema public, em
-- 17/12/2026: supabase_admin dá service_role=arwdDxtm e postgres dá service_role=Dxtm). Com ele aqui, a service_role
-- nasce com delete e truncate nas tabelas novas, e o revoke da saas_geo_5 que a esquecer é pego no k5 (revisão da PR 104).
alter default privileges for role postgres grant all on tables to service_role;
alter default privileges for role postgres grant all on sequences to service_role;
alter default privileges for role postgres grant execute on functions to service_role;
