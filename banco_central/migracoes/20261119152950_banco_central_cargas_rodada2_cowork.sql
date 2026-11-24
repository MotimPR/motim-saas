-- Migração banco_central_cargas_rodada2_cowork (versão 20261119152950).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

-- Aba "1º grau": troca células de erro de fórmula por vazio e chama a carga de sempre.
create or replace function banco_central.carga_aba_1o_grau(p jsonb)
returns jsonb language plpgsql set search_path to 'banco_central', 'pg_temp' as $$
declare limpo jsonb;
begin
  select jsonb_agg(case when n = 1 then r else
           (select jsonb_agg(case when c #>> '{}' ~ '^#(ERROR!|NAME\?|VALUE!|REF!|N/A)' then '""'::jsonb else c end order by k)
              from jsonb_array_elements(r) with ordinality e(c, k)) end order by n)
    into limpo
    from jsonb_array_elements(p) with ordinality a(r, n);
  return carga_cowork_1o_grau(limpo);
end $$;

-- Aba "Perfis da fila": traduz para o formato da aba "1º grau" e usa a URL do banco quando há id_banco.
create or replace function banco_central.carga_perfis_fila(p jsonb)
returns jsonb language plpgsql set search_path to 'banco_central', 'pg_temp' as $$
declare
  hdr jsonb := p->0; o jsonb; i int; v_url text; v_grad text; v_fora boolean; v_res jsonb; v_lista_sn bigint;
  arr jsonb := jsonb_build_array(jsonb_build_array('sessao','url_perfil','nome','cargo','empresa','url_empresa_linkedin','funcionarios','setor','local','grau','trabalha_em_empresa','papel_sugerido','turma','epoca','sinais','conectados_desde','conversou_com_ceo','observacao','area','ano_conclusao','tempo_no_cargo','carreira_anterior','email_contato','telefone_contato','ganchos_personalizacao','mudou_cargo_recente','<viu_perfil_ + nome do CEO>','<interagiu_ + nome do CEO + _motim>','segue_motim','conexoes_em_comum','resumo_sobre','publicacao','recomendacoes','competencias_idiomas'));
  chaves_fora_1o text[] := '{}';
begin
  select id into v_lista_sn from listas where codigo = 'sales_navigator_1o_grau';
  for i in 1..jsonb_array_length(p)-1 loop
    select jsonb_object_agg(hdr->>k, nullif(trim(coalesce(p->i->>k, '')), '')) into o
      from generate_series(0, jsonb_array_length(hdr)-1) k;
    continue when o->>'url_perfil' is null and o->>'id_banco' is null;
    v_url := null;
    if o->>'id_banco' ~ '^\d+$' then select linkedin_url into v_url from pessoas where id = (o->>'id_banco')::bigint; end if;
    v_url := coalesce(v_url, o->>'url_perfil');
    v_grad := lower(coalesce(o->>'graduacao_direito_usp', ''));
    v_fora := v_grad not in ('', 'sim');
    arr := arr || jsonb_build_array(jsonb_build_array(
      o->>'sessao', v_url, o->>'nome', o->>'cargo_atual', o->>'empresa_atual', o->>'url_empresa_linkedin', o->>'funcionarios', o->>'setor', null,
      o->>'grau', null, case when v_fora then 'fora' end,
      case when v_fora then o->>'graduacao_direito_usp' else o->>'ano_inicio' end,
      o->>'epoca', o->>'sinais', o->>'conectados_desde', o->>'conversou_com_ceo', o->>'observacao', null, o->>'ano_conclusao',
      o->>'tempo_no_cargo', o->>'carreira_anterior', o->>'email_contato',
      case when o->>'telefone_contato' ~ '^#' then null else o->>'telefone_contato' end,
      o->>'ganchos', o->>'mudou_cargo_recente', null, null, null, o->>'conexoes_em_comum', o->>'resumo_sobre',
      case when o->>'seguidores' is not null then o->>'seguidores' || ' seguidores' end, null, null));
    if coalesce(o->>'grau', '') <> '1' then
      chaves_fora_1o := chaves_fora_1o || ('linkedin:' || slug_pct(substring(v_url from '/in/([^/?#]+)')));
    end if;
  end loop;
  v_res := carga_cowork_1o_grau(arr);
  -- quem não é 1º grau não entra na lista do Sales Navigator 1º grau
  delete from pessoa_lista pl using pessoas pe
   where pl.pessoa_id = pe.id and pl.lista_id = v_lista_sn and pe.chave = any(chaves_fora_1o);
  return v_res || jsonb_build_object('fora_do_1o_grau', cardinality(chaves_fora_1o));
end $$;

-- Aba "Responsáveis pelo marketing": pessoa de marketing ligada à empresa do ex-aluno.
create or replace function banco_central.carga_responsaveis_marketing(p jsonb)
returns jsonb language plpgsql set search_path to 'banco_central', 'pg_temp' as $$
declare hdr jsonb := p->0; o jsonb; i int; v_emp bigint; v_slug text; v_emp_slug text; v_pid bigint; n int := 0; n_sem int := 0;
begin
  for i in 1..jsonb_array_length(p)-1 loop
    select jsonb_object_agg(hdr->>k, nullif(trim(coalesce(p->i->>k, '')), '')) into o
      from generate_series(0, jsonb_array_length(hdr)-1) k;
    if o->>'nome' is null or o->>'url_perfil' is null then n_sem := n_sem + 1; continue; end if;
    v_emp_slug := lower(substring(o->>'url_empresa_linkedin' from '/company/([^/?#]+)'));
    v_emp := null;
    if v_emp_slug is not null then
      select id into v_emp from empresas where chave = 'linkedin:' || v_emp_slug
         or lower(linkedin_url) like '%/company/' || v_emp_slug || '%' order by id limit 1;
    end if;
    if v_emp is null and o->>'empresa' is not null then
      select id into v_emp from empresas where lower(nome) = lower(o->>'empresa') order by chave_fraca, id limit 1;
    end if;
    v_slug := slug_pct(substring(o->>'url_perfil' from '/in/([^/?#]+)'));
    continue when v_slug is null;
    insert into pessoas as pp (chave, nome, cargo, empresa_id, linkedin_url, papel, papel_fonte, area, contexto, fontes)
    values ('linkedin:' || v_slug, o->>'nome', o->>'cargo', v_emp,
            'https://www.' || regexp_replace(o->>'url_perfil', '^https?://(www\.)?', ''),
            'decisor', 'cowork_pagina_empresa', 'marketing_comunicacao', 'empresa', array['cowork_pagina_empresa'])
    on conflict (chave) do update set
      cargo = coalesce(pp.cargo, excluded.cargo), empresa_id = coalesce(pp.empresa_id, excluded.empresa_id),
      area = coalesce(pp.area, excluded.area),
      fontes = array(select distinct unnest(pp.fontes || array['cowork_pagina_empresa'])), atualizado_em = now()
    returning id into v_pid;
    insert into relacao_ceo (pessoa_id, grau, fonte)
    values (v_pid, case when o->>'grau' ~ '^[123]' then left(o->>'grau', 1)::smallint end, 'cowork_pagina_empresa')
    on conflict (pessoa_id) do update set grau = coalesce(relacao_ceo.grau, excluded.grau);
    insert into responsaveis_marketing (empresa_id, pessoa_id, nome, cargo, fonte, visto_em)
    select v_emp, v_pid, o->>'nome', o->>'cargo', coalesce(o->>'fonte', 'cowork_pagina_empresa'), now()
    where not exists (select 1 from responsaveis_marketing r where r.pessoa_id = v_pid and r.empresa_id is not distinct from v_emp);
    insert into registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
    values ('cowork_pagina_empresa', v_slug, v_pid, v_emp, 'cowork-responsaveis-marketing-2026-11-18', o);
    n := n + 1;
  end loop;
  return jsonb_build_object('gravados', n, 'sem_pessoa', n_sem);
end $$;

revoke all on function banco_central.carga_aba_1o_grau(jsonb), banco_central.carga_perfis_fila(jsonb), banco_central.carga_responsaveis_marketing(jsonb) from public, anon, authenticated;
