-- Ensaio da migração saas_clipping_5_entrevista_porta_voz_pauta (MOT-512): a participação do cliente na matéria, os
-- porta-vozes com papel, as pautas com origem, e quem lê e quem escreve.
-- Roda num banco com a saas_geo_1 a saas_geo_4 e a saas_clipping_1 a saas_clipping_5, com ou sem a 6, a 7, a 8 e a 9 (o c2 soma só
-- o que cada uma cria), numa chamada só (o run_local.sh faz isso); o raise do fim desfaz tudo e devolve o resultado de cada caso. Usa só registros de teste: contas
-- teste-clip5*@motim.cc e de um domínio inventado, ids 00000000-0000-4000-8000-0000000f...., clientes "teste-clip5-*".
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 anon e authenticated sem privilégio nenhum em tabela, coluna ou sequência de clipping
--   c2 authenticated executa exatamente as rotas de antes e as 7 novas (e as da 6, da 7, da 8 e da 9, se aplicadas); há uma só incluir_materia e uma só
--      corrigir_materia; anon e public nenhuma; service_role nenhuma das novas nem das recriadas
--   c3 as rotas são security definer (leitura stable, escrita volatile), a interna é security invoker, todas com
--      search_path vazio e dono com bypassrls
--   c4 as 3 tabelas novas com RLS ligada e forçada e uma política de select só para membro; service_role sem nada nelas
--   c5 o critério do card: uma matéria grava entrevista, dois porta-vozes com papéis diferentes e uma pauta
--   c6 a chamada de hoje do app (os 11 argumentos por nome, sem p_indicadores) lança com tudo nulo e corrige sem apagar;
--      chave ausente não muda, null limpa, "porta_vozes" troca a lista
--   c7 quem não é membro (sem conta, outro domínio, conta por senha) recebe 42501 em toda escrita e 0 linhas em toda
--      leitura; anon não executa; nada foi gravado
--   c8 a entrada fora da regra é recusada e não deixa nada: forma, vocabulário, porta-voz e pauta de outro cliente,
--      porta-voz repetido, entrevistado sem entrevista
--   c9 os cadastros: nome repetido (23505 com o id), o mesmo nome noutro cliente entra, correção com autor, inexistente
--      (P0002), cliente inexistente (23503), origem e nome fora da regra (23514)
--   c10 apagar a pessoa: o delete do dono leva as ligações e deixa a matéria; pauta em uso não sai; ligação e pauta de
--      outro cliente direto na tabela dão 23503; service_role não lê nem grava nas tabelas novas
--   c11 o que não muda: listar_materias com as mesmas colunas, e os textos livres porta_voz e pauta depois da correção
--   c12 matéria excluída sai de listar_participacoes e não se corrige (P0002)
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
  return 'ERRO ' || sqlstate || case when d like 'id %' then ' ' || d else '' end;
end;
$$;

-- a linha de uma matéria em listar_participacoes, como membro
create function pg_temp.ver(p_marca text, p_id bigint, p_sub uuid) returns text
language sql
as $$
  select pg_temp.um(format('select coalesce(participacao, ''-'') || ''|'' || coalesce(pauta_id::text, ''-'') || ''|'' || porta_vozes::text'
                           ' from clipping.listar_participacoes(%L) where materia_id = %s', p_marca, p_id), 'authenticated', p_sub);
$$;

-- a chamada do app: os 11 argumentos por nome (app/src/fonte.ts, argumentos), como o PostgREST a monta; p_mais acrescenta
create function pg_temp.chamada(p_funcao text, p_chave text, p_url text, p_mais text default '') returns text
language sql
as $$
  select format('select clipping.%s(%s, p_veiculo => ''Veículo de teste 5'', p_url => %L, p_titulo => ''T'', '
                'p_publicado_em => ''2026-12-01'', p_tipo_conteudo => ''materia'', p_midia => null, p_tier => null, '
                'p_alcance => null, p_alcance_fonte => null, p_backlink => null%s)::text', p_funcao, p_chave, p_url, p_mais);
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000f0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000f0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000f0003';
  a text := 'p_marca => ''teste-clip5-a''';
  pv1 bigint; pv2 bigint; pv_b bigint; pa1 bigint; pa_b bigint; m1 bigint; m2 bigint; m_exc bigint;
  m3 bigint; m4 bigint; m5 bigint; pa3 bigint; pa6 bigint; irma text; t text; x text; falhas text; caso text[]; u uuid; tab text; antes text; depois text;
begin
  insert into clipping.clientes (marca, nome) values ('teste-clip5-a', 'Teste clip5 A'), ('teste-clip5-b', 'Teste clip5 B');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip5@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-clip5@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-clip5-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-f-1',
     '{"email": "teste-clip5@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-f-2',
     '{"email": "teste-clip5@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-f-3',
     '{"email": "teste-clip5-senha@motim.cc", "email_verified": true}', now(), now());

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

  -- c2: um nome por função (duas incluir_materia dariam o nome duas vezes)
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
        and p.proname in ('incluir_materia', 'corrigir_materia', 'gravar_indicadores', 'incluir_porta_voz', 'corrigir_porta_voz',
                          'incluir_pauta', 'corrigir_pauta', 'listar_porta_vozes', 'listar_pautas', 'listar_participacoes', 'nome_limpo');
    select array_agg(f order by f collate "C") into v_esperadas from unnest(array['corrigir_materia', 'corrigir_pauta', 'corrigir_porta_voz', 'definir_setor', 'definir_setor_do_cliente',
                             'definir_tier_cliente', 'definir_tier_setor', 'definir_tier_veiculo', 'incluir_materia', 'incluir_pauta',
                             'incluir_porta_voz', 'listar_clientes', 'listar_materias', 'listar_participacoes', 'listar_pautas',
                             'listar_porta_vozes', 'tier_efetivo']
        || case when to_regclass('clipping.veiculo_audiencia') is not null then array['listar_audiencias'] else '{}' end
        || case when to_regprocedure('clipping.corrigir_site_do_veiculo(text, text)') is not null then array['corrigir_site_do_veiculo'] else '{}' end
        || case when to_regprocedure('clipping.listar_tiers(text)') is not null then array['listar_tiers'] else '{}' end
        || case when to_regclass('clipping.metas') is not null then array['corrigir_ciclo', 'definir_ciclo', 'definir_meta', 'excluir_ciclo', 'listar_historico_de_metas', 'listar_metas'] else '{}' end) f;
    r := r || jsonb_build_object('c2', case
      when v_funcoes = v_esperadas
           and n_fora = 0 and n_servico = 0 then 'ok'
      else format('FALHOU: authenticated=%s anon/public=%s service_role=%s', array_to_string(v_funcoes, ', '), n_fora, n_servico) end);
  end;

  -- c3
  r := r || jsonb_build_object('c3', case when
      (select count(*) from pg_proc p join pg_roles o on o.oid = p.proowner
        where p.pronamespace = 'clipping'::regnamespace and p.proconfig = array['search_path=""'] and o.rolbypassrls
          and ((p.prosecdef and p.provolatile = 's' and p.proname in ('listar_porta_vozes', 'listar_pautas', 'listar_participacoes'))
               or (p.prosecdef and p.provolatile = 'v' and p.proname in ('incluir_materia', 'corrigir_materia', 'incluir_porta_voz',
                   'corrigir_porta_voz', 'incluir_pauta', 'corrigir_pauta'))
               or (not p.prosecdef and p.provolatile = 'v' and p.proname = 'gravar_indicadores')
               or (not p.prosecdef and p.provolatile = 'i' and p.proname = 'nome_limpo'))) = 11
    then 'ok' else 'FALHOU' end);

  -- c4
  falhas := '';
  foreach tab in array array['porta_vozes', 'pautas', 'materia_porta_vozes'] loop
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
  if has_sequence_privilege('service_role', 'clipping.porta_vozes_id_seq', 'usage, select, update')
     or has_sequence_privilege('service_role', 'clipping.pautas_id_seq', 'usage, select, update') then
    falhas := falhas || ' service_role sequência;';
  end if;
  r := r || jsonb_build_object('c4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c5: o critério do card, pelas rotas do app, como membro
  falhas := '';
  pv1 := pg_temp.um('select clipping.incluir_porta_voz(''teste-clip5-a'', '' Pessoa Um '', '' Diretoria '')::text', 'authenticated', u_membro);
  pv2 := pg_temp.um('select clipping.incluir_porta_voz(''teste-clip5-a'', ''Pessoa Dois'')::text', 'authenticated', u_membro);
  pv_b := pg_temp.um('select clipping.incluir_porta_voz(''teste-clip5-b'', ''pessoa um'')::text', 'authenticated', u_membro);
  pa1 := pg_temp.um('select clipping.incluir_pauta(''teste-clip5-a'', '' Pauta Um '', ''proativa'')::text', 'authenticated', u_membro);
  pa_b := pg_temp.um('select clipping.incluir_pauta(''teste-clip5-b'', ''pauta um'', ''espontanea'')::text', 'authenticated', u_membro);
  t := pg_temp.um(pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/1', format(', p_indicadores => %L',
         jsonb_build_object('participacao', 'entrevista', 'pauta_id', pa1, 'porta_vozes', jsonb_build_array(
           jsonb_build_object('id', pv1, 'papel', 'entrevistado'), jsonb_build_object('id', pv2, 'papel', 'mencionado'))))),
         'authenticated', u_membro);
  if t !~ '^\d+$' then
    falhas := falhas || ' incluir=' || t || ';';
  else
    m1 := t;
    t := pg_temp.ver('teste-clip5-a', m1, u_membro);
    if t <> format('entrevista|%s|[{"id": %s, "papel": "entrevistado"}, {"id": %s, "papel": "mencionado"}]', pa1, pv1, pv2) then
      falhas := falhas || ' leitura=' || t || ';';
    end if;
  end if;
  t := pg_temp.um('select string_agg(nome || ''/'' || coalesce(cargo, ''-'') || ''/'' || ativo, '','') from clipping.listar_porta_vozes(''teste-clip5-a'')',
                  'authenticated', u_membro);
  if t <> 'Pessoa Dois/-/true,Pessoa Um/Diretoria/true' then falhas := falhas || ' porta-vozes=' || t || ';'; end if;
  t := pg_temp.um('select string_agg(id || nome || origem || ativa, '','') from clipping.listar_pautas(''teste-clip5-a'')', 'authenticated', u_membro);
  if t <> pa1 || 'Pauta Umproativatrue' then falhas := falhas || ' pautas=' || t || ';'; end if;
  if (select count(*) from clipping.porta_vozes where id in (pv1, pv2) and criado_por = u_membro) <> 2
     or not exists (select 1 from clipping.pautas where id = pa1 and criado_por = u_membro) then
    falhas := falhas || ' criado_por;';
  end if;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6: a chamada de hoje do app, e o que cada chave faz na correção
  falhas := '';
  t := pg_temp.um(pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/2'), 'authenticated', u_membro);
  if t !~ '^\d+$' then
    falhas := falhas || ' incluir sem indicadores=' || t || ';';
  else
    m2 := t;
    t := pg_temp.ver('teste-clip5-a', m2, u_membro);
    if t <> '-|-|[]' then falhas := falhas || ' matéria sem indicadores=' || t || ';'; end if;
  end if;
  -- irmãs: outra matéria do mesmo cliente, com tudo preenchido, não muda quando se corrige a m1
  m3 := pg_temp.um(pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/3', format(
         ', p_indicadores => ''{"participacao": "entrevista", "pauta_id": %s, "porta_vozes": [{"id": %s, "papel": "entrevistado"}]}''', pa1, pv1)), 'authenticated', u_membro);
  pa3 := pg_temp.um('select clipping.incluir_pauta(''teste-clip5-a'', ''A Pauta Tres'', ''reativa'')::text', 'authenticated', u_membro);
  m4 := pg_temp.um(pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/4', format(
         ', p_indicadores => ''{"participacao": "citacao_de_material", "pauta_id": %s}''', pa3)), 'authenticated', u_membro);
  m5 := pg_temp.um(pg_temp.chamada('incluir_materia', 'p_marca => ''teste-clip5-b''', 'https://exemplo5.test/5'), 'authenticated', u_membro);
  pa6 := pg_temp.um('select clipping.incluir_pauta(''teste-clip5-a'', ''Z Pauta'', ''reativa'')::text', 'authenticated', u_membro);
  irma := pg_temp.ver('teste-clip5-a', m3, u_membro);
  t := pg_temp.um('select string_agg(materia_id::text, '','') from clipping.listar_participacoes(''teste-clip5-a'')', 'authenticated', u_membro);
  if t <> concat_ws(',', m1, m2, m3, m4) then falhas := falhas || ' lista de participações=' || t || ';'; end if;
  antes := pg_temp.ver('teste-clip5-a', m1, u_membro);
  -- cada linha: o texto a acrescentar e o que a leitura tem de dar ("" = igual a antes)
  foreach caso slice 1 in array array[
      ['', antes],
      [', p_indicadores => null', antes],
      [', p_indicadores => ''null''', antes],
      [', p_indicadores => ''{}''', antes],
      [', p_indicadores => ''{"pauta_id": null}''',
       format('entrevista|-|[{"id": %s, "papel": "entrevistado"}, {"id": %s, "papel": "mencionado"}]', pv1, pv2)],
      [format(', p_indicadores => ''{"porta_vozes": [{"id": %s, "papel": "citado_de_material"}]}''', pv2),
       format('entrevista|-|[{"id": %s, "papel": "citado_de_material"}]', pv2)],
      [format(', p_indicadores => ''{"participacao": "mencao", "pauta_id": %s}''', pa1),
       format('mencao|%s|[{"id": %s, "papel": "citado_de_material"}]', pa1, pv2)],
      [', p_indicadores => ''{"participacao": null, "porta_vozes": null}''', format('-|%s|[]', pa1)],
      [format(', p_indicadores => ''{"participacao": "artigo_assinado", "porta_vozes": [{"id": %s, "papel": "autor"}]}''', pv1),
       format('artigo_assinado|%s|[{"id": %s, "papel": "autor"}]', pa1, pv1)],
      [', p_indicadores => ''{"porta_vozes": []}''', format('artigo_assinado|%s|[]', pa1)]] loop
    t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m1, 'https://exemplo5.test/1', caso[1]), 'authenticated', u_membro);
    x := pg_temp.ver('teste-clip5-a', m1, u_membro);
    if t <> m1::text or x <> caso[2] then
      falhas := falhas || format(' [%s] deu %s e %s;', caso[1], t, x);
    end if;
  end loop;
  update clipping.materias set tier = 1 where id = m2;
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m2, 'https://exemplo5.test/2'), 'authenticated', u_membro);
  if (select tier from clipping.materias where id = m2) is not null then falhas := falhas || ' p_tier nulo não apagou;'; end if;
  if pg_temp.ver('teste-clip5-a', m3, u_membro) <> irma then falhas := falhas || ' a correção mexeu na irmã;'; end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7: quem não é membro
  falhas := '';
  antes := (select jsonb_build_array((select jsonb_agg(p order by id) from clipping.porta_vozes p), (select jsonb_agg(p order by id) from clipping.pautas p),
              (select jsonb_agg(l order by materia_id, porta_voz_id) from clipping.materia_porta_vozes l),
              (select jsonb_agg(m order by id) from clipping.materias m where marca like 'teste-clip5-%'))::text);
  foreach u in array array[null, u_fora, u_senha]::uuid[] loop
    foreach x in array array[
        pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/fora', ', p_indicadores => ''{"participacao": "entrevista"}'''),
        pg_temp.chamada('corrigir_materia', 'p_id => ' || m1, 'https://exemplo5.test/1', ', p_indicadores => ''{"participacao": "entrevista"}'''),
        'select clipping.incluir_porta_voz(''teste-clip5-a'', ''Pessoa Fora'')::text',
        format('select clipping.corrigir_porta_voz(%s, ''Pessoa Fora'', null, false)::text', pv1),
        'select clipping.incluir_pauta(''teste-clip5-a'', ''Pauta Fora'', ''reativa'')::text',
        format('select clipping.corrigir_pauta(%s, ''Pauta Fora'', ''reativa'', false)::text', pa1),
        'select clipping.incluir_porta_voz(''teste-clip5-a'', ''Pessoa Um'')::text', 'select clipping.incluir_pauta(''teste-clip5-a'', ''Pauta Um'', ''reativa'')::text'] loop
      t := pg_temp.um(x, 'authenticated', u);
      if t <> 'ERRO 42501' then falhas := falhas || format(' %s [%s] deu %s;', u, left(x, 45), t); end if;
      t := pg_temp.um(x, 'anon', u);
      if t <> 'ERRO 42501' then falhas := falhas || format(' anon [%s] deu %s;', left(x, 45), t); end if;
    end loop;
    foreach x in array array['listar_porta_vozes', 'listar_pautas', 'listar_participacoes'] loop
      t := pg_temp.um(format('select count(*)::text from clipping.%s(''teste-clip5-a'')', x), 'authenticated', u);
      if t <> '0' then falhas := falhas || format(' %s %s deu %s;', u, x, t); end if;
      t := pg_temp.um(format('select count(*)::text from clipping.%s(''teste-clip5-a'')', x), 'anon', u);
      if t <> 'ERRO 42501' then falhas := falhas || format(' anon %s deu %s;', x, t); end if;
    end loop;
  end loop;
  depois := (select jsonb_build_array((select jsonb_agg(p order by id) from clipping.porta_vozes p), (select jsonb_agg(p order by id) from clipping.pautas p),
              (select jsonb_agg(l order by materia_id, porta_voz_id) from clipping.materia_porta_vozes l),
              (select jsonb_agg(m order by id) from clipping.materias m where marca like 'teste-clip5-%'))::text);
  if antes is distinct from depois then falhas := falhas || ' algo foi gravado;'; end if;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8: p_indicadores fora da regra, no lançamento (a matéria não pode ficar) e na correção (nada pode mudar)
  falhas := '';
  antes := pg_temp.ver('teste-clip5-a', m1, u_membro);
  foreach caso slice 1 in array array[
      ['22P02', '[]'], ['22P02', '"entrevista"'], ['22P02', '{"entrevista": true}'],
      ['22P02', '{"participacao": true}'], ['23514', '{"participacao": "nota"}'], ['23514', '{"participacao": ""}'],
      ['22P02', '{"pauta_id": "1"}'], ['22P02', '{"pauta_id": 1.5}'], ['22P02', '{"pauta_id": 99999999999999999999}'], ['23514', '{"pauta_id": 999999999}'],
      ['23514', format('{"pauta_id": %s}', pa_b)],
      ['22P02', '{"porta_vozes": {}}'], ['22P02', '{"porta_vozes": [1]}'], ['22P02', '{"porta_vozes": [{"papel": "autor"}]}'],
      ['22P02', format('{"porta_vozes": [{"id": %s}]}', pv1)], ['22P02', format('{"porta_vozes": [{"id": "%s", "papel": "autor"}]}', pv1)],
      ['22P02', '{"porta_vozes": [{"id": 1.5, "papel": "autor"}]}'],
      ['22P02', '{"porta_vozes": [{"id": 99999999999999999999, "papel": "autor"}]}'],
      ['23514', format('{"porta_vozes": [{"id": %s, "papel": "fonte"}]}', pv1)],
      ['23514', format('{"porta_vozes": [{"id": %s, "papel": "autor"}]}', pv_b)],
      ['23514', format('{"porta_vozes": [{"id": %s, "papel": "autor"}, {"id": %s, "papel": "mencionado"}]}', pv1, pv1)],
      ['23514', jsonb_build_object('porta_vozes', (select jsonb_agg(jsonb_build_object('id', pv1, 'papel', 'autor')) from generate_series(1, 51)))::text],
      ['23514', format('{"porta_vozes": [{"id": %s, "papel": "entrevistado"}]}', pv1)],
      ['23514', format('{"participacao": "citacao_de_material", "porta_vozes": [{"id": %s, "papel": "entrevistado"}]}', pv1)]] loop
    t := pg_temp.um(pg_temp.chamada('incluir_materia', a, 'https://exemplo5.test/ruim', format(', p_indicadores => %L', caso[2])), 'authenticated', u_membro);
    x := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m1, 'https://exemplo5.test/1', format(', p_indicadores => %L', caso[2])), 'authenticated', u_membro);
    if t <> 'ERRO ' || caso[1] or x <> 'ERRO ' || caso[1] then
      falhas := falhas || format(' [%s] deu %s e %s;', left(caso[2], 60), t, x);
    end if;
  end loop;
  if exists (select 1 from clipping.materias where url_canonica = 'https://exemplo5.test/ruim')
     or pg_temp.ver('teste-clip5-a', m1, u_membro) <> antes then
    falhas := falhas || ' sobrou gravação;';
  end if;
  -- mais de 50 é recusado pelo teto, e não pelo repetido: 51 pessoas diferentes
  insert into clipping.porta_vozes (marca, nome) select 'teste-clip5-b', 'Lote ' || g from generate_series(1, 51) g;
  t := pg_temp.um(pg_temp.chamada('incluir_materia', 'p_marca => ''teste-clip5-b''', 'https://exemplo5.test/lote', format(', p_indicadores => %L',
         (select jsonb_build_object('porta_vozes', jsonb_agg(jsonb_build_object('id', id, 'papel', 'mencionado')))
            from clipping.porta_vozes where nome like 'Lote %'))), 'authenticated', u_membro);
  if t <> 'ERRO 23514' then falhas := falhas || ' 51 porta-vozes=' || t || ';'; end if;
  t := pg_temp.um(pg_temp.chamada('incluir_materia', 'p_marca => ''teste-clip5-b''', 'https://exemplo5.test/lote50', format(', p_indicadores => %L',
         (select jsonb_build_object('porta_vozes', jsonb_agg(jsonb_build_object('id', id, 'papel', 'mencionado')))
            from clipping.porta_vozes where nome like 'Lote %' and nome <> 'Lote 51'))), 'authenticated', u_membro);
  if t !~ '^\d+$' then falhas := falhas || ' 50 porta-vozes=' || t || ';'; end if;
  -- a regra vale para o que já estava gravado: com entrevistado, não dá para tirar só a participação
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m2, 'https://exemplo5.test/2', format(
         ', p_indicadores => ''{"participacao": "entrevista", "porta_vozes": [{"id": %s, "papel": "entrevistado"}]}''', pv1)), 'authenticated', u_membro);
  if t <> m2::text then falhas := falhas || ' entrevistado=' || t || ';'; end if;
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m2, 'https://exemplo5.test/2', ', p_indicadores => ''{"participacao": null}'''),
                  'authenticated', u_membro);
  if t <> 'ERRO 23514' then falhas := falhas || ' tirar a participação=' || t || ';'; end if;
  r := r || jsonb_build_object('c8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9: os cadastros
  falhas := '';
  foreach caso slice 1 in array array[
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', '' PESSOA um'')::text'],
      ['ERRO 23505 id ' || pa1, 'select clipping.incluir_pauta(''teste-clip5-a'', ''PAUTA um '', ''reativa'')::text'],
      ['ERRO 23503', 'select clipping.incluir_porta_voz(''teste-clip5-x'', ''P'')::text'],
      ['ERRO 23503', 'select clipping.incluir_pauta(''teste-clip5-x'', ''P'', ''reativa'')::text'],
      ['ERRO 23514', 'select clipping.incluir_porta_voz(''teste-clip5-a'', ''  '')::text'],
      ['ERRO 23514', format('select clipping.incluir_porta_voz(''teste-clip5-a'', %L)::text', repeat('n', 201))],
      ['ERRO 23514', format('select clipping.incluir_porta_voz(''teste-clip5-a'', ''Longo'', %L)::text', repeat('c', 201))],
      ['ERRO 23514', 'select clipping.incluir_pauta(''teste-clip5-a'', ''  '', ''reativa'')::text'],
      ['ERRO 23514', format('select clipping.incluir_pauta(''teste-clip5-a'', %L, ''reativa'')::text', repeat('n', 301))],
      ['ERRO 23514', 'select clipping.incluir_pauta(''teste-clip5-a'', ''Outra'', ''paga'')::text'],
      ['ERRO 23502', 'select clipping.incluir_pauta(''teste-clip5-a'', ''Outra'', null)::text'],
      ['ERRO P0002', 'select clipping.corrigir_porta_voz(-1, ''P'', null, true)::text'],
      ['ERRO P0002', 'select clipping.corrigir_pauta(-1, ''P'', ''reativa'', true)::text'],
      ['ERRO 23505', format('select clipping.corrigir_porta_voz(%s, ''pessoa UM'', null, true)::text', pv2)],
      ['ERRO 23505', format('select clipping.corrigir_pauta(%s, ''pauta UM'', ''reativa'', true)::text', pa3)],
      [pv2::text, format('select clipping.corrigir_porta_voz(%s, '' Pessoa Dois B '', '' Presidência '', false)::text', pv2)],
      [pa1::text, format('select clipping.corrigir_pauta(%s, '' Pauta Um B '', ''oportunidade'', false)::text', pa1)]] loop
    t := pg_temp.um(caso[2], 'authenticated', u_membro);
    if t <> caso[1] then falhas := falhas || format(' [%s] deu %s;', left(caso[2], 80), t); end if;
  end loop;
  if not exists (select 1 from clipping.porta_vozes where id = pv2 and marca = 'teste-clip5-a' and nome = 'Pessoa Dois B'
                 and cargo = 'Presidência' and not ativo and atualizado_por = u_membro)
     or not exists (select 1 from clipping.pautas where id = pa1 and marca = 'teste-clip5-a' and nome = 'Pauta Um B'
                    and origem = 'oportunidade' and not ativa and atualizado_por = u_membro) then
    falhas := falhas || ' correção gravada errada;';
  end if;
  t := pg_temp.um('select string_agg(id || ''/'' || ativo, '','') from clipping.listar_porta_vozes(''teste-clip5-a'')', 'authenticated', u_membro);
  if t <> pv2 || '/false,' || pv1 || '/true' then falhas := falhas || ' inativo na lista=' || t || ';'; end if;
  t := pg_temp.um('select string_agg(id || ''/'' || ativa, '','') from clipping.listar_pautas(''teste-clip5-a'')', 'authenticated', u_membro);
  if t <> pa3 || '/true,' || pa1 || '/false,' || pa6 || '/true' then falhas := falhas || ' inativa na lista=' || t || ';'; end if;
  -- inativo continua valendo na matéria que já o tem (corrigir uma matéria antiga não obriga a trocá-lo)
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m1, 'https://exemplo5.test/1', format(
         ', p_indicadores => ''{"pauta_id": %s, "porta_vozes": [{"id": %s, "papel": "mencionado"}]}''', pa1, pv2)), 'authenticated', u_membro);
  if t <> m1::text then falhas := falhas || ' inativo na matéria=' || t || ';'; end if;
  update clipping.pautas set atualizado_em = '2020-01-01' where id = pa1;
  update clipping.porta_vozes set atualizado_em = '2020-01-01' where id = pv1;
  if exists (select 1 from clipping.pautas where id = pa1 and atualizado_em < '2026-01-01')
     or exists (select 1 from clipping.porta_vozes where id = pv1 and atualizado_em < '2026-01-01') then
    falhas := falhas || ' atualizado_em;';
  end if;
  t := pg_temp.um(format('select clipping.corrigir_porta_voz(%s, ''Pessoa Dois B'', ''  '', true)::text', pv2), 'authenticated', u_membro)
       || pg_temp.um(format('select clipping.corrigir_pauta(%s, ''Pauta Um B'', ''oportunidade'', true)::text', pa1), 'authenticated', u_membro)
       || pg_temp.um('select clipping.incluir_porta_voz(''teste-clip5-a'', ''Sem cargo'', ''  '')::text', 'authenticated', u_membro);
  if not exists (select 1 from clipping.porta_vozes where id = pv2 and ativo and cargo is null)
     or not exists (select 1 from clipping.pautas where id = pa1 and ativa)
     or not exists (select 1 from clipping.porta_vozes where nome = 'Sem cargo' and cargo is null) then
    falhas := falhas || ' reativar ou cargo vazio=' || t || ';';
  end if;
  -- a mesma pessoa com espaço invisível, espaço duplo ou acento decomposto é a mesma; nome só de espaço não é nome
  t := pg_temp.um('select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Jos\00E9\00A0 Dois'', U&''Diretor\00A0 Geral\0009'')::text', 'authenticated', u_membro);
  x := pg_temp.um('select clipping.incluir_pauta(''teste-clip5-a'', U&''Lan\00E7amento  Um\00A0'', ''reativa'')::text', 'authenticated', u_membro);
  if not exists (select 1 from clipping.porta_vozes where id::text = t and nome = U&'Jos\00E9 Dois' and cargo = 'Diretor Geral')
     or not exists (select 1 from clipping.pautas where id::text = x and nome = U&'Lan\00E7amento Um') then
    falhas := falhas || format(' nome limpo na inclusão=%s/%s;', t, x);
  end if;
  foreach caso slice 1 in array array[
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Pessoa Um\00A0'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Pessoa\00A0Um'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Pessoa Um\0009'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', ''Pessoa  Um'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''\FEFFPessoa Um\200B'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Pes\200Bsoa Um'')::text'],
      ['ERRO 23505 id ' || pv1, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''\200E\202APes\00ADsoa\2060 \2066Um\2069\202C'')::text'],
      ['ERRO 23514', 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''\2060'')::text'],
      ['ERRO 23505 id ' || t, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Jose\200B\0301 Dois'')::text'],
      ['ERRO 23505 id ' || t, 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''Jose\0301 Dois'')::text'],
      ['ERRO 23505 id ' || x, 'select clipping.incluir_pauta(''teste-clip5-a'', U&''Lanc\0327amento\00A0Um'', ''reativa'')::text'],
      ['ERRO 23505', format('select clipping.corrigir_porta_voz(%s, U&''Pessoa\00A0Um'', null, true)::text', pv2)],
      ['ERRO 23505', format('select clipping.corrigir_pauta(%s, U&''Z\00A0Pauta'', ''reativa'', true)::text', pa3)],
      ['ERRO 23514', 'select clipping.incluir_porta_voz(''teste-clip5-a'', U&''\00A0'')::text'],
      ['ERRO 23514', 'select clipping.incluir_pauta(''teste-clip5-a'', U&''\00A0\0009'', ''reativa'')::text'],
      [t, format('select clipping.corrigir_porta_voz(%s, U&''Jose\0301  Dois'', U&''\00A0Diretor\0009Geral'', true)::text', t)]] loop
    tab := pg_temp.um(caso[2], 'authenticated', u_membro);
    if tab <> caso[1] then falhas := falhas || format(' [%s] deu %s;', left(caso[2], 80), tab); end if;
  end loop;
  if not exists (select 1 from clipping.porta_vozes where id::text = t and nome = U&'Jos\00E9 Dois' and cargo = 'Diretor Geral') then
    falhas := falhas || ' nome limpo na correção;';
  end if;
  -- e por fora das rotas, os checks
  foreach x in array array[
      'insert into clipping.porta_vozes (marca, nome) values (''teste-clip5-a'', U&''Direto\00A0Um'')',
      'insert into clipping.porta_vozes (marca, nome, cargo) values (''teste-clip5-a'', ''Direto Dois'', U&''Cargo\00A0Um'')',
      'insert into clipping.pautas (marca, nome, origem) values (''teste-clip5-a'', U&''Direta\00A0Um'', ''reativa'')'] loop
    begin
      execute x;
      falhas := falhas || format(' passou [%s];', left(x, 60));
    exception when check_violation then null;
    end;
  end loop;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c10: direto na tabela
  falhas := '';
  foreach caso slice 1 in array array[
      ['foreign_key_violation', format('delete from clipping.pautas where id = %s', pa3)],
      ['foreign_key_violation', format('update clipping.materias set pauta_id = %s where id = %s', pa_b, m1)],
      ['foreign_key_violation', format('insert into clipping.materia_porta_vozes values (%s, %s, ''teste-clip5-a'', ''autor'')', m1, pv_b)],
      ['foreign_key_violation', format('insert into clipping.materia_porta_vozes values (%s, %s, ''teste-clip5-b'', ''autor'')', m1, pv_b)]] loop
    begin
      execute caso[2];
      falhas := falhas || format(' passou [%s];', left(caso[2], 60));
    exception when foreign_key_violation then null;
    end;
  end loop;
  foreach x in array array['select count(*)::text from clipping.porta_vozes', 'select count(*)::text from clipping.pautas',
      'select count(*)::text from clipping.materia_porta_vozes',
      'with i as (insert into clipping.porta_vozes (marca, nome) values (''teste-clip5-a'', ''Carga'') returning 1) select count(*)::text from i'] loop
    t := pg_temp.um(x, 'service_role', null);
    if t <> 'ERRO 42501' then falhas := falhas || format(' service_role [%s] deu %s;', left(x, 50), t); end if;
  end loop;
  -- apagar a pessoa, como o cabeçalho da migração ensina
  update clipping.materias set porta_voz = U&' PESSOA\00A0um ' where id = m2;
  update clipping.materias m set porta_voz = null from clipping.porta_vozes p
    where p.id = pv1 and m.marca = p.marca and lower(clipping.nome_limpo(m.porta_voz)) = lower(p.nome);
  delete from clipping.porta_vozes where id = pv1;
  if exists (select 1 from clipping.materia_porta_vozes where porta_voz_id = pv1)
     or not exists (select 1 from clipping.materias where id = m2 and porta_voz is null and participacao = 'entrevista') then
    falhas := falhas || ' apagar a pessoa;';
  end if;
  r := r || jsonb_build_object('c10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c11: o que não muda
  falhas := '';
  if pg_get_function_result('clipping.listar_materias(text)'::regprocedure) <>
     'TABLE(id bigint, marca text, veiculo text, tier_padrao smallint, url_original text, url_canonica text, titulo text, '
     'publicado_em date, tipo_conteudo text, midia text, tier smallint, alcance bigint, alcance_fonte text, backlink boolean, '
     'territorio text, porta_voz text, pauta text, tipo_presenca text, materia_divulgada_id bigint, checada_em timestamp with time zone, '
     'resultado text, status_http smallint, url_final text)' then
    falhas := falhas || ' listar_materias mudou;';
  end if;
  update clipping.materias set porta_voz = 'Legado', pauta = 'Pauta legada' where id = m2;
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m2, 'https://exemplo5.test/2', format(', p_indicadores => ''{"pauta_id": %s}''', pa1)),
                  'authenticated', u_membro);
  if t <> m2::text or not exists (select 1 from clipping.materias where id = m2 and porta_voz = 'Legado' and pauta = 'Pauta legada' and pauta_id = pa1) then
    falhas := falhas || ' textos livres=' || t || ';';
  end if;
  -- os campos de antes, nas duas funções recriadas: a inclusão grava, a correção troca (nulo limpa) e diz quem corrigiu
  t := pg_temp.um(replace(replace(replace(pg_temp.chamada('incluir_materia', 'p_marca => ''teste-clip5-b''', 'https://exemplo5.test/campos'),
         'p_midia => null', 'p_midia => ''Online'''), 'p_tier => null', 'p_tier => 3::smallint'), 'p_backlink => null', 'p_backlink => true'),
         'authenticated', u_membro);
  if not exists (select 1 from clipping.materias where id::text = t and midia = 'Online' and tier = 3 and backlink
                 and criado_por = u_membro and atualizado_por is null) then
    falhas := falhas || ' campos na inclusão=' || t || ';';
  end if;
  x := pg_temp.um(replace(pg_temp.chamada('corrigir_materia', 'p_id => ' || t, 'https://exemplo5.test/campos'), 'p_backlink => null', 'p_backlink => false'),
                  'authenticated', u_membro);
  if x <> t or not exists (select 1 from clipping.materias where id::text = t and midia is null and not backlink and atualizado_por = u_membro) then
    falhas := falhas || ' campos na correção=' || x || ';';
  end if;
  r := r || jsonb_build_object('c11', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c12: matéria excluída
  falhas := '';
  update clipping.materias set excluida_em = now(), motivo_exclusao = 'repetida' where id = m2 returning id into m_exc;
  if pg_temp.ver('teste-clip5-a', m_exc, u_membro) <> '<nulo>' then falhas := falhas || ' aparece na leitura;'; end if;
  t := pg_temp.um(pg_temp.chamada('corrigir_materia', 'p_id => ' || m_exc, 'https://exemplo5.test/2', ', p_indicadores => ''{"participacao": "mencao"}'''),
                  'authenticated', u_membro);
  if t <> 'ERRO P0002' then falhas := falhas || ' corrigir=' || t || ';'; end if;
  r := r || jsonb_build_object('c12', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_5: %', r;
end;
$t$;
