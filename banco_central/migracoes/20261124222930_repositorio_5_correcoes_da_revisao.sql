-- Migração repositorio_5_correcoes_da_revisao (versão 20261124222930).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

-- Repositório de dados, parte 5: correções da revisão dos PRs 22, 23 e 24 do motim-saas (24/11/2026), aprovadas pelo growth.
--   1. carga_cowork_1o_grau apagava todo sinal da pessoa com fonte cowork_sales_navigator, inclusive os sinais do motor
--      (o S01 grava com essa fonte): o sinal do motor virava marcação e a carga seguinte do S01 abortava por chave
--      repetida. Agora apaga só os sinais de antes do motor (codigo_sinal nulo).
--   2. juntar_empresas passa a mover toda coluna que aponta para empresas, lendo as chaves do próprio banco, em vez de
--      uma lista escrita à mão; assim cobre as tabelas do S10 e as próximas sem nova migração.
--   3. v_aba_usp_novembro perdeu security_invoker quando foi recriada por create or replace (migração 20261124130939).

-- 1. Carga do 1º grau só apaga os sinais antigos
do $$
declare d text; n text;
begin
  d := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  n := replace(d, 'delete from sinais where pessoa_id = v_pid and fonte = ''cowork_sales_navigator'';',
                  'delete from sinais where pessoa_id = v_pid and fonte = ''cowork_sales_navigator'' and codigo_sinal is null;');
  if n = d or (length(n) - length(d)) <> length(' and codigo_sinal is null') then
    raise exception 'carga_cowork_1o_grau: o trecho do apagamento não foi encontrado uma única vez';
  end if;
  execute n;
end $$;

-- 2. Junção de empresas lendo as chaves do banco
create or replace function banco_central.juntar_empresas(p_fica bigint, p_sai bigint, p_motivo text, p_por text)
returns jsonb language plpgsql security definer set search_path = banco_central, pg_catalog as $$
declare
  f banco_central.empresas%rowtype;
  s banco_central.empresas%rowtype;
  r jsonb := '{}'::jsonb;
  c int;
  k record;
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

  -- linhas que repetiriam uma chave única depois da troca: resolvidas antes
  update banco_central.vinculos v set atual = false, fim = coalesce(v.fim, current_date)
   where v.empresa_id = p_sai and v.atual
     and exists (select 1 from banco_central.vinculos w where w.pessoa_id = v.pessoa_id and w.empresa_id = p_fica
                   and w.atual and coalesce(w.cargo, '') = coalesce(v.cargo, ''));
  insert into banco_central.empresa_lista (empresa_id, lista_id, prioridade, rotulo, entrou_em)
  select p_fica, el.lista_id, el.prioridade, el.rotulo, el.entrou_em
    from banco_central.empresa_lista el where el.empresa_id = p_sai
  on conflict (empresa_id, lista_id) do nothing;
  delete from banco_central.empresa_lista where empresa_id = p_sai;
  delete from banco_central.marcacoes_v0 m
   where m.empresa_id = p_sai
     and exists (select 1 from banco_central.marcacoes_v0 x where x.empresa_id = p_fica
                   and coalesce(x.pessoa_id, 0) = coalesce(m.pessoa_id, 0) and x.lista = m.lista);

  -- toda coluna de qualquer tabela do esquema que aponta para empresas(id)
  for k in
    select cl.relname as tabela, a.attname as coluna
    from pg_constraint co
    join pg_class cl on cl.oid = co.conrelid
    join pg_namespace ns on ns.oid = cl.relnamespace
    join pg_attribute a on a.attrelid = co.conrelid and a.attnum = co.conkey[1]
    where co.contype = 'f' and co.confrelid = 'banco_central.empresas'::regclass
      and ns.nspname = 'banco_central' and array_length(co.conkey, 1) = 1
    order by 1, 2
  loop
    execute format('update banco_central.%I set %I = $1 where %I = $2', k.tabela, k.coluna, k.coluna) using p_fica, p_sai;
    get diagnostics c = row_count;
    if c > 0 then r := r || jsonb_build_object(k.tabela || '.' || k.coluna, c); end if;
  end loop;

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
comment on function banco_central.juntar_empresas(bigint, bigint, text, text) is 'Junta duas empresas em dobro: move toda coluna do esquema que aponta para empresas (lidas das chaves do banco) para a que fica, resolve antes os vínculos, listas e marcações que repetiriam chave única, completa o que falta na que fica e apaga a que sai, tudo na auditoria. restaurar devolve a linha da empresa apagada, mas não desfaz as referências movidas; marcacoes_v0 não tem auditoria. Usada pela limpeza do pool (MOT-280) e pelo card de qualidade (MOT-291).';
revoke all on function banco_central.juntar_empresas(bigint, bigint, text, text) from public, anon, authenticated, service_role;

-- 3. A visão volta a rodar com a permissão de quem consulta
alter view banco_central.v_aba_usp_novembro set (security_invoker = true);
