-- SaaS da MOTIM, Links de PR, parte 8: o tier efetivo de todas as matérias de um cliente, numa leitura só (MOT-519).
-- Nome no Supabase: saas_clipping_8_tier_em_lote. Vem depois da saas_clipping_4 (MOT-511), de quem usa a regra.
--
-- Por quê: a tela "O mês pronto" calcula o tier no app ("matéria, senão o padrão do veículo") e não conhece as exceções por
-- cliente e por setor. Com a primeira exceção gravada, a tela e clipping.tier_efetivo dariam tiers diferentes. A
-- tier_efetivo recebe uma matéria por chamada; a tela precisa de todas as do cliente.
--
-- O que muda: só entra clipping.listar_tiers(marca), leitura para membro. A regra das camadas continua num lugar só,
-- clipping.tier_calculado. Nenhuma tabela, coluna, dado ou função existente muda.
--
-- A lista traz todo tipo de conteúdo. O que conta em cada indicador é regra do app (DECIDIDO pelo Felipe em 24/12/2026,
-- MOT-519: em Tier 1 e Tier 2, só o tipo matéria).
--
-- Quem lê: authenticated executa, e quem não é membro recebe zero linhas; anon e service_role não executam.
-- Os esquemas banco_central, saas e geo não são tocados.

create function clipping.listar_tiers(p_marca text)
returns table (materia_id bigint, tier smallint, subtipo_tier2 text, camada text)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id, t.tier, t.subtipo_tier2, t.camada
    from clipping.materias m
    cross join lateral clipping.tier_calculado(m.marca, m.veiculo_id, m.tier) t
   where (select saas.e_membro())
     and m.marca = p_marca
     and m.excluida_em is null
   order by m.id;
$$;

comment on function clipping.listar_tiers(text) is
  'Uma linha por matéria não excluída do cliente, por id: o tier efetivo, o subtipo do Tier 2 e a camada que decidiu, como clipping.tier_efetivo (nulos quando nenhuma camada tem tier). Zero linhas para quem não é membro.';

revoke all on function clipping.listar_tiers(text) from public, anon, authenticated, service_role;
grant execute on function clipping.listar_tiers(text) to authenticated;
