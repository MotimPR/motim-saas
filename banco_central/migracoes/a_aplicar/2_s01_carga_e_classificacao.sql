-- Migração do S01, depois da base (motor_sinais_base_e_s01): carga da coleta do
-- Cowork e classificação de ICP das empresas captadas fora do pool. MOT-282.
--
-- Decisão do Felipe em 24/11/2026: o S01 capta toda troca de liderança de
-- marketing, de qualquer porte, e classifica a empresa como ICP ou não. O banco
-- propõe, o Felipe confirma, e só a empresa confirmada entra no pool e na fila
-- do Gaba.
--
-- O que faz:
--   1. empresas.icp passa a aceitar nao_fora_do_alvo: a empresa tem o porte da
--      faixa, mas o Felipe decidiu que não é alvo (por exemplo, fora do Brasil).
--      Serve também à limpeza do pool (MOT-280).
--   2. s01_porte_faixa e s01_data_inicio: leem o porte e a data como o Sales
--      Navigator mostra.
--   3. s01_carga_coleta: carrega as linhas da aba "Coleta S01" da planilha
--      restrita. Pode rodar de novo sem duplicar.
--   4. v_s01_classificacao_icp e empresa_decide_icp: a fila de classificação
--      (aba "Classificação de ICP") e a gravação da decisão do Felipe.
--
-- O que não faz: não envia nada, não gasta crédito e não mexe nas tabelas do
-- repositório do outbound.
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_s01_carga_e_classificacao.sql

-- 1. Valor novo de ICP ------------------------------------------------------------

alter table banco_central.empresas drop constraint empresas_icp_check;
alter table banco_central.empresas add constraint empresas_icp_check check (
  icp is null or icp = any (array['sim', 'nao_501_1000', 'nao_mais_1000', 'nao_ate_50', 'nao_fora_do_alvo', 'sem_dado']));

-- 2. Leitura de porte e de data -----------------------------------------------------

create function banco_central.s01_porte_faixa(p text) returns text
language sql immutable parallel safe set search_path = '' as $$
  -- pega o primeiro número do texto ("51-200", "201 a 500", "Mais de 10.001")
  with n as (
    select nullif((regexp_match(replace(replace(coalesce(p, ''), '.', ''), ',', ''), '([0-9]+)'))[1], '')::bigint as v
  )
  select case
    when v is null then null
    when v <= 50 then '1-50'
    when v <= 200 then '51-200'
    when v <= 500 then '201-500'
    when v <= 1000 then '501-1000'
    when v <= 5000 then '1001-5000'
    when v <= 10000 then '5001-10000'
    else '10001+' end
  from n;
$$;

create function banco_central.s01_data_inicio(p text) returns date
language plpgsql immutable set search_path = '' as $$
declare
  t text := lower(btrim(coalesce(p, '')));
  m text[];
  v_mes int;
begin
  if t = '' then return null; end if;
  m := regexp_match(t, '^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?');
  if m is not null then return make_date(m[1]::int, m[2]::int, coalesce(m[3], '1')::int); end if;
  m := regexp_match(t, '(\d{1,2})/(\d{1,2})/(\d{4})');
  if m is not null then return make_date(m[3]::int, m[2]::int, m[1]::int); end if;
  m := regexp_match(t, '(\d{1,2})/(\d{4})');
  if m is not null then return make_date(m[2]::int, m[1]::int, 1); end if;
  m := regexp_match(t, '(jan|fev|feb|mar|abr|apr|mai|may|jun|jul|ago|aug|set|sep|out|oct|nov|dez|dec)[a-zç]*\.?\s*(?:de\s+|/)?\s*(\d{4})');
  if m is not null then
    v_mes := case m[1] when 'jan' then 1 when 'fev' then 2 when 'feb' then 2 when 'mar' then 3 when 'abr' then 4
      when 'apr' then 4 when 'mai' then 5 when 'may' then 5 when 'jun' then 6 when 'jul' then 7 when 'ago' then 8
      when 'aug' then 8 when 'set' then 9 when 'sep' then 9 when 'out' then 10 when 'oct' then 10 when 'nov' then 11
      else 12 end;
    return make_date(m[2]::int, v_mes, 1);
  end if;
  return null;
exception when others then
  return null;
end;
$$;

-- 3. Carga da coleta ------------------------------------------------------------------

-- p é a aba "Coleta S01" como vem da planilha: a primeira linha é o cabeçalho e
-- as outras são as leituras. Devolve um resumo só com contagens.
create function banco_central.s01_carga_coleta(p jsonb, p_carga_id bigint default null, p_por text default 'chat S01')
returns jsonb
language plpgsql set search_path = '' as $$
declare
  hdr jsonb := p -> 0;
  o jsonb;
  i int;
  v_lote text := 'cowork-s01-' || to_char(current_date, 'YYYY-MM-DD');
  v_emp bigint; v_emp_slug text; v_pid bigint; v_slug text; v_chave text; v_url text;
  v_data date; v_fdd text; v_tipo text; v_sub text; v_sup boolean; v_uni text; v_nivel text;
  v_sinal bigint; v_acao text; v_porte text;
  n_linhas int := 0; n_incompletas int := 0; n_sem_data int := 0; n_cargo_fora int := 0;
  n_novos int := 0; n_fundidos int := 0; n_posts int := 0; n_emp_criadas int := 0; n_pes_criadas int := 0;
  n_acompanhar int := 0;
begin
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', v_lote, true);
  if p_carga_id is not null then perform set_config('app.carga_id', p_carga_id::text, true); end if;

  for i in 1 .. jsonb_array_length(p) - 1 loop
    select jsonb_object_agg(hdr ->> k, nullif(btrim(coalesce(p -> i ->> k, '')), '')) into o
      from generate_series(0, jsonb_array_length(hdr) - 1) k;
    continue when o is null or (o ->> 'pessoa' is null and o ->> 'empresa' is null);
    n_linhas := n_linhas + 1;

    if o ->> 'pessoa' is null or o ->> 'pessoa_link' is null or o ->> 'empresa' is null
       or o ->> 'cargo_novo' is null or o ->> 'trecho' is null then
      n_incompletas := n_incompletas + 1; continue;
    end if;

    v_data := banco_central.s01_data_inicio(o ->> 'inicio_no_cargo');
    if v_data is null or v_data > current_date then n_sem_data := n_sem_data + 1; continue; end if;
    v_fdd := case when o ->> 'precisao' = 'estimada' then 'estimada' else 'periodo_do_cargo' end;

    select c.nivel into v_nivel from banco_central.s01_classifica_cargo(o ->> 'cargo_novo') c;
    if v_nivel is null then n_cargo_fora := n_cargo_fora + 1; end if;

    -- empresa: pelo id da aba Pool, pela página do LinkedIn, pelo nome; senão, cria sem ICP
    v_emp := null;
    v_emp_slug := lower(substring(o ->> 'empresa_linkedin' from '/(?:company|school)/([^/?#]+)'));
    if o ->> 'empresa_id' ~ '^[0-9]+$' then
      select e.id into v_emp from banco_central.empresas e where e.id = (o ->> 'empresa_id')::bigint;
    end if;
    if v_emp is null and v_emp_slug is not null then
      select e.id into v_emp from banco_central.empresas e
       where e.chave = 'linkedin:' || v_emp_slug or lower(e.linkedin_url) like '%/company/' || v_emp_slug || '%'
       order by e.chave_fraca, e.id limit 1;
    end if;
    if v_emp is null then
      select e.id into v_emp from banco_central.empresas e
       where lower(e.nome) = lower(o ->> 'empresa') order by e.chave_fraca, e.id limit 1;
    end if;
    v_porte := banco_central.s01_porte_faixa(o ->> 'porte_lido');
    if v_emp is null then
      insert into banco_central.empresas as e (chave, chave_fraca, nome, linkedin_url, porte_faixa, porte_fonte, porte_em, setor, setor_fonte)
      values (coalesce('linkedin:' || v_emp_slug, 'nome:' || lower(o ->> 'empresa')), v_emp_slug is null, o ->> 'empresa',
              o ->> 'empresa_linkedin', v_porte, case when v_porte is not null then 'sales_navigator' end,
              case when v_porte is not null then current_date end,
              o ->> 'setor_lido', case when o ->> 'setor_lido' is not null then 'sales_navigator' end)
      on conflict (chave) do update set atualizado_em = now()
      returning e.id into v_emp;
      n_emp_criadas := n_emp_criadas + 1;
    else
      -- completa só o que falta; não troca porte nem setor que já estavam no banco
      update banco_central.empresas e set
        linkedin_url = coalesce(e.linkedin_url, o ->> 'empresa_linkedin'),
        porte_faixa = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(v_porte, e.porte_faixa) else e.porte_faixa end,
        porte_fonte = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then 'sales_navigator' else e.porte_fonte end,
        porte_em = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then current_date else e.porte_em end,
        setor = coalesce(e.setor, o ->> 'setor_lido'),
        setor_fonte = case when e.setor is null and o ->> 'setor_lido' is not null then 'sales_navigator' else e.setor_fonte end,
        atualizado_em = now()
      where e.id = v_emp;
    end if;

    -- pessoa: pelo perfil público quando houver; senão, pelo endereço do lead no Sales Navigator
    v_slug := banco_central.slug_pct(substring(o ->> 'pessoa_link' from '/in/([^/?#]+)'));
    if v_slug is not null then
      v_chave := 'linkedin:' || v_slug;
      v_url := 'https://www.linkedin.com/in/' || v_slug;
    else
      v_chave := 'salesnav:' || coalesce(substring(o ->> 'pessoa_link' from '/sales/(?:lead|people)/([^,/?#]+)'), md5(o ->> 'pessoa_link'));
      v_url := null;
    end if;
    select pe.id into v_pid from banco_central.pessoas pe where pe.chave = v_chave;
    if v_pid is null then
      insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel, papel_fonte, area, contexto, fontes)
      values (v_chave, o ->> 'pessoa', o ->> 'cargo_novo', v_emp, v_url,
              case when v_nivel in ('c_level', 'vp', 'diretor', 'head') then 'decisor' when v_nivel = 'gerente' then 'ponte' end,
              case when v_nivel is not null then 'regra_s01' end,
              'marketing_comunicacao', 'empresa', array['cowork_sales_navigator'])
      returning id into v_pid;
      n_pes_criadas := n_pes_criadas + 1;
    else
      -- a troca é o fato novo: cargo e empresa atuais passam a ser os lidos agora
      update banco_central.pessoas pe set
        cargo = o ->> 'cargo_novo', empresa_id = v_emp,
        area = coalesce(pe.area, 'marketing_comunicacao'),
        fontes = array(select distinct unnest(pe.fontes || array['cowork_sales_navigator'])),
        atualizado_em = now()
      where pe.id = v_pid;
    end if;

    -- vínculo: o novo vira o atual; os anteriores deixam de ser
    update banco_central.vinculos v set atual = false, fim = coalesce(v.fim, v_data)
     where v.pessoa_id = v_pid and v.atual and (v.empresa_id is distinct from v_emp or v.cargo is distinct from o ->> 'cargo_novo');
    if not exists (select 1 from banco_central.vinculos v where v.pessoa_id = v_pid and v.atual
                    and v.empresa_id is not distinct from v_emp and v.cargo is not distinct from o ->> 'cargo_novo') then
      insert into banco_central.vinculos (pessoa_id, empresa_id, empresa_texto, cargo, inicio, atual, fonte)
      values (v_pid, v_emp, o ->> 'empresa', o ->> 'cargo_novo', v_data, true, 'cowork_sales_navigator');
    end if;

    v_tipo := case when o ->> 'tipo_troca' in ('externa', 'promocao', 'lateral') then o ->> 'tipo_troca' end;
    v_sup := case when lower(o ->> 'tem_superior') like 'sim%' then true
                  when lower(o ->> 'tem_superior') in ('nao', 'não') then false end;
    v_uni := case when o ->> 'origem' like 'pool%' or o ->> 'empresa_id' ~ '^[0-9]+$' then 'pool' else 'busca_salva' end;
    v_sub := case
      when v_tipo = 'promocao' then 'promovida_de_dentro'
      when v_tipo = 'lateral' then 'mudanca_lateral'
      when lower(o ->> 'primeira_lideranca') like 'sim%' then 'primeira_lideranca'
      when v_tipo = 'externa' and o ->> 'setor_empresa_anterior' is not null and o ->> 'setor_lido' is not null then
        case when lower(o ->> 'setor_empresa_anterior') = lower(o ->> 'setor_lido') then 'mesmo_setor' else 'outro_setor' end
    end;

    select r.sinal_id, r.acao into v_sinal, v_acao
    from banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_data, v_fdd, 'cowork_sales_navigator',
           o ->> 'trecho', o ->> 'pessoa_link', o ->> 'cargo_anterior', o ->> 'empresa_anterior',
           v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por) r;
    if v_acao = 'novo' then n_novos := n_novos + 1; else n_fundidos := n_fundidos + 1; end if;

    -- post de novo cargo confirma a data
    if o ->> 'post_link' is not null and banco_central.s01_data_inicio(o ->> 'post_data') is not null then
      perform banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', banco_central.s01_data_inicio(o ->> 'post_data'),
              'post', 'linkedin_post', 'Post de novo cargo em ' || (o ->> 'post_data'), o ->> 'post_link',
              o ->> 'cargo_anterior', o ->> 'empresa_anterior', v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por);
      n_posts := n_posts + 1;
    end if;

    -- empresa sem ICP confirmado: o sinal existe, mas fica fora da fila
    update banco_central.sinais s set situacao = 'acompanhar'
     where s.id = v_sinal and s.situacao = 'novo'
       and exists (select 1 from banco_central.empresas e where e.id = v_emp and e.icp is distinct from 'sim');
    if found then n_acompanhar := n_acompanhar + 1; end if;

    insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
    values ('cowork_sales_navigator', v_chave, v_pid, v_emp, v_lote, o - 'pessoa' - 'pessoa_link');
  end loop;

  return jsonb_build_object(
    'lote', v_lote, 'linhas', n_linhas, 'incompletas', n_incompletas, 'sem_data_legivel', n_sem_data,
    'cargo_fora_da_regra', n_cargo_fora, 'sinais_novos', n_novos, 'sinais_fundidos', n_fundidos,
    'posts_confirmando_data', n_posts, 'empresas_criadas', n_emp_criadas, 'pessoas_criadas', n_pes_criadas,
    'sinais_em_acompanhar', n_acompanhar);
end;
$$;

comment on function banco_central.s01_carga_coleta(jsonb, bigint, text) is 'Carrega a aba "Coleta S01" (primeira linha é o cabeçalho). Casa empresa e pessoa com o banco, cria quem falta sem marcar ICP, atualiza cargo e vínculo, grava o sinal com s01_registra e deixa em acompanhar o sinal de empresa sem ICP confirmado. Devolve só contagens.';

-- 4. Classificação de ICP ----------------------------------------------------------------

-- Empresas com sinal do S01 e sem ICP confirmado: o que vai para a aba
-- "Classificação de ICP". Não tem dado de pessoa.
create view banco_central.v_s01_classificacao_icp with (security_invoker = true) as
select e.id as empresa_id, e.nome as empresa, e.linkedin_url, e.porte_faixa, e.porte_fonte, e.setor, e.situacao_hubspot,
       case
         when e.porte_faixa in ('51-200', '201-500', '51-500') then 'ICP'
         when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then 'sem porte'
         else 'fora da faixa' end as proposta,
       case
         when e.situacao_hubspot in ('cliente', 'negociacao_aberta') then 'já é ' || replace(e.situacao_hubspot, '_', ' ') || ' no HubSpot'
         when e.porte_faixa in ('51-200', '201-500', '51-500') then 'porte de ' || e.porte_faixa || ' funcionários'
         when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then 'porte não lido'
         else 'porte de ' || e.porte_faixa || ' funcionários' end as motivo,
       e.icp as icp_no_banco,
       count(s.id) as sinais_s01
from banco_central.empresas e
join banco_central.sinais s on s.empresa_id = e.id and s.codigo_sinal = 'S01' and s.excluido_em is null
where e.icp is null or e.icp = 'sem_dado'
group by e.id;

-- A decisão do Felipe: ICP, não é ICP ou conferir porte.
create function banco_central.empresa_decide_icp(p_empresa_id bigint, p_decisao text, p_por text, p_observacao text default null)
returns text language plpgsql set search_path = '' as $$
declare v_porte text; v_icp text;
begin
  if p_decisao not in ('ICP', 'não é ICP', 'conferir porte') then
    raise exception 'decisão inválida: %', p_decisao;
  end if;
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem decidiu'; end if;
  perform set_config('app.usuario', p_por, true);
  select porte_faixa into v_porte from banco_central.empresas where id = p_empresa_id for update;
  if not found then raise exception 'empresa % não existe', p_empresa_id; end if;
  v_icp := case p_decisao
    when 'ICP' then 'sim'
    when 'conferir porte' then 'sem_dado'
    else case
      when v_porte = '1-50' then 'nao_ate_50'
      when v_porte = '501-1000' then 'nao_501_1000'
      when v_porte in ('1001-5000', '5001-10000', '10001+') then 'nao_mais_1000'
      else 'nao_fora_do_alvo' end
  end;
  update banco_central.empresas set icp = v_icp, atualizado_em = now(),
         observacoes = case when nullif(btrim(p_observacao), '') is null then observacoes
                            else concat_ws(' | ', observacoes, 'ICP (' || to_char(current_date, 'DD/MM/YYYY') || ', ' || p_por || '): ' || btrim(p_observacao)) end
  where id = p_empresa_id;
  -- confirmada como ICP: os sinais do S01 que esperavam voltam a "novo" e entram na regra
  if v_icp = 'sim' then
    update banco_central.sinais set situacao = 'novo'
     where empresa_id = p_empresa_id and codigo_sinal = 'S01' and situacao = 'acompanhar' and excluido_em is null;
  end if;
  return v_icp;
end;
$$;

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
