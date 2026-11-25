-- Migração banco_central_nome_sem_simbolos (versão 20261119195307).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

create or replace function banco_central.pessoas_limpa_nome()
returns trigger language plpgsql set search_path to 'banco_central', 'pg_temp' as $$
begin
  if new.nome is not null then
    new.nome := btrim(regexp_replace(regexp_replace(new.nome,
      '[\U0001F000-\U0001FAFF☀-➿←-⇿∀-⋿⌀-⏿⬀-⯿️‍]', '', 'g'), '\s{2,}', ' ', 'g'));
    if new.nome = '' then new.nome := '(sem nome no export)'; end if;
  end if;
  -- endereço ou chave do LinkedIn com símbolo que sugere dado sensível (bandeira, punho, símbolo maçônico): chave vira hash e o endereço sai
  if coalesce(new.linkedin_url, '') ~* '%f0%9f%8f%b3|%e2%9c%8a|%e2%88%b4|🏳|✊|∴'
     or coalesce(new.chave, '') ~* '%f0%9f%8f%b3|%e2%9c%8a|%e2%88%b4|🏳|✊|∴' then
    new.chave := 'linkedin_md5:' || md5(new.chave);
    new.linkedin_url := null;
  end if;
  return new;
end $$;
drop trigger if exists pessoas_limpa_nome on banco_central.pessoas;
create trigger pessoas_limpa_nome before insert or update of nome, chave, linkedin_url on banco_central.pessoas
  for each row execute function banco_central.pessoas_limpa_nome();
revoke all on function banco_central.pessoas_limpa_nome() from public, anon, authenticated;
