-- Casos de uma sessão da saas_coleta_1 (MOT-533), sobre a cadeia de migrações do banco_central. Quem roda é o ensaio.py, depois do
-- 1_apoio.sql. Cada caso começa do zero (teste.zera) e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS.
-- Preços de mentira: alfa custa 0,10 por página e reserva 0,20; beta custa 0,06 e reserva 0,12. Com 3 repetições de página
-- vazia, uma consulta de 1 página tem custo máximo de 0,80, e uma de 3 páginas, de 2,40.

-- a1: ninguém tem privilégio em tabela nem em sequência; toda tabela com RLS ligada e forçada; nenhuma regra de RLS
do $c$ declare f text := ''; n int; begin perform teste.zera();
  select count(*) into n from pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f');
  f := f || teste.v(n = 11, 'esperava só as 11 tabelas em coleta (e nenhuma view), achei ' || n);
  select count(*) into n from pg_class c where c.relnamespace = 'coleta_interno'::regnamespace and c.relkind in ('r', 'v', 'm', 'S');
  f := f || teste.v(n = 0, 'coleta_interno não devia ter tabela');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'coleta'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f') and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['USAGE', 'SELECT', 'UPDATE']) p(priv)
   where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'S' and has_sequence_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de sequência sobrando');
  select count(*) into n from pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'r'
     and not (c.relrowsecurity and c.relforcerowsecurity);
  f := f || teste.v(n = 0, n || ' tabelas sem RLS ligada e forçada');
  select count(*) into n from pg_policies where schemaname in ('coleta', 'coleta_interno');
  f := f || teste.v(n = 0, n || ' regras de RLS (não devia haver nenhuma: tudo passa por função)');
  perform teste.anota('a1', f);
exception when others then perform teste.anota('a1', 'erro: ' || sqlerrm); end $c$;

-- a2: lista fechada de quem executa o quê; toda função com search_path fixo; as que têm grant são security definer
do $c$ declare f text := ''; n int; s text; begin perform teste.zera();
  select coalesce(string_agg(p.proname, ',' order by p.proname), '') into s from pg_proc p
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || teste.v(s = 'aprovar,cancelar,gasto_do_mes,iniciar,listar_estudos,listar_eventos,nivel_de_acesso,parar,pedir_estudo,planejar',
                    'a conta logada executa: ' || s);
  select count(*) into n from pg_proc p, unnest(array['public', 'anon', 'service_role']) r(papel)
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public, anon ou service_role');
  select count(*) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)
     and not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false);
  f := f || teste.v(n = 0, n || ' funções sem o search_path "pg_catalog, pg_temp"');
  select count(*) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)
     and has_function_privilege('authenticated', p.oid, 'execute') and not p.prosecdef;
  f := f || teste.v(n = 0, n || ' funções com grant e sem security definer');
  perform teste.anota('a2', f);
exception when others then perform teste.anota('a2', 'erro: ' || sqlerrm); end $c$;

-- a3: quem entra em cada esquema
do $c$ declare f text := ''; begin perform teste.zera();
  f := f || teste.v(not has_schema_privilege('anon', 'coleta', 'USAGE'), 'anon entra em coleta');
  f := f || teste.v(has_schema_privilege('authenticated', 'coleta', 'USAGE'), 'a conta logada não entra em coleta');
  f := f || teste.v(not has_schema_privilege('authenticated', 'coleta', 'CREATE'), 'a conta logada cria em coleta');
  f := f || teste.v(not has_schema_privilege('authenticated', 'coleta_interno', 'USAGE'), 'a conta logada entra em coleta_interno');
  f := f || teste.v(not has_schema_privilege('service_role', 'coleta', 'USAGE') and not has_schema_privilege('service_role', 'coleta_interno', 'USAGE'),
                    'service_role entra nos esquemas');
  f := f || teste.v(not has_schema_privilege('public', 'coleta', 'USAGE') and not has_schema_privilege('public', 'coleta_interno', 'USAGE'),
                    'public entra nos esquemas');
  perform teste.anota('a3', f);
exception when others then perform teste.anota('a3', 'erro: ' || sqlerrm); end $c$;

-- a4: os três papéis de membro. Ser membro do SaaS não basta; bloqueado no SaaS ou inativo na Coleta não entra
do $c$ declare f text := ''; e bigint; s bigint; begin perform teste.zera();
  e := teste.estudo(1, 3, null, 'estimado');
  select estimativa_id into s from coleta.estudos where id = e;
  f := f || teste.v(teste.cod('membro@motim.cc', 'select * from coleta.listar_estudos()') = '42501', 'membro do SaaS sem linha em acessos listou');
  f := f || teste.v(teste.cod('membro@motim.cc', 'select coleta.gasto_do_mes()') = '42501', 'membro sem acesso leu o gasto');
  f := f || teste.v(teste.cod('membro@motim.cc', format('select * from coleta.listar_eventos(%s)', e)) = '42501', 'membro sem acesso leu os eventos');
  f := f || teste.v(teste.cod('bloqueado@motim.cc', 'select * from coleta.listar_estudos()') = '42501', 'bloqueado no SaaS listou');
  f := f || teste.v(teste.cod('inativo@motim.cc', 'select * from coleta.listar_estudos()') = '42501', 'inativo na Coleta listou');
  f := f || teste.v(teste.cod('fora@exemplo.com', 'select * from coleta.listar_estudos()') = '42501', 'conta de fora listou');
  f := f || teste.v(teste.cod('anon', 'select * from coleta.listar_estudos()') = '42501', 'anon listou');
  -- leitor: lê tudo, não muda nada
  f := f || teste.v(teste.cod('le@motim.cc', 'select * from coleta.listar_estudos()') is null, 'leitor não listou');
  f := f || teste.v(teste.cod('le@motim.cc', format('select * from coleta.listar_eventos(%s)', e)) is null, 'leitor não leu os eventos');
  f := f || teste.v(teste.cod('le@motim.cc', 'select coleta.gasto_do_mes()') is null, 'leitor não leu o gasto');
  f := f || teste.v(teste.cod('le@motim.cc', $q$select coleta.pedir_estudo('por_nome', 'x', '2026-01-01', '2026-12-31', '["Marca Gama"]')$q$) = '42501', 'leitor pediu estudo');
  f := f || teste.v(teste.cod('le@motim.cc', format('select coleta.planejar(%s)', e)) = '42501', 'leitor planejou');
  f := f || teste.v(teste.cod('le@motim.cc', format('select coleta.iniciar(%s)', e)) = '42501', 'leitor iniciou');
  f := f || teste.v(teste.cod('le@motim.cc', format('select coleta.parar(%s)', e)) = '42501', 'leitor parou');
  f := f || teste.v(teste.cod('le@motim.cc', format('select coleta.cancelar(%s)', e)) = '42501', 'leitor cancelou');
  f := f || teste.v(teste.cod('le@motim.cc', format('select coleta.aprovar(%s, %s, 0.50)', e, s)) = '42501', 'leitor aprovou gasto');
  -- solicitante: pede e planeja, não aprova
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) is null, 'solicitante não planejou');
  select estimativa_id into s from coleta.estudos where id = e;
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.aprovar(%s, %s, 0.50)', e, s)) = '42501', 'solicitante aprovou gasto');
  f := f || teste.v(not exists (select 1 from coleta.aprovacoes), 'ficou aprovação gravada');
  -- aprovador
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.50)', e, s)) is null, 'aprovador não aprovou');
  f := f || teste.v((select count(*) from coleta.aprovacoes where aprovada_por_email = 'aprova@motim.cc' and teto_usd = 0.50) = 1, 'a aprovação não ficou com quem aprovou');
  perform teste.sou('aprova@motim.cc');
  f := f || teste.v(coleta.nivel_de_acesso() = 3, 'nível do aprovador');
  perform teste.sou('membro@motim.cc');
  f := f || teste.v(coleta.nivel_de_acesso() = 0, 'nível de quem não tem linha');
  perform teste.sou('bloqueado@motim.cc');
  f := f || teste.v(coleta.nivel_de_acesso() = 0, 'nível do bloqueado no SaaS');
  perform teste.dono();
  perform teste.anota('a4', f);
exception when others then perform teste.anota('a4', 'erro: ' || sqlerrm); end $c$;

-- a5: ninguém lê nem grava tabela direto, e a conta logada não usa peça interna
do $c$ declare f text := ''; e bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select * from coleta.estudos') = '42501', 'aprovador leu a tabela de estudos');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select * from coleta.estudo_marcas') = '42501', 'aprovador leu a tabela de marcas');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'update coleta.config set limite_mensal_usd = 999') = '42501', 'aprovador mudou o limite');
  f := f || teste.v(teste.cod('aprova@motim.cc', $q$insert into coleta.acessos (email, papel) values ('membro@motim.cc', 'aprovador')$q$) = '42501', 'aprovador deu acesso');
  f := f || teste.v(teste.cod('aprova@motim.cc', $q$insert into coleta.aprovacoes (estudo_id, estimativa_id, teto_usd, aprovada_por, aprovada_por_email) values (1, 1, 9, gen_random_uuid(), 'x')$q$) = '42501', 'aprovador gravou aprovação direto');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select coleta_interno.gasto_do_mes(current_date)') = '42501', 'conta logada usou peça interna');
  f := f || teste.v(teste.cod('service_role', 'select * from coleta.estudos') = '42501', 'service_role leu a tabela');
  f := f || teste.v(teste.cod('service_role', 'select * from coleta.listar_estudos()') = '42501', 'service_role listou');
  f := f || teste.v(teste.cod('anon', 'select * from coleta.config') = '42501', 'anon leu a config');
  perform teste.anota('a5', f);
exception when others then perform teste.anota('a5', 'erro: ' || sqlerrm); end $c$;

-- b1: sem aprovação o estudo não inicia, e a recusa fica registrada
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao', 'iniciou sem aprovação: ' || j::text);
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'estimado', 'o estudo saiu de estimado');
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'recusado' and detalhe ->> 'motivo' = 'sem_aprovacao'
                       and por_email = 'pede@motim.cc') = 1, 'a recusa não ficou registrada');
  perform teste.anota('b1', f);
exception when others then perform teste.anota('b1', 'erro: ' || sqlerrm); end $c$;

-- b3: a aprovação vale para UMA estimativa. Estimativa nova, OK novo
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  perform teste.sou('pede@motim.cc');
  perform coleta.parar(e);
  perform coleta.planejar(e);
  j := coleta.iniciar(e);
  perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao', 'retomou com a aprovação da estimativa antiga: ' || j::text);
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'parado', 'o estudo não ficou parado');
  perform teste.anota('b3', f);
exception when others then perform teste.anota('b3', 'erro: ' || sqlerrm); end $c$;

-- b4: o que a aprovação aceita: só a estimativa vigente, teto maior que zero e até o custo máximo, uma vez só, e só de aprovador
do $c$ declare f text := ''; e bigint; s1 bigint; s2 bigint; begin perform teste.zera();
  e := teste.estudo(1, 3, null, 'estimado');
  select estimativa_id into s1 from coleta.estudos where id = e;
  perform teste.sou('pede@motim.cc'); perform coleta.planejar(e); perform teste.dono();
  select estimativa_id into s2 from coleta.estudos where id = e;
  f := f || teste.v(s2 <> s1, 'planejar de novo não criou estimativa nova');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.50)', e, s1)) = '22023', 'aprovou a estimativa antiga');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, null, 0.50)', e)) = '22023', 'aprovou sem dizer a estimativa');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 2.41)', e, s2)) = '22023', 'aprovou teto acima do custo máximo (2,40)');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0)', e, s2)) = '22023', 'aprovou teto zero');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, null)', e, s2)) = '22023', 'aprovou teto nulo');
  f := f || teste.v(teste.cod('aprova@motim.cc', format($q$select coleta.aprovar(%s, %s, 'NaN')$q$, e, s2)) = '22023', 'aprovou teto NaN');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 2.40)', e, s2)) is null, 'não aprovou o teto igual ao custo máximo');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 1.00)', e, s2)) = '55000', 'aprovou duas vezes');
  perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono();
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 1.00)', e, s2)) = '55000', 'aprovou de novo a mesma estimativa com o estudo parado');
  f := f || teste.v((select count(*) from coleta.aprovacoes where estudo_id = e and estimativa_id = s2 and teto_usd = 2.40
                       and aprovada_por = '00000000-0000-4000-8000-000000000001' and aprovada_por_email = 'aprova@motim.cc') = 1,
                    'a aprovação não guarda quem, para qual estimativa e até quanto');
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'aprovado' and por_email = 'aprova@motim.cc'
                       and (detalhe ->> 'estimativa')::bigint = s2) = 1, 'o evento da aprovação não ficou registrado');
  perform teste.anota('b4', f);
exception when others then perform teste.anota('b4', 'erro: ' || sqlerrm); end $c$;

-- b7: aprovação, estimativa e evento só crescem: nem o dono altera, apaga ou esvazia
do $c$ declare f text := ''; e bigint; t text; m text; begin perform teste.zera();
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('postgres', 'update coleta.aprovacoes set teto_usd = 999') = '55000', 'mudou a aprovação');
  f := f || teste.v(teste.cod('postgres', 'delete from coleta.aprovacoes') = '55000', 'apagou a aprovação');
  f := f || teste.v(teste.cod('postgres', 'update coleta.estimativas set custo_maximo_usd = 999, custo_esperado_usd = 0') = '55000', 'mudou a estimativa');
  f := f || teste.v(teste.cod('postgres', 'delete from coleta.estimativas') = '55000', 'apagou a estimativa');
  f := f || teste.v(teste.cod('postgres', 'delete from coleta.eventos') = '55000', 'apagou evento');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.eventos set tipo = 'aprovado'$q$) = '55000', 'mudou evento');
  -- pela mensagem, e não só pelo código: o cascade também passa pelas tabelas que apontam para esta
  foreach t in array array['aprovacoes', 'estimativas', 'eventos'] loop
    m := null;
    begin execute format('truncate coleta.%I cascade', t); exception when others then m := sqlerrm; end;
    f := f || teste.v(m like 'coleta: ' || t || ' só cresce%', 'esvaziou ' || t || ': ' || coalesce(m, 'sem erro'));
  end loop;
  perform teste.anota('b7', f);
exception when others then perform teste.anota('b7', 'erro: ' || sqlerrm); end $c$;

-- c1: na aprovação, conta o gasto do mês, os gastos fixos e o que os outros estudos aprovados ainda podem gastar
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; begin perform teste.zera();
  update coleta.config set limite_mensal_usd = 1.00;
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'infraestrutura', 0.40);
  a := teste.estudo(1, 1, 0.60, 'aprovado');                    -- 0,40 + 0,60 = 1,00: cabe justo
  b := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('aprova@motim.cc');
  j := coleta.aprovar(b, (select estimativa_id from coleta.listar_estudos() where id = b), 0.20);
  perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal', 'aprovou além do limite do mês: ' || j::text);
  f := f || teste.v((j ->> 'gasto_do_mes_usd')::numeric = 0.40 and (j ->> 'comprometido_usd')::numeric = 0.60 and (j ->> 'teto_pedido_usd')::numeric = 0.20
                    and (j ->> 'limite_usd')::numeric = 1.00, 'a recusa não traz os números: ' || j::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = b and tipo = 'recusado' and detalhe ->> 'motivo' = 'limite_mensal'
                       and por_email = 'aprova@motim.cc') = 1, 'a recusa não ficou registrada');
  f := f || teste.v(not exists (select 1 from coleta.aprovacoes where estudo_id = b), 'ficou aprovação do estudo recusado');
  f := f || teste.v((select situacao from coleta.estudos where id = b) = 'estimado', 'o estudo recusado mudou de situação');
  perform teste.anota('c1', f);
exception when others then perform teste.anota('c1', 'erro: ' || sqlerrm); end $c$;

-- c2: iniciar e retomar conferem o mês de novo: o teto do próprio estudo conta uma vez só, e o dos outros conta também
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; begin perform teste.zera();
  update coleta.config set limite_mensal_usd = 1.00;
  a := teste.estudo(1, 1, null, 'aprovado');                    -- teto 0,80
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(a); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean, 'o estudo que cabe no mês não iniciou: ' || j::text);
  b := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('aprova@motim.cc');
  j := coleta.aprovar(b, (select estimativa_id from coleta.listar_estudos() where id = b), 0.21);
  perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and (j ->> 'comprometido_usd')::numeric = 0.80, 'o estudo rodando não contou no mês: ' || j::text);
  perform teste.sou('pede@motim.cc'); perform coleta.parar(a); perform teste.dono();
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = a) = 'parado/pedido', 'parar não parou');
  b := teste.estudo(1, 1, null, 'aprovado');                    -- o parado não segura o mês: cabem 0,80
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(a); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal' and (j ->> 'comprometido_usd')::numeric = 0.80
                    and (j ->> 'falta_gastar_usd')::numeric = 0.80, 'retomou sem caber com o outro estudo: ' || j::text);
  f := f || teste.v((select situacao from coleta.estudos where id = a) = 'parado', 'a retomada recusada mudou a situação');
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = a and tipo = 'recusado' and detalhe ->> 'motivo' = 'limite_mensal') = 1,
                    'a recusa da retomada não ficou registrada');
  -- cancelado o outro, o teto dele deixa de contar; com um custo fixo novo, não cabe de novo
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(b); perform teste.dono();
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'infraestrutura', 0.21);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(a); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and (j ->> 'gasto_do_mes_usd')::numeric = 0.21 and (j ->> 'comprometido_usd')::numeric = 0,
                    'retomou sem caber com o custo fixo: ' || j::text);
  update coleta.gastos_fixos set usd = 0.20;
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(a); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean and (select situacao = 'rodando' and parada_motivo is null from coleta.estudos where id = a),
                    'o que cabe justo não retomou: ' || j::text);
  perform teste.anota('c2', f);
exception when others then perform teste.anota('c2', 'erro: ' || sqlerrm); end $c$;

-- c5: o mês é o de São Paulo: 23h30 do dia 31 lá ainda é o mês que acaba, mesmo já sendo dia 1 em UTC
do $c$ declare f text := ''; begin perform teste.zera();
  f := f || teste.v(coleta_interno.mes_de('2026-02-01 02:30+00') = '2026-01-01', 'o mês virou antes da hora');
  f := f || teste.v(coleta_interno.mes_de('2026-02-01 03:00+00') = '2026-02-01', 'o mês não virou à meia-noite de São Paulo');
  insert into coleta.gastos_fixos (mes, descricao, usd) values ('2026-01-01', 'janeiro', 3), ('2026-02-01', 'fevereiro', 5);
  f := f || teste.v(coleta_interno.gasto_do_mes('2026-02-01') = 5 and coleta_interno.gasto_do_mes('2026-03-01') = 0, 'o custo fixo de outro mês contou');
  f := f || teste.v(teste.cod('postgres', $q$insert into coleta.gastos_fixos (mes, descricao, usd) values ('2026-01-02', 'x', 1)$q$) = '23514',
                    'aceitou custo fixo num mês que não começa no dia 1');
  perform teste.anota('c5', f);
exception when others then perform teste.anota('c5', 'erro: ' || sqlerrm); end $c$;

-- e6: a tabela não aceita estudo parado sem motivo, nem motivo em estudo que não está parado
do $c$ declare f text := ''; e bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('postgres', $q$update coleta.estudos set situacao = 'parado'$q$) = '23514', 'aceitou estudo parado sem motivo');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.estudos set parada_motivo = 'pedido'$q$) = '23514', 'aceitou motivo em estudo rodando');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.estudos set situacao = 'parado', parada_motivo = 'outro'$q$) = '23514', 'aceitou motivo inventado');
  perform teste.anota('e6', f);
exception when others then perform teste.anota('e6', 'erro: ' || sqlerrm); end $c$;

-- g1: o fornecedor é dado: sem fornecedor ninguém pede; trocado, o estudo novo usa o novo com o preço dele, e o antigo não muda
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; begin perform teste.zera();
  update coleta.config set fornecedor_de_busca = null;
  f := f || teste.v(teste.cod('pede@motim.cc', $q$select coleta.pedir_estudo('por_nome', 'x', '2026-01-01', '2026-12-31', '["Marca Gama"]')$q$) = '55000',
                    'pediu estudo sem fornecedor escolhido');
  update coleta.config set fornecedor_de_busca = 'alfa';
  a := teste.estudo(1, 3, null, 'estimado');
  update coleta.config set fornecedor_de_busca = 'beta';
  b := teste.estudo(1, 3, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(a); perform teste.dono();
  f := f || teste.v((j ->> 'custo_maximo_usd')::numeric = 2.40, 'o estudo antigo mudou de preço: ' || j::text);
  f := f || teste.v((select custo_maximo_usd = 1.44 and custo_esperado_usd = 0.30 and precos = '{"beta/busca_noticias": 0.12}' from coleta.estimativas where estudo_id = b),
                    'o estudo novo não usou o preço do fornecedor novo');
  f := f || teste.v((select string_agg(fornecedor, ',' order by estudo_id) from coleta.tarefas) = 'alfa,beta', 'as tarefas não seguem o fornecedor do estudo');
  perform teste.anota('g1', f);
exception when others then perform teste.anota('g1', 'erro: ' || sqlerrm); end $c$;

-- h1: transições que não existem são recusadas; cancelar encerra as tarefas do plano
do $c$ declare f text := ''; e bigint; s bigint; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Rascunho', '2026-01-01', '2026-12-31', '["Marca Alfa"]',
                           '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]');
  perform teste.dono();
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', e)) = '55000', 'iniciou um rascunho');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, 1, 0.10)', e)) = '55000', 'aprovou um rascunho');
  f := f || teste.v(teste.cod('pede@motim.cc', 'select coleta.iniciar(999)') = '22023', 'iniciou estudo que não existe');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.parar(%s)', e)) is null, 'parar um rascunho deu erro');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'rascunho' and not exists (select 1 from coleta.eventos where tipo = 'parado'), 'parar mexeu num rascunho');
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', e)) = '55000', 'iniciou estudo rodando');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) = '55000', 'planejou estudo rodando');
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(e); perform teste.dono();
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'cancelado' and (select desfecho = 'cancelada' and encerrada_em is not null from coleta.tarefas where estudo_id = e), 'o cancelamento');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.cancelar(%s)', e)) = '55000', 'cancelou duas vezes');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', e)) = '55000', 'iniciou estudo cancelado');
  e := teste.estudo(1, 3, null, 'aprovado');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) = '55000', 'planejou estudo aprovado');
  e := teste.estudo(1, 3, null, 'estimado');
  select estimativa_id into s from coleta.estudos where id = e;
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(e); perform teste.dono();
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.10)', e, s)) = '55000', 'aprovou estudo cancelado');
  perform teste.anota('h1', f);
exception when others then perform teste.anota('h1', 'erro: ' || sqlerrm); end $c$;

-- h2: o pedido: a marca e até 10 comparadas, até 12 meses, sem marca repetida, até 200 consultas, e os homônimos a excluir ficam guardados
do $c$ declare f text := ''; s text; begin perform teste.zera();
  s := $q$select coleta.pedir_estudo(%L, 'Pedido', %L, %L, %L)$q$;
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2026-01-01', '2026-12-31', (select jsonb_agg('Marca ' || i) from generate_series(1, 11) i))) is null, 'recusou 11 marcas');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2026-01-01', '2026-12-31', (select jsonb_agg('Marca ' || i) from generate_series(1, 12) i))) = '22023', 'aceitou 12 marcas');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2026-01-01', '2026-12-31', '[]')) = '22023', 'aceitou pedido sem marca');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2025-12-30', '2026-12-31', '["Marca Alfa"]')) = '23514', 'aceitou janela de mais de 12 meses');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2026-12-31', '2026-01-01', '["Marca Alfa"]')) = '23514', 'aceitou janela invertida');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'por_nome', '2026-01-01', '2026-12-31', '["Marca Alfa", "marca alfa"]')) = '23505', 'aceitou marca repetida');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 'outro', '2026-01-01', '2026-12-31', '["Marca Alfa"]')) = '23514', 'aceitou tipo inventado');
  f := f || teste.v(teste.cod('pede@motim.cc', $q$select coleta.pedir_estudo('por_nome', 'Pedido', '2026-01-01', '2026-12-31', '["Marca Alfa"]', '[{"marca": 5, "termo": "x", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]')$q$) = '23503',
                    'aceitou consulta de marca que não está no estudo');
  f := f || teste.v((select count(*) from coleta.estudos) = 1 and (select count(*) from coleta.estudo_marcas) = 11, 'sobrou pedido recusado');
  f := f || teste.v((select count(*) from coleta.eventos where tipo = 'pedido' and por_email = 'pede@motim.cc') = 1, 'o pedido não ficou registrado com quem pediu');
  s := $q$select coleta.pedir_estudo('por_nome', 'Pedido', '2026-01-01', '2026-12-31', '["Marca Alfa"]', (select jsonb_agg(jsonb_build_object('marca', 0,
         'termo', 'termo ' || i, 'tipo', 'nome', 'busca', 'noticias', 'janelas', 'unica', 'paginas', 1, 'excluir', '["homônimo um", "homônimo dois"]'::jsonb))
         from generate_series(1, %s) i))$q$;
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 201)) = '22023', 'aceitou 201 consultas');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, 200)) is null, 'recusou 200 consultas');
  f := f || teste.v((select count(*) from coleta.estudo_consultas where excluir = array['homônimo um', 'homônimo dois']) = 200, 'a lista de homônimos se perdeu');
  perform teste.anota('h2', f);
exception when others then perform teste.anota('h2', 'erro: ' || sqlerrm); end $c$;

-- h5: as janelas mensais cobrem o período inteiro, sem buraco e sem sobra, começando no dia pedido (21 a 20, ou dia 31)
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Mês a mês', '2026-01-21', '2026-12-20', '["Marca Alfa"]',
                           '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 3}]');
  j := coleta.planejar(e);
  perform teste.dono();
  f := f || teste.v((j ->> 'tarefas')::int = 11 and (j ->> 'chamadas_max')::int = 132 and (j ->> 'custo_maximo_usd')::numeric = 26.40 and (j ->> 'custo_esperado_usd')::numeric = 5.50,
                    'a conta do estudo mês a mês: ' || j::text);
  f := f || teste.v((select min((parametros ->> 'de')::date) = '2026-01-21' and max((parametros ->> 'ate')::date) = '2026-12-20'
                            and sum((parametros ->> 'ate')::date - (parametros ->> 'de')::date + 1) = '2026-12-20'::date - '2026-01-21'::date + 1
                            and bool_and(extract(day from (parametros ->> 'de')::date) = 21) and bool_and(extract(day from (parametros ->> 'ate')::date) = 20)
                       from coleta.tarefas where estudo_id = e), 'as janelas de 21 a 20 não cobrem o período');
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Dia 31', '2026-01-31', '2026-06-30', '["Marca Alfa"]',
                           '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 3}]');
  j := coleta.planejar(e);
  perform teste.dono();
  f := f || teste.v((select min((parametros ->> 'de')::date) = '2026-01-31' and max((parametros ->> 'ate')::date) = '2026-06-30'
                            and sum((parametros ->> 'ate')::date - (parametros ->> 'de')::date + 1) = '2026-06-30'::date - '2026-01-31'::date + 1
                       from coleta.tarefas where estudo_id = e), 'as janelas começando no dia 31 não cobrem o período');
  f := f || teste.v((select count(*) from coleta.tarefas a join coleta.tarefas b on a.estudo_id = b.estudo_id and a.id < b.id
                      and (a.parametros ->> 'de')::date <= (b.parametros ->> 'ate')::date and (b.parametros ->> 'de')::date <= (a.parametros ->> 'ate')::date) = 0, 'há janelas que se sobrepõem');
  -- planejar de novo não repete tarefa; e, com uma página já lida, a conta é só do que falta
  update coleta.tarefas set pagina = 3 where estudo_id = e;
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e); perform teste.dono();
  f := f || teste.v((select count(*) from coleta.tarefas where estudo_id = e) = (j ->> 'tarefas')::int and (j ->> 'chamadas_max')::int = 4 * (j ->> 'tarefas')::int,
                    'planejar de novo: ' || j::text);
  perform teste.anota('h5', f);
exception when others then perform teste.anota('h5', 'erro: ' || sqlerrm); end $c$;

-- h6: cancelar não tem volta: só quem pediu ou o aprovador. Parar, que é o freio, qualquer solicitante faz
do $c$ declare f text := ''; e bigint; antes jsonb; s text := 'select coleta.cancelar(%s)'; begin perform teste.zera();
  e := teste.estudo(1, 3);                                      -- pedido por pede@
  select to_jsonb(x) into antes from coleta.estudos x where id = e;
  f := f || teste.v(teste.cod('outro@motim.cc', format(s, e)) = '42501', 'solicitante cancelou o estudo de outra pessoa');
  f := f || teste.v((select to_jsonb(x) from coleta.estudos x where id = e) = antes and not exists (select 1 from coleta.tarefas where situacao = 'encerrada')
                    and not exists (select 1 from coleta.eventos where tipo = 'cancelado'), 'o cancelamento recusado mudou alguma coisa');
  f := f || teste.v(teste.cod('outro@motim.cc', format('select coleta.parar(%s)', e)) is null, 'solicitante não parou o estudo de outra pessoa');
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/pedido', 'o estudo de outra pessoa não ficou parado');
  f := f || teste.v((select por_email from coleta.eventos where estudo_id = e and tipo = 'parado') = 'outro@motim.cc', 'não ficou registrado quem parou');
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, e)) is null, 'quem pediu recebeu erro ao cancelar');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'cancelado', 'quem pediu não cancelou');
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('aprova@motim.cc', format(s, e)) is null, 'o aprovador recebeu erro ao cancelar');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'cancelado', 'o aprovador não cancelou');
  f := f || teste.v((select por_email from coleta.eventos where estudo_id = e and tipo = 'cancelado') = 'aprova@motim.cc', 'não ficou registrado quem cancelou');
  -- quem pediu e deixou de ser solicitante não cancela mais
  e := teste.estudo(1, 3);
  update coleta.acessos set papel = 'leitor' where email = 'pede@motim.cc';
  f := f || teste.v(teste.cod('pede@motim.cc', format(s, e)) = '42501', 'quem virou leitor cancelou');
  perform teste.anota('h6', f);
exception when others then perform teste.anota('h6', 'erro: ' || sqlerrm); end $c$;

-- i1: estudo por nome sem consulta não vira plano
do $c$ declare f text := ''; e bigint; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Sem consulta', '2026-01-01', '2026-12-31', '["Marca Alfa"]');
  perform teste.dono();
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) = '22023', 'planejou estudo por nome sem consulta');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'rascunho' and not exists (select 1 from coleta.estimativas), 'sobrou estimativa');
  perform teste.anota('i1', f);
exception when others then perform teste.anota('i1', 'erro: ' || sqlerrm); end $c$;

-- i4: marcado como "custo real acima da reserva" (quem marca é a parte 2), só estimativa e OK novos destravam o estudo; e com
--     o mês acima do limite nem estudo de custo zero inicia
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  update coleta.estudos set situacao = 'parado', parada_motivo = 'custo_acima_da_reserva', exige_ok_novo = true where id = e;
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao' and j ->> 'por' = 'custo_acima_da_reserva'
                    and (select situacao from coleta.estudos where id = e) = 'parado', 'retomou sem OK novo depois do custo acima da reserva: ' || j::text);
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean and (select situacao = 'rodando' and not exige_ok_novo from coleta.estudos where id = e),
                    'estimativa e OK novos não destravaram: ' || j::text);
  perform teste.zera();
  update coleta.operacoes set preco_usd = 0, reserva_usd = 0;
  e := teste.estudo(1, 3, null, 'estimado');
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'assinatura de teste', 151);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal' and (select situacao from coleta.estudos where id = e) = 'estimado',
                    'estudo de custo zero iniciou com o mês acima do limite: ' || j::text);
  update coleta.gastos_fixos set usd = 150;
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean, 'estudo de custo zero pediu aprovação: ' || j::text);
  perform teste.anota('i4', f);
exception when others then perform teste.anota('i4', 'erro: ' || sqlerrm); end $c$;

-- i9: o mesmo termo com outra caixa não vira duas buscas; mexer em estudo que não existe dá erro
do $c$ declare f text := ''; begin perform teste.zera();
  f := f || teste.v(teste.cod('pede@motim.cc', $q$select coleta.pedir_estudo('por_nome', 'Caixa', '2026-01-01', '2026-12-31', '["Marca Alfa"]',
      '[{"marca": 0, "termo": "Marca Alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1},
        {"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]')$q$) = '23505',
                    'o mesmo termo com outra caixa virou duas buscas');
  f := f || teste.v(teste.cod('pede@motim.cc', 'select coleta.parar(12345)') = '22023', 'parar estudo que não existe não deu erro');
  f := f || teste.v(teste.cod('pede@motim.cc', 'select coleta.planejar(12345)') = '22023', 'planejar estudo que não existe não deu erro');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select coleta.aprovar(12345, 1, 1)') = '22023', 'aprovar estudo que não existe não deu erro');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select coleta.cancelar(12345)') = '55000', 'cancelar estudo que não existe não deu erro');
  perform teste.anota('i9', f);
exception when others then perform teste.anota('i9', 'erro: ' || sqlerrm); end $c$;

-- j1: as leituras: o gasto do mês com os números, todos os estudos para todo leitor, e a história de um estudo só, em ordem
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; s text; m date := coleta_interno.mes_de(clock_timestamp()); begin perform teste.zera();
  a := teste.estudo(1, 3, 1.50, 'aprovado');
  b := teste.estudo(1, 3, null, 'estimado');
  insert into coleta.gastos_fixos (mes, descricao, usd) values (m, 'infraestrutura', 40), ((m - 1) - extract(day from m - 1)::int + 1, 'mês passado', 7);
  perform teste.sou('le@motim.cc');
  j := coleta.gasto_do_mes();
  f := f || teste.v(j = jsonb_build_object('mes', m, 'limite_usd', 150.00, 'gasto_usd', 40.00, 'fixos_usd', 40.00, 'comprometido_usd', 1.50), 'o gasto do mês: ' || j::text);
  select string_agg(x.id || ' ' || x.situacao || ' ' || x.pedido_por_email, ', ') into s from coleta.listar_estudos() x;
  f := f || teste.v(s = format('%s estimado pede@motim.cc, %s aprovado pede@motim.cc', b, a), 'a lista de estudos: ' || coalesce(s, '-'));
  select string_agg(x.tipo || ' ' || x.por_email, ', ') into s from coleta.listar_eventos(a) x;
  f := f || teste.v(s = 'pedido pede@motim.cc, estimado pede@motim.cc, aprovado aprova@motim.cc', 'a história do estudo: ' || coalesce(s, '-'));
  f := f || teste.v((select (x.detalhe ->> 'custo_maximo_usd')::numeric = 2.40 and (x.detalhe ->> 'tarefas')::int = 1 from coleta.listar_eventos(a) x where x.tipo = 'estimado'),
                    'o evento da estimativa não traz a conta');
  perform teste.dono();
  perform teste.anota('j1', f);
exception when others then perform teste.anota('j1', 'erro: ' || sqlerrm); end $c$;

-- k1: iniciar olha o preço de novo: se a reserva subiu depois da estimativa, recusa, mesmo no estudo de custo zero e no aprovado
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  update coleta.operacoes set preco_usd = 0, reserva_usd = 0 where operacao = 'busca_noticias';
  e := teste.estudo(1, 1, null, 'estimado');
  update coleta.operacoes set reserva_usd = 9 where operacao = 'busca_noticias';
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'preco_mudou' and (select situacao from coleta.estudos where id = e) = 'estimado',
                    'o estudo de custo zero iniciou com o preço novo: ' || j::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'recusado' and detalhe ->> 'motivo' = 'preco_mudou'
                       and por_email = 'pede@motim.cc') = 1, 'a recusa não ficou registrada');
  perform teste.sou('pede@motim.cc'); perform coleta.planejar(e); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(j ->> 'motivo' = 'sem_aprovacao', 'com a estimativa nova, o estudo que passou a custar não pediu OK: ' || j::text);
  -- aprovado: o preço sobe, e a saída é parar, planejar, aprovar e iniciar
  perform teste.zera();
  e := teste.estudo(1, 1, null, 'aprovado');
  update coleta.operacoes set reserva_usd = 0.21 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e);
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'preco_mudou', 'o estudo aprovado iniciou com o preço novo: ' || j::text);
  perform coleta.parar(e); j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean, 'parar, planejar e aprovar de novo não destravaram: ' || j::text);
  -- não atrapalham: preço que cai, preço de operação que o estudo não usa, e preço de tarefa já encerrada
  perform teste.zera();
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Duas buscas', '2026-01-01', '2026-12-31', '["Marca Alfa"]',
    '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1},
      {"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "geral", "janelas": "unica", "paginas": 1}]');
  j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric); perform teste.dono();
  update coleta.tarefas set situacao = 'encerrada', desfecho = 'cancelada', encerrada_em = now() where estudo_id = e and operacao = 'busca_geral';
  update coleta.operacoes set reserva_usd = 9 where operacao = 'busca_geral' or fornecedor = 'beta';
  update coleta.operacoes set preco_usd = 0.05, reserva_usd = 0.10 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean, 'recusou sem que o preço do que falta tivesse subido: ' || j::text);
  perform teste.anota('k1', f);
exception when others then perform teste.anota('k1', 'erro: ' || sqlerrm); end $c$;

-- k2: a conta sobe para as 4 casas da tabela: o que planejar devolve é o que fica gravado e o que aprovar aceita, e custo pequeno não vira zero
do $c$ declare f text := ''; e bigint; j jsonb; a jsonb; begin perform teste.zera();
  update coleta.operacoes set preco_usd = 0.00111, reserva_usd = 0.00123 where fornecedor = 'alfa';
  e := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e); perform teste.dono();
  f := f || teste.v((j ->> 'custo_maximo_usd')::numeric = 0.0050 and (j ->> 'custo_esperado_usd')::numeric = 0.0045, 'a conta não subiu para 4 casas: ' || j::text);
  f := f || teste.v((select custo_maximo_usd = (j ->> 'custo_maximo_usd')::numeric and custo_esperado_usd = (j ->> 'custo_esperado_usd')::numeric
                       from coleta.estimativas where id = (j ->> 'estimativa')::bigint), 'o que foi devolvido não é o que ficou gravado');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.00005)', e, j ->> 'estimativa')) = '22023', 'aprovou teto que vira zero');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, %s)', e, j ->> 'estimativa', j ->> 'custo_maximo_usd')) is null,
                    'recusou o custo máximo que planejar devolveu');
  -- o teto dado com mais casas fica gravado para baixo, e é o que a resposta diz
  e := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('aprova@motim.cc');
  a := coleta.aprovar(e, (select estimativa_id from coleta.listar_estudos() where id = e), 0.00399);
  perform teste.dono();
  f := f || teste.v((a ->> 'teto_usd')::numeric = 0.0039 and (select teto_usd from coleta.aprovacoes where estudo_id = e) = 0.0039, 'o teto gravado não é o devolvido: ' || a::text);
  update coleta.operacoes set preco_usd = 0, reserva_usd = 0.00001 where fornecedor = 'alfa';
  e := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao', 'custo pequeno iniciou sem OK: ' || j::text);
  perform teste.anota('k2', f);
exception when others then perform teste.anota('k2', 'erro: ' || sqlerrm); end $c$;

-- k3: sem a linha de coleta.config não há limite para conferir: planejar, aprovar e iniciar param
do $c$ declare f text := ''; a bigint; b bigint; s bigint; begin perform teste.zera();
  a := teste.estudo(1, 1, null, 'estimado');
  b := teste.estudo(1, 1, null, 'aprovado');
  select estimativa_id into s from coleta.estudos where id = a;
  delete from coleta.config;
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', a)) = 'P0002', 'planejou sem a config');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.10)', a, s)) = 'P0002', 'aprovou sem a config');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', b)) = 'P0002', 'iniciou sem a config');
  perform teste.anota('k3', f);
exception when others then perform teste.anota('k3', 'erro: ' || sqlerrm); end $c$;

select 'ENSAIO coleta_1: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
