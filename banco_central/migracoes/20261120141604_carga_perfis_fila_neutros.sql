-- Migração carga_perfis_fila_neutros (versão 20261120141604).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

CREATE OR REPLACE FUNCTION banco_central.carga_perfis_fila(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
declare
  hdr jsonb := p->0; o jsonb; i int; v_url text; v_grad text; v_fora boolean; v_res jsonb; v_lista_sn bigint; v_pid bigint; n_neutro int := 0;
  arr jsonb := jsonb_build_array(jsonb_build_array('sessao','url_perfil','nome','cargo','empresa','url_empresa_linkedin','funcionarios','setor','local','grau','trabalha_em_empresa','papel_sugerido','turma','epoca','sinais','conectados_desde','conversou_com_ceo','observacao','area','ano_conclusao','tempo_no_cargo','carreira_anterior','email_contato','telefone_contato','ganchos_personalizacao','mudou_cargo_recente','<viu_perfil_ + nome do CEO>','<interagiu_ + nome do CEO + _motim>','segue_motim','conexoes_em_comum','resumo_sobre','publicacao','recomendacoes','competencias_idiomas'));
  chaves_fora_1o text[] := '{}';
begin
  select id into v_lista_sn from listas where codigo = 'sales_navigator_1o_grau';
  for i in 1..jsonb_array_length(p)-1 loop
    select jsonb_object_agg(hdr->>k, nullif(trim(coalesce(p->i->>k, '')), '')) into o
      from generate_series(0, jsonb_array_length(hdr)-1) k;
    continue when o->>'url_perfil' is null and o->>'id_banco' is null;
    v_url := null; v_pid := null;
    if o->>'id_banco' ~ '^\d+$' then select id, linkedin_url into v_pid, v_url from pessoas where id = (o->>'id_banco')::bigint; end if;
    v_url := coalesce(v_url, o->>'url_perfil');
    v_grad := lower(coalesce(o->>'graduacao_direito_usp', ''));
    -- 20/11: "sim (a confirmar)", "não confirmado" e "sem formação visível" não são confirmação nem saída da fila.
    -- Ficam só no registro bruto e no grau de conexão; a pessoa segue como estava.
    if v_grad like 'sim (a confirmar%' or v_grad like 'não confirmado%' or v_grad like 'nao confirmado%' or v_grad like 'sem formação%' or v_grad like 'sem formacao%' then
      if v_pid is not null then
        insert into registros_fonte (fonte, id_na_fonte, pessoa_id, lote, dados)
        select 'cowork_fila_formacao', o->>'id_banco', v_pid, 'fila-formacao-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')),
          jsonb_build_object('ordem_fila', o->>'ordem_fila', 'graduacao_direito_usp', o->>'graduacao_direito_usp', 'observacao', o->>'observacao', 'grau', o->>'grau')
        where not exists (select 1 from registros_fonte r where r.fonte='cowork_fila_formacao' and r.id_na_fonte = o->>'id_banco'
          and r.dados->>'graduacao_direito_usp' = o->>'graduacao_direito_usp' and r.lote = 'fila-formacao-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')));
        if o->>'grau' ~ '^[123]$' then
          insert into relacao_ceo (pessoa_id, grau, fonte) values (v_pid, (o->>'grau')::smallint, 'cowork_sales_navigator')
          on conflict (pessoa_id) do update set grau = excluded.grau, atualizado_em = now();
        end if;
      end if;
      n_neutro := n_neutro + 1;
      continue;
    end if;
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
  delete from pessoa_lista pl using pessoas pe
   where pl.pessoa_id = pe.id and pl.lista_id = v_lista_sn and pe.chave = any(chaves_fora_1o);
  return v_res || jsonb_build_object('fora_do_1o_grau', cardinality(chaves_fora_1o), 'neutros', n_neutro);
end $function$;
