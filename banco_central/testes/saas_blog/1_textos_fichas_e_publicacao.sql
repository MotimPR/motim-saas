-- Ensaio da migração saas_blog_1_textos_fichas_e_publicacao (MOT-584): o banco do módulo Blog.
-- Roda num banco com a saas_geo_1 a saas_geo_4 e a saas_blog_1, numa sessão só (o ensaio_1.py faz isso); o raise do fim
-- desfaz tudo e devolve o resultado de cada caso. Todo dado é inventado para o teste: nenhum título, texto ou nome real.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   a1 esquemas: blog só com usage para authenticated; blog_publicacao só para blog_publicador; create para ninguém
--   a2 lista fechada de funções: as 33 da tela para authenticated, as 3 do robô para blog_publicador, nada para anon,
--      public e service_role
--   a3 toda função com search_path "pg_catalog, pg_temp" (pg_temp por último); security definer só nas 36 com
--      execute; donos com bypassrls
--   a4 as 14 tabelas com RLS ligada e forçada, zero regra por linha e zero privilégio para anon, authenticated,
--      service_role e blog_publicador, nas tabelas, colunas e sequências
--   a5 chamada direta à tabela (select, insert, update, delete, truncate) recusada para membro, anon, service_role e robô
--   a6 conta de outro domínio, conta por senha e sem conta recebem 42501 nas 33 funções; anon e service_role também;
--      nada é gravado
--   a7 o membro não executa as peças internas, a carga das peças, a importação dos textos antigos nem as funções do robô
--   a8 o robô não executa as funções da tela nem lê tabela; papel sem login, sem herança, sem senha e fora de todo grupo
--   f1 a ficha nasce incompleta sem recusa, diz o que falta, recusa campo desconhecido e valor fora da lista; a
--      reduzida (notícia da casa) vale com 4 campos, e os mesmos 4 em outro tipo não valem
--   f2 a decisão sobre texto parecido guarda quem e quando; a que não combina com a natureza é recusada; trocar a
--      natureza desfaz a decisão
--   f3 criar o texto pede ficha completa (MB008 com o que falta), só uma vez (MB035), só de ficha de texto novo (MB032);
--      a ficha de onde o texto nasceu não é descartada nem muda de natureza (MB031); ficha descartada não muda (MB030)
--   f4 a carga das peças do planejamento: entram como fichas abertas e incompletas, repetir não duplica, e só o dono roda
--   t1 o rascunho nunca é barrado: salva vazio, sem ficha completa, sem checagem; só o que veio muda; o texto entra
--      como veio; o sha acompanha o conteúdo (o campo pela metade está no c2)
--   t2 gravação que chegou depois de outra é recusada (MB020) e nada muda
--   t3 histórico de versões: outra pessoa, ou o pedido da tela, abre a versão seguinte; a lista mostra a atual e de quem é
--   t4 aviso de quem está editando: cada um vê o outro, sair tira, e quem some há mais de 2 minutos sai do aviso
--   t5 endereço só com minúsculas, números e hífen, único, e sem troca com pedido aberto; a importação confere
--      endereço, data, hora e sha, e põe o texto no ar com a versão congelada
--   k1 a checagem confere a versão e a revisão, a forma de cada item e o modo; nos três níveis; e congela a versão
--   k2 a lista de leitura pede todos os itens e só eles (MB060), com nome; a primeira assinatura de cada pessoa fica
--   p1 pedido sem endereço (MB003), sem título (MB014), sem checagem (MB005)
--   p2 checagem com item que barra não vira pedido (MB006, com o item no detalhe); vale a checagem mais nova
--   p3 sem a assinatura de quem pede (MB007), mesmo com a de outra pessoa
--   p4 ficha incompleta (MB008, com o que falta)
--   p5 publicação sem link: sem link, com link só sugerido, recusado, aceito sem troca de frase, com troca que não
--      aponta para o texto, ou vindo de rascunho (MB009); trecho que não aparece uma vez só não é aceito (MB051)
--   p6 texto assinado por pessoa sem o OK dela (MB010): OK de outro autor não vale, OK revogado não vale
--   p7 imagem sem descrição ou sem origem (MB015); SVG não entra; imagem removida não barra
--   p8 o pedido que passa devolve só números (pedido, texto, tipo); fica na fila, com quem pediu
--   p9 um pedido aberto por texto (MB002); versão que não é a mais nova (MB001); com o pedido aberto, recusar o link,
--      revogar o OK, mexer na imagem ou na ficha é recusado (MB002) e nada muda
--   p10 notícia da casa publica sem link
--   r1 o robô pega o pedido: datas de São Paulo, o post, o link a aplicar e a imagem; a mesma execução repete, outra não
--   r2 o robô conclui: texto no ar, ficha fechada, link aplicado numa versão nova do texto de origem; repetir não muda
--   r3 pedido de texto cujo no ar mudou fecha sozinho (base_desatualizada); pedir de novo é MB013 até trazer a mudança
--   r4 cancelar: na fila pode, publicando há pouco não (MB070), preso há mais de 30 minutos pode, fechado não (MB071)
--   r5 falha com etapa e motivo; o texto fica como estava e pode ser pedido de novo; pedido no ar não falha (MB072)
--   r6 a capa nova ou trocada pede descrição no texto e registro com origem (MB015), e a capa antiga, igual à do ar,
--      não barra a correção; com o pedido na fila, o texto de origem do link muda no ar e o robô fecha o pedido como
--      falhou (sem_link), sem levar o texto novo ao ar
--   u1 correção pequena em texto no ar: sem ficha, não muda data; o rascunho aberto durante o pedido segue em dia
--   u2 atualização de conteúdo: pede ficha de atualização (MB008), "o que mudou" (MB011) e mudança de verdade (MB012);
--      muda só "atualizado"; a decisão atualizar pede texto no ar (MB033) e uma ficha aberta por texto (MB034)
--   g1 gatilhos: histórico não muda nem some (MB090), versão congelada não muda (MB091), pedido só anda para a frente
--      (MB092), endereço, data e hora travam na publicação (MB093)
--   n1 números: o que falta para ter fonte, exemplo de conta sem fonte, e onde cada número é usado
--   l1 leituras da tela: lista sem o corpo, texto inexistente, links nos dois sentidos, registro sem conteúdo de texto
--   c1 a ficha de notícia da casa que vira outro tipo depois de o texto nascer: recebe a decisão "novo" (só ela, e só
--      uma vez), segue no mesmo texto, e o texto publica com o link que o tipo novo pede
--   c2 o rascunho guarda o campo pela metade: pergunta sem resposta, lista de perguntas vazia (vira nulo), grupo, guia,
--      serviço, autor e imagem fora do formato; o pedido cobra o formato (MB016, com os campos no detalhe) e a
--      importação também (23514)
--   c3 a imagem removida volta no mesmo caminho, como imagem nova, e serve de capa; entre as que valem, o caminho é único
--   c4 a conclusão que não consegue repetir a troca do link no banco não aborta e marca a origem para conferência,
--      com o sha que o banco conhecia: a troca que passaria do tamanho do corpo, e a origem que mudou no ar no meio;
--      e a publicação da origem que termina depois de a troca chegar também marca
--   c5 cancelar: na fila não marca; a retomada pela mesma execução renova o prazo de 30 minutos; cancelado com a
--      publicação em andamento, o texto fica marcado para conferência e o endereço não muda (MB073) até uma
--      publicação terminar
--   c6 duas trocas aceitas no mesmo trecho da mesma origem (MB052), antes e depois de a primeira ir ao site; link
--      recusado, outra origem e outro trecho não são barrados
--   c7 link aceito para texto que já está no ar e não mudou: o pedido sai só para levar o link; sem link, MB012
--   c8 o link que já foi ao site não volta a valer, mesmo com o trecho de antes ainda no texto de origem

create function pg_temp.como(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare
  v text;
  d text;
begin
  perform set_config('ensaio.detalhe', '', true);
  perform set_config('request.jwt.claims',
    case when p_sub is null then '' else jsonb_build_object('sub', p_sub, 'role', 'authenticated')::text end, true);
  execute 'set local role ' || p_papel;
  execute p_sql into v;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return coalesce(v, '<nulo>');
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  perform set_config('ensaio.detalhe', coalesce(d, ''), true);
  return 'ERRO ' || sqlstate;
end;
$$;

create function pg_temp.m1(p text) returns text language plpgsql as $$
begin return pg_temp.como(p, 'authenticated', '00000000-0000-4000-8000-0000000b1001'); end $$;
create function pg_temp.m2(p text) returns text language plpgsql as $$
begin return pg_temp.como(p, 'authenticated', '00000000-0000-4000-8000-0000000b1002'); end $$;
create function pg_temp.robo(p text) returns text language plpgsql as $$
begin return pg_temp.como(p, 'blog_publicador', null); end $$;
-- como o dono, direto na tabela: para os gatilhos
create function pg_temp.dono(p text) returns text language plpgsql as $$
begin
  execute p;
  return 'feito';
exception when others then
  return 'ERRO ' || sqlstate;
end $$;
create function pg_temp.dono_v(p text) returns text language plpgsql as $$
declare v text;
begin
  execute p into v;
  return coalesce(v, '<nulo>');
exception when others then
  return 'ERRO ' || sqlstate;
end $$;
create function pg_temp.js(p text) returns jsonb language plpgsql as $$
begin return p::jsonb; exception when others then return jsonb_build_object('nao_e_json', p); end $$;
create function pg_temp.n(p text) returns bigint language plpgsql as $$
begin return p::bigint; exception when others then return -1; end $$;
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

-- Para os casos c1 a c8: atalhos do caminho que os casos de cima fazem passo a passo.
-- importa, como o dono, um texto que já está no ar
create function pg_temp.imp(p_endereco text, p_corpo text) returns bigint language plpgsql as $$
begin
  return (blog.importar_do_site(p_endereco, jsonb_build_object('titulo', 'Texto ' || p_endereco, 'corpo', p_corpo, 'publicado', '2025-03-10'),
                                repeat('a', 40)) ->> 'texto')::bigint;
end $$;
-- como a conta um: ficha completa do tipo dado, a decisão "novo" se o tipo pede, o texto e o endereço
create function pg_temp.novo(p_endereco text, p_tipo text) returns bigint language plpgsql as $$
declare f bigint; j jsonb;
begin
  f := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', jsonb_build_object(
    'titulo_provisorio', 'Texto ' || p_endereco, 'perguntas', jsonb_build_array('Pergunta de teste?'), 'termo_principal', 'termo de teste',
    'tipo_texto', p_tipo, 'natureza', 'novo', 'leitor', 'Pessoa de teste', 'momento', 'Quando está testando', 'pagina_principal', '/guia-de-teste/',
    'pagina_destino', '/servico-de-teste/', 'angulo', 'Ângulo de teste', 'prova', 'Prova de teste')::text)));
  if p_tipo <> 'noticia_da_casa' then
    perform pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, f));
  end if;
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', f)));
  perform pg_temp.m1(format('select blog.definir_endereco(%s, %L)', j ->> 'texto', p_endereco));
  return (j ->> 'texto')::bigint;
end $$;
-- como a conta um: salva p_campos na versão atual, registra a checagem (sem itens), assina a leitura e pede a publicação.
-- Devolve o que o pedido devolveu, ou o erro dele (o detalhe fica em ensaio.detalhe).
create function pg_temp.pedir(p_texto bigint, p_modo text, p_campos text default '{}') returns text language plpgsql as $$
declare j jsonb; v bigint; rv integer; c bigint;
begin
  select x.id, x.revisao into v, rv from blog.versoes x join blog.textos t on t.versao_atual_id = x.id where t.id = p_texto;
  j := pg_temp.js(pg_temp.m1(format('select blog.salvar_rascunho(%s, %s, %s, %L)', p_texto, v, rv, p_campos)));
  if j ? 'nao_e_json' then return 'ao salvar: ' || (j ->> 'nao_e_json'); end if;
  c := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, %L, 'regras-3', '[]')$q$, j ->> 'versao', j ->> 'revisao', p_modo)));
  perform pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, c));
  return pg_temp.m1(format('select blog.pedir_publicacao(%s, %s, %L, %L)', p_texto, j ->> 'versao', p_modo,
                           case when p_modo = 'texto' then 'Mudança de teste.' end));
end $$;
-- como a conta um: sugere a troca de frase no texto de origem, apontando para o texto de destino
create function pg_temp.link(p_de bigint, p_para bigint, p_antes text, p_depois text) returns bigint language plpgsql as $$
begin
  return pg_temp.n(pg_temp.m1(format('select blog.sugerir_link(%L)', jsonb_build_object(
    'de_texto', p_de, 'para_texto', p_para, 'trecho_antes', p_antes, 'trecho_depois', p_depois, 'por_maquina', true)::text)));
end $$;
-- como o robô: pega o pedido aberto do texto, e conclui um pedido com os links que o site recebeu
create function pg_temp.pegar(p_texto bigint, p_execucao text) returns jsonb language plpgsql as $$
begin return pg_temp.js(pg_temp.robo(format('select blog_publicacao.pegar_pedido(%s, %L)', p_texto, p_execucao))); end $$;
create function pg_temp.concluir(p_pedido bigint, p_links text default '[]', p_arquivo_sha text default repeat('d', 40)) returns jsonb language plpgsql as $$
begin
  return pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), %L, %L)$q$, p_pedido, p_arquivo_sha, p_links)));
end $$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  f text; x text; y text; j jsonb; i integer; papel text; c text;
  u_m1    constant uuid := '00000000-0000-4000-8000-0000000b1001';
  u_m2    constant uuid := '00000000-0000-4000-8000-0000000b1002';
  u_fora  constant uuid := '00000000-0000-4000-8000-0000000b1003';
  u_senha constant uuid := '00000000-0000-4000-8000-0000000b1004';
  e_m1 constant text := 'teste-blog-um@motim.cc';
  e_m2 constant text := 'teste-blog-dois@motim.cc';
  hoje_sp constant date := (clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  sha_a constant text := repeat('a', 40);
  ficha_cheia constant jsonb := '{"titulo_provisorio":"Texto de teste um","perguntas":["O que é o teste um?","Como funciona o teste um?"],"termo_principal":"teste um","tipo_texto":"definicao","natureza":"novo","leitor":"Pessoa de teste","momento":"Quando está testando","pagina_principal":"/guia-de-teste/","pagina_destino":"/servico-de-teste/","angulo":"Ângulo de teste","prova":"Prova de teste"}';
  itens_limpos constant jsonb := '[{"tipo":"maquina","nivel":"avisa","codigo":"frase_longa","onde":"corpo"},{"tipo":"maquina","nivel":"informa","codigo":"contagem_de_palavras","detalhe":"12 palavras"},{"tipo":"leitura","codigo":"numero_tem_fonte"},{"tipo":"leitura","codigo":"sem_promessa_de_resultado"}]';
  itens_com_barra constant jsonb := '[{"tipo":"maquina","nivel":"barra","codigo":"travessao_no_texto","onde":"corpo"},{"tipo":"maquina","nivel":"avisa","codigo":"frase_longa"},{"tipo":"maquina","nivel":"informa","codigo":"contagem_de_palavras"},{"tipo":"leitura","codigo":"numero_tem_fonte"},{"tipo":"leitura","codigo":"sem_promessa_de_resultado"}]';
  codigos constant text := '{numero_tem_fonte,sem_promessa_de_resultado}';
  fi bigint; fn bigint; f_inc bigint; f_desc bigint; f_at bigint; fa bigint; fb bigint; f_op bigint;
  tx bigint; v1 bigint; v2 bigint; v3 bigint; v4 bigint; v5 bigint; v6 bigint; v7 bigint; v8 bigint; rev integer;
  sx bigint; sv1 bigint; sd2 bigint; sl bigint; sd4 bigint;
  nx bigint; nv1 bigint; rx bigint;
  ck bigint; ck2 bigint; lk bigint; lk2 bigint; im bigint; im2 bigint; ok1 bigint;
  pt bigint; ps bigint; ps2 bigint; ps3 bigint; pn bigint; pu bigint;
  ox bigint; ov bigint; yx bigint; yv bigint; f6 bigint; l6 bigint; c6 bigint; p6 bigint; po bigint;
  n1 bigint; uso1 bigint; uso2 bigint;
  ca bigint; cb bigint; cc bigint; cd bigint; cv bigint; cf bigint; cl bigint; cl2 bigint; cl3 bigint; cp bigint; cp2 bigint; ci bigint; ci2 bigint;
  chamadas constant text[] := array[
    $q$select blog.salvar_ficha(null, '{}')$q$,
    $q$select blog.registrar_decisao_parecido(1, 'novo')$q$,
    $q$select blog.descartar_ficha(1)$q$,
    $q$select blog.criar_texto(1)$q$,
    $q$select blog.definir_endereco(1, 'endereco-de-fora')$q$,
    $q$select blog.salvar_rascunho(1, 1, 1, '{}')$q$,
    $q$select blog.registrar_ok_de_autoria(1, 'autora-de-teste', 'Autora de Teste', date '2026-12-01')$q$,
    $q$select blog.revogar_ok_de_autoria(1)$q$,
    $q$select blog.marcar_presenca(1)$q$,
    $q$select blog.sair_do_texto(1)$q$,
    $q$select blog.registrar_imagem(1, '{"caminho":"/img/x.webp"}')$q$,
    $q$select blog.corrigir_imagem(1, '{}')$q$,
    $q$select blog.remover_imagem(1)$q$,
    $q$select blog.salvar_numero(null, '{"valor":"1"}')$q$,
    $q$select blog.usar_numero(1, 1)$q$,
    $q$select blog.deixar_de_usar_numero(1)$q$,
    $q$select blog.sugerir_link('{"de_texto":1,"para_caminho":"/x/","por_maquina":false}')$q$,
    $q$select blog.decidir_link(1, true)$q$,
    $q$select blog.registrar_checagem(1, 1, 'texto', 'regras-1', '[]')$q$,
    $q$select blog.assinar_leitura(1, '{}', 'Pessoa de Fora')$q$,
    $q$select blog.pedir_publicacao(1, 1, 'texto')$q$,
    $q$select blog.cancelar_pedido(1)$q$,
    $q$select blog.listar_textos()$q$,
    $q$select blog.ler_texto(1)$q$,
    $q$select blog.listar_versoes(1)$q$,
    $q$select blog.ler_versao(1)$q$,
    $q$select blog.listar_fichas()$q$,
    $q$select blog.ler_ficha(1)$q$,
    $q$select blog.listar_links(1)$q$,
    $q$select blog.listar_numeros()$q$,
    $q$select blog.ler_checagem(1)$q$,
    $q$select blog.listar_pedidos()$q$,
    $q$select blog.listar_registro()$q$];
  da_tela constant text[] := array[
    'blog.salvar_ficha(bigint,jsonb)', 'blog.registrar_decisao_parecido(bigint,text,bigint,jsonb)',
    'blog.descartar_ficha(bigint,text)', 'blog.criar_texto(bigint)',
    'blog.definir_endereco(bigint,text)', 'blog.salvar_rascunho(bigint,bigint,integer,jsonb,boolean,bigint)',
    'blog.registrar_ok_de_autoria(bigint,text,text,date)', 'blog.revogar_ok_de_autoria(bigint)',
    'blog.marcar_presenca(bigint)', 'blog.sair_do_texto(bigint)', 'blog.registrar_imagem(bigint,jsonb)',
    'blog.corrigir_imagem(bigint,jsonb)', 'blog.remover_imagem(bigint)', 'blog.salvar_numero(bigint,jsonb)',
    'blog.usar_numero(bigint,bigint,text)', 'blog.deixar_de_usar_numero(bigint)', 'blog.sugerir_link(jsonb)',
    'blog.decidir_link(bigint,boolean)', 'blog.registrar_checagem(bigint,integer,text,text,jsonb)',
    'blog.assinar_leitura(bigint,text[],text)', 'blog.pedir_publicacao(bigint,bigint,text,text)',
    'blog.cancelar_pedido(bigint,text)', 'blog.listar_textos()', 'blog.ler_texto(bigint)', 'blog.listar_versoes(bigint)',
    'blog.ler_versao(bigint)', 'blog.listar_fichas(boolean)', 'blog.ler_ficha(bigint)', 'blog.listar_links(bigint)',
    'blog.listar_numeros(bigint)', 'blog.ler_checagem(bigint,text)', 'blog.listar_pedidos(bigint,integer)',
    'blog.listar_registro(bigint,integer)'];
  do_robo constant text[] := array[
    'blog_publicacao.pegar_pedido(bigint,text)', 'blog_publicacao.concluir_pedido(bigint,text,text,jsonb)',
    'blog_publicacao.falhar_pedido(bigint,text,text)'];
begin
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_m1, e_m1, now(), 'authenticated', 'authenticated'),
    (u_m2, e_m2, now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-blog@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha, 'teste-blog-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_m1, 'google', 'teste-blog-1',
     '{"email": "teste-blog-um@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_m2, 'google', 'teste-blog-2',
     '{"email": "teste-blog-dois@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-blog-3',
     '{"email": "teste-blog@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-blog-4',
     '{"email": "teste-blog-senha@motim.cc", "email_verified": true}', now(), now());

  -- a1
  f := pg_temp.eh('authenticated usa blog', has_schema_privilege('authenticated', 'blog', 'usage')::text, 'true')
    || pg_temp.eh('robô usa blog_publicacao', has_schema_privilege('blog_publicador', 'blog_publicacao', 'usage')::text, 'true');
  foreach papel in array array['anon', 'service_role', 'blog_publicador'] loop
    f := f || pg_temp.eh(papel || ' usa blog', has_schema_privilege(papel, 'blog', 'usage')::text, 'false');
  end loop;
  foreach papel in array array['anon', 'service_role', 'authenticated'] loop
    f := f || pg_temp.eh(papel || ' usa blog_publicacao', has_schema_privilege(papel, 'blog_publicacao', 'usage')::text, 'false');
  end loop;
  foreach papel in array array['anon', 'service_role', 'authenticated', 'blog_publicador'] loop
    f := f || pg_temp.eh(papel || ' cria em blog', has_schema_privilege(papel, 'blog', 'create')::text, 'false')
           || pg_temp.eh(papel || ' cria em blog_publicacao', has_schema_privilege(papel, 'blog_publicacao', 'create')::text, 'false');
  end loop;
  r := r || jsonb_build_object('a1', pg_temp.fim(f));

  -- a2
  f := '';
  select string_agg(p.oid::regprocedure::text, ' ' order by p.oid::regprocedure::text collate "C") into x
    from pg_proc p where p.pronamespace = 'blog'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  select string_agg(e, ' ' order by e collate "C") into y from unnest(da_tela) e;
  f := f || pg_temp.eh('as da tela', x, y) || pg_temp.eh('quantas da tela', cardinality(da_tela)::text, '33');
  select string_agg(p.oid::regprocedure::text, ' ' order by p.oid::regprocedure::text collate "C") into x
    from pg_proc p where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and has_function_privilege('blog_publicador', p.oid, 'execute');
  select string_agg(e, ' ' order by e collate "C") into y from unnest(do_robo) e;
  f := f || pg_temp.eh('as do robô', x, y);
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
  r := r || jsonb_build_object('a2', pg_temp.fim(f));

  -- a3
  f := '';
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and not coalesce(p.proconfig @> array['search_path=pg_catalog, pg_temp'], false);
  f := f || pg_temp.eh('funções sem search_path "pg_catalog, pg_temp"', x, '0');
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace)
     and p.prosecdef <> (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('blog_publicador', p.oid, 'execute'));
  f := f || pg_temp.eh('security definer fora das funções com execute', x, '0');
  select count(*)::text into x from pg_proc p
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and p.prosecdef;
  f := f || pg_temp.eh('quantas security definer', x, '36');
  select count(*)::text into x from pg_proc p join pg_roles o on o.oid = p.proowner
   where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) and not (o.rolbypassrls or o.rolsuper);
  f := f || pg_temp.eh('dono sem bypassrls', x, '0');
  r := r || jsonb_build_object('a3', pg_temp.fim(f));

  -- a4
  f := '';
  select count(*) || '/' || count(*) filter (where c.relrowsecurity and c.relforcerowsecurity) into x
    from pg_class c where c.relnamespace = 'blog'::regnamespace and c.relkind = 'r';
  f := f || pg_temp.eh('tabelas com RLS forçada', x, '14/14');
  select count(*)::text into x from pg_class c where c.relnamespace = 'blog_publicacao'::regnamespace and c.relkind in ('r', 'v', 'm', 'S');
  f := f || pg_temp.eh('tabelas no esquema do robô', x, '0');
  select count(*)::text into x from pg_policies where schemaname in ('blog', 'blog_publicacao');
  f := f || pg_temp.eh('regras por linha', x, '0');
  select count(*)::text into x
    from pg_class c, unnest(array['anon', 'authenticated', 'service_role', 'blog_publicador']) p(papel),
         unnest(array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger']) q(priv)
   where c.relnamespace = 'blog'::regnamespace and c.relkind = 'r'
     and (has_table_privilege(p.papel, c.oid, q.priv)
          or (q.priv in ('select', 'insert', 'update', 'references') and has_any_column_privilege(p.papel, c.oid, q.priv)));
  f := f || pg_temp.eh('privilégios de tabela ou coluna', x, '0');
  select count(*)::text into x
    from pg_class c, unnest(array['anon', 'authenticated', 'service_role', 'blog_publicador']) p(papel),
         unnest(array['usage', 'select', 'update']) q(priv)
   where c.relnamespace = 'blog'::regnamespace and c.relkind = 'S' and has_sequence_privilege(p.papel, c.oid, q.priv);
  f := f || pg_temp.eh('privilégios de sequência', x, '0');
  select count(*)::text into x from pg_class c, aclexplode(c.relacl) a
   where c.relnamespace = 'blog'::regnamespace and a.grantee = 0;
  f := f || pg_temp.eh('grant a public', x, '0');
  r := r || jsonb_build_object('a4', pg_temp.fim(f));

  -- a5
  f := '';
  foreach c in array array[
    'select count(*) from blog.textos', 'select count(*) from blog.versoes', 'select count(*) from blog.pedidos',
    'select count(*) from blog.registro', 'select count(*) from blog.fichas',
    $q$insert into blog.registro (por, acao) values ('carga', 'teste') returning id$q$,
    $q$insert into blog.textos (origem) values ('saas') returning id$q$,
    $q$update blog.textos set endereco = 'x' returning id$q$,
    $q$update blog.pedidos set situacao = 'no_ar' returning id$q$,
    'delete from blog.versoes returning id', 'truncate blog.registro'] loop
    f := f || pg_temp.eh('membro: ' || c, pg_temp.m1(c), 'ERRO 42501')
           || pg_temp.eh('anon: ' || c, pg_temp.como(c, 'anon', null), 'ERRO 42501')
           || pg_temp.eh('service_role: ' || c, pg_temp.como(c, 'service_role', null), 'ERRO 42501')
           || pg_temp.eh('robô: ' || c, pg_temp.robo(c), 'ERRO 42501');
  end loop;
  r := r || jsonb_build_object('a5', pg_temp.fim(f));

  -- a6
  f := pg_temp.eh('chamadas', cardinality(chamadas)::text, '33');
  foreach c in array chamadas loop
    f := f || pg_temp.eh('outro domínio: ' || c, pg_temp.como(c, 'authenticated', u_fora), 'ERRO 42501')
           || pg_temp.eh('conta por senha: ' || c, pg_temp.como(c, 'authenticated', u_senha), 'ERRO 42501')
           || pg_temp.eh('sem conta: ' || c, pg_temp.como(c, 'authenticated', null), 'ERRO 42501')
           || pg_temp.eh('anon: ' || c, pg_temp.como(c, 'anon', null), 'ERRO 42501')
           || pg_temp.eh('service_role: ' || c, pg_temp.como(c, 'service_role', null), 'ERRO 42501');
  end loop;
  select (select count(*) from blog.registro) + (select count(*) from blog.fichas) + (select count(*) from blog.textos)
       + (select count(*) from blog.numeros) into i;
  f := f || pg_temp.eh('linhas gravadas por quem é de fora', i::text, '0');
  r := r || jsonb_build_object('a6', pg_temp.fim(f));

  -- a7
  f := '';
  foreach c in array array[
    $q$select blog.carregar_fichas_planejadas('[]')$q$, 'select blog.exigir_membro()', 'select blog.exigir_escrita()',
    $q$select blog.importar_do_site('texto-de-fora', '{"titulo":"T","corpo":"C","publicado":"2026-01-02"}', repeat('a', 40))$q$,
    'select blog.travar_sem_pedido(1)',
    $q$select blog.registrar('conta', 'teste', null, '{}')$q$, 'select count(*) from blog.links_de_entrada(1)',
    $q$select blog.email_da_conta('00000000-0000-4000-8000-0000000b1002')$q$,
    $q$select blog_publicacao.pegar_pedido(1, 'execucao-1')$q$,
    $q$select blog_publicacao.concluir_pedido(1, repeat('a', 40), repeat('a', 40))$q$,
    $q$select blog_publicacao.falhar_pedido(1, 'etapa', 'motivo')$q$] loop
    f := f || pg_temp.eh('membro: ' || c, pg_temp.m1(c), 'ERRO 42501');
  end loop;
  r := r || jsonb_build_object('a7', pg_temp.fim(f));

  -- a8
  f := '';
  foreach c in array array['select blog.listar_textos()', $q$select blog.pedir_publicacao(1, 1, 'texto')$q$,
                           $q$select blog.salvar_rascunho(1, 1, 1, '{}')$q$, 'select count(*) from blog.versoes',
                           $q$select blog.carregar_fichas_planejadas('[]')$q$,
                           $q$select blog.importar_do_site('texto-de-fora', '{"titulo":"T","corpo":"C","publicado":"2026-01-02"}', repeat('a', 40))$q$] loop
    f := f || pg_temp.eh('robô: ' || c, pg_temp.robo(c), 'ERRO 42501');
  end loop;
  select concat_ws(',', a.rolcanlogin, a.rolinherit, a.rolsuper, a.rolbypassrls, a.rolcreaterole, a.rolcreatedb,
                   a.rolreplication, a.rolpassword is null) into x
    from pg_authid a where a.rolname = 'blog_publicador';
  f := f || pg_temp.eh('atributos do papel', x, 'f,f,f,f,f,f,f,t');
  select count(*)::text into x from pg_auth_members m where m.member = 'blog_publicador'::regrole;
  f := f || pg_temp.eh('grupos do papel', x, '0');
  select count(*)::text into x from pg_auth_members m
   where m.roleid = 'blog_publicador'::regrole and (m.inherit_option or m.set_option);
  f := f || pg_temp.eh('quem vira o papel', x, '0');
  r := r || jsonb_build_object('a8', pg_temp.fim(f));

  -- f1
  f := '';
  fi := pg_temp.n(pg_temp.m1($q$select blog.salvar_ficha(null, '{}')$q$));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('ficha vazia nasce', (fi > 0)::text, 'true')
         || pg_temp.eh('o que falta', j ->> 'falta', '["tipo_texto", "natureza", "angulo", "prova", "perguntas", "termo_principal", "leitor", "momento", "pagina_principal", "pagina_destino", "decisao_sobre_parecido"]')
         || pg_temp.eh('completa', j ->> 'completa', 'false')
         || pg_temp.eh('criada por', j ->> 'criada_por', e_m1)
         || pg_temp.eh('campo desconhecido', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"campo_que_nao_existe":1}')$q$, fi)), 'ERRO 22023')
         || pg_temp.eh('tipo fora da lista', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"tipo_texto":"receita"}')$q$, fi)), 'ERRO 23514')
         || pg_temp.eh('natureza fora da lista', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"natureza":"talvez"}')$q$, fi)), 'ERRO 23514')
         || pg_temp.eh('seis perguntas', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"perguntas":["a","b","c","d","e","f"]}')$q$, fi)), 'ERRO 22023')
         || pg_temp.eh('página sem barra', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"pagina_destino":"servico"}')$q$, fi)), 'ERRO 23514')
         || pg_temp.eh('data que não existe', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"data_prevista":"2027-02-30"}')$q$, fi)), 'ERRO 22023')
         || pg_temp.eh('ficha inexistente', pg_temp.m1($q$select blog.salvar_ficha(999999, '{}')$q$), 'ERRO P0002');
  f := f || pg_temp.eh('preenche', pg_temp.m2(format('select blog.salvar_ficha(%s, %L)', fi, ficha_cheia)), fi::text);
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('falta só a decisão', j ->> 'falta', '["decisao_sobre_parecido"]')
         || pg_temp.eh('atualizada por', j ->> 'atualizada_por', e_m2)
         || pg_temp.eh('perguntas guardadas', j -> 'perguntas' ->> 1, 'Como funciona o teste um?');
  fn := pg_temp.n(pg_temp.m1($q$select blog.salvar_ficha(null, '{"tipo_texto":"noticia_da_casa","natureza":"novo","angulo":"Ângulo da notícia","prova":"Prova da notícia"}')$q$));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fn)));
  f := f || pg_temp.eh('reduzida completa', concat_ws(',', j ->> 'completa', j ->> 'reduzida', j ->> 'falta'), 'true,true,[]');
  f_inc := pg_temp.n(pg_temp.m1($q$select blog.salvar_ficha(null, '{"tipo_texto":"opiniao","natureza":"novo","angulo":"Ângulo","prova":"Prova"}')$q$));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', f_inc)));
  f := f || pg_temp.eh('os 4 campos em outro tipo', concat_ws(',', j ->> 'completa', j ->> 'reduzida', jsonb_array_length(j -> 'falta')), 'false,false,7');
  r := r || jsonb_build_object('f1', pg_temp.fim(f));

  -- f2
  f := pg_temp.eh('atualizar em ficha de texto novo', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'atualizar', 1)$q$, fi)), 'ERRO MB032')
    || pg_temp.eh('decisão fora da lista', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'talvez')$q$, fi)), 'ERRO 22023')
    || pg_temp.eh('novo com texto', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo', 1)$q$, fi)), 'ERRO 22023')
    || pg_temp.eh('decide novo', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo', null, '[{"endereco":"texto-parecido-de-teste","nota":0.7}]')$q$, fi)), '');
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('decisão guardada', concat_ws(',', j ->> 'decisao', j ->> 'decisao_por', ((j ->> 'decisao_em') is not null)::text, j ->> 'completa', j -> 'parecidos' -> 0 ->> 'endereco'),
                       'novo,' || e_m1 || ',true,true,texto-parecido-de-teste');
  f := f || pg_temp.eh('troca a natureza', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"natureza":"atualizacao"}')$q$, fi)), fi::text);
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('a decisão some', concat_ws(',', coalesce(j ->> 'decisao', '-'), coalesce(j ->> 'decisao_por', '-'), j ->> 'falta'),
                       '-,-,["texto_a_atualizar", "decisao_sobre_parecido"]');
  f := f || pg_temp.eh('volta a natureza', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"natureza":"novo"}')$q$, fi)), fi::text)
         || pg_temp.eh('decide de novo', pg_temp.m2(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, fi)), '');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('quem decidiu por último', concat_ws(',', j ->> 'decisao_por', j ->> 'completa'), e_m2 || ',true');
  r := r || jsonb_build_object('f2', pg_temp.fim(f));

  -- f3
  f := pg_temp.eh('ficha incompleta não cria texto', pg_temp.m1(format('select blog.criar_texto(%s)', f_inc)), 'ERRO MB008')
    || pg_temp.eh('o que falta vai no detalhe', (current_setting('ensaio.detalhe') like '%perguntas%termo_principal%decisao_sobre_parecido%')::text, 'true');
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', fi)));
  tx := (j ->> 'texto')::bigint; v1 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('texto criado', concat_ws(',', (tx > 0)::text, (v1 > 0)::text, j ->> 'numero', j ->> 'revisao'), 'true,true,1,1')
         || pg_temp.eh('de novo', pg_temp.m1(format('select blog.criar_texto(%s)', fi)), 'ERRO MB035')
         || pg_temp.eh('descartar a ficha do texto', pg_temp.m1(format('select blog.descartar_ficha(%s)', fi)), 'ERRO MB031')
         || pg_temp.eh('trocar a natureza da ficha do texto', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"natureza":"atualizacao"}')$q$, fi)), 'ERRO MB031')
         || pg_temp.eh('trocar a decisão da ficha do texto', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, fi)), 'ERRO MB031');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('texto novo', concat_ws(',', j -> 'texto' ->> 'situacao', j -> 'texto' ->> 'origem', coalesce(j -> 'texto' ->> 'endereco', '-'),
                                              j -> 'ficha' ->> 'id', j -> 'ficha' ->> 'texto_nasceu_daqui', j -> 'texto' ->> 'criado_por'),
                       concat_ws(',', 'rascunho', 'saas', '-', fi, 'true', e_m1));
  f_desc := pg_temp.n(pg_temp.m1($q$select blog.salvar_ficha(null, '{"titulo_provisorio":"Ficha a descartar"}')$q$));
  f := f || pg_temp.eh('descarta', pg_temp.m1(format($q$select blog.descartar_ficha(%s, 'não vai sair')$q$, f_desc)), '')
         || pg_temp.eh('descartada não muda', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{}')$q$, f_desc)), 'ERRO MB030')
         || pg_temp.eh('descartada não decide', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, f_desc)), 'ERRO MB030')
         || pg_temp.eh('descartada não descarta', pg_temp.m1(format('select blog.descartar_ficha(%s)', f_desc)), 'ERRO MB030')
         || pg_temp.eh('descartada não cria texto', pg_temp.m1(format('select blog.criar_texto(%s)', f_desc)), 'ERRO MB030');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', f_desc)));
  f := f || pg_temp.eh('fechada por descarte', concat_ws(',', j ->> 'fechada_por', ((j ->> 'fechada_em') is not null)::text, j ->> 'descarte_motivo'), 'descarte,true,não vai sair');
  select count(*) || '/' || count(*) filter (where g.detalhe::text like '%não vai sair%' or g.detalhe ? 'motivo') into x
    from blog.registro g where g.acao = 'ficha_descartada';
  f := f || pg_temp.eh('o motivo do descarte não vai ao registro', x, '1/0');
  f_at := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', ficha_cheia || '{"natureza":"atualizacao"}')));
  f := f || pg_temp.eh('ficha de atualização não cria texto', pg_temp.m1(format('select blog.criar_texto(%s)', f_at)), 'ERRO MB032');
  r := r || jsonb_build_object('f3', pg_temp.fim(f));

  -- f4: como o dono, por SQL. As três peças são inventadas.
  f := '';
  x := blog.carregar_fichas_planejadas('[
    {"chave":"T-01","titulo_provisorio":"Peça inventada um","natureza":"novo","tipo_texto":"lista","data_prevista":"2027-01-05","perguntas":["Pergunta inventada?"]},
    {"chave":"T-02","titulo_provisorio":"Peça inventada dois","data_prevista":"2027-01-12"},
    {"chave":"T-03","titulo_provisorio":"Peça inventada três","natureza":"atualizacao","alvo_endereco":"texto-antigo-de-teste"}]')::text;
  f := f || pg_temp.eh('carrega', x, '{"novas": 3, "ja_existiam": 0}');
  x := blog.carregar_fichas_planejadas('[{"chave":"T-01","titulo_provisorio":"Outro título"},{"chave":"T-04","titulo_provisorio":"Peça inventada quatro"}]')::text;
  f := f || pg_temp.eh('repetir não duplica', x, '{"novas": 1, "ja_existiam": 1}');
  j := pg_temp.js(pg_temp.m1('select blog.listar_fichas()'));
  select string_agg(concat_ws('|', e ->> 'chave_planejamento', e ->> 'titulo_provisorio', e ->> 'completa', coalesce(e ->> 'alvo_endereco', '-')), ';'
                    order by e ->> 'chave_planejamento') into x
    from jsonb_array_elements(j) e where e ->> 'chave_planejamento' is not null;
  f := f || pg_temp.eh('as peças na lista', x, 'T-01|Peça inventada um|false|-;T-02|Peça inventada dois|false|-;T-03|Peça inventada três|false|texto-antigo-de-teste;T-04|Peça inventada quatro|false|-');
  select id::text into x from blog.fichas where chave_planejamento = 'T-02';
  f := f || pg_temp.eh('o membro completa a peça', pg_temp.m1(format('select blog.salvar_ficha(%s, %L)', x, ficha_cheia - 'titulo_provisorio')), x);
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', x)));
  f := f || pg_temp.eh('a peça completada', concat_ws(',', j ->> 'titulo_provisorio', j ->> 'falta'), 'Peça inventada dois,["decisao_sobre_parecido"]');
  select string_agg(concat_ws('|', g.por, coalesce(g.email, '-'), g.detalhe ->> 'novas'), ';' order by g.id) into x
    from blog.registro g where g.acao = 'fichas_carregadas';
  f := f || pg_temp.eh('registro da carga', x, 'carga|-|3;carga|-|1');
  f := f || pg_temp.eh('peça sem chave', pg_temp.dono($q$select blog.carregar_fichas_planejadas('[{"titulo_provisorio":"sem chave"}]')$q$), 'ERRO 22023')
         || pg_temp.eh('peça com campo estranho', pg_temp.dono($q$select blog.carregar_fichas_planejadas('[{"chave":"T-09","texto_id":1}]')$q$), 'ERRO 22023')
         || pg_temp.eh('o membro não carrega', pg_temp.m1($q$select blog.carregar_fichas_planejadas('[{"chave":"T-10"}]')$q$), 'ERRO 42501');
  r := r || jsonb_build_object('f4', pg_temp.fim(f));

  -- p1, primeira parte: antes do endereço
  f := pg_temp.eh('sem endereço', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v1)), 'ERRO MB003');
  r := r || jsonb_build_object('p1', f);

  -- t1
  f := '';
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{}')$q$, tx, v1)));
  f := f || pg_temp.eh('salva vazio', concat_ws(',', j ->> 'versao', j ->> 'revisao', j ->> 'nova'), concat_ws(',', v1, 2, 'false'));
  x := j ->> 'conteudo_sha256';
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 2, '{"titulo":"  Título com espaço nas pontas  ","corpo":"<p>Corpo de teste um.</p>\n","grupo":"grupo-de-teste"}')$q$, tx, v1)));
  f := f || pg_temp.eh('salva título e corpo', concat_ws(',', j ->> 'revisao', ((j ->> 'conteudo_sha256') <> x)::text, ((j ->> 'conteudo_sha256') ~ '^[0-9a-f]{64}$')::text), '3,true,true');
  x := j ->> 'conteudo_sha256';
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 3, '{"descricao":"Descrição de teste","teve_ia":true}')$q$, tx, v1)));
  y := j ->> 'conteudo_sha256';
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('só o que veio muda, e o texto entra como veio',
                       concat_ws('|', j -> 'versao' ->> 'titulo', j -> 'versao' ->> 'corpo', j -> 'versao' ->> 'descricao', j -> 'versao' ->> 'grupo',
                                 j -> 'versao' ->> 'teve_ia', j -> 'versao' ->> 'revisao', coalesce(j -> 'versao' ->> 'autor', 'MOTIM')),
                       E'  Título com espaço nas pontas  |<p>Corpo de teste um.</p>\n|Descrição de teste|grupo-de-teste|true|4|MOTIM')
         || pg_temp.eh('o sha muda com a descrição', (y <> x)::text, 'true');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 4, '{"teve_ia":false}')$q$, tx, v1)));
  f := f || pg_temp.eh('o sha é só do que vai ao arquivo', (j ->> 'conteudo_sha256' = y)::text, 'true')
         || pg_temp.eh('campo desconhecido', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '{"endereco":"x"}')$q$, tx, v1)), 'ERRO 22023')
         || pg_temp.eh('grupo maior que o limite', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '{"grupo":"%s"}')$q$, tx, v1, repeat('g', 61))), 'ERRO 22023')
         || pg_temp.eh('pergunta com chave que não existe', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '{"faq":[{"pergunta":"P?","resposta":"R","outra":"x"}]}')$q$, tx, v1)), 'ERRO 23514')
         || pg_temp.eh('campos não vêm num objeto', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '[]')$q$, tx, v1)), 'ERRO 22023')
         || pg_temp.eh('texto inexistente', pg_temp.m1($q$select blog.salvar_rascunho(999999, 1, 1, '{}')$q$), 'ERRO P0002');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '{"faq":[{"pergunta":"Pergunta de teste?","resposta":"Resposta de teste."}]}')$q$, tx, v1)));
  f := f || pg_temp.eh('faq no formato', j ->> 'revisao', '6');
  r := r || jsonb_build_object('t1', pg_temp.fim(f));

  -- t2
  f := pg_temp.eh('revisão velha', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 5, '{"titulo":"Chegou atrasado"}')$q$, tx, v1)), 'ERRO MB020')
    || pg_temp.eh('a de agora vai no detalhe', (pg_temp.js(current_setting('ensaio.detalhe')) ->> 'revisao'), '6')
    || pg_temp.eh('versão errada', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 6, '{"titulo":"Chegou atrasado"}')$q$, tx, v1 + 999)), 'ERRO MB020')
    || pg_temp.eh('sem versão', pg_temp.m1(format($q$select blog.salvar_rascunho(%s, null, null, '{"titulo":"Chegou atrasado"}')$q$, tx)), 'ERRO MB020');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('nada mudou', concat_ws('|', j -> 'versao' ->> 'titulo', j -> 'versao' ->> 'revisao'), '  Título com espaço nas pontas  |6');
  r := r || jsonb_build_object('t2', pg_temp.fim(f));

  -- t3
  f := '';
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 6, '{"resumo":"Resumo de outra pessoa"}')$q$, tx, v1)));
  v2 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('outra pessoa abre a versão 2', concat_ws(',', j ->> 'numero', j ->> 'revisao', j ->> 'nova', (v2 <> v1)::text), '2,1,true,true');
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"resumo":"Resumo de outra pessoa, de novo"}')$q$, tx, v2)));
  f := f || pg_temp.eh('a mesma pessoa regrava', concat_ws(',', j ->> 'versao', j ->> 'revisao', j ->> 'nova'), concat_ws(',', v2, 2, 'false'));
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 2, '{}')$q$, tx, v2)));
  v3 := (j ->> 'versao')::bigint;
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{}', true)$q$, tx, v3)));
  v4 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('a tela pede versão nova', concat_ws(',', j ->> 'numero', j ->> 'nova'), '4,true');
  j := pg_temp.js(pg_temp.m2(format('select blog.listar_versoes(%s)', tx)));
  select string_agg(concat_ws('|', e ->> 'numero', e ->> 'criada_por', e ->> 'atual', e ->> 'no_ar', (e ? 'corpo')::text), ';' order by (e ->> 'numero')::int) into x
    from jsonb_array_elements(j) e;
  f := f || pg_temp.eh('o histórico', x, format('1|%s|false|false|false;2|%s|false|false|false;3|%s|false|false|false;4|%s|true|false|false', e_m1, e_m2, e_m1, e_m1));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_versao(%s)', v1)));
  f := f || pg_temp.eh('a versão antiga fica inteira', concat_ws('|', j ->> 'corpo', coalesce(j ->> 'resumo', '-')), E'<p>Corpo de teste um.</p>\n|-')
         || pg_temp.eh('versão inexistente', pg_temp.m1('select blog.ler_versao(999999)'), 'ERRO P0002');
  r := r || jsonb_build_object('t3', pg_temp.fim(f));

  -- t4
  f := pg_temp.eh('o primeiro não vê ninguém', pg_temp.m1(format('select blog.marcar_presenca(%s)', tx)), '[]');
  j := pg_temp.js(pg_temp.m2(format('select blog.marcar_presenca(%s)', tx)));
  f := f || pg_temp.eh('o segundo vê o primeiro', concat_ws(',', jsonb_array_length(j), j -> 0 ->> 'email', ((j -> 0 ->> 'desde') is not null)::text), '1,' || e_m1 || ',true');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('o editor mostra o outro', (j -> 'editando')::text, format('[{"desde": %s, "email": "%s"}]', j -> 'editando' -> 0 -> 'desde', e_m2));
  j := pg_temp.js(pg_temp.m1('select blog.listar_textos()'));
  select (e -> 'editando')::text into x from jsonb_array_elements(j) e where (e ->> 'id')::bigint = tx;
  f := f || pg_temp.eh('a lista mostra os dois', x, format('["%s", "%s"]', e_m2, e_m1))
         || pg_temp.eh('sair', pg_temp.m2(format('select blog.sair_do_texto(%s)', tx)), '')
         || pg_temp.eh('quem saiu some', pg_temp.m1(format('select blog.marcar_presenca(%s)', tx)), '[]');
  update blog.presencas set visto_em = now() - interval '3 minutes' where usuario = u_m1;
  f := f || pg_temp.eh('quem sumiu há 3 minutos some', pg_temp.m2(format('select blog.marcar_presenca(%s)', tx)), '[]')
         || pg_temp.eh('texto inexistente', pg_temp.m1('select blog.marcar_presenca(999999)'), 'ERRO P0002');
  r := r || jsonb_build_object('t4', pg_temp.fim(f));

  -- t5
  f := '';
  foreach c in array array['Com-Maiuscula', 'a--b', '-a', 'a-', 'a_b', 'a b', 'ação', 'a/b', 'a.b', '', repeat('a', 121)] loop
    f := f || pg_temp.eh('endereço ' || c, pg_temp.m1(format('select blog.definir_endereco(%s, %L)', tx, c)), 'ERRO 23514');
  end loop;
  f := f || pg_temp.eh('endereço bom', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'texto-de-teste-1')$q$, tx)), '')
         || pg_temp.eh('troca antes de publicar', pg_temp.m2(format($q$select blog.definir_endereco(%s, 'texto-de-teste-um')$q$, tx)), '')
         || pg_temp.eh('texto inexistente', pg_temp.m1($q$select blog.definir_endereco(999999, 'x')$q$), 'ERRO P0002');
  foreach c in array array[
    $q$'texto-de-teste-um', '{"titulo":"T","corpo":"C","publicado":"2025-03-10"}', repeat('a', 40)$q$ || '|23505',
    $q$'Texto_Ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10"}', repeat('a', 40)$q$ || '|23514',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-13-01"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-02-30"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"25-03-10"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"10/03/2025"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","hora":"25:00"}', repeat('a', 40)$q$ || '|23514',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","hora":"9:00"}', repeat('a', 40)$q$ || '|23514',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","hora":"09h30"}', repeat('a', 40)$q$ || '|23514',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","atualizado":"ontem"}', repeat('a', 40)$q$ || '|22023',
    $q$'importado-ruim', '{"titulo":"T","publicado":"2025-03-10"}', repeat('a', 40)$q$ || '|MB014',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10"}', 'sha-que-nao-e-sha'$q$ || '|23514',
    $q$'importado-ruim', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","situacao":"no_ar"}', repeat('a', 40)$q$ || '|22023'] loop
    f := f || pg_temp.eh('importação ' || c, pg_temp.dono_v(format('select blog.importar_do_site(%s)', split_part(c, '|', 1))), 'ERRO ' || split_part(c, '|', 2));
  end loop;
  j := pg_temp.js(pg_temp.dono_v(format($q$select blog.importar_do_site('texto-antigo-de-teste', '{"titulo":"Texto antigo de teste","corpo":"<p>Primeiro parágrafo.</p><p>Frase única do texto antigo.</p><p>Frase repetida. Frase repetida.</p>","publicado":"2025-03-10","hora":"09:30","grupo":"grupo-de-teste","guia":"guia-de-teste","servico":"/servico-de-teste/","descricao":"Descrição antiga"}', %L)$q$, sha_a)));
  sx := (j ->> 'texto')::bigint; sv1 := (j ->> 'versao')::bigint;
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_texto(%s)', sx)));
  f := f || pg_temp.eh('o importado',
                       concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'texto' ->> 'origem', j -> 'texto' ->> 'publicado', j -> 'texto' ->> 'hora',
                                 coalesce(j -> 'texto' ->> 'atualizado', '-'), j -> 'texto' ->> 'versao_no_ar', j -> 'versao' ->> 'congelada_por',
                                 j -> 'versao' ->> 'origem', j -> 'base_desatualizada', coalesce(j -> 'ficha' ->> 'id', '-')),
                       concat_ws('|', 'no_ar', 'site', '2025-03-10', '09:30', '-', sv1, 'importacao', 'importada', 'false', '-'))
         || pg_temp.eh('endereço de texto publicado', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'outro-endereco')$q$, sx)), 'ERRO MB093')
         || pg_temp.eh('a conta da tela não importa', pg_temp.m1($q$select blog.importar_do_site('importado-pela-tela', '{"titulo":"T","corpo":"C","publicado":"2025-03-10"}', repeat('a', 40))$q$), 'ERRO 42501');
  select concat_ws('|', g.por, coalesce(g.usuario::text, '-'), coalesce(g.email, '-')) into x from blog.registro g where g.acao = 'texto_importado' and g.texto_id = sx;
  f := f || pg_temp.eh('a importação fica no registro como carga', x, 'carga|-|-');
  r := r || jsonb_build_object('t5', pg_temp.fim(f));

  -- p1, segunda parte: com endereço, sem título e sem checagem
  f := r ->> 'p1';
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"titulo":"   "}')$q$, tx, v4)));
  f := f || pg_temp.eh('título em branco', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v4)), 'ERRO MB014');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 2, '{"titulo":"Texto de teste um","corpo":null}')$q$, tx, v4)));
  f := f || pg_temp.eh('sem corpo', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v4)), 'ERRO MB014');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 3, '{"corpo":"<p>Corpo do teste um, com travessão.</p>","autor":"autora-de-teste"}')$q$, tx, v4)));
  rev := (j ->> 'revisao')::integer;
  f := f || pg_temp.eh('sem checagem', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v4)), 'ERRO MB005')
         || pg_temp.eh('modo que não existe', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'rapido')$q$, tx, v4)), 'ERRO 22023')
         || pg_temp.eh('correção em texto que nunca foi ao ar', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, tx, v4)), 'ERRO MB004')
         || pg_temp.eh('texto inexistente', pg_temp.m1($q$select blog.pedir_publicacao(999999, 1, 'texto')$q$), 'ERRO P0002');
  r := r || jsonb_build_object('p1', pg_temp.fim(f));

  -- k1
  f := pg_temp.eh('revisão que a checagem não leu', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[]')$q$, v4, rev - 1)), 'ERRO MB020')
    || pg_temp.eh('versão que não é a atual', pg_temp.m1(format($q$select blog.registrar_checagem(%s, 6, 'texto', 'regras-1', '[]')$q$, v1)), 'ERRO MB001')
    || pg_temp.eh('versão inexistente', pg_temp.m1($q$select blog.registrar_checagem(999999, 1, 'texto', 'regras-1', '[]')$q$), 'ERRO P0002')
    || pg_temp.eh('modo que não existe', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'rapido', 'regras-1', '[]')$q$, v4, rev)), 'ERRO 22023')
    || pg_temp.eh('correção em texto que nunca foi ao ar', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'correcao', 'regras-1', '[]')$q$, v4, rev)), 'ERRO MB004')
    || pg_temp.eh('itens fora de lista', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '{}')$q$, v4, rev)), 'ERRO 22023')
    || pg_temp.eh('item de máquina sem nível', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"maquina","codigo":"x"}]')$q$, v4, rev)), 'ERRO 23514')
    || pg_temp.eh('item de leitura com nível', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"leitura","nivel":"avisa","codigo":"x"}]')$q$, v4, rev)), 'ERRO 23514')
    || pg_temp.eh('nível fora dos três', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"maquina","nivel":"grave","codigo":"x"}]')$q$, v4, rev)), 'ERRO 23514')
    || pg_temp.eh('tipo fora dos dois', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"pessoa","codigo":"x"}]')$q$, v4, rev)), 'ERRO 23514')
    || pg_temp.eh('item com campo estranho', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"leitura","codigo":"x","passou":true}]')$q$, v4, rev)), 'ERRO 22023')
    || pg_temp.eh('código fora do formato', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', '[{"tipo":"leitura","codigo":"Com Espaço"}]')$q$, v4, rev)), 'ERRO 23514')
    || pg_temp.eh('regras fora do formato', pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras com espaço', '[]')$q$, v4, rev)), 'ERRO 23514');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_versao(%s)', v4)));
  f := f || pg_temp.eh('checagem recusada não congela', coalesce(j ->> 'congelada_em', '-'), '-')
         || pg_temp.eh('versão sem checagem', pg_temp.m1(format('select blog.ler_checagem(%s)', v4)), '<nulo>');
  ck := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, %s, 'texto', 'regras-1', %L)$q$, v4, rev, itens_com_barra)));
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_checagem(%s)', v4)));
  f := f || pg_temp.eh('os três níveis', concat_ws(',', j ->> 'id', j ->> 'modo', j ->> 'regras', j ->> 'barra', j ->> 'avisa', j ->> 'informa',
                                                   jsonb_array_length(j -> 'itens'), j ->> 'feita_por', j -> 'itens' -> 0 ->> 'codigo', j -> 'itens' -> 3 ->> 'tipo'),
                       concat_ws(',', ck, 'texto', 'regras-1', 1, 1, 1, 5, e_m1, 'travessao_no_texto', 'leitura'));
  y := j ->> 'conteudo_sha256';
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_versao(%s)', v4)));
  f := f || pg_temp.eh('a versão checada congela', concat_ws(',', j ->> 'congelada_por', ((j ->> 'congelada_em') is not null)::text, (j ->> 'conteudo_sha256' = y)::text), 'checagem,true,true');
  r := r || jsonb_build_object('k1', pg_temp.fim(f));

  -- p2: checagem que barra
  f := pg_temp.eh('assina a lista da checagem que barra', (pg_temp.n(pg_temp.m1(format('select blog.assinar_leitura(%s, %L, %L)', ck, codigos, 'Pessoa de Teste Um'))) > 0)::text, 'true')
    || pg_temp.eh('checagem que barra', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v4)), 'ERRO MB006')
    || pg_temp.eh('o item que barra vai no detalhe', current_setting('ensaio.detalhe'), 'travessao_no_texto');
  -- mexer no texto checado abre a versão seguinte, e a checada fica como estava
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, %s, '{"corpo":"<p>Corpo do teste um, sem o problema.</p>"}')$q$, tx, v4, rev)));
  v5 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('salvar depois da checagem abre versão', concat_ws(',', j ->> 'numero', j ->> 'nova'), '5,true');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_versao(%s)', v4)));
  f := f || pg_temp.eh('a versão checada não mudou', j ->> 'corpo', '<p>Corpo do teste um, com travessão.</p>')
         || pg_temp.eh('a versão nova não tem checagem', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB005');
  -- a checagem mais nova é a que vale: uma limpa e assinada, depois outra que barra
  ck := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-1', %L)$q$, v5, itens_limpos)));
  x := pg_temp.m1(format('select blog.assinar_leitura(%s, %L, %L)', ck, codigos, 'Pessoa de Teste Um'));
  ck2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', %L)$q$, v5, itens_com_barra)));
  f := f || pg_temp.eh('vale a checagem mais nova', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB006');
  ck := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', %L)$q$, v5, itens_limpos)));
  f := f || pg_temp.eh('checagem limpa registrada', (ck > ck2)::text, 'true');
  r := r || jsonb_build_object('p2', pg_temp.fim(f));

  -- k2 e p3: a lista de leitura
  f := pg_temp.eh('sem assinatura', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB007');
  r := r || jsonb_build_object('p3', f);
  f := pg_temp.eh('falta um item', pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{numero_tem_fonte}', 'Pessoa de Teste Dois')$q$, ck)), 'ERRO MB060')
    || pg_temp.eh('item a mais', pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{numero_tem_fonte,sem_promessa_de_resultado,outro_item}', 'Pessoa de Teste Dois')$q$, ck)), 'ERRO MB060')
    || pg_temp.eh('lista vazia', pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, ck)), 'ERRO MB060')
    || pg_temp.eh('lista nula', pg_temp.m2(format($q$select blog.assinar_leitura(%s, null, 'Pessoa de Teste Dois')$q$, ck)), 'ERRO MB060')
    || pg_temp.eh('item nulo', pg_temp.m2(format($q$select blog.assinar_leitura(%s, array['numero_tem_fonte', 'sem_promessa_de_resultado', null], 'Pessoa de Teste Dois')$q$, ck)), 'ERRO MB060')
    || pg_temp.eh('sem nome', pg_temp.m2(format('select blog.assinar_leitura(%s, %L, %L)', ck, codigos, ' ')), 'ERRO 23514')
    || pg_temp.eh('checagem inexistente', pg_temp.m2($q$select blog.assinar_leitura(999999, '{}', 'Pessoa de Teste Dois')$q$), 'ERRO P0002');
  x := pg_temp.m2(format('select blog.assinar_leitura(%s, %L, %L)', ck, '{sem_promessa_de_resultado,numero_tem_fonte}', '  Pessoa de Teste Dois '));
  f := f || pg_temp.eh('outra pessoa assina', (pg_temp.n(x) > 0)::text, 'true');
  r := r || jsonb_build_object('p3', pg_temp.fim((r ->> 'p3') || pg_temp.eh('a assinatura de outra pessoa não vale para quem pede', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB007')));
  y := pg_temp.m1(format('select blog.assinar_leitura(%s, %L, %L)', ck, codigos, 'Pessoa de Teste Um'));
  f := f || pg_temp.eh('quem pede assina', (pg_temp.n(y) > pg_temp.n(x))::text, 'true')
         || pg_temp.eh('assinar de novo devolve a primeira', pg_temp.m1(format('select blog.assinar_leitura(%s, %L, %L)', ck, codigos, 'Outro Nome')), y);
  j := pg_temp.js(pg_temp.m1(format($q$select blog.ler_checagem(%s, 'texto')$q$, v5)));
  select string_agg(concat_ws('|', e ->> 'nome', e ->> 'conta', ((e ->> 'assinada_em') is not null)::text, e ->> 'codigos'), ';' order by (e ->> 'id')::bigint) into x
    from jsonb_array_elements(j -> 'leituras') e;
  f := f || pg_temp.eh('as assinaturas, com nome e data', x,
                       format('Pessoa de Teste Dois|%s|true|["numero_tem_fonte", "sem_promessa_de_resultado"];Pessoa de Teste Um|%s|true|["numero_tem_fonte", "sem_promessa_de_resultado"]', e_m2, e_m1))
         || pg_temp.eh('a checagem lida é a mais nova', concat_ws(',', j ->> 'id', j ->> 'barra'), ck || ',0');
  r := r || jsonb_build_object('k2', pg_temp.fim(f));

  -- p4: ficha incompleta
  f := pg_temp.eh('tira o ângulo', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"angulo":null}')$q$, fi)), fi::text)
    || pg_temp.eh('ficha incompleta', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB008')
    || pg_temp.eh('o que falta vai no detalhe', current_setting('ensaio.detalhe'), 'angulo')
    || pg_temp.eh('devolve o ângulo', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"angulo":"Ângulo de teste"}')$q$, fi)), fi::text);
  r := r || jsonb_build_object('p4', pg_temp.fim(f));

  -- p5: publicação sem link
  f := pg_temp.eh('sem link nenhum', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009');
  -- um rascunho como origem (ficha de notícia da casa, que também serve ao p10)
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', fn)));
  nx := (j ->> 'texto')::bigint; nv1 := (j ->> 'versao')::bigint;
  x := pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"titulo":"Notícia de teste","corpo":"<p>Frase única da notícia de teste.</p>"}')$q$, nx, nv1));
  -- a boa: troca de frase no texto antigo, que está no ar, apontando para o texto novo
  lk := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"ancora":"teste um","trecho_antes":"Frase única do texto antigo.","trecho_depois":"Frase única do texto antigo, que leva ao <a href=\"/blog/texto-de-teste-um/\">teste um</a>.","por_maquina":true,"nota":87.5}')$q$, sx, tx)));
  f := f || pg_temp.eh('link só sugerido', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009')
         || pg_temp.eh('recusa', pg_temp.m2(format('select blog.decidir_link(%s, false)', lk)), '')
         || pg_temp.eh('link recusado', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009');
  lk2 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"ancora":"teste um","por_maquina":true}')$q$, sx, tx)));
  f := f || pg_temp.eh('aceita o link sem troca de frase', pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2)), '')
         || pg_temp.eh('link aceito sem troca de frase', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009');
  lk2 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"trecho_antes":"Primeiro parágrafo.","trecho_depois":"Primeiro parágrafo, com <a href=\"/blog/outro-endereco/\">link</a>.","por_maquina":false,"frase_nova":true}')$q$, sx, tx)));
  f := f || pg_temp.eh('aceita a troca que aponta para outro endereço', pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2)), '')
         || pg_temp.eh('troca que não aponta para o texto', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009');
  lk2 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"trecho_antes":"Frase única da notícia de teste.","trecho_depois":"Frase única da notícia de teste, com <a href=\"/blog/texto-de-teste-um/\">link</a>.","por_maquina":false}')$q$, nx, tx)));
  f := f || pg_temp.eh('troca em texto que não está no ar', pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2)), 'ERRO MB051')
         || pg_temp.eh('link vindo de rascunho', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009');
  lk2 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"trecho_antes":"Frase repetida.","trecho_depois":"Frase repetida, com <a href=\"/blog/texto-de-teste-um/\">link</a>.","por_maquina":true}')$q$, sx, tx)));
  f := f || pg_temp.eh('trecho que aparece duas vezes', pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2)), 'ERRO MB051');
  lk2 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"trecho_antes":"Frase que o texto não tem.","trecho_depois":"Frase com <a href=\"/blog/texto-de-teste-um/\">link</a>.","por_maquina":true}')$q$, sx, tx)));
  f := f || pg_temp.eh('trecho que não aparece', pg_temp.m1(format('select blog.decidir_link(%s, true)', lk2)), 'ERRO MB051')
         || pg_temp.eh('link para o próprio texto', pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"por_maquina":true}')$q$, tx, tx)), 'ERRO 23514')
         || pg_temp.eh('link com dois destinos', pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"para_caminho":"/servico-de-teste/","por_maquina":true}')$q$, sx, tx)), 'ERRO 23514')
         || pg_temp.eh('link sem dizer de onde veio', pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s}')$q$, sx, tx)), 'ERRO 22023')
         || pg_temp.eh('link inexistente', pg_temp.m1('select blog.decidir_link(999999, true)'), 'ERRO P0002')
         || pg_temp.eh('ainda sem link que valha', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB009')
         || pg_temp.eh('aceita a boa', pg_temp.m2(format('select blog.decidir_link(%s, true)', lk)), '');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', tx)));
  select concat_ws('|', e ->> 'sentido', e ->> 'situacao', e ->> 'decidido_por', ((e ->> 'decidido_em') is not null)::text, e ->> 'sugerido_por', e ->> 'por_maquina',
                   e ->> 'de_endereco', e ->> 'para_endereco', e ->> 'vai_na_publicacao', e ->> 'nota') into x
    from jsonb_array_elements(j) e where (e ->> 'id')::bigint = lk;
  f := f || pg_temp.eh('o link aceito, visto do destino', x, format('entra|aceito|%s|true|%s|true|texto-antigo-de-teste|texto-de-teste-um|true|87.5000', e_m2, e_m1));
  select count(*) filter (where (e ->> 'vai_na_publicacao')::boolean) || '/' || count(*) into x from jsonb_array_elements(j) e;
  f := f || pg_temp.eh('só um vai na publicação', x, '1/6');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', sx)));
  select string_agg(distinct e ->> 'sentido', ',') || '/' || count(*) into x from jsonb_array_elements(j) e;
  f := f || pg_temp.eh('visto da origem', x, 'sai/5');
  r := r || jsonb_build_object('p5', pg_temp.fim(f));

  -- p6: quem assina
  f := pg_temp.eh('assinado por pessoa sem OK', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB010');
  x := pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'outra-pessoa-de-teste', 'Outra Pessoa de Teste', %L)$q$, tx, hoje_sp));
  f := f || pg_temp.eh('OK de outro autor', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB010')
         || pg_temp.eh('OK com data futura', pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', 'Autora de Teste', %L)$q$, tx, hoje_sp + 2)), 'ERRO 23514')
         || pg_temp.eh('OK sem nome', pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', ' ', %L)$q$, tx, hoje_sp)), 'ERRO 23514')
         || pg_temp.eh('OK de texto inexistente', pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(999999, 'autora-de-teste', 'Autora de Teste', %L)$q$, hoje_sp)), 'ERRO P0002');
  ok1 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', 'Autora de Teste', %L)$q$, tx, hoje_sp - 1)));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  select concat_ws('|', e ->> 'autor', e ->> 'ok_de', e ->> 'ok_em', e ->> 'registrada_por', ((e ->> 'registrada_em') is not null)::text) into x
    from jsonb_array_elements(j -> 'autorizacoes') e where (e ->> 'id')::bigint = ok1;
  f := f || pg_temp.eh('o OK, com nome e data', x, format('autora-de-teste|Autora de Teste|%s|%s|true', hoje_sp - 1, e_m2))
         || pg_temp.eh('OK repetido', pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', 'Autora de Teste', %L)$q$, tx, hoje_sp)), 'ERRO 23505')
         || pg_temp.eh('revoga', pg_temp.m1(format('select blog.revogar_ok_de_autoria(%s)', ok1)), '')
         || pg_temp.eh('revoga de novo', pg_temp.m1(format('select blog.revogar_ok_de_autoria(%s)', ok1)), 'ERRO P0002')
         || pg_temp.eh('OK revogado', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB010');
  ok1 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_ok_de_autoria(%s, 'autora-de-teste', 'Autora de Teste', %L)$q$, tx, hoje_sp)));
  r := r || jsonb_build_object('p6', pg_temp.fim(f));

  -- p7: imagens
  im := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste-um.webp","tipo_mime":"image/webp","largura":1200,"altura":630,"bytes":54321}')$q$, tx)));
  f := pg_temp.eh('SVG não entra', pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste.svg","tipo_mime":"image/svg+xml"}')$q$, tx)), 'ERRO 23514')
    || pg_temp.eh('imagem sem caminho', pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"descricao":"x"}')$q$, tx)), 'ERRO 22023')
    || pg_temp.eh('caminho repetido', pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste-um.webp"}')$q$, tx)), 'ERRO 23505')
    || pg_temp.eh('imagem sem descrição', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB015')
    || pg_temp.eh('põe a descrição', pg_temp.m2(format($q$select blog.corrigir_imagem(%s, '{"descricao":"Imagem de teste, com uma mesa e um caderno"}')$q$, im)), '')
    || pg_temp.eh('imagem sem origem', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB015')
    || pg_temp.eh('origem de veículo sem dizer qual', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"origem_tipo":"veiculo"}')$q$, im)), '')
    || pg_temp.eh('imagem de fora sem crédito', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB015')
    || pg_temp.eh('origem fora da lista', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"origem_tipo":"achei"}')$q$, im)), 'ERRO 23514')
    || pg_temp.eh('imagem própria', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"origem_tipo":"propria"}')$q$, im)), '');
  im2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste-dois.webp","origem_tipo":"propria"}')$q$, tx)));
  f := f || pg_temp.eh('segunda imagem sem descrição', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB015')
         || pg_temp.eh('remove a segunda', pg_temp.m1(format('select blog.remover_imagem(%s)', im2)), '')
         || pg_temp.eh('remove de novo', pg_temp.m1(format('select blog.remover_imagem(%s)', im2)), 'ERRO P0002')
         || pg_temp.eh('corrige a removida', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"descricao":"x"}')$q$, im2)), 'ERRO P0002');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('as imagens do texto', concat_ws('|', jsonb_array_length(j -> 'imagens'), j -> 'imagens' -> 0 ->> 'descricao', j -> 'imagens' -> 0 ->> 'origem_tipo', j -> 'imagens' -> 0 ->> 'largura'),
                       '1|Imagem de teste, com uma mesa e um caderno|propria|1200');
  r := r || jsonb_build_object('p7', pg_temp.fim(f));

  -- p8: o pedido que passa
  select count(*) into i from blog.pedidos;
  f := pg_temp.eh('nenhum pedido até aqui', i::text, '0');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)));
  pt := (j ->> 'pedido')::bigint;
  select string_agg(k, ',' order by k) into x from jsonb_object_keys(j) k;
  f := f || pg_temp.eh('o pedido devolve só números', concat_ws('|', x, j ->> 'texto', j ->> 'tipo', jsonb_typeof(j -> 'pedido')), concat_ws('|', 'pedido,texto,tipo', tx, 'publicar', 'number'));
  j := pg_temp.js(pg_temp.m2(format('select blog.listar_pedidos(%s)', tx)));
  f := f || pg_temp.eh('na fila', concat_ws('|', jsonb_array_length(j), j -> 0 ->> 'id', j -> 0 ->> 'situacao', j -> 0 ->> 'tipo', j -> 0 ->> 'modo', j -> 0 ->> 'destino', j -> 0 ->> 'pedido_por',
                                           j -> 0 ->> 'versao', j -> 0 ->> 'checagem', j -> 0 ->> 'ficha', j -> 0 ->> 'endereco', coalesce(j -> 0 ->> 'iniciado_em', '-')),
                       concat_ws('|', 1, pt, 'na_fila', 'publicar', 'texto', 'previa', e_m1, v5, ck, fi, 'texto-de-teste-um', '-'));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('o texto ainda é rascunho', concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'pedido' ->> 'situacao', coalesce(j -> 'texto' ->> 'publicado', '-')), 'rascunho|na_fila|-');
  r := r || jsonb_build_object('p8', pg_temp.fim(f));

  -- p9: um pedido aberto por texto, e só a versão mais nova
  f := pg_temp.eh('segundo pedido', pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB002')
    || pg_temp.eh('endereço com pedido aberto', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'outro-endereco-de-teste')$q$, tx)), 'ERRO MB002');
  -- rascunho nunca é barrado, nem com pedido aberto: abre a versão seguinte, que não é a do pedido
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"corpo":"<p>Corpo do teste um, com uma correção feita depois do pedido.</p>"}')$q$, tx, v5)));
  v6 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('salvar com pedido aberto', concat_ws(',', j ->> 'numero', j ->> 'nova'), '6,true')
         || pg_temp.eh('versão que não é a mais nova', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v5)), 'ERRO MB001')
         || pg_temp.eh('versão nula', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, null, 'texto')$q$, tx)), 'ERRO MB001')
         || pg_temp.eh('versão de outro texto', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, sv1)), 'ERRO MB001')
         || pg_temp.eh('a mais nova, com pedido aberto', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v6)), 'ERRO MB002')
         -- o que o pedido conferiu não muda com ele aberto
         || pg_temp.eh('recusar o link com pedido aberto', pg_temp.m2(format('select blog.decidir_link(%s, false)', lk)), 'ERRO MB002')
         || pg_temp.eh('revogar o OK com pedido aberto', pg_temp.m1(format('select blog.revogar_ok_de_autoria(%s)', ok1)), 'ERRO MB002')
         || pg_temp.eh('tirar a descrição da imagem com pedido aberto', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"descricao":null}')$q$, im)), 'ERRO MB002')
         || pg_temp.eh('remover a imagem com pedido aberto', pg_temp.m1(format('select blog.remover_imagem(%s)', im)), 'ERRO MB002')
         || pg_temp.eh('imagem nova com pedido aberto', pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste-tres.webp"}')$q$, tx)), 'ERRO MB002')
         || pg_temp.eh('mexer na ficha com pedido aberto', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"angulo":null}')$q$, fi)), 'ERRO MB002');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  select concat_ws('|', (select e ->> 'situacao' from jsonb_array_elements(pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', tx)))) e where (e ->> 'id')::bigint = lk),
                   (select count(*) from jsonb_array_elements(j -> 'autorizacoes') e where (e ->> 'id')::bigint = ok1 and (e ->> 'revogada_em') is null),
                   jsonb_array_length(j -> 'imagens'), j -> 'imagens' -> 0 ->> 'descricao', j -> 'ficha' ->> 'completa') into x;
  f := f || pg_temp.eh('nada mudou', x, 'aceito|1|1|Imagem de teste, com uma mesa e um caderno|true');
  r := r || jsonb_build_object('p9', pg_temp.fim(f));

  -- p10: notícia da casa publica sem link
  f := pg_temp.eh('endereço da notícia', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'noticia-de-teste')$q$, nx)), '');
  ck2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 2, 'texto', 'regras-2', '[]')$q$, nv1)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, ck2));
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', nx)));
  select count(*) filter (where e ->> 'sentido' = 'entra')::text into y from jsonb_array_elements(j) e;
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, nx, nv1)));
  pn := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('notícia da casa sem link de entrada', concat_ws(',', y, (pn > 0)::text, j ->> 'tipo'), '0,true,publicar');
  r := r || jsonb_build_object('p10', pg_temp.fim(f));

  -- preparo do r3: um pedido de correção no texto antigo, feito antes de o link entrar nele
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"descricao":"Descrição antiga, corrigida"}')$q$, sx, sv1)));
  sd2 := (j ->> 'versao')::bigint;
  ck2 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', '[]')$q$, sd2)));
  x := pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, ck2));
  j := pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd2)));
  ps := (j ->> 'pedido')::bigint;

  -- r1: o robô pega o pedido
  f := pg_temp.eh('pedido do texto antigo', concat_ws(',', (ps > 0)::text, j ->> 'tipo'), 'true,atualizar')
    || pg_temp.eh('sem execução', pg_temp.robo(format('select blog_publicacao.pegar_pedido(%s, null)', tx)), 'ERRO 22023')
    || pg_temp.eh('texto sem pedido', pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-1')$q$, 999999)), 'ERRO P0002')
    || pg_temp.eh('execução fora do formato', pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execução com espaço')$q$, tx)), 'ERRO 22023')
    || pg_temp.eh('a recusa não leva a linha do pedido', (current_setting('ensaio.detalhe') = '')::text, 'true');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-1/tentativa-1')$q$, tx)));
  f := f || pg_temp.eh('o que o robô recebe',
                       concat_ws('|', j ->> 'pedido', j ->> 'situacao', j ->> 'endereco', j ->> 'tipo', j ->> 'modo', j ->> 'destino', j -> 'post' ->> 'titulo', j -> 'post' ->> 'corpo',
                                 j -> 'post' ->> 'autor', j -> 'post' ->> 'publicado', ((j -> 'post' ->> 'hora') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')::text, j -> 'post' ->> 'atualizado',
                                 j -> 'post' ->> 'grupo', j -> 'post' -> 'faq' -> 0 ->> 'pergunta', coalesce(j ->> 'arquivo_sha_conhecido', '-')),
                       concat_ws('|', pt, 'publicando', 'texto-de-teste-um', 'publicar', 'texto', 'previa', 'Texto de teste um', '<p>Corpo do teste um, sem o problema.</p>',
                                 'autora-de-teste', hoje_sp, 'true', hoje_sp, 'grupo-de-teste', 'Pergunta de teste?', '-'))
         || pg_temp.eh('o link a aplicar', concat_ws('|', jsonb_array_length(j -> 'links_de_entrada'), j -> 'links_de_entrada' -> 0 ->> 'id', j -> 'links_de_entrada' -> 0 ->> 'de_endereco',
                                                    j -> 'links_de_entrada' -> 0 ->> 'trecho_antes', j -> 'links_de_entrada' -> 0 ->> 'de_arquivo_sha'),
                       concat_ws('|', 1, lk, 'texto-antigo-de-teste', 'Frase única do texto antigo.', sha_a))
         || pg_temp.eh('a imagem', concat_ws('|', jsonb_array_length(j -> 'imagens'), j -> 'imagens' -> 0 ->> 'caminho', j -> 'imagens' -> 0 ->> 'descricao'),
                       '1|/img/teste-um.webp|Imagem de teste, com uma mesa e um caderno');
  x := j -> 'post' ->> 'hora';
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-1/tentativa-1')$q$, tx)));
  f := f || pg_temp.eh('a mesma execução repete', concat_ws('|', j ->> 'pedido', j -> 'post' ->> 'hora', j -> 'post' ->> 'publicado'), concat_ws('|', pt, x, hoje_sp))
         || pg_temp.eh('outra execução', pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-2/tentativa-1')$q$, tx)), 'ERRO MB072');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_pedidos(%s)', tx)));
  f := f || pg_temp.eh('a tela vê o andamento', concat_ws('|', j -> 0 ->> 'situacao', j -> 0 ->> 'execucao', ((j -> 0 ->> 'iniciado_em') is not null)::text, j -> 0 ->> 'publicado'),
                       concat_ws('|', 'publicando', 'execucao-1/tentativa-1', 'true', hoje_sp));
  select count(*)::text into y from blog.registro g where g.acao = 'pedido_publicando' and g.por = 'robo' and g.usuario is null and g.texto_id = tx;
  f := f || pg_temp.eh('registro do robô', y, '1');
  r := r || jsonb_build_object('r1', pg_temp.fim(f));

  -- r4, primeira parte: publicando há pouco não cancela
  f := pg_temp.eh('cancelar publicando há pouco', pg_temp.m1(format('select blog.cancelar_pedido(%s)', pt)), 'ERRO MB070');
  r := r || jsonb_build_object('r4', f);

  -- r2: o robô conclui
  select count(*) into i from blog.versoes;
  f := pg_temp.eh('commit fora do formato', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, 'abc', repeat('d', 40))$q$, pt)), 'ERRO 22023')
    || pg_temp.eh('sha do arquivo fora do formato', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), 'xyz')$q$, pt)), 'ERRO 22023')
    || pg_temp.eh('links fora do formato', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40), '[{"id":"um"}]')$q$, pt)), 'ERRO 22023')
    || pg_temp.eh('pedido inexistente', pg_temp.robo($q$select blog_publicacao.concluir_pedido(999999, repeat('c', 40), repeat('d', 40))$q$), 'ERRO P0002')
    || pg_temp.eh('concluir pedido que está na fila', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40))$q$, pn)), 'ERRO MB072');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40), '[{"id":%s,"arquivo_sha":"%s"},{"id":999999}]')$q$, pt, lk, repeat('e', 40))));
  f := f || pg_temp.eh('concluído', concat_ws('|', j ->> 'situacao', j ->> 'repetida', j ->> 'links_aplicados', j ->> 'links_ignorados', j ->> 'textos_a_conferir'), 'no_ar|false|1|[999999]|[]');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('o texto no ar',
                       concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'texto' ->> 'versao_no_ar', j -> 'texto' ->> 'versao_atual', j -> 'texto' ->> 'publicado', j -> 'texto' ->> 'hora',
                                 j -> 'texto' ->> 'atualizado', j -> 'texto' ->> 'conferir_com_o_site', coalesce(j -> 'ficha' ->> 'id', '-'), j -> 'pedido' ->> 'situacao',
                                 j -> 'pedido' ->> 'commit_sha', j ->> 'base_desatualizada'),
                       concat_ws('|', 'no_ar', v5, v6, hoje_sp, x, hoje_sp, 'false', '-', 'no_ar', repeat('c', 40), 'false'));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fi)));
  f := f || pg_temp.eh('a ficha fecha com a publicação', j ->> 'fechada_por', 'publicacao');
  -- o texto de origem do link: versão nova, de link, no ar; o rascunho aberto fica e passa a estar para trás
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_texto(%s)', sx)));
  sl := (j -> 'texto' ->> 'versao_no_ar')::bigint;
  f := f || pg_temp.eh('o texto de origem', concat_ws('|', (sl <> sv1)::text, j -> 'texto' ->> 'versao_atual', j -> 'no_ar' ->> 'origem', j -> 'no_ar' ->> 'congelada_por', j -> 'no_ar' ->> 'numero',
                                                     j ->> 'base_desatualizada', j -> 'texto' ->> 'publicado', j -> 'texto' ->> 'hora'),
                       concat_ws('|', 'true', sd2, 'link', 'link', 3, 'true', '2025-03-10', '09:30'));
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_versao(%s)', sl)));
  f := f || pg_temp.eh('a troca de frase repetida no banco', j ->> 'corpo',
                       '<p>Primeiro parágrafo.</p><p>Frase única do texto antigo, que leva ao <a href="/blog/texto-de-teste-um/">teste um</a>.</p><p>Frase repetida. Frase repetida.</p>');
  select concat_ws('|', t.arquivo_sha, t.conferir_com_o_site::text) into y from blog.textos t where t.id = sx;
  f := f || pg_temp.eh('o sha novo do arquivo de origem', y, repeat('e', 40) || '|false');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', tx)));
  select concat_ws('|', ((e ->> 'aplicado_em') is not null)::text, e ->> 'aplicado_no_pedido', e ->> 'vai_na_publicacao') into y from jsonb_array_elements(j) e where (e ->> 'id')::bigint = lk;
  f := f || pg_temp.eh('o link aplicado', y, concat_ws('|', 'true', pt, 'false'))
         || pg_temp.eh('decisão de link aplicado', pg_temp.m1(format('select blog.decidir_link(%s, false)', lk)), 'ERRO MB050');
  select count(*) - i into i from blog.versoes;
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40), '[{"id":%s}]')$q$, pt, lk)));
  f := f || pg_temp.eh('repetir a conclusão', concat_ws('|', j ->> 'situacao', j ->> 'repetida'), 'no_ar|true');
  select (select count(*) from blog.versoes) || '|' || i into y;
  f := f || pg_temp.eh('repetir não cria versão', (split_part(y, '|', 2) = '1')::text, 'true')
         || pg_temp.eh('concluir com outro commit', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('f', 40), repeat('d', 40))$q$, pt)), 'ERRO MB072')
         || pg_temp.eh('pegar texto sem pedido aberto', pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-3')$q$, tx)), 'ERRO P0002');
  select string_agg(g.acao, ',' order by g.id) into y from blog.registro g where g.por = 'robo' and g.usuario is null and g.email is null;
  f := f || pg_temp.eh('o que o robô registrou', y, 'pedido_publicando,link_aplicado,pedido_no_ar');
  r := r || jsonb_build_object('r2', pg_temp.fim(f));

  -- r3: o texto antigo mudou no ar depois do pedido de correção
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-4')$q$, sx)));
  f := pg_temp.eh('o pedido fecha sozinho', concat_ws('|', j ->> 'pedido', j ->> 'situacao', j ->> 'etapa', (j ? 'post')::text), concat_ws('|', ps, 'falhou', 'base_desatualizada', 'false'));
  j := pg_temp.js(pg_temp.m2(format('select blog.listar_pedidos(%s)', sx)));
  f := f || pg_temp.eh('a tela vê o motivo', concat_ws('|', j -> 0 ->> 'situacao', j -> 0 ->> 'etapa_falha', ((j -> 0 ->> 'motivo_falha') like 'O texto no ar mudou%')::text), 'falhou|base_desatualizada|true')
         || pg_temp.eh('pedir de novo sem trazer a mudança', pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd2)), 'ERRO MB013')
         || pg_temp.eh('dizer que trouxe uma versão que não está no ar', pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{}', false, %s)$q$, sx, sd2, sv1)), 'ERRO MB013');
  -- abrir versão nova sem trazer a mudança não põe o rascunho em dia
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"descricao":"Descrição antiga, corrigida de novo"}')$q$, sx, sd2)));
  sd4 := (j ->> 'versao')::bigint;
  ck2 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', '[]')$q$, sd4)));
  x := pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, ck2));
  f := f || pg_temp.eh('versão nova sem trazer a mudança', pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd4)), 'ERRO MB013');
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, %L, false, %s)$q$, sx, sd4,
    '{"corpo":"<p>Primeiro parágrafo.</p><p>Frase única do texto antigo, que leva ao <a href=\"/blog/texto-de-teste-um/\">teste um</a>.</p><p>Frase repetida. Frase repetida.</p>"}', sl)));
  sd4 := (j ->> 'versao')::bigint;
  f := f || pg_temp.eh('trouxe a mudança', j ->> 'nova', 'true');
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_texto(%s)', sx)));
  f := f || pg_temp.eh('o rascunho em dia', concat_ws('|', j ->> 'base_desatualizada', j -> 'versao' ->> 'base_no_ar'), 'false|' || sl);
  ck2 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', '[]')$q$, sd4)));
  x := pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, ck2));
  j := pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd4)));
  ps2 := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('o pedido novo passa', concat_ws(',', (ps2 > ps)::text, j ->> 'tipo'), 'true,atualizar');
  r := r || jsonb_build_object('r3', pg_temp.fim(f));

  -- r4: cancelar
  f := r ->> 'r4';
  f := f || pg_temp.eh('cancela na fila', pg_temp.m1(format($q$select blog.cancelar_pedido(%s, 'pedido por engano')$q$, ps2)), '');
  j := pg_temp.js(pg_temp.m2(format('select blog.listar_pedidos(%s)', sx)));
  f := f || pg_temp.eh('o cancelado', concat_ws('|', j -> 0 ->> 'situacao', j -> 0 ->> 'etapa_falha', j -> 0 ->> 'motivo_falha', j -> 0 ->> 'cancelado_por'),
                       format('falhou|cancelado|Cancelado por %s: pedido por engano.|%s', e_m1, e_m1))
         || pg_temp.eh('cancelar de novo', pg_temp.m1(format('select blog.cancelar_pedido(%s)', ps2)), 'ERRO MB071')
         || pg_temp.eh('cancelar pedido no ar', pg_temp.m1(format('select blog.cancelar_pedido(%s)', pt)), 'ERRO MB071')
         || pg_temp.eh('cancelar pedido inexistente', pg_temp.m1('select blog.cancelar_pedido(999999)'), 'ERRO P0002');
  j := pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd4)));
  ps3 := (j ->> 'pedido')::bigint;
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-5')$q$, sx)));
  f := f || pg_temp.eh('correção não muda data', concat_ws('|', j ->> 'situacao', j -> 'post' ->> 'publicado', j -> 'post' ->> 'hora', coalesce(j -> 'post' ->> 'atualizado', '-'), j ->> 'arquivo_sha_conhecido'),
                       concat_ws('|', 'publicando', '2025-03-10', '09:30', '-', repeat('e', 40)))
         || pg_temp.eh('publicando há pouco', pg_temp.m2(format('select blog.cancelar_pedido(%s)', ps3)), 'ERRO MB070');
  update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = ps3;
  f := f || pg_temp.eh('preso há 31 minutos', pg_temp.m2(format('select blog.cancelar_pedido(%s)', ps3)), '');
  j := pg_temp.js(pg_temp.m2(format('select blog.listar_pedidos(%s)', sx)));
  f := f || pg_temp.eh('o preso, cancelado', concat_ws('|', j -> 0 ->> 'situacao', j -> 0 ->> 'motivo_falha'), format('falhou|Cancelado por %s.', e_m2))
         || pg_temp.eh('concluir o cancelado', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40))$q$, ps3)), 'ERRO MB072');
  -- e o pedido seguinte vai até o fim
  j := pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, sx, sd4)));
  ps3 := (j ->> 'pedido')::bigint;
  x := pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-6')$q$, sx));
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('1', 40), repeat('2', 40))$q$, ps3)));
  f := f || pg_temp.eh('a correção vai ao ar', concat_ws('|', j ->> 'situacao', j ->> 'textos_a_conferir'), 'no_ar|[]');
  j := pg_temp.js(pg_temp.m2(format('select blog.ler_texto(%s)', sx)));
  f := f || pg_temp.eh('o texto antigo depois da correção', concat_ws('|', j -> 'texto' ->> 'versao_no_ar', j -> 'texto' ->> 'publicado', j -> 'texto' ->> 'hora', coalesce(j -> 'texto' ->> 'atualizado', '-'),
                                                                     j -> 'no_ar' ->> 'descricao'),
                       concat_ws('|', sd4, '2025-03-10', '09:30', '-', 'Descrição antiga, corrigida de novo'));
  r := r || jsonb_build_object('r4', pg_temp.fim(f));

  -- r5: a falha
  f := pg_temp.eh('etapa fora do formato', pg_temp.robo(format($q$select blog_publicacao.falhar_pedido(%s, 'Etapa Ruim', 'Motivo.')$q$, pn)), 'ERRO 22023')
    || pg_temp.eh('falha sem motivo', pg_temp.robo(format($q$select blog_publicacao.falhar_pedido(%s, 'gravar_arquivo', '  ')$q$, pn)), 'ERRO 22023')
    || pg_temp.eh('falha de pedido inexistente', pg_temp.robo($q$select blog_publicacao.falhar_pedido(999999, 'gravar_arquivo', 'Motivo.')$q$), 'ERRO P0002')
    || pg_temp.eh('falha de pedido no ar', pg_temp.robo(format($q$select blog_publicacao.falhar_pedido(%s, 'gravar_arquivo', 'Motivo.')$q$, pt)), 'ERRO MB072')
    || pg_temp.eh('falha', pg_temp.robo(format($q$select blog_publicacao.falhar_pedido(%s, 'gravar_arquivo', 'O repositório do site recusou a gravação.')$q$, pn)), '')
    || pg_temp.eh('falha de novo', pg_temp.robo(format($q$select blog_publicacao.falhar_pedido(%s, 'outra_etapa', 'Outro motivo.')$q$, pn)), '');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', nx)));
  f := f || pg_temp.eh('o texto fica como estava', concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'pedido' ->> 'situacao', j -> 'pedido' ->> 'etapa_falha', j -> 'pedido' ->> 'motivo_falha',
                                                            j -> 'ficha' ->> 'id'),
                       concat_ws('|', 'rascunho', 'falhou', 'gravar_arquivo', 'O repositório do site recusou a gravação.', fn));
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, nx, nv1)));
  pn := (j ->> 'pedido')::bigint;
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-7')$q$, nx)));
  f := f || pg_temp.eh('quem assina é a MOTIM', concat_ws('|', j -> 'post' -> 'autor', jsonb_array_length(j -> 'links_de_entrada'), jsonb_array_length(j -> 'imagens')), 'null|0|0');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('3', 64), repeat('4', 64))$q$, pn)));
  f := f || pg_temp.eh('pedir de novo depois da falha', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados'), 'no_ar|0');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', nx)));
  f := f || pg_temp.eh('a notícia no ar', concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'texto' ->> 'publicado'), 'no_ar|' || hoje_sp);
  r := r || jsonb_build_object('r5', pg_temp.fim(f));

  -- u1: correção pequena no texto que acabou de ir ao ar, com o rascunho aberto durante o pedido (v6)
  f := pg_temp.eh('texto de atualização sem checagem neste modo', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, tx, v6)), 'ERRO MB005');
  ck2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', %L)$q$, v6, itens_limpos)));
  x := pg_temp.m1(format('select blog.assinar_leitura(%s, %L, %L)', ck2, codigos, 'Pessoa de Teste Um'));
  f := f || pg_temp.eh('a checagem de correção não serve ao modo texto', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto', 'Mudei.')$q$, tx, v6)), 'ERRO MB005');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, tx, v6)));
  pu := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('a correção vira pedido sem ficha', concat_ws(',', (pu > 0)::text, j ->> 'tipo'), 'true,atualizar');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_pedidos(%s, 1)', tx)));
  f := f || pg_temp.eh('o pedido de correção', concat_ws('|', jsonb_array_length(j), j -> 0 ->> 'modo', coalesce(j -> 0 ->> 'ficha', '-')), '1|correcao|-');
  select t.hora into x from blog.textos t where t.id = tx;
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-8')$q$, tx)));
  f := f || pg_temp.eh('a correção mantém as datas', concat_ws('|', j -> 'post' ->> 'publicado', j -> 'post' ->> 'hora', j -> 'post' ->> 'atualizado', j ->> 'arquivo_sha_conhecido', jsonb_array_length(j -> 'links_de_entrada')),
                       concat_ws('|', hoje_sp, x, hoje_sp, repeat('d', 40), 0));
  -- o link que já foi ao site não é aplicado de novo
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('5', 40), repeat('6', 40), '[{"id":%s}]')$q$, pu, lk)));
  f := f || pg_temp.eh('link já aplicado é ignorado', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', j ->> 'links_ignorados', j ->> 'textos_a_conferir'), format('no_ar|0|[%s]|[]', lk));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('a correção no ar', concat_ws('|', j -> 'texto' ->> 'versao_no_ar', j -> 'no_ar' ->> 'numero', j -> 'versao' ->> 'corpo'),
                       concat_ws('|', v6, 6, '<p>Corpo do teste um, com uma correção feita depois do pedido.</p>'));
  r := r || jsonb_build_object('u1', pg_temp.fim(f));

  -- u2: atualização de conteúdo
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{}', true)$q$, tx, v6)));
  v7 := (j ->> 'versao')::bigint;
  ck2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', '[]')$q$, v7)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, ck2));
  f := pg_temp.eh('atualização sem ficha', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto', 'Mudei o segundo parágrafo.')$q$, tx, v7)), 'ERRO MB008');
  fa := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', ficha_cheia || '{"natureza":"atualizacao","titulo_provisorio":"Atualização do teste um"}')));
  -- um rascunho para o MB033
  f_op := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', ficha_cheia || '{"tipo_texto":"opiniao"}')));
  x := pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, f_op));
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', f_op)));
  rx := (j ->> 'texto')::bigint;
  f := f || pg_temp.eh('novo em ficha de atualização', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, fa)), 'ERRO MB032')
         || pg_temp.eh('atualizar sem texto', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'atualizar')$q$, fa)), 'ERRO 22023')
         || pg_temp.eh('atualizar texto que não está no ar', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'atualizar', %s)$q$, fa, rx)), 'ERRO MB033')
         || pg_temp.eh('atualizar texto inexistente', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'juntar', 999999)$q$, fa)), 'ERRO MB033')
         || pg_temp.eh('decide atualizar', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'atualizar', %s)$q$, fa, tx)), '');
  fb := pg_temp.n(pg_temp.m2(format('select blog.salvar_ficha(null, %L)', ficha_cheia || '{"natureza":"atualizacao"}')));
  f := f || pg_temp.eh('segunda ficha aberta para o mesmo texto', pg_temp.m2(format($q$select blog.registrar_decisao_parecido(%s, 'juntar', %s)$q$, fb, tx)), 'ERRO MB034');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('a ficha de atualização do texto', concat_ws('|', j -> 'ficha' ->> 'id', j -> 'ficha' ->> 'decisao', j -> 'ficha' ->> 'completa', j -> 'ficha' ->> 'texto_nasceu_daqui'),
                       concat_ws('|', fa, 'atualizar', 'true', 'false'))
         || pg_temp.eh('sem dizer o que mudou', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, tx, v7)), 'ERRO MB011')
         || pg_temp.eh('o que mudou em branco', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto', '   ')$q$, tx, v7)), 'ERRO MB011')
         || pg_temp.eh('conteúdo igual ao que está no ar', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto', 'Não mudei nada.')$q$, tx, v7)), 'ERRO MB012');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"corpo":"<p>Corpo do teste um, atualizado com um parágrafo novo.</p>"}')$q$, tx, v7)));
  v8 := (j ->> 'versao')::bigint;
  ck2 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', '[]')$q$, v8)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, ck2));
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto', '  Atualizei o segundo parágrafo.  ')$q$, tx, v8)));
  pu := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('a atualização vira pedido', concat_ws(',', (pu > 0)::text, j ->> 'tipo'), 'true,atualizar');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_pedidos(%s, 1)', tx)));
  f := f || pg_temp.eh('o pedido de atualização', concat_ws('|', j -> 0 ->> 'modo', j -> 0 ->> 'ficha', j -> 0 ->> 'o_que_mudou'), concat_ws('|', 'texto', fa, 'Atualizei o segundo parágrafo.'))
         || pg_temp.eh('descartar ficha com pedido aberto', pg_temp.m1(format('select blog.descartar_ficha(%s)', fa)), 'ERRO MB002')
         || pg_temp.eh('trocar a natureza da ficha com pedido aberto', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"natureza":"novo"}')$q$, fa)), 'ERRO MB002')
         || pg_temp.eh('apontar a ficha para outro texto com pedido aberto', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'juntar', %s)$q$, fa, sx)), 'ERRO MB002');
  -- a data de publicação fica; só "atualizado" anda. Para provar, o texto finge ter sido publicado antes.
  set local session_replication_role = replica;
  update blog.textos set publicado = date '2026-11-03', atualizado = date '2026-11-03', hora = '08:15' where id = tx;
  set local session_replication_role = origin;
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-9')$q$, tx)));
  f := f || pg_temp.eh('a atualização muda só "atualizado"', concat_ws('|', j -> 'post' ->> 'publicado', j -> 'post' ->> 'hora', j -> 'post' ->> 'atualizado'), concat_ws('|', '2026-11-03', '08:15', hoje_sp));
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('7', 40), repeat('8', 40))$q$, pu)));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', tx)));
  f := f || pg_temp.eh('o texto atualizado', concat_ws('|', j -> 'texto' ->> 'versao_no_ar', j -> 'texto' ->> 'publicado', j -> 'texto' ->> 'hora', j -> 'texto' ->> 'atualizado', coalesce(j -> 'ficha' ->> 'id', '-')),
                       concat_ws('|', v8, '2026-11-03', '08:15', hoje_sp, '-'));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', fa)));
  f := f || pg_temp.eh('a ficha de atualização fecha', j ->> 'fechada_por', 'publicacao')
         || pg_temp.eh('agora a segunda ficha pode', pg_temp.m2(format($q$select blog.registrar_decisao_parecido(%s, 'juntar', %s)$q$, fb, tx)), '');
  r := r || jsonb_build_object('u2', pg_temp.fim(f));

  -- r6: a imagem de capa; e, com o pedido na fila, o texto de origem do link muda no ar
  j := pg_temp.js(pg_temp.dono_v(format($q$select blog.importar_do_site('origem-de-teste-seis', '{"titulo":"Origem do teste seis","corpo":"<p>Frase da origem do teste seis.</p>","imagem":"/img/capa-antiga.webp","publicado":"2025-04-01"}', %L)$q$, repeat('b', 40))));
  ox := (j ->> 'texto')::bigint; ov := (j ->> 'versao')::bigint;
  f6 := pg_temp.n(pg_temp.m1(format('select blog.salvar_ficha(null, %L)', ficha_cheia || '{"titulo_provisorio":"Texto de teste seis"}')));
  x := pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, f6));
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', f6)));
  yx := (j ->> 'texto')::bigint; yv := (j ->> 'versao')::bigint;
  x := pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"titulo":"Texto de teste seis","corpo":"<p>Corpo do teste seis.</p>","imagem":"/img/teste-seis.webp"}')$q$, yx, yv));
  x := pg_temp.m1(format($q$select blog.definir_endereco(%s, 'texto-de-teste-seis')$q$, yx));
  l6 := pg_temp.n(pg_temp.m1(format($q$select blog.sugerir_link('{"de_texto":%s,"para_texto":%s,"trecho_antes":"Frase da origem do teste seis.","trecho_depois":"Frase da origem do teste seis, com <a href=\"/blog/texto-de-teste-seis/\">link</a>.","por_maquina":false}')$q$, ox, yx)));
  f := pg_temp.eh('aceita o link do seis', pg_temp.m2(format('select blog.decidir_link(%s, true)', l6)), '')
    || pg_temp.eh('registra a capa', (pg_temp.n(pg_temp.m1(format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/teste-seis.webp","descricao":"Imagem do teste seis","origem_tipo":"propria"}')$q$, yx))) > 0)::text, 'true');
  c6 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 2, 'texto', 'regras-2', '[]')$q$, yv)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, c6));
  f := f || pg_temp.eh('capa sem descrição no texto', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, yx, yv)), 'ERRO MB015');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 2, '{"imagem":"/img/sem-registro.webp","imagem_descricao":"Imagem do teste seis"}')$q$, yx, yv)));
  yv := (j ->> 'versao')::bigint;
  c6 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', '[]')$q$, yv)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, c6));
  f := f || pg_temp.eh('capa sem registro de origem', pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, yx, yv)), 'ERRO MB015');
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"imagem":"/img/teste-seis.webp"}')$q$, yx, yv)));
  yv := (j ->> 'versao')::bigint;
  c6 := pg_temp.n(pg_temp.m1(format($q$select blog.registrar_checagem(%s, 1, 'texto', 'regras-2', '[]')$q$, yv)));
  x := pg_temp.m1(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Um')$q$, c6));
  j := pg_temp.js(pg_temp.m1(format($q$select blog.pedir_publicacao(%s, %s, 'texto')$q$, yx, yv)));
  p6 := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('com a capa descrita e registrada, vira pedido', concat_ws(',', (p6 > 0)::text, j ->> 'tipo'), 'true,publicar');
  -- a origem muda no ar: uma correção pequena tira a frase do link. A capa antiga, igual à que está no ar, não barra.
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"corpo":"<p>A origem do teste seis mudou.</p>"}')$q$, ox, ov)));
  ov := (j ->> 'versao')::bigint;
  c6 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', '[]')$q$, ov)));
  x := pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, c6));
  j := pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, ox, ov)));
  po := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('capa antiga sem registro não barra a correção', concat_ws(',', (po > 0)::text, j ->> 'tipo'), 'true,atualizar');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-6a')$q$, ox)));
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('7', 40), repeat('9', 40))$q$, po)));
  f := f || pg_temp.eh('a origem mudou no ar', j ->> 'situacao', 'no_ar');
  j := pg_temp.js(pg_temp.robo(format($q$select blog_publicacao.pegar_pedido(%s, 'execucao-6b')$q$, yx)));
  f := f || pg_temp.eh('o robô não leva texto novo sem link', concat_ws('|', j ->> 'situacao', j ->> 'etapa', j ->> 'pedido', (j ? 'post')::text), concat_ws('|', 'falhou', 'sem_link', p6, 'false'));
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', yx)));
  f := f || pg_temp.eh('o texto segue rascunho, com o motivo',
                       concat_ws('|', j -> 'texto' ->> 'situacao', j -> 'pedido' ->> 'situacao', j -> 'pedido' ->> 'etapa_falha', ((j -> 'pedido' ->> 'motivo_falha') like 'O link de entrada deixou de valer%')::text),
                       'rascunho|falhou|sem_link|true');
  select count(*)::text into y from blog.registro g where g.acao = 'pedido_falhou' and g.por = 'robo' and g.texto_id = yx and g.detalhe ->> 'etapa' = 'sem_link';
  f := f || pg_temp.eh('registro da falha', y, '1');
  r := r || jsonb_build_object('r6', pg_temp.fim(f));

  -- g1: os gatilhos, como o dono, direto na tabela
  j := pg_temp.js(pg_temp.m2(format($q$select blog.salvar_rascunho(%s, %s, 1, '{"corpo":"<p>Outra mudança.</p>"}')$q$, tx, v8)));
  ck2 := pg_temp.n(pg_temp.m2(format($q$select blog.registrar_checagem(%s, 1, 'correcao', 'regras-2', '[]')$q$, (j ->> 'versao')::bigint)));
  x := pg_temp.m2(format($q$select blog.assinar_leitura(%s, '{}', 'Pessoa de Teste Dois')$q$, ck2));
  pu := (pg_temp.js(pg_temp.m2(format($q$select blog.pedir_publicacao(%s, %s, 'correcao')$q$, tx, (j ->> 'versao')::bigint))) ->> 'pedido')::bigint;
  f := pg_temp.eh('pedido aberto para o teste', (pu > 0)::text, 'true');
  foreach c in array array[
    format('delete from blog.versoes where id = %s', v1) || '|MB090',
    format('delete from blog.textos where id = %s', rx) || '|MB090',
    format('delete from blog.pedidos where id = %s', pu) || '|MB090',
    $q$update blog.registro set acao = 'outra_acao'$q$ || '|MB090',
    'delete from blog.registro' || '|MB090',
    'truncate blog.registro' || '|MB090',
    $q$update blog.checagens set modo = 'correcao'$q$ || '|MB090',
    'delete from blog.checagem_itens' || '|MB090',
    $q$update blog.checagem_itens set nivel = 'informa' where nivel = 'barra'$q$ || '|MB090',
    $q$update blog.leituras set nome = 'Outro Nome'$q$ || '|MB090',
    'delete from blog.leituras' || '|MB090',
    format($q$update blog.versoes set corpo = 'trocado' where id = %s$q$, v5) || '|MB091',
    format('update blog.versoes set congelada_em = null, congelada_por = null where id = %s', v5) || '|MB091',
    format('update blog.versoes set numero = 99 where id = %s', (j ->> 'versao')::bigint) || '|MB091',
    format($q$update blog.pedidos set situacao = 'na_fila', concluido_em = null, commit_sha = null, arquivo_sha = null where id = %s$q$, pt) || '|MB092',
    format($q$update blog.pedidos set motivo_falha = 'Outro motivo.' where id = %s$q$, ps) || '|MB092',
    format($q$update blog.pedidos set situacao = 'no_ar', iniciado_em = now(), publicado = current_date, concluido_em = now(), commit_sha = repeat('a', 40), arquivo_sha = repeat('a', 40) where id = %s$q$, pu) || '|MB092',
    format('update blog.pedidos set versao_id = %s where id = %s', v8, pu) || '|MB092',
    format($q$update blog.pedidos set o_que_mudou = 'outra coisa' where id = %s$q$, pu) || '|MB092',
    format($q$update blog.textos set endereco = 'endereco-trocado' where id = %s$q$, tx) || '|MB093',
    format($q$update blog.textos set publicado = date '2020-01-01' where id = %s$q$, tx) || '|MB093',
    format($q$update blog.textos set hora = '23:59' where id = %s$q$, tx) || '|MB093',
    format($q$update blog.textos set situacao = 'rascunho', versao_no_ar_id = null where id = %s$q$, tx) || '|MB093',
    format($q$update blog.textos set origem = 'site' where id = %s$q$, tx) || '|MB093',
    format('update blog.textos set versao_atual_id = %s where id = %s', sv1, tx) || '|MB093',
    format('update blog.textos set versao_no_ar_id = %s where id = %s', (j ->> 'versao')::bigint, rx) || '|MB093',
    format('update blog.textos set versao_no_ar_id = %s where id = %s', v2, tx) || '|MB093'] loop
    f := f || pg_temp.eh(split_part(c, '|', 1), pg_temp.dono(split_part(c, '|', 1)), 'ERRO ' || split_part(c, '|', 2));
  end loop;
  f := f || pg_temp.eh('endereço de texto publicado, pela função', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'endereco-trocado')$q$, tx)), 'ERRO MB093')
         || pg_temp.eh('salvar por cima de versão congelada não a muda',
                       (select v.corpo from blog.versoes v where v.id = v5), '<p>Corpo do teste um, sem o problema.</p>');
  r := r || jsonb_build_object('g1', pg_temp.fim(f));

  -- n1: números e fontes
  n1 := pg_temp.n(pg_temp.m1($q$select blog.salvar_numero(null, '{"valor":" 42% ","o_que_mede":"Parte inventada de um todo inventado"}')$q$));
  j := pg_temp.js(pg_temp.m1('select blog.listar_numeros()'));
  f := pg_temp.eh('número sem fonte', concat_ws('|', jsonb_array_length(j), j -> 0 ->> 'valor', j -> 0 ->> 'falta', j -> 0 ->> 'exemplo_de_conta', j -> 0 ->> 'registrado_por'),
                  format('1|42%%|["fonte_tipo", "fonte_nome", "periodo"]|false|%s', e_m1))
    || pg_temp.eh('número sem valor', pg_temp.m1($q$select blog.salvar_numero(null, '{"o_que_mede":"x"}')$q$), 'ERRO 22023')
    || pg_temp.eh('número inexistente', pg_temp.m1($q$select blog.salvar_numero(999999, '{"valor":"1"}')$q$), 'ERRO P0002')
    || pg_temp.eh('exemplo de conta', pg_temp.m2(format($q$select blog.salvar_numero(%s, '{"exemplo_de_conta":true}')$q$, n1)), n1::text);
  j := pg_temp.js(pg_temp.m1('select blog.listar_numeros()'));
  f := f || pg_temp.eh('exemplo de conta não pede fonte', concat_ws('|', j -> 0 ->> 'falta', j -> 0 ->> 'exemplo_de_conta'), '[]|true')
         || pg_temp.eh('fonte pública', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"exemplo_de_conta":false,"fonte_tipo":"publica","fonte_nome":"Pesquisa inventada","periodo":"2026"}')$q$, n1)), n1::text);
  j := pg_temp.js(pg_temp.m1('select blog.listar_numeros()'));
  f := f || pg_temp.eh('fonte pública pede o link', j -> 0 ->> 'falta', '["fonte_url"]')
         || pg_temp.eh('link sem https', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"fonte_url":"http://pesquisa-inventada.example/2026"}')$q$, n1)), 'ERRO 23514')
         || pg_temp.eh('tipo de fonte fora da lista', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"fonte_tipo":"ouvi-dizer"}')$q$, n1)), 'ERRO 23514')
         || pg_temp.eh('link', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"fonte_url":"https://pesquisa-inventada.example/2026"}')$q$, n1)), n1::text);
  j := pg_temp.js(pg_temp.m1('select blog.listar_numeros()'));
  f := f || pg_temp.eh('fonte pública completa', j -> 0 ->> 'falta', '[]')
         || pg_temp.eh('dado de cliente', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"fonte_tipo":"cliente"}')$q$, n1)), n1::text);
  j := pg_temp.js(pg_temp.m1('select blog.listar_numeros()'));
  f := f || pg_temp.eh('dado de cliente pede autorização', j -> 0 ->> 'falta', '["autorizado_por", "autorizado_em"]')
         || pg_temp.eh('autorização', pg_temp.m1(format($q$select blog.salvar_numero(%s, '{"autorizado_por":"Pessoa de Teste","autorizado_em":"2026-12-01"}')$q$, n1)), n1::text);
  uso1 := pg_temp.n(pg_temp.m1(format($q$select blog.usar_numero(%s, %s, ' segundo parágrafo ')$q$, n1, tx)));
  uso2 := pg_temp.n(pg_temp.m2(format('select blog.usar_numero(%s, %s)', n1, sx)));
  f := f || pg_temp.eh('usar de novo não duplica', pg_temp.m2(format($q$select blog.usar_numero(%s, %s, 'segundo parágrafo')$q$, n1, tx)), uso1::text)
         || pg_temp.eh('usar número inexistente', pg_temp.m1(format('select blog.usar_numero(999999, %s)', tx)), 'ERRO P0002')
         || pg_temp.eh('usar em texto inexistente', pg_temp.m1(format('select blog.usar_numero(%s, 999999)', n1)), 'ERRO P0002');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_numeros(%s)', tx)));
  select string_agg(concat_ws(':', e ->> 'endereco', e ->> 'onde'), ';' order by (e ->> 'id')::bigint) into x from jsonb_array_elements(j -> 0 -> 'usos') e;
  f := f || pg_temp.eh('onde o número é usado', concat_ws('|', jsonb_array_length(j), j -> 0 ->> 'falta', x), '1|[]|texto-de-teste-um:segundo parágrafo;texto-antigo-de-teste:')
         || pg_temp.eh('texto sem número', pg_temp.m1(format('select blog.listar_numeros(%s)', nx)), '[]')
         || pg_temp.eh('deixa de usar', pg_temp.m1(format('select blog.deixar_de_usar_numero(%s)', uso2)), '')
         || pg_temp.eh('deixa de usar de novo', pg_temp.m1(format('select blog.deixar_de_usar_numero(%s)', uso2)), 'ERRO P0002')
         || pg_temp.eh('o texto antigo fica sem o número', pg_temp.m1(format('select blog.listar_numeros(%s)', sx)), '[]');
  r := r || jsonb_build_object('n1', pg_temp.fim(f));

  -- l1: as leituras da tela
  j := pg_temp.js(pg_temp.m2('select blog.listar_textos()'));
  select concat_ws('|', e ->> 'endereco', e ->> 'situacao', e ->> 'titulo', e ->> 'autor', e ->> 'tem_mudanca_a_publicar', e -> 'pedido' ->> 'situacao',
                   e -> 'ficha' ->> 'natureza', e ->> 'publicado') into x
    from jsonb_array_elements(j) e where (e ->> 'id')::bigint = tx;
  f := pg_temp.eh('o texto na lista', x, 'texto-de-teste-um|no_ar|Texto de teste um|autora-de-teste|true|na_fila|atualizacao|2026-11-03')
    || pg_temp.eh('a lista traz todos e não traz o corpo', concat_ws('|', jsonb_array_length(j), (j::text like '%"corpo"%')::text, (j::text like '%Corpo do teste%')::text), '6|false|false')
    || pg_temp.eh('texto inexistente', pg_temp.m1('select blog.ler_texto(999999)'), 'ERRO P0002')
    || pg_temp.eh('ficha inexistente', pg_temp.m1('select blog.ler_ficha(999999)'), 'ERRO P0002')
    || pg_temp.eh('links de texto sem link', pg_temp.m1(format('select blog.listar_links(%s)', rx)), '[]')
    || pg_temp.eh('versões de texto inexistente', pg_temp.m1('select blog.listar_versoes(999999)'), '[]');
  j := pg_temp.js(pg_temp.m1('select blog.listar_pedidos(null, 2)'));
  f := f || pg_temp.eh('os pedidos, do mais novo', concat_ws('|', jsonb_array_length(j), j -> 0 ->> 'id', j -> 0 ->> 'endereco'), concat_ws('|', 2, pu, 'texto-de-teste-um'));
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_registro(%s, 1000)', tx)));
  select coalesce(string_agg(a, ','), '-') into x
    from unnest(array['texto_criado', 'versao_criada', 'endereco_definido', 'checagem_registrada', 'leitura_assinada', 'autoria_ok',
                      'autoria_ok_revogado', 'imagem_registrada', 'imagem_corrigida', 'imagem_removida', 'pedido_criado',
                      'pedido_publicando', 'pedido_no_ar', 'numero_usado', 'ficha_decisao']) a
   where a not in (select e ->> 'acao' from jsonb_array_elements(j) e);
  f := f || pg_temp.eh('ações que faltam no registro do texto', x, '-');
  select coalesce(string_agg(a, ','), '-') into x
    from unnest(array['texto_importado', 'link_sugerido', 'link_recusado', 'link_aceito', 'link_aplicado', 'pedido_cancelado',
                      'pedido_falhou']) a
   where a not in (select e ->> 'acao' from jsonb_array_elements(pg_temp.js(pg_temp.m1(format('select blog.listar_registro(%s, 1000)', sx)))) e);
  f := f || pg_temp.eh('ações que faltam no registro do texto antigo', x, '-');
  select count(*)::text into x from jsonb_array_elements(pg_temp.js(pg_temp.m1('select blog.listar_registro(null, 3)'))) e;
  f := f || pg_temp.eh('o registro respeita o limite', x, '3');
  select concat_ws('|', e ->> 'por', e ->> 'conta', ((e ->> 'quando') is not null)::text, (e -> 'detalhe' ->> 'pedido')) into x
    from jsonb_array_elements(j) e where e ->> 'acao' = 'pedido_criado' order by (e ->> 'id')::bigint limit 1;
  f := f || pg_temp.eh('quem pediu, no registro', x, concat_ws('|', 'conta', e_m1, 'true', pt));
  select count(*)::text into x from blog.registro g
   where g.detalhe::text ~* '(corpo do teste|frase única|título com espaço|pessoa de teste|autora de teste)';
  f := f || pg_temp.eh('o registro não guarda texto nem nome', x, '0');
  select count(*)::text into x from blog.registro g where (g.por = 'conta') <> (g.usuario is not null and g.email like '%@motim.cc');
  f := f || pg_temp.eh('toda linha de conta tem a conta', x, '0');
  r := r || jsonb_build_object('l1', pg_temp.fim(f));

  -- c1: a ficha de notícia da casa que vira outro tipo depois de o texto nascer
  cf := pg_temp.n(pg_temp.m1($q$select blog.salvar_ficha(null, '{"titulo_provisorio":"Notícia que vira definição","tipo_texto":"noticia_da_casa","natureza":"novo","angulo":"Ângulo de teste","prova":"Prova de teste"}')$q$));
  j := pg_temp.js(pg_temp.m1(format('select blog.criar_texto(%s)', cf)));
  ca := (j ->> 'texto')::bigint;
  f := pg_temp.eh('a notícia nasce sem decisão', (ca > 0)::text, 'true')
    || pg_temp.eh('a ficha vira definição', pg_temp.m1(format($q$select blog.salvar_ficha(%s, '{"tipo_texto":"definicao","perguntas":["Pergunta de teste?"],"termo_principal":"termo de teste","leitor":"Pessoa de teste","momento":"Quando está testando","pagina_principal":"/guia-de-teste/","pagina_destino":"/servico-de-teste/"}')$q$, cf)), cf::text);
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', cf)));
  f := f || pg_temp.eh('só falta a decisão', concat_ws('|', j ->> 'falta', j ->> 'completa'), '["decisao_sobre_parecido"]|false')
         || pg_temp.eh('atualizar não vale na ficha de onde o texto nasceu', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'atualizar', %s)$q$, cf, sx)), 'ERRO MB031')
         || pg_temp.eh('juntar também não', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'juntar', %s)$q$, cf, sx)), 'ERRO MB031')
         || pg_temp.eh('novo vale', pg_temp.m2(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, cf)), '');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', ca)));
  f := f || pg_temp.eh('a ficha segue no texto, decidida e completa',
                       concat_ws('|', j -> 'ficha' ->> 'id', j -> 'ficha' ->> 'decisao', j -> 'ficha' ->> 'decisao_por', j -> 'ficha' ->> 'completa', j -> 'ficha' ->> 'texto_nasceu_daqui'),
                       concat_ws('|', cf, 'novo', e_m2, 'true', 'true'))
         || pg_temp.eh('a decisão registrada não muda', pg_temp.m1(format($q$select blog.registrar_decisao_parecido(%s, 'novo')$q$, cf)), 'ERRO MB031');
  select concat_ws('|', g.texto_id, g.detalhe ->> 'decisao') into x from blog.registro g where g.acao = 'ficha_decisao' and (g.detalhe ->> 'ficha')::bigint = cf;
  f := f || pg_temp.eh('a decisão fica no registro do texto', x, ca || '|novo')
         || pg_temp.eh('endereço', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'noticia-que-vira-definicao')$q$, ca)), '')
         || pg_temp.eh('como definição, o texto pede link', pg_temp.pedir(ca, 'texto', '{"titulo":"Notícia que vira definição","corpo":"<p>Corpo de teste.</p>"}'), 'ERRO MB009');
  cb := pg_temp.imp('origem-da-definicao', '<p>Frase da origem da definição.</p>');
  cl := pg_temp.link(cb, ca, 'Frase da origem da definição.', 'Frase da origem da <a href="/blog/noticia-que-vira-definicao/">definição</a>.');
  x := pg_temp.m2(format('select blog.decidir_link(%s, true)', cl));
  j := pg_temp.js(pg_temp.pedir(ca, 'texto'));
  cp := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('com o link, vira pedido', concat_ws(',', (cp > 0)::text, j ->> 'tipo'), 'true,publicar');
  j := pg_temp.pegar(ca, 'execucao-c1');
  j := pg_temp.concluir(cp, format('[{"id":%s}]', cl));
  f := f || pg_temp.eh('e vai ao ar', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', j ->> 'textos_a_conferir'), 'no_ar|1|[]');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_ficha(%s)', cf)));
  f := f || pg_temp.eh('a ficha fecha com a publicação', j ->> 'fechada_por', 'publicacao');
  r := r || jsonb_build_object('c1', pg_temp.fim(f));

  -- c2: o rascunho guarda o campo pela metade; o formato é cobrado no pedido e na importação
  cc := pg_temp.novo('rascunho-pela-metade', 'noticia_da_casa');
  select t.versao_atual_id into cv from blog.textos t where t.id = cc;
  f := '';
  i := 1;
  foreach c in array array[
    '{"corpo":"<p>Corpo novo, salvo junto com a pergunta.</p>","faq":[{"pergunta":"Pergunta ainda sem resposta?"}]}',
    '{"faq":[{"pergunta":"Pergunta de teste?","resposta":null},{"pergunta":"","resposta":""},{}]}',
    '{"faq":[]}',
    '{"guia":"guia-terminada-em-hifen-","servico":"/servico-sem-a-barra","grupo":"Grupo Com Espaço","autor":"Autora de Teste","imagem":"/img/com espaço.webp"}'] loop
    j := pg_temp.js(pg_temp.m1(format('select blog.salvar_rascunho(%s, %s, %s, %L)', cc, cv, i, c)));
    i := i + 1;
    f := f || pg_temp.eh('o rascunho guarda ' || c, j ->> 'revisao', i::text);
  end loop;
  select concat_ws('|', v.corpo, coalesce(v.faq::text, 'nulo'), v.grupo, v.guia, v.servico, v.autor, v.imagem) into x from blog.versoes v where v.id = cv;
  f := f || pg_temp.eh('o corpo não se perde, e a lista vazia de perguntas vira nulo', x,
                       '<p>Corpo novo, salvo junto com a pergunta.</p>|nulo|Grupo Com Espaço|guia-terminada-em-hifen-|/servico-sem-a-barra|Autora de Teste|/img/com espaço.webp');
  -- o que nem o rascunho guarda: a lista de perguntas que não é lista de pares, e o campo maior que o limite
  foreach c in array array[
    '{"faq":{"pergunta":"Não é lista"}}|23514', '{"faq":["texto solto"]}|23514', '{"faq":[{"pergunta":"P?","resposta":"R","outra":"x"}]}|23514',
    '{"faq":[{"pergunta":1}]}|23514', format('{"faq":[{"pergunta":"%s"}]}|23514', repeat('p', 501)), format('{"faq":[{"resposta":"%s"}]}|23514', repeat('r', 5001)),
    format('{"faq":[%s]}|23514', (select string_agg('{}', ',') from generate_series(1, 21))),
    format('{"grupo":"%s"}|22023', repeat('g', 61)), format('{"guia":"%s"}|22023', repeat('g', 151)), format('{"servico":"%s"}|22023', repeat('s', 201)),
    format('{"autor":"%s"}|22023', repeat('a', 81)), format('{"imagem":"%s"}|22023', repeat('i', 501))] loop
    f := f || pg_temp.eh('o rascunho recusa ' || left(c, 40), pg_temp.m1(format('select blog.salvar_rascunho(%s, %s, %s, %L)', cc, cv, i, split_part(c, '|', 1))), 'ERRO ' || split_part(c, '|', 2));
  end loop;
  j := pg_temp.js(pg_temp.m1(format($q$select blog.salvar_rascunho(%s, %s, %s, '{"faq":[%s]}')$q$, cc, cv, i, (select string_agg('{}', ',') from generate_series(1, 20)))));
  f := f || pg_temp.eh('vinte perguntas cabem', j ->> 'revisao', (i + 1)::text)
         || pg_temp.eh('o pedido cobra o formato', pg_temp.pedir(cc, 'texto', '{"titulo":"Rascunho pela metade","faq":[{"pergunta":"Pergunta ainda sem resposta?"}]}'), 'ERRO MB016')
         || pg_temp.eh('os campos fora do formato vão no detalhe', current_setting('ensaio.detalhe'), 'imagem, grupo, guia, servico, autor, faq')
         || pg_temp.eh('falta só a resposta', pg_temp.pedir(cc, 'texto', '{"grupo":"grupo-de-teste","guia":"guia-de-teste","servico":"/servico-de-teste/","autor":null,"imagem":null}'), 'ERRO MB016')
         || pg_temp.eh('só as perguntas no detalhe', current_setting('ensaio.detalhe'), 'faq');
  j := pg_temp.js(pg_temp.pedir(cc, 'texto', '{"faq":[{"pergunta":"Pergunta de teste?","resposta":"Resposta de teste."}]}'));
  f := f || pg_temp.eh('no formato, vira pedido', concat_ws(',', ((j ->> 'pedido')::bigint > 0)::text, j ->> 'tipo'), 'true,publicar');
  foreach c in array array['"grupo":"Grupo Com Espaço"', '"guia":"guia-"', '"servico":"/sem-a-barra"', '"autor":"Autora de Teste"', '"imagem":"/img/com espaço.webp"',
                           '"faq":[{"pergunta":"Sem resposta?"}]', '"faq":[{"pergunta":"","resposta":"R"}]'] loop
    f := f || pg_temp.eh('importação com ' || c, pg_temp.dono_v(format($q$select blog.importar_do_site('importado-fora-do-formato', '{"titulo":"T","corpo":"C","publicado":"2025-03-10",%s}', repeat('a', 40))$q$, c)), 'ERRO 23514');
  end loop;
  j := pg_temp.js(pg_temp.dono_v($q$select blog.importar_do_site('importado-sem-perguntas', '{"titulo":"T","corpo":"C","publicado":"2025-03-10","faq":[]}', repeat('a', 40))$q$));
  select coalesce(v.faq::text, 'nulo') into x from blog.versoes v where v.id = (j ->> 'versao')::bigint;
  select count(*)::text into y from blog.textos t where t.endereco = 'importado-fora-do-formato';
  f := f || pg_temp.eh('na importação, a lista vazia de perguntas entra como nulo, e nada do recusado fica', concat_ws('|', x, y), 'nulo|0');
  r := r || jsonb_build_object('c2', pg_temp.fim(f));

  -- c3: a imagem removida volta no mesmo caminho
  cc := pg_temp.novo('imagem-que-volta', 'noticia_da_casa');
  c := format($q$select blog.registrar_imagem(%s, '{"caminho":"/img/capa-de-teste.webp","descricao":"Capa de teste","origem_tipo":"propria"}')$q$, cc);
  ci := pg_temp.n(pg_temp.m1(c));
  f := pg_temp.eh('registra a capa', (ci > 0)::text, 'true')
    || pg_temp.eh('o mesmo caminho de novo', pg_temp.m1(c), 'ERRO 23505')
    || pg_temp.eh('remove', pg_temp.m1(format('select blog.remover_imagem(%s)', ci)), '');
  ci2 := pg_temp.n(pg_temp.m1(c));
  f := f || pg_temp.eh('a removida não segura o caminho', (ci2 > ci)::text, 'true')
         || pg_temp.eh('entre as que valem, o caminho segue único', pg_temp.m2(c), 'ERRO 23505')
         || pg_temp.eh('a nova se corrige', pg_temp.m1(format($q$select blog.corrigir_imagem(%s, '{"descricao":"Capa de teste, corrigida"}')$q$, ci2)), '');
  j := pg_temp.js(pg_temp.pedir(cc, 'texto', '{"titulo":"Imagem que volta","corpo":"<p>Corpo de teste.</p>","imagem":"/img/capa-de-teste.webp","imagem_descricao":"Capa de teste"}'));
  select count(*) || '/' || count(*) filter (where q.removida_em is null) into x from blog.imagens q where q.texto_id = cc;
  f := f || pg_temp.eh('e serve de capa no pedido', concat_ws('|', ((j ->> 'pedido')::bigint > 0)::text, x), 'true|2/1');
  r := r || jsonb_build_object('c3', pg_temp.fim(f));

  -- c4: a conclusão que não consegue repetir no banco a troca que o site recebeu
  -- primeiro: a troca passaria do tamanho do corpo
  ca := pg_temp.imp('origem-no-limite', '<p>Frase do limite.</p>' || repeat('x', 599970));
  cb := pg_temp.novo('destino-do-limite', 'noticia_da_casa');
  cl := pg_temp.link(ca, cb, 'Frase do limite.', 'Frase do <a href="/blog/destino-do-limite/">limite</a>.');
  f := pg_temp.eh('aceita a troca no texto grande', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), '');
  j := pg_temp.js(pg_temp.pedir(cb, 'texto', '{"titulo":"Destino do limite","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(cb, 'execucao-c4a');
  f := f || pg_temp.eh('o robô leva a troca', concat_ws('|', j ->> 'situacao', jsonb_array_length(j -> 'links_de_entrada')), 'publicando|1');
  j := pg_temp.concluir(cp, format('[{"id":%s,"arquivo_sha":"%s"}]', cl, repeat('e', 40)));
  f := f || pg_temp.eh('a conclusão não aborta', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', j ->> 'textos_a_conferir'), format('no_ar|1|[%s]', ca));
  select concat_ws('|', t.conferir_com_o_site::text, t.arquivo_sha, (select count(*) from blog.versoes v where v.texto_id = t.id),
                   (select (k.aplicado_em is not null)::text from blog.links k where k.id = cl)) into x from blog.textos t where t.id = ca;
  f := f || pg_temp.eh('a origem fica marcada, com o sha que o banco conhecia e sem versão nova', x, concat_ws('|', 'true', sha_a, 1, 'true'));
  -- segundo: com a publicação do destino em andamento, a origem muda no ar e perde a frase
  ca := pg_temp.imp('origem-que-muda', '<p>Frase que vai sumir.</p><p>Outra frase.</p>');
  cb := pg_temp.novo('destino-da-que-muda', 'noticia_da_casa');
  cl := pg_temp.link(ca, cb, 'Frase que vai sumir.', 'Frase que vai <a href="/blog/destino-da-que-muda/">sumir</a>.');
  x := pg_temp.m1(format('select blog.decidir_link(%s, true)', cl));
  j := pg_temp.js(pg_temp.pedir(cb, 'texto', '{"titulo":"Destino da que muda","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(cb, 'execucao-c4b');
  f := f || pg_temp.eh('o robô leva a troca da origem que vai mudar', jsonb_array_length(j -> 'links_de_entrada')::text, '1');
  j := pg_temp.js(pg_temp.pedir(ca, 'correcao', '{"corpo":"<p>Outra frase.</p>"}'));
  cp2 := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(ca, 'execucao-c4c');
  j := pg_temp.concluir(cp2, '[]', repeat('2', 40));
  f := f || pg_temp.eh('a origem muda no ar', concat_ws('|', j ->> 'situacao', j ->> 'textos_a_conferir'), 'no_ar|[]');
  j := pg_temp.concluir(cp, format('[{"id":%s,"arquivo_sha":"%s"}]', cl, repeat('e', 40)));
  f := f || pg_temp.eh('a troca que o banco não repete', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', j ->> 'textos_a_conferir'), format('no_ar|1|[%s]', ca));
  select concat_ws('|', t.conferir_com_o_site::text, t.arquivo_sha, v.corpo) into x from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id where t.id = ca;
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', ca)));
  f := f || pg_temp.eh('a origem fica marcada, com o sha da publicação dela', x, concat_ws('|', 'true', repeat('2', 40), '<p>Outra frase.</p>'))
         || pg_temp.eh('a tela vê a marca', j -> 'texto' ->> 'conferir_com_o_site', 'true');
  -- terceiro: a origem tem publicação em andamento quando a troca chega; a publicação dela termina sem a troca
  ca := pg_temp.imp('origem-com-pedido', '<p>Frase da origem com pedido.</p>');
  cb := pg_temp.novo('destino-da-com-pedido', 'noticia_da_casa');
  cl := pg_temp.link(ca, cb, 'Frase da origem com pedido.', 'Frase da origem com <a href="/blog/destino-da-com-pedido/">pedido</a>.');
  x := pg_temp.m1(format('select blog.decidir_link(%s, true)', cl));
  j := pg_temp.js(pg_temp.pedir(ca, 'correcao', '{"descricao":"Descrição corrigida"}'));
  cp2 := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(ca, 'execucao-c4d');
  j := pg_temp.js(pg_temp.pedir(cb, 'texto', '{"titulo":"Destino da com pedido","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(cb, 'execucao-c4e');
  j := pg_temp.concluir(cp, format('[{"id":%s,"arquivo_sha":"%s"}]', cl, repeat('e', 40)));
  select t.conferir_com_o_site::text into x from blog.textos t where t.id = ca;
  f := f || pg_temp.eh('o destino vai ao ar e o banco repete a troca', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', j ->> 'textos_a_conferir', x), 'no_ar|1|[]|false');
  j := pg_temp.concluir(cp2, '[]', repeat('4', 40));
  select t.conferir_com_o_site::text into x from blog.textos t where t.id = ca;
  f := f || pg_temp.eh('a publicação da origem, que saiu sem a troca, pede conferência', concat_ws('|', j ->> 'situacao', j ->> 'textos_a_conferir', x), format('no_ar|[%s]|true', ca));
  r := r || jsonb_build_object('c4', pg_temp.fim(f));

  -- c5: cancelar com a publicação em andamento
  ca := pg_temp.novo('cancelado-na-fila', 'noticia_da_casa');
  j := pg_temp.js(pg_temp.pedir(ca, 'texto', '{"titulo":"Texto do pedido cancelado","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  f := pg_temp.eh('cancela na fila', pg_temp.m1(format('select blog.cancelar_pedido(%s)', cp)), '');
  select t.conferir_com_o_site::text into x from blog.textos t where t.id = ca;
  f := f || pg_temp.eh('cancelar na fila não marca', x, 'false')
         || pg_temp.eh('e o endereço ainda muda', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'cancelado-publicando')$q$, ca)), '');
  j := pg_temp.js(pg_temp.pedir(ca, 'texto'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(ca, 'execucao-c5');
  -- o pedido fechado não aceita mudança: a condição deixa o caso acusar, em vez de abortar o ensaio, se o pedido já fechou
  update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = cp and situacao = 'publicando';
  j := pg_temp.pegar(ca, 'execucao-c5');
  select (q.iniciado_em > clock_timestamp() - interval '1 minute')::text into x from blog.pedidos q where q.id = cp;
  f := f || pg_temp.eh('a retomada renova o começo', concat_ws('|', j ->> 'situacao', x), 'publicando|true')
         || pg_temp.eh('e o prazo de cancelar recomeça', pg_temp.m1(format('select blog.cancelar_pedido(%s)', cp)), 'ERRO MB070');
  update blog.pedidos set iniciado_em = clock_timestamp() - interval '31 minutes' where id = cp and situacao = 'publicando';
  f := f || pg_temp.eh('preso há 31 minutos, cancela', pg_temp.m2(format($q$select blog.cancelar_pedido(%s, 'a publicação parou')$q$, cp)), '');
  j := pg_temp.js(pg_temp.m1(format('select blog.ler_texto(%s)', ca)));
  f := f || pg_temp.eh('o texto fica marcado para conferência', concat_ws('|', j -> 'texto' ->> 'conferir_com_o_site', j -> 'texto' ->> 'situacao', j -> 'pedido' ->> 'situacao'), 'true|rascunho|falhou')
         || pg_temp.eh('com a marca, o endereço não muda', pg_temp.m1(format($q$select blog.definir_endereco(%s, 'outro-endereco-do-cancelado')$q$, ca)), 'ERRO MB073')
         || pg_temp.eh('a conclusão atrasada é recusada', pg_temp.robo(format($q$select blog_publicacao.concluir_pedido(%s, repeat('c', 40), repeat('d', 40))$q$, cp)), 'ERRO MB072');
  select g.detalhe ->> 'estava' into x from blog.registro g where g.acao = 'pedido_cancelado' and (g.detalhe ->> 'pedido')::bigint = cp;
  f := f || pg_temp.eh('o registro diz que o pedido estava publicando', x, 'publicando');
  -- a publicação seguinte, que termina, tira a marca
  j := pg_temp.js(pg_temp.pedir(ca, 'texto'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(ca, 'execucao-c5b');
  j := pg_temp.concluir(cp);
  select concat_ws('|', t.conferir_com_o_site::text, t.endereco) into x from blog.textos t where t.id = ca;
  f := f || pg_temp.eh('a publicação que termina tira a marca', concat_ws('|', j ->> 'situacao', x), 'no_ar|false|cancelado-publicando');
  r := r || jsonb_build_object('c5', pg_temp.fim(f));

  -- c6: duas trocas aceitas no mesmo trecho da mesma origem dariam um link dentro do outro
  ca := pg_temp.imp('origem-das-duas-trocas', '<p>Frase das duas trocas.</p>');
  cb := pg_temp.novo('destino-um-das-trocas', 'noticia_da_casa');
  cc := pg_temp.novo('destino-dois-das-trocas', 'noticia_da_casa');
  cl := pg_temp.link(ca, cb, 'duas trocas', '<a href="/blog/destino-um-das-trocas/">duas trocas</a>');
  cl2 := pg_temp.link(ca, cc, 'duas trocas', '<a href="/blog/destino-dois-das-trocas/">duas trocas</a>');
  f := pg_temp.eh('aceita a primeira', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), '')
    || pg_temp.eh('aceitar de novo a mesma não é recusado', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), '')
    || pg_temp.eh('a segunda no mesmo trecho', pg_temp.m2(format('select blog.decidir_link(%s, true)', cl2)), 'ERRO MB052')
    || pg_temp.eh('recusar a segunda pode', pg_temp.m2(format('select blog.decidir_link(%s, false)', cl2)), '')
    || pg_temp.eh('recusa a primeira', pg_temp.m1(format('select blog.decidir_link(%s, false)', cl)), '')
    || pg_temp.eh('link recusado não segura o trecho', pg_temp.m2(format('select blog.decidir_link(%s, true)', cl2)), '')
    || pg_temp.eh('e a primeira não volta', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), 'ERRO MB052');
  -- o mesmo trecho em outra origem é outra troca
  cd := pg_temp.imp('outra-origem-das-trocas', '<p>Aqui também há duas trocas.</p>');
  cl3 := pg_temp.link(cd, cb, 'duas trocas', '<a href="/blog/destino-um-das-trocas/">duas trocas</a>');
  f := f || pg_temp.eh('o mesmo trecho em outra origem entra', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl3)), '');
  -- depois de ir ao site, o trecho de antes segue no texto, dentro do link: o outro aceite continua recusado
  j := pg_temp.js(pg_temp.pedir(cc, 'texto', '{"titulo":"Destino dois das trocas","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(cc, 'execucao-c6');
  j := pg_temp.concluir(cp, format('[{"id":%s}]', cl2));
  select v.corpo into x from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id where t.id = ca;
  f := f || pg_temp.eh('a troca no ar', concat_ws('|', j ->> 'links_aplicados', x), '1|<p>Frase das <a href="/blog/destino-dois-das-trocas/">duas trocas</a>.</p>')
         || pg_temp.eh('o outro aceite não põe um link dentro do outro', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), 'ERRO MB052');
  cl := pg_temp.link(ca, cb, 'Frase das', 'Frase <a href="/blog/destino-um-das-trocas/">das</a>');
  f := f || pg_temp.eh('outro trecho da mesma origem entra', pg_temp.m1(format('select blog.decidir_link(%s, true)', cl)), '');
  r := r || jsonb_build_object('c6', pg_temp.fim(f));

  -- c7: link aceito para um texto que já está no ar e não mudou
  ca := pg_temp.imp('origem-do-link-tardio', '<p>Frase do link tardio.</p>');
  cb := pg_temp.imp('destino-do-link-tardio', '<p>Texto que já está no ar.</p>');
  f := pg_temp.eh('sem mudança e sem link, não há o que publicar', pg_temp.pedir(cb, 'correcao'), 'ERRO MB012');
  cl := pg_temp.link(ca, cb, 'Frase do link tardio.', 'Frase do <a href="/blog/destino-do-link-tardio/">link tardio</a>.');
  x := pg_temp.m1(format('select blog.decidir_link(%s, true)', cl));
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', cb)));
  f := f || pg_temp.eh('a tela diz que o link vai na publicação', j -> 0 ->> 'vai_na_publicacao', 'true');
  j := pg_temp.js(pg_temp.pedir(cb, 'correcao'));
  cp := (j ->> 'pedido')::bigint;
  f := f || pg_temp.eh('o pedido sai só para levar o link', concat_ws(',', (cp > 0)::text, j ->> 'tipo'), 'true,atualizar');
  j := pg_temp.pegar(cb, 'execucao-c7');
  f := f || pg_temp.eh('o robô leva o link', concat_ws('|', j ->> 'situacao', jsonb_array_length(j -> 'links_de_entrada')), 'publicando|1');
  j := pg_temp.concluir(cp, format('[{"id":%s,"arquivo_sha":"%s"}]', cl, repeat('e', 40)));
  select v.corpo into x from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id where t.id = ca;
  f := f || pg_temp.eh('o link vai ao ar no texto de origem', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', x), 'no_ar|1|<p>Frase do <a href="/blog/destino-do-link-tardio/">link tardio</a>.</p>')
         || pg_temp.eh('com o link aplicado, de novo não há o que publicar', pg_temp.pedir(cb, 'correcao'), 'ERRO MB012');
  r := r || jsonb_build_object('c7', pg_temp.fim(f));

  -- c8: o link que já foi ao site não volta a valer, mesmo com o trecho de antes ainda no texto de origem
  ca := pg_temp.imp('origem-do-aplicado', '<p>Frase do aplicado.</p>');
  cb := pg_temp.novo('destino-do-aplicado', 'definicao');
  cl := pg_temp.link(ca, cb, 'Frase do aplicado.', 'Frase do aplicado. Veja o <a href="/blog/destino-do-aplicado/">destino</a>.');
  x := pg_temp.m1(format('select blog.decidir_link(%s, true)', cl));
  j := pg_temp.js(pg_temp.pedir(cb, 'texto', '{"titulo":"Destino do aplicado","corpo":"<p>Corpo de teste.</p>"}'));
  cp := (j ->> 'pedido')::bigint;
  j := pg_temp.pegar(cb, 'execucao-c8');
  j := pg_temp.concluir(cp, format('[{"id":%s}]', cl));
  select blog.ocorrencias(v.corpo, 'Frase do aplicado.')::text into x from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id where t.id = ca;
  f := pg_temp.eh('aplicado, e o trecho de antes segue uma vez só na origem', concat_ws('|', j ->> 'situacao', j ->> 'links_aplicados', x), 'no_ar|1|1');
  j := pg_temp.js(pg_temp.m1(format('select blog.listar_links(%s)', cb)));
  select count(*)::text into x from blog.links_de_entrada(cb);
  f := f || pg_temp.eh('o aplicado não vai de novo', concat_ws('|', j -> 0 ->> 'vai_na_publicacao', x), 'false|0')
         || pg_temp.eh('nem serve de motivo para publicar', pg_temp.pedir(cb, 'correcao'), 'ERRO MB012');
  r := r || jsonb_build_object('c8', pg_temp.fim(f));

  raise notice 'VERIFICACOES %', current_setting('ensaio.verificacoes', true);
  raise exception 'ENSAIO saas_blog_1: %', r;
end;
$t$;
