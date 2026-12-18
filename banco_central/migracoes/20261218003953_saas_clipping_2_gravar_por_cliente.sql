-- SaaS da MOTIM, Links de PR, parte 2: o app grava matérias, por cliente (MOT-479).
-- Nome no Supabase: saas_clipping_2_gravar_por_cliente. Vem depois da saas_clipping_1 (MOT-430).
-- Aplicada em 18/12/2026, versão 20261218003953. O SQL gravado em produção (md5 4798f80587737f38284b6f0888a82cd3)
-- difere deste arquivo só na grafia: o conector trocou 27 dos 30 escapes de barra-u (linhas 142, 143 e 199 deste
-- arquivo) pelo próprio caractere; os 3 de U+0085 ficaram. Para o Postgres é a mesma expressão (38 casos de URL
-- conferidos em produção). Sem estas 4 linhas e com os 27 escapes trocados, o md5 é o de produção.
--
-- Por quê: até aqui o esquema clipping só tinha a marca da própria MOTIM, gravada pela carga com a chave secreta, e o
-- app só lia (clipping.listar_materias). Em 17/12/2026 o Felipe abriu o cliente piloto do módulo e decidiu que todo
-- membro (saas.e_membro(), contas @motim.cc pelo Google) vê e lança as matérias de todos os clientes. O nome do
-- cliente não entra neste repositório, que é público: o cliente entra por dado no banco, em clipping.clientes.
--
-- O que muda:
--   - clipping.clientes        um por cliente atendido: o slug (o mesmo de clipping.materias.marca e de
--                               geo.rodadas.marca) e o nome que a tela mostra. Já nasce com a MOTIM, a única marca que
--                               tem matérias hoje [medido em 17/12/2026: 650 matérias, todas da marca "motim"];
--   - clipping.materias        a marca passa a apontar para clipping.clientes; ganha criado_por e atualizado_por (o
--                               id da conta que lançou e a da última correção, nulos nas linhas da carga) e um teto de
--                               tamanho nos campos de texto livre que o app passa a gravar;
--   - clipping.url_canonica(url)   a mesma chave da carga (src/motim_crawler/clipping/carga.py, url_canonica): https,
--                               host em minúsculas sem "www." e sem porta, caminho sem barra no fim, consulta sem utm_,
--                               sem o fragmento. Erro para endereço que não é http(s) com host;
--   - clipping.listar_clientes()   a lista de clientes, com quantas matérias não excluídas cada um tem; zero linhas para
--                               quem não é membro;
--   - clipping.incluir_materia(...)  lança uma matéria num cliente, como membro: calcula a URL canônica, acha o veículo
--                               pelo nome (sem diferenciar maiúscula) ou cria, grava quem lançou e recusa o mesmo link
--                               no mesmo cliente;
--   - clipping.corrigir_materia(...) corrige os campos do formulário de uma matéria não excluída, como membro, e grava
--                               quem corrigiu. Não muda o cliente, a origem nem os campos que o formulário não tem.
--
-- Quem lê e quem escreve:
--   - anon: nada no esquema, como antes;
--   - authenticated: execute só nas quatro funções de rota do app (listar_materias, listar_clientes, incluir_materia,
--     corrigir_materia); nenhum grant de tabela nem de coluna. As de escrita recusam (42501) quem não é membro;
--   - service_role (a carga, com a chave secreta): select, insert e update também em clipping.clientes, para a carga de
--     um cliente novo criar o cliente. Nenhum delete, como nas outras tabelas.
-- Os esquemas banco_central, saas e geo não são tocados.

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.clientes

create table clipping.clientes (
  marca         text primary key,
  nome          text not null,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  constraint clientes_marca check (marca ~ '^[a-z0-9-]+$' and length(marca) <= 60),
  constraint clientes_nome check (nome = btrim(nome) and nome <> '' and length(nome) <= 120),
  constraint clientes_nome_unico unique (nome)
);

comment on table clipping.clientes is
  'Um cliente atendido pelo time de PR. marca é o slug de clipping.materias.marca e de geo.rodadas.marca; nome é o que a tela mostra. Entra por dado (a carga do cliente, com a chave secreta), nunca pelo repositório, que é público.';

create trigger clientes_atualizado_em before update on clipping.clientes
  for each row execute function clipping.marcar_atualizado_em();

insert into clipping.clientes (marca, nome) values ('motim', 'MOTIM');

alter table clipping.clientes enable row level security;
alter table clipping.clientes force row level security;
revoke all on table clipping.clientes from public, anon, authenticated, service_role;
grant select, insert, update on table clipping.clientes to service_role;
create policy clientes_leitura_membro on clipping.clientes for select to authenticated using ((select saas.e_membro()));

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.materias: cliente, quem lançou e tetos de tamanho

alter table clipping.materias
  add constraint materias_cliente foreign key (marca) references clipping.clientes (marca);

alter table clipping.materias add column criado_por uuid;
alter table clipping.materias add column atualizado_por uuid;
comment on column clipping.materias.criado_por is
  'O id (auth.users) da conta que lançou a matéria pelo app; nulo nas linhas da carga. Sem chave estrangeira: apagar a conta não apaga nem trava a matéria.';
comment on column clipping.materias.atualizado_por is
  'O id (auth.users) da conta da última correção pelo app; nulo se nunca corrigida pelo app.';

-- Os campos de texto livre sem teto na saas_clipping_1, que o app passa a gravar. Em 17/12/2026 estavam todos nulos
-- [medido]; origem chegava a 32 caracteres.
alter table clipping.materias
  add constraint materias_tamanhos check (
    length(midia) <= 100 and length(alcance_fonte) <= 200 and length(territorio) <= 500 and length(porta_voz) <= 200
    and length(pauta) <= 500 and length(origem) <= 300 and length(motivo_exclusao) <= 500);

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.url_canonica(url)

-- Um pedaço da consulta como o Python o devolve em urlencode(parse_qsl(...)): "+" vira espaço, %XX vira o byte,
-- e o resultado volta codificado por quote_plus (letras, dígitos e _.-~ ficam; espaço vira "+"; o resto vira %XX em
-- maiúsculas). Interna: só clipping.url_canonica chama.
create function clipping.recodificar_consulta(p text) returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  b bytea := convert_to(replace(p, '+', ' '), 'UTF8');
  d bytea := '\x'::bytea;
  saida text := '';
  i int := 0; n int := length(b); c int;
begin
  while i < n loop
    c := get_byte(b, i);
    if c = 37 and i + 2 < n and encode(substring(b from i + 2 for 2), 'escape') ~ '^[0-9A-Fa-f]{2}$' then
      d := d || decode(encode(substring(b from i + 2 for 2), 'escape'), 'hex');
      i := i + 3;
    else
      d := d || substring(b from i + 1 for 1);
      i := i + 1;
    end if;
  end loop;
  for i in 0 .. length(d) - 1 loop
    c := get_byte(d, i);
    if (c between 48 and 57) or (c between 65 and 90) or (c between 97 and 122) or c in (45, 46, 95, 126) then
      saida := saida || chr(c);
    elsif c = 32 then
      saida := saida || '+';
    else
      saida := saida || '%' || upper(lpad(to_hex(c), 2, '0'));
    end if;
  end loop;
  return saida;
end;
$$;

revoke all on function clipping.recodificar_consulta(text) from public, anon, authenticated, service_role;

-- A URL como a carga a vê antes de partir, na mesma ordem: str.strip() tira das pontas os espaços do Python
-- (str.isspace: NBSP, U+2007, U+202F, U+0085 e afins incluídos); o urlsplit tira da frente os controles C0 e o espaço e
-- remove TAB, CR e LF de qualquer posição. Interna: url_canonica e as funções de escrita chamam (a URL original também
-- entra limpa).
create function clipping.url_limpa(p_url text) returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  limpa text;
begin
  limpa := regexp_replace(coalesce(p_url, ''),
    '^[\t\n\v\f\r\x1c-\x20\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+'
    '|[\t\n\v\f\r\x1c-\x20\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$', '', 'g');
  limpa := regexp_replace(limpa, '^[\x01-\x20]+', '');
  return regexp_replace(limpa, '[\t\r\n]', '', 'g');
end;
$$;

revoke all on function clipping.url_limpa(text) from public, anon, authenticated, service_role;

create function clipping.url_canonica(p_url text) returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  m text[];
  autoridade text; host text; caminho text; consulta text; par text; pares text[] := '{}';
  chave text; valor text;
  limpa text;
  canonica text;
begin
  -- o teto antes de qualquer laço: a recodificação da consulta é byte a byte (o check de url_original também é 2000)
  if length(p_url) > 2000 then
    raise exception 'endereço longo demais' using errcode = '22023';
  end if;
  limpa := clipping.url_limpa(p_url);
  -- esquema, autoridade, caminho, consulta e fragmento, como o urlsplit do Python
  m := regexp_match(limpa, '^[Hh][Tt][Tt][Pp][Ss]?://([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$');
  if m is null then
    raise exception 'endereço que não é http(s)' using errcode = '22023';
  end if;
  autoridade := m[1];
  autoridade := regexp_replace(autoridade, '^.*@', '');          -- sem usuário e senha
  autoridade := regexp_replace(autoridade, ':.*$', '');          -- sem porta: do 1º ':' em diante, como o partition(':') do Python
  host := rtrim(lower(autoridade), '.');
  if host like 'www.%' then
    host := substr(host, 5);
  end if;
  caminho := rtrim(m[2], '/');
  consulta := substr(coalesce(m[3], ''), 2);
  if consulta <> '' then
    -- parse_qsl(keep_blank_values=True): pedaços vazios saem; sem "=", o valor é vazio; a chave decodificada que
    -- começa por utm_ (sem diferenciar maiúscula) sai; o resto volta recodificado, "chave=valor"
    foreach par in array string_to_array(consulta, '&') loop
      continue when par = '';
      chave := split_part(par, '=', 1);
      valor := case when position('=' in par) > 0 then substr(par, position('=' in par) + 1) else '' end;
      chave := clipping.recodificar_consulta(chave);
      continue when lower(chave) like 'utm\_%';
      pares := pares || (chave || '=' || clipping.recodificar_consulta(valor));
    end loop;
  end if;
  canonica := 'https://' || host || caminho
              || case when cardinality(pares) > 0 then '?' || array_to_string(pares, '&') else '' end;
  -- o mesmo teste da carga (mais estrito que o check de clipping.materias.url_canonica, que segue com '\s' e deixa
  -- passar NBSP no meio: só esta função e a carga recusam; mudar o check pede outra migração)
  -- o \s do Python casa os espaços de str.isspace (NBSP, U+2007, \x1c a \x1f...); o do Postgres, não: a classe vai explícita
  if host = '' or canonica !~ '^https://[a-z0-9][^\s\x1c-\x1f\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*$'
     or length(canonica) > 2000 then
    raise exception 'endereço sem host em minúsculas ASCII, com espaço ou longo demais' using errcode = '22023';
  end if;
  return canonica;
end;
$$;

comment on function clipping.url_canonica(text) is
  'A chave de cruzamento da matéria, a mesma de url_canonica na carga (Python): https, host em minúsculas sem www. e sem porta, caminho sem barra no fim, consulta sem utm_, sem fragmento. Erro 22023 para endereço que não é http(s) com host. A consulta é recodificada como no urlencode da carga; diferença conhecida só em %XX que não forma UTF-8 válido (a carga troca por U+FFFD).';

revoke all on function clipping.url_canonica(text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.listar_clientes()

create function clipping.listar_clientes()
returns table (marca text, nome text, materias bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select c.marca, c.nome,
         (select count(*) from clipping.materias m where m.marca = c.marca and m.excluida_em is null)
  from clipping.clientes c
  where (select saas.e_membro())
  order by c.nome collate "C", c.marca;
$$;

comment on function clipping.listar_clientes() is
  'Os clientes, por nome, com quantas matérias não excluídas cada um tem. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app.';

revoke all on function clipping.listar_clientes() from public, anon;
grant execute on function clipping.listar_clientes() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.incluir_materia(...) e clipping.corrigir_materia(...)

-- O veículo pelo nome: o de mesmo nome; senão o de mesmo nome sem diferenciar maiúscula (o de menor id, porque a carga
-- deixou nomes que só diferem na maiúscula); senão um novo. Interna: só as funções de escrita (security definer)
-- chamam, e ela roda com o papel delas (security invoker): sozinha, não dá privilégio a ninguém.
create function clipping.veiculo_por_nome(p_nome text) returns bigint
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_nome text := btrim(coalesce(p_nome, ''));
  v_id bigint;
begin
  select id into v_id from clipping.veiculos where nome = v_nome;
  if v_id is null then
    select id into v_id from clipping.veiculos where lower(nome) = lower(v_nome) order by id limit 1;
  end if;
  if v_id is null then
    insert into clipping.veiculos (nome) values (v_nome)
      on conflict (nome) do nothing
      returning id into v_id;
    if v_id is null then
      select id into v_id from clipping.veiculos where nome = v_nome;
    end if;
  end if;
  return v_id;
end;
$$;

revoke all on function clipping.veiculo_por_nome(text) from public, anon, authenticated, service_role;

create function clipping.incluir_materia(
  p_marca text, p_veiculo text, p_url text, p_titulo text, p_publicado_em date, p_tipo_conteudo text,
  p_midia text default null, p_tier smallint default null, p_alcance bigint default null,
  p_alcance_fonte text default null, p_backlink boolean default null)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_canonica text;
  v_id bigint;
  v_existente bigint;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro lança matéria' using errcode = '42501';
  end if;
  if not exists (select 1 from clipping.clientes c where c.marca = p_marca) then
    raise exception 'cliente inexistente' using errcode = '23503';
  end if;
  v_canonica := clipping.url_canonica(p_url);
  select m.id into v_existente from clipping.materias m where m.marca = p_marca and m.url_canonica = v_canonica;
  if v_existente is not null then
    raise exception 'este link já está lançado neste cliente' using errcode = '23505', detail = 'id ' || v_existente;
  end if;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo,
                                 midia, tier, alcance, alcance_fonte, backlink, origem, criado_por)
    values (p_marca, clipping.veiculo_por_nome(p_veiculo), clipping.url_limpa(p_url), v_canonica, btrim(p_titulo), p_publicado_em,
            p_tipo_conteudo, nullif(btrim(p_midia), ''), p_tier, p_alcance, nullif(btrim(p_alcance_fonte), ''),
            p_backlink, 'app', auth.uid())
    returning id into v_id;
  return v_id;
end;
$$;

comment on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean) is
  'Lança uma matéria num cliente, como membro (senão 42501). Calcula a URL canônica (clipping.url_canonica), acha ou cria o veículo pelo nome, grava origem "app" e criado_por. Recusa cliente inexistente (23503) e o mesmo link no mesmo cliente, excluído ou não (23505, com o id no detalhe). Os checks de clipping.materias valem (23514). Devolve o id.';

revoke all on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean)
  from public, anon, service_role;
grant execute on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean)
  to authenticated;

create function clipping.corrigir_materia(
  p_id bigint, p_veiculo text, p_url text, p_titulo text, p_publicado_em date, p_tipo_conteudo text,
  p_midia text default null, p_tier smallint default null, p_alcance bigint default null,
  p_alcance_fonte text default null, p_backlink boolean default null)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_marca text;
  v_canonica text;
  v_existente bigint;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro corrige matéria' using errcode = '42501';
  end if;
  select m.marca into v_marca from clipping.materias m where m.id = p_id and m.excluida_em is null for update;
  if v_marca is null then
    raise exception 'matéria inexistente ou excluída' using errcode = 'P0002';
  end if;
  v_canonica := clipping.url_canonica(p_url);
  select m.id into v_existente from clipping.materias m
    where m.marca = v_marca and m.url_canonica = v_canonica and m.id <> p_id;
  if v_existente is not null then
    raise exception 'este link já está lançado neste cliente' using errcode = '23505', detail = 'id ' || v_existente;
  end if;
  update clipping.materias
     set veiculo_id = clipping.veiculo_por_nome(p_veiculo), url_original = clipping.url_limpa(p_url), url_canonica = v_canonica,
         titulo = btrim(p_titulo), publicado_em = p_publicado_em, tipo_conteudo = p_tipo_conteudo,
         midia = nullif(btrim(p_midia), ''), tier = p_tier, alcance = p_alcance,
         alcance_fonte = nullif(btrim(p_alcance_fonte), ''), backlink = p_backlink, atualizado_por = auth.uid()
   where id = p_id;
  return p_id;
end;
$$;

comment on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean) is
  'Corrige os campos do formulário de uma matéria não excluída, como membro (senão 42501; matéria inexistente ou excluída, P0002). Recalcula a URL canônica, acha ou cria o veículo, grava atualizado_por. Não muda o cliente, a origem, criado_por nem os campos fora do formulário. Recusa o link de outra matéria do mesmo cliente (23505). Devolve o id.';

revoke all on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean)
  from public, anon, service_role;
grant execute on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean)
  to authenticated;

-- Toda função nova deste esquema leva "revoke all ... from public, anon" (as internas e as de escrita, também da
-- service_role) e só o grant que precisa. As de escrita não dão
-- execute à service_role: a chave secreta não tem "sub", saas.e_membro() daria falso e elas recusariam (a carga grava
-- nas tabelas direto). O ensaio (banco_central/testes/saas_clipping/2_gravar_por_cliente.sql) confere a lista de
-- funções e de grants, a RLS, os checks e a escrita como membro e como não membro.
