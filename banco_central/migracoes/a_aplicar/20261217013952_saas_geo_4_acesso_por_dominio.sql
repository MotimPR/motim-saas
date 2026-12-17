-- SaaS da MOTIM, parte 4: o acesso passa a ser de toda conta @motim.cc do Google Workspace da MOTIM (MOT-424).
-- Nome no Supabase: saas_geo_4_acesso_por_dominio. Vem depois da saas_geo_3 (leitura só por função).
--
-- Por quê: decisão do Felipe em 17/12/2026, à pergunta "Quem pode ver o painel de GEO?": "Qualquer @motim.cc". Até aqui,
-- saas.e_membro() exigia também uma linha ativa em saas.membros. Esta versão substitui a da PR 78, que não foi aplicada:
-- a revisão N3 da PR 78 (achado 72) mostrou que uma porta de e-mail e senha aceita a senha de quem criou a conta, bastando
-- o dono da caixa clicar no link de confirmação (o clique confirma o endereço e não troca a senha), ou a caixa ser um
-- grupo, um alias ou um encaminhamento. Decisões do Felipe em 17/12/2026: só Google, com o provedor Email do Auth
-- desligado no painel; as 4 contas por e-mail de setembro (de quando o workspace.motim.cc usava este Auth) não são
-- apagadas, e a identidade de e-mail antiga delas é tolerada ao lado de um Google válido (ver abaixo).
--
-- Quem é membro agora (saas.e_membro), tudo junto:
--   - a conta logada existe, não foi apagada, não está banida, não é anônima nem de SSO;
--   - o e-mail da conta (auth.users.email) é @motim.cc: só ASCII, com o domínio exato no fim (motim.cc, em maiúsculas
--     ou minúsculas; motim.cc.evil.com, evilmotim.cc e sub.motim.cc não passam);
--   - a conta tem uma identidade do Google válida: provider = 'google', o mesmo e-mail da conta, só ASCII,
--     email_verified verdadeiro e a claim hd igual a motim.cc. O hd só existe em conta do Google
--     Workspace da organização e só vem do ID token assinado pelo Google, que o Auth guarda em
--     identity_data.custom_claims; uma conta pessoal do Google criada com um endereço @motim.cc chega sem hd. O hd que
--     o app manda na URL do login é só dica e não protege;
--   - TODA identidade da conta é um Google válido ou a identidade de e-mail antiga da própria conta: provider =
--     'email', criada antes de 17/12/2026 e com o mesmo e-mail da conta. É o caso das contas de setembro: o primeiro
--     login pelo Google liga a identidade do Google à conta de e-mail de mesmo endereço, que passa a ter as duas. Com o
--     provedor Email desligado, a senha dessa identidade não entra. Identidade de e-mail criada depois do corte nunca
--     passa, mesmo que o provedor Email seja religado; identidade de outro provedor (telefone, um OIDC ligado um dia),
--     mesmo com hd, tira a conta inteira;
--   - não há linha em saas.membros com ativo = false para o e-mail da conta.
-- saas.membros deixa de ser exigida: vira o registro dos papéis e a lista de quem foi tirado (ativo = false).
--
-- Como se tira o acesso de alguém (o Auth não faz isso sozinho quando a pessoa sai da MOTIM): o refresh token do
-- Supabase não consulta o Google de novo, e o hd guardado só muda num login novo pelo Google. Por isso, para quem sai,
-- as duas coisas: uma linha com ativo = false em saas.membros (tira na hora, em toda consulta) e o banimento da conta no
-- Auth com o encerramento das sessões. Senha não entra: com o provedor Email desligado, o login por senha é recusado
-- pelo Auth. Se o provedor Email for religado um dia, a senha das 4 contas de setembro volta a entrar nelas (e com ela o
-- achado 72 da PR 78 para essas 4); a de qualquer conta nova, não.
--
-- O que não muda: as assinaturas, o security definer com search_path vazio, os grants (authenticated e service_role
-- executam, anon não), as regras de acesso por linha e as funções de leitura da saas_geo_3. O esquema banco_central
-- não é tocado.

create or replace function saas.e_membro() returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select true
    from auth.users u
    where u.id = auth.uid()
      and u.deleted_at is null
      and (u.banned_until is null or u.banned_until <= now())
      and not u.is_anonymous
      and not u.is_sso_user
      and u.email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
      and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\.cc$'
      -- pelo menos uma identidade do Google; que ela seja válida, a cláusula de baixo garante para toda identidade
      and exists (select 1 from auth.identities g where g.user_id = u.id and g.provider = 'google')
      and not exists (
        select 1
        from auth.identities i
        where i.user_id = u.id
          and not coalesce((
            (i.provider = 'google'
             and (i.identity_data ->> 'email') ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
             and lower(i.identity_data ->> 'email') = lower(u.email)
             and lower(i.identity_data ->> 'email_verified') = 'true'
             and (i.identity_data -> 'custom_claims' ->> 'hd') = 'motim.cc')
            or
            (i.provider = 'email'
             and i.created_at < '2026-12-17 00:00:00+00'
             and lower(i.identity_data ->> 'email') = lower(u.email))
          ), false)
      )
      and not exists (
        select 1
        from saas.membros m
        where not m.ativo
          and m.email = lower(u.email)
      )
    limit 1
  ), false);
$$;

comment on function saas.e_membro() is
  'Verdadeiro para a conta logada com e-mail @motim.cc que tem um Google com o mesmo e-mail, email_verified e hd motim.cc, em que toda outra identidade é um Google assim ou a identidade de e-mail da própria conta criada antes de 17/12/2026, sem linha inativa em saas.membros (MOT-424, decisão do Felipe em 17/12/2026: qualquer @motim.cc, só pelo Google). Base de toda regra de acesso de saas e geo.';

revoke all on function saas.e_membro() from public, anon;
grant execute on function saas.e_membro() to authenticated, service_role;

comment on table saas.membros is
  'Papéis do time no SaaS da MOTIM e quem foi tirado. Não é exigida para entrar: toda conta @motim.cc do Google Workspace da MOTIM entra (saas.e_membro). Uma linha com ativo = false tira o acesso daquele e-mail na hora; para quem sai da MOTIM, também banir a conta no Auth e encerrar as sessões. Só o Felipe inclui, muda e tira, por SQL.';
