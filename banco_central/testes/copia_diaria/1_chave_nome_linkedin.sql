-- MOT-383: a chave do contato muda entre nome e LinkedIn na mesma coluna da aba e a cópia diária reaproveita a
-- inscrição, sem juntar duas pessoas diferentes. Roda sobre a cadeia inteira de migrações (com as de a_aplicar), num
-- banco descartável. Só dado inventado: estratégia, aba, nomes, empresas e perfis de teste.
--
-- Colunas da aba de teste (cada coluna é um contato):
--   C  subiu: dia 1 sem perfil, dia 2 com perfil                -> mesma inscrição, chave linkedin, com pessoa, 1 toque
--   D  homônimo que fica: mesmo nome e empresa da coluna E, sem perfil nos dois dias -> continua a sua inscrição
--   E  homônimo novo: só no dia 2, com perfil                    -> inscrição nova (coluna diferente, não junta com D)
--   F  desceu: dia 1 com perfil, dia 2 sem perfil               -> mesma inscrição, chave linkedin mantida
--   G  troca de pessoa na coluna: dia 1 uma pessoa sem perfil, dia 2 outra com perfil -> não junta: inscrição nova e
--      a antiga vira 'sumiu_da_aba'
--   H  subiu com empresa trocada: dia 1 sem perfil, dia 2 com perfil e outra empresa -> não junta (a chave de nome não bate)
-- Dia 3 repete o dia 2: nada novo, nada rechaveado, e as divergências são só as de G e H.
-- Cadência fechada: nada muda no banco. A coluna C desce (o perfil sai da linha) e não gera divergência (MOT-471: a
-- descida não escreve nada, a inscrição continua valendo); a coluna D sobe (ganha perfil) e entra
-- 'chave_mudou_em_cadencia_fechada', porque a subida teria de trocar a chave.
do $t$
declare
  v_est jsonb := jsonb_build_array(jsonb_build_object('codigo', 'teste_mot383', 'nome', 'Teste MOT-383',
                   'situacao', 'em_andamento', 'aba_central', 'Aba Teste MOT-383'));
  r1 jsonb; r2 jsonb; r3 jsonb; r4 jsonb; v_cad bigint; v_ins_c bigint; v_ins_d bigint; v_ins_f bigint;
  v_ins_g bigint; v_ins_h bigint; v_div jsonb; v_ok int := 0;
begin
  -- dia 1
  r1 := banco_central.carga_central_diaria(jsonb_build_object('estrategias', v_est, 'abas_lidas', '["Aba Teste MOT-383"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot383', 'cadencia_padrao', 'Cadência teste', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa C', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!C',
          'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'Toque 1', 'canal', 'LinkedIn', 'texto', null, 'envio', 'enviado', 'enviado_em', '2026-12-04', 'ref', 'Aba Teste MOT-383!C12'))),
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Homonimo', 'empresa', 'Empresa Teste Dois', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!D', 'toques', '[]'::jsonb),
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa F', 'empresa', 'Empresa Teste Um', 'slug', 'teste-pessoa-f-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-pessoa-f-mot383', 'ref', 'Aba Teste MOT-383!F',
          'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'Toque 1', 'canal', 'LinkedIn', 'texto', null, 'envio', 'enviado', 'enviado_em', '2026-12-04', 'ref', 'Aba Teste MOT-383!F12'))),
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa G antiga', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!G', 'toques', '[]'::jsonb),
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa H', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!H', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-383 dia 1');
  select id into v_cad from banco_central.cadencias where nome = 'Cadência teste';
  select id into v_ins_c from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!C';
  select id into v_ins_d from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!D';
  select id into v_ins_f from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!F';
  select id into v_ins_g from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!G';
  select id into v_ins_h from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!H';
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad) <> 5 or (r1->>'divergencias')::int <> 0 then
    raise exception 'FALHOU dia 1: % inscrições, resumo %', (select count(*) from banco_central.inscricoes where cadencia_id = v_cad), r1;
  end if;

  -- dia 2 (e dia 3, igual)
  for k in 2 .. 3 loop
    r3 := banco_central.carga_central_diaria(jsonb_build_object('estrategias', v_est, 'abas_lidas', '["Aba Teste MOT-383"]'::jsonb,
      'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot383', 'cadencia_padrao', 'Cadência teste', 'copies', '[]'::jsonb,
        'inscricoes', jsonb_build_array(
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa C', 'empresa', 'Empresa Teste Um', 'slug', 'teste-pessoa-c-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-pessoa-c-mot383', 'ref', 'Aba Teste MOT-383!C',
            'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'Toque 1', 'canal', 'LinkedIn', 'texto', null, 'envio', 'enviado', 'enviado_em', '2026-12-04', 'ref', 'Aba Teste MOT-383!C12'))),
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Homonimo', 'empresa', 'Empresa Teste Dois', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!D', 'toques', '[]'::jsonb),
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Homonimo', 'empresa', 'Empresa Teste Dois', 'slug', 'teste-homonimo-e-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-homonimo-e-mot383', 'ref', 'Aba Teste MOT-383!E', 'toques', '[]'::jsonb),
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa F', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!F',
            'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'Toque 1', 'canal', 'LinkedIn', 'texto', null, 'envio', 'enviado', 'enviado_em', '2026-12-04', 'ref', 'Aba Teste MOT-383!F12'))),
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa G nova', 'empresa', 'Empresa Teste Um', 'slug', 'teste-pessoa-g-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-pessoa-g-mot383', 'ref', 'Aba Teste MOT-383!G', 'toques', '[]'::jsonb),
          jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa H', 'empresa', 'Empresa Teste Tres', 'slug', 'teste-pessoa-h-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-pessoa-h-mot383', 'ref', 'Aba Teste MOT-383!H', 'toques', '[]'::jsonb)))),
      'fotos', '[]'::jsonb), 'teste MOT-383 dia ' || k);
    if k = 2 then r2 := r3; end if;
  end loop;

  -- C subiu: a mesma inscrição, agora com chave linkedin e pessoa, e um toque só
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!C') <> 1
     or not exists (select 1 from banco_central.inscricoes where id = v_ins_c and excluido_em is null
                     and chave_contato = 'linkedin:teste-pessoa-c-mot383' and pessoa_id is not null)
     or (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id
          where i.cadencia_id = v_cad and t.fonte_ref = 'Aba Teste MOT-383!C12') <> 1 then
    raise exception 'FALHOU C (subiu): a troca de chave de nome para LinkedIn criou outra inscrição ou outro toque';
  end if;
  v_ok := v_ok + 1;
  -- D fica com a sua inscrição; E (homônimo com perfil, outra coluna) ganha uma nova
  if not exists (select 1 from banco_central.inscricoes where id = v_ins_d and chave_contato like 'nome:%' and pessoa_id is null and excluido_em is null)
     or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!E'
          and chave_contato = 'linkedin:teste-homonimo-e-mot383' and id <> v_ins_d) <> 1 then
    raise exception 'FALHOU D/E (homônimos): duas pessoas de mesmo nome foram juntadas';
  end if;
  v_ok := v_ok + 1;
  -- F desceu: a mesma inscrição, com a chave linkedin, e um toque só
  if (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!F') <> 1
     or not exists (select 1 from banco_central.inscricoes where id = v_ins_f and chave_contato = 'linkedin:teste-pessoa-f-mot383' and excluido_em is null)
     or (select count(*) from banco_central.toques t join banco_central.inscricoes i on i.id = t.inscricao_id
          where i.cadencia_id = v_cad and t.fonte_ref = 'Aba Teste MOT-383!F12') <> 1 then
    raise exception 'FALHOU F (desceu): o perfil saiu da linha e a cópia criou outra inscrição';
  end if;
  v_ok := v_ok + 1;
  -- G e H não juntam: inscrição nova, e a antiga continua (sumiu_da_aba)
  if not exists (select 1 from banco_central.inscricoes where id = v_ins_g and chave_contato like 'nome:%' and excluido_em is null)
     or not exists (select 1 from banco_central.inscricoes where id = v_ins_h and chave_contato like 'nome:%' and excluido_em is null)
     or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref in ('Aba Teste MOT-383!G', 'Aba Teste MOT-383!H')) <> 4 then
    raise exception 'FALHOU G/H (outra pessoa ou outra empresa na coluna): a cópia juntou contatos diferentes';
  end if;
  v_ok := v_ok + 1;
  -- resumos: dia 2 rechaveou 1 (C; F desceu e não muda a chave) e criou 3 (E, G, H); dia 3 nem criou nem rechaveou
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r3->>'carga_id')::bigint;
  if coalesce((r2->'contagens'->>'inscricoes_rechaveadas')::int, 0) <> 1 or coalesce((r2->'contagens'->>'inscricoes_novas')::int, 0) <> 3
     or coalesce((r3->'contagens'->>'inscricoes_novas')::int, 0) <> 0
     or coalesce((r3->'contagens'->>'inscricoes_rechaveadas')::int, 0) <> 0
     or (select jsonb_agg(d->>'ref' order by d->>'ref') from jsonb_array_elements(v_div) d where d->>'tipo' = 'sumiu_da_aba')
        <> '["Aba Teste MOT-383!G", "Aba Teste MOT-383!H"]'::jsonb
     or jsonb_array_length(v_div) <> 2 then
    raise exception 'FALHOU resumos: dia 2 %, dia 3 %, divergências do dia 3 %', r2->'contagens', r3->'contagens', v_div;
  end if;
  v_ok := v_ok + 1;

  -- cadência fechada: C volta a não ter perfil (descida, sem divergência) e D ganha perfil (subida, com divergência)
  update banco_central.cadencias set fechada_em = now() where id = v_cad;
  r4 := banco_central.carga_central_diaria(jsonb_build_object('estrategias', v_est, 'abas_lidas', '["Aba Teste MOT-383"]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'teste_mot383', 'cadencia_padrao', 'Cadência teste', 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Pessoa C', 'empresa', 'Empresa Teste Um', 'slug', null, 'linkedin_url', null, 'ref', 'Aba Teste MOT-383!C', 'toques', '[]'::jsonb),
        jsonb_build_object('cadencia', 'Cadência teste', 'nome', 'Teste Homonimo', 'empresa', 'Empresa Teste Dois', 'slug', 'teste-homonimo-d-mot383', 'linkedin_url', 'https://www.linkedin.com/in/teste-homonimo-d-mot383', 'ref', 'Aba Teste MOT-383!D', 'toques', '[]'::jsonb)))),
    'fotos', '[]'::jsonb), 'teste MOT-383 cadência fechada');
  select resumo->'divergencias' into v_div from banco_central.cargas where id = (r4->>'carga_id')::bigint;
  if exists (select 1 from jsonb_array_elements(v_div) d where d->>'ref' = 'Aba Teste MOT-383!C')
     or not exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'chave_mudou_em_cadencia_fechada' and d->>'ref' = 'Aba Teste MOT-383!D')
     or exists (select 1 from jsonb_array_elements(v_div) d where d->>'tipo' = 'sumiu_da_aba' and d->>'ref' = 'Aba Teste MOT-383!D')
     or (select count(*) from banco_central.inscricoes where cadencia_id = v_cad and fonte_ref = 'Aba Teste MOT-383!C') <> 1
     or not exists (select 1 from banco_central.inscricoes where id = v_ins_d and chave_contato like 'nome:%' and pessoa_id is null and excluido_em is null) then
    raise exception 'FALHOU cadência fechada: divergências %', v_div;
  end if;
  v_ok := v_ok + 1;

  raise notice 'MOT-383: % de 6 casos passaram (subiu, homônimos, desceu, outra pessoa/empresa, resumos, cadência fechada)', v_ok;
end $t$;
