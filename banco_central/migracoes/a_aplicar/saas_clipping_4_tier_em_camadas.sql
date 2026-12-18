-- SaaS da MOTIM, Links de PR, parte 4: o tier do veículo em camadas e o subtipo do Tier 2 (MOT-511).
-- Nome no Supabase: saas_clipping_4_tier_em_camadas. Vem depois da saas_clipping_3 (MOT-490), aplicada em 18/12/2026
-- (versão 20261218130224). Não depende do estado dos dados: nenhuma trava de dado, nenhuma semente.
--
-- Por quê: até aqui o tier morava só no veículo (veiculos.tier_padrao, um valor) e na matéria (materias.tier, o que a
-- planilha trouxe), e o código contava todo Tier 2 junto. Em 18/12/2026 o Felipe decidiu (DECIDIDO no MOT-417):
--   D1 "A matriz atual como está": o Tier 1 é a matriz da operação (a carga dela nos veículos é o MOT-517);
--   D2 "Três camadas": padrão no veículo, exceção por setor e exceção por cliente, e o relatório mostra qual decidiu;
--   D3 "Tier 2 com subtipo": especializado e regional premium, separados no painel;
--   D4: duas pessoas da coordenação de Operações aprovam e mantêm a régua (os nomes ficam no MOT-417, não aqui).
-- E, no chat da autora do MOT-511, em 18/12/2026:
--   "Vale por cima": o tier gravado na matéria (296 matérias da carga do cliente piloto [medido em 18/12/2026]) vence as
--     três camadas. A ordem fica matéria, cliente, setor, veículo, e a camada "materia" aparece no relatório;
--   "Um setor por cliente": cadastro de setores no esquema clipping e um setor em cada cliente;
--   "Curadores por dado": só os curadores cadastrados mudam a régua, com autor e data num histórico.
-- Nome de setor, de cliente e de curador entra por dado, nunca por este repositório, que é público.
--
-- O que muda:
--   - clipping.veiculos           ganha subtipo_tier2 (especializado ou regional_premium), obrigatório quando
--                                  tier_padrao = 2 e proibido nos outros tiers. Em 18/12/2026 nenhum veículo tinha
--                                  tier_padrao [medido: 0 de 460], então o check novo vale em todas as linhas de hoje;
--   - clipping.setores            um por setor de cliente, nome único sem diferenciar maiúscula;
--   - clipping.clientes           ganha setor_id (nulo = cliente sem setor: a camada de setor não vale para ele);
--   - clipping.tier_por_setor     a exceção de um veículo num setor: tier, subtipo, motivo, quem e quando;
--   - clipping.tier_por_cliente   a exceção de um veículo num cliente: tier, subtipo, motivo, quem e quando;
--   - clipping.curadores          os e-mails (@motim.cc) que podem mudar a régua; entram por dado, como dono;
--   - clipping.tier_historico     uma linha por mudança da régua (padrão do veículo, exceção de setor ou de cliente,
--                                  setor do cliente), gravada por gatilho em qualquer caminho de escrita: antes, depois,
--                                  motivo, quem (auth.uid(); nulo na chave secreta) e quando. Só cresce;
--   - clipping.e_curador()        verdadeiro para o membro (saas.e_membro()) com e-mail ativo em clipping.curadores;
--   - clipping.tier_calculado(marca, veiculo, tier da matéria)  a regra das camadas, interna;
--   - clipping.tier_efetivo(materia)  o tier efetivo de uma matéria, o subtipo quando é 2 e a camada que decidiu
--                                  (materia, cliente, setor, veiculo; nulos quando nenhuma camada tem tier), como membro;
--   - clipping.definir_setor(nome), definir_setor_do_cliente(marca, setor), definir_tier_veiculo(veiculo, tier,
--     subtipo), definir_tier_setor(setor, veiculo, tier, subtipo, motivo) e definir_tier_cliente(marca, veiculo, tier,
--     subtipo, motivo): as rotas de escrita da régua, só para curador (senão 42501). tier nulo tira a exceção (ou o
--     padrão do veículo).
--
-- O subtipo: na camada que decide com tier 2 ele vem dela. Quando quem decide é a matéria (materias.tier = 2, sem
-- subtipo), ele vem só da camada logo abaixo, a que decidiria sem a matéria (cliente, senão setor, senão veículo): se
-- ela der tier 2, o subtipo dela; se der outro tier, ou se não houver camada, fica nulo (o painel mostra "sem
-- subtipo"). Decisão do Felipe na revisão da #152, 18/12/2026: "Só a camada logo abaixo".
--
-- O que não muda: clipping.listar_materias segue igual (mesmas colunas, tier e tier_padrao), e o app lê como hoje; a
-- tela passa a usar o tier efetivo no MOT-519. incluir_materia e corrigir_materia não mudam: o tier da matéria segue
-- como o formulário e a carga o gravam.
--
-- Quem lê e quem escreve, como no resto do esquema:
--   - anon: nada;
--   - authenticated: execute só em tier_efetivo e nas cinco definir_*, além das quatro rotas de antes; nenhum grant de
--     tabela nem de coluna. As políticas de select por saas.e_membro() nas tabelas novas não têm efeito sem grant;
--   - service_role (as cargas, com a chave secreta; o MOT-517 carrega a matriz): select, insert e update em setores;
--     nas exceções (tier_por_setor e tier_por_cliente), select, insert sem definido_por e update só de tier,
--     subtipo_tier2, motivo e definido_em: a chave da exceção (veículo, setor, cliente) não muda por update, para o
--     histórico não perder a exceção que some, e definido_por só a definir_* grava (com o auth.uid() do curador).
--     Update na coluna nova de veículos e de clientes pelos grants de tabela que já existem, e só select no histórico.
--     Nada em curadores. Nenhum delete: a exceção sai pela definir_* do curador;
--   - o histórico não aceita update nem delete de ninguém (gatilho), nem do dono.
-- Os esquemas banco_central, saas e geo não são tocados.
--
-- Aplicar só numa transação (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1): uma segunda aplicação para
-- no primeiro "add column", sem gravar nada. As tabelas novas têm RLS forçada sem política de escrita: quem aplica
-- (o dono das funções security definer) precisa de BYPASSRLS, e a trava abaixo confere isso antes de tudo. Em
-- 18/12/2026 o postgres de produção tinha BYPASSRLS [medido na revisão da #152].

do $conferir$
begin
  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then
    raise exception 'MOT-511: quem aplica (%) não tem BYPASSRLS; as funções da régua não conseguiriam escrever', current_user;
  end if;
end;
$conferir$;

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.veiculos: o subtipo do Tier 2
-- Os checks de subtipo são escritos sem nulo no meio: um check que dá nulo passa (tier 2 sem subtipo passaria).

alter table clipping.veiculos add column subtipo_tier2 text;
alter table clipping.veiculos
  add constraint veiculos_subtipo_tier2 check (
    (subtipo_tier2 is null and tier_padrao is distinct from 2)
    or (tier_padrao is not null and tier_padrao = 2 and subtipo_tier2 is not null
        and subtipo_tier2 in ('especializado', 'regional_premium')));
comment on column clipping.veiculos.subtipo_tier2 is
  'No veículo de tier_padrao 2, o subtipo: especializado (referência na editoria do cliente) ou regional_premium. Obrigatório no tier 2, nulo nos outros (D3, 18/12/2026).';

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.setores e o setor do cliente

create table clipping.setores (
  id            bigint generated always as identity primary key,
  nome          text not null,
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  constraint setores_nome check (nome = btrim(nome) and nome <> '' and length(nome) <= 120)
);
create unique index setores_nome_unico_sem_caixa on clipping.setores (lower(nome));

comment on table clipping.setores is
  'Um setor de cliente, para a exceção de tier por setor. O nome entra por dado (curador pela definir_setor, ou a carga), nunca pelo repositório.';

create trigger setores_atualizado_em before update on clipping.setores
  for each row execute function clipping.marcar_atualizado_em();

alter table clipping.clientes add column setor_id bigint references clipping.setores (id);
comment on column clipping.clientes.setor_id is
  'O setor do cliente (um por cliente, decisão de 18/12/2026). Nulo: a camada de setor não vale para ele.';

-- ---------------------------------------------------------------------------------------------------------------------
-- As exceções

create table clipping.tier_por_setor (
  setor_id      bigint not null references clipping.setores (id),
  veiculo_id    bigint not null references clipping.veiculos (id),
  tier          smallint not null,
  subtipo_tier2 text,
  motivo        text not null,
  definido_por  uuid,
  definido_em   timestamptz not null default now(),
  primary key (setor_id, veiculo_id),
  constraint tier_por_setor_tier check (tier between 1 and 3),
  constraint tier_por_setor_subtipo check (
    (subtipo_tier2 is null and tier <> 2)
    or (tier = 2 and subtipo_tier2 is not null and subtipo_tier2 in ('especializado', 'regional_premium'))),
  constraint tier_por_setor_motivo check (btrim(motivo) <> '' and length(motivo) <= 500)
);
create index tier_por_setor_veiculo on clipping.tier_por_setor (veiculo_id);

comment on table clipping.tier_por_setor is
  'A exceção de tier de um veículo para os clientes de um setor. Vence o padrão do veículo e perde para a exceção do cliente e para o tier gravado na matéria. definido_por é o auth.uid() de quem definiu (nulo na chave secreta).';

create table clipping.tier_por_cliente (
  marca         text not null references clipping.clientes (marca),
  veiculo_id    bigint not null references clipping.veiculos (id),
  tier          smallint not null,
  subtipo_tier2 text,
  motivo        text not null,
  definido_por  uuid,
  definido_em   timestamptz not null default now(),
  primary key (marca, veiculo_id),
  constraint tier_por_cliente_tier check (tier between 1 and 3),
  constraint tier_por_cliente_subtipo check (
    (subtipo_tier2 is null and tier <> 2)
    or (tier = 2 and subtipo_tier2 is not null and subtipo_tier2 in ('especializado', 'regional_premium'))),
  constraint tier_por_cliente_motivo check (btrim(motivo) <> '' and length(motivo) <= 500)
);
create index tier_por_cliente_veiculo on clipping.tier_por_cliente (veiculo_id);

comment on table clipping.tier_por_cliente is
  'A exceção de tier de um veículo para um cliente. Vence a exceção do setor e o padrão do veículo; perde só para o tier gravado na matéria. definido_por é o auth.uid() de quem definiu (nulo na chave secreta).';

-- ---------------------------------------------------------------------------------------------------------------------
-- Os curadores

create table clipping.curadores (
  email      text primary key,
  ativo      boolean not null default true,
  desde      timestamptz not null default now(),
  observacao text,
  constraint curadores_email check (email = lower(btrim(email)) and email ~ '^[a-z0-9._%+-]+@motim\.cc$'),
  constraint curadores_observacao check (length(observacao) <= 300)
);

comment on table clipping.curadores is
  'Os e-mails que podem mudar a régua de tier (D4, 18/12/2026: a coordenação que aprova e mantém a régua). Entram por dado, como dono do banco, nunca pelo repositório. Para tirar alguém: ativo = false.';

-- ---------------------------------------------------------------------------------------------------------------------
-- O histórico da régua

create table clipping.tier_historico (
  id             bigint generated always as identity primary key,
  mudado_em      timestamptz not null default now(),
  mudado_por     uuid,
  origem         text not null,
  camada         text not null,
  veiculo_id     bigint,
  setor_id       bigint,
  setor_antes_id bigint,
  marca          text,
  tier_antes     smallint,
  subtipo_antes  text,
  tier_depois    smallint,
  subtipo_depois text,
  motivo         text,
  constraint tier_historico_origem check (origem in ('app', 'direto')),
  constraint tier_historico_camada check (camada in ('veiculo', 'setor', 'cliente', 'setor_do_cliente'))
);
create index tier_historico_veiculo on clipping.tier_historico (veiculo_id, mudado_em desc);

comment on table clipping.tier_historico is
  'Uma linha por mudança da régua de tier, gravada por gatilho: o padrão do veículo (camada veiculo), a exceção de um setor (setor) ou de um cliente (cliente), e o setor de um cliente (setor_do_cliente; setor_antes_id é o de antes e setor_id o novo). O delete de um veículo com tier padrão também entra (tier_depois nulo). mudado_por é o auth.uid() (nulo na chave secreta); origem "app" quando há conta logada (só as definir_* escrevem com ela), "direto" na carga. Sem chave estrangeira: o histórico sobrevive ao que descreve. Só cresce: update e delete são recusados.';

-- quem escreve: o gatilho, como dono (security definer). Ninguém executa direto.
create function clipping.gravar_tier_historico() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_por uuid := auth.uid();
  v_origem text := case when auth.uid() is not null then 'app' else 'direto' end;
begin
  if tg_table_name = 'veiculos' then
    if tg_op = 'DELETE' then
      if old.tier_padrao is null then
        return null;
      end if;
      insert into clipping.tier_historico (mudado_por, origem, camada, veiculo_id, tier_antes, subtipo_antes)
        values (v_por, v_origem, 'veiculo', old.id, old.tier_padrao, old.subtipo_tier2);
      return null;
    end if;
    if tg_op = 'INSERT' and new.tier_padrao is null then
      return null;
    end if;
    if tg_op = 'UPDATE' and new.tier_padrao is not distinct from old.tier_padrao
       and new.subtipo_tier2 is not distinct from old.subtipo_tier2 then
      return null;
    end if;
    insert into clipping.tier_historico (mudado_por, origem, camada, veiculo_id, tier_antes, subtipo_antes, tier_depois,
                                         subtipo_depois)
      values (v_por, v_origem, 'veiculo', new.id,
              case when tg_op = 'UPDATE' then old.tier_padrao end, case when tg_op = 'UPDATE' then old.subtipo_tier2 end,
              new.tier_padrao, new.subtipo_tier2);
  elsif tg_table_name = 'clientes' then
    if tg_op = 'UPDATE' and new.setor_id is not distinct from old.setor_id then
      return null;
    end if;
    if tg_op = 'INSERT' and new.setor_id is null then
      return null;
    end if;
    insert into clipping.tier_historico (mudado_por, origem, camada, marca, setor_antes_id, setor_id)
      values (v_por, v_origem, 'setor_do_cliente', new.marca, case when tg_op = 'UPDATE' then old.setor_id end,
              new.setor_id);
  elsif tg_table_name = 'tier_por_setor' then
    insert into clipping.tier_historico (mudado_por, origem, camada, veiculo_id, setor_id, tier_antes, subtipo_antes,
                                         tier_depois, subtipo_depois, motivo)
      values (v_por, v_origem, 'setor',
              case when tg_op = 'DELETE' then old.veiculo_id else new.veiculo_id end,
              case when tg_op = 'DELETE' then old.setor_id else new.setor_id end,
              case when tg_op <> 'INSERT' then old.tier end, case when tg_op <> 'INSERT' then old.subtipo_tier2 end,
              case when tg_op <> 'DELETE' then new.tier end, case when tg_op <> 'DELETE' then new.subtipo_tier2 end,
              case when tg_op = 'DELETE' then old.motivo else new.motivo end);
  elsif tg_table_name = 'tier_por_cliente' then
    insert into clipping.tier_historico (mudado_por, origem, camada, veiculo_id, marca, tier_antes, subtipo_antes,
                                         tier_depois, subtipo_depois, motivo)
      values (v_por, v_origem, 'cliente',
              case when tg_op = 'DELETE' then old.veiculo_id else new.veiculo_id end,
              case when tg_op = 'DELETE' then old.marca else new.marca end,
              case when tg_op <> 'INSERT' then old.tier end, case when tg_op <> 'INSERT' then old.subtipo_tier2 end,
              case when tg_op <> 'DELETE' then new.tier end, case when tg_op <> 'DELETE' then new.subtipo_tier2 end,
              case when tg_op = 'DELETE' then old.motivo else new.motivo end);
  end if;
  return null;
end;
$$;

revoke all on function clipping.gravar_tier_historico() from public, anon, authenticated, service_role;

create trigger veiculos_tier_historico after insert or update of tier_padrao, subtipo_tier2 or delete on clipping.veiculos
  for each row execute function clipping.gravar_tier_historico();
create trigger clientes_setor_historico after insert or update of setor_id on clipping.clientes
  for each row execute function clipping.gravar_tier_historico();
create trigger tier_por_setor_historico after insert or update or delete on clipping.tier_por_setor
  for each row execute function clipping.gravar_tier_historico();
create trigger tier_por_cliente_historico after insert or update or delete on clipping.tier_por_cliente
  for each row execute function clipping.gravar_tier_historico();

create function clipping.historico_so_cresce() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'o histórico da régua de tier só cresce' using errcode = '42501';
end;
$$;

revoke all on function clipping.historico_so_cresce() from public, anon, authenticated, service_role;

create trigger tier_historico_so_cresce before update or delete on clipping.tier_historico
  for each row execute function clipping.historico_so_cresce();
create trigger tier_historico_sem_truncate before truncate on clipping.tier_historico
  for each statement execute function clipping.historico_so_cresce();

-- ---------------------------------------------------------------------------------------------------------------------
-- Acesso às tabelas novas: RLS ligada e forçada, nenhum grant a anon nem a authenticated, service_role sem delete.

alter table clipping.setores enable row level security;
alter table clipping.setores force row level security;
alter table clipping.tier_por_setor enable row level security;
alter table clipping.tier_por_setor force row level security;
alter table clipping.tier_por_cliente enable row level security;
alter table clipping.tier_por_cliente force row level security;
alter table clipping.curadores enable row level security;
alter table clipping.curadores force row level security;
alter table clipping.tier_historico enable row level security;
alter table clipping.tier_historico force row level security;

revoke all on table clipping.setores, clipping.tier_por_setor, clipping.tier_por_cliente, clipping.curadores,
  clipping.tier_historico from public, anon, authenticated, service_role;
revoke all on sequence clipping.setores_id_seq, clipping.tier_historico_id_seq from public, anon, authenticated, service_role;

grant select, insert, update on table clipping.setores to service_role;
grant select on table clipping.tier_por_setor, clipping.tier_por_cliente to service_role;
grant insert (setor_id, veiculo_id, tier, subtipo_tier2, motivo, definido_em) on clipping.tier_por_setor to service_role;
grant insert (marca, veiculo_id, tier, subtipo_tier2, motivo, definido_em) on clipping.tier_por_cliente to service_role;
grant update (tier, subtipo_tier2, motivo, definido_em) on clipping.tier_por_setor, clipping.tier_por_cliente to service_role;
grant select on table clipping.tier_historico to service_role;

create policy setores_leitura_membro on clipping.setores for select to authenticated using ((select saas.e_membro()));
create policy tier_por_setor_leitura_membro on clipping.tier_por_setor
  for select to authenticated using ((select saas.e_membro()));
create policy tier_por_cliente_leitura_membro on clipping.tier_por_cliente
  for select to authenticated using ((select saas.e_membro()));
create policy tier_historico_leitura_membro on clipping.tier_historico
  for select to authenticated using ((select saas.e_membro()));
-- curadores: nenhuma política. Com RLS forçada, só o dono (bypassrls) lê; a e_curador() roda como dono.

-- ---------------------------------------------------------------------------------------------------------------------
-- clipping.e_curador()

create function clipping.e_curador() returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select saas.e_membro())
     and exists (
       select 1
       from auth.users u
       join clipping.curadores c on c.email = lower(u.email)
       where u.id = auth.uid()
         and c.ativo
     );
$$;

comment on function clipping.e_curador() is
  'Verdadeiro para o membro (saas.e_membro) cujo e-mail está ativo em clipping.curadores. Guarda das rotas que mudam a régua de tier. Interna.';

revoke all on function clipping.e_curador() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------------
-- A regra das camadas

-- Interna: tier_efetivo chama (e o MOT-519, na leitura do mês). Roda com o papel de quem chama (security invoker).
create function clipping.tier_calculado(p_marca text, p_veiculo_id bigint, p_tier_materia smallint)
returns table (tier smallint, subtipo_tier2 text, camada text)
language sql
stable
security invoker
set search_path = ''
as $$
  with camadas as (
    select 1 as ordem, 'materia'::text as camada, p_tier_materia as tier, null::text as subtipo
     where p_tier_materia is not null
    union all
    select 2, 'cliente', tc.tier, tc.subtipo_tier2
      from clipping.tier_por_cliente tc
     where tc.marca = p_marca and tc.veiculo_id = p_veiculo_id
    union all
    select 3, 'setor', ts.tier, ts.subtipo_tier2
      from clipping.clientes c
      join clipping.tier_por_setor ts on ts.setor_id = c.setor_id and ts.veiculo_id = p_veiculo_id
     where c.marca = p_marca
    union all
    select 4, 'veiculo', v.tier_padrao, v.subtipo_tier2
      from clipping.veiculos v
     where v.id = p_veiculo_id and v.tier_padrao is not null
  ),
  decide as (
    select * from camadas order by ordem limit 1
  )
  select d.tier,
         case when d.tier = 2 then coalesce(
           d.subtipo,
           -- só a camada logo abaixo da matéria; os checks garantem subtipo só no tier 2, então outro tier dá nulo
           case when d.camada = 'materia' then (select c2.subtipo from camadas c2 where c2.ordem > 1 order by c2.ordem limit 1) end)
         end,
         d.camada
    from (select 1) um
    left join decide d on true;
$$;

comment on function clipping.tier_calculado(text, bigint, smallint) is
  'A regra das camadas (MOT-511): o tier da matéria, senão a exceção do cliente, senão a do setor do cliente, senão o padrão do veículo. Devolve uma linha: o tier, o subtipo quando o tier é 2 (o da camada que decidiu; se a matéria decidiu, o da camada logo abaixo dela, nulo se essa não der 2) e a camada (materia, cliente, setor, veiculo). Tudo nulo quando nenhuma camada tem tier. Interna.';

revoke all on function clipping.tier_calculado(text, bigint, smallint) from public, anon, authenticated, service_role;

create function clipping.tier_efetivo(p_materia_id bigint)
returns table (tier smallint, subtipo_tier2 text, camada text)
language sql
stable
security definer
set search_path = ''
as $$
  select t.tier, t.subtipo_tier2, t.camada
    from clipping.materias m
    cross join lateral clipping.tier_calculado(m.marca, m.veiculo_id, m.tier) t
   where (select saas.e_membro())
     and m.id = p_materia_id
     and m.excluida_em is null;
$$;

comment on function clipping.tier_efetivo(bigint) is
  'O tier efetivo de uma matéria não excluída, o subtipo do Tier 2 e a camada que decidiu (materia, cliente, setor ou veiculo; nulos quando nenhuma camada tem tier), pela regra de clipping.tier_calculado. Zero linhas para quem não é membro e para matéria inexistente ou excluída.';

revoke all on function clipping.tier_efetivo(bigint) from public, anon, service_role;
grant execute on function clipping.tier_efetivo(bigint) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- As rotas de escrita da régua (só curador)

create function clipping.definir_setor(p_nome text) returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_nome text := btrim(coalesce(p_nome, ''));
  v_id bigint;
begin
  if not (select clipping.e_curador()) then
    raise exception 'só curador muda a régua de tier' using errcode = '42501';
  end if;
  insert into clipping.setores (nome) values (v_nome)
    on conflict ((lower(nome))) do nothing
    returning id into v_id;
  if v_id is null then
    select s.id into v_id from clipping.setores s where lower(s.nome) = lower(v_nome);
  end if;
  return v_id;
end;
$$;

comment on function clipping.definir_setor(text) is
  'Cria um setor, ou devolve o de mesmo nome sem diferenciar maiúscula, como curador (senão 42501). Nome vazio ou longo: 23514. Devolve o id.';

create function clipping.definir_setor_do_cliente(p_marca text, p_setor_id bigint) returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select clipping.e_curador()) then
    raise exception 'só curador muda a régua de tier' using errcode = '42501';
  end if;
  update clipping.clientes set setor_id = p_setor_id where marca = p_marca;
  if not found then
    raise exception 'cliente inexistente' using errcode = 'P0002';
  end if;
end;
$$;

comment on function clipping.definir_setor_do_cliente(text, bigint) is
  'Põe o cliente num setor (nulo tira), como curador (senão 42501). Cliente inexistente: P0002; setor inexistente: 23503. Fica no histórico.';

create function clipping.definir_tier_veiculo(p_veiculo_id bigint, p_tier smallint, p_subtipo_tier2 text default null)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select clipping.e_curador()) then
    raise exception 'só curador muda a régua de tier' using errcode = '42501';
  end if;
  update clipping.veiculos set tier_padrao = p_tier, subtipo_tier2 = p_subtipo_tier2 where id = p_veiculo_id;
  if not found then
    raise exception 'veículo inexistente' using errcode = 'P0002';
  end if;
end;
$$;

comment on function clipping.definir_tier_veiculo(bigint, smallint, text) is
  'Define o tier padrão do veículo e o subtipo (obrigatório no 2, nulo nos outros: senão 23514), como curador (senão 42501). tier nulo tira o padrão. Veículo inexistente: P0002. Fica no histórico.';

create function clipping.definir_tier_setor(
  p_setor_id bigint, p_veiculo_id bigint, p_tier smallint, p_subtipo_tier2 text default null, p_motivo text default null)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select clipping.e_curador()) then
    raise exception 'só curador muda a régua de tier' using errcode = '42501';
  end if;
  if p_tier is null then
    delete from clipping.tier_por_setor where setor_id = p_setor_id and veiculo_id = p_veiculo_id;
    return;
  end if;
  insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, subtipo_tier2, motivo, definido_por)
    values (p_setor_id, p_veiculo_id, p_tier, p_subtipo_tier2, btrim(p_motivo), auth.uid())
    on conflict (setor_id, veiculo_id) do update
      set tier = excluded.tier, subtipo_tier2 = excluded.subtipo_tier2, motivo = excluded.motivo,
          definido_por = excluded.definido_por, definido_em = now();
end;
$$;

comment on function clipping.definir_tier_setor(bigint, bigint, smallint, text, text) is
  'Cria ou troca a exceção de tier de um veículo num setor, com motivo, como curador (senão 42501). tier nulo tira a exceção. Setor ou veículo inexistente: 23503; subtipo fora da regra, tier fora de 1 a 3 ou motivo vazio: 23514 (ou 23502 com motivo nulo). Fica no histórico.';

create function clipping.definir_tier_cliente(
  p_marca text, p_veiculo_id bigint, p_tier smallint, p_subtipo_tier2 text default null, p_motivo text default null)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not (select clipping.e_curador()) then
    raise exception 'só curador muda a régua de tier' using errcode = '42501';
  end if;
  if p_tier is null then
    delete from clipping.tier_por_cliente where marca = p_marca and veiculo_id = p_veiculo_id;
    return;
  end if;
  insert into clipping.tier_por_cliente (marca, veiculo_id, tier, subtipo_tier2, motivo, definido_por)
    values (p_marca, p_veiculo_id, p_tier, p_subtipo_tier2, btrim(p_motivo), auth.uid())
    on conflict (marca, veiculo_id) do update
      set tier = excluded.tier, subtipo_tier2 = excluded.subtipo_tier2, motivo = excluded.motivo,
          definido_por = excluded.definido_por, definido_em = now();
end;
$$;

comment on function clipping.definir_tier_cliente(text, bigint, smallint, text, text) is
  'Cria ou troca a exceção de tier de um veículo num cliente, com motivo, como curador (senão 42501). tier nulo tira a exceção. Cliente ou veículo inexistente: 23503; subtipo fora da regra, tier fora de 1 a 3 ou motivo vazio: 23514 (ou 23502 com motivo nulo). Fica no histórico.';

revoke all on function clipping.definir_setor(text) from public, anon, service_role;
revoke all on function clipping.definir_setor_do_cliente(text, bigint) from public, anon, service_role;
revoke all on function clipping.definir_tier_veiculo(bigint, smallint, text) from public, anon, service_role;
revoke all on function clipping.definir_tier_setor(bigint, bigint, smallint, text, text) from public, anon, service_role;
revoke all on function clipping.definir_tier_cliente(text, bigint, smallint, text, text) from public, anon, service_role;
grant execute on function clipping.definir_setor(text) to authenticated;
grant execute on function clipping.definir_setor_do_cliente(text, bigint) to authenticated;
grant execute on function clipping.definir_tier_veiculo(bigint, smallint, text) to authenticated;
grant execute on function clipping.definir_tier_setor(bigint, bigint, smallint, text, text) to authenticated;
grant execute on function clipping.definir_tier_cliente(text, bigint, smallint, text, text) to authenticated;

-- Toda função nova deste esquema leva "revoke all ... from public, anon" e só o grant que precisa; as internas e as de
-- escrita, também da service_role (a chave secreta não tem "sub": e_curador() daria falso e elas recusariam; a carga
-- grava nas tabelas direto, e o gatilho registra no histórico com origem "direto"). O ensaio
-- (banco_central/testes/saas_clipping/4_tier_em_camadas.sql) confere a lista de funções e de grants, a RLS, os checks,
-- a regra das camadas, o histórico e a escrita como curador, como membro que não é curador e como não membro.
