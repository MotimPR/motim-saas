-- Só para o ensaio fora do Supabase (run_local_2.sh e mutantes_2.py). Nunca rodar no Supabase.
-- Um substituto da banco_central.tem_lapide(text[]) da lgpd_1 (MOT-292), que a cockpit_4 (MOT-499) chama chave a chave
-- na banco_central.lapide_contem. Aqui ela não lê tabela nem segredo: diz true quando alguma chave, em minúsculas e sem
-- espaço nas pontas, é uma das duas chaves inventadas abaixo. Serve para o ensaio 4_lapide_contem.sql conferir o que é
-- da lapide_contem (a ordem das respostas, nulo, lista vazia, teto, dimensão, acesso); a normalização e o hash de
-- verdade da tem_lapide são conferidos na cadeia inteira, no s01/12_lapide_contem_e_filtro_unico.sql.
-- Sem tabela nova no banco_central: os ensaios 2 e 3 contam as colunas de todas as tabelas dele.

create function banco_central.tem_lapide(p_chaves text[])
returns boolean language sql immutable set search_path = pg_catalog as $$
  select coalesce(bool_or(lower(btrim(c)) in ('email:apagada@exemplo.test', 'linkedin:teste-apagada-inventado')), false)
  from unnest(coalesce(p_chaves, '{}')) c;
$$;

revoke all on function banco_central.tem_lapide(text[]) from public, anon, authenticated, service_role;
