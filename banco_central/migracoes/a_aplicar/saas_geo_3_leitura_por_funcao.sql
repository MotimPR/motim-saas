-- SaaS da MOTIM, parte 3: o app lê o GEO só por funções (MOT-422, para o app do MOT-419).
-- Nome no Supabase: saas_geo_3_leitura_por_funcao. Vem depois da saas_geo_2 (MOT-418, chave única de geo.respostas).
--
-- Por quê: na saas_geo_1, a conta logada tinha select nas tabelas de saas e geo, e a regra de acesso por linha
-- devolvia linha só para membro. Uma conta logada que não é membro ainda via o total de linhas de cada tabela pela
-- estimativa do PostgREST ("Prefer: count=planned"), e o Auth deste projeto aceita cadastro por e-mail e senha
-- (disable_signup falso, medido em 16/12/2026), então qualquer pessoa da internet vira "conta logada". Revisão
-- adversarial da PR 61, achado 2. Decisão do Felipe em 16/12/2026: o app lê só por funções, e a conta logada
-- perde o select direto.
--
-- O que muda:
--   - authenticated perde o select nas cinco tabelas de saas e geo que a saas_geo_1 liberou, uma por uma, sem
--     revoke amplo (anon já não tinha nada);
--   - duas funções novas, as únicas rotas de leitura do app:
--       geo.listar_rodadas()            as rodadas gravadas, por marca, com a data do painel mais novo de cada uma;
--       geo.ler_painel(marca, rodada)   o painel mais novo (por gerado_em) da rodada, com a leitura em JSON;
--     as duas devolvem zero linhas para quem não passa em saas.e_membro();
--   - as regras de acesso por linha da saas_geo_1 ficam como estão (sem efeito para authenticated sem select, mas
--     voltam a valer se alguém devolver o grant por engano).
--
-- Quem grava não muda: só a rodada agendada, com a chave secreta (service_role). O esquema banco_central não é tocado.

revoke select on table saas.membros from authenticated;
revoke select on table geo.rodadas from authenticated;
revoke select on table geo.respostas from authenticated;
revoke select on table geo.fontes from authenticated;
revoke select on table geo.paineis from authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.listar_rodadas()

create function geo.listar_rodadas()
returns table (marca text, rodada text, gravada_em timestamptz, painel_gerado_em timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select r.marca, r.rodada, r.gravada_em,
         (select max(p.gerado_em) from geo.paineis p where p.rodada_id = r.id)
  from geo.rodadas r
  where (select saas.e_membro())
  -- A ordem é a do Python (leitura.ultima_rodada): dia mais novo primeiro; no mesmo dia, a rodada sem sufixo (AAAA-MM-DD)
  -- vem antes das de sufixo, que são conferência; entre as de sufixo, o texto em ordem decrescente (o max do Python).
  order by r.marca, left(r.rodada, 10) desc, (length(r.rodada) = 10) desc, r.rodada desc;
$$;

comment on function geo.listar_rodadas() is
  'Rodadas gravadas, por marca, na ordem do Python (dia mais novo primeiro; no mesmo dia, a sem sufixo antes das de conferência), com a data do painel mais novo de cada uma (nula se a rodada não tem painel). Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS.';

revoke all on function geo.listar_rodadas() from public, anon;
grant execute on function geo.listar_rodadas() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- geo.ler_painel(marca, rodada)

create function geo.ler_painel(p_marca text, p_rodada text)
returns table (marca text, rodada text, versao_calculo text, gerado_em timestamptz, leitura jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select r.marca, r.rodada, p.versao_calculo, p.gerado_em, p.leitura
  from geo.rodadas r
  join geo.paineis p on p.rodada_id = r.id
  where (select saas.e_membro())
    and r.marca = p_marca
    and r.rodada = p_rodada
  order by p.gerado_em desc, p.id desc
  limit 1;
$$;

comment on function geo.ler_painel(text, text) is
  'O painel mais novo (por gerado_em) de uma rodada de uma marca, com a leitura calculada pelo Python. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS.';

revoke all on function geo.ler_painel(text, text) from public, anon;
grant execute on function geo.ler_painel(text, text) to authenticated;

-- Função nova nestes esquemas nasce com execute para public e vira rota /rpc para quem está logado: toda função nova
-- leva "revoke all on function ... from public, anon" e só o grant que precisa. O ensaio (casos g5 e g6) confere a lista
-- e o security definer com search_path vazio.
-- As duas não dão execute à service_role: a chave secreta não tem "sub", saas.e_membro() daria falso e a função
-- devolveria zero linhas, o que só engana quem tentar ler pelo backend (quem grava usa as tabelas direto).
