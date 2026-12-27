-- saas_blog_3 (MOT-584): o que o banco do Blog precisa para o robô publicar.
--
-- O robô é o workflow publicar-blog.yml, com o código em publicador/. Ele entra por conexão direta, com o papel
-- blog_publicador, e só executa funções do esquema blog_publicacao. A main do repositório do site é quem manda: cada
-- execução começa acertando o banco com ela, e só depois pega pedido.
--
-- O que muda:
--   1. blog.pedidos ganha confirmado_em e aviso. "no_ar" quer dizer gravado no site; confirmado_em, que o robô abriu a
--      página e ela estava igual ao texto. O pedido fechado só aceita essas duas colunas, e só até a confirmação.
--   2. blog.imagem_links: o link assinado, de 24 horas, com que o robô baixa a imagem do Storage. Quem assina é a conta
--      que publica, pela function blog-publicar: o robô não tem chave do Storage.
--   3. blog.preparar_publicacao() e blog.guardar_links_de_imagem(jsonb), para a function blog-publicar, com o login de quem
--      publica.
--   4. blog.cancelar_pedido marca também os textos de origem dos links, quando a publicação já tinha começado.
--   5. blog_publicacao.pegar_pedido confere de novo se ainda há o que publicar, não mexe na data quando só leva link, não
--      começa com texto marcado para conferência, e devolve o que a checagem do site precisa.
--   6. Funções novas do robô: estado_do_banco, pegar_proximo, acertar_texto e confirmar_no_ar.
--
-- falhar_pedido segue igual: o robô só a chama quando nada foi gravado no site.
-- O repositório é público: aqui não há título, texto, nome de cliente nem de pessoa.

-- 0. Travas de ordem ---------------------------------------------------------------------------------------------------

do $$
declare v_dono oid;
begin
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_blog_3: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  select p.proowner into v_dono
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'blog_publicacao' and p.proname = 'gravar_indice_do_site';
  if v_dono is null then
    raise exception 'saas_blog_3: aplique antes a saas_blog_2';
  end if;
  if v_dono <> (select r.oid from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_blog_3: aplique com o mesmo papel que aplicou a saas_blog_2, não como %', current_user;
  end if;
  if exists (select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
              where n.nspname = 'blog' and c.relname = 'imagem_links') then
    raise exception 'saas_blog_3: já aplicada';
  end if;
end $$;

-- 1. Gravado no site e confirmado no ar ---------------------------------------------------------------------------------

alter table blog.pedidos
  add column confirmado_em timestamptz,
  add column aviso text,
  add constraint pedidos_aviso check (btrim(aviso) <> '' and length(aviso) <= 500),
  add constraint pedidos_confirmado check ((confirmado_em is null and aviso is null)
                                           or (situacao = 'no_ar' and (confirmado_em is null or aviso is null)));
comment on column blog.pedidos.confirmado_em is
  'Quando o robô abriu a página publicada e ela estava igual ao texto. Nulo num pedido no_ar: está gravado no site, e a página ainda não foi vista.';
comment on column blog.pedidos.aviso is
  'Por que a página ainda não foi confirmada, em português. Some quando ela é.';

create or replace function blog.pedidos_guarda() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
  -- depois de gravado no site, só falta dizer se a página apareceu, uma vez
  if old.situacao = 'no_ar' and old.confirmado_em is null
     and to_jsonb(new) - array['confirmado_em', 'aviso'] = to_jsonb(old) - array['confirmado_em', 'aviso'] then
    return new;
  end if;
  if old.situacao in ('no_ar', 'falhou') then
    raise exception 'blog: o pedido % já fechou (%) e não muda', old.id, old.situacao using errcode = 'MB092';
  end if;
  if new.situacao <> old.situacao
     and not ((old.situacao = 'na_fila' and new.situacao in ('publicando', 'falhou'))
              or (old.situacao = 'publicando' and new.situacao in ('no_ar', 'falhou'))) then
    raise exception 'blog: o pedido % não passa de % para %', old.id, old.situacao, new.situacao using errcode = 'MB092';
  end if;
  if new.texto_id <> old.texto_id or new.versao_id <> old.versao_id or new.tipo <> old.tipo or new.modo <> old.modo
     or new.destino <> old.destino or new.checagem_id <> old.checagem_id or new.leitura_id <> old.leitura_id
     or new.ficha_id is distinct from old.ficha_id or new.o_que_mudou is distinct from old.o_que_mudou
     or new.pedido_por <> old.pedido_por or new.pedido_por_email <> old.pedido_por_email or new.pedido_em <> old.pedido_em then
    raise exception 'blog: o que o pedido % pediu não muda', old.id using errcode = 'MB092';
  end if;
  return new;
end $$;

create or replace function blog.pedido_json(p blog.pedidos) returns jsonb
language sql stable set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object(
    'id', p.id, 'texto', p.texto_id, 'versao', p.versao_id, 'tipo', p.tipo, 'modo', p.modo, 'destino', p.destino,
    'checagem', p.checagem_id, 'leitura', p.leitura_id, 'ficha', p.ficha_id, 'o_que_mudou', p.o_que_mudou,
    'situacao', p.situacao, 'pedido_por', p.pedido_por_email, 'pedido_em', p.pedido_em, 'iniciado_em', p.iniciado_em,
    'execucao', p.execucao, 'publicado', p.publicado, 'hora', p.hora, 'atualizado', p.atualizado,
    'concluido_em', p.concluido_em, 'commit_sha', p.commit_sha, 'etapa_falha', p.etapa_falha,
    'motivo_falha', p.motivo_falha, 'cancelado_por', p.cancelado_por_email,
    'confirmado_em', p.confirmado_em, 'aviso', p.aviso);
$$;

-- 2. O link com que o robô baixa a imagem -------------------------------------------------------------------------------

create table blog.imagem_links (
  imagem_id   bigint primary key references blog.imagens (id),
  caminho     text not null,
  expira_em   timestamptz not null,
  constraint imagem_links_caminho check (caminho ~ '^/object/sign/blog-imagens/[0-9]+/[0-9a-f]{64}\.(jpg|png|webp|avif|gif)\?token=[A-Za-z0-9._-]{20,}$' and length(caminho) <= 3000)
);
comment on table blog.imagem_links is
  'O link assinado de cada imagem que espera a publicação, só o caminho dentro da API do Storage, sem o servidor. Vale 24 horas. Só o robô o recebe, em pegar_pedido.';
revoke all on table blog.imagem_links from public, anon, authenticated, service_role;
alter table blog.imagem_links enable row level security;
alter table blog.imagem_links force row level security;

create function blog.objeto_da_imagem(i blog.imagens) returns text
language sql stable set search_path = pg_catalog, pg_temp as $$
  select i.texto_id || '/' || i.sha256 || '.' || case i.tipo_mime when 'image/jpeg' then 'jpg' else split_part(i.tipo_mime, '/', 2) end;
$$;

create function blog.preparar_publicacao() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return jsonb_build_object(
    'chamar', exists (select 1 from blog.pedidos p where p.situacao in ('na_fila', 'publicando')
                                                       or (p.situacao = 'no_ar' and p.confirmado_em is null))
              or exists (select 1 from blog.textos t where t.conferir_com_o_site),
    'imagens', coalesce((
      select jsonb_agg(jsonb_build_object('id', i.id, 'objeto', blog.objeto_da_imagem(i)) order by i.id)
        from blog.imagens i
       where i.removida_em is null and i.sha256 is not null and i.tipo_mime is not null
         and exists (select 1 from blog.pedidos p where p.texto_id = i.texto_id and p.situacao = 'na_fila')
         and not exists (select 1 from blog.imagem_links k where k.imagem_id = i.id
                                                             and k.expira_em > clock_timestamp() + interval '2 hours')), '[]'::jsonb));
end $$;
comment on function blog.preparar_publicacao() is
  'Para a function blog-publicar, com o login de quem publica: se há o que o robô fazer (pedido na fila, publicando ou sem confirmação, ou texto marcado para conferência com o site) e as imagens dos pedidos na fila que ainda precisam de link assinado, com o nome do objeto no Storage. Só membro (42501).';

create function blog.guardar_links_de_imagem(p_links jsonb) returns integer
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_quantos integer;
begin
  perform blog.exigir_escrita();
  if p_links is null or jsonb_typeof(p_links) <> 'array' or jsonb_array_length(p_links) > 200 or exists (
       select 1 from jsonb_array_elements(p_links) x(e)
        where jsonb_typeof(x.e) <> 'object' or coalesce((x.e ->> 'id') !~ '^[0-9]{1,15}$', true)
           or jsonb_typeof(x.e -> 'caminho') is distinct from 'string') then
    raise exception 'blog: os links vêm numa lista de até 200 objetos com id e caminho' using errcode = '22023';
  end if;
  -- o caminho tem de ser o do objeto daquela imagem, e a imagem, de um texto com pedido aberto
  insert into blog.imagem_links as k (imagem_id, caminho, expira_em)
    select distinct on (i.id) i.id, x.e ->> 'caminho', clock_timestamp() + interval '23 hours 50 minutes'
      from jsonb_array_elements(p_links) x(e) join blog.imagens i on i.id = (x.e ->> 'id')::bigint
     where i.removida_em is null
       and starts_with(x.e ->> 'caminho', '/object/sign/blog-imagens/' || blog.objeto_da_imagem(i) || '?token=')
       and exists (select 1 from blog.pedidos p where p.texto_id = i.texto_id and p.situacao = 'na_fila')
     order by i.id
  on conflict (imagem_id) do update set caminho = excluded.caminho, expira_em = excluded.expira_em;
  get diagnostics v_quantos = row_count;
  return v_quantos;
end $$;
comment on function blog.guardar_links_de_imagem(jsonb) is
  'Guarda o link assinado de cada imagem de pedido na fila, que a function blog-publicar gerou com o login de quem publica: lista de {"id", "caminho"}. Só entra o caminho do próprio objeto da imagem; os outros são ignorados. Devolve quantos entraram. Só membro (42501); formato errado, 22023 ou 23514.';

-- 3. Cancelar -----------------------------------------------------------------------------------------------------------

create or replace function blog.cancelar_pedido(p_pedido bigint, p_motivo text default null) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_email text := blog.email_da_conta(v_uid);
  v_texto bigint;
  p blog.pedidos;
  v_motivo text := nullif(left(btrim(coalesce(p_motivo, ''), E' \t\r\n'), 300), '');
begin
  select x.texto_id into v_texto from blog.pedidos x where x.id = p_pedido;
  if not found then
    raise exception 'blog: pedido inexistente' using errcode = 'P0002';
  end if;
  -- trava o texto e os textos de origem dos links dele, na ordem do id, como a conclusão faz
  perform 1 from blog.textos x
    where x.id = v_texto or x.id in (select l.de_texto_id from blog.links_de_entrada(v_texto) l)
    order by x.id for no key update;
  select * into p from blog.pedidos x where x.id = p_pedido for update;
  if p.situacao in ('no_ar', 'falhou') then
    raise exception 'blog: o pedido já fechou (%)', p.situacao using errcode = 'MB071';
  end if;
  -- publicando há pouco: o workflow pode estar gravando no site, e cancelar aqui deixaria o banco dizendo outra coisa
  if p.situacao = 'publicando' and p.iniciado_em > clock_timestamp() - interval '30 minutes' then
    raise exception 'blog: a publicação começou há menos de 30 minutos; espere ela terminar' using errcode = 'MB070';
  end if;
  update blog.pedidos x set situacao = 'falhou', concluido_em = clock_timestamp(), etapa_falha = 'cancelado',
                            motivo_falha = 'Cancelado por ' || v_email || coalesce(': ' || v_motivo, '') || '.',
                            cancelado_por = v_uid, cancelado_por_email = v_email
   where x.id = p_pedido;
  -- cancelado com a publicação em andamento: o robô pode ter gravado no site o texto e a troca de frase nos textos de
  -- origem, e a conclusão atrasada será recusada. Todos ficam marcados, e o robô os confere com o site antes da próxima.
  if p.situacao = 'publicando' then
    update blog.textos x set conferir_com_o_site = true
     where x.id = v_texto or x.id in (select l.de_texto_id from blog.links_de_entrada(v_texto) l);
  end if;
  perform blog.registrar('conta', 'pedido_cancelado', v_texto, jsonb_build_object('pedido', p_pedido, 'estava', p.situacao));
end $$;
comment on function blog.cancelar_pedido(bigint, text) is
  'Fecha como "falhou", com a etapa "cancelado" e quem cancelou, um pedido que está na fila, ou que está publicando há mais de 30 minutos (antes disso, MB070). Pedido já fechado: MB071. Serve para o texto não ficar preso num pedido que o robô largou. Cancelar um pedido que estava publicando marca para conferência com o site o texto e os textos de origem dos links dele, porque o robô pode ter gravado os dois. A marca sai quando o robô acerta o banco com o site, no começo da execução seguinte.';

-- 4. O robô pega o pedido -----------------------------------------------------------------------------------------------

create or replace function blog_publicacao.pegar_pedido(p_texto bigint, p_execucao text) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  t blog.textos;
  p blog.pedidos;
  v blog.versoes;
  v_igual boolean;
  v_agora timestamp := clock_timestamp() at time zone 'America/Sao_Paulo';
  v_etapa text;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  if p_execucao is null or p_execucao !~ '^[A-Za-z0-9._:/-]{1,200}$' then
    raise exception 'blog: a publicação pede o identificador da execução, sem espaço e com até 200 caracteres'
      using errcode = '22023';
  end if;
  select * into t from blog.textos x where x.id = p_texto for no key update;
  if not found then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  select * into p from blog.pedidos x where x.texto_id = p_texto and x.situacao in ('na_fila', 'publicando') for update;
  if not found then
    raise exception 'blog: o texto % não tem pedido aberto', p_texto using errcode = 'P0002';
  end if;
  if p.situacao = 'publicando' then
    -- a mesma execução pedindo de novo recebe o mesmo pedido; outra execução, não
    if p.execucao is distinct from p_execucao then
      raise exception 'blog: o pedido % já está sendo publicado por outra execução', p.id using errcode = 'MB072';
    end if;
    -- a retomada conta como começo: o prazo de 30 minutos para cancelar recomeça
    update blog.pedidos x set iniciado_em = clock_timestamp() where x.id = p.id returning * into p;
  else
    -- o que está no ar mudou depois do pedido (a troca de frase de um link, por exemplo): gravar esta versão no site
    -- apagaria a mudança. E o texto de origem do link pode ter mudado no ar com o pedido na fila: sem link de entrada,
    -- texto novo não vai ao ar. Nos dois casos o pedido fecha aqui, e a pessoa acerta e pede de novo. O pedido de publicar
    -- também pode ser de texto que já está no ar: o cancelado no meio que o robô achou no site e acertou. Esse não pede link.
    select * into v from blog.versoes x where x.id = p.versao_id;
    v_igual := t.versao_no_ar_id is not null
      and v.conteudo_sha256 = (select a.conteudo_sha256 from blog.versoes a where a.id = t.versao_no_ar_id);
    v_etapa := case
      when t.conferir_com_o_site
           or exists (select 1 from blog.links_de_entrada(t.id) l join blog.textos d on d.id = l.de_texto_id
                       where d.conferir_com_o_site) then 'conferir'
      when not blog.rascunho_em_dia(v, t.versao_no_ar_id) then 'base_desatualizada'
      when t.versao_no_ar_id is null
           and (select f.tipo_texto from blog.fichas f where f.id = p.ficha_id) is distinct from 'noticia_da_casa'
           and not exists (select 1 from blog.links_de_entrada(t.id)) then 'sem_link'
      when v_igual and not exists (select 1 from blog.links_de_entrada(t.id)) then 'nada_a_publicar'
    end;
    if v_etapa is not null then
      update blog.pedidos x set
        situacao = 'falhou', concluido_em = clock_timestamp(), etapa_falha = v_etapa,
        motivo_falha = case v_etapa
          when 'conferir' then 'O texto, ou um texto que recebe link nesta publicação, está diferente do site e o robô não conseguiu acertar sozinho.'
          when 'nada_a_publicar' then case when p.tipo = 'publicar' then 'O texto já está no ar, igual a este pedido. Não há mais o que publicar.'
            else 'Não há mais o que publicar: o texto está igual ao que está no ar, e o link que ia junto deixou de valer.' end
          when 'base_desatualizada' then 'O texto no ar mudou depois deste pedido. Abra o texto, traga a mudança e peça de novo.'
          else 'O link de entrada deixou de valer: o texto de origem mudou no ar depois do pedido. Aceite um link de novo e peça outra vez.'
        end
      where x.id = p.id;
      perform blog.registrar('robo', 'pedido_falhou', t.id, jsonb_build_object('pedido', p.id, 'etapa', v_etapa));
      return jsonb_build_object('pedido', p.id, 'texto', t.id, 'situacao', 'falhou', 'etapa', v_etapa);
    end if;
    -- as datas do arquivo, no dia e na hora de São Paulo: a primeira publicação estreia publicado e hora; a atualização
    -- de conteúdo muda só "atualizado"; a correção pequena não muda data nenhuma, e o pedido que sai só para levar um link,
    -- com o texto igual ao do ar, também não
    update blog.pedidos x set
      situacao = 'publicando', iniciado_em = clock_timestamp(), execucao = p_execucao,
      publicado = coalesce(t.publicado, v_agora::date),
      hora = case when t.publicado is null then to_char(v_agora, 'HH24:MI') else t.hora end,
      atualizado = case when t.publicado is null or (p.modo = 'texto' and not v_igual) then v_agora::date else t.atualizado end
    where x.id = p.id
    returning * into p;
    perform blog.registrar('robo', 'pedido_publicando', t.id, jsonb_build_object('pedido', p.id, 'execucao', p_execucao));
  end if;
  select * into v from blog.versoes x where x.id = p.versao_id;
  return jsonb_build_object(
    'pedido', p.id, 'texto', t.id, 'situacao', 'publicando', 'endereco', t.endereco, 'tipo', p.tipo, 'modo', p.modo,
    'destino', p.destino, 'arquivo_sha_conhecido', t.arquivo_sha, 'conteudo_sha256', v.conteudo_sha256,
    'post', jsonb_build_object(
      'titulo', v.titulo, 'titulo_seo', v.titulo_seo, 'descricao', v.descricao, 'resumo', v.resumo, 'corpo', v.corpo,
      'imagem', v.imagem, 'imagem_descricao', v.imagem_descricao, 'grupo', v.grupo, 'guia', v.guia, 'servico', v.servico,
      'autor', v.autor, 'faq', v.faq, 'publicado', p.publicado, 'hora', p.hora, 'atualizado', p.atualizado),
    'links_de_entrada', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'de_texto', l.de_texto_id, 'de_endereco', d.endereco,
                                          'de_arquivo_sha', d.arquivo_sha, 'trecho_antes', l.trecho_antes,
                                          'trecho_depois', l.trecho_depois) order by l.id)
        from blog.links_de_entrada(t.id) l join blog.textos d on d.id = l.de_texto_id), '[]'::jsonb),
    'imagens', coalesce((
      select jsonb_agg(jsonb_build_object('id', i.id, 'caminho', i.caminho, 'descricao', i.descricao, 'sha256', i.sha256,
                                          'tipo_mime', i.tipo_mime, 'largura', i.largura, 'altura', i.altura,
                                          'origem_tipo', i.origem_tipo, 'origem', i.origem, 'baixar', k.caminho) order by i.id)
        from blog.imagens i left join blog.imagem_links k on k.imagem_id = i.id and k.expira_em > clock_timestamp()
       where i.texto_id = t.id and i.removida_em is null), '[]'::jsonb),
    -- o que a checagem do site precisa saber e não está no arquivo do post
    'checagem', jsonb_build_object(
      'tipo_texto', (select f.tipo_texto from blog.fichas f where f.texto_id = t.id and f.fechada_em is null),
      'relacao_comercial', v.relacao_comercial,
      'relacao_no_ar', (select a.relacao_comercial from blog.versoes a where a.id = t.versao_no_ar_id),
      'autor_ok', v.autor is not null and exists (select 1 from blog.autorizacoes_de_autoria a
                                                   where a.texto_id = t.id and a.autor = v.autor and a.revogada_em is null),
      'numeros', coalesce((
        select jsonb_agg(jsonb_build_object('valor', n.valor, 'exemplo_de_conta', n.exemplo_de_conta, 'fonte_tipo', n.fonte_tipo,
                                            'fonte_nome', n.fonte_nome, 'falta', to_jsonb(blog.numero_falta(n))) order by n.id)
          from blog.numeros n
         where exists (select 1 from blog.numero_usos u where u.numero_id = n.id and u.texto_id = t.id)), '[]'::jsonb)));
end $$;
comment on function blog_publicacao.pegar_pedido(bigint, text) is
  'O começo da publicação: recebe o número do texto e o identificador da execução, passa o pedido da fila para "publicando", decide as datas do arquivo (dia e hora de São Paulo) e devolve o que o robô grava no site: o post, os links de entrada a aplicar em outros textos, as imagens com o link para baixar, e o que a checagem do site precisa saber. O pedido fecha como "falhou", e a resposta traz só situacao = falhou e a etapa, quando o texto ou uma origem de link está marcado para conferência (conferir), o texto no ar mudou depois do pedido (base_desatualizada), o texto novo ficou sem link de entrada (sem_link) ou não há mais o que publicar (nada_a_publicar). Execução fora do formato: 22023. A mesma execução pode chamar de novo, e o prazo de 30 minutos para cancelar recomeça; outra execução recebe MB072. Só o papel blog_publicador executa.';

create function blog_publicacao.pegar_proximo(p_execucao text) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_texto bigint; v_pedido bigint := 0;
begin
  loop
    select p.texto_id, p.id into v_texto, v_pedido from blog.pedidos p where p.situacao = 'na_fila' and p.id > v_pedido order by p.id limit 1;
    if not found then
      return null;
    end if;
    begin
      return blog_publicacao.pegar_pedido(v_texto, p_execucao);
    exception when no_data_found then
      null;  -- alguém cancelou este pedido entre a escolha e a trava: vai para o seguinte
    end;
  end loop;
end $$;
comment on function blog_publicacao.pegar_proximo(text) is
  'O pedido mais antigo da fila, pego como em pegar_pedido. O que for cancelado nesse instante é pulado. Nulo quando a fila está vazia. Só o papel blog_publicador executa.';

-- 5. O banco e o site ---------------------------------------------------------------------------------------------------

create function blog_publicacao.estado_do_banco() returns jsonb
language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object(
    'textos', coalesce((select jsonb_agg(jsonb_build_object('texto', t.id, 'endereco', t.endereco, 'arquivo_sha', t.arquivo_sha,
                                                            'situacao', t.situacao, 'conferir', t.conferir_com_o_site) order by t.id)
                          from blog.textos t where t.endereco is not null), '[]'::jsonb),
    'publicando', coalesce((select jsonb_agg(jsonb_build_object('pedido', p.id, 'texto', p.texto_id, 'endereco', t.endereco,
                                                                'execucao', p.execucao) order by p.id)
                              from blog.pedidos p join blog.textos t on t.id = p.texto_id where p.situacao = 'publicando'), '[]'::jsonb),
    'sem_confirmar', coalesce((select jsonb_agg(jsonb_build_object('pedido', p.id, 'endereco', t.endereco, 'commit', p.commit_sha,
                                 'origens', (select coalesce(jsonb_agg(distinct o.endereco), '[]'::jsonb)
                                               from blog.links l join blog.textos o on o.id = l.de_texto_id
                                              where l.aplicado_no_pedido_id = p.id)) order by p.id)
                                 from blog.pedidos p join blog.textos t on t.id = p.texto_id
                                where p.situacao = 'no_ar' and p.confirmado_em is null), '[]'::jsonb),
    'na_fila', (select count(*) from blog.pedidos p where p.situacao = 'na_fila'),
    'commit_do_indice', (select i.commit from blog.indice_do_site i));
$$;
comment on function blog_publicacao.estado_do_banco() is
  'O que o robô compara com o site no começo: os textos com endereço e o sha do arquivo que o banco conhece, os pedidos que outra execução largou em "publicando", os gravados no site sem confirmação, quantos estão na fila e de que commit é o índice guardado. Sem título e sem corpo. Só o papel blog_publicador executa.';

-- Os campos que viram o arquivo do post, para comparar uma versão com outra.
create function blog.post_json(v blog.versoes) returns jsonb
language sql stable set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object('titulo', v.titulo, 'titulo_seo', v.titulo_seo, 'descricao', v.descricao, 'resumo', v.resumo,
                            'corpo', v.corpo, 'imagem', v.imagem, 'imagem_descricao', v.imagem_descricao, 'grupo', v.grupo,
                            'guia', v.guia, 'servico', v.servico, 'autor', v.autor, 'faq', v.faq);
$$;

create function blog_publicacao.acertar_texto(p_endereco text, p_campos jsonb, p_arquivo_sha text) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  t blog.textos;
  s blog.versoes;       -- o post como está no site
  v blog.versoes;       -- a versão do banco que fica no ar
  v_fora text[];
  v_acao text;
  v_links integer;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  select * into t from blog.textos x where x.endereco = p_endereco for no key update;
  -- o texto novo que não chegou ao site: a publicação foi cancelada no meio, e nada foi gravado
  if p_campos is null and p_arquivo_sha is null then
    update blog.textos x set conferir_com_o_site = false
     where x.id = t.id and x.situacao = 'rascunho' and x.conferir_com_o_site
       and not exists (select 1 from blog.pedidos p where p.texto_id = x.id and p.situacao = 'publicando');
    if not found then
      raise exception 'blog: não há o que acertar sem o arquivo' using errcode = '22023';
    end if;
    perform blog.registrar('robo', 'texto_acertado', t.id, jsonb_build_object('acao', 'fora_do_site'));
    return jsonb_build_object('texto', t.id, 'acao', 'fora_do_site');
  end if;
  if t.id is null then
    return blog.importar_do_site(p_endereco, p_campos, p_arquivo_sha) || jsonb_build_object('acao', 'importado');
  end if;
  if exists (select 1 from blog.pedidos p where p.texto_id = t.id and p.situacao = 'publicando') then
    raise exception 'blog: o texto % está sendo publicado', t.id using errcode = 'MB072';
  end if;
  perform blog.so_chaves(p_campos, array['titulo', 'titulo_seo', 'descricao', 'resumo', 'corpo', 'imagem', 'imagem_descricao',
    'grupo', 'guia', 'servico', 'autor', 'faq', 'publicado', 'atualizado', 'hora']);
  if p_arquivo_sha is null or p_arquivo_sha !~ '^[0-9a-f]{40}([0-9a-f]{24})?$' or blog.data(p_campos, 'publicado') is null then
    raise exception 'blog: o acerto pede a data de publicação e o sha do arquivo' using errcode = '22023';
  end if;
  s.titulo := blog.txt_cru(p_campos, 'titulo', 300);
  s.titulo_seo := blog.txt_cru(p_campos, 'titulo_seo', 300);
  s.descricao := blog.txt_cru(p_campos, 'descricao', 1000);
  s.resumo := blog.txt_cru(p_campos, 'resumo', 2000);
  s.corpo := blog.txt_cru(p_campos, 'corpo', 600000);
  s.imagem := blog.txt_cru(p_campos, 'imagem', 500);
  s.imagem_descricao := blog.txt_cru(p_campos, 'imagem_descricao', 500);
  s.grupo := blog.txt_cru(p_campos, 'grupo', 60);
  s.guia := blog.txt_cru(p_campos, 'guia', 150);
  s.servico := blog.txt_cru(p_campos, 'servico', 200);
  s.autor := blog.txt_cru(p_campos, 'autor', 80);
  s.faq := nullif(nullif(p_campos -> 'faq', 'null'::jsonb), '[]'::jsonb);
  if s.titulo is null or s.corpo is null then
    raise exception 'blog: texto sem título ou sem corpo' using errcode = 'MB014';
  end if;
  v_fora := blog.post_fora_do_formato(s);
  if cardinality(v_fora) > 0 then
    raise exception 'blog: há campo do post fora do formato' using errcode = '23514', detail = array_to_string(v_fora, ', ');
  end if;

  -- a versão que o site tem: a que o banco já dá como no ar, ou outra congelada do mesmo texto (o pedido que caiu no meio)
  select x.* into v from blog.versoes x
   where x.texto_id = t.id and x.congelada_em is not null and blog.post_json(x) = blog.post_json(s)
   order by (x.id is not distinct from t.versao_no_ar_id) desc, x.id desc limit 1;
  if found then
    v_acao := case when v.id is not distinct from t.versao_no_ar_id then 'sha' else 'versao_do_banco' end;
  elsif t.situacao = 'rascunho' then
    -- um arquivo que não veio daqui ocupa o endereço de um texto que nunca foi ao ar: quem decide é uma pessoa
    return jsonb_build_object('texto', t.id, 'acao', 'endereco_ocupado');
  else
    v_acao := 'versao_do_site';
    insert into blog.versoes (texto_id, numero, origem, base_no_ar_id, titulo, titulo_seo, descricao, resumo, corpo, imagem,
                              imagem_descricao, grupo, guia, servico, autor, faq, relacao_comercial, conteudo_sha256,
                              congelada_em, congelada_por)
      select t.id, (select max(x.numero) + 1 from blog.versoes x where x.texto_id = t.id), 'importada', t.versao_no_ar_id,
             s.titulo, s.titulo_seo, s.descricao, s.resumo, s.corpo, s.imagem, s.imagem_descricao, s.grupo, s.guia, s.servico,
             s.autor, s.faq, a.relacao_comercial, repeat('0', 64), now(), 'importacao'
        from blog.versoes a where a.id = t.versao_no_ar_id
      returning * into v;
  end if;

  update blog.textos x set
    situacao = 'no_ar', versao_no_ar_id = v.id,
    -- quem não tinha rascunho aberto passa a ter a versão do site como atual; rascunho aberto fica, e a tela avisa
    versao_atual_id = case when x.versao_atual_id is not distinct from t.versao_no_ar_id then v.id else x.versao_atual_id end,
    publicado = coalesce(x.publicado, blog.data(p_campos, 'publicado')),
    hora = case when x.publicado is null then blog.txt(p_campos, 'hora', 5) else x.hora end,
    atualizado = blog.data(p_campos, 'atualizado'), arquivo_sha = p_arquivo_sha, conferir_com_o_site = false
  where x.id = t.id;

  -- o pedido que gravou no site e não chegou a ser concluído: a ficha dele fecha, como na conclusão
  if v_acao = 'versao_do_banco' then
    update blog.fichas f set fechada_em = now(), fechada_por = 'publicacao'
     where f.fechada_em is null
       and f.id = (select p.ficha_id from blog.pedidos p where p.versao_id = v.id and p.iniciado_em is not null order by p.id desc limit 1);
  end if;
  -- e os links que ele levou para este texto passam a aplicados
  update blog.links l set aplicado_em = clock_timestamp(), aplicado_no_pedido_id = q.id
    from (select distinct on (p.texto_id) p.texto_id, p.id from blog.pedidos p
           where p.iniciado_em is not null and p.situacao in ('falhou', 'no_ar') order by p.texto_id, p.id desc) q
   where l.de_texto_id = t.id and l.situacao = 'aceito' and l.aplicado_em is null and l.trecho_antes is not null
     and q.texto_id = l.para_texto_id and position(l.trecho_depois in s.corpo) > 0
     and blog.ocorrencias(replace(s.corpo, l.trecho_depois, ''), l.trecho_antes) = 0;
  get diagnostics v_links = row_count;
  perform blog.registrar('robo', 'texto_acertado', t.id, jsonb_build_object('acao', v_acao, 'versao', v.id, 'links', v_links));
  return jsonb_build_object('texto', t.id, 'versao', v.id, 'acao', v_acao, 'links', v_links);
end $$;
comment on function blog_publicacao.acertar_texto(text, jsonb, text) is
  'O banco passa a dizer o que o site diz: recebe o endereço, os campos do post como estão na main do site e o sha do arquivo. acao: "sha" (o texto é o mesmo, só o arquivo mudou), "versao_do_banco" (o site tem uma versão congelada que o banco não dava como no ar: um pedido que gravou e caiu), "versao_do_site" (o arquivo foi mexido no repositório: entra como versão nova, e o rascunho aberto fica para trás, com aviso na tela), "importado" (texto que o banco não tinha), "fora_do_site" (sem campos e sem sha: rascunho marcado cujo arquivo não está no site) ou "endereco_ocupado" (o endereço é de um rascunho e o arquivo não é dele: nada muda). Tira a marca de conferência. A data de publicação e a hora que o banco já tinha não mudam. Texto sendo publicado: MB072. Campo fora do formato: 22023, 23514 ou MB014. Só o papel blog_publicador executa.';

create function blog_publicacao.confirmar_no_ar(p_pedido bigint, p_aviso text default null) returns boolean
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_aviso text := nullif(left(btrim(coalesce(p_aviso, ''), E' \t\r\n'), 500), '');
  v_texto bigint;
begin
  update blog.pedidos p set aviso = v_aviso, confirmado_em = case when v_aviso is null then clock_timestamp() end
   where p.id = p_pedido and p.situacao = 'no_ar' and p.confirmado_em is null
   returning p.texto_id into v_texto;
  if not found then
    return false;
  end if;
  perform blog.registrar('robo', case when v_aviso is null then 'pagina_confirmada' else 'pagina_nao_confirmada' end, v_texto,
                         jsonb_build_object('pedido', p_pedido));
  return true;
end $$;
comment on function blog_publicacao.confirmar_no_ar(bigint, text) is
  'Depois de gravado no site: sem aviso, o robô abriu a página e ela estava igual ao texto; com aviso, ainda não, e por quê. A confirmação é uma só. Falso quando não havia o que confirmar. Só o papel blog_publicador executa.';

-- 6. Quem executa o quê -------------------------------------------------------------------------------------------------

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p
            where (p.pronamespace = 'blog'::regnamespace
                   and p.proname in ('objeto_da_imagem', 'preparar_publicacao', 'guardar_links_de_imagem', 'post_json'))
               or (p.pronamespace = 'blog_publicacao'::regnamespace
                   and p.proname in ('pegar_proximo', 'estado_do_banco', 'acertar_texto', 'confirmar_no_ar')) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;
grant execute on function blog.preparar_publicacao(), blog.guardar_links_de_imagem(jsonb) to authenticated;
grant execute on function
  blog_publicacao.pegar_proximo(text),
  blog_publicacao.estado_do_banco(),
  blog_publicacao.acertar_texto(text, jsonb, text),
  blog_publicacao.confirmar_no_ar(bigint, text)
to blog_publicador;
comment on schema blog_publicacao is
  'As funções do robô da publicação do blog (MOT-584). Não expor na API. Só o papel blog_publicador tem usage e executa. Função nova aqui leva revoke de public.';
