-- Módulo Blog do SaaS da MOTIM, parte 2: o arquivo da imagem, o índice do site e a busca nos textos no ar (MOT-584).
-- Nome no Supabase: saas_blog_2_imagens_e_indice. Vem depois da saas_blog_1 (usa o esquema blog, o esquema
-- blog_publicacao, o papel blog_publicador e as peças internas dela). Só o banco: nenhuma tela, nenhuma edge function e
-- nenhuma credencial.
--
-- O que cria:
--   1. O bucket privado blog-imagens no Storage: jpeg, png, webp, avif e gif, até 5 MB, sem SVG. O tipo e o tamanho
--      quem cobra é a API do Storage, pelo cadastro do bucket; o banco não vê o arquivo.
--   2. As regras em storage.objects para esse bucket. A conta do time (saas.e_membro()) lê e inclui; ninguém troca nem
--      apaga. O nome do objeto é fixo, <número do texto>/<sha256>.<jpg|png|webp|avif|gif>, com o texto existente. São
--      duas camadas: as regras que abrem (ler e incluir, para authenticated) e as regras restritivas, que valem junto
--      com qualquer outra regra do storage.objects, de hoje ou de depois. Sem as restritivas, uma regra larga de outro
--      módulo ("toda conta logada lê tudo", por exemplo) abriria este bucket. Para os outros buckets, as restritivas
--      não mudam nada: todas começam por "o objeto não é do blog-imagens".
--   3. Só o envio direto inclui. Na API do Storage, o link de envio assinado, a cópia, o envio em partes e o protocolo
--      S3 também passam pela regra de incluir, e por eles a regra não basta: quem tem um link de envio assinado grava
--      com a chave secreta, e com upsert se pediu, até o link expirar (o que troca o arquivo); a cópia traz o tipo do
--      arquivo de origem (um SVG com nome de .jpg) e não passa pela lista de tipos do bucket. A API informa ao banco,
--      na configuração storage.operation, por qual caminho o pedido veio, e blog.pode_incluir_imagem só aceita o do
--      envio direto, storage.object.upload (lido no código público da API, em operations.ts). Isto depende do nome que
--      a API dá à operação. Se ela mudar esse nome, ou deixar de informar, o envio para de funcionar, e o bucket não
--      abre: o conserto é trocar o nome na função. Mover um objeto para dentro do bucket não passa pela regra de
--      incluir: é uma troca, e quem recusa é a restritiva de trocar.
--   4. Duas regras restritivas em storage.buckets, para o cadastro deste bucket: conta nenhuma, logada ou não, muda nem
--      apaga o cadastro, nem com uma regra larga de outro módulo em storage.buckets. A API serve bucket público sem
--      consultar regra nenhuma: se o cadastro pudesse virar público, as regras do item 2 deixariam de valer. Para os
--      outros buckets, não mudam nada.
--   5. blog.pode_ler_imagem() e blog.pode_incluir_imagem(text), que as regras do item 2 chamam. Têm execute para
--      authenticated porque a regra roda como quem consulta. Tirar o execute delas quebra a leitura do Storage inteiro
--      para a conta logada, e não só a deste bucket.
--   6. A tabela blog.indice_do_site, de uma linha só, com o índice do site (endereços, títulos, links entre textos,
--      redirecionamentos, autores e arquivos) que a checagem usa. Linha única, e não histórico: o índice é dado
--      derivado, que se refaz a partir do repositório do site no commit guardado junto, e cada cópia pode ter até
--      3 MB. O rastro de cada gravação (quando, de qual commit, quantas rotas e posts, o tamanho) fica no blog.registro.
--   7. blog.ler_indice_do_site(), para a tela, e blog_publicacao.gravar_indice_do_site(jsonb, text), para o robô.
--   8. blog.buscar_no_ar(text, integer): os textos no ar cujo corpo contém um termo, para sugerir links de entrada.
--
-- blog.imagens segue como está: o caminho é o endereço futuro do arquivo no site, e o objeto no Storage se deduz do
-- texto, do sha256 e do tipo (image/jpeg vira .jpg; os outros, o nome do tipo).
--
-- O que o banco não garante, e quem usa precisa saber:
--   - que o sha256 do nome é o do arquivo. Quem levar a imagem ao site confere os bytes contra blog.imagens.sha256;
--   - que o arquivo é do tipo que o nome diz. A API do Storage confere o tipo declarado no envio, e não os bytes;
--   - a chave secreta (service_role) passa por cima de toda regra do Storage, como em todo o projeto;
--   - link assinado de leitura que já foi gerado segue abrindo a imagem até expirar, mesmo depois que a pessoa sai do
--     time: quem confere o link é a API, sem consultar o banco de novo;
--   - se o envio passa e o registro da imagem em blog.imagens falha, o arquivo fica no bucket sem registro, e o time
--     não consegue apagá-lo (só a chave secreta apaga). Enviar de novo o mesmo arquivo no mesmo texto dá "já existe",
--     e a tela segue para o registro;
--   - nada do que a API do Storage faz fora do banco: o tamanho, o tipo declarado e a ordem entre dois envios do mesmo
--     nome ao mesmo tempo são dela. O banco só decide a regra por linha.
--
-- O que este arquivo não traz, de propósito: conteúdo do índice, título ou conteúdo de texto, nome de cliente e nome de
-- pessoa. O repositório é público.

-- 0. Travas de ordem ---------------------------------------------------------------------------------------------------

do $$
declare v_dono oid;
begin
  -- blog.buscar_no_ar compara em minúscula. Num banco que só troca a caixa das letras sem acento (ordenação C), ela
  -- diferenciaria "Á" de "á" sem avisar ninguém
  if pg_catalog.lower('ÁÉÇÃ') <> 'áéçã' then
    raise exception 'saas_blog_2: este banco não põe letra com acento em minúscula, e a busca no ar diferenciaria maiúscula';
  end if;
  -- blog.indice_do_site tem RLS forçada, sem regra por linha: as funções só leem e gravam se o dono passa por cima
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_blog_2: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  select p.proowner into v_dono
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'blog' and p.proname = 'exigir_membro' and p.pronargs = 0;
  if v_dono is null
     or not exists (select 1 from pg_catalog.pg_namespace n where n.nspname = 'blog_publicacao')
     or not exists (select 1 from pg_catalog.pg_roles r where r.rolname = 'blog_publicador') then
    raise exception 'saas_blog_2: aplique antes a saas_blog_1';
  end if;
  -- as peças internas da saas_blog_1 não têm execute para ninguém: só o dono delas as chama
  if v_dono <> (select r.oid from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_blog_2: aplique com o mesmo papel que aplicou a saas_blog_1, não como %', current_user;
  end if;
  if exists (select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
              where n.nspname = 'blog' and c.relname = 'indice_do_site') then
    raise exception 'saas_blog_2: já aplicada';
  end if;
  if to_regclass('storage.objects') is null or to_regclass('storage.buckets') is null then
    raise exception 'saas_blog_2: o Storage não está neste banco (faltam storage.objects e storage.buckets)';
  end if;
  -- este arquivo não liga a RLS do Storage (as tabelas não são do papel que aplica): só confere
  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = to_regclass('storage.objects')) then
    raise exception 'saas_blog_2: storage.objects está sem RLS ligada, e as regras deste arquivo não valeriam';
  end if;
  if not (select c.relrowsecurity from pg_catalog.pg_class c where c.oid = to_regclass('storage.buckets')) then
    raise exception 'saas_blog_2: storage.buckets está sem RLS ligada, e as regras deste arquivo não valeriam';
  end if;
  if exists (select 1 from storage.buckets b where b.id = 'blog-imagens' or b.name = 'blog-imagens') then
    raise exception 'saas_blog_2: o bucket blog-imagens já existe; confira de onde veio antes de aplicar';
  end if;
end $$;

-- 1. O arquivo da imagem: bucket privado, regras no storage.objects e no storage.buckets -----------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('blog-imagens', 'blog-imagens', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/gif']);

create function blog.pode_ler_imagem() returns boolean
language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select auth.uid() is not null and coalesce((select saas.e_membro()), false);
$$;
revoke all on function blog.pode_ler_imagem() from public, anon, authenticated, service_role;
comment on function blog.pode_ler_imagem() is
  'Verdadeiro se quem consulta é conta do time da MOTIM. Para as regras do bucket blog-imagens em storage.objects, que rodam como quem consulta; por isso tem execute para authenticated. Não tirar o execute: a regra restritiva de leitura vale para toda consulta da conta logada ao Storage.';

create function blog.pode_incluir_imagem(p_nome text) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  if not blog.pode_ler_imagem() then
    return false;
  end if;
  -- só o envio direto inclui: o link de envio assinado, a cópia e os outros caminhos da API passam por esta regra e
  -- depois gravam por fora dela. O nome é o que a API do Storage informa (aceito também sem o prefixo, que é como as
  -- funções de apoio do próprio Storage o comparam); sem nome, ou com outro, não inclui
  if coalesce(current_setting('storage.operation', true), '') not in ('storage.object.upload', 'object.upload') then
    return false;
  end if;
  -- o número do texto sem zero à esquerda: um texto e um arquivo dão um nome só
  if p_nome is null or p_nome !~ '^[1-9][0-9]{0,17}/[0-9a-f]{64}\.(jpg|png|webp|avif|gif)$' then
    return false;
  end if;
  return exists (select 1 from blog.textos t where t.id = split_part(p_nome, '/', 1)::bigint);
end $$;
revoke all on function blog.pode_incluir_imagem(text) from public, anon, authenticated, service_role;
comment on function blog.pode_incluir_imagem(text) is
  'Verdadeiro se quem consulta é conta do time da MOTIM, o pedido é o envio direto da API do Storage (storage.operation = storage.object.upload; link de envio assinado, cópia e os outros caminhos recebem falso) e o nome do objeto é <número do texto>/<sha256>.<jpg|png|webp|avif|gif>, com o texto existente. Para a regra de incluir do bucket blog-imagens; por isso tem execute para authenticated. Quem não é do time recebe falso, e não fica sabendo se o texto existe. Não confere se o sha256 é o do arquivo. Chamada fora da API do Storage, devolve falso.';

-- As regras que abrem: só para a conta logada, só neste bucket, só ler e incluir.
create policy blog_imagens_ler on storage.objects for select to authenticated
  using (bucket_id = 'blog-imagens' and (select blog.pode_ler_imagem()));
create policy blog_imagens_incluir on storage.objects for insert to authenticated
  with check (bucket_id = 'blog-imagens' and blog.pode_incluir_imagem(name));

-- As restritivas: valem junto com toda outra regra do storage.objects. Cada uma começa por "o objeto não é do
-- blog-imagens", e por isso não muda nada nos outros buckets. A de anon não chama função: anon não executa nada do
-- esquema blog, e a regra que chamasse quebraria toda consulta de anon ao Storage.
create policy blog_imagens_so_o_time_le on storage.objects as restrictive for select to authenticated
  using (bucket_id is distinct from 'blog-imagens' or (select blog.pode_ler_imagem()));
create policy blog_imagens_so_nome_certo on storage.objects as restrictive for insert to authenticated
  with check (bucket_id is distinct from 'blog-imagens' or blog.pode_incluir_imagem(name));
create policy blog_imagens_nao_troca on storage.objects as restrictive for update to authenticated
  using (bucket_id is distinct from 'blog-imagens') with check (bucket_id is distinct from 'blog-imagens');
create policy blog_imagens_nao_apaga on storage.objects as restrictive for delete to authenticated
  using (bucket_id is distinct from 'blog-imagens');
create policy blog_imagens_fechado_para_anon on storage.objects as restrictive for all to anon
  using (bucket_id is distinct from 'blog-imagens') with check (bucket_id is distinct from 'blog-imagens');

-- O cadastro do bucket: conta nenhuma o muda nem o apaga, nem com uma regra larga de outro módulo em storage.buckets.
-- Sem regra que abra, ninguém muda bucket nenhum, e hoje nada no repositório cria regra ali; estas duas valem para o
-- dia em que criar. Começam por "não é o blog-imagens", e por isso não mudam nada nos outros buckets.
create policy blog_imagens_bucket_nao_muda on storage.buckets as restrictive for update to anon, authenticated
  using (id is distinct from 'blog-imagens') with check (id is distinct from 'blog-imagens');
create policy blog_imagens_bucket_nao_apaga on storage.buckets as restrictive for delete to anon, authenticated
  using (id is distinct from 'blog-imagens');

-- 2. O índice do site --------------------------------------------------------------------------------------------------

-- O que falta para o jsonb valer como índice. Nulo: vale. Confere o mínimo: um objeto, com as listas rotas e posts não
-- vazias, de até 3 MB (3.145.728 bytes) no texto que o Postgres dá ao jsonb, que é um pouco maior que o arquivo
-- compacto, porque leva um espaço depois de cada vírgula e de cada dois-pontos. E confere a forma que a checagem da
-- tela lê: cada item de rotas é um texto (o caminho, como "/blog/exemplo/"), e cada item de posts é um objeto com o
-- slug em texto não vazio. Um índice em outra forma seria gravado e faria a tela acusar todo link interno.
create function blog.indice_fora_da_forma(p jsonb) returns text
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select case
    when p is null or jsonb_typeof(p) <> 'object' then 'o índice tem de ser um objeto'
    when coalesce(jsonb_typeof(p -> 'rotas') <> 'array', true) then 'o índice pede a lista rotas'
    when jsonb_array_length(p -> 'rotas') = 0 then 'a lista rotas do índice está vazia'
    when coalesce(jsonb_typeof(p -> 'posts') <> 'array', true) then 'o índice pede a lista posts'
    when jsonb_array_length(p -> 'posts') = 0 then 'a lista posts do índice está vazia'
    when octet_length(p::text) > 3145728 then 'o índice passa de 3 MB'
    when exists (select 1 from jsonb_array_elements(p -> 'rotas') r(item) where jsonb_typeof(r.item) <> 'string')
      then 'cada item da lista rotas do índice tem de ser um texto'
    when exists (select 1 from jsonb_array_elements(p -> 'posts') x(item)
                  where coalesce(jsonb_typeof(x.item -> 'slug') <> 'string', true) or x.item ->> 'slug' = '')
      then 'cada item da lista posts do índice pede o slug'
  end;
$$;
revoke all on function blog.indice_fora_da_forma(jsonb) from public, anon, authenticated, service_role;

create table blog.indice_do_site (
  unica       boolean primary key default true,
  indice      jsonb not null,
  commit      text not null,
  gravado_em  timestamptz not null default clock_timestamp(),
  constraint indice_do_site_uma_linha check (unica),
  constraint indice_do_site_forma check (blog.indice_fora_da_forma(indice) is null),
  constraint indice_do_site_commit check (commit ~ '^[0-9a-f]{40}([0-9a-f]{24})?$')
);
revoke all on table blog.indice_do_site from public, anon, authenticated, service_role;
alter table blog.indice_do_site enable row level security;
alter table blog.indice_do_site force row level security;
comment on table blog.indice_do_site is
  'O índice do site que a checagem dos textos usa: endereços, títulos, links entre textos, redirecionamentos, autores e arquivos. rotas é a lista dos caminhos, em texto; posts é a lista dos textos, cada um com slug. Uma linha só, a mais nova; o commit é o do repositório do site de onde o índice saiu, e basta para refazê-lo. O rastro de cada gravação está no blog.registro (ação indice_gravado). Sem grant e sem regra por linha, como as outras tabelas do esquema.';

create function blog.ler_indice_do_site() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  return (select jsonb_build_object('gravado_em', i.gravado_em, 'commit', i.commit, 'indice', i.indice)
            from blog.indice_do_site i);
end $$;
revoke all on function blog.ler_indice_do_site() from public, anon, authenticated, service_role;
comment on function blog.ler_indice_do_site() is
  'O índice do site mais novo: {"gravado_em", "commit", "indice"}. Nulo enquanto o robô não gravou nenhum. Só membro (42501).';

create function blog_publicacao.gravar_indice_do_site(p_indice jsonb, p_commit text) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_fora text := blog.indice_fora_da_forma(p_indice);
  v_quando timestamptz;
begin
  if v_fora is not null then
    raise exception 'blog: %', v_fora using errcode = '22023';
  end if;
  if p_commit is null or p_commit !~ '^[0-9a-f]{40}([0-9a-f]{24})?$' then
    raise exception 'blog: o índice pede o commit do site de onde saiu' using errcode = '22023';
  end if;
  -- uma instrução só: duas gravações ao mesmo tempo ficam uma atrás da outra, e a igual à que já está não muda nada
  insert into blog.indice_do_site as i (unica, indice, commit, gravado_em)
  values (true, p_indice, p_commit, clock_timestamp())
  on conflict (unica) do update
     set indice = excluded.indice, commit = excluded.commit, gravado_em = excluded.gravado_em
   where i.indice is distinct from excluded.indice or i.commit is distinct from excluded.commit
  returning i.gravado_em into v_quando;
  if v_quando is null then
    return (select jsonb_build_object('gravado_em', x.gravado_em, 'commit', x.commit, 'mudou', false)
              from blog.indice_do_site x);
  end if;
  perform blog.registrar('robo', 'indice_gravado', null, jsonb_build_object(
    'commit', p_commit, 'rotas', jsonb_array_length(p_indice -> 'rotas'), 'posts', jsonb_array_length(p_indice -> 'posts'),
    'bytes', octet_length(p_indice::text)));
  return jsonb_build_object('gravado_em', v_quando, 'commit', p_commit, 'mudou', true);
end $$;
revoke all on function blog_publicacao.gravar_indice_do_site(jsonb, text) from public, anon, authenticated, service_role;
comment on function blog_publicacao.gravar_indice_do_site(jsonb, text) is
  'O robô grava o índice do site, no lugar do anterior: um objeto de até 3 MB com as listas rotas e posts não vazias, em que cada item de rotas é um texto (o caminho, como "/blog/exemplo/") e cada item de posts é um objeto com slug em texto não vazio, e o commit do repositório do site de onde saiu (22023 fora disso). As outras chaves do índice entram como vieram, sem conferência. Devolve {"gravado_em", "commit", "mudou"}; índice e commit iguais aos que já estão não mudam nada, nem a hora. Cada gravação que muda deixa uma linha no blog.registro, só com números. A ordem entre duas execuções é do workflow: vale a última que gravar. Só o papel blog_publicador executa.';

-- 3. A busca nos textos no ar ------------------------------------------------------------------------------------------

create function blog.buscar_no_ar(p_termo text, p_limite integer default 40) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform blog.exigir_membro();
  if p_termo is null or length(p_termo) not between 3 and 200 then
    raise exception 'blog: a busca pede um termo de 3 a 200 caracteres' using errcode = '22023';
  end if;
  -- position, e não like: o termo é texto literal, e "%" e "_" nele são só caracteres
  return coalesce((
    select jsonb_agg(x.j order by x.publicado desc, x.hora desc nulls last, x.id desc)
      from (select t.id, t.publicado, t.hora,
                   jsonb_build_object('id', t.id, 'endereco', t.endereco, 'titulo', v.titulo, 'corpo', v.corpo) j
              from blog.textos t join blog.versoes v on v.id = t.versao_no_ar_id
             where t.situacao = 'no_ar' and position(lower(p_termo) in lower(v.corpo)) > 0
             order by t.publicado desc, t.hora desc nulls last, t.id desc
             limit least(greatest(coalesce(p_limite, 40), 1), 100)) x), '[]'::jsonb);
end $$;
revoke all on function blog.buscar_no_ar(text, integer) from public, anon, authenticated, service_role;
comment on function blog.buscar_no_ar(text, integer) is
  'Os textos no ar cujo corpo, na versão que está no ar, contém o termo, sem diferenciar maiúscula de minúscula: lista de {"id", "endereco", "titulo", "corpo"}, do publicado há menos tempo para o mais antigo. O termo é texto literal, nunca padrão, e entra como veio, sem tirar espaço; de 3 a 200 caracteres, senão 22023. A comparação é com o HTML guardado: para achar "&", o termo tem de trazer "&amp;". p_limite de 1 a 100 (40 se não vier). Rascunho e versão que ainda não foi ao ar não entram. Só membro (42501).';

-- 4. Quem executa o quê ------------------------------------------------------------------------------------------------

-- Cada função acima já perdeu o execute de public, anon, authenticated e service_role ao nascer. Aqui, só o que cada
-- um precisa. blog.indice_fora_da_forma fica sem execute para ninguém. As funções da saas_blog_1 não mudam.
grant execute on function
  blog.pode_ler_imagem(),
  blog.pode_incluir_imagem(text),
  blog.ler_indice_do_site(),
  blog.buscar_no_ar(text, integer)
to authenticated;

grant execute on function
  blog_publicacao.gravar_indice_do_site(jsonb, text)
to blog_publicador;

comment on schema blog_publicacao is
  'As funções do robô da publicação do blog (MOT-584). Não expor na API. Só o papel blog_publicador tem usage, e só executa pegar_pedido, concluir_pedido, falhar_pedido e gravar_indice_do_site. Função nova aqui leva revoke de public.';
comment on role blog_publicador is
  'O robô da publicação do blog: pega, conclui e marca a falha de um pedido, e grava o índice do site, pelas quatro funções de blog_publicacao. Nasce sem login e sem senha; a senha entra fora do repositório, com o OK do Felipe.';
