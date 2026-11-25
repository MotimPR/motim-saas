-- Migração do S10: papel restrito do coletor (RASCUNHO para revisão).
--
-- Aplicada depois da migração de captura do S10, com o OK do growth. O papel
-- nasce sem login; a senha é definida pelo growth no painel do Supabase, e a
-- conexão vira segredo no GitHub. Nada disso passa pelo repositório nem pelo
-- chat.
--
-- O papel NÃO recebe uso do esquema banco_central. Ele só enxerga um esquema
-- próprio, s10_coletor, com uma função só, que repassa o lote para a
-- banco_central.s10_carga. Assim o coletor não executa nenhuma função do
-- banco_central, nem as que existem hoje nem as que forem criadas depois sem o
-- revoke (as security definer, como restaurar, destravar e juntar_empresas,
-- entre elas).
--
-- Por que não um revoke de privilégio padrão: o Postgres não deixa tirar, por
-- esquema, o EXECUTE que toda função nova dá a PUBLIC. "alter default
-- privileges in schema ... revoke execute on functions from public" não tem
-- efeito (conferido num Postgres 16: a função criada depois continua
-- executável). Só o revoke global, sem "in schema", funciona, e ele vale para
-- todos os esquemas do banco: é decisão do repositório, não desta migração.
--
-- Cuidado: pelo mesmo EXECUTE padrão de PUBLIC, toda função criada no futuro
-- dentro de s10_coletor fica executável pelo s10_captura. O esquema guarda só
-- a função carga; função nova ali precisa de "revoke ... from public"
-- explícito, como a de baixo.

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 's10_captura') then
        create role s10_captura nologin;
    end if;
end $$;

create schema s10_coletor;
revoke all on schema s10_coletor from public, anon, authenticated, service_role;

create function s10_coletor.carga(p jsonb) returns jsonb
    language sql security definer set search_path = '' as $$
    select banco_central.s10_carga(p)
$$;
revoke all on function s10_coletor.carga(jsonb) from public, anon, authenticated, service_role;

grant usage on schema s10_coletor to s10_captura;
grant execute on function s10_coletor.carga(jsonb) to s10_captura;
