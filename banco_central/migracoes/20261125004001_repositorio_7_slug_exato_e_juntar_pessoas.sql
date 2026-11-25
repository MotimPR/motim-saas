-- Repositório do outbound, parte 7: busca exata da página da empresa na carga
-- do Cowork (1º grau) e a função juntar_pessoas.
-- Nome no Supabase: repositorio_7_slug_exato_e_juntar_pessoas
--
-- Vem depois de s01_correcoes_da_revisao (20261125000745), que criou a
-- s01_slug_empresa usada aqui.
--
-- 1. carga_cowork_1o_grau casava a empresa por "linkedin_url like
--    '%/company/<slug>%'": a página "acme" pegava "acme-foods" e "acme-brasil".
--    Agora compara a página normalizada por igualdade (s01_slug_empresa), e a
--    empresa de chave forte vem antes da de chave fraca.
-- 2. juntar_pessoas(fica, sai, motivo, por): junta dois registros da mesma
--    pessoa, como juntar_empresas faz com empresas. Os pares vêm, por exemplo,
--    do campo pessoas_em_dobro da carga do S01. Move toda coluna que aponta para
--    pessoas(id), resolve antes as linhas que repetiriam uma chave única,
--    completa o registro que fica com o que só o outro tinha e apaga o que sai.
--    Opt-out e pedido de exclusão de qualquer um dos dois valem para o que fica.
--
-- O que não faz: não envia nada e não lê nenhuma ferramenta externa.

-- 1. Busca exata da página da empresa ----------------------------------------------

do $$
declare
  v_def text;
  v_velho constant text := 'or (linkedin_url is not null and v_emp_slug is not null and lower(linkedin_url) like ''%/company/''||v_emp_slug||''%'') limit 1;';
  v_novo constant text := 'or (v_emp_slug is not null and banco_central.s01_slug_empresa(linkedin_url) = banco_central.s01_slug_empresa(o->>''url_empresa_linkedin'')) order by chave_fraca, id limit 1;';
begin
  v_def := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  if position(v_velho in v_def) = 0 then
    raise exception 'carga_cowork_1o_grau mudou: o trecho do like da página da empresa não foi encontrado';
  end if;
  execute replace(v_def, v_velho, v_novo);
end $$;

-- 2. juntar_pessoas ----------------------------------------------------------------

create function banco_central.juntar_pessoas(p_fica bigint, p_sai bigint, p_motivo text, p_por text)
returns jsonb
language plpgsql security definer
set search_path to 'banco_central', 'pg_catalog'
as $$
declare
  f banco_central.pessoas%rowtype;
  s banco_central.pessoas%rowtype;
  r jsonb := '{}'::jsonb;
  c int;
  k record;
  x record;
  ev record;
  n_sinais_juntados int := 0;
  n_provas int := 0;
begin
  if p_fica is null or p_sai is null or p_fica = p_sai then raise exception 'Informe duas pessoas diferentes'; end if;
  if coalesce(btrim(p_motivo), '') = '' or coalesce(btrim(p_por), '') = '' then
    raise exception 'Informe o motivo e quem decidiu';
  end if;
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', 'juntar_pessoas: ' || p_motivo, true);
  perform set_config('app.destravar', 'on', true);  -- inscrição de cadência fechada também muda de pessoa

  select * into f from banco_central.pessoas where id = p_fica for update;
  if not found then raise exception 'Pessoa % (fica) não existe', p_fica; end if;
  select * into s from banco_central.pessoas where id = p_sai for update;
  if not found then raise exception 'Pessoa % (sai) não existe', p_sai; end if;

  -- linhas que repetiriam uma chave única depois da troca: resolvidas antes.
  -- Em todas, o registro que fica vale; o que sai só completa o que falta.
  delete from banco_central.contatos t
   where t.pessoa_id = p_sai
     and exists (select 1 from banco_central.contatos u where u.pessoa_id = p_fica and u.tipo = t.tipo and u.valor = t.valor);

  update banco_central.formacoes u set
    unidade = coalesce(u.unidade, t.unidade), ano_inicio = coalesce(u.ano_inicio, t.ano_inicio),
    ano_conclusao = coalesce(u.ano_conclusao, t.ano_conclusao), confirmada = u.confirmada or t.confirmada
  from banco_central.formacoes t
  where u.pessoa_id = p_fica and t.pessoa_id = p_sai
    and u.instituicao = t.instituicao and u.curso = t.curso and u.grau = t.grau;
  delete from banco_central.formacoes t
   where t.pessoa_id = p_sai
     and exists (select 1 from banco_central.formacoes u where u.pessoa_id = p_fica
                   and u.instituicao = t.instituicao and u.curso = t.curso and u.grau = t.grau);

  update banco_central.vinculos v set atual = false, fim = coalesce(v.fim, current_date)
   where v.pessoa_id = p_sai and v.atual
     and exists (select 1 from banco_central.vinculos w where w.pessoa_id = p_fica and w.atual
                   and coalesce(w.empresa_id, 0) = coalesce(v.empresa_id, 0) and coalesce(w.cargo, '') = coalesce(v.cargo, ''));

  delete from banco_central.pessoa_lista t
   where t.pessoa_id = p_sai
     and exists (select 1 from banco_central.pessoa_lista u where u.pessoa_id = p_fica and u.lista_id = t.lista_id);
  delete from banco_central.selecao_campanha t
   where t.pessoa_id = p_sai
     and exists (select 1 from banco_central.selecao_campanha u where u.pessoa_id = p_fica and u.lista_id = t.lista_id);
  delete from banco_central.marcacoes_v0 m
   where m.pessoa_id = p_sai
     and exists (select 1 from banco_central.marcacoes_v0 u where u.pessoa_id = p_fica
                   and coalesce(u.empresa_id, 0) = coalesce(m.empresa_id, 0) and u.lista = m.lista);

  -- tabelas de uma linha por pessoa: completa a que fica e apaga a que sai
  update banco_central.relacao_ceo u set
    grau = coalesce(u.grau, t.grau), conectados_desde = least(u.conectados_desde, t.conectados_desde),
    conversou = case when u.conversou or t.conversou then true else coalesce(u.conversou, t.conversou) end,
    conexoes_em_comum = coalesce(u.conexoes_em_comum, t.conexoes_em_comum)
  from banco_central.relacao_ceo t
  where u.pessoa_id = p_fica and t.pessoa_id = p_sai;
  delete from banco_central.relacao_ceo t
   where t.pessoa_id = p_sai and exists (select 1 from banco_central.relacao_ceo u where u.pessoa_id = p_fica);

  update banco_central.perfil_profissional u set
    resumo_sobre = coalesce(u.resumo_sobre, t.resumo_sobre), seguidores = coalesce(u.seguidores, t.seguidores),
    frequencia_publicacao = coalesce(u.frequencia_publicacao, t.frequencia_publicacao),
    recomendacoes = coalesce(u.recomendacoes, t.recomendacoes), competencias = coalesce(u.competencias, t.competencias),
    idiomas = coalesce(u.idiomas, t.idiomas), carreira_anterior = coalesce(u.carreira_anterior, t.carreira_anterior),
    ganchos = case when cardinality(u.ganchos) > 0 then u.ganchos else t.ganchos end
  from banco_central.perfil_profissional t
  where u.pessoa_id = p_fica and t.pessoa_id = p_sai;
  delete from banco_central.perfil_profissional t
   where t.pessoa_id = p_sai and exists (select 1 from banco_central.perfil_profissional u where u.pessoa_id = p_fica);

  -- sinais do motor: a chave de deduplicação leva a pessoa. A mesma troca nos
  -- dois registros (S01, mesma empresa, datas a até 45 dias) fica uma só: a do
  -- registro que fica, que antes recebe pela s01_registra cada prova do outro
  -- (o post com a data exata vence a data estimada, como numa leitura nova). As
  -- outras passam com a chave refeita.
  for x in select sn.id, sn.empresa_id, sn.data, sn.detalhes from banco_central.sinais sn
            where sn.pessoa_id = p_sai and sn.codigo_sinal = 'S01' and sn.excluido_em is null loop
    if exists (select 1 from banco_central.sinais s2
                where s2.codigo_sinal = 'S01' and s2.pessoa_id = p_fica and s2.empresa_id = x.empresa_id
                  and s2.excluido_em is null and abs(s2.data - x.data) <= 45) then
      for ev in select e.fonte, e.url, e.trecho, e.data_lida, e.fonte_da_data
                  from banco_central.sinal_evidencias e
                 where e.sinal_id = x.id and e.excluido_em is null
                   and e.data_lida is not null and coalesce(btrim(e.trecho), '') <> ''
                   and e.fonte_da_data in ('post', 'periodo_do_cargo', 'estimada')
                 order by e.coletado_em loop
        perform banco_central.s01_registra(p_fica, x.empresa_id, x.detalhes ->> 'cargo_novo', ev.data_lida, ev.fonte_da_data,
                ev.fonte, ev.trecho, ev.url, x.detalhes ->> 'cargo_anterior', x.detalhes ->> 'empresa_anterior',
                x.detalhes ->> 'tipo_troca', null, (x.detalhes ->> 'tem_superior')::boolean,
                coalesce(x.detalhes ->> 'universo', 'pool'), null, p_por);
        n_provas := n_provas + 1;
      end loop;
      perform set_config('app.motivo_exclusao', 'mesma pessoa em dois registros: ' || btrim(p_motivo), true);
      delete from banco_central.sinais where id = x.id;
      perform set_config('app.motivo_exclusao', '', true);
      n_sinais_juntados := n_sinais_juntados + 1;
    else
      update banco_central.sinais set pessoa_id = p_fica,
             chave_dedup = 'S01|' || x.empresa_id || '|' || p_fica || '|' || to_char(x.data, 'YYYY-MM')
       where id = x.id;
    end if;
  end loop;
  if n_sinais_juntados > 0 then
    r := r || jsonb_build_object('sinais_s01_juntados', n_sinais_juntados, 'provas_levadas', n_provas);
  end if;
  -- a s01_registra troca o usuário da sessão; volta para quem decidiu a junção
  perform set_config('app.usuario', p_por, true);

  -- toda coluna de qualquer tabela do esquema que aponta para pessoas(id)
  for k in
    select cl.relname as tabela, a.attname as coluna
    from pg_constraint co
    join pg_class cl on cl.oid = co.conrelid
    join pg_namespace ns on ns.oid = cl.relnamespace
    join pg_attribute a on a.attrelid = co.conrelid and a.attnum = co.conkey[1]
    where co.contype = 'f' and co.confrelid = 'banco_central.pessoas'::regclass
      and ns.nspname = 'banco_central' and array_length(co.conkey, 1) = 1
    order by 1, 2
  loop
    execute format('update banco_central.%I set %I = $1 where %I = $2', k.tabela, k.coluna, k.coluna) using p_fica, p_sai;
    get diagnostics c = row_count;
    if c > 0 then r := r || jsonb_build_object(k.tabela || '.' || k.coluna, c); end if;
  end loop;

  delete from banco_central.pessoas where id = p_sai;

  -- o registro que fica: chave do perfil público quando só o outro a tinha, o
  -- que faltava vem do outro, e o pedido de qualquer um dos dois vale
  update banco_central.pessoas p set
    chave = case when p.chave not like 'linkedin:%' and s.chave like 'linkedin:%' then s.chave else p.chave end,
    linkedin_url = case when p.chave not like 'linkedin:%' and s.chave like 'linkedin:%' then coalesce(s.linkedin_url, p.linkedin_url)
                        else coalesce(p.linkedin_url, s.linkedin_url) end,
    nome = coalesce(p.nome, s.nome), cargo = coalesce(p.cargo, s.cargo), empresa_id = coalesce(p.empresa_id, s.empresa_id),
    cidade = coalesce(p.cidade, s.cidade), pais = coalesce(p.pais, s.pais),
    senioridade = coalesce(p.senioridade, s.senioridade), departamento = coalesce(p.departamento, s.departamento),
    papel = case when p.papel is null or p.papel = 'a_classificar' then coalesce(s.papel, p.papel) else p.papel end,
    papel_fonte = case when p.papel is null or p.papel = 'a_classificar' then coalesce(s.papel_fonte, p.papel_fonte) else p.papel_fonte end,
    contexto = coalesce(p.contexto, s.contexto), area = coalesce(p.area, s.area),
    direito_usp = coalesce(p.direito_usp, s.direito_usp), direito_usp_turma = coalesce(p.direito_usp_turma, s.direito_usp_turma),
    direito_usp_epoca = coalesce(p.direito_usp_epoca, s.direito_usp_epoca),
    direito_usp_graduacao_confirmada = coalesce(p.direito_usp_graduacao_confirmada, s.direito_usp_graduacao_confirmada),
    grau_ceo = coalesce(p.grau_ceo, s.grau_ceo), conexao_ceo_desde = least(p.conexao_ceo_desde, s.conexao_ceo_desde),
    conversou_com_ceo = case when p.conversou_com_ceo or s.conversou_com_ceo then true else coalesce(p.conversou_com_ceo, s.conversou_com_ceo) end,
    relacao_ceo = coalesce(p.relacao_ceo, s.relacao_ceo),
    hubspot_id = coalesce(p.hubspot_id, s.hubspot_id), apollo_id = coalesce(p.apollo_id, s.apollo_id),
    piloto_usp = coalesce(p.piloto_usp, s.piloto_usp),
    opt_out = coalesce(p.opt_out, false) or coalesce(s.opt_out, false),
    excluido_motivo = coalesce(p.excluido_motivo, s.excluido_motivo),
    fontes = array(select distinct unnest(coalesce(p.fontes, '{}') || coalesce(s.fontes, '{}'))),
    listas_apollo = array(select distinct unnest(coalesce(p.listas_apollo, '{}') || coalesce(s.listas_apollo, '{}'))),
    formacao_completa = coalesce(p.formacao_completa, s.formacao_completa),
    formacao_completa_fonte = case when p.formacao_completa is null then s.formacao_completa_fonte else p.formacao_completa_fonte end,
    atualizado_em = now()
  where p.id = p_fica;

  return r || jsonb_build_object('fica', p_fica, 'saiu', p_sai);
end $$;

comment on function banco_central.juntar_pessoas(bigint, bigint, text, text) is 'Junta dois registros da mesma pessoa: move toda coluna que aponta para pessoas(id), resolve antes o que repetiria uma chave única (o registro que fica vale, o que sai completa o que falta), junta a mesma troca do S01 levando as provas do sinal que sai para o que fica, refaz a chave dos outros sinais do motor, completa o registro que fica e apaga o que sai. Opt-out e pedido de exclusão de qualquer um dos dois valem para o que fica. Pede motivo e quem decidiu, e fica na auditoria.';

revoke all on function banco_central.juntar_pessoas(bigint, bigint, text, text) from public, anon, authenticated, service_role;
revoke all on function banco_central.carga_cowork_1o_grau(jsonb) from public, anon, authenticated, service_role;
