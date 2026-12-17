-- Só para o ensaio fora do Supabase (run_local.sh e mutantes_1.py), depois da saas_geo_4 e antes da saas_clipping_1.
-- Nunca rodar no Supabase.
-- O pior caso de privilégio padrão: todo esquema, tabela, sequência e função nova do dono nasce com tudo para public,
-- anon e authenticated. Em 17/12/2026 o projeto não tinha nada disso fora de public, storage e dos esquemas do Supabase
-- [medido em pg_default_acl]; com ele aqui, os revokes da saas_clipping_1 precisam fazer efeito, e o ensaio pega o
-- revoke que faltar.
alter default privileges for role postgres grant all on tables to public, anon, authenticated;
alter default privileges for role postgres grant all on sequences to public, anon, authenticated;
alter default privileges for role postgres grant execute on functions to public, anon, authenticated;
alter default privileges for role postgres grant usage, create on schemas to public, anon, authenticated;
