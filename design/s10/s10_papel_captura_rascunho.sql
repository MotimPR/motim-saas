-- Migração do S10: papel restrito do coletor (RASCUNHO para revisão).
--
-- Aplicada depois da migração de captura do S10 e da base do motor de sinais,
-- com o OK do Felipe. O papel só executa a função de carga: não lê nenhuma
-- tabela nem visão. Nasce sem login; a senha é definida pelo Felipe no painel
-- do Supabase, e a conexão vira segredo no GitHub. Nada disso passa pelo
-- repositório nem pelo chat.

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 's10_captura') then
        create role s10_captura nologin;
    end if;
end $$;
grant usage on schema banco_central to s10_captura;
grant execute on function banco_central.s10_carga(jsonb) to s10_captura;
