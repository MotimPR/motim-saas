-- Ensaio da migração saas_clipping_6_audiencia_dos_veiculos (MOT-514): o histórico de audiência do veículo e a leitura.
-- Roda num banco com a saas_geo_1 a saas_geo_4, a saas_clipping_1 a saas_clipping_3 e a saas_clipping_6, com ou sem a
-- saas_clipping_4, a saas_clipping_5 e a saas_clipping_7, numa chamada só (o run_local.sh faz isso); o raise do fim desfaz tudo e devolve o
-- resultado de cada caso. Usa só registros de teste. A 7 mudou a tabela de propósito: com ela, a medição do Semrush leva
-- site e base (c1, c5, c7, c9), zero entra e o mês corrente não (c5). O que é só da 7 fica no ensaio 7.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum na tabela, nas colunas e na sequência; service_role só com select e
--      insert, este sem id nem criado_em (com a 7, também em site e base); nada na sequência
--   c2 listar_audiencias: execute só para authenticated (nem anon, nem public, nem service_role)
--   c3 a função é security definer, stable, com search_path vazio e dono com bypassrls
--   c4 RLS ligada e forçada, sem política
--   c5 os checks: métrica e fonte fora da lista (planilha e manual incluídas), valor zero (só antes da 7) e negativo, dia que não é 1, mês
--      futuro, data antes de 2000 (e -infinity), veículo inexistente e nulos; o mês corrente passa antes da 7
--      e é recusado depois dela, e o zero, o contrário
--   c6 uma medição por veículo, métrica, fonte e mês; outra fonte, outra métrica ou outro mês entra; veículo com medição
--      não se apaga
--   c7 a leitura do membro: só os veículos do cliente, cada medição uma vez com três matérias do mesmo veículo, sem os da
--      matéria excluída (mesmo com matéria viva em outro cliente), com as colunas certas e da mais nova para a mais antiga; marca inexistente ou nula, zero linhas
--   c8 quem não é membro lê zero linhas; anon recebe 42501
--   c9 service_role insere e lê; update, delete, truncate, id e criado_em dão 42501
--   c10 o que não muda: listar_materias devolve uma linha por matéria, com o alcance que estava gravado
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
  u_membro uuid := '00000000-0000-4000-8000-0000000f0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000f0002';
  v_a bigint; v_b bigint; v_exc bigint; v_outro bigint; v_sem bigint;
  falhas text; t text; x text; esperado text; papel text; priv text;
  tab constant regclass := 'clipping.veiculo_audiencia';
  fn constant regprocedure := 'clipping.listar_audiencias(text)';
  ins constant text := 'insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte) values ';
  com7 constant boolean := to_regprocedure('clipping.corrigir_site_do_veiculo(text, text)') is not null;
begin
  insert into clipping.veiculos (nome) values ('Veículo de teste 6 A') returning id into v_a;
  insert into clipping.veiculos (nome) values ('Veículo de teste 6 B') returning id into v_b;
  insert into clipping.veiculos (nome) values ('Veículo de teste 6 excluída') returning id into v_exc;
  insert into clipping.veiculos (nome) values ('Veículo de teste 6 outro cliente') returning id into v_outro;
  insert into clipping.veiculos (nome) values ('Veículo de teste 6 sem matéria') returning id into v_sem;
  insert into clipping.clientes (marca, nome) values ('teste-clip6-a', 'Teste clip6 A'), ('teste-clip6-b', 'Teste clip6 B');
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem,
                                 alcance, alcance_fonte)
  values
    ('teste-clip6-a', v_a, 'https://exemplo6.test/1', 'https://exemplo6.test/1', '1', '2026-10-01', 'materia', 'ensaio', 5000, 'planilha de teste'),
    ('teste-clip6-a', v_a, 'https://exemplo6.test/2', 'https://exemplo6.test/2', '2', '2026-10-02', 'materia', 'ensaio', null, null),
    ('teste-clip6-a', v_a, 'https://exemplo6.test/3', 'https://exemplo6.test/3', '3', '2026-10-03', 'materia', 'ensaio', null, null),
    ('teste-clip6-a', v_b, 'https://exemplo6.test/4', 'https://exemplo6.test/4', '4', '2026-10-04', 'materia', 'ensaio', null, null),
    ('teste-clip6-b', v_outro, 'https://exemplo6.test/5', 'https://exemplo6.test/5', '5', '2026-10-05', 'materia', 'ensaio', null, null);
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem,
                                 excluida_em, motivo_exclusao)
    values ('teste-clip6-a', v_exc, 'https://exemplo6.test/6', 'https://exemplo6.test/6', '6', '2026-10-06', 'materia',
            'ensaio', now(), 'repetida');
  -- o mesmo veículo tem matéria viva em outro cliente: não pode aparecer neste
  insert into clipping.materias (marca, veiculo_id, url_original, url_canonica, titulo, publicado_em, tipo_conteudo, origem)
    values ('teste-clip6-b', v_exc, 'https://exemplo6.test/7', 'https://exemplo6.test/7', '7', '2026-10-07', 'materia', 'ensaio');
  -- as duas do Semrush em ordem: a leitura desempata o mesmo mês pelo id
  if com7 then
    update clipping.veiculos set site = 'exemplo6.test', site_preenchimento = 'confirmado', site_em = now() where id = v_a;
    foreach x in array array['trafego_de_busca|1000', 'visitas|3000000000'] loop
      execute 'insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, site, base) '
              'values ($1, $2, ''2026-10-01'', $3, ''semrush'', ''exemplo6.test'', ''br'')'
        using v_a, split_part(x, '|', 1), split_part(x, '|', 2)::bigint;
    end loop;
  else
    insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte) values
      (v_a, 'trafego_de_busca', '2026-10-01', 1000, 'semrush'),
      (v_a, 'visitas', '2026-10-01', 3000000000, 'semrush');
  end if;
  insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte) values
    (v_a, 'visitantes_unicos', '2026-08-01', 900, 'similarweb'),
    (v_b, 'visitas', '2026-09-01', 70, 'midia_kit'),
    (v_exc, 'visitantes_unicos', '2026-10-01', 1, 'similarweb'),
    (v_a, 'circulacao', '2020-01-01', 40, 'ivc'),
    (v_outro, 'visitantes_unicos', '2026-10-01', 2, 'similarweb'),
    (v_sem, 'visitantes_unicos', '2026-10-01', 3, 'similarweb');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip6@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora, 'teste-clip6@outro.example', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-f-1',
     '{"email": "teste-clip6@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-f-2',
     '{"email": "teste-clip6@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now());

  -- c1
  falhas := '';
  foreach papel in array array['anon', 'authenticated', 'service_role'] loop
    t := '';
    foreach priv in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
      if has_table_privilege(papel, tab, priv) then t := t || priv || ' '; end if;
    end loop;
    select t || coalesce(string_agg(a.attname || ':' || p.priv, ' ' order by a.attname collate "C", p.priv), '') into t
      from pg_attribute a cross join (values ('insert'), ('update'), ('references')) p(priv)
     where a.attrelid = tab and a.attnum > 0 and not a.attisdropped and has_column_privilege(papel, tab, a.attnum, p.priv);
    if has_sequence_privilege(papel, 'clipping.veiculo_audiencia_id_seq', 'usage')
       or has_sequence_privilege(papel, 'clipping.veiculo_audiencia_id_seq', 'select')
       or has_sequence_privilege(papel, 'clipping.veiculo_audiencia_id_seq', 'update') then
      t := t || ' sequencia';
    end if;
    if papel <> 'service_role' and has_any_column_privilege(papel, tab, 'select') then t := t || ' coluna'; end if;
    esperado := case papel when 'service_role'
      then case when com7 then 'select base:insert fonte:insert mes_referencia:insert metrica:insert site:insert valor:insert veiculo_id:insert'
                else 'select fonte:insert mes_referencia:insert metrica:insert valor:insert veiculo_id:insert' end
      else '' end;
    if t <> esperado then falhas := falhas || format(' %s=[%s];', papel, t); end if;
  end loop;
  r := r || jsonb_build_object('c1', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c2
  r := r || jsonb_build_object('c2', case
    when has_function_privilege('authenticated', fn, 'execute') and not has_function_privilege('anon', fn, 'execute')
     and not has_function_privilege('public', fn, 'execute') and not has_function_privilege('service_role', fn, 'execute')
    then 'ok' else 'FALHOU' end);

  -- c3
  r := r || jsonb_build_object('c3', case when exists (
      select 1 from pg_proc p join pg_roles o on o.oid = p.proowner
       where p.oid = fn and p.prosecdef and p.provolatile = 's' and p.proconfig = array['search_path=""'] and o.rolbypassrls)
    then 'ok' else 'FALHOU' end);

  -- c4
  r := r || jsonb_build_object('c4', case when
      (select c.relrowsecurity and c.relforcerowsecurity from pg_class c where c.oid = tab)
      and not exists (select 1 from pg_policy p where p.polrelid = tab)
    then 'ok' else 'FALHOU' end);

  -- c5: cada valor recusado com o código certo
  falhas := '';
  for x, esperado in
    select format(c.v, v_sem), c.cod from (values
      ('(%s, ''pessoas'', ''2026-01-01'', 1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', ''2026-01-01'', 1, ''planilha'')', '23514'),
      ('(%s, ''visitas'', ''2026-01-01'', 1, ''manual'')', '23514'),
      ('(%s, ''visitas'', ''2026-01-01'', 0, ''similarweb'')', case when com7 then null else '23514' end),
      ('(%s, ''visitas'', ''2026-01-01'', -1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', ''2026-01-02'', 1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', ''-infinity'', 1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', ''infinity'', 1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', ''1999-12-01'', 1, ''similarweb'')', '23514'),
      ('(%s, ''visitas'', (date_trunc(''month'', now() at time zone ''UTC'') + interval ''1 month'')::date, 1, ''similarweb'')', '23514'),
      ('(%s, null, ''2026-01-01'', 1, ''similarweb'')', '23502'),
      ('(%s, ''visitas'', null, 1, ''similarweb'')', '23502'),
      ('(%s, ''visitas'', ''2026-01-01'', null, ''similarweb'')', '23502'),
      ('(%s, ''visitas'', ''2026-01-01'', 1, null)', '23502'),
      ('(-%s, ''visitas'', ''2026-01-01'', 1, ''similarweb'')', '23503')) c(v, cod)
  loop
    t := pg_temp.um('with q as (' || ins || x || ' returning 1) select count(*)::text from q', 'service_role', null);
    if t <> coalesce('ERRO ' || esperado, '1') then falhas := falhas || format(' %s deu %s;', x, t); end if;
  end loop;
  t := pg_temp.um('with q as (' || ins || format('(%s, ''circulacao'', date_trunc(''month'', now() at time zone ''UTC'')::date, 1, ''ivc'')', v_sem)
                  || ' returning 1) select count(*)::text from q', 'service_role', null);
  if t <> (case when com7 then 'ERRO 23514' else '1' end) then falhas := falhas || ' mês corrente deu ' || t || ';'; end if;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6
  falhas := '';
  for x, esperado in
    select format(c.v, v_sem), c.cod from (values
      ('(%s, ''visitantes_unicos'', ''2026-10-01'', 9, ''similarweb'')', 'ERRO 23505'),
      ('(%s, ''visitantes_unicos'', ''2026-10-01'', 9, ''comscore'')', '1'),
      ('(%s, ''visitas'', ''2026-10-01'', 9, ''similarweb'')', '1'),
      ('(%s, ''visitantes_unicos'', ''2026-09-01'', 9, ''similarweb'')', '1')) c(v, cod)
  loop
    t := pg_temp.um('with q as (' || ins || x || ' returning 1) select count(*)::text from q', 'service_role', null);
    if t <> esperado then falhas := falhas || format(' %s deu %s;', x, t); end if;
  end loop;
  -- apagar o veículo não leva o histórico junto
  begin
    delete from clipping.veiculos where id = v_sem;
    falhas := falhas || ' apagou veículo com medição;';
  exception when foreign_key_violation then null;
  end;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7
  falhas := '';
  t := pg_temp.um('select string_agg(concat_ws(''|'', l.veiculo, l.metrica, l.mes_referencia, l.valor, l.fonte), '';'' order by l.n) '
                  'from (select *, row_number() over () n from clipping.listar_audiencias(''teste-clip6-a'')) l', 'authenticated', u_membro);
  if t <> 'Veículo de teste 6 A|visitas|2026-10-01|3000000000|semrush;Veículo de teste 6 A|trafego_de_busca|2026-10-01|1000|semrush;Veículo de teste 6 B|visitas|2026-09-01|70|midia_kit;'
          'Veículo de teste 6 A|visitantes_unicos|2026-08-01|900|similarweb;Veículo de teste 6 A|circulacao|2020-01-01|40|ivc' then
    falhas := falhas || ' leitura: ' || t || ';';
  end if;
  foreach x in array array['''nao-existe''', 'null'] loop
    t := pg_temp.um(format('select count(*)::text from clipping.listar_audiencias(%s)', x), 'authenticated', u_membro);
    if t <> '0' then falhas := falhas || format(' marca %s: %s;', x, t); end if;
  end loop;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8
  t := pg_temp.um('select count(*)::text from clipping.listar_audiencias(''teste-clip6-a'')', 'authenticated', u_fora);
  x := pg_temp.um('select count(*)::text from clipping.listar_audiencias(''teste-clip6-a'')', 'anon', null);
  r := r || jsonb_build_object('c8', case when t = '0' and x = 'ERRO 42501' then 'ok' else format('FALHOU: fora=%s anon=%s', t, x) end);

  -- c9
  falhas := '';
  t := pg_temp.um(format('select count(*)::text from clipping.veiculo_audiencia where veiculo_id = %s', v_a), 'service_role', null);
  if t <> '4' then falhas := falhas || ' select=' || t || ';'; end if;
  foreach x in array array[
      format('update clipping.veiculo_audiencia set valor = 5 where veiculo_id = %s returning valor', v_a),
      format('delete from clipping.veiculo_audiencia where veiculo_id = %s returning valor', v_a),
      'truncate clipping.veiculo_audiencia',
      format('insert into clipping.veiculo_audiencia (veiculo_id, metrica, mes_referencia, valor, fonte, criado_em) values (%s, ''circulacao'', ''2026-01-01'', 1, ''ivc'', ''2020-01-01'')', v_sem),
      format('insert into clipping.veiculo_audiencia (id, veiculo_id, metrica, mes_referencia, valor, fonte) overriding system value values (999999, %s, ''circulacao'', ''2026-01-01'', 1, ''ivc'')', v_sem)] loop
    t := pg_temp.um(x, 'service_role', null);
    if t <> 'ERRO 42501' then falhas := falhas || format(' [%s] deu %s;', left(x, 60), t); end if;
  end loop;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10
  t := pg_temp.um('select count(*) || ''|'' || sum(alcance) from clipping.listar_materias(''teste-clip6-a'')', 'authenticated', u_membro);
  r := r || jsonb_build_object('c10', case when t = '4|5000' then 'ok' else 'FALHOU: ' || t end);

  raise exception 'ENSAIO saas_clipping_6: %', r;
end;
$t$;
