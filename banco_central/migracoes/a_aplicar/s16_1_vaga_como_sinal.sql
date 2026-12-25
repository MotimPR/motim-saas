-- Migração do S16, parte 1: grava vaga aberta de marketing, comunicação ou PR como sinal (MOT-575, épico MOT-408).
-- Nome no Supabase: s16_1_vaga_como_sinal. Vem depois do motor de sinais e da captura do S10.
--
-- Decisões do Felipe em 24/12/2026 (nota "Motor de sinais - captação do S16", regra s16-v1): começar pela Sólides; nada da
-- Gupy sem autorização dela; só vaga no Brasil, publicada há até 90 dias.
--
-- O que cria:
--   s16_ligacoes        a conta e o endereço dela em cada fonte de vagas, com quem confirmou e quando;
--   s16_leituras        a última leitura de cada conta em cada fonte: tem vaga, não tem vaga, não consegui ler;
--   s16_compara         só leitura: aponta a conta de cada empresa da captura. É o único lugar da regra de nomes;
--   s16_decide_ligacao  a decisão da pessoa sobre uma ligação;
--   s16_carga           recebe o JSON da captura e grava em sinais e sinal_evidencias;
--   s16_captura         papel sem login, que só executa s16_coletor.carga, como o s10_captura. A senha vem na etapa 4.
--
-- O JSON da captura (formato s16-1). A captura não conhece as contas: entrega a empresa como a fonte a mostra.
--   {"formato": "s16-1", "regra": "s16-v1", "lido_em": "AAAA-MM-DD",
--    "leituras": [{"fonte": "portal_solides", "situacao": "lida"}],
--    "vagas": [{"fonte": "portal_solides", "identificador": "empresa-inventada", "empresa": "Empresa Inventada",
--               "numero": "123", "titulo": "Analista de Marketing", "cidade": "Curitiba", "uf": "PR", "pais": "BR",
--               "publicada_em": "AAAA-MM-DD", "link": "https://empresa-inventada.vagas.solides.com.br/vaga/123",
--               "grupo": "marketing", "nivel": 4}]}
--   leituras: lida (a lista inteira foi lida), recusou ou falhou. Sem identificador, vale para a fonte inteira; com ele, só
--     para a lista daquela empresa.
--   identificador: o endereço da empresa na fonte (na Sólides, o começo do link; no site da empresa, o domínio).
--   numero, cidade, uf e publicada_em podem faltar. grupo: marketing, comunicacao ou conteudo. nivel: 0 (estágio) a 9.
--   Campo a mais é ignorado, e nenhum campo é de recrutador.
--
-- Regras:
--   - ligação: nome parecido só cria uma ligação "a confirmar". Vaga só vira sinal em conta com ligação confirmada por uma
--     pessoa. Empresa sem conta parecida não é guardada;
--   - repetição: chave S16|empresa|fonte|endereço|número (sem número, o link). O endereço entra porque nada garante que o
--     número seja único na fonte inteira. O mesmo título na mesma cidade e UF, com até 90 dias entre as publicações, é o
--     mesmo sinal: a segunda vaga entra como evidência;
--   - prazo: publicada há até 90 dias; sem data, conta do dia em que foi vista pela primeira vez;
--   - validade: última vez vista mais 17 dias, sem passar dos 90 dias da publicação. Com uma rodada por semana, o sinal
--     aguenta uma rodada perdida;
--   - fim: só encerra quando a lista foi lida e a vaga não estava nela. Fonte que recusou ou falhou não encerra nada, e
--     vaga recusada pela validação não encerra nada no endereço dela: ela está na lista, só não deu para entender.
--     Vaga que volta reabre o mesmo sinal. Sinal descartado ou excluído por uma pessoa não volta, e vaga com a prova
--     excluída por uma pessoa não segura o sinal nem o reabre: sem outra vaga no ar, ele encerra;
--   - um lote por rodada, com todas as fontes: dois lotes no mesmo dia, um por fonte, fariam o link da tela ir e voltar;
--   - pontos: 15 na vaga de nível mais alto da conta e 0 nas outras;
--   - prova: o link tem de ser da própria empresa na fonte. Perfil de pessoa não entra: o sinal de vaga não tem pessoa
--     ligada, e por isso a cockpit.ler_sinais() não teria como esconder o link de quem está bloqueado. A tela mostra o
--     link de uma vaga vista na última leitura: se a do sinal saiu, entra o da mais nova que está no ar;
--   - título ou cidade com e-mail, telefone ou link não entra.

-- As chaves para empresas e cargas travam essas tabelas por um instante. Com alguém gravando, desiste em meio segundo, antes
-- de fazer fila ou de travar a carga diária (o banco só procura trava cruzada depois de 1 segundo). Desistiu: aplicar de novo.
set local lock_timeout = '500ms';

-- 1. O endereço da empresa na fonte e o link da vaga --------------------------------------------------------------------

create function banco_central.s16_identificador_valido(p_fonte text, p_identificador text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(case p_fonte
    when 'portal_solides' then p_identificador ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
    -- rede social, encurtador e site de vagas não são o site da empresa: por ali entraria perfil de pessoa, ou a Gupy
    when 'portal_site_empresa' then p_identificador ~ '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$'
      and p_identificador !~ '(^|\.)((linkedin|instagram|facebook|fb|twitter|x|threads|tiktok|youtube|github|medium|gupy|indeed|infojobs|glassdoor|catho)\.(com|net|io|com\.br)|lnkd\.in|youtu\.be|bit\.ly|linktr\.ee)$'
  end, false);
$$;

create function banco_central.s16_link_valido(p_fonte text, p_identificador text, p_numero text, p_link text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(case when not banco_central.s16_identificador_valido(p_fonte, p_identificador) then false
    when p_fonte = 'portal_solides' then p_numero ~ '^[A-Za-z0-9]{1,40}$'
      and p_link = 'https://' || p_identificador || '.vagas.solides.com.br/vaga/' || p_numero
    else (p_numero is null or p_numero ~ '^[A-Za-z0-9_-]{1,64}$')
      and char_length(p_link) <= 400
      and p_link ~ ('^https://([a-z0-9-]+\.)*' || replace(p_identificador, '.', '\.') || '/[^?#@[:space:]]+$')
      -- outro endereço dentro do caminho, como em /ir/https://www.linkedin.com/in/...
      and substr(p_link, 9) !~* '//|:|%3a|%2f%2f|linkedin(\.|%2e)|lnkd(\.|%2e)'
  end, false);
$$;
comment on function banco_central.s16_link_valido(text, text, text, text) is 'S16: o link é a página pública de uma vaga da própria empresa na fonte? Recusa perfil de pessoa, outro endereço e link com parâmetro.';

-- 2. As tabelas ---------------------------------------------------------------------------------------------------------

create table banco_central.s16_ligacoes (
  id bigint generated always as identity primary key,
  empresa_id bigint not null references banco_central.empresas(id) on delete cascade,
  fonte text not null,
  identificador text not null,
  nome_na_fonte text not null check (btrim(nome_na_fonte) <> ''),
  motivo text,
  situacao text not null default 'a_confirmar' check (situacao in ('a_confirmar', 'confirmada', 'recusada')),
  decidida_por text,
  decidida_em timestamptz,
  observacao text,
  criado_em timestamptz not null default now(),
  criado_por text not null default coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
  atualizado_em timestamptz not null default now(),
  atualizado_por text,
  excluido_em timestamptz,
  excluido_por text,
  motivo_exclusao text,
  carga_id bigint references banco_central.cargas(id),
  constraint s16_ligacoes_identificador_check check (banco_central.s16_identificador_valido(fonte, identificador)),
  -- decisão sempre com quem e quando; a confirmar, sem nenhum dos dois
  constraint s16_ligacoes_decisao_check check (
    case when situacao = 'a_confirmar' then decidida_por is null and decidida_em is null
         else coalesce(btrim(decidida_por), '') <> '' and decidida_em is not null end)
);
-- Um endereço é de uma conta só. Não há chave única com empresa_id, nem aqui nem na tabela de baixo: a juntar_empresas troca
-- o empresa_id direto e pararia quando as duas empresas tivessem a mesma linha.
create unique index s16_ligacoes_confirmada_key on banco_central.s16_ligacoes (fonte, identificador)
  where situacao = 'confirmada' and excluido_em is null;
create index s16_ligacoes_empresa_idx on banco_central.s16_ligacoes (empresa_id);
comment on table banco_central.s16_ligacoes is 'S16: a conta e o endereço dela em cada fonte de vagas. Nasce "a confirmar" quando o nome parece; só a confirmada, com quem e quando, deixa a vaga virar sinal. Confirmada uma vez, vale para as próximas leituras.';
comment on column banco_central.s16_ligacoes.motivo is 'Por que o par foi apontado: endereco (igual ou com o mesmo começo), nome (igual) ou palavras (as da conta estão no nome da fonte).';

create table banco_central.s16_leituras (
  id bigint generated always as identity primary key,
  empresa_id bigint not null references banco_central.empresas(id) on delete cascade,
  fonte text not null check (fonte in ('portal_solides', 'portal_site_empresa')),
  -- os nomes da tabela 6.2 da nota
  situacao text not null check (situacao in ('lista_com_vagas', 'lista_zero_vaga', 'sem_lista', 'so_navegador',
    'fonte_proibe_robo', 'pagina_nao_achada', 'site_so_navegador', 'site_recusou', 'site_falhou', 'sem_site_conhecido',
    'conta_e_site_de_vagas')),
  resultado text not null generated always as (case situacao when 'lista_com_vagas' then 'tem_vaga'
    when 'lista_zero_vaga' then 'nao_tem_vaga' else 'nao_consegui_ler' end) stored,
  vagas integer,
  lida_em date not null,
  ultima_lista_em date,
  criado_em timestamptz not null default now(),
  criado_por text not null default coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
  atualizado_em timestamptz not null default now(),
  atualizado_por text,
  excluido_em timestamptz,
  excluido_por text,
  motivo_exclusao text,
  carga_id bigint references banco_central.cargas(id),
  constraint s16_leituras_vagas_check check (case situacao when 'lista_com_vagas' then coalesce(vagas, 0) > 0
    when 'lista_zero_vaga' then coalesce(vagas, -1) = 0 else vagas is null end)
);
create index s16_leituras_empresa_idx on banco_central.s16_leituras (empresa_id, fonte);
comment on table banco_central.s16_leituras is 'S16: a última leitura de cada conta em cada fonte de vagas. resultado separa "não tem vaga" (a lista foi lida e não tinha vaga da área) de "não consegui ler". Conta sem ligação confirmada fica como pagina_nao_achada.';
comment on column banco_central.s16_leituras.vagas is 'Vagas da área, no Brasil e no prazo, vistas na última leitura. Se parte da lista não foi lida, pode haver mais.';
comment on column banco_central.s16_leituras.ultima_lista_em is 'A última vez em que a lista abriu, mesmo que a leitura mais nova tenha falhado.';

-- 3. A comparação do nome da empresa com as contas ----------------------------------------------------------------------

-- As palavras do nome, na ordem, sem acento e sem as que não distinguem uma empresa da outra.
create function banco_central.s16_palavras(p_nome text) returns text[]
language sql immutable parallel safe set search_path = '' as $$
  select coalesce(array_agg(x.w order by x.o), '{}')
  from regexp_split_to_table(lower(regexp_replace(normalize(regexp_replace(coalesce(p_nome, ''), '\([^)]*\)', ' ', 'g'), NFKD),
         '[\u0300-\u036F]', '', 'g')), '[^a-z0-9]+') with ordinality x(w, o)
  where x.w <> '' and x.w <> all (string_to_array('grupo brasil do da de e dos das ltda sa s a me epp eireli cia companhia '
    'comercio industria servicos solucoes tecnologia consultoria the company group advogados engenharia saude digital brazil '
    'latin america corporation holding participacoes educacao education instituto associacao banco loja lojas rede sistemas '
    'software', ' '));
$$;

create function banco_central.s16_compara(p_vagas jsonb)
returns table (fonte text, identificador text, nome_na_fonte text, situacao text, empresa_id bigint, motivo text)
language sql stable set search_path = '' as $$
  with nomes as (
    select distinct v ->> 'fonte' fonte, v ->> 'identificador' identificador, btrim(v ->> 'empresa') nome
    from jsonb_array_elements(p_vagas) v
    where banco_central.s16_identificador_valido(v ->> 'fonte', v ->> 'identificador')
      and btrim(v ->> 'empresa') <> '' and char_length(v ->> 'empresa') <= 200),
  na_fonte as materialized (
    -- o nome da conta pode ser justamente o que a fonte pôs entre parênteses: aqui essas palavras também contam
    select n.*, banco_central.s16_palavras(translate(n.nome, '()', '  ')) palavras,
           array_to_string(banco_central.s16_palavras(n.nome), '') junto,
           regexp_replace(split_part(n.identificador, '.', 1), '[^a-z0-9]', '', 'g') endereco
    from nomes n),
  contas as materialized (
    select po.empresa_id, x.p palavras, array_to_string(x.p, '') junto,
           regexp_replace(lower(split_part(coalesce(po.dominio, ''), '.', 1)), '[^a-z0-9]', '', 'g') dominio
    from banco_central.v_pool_icp po cross join lateral (select banco_central.s16_palavras(po.nome) p) x),
  pares as (
    select f.fonte, f.identificador, f.nome, c.empresa_id, case
        when length(c.dominio) >= 5 and f.endereco = c.dominio then 'endereco'
        when length(c.junto) >= 4 and f.endereco = c.junto then 'endereco'
        when length(c.junto) >= 6 and starts_with(f.endereco, c.junto) then 'endereco'
        when length(c.junto) >= 4 and f.junto = c.junto then 'nome'
        when cardinality(c.palavras) >= 2 and f.palavras @> c.palavras then 'palavras'
        when cardinality(c.palavras) = 1 and length(c.junto) >= 5 and c.junto = any (f.palavras[1:2]) then 'palavras'
      end motivo
    from na_fonte f cross join contas c)
  select distinct on (n.fonte, n.identificador, coalesce(l.empresa_id, p.empresa_id))
         n.fonte, n.identificador, n.nome,
         case when l.id is not null then 'confirmada' when p.empresa_id is null then 'sem_correspondencia'
              when exists (select 1 from banco_central.s16_ligacoes r where r.empresa_id = p.empresa_id and r.fonte = n.fonte
                             and r.identificador = n.identificador and r.situacao = 'recusada' and r.excluido_em is null)
              then 'recusada' else 'a_confirmar' end,
         coalesce(l.empresa_id, p.empresa_id), case when l.id is null then p.motivo end
  from nomes n
  left join banco_central.s16_ligacoes l on l.fonte = n.fonte and l.identificador = n.identificador
    and l.situacao = 'confirmada' and l.excluido_em is null
  left join pares p on p.motivo is not null and p.fonte = n.fonte and p.identificador = n.identificador
  order by n.fonte, n.identificador, coalesce(l.empresa_id, p.empresa_id), p.motivo, n.nome;
$$;
comment on function banco_central.s16_compara(jsonb) is 'S16: recebe a lista de vagas da captura e devolve, por empresa da fonte, a conta confirmada, as contas parecidas (a_confirmar ou recusada) ou sem_correspondencia. Só lê. Erra para mais de propósito: quem decide é uma pessoa, na s16_decide_ligacao.';

-- 4. O fim do sinal e a decisão da pessoa -------------------------------------------------------------------------------

-- Tira os sinais de vigor a partir do dia dado. O já enviado mantém a situação e só perde a validade. O que uma pessoa pôs
-- em acompanhar guarda isso, para a vaga que volta não perder a decisão.
create function banco_central.s16_encerra(p_sinais bigint[], p_dia date) returns integer
language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare n integer;
begin
  update sinais set valido_ate = p_dia - 1, detalhes = detalhes || jsonb_build_object('encerrada_em', p_dia)
           || case when situacao = 'acompanhar' then '{"acompanhava": true}'::jsonb else '{}' end,
         situacao = case when situacao = 'enviado' then situacao else 'expirado' end
   where id = any (p_sinais) and codigo_sinal = 'S16' and excluido_em is null
     and situacao not in ('descartado', 'expirado') and valido_ate >= p_dia;
  get diagnostics n = row_count;
  return n;
end;
$$;

create function banco_central.s16_decide_ligacao(p_ligacao_id bigint, p_decisao text, p_por text, p_observacao text default null)
returns void language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare l s16_ligacoes%rowtype;
begin
  if p_decisao is null or p_decisao not in ('confirmada', 'recusada') then
    raise exception 's16_decide_ligacao: a decisão é confirmada ou recusada';
  end if;
  if coalesce(btrim(p_por), '') = '' then raise exception 's16_decide_ligacao: falta quem decidiu'; end if;
  perform set_config('app.usuario', p_por, true);
  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));  -- a carga em andamento ainda leria a decisão antiga
  select * into l from s16_ligacoes where id = p_ligacao_id and excluido_em is null for update;
  if not found then raise exception 's16_decide_ligacao: ligação % não encontrada', p_ligacao_id; end if;
  if l.situacao = p_decisao then return; end if;
  if p_decisao = 'confirmada' and exists (select 1 from s16_ligacoes o where o.fonte = l.fonte
       and o.identificador = l.identificador and o.situacao = 'confirmada' and o.excluido_em is null) then
    raise exception 's16_decide_ligacao: este endereço já está confirmado para outra conta; recuse a outra ligação antes';
  end if;
  update s16_ligacoes set situacao = p_decisao, decidida_por = btrim(p_por), decidida_em = now(), observacao = p_observacao
   where id = l.id;
  if l.situacao = 'confirmada' then  -- era engano: os sinais que vieram deste endereço saem de vigor
    perform s16_encerra(array(select s.id from sinais s where s.empresa_id = l.empresa_id and s.codigo_sinal = 'S16'
              and s.fonte = l.fonte and s.detalhes ->> 'identificador' = l.identificador),
            (now() at time zone 'America/Sao_Paulo')::date);
  end if;
end;
$$;
comment on function banco_central.s16_decide_ligacao(bigint, text, text, text) is 'S16: a pessoa confirma ou recusa a ligação entre a conta e o endereço na fonte. Recusar uma confirmada tira de vigor os sinais que vieram dela.';

-- 5. A carga ------------------------------------------------------------------------------------------------------------

-- A leitura de cada endereço confirmado (situação nula: não estava no lote).
-- p_recusadas: fonte|endereço de cada vaga recusada pela validação (sem o endereço, vale para a fonte toda; sem a fonte, para
-- todas). Com uma delas, a leitura não é inteira: não dá para dizer que uma vaga saiu da lista.
create function banco_central.s16_leitura_dos_enderecos(p_leituras jsonb, p_recusadas text[])
returns table (empresa_id bigint, fonte text, identificador text, situacao text, inteira boolean)
language sql stable set search_path = '' as $$
  select l.empresa_id, l.fonte, l.identificador, x.situacao,
         coalesce(x.situacao, 'falhou') = 'lida' and not array['|', l.fonte || '|', l.fonte || '|' || l.identificador] && p_recusadas
  from banco_central.s16_ligacoes l
  left join lateral (
    select e ->> 'situacao' situacao from jsonb_array_elements(p_leituras) e
    where e ->> 'fonte' = l.fonte and coalesce(e ->> 'identificador', l.identificador) = l.identificador
    order by e ->> 'identificador' nulls last limit 1) x on true
  where l.situacao = 'confirmada' and l.excluido_em is null;
$$;

create function banco_central.s16_carga(p jsonb) returns jsonb
language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
  c_contato constant text := '@|https?:|www\.|[a-z0-9-]\.(com|br|net|org|io|ly|me|in|ee|app|link|site)/|([0-9][ ().+-]{0,3}){8,}';
  -- "2026-2027" num título não é telefone, se não houver outro número colado
  c_anos constant text := '(?<![0-9)+-] ?)\m20[2-3][0-9] ?- ?20[2-3][0-9]\M(?![ ().+-]{0,3}[0-9])';
  c_ufs constant text[] := string_to_array('AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO', ' ');
  v_hoje constant date := (now() at time zone 'America/Sao_Paulo')::date;
  v_leituras jsonb := p -> 'leituras';
  v_vagas jsonb := p -> 'vagas';
  v_lido date;
  v_carga bigint;
  v_conta text[] := '{}';   -- o destino de cada vaga, um por vaga
  v_vistas text[] := '{}';  -- fonte|empresa de cada vaga no prazo
  v_links text[] := '{}';   -- empresa|link de cada vaga no prazo
  v_origens text[] := '{}'; -- e, na mesma ordem, o endereço e o número dela
  v_no_ar jsonb;            -- os dois juntos: empresa|link -> origem
  v_recusadas text[] := '{}';  -- fonte|endereço de cada vaga recusada pela validação
  v_motivo text;
  v_evidencias integer := 0;
  v_ligacoes integer;
  v_encerrados integer;
  v_resumo jsonb;
  v_empresa bigint;
  v_base date;
  v_ate date;
  v_chave text;
  v_trecho text;
  v_id bigint;
  n integer;
  r record;
  s record;
begin
  -- As mensagens não repetem o conteúdo do lote: elas podem parar num log público.
  if jsonb_typeof(p) is distinct from 'object' or p ->> 'formato' is distinct from 's16-1' then
    raise exception 's16_carga: formato desconhecido';
  end if;
  if coalesce(p ->> 'lido_em', '') !~ '^\d{4}-\d{2}-\d{2}$' or not pg_input_is_valid(p ->> 'lido_em', 'date') then
    raise exception 's16_carga: falta o dia da leitura';
  end if;
  v_lido := (p ->> 'lido_em')::date;
  if v_lido not between v_hoje - 10 and v_hoje then raise exception 's16_carga: leitura no futuro ou de mais de 10 dias'; end if;
  if jsonb_typeof(v_leituras) is distinct from 'array' or jsonb_typeof(v_vagas) is distinct from 'array'
     or jsonb_array_length(v_leituras) not between 1 and 5000 or jsonb_array_length(v_vagas) > 5000 then
    raise exception 's16_carga: leituras e vagas são listas, com ao menos 1 leitura e no máximo 5000 itens cada';
  end if;
  if exists (select 1 from jsonb_array_elements(v_leituras) e
             where (e ->> 'fonte' in ('portal_solides', 'portal_site_empresa')
                    and e ->> 'situacao' in ('lida', 'recusou', 'falhou')) is not true)
     or (select count(*) <> count(distinct (e ->> 'fonte', e ->> 'identificador')) from jsonb_array_elements(v_leituras) e) then
    raise exception 's16_carga: leitura repetida, ou com fonte ou situação fora da lista';
  end if;
  -- Busca inteira sem nenhuma vaga é defeito da leitura, não falta de vaga: encerraria todos os sinais da fonte.
  if exists (select 1 from jsonb_array_elements(v_leituras) e
             where e ->> 'situacao' = 'lida' and e ->> 'identificador' is null
               and not exists (select 1 from jsonb_array_elements(v_vagas) v where v ->> 'fonte' = e ->> 'fonte')) then
    raise exception 's16_carga: fonte lida por inteiro sem nenhuma vaga';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));
  perform set_config('app.usuario', 'coletor_s16', true);
  perform set_config('app.origem', 's16_captura', true);
  insert into cargas (tipo, observacao) values ('motor_sinais', 'S16, leitura de ' || v_lido) returning id into v_carga;
  perform set_config('app.carga_id', v_carga::text, true);

  -- 5a. Ligação nova espera uma pessoa. A que já existe, em qualquer situação ou excluída, fica como está.
  insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id)
  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga
    from s16_compara(v_vagas) c
   where c.situacao = 'a_confirmar' and c.nome_na_fonte !~* c_contato
     and not exists (select 1 from s16_ligacoes l where l.empresa_id = c.empresa_id and l.fonte = c.fonte
                       and l.identificador = c.identificador);
  get diagnostics v_ligacoes = row_count;

  -- 5b. As vagas, da publicada há mais tempo para a mais nova: a primeira é o sinal, a republicada é evidência.
  for r in
    select x.*, s10_nome_chave(x.titulo) titulo_chave, s10_nome_chave(x.cidade) cidade_chave
    from (select v ->> 'fonte' fonte, v ->> 'identificador' identificador, nullif(v ->> 'numero', '') numero,
                 btrim(v ->> 'titulo') titulo, nullif(btrim(v ->> 'cidade'), '') cidade, nullif(v ->> 'uf', '') uf,
                 v ->> 'pais' pais, nullif(v ->> 'publicada_em', '') publicada, v ->> 'link' link, v ->> 'grupo' grupo,
                 v ->> 'nivel' nivel, o
          from jsonb_array_elements(v_vagas) with ordinality e(v, o)) x
    order by x.publicada nulls last, x.o
  loop
    v_motivo := case
      when (r.titulo <> '' and char_length(r.titulo) <= 200 and char_length(coalesce(r.cidade, '')) <= 100
            and r.grupo in ('marketing', 'comunicacao', 'conteudo') and r.nivel ~ '^[0-9]$'
            and coalesce(r.publicada, '2000-01-01') ~ '^20\d{2}-\d{2}-\d{2}$'
            and pg_input_is_valid(coalesce(r.publicada, '2000-01-01'), 'date')) is not true then 'invalida'
      when not s16_link_valido(r.fonte, r.identificador, r.numero, r.link) then 'link_invalido'
      when regexp_replace(r.titulo, c_anos, '', 'g') ~* c_contato or coalesce(r.cidade, '') ~* (c_contato || '|[0-9]') then 'com_contato'
      when r.pais is distinct from 'BR' or r.uf <> all (c_ufs) then 'fora_do_brasil' end;
    if v_motivo is not null then
      v_conta := v_conta || v_motivo;
      -- Ela está na lista. Só o país escrito certo, e que não é o Brasil, diz que a vaga daqui acabou; o resto é formato que
      -- não deu para ler, e segura o fim dos sinais do endereço.
      if (v_motivo = 'fora_do_brasil' and r.pais ~ '^[A-Z]{2}$' and r.pais <> 'BR') is not true then
        v_recusadas := v_recusadas || (coalesce(r.fonte, '') || '|'
                       || case when s16_identificador_valido(r.fonte, r.identificador) then r.identificador else '' end);
      end if;
      continue;
    end if;
    select l.empresa_id into v_empresa from s16_ligacoes l
     where l.fonte = r.fonte and l.identificador = r.identificador and l.situacao = 'confirmada' and l.excluido_em is null;
    if not found then v_conta := v_conta || 'sem_ligacao'::text; continue; end if;
    v_chave := 'S16|' || v_empresa || '|' || r.fonte || '|' || coalesce(r.identificador || '|' || r.numero, r.link);

    -- O sinal desta vaga: pela chave ou pelo link já guardado; senão, pelo título e pela cidade.
    select g.*, e.data_lida, e.prova_excluida into s
      from sinais g
      left join lateral (select v.data_lida, v.excluido_em is not null prova_excluida from sinal_evidencias v
                          where v.sinal_id = g.id and v.fonte = r.fonte and v.url = r.link order by v.id limit 1) e on true
     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16'
       and (g.chave_dedup = v_chave or e.data_lida is not null
            or (s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave
                and (g.detalhes ->> 'uf' <> r.uf) is not true and abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90))
     order by g.excluido_em is null desc, (g.chave_dedup = v_chave or e.data_lida is not null) desc, g.id
     limit 1;
    v_id := s.id;

    v_base := coalesce(r.publicada::date, s.data_lida, v_lido);
    if v_lido - v_base not between 0 and 90 then
      v_conta := v_conta || 'fora_do_prazo'::text;
      if v_base > v_lido then v_recusadas := v_recusadas || (r.fonte || '|' || r.identificador); end if;  -- data errada, não vaga velha
      continue;
    end if;
    v_vistas := v_vistas || (r.fonte || '|' || v_empresa);
    v_links := v_links || (v_empresa || '|' || r.link);
    v_origens := v_origens || jsonb_strip_nulls(jsonb_build_object('identificador', r.identificador, 'numero', r.numero))::text;
    v_ate := least(v_lido + 17, v_base + 90);
    v_trecho := r.titulo || coalesce(' (' || nullif(concat_ws('/', r.cidade, r.uf), '') || ')', '');

    if v_id is null then
      if not exists (select 1 from v_pool_icp po where po.empresa_id = v_empresa) then
        v_conta := v_conta || 'fora_do_pool'::text; continue;
      end if;
      insert into sinais (empresa_id, tipo, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca,
                          evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup, carga_id)
      values (v_empresa, 'vaga_marketing', v_base, r.fonte, 'S16', r.grupo,
              case when r.publicada is null then 'inferido' else 'dito' end, case when r.publicada is null then 'media' else 'alta' end,
              r.link, v_trecho, jsonb_strip_nulls(jsonb_build_object('titulo', r.titulo, 'cidade', r.cidade, 'uf', r.uf,
                'publicada_em', r.publicada, 'numero', r.numero, 'identificador', r.identificador, 'grupo_termo', r.grupo,
                'nivel', r.nivel::int, 'regra', left(p ->> 'regra', 20), 'primeira_vez_vista', v_lido, 'ultima_vez_vista', v_lido)),
              0, v_ate, 'novo', v_chave, v_carga)
      on conflict (chave_dedup) where excluido_em is null do nothing
      returning id into v_id;
      -- só depois de desfazer à mão uma junção de empresas: a chave ficou num sinal da outra conta. Não derruba o lote
      if v_id is null then v_conta := v_conta || 'chave_de_outra_conta'::text; continue; end if;
      v_conta := v_conta || 'nova'::text;
    elsif s.excluido_em is not null then
      v_conta := v_conta || 'sinal_excluido'::text; continue;
    elsif s.situacao = 'descartado' then
      v_conta := v_conta || 'sinal_descartado'::text; continue;
    elsif s.prova_excluida then  -- não segura o sinal nem o reabre
      v_conta := v_conta || 'prova_excluida'::text; continue;
    elsif v_lido < (s.detalhes ->> 'encerrada_em')::date then  -- lote antigo não reabre o que uma leitura mais nova encerrou
      v_conta := v_conta || 'conhecida'::text; continue;
    else
      v_conta := v_conta || 'conhecida'::text;
      update sinais g set
             valido_ate = greatest(g.valido_ate, v_ate),
             fontes_extra = case when r.fonte = g.fonte or r.fonte = any (g.fontes_extra) then g.fontes_extra
                                 else g.fontes_extra || r.fonte end,
             situacao = case when g.situacao <> 'expirado' or v_ate < v_hoje then g.situacao
                             when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end,
             -- a marca do acompanhar só sai quando o sinal reabre: num lote já vencido, ele segue expirado
             detalhes = (g.detalhes - case when g.situacao = 'expirado' and v_ate < v_hoje then '{encerrada_em}' else '{encerrada_em,acompanhava}' end::text[])
                        || jsonb_build_object('ultima_vez_vista',
                          greatest((g.detalhes ->> 'ultima_vez_vista')::date, v_lido))
       where g.id = v_id
         and (g.valido_ate < v_ate or (g.situacao = 'expirado' and v_ate >= v_hoje) or g.detalhes ? 'encerrada_em'
              or (g.detalhes ->> 'ultima_vez_vista')::date < v_lido
              or not (r.fonte = g.fonte or r.fonte = any (g.fontes_extra)));
      if s.situacao = 'expirado' then perform sinal_situacao_recalcula(v_id); end if;  -- reaberto, volta aonde os rascunhos estão
    end if;

    insert into sinal_evidencias (sinal_id, fonte, url, trecho, data_lida, fonte_da_data, carga_id)
    select v_id, r.fonte, r.link, v_trecho, v_base, case when r.publicada is null then 'primeira_vez_vista' else 'publicacao' end, v_carga
     where not exists (select 1 from sinal_evidencias x where x.sinal_id = v_id and x.fonte = r.fonte and x.url = r.link);  -- nem a excluída volta
    get diagnostics n = row_count;
    v_evidencias := v_evidencias + n;
  end loop;

  -- A prova principal é a que a tela mostra. Se ela não foi vista nesta leitura, ou se uma pessoa a excluiu, entra a mais nova
  -- das que foram, com o endereço e o número dela: é por eles que a s16_decide_ligacao sabe de onde o sinal vem. A vaga no ar
  -- tem de ser da própria conta: o endereço recusado aqui pode ter sido confirmado em outra.
  select coalesce(jsonb_object_agg(l, o::jsonb), '{}') into v_no_ar from unnest(v_links, v_origens) u(l, o);
  -- materialized: calculado uma vez só. Sem isso, com a estatística da tabela velha, o banco refaz a conta para cada sinal
  with no_ar as materialized (
    select distinct on (x.sinal_id) x.sinal_id, x.fonte, x.url, x.trecho
      from sinal_evidencias x join sinais y on y.id = x.sinal_id
     where v_no_ar ? (y.empresa_id || '|' || x.url) and x.excluido_em is null
     order by x.sinal_id, x.url = y.evidencia_url desc, x.data_lida desc, x.id)
  update sinais g set fonte = e.fonte, evidencia_url = e.url, evidencia_trecho = e.trecho,
         fontes_extra = array_remove(g.fontes_extra || g.fonte, e.fonte), detalhes = (g.detalhes - 'numero') || (v_no_ar -> (g.empresa_id || '|' || e.url))
    from no_ar e
   where g.id = e.sinal_id and g.codigo_sinal = 'S16' and g.excluido_em is null and g.situacao <> 'descartado'
     and (g.detalhes ->> 'ultima_vez_vista')::date = v_lido and e.url <> g.evidencia_url;

  -- 5c. A leitura por conta e fonte. Vaga vista vence: a conta tem vaga, mesmo que parte da lista não tenha sido lida. Para
  -- dizer que não tem, todos os endereços dela na fonte têm de ter sido lidos por inteiro. Duas linhas da mesma conta só
  -- existem depois de uma juntar_empresas: fica a mais nova.
  delete from s16_leituras a using s16_leituras b
   where a.empresa_id = b.empresa_id and a.fonte = b.fonte and (a.lida_em, a.id) < (b.lida_em, b.id)
     and a.excluido_em is null and b.excluido_em is null;
  with vistas as (select x, count(*) n from unnest(v_vistas) x group by 1),
  alvo as materialized (
    select l.empresa_id, l.fonte, case when v.n > 0 then 'lista_com_vagas' when l.recusou then 'site_recusou'
                                       when l.inteira then 'lista_zero_vaga' else 'site_falhou' end situacao,
           case when v.n > 0 then v.n when l.inteira then 0 end::int vagas
      from (select i.empresa_id, i.fonte, bool_or(i.situacao = 'recusou') recusou, bool_and(i.inteira) inteira
              from s16_leitura_dos_enderecos(v_leituras, v_recusadas) i
             group by 1, 2 having bool_or(i.situacao is not null)) l left join vistas v on v.x = l.fonte || '|' || l.empresa_id
    union all
    select po.empresa_id, e ->> 'fonte', 'pagina_nao_achada', null
      from v_pool_icp po cross join jsonb_array_elements(v_leituras) e
     where e ->> 'identificador' is null
       and not exists (select 1 from s16_ligacoes l where l.empresa_id = po.empresa_id and l.fonte = e ->> 'fonte'
                         and l.situacao = 'confirmada' and l.excluido_em is null)),
  mudou as (
    update s16_leituras t set situacao = a.situacao, vagas = a.vagas, lida_em = v_lido, carga_id = v_carga,
           ultima_lista_em = case when a.vagas is not null then v_lido else t.ultima_lista_em end
      from alvo a
     where t.empresa_id = a.empresa_id and t.fonte = a.fonte and t.excluido_em is null and t.lida_em <= v_lido
       and (t.situacao, t.vagas, t.lida_em) is distinct from (a.situacao, a.vagas, v_lido))
  insert into s16_leituras (empresa_id, fonte, situacao, vagas, lida_em, ultima_lista_em, carga_id)
  select a.empresa_id, a.fonte, a.situacao, a.vagas, v_lido, case when a.vagas is not null then v_lido end, v_carga
    from alvo a
   where not exists (select 1 from s16_leituras t where t.empresa_id = a.empresa_id and t.fonte = a.fonte and t.excluido_em is null);

  -- 5d. Encerra o que saiu da lista: não foi visto nesta leitura, e todo endereço da conta que o mostrava foi lido por
  -- inteiro. A prova que uma pessoa excluiu também diz em que endereço procurar; a de um endereço que não é mais da conta, não.
  v_encerrados := s16_encerra(array(
    with abertos as materialized (
      select i.empresa_id, i.fonte, i.identificador from s16_leitura_dos_enderecos(v_leituras, v_recusadas) i where not i.inteira)
    select g.id from sinais g
     where g.codigo_sinal = 'S16' and (g.detalhes ->> 'ultima_vez_vista')::date < v_lido
       and not exists (select 1 from sinal_evidencias e join abertos a on a.empresa_id = g.empresa_id and a.fonte = e.fonte
                         and s16_link_valido(e.fonte, a.identificador, case when e.fonte = 'portal_solides' then regexp_replace(e.url, '^.*/', '') end, e.url)
                        where e.sinal_id = g.id)), v_lido);

  -- 5e. Os pontos: 15 na vaga de nível mais alto de cada conta (empate: a mais nova) e 0 nas outras.
  update sinais g set pontos = a.pontos
    from (select x.id, case when row_number() over (partition by x.empresa_id
                   order by coalesce((x.detalhes ->> 'nivel')::int, 0) desc, x.data desc, x.id) = 1 then 15 else 0 end pontos
            from sinais x
           where x.codigo_sinal = 'S16' and x.excluido_em is null and x.situacao not in ('descartado', 'expirado')
             and x.valido_ate >= v_hoje) a
   where a.id = g.id and g.pontos is distinct from a.pontos;

  select jsonb_build_object('vagas', jsonb_array_length(v_vagas), 'ligacoes_novas', v_ligacoes, 'evidencias_novas', v_evidencias,
           'sinais_encerrados', v_encerrados) || coalesce(jsonb_object_agg(x.k, x.n), '{}')
    into v_resumo from (select k, count(*) n from unnest(v_conta) k group by 1) x;
  update cargas set situacao = 'ok', terminada_em = now(), resumo = v_resumo where id = v_carga;
  return v_resumo || jsonb_build_object('carga_id', v_carga);
end;
$$;
comment on function banco_central.s16_carga(jsonb) is 'S16: recebe o lote da captura de vagas (formato s16-1) e grava em sinais e sinal_evidencias. Só vaga de conta com ligação confirmada vira sinal; nome parecido cria ligação a confirmar. Rodar o mesmo lote de novo não muda nada. Devolve só contagens.';

-- 6. Segurança, carimbo, exclusão como marcação e auditoria -------------------------------------------------------------

alter table banco_central.s16_ligacoes enable row level security;
alter table banco_central.s16_ligacoes force row level security;
alter table banco_central.s16_leituras enable row level security;
alter table banco_central.s16_leituras force row level security;
revoke all on banco_central.s16_ligacoes, banco_central.s16_leituras from public, anon, authenticated, service_role;
revoke all on sequence banco_central.s16_ligacoes_id_seq, banco_central.s16_leituras_id_seq from public, anon, authenticated, service_role;
revoke all on function banco_central.s16_identificador_valido(text, text), banco_central.s16_link_valido(text, text, text, text),
  banco_central.s16_palavras(text), banco_central.s16_compara(jsonb), banco_central.s16_encerra(bigint[], date),
  banco_central.s16_decide_ligacao(bigint, text, text, text), banco_central.s16_leitura_dos_enderecos(jsonb, text[]),
  banco_central.s16_carga(jsonb) from public, anon, authenticated, service_role;

create trigger c_carimbo before update on banco_central.s16_ligacoes
  for each row execute function banco_central.fn_carimbo();
create trigger c_carimbo before update on banco_central.s16_leituras
  for each row execute function banco_central.fn_carimbo();
create trigger b_exclusao before delete on banco_central.s16_ligacoes
  for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
create trigger b_exclusao before delete on banco_central.s16_leituras
  for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
-- Auditoria só na ligação, que é decisão de pessoa. A leitura muda em toda rodada e dá para refazer (como as matérias do S10).
select banco_central.ligar_auditoria('s16_ligacoes');

-- 7. O papel da captura: sem login, sem uso do banco_central, com uma função só -------------------------------------------

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 's16_captura') then
    create role s16_captura nologin;
  end if;
end $$;

create schema s16_coletor;
revoke all on schema s16_coletor from public, anon, authenticated, service_role;
create function s16_coletor.carga(p jsonb) returns jsonb
  language sql security definer set search_path = '' as $$ select banco_central.s16_carga(p) $$;
revoke all on function s16_coletor.carga(jsonb) from public, anon, authenticated, service_role;
grant usage on schema s16_coletor to s16_captura;
grant execute on function s16_coletor.carga(jsonb) to s16_captura;
