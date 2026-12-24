-- Ensaio da migração saas_clipping_8_tier_em_lote (MOT-519): o tier efetivo de todas as matérias de um cliente.
-- Roda num banco com a saas_geo_1 a saas_geo_4, a saas_clipping_1 a saas_clipping_4 e a saas_clipping_8, com ou sem a 5, a 6
-- e a 7, numa chamada só (o run_local.sh faz isso); o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só
-- registros de teste.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 listar_tiers: execute só para authenticated (nem anon, nem public, nem service_role)
--   c2 security definer, stable, com search_path vazio e dono com bypassrls
--   c3 o membro lê, por id, uma linha por matéria do cliente com o tier, o subtipo e a camada certos: decidindo a matéria
--      (com e sem subtipo abaixo), o cliente, o setor e o veículo, e tudo nulo sem tier; nos quatro tipos de conteúdo
--   c4 cada linha é igual à de clipping.tier_efetivo da mesma matéria, nos dois clientes, antes e depois de gravar,
--      trocar e tirar uma exceção de cliente e uma de setor, sempre com alguma linha mudando a cada passo
--   c5 só as do cliente pedido e não excluídas: a excluída e as do outro cliente ficam de fora; marca inexistente ou nula, 0
--   c6 conta de outro domínio, conta por senha e sem conta leem zero linhas; anon e service_role recebem 42501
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
  u_membro uuid := '00000000-0000-4000-8000-000000080001';
  u_fora   uuid := '00000000-0000-4000-8000-000000080002';
  u_senha  uuid := '00000000-0000-4000-8000-000000080003';
  v_t1 bigint; v_reg bigint; v_esp bigint; v_sem bigint; s_a bigint;
  falhas text; t text; x text; lista text; antes text; passo text;
  fn constant regprocedure := 'clipping.listar_tiers(text)';
  -- a lista como a tela lê, na ordem em que a função devolve; a matéria aparece pelo título
  ler constant text := 'select string_agg(concat_ws(''|'', m.titulo, coalesce(l.tier::text, ''-''), coalesce(l.subtipo_tier2, ''-''), '
    'coalesce(l.camada, ''-'')), '';'' order by l.n) from (select *, row_number() over () n from clipping.listar_tiers(%L)) l '
    'join clipping.listar_materias(%L) m on m.id = l.materia_id';
  -- quantas linhas diferem da tier_efetivo, e quantas foram comparadas
  comparar constant text := 'select count(*) filter (where (l.tier, l.subtipo_tier2, l.camada) is distinct from (e.tier, e.subtipo_tier2, e.camada)) '
    '|| ''/'' || count(*) from clipping.listar_tiers(%L) l left join lateral clipping.tier_efetivo(l.materia_id) e on true';
begin
  insert into clipping.veiculos (nome, tier_padrao) values ('Veículo de teste 8 tier 1', 1) returning id into v_t1;
  insert into clipping.veiculos (nome, tier_padrao, subtipo_tier2) values ('Veículo de teste 8 regional', 2, 'regional_premium') returning id into v_reg;
  insert into clipping.veiculos (nome, tier_padrao, subtipo_tier2) values ('Veículo de teste 8 especializado', 2, 'especializado') returning id into v_esp;
  insert into clipping.veiculos (nome) values ('Veículo de teste 8 sem tier') returning id into v_sem;
  insert into clipping.setores (nome) values ('Setor de teste 8') returning id into s_a;
  insert into clipping.clientes (marca, nome, setor_id) values ('teste-clip8-a', 'Teste clip8 A', s_a), ('teste-clip8-b', 'Teste clip8 B', null);
  insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, motivo) values (s_a, v_reg, 1, 'ensaio 8');
  insert into clipping.tier_por_cliente (marca, veiculo_id, tier, subtipo_tier2, motivo) values ('teste-clip8-a', v_t1, 2, 'especializado', 'ensaio 8');
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem, tier)
  select d.marca, d.veiculo, 'https://exemplo8.test/' || d.titulo, 'https://exemplo8.test/' || d.titulo, d.titulo, date '2026-12-01' - (d.n * 200)::int, d.tipo, 'ensaio', d.tier
    from (values
      (1, 'teste-clip8-a', v_reg, 'setor', 'materia', null::smallint),
      (2, 'teste-clip8-a', v_t1, 'cliente', 'conteudo_de_marca', null),
      (3, 'teste-clip8-a', v_esp, 'veiculo', 'release', null),
      (4, 'teste-clip8-a', v_sem, 'nada', 'post_do_veiculo', null),
      (5, 'teste-clip8-a', v_esp, 'propria', 'materia', 2),
      (6, 'teste-clip8-a', v_sem, 'sem-subtipo', 'materia', 2),
      (7, 'teste-clip8-a', v_t1, 'tres', 'materia', 3),
      (7.5, 'teste-clip8-a', v_t1, 'um', 'materia', 1),
      (8, 'teste-clip8-b', v_reg, 'b-veiculo', 'materia', null),
      (9, 'teste-clip8-b', v_t1, 'b-um', 'materia', null)) d(n, marca, veiculo, titulo, tipo, tier)
   order by d.n;
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem, excluida_em, motivo_exclusao)
    values ('teste-clip8-a', v_t1, 'https://exemplo8.test/x', 'https://exemplo8.test/x', 'excluida', '2026-12-01', 'materia', 'ensaio', now(), 'link_errado');
  -- a linha regravada vai para o fim da tabela: sem o order by, a lista sairia fora da ordem dos ids
  update clipping.materias set territorio = 'ensaio 8' where url_canonica = 'https://exemplo8.test/setor';
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip8@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-clip8@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha, 'teste-clip8-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-8-1',
     '{"email": "teste-clip8@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-8-2',
     '{"email": "teste-clip8@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-8-3',
     '{"email": "teste-clip8-senha@motim.cc", "email_verified": true}', now(), now());

  -- lançada pelo app: tem autor
  update clipping.materias set criado_por = u_membro where url_canonica = 'https://exemplo8.test/tres';

  -- c1
  r := r || jsonb_build_object('c1', case
    when has_function_privilege('authenticated', fn, 'execute') and not has_function_privilege('anon', fn, 'execute')
     and not has_function_privilege('public', fn, 'execute') and not has_function_privilege('service_role', fn, 'execute')
    then 'ok' else 'FALHOU' end);

  -- c2
  r := r || jsonb_build_object('c2', case when exists (
      select 1 from pg_proc p join pg_roles o on o.oid = p.proowner
       where p.oid = fn and p.prosecdef and p.provolatile = 's' and p.proconfig = array['search_path=""'] and o.rolbypassrls
         and pg_get_function_result(p.oid) = 'TABLE(materia_id bigint, tier smallint, subtipo_tier2 text, camada text)')
    then 'ok' else 'FALHOU' end);

  -- c3
  t := pg_temp.um(format(ler, 'teste-clip8-a', 'teste-clip8-a'), 'authenticated', u_membro);
  r := r || jsonb_build_object('c3', case when t =
      'setor|1|-|setor;cliente|2|especializado|cliente;veiculo|2|especializado|veiculo;nada|-|-|-;'
      'propria|2|especializado|materia;sem-subtipo|2|-|materia;tres|3|-|materia;um|1|-|materia'
    then 'ok' else 'FALHOU: ' || t end);

  -- c4
  falhas := '';
  antes := '';
  foreach passo in array array[
      'select 1',
      format('insert into clipping.tier_por_cliente (marca, veiculo_id, tier, motivo) values (''teste-clip8-a'', %s, 3, ''ensaio 8'')', v_reg),
      format('update clipping.tier_por_cliente set tier = 2, subtipo_tier2 = ''especializado'' where marca = ''teste-clip8-a'' and veiculo_id = %s', v_reg),
      format('delete from clipping.tier_por_cliente where marca = ''teste-clip8-a'' and veiculo_id = %s', v_reg),
      format('insert into clipping.tier_por_setor (setor_id, veiculo_id, tier, motivo) values (%s, %s, 1, ''ensaio 8'')', s_a, v_esp),
      format('update clipping.tier_por_setor set tier = 3 where setor_id = %s and veiculo_id = %s', s_a, v_esp),
      format('delete from clipping.tier_por_setor where setor_id = %s and veiculo_id = %s', s_a, v_esp)] loop
    execute passo;
    foreach x in array array['teste-clip8-a|0/8', 'teste-clip8-b|0/2'] loop
      t := pg_temp.um(format(comparar, split_part(x, '|', 1)), 'authenticated', u_membro);
      if t <> split_part(x, '|', 2) then falhas := falhas || format(' [%s] %s deu %s;', left(passo, 60), x, t); end if;
    end loop;
    lista := pg_temp.um(format(ler, 'teste-clip8-a', 'teste-clip8-a'), 'authenticated', u_membro);
    if lista = antes then falhas := falhas || format(' [%s] não mudou a lista;', left(passo, 60)); end if;
    antes := lista;
  end loop;
  r := r || jsonb_build_object('c4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c5
  falhas := '';
  foreach x in array array['''teste-clip8-a''|8', '''teste-clip8-b''|2', '''nao-existe''|0', 'null|0'] loop
    t := pg_temp.um(format('select count(*)::text from clipping.listar_tiers(%s)', split_part(x, '|', 1)), 'authenticated', u_membro);
    if t <> split_part(x, '|', 2) then falhas := falhas || format(' %s deu %s;', x, t); end if;
  end loop;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6
  falhas := '';
  foreach x in array array[u_fora::text, u_senha::text, null] loop
    t := pg_temp.um('select count(*)::text from clipping.listar_tiers(''teste-clip8-a'')', 'authenticated', x::uuid);
    if t <> '0' then falhas := falhas || format(' conta %s=%s;', coalesce(x, 'nenhuma'), t); end if;
  end loop;
  foreach x in array array['anon', 'service_role'] loop
    t := pg_temp.um('select count(*)::text from clipping.listar_tiers(''teste-clip8-a'')', x, null);
    if t <> 'ERRO 42501' then falhas := falhas || format(' %s=%s;', x, t); end if;
  end loop;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_8: %', r;
end;
$t$;
