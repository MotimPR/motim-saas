-- MOT-471: a cópia diária não aborta quando a chave de uma inscrição excluída volta à aba, a descida (o perfil saiu da
-- linha) não pega a inscrição de outro contato, e a descida em cadência fechada não gera divergência. Roda sobre a cadeia
-- inteira de migrações (com as de a_aplicar), num banco descartável. Só dado inventado: estratégia, aba, nomes,
-- empresas e perfis de teste.
--
-- Cada caso tem a sua estratégia e a sua aba, e falha sem a repositorio_18 (controle negativo: a mesma cadeia sem ela):
--   1 excluída: a coluna C cria a inscrição, ela é excluída (exclusão lógica, com motivo) e a linha volta igual no dia 2.
--     Sem a 18 a carga inteira aborta (inscricoes_unica). Com a 18: carga termina, divergência
--     'contato_de_inscricao_excluida' na coluna C, nenhuma inscrição nova.
--   2 outra coluna: dia 1, X com perfil na coluna D. Dia 2, X com perfil na coluna E e um homônimo de X (mesmo nome e
--     empresa, sem perfil) na coluna D. Sem a 18 a descida da coluna D pega a inscrição de X (fonte_ref velho) e o
--     homônimo fica sem inscrição. Com a 18: o homônimo ganha a sua inscrição, e a de X segue com a chave dele.
--   3 outra empresa: dia 1, X com perfil na coluna D. Dia 2, X sai da aba e um homônimo sem perfil, de outra empresa,
--     entra na coluna D. Sem a 18 a descida pega a inscrição de X. Com a 18: inscrição nova para o homônimo, e a de X
--     sumiu da aba.
--   4 descida em cadência fechada: dia 1, Y com perfil na coluna F; a cadência fecha; dias 2 e 3, Y sem perfil. Sem a 18
--     sai 'chave_mudou_em_cadencia_fechada' todo dia. Com a 18: nenhuma divergência da coluna F, nada muda.
-- Cada caso é um bloco: sem a 18, todos os 4 falham (cada um com a sua mensagem FALHOU).

-- caso 1: chave de inscrição excluída volta à aba
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb; v_erro text;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_a', 'nome', 'Teste MOT-471 A', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 A')),
    'abas_lidas', '["Aba Teste MOT-471 A"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_a', 'cadencia_padrao', 'Cadência teste 471 A', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 A', 'nome', 'Teste Excluida', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 A!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 1 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 A';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 A!C';
  perform set_config('app.usuario', 'teste MOT-471', true);
  perform set_config('app.motivo_exclusao', 'teste MOT-471: inscrição excluída', true);
  delete from banco_central.inscricoes where id = v_ins;
  perform set_config('app.motivo_exclusao', '', true);
  if not exists (select 1 from banco_central.inscricoes where id = v_ins and excluido_em is not null) then
    raise exception 'FALHOU caso 1 (preparo): a inscrição não ficou excluída';
  end if;
  begin
    r := banco_central.carga_central_diaria(jsonb_build_object(
      'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_a', 'nome', 'Teste MOT-471 A', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 A')),
      'abas_lidas', '["Aba Teste MOT-471 A"]'::jsonb,
      'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_a', 'cadencia_padrao', 'Cadência teste 471 A', 'copies', '[]'::jsonb,
        'inscricoes', jsonb_build_array(
          jsonb_build_object('cadencia', 'Cadência teste 471 A', 'nome', 'Teste Excluida', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 A!C', 'toques', '[]'::jsonb)))),
      'fotos', '[]'::jsonb), 'teste MOT-471 caso 1 dia 2');
  exception when unique_violation then
    get stacked diagnostics v_erro = message_text;
    raise exception 'FALHOU caso 1 (excluída): a carga inteira abortou: %', v_erro;
  end;
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'contato_de_inscricao_excluida' and d->>'ref' = 'Aba Teste MOT-471 A!C')
     or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad) <> 1
     or exists (select 1 from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null) then
    raise exception 'FALHOU caso 1 (excluída): divergências %, % inscrição(ões) na cadência', v_div,
      (select count(*) from banco_central.inscricoes where cadencia_id = v_cad);
  end if;
  raise notice 'MOT-471: caso 1 passou (excluída)';
end $t$;

-- caso 2: homônimo na coluna antiga de X (outra coluna)
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb; v_erro text;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_b', 'nome', 'Teste MOT-471 B', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 B')),
    'abas_lidas', '["Aba Teste MOT-471 B"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_b', 'cadencia_padrao', 'Cadência teste 471 B', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 B', 'nome', 'Teste Xis', 'empresa', 'Empresa Teste Um', 'slug', 'teste-xis-b-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-xis-b-mot471', 'ref', 'Aba Teste MOT-471 B!D', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 2 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 B';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 B!D';
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_b', 'nome', 'Teste MOT-471 B', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 B')),
    'abas_lidas', '["Aba Teste MOT-471 B"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_b', 'cadencia_padrao', 'Cadência teste 471 B', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 B', 'nome', 'Teste Xis', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 B!D', 'toques', '[]'::jsonb),
        jsonb_build_object('cadencia', 'Cadência teste 471 B', 'nome', 'Teste Xis', 'empresa', 'Empresa Teste Um', 'slug', 'teste-xis-b-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-xis-b-mot471', 'ref', 'Aba Teste MOT-471 B!E', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 2 dia 2');
  if not exists (select 1 from banco_central.inscricoes where id = v_ins and chave_contato = 'linkedin:teste-xis-b-mot471' and excluido_em is null)
     or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null
          and chave_contato = 'nome:teste xis|empresa teste um' and pessoa_id is null) <> 1 then
    raise exception 'FALHOU caso 2 (outra coluna): a descida da coluna D pegou a inscrição de X, que está na coluna E';
  end if;
  raise notice 'MOT-471: caso 2 passou (outra coluna)';
end $t$;

-- caso 3: homônimo de outra empresa na coluna de X
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb; v_erro text;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_c', 'nome', 'Teste MOT-471 C', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 C')),
    'abas_lidas', '["Aba Teste MOT-471 C"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_c', 'cadencia_padrao', 'Cadência teste 471 C', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 C', 'nome', 'Teste Xis', 'empresa', 'Empresa Teste Um', 'slug', 'teste-xis-c-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-xis-c-mot471', 'ref', 'Aba Teste MOT-471 C!D', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 3 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 C';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 C!D';
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_c', 'nome', 'Teste MOT-471 C', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 C')),
    'abas_lidas', '["Aba Teste MOT-471 C"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_c', 'cadencia_padrao', 'Cadência teste 471 C', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 C', 'nome', 'Teste Xis', 'empresa', 'Empresa Teste Dois', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 C!D', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 3 dia 2');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null
        and chave_contato = 'nome:teste xis|empresa teste dois') <> 1
     or not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'sumiu_da_aba' and d->>'ref' = 'Aba Teste MOT-471 C!D') then
    raise exception 'FALHOU caso 3 (outra empresa): a descida juntou contatos de empresas diferentes; divergências %', v_div;
  end if;
  raise notice 'MOT-471: caso 3 passou (outra empresa)';
end $t$;

-- caso 4: descida em cadência fechada, dois dias
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb; v_erro text;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_d', 'nome', 'Teste MOT-471 D', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 D')),
    'abas_lidas', '["Aba Teste MOT-471 D"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_d', 'cadencia_padrao', 'Cadência teste 471 D', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 D', 'nome', 'Teste Ipsilon', 'empresa', 'Empresa Teste Um', 'slug', 'teste-ipsilon-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-ipsilon-mot471', 'ref', 'Aba Teste MOT-471 D!F', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 4 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 D';
  update banco_central.cadencias set fechada_em = now() where id = v_cad;
  for k in 2 .. 3 loop
    r := banco_central.carga_central_diaria(jsonb_build_object(
      'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_d', 'nome', 'Teste MOT-471 D', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 D')),
      'abas_lidas', '["Aba Teste MOT-471 D"]'::jsonb,
      'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_d', 'cadencia_padrao', 'Cadência teste 471 D', 'copies', '[]'::jsonb,
        'inscricoes', jsonb_build_array(
          jsonb_build_object('cadencia', 'Cadência teste 471 D', 'nome', 'Teste Ipsilon', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 D!F', 'toques', '[]'::jsonb)))),
      'fotos', '[]'::jsonb), 'teste MOT-471 caso 4 dia ' || k);
    select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
    if exists (select 1 from jsonb_array_elements(v_div) d where d->>'ref' = 'Aba Teste MOT-471 D!F')
       or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad) <> 1
       or not exists (select 1 from banco_central.inscricoes where cadencia_id = v_cad and chave_contato = 'linkedin:teste-ipsilon-mot471' and excluido_em is null) then
      raise exception 'FALHOU caso 4 (descida em cadência fechada), dia %: divergências %', k, v_div;
    end if;
  end loop;
  raise notice 'MOT-471: caso 4 passou (descida em cadência fechada)';
end $t$;
