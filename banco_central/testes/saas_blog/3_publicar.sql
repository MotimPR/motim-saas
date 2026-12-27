-- Ensaio da migração saas_blog_3_publicar (MOT-584): o que o robô da publicação usa.
-- Roda depois das funções de apoio do 1_textos_fichas_e_publicacao.sql (o ensaio_3.py junta os dois), numa sessão só; o
-- raise do fim desfaz tudo e devolve o resultado de cada caso. Todo dado é inventado para o teste.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   a1 funções novas: as 2 da tela só para authenticated, as 4 do robô só para blog_publicador; nada para public
--   a2 a configuração das funções do módulo e a tabela nova, com RLS forçada e sem privilégio
--   a3 conta de fora e service_role não executam as da tela; o membro não executa as do robô; o robô não lê a tabela
--   i1 preparar_publicacao: nada a fazer sem pedido; com pedido, a imagem sem link; com link válido, não pede de novo
--   i2 guardar_links_de_imagem: só o caminho do objeto da própria imagem, de texto com pedido na fila; outro servidor,
--      outro objeto, sem assinatura, imagem removida, pedido já pego e formato errado não entram; o robô recebe o link, e
--      o vencido não
--   p1 pegar_proximo segue a ordem da fila e devolve nulo com ela vazia
--   p2 pegar devolve o que a checagem precisa: tipo, relação comercial, OK de autoria e números com a fonte
--   p3 o pedido só para levar link: se o link deixa de valer na fila, fecha como nada_a_publicar; se vale, a data não anda
--   p4 texto marcado, ou origem marcada: o pedido fecha como conferir
--   p5 pedido de publicar um texto que o acerto já pôs no ar: igual, fecha como nada_a_publicar, com o motivo certo;
--      mudado, segue sem pedir outro link de entrada
--   c1 cancelar com a publicação em andamento marca o texto e as origens; na fila, nenhum
--   s1 acertar: só o sha mudou; o mesmo conteúdo não abre versão, e a marca sai
--   s2 acertar: o arquivo mexido no repositório vira versão nova no ar; o rascunho aberto fica, atrasado
--   s3 acertar: o pedido que gravou e caiu (texto novo): o texto entra no ar com a versão do pedido, a ficha fecha, e a
--      origem recebe a troca com o link aplicado
--   s4 acertar: arquivo de fora no endereço de um rascunho não muda nada; texto que o banco não tinha entra; o rascunho
--      marcado que não chegou ao site perde a marca, e fora desse caso faltar o arquivo é erro
--   s5 acertar recusa texto sendo publicado (MB072), campo desconhecido, sha e data errados, e campo fora do formato
--   n1 confirmar: com aviso, depois sem; uma vez só; pedido que não está no ar não confirma; o resto do pedido fechado
--      segue sem mudar (MB092)
--   e1 estado_do_banco: textos, largados, sem confirmação (com as origens), fila e commit do índice; sem título nem corpo

do $t$
declare
  r jsonb := '{}'::jsonb;
  f text; x text; j jsonb; k jsonb; papel text;
  u_m1   constant uuid := '00000000-0000-4000-8000-0000000b1001';
  u_m2   constant uuid := '00000000-0000-4000-8000-0000000b1002';
  u_fora constant uuid := '00000000-0000-4000-8000-0000000b1003';
  sha_b  constant text := repeat('b', 40);
  tok    constant text := '?token=' || repeat('Ab1-', 10);
  da_tela constant text[] := array['blog.preparar_publicacao()', 'blog.guardar_links_de_imagem(jsonb)'];
  do_robo constant text[] := array['blog_publicacao.pegar_proximo(text)', 'blog_publicacao.estado_do_banco()',
    'blog_publicacao.acertar_texto(text,jsonb,text)', 'blog_publicacao.confirmar_no_ar(bigint,text)'];
  nova text;
  o1 bigint; o2 bigint; n1 bigint; n2 bigint; lk bigint; lk2 bigint; im bigint; im2 bigint; p1 bigint; p2 bigint; v bigint; obj text; nu bigint;
begin
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_m1, 'teste-blog-um@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_m2, 'teste-blog-dois@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-blog@outro.example', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_m1, 'google', 'teste-blog-1', '{"email": "teste-blog-um@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_m2, 'google', 'teste-blog-2', '{"email": "teste-blog-dois@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-blog-3', '{"email": "teste-blog@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now());

  -- a1
  f := '';
  foreach papel in array array['anon', 'authenticated', 'service_role', 'blog_publicador'] loop
    foreach nova in array da_tela loop
      f := f || pg_temp.eh(papel || ' ' || nova, has_function_privilege(papel, nova, 'execute')::text, (papel = 'authenticated')::text);
    end loop;
    foreach nova in array do_robo loop
      f := f || pg_temp.eh(papel || ' ' || nova, has_function_privilege(papel, nova, 'execute')::text, (papel = 'blog_publicador')::text);
    end loop;
  end loop;
  select count(*)::text into x from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and a.grantee = 0;
  f := f || pg_temp.eh('grant a public', x, '0');
  r := r || jsonb_build_object('a1', pg_temp.fim(f));

  -- a2
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and not coalesce(p.proconfig @> array['search_path=pg_catalog, pg_temp'], false);
  f := pg_temp.eh('funções sem search_path', x, '0');
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and p.prosecdef <> (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('blog_publicador', p.oid, 'execute'))
     and p.proname <> 'pode_ler_imagem';
  f := f || pg_temp.eh('security definer fora do lugar', x, '0');
  select c.relrowsecurity || ' ' || c.relforcerowsecurity || ' ' || (select count(*) from aclexplode(c.relacl) a where a.grantee <> c.relowner)
    into x from pg_class c where c.oid = 'blog.imagem_links'::regclass;
  f := f || pg_temp.eh('tabela nova', x, 'true true 0');
  r := r || jsonb_build_object('a2', pg_temp.fim(f));

  -- a3
  f := '';
  foreach papel in array array['authenticated', 'service_role'] loop
    f := f || pg_temp.eh(papel || ' de fora prepara', pg_temp.como('select blog.preparar_publicacao()', papel, u_fora), 'ERRO 42501')
           || pg_temp.eh(papel || ' de fora guarda link', pg_temp.como($q$select blog.guardar_links_de_imagem('[]')$q$, papel, u_fora), 'ERRO 42501');
  end loop;
  f := f || pg_temp.eh('sem conta', pg_temp.como('select blog.preparar_publicacao()', 'authenticated', null), 'ERRO 42501')
    || pg_temp.eh('membro no estado', pg_temp.m1('select blog_publicacao.estado_do_banco()'), 'ERRO 42501')
    || pg_temp.eh('membro acerta', pg_temp.m1($q$select blog_publicacao.acertar_texto('x', '{}', '')$q$), 'ERRO 42501')
    || pg_temp.eh('membro confirma', pg_temp.m1('select blog_publicacao.confirmar_no_ar(1)'), 'ERRO 42501')
    || pg_temp.eh('robô lê os links', pg_temp.robo('select count(*) from blog.imagem_links'), 'ERRO 42501')
    || pg_temp.eh('membro lê os links', pg_temp.m1('select count(*) from blog.imagem_links'), 'ERRO 42501')
    || pg_temp.eh('robô prepara', pg_temp.robo('select blog.preparar_publicacao()'), 'ERRO 42501');
  r := r || jsonb_build_object('a3', pg_temp.fim(f));

  -- i1
  f := pg_temp.eh('nada a fazer', pg_temp.m1('select blog.preparar_publicacao()'), '{"chamar": false, "imagens": []}');
  -- cada leitura de tabela vem num comando depois da função que a muda: dentro do mesmo comando ela veria a linha de antes
  n1 := pg_temp.novo('texto-com-imagem', 'noticia_da_casa');
  im := pg_temp.n(pg_temp.m1(format('select blog.registrar_imagem(%s, %L)', n1, jsonb_build_object('caminho', '/wp-content/uploads/2026/12/foto-55555555.jpg',
        'descricao', 'Foto de teste', 'origem_tipo', 'propria', 'largura', 1200, 'altura', 630, 'bytes', 1000, 'sha256', repeat('5', 64), 'tipo_mime', 'image/jpeg')::text)));
  obj := n1 || '/' || repeat('5', 64) || '.jpg';
  f := f || pg_temp.eh('sem pedido, imagem não conta', pg_temp.m1('select blog.preparar_publicacao()'), '{"chamar": false, "imagens": []}');
  -- outra imagem, que o texto deixa de ter antes do pedido: não entra na lista do 'com pedido' nem aceita link
  im2 := pg_temp.n(pg_temp.m1(format('select blog.registrar_imagem(%s, %L)', n1, jsonb_build_object('caminho', '/wp-content/uploads/2026/12/foto-77777777.jpg',
        'descricao', 'Outra foto de teste', 'origem_tipo', 'propria', 'largura', 1200, 'altura', 630, 'bytes', 1000, 'sha256', repeat('7', 64), 'tipo_mime', 'image/jpeg')::text)));
  perform pg_temp.m1(format('select blog.remover_imagem(%s)', im2));
  select count(*)::text into x from blog.imagens i where i.id = im2 and i.removida_em is not null;
  f := f || pg_temp.eh('a outra imagem foi removida', x, '1');
  p1 := (pg_temp.js(pg_temp.pedir(n1, 'texto', '{"titulo":"Texto com imagem","corpo":"<p>Corpo um.</p>"}')) ->> 'pedido')::bigint;
  j := pg_temp.js(pg_temp.m2('select blog.preparar_publicacao()'));
  f := f || pg_temp.eh('com pedido', j::text, jsonb_build_object('chamar', true, 'imagens', jsonb_build_array(jsonb_build_object('id', im, 'objeto', obj)))::text);

  -- i2
  x := '';
  for j in select * from jsonb_array_elements(jsonb_build_array(
      '/object/sign/blog-imagens/' || n1 || '/' || repeat('6', 64) || '.jpg' || tok,
      '/object/sign/blog-imagens/' || (n1 + 1) || '/' || repeat('5', 64) || '.jpg' || tok,
      'https://outro.example/object/sign/blog-imagens/' || obj || tok,
      '/object/public/blog-imagens/' || obj || tok,
      '/object/sign/blog-imagens/' || obj)) loop
    x := x || pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)', jsonb_build_array(jsonb_build_object('id', im, 'caminho', j))::text)) || ' ';
  end loop;
  x := pg_temp.eh('caminhos que não são o da imagem', x, '0 0 0 0 0 ')
    || pg_temp.eh('assinatura com caractere estranho', pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)',
         jsonb_build_array(jsonb_build_object('id', im, 'caminho', '/object/sign/blog-imagens/' || obj || tok || '/../x'))::text)), 'ERRO 23514')
    || pg_temp.eh('formato', pg_temp.m1($q$select blog.guardar_links_de_imagem('[{"id":"um","caminho":"x"}]')$q$), 'ERRO 22023')
    || pg_temp.eh('não é lista', pg_temp.m1($q$select blog.guardar_links_de_imagem('{}')$q$), 'ERRO 22023')
    || pg_temp.eh('o certo', pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)', jsonb_build_array(jsonb_build_object('id', im, 'caminho', '/object/sign/blog-imagens/' || obj || tok))::text)), '1');
  x := x || pg_temp.eh('imagem removida', pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)', jsonb_build_array(jsonb_build_object('id', im2,
         'caminho', '/object/sign/blog-imagens/' || n1 || '/' || repeat('7', 64) || '.jpg' || tok))::text)), '0');
  f := f || pg_temp.eh('com link válido não pede de novo', pg_temp.m1('select blog.preparar_publicacao()'), '{"chamar": true, "imagens": []}');
  r := r || jsonb_build_object('i1', pg_temp.fim(f));

  -- p1, com o pedido do caso i1 e outro depois
  n2 := pg_temp.novo('segundo-da-fila', 'noticia_da_casa');
  p2 := (pg_temp.js(pg_temp.pedir(n2, 'texto', '{"titulo":"Segundo da fila","corpo":"<p>Corpo dois.</p>","autor":"autora-de-teste"}')) ->> 'pedido')::bigint;
  f := pg_temp.eh('pessoa sem OK não entra na fila', coalesce(p2::text, 'nulo'), 'nulo');
  perform pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', 'Autora de Teste', date '2026-12-01')$q$, n2));
  nu := pg_temp.n(pg_temp.m1($q$select blog.salvar_numero(null, '{"valor":"37%","o_que_mede":"Medida de teste","exemplo_de_conta":true}')$q$));
  perform pg_temp.m1(format('select blog.usar_numero(%s, %s)', nu, n2));
  p2 := (pg_temp.js(pg_temp.pedir(n2, 'texto', '{"relacao_comercial":"Relação de teste"}')) ->> 'pedido')::bigint;
  j := pg_temp.js(pg_temp.robo($q$select blog_publicacao.pegar_proximo('execucao-1')$q$));
  f := f || pg_temp.eh('primeiro da fila', j ->> 'pedido', p1::text);
  x := x || pg_temp.eh('o robô recebe o link', j -> 'imagens' -> 0 ->> 'baixar', '/object/sign/blog-imagens/' || obj || tok);
  update blog.imagem_links set expira_em = clock_timestamp() - interval '1 second';
  j := pg_temp.pegar(n1, 'execucao-1');
  x := x || pg_temp.eh('link vencido não vai', (j -> 'imagens' -> 0 -> 'baixar')::text, 'null')
    || pg_temp.eh('o pedido já saiu da fila', pg_temp.m1(format('select blog.guardar_links_de_imagem(%L)', jsonb_build_array(jsonb_build_object('id', im,
         'caminho', '/object/sign/blog-imagens/' || obj || tok))::text)), '0');
  r := r || jsonb_build_object('i2', pg_temp.fim(x));
  j := pg_temp.js(pg_temp.robo($q$select blog_publicacao.pegar_proximo('execucao-1')$q$));
  f := f || pg_temp.eh('segundo da fila', j ->> 'pedido', p2::text)
         || pg_temp.eh('fila vazia', pg_temp.robo($q$select blog_publicacao.pegar_proximo('execucao-1')$q$), '<nulo>');
  r := r || jsonb_build_object('p1', pg_temp.fim(f));

  -- p2
  k := j -> 'checagem';
  f := pg_temp.eh('tipo', k ->> 'tipo_texto', 'noticia_da_casa') || pg_temp.eh('relação', k ->> 'relacao_comercial', 'Relação de teste')
    || pg_temp.eh('relação no ar', (k -> 'relacao_no_ar')::text, 'null') || pg_temp.eh('OK de autoria', k ->> 'autor_ok', 'true')
    || pg_temp.eh('número', (k -> 'numeros' -> 0) ->> 'valor' || ' ' || ((k -> 'numeros' -> 0) ->> 'exemplo_de_conta') || ' ' || ((k -> 'numeros' -> 0) ->> 'falta'), '37% true []');
  r := r || jsonb_build_object('p2', pg_temp.fim(f));

  -- e1
  j := pg_temp.js(pg_temp.robo('select blog_publicacao.estado_do_banco()'));
  f := pg_temp.eh('largados', (select string_agg(y ->> 'pedido', ' ') from jsonb_array_elements(j -> 'publicando') y), p1 || ' ' || p2)
    || pg_temp.eh('fila', j ->> 'na_fila', '0') || pg_temp.eh('índice', (j -> 'commit_do_indice')::text, 'null')
    || pg_temp.eh('textos', jsonb_array_length(j -> 'textos')::text, '2')
    || pg_temp.eh('sem conteúdo', (j::text ~ 'Corpo|Segundo da fila|Texto com')::text, 'false');
  k := pg_temp.concluir(p1);
  k := pg_temp.concluir(p2);
  j := pg_temp.js(pg_temp.robo('select blog_publicacao.estado_do_banco()'));
  f := f || pg_temp.eh('sem confirmação', (select string_agg(concat_ws(' ', y ->> 'endereco', y ->> 'origens'), ', ') from jsonb_array_elements(j -> 'sem_confirmar') y),
                       'texto-com-imagem [], segundo-da-fila []');

  -- n1
  x := pg_temp.eh('com aviso', pg_temp.robo(format($q$select blog_publicacao.confirmar_no_ar(%s, 'A página ainda não apareceu.')$q$, p1)), 'true');
  x := x || pg_temp.eh('aviso gravado', (select aviso || ' ' || (confirmado_em is null) from blog.pedidos where id = p1), 'A página ainda não apareceu. true')
    || pg_temp.eh('a tela vê', pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', n1))) -> 'pedido' ->> 'aviso', 'A página ainda não apareceu.')
    || pg_temp.eh('ainda há o que fazer', pg_temp.js(pg_temp.m1('select blog.preparar_publicacao()')) ->> 'chamar', 'true')
    || pg_temp.eh('confirma', pg_temp.robo(format('select blog_publicacao.confirmar_no_ar(%s)', p1)), 'true');
  x := x || pg_temp.eh('confirmado', (select coalesce(aviso, 'sem aviso') || ' ' || (confirmado_em is null) from blog.pedidos where id = p1), 'sem aviso false')
    || pg_temp.eh('uma vez só', pg_temp.robo(format($q$select blog_publicacao.confirmar_no_ar(%s, 'De novo.')$q$, p1)), 'false')
    || pg_temp.eh('mudar depois de confirmado', pg_temp.dono(format('update blog.pedidos set confirmado_em = null where id = %s', p1)), 'ERRO MB092')
    || pg_temp.eh('mudar outra coisa', pg_temp.dono(format($q$update blog.pedidos set commit_sha = repeat('0', 40) where id = %s$q$, p2)), 'ERRO MB092')
    || pg_temp.eh('mudar outra coisa junto', pg_temp.dono(format($q$update blog.pedidos set aviso = 'x', hora = '10:00' where id = %s$q$, p2)), 'ERRO MB092')
    || pg_temp.eh('confirma o segundo', pg_temp.robo(format('select blog_publicacao.confirmar_no_ar(%s)', p2)), 'true');
  r := r || jsonb_build_object('e1', pg_temp.fim(f), 'n1', pg_temp.fim(x));

  -- p3
  o1 := pg_temp.imp('origem-um', '<p>Frase para trocar no texto um. Outra frase.</p>');
  update blog.textos set atualizado = date '2025-04-01' where id = o1;
  lk := pg_temp.link(o1, n1, 'Frase para trocar', '<a href="/blog/texto-com-imagem/">Frase para trocar</a>');
  perform pg_temp.m1(format('select blog.decidir_link(%s, true)', lk));
  update blog.textos set atualizado = date '2026-01-01' where id = n1;
  -- a ficha de atualização, para o modo texto
  v := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', jsonb_build_object('tipo_texto', 'noticia_da_casa', 'natureza', 'novo', 'angulo', 'Ângulo', 'prova', 'Prova')::text)));
  perform pg_temp.dono(format($q$update blog.fichas set texto_id = %s, natureza = 'atualizacao' where id = %s$q$, n1, v));
  x := pg_temp.pedir(n1, 'correcao');
  p1 := (pg_temp.js(x) ->> 'pedido')::bigint;
  f := pg_temp.eh('pedido só para levar link', (p1 is not null)::text, 'true');
  perform pg_temp.dono(format($q$update blog.links set situacao = 'recusado' where id = %s$q$, lk));
  j := pg_temp.pegar(n1, 'execucao-2');
  f := f || pg_temp.eh('o link deixou de valer', concat_ws(' ', j ->> 'situacao', j ->> 'etapa'), 'falhou nada_a_publicar')
         || pg_temp.eh('motivo', (select (motivo_falha like 'Não há mais%')::text from blog.pedidos where id = p1), 'true');
  perform pg_temp.dono(format($q$update blog.links set situacao = 'aceito' where id = %s$q$, lk));
  p1 := (pg_temp.js(pg_temp.pedir(n1, 'correcao')) ->> 'pedido')::bigint;
  -- o mesmo pedido no modo texto: a data não anda, porque o texto não mudou
  perform pg_temp.dono('alter table blog.pedidos disable trigger pedidos_guarda');
  f := f || pg_temp.eh('vira modo texto', pg_temp.dono(format($q$update blog.pedidos set modo = 'texto', ficha_id = %s where id = %s$q$, v, p1)), 'feito');
  perform pg_temp.dono('alter table blog.pedidos enable trigger pedidos_guarda');
  j := pg_temp.pegar(n1, 'execucao-3');
  f := f || pg_temp.eh('a data não anda', concat_ws(' ', j ->> 'situacao', j -> 'post' ->> 'atualizado', jsonb_array_length(j -> 'links_de_entrada')), 'publicando 2026-01-01 1');
  r := r || jsonb_build_object('p3', pg_temp.fim(f));

  -- c1, com esse pedido em andamento
  update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = p1;
  f := pg_temp.eh('cancela', pg_temp.m2(format('select blog.cancelar_pedido(%s)', p1)), '');
  f := f || pg_temp.eh('marca o texto e a origem', (select string_agg(id::text, ' ' order by id) from blog.textos where conferir_com_o_site), n1 || ' ' || o1)
    || pg_temp.eh('a tela chama o robô', pg_temp.js(pg_temp.m1('select blog.preparar_publicacao()')) ->> 'chamar', 'true');

  -- s1
  select count(*) into nu from blog.versoes where texto_id = n1;
  x := pg_temp.eh('o mesmo texto', pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('texto-com-imagem', %L, %L)$q$,
         jsonb_build_object('titulo', 'Texto com imagem', 'corpo', '<p>Corpo um.</p>', 'publicado', '2020-01-01', 'atualizado', '2026-01-01', 'faq', '[]'::jsonb)::text, sha_b))) ->> 'acao', 'sha');
  x := x || pg_temp.eh('sem versão nova, sem marca, sha novo, data do banco', (select concat_ws(' ', (select count(*) from blog.versoes where texto_id = n1) - nu, conferir_com_o_site::text, arquivo_sha, (publicado > date '2020-01-01')::text)
                                                         from blog.textos where id = n1), '0 false ' || sha_b || ' true');
  r := r || jsonb_build_object('s1', pg_temp.fim(x));

  -- p4: a origem segue marcada
  p1 := (pg_temp.js(pg_temp.pedir(n1, 'correcao')) ->> 'pedido')::bigint;
  j := pg_temp.pegar(n1, 'execucao-4');
  x := pg_temp.eh('origem marcada', concat_ws(' ', j ->> 'situacao', j ->> 'etapa'), 'falhou conferir');
  p1 := (pg_temp.js(pg_temp.pedir(n1, 'correcao')) ->> 'pedido')::bigint;
  f := f || pg_temp.eh('cancela na fila', pg_temp.m1(format('select blog.cancelar_pedido(%s)', p1)), '')
         || pg_temp.eh('na fila não marca', (select conferir_com_o_site::text from blog.textos where id = n1), 'false');
  r := r || jsonb_build_object('c1', pg_temp.fim(f));
  p1 := (pg_temp.js(pg_temp.pedir(n1, 'correcao', '{"corpo":"<p>Corpo um corrigido.</p>"}')) ->> 'pedido')::bigint;
  update blog.textos set conferir_com_o_site = false where id = o1;
  update blog.textos set conferir_com_o_site = true where id = n1;
  j := pg_temp.pegar(n1, 'execucao-5');
  x := x || pg_temp.eh('texto marcado', concat_ws(' ', j ->> 'situacao', j ->> 'etapa'), 'falhou conferir');
  r := r || jsonb_build_object('p4', pg_temp.fim(x));

  -- s2: o arquivo da origem foi mexido no repositório, com um rascunho aberto no banco
  select versao_atual_id into v from blog.textos where id = o1;
  perform pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"titulo":"Rascunho em andamento"}')$q$, o1, v));
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('origem-um', %L, %L)$q$,
         jsonb_build_object('titulo', 'Título mexido no site', 'corpo', '<p>Frase para trocar no texto um. Outra frase.</p>', 'publicado', '2025-03-10', 'atualizado', '2026-12-26')::text, sha_b)));
  f := pg_temp.eh('ação', j ->> 'acao', 'versao_do_site')
    || pg_temp.eh('no ar', (select concat_ws(' ', y.titulo, y.numero, y.origem, (y.base_no_ar_id = v)::text, t.atualizado, (t.arquivo_sha = sha_b)::text) from blog.textos t join blog.versoes y on y.id = t.versao_no_ar_id where t.id = o1),
                  'Título mexido no site 3 importada true 2026-12-26 true');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', o1)));
  f := f || pg_temp.eh('o rascunho fica, atrasado', concat_ws(' ', j -> 'versao' ->> 'titulo', j ->> 'base_desatualizada'), 'Rascunho em andamento true');
  r := r || jsonb_build_object('s2', pg_temp.fim(f));

  -- s3: texto novo com link, gravado no site por um pedido que caiu e foi cancelado
  o2 := pg_temp.imp('origem-dois', '<p>Trecho que recebe o link. Fim.</p>');
  n2 := pg_temp.novo('texto-que-caiu', 'definicao');
  lk2 := pg_temp.link(o2, n2, 'Trecho que recebe', '<a href="/blog/texto-que-caiu/">Trecho que recebe</a>');
  perform pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2));
  p2 := (pg_temp.js(pg_temp.pedir(n2, 'texto', '{"titulo":"Texto que caiu","corpo":"<p>Corpo do que caiu.</p>"}')) ->> 'pedido')::bigint;
  j := pg_temp.pegar(n2, 'execucao-6');
  f := pg_temp.eh('publicando', j ->> 'situacao', 'publicando')
    || pg_temp.eh('acertar no meio', pg_temp.robo(format($q$select blog_publicacao.acertar_texto('texto-que-caiu', '{"titulo":"T","corpo":"C","publicado":"2026-12-26"}', %L)$q$, sha_b)), 'ERRO MB072');
  update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = p2;
  perform pg_temp.m1(format('select blog.cancelar_pedido(%s)', p2));
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('texto-que-caiu', %L, %L)$q$,
         jsonb_build_object('titulo', 'Texto que caiu', 'corpo', '<p>Corpo do que caiu.</p>', 'publicado', '2026-12-26', 'atualizado', '2026-12-26', 'hora', '09:15')::text, sha_b)));
  f := f || pg_temp.eh('ação', j ->> 'acao', 'versao_do_banco')
    || pg_temp.eh('no ar com a versão do pedido', (select concat_ws(' ', t.situacao, (t.versao_no_ar_id = p.versao_id)::text, t.publicado, t.hora, t.conferir_com_o_site::text) from blog.textos t join blog.pedidos p on p.id = p2 where t.id = n2),
                  'no_ar true 2026-12-26 09:15 false')
    || pg_temp.eh('a ficha fecha', (select fechada_por from blog.fichas where texto_id = n2), 'publicacao');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('origem-dois', %L, %L)$q$,
         jsonb_build_object('titulo', 'Texto origem-dois', 'corpo', '<p><a href="/blog/texto-que-caiu/">Trecho que recebe</a> o link. Fim.</p>', 'publicado', '2025-03-10')::text, sha_b)));
  f := f || pg_temp.eh('a origem recebe a troca', concat_ws(' ', j ->> 'acao', j ->> 'links'), 'versao_do_site 1')
    || pg_temp.eh('link aplicado no pedido', (select aplicado_no_pedido_id::text from blog.links where id = lk2), p2::text);
  r := r || jsonb_build_object('s3', pg_temp.fim(f));

  -- p5: o mesmo caminho do s3, com um pedido novo na fila antes de o robô acertar
  f := '';
  for k in select * from jsonb_array_elements('[["igual", "{}", "falhou nada_a_publicar"], ["mudado", "{\"corpo\":\"<p>Corpo mudado.</p>\"}", "publicando"]]') loop
    papel := 'no-ar-' || (k ->> 0);
    o2 := pg_temp.imp('origem-' || papel, '<p>Trecho que recebe o link. Fim.</p>');
    n2 := pg_temp.novo(papel, 'definicao');
    lk2 := pg_temp.link(o2, n2, 'Trecho que recebe', '<a href="/blog/' || papel || '/">Trecho que recebe</a>');
    perform pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2));
    p2 := (pg_temp.js(pg_temp.pedir(n2, 'texto', jsonb_build_object('titulo', papel, 'corpo', '<p>Corpo de antes.</p>')::text)) ->> 'pedido')::bigint;
    j := pg_temp.pegar(n2, 'execucao-7');
    update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = p2;
    perform pg_temp.m1(format('select blog.cancelar_pedido(%s)', p2));
    p2 := (pg_temp.js(pg_temp.pedir(n2, 'texto', k ->> 1)) ->> 'pedido')::bigint;
    perform pg_temp.robo(format($q$select blog_publicacao.acertar_texto(%L, %L, %L)$q$, papel,
      jsonb_build_object('titulo', papel, 'corpo', '<p>Corpo de antes.</p>', 'publicado', '2026-12-26', 'atualizado', '2026-12-26', 'hora', '09:15')::text, sha_b));
    perform pg_temp.robo(format($q$select blog_publicacao.acertar_texto(%L, %L, %L)$q$, 'origem-' || papel,
      jsonb_build_object('titulo', 'Texto origem-' || papel, 'corpo', '<p><a href="/blog/' || papel || '/">Trecho que recebe</a> o link. Fim.</p>', 'publicado', '2025-03-10')::text, sha_b));
    f := f || pg_temp.eh(papel || ': no ar, com pedido de publicar e sem link', (select concat_ws(' ', t.situacao, p.situacao, p.tipo, (select count(*) from blog.links_de_entrada(t.id)))
                           from blog.textos t join blog.pedidos p on p.id = p2 where t.id = n2), 'no_ar na_fila publicar 0');
    j := pg_temp.pegar(n2, 'execucao-8');
    f := f || pg_temp.eh(papel, concat_ws(' ', j ->> 'situacao', j ->> 'etapa'), k ->> 2)
      || pg_temp.eh(papel || ': motivo', (select coalesce(motivo_falha, 'sem falha') from blog.pedidos where id = p2),
                    case k ->> 0 when 'igual' then 'O texto já está no ar, igual a este pedido. Não há mais o que publicar.' else 'sem falha' end);
  end loop;
  r := r || jsonb_build_object('p5', pg_temp.fim(f));

  -- s4
  n1 := pg_temp.novo('endereco-disputado', 'noticia_da_casa');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('endereco-disputado', '{"titulo":"De fora","corpo":"<p>De fora.</p>","publicado":"2026-12-26"}', %L)$q$, sha_b)));
  f := pg_temp.eh('endereço ocupado', j ->> 'acao', 'endereco_ocupado')
    || pg_temp.eh('nada mudou', (select concat_ws(' ', situacao, coalesce(arquivo_sha, 'sem sha')) from blog.textos where id = n1), 'rascunho sem sha')
    || pg_temp.eh('sem arquivo e sem marca, não há o que acertar', pg_temp.robo($q$select blog_publicacao.acertar_texto('endereco-disputado', null, null)$q$), 'ERRO 22023')
    || pg_temp.eh('no ar, o arquivo não pode faltar', pg_temp.robo($q$select blog_publicacao.acertar_texto('origem-um', null, null)$q$), 'ERRO 22023')
    || pg_temp.eh('endereço que ninguém tem', pg_temp.robo($q$select blog_publicacao.acertar_texto('nao-existe', null, null)$q$), 'ERRO 22023');
  update blog.textos set conferir_com_o_site = true where id = n1;
  j := pg_temp.js(pg_temp.robo($q$select blog_publicacao.acertar_texto('endereco-disputado', null, null)$q$));
  f := f || pg_temp.eh('cancelado antes de gravar', concat_ws(' ', j ->> 'acao', (select conferir_com_o_site::text || situacao from blog.textos where id = n1)), 'fora_do_site falserascunho');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.acertar_texto('escrito-no-repositorio', '{"titulo":"De fora","corpo":"<p>De fora.</p>","publicado":"2026-12-26"}', %L)$q$, sha_b)));
  f := f || pg_temp.eh('importado', j ->> 'acao', 'importado')
    || pg_temp.eh('entrou no ar', (select situacao from blog.textos where endereco = 'escrito-no-repositorio'), 'no_ar');
  r := r || jsonb_build_object('s4', pg_temp.fim(f));

  -- s5
  f := '';
  for j in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_array('{"titulo":"T","corpo":"C","publicado":"2026-12-26","outro":1}', sha_b, 'ERRO 22023'),
      jsonb_build_array('{"titulo":"T","corpo":"C","publicado":"2026-12-26"}', 'abc', 'ERRO 22023'),
      jsonb_build_array('{"titulo":"T","corpo":"C"}', sha_b, 'ERRO 22023'),
      jsonb_build_array('{"corpo":"C","publicado":"2026-12-26"}', sha_b, 'ERRO MB014'),
      jsonb_build_array('{"titulo":"T","corpo":"C","publicado":"2026-12-26","autor":"Nome Solto"}', sha_b, 'ERRO 23514'))) loop
    f := f || pg_temp.eh(j ->> 0, pg_temp.robo(format($q$select blog_publicacao.acertar_texto('origem-um', %L, %L)$q$, j ->> 0, j ->> 1)), j ->> 2);
  end loop;
  r := r || jsonb_build_object('s5', pg_temp.fim(f));

  raise notice 'VERIFICACOES %', current_setting('ensaio.verificacoes', true);
  raise exception 'ENSAIO saas_blog_3: %', r;
end $t$;
