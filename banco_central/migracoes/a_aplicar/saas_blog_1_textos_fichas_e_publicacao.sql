-- Módulo Blog do SaaS da MOTIM, parte 1: o banco. Textos, versões, fichas, imagens, fontes dos números, links
-- sugeridos, checagem, lista de leitura, pedidos de publicação e registro de mudanças (MOT-584, filho do MOT-370).
-- Nome no Supabase: saas_blog_1_textos_fichas_e_publicacao. Vem depois da saas_geo_4 (usa saas.e_membro()).
-- Só o banco: nenhuma tela, nenhuma edge function e nenhuma credencial. Nada daqui fala com o GitHub.
--
-- Decisões do Felipe em 24/12/2026, confirmadas em 25/12/2026 (plano do blog):
--   - toda conta @motim.cc escreve e publica, sem aprovação de outra pessoa;
--   - o botão Publicar grava o post como arquivo no repositório do site. No GitHub entra só o número do texto;
--   - a checagem tem três níveis (barra, avisa, informa) e dois modos (texto e correção pequena);
--   - ficha de oito campos antes do editor, reduzida para notícia da casa, com a decisão sobre texto parecido;
--   - texto novo só publica com ao menos um link vindo de outro texto, menos notícia da casa;
--   - quem assina é a MOTIM. Pessoa só com o OK dela registrado, com nome e data.
--
-- O que cria:
--   1. O esquema blog, que entra em "Exposed schemas" da API (Felipe, pelo painel, na aplicação). Catorze tabelas, todas
--      com RLS ligada e forçada, sem regra por linha e sem grant: nem anon, nem authenticated, nem service_role leem ou
--      gravam tabela. Todo acesso passa por função security definer, que confere saas.e_membro(). O search_path das
--      funções é "pg_catalog, pg_temp", e não o vazio do resto da casa: com o caminho vazio, o Postgres procura tipo e
--      tabela primeiro no esquema temporário da sessão, e o robô, que entra por conexão direta, criaria ali um tipo
--      "text" que rodaria código como o dono dentro da função. Com pg_temp por último, isso não acontece. Tabela e
--      função seguem sempre com o esquema escrito.
--   2. As funções da tela (execute só para authenticated): ficha, texto, rascunho, imagem, número, link, checagem,
--      lista de leitura, pedido de publicação e as leituras. Quem não é membro recebe 42501 em todas, inclusive nas
--      de leitura.
--   3. blog.pedir_publicacao: as regras de publicar valem aqui, e não só na tela (seção "Regras de publicar").
--   4. O esquema blog_publicacao, que NÃO vai para "Exposed schemas", e o papel blog_publicador, sem login e sem senha:
--      as três funções que o workflow de publicação (PR 5) vai chamar para pegar o pedido, concluir e registrar a falha.
--      A senha do papel entra na PR 5, com o OK do Felipe, fora deste repositório, que é público.
--   5. blog.carregar_fichas_planejadas(jsonb), sem execute para ninguém: só o dono a chama, por SQL. É por ela que as
--      peças do planejamento entram, como dado, sem passar pelo repositório.
--   6. blog.importar_do_site(text, jsonb, text), também sem execute para ninguém: o texto importado entra como "no ar"
--      sem ficha e sem link, e a conta da tela usaria isso para publicar texto novo como correção pequena. Quem roda a
--      importação dos textos antigos, e por onde, é decisão da PR 7.
--
-- Rascunho nunca é barrado: salvar não confere ficha, checagem, link, campo obrigatório nem o formato de grupo, guia,
-- serviço, autor, imagem e perguntas frequentes. O campo entra pela metade, e o formato é cobrado no pedido (MB016).
--
-- Regras de publicar (blog.pedir_publicacao). Cada recusa tem o seu código:
--   MB001 a versão pedida não é a mais nova do texto          MB009 texto novo sem link aceito vindo de outro texto no ar
--   MB002 o texto já tem pedido na fila ou publicando         MB010 texto assinado por pessoa sem o OK dela registrado
--   MB003 texto sem endereço                                  MB011 atualização de conteúdo sem "o que mudou"
--   MB004 correção pequena em texto que nunca foi ao ar       MB012 atualização de conteúdo igual ao que está no ar
--   MB005 sem checagem desta versão neste modo                MB013 o texto no ar mudou depois que este rascunho começou
--   MB006 a checagem tem item que barra                       MB014 título ou corpo vazio
--   MB007 lista de leitura sem a assinatura de quem pede      MB015 imagem do texto sem descrição ou sem origem
--   MB008 ficha ausente ou incompleta (só no modo texto)      MB016 campo do post fora do formato
-- Com o pedido na fila ou publicando, o que ele conferiu não muda: a ficha, o OK de autoria, as imagens e a decisão
-- dos links que chegam ao texto recusam com MB002 até o pedido fechar. E o robô confere de novo, ao pegar o pedido,
-- se o rascunho segue em dia e se o link de entrada segue valendo (o texto de origem pode ter mudado no ar).
-- A checagem é calculada fora do banco (o módulo do site, PR 2B) e chega aqui pela conta de quem escreve. O banco
-- garante que ela é da versão exata (a versão congela ao ser checada) e que nada vira pedido com item que barra. O
-- workflow de publicação roda a checagem de novo antes de gravar no site.
--
-- O que fica pronto para as PRs seguintes, sem estar construído aqui:
--   - retirar com 301 ou 410 e agendar (PR 6): blog.textos.situacao e blog.pedidos.tipo são listas fechadas que ganham
--     valor novo ('retirado', 'retirar'), e blog.pedidos ganha a coluna do agendamento;
--   - medição (PR 9): as tabelas novas apontam para blog.textos (id) e o blog.registro já dá a linha do tempo;
--   - publicação direta no site oficial (PR 8): blog.pedidos.destino só aceita 'previa' hoje.
--
-- O que este arquivo não traz, de propósito: título ou conteúdo de peça do planejamento, nome de cliente e nome de
-- pessoa. O repositório é público.

-- 0. Travas de ordem ---------------------------------------------------------------------------------------------------

do $$
begin
  -- as tabelas têm RLS forçada, sem regra por linha: as funções só leem e gravam se o dono delas passa por cima da RLS
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_blog_1: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('saas.e_membro()') is null then
    raise exception 'saas_blog_1: aplique antes a saas_geo_1 e a saas_geo_4';
  end if;
  -- as peças internas são security invoker e chamam a e_membro como o dono
  if not has_function_privilege(current_user, 'saas.e_membro()', 'execute') then
    raise exception 'saas_blog_1: % não executa saas.e_membro()', current_user;
  end if;
  if to_regnamespace('blog') is not null or to_regnamespace('blog_publicacao') is not null then
    raise exception 'saas_blog_1: já aplicada, ou há um esquema blog de outra origem';
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname = 'blog_publicador') then
    raise exception 'saas_blog_1: o papel blog_publicador já existe; confira de onde veio antes de aplicar';
  end if;
end $$;

create schema blog;
revoke all on schema blog from public, anon, authenticated, service_role;
grant usage on schema blog to authenticated;
comment on schema blog is
  'Módulo Blog do SaaS da MOTIM (MOT-584). Exposto na API só pelas funções: nenhuma tabela tem grant. Função nova aqui leva revoke de public, anon, authenticated e service_role, e só o grant que a tela precisa.';

-- 1. Tabelas -----------------------------------------------------------------------------------------------------------

create table blog.textos (
  id                   bigint generated always as identity primary key,
  endereco             text,
  origem               text not null,
  situacao             text not null default 'rascunho',
  versao_atual_id      bigint,
  versao_no_ar_id      bigint,
  publicado            date,
  hora                 text,
  atualizado           date,
  arquivo_sha          text,
  conferir_com_o_site  boolean not null default false,
  criado_por           uuid,
  criado_por_email     text,
  criado_em            timestamptz not null default now(),
  constraint textos_endereco_unico unique (endereco),
  constraint textos_endereco check (endereco ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(endereco) <= 120),
  constraint textos_origem check (origem in ('saas', 'site')),
  constraint textos_situacao check (situacao in ('rascunho', 'no_ar')),
  constraint textos_hora check (hora ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  constraint textos_publicado check (publicado >= date '2000-01-01'),
  constraint textos_atualizado check (atualizado >= date '2000-01-01'),
  constraint textos_no_ar check (
    (situacao = 'no_ar') = (versao_no_ar_id is not null)
    and (situacao <> 'no_ar' or (endereco is not null and publicado is not null and versao_atual_id is not null))),
  constraint textos_arquivo_sha check (arquivo_sha ~ '^[0-9a-f]{40}([0-9a-f]{24})?$')
);
comment on table blog.textos is
  'Um texto do blog por endereço. origem: saas (nasceu no editor) ou site (importado do repositório do site). situacao: rascunho (nunca foi ao ar) ou no_ar. versao_atual_id é a última versão salva; versao_no_ar_id, a que está publicada. publicado (AAAA-MM-DD) e hora (HH:MM, de São Paulo) são os campos do arquivo do post. arquivo_sha: o arquivo do post como o site o tinha na última publicação ou importação, para notar mudança feita por fora. conferir_com_o_site: o banco não conseguiu repetir uma troca de frase que o site recebeu, ou um pedido foi cancelado com a publicação em andamento. A marca sai quando uma publicação do texto termina; com ela, o endereço não muda.';
comment on column blog.textos.endereco is
  'O nome do arquivo do post e o endereço /blog/<endereco>/. Só minúsculas, números e hífen. Não muda depois da primeira publicação.';

create table blog.versoes (
  id                 bigint generated always as identity primary key,
  texto_id           bigint not null references blog.textos (id),
  numero             integer not null,
  revisao            integer not null default 1,
  origem             text not null default 'editor',
  base_no_ar_id      bigint references blog.versoes (id),
  titulo             text,
  titulo_seo         text,
  descricao          text,
  resumo             text,
  corpo              text,
  imagem             text,
  imagem_descricao   text,
  grupo              text,
  guia               text,
  servico            text,
  autor              text,
  faq                jsonb,
  teve_ia            boolean,
  relacao_comercial  text,
  conteudo_sha256    text not null,
  criada_por         uuid,
  criada_por_email   text,
  criada_em          timestamptz not null default now(),
  salva_em           timestamptz not null default now(),
  congelada_em       timestamptz,
  congelada_por      text,
  constraint versoes_numero_unico unique (texto_id, numero),
  constraint versoes_numero check (numero >= 1 and revisao >= 1),
  constraint versoes_origem check (origem in ('editor', 'importada', 'link')),
  constraint versoes_titulo check (length(titulo) <= 300),
  constraint versoes_titulo_seo check (length(titulo_seo) <= 300),
  constraint versoes_descricao check (length(descricao) <= 1000),
  constraint versoes_resumo check (length(resumo) <= 2000),
  constraint versoes_corpo check (length(corpo) <= 600000),
  -- imagem, grupo, guia, serviço e autor só têm o tamanho conferido aqui: o rascunho guarda o campo pela metade, e o
  -- formato é cobrado no pedido e na importação (blog.post_fora_do_formato)
  constraint versoes_imagem check (length(imagem) <= 500),
  constraint versoes_imagem_descricao check (length(imagem_descricao) <= 500),
  constraint versoes_grupo check (length(grupo) <= 60),
  constraint versoes_guia check (length(guia) <= 150),
  constraint versoes_servico check (length(servico) <= 200),
  constraint versoes_autor check (length(autor) <= 80),
  constraint versoes_relacao_comercial check (length(relacao_comercial) <= 500),
  constraint versoes_sha check (conteudo_sha256 ~ '^[0-9a-f]{64}$'),
  constraint versoes_congelada check ((congelada_em is null) = (congelada_por is null)),
  constraint versoes_congelada_por check (congelada_por in ('checagem', 'importacao', 'link'))
);
create index versoes_texto on blog.versoes (texto_id, numero desc);
comment on table blog.versoes is
  'O histórico de cada texto. O salvamento automático regrava a versão aberta e sobe a revisao; a versão congela (congelada_em) quando é checada, importada do site ou criada pela troca de frase de um link, e daí em diante não muda nem some. Salvar por cima de versão congelada, ou de versão de outra pessoa, abre a versão seguinte. base_no_ar_id: a versão que estava no ar quando esta começou. autor nulo: quem assina é a MOTIM. conteudo_sha256 é calculado pelo banco sobre os campos do post. O rascunho pode guardar grupo, guia, serviço, autor, imagem e perguntas frequentes pela metade; a versão que vai ao ar passou pelo formato (blog.post_fora_do_formato).';
comment on column blog.versoes.teve_ia is 'Se houve IA na escrita. Nulo: ninguém respondeu.';
comment on column blog.versoes.relacao_comercial is 'A relação comercial do texto, se houver (por exemplo, link pago ou trocado). Nulo: nada declarado.';

alter table blog.textos
  add constraint textos_versao_atual foreign key (versao_atual_id) references blog.versoes (id),
  add constraint textos_versao_no_ar foreign key (versao_no_ar_id) references blog.versoes (id);

create table blog.fichas (
  id                   bigint generated always as identity primary key,
  chave_planejamento   text,
  titulo_provisorio    text,
  perguntas            text[] not null default '{}',
  termo_principal      text,
  tipo_texto           text,
  natureza             text,
  leitor               text,
  momento              text,
  pagina_principal     text,
  pagina_destino       text,
  angulo               text,
  prova                text,
  recorte              text,
  por_que_agora        text,
  buscas_alvo          text[] not null default '{}',
  pergunta_monitor     text,
  assina               text,
  data_prevista        date,
  alvo_endereco        text,
  parecidos            jsonb not null default '[]',
  decisao              text,
  decisao_por          uuid,
  decisao_por_email    text,
  decisao_em           timestamptz,
  texto_id             bigint references blog.textos (id),
  texto_nasceu_daqui   boolean not null default false,
  criada_por           uuid,
  criada_por_email     text,
  criada_em            timestamptz not null default now(),
  atualizada_por       uuid,
  atualizada_por_email text,
  atualizada_em        timestamptz not null default now(),
  fechada_em           timestamptz,
  fechada_por          text,
  descarte_motivo      text,
  constraint fichas_chave_unica unique (chave_planejamento),
  constraint fichas_chave check (chave_planejamento ~ '^[A-Za-z0-9._-]{1,40}$'),
  constraint fichas_titulo_provisorio check (length(titulo_provisorio) <= 300),
  constraint fichas_perguntas check (cardinality(perguntas) <= 5 and array_position(perguntas, null) is null
                                     and length(array_to_string(perguntas, '')) <= 1500),
  constraint fichas_termo check (length(termo_principal) <= 200),
  constraint fichas_tipo_texto check (tipo_texto in ('definicao', 'metodo', 'comparacao', 'lista', 'opiniao',
                                                     'historia_de_cliente', 'noticia_da_casa')),
  constraint fichas_natureza check (natureza in ('novo', 'atualizacao')),
  constraint fichas_textos_curtos check (length(leitor) <= 500 and length(momento) <= 500 and length(angulo) <= 1000
                                         and length(prova) <= 2000 and length(por_que_agora) <= 1000
                                         and length(pergunta_monitor) <= 500),
  constraint fichas_paginas check (pagina_principal ~ '^/[^[:space:][:cntrl:]]*$' and length(pagina_principal) <= 300
                                   and pagina_destino ~ '^/[^[:space:][:cntrl:]]*$' and length(pagina_destino) <= 300),
  constraint fichas_recorte check (recorte in ('preco', 'lei', 'veiculo', 'setor', 'dado_local', 'nenhum')),
  constraint fichas_buscas_alvo check (cardinality(buscas_alvo) <= 20 and array_position(buscas_alvo, null) is null
                                       and length(array_to_string(buscas_alvo, '')) <= 3000),
  constraint fichas_assina check (assina ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(assina) <= 80),
  constraint fichas_alvo_endereco check (alvo_endereco ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(alvo_endereco) <= 120),
  constraint fichas_parecidos check (jsonb_typeof(parecidos) = 'array' and jsonb_array_length(parecidos) <= 10
                                     and length(parecidos::text) <= 6000),
  constraint fichas_decisao check (decisao in ('novo', 'atualizar', 'juntar')),
  constraint fichas_decisao_assinada check ((decisao is null) = (decisao_em is null) and (decisao is null) = (decisao_por is null)
                                            and (decisao is null) = (decisao_por_email is null)),
  -- a decisão combina com "texto novo ou atualização": novo fica sem texto até o texto nascer; atualizar e juntar apontam o texto
  constraint fichas_decisao_e_natureza check (
    decisao is null
    or (decisao = 'novo' and natureza = 'novo')
    or (decisao in ('atualizar', 'juntar') and natureza = 'atualizacao' and texto_id is not null)),
  constraint fichas_nasceu check (not texto_nasceu_daqui or (texto_id is not null and natureza = 'novo')),
  constraint fichas_fechada check ((fechada_em is null) = (fechada_por is null)),
  constraint fichas_fechada_por check (fechada_por in ('publicacao', 'descarte')),
  constraint fichas_descarte_motivo check (length(descarte_motivo) <= 300
                                           and (descarte_motivo is null or fechada_por = 'descarte'))
);
create unique index fichas_uma_aberta_por_texto on blog.fichas (texto_id) where fechada_em is null and texto_id is not null;
comment on table blog.fichas is
  'A ficha do texto, preenchida antes do editor. Oito campos obrigatórios: perguntas, termo_principal, tipo_texto, natureza (texto novo ou atualização), leitor e momento, pagina_principal e pagina_destino, angulo e prova; mais a decisão sobre texto parecido (novo, atualizar ou juntar, com quem decidiu e quando). Notícia da casa usa a ficha reduzida: tipo_texto, natureza, angulo e prova. A ficha pode existir incompleta (as peças do planejamento entram assim, com chave_planejamento); o que falta sai em blog.ficha_falta. Um texto tem no máximo uma ficha aberta; ela fecha quando o texto vai ao ar com ela, ou por descarte.';
comment on column blog.fichas.alvo_endereco is
  'Na peça do planejamento que atualiza um texto antigo ainda não importado, o endereço dele. Vira texto_id pela decisão, depois da importação.';

create table blog.autorizacoes_de_autoria (
  id                    bigint generated always as identity primary key,
  texto_id              bigint not null references blog.textos (id),
  autor                 text not null,
  ok_de                 text not null,
  ok_em                 date not null,
  registrada_por        uuid not null,
  registrada_por_email  text not null,
  registrada_em         timestamptz not null default now(),
  revogada_em           timestamptz,
  revogada_por          uuid,
  revogada_por_email    text,
  constraint autorizacoes_autor check (autor ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(autor) <= 80),
  constraint autorizacoes_ok_de check (ok_de = btrim(ok_de) and length(ok_de) between 2 and 120),
  constraint autorizacoes_ok_em check (ok_em >= date '2026-01-01' and ok_em <= (registrada_em at time zone 'America/Sao_Paulo')::date),
  constraint autorizacoes_revogada check ((revogada_em is null) = (revogada_por is null)
                                          and (revogada_em is null) = (revogada_por_email is null))
);
create unique index autorizacoes_uma_ativa on blog.autorizacoes_de_autoria (texto_id, autor) where revogada_em is null;
comment on table blog.autorizacoes_de_autoria is
  'O OK de uma pessoa para assinar um texto: o autor (o identificador dela no site), o nome de quem deu o OK, a data do OK e quem registrou. Sem linha ativa, o texto assinado por pessoa não vira pedido de publicação. Revogar não apaga.';

create table blog.presencas (
  texto_id  bigint not null references blog.textos (id),
  usuario   uuid not null,
  email     text not null,
  desde     timestamptz not null default now(),
  visto_em  timestamptz not null default now(),
  primary key (texto_id, usuario)
);
comment on table blog.presencas is
  'Quem está com o texto aberto no editor. A tela chama blog.marcar_presenca de tempos em tempos; quem não aparece há mais de 2 minutos sai do aviso.';

create table blog.imagens (
  id                   bigint generated always as identity primary key,
  texto_id             bigint not null references blog.textos (id),
  caminho              text not null,
  descricao            text,
  origem_tipo          text,
  origem               text,
  largura              integer,
  altura               integer,
  bytes                bigint,
  sha256               text,
  tipo_mime            text,
  registrada_por       uuid not null,
  registrada_por_email text not null,
  registrada_em        timestamptz not null default now(),
  atualizada_em        timestamptz not null default now(),
  removida_em          timestamptz,
  removida_por         uuid,
  constraint imagens_caminho check (caminho ~ '^[^[:space:][:cntrl:]]+$' and length(caminho) <= 500),
  constraint imagens_descricao check (length(descricao) <= 500),
  constraint imagens_origem_tipo check (origem_tipo in ('propria', 'cliente', 'veiculo', 'banco_de_imagens', 'ia', 'outra')),
  constraint imagens_origem check (length(origem) <= 500),
  constraint imagens_medidas check (largura between 1 and 20000 and altura between 1 and 20000),
  constraint imagens_bytes check (bytes between 1 and 52428800),
  constraint imagens_sha check (sha256 ~ '^[0-9a-f]{64}$'),
  constraint imagens_tipo_mime check (tipo_mime in ('image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/gif')),
  constraint imagens_removida check ((removida_em is null) = (removida_por is null))
);
-- um caminho por texto entre as imagens que valem: a removida não ocupa o caminho, e ele pode ser registrado de novo
create unique index imagens_caminho_unico on blog.imagens (texto_id, caminho) where removida_em is null;
comment on table blog.imagens is
  'As imagens de um texto: onde o arquivo está (caminho), a descrição (o texto alternativo), a origem (origem_tipo e origem: de onde veio, crédito ou licença), as medidas e o sha256. Descrição e origem podem faltar no rascunho; com imagem sem descrição ou sem origem, o texto não vira pedido de publicação (MB015). SVG não entra. Remover só marca, e o mesmo caminho pode ser registrado de novo.';

create table blog.numeros (
  id                    bigint generated always as identity primary key,
  valor                 text not null,
  o_que_mede            text,
  exemplo_de_conta      boolean not null default false,
  fonte_tipo            text,
  fonte_nome            text,
  fonte_url             text,
  periodo               text,
  autorizado_por        text,
  autorizado_em         date,
  registrado_por        uuid not null,
  registrado_por_email  text not null,
  registrado_em         timestamptz not null default now(),
  atualizado_por        uuid,
  atualizado_em         timestamptz not null default now(),
  constraint numeros_valor check (valor = btrim(valor) and length(valor) between 1 and 200),
  constraint numeros_o_que_mede check (length(o_que_mede) <= 500),
  constraint numeros_fonte_tipo check (fonte_tipo in ('publica', 'propria', 'cliente')),
  constraint numeros_fonte_nome check (length(fonte_nome) <= 300),
  constraint numeros_fonte_url check (fonte_url ~ '^https://[^[:space:][:cntrl:]]+$' and length(fonte_url) <= 2000),
  constraint numeros_periodo check (length(periodo) <= 200),
  constraint numeros_autorizado_por check (length(autorizado_por) <= 200),
  constraint numeros_autorizado_em check (autorizado_em >= date '2000-01-01')
);
comment on table blog.numeros is
  'Um número citado no blog e a fonte dele: o valor como aparece no texto, o que mede, a fonte (tipo, nome e link), o período e, em dado próprio ou de cliente, quem autorizou e quando. exemplo_de_conta: o número é só um exemplo de conta e não pede fonte. O que falta sai em blog.numero_falta. Onde cada número é usado: blog.numero_usos.';

create table blog.numero_usos (
  id                    bigint generated always as identity primary key,
  numero_id             bigint not null references blog.numeros (id),
  texto_id              bigint not null references blog.textos (id),
  onde                  text not null default '',
  registrado_por        uuid not null,
  registrado_por_email  text not null,
  registrado_em         timestamptz not null default now(),
  constraint numero_usos_unico unique (numero_id, texto_id, onde),
  constraint numero_usos_onde check (length(onde) <= 300)
);
create index numero_usos_texto on blog.numero_usos (texto_id);
comment on table blog.numero_usos is 'Onde um número é usado: o texto e, se a tela disser, o lugar dentro dele.';

create table blog.checagens (
  id               bigint generated always as identity primary key,
  versao_id        bigint not null references blog.versoes (id),
  modo             text not null,
  regras           text not null,
  conteudo_sha256  text not null,
  feita_por        uuid not null,
  feita_por_email  text not null,
  feita_em         timestamptz not null default clock_timestamp(),
  constraint checagens_modo check (modo in ('texto', 'correcao')),
  constraint checagens_regras check (regras ~ '^[A-Za-z0-9._-]{1,40}$'),
  constraint checagens_sha check (conteudo_sha256 ~ '^[0-9a-f]{64}$')
);
create index checagens_versao on blog.checagens (versao_id, id desc);
comment on table blog.checagens is
  'O resultado da checagem de uma versão, num modo: texto (texto novo ou atualização de conteúdo, passa por tudo) ou correcao (correção pequena em texto antigo, só barra o que a própria edição quebrou). regras: a versão do módulo de checagem que calculou. A mais nova de cada versão e modo é a que vale. Os itens ficam em blog.checagem_itens.';

create table blog.checagem_itens (
  checagem_id  bigint not null references blog.checagens (id),
  ordem        integer not null,
  tipo         text not null,
  nivel        text,
  codigo       text not null,
  onde         text,
  detalhe      text,
  primary key (checagem_id, ordem),
  constraint checagem_itens_ordem check (ordem between 1 and 500),
  constraint checagem_itens_tipo check (tipo in ('maquina', 'leitura')),
  constraint checagem_itens_nivel check (nivel in ('barra', 'avisa', 'informa')),
  -- item de máquina tem nível; item de leitura não tem: ele é a lista que a pessoa marca
  constraint checagem_itens_forma check ((tipo = 'maquina') = (nivel is not null)),
  constraint checagem_itens_codigo check (codigo ~ '^[a-z0-9_]{1,60}$'),
  constraint checagem_itens_onde check (length(onde) <= 300),
  constraint checagem_itens_detalhe check (length(detalhe) <= 1000)
);
comment on table blog.checagem_itens is
  'Cada item de uma checagem. tipo maquina: achado da checagem automática, em três níveis (barra, avisa, informa). tipo leitura: item que depende de leitura e que a pessoa marca na lista (blog.leituras).';

create table blog.leituras (
  id                  bigint generated always as identity primary key,
  checagem_id         bigint not null references blog.checagens (id),
  codigos             text[] not null,
  nome                text not null,
  assinada_por        uuid not null,
  assinada_por_email  text not null,
  assinada_em         timestamptz not null default now(),
  constraint leituras_uma_por_pessoa unique (checagem_id, assinada_por),
  constraint leituras_nome check (nome = btrim(nome) and length(nome) between 2 and 120),
  constraint leituras_codigos check (array_position(codigos, null) is null)
);
comment on table blog.leituras is
  'A lista de leitura assinada: quem leu, com o nome que a pessoa escreveu, a conta, a data e os itens marcados (todos os itens de leitura da checagem). Sem a assinatura de quem pede, a versão não vira pedido de publicação.';

create table blog.pedidos (
  id                   bigint generated always as identity primary key,
  texto_id             bigint not null references blog.textos (id),
  versao_id            bigint not null references blog.versoes (id),
  tipo                 text not null,
  modo                 text not null,
  destino              text not null default 'previa',
  checagem_id          bigint not null references blog.checagens (id),
  leitura_id           bigint not null references blog.leituras (id),
  ficha_id             bigint references blog.fichas (id),
  o_que_mudou          text,
  situacao             text not null default 'na_fila',
  pedido_por           uuid not null,
  pedido_por_email     text not null,
  pedido_em            timestamptz not null default clock_timestamp(),
  iniciado_em          timestamptz,
  execucao             text,
  publicado            date,
  hora                 text,
  atualizado           date,
  concluido_em         timestamptz,
  commit_sha           text,
  arquivo_sha          text,
  etapa_falha          text,
  motivo_falha         text,
  cancelado_por        uuid,
  cancelado_por_email  text,
  constraint pedidos_tipo check (tipo in ('publicar', 'atualizar')),
  constraint pedidos_modo check (modo in ('texto', 'correcao')),
  constraint pedidos_destino check (destino in ('previa')),
  constraint pedidos_modo_e_tipo check (tipo = 'atualizar' or modo = 'texto'),
  constraint pedidos_ficha check ((modo = 'texto') = (ficha_id is not null)),
  constraint pedidos_o_que_mudou check (length(o_que_mudou) <= 2000),
  constraint pedidos_situacao check (situacao in ('na_fila', 'publicando', 'no_ar', 'falhou')),
  constraint pedidos_execucao check (execucao ~ '^[A-Za-z0-9._:/-]{1,200}$'),
  constraint pedidos_hora check (hora ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  constraint pedidos_commit check (commit_sha ~ '^[0-9a-f]{40}([0-9a-f]{24})?$'),
  constraint pedidos_arquivo_sha check (arquivo_sha ~ '^[0-9a-f]{40}([0-9a-f]{24})?$'),
  constraint pedidos_etapa_falha check (etapa_falha ~ '^[a-z_]{1,40}$'),
  constraint pedidos_motivo_falha check (btrim(motivo_falha) <> '' and length(motivo_falha) <= 500),
  constraint pedidos_cancelado check ((cancelado_por is null) = (cancelado_por_email is null)),
  constraint pedidos_forma check (
    case situacao
      when 'na_fila' then iniciado_em is null and concluido_em is null and motivo_falha is null and commit_sha is null
      when 'publicando' then iniciado_em is not null and publicado is not null and concluido_em is null
                             and motivo_falha is null and commit_sha is null
      when 'no_ar' then iniciado_em is not null and publicado is not null and concluido_em is not null
                        and commit_sha is not null and arquivo_sha is not null and motivo_falha is null
      when 'falhou' then concluido_em is not null and motivo_falha is not null and etapa_falha is not null
                         and commit_sha is null
    end)
);
create unique index pedidos_um_aberto_por_texto on blog.pedidos (texto_id) where situacao in ('na_fila', 'publicando');
create index pedidos_texto on blog.pedidos (texto_id, id desc);
comment on table blog.pedidos is
  'Os pedidos de publicação e o andamento de cada um: na_fila, publicando, no_ar ou falhou, com a etapa e o motivo da falha em português. tipo: publicar (a primeira vez) ou atualizar. modo: o da checagem. Um texto tem no máximo um pedido aberto. Guarda a versão, a checagem, a lista de leitura e a ficha com que o pedido nasceu, as datas que o arquivo do post leva (decididas quando a publicação começa) e, no fim, o commit e o arquivo gravados no site. destino: só a prévia, até a troca do site.';

create table blog.links (
  id                     bigint generated always as identity primary key,
  de_texto_id            bigint not null references blog.textos (id),
  para_texto_id          bigint references blog.textos (id),
  para_caminho           text,
  ancora                 text,
  trecho_antes           text,
  trecho_depois          text,
  frase_nova             boolean not null default false,
  por_maquina            boolean not null,
  nota                   numeric(7, 4),
  situacao               text not null default 'sugerido',
  sugerido_por           uuid not null,
  sugerido_por_email     text not null,
  sugerido_em            timestamptz not null default now(),
  decidido_por           uuid,
  decidido_por_email     text,
  decidido_em            timestamptz,
  aplicado_em            timestamptz,
  aplicado_no_pedido_id  bigint references blog.pedidos (id),
  constraint links_um_destino check ((para_texto_id is null) <> (para_caminho is null)),
  constraint links_outro_texto check (para_texto_id is distinct from de_texto_id),
  constraint links_para_caminho check (para_caminho ~ '^/[^[:space:][:cntrl:]]*$' and length(para_caminho) <= 300),
  constraint links_ancora check (length(ancora) <= 300),
  -- a troca de frase: o trecho como está no texto de origem e como fica com o link. Os dois ou nenhum.
  constraint links_trechos check ((trecho_antes is null) = (trecho_depois is null) and trecho_antes <> trecho_depois
                                  and length(trecho_antes) between 1 and 5000 and length(trecho_depois) between 1 and 6000),
  constraint links_troca_so_entre_textos check (trecho_antes is null or para_texto_id is not null),
  constraint links_frase_nova check (not frase_nova or trecho_antes is not null),
  constraint links_nota check (nota >= 0 and nota <= 100),
  constraint links_situacao check (situacao in ('sugerido', 'aceito', 'recusado')),
  constraint links_decisao check ((situacao = 'sugerido') = (decidido_em is null) and (decidido_em is null) = (decidido_por is null)
                                  and (decidido_em is null) = (decidido_por_email is null)),
  constraint links_aplicado check ((aplicado_em is null) = (aplicado_no_pedido_id is null)
                                   and (aplicado_em is null or (situacao = 'aceito' and trecho_antes is not null)))
);
create index links_de on blog.links (de_texto_id);
create index links_para on blog.links (para_texto_id);
comment on table blog.links is
  'Os links sugeridos, nos dois sentidos: de_texto_id é o texto onde o link fica; o destino é outro texto (para_texto_id) ou uma página do site (para_caminho). Para um texto, "sai" é o link em que ele é a origem e "entra", aquele em que é o destino. Cada sugestão guarda quem aceitou ou recusou e quando. Com trecho_antes e trecho_depois, aceitar é a troca de uma frase do texto de origem, que já está no ar: a publicação do texto de destino leva a troca ao site e marca aplicado_em. frase_nova: a pessoa escreveu a frase, porque o texto de origem não tinha lugar pronto.';

create table blog.registro (
  id        bigint generated always as identity primary key,
  quando    timestamptz not null default clock_timestamp(),
  por       text not null,
  usuario   uuid,
  email     text,
  acao      text not null,
  texto_id  bigint references blog.textos (id),
  detalhe   jsonb not null default '{}',
  constraint registro_por check (por in ('conta', 'robo', 'carga')),
  constraint registro_conta check ((por = 'conta') = (usuario is not null) and (usuario is null) = (email is null)),
  constraint registro_acao check (acao ~ '^[a-z_]{1,40}$'),
  constraint registro_detalhe check (jsonb_typeof(detalhe) = 'object' and length(detalhe::text) <= 4000)
);
create index registro_texto on blog.registro (texto_id, id desc);
comment on table blog.registro is
  'O registro de mudanças do módulo: quem (a conta, o robô da publicação ou uma carga), quando, a ação e os números do que mudou. Nunca o conteúdo do texto. Só recebe linha nova: mudar ou apagar é recusado por gatilho.';

-- 2. Acesso às tabelas: nenhum ----------------------------------------------------------------------------------------

do $$
declare t text;
begin
  for t in select c.relname from pg_catalog.pg_class c where c.relnamespace = 'blog'::regnamespace and c.relkind = 'r' loop
    execute format('revoke all on table blog.%I from public, anon, authenticated, service_role', t);
    execute format('alter table blog.%I enable row level security', t);
    execute format('alter table blog.%I force row level security', t);
  end loop;
  for t in select c.relname from pg_catalog.pg_class c where c.relnamespace = 'blog'::regnamespace and c.relkind = 'S' loop
    execute format('revoke all on sequence blog.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;
-- Nenhuma regra por linha, de propósito: se alguém der um grant de tabela por engano, a RLS forçada devolve zero linhas
-- e recusa toda escrita. Em 17/12/2026 o projeto não tinha privilégio padrão fora de public, storage e dos esquemas do
-- Supabase [medido em pg_default_acl]; os revokes ficam para o dia em que houver, e o ensaio sobe com um privilégio
-- padrão hostil para eles valerem.

-- 3. Gatilhos: o que nenhuma função, de hoje ou de depois, pode desfazer ---------------------------------------------

create function blog.so_acrescenta() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
  raise exception 'blog: % não aceita % (é histórico)', tg_table_name, lower(tg_op) using errcode = 'MB090';
end $$;

create trigger registro_so_acrescenta before update or delete on blog.registro
  for each row execute function blog.so_acrescenta();
create trigger registro_sem_truncate before truncate on blog.registro
  for each statement execute function blog.so_acrescenta();
create trigger checagens_so_acrescenta before update or delete on blog.checagens
  for each row execute function blog.so_acrescenta();
create trigger checagem_itens_so_acrescenta before update or delete on blog.checagem_itens
  for each row execute function blog.so_acrescenta();
create trigger leituras_so_acrescenta before update or delete on blog.leituras
  for each row execute function blog.so_acrescenta();
create trigger versoes_nao_apaga before delete on blog.versoes
  for each row execute function blog.so_acrescenta();
create trigger pedidos_nao_apaga before delete on blog.pedidos
  for each row execute function blog.so_acrescenta();
create trigger textos_nao_apaga before delete on blog.textos
  for each row execute function blog.so_acrescenta();

-- A versão congelada não muda, e o banco calcula o sha do conteúdo: só os campos que viram o arquivo do post.
create function blog.versoes_guarda() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
  if tg_op = 'UPDATE' then
    if old.congelada_em is not null then
      raise exception 'blog: a versão % está congelada e não muda', old.id using errcode = 'MB091';
    end if;
    if new.texto_id <> old.texto_id or new.numero <> old.numero or new.origem <> old.origem
       or new.base_no_ar_id is distinct from old.base_no_ar_id or new.criada_por is distinct from old.criada_por
       or new.criada_por_email is distinct from old.criada_por_email or new.criada_em <> old.criada_em then
      raise exception 'blog: o texto, o número, a origem, a base e a autoria da versão % não mudam', old.id using errcode = 'MB091';
    end if;
  end if;
  new.conteudo_sha256 := encode(sha256(convert_to(jsonb_build_object(
    'titulo', new.titulo, 'titulo_seo', new.titulo_seo, 'descricao', new.descricao, 'resumo', new.resumo,
    'corpo', new.corpo, 'imagem', new.imagem, 'imagem_descricao', new.imagem_descricao, 'grupo', new.grupo,
    'guia', new.guia, 'servico', new.servico, 'autor', new.autor, 'faq', new.faq)::text, 'UTF8')), 'hex');
  return new;
end $$;
create trigger versoes_guarda before insert or update on blog.versoes
  for each row execute function blog.versoes_guarda();

-- O andamento do pedido só anda para a frente: na_fila -> publicando -> no_ar, ou falhou a partir dos dois primeiros.
create function blog.pedidos_guarda() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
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
create trigger pedidos_guarda before update on blog.pedidos
  for each row execute function blog.pedidos_guarda();

-- O endereço trava na primeira publicação, o texto no ar não volta a rascunho, e as versões apontadas são do próprio texto.
create function blog.textos_guarda() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
begin
  if tg_op = 'UPDATE' then
    if old.publicado is not null and (new.endereco is distinct from old.endereco or new.publicado is distinct from old.publicado
                                      or new.hora is distinct from old.hora) then
      raise exception 'blog: o endereço, a data e a hora do texto % não mudam depois de publicado', old.id using errcode = 'MB093';
    end if;
    if new.origem <> old.origem or (old.situacao = 'no_ar' and new.situacao <> 'no_ar') then
      raise exception 'blog: a origem do texto % não muda, e texto no ar não volta a rascunho', old.id using errcode = 'MB093';
    end if;
  end if;
  if (new.versao_atual_id is not null
      and not exists (select 1 from blog.versoes v where v.id = new.versao_atual_id and v.texto_id = new.id))
     or (new.versao_no_ar_id is not null
         and not exists (select 1 from blog.versoes v where v.id = new.versao_no_ar_id and v.texto_id = new.id
                                                           and v.congelada_em is not null)) then
    raise exception 'blog: a versão apontada não é do texto %, ou a versão no ar não está congelada', new.id using errcode = 'MB093';
  end if;
  return new;
end $$;
create trigger textos_guarda before insert or update on blog.textos
  for each row execute function blog.textos_guarda();

-- 4. Peças internas: sem execute para ninguém, só as funções do mesmo dono as chamam ---------------------------------

create function blog.exigir_membro() returns uuid
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null or not coalesce((select saas.e_membro()), false) then
    raise exception 'blog: só para conta do time da MOTIM' using errcode = '42501';
  end if;
  return v_uid;
end $$;

-- Para quem grava: membro, e em read committed. As conferências vêm depois da trava na linha do texto, e num isolamento
-- mais alto elas leriam o banco de antes da trava.
create function blog.exigir_escrita() returns uuid
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v_uid uuid := blog.exigir_membro();
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  return v_uid;
end $$;

create function blog.email_da_conta(p_uid uuid) returns text
language sql stable set search_path = pg_catalog, pg_temp as $$
  select lower(u.email) from auth.users u where u.id = p_uid;
$$;

create function blog.registrar(p_por text, p_acao text, p_texto bigint, p_detalhe jsonb) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v_uid uuid := case when p_por = 'conta' then auth.uid() end;
begin
  insert into blog.registro (por, usuario, email, acao, texto_id, detalhe)
  values (p_por, v_uid, blog.email_da_conta(v_uid), p_acao, p_texto, jsonb_strip_nulls(coalesce(p_detalhe, '{}'::jsonb)));
end $$;

-- O jsonb dos campos é um objeto e só tem chave conhecida: campo com o nome errado é erro, e não silêncio.
create function blog.so_chaves(p jsonb, p_permitidas text[]) returns void
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
declare v_fora text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'blog: os campos têm de vir num objeto' using errcode = '22023';
  end if;
  select string_agg(k, ', ' order by k) into v_fora from jsonb_object_keys(p) k where k <> all (p_permitidas);
  if v_fora is not null then
    raise exception 'blog: campo desconhecido: %', v_fora using errcode = '22023';
  end if;
end $$;

-- Texto de formulário: sem espaço nas pontas, vazio vira nulo.
create function blog.txt(p jsonb, k text, p_max integer) returns text
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
declare v text;
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return null; end if;
  if jsonb_typeof(p -> k) <> 'string' then
    raise exception 'blog: o campo % tem de ser texto', k using errcode = '22023';
  end if;
  v := btrim(p ->> k, E' \t\r\n');
  if length(v) > p_max then
    raise exception 'blog: o campo % passa de % caracteres', k, p_max using errcode = '22023';
  end if;
  return nullif(v, '');
end $$;

-- Texto do post e trecho de link: como veio, sem tirar espaço (abrir e salvar um texto antigo não pode mudá-lo). Vazio vira nulo.
create function blog.txt_cru(p jsonb, k text, p_max integer) returns text
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return null; end if;
  if jsonb_typeof(p -> k) <> 'string' then
    raise exception 'blog: o campo % tem de ser texto', k using errcode = '22023';
  end if;
  if length(p ->> k) > p_max then
    raise exception 'blog: o campo % passa de % caracteres', k, p_max using errcode = '22023';
  end if;
  return nullif(p ->> k, '');
end $$;

create function blog.lista(p jsonb, k text, p_max_itens integer, p_max integer) returns text[]
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
declare v text[];
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return '{}'::text[]; end if;
  if jsonb_typeof(p -> k) <> 'array'
     or exists (select 1 from jsonb_array_elements(p -> k) e where jsonb_typeof(e) <> 'string') then
    raise exception 'blog: o campo % tem de ser uma lista de textos', k using errcode = '22023';
  end if;
  select coalesce(array_agg(btrim(e.v, E' \t\r\n') order by e.o), '{}'::text[]) into v
    from jsonb_array_elements_text(p -> k) with ordinality e(v, o) where btrim(e.v, E' \t\r\n') <> '';
  if cardinality(v) > p_max_itens or exists (select 1 from unnest(v) x where length(x) > p_max) then
    raise exception 'blog: o campo % aceita até % itens de até % caracteres', k, p_max_itens, p_max using errcode = '22023';
  end if;
  return v;
end $$;

-- Data no formato do arquivo do post: AAAA-MM-DD, e um dia que existe.
create function blog.data(p jsonb, k text) returns date
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return null; end if;
  if jsonb_typeof(p -> k) <> 'string' or (p ->> k) !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    raise exception 'blog: o campo % tem de ser uma data AAAA-MM-DD', k using errcode = '22023';
  end if;
  begin
    -- o to_date aceita o dia 30 de fevereiro e anda para março: só vale a data que volta igual
    if to_char(to_date(p ->> k, 'YYYY-MM-DD'), 'YYYY-MM-DD') <> (p ->> k) then
      raise exception 'dia que não existe';
    end if;
    return to_date(p ->> k, 'YYYY-MM-DD');
  exception when others then
    raise exception 'blog: o campo % não é uma data que existe', k using errcode = '22023';
  end;
end $$;

create function blog.bool(p jsonb, k text) returns boolean
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return null; end if;
  if jsonb_typeof(p -> k) <> 'boolean' then
    raise exception 'blog: o campo % tem de ser verdadeiro ou falso', k using errcode = '22023';
  end if;
  return (p ->> k)::boolean;
end $$;

create function blog.inteiro(p jsonb, k text) returns bigint
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  if p -> k is null or jsonb_typeof(p -> k) = 'null' then return null; end if;
  if jsonb_typeof(p -> k) <> 'number' or (p ->> k) !~ '^-?[0-9]{1,15}$' then
    raise exception 'blog: o campo % tem de ser um número inteiro', k using errcode = '22023';
  end if;
  return (p ->> k)::bigint;
end $$;

-- As perguntas frequentes do post, na forma que vai ao site: uma lista de 1 a 20 pares pergunta e resposta, só com
-- essas duas chaves, as duas preenchidas.
create function blog.faq_valida(p jsonb) returns boolean
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select p is null or (
    jsonb_typeof(p) = 'array' and jsonb_array_length(p) between 1 and 20
    and not exists (
      select 1 from jsonb_array_elements(p) e
       where jsonb_typeof(e) <> 'object'
          or (select count(*) from jsonb_object_keys(e)) <> 2
          or coalesce(jsonb_typeof(e -> 'pergunta') <> 'string', true)
          or coalesce(jsonb_typeof(e -> 'resposta') <> 'string', true)
          or length(e ->> 'pergunta') not between 1 and 500
          or length(e ->> 'resposta') not between 1 and 5000));
$$;
-- No rascunho o par pode estar pela metade: a pergunta sem a resposta, ou vazia. Segue sendo uma lista de 1 a 20
-- objetos, só com as chaves pergunta e resposta, cada uma um texto (até 500 e 5000 caracteres) ou nula.
create function blog.faq_de_rascunho(p jsonb) returns boolean
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select p is null or (
    jsonb_typeof(p) = 'array' and jsonb_array_length(p) between 1 and 20
    and not exists (
      select 1 from jsonb_array_elements(p) e
       where case when jsonb_typeof(e) <> 'object' then true
                  else exists (select 1 from jsonb_each(e) c
                                where c.key not in ('pergunta', 'resposta')
                                   or jsonb_typeof(c.value) not in ('string', 'null'))
                    or length(coalesce(e ->> 'pergunta', '')) > 500
                    or length(coalesce(e ->> 'resposta', '')) > 5000
             end));
$$;
alter table blog.versoes add constraint versoes_faq check (blog.faq_de_rascunho(faq));

-- O que, nos campos do post, está fora do formato que o site aceita. Vazio: tudo certo. Salvar o rascunho não confere
-- isto; a versão que vira pedido de publicação e o texto importado, sim.
create function blog.post_fora_do_formato(v blog.versoes) returns text[]
language sql stable set search_path = pg_catalog, pg_temp as $$
  select array_remove(array[
    case when v.imagem ~ '[[:space:][:cntrl:]]' then 'imagem' end,
    case when v.grupo !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'grupo' end,
    case when v.guia !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'guia' end,
    case when v.servico !~ '^/[a-z0-9-]+(/[a-z0-9-]+)*/$' then 'servico' end,
    case when v.autor !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then 'autor' end,
    case when not blog.faq_valida(v.faq) then 'faq' end
  ], null);
$$;

-- Quantas vezes o trecho aparece no texto, sem sobreposição.
create function blog.ocorrencias(p_texto text, p_trecho text) returns integer
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select case when coalesce(p_trecho, '') = '' or p_texto is null then 0
              else (length(p_texto) - length(replace(p_texto, p_trecho, ''))) / length(p_trecho) end;
$$;

-- O que falta na ficha para ela valer. Vazio: completa. A ficha de notícia da casa é a reduzida.
create function blog.ficha_falta(f blog.fichas) returns text[]
language sql stable set search_path = pg_catalog, pg_temp as $$
  select array_remove(array[
    case when f.tipo_texto is null then 'tipo_texto' end,
    case when f.natureza is null then 'natureza' end,
    case when f.angulo is null then 'angulo' end,
    case when f.prova is null then 'prova' end,
    case when f.natureza = 'atualizacao' and f.texto_id is null then 'texto_a_atualizar' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and cardinality(f.perguntas) = 0 then 'perguntas' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.termo_principal is null then 'termo_principal' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.leitor is null then 'leitor' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.momento is null then 'momento' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.pagina_principal is null then 'pagina_principal' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.pagina_destino is null then 'pagina_destino' end,
    case when f.tipo_texto is distinct from 'noticia_da_casa' and f.decisao is null then 'decisao_sobre_parecido' end
  ], null);
$$;

-- O que falta no número para ele ter fonte. Exemplo de conta não pede nada.
create function blog.numero_falta(n blog.numeros) returns text[]
language sql stable set search_path = pg_catalog, pg_temp as $$
  select case when n.exemplo_de_conta then '{}'::text[] else array_remove(array[
    case when n.fonte_tipo is null then 'fonte_tipo' end,
    case when n.fonte_nome is null then 'fonte_nome' end,
    case when n.periodo is null then 'periodo' end,
    case when n.fonte_tipo = 'publica' and n.fonte_url is null then 'fonte_url' end,
    case when n.fonte_tipo in ('propria', 'cliente') and n.autorizado_por is null then 'autorizado_por' end,
    case when n.fonte_tipo in ('propria', 'cliente') and n.autorizado_em is null then 'autorizado_em' end
  ], null) end;
$$;

-- Os links aceitos que a publicação de um texto leva ao site: a troca de frase num outro texto que está no ar, em que
-- o trecho de antes aparece uma vez só no corpo que está no ar e o trecho de depois aponta para /blog/<endereço>/.
create function blog.links_de_entrada(p_texto bigint) returns setof blog.links
language sql stable set search_path = pg_catalog, pg_temp as $$
  select l.*
    from blog.links l
    join blog.textos para on para.id = l.para_texto_id
    join blog.textos de on de.id = l.de_texto_id
    join blog.versoes v on v.id = de.versao_no_ar_id
   where l.para_texto_id = p_texto
     and l.situacao = 'aceito'
     and l.aplicado_em is null
     and l.trecho_antes is not null
     and de.situacao = 'no_ar'
     and para.endereco is not null
     and blog.ocorrencias(v.corpo, l.trecho_antes) = 1
     and position('/blog/' || para.endereco || '/' in l.trecho_depois) > 0
     and position('/blog/' || para.endereco || '/' in l.trecho_antes) = 0
   order by l.id;
$$;

-- O rascunho está em dia com o que está no ar? Sim se nada está no ar, se ele é a versão no ar, se nasceu dela
-- (base_no_ar_id), ou se a versão no ar é uma versão do editor mais antiga do mesmo fio: foi pedida, o rascunho
-- continuou dela enquanto o pedido esperava, e ela foi ao ar depois. Não, se o que está no ar veio de fora do fio: a
-- troca de frase de um link, ou outra publicação.
create function blog.rascunho_em_dia(v blog.versoes, p_no_ar bigint) returns boolean
language sql stable set search_path = pg_catalog, pg_temp as $$
  select p_no_ar is null
      or v.id = p_no_ar
      or v.base_no_ar_id is not distinct from p_no_ar
      or exists (select 1 from blog.versoes n
                  where n.id = p_no_ar and n.texto_id = v.texto_id and n.origem = 'editor' and n.numero < v.numero
                    and n.base_no_ar_id is not distinct from v.base_no_ar_id);
$$;

-- 5. A ficha-----------------------------------------------------------------------------------------------------------

-- Com pedido na fila ou publicando, o que a publicação conferiu não muda: OK de autoria, imagens e decisão de link
-- esperam o pedido fechar. A trava na linha do texto põe esta conferência em fila com blog.pedir_publicacao.
create function blog.travar_sem_pedido(p_texto bigint) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
begin
  perform 1 from blog.textos x where x.id = p_texto for no key update;
  if exists (select 1 from blog.pedidos p where p.texto_id = p_texto and p.situacao in ('na_fila', 'publicando')) then
    raise exception 'blog: o texto % tem pedido de publicação aberto; espere o pedido fechar, ou cancele', p_texto
      using errcode = 'MB002';
  end if;
end $$;

create function blog.salvar_ficha(p_id bigint, p_campos jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_email text := blog.email_da_conta(v_uid);
  f blog.fichas;
  v_natureza text;
  v_muda boolean;
begin
  perform blog.so_chaves(p_campos, array['titulo_provisorio', 'perguntas', 'termo_principal', 'tipo_texto', 'natureza',
    'leitor', 'momento', 'pagina_principal', 'pagina_destino', 'angulo', 'prova', 'recorte', 'por_que_agora',
    'buscas_alvo', 'pergunta_monitor', 'assina', 'data_prevista']);
  if p_id is null then
    insert into blog.fichas (criada_por, criada_por_email) values (v_uid, v_email) returning * into f;
  else
    select * into f from blog.fichas x where x.id = p_id for update;
    if not found then
      raise exception 'blog: ficha inexistente' using errcode = 'P0002';
    end if;
    if f.fechada_em is not null then
      raise exception 'blog: a ficha % está fechada e não muda', p_id using errcode = 'MB030';
    end if;
    if exists (select 1 from blog.pedidos p where p.ficha_id = p_id and p.situacao in ('na_fila', 'publicando')) then
      raise exception 'blog: há pedido de publicação aberto com esta ficha' using errcode = 'MB002';
    end if;
  end if;
  v_natureza := case when p_campos ? 'natureza' then blog.txt(p_campos, 'natureza', 20) else f.natureza end;
  v_muda := v_natureza is distinct from f.natureza;
  if v_muda and f.texto_nasceu_daqui then
    raise exception 'blog: o texto já nasceu desta ficha; ela não deixa de ser de texto novo' using errcode = 'MB031';
  end if;
  update blog.fichas x set
    titulo_provisorio = case when p_campos ? 'titulo_provisorio' then blog.txt(p_campos, 'titulo_provisorio', 300) else x.titulo_provisorio end,
    perguntas = case when p_campos ? 'perguntas' then blog.lista(p_campos, 'perguntas', 5, 300) else x.perguntas end,
    termo_principal = case when p_campos ? 'termo_principal' then blog.txt(p_campos, 'termo_principal', 200) else x.termo_principal end,
    tipo_texto = case when p_campos ? 'tipo_texto' then blog.txt(p_campos, 'tipo_texto', 40) else x.tipo_texto end,
    natureza = v_natureza,
    leitor = case when p_campos ? 'leitor' then blog.txt(p_campos, 'leitor', 500) else x.leitor end,
    momento = case when p_campos ? 'momento' then blog.txt(p_campos, 'momento', 500) else x.momento end,
    pagina_principal = case when p_campos ? 'pagina_principal' then blog.txt(p_campos, 'pagina_principal', 300) else x.pagina_principal end,
    pagina_destino = case when p_campos ? 'pagina_destino' then blog.txt(p_campos, 'pagina_destino', 300) else x.pagina_destino end,
    angulo = case when p_campos ? 'angulo' then blog.txt(p_campos, 'angulo', 1000) else x.angulo end,
    prova = case when p_campos ? 'prova' then blog.txt(p_campos, 'prova', 2000) else x.prova end,
    recorte = case when p_campos ? 'recorte' then blog.txt(p_campos, 'recorte', 20) else x.recorte end,
    por_que_agora = case when p_campos ? 'por_que_agora' then blog.txt(p_campos, 'por_que_agora', 1000) else x.por_que_agora end,
    buscas_alvo = case when p_campos ? 'buscas_alvo' then blog.lista(p_campos, 'buscas_alvo', 20, 150) else x.buscas_alvo end,
    pergunta_monitor = case when p_campos ? 'pergunta_monitor' then blog.txt(p_campos, 'pergunta_monitor', 500) else x.pergunta_monitor end,
    assina = case when p_campos ? 'assina' then blog.txt(p_campos, 'assina', 80) else x.assina end,
    data_prevista = case when p_campos ? 'data_prevista' then blog.data(p_campos, 'data_prevista') else x.data_prevista end,
    -- trocar "texto novo" por "atualização", ou o contrário, desfaz a decisão sobre o texto parecido: ela é de outra pergunta
    decisao = case when v_muda then null else x.decisao end,
    decisao_por = case when v_muda then null else x.decisao_por end,
    decisao_por_email = case when v_muda then null else x.decisao_por_email end,
    decisao_em = case when v_muda then null else x.decisao_em end,
    texto_id = case when v_muda then null else x.texto_id end,
    atualizada_por = v_uid, atualizada_por_email = v_email, atualizada_em = now()
  where x.id = f.id;
  perform blog.registrar('conta', case when p_id is null then 'ficha_criada' else 'ficha_alterada' end, f.texto_id,
                         jsonb_build_object('ficha', f.id));
  return f.id;
end $$;
comment on function blog.salvar_ficha(bigint, jsonb) is
  'Cria (p_id nulo) ou muda uma ficha aberta, como membro (senão 42501). Só os campos que vierem mudam; campo desconhecido é erro (22023). Nunca recusa ficha incompleta: o que falta sai em blog.ler_ficha. Trocar a natureza desfaz a decisão sobre o texto parecido. Ficha fechada: MB030. Ficha num pedido de publicação aberto: MB002. Devolve o id.';

create function blog.registrar_decisao_parecido(p_ficha bigint, p_decisao text, p_texto bigint default null,
                                                p_parecidos jsonb default null) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  f blog.fichas;
begin
  select * into f from blog.fichas x where x.id = p_ficha for update;
  if not found then
    raise exception 'blog: ficha inexistente' using errcode = 'P0002';
  end if;
  if f.fechada_em is not null then
    raise exception 'blog: a ficha % está fechada e não muda', p_ficha using errcode = 'MB030';
  end if;
  -- o texto já nasceu desta ficha: a decisão que existe não muda. Só falta decisão quando a ficha era de notícia da
  -- casa, que não a pede, e virou outro tipo depois. Aí vale só "novo", e o texto da ficha segue o mesmo.
  if f.texto_nasceu_daqui and (f.decisao is not null or p_decisao is distinct from 'novo') then
    raise exception 'blog: o texto já nasceu desta ficha; a decisão não muda' using errcode = 'MB031';
  end if;
  if exists (select 1 from blog.pedidos p where p.ficha_id = p_ficha and p.situacao in ('na_fila', 'publicando')) then
    raise exception 'blog: há pedido de publicação aberto com esta ficha' using errcode = 'MB002';
  end if;
  if p_decisao is null or p_decisao not in ('novo', 'atualizar', 'juntar') then
    raise exception 'blog: a decisão é novo, atualizar ou juntar' using errcode = '22023';
  end if;
  if (p_decisao = 'novo') <> (f.natureza is not distinct from 'novo') or f.natureza is null then
    raise exception 'blog: a decisão % não combina com a natureza da ficha (%)', p_decisao, coalesce(f.natureza, 'vazia')
      using errcode = 'MB032';
  end if;
  if (p_decisao = 'novo') <> (p_texto is null) then
    raise exception 'blog: atualizar e juntar pedem o texto; novo, não' using errcode = '22023';
  end if;
  if p_texto is not null and not exists (select 1 from blog.textos t where t.id = p_texto and t.situacao = 'no_ar') then
    raise exception 'blog: só se atualiza texto que está no ar' using errcode = 'MB033';
  end if;
  begin
    update blog.fichas x set
      decisao = p_decisao, decisao_por = v_uid, decisao_por_email = blog.email_da_conta(v_uid), decisao_em = now(),
      texto_id = case when f.texto_nasceu_daqui then x.texto_id else p_texto end,
      parecidos = coalesce(p_parecidos, x.parecidos),
      atualizada_por = v_uid, atualizada_por_email = blog.email_da_conta(v_uid), atualizada_em = now()
    where x.id = p_ficha;
  exception when unique_violation then
    raise exception 'blog: este texto já tem uma ficha aberta' using errcode = 'MB034';
  end;
  perform blog.registrar('conta', 'ficha_decisao', case when f.texto_nasceu_daqui then f.texto_id else p_texto end,
                         jsonb_build_object('ficha', p_ficha, 'decisao', p_decisao));
end $$;
comment on function blog.registrar_decisao_parecido(bigint, text, bigint, jsonb) is
  'Registra a decisão sobre o texto parecido, com quem decidiu e quando: novo (a ficha é de texto novo), ou atualizar ou juntar (a ficha é de atualização, e p_texto é o texto no ar que ela atualiza). p_parecidos guarda os textos que a tela mostrou. Decisão que não combina com a natureza: MB032. Texto fora do ar: MB033. Texto que já tem ficha aberta: MB034. Ficha num pedido de publicação aberto: MB002. Na ficha de onde o texto já nasceu, a decisão registrada não muda (MB031); se ela ainda não tem decisão (era notícia da casa e virou outro tipo), aceita só "novo", e o texto segue o mesmo.';

create function blog.descartar_ficha(p_ficha bigint, p_motivo text default null) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  f blog.fichas;
begin
  select * into f from blog.fichas x where x.id = p_ficha for update;
  if not found then
    raise exception 'blog: ficha inexistente' using errcode = 'P0002';
  end if;
  if f.fechada_em is not null then
    raise exception 'blog: a ficha % já está fechada', p_ficha using errcode = 'MB030';
  end if;
  if f.texto_nasceu_daqui then
    raise exception 'blog: o texto nasceu desta ficha; ela fecha quando ele for ao ar' using errcode = 'MB031';
  end if;
  if exists (select 1 from blog.pedidos p where p.ficha_id = p_ficha and p.situacao in ('na_fila', 'publicando')) then
    raise exception 'blog: há pedido de publicação aberto com esta ficha' using errcode = 'MB002';
  end if;
  -- o motivo é texto livre: fica na ficha, nunca no registro
  update blog.fichas x set fechada_em = now(), fechada_por = 'descarte',
                           descarte_motivo = nullif(left(btrim(coalesce(p_motivo, ''), E' \t\r\n'), 300), '')
   where x.id = p_ficha;
  perform blog.registrar('conta', 'ficha_descartada', f.texto_id, jsonb_build_object('ficha', p_ficha));
end $$;
comment on function blog.descartar_ficha(bigint, text) is
  'Fecha, por descarte, uma ficha aberta que não deu origem a um texto e não está num pedido aberto. Não apaga. O motivo, se vier, fica na ficha (até 300 caracteres) e não vai ao registro.';

-- 6. O texto e o rascunho ---------------------------------------------------------------------------------------------

create function blog.criar_texto(p_ficha bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_email text := blog.email_da_conta(v_uid);
  f blog.fichas;
  v_falta text[];
  v_texto bigint; v_versao bigint;
begin
  select * into f from blog.fichas x where x.id = p_ficha for update;
  if not found then
    raise exception 'blog: ficha inexistente' using errcode = 'P0002';
  end if;
  if f.fechada_em is not null then
    raise exception 'blog: a ficha % está fechada', p_ficha using errcode = 'MB030';
  end if;
  if f.natureza is distinct from 'novo' then
    raise exception 'blog: só ficha de texto novo cria texto; a de atualização aponta o texto que já existe' using errcode = 'MB032';
  end if;
  if f.texto_id is not null then
    raise exception 'blog: esta ficha já tem o texto %', f.texto_id using errcode = 'MB035';
  end if;
  v_falta := blog.ficha_falta(f);
  if cardinality(v_falta) > 0 then
    raise exception 'blog: a ficha está incompleta' using errcode = 'MB008', detail = array_to_string(v_falta, ', ');
  end if;
  insert into blog.textos (origem, criado_por, criado_por_email) values ('saas', v_uid, v_email) returning id into v_texto;
  insert into blog.versoes (texto_id, numero, criada_por, criada_por_email, conteudo_sha256)
    values (v_texto, 1, v_uid, v_email, repeat('0', 64)) returning id into v_versao;
  update blog.textos t set versao_atual_id = v_versao where t.id = v_texto;
  update blog.fichas x set texto_id = v_texto, texto_nasceu_daqui = true where x.id = p_ficha;
  perform blog.registrar('conta', 'texto_criado', v_texto, jsonb_build_object('ficha', p_ficha, 'versao', v_versao));
  return jsonb_build_object('texto', v_texto, 'versao', v_versao, 'numero', 1, 'revisao', 1);
end $$;
comment on function blog.criar_texto(bigint) is
  'Abre o texto de uma ficha de texto novo: só com a ficha completa (MB008, com o que falta no detalhe). Cria o texto em rascunho e a versão 1, vazia. Devolve os números.';

create function blog.importar_do_site(p_endereco text, p_campos jsonb, p_arquivo_sha text) returns jsonb
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid;
  v_email text;
  v_texto bigint; v_versao bigint;
  v_publicado date;
  v blog.versoes;
  v_fora text[];
begin
  perform blog.so_chaves(p_campos, array['titulo', 'titulo_seo', 'descricao', 'resumo', 'corpo', 'imagem', 'imagem_descricao',
    'grupo', 'guia', 'servico', 'autor', 'faq', 'publicado', 'atualizado', 'hora']);
  v_publicado := blog.data(p_campos, 'publicado');
  if p_endereco is null or v_publicado is null or p_arquivo_sha is null then
    raise exception 'blog: a importação pede o endereço, a data de publicação e o sha do arquivo' using errcode = '22023';
  end if;
  if blog.txt_cru(p_campos, 'titulo', 300) is null or blog.txt_cru(p_campos, 'corpo', 600000) is null then
    raise exception 'blog: texto sem título ou sem corpo' using errcode = 'MB014';
  end if;
  begin
    insert into blog.textos (endereco, origem, publicado, hora, atualizado, arquivo_sha, criado_por, criado_por_email)
      values (p_endereco, 'site', v_publicado, blog.txt(p_campos, 'hora', 5), blog.data(p_campos, 'atualizado'),
              p_arquivo_sha, v_uid, v_email)
      returning id into v_texto;
  exception when unique_violation then
    raise exception 'blog: o endereço % já está no banco', p_endereco using errcode = '23505';
  end;
  insert into blog.versoes (texto_id, numero, origem, titulo, titulo_seo, descricao, resumo, corpo, imagem, imagem_descricao,
                            grupo, guia, servico, autor, faq, criada_por, criada_por_email, conteudo_sha256,
                            congelada_em, congelada_por)
    values (v_texto, 1, 'importada', blog.txt_cru(p_campos, 'titulo', 300), blog.txt_cru(p_campos, 'titulo_seo', 300),
            blog.txt_cru(p_campos, 'descricao', 1000), blog.txt_cru(p_campos, 'resumo', 2000),
            blog.txt_cru(p_campos, 'corpo', 600000), blog.txt_cru(p_campos, 'imagem', 500),
            blog.txt_cru(p_campos, 'imagem_descricao', 500), blog.txt_cru(p_campos, 'grupo', 60),
            blog.txt_cru(p_campos, 'guia', 150), blog.txt_cru(p_campos, 'servico', 200), blog.txt_cru(p_campos, 'autor', 80),
            nullif(nullif(p_campos -> 'faq', 'null'::jsonb), '[]'::jsonb), v_uid, v_email, repeat('0', 64), now(),
            'importacao')
    returning * into v;
  v_versao := v.id;
  -- o texto importado entra no ar: os campos têm de estar no formato que o site aceita
  v_fora := blog.post_fora_do_formato(v);
  if cardinality(v_fora) > 0 then
    raise exception 'blog: há campo do post fora do formato' using errcode = '23514', detail = array_to_string(v_fora, ', ');
  end if;
  update blog.textos t set versao_atual_id = v_versao, versao_no_ar_id = v_versao, situacao = 'no_ar' where t.id = v_texto;
  perform blog.registrar('carga', 'texto_importado', v_texto, jsonb_build_object('versao', v_versao, 'endereco', p_endereco));
  return jsonb_build_object('texto', v_texto, 'versao', v_versao, 'numero', 1, 'revisao', 1);
end $$;
comment on function blog.importar_do_site(text, jsonb, text) is
  'Sem execute para ninguém: quem roda é o dono, na carga dos textos antigos (a entrega da importação decide o caminho). Um texto importado entra como "no ar" sem ficha e sem link, e por isso a conta da tela não importa. Traz para o banco um post que já está no site, como ele está: o endereço, os campos do arquivo (com publicado, atualizado e hora) e o sha do arquivo. O texto entra como no ar, com a versão 1 congelada, sem ficha. Os campos do post entram sem tirar espaço. Endereço que já existe: 23505. Formato de endereço, data e hora conferidos (22023 e 23514), e também o de grupo, guia, serviço, autor, imagem e perguntas frequentes (23514, com os campos no detalhe). A lista de perguntas vazia vira nulo.';

create function blog.definir_endereco(p_texto bigint, p_endereco text) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  t blog.textos;
begin
  select * into t from blog.textos x where x.id = p_texto for no key update;
  if not found then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  if t.publicado is not null then
    raise exception 'blog: o endereço não muda depois de publicado' using errcode = 'MB093';
  end if;
  if exists (select 1 from blog.pedidos p where p.texto_id = p_texto and p.situacao in ('na_fila', 'publicando')) then
    raise exception 'blog: há pedido de publicação aberto para este texto' using errcode = 'MB002';
  end if;
  -- um pedido foi cancelado com a publicação em andamento: o site pode ter recebido o post neste endereço
  if t.conferir_com_o_site then
    raise exception 'blog: o texto está marcado para conferência com o site; o endereço não muda' using errcode = 'MB073';
  end if;
  begin
    update blog.textos x set endereco = p_endereco where x.id = p_texto;
  exception when unique_violation then
    raise exception 'blog: o endereço % já é de outro texto', p_endereco using errcode = '23505';
  end;
  perform blog.registrar('conta', 'endereco_definido', p_texto, jsonb_build_object('endereco', p_endereco));
end $$;
comment on function blog.definir_endereco(bigint, text) is
  'Define ou troca o endereço de um texto que nunca foi ao ar e não tem pedido aberto. Só minúsculas, números e hífen (23514). Endereço de outro texto: 23505. Depois de publicado: MB093. Texto marcado para conferência com o site (um pedido dele foi cancelado com a publicação em andamento): MB073.';

create function blog.salvar_rascunho(p_texto bigint, p_versao bigint, p_revisao integer, p_campos jsonb,
                                     p_nova_versao boolean default false, p_trouxe_o_no_ar bigint default null)
returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_email text := blog.email_da_conta(v_uid);
  t blog.textos;
  v blog.versoes;
  n blog.versoes;
  v_nova boolean;
begin
  perform blog.so_chaves(p_campos, array['titulo', 'titulo_seo', 'descricao', 'resumo', 'corpo', 'imagem', 'imagem_descricao',
    'grupo', 'guia', 'servico', 'autor', 'faq', 'teve_ia', 'relacao_comercial']);
  select * into t from blog.textos x where x.id = p_texto for no key update;
  if not found then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  select * into v from blog.versoes x where x.id = t.versao_atual_id;
  if p_versao is distinct from v.id or p_revisao is distinct from v.revisao then
    raise exception 'blog: outra gravação chegou antes; a versão do texto agora é a %, revisão %', v.numero, v.revisao
      using errcode = 'MB020', detail = jsonb_build_object('versao', v.id, 'numero', v.numero, 'revisao', v.revisao)::text;
  end if;
  -- os campos que vierem trocam os da versão atual; os outros ficam como estão
  n := v;
  if p_campos ? 'titulo' then n.titulo := blog.txt_cru(p_campos, 'titulo', 300); end if;
  if p_campos ? 'titulo_seo' then n.titulo_seo := blog.txt_cru(p_campos, 'titulo_seo', 300); end if;
  if p_campos ? 'descricao' then n.descricao := blog.txt_cru(p_campos, 'descricao', 1000); end if;
  if p_campos ? 'resumo' then n.resumo := blog.txt_cru(p_campos, 'resumo', 2000); end if;
  if p_campos ? 'corpo' then n.corpo := blog.txt_cru(p_campos, 'corpo', 600000); end if;
  if p_campos ? 'imagem' then n.imagem := blog.txt_cru(p_campos, 'imagem', 500); end if;
  if p_campos ? 'imagem_descricao' then n.imagem_descricao := blog.txt_cru(p_campos, 'imagem_descricao', 500); end if;
  if p_campos ? 'grupo' then n.grupo := blog.txt_cru(p_campos, 'grupo', 60); end if;
  if p_campos ? 'guia' then n.guia := blog.txt_cru(p_campos, 'guia', 150); end if;
  if p_campos ? 'servico' then n.servico := blog.txt_cru(p_campos, 'servico', 200); end if;
  if p_campos ? 'autor' then n.autor := blog.txt_cru(p_campos, 'autor', 80); end if;
  if p_campos ? 'faq' then n.faq := nullif(nullif(p_campos -> 'faq', 'null'::jsonb), '[]'::jsonb); end if;
  if p_campos ? 'teve_ia' then n.teve_ia := blog.bool(p_campos, 'teve_ia'); end if;
  if p_campos ? 'relacao_comercial' then n.relacao_comercial := blog.txt(p_campos, 'relacao_comercial', 500); end if;

  -- a tela diz que trouxe para o rascunho o que está no ar: só vale se for mesmo a versão que está no ar agora
  if p_trouxe_o_no_ar is not null and p_trouxe_o_no_ar is distinct from t.versao_no_ar_id then
    raise exception 'blog: a versão % não é a que está no ar', p_trouxe_o_no_ar using errcode = 'MB013';
  end if;
  -- versão congelada não muda, e cada versão tem um autor só: nos dois casos, e quando a tela pede, abre a seguinte
  v_nova := v.congelada_em is not null or v.criada_por is distinct from v_uid or coalesce(p_nova_versao, false)
            or p_trouxe_o_no_ar is not null;
  if v_nova then
    -- a base da versão nova: a versão no ar que a tela trouxe; ou a de onde ela sai, se essa está no ar; ou a mesma
    -- base de onde ela sai. Abrir versão nova não põe o rascunho em dia sozinho.
    insert into blog.versoes (texto_id, numero, base_no_ar_id, titulo, titulo_seo, descricao, resumo, corpo, imagem,
                              imagem_descricao, grupo, guia, servico, autor, faq, teve_ia, relacao_comercial,
                              criada_por, criada_por_email, conteudo_sha256)
      values (t.id, (select max(x.numero) + 1 from blog.versoes x where x.texto_id = t.id),
              coalesce(p_trouxe_o_no_ar, case when v.id = t.versao_no_ar_id then v.id else v.base_no_ar_id end),
              n.titulo, n.titulo_seo, n.descricao, n.resumo, n.corpo, n.imagem, n.imagem_descricao, n.grupo, n.guia,
              n.servico, n.autor, n.faq, n.teve_ia, n.relacao_comercial, v_uid, v_email, repeat('0', 64))
      returning * into n;
    update blog.textos x set versao_atual_id = n.id where x.id = t.id;
    perform blog.registrar('conta', 'versao_criada', t.id, jsonb_build_object('versao', n.id, 'numero', n.numero));
  else
    update blog.versoes x set
      titulo = n.titulo, titulo_seo = n.titulo_seo, descricao = n.descricao, resumo = n.resumo, corpo = n.corpo,
      imagem = n.imagem, imagem_descricao = n.imagem_descricao, grupo = n.grupo, guia = n.guia, servico = n.servico,
      autor = n.autor, faq = n.faq, teve_ia = n.teve_ia, relacao_comercial = n.relacao_comercial,
      revisao = x.revisao + 1, salva_em = now()
    where x.id = v.id
    returning * into n;
  end if;
  return jsonb_build_object('versao', n.id, 'numero', n.numero, 'revisao', n.revisao, 'nova', v_nova,
                            'conteudo_sha256', n.conteudo_sha256);
end $$;
comment on function blog.salvar_rascunho(bigint, bigint, integer, jsonb, boolean, bigint) is
  'Salva o rascunho de um texto, como membro (senão 42501). Nunca é barrado por ficha, checagem ou link, nem pelo formato de grupo, guia, serviço, autor, imagem e perguntas frequentes: o campo entra pela metade e o formato é cobrado no pedido (MB016). A lista de perguntas vazia vira nulo; cada par pode vir sem a resposta. p_versao e p_revisao são os que a tela leu: se outra gravação chegou antes, MB020, com a versão e a revisão de agora no detalhe, e nada é gravado. Regrava a versão aberta de quem salva e sobe a revisão; abre a versão seguinte se a atual está congelada, se é de outra pessoa ou se p_nova_versao vier verdadeiro. p_trouxe_o_no_ar: a tela avisou que o texto no ar mudou, a pessoa trouxe a mudança para o rascunho, e este é o número da versão no ar que ela trouxe (se não for a que está no ar agora, MB013); abre versão nova, em dia. Só os campos que vierem mudam. Devolve a versão, o número, a revisão e o sha do conteúdo.';

create function blog.registrar_ok_de_autoria(p_texto bigint, p_autor text, p_ok_de text, p_ok_em date) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_id bigint;
begin
  if not exists (select 1 from blog.textos t where t.id = p_texto) then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  begin
    insert into blog.autorizacoes_de_autoria (texto_id, autor, ok_de, ok_em, registrada_por, registrada_por_email)
      values (p_texto, p_autor, btrim(coalesce(p_ok_de, '')), p_ok_em, v_uid, blog.email_da_conta(v_uid))
      returning id into v_id;
  exception when unique_violation then
    raise exception 'blog: este texto já tem o OK registrado para este autor' using errcode = '23505';
  end;
  perform blog.registrar('conta', 'autoria_ok', p_texto, jsonb_build_object('autorizacao', v_id));
  return v_id;
end $$;
comment on function blog.registrar_ok_de_autoria(bigint, text, text, date) is
  'Registra o OK de uma pessoa para assinar um texto: o identificador do autor, o nome de quem deu o OK e a data do OK (não futura), com a conta que registrou. Sem isto, texto assinado por pessoa não vira pedido de publicação (MB010).';

create function blog.revogar_ok_de_autoria(p_autorizacao bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_texto bigint;
begin
  select a.texto_id into v_texto from blog.autorizacoes_de_autoria a where a.id = p_autorizacao;
  if found then
    perform blog.travar_sem_pedido(v_texto);
  end if;
  update blog.autorizacoes_de_autoria a
     set revogada_em = now(), revogada_por = v_uid, revogada_por_email = blog.email_da_conta(v_uid)
   where a.id = p_autorizacao and a.revogada_em is null
   returning a.texto_id into v_texto;
  if not found then
    raise exception 'blog: autorização inexistente ou já revogada' using errcode = 'P0002';
  end if;
  perform blog.registrar('conta', 'autoria_ok_revogado', v_texto, jsonb_build_object('autorizacao', p_autorizacao));
end $$;
comment on function blog.revogar_ok_de_autoria(bigint) is 'Revoga um OK de autoria, com quem revogou e quando. Não apaga a linha. Com pedido de publicação aberto no texto: MB002.';

create function blog.marcar_presenca(p_texto bigint) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_uid uuid := blog.exigir_membro();
begin
  if not exists (select 1 from blog.textos t where t.id = p_texto) then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  insert into blog.presencas as pr (texto_id, usuario, email) values (p_texto, v_uid, blog.email_da_conta(v_uid))
  on conflict (texto_id, usuario) do update
    set visto_em = now(),
        desde = case when pr.visto_em < now() - interval '2 minutes' then now() else pr.desde end;
  return coalesce((select jsonb_agg(jsonb_build_object('email', p.email, 'desde', p.desde) order by p.desde, p.email)
                     from blog.presencas p
                    where p.texto_id = p_texto and p.usuario <> v_uid and p.visto_em > now() - interval '2 minutes'),
                  '[]'::jsonb);
end $$;
comment on function blog.marcar_presenca(bigint) is
  'Diz que a conta está com o texto aberto e devolve quem mais está (e-mail e desde quando), entre os vistos nos últimos 2 minutos. A tela chama de tempos em tempos.';

create function blog.sair_do_texto(p_texto bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_uid uuid := blog.exigir_membro();
begin
  delete from blog.presencas p where p.texto_id = p_texto and p.usuario = v_uid;
end $$;
comment on function blog.sair_do_texto(bigint) is 'Tira a conta do aviso de quem está editando o texto.';

-- 7. Imagens, números e links -----------------------------------------------------------------------------------------

create function blog.registrar_imagem(p_texto bigint, p_campos jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_id bigint;
begin
  perform blog.so_chaves(p_campos, array['caminho', 'descricao', 'origem_tipo', 'origem', 'largura', 'altura', 'bytes',
                                         'sha256', 'tipo_mime']);
  if not exists (select 1 from blog.textos t where t.id = p_texto) then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  perform blog.travar_sem_pedido(p_texto);
  if blog.txt(p_campos, 'caminho', 500) is null then
    raise exception 'blog: a imagem pede o caminho do arquivo' using errcode = '22023';
  end if;
  begin
    insert into blog.imagens (texto_id, caminho, descricao, origem_tipo, origem, largura, altura, bytes, sha256, tipo_mime,
                              registrada_por, registrada_por_email)
      values (p_texto, blog.txt(p_campos, 'caminho', 500), blog.txt(p_campos, 'descricao', 500),
              blog.txt(p_campos, 'origem_tipo', 30), blog.txt(p_campos, 'origem', 500), blog.inteiro(p_campos, 'largura'),
              blog.inteiro(p_campos, 'altura'), blog.inteiro(p_campos, 'bytes'), blog.txt(p_campos, 'sha256', 64),
              blog.txt(p_campos, 'tipo_mime', 30), v_uid, blog.email_da_conta(v_uid))
      returning id into v_id;
  exception when unique_violation then
    raise exception 'blog: este texto já tem uma imagem neste caminho' using errcode = '23505';
  end;
  perform blog.registrar('conta', 'imagem_registrada', p_texto, jsonb_build_object('imagem', v_id));
  return v_id;
end $$;
comment on function blog.registrar_imagem(bigint, jsonb) is
  'Registra uma imagem de um texto: o caminho do arquivo e, se já houver, a descrição, a origem, as medidas, o tamanho, o sha256 e o tipo. Descrição e origem podem vir depois (blog.corrigir_imagem), mas sem elas o texto não vira pedido de publicação. Com pedido de publicação aberto no texto: MB002.';

create function blog.corrigir_imagem(p_imagem bigint, p_campos jsonb) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_texto bigint;
begin
  perform blog.so_chaves(p_campos, array['descricao', 'origem_tipo', 'origem', 'largura', 'altura']);
  select i.texto_id into v_texto from blog.imagens i where i.id = p_imagem;
  if found then
    perform blog.travar_sem_pedido(v_texto);
  end if;
  update blog.imagens i set
    descricao = case when p_campos ? 'descricao' then blog.txt(p_campos, 'descricao', 500) else i.descricao end,
    origem_tipo = case when p_campos ? 'origem_tipo' then blog.txt(p_campos, 'origem_tipo', 30) else i.origem_tipo end,
    origem = case when p_campos ? 'origem' then blog.txt(p_campos, 'origem', 500) else i.origem end,
    largura = case when p_campos ? 'largura' then blog.inteiro(p_campos, 'largura') else i.largura end,
    altura = case when p_campos ? 'altura' then blog.inteiro(p_campos, 'altura') else i.altura end,
    atualizada_em = now()
  where i.id = p_imagem and i.removida_em is null
  returning i.texto_id into v_texto;
  if not found then
    raise exception 'blog: imagem inexistente ou removida' using errcode = 'P0002';
  end if;
  perform blog.registrar('conta', 'imagem_corrigida', v_texto, jsonb_build_object('imagem', p_imagem));
end $$;
comment on function blog.corrigir_imagem(bigint, jsonb) is 'Corrige a descrição, a origem e as medidas de uma imagem não removida. O caminho e o arquivo não mudam. Com pedido de publicação aberto no texto: MB002.';

create function blog.remover_imagem(p_imagem bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_texto bigint;
begin
  select i.texto_id into v_texto from blog.imagens i where i.id = p_imagem;
  if found then
    perform blog.travar_sem_pedido(v_texto);
  end if;
  update blog.imagens i set removida_em = now(), removida_por = v_uid
   where i.id = p_imagem and i.removida_em is null
   returning i.texto_id into v_texto;
  if not found then
    raise exception 'blog: imagem inexistente ou já removida' using errcode = 'P0002';
  end if;
  perform blog.registrar('conta', 'imagem_removida', v_texto, jsonb_build_object('imagem', p_imagem));
end $$;
comment on function blog.remover_imagem(bigint) is 'Marca uma imagem como removida do texto. Não apaga a linha nem o arquivo. O mesmo caminho pode ser registrado de novo, como imagem nova. Com pedido de publicação aberto no texto: MB002.';

create function blog.salvar_numero(p_id bigint, p_campos jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_id bigint := p_id;
begin
  perform blog.so_chaves(p_campos, array['valor', 'o_que_mede', 'exemplo_de_conta', 'fonte_tipo', 'fonte_nome', 'fonte_url',
                                         'periodo', 'autorizado_por', 'autorizado_em']);
  if p_id is null then
    if blog.txt(p_campos, 'valor', 200) is null then
      raise exception 'blog: o número pede o valor, como aparece no texto' using errcode = '22023';
    end if;
    insert into blog.numeros (valor, registrado_por, registrado_por_email)
      values (blog.txt(p_campos, 'valor', 200), v_uid, blog.email_da_conta(v_uid)) returning id into v_id;
  end if;
  update blog.numeros n set
    valor = case when p_campos ? 'valor' then blog.txt(p_campos, 'valor', 200) else n.valor end,
    o_que_mede = case when p_campos ? 'o_que_mede' then blog.txt(p_campos, 'o_que_mede', 500) else n.o_que_mede end,
    exemplo_de_conta = case when p_campos ? 'exemplo_de_conta' then coalesce(blog.bool(p_campos, 'exemplo_de_conta'), false)
                            else n.exemplo_de_conta end,
    fonte_tipo = case when p_campos ? 'fonte_tipo' then blog.txt(p_campos, 'fonte_tipo', 20) else n.fonte_tipo end,
    fonte_nome = case when p_campos ? 'fonte_nome' then blog.txt(p_campos, 'fonte_nome', 300) else n.fonte_nome end,
    fonte_url = case when p_campos ? 'fonte_url' then blog.txt(p_campos, 'fonte_url', 2000) else n.fonte_url end,
    periodo = case when p_campos ? 'periodo' then blog.txt(p_campos, 'periodo', 200) else n.periodo end,
    autorizado_por = case when p_campos ? 'autorizado_por' then blog.txt(p_campos, 'autorizado_por', 200) else n.autorizado_por end,
    autorizado_em = case when p_campos ? 'autorizado_em' then blog.data(p_campos, 'autorizado_em') else n.autorizado_em end,
    atualizado_por = v_uid, atualizado_em = now()
  where n.id = v_id;
  if not found then
    raise exception 'blog: número inexistente' using errcode = 'P0002';
  end if;
  perform blog.registrar('conta', 'numero_salvo', null, jsonb_build_object('numero', v_id, 'novo', p_id is null));
  return v_id;
end $$;
comment on function blog.salvar_numero(bigint, jsonb) is
  'Cria (p_id nulo) ou corrige um número e a fonte dele. exemplo_de_conta verdadeiro: o número é só um exemplo de conta e não pede fonte. O que falta para ele ter fonte sai em blog.listar_numeros. Devolve o id.';

create function blog.usar_numero(p_numero bigint, p_texto bigint, p_onde text default '') returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_onde text := btrim(coalesce(p_onde, ''), E' \t\r\n');
  v_id bigint;
begin
  if not exists (select 1 from blog.numeros n where n.id = p_numero)
     or not exists (select 1 from blog.textos t where t.id = p_texto) then
    raise exception 'blog: número ou texto inexistente' using errcode = 'P0002';
  end if;
  insert into blog.numero_usos (numero_id, texto_id, onde, registrado_por, registrado_por_email)
    values (p_numero, p_texto, v_onde, v_uid, blog.email_da_conta(v_uid))
  on conflict (numero_id, texto_id, onde) do nothing
  returning id into v_id;
  if v_id is null then
    select u.id into v_id from blog.numero_usos u where u.numero_id = p_numero and u.texto_id = p_texto and u.onde = v_onde;
    return v_id;
  end if;
  perform blog.registrar('conta', 'numero_usado', p_texto, jsonb_build_object('numero', p_numero, 'uso', v_id));
  return v_id;
end $$;
comment on function blog.usar_numero(bigint, bigint, text) is
  'Liga um número a um texto em que ele é usado, com o lugar dentro do texto, se a tela disser. Repetir não duplica. Devolve o id do uso.';

create function blog.deixar_de_usar_numero(p_uso bigint) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  u blog.numero_usos;
begin
  delete from blog.numero_usos x where x.id = p_uso returning * into u;
  if not found then
    raise exception 'blog: uso inexistente' using errcode = 'P0002';
  end if;
  perform blog.registrar('conta', 'numero_fora_de_uso', u.texto_id, jsonb_build_object('numero', u.numero_id, 'uso', p_uso));
end $$;
comment on function blog.deixar_de_usar_numero(bigint) is 'Desfaz a ligação de um número com um texto. O número e a fonte dele ficam.';

create function blog.sugerir_link(p_campos jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_de bigint; v_para bigint;
  v_id bigint;
begin
  perform blog.so_chaves(p_campos, array['de_texto', 'para_texto', 'para_caminho', 'ancora', 'trecho_antes', 'trecho_depois',
                                         'frase_nova', 'por_maquina', 'nota']);
  v_de := blog.inteiro(p_campos, 'de_texto');
  v_para := blog.inteiro(p_campos, 'para_texto');
  if v_de is null or blog.bool(p_campos, 'por_maquina') is null then
    raise exception 'blog: o link pede o texto de origem e se veio da máquina' using errcode = '22023';
  end if;
  if not exists (select 1 from blog.textos t where t.id = v_de)
     or (v_para is not null and not exists (select 1 from blog.textos t where t.id = v_para)) then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  if p_campos ? 'nota' and jsonb_typeof(p_campos -> 'nota') not in ('number', 'null') then
    raise exception 'blog: o campo nota tem de ser número' using errcode = '22023';
  end if;
  insert into blog.links (de_texto_id, para_texto_id, para_caminho, ancora, trecho_antes, trecho_depois, frase_nova,
                          por_maquina, nota, sugerido_por, sugerido_por_email)
    values (v_de, v_para, blog.txt(p_campos, 'para_caminho', 300), blog.txt(p_campos, 'ancora', 300),
            blog.txt_cru(p_campos, 'trecho_antes', 5000), blog.txt_cru(p_campos, 'trecho_depois', 6000),
            coalesce(blog.bool(p_campos, 'frase_nova'), false), blog.bool(p_campos, 'por_maquina'),
            (p_campos ->> 'nota')::numeric, v_uid, blog.email_da_conta(v_uid))
    returning id into v_id;
  perform blog.registrar('conta', 'link_sugerido', v_de, jsonb_build_object('link', v_id, 'para_texto', v_para));
  return v_id;
end $$;
comment on function blog.sugerir_link(jsonb) is
  'Registra uma sugestão de link: o texto onde o link fica (de_texto) e o destino, outro texto (para_texto) ou uma página do site (para_caminho). Com trecho_antes e trecho_depois, é a troca de uma frase num texto que já está no ar; os trechos entram como vieram, sem tirar espaço. por_maquina diz se a sugestão veio da máquina ou de uma pessoa. Nasce como sugerido.';

create function blog.decidir_link(p_link bigint, p_aceita boolean) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  l blog.links;
  v_para bigint; v_de bigint;
begin
  select x.para_texto_id, x.de_texto_id into v_para, v_de from blog.links x where x.id = p_link;
  if not found then
    raise exception 'blog: link inexistente' using errcode = 'P0002';
  end if;
  -- primeiro os textos (o de origem e o de destino, na ordem do id, como na conclusão do pedido), depois o link. A
  -- trava no texto de origem põe em fila dois aceites de troca na mesma frase.
  perform 1 from blog.textos x where x.id in (v_de, v_para) order by x.id for no key update;
  perform blog.travar_sem_pedido(v_para);
  select * into l from blog.links x where x.id = p_link for update;
  if p_aceita is null then
    raise exception 'blog: diga se aceita ou recusa' using errcode = '22023';
  end if;
  if l.aplicado_em is not null then
    raise exception 'blog: este link já foi ao site e a decisão não muda' using errcode = 'MB050';
  end if;
  -- a troca de frase só é aceita se o trecho de antes aparece uma vez só no texto de origem, como ele está no ar
  if p_aceita and l.trecho_antes is not null and coalesce((
       select blog.ocorrencias(v.corpo, l.trecho_antes)
         from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id
        where t.id = l.de_texto_id and t.situacao = 'no_ar'), 0) <> 1 then
    raise exception 'blog: o trecho não aparece uma vez só no texto de origem, como ele está no ar' using errcode = 'MB051';
  end if;
  -- duas trocas aceitas no mesmo trecho da mesma origem dariam um link dentro do outro. A segunda é recusada enquanto
  -- a primeira espera para ir ao site, e também depois: se o trecho de antes sobrou no texto, sobrou dentro do link.
  if p_aceita and l.trecho_antes is not null and exists (
       select 1 from blog.links k
        where k.de_texto_id = l.de_texto_id and k.id <> l.id and k.situacao = 'aceito'
          and k.trecho_antes = l.trecho_antes) then
    raise exception 'blog: outro link aceito já troca este mesmo trecho do texto de origem' using errcode = 'MB052';
  end if;
  update blog.links x set situacao = case when p_aceita then 'aceito' else 'recusado' end,
                          decidido_por = v_uid, decidido_por_email = blog.email_da_conta(v_uid), decidido_em = now()
   where x.id = p_link;
  perform blog.registrar('conta', case when p_aceita then 'link_aceito' else 'link_recusado' end, l.de_texto_id,
                         jsonb_build_object('link', p_link, 'para_texto', l.para_texto_id));
end $$;
comment on function blog.decidir_link(bigint, boolean) is
  'Aceita ou recusa uma sugestão de link, com quem decidiu e quando. A decisão pode mudar enquanto o link não foi ao site (depois, MB050). Aceitar uma troca de frase pede que o trecho de antes apareça uma vez só no texto de origem, como ele está no ar (senão MB051), e que nenhum outro link aceito, já no site ou não, troque o mesmo trecho da mesma origem (senão MB052: daria um link dentro do outro). Com pedido de publicação aberto no texto de destino, a decisão espera o pedido fechar (MB002).';

-- 8. A checagem e a lista de leitura ----------------------------------------------------------------------------------

create function blog.registrar_checagem(p_versao bigint, p_revisao integer, p_modo text, p_regras text, p_itens jsonb)
returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  t blog.textos;
  v blog.versoes;
  e jsonb;
  v_texto bigint;
  v_id bigint;
begin
  select x.texto_id into v_texto from blog.versoes x where x.id = p_versao;
  if not found then
    raise exception 'blog: versão inexistente' using errcode = 'P0002';
  end if;
  select * into t from blog.textos x where x.id = v_texto for no key update;
  select * into v from blog.versoes x where x.id = p_versao;
  if t.versao_atual_id <> p_versao then
    raise exception 'blog: esta não é mais a versão atual do texto' using errcode = 'MB001';
  end if;
  if p_revisao is distinct from v.revisao then
    raise exception 'blog: a versão foi salva de novo depois da checagem; cheque outra vez' using errcode = 'MB020';
  end if;
  if p_modo is null or p_modo not in ('texto', 'correcao') then
    raise exception 'blog: o modo é texto ou correcao' using errcode = '22023';
  end if;
  if p_modo = 'correcao' and t.versao_no_ar_id is null then
    raise exception 'blog: correção pequena é só para texto que já está no ar' using errcode = 'MB004';
  end if;
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) > 500 then
    raise exception 'blog: os itens da checagem vêm numa lista de até 500' using errcode = '22023';
  end if;
  for e in select x.e from jsonb_array_elements(p_itens) x(e) loop
    perform blog.so_chaves(e, array['tipo', 'nivel', 'codigo', 'onde', 'detalhe']);
  end loop;
  insert into blog.checagens (versao_id, modo, regras, conteudo_sha256, feita_por, feita_por_email)
    values (p_versao, p_modo, p_regras, v.conteudo_sha256, v_uid, blog.email_da_conta(v_uid))
    returning id into v_id;
  insert into blog.checagem_itens (checagem_id, ordem, tipo, nivel, codigo, onde, detalhe)
    select v_id, x.o, blog.txt(x.e, 'tipo', 20), blog.txt(x.e, 'nivel', 20), blog.txt(x.e, 'codigo', 60),
           blog.txt(x.e, 'onde', 300), blog.txt(x.e, 'detalhe', 1000)
      from jsonb_array_elements(p_itens) with ordinality x(e, o);
  -- a versão checada congela: o resultado vale para aquele conteúdo, e mexer no texto abre a versão seguinte
  if v.congelada_em is null then
    update blog.versoes x set congelada_em = now(), congelada_por = 'checagem' where x.id = p_versao;
  end if;
  perform blog.registrar('conta', 'checagem_registrada', t.id, jsonb_build_object(
    'versao', p_versao, 'checagem', v_id, 'modo', p_modo,
    'barra', (select count(*) from blog.checagem_itens i where i.checagem_id = v_id and i.nivel = 'barra'),
    'avisa', (select count(*) from blog.checagem_itens i where i.checagem_id = v_id and i.nivel = 'avisa'),
    'informa', (select count(*) from blog.checagem_itens i where i.checagem_id = v_id and i.nivel = 'informa'),
    'leitura', (select count(*) from blog.checagem_itens i where i.checagem_id = v_id and i.tipo = 'leitura')));
  return v_id;
end $$;
comment on function blog.registrar_checagem(bigint, integer, text, text, jsonb) is
  'Grava o resultado da checagem da versão atual de um texto, num modo (texto ou correcao), e congela a versão. p_revisao é a revisão que a checagem leu (se a versão foi salva depois, MB020). p_regras é a versão do módulo de checagem. Cada item: tipo (maquina ou leitura), nivel (barra, avisa ou informa, só em item de máquina), codigo, onde e detalhe. Correção em texto que nunca foi ao ar: MB004. Devolve o id.';

create function blog.assinar_leitura(p_checagem bigint, p_codigos text[], p_nome text) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  v_texto bigint;
  v_lista text[];
  v_marcados text[];
  v_id bigint;
begin
  select v.texto_id into v_texto
    from blog.checagens c join blog.versoes v on v.id = c.versao_id where c.id = p_checagem;
  if not found then
    raise exception 'blog: checagem inexistente' using errcode = 'P0002';
  end if;
  select coalesce(array_agg(distinct i.codigo order by i.codigo), '{}'::text[]) into v_lista
    from blog.checagem_itens i where i.checagem_id = p_checagem and i.tipo = 'leitura';
  select coalesce(array_agg(distinct x order by x), '{}'::text[]) into v_marcados from unnest(coalesce(p_codigos, '{}'::text[])) x;
  if v_marcados <> v_lista or array_position(p_codigos, null) is not null then
    raise exception 'blog: a assinatura pede todos os itens da lista de leitura marcados, e só eles' using errcode = 'MB060';
  end if;
  insert into blog.leituras (checagem_id, codigos, nome, assinada_por, assinada_por_email)
    values (p_checagem, v_marcados, btrim(coalesce(p_nome, ''), E' \t\r\n'), v_uid, blog.email_da_conta(v_uid))
  on conflict (checagem_id, assinada_por) do nothing
  returning id into v_id;
  if v_id is null then
    select l.id into v_id from blog.leituras l where l.checagem_id = p_checagem and l.assinada_por = v_uid;
    return v_id;
  end if;
  perform blog.registrar('conta', 'leitura_assinada', v_texto, jsonb_build_object('checagem', p_checagem, 'leitura', v_id));
  return v_id;
end $$;
comment on function blog.assinar_leitura(bigint, text[], text) is
  'Assina a lista de leitura de uma checagem: p_codigos tem de trazer todos os itens de leitura dela, e só eles (senão MB060); p_nome é o nome que a pessoa escreve. Grava a conta e a data. Assinar de novo não muda a primeira assinatura. Devolve o id.';

-- 9. O pedido de publicação: as regras valem aqui --------------------------------------------------------------------

create function blog.pedir_publicacao(p_texto bigint, p_versao bigint, p_modo text, p_o_que_mudou text default null)
returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_escrita();
  t blog.textos;
  v blog.versoes;
  c blog.checagens;
  f blog.fichas;
  v_tipo text;
  v_o_que text := nullif(btrim(coalesce(p_o_que_mudou, ''), E' \t\r\n'), '');
  v_falta text[];
  v_leitura bigint;
  v_pedido bigint;
begin
  if p_modo is null or p_modo not in ('texto', 'correcao') then
    raise exception 'blog: o modo é texto ou correcao' using errcode = '22023';
  end if;
  if length(v_o_que) > 2000 then
    raise exception 'blog: "o que mudou" passa de 2000 caracteres' using errcode = '22023';
  end if;
  select * into t from blog.textos x where x.id = p_texto for no key update;
  if not found then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  if p_versao is distinct from t.versao_atual_id then
    raise exception 'blog: a versão pedida não é a mais nova do texto' using errcode = 'MB001';
  end if;
  if exists (select 1 from blog.pedidos p where p.texto_id = p_texto and p.situacao in ('na_fila', 'publicando')) then
    raise exception 'blog: este texto já tem um pedido na fila ou publicando' using errcode = 'MB002';
  end if;
  if t.endereco is null then
    raise exception 'blog: o texto ainda não tem endereço' using errcode = 'MB003';
  end if;
  v_tipo := case when t.versao_no_ar_id is null then 'publicar' else 'atualizar' end;
  if p_modo = 'correcao' and v_tipo = 'publicar' then
    raise exception 'blog: correção pequena é só para texto que já está no ar' using errcode = 'MB004';
  end if;
  select * into v from blog.versoes x where x.id = p_versao;
  if coalesce(btrim(v.titulo, E' \t\r\n'), '') = '' or coalesce(btrim(v.corpo, E' \t\r\n'), '') = '' then
    raise exception 'blog: texto sem título ou sem corpo' using errcode = 'MB014';
  end if;
  -- o rascunho guarda campo pela metade; o que vai ao site tem de estar no formato
  v_falta := blog.post_fora_do_formato(v);
  if cardinality(v_falta) > 0 then
    raise exception 'blog: há campo do post fora do formato' using errcode = 'MB016', detail = array_to_string(v_falta, ', ');
  end if;
  -- o rascunho nasceu de uma versão no ar que já não é a que está no ar: alguém publicou, ou um link entrou, no meio
  if not blog.rascunho_em_dia(v, t.versao_no_ar_id) then
    raise exception 'blog: o texto no ar mudou depois que este rascunho começou; traga a mudança e salve uma versão nova'
      using errcode = 'MB013';
  end if;

  -- a checagem desta versão, neste modo: a mais nova, sem item que barra, com a lista de leitura assinada por quem pede
  select * into c from blog.checagens x where x.versao_id = p_versao and x.modo = p_modo order by x.id desc limit 1;
  if not found then
    raise exception 'blog: esta versão não tem checagem neste modo' using errcode = 'MB005';
  end if;
  if exists (select 1 from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'barra') then
    raise exception 'blog: a checagem tem item que barra' using errcode = 'MB006',
      detail = (select string_agg(distinct i.codigo, ', ' order by i.codigo)
                  from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'barra');
  end if;
  select l.id into v_leitura from blog.leituras l where l.checagem_id = c.id and l.assinada_por = v_uid;
  if not found then
    raise exception 'blog: falta a sua assinatura na lista de leitura desta checagem' using errcode = 'MB007';
  end if;

  -- texto novo e atualização de conteúdo pedem a ficha aberta e completa; correção pequena, não
  if p_modo = 'texto' then
    select * into f from blog.fichas x where x.texto_id = p_texto and x.fechada_em is null for update;
    if not found then
      raise exception 'blog: o texto não tem ficha aberta' using errcode = 'MB008';
    end if;
    v_falta := blog.ficha_falta(f);
    if cardinality(v_falta) > 0 then
      raise exception 'blog: a ficha está incompleta' using errcode = 'MB008', detail = array_to_string(v_falta, ', ');
    end if;
  end if;

  -- texto novo só vai ao ar com um link aceito vindo de outro texto que está no ar. Notícia da casa fica de fora.
  if v_tipo = 'publicar' and f.tipo_texto is distinct from 'noticia_da_casa'
     and not exists (select 1 from blog.links_de_entrada(p_texto)) then
    raise exception 'blog: texto novo só publica com ao menos um link aceito vindo de outro texto que está no ar'
      using errcode = 'MB009';
  end if;

  -- quem assina é a MOTIM; pessoa só com o OK dela registrado
  if v.autor is not null and not exists (
       select 1 from blog.autorizacoes_de_autoria a
        where a.texto_id = p_texto and a.autor = v.autor and a.revogada_em is null) then
    raise exception 'blog: o texto é assinado por pessoa e falta o OK dela registrado' using errcode = 'MB010';
  end if;

  -- atualização de conteúdo muda a data do texto: pede o que mudou. E nada se publica igual ao que já está no ar, a
  -- não ser para levar ao site um link de entrada aceito: aí a mudança é no texto de origem.
  if v_tipo = 'atualizar' then
    if p_modo = 'texto' and v_o_que is null then
      raise exception 'blog: atualização de conteúdo pede "o que mudou"' using errcode = 'MB011';
    end if;
    if not exists (select 1 from blog.links_de_entrada(p_texto) e)
       and v.conteudo_sha256 = (select a.conteudo_sha256 from blog.versoes a where a.id = t.versao_no_ar_id) then
      raise exception 'blog: o conteúdo é igual ao que está no ar; não há o que publicar' using errcode = 'MB012';
    end if;
  end if;

  if exists (select 1 from blog.imagens i
              where i.texto_id = p_texto and i.removida_em is null
                and (i.descricao is null or i.origem_tipo is null
                     or (i.origem is null and i.origem_tipo <> 'propria'))) then
    raise exception 'blog: há imagem do texto sem descrição ou sem origem' using errcode = 'MB015';
  end if;
  -- a imagem de capa que entra ou muda nesta versão pede a descrição no texto e o registro com a origem. A capa que
  -- já está no ar, igual, passa: texto antigo não fica preso por imagem de antes do módulo.
  if v.imagem is not null
     and v.imagem is distinct from (select a.imagem from blog.versoes a where a.id = t.versao_no_ar_id)
     and (v.imagem_descricao is null
          or not exists (select 1 from blog.imagens i
                          where i.texto_id = p_texto and i.caminho = v.imagem and i.removida_em is null)) then
    raise exception 'blog: a imagem de capa está sem descrição ou sem registro de origem' using errcode = 'MB015';
  end if;

  insert into blog.pedidos (texto_id, versao_id, tipo, modo, checagem_id, leitura_id, ficha_id, o_que_mudou,
                            pedido_por, pedido_por_email)
    values (p_texto, p_versao, v_tipo, p_modo, c.id, v_leitura, case when p_modo = 'texto' then f.id end, v_o_que,
            v_uid, blog.email_da_conta(v_uid))
    returning id into v_pedido;
  perform blog.registrar('conta', 'pedido_criado', p_texto, jsonb_build_object(
    'pedido', v_pedido, 'versao', p_versao, 'tipo', v_tipo, 'modo', p_modo, 'checagem', c.id));
  -- só números: é isto que segue para o GitHub
  return jsonb_build_object('pedido', v_pedido, 'texto', p_texto, 'tipo', v_tipo);
end $$;
comment on function blog.pedir_publicacao(bigint, bigint, text, text) is
  'Transforma a versão atual de um texto em pedido de publicação, na fila, como membro (senão 42501). É aqui que as regras de publicar valem: a versão é a mais nova (MB001), sem outro pedido aberto (MB002), com endereço (MB003), título e corpo (MB014), nascida da versão que está no ar (MB013); com checagem desta versão neste modo (MB005) sem item que barra (MB006) e com a lista de leitura assinada por quem pede (MB007); no modo texto, com ficha aberta e completa (MB008); texto novo, com um link aceito vindo de outro texto no ar, menos notícia da casa (MB009); texto assinado por pessoa, com o OK dela (MB010); com os campos do post no formato (MB016, com os campos no detalhe); atualização de conteúdo, com "o que mudou" (MB011) e conteúdo diferente do que está no ar, a não ser que haja link de entrada aceito a levar ao site (MB012); sem imagem do texto sem descrição ou origem, e com a imagem de capa nova ou trocada descrita no texto e registrada (MB015). Correção pequena só em texto que já está no ar (MB004). Devolve só números: o pedido, o texto e o tipo.';

create function blog.cancelar_pedido(p_pedido bigint, p_motivo text default null) returns void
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
  perform 1 from blog.textos x where x.id = v_texto for no key update;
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
  -- cancelado com a publicação em andamento: o workflow pode ter gravado no site, e a conclusão atrasada será
  -- recusada. O texto fica marcado para conferência, e o endereço dele não muda enquanto a marca estiver lá.
  if p.situacao = 'publicando' then
    update blog.textos x set conferir_com_o_site = true where x.id = v_texto;
  end if;
  perform blog.registrar('conta', 'pedido_cancelado', v_texto, jsonb_build_object('pedido', p_pedido, 'estava', p.situacao));
end $$;
comment on function blog.cancelar_pedido(bigint, text) is
  'Fecha como "falhou", com a etapa "cancelado" e quem cancelou, um pedido que está na fila, ou que está publicando há mais de 30 minutos (antes disso, MB070). Pedido já fechado: MB071. Serve para o texto não ficar preso num pedido que o workflow largou. Cancelar um pedido que estava publicando marca o texto para conferência com o site (o post pode ter sido gravado), e com a marca o endereço não muda (MB073); a marca sai quando uma publicação do texto termina.';

-- 10. As leituras da tela ---------------------------------------------------------------------------------------------

create function blog.versao_json(v blog.versoes, p_com_corpo boolean) returns jsonb
language sql stable set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object(
    'id', v.id, 'texto', v.texto_id, 'numero', v.numero, 'revisao', v.revisao, 'origem', v.origem, 'base_no_ar', v.base_no_ar_id,
    'titulo', v.titulo, 'titulo_seo', v.titulo_seo, 'descricao', v.descricao, 'resumo', v.resumo, 'imagem', v.imagem,
    'imagem_descricao', v.imagem_descricao, 'grupo', v.grupo, 'guia', v.guia, 'servico', v.servico, 'autor', v.autor,
    'faq', v.faq, 'teve_ia', v.teve_ia, 'relacao_comercial', v.relacao_comercial, 'conteudo_sha256', v.conteudo_sha256,
    'criada_por', v.criada_por_email, 'criada_em', v.criada_em, 'salva_em', v.salva_em, 'congelada_em', v.congelada_em,
    'congelada_por', v.congelada_por)
    || case when p_com_corpo then jsonb_build_object('corpo', v.corpo) else '{}'::jsonb end;
$$;

create function blog.ficha_json(f blog.fichas) returns jsonb
language sql stable set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object(
    'id', f.id, 'chave_planejamento', f.chave_planejamento, 'titulo_provisorio', f.titulo_provisorio,
    'perguntas', to_jsonb(f.perguntas), 'termo_principal', f.termo_principal, 'tipo_texto', f.tipo_texto,
    'natureza', f.natureza, 'leitor', f.leitor, 'momento', f.momento, 'pagina_principal', f.pagina_principal,
    'pagina_destino', f.pagina_destino, 'angulo', f.angulo, 'prova', f.prova, 'recorte', f.recorte,
    'por_que_agora', f.por_que_agora, 'buscas_alvo', to_jsonb(f.buscas_alvo), 'pergunta_monitor', f.pergunta_monitor,
    'assina', f.assina, 'data_prevista', f.data_prevista, 'alvo_endereco', f.alvo_endereco, 'parecidos', f.parecidos,
    'decisao', f.decisao, 'decisao_por', f.decisao_por_email, 'decisao_em', f.decisao_em, 'texto', f.texto_id,
    'texto_nasceu_daqui', f.texto_nasceu_daqui, 'criada_por', f.criada_por_email, 'criada_em', f.criada_em,
    'atualizada_por', f.atualizada_por_email, 'atualizada_em', f.atualizada_em, 'fechada_em', f.fechada_em,
    'fechada_por', f.fechada_por, 'descarte_motivo', f.descarte_motivo, 'reduzida', f.tipo_texto is not distinct from 'noticia_da_casa',
    'falta', to_jsonb(blog.ficha_falta(f)), 'completa', cardinality(blog.ficha_falta(f)) = 0);
$$;

create function blog.pedido_json(p blog.pedidos) returns jsonb
language sql stable set search_path = pg_catalog, pg_temp as $$
  select jsonb_build_object(
    'id', p.id, 'texto', p.texto_id, 'versao', p.versao_id, 'tipo', p.tipo, 'modo', p.modo, 'destino', p.destino,
    'checagem', p.checagem_id, 'leitura', p.leitura_id, 'ficha', p.ficha_id, 'o_que_mudou', p.o_que_mudou,
    'situacao', p.situacao, 'pedido_por', p.pedido_por_email, 'pedido_em', p.pedido_em, 'iniciado_em', p.iniciado_em,
    'execucao', p.execucao, 'publicado', p.publicado, 'hora', p.hora, 'atualizado', p.atualizado,
    'concluido_em', p.concluido_em, 'commit_sha', p.commit_sha, 'etapa_falha', p.etapa_falha,
    'motivo_falha', p.motivo_falha, 'cancelado_por', p.cancelado_por_email);
$$;

create function blog.listar_textos() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(x.j order by x.ordem desc, x.id desc)
      from (select t.id, coalesce(va.salva_em, t.criado_em) ordem, jsonb_build_object(
                     'id', t.id, 'endereco', t.endereco, 'origem', t.origem, 'situacao', t.situacao,
                     'publicado', t.publicado, 'hora', t.hora, 'atualizado', t.atualizado,
                     'titulo', va.titulo, 'titulo_seo', va.titulo_seo, 'descricao', va.descricao, 'autor', va.autor,
                     'versao', va.id, 'numero', va.numero, 'salva_em', va.salva_em, 'salva_por', va.criada_por_email,
                     'tem_mudanca_a_publicar', t.versao_atual_id is distinct from t.versao_no_ar_id,
                     'conferir_com_o_site', t.conferir_com_o_site,
                     'ficha', (select jsonb_build_object('id', f.id, 'tipo_texto', f.tipo_texto, 'natureza', f.natureza,
                                                         'termo_principal', f.termo_principal,
                                                         'perguntas', to_jsonb(f.perguntas), 'aberta', f.fechada_em is null)
                                 from blog.fichas f where f.texto_id = t.id
                                order by (f.fechada_em is null) desc, f.id desc limit 1),
                     'pedido', (select jsonb_build_object('id', p.id, 'situacao', p.situacao, 'tipo', p.tipo,
                                                          'pedido_em', p.pedido_em, 'motivo_falha', p.motivo_falha)
                                  from blog.pedidos p where p.texto_id = t.id order by p.id desc limit 1),
                     'editando', coalesce((select jsonb_agg(pr.email order by pr.email) from blog.presencas pr
                                            where pr.texto_id = t.id and pr.visto_em > now() - interval '2 minutes'),
                                          '[]'::jsonb)) j
              from blog.textos t left join blog.versoes va on va.id = t.versao_atual_id) x), '[]'::jsonb);
end $$;
comment on function blog.listar_textos() is
  'A lista do módulo: todo texto, do salvo há menos tempo para o mais antigo, com endereço, situação, datas, o título e a descrição da versão atual, a ficha, o último pedido e quem está editando. Sem o corpo. Serve também à busca de texto parecido. Só membro (42501).';

create function blog.ler_texto(p_texto bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_uid uuid := blog.exigir_membro();
  t blog.textos;
begin
  select * into t from blog.textos x where x.id = p_texto;
  if not found then
    raise exception 'blog: texto inexistente' using errcode = 'P0002';
  end if;
  return jsonb_build_object(
    'texto', jsonb_build_object(
      'id', t.id, 'endereco', t.endereco, 'origem', t.origem, 'situacao', t.situacao, 'publicado', t.publicado,
      'hora', t.hora, 'atualizado', t.atualizado, 'versao_atual', t.versao_atual_id, 'versao_no_ar', t.versao_no_ar_id,
      'conferir_com_o_site', t.conferir_com_o_site, 'criado_por', t.criado_por_email, 'criado_em', t.criado_em),
    'versao', (select blog.versao_json(v, true) from blog.versoes v where v.id = t.versao_atual_id),
    'no_ar', (select blog.versao_json(v, false) from blog.versoes v where v.id = t.versao_no_ar_id),
    -- o rascunho nasceu de uma versão no ar que já não é a de agora: a tela avisa antes de a pessoa pedir a publicação
    'base_desatualizada', (select not blog.rascunho_em_dia(v, t.versao_no_ar_id)
                             from blog.versoes v where v.id = t.versao_atual_id),
    'ficha', (select blog.ficha_json(f) from blog.fichas f where f.texto_id = t.id and f.fechada_em is null),
    'autorizacoes', coalesce((select jsonb_agg(jsonb_build_object(
                                'id', a.id, 'autor', a.autor, 'ok_de', a.ok_de, 'ok_em', a.ok_em,
                                'registrada_por', a.registrada_por_email, 'registrada_em', a.registrada_em) order by a.id)
                                from blog.autorizacoes_de_autoria a where a.texto_id = t.id and a.revogada_em is null), '[]'::jsonb),
    'imagens', coalesce((select jsonb_agg(jsonb_build_object(
                           'id', i.id, 'caminho', i.caminho, 'descricao', i.descricao, 'origem_tipo', i.origem_tipo,
                           'origem', i.origem, 'largura', i.largura, 'altura', i.altura, 'bytes', i.bytes,
                           'sha256', i.sha256, 'tipo_mime', i.tipo_mime, 'registrada_por', i.registrada_por_email,
                           'registrada_em', i.registrada_em) order by i.id)
                           from blog.imagens i where i.texto_id = t.id and i.removida_em is null), '[]'::jsonb),
    'pedido', (select blog.pedido_json(p) from blog.pedidos p where p.texto_id = t.id order by p.id desc limit 1),
    'editando', coalesce((select jsonb_agg(jsonb_build_object('email', pr.email, 'desde', pr.desde) order by pr.desde, pr.email)
                            from blog.presencas pr
                           where pr.texto_id = t.id and pr.usuario <> v_uid and pr.visto_em > now() - interval '2 minutes'),
                         '[]'::jsonb));
end $$;
comment on function blog.ler_texto(bigint) is
  'Tudo o que o editor precisa de um texto: os dados dele, a versão atual com o corpo, a versão no ar (sem o corpo), se o rascunho ficou para trás do que está no ar, a ficha aberta com o que falta, os OKs de autoria, as imagens, o último pedido e quem mais está editando. Só membro (42501).';

create function blog.listar_versoes(p_texto bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(blog.versao_json(v, false)
                     || jsonb_build_object('atual', v.id = t.versao_atual_id, 'no_ar', v.id is not distinct from t.versao_no_ar_id)
                     order by v.numero desc)
      from blog.versoes v join blog.textos t on t.id = v.texto_id where v.texto_id = p_texto), '[]'::jsonb);
end $$;
comment on function blog.listar_versoes(bigint) is 'O histórico de versões de um texto, da mais nova para a mais antiga, sem o corpo, dizendo qual é a atual e qual está no ar. Só membro (42501).';

create function blog.ler_versao(p_versao bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare v_j jsonb;
begin
  perform blog.exigir_membro();
  select blog.versao_json(v, true) into v_j from blog.versoes v where v.id = p_versao;
  if v_j is null then
    raise exception 'blog: versão inexistente' using errcode = 'P0002';
  end if;
  return v_j;
end $$;
comment on function blog.ler_versao(bigint) is 'Uma versão inteira, com o corpo. Só membro (42501).';

create function blog.listar_fichas(p_so_abertas boolean default true) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(blog.ficha_json(f) order by f.data_prevista nulls last, f.id)
      from blog.fichas f where not coalesce(p_so_abertas, true) or f.fechada_em is null), '[]'::jsonb);
end $$;
comment on function blog.listar_fichas(boolean) is 'As fichas, por data prevista: só as abertas, ou todas. Cada uma com o que falta e se está completa. Só membro (42501).';

create function blog.ler_ficha(p_ficha bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare v_j jsonb;
begin
  perform blog.exigir_membro();
  select blog.ficha_json(f) into v_j from blog.fichas f where f.id = p_ficha;
  if v_j is null then
    raise exception 'blog: ficha inexistente' using errcode = 'P0002';
  end if;
  return v_j;
end $$;
comment on function blog.ler_ficha(bigint) is 'Uma ficha, com o que falta e se está completa. Só membro (42501).';

create function blog.listar_links(p_texto bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', l.id, 'sentido', case when l.de_texto_id = p_texto then 'sai' else 'entra' end,
             'de_texto', l.de_texto_id, 'de_endereco', d.endereco, 'para_texto', l.para_texto_id,
             'para_endereco', pa.endereco, 'para_caminho', l.para_caminho, 'ancora', l.ancora,
             'trecho_antes', l.trecho_antes, 'trecho_depois', l.trecho_depois, 'frase_nova', l.frase_nova,
             'por_maquina', l.por_maquina, 'nota', l.nota, 'situacao', l.situacao,
             'sugerido_por', l.sugerido_por_email, 'sugerido_em', l.sugerido_em,
             'decidido_por', l.decidido_por_email, 'decidido_em', l.decidido_em,
             'aplicado_em', l.aplicado_em, 'aplicado_no_pedido', l.aplicado_no_pedido_id,
             -- o link que a próxima publicação deste texto leva ao site
             'vai_na_publicacao', exists (select 1 from blog.links_de_entrada(p_texto) e where e.id = l.id))
             order by l.id)
      from blog.links l
      join blog.textos d on d.id = l.de_texto_id
      left join blog.textos pa on pa.id = l.para_texto_id
     where l.de_texto_id = p_texto or l.para_texto_id = p_texto), '[]'::jsonb);
end $$;
comment on function blog.listar_links(bigint) is
  'Os links de um texto, nos dois sentidos: "sai" (ele é a origem) e "entra" (ele é o destino), com a situação, quem sugeriu, quem aceitou ou recusou e quando, e se o link vai ao site na próxima publicação do texto. Só membro (42501).';

create function blog.listar_numeros(p_texto bigint default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', n.id, 'valor', n.valor, 'o_que_mede', n.o_que_mede, 'exemplo_de_conta', n.exemplo_de_conta,
             'fonte_tipo', n.fonte_tipo, 'fonte_nome', n.fonte_nome, 'fonte_url', n.fonte_url, 'periodo', n.periodo,
             'autorizado_por', n.autorizado_por, 'autorizado_em', n.autorizado_em,
             'registrado_por', n.registrado_por_email, 'registrado_em', n.registrado_em, 'atualizado_em', n.atualizado_em,
             'falta', to_jsonb(blog.numero_falta(n)),
             'usos', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'texto', u.texto_id, 'endereco', t.endereco,
                                                                    'onde', u.onde) order by u.id)
                                 from blog.numero_usos u join blog.textos t on t.id = u.texto_id
                                where u.numero_id = n.id), '[]'::jsonb))
             order by n.id)
      from blog.numeros n
     where p_texto is null or exists (select 1 from blog.numero_usos u where u.numero_id = n.id and u.texto_id = p_texto)),
    '[]'::jsonb);
end $$;
comment on function blog.listar_numeros(bigint) is
  'Os números e as fontes: todos, ou só os usados num texto. Cada um com o que falta para ter fonte (nada, se for exemplo de conta) e com todos os textos em que é usado. Só membro (42501).';

create function blog.ler_checagem(p_versao bigint, p_modo text default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return (
    select jsonb_build_object(
             'id', c.id, 'versao', c.versao_id, 'modo', c.modo, 'regras', c.regras, 'conteudo_sha256', c.conteudo_sha256,
             'feita_por', c.feita_por_email, 'feita_em', c.feita_em,
             'barra', (select count(*) from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'barra'),
             'avisa', (select count(*) from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'avisa'),
             'informa', (select count(*) from blog.checagem_itens i where i.checagem_id = c.id and i.nivel = 'informa'),
             'itens', coalesce((select jsonb_agg(jsonb_build_object('tipo', i.tipo, 'nivel', i.nivel, 'codigo', i.codigo,
                                                                     'onde', i.onde, 'detalhe', i.detalhe) order by i.ordem)
                                  from blog.checagem_itens i where i.checagem_id = c.id), '[]'::jsonb),
             'leituras', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nome', l.nome, 'conta', l.assinada_por_email,
                                                                        'assinada_em', l.assinada_em,
                                                                        'codigos', to_jsonb(l.codigos)) order by l.id)
                                     from blog.leituras l where l.checagem_id = c.id), '[]'::jsonb))
      from blog.checagens c
     where c.versao_id = p_versao and (p_modo is null or c.modo = p_modo)
     order by c.id desc limit 1);
end $$;
comment on function blog.ler_checagem(bigint, text) is
  'A checagem mais nova de uma versão (de um modo, se pedido): os itens nos três níveis, a lista de leitura e quem a assinou, com nome e data. Nulo se a versão nunca foi checada. Só membro (42501).';

create function blog.listar_pedidos(p_texto bigint default null, p_limite integer default 50) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(x.j order by x.id desc)
      from (select p.id, blog.pedido_json(p) || jsonb_build_object('endereco', t.endereco) j
              from blog.pedidos p join blog.textos t on t.id = p.texto_id
             where p_texto is null or p.texto_id = p_texto
             order by p.id desc limit least(greatest(coalesce(p_limite, 50), 1), 500)) x), '[]'::jsonb);
end $$;
comment on function blog.listar_pedidos(bigint, integer) is
  'Os pedidos de publicação, do mais novo para o mais antigo, de um texto ou de todos: o andamento (na fila, publicando, no ar, falhou), a etapa e o motivo da falha. Só membro (42501).';

create function blog.listar_registro(p_texto bigint default null, p_limite integer default 200) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return coalesce((
    select jsonb_agg(x.j order by x.id desc)
      from (select r.id, jsonb_build_object('id', r.id, 'quando', r.quando, 'por', r.por, 'conta', r.email, 'acao', r.acao,
                                            'texto', r.texto_id, 'detalhe', r.detalhe) j
              from blog.registro r
             where p_texto is null or r.texto_id = p_texto
             order by r.id desc limit least(greatest(coalesce(p_limite, 200), 1), 1000)) x), '[]'::jsonb);
end $$;
comment on function blog.listar_registro(bigint, integer) is
  'O registro de mudanças, do mais novo para o mais antigo, de um texto ou de tudo: quando, quem (a conta, o robô ou uma carga), a ação e os números do que mudou. Só membro (42501).';

-- 11. A carga das peças do planejamento: só o dono, por SQL ----------------------------------------------------------

create function blog.carregar_fichas_planejadas(p_fichas jsonb) returns jsonb
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare
  e jsonb;
  v_novas integer := 0;
  v_ja integer := 0;
begin
  if p_fichas is null or jsonb_typeof(p_fichas) <> 'array' then
    raise exception 'blog: as fichas vêm numa lista' using errcode = '22023';
  end if;
  for e in select x.e from jsonb_array_elements(p_fichas) x(e) loop
    perform blog.so_chaves(e, array['chave', 'titulo_provisorio', 'perguntas', 'termo_principal', 'tipo_texto', 'natureza',
      'leitor', 'momento', 'pagina_principal', 'pagina_destino', 'angulo', 'prova', 'recorte', 'por_que_agora',
      'buscas_alvo', 'pergunta_monitor', 'assina', 'data_prevista', 'alvo_endereco']);
    if blog.txt(e, 'chave', 40) is null then
      raise exception 'blog: toda peça do planejamento tem de ter chave' using errcode = '22023';
    end if;
    insert into blog.fichas (chave_planejamento, titulo_provisorio, perguntas, termo_principal, tipo_texto, natureza, leitor,
                             momento, pagina_principal, pagina_destino, angulo, prova, recorte, por_que_agora, buscas_alvo,
                             pergunta_monitor, assina, data_prevista, alvo_endereco)
      values (blog.txt(e, 'chave', 40), blog.txt(e, 'titulo_provisorio', 300), blog.lista(e, 'perguntas', 5, 300),
              blog.txt(e, 'termo_principal', 200), blog.txt(e, 'tipo_texto', 40), blog.txt(e, 'natureza', 20),
              blog.txt(e, 'leitor', 500), blog.txt(e, 'momento', 500), blog.txt(e, 'pagina_principal', 300),
              blog.txt(e, 'pagina_destino', 300), blog.txt(e, 'angulo', 1000), blog.txt(e, 'prova', 2000),
              blog.txt(e, 'recorte', 20), blog.txt(e, 'por_que_agora', 1000), blog.lista(e, 'buscas_alvo', 20, 150),
              blog.txt(e, 'pergunta_monitor', 500), blog.txt(e, 'assina', 80), blog.data(e, 'data_prevista'),
              blog.txt(e, 'alvo_endereco', 120))
    on conflict (chave_planejamento) do nothing;
    if found then v_novas := v_novas + 1; else v_ja := v_ja + 1; end if;
  end loop;
  perform blog.registrar('carga', 'fichas_carregadas', null, jsonb_build_object('novas', v_novas, 'ja_existiam', v_ja));
  return jsonb_build_object('novas', v_novas, 'ja_existiam', v_ja);
end $$;
comment on function blog.carregar_fichas_planejadas(jsonb) is
  'Carrega as peças do planejamento como fichas abertas, incompletas ou não, cada uma com a sua chave. Rodar de novo não duplica nem muda ficha que já entrou. Sem execute para ninguém: só o dono a chama, por SQL, com o arquivo da carga guardado fora deste repositório. Devolve quantas entraram e quantas já existiam.';

-- 12. O robô da publicação: esquema fora da API, papel próprio --------------------------------------------------------

create schema blog_publicacao;
revoke all on schema blog_publicacao from public, anon, authenticated, service_role;
comment on schema blog_publicacao is
  'As funções do robô da publicação do blog (MOT-584). Não expor na API. Só o papel blog_publicador tem usage, e só executa pegar_pedido, concluir_pedido e falhar_pedido. Função nova aqui leva revoke de public.';

create role blog_publicador nologin noinherit;
comment on role blog_publicador is
  'O robô da publicação do blog: só pega, conclui e marca a falha de um pedido, pelas três funções de blog_publicacao. Nasce sem login e sem senha; a senha entra fora do repositório, com o OK do Felipe.';
grant usage on schema blog_publicacao to blog_publicador;

create function blog_publicacao.pegar_pedido(p_texto bigint, p_execucao text) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  t blog.textos;
  p blog.pedidos;
  v blog.versoes;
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
    -- texto novo não vai ao ar. Nos dois casos o pedido fecha aqui, e a pessoa acerta e pede de novo.
    select * into v from blog.versoes x where x.id = p.versao_id;
    v_etapa := case
      when not blog.rascunho_em_dia(v, t.versao_no_ar_id) then 'base_desatualizada'
      when p.tipo = 'publicar'
           and (select f.tipo_texto from blog.fichas f where f.id = p.ficha_id) is distinct from 'noticia_da_casa'
           and not exists (select 1 from blog.links_de_entrada(t.id)) then 'sem_link'
    end;
    if v_etapa is not null then
      update blog.pedidos x set
        situacao = 'falhou', concluido_em = clock_timestamp(), etapa_falha = v_etapa,
        motivo_falha = case v_etapa
          when 'base_desatualizada' then 'O texto no ar mudou depois deste pedido. Abra o texto, traga a mudança e peça de novo.'
          else 'O link de entrada deixou de valer: o texto de origem mudou no ar depois do pedido. Aceite um link de novo e peça outra vez.'
        end
      where x.id = p.id;
      perform blog.registrar('robo', 'pedido_falhou', t.id, jsonb_build_object('pedido', p.id, 'etapa', v_etapa));
      return jsonb_build_object('pedido', p.id, 'texto', t.id, 'situacao', 'falhou', 'etapa', v_etapa);
    end if;
    -- as datas do arquivo, no dia e na hora de São Paulo: a primeira publicação estreia publicado e hora; a atualização
    -- de conteúdo muda só "atualizado"; a correção pequena não muda data nenhuma
    update blog.pedidos x set
      situacao = 'publicando', iniciado_em = clock_timestamp(), execucao = p_execucao,
      publicado = coalesce(t.publicado, v_agora::date),
      hora = case when t.publicado is null then to_char(v_agora, 'HH24:MI') else t.hora end,
      atualizado = case when t.publicado is null or p.modo = 'texto' then v_agora::date else t.atualizado end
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
                                          'tipo_mime', i.tipo_mime, 'largura', i.largura, 'altura', i.altura) order by i.id)
        from blog.imagens i where i.texto_id = t.id and i.removida_em is null), '[]'::jsonb));
end $$;
comment on function blog_publicacao.pegar_pedido(bigint, text) is
  'O começo da publicação: recebe só o número do texto e o identificador da execução, passa o pedido da fila para "publicando", decide as datas do arquivo (dia e hora de São Paulo) e devolve o que o workflow grava no site: o post, os links de entrada a aplicar em outros textos e as imagens. Se o texto no ar mudou depois do pedido (etapa base_desatualizada), ou se o texto novo ficou sem link de entrada porque o texto de origem mudou no ar (etapa sem_link), o pedido fecha como "falhou" e a resposta traz só situacao = falhou e a etapa: o workflow para sem gravar nada. Execução fora do formato: 22023. A mesma execução pode chamar de novo, e o prazo de 30 minutos para cancelar recomeça; outra execução recebe MB072. Só o papel blog_publicador executa.';

create function blog_publicacao.concluir_pedido(p_pedido bigint, p_commit text, p_arquivo_sha text,
                                                p_links jsonb default '[]'::jsonb) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  p blog.pedidos;
  t blog.textos;
  s blog.textos;
  sv blog.versoes;
  pv blog.versoes;
  l blog.links;
  v_fora boolean;
  e jsonb;
  v_texto bigint;
  v_nova bigint;
  v_aplicados integer := 0;
  v_ignorados jsonb := '[]'::jsonb;
  v_conferir jsonb := '[]'::jsonb;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  if p_links is null or jsonb_typeof(p_links) <> 'array' or exists (
       select 1 from jsonb_array_elements(p_links) x(e)
        where jsonb_typeof(x.e) <> 'object' or coalesce(jsonb_typeof(x.e -> 'id') <> 'number', true)
           or (x.e ->> 'id') !~ '^[0-9]{1,15}$'
           or (x.e ? 'arquivo_sha' and jsonb_typeof(x.e -> 'arquivo_sha') <> 'null'
               and coalesce((x.e ->> 'arquivo_sha') !~ '^[0-9a-f]{40}([0-9a-f]{24})?$', true))) then
    raise exception 'blog: os links aplicados vêm numa lista de objetos com id e, se houver, arquivo_sha' using errcode = '22023';
  end if;
  if p_commit is null or p_commit !~ '^[0-9a-f]{40}([0-9a-f]{24})?$'
     or p_arquivo_sha is null or p_arquivo_sha !~ '^[0-9a-f]{40}([0-9a-f]{24})?$' then
    raise exception 'blog: a conclusão pede o commit e o sha do arquivo gravado' using errcode = '22023';
  end if;
  select x.texto_id into v_texto from blog.pedidos x where x.id = p_pedido;
  if not found then
    raise exception 'blog: pedido inexistente' using errcode = 'P0002';
  end if;
  -- trava o texto do pedido e os textos de origem dos links, sempre na ordem do id, para duas conclusões não se travarem
  perform 1 from blog.textos x
    where x.id = v_texto
       or x.id in (select k.de_texto_id from blog.links k
                    where k.para_texto_id = v_texto
                      and k.id in (select (y.e ->> 'id')::bigint from jsonb_array_elements(p_links) y(e)))
    order by x.id for no key update;
  select * into p from blog.pedidos x where x.id = p_pedido for update;
  if p.situacao = 'no_ar' and p.commit_sha = p_commit then
    return jsonb_build_object('pedido', p.id, 'situacao', 'no_ar', 'repetida', true);
  end if;
  if p.situacao <> 'publicando' then
    raise exception 'blog: o pedido % não está publicando (%)', p.id, p.situacao using errcode = 'MB072';
  end if;
  select * into t from blog.textos x where x.id = v_texto;
  -- o site já recebeu o arquivo. Se o que estava no ar mudou no meio (não devia: o começo confere), o banco não desfaz
  -- nada e marca o texto para conferência com o site.
  select * into pv from blog.versoes x where x.id = p.versao_id;
  v_fora := not blog.rascunho_em_dia(pv, t.versao_no_ar_id);
  if v_fora then
    v_conferir := v_conferir || to_jsonb(v_texto);
  end if;
  update blog.pedidos x set situacao = 'no_ar', concluido_em = clock_timestamp(), commit_sha = p_commit,
                            arquivo_sha = p_arquivo_sha
   where x.id = p.id;
  update blog.textos x set
    versao_no_ar_id = p.versao_id, situacao = 'no_ar',
    publicado = coalesce(t.publicado, p.publicado),
    hora = case when t.publicado is null then p.hora else t.hora end,
    atualizado = p.atualizado, arquivo_sha = p_arquivo_sha, conferir_com_o_site = v_fora
  where x.id = v_texto;
  update blog.fichas f set fechada_em = now(), fechada_por = 'publicacao'
   where f.id = p.ficha_id and f.texto_id = v_texto and f.fechada_em is null;

  -- os links que o workflow aplicou em outros textos: o banco repete a troca de frase no texto de origem
  for e in select x.e from jsonb_array_elements(p_links) x(e) order by (x.e ->> 'id')::bigint loop
    select * into l from blog.links x
     where x.id = (e ->> 'id')::bigint and x.para_texto_id = v_texto and x.situacao = 'aceito'
       and x.trecho_antes is not null and x.aplicado_em is null
     for update;
    if not found then
      v_ignorados := v_ignorados || (e -> 'id');
      continue;
    end if;
    select * into s from blog.textos x where x.id = l.de_texto_id;
    select * into sv from blog.versoes x where x.id = s.versao_no_ar_id;
    v_nova := null;
    -- a troca que passaria do tamanho do corpo não é repetida aqui: cai na conferência, como a que não acha o trecho
    if found and blog.ocorrencias(sv.corpo, l.trecho_antes) = 1
       and length(replace(sv.corpo, l.trecho_antes, l.trecho_depois)) <= 600000 then
      insert into blog.versoes (texto_id, numero, origem, base_no_ar_id, titulo, titulo_seo, descricao, resumo, corpo, imagem,
                                imagem_descricao, grupo, guia, servico, autor, faq, teve_ia, relacao_comercial,
                                conteudo_sha256, congelada_em, congelada_por)
        values (s.id, (select max(x.numero) + 1 from blog.versoes x where x.texto_id = s.id), 'link', sv.id, sv.titulo,
                sv.titulo_seo, sv.descricao, sv.resumo, replace(sv.corpo, l.trecho_antes, l.trecho_depois), sv.imagem,
                sv.imagem_descricao, sv.grupo, sv.guia, sv.servico, sv.autor, sv.faq, sv.teve_ia, sv.relacao_comercial,
                repeat('0', 64), now(), 'link')
        returning id into v_nova;
      -- quem não tinha rascunho aberto passa a ter a versão nova como atual; rascunho aberto fica, e a tela avisa (MB013)
      update blog.textos x set
        versao_no_ar_id = v_nova,
        versao_atual_id = case when x.versao_atual_id = sv.id then v_nova else x.versao_atual_id end,
        arquivo_sha = coalesce(e ->> 'arquivo_sha', x.arquivo_sha)
      where x.id = s.id;
    else
      -- o site já recebeu a troca; se o banco não consegue repeti-la, não desfaz nada: marca o texto para conferência.
      -- O sha do arquivo fica o antigo, de propósito: o banco não tem o que o site tem, e a publicação seguinte do
      -- texto de origem tem de notar a diferença, e não gravar por cima da troca.
      update blog.textos x set conferir_com_o_site = true where x.id = s.id;
      v_conferir := v_conferir || to_jsonb(s.id);
    end if;
    update blog.links x set aplicado_em = clock_timestamp(), aplicado_no_pedido_id = p.id where x.id = l.id;
    v_aplicados := v_aplicados + 1;
    perform blog.registrar('robo', 'link_aplicado', s.id, jsonb_build_object(
      'link', l.id, 'pedido', p.id, 'versao', v_nova, 'repetido_no_banco', v_nova is not null));
  end loop;

  perform blog.registrar('robo', 'pedido_no_ar', v_texto, jsonb_build_object(
    'pedido', p.id, 'versao', p.versao_id, 'commit', p_commit, 'links_aplicados', v_aplicados));
  return jsonb_build_object('pedido', p.id, 'situacao', 'no_ar', 'repetida', false, 'links_aplicados', v_aplicados,
                            'links_ignorados', v_ignorados, 'textos_a_conferir', v_conferir);
end $$;
comment on function blog_publicacao.concluir_pedido(bigint, text, text, jsonb) is
  'O fim da publicação que deu certo: o pedido passa de "publicando" para "no ar", com o commit e o sha do arquivo gravados no site; o texto passa a ter a versão do pedido no ar, com as datas decididas no começo; a ficha do pedido fecha. p_links: os links de entrada que o workflow aplicou, cada um com o id e o sha novo do arquivo do texto de origem; o banco repete a troca de frase numa versão nova do texto de origem, ou marca o texto para conferência se não conseguir (o trecho não aparece mais uma vez só, ou a troca passaria do tamanho do corpo); nesse caso o sha conhecido do arquivo de origem fica o antigo, para a publicação seguinte dele notar a diferença. Repetir a chamada com o mesmo commit não muda nada. Só o papel blog_publicador executa.';

create function blog_publicacao.falhar_pedido(p_pedido bigint, p_etapa text, p_motivo text) returns void
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  p blog.pedidos;
  v_texto bigint;
  v_motivo text := nullif(left(btrim(coalesce(p_motivo, ''), E' \t\r\n'), 500), '');
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'blog: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  if p_etapa is null or p_etapa !~ '^[a-z_]{1,40}$' or v_motivo is null then
    raise exception 'blog: a falha pede a etapa e o motivo' using errcode = '22023';
  end if;
  select x.texto_id into v_texto from blog.pedidos x where x.id = p_pedido;
  if not found then
    raise exception 'blog: pedido inexistente' using errcode = 'P0002';
  end if;
  perform 1 from blog.textos x where x.id = v_texto for no key update;
  select * into p from blog.pedidos x where x.id = p_pedido for update;
  if p.situacao = 'falhou' then
    return;
  end if;
  if p.situacao = 'no_ar' then
    raise exception 'blog: o pedido % já está no ar', p.id using errcode = 'MB072';
  end if;
  update blog.pedidos x set situacao = 'falhou', concluido_em = clock_timestamp(), etapa_falha = p_etapa,
                            motivo_falha = v_motivo
   where x.id = p.id;
  perform blog.registrar('robo', 'pedido_falhou', v_texto, jsonb_build_object('pedido', p.id, 'etapa', p_etapa));
end $$;
comment on function blog_publicacao.falhar_pedido(bigint, text, text) is
  'O fim da publicação que deu errado: o pedido, na fila ou publicando, passa a "falhou", com a etapa e o motivo em português (até 500 caracteres, sem texto de post nem nome de pessoa). O texto fica como estava. Repetir não muda nada; pedido já no ar, MB072. Só o papel blog_publicador executa.';

-- 13. Quem executa o quê ----------------------------------------------------------------------------------------------

-- Função nova nasce com execute para public: primeiro o revoke de tudo, nos dois esquemas, depois só o que cada um precisa.
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p
            where p.pronamespace in ('blog'::regnamespace, 'blog_publicacao'::regnamespace) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;

-- A tela, com a conta logada. Cada função confere saas.e_membro() antes de qualquer coisa.
grant execute on function
  blog.salvar_ficha(bigint, jsonb),
  blog.registrar_decisao_parecido(bigint, text, bigint, jsonb),
  blog.descartar_ficha(bigint, text),
  blog.criar_texto(bigint),
  blog.definir_endereco(bigint, text),
  blog.salvar_rascunho(bigint, bigint, integer, jsonb, boolean, bigint),
  blog.registrar_ok_de_autoria(bigint, text, text, date),
  blog.revogar_ok_de_autoria(bigint),
  blog.marcar_presenca(bigint),
  blog.sair_do_texto(bigint),
  blog.registrar_imagem(bigint, jsonb),
  blog.corrigir_imagem(bigint, jsonb),
  blog.remover_imagem(bigint),
  blog.salvar_numero(bigint, jsonb),
  blog.usar_numero(bigint, bigint, text),
  blog.deixar_de_usar_numero(bigint),
  blog.sugerir_link(jsonb),
  blog.decidir_link(bigint, boolean),
  blog.registrar_checagem(bigint, integer, text, text, jsonb),
  blog.assinar_leitura(bigint, text[], text),
  blog.pedir_publicacao(bigint, bigint, text, text),
  blog.cancelar_pedido(bigint, text),
  blog.listar_textos(),
  blog.ler_texto(bigint),
  blog.listar_versoes(bigint),
  blog.ler_versao(bigint),
  blog.listar_fichas(boolean),
  blog.ler_ficha(bigint),
  blog.listar_links(bigint),
  blog.listar_numeros(bigint),
  blog.ler_checagem(bigint, text),
  blog.listar_pedidos(bigint, integer),
  blog.listar_registro(bigint, integer)
to authenticated;

-- O robô da publicação.
grant execute on function
  blog_publicacao.pegar_pedido(bigint, text),
  blog_publicacao.concluir_pedido(bigint, text, text, jsonb),
  blog_publicacao.falhar_pedido(bigint, text, text)
to blog_publicador;

-- As peças internas, os gatilhos, blog.carregar_fichas_planejadas e blog.importar_do_site ficam sem execute para ninguém. A service_role não
-- executa nada aqui: a chave secreta não tem conta, e saas.e_membro() daria falso.
