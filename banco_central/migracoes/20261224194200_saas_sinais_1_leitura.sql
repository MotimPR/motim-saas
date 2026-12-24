-- Módulo Sinais do SaaS, parte 1: a leitura das empresas monitoradas e dos sinais delas (MOT-556, épico MOT-273).
-- Nome no Supabase: saas_sinais_1_leitura. Vem depois da cockpit_4 (o filtro único) e do motor de sinais (as visões).
--
-- Por quê: o Felipe pediu em 24/12/2026 "uma aba la com nomes das empresas que estamos monitorando". Hoje os sinais só
-- aparecem no banco e em planilha.
--
-- Decisões do Felipe em 24/12/2026 (MOT-556):
--   - as empresas são as de prospecção e as de negociação aberta. "Cliente ativo e ex-cliente ficam fora da primeira
--     versão";
--   - todas as monitoradas aparecem, com as que têm sinal válido no topo;
--   - sinal sobre uma pessoa mostra nome, cargo e link. Só ver e filtrar.
--
-- O que cria: a função cockpit.ler_sinais(), só de leitura. Devolve uma linha com um JSON, ou zero linhas para quem não
-- passa em saas.e_membro(). Fica no esquema cockpit porque ele já está exposto na API e é onde mora o filtro único.
-- Nenhuma tabela, visão, política ou grant de tabela. O esquema banco_central não é tocado.
--
-- Regras:
--   - prospeccao: a v_pool_icp sem o ex-cliente. A visão só tira cliente e negociação aberta (em 24/12/2026, 10 das 439
--     eram ex-cliente), e não muda aqui porque o S01 depende dela;
--   - negociacao: situacao_hubspot = 'negociacao_aberta', de qualquer porte;
--   - o grupo é um texto aberto: 'cliente' pode entrar depois sem mudar o formato;
--   - sinal válido: a v_sinais_ativos (com código, não excluído, fora de descartado e expirado, dentro da validade).
--     A visão compara a validade com current_date, e o banco roda em UTC: das 21h à meia-noite de São Paulo, o sinal que
--     vence hoje sumiria antes da hora. Por isso a função roda com o fuso de São Paulo, e "dia" é esse mesmo dia;
--   - LGPD: sinal sobre pessoa de cockpit.pessoas_bloqueadas() (opt-out, exclusão marcada, bloqueio no histórico ou
--     "não quero") não aparece nem conta. O sinal sai inteiro, porque o link da prova costuma ser o perfil da pessoa.
--     A empresa segue na lista. Pessoa apagada pela LGPD leva os sinais dela junto (cascata da lgpd_1);
--   - cargo: o que o sinal registrou (detalhes.cargo_novo); sem ele, o da pessoa. Se ela mudar de empresa, o cargo de
--     hoje não descreve o sinal.
--
-- O que sai, e nada além (o ensaio confere as chaves e põe uma frase-sentinela em toda outra coluna de texto lida):
--   versao, dia;
--   contagens.por_grupo: grupo, empresas, com_sinal, sem_sinal;
--   contagens.por_sinal: codigo, sinais, empresas;
--   empresas: nome, setor, porte, grupo, sinais; em cada sinal, codigo, subtipo, data, valido_ate, evidencia (o link) e
--   pessoa (nome, cargo, linkedin; nula quando o sinal é só da empresa). Campo vazio sai null.
-- Ordem: a empresa com o sinal mais recente primeiro; depois as sem sinal; em cada parte, pelo nome. Os sinais de uma
-- empresa vão do mais novo para o mais antigo.

do $$
begin
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null then
    raise exception 'saas_sinais_1: aplique antes a cockpit_4_fila_ajustes';
  end if;
  -- a pessoas_bloqueadas() é security invoker, sem execute para papel de fora: só o dono dela a chama
  if (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure)
     is distinct from current_user then
    raise exception 'saas_sinais_1: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;
  end if;
  -- as tabelas lidas têm RLS forçada: sem bypassrls a função devolveria zero empresas, sem erro
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_sinais_1: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
end;
$$;

create function cockpit.ler_sinais()
returns table (sinais jsonb)
language plpgsql
stable
security definer
set search_path = ''
set timezone = 'America/Sao_Paulo'  -- o current_date daqui e o da v_sinais_ativos são o dia de São Paulo
as $f$
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  with monitoradas as (
    select po.empresa_id id, po.nome, po.setor, po.porte_faixa, 'prospeccao' grupo
    from banco_central.v_pool_icp po
    where po.situacao_hubspot is distinct from 'ex_cliente'
    union all
    select e.id, e.nome, e.setor, e.porte_faixa, 'negociacao'
    from banco_central.empresas e
    where e.situacao_hubspot = 'negociacao_aberta'),
  validos as (
    select s.id, s.empresa_id, s.codigo_sinal codigo, s.data, jsonb_build_object(
             'codigo', s.codigo_sinal, 'subtipo', s.subtipo, 'data', s.data, 'valido_ate', s.valido_ate,
             'evidencia', nullif(btrim(s.evidencia_url), ''),
             'pessoa', case when s.pessoa_id is not null then jsonb_build_object(
               'nome', nullif(btrim(p.nome), ''),
               'cargo', coalesce(nullif(btrim(s.detalhes ->> 'cargo_novo'), ''), nullif(btrim(p.cargo), '')),
               'linkedin', nullif(btrim(p.linkedin_url), '')) end) j
    from banco_central.v_sinais_ativos s
    join monitoradas m on m.id = s.empresa_id
    left join banco_central.pessoas p on p.id = s.pessoa_id
    -- LGPD e "não quero": o filtro único (MOT-499). Com not exists, e não not in: a função devolve id nulo
    where not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = s.pessoa_id)),
  por_empresa as (
    select v.empresa_id, max(v.data) ultima, jsonb_agg(v.j order by v.data desc, v.id desc) j
    from validos v group by 1)
  select jsonb_build_object(
    'versao', 'sinais_1',
    'dia', current_date,
    'contagens', jsonb_build_object(
      'por_grupo', coalesce((
        select jsonb_agg(jsonb_build_object('grupo', x.grupo, 'empresas', x.n, 'com_sinal', x.com, 'sem_sinal', x.n - x.com)
                         order by x.grupo)
        from (select m.grupo, count(*) n, count(pe.empresa_id) com
              from monitoradas m left join por_empresa pe on pe.empresa_id = m.id group by 1) x), '[]'::jsonb),
      'por_sinal', coalesce((
        select jsonb_agg(jsonb_build_object('codigo', x.codigo, 'sinais', x.n, 'empresas', x.empresas) order by x.codigo)
        from (select v.codigo, count(*) n, count(distinct v.empresa_id) empresas from validos v group by 1) x), '[]'::jsonb)),
    'empresas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'nome', nullif(btrim(m.nome), ''), 'setor', nullif(btrim(m.setor), ''),
               'porte', nullif(btrim(m.porte_faixa), ''), 'grupo', m.grupo, 'sinais', coalesce(pe.j, '[]'::jsonb))
             order by pe.ultima desc nulls last, lower(btrim(m.nome)), m.id)
      from monitoradas m left join por_empresa pe on pe.empresa_id = m.id), '[]'::jsonb));
end;
$f$;

comment on function cockpit.ler_sinais() is
  'Módulo Sinais do SaaS, em JSON: as empresas monitoradas (prospecção sem ex-cliente, e negociação aberta), cada uma com os sinais válidos hoje em São Paulo (código, subtipo, data, validade, link da prova e, se houver, nome, cargo e link da pessoa), e as contagens por grupo e por sinal. Sinal sobre pessoa de cockpit.pessoas_bloqueadas() nunca aparece nem conta. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-556).';

-- Função nova nasce com execute para public: revoke de todos, e execute só para authenticated (padrão da cockpit_1).
revoke all on function cockpit.ler_sinais() from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_sinais() to authenticated;
