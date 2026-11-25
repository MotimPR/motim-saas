-- Motor de sinais, S01: leitura do porte em mil, corte por canal e perfil público.
-- Nome no Supabase: s01_porte_canal_e_perfil_publico
--
-- Vem depois de s01_correcoes_da_revisao (20261125000745). Três mudanças:
--
--   1. s01_porte_faixa lê o porte como o Sales Navigator escreve os números
--      grandes ("1,5 mil funcionários", "+ de 10.000"). Na primeira carga
--      (carga 6, 25/11/2026), "1,5 mil" virou 15 e cinco empresas de mais de mil
--      funcionários entraram como pequenas; os dados já foram corrigidos.
--   2. Cortar um rascunho corta só aquele canal (decisão do growth em
--      25/11/2026). O sinal não é mais descartado quando todos os canais com
--      rascunho foram cortados: fica em ajustar, à espera de texto novo ou do
--      descarte, que passa a ser um ato à parte (sinal_descarta), com o porquê,
--      e não volta sozinho.
--   3. Pessoa que entrou só pelo endereço do Sales Navigator, sem o perfil
--      público lido, não entra na fila nem pode ter rascunho aprovado (decisão
--      do growth em 25/11/2026): é o que garante que um opt-out antigo seja
--      reconhecido antes de qualquer abordagem. Quando a leitura traz o perfil
--      público e ele é de quem pediu para não ser abordado, o registro do Sales
--      Navigator ganha a mesma marca e o sinal dele sai.
--
-- O que não faz: não envia nada, não gasta crédito e não mexe nas tabelas do
-- repositório do outbound. Não muda coluna de nenhuma visão.
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_s01_porte_canal_e_perfil_publico.sql

-- 1. Leitura do porte -----------------------------------------------------------------

create or replace function banco_central.s01_porte_faixa(p text) returns text
language sql immutable parallel safe set search_path = '' as $$
  with t as (
    select lower(coalesce(p, '')) as s
  ), m as (
    -- "1,5 mil", "10 mil": o número vezes mil
    select s, (regexp_match(s, '([0-9]+(?:[.,][0-9]+)?)\s*mil'))[1] as mil from t
  ), n as (
    select case
      when mil is not null then (replace(mil, ',', '.')::numeric * 1000)::bigint
      -- senão, o primeiro número do texto, sem o separador de milhar
      -- ("51-200", "201 a 500", "1.001-5.000")
      else nullif((regexp_match(regexp_replace(s, '([0-9])[.,]([0-9]{3})', '\1\2', 'g'), '([0-9]+)'))[1], '')::bigint
    end
    -- "+ de 10.000" e "mais de 10.001" ficam acima do número escrito
    + case when s ~ '^\s*(\+|mais de|acima de)' then 1 else 0 end as v
    from m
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

-- 2. Cortar corta só o canal ----------------------------------------------------------

-- A situação do sinal sai dos rascunhos, olhando a última versão de cada canal:
-- aprovado quando ao menos um canal está aprovado e conferido; ajustar quando o
-- CEO pediu ajuste ou cortou todos os canais que tinham rascunho; em_revisao
-- enquanto falta a conferência ou a nova leitura do CEO. Não descarta o sinal:
-- isso é sinal_descarta. Não mexe em sinal enviado, expirado, descartado,
-- registrado ou em acompanhar.
create or replace function banco_central.sinal_situacao_recalcula(p_sinal_id bigint) returns text
language plpgsql set search_path = '' as $$
declare
  v_sit text; v_nova text;
  n int; n_prontos int; n_aprovados int; n_ajustar int; n_pendentes int; n_cortar int; v_porque text;
begin
  select s.situacao into v_sit from banco_central.sinais s where s.id = p_sinal_id for update;
  if v_sit is null or v_sit in ('enviado', 'expirado', 'descartado', 'registrado', 'acompanhar') then
    return v_sit;
  end if;
  with u as (
    select distinct on (r.canal) r.status, r.conferido_em, r.comentario_gaba
    from banco_central.sinal_rascunhos r
    where r.sinal_id = p_sinal_id and r.excluido_em is null
    order by r.canal, r.versao desc
  )
  select count(*), count(*) filter (where status = 'aprovado' and conferido_em is not null),
         count(*) filter (where status = 'aprovado' and conferido_em is null),
         count(*) filter (where status = 'ajustar'), count(*) filter (where status = 'pendente'),
         count(*) filter (where status = 'cortar'),
         string_agg(btrim(comentario_gaba), '; ') filter (where status = 'cortar')
    into n, n_prontos, n_aprovados, n_ajustar, n_pendentes, n_cortar, v_porque
  from u;
  v_nova := case
    when n = 0 then case when v_sit in ('rascunho', 'em_revisao', 'ajustar', 'aprovado') then 'novo' else v_sit end
    when n_prontos > 0 then 'aprovado'
    when n_ajustar > 0 then 'ajustar'
    when n_aprovados > 0 then 'em_revisao'
    when n_pendentes > 0 then case when v_sit in ('em_revisao', 'ajustar', 'aprovado') then 'em_revisao' else 'rascunho' end
    -- todos os canais com rascunho foram cortados: o sinal não é descartado
    -- sozinho; fica esperando texto novo ou o descarte, que é decisão à parte
    when n_cortar = n then 'ajustar'
    else v_sit end;
  if v_nova is distinct from v_sit then
    update banco_central.sinais set situacao = v_nova where id = p_sinal_id;
  end if;
  return v_nova;
end;
$$;

-- O descarte do sinal inteiro: uma decisão à parte, com o porquê, que não volta
-- sozinha. Os rascunhos ficam como estavam.
create function banco_central.sinal_descarta(p_sinal_id bigint, p_motivo text, p_por text)
returns text language plpgsql set search_path = '' as $$
declare v_sit text;
begin
  if p_motivo is null or btrim(p_motivo) = '' then raise exception 'descartar pede o porquê'; end if;
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem decidiu'; end if;
  perform set_config('app.usuario', p_por, true);
  select s.situacao into v_sit from banco_central.sinais s
   where s.id = p_sinal_id and s.codigo_sinal is not null and s.excluido_em is null for update;
  if v_sit is null then raise exception 'sinal % não existe', p_sinal_id; end if;
  if v_sit = 'enviado' then raise exception 'sinal % já foi enviado: não dá para descartar', p_sinal_id; end if;
  if v_sit = 'descartado' then return 'descartado'; end if;
  update banco_central.sinais set situacao = 'descartado', motivo_descarte = btrim(p_motivo) where id = p_sinal_id;
  return 'descartado';
end;
$$;

comment on function banco_central.sinal_descarta(bigint, text, text) is 'Descarta o sinal inteiro, com o porquê. É uma decisão à parte de cortar um rascunho, que corta só aquele canal. Sinal descartado não volta sozinho. Não descarta sinal já enviado.';

comment on column banco_central.sinais.situacao is 'novo (detectado), registrado (existe e soma pontos, sem pedir ação; pedido do S10), acompanhar (vale, mas ainda não entra na fila), rascunho (com rascunho), em_revisao (na fila do CEO ou à espera da conferência), ajustar (o CEO pediu ajuste, ou cortou todos os canais que tinham rascunho), aprovado (ao menos um canal aprovado pelo CEO e conferido pelo growth), descartado (por sinal_descarta, com o motivo), enviado (envio registrado) ou expirado (passou da janela).';

-- 3. Sem perfil público lido, fora da fila --------------------------------------------

-- A mesma visão, com um motivo de saída a mais: sem_perfil_publico_lido, para a
-- pessoa que só tem a chave do Sales Navigator. O sinal continua somando pontos
-- na conta. As colunas não mudam.
create or replace view banco_central.v_s01_avaliacao with (security_invoker = true) as
with abordadas as (
  -- pessoas abordadas nos últimos 180 dias: o que havia antes do repositório
  -- (abordagens e pessoa_lista), os toques enviados do repositório e os sinais
  -- enviados. sinal_id diz de qual sinal veio o envio, para o próprio sinal não
  -- se barrar.
  select a.pessoa_id, null::bigint as sinal_id from banco_central.abordagens a where a.enviado_em >= now() - interval '180 days'
  union
  select i.pessoa_id, tq.sinal_id from banco_central.v_toques tq join banco_central.v_inscricoes i on i.id = tq.inscricao_id
   where tq.envio = 'enviado' and tq.enviado_em >= now() - interval '180 days' and i.pessoa_id is not null
  union
  select pl.pessoa_id, null::bigint from banco_central.pessoa_lista pl where pl.abordado_em >= now() - interval '180 days'
  union
  select s2.pessoa_id, s2.id from banco_central.sinais s2
   where s2.situacao = 'enviado' and s2.excluido_em is null and s2.atualizado_em >= now() - interval '180 days' and s2.pessoa_id is not null
), base as (
  select s.id as sinal_id, s.pessoa_id, s.empresa_id, s.situacao, s.subtipo, s.data, s.valido_ate, s.pontos,
         s.fonte, s.fontes_extra, s.confianca, s.detalhes,
         (current_date - s.data) as dias_no_cargo,
         coalesce(s.detalhes ->> 'cargo_novo', pe.cargo) as cargo_novo,
         c.nivel, c.subarea,
         e.icp, e.situacao_hubspot,
         coalesce(pe.opt_out, false) or pe.excluido_motivo is not null as fora_por_pedido,
         -- entrou só pelo endereço do Sales Navigator: o perfil público ainda não foi lido
         (pe.id is not null and pe.chave like 'salesnav:%') as sem_perfil_publico,
         (s.situacao <> 'enviado'
          and exists (select 1 from abordadas a where a.pessoa_id = s.pessoa_id and a.sinal_id is distinct from s.id)) as abordado_180d,
         (s.detalhes ->> 'tem_superior')::boolean as superior_lido,
         sup.no_banco as superior_no_banco, sup.recente as superior_recente,
         (select count(distinct a.pessoa_id) from abordadas a join banco_central.pessoas p2 on p2.id = a.pessoa_id
           where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id) as outras_abordadas_na_empresa
  from banco_central.sinais s
  join banco_central.empresas e on e.id = s.empresa_id
  left join banco_central.pessoas pe on pe.id = s.pessoa_id
  cross join lateral banco_central.s01_classifica_cargo(coalesce(s.detalhes ->> 'cargo_novo', pe.cargo)) c
  -- quem está acima, só na empresa do sinal. "Recente" é quem começou na empresa
  -- de 90 dias antes do sinal para cá: esse está lá de fato. Líder mais antigo
  -- ou sem data pode ser justamente quem saiu.
  cross join lateral (
    select count(*) > 0 as no_banco,
           coalesce(bool_or(exists (
             select 1 from banco_central.vinculos v
              where v.pessoa_id = p2.id and v.empresa_id = s.empresa_id and v.atual and v.inicio >= s.data - 90)), false) as recente
    from banco_central.pessoas p2
    cross join lateral banco_central.s01_classifica_cargo(p2.cargo) c2
    where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id
      and c2.nivel in ('c_level', 'vp', 'diretor') and not c2.subarea
      and p2.excluido_motivo is null and not p2.opt_out
  ) sup
  where s.codigo_sinal = 'S01' and s.excluido_em is null
), regra as (
  select b.*,
    -- o que o Cowork leu vale; sem leitura, só o superior recente tira da fila
    coalesce(b.superior_lido, b.superior_recente) as tem_superior,
    (b.nivel in ('c_level', 'vp', 'diretor') and not b.subarea) as topo
  from base b
), motivo as (
  select r.*,
    (r.superior_lido is null and r.superior_no_banco and not r.superior_recente and r.nivel is not null and not r.topo) as conferir_lideranca,
    case
      when r.pessoa_id is null then 'sem_pessoa'
      when r.fora_por_pedido then 'pediu_para_nao_ser_abordado'
      when r.situacao = 'descartado' then 'descartado'
      when r.nivel is null then 'cargo_fora_da_regra'
      when not (r.topo or not r.tem_superior) then 'nao_lidera_a_area'
      when r.data < current_date - 90 or r.valido_ate < current_date or r.situacao = 'expirado' then 'fora_da_janela_de_90_dias'
      when r.data > current_date then 'data_no_futuro'
      when r.icp is distinct from 'sim' then 'empresa_fora_do_icp_ou_sem_porte'
      when r.situacao_hubspot = 'cliente' then 'cliente_ativo'
      when r.situacao_hubspot = 'negociacao_aberta' then 'negociacao_aberta'
      when r.sem_perfil_publico then 'sem_perfil_publico_lido'
      when r.abordado_180d then 'abordado_nos_ultimos_180_dias'
    end as motivo_regra
  from regra r
), ordem as (
  select m.*,
    (m.motivo_regra is null and m.situacao <> 'enviado') as candidato,
    -- a vez na empresa só entre os candidatos; quem já foi abordado conta à parte
    row_number() over (
      partition by m.empresa_id, (m.motivo_regra is null and m.situacao <> 'enviado')
      order by case m.nivel when 'c_level' then 1 when 'vp' then 2 when 'diretor' then 3 when 'head' then 4 else 5 end,
               m.subarea, m.data desc, m.sinal_id) as ordem_na_empresa
  from motivo m
)
select o.sinal_id, o.pessoa_id, o.empresa_id, o.detalhes ->> 'universo' as universo, o.situacao, o.subtipo,
       o.data, o.dias_no_cargo, o.valido_ate, o.cargo_novo, o.nivel, o.subarea, o.tem_superior, o.conferir_lideranca,
       o.fonte, o.fontes_extra, o.confianca, o.pontos,
       o.detalhes ->> 'tipo_troca' as tipo_troca,
       o.outras_abordadas_na_empresa,
       case when o.candidato then o.ordem_na_empresa end as ordem_na_empresa,
       coalesce(o.motivo_regra,
                case when o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa > 2 then 'mais_de_2_pessoas_na_empresa' end) as motivo_fora,
       (o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa <= 2) as elegivel,
       -- soma pontos na conta: a troca vale como "por que agora" mesmo com a
       -- pessoa já abordada ou sendo a terceira da empresa
       (o.situacao <> 'acompanhar'
        and coalesce(o.motivo_regra, '') in ('', 'cliente_ativo', 'negociacao_aberta', 'sem_perfil_publico_lido', 'abordado_nos_ultimos_180_dias')) as pontua
from ordem o;

comment on view banco_central.v_s01_avaliacao is 'A regra do S01 aplicada a cada sinal: sem opt-out, cargo de liderança, lidera a área, janela de 90 dias, empresa no ICP, fora de cliente e de negociação aberta, com o perfil público lido, sem abordagem em 180 dias e no máximo 2 pessoas por empresa (os candidatos em ordem de nível, mais quem já foi abordado). motivo_fora diz o primeiro motivo de saída; conferir_lideranca marca o head ou gerente que tem um líder mais antigo no banco sem leitura de quem está acima; pontua diz se o sinal soma na pontuação da conta.';

-- A carga, igual à da migração anterior, com uma mudança: quando o perfil
-- público lido é de quem pediu para não ser abordado e a pessoa já tinha
-- entrado só pelo Sales Navigator, esse registro ganha a marca de opt-out e o
-- sinal dele sai (vira marcação, com o motivo).
create or replace function banco_central.s01_carga_coleta(p jsonb, p_carga_id bigint default null, p_por text default 'chat S01')
returns jsonb
language plpgsql set search_path = '' as $$
declare
  hdr jsonb := p -> 0;
  o jsonb;
  i int;
  x record;
  v_lote text := 'cowork-s01-' || to_char(current_date, 'YYYY-MM-DD');
  v_emp bigint; v_emp_slug text; v_como text;
  v_pid bigint; v_pid_li bigint; v_pid_sn bigint; v_fora boolean;
  v_slug text; v_sn text; v_chave text; v_chave_li text; v_chave_sn text; v_url text;
  v_data date; v_post date; v_fdd text; v_tipo text; v_sub text; v_sup boolean; v_uni text; v_nivel text;
  v_sinal bigint; v_acao text; v_porte text;
  v_pares jsonb := '[]'::jsonb;
  n_linhas int := 0; n_incompletas int := 0; n_sem_data int := 0; n_cargo_fora int := 0; n_pedido int := 0;
  n_novos int := 0; n_fundidos int := 0; n_excluidos int := 0; n_estimadas int := 0;
  n_posts int := 0; n_posts_confirmam int := 0; n_posts_distantes int := 0;
  n_emp_criadas int := 0; n_emp_nome int := 0; n_pes_criadas int := 0; n_chaves int := 0;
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
    v_fdd := case when o ->> 'precisao' = 'estimada' then 'estimada' else 'periodo_do_cargo' end;
    if v_data is null and o ->> 'inicio_no_cargo' is null then
      v_data := banco_central.s01_data_estimada(o ->> 'trecho', o ->> 'lido_em');
      v_fdd := 'estimada';
      if v_data is not null then n_estimadas := n_estimadas + 1; end if;
    end if;
    if v_data is null or v_data > current_date then n_sem_data := n_sem_data + 1; continue; end if;

    -- cargo fora da regra não é troca de liderança: nada é gravado
    select c.nivel into v_nivel from banco_central.s01_classifica_cargo(o ->> 'cargo_novo') c;
    if v_nivel is null then n_cargo_fora := n_cargo_fora + 1; continue; end if;

    -- pessoa: pelo perfil público e pelo endereço do lead no Sales Navigator
    v_slug := banco_central.slug_pct(substring(o ->> 'pessoa_link' from '/in/([^/?#]+)'));
    v_sn := coalesce(substring(o ->> 'pessoa_link' from '/sales/(?:lead|people)/([^,/?#]+)'),
                     substring(o ->> 'pessoa_link_sales_navigator' from '/sales/(?:lead|people)/([^,/?#]+)'));
    v_chave_li := 'linkedin:' || v_slug;
    v_chave_sn := case when v_sn is not null then 'salesnav:' || v_sn
                       when v_slug is null then 'salesnav:' || md5(o ->> 'pessoa_link') end;
    v_url := 'https://www.linkedin.com/in/' || v_slug;
    v_chave := coalesce(v_chave_li, v_chave_sn);
    v_pid_li := null; v_pid_sn := null;
    select pe.id into v_pid_li from banco_central.pessoas pe where pe.chave = v_chave_li;
    select pe.id into v_pid_sn from banco_central.pessoas pe where pe.chave = v_chave_sn;

    -- quem pediu para não ser abordado ou para ter os dados excluídos: a linha é pulada inteira
    select coalesce(bool_or(pe.opt_out or pe.excluido_motivo is not null), false) into v_fora
      from banco_central.pessoas pe where pe.id in (v_pid_li, v_pid_sn);
    if v_fora then
      -- o perfil público bateu com quem pediu para não ser abordado, e a pessoa já
      -- tinha entrado só pelo Sales Navigator: esse registro ganha a mesma marca e
      -- o sinal dele sai
      if v_pid_li is not null and v_pid_sn is not null and v_pid_li <> v_pid_sn then
        update banco_central.pessoas pe set opt_out = true, atualizado_em = now()
         where pe.id = v_pid_sn and not pe.opt_out;
        perform set_config('app.motivo_exclusao', 'a pessoa pediu para não ser abordada: perfil público reconhecido', true);
        delete from banco_central.sinais s where s.codigo_sinal = 'S01' and s.pessoa_id = v_pid_sn and s.excluido_em is null;
        perform set_config('app.motivo_exclusao', '', true);
      end if;
      n_pedido := n_pedido + 1; continue;
    end if;

    -- empresa: pelo id da aba Pool; pela página exata do LinkedIn; pelo nome, só
    -- se a empresa achada não tiver outra página do mesmo tipo; senão, cria sem ICP
    v_emp := null; v_como := null;
    v_emp_slug := banco_central.s01_slug_empresa(o ->> 'empresa_linkedin');
    if o ->> 'empresa_id' ~ '^[0-9]+$' then
      select e.id into v_emp from banco_central.empresas e where e.id = (o ->> 'empresa_id')::bigint;
      if v_emp is not null then v_como := 'id'; end if;
    end if;
    if v_emp is null and v_emp_slug is not null then
      select e.id into v_emp from banco_central.empresas e
       where e.chave = 'linkedin:' || v_emp_slug or banco_central.s01_slug_empresa(e.linkedin_url) = v_emp_slug
       order by e.chave_fraca, e.id limit 1;
      if v_emp is not null then v_como := 'link'; end if;
    end if;
    if v_emp is null then
      -- a página numérica e a página com nome são endereços da mesma empresa: só
      -- há conflito quando as duas são do mesmo tipo e diferentes
      select e.id into v_emp from banco_central.empresas e
       where lower(e.nome) = lower(o ->> 'empresa')
         and not (v_emp_slug is not null
                  and banco_central.s01_slug_empresa(e.linkedin_url) is not null
                  and banco_central.s01_slug_empresa(e.linkedin_url) <> v_emp_slug
                  and (banco_central.s01_slug_empresa(e.linkedin_url) ~ '^[0-9]+$') = (v_emp_slug ~ '^[0-9]+$'))
       order by e.chave_fraca, e.id limit 1;
      if v_emp is not null then v_como := 'nome'; n_emp_nome := n_emp_nome + 1; end if;
    end if;
    v_porte := banco_central.s01_porte_faixa(o ->> 'porte_lido');
    if v_emp is null then
      insert into banco_central.empresas as e (chave, chave_fraca, nome, linkedin_url, porte_faixa, porte_fonte, porte_em, setor, setor_fonte)
      values (coalesce('linkedin:' || v_emp_slug, 'nome:' || lower(o ->> 'empresa')), v_emp_slug is null, o ->> 'empresa',
              case when v_emp_slug is not null then o ->> 'empresa_linkedin' end, v_porte,
              case when v_porte is not null then 'sales_navigator' end,
              case when v_porte is not null then current_date end,
              o ->> 'setor_lido', case when o ->> 'setor_lido' is not null then 'sales_navigator' end)
      on conflict (chave) do update set atualizado_em = now()
      returning e.id into v_emp;
      v_como := 'criada';
      n_emp_criadas := n_emp_criadas + 1;
    else
      -- completa só o que falta; não troca porte nem setor que já estavam no banco,
      -- e não grava a página quando o casamento foi só pelo nome
      update banco_central.empresas e set
        linkedin_url = case when v_como = 'nome' or v_emp_slug is null then e.linkedin_url else coalesce(e.linkedin_url, o ->> 'empresa_linkedin') end,
        porte_faixa = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(v_porte, e.porte_faixa) else e.porte_faixa end,
        porte_fonte = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then 'sales_navigator' else e.porte_fonte end,
        porte_em = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then current_date else e.porte_em end,
        setor = coalesce(e.setor, o ->> 'setor_lido'),
        setor_fonte = case when e.setor is null and o ->> 'setor_lido' is not null then 'sales_navigator' else e.setor_fonte end,
        atualizado_em = now()
      where e.id = v_emp;
    end if;

    if v_pid_li is not null and v_pid_sn is not null and v_pid_li <> v_pid_sn then
      -- a mesma pessoa em dois registros: a leitura vai para o do perfil público.
      -- Os sinais do S01 do outro passam para ele (ou saem, se ele já tem a mesma
      -- troca); a junção dos dois registros fica com o repositório.
      for x in select s.id, s.empresa_id, s.data from banco_central.sinais s
                where s.codigo_sinal = 'S01' and s.pessoa_id = v_pid_sn and s.excluido_em is null loop
        if exists (select 1 from banco_central.sinais s2
                    where s2.codigo_sinal = 'S01' and s2.pessoa_id = v_pid_li and s2.empresa_id = x.empresa_id
                      and s2.excluido_em is null and abs(s2.data - x.data) <= 45) then
          perform set_config('app.motivo_exclusao', 'mesma pessoa: perfil público encontrado em outro registro', true);
          delete from banco_central.sinais where id = x.id;
          perform set_config('app.motivo_exclusao', '', true);
        else
          update banco_central.sinais set pessoa_id = v_pid_li,
                 chave_dedup = 'S01|' || x.empresa_id || '|' || v_pid_li || '|' || to_char(x.data, 'YYYY-MM')
           where id = x.id;
        end if;
      end loop;
      v_pares := v_pares || jsonb_build_array(jsonb_build_array(v_pid_li, v_pid_sn));
      v_pid := v_pid_li;
    elsif v_pid_li is null and v_pid_sn is not null and v_chave_li is not null then
      -- entrou pelo Sales Navigator e agora tem perfil público: a chave troca na mesma pessoa
      update banco_central.pessoas set chave = v_chave_li, linkedin_url = v_url, atualizado_em = now() where id = v_pid_sn;
      v_pid := v_pid_sn;
      n_chaves := n_chaves + 1;
    else
      v_pid := coalesce(v_pid_li, v_pid_sn);
    end if;

    if v_pid is null then
      insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel, papel_fonte, area, contexto, fontes)
      values (v_chave, o ->> 'pessoa', o ->> 'cargo_novo', v_emp, v_url,
              case when v_nivel in ('c_level', 'vp', 'diretor', 'head') then 'decisor' when v_nivel = 'gerente' then 'ponte' end,
              'regra_s01', 'marketing_comunicacao', 'empresa', array['cowork_sales_navigator'])
      returning id into v_pid;
      n_pes_criadas := n_pes_criadas + 1;
    else
      -- a troca é o fato novo: cargo e empresa atuais passam a ser os lidos agora
      update banco_central.pessoas pe set
        cargo = o ->> 'cargo_novo', empresa_id = v_emp,
        linkedin_url = coalesce(pe.linkedin_url, v_url),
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
    if v_acao = 'novo' then n_novos := n_novos + 1;
    elsif v_acao = 'excluido_antes' then n_excluidos := n_excluidos + 1;
    else n_fundidos := n_fundidos + 1; end if;

    if v_sinal is not null then
      -- post de novo cargo: com data a até 45 dias, confirma e dá o dia; sem data
      -- legível, só confirma a troca; com data distante, não é desta troca
      if o ->> 'post_link' is not null or o ->> 'post_data' is not null then
        v_post := banco_central.s01_data_inicio(o ->> 'post_data');
        if v_post is not null and v_post <= current_date and abs(v_post - v_data) <= 45 then
          perform banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_post, 'post', 'linkedin_post',
                  'Post de novo cargo em ' || (o ->> 'post_data'), o ->> 'post_link',
                  o ->> 'cargo_anterior', o ->> 'empresa_anterior', v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por);
          n_posts := n_posts + 1;
        elsif v_post is null then
          perform banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_data, v_fdd, 'linkedin_post',
                  'Post de novo cargo (' || coalesce(o ->> 'post_data', 'sem data lida') || ')', o ->> 'post_link',
                  o ->> 'cargo_anterior', o ->> 'empresa_anterior', v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por);
          n_posts_confirmam := n_posts_confirmam + 1;
        else
          n_posts_distantes := n_posts_distantes + 1;
        end if;
      end if;

      -- o grau de conexão com o CEO e as listas de origem, como lidos agora; como a
      -- empresa foi casada fica o da primeira carga (na recarga, a empresa que a
      -- própria carga criou casaria pelo nome)
      update banco_central.sinais s set detalhes =
               s.detalhes
               || jsonb_strip_nulls(jsonb_build_object('grau_ceo', o ->> 'grau', 'listas', o ->> 'lista_do_sales_navigator'))
               || case when s.detalhes ? 'empresa_casada_por' then '{}'::jsonb else jsonb_build_object('empresa_casada_por', v_como) end
       where s.id = v_sinal;

      -- empresa sem ICP confirmado: o sinal existe, mas fica fora da fila
      update banco_central.sinais s set situacao = 'acompanhar'
       where s.id = v_sinal and s.situacao = 'novo'
         and exists (select 1 from banco_central.empresas e where e.id = v_emp and e.icp is distinct from 'sim');
      if found then n_acompanhar := n_acompanhar + 1; end if;
    end if;

    -- uma linha por pessoa e por lote; a recarga atualiza a que já existe
    update banco_central.registros_fonte rf set
      dados = o - 'pessoa' - 'pessoa_link' - 'pessoa_link_sales_navigator' - 'post_link' - 'observacao',
      pessoa_id = v_pid, empresa_id = v_emp, id_na_fonte = v_chave, coletado_em = now()
     where rf.fonte = 'cowork_sales_navigator' and rf.lote = v_lote
       and (rf.pessoa_id = v_pid or rf.id_na_fonte in (v_chave_li, v_chave_sn));
    if not found then
      insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
      values ('cowork_sales_navigator', v_chave, v_pid, v_emp, v_lote,
              o - 'pessoa' - 'pessoa_link' - 'pessoa_link_sales_navigator' - 'post_link' - 'observacao');
    end if;
  end loop;

  return jsonb_build_object(
    'lote', v_lote, 'linhas', n_linhas, 'incompletas', n_incompletas, 'sem_data_legivel', n_sem_data,
    'datas_estimadas', n_estimadas, 'cargo_fora_da_regra', n_cargo_fora, 'puladas_por_pedido', n_pedido,
    'sinais_novos', n_novos, 'sinais_fundidos', n_fundidos, 'sinais_excluidos_antes', n_excluidos,
    'posts_confirmando_data', n_posts, 'posts_confirmando_a_troca', n_posts_confirmam, 'posts_com_data_distante', n_posts_distantes,
    'empresas_criadas', n_emp_criadas, 'empresas_casadas_pelo_nome', n_emp_nome,
    'pessoas_criadas', n_pes_criadas, 'chaves_trocadas', n_chaves, 'pessoas_em_dobro', v_pares,
    'sinais_em_acompanhar', n_acompanhar);
end;
$$;

-- 4. Privilégios ----------------------------------------------------------------------

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
