-- MOT-471: a cópia diária não aborta quando a chave de uma inscrição excluída volta à aba, a descida (o perfil saiu da
-- linha) não pega a inscrição de outro contato, e a descida em cadência fechada não gera divergência. Roda sobre a cadeia
-- inteira de migrações (com as de a_aplicar), num banco descartável. Só dado inventado: estratégia, aba, nomes,
-- empresas e perfis de teste.
--
-- Cada caso tem a sua estratégia e a sua aba. Os casos 1 a 4, 7 e 8 falham sem a repositorio_18, e os casos 5 e 6 passam
-- sem ela (controle negativo: a mesma cadeia sem a 18; detalhes no fim desta lista):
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
--   5 empresa grafada diferente (revisão da PR 123): dia 1, X com perfil; a empresa da inscrição ganha um sufixo no banco;
--     dia 2, X sem perfil com o nome curto da empresa. Com a 18: a descida acha a inscrição (um nome contém o outro).
--     Este caso passa sem a 18 (a 16 não olha a empresa): guarda a regressão que a primeira versão da 18 causou.
--   6 linha sem empresa e pessoa com empresa (revisão da PR 123): a pessoa de X tem empresa por outra aba; na aba do
--     caso, X entra com perfil e sem empresa (a inscrição fica com a empresa da pessoa); dia 2, sem perfil. Com a 18: a
--     descida acha a inscrição. Passa sem a 18, pelo mesmo motivo do caso 5.
--   7 excluída, descida: X com perfil; a inscrição é excluída; dia 2, X sem perfil na mesma coluna. Sem a 18 o contato
--     excluído volta em silêncio (inscrição nova de chave de nome). Com a 18: divergência 'contato_de_inscricao_excluida'
--     com o id da excluída, nenhuma inscrição ativa.
--   8 excluída, subida: o simétrico do 7 (dia 1 sem perfil, excluída, dia 2 com perfil).
-- Cada caso é um bloco. Pelo roda.sh (ON_ERROR_STOP=1) o primeiro bloco que falha para o arquivo, então o controle
-- negativo se faz bloco a bloco, cada um num arquivo: sem a 18, os casos 1, 2, 3, 4, 7 e 8 falham, cada um com a sua
-- mensagem FALHOU; os casos 5 e 6 passam (são guardas de regressão da própria 18).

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
  if not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'contato_de_inscricao_excluida' and d->>'ref' = 'Aba Teste MOT-471 A!C'
                   and (d->>'inscricao_id')::bigint = v_ins)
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

-- caso 5: empresa grafada diferente na descida
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_e', 'nome', 'Teste teste_mot471_e', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 E')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 E'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_e', 'cadencia_padrao', 'Cadência teste 471 E', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 E', 'nome', 'Teste Eta', 'empresa', 'Empresa Teste Eta', 'slug', 'teste-eta-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-eta-mot471', 'ref', 'Aba Teste MOT-471 E!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 5 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 E';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 E!C';
  update banco_central.empresas set nome = 'Empresa Teste Eta Ltda' where id = (select empresa_id from banco_central.inscricoes where id = v_ins);
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_e', 'nome', 'Teste teste_mot471_e', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 E')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 E'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_e', 'cadencia_padrao', 'Cadência teste 471 E', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 E', 'nome', 'Teste Eta', 'empresa', 'Empresa Teste Eta', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 E!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 5 dia 2');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null) <> 1
     or not exists (select 1 from banco_central.inscricoes where id = v_ins and excluido_em is null)
     or jsonb_array_length(v_div) <> 0 then
    raise exception 'FALHOU caso 5 (empresa grafada diferente): % inscrições ativas, divergências %',
      (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null), v_div;
  end if;
  raise notice 'MOT-471: caso 5 passou (empresa grafada diferente)';
end $t$;

-- caso 6: linha sem empresa, pessoa com empresa, na descida
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_f2', 'nome', 'Teste teste_mot471_f2', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 F2'), jsonb_build_object('codigo', 'teste_mot471_f1', 'nome', 'Teste teste_mot471_f1', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 F1')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 F2', 'Aba Teste MOT-471 F1'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_f1', 'cadencia_padrao', 'Cadência teste 471 F1', 'copies', '[]'::jsonb, 'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 F1', 'nome', 'Teste Zeta', 'empresa', 'Empresa Teste Um', 'slug', 'teste-zeta-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-zeta-mot471', 'ref', 'Aba Teste MOT-471 F1!C', 'toques', '[]'::jsonb))), jsonb_build_object('estrategia', 'teste_mot471_f2', 'cadencia_padrao', 'Cadência teste 471 F2', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 F2', 'nome', 'Teste Zeta', 'empresa', '', 'slug', 'teste-zeta-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-zeta-mot471', 'ref', 'Aba Teste MOT-471 F2!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 6 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 F2';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 F2!C';
  if (select empresa_id from banco_central.inscricoes where id = v_ins) is null then
    raise exception 'FALHOU caso 6 (preparo): a inscrição ficou sem a empresa da pessoa';
  end if;
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_f2', 'nome', 'Teste teste_mot471_f2', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 F2'), jsonb_build_object('codigo', 'teste_mot471_f1', 'nome', 'Teste teste_mot471_f1', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 F1')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 F2', 'Aba Teste MOT-471 F1'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_f1', 'cadencia_padrao', 'Cadência teste 471 F1', 'copies', '[]'::jsonb, 'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 F1', 'nome', 'Teste Zeta', 'empresa', 'Empresa Teste Um', 'slug', 'teste-zeta-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-zeta-mot471', 'ref', 'Aba Teste MOT-471 F1!C', 'toques', '[]'::jsonb))), jsonb_build_object('estrategia', 'teste_mot471_f2', 'cadencia_padrao', 'Cadência teste 471 F2', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 F2', 'nome', 'Teste Zeta', 'empresa', '', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 F2!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 6 dia 2');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null) <> 1
     or not exists (select 1 from banco_central.inscricoes where id = v_ins and excluido_em is null)
     or jsonb_array_length(v_div) <> 0 then
    raise exception 'FALHOU caso 6 (linha sem empresa, pessoa com empresa): % inscrições ativas, divergências %',
      (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null), v_div;
  end if;
  raise notice 'MOT-471: caso 6 passou (linha sem empresa, pessoa com empresa)';
end $t$;

-- caso 7: excluída, descida (a chave troca de forma e a inscrição do contato está excluída)
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_g', 'nome', 'Teste teste_mot471_g', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 G')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 G'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_g', 'cadencia_padrao', 'Cadência teste 471 G', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 G', 'nome', 'Teste Teta', 'empresa', 'Empresa Teste Um', 'slug', 'teste-teta-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-teta-mot471', 'ref', 'Aba Teste MOT-471 G!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 7 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 G';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 G!C';
  perform set_config('app.usuario', 'teste MOT-471', true);
  perform set_config('app.motivo_exclusao', 'teste MOT-471: inscrição excluída', true);
  delete from banco_central.inscricoes where id = v_ins;
  perform set_config('app.motivo_exclusao', '', true);
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_g', 'nome', 'Teste teste_mot471_g', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 G')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 G'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_g', 'cadencia_padrao', 'Cadência teste 471 G', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 G', 'nome', 'Teste Teta', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 G!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 7 dia 2');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'contato_de_inscricao_excluida'
                   and d->>'ref' = 'Aba Teste MOT-471 G!C' and (d->>'inscricao_id')::bigint = v_ins)
     or exists (select 1 from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null) then
    raise exception 'FALHOU caso 7 (excluída, descida): o contato excluído voltou; divergências %, % inscrição(ões) ativa(s)', v_div,
      (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null);
  end if;
  raise notice 'MOT-471: caso 7 passou (excluída, descida)';
end $t$;

-- caso 8: excluída, subida (a chave troca de forma e a inscrição do contato está excluída)
do $t$
declare
  r jsonb; v_cad bigint; v_ins bigint; v_div jsonb;
begin
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_h', 'nome', 'Teste teste_mot471_h', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 H')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 H'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_h', 'cadencia_padrao', 'Cadência teste 471 H', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 H', 'nome', 'Teste Iota', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-471 H!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 8 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste 471 H';
  select id into v_ins from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-471 H!C';
  perform set_config('app.usuario', 'teste MOT-471', true);
  perform set_config('app.motivo_exclusao', 'teste MOT-471: inscrição excluída', true);
  delete from banco_central.inscricoes where id = v_ins;
  perform set_config('app.motivo_exclusao', '', true);
  r := banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'teste_mot471_h', 'nome', 'Teste teste_mot471_h', 'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-471 H')),
    'abas_lidas', jsonb_build_array('Aba Teste MOT-471 H'),
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot471_h', 'cadencia_padrao', 'Cadência teste 471 H', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste 471 H', 'nome', 'Teste Iota', 'empresa', 'Empresa Teste Um', 'slug', 'teste-iota-mot471', 'linkedin_url', 'https://www.linkedin.com/in/teste-iota-mot471', 'ref', 'Aba Teste MOT-471 H!C', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-471 caso 8 dia 2');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r->>'carga_id')::bigint;
  if not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'contato_de_inscricao_excluida'
                   and d->>'ref' = 'Aba Teste MOT-471 H!C' and (d->>'inscricao_id')::bigint = v_ins)
     or exists (select 1 from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null) then
    raise exception 'FALHOU caso 8 (excluída, subida): o contato excluído voltou; divergências %, % inscrição(ões) ativa(s)', v_div,
      (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and excluido_em is null);
  end if;
  raise notice 'MOT-471: caso 8 passou (excluída, subida)';
end $t$;
