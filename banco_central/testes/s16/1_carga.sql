-- Ensaio das migrações s16_1 (MOT-575) e s16_2 (MOT-581) sobre a cadeia de migrações do banco central. Só dados INVENTADOS. Quem chama é o
-- ensaio.py. Tudo numa transação que é desfeita no fim, e cada caso é desfeito antes do seguinte. A última linha devolve o
-- resultado de cada caso.
--
--   g1  tabelas com RLS forçada e sem grant; nenhuma função do S16 executável por public, anon, authenticated ou service_role
--   g2  o papel s16_captura não faz login e só alcança a porta do coletor: nem lê tabela, nem compara, nem confirma ligação.
--       A porta recusa esta sessão, que não é nova, e nada é gravado (a carga pela porta, em sessão nova, é o s4 do
--       ensaio.py)
--   g3  toda função do S16 tem a configuração igual à das funções mais novas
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
--   e5  enviado mantém a situação; descartado e excluído não voltam, nem republicados; prova excluída também não, e o
--       enviado que fica sem prova sai de vigor na mesma carga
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
--   Da terceira volta da revisão (s16_2, MOT-581):
--   q1  a única prova foi excluída e outra vaga do endereço vem ilegível: o sinal encerra, e a tela não mostra o link
--   q2  a prova da tela foi excluída e a lista não foi lida por inteiro: a tela passa para a mais nova das outras provas
--   q3  o endereço passou de uma conta para a outra e as duas foram juntadas: a vaga é do sinal bom, não do que tem a
--       prova excluída
--   q4  duas cargas no mesmo dia, com a prova excluída entre elas: o sinal encerra na segunda
--   q5  a única prova foi excluída e a fonte falhou: encerra do mesmo jeito
--   q6  a vaga da prova excluída segue na lista, ao lado de uma ilegível: ela não segura o sinal, que tem outra prova
--   q7  a prova da tela foi excluída e, no mesmo dia, a lista vem inteira sem a vaga da outra prova: encerra
--   q8  a prova de um endereço recusado, ou de uma ligação excluída, não vai para a tela
--   q9  a troca da prova excluída não mexe no descartado nem no que já saiu de vigor
--   qa  a prova excluída não segura o acompanhar nem o enviado, e o primeiro guarda a marca
--   w1  a prova excluída e posta de volta vale
--   j3  como o q3, com o sinal mais antigo descartado por uma pessoa
--   j4  depois da junção, entre dois sinais da mesma vaga, ela é do que está em vigor
--   j6  como o q3, com o sinal da prova excluída ainda em vigor por outra vaga: a vaga é do sinal bom
--   j5  a vaga do sinal descartado não vira prova do outro sinal da conta com o mesmo título
--   j7  depois da junção, a vaga é do sinal que guarda a decisão de uma pessoa, mesmo fora de vigor, e não do novo
--   ef  o sinal que saiu de vigor só pela validade guarda o dia da leitura completa que não o viu
--   j8  depois da junção, a vaga é do sinal com rascunho, de qualquer situação, e não do novo em vigor; o rascunho excluído
--       não conta, o enviado vem antes do rascunho do outro sinal, e o sinal excluído não fica com a vaga
--   j9  como o j8, com os dois em vigor: a vaga é do que tem o rascunho aprovado, ou do enviado, mesmo sendo o mais novo
--   jb  como o j8, com rascunho ou acompanhar também no sinal em vigor: o aprovado e conferido vem antes do aprovado sem
--       conferência, e este antes do pendente e do acompanhar; vale a última versão de cada canal
--   ja  depois da junção, o lote de ontem não escolhe o sinal que encerrou hoje, e o que está em vigor segue na tela
--   eg  a vaga do sinal que uma pessoa excluiu muda de título e não vira prova do outro sinal da conta
--   eh  como o ef, com o sinal que a rotina já deixou expirado
--   qb  a troca da prova da tela não mexe no sinal que uma pessoa excluiu
--   v9  o mesmo link passa a vir de outro endereço confirmado da conta: o sinal guarda esse, e a recusa dele o tira
--   va  a prova que entra na tela traz a fonte, o trecho e o endereço dela; entre dois endereços, o mais específico
--   vb  a prova da tela foi excluída e o lote traz outra: entra a que veio no lote, não a mais nova das guardadas
--   ea  o lote já vencido não apaga o dia em que o sinal encerrou: um lote antigo, depois, não o reabre
--   eb  link de site que termina em .html ou em barra segura o sinal quando o site não foi lido
--   ec  a ligação excluída, sem recusa, não segura o sinal
--   ed  o enviado que já encerrou não encerra de novo num lote antigo, nem é reaberto pela repetição dele
--   ee  lote mais antigo que a última vez em que o sinal foi visto troca a prova da tela, e não o encerra
--   t3  a conta com dois endereços: um recusou e o outro foi lido; só um deles no lote; a conta fora do lote não muda
--   x3  a rotina só escreve a marca: o resto do detalhes fica como era, e o que não é objeto não é tocado
--   x2  a sinais_expira() segue fechada, guarda o acompanhar de quem vence, e a vaga que volta o devolve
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
declare l jsonb := pg_temp.lote(pg_temp.lista(pg_temp.vaga())); r text; q text; e text[] := '{}'; f text := pg_temp.foto();
  n bigint := (select count(*) from banco_central.cargas);
begin
  perform pg_temp.quer((select not rolcanlogin and not rolsuper and not rolbypassrls from pg_roles where rolname = 's16_captura'), 'atributos do papel');
  perform pg_temp.quer(not has_schema_privilege('s16_captura', 'banco_central', 'usage'), 'usa o banco_central');
  set local role s16_captura;
  r := coalesce(pg_temp.erro(format('select s16_coletor.carga(%L::jsonb)', l)), 'aceitou');
  foreach q in array array['select * from banco_central.sinais', 'select * from banco_central.s16_ligacoes', 'select banco_central.s16_carga(''{}'')',
      'select banco_central.s16_compara(''[]'')', 'select banco_central.s16_decide_ligacao(1, ''confirmada'', ''x'')'] loop
    e := e || left(coalesce(pg_temp.erro(q), 'passou'), 5);
  end loop;
  reset role;
  perform pg_temp.quer(r = '42501 s16_coletor: a sessão do coletor precisa ser nova', 'a porta, numa sessão que não é nova: ' || r);
  perform pg_temp.quer(pg_temp.foto() = f and (select count(*) from banco_central.cargas) = n, 'a carga recusada gravou');
  perform pg_temp.quer(e = array_fill('42501'::text, array[5]), e::text);
end $$;
create function pg_temp.caso_g3() returns void language plpgsql as $$
declare n int; v text;
begin  -- as do esquema s16_coletor, as banco_central.s16_* e a rotina que vence os sinais: função nova do S16 entra sozinha
  select count(*), string_agg(p.oid::regprocedure || ' [' || coalesce(array_to_string(p.proconfig, ';'), 'sem opções') || ']', ', ' order by p.oid::regprocedure::text)
           filter (where not exists (select 1 from unnest(p.proconfig) c cross join lateral string_to_array(substr(c, 13), ', ') a
                                      where c like 'search\_path=%' and array_position(a, 'pg_temp') = cardinality(a)))
    into n, v
    from pg_proc p
   where p.pronamespace = 's16_coletor'::regnamespace
      or (p.pronamespace = 'banco_central'::regnamespace and (p.proname like 's16\_%' or p.proname = 'sinais_expira'));
  perform pg_temp.quer(v is null, 'configuração diferente da das funções mais novas: ' || v);
  perform pg_temp.quer(n = 10, 'funções do S16 conferidas: ' || n);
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
  -- era a única prova do enviado: ele sai de vigor nesta carga, e mantém a situação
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
-- Da terceira volta da revisão (s16_2, MOT-581)
create function pg_temp.caso_q1() returns void language plpgsql as $$
declare r jsonb;
begin  -- a pessoa excluiu a única prova, e outra vaga do mesmo endereço vem ilegível: a lista não foi lida por inteiro
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator rh@exemplo.test"}')));
  perform pg_temp.quer(r ->> 'prova_excluida' = '1' and r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0 and pg_temp.tela() is null,
    'o link excluído segue na tela: ' || coalesce(pg_temp.tela(), 'nada') || r::text);
end $$;
create function pg_temp.caso_q2() returns void language plpgsql as $$
declare r jsonb; s banco_central.sinais; f text; ilegivel jsonb := pg_temp.lista(pg_temp.vaga('{"numero": "102", "titulo": "Redator rh@exemplo.test"}'));
begin  -- a prova da tela foi excluída, há outras guardadas e o endereço não foi lido por inteiro: o sinal segue, com a mais nova delas
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4), pg_temp.vaga('{"numero": "301", "titulo": "ANALISTA DE MARKETING"}', 3)), 3);
  perform pg_temp.quer(pg_temp.todos() = 1 and pg_temp.provas() = 3 and pg_temp.tela() = pg_temp.link('101'), 'preparo');
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga(ilegivel);
  s := pg_temp.sinal();
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 1 and pg_temp.tela() = pg_temp.link('301') and s.detalhes ->> 'numero' = '301'
    and s.detalhes ->> 'identificador' = 'aurora-inventada' and s.evidencia_trecho = 'ANALISTA DE MARKETING (Curitiba/PR)' and s.fonte = 'portal_solides'
    and s.fontes_extra = '{}', 'a tela: ' || coalesce(pg_temp.tela(), 'nada') || to_jsonb(s)::text || r::text);
  f := pg_temp.foto();
  perform pg_temp.carga(ilegivel);
  perform pg_temp.quer(f = pg_temp.foto(), 'a repetição do lote mudou algo');
end $$;
create function pg_temp.caso_q3() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
begin  -- o endereço foi de uma conta e depois da outra, e as duas foram juntadas: a vaga é do sinal bom, não do que tem a prova excluída
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(pg_temp.vivos('Cintilante') = 1 and pg_temp.todos() = 2, 'preparo');
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and r ->> 'prova_excluida' is null and r ->> 'sinais_encerrados' = '0' and pg_temp.vivos('Cintilante') = 1, 'o sinal bom saiu: ' || r::text);
end $$;
create function pg_temp.caso_q4() returns void language plpgsql as $$
declare r jsonb;
begin  -- duas cargas no mesmo dia, e a prova excluída entre elas
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'a exclusão não teve efeito no mesmo dia: ' || r::text);
end $$;
create function pg_temp.caso_q5() returns void language plpgsql as $$
declare r jsonb;
begin  -- a única prova foi excluída e a fonte falhou: a tela não espera a fonte voltar
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou')));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0 and pg_temp.tela() is null, 'o link excluído segue na tela: ' || coalesce(pg_temp.tela(), 'nada') || r::text);
end $$;
create function pg_temp.caso_q6() returns void language plpgsql as $$
declare r jsonb; duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa'));
  outra jsonb := pg_temp.site('{"identificador": "zinco-inventado.com.br", "empresa": "Zinco Qualquer", "link": "https://zinco-inventado.com.br/vagas/1"}');
begin  -- a prova excluída é de uma vaga que segue na lista, ao lado de uma ilegível; a outra prova é de um site lido por inteiro, de onde a vaga saiu
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 2, duas);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site()), 1, duas);
  perform pg_temp.quer(pg_temp.todos() = 1 and pg_temp.vivos() = 1 and pg_temp.tela() = 'https://www.aurorainventada.com.br/vagas/analista-de-marketing', 'preparo: ' || coalesce(pg_temp.tela(), 'nada'));
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator rh@exemplo.test"}'), outra), 0, duas);
  perform pg_temp.quer(r ->> 'prova_excluida' = '1' and r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'a vaga da prova excluída segurou o sinal: ' || r::text);
end $$;
create function pg_temp.caso_q7() returns void language plpgsql as $$
declare r jsonb;
begin  -- a prova da tela foi excluída, e a carga seguinte, do mesmo dia, lê a lista inteira sem a vaga da outra prova
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4)));
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'prova_excluida' = '1' and r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'a exclusão não teve efeito no mesmo dia: ' || r::text);
end $$;
create function pg_temp.caso_q8() returns void language plpgsql as $$
declare r jsonb; o bigint := pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial'); u bigint := pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-sul');
begin  -- duas vagas, cada uma republicada em outro endereço da conta; depois um é recusado e a ligação do outro é excluída
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"identificador": "aurora-filial", "numero": "900"}', 3),
    pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"identificador": "aurora-sul", "numero": "901", "titulo": "Redator"}', 3)), 2);
  perform pg_temp.quer(pg_temp.todos() = 2 and pg_temp.provas() = 4, 'preparo');
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  delete from banco_central.s16_ligacoes where id = u;
  perform pg_temp.quer(pg_temp.vivos() = 2 and (select excluido_em is not null and situacao = 'confirmada' from banco_central.s16_ligacoes where id = u), 'preparo: os sinais são do primeiro endereço');
  delete from banco_central.sinal_evidencias where url in (pg_temp.link('101'), pg_temp.link('102'));
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou')));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '2' and pg_temp.vivos() = 0 and pg_temp.tela() is null, 'a prova de um endereço que não é mais da conta foi para a tela: ' || coalesce(pg_temp.tela(), 'nada') || r::text);
end $$;
create function pg_temp.caso_q9() returns void language plpgsql as $$
declare p text;
begin  -- a troca da prova excluída não mexe no descartado nem no que já saiu de vigor, também num lote de dias atrás
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "202", "titulo": "Redator"}', 4),
    pg_temp.vaga('{"numero": "103", "titulo": "Jornalista"}'), pg_temp.vaga('{"numero": "203", "titulo": "Jornalista"}', 4)), 2);
  perform banco_central.sinal_descarta((select id from banco_central.sinais where detalhes ->> 'numero' = '101'), 'não serve', 'Pessoa Inventada');
  -- o enviado que passou da validade, e o que a rotina venceu no relógio UTC, com a validade ainda no dia
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'enviado', valido_ate = pg_temp.hoje() - 1 where detalhes ->> 'numero' = '102';
  update banco_central.sinais set situacao = 'expirado', valido_ate = pg_temp.hoje() where detalhes ->> 'numero' = '103';
  set local session_replication_role = origin;
  delete from banco_central.sinal_evidencias where url in (pg_temp.link('101'), pg_temp.link('102'), pg_temp.link('103'));
  perform pg_temp.carga('[]', 2, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou')));
  select string_agg(situacao || ' ' || right(evidencia_url, 3) || ' ' || (detalhes ->> 'numero'), ',' order by id) into p from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(p = 'descartado 101 101,enviado 102 102,expirado 103 103', p);
end $$;
create function pg_temp.caso_qa() returns void language plpgsql as $$
declare r jsonb; p text; duas jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'));
begin  -- a prova excluída não segura nem o acompanhar, nem o enviado
  perform pg_temp.carga(duas, 2);
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = case detalhes ->> 'numero' when '101' then 'acompanhar' else 'enviado' end where codigo_sinal = 'S16';
  set local session_replication_role = origin;
  delete from banco_central.sinal_evidencias where url in (pg_temp.link('101'), pg_temp.link('102'));
  r := pg_temp.carga(duas);
  select string_agg(situacao || ' ' || (pg_temp.hoje() - (detalhes ->> 'ultima_vez_vista')::date) || ' ' || (detalhes ? 'acompanhava')::text, ',' order by id) into p
    from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(r ->> 'prova_excluida' = '2' and r ->> 'conhecida' is null and r ->> 'sinais_encerrados' = '2' and pg_temp.vivos() = 0
    and p = 'expirado 2 true,enviado 2 false', p || r::text);
end $$;
create function pg_temp.caso_w1() returns void language plpgsql as $$
declare r jsonb; i bigint;
begin  -- a pessoa excluiu a prova e depois a pôs de volta: a linha viva vale, e a excluída do mesmo link não conta
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  i := (pg_temp.sinal()).id;
  delete from banco_central.sinal_evidencias where sinal_id = i;
  insert into banco_central.sinal_evidencias (sinal_id, fonte, url, trecho, data_lida, fonte_da_data)
  select sinal_id, fonte, url, trecho, data_lida, fonte_da_data from banco_central.sinal_evidencias where sinal_id = i;
  perform pg_temp.quer(pg_temp.provas() = 2, 'preparo');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and r ->> 'prova_excluida' is null and r ->> 'sinais_encerrados' = '0' and r ->> 'evidencias_novas' = '0'
    and pg_temp.vivos() = 1 and pg_temp.tela() = pg_temp.link('101'), 'a prova posta de volta não valeu: ' || r::text);
end $$;
create function pg_temp.caso_j3() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
begin  -- como o q3, com o sinal mais antigo descartado por uma pessoa: a vaga é do sinal bom da outra conta
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  perform banco_central.sinal_descarta((pg_temp.sinal()).id, 'não serve', 'Pessoa Inventada');
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(pg_temp.vivos('Cintilante') = 1 and pg_temp.todos() = 2, 'preparo');
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(r ->> 'conhecida' = '1' and r ->> 'sinal_descartado' is null and r ->> 'sinais_encerrados' = '0' and pg_temp.vivos('Cintilante') = 1, 'o sinal bom saiu: ' || r::text);
  perform pg_temp.quer((select count(*) = 1 from banco_central.sinais where codigo_sinal = 'S16' and situacao = 'descartado'), 'o descartado mudou');
end $$;
create function pg_temp.caso_j4() returns void language plpgsql as $$
declare r jsonb; p text; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante'); duas jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'));
begin  -- nenhum dos dois sinais da vaga tem decisão de pessoa, e o mais antigo já saiu de vigor: a vaga é do que está em vigor
  perform pg_temp.carga(duas, 4);
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(duas, 2);
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  -- os dois mais antigos: um que a rotina venceu no relógio UTC, com a validade ainda no dia; o outro vencido e ainda não marcado
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = case detalhes ->> 'numero' when '101' then 'expirado' else 'novo' end, detalhes = detalhes - 'encerrada_em',
         valido_ate = case detalhes ->> 'numero' when '101' then pg_temp.hoje() else pg_temp.hoje() - 1 end
   where codigo_sinal = 'S16' and (detalhes ->> 'primeira_vez_vista')::date = pg_temp.hoje() - 4;
  set local session_replication_role = origin;
  r := pg_temp.carga(duas);
  select string_agg(situacao || ' ' || (pg_temp.hoje() - (detalhes ->> 'ultima_vez_vista')::date), ',' order by id) into p from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(r ->> 'conhecida' = '2' and r ->> 'sinais_encerrados' = '0' and p = 'expirado 4,novo 4,novo 0,novo 0', p || r::text);
end $$;
create function pg_temp.caso_v9() returns void language plpgsql as $$
declare o bigint; duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')); u text := 'https://vagas.aurorainventada.com.br/vagas/redator';
  pelo_dominio jsonb := pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', u));
  pelo_subdominio jsonb := pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', u, 'identificador', 'vagas.aurorainventada.com.br'));
begin  -- o domínio e um subdomínio dele são endereços confirmados da conta, e o mesmo link passa a vir pelo segundo
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pelo_dominio), 1, duas);
  perform pg_temp.quer((pg_temp.sinal()).detalhes ->> 'identificador' = 'aurorainventada.com.br', 'preparo');
  o := pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'vagas.aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pelo_subdominio), 0, duas);
  perform pg_temp.quer(pg_temp.todos() = 1 and (pg_temp.sinal()).detalhes ->> 'identificador' = 'vagas.aurorainventada.com.br', 'o sinal guarda o primeiro endereço: ' || ((pg_temp.sinal()).detalhes ->> 'identificador'));
  perform pg_temp.carga(pg_temp.lista(pelo_dominio, pelo_subdominio), 0, duas);
  perform pg_temp.quer((pg_temp.sinal()).detalhes ->> 'identificador' = 'vagas.aurorainventada.com.br', 'vindo pelos dois, trocou o que guardava');
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 0, 'recusar o endereço da vaga não tirou o sinal na hora');
end $$;
create function pg_temp.caso_va() returns void language plpgsql as $$
declare r jsonb; s banco_central.sinais; o bigint; u text := 'https://vagas.aurorainventada.com.br/vagas/analista.html';
begin  -- a prova da tela foi excluída e nenhuma fonte foi lida: entra a outra prova, que é de dois endereços confirmados da conta
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  o := pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'vagas.aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.site(jsonb_build_object('titulo', 'ANALISTA DE MARKETING', 'link', u))), 2, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')));
  perform pg_temp.quer(pg_temp.todos() = 1 and pg_temp.tela() = pg_temp.link('101'), 'preparo');
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou'), pg_temp.lida('portal_site_empresa', 'falhou')));
  s := pg_temp.sinal();
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 1 and pg_temp.tela() = u and s.fonte = 'portal_site_empresa' and s.fontes_extra = '{portal_solides}'
    and s.evidencia_trecho = 'ANALISTA DE MARKETING (Curitiba/PR)' and s.detalhes ->> 'identificador' = 'vagas.aurorainventada.com.br' and not s.detalhes ? 'numero',
    coalesce(pg_temp.tela(), 'nada') || to_jsonb(s)::text || r::text);
  perform banco_central.s16_decide_ligacao(o, 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos() = 0, 'recusar o endereço da prova que entrou não tirou o sinal');
end $$;
create function pg_temp.caso_ea() returns void language plpgsql as $$
declare f text; nova jsonb := pg_temp.lista(pg_temp.vaga('{"numero": "201"}', 5));
begin  -- o sinal encerrou; a vaga volta num lote já vencido e, depois, chega um lote mais antigo que o dia em que ele encerrou
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 86)), 4);
  perform pg_temp.carga('[]', 2);
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'expirado' and (pg_temp.sinal()).detalhes ->> 'encerrada_em' = (pg_temp.hoje() - 2)::text, 'preparo');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 92)), 2);
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'expirado' and (pg_temp.sinal()).detalhes ->> 'encerrada_em' = (pg_temp.hoje() - 2)::text, 'o lote vencido apagou o dia em que o sinal encerrou');
  perform pg_temp.carga(nova, 3);
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'expirado' and pg_temp.vivos() = 0, 'o lote antigo reabriu o sinal');
  -- a vaga que volta de verdade reabre, e o dia em que ele encerrou sai
  perform pg_temp.carga(nova);
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.todos() = 1 and not (pg_temp.sinal()).detalhes ? 'encerrada_em', 'a volta: ' || to_jsonb(pg_temp.sinal())::text);
  f := pg_temp.foto();
  perform pg_temp.carga(nova);
  perform pg_temp.quer(f = pg_temp.foto(), 'a repetição do lote mudou algo');
end $$;
create function pg_temp.caso_eb() returns void language plpgsql as $$
declare r jsonb;
begin  -- link de site que termina em .html ou em barra: a prova segura o sinal quando o site não foi lido
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pg_temp.site('{"titulo": "Redator", "link": "https://www.aurorainventada.com.br/vagas/redator.html"}'),
    pg_temp.site('{"titulo": "Jornalista", "link": "https://www.aurorainventada.com.br/vagas/jornalista/"}')), 2, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')));
  perform pg_temp.quer(pg_temp.vivos() = 2, 'preparo');
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa', 'falhou')));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 2, 'o site não foi lido e o sinal saiu: ' || r::text);
end $$;
create function pg_temp.caso_ec() returns void language plpgsql as $$
declare r jsonb;
begin  -- a ligação foi excluída por uma pessoa, sem recusa: o endereço não é mais da conta e não segura o sinal
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  delete from banco_central.s16_ligacoes where empresa_id = pg_temp.emp('Aurora Inventada');
  perform pg_temp.quer((select excluido_em is not null and situacao = 'confirmada' from banco_central.s16_ligacoes where empresa_id = pg_temp.emp('Aurora Inventada')) and pg_temp.vivos() = 1, 'preparo');
  r := pg_temp.carga('[]', 0, pg_temp.lista(pg_temp.lida('portal_solides', 'falhou')));
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0, 'a ligação excluída segurou o sinal: ' || r::text);
end $$;
create function pg_temp.caso_t3() returns void language plpgsql as $$
declare q text := $q$select string_agg(e.nome || '=' || l.situacao || '/' || coalesce(l.vagas::text, '-') || '/' || (pg_temp.hoje() - l.lida_em), ' ' order by e.nome)
    from banco_central.s16_leituras l join banco_central.empresas e on e.id = l.empresa_id where e.nome in ('Aurora Inventada', 'Cintilante') and l.fonte = 'portal_solides' and l.excluido_em is null$q$; p text;
begin  -- a conta com dois endereços, e a que ficou fora do lote
  perform pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-filial');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'cintilante');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 3);
  execute q into p;
  perform pg_temp.quer(p = 'Aurora Inventada=lista_com_vagas/1/3 Cintilante=lista_zero_vaga/0/3', 'preparo: ' || p);
  -- só um dos dois endereços da Aurora veio no lote: a conta entra na leitura; a Cintilante, que não veio, fica como estava
  perform pg_temp.carga('[]', 2, pg_temp.lista(pg_temp.lida('portal_solides', 'recusou', 'aurora-inventada')));
  execute q into p;
  perform pg_temp.quer(p = 'Aurora Inventada=site_recusou/-/2 Cintilante=lista_zero_vaga/0/3', 'um endereço no lote e o outro fora: ' || p);
  -- um endereço recusou e o outro foi lido: a conta recusou
  perform pg_temp.carga('[]', 1, pg_temp.lista(pg_temp.lida('portal_solides', 'recusou', 'aurora-inventada'), pg_temp.lida('portal_solides', 'lida', 'aurora-filial')));
  execute q into p;
  perform pg_temp.quer(p = 'Aurora Inventada=site_recusou/-/1 Cintilante=lista_zero_vaga/0/3', 'um recusou e o outro foi lido: ' || p);
  perform pg_temp.quer(pg_temp.vivos() = 1, 'a leitura parcial encerrou o sinal');
end $$;
create function pg_temp.caso_x2() returns void language plpgsql as $$
declare n int; p text; r jsonb; duas jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'));
  q text := $q$select string_agg(situacao || ' ' || (detalhes ? 'acompanhava')::text, ',' order by id) from banco_central.sinais where codigo_sinal = 'S16'$q$;
begin  -- a rotina que vence os sinais é de todo o motor: segue fechada como era, e guarda o acompanhar
  perform pg_temp.quer((select not f.prosecdef and f.proconfig = array['search_path=pg_catalog, pg_temp'] from pg_proc f where f.oid = 'banco_central.sinais_expira()'::regprocedure)
    and not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) x(papel) where has_function_privilege(x.papel, 'banco_central.sinais_expira()', 'execute')), 'a função abriu');
  perform pg_temp.carga(duas, 2);
  update banco_central.sinais set situacao = 'acompanhar' where detalhes ->> 'numero' = '101';
  -- um sinal de outro código, em acompanhar: a marca é de todo o motor, não só do S16
  set local session_replication_role = replica;
  insert into banco_central.sinais (empresa_id, tipo, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_url,
                                    evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup, carga_id)
  select empresa_id, tipo, data, fonte, 'S01', subtipo, classificacao_origem, confianca, evidencia_url, evidencia_trecho, '{"ensaio": "x2"}', pontos,
         valido_ate, 'acompanhar', 'S01|ensaio|x2', carga_id from banco_central.sinais where detalhes ->> 'numero' = '101';
  set local session_replication_role = origin;
  update banco_central.sinais set valido_ate = current_date - 1 where codigo_sinal = 'S16' or chave_dedup = 'S01|ensaio|x2';
  n := banco_central.sinais_expira();
  execute q into p;
  perform pg_temp.quer(n >= 3 and p = 'expirado true,expirado false' and pg_temp.vivos() = 0, 'a rotina: ' || n || ' ' || p);
  perform pg_temp.quer((select situacao = 'expirado' and detalhes = '{"ensaio": "x2", "acompanhava": true}' from banco_central.sinais where chave_dedup = 'S01|ensaio|x2'),
    'o sinal de outro código não guardou o acompanhar');
  r := pg_temp.carga(duas);
  execute q into p;
  perform pg_temp.quer(p = 'acompanhar false,novo false' and pg_temp.vivos() = 2, 'a vaga que volta: ' || p || r::text);
end $$;
create function pg_temp.caso_x3() returns void language plpgsql as $$
declare p text; antes jsonb;
begin  -- a rotina só escreve a marca: o resto do detalhes fica como era, e o que não é objeto não é tocado
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'),
    pg_temp.vaga('{"numero": "103", "titulo": "Revisor"}'), pg_temp.vaga('{"numero": "104", "titulo": "Editor"}')), 2);
  update banco_central.sinais set situacao = 'acompanhar' where detalhes ->> 'numero' in ('101', '103');
  select detalhes into antes from banco_central.sinais where detalhes ->> 'numero' = '101';
  update banco_central.sinais set detalhes = '["solto"]' where detalhes ->> 'numero' in ('103', '104');
  update banco_central.sinais set valido_ate = current_date - 1 where codigo_sinal = 'S16';
  perform banco_central.sinais_expira();
  select string_agg(situacao || ' ' || case when jsonb_typeof(detalhes) <> 'object' then detalhes::text when detalhes - 'acompanhava' = antes then 'igual'
           else (detalhes ? 'acompanhava')::text end, ',' order by id) into p from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(p = 'expirado igual,expirado false,expirado ["solto"],expirado ["solto"]', 'a rotina: ' || p);
  perform pg_temp.quer((select detalhes -> 'acompanhava' = 'true' from banco_central.sinais where detalhes ->> 'numero' = '101'), 'a marca');
end $$;
create function pg_temp.caso_vb() returns void language plpgsql as $$
declare s banco_central.sinais;
begin  -- a prova da tela foi excluída e o lote traz outra: entra a que veio no lote, não a mais nova das guardadas
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4), pg_temp.vaga('{"numero": "301"}', 3)), 1);
  perform pg_temp.quer(pg_temp.todos() = 1 and pg_temp.provas() = 3 and pg_temp.tela() = pg_temp.link('101'), 'preparo');
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4)));
  s := pg_temp.sinal();
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.tela() = pg_temp.link('201') and s.detalhes ->> 'numero' = '201', 'a tela: ' || coalesce(pg_temp.tela(), 'nada'));
end $$;
create function pg_temp.caso_ed() returns void language plpgsql as $$
declare r jsonb; f text;
begin  -- o enviado que já encerrou não encerra de novo num lote mais antigo: o dia do fim recuaria, e a repetição do lote o reabriria
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 4);
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'enviado' where codigo_sinal = 'S16';
  set local session_replication_role = origin;
  r := pg_temp.carga('[]', 0);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '1' and pg_temp.vivos() = 0 and (pg_temp.sinal()).situacao = 'enviado'
    and (pg_temp.sinal()).detalhes ->> 'encerrada_em' = pg_temp.hoje()::text, 'preparo: ' || r::text);
  f := pg_temp.foto();
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and f = pg_temp.foto(), 'o lote antigo mexeu no enviado que já tinha encerrado: ' || r::text);
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform pg_temp.quer(pg_temp.vivos() = 0 and f = pg_temp.foto(), 'a repetição do lote antigo reabriu o sinal');
end $$;
create function pg_temp.caso_ee() returns void language plpgsql as $$
declare r jsonb;
begin  -- a prova da tela foi excluída, e chega um lote mais antigo que a última vez em que o sinal foi visto: a tela troca, o sinal segue
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4)));
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  r := pg_temp.carga('[]', 1);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and pg_temp.vivos() = 1 and pg_temp.tela() = pg_temp.link('201'), 'o lote antigo: ' || coalesce(pg_temp.tela(), 'nada') || r::text);
end $$;
create function pg_temp.caso_j5() returns void language plpgsql as $$
declare r jsonb;
begin  -- a vaga do sinal descartado não vira prova do outro sinal da conta com o mesmo título
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 88)), 4);
  perform banco_central.sinal_descarta((pg_temp.sinal()).id, 'não serve', 'Pessoa Inventada');
  update banco_central.sinais set data = data - 3 where codigo_sinal = 'S16';  -- 91 dias antes de hoje: a próxima já é outro sinal
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "201"}', 0)));
  perform pg_temp.quer(r ->> 'nova' = '1' and pg_temp.todos() = 2, 'preparo: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 88), pg_temp.vaga('{"numero": "201"}', 0)));
  perform pg_temp.quer(r ->> 'sinal_descartado' = '1' and r ->> 'conhecida' = '1' and r ->> 'evidencias_novas' = '0' and pg_temp.provas() = 2,
    'a vaga do descartado virou prova do outro: ' || r::text);
end $$;
create function pg_temp.caso_j6() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
  duas jsonb := pg_temp.lista(pg_temp.lida(), pg_temp.lida('portal_site_empresa')); u text := 'https://vagas.aurorainventada.com.br/vagas/redator';
  pelo_dominio jsonb := pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', u));
  outra jsonb := pg_temp.site('{"titulo": "Redator", "link": "https://www.aurorainventada.com.br/vagas/redator-2"}');
  pelo_subdominio jsonb := pg_temp.site(jsonb_build_object('titulo', 'Redator', 'link', u, 'identificador', 'vagas.aurorainventada.com.br'));
begin  -- como o q3, com o sinal da prova excluída ainda em vigor por outra vaga: a vaga é do sinal bom
  perform pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br');
  perform pg_temp.liga('Cintilante', 'portal_site_empresa', 'vagas.aurorainventada.com.br');
  perform pg_temp.carga(pg_temp.lista(pelo_dominio, outra, pelo_subdominio), 2, duas);
  perform pg_temp.quer(pg_temp.vivos() = 1 and pg_temp.vivos('Cintilante') = 1 and pg_temp.provas() = 3
    and (pg_temp.sinal()).id < (pg_temp.sinal('Cintilante')).id, 'preparo: ' || pg_temp.provas());
  delete from banco_central.sinal_evidencias e using banco_central.sinais g where g.id = e.sinal_id and g.empresa_id = a and e.url = u;
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  r := pg_temp.carga(pg_temp.lista(outra, pelo_subdominio), 0, duas);
  perform pg_temp.quer(r ->> 'conhecida' = '2' and r ->> 'prova_excluida' is null and r ->> 'sinais_encerrados' = '0' and pg_temp.vivos('Cintilante') = 2,
    'o sinal bom saiu: ' || r::text);
end $$;
create function pg_temp.caso_j7() returns void language plpgsql as $$
declare r jsonb; p text; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
  quatro jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Revisor"}'),
    pg_temp.vaga('{"numero": "104", "titulo": "Editor"}'));
  q text := $q$select string_agg(situacao || ' ' || (pg_temp.hoje() - (detalhes ->> 'ultima_vez_vista')::date) || ' ' || (detalhes ? 'acompanhava')::text, ',' order by id)
              from banco_central.sinais where codigo_sinal = 'S16'$q$;
begin  -- os sinais mais antigos guardam a decisão de uma pessoa e saíram de vigor; os da outra conta são novos e estão em vigor: a vaga é do que tem a decisão
  perform pg_temp.carga(quatro, 4);
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = case detalhes ->> 'numero' when '102' then 'enviado' else 'acompanhar' end where codigo_sinal = 'S16';
  set local session_replication_role = origin;
  delete from banco_central.sinal_evidencias where url = pg_temp.link('104');  -- o quarto tem a decisão, mas a prova dele foi excluída
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  execute q into p;
  perform pg_temp.quer(p = 'expirado 4 true,enviado 4 false,expirado 4 true,expirado 4 true', 'preparo: ' || p);
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(quatro, 2);
  perform pg_temp.quer(pg_temp.vivos('Cintilante') = 4 and pg_temp.todos() = 8, 'preparo, a outra conta');
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  -- o terceiro: em acompanhar e vencido, sem a rotina ter passado (sem a marca e sem o dia do fim)
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'acompanhar', detalhes = detalhes - 'encerrada_em' - 'acompanhava'
   where codigo_sinal = 'S16' and detalhes ->> 'numero' = '103' and (detalhes ->> 'primeira_vez_vista')::date = pg_temp.hoje() - 4;
  set local session_replication_role = origin;
  r := pg_temp.carga(quatro);
  execute q into p;
  -- os três primeiros voltam com a decisão, e os novos deles saem de vigor; o quarto não pode ser atualizado, e a vaga fica com o novo
  perform pg_temp.quer(r ->> 'conhecida' = '4' and r ->> 'prova_excluida' is null and r ->> 'sinais_encerrados' = '3'
    and p = 'acompanhar 0 false,enviado 0 false,acompanhar 0 false,expirado 4 true,expirado 2 false,expirado 2 false,expirado 2 false,novo 0 false',
    'a vaga não foi para o sinal com a decisão: ' || p || r::text);
  perform pg_temp.quer((select count(*) = 4 from banco_central.sinais where codigo_sinal = 'S16' and valido_ate >= pg_temp.hoje()), 'quantos seguem valendo');
end $$;
create function pg_temp.caso_ef() returns void language plpgsql as $$
declare r jsonb; q text := $q$select string_agg(situacao || ' ' || (pg_temp.hoje() - valido_ate) || ' ' || coalesce((pg_temp.hoje() - (detalhes ->> 'encerrada_em')::date)::text, '-')
    || ' ' || (excluido_em is not null)::text, ',' order by id) from banco_central.sinais where codigo_sinal = 'S16'$q$; p text;
  tres jsonb := pg_temp.lista(pg_temp.vaga('{}', 12), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}', 12), pg_temp.vaga('{"numero": "103", "titulo": "Revisor"}', 12));
begin  -- o sinal saiu de vigor só pela validade; uma leitura completa não o vê; depois chega um lote mais antigo, com a vaga
  perform pg_temp.carga(tres, 9);
  perform banco_central.sinal_descarta((select id from banco_central.sinais where detalhes ->> 'numero' = '102'), 'não serve', 'Pessoa Inventada');
  delete from banco_central.sinais where detalhes ->> 'numero' = '103';
  set local session_replication_role = replica;  -- a validade passou há 3 dias, sem a rotina e sem encerramento
  update banco_central.sinais set valido_ate = pg_temp.hoje() - 3 where codigo_sinal = 'S16';
  set local session_replication_role = origin;
  execute q into p; perform pg_temp.quer(p = 'novo 3 - false,descartado 3 - false,novo 3 - true', 'preparo: ' || p);
  r := pg_temp.carga('[]', 1);
  execute q into p;
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and p = 'novo 3 1 false,descartado 3 - false,novo 3 - true', 'a leitura completa não guardou o dia: ' || p || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 12)), 2);
  execute q into p;
  perform pg_temp.quer(r ->> 'conhecida' = '1' and p = 'novo 3 1 false,descartado 3 - false,novo 3 - true' and pg_temp.vivos() = 0, 'o lote antigo reabriu o sinal: ' || p || r::text);
  -- a vaga que volta de verdade reabre, e o dia sai
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 12)));
  perform pg_temp.quer(pg_temp.vivos() = 1 and not (pg_temp.sinal()).detalhes ? 'encerrada_em', 'a volta: ' || to_jsonb(pg_temp.sinal())::text);
end $$;

-- os sinais, do mais antigo ao mais novo: situação, há quantos dias foi visto e "x" no excluído
create function pg_temp.estado() returns text language sql as $$
  select string_agg(situacao || ' ' || (pg_temp.hoje() - (detalhes ->> 'ultima_vez_vista')::date) || case when excluido_em is null then '' else ' x' end, ',' order by id)
    from banco_central.sinais where codigo_sinal = 'S16' $$;
-- um rascunho no sinal da vaga dita, na conta dita: aprovado (e conferido), sem conferir (aprovado), pendente ou cortar. A aprovação de verdade entra pelas funções do motor (é do S01): aqui basta a linha, com os gatilhos parados
create function pg_temp.rascunho(n text, num text, st text default 'aprovado', excluido boolean default false, c text default 'email', v int default 1) returns void language plpgsql as $$
declare i bigint;
begin
  select id into strict i from banco_central.sinais where codigo_sinal = 'S16' and empresa_id = pg_temp.emp(n) and detalhes ->> 'numero' = num;
  set local session_replication_role = replica;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, versao, assunto, texto, status, comentario_gaba, revisado_por, revisado_em, conferido_por, conferido_em, excluido_em)
  values (i, c, v, 'Teste', 'Texto inventado para o ensaio.', case st when 'sem conferir' then 'aprovado' else st end, case when st = 'cortar' then 'não serve' end,
          case when st <> 'pendente' then 'Pessoa Inventada' end, case when st <> 'pendente' then now() end,
          case when st = 'aprovado' then 'Outra Inventada' end, case when st = 'aprovado' then now() end, case when excluido then now() end);
  if not excluido then
    update banco_central.sinais set situacao = case st when 'cortar' then 'ajustar' when 'sem conferir' then 'em_revisao' when 'pendente' then 'rascunho' else st end where id = i;
  end if;
  set local session_replication_role = origin;
end $$;
create function pg_temp.caso_j8() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
  cinco jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Revisor"}'),
    pg_temp.vaga('{"numero": "104", "titulo": "Editor"}'), pg_temp.vaga('{"numero": "105", "titulo": "Jornalista"}'));
begin  -- os sinais mais antigos saíram de vigor com o endereço; os da outra conta são novos e estão em vigor; as contas são juntadas e as vagas voltam
  perform pg_temp.carga(cinco, 4);
  perform pg_temp.rascunho('Aurora Inventada', '101');
  perform pg_temp.rascunho('Aurora Inventada', '102', 'cortar');
  perform pg_temp.rascunho('Aurora Inventada', '103', 'aprovado', true);
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'enviado' where codigo_sinal = 'S16' and detalhes ->> 'numero' = '104';
  set local session_replication_role = origin;
  delete from banco_central.sinais where codigo_sinal = 'S16' and detalhes ->> 'numero' = '105';
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.estado() = 'expirado 4,expirado 4,expirado 4,enviado 4,novo 4 x', 'preparo: ' || pg_temp.estado());
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(cinco, 2);
  perform pg_temp.rascunho('Cintilante', '104');
  perform pg_temp.quer(pg_temp.vivos('Cintilante') = 5 and pg_temp.todos() = 10, 'preparo, a outra conta: ' || pg_temp.estado());
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  r := pg_temp.carga(cinco);
  -- o aprovado e o cortado voltam aonde os rascunhos estão; o rascunho excluído não conta; o enviado vem antes do rascunho do outro; e a vaga do excluído fica com o que está vivo
  perform pg_temp.quer(pg_temp.estado() = 'aprovado 0,ajustar 0,expirado 4,enviado 0,novo 4 x,expirado 2,expirado 2,novo 0,expirado 2,novo 0'
    and r ->> 'conhecida' = '5' and r ->> 'sinal_excluido' is null and r ->> 'sinais_encerrados' = '3' and pg_temp.vivos('Cintilante') = 5,
    'a vaga não foi para o sinal com o trabalho de uma pessoa: ' || pg_temp.estado() || r::text);
end $$;
create function pg_temp.caso_j9() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante'); duas jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'));
begin  -- como o j8, com os dois sinais de cada vaga em vigor, e o mais novo com o rascunho aprovado ou enviado
  perform pg_temp.carga(duas, 2);
  delete from banco_central.s16_ligacoes where empresa_id = a;  -- excluída, e não recusada: os sinais seguem em vigor
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(duas, 2);
  perform pg_temp.rascunho('Cintilante', '101');
  perform pg_temp.rascunho('Aurora Inventada', '102');
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'enviado' where codigo_sinal = 'S16' and empresa_id = b and detalhes ->> 'numero' = '102';
  set local session_replication_role = origin;
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.vivos('Cintilante') = 4 and pg_temp.estado() = 'novo 2,aprovado 2,aprovado 2,enviado 2', 'preparo: ' || pg_temp.estado());
  r := pg_temp.carga(duas);
  perform pg_temp.quer(pg_temp.estado() = 'expirado 2,expirado 2,aprovado 0,enviado 0' and r ->> 'conhecida' = '2' and r ->> 'sinais_encerrados' = '2',
    'a vaga não foi para o sinal com o trabalho de uma pessoa: ' || pg_temp.estado() || r::text);
end $$;
create function pg_temp.caso_jb() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante'); n text;
  seis jsonb := pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "103", "titulo": "Revisor"}'),
    pg_temp.vaga('{"numero": "104", "titulo": "Editor"}'), pg_temp.vaga('{"numero": "105", "titulo": "Jornalista"}'), pg_temp.vaga('{"numero": "106", "titulo": "Repórter"}'));
begin  -- os dois sinais de cada vaga têm trabalho de uma pessoa; os mais antigos saíram de vigor
  perform pg_temp.carga(seis, 4);
  foreach n in array array['101', '102', '104', '105'] loop perform pg_temp.rascunho('Aurora Inventada', n); end loop;
  perform pg_temp.rascunho('Aurora Inventada', '102', 'pendente', false, 'email', 2);  -- a versão nova espera: o aprovado antigo não vale mais
  perform pg_temp.rascunho('Aurora Inventada', '103', 'sem conferir');
  perform pg_temp.rascunho('Aurora Inventada', '106', 'pendente');
  perform pg_temp.rascunho('Aurora Inventada', '106', 'aprovado', false, 'linkedin');  -- um canal pronto e o outro à espera
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(seis, 2);
  foreach n in array array['101', '102', '103', '106'] loop perform pg_temp.rascunho('Cintilante', n, 'pendente'); end loop;
  perform pg_temp.rascunho('Cintilante', '105', 'sem conferir');
  set local session_replication_role = replica;
  update banco_central.sinais set situacao = 'acompanhar' where codigo_sinal = 'S16' and empresa_id = b and detalhes ->> 'numero' = '104';
  set local session_replication_role = origin;
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.estado() = 'expirado 4,expirado 4,expirado 4,expirado 4,expirado 4,expirado 4,rascunho 2,rascunho 2,rascunho 2,acompanhar 2,em_revisao 2,rascunho 2',
    'preparo: ' || pg_temp.estado());
  r := pg_temp.carga(seis);
  perform pg_temp.quer(pg_temp.estado() = 'aprovado 0,expirado 4,em_revisao 0,aprovado 0,aprovado 0,aprovado 0,expirado 2,rascunho 0,expirado 2,expirado 2,expirado 2,expirado 2'
    and r ->> 'conhecida' = '6' and r ->> 'sinais_encerrados' = '5', 'a vaga não foi para o sinal com mais trabalho de uma pessoa: ' || pg_temp.estado() || r::text);
end $$;
create function pg_temp.caso_ja() returns void language plpgsql as $$
declare r jsonb; a bigint := pg_temp.emp('Aurora Inventada'); b bigint := pg_temp.emp('Cintilante');
begin  -- depois da junção chega o lote de ontem: o sinal com o rascunho encerrou hoje e não pode ser atualizado por ele; o outro está em vigor e não sai
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 3);
  perform pg_temp.rascunho('Aurora Inventada', '101');
  perform banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes where empresa_id = a), 'recusada', 'Pessoa Inventada');
  perform pg_temp.liga('Cintilante', 'portal_solides', 'aurora-inventada');
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 2);
  perform banco_central.juntar_empresas(b, a, 'é a mesma', 'Pessoa Inventada');
  perform pg_temp.quer(pg_temp.estado() = 'expirado 3,novo 2', 'preparo: ' || pg_temp.estado());
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()), 1);
  perform pg_temp.quer(pg_temp.estado() = 'expirado 3,novo 1' and pg_temp.vivos('Cintilante') = 1 and r ->> 'sinais_encerrados' = '0', 'o lote de ontem tirou a vaga da tela: ' || pg_temp.estado() || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga()));
  perform pg_temp.quer(pg_temp.estado() = 'aprovado 0,expirado 1' and pg_temp.vivos('Cintilante') = 1, 'a leitura de hoje: ' || pg_temp.estado() || r::text);
end $$;
create function pg_temp.caso_eg() returns void language plpgsql as $$
declare r jsonb; b jsonb := pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'); c jsonb := pg_temp.vaga('{"titulo": "Redator"}');
begin  -- a pessoa excluiu a prova e o sinal; a vaga dele muda de título e fica igual à de outro sinal da conta: não vira prova desse, nem vai para a tela
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), b), 4);
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  delete from banco_central.sinais where codigo_sinal = 'S16' and detalhes ->> 'numero' = '101';
  r := pg_temp.carga(pg_temp.lista(c, b), 2);
  perform pg_temp.quer(r ->> 'sinal_excluido' = '1' and r ->> 'conhecida' = '1' and r ->> 'evidencias_novas' = '0' and pg_temp.provas() = 2, 'a vaga do excluído virou prova do outro: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(c));
  perform pg_temp.quer(pg_temp.estado() = 'novo 4 x,expirado 2' and pg_temp.vivos() = 0 and pg_temp.tela() is null, 'a vaga do excluído foi para a tela: ' || coalesce(pg_temp.tela(), 'nada') || r::text);
end $$;
create function pg_temp.caso_eh() returns void language plpgsql as $$
declare r jsonb;
begin  -- como o ef, com o sinal que a rotina já deixou expirado: a leitura completa que não o vê guarda o dia, e o lote antigo não o reabre
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 12)), 9);
  set local session_replication_role = replica;
  update banco_central.sinais set valido_ate = pg_temp.hoje() - 3 where codigo_sinal = 'S16';
  set local session_replication_role = origin;
  perform banco_central.sinais_expira();
  perform pg_temp.quer((pg_temp.sinal()).situacao = 'expirado' and not (pg_temp.sinal()).detalhes ? 'encerrada_em', 'preparo');
  r := pg_temp.carga('[]', 1);
  perform pg_temp.quer(r ->> 'sinais_encerrados' = '0' and (pg_temp.sinal()).detalhes ->> 'encerrada_em' = (pg_temp.hoje() - 1)::text, 'a leitura completa não guardou o dia: ' || r::text);
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{}', 12)), 2);
  perform pg_temp.quer(pg_temp.estado() = 'expirado 9' and pg_temp.vivos() = 0, 'o lote antigo reabriu o sinal: ' || pg_temp.estado() || r::text);
end $$;
create function pg_temp.caso_qb() returns void language plpgsql as $$
declare r jsonb; q text := $q$select jsonb_agg(to_jsonb(s) order by id)::text from banco_central.sinais s where codigo_sinal = 'S16'$q$; antes text; depois text;
begin  -- a troca da prova da tela não mexe no sinal que uma pessoa excluiu: nem a da prova excluída (o primeiro), nem a da vaga que saiu da lista (o segundo)
  perform pg_temp.carga(pg_temp.lista(pg_temp.vaga(), pg_temp.vaga('{"numero": "201"}', 4), pg_temp.vaga('{"numero": "102", "titulo": "Redator"}'), pg_temp.vaga('{"numero": "202", "titulo": "Redator"}', 4)));
  delete from banco_central.sinal_evidencias where url = pg_temp.link('101');
  delete from banco_central.sinais where codigo_sinal = 'S16';
  perform pg_temp.quer(pg_temp.estado() = 'novo 0 x,novo 0 x' and pg_temp.provas() = 4, 'preparo: ' || pg_temp.estado());
  execute q into antes;
  r := pg_temp.carga(pg_temp.lista(pg_temp.vaga('{"numero": "202", "titulo": "Redator"}', 4)));
  execute q into depois;
  perform pg_temp.quer(depois = antes and r ->> 'sinal_excluido' = '1', 'a carga mexeu no sinal excluído: ' || depois || r::text);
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
