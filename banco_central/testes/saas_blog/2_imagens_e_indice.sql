-- Ensaio da migração saas_blog_2_imagens_e_indice (MOT-584): o arquivo da imagem, o índice do site e a busca no ar.
-- Roda num banco com a saas_geo_1 a saas_geo_5, o Storage mínimo (0_storage_minimo_local.sql), a saas_blog_1 e a
-- saas_blog_2, numa sessão só (o ensaio_2.py faz isso); o raise do fim desfaz tudo e devolve o resultado de cada caso.
-- Todo dado é inventado para o teste: nenhum título, texto, índice ou nome real.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   a1 lista fechada de funções: as 4 novas para authenticated (37 com as 33 da saas_blog_1, que seguem), a nova do
--      robô (4 com as 3 de antes), blog.indice_fora_da_forma para ninguém, nada para anon, public e service_role
--   a2 toda função dos dois esquemas com search_path "pg_catalog, pg_temp"; security definer só nas 41 com execute;
--      um dono só, com bypassrls
--   a3 blog.indice_do_site com RLS ligada e forçada, zero regra por linha e zero privilégio para anon, authenticated,
--      service_role e o robô; as 15 tabelas do esquema seguem assim; chamada direta à tabela é recusada
--   a4 conta de outro domínio, conta por senha e sem conta recebem 42501 em blog.ler_indice_do_site e
--      blog.buscar_no_ar; anon e service_role também; o membro não executa a função do robô nem a peça interna; o
--      robô não executa as funções da tela
--   s1 o bucket blog-imagens: privado, 5 MB, os cinco tipos e nenhum outro (sem SVG); as 7 regras em storage.objects e
--      as 2 em storage.buckets, com o papel, o comando e o tipo (as que abrem e as restritivas) de cada uma; a RLS
--      das duas tabelas ligada
--   s2 o membro inclui com o nome certo, em cada uma das cinco extensões, e outro membro lê; conta de outro domínio,
--      conta por senha, sem conta e anon não leem nem incluem
--   s3 nome fora do formato é recusado: texto que não existe, zero à esquerda, sha256 curto ou em maiúscula, extensão
--      fora da lista, pasta a mais, sem pasta, quebra de linha, espaço, nome nulo; e nada entra em outro bucket. O
--      número do texto vale com 1, 2 e 18 algarismos, e não com 19
--   s4 ninguém troca nem apaga: mudar o nome, os dados ou o bucket do objeto e apagar não alcançam linha nenhuma; e o
--      membro não lê, não troca e não apaga objeto de outro bucket
--   s5 o pior caso, com uma regra de outro módulo que libera tudo para anon e authenticated em todo o storage.objects:
--      o outro bucket segue inteiro (incluir, ler, trocar e apagar, para anon, conta de fora e membro) e o
--      blog-imagens segue fechado (anon e conta de fora não leem nem incluem; o membro não troca, não apaga, não
--      inclui com nome errado, não copia para dentro e não traz objeto de outro bucket para dentro); objeto sem
--      bucket não é alcançado pelas restritivas
--   s6 as duas funções das regras, chamadas direto: quem não é do time recebe falso, mesmo com o texto existente
--   s7 as regras que abrem, sem as restritivas: sozinhas, já fecham o bucket para quem não é do time, para anon, para
--      o nome errado e para os outros buckets (o s5 prova as restritivas sozinhas; este, a outra camada)
--   s8 só o envio direto inclui: com a operação que a API do Storage informa no link de envio assinado, na cópia, no
--      mover, no PUT, no envio em partes e no protocolo S3, o membro não inclui, com ou sem upsert; sem operação
--      informada, também não. No envio direto, o upsert em nome novo inclui, e em nome que já existe é recusado
--   s9 o cadastro do bucket, com uma regra de outro módulo que libera tudo em storage.buckets: anon, conta de fora e
--      membro não tornam o bucket público, não mexem no limite nem nos tipos, não mudam o nome e não apagam; os
--      outros buckets seguem mudando e sendo apagados
--   i1 o índice: nulo antes da primeira gravação; o que não é objeto com as listas rotas e posts não vazias é
--      recusado (22023), e também a forma que a checagem da tela não lê (rota que não é texto, post sem slug em
--      texto, em qualquer posição da lista); o commit fora do formato também, e nada é gravado; a gravação devolve e
--      a leitura mostra gravado_em, commit e o índice
--   i2 gravar o mesmo índice do mesmo commit não muda nada, nem a hora; outro commit ou outro índice troca a linha,
--      que segue única; cada troca deixa uma linha no registro, só com números (3 rotas e 2 posts, cada conta no seu
--      lugar); o limite de 3 MB vale em bytes, no byte exato; e a tabela recusa, por conta própria, segunda linha,
--      índice fora da forma e commit fora do formato
--   b1 a busca: acha só no corpo da versão que está no ar (rascunho e mudança ainda não publicada não entram), sem
--      diferenciar maiúscula, com acento; o termo é literal ("%" e "_" não são curinga, espaço conta); do publicado há
--      menos tempo para o mais antigo, com a hora, sem olhar a data de atualização; devolve id (o do texto, e não o
--      da versão), endereço, título e corpo; limite de 1 a 100, 40 se não vier, e no corte ficam os de número maior;
--      termo nulo, com menos de 3 ou mais de 200 caracteres (e não bytes) é recusado (22023)

-- roda um select como o papel dado, com a conta dada, e devolve a primeira coluna
create function pg_temp.como(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare v text;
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
-- roda um insert, update ou delete do mesmo jeito, e devolve quantas linhas ele alcançou
create function pg_temp.faz(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare n bigint;
begin
  perform set_config('request.jwt.claims',
    case when p_sub is null then '' else jsonb_build_object('sub', p_sub, 'role', 'authenticated')::text end, true);
  execute 'set local role ' || p_papel;
  execute p_sql;
  get diagnostics n = row_count;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return n::text;
exception when others then
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return 'ERRO ' || sqlstate;
end;
$$;
create function pg_temp.m1(p text) returns text language plpgsql as $$
begin return pg_temp.como(p, 'authenticated', '00000000-0000-4000-8000-0000000b2001'); end $$;
create function pg_temp.robo(p text) returns text language plpgsql as $$
begin return pg_temp.como(p, 'blog_publicador', null); end $$;
-- como o dono, direto na tabela
create function pg_temp.dono(p text) returns text language plpgsql as $$
begin
  execute p;
  return 'feito';
exception when others then
  return 'ERRO ' || sqlstate;
end $$;
create function pg_temp.js(p text) returns jsonb language plpgsql as $$
begin return p::jsonb; exception when others then return jsonb_build_object('nao_e_json', p); end $$;
-- uma verificação: devolve vazio quando bate, e conta (o total sai num aviso no fim)
create function pg_temp.eh(p_rotulo text, p_veio text, p_esperado text) returns text language plpgsql as $$
begin
  perform set_config('ensaio.verificacoes', (coalesce(nullif(current_setting('ensaio.verificacoes', true), ''), '0')::integer + 1)::text, true);
  return case when p_veio is not distinct from p_esperado then ''
              else format(' [%s: veio %s, esperado %s]', p_rotulo, coalesce(left(p_veio, 300), '<nulo>'), p_esperado) end;
end $$;
create function pg_temp.fim(p text) returns text language sql as $$
  select case when p = '' then 'ok' else 'FALHOU:' || p end
$$;
-- importa, como o dono, um texto que já está no ar
create function pg_temp.imp(p_endereco text, p_corpo text, p_publicado text default '2025-03-10', p_hora text default null,
                            p_atualizado text default null)
returns bigint language plpgsql as $$
begin
  return (blog.importar_do_site(p_endereco, jsonb_build_object('titulo', 'Texto ' || p_endereco, 'corpo', p_corpo,
                                                               'publicado', p_publicado, 'hora', p_hora, 'atualizado', p_atualizado),
                                repeat('a', 40)) ->> 'texto')::bigint;
end $$;
-- como a conta um: grava p_corpo no rascunho do texto (texto no ar ganha uma versão nova, que não vai ao ar)
create function pg_temp.rascunho(p_texto bigint, p_corpo text) returns text language plpgsql as $$
declare v bigint; rv integer;
begin
  select x.id, x.revisao into v, rv from blog.versoes x join blog.textos t on t.versao_atual_id = x.id where t.id = p_texto;
  return pg_temp.m1(format('select blog.salvar_rascunho(%s, %s, %s, %L)', p_texto, v, rv,
                           jsonb_build_object('titulo', 'Rascunho de teste', 'corpo', p_corpo)::text));
end $$;
-- um índice na forma certa, com o enchimento no slug do único post (para o limite de tamanho)
create function pg_temp.do_tamanho(p_enchimento text) returns jsonb language sql as $$
  select jsonb_build_object('rotas', jsonb_build_array('/a/'), 'posts', jsonb_build_array(jsonb_build_object('slug', p_enchimento || 'a')))
$$;
-- o SQL que inclui um objeto, e os endereços que uma busca devolveu, na ordem
create function pg_temp.inc(p_bucket text, p_nome text) returns text language sql as $$
  select format('insert into storage.objects (bucket_id, name) values (%L, %L)', p_bucket, p_nome)
$$;
-- o mesmo, como a API faz quando o pedido vem com upsert
create function pg_temp.inc_por_cima(p_bucket text, p_nome text) returns text language sql as $$
  select pg_temp.inc(p_bucket, p_nome) || ' on conflict (bucket_id, name) do update set metadata = excluded.metadata'
$$;
-- a operação que a API do Storage informa ao banco em cada pedido; o envio direto é storage.object.upload
create function pg_temp.operacao(p text) returns void language sql as $$
  select set_config('storage.operation', p, true)
$$;
create function pg_temp.achados(p text) returns text language sql as $$
  select coalesce(string_agg(e ->> 'endereco', ',' order by o), '')
    from jsonb_array_elements(case when left(p, 1) = '[' then p::jsonb else '[]'::jsonb end) with ordinality x(e, o)
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  f text; x text; y text; j jsonb; i integer; papel text; c text; q text;
  u_m1    constant uuid := '00000000-0000-4000-8000-0000000b2001';
  u_m2    constant uuid := '00000000-0000-4000-8000-0000000b2002';
  u_fora  constant uuid := '00000000-0000-4000-8000-0000000b2003';
  u_senha constant uuid := '00000000-0000-4000-8000-0000000b2004';
  b constant text := 'blog-imagens';
  o constant text := 'outro-modulo';
  sha constant text := repeat('a', 64);
  commit_a constant text := repeat('a', 40);
  commit_b constant text := repeat('b', 40);
  -- a forma que a checagem da tela lê: rotas é lista de texto, e cada item de posts tem slug. Três rotas e dois posts em
  -- ind_b, para o registro não poder trocar uma conta pela outra
  ind_a constant text := '{"rotas":["/blog/texto-de-teste/"],"posts":[{"slug":"texto-de-teste","titulo":"Texto de teste"}],"redirecionados":{}}';
  ind_b constant text := '{"rotas":["/blog/texto-de-teste/","/blog/outro-de-teste/","/contato/"],"posts":[{"slug":"texto-de-teste","titulo":"Texto de teste"},{"slug":"outro-de-teste","titulo":"Outro de teste"}]}';
  minimo constant text := '{"rotas":["/a/"],"posts":[{"slug":"a"}]}';
  gravar constant text := 'select blog_publicacao.gravar_indice_do_site(%L::jsonb, %L)';
  tx bigint; tr bigint; t4 bigint; t2 bigint; t18 bigint; t19 bigint; n bigint; base integer; hora1 text; cadastro text;
  direto constant text := 'storage.object.upload';
  novas_da_tela constant text := 'blog.buscar_no_ar(text,integer) blog.ler_indice_do_site() blog.pode_incluir_imagem(text) blog.pode_ler_imagem()';
  do_robo constant text := 'blog_publicacao.concluir_pedido(bigint,text,text,jsonb) blog_publicacao.falhar_pedido(bigint,text,text) '
                           'blog_publicacao.gravar_indice_do_site(jsonb,text) blog_publicacao.pegar_pedido(bigint,text)';
  regras constant text := 'blog_imagens_fechado_para_anon|RESTRICTIVE|{anon}|ALL blog_imagens_incluir|PERMISSIVE|{authenticated}|INSERT '
                          'blog_imagens_ler|PERMISSIVE|{authenticated}|SELECT blog_imagens_nao_apaga|RESTRICTIVE|{authenticated}|DELETE '
                          'blog_imagens_nao_troca|RESTRICTIVE|{authenticated}|UPDATE blog_imagens_so_nome_certo|RESTRICTIVE|{authenticated}|INSERT '
                          'blog_imagens_so_o_time_le|RESTRICTIVE|{authenticated}|SELECT';
  regras_do_cadastro constant text := 'blog_imagens_bucket_nao_apaga|RESTRICTIVE|anon,authenticated|DELETE '
                                      'blog_imagens_bucket_nao_muda|RESTRICTIVE|anon,authenticated|UPDATE';
  contas constant uuid[] := array[u_fora, u_senha, null];
  nomes_ruins text[];
begin
  -- a API do Storage informa a operação em cada pedido. O ensaio roda como o envio direto; o s8 troca a operação
  perform pg_temp.operacao(direto);
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_m1, 'teste-blog2-um@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_m2, 'teste-blog2-dois@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-blog2@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha, 'teste-blog2-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_m1, 'google', 'teste-blog2-1',
     '{"email": "teste-blog2-um@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_m2, 'google', 'teste-blog2-2',
     '{"email": "teste-blog2-dois@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-blog2-3',
     '{"email": "teste-blog2@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-blog2-4',
     '{"email": "teste-blog2-senha@motim.cc", "email_verified": true}', now(), now());

  -- a1
  select string_agg(p.oid::regprocedure::text, ' ' order by p.oid::regprocedure::text collate "C") into x
    from pg_proc p where p.pronamespace = 'blog'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')
     and p.proname in ('pode_ler_imagem', 'pode_incluir_imagem', 'indice_fora_da_forma', 'ler_indice_do_site', 'buscar_no_ar');
  f := pg_temp.eh('as novas da tela', x, novas_da_tela);
  select count(*)::text into x from pg_proc p
   where p.pronamespace = 'blog'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || pg_temp.eh('quantas authenticated executa em blog', x, '37')
         || pg_temp.eh('a lista da saas_blog_1 segue', has_function_privilege('authenticated', 'blog.listar_textos()', 'execute')::text, 'true');
  select string_agg(p.oid::regprocedure::text, ' ' order by p.oid::regprocedure::text collate "C") into x
    from pg_proc p where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and has_function_privilege('blog_publicador', p.oid, 'execute');
  f := f || pg_temp.eh('as do robô', x, do_robo);
  foreach papel in array array['anon', 'service_role'] loop
    select count(*)::text into x from pg_proc p
     where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and has_function_privilege(papel, p.oid, 'execute');
    f := f || pg_temp.eh(papel || ' executa', x, '0');
  end loop;
  select count(*)::text into x from pg_proc p
   where p.pronamespace = 'blog_publicacao'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || pg_temp.eh('authenticated executa as do robô', x, '0');
  select count(*)::text into x from pg_proc p, aclexplode(p.proacl) a
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and a.grantee = 0;
  f := f || pg_temp.eh('grant a public', x, '0');
  foreach papel in array array['authenticated', 'blog_publicador'] loop
    f := f || pg_temp.eh(papel || ' executa a peça interna do índice',
                         has_function_privilege(papel, 'blog.indice_fora_da_forma(jsonb)', 'execute')::text, 'false');
  end loop;
  r := r || jsonb_build_object('a1', pg_temp.fim(f));

  -- a2
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and not coalesce(p.proconfig @> array['search_path=pg_catalog, pg_temp'], false);
  f := pg_temp.eh('funções sem search_path "pg_catalog, pg_temp"', x, '0');
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and p.prosecdef <> (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('blog_publicador', p.oid, 'execute'));
  f := f || pg_temp.eh('security definer fora das funções com execute', x, '0');
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and p.prosecdef;
  f := f || pg_temp.eh('quantas security definer', x, '41');
  select count(distinct p.proowner) || ' ' || bool_and(ro.rolbypassrls or ro.rolsuper) into x
    from pg_proc p join pg_roles ro on ro.oid = p.proowner
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace);
  f := f || pg_temp.eh('um dono só, com bypassrls', x, '1 true');
  select (c2.relowner = (select p.proowner from pg_proc p where p.oid = 'blog.exigir_membro()'::regprocedure))::text into x
    from pg_class c2 where c2.oid = 'blog.indice_do_site'::regclass;
  f := f || pg_temp.eh('a tabela é do mesmo dono', x, 'true');
  r := r || jsonb_build_object('a2', pg_temp.fim(f));

  -- a3
  select count(*) || ' ' || count(*) filter (where c2.relrowsecurity and c2.relforcerowsecurity) into x
    from pg_class c2 where c2.relnamespace = 'blog'::regnamespace and c2.relkind = 'r';
  f := pg_temp.eh('as 15 tabelas com RLS ligada e forçada', x, '15 15');
  select count(*)::text into x from pg_policies p where p.schemaname = 'blog';
  f := f || pg_temp.eh('regras por linha no esquema blog', x, '0');
  foreach papel in array array['anon', 'authenticated', 'service_role', 'blog_publicador'] loop
    f := f || pg_temp.eh(papel || ' tem privilégio na tabela do índice',
                         has_table_privilege(papel, 'blog.indice_do_site', 'select, insert, update, delete, truncate, references, trigger')::text, 'false')
           || pg_temp.eh(papel || ' tem privilégio em coluna do índice',
                         has_any_column_privilege(papel, 'blog.indice_do_site', 'select, insert, update, references')::text, 'false');
  end loop;
  f := f || pg_temp.eh('o membro lê a tabela', pg_temp.m1('select count(*) from blog.indice_do_site'), 'ERRO 42501')
         || pg_temp.eh('o membro grava na tabela', pg_temp.faz($q$insert into blog.indice_do_site (indice, commit) values ('{"rotas":["/a/"],"posts":[{"slug":"a"}]}', repeat('a', 40))$q$, 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('anon lê a tabela', pg_temp.como('select count(*) from blog.indice_do_site', 'anon', null), 'ERRO 42501')
         || pg_temp.eh('service_role lê a tabela', pg_temp.como('select count(*) from blog.indice_do_site', 'service_role', null), 'ERRO 42501')
         || pg_temp.eh('o robô lê a tabela', pg_temp.robo('select count(*) from blog.indice_do_site'), 'ERRO 42501')
         || pg_temp.eh('o robô apaga a tabela', pg_temp.faz('delete from blog.indice_do_site', 'blog_publicador', null), 'ERRO 42501');
  r := r || jsonb_build_object('a3', pg_temp.fim(f));

  -- a4
  f := '';
  foreach q in array array['select blog.ler_indice_do_site()', $q$select blog.buscar_no_ar('termo')$q$] loop
    for i in 1 .. 3 loop
      f := f || pg_temp.eh(format('conta %s em %s', i, q), pg_temp.como(q, 'authenticated', contas[i]), 'ERRO 42501');
    end loop;
    f := f || pg_temp.eh('anon em ' || q, pg_temp.como(q, 'anon', null), 'ERRO 42501')
           || pg_temp.eh('service_role em ' || q, pg_temp.como(q, 'service_role', null), 'ERRO 42501')
           || pg_temp.eh('o robô em ' || q, pg_temp.robo(q), 'ERRO 42501');
  end loop;
  f := f || pg_temp.eh('o membro grava o índice', pg_temp.m1(format(gravar, ind_a, commit_a)), 'ERRO 42501')
         || pg_temp.eh('o membro chama a peça interna', pg_temp.m1($q$select blog.indice_fora_da_forma('{}')$q$), 'ERRO 42501')
         || pg_temp.eh('o robô chama a função da regra', pg_temp.robo('select blog.pode_ler_imagem()'), 'ERRO 42501');
  select count(*)::text into x from blog.indice_do_site;
  f := f || pg_temp.eh('nada foi gravado', x, '0');
  r := r || jsonb_build_object('a4', pg_temp.fim(f));

  -- s1
  select concat_ws('|', bk.public::text, bk.file_size_limit, array_to_string(bk.allowed_mime_types, ',')) into x from storage.buckets bk where bk.id = b;
  f := pg_temp.eh('o bucket', x, 'false|5242880|image/jpeg,image/png,image/webp,image/avif,image/gif');
  select string_agg(concat_ws('|', p.policyname, p.permissive, p.roles::text, p.cmd), ' ' order by p.policyname collate "C") into x
    from pg_policies p where p.schemaname = 'storage' and p.tablename = 'objects' and p.policyname like 'blog%';
  f := f || pg_temp.eh('as regras', x, regras);
  select string_agg(concat_ws('|', p.policyname, p.permissive, (select string_agg(pa::text, ',' order by pa::text) from unnest(p.roles) pa), p.cmd),
                    ' ' order by p.policyname collate "C") into x
    from pg_policies p where p.schemaname = 'storage' and p.tablename = 'buckets';
  f := f || pg_temp.eh('as regras do cadastro', x, regras_do_cadastro);
  select count(*)::text into x from pg_policies p where p.policyname like 'blog%';
  f := f || pg_temp.eh('quantas regras ao todo', x, '9');
  select string_agg(c2.relname || ' ' || c2.relrowsecurity::text, ', ' order by c2.relname) into x
    from pg_class c2 where c2.oid in ('storage.objects'::regclass, 'storage.buckets'::regclass);
  f := f || pg_temp.eh('a RLS do Storage', x, 'buckets true, objects true');
  r := r || jsonb_build_object('s1', pg_temp.fim(f));

  -- s2
  tx := pg_temp.imp('texto-das-imagens', '<p>Corpo de teste.</p>');
  f := '';
  foreach c in array array['jpg', 'png', 'webp', 'avif', 'gif'] loop
    f := f || pg_temp.eh('o membro inclui .' || c, pg_temp.faz(pg_temp.inc(b, tx || '/' || sha || '.' || c), 'authenticated', u_m1), '1');
  end loop;
  q := format('select count(*) from storage.objects where bucket_id = %L', b);
  f := f || pg_temp.eh('outro membro lê', pg_temp.como(q, 'authenticated', u_m2), '5');
  for i in 1 .. 3 loop
    f := f || pg_temp.eh(format('a conta %s lê', i), pg_temp.como(q, 'authenticated', contas[i]), '0')
           || pg_temp.eh(format('a conta %s inclui', i), pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('b', 64) || '.jpg'), 'authenticated', contas[i]), 'ERRO 42501');
  end loop;
  f := f || pg_temp.eh('anon lê', pg_temp.como(q, 'anon', null), '0')
         || pg_temp.eh('anon inclui', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('b', 64) || '.jpg'), 'anon', null), 'ERRO 42501');
  select count(*)::text into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('o que entrou', x, '5');
  r := r || jsonb_build_object('s2', pg_temp.fim(f));

  -- s3
  nomes_ruins := array[
    '999999999/' || sha || '.jpg',                    -- texto que não existe
    '0' || tx || '/' || sha || '.jpg',                -- zero à esquerda
    '1234567890123456789012/' || sha || '.jpg',       -- número que não cabe
    tx || '/' || repeat('a', 63) || '.jpg',           -- sha256 curto
    tx || '/' || repeat('a', 65) || '.jpg',           -- sha256 longo
    tx || '/' || repeat('A', 64) || '.jpg',           -- sha256 em maiúscula
    tx || '/' || repeat('g', 64) || '.jpg',           -- não é hexadecimal
    tx || '/' || sha || '.svg',
    tx || '/' || sha || '.jpeg',
    tx || '/' || sha || '.JPG',
    tx || '/' || sha,
    tx || '/' || sha || '.jpg.svg',
    tx || '/pasta/' || sha || '.jpg',
    sha || '.jpg',
    '/' || tx || '/' || sha || '.jpg',
    tx || '/' || sha || '.jpg' || E'\n',
    ' ' || tx || '/' || sha || '.jpg',
    tx || '/' || sha || '.jpg ',
    tx || '//' || sha || '.jpg',
    '-' || tx || '/' || sha || '.jpg'];
  f := '';
  foreach c in array nomes_ruins loop
    f := f || pg_temp.eh('nome ' || left(replace(c, sha, '<sha>'), 40), pg_temp.faz(pg_temp.inc(b, c), 'authenticated', u_m1), 'ERRO 42501');
  end loop;
  f := f || pg_temp.eh('nome nulo', pg_temp.faz(format('insert into storage.objects (bucket_id, name) values (%L, null)', b), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('nome certo em outro bucket', pg_temp.faz(pg_temp.inc(o, tx || '/' || repeat('c', 64) || '.jpg'), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('nome certo sem bucket', pg_temp.faz(format('insert into storage.objects (bucket_id, name) values (null, %L)', tx || '/' || repeat('c', 64) || '.jpg'), 'authenticated', u_m1), 'ERRO 42501');
  select count(*)::text into x from storage.objects;
  f := f || pg_temp.eh('nada a mais entrou', x, '5');
  -- o número do texto: com 2 e com 18 algarismos o nome vale; com 19, não (o formato para antes do que não cabe na conta)
  perform setval(pg_get_serial_sequence('blog.textos', 'id'), 41);
  t2 := pg_temp.imp('texto-de-dois-algarismos', '<p>Corpo de teste.</p>');
  perform setval(pg_get_serial_sequence('blog.textos', 'id'), 99999999999999999);
  t18 := pg_temp.imp('texto-de-dezoito-algarismos', '<p>Corpo de teste.</p>');
  perform setval(pg_get_serial_sequence('blog.textos', 'id'), 999999999999999999);
  t19 := pg_temp.imp('texto-de-dezenove-algarismos', '<p>Corpo de teste.</p>');
  perform setval(pg_get_serial_sequence('blog.textos', 'id'), 1000);
  f := f || pg_temp.eh('os números dos textos', concat_ws(' ', t2, length(t18::text), length(t19::text)), '42 18 19')
         || pg_temp.eh('texto de 2 algarismos', pg_temp.faz(pg_temp.inc(b, t2 || '/' || sha || '.png'), 'authenticated', u_m1), '1')
         || pg_temp.eh('texto de 18 algarismos', pg_temp.faz(pg_temp.inc(b, t18 || '/' || sha || '.png'), 'authenticated', u_m1), '1')
         || pg_temp.eh('texto de 19 algarismos', pg_temp.faz(pg_temp.inc(b, t19 || '/' || sha || '.png'), 'authenticated', u_m1), 'ERRO 42501');
  delete from storage.objects ob where ob.bucket_id = b and ob.name like any (array[t2 || '/%', t18 || '/%', t19 || '/%']);
  select count(*)::text into x from storage.objects;
  f := f || pg_temp.eh('o bucket volta aos cinco', x, '5');
  r := r || jsonb_build_object('s3', pg_temp.fim(f));

  -- s4
  q := format('bucket_id = %L and name = %L', b, tx || '/' || sha || '.jpg');
  f := pg_temp.eh('o membro muda o nome', pg_temp.faz(format('update storage.objects set name = %L where %s', tx || '/' || repeat('d', 64) || '.jpg', q), 'authenticated', u_m1), '0')
    || pg_temp.eh('o membro muda os dados', pg_temp.faz(format($q$update storage.objects set metadata = '{"mimetype":"image/svg+xml"}' where %s$q$, q), 'authenticated', u_m1), '0')
    || pg_temp.eh('o membro tira do bucket', pg_temp.faz(format('update storage.objects set bucket_id = %L where %s', o, q), 'authenticated', u_m1), '0')
    || pg_temp.eh('o membro apaga', pg_temp.faz(format('delete from storage.objects where %s', q), 'authenticated', u_m1), '0')
    || pg_temp.eh('anon apaga', pg_temp.faz(format('delete from storage.objects where %s', q), 'anon', null), '0');
  select count(*) || ' ' || count(*) filter (where ob.metadata is null) into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('os cinco seguem como entraram', x, '5 5');
  insert into storage.objects (bucket_id, name) values (o, 'pasta/alheio.txt');
  q := format('bucket_id = %L and name = %L', o, 'pasta/alheio.txt');
  f := f || pg_temp.eh('o membro lê outro bucket', pg_temp.como('select count(*) from storage.objects where ' || q, 'authenticated', u_m1), '0')
         || pg_temp.eh('o membro troca em outro bucket', pg_temp.faz($q$update storage.objects set metadata = '{}' where $q$ || q, 'authenticated', u_m1), '0')
         || pg_temp.eh('o membro apaga em outro bucket', pg_temp.faz('delete from storage.objects where ' || q, 'authenticated', u_m1), '0');
  delete from storage.objects ob where ob.bucket_id = o;
  r := r || jsonb_build_object('s4', pg_temp.fim(f));

  -- s8: só o envio direto inclui. Cada outro caminho da API que passa pela regra de incluir é recusado pela operação
  -- que a API informa: o link de envio assinado (que depois grava com a chave secreta, e com upsert, até expirar), a
  -- cópia (que traz o tipo do arquivo de origem), mover entre buckets com versão, trocar (PUT), o envio em partes e
  -- o envio pelo protocolo S3. Os nomes são os do código público da API do Storage
  c := tx || '/' || repeat('9', 64) || '.jpg';
  f := '';
  foreach q in array array['storage.object.sign_upload_url', 'storage.object.copy', 'storage.s3.object.copy', 'storage.s3.upload.part_copy',
                           'storage.object.move', 'storage.object.upload_update', 'storage.object.upload_signed', 'storage.s3.upload',
                           'storage.s3.upload.create_multipart', 'storage.s3.upload.part', 'storage.s3.upload.complete_multipart',
                           'storage.s3.upload.abort_multipart', 'storage.tus.upload.create', 'storage.tus.upload.part',
                           'storage.tus.upload.create_signed', '', 'upload', 'storage.upload',
                           'storage.object.uploads', 'storage.object.upload ', E'storage.object.upload\n', 'xstorage.object.upload',
                           'storage.s3.object.upload', 'STORAGE.OBJECT.UPLOAD', 'storage.storage.object.upload'] loop
    perform pg_temp.operacao(q);
    f := f || pg_temp.eh('operação "' || q || '"', pg_temp.faz(pg_temp.inc(b, c), 'authenticated', u_m1), 'ERRO 42501')
           || pg_temp.eh('operação "' || q || '", com upsert', pg_temp.faz(pg_temp.inc_por_cima(b, c), 'authenticated', u_m1), 'ERRO 42501');
  end loop;
  perform pg_temp.operacao(null);
  f := f || pg_temp.eh('sem operação informada', pg_temp.faz(pg_temp.inc(b, c), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('a função da regra, sem operação', pg_temp.m1(format('select blog.pode_incluir_imagem(%L)', c)), 'false');
  select count(*)::text into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('nada entrou', x, '5');
  perform pg_temp.operacao('object.upload');
  f := f || pg_temp.eh('o envio direto, com o nome sem prefixo', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('6', 64) || '.jpg'), 'authenticated', u_m1), '1');
  perform pg_temp.operacao(direto);
  -- o envio direto com upsert: em nome novo é uma inclusão; em nome que já existe é uma troca, e é recusado
  f := f || pg_temp.eh('o envio direto', pg_temp.faz(pg_temp.inc(b, c), 'authenticated', u_m1), '1')
         || pg_temp.eh('o envio direto com upsert, nome novo', pg_temp.faz(pg_temp.inc_por_cima(b, tx || '/' || repeat('8', 64) || '.jpg'), 'authenticated', u_m1), '1')
         || pg_temp.eh('o envio direto com upsert, nome que já existe', pg_temp.faz(pg_temp.inc_por_cima(b, c), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('o envio direto, nome que já existe', pg_temp.faz(pg_temp.inc(b, c), 'authenticated', u_m1), 'ERRO 23505');
  delete from storage.objects ob where ob.bucket_id = b
     and ob.name in (c, tx || '/' || repeat('8', 64) || '.jpg', tx || '/' || repeat('6', 64) || '.jpg');
  select count(*) || ' ' || count(*) filter (where ob.metadata is null) into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('o bucket volta aos cinco', x, '5 5');
  r := r || jsonb_build_object('s8', pg_temp.fim(f));

  -- s5: o pior caso, com uma regra de outro módulo que libera tudo em todo o storage.objects
  create policy outro_modulo_libera_tudo on storage.objects for all to anon, authenticated using (true) with check (true);
  f := '';
  for i in 1 .. 3 loop
    papel := (array['anon', 'authenticated', 'authenticated'])[i];
    c := 'pasta/arquivo-' || i || '.txt';
    f := f || pg_temp.eh(format('outro bucket, caso %s: incluir', i), pg_temp.faz(pg_temp.inc(o, c), papel, (array[null, u_fora, u_m1])[i]), '1')
           || pg_temp.eh(format('outro bucket, caso %s: ler', i), pg_temp.como(format('select count(*) from storage.objects where bucket_id = %L and name = %L', o, c), papel, (array[null, u_fora, u_m1])[i]), '1')
           || pg_temp.eh(format('outro bucket, caso %s: trocar', i), pg_temp.faz(format($q$update storage.objects set metadata = '{}' where bucket_id = %L and name = %L$q$, o, c), papel, (array[null, u_fora, u_m1])[i]), '1')
           || pg_temp.eh(format('outro bucket, caso %s: apagar', i), pg_temp.faz(format('delete from storage.objects where bucket_id = %L and name = %L', o, c), papel, (array[null, u_fora, u_m1])[i]), '1');
  end loop;
  q := format('select count(*) from storage.objects where bucket_id = %L', b);
  c := format('bucket_id = %L and name = %L', b, tx || '/' || sha || '.jpg');
  f := f || pg_temp.eh('anon lê o blog-imagens', pg_temp.como(q, 'anon', null), '0')
         || pg_temp.eh('anon inclui', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('e', 64) || '.jpg'), 'anon', null), 'ERRO 42501')
         || pg_temp.eh('anon troca', pg_temp.faz(format($q$update storage.objects set metadata = '{}' where %s$q$, c), 'anon', null), '0')
         || pg_temp.eh('anon apaga', pg_temp.faz(format('delete from storage.objects where %s', c), 'anon', null), '0')
         || pg_temp.eh('a conta de fora lê', pg_temp.como(q, 'authenticated', u_fora), '0')
         || pg_temp.eh('a conta de fora inclui', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('e', 64) || '.jpg'), 'authenticated', u_fora), 'ERRO 42501')
         || pg_temp.eh('a conta por senha lê', pg_temp.como(q, 'authenticated', u_senha), '0')
         || pg_temp.eh('o membro lê', pg_temp.como(q, 'authenticated', u_m1), '5')
         || pg_temp.eh('o membro inclui com nome errado', pg_temp.faz(pg_temp.inc(b, tx || '/' || sha || '.svg'), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('o membro inclui em texto que não existe', pg_temp.faz(pg_temp.inc(b, '999999999/' || sha || '.jpg'), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('o membro muda o nome', pg_temp.faz(format('update storage.objects set name = %L where %s', tx || '/' || repeat('d', 64) || '.jpg', c), 'authenticated', u_m1), '0')
         || pg_temp.eh('o membro muda os dados', pg_temp.faz(format($q$update storage.objects set metadata = '{}' where %s$q$, c), 'authenticated', u_m1), '0')
         || pg_temp.eh('o membro tira do bucket', pg_temp.faz(format('update storage.objects set bucket_id = %L where %s', o, c), 'authenticated', u_m1), '0')
         || pg_temp.eh('o membro apaga', pg_temp.faz(format('delete from storage.objects where %s', c), 'authenticated', u_m1), '0');
  -- objeto sem bucket não é do blog-imagens: as restritivas não podem alcançá-lo
  insert into storage.objects (bucket_id, name) values (null, 'sem-bucket.txt');
  q := $q$select count(*) from storage.objects where bucket_id is null$q$;
  f := f || pg_temp.eh('a conta de fora lê objeto sem bucket', pg_temp.como(q, 'authenticated', u_fora), '1')
         || pg_temp.eh('a conta de fora inclui objeto sem bucket', pg_temp.faz($q$insert into storage.objects (bucket_id, name) values (null, 'sem-bucket-2.txt')$q$, 'authenticated', u_fora), '1')
         || pg_temp.eh('anon lê objeto sem bucket', pg_temp.como(q, 'anon', null), '2');
  delete from storage.objects ob where ob.bucket_id is null;
  -- a cópia, com a regra larga: quem recusa é a restritiva de incluir
  perform pg_temp.operacao('storage.object.copy');
  f := f || pg_temp.eh('o membro copia para dentro', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('7', 64) || '.jpg'), 'authenticated', u_m1), 'ERRO 42501');
  perform pg_temp.operacao(direto);
  -- um objeto do outro bucket não entra no blog-imagens por troca, nem com o nome certo
  perform pg_temp.faz(pg_temp.inc(o, 'pasta/de-fora.txt'), 'authenticated', u_m1);
  f := f || pg_temp.eh('o membro traz objeto de fora para dentro',
                       pg_temp.faz(format('update storage.objects set bucket_id = %L, name = %L where bucket_id = %L and name = %L',
                                          b, tx || '/' || repeat('f', 64) || '.jpg', o, 'pasta/de-fora.txt'), 'authenticated', u_m1), 'ERRO 42501')
         || pg_temp.eh('o membro inclui com o nome certo', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('e', 64) || '.jpg'), 'authenticated', u_m1), '1');
  select count(*) || ' ' || count(*) filter (where ob.metadata is null) into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('o bucket depois do pior caso', x, '6 6');
  drop policy outro_modulo_libera_tudo on storage.objects;
  r := r || jsonb_build_object('s5', pg_temp.fim(f));

  -- s9: o cadastro do bucket, com uma regra de outro módulo que libera tudo em storage.buckets. Bucket público é servido
  -- sem regra nenhuma: se alguém pudesse mudar o cadastro, as regras do storage.objects deixariam de valer
  select concat_ws('|', bk.id, bk.name, bk.public::text, bk.file_size_limit, array_to_string(bk.allowed_mime_types, ',')) into cadastro
    from storage.buckets bk where bk.id = b;
  f := pg_temp.eh('sem regra larga, o membro muda o cadastro', pg_temp.faz(format('update storage.buckets set public = true where id = %L', b), 'authenticated', u_m1), '0');
  create policy outro_modulo_libera_buckets on storage.buckets for all to anon, authenticated using (true) with check (true);
  for i in 1 .. 3 loop
    papel := (array['anon', 'authenticated', 'authenticated'])[i];
    insert into storage.buckets (id, name) values ('de-teste-' || i, 'de-teste-' || i);
    f := f || pg_temp.eh(format('cadastro, caso %s: tornar público', i), pg_temp.faz(format('update storage.buckets set public = true where id = %L', b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: tirar o limite', i), pg_temp.faz(format('update storage.buckets set file_size_limit = null where id = %L', b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: tirar a lista de tipos', i), pg_temp.faz(format('update storage.buckets set allowed_mime_types = null where id = %L', b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: aceitar SVG', i), pg_temp.faz(format($q$update storage.buckets set allowed_mime_types = array_append(allowed_mime_types, 'image/svg+xml') where id = %L$q$, b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: mudar o nome', i), pg_temp.faz(format($q$update storage.buckets set name = 'outro-nome' where id = %L$q$, b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: apagar', i), pg_temp.faz(format('delete from storage.buckets where id = %L', b), papel, (array[null, u_fora, u_m1])[i]), '0')
           || pg_temp.eh(format('cadastro, caso %s: outro bucket muda', i), pg_temp.faz(format('update storage.buckets set public = not public where id = %L', o), papel, (array[null, u_fora, u_m1])[i]), '1')
           || pg_temp.eh(format('cadastro, caso %s: outro bucket é apagado', i), pg_temp.faz(format('delete from storage.buckets where id = %L', 'de-teste-' || i), papel, (array[null, u_fora, u_m1])[i]), '1');
  end loop;
  select concat_ws('|', bk.id, bk.name, bk.public::text, bk.file_size_limit, array_to_string(bk.allowed_mime_types, ',')) into x
    from storage.buckets bk where bk.id = b;
  f := f || pg_temp.eh('o cadastro segue como nasceu', x, cadastro)
         || pg_temp.eh('o cadastro que nasceu', cadastro, 'blog-imagens|blog-imagens|false|5242880|image/jpeg,image/png,image/webp,image/avif,image/gif');
  drop policy outro_modulo_libera_buckets on storage.buckets;
  update storage.buckets set public = false where id = o;
  r := r || jsonb_build_object('s9', pg_temp.fim(f));

  -- s6
  q := format('select blog.pode_incluir_imagem(%L)', tx || '/' || repeat('c', 64) || '.png');
  f := pg_temp.eh('o membro lê', pg_temp.m1('select blog.pode_ler_imagem()'), 'true')
    || pg_temp.eh('o membro inclui', pg_temp.m1(q), 'true')
    || pg_temp.eh('o membro, texto que não existe', pg_temp.m1(format('select blog.pode_incluir_imagem(%L)', '999999999/' || sha || '.png')), 'false')
    || pg_temp.eh('o membro, nome nulo', pg_temp.m1('select blog.pode_incluir_imagem(null)'), 'false');
  for i in 1 .. 3 loop
    f := f || pg_temp.eh(format('a conta %s lê', i), pg_temp.como('select blog.pode_ler_imagem()', 'authenticated', contas[i]), 'false')
           || pg_temp.eh(format('a conta %s inclui', i), pg_temp.como(q, 'authenticated', contas[i]), 'false');
  end loop;
  f := f || pg_temp.eh('anon chama', pg_temp.como('select blog.pode_ler_imagem()', 'anon', null), 'ERRO 42501')
         || pg_temp.eh('service_role chama', pg_temp.como(q, 'service_role', null), 'ERRO 42501');
  r := r || jsonb_build_object('s6', pg_temp.fim(f));

  -- s7: as regras que abrem, sem as restritivas (o "if exists" é para o mutante que tira uma delas morrer no s5, e não aqui)
  delete from storage.objects ob where ob.bucket_id = o;
  drop policy if exists blog_imagens_so_o_time_le on storage.objects;
  drop policy if exists blog_imagens_so_nome_certo on storage.objects;
  drop policy if exists blog_imagens_nao_troca on storage.objects;
  drop policy if exists blog_imagens_nao_apaga on storage.objects;
  drop policy if exists blog_imagens_fechado_para_anon on storage.objects;
  q := format('select count(*) from storage.objects where bucket_id = %L', b);
  c := format('bucket_id = %L and name = %L', b, tx || '/' || sha || '.jpg');
  f := pg_temp.eh('o membro lê', pg_temp.como(q, 'authenticated', u_m1), '6')
    || pg_temp.eh('o membro inclui', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('1', 64) || '.webp'), 'authenticated', u_m2), '1')
    || pg_temp.eh('o membro inclui com nome errado', pg_temp.faz(pg_temp.inc(b, tx || '/' || sha || '.svg'), 'authenticated', u_m1), 'ERRO 42501')
    || pg_temp.eh('o membro inclui em texto que não existe', pg_temp.faz(pg_temp.inc(b, '999999999/' || sha || '.jpg'), 'authenticated', u_m1), 'ERRO 42501')
    || pg_temp.eh('o membro inclui em outro bucket', pg_temp.faz(pg_temp.inc(o, tx || '/' || repeat('2', 64) || '.jpg'), 'authenticated', u_m1), 'ERRO 42501')
    || pg_temp.eh('o membro troca', pg_temp.faz(format($q$update storage.objects set metadata = '{}' where %s$q$, c), 'authenticated', u_m1), '0')
    || pg_temp.eh('o membro apaga', pg_temp.faz(format('delete from storage.objects where %s', c), 'authenticated', u_m1), '0');
  for i in 1 .. 3 loop
    f := f || pg_temp.eh(format('a conta %s lê', i), pg_temp.como(q, 'authenticated', contas[i]), '0')
           || pg_temp.eh(format('a conta %s inclui', i), pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('3', 64) || '.jpg'), 'authenticated', contas[i]), 'ERRO 42501');
  end loop;
  f := f || pg_temp.eh('anon lê', pg_temp.como(q, 'anon', null), '0')
         || pg_temp.eh('anon inclui', pg_temp.faz(pg_temp.inc(b, tx || '/' || repeat('3', 64) || '.jpg'), 'anon', null), 'ERRO 42501')
         || pg_temp.eh('anon apaga', pg_temp.faz(format('delete from storage.objects where %s', c), 'anon', null), '0');
  select count(*) || ' ' || count(*) filter (where ob.metadata is null) || ' ' || (select count(*) from storage.objects k where k.bucket_id is distinct from b)
    into x from storage.objects ob where ob.bucket_id = b;
  f := f || pg_temp.eh('o bucket no fim', x, '7 7 0');
  r := r || jsonb_build_object('s7', pg_temp.fim(f));

  -- i1
  f := pg_temp.eh('antes da primeira gravação', pg_temp.m1('select blog.ler_indice_do_site()'), '<nulo>');
  foreach c in array array['null', '[]', '"texto"', '7', '{}', '{"rotas":["/a/"]}', '{"posts":[{"slug":"a"}]}', '{"rotas":[],"posts":[{"slug":"a"}]}',
                           '{"rotas":["/a/"],"posts":[]}', '{"rotas":{"a":1},"posts":[{"slug":"a"}]}', '{"rotas":["/a/"],"posts":"texto"}',
                           '{"rotas":null,"posts":[{"slug":"a"}]}', '{"Rotas":["/a/"],"Posts":[{"slug":"a"}]}',
                           -- a forma que a checagem da tela não entende: rota que não é texto e post sem slug, em qualquer posição
                           '{"rotas":[{"caminho":"/a/"}],"posts":[{"slug":"a"}]}', '{"rotas":["/a/",7],"posts":[{"slug":"a"}]}',
                           '{"rotas":["/a/",null],"posts":[{"slug":"a"}]}', '{"rotas":[["/a/"]],"posts":[{"slug":"a"}]}',
                           '{"rotas":["/a/"],"posts":[{"endereco":"a"}]}', '{"rotas":["/a/"],"posts":[{"slug":"a"},{"titulo":"sem slug"}]}',
                           '{"rotas":["/a/"],"posts":["a"]}', '{"rotas":["/a/"],"posts":[{"slug":"a"},7]}', '{"rotas":["/a/"],"posts":[{"slug":7}]}',
                           '{"rotas":["/a/"],"posts":[{"slug":null}]}', '{"rotas":["/a/"],"posts":[{"slug":""}]}',
                           '{"rotas":["/a/"],"posts":[{"Slug":"a"}]}', '{"rotas":["/a/"],"posts":[["slug"]]}'] loop
    f := f || pg_temp.eh('índice ' || c, pg_temp.robo(format(gravar, c, commit_a)), 'ERRO 22023');
  end loop;
  f := f || pg_temp.eh('índice nulo', pg_temp.robo(format('select blog_publicacao.gravar_indice_do_site(null, %L)', commit_a)), 'ERRO 22023');
  foreach c in array array['abc', repeat('A', 40), repeat('a', 39), repeat('a', 41), repeat('g', 40), repeat('a', 40) || E'\n', ''] loop
    f := f || pg_temp.eh('commit de ' || length(c) || ' caracteres', pg_temp.robo(format(gravar, ind_a, c)), 'ERRO 22023');
  end loop;
  f := f || pg_temp.eh('commit nulo', pg_temp.robo(format('select blog_publicacao.gravar_indice_do_site(%L::jsonb, null)', ind_a)), 'ERRO 22023');
  select count(*) || ' ' || (select count(*) from blog.registro g where g.acao = 'indice_gravado') into x from blog.indice_do_site;
  f := f || pg_temp.eh('nada foi gravado', x, '0 0');
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_a, commit_a)));
  select string_agg(k, ',' order by k) into x from jsonb_object_keys(j) k;
  f := f || pg_temp.eh('o que a gravação devolve', x, 'commit,gravado_em,mudou')
         || pg_temp.eh('a primeira gravação', concat_ws('|', j ->> 'commit', j ->> 'mudou'), commit_a || '|true');
  hora1 := j ->> 'gravado_em';
  j := pg_temp.js(pg_temp.m1('select blog.ler_indice_do_site()'));
  select string_agg(k, ',' order by k) into x from jsonb_object_keys(j) k;
  f := f || pg_temp.eh('o que a leitura devolve', x, 'commit,gravado_em,indice')
         || pg_temp.eh('a leitura', concat_ws('|', j ->> 'commit', (j -> 'indice' = ind_a::jsonb)::text, ((j ->> 'gravado_em')::timestamptz = hora1::timestamptz)::text), commit_a || '|true|true');
  r := r || jsonb_build_object('i1', pg_temp.fim(f));

  -- i2
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_a, commit_a)));
  select count(*)::text into x from blog.registro g where g.acao = 'indice_gravado';
  f := pg_temp.eh('o mesmo índice do mesmo commit', concat_ws('|', j ->> 'commit', j ->> 'mudou', ((j ->> 'gravado_em')::timestamptz = hora1::timestamptz)::text, x), commit_a || '|false|true|1');
  -- o mesmo conteúdo com as chaves em outra ordem e outro espaçamento é o mesmo índice
  j := pg_temp.js(pg_temp.robo(format(gravar, '{ "redirecionados": {}, "posts": [{"titulo":"Texto de teste","slug":"texto-de-teste"}], "rotas": ["/blog/texto-de-teste/"] }', commit_a)));
  f := f || pg_temp.eh('o mesmo índice escrito de outro jeito', j ->> 'mudou', 'false');
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_a, commit_b)));
  f := f || pg_temp.eh('o mesmo índice de outro commit', concat_ws('|', j ->> 'commit', j ->> 'mudou', ((j ->> 'gravado_em')::timestamptz > hora1::timestamptz)::text), commit_b || '|true|true');
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_b, commit_b)));
  f := f || pg_temp.eh('outro índice do mesmo commit', j ->> 'mudou', 'true');
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_a, repeat('c', 64))));
  f := f || pg_temp.eh('commit de 64 caracteres', j ->> 'mudou', 'true');
  j := pg_temp.js(pg_temp.robo(format(gravar, ind_b, commit_b)));
  select count(*) || ' ' || (select count(*) from blog.registro g where g.acao = 'indice_gravado') into x from blog.indice_do_site;
  f := f || pg_temp.eh('uma linha, e uma no registro por troca', x, '1 5');
  j := pg_temp.js(pg_temp.m1('select blog.ler_indice_do_site()'));
  f := f || pg_temp.eh('a leitura mostra o último', concat_ws('|', j ->> 'commit', (j -> 'indice' = ind_b::jsonb)::text), commit_b || '|true');
  select concat_ws('|', g.por, g.usuario, g.email, g.texto_id, (select string_agg(k, ',' order by k) from jsonb_object_keys(g.detalhe) k),
                   g.detalhe ->> 'commit', g.detalhe ->> 'rotas', g.detalhe ->> 'posts', g.detalhe ->> 'bytes') into x
    from blog.registro g where g.acao = 'indice_gravado' order by g.id desc limit 1;
  f := f || pg_temp.eh('o registro, só com números', x, concat_ws('|', 'robo', 'bytes,commit,posts,rotas', commit_b, 3, 2, octet_length(ind_b::jsonb::text)));
  j := pg_temp.js(pg_temp.m1('select blog.listar_registro(null, 1)'));
  f := f || pg_temp.eh('a tela vê a gravação no registro', concat_ws('|', j -> 0 ->> 'acao', j -> 0 ->> 'por'), 'indice_gravado|robo');
  -- o limite de 3 MB: em bytes, no byte exato
  base := octet_length(pg_temp.do_tamanho('')::text);
  j := pg_temp.js(pg_temp.robo(format(gravar, pg_temp.do_tamanho(repeat('a', 3145728 - base))::text, commit_a)));
  select octet_length(ix.indice::text)::text into y from blog.indice_do_site ix;
  f := f || pg_temp.eh('índice de 3 MB exatos', concat_ws('|', j ->> 'mudou', y), 'true|3145728')
         || pg_temp.eh('um byte a mais', pg_temp.robo(format(gravar, pg_temp.do_tamanho(repeat('a', 3145729 - base))::text, commit_a)), 'ERRO 22023')
         || pg_temp.eh('menos caracteres, mais bytes', pg_temp.robo(format(gravar, pg_temp.do_tamanho(repeat('á', 1600000))::text, commit_a)), 'ERRO 22023')
         || pg_temp.eh('os mesmos caracteres sem acento cabem', pg_temp.js(pg_temp.robo(format(gravar, pg_temp.do_tamanho(repeat('a', 1600000))::text, commit_a))) ->> 'mudou', 'true');
  -- a tabela, por conta própria
  f := f || pg_temp.eh('segunda linha', pg_temp.dono($q$insert into blog.indice_do_site (unica, indice, commit) values (false, '{"rotas":["/a/"],"posts":[{"slug":"a"}]}', repeat('a', 40))$q$), 'ERRO 23514')
         || pg_temp.eh('a mesma linha de novo', pg_temp.dono($q$insert into blog.indice_do_site (indice, commit) values ('{"rotas":["/a/"],"posts":[{"slug":"a"}]}', repeat('a', 40))$q$), 'ERRO 23505')
         || pg_temp.eh('índice fora da forma na tabela', pg_temp.dono($q$update blog.indice_do_site set indice = '{"rotas":["/a/"]}'$q$), 'ERRO 23514')
         || pg_temp.eh('post sem slug na tabela', pg_temp.dono($q$update blog.indice_do_site set indice = '{"rotas":["/a/"],"posts":[{"endereco":"a"}]}'$q$), 'ERRO 23514')
         || pg_temp.eh('o mínimo passa na tabela', pg_temp.dono(format('update blog.indice_do_site set indice = %L', minimo)), 'feito')
         || pg_temp.eh('commit fora do formato na tabela', pg_temp.dono($q$update blog.indice_do_site set commit = 'abc'$q$), 'ERRO 23514');
  r := r || jsonb_build_object('i2', pg_temp.fim(f));

  -- b1
  perform pg_temp.imp('busca-um', '<p>Assessoria de IMPRENSA para a árvore.</p>', '2025-03-10', '10:00');
  perform pg_temp.imp('busca-dois', '<p>A imprensa 100% dedicada.</p>', '2025-05-01');
  perform pg_temp.imp('busca-tres', '<p>Texto com a_c dentro.</p>', '2025-04-01');
  perform pg_temp.imp('busca-cinco', '<p>Texto com abc dentro, 100 por cento.</p>', '2025-04-02');
  t4 := pg_temp.imp('busca-quatro', '<p>Antes da mudança.</p>', '2025-06-01');
  x := pg_temp.rascunho(t4, '<p>Depois: imprensa nova.</p>');
  select (t.versao_atual_id <> t.versao_no_ar_id)::text into y from blog.textos t where t.id = t4;
  f := pg_temp.eh('o texto no ar tem mudança não publicada', y, 'true');
  -- o número do texto e o da versão no ar são diferentes: a busca não pode devolver um pelo outro
  select (t.id <> t.versao_no_ar_id)::text into y from blog.textos t where t.id = t4;
  f := f || pg_temp.eh('o número do texto não é o da versão', y, 'true');
  -- um rascunho que nunca foi ao ar, com o termo no corpo
  tr := pg_temp.m1($q$select blog.salvar_ficha(null, '{"tipo_texto":"noticia_da_casa","natureza":"novo","angulo":"Ângulo inventado","prova":"Prova inventada"}')$q$)::bigint;
  tr := (pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', tr))) ->> 'texto')::bigint;
  x := pg_temp.rascunho(tr, '<p>Rascunho que fala de imprensa.</p>');
  select t.situacao || ' ' || (select v.corpo from blog.versoes v where v.id = t.versao_atual_id) into y from blog.textos t where t.id = tr;
  f := f || pg_temp.eh('o rascunho existe', y, 'rascunho <p>Rascunho que fala de imprensa.</p>');
  f := f || pg_temp.eh('minúscula', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('imprensa')$q$)), 'busca-dois,busca-um')
         || pg_temp.eh('maiúscula', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('IMPRENSA')$q$)), 'busca-dois,busca-um')
         || pg_temp.eh('acento em maiúscula', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ÁRVORE')$q$)), 'busca-um')
         || pg_temp.eh('o % é só um caractere', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('100%')$q$)), 'busca-dois')
         || pg_temp.eh('o _ é só um caractere', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('a_c')$q$)), 'busca-tres')
         || pg_temp.eh('a barra invertida é só um caractere', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('a\_c')$q$)), '')
         || pg_temp.eh('o espaço conta', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar(' abc ')$q$)), 'busca-cinco')
         || pg_temp.eh('o espaço do fim conta', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('abc  ')$q$)), '')
         || pg_temp.eh('o espaço do começo conta', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('  abc')$q$)), '')
         || pg_temp.eh('dois espaços não são um', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('abc  dentro')$q$)), '')
         || pg_temp.eh('o que está no ar, e não a mudança', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('antes da mudança')$q$)), 'busca-quatro')
         || pg_temp.eh('a mudança não publicada não entra', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('imprensa nova')$q$)), '')
         || pg_temp.eh('o rascunho não entra', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('rascunho que fala')$q$)), '')
         || pg_temp.eh('o título não entra na busca', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('Texto busca-um')$q$)), '')
         || pg_temp.eh('nada achado', pg_temp.m1($q$select blog.buscar_no_ar('termo que não existe')$q$), '[]');
  j := pg_temp.js(pg_temp.m1($q$select blog.buscar_no_ar('antes da mudança')$q$));
  select string_agg(k, ',' order by k) into x from jsonb_object_keys(j -> 0) k;
  f := f || pg_temp.eh('os campos', x, 'corpo,endereco,id,titulo')
         || pg_temp.eh('os valores', concat_ws('|', j -> 0 ->> 'id', j -> 0 ->> 'endereco', j -> 0 ->> 'titulo', j -> 0 ->> 'corpo', jsonb_array_length(j)),
                       concat_ws('|', t4, 'busca-quatro', 'Texto busca-quatro', '<p>Antes da mudança.</p>', 1));
  -- a ordem: a data, depois a hora (sem hora por último), depois o mais novo no banco
  perform pg_temp.imp('ordem-b', '<p>ordem-de-teste</p>', '2025-07-01', '09:00');
  perform pg_temp.imp('ordem-a', '<p>ordem-de-teste</p>', '2025-07-01', '15:30');
  perform pg_temp.imp('ordem-c', '<p>ordem-de-teste</p>', '2025-07-01');
  perform pg_temp.imp('ordem-d', '<p>ordem-de-teste</p>', '2025-07-01', '09:00');
  perform pg_temp.imp('ordem-e', '<p>ordem-de-teste</p>', '2025-07-02');
  -- publicado antes de todos e atualizado depois de todos: vale a data de publicação
  perform pg_temp.imp('ordem-f', '<p>ordem-de-teste</p>', '2025-06-30', '23:59', '2025-07-05');
  f := f || pg_temp.eh('a ordem', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ordem-de-teste')$q$)), 'ordem-e,ordem-a,ordem-d,ordem-b,ordem-c,ordem-f')
         || pg_temp.eh('limite 2', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ordem-de-teste', 2)$q$)), 'ordem-e,ordem-a')
         -- o corte cai entre dois textos da mesma data e hora: fica o mais novo no banco
         || pg_temp.eh('limite 3, com empate no corte', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ordem-de-teste', 3)$q$)), 'ordem-e,ordem-a,ordem-d')
         || pg_temp.eh('limite 0 vira 1', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ordem-de-teste', 0)$q$)), 'ordem-e')
         || pg_temp.eh('limite negativo vira 1', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ordem-de-teste', -5)$q$)), 'ordem-e');
  for i in 1 .. 101 loop
    perform pg_temp.imp('lote-' || i, '<p>lote-de-teste</p>', '2024-01-01');
  end loop;
  -- 101 textos iguais na data, sem hora: o corte fica com os de número maior, e não só com a quantidade certa
  select string_agg('lote-' || g, ',' order by g desc) into x from generate_series(62, 101) g;
  select string_agg('lote-' || g, ',' order by g desc) into y from generate_series(2, 101) g;
  f := f || pg_temp.eh('quais ficam sem limite', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste')$q$)), x)
         || pg_temp.eh('quais ficam com limite 100', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste', 100)$q$)), y)
         || pg_temp.eh('quais ficam com limite 1', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste', 1)$q$)), 'lote-101');
  f := f || pg_temp.eh('sem limite, 40', jsonb_array_length(pg_temp.js(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste')$q$)))::text, '40')
         || pg_temp.eh('limite nulo, 40', jsonb_array_length(pg_temp.js(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste', null)$q$)))::text, '40')
         || pg_temp.eh('limite 100', jsonb_array_length(pg_temp.js(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste', 100)$q$)))::text, '100')
         || pg_temp.eh('limite 500 vira 100', jsonb_array_length(pg_temp.js(pg_temp.m1($q$select blog.buscar_no_ar('lote-de-teste', 500)$q$)))::text, '100')
         || pg_temp.eh('termo nulo', pg_temp.m1('select blog.buscar_no_ar(null)'), 'ERRO 22023')
         || pg_temp.eh('termo de 2', pg_temp.m1($q$select blog.buscar_no_ar('ab')$q$), 'ERRO 22023')
         || pg_temp.eh('termo vazio', pg_temp.m1($q$select blog.buscar_no_ar('')$q$), 'ERRO 22023')
         || pg_temp.eh('termo de 201', pg_temp.m1(format('select blog.buscar_no_ar(%L)', repeat('a', 201))), 'ERRO 22023')
         || pg_temp.eh('termo de 200', pg_temp.m1(format('select blog.buscar_no_ar(%L)', repeat('a', 200))), '[]')
         || pg_temp.eh('termo de 3', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('abc')$q$)), 'busca-cinco')
         -- o tamanho do termo é em caracteres, e não em bytes: letra com acento conta uma vez
         || pg_temp.eh('termo de 2 com acento', pg_temp.m1($q$select blog.buscar_no_ar('áé')$q$), 'ERRO 22023')
         || pg_temp.eh('termo de 3 com acento', pg_temp.achados(pg_temp.m1($q$select blog.buscar_no_ar('ÁRV')$q$)), 'busca-um')
         || pg_temp.eh('termo de 200 com acento', pg_temp.m1(format('select blog.buscar_no_ar(%L)', repeat('á', 200))), '[]')
         || pg_temp.eh('termo de 201 com acento', pg_temp.m1(format('select blog.buscar_no_ar(%L)', repeat('á', 201))), 'ERRO 22023');
  r := r || jsonb_build_object('b1', pg_temp.fim(f));

  raise notice 'VERIFICACOES %', current_setting('ensaio.verificacoes', true);
  raise exception 'ENSAIO saas_blog_2: %', r;
end;
$t$;
