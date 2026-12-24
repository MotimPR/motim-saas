-- Só para o ensaio fora do Supabase (run_local_2.sh e mutantes_2.py). Nunca rodar no Supabase.
-- A banco_central.texto_sem_conexao(text) da repositorio_19 (MOT-540), igual à de produção, que a cockpit_6 (MOT-478)
-- chama para reconhecer a ligação que não completou. A regra dela é conferida no copia_diaria/3_sem_conexao.sql.
create function banco_central.texto_sem_conexao(p_texto text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(regexp_replace(lower(normalize(p_texto, NFD)), '[^a-z0-9]+', '', 'g') = 'semconexao', false);
$$;

revoke all on function banco_central.texto_sem_conexao(text) from public, anon, authenticated, service_role;
