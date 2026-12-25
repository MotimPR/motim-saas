-- Ensaio da migração saas_clipping_7_site_do_veiculo (MOT-541): o site do veículo, a sugestão pelos links e o site da medição.
-- Roda num banco com a saas_clipping_1 a saas_clipping_3, a 6 e a 7, com ou sem a 4 e a 5, numa chamada só (run_local.sh 6 7);
-- o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 quem executa cada função nova: corrigir_site_do_veiculo e listar_audiencias só authenticated; sites_sugeridos,
--      preencher_sites e site_proibido só service_role; site_limpo ninguém
--   c2 corrigir e listar são security definer, as duas da carga não; search_path vazio nas seis; dono com bypassrls
--   c3 site_limpo: o que vira o quê, e o que é recusado com 22023
--   c4 site_proibido: rede social, encurtador, Drive e e-mail sim; blog e domínio de nome parecido não
--   c5 os checks do cadastro: cada combinação inválida de site, preenchimento, data e autor é recusada
--   c6 o membro corrige: grava confirmado, a data e o autor; nome em outra caixa acha; vazio confirma "sem site próprio"
--   c7 quem não é membro recebe 42501 e nada muda; anon 42501; veículo inexistente P0002; endereço proibido 22023
--   c8 authenticated não escreve o site direto na tabela
--   c9 sites_sugeridos: cada motivo, a sugestão pelo site de mais matérias, sem o www1, sem a matéria excluída
--   c10 veículo já cadastrado num site conta como dono dele, mesmo sem link
--   c11 preencher_sites (como service_role) grava só os sem dúvida, como automático; não toca confirmado; de novo, zero
--   c12 a medição: Semrush sem site ou sem base, site proibido e base inválida recusados; zero entra; mês corrente não, o
--       anterior sim, e o corte é a meia-noite de São Paulo; outra fonte entra sem site; outro site, outra base, outra métrica ou outra fonte entra; repetida dá 23505, também com site nulo
--   c13 a leitura devolve site e base, só do site atual do veículo; corrigido o site, a medição do antigo sai; a do mesmo
--       site gravada por outro veículo entra, uma linha por veículo, e o mês do site não se grava duas vezes; matéria excluída e outra marca não contam; de fora, zero
--   c14 depois da 7, service_role não atualiza coluna nenhuma da medição (cada coluna conferida pelo privilégio), não
--       apaga e não escolhe id nem criado_em; a RLS segue ligada e forçada
create function pg_temp.um(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare
  v text;
begin
  perform set_config('request.jwt.claims',
    case when p_sub is null then '' else jsonb_build_object('sub', p_sub, 'role', 'authenticated')::text end, true);
  execute 'set local role ' || p_papel;
  execute p_sql into v;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return coalesce(v, '<nulo>');
exception when others then
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return 'ERRO ' || sqlstate;
end;
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-000000070001';
  u_fora   uuid := '00000000-0000-4000-8000-000000070002';
  ids bigint[] := '{}'; v bigint; i int;
  falhas text; t text; x text; y text; esperado text; papel text;
  mes_atual date := date_trunc('month', now() at time zone 'America/Sao_Paulo')::date;
  nomes constant text[] := array['T7 único', 'T7 vários', 'T7 par A', 'T7 par B', 'T7 só rede', 'T7 sem matéria', 'T7 misto',
                                 'T7 único com rede', 'T7 excluída', 'T7 vizinho', 'T7 dono sem link', 'T7 host longo',
                                 'T7 mesmo site', 'T7 só excluída', 'T7 de outra marca'];
  longo constant text := repeat('a', 196) || '.test';  -- 201 letras
begin
  -- os veículos da semente saem da frente: só os de teste ficam sem preenchimento
  update clipping.veiculos set site_preenchimento = 'confirmado', site_em = now();
  foreach x in array nomes loop
    insert into clipping.veiculos (nome) values (x) returning id into v;
    ids := ids || v;
  end loop;
  insert into clipping.clientes (marca, nome) values ('teste-clip7', 'Teste clip7'), ('teste-clip7b', 'Teste clip7b');
  i := 0;
  for v, x in select ids[c.n], c.u from (values
      (1, 'https://www1.unico7.test/a'), (1, 'https://unico7.test?p=1'),
      (2, 'https://b7.test/1'), (2, 'https://a7.test/1'), (2, 'https://b7.test/2'), (2, 'https://aa7.test/1'),
      (3, 'https://par7.test/1'), (4, 'https://par7.test/2'),
      (5, 'https://facebook.com/x'), (5, 'https://bit.ly/x'),
      (7, 'https://par7.test/3'), (7, 'https://misto7.test/1'), (7, 'https://misto7.test/2'),
      (8, 'https://comrede7.test/1'), (8, 'https://instagram.com/1'), (8, 'https://instagram.com/2'),
      (9, 'https://viva7.test/1'),
      (10, 'https://dono7.test/1'), (12, 'https://' || longo || '/1'), (13, 'https://bit.ly/13')) c(n, u)
  loop
    i := i + 1;
    insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
      values ('teste-clip7', v, x, x, i::text, '2026-10-01', 'materia', 'ensaio');
  end loop;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem, excluida_em, motivo_exclusao)
    values ('teste-clip7', ids[9], 'https://unico7.test/x', 'https://unico7.test/x', 'x', '2026-10-01', 'materia', 'ensaio', now(), 'repetida'),
      ('teste-clip7', ids[14], 'https://bit.ly/14', 'https://bit.ly/14', 'x', '2026-10-01', 'materia', 'ensaio', now(), 'repetida'),
      ('teste-clip7b', ids[15], 'https://bit.ly/15', 'https://bit.ly/15', 'x', '2026-10-01', 'materia', 'ensaio', null, null);
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip7@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-clip7@outro.example', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-g-1',
     '{"email": "teste-clip7@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-g-2',
     '{"email": "teste-clip7@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now());

  -- c1
  falhas := '';
  for x, esperado in select * from (values
      ('clipping.corrigir_site_do_veiculo(text, text)', 'authenticated'), ('clipping.listar_audiencias(text)', 'authenticated'),
      ('clipping.sites_sugeridos()', 'service_role'), ('clipping.preencher_sites()', 'service_role'),
      ('clipping.site_proibido(text)', 'service_role'), ('clipping.site_limpo(text)', '')) f(a, b)
  loop
    t := '';
    foreach papel in array array['public', 'anon', 'authenticated', 'service_role'] loop
      if has_function_privilege(papel, x::regprocedure, 'execute') then t := t || papel; end if;
    end loop;
    if t <> esperado then falhas := falhas || format(' %s=[%s];', x, t); end if;
  end loop;
  r := r || jsonb_build_object('c1', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c2
  select string_agg(p.proname || ':' || p.prosecdef || ':' || coalesce(p.proconfig::text, '') || ':' || o.rolbypassrls, ' ' order by p.proname) into t
    from pg_proc p join pg_roles o on o.oid = p.proowner
   where p.pronamespace = 'clipping'::regnamespace
     and p.proname in ('corrigir_site_do_veiculo', 'listar_audiencias', 'sites_sugeridos', 'preencher_sites', 'site_limpo', 'site_proibido');
  esperado := 'corrigir_site_do_veiculo:true:{"search_path=\"\""}:true listar_audiencias:true:{"search_path=\"\""}:true '
              'preencher_sites:false:{"search_path=\"\""}:true site_limpo:false:{"search_path=\"\""}:true '
              'site_proibido:false:{"search_path=\"\""}:true sites_sugeridos:false:{"search_path=\"\""}:true';
  r := r || jsonb_build_object('c2', case when t = esperado then 'ok' else 'FALHOU: ' || t end);

  -- c3
  falhas := '';
  for x, esperado in select * from (values
      ('https://www.Exemplo7.com.br/', 'exemplo7.com.br'), ('exemplo7.com.br', 'exemplo7.com.br'),
      ('  http://www1.exemplo7.com.br:8080/Secao/?a=1#b ', 'exemplo7.com.br/secao'), ('HTTPS://Blog.exemplo7.com', 'blog.exemplo7.com'),
      ('exemplo7.com.br?x=/y', 'exemplo7.com.br'), ('www.exemplo7.news', 'exemplo7.news'), ('nome.blogspot.com', 'nome.blogspot.com'),
      ('', '<nulo>'), ('   ', '<nulo>'), ('https://', 'ERRO 22023'), ('?', 'ERRO 22023'), ('#N/D', 'ERRO 22023'), ('/', 'ERRO 22023'), ('www.', 'ERRO 22023'),
      ('www.www.exemplo7.com.br', 'exemplo7.com.br'),
      ('exemplo7.com:80', 'exemplo7.com'), ('exemplo7.com:80x', 'ERRO 22023'), ('com.br', 'ERRO 22023'), ('https://www.com.br/', 'ERRO 22023'),
      (longo, 'ERRO 22023'), (right(longo, 200), right(longo, 200)),
      ('exemplo7.com.br/2026/10/materia', 'ERRO 22023'), ('Jornal Exemplo', 'ERRO 22023'), ('exemplo7', 'ERRO 22023'),
      ('ftp://exemplo7.com', 'ERRO 22023'), ('a@exemplo7.com', 'ERRO 22023'), ('exemplo7..com', 'ERRO 22023'), ('-a.com', 'ERRO 22023'),
      ('127.0.0.1', 'ERRO 22023'), ('https://www.facebook.com/exemplo', 'ERRO 22023'), ('drive.google.com', 'ERRO 22023'),
      (repeat('a', 250) || '.com', 'ERRO 22023'), (repeat('a', 2001), 'ERRO 22023')) c(a, b)
  loop
    begin t := coalesce(clipping.site_limpo(x), '<nulo>'); exception when others then t := 'ERRO ' || sqlstate; end;
    if t <> esperado then falhas := falhas || format(' [%s] deu %s;', left(x, 40), t); end if;
  end loop;
  if clipping.site_limpo(null) is not null then falhas := falhas || ' nulo;'; end if;
  r := r || jsonb_build_object('c3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c4
  select coalesce(string_agg(s, ' '), '') into falhas from (
    select s from unnest(array['facebook.com', 'web.facebook.com', 'pt.linkedin.com', 'instagram.com', 'x.com', 'youtube.com', 'open.spotify.com',
      'podcasts.apple.com', 'threads.com', 'bit.ly', 't.co', 'drive.google.com', 'mail.google.com', 'app.rdstation.email', 'wa.me/55',
      'fb.com', 'fb.me', 'lnkd.in', 'twitter.com', 'threads.net', 'youtu.be', 'tiktok.com', 'pinterest.com', 'whatsapp.com', 'telegram.me', 't.me', 'reddit.com',
      'bsky.app', 'kwai.com', 'snapchat.com', 'messenger.com', 'vimeo.com', 'soundcloud.com', 'deezer.com', 'twitch.tv', 'discord.com', 'goo.gl', 'tinyurl.com',
      'ow.ly', 'is.gd', 'cutt.ly', 'rebrand.ly', 'encurtador.com.br', 'g.co', 'trib.al', 'dlvr.it', 'buff.ly', 'abre.ai', 'shorturl.at', 'linktr.ee',
      'google.com.br', 'nome-my.sharepoint.com', '1drv.ms', 'onedrive.live.com', 'dropbox.com', 'wetransfer.com', 'we.tl', 'mailchi.mp', 'outlook.com',
      'mail.yahoo.com', 'web.archive.org', 'medium.com', 'substack.com', 'beehiiv.com', 'issuu.com', 'yumpu.com', 'blogspot.com', 'blogspot.com.br/x', 'substack.com/nome',
      'wordpress.com', 'com.br', 'jor.br', 'org.br/x']) s where not clipping.site_proibido(s)
    union all
    select s from unnest(array['nome.blogspot.com', 'nome.wordpress.com', 'mexx.com', 'dealroom.co', 'netflix.com', 'meufacebook.com', 'facebook.com.br', 'apple.com', 'nome.substack.com', 'nome.medium.com', 'medium.com.br', 'substack.com.br', 'medium.com/nome', 'issuu.com/nome', 'exemplo.com.br', 'exemplo.jor.br',
      'exemplo.com/facebook.com']) s where clipping.site_proibido(s)) e;
  r := r || jsonb_build_object('c4', case when falhas = '' then 'ok' else 'FALHOU: ' || falhas end);

  -- c5
  falhas := '';
  foreach x in array array[
      'site = ''a7.test''',
      'site_em = now()',
      format('site_por = %L', u_membro),
      'site_preenchimento = ''automatico'', site_em = now()',
      'site = ''a7.test'', site_preenchimento = ''automatico''',
      format('site = ''a7.test'', site_preenchimento = ''automatico'', site_em = now(), site_por = %L', u_membro),
      'site = ''a7.test'', site_preenchimento = ''confirmado''',
      'site = ''a7.test'', site_preenchimento = ''chute'', site_em = now()',
      'site = ''www.a7.test'', site_preenchimento = ''confirmado'', site_em = now()',
      'site = ''A7.test'', site_preenchimento = ''confirmado'', site_em = now()',
      'site = ''https://a7.test'', site_preenchimento = ''confirmado'', site_em = now()',
      'site = ''a7.test/a/b'', site_preenchimento = ''confirmado'', site_em = now()',
      format('site = %L, site_preenchimento = ''confirmado'', site_em = now()', longo),
      'site = ''com.br'', site_preenchimento = ''confirmado'', site_em = now()',
      'site = '''', site_preenchimento = ''confirmado'', site_em = now()',
      'site = ''facebook.com'', site_preenchimento = ''confirmado'', site_em = now()'] loop
    t := pg_temp.um(format('update clipping.veiculos set %s where id = %s returning ''gravou''', x, ids[6]), 'service_role', null);
    if t <> 'ERRO 23514' then falhas := falhas || format(' [%s] deu %s;', x, t); end if;
  end loop;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9 (antes das escritas): o que cada veículo recebe
  t := pg_temp.um('select string_agg(concat_ws(''|'', veiculo, coalesce(sugestao, ''-''), motivo, array_to_string(sites, '',''), array_to_string(outros_veiculos, '','')), '';'' order by veiculo_id) from clipping.sites_sugeridos()', 'service_role', null);
  esperado := 'T7 único|unico7.test|sem_duvida|unico7.test|;'
    'T7 vários|b7.test|varios_sites|b7.test,a7.test,aa7.test|;'
    'T7 par A|par7.test|site_compartilhado|par7.test|T7 misto,T7 par B;'
    'T7 par B|par7.test|site_compartilhado|par7.test|T7 misto,T7 par A;'
    'T7 só rede|-|sem_site_proprio|bit.ly,facebook.com|;'
    'T7 sem matéria|-|sem_materia||;'
    'T7 misto|misto7.test|varios_sites_e_compartilhado|misto7.test,par7.test|T7 par A,T7 par B;'
    'T7 único com rede|comrede7.test|sem_duvida|instagram.com,comrede7.test|;'
    'T7 excluída|viva7.test|sem_duvida|viva7.test|;'
    'T7 vizinho|dono7.test|sem_duvida|dono7.test|;'
    'T7 dono sem link|-|sem_materia||;'
    'T7 host longo|-|sem_site_proprio|' || longo || '|;'
    'T7 mesmo site|-|sem_site_proprio|bit.ly|;'
    'T7 só excluída|-|sem_materia||;'
    'T7 de outra marca|-|sem_site_proprio|bit.ly|';
  r := r || jsonb_build_object('c9', case when t = esperado then 'ok' else 'FALHOU: ' || t end);

  -- c6
  falhas := '';
  t := pg_temp.um('select clipping.corrigir_site_do_veiculo('' t7 DONO sem link '', ''https://www.Dono7.test/'')', 'authenticated', u_membro);
  select concat_ws('|', t, site, site_preenchimento, site_em = now(), site_por) into t from clipping.veiculos where id = ids[11];
  if t <> 'dono7.test|dono7.test|confirmado|t|' || u_membro then falhas := falhas || ' corrigir: ' || t || ';'; end if;
  t := pg_temp.um('select clipping.corrigir_site_do_veiculo(''T7 só rede'', '''')', 'authenticated', u_membro);
  select concat_ws('|', t, coalesce(site, '-'), site_preenchimento, site_por) into t from clipping.veiculos where id = ids[5];
  if t <> '<nulo>|-|confirmado|' || u_membro then falhas := falhas || ' sem site: ' || t || ';'; end if;
  select count(*)::text into t from clipping.veiculos where site_por is not null;
  if t <> '2' then falhas := falhas || ' mexeu em outros: ' || t || ';'; end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7
  falhas := '';
  for x, papel, y, esperado in select * from (values
      ('''T7 único'', ''a7.test''', 'authenticated', u_fora::text, 'ERRO 42501'), ('''T7 único'', ''a7.test''', 'anon', null, 'ERRO 42501'),
      ('''T7 único'', ''a7.test''', 'authenticated', null, 'ERRO 42501'),
      ('''T7 não existe'', ''a7.test''', 'authenticated', u_membro::text, 'ERRO P0002'), ('null, ''a7.test''', 'authenticated', u_membro::text, 'ERRO P0002'),
      ('''T7 único'', ''instagram.com/x''', 'authenticated', u_membro::text, 'ERRO 22023')) c(a, b, c, d)
  loop
    t := pg_temp.um(format('select clipping.corrigir_site_do_veiculo(%s)', x), papel, y::uuid);
    if t <> esperado then falhas := falhas || format(' %s %s deu %s;', papel, x, t); end if;
  end loop;
  if (select site_preenchimento is not null from clipping.veiculos where id = ids[1]) then falhas := falhas || ' gravou;'; end if;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8
  t := pg_temp.um(format('update clipping.veiculos set site = ''a7.test'' where id = %s returning site', ids[1]), 'authenticated', u_membro);
  r := r || jsonb_build_object('c8', case when t = 'ERRO 42501' then 'ok' else 'FALHOU: ' || t end);

  -- c10: o "dono sem link" agora está cadastrado em dono7.test, o único site do vizinho
  t := pg_temp.um(format('select motivo || ''|'' || array_to_string(outros_veiculos, '','') from clipping.sites_sugeridos() where veiculo_id = %s', ids[10]), 'service_role', null);
  -- e cadastrado numa seção dele também: a parte e o portal pedem uma pessoa
  update clipping.veiculos set site = 'dono7.test/secao' where id = ids[11];
  y := pg_temp.um(format('select motivo || ''|'' || array_to_string(outros_veiculos, '','') from clipping.sites_sugeridos() where veiculo_id = %s', ids[10]), 'service_role', null);
  update clipping.veiculos set site = 'dono7.test' where id = ids[11];
  r := r || jsonb_build_object('c10', case when t = 'site_compartilhado|T7 dono sem link' and y = t then 'ok' else 'FALHOU: ' || t || ' ' || y end);

  -- c11: únicos, único com rede e excluída
  falhas := '';
  t := pg_temp.um('select clipping.preencher_sites()', 'service_role', null);
  if t <> '3' then falhas := falhas || ' preencheu ' || t || ';'; end if;
  select string_agg(concat_ws('|', nome, coalesce(site, '-'), site_preenchimento, site_em = now(), site_por), ';' order by id) into t
    from clipping.veiculos where id = any(ids) and site_preenchimento is not null;
  if t <> 'T7 único|unico7.test|automatico|t;T7 só rede|-|confirmado|t|' || u_membro || ';T7 único com rede|comrede7.test|automatico|t;'
       || 'T7 excluída|viva7.test|automatico|t;T7 dono sem link|dono7.test|confirmado|t|' || u_membro then
    falhas := falhas || ' ' || t || ';';
  end if;
  t := pg_temp.um('select clipping.preencher_sites()', 'service_role', null);
  if t <> '0' then falhas := falhas || ' de novo ' || t || ';'; end if;
  r := r || jsonb_build_object('c11', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c12
  falhas := '';
  for x, esperado in select * from (values
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', null, ''br''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''unico7.test'', null', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''facebook.com'', ''br''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''www.unico7.test'', ''br''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''https://unico7.test'', ''br''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''Unico7.test'', ''br''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''unico7.test/a/b'', ''br''', 'ERRO 23514'),
      (format('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', %L, ''br''', longo), 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', 5, ''semrush'', ''unico7.test'', ''brasil''', 'ERRO 23514'),
      ('''trafego_de_busca'', ''2026-10-01'', -1, ''semrush'', ''unico7.test'', ''br''', 'ERRO 23514'),
      (format('''trafego_de_busca'', %L, 5, ''semrush'', ''unico7.test'', ''br''', mes_atual), 'ERRO 23514'),
      (format('''trafego_de_busca'', %L, 6, ''semrush'', ''unico7.test'', ''br''', (mes_atual - interval '1 month')::date), '1'),
      ('''trafego_de_busca'', ''2025-10-01'', 0, ''semrush'', ''unico7.test'', ''br''', '1'),
      ('''trafego_de_busca'', ''2025-10-01'', 7, ''semrush'', ''unico7.test'', ''br''', 'ERRO 23505'),
      ('''trafego_de_busca'', ''2025-10-01'', 7, ''semrush'', ''unico7.test'', ''mobile-br''', '1'),
      ('''trafego_de_busca'', ''2025-10-01'', 8, ''semrush'', ''antigo7.test'', ''br''', '1'),
      ('''visitas'', ''2025-10-01'', 7, ''semrush'', ''unico7.test'', ''br''', '1'),
      ('''trafego_de_busca'', ''2025-10-01'', 7, ''similarweb'', ''unico7.test'', ''br''', '1'),
      ('''circulacao'', ''2025-10-01'', 9, ''ivc'', null, null', '1'),
      ('''circulacao'', ''2025-10-01'', 9, ''ivc'', null, null', 'ERRO 23505')) c(a, b)
  loop
    t := pg_temp.um(format('with q as (insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, site, base) '
                           'values (%s, %s) returning 1) select count(*)::text from q', ids[1], x), 'service_role', null);
    if t <> esperado then falhas := falhas || format(' [%s] deu %s;', x, t); end if;
  end loop;
  -- o mês fecha à meia-noite de São Paulo (03:00 em UTC); o dono grava criado_em, a service_role não
  for x, esperado in select * from (values ('2026-11-01 02:59:59+00', 'recusou'), ('2026-11-01 03:00:00+00', 'gravou')) c(a, b) loop
    begin
      insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, site, base, criado_em)
        values (ids[2], 'trafego_de_busca', '2026-10-01', 1, 'semrush', 'b7.test', 'br', x::timestamptz);
      t := 'gravou';
    exception when check_violation then t := 'recusou'; end;
    if t <> esperado then falhas := falhas || format(' fuso %s %s;', x, t); end if;
  end loop;
  delete from clipping.veiculo_audiencia where veiculo_id = ids[2] or metrica = 'visitas' or fonte = 'similarweb';
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c13. Fora da lista: o veículo que só tem matéria excluída e o que só tem matéria de outra marca, os dois com medição
  falhas := '';
  insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte)
    values (ids[14], 'circulacao', '2025-10-01', 14, 'ivc'), (ids[15], 'circulacao', '2025-10-01', 15, 'ivc');
  x := 'select string_agg(concat_ws(''|'', l.veiculo, l.metrica, l.valor, l.fonte, coalesce(l.site, ''-''), coalesce(l.base, ''-'')), '';'' order by l.n) '
       'from (select *, row_number() over () n from clipping.listar_audiencias(''teste-clip7'')) l';
  t := pg_temp.um(x, 'authenticated', u_membro);
  if t <> 'T7 único|trafego_de_busca|6|semrush|unico7.test|br;T7 único|circulacao|9|ivc|-|-;T7 único|trafego_de_busca|7|semrush|unico7.test|mobile-br;'
          'T7 único|trafego_de_busca|0|semrush|unico7.test|br' then falhas := falhas || ' antes: ' || t || ';'; end if;
  perform pg_temp.um('select clipping.corrigir_site_do_veiculo(''T7 único'', ''antigo7.test'')', 'authenticated', u_membro);
  t := pg_temp.um(x, 'authenticated', u_membro);
  if t <> 'T7 único|circulacao|9|ivc|-|-;T7 único|trafego_de_busca|8|semrush|antigo7.test|br' then falhas := falhas || ' depois: ' || t || ';'; end if;
  perform pg_temp.um('select clipping.corrigir_site_do_veiculo(''T7 único'', null)', 'authenticated', u_membro);
  t := pg_temp.um(x, 'authenticated', u_membro);
  if t <> 'T7 único|circulacao|9|ivc|-|-' then falhas := falhas || ' sem site: ' || t || ';'; end if;
  -- a medição é do site: o outro veículo que passa a ter o mesmo site a recebe; gravar de novo o mês
  -- do site por outro veículo é recusado, e com os dois no site cada um tem a sua linha
  perform pg_temp.um('select clipping.corrigir_site_do_veiculo(''T7 mesmo site'', ''unico7.test'')', 'authenticated', u_membro);
  t := pg_temp.um(x, 'authenticated', u_membro);
  if t <> 'T7 mesmo site|trafego_de_busca|6|semrush|unico7.test|br;T7 único|circulacao|9|ivc|-|-;T7 mesmo site|trafego_de_busca|7|semrush|unico7.test|mobile-br;'
          'T7 mesmo site|trafego_de_busca|0|semrush|unico7.test|br' then falhas := falhas || ' mesmo site: ' || t || ';'; end if;
  perform pg_temp.um('select clipping.corrigir_site_do_veiculo(''T7 único'', ''unico7.test'')', 'authenticated', u_membro);
  t := pg_temp.um(format('insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, site, base) '
                         'values (%s, ''trafego_de_busca'', ''2025-10-01'', 44, ''semrush'', ''unico7.test'', ''br'') returning ''gravou''', ids[13]), 'service_role', null);
  if t <> 'ERRO 23505' then falhas := falhas || ' site medido de novo: ' || t || ';'; end if;
  t := pg_temp.um('select string_agg(l.veiculo || ''|'' || l.valor, '';'' order by l.n) from (select *, row_number() over () n '
                  'from clipping.listar_audiencias(''teste-clip7'')) l where l.mes_referencia = ''2025-10-01'' and l.base = ''br''', 'authenticated', u_membro);
  if t <> 'T7 único|0;T7 mesmo site|0' then falhas := falhas || ' os dois no site: ' || t || ';'; end if;
  t := pg_temp.um('select count(*)::text from clipping.listar_audiencias(''teste-clip7'')', 'authenticated', u_fora);
  if t <> '0' then falhas := falhas || ' de fora: ' || t || ';'; end if;
  r := r || jsonb_build_object('c13', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c14
  falhas := '';
  foreach x in array array['update clipping.veiculo_audiencia set site = ''b7.test'' returning site', 'update clipping.veiculo_audiencia set valor = 1 returning site',
      'update clipping.veiculo_audiencia set base = ''us'' returning site', 'update clipping.veiculo_audiencia set criado_em = now() returning site',
      'delete from clipping.veiculo_audiencia returning site',
      format('insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, site, base, criado_em) '
             'values (%s, ''trafego_de_busca'', ''2025-09-01'', 1, ''semrush'', ''b7.test'', ''br'', now()) returning site', ids[2])] loop
    t := pg_temp.um(x, 'service_role', null);
    if t <> 'ERRO 42501' then falhas := falhas || format(' [%s] deu %s;', x, t); end if;
  end loop;
  -- as tentativas acima cobrem quatro colunas; o privilégio de cada coluna cobre todas, também as que uma migração criar
  select string_agg(a.attname, ', ' order by a.attnum) into t from pg_attribute a
   where a.attrelid = 'clipping.veiculo_audiencia'::regclass and a.attnum > 0 and not a.attisdropped
     and has_column_privilege('service_role', a.attrelid, a.attnum, 'update');
  if t is not null then falhas := falhas || ' update em ' || t || ';'; end if;
  select string_agg(a.attname, ', ' order by a.attname collate "C") into t from pg_attribute a
   where a.attrelid = 'clipping.veiculo_audiencia'::regclass and a.attnum > 0 and not a.attisdropped
     and has_column_privilege('service_role', a.attrelid, a.attnum, 'insert');
  if t is distinct from 'base, fonte, mes_referencia, metrica, site, valor, veiculo_id' then falhas := falhas || ' insert em ' || coalesce(t, 'nada') || ';'; end if;
  select c.relrowsecurity::text || c.relforcerowsecurity::text into t from pg_class c where c.oid = 'clipping.veiculo_audiencia'::regclass;
  if t <> 'truetrue' then falhas := falhas || ' rls ' || t || ';'; end if;
  r := r || jsonb_build_object('c14', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_7: %', r;
end;
$t$;
