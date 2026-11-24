-- Migração banco_central_carga_cowork_1o_grau (versão 20261118163949).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

-- Codifica o trecho do endereço do perfil como o Apollo grava (minúsculas, não-ASCII em %xx), para casar as chaves.
create or replace function banco_central.slug_pct(t text) returns text
language plpgsql immutable set search_path = banco_central, pg_temp as $$
declare r text := ''; ch text; i int;
begin
  if t is null then return null; end if;
  t := lower(trim(both '/' from t));
  for i in 1..char_length(t) loop
    ch := substr(t, i, 1);
    if ch ~ '[a-z0-9_.%~-]' then r := r || ch;
    else r := r || (select string_agg('%' || substr(h, k, 2), '' order by k) from (select encode(convert_to(ch, 'UTF8'), 'hex') h) x, generate_series(1, length(encode(convert_to(ch, 'UTF8'), 'hex')), 2) k);
    end if;
  end loop;
  return r;
end $$;

create or replace function banco_central.carga_cowork_1o_grau(p jsonb) returns jsonb
language plpgsql security invoker set search_path = banco_central, pg_temp as $f$
declare
  hdr jsonb := p->0; row_ jsonb; o jsonb; i int; n_ok int := 0; n_fora int := 0;
  v_slug text; v_chave text; v_emp_slug text; v_emp_chave text; v_emp_id bigint; v_pid bigint; v_faixa text; v_icp text;
  v_ano_ini int; v_ano_fim int; v_fora boolean; v_motivo_turma text; v_papel text; v_pais text; v_desde date; v_inicio date;
  v_anos int; v_meses int; v_seg int; v_freq text; v_comp text; v_idio text; v_lista_usp bigint; v_lista_sn bigint; v_troca date;
begin
  select id into v_lista_usp from listas where codigo='direito_usp';
  select id into v_lista_sn from listas where codigo='sales_navigator_1o_grau';
  for i in 1..jsonb_array_length(p)-1 loop
    row_ := p->i;
    select jsonb_object_agg(hdr->>k, nullif(trim(coalesce(row_->>k,'')),'')) into o from generate_series(0, jsonb_array_length(hdr)-1) k;
    v_slug := slug_pct(substring(o->>'url_perfil' from '/in/([^/?#]+)'));
    continue when v_slug is null;
    v_chave := 'linkedin:' || v_slug;
    v_motivo_turma := case when lower(coalesce(o->>'turma','')) in ('só pós','so pos','outra universidade','ribeirão preto','ribeirao preto') then o->>'turma' end;
    v_fora := v_motivo_turma is not null;
    v_papel := case when o->>'papel_sugerido' in ('decisor','ponte','fora') then o->>'papel_sugerido' end;
    v_pais := case when o->>'local' ~* '(brasil|brazil)' then 'Brazil' end;

    -- empresa
    v_emp_id := null;
    if o->>'empresa' is not null then
      v_emp_slug := lower(substring(o->>'url_empresa_linkedin' from '/company/([^/?#]+)'));
      v_faixa := case replace(replace(coalesce(o->>'funcionarios',''),'.',''),' ','')
        when '1-10' then '1-50' when '2-10' then '1-50' when '11-50' then '1-50' when '51-200' then '51-200' when '201-500' then '201-500'
        when '501-1000' then '501-1000' when '1001-5000' then '1001-5000' when '5001-10000' then '5001-10000' when '10001+' then '10001+' end;
      v_icp := case v_faixa when '1-50' then 'nao_ate_50' when '51-200' then 'sim' when '201-500' then 'sim' when '501-1000' then 'nao_501_1000'
        when '1001-5000' then 'nao_mais_1000' when '5001-10000' then 'nao_mais_1000' when '10001+' then 'nao_mais_1000' end;
      select id into v_emp_id from empresas where (v_emp_slug is not null and chave = 'linkedin:'||v_emp_slug)
        or (linkedin_url is not null and v_emp_slug is not null and lower(linkedin_url) like '%/company/'||v_emp_slug||'%') limit 1;
      if v_emp_id is null then select id into v_emp_id from empresas where lower(nome) = lower(o->>'empresa') order by chave_fraca, id limit 1; end if;
      if v_emp_id is null then
        insert into empresas (chave, chave_fraca, nome, linkedin_url, setor, setor_fonte, porte_faixa, porte_fonte, porte_em, icp)
        values (coalesce('linkedin:'||v_emp_slug, 'nome:'||lower(o->>'empresa')), v_emp_slug is null, o->>'empresa',
          case when v_emp_slug is not null then 'https://www.linkedin.com/company/'||v_emp_slug end, o->>'setor', 'sales_navigator',
          v_faixa, case when v_faixa is not null then 'sales_navigator' end, case when v_faixa is not null then current_date end, coalesce(v_icp,'sem_dado'))
        on conflict (chave) do update set atualizado_em = now() returning id into v_emp_id;
      else
        update empresas set setor = coalesce(o->>'setor', setor), setor_fonte = case when o->>'setor' is not null then 'sales_navigator' else setor_fonte end,
          porte_faixa = coalesce(v_faixa, porte_faixa), porte_fonte = case when v_faixa is not null then 'sales_navigator' else porte_fonte end,
          porte_em = case when v_faixa is not null then current_date else porte_em end, icp = coalesce(v_icp, icp),
          linkedin_url = coalesce(linkedin_url, case when v_emp_slug is not null then 'https://www.linkedin.com/company/'||v_emp_slug end), atualizado_em = now()
        where id = v_emp_id;
      end if;
    end if;

    -- pessoa
    insert into pessoas as pp (chave, nome, cargo, empresa_id, linkedin_url, cidade, pais, papel, papel_fonte, area, contexto, direito_usp, fontes)
    values (v_chave, o->>'nome', o->>'cargo', v_emp_id, 'https://www.'||regexp_replace(o->>'url_perfil','^https?://(www\.)?',''), o->>'local', v_pais,
      coalesce(v_papel,'a_classificar'), 'cowork_sales_navigator',
      case when o->>'area' in ('marketing_comunicacao','compliance_risco','regulatorio','relacoes_governamentais','financeiro','gestao_geral','outra') then o->>'area' when o->>'area'='juridico' then 'juridico' end,
      case o->>'trabalha_em_empresa' when 'sim' then 'empresa' when 'escritorio_advocacia' then 'escritorio_advocacia' when 'academia' then 'academia'
        when 'setor_publico' then 'setor_publico' when 'entidade_classe' then 'entidade_classe' when 'autonomo' then 'autonomo' when 'sem_cargo' then 'sem_cargo' end,
      not v_fora, array['cowork_sales_navigator'])
    on conflict (chave) do update set
      nome = coalesce(excluded.nome, pp.nome), cargo = coalesce(excluded.cargo, pp.cargo), empresa_id = coalesce(excluded.empresa_id, pp.empresa_id),
      cidade = coalesce(excluded.cidade, pp.cidade), pais = coalesce(excluded.pais, pp.pais),
      papel = case when excluded.papel <> 'a_classificar' and (pp.papel_fonte is null or pp.papel_fonte like 'regra%' or pp.papel_fonte = 'cowork_sales_navigator') then excluded.papel else pp.papel end,
      papel_fonte = case when excluded.papel <> 'a_classificar' and (pp.papel_fonte is null or pp.papel_fonte like 'regra%' or pp.papel_fonte = 'cowork_sales_navigator') then 'cowork_sales_navigator' else pp.papel_fonte end,
      area = coalesce(excluded.area, pp.area), contexto = coalesce(excluded.contexto, pp.contexto),
      direito_usp = case when v_fora then false else pp.direito_usp end,
      fontes = array(select distinct unnest(pp.fontes || array['cowork_sales_navigator'])), atualizado_em = now()
    returning id into v_pid;

    -- listas
    insert into pessoa_lista (pessoa_id, lista_id) values (v_pid, v_lista_sn) on conflict do nothing;
    insert into pessoa_lista (pessoa_id, lista_id, status, motivo_saida) values (v_pid, v_lista_usp, case when v_fora then 'fora_da_fila' else 'candidato' end, case when v_fora then 'sem_graduacao' end)
      on conflict (pessoa_id, lista_id) do update set status = case when v_fora then 'fora_da_fila' else pessoa_lista.status end,
        motivo_saida = case when v_fora then 'sem_graduacao' else pessoa_lista.motivo_saida end;

    -- formação
    v_ano_ini := case when o->>'turma' ~ '^\d{4}$' then (o->>'turma')::int end;
    v_ano_fim := case when o->>'ano_conclusao' ~ '^\d{4}$' then (o->>'ano_conclusao')::int end;
    if v_fora then
      delete from formacoes where pessoa_id = v_pid and instituicao = 'Universidade de São Paulo' and curso = 'Direito' and grau = 'graduacao' and fonte <> 'cowork_sales_navigator';
      if lower(v_motivo_turma) in ('só pós','so pos') then
        insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, confirmada, fonte) values (v_pid, 'Universidade de São Paulo', 'largo', 'Direito', 'pos', true, 'cowork_sales_navigator') on conflict do nothing;
      elsif lower(v_motivo_turma) in ('ribeirão preto','ribeirao preto') then
        insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, confirmada, fonte) values (v_pid, 'Universidade de São Paulo', 'ribeirao_preto', 'Direito (Ribeirão Preto)', 'graduacao', true, 'cowork_sales_navigator') on conflict do nothing;
      end if;
    else
      insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, ano_inicio, ano_conclusao, confirmada, fonte)
      values (v_pid, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao', v_ano_ini, v_ano_fim, true, 'cowork_sales_navigator')
      on conflict (pessoa_id, instituicao, curso, grau) do update set ano_inicio = coalesce(excluded.ano_inicio, formacoes.ano_inicio),
        ano_conclusao = coalesce(excluded.ano_conclusao, formacoes.ano_conclusao), confirmada = true, fonte = 'cowork_sales_navigator', coletada_em = now();
    end if;

    -- vínculo atual, com início estimado pelo tempo no cargo
    v_anos := coalesce((substring(o->>'tempo_no_cargo' from '(\d+)\s*ano'))::int, 0);
    v_meses := coalesce((substring(o->>'tempo_no_cargo' from '(\d+)\s*m[eê]s'))::int, 0);
    v_inicio := case when o->>'tempo_no_cargo' is not null then (date_trunc('month', current_date) - make_interval(years => v_anos, months => v_meses))::date end;
    update vinculos set atual = false, fim = coalesce(fim, current_date) where pessoa_id = v_pid and atual and (coalesce(empresa_id,0) <> coalesce(v_emp_id,0) or coalesce(cargo,'') <> coalesce(o->>'cargo',''));
    insert into vinculos (pessoa_id, empresa_id, empresa_texto, cargo, inicio, atual, fonte)
    values (v_pid, v_emp_id, o->>'empresa', o->>'cargo', v_inicio, true, 'cowork_sales_navigator')
    on conflict (pessoa_id, coalesce(empresa_id,0), coalesce(cargo,'')) where atual do update set inicio = coalesce(excluded.inicio, vinculos.inicio), fonte = 'cowork_sales_navigator', visto_em = now();

    -- relação com o CEO
    v_desde := case when o->>'conectados_desde' ~ '^\d{2}/\d{2}/\d{4}$' then to_date(o->>'conectados_desde','DD/MM/YYYY') end;
    insert into relacao_ceo (pessoa_id, grau, conectados_desde, conversou, conexoes_em_comum, fonte)
    values (v_pid, case when o->>'grau' ~ '^[123]$' then (o->>'grau')::smallint end, v_desde,
      case lower(o->>'conversou_com_ceo') when 'sim' then true when 'não' then false when 'nao' then false end,
      case when o->>'conexoes_em_comum' ~ '^\d+$' then (o->>'conexoes_em_comum')::int end, 'cowork_sales_navigator')
    on conflict (pessoa_id) do update set grau = coalesce(excluded.grau, relacao_ceo.grau), conectados_desde = coalesce(excluded.conectados_desde, relacao_ceo.conectados_desde),
      conversou = coalesce(excluded.conversou, relacao_ceo.conversou), conexoes_em_comum = coalesce(excluded.conexoes_em_comum, relacao_ceo.conexoes_em_comum),
      fonte = 'cowork_sales_navigator', atualizado_em = now();

    -- sinais (substitui os desta fonte para a pessoa)
    delete from sinais where pessoa_id = v_pid and fonte = 'cowork_sales_navigator';
    if lower(coalesce(o->>'<viu_perfil_ + nome do CEO>','')) like 'sim%' then insert into sinais (pessoa_id, tipo, fonte) values (v_pid, 'viu_perfil_ceo', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'<interagiu_ + nome do CEO + _motim>','')) like 'sim%' then insert into sinais (pessoa_id, tipo, valor, fonte) values (v_pid, 'interagiu_ceo_motim', o->>'<interagiu_ + nome do CEO + _motim>', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'segue_motim','')) = 'sim' then insert into sinais (pessoa_id, tipo, fonte) values (v_pid, 'segue_motim', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'mudou_cargo_recente','')) like 'sim%' then
      v_troca := case when o->>'mudou_cargo_recente' ~ '\d{2}/\d{4}' then to_date('01/'||substring(o->>'mudou_cargo_recente' from '(\d{2}/\d{4})'),'DD/MM/YYYY') end;
      insert into sinais (pessoa_id, tipo, data, fonte) values (v_pid, 'troca_cargo', v_troca, 'cowork_sales_navigator');
    end if;
    if o->>'sinais' is not null then insert into sinais (pessoa_id, tipo, valor, fonte) values (v_pid,
      case when o->>'sinais' ~* 'troc|emprego|cargo' then 'troca_cargo' when o->>'sinais' ~* 'public' then 'publicacao' else 'outro' end, o->>'sinais', 'cowork_sales_navigator'); end if;

    if not v_fora then
      -- perfil profissional
      v_seg := (replace(substring(o->>'publicacao' from '([\d\.]+)\s*seguidor'), '.', ''))::int;
      v_freq := lower(trim(substring(o->>'publicacao' from ';\s*([a-zA-Zçã]+)')));
      v_comp := nullif(trim(split_part(coalesce(o->>'competencias_idiomas',''), ';', 1)), '');
      v_idio := nullif(trim(split_part(coalesce(o->>'competencias_idiomas',''), ';', 2)), '');
      insert into perfil_profissional (pessoa_id, resumo_sobre, seguidores, frequencia_publicacao, recomendacoes, competencias, idiomas, carreira_anterior, ganchos, fonte)
      values (v_pid, o->>'resumo_sobre', v_seg, case when v_freq in ('semanal','mensal','rara','nunca') then v_freq end, o->>'recomendacoes', v_comp, v_idio, o->>'carreira_anterior',
        coalesce(array(select trim(x) from unnest(string_to_array(o->>'ganchos_personalizacao', ';')) x where trim(x) <> ''), '{}'), 'cowork_sales_navigator')
      on conflict (pessoa_id) do update set resumo_sobre = coalesce(excluded.resumo_sobre, perfil_profissional.resumo_sobre), seguidores = coalesce(excluded.seguidores, perfil_profissional.seguidores),
        frequencia_publicacao = coalesce(excluded.frequencia_publicacao, perfil_profissional.frequencia_publicacao), recomendacoes = coalesce(excluded.recomendacoes, perfil_profissional.recomendacoes),
        competencias = coalesce(excluded.competencias, perfil_profissional.competencias), idiomas = coalesce(excluded.idiomas, perfil_profissional.idiomas),
        carreira_anterior = coalesce(excluded.carreira_anterior, perfil_profissional.carreira_anterior),
        ganchos = case when cardinality(excluded.ganchos) > 0 then excluded.ganchos else perfil_profissional.ganchos end, coletado_em = now();
      -- contatos que a conexão deixa à vista (decisão 34: só para a caixa pessoal do CEO)
      if o->>'email_contato' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(o->>'email_contato'), 'linkedin_contato_1o_grau', 'visto_no_perfil') on conflict do nothing; end if;
      if o->>'telefone_contato' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'telefone', regexp_replace(o->>'telefone_contato','[^0-9+]','','g'), 'linkedin_contato_1o_grau', 'visto_no_perfil') on conflict do nothing; end if;
      n_ok := n_ok + 1;
    else
      n_fora := n_fora + 1;
    end if;

    -- registro bruto
    insert into registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
    select 'cowork_sales_navigator', v_slug, v_pid, v_emp_id, 'cowork-1o-grau-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')),
      case when v_fora then jsonb_build_object('turma', o->>'turma', 'observacao', o->>'observacao', 'papel_sugerido', o->>'papel_sugerido') else o end
    where not exists (select 1 from registros_fonte r where r.fonte = 'cowork_sales_navigator' and r.id_na_fonte = v_slug and r.lote = 'cowork-1o-grau-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')));
  end loop;
  return jsonb_build_object('carregadas', n_ok, 'fora_sem_graduacao', n_fora);
end $f$;
revoke all on function banco_central.carga_cowork_1o_grau(jsonb) from public, anon, authenticated, service_role;
revoke all on function banco_central.slug_pct(text) from public, anon, authenticated, service_role;
