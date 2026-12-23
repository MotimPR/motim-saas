-- SaaS da MOTIM, Links de PR, parte 5: a participação do cliente na matéria, os porta-vozes e as pautas (MOT-512).
-- Nome no Supabase: saas_clipping_5_entrevista_porta_voz_pauta. Vem depois da saas_clipping_4 (MOT-511).
--
-- Por quê: a matéria não dizia se foi entrevista, e porta-voz e pauta eram texto livre, que não se agrupa. Decisões do
-- Felipe em 18/12/2026 (DECIDIDO no MOT-417):
--   D5: entrevista é só a matéria publicada em que o porta-voz falou com o jornalista; aspa de release é citação;
--   D10: porta-voz em cadastro por cliente, vários por matéria, cada um com papel;
--   D11: pauta em cadastro por cliente, com a origem (proativa, reativa, oportunidade, espontânea).
--
-- O que muda:
--   - clipping.materias             ganha participacao e pauta_id, nulos em todas as linhas de hoje. Nulo é "não
--                                   classificada", nunca "não foi entrevista";
--   - clipping.porta_vozes          um por pessoa e cliente: nome e cargo, nada mais da pessoa;
--   - clipping.pautas               uma por nome e cliente, com a origem;
--   - clipping.materia_porta_vozes  a ligação, com o papel. As chaves estrangeiras levam a marca: porta-voz e pauta de um
--                                   cliente não entram na matéria de outro, por nenhum caminho de escrita;
--   - incluir_materia e corrigir_materia  ganham p_indicadores (jsonb), o último parâmetro, nulo por padrão;
--   - incluir_porta_voz, corrigir_porta_voz, incluir_pauta, corrigir_pauta  a escrita dos cadastros, como membro;
--   - listar_porta_vozes, listar_pautas, listar_participacoes  a leitura, só para membro.
--
-- p_indicadores: {"participacao": texto, "pauta_id": número, "porta_vozes": [{"id": número, "papel": texto}]}. Chave
-- ausente não muda nada; chave com null limpa; "porta_vozes" troca a lista inteira. Por isso é um jsonb, e não três
-- parâmetros: com parâmetro nulo por padrão, a correção não distingue "não informei" de "apague", e a chamada que não
-- conhece o campo o apagaria.
--
-- A assinatura: "create or replace" com um parâmetro a mais criaria uma segunda função, e a chamada do app, que não manda
-- o novo, ficaria ambígua. Por isso as duas são apagadas e recriadas aqui, na mesma transação, com os grants de antes. O
-- corpo é o da saas_clipping_2, mais a chamada de gravar_indicadores no fim.
--
-- O que não muda: listar_materias (mesmas colunas); os textos livres materias.porta_voz e materias.pauta, que ficam como
-- legado, sem conversão (em 23/12/2026 nenhuma das 946 matérias os tinha preenchidos [medido]); e o p_tier nulo da
-- corrigir_materia, que segue apagando o tier da matéria, como antes.
--
-- Dado pessoal: o porta-voz é nome e cargo. Quem sai do cliente fica com ativo = false. Para apagar a pessoa a pedido
-- dela, como dono do banco:
--   1. Procurar em todos os clientes (a mesma pessoa pode ter um cadastro em cada um, e grafias diferentes) e conferir um a
--      um quem é ela. O <padrão> leva _ no lugar de cada letra que pode ter acento e % no lugar de cada espaço, senão a
--      busca perde linhas sem avisar: para José Exemplo, Jos_%Exemplo. Repetir com cada nome por que ela é conhecida:
--        select id, marca, nome, cargo from clipping.porta_vozes where nome ilike '%<padrão>%';
--   2. Para cada id achado, numa transação (a ligação sai junto, por cascata; a matéria fica):
--        update clipping.materias m set porta_voz = null from clipping.porta_vozes p
--         where p.id = <id> and m.marca = p.marca and lower(clipping.nome_limpo(m.porta_voz)) = lower(p.nome);
--        delete from clipping.porta_vozes where id = <id>;
--   3. Procurar o que sobrou em texto livre e nos endereços, também nas matérias excluídas, e decidir caso a caso:
--        select id, marca, titulo, porta_voz, pauta, url_original, motivo_exclusao from clipping.materias
--         where clipping.nome_limpo(concat_ws(' ', titulo, porta_voz, pauta, url_original, url_canonica, territorio,
--                                             alcance_fonte, motivo_exclusao)) ilike '%<padrão>%';
--        select id, materia_id, titulo_lido, url_final, detalhe from clipping.checagens
--         where clipping.nome_limpo(concat_ws(' ', titulo_lido, url_final, detalhe)) ilike '%<padrão>%';
--        select id, marca, nome from clipping.pautas where nome ilike '%<padrão>%';
-- O que isto não cobre: banco_central.apagar_pessoa_lgpd não olha o esquema clipping, e esta receita não olha o
-- banco_central: a pessoa que está nos dois sai pelos dois. Nome e cargo recusados por uma regra (nome repetido, longo
-- demais) podem ficar no log de erro do banco até o log expirar.
--
-- Quem lê e quem escreve:
--   - anon: nada;
--   - authenticated: execute nas rotas acima; nenhum grant de tabela. Escrita de quem não é membro dá 42501, e leitura, 0
--     linhas;
--   - service_role: nada nas 3 tabelas novas. Nas colunas novas de materias valem os grants de tabela que já existem.
-- Os esquemas banco_central, saas e geo não são tocados.
--
-- Aplicar só numa transação (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1).

do $conferir$
begin
  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then
    raise exception 'MOT-512: quem aplica (%) não tem BYPASSRLS; as funções não conseguiriam escrever', current_user;
  end if;
end;
$conferir$;

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.nome_limpo(texto): interna; a forma única de um nome nos cadastros. btrim só tira o espaço comum, e o nome
-- colado de outro lugar traz espaço não separável, tab, espaço duplo ou acento decomposto: a mesma pessoa entraria duas
-- vezes. Aqui saem os caracteres invisíveis que vêm junto na cópia (largura zero, marcas de direção, hífen opcional), o
-- acento é composto (NFC) e cada sequência de espaços vira um espaço comum. Ficam os juntores U+200C e U+200D, que têm
-- uso legítimo em outras escritas.

create function clipping.nome_limpo(p text) returns text
language sql
immutable
set search_path = ''
as $$
  select btrim(regexp_replace(
    normalize(regexp_replace(p, '[\u00ad\u200b\u200e\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff]+', '', 'g'), NFC),
    '[\s\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+', ' ', 'g'));
$$;

revoke all on function clipping.nome_limpo(text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- Os cadastros

create table clipping.porta_vozes (
  id             bigint generated always as identity primary key,
  marca          text not null references clipping.clientes (marca),
  nome           text not null,
  cargo          text,
  ativo          boolean not null default true,
  criado_por     uuid,
  atualizado_por uuid,
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz not null default now(),
  constraint porta_vozes_da_marca unique (marca, id),
  constraint porta_vozes_nome check (nome = clipping.nome_limpo(nome) and nome <> '' and length(nome) <= 200),
  constraint porta_vozes_cargo check (cargo = clipping.nome_limpo(cargo) and cargo <> '' and length(cargo) <= 200)
);
create unique index porta_vozes_nome_unico on clipping.porta_vozes (marca, lower(nome));

comment on table clipping.porta_vozes is
  'Um porta-voz de um cliente: nome e cargo (dado pessoal: nada além disso). Entra por dado, nunca pelo repositório. ativo = false tira da escolha e mantém as matérias. Para apagar a pessoa: a receita do cabeçalho da saas_clipping_5, em todos os clientes; as ligações saem por cascata.';

create table clipping.pautas (
  id             bigint generated always as identity primary key,
  marca          text not null references clipping.clientes (marca),
  nome           text not null,
  origem         text not null,
  ativa          boolean not null default true,
  criado_por     uuid,
  atualizado_por uuid,
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz not null default now(),
  constraint pautas_da_marca unique (marca, id),
  constraint pautas_nome check (nome = clipping.nome_limpo(nome) and nome <> '' and length(nome) <= 300),
  constraint pautas_origem check (origem in ('proativa', 'reativa', 'oportunidade', 'espontanea'))
);
create unique index pautas_nome_unico on clipping.pautas (marca, lower(nome));

comment on table clipping.pautas is
  'Uma pauta de um cliente, com a origem: proativa (a agência criou), reativa (o jornalista procurou), oportunidade (a agência ofereceu o cliente num assunto quente) ou espontanea (sem relação com a agência).';

create trigger porta_vozes_atualizado_em before update on clipping.porta_vozes
  for each row execute function clipping.marcar_atualizado_em();
create trigger pautas_atualizado_em before update on clipping.pautas
  for each row execute function clipping.marcar_atualizado_em();

-- ---------------------------------------------------------------------------------------------------------------------
-- A matéria

alter table clipping.materias
  add column participacao text,
  add column pauta_id bigint,
  add constraint materias_da_marca unique (marca, id),
  add constraint materias_participacao check (
    participacao in ('entrevista', 'citacao_de_material', 'mencao', 'artigo_assinado')),
  add constraint materias_pauta_do_cliente foreign key (marca, pauta_id) references clipping.pautas (marca, id);
create index materias_pauta on clipping.materias (pauta_id) where pauta_id is not null;

comment on column clipping.materias.participacao is
  'Como o cliente participou: entrevista (o porta-voz falou com o jornalista desta matéria), citacao_de_material (aspa de release ou nota), mencao ou artigo_assinado. Nulo: não classificada, que não é o mesmo que "não foi entrevista" (D5, 18/12/2026).';
comment on column clipping.materias.pauta_id is 'A pauta do cadastro do mesmo cliente. Nulo: sem pauta informada.';
comment on column clipping.materias.pauta is
  'Legado: a pauta em texto livre. O cadastro é clipping.pautas, por pauta_id (MOT-512).';
comment on column clipping.materias.porta_voz is
  'Legado: o porta-voz em texto livre. O cadastro é clipping.porta_vozes, por clipping.materia_porta_vozes (MOT-512).';

create table clipping.materia_porta_vozes (
  materia_id   bigint not null,
  porta_voz_id bigint not null,
  marca        text not null,
  papel        text not null,
  primary key (materia_id, porta_voz_id),
  constraint materia_porta_vozes_materia foreign key (marca, materia_id) references clipping.materias (marca, id),
  constraint materia_porta_vozes_porta_voz foreign key (marca, porta_voz_id)
    references clipping.porta_vozes (marca, id) on delete cascade,
  constraint materia_porta_vozes_papel check (papel in ('entrevistado', 'citado_de_material', 'autor', 'mencionado'))
);
create index materia_porta_vozes_por_porta_voz on clipping.materia_porta_vozes (porta_voz_id);

comment on table clipping.materia_porta_vozes is
  'Os porta-vozes de uma matéria, cada um com um papel: entrevistado, citado_de_material, autor ou mencionado. marca repete a da matéria para as chaves estrangeiras recusarem porta-voz de outro cliente.';

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso às tabelas novas: RLS ligada e forçada, nenhum grant.

alter table clipping.porta_vozes enable row level security;
alter table clipping.porta_vozes force row level security;
alter table clipping.pautas enable row level security;
alter table clipping.pautas force row level security;
alter table clipping.materia_porta_vozes enable row level security;
alter table clipping.materia_porta_vozes force row level security;

revoke all on table clipping.porta_vozes, clipping.pautas, clipping.materia_porta_vozes
  from public, anon, authenticated, service_role;
revoke all on sequence clipping.porta_vozes_id_seq, clipping.pautas_id_seq from public, anon, authenticated, service_role;

create policy porta_vozes_leitura_membro on clipping.porta_vozes
  for select to authenticated using ((select saas.e_membro()));
create policy pautas_leitura_membro on clipping.pautas
  for select to authenticated using ((select saas.e_membro()));
create policy materia_porta_vozes_leitura_membro on clipping.materia_porta_vozes
  for select to authenticated using ((select saas.e_membro()));

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.gravar_indicadores(...): interna; só incluir_materia e corrigir_materia chamam, com o papel delas.
-- Erros: 22P02 (forma do jsonb) e 23514 (valor fora da regra), os códigos que o app já traduz como "dados".

create function clipping.gravar_indicadores(p_materia_id bigint, p_marca text, p_indicadores jsonb) returns void
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_item jsonb;
  v_pauta bigint;
begin
  if p_indicadores is null or jsonb_typeof(p_indicadores) = 'null' then
    return;
  end if;
  if jsonb_typeof(p_indicadores) <> 'object' then
    raise exception 'p_indicadores tem de ser um objeto' using errcode = '22P02';
  end if;
  if p_indicadores - array['participacao', 'pauta_id', 'porta_vozes'] <> '{}'::jsonb then
    raise exception 'p_indicadores com chave desconhecida' using errcode = '22P02';
  end if;

  if p_indicadores ? 'participacao' then
    if jsonb_typeof(p_indicadores -> 'participacao') not in ('string', 'null') then
      raise exception 'participacao tem de ser texto ou nulo' using errcode = '22P02';
    end if;
    update clipping.materias set participacao = p_indicadores ->> 'participacao' where id = p_materia_id;
  end if;

  if p_indicadores ? 'pauta_id' then
    if jsonb_typeof(p_indicadores -> 'pauta_id') <> 'null' then
      if jsonb_typeof(p_indicadores -> 'pauta_id') <> 'number' or p_indicadores ->> 'pauta_id' !~ '^\d{1,18}$' then
        raise exception 'pauta_id tem de ser um id ou nulo' using errcode = '22P02';
      end if;
      v_pauta := (p_indicadores ->> 'pauta_id')::bigint;
      if not exists (select 1 from clipping.pautas p where p.id = v_pauta and p.marca = p_marca) then
        raise exception 'a pauta não é deste cliente' using errcode = '23514';
      end if;
    end if;
    update clipping.materias set pauta_id = v_pauta where id = p_materia_id;
  end if;

  if p_indicadores ? 'porta_vozes' then
    delete from clipping.materia_porta_vozes where materia_id = p_materia_id;
    if jsonb_typeof(p_indicadores -> 'porta_vozes') <> 'null' then
      if jsonb_typeof(p_indicadores -> 'porta_vozes') <> 'array' then
        raise exception 'porta_vozes tem de ser uma lista ou nulo' using errcode = '22P02';
      end if;
      if jsonb_array_length(p_indicadores -> 'porta_vozes') > 50 then
        raise exception 'porta-vozes demais numa matéria' using errcode = '23514';
      end if;
      for v_item in select i.valor from jsonb_array_elements(p_indicadores -> 'porta_vozes') i(valor) loop
        -- o coalesce fecha o nulo (chave ausente): sem ele, a condição daria nulo e o if não entraria
        if not coalesce(jsonb_typeof(v_item) = 'object' and jsonb_typeof(v_item -> 'id') = 'number'
                        and v_item ->> 'id' ~ '^\d{1,18}$' and jsonb_typeof(v_item -> 'papel') = 'string', false) then
          raise exception 'cada porta-voz tem de ter id e papel' using errcode = '22P02';
        end if;
        if not exists (select 1 from clipping.porta_vozes p where p.id = (v_item ->> 'id')::bigint and p.marca = p_marca) then
          raise exception 'o porta-voz não é deste cliente' using errcode = '23514';
        end if;
        insert into clipping.materia_porta_vozes (materia_id, porta_voz_id, marca, papel)
          values (p_materia_id, (v_item ->> 'id')::bigint, p_marca, v_item ->> 'papel')
          on conflict (materia_id, porta_voz_id) do nothing;
        if not found then
          raise exception 'o mesmo porta-voz aparece duas vezes' using errcode = '23514';
        end if;
      end loop;
    end if;
  end if;

  -- D5: quem tem o papel de entrevistado falou com o jornalista, então a matéria é entrevista. Vale para o estado final,
  -- venha ele desta chamada ou do que já estava gravado.
  if exists (select 1 from clipping.materia_porta_vozes l where l.materia_id = p_materia_id and l.papel = 'entrevistado')
     and (select m.participacao from clipping.materias m where m.id = p_materia_id) is distinct from 'entrevista' then
    raise exception 'com porta-voz entrevistado, a participação tem de ser entrevista' using errcode = '23514';
  end if;
end;
$$;

revoke all on function clipping.gravar_indicadores(bigint, text, jsonb) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- incluir_materia e corrigir_materia, com p_indicadores

drop function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean);
drop function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean);

create function clipping.incluir_materia(
  p_marca text, p_veiculo text, p_url text, p_titulo text, p_publicado_em date, p_tipo_conteudo text,
  p_midia text default null, p_tier smallint default null, p_alcance bigint default null,
  p_alcance_fonte text default null, p_backlink boolean default null, p_indicadores jsonb default null)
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
  perform clipping.gravar_indicadores(v_id, p_marca, p_indicadores);
  return v_id;
end;
$$;

comment on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb) is
  'Lança uma matéria num cliente, como membro (senão 42501). Calcula a URL canônica (clipping.url_canonica), acha ou cria o veículo pelo nome, grava origem "app" e criado_por. Recusa cliente inexistente (23503) e o mesmo link no mesmo cliente, excluído ou não (23505, com o id no detalhe). Os checks de clipping.materias valem (23514). p_indicadores: {"participacao", "pauta_id", "porta_vozes": [{"id", "papel"}]}, todas opcionais; forma errada dá 22P02, e pauta ou porta-voz de outro cliente, 23514. Devolve o id.';

create function clipping.corrigir_materia(
  p_id bigint, p_veiculo text, p_url text, p_titulo text, p_publicado_em date, p_tipo_conteudo text,
  p_midia text default null, p_tier smallint default null, p_alcance bigint default null,
  p_alcance_fonte text default null, p_backlink boolean default null, p_indicadores jsonb default null)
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
  perform clipping.gravar_indicadores(p_id, v_marca, p_indicadores);
  return p_id;
end;
$$;

comment on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb) is
  'Corrige os campos do formulário de uma matéria não excluída, como membro (senão 42501; matéria inexistente ou excluída, P0002). Recalcula a URL canônica, acha ou cria o veículo, grava atualizado_por. Não muda o cliente, a origem, criado_por nem os campos fora do formulário. Recusa o link de outra matéria do mesmo cliente (23505). p_indicadores como na incluir_materia: sem ele, ou sem a chave, nada muda; chave com null limpa; "porta_vozes" troca a lista inteira. Devolve o id.';

revoke all on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)
  from public, anon, service_role;
revoke all on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)
  from public, anon, service_role;
grant execute on function clipping.incluir_materia(text, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)
  to authenticated;
grant execute on function clipping.corrigir_materia(bigint, text, text, text, date, text, text, smallint, bigint, text, boolean, jsonb)
  to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- A escrita dos cadastros. Na correção todo parâmetro é obrigatório: quem chama diz o valor de cada campo.

create function clipping.incluir_porta_voz(p_marca text, p_nome text, p_cargo text default null) returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro cadastra porta-voz' using errcode = '42501';
  end if;
  select p.id into v_id from clipping.porta_vozes p where p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));
  if v_id is not null then
    raise exception 'este porta-voz já está cadastrado neste cliente' using errcode = '23505', detail = 'id ' || v_id;
  end if;
  insert into clipping.porta_vozes (marca, nome, cargo, criado_por)
    values (p_marca, clipping.nome_limpo(p_nome), nullif(clipping.nome_limpo(p_cargo), ''), auth.uid())
    returning id into v_id;
  return v_id;
end;
$$;

create function clipping.corrigir_porta_voz(p_id bigint, p_nome text, p_cargo text, p_ativo boolean) returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro corrige porta-voz' using errcode = '42501';
  end if;
  update clipping.porta_vozes
     set nome = clipping.nome_limpo(p_nome), cargo = nullif(clipping.nome_limpo(p_cargo), ''), ativo = p_ativo, atualizado_por = auth.uid()
   where id = p_id;
  if not found then
    raise exception 'porta-voz inexistente' using errcode = 'P0002';
  end if;
  return p_id;
end;
$$;

create function clipping.incluir_pauta(p_marca text, p_nome text, p_origem text) returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro cadastra pauta' using errcode = '42501';
  end if;
  select p.id into v_id from clipping.pautas p where p.marca = p_marca and lower(p.nome) = lower(clipping.nome_limpo(p_nome));
  if v_id is not null then
    raise exception 'esta pauta já está cadastrada neste cliente' using errcode = '23505', detail = 'id ' || v_id;
  end if;
  insert into clipping.pautas (marca, nome, origem, criado_por)
    values (p_marca, clipping.nome_limpo(p_nome), p_origem, auth.uid())
    returning id into v_id;
  return v_id;
end;
$$;

create function clipping.corrigir_pauta(p_id bigint, p_nome text, p_origem text, p_ativa boolean) returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro corrige pauta' using errcode = '42501';
  end if;
  update clipping.pautas
     set nome = clipping.nome_limpo(p_nome), origem = p_origem, ativa = p_ativa, atualizado_por = auth.uid()
   where id = p_id;
  if not found then
    raise exception 'pauta inexistente' using errcode = 'P0002';
  end if;
  return p_id;
end;
$$;

comment on function clipping.incluir_porta_voz(text, text, text) is
  'Cadastra um porta-voz num cliente, como membro (senão 42501). Nome repetido no cliente, sem diferenciar maiúscula nem espaço sobrando: 23505, com o id no detalhe. Cliente inexistente: 23503. Devolve o id.';
comment on function clipping.corrigir_porta_voz(bigint, text, text, boolean) is
  'Troca nome, cargo e ativo de um porta-voz, como membro (senão 42501). Inexistente: P0002. Não muda o cliente. Devolve o id.';
comment on function clipping.incluir_pauta(text, text, text) is
  'Cadastra uma pauta num cliente com a origem (proativa, reativa, oportunidade ou espontanea), como membro (senão 42501). Nome repetido no cliente, sem diferenciar maiúscula nem espaço sobrando: 23505, com o id no detalhe. Cliente inexistente: 23503. Devolve o id.';
comment on function clipping.corrigir_pauta(bigint, text, text, boolean) is
  'Troca nome, origem e ativa de uma pauta, como membro (senão 42501). Inexistente: P0002. Não muda o cliente. Devolve o id.';

-- ---------------------------------------------------------------------------------------------------------------------
-- A leitura. A ordem é estável: o app lê em páginas.

create function clipping.listar_porta_vozes(p_marca text)
returns table (id bigint, nome text, cargo text, ativo boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.nome, p.cargo, p.ativo
    from clipping.porta_vozes p
   where (select saas.e_membro())
     and p.marca = p_marca
   order by p.nome collate "C", p.id;
$$;

create function clipping.listar_pautas(p_marca text)
returns table (id bigint, nome text, origem text, ativa boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.nome, p.origem, p.ativa
    from clipping.pautas p
   where (select saas.e_membro())
     and p.marca = p_marca
   order by p.nome collate "C", p.id;
$$;

create function clipping.listar_participacoes(p_marca text)
returns table (materia_id bigint, participacao text, pauta_id bigint, porta_vozes jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id, m.participacao, m.pauta_id,
         coalesce((select jsonb_agg(jsonb_build_object('id', l.porta_voz_id, 'papel', l.papel) order by l.porta_voz_id)
                     from clipping.materia_porta_vozes l
                    where l.materia_id = m.id), '[]'::jsonb)
    from clipping.materias m
   where (select saas.e_membro())
     and m.marca = p_marca
     and m.excluida_em is null
   order by m.id;
$$;

comment on function clipping.listar_porta_vozes(text) is
  'Os porta-vozes de um cliente, por nome, inativos incluídos. Zero linhas para quem não é membro.';
comment on function clipping.listar_pautas(text) is
  'As pautas de um cliente, por nome, com a origem, inativas incluídas. Zero linhas para quem não é membro.';
comment on function clipping.listar_participacoes(text) is
  'Uma linha por matéria não excluída do cliente: participacao (nula: não classificada), pauta_id e porta_vozes, no formato que p_indicadores recebe ([{"id", "papel"}]). Zero linhas para quem não é membro.';

revoke all on function clipping.incluir_porta_voz(text, text, text) from public, anon, service_role;
revoke all on function clipping.corrigir_porta_voz(bigint, text, text, boolean) from public, anon, service_role;
revoke all on function clipping.incluir_pauta(text, text, text) from public, anon, service_role;
revoke all on function clipping.corrigir_pauta(bigint, text, text, boolean) from public, anon, service_role;
revoke all on function clipping.listar_porta_vozes(text) from public, anon, service_role;
revoke all on function clipping.listar_pautas(text) from public, anon, service_role;
revoke all on function clipping.listar_participacoes(text) from public, anon, service_role;
grant execute on function clipping.incluir_porta_voz(text, text, text) to authenticated;
grant execute on function clipping.corrigir_porta_voz(bigint, text, text, boolean) to authenticated;
grant execute on function clipping.incluir_pauta(text, text, text) to authenticated;
grant execute on function clipping.corrigir_pauta(bigint, text, text, boolean) to authenticated;
grant execute on function clipping.listar_porta_vozes(text) to authenticated;
grant execute on function clipping.listar_pautas(text) to authenticated;
grant execute on function clipping.listar_participacoes(text) to authenticated;

-- O ensaio (banco_central/testes/saas_clipping/5_entrevista_porta_voz_pauta.sql) confere a lista de funções e de grants,
-- a RLS, as regras, a chamada de hoje do app e a escrita como membro e como não membro.
