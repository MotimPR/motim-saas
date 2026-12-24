-- SaaS da MOTIM, Links de PR, parte 7: o site de cada veículo e o site de cada medição (MOT-541).
-- Nome no Supabase: saas_clipping_7_site_do_veiculo. Vem depois da saas_clipping_6 (MOT-514): a trava abaixo confere.
-- NÃO depende da saas_clipping_4 (MOT-511) nem da saas_clipping_5 (MOT-512).
--
-- Por quê: a fonte da audiência é o Semrush, que mede por site, e o cadastro só tinha o nome do veículo. Dois veículos do
-- mesmo site somariam a mesma audiência duas vezes. Decisões do Felipe em 23/12/2026 (DECIDIDO no MOT-541):
--   "Cada site conta uma vez"; site que é parte de outro: "Só o portal" (as duas são regra do cálculo, em
--   app/src/links/mes.ts); mês em curso: "Só mês fechado"; zero medido: "Guardar, mostrar sem dado".
--
-- O que muda:
--   - clipping.veiculos ganha site, site_preenchimento (automatico ou confirmado), site_em e site_por. Confirmado sem
--     site quer dizer "uma pessoa conferiu: não tem site próprio" (um perfil de rede social, por exemplo);
--   - clipping.site_limpo(texto)                  o endereço colado vira o site: host sem www, com no máximo uma seção;
--   - clipping.site_proibido(site)                rede social, encurtador, Drive e afins: nunca são o site de um veículo;
--   - clipping.corrigir_site_do_veiculo(v, site)  o membro corrige ou confirma o site, e fica gravado quem foi;
--   - clipping.sites_sugeridos()                  para cada veículo sem site, a sugestão tirada dos links das matérias;
--   - clipping.preencher_sites()                  grava só as sugestões sem dúvida; nunca troca site já preenchido;
--   - clipping.veiculo_audiencia ganha site (o que foi medido) e base (a de país do Semrush, br por exemplo), obrigatórios
--     quando a fonte é o Semrush; aceita zero; recusa o mês que ainda não terminou no horário de São Paulo;
--   - clipping.listar_audiencias devolve também site e base, e as medições do site atual do veículo, mesmo gravadas por outro veículo
--     do mesmo site: basta medir cada site uma vez, e corrigir o site tira da conta o que foi medido no errado. Por isso o site e a base entram na chave única.
--
-- Esta migração NÃO preenche site nenhum: "select clipping.preencher_sites()" é uma escrita à parte, com autorização
-- própria. A tabela de medições tem de estar vazia (a primeira medição só vem depois desta).
--
-- Quem lê e quem escreve:
--   - anon: nada;
--   - authenticated: execute em corrigir_site_do_veiculo (42501 para quem não é membro) e em listar_audiencias;
--   - service_role (as cargas): execute em sites_sugeridos, preencher_sites e site_proibido (o check a usa), e insert também
--     em site e base da medição. Ela já tinha update em clipping.veiculos (saas_clipping_1).
-- A carga da medição grava uma linha por site (e não por veículo), em ordem de site, para duas cargas ao mesmo tempo não se travarem.
-- Os esquemas banco_central, saas e geo não são tocados.
--
-- Aplicar só numa transação (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1).

do $conferir$
begin
  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then
    raise exception 'MOT-541: quem aplica (%) não tem BYPASSRLS; as funções não leriam os veículos', current_user;
  end if;
  if to_regclass('clipping.veiculo_audiencia') is null then
    raise exception 'MOT-541: clipping.veiculo_audiencia não existe; aplique antes a saas_clipping_6';
  end if;
  if exists (select 1 from clipping.veiculo_audiencia) then
    raise exception 'MOT-541: já há medição gravada, sem site nem base; esta migração espera a tabela vazia';
  end if;
end;
$conferir$;

-- ---------------------------------------------------------------------------------------------------------------------
-- O que é um site

create function clipping.site_proibido(p_site text) returns boolean
language sql
immutable
set search_path = ''
as $$
  -- o domínio e tudo o que está embaixo dele
  select split_part(p_site, '/', 1) ~ ('(^|\.)('
    -- redes sociais, vídeo e áudio
    'facebook\.com|fb\.com|fb\.me|instagram\.com|linkedin\.com|lnkd\.in|x\.com|twitter\.com|t\.co|threads\.com|threads\.net|'
    'youtube\.com|youtu\.be|tiktok\.com|pinterest\.com|whatsapp\.com|wa\.me|telegram\.me|t\.me|spotify\.com|podcasts\.apple\.com|'
    'reddit\.com|bsky\.app|kwai\.com|snapchat\.com|messenger\.com|vimeo\.com|soundcloud\.com|deezer\.com|twitch\.tv|discord\.com|'
    -- encurtadores
    'bit\.ly|goo\.gl|tinyurl\.com|ow\.ly|is\.gd|cutt\.ly|rebrand\.ly|encurtador\.com\.br|g\.co|trib\.al|dlvr\.it|buff\.ly|abre\.ai|shorturl\.at|linktr\.ee|'
    -- arquivo, e-mail e envio de newsletter
    'google\.com|google\.com\.br|sharepoint\.com|1drv\.ms|onedrive\.live\.com|dropbox\.com|wetransfer\.com|we\.tl|rdstation\.email|mailchi\.mp|'
    'outlook\.com|mail\.yahoo\.com|web\.archive\.org'
    ')$')
  -- só o domínio puro: o endereço de cada um embaixo dele (nome.blogspot.com, exemplo.com.br) é um site
    or split_part(p_site, '/', 1) ~ ('^('
    'substack\.com|beehiiv\.com|blogspot\.com|blogspot\.com\.br|wordpress\.com|'
    '(com|net|org|gov|jus|leg|edu|art|blog|jor|tv|inf|emp|cnt|ind|srv|eco)\.br'
    ')$')
  -- nestas, o endereço de cada um é uma seção (medium.com/nome)
    or p_site ~ '^(medium|issuu|yumpu)\.com$';
$$;

comment on function clipping.site_proibido(text) is
  'Verdadeiro para endereço que nunca é o site de um veículo: rede social, encurtador, Drive e outros de arquivo, e-mail, a plataforma de blog sem o nome do blog (medium.com) e o sufixo sozinho (com.br).';
revoke all on function clipping.site_proibido(text) from public, anon, authenticated, service_role;
grant execute on function clipping.site_proibido(text) to service_role;

create function clipping.site_limpo(p_texto text) returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text;
begin
  if length(p_texto) > 2000 then
    raise exception 'endereço longo demais' using errcode = '22023';
  end if;
  v := lower(clipping.url_limpa(p_texto));
  -- só o campo vazio confirma "sem site próprio"; o que fica vazio depois de limpar ("?", "https://") cai no erro abaixo
  if v = '' then
    return null;
  end if;
  v := regexp_replace(v, '^https?://', '');
  v := regexp_replace(v, '[?#].*$', '');
  v := regexp_replace(v, '^([^/:]*):[0-9]*(?=/|$)', '\1');
  v := regexp_replace(v, '^(www[0-9]*\.)+', '');
  v := rtrim(v, '/');
  if v !~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$' or length(v) > 200 then
    raise exception 'não é o endereço de um site; use só o site, ou o site e uma seção, sem o resto do link'
      using errcode = '22023';
  end if;
  if clipping.site_proibido(v) then
    raise exception 'rede social, encurtador, Drive, e-mail e plataforma sem o nome do veículo não valem como site' using errcode = '22023';
  end if;
  return v;
end;
$$;

comment on function clipping.site_limpo(text) is
  'O site a partir do endereço colado: sem http, www, porta, consulta e barra no fim; o host e no máximo uma seção (exemplo.com.br ou exemplo.com.br/secao). Só o campo vazio vira nulo. Erro 22023 para o que não é site ou é proibido.';
revoke all on function clipping.site_limpo(text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- O site no cadastro

alter table clipping.veiculos
  add column site text,
  add column site_preenchimento text,
  add column site_em timestamptz,
  add column site_por uuid,
  add constraint veiculos_site check (
    length(site) <= 200 and site !~ '^www[0-9]*\.' and not clipping.site_proibido(site)
    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),
  -- "is true" em tudo: um check que dá nulo passaria
  add constraint veiculos_site_preenchimento check ((
    (site_preenchimento is null and site is null and site_em is null and site_por is null)
    or (site_preenchimento = 'automatico' and site is not null and site_em is not null and site_por is null)
    or (site_preenchimento = 'confirmado' and site_em is not null)) is true);

comment on column clipping.veiculos.site is
  'O site do veículo, como o Semrush o mede: o host sem www, com no máximo uma seção. Dois veículos podem ter o mesmo site; no total do mês ele conta uma vez.';
comment on column clipping.veiculos.site_preenchimento is
  'automatico (tirado dos links das matérias) ou confirmado (por uma pessoa). Confirmado com site nulo: não tem site próprio. Nulo: ninguém preencheu.';
comment on column clipping.veiculos.site_em is 'Quando o site foi preenchido ou confirmado.';
comment on column clipping.veiculos.site_por is
  'O id (auth.users) de quem confirmou pelo app; nulo no automático e na confirmação que veio por carga. Sem chave estrangeira.';

create index veiculos_site on clipping.veiculos (site);

create function clipping.corrigir_site_do_veiculo(p_veiculo text, p_site text) returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_site text;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'só membro corrige o site do veículo' using errcode = '42501';
  end if;
  v_site := clipping.site_limpo(p_site);
  update clipping.veiculos
     set site = v_site, site_preenchimento = 'confirmado', site_em = now(), site_por = (select auth.uid())
   where lower(nome) = lower(btrim(p_veiculo));
  if not found then
    raise exception 'veículo inexistente' using errcode = 'P0002';
  end if;
  return v_site;
end;
$$;

comment on function clipping.corrigir_site_do_veiculo(text, text) is
  'O membro corrige ou confirma o site de um veículo, achado pelo nome sem diferenciar maiúscula. Site vazio ou nulo confirma que o veículo não tem site próprio. As medições do site antigo saem da conta deste veículo, também nos meses passados; continuam gravadas, e voltam se o site voltar. Devolve o site gravado. 42501 para quem não é membro, P0002 para veículo inexistente, 22023 para endereço que não vale.';
revoke all on function clipping.corrigir_site_do_veiculo(text, text) from public, anon, service_role;
grant execute on function clipping.corrigir_site_do_veiculo(text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- A sugestão a partir dos links, e o preenchimento dos casos sem dúvida

create function clipping.sites_sugeridos()
returns table (veiculo_id bigint, veiculo text, sugestao text, motivo text, sites text[], outros_veiculos text[])
language sql
stable
security invoker
set search_path = ''
as $$
  with links as (
    select m.veiculo_id, regexp_replace(substring(m.url_canonica from '^https://([^/?#]+)'), '^www[0-9]*\.', '') as host
      from clipping.materias m
     where m.excluida_em is null
  ), contados as (
    select l.veiculo_id, l.host, count(*) as n,
           l.host ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$' and length(l.host) <= 200
             and not clipping.site_proibido(l.host) as vale
      from links l
     group by l.veiculo_id, l.host
  ), por_veiculo as (
    select c.veiculo_id,
           (array_agg(c.host order by c.n desc, c.host collate "C") filter (where c.vale))[1] as principal,
           count(*) filter (where c.vale) as quantos,
           array_agg(c.host order by c.n desc, c.host collate "C") as hosts
      from contados c
     group by c.veiculo_id
  ), donos as (
    select c.veiculo_id, c.host from contados c where c.vale
    union
    select x.id, split_part(x.site, '/', 1) from clipping.veiculos x where x.site is not null
  ), outros as (
    -- os outros veículos com link em algum dos sites que valem deste, ou já cadastrados num deles
    select c.veiculo_id, array_agg(distinct x.nome collate "C") as nomes
      from contados c
      join donos d on d.host = c.host and d.veiculo_id <> c.veiculo_id
      join clipping.veiculos x on x.id = d.veiculo_id
     where c.vale
     group by c.veiculo_id
  )
  select v.id, v.nome, p.principal,
         case
           when p.veiculo_id is null then 'sem_materia'
           when p.quantos = 0 then 'sem_site_proprio'
           when p.quantos > 1 and o.nomes is not null then 'varios_sites_e_compartilhado'
           when p.quantos > 1 then 'varios_sites'
           when o.nomes is not null then 'site_compartilhado'
           else 'sem_duvida'
         end,
         coalesce(p.hosts, '{}'), coalesce(o.nomes, '{}')
    from clipping.veiculos v
    left join por_veiculo p on p.veiculo_id = v.id
    left join outros o on o.veiculo_id = v.id
   where v.site_preenchimento is null
   order by v.id;
$$;

comment on function clipping.sites_sugeridos() is
  'Cada veículo sem site preenchido, com o site sugerido pelos links das matérias não excluídas (o de mais matérias) e o motivo: sem_duvida (um site só, que nenhum outro veículo usa), varios_sites, site_compartilhado, varios_sites_e_compartilhado, sem_site_proprio (só rede social, encurtador e afins) ou sem_materia. É a fonte da lista que o time de PR confere.';
revoke all on function clipping.sites_sugeridos() from public, anon, authenticated, service_role;
grant execute on function clipping.sites_sugeridos() to service_role;

create function clipping.preencher_sites() returns integer
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  n integer;
begin
  -- a trava em ordem fixa: dois preenchimentos ao mesmo tempo esperam um pelo outro, em vez de se travarem. "no key"
  -- para não disputar com quem grava matéria: a chave estrangeira trava o veículo (key share), em outra ordem
  perform 1 from clipping.veiculos v where v.site_preenchimento is null order by v.id for no key update;
  update clipping.veiculos v
     set site = s.sugestao, site_preenchimento = 'automatico', site_em = now()
    from clipping.sites_sugeridos() s
   where v.id = s.veiculo_id and s.motivo = 'sem_duvida' and v.site_preenchimento is null;
  get diagnostics n = row_count;
  return n;
end;
$$;

comment on function clipping.preencher_sites() is
  'Grava como automatico o site dos veículos sem dúvida em clipping.sites_sugeridos e devolve quantos. Nunca troca site já preenchido ou confirmado; rodar de novo só pega veículo novo.';
revoke all on function clipping.preencher_sites() from public, anon, authenticated, service_role;
grant execute on function clipping.preencher_sites() to service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- O site e a base de cada medição

alter table clipping.veiculo_audiencia
  add column site text,
  add column base text,
  drop constraint veiculo_audiencia_uma_por_mes,
  drop constraint veiculo_audiencia_valor,
  drop constraint veiculo_audiencia_nao_futura,
  add constraint veiculo_audiencia_uma_por_mes unique nulls not distinct (veiculo_id, metrica, fonte, mes_referencia, site, base),
  add constraint veiculo_audiencia_valor check (valor >= 0),
  add constraint veiculo_audiencia_mes_fechado check (
    mes_referencia < date_trunc('month', criado_em at time zone 'America/Sao_Paulo')::date),
  add constraint veiculo_audiencia_site check (
    length(site) <= 200 and site !~ '^www[0-9]*\.' and not clipping.site_proibido(site)
    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),
  add constraint veiculo_audiencia_base check (base ~ '^(mobile-)?[a-z]{2}(-ext)?$'),
  add constraint veiculo_audiencia_semrush check (fonte <> 'semrush' or (site is not null and base is not null));

-- A medição com site é do site: uma só por mês, em qualquer veículo dele. Sem isto, gravar em outro veículo trocaria o número
-- de um mês já medido.
create unique index veiculo_audiencia_uma_por_site on clipping.veiculo_audiencia (site, metrica, fonte, mes_referencia, base)
  nulls not distinct where site is not null;

grant insert (site, base) on clipping.veiculo_audiencia to service_role;

comment on table clipping.veiculo_audiencia is
  'O histórico de audiência do veículo inteiro (não da matéria): uma medição por site (ou por veículo, sem site), métrica, fonte, mês e base. Só medição com fonte e de mês fechado; valor de preenchimento de planilha não entra. Métricas diferentes nunca se somam. Nunca vira valor em reais (D7, 18/12/2026).';
comment on column clipping.veiculo_audiencia.valor is
  'Zero é medição: a fonte respondeu e não estima audiência; a tela mostra "sem dado". Sem medição, não há linha.';
comment on column clipping.veiculo_audiencia.site is
  'O site que foi medido, no formato de clipping.veiculos.site. Conta para todo veículo que tem esse site hoje. Obrigatório no Semrush. Circulação é do título, não do site: entra sem site.';
comment on column clipping.veiculo_audiencia.base is
  'A base de país do Semrush (br, us, mobile-br...). Números de bases diferentes não se comparam. Obrigatória no Semrush.';

drop function clipping.listar_audiencias(text);

create function clipping.listar_audiencias(p_marca text)
returns table (veiculo text, metrica text, mes_referencia date, valor bigint, fonte text, site text, base text)
language sql
stable
security definer
set search_path = ''
as $$
  with do_cliente as (
    select v.id, v.nome, v.site
      from clipping.veiculos v
     where (select saas.e_membro())
       and exists (
         select 1 from clipping.materias m
          where m.veiculo_id = v.id
            and m.marca = p_marca
            and m.excluida_em is null
       )
  ), medidas as (
    -- medição sem site é só do veículo; com site, é de todo veículo que tem esse site hoje
    select c.id as para, c.nome, a.* from do_cliente c join clipping.veiculo_audiencia a on a.site is null and a.veiculo_id = c.id
    union all
    select c.id, c.nome, a.* from do_cliente c join clipping.veiculo_audiencia a on a.site = c.site
  )
  select d.nome, d.metrica, d.mes_referencia, d.valor, d.fonte, d.site, d.base
    from medidas d
   order by d.mes_referencia desc, d.id desc, d.para;
$$;

comment on function clipping.listar_audiencias(text) is
  'As medições de audiência dos veículos que têm matéria não excluída do cliente, da mais nova para a mais antiga, em ordem estável (o app lê em páginas). A medição é do site: vale para todo veículo que tem esse site hoje, mesmo gravada por outro, e a de um site que não é mais o do veículo fica de fora. veiculo é o mesmo nome de listar_materias. Zero linhas para quem não é membro (saas.e_membro). Qual medição vale no mês, e como dois veículos do mesmo site contam, é regra do app.';

revoke all on function clipping.listar_audiencias(text) from public, anon, service_role;
grant execute on function clipping.listar_audiencias(text) to authenticated;
