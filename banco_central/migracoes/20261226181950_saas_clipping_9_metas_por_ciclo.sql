-- SaaS da MOTIM, Links de PR, parte 9: as metas de cada cliente, por ciclo do contrato, e o ritmo do mês (MOT-515).
-- Nome no Supabase: saas_clipping_9_metas_por_ciclo. Vem depois da saas_clipping_8 (MOT-519). Usa só clipping.clientes
-- (saas_clipping_2), clipping.marcar_atualizado_em (saas_clipping_1) e saas.e_membro(). Nenhuma trava de dado, nenhuma
-- semente: as metas reais entram por dado, nunca por este repositório, que é público.
--
-- Por quê: não havia onde gravar meta, e a planilha usava uma meta mensal de modelo, que dava percentuais sem sentido.
-- Decisões do Felipe em 18/12/2026 (DECIDIDO no MOT-417):
--   D8: a meta é a do ciclo do contrato, e o mês mostra o ritmo; com ritmo abaixo de 2, contagem em vez de percentual;
--   D9: volume por tier sempre, e qualidade (entrevistas, backlinks) quando o contrato pedir.
-- E, no chat da autora do MOT-515, em 25/12/2026:
--   "Meses cheios, um por vez": o ciclo vai do dia 1 de um mês ao último dia de outro, e o cliente nunca tem dois ciclos
--     no mesmo mês. Contrato que começa no meio do mês entra pelo mês em que a meta passa a valer;
--   "8 indicadores fechados": total, tier_1, tier_2 (somado), tier_2_especializado, tier_2_regional, tier_3, entrevistas e
--     backlinks. Meta por porta-voz, por tema, de ativação, de podcast e de evento ficam fora;
--   "Qualquer membro, com histórico": todo membro cadastra e corrige; a correção guarda antes, depois, quem, quando e o
--     motivo, e a meta nova vale para o ciclo inteiro;
--   "Mostrar na tela": a leitura devolve quem cadastrou e quem corrigiu, pelo e-mail de trabalho da conta. Quem corrigiu
--     é quem gravou a última correção, por qualquer caminho: um gatilho de update põe a conta da vez em atualizado_por
--     (nulo sem conta), e nem a rota nem o dono escolhem esse valor numa correção. O insert direto do dono não passa
--     pelo gatilho: vale o que ele gravar. E um update direto que não muda nada também passa: sem conta, ele apaga da
--     leitura quem corrigiu (o histórico continua certo).
--
-- O que muda (só entra coisa nova; nenhuma tabela, coluna, dado ou função existente muda):
--   - clipping.ciclos          um ciclo de um cliente: início, fim e meses (calculado);
--   - clipping.ciclo_meses     uma linha por mês de cada ciclo, mantida por gatilho. A chave primária (cliente, mês) é o que
--                              impede dois ciclos no mesmo mês, por qualquer escrita em clipping.ciclos e em qualquer
--                              nível de isolamento (o dono que apagar à mão uma linha daqui desfaz a garantia naquele mês). Uma checagem "existe outro ciclo no período?" não bastaria: duas gravações ao
--                              mesmo tempo não se veem. Uma restrição de exclusão pediria a extensão btree_gist;
--   - clipping.metas           uma meta por ciclo e indicador: um número inteiro, de 1 a 100.000;
--   - clipping.meta_historico  uma linha por mudança de ciclo ou de meta, gravada por gatilho. Só cresce;
--   - definir_ciclo, corrigir_ciclo, excluir_ciclo e definir_meta  a escrita, como membro (senão 42501);
--   - listar_metas e listar_historico_de_metas  a leitura, só para membro.
--
-- O ritmo: meta do ciclo ÷ meses do ciclo, igual em todos os meses dele. listar_metas devolve ritmo_mensal (4 casas) e
-- em_contagem, a regra do D8 em conta de inteiros (meta < 2 × meses): verdadeiro manda a tela mostrar "3 de 1,5", e não
-- percentual. Com ritmo exatamente 2 vale o percentual.
--
-- O alcançado não mora aqui: a tela o calcula das matérias (clipping.listar_materias, listar_tiers e
-- listar_participacoes), com as regras que ela já usa no mês. Por indicador:
--   total: toda inserção do período; tier_1, tier_2*, tier_3 e entrevistas: só o tipo matéria (DECIDIDO em 24/12/2026);
--   tier_2 soma especializado, regional e sem subtipo; backlinks: matérias com backlink.
-- Cliente sem ciclo no mês, ou ciclo sem meta no indicador: listar_metas não traz a linha, e a tela diz "meta não
-- cadastrada", nunca 0% nem 100%. Ciclo sem meta nenhuma vem numa linha só, com o indicador nulo.
--
-- O motivo: a correção de ciclo, a exclusão de ciclo e a troca ou retirada de uma meta pedem motivo (23514 sem ele). Ele
-- vai para o histórico por uma variável da transação (clipping.motivo), que as rotas gravam e o gatilho lê. Escrita direta
-- nas tabelas, como dono do banco, entra no histórico com origem "direto" e o motivo que a variável tiver (nulo, em geral).
-- Motivo só de espaço em branco (espaço, tab, quebra de linha, espaço duro, os outros brancos do Unicode e as marcas invisíveis
-- mais comuns) conta como sem motivo. O motivo é texto livre: não escrever nele nome de pessoa.
--
-- Quem lê e quem escreve, como no resto do esquema:
--   - anon: nada;
--   - authenticated: execute nas 6 rotas; nenhum grant de tabela, de coluna nem de sequência. Escrita de quem não é
--     membro dá 42501, e leitura, 0 linhas;
--   - service_role: nada nas 4 tabelas novas nem nas funções novas;
--   - o histórico não aceita update, delete nem truncate comuns de ninguém, nem do dono (quem é dono da tabela ainda
--     consegue desligar o gatilho: a trava é contra o engano, não contra o dono); ciclos, ciclo_meses e metas não aceitam
--     truncate, que passaria sem deixar linha no histórico.
-- Dado pessoal: nenhum gravado. criado_por, atualizado_por e mudado_por guardam só o id da conta. As duas leituras
-- devolvem, só para membro, o e-mail de trabalho dessas contas, lido de auth.users na hora: conta apagada (removida, ou marcada com
-- deleted_at) e linha gravada sem conta saem com o e-mail nulo, e nada precisa ser apagado aqui quando uma conta sai.
-- Os esquemas banco_central, saas e geo não são tocados.
--
-- Aplicar só numa transação (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1).

do $conferir$
begin
  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then
    raise exception 'MOT-515: quem aplica (%) não tem BYPASSRLS; as funções não conseguiriam escrever', current_user;
  end if;
end;
$conferir$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Os ciclos

create table clipping.ciclos (
  id             bigint generated always as identity primary key,
  marca          text not null references clipping.clientes (marca),
  inicio         date not null,
  fim            date not null,
  meses          integer generated always as (
    ((extract(year from fim) - extract(year from inicio)) * 12 + extract(month from fim) - extract(month from inicio) + 1)::integer
  ) stored,
  criado_por     uuid,
  atualizado_por uuid,
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz not null default now(),
  constraint ciclos_da_marca unique (marca, id),
  constraint ciclos_inicio_dia_1 check (extract(day from inicio) = 1),
  constraint ciclos_fim_ultimo_dia check (extract(day from fim + 1) = 1),
  constraint ciclos_duracao check (meses is not null and meses between 1 and 24),
  constraint ciclos_piso check (inicio >= date '2020-01-01' and fim < date '2101-01-01')
);

comment on table clipping.ciclos is
  'Um ciclo de metas de um cliente: do dia 1 de um mês ao último dia de outro, de 1 a 24 meses (25/12/2026, MOT-515). O cliente não tem dois ciclos no mesmo mês: quem garante é a chave de clipping.ciclo_meses. Entra por dado, nunca pelo repositório.';
comment on column clipping.ciclos.meses is 'Quantos meses o ciclo tem, contando o primeiro e o último. Calculado.';
-- As datas infinitas: o dia e o mês de 'infinity' são nulos, e um check com nulo passa. Por isso o teto em ciclos_piso e
-- o "is not null" em ciclos_duracao: sem eles, um ciclo sem fim entraria e o gatilho dos meses não terminaria.

create table clipping.ciclo_meses (
  marca    text not null,
  mes      date not null,
  ciclo_id bigint not null,
  primary key (marca, mes),
  constraint ciclo_meses_ciclo foreign key (marca, ciclo_id) references clipping.ciclos (marca, id) on delete cascade,
  constraint ciclo_meses_dia_1 check (extract(day from mes) = 1)
);
create index ciclo_meses_por_ciclo on clipping.ciclo_meses (ciclo_id);

comment on table clipping.ciclo_meses is
  'Uma linha por mês (o dia 1) de cada ciclo, mantida pelo gatilho de clipping.ciclos; ninguém escreve aqui direto. A chave primária (marca, mes) impede dois ciclos do mesmo cliente no mesmo mês.';

-- quem escreve em ciclo_meses: só este gatilho, como dono (security definer)
create function clipping.manter_ciclo_meses() returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_outro bigint;
begin
  -- uma escrita de ciclo por cliente de cada vez: sem esta trava, duas correções de ciclos do mesmo cliente, quase juntas,
  -- podem travar uma à outra (40P01) ao trocar os meses. O modo importa: "for no key update" convive com a trava que as
  -- chaves estrangeiras põem no cliente ("for key share"); com "for update", que não convive, a rajada da revisão da
  -- #217 deu 149 travamentos 40P01
  perform 1 from clipping.clientes c where c.marca = new.marca for no key update;
  if tg_op = 'UPDATE' then
    -- a marca não muda: as chaves estrangeiras de ciclo_meses e de metas recusam (23503) antes de chegar aqui
    if new.inicio = old.inicio and new.fim = old.fim then
      return null;
    end if;
    delete from clipping.ciclo_meses where ciclo_id = old.id;
  end if;
  begin
    insert into clipping.ciclo_meses (marca, mes, ciclo_id)
      select new.marca, g.mes::date, new.id
        from generate_series(new.inicio::timestamp, new.fim::timestamp, interval '1 month') g(mes);
  exception when unique_violation then
    select cm.ciclo_id into v_outro from clipping.ciclo_meses cm
     where cm.marca = new.marca and cm.mes between new.inicio and new.fim and cm.ciclo_id <> new.id
     order by cm.mes limit 1;
    raise exception 'o cliente já tem ciclo em algum mês deste período'
      using errcode = '23505', detail = 'ciclo ' || coalesce(v_outro::text, '?');
  end;
  return null;
end;
$$;

revoke all on function clipping.manter_ciclo_meses() from public, anon, authenticated, service_role;

-- quem corrigiu: a conta de quem grava a mudança, por qualquer caminho (nulo sem conta logada)
create function clipping.marcar_quem_mudou() returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  new.atualizado_por := auth.uid();
  return new;
end;
$$;

revoke all on function clipping.marcar_quem_mudou() from public, anon, authenticated, service_role;

create trigger ciclos_meses after insert or update on clipping.ciclos
  for each row execute function clipping.manter_ciclo_meses();
create trigger ciclos_atualizado_em before update on clipping.ciclos
  for each row execute function clipping.marcar_atualizado_em();
create trigger ciclos_quem_mudou before update on clipping.ciclos
  for each row execute function clipping.marcar_quem_mudou();

-- ---------------------------------------------------------------------------------------------------------------------
-- As metas

create table clipping.metas (
  id             bigint generated always as identity primary key,
  ciclo_id       bigint not null,
  marca          text not null,
  indicador      text not null,
  valor          integer not null,
  criado_por     uuid,
  atualizado_por uuid,
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz not null default now(),
  constraint metas_uma_por_indicador unique (ciclo_id, indicador),
  constraint metas_ciclo foreign key (marca, ciclo_id) references clipping.ciclos (marca, id) on delete cascade,
  constraint metas_indicador check (indicador in (
    'total', 'tier_1', 'tier_2', 'tier_2_especializado', 'tier_2_regional', 'tier_3', 'entrevistas', 'backlinks')),
  constraint metas_valor check (valor between 1 and 100000)
);

comment on table clipping.metas is
  'A meta de um indicador num ciclo de um cliente: quantas matérias no ciclo inteiro (D8 e D9, 18/12/2026). Um indicador por ciclo. tier_2 é o Tier 2 somado; tier_2_especializado e tier_2_regional, cada subtipo. O alcançado não se grava: a tela calcula das matérias. marca repete a do ciclo para a chave estrangeira recusar meta no ciclo de outro cliente.';

create trigger metas_atualizado_em before update on clipping.metas
  for each row execute function clipping.marcar_atualizado_em();
create trigger metas_quem_mudou before update on clipping.metas
  for each row execute function clipping.marcar_quem_mudou();

-- ---------------------------------------------------------------------------------------------------------------------
-- O histórico

create table clipping.meta_historico (
  id            bigint generated always as identity primary key,
  mudado_em     timestamptz not null default now(),
  mudado_por    uuid,
  origem        text not null,
  objeto        text not null,
  marca         text not null,
  ciclo_id      bigint not null,
  indicador     text,
  valor_antes   integer,
  valor_depois  integer,
  inicio_antes  date,
  fim_antes     date,
  inicio_depois date,
  fim_depois    date,
  motivo        text,
  constraint meta_historico_origem check (origem in ('app', 'direto')),
  constraint meta_historico_objeto check (objeto in ('ciclo', 'meta')),
  constraint meta_historico_indicador check ((objeto = 'meta') = (indicador is not null))
);
create index meta_historico_por_ciclo on clipping.meta_historico (marca, ciclo_id, mudado_em desc);

comment on table clipping.meta_historico is
  'Uma linha por mudança, gravada por gatilho em qualquer caminho de escrita. objeto "ciclo": criado (só inicio_depois e fim_depois), período corrigido (antes e depois) ou excluído (só antes). objeto "meta": criada (só valor_depois), trocada (antes e depois) ou tirada (só valor_antes), com o indicador. mudado_por é o auth.uid() (nulo sem conta logada); origem "app" com conta logada, "direto" sem. motivo é o que a rota recebeu. Sem chave estrangeira: o histórico sobrevive ao que descreve. Só cresce.';

-- quem escreve no histórico: só este gatilho, como dono (security definer)
create function clipping.gravar_meta_historico() returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_por uuid := auth.uid();
  v_origem text := case when auth.uid() is not null then 'app' else 'direto' end;
  v_motivo text := nullif(left(btrim(coalesce(current_setting('clipping.motivo', true), ''), E' \t\n\r\u000B\u000C\u0085\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u200B\u2028\u2029\u202F\u205F\u2060\u3000\uFEFF\u00AD\u180E\u200C\u200D\u200E\u200F\u202A\u202B\u202C\u202D\u202E\u2061\u2062\u2063\u2064\u2066\u2067\u2068\u2069'), 500), '');
begin
  if tg_table_name = 'ciclos' then
    if tg_op = 'UPDATE' and new.inicio = old.inicio and new.fim = old.fim then
      return null;
    end if;
    insert into clipping.meta_historico (mudado_por, origem, objeto, marca, ciclo_id, inicio_antes, fim_antes,
                                         inicio_depois, fim_depois, motivo)
      values (v_por, v_origem, 'ciclo',
              case when tg_op = 'DELETE' then old.marca else new.marca end,
              case when tg_op = 'DELETE' then old.id else new.id end,
              case when tg_op <> 'INSERT' then old.inicio end, case when tg_op <> 'INSERT' then old.fim end,
              case when tg_op <> 'DELETE' then new.inicio end, case when tg_op <> 'DELETE' then new.fim end, v_motivo);
  else
    if tg_op = 'UPDATE' and new.valor = old.valor and new.indicador = old.indicador and new.ciclo_id = old.ciclo_id then
      return null;
    end if;
    if tg_op = 'UPDATE' and (new.indicador <> old.indicador or new.ciclo_id <> old.ciclo_id) then
      raise exception 'a meta não muda de indicador nem de ciclo: tire uma e cadastre a outra' using errcode = '23514';
    end if;
    insert into clipping.meta_historico (mudado_por, origem, objeto, marca, ciclo_id, indicador, valor_antes, valor_depois,
                                         motivo)
      values (v_por, v_origem, 'meta',
              case when tg_op = 'DELETE' then old.marca else new.marca end,
              case when tg_op = 'DELETE' then old.ciclo_id else new.ciclo_id end,
              case when tg_op = 'DELETE' then old.indicador else new.indicador end,
              case when tg_op <> 'INSERT' then old.valor end, case when tg_op <> 'DELETE' then new.valor end, v_motivo);
  end if;
  return null;
end;
$$;

revoke all on function clipping.gravar_meta_historico() from public, anon, authenticated, service_role;

create trigger ciclos_historico after insert or update or delete on clipping.ciclos
  for each row execute function clipping.gravar_meta_historico();
create trigger metas_historico after insert or update or delete on clipping.metas
  for each row execute function clipping.gravar_meta_historico();

create function clipping.guardar_historico_das_metas() returns trigger
language plpgsql
set search_path = pg_catalog, pg_temp
as $$
begin
  if tg_table_name = 'meta_historico' then
    raise exception 'o histórico das metas só cresce' using errcode = '42501';
  end if;
  raise exception 'ciclos e metas não aceitam truncate: o histórico não registraria' using errcode = '42501';
end;
$$;

revoke all on function clipping.guardar_historico_das_metas() from public, anon, authenticated, service_role;

create trigger meta_historico_so_cresce before update or delete on clipping.meta_historico
  for each row execute function clipping.guardar_historico_das_metas();
create trigger meta_historico_sem_truncate before truncate on clipping.meta_historico
  for each statement execute function clipping.guardar_historico_das_metas();
create trigger ciclos_sem_truncate before truncate on clipping.ciclos
  for each statement execute function clipping.guardar_historico_das_metas();
create trigger ciclo_meses_sem_truncate before truncate on clipping.ciclo_meses
  for each statement execute function clipping.guardar_historico_das_metas();
create trigger metas_sem_truncate before truncate on clipping.metas
  for each statement execute function clipping.guardar_historico_das_metas();

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso às tabelas novas: RLS ligada e forçada, nenhum grant.

alter table clipping.ciclos enable row level security;
alter table clipping.ciclos force row level security;
alter table clipping.ciclo_meses enable row level security;
alter table clipping.ciclo_meses force row level security;
alter table clipping.metas enable row level security;
alter table clipping.metas force row level security;
alter table clipping.meta_historico enable row level security;
alter table clipping.meta_historico force row level security;

revoke all on table clipping.ciclos, clipping.ciclo_meses, clipping.metas, clipping.meta_historico
  from public, anon, authenticated, service_role;
revoke all on sequence clipping.ciclos_id_seq, clipping.metas_id_seq, clipping.meta_historico_id_seq
  from public, anon, authenticated, service_role;

create policy ciclos_leitura_membro on clipping.ciclos
  for select to authenticated using ((select saas.e_membro()));
create policy ciclo_meses_leitura_membro on clipping.ciclo_meses
  for select to authenticated using ((select saas.e_membro()));
create policy metas_leitura_membro on clipping.metas
  for select to authenticated using ((select saas.e_membro()));
create policy meta_historico_leitura_membro on clipping.meta_historico
  for select to authenticated using ((select saas.e_membro()));

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.motivo_da_mudanca(texto, obrigatório): interna; limpa o motivo, confere e o deixa na variável da transação,
-- de onde o gatilho do histórico o lê. Sem motivo, a variável fica vazia: o de uma chamada anterior não vaza para esta.

create function clipping.motivo_da_mudanca(p_motivo text, p_obrigatorio boolean) returns void
language plpgsql
volatile
security invoker
set search_path = pg_catalog, pg_temp
as $$
declare
  v_motivo text := coalesce(btrim(p_motivo, E' \t\n\r\u000B\u000C\u0085\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u200B\u2028\u2029\u202F\u205F\u2060\u3000\uFEFF\u00AD\u180E\u200C\u200D\u200E\u200F\u202A\u202B\u202C\u202D\u202E\u2061\u2062\u2063\u2064\u2066\u2067\u2068\u2069'), '');
begin
  if length(v_motivo) > 500 then
    raise exception 'o motivo passa de 500 caracteres' using errcode = '23514';
  end if;
  if p_obrigatorio and v_motivo = '' then
    raise exception 'esta mudança pede o motivo' using errcode = '23514';
  end if;
  perform set_config('clipping.motivo', v_motivo, true);
end;
$$;

revoke all on function clipping.motivo_da_mudanca(text, boolean) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- A escrita dos ciclos

create function clipping.definir_ciclo(p_marca text, p_inicio date, p_fim date) returns bigint
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_id bigint;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro cadastra ciclo' using errcode = '42501';
  end if;
  if not exists (select 1 from clipping.clientes c where c.marca = p_marca) then
    raise exception 'cliente inexistente' using errcode = '23503';
  end if;
  perform clipping.motivo_da_mudanca(null, false);
  insert into clipping.ciclos (marca, inicio, fim, criado_por) values (p_marca, p_inicio, p_fim, auth.uid())
    returning id into v_id;
  return v_id;
end;
$$;

comment on function clipping.definir_ciclo(text, date, date) is
  'Cadastra um ciclo de metas num cliente, como membro (senão 42501): do dia 1 de um mês ao último dia de outro, de 1 a 24 meses (senão 23514; data nula, 23502). Cliente inexistente: 23503. Mês que já está em outro ciclo do cliente: 23505, com o id do outro no detalhe ("ciclo N"). Devolve o id. Fica no histórico.';

create function clipping.corrigir_ciclo(p_id bigint, p_inicio date, p_fim date, p_motivo text) returns bigint
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_ciclo clipping.ciclos;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro corrige ciclo' using errcode = '42501';
  end if;
  select c.* into v_ciclo from clipping.ciclos c where c.id = p_id for update;
  if v_ciclo.id is null then
    raise exception 'ciclo inexistente' using errcode = 'P0002';
  end if;
  if v_ciclo.inicio = p_inicio and v_ciclo.fim = p_fim then
    raise exception 'o período já é este' using errcode = '23514';
  end if;
  perform clipping.motivo_da_mudanca(p_motivo, true);
  update clipping.ciclos set inicio = p_inicio, fim = p_fim where id = p_id;
  perform clipping.motivo_da_mudanca(null, false);
  return p_id;
end;
$$;

comment on function clipping.corrigir_ciclo(bigint, date, date, text) is
  'Corrige o período de um ciclo, com motivo, como membro (senão 42501). As metas ficam, e o ritmo passa a ser o do período novo, no ciclo inteiro. Ciclo inexistente: P0002. Período igual ao gravado, fora da regra ou sem motivo: 23514. Mês que já está em outro ciclo do cliente: 23505, com o id do outro no detalhe. Devolve o id. Fica no histórico.';

create function clipping.excluir_ciclo(p_id bigint, p_motivo text) returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro exclui ciclo' using errcode = '42501';
  end if;
  perform clipping.motivo_da_mudanca(p_motivo, true);
  delete from clipping.ciclos where id = p_id;
  if not found then
    raise exception 'ciclo inexistente' using errcode = 'P0002';
  end if;
  perform clipping.motivo_da_mudanca(null, false);
end;
$$;

comment on function clipping.excluir_ciclo(bigint, text) is
  'Exclui um ciclo cadastrado por engano, com as metas dele, com motivo, como membro (senão 42501). Ciclo inexistente: P0002; sem motivo: 23514. O ciclo e cada meta que saiu ficam no histórico, com o motivo.';

-- ---------------------------------------------------------------------------------------------------------------------
-- A escrita das metas

create function clipping.definir_meta(p_ciclo_id bigint, p_indicador text, p_valor integer, p_motivo text default null)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  v_marca text;
  v_atual integer;
begin
  if not (select saas.e_membro()) then
    raise exception 'só membro cadastra meta' using errcode = '42501';
  end if;
  -- a trava no ciclo põe em fila as gravações do mesmo ciclo: a segunda lê o que a primeira gravou
  select c.marca into v_marca from clipping.ciclos c where c.id = p_ciclo_id for update;
  if v_marca is null then
    raise exception 'ciclo inexistente' using errcode = 'P0002';
  end if;
  select m.valor into v_atual from clipping.metas m where m.ciclo_id = p_ciclo_id and m.indicador = p_indicador;
  if v_atual is null then
    if p_valor is null then
      raise exception 'não há meta deste indicador para tirar' using errcode = 'P0002';
    end if;
    perform clipping.motivo_da_mudanca(p_motivo, false);
    insert into clipping.metas (ciclo_id, marca, indicador, valor, criado_por)
      values (p_ciclo_id, v_marca, p_indicador, p_valor, auth.uid());
  else
    if p_valor = v_atual then
      raise exception 'a meta já é esta' using errcode = '23514';
    end if;
    perform clipping.motivo_da_mudanca(p_motivo, true);
    if p_valor is null then
      delete from clipping.metas where ciclo_id = p_ciclo_id and indicador = p_indicador;
    else
      update clipping.metas set valor = p_valor
       where ciclo_id = p_ciclo_id and indicador = p_indicador;
    end if;
  end if;
  perform clipping.motivo_da_mudanca(null, false);
end;
$$;

comment on function clipping.definir_meta(bigint, text, integer, text) is
  'Cadastra, troca ou tira a meta de um indicador num ciclo, como membro (senão 42501). A primeira meta do indicador não pede motivo; trocar o valor e tirar (valor nulo) pedem (23514 sem ele). A meta nova vale para o ciclo inteiro. Ciclo inexistente, ou nada para tirar: P0002. Indicador fora da lista, valor fora de 1 a 100.000 ou igual ao gravado: 23514. Fica no histórico.';

-- ---------------------------------------------------------------------------------------------------------------------
-- A leitura

create function clipping.listar_metas(p_marca text)
returns table (ciclo_id bigint, inicio date, fim date, meses integer, indicador text, valor integer,
               ritmo_mensal numeric, em_contagem boolean, criado_em timestamptz, atualizado_em timestamptz,
               criado_por_email text, atualizado_por_email text)
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select c.id, c.inicio, c.fim, c.meses, m.indicador, m.valor,
         round(m.valor::numeric / c.meses, 4), m.valor < 2 * c.meses, m.criado_em, m.atualizado_em,
         (select lower(u.email) from auth.users u where u.id = m.criado_por and u.deleted_at is null),
         (select lower(u.email) from auth.users u where u.id = m.atualizado_por and u.deleted_at is null)
    from clipping.ciclos c
    left join clipping.metas m on m.ciclo_id = c.id
   where (select saas.e_membro())
     and c.marca = p_marca
   order by c.inicio, c.id, m.indicador collate "C";
$$;

comment on function clipping.listar_metas(text) is
  'Os ciclos de um cliente, do mais antigo ao mais novo, com uma linha por meta, por indicador (ciclo sem meta: uma linha, com o indicador nulo). ritmo_mensal é a meta ÷ os meses do ciclo, com 4 casas; em_contagem é verdadeiro quando o ritmo fica abaixo de 2 (meta < 2 × meses), e a tela mostra contagem em vez de percentual (D8). criado_em e atualizado_em são os da meta, e criado_por_email e atualizado_por_email, os e-mails de quem a cadastrou e de quem a corrigiu por último (nulo: nunca corrigida, corrigida sem conta, ou conta apagada). O alcançado não vem daqui: sai das matérias. Zero linhas para quem não é membro e para cliente sem ciclo.';

create function clipping.listar_historico_de_metas(p_marca text)
returns table (mudado_em timestamptz, origem text, objeto text, ciclo_id bigint, indicador text, valor_antes integer,
               valor_depois integer, inicio_antes date, fim_antes date, inicio_depois date, fim_depois date, motivo text,
               mudado_por_email text)
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select h.mudado_em, h.origem, h.objeto, h.ciclo_id, h.indicador, h.valor_antes, h.valor_depois, h.inicio_antes,
         h.fim_antes, h.inicio_depois, h.fim_depois, h.motivo,
         (select lower(u.email) from auth.users u where u.id = h.mudado_por and u.deleted_at is null)
    from clipping.meta_historico h
   where (select saas.e_membro())
     and h.marca = p_marca
   order by h.id;
$$;

comment on function clipping.listar_historico_de_metas(text) is
  'O histórico dos ciclos e das metas de um cliente, na ordem em que as mudanças foram gravadas, inclusive de ciclo já excluído. mudado_por_email é o e-mail de quem mudou (nulo: conta apagada ou mudança feita sem conta). Zero linhas para quem não é membro.';

revoke all on function clipping.definir_ciclo(text, date, date) from public, anon, service_role;
revoke all on function clipping.corrigir_ciclo(bigint, date, date, text) from public, anon, service_role;
revoke all on function clipping.excluir_ciclo(bigint, text) from public, anon, service_role;
revoke all on function clipping.definir_meta(bigint, text, integer, text) from public, anon, service_role;
revoke all on function clipping.listar_metas(text) from public, anon, service_role;
revoke all on function clipping.listar_historico_de_metas(text) from public, anon, service_role;
grant execute on function clipping.definir_ciclo(text, date, date) to authenticated;
grant execute on function clipping.corrigir_ciclo(bigint, date, date, text) to authenticated;
grant execute on function clipping.excluir_ciclo(bigint, text) to authenticated;
grant execute on function clipping.definir_meta(bigint, text, integer, text) to authenticated;
grant execute on function clipping.listar_metas(text) to authenticated;
grant execute on function clipping.listar_historico_de_metas(text) to authenticated;
