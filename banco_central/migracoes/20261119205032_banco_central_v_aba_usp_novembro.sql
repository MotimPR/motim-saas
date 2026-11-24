-- Migração banco_central_v_aba_usp_novembro (versão 20261119205032).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (apelido do CEO trocado por "CEO" nos textos que a visão devolve, então a saída da v_aba_usp_novembro reaplicada difere da produção); a versão aplicada no banco tem o literal.

create or replace view banco_central.v_aba_usp_novembro with (security_invoker = true) as
with u as (
  select distinct p.id from banco_central.v_pessoas_completo p
  left join banco_central.pessoa_lista pl on pl.pessoa_id = p.id
  where p.direito_usp or pl.lista_id in (1,3,4,5)
),
base as (
  select v.*, f.motivo_saida, f.elegivel, f.ordem_na_empresa, pe.empresa_id emp,
    case when pe.empresa_id is null then 1 else count(*) over (partition by pe.empresa_id) end n_mesma_empresa,
    sc.selecao, sc.onda, sc.comentario, rc.relacao rel_marcada,
    (select rf.dados from banco_central.registros_fonte rf where rf.empresa_id = pe.empresa_id and rf.fonte = 'hubspot'
       and rf.lote like 'hubspot_empresas_%' order by rf.coletado_em desc limit 1) hs,
    (select rf.dados from banco_central.registros_fonte rf where rf.pessoa_id = v.id and rf.fonte = 'hubspot'
       and rf.lote like 'hubspot_contatos_%' order by rf.coletado_em desc limit 1) hs_pessoa,
    e.dominio, e.linkedin_url emp_linkedin, e.funcionarios, e.porte_fonte, e.setor_fonte, e.observacoes emp_obs, e.agencia_ou_time_pr,
    pp.carreira_anterior, pp.frequencia_publicacao, pp.recomendacoes, pp.fonte perfil_fonte,
    rc.fonte relacao_fonte, rc.convite_com_nota,
    ec.cases case_setor, ec.categoria case_categoria,
    exists(select 1 from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id=4) l_dec,
    exists(select 1 from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id=3) l_ampla,
    exists(select 1 from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id=5) l_sn,
    exists(select 1 from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id=9) l_teste,
    exists(select 1 from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id=1 and x.motivo_saida='sem_graduacao') sem_grad,
    exists(select 1 from banco_central.formacoes fo where fo.pessoa_id=v.id and fo.fonte='cowork_sales_navigator' and fo.curso='Direito' and fo.grau='graduacao') grad_cowork,
    (select fo.fonte from banco_central.formacoes fo where fo.pessoa_id=v.id and fo.ano_inicio is not null order by (fo.fonte='cowork_sales_navigator') desc limit 1) ano_fonte,
    (select string_agg(case x.lista_id when 10 then 'conexão' when 11 then 'convite' when 12 then 'conversa' end, ', ' order by x.lista_id)
       from banco_central.pessoa_lista x where x.pessoa_id=v.id and x.lista_id in (10,11,12)) l_export,
    (select string_agg(concat_ws(' · ', coalesce(fo.curso,'curso não informado'), fo.instituicao, fo.unidade, fo.grau,
        nullif(concat_ws('–', fo.ano_inicio::text, fo.ano_conclusao::text),''), case when fo.confirmada then 'confirmada' end, 'fonte: '||fo.fonte), ' | ' order by fo.ano_inicio nulls last)
       from banco_central.formacoes fo where fo.pessoa_id=v.id) formacoes_txt,
    (select string_agg(concat_ws(' · ', s.tipo, s.valor, to_char(s.data,'DD/MM/YYYY'), 'fonte: '||s.fonte), ' | ' order by s.data desc nulls last)
       from banco_central.sinais s where s.pessoa_id=v.id) sinais_txt,
    (select string_agg(concat_ws(' · ', vi.cargo, coalesce(vi.empresa_texto,''), nullif(concat_ws('–', to_char(vi.inicio,'MM/YYYY'), to_char(vi.fim,'MM/YYYY')),''), 'fonte: '||vi.fonte), ' | ' order by vi.inicio desc nulls last)
       from banco_central.vinculos vi where vi.pessoa_id=v.id and not vi.atual) vinculos_ant,
    (select string_agg(coalesce(a.observacao,'') || case when a.resposta is not null then ' · resposta: '||a.resposta else '' end, ' | ')
       from banco_central.abordagens a where a.pessoa_id=v.id) andamento,
    (select string_agg(r.nome || coalesce(' ('||r.cargo||')',''), '; ' order by r.id)
       from banco_central.responsaveis_marketing r where r.empresa_id = pe.empresa_id and r.pessoa_id <> v.id) resp_mkt,
    (select array_agg(c.valor || case when c.status='verified' then '' else ' ('||c.status||')' end order by (c.status='verified') desc, c.visto_em desc nulls last, c.id)
       from banco_central.contatos c where c.pessoa_id=v.id and c.tipo='email' and c.origem='apollo') em_apollo,
    (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=v.id and c.tipo='email' and c.origem='linkedin_contato_1o_grau') em_li,
    (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=v.id and c.tipo='telefone' and c.origem='apollo') tel_apollo,
    (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=v.id and c.tipo='telefone' and c.origem='linkedin_contato_1o_grau') tel_li
  from banco_central.v_pessoas_completo v
  join u using (id)
  join banco_central.pessoas pe on pe.id = v.id
  left join banco_central.empresas e on e.id = pe.empresa_id
  left join banco_central.v_fila_direito_usp f on f.id = v.id
  left join banco_central.perfil_profissional pp on pp.pessoa_id = v.id
  left join banco_central.relacao_ceo rc on rc.pessoa_id = v.id
  left join banco_central.selecao_campanha sc on sc.pessoa_id = v.id and sc.lista_id = 9
  left join banco_central.v_empresa_case ec on ec.empresa_id = pe.empresa_id
)
select jsonb_build_array(
  v.nome,
  coalesce(case v.selecao when 'entra' then 'entra' when 'talvez' then 'talvez' when 'nao' then 'não' end, ''),
  coalesce(case v.rel_marcada when 'conhecido' then 'conhecido' when 'conexao_fria' then 'conexão fria' when 'desconhecido' then 'desconhecido' when 'duvida' then 'dúvida' when 'proximo_demais' then 'próximo demais' end, ''),
  coalesce(v.comentario, ''),
  coalesce(case v.onda when 'V0' then 'V0' when 'V1' then 'V1' when 'segunda_onda' then 'segunda onda' end, ''),
  coalesce(v.linkedin_url, ''),
  coalesce(v.empresa, ''),
  coalesce(v.ano_inicio::text || case when v.ano_fonte = 'cowork_sales_navigator' then ' (LinkedIn, Cowork)' when v.ano_fonte is not null then ' (' || v.ano_fonte || ')' else '' end, ''),
  coalesce(v.ganchos, ''),
  coalesce(v.sinais_txt, ''),
  case when v.conversou_com_ceo then concat_ws(' · ', 'sim', v.conversas||' conversa(s)', v.mensagens_total||' mensagens', 'última '||to_char(v.ultima_mensagem_em,'DD/MM/YYYY'), 'iniciou: '||v.quem_iniciou) else '' end,
  coalesce(v.andamento, ''),
  concat_ws(' · ', nullif(concat_ws(' na ', v.cargo, v.empresa), ''),
    case when v.turma is not null then 'turma ' || v.turma || coalesce(' (' || v.epoca || ')', '') end,
    case when v.grau_ceo = 1 then '1º grau do CEO' || coalesce(' desde ' || to_char(v.conectados_desde, 'YYYY'), '')
         when v.convite_direcao is not null then 'convite ' || v.convite_direcao end,
    case when v.conversou_com_ceo then 'já conversaram' end,
    nullif(trim(split_part(coalesce(v.ganchos, ''), ';', 1)), '')),
  case
    when coalesce(v.motivo_saida, v.direito_usp_motivo_saida) is not null then 'não abordar agora (' || coalesce(v.motivo_saida, v.direito_usp_motivo_saida) || ')'
    when v.grau_ceo = 1 then 'LinkedIn pessoal do CEO' || case when v.em_li is not null or v.contato_so_caixa_do_ceo then ' + e-mail pela caixa do CEO' when v.em_apollo is not null then ' + e-mail' else '' end
    when v.em_apollo is not null then 'E-mail + convite do CEO no LinkedIn'
    else 'Convite do CEO no LinkedIn' end,
  case when v.n_mesma_empresa <= 1 then '1 (só esta pessoa)'
       else v.n_mesma_empresa || coalesce(' (esta é a ' || v.ordem_na_empresa || 'ª pela nota)', '') end,
  concat_ws(' | ',
    case when v.hs is not null then concat_ws(' · ', 'empresa: ' ||
      case v.hs->>'lifecyclestage' when 'lead' then 'lead' when 'opportunity' then 'oportunidade' when 'customer' then 'cliente' else v.hs->>'lifecyclestage' end,
      (v.hs->>'num_associated_deals') || ' negócio(s), ' || (v.hs->>'hs_num_open_deals') || ' aberto(s)',
      'último contato ' || to_char((v.hs->>'notes_last_contacted')::date, 'DD/MM/YYYY'))
      when v.situacao_hubspot is not null and v.situacao_hubspot <> 'nenhuma' then 'empresa: ' || v.situacao_hubspot
      else 'empresa não está no HubSpot' end,
    case when v.hs_pessoa is not null then 'pessoa é contato no HubSpot (' || coalesce(v.hs_pessoa->>'lifecyclestage','sem estágio') || ')' end),
  coalesce(v.resp_mkt, ''),
  coalesce(v.case_setor || ' (' || v.case_categoria || ')', ''),
  v.nota,
  case when coalesce(v.elegivel, v.elegivel_direito_usp) then 'sim' else 'não' end,
  coalesce(v.motivo_saida, v.direito_usp_motivo_saida, ''),
  coalesce(case v.microcluster when 1 then '1 conhecido decisor' when 2 then '2 conhecido ponte' when 3 then '3 frio decisor' when 4 then '4 frio ponte' when 5 then '5 decisor fora do Brasil' end, ''),
  case when v.sem_grad then 'fora (sem graduação em Direito na USP)' when v.grad_cowork then 'confirmada (LinkedIn, Cowork)' else 'a confirmar (lista do Apollo)' end,
  case when v.l_teste then 'sim' else '' end,
  case when v.l_dec then 'sim' else '' end,
  case when v.l_ampla then 'sim' else '' end,
  case when v.l_sn then 'sim' else '' end,
  coalesce(v.l_export, ''),
  coalesce(v.fontes, ''),
  coalesce(v.cargo, ''), coalesce(v.cargo_fonte, ''), coalesce(v.papel, ''), coalesce(v.papel_fonte, ''), coalesce(v.area, ''),
  coalesce(to_char(v.no_cargo_desde,'MM/YYYY'), ''), coalesce(to_char(v.troca_cargo_em,'DD/MM/YYYY'), ''),
  coalesce(v.cidade, ''), coalesce(v.pais, ''), coalesce(v.contexto, ''),
  coalesce(v.dominio, ''), coalesce(v.emp_linkedin, ''),
  coalesce(v.setor, ''), coalesce(v.setor_fonte, ''), coalesce(v.funcionarios::text, ''), coalesce(v.porte_faixa, ''), coalesce(v.porte_fonte, ''),
  coalesce(v.crescimento_12m::text, ''), coalesce(v.icp, ''), coalesce(v.situacao_hubspot, ''),
  coalesce(nullif(concat_ws(' / ', v.warm_leads_prioridade, v.warm_leads_rotulo), ''), ''),
  case when v.empresa_seguida_pelo_ceo then 'sim' else '' end,
  coalesce(nullif(concat_ws(' · ', case when v.agencia_ou_time_pr then 'tem agência ou time de PR' end, v.emp_obs), ''), ''),
  coalesce(v.formacoes_txt, ''), coalesce(v.ano_conclusao::text, ''), coalesce(v.turma::text, ''),
  coalesce(v.epoca, ''), case when v.mesma_turma_ceo then 'sim' else '' end,
  coalesce(v.grau_ceo::text, ''), coalesce(to_char(v.conectados_desde,'DD/MM/YYYY'), ''),
  coalesce(nullif(concat_ws(' ', v.convite_direcao, to_char(v.convite_em,'DD/MM/YYYY'), case when v.convite_com_nota then '(com nota)' end), ''), ''),
  coalesce(v.conexoes_em_comum::text, ''), coalesce(v.relacao_fonte, ''),
  coalesce(v.resumo_sobre, ''), coalesce(v.seguidores::text, ''), coalesce(v.carreira_anterior, ''), coalesce(v.vinculos_ant, ''),
  coalesce(nullif(concat_ws(' · ', 'publicação: '||v.frequencia_publicacao, 'recomendações: '||v.recomendacoes), ''), ''),
  coalesce(v.perfil_fonte, ''),
  coalesce(v.em_apollo[1], ''), coalesce(v.em_apollo[2], ''), coalesce(v.em_apollo[3], ''), coalesce(v.em_li, ''),
  coalesce(v.tel_apollo, ''), coalesce(v.tel_li, ''),
  case when v.contato_so_caixa_do_ceo then 'sim' else '' end,
  coalesce(v.apollo_id, ''), coalesce(v.hubspot_id, ''), v.id::text
) linha,
  row_number() over (order by case v.selecao when 'entra' then 0 when 'talvez' then 1 when 'nao' then 3 else 2 end,
  coalesce(v.elegivel, v.elegivel_direito_usp) desc nulls last, v.nota desc nulls last, v.nome, v.id) ordem
from base v;
revoke all on banco_central.v_aba_usp_novembro from public, anon, authenticated, service_role;
comment on view banco_central.v_aba_usp_novembro is 'Linhas da aba "USP novembro - 1º grau" da Central de Controle (78 colunas, A a BZ, na ordem do cabeçalho), com a coluna ordem.';
