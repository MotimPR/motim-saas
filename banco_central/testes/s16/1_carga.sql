-- Ensaio da migração s16_1 (MOT-575) sobre a cadeia de migrações do banco central. Só dados INVENTADOS. Quem chama é o
-- ensaio.py. Tudo numa transação que é desfeita no fim, e cada caso é desfeito antes do seguinte. A última linha devolve o
-- resultado de cada caso.
--
--   g1  tabelas com RLS forçada e sem grant; nenhuma função do S16 executável por public, anon, authenticated ou service_role
--   g2  o papel s16_captura não faz login, roda a carga e mais nada: nem lê tabela, nem compara, nem confirma ligação
--   c1  a comparação: endereço, nome e palavras apontam; conta fora do pool e nome genérico não apontam; ela não grava
--   c2  ligação confirmada responde sozinha; a recusada não volta a ser sugerida; endereço fora do formato não entra
--   n1  vaga nova em conta confirmada: cada campo do sinal e da evidência
--   n2  conta não confirmada: nenhum sinal, uma ligação a confirmar; empresa sem conta parecida não é guardada
--   n3  ligação recusada: nenhum sinal e nenhuma ligação nova
--   n4  conta que saiu do pool não ganha sinal novo, e o que ela já tinha segue vivo
--   r1  o mesmo lote duas vezes: nenhuma linha muda, e a auditoria não cresce
--   r2  republicada com outro número em até 90 dias é evidência; com mais de 90 é sinal novo; outra cidade é outro sinal
--   r3  a mesma vaga em duas fontes é um sinal com duas evidências
--   r4  título trocado no mesmo número continua o mesmo sinal, também depois de virar evidência
--   d1  sem data: conta do dia em que foi vista, e sai do prazo 90 dias depois desse dia
--   d2  prazo: 90 dias entra, 91 não, publicada no futuro não
--   d3  validade: visto mais 17 dias, sem passar dos 90 da publicação; leitura antiga não encurta
--   b1  fora do Brasil não entra; sem UF entra
--   l1  prova que é perfil de pessoa bloqueada não entra em lugar nenhum e não sai na cockpit.ler_sinais()
--   l2  o link é da própria empresa, sem parâmetro; título ou cidade com contato não entra; campo de recrutador não fica
--   e1  a lista foi lida e a vaga saiu: o sinal sai de vigor
--   e2  fonte que recusou, que falhou ou que não está no lote não encerra nada
--   e3  vaga em duas fontes: só encerra quando as duas foram lidas; a leitura de uma lista vale mais que a da fonte
--   e4  vaga que volta reabre o mesmo sinal; lote antigo não reabre
--   e5  enviado mantém a situação; descartado e excluído não voltam, nem republicados; prova excluída também não
--   p1  15 pontos na vaga de nível mais alto da conta e 0 nas outras, e a vez passa quando ela encerra
--   t1  a leitura por conta separa tem_vaga, nao_tem_vaga e nao_consegui_ler
--   j1  juntar duas empresas com as mesmas ligações e leituras funciona, e a carga seguinte não duplica
--   k1  a decisão pede quem; endereço de outra conta é recusado; recusar tira os sinais de vigor, e confirmar de novo os traz
--   x1  lote fora do formato é recusado, e a mensagem não repete o conteúdo
--   Da volta da revisão de 24/12/2026:
--   b2  vaga que segue na lista, mas é recusada pela validação, não encerra o sinal; a que virou vaga de outro país encerra
--   v1  republicada: a tela mostra o link da que está no ar, sem ir e voltar; recusar a ligação dela tira o sinal
--   v2  endereço trocado (a homônima foi recusada): a tela mostra o link do endereço certo
--   v3  duas fontes: a vaga que sumiu de uma mostra o link da outra
--   d4  data que não existe recusa a vaga, não o lote; no dia da leitura, recusa o lote sem repetir o texto
--   u1  o mesmo número em dois endereços da conta são dois sinais, e a recusa de um não mexe no outro; a mesma cidade em
--       outra UF é outro sinal
--   e6  a prova excluída também segura o sinal quando a fonte dela não foi lida
--   e7  a vaga que volta não perde o acompanhar nem o rascunho aprovado
--   j2  junção de empresas desfeita à mão: a chave que ficou na outra conta não derruba o lote
--   Da segunda volta da revisão, 25/12/2026:
--   v4  o endereço recusado aqui e confirmado em outra conta: a tela mostra a vaga da própria conta, e recusar o que sobrou
--       tira o sinal
--   v5  na troca de link, a vaga que hoje é de outra conta não entra, mesmo sendo a mais nova
--   v6  a prova que a tela mostrava foi excluída, e há outra no ar: entra a outra
--   t2  uma vaga boa e outra ilegível no mesmo endereço: a conta tem vaga, e a leitura parcial não encerra nada
--   v7  a troca de link vale para o enviado e o aprovado, e não mexe no descartado
--   v8  a única prova foi excluída: o sinal encerra, e só uma vaga com outro link o reabre
--   e8  a vaga recusada de um endereço não segura a do outro; a prova de um endereço que não é mais da conta não segura nada
--   e9  a vaga que volta num lote já vencido não reabre o sinal nem perde o acompanhar
begin;
create temp table res (k text primary key, v text);
create function pg_temp.quer(c boolean, d text) returns void language plpgsql as $$
begin if c is not true then raise exception '%', coalesce(d, 'nulo'); end if; end $$;
create function pg_temp.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
create function pg_temp.emp(n text) returns bigint language sql as $$ select id from banco_central.empresas where nome = n $$;
create function pg_temp.lida(f text default 'portal_solides', s text default 'lida', i text default null) returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('fonte', f, 'situacao', s, 'identificador', i)) $$;
-- a vaga padrão, com o que o caso quiser trocar. dias: há quantos dias foi publicada (nulo = sem data)
create function pg_temp.vaga(o jsonb default '{}', dias int default 5) returns jsonb language plpgsql as $$
declare v jsonb := jsonb_build_object('fonte', 'portal_solides', 'identificador', 'aurora-inventada', 'empresa', 'Aurora Inventada',
  'numero', '101', 'titulo', 'Analista de Marketing', 'cidade', 'Curitiba', 'uf', 'PR', 'pais', 'BR',
  'publicada_em', pg_temp.hoje() - dias, 'grupo', 'marketing', 'nivel', 4) || o;
begin
  return jsonb_build_object('link', 'https://' || (v ->> 'identificador') || '.vagas.solides.com.br/vaga/' || (v ->> 'numero')) || v;
end $$;
create function pg_temp.site(o jsonb default '{}', dias int default null) returns jsonb language sql as $$
  select pg_temp.vaga('{"fonte": "portal_site_empresa", "identificador": "aurorainventada.com.br", "numero": null,
    "link": "https://www.aurorainventada.com.br/vagas/analista-de-marketing"}'::jsonb || o, dias) $$;
-- todo lote leva uma vaga de empresa sem conta, como a busca de verdade
create function pg_temp.lote(vagas jsonb, atras int default 0, leituras jsonb default null) returns jsonb language sql as $$
  select jsonb_build_object('formato', 's16-1', 'regra', 's16-v1', 'lido_em', pg_temp.hoje() - atras,
    'leituras', coalesce(leituras, jsonb_build_array(pg_temp.lida())),
    'vagas', vagas || jsonb_build_array(pg_temp.vaga('{"identificador": "outra-qualquer", "empresa": "Zinco Qualquer", "numero": "1"}'))) $$;
create function pg_temp.carga(vagas jsonb, atras int default 0, leituras jsonb default null) returns jsonb language sql as $$
  select banco_central.s16_carga(pg_temp.lote(vagas, atras, leituras)) $$;
create function pg_temp.lista(variadic v jsonb[]) returns jsonb language sql as $$ select to_jsonb(v) $$;
create function pg_temp.vivos(n text default 'Aurora Inventada') returns bigint language sql as $$
  select count(*) from banco_central.v_sinais_ativos where codigo_sinal = 'S16' and empresa_id = pg_temp.emp(n) $$;
create function pg_temp.todos() returns bigint language sql as $$ select count(*) from banco_central.sinais where codigo_sinal = 'S16' $$;
create function pg_temp.sinal(n text default 'Aurora Inventada') returns banco_central.sinais language sql as $$
  select s from banco_central.sinais s where codigo_sinal = 'S16' and empresa_id = pg_temp.emp(n) order by id limit 1 $$;
create function pg_temp.provas() returns bigint language sql as $$
  select count(*) from banco_central.sinal_evidencias e join banco_central.sinais s on s.id = e.sinal_id where s.codigo_sinal = 'S16' $$;
-- o ctid entra porque muda até na regravação igual: o atualizado_em não serve, já que tudo aqui é uma transação só
create function pg_temp.foto() returns text language sql as $$
  select jsonb_build_object(
    's', (select jsonb_agg(to_jsonb(s) || jsonb_build_object('ctid', s.ctid::text) order by id) from banco_central.sinais s where codigo_sinal = 'S16'),
    'e', (select jsonb_agg(to_jsonb(e) || jsonb_build_object('ctid', e.ctid::text) order by id) from banco_central.sinal_evidencias e),
    'l', (select jsonb_agg(to_jsonb(l) || jsonb_build_object('ctid', l.ctid::text) order by id) from banco_central.s16_ligacoes l),
    't', (select jsonb_agg(to_jsonb(t) || jsonb_build_object('ctid', t.ctid::text) order by id) from banco_central.s16_leituras t),
    'a', (select count(*) from banco_central.auditoria where tabela <> 'cargas'))::text $$;
-- os links que a cockpit.ler_sinais() entrega à tela, em ordem
create function pg_temp.tela() returns text language plpgsql as $$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-0000000000a1"}', true);
  set local role authenticated;
  select x.sinais into j from cockpit.ler_sinais() x;
  reset role;
  return (select string_agg(e #>> '{}', ' ' order by e #>> '{}') from jsonb_path_query(j, 'strict $.**.evidencia') e);
end $$;
create function pg_temp.link(numero text, i text default 'aurora-inventada') returns text language sql as $$
  select 'https://' || i || '.vagas.solides.com.br/vaga/' || numero $$;
create function pg_temp.erro(sql text) returns text language plpgsql as $$
begin execute sql; return null; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
create function pg_temp.erro_do_lote(l jsonb) returns text language plpgsql as $$
begin perform banco_central.s16_carga(l); return 'aceitou'; exception when others then return sqlerrm; end $$;
create function pg_temp.liga(n text, f text, i text, s text default 'confirmada') returns bigint language sql as $$
  insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, situacao, decidida_por, decidida_em)
  values (pg_temp.emp(n), f, i, n, s, case when s <> 'a_confirmar' then 'Pessoa Inventada' end, case when s <> 'a_confirmar' then now() end)
  returning id $$;

insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-4000-8000-0000000000a1', 'ana.inventada@motim.cc', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
values (gen_random_uuid(), '00000000-0000-4000-8000-0000000000a1', 'google', 'a1',
        '{"email": "ana.inventada@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now());
insert into banco_central.empresas (chave, nome, icp, situacao_hubspot, dominio)
select 'nome:S16 ' || n, n, icp, sit, dom from (values
  ('Aurora Inventada', 'sim', null, 'aurorainventada.com.br'), ('Grupo Boreal Metais', 'sim', 'lead', null),
  ('Cintilante', 'sim', null, null), ('Dunas (Filial Sul)', 'sim', null, 'dunasmoveis.com.br'), ('Tecnologia Digital', 'sim', null, null),
  ('Cliente Granito Azul', 'sim', 'cliente', null), ('Pequena Granito Verde', 'nao_ate_50', null, null)) v(n, icp, sit, dom);
select pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-inventada') \g /dev/null

create function pg_temp.caso_g1() returns void language plpgsql as $$
begin
  perform pg_temp.quer(count(*) = 2 and bool_and(c.relrowsecurity and c.relforcerowsecurity), 'RLS')
    from pg_class c where c.relnamespace = 'banco_central'::regnamespace and c.relname in ('s16_ligacoes', 's16_leituras');
  perform pg_temp.quer(not has_table_privilege(r, 'banco_central.' || t, q), r || ' tem ' || q || ' em ' || t)
    from unnest(array['anon', 'authenticated', 'service_role', 's16_captura']) r, unnest(array['s16_ligacoes', 's16_leituras']) t,
         unnest(array['select', 'insert', 'update', 'delete']) q;
  perform pg_temp.quer(not has_sequence_privilege(r, 'banco_central.' || t || '_id_seq', q), r || ' tem ' || q || ' na sequência de ' || t)
    from unnest(array['anon', 'authenticated', 'service_role', 's16_captura']) r, unnest(array['s16_ligacoes', 's16_leituras']) t,
         unnest(array['usage', 'select', 'update']) q;
  perform pg_temp.quer(count(*) = 9, 'funções: ' || count(*)) from pg_proc p where p.proname like 's16\_%' or p.pronamespace = 's16_coletor'::regnamespace;
  perform pg_temp.quer(not exists (select 1 from aclexplode(p.proacl) a where a.grantee <> p.proowner
                                     and not (p.pronamespace = 's16_coletor'::regnamespace and a.grantee = 's16_captura'::regrole))
                       and p.proacl is not null, p.proname || ' ' || coalesce(p.proacl::text, 'acl padrão'))
    from pg_proc p where p.proname like 's16\_%' or p.pronamespace = 's16_coletor'::regnamespace;
  perform pg_temp.quer(not has_schema_privilege(r, 's16_coletor', 'usage'), r || ' usa o s16_coletor') from unnest(array['anon', 'authenticated', 'service_role']) r;
  perform pg_temp.quer((select count(*) from pg_trigger where tgname in ('c_carimbo', 'b_exclusao') and tgrelid in ('banco_central.s16_ligacoes'::regclass, 'banco_central.s16_leituras'::regclass)) = 4, 'gatilhos');
end $$;
create function pg_temp.caso_g2() returns void language plpgsql as $$
declare l jsonb := pg_temp.lote(pg_temp.lista(pg_temp.vaga())); r jsonb; q text; e text[] := '{}';
begin
  perform pg_temp.quer((select not rolcanlogin and not rolsuper and not rolbypassrls from pg_roles where rolname = 's16_captura'), 'atributos do papel');
  perform pg_temp.quer(not has_schema_privilege('s16_captura', 'banco_central', 'usage'), 'usa o banco_central');
  set local role s16_captura;
  r := s16_coletor.carga(l);
  foreach q in array array['select * from banco_central.sinais', 'select * from banco_central.s16_ligacoes', 'select banco_central.s16_carga(''{}'')',
      'select banco_central.s16_compara(''[]'')', 'select banco_central.s16_decide_ligacao(1, ''confirmada'', ''x'')'] loop
    e := e || left(coalesce(pg_temp.erro(q), 'passou'), 5);
  end loop;
  reset role;
  perform pg_temp.quer(r ->> 'nova' = '1' and pg_temp.vivos() = 1, 'a carga pelo papel: ' || r::text);
  perform pg_temp.quer(e = array_fill('42501'::text, array[5]), e::text);
end $$;
create function pg_temp.caso_c1() returns void language plpgsql as $$
declare f text := pg_temp.foto(); r jsonb;
begin
  select jsonb_object_agg(c.identificador, coalesce(e.nome, '-') || ' ' || coalesce(c.motivo, c.situacao)) into r
    from banco_central.s16_compara((select jsonb_agg(pg_temp.vaga(jsonb_build_object('identificador', i, 'empresa', n)))
      from (values ('boreal-metais-sa', 'Outra Razão'), ('vagas-bm', 'Boréal  Metais LTDA'), ('bm2', 'Metais do Boreal e Filhos'), ('cintila', 'Cintilante Vidros'),
                   ('cintilante', 'Nome Fantasia'), ('ci3', 'Casa da Cintilante'), ('ci4', 'Loja Casa Vidros Cintilante'), ('dunasmoveis', 'Areia'),
                   ('du2', 'Dunas'), ('digital', 'Tecnologia Digital'), ('granito', 'Cliente Granito Azul'), ('verde', 'Pequena Granito Verde'),
                   ('boreal', 'Boreal'), ('sd', 'Grupo Sul (Cintilante)')) v(i, n))) c
    left join banco_central.empresas e on e.id = c.empresa_id;
  perform pg_temp.quer(r = '{"boreal-metais-sa": "Grupo Boreal Metais endereco", "vagas-bm": "Grupo Boreal Metais nome", "bm2": "Grupo Boreal Metais palavras",
    "cintila": "Cintilante palavras", "cintilante": "Cintilante endereco", "ci3": "Cintilante palavras", "ci4": "- sem_correspondencia",
    "dunasmoveis": "Dunas (Filial Sul) endereco", "du2": "Dunas (Filial Sul) nome", "digital": "- sem_correspondencia", "granito": "- sem_correspondencia",
    "verde": "- sem_correspondencia", "boreal": "- sem_correspondencia", "sd": "Cintilante palavras"}', r::text);
  perform pg_temp.quer(f = pg_temp.foto(), 'a comparação gravou');
end $$;
create function pg_temp.caso_c2() returns void language plpgsql as $$
declare r text;
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante', 'recusada');
  perform pg_temp.liga('Grupo Boreal Metais', 'portal_solides', 'cintila-vidros');
  select string_agg(c.identificador || '=' || c.situacao || ':' || coalesce(e.nome, '-'), ' ' order by c.identificador collate "C") into r
    from banco_central.s16_compara(pg_temp.lista(pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante"}'),
      pg_temp.vaga('{"identificador": "cintila-vidros", "empresa": "Cintilante"}'), pg_temp.vaga('{"identificador": "cintila-vidros", "empresa": "Cintilante Vidros"}'),
      pg_temp.vaga('{"identificador": "Cintilante Vidros", "empresa": "Cintilante"}'), pg_temp.vaga('{"identificador": "cin", "fonte": "portal_gupy", "empresa": "Cintilante"}'),
      pg_temp.vaga('{"identificador": "sem-nome", "empresa": " "}'))) c left join banco_central.empresas e on e.id = c.empresa_id;
  perform pg_temp.quer(r = 'cintila-vidros=confirmada:Grupo Boreal Metais cintilante=recusada:Cintilante', r);
end $$;
create function pg_temp.caso_n1() returns void language plpgsql as $$
declare r jsonb := pg_temp.carga(pg_temp.lista(pg_temp.vaga())); s banco_central.sinais := pg_temp.sinal(); h date := pg_temp.hoje(); e record;
begin
  perform pg_temp.quer(r - 'carga_id' = '{"vagas": 2, "nova": 1, "sem_ligacao": 1, "ligacoes_novas": 0, "evidencias_novas": 1, "sinais_encerrados": 0}', r::text);
  perform pg_temp.quer((s.tipo, s.fonte, s.subtipo, s.classificacao_origem, s.confianca, s.situacao, s.pontos::int, s.data, s.valido_ate, s.chave_dedup, s.evidencia_url, s.evidencia_trecho, s.pessoa_id)
    is not distinct from ('vaga_marketing', 'portal_solides', 'marketing', 'dito', 'alta', 'novo', 15, h - 5, h + 17, 'S16|' || s.empresa_id || '|portal_solides|aurora-inventada|101',
        'https://aurora-inventada.vagas.solides.com.br/vaga/101', 'Analista de Marketing (Curitiba/PR)', null::bigint), to_jsonb(s)::text);
  perform pg_temp.quer(s.detalhes = jsonb_build_object('titulo', 'Analista de Marketing', 'cidade', 'Curitiba', 'uf', 'PR', 'publicada_em', h - 5, 'numero', '101',
    'identificador', 'aurora-inventada', 'grupo_termo', 'marketing', 'nivel', 4, 'regra', 's16-v1', 'primeira_vez_vista', h, 'ultima_vez_vista', h), s.detalhes::text);
  select * into e from banco_central.sinal_evidencias where sinal_id = s.id;
  perform pg_temp.quer((e.fonte, e.url, e.trecho, e.data_lida, e.fonte_da_data) = (s.fonte, s.evidencia_url, s.evidencia_trecho, h - 5, 'publicacao'), to_jsonb(e)::text);
  perform pg_temp.quer(s.criado_por = 'coletor_s16' and s.carga_id = (r ->> 'carga_id')::bigint and e.carga_id = s.carga_id
    and (select c.situacao = 'ok' and c.resumo = r - 'carga_id' from banco_central.cargas c where c.id = s.carga_id), 'autor ou carga');
end $$;
create function pg_temp.caso_n2() returns void language plpgsql as $$
declare r jsonb; v jsonb := pg_temp.lista(pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante"}'));
begin
  r := pg_temp.carga(v);
  perform pg_temp.quer(r ->> 'ligacoes_novas' = '1' and r ->> 'sem_ligacao' = '2' and pg_temp.todos() = 0, r::text);
  perform pg_temp.quer((select (l.situacao, l.nome_na_fonte, l.motivo, l.decidida_por) is not distinct from ('a_confirmar', 'Cintilante', 'endereco', null::text)
    from banco_central.s16_ligacoes l where l.empresa_id = pg_temp.emp('Cintilante')), 'a ligação');
  r := pg_temp.carga(v);
  perform pg_temp.quer(r ->> 'ligacoes_novas' = '0' and (select count(*) from banco_central.s16_ligacoes) = 2, 'duplicou: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"identificador": "boreal-metais", "empresa": "Boreal Metais rh@exemplo.test"}'), pg_temp.vaga('{"identificador": "dunas", "empresa": "Dunas (41) 99999-0000"}')));
  perform pg_temp.quer(r ->> 'ligacoes_novas' = '0', 'contato no nome da empresa: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"identificador": "boreal-metais", "empresa": "Boreal Metais"}'), pg_temp.vaga('{"identificador": "dunas", "empresa": "Dunas"}')));
  perform pg_temp.quer(r ->> 'ligacoes_novas' = '2', 'as mesmas, sem o contato: ' || r::text);
  perform pg_temp.quer(pg_temp.foto() not like '%Zinco%' and not exists (select 1 from banco_central.auditoria a where a.depois::text like '%Zinco%'), 'guardou empresa sem conta');
end $$;
create function pg_temp.caso_n3() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante', 'recusada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante"}')));
  perform pg_temp.quer(r ->> 'ligacoes_novas' = '0' and pg_temp.todos() = 0, r::text);
end $$;
create function pg_temp.caso_n4() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 3);
  update banco_central.empresas set situacao_hubspot = 'cliente' where nome = 'Aurora Inventada';
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}')));
  perform pg_temp.quer(r ->> 'fora_do_pool' = '1' and r ->> 'conhecida' = '1' and pg_temp.vivos() = 1 and (pg_temp.sinal()).valido_ate = pg_temp.hoje() + 17, r::text);
end $$;
create function pg_temp.caso_r1() returns void language plpgsql as $$
declare f text; r jsonb; i int; l jsonb := pg_temp.lote(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga(), pg_temp.vaga('{"numero": "102"}', 1), pg_temp.vaga('{"numero": "103", "titulo": "Redator"}', null), pg_temp.site(),
    pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante"}'), pg_temp.vaga('{"numero": "104", "titulo": "Head de PR"}', 91)), 0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')));
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "105", "titulo": "Jornalista"}')), 4);  -- sai da lista no lote de baixo
  r := banco_central.s16_carga(l);
  perform pg_temp.quer(r ->> 'nova' = '2' and r ->> 'evidencias_novas' = '4' and r ->> 'sinais_encerrados' = '1', 'preparo: ' || r::text);
  f := pg_temp.foto();
  for i in 1..2 loop
    r := banco_central.s16_carga(l);
    perform pg_temp.quer(f = pg_temp.foto(), 'mudou na repetição ' || i || ': ' || r::text);
  end loop;
  perform pg_temp.quer(r ->> 'nova' is null and r ->> 'conhecida' = '5' and r ->> 'evidencias_novas' = '0' and r ->> 'ligacoes_novas' = '0' and r ->> 'sinais_encerrados' = '0', r::text);
end $$;
create function pg_temp.caso_r2() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 88)), 4);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "201", "titulo": "ANALISTA  de marketing", "cidade": "curitiba"}', 0)));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and r ->> 'evidencias_novas' = '1' and pg_temp.todos() = 1 and pg_temp.provas() = 2, 'republicada: ' || r::text);
  perform pg_temp.quer((pg_temp.sinal()).valido_ate = pg_temp.hoje() + 17 and (pg_temp.sinal()).data = pg_temp.hoje() - 88, 'validade da republicada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "201"}', 0), pg_temp.vaga('{"numero": "202", "cidade": "Londrina"}', 0)));
  perform pg_temp.quer(r ->> 'nova' = '1' and pg_temp.todos() = 2, 'outra cidade: ' || r::text);
  update banco_central.sinais set data = data - 3 where codigo_sinal = 'S16' and detalhes ->> 'cidade' = 'Curitiba';  -- 91 dias antes de hoje
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "203"}', 0), pg_temp.vaga('{"numero": "204"}', 1)));
  perform pg_temp.quer(r ->> 'nova' = '1' and r ->> 'conhecida' = '1' and pg_temp.todos() = 3, 'mais de 90 dias: ' || r::text);
end $$;
create function pg_temp.caso_r3() returns void language plpgsql as $$
declare r jsonb; s banco_central.sinais;
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')));
  s := pg_temp.sinal();
  perform pg_temp.quer(r ->> 'nova' = '1' and pg_temp.todos() = 1 and pg_temp.provas() = 2 and s.fonte = 'portal_solides' and s.fontes_extra = '{portal_site_empresa}', r::text || to_jsonb(s)::text);
  delete from banco_central.sinais where false;
  r := pg_temp.carga(pg_temp.lista(pg_temp.site('{"titulo": "Redator", "link": "https://aurorainventada.com.br/vagas/redator%20pleno"}')), 0, pg_temp.lista(pg_temp.lida('portal_site_empresa')));
  perform pg_temp.quer(exists (select 1 from banco_central.sinais where chave_dedup = 'S16|' || pg_temp.emp('Aurora Inventada') || '|portal_site_empresa|https://aurorainventada.com.br/vagas/redator%20pleno'), 'sem número, a chave é o link');
end $$;
create function pg_temp.caso_r4() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102"}')), 2);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"titulo": "Analista de Marketing Pleno"}'), pg_temp.vaga('{"numero": "102", "titulo": "Analista de Marketing Sênior"}')));
  perform pg_temp.quer(r ->> 'conhecida' = '2' and pg_temp.todos() = 1 and (pg_temp.sinal()).evidencia_trecho = 'Analista de Marketing (Curitiba/PR)', r::text);
end $$;
create function pg_temp.caso_d1() returns void language plpgsql as $$
declare s banco_central.sinais; r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', null)), 6);
  s := pg_temp.sinal();
  perform pg_temp.quer((s.data, s.classificacao_origem, s.confianca, s.valido_ate) = (pg_temp.hoje() - 6, 'inferido', 'media', pg_temp.hoje() + 11) and not s.detalhes ? 'publicada_em', to_jsonb(s)::text);
  perform pg_temp.quer((select fonte_da_data = 'primeira_vez_vista' and data_lida = pg_temp.hoje() - 6 from banco_central.sinal_evidencias where sinal_id = s.id), 'a evidência');
  -- como se tivesse sido vista pela primeira vez há 90 e há 91 dias
  update banco_central.sinal_evidencias set data_lida = pg_temp.hoje() - 90 where sinal_id = s.id;
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', null)));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and pg_temp.vivos() = 1, '90 dias: ' || r::text);
  update banco_central.sinal_evidencias set data_lida = pg_temp.hoje() - 91 where sinal_id = s.id;
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', null)));
  perform pg_temp.quer(r ->> 'fora_do_prazo' = '1' and pg_temp.todos() = 1, '91 dias: ' || r::text);
end $$;
create function pg_temp.caso_d2() returns void language plpgsql as $$
declare r jsonb := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "90", "cidade": "A"}', 90), pg_temp.vaga('{"numero": "91", "cidade": "B"}', 91), pg_temp.vaga('{"numero": "92", "cidade": "C"}', -1)));
begin
  perform pg_temp.quer(r ->> 'nova' = '1' and r ->> 'fora_do_prazo' = '2' and (pg_temp.sinal()).detalhes ->> 'numero' = '90', r::text);
  perform pg_temp.quer((select vagas = 1 from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada')), 'vaga fora do prazo contada na leitura');
end $$;
create function pg_temp.caso_d3() returns void language plpgsql as $$
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "85"}', 85)));
  perform pg_temp.quer((pg_temp.sinal()).valido_ate = pg_temp.hoje() + 5, 'passou dos 90 dias da publicação');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "85"}', 85)), 3);
  perform pg_temp.quer((pg_temp.sinal()).valido_ate = pg_temp.hoje() + 5 and (pg_temp.sinal()).detalhes ->> 'ultima_vez_vista' = pg_temp.hoje()::text, 'a leitura antiga mudou o sinal');
end $$;
create function pg_temp.caso_b1() returns void language plpgsql as $$
declare r jsonb := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "1", "pais": "PT", "cidade": "Lisboa", "uf": null}'), pg_temp.vaga('{"numero": "2", "pais": null}'),
  pg_temp.vaga('{"numero": "3", "uf": "XX"}'), pg_temp.vaga('{"numero": "4", "cidade": null, "uf": null}')));
begin
  perform pg_temp.quer(r ->> 'fora_do_brasil' = '3' and r ->> 'nova' = '1' and (pg_temp.sinal()).evidencia_trecho = 'Analista de Marketing', r::text);
end $$;
create function pg_temp.caso_l1() returns void language plpgsql as $$
declare r jsonb; j text; perfil text := 'https://www.linkedin.com/in/bloqueada-inventada'; e text;
begin
  insert into banco_central.pessoas (chave, nome, linkedin_url, opt_out) values ('linkedin:bloqueada-inventada', 'Bloqueada Inventada', perfil, true);
  perform pg_temp.quer(exists (select 1 from cockpit.pessoas_bloqueadas() b join banco_central.pessoas p on p.id = b.pessoa_id where p.chave = 'linkedin:bloqueada-inventada'), 'a pessoa deveria estar bloqueada');
  e := pg_temp.erro($q$select pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'www.linkedin.com')$q$);
  perform pg_temp.quer(e like '23514%', 'ligação com rede social: ' || coalesce(e, 'aceitou'));
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(),
    pg_temp.vaga(jsonb_build_object('numero', '11', 'titulo', 'Redator', 'link', perfil)),
    pg_temp.vaga(jsonb_build_object('numero', '12', 'titulo', 'Redator', 'link', perfil || '#https://aurora-inventada.vagas.solides.com.br/vaga/12')),
    pg_temp.vaga(jsonb_build_object('numero', '13', 'titulo', 'Redator', 'link', 'https://aurora-inventada.vagas.solides.com.br@www.linkedin.com/in/bloqueada-inventada')),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', perfil)),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', perfil || '/aurorainventada.com.br/vagas')),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'identificador', 'linkedin.com', 'link', perfil)),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', 'https://aurorainventada.com.br/vaga?de=' || perfil)),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', 'https://exemplo.test/bloqueada-inventada/aurorainventada.com.br/vagas')),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', 'https://aurorainventada.com.br/ir/' || perfil)),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', 'https://aurorainventada.com.br/ir/www.linkedin.com/in/bloqueada-inventada')),
    pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', 'https://aurorainventada.com.br/ir/https%3A%2F%2Fexemplo.test%2Fbloqueada-inventada'))),
    0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')));
  perform pg_temp.quer(r ->> 'nova' = '1' and r ->> 'link_invalido' = '11' and pg_temp.todos() = 1, r::text);
  perform pg_temp.quer(pg_temp.foto() not like '%bloqueada-inventada%', 'o perfil ficou guardado');
  j := pg_temp.tela();
  perform pg_temp.quer(j = pg_temp.link('101'), 'a tela deveria mostrar só a vaga: ' || coalesce(j, 'nada'));
end $$;
create function pg_temp.caso_l2() returns void language plpgsql as $$
declare r jsonb; b text := 'https://aurora-inventada.vagas.solides.com.br/vaga/';
begin
  r := pg_temp.carga(pg_temp.lista(
    pg_temp.vaga(jsonb_build_object('link', b || '101?origem=x')), pg_temp.vaga(jsonb_build_object('link', b || '999')), pg_temp.vaga('{"link": "http://aurora-inventada.vagas.solides.com.br/vaga/101"}'),
    pg_temp.vaga('{"link": "https://outra-qualquer.vagas.solides.com.br/vaga/101"}'), pg_temp.vaga(jsonb_build_object('link', b || E'101\n')), pg_temp.vaga('{"numero": null, "link": "https://aurora-inventada.vagas.solides.com.br/vaga/"}'),
    pg_temp.vaga('{"titulo": "Redator: envie para rh@exemplo.test"}'), pg_temp.vaga('{"titulo": "Redator (41) 99999-0000"}'), pg_temp.vaga('{"titulo": "Redator www.exemplo.test"}'), pg_temp.vaga('{"cidade": "Curitiba 41999990000"}'),
    pg_temp.vaga('{"cidade": "rh@exemplo.test"}'), pg_temp.vaga('{"cidade": "Curitiba www.exemplo.test"}'), pg_temp.vaga('{"cidade": "linkedin.com/in/fulana-inventada"}'), pg_temp.vaga('{"cidade": "Curitiba 2"}'),
    pg_temp.vaga('{"titulo": "Redator linkedin.com/in/fulana-inventada"}'), pg_temp.vaga('{"titulo": "Redator (41) 2026-2027"}'), pg_temp.vaga('{"titulo": "Redator 2026-2027-9999"}'),
    pg_temp.vaga('{"titulo": " "}'), pg_temp.vaga('{"nivel": "alto"}'), pg_temp.vaga('{"grupo": "vendas"}'), pg_temp.vaga('{"publicada_em": "ontem"}')));
  perform pg_temp.quer(r ->> 'link_invalido' = '6' and r ->> 'com_contato' = '11' and r ->> 'invalida' = '4' and pg_temp.todos() = 0, r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"titulo": "Estágio em Marketing 2026/2027", "recrutador": "SENTINELA", "email": "SENTINELA", "telefone": "SENTINELA", "descricao": "SENTINELA"}'),
    pg_temp.vaga('{"numero": "102", "titulo": "Estágio em Comunicação 2026-2027"}'), pg_temp.vaga('{"numero": "103", "titulo": "Redator .NET/Conteúdo"}')));
  perform pg_temp.quer(r ->> 'nova' = '3', r::text);
  perform pg_temp.quer(pg_temp.foto() not like '%SENTINELA%' and not exists (select 1 from banco_central.auditoria a where a.depois::text like '%SENTINELA%'), 'campo de recrutador guardado');
end $$;
create function pg_temp.caso_e1() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(pg_temp.vivos() = 1, 'preparo');
  r := pg_temp.carga('[]');
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0 and (pg_temp.sinal()).situacao = 'expirado'
    and (pg_temp.sinal()).valido_ate = pg_temp.hoje() - 1 and (pg_temp.sinal()).detalhes ->> 'encerrada_em' = pg_temp.hoje()::text, r::text || to_jsonb(pg_temp.sinal())::text);
end $$;
create function pg_temp.caso_e2() returns void language plpgsql as $$
declare r jsonb; x jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  foreach x in array array[pg_temp.lida('portal_solides', 'recusou'), pg_temp.lida('portal_solides', 'falhou'), pg_temp.lida('portal_solides', 'lida', 'outra-qualquer'),
      pg_temp.lida('portal_solides', 'recusou', 'aurora-inventada')] loop
    r := pg_temp.carga('[]', 0, pg_temp.lista(x));
    perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 1 and (pg_temp.sinal()).valido_ate = pg_temp.hoje() + 15, x::text || r::text);
  end loop;
end $$;
create function pg_temp.caso_e3() returns void language plpgsql as $$
declare r jsonb; duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa', 'lida', 'aurorainventada.com.br'));
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 2, duas);
  r := pg_temp.carga('[]');
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0', 'só a Sólides foi lida: ' || r::text);
  r := pg_temp.carga('[]', 0, duas || pg_temp.lida('portal_solides', 'falhou', 'aurora-inventada'));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0', 'a lista da empresa falhou: ' || r::text);
  r := pg_temp.carga('[]', 0, duas);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1', 'as duas lidas: ' || r::text);
end $$;
create function pg_temp.caso_e4() returns void language plpgsql as $$
declare r jsonb; s banco_central.sinais;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  perform pg_temp.carga('[]', 2);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  perform pg_temp.quer(pg_temp.vivos() = 0 and (pg_temp.sinal()).valido_ate = pg_temp.hoje() - 3, 'o lote antigo reabriu: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  s := pg_temp.sinal();
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.todos() = 1 and s.situacao = 'novo' and s.valido_ate = pg_temp.hoje() + 17 and s.pontos = 15 and not s.detalhes ? 'encerrada_em', to_jsonb(s)::text);
end $$;
create function pg_temp.caso_e5() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Jornalista"}')), 2);
  -- enviado de verdade pede rascunho aprovado (é do S01): aqui basta a situação, com os gatilhos parados
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'enviado' where detalhes ->> 'numero' = '101';
  set local session_replication_role = origin;
  perform banco_central.sinal_descarta((select id from banco_central.sinais where detalhes ->> 'numero' = '102'), 'não serve', 'Pessoa Inventada');
  delete from banco_central.sinais where detalhes ->> 'numero' = '103';
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "202", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Jornalista"}'), pg_temp.vaga('{"numero": "203", "titulo": "Jornalista"}')));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and r ->> 'sinal_descartado' = '2' and r ->> 'sinal_excluido' = '2' and pg_temp.todos() = 3 and pg_temp.provas() = 3, r::text);
  perform pg_temp.quer((select string_agg(situacao || case when excluido_em is null then '' else ' excluído' end, ',' order by detalhes ->> 'numero') from banco_central.sinais where codigo_sinal = 'S16')
    = 'enviado,descartado,novo excluído' and pg_temp.vivos() = 1, 'situações');
  delete from banco_central.sinal_evidencias where sinal_id = (pg_temp.sinal()).id;
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'evidencias_novas' = '0' and pg_temp.provas() = 3, 'a prova excluída voltou: ' || r::text);
  perform pg_temp.carga('[]', 0);
  update banco_central.sinais set detalhes = detalhes || jsonb_build_object('ultima_vez_vista', pg_temp.hoje() - 1) where detalhes ->> 'numero' = '101';
  r := pg_temp.carga('[]', 0);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0 and (pg_temp.sinal()).situacao = 'enviado', 'o enviado: ' || r::text);
end $$;
create function pg_temp.caso_p1() returns void language plpgsql as $$
declare q text := $q$select string_agg((detalhes ->> 'numero') || '=' || pontos, ' ' order by detalhes ->> 'numero') from banco_central.v_sinais_ativos where codigo_sinal = 'S16'$q$; p text;
  a jsonb := pg_temp.vaga('{"numero": "1", "titulo": "Estágio em Marketing", "nivel": 0}'); b jsonb := pg_temp.vaga('{"numero": "2", "titulo": "Analista de PR", "nivel": 4}', 9);
  c jsonb := pg_temp.vaga('{"numero": "3", "titulo": "Analista de Marca", "nivel": 4}', 4); d jsonb := pg_temp.vaga('{"numero": "4", "titulo": "Head de Marketing", "nivel": 8}', 30);
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante');
  perform pg_temp.carga(pg_temp.lista(a, b, c, pg_temp.vaga('{"numero": "5", "identificador": "cintilante", "nivel": 1}')), 3);
  execute q into p; perform pg_temp.quer(p = '1=0 2=0 3=15 5=15', 'a mais nova desempata: ' || p);
  perform pg_temp.carga(pg_temp.lista(a, b, c, d), 2, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou')));
  execute q into p; perform pg_temp.quer(p = '1=0 2=0 3=0 4=15 5=15', 'o nível mais alto: ' || p);
  perform pg_temp.carga(pg_temp.lista(a, b));
  execute q into p; perform pg_temp.quer(p = '1=0 2=15', 'a vez passa: ' || p);
  perform pg_temp.quer((select pontos_total = 15 from (select sum(pontos) pontos_total from banco_central.v_sinais_ativos where empresa_id = pg_temp.emp('Aurora Inventada')) x), 'a soma da conta');
end $$;
create function pg_temp.caso_t1() returns void language plpgsql as $$
declare q text := $q$select string_agg(e.nome || '=' || l.situacao || '/' || l.resultado || '/' || coalesce(l.vagas::text, '-') || '/' || coalesce((pg_temp.hoje() - l.ultima_lista_em)::text, '-'), ' ' order by e.nome)
    from banco_central.s16_leituras l join banco_central.empresas e on e.id = l.empresa_id where e.nome in ('Aurora Inventada', 'Cintilante', 'Dunas (Filial Sul)') and l.excluido_em is null$q$; p text;
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102"}')), 2);
  execute q into p;
  perform pg_temp.quer(p = 'Aurora Inventada=lista_com_vagas/tem_vaga/2/2 Cintilante=lista_zero_vaga/nao_tem_vaga/0/2 Dunas (Filial Sul)=pagina_nao_achada/nao_consegui_ler/-/-', p);
  perform pg_temp.quer((select count(*) = (select count(*) from banco_central.v_pool_icp) from banco_central.s16_leituras), 'uma linha por conta do pool');
  perform pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou'), pg_temp.lida('portal_solides', 'recusou', 'cintilante')));
  execute q into p;
  perform pg_temp.quer(p = 'Aurora Inventada=site_falhou/nao_consegui_ler/-/2 Cintilante=site_recusou/nao_consegui_ler/-/2 Dunas (Filial Sul)=pagina_nao_achada/nao_consegui_ler/-/-', p);
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 1);
  execute q into p;
  perform pg_temp.quer(p like 'Aurora Inventada=site_falhou/%', 'o lote antigo escreveu por cima: ' || p);
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante"}')), 0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_solides', 'falhou', 'aurora-filial')));
  execute q into p;
  perform pg_temp.quer(p like 'Aurora Inventada=site_falhou/nao_consegui_ler/-/2 %', 'um dos dois endereços falhou: ' || p);
end $$;
create function pg_temp.caso_j1() returns void language plpgsql as $$
declare r jsonb; l jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "cintilante", "empresa": "Cintilante", "numero": "7"}'), pg_temp.vaga('{"identificador": "dunas", "empresa": "Dunas", "numero": "8"}'));
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'dunas', 'a_confirmar');
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'dunas', 'a_confirmar');
  perform pg_temp.carga(l, 2);
  perform pg_temp.quer(pg_temp.todos() = 2, 'preparo');
  perform banco_central.juntar_empresas(pg_temp.emp('Aurora Inventada'), pg_temp.emp('Cintilante'), 'é a mesma', 'Pessoa Inventada');
  r := pg_temp.carga(l);
  perform pg_temp.quer(r ->> 'conhecida' = '2' and r ->> 'nova' is null and pg_temp.todos() = 2, r::text);
  perform pg_temp.quer((select count(*) = 1 and max(vagas) = 2 from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada') and excluido_em is null), 'a leitura da conta juntada');
end $$;
create function pg_temp.caso_k1() returns void language plpgsql as $$
declare i bigint; e text; o bigint := pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada', 'a_confirmar'); r jsonb;
begin
  select id into i from banco_central.s16_ligacoes where empresa_id = pg_temp.emp('Aurora Inventada');
  perform pg_temp.quer(pg_temp.erro(format('select banco_central.s16_decide_ligacao(%s, %L, %L)', x.l, x.d, x.p)) like 'P0001 s16_decide_ligacao: ' || x.m || '%', x.m)
    from (values (o, 'recusada', ' ', 'falta quem'), (o, 'talvez', 'Pessoa', 'a decisão é'), (0, 'recusada', 'Pessoa', 'ligação 0 não'), (o, 'confirmada', 'Pessoa', 'este endereço já')) x(l, d, p, m);
  e := pg_temp.erro(format('update banco_central.s16_ligacoes set situacao = %L, decidida_por = %L, decidida_em = now() where id = %s', 'confirmada', 'x', o));
  perform pg_temp.quer(e like '23505%', 'dois donos para o mesmo endereço: ' || coalesce(e, 'aceitou'));
  e := pg_temp.erro(format('update banco_central.s16_ligacoes set situacao = %L where id = %s', 'recusada', o));
  perform pg_temp.quer(e like '23514%', 'decisão sem quem: ' || coalesce(e, 'aceitou'));
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 1);
  -- sinal que hoje vem de outra fonte não sai com a recusa deste endereço
  update banco_central.sinais set fonte = 'portal_site_empresa' where codigo_sinal = 'S16';
  perform banco_central.s16_decide_ligacao(i, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 1, 'a recusa tirou o sinal de outra fonte');
  update banco_central.sinais set fonte = 'portal_solides' where codigo_sinal = 'S16';
  perform banco_central.s16_decide_ligacao(i, 'confirmada', 'Pessoa Inventada');
  perform banco_central.s16_decide_ligacao(i, 'recusada', 'Pessoa Inventada', 'é outra empresa');
  perform pg_temp.quer((select situacao = 'recusada' and decidida_por = 'Pessoa Inventada' and decidida_em is not null and observacao = 'é outra empresa' and atualizado_por = 'Pessoa Inventada'
    from banco_central.s16_ligacoes where id = i) and pg_temp.vivos() = 0, 'recusar não tirou o sinal de vigor');
  perform pg_temp.quer(exists (select 1 from banco_central.auditoria where tabela = 's16_ligacoes' and operacao = 'UPDATE' and chave ->> 'id' = i::text and feito_por = 'Pessoa Inventada'), 'a decisão não foi auditada');
  perform banco_central.s16_decide_ligacao(i, 'confirmada', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.todos() = 1, 'confirmar de novo: ' || r::text);
end $$;
create function pg_temp.caso_x1() returns void language plpgsql as $$
declare b jsonb := pg_temp.lote(pg_temp.lista(pg_temp.vaga())); f text := pg_temp.foto(); r record; e text;
begin
  for r in select * from (values
      ('formato', b || '{"formato": "SENTINELA"}', 'formato desconhecido'), ('lista no topo', '[]', 'formato desconhecido'),
      ('sem dia', b - 'lido_em', 'falta o dia'), ('futuro', b || jsonb_build_object('lido_em', pg_temp.hoje() + 1), 'leitura no futuro'),
      ('antigo', b || jsonb_build_object('lido_em', pg_temp.hoje() - 11), 'leitura no futuro'), ('sem leituras', b || '{"leituras": []}', 'leituras e vagas'),
      ('vagas não é lista', b || '{"vagas": {}}', 'leituras e vagas'),
      ('vagas demais', b || jsonb_build_object('vagas', (select jsonb_agg(1) from generate_series(1, 5001))), 'leituras e vagas'),
      ('Gupy', b || jsonb_build_object('leituras', pg_temp.lista(pg_temp.lida('portal_gupy'))), 'leitura repetida'),
      ('situação', b || jsonb_build_object('leituras', pg_temp.lista(pg_temp.lida('portal_solides', 'SENTINELA'))), 'leitura repetida'),
      ('repetida', b || jsonb_build_object('leituras', pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_solides', 'falhou'))), 'leitura repetida'),
      ('fonte vazia', b || '{"vagas": []}', 'fonte lida por inteiro')) x(k, l, m) loop
    e := pg_temp.erro_do_lote(r.l);
    perform pg_temp.quer(e like 's16_carga: ' || r.m || '%' and e not like '%SENTINELA%', r.k || ': ' || e);
  end loop;
  perform pg_temp.quer(f = pg_temp.foto(), 'lote recusado gravou');
  e := banco_central.s16_carga(b || jsonb_build_object('vagas', '[]'::jsonb, 'leituras', pg_temp.lista(pg_temp.lida('portal_solides', 'lida', 'aurora-inventada')))) ->> 'vagas';
  perform pg_temp.quer(e = '0', 'uma empresa sem vaga é leitura válida');
end $$;

create function pg_temp.caso_b2() returns void language plpgsql as $$
declare r jsonb; x record;
begin
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "cintilante", "numero": "7"}')), 2);
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.vivos('Cintilante') = 1, 'preparo');
  for x in select * from (values
      ('título com telefone', pg_temp.vaga('{"titulo": "Analista de Marketing 41 99999-0000"}'), 'com_contato'),
      ('cidade com e-mail', pg_temp.vaga('{"cidade": "rh@exemplo.test"}'), 'com_contato'),
      ('título longo', pg_temp.vaga(jsonb_build_object('titulo', repeat('a', 201))), 'invalida'),
      ('data torta', pg_temp.vaga('{"publicada_em": "ontem"}'), 'invalida'),
      ('data que não existe', pg_temp.vaga('{"publicada_em": "2026-02-30"}'), 'invalida'),
      ('nível torto', pg_temp.vaga('{"nivel": "alto"}'), 'invalida'),
      ('link torto', pg_temp.vaga(jsonb_build_object('link', pg_temp.link('101') || '?origem=x')), 'link_invalido'),
      ('UF torta', pg_temp.vaga('{"uf": "XX"}'), 'fora_do_brasil'),
      ('sem país', pg_temp.vaga('{"pais": null}'), 'fora_do_brasil'),
      ('país por extenso', pg_temp.vaga('{"pais": "Brasil"}'), 'fora_do_brasil'),
      ('publicada no futuro', pg_temp.vaga('{}', -1), 'fora_do_prazo')) v(k, vaga, motivo) loop
    begin
      r := pg_temp.carga(pg_temp.lista(x.vaga));
      perform pg_temp.quer(r ->> x.motivo = '1' and r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 1 and pg_temp.vivos('Cintilante') = 0, x.k || ': ' || r::text);
      perform pg_temp.quer((select resultado = 'nao_consegui_ler' and vagas is null from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada'))
        and (select resultado = 'nao_tem_vaga' from banco_central.s16_leituras where empresa_id = pg_temp.emp('Cintilante')), x.k || ': a leitura');
      raise exception 'próximo';
    exception when others then if sqlerrm <> 'próximo' then raise; end if;
    end;
  end loop;
  -- sem endereço legível, segura a fonte toda; sem a fonte, também; de outra fonte, não segura nada
  for x in select * from (values ('endereço torto', '{"identificador": "Aurora Inventada"}'::jsonb, '0'), ('sem endereço', '{"identificador": null}', '0'),
      ('sem fonte', '{"fonte": null}', '0'), ('outra fonte', '{"fonte": "portal_gupy"}', '2')) v(k, troca, fim) loop
    begin
      r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(x.troca)));
      perform pg_temp.quer(r ->> 'sinais_encerrados' = x.fim, x.k || ': ' || r::text);
      raise exception 'próximo';
    exception when others then if sqlerrm <> 'próximo' then raise; end if;
    end;
  end loop;
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"titulo": "Redator rh@exemplo.test", "numero": "102"}'), pg_temp.vaga('{"titulo": "Jornalista", "numero": "103"}')));
  perform pg_temp.quer(pg_temp.vivos() = 2 and (select situacao = 'lista_com_vagas' and vagas = 1 from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada')), 'uma boa e uma recusada: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"pais": "PT", "uf": null}'), pg_temp.vaga('{"titulo": "Jornalista", "numero": "103"}')));
  perform pg_temp.quer(r ->> 'fora_do_brasil' = '1' and (pg_temp.sinal()).situacao = 'expirado' and pg_temp.vivos() = 1, 'virou vaga de outro país: ' || r::text);
end $$;
create function pg_temp.caso_v1() returns void language plpgsql as $$
declare r jsonb; f text; i bigint; nova jsonb := pg_temp.vaga('{"numero": "201", "titulo": "ANALISTA DE MARKETING"}', 1);
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('101'), 'preparo');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), nova), 3);
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('101'), 'com as duas no ar, fica a do sinal: ' || pg_temp.tela());
  r := pg_temp.carga(pg_temp.lista(nova), 1);
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('201') and pg_temp.todos() = 1 and (pg_temp.sinal()).detalhes ->> 'numero' = '201'
    and (pg_temp.sinal()).evidencia_trecho = 'ANALISTA DE MARKETING (Curitiba/PR)' and (pg_temp.sinal()).fontes_extra = '{}', 'saiu a do sinal: ' || pg_temp.tela() || r::text);
  f := pg_temp.foto();
  perform pg_temp.carga(pg_temp.lista(nova), 1);
  perform pg_temp.quer(f = pg_temp.foto(), 'a repetição do lote mudou algo');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 3);
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('201'), 'o lote antigo trocou o link: ' || pg_temp.tela());
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), nova));
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('201') and pg_temp.todos() = 1, 'a antiga voltou: fica a que está na tela: ' || pg_temp.tela());
  -- três republicadas, a do sinal saiu e uma prova foi excluída: entra a mais nova das outras
  perform pg_temp.carga(pg_temp.lista(nova, pg_temp.vaga('{"numero": "301"}', 3), pg_temp.vaga('{"numero": "302"}', 2), pg_temp.vaga('{"numero": "303"}', 0)));
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('201'), 'com a da tela no ar, uma mais nova não entra: ' || pg_temp.tela());
  delete from banco_central.sinal_evidencias where url = pg_temp.link('303');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "301"}', 3), pg_temp.vaga('{"numero": "302"}', 2), pg_temp.vaga('{"numero": "303"}', 0)));
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('302'), 'a mais nova: ' || pg_temp.tela());
  select id into i from banco_central.s16_ligacoes where empresa_id = pg_temp.emp('Aurora Inventada');
  perform banco_central.s16_decide_ligacao(i, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 0, 'recusar a ligação não tirou o sinal republicado');
end $$;
create function pg_temp.caso_v2() returns void language plpgsql as $$
declare r jsonb; i bigint; o bigint := pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-certa', 'a_confirmar'); certa jsonb := pg_temp.vaga('{"identificador": "aurora-certa", "numero": "900"}', 3);
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), certa), 3);
  select id into i from banco_central.s16_ligacoes where identificador = 'aurora-inventada';
  perform banco_central.s16_decide_ligacao(i, 'recusada', 'Pessoa Inventada', 'é a homônima');
  perform banco_central.s16_decide_ligacao(o, 'confirmada', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), certa));
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.tela() = pg_temp.link('900', 'aurora-certa'), 'a tela mostra a homônima: ' || pg_temp.tela() || r::text);
  perform pg_temp.quer((pg_temp.sinal()).detalhes ->> 'identificador' = 'aurora-certa', 'o endereço do sinal');
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 0, 'recusar o endereço novo não tirou o sinal');
end $$;
create function pg_temp.caso_v3() returns void language plpgsql as $$
declare s banco_central.sinais; duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')); i bigint;
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 2, duas);
  perform pg_temp.carga(pg_temp.lista(pg_temp.site()), 0, duas);
  s := pg_temp.sinal();
  perform pg_temp.quer(pg_temp.tela() = 'https://www.aurorainventada.com.br/vagas/analista-de-marketing' and s.fonte = 'portal_site_empresa' and s.fontes_extra = '{portal_solides}'
    and s.detalhes ->> 'identificador' = 'aurorainventada.com.br' and not s.detalhes ? 'numero', to_jsonb(s)::text);
  select id into i from banco_central.s16_ligacoes where identificador = 'aurora-inventada';
  perform banco_central.s16_decide_ligacao(i, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 1, 'a vaga do site não sai com a recusa do endereço na Sólides');
end $$;
create function pg_temp.caso_d4() returns void language plpgsql as $$
declare r jsonb := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"publicada_em": "2026-02-30"}'), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'))); e text;
begin
  perform pg_temp.quer(r ->> 'invalida' = '1' and r ->> 'nova' = '1', r::text);
  e := pg_temp.erro_do_lote(pg_temp.lote('[]') || '{"lido_em": "2026-02-30"}');
  perform pg_temp.quer(e = 's16_carga: falta o dia da leitura', e);
end $$;
create function pg_temp.caso_u1() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "aurora-filial", "titulo": "Redator"}')));
  perform pg_temp.quer(r ->> 'nova' = '2' and pg_temp.todos() = 2, 'o mesmo número em dois endereços: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "aurora-filial", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "102", "uf": "SC"}'), pg_temp.vaga('{"numero": "103", "uf": null}')));
  perform pg_temp.quer(r ->> 'nova' = '1' and r ->> 'conhecida' = '3' and pg_temp.todos() = 3, 'a mesma cidade em outra UF: ' || r::text);
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where identificador = 'aurora-filial'), 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer((select string_agg(situacao, ',' order by detalhes ->> 'identificador', id) from banco_central.sinais where codigo_sinal = 'S16') = 'expirado,novo,novo', 'a recusa de um endereço mexeu no outro');
end $$;
create function pg_temp.caso_e6() returns void language plpgsql as $$
declare r jsonb; duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa'));
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 2, duas);
  delete from banco_central.sinal_evidencias where fonte = 'portal_site_empresa';
  perform pg_temp.quer((select excluido_em is not null from banco_central.sinal_evidencias where fonte = 'portal_site_empresa'), 'preparo');
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa', 'falhou')));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 1, 'a fonte da prova excluída não foi lida: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.site('{"titulo": "Redator", "link": "https://www.aurorainventada.com.br/vagas/redator"}')), 0, duas);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1', 'as duas lidas: ' || r::text);
end $$;
create function pg_temp.caso_e7() returns void language plpgsql as $$
declare r jsonb; b jsonb := pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'); c jsonb := pg_temp.vaga('{"numero": "103", "titulo": "Jornalista"}'); q text := $q$select string_agg(situacao, ',' order by id) from banco_central.sinais where codigo_sinal = 'S16'$q$; p text;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), b, c), 4);
  -- a aprovação de verdade entra pelas funções do motor (é do S01): aqui basta o rascunho aprovado, com os gatilhos parados
  set local session_replication_role = replica;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto, status, revisado_por, revisado_em, conferido_por, conferido_em)
  select id, 'email', 'Teste', 'Texto inventado para o ensaio.', 'aprovado', 'Pessoa Inventada', now(), 'Outra Inventada', now() from banco_central.sinais where detalhes ->> 'numero' = '101';
  update banco_central.sinais set situacao = case detalhes ->> 'numero' when '101' then 'aprovado' else 'acompanhar' end where detalhes ->> 'numero' in ('101', '102');
  set local session_replication_role = origin;
  execute q into p; perform pg_temp.quer(p = 'aprovado,acompanhar,novo', 'preparo: ' || p);
  perform pg_temp.carga('[]', 2);
  execute q into p; perform pg_temp.quer(p = 'expirado,expirado,expirado' and pg_temp.vivos() = 0, 'encerrados: ' || p);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), b, c));
  execute q into p; perform pg_temp.quer(p = 'aprovado,acompanhar,novo' and pg_temp.vivos() = 3 and pg_temp.foto() not like '%acompanhava%', 'reabertos: ' || p || r::text);
end $$;
create function pg_temp.caso_j2() returns void language plpgsql as $$
declare r jsonb;
begin
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  -- como fica se alguém desfaz uma junção e deixa o sinal na outra conta
  update banco_central.sinais set empresa_id = pg_temp.emp('Cintilante') where codigo_sinal = 'S16';
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}')));
  perform pg_temp.quer(r ->> 'chave_de_outra_conta' = '1' and r ->> 'nova' = '1' and pg_temp.todos() = 2, r::text);
end $$;

create function pg_temp.caso_v4() returns void language plpgsql as $$
declare certa jsonb := pg_temp.vaga('{"identificador": "aurora-certa", "numero": "900"}', 3); o bigint;
begin  -- a homônima não ficou sem dona: a ligação dela foi confirmada em outra conta
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), certa), 3);
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where identificador = 'aurora-inventada'), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  o := pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-certa');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), certa));
  perform pg_temp.quer((pg_temp.sinal()).evidencia_url = pg_temp.link('900', 'aurora-certa'), 'a conta mostra a vaga da outra: ' || (pg_temp.sinal()).evidencia_url);
  perform pg_temp.quer((pg_temp.sinal('Cintilante')).evidencia_url = pg_temp.link('101'), 'a outra conta');
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 0, 'sem ligação confirmada, o sinal segue vivo');
end $$;
create function pg_temp.caso_v5() returns void language plpgsql as $$
declare a jsonb := pg_temp.vaga('{"identificador": "aurora-certa", "numero": "900"}', 30); b jsonb := pg_temp.vaga('{"identificador": "aurora-certa", "numero": "901"}', 15); x jsonb := pg_temp.vaga('{}', 12);
begin  -- a do sinal sai, e entre as provas há uma mais nova, que hoje é de outra conta
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-certa');
  perform pg_temp.carga(pg_temp.lista(a, x), 8);
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where identificador = 'aurora-inventada'), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(pg_temp.lista(a, x), 7);
  perform pg_temp.quer((pg_temp.sinal()).evidencia_url = pg_temp.link('900', 'aurora-certa'), 'preparo: ' || (pg_temp.sinal()).evidencia_url);
  perform pg_temp.carga(pg_temp.lista(b, x), 1);
  perform pg_temp.quer((pg_temp.sinal()).evidencia_url = pg_temp.link('901', 'aurora-certa'), 'a troca pôs a vaga da outra conta: ' || (pg_temp.sinal()).evidencia_url);
  -- o endereço que hoje é da outra conta não foi lido: segura o sinal dela, não o desta
  perform pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'lida', 'aurora-certa'), pg_temp.lida('portal_solides', 'falhou', 'aurora-inventada')));
  perform pg_temp.quer(pg_temp.vivos() = 0 and pg_temp.vivos('Cintilante') = 1, 'o endereço da outra conta segurou o sinal');
end $$;
create function pg_temp.caso_v6() returns void language plpgsql as $$
declare duas jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 1));
begin  -- a pessoa excluiu a prova que a tela mostra, e há outra no ar
  perform pg_temp.carga(duas, 1);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  perform pg_temp.carga(duas);
  perform pg_temp.quer(pg_temp.tela() = pg_temp.link('201'), 'a prova excluída segue na tela: ' || pg_temp.tela());
end $$;
create function pg_temp.caso_t2() returns void language plpgsql as $$
declare q text := $q$select situacao || '/' || resultado || '/' || coalesce(vagas::text, '-') || '/' || coalesce((pg_temp.hoje() - ultima_lista_em)::text, '-')
    from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada') and fonte = 'portal_solides' and excluido_em is null$q$; p text;
begin  -- uma vaga boa e outra ilegível: a captura manda o endereço como falhou, e a conta tem vaga
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}')), 3);
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_solides', 'falhou', 'aurora-inventada')));
  execute q into p;
  perform pg_temp.quer(p = 'lista_com_vagas/tem_vaga/1/2', 'a boa e a ilegível: ' || p);
  perform pg_temp.quer(pg_temp.vivos() = 2, 'a leitura parcial encerrou o que não veio');
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 1, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_solides', 'recusou', 'aurora-filial')));
  execute q into p;
  perform pg_temp.quer(p = 'lista_com_vagas/tem_vaga/1/1', 'um endereço com vaga e outro que recusou: ' || p);
end $$;
create function pg_temp.caso_v7() returns void language plpgsql as $$
declare b jsonb := pg_temp.vaga('{"numero": "201"}', 1); c jsonb := pg_temp.vaga('{"numero": "202", "titulo": "Redator"}', 1); d jsonb := pg_temp.vaga('{"numero": "203", "titulo": "Jornalista"}', 1); p text;
begin  -- a troca de link acompanha o enviado e o aprovado, e não mexe no descartado
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Jornalista"}'), b, c, d));
  perform banco_central.sinal_descarta((select id from banco_central.sinais where detalhes ->> 'numero' = '101'), 'não serve', 'Pessoa Inventada');
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = case detalhes ->> 'numero' when '102' then 'enviado' else 'aprovado' end where detalhes ->> 'numero' in ('102', '103');
  set local session_replication_role = origin;
  perform pg_temp.carga(pg_temp.lista(b, c, d));
  select string_agg(situacao || ' ' || right(evidencia_url, 3) || ' ' || (detalhes ->> 'numero'), ',' order by id) into p from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(p = 'descartado 101 101,enviado 202 202,aprovado 203 203', p);
end $$;
create function pg_temp.caso_v8() returns void language plpgsql as $$
declare r jsonb; f text;
begin  -- a pessoa excluiu a única prova: a vaga dela, mesmo no ar, não segura o sinal nem o reabre
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(r ->> 'prova_excluida' = '1' and r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'segue vivo: ' || r::text);
  perform pg_temp.quer((select resultado = 'tem_vaga' from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada')), 'a leitura');
  f := pg_temp.foto();
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(f = pg_temp.foto(), 'a repetição do lote mudou algo');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 1);
  perform pg_temp.quer(pg_temp.vivos() = 0 and pg_temp.todos() = 1, 'reabriu com a prova excluída');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 1)));
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.todos() = 1 and pg_temp.tela() = pg_temp.link('201'), 'a republicada reabre, com o link dela: ' || coalesce(pg_temp.tela(), 'nada'));
end $$;
create function pg_temp.caso_e8() returns void language plpgsql as $$
declare r jsonb; o bigint := pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br'); duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa'));
begin
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial');
  -- a recusada de um endereço não segura a do outro
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "aurora-filial", "numero": "7", "titulo": "Redator"}')), 3);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"titulo": "Analista rh@exemplo.test"}')), 2);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and (pg_temp.sinal()).situacao = 'novo', 'dois endereços: ' || r::text);
  perform pg_temp.quer((select resultado = 'nao_consegui_ler' from banco_central.s16_leituras where empresa_id = pg_temp.emp('Aurora Inventada') and fonte = 'portal_solides'), 'uma recusada entre dois endereços lidos: a leitura');
  -- a prova de uma fonte sem ligação confirmada não segura
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 1, duas);
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.site('{"identificador": "zinco-inventado.com.br", "link": "https://zinco-inventado.com.br/vagas/1"}')), 0, duas);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'ligação recusada na outra fonte: ' || r::text);
end $$;
create function pg_temp.caso_e9() returns void language plpgsql as $$
declare i bigint; f text;
begin  -- a vaga volta num lote já vencido, e só depois republicada
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 88)), 4);
  i := (pg_temp.sinal()).id;
  update banco_central.sinais set situacao = 'acompanhar' where id = i;
  perform pg_temp.carga('[]', 3);
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 92)), 3);
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'expirado' and pg_temp.vivos() = 0, 'o lote vencido reabriu: ' || (pg_temp.sinal()).situacao);
  f := pg_temp.foto();
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 92)), 3);
  perform pg_temp.quer(f = pg_temp.foto(), 'a repetição do lote vencido mudou algo');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "201"}', 1)));
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'acompanhar', 'perdeu o acompanhar: ' || (pg_temp.sinal()).situacao);
end $$;

create function pg_temp.roda(k text) returns void language plpgsql as $$
declare r text := 'ok';
begin
  begin
    execute format('select pg_temp.caso_%s()', k);
    raise exception 'desfaz o caso';
  exception when others then
    if sqlerrm <> 'desfaz o caso' then r := 'FALHOU: ' || left(sqlerrm, 700); end if;
  end;
  insert into res values (k, r);
end $$;
select pg_temp.roda(replace(p.proname, 'caso_', '')) from pg_proc p where p.pronamespace = pg_my_temp_schema() and p.proname like 'caso\_%' order by p.proname \g /dev/null
select 'ENSAIO s16_1: ' || jsonb_object_agg(k, v)::text from res;
rollback;
