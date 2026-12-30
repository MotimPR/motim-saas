-- Ensaio da migração s16_3 (MOT-581) sobre a cadeia de migrações do banco central, com a s16_1 na cadeia. Só dados
-- INVENTADOS. Quem chama é o ensaio_3.py. Tudo numa transação que é desfeita no fim, e cada caso é desfeito antes do
-- seguinte. A última linha devolve o resultado de cada caso. As corridas (x1 a x7), as travas da aplicação (t1 a t6) e o
-- dono sem superusuário (n1) ficam no ensaio_3.py, porque pedem mais de uma sessão ou outro banco. O sorteio_3.py compara
-- as mesmas funções com as regras escritas por fora do banco.
--
--   g1  cada função: quem executa, definer ou invoker, volatilidade, search_path, fuso e espera de trava; os argumentos da
--       escrita não têm a pessoa; as tabelas e a s16_decide_ligacao seguem fechadas; a lista de quem decide tem RLS ligada
--       e forçada, nenhuma política e nenhum privilégio para os papéis do app, e nasce vazia
--   g2  anon e service_role não executam nada, nem com o esquema aberto para eles; ninguém de fora executa a
--       cockpit.pode_decidir_ligacao_de_vagas()
--   g3  quem não é membro (outro domínio, sem login, login que não existe, membro desativado, conta banida), mesmo com o
--       e-mail na lista: a leitura devolve zero linhas e a escrita recusa com 42501, sem olhar valor nem ligação
--   g4  membro fora da lista (sem linha em saas.membros, ou administrador do SaaS): lê, com pode_decidir falso, e não
--       decide; quem entra na lista decide, quem sai deixa de decidir na hora e pode voltar; lista vazia, ninguém decide
--   g5  a lista: e-mail só em minúsculas e sem espaço, um vigente por pessoa, apagar vira marcação, cada entrada e saída
--       fica na auditoria com quem fez; os papéis do app não leem nem escrevem: o esquema barra, a tabela barra e, para
--       anon e authenticated, a RLS sem política barra
--   g6  toda função do S16, as três daqui e as da s16_1 e da s16_2, tem a configuração igual à das funções mais novas
--   l1  a leitura padrão: cada chave do JSON (com pode_decidir) e cada campo de uma ligação de cada fonte; situação
--       nula é a padrão
--   l2  frase-sentinela em toda outra coluna de texto: nenhuma sai, em nenhuma das três listas
--   l3  confirmada_para: só a outra ligação, confirmada e não excluída, do mesmo endereço
--   l4  as três listas, a ordem de cada uma, a observação aparada, a excluída fora da lista e da contagem; situação
--       fora da lista dá 22023 sem repetir o que foi digitado
--   l5  o teto: 200 na lista, na ordem, e a contagem com todas
--   l6  os dias são os de São Paulo, qualquer que seja o fuso da sessão
--   d1  confirmar: situação, quem (o e-mail do login, em minúsculas), quando, observação aparada, e o id de volta
--   d2  recusar; desfazer a decisão; a observação vazia apaga a anterior
--   d3  o caminho inteiro: confirmar, a carga cria o sinal, recusar tira o sinal de vigor
--   d4  a ligação mudou depois que a tela leu: PT409, e nada muda
--   d5  pedir a situação em que a ligação já está: 22023, e a observação digitada não é gravada
--   d6  endereço já confirmado em outra ligação: PT409; recusada a outra, confirma; excluída ou recusada não impede
--   d7  ligação que não existe, id nulo e ligação excluída: a mesma recusa P0002
--   d8  valores fora do aceito: 22023 antes de olhar a ligação, sem repetir o que foi digitado; 500 caracteres cabem
--   u1  a auditoria traz o e-mail de quem decidiu, de cada pessoa, e a origem; app.usuario posto por fora não vale;
--       desfazer a decisão de outra pessoa deixa os dois passos, cada um com o seu nome

begin;
create temp table res (k text primary key, v text);
create function pg_temp.quer(c boolean, d text) returns void language plpgsql as $$
begin if c is not true then raise exception '%', coalesce(d, 'nulo'); end if; end $$;
create function pg_temp.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
create function pg_temp.emp(n text) returns bigint language sql as $$ select id from banco_central.empresas where nome = n $$;

-- Roda a consulta como um papel, com o login dado, e devolve o resultado ou "SQLSTATE|mensagem|detalhe|dica"
create function pg_temp.como(p_sub text, p_sql text, p_papel text default 'authenticated') returns text
language plpgsql as $$
declare v text; m text; d text; h text;
begin
  perform set_config('request.jwt.claims', case when p_sub is null then '' else json_build_object('sub', p_sub)::text end, true);
  perform set_config('role', p_papel, true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
exception when others then
  get stacked diagnostics m = message_text, d = pg_exception_detail, h = pg_exception_hint;
  return sqlstate || '|' || m || '|' || d || '|' || h;
end $$;

-- as pessoas. Na lista de quem decide: Ada (sem linha em saas.membros) e Beto (papel membro). Fora da lista: Caio (sem
-- linha em saas.membros) e Dora (administradora do SaaS). Na lista, mas sem passar na saas.e_membro(): Enzo (membro
-- desativado), Gil (conta banida no Auth) e uma conta de outro domínio
create function pg_temp.ada() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003a1' $$;
create function pg_temp.beto() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003a2' $$;
create function pg_temp.caio() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003b1' $$;
create function pg_temp.dora() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003b2' $$;
create function pg_temp.enzo() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003c1' $$;
create function pg_temp.gil() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003c2' $$;
create function pg_temp.fora() returns text language sql as $$ select '00000000-0000-4000-8000-0000000003d1' $$;

-- a leitura como texto: o JSON, nulo com zero linhas, ou o erro
create function pg_temp.ler_txt(p_sub text, p_situacao text default 'a_confirmar') returns text language sql as $$
  select pg_temp.como(p_sub, format('select x.ligacoes::text from cockpit.ler_ligacoes_de_vagas(%L) x', p_situacao)) $$;
create function pg_temp.ler(p_situacao text default 'a_confirmar') returns jsonb language sql as $$
  select pg_temp.ler_txt(pg_temp.ada(), p_situacao)::jsonb $$;
-- o que a leitura diz a cada pessoa sobre poder decidir: true, false, ou nulo para quem não lê
create function pg_temp.pode(p_sub text) returns text language sql as $$
  select pg_temp.ler_txt(p_sub)::jsonb ->> 'pode_decidir' $$;
-- a regra chamada direto, como o dono das funções (ninguém do app a executa): o que ela diz de cada login
create function pg_temp.regra(p_sub text) returns text language plpgsql as $$
declare v boolean;
begin
  perform set_config('request.jwt.claims', case when p_sub is null then '' else json_build_object('sub', p_sub)::text end, true);
  select cockpit.pode_decidir_ligacao_de_vagas() into v;
  return coalesce(v::text, 'nulo');
end $$;
-- a lista, como quem aplica as migrações
create function pg_temp.na_lista(p_email text) returns void language sql as $$
  insert into banco_central.s16_quem_decide_ligacao (email) values (p_email) $$;
create function pg_temp.fora_da_lista(p_email text) returns void language sql as $$
  delete from banco_central.s16_quem_decide_ligacao where email = p_email $$;
create function pg_temp.linhas(p_sub text, p_arg text default '') returns text language sql as $$
  select pg_temp.como(p_sub, 'select count(*) from cockpit.ler_ligacoes_de_vagas(' || p_arg || ')') $$;
create function pg_temp.decidir(p_sub text, p_id bigint, p_decisao text, p_lida text, p_obs text default null) returns text language sql as $$
  select pg_temp.como(p_sub, format('select cockpit.decidir_ligacao_de_vagas(%L, %L, %L, %L)', p_id, p_decisao, p_lida, p_obs)) $$;
create function pg_temp.item(j jsonb, i bigint) returns jsonb language sql as $$
  select e from jsonb_array_elements(j -> 'ligacoes') e where (e ->> 'id')::bigint = i $$;
create function pg_temp.ids(j jsonb) returns text language sql as $$
  select coalesce(string_agg(e ->> 'id', ' ' order by o), '') from jsonb_array_elements(j -> 'ligacoes') with ordinality x(e, o) $$;
create function pg_temp.lig(n text, i text) returns bigint language sql as $$
  select l.id from banco_central.s16_ligacoes l where l.empresa_id = pg_temp.emp(n) and l.identificador = i $$;
create function pg_temp.linha(i bigint) returns banco_central.s16_ligacoes language sql as $$
  select l from banco_central.s16_ligacoes l where l.id = i $$;
create function pg_temp.liga(n text, f text, i text, s text default 'a_confirmar', m text default 'nome') returns bigint language sql as $$
  insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, situacao, decidida_por, decidida_em)
  values (pg_temp.emp(n), f, i, n || ' S.A.', m, s, case when s <> 'a_confirmar' then 'Pessoa Inventada' end, case when s <> 'a_confirmar' then now() end)
  returning id $$;
-- o ctid entra porque muda até na regravação igual: o atualizado_em não serve, já que tudo aqui é uma transação só
create function pg_temp.foto() returns text language sql as $$
  select md5(coalesce((select jsonb_agg(to_jsonb(l) || jsonb_build_object('ctid', l.ctid::text) order by l.id) from banco_central.s16_ligacoes l), '[]')::text
          || coalesce((select jsonb_agg(to_jsonb(s) || jsonb_build_object('ctid', s.ctid::text) order by s.id) from banco_central.sinais s where s.codigo_sinal = 'S16'), '[]')::text
          || (select count(*) from banco_central.auditoria)::text) $$;
create function pg_temp.vivos(n text) returns bigint language sql as $$
  select count(*) from banco_central.v_sinais_ativos where codigo_sinal = 'S16' and empresa_id = pg_temp.emp(n) $$;
-- um lote da captura com uma vaga da Aurora Inventada no endereço dela no Sólides
create function pg_temp.carga_de_uma() returns jsonb language sql as $$
  select banco_central.s16_carga(jsonb_build_object('formato', 's16-1', 'regra', 's16-v1', 'lido_em', pg_temp.hoje(),
    'leituras', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', 'situacao', 'lida')),
    'vagas', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', 'identificador', 'aurora-inventada',
      'empresa', 'Aurora Inventada', 'numero', '101', 'titulo', 'Analista de Marketing', 'cidade', 'Curitiba', 'uf', 'PR', 'pais', 'BR',
      'publicada_em', pg_temp.hoje() - 5, 'grupo', 'marketing', 'nivel', 4,
      'link', 'https://aurora-inventada.vagas.solides.com.br/vaga/101')))) $$;

insert into auth.users (id, email, email_confirmed_at) values
  (pg_temp.ada()::uuid, 'Ada.Inventada@motim.cc', now()), (pg_temp.beto()::uuid, 'beto.inventado@motim.cc', now()),
  (pg_temp.caio()::uuid, 'caio.inventado@motim.cc', now()), (pg_temp.dora()::uuid, 'dora.inventada@motim.cc', now()),
  (pg_temp.enzo()::uuid, 'enzo.inventado@motim.cc', now()), (pg_temp.gil()::uuid, 'gil.inventada@motim.cc', now()),
  (pg_temp.fora()::uuid, 'alguem@fora.test', now());
update auth.users set banned_until = now() + interval '1 day' where id = pg_temp.gil()::uuid;
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id::text like '00000000-0000-4000-8000-0000000003%';
insert into saas.membros (email, nome, papel, ativo) values
  ('beto.inventado@motim.cc', 'Beto Inventado', 'membro', true), ('dora.inventada@motim.cc', 'Dora Inventada', 'admin', true),
  ('enzo.inventado@motim.cc', 'Enzo Inventado', 'admin', false), ('gil.inventada@motim.cc', 'Gil Inventada', 'admin', true);
-- a lista nasce vazia (o g1 confere pelo que a migração deixou); quem a preenche é quem aplica, e aqui é o ensaio
create temp table lista_ao_nascer as select count(*) n from banco_central.s16_quem_decide_ligacao;
select set_config('app.usuario', 'quem.aplica@motim.cc', true), set_config('app.origem', 'aplicacao', true) \g /dev/null
insert into banco_central.s16_quem_decide_ligacao (email) values
  ('ada.inventada@motim.cc'), ('beto.inventado@motim.cc'), ('enzo.inventado@motim.cc'), ('gil.inventada@motim.cc'),
  ('alguem@fora.test');
select set_config('app.usuario', '', true), set_config('app.origem', '', true) \g /dev/null

insert into banco_central.empresas (chave, nome, icp, dominio)
select 'nome:S16-3 ' || n, n, 'sim', dom from (values
  ('Aurora Inventada', 'aurorainventada.com.br'), ('Aurora Inventada Sul', null), ('Boreal Inventada', 'borealinventada.com.br'),
  ('Cintilante Inventada', null)) v(n, dom);
-- a base de todo caso: três a confirmar (duas contas parecidas com o mesmo endereço), uma confirmada e uma recusada
-- (a conta que vem depois no alfabeto é criada antes: a ordem pelo nome da conta não é a do id)
select pg_temp.liga('Aurora Inventada Sul', 'portal_solides', 'aurora-inventada', 'a_confirmar', 'palavras'),
       pg_temp.liga('Aurora Inventada', 'portal_solides', 'aurora-inventada', 'a_confirmar', 'endereco'),
       pg_temp.liga('Aurora Inventada', 'portal_site_empresa', 'aurorainventada.com.br', 'a_confirmar', 'endereco'),
       pg_temp.liga('Boreal Inventada', 'portal_solides', 'boreal-inventada', 'confirmada'),
       pg_temp.liga('Cintilante Inventada', 'portal_solides', 'cintilante', 'recusada') \g /dev/null
create function pg_temp.l1() returns bigint language sql as $$ select pg_temp.lig('Aurora Inventada', 'aurora-inventada') $$;
create function pg_temp.l2() returns bigint language sql as $$ select pg_temp.lig('Aurora Inventada Sul', 'aurora-inventada') $$;
create function pg_temp.l3() returns bigint language sql as $$ select pg_temp.lig('Aurora Inventada', 'aurorainventada.com.br') $$;
create function pg_temp.l4() returns bigint language sql as $$ select pg_temp.lig('Boreal Inventada', 'boreal-inventada') $$;
create function pg_temp.l5() returns bigint language sql as $$ select pg_temp.lig('Cintilante Inventada', 'cintilante') $$;

-- g1 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_g1() returns void language plpgsql as $$
declare v text;
begin
  select string_agg(format('%s(%s) definer=%s vol=%s conf=%s exec=%s', p.proname, pg_get_function_identity_arguments(p.oid),
           p.prosecdef, p.provolatile, array_to_string(p.proconfig, ';'),
           (select string_agg(x.quem, ',' order by x.quem)
              from (select case when a.grantee = 0 then 'public' when a.grantee = p.proowner then 'dono' else a.grantee::regrole::text end quem
                      from aclexplode(p.proacl) a where a.privilege_type = 'EXECUTE') x)), E'\n' order by p.proname) into v
  from pg_proc p where p.pronamespace = 'cockpit'::regnamespace and p.proname like '%ligac%';
  perform pg_temp.quer(v = concat_ws(E'\n',
    'decidir_ligacao_de_vagas(p_id bigint, p_decisao text, p_situacao_lida text, p_observacao text) definer=t vol=v conf=search_path=pg_catalog, pg_temp;lock_timeout=3s exec=authenticated,dono',
    'ler_ligacoes_de_vagas(p_situacao text) definer=t vol=s conf=search_path=pg_catalog, pg_temp;TimeZone=America/Sao_Paulo exec=authenticated,dono',
    'pode_decidir_ligacao_de_vagas() definer=f vol=s conf=search_path=pg_catalog, pg_temp exec=dono'), 'as funções: ' || v);
  select string_agg(r || ':' || o, ' ' order by r, o) into v
  from unnest(array['anon', 'authenticated', 'service_role']) r
  cross join lateral (
    select 's16_ligacoes' o where has_table_privilege(r, 'banco_central.s16_ligacoes', 'select, insert, update, delete, truncate')
    union all select p.proname from pg_proc p where p.pronamespace = 'banco_central'::regnamespace and p.proname like 's16\_%'
                and has_function_privilege(r, p.oid, 'execute')) x;
  perform pg_temp.quer(v is null, 'abriu no banco: ' || v);
  -- a regra de quem decide vale o que vale a escrita na lista: quem grava lá escolhe quem decide
  select string_agg(r || ':' || o, ' ' order by r, o) into v
  from unnest(array['anon', 'authenticated', 'service_role']) r
  cross join lateral (
    select 'tabela' o where has_table_privilege(r, 'banco_central.s16_quem_decide_ligacao',
                                                'select, insert, update, delete, truncate, references, trigger, maintain')
    union all select 'coluna' where has_any_column_privilege(r, 'banco_central.s16_quem_decide_ligacao', 'select, insert, update, references')
    union all select 'sequência' where has_sequence_privilege(r, 'banco_central.s16_quem_decide_ligacao_id_seq', 'usage, select, update')) x;
  perform pg_temp.quer(v is null, 'abriu a lista: ' || v);
  -- e não só os três papéis do app: nenhum papel além do dono tem privilégio na lista, nas colunas ou na sequência dela
  select string_agg(x.de || ':' || x.quem || ':' || x.o_que, ' ' order by x.de, x.quem, x.o_que) into v
  from (select c.relname::text de, case when a.grantee = 0 then 'public' else pg_get_userbyid(a.grantee)::text end quem, a.privilege_type::text o_que
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid in ('banco_central.s16_quem_decide_ligacao'::regclass, 'banco_central.s16_quem_decide_ligacao_id_seq'::regclass)
           and a.grantee <> c.relowner
        union all
        select 'coluna ' || t.attname, case when a.grantee = 0 then 'public' else pg_get_userbyid(a.grantee)::text end, a.privilege_type::text
          from pg_attribute t cross join lateral aclexplode(t.attacl) a
         where t.attrelid = 'banco_central.s16_quem_decide_ligacao'::regclass) x;
  perform pg_temp.quer(v is null, 'outro papel com privilégio na lista: ' || v);
  select format('rls=%s forçada=%s políticas=%s dono=%s', c.relrowsecurity, c.relforcerowsecurity,
                (select count(*) from pg_policy p where p.polrelid = c.oid),
                pg_get_userbyid(c.relowner) = (select pg_get_userbyid(f.proowner) from pg_proc f
                                                where f.oid = 'cockpit.decidir_ligacao_de_vagas(bigint, text, text, text)'::regprocedure)) into v
  from pg_class c where c.oid = 'banco_central.s16_quem_decide_ligacao'::regclass;
  perform pg_temp.quer(v = 'rls=t forçada=t políticas=0 dono=t', 'a lista: ' || v);
  perform pg_temp.quer((select n from lista_ao_nascer) = 0, 'a lista nasceu com gente: ' || (select n from lista_ao_nascer));
end $$;

-- g2 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_g2() returns void language plpgsql as $$
declare v text; r text; porta text;
begin
  -- São duas portas: o esquema, que só o authenticated usa, e a função. Primeiro como está, e quem barra é o esquema;
  -- depois com o esquema aberto para os dois papéis, e a função tem de barrar sozinha.
  foreach porta in array array['schema cockpit', 'function '] loop
    foreach r in array array['anon', 'service_role'] loop
      v := pg_temp.como(pg_temp.ada(), format('select cockpit.decidir_ligacao_de_vagas(%s, ''confirmada'', ''a_confirmar'')', pg_temp.l1()), r);
      perform pg_temp.quer(v like '42501|permission denied for ' || porta || '%', r || ' decidiu: ' || v);
      v := pg_temp.como(pg_temp.ada(), 'select count(*) from cockpit.ler_ligacoes_de_vagas()', r);
      perform pg_temp.quer(v like '42501|permission denied for ' || porta || '%', r || ' leu: ' || v);
    end loop;
    grant usage on schema cockpit to anon, service_role;
  end loop;
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    v := pg_temp.como(pg_temp.ada(), 'select cockpit.pode_decidir_ligacao_de_vagas()', r);
    perform pg_temp.quer(v like '42501|permission denied for function %', r || ' executou a regra de quem pode: ' || v);
  end loop;
  perform pg_temp.quer((pg_temp.linha(pg_temp.l1())).situacao = 'a_confirmar', 'a ligação mudou');
end $$;

-- g3, g4 e g5 ---------------------------------------------------------------------------------------------------------
-- as quatro chamadas de escrita: certa, com tudo fora do aceito, sem nada, e para uma ligação que não existe
create function pg_temp.nao_decide(p_subs text[], p_recusa text) returns void language plpgsql as $$
declare v text; s text; c text; f text := pg_temp.foto();
begin
  foreach s in array p_subs loop
    foreach c in array array[format('%s, ''confirmada'', ''a_confirmar''', pg_temp.l1()),
                             format('%s, ''SEGREDO-DIGITADO'', ''SEGREDO-DIGITADO'', repeat(''x'', 900)', pg_temp.l1()),
                             'null, null, null', '999999999, ''recusada'', ''confirmada'''] loop
      v := pg_temp.como(s, 'select cockpit.decidir_ligacao_de_vagas(' || c || ')');
      perform pg_temp.quer(v = p_recusa, coalesce(s, 'sem login') || ' em (' || c || '): ' || v);
    end loop;
  end loop;
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
end $$;
create function pg_temp.caso_g3() returns void language plpgsql as $$
declare v text; s text; subs text[] := array[pg_temp.fora(), null, '00000000-0000-4000-8000-0000000003ff', pg_temp.enzo(), pg_temp.gil()];
begin
  -- três deles estão na lista: sem passar na saas.e_membro(), a lista não vale
  select string_agg(q.email, ' ' order by q.email) into v from banco_central.s16_quem_decide_ligacao q
   where q.email in ('alguem@fora.test', 'enzo.inventado@motim.cc', 'gil.inventada@motim.cc') and q.excluido_em is null;
  perform pg_temp.quer(v = 'alguem@fora.test enzo.inventado@motim.cc gil.inventada@motim.cc', 'a base do caso: ' || coalesce(v, 'ninguém'));
  foreach s in array subs loop
    -- a regra pede o membro por conta própria, sem depender de quem a chama conferir antes
    perform pg_temp.quer(pg_temp.regra(s) = 'false', 'a regra aceitou ' || coalesce(s, 'sem login') || ': ' || pg_temp.regra(s));
    perform pg_temp.quer(pg_temp.linhas(s) = '0', 'a leitura devolveu linha a ' || coalesce(s, 'sem login') || ': ' || pg_temp.linhas(s));
    perform pg_temp.quer(pg_temp.linhas(s, '''confirmada''') = '0', 'a leitura das confirmadas devolveu linha a ' || coalesce(s, 'sem login'));
    v := pg_temp.linhas(s, '''SEGREDO-DIGITADO''');
    perform pg_temp.quer(v = '0', 'a leitura olhou o valor antes de quem pede: ' || v);
  end loop;
  perform pg_temp.nao_decide(subs, '42501|cockpit: só para membro do SaaS||');
end $$;
create function pg_temp.caso_g4() returns void language plpgsql as $$
declare v text; s text; j jsonb;
  recusa constant text := '42501|cockpit: sem permissão para decidir ligação de vagas||';
begin
  -- quem só vê: lê o mesmo que quem decide, menos o aviso de que pode decidir
  foreach s in array array[pg_temp.caio(), pg_temp.dora()] loop
    j := pg_temp.ler_txt(s)::jsonb;
    perform pg_temp.quer(j -> 'pode_decidir' = 'false' and j - 'pode_decidir' = pg_temp.ler() - 'pode_decidir'
      and jsonb_array_length(j -> 'ligacoes') = 3, s || ' leu: ' || left(j::text, 300));
    perform pg_temp.quer(pg_temp.ler_txt(s, 'confirmada')::jsonb - 'pode_decidir' = pg_temp.ler('confirmada') - 'pode_decidir', s || ' e as confirmadas');
    v := pg_temp.ler_txt(s, 'SEGREDO-DIGITADO');
    perform pg_temp.quer(v = '22023|cockpit: situação fora da lista||', s || ' e a situação fora da lista: ' || v);
  end loop;
  perform pg_temp.quer(pg_temp.pode(pg_temp.ada()) = 'true' and pg_temp.pode(pg_temp.beto()) = 'true', 'quem está na lista não foi avisado');
  v := concat_ws(' ', pg_temp.regra(pg_temp.ada()), pg_temp.regra(pg_temp.beto()), pg_temp.regra(pg_temp.caio()), pg_temp.regra(pg_temp.dora()));
  perform pg_temp.quer(v = 'true true false false', 'a regra, de cada pessoa: ' || v);
  perform pg_temp.nao_decide(array[pg_temp.caio(), pg_temp.dora()], recusa);

  -- entra na lista: decide. Sai: deixa de decidir na hora. Volta: decide de novo. (Sair enquanto a decisão espera uma
  -- trava pede duas sessões: são as corridas x8 e x9 do ensaio_3.py)
  perform pg_temp.na_lista('caio.inventado@motim.cc');
  v := pg_temp.pode(pg_temp.caio()) || ' ' || pg_temp.decidir(pg_temp.caio(), pg_temp.l2(), 'recusada', 'a_confirmar');
  perform pg_temp.quer(v = 'true ' || pg_temp.l2() and (pg_temp.linha(pg_temp.l2())).decidida_por = 'caio.inventado@motim.cc', 'quem entrou na lista: ' || v);
  perform pg_temp.fora_da_lista('caio.inventado@motim.cc');
  v := pg_temp.pode(pg_temp.caio()) || ' ' || pg_temp.decidir(pg_temp.caio(), pg_temp.l2(), 'confirmada', 'recusada');
  -- o que a pessoa decidiu antes de sair continua valendo, com o nome dela
  perform pg_temp.quer(v = 'false ' || recusa and (pg_temp.linha(pg_temp.l2())).situacao = 'recusada'
    and (pg_temp.linha(pg_temp.l2())).decidida_por = 'caio.inventado@motim.cc', 'quem saiu da lista: ' || v
    || ' ' || (pg_temp.linha(pg_temp.l2())).decidida_por);
  perform pg_temp.na_lista('caio.inventado@motim.cc');
  v := pg_temp.pode(pg_temp.caio()) || ' ' || pg_temp.decidir(pg_temp.caio(), pg_temp.l2(), 'confirmada', 'recusada');
  perform pg_temp.quer(v = 'true ' || pg_temp.l2(), 'quem voltou para a lista: ' || v);

  -- lista vazia: ninguém decide, e todo membro segue lendo
  delete from banco_central.s16_quem_decide_ligacao;
  perform pg_temp.quer(not exists (select 1 from banco_central.s16_quem_decide_ligacao where excluido_em is null), 'a lista não esvaziou');
  perform pg_temp.quer(pg_temp.pode(pg_temp.ada()) = 'false' and pg_temp.pode(pg_temp.beto()) = 'false' and pg_temp.pode(pg_temp.caio()) = 'false',
    'lista vazia e alguém foi avisado de que pode');
  perform pg_temp.nao_decide(array[pg_temp.ada(), pg_temp.beto(), pg_temp.caio(), pg_temp.dora()], recusa);
end $$;
create function pg_temp.caso_g5() returns void language plpgsql as $$
declare v text; r text; porta text; n bigint; fis bigint; c text;
begin
  -- o que não entra: fora do formato, nulo, e uma segunda linha vigente da mesma pessoa
  foreach c in array array['''Caio.Inventado@motim.cc''', ''' caio.inventado@motim.cc''', '''caio.inventado@motim.cc ''',
                           '''caio inventado@motim.cc''', '''caio.inventado''', '''''', 'null', '''ada.inventada@motim.cc'''] loop
    begin
      execute 'insert into banco_central.s16_quem_decide_ligacao (email) values (' || c || ')';
      raise exception 'entrou na lista: %', c;
    exception when check_violation or not_null_violation or unique_violation then null;
    end;
  end loop;

  -- entrar, sair e voltar, como quem aplica: a linha antiga fica, com quem tirou, e tudo vai para a auditoria
  select max(id) into n from banco_central.auditoria;
  perform set_config('app.usuario', 'quem.aplica@motim.cc', true), set_config('app.origem', 'aplicacao', true);
  perform pg_temp.na_lista('caio.inventado@motim.cc');
  select count(*) into fis from banco_central.s16_quem_decide_ligacao;
  perform set_config('app.motivo_exclusao', 'saiu do time', true);
  perform pg_temp.fora_da_lista('caio.inventado@motim.cc');
  perform set_config('app.motivo_exclusao', '', true);
  select format('%s %s %s %s %s', count(*), count(*) filter (where q.excluido_em is null),
                max(q.excluido_por) filter (where q.email = 'caio.inventado@motim.cc'),
                max(q.motivo_exclusao) filter (where q.email = 'caio.inventado@motim.cc'),
                max(q.atualizado_por) filter (where q.email = 'caio.inventado@motim.cc')) into v
  from banco_central.s16_quem_decide_ligacao q;
  perform pg_temp.quer(v = format('%s %s quem.aplica@motim.cc saiu do time quem.aplica@motim.cc', fis, fis - 1), 'sair da lista: ' || v);
  perform pg_temp.na_lista('caio.inventado@motim.cc');
  select string_agg((q.excluido_em is null)::text, ' ' order by q.id) into v from banco_central.s16_quem_decide_ligacao q where q.email = 'caio.inventado@motim.cc';
  perform pg_temp.quer(v = 'false true', 'voltar para a lista: ' || v);
  select string_agg(a.tabela || ':' || a.operacao || ':' || a.feito_por || ':' || coalesce(a.origem, '-') || ':' || coalesce(a.depois ->> 'email', '-')
                    || ':' || ((a.depois ->> 'excluido_em') is not null), ' ' order by a.id) into v
  from banco_central.auditoria a where a.id > n;
  perform pg_temp.quer(v = 's16_quem_decide_ligacao:INSERT:quem.aplica@motim.cc:aplicacao:caio.inventado@motim.cc:false '
    's16_quem_decide_ligacao:UPDATE:quem.aplica@motim.cc:aplicacao:caio.inventado@motim.cc:true '
    's16_quem_decide_ligacao:INSERT:quem.aplica@motim.cc:aplicacao:caio.inventado@motim.cc:false', 'a auditoria da lista: ' || coalesce(v, 'sem linha'));
  perform set_config('app.usuario', '', true), set_config('app.origem', '', true);

  -- os papéis do app. São três portas: o esquema, a tabela e a RLS sem política. Cada uma tem de barrar sozinha.
  -- A service_role tem bypassrls: para ela as portas são duas, e a terceira não é ensaiada
  select count(*) into fis from banco_central.s16_quem_decide_ligacao;
  foreach porta in array array['42501|permission denied for schema banco_central%', '42501|permission denied for table s16_quem_decide_ligacao%', 'rls'] loop
    foreach r in array array['anon', 'authenticated', 'service_role'] loop
      continue when porta = 'rls' and r = 'service_role';
      v := pg_temp.como(pg_temp.ada(), 'select count(*) from banco_central.s16_quem_decide_ligacao', r);
      perform pg_temp.quer(case porta when 'rls' then v = '0' else v like porta end, r || ' leu a lista: ' || v);
      v := pg_temp.como(pg_temp.ada(), 'insert into banco_central.s16_quem_decide_ligacao (email) values (''dora.inventada@motim.cc'') returning id', r);
      perform pg_temp.quer(case porta when 'rls' then v like '42501|new row violates row-level security policy%' else v like porta end, r || ' entrou na lista: ' || v);
      v := pg_temp.como(pg_temp.ada(), 'with x as (delete from banco_central.s16_quem_decide_ligacao returning 1) select count(*) from x', r);
      perform pg_temp.quer(case porta when 'rls' then v = '0' else v like porta end, r || ' apagou da lista: ' || v);
      v := pg_temp.como(pg_temp.ada(), 'with x as (update banco_central.s16_quem_decide_ligacao set excluido_em = now() returning 1) select count(*) from x', r);
      perform pg_temp.quer(case porta when 'rls' then v = '0' else v like porta end, r || ' mexeu na lista: ' || v);
    end loop;
    if porta like '%schema%' then
      grant usage on schema banco_central to anon, authenticated, service_role;
    else
      grant select, insert, update, delete on banco_central.s16_quem_decide_ligacao to anon, authenticated, service_role;
      grant usage on sequence banco_central.s16_quem_decide_ligacao_id_seq to anon, authenticated, service_role;
    end if;
  end loop;
  select format('%s %s', count(*), count(*) filter (where q.excluido_em is null and q.email = 'dora.inventada@motim.cc')) into v
  from banco_central.s16_quem_decide_ligacao q;
  perform pg_temp.quer(v = fis || ' 0', 'a lista mudou pelo app: ' || v);
  perform pg_temp.quer(pg_temp.pode(pg_temp.dora()) = 'false' and pg_temp.pode(pg_temp.ada()) = 'true', 'a regra mudou pelo app');
end $$;

-- l1 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_g6() returns void language plpgsql as $$
declare n int; v text;
begin  -- as três do cockpit, as do esquema s16_coletor, as banco_central.s16_* e a rotina que vence os sinais
  select count(*), string_agg(p.oid::regprocedure || ' [' || coalesce(array_to_string(p.proconfig, ';'), 'sem opções') || ']', ', ' order by p.oid::regprocedure::text)
           filter (where not exists (select 1 from unnest(p.proconfig) c cross join lateral string_to_array(substr(c, 13), ', ') a
                                      where c like 'search\_path=%' and array_position(a, 'pg_temp') = cardinality(a)))
    into n, v
    from pg_proc p
   where p.pronamespace = 's16_coletor'::regnamespace
      or (p.pronamespace = 'cockpit'::regnamespace and p.proname like '%ligac%')
      or (p.pronamespace = 'banco_central'::regnamespace and (p.proname like 's16\_%' or p.proname = 'sinais_expira'));
  perform pg_temp.quer(v is null, 'configuração diferente da das funções mais novas: ' || v);
  perform pg_temp.quer(n = 13, 'funções do S16 conferidas: ' || n);
end $$;
create function pg_temp.caso_l1() returns void language plpgsql as $$
declare j jsonb := pg_temp.ler(); e jsonb; a bigint := pg_temp.l1(); b bigint := pg_temp.l2(); c bigint := pg_temp.l3();
begin
  perform pg_temp.quer(j - 'ligacoes' = jsonb_build_object('versao', 'ligacoes_de_vagas_1', 'situacao', 'a_confirmar', 'teto', 200,
    'pode_decidir', true, 'contagens', jsonb_build_object('a_confirmar', 3, 'confirmada', 1, 'recusada', 1)), 'o que vem antes da lista: ' || (j - 'ligacoes')::text);
  perform pg_temp.quer(pg_temp.ids(j) = concat_ws(' ', c, a, b), 'a ordem: ' || pg_temp.ids(j));
  e := jsonb_build_object('id', a, 'empresa', 'Aurora Inventada', 'dominio', 'aurorainventada.com.br', 'fonte', 'portal_solides',
    'endereco', 'aurora-inventada', 'pagina', 'https://aurora-inventada.vagas.solides.com.br/', 'nome_na_fonte', 'Aurora Inventada S.A.',
    'motivo', 'endereco', 'desde', pg_temp.hoje(), 'decidida_em', null, 'observacao', null, 'confirmada_para', null);
  perform pg_temp.quer(pg_temp.item(j, a) = e, 'a do Sólides: ' || pg_temp.item(j, a)::text);
  e := e || jsonb_build_object('id', c, 'fonte', 'portal_site_empresa', 'endereco', 'aurorainventada.com.br',
    'pagina', 'https://aurorainventada.com.br/');
  perform pg_temp.quer(pg_temp.item(j, c) = e, 'a do site: ' || pg_temp.item(j, c)::text);
  perform pg_temp.quer(pg_temp.item(j, b) ->> 'dominio' is null and pg_temp.item(j, b) ? 'dominio', 'conta sem domínio');
  perform pg_temp.quer(pg_temp.ler(null) = j, 'a situação nula não é a padrão');
  perform pg_temp.quer(pg_temp.como(pg_temp.ada(), 'select x.ligacoes::text from cockpit.ler_ligacoes_de_vagas() x')::jsonb = j, 'sem argumento');
  -- nome e domínio com espaço em volta saem aparados; em branco, nulos
  update banco_central.empresas set nome = '  Aurora Inventada ', dominio = '   ' where id = (select l.empresa_id from banco_central.s16_ligacoes l where l.id = a);
  update banco_central.s16_ligacoes set motivo = ' ' where id = c;
  j := pg_temp.ler();
  perform pg_temp.quer(pg_temp.item(j, a) ->> 'empresa' = 'Aurora Inventada' and pg_temp.item(j, a) ->> 'dominio' is null
    and pg_temp.item(j, c) ->> 'motivo' is null, 'não aparou: ' || pg_temp.item(j, a)::text);
  -- fonte que esta função não conhece sai sem link
  alter table banco_central.s16_ligacoes drop constraint s16_ligacoes_identificador_check;
  update banco_central.s16_ligacoes set fonte = 'portal_inventado' where id = b;
  perform pg_temp.quer(pg_temp.item(pg_temp.ler(), b) -> 'pagina' = 'null', 'link de fonte desconhecida');
end $$;

-- l2 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_l2() returns void language plpgsql as $$
declare s text; v text;
begin
  update banco_central.empresas set linkedin_url = 'SENTINELA', setor = 'SENTINELA', cidade = 'SENTINELA', pais = 'SENTINELA',
    hubspot_id = 'SENTINELA', apollo_id = 'SENTINELA', warm_leads_prioridade = 'SENTINELA', warm_leads_rotulo = 'SENTINELA',
    observacoes = 'SENTINELA' where nome like '%Inventada%';
  update banco_central.s16_ligacoes set decidida_por = 'SENTINELA' where situacao <> 'a_confirmar';
  update banco_central.s16_ligacoes set criado_por = 'SENTINELA', atualizado_por = 'SENTINELA', excluido_por = 'SENTINELA', motivo_exclusao = 'SENTINELA';
  foreach s in array array['a_confirmar', 'confirmada', 'recusada'] loop
    v := pg_temp.ler_txt(pg_temp.ada(), s);
    perform pg_temp.quer(jsonb_array_length(v::jsonb -> 'ligacoes') >= 1 and position('SENTINELA' in v) = 0, s || ': ' || v);
    perform pg_temp.quer((select string_agg(distinct k, ',' order by k) from jsonb_array_elements(v::jsonb -> 'ligacoes') e, jsonb_object_keys(e) k)
      = 'confirmada_para,decidida_em,desde,dominio,empresa,endereco,fonte,id,motivo,nome_na_fonte,observacao,pagina', s || ', as chaves');
  end loop;
end $$;

-- l3 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_l3() returns void language plpgsql as $$
declare a bigint; b bigint; j jsonb;
begin
  a := pg_temp.liga('Aurora Inventada Sul', 'portal_solides', 'boreal-inventada');
  b := pg_temp.liga('Aurora Inventada', 'portal_solides', 'cintilante');
  j := pg_temp.ler();
  perform pg_temp.quer(pg_temp.item(j, a) -> 'confirmada_para' = jsonb_build_object('id', pg_temp.l4(), 'empresa', 'Boreal Inventada'),
    'endereço já confirmado: ' || pg_temp.item(j, a)::text);
  perform pg_temp.quer(pg_temp.item(j, b) -> 'confirmada_para' = 'null', 'a recusada contou: ' || pg_temp.item(j, b)::text);
  perform pg_temp.quer(pg_temp.item(j, pg_temp.l1()) -> 'confirmada_para' = 'null', 'a outra a confirmar contou');
  perform pg_temp.quer(pg_temp.item(pg_temp.ler('confirmada'), pg_temp.l4()) -> 'confirmada_para' = 'null', 'a confirmada apontou para ela mesma');
  delete from banco_central.s16_ligacoes where id = pg_temp.l4();
  perform pg_temp.quer(pg_temp.item(pg_temp.ler(), a) -> 'confirmada_para' = 'null', 'a excluída contou');
  -- o mesmo endereço confirmado em outra fonte não conta (as duas fontes de hoje não têm endereço no mesmo formato)
  alter table banco_central.s16_ligacoes drop constraint s16_ligacoes_identificador_check;
  update banco_central.s16_ligacoes set fonte = 'portal_inventado', situacao = 'confirmada', decidida_por = 'Pessoa Inventada', decidida_em = now()
   where id = pg_temp.l2();
  perform pg_temp.quer(pg_temp.item(pg_temp.ler(), pg_temp.l1()) -> 'confirmada_para' = 'null', 'a de outra fonte contou');
end $$;

-- l4 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_l4() returns void language plpgsql as $$
declare a bigint; b bigint; j jsonb; v text;
begin
  -- "aurora-sul" vem antes de "boreal-inventada" no alfabeto e depois dela no tempo da decisão
  a := pg_temp.liga('Aurora Inventada Sul', 'portal_solides', 'aurora-sul', 'confirmada');
  update banco_central.s16_ligacoes set decidida_em = now() - interval '2 days', observacao = E'  filial do sul \n' where id = a;
  b := pg_temp.liga('Boreal Inventada', 'portal_solides', 'aaa-boreal', 'recusada');
  update banco_central.s16_ligacoes set decidida_em = now() - interval '9 days', observacao = '   ' where id = b;
  j := pg_temp.ler('confirmada');
  perform pg_temp.quer(pg_temp.ids(j) = concat_ws(' ', pg_temp.l4(), a) and j ->> 'situacao' = 'confirmada', 'as confirmadas: ' || pg_temp.ids(j));
  perform pg_temp.quer(pg_temp.item(j, a) ->> 'observacao' = 'filial do sul' and pg_temp.item(j, a) ->> 'decidida_em' = (pg_temp.hoje() - 2)::text
    and pg_temp.item(j, a) ->> 'desde' = pg_temp.hoje()::text, 'a decidida: ' || pg_temp.item(j, a)::text);
  j := pg_temp.ler('recusada');
  perform pg_temp.quer(pg_temp.ids(j) = concat_ws(' ', pg_temp.l5(), b) and pg_temp.item(j, b) -> 'observacao' = 'null', 'as recusadas: ' || j::text);
  perform pg_temp.quer(j -> 'contagens' = jsonb_build_object('a_confirmar', 3, 'confirmada', 2, 'recusada', 2), 'as contagens: ' || (j -> 'contagens')::text);
  -- a excluída sai da lista e da contagem
  delete from banco_central.s16_ligacoes where id in (pg_temp.l2(), a);
  j := pg_temp.ler();
  perform pg_temp.quer(pg_temp.ids(j) = concat_ws(' ', pg_temp.l3(), pg_temp.l1())
    and j -> 'contagens' = jsonb_build_object('a_confirmar', 2, 'confirmada', 1, 'recusada', 2), 'com excluídas: ' || j::text);
  perform pg_temp.quer(pg_temp.ids(pg_temp.ler('confirmada')) = pg_temp.l4()::text, 'a confirmada excluída ficou');
  delete from banco_central.s16_ligacoes where situacao = 'recusada';
  j := pg_temp.ler('recusada');
  perform pg_temp.quer(j -> 'ligacoes' = '[]' and j -> 'contagens' ->> 'recusada' = '0', 'a lista vazia: ' || j::text);
  foreach v in array array['SEGREDO-DIGITADO', '', 'Confirmada', 'excluida'] loop
    perform pg_temp.quer(pg_temp.ler_txt(pg_temp.ada(), v) = '22023|cockpit: situação fora da lista||', 'situação ' || v || ': ' || pg_temp.ler_txt(pg_temp.ada(), v));
  end loop;
end $$;

-- l5 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_l5() returns void language plpgsql as $$
declare j jsonb;
begin
  insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo)
  select pg_temp.emp('Cintilante Inventada'), 'portal_solides', 'lote-' || to_char(n, 'FM000'), 'Cintilante ' || n, 'palavras' from generate_series(1, 205) n;
  j := pg_temp.ler();
  perform pg_temp.quer(jsonb_array_length(j -> 'ligacoes') = 200 and j -> 'contagens' ->> 'a_confirmar' = '208' and j ->> 'teto' = '200',
    'o teto: ' || jsonb_array_length(j -> 'ligacoes') || ' de ' || (j -> 'contagens' ->> 'a_confirmar'));
  perform pg_temp.quer(j -> 'ligacoes' -> 0 ->> 'id' = pg_temp.l3()::text and j -> 'ligacoes' -> 199 ->> 'endereco' = 'lote-197',
    'quem ficou: da ' || (j -> 'ligacoes' -> 0 ->> 'endereco') || ' à ' || (j -> 'ligacoes' -> 199 ->> 'endereco'));
end $$;

-- l6 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_l6() returns void language plpgsql as $$
declare e jsonb;
begin
  -- 01h30 UTC do dia 10 são 22h30 do dia 9 em São Paulo e 10h30 do dia 10 em Tóquio
  update banco_central.s16_ligacoes set criado_em = '2026-03-10 01:30:00+00', decidida_em = '2026-03-12 02:59:00+00' where id = pg_temp.l4();
  set local timezone = 'Asia/Tokyo';
  e := pg_temp.item(pg_temp.ler('confirmada'), pg_temp.l4());
  perform pg_temp.quer(e ->> 'desde' = '2026-03-09' and e ->> 'decidida_em' = '2026-03-11', 'os dias: ' || e::text);
  perform pg_temp.quer(current_setting('timezone') = 'Asia/Tokyo', 'a leitura trocou o fuso da sessão');
end $$;

-- d1 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d1() returns void language plpgsql as $$
declare v text; l banco_central.s16_ligacoes; f text;
begin
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar', E' \t é a mesma empresa \r\n');
  perform pg_temp.quer(v = pg_temp.l1()::text, 'não devolveu o id: ' || v);
  l := pg_temp.linha(pg_temp.l1());
  perform pg_temp.quer(l.situacao = 'confirmada' and l.decidida_por = 'ada.inventada@motim.cc' and l.decidida_em = now()
    and l.observacao = 'é a mesma empresa' and l.atualizado_por = 'ada.inventada@motim.cc' and l.excluido_em is null, 'a linha: ' || to_jsonb(l)::text);
  perform pg_temp.quer((pg_temp.linha(pg_temp.l2())).situacao = 'a_confirmar' and (pg_temp.linha(pg_temp.l3())).situacao = 'a_confirmar', 'mexeu em outra ligação');
  perform pg_temp.quer(pg_temp.ids(pg_temp.ler()) = concat_ws(' ', pg_temp.l3(), pg_temp.l2())
    and pg_temp.item(pg_temp.ler(), pg_temp.l2()) -> 'confirmada_para' = jsonb_build_object('id', pg_temp.l1(), 'empresa', 'Aurora Inventada'),
    'a leitura depois: ' || pg_temp.ler()::text);
  -- o papel de quem chamou volta a valer depois da chamada: a tabela segue fechada para ele
  f := pg_temp.como(pg_temp.ada(), 'select count(*) from banco_central.s16_ligacoes');
  perform pg_temp.quer(f like '42501|permission denied for %', 'a tabela abriu: ' || f);
end $$;

-- d2 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d2() returns void language plpgsql as $$
declare v text; l banco_central.s16_ligacoes;
begin
  -- aspas, porcentagem, cifrão e comentário na observação entram como texto
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'recusada', 'a_confirmar', $o$é de outro estado; 100% 'certo' "sim" -- $x$ %s %I \ $o$);
  l := pg_temp.linha(pg_temp.l1());
  perform pg_temp.quer(v = pg_temp.l1()::text and l.situacao = 'recusada' and l.decidida_por = 'ada.inventada@motim.cc'
    and l.observacao = $o$é de outro estado; 100% 'certo' "sim" -- $x$ %s %I \$o$, 'recusar: ' || v || ' ' || to_jsonb(l)::text);
  perform pg_temp.quer(pg_temp.item(pg_temp.ler('recusada'), pg_temp.l1()) ->> 'observacao' = l.observacao, 'a observação lida de volta');
  -- outra pessoa desfaz, sem observação: a anterior sai
  v := pg_temp.decidir(pg_temp.beto(), pg_temp.l1(), 'confirmada', 'recusada', E' \n ');
  l := pg_temp.linha(pg_temp.l1());
  perform pg_temp.quer(v = pg_temp.l1()::text and l.situacao = 'confirmada' and l.decidida_por = 'beto.inventado@motim.cc' and l.observacao is null,
    'desfazer: ' || v || ' ' || to_jsonb(l)::text);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'recusada', 'confirmada');
  perform pg_temp.quer(v = pg_temp.l1()::text and (pg_temp.linha(pg_temp.l1())).situacao = 'recusada', 'recusar a confirmada: ' || v);
  -- as que já estavam decididas antes desta rota também mudam
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l5(), 'confirmada', 'recusada');
  perform pg_temp.quer(v = pg_temp.l5()::text and (pg_temp.linha(pg_temp.l5())).decidida_por = 'ada.inventada@motim.cc', 'a recusada antiga: ' || v);
end $$;

-- d3 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d3() returns void language plpgsql as $$
declare v text; n bigint;
begin
  perform pg_temp.carga_de_uma();
  perform pg_temp.quer(pg_temp.vivos('Aurora Inventada') = 0, 'a vaga virou sinal antes da confirmação');
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar');
  perform pg_temp.carga_de_uma();
  perform pg_temp.quer(pg_temp.vivos('Aurora Inventada') = 1, 'confirmada, a vaga não virou sinal: ' || v);
  select max(id) into n from banco_central.auditoria;
  v := pg_temp.decidir(pg_temp.beto(), pg_temp.l1(), 'recusada', 'confirmada', 'era engano');
  perform pg_temp.quer(v = pg_temp.l1()::text and pg_temp.vivos('Aurora Inventada') = 0, 'recusada, o sinal seguiu em vigor: ' || v);
  select string_agg(distinct tabela || ':' || feito_por || ':' || coalesce(origem, '-'), ' ' order by tabela || ':' || feito_por || ':' || coalesce(origem, '-')) into v
  from banco_central.auditoria where id > n;
  perform pg_temp.quer(v = 's16_ligacoes:beto.inventado@motim.cc:cockpit sinais:beto.inventado@motim.cc:cockpit', 'a auditoria do fim do sinal: ' || v);
end $$;

-- d4 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d4() returns void language plpgsql as $$
declare v text; f text;
begin
  perform pg_temp.decidir(pg_temp.beto(), pg_temp.l1(), 'recusada', 'a_confirmar', 'decidiu antes');
  f := pg_temp.foto();
  -- a tela da Ada ainda mostrava "a confirmar"
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar', 'clique atrasado');
  perform pg_temp.quer(v = 'PT409|cockpit: outra pessoa gravou antes; recarregue||', 'a_confirmar lida, recusada no banco: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'recusada', 'confirmada');
  perform pg_temp.quer(v = 'PT409|cockpit: outra pessoa gravou antes; recarregue||', 'confirmada lida, recusada no banco: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l4(), 'confirmada', 'recusada');
  perform pg_temp.quer(v = 'PT409|cockpit: outra pessoa gravou antes; recarregue||', 'recusada lida, confirmada no banco: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l2(), 'recusada', 'confirmada');
  perform pg_temp.quer(v = 'PT409|cockpit: outra pessoa gravou antes; recarregue||', 'confirmada lida, a confirmar no banco: ' || v);
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
end $$;

-- d5 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d5() returns void language plpgsql as $$
declare v text; f text := pg_temp.foto();
begin
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l4(), 'confirmada', 'confirmada', 'observação nova');
  perform pg_temp.quer(v = '22023|cockpit: a ligação já está nessa situação||', 'confirmar a confirmada: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l5(), 'recusada', 'recusada', 'observação nova');
  perform pg_temp.quer(v = '22023|cockpit: a ligação já está nessa situação||', 'recusar a recusada: ' || v);
  -- vale também quando a ligação nem existe: é recusa dos valores, antes de olhar o banco
  v := pg_temp.decidir(pg_temp.ada(), 999999999, 'recusada', 'recusada');
  perform pg_temp.quer(v = '22023|cockpit: a ligação já está nessa situação||', 'sem ligação: ' || v);
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
end $$;

-- d6 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d6() returns void language plpgsql as $$
declare v text; f text; a bigint; b bigint;
begin
  perform pg_temp.decidir(pg_temp.beto(), pg_temp.l2(), 'confirmada', 'a_confirmar');
  f := pg_temp.foto();
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar', 'a mesma empresa');
  perform pg_temp.quer(v = 'PT409|cockpit: este endereço já está confirmado em outra ligação||', 'o mesmo endereço em duas contas: ' || v);
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
  -- recusar a que não pode ser confirmada segue valendo
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'recusada', 'a_confirmar');
  perform pg_temp.quer(v = pg_temp.l1()::text, 'recusar com o endereço já confirmado em outra: ' || v);
  -- recusada a outra, esta confirma
  perform pg_temp.decidir(pg_temp.ada(), pg_temp.l2(), 'recusada', 'confirmada');
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'recusada');
  perform pg_temp.quer(v = pg_temp.l1()::text and (pg_temp.linha(pg_temp.l1())).situacao = 'confirmada', 'depois de recusar a outra: ' || v);
  -- a outra confirmada, quando excluída, não impede; a recusada também não
  a := pg_temp.liga('Aurora Inventada Sul', 'portal_solides', 'boreal-inventada');
  delete from banco_central.s16_ligacoes where id = pg_temp.l4();
  v := pg_temp.decidir(pg_temp.ada(), a, 'confirmada', 'a_confirmar');
  perform pg_temp.quer(v = a::text, 'a confirmada excluída impediu: ' || v);
  b := pg_temp.liga('Aurora Inventada', 'portal_solides', 'cintilante');
  v := pg_temp.decidir(pg_temp.ada(), b, 'confirmada', 'a_confirmar');
  perform pg_temp.quer(v = b::text, 'a recusada impediu: ' || v);
  -- nem o mesmo endereço confirmado em outra fonte
  alter table banco_central.s16_ligacoes drop constraint s16_ligacoes_identificador_check;
  update banco_central.s16_ligacoes set fonte = 'portal_inventado' where id = b;
  b := pg_temp.liga('Boreal Inventada', 'portal_solides', 'cintilante');
  v := pg_temp.decidir(pg_temp.ada(), b, 'confirmada', 'a_confirmar');
  perform pg_temp.quer(v = b::text, 'a de outra fonte impediu: ' || v);
end $$;

-- d7 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d7() returns void language plpgsql as $$
declare v text; f text; i bigint := pg_temp.l1();
begin
  delete from banco_central.s16_ligacoes where id = i;
  perform pg_temp.quer((pg_temp.linha(i)).excluido_em is not null, 'a exclusão não é marcação');
  f := pg_temp.foto();
  v := pg_temp.decidir(pg_temp.ada(), i, 'confirmada', 'a_confirmar');
  perform pg_temp.quer(v = 'P0002|cockpit: esta ligação não está mais disponível||', 'a excluída: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), 999999999, 'confirmada', 'a_confirmar');
  perform pg_temp.quer(v = 'P0002|cockpit: esta ligação não está mais disponível||', 'a que não existe: ' || v);
  v := pg_temp.decidir(pg_temp.ada(), null, 'recusada', 'a_confirmar');
  perform pg_temp.quer(v = 'P0002|cockpit: esta ligação não está mais disponível||', 'o id nulo: ' || v);
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
end $$;

-- d8 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_d8() returns void language plpgsql as $$
declare v text; f text := pg_temp.foto(); d text;
begin
  foreach d in array array['a_confirmar', 'Confirmada', 'excluida', '', 'SEGREDO-DIGITADO', null] loop
    v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), d, 'a_confirmar');
    perform pg_temp.quer(v = '22023|cockpit: decisão fora da lista||', 'decisão ' || coalesce(d, 'nula') || ': ' || v);
  end loop;
  foreach d in array array['Recusada', 'excluida', '', 'SEGREDO-DIGITADO', null] loop
    v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', d);
    perform pg_temp.quer(v = '22023|cockpit: situação fora da lista||', 'situação lida ' || coalesce(d, 'nula') || ': ' || v);
  end loop;
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar', 'SEGREDO-DIGITADO ' || repeat('x', 484));
  perform pg_temp.quer(v = '22023|cockpit: texto longo demais||', '501 caracteres: ' || v);
  -- os valores vêm antes da ligação: com cada valor errado e a ligação inexistente, a recusa é a do valor
  v := concat_ws(' # ', pg_temp.decidir(pg_temp.ada(), 999999999, 'excluida', 'a_confirmar'),
                        pg_temp.decidir(pg_temp.ada(), 999999999, 'confirmada', 'excluida'),
                        pg_temp.decidir(pg_temp.ada(), 999999999, 'confirmada', 'confirmada'),
                        pg_temp.decidir(pg_temp.ada(), 999999999, 'confirmada', 'a_confirmar', repeat('x', 501)));
  perform pg_temp.quer(v = concat_ws(' # ', '22023|cockpit: decisão fora da lista||', '22023|cockpit: situação fora da lista||',
                                            '22023|cockpit: a ligação já está nessa situação||', '22023|cockpit: texto longo demais||'),
                       'valor errado e ligação que não existe: ' || v);
  perform pg_temp.quer(f = pg_temp.foto(), 'alguma coisa mudou');
  -- 500 cabem, e o espaço em volta não conta
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar', '   ' || repeat('x', 500) || E' \n ');
  perform pg_temp.quer(v = pg_temp.l1()::text and length((pg_temp.linha(pg_temp.l1())).observacao) = 500, '500 caracteres: ' || v);
end $$;

-- u1 ------------------------------------------------------------------------------------------------------------------
create function pg_temp.caso_u1() returns void language plpgsql as $$
declare v text; n bigint;
begin
  select max(id) into n from banco_central.auditoria;
  perform set_config('app.usuario', 'FALSO', true), set_config('app.origem', 'FALSA', true), set_config('app.carga_id', '', true);
  v := pg_temp.decidir(pg_temp.ada(), pg_temp.l1(), 'confirmada', 'a_confirmar') || ' ' || pg_temp.decidir(pg_temp.beto(), pg_temp.l3(), 'recusada', 'a_confirmar');
  perform pg_temp.quer(v = pg_temp.l1() || ' ' || pg_temp.l3(), 'as duas decisões: ' || v);
  select string_agg(tabela || ':' || operacao || ':' || (chave ->> 'id') || ':' || feito_por || ':' || coalesce(origem, '-')
                    || ':' || (antes ->> 'situacao') || '>' || (depois ->> 'situacao'), ' ' order by id) into v
  from banco_central.auditoria where id > n;
  perform pg_temp.quer(v = format('s16_ligacoes:UPDATE:%s:ada.inventada@motim.cc:cockpit:a_confirmar>confirmada s16_ligacoes:UPDATE:%s:beto.inventado@motim.cc:cockpit:a_confirmar>recusada',
    pg_temp.l1(), pg_temp.l3()), 'a auditoria: ' || coalesce(v, 'sem linha'));
  perform pg_temp.quer((pg_temp.linha(pg_temp.l1())).decidida_por = 'ada.inventada@motim.cc' and (pg_temp.linha(pg_temp.l3())).decidida_por = 'beto.inventado@motim.cc',
    'quem decidiu: ' || (pg_temp.linha(pg_temp.l1())).decidida_por || ' e ' || (pg_temp.linha(pg_temp.l3())).decidida_por);
  -- o Beto desfaz a decisão da Ada: a linha fica com quem fez por último e quando, e a auditoria guarda os dois passos.
  -- A decisão da Ada vai para dois dias atrás antes, porque aqui tudo é uma transação só e o now() não anda
  update banco_central.s16_ligacoes set decidida_em = now() - interval '2 days' where id = pg_temp.l1();
  select max(id) into n from banco_central.auditoria;
  v := pg_temp.decidir(pg_temp.beto(), pg_temp.l1(), 'recusada', 'confirmada', 'era outra empresa');
  perform pg_temp.quer(v = pg_temp.l1()::text and (pg_temp.linha(pg_temp.l1())).decidida_por = 'beto.inventado@motim.cc'
    and (pg_temp.linha(pg_temp.l1())).decidida_em = now(),
    'desfazer: ' || v || ' ' || (pg_temp.linha(pg_temp.l1())).decidida_por || ' ' || (pg_temp.linha(pg_temp.l1())).decidida_em);
  select string_agg(tabela || ':' || feito_por || ':' || coalesce(origem, '-') || ':' || (antes ->> 'decidida_por') || '>' || (depois ->> 'decidida_por')
                    || ':' || (antes ->> 'situacao') || '>' || (depois ->> 'situacao'), ' ' order by id) into v
  from banco_central.auditoria where id > n and tabela = 's16_ligacoes';
  perform pg_temp.quer(v = 's16_ligacoes:beto.inventado@motim.cc:cockpit:ada.inventada@motim.cc>beto.inventado@motim.cc:confirmada>recusada',
    'a auditoria de desfazer: ' || coalesce(v, 'sem linha'));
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
select 'ENSAIO s16_3: ' || jsonb_object_agg(k, v)::text from res;
rollback;
