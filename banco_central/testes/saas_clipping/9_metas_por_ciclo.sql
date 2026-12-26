-- Ensaio da migração saas_clipping_9_metas_por_ciclo (MOT-515): os ciclos de metas de cada cliente, as metas por
-- indicador, o ritmo do mês, o histórico, e quem lê e quem escreve.
-- Roda num banco com a saas_geo_1 a saas_geo_4 e a saas_clipping_1 a saas_clipping_9, numa chamada só (o run_local.sh faz
-- isso); o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas
-- teste-clip9*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-00000009...., clientes "teste-clip9-*".
-- Os números de meta são inventados.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência de clipping
--   c2 authenticated executa exatamente as 20 rotas de antes e as 6 novas; anon e public nenhuma; service_role nenhuma
--      das 11 funções novas
--   c3 as rotas e os gatilhos que escrevem são security definer (leitura stable, escrita volatile), as três internas restantes são
--      security invoker, todas com search_path pg_catalog, pg_temp e dono com bypassrls; as colunas das duas leituras
--   c4 as 4 tabelas novas com RLS ligada e forçada e uma política de select só para membro; service_role sem nada nelas
--      nem nas sequências
--   c5 o critério do card: um cliente com meta de ciclo mostra o ritmo do mês (meta ÷ meses), um ciclo sem meta vem com
--      o indicador nulo, e um cliente sem ciclo não traz linha ("meta não cadastrada")
--   c6 o D8 na borda: ritmo abaixo de 2 pede contagem, exatamente 2 pede percentual, em ciclo de 1, de 12 e de 24 meses
--   c7 a forma do ciclo: só do dia 1 ao último dia do mês (fevereiro bissexto incluído), de 1 a 24 meses, de 2020 a 2100,
--      sem data nula nem infinita; a virada de ano conta os meses certos; cliente inexistente é recusado
--   c8 um ciclo por vez: igual, encostado num mês, contido e contendo são recusados com o id do outro, pela rota e direto
--      na tabela; vizinho e outro cliente entram; a correção não invade outro ciclo e, ao encurtar ou excluir, libera os meses
--   c9 as regras da meta: um indicador por ciclo; trocar e tirar pedem motivo; valor igual, indicador fora da lista e
--      valor fora de 1 a 100.000 são recusados; direto na tabela valem a chave, o check e a chave estrangeira com a marca
--   c10 o histórico: cada criação, troca, correção, retirada e exclusão vira uma linha, com antes, depois, motivo, origem
--      e quem mudou; o motivo de uma chamada não vaza para a seguinte; o do ciclo excluído continua legível
--   c11 o histórico só cresce (update, delete e truncate recusados, também para o dono) e ciclos, ciclo_meses e metas não
--      aceitam truncate
--   c12 quem não é membro (sem conta, outro domínio, conta por senha) recebe 42501 em toda escrita e 0 linhas em toda
--      leitura; anon e service_role não executam nada; ninguém lê nem grava direto nas tabelas; nada foi gravado
--   c13 a correção vale para o ciclo inteiro: meta trocada e período corrigido mudam o ritmo de todos os meses, com autor;
--      a leitura traz só o cliente pedido; a data do cadastro (criado_em) não muda numa correção; a correção direta que
--      muda só o início do ciclo não fica com a conta que o dono escreveu
--   c14 clipping.ciclo_meses espelha os ciclos depois de tudo; o ciclo não muda de cliente; cliente com ciclo não é apagado
--   c15 a leitura devolve quem cadastrou e quem corrigiu pelo e-mail da conta, em minúsculas, a membro; conta apagada e
--      linha gravada sem conta saem sem e-mail; quem não é membro não recebe linha
--   c16 quem corrigiu é quem gravou a última correção, por qualquer caminho: a correção direta do dono sai sem e-mail, mesmo
--      tentando gravar o de outra conta, e quem cadastrou nunca muda; conta marcada com deleted_at sai sem e-mail;
--      excluir um ciclo não leva os outros do cliente
create function pg_temp.um(p_sql text, p_papel text, p_sub uuid) returns text
language plpgsql
as $$
declare
  v text; d text;
begin
  perform set_config('request.jwt.claims',
    case when p_sub is null then '' else jsonb_build_object('sub', p_sub, 'role', 'authenticated')::text end, true);
  execute 'set local role ' || p_papel;
  execute p_sql into v;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return coalesce(v, '<nulo>');
exception when others then
  get stacked diagnostics d = pg_exception_detail;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return 'ERRO ' || sqlstate || case when d like 'ciclo %' then ' ' || d else '' end;
end;
$$;

-- como o membro do ensaio
create function pg_temp.mb(p_sql text) returns text
language sql
as $$ select pg_temp.um(p_sql, 'authenticated', '00000000-0000-4000-8000-000000090001'); $$;

-- como o dono do banco, direto na tabela, sem conta logada
create function pg_temp.dono(p_sql text) returns text
language sql
as $$ select pg_temp.um(p_sql, 'postgres', null); $$;

-- o que a tela lê de um cliente, na ordem em que a função devolve
create function pg_temp.metas(p_marca text) returns text
language sql
as $$
  select pg_temp.mb(format(
    'select coalesce(string_agg(concat_ws(''|'', l.inicio, l.fim, l.meses, coalesce(l.indicador, ''-''), coalesce(l.valor::text, ''-''), '
    'coalesce(l.ritmo_mensal::text, ''-''), coalesce(l.em_contagem::text, ''-'')), '';'' order by l.n), '''') '
    'from (select *, row_number() over () n from clipping.listar_metas(%L)) l', p_marca));
$$;

-- o histórico de um cliente como a tela lê, uma linha por elemento; os ids dos ciclos viram c1 e c2
create function pg_temp.historico(p_marca text, p_c1 bigint, p_c2 bigint) returns text[]
language sql
as $$
  select string_to_array(pg_temp.mb(format(
    'select coalesce(string_agg(concat_ws(''|'', h.objeto, h.origem, case h.ciclo_id when %s then ''c1'' when %s then ''c2'' else ''?'' end, '
    'coalesce(h.indicador, ''-''), coalesce(h.valor_antes::text, ''-''), coalesce(h.valor_depois::text, ''-''), '
    'coalesce(h.inicio_antes::text, ''-''), coalesce(h.fim_antes::text, ''-''), coalesce(h.inicio_depois::text, ''-''), '
    'coalesce(h.fim_depois::text, ''-''), coalesce(h.motivo, ''-'')), ''#'' order by h.n), '''') '
    'from (select *, row_number() over () n from clipping.listar_historico_de_metas(%L)) h', p_c1, coalesce(p_c2, 0), p_marca)), '#');
$$;

-- quem cadastrou e quem corrigiu cada meta do cliente q, como a tela lê
create function pg_temp.sql_autores_das_metas() returns text
language sql
as $$
  select 'select coalesce(string_agg(concat_ws(''|'', l.indicador, coalesce(l.criado_por_email, ''-''), coalesce(l.atualizado_por_email, ''-'')), '';'' order by l.n), '''') '
      || 'from (select *, row_number() over () n from clipping.listar_metas(''teste-clip9-q'')) l';
$$;

-- quem fez cada mudança do cliente q, como a tela lê
create function pg_temp.sql_autores_do_historico() returns text
language sql
as $$
  select 'select coalesce(string_agg(concat_ws(''|'', h.objeto, coalesce(h.indicador, ''-''), coalesce(h.mudado_por_email, ''-'')), '';'' order by h.n), '''') '
      || 'from (select *, row_number() over () n from clipping.listar_historico_de_metas(''teste-clip9-q'')) h';
$$;

-- clipping.ciclo_meses tem exatamente os meses de cada ciclo, e a coluna meses conta os mesmos
create function pg_temp.espelho() returns text
language sql
as $$
  with esperado as (
    select c.marca, g.mes::date as mes, c.id as ciclo_id
      from clipping.ciclos c, generate_series(c.inicio::timestamp, c.fim::timestamp, interval '1 month') g(mes))
  select case
    when exists (select marca, mes, ciclo_id from clipping.ciclo_meses except select marca, mes, ciclo_id from esperado) then 'mês a mais'
    when exists (select marca, mes, ciclo_id from esperado except select marca, mes, ciclo_id from clipping.ciclo_meses) then 'mês a menos'
    when exists (select 1 from clipping.ciclos c where c.meses is distinct from (select count(*) from clipping.ciclo_meses cm where cm.ciclo_id = c.id)) then 'meses errado'
    when not exists (select 1 from clipping.ciclo_meses) then 'vazio'
    else 'ok' end;
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-000000090001';
  u_fora   uuid := '00000000-0000-4000-8000-000000090002';
  u_senha  uuid := '00000000-0000-4000-8000-000000090003';
  u_outro  uuid := '00000000-0000-4000-8000-000000090004';
  u_ana    uuid := '00000000-0000-4000-8000-000000090005';
  cq bigint; cw bigint; cw2 bigint; q text;
  ca bigint; cb bigint; c1m bigint; c24 bigint; o0 bigint; o1 bigint; o2 bigint; o3 bigint; h1 bigint; h2 bigint; h3 bigint; hm bigint; hn bigint; cr bigint;
  t text; x text; falhas text; caso text[]; u uuid; tab text; antes text; n_hist bigint; hist text[];
  novas constant text[] := array['corrigir_ciclo', 'definir_ciclo', 'definir_meta', 'excluir_ciclo', 'listar_historico_de_metas', 'listar_metas'];
  internas constant text[] := array['manter_ciclo_meses', 'gravar_meta_historico', 'guardar_historico_das_metas', 'motivo_da_mudanca', 'marcar_quem_mudou'];
  tabelas constant text[] := array['ciclos', 'ciclo_meses', 'metas', 'meta_historico'];
begin
  insert into clipping.clientes (marca, nome) values
    ('teste-clip9-a', 'Teste clip9 A'), ('teste-clip9-b', 'Teste clip9 B'), ('teste-clip9-c', 'Teste clip9 C'),
    ('teste-clip9-f', 'Teste clip9 F'), ('teste-clip9-o', 'Teste clip9 O'), ('teste-clip9-h', 'Teste clip9 H'),
    ('teste-clip9-r', 'Teste clip9 R'), ('teste-clip9-v', 'Teste clip9 V');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip9@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-clip9@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-clip9-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-9-1',
     '{"email": "teste-clip9@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-9-2',
     '{"email": "teste-clip9@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-9-3',
     '{"email": "teste-clip9-senha@motim.cc", "email_verified": true}', now(), now());

  -- c1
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

  -- c2
  declare
    v_funcoes text[]; v_esperadas text[]; n_fora int; n_servico int;
  begin
    select coalesce(array_agg(p.proname::text order by p.proname collate "C"), '{}') into v_funcoes
      from pg_proc p where p.pronamespace = 'clipping'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
    select count(*) into n_fora from pg_proc p
      where p.pronamespace = 'clipping'::regnamespace
        and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('public', p.oid, 'execute'));
    select count(*) into n_servico from pg_proc p
      where p.pronamespace = 'clipping'::regnamespace and has_function_privilege('service_role', p.oid, 'execute')
        and p.proname = any (novas || internas);
    select array_agg(f order by f collate "C") into v_esperadas from unnest(array[
        'corrigir_materia', 'corrigir_pauta', 'corrigir_porta_voz', 'corrigir_site_do_veiculo', 'definir_setor',
        'definir_setor_do_cliente', 'definir_tier_cliente', 'definir_tier_setor', 'definir_tier_veiculo', 'incluir_materia',
        'incluir_pauta', 'incluir_porta_voz', 'listar_audiencias', 'listar_clientes', 'listar_materias',
        'listar_participacoes', 'listar_pautas', 'listar_porta_vozes', 'listar_tiers', 'tier_efetivo'] || novas) f;
    r := r || jsonb_build_object('c2', case
      when v_funcoes = v_esperadas and n_fora = 0 and n_servico = 0
           and (select count(*) from pg_proc p where p.pronamespace = 'clipping'::regnamespace and p.proname = any (novas || internas)) = 11
      then 'ok'
      else format('FALHOU: authenticated=%s anon/public=%s service_role=%s', array_to_string(v_funcoes, ', '), n_fora, n_servico) end);
  end;

  -- c3
  falhas := '';
  if (select count(*) from pg_proc p join pg_roles o on o.oid = p.proowner
       where p.pronamespace = 'clipping'::regnamespace and p.proconfig = array['search_path=pg_catalog, pg_temp'] and o.rolbypassrls
         and ((p.prosecdef and p.provolatile = 's' and p.proname in ('listar_metas', 'listar_historico_de_metas'))
              or (p.prosecdef and p.provolatile = 'v' and p.proname in ('definir_ciclo', 'corrigir_ciclo', 'excluir_ciclo', 'definir_meta',
                  'manter_ciclo_meses', 'gravar_meta_historico'))
              or (not p.prosecdef and p.provolatile = 'v' and p.proname in ('motivo_da_mudanca', 'guardar_historico_das_metas', 'marcar_quem_mudou')))) <> 11 then
    falhas := falhas || ' atributos;';
  end if;
  if pg_get_function_result('clipping.listar_metas(text)'::regprocedure) is distinct from
     'TABLE(ciclo_id bigint, inicio date, fim date, meses integer, indicador text, valor integer, ritmo_mensal numeric, em_contagem boolean, criado_em timestamp with time zone, atualizado_em timestamp with time zone, criado_por_email text, atualizado_por_email text)' then
    falhas := falhas || ' colunas de listar_metas;';
  end if;
  if pg_get_function_result('clipping.listar_historico_de_metas(text)'::regprocedure) is distinct from
     'TABLE(mudado_em timestamp with time zone, origem text, objeto text, ciclo_id bigint, indicador text, valor_antes integer, valor_depois integer, inicio_antes date, fim_antes date, inicio_depois date, fim_depois date, motivo text, mudado_por_email text)' then
    falhas := falhas || ' colunas de listar_historico_de_metas;';
  end if;
  r := r || jsonb_build_object('c3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c4
  falhas := '';
  foreach tab in array tabelas loop
    if not (select c.relrowsecurity and c.relforcerowsecurity from pg_class c where c.oid = ('clipping.' || tab)::regclass) then
      falhas := falhas || ' rls ' || tab || ';';
    end if;
    if (select array_agg(cmd || roles::text || (qual like '%saas.e_membro()%')::text) from pg_policies
         where schemaname = 'clipping' and tablename = tab) is distinct from array['SELECT{authenticated}true'] then
      falhas := falhas || ' política ' || tab || ';';
    end if;
    foreach x in array array['select', 'insert', 'update', 'delete', 'truncate', 'references', 'trigger'] loop
      if has_table_privilege('service_role', 'clipping.' || tab, x)
         or (x in ('select', 'insert', 'update', 'references') and has_any_column_privilege('service_role', 'clipping.' || tab, x)) then
        falhas := falhas || format(' service_role %s %s;', x, tab);
      end if;
    end loop;
  end loop;
  foreach tab in array array['ciclos_id_seq', 'metas_id_seq', 'meta_historico_id_seq'] loop
    if has_sequence_privilege('service_role', 'clipping.' || tab, 'usage') or has_sequence_privilege('service_role', 'clipping.' || tab, 'select')
       or has_sequence_privilege('service_role', 'clipping.' || tab, 'update') then
      falhas := falhas || ' service_role ' || tab || ';';
    end if;
  end loop;
  r := r || jsonb_build_object('c4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c5: o critério do card, pelas rotas do app, como membro
  falhas := '';
  t := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-a'', ''2026-07-01'', ''2026-09-30'')::text');
  if t !~ '^\d+$' then falhas := falhas || ' ciclo=' || t || ';'; else ca := t::bigint; end if;
  foreach caso slice 1 in array array[['total', '36'], ['tier_1', '9'], ['tier_2', '18'], ['entrevistas', '4']] loop
    t := pg_temp.mb(format('select clipping.definir_meta(%s, %L, %s)::text', ca, caso[1], caso[2]));
    if t <> '' then falhas := falhas || format(' %s=%s;', caso[1], t); end if;
  end loop;
  t := pg_temp.metas('teste-clip9-a');
  if t <> '2026-07-01|2026-09-30|3|entrevistas|4|1.3333|true;2026-07-01|2026-09-30|3|tier_1|9|3.0000|false;'
          '2026-07-01|2026-09-30|3|tier_2|18|6.0000|false;2026-07-01|2026-09-30|3|total|36|12.0000|false' then
    falhas := falhas || ' leitura=' || t || ';';
  end if;
  t := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-b'', ''2027-01-01'', ''2027-12-31'')::text');
  if t !~ '^\d+$' then falhas := falhas || ' ciclo b=' || t || ';'; else cb := t::bigint; end if;
  t := pg_temp.metas('teste-clip9-b');
  if t <> '2027-01-01|2027-12-31|12|-|-|-|-' then falhas := falhas || ' ciclo sem meta=' || t || ';'; end if;
  t := pg_temp.metas('teste-clip9-v');
  if t <> '' then falhas := falhas || ' cliente sem ciclo=' || t || ';'; end if;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6: a borda do D8, em conta de inteiros
  falhas := '';
  c1m := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-c'', ''2026-02-01'', ''2026-02-28'')::text')::bigint;
  c24 := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-c'', ''2028-01-01'', ''2029-12-31'')::text')::bigint;
  foreach caso slice 1 in array array[
      [cb::text, 'tier_1', '24'], [cb::text, 'backlinks', '23'], [cb::text, 'total', '100000'],
      [c1m::text, 'total', '1'], [c1m::text, 'tier_1', '2'],
      [c24::text, 'total', '47'], [c24::text, 'tier_3', '48']] loop
    t := pg_temp.mb(format('select clipping.definir_meta(%s, %L, %s)::text', caso[1], caso[2], caso[3]));
    if t <> '' then falhas := falhas || format(' %s %s=%s;', caso[1], caso[2], t); end if;
  end loop;
  t := pg_temp.metas('teste-clip9-b');
  if t <> '2027-01-01|2027-12-31|12|backlinks|23|1.9167|true;2027-01-01|2027-12-31|12|tier_1|24|2.0000|false;'
          '2027-01-01|2027-12-31|12|total|100000|8333.3333|false' then
    falhas := falhas || ' 12 meses=' || t || ';';
  end if;
  t := pg_temp.metas('teste-clip9-c');
  if t <> '2026-02-01|2026-02-28|1|tier_1|2|2.0000|false;2026-02-01|2026-02-28|1|total|1|1.0000|true;'
          '2028-01-01|2029-12-31|24|tier_3|48|2.0000|false;2028-01-01|2029-12-31|24|total|47|1.9583|true' then
    falhas := falhas || ' 1 e 24 meses=' || t || ';';
  end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7: a forma do ciclo
  falhas := '';
  foreach caso slice 1 in array array[
      ['''2026-07-02''', '''2026-09-30''', 'ERRO 23514'],   -- não começa no dia 1
      ['''2026-07-01''', '''2026-09-29''', 'ERRO 23514'],   -- não termina no último dia
      ['''2026-07-01''', '''2026-10-01''', 'ERRO 23514'],   -- termina no dia 1 do mês seguinte
      ['''2028-02-01''', '''2028-02-28''', 'ERRO 23514'],   -- fevereiro bissexto termina no 29
      ['''2026-09-01''', '''2026-07-31''', 'ERRO 23514'],   -- fim antes do início
      ['''2026-07-01''', '''2026-06-30''', 'ERRO 23514'],   -- zero mês
      ['''2030-01-01''', '''2032-01-31''', 'ERRO 23514'],   -- 25 meses
      ['''2019-12-01''', '''2020-02-29''', 'ERRO 23514'],   -- antes de 2020
      ['''2100-12-01''', '''2101-01-31''', 'ERRO 23514'],   -- depois de 2100
      ['''2026-07-01''', '''infinity''', 'ERRO 23514'],
      ['''infinity''', '''infinity''', 'ERRO 23514'],
      ['''-infinity''', '''2026-09-30''', 'ERRO 23514'],
      ['null', '''2026-09-30''', 'ERRO 23502'],
      ['''2026-07-01''', 'null', 'ERRO 23502']] loop
    t := pg_temp.mb(format('select clipping.definir_ciclo(''teste-clip9-f'', %s, %s)::text', caso[1], caso[2]));
    if t <> caso[3] then falhas := falhas || format(' %s a %s deu %s;', caso[1], caso[2], t); end if;
  end loop;
  foreach caso slice 1 in array array[
      ['2027-02-01', '2027-02-28', '1'], ['2028-02-01', '2028-02-29', '1'], ['2025-11-01', '2026-02-28', '4'],
      ['2030-01-01', '2031-12-31', '24'], ['2100-01-01', '2100-12-31', '12'], ['2020-01-01', '2020-01-31', '1']] loop
    t := pg_temp.mb(format('select clipping.definir_ciclo(''teste-clip9-f'', %L, %L)::text', caso[1], caso[2]));
    if t !~ '^\d+$' then
      falhas := falhas || format(' %s a %s deu %s;', caso[1], caso[2], t);
    elsif (select c.meses::text from clipping.ciclos c where c.id = t::bigint) is distinct from caso[3] then
      falhas := falhas || format(' %s a %s não tem %s meses;', caso[1], caso[2], caso[3]);
    end if;
  end loop;
  foreach x in array array['''nao-existe''', 'null'] loop
    t := pg_temp.mb(format('select clipping.definir_ciclo(%s, ''2026-07-01'', ''2026-09-30'')::text', x));
    if t <> 'ERRO 23503' then falhas := falhas || format(' cliente %s deu %s;', x, t); end if;
  end loop;
  if (select count(*) from clipping.ciclos c where c.marca = 'teste-clip9-f') <> 6 then falhas := falhas || ' sobrou ciclo recusado;'; end if;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8: um ciclo por vez
  falhas := '';
  o1 := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-o'', ''2026-07-01'', ''2026-09-30'')::text')::bigint;
  foreach caso slice 1 in array array[
      ['2026-07-01', '2026-09-30'],   -- igual
      ['2026-09-01', '2026-11-30'],   -- começa no último mês do outro
      ['2026-05-01', '2026-07-31'],   -- termina no primeiro mês do outro
      ['2026-08-01', '2026-08-31'],   -- contido
      ['2026-01-01', '2026-12-31']] loop   -- contém
    t := pg_temp.mb(format('select clipping.definir_ciclo(''teste-clip9-o'', %L, %L)::text', caso[1], caso[2]));
    if t <> 'ERRO 23505 ciclo ' || o1 then falhas := falhas || format(' %s a %s deu %s;', caso[1], caso[2], t); end if;
  end loop;
  t := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-o'', ''2026-10-01'', ''2026-12-31'')::text');
  if t !~ '^\d+$' then falhas := falhas || ' vizinho depois=' || t || ';'; else o2 := t::bigint; end if;
  t := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-o'', ''2026-04-01'', ''2026-06-30'')::text');
  if t !~ '^\d+$' then falhas := falhas || ' vizinho antes=' || t || ';'; else o0 := t::bigint; end if;
  -- o mesmo período em outro cliente já entrou no c5 (teste-clip9-a)
  -- a correção não invade, e o ciclo fica como estava
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-09-01'', ''2026-12-31'', ''ensaio'')::text', o2));
  if t <> 'ERRO 23505 ciclo ' || o1 then falhas := falhas || ' correção que invade=' || t || ';'; end if;
  if (select c.inicio || ' ' || c.fim from clipping.ciclos c where c.id = o2) <> '2026-10-01 2026-12-31' or pg_temp.espelho() <> 'ok' then
    falhas := falhas || ' a correção recusada mexeu;';
  end if;
  -- encurtar libera o mês; excluir também
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-08-31'', ''encurtou'')::text', o1));
  if t <> o1::text then falhas := falhas || ' encurtar=' || t || ';'; end if;
  t := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-o'', ''2026-09-01'', ''2026-09-30'')::text');
  if t !~ '^\d+$' then falhas := falhas || ' mês liberado=' || t || ';'; else o3 := t::bigint; end if;
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-09-30'', ''voltou'')::text', o1));
  if t <> 'ERRO 23505 ciclo ' || o3 then falhas := falhas || ' esticar sobre o novo=' || t || ';'; end if;
  t := pg_temp.mb(format('select clipping.excluir_ciclo(%s, ''cadastrado por engano'')::text', o3));
  if t <> '' then falhas := falhas || ' excluir=' || t || ';'; end if;
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-09-30'', ''voltou'')::text', o1));
  if t <> o1::text then falhas := falhas || ' esticar depois de excluir=' || t || ';'; end if;
  -- direto na tabela, como dono: a chave vale em qualquer caminho
  t := pg_temp.dono('insert into clipping.ciclos (marca, inicio, fim) values (''teste-clip9-o'', ''2026-06-01'', ''2026-07-31'') returning id::text');
  if t <> 'ERRO 23505 ciclo ' || o0 then falhas := falhas || ' insert direto=' || t || ';'; end if;
  t := pg_temp.dono(format('update clipping.ciclos set fim = ''2026-10-31'' where id = %s returning id::text', o1));
  if t <> 'ERRO 23505 ciclo ' || o2 then falhas := falhas || ' update direto=' || t || ';'; end if;
  t := pg_temp.dono(format('insert into clipping.ciclo_meses (marca, mes, ciclo_id) values (''teste-clip9-o'', ''2026-07-01'', %s) returning ''entrou''', o2));
  if t <> 'ERRO 23505' then falhas := falhas || ' mês repetido direto=' || t || ';'; end if;
  if (select string_agg(c.inicio || ' ' || c.fim, ', ' order by c.inicio) from clipping.ciclos c where c.marca = 'teste-clip9-o')
     <> '2026-04-01 2026-06-30, 2026-07-01 2026-09-30, 2026-10-01 2026-12-31' then
    falhas := falhas || ' os ciclos não ficaram os três vizinhos;';
  end if;
  if pg_temp.espelho() <> 'ok' then falhas := falhas || ' espelho=' || pg_temp.espelho() || ';'; end if;
  r := r || jsonb_build_object('c8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9: as regras da meta (o ciclo ca tem total 36, tier_1 9, tier_2 18 e entrevistas 4)
  falhas := '';
  -- direto na tabela, antes de o ciclo ter os 8 indicadores
  foreach caso slice 1 in array array[
      [format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-a'', ''total'', 1) returning ''entrou''', ca), 'ERRO 23505'],
      [format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-b'', ''tier_3'', 1) returning ''entrou''', ca), 'ERRO 23503'],
      [format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-a'', ''porta_voz'', 1) returning ''entrou''', ca), 'ERRO 23514'],
      [format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-a'', ''tier_3'', 0) returning ''entrou''', ca), 'ERRO 23514'],
      [format('update clipping.metas set indicador = ''backlinks'' where ciclo_id = %s and indicador = ''total'' returning ''mudou''', ca), 'ERRO 23514'],
      [format('update clipping.metas set ciclo_id = %s, marca = ''teste-clip9-b'' where ciclo_id = %s and indicador = ''entrevistas'' returning ''mudou''', cb, ca), 'ERRO 23514']] loop
    t := pg_temp.dono(caso[1]);
    if t <> caso[2] then falhas := falhas || format(' direto [%s] deu %s;', left(caso[1], 70), t); end if;
  end loop;
  foreach caso slice 1 in array array[
      [format('%s, ''tier_1'', 12', ca), 'ERRO 23514'],                       -- trocar sem motivo
      [format('%s, ''tier_1'', 12, ''   ''', ca), 'ERRO 23514'],              -- motivo só de espaço
      [format('%s, ''tier_1'', 12, E''\t\n\r ''', ca), 'ERRO 23514'],        -- só tab e quebra de linha
      [format('%s, ''tier_1'', 12, chr(160)', ca), 'ERRO 23514'],             -- só espaço duro
      [format('%s, ''tier_1'', 12, chr(8239) || chr(8203) || chr(65279) || chr(12288)', ca), 'ERRO 23514'],  -- outros brancos do Unicode
      [format('%s, ''tier_1'', 12, chr(8206)', ca), 'ERRO 23514'],            -- só a marca de direção do texto
      [format('%s, ''tier_1'', 12, chr(8207) || '' '' || chr(173) || chr(8205) || chr(8234) || chr(8289) || chr(8294)', ca), 'ERRO 23514'],  -- outras marcas invisíveis
      [format('%s, ''tier_1'', 9, ''ensaio''', ca), 'ERRO 23514'],            -- o mesmo valor
      [format('%s, ''tier_1'', 12, %L', ca, repeat('m', 501)), 'ERRO 23514'], -- motivo longo demais
      [format('%s, ''tier_1'', 12, %L', ca, repeat('m', 500)), ''],
      [format('%s, ''tier_1'', null', ca), 'ERRO 23514'],                     -- tirar sem motivo
      [format('%s, ''tier_1'', null, ''ensaio''', ca), ''],
      [format('%s, ''tier_1'', null, ''ensaio''', ca), 'ERRO P0002'],         -- nada para tirar
      [format('%s, ''tier_1'', 9, %L', ca, repeat('m', 501)), 'ERRO 23514'],  -- motivo longo demais na primeira meta
      [format('%s, ''tier_1'', 9', ca), ''],                                  -- de novo a primeira: sem motivo
      [format('%s, ''tier_3'', 5, ''do contrato''', ca), ''],                 -- a primeira aceita motivo
      [format('%s, ''porta_voz'', 5', ca), 'ERRO 23514'],
      [format('%s, ''Tier_1'', 5', ca), 'ERRO 23514'],
      [format('%s, '' tier_3'', 5', ca), 'ERRO 23514'],
      [format('%s, '''', 5', ca), 'ERRO 23514'],
      [format('%s, null, 5', ca), 'ERRO 23502'],
      [format('%s, ''backlinks'', 0', ca), 'ERRO 23514'],
      [format('%s, ''backlinks'', -3', ca), 'ERRO 23514'],
      [format('%s, ''backlinks'', 100001', ca), 'ERRO 23514'],
      [format('%s, ''backlinks'', 1', ca), ''],
      [format('%s, ''tier_2_regional'', 100000', ca), ''],
      [format('%s, ''tier_2_especializado'', 7', ca), ''],
      ['0, ''total'', 5', 'ERRO P0002'],
      ['null, ''total'', 5', 'ERRO P0002']] loop
    t := pg_temp.mb(format('select clipping.definir_meta(%s)::text', caso[1]));
    if t <> caso[2] then falhas := falhas || format(' definir_meta(%s) deu %s;', left(caso[1], 50), t); end if;
  end loop;
  t := pg_temp.metas('teste-clip9-a');
  if t <> '2026-07-01|2026-09-30|3|backlinks|1|0.3333|true;2026-07-01|2026-09-30|3|entrevistas|4|1.3333|true;'
          '2026-07-01|2026-09-30|3|tier_1|9|3.0000|false;2026-07-01|2026-09-30|3|tier_2|18|6.0000|false;'
          '2026-07-01|2026-09-30|3|tier_2_especializado|7|2.3333|false;2026-07-01|2026-09-30|3|tier_2_regional|100000|33333.3333|false;'
          '2026-07-01|2026-09-30|3|tier_3|5|1.6667|true;2026-07-01|2026-09-30|3|total|36|12.0000|false' then
    falhas := falhas || ' estado final=' || t || ';';
  end if;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10: o histórico, linha a linha
  falhas := '';
  h1 := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-h'', ''2026-01-01'', ''2026-06-30'')::text')::bigint;
  foreach x in array array[
      format('definir_meta(%s, ''total'', 60)', h1),
      format('definir_meta(%s, ''total'', 48, ''  aditivo de teste  '')', h1),
      format('corrigir_ciclo(%s, ''2026-01-01'', ''2026-03-31'', ''contrato de teste virou trimestral'')', h1),
      format('definir_meta(%s, ''tier_1'', 6)', h1),   -- sem motivo: o da correção de cima não pode vir junto
      format('definir_meta(%s, ''tier_1'', null, ''cadastrada por engano'')', h1),
      format('excluir_ciclo(%s, ''ciclo no cliente errado'')', h1)] loop
    t := pg_temp.mb('select clipping.' || x || '::text');
    if t not in ('', h1::text) then falhas := falhas || format(' %s deu %s;', left(x, 40), t); end if;
  end loop;
  -- direto, como dono: entra com origem "direto", sem autor e sem o motivo da exclusão de cima
  h2 := pg_temp.dono('insert into clipping.ciclos (marca, inicio, fim) values (''teste-clip9-h'', ''2026-07-01'', ''2026-09-30'') returning id::text')::bigint;
  t := pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-h'', ''backlinks'', 3) returning ''''', h2));
  if t <> '' then falhas := falhas || ' meta direta=' || t || ';'; end if;
  hist := pg_temp.historico('teste-clip9-h', h1, h2);
  if hist[1:6] is distinct from array[
      'ciclo|app|c1|-|-|-|-|-|2026-01-01|2026-06-30|-',
      'meta|app|c1|total|-|60|-|-|-|-|-',
      'meta|app|c1|total|60|48|-|-|-|-|aditivo de teste',
      'ciclo|app|c1|-|-|-|2026-01-01|2026-06-30|2026-01-01|2026-03-31|contrato de teste virou trimestral',
      'meta|app|c1|tier_1|-|6|-|-|-|-|-',
      'meta|app|c1|tier_1|6|-|-|-|-|-|cadastrada por engano'] then
    falhas := falhas || ' as 6 primeiras=' || array_to_string(hist[1:6], ' # ') || ';';
  end if;
  -- a exclusão: o ciclo e a meta que saiu com ele, na ordem em que os gatilhos gravarem
  if (select array_agg(l order by l) from unnest(hist[7:8]) l) is distinct from array[
      'ciclo|app|c1|-|-|-|2026-01-01|2026-03-31|-|-|ciclo no cliente errado',
      'meta|app|c1|total|48|-|-|-|-|-|ciclo no cliente errado'] then
    falhas := falhas || ' a exclusão=' || array_to_string(hist[7:8], ' # ') || ';';
  end if;
  if hist[9:] is distinct from array[
      'ciclo|direto|c2|-|-|-|-|-|2026-07-01|2026-09-30|-',
      'meta|direto|c2|backlinks|-|3|-|-|-|-|-'] then
    falhas := falhas || ' as diretas=' || array_to_string(hist[9:], ' # ') || ';';
  end if;
  if (select count(*) filter (where h.origem = 'app' and h.mudado_por = u_membro) || '/' || count(*) filter (where h.origem = 'direto' and h.mudado_por is null)
        from clipping.meta_historico h where h.marca = 'teste-clip9-h') <> '8/2' then
    falhas := falhas || ' quem mudou;';
  end if;
  if exists (select 1 from clipping.ciclos c where c.id = h1) or exists (select 1 from clipping.metas m where m.ciclo_id = h1)
     or exists (select 1 from clipping.ciclo_meses cm where cm.ciclo_id = h1) then
    falhas := falhas || ' o ciclo excluído deixou resto;';
  end if;
  -- o motivo de uma mudança não passa para a seguinte na mesma transação: nem para a escrita direta do dono, nem para
  -- o ciclo novo pela rota, mesmo com a variável posta à mão antes
  select max(h.id) into hm from clipping.meta_historico h;
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-12-31'', ''motivo só da correção'')::text', h2))
    || '/' || pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-h'', ''tier_1'', 5) returning ''''', h2))
    || '/' || pg_temp.mb(format('select clipping.definir_meta(%s, ''tier_1'', 6, ''motivo só da troca'')::text', h2))
    || '/' || pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-h'', ''tier_3'', 2) returning ''''', h2))
    || '/' || pg_temp.mb('select set_config(''clipping.motivo'', ''posto à mão'', true)');
  h3 := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-h'', ''2027-01-01'', ''2027-03-31'')::text')::bigint;
  if t <> h2::text || '////posto à mão'
     or (select string_agg(coalesce(h.motivo, '-'), '#' order by h.id) from clipping.meta_historico h where h.marca = 'teste-clip9-h' and h.id > hm)
        is distinct from 'motivo só da correção#-#motivo só da troca#-#-' then
    falhas := falhas || ' o motivo vazou=' || t || ';';
  end if;
  -- motivo só de branco posto à mão pelo dono (espaço duro, tab) entra no histórico como sem motivo
  select max(h.id) into hm from clipping.meta_historico h;
  t := pg_temp.dono('select set_config(''clipping.motivo'', chr(160) || chr(9) || chr(8239) || chr(8206), true) is not null')
    || pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-h'', ''total'', 4) returning ''''', h3))
    || pg_temp.dono('select set_config(''clipping.motivo'', '''', true)');
  if (select count(*) || '/' || count(h.motivo) from clipping.meta_historico h where h.id > hm) <> '1/0' then
    falhas := falhas || ' motivo só de branco foi para o histórico (' || t || ');';
  end if;
  -- motivo longo demais posto à mão pelo dono entra cortado em 500
  t := pg_temp.dono(format('select set_config(''clipping.motivo'', %L, true) is not null', repeat('n', 600)))
    || pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-h'', ''tier_2'', 4) returning ''''', h3))
    || pg_temp.dono('select set_config(''clipping.motivo'', '''', true)');
  if (select length(h.motivo) from clipping.meta_historico h order by h.id desc limit 1) is distinct from 500 then
    falhas := falhas || ' motivo de 600 não foi cortado (' || t || ');';
  end if;
  -- origem e objeto só aceitam os valores da lista
  foreach x in array array['''x'', ''ciclo'', null', '''app '', ''ciclo'', null', '''direto'', ''outro'', null', '''direto'', ''Meta'', null'] loop
    t := pg_temp.dono(format('insert into clipping.meta_historico (marca, ciclo_id, origem, objeto, indicador) values (''teste-clip9-h'', %s, %s) returning ''entrou''', h2, x));
    if t <> 'ERRO 23514' then falhas := falhas || format(' histórico com valor fora da lista [%s] deu %s;', x, t); end if;
  end loop;
  -- o histórico tem forma: linha de ciclo sem indicador, linha de meta com indicador (escrita direta do dono)
  foreach x in array array['''ciclo'', ''total''', '''meta'', null'] loop
    t := pg_temp.dono(format('insert into clipping.meta_historico (origem, marca, ciclo_id, objeto, indicador) values (''direto'', ''teste-clip9-h'', %s, %s) returning ''entrou''', h2, x));
    if t <> 'ERRO 23514' then falhas := falhas || format(' histórico fora da forma [%s] deu %s;', x, t); end if;
  end loop;
  -- atualizado_em é do gatilho, e a leitura devolve as datas da meta, não as do ciclo; nada disso é mudança para o histórico
  select count(*) into hn from clipping.meta_historico;
  t := pg_temp.dono(format('update clipping.ciclos set criado_em = ''2002-02-02'', atualizado_em = ''2002-02-02'' where id = %s returning (atualizado_em = now())::text', h2))
    || pg_temp.dono(format('update clipping.metas set criado_em = ''2001-01-01'', atualizado_em = ''2001-01-01'' where ciclo_id = %s and indicador = ''backlinks'' returning (atualizado_em = now())::text', h2))
    || pg_temp.mb('select (l.criado_em = ''2001-01-01'')::text || (l.atualizado_em = now())::text from clipping.listar_metas(''teste-clip9-h'') l where l.indicador = ''backlinks''');
  if t <> 'truetruetruetrue' then falhas := falhas || ' datas=' || t || ';'; end if;
  if (select count(*) from clipping.meta_historico) <> hn then falhas := falhas || ' mudança sem mudança foi para o histórico;'; end if;
  r := r || jsonb_build_object('c10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c11: o histórico só cresce, e nada sai por truncate
  falhas := '';
  select count(*) into n_hist from clipping.meta_historico;
  foreach x in array array[
      'update clipping.meta_historico set motivo = ''outro'' where marca = ''teste-clip9-h'' returning ''mudou''',
      'update clipping.meta_historico set valor_depois = 1 returning ''mudou''',
      'delete from clipping.meta_historico where marca = ''teste-clip9-h'' returning ''apagou''',
      'truncate clipping.meta_historico',
      'truncate clipping.metas',
      'truncate clipping.ciclo_meses',
      'truncate clipping.ciclos cascade',
      'truncate clipping.ciclos, clipping.ciclo_meses, clipping.metas'] loop
    t := pg_temp.dono(x);
    if t <> 'ERRO 42501' then falhas := falhas || format(' [%s] deu %s;', x, t); end if;
  end loop;
  if (select count(*) from clipping.meta_historico) <> n_hist or (select count(*) from clipping.meta_historico where motivo = 'outro') <> 0
     or (select count(*) from clipping.metas) = 0 or pg_temp.espelho() <> 'ok' then
    falhas := falhas || ' algo mudou;';
  end if;
  r := r || jsonb_build_object('c11', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c12: quem não é membro
  falhas := '';
  antes := pg_temp.metas('teste-clip9-a') || ' ' || (select count(*) from clipping.ciclos) || ' ' || (select count(*) from clipping.meta_historico);
  foreach x in array array[u_fora::text, u_senha::text, null] loop
    u := x::uuid;
    foreach caso slice 1 in array array[
        ['select clipping.definir_ciclo(''teste-clip9-v'', ''2026-07-01'', ''2026-09-30'')::text', 'ERRO 42501'],
        [format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-12-31'', ''ensaio'')::text', ca), 'ERRO 42501'],
        [format('select clipping.excluir_ciclo(%s, ''ensaio'')::text', ca), 'ERRO 42501'],
        [format('select clipping.definir_meta(%s, ''total'', 1, ''ensaio'')::text', ca), 'ERRO 42501'],
        [format('select clipping.definir_meta(%s, ''total'', null, ''ensaio'')::text', ca), 'ERRO 42501'],
        ['select count(*)::text from clipping.listar_metas(''teste-clip9-a'')', '0'],
        ['select count(*)::text from clipping.listar_historico_de_metas(''teste-clip9-a'')', '0']] loop
      t := pg_temp.um(caso[1], 'authenticated', u);
      if t <> caso[2] then falhas := falhas || format(' conta %s [%s] deu %s;', coalesce(x, 'nenhuma'), left(caso[1], 45), t); end if;
    end loop;
  end loop;
  foreach x in array array['anon', 'service_role'] loop
    foreach caso slice 1 in array array[
        ['select clipping.definir_ciclo(''teste-clip9-v'', ''2026-07-01'', ''2026-09-30'')::text'],
        [format('select clipping.corrigir_ciclo(%s, ''2026-07-01'', ''2026-12-31'', ''ensaio'')::text', ca)],
        [format('select clipping.excluir_ciclo(%s, ''ensaio'')::text', ca)],
        [format('select clipping.definir_meta(%s, ''total'', 1, ''ensaio'')::text', ca)],
        ['select count(*)::text from clipping.listar_metas(''teste-clip9-a'')'],
        ['select count(*)::text from clipping.listar_historico_de_metas(''teste-clip9-a'')'],
        ['select clipping.motivo_da_mudanca(''ensaio'', false)::text']] loop
      t := pg_temp.um(caso[1], x, null);
      if t <> 'ERRO 42501' then falhas := falhas || format(' %s [%s] deu %s;', x, left(caso[1], 45), t); end if;
    end loop;
  end loop;
  -- as internas, nem o membro
  foreach x in array array['select clipping.motivo_da_mudanca(''ensaio'', false)::text', 'select clipping.manter_ciclo_meses()::text',
                           'select clipping.gravar_meta_historico()::text', 'select clipping.guardar_historico_das_metas()::text',
                           'select clipping.marcar_quem_mudou()::text'] loop
    t := pg_temp.mb(x);
    if t <> 'ERRO 42501' then falhas := falhas || format(' membro [%s] deu %s;', x, t); end if;
  end loop;
  -- direto nas tabelas: ninguém, nem o membro
  foreach tab in array tabelas loop
    foreach x in array array['authenticated', 'anon', 'service_role'] loop
      t := pg_temp.um(format('select count(*)::text from clipping.%I', tab), x, case when x = 'authenticated' then u_membro end);
      if t <> 'ERRO 42501' then falhas := falhas || format(' %s lê %s: %s;', x, tab, t); end if;
      t := pg_temp.um(format('delete from clipping.%I returning ''apagou''', tab), x, case when x = 'authenticated' then u_membro end);
      if t <> 'ERRO 42501' then falhas := falhas || format(' %s apaga %s: %s;', x, tab, t); end if;
    end loop;
  end loop;
  foreach x in array array['authenticated', 'service_role'] loop
    t := pg_temp.um('insert into clipping.ciclos (marca, inicio, fim) values (''teste-clip9-v'', ''2026-07-01'', ''2026-09-30'') returning ''entrou''',
                    x, case when x = 'authenticated' then u_membro end);
    if t <> 'ERRO 42501' then falhas := falhas || format(' %s insere ciclo: %s;', x, t); end if;
    t := pg_temp.um(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-b'', ''tier_3'', 9) returning ''entrou''', cb),
                    x, case when x = 'authenticated' then u_membro end);
    if t <> 'ERRO 42501' then falhas := falhas || format(' %s insere meta: %s;', x, t); end if;
    t := pg_temp.um('update clipping.metas set valor = 1 returning ''mudou''', x, case when x = 'authenticated' then u_membro end);
    if t <> 'ERRO 42501' then falhas := falhas || format(' %s muda meta: %s;', x, t); end if;
  end loop;
  if antes <> pg_temp.metas('teste-clip9-a') || ' ' || (select count(*) from clipping.ciclos) || ' ' || (select count(*) from clipping.meta_historico) then
    falhas := falhas || ' algo foi gravado;';
  end if;
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c13: a correção vale para o ciclo inteiro, e a leitura é só do cliente pedido
  falhas := '';
  cr := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-r'', ''2026-01-01'', ''2026-06-30'')::text')::bigint;
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 60)::text', cr)) || pg_temp.mb(format('select clipping.definir_meta(%s, ''tier_1'', 20)::text', cr));
  if t <> '' or pg_temp.metas('teste-clip9-r') <> '2026-01-01|2026-06-30|6|tier_1|20|3.3333|false;2026-01-01|2026-06-30|6|total|60|10.0000|false' then
    falhas := falhas || ' antes=' || t || pg_temp.metas('teste-clip9-r') || ';';
  end if;
  antes := pg_temp.metas('teste-clip9-a') || '#' || pg_temp.metas('teste-clip9-b') || '#' || pg_temp.metas('teste-clip9-o');
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 48, ''ensaio'')::text', cr));
  if t <> '' or pg_temp.metas('teste-clip9-r') <> '2026-01-01|2026-06-30|6|tier_1|20|3.3333|false;2026-01-01|2026-06-30|6|total|48|8.0000|false' then
    falhas := falhas || ' meta trocada=' || t || pg_temp.metas('teste-clip9-r') || ';';
  end if;
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', ''2026-12-31'', ''ensaio'')::text', cr));
  if t <> cr::text or pg_temp.metas('teste-clip9-r') <> '2026-01-01|2026-12-31|12|tier_1|20|1.6667|true;2026-01-01|2026-12-31|12|total|48|4.0000|false' then
    falhas := falhas || ' período corrigido=' || t || pg_temp.metas('teste-clip9-r') || ';';
  end if;
  foreach caso slice 1 in array array[
      [format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', ''2026-12-31'', ''ensaio'')::text', cr), 'ERRO 23514'],   -- o mesmo período
      [format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', ''2026-06-30'', null)::text', cr), 'ERRO 23514'],          -- sem motivo
      [format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', ''2026-06-30'', '' '')::text', cr), 'ERRO 23514'],
      [format('select clipping.corrigir_ciclo(%s, ''2026-01-15'', ''2026-06-30'', ''ensaio'')::text', cr), 'ERRO 23514'],    -- fora da forma
      [format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', null, ''ensaio'')::text', cr), 'ERRO 23502'],
      ['select clipping.corrigir_ciclo(0, ''2026-01-01'', ''2026-06-30'', ''ensaio'')::text', 'ERRO P0002'],
      [format('select clipping.excluir_ciclo(%s, null)::text', cr), 'ERRO 23514'],
      [format('select clipping.excluir_ciclo(%s, '''')::text', cr), 'ERRO 23514'],
      ['select clipping.excluir_ciclo(0, ''ensaio'')::text', 'ERRO P0002']] loop
    t := pg_temp.mb(caso[1]);
    if t <> caso[2] then falhas := falhas || format(' [%s] deu %s;', left(caso[1], 70), t); end if;
  end loop;
  if pg_temp.metas('teste-clip9-r') <> '2026-01-01|2026-12-31|12|tier_1|20|1.6667|true;2026-01-01|2026-12-31|12|total|48|4.0000|false' then
    falhas := falhas || ' as recusas mexeram;';
  end if;
  if (select (c.criado_por = u_membro and c.atualizado_por = u_membro)::text from clipping.ciclos c where c.id = cr) is distinct from 'true'
     or (select string_agg(m.indicador || (m.criado_por = u_membro)::text || coalesce((m.atualizado_por = u_membro)::text, 'nulo'), ' ' order by m.indicador)
           from clipping.metas m where m.ciclo_id = cr) is distinct from 'tier_1truenulo totaltruetrue' then
    falhas := falhas || ' autor;';
  end if;
  if antes <> pg_temp.metas('teste-clip9-a') || '#' || pg_temp.metas('teste-clip9-b') || '#' || pg_temp.metas('teste-clip9-o') then
    falhas := falhas || ' mexeu em outro cliente;';
  end if;
  foreach x in array array['''nao-existe''', 'null'] loop
    t := pg_temp.mb(format('select count(*)::text from clipping.listar_metas(%s)', x))
      || pg_temp.mb(format('select count(*)::text from clipping.listar_historico_de_metas(%s)', x));
    if t <> '00' then falhas := falhas || format(' marca %s lê %s;', x, t); end if;
  end loop;
  if pg_temp.mb('select count(*)::text from clipping.listar_historico_de_metas(''teste-clip9-r'')') <> '5'
     or pg_temp.mb('select count(*)::text from clipping.listar_metas(''teste-clip9-o'')') <> '3' then
    falhas := falhas || ' contagem por cliente;';
  end if;
  -- só o início muda, e o histórico registra
  t := pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-02-01'', ''2026-12-31'', ''só o início'')::text', cr));
  if t <> cr::text or (select h.inicio_antes || ' ' || h.inicio_depois || ' ' || h.motivo from clipping.meta_historico h where h.ciclo_id = cr order by h.id desc limit 1)
     is distinct from '2026-01-01 2026-02-01 só o início' then falhas := falhas || ' correção só do início;'; end if;
  -- a correção não mexe na data do cadastro, nem do ciclo nem da meta
  t := pg_temp.dono(format('update clipping.ciclos set criado_em = ''2002-02-02'' where id = %s returning ''''', cr))
    || pg_temp.dono(format('update clipping.metas set criado_em = ''2001-01-01'' where ciclo_id = %s and indicador = ''total'' returning ''''', cr))
    || pg_temp.mb(format('select clipping.corrigir_ciclo(%s, ''2026-03-01'', ''2026-12-31'', ''ensaio'')::text', cr))
    || pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 47, ''ensaio'')::text', cr));
  if t <> cr::text
     or (select c.criado_em from clipping.ciclos c where c.id = cr and c.inicio = '2026-03-01') is distinct from '2002-02-02'::timestamptz
     or (select m.criado_em from clipping.metas m where m.ciclo_id = cr and m.indicador = 'total' and m.valor = 47) is distinct from '2001-01-01'::timestamptz then
    falhas := falhas || ' a correção mexeu na data do cadastro=' || t || ';';
  end if;
  -- direto na tabela, só o início muda, com a conta de outra pessoa escrita à mão: quem corrigiu sai nulo
  if (select c.atualizado_por from clipping.ciclos c where c.id = cr) is distinct from u_membro then falhas := falhas || ' preparo do início direto;'; end if;
  t := pg_temp.dono(format('update clipping.ciclos set inicio = ''2026-04-01'', atualizado_por = %L where id = %s returning ''mudou''', u_fora, cr));
  if t <> 'mudou' or (select c.inicio || ' ' || coalesce(c.atualizado_por::text, 'nulo') from clipping.ciclos c where c.id = cr) is distinct from '2026-04-01 nulo' then
    falhas := falhas || ' início direto=' || t || ';';
  end if;
  -- trocar e tirar mexem só no ciclo pedido, mesmo com o indicador em outro ciclo do mesmo cliente
  antes := pg_temp.metas('teste-clip9-b');
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 3, ''ensaio'')::text', c1m));
  if t <> '' or (select m.valor from clipping.metas m where m.ciclo_id = c24 and m.indicador = 'total') is distinct from 47 then falhas := falhas || ' a troca foi a outro ciclo;'; end if;
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', null, ''ensaio'')::text', c1m));
  if t <> '' or (select m.valor from clipping.metas m where m.ciclo_id = c24 and m.indicador = 'total') is distinct from 47
     or antes is distinct from pg_temp.metas('teste-clip9-b') then falhas := falhas || ' a retirada foi a outro ciclo;'; end if;
  -- quando: a hora gravada é a da mudança, e a leitura devolve a gravada
  if exists (select 1 from clipping.meta_historico h where h.mudado_em <> now()) then falhas := falhas || ' hora da mudança;'; end if;
  insert into clipping.meta_historico (mudado_em, origem, objeto, marca, ciclo_id) values ('2001-01-01', 'direto', 'ciclo', 'teste-clip9-v', 0);
  if pg_temp.mb('select (h.mudado_em = ''2001-01-01'')::text from clipping.listar_historico_de_metas(''teste-clip9-v'') h') <> 'true' then falhas := falhas || ' hora na leitura;'; end if;
  if (select max(length(h.motivo)) from clipping.meta_historico h where h.ciclo_id = ca) is distinct from 500 then falhas := falhas || ' motivo cortado;'; end if;
  r := r || jsonb_build_object('c13', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c14: o espelho no fim, e o que prende o ciclo ao cliente
  falhas := '';
  if pg_temp.espelho() <> 'ok' then falhas := falhas || ' espelho=' || pg_temp.espelho() || ';'; end if;
  if (select count(*) from clipping.ciclo_meses) <> (select sum(c.meses) from clipping.ciclos c) then falhas := falhas || ' total de meses;'; end if;
  foreach caso slice 1 in array array[
      [format('update clipping.ciclos set marca = ''teste-clip9-v'' where id = %s returning ''mudou''', cr), 'ERRO 23503'],
      [format('update clipping.ciclos set marca = ''teste-clip9-v'' where id = %s returning ''mudou''', o0), 'ERRO 23503'],
      ['delete from clipping.clientes where marca = ''teste-clip9-o'' returning ''apagou''', 'ERRO 23503'],
      [format('update clipping.ciclo_meses set mes = ''2026-01-15'' where ciclo_id = %s returning ''mudou''', cr), 'ERRO 23514']] loop
    t := pg_temp.dono(caso[1]);
    if t <> caso[2] then falhas := falhas || format(' [%s] deu %s;', left(caso[1], 70), t); end if;
  end loop;
  -- o dono apaga o ciclo direto: meses e metas saem juntos, e o histórico registra
  select count(*) into n_hist from clipping.meta_historico where marca = 'teste-clip9-r';
  t := pg_temp.dono(format('delete from clipping.ciclos where id = %s returning ''apagou''', cr));
  if t <> 'apagou' or exists (select 1 from clipping.metas m where m.ciclo_id = cr) or exists (select 1 from clipping.ciclo_meses cm where cm.ciclo_id = cr)
     or (select count(*) from clipping.meta_historico where marca = 'teste-clip9-r') <> n_hist + 3 or pg_temp.espelho() <> 'ok' then
    falhas := falhas || ' delete direto=' || t || ';';
  end if;
  r := r || jsonb_build_object('c14', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c15: quem cadastrou e quem corrigiu saem pelo e-mail da conta, só para membro
  falhas := '';
  insert into clipping.clientes (marca, nome) values ('teste-clip9-q', 'Teste clip9 Q');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_outro, 'Teste-Clip9-Outro@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_outro, 'google', 'teste-9-4',
     '{"email": "teste-clip9-outro@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  cq := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-q'', ''2026-01-01'', ''2026-03-31'')::text')::bigint;
  -- o membro cadastra a total; a outra conta corrige a total e cadastra a tier_1; o dono grava a backlinks sem conta
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 10)::text', cq))
    || '|' || pg_temp.um(format('select clipping.definir_meta(%s, ''total'', 12, ''ajuste do contrato'')::text', cq), 'authenticated', u_outro)
    || '|' || pg_temp.um(format('select clipping.definir_meta(%s, ''tier_1'', 3)::text', cq), 'authenticated', u_outro)
    || '|' || pg_temp.dono(format('insert into clipping.metas (ciclo_id, marca, indicador, valor) values (%s, ''teste-clip9-q'', ''backlinks'', 2) returning ''entrou''', cq));
  if t like '%ERRO%' or t not like '%|entrou' then falhas := falhas || ' preparo=' || t || ';'; end if;
  foreach u in array array[u_membro, u_outro] loop
    t := pg_temp.um(pg_temp.sql_autores_das_metas(), 'authenticated', u);
    if t <> 'backlinks|-|-;tier_1|teste-clip9-outro@motim.cc|-;total|teste-clip9@motim.cc|teste-clip9-outro@motim.cc' then
      falhas := falhas || ' metas=' || t || ';';
    end if;
    t := pg_temp.um(pg_temp.sql_autores_do_historico(), 'authenticated', u);
    if t <> 'ciclo|-|teste-clip9@motim.cc;meta|total|teste-clip9@motim.cc;meta|total|teste-clip9-outro@motim.cc;meta|tier_1|teste-clip9-outro@motim.cc;meta|backlinks|-' then
      falhas := falhas || ' histórico=' || t || ';';
    end if;
  end loop;
  -- quem não é membro não recebe linha nenhuma, e com ela nenhum e-mail
  foreach u in array array[u_fora, u_senha, null::uuid] loop
    t := pg_temp.um('select count(*)::text from clipping.listar_metas(''teste-clip9-q'')', 'authenticated', u)
      || pg_temp.um('select count(*)::text from clipping.listar_historico_de_metas(''teste-clip9-q'')', 'authenticated', u);
    if t <> '00' then falhas := falhas || format(' não membro %s lê %s;', coalesce(u::text, 'sem conta'), t); end if;
  end loop;
  -- a conta apagada some da leitura, o id continua gravado e o resto não muda
  delete from auth.identities where user_id = u_outro;
  delete from auth.users where id = u_outro;
  t := pg_temp.mb(pg_temp.sql_autores_das_metas());
  if t <> 'backlinks|-|-;tier_1|-|-;total|teste-clip9@motim.cc|-' then falhas := falhas || ' metas sem a conta=' || t || ';'; end if;
  t := pg_temp.mb(pg_temp.sql_autores_do_historico());
  if t <> 'ciclo|-|teste-clip9@motim.cc;meta|total|teste-clip9@motim.cc;meta|total|-;meta|tier_1|-;meta|backlinks|-' then
    falhas := falhas || ' histórico sem a conta=' || t || ';';
  end if;
  if (select count(*) filter (where m.criado_por = u_outro) || '/' || count(*) filter (where m.atualizado_por = u_outro) from clipping.metas m where m.ciclo_id = cq)
       || '/' || (select count(*) from clipping.meta_historico h where h.ciclo_id = cq and h.mudado_por = u_outro) <> '1/1/2' then
    falhas := falhas || ' o id de quem mudou não ficou;';
  end if;
  r := r || jsonb_build_object('c15', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c16: quem corrigiu é quem gravou a última correção, por qualquer caminho
  falhas := '';
  insert into clipping.clientes (marca, nome) values ('teste-clip9-w', 'Teste clip9 W');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_ana, 'teste-clip9-ana@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_ana, 'google', 'teste-9-5',
     '{"email": "teste-clip9-ana@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  cw := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-w'', ''2026-01-01'', ''2026-03-31'')::text')::bigint;
  cw2 := pg_temp.mb('select clipping.definir_ciclo(''teste-clip9-w'', ''2026-07-01'', ''2026-09-30'')::text')::bigint;
  q := format('select coalesce(string_agg(concat_ws(''|'', l.indicador, l.valor, coalesce(l.criado_por_email, ''-''), coalesce(l.atualizado_por_email, ''-'')), '';'' order by l.indicador collate "C"), '''') '
           || 'from clipping.listar_metas(''teste-clip9-w'') l where l.ciclo_id = %s', cw);
  -- o membro cadastra, a outra conta corrige: quem cadastrou fica, quem corrigiu é a outra conta
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 10)::text', cw))
    || pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 5)::text', cw2))
    || pg_temp.um(format('select clipping.definir_meta(%s, ''total'', 21, ''ajuste'')::text', cw), 'authenticated', u_ana)
    || pg_temp.um(format('select clipping.definir_meta(%s, ''tier_1'', 3)::text', cw), 'authenticated', u_ana);
  if t <> '' or pg_temp.mb(q) <> 'tier_1|3|teste-clip9-ana@motim.cc|-;total|21|teste-clip9@motim.cc|teste-clip9-ana@motim.cc' then
    falhas := falhas || ' pela rota=' || t || pg_temp.mb(q) || ';';
  end if;
  -- o dono corrige direto, sem conta: a leitura não atribui a correção a ninguém, e o histórico concorda
  t := pg_temp.dono(format('update clipping.metas set valor = 99 where ciclo_id = %s and indicador = ''total'' returning ''''', cw));
  if t <> '' or pg_temp.mb(q) <> 'tier_1|3|teste-clip9-ana@motim.cc|-;total|99|teste-clip9@motim.cc|-'
     or (select h.origem || '|' || h.valor_antes || '|' || h.valor_depois || '|' || coalesce(h.mudado_por::text, '-') from clipping.meta_historico h
          where h.ciclo_id = cw order by h.id desc limit 1) is distinct from 'direto|21|99|-' then
    falhas := falhas || ' direto=' || t || pg_temp.mb(q) || ';';
  end if;
  -- nem tentando gravar a conta de outra pessoa
  t := pg_temp.dono(format('update clipping.metas set valor = 98, atualizado_por = %L where ciclo_id = %s and indicador = ''total'' returning ''''', u_ana, cw));
  if t <> '' or pg_temp.mb(q) <> 'tier_1|3|teste-clip9-ana@motim.cc|-;total|98|teste-clip9@motim.cc|-' then
    falhas := falhas || ' direto com a conta de outro=' || t || pg_temp.mb(q) || ';';
  end if;
  -- a correção seguinte, pela rota, volta a ter autor
  t := pg_temp.mb(format('select clipping.definir_meta(%s, ''total'', 30, ''volta'')::text', cw));
  if t <> '' or pg_temp.mb(q) <> 'tier_1|3|teste-clip9-ana@motim.cc|-;total|30|teste-clip9@motim.cc|teste-clip9@motim.cc' then
    falhas := falhas || ' de volta pela rota=' || t || pg_temp.mb(q) || ';';
  end if;
  -- o ciclo: quem cadastrou fica, quem corrigiu é quem corrigiu; direto, ninguém; o recém-criado não tem quem corrigiu
  t := pg_temp.um(format('select clipping.corrigir_ciclo(%s, ''2026-01-01'', ''2026-04-30'', ''estica'')::text', cw), 'authenticated', u_ana);
  if t <> cw::text or (select (c.criado_por = u_membro and c.atualizado_por = u_ana)::text from clipping.ciclos c where c.id = cw) is distinct from 'true' then
    falhas := falhas || ' ciclo pela rota=' || t || ';';
  end if;
  t := pg_temp.dono(format('update clipping.ciclos set fim = ''2026-05-31'', atualizado_por = %L where id = %s returning ''''', u_ana, cw));
  if t <> '' or (select (c.criado_por = u_membro and c.atualizado_por is null)::text from clipping.ciclos c where c.id = cw) is distinct from 'true'
     or (select (c.criado_por = u_membro and c.atualizado_por is null)::text from clipping.ciclos c where c.id = cw2) is distinct from 'true' then
    falhas := falhas || ' ciclo direto=' || t || ';';
  end if;
  -- conta marcada como apagada (deleted_at) sai sem e-mail nas duas leituras; as outras linhas não mudam
  t := pg_temp.um(format('select clipping.definir_meta(%s, ''total'', 31, ''de novo'')::text', cw), 'authenticated', u_ana);
  x := 'select count(*) filter (where h.mudado_por_email is null) || ''/'' || count(*) from clipping.listar_historico_de_metas(''teste-clip9-w'') h';
  if t <> '' or pg_temp.mb(q) <> 'tier_1|3|teste-clip9-ana@motim.cc|-;total|31|teste-clip9@motim.cc|teste-clip9-ana@motim.cc' or pg_temp.mb(x) <> '3/12' then
    falhas := falhas || ' antes de apagar=' || t || pg_temp.mb(q) || ' ' || pg_temp.mb(x) || ';';
  end if;
  update auth.users set deleted_at = now() where id = u_ana;
  if pg_temp.mb(q) <> 'tier_1|3|-|-;total|31|teste-clip9@motim.cc|-' or pg_temp.mb(x) <> '7/12' then
    falhas := falhas || ' conta com deleted_at=' || pg_temp.mb(q) || ' ' || pg_temp.mb(x) || ';';
  end if;
  -- excluir um ciclo leva só ele: o outro ciclo do cliente fica, com a meta
  t := pg_temp.mb(format('select clipping.excluir_ciclo(%s, ''fim do ensaio'')::text', cw));
  if t <> '' or (select string_agg(c.id::text, ',') from clipping.ciclos c where c.marca = 'teste-clip9-w') is distinct from cw2::text
     or (select count(*) from clipping.metas m where m.ciclo_id = cw2) <> 1 or pg_temp.espelho() <> 'ok' then
    falhas := falhas || ' excluir levou outro ciclo=' || t || ';';
  end if;
  r := r || jsonb_build_object('c16', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_9: %', r;
end;
$t$;
