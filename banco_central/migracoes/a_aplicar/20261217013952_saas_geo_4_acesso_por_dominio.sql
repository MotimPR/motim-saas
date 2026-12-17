-- SaaS da MOTIM, parte 4: o acesso passa a ser de toda conta @motim.cc confirmada, por Google ou por e-mail (MOT-424).
-- Nome no Supabase: saas_geo_4_acesso_por_dominio. Vem depois da saas_geo_3 (leitura só por função).
--
-- Por quê: decisão do Felipe em 17/12/2026, à pergunta "Quem pode ver o painel de GEO?": "Qualquer @motim.cc". Até aqui,
-- saas.e_membro() exigia uma linha ativa em saas.membros, uma identidade do Google e nenhuma identidade de outro
-- provedor. Quem tem conta por e-mail e senha neste Auth (as contas de setembro, criadas quando o workspace.motim.cc
-- usava este projeto) ficava de fora: o login do SaaS é só pelo Google, e o primeiro login liga a identidade do Google
-- à conta de mesmo e-mail, que passa a ter duas identidades.
--
-- Quem é membro agora (saas.e_membro), tudo junto:
--   - a conta logada existe, não foi apagada, não está banida, não é anônima nem de SSO;
--   - o e-mail da conta (auth.users.email) é @motim.cc: só ASCII, com o domínio exato no fim (motim.cc, em maiúsculas
--     ou minúsculas; motim.cc.evil.com, evilmotim.cc e sub.motim.cc não passam);
--   - a conta tem pelo menos uma identidade, e TODA identidade dela passa numa das duas portas:
--       Google:  e-mail @motim.cc, email_verified verdadeiro e a claim hd do Google igual a motim.cc (hd só existe em
--                conta do Google Workspace da organização; uma conta pessoal do Google criada com um endereço
--                @motim.cc chega com email_verified e sem hd). O hd que o app manda na URL do login é só dica e não
--                protege: o que vale é o hd do token, que o Auth guarda em identity_data.custom_claims;
--       e-mail:  o e-mail da identidade é o da conta, e a conta foi confirmada por um link enviado ao endereço
--                (confirmation_sent_at preenchido e email_confirmed_at depois dele). Conta confirmada sem envio de
--                link, que é o que acontece se "Confirm email" for desligado no Auth, não passa (com
--                confirmation_sent_at ou email_confirmed_at nulo a comparação dá nulo, e o coalesce faz dela falso);
--     uma identidade que não passa (de outro provedor, sem verificação, de outro domínio) tira a conta inteira: é o
--     caso da conta por senha criada por outra pessoa com o e-mail de alguém, que recebe a identidade do Google do
--     dono no primeiro login dele (revisão da PR 61, achado 1);
--   - não há linha em saas.membros com ativo = false para o e-mail da conta ou de uma identidade dela.
-- saas.membros deixa de ser exigida: vira o registro dos papéis e a lista de quem foi tirado (ativo = false), que é
-- como se tira o acesso de quem sai da MOTIM e ainda tem senha neste Auth (a conta do Google Workspace suspensa já não
-- entra, a senha continua entrando).
--
-- O que impede a conta falsa por e-mail é o Auth: com "Confirm email" ligado (mailer_autoconfirm falso, medido em
-- 17/12/2026 pela API pública de configuração do Auth), o cadastro e a troca de e-mail só valem depois do clique no
-- link enviado ao endereço novo. A regra acima fecha o cadastro mesmo se essa opção for desligada; a troca de e-mail
-- de uma conta já confirmada, com a opção desligada, não fica fechada por ela. Ver a PR.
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
      and exists (select 1 from auth.identities i where i.user_id = u.id)
      and not exists (
        select 1
        from auth.identities i
        where i.user_id = u.id
          and not coalesce((
            (i.identity_data ->> 'email') ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'
            and lower(i.identity_data ->> 'email') ~ '^[a-z0-9._%+-]+@motim\.cc$'
            and (
              (i.provider = 'google'
               and lower(i.identity_data ->> 'email_verified') = 'true'
               and (i.identity_data -> 'custom_claims' ->> 'hd') = 'motim.cc')
              or
              (i.provider = 'email'
               and lower(i.identity_data ->> 'email') = lower(u.email)
               and u.email_confirmed_at >= u.confirmation_sent_at)
            )
          ), false)
      )
      and not exists (
        select 1
        from saas.membros m
        where not m.ativo
          and (m.email = lower(u.email)
               or m.email in (select lower(i.identity_data ->> 'email') from auth.identities i where i.user_id = u.id))
      )
    limit 1
  ), false);
$$;

comment on function saas.e_membro() is
  'Verdadeiro para a conta logada com e-mail @motim.cc em que toda identidade é do Google (email_verified e hd motim.cc) ou de e-mail confirmado por link, sem linha inativa em saas.membros (MOT-424, decisão do Felipe em 17/12/2026). Base de toda regra de acesso de saas e geo.';

revoke all on function saas.e_membro() from public, anon;
grant execute on function saas.e_membro() to authenticated, service_role;

comment on table saas.membros is
  'Papéis do time no SaaS da MOTIM e quem foi tirado. Não é exigida para entrar: toda conta @motim.cc confirmada entra (saas.e_membro). Uma linha com ativo = false tira o acesso daquele e-mail. Só o Felipe inclui, muda e tira, por SQL.';
