-- Migração repositorio_4_tipo_motor_e_juntar_empresas (versão 20261124215936).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

-- Repositório de dados, parte 4: tipo de carga do motor de sinais e junção de empresas em dobro.
-- Decisões do growth em 24/11/2026: as cargas do motor (S01, S10 e os próximos) ganham o tipo motor_sinais;
-- empresa em dobro é juntada por uma função única, usada pela limpeza do pool (MOT-280) e pelo card de qualidade (MOT-291).

-- 1. Tipo de carga do motor
alter table banco_central.cargas drop constraint cargas_tipo_check;
alter table banco_central.cargas add constraint cargas_tipo_check
  check (tipo in ('carga_central', 'copia_diaria', '<planilha_ + nome do CEO>', 'hubspot', 'manual', 'motor_sinais'));

-- 2. Junção de empresas em dobro
-- Passa tudo o que aponta para a empresa que sai (pessoas, inscrições, sinais, vínculos, listas, registros de fonte,
-- responsáveis de marketing e a v0) para a que fica, completa só o que falta na que fica, guarda na observação o
-- nome, o id e a chave da que saiu, e apaga a que saiu. Cada passo fica na auditoria, com a origem
-- "juntar_empresas: <motivo>", e a empresa apagada volta por banco_central.restaurar se preciso.
create or replace function banco_central.juntar_empresas(p_fica bigint, p_sai bigint, p_motivo text, p_por text)
returns jsonb language plpgsql security definer set search_path = banco_central, pg_catalog as $$
declare
  f banco_central.empresas%rowtype;
  s banco_central.empresas%rowtype;
  r jsonb := '{}'::jsonb;
  c int;
begin
  if p_fica is null or p_sai is null or p_fica = p_sai then raise exception 'Informe duas empresas diferentes'; end if;
  if coalesce(btrim(p_motivo), '') = '' or coalesce(btrim(p_por), '') = '' then
    raise exception 'Informe o motivo e quem decidiu';
  end if;
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', 'juntar_empresas: ' || p_motivo, true);
  perform set_config('app.destravar', 'on', true);  -- inscrição de cadência fechada também muda de empresa

  select * into f from banco_central.empresas where id = p_fica for update;
  if not found then raise exception 'Empresa % (fica) não existe', p_fica; end if;
  select * into s from banco_central.empresas where id = p_sai for update;
  if not found then raise exception 'Empresa % (sai) não existe', p_sai; end if;

  update banco_central.pessoas set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('pessoas', c);
  update banco_central.inscricoes set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('inscricoes', c);
  update banco_central.sinais set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('sinais', c);
  update banco_central.registros_fonte set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('registros_fonte', c);
  update banco_central.responsaveis_marketing set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('responsaveis_marketing', c);

  -- vínculo atual repetido (mesma pessoa e cargo nas duas): o da que sai deixa de ser atual
  update banco_central.vinculos v set atual = false, fim = coalesce(v.fim, current_date)
   where v.empresa_id = p_sai and v.atual
     and exists (select 1 from banco_central.vinculos w where w.pessoa_id = v.pessoa_id and w.empresa_id = p_fica
                   and w.atual and coalesce(w.cargo, '') = coalesce(v.cargo, ''));
  update banco_central.vinculos set empresa_id = p_fica where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('vinculos', c);

  insert into banco_central.empresa_lista (empresa_id, lista_id, prioridade, rotulo, entrou_em)
  select p_fica, el.lista_id, el.prioridade, el.rotulo, el.entrou_em
    from banco_central.empresa_lista el where el.empresa_id = p_sai
  on conflict (empresa_id, lista_id) do nothing;
  delete from banco_central.empresa_lista where empresa_id = p_sai;
  get diagnostics c = row_count; r := r || jsonb_build_object('listas', c);

  delete from banco_central.marcacoes_v0 m
   where m.empresa_id = p_sai
     and exists (select 1 from banco_central.marcacoes_v0 x where x.empresa_id = p_fica
                   and coalesce(x.pessoa_id, 0) = coalesce(m.pessoa_id, 0) and x.lista = m.lista);
  update banco_central.marcacoes_v0 set empresa_id = p_fica where empresa_id = p_sai;

  delete from banco_central.empresas where id = p_sai;

  update banco_central.empresas e set
    chave = case when f.chave_fraca and not s.chave_fraca then s.chave else e.chave end,
    chave_fraca = f.chave_fraca and s.chave_fraca,
    dominio = coalesce(e.dominio, s.dominio),
    linkedin_url = coalesce(e.linkedin_url, s.linkedin_url),
    funcionarios = coalesce(e.funcionarios, s.funcionarios),
    porte_faixa = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(s.porte_faixa, e.porte_faixa) else e.porte_faixa end,
    porte_fonte = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(s.porte_fonte, e.porte_fonte) else e.porte_fonte end,
    porte_em = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(s.porte_em, e.porte_em) else e.porte_em end,
    setor = coalesce(e.setor, s.setor),
    setor_fonte = case when e.setor is null then s.setor_fonte else e.setor_fonte end,
    cidade = coalesce(e.cidade, s.cidade),
    pais = coalesce(e.pais, s.pais),
    icp = case when e.icp is null or e.icp = 'sem_dado' then coalesce(s.icp, e.icp) else e.icp end,
    hubspot_id = coalesce(e.hubspot_id, s.hubspot_id),
    apollo_id = coalesce(e.apollo_id, s.apollo_id),
    situacao_hubspot = coalesce(e.situacao_hubspot, s.situacao_hubspot),
    warm_leads_prioridade = coalesce(e.warm_leads_prioridade, s.warm_leads_prioridade),
    warm_leads_rotulo = coalesce(e.warm_leads_rotulo, s.warm_leads_rotulo),
    agencia_ou_time_pr = coalesce(e.agencia_ou_time_pr, s.agencia_ou_time_pr),
    crescimento_12m = coalesce(e.crescimento_12m, s.crescimento_12m),
    observacoes = concat_ws(' | ', e.observacoes,
      'Juntada em ' || to_char(current_date, 'DD/MM/YYYY') || ' com "' || s.nome || '" (id ' || s.id || ', chave ' || s.chave || '): ' || btrim(p_motivo)),
    atualizado_em = now()
  where e.id = p_fica;

  return r || jsonb_build_object('fica', p_fica, 'saiu', p_sai);
end $$;
comment on function banco_central.juntar_empresas(bigint, bigint, text, text) is 'Junta duas empresas em dobro: passa pessoas, inscrições, sinais, vínculos, listas e registros para a que fica, completa o que falta nela e apaga a que sai, tudo na auditoria. Usada pela limpeza do pool (MOT-280) e pelo card de qualidade de dados (MOT-291).';
revoke all on function banco_central.juntar_empresas(bigint, bigint, text, text) from public, anon, authenticated, service_role;
