-- Ensaio da migração saas_clipping_4_tier_em_camadas (MOT-511): o tier em camadas (matéria, cliente, setor, veículo),
-- o subtipo do Tier 2, os curadores, o histórico da régua e quem lê e quem escreve.
-- Roda num banco com a saas_geo_1 a saas_geo_4 e a saas_clipping_1 a saas_clipping_4, com ou sem a 5, a 6, a 7, a 8 e a 9 (o c2 e
-- o c4 somam só o que cada uma cria), numa chamada só (o run_local.sh faz isso); o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas
-- teste-clip4*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000e...., clientes "teste-clip4-*",
-- setores "Setor de teste 4 ..." e veículos "Veículo de teste 4 ...".
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência de clipping (as novas incluídas)
--   c2 authenticated executa exatamente as 4 rotas de antes, tier_efetivo e as 5 definir_* (e as da 5, da 6, da 7 e da 8, se aplicadas); anon e public nenhuma
--      função de clipping; service_role nenhuma das novas
--   c3 tier_efetivo e e_curador security definer stable; definir_* security definer volatile; todas com search_path
--      vazio e dono com bypassrls; tier_calculado security invoker stable com search_path vazio
--   c4 RLS ligada e forçada nas 9 tabelas (mais 3 da 5 e 1 da 6); as 4 políticas novas só de select, só para authenticated, por
--      saas.e_membro(); curadores sem política; service_role com select, insert e update (e só isso) em setores; nas
--      exceções, select, insert sem definido_por e update só de tier, subtipo, motivo e definido_em; só select no
--      histórico e nada em curadores
--   c5 a regra das camadas: veículo, setor, cliente e matéria, cada um decidindo; o subtipo da camada que decide, e o
--      da primeira camada abaixo com tier 2 quando a matéria decide; tudo nulo sem tier; cliente sem setor não usa a
--      camada de setor; o critério do card (exceção do cliente devolve o tier dela e a camada "cliente"); a matéria 2
--      sobre um cliente 3 fica sem subtipo, mesmo com o veículo 2 ("Só a camada logo abaixo")
--   c6 tier_efetivo: membro lê uma linha; não membro e matéria excluída ou inexistente, zero linhas; anon não executa
--   c7 curador: definir_setor (o mesmo setor em outra caixa devolve o mesmo id), definir_setor_do_cliente,
--      definir_tier_veiculo (também a troca só do subtipo), definir_tier_setor e definir_tier_cliente gravam, com
--      definido_por; tier nulo tira a exceção; o curador cujo e-mail no auth.users tem maiúscula também muda a régua
--   c8 membro que não é curador, curador inativo, conta de outro domínio e conta por senha nova recebem 42501 nas 5
--      definir_*; nada foi gravado
--   c9 a entrada fora da regra é recusada: tier 2 sem subtipo, subtipo fora do tier 2, subtipo inventado, tier 4,
--      motivo vazio (23514) ou nulo (23502), setor e veículo inexistentes (23503 / P0002), setor vazio, curador de outro
--      domínio, setor repetido em outra caixa
--   c10 o histórico: cada mudança da régua (padrão do veículo, troca só do subtipo, exceção de setor e de cliente,
--      inclusão, troca e tirada, setor do cliente com o de antes, veículo apagado) vira uma linha com antes, depois,
--      motivo, quem e origem; mudança sem efeito não vira linha; o histórico recusa update, delete e truncate, mesmo do
--      dono
--   c11 service_role grava setor e exceção direto na tabela (o histórico registra origem "direto" e quem nulo, também
--      na troca só do subtipo do veículo), troca tier e motivo da exceção mas não a chave nem definido_por (42501), não
--      apaga exceção, não lê curadores, não grava no histórico e não executa as definir_* nem tier_efetivo
--   c12 o que não muda: listar_materias com as mesmas colunas de antes, e a matéria lançada pelo app segue com o tier do
--      formulário
-- As definir_* devolvem void: o ::text dá '' (vazio), não nulo.
create function pg_temp.um(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare
  v text;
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

do $t$
declare
  r jsonb := '{}'::jsonb;
  u_cur    uuid := '00000000-0000-4000-8000-0000000e0001';  -- curador ativo
  u_membro uuid := '00000000-0000-4000-8000-0000000e0002';  -- membro, não curador
  u_inat   uuid := '00000000-0000-4000-8000-0000000e0003';  -- curador inativo
  u_fora   uuid := '00000000-0000-4000-8000-0000000e0004';  -- Google de outro domínio, na lista de curadores? não pode
  u_senha  uuid := '00000000-0000-4000-8000-0000000e0005';  -- conta por senha nova de @motim.cc, na lista de curadores
  u_maiusc uuid := '00000000-0000-4000-8000-0000000e0006';  -- curador cujo e-mail no auth.users tem maiúscula
  v_reg bigint; v_esp bigint; v_sem bigint; v_t1 bigint;
  s_a bigint; s_b bigint;
  m_a bigint; m_b bigint; m_c bigint; m_d bigint; m_e bigint; m_f bigint; m_g bigint; m_exc bigint;
  n int; falhas text; t text; x text; papel text; antes int;
begin
  -- dados de teste, como dono
  insert into clipping.veiculos (nome, tier_padrao, subtipo_tier2) values ('Veículo de teste 4 regional', 2, 'regional_premium')
    returning id into v_reg;
  insert into clipping.veiculos (nome, tier_padrao, subtipo_tier2) values ('Veículo de teste 4 especializado', 2, 'especializado')
    returning id into v_esp;
  insert into clipping.veiculos (nome) values ('Veículo de teste 4 sem tier') returning id into v_sem;
  insert into clipping.veiculos (nome, tier_padrao) values ('Veículo de teste 4 tier 1', 1) returning id into v_t1;
  insert into clipping.setores (nome) values ('Setor de teste 4 A') returning id into s_a;
  insert into clipping.setores (nome) values ('Setor de teste 4 B') returning id into s_b;
  insert into clipping.clientes (marca, nome, setor_id) values
    ('teste-clip4-a', 'Teste clip4 A', s_a),   -- no setor A
    ('teste-clip4-b', 'Teste clip4 B', null),  -- sem setor
    ('teste-clip4-c', 'Teste clip4 C', s_a);   -- no setor A, com exceção própria
  insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, motivo) values (s_a, v_reg, 1, 'topo do setor A');
  -- uma exceção de setor no setor B: o cliente B não está nele e não pode pegá-la
  insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, motivo) values (s_b, v_reg, 3, 'só para o setor B');
  insert into clipping.tier_por_cliente (marca, veiculo_id, tier, motivo) values ('teste-clip4-c', v_reg, 3, 'pedido do contrato');
  insert into clipping.tier_por_cliente (marca, veiculo_id, tier, subtipo_tier2, motivo)
    values ('teste-clip4-a', v_t1, 2, 'especializado', 'no setor do cliente é especializado');

  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem, tier)
  values
    ('teste-clip4-a', v_reg, 'https://exemplo4.test/a', 'https://exemplo4.test/a', 'A', '2026-12-01', 'materia', 'ensaio', null),
    ('teste-clip4-b', v_reg, 'https://exemplo4.test/b', 'https://exemplo4.test/b', 'B', '2026-12-01', 'materia', 'ensaio', null),
    ('teste-clip4-c', v_reg, 'https://exemplo4.test/c', 'https://exemplo4.test/c', 'C', '2026-12-01', 'materia', 'ensaio', null),
    ('teste-clip4-b', v_reg, 'https://exemplo4.test/d', 'https://exemplo4.test/d', 'D', '2026-12-01', 'materia', 'ensaio', 2),
    ('teste-clip4-b', v_sem, 'https://exemplo4.test/e', 'https://exemplo4.test/e', 'E', '2026-12-01', 'materia', 'ensaio', null),
    ('teste-clip4-b', v_t1,  'https://exemplo4.test/f', 'https://exemplo4.test/f', 'F', '2026-12-01', 'materia', 'ensaio', 2),
    ('teste-clip4-a', v_t1,  'https://exemplo4.test/g', 'https://exemplo4.test/g', 'G', '2026-12-01', 'materia', 'ensaio', null);
  select id into m_a from clipping.materias where url_canonica = 'https://exemplo4.test/a';
  select id into m_b from clipping.materias where url_canonica = 'https://exemplo4.test/b';
  select id into m_c from clipping.materias where url_canonica = 'https://exemplo4.test/c';
  select id into m_d from clipping.materias where url_canonica = 'https://exemplo4.test/d';
  select id into m_e from clipping.materias where url_canonica = 'https://exemplo4.test/e';
  select id into m_f from clipping.materias where url_canonica = 'https://exemplo4.test/f';
  select id into m_g from clipping.materias where url_canonica = 'https://exemplo4.test/g';
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem,
                                 excluida_em, motivo_exclusao)
    values ('teste-clip4-a', v_reg, 'https://exemplo4.test/x', 'https://exemplo4.test/x', 'X', '2026-12-01', 'materia',
            'ensaio', now(), 'repetida')
    returning id into m_exc;

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_cur,    'teste-clip4@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_membro, 'teste-clip4-membro@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_inat,   'teste-clip4-inativo@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-clip4@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-clip4-senha@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_maiusc, 'Teste-Clip4-Maiusc@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_cur, 'google', 'teste-e-1',
     '{"email": "teste-clip4@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_membro, 'google', 'teste-e-2',
     '{"email": "teste-clip4-membro@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_inat, 'google', 'teste-e-3',
     '{"email": "teste-clip4-inativo@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-e-4',
     '{"email": "teste-clip4@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-e-5',
     '{"email": "teste-clip4-senha@motim.cc", "email_verified": true}', now(), now()),
    (gen_random_uuid(), u_maiusc, 'google', 'teste-e-6',
     '{"email": "Teste-Clip4-Maiusc@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  insert into clipping.curadores (email, ativo) values
    ('teste-clip4@motim.cc', true), ('teste-clip4-inativo@motim.cc', false), ('teste-clip4-senha@motim.cc', true),
    ('teste-clip4-maiusc@motim.cc', true);

  -- c1: nenhum privilégio para anon e authenticated
  r := r || jsonb_build_object('c1', case when not exists (
      select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
      cross join (values ('anon'), ('authenticated')) papel(nome)
      where ns.nspname = 'clipping'
        and ((c.relkind in ('r', 'v', 'm', 'p')
              and (has_any_column_privilege(papel.nome, c.oid, 'select') or has_any_column_privilege(papel.nome, c.oid, 'insert')
                   or has_any_column_privilege(papel.nome, c.oid, 'update') or has_any_column_privilege(papel.nome, c.oid, 'references')
                   or has_table_privilege(papel.nome, c.oid, 'delete') or has_table_privilege(papel.nome, c.oid, 'truncate')
                   or has_table_privilege(papel.nome, c.oid, 'trigger')))
          or (c.relkind = 'S'
              and (has_sequence_privilege(papel.nome, c.oid, 'usage') or has_sequence_privilege(papel.nome, c.oid, 'select')
                   or has_sequence_privilege(papel.nome, c.oid, 'update')))))
    then 'ok' else 'FALHOU' end);

  -- c2: a lista de funções
  declare
    v_funcoes text[]; v_esperadas text[]; n_anon int; n_public int; n_servico int;
  begin
    select coalesce(array_agg(p.proname::text order by p.proname collate "C"), '{}') into v_funcoes
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('authenticated', p.oid, 'execute');
    select count(*) into n_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('anon', p.oid, 'execute');
    select count(*) into n_public from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping' and has_function_privilege('public', p.oid, 'execute');
    select count(*) into n_servico from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
      where ns.nspname = 'clipping'
        and p.proname in ('e_curador', 'tier_calculado', 'tier_efetivo', 'definir_setor', 'definir_setor_do_cliente',
                          'definir_tier_veiculo', 'definir_tier_setor', 'definir_tier_cliente', 'gravar_tier_historico',
                          'historico_so_cresce')
        and has_function_privilege('service_role', p.oid, 'execute');
    select array_agg(f order by f collate "C") into v_esperadas from unnest(array['corrigir_materia', 'definir_setor', 'definir_setor_do_cliente', 'definir_tier_cliente',
                             'definir_tier_setor', 'definir_tier_veiculo', 'incluir_materia', 'listar_clientes',
                             'listar_materias', 'tier_efetivo']
        || case when to_regclass('clipping.porta_vozes') is not null then array['corrigir_pauta', 'corrigir_porta_voz', 'incluir_pauta', 'incluir_porta_voz', 'listar_participacoes', 'listar_pautas', 'listar_porta_vozes'] else '{}' end
        || case when to_regclass('clipping.veiculo_audiencia') is not null then array['listar_audiencias'] else '{}' end
        || case when to_regprocedure('clipping.corrigir_site_do_veiculo(text, text)') is not null then array['corrigir_site_do_veiculo'] else '{}' end
        || case when to_regprocedure('clipping.listar_tiers(text)') is not null then array['listar_tiers'] else '{}' end
        || case when to_regclass('clipping.metas') is not null then array['corrigir_ciclo', 'definir_ciclo', 'definir_meta', 'excluir_ciclo', 'listar_historico_de_metas', 'listar_metas'] else '{}' end) f;
    r := r || jsonb_build_object('c2', case
      when v_funcoes = v_esperadas
           and n_anon = 0 and n_public = 0 and n_servico = 0 then 'ok'
      else format('FALHOU: authenticated=%s anon=%s public=%s service_role=%s', array_to_string(v_funcoes, ', '),
                  n_anon, n_public, n_servico) end);
  end;

  -- c3: modo das funções novas
  r := r || jsonb_build_object('c3', case when
      (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace join pg_roles o on o.oid = p.proowner
       where ns.nspname = 'clipping' and p.prosecdef and p.proconfig = array['search_path=""'] and o.rolbypassrls
         and ((p.proname in ('tier_efetivo', 'e_curador') and p.provolatile = 's')
              or (p.proname in ('definir_setor', 'definir_setor_do_cliente', 'definir_tier_veiculo', 'definir_tier_setor',
                                'definir_tier_cliente', 'gravar_tier_historico') and p.provolatile = 'v'))) = 8
      and (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'clipping' and p.proname = 'tier_calculado' and not p.prosecdef and p.provolatile = 's'
             and p.proconfig = array['search_path=""']) = 1
      and (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
           where ns.nspname = 'clipping' and p.proname = 'historico_so_cresce' and not p.prosecdef
             and p.proconfig = array['search_path=""']) = 1
    then 'ok' else 'FALHOU' end);

  -- c4: RLS, políticas, privilégios da service_role
  declare
    tem text; tab text; priv text; esperado text; falhou text := '';
    n_tabelas int := 9 + 3 * (to_regclass('clipping.porta_vozes') is not null)::int
                       + (to_regclass('clipping.veiculo_audiencia') is not null)::int
                       + 4 * (to_regclass('clipping.metas') is not null)::int;
  begin
    foreach tab in array array['setores', 'tier_por_setor', 'tier_por_cliente', 'tier_historico', 'curadores'] loop
      tem := '';
      foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
        if has_table_privilege('service_role', 'clipping.' || tab, priv) then
          tem := tem || case when tem = '' then '' else ',' end || priv;
        end if;
      end loop;
      esperado := case tab when 'tier_historico' then 'select' when 'curadores' then ''
                           when 'setores' then 'select,insert,update' else 'select' end;
      if tem <> esperado then
        falhou := falhou || format(' %s=%s;', tab, tem);
      end if;
    end loop;
    if (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
        where ns.nspname = 'clipping' and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity) <> n_tabelas
       or (select count(*) from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
           where ns.nspname = 'clipping' and c.relkind = 'r') <> n_tabelas then
      falhou := falhou || ' rls;';
    end if;
    if (select count(*) from pg_policies
        where schemaname = 'clipping' and tablename in ('setores', 'tier_por_setor', 'tier_por_cliente', 'tier_historico')
          and cmd = 'SELECT' and roles = '{authenticated}' and qual like '%saas.e_membro()%' and permissive = 'PERMISSIVE') <> 4
       or exists (select 1 from pg_policies where schemaname = 'clipping'
                  and tablename in ('setores', 'tier_por_setor', 'tier_por_cliente', 'tier_historico', 'curadores')
                  and (cmd <> 'SELECT' or roles <> '{authenticated}')) then
      falhou := falhou || ' políticas;';
    end if;
    -- nas exceções, update só de tier, subtipo, motivo e definido_em; insert de tudo menos definido_por
    declare
      col text; tem_upd text := ''; tem_ins text := '';
    begin
      foreach tab in array array['tier_por_setor', 'tier_por_cliente'] loop
        for col in select a.attname from pg_attribute a
                    where a.attrelid = ('clipping.' || tab)::regclass and a.attnum > 0 and not a.attisdropped
                    order by a.attname loop
          if has_column_privilege('service_role', 'clipping.' || tab, col, 'update') then
            tem_upd := tem_upd || tab || '.' || col || ',';
          end if;
          if not has_column_privilege('service_role', 'clipping.' || tab, col, 'insert') then
            tem_ins := tem_ins || tab || '.' || col || ',';
          end if;
        end loop;
      end loop;
      if tem_upd <> 'tier_por_setor.definido_em,tier_por_setor.motivo,tier_por_setor.subtipo_tier2,tier_por_setor.tier,'
                    'tier_por_cliente.definido_em,tier_por_cliente.motivo,tier_por_cliente.subtipo_tier2,tier_por_cliente.tier,'
         or tem_ins <> 'tier_por_setor.definido_por,tier_por_cliente.definido_por,' then
        falhou := falhou || format(' colunas: update=%s sem insert=%s;', tem_upd, tem_ins);
      end if;
    end;
    if has_any_column_privilege('service_role', 'clipping.veiculos', 'update') is not true
       or has_table_privilege('service_role', 'clipping.veiculos', 'delete') then
      falhou := falhou || ' veiculos;';
    end if;
    r := r || jsonb_build_object('c4', case when falhou = '' then 'ok' else 'FALHOU:' || falhou end);
  end;

  -- c5: a regra das camadas, lida pela tier_efetivo como membro (não curador)
  falhas := '';
  foreach x in array array[
      m_a || '|1||setor',                         -- setor A dá 1 por cima do padrão 2
      m_b || '|2|regional_premium|veiculo',      -- cliente B sem setor: o padrão do veículo (a exceção do setor B não vale)
      m_c || '|3||cliente',                       -- a exceção do cliente vence a do setor (o critério do card)
      m_d || '|2|regional_premium|materia',      -- a matéria vence; subtipo do veículo, que também dá 2
      m_e || '|||',                               -- nenhuma camada
      m_f || '|2||materia',                       -- a matéria dá 2 e nenhuma camada abaixo dá 2: sem subtipo
      m_g || '|2|especializado|cliente'] loop     -- exceção de cliente com tier 2 e subtipo próprio
    t := pg_temp.um(format(
      'select coalesce(tier::text, '''') || ''|'' || coalesce(subtipo_tier2, '''') || ''|'' || coalesce(camada, '''')'
      ' from clipping.tier_efetivo(%s)', split_part(x, '|', 1)), 'authenticated', u_membro);
    if t <> substr(x, length(split_part(x, '|', 1)) + 2) then
      falhas := falhas || format(' %s deu %s;', x, t);
    end if;
  end loop;
  -- a matéria decide e pega o subtipo da exceção de cliente (que vem antes do padrão do veículo)
  insert into clipping.tier_por_cliente (marca, veiculo_id, tier, subtipo_tier2, motivo)
    values ('teste-clip4-b', v_reg, 2, 'especializado', 'ensaio c5');
  t := (select coalesce(subtipo_tier2, '') || '|' || camada from clipping.tier_calculado('teste-clip4-b', v_reg, 2::smallint));
  if t <> 'especializado|materia' then
    falhas := falhas || ' subtipo da camada abaixo deu ' || t || ';';
  end if;
  -- só a camada logo abaixo (DECIDIDO na revisão da #152): matéria 2, cliente 3, veículo 2 regional_premium = sem subtipo
  update clipping.tier_por_cliente set tier = 3, subtipo_tier2 = null where marca = 'teste-clip4-b' and veiculo_id = v_reg;
  t := (select coalesce(tier::text, '') || '|' || coalesce(subtipo_tier2, '') || '|' || camada
          from clipping.tier_calculado('teste-clip4-b', v_reg, 2::smallint));
  if t <> '2||materia' then
    falhas := falhas || ' matéria 2 sobre cliente 3 e veículo 2 deu ' || t || ';';
  end if;
  delete from clipping.tier_por_cliente where marca = 'teste-clip4-b' and veiculo_id = v_reg;
  -- tier 1 e 3 nunca levam subtipo, nem quando uma camada abaixo é 2
  t := (select coalesce(subtipo_tier2, '<nulo>') || '|' || tier from clipping.tier_calculado('teste-clip4-b', v_reg, 1::smallint));
  if t <> '<nulo>|1' then
    falhas := falhas || ' tier 1 com subtipo: ' || t || ';';
  end if;
  -- sempre uma linha
  if (select count(*) from clipping.tier_calculado('teste-clip4-b', v_sem, null)) <> 1 then
    falhas := falhas || ' sem tier não deu uma linha;';
  end if;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6: tier_efetivo, quem lê
  falhas := '';
  t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_a), 'authenticated', u_membro);
  if t <> '1' then falhas := falhas || ' membro=' || t || ';'; end if;
  foreach x in array array[u_fora::text, u_senha::text] loop
    t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_a), 'authenticated', x::uuid);
    if t <> '0' then falhas := falhas || ' não membro ' || x || '=' || t || ';'; end if;
  end loop;
  t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_a), 'authenticated', null);
  if t <> '0' then falhas := falhas || ' sem conta=' || t || ';'; end if;
  t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_exc), 'authenticated', u_membro);
  if t <> '0' then falhas := falhas || ' excluída=' || t || ';'; end if;
  t := pg_temp.um('select count(*)::text from clipping.tier_efetivo(-1)', 'authenticated', u_membro);
  if t <> '0' then falhas := falhas || ' inexistente=' || t || ';'; end if;
  t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_a), 'anon', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' anon=' || t || ';'; end if;
  t := pg_temp.um('select count(*)::text from clipping.setores', 'authenticated', u_membro);
  if t <> 'ERRO 42501' then falhas := falhas || ' membro leu setores direto=' || t || ';'; end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7: o curador muda a régua
  falhas := '';
  declare
    s_novo text; s_mesmo text;
  begin
    s_novo := pg_temp.um('select clipping.definir_setor(''  Setor de teste 4 Novo  '')::text', 'authenticated', u_cur);
    s_mesmo := pg_temp.um('select clipping.definir_setor(''SETOR DE TESTE 4 NOVO'')::text', 'authenticated', u_cur);
    if s_novo !~ '^\d+$' or s_novo <> s_mesmo
       or (select nome from clipping.setores where id = s_novo::bigint) <> 'Setor de teste 4 Novo' then
      falhas := falhas || format(' definir_setor %s %s;', s_novo, s_mesmo);
    end if;
    t := pg_temp.um(format('select clipping.definir_setor_do_cliente(''teste-clip4-b'', %s)::text', s_novo), 'authenticated', u_cur);
    if t <> '' or (select setor_id from clipping.clientes where marca = 'teste-clip4-b') <> s_novo::bigint then
      falhas := falhas || ' setor do cliente ' || t || ';';
    end if;
    t := pg_temp.um(format('select clipping.definir_tier_veiculo(%s, 2::smallint, ''especializado'')::text', v_sem), 'authenticated', u_cur);
    if t <> '' or (select tier_padrao || subtipo_tier2 from clipping.veiculos where id = v_sem) <> '2especializado' then
      falhas := falhas || ' tier do veículo ' || t || ';';
    end if;
    -- a troca só do subtipo também é mudança da régua
    t := pg_temp.um(format('select clipping.definir_tier_veiculo(%s, 2::smallint, ''regional_premium'')::text', v_sem), 'authenticated', u_cur);
    if t <> '' or (select tier_padrao || subtipo_tier2 from clipping.veiculos where id = v_sem) <> '2regional_premium' then
      falhas := falhas || ' subtipo do veículo ' || t || ';';
    end if;
    t := pg_temp.um(format('select clipping.definir_tier_setor(%s, %s, 1::smallint, null, '' topo do setor novo '')::text',
                           s_novo, v_sem), 'authenticated', u_cur);
    if t <> '' or not exists (select 1 from clipping.tier_por_setor where setor_id = s_novo::bigint and veiculo_id = v_sem
                                    and tier = 1 and motivo = 'topo do setor novo' and definido_por = u_cur) then
      falhas := falhas || ' exceção de setor ' || t || ';';
    end if;
    -- a matéria E (cliente B, agora no setor novo) passa a ser decidida pelo setor
    t := pg_temp.um(format('select tier || camada from clipping.tier_efetivo(%s)', m_e), 'authenticated', u_cur);
    if t <> '1setor' then falhas := falhas || ' E depois do setor=' || t || ';'; end if;
    t := pg_temp.um(format('select clipping.definir_tier_cliente(''teste-clip4-b'', %s, 3::smallint, null, ''pedido'')::text', v_sem),
                    'authenticated', u_cur);
    t := t || pg_temp.um(format('select clipping.definir_tier_cliente(''teste-clip4-b'', %s, 2::smallint, ''regional_premium'', ''troca'')::text', v_sem),
                    'authenticated', u_cur);
    if t <> '' or not exists (select 1 from clipping.tier_por_cliente where marca = 'teste-clip4-b' and veiculo_id = v_sem
                                          and tier = 2 and subtipo_tier2 = 'regional_premium' and motivo = 'troca'
                                          and definido_por = u_cur) then
      falhas := falhas || ' exceção de cliente ' || t || ';';
    end if;
    t := pg_temp.um(format('select tier || subtipo_tier2 || camada from clipping.tier_efetivo(%s)', m_e), 'authenticated', u_cur);
    if t <> '2regional_premiumcliente' then falhas := falhas || ' E depois do cliente=' || t || ';'; end if;
    -- tier nulo tira as exceções e o padrão
    t := pg_temp.um(format('select clipping.definir_tier_cliente(''teste-clip4-b'', %s, null, null, null)::text', v_sem), 'authenticated', u_cur)
      || pg_temp.um(format('select clipping.definir_tier_setor(%s, %s, null)::text', s_novo, v_sem), 'authenticated', u_cur)
      || pg_temp.um(format('select clipping.definir_tier_veiculo(%s, null)::text', v_sem), 'authenticated', u_cur);
    if t <> ''
       or exists (select 1 from clipping.tier_por_cliente where marca = 'teste-clip4-b' and veiculo_id = v_sem)
       or exists (select 1 from clipping.tier_por_setor where veiculo_id = v_sem)
       or (select tier_padrao from clipping.veiculos where id = v_sem) is not null then
      falhas := falhas || ' tirar ' || t || ';';
    end if;
    t := pg_temp.um(format('select coalesce(tier::text, ''-'') || coalesce(camada, ''-'') from clipping.tier_efetivo(%s)', m_e),
                    'authenticated', u_cur);
    if t <> '--' then falhas := falhas || ' E depois de tirar=' || t || ';'; end if;
    t := pg_temp.um('select clipping.definir_setor_do_cliente(''teste-clip4-b'', null)::text', 'authenticated', u_cur);
    if t <> '' or (select setor_id from clipping.clientes where marca = 'teste-clip4-b') is not null then
      falhas := falhas || ' tirar setor do cliente ' || t || ';';
    end if;
    -- o curador cujo e-mail no auth.users tem maiúscula (a lista guarda em minúscula)
    t := pg_temp.um('select clipping.definir_setor(''Setor de teste 4 maiuscula'')::text', 'authenticated', u_maiusc);
    if t !~ '^\d+$' then
      falhas := falhas || ' curador com maiúscula=' || t || ';';
    end if;
  end;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8: quem não é curador
  falhas := '';
  select count(*) into antes from clipping.tier_historico;
  foreach x in array array[u_membro::text, u_inat::text, u_fora::text, u_senha::text, ''] loop
    foreach t in array array[
        'select clipping.definir_setor(''Setor de teste 4 intruso'')::text',
        'select clipping.definir_setor_do_cliente(''teste-clip4-b'', ' || s_b || ')::text',
        'select clipping.definir_tier_veiculo(' || v_sem || ', 1::smallint)::text',
        'select clipping.definir_tier_setor(' || s_b || ', ' || v_sem || ', 1::smallint, null, ''intruso'')::text',
        'select clipping.definir_tier_cliente(''teste-clip4-b'', ' || v_sem || ', 1::smallint, null, ''intruso'')::text'] loop
      papel := pg_temp.um(t, 'authenticated', nullif(x, '')::uuid);
      if papel <> 'ERRO 42501' then
        falhas := falhas || format(' %s em %s deu %s;', coalesce(nullif(x, ''), 'sem conta'), left(t, 45), papel);
      end if;
    end loop;
  end loop;
  if exists (select 1 from clipping.setores where nome like '%intruso%')
     or (select setor_id from clipping.clientes where marca = 'teste-clip4-b') is not null
     or (select tier_padrao from clipping.veiculos where id = v_sem) is not null
     or exists (select 1 from clipping.tier_por_setor where veiculo_id = v_sem)
     or exists (select 1 from clipping.tier_por_cliente where veiculo_id = v_sem)
     or (select count(*) from clipping.tier_historico) <> antes then
    falhas := falhas || ' algo foi gravado;';
  end if;
  r := r || jsonb_build_object('c8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9: a entrada fora da regra
  falhas := '';
  foreach x in array array[
      '23514|select clipping.definir_tier_veiculo(' || v_sem || ', 2::smallint)::text',
      '23514|select clipping.definir_tier_veiculo(' || v_sem || ', 1::smallint, ''especializado'')::text',
      '23514|select clipping.definir_tier_veiculo(' || v_sem || ', 2::smallint, ''nacional'')::text',
      '23514|select clipping.definir_tier_veiculo(' || v_sem || ', 4::smallint)::text',
      '23514|select clipping.definir_tier_veiculo(' || v_sem || ', null, ''especializado'')::text',
      'P0002|select clipping.definir_tier_veiculo(-1, 1::smallint)::text',
      '23514|select clipping.definir_tier_setor(' || s_b || ', ' || v_sem || ', 2::smallint, null, ''m'')::text',
      '23514|select clipping.definir_tier_setor(' || s_b || ', ' || v_sem || ', 3::smallint, ''especializado'', ''m'')::text',
      '23514|select clipping.definir_tier_setor(' || s_b || ', ' || v_sem || ', 1::smallint, null, ''   '')::text',
      '23502|select clipping.definir_tier_setor(' || s_b || ', ' || v_sem || ', 1::smallint, null, null)::text',
      '23503|select clipping.definir_tier_setor(-1, ' || v_sem || ', 1::smallint, null, ''m'')::text',
      '23503|select clipping.definir_tier_setor(' || s_b || ', -1, 1::smallint, null, ''m'')::text',
      '23514|select clipping.definir_tier_cliente(''teste-clip4-b'', ' || v_sem || ', 2::smallint, null, ''m'')::text',
      '23514|select clipping.definir_tier_cliente(''teste-clip4-b'', ' || v_sem || ', 1::smallint, ''regional_premium'', ''m'')::text',
      '23514|select clipping.definir_tier_cliente(''teste-clip4-b'', ' || v_sem || ', 0::smallint, null, ''m'')::text',
      '23514|select clipping.definir_tier_cliente(''teste-clip4-b'', ' || v_sem || ', 1::smallint, null, '''')::text',
      '23503|select clipping.definir_tier_cliente(''teste-clip4-nao-existe'', ' || v_sem || ', 1::smallint, null, ''m'')::text',
      '23503|select clipping.definir_setor_do_cliente(''teste-clip4-b'', -1)::text',
      'P0002|select clipping.definir_setor_do_cliente(''teste-clip4-nao-existe'', ' || s_b || ')::text',
      '23514|select clipping.definir_setor(''   '')::text'] loop
    t := pg_temp.um(split_part(x, '|', 2), 'authenticated', u_cur);
    if t <> 'ERRO ' || split_part(x, '|', 1) then
      falhas := falhas || format(' [%s] deu %s;', left(split_part(x, '|', 2), 90), t);
    end if;
  end loop;
  -- direto na tabela, como dono
  begin
    insert into clipping.curadores (email) values ('alguem@outro.example');
    falhas := falhas || ' curador de outro domínio entrou;';
  exception when check_violation then null;
  end;
  begin
    insert into clipping.curadores (email) values ('Maiuscula@motim.cc');
    falhas := falhas || ' curador com maiúscula entrou;';
  exception when check_violation then null;
  end;
  begin
    insert into clipping.setores (nome) values ('setor de teste 4 a');
    falhas := falhas || ' setor repetido em outra caixa entrou;';
  exception when unique_violation then null;
  end;
  begin
    update clipping.veiculos set subtipo_tier2 = 'especializado' where id = v_t1;
    falhas := falhas || ' subtipo no tier 1 do veículo entrou;';
  exception when check_violation then null;
  end;
  begin
    update clipping.veiculos set subtipo_tier2 = null where id = v_reg;
    falhas := falhas || ' tier 2 do veículo sem subtipo entrou;';
  exception when check_violation then null;
  end;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10: o histórico
  falhas := '';
  declare
    h text;
  begin
    -- as linhas do c7, na ordem, pelo curador e pelo app
    select string_agg(format('%s:%s>%s:%s>%s:%s', camada, coalesce(tier_antes::text, '-'), coalesce(tier_depois::text, '-'),
                             coalesce(subtipo_antes, '-'), coalesce(subtipo_depois, '-'), coalesce(motivo, '-')), ' ' order by id)
      into h
      from clipping.tier_historico where mudado_por = u_cur and origem = 'app';
    if h is distinct from
       'setor_do_cliente:->-:->-:- veiculo:->2:->especializado:- veiculo:2>2:especializado>regional_premium:- '
       'setor:->1:->-:topo do setor novo cliente:->3:->-:pedido '
       'cliente:3>2:->regional_premium:troca cliente:2>-:regional_premium>-:troca setor:1>-:->-:topo do setor novo '
       'veiculo:2>-:regional_premium>-:- setor_do_cliente:->-:->-:-' then
      falhas := falhas || ' linhas do curador: ' || coalesce(h, '<nenhuma>') || ';';
    end if;
    if exists (select 1 from clipping.tier_historico where mudado_por = u_cur
               and (mudado_em is null or (camada in ('cliente', 'setor_do_cliente') and marca is distinct from 'teste-clip4-b')
                    or (camada in ('veiculo', 'setor', 'cliente') and veiculo_id is distinct from v_sem))) then
      falhas := falhas || ' quem, quando ou o quê;';
    end if;
    -- o setor do cliente: o de antes e o novo
    if (select string_agg(coalesce(setor_antes_id::text, '-') || '>' || coalesce(setor_id::text, '-'), ' ' order by id)
          from clipping.tier_historico where mudado_por = u_cur and camada = 'setor_do_cliente')
       is distinct from (select '->' || s.id || ' ' || s.id || '>-' from clipping.setores s where s.nome = 'Setor de teste 4 Novo') then
      falhas := falhas || ' setor de antes;';
    end if;
    -- mudança sem efeito não vira linha
    select count(*) into antes from clipping.tier_historico;
    update clipping.veiculos set tier_padrao = 2, subtipo_tier2 = 'regional_premium' where id = v_reg;
    update clipping.veiculos set nome = 'Veículo de teste 4 regional ' where id = v_reg and false;
    update clipping.clientes set nome = 'Teste clip4 A renomeado' where marca = 'teste-clip4-a';
    if (select count(*) from clipping.tier_historico) <> antes then
      falhas := falhas || ' mudança sem efeito virou linha;';
    end if;
    -- as inserções do começo, como dono (sem conta): origem direto, quem nulo
    if (select count(*) from clipping.tier_historico where mudado_por is null and origem = 'direto'
          and ((camada = 'veiculo' and veiculo_id in (v_reg, v_esp, v_t1)) or (camada = 'setor' and veiculo_id = v_reg)
               or (camada = 'cliente' and marca in ('teste-clip4-a', 'teste-clip4-c'))
               or (camada = 'setor_do_cliente' and marca in ('teste-clip4-a', 'teste-clip4-c')))) <> 9
       or exists (select 1 from clipping.tier_historico where camada = 'veiculo' and veiculo_id = v_sem and origem = 'direto') then
      falhas := falhas || ' inserções diretas;';
    end if;
    -- o veículo com tier padrão apagado (só o dono apaga, como na junção da saas_clipping_3) fica no histórico
    declare
      v_apagar bigint;
    begin
      insert into clipping.veiculos (nome, tier_padrao) values ('Veículo de teste 4 apagar', 1) returning id into v_apagar;
      delete from clipping.veiculos where id = v_apagar;
      if not exists (select 1 from clipping.tier_historico where camada = 'veiculo' and veiculo_id = v_apagar
                     and tier_antes = 1 and tier_depois is null) then
        falhas := falhas || ' delete do veículo fora do histórico;';
      end if;
    end;
    -- só cresce, mesmo para o dono
    begin
      update clipping.tier_historico set motivo = 'apagado';
      falhas := falhas || ' update passou;';
    exception when insufficient_privilege then null;
    end;
    begin
      delete from clipping.tier_historico;
      falhas := falhas || ' delete passou;';
    exception when insufficient_privilege then null;
    end;
    begin
      truncate clipping.tier_historico;
      falhas := falhas || ' truncate passou;';
    exception when insufficient_privilege then null;
    end;
  end;
  r := r || jsonb_build_object('c10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c11: service_role (a chave secreta)
  falhas := '';
  t := pg_temp.um('with i as (insert into clipping.setores (nome) values (''Setor de teste 4 carga'') returning id) select id::text from i',
                  'service_role', null);
  if t !~ '^\d+$' then falhas := falhas || ' inserir setor=' || t || ';'; end if;
  t := pg_temp.um(format('with i as (insert into clipping.tier_por_cliente (marca, veiculo_id, tier, motivo) values (''teste-clip4-b'', %s, 1, ''matriz'') returning 1) select count(*)::text from i', v_esp),
                  'service_role', null);
  if t <> '1' then falhas := falhas || ' inserir exceção=' || t || ';'; end if;
  if not exists (select 1 from clipping.tier_historico where camada = 'cliente' and marca = 'teste-clip4-b' and veiculo_id = v_esp
                 and origem = 'direto' and mudado_por is null and tier_depois = 1) then
    falhas := falhas || ' histórico da carga;';
  end if;
  t := pg_temp.um(format('with d as (delete from clipping.tier_por_cliente where veiculo_id = %s returning 1) select count(*)::text from d', v_esp),
                  'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' apagar exceção=' || t || ';'; end if;
  t := pg_temp.um('select count(*)::text from clipping.curadores', 'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' ler curadores=' || t || ';'; end if;
  t := pg_temp.um('with i as (insert into clipping.tier_historico (origem, camada) values (''app'', ''veiculo'') returning 1) select count(*)::text from i',
                  'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' gravar histórico=' || t || ';'; end if;
  t := pg_temp.um(format('select clipping.definir_tier_veiculo(%s, 1::smallint)::text', v_sem), 'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' definir=' || t || ';'; end if;
  t := pg_temp.um(format('select count(*)::text from clipping.tier_efetivo(%s)', m_a), 'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' tier_efetivo=' || t || ';'; end if;
  t := pg_temp.um(format('select count(*)::text from clipping.tier_calculado(''teste-clip4-b'', %s, null)', v_esp), 'service_role', null);
  if t <> 'ERRO 42501' then falhas := falhas || ' tier_calculado=' || t || ';'; end if;
  t := pg_temp.um(format('with u as (update clipping.veiculos set tier_padrao = 1, subtipo_tier2 = null where id = %s returning 1) select count(*)::text from u', v_esp),
                  'service_role', null);
  if t <> '1' or not exists (select 1 from clipping.tier_historico where camada = 'veiculo' and veiculo_id = v_esp
                             and origem = 'direto' and tier_antes = 2 and subtipo_antes = 'especializado' and tier_depois = 1) then
    falhas := falhas || ' padrão do veículo pela carga=' || t || ';';
  end if;
  -- a troca só do subtipo, direto pela carga, entra no histórico
  t := pg_temp.um(format('with u as (update clipping.veiculos set subtipo_tier2 = ''especializado'' where id = %s returning 1) select count(*)::text from u', v_reg),
                  'service_role', null);
  if t <> '1' or not exists (select 1 from clipping.tier_historico where camada = 'veiculo' and veiculo_id = v_reg
                             and origem = 'direto' and tier_antes = 2 and tier_depois = 2
                             and subtipo_antes = 'regional_premium' and subtipo_depois = 'especializado') then
    falhas := falhas || ' subtipo do veículo pela carga=' || t || ';';
  end if;
  -- a carga troca tier e motivo da exceção, mas não a chave dela nem o autor
  t := pg_temp.um(format('with u as (update clipping.tier_por_cliente set tier = 3, motivo = ''matriz nova'' where marca = ''teste-clip4-b'' and veiculo_id = %s returning 1) select count(*)::text from u', v_esp),
                  'service_role', null);
  if t <> '1' then falhas := falhas || ' trocar tier da exceção=' || t || ';'; end if;
  foreach x in array array[
      format('update clipping.tier_por_cliente set veiculo_id = %s where marca = ''teste-clip4-b'' and veiculo_id = %s', v_sem, v_esp),
      format('update clipping.tier_por_cliente set marca = ''teste-clip4-a'' where marca = ''teste-clip4-b'' and veiculo_id = %s', v_esp),
      format('update clipping.tier_por_cliente set definido_por = %L where marca = ''teste-clip4-b''', u_cur),
      format('update clipping.tier_por_setor set setor_id = %s where setor_id = %s', s_b, s_a),
      format('update clipping.tier_por_setor set veiculo_id = %s where setor_id = %s', v_sem, s_a),
      format('update clipping.tier_por_setor set definido_por = %L where setor_id = %s', u_cur, s_a),
      format('insert into clipping.tier_por_cliente (marca, veiculo_id, tier, motivo, definido_por) values (''teste-clip4-c'', %s, 1, ''m'', %L)', v_esp, u_cur),
      format('insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, motivo, definido_por) values (%s, %s, 1, ''m'', %L)', s_b, v_esp, u_cur)] loop
    t := pg_temp.um('with q as (' || x || ' returning 1) select count(*)::text from q', 'service_role', null);
    if t <> 'ERRO 42501' then falhas := falhas || format(' [%s] deu %s;', left(x, 70), t); end if;
  end loop;
  r := r || jsonb_build_object('c11', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c12: o que não muda
  falhas := '';
  if pg_get_function_result('clipping.listar_materias(text)'::regprocedure) <>
     'TABLE(id bigint, marca text, veiculo text, tier_padrao smallint, url_original text, url_canonica text, titulo text, '
     'publicado_em date, tipo_conteudo text, midia text, tier smallint, alcance bigint, alcance_fonte text, backlink boolean, '
     'territorio text, porta_voz text, pauta text, tipo_presenca text, materia_divulgada_id bigint, checada_em timestamp with time zone, '
     'resultado text, status_http smallint, url_final text)' then
    falhas := falhas || ' listar_materias mudou: ' || pg_get_function_result('clipping.listar_materias(text)'::regprocedure) || ';';
  end if;
  t := pg_temp.um('select clipping.incluir_materia(''teste-clip4-a'', ''Veículo de teste 4 regional'', ''https://exemplo4.test/app'', '
                  '''App'', ''2026-12-02'', ''materia'', null, 3::smallint)::text', 'authenticated', u_membro);
  if t !~ '^\d+$' then
    falhas := falhas || ' incluir_materia=' || t || ';';
  else
    x := pg_temp.um(format('select tier || camada from clipping.tier_efetivo(%s)', t), 'authenticated', u_membro);
    if x <> '3materia' then falhas := falhas || ' matéria do app=' || x || ';'; end if;
  end if;
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_4: %', r;
end;
$t$;
