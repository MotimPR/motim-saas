-- Casos de uma sessão da saas_coleta_2 (MOT-533): a fila, o livro de gasto e o papel do robô. Quem roda é o ensaio_2.py, depois do
-- 1_apoio.sql e do 3_apoio_fila.sql. Cada caso começa do zero (teste.zera) e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS.
-- Preços de mentira: alfa custa 0,10 por página e reserva 0,20; beta custa 0,06 e reserva 0,12; zero não custa nada.

-- A. Quem entra e quem executa

-- a1: ninguém tem privilégio em tabela nem em sequência; toda tabela com RLS ligada e forçada; nenhuma regra de RLS
do $c$ declare f text := ''; n int; begin perform teste.zera();
  select count(*) into n from pg_class c where c.relnamespace = 'coleta'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f');
  f := f || teste.v(n = 14, 'esperava só as 14 tabelas em coleta (e nenhuma view), achei ' || n);
  select count(*) into n from pg_class c where c.relnamespace = 'coleta_interno'::regnamespace and c.relkind in ('r', 'v', 'm', 'S');
  f := f || teste.v(n = 0, 'coleta_interno não devia ter tabela');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role', 'coleta_robo']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'coleta'::regnamespace and c.relkind = 'r' and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role', 'coleta_robo']) r(papel),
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
  f := f || teste.v(s = 'aprovar,cancelar,fechamento,gasto_do_mes,iniciar,listar_achados,listar_estudos,listar_eventos,listar_tarefas,nivel_de_acesso,parar,pedir_estudo,planejar,resultado',
                    'a conta logada executa: ' || s);
  select coalesce(string_agg(p.proname, ',' order by p.proname), '') into s from pg_proc p
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege('coleta_robo', p.oid, 'execute');
  f := f || teste.v(s = 'abrir_chamada,devolver,dividir_tarefa,fechar_chamada,pegar,registrar_envio', 'o robô executa: ' || s);
  select count(*) into n from pg_proc p, unnest(array['public', 'anon', 'service_role']) r(papel)
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public, anon ou service_role');
  select count(*) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)
     and not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false);
  f := f || teste.v(n = 0, n || ' funções sem o search_path "pg_catalog, pg_temp"');
  select count(*) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)
     and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('coleta_robo', p.oid, 'execute')) and not p.prosecdef;
  f := f || teste.v(n = 0, n || ' funções com grant e sem security definer');
  perform teste.anota('a2', f);
exception when others then perform teste.anota('a2', 'erro: ' || sqlerrm); end $c$;

-- a3: os esquemas e o papel do robô
do $c$ declare f text := ''; r pg_roles; n int; begin perform teste.zera();
  f := f || teste.v(not has_schema_privilege('anon', 'coleta', 'USAGE'), 'anon entra em coleta');
  f := f || teste.v(has_schema_privilege('authenticated', 'coleta', 'USAGE'), 'a conta logada não entra em coleta');
  f := f || teste.v(not has_schema_privilege('authenticated', 'coleta', 'CREATE'), 'a conta logada cria em coleta');
  f := f || teste.v(not has_schema_privilege('authenticated', 'coleta_interno', 'USAGE'), 'a conta logada entra em coleta_interno');
  f := f || teste.v(not has_schema_privilege('service_role', 'coleta', 'USAGE') and not has_schema_privilege('service_role', 'coleta_interno', 'USAGE'),
                    'service_role entra nos esquemas');
  f := f || teste.v(not has_schema_privilege('public', 'coleta', 'USAGE') and not has_schema_privilege('public', 'coleta_interno', 'USAGE'),
                    'public entra nos esquemas');
  f := f || teste.v(has_schema_privilege('coleta_robo', 'coleta_interno', 'USAGE') and not has_schema_privilege('coleta_robo', 'coleta_interno', 'CREATE'),
                    'o robô devia ter só usage em coleta_interno');
  f := f || teste.v(not has_schema_privilege('coleta_robo', 'coleta', 'USAGE'), 'o robô entra em coleta');
  select * into r from pg_roles where rolname = 'coleta_robo';
  f := f || teste.v(not r.rolcanlogin and not r.rolinherit and not r.rolbypassrls and not r.rolsuper and not r.rolcreaterole and r.rolconnlimit = 10,
                    'atributos do papel coleta_robo');
  select count(*) into n from pg_auth_members m where m.member = r.oid;
  f := f || teste.v(n = 0, 'coleta_robo é membro de outro papel');
  perform teste.anota('a3', f);
exception when others then perform teste.anota('a3', 'erro: ' || sqlerrm); end $c$;

-- a5: ninguém lê nem grava tabela direto; o robô não usa função de membro nem peça interna; a conta logada não usa função do robô
do $c$ declare f text := ''; e bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select * from coleta.estudos') = '42501', 'aprovador leu a tabela de estudos');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select * from coleta.estudo_marcas') = '42501', 'aprovador leu a tabela de marcas');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'update coleta.config set limite_mensal_usd = 999') = '42501', 'aprovador mudou o limite');
  f := f || teste.v(teste.cod('aprova@motim.cc', $q$insert into coleta.acessos (email, papel) values ('membro@motim.cc', 'aprovador')$q$) = '42501', 'aprovador deu acesso');
  f := f || teste.v(teste.cod('aprova@motim.cc', $q$insert into coleta.aprovacoes (estudo_id, estimativa_id, teto_usd, aprovada_por, aprovada_por_email) values (1, 1, 9, gen_random_uuid(), 'x')$q$) = '42501', 'aprovador gravou aprovação direto');
  f := f || teste.v(teste.cod('aprova@motim.cc', $q$select coleta_interno.pegar('robo-x', 1)$q$) = '42501', 'conta logada pegou tarefa');
  f := f || teste.v(teste.cod('aprova@motim.cc', 'select coleta_interno.gasto_do_mes(current_date)') = '42501', 'conta logada usou peça interna');
  f := f || teste.v(teste.cod('service_role', 'select * from coleta.estudos') = '42501', 'service_role leu a tabela');
  f := f || teste.v(teste.cod('service_role', 'select * from coleta.listar_estudos()') = '42501', 'service_role listou');
  f := f || teste.v(teste.cod('service_role', $q$select coleta_interno.pegar('robo-x', 1)$q$) = '42501', 'service_role pegou tarefa');
  f := f || teste.v(teste.cod('anon', 'select * from coleta.config') = '42501', 'anon leu a config');
  f := f || teste.v(teste.cod('coleta_robo', 'select * from coleta.estudos') = '42501', 'o robô leu a tabela de estudos');
  f := f || teste.v(teste.cod('coleta_robo', 'select * from coleta.listar_estudos()') = '42501', 'o robô usou função de membro');
  f := f || teste.v(teste.cod('coleta_robo', 'select coleta_interno.gasto_do_mes(current_date)') = '42501', 'o robô usou peça interna (gasto)');
  f := f || teste.v(teste.cod('coleta_robo', $q$select coleta_interno.encerrar(1, 'lido')$q$) = '42501', 'o robô encerrou tarefa direto');
  f := f || teste.v(teste.cod('coleta_robo', $q$select coleta_interno.parar(1, 'pedido', '{}')$q$) = '42501', 'o robô parou estudo direto');
  f := f || teste.v(teste.cod('coleta_robo', 'select coleta_interno.soltar(1)') = '42501', 'o robô soltou tarefa direto');
  f := f || teste.v(teste.cod('coleta_robo', $q$select coleta_interno.pegar('robo-x', 1)$q$) is null, 'o robô não conseguiu pegar tarefa');
  perform teste.anota('a5', f);
exception when others then perform teste.anota('a5', 'erro: ' || sqlerrm); end $c$;

-- a6: sem o token da entrega, nada feito; e o token não fica gravado, só o hash
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.abrir_chamada(%s, %L, 1)', t, gen_random_uuid())) = '42501', 'abriu com token errado');
  c := teste.abre(p);
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.fechar_chamada(%s, %L, 'ok', 0.10, '[]', false)$q$, c ->> 'chamada', gen_random_uuid())) = '42501', 'fechou com token errado');
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.registrar_envio(%s, %L, 'ext-9')$q$, c ->> 'chamada', gen_random_uuid())) = '42501', 'registrou envio com token errado');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.devolver(%s, %L, 0)', t, gen_random_uuid())) = '42501', 'devolveu com token errado');
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.dividir_tarefa(%s, %L, '[{"de":"2026-01-01","ate":"2026-06-30"},{"de":"2026-07-01","ate":"2026-12-31"}]')$q$, t, gen_random_uuid())) = '42501', 'dividiu com token errado');
  f := f || teste.v((select token_hash = sha256(uuid_send((p ->> 'token')::uuid)) from coleta.tarefas where id = t), 'o hash gravado não é o do token');
  f := f || teste.v(not exists (select 1 from coleta.tarefas x where to_jsonb(x)::text like '%' || (p ->> 'token') || '%')
                    and not exists (select 1 from coleta.chamadas x where to_jsonb(x)::text like '%' || (p ->> 'token') || '%'), 'o token ficou gravado às claras');
  f := f || teste.v(teste.cod('coleta_robo', $q$select coleta_interno.pegar('Robô Com Espaço', 1)$q$) = '22023', 'aceitou nome de robô fora do formato');
  f := f || teste.v(teste.cod('coleta_robo', $q$select coleta_interno.pegar('robo-x', 51)$q$) = '22023', 'aceitou pegar 51 de uma vez');
  perform teste.anota('a6', f);
exception when others then perform teste.anota('a6', 'erro: ' || sqlerrm); end $c$;

-- B. Nada pago sem o OK registrado

-- b2: a restrição da tabela: chamada com reserva só existe ligada a uma aprovação, e a aprovação tem de ser do mesmo estudo
do $c$ declare f text := ''; e bigint; e2 bigint; t bigint; a2 bigint; s text; begin perform teste.zera();
  e := teste.estudo(1, 3);
  e2 := teste.estudo(1, 3);
  select id into t from coleta.tarefas where estudo_id = e;
  select id into a2 from coleta.aprovacoes where estudo_id = e2;
  s := 'insert into coleta.chamadas (tarefa_id, estudo_id, aprovacao_id, pagina, fornecedor, operacao, mes, token_hash, reserva_usd, robo) values (%s, %s, %s, 1, ''alfa'', ''busca_noticias'', date_trunc(''month'', now())::date, ''\x00'', %s, ''robo-x'')';
  f := f || teste.v(teste.cod('postgres', format(s, t, e, 'null', '0.20')) = '23514', 'entrou chamada paga sem aprovação');
  f := f || teste.v(teste.cod('postgres', format(s, t, e, a2, '0.20')) = '23503', 'entrou chamada paga com a aprovação de outro estudo');
  f := f || teste.v(teste.cod('postgres', format(s, t, e, 'null', '0')) is null, 'a chamada de custo zero devia entrar sem aprovação');
  perform teste.anota('b2', f);
exception when others then perform teste.anota('b2', 'erro: ' || sqlerrm); end $c$;

-- b3: a aprovação vale para UMA estimativa. Estimativa nova, OK novo: nem o início nem a abertura de chamada passam com o OK antigo
do $c$ declare f text := ''; e bigint; j jsonb; p jsonb; c jsonb; s bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  perform teste.sou('pede@motim.cc');
  perform coleta.parar(e);
  perform coleta.planejar(e);
  j := coleta.iniciar(e);
  perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao', 'retomou com a aprovação da estimativa antiga: ' || j::text);
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'parado', 'o estudo não ficou parado');
  -- a mesma barreira dentro da abertura da chamada: o estudo já rodando e a estimativa vigente trocada por baixo
  perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega();
  insert into coleta.estimativas (estudo_id, numero, tarefas, tarefas_pagas, chamadas_max, custo_esperado_usd, custo_maximo_usd, precos, criada_por)
  values (e, 2, 1, 1, 12, 0.50, 2.40, '{"alfa/busca_noticias": 0.20}', '00000000-0000-4000-8000-000000000002') returning id into s;
  update coleta.estudos set estimativa_id = s where id = e;
  c := teste.abre(p);
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'sem_aprovacao', 'abriu chamada paga sem o OK da estimativa vigente: ' || c::text);
  f := f || teste.v(not exists (select 1 from coleta.chamadas), 'nasceu chamada sem OK');
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/sem_aprovacao', 'o estudo não parou com o motivo');
  f := f || teste.v((select situacao from coleta.tarefas where estudo_id = e) = 'pendente', 'a tarefa não voltou para a fila');
  perform teste.anota('b3', f);
exception when others then perform teste.anota('b3', 'erro: ' || sqlerrm); end $c$;

-- b5: o teto do estudo: com 0,40 aprovados, a terceira reserva de 0,20 é recusada, o estudo para e o motivo aparece
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; c jsonb; c2 jsonb; c3 jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(2, 3, 0.40);
  p1 := teste.pega(); c := teste.abre(p1);
  j := teste.fecha(p1, c, 'ok', 0.10, teste.itens(2), true);          -- custo real 0,10
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);                    -- em voo: reserva 0,20
  c3 := teste.abre(p1);                                                -- 0,10 + 0,20 + 0,20 > 0,40
  f := f || teste.v((c2 ->> 'ok')::boolean, 'a segunda chamada devia caber: ' || c2::text);
  f := f || teste.v(not (c3 ->> 'ok')::boolean and c3 ->> 'motivo' = 'teto_do_estudo', 'passou do teto do estudo: ' || c3::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 2, 'nasceu a chamada recusada');
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/teto_do_estudo', 'o estudo não parou com o motivo');
  f := f || teste.v((select (parada_detalhe ->> 'teto_usd')::numeric = 0.40 and (parada_detalhe ->> 'gasto_do_estudo_usd')::numeric = 0.30 from coleta.estudos where id = e),
                    'o detalhe da parada não traz os números');
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'parado' and detalhe ->> 'motivo' = 'teto_do_estudo' and robo = 'robo-1') = 1,
                    'a parada não ficou registrada com o robô');
  -- a chamada que já estava em voo ainda fecha
  j := teste.fecha(p2, c2, 'ok', 0.10, teste.itens(1), false);
  f := f || teste.v(j ->> 'desfecho' = 'lido', 'a chamada em voo não fechou depois da parada: ' || j::text);
  perform teste.anota('b5', f);
exception when others then perform teste.anota('b5', 'erro: ' || sqlerrm); end $c$;

-- b6: o preço mudou depois do OK, ou a operação foi desligada: recusa e para
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  update coleta.operacoes set reserva_usd = 0.30 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'preco_mudou', 'abriu com preço acima do aprovado: ' || c::text);
  f := f || teste.v((select parada_motivo from coleta.estudos where id = e) = 'preco_mudou', 'não parou por preço');
  perform teste.zera();
  e := teste.estudo(1, 3);
  update coleta.operacoes set reserva_usd = 0.15 where fornecedor = 'alfa' and operacao = 'busca_noticias';   -- mais barato: segue
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v((c ->> 'ok')::boolean and (c ->> 'reserva_usd')::numeric = 0.15, 'preço menor devia passar: ' || c::text);
  perform teste.zera();
  e := teste.estudo(1, 3);
  update coleta.operacoes set ativa = false where fornecedor = 'alfa' and operacao = 'busca_noticias';
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'operacao_desligada', 'abriu com a operação desligada: ' || c::text);
  f := f || teste.v(not exists (select 1 from coleta.chamadas), 'nasceu chamada com a operação desligada');
  perform teste.anota('b6', f);
exception when others then perform teste.anota('b6', 'erro: ' || sqlerrm); end $c$;

-- C. A trava do mês

-- c2: com o limite atingido a chamada é recusada, o estudo para, o motivo aparece para quem lê, e a retomada só passa quando couber
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  update coleta.config set limite_mensal_usd = 0.25;
  c := teste.abre(p);                                             -- 0,10 gasto + 0,20 de reserva > 0,25
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'limite_mensal', 'passou do limite do mês: ' || c::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 1, 'nasceu a chamada recusada');
  perform teste.sou('le@motim.cc');
  select * into r from coleta.listar_estudos() where id = e;
  f := f || teste.v(r.situacao = 'parado' and r.parada_motivo = 'limite_mensal' and (r.parada_detalhe ->> 'limite_usd')::numeric = 0.25
                    and (r.parada_detalhe ->> 'gasto_do_mes_usd')::numeric = 0.10, 'o leitor não vê o motivo da parada');
  f := f || teste.v((select count(*) from coleta.listar_eventos(e) where tipo = 'parado' and detalhe ->> 'motivo' = 'limite_mensal') = 1, 'o leitor não vê o evento');
  perform teste.dono();
  f := f || teste.v(teste.pega('robo-2') is null, 'a fila entregou tarefa de estudo parado');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal', 'retomou sem caber no mês: ' || j::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'recusado' and detalhe ->> 'motivo' = 'limite_mensal') = 1, 'a recusa da retomada não ficou registrada');
  update coleta.config set limite_mensal_usd = 150;
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean, 'não retomou com o limite de volta: ' || j::text);
  p := teste.pega('robo-2');
  f := f || teste.v((p ->> 'pagina')::int = 2, 'a retomada não continuou da página 2: ' || coalesce(p::text, 'nada'));
  perform teste.anota('c2', f);
exception when others then perform teste.anota('c2', 'erro: ' || sqlerrm); end $c$;

-- c3: custo real diferente do estimado: em voo conta a reserva; fechada conta o real; real acima da reserva vale e para o estudo
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v(teste.gasto() = 0.20, 'em voo devia contar a reserva (0,20): ' || teste.gasto());
  j := teste.fecha(p, c, 'ok', 0.05, teste.itens(2), true);
  f := f || teste.v(teste.gasto() = 0.05, 'fechada devia contar o custo real (0,05): ' || teste.gasto());
  c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.50, teste.itens(2, 'Outra'), true);
  f := f || teste.v(teste.gasto() = 0.55, 'o custo real acima da reserva devia valer inteiro (0,55): ' || teste.gasto());
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/custo_acima_da_reserva', 'não parou com o custo acima da reserva');
  f := f || teste.v((select (parada_detalhe ->> 'custo_usd')::numeric = 0.50 and (parada_detalhe ->> 'reserva_usd')::numeric = 0.20 from coleta.estudos where id = e),
                    'o detalhe não traz custo e reserva');
  perform teste.sou('le@motim.cc'); j := coleta.gasto_do_mes(); perform teste.dono();
  f := f || teste.v((j ->> 'gasto_usd')::numeric = 0.55 and (j ->> 'limite_usd')::numeric = 150 and (j ->> 'em_voo_usd')::numeric = 0, 'o gasto do mês à vista: ' || j::text);
  perform teste.anota('c3', f);
exception when others then perform teste.anota('c3', 'erro: ' || sqlerrm); end $c$;

-- c5: o mês é o de São Paulo, fixado na reserva; chamada de outro mês não conta no limite deste, mas conta no teto do estudo
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; a bigint; begin perform teste.zera();
  f := f || teste.v(coleta_interno.mes_de('2026-12-01 02:30+00') = '2026-11-01', 'a virada do mês não é a de São Paulo');
  f := f || teste.v(coleta_interno.mes_de('2026-12-01 03:00+00') = '2026-12-01', 'a meia-noite de São Paulo não abriu o mês');
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v((select mes from coleta.chamadas) = coleta_interno.mes_de(clock_timestamp()), 'a chamada não guardou o mês');
  update coleta.chamadas set mes = (mes - interval '1 month')::date;
  f := f || teste.v(teste.gasto() = 0, 'chamada do mês passado contou neste');
  select id into a from coleta.aprovacoes where estudo_id = e;
  f := f || teste.v(coleta_interno.gasto_da_aprovacao(a) = 0.20, 'o teto do estudo esqueceu o mês passado');
  perform teste.anota('c5', f);
exception when others then perform teste.anota('c5', 'erro: ' || sqlerrm); end $c$;

-- c6: limite zero desliga tudo o que é pago; o que custa zero roda sem aprovação e sem gasto
do $c$ declare f text := ''; e bigint; v bigint; j jsonb; begin perform teste.zera();
  update coleta.config set limite_mensal_usd = 0;
  e := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('aprova@motim.cc');
  j := coleta.aprovar(e, (select estimativa_id from coleta.listar_estudos() where id = e), 0.20);
  perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal', 'aprovou com limite zero: ' || j::text);
  perform teste.gratis();
  v := teste.estudo_gratis(1);
  j := teste.volta('robo-1', 'ok', 0, teste.itens(2));
  f := f || teste.v(j ->> 'desfecho' = 'lido', 'a busca de custo zero não rodou: ' || j::text);
  f := f || teste.v(teste.gasto() = 0 and (select count(*) from coleta.chamadas where aprovacao_id is null and reserva_usd = 0) = 1, 'a busca de custo zero gastou ou pediu aprovação');
  perform teste.anota('c6', f);
exception when others then perform teste.anota('c6', 'erro: ' || sqlerrm); end $c$;

-- c7: custo que não é número não entra (NaN é maior que qualquer número e furaria a soma)
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; s text; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  s := format('select coleta_interno.fechar_chamada(%s, %L, ''ok'', %%s, ''[]'', false)', c ->> 'chamada', p ->> 'token');
  f := f || teste.v(teste.cod('coleta_robo', format(s, '''NaN''')) = '22023', 'aceitou custo NaN');
  f := f || teste.v(teste.cod('coleta_robo', format(s, '-0.01')) = '22023', 'aceitou custo negativo');
  f := f || teste.v(teste.cod('coleta_robo', format(s, 'null')) = '22023', 'aceitou custo nulo');
  f := f || teste.v(teste.cod('coleta_robo', format(s, '100.01')) = '22023', 'aceitou custo acima de 100');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.fechar_chamada(%s, %L, ''talvez'', 0.10, ''[]'', false)', c ->> 'chamada', p ->> 'token')) = '22023', 'aceitou resultado inventado');
  f := f || teste.v((select situacao from coleta.chamadas) = 'aberta' and teste.gasto() = 0.20, 'a chamada não seguiu aberta com a reserva');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.chamadas set situacao = 'ok', custo_usd = 'NaN', fechada_em = now()$q$) = '23514', 'a tabela aceitou custo NaN');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.chamadas set reserva_usd = 'NaN'$q$) = '23514', 'a tabela aceitou reserva NaN');
  perform teste.anota('c7', f);
exception when others then perform teste.anota('c7', 'erro: ' || sqlerrm); end $c$;

-- c8: tarefa repetida não nasce, e pedido repetido não reserva duas vezes
do $c$ declare f text := ''; e bigint; j jsonb; p jsonb; c1 jsonb; c2 jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(2, 3, null, 'estimado');
  f := f || teste.v((select count(*) from coleta.tarefas) = 2, 'esperava 2 tarefas');
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e); perform teste.dono();
  f := f || teste.v((select count(*) from coleta.tarefas) = 2, 'planejar de novo duplicou tarefa');
  f := f || teste.v((j ->> 'chamadas_max')::int = 24 and (j ->> 'custo_maximo_usd')::numeric = 4.80 and (j ->> 'custo_esperado_usd')::numeric = 1.00,
                    'a conta da estimativa: ' || j::text);
  f := f || teste.v(teste.cod('postgres', format($q$insert into coleta.tarefas (estudo_id, chave, fornecedor, operacao, consulta_id, paginas_max) select estudo_id, chave, fornecedor, operacao, consulta_id, paginas_max from coleta.tarefas where estudo_id = %s limit 1$q$, e)) = '23505',
                    'a tabela aceitou tarefa de chave repetida');
  perform teste.sou('aprova@motim.cc'); perform coleta.aprovar(e, (j ->> 'estimativa')::bigint, 4.80);
  perform teste.sou('pede@motim.cc'); perform coleta.iniciar(e); perform teste.dono();
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  c1 := teste.abre(p);
  c2 := teste.abre(p);                                            -- a resposta se perdeu no caminho e o robô pediu de novo
  f := f || teste.v((c1 ->> 'nova')::boolean and not (c2 ->> 'nova')::boolean and c1 ->> 'chamada' = c2 ->> 'chamada', 'o pedido repetido abriu outra chamada: ' || c2::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 1 and teste.gasto() = 0.20, 'o pedido repetido reservou duas vezes');
  f := f || teste.v(teste.cod('postgres', $q$insert into coleta.chamadas (tarefa_id, estudo_id, aprovacao_id, pagina, fornecedor, operacao, mes, token_hash, reserva_usd, robo) select tarefa_id, estudo_id, aprovacao_id, pagina, fornecedor, operacao, mes, token_hash, reserva_usd, robo from coleta.chamadas$q$) = '23505',
                    'a tabela aceitou duas chamadas em voo para a mesma página');
  perform teste.anota('c8', f);
exception when others then perform teste.anota('c8', 'erro: ' || sqlerrm); end $c$;

-- D. Retomar sem repetir busca paga

-- d1: página fechada não se refaz: o robô some depois da página 1 e quem retoma começa na página 2
do $c$ declare f text := ''; e bigint; p jsonb; p2 jsonb; c jsonb; j jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega('robo-1'); t := (p ->> 'tarefa')::bigint;
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(3), true);
  perform teste.vence(t);
  p2 := teste.pega('robo-2');
  f := f || teste.v((p2 ->> 'tarefa')::bigint = t and (p2 ->> 'pagina')::int = 2, 'quem retomou não começou na página 2: ' || coalesce(p2::text, 'nada'));
  c := teste.abre(p2); j := teste.fecha(p2, c, 'ok', 0.10, teste.itens(2, 'Outra'), false);
  f := f || teste.v((select count(*) from coleta.chamadas where tarefa_id = t and pagina = 1) = 1, 'a página 1 foi pedida de novo');
  f := f || teste.v(teste.gasto() = 0.20 and (select achados from coleta.tarefas where id = t) = 5, 'gasto ou contagem depois da retomada');
  f := f || teste.v((select entregas from coleta.tarefas where id = t) = 2, 'a tarefa devia ter 2 entregas');
  perform teste.anota('d1', f);
exception when others then perform teste.anota('d1', 'erro: ' || sqlerrm); end $c$;

-- d2: o robô some entre a reserva e a gravação. A chamada fica 'perdida', com o custo presumido pela reserva; quem retoma
--     paga de novo essa página (é o que não dá para garantir com fornecedor que responde na hora). A resposta atrasada, se
--     chegar, corrige o custo e guarda as matérias, sem mexer na tarefa
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; t bigint; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); t := (p1 ->> 'tarefa')::bigint;
  c1 := teste.abre(p1);
  perform teste.vence(t);                                         -- o robô 1 sumiu
  p2 := teste.pega('robo-2');
  c2 := teste.abre(p2);
  select * into r from coleta.chamadas where id = (c1 ->> 'chamada')::bigint;
  f := f || teste.v(r.situacao = 'perdida' and r.custo_usd = 0.20 and r.custo_presumido, 'a chamada sem resposta não ficou perdida com o custo presumido');
  f := f || teste.v((c2 ->> 'nova')::boolean and c2 ->> 'chamada' <> c1 ->> 'chamada', 'quem retomou não abriu chamada nova: ' || c2::text);
  f := f || teste.v((select perdidas from coleta.tarefas where id = t) = 1, 'a perda não foi contada');
  f := f || teste.v(teste.gasto() = 0.40, 'a perdida devia seguir contando no mês (0,40): ' || teste.gasto());
  perform teste.sou('le@motim.cc'); j := coleta.gasto_do_mes(); perform teste.dono();
  f := f || teste.v((j ->> 'presumido_usd')::numeric = 0.20, 'o gasto presumido não aparece: ' || j::text);
  -- a resposta do robô 1 chega atrasada
  j := teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v(j ->> 'efeito' = 'so_registro' and (j ->> 'tardia')::boolean, 'o fechamento atrasado não foi só registro: ' || j::text);
  select * into r from coleta.chamadas where id = (c1 ->> 'chamada')::bigint;
  f := f || teste.v(r.situacao = 'ok' and r.custo_usd = 0.10 and not r.custo_presumido and r.tardia, 'a chamada atrasada não ficou com o custo real');
  f := f || teste.v((select count(*) from coleta.achados) = 2, 'as matérias da resposta atrasada não foram guardadas');
  f := f || teste.v((select pagina = 1 and situacao = 'em_andamento' and robo = 'robo-2' from coleta.tarefas where id = t), 'a resposta atrasada mexeu na tarefa');
  f := f || teste.v(teste.gasto() = 0.30, 'o custo real da atrasada devia corrigir o mês (0,30): ' || teste.gasto());
  j := teste.fecha(p2, c2, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v((select count(*) from coleta.achados) = 2 and teste.gasto() = 0.20 and (select pagina from coleta.tarefas where id = t) = 2,
                    'depois das duas respostas: matérias, gasto ou página');
  perform teste.anota('d2', f);
exception when others then perform teste.anota('d2', 'erro: ' || sqlerrm); end $c$;

-- d3: o limite da perda: com perdidas_max = 2, a mesma página é paga no máximo 3 vezes; depois a tarefa vira falha (nunca zero)
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  for i in 1 .. 3 loop
    p := teste.pega('robo-' || i); t := (p ->> 'tarefa')::bigint;
    c := teste.abre(p);
    f := f || teste.v((c ->> 'ok')::boolean, 'a abertura ' || i || ' devia passar: ' || c::text);
    perform teste.vence(t);
  end loop;
  p := teste.pega('robo-4');
  c := teste.abre(p);
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'tarefa_falhou', 'a quarta abertura devia encerrar a tarefa: ' || c::text);
  f := f || teste.v((select count(*) from coleta.chamadas where tarefa_id = t) = 3 and (select count(*) from coleta.chamadas where situacao = 'perdida') = 3,
                    'esperava 3 chamadas, todas perdidas');
  f := f || teste.v(teste.gasto() = 0.60, 'o gasto presumido devia ser 0,60: ' || teste.gasto());
  f := f || teste.v((select desfecho = 'falhou' and achados is null and motivo like '3 chamadas sem resposta%' from coleta.tarefas where id = t), 'a tarefa não virou falha com o motivo');
  perform teste.anota('d3', f);
exception when others then perform teste.anota('d3', 'erro: ' || sqlerrm); end $c$;

-- d4: depois da reentrega, o token antigo não abre, não devolve, não divide e não fecha chamada do robô novo
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; c2 jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); t := (p1 ->> 'tarefa')::bigint;
  perform teste.vence(t);
  p2 := teste.pega('robo-2');
  f := f || teste.v(p1 ->> 'token' <> p2 ->> 'token', 'a reentrega não trocou o token');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.abrir_chamada(%s, %L, 1)', t, p1 ->> 'token')) = '42501', 'o token antigo abriu chamada');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.devolver(%s, %L, 0)', t, p1 ->> 'token')) = '42501', 'o token antigo devolveu a tarefa');
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.dividir_tarefa(%s, %L, '[{"de":"2026-01-01","ate":"2026-06-30"},{"de":"2026-07-01","ate":"2026-12-31"}]')$q$, t, p1 ->> 'token')) = '42501', 'o token antigo dividiu a tarefa');
  c2 := teste.abre(p2);
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.fechar_chamada(%s, %L, 'ok', 0.10, '[]', false)$q$, c2 ->> 'chamada', p1 ->> 'token')) = '42501', 'o token antigo fechou a chamada do robô novo');
  f := f || teste.v(not exists (select 1 from coleta.chamadas where situacao <> 'aberta') and (select count(*) from coleta.chamadas) = 1, 'sobrou efeito do token antigo');
  perform teste.anota('d4', f);
exception when others then perform teste.anota('d4', 'erro: ' || sqlerrm); end $c$;

-- d5: fornecedor por tarefa (beta): depois de registrado o id do pedido, quem retoma busca a resposta pelo id e NÃO paga de novo.
--     Uma chamada cobre 3 páginas (unidades). O custo que o fornecedor informa no envio já conta
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; t bigint; ok boolean; begin perform teste.zera();
  update coleta.config set fornecedor_de_busca = 'beta';
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); t := (p1 ->> 'tarefa')::bigint;
  f := f || teste.v(p1 ->> 'fornecedor' = 'beta' and p1 ->> 'modo' = 'por_tarefa', 'a tarefa não saiu para o beta: ' || p1::text);
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.abrir_chamada(%s, %L, 4)', t, p1 ->> 'token')) = '22023', 'abriu 4 páginas numa tarefa de 3');
  c1 := teste.abre(p1, 3);
  f := f || teste.v((c1 ->> 'reserva_usd')::numeric = 0.36, 'a reserva devia ser 3 x 0,12: ' || c1::text);
  perform teste.papel('coleta_robo');
  ok := coleta_interno.registrar_envio((c1 ->> 'chamada')::bigint, (p1 ->> 'token')::uuid, 'ext-1', 0.18);
  f := f || teste.v(ok, 'não registrou o envio');
  ok := coleta_interno.registrar_envio((c1 ->> 'chamada')::bigint, (p1 ->> 'token')::uuid, 'ext-1', 0.18);
  f := f || teste.v(not ok, 'registrar o mesmo envio de novo devia devolver falso');
  perform teste.dono();
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.registrar_envio(%s, %L, 'ext-2')$q$, c1 ->> 'chamada', p1 ->> 'token')) = '55000', 'trocou o id do pedido');
  f := f || teste.v(teste.gasto() = 0.36, 'enviada devia contar a reserva (0,36): ' || teste.gasto());
  perform teste.vence(t);                                         -- o robô 1 sumiu depois de enviar
  p2 := teste.pega('robo-2');
  c2 := teste.abre(p2, 3);
  f := f || teste.v((c2 ->> 'ok')::boolean and not (c2 ->> 'nova')::boolean and c2 ->> 'chamada' = c1 ->> 'chamada' and c2 ->> 'id_externo' = 'ext-1',
                    'quem retomou não recebeu a mesma chamada com o id: ' || c2::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 1 and teste.gasto() = 0.36 and (select perdidas from coleta.tarefas where id = t) = 0,
                    'a retomada reservou de novo ou contou perda');
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.fechar_chamada(%s, %L, 'ok', 0.18, '[]', false)$q$, c1 ->> 'chamada', p1 ->> 'token')) = '42501', 'o robô antigo fechou a chamada retomada');
  j := teste.fecha(p2, c2, 'ok', 0.18, teste.itens(5), false);
  f := f || teste.v(j ->> 'desfecho' = 'lido' and teste.gasto() = 0.18 and (select achados from coleta.tarefas where id = t) = 5, 'o fechamento da retomada: ' || j::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 1, 'o estudo inteiro devia ter uma chamada só');
  -- o custo informado no envio acima da reserva já conta enquanto a resposta não chega
  perform teste.zera();
  update coleta.config set fornecedor_de_busca = 'beta';
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1, 3);
  perform teste.papel('coleta_robo');
  perform coleta_interno.registrar_envio((c1 ->> 'chamada')::bigint, (p1 ->> 'token')::uuid, 'ext-3', 0.50);
  perform teste.dono();
  f := f || teste.v(teste.gasto() = 0.50, 'o custo informado no envio (0,50) devia contar: ' || teste.gasto());
  perform teste.anota('d5', f);
exception when others then perform teste.anota('d5', 'erro: ' || sqlerrm); end $c$;

-- d6: fechar a mesma chamada duas vezes não muda nada: nem custo, nem resultado, nem página
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(3), true);
  j := teste.fecha(p, c, 'falhou', 0.50, '[]', false, '{"erro": "segunda vez"}');
  f := f || teste.v((j ->> 'repetida')::boolean, 'o segundo fechamento não foi reconhecido como repetido: ' || j::text);
  select * into r from coleta.chamadas;
  f := f || teste.v(r.situacao = 'ok' and r.custo_usd = 0.10 and r.erro is null, 'o segundo fechamento reescreveu a chamada');
  f := f || teste.v((select pagina = 2 and falhas = 0 and situacao = 'em_andamento' from coleta.tarefas) and (select count(*) from coleta.achados) = 3
                    and (select situacao from coleta.estudos where id = e) = 'rodando', 'o segundo fechamento mexeu na tarefa ou no estudo');
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(3), true);
  f := f || teste.v((select pagina from coleta.tarefas) = 2 and (select count(*) from coleta.achado_ocorrencias) = 3, 'o terceiro fechamento avançou a página ou repetiu ocorrência');
  perform teste.anota('d6', f);
exception when others then perform teste.anota('d6', 'erro: ' || sqlerrm); end $c$;

-- d7: devolver a tarefa (resposta ainda não pronta, pausa pedida pelo site) não conta falha e respeita a espera
do $c$ declare f text := ''; e bigint; p jsonb; p2 jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  perform teste.papel('coleta_robo'); perform coleta_interno.devolver(t, (p ->> 'token')::uuid, 60); perform teste.dono();
  f := f || teste.v((select situacao = 'pendente' and falhas = 0 and token_hash is null and nao_antes_de > clock_timestamp() + interval '50 seconds' from coleta.tarefas where id = t),
                    'a tarefa devolvida não voltou à fila com a espera');
  f := f || teste.v(teste.pega('robo-2') is null, 'a fila entregou antes da espera');
  perform teste.sem_espera();
  p2 := teste.pega('robo-2');
  f := f || teste.v((p2 ->> 'tarefa')::bigint = t, 'a fila não entregou depois da espera');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.devolver(%s, %L, -1)', t, p2 ->> 'token')) = '22023', 'aceitou espera negativa');
  perform teste.anota('d7', f);
exception when others then perform teste.anota('d7', 'erro: ' || sqlerrm); end $c$;

-- E. Estados que não se misturam

-- e1: falha nunca vira zero matérias. Quatro falhas (tentativas_max) encerram a tarefa como falha, sem contagem; o resultado da marca vem nulo
do $c$ declare f text := ''; e bigint; j jsonb; t bigint; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  select id into t from coleta.tarefas;
  for i in 1 .. 4 loop
    j := teste.volta('robo-' || i, 'falhou', 0, '[]', false, '{"erro": "tempo esgotado", "http": 504}');
    if i = 1 then
      f := f || teste.v(j ->> 'efeito' = 'tentar_de_novo' and (select situacao = 'pendente' and falhas = 1 and nao_antes_de > clock_timestamp() from coleta.tarefas where id = t),
                        'a primeira falha não devolveu a tarefa com espera: ' || j::text);
      f := f || teste.v(teste.pega('robo-x') is null, 'a fila entregou antes da espera da falha');
    end if;
    perform teste.sem_espera();
  end loop;
  f := f || teste.v(j ->> 'desfecho' = 'falhou', 'a quarta falha não encerrou: ' || j::text);
  f := f || teste.v((select desfecho = 'falhou' and achados is null and motivo = 'tempo esgotado' from coleta.tarefas where id = t), 'a tarefa falha ficou com contagem');
  f := f || teste.v((select count(*) from coleta.chamadas where situacao = 'falhou' and http = 504 and custo_usd = 0 and itens is null) = 4, 'as 4 chamadas falhas');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias is null and not r.completo and r.falhas = 1 and r.materias_parciais = 0, 'o resultado mostrou zero matérias em vez de falha');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 1; perform teste.dono();
  f := f || teste.v(r.materias is null and not r.completo and r.tarefas = 0, 'marca sem consulta apareceu com zero matérias');
  perform teste.anota('e1', f);
exception when others then perform teste.anota('e1', 'erro: ' || sqlerrm); end $c$;

-- e2: página vazia é suspeita: repete até 3 vezes (vazias_max). Vazia nas 4, o vazio é confirmado e a contagem é zero de verdade
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; t bigint; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  for i in 1 .. 4 loop
    c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[]');
    if i < 4 then f := f || teste.v(j ->> 'efeito' = 'repetir' and (j ->> 'vazias')::int = i, 'a vazia ' || i || ' devia mandar repetir: ' || j::text); end if;
  end loop;
  f := f || teste.v(j ->> 'desfecho' = 'vazio_confirmado', 'a quarta vazia não confirmou: ' || j::text);
  f := f || teste.v((select count(*) from coleta.chamadas where situacao = 'vazia' and pagina = 1 and itens = 0) = 4, 'esperava 4 chamadas vazias na página 1');
  f := f || teste.v((select desfecho = 'vazio_confirmado' and achados = 0 and motivo = 'página 1 vazia em 4 pedidos' from coleta.tarefas where id = t), 'a tarefa não ficou vazia confirmada com zero');
  f := f || teste.v(teste.gasto() = 0.40, 'vazia é cobrada: o gasto devia ser 0,40');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias = 0 and r.completo, 'o resultado do vazio confirmado devia ser zero e completo');
  perform teste.anota('e2', f);
exception when others then perform teste.anota('e2', 'erro: ' || sqlerrm); end $c$;

-- e3: a vazia que trouxe resultado quando repetida (25% na prova): a tarefa segue e termina lida; vazia depois de página com matéria não zera nada
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[]');
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v(j ->> 'efeito' = 'continua' and (select pagina = 2 and vazias = 0 from coleta.tarefas where id = t), 'a repetição com resultado não seguiu para a página 2: ' || j::text);
  for i in 1 .. 4 loop c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[]'); end loop;
  f := f || teste.v(j ->> 'desfecho' = 'lido' and (select desfecho = 'lido' and achados = 2 from coleta.tarefas where id = t), 'vazia depois de página com matéria não terminou lida com 2: ' || j::text);
  perform teste.anota('e3', f);
exception when others then perform teste.anota('e3', 'erro: ' || sqlerrm); end $c$;

-- e4: sem repetição (vazias_max = 0) o vazio fica como suspeito, sem contagem, e o resultado não mostra zero
do $c$ declare f text := ''; e bigint; j jsonb; r record; begin perform teste.zera();
  update coleta.config set vazias_max = 0;
  e := teste.estudo(1, 3);
  j := teste.volta('robo-1', 'ok', 0.10, '[]');
  f := f || teste.v(j ->> 'desfecho' = 'vazio_suspeito' and (select desfecho = 'vazio_suspeito' and achados is null from coleta.tarefas), 'o vazio sem repetição não ficou suspeito: ' || j::text);
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias is null and not r.completo and r.suspeitas = 1, 'o vazio suspeito apareceu como zero');
  perform teste.anota('e4', f);
exception when others then perform teste.anota('e4', 'erro: ' || sqlerrm); end $c$;

-- e5: o veículo recusou: desfecho próprio, sem repetição e sem contagem
do $c$ declare f text := ''; e bigint; j jsonb; r record; begin perform teste.zera();
  e := teste.estudo(1, 3);
  j := teste.volta('robo-1', 'recusada', 0, '[]', false, '{"erro": "403 do veículo", "http": 403}');
  f := f || teste.v(j ->> 'desfecho' = 'recusado' and (select desfecho = 'recusado' and achados is null and motivo = '403 do veículo' from coleta.tarefas), 'a recusa: ' || j::text);
  f := f || teste.v((select count(*) from coleta.chamadas where situacao = 'recusada') = 1 and (select count(*) from coleta.chamadas) = 1, 'a recusa foi repetida');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias is null and r.recusadas = 1, 'a recusa apareceu como zero');
  perform teste.anota('e5', f);
exception when others then perform teste.anota('e5', 'erro: ' || sqlerrm); end $c$;

-- e6: as restrições da tabela seguram os estados mesmo contra o dono
do $c$ declare f text := ''; e bigint; s text; begin perform teste.zera();
  e := teste.estudo(1, 3);
  s := 'update coleta.tarefas set situacao = ''encerrada'', encerrada_em = now(), ';
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'falhou', achados = 0$q$) = '23514', 'falha com contagem zero');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'recusado', achados = 0$q$) = '23514', 'recusa com contagem zero');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'vazio_suspeito', achados = 0$q$) = '23514', 'vazio suspeito com contagem zero');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'vazio_confirmado', achados = 3$q$) = '23514', 'vazio confirmado com 3 matérias');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'lido'$q$) = '23514', 'lido sem contagem');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'inventado'$q$) = '23514', 'desfecho inventado');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.tarefas set situacao = 'encerrada', encerrada_em = now()$q$) = '23514', 'encerrada sem desfecho');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.tarefas set situacao = 'em_andamento'$q$) = '23514', 'em andamento sem token');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.estudos set situacao = 'parado'$q$) = '23514', 'estudo parado sem motivo');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.estudos set parada_motivo = 'pedido'$q$) = '23514', 'estudo rodando com motivo de parada');
  f := f || teste.v(teste.cod('postgres', s || $q$desfecho = 'lido', achados = 2$q$) is null, 'lido com contagem devia passar');
  perform teste.anota('e6', f);
exception when others then perform teste.anota('e6', 'erro: ' || sqlerrm); end $c$;

-- e7: leitura que bateu no limite de páginas termina lida, marcada como cortada (houve corte sem erro na prova)
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega();
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(3), true);
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2, 'Outra'), true);
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1, 'Mais'), true);
  f := f || teste.v(j ->> 'desfecho' = 'lido' and (select desfecho = 'lido' and cortada and achados = 6 from coleta.tarefas), 'a leitura cortada: ' || j::text);
  perform teste.sou('le@motim.cc'); j := coleta.fechamento(e); perform teste.dono();
  f := f || teste.v((j ->> 'lidos_cortados')::int = 1 and (j ->> 'fecha')::boolean, 'o fechamento não mostra a leitura cortada: ' || j::text);
  perform teste.anota('e7', f);
exception when others then perform teste.anota('e7', 'erro: ' || sqlerrm); end $c$;

-- e8: dividir a janela: a mãe encerra como dividida, as filhas entram na fila, a soma fecha, e depois do nível 3 não divide mais
do $c$ declare f text := ''; e bigint; p jsonb; t bigint; n int; j jsonb; r record;
  filhas text := '[{"de":"2026-01-01","ate":"2026-06-30"},{"de":"2026-07-01","ate":"2026-12-31"}]';
begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  perform teste.papel('coleta_robo'); n := coleta_interno.dividir_tarefa(t, (p ->> 'token')::uuid, filhas::jsonb); perform teste.dono();
  f := f || teste.v(n = 2 and (select desfecho = 'dividida' and achados is null from coleta.tarefas where id = t), 'a mãe não ficou dividida');
  f := f || teste.v((select count(*) from coleta.tarefas where mae_id = t and nivel = 1 and situacao = 'pendente' and parametros ->> 'de' in ('2026-01-01', '2026-07-01')) = 2, 'as filhas');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'rodando', 'o estudo concluiu com filhas pendentes');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; j := coleta.fechamento(e); perform teste.dono();
  f := f || teste.v(r.tarefas = 2 and r.pendentes = 2 and r.materias is null, 'o resultado conta a mãe dividida');
  f := f || teste.v((j ->> 'total')::int = 3 and (j ->> 'divididas')::int = 1 and (j ->> 'pendentes')::int = 2 and not (j ->> 'fecha')::boolean, 'o fechamento com a divisão: ' || j::text);
  update coleta.tarefas set nivel = 3 where mae_id = t;
  p := teste.pega();
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.dividir_tarefa(%s, %L, %L)', p ->> 'tarefa', p ->> 'token', filhas)) = '55000', 'dividiu além do nível 3');
  perform teste.anota('e8', f);
exception when others then perform teste.anota('e8', 'erro: ' || sqlerrm); end $c$;

-- G. Fornecedor trocável e matéria sem endereço

-- g1: trocar de fornecedor é dado, não esquema: alfa (responde na hora), beta (por tarefa) e um terceiro cadastrado agora convivem
do $c$ declare f text := ''; a bigint; b bigint; g bigint; j jsonb; n1 int; n2 int; begin perform teste.zera();
  select count(*) into n1 from information_schema.columns where table_schema = 'coleta';
  a := teste.estudo(1, 1);
  update coleta.config set fornecedor_de_busca = 'beta';
  b := teste.estudo(1, 1);
  insert into coleta.operacoes (fornecedor, operacao, modo, preco_usd, reserva_usd) values ('gama', 'busca_noticias', 'na_hora', 0.05, 0.05);
  update coleta.config set fornecedor_de_busca = 'gama';
  g := teste.estudo(1, 1);
  select count(*) into n2 from information_schema.columns where table_schema = 'coleta';
  f := f || teste.v(n1 = n2, 'o esquema mudou');
  f := f || teste.v((select string_agg(fornecedor, ',' order by estudo_id) from coleta.tarefas) = 'alfa,beta,gama', 'cada estudo devia ficar com o fornecedor da hora do pedido');
  for i in 1 .. 3 loop j := teste.volta('robo-1', 'ok', 0.05, teste.itens(2)); end loop;
  f := f || teste.v((select count(*) from coleta.estudos where situacao = 'concluido') = 3, 'os três estudos deviam concluir');
  f := f || teste.v((select string_agg(fornecedor || ':' || reserva_usd, ',' order by id) from coleta.chamadas) = 'alfa:0.200000,beta:0.120000,gama:0.050000', 'as reservas por fornecedor');
  perform teste.anota('g1', f);
exception when others then perform teste.anota('g1', 'erro: ' || sqlerrm); end $c$;

-- g2: matéria sem endereço entra como "link a completar"; o endereço do buscador nunca entra no lugar do link
do $c$ declare f text := ''; e bigint; j jsonb; r record; begin perform teste.zera();
  e := teste.estudo(1, 1);
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Sem link nenhum"},
    {"veiculo": "Jornal B", "titulo": "Link cifrado do buscador", "url": "https://www.google.com/goto?url=CAESabc"},
    {"veiculo": "Jornal C", "titulo": "Outro link do buscador", "url": "https://news.google.com/url?q=abc"},
    {"veiculo": "Jornal D", "titulo": "Endereço que não é http", "url": "javascript:alert(1)"},
    {"veiculo": "Jornal E", "titulo": "Com link", "url": "https://jornale.example/materia?utm_source=x", "publicado_em": "2026-03-05", "data_texto": "há 2 dias"}]');
  f := f || teste.v((select count(*) from coleta.achados) = 5 and (select count(*) from coleta.achados where url is null and url_canonica is null) = 4, 'esperava 5 matérias, 4 sem link: ' || j::text);
  f := f || teste.v((select url = 'https://jornale.example/materia?utm_source=x' and url_canonica = 'https://jornale.example/materia' and publicado_em = '2026-03-05' and data_texto = 'há 2 dias'
                       from coleta.achados where veiculo = 'Jornal E'), 'a matéria com link');
  f := f || teste.v((select desfecho = 'lido' and achados = 5 from coleta.tarefas), 'a tarefa devia contar as 5');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) where marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias = 5 and r.sem_link = 4, 'o resultado não mostra as sem link');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.achados set url = 'https://www.google.com/goto?url=x', url_canonica = 'x' where veiculo = 'Jornal A'$q$) = '23514', 'a tabela aceitou o endereço do buscador');
  f := f || teste.v(teste.cod('postgres', $q$update coleta.achados set url = 'https://jornala.example/m' where veiculo = 'Jornal A'$q$) = '23514', 'a tabela aceitou link sem a forma canônica');
  perform teste.anota('g2', f);
exception when others then perform teste.anota('g2', 'erro: ' || sqlerrm); end $c$;

-- g3: o endereço pode chegar depois: a mesma matéria (mesmo veículo e título, com outra caixa e sem acento) vira uma só e ganha o link
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega();
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[{"veiculo": "Jornal Água", "titulo": "Título  da Matéria!"}]', true);
  f := f || teste.v((select count(*) from coleta.achados where url is null) = 1, 'a matéria sem link');
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[{"veiculo": "JORNAL AGUA", "titulo": "titulo da materia", "url": "https://jornalagua.example/m1"}]', true);
  f := f || teste.v((select count(*) from coleta.achados) = 1 and (select url from coleta.achados) = 'https://jornalagua.example/m1', 'o link que chegou depois não foi para a mesma matéria');
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[{"veiculo": "Jornal Água", "titulo": "Título da matéria"}]', false);
  f := f || teste.v((select count(*) from coleta.achados) = 1 and (select count(*) from coleta.achado_ocorrencias) = 3 and (select achados from coleta.tarefas) = 1,
                    'a matéria que voltou sem link virou outra');
  f := f || teste.v((select veiculo = 'Jornal Água' and titulo = 'Título  da Matéria!' from coleta.achados), 'o primeiro título foi trocado');
  perform teste.anota('g3', f);
exception when others then perform teste.anota('g3', 'erro: ' || sqlerrm); end $c$;

-- g4: a mesma matéria achada por duas marcas é uma matéria só, ligada às duas
do $c$ declare f text := ''; e bigint; j jsonb; r0 record; r1 record; m smallint[]; begin perform teste.zera();
  e := teste.duas_marcas();
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "As duas marcas juntas", "url": "https://jornala.example/m1?utm_source=a"},
                                           {"veiculo": "Jornal B", "titulo": "Só a Alfa", "url": "https://jornalb.example/m2"}]');
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "As duas marcas juntas (atualizada)", "url": "http://www.jornala.example/m1/"}]');
  f := f || teste.v((select count(*) from coleta.achados) = 2 and (select count(*) from coleta.achado_ocorrencias) = 3, 'esperava 2 matérias e 3 ocorrências');
  perform teste.sou('le@motim.cc');
  select * into r0 from coleta.resultado(e) where marca_ordem = 0;
  select * into r1 from coleta.resultado(e) where marca_ordem = 1;
  select marcas into m from coleta.listar_achados(e) where titulo = 'As duas marcas juntas';
  perform teste.dono();
  f := f || teste.v(r0.materias = 2 and r0.completo and r1.materias = 1 and r1.completo, 'as contagens por marca: ' || to_jsonb(r0)::text || to_jsonb(r1)::text);
  f := f || teste.v(m = '{0,1}', 'a matéria comum não ficou ligada às duas marcas: ' || coalesce(m::text, 'nulo'));
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'concluido', 'o estudo não concluiu');
  perform teste.anota('g4', f);
exception when others then perform teste.anota('g4', 'erro: ' || sqlerrm); end $c$;

-- g5: guarda só título, veículo, data, link e resumo próprio; a resposta crua do fornecedor só entra se a configuração mandar (MOT-532)
do $c$ declare f text := ''; e bigint; j jsonb; s text; begin perform teste.zera();
  select string_agg(column_name, ',' order by ordinal_position) into s from information_schema.columns where table_schema = 'coleta' and table_name = 'achados';
  f := f || teste.v(s = 'id,estudo_id,veiculo,titulo,publicado_em,data_texto,url,url_canonica,impressao,resumo,conferida_a_mao,fora_da_janela,primeira_chamada,visto_em', 'as colunas de achados: ' || s);
  e := teste.estudo(2, 1);
  j := teste.volta('robo-1', 'ok', 0.10, teste.itens(1), false, '{"crua": {"organic": [{"snippet": "trecho do buscador"}]}}');
  f := f || teste.v((select resposta_crua is null from coleta.chamadas where id = (j ->> 'chamada')::bigint), 'guardou a resposta crua sem a configuração mandar');
  update coleta.config set guardar_resposta_crua = true;
  j := teste.volta('robo-1', 'ok', 0.10, teste.itens(1), false, '{"crua": {"organic": [{"snippet": "trecho do buscador"}]}}');
  f := f || teste.v((select resposta_crua -> 'organic' -> 0 ->> 'snippet' = 'trecho do buscador' from coleta.chamadas where id = (j ->> 'chamada')::bigint), 'não guardou a resposta crua com a configuração ligada');
  f := f || teste.v(teste.cod('postgres', format('update coleta.achados set resumo = repeat(%L, 601)', 'x')) = '23514', 'aceitou resumo de mais de 600 caracteres');
  perform teste.anota('g5', f);
exception when others then perform teste.anota('g5', 'erro: ' || sqlerrm); end $c$;

-- g6: item sem veículo ou sem título é erro do robô: nada é gravado e a chamada segue aberta
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1);
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.fechar_chamada(%s, %L, 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Boa"}, {"veiculo": "Jornal B", "titulo": " "}]', false)$q$, c ->> 'chamada', p ->> 'token')) = '22023',
                    'aceitou item sem título');
  f := f || teste.v(teste.cod('coleta_robo', format($q$select coleta_interno.fechar_chamada(%s, %L, 'ok', 0.10, '{"veiculo": "Jornal A"}', false)$q$, c ->> 'chamada', p ->> 'token')) = '22023',
                    'aceitou itens que não são lista');
  f := f || teste.v(not exists (select 1 from coleta.achados) and (select situacao from coleta.chamadas) = 'aberta', 'sobrou gravação do fechamento recusado');
  perform teste.anota('g6', f);
exception when others then perform teste.anota('g6', 'erro: ' || sqlerrm); end $c$;

-- H e I. O ciclo do estudo e os casos de borda

-- h1: transições que não existem são recusadas; cancelar encerra as tarefas, e a chamada que estava em voo ainda grava o custo real
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Rascunho', '2026-01-01', '2026-12-31', '["Marca Alfa"]',
                           '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]');
  perform teste.dono();
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', e)) = '55000', 'iniciou um rascunho');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, 1, 0.10)', e)) = '55000', 'aprovou um rascunho');
  f := f || teste.v(teste.cod('pede@motim.cc', 'select coleta.iniciar(999)') = '22023', 'iniciou estudo que não existe');
  e := teste.estudo(1, 3);
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) = '55000', 'planejou estudo rodando');
  p := teste.pega(); c := teste.abre(p);
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(e); perform teste.dono();
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'cancelado' and (select desfecho = 'cancelada' and achados is null from coleta.tarefas where estudo_id = e), 'o cancelamento');
  f := f || teste.v(teste.pega('robo-2') is null, 'a fila entregou tarefa de estudo cancelado');
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v(j ->> 'efeito' = 'so_registro' and (select custo_usd = 0.10 and situacao = 'ok' from coleta.chamadas where id = (c ->> 'chamada')::bigint)
                    and (select count(*) from coleta.achados where estudo_id = e) = 2, 'a chamada em voo não gravou o custo real depois do cancelamento: ' || j::text);
  f := f || teste.v((select desfecho from coleta.tarefas where estudo_id = e) = 'cancelada', 'o fechamento atrasado reabriu a tarefa cancelada');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.cancelar(%s)', e)) = '55000', 'cancelou duas vezes');
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.iniciar(%s)', e)) = '55000', 'iniciou estudo cancelado');
  perform teste.anota('h1', f);
exception when others then perform teste.anota('h1', 'erro: ' || sqlerrm); end $c$;

-- i1: a última tarefa fecha com o estudo parado e o estudo conclui (não fica "rodando" para sempre); estudo sem consulta não
--     vira plano
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1);
  p := teste.pega(); c := teste.abre(p);
  perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono();
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), false);
  f := f || teste.v((select situacao = 'concluido' and parada_motivo is null from coleta.estudos where id = e),
                    'a última tarefa fechou com o estudo parado e ele não concluiu: ' || (select situacao from coleta.estudos where id = e));
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'concluido') = 1, 'faltou o evento de conclusão');
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Sem consulta', '2026-01-01', '2026-12-31', '["Marca Alfa"]');
  perform teste.dono();
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.planejar(%s)', e)) = '22023', 'planejou estudo por nome sem consulta');
  perform teste.anota('i1', f);
exception when others then perform teste.anota('i1', 'erro: ' || sqlerrm); end $c$;

-- i3: resposta paga com item torto não derruba a gravação: data que não existe vira nula, código de resposta estranho
--     vira nulo, endereço comprido demais (em bytes) entra sem link. A página não é paga de novo
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.10, jsonb_build_array(
         jsonb_build_object('veiculo', 'Jornal 1', 'titulo', 'Data impossível', 'url', 'https://jornal1.example/a', 'publicado_em', '2026-02-30'),
         jsonb_build_object('veiculo', 'Jornal 2', 'titulo', 'Ano zero', 'url', 'https://jornal2.example/b', 'publicado_em', '0000-00-00'),
         jsonb_build_object('veiculo', 'Jornal 3', 'titulo', 'Endereço comprido', 'url', 'https://jornal3.example/' || repeat('ã', 1500), 'publicado_em', '2026-03-01'),
         -- a forma canônica deste é curta (o utm_ sai), mas o endereço passa de 2000 bytes com pouco mais de 1000 letras
         jsonb_build_object('veiculo', 'Jornal 4', 'titulo', 'Comprido só em bytes', 'url', 'https://jornal4.example/c?utm_source=' || repeat('ã', 1000), 'publicado_em', '2026-03-01')),
       true, '{"http": "0"}');
  f := f || teste.v(j ->> 'efeito' = 'continua' and (j ->> 'itens')::int = 4, 'a resposta com item torto não foi gravada: ' || j::text);
  f := f || teste.v((select count(*) from coleta.achados where publicado_em is null) = 2, 'data impossível não virou nula');
  f := f || teste.v((select count(*) = 2 and bool_and(url is null and publicado_em = '2026-03-01') from coleta.achados where titulo in ('Endereço comprido', 'Comprido só em bytes')), 'o endereço comprido não entrou sem link');
  f := f || teste.v((select http is null and situacao = 'ok' from coleta.chamadas where id = (c ->> 'chamada')::bigint), 'o código "0" não virou nulo');
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1), true, '{"http": "200 OK"}');
  c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1, 'Outra'), false, '{"http": 999}');
  f := f || teste.v((select count(*) from coleta.chamadas) = 3 and teste.gasto() = 0.30 and (select desfecho from coleta.tarefas where estudo_id = e) = 'lido',
                    'três páginas deviam custar três chamadas: ' || (select count(*) from coleta.chamadas) || ' chamadas, gasto ' || teste.gasto());
  perform teste.anota('i3', f);
exception when others then perform teste.anota('i3', 'erro: ' || sqlerrm); end $c$;

-- i4: depois de o custo real passar da reserva, só estimativa e OK novos destravam o estudo; operação "grátis" que cobrou
--     também trava; com o mês acima do limite, nem estudo de custo zero inicia
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.50, teste.itens(2), true);
  f := f || teste.v((select situacao = 'parado' and exige_ok_novo from coleta.estudos where id = e), 'o custo acima da reserva não marcou o estudo');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao' and j ->> 'por' = 'custo_acima_da_reserva'
                    and (select situacao from coleta.estudos where id = e) = 'parado', 'retomou sem OK novo depois do custo acima da reserva: ' || j::text);
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean and (select situacao = 'rodando' and not exige_ok_novo from coleta.estudos where id = e),
                    'estimativa e OK novos não destravaram: ' || j::text);
  -- a operação de reserva zero que cobra: o estudo para e ninguém retoma sem alguém olhar
  perform teste.zera(); perform teste.gratis();
  e := teste.estudo_gratis(2);
  j := teste.volta('robo-1', 'ok', 5, teste.itens(1), false);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'sem_aprovacao' and teste.gasto() = 5
                    and (select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/custo_acima_da_reserva',
                    'a operação de reserva zero cobrou e o estudo retomou: ' || j::text);
  f := f || teste.v((select count(*) from coleta.chamadas) = 1 and teste.pega('robo-2') is null, 'houve chamada ou entrega nova depois de a operação grátis cobrar');
  -- o mês já passou do limite
  perform teste.zera(); perform teste.gratis();
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'assinatura de teste', 151);
  e := teste.estudo(1, 1, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal' and (select situacao from coleta.estudos where id = e) = 'estimado',
                    'estudo de custo zero iniciou com o mês acima do limite: ' || j::text);
  perform teste.anota('i4', f);
exception when others then perform teste.anota('i4', 'erro: ' || sqlerrm); end $c$;

-- i5: fornecedor por tarefa: o custo que ele diz ao aceitar o pedido, se passa da reserva, para o estudo; e esse custo
--     não some se a resposta falhar e o robô disser zero
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; b boolean; begin perform teste.zera();
  update coleta.config set fornecedor_de_busca = 'beta';
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  perform teste.papel('coleta_robo');
  b := coleta_interno.registrar_envio((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, 'pedido-1', 0.50);
  perform teste.dono();
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/custo_acima_da_reserva'
                    and (select exige_ok_novo from coleta.estudos where id = e), 'o custo no envio acima da reserva não parou o estudo');
  f := f || teste.v(teste.gasto() = 0.50, 'em voo devia contar o custo dito no envio (0,50): ' || teste.gasto());
  j := teste.fecha(p, c, 'falhou', 0, '[]', false, '{"erro": "sem resposta"}');
  f := f || teste.v((select custo_usd from coleta.chamadas where id = (c ->> 'chamada')::bigint) = 0.50 and teste.gasto() = 0.50,
                    'o custo cobrado no envio sumiu no fechamento: ' || teste.gasto());
  perform teste.anota('i5', f);
exception when others then perform teste.anota('i5', 'erro: ' || sqlerrm); end $c$;

-- i6: a resposta atrasada que traz matérias, com a tarefa ainda na página e ninguém pedindo, vale como a leitura da página:
--     a tarefa segue para a próxima, e a página não é paga uma terceira vez
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; t bigint; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); t := (p1 ->> 'tarefa')::bigint; c1 := teste.abre(p1);
  perform teste.vence(t);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  j := teste.fecha(p2, c2, 'falhou', 0, '[]', false, '{"erro": "tempo esgotado"}');
  f := f || teste.v((select situacao = 'pendente' and pagina = 1 from coleta.tarefas where id = t), 'a falha de quem retomou não devolveu a tarefa');
  j := teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v(j ->> 'efeito' = 'continua' and (select tardia from coleta.chamadas where id = (c1 ->> 'chamada')::bigint) and (select pagina from coleta.tarefas where id = t) = 2,
                    'a resposta atrasada com matérias não valeu como a página: ' || j::text);
  perform teste.sem_espera();
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  f := f || teste.v((c2 ->> 'pagina')::int = 2 and (select count(*) from coleta.chamadas where pagina = 1) = 2 and teste.gasto() = 0.30,
                    'a página 1 foi pedida de novo: ' || c2::text || ' gasto ' || teste.gasto());
  perform teste.anota('i6', f);
exception when others then perform teste.anota('i6', 'erro: ' || sqlerrm); end $c$;

-- i7: dividir uma tarefa só com janelas que cobrem a da mãe inteira, em ordem, sem buraco, sem sobra, com datas que existem,
--     e sem chamada em voo: senão o estudo sairia completo com dia faltando
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; t bigint; de date; ate date; q text; begin perform teste.zera();
  e := teste.estudo(1, 3, null, 'rodando', 'mensal');
  p := teste.pega(); t := (p ->> 'tarefa')::bigint;
  de := (p -> 'parametros' ->> 'de')::date; ate := (p -> 'parametros' ->> 'ate')::date;
  q := format('select coleta_interno.dividir_tarefa(%s, %L, ', t, p ->> 'token');
  f := f || teste.v(ate - de >= 27, 'a janela da tarefa não é de um mês: ' || de || ' a ' || ate);
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', jsonb_build_array(jsonb_build_object('de', de, 'ate', de + 9), jsonb_build_object('de', de + 19, 'ate', ate))::text)) = '22023',
                    'aceitou filhas com buraco no meio');
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', jsonb_build_array(jsonb_build_object('de', de, 'ate', de + 14), jsonb_build_object('de', de + 15, 'ate', ate + 15))::text)) = '22023',
                    'aceitou filhas que passam do fim da mãe');
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', jsonb_build_array(jsonb_build_object('de', de, 'ate', de + 14), jsonb_build_object('de', de + 15, 'ate', ate - 3))::text)) = '22023',
                    'aceitou filhas que não chegam ao fim da mãe');
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', '[{"de": "2026-01-01", "ate": "2026-01-15"}, {"de": "2026-01-16", "ate": "2026-01-32"}]')) = '22023',
                    'aceitou data que não existe');
  c := teste.abre(p);
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', jsonb_build_array(jsonb_build_object('de', de, 'ate', de + 14), jsonb_build_object('de', de + 15, 'ate', ate))::text)) = '55000',
                    'dividiu com chamada em voo');
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  f := f || teste.v(teste.cod('coleta_robo', q || format('%L)', jsonb_build_array(jsonb_build_object('de', de, 'ate', de + 14), jsonb_build_object('de', de + 15, 'ate', ate))::text)) is null,
                    'recusou a divisão certa');
  f := f || teste.v((select desfecho from coleta.tarefas where id = t) = 'dividida' and (select count(*) from coleta.tarefas where mae_id = t) = 2, 'a divisão certa não criou as duas filhas');
  perform teste.anota('i7', f);
exception when others then perform teste.anota('i7', 'erro: ' || sqlerrm); end $c$;

-- i8: o resultado não diz "completo" com leitura cortada; "ok" com código de erro é recusado; matéria fora do período
--     fica guardada e não conta; listar_tarefas mostra qual busca foi recusada e por quê
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; r record; n int; begin perform teste.zera();
  e := teste.estudo(1, 1);
  j := teste.volta('robo-1', 'ok', 0.10, teste.itens(2), true);          -- última página permitida, e o buscador diz que há mais
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(not r.completo and r.materias is null and r.materias_parciais = 2 and r.cortadas = 1, 'a leitura cortada saiu como completa: ' || to_jsonb(r)::text);
  perform teste.zera();
  e := teste.estudo(2, 1);
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.fechar_chamada(%s, %L, %L, 0.10, %L, false, %L)', c ->> 'chamada', p ->> 'token', 'ok', '[]', '{"http": 503}')) = '22023',
                    'aceitou "ok" com código 503');
  j := teste.fecha(p, c, 'ok', 0.10, jsonb_build_array(
         jsonb_build_object('veiculo', 'Jornal 1', 'titulo', 'Dentro do período', 'url', 'https://jornal1.example/d', 'publicado_em', '2026-05-10'),
         jsonb_build_object('veiculo', 'Jornal 2', 'titulo', 'Antiga', 'url', 'https://jornal2.example/a', 'publicado_em', '2019-05-10')), false);
  j := teste.volta('robo-1', 'recusada', 0, '[]', false, '{"erro": "403 do site"}');
  perform teste.sou('le@motim.cc');
  select * into r from coleta.resultado(e) x where x.marca_ordem = 0;
  select count(*) into n from coleta.listar_tarefas(e) x where x.desfecho = 'recusado' and x.motivo = '403 do site' and x.termo is not null and x.chamadas = 1;
  perform teste.dono();
  f := f || teste.v(r.materias_parciais = 1 and r.fora_da_janela = 1 and r.recusadas = 1 and not r.completo and r.materias is null, 'fora do período ou recusa: ' || to_jsonb(r)::text);
  f := f || teste.v(n = 1, 'listar_tarefas não mostra a recusa com o motivo');
  f := f || teste.v(teste.cod('membro@motim.cc', format('select * from coleta.listar_tarefas(%s)', e)) = '42501', 'membro sem papel na coleta leu as tarefas');
  perform teste.anota('i8', f);
exception when others then perform teste.anota('i8', 'erro: ' || sqlerrm); end $c$;

-- i9: endereço de buscador (Google Notícias, Google com porta, Bing) não entra como link; o mesmo termo com outra caixa
--     não vira duas buscas; estudo que não existe dá erro; evento gravado na sessão do robô nunca leva o nome de uma conta
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.10, jsonb_build_array(
         jsonb_build_object('veiculo', 'Jornal 1', 'titulo', 'A', 'url', 'https://news.google.com/rss/articles/CBMiabc'),
         jsonb_build_object('veiculo', 'Jornal 2', 'titulo', 'B', 'url', 'https://news.google.com/read/CBMiabc'),
         jsonb_build_object('veiculo', 'Jornal 3', 'titulo', 'C', 'url', 'https://www.google.com:443/url?q=https://jornal3.example/c'),
         jsonb_build_object('veiculo', 'Jornal 4', 'titulo', 'D', 'url', 'https://www.bing.com/news/apiclick.aspx?ref=x'),
         jsonb_build_object('veiculo', 'Jornal 5', 'titulo', 'E', 'url', 'https://jornal5.example/google.com/url')), true);
  f := f || teste.v((select count(*) filter (where url is null) = 4 and count(*) filter (where url = 'https://jornal5.example/google.com/url') = 1 from coleta.achados),
                    'endereço de buscador entrou como link: ' || (select string_agg(coalesce(url, '-'), ' ' order by id) from coleta.achados));
  f := f || teste.v(teste.cod('pede@motim.cc', $q$select coleta.pedir_estudo('por_nome', 'Caixa', '2026-01-01', '2026-12-31', '["Marca Alfa"]',
      '[{"marca": 0, "termo": "Marca Alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1},
        {"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]')$q$) = '23505',
                    'o mesmo termo com outra caixa virou duas buscas');
  f := f || teste.v(teste.cod('le@motim.cc', 'select coleta.fechamento(999)') = '22023', 'fechamento de estudo que não existe não deu erro');
  f := f || teste.v(teste.cod('le@motim.cc', 'select * from coleta.resultado(999)') = '22023', 'resultado de estudo que não existe não deu erro');
  f := f || teste.v(teste.cod('pede@motim.cc', 'select coleta.parar(12345)') = '22023', 'parar estudo que não existe não deu erro');
  -- o robô escreve o que quiser em request.jwt.claims: o evento dele não pode sair assinado pelo aprovador
  perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  perform teste.papel('coleta_robo');
  perform set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-000000000001"}', true);
  j := coleta_interno.fechar_chamada((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, 'ok', 0.50, teste.itens(1), true, '{}');
  perform teste.dono();
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo in ('parado', 'custo_acima_da_reserva')) = 2
                    and (select count(*) from coleta.eventos where estudo_id = e and tipo in ('parado', 'custo_acima_da_reserva') and (por is not null or por_email is not null or robo is null)) = 0,
                    'o evento do robô saiu com o nome de uma conta');
  perform teste.anota('i9', f);
exception when others then perform teste.anota('i9', 'erro: ' || sqlerrm); end $c$;

-- i10: fornecedor por tarefa: o id do pedido de uma chamada já dada como perdida fica guardado; o pedido enviado que não
--      responde dentro do prazo (config.resposta_max) vira perdido, em vez de prender a tarefa para sempre
do $c$ declare f text := ''; e bigint; p1 jsonb; p2 jsonb; p3 jsonb; c1 jsonb; c2 jsonb; c3 jsonb; t bigint; begin perform teste.zera();
  update coleta.config set fornecedor_de_busca = 'beta';
  e := teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); t := (p1 ->> 'tarefa')::bigint; c1 := teste.abre(p1);
  perform teste.vence(t);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.registrar_envio(%s, %L, %L, 0.06)', c1 ->> 'chamada', p1 ->> 'token', 'pedido-atrasado')) is null,
                    'recusou o id do pedido de uma chamada já dada como perdida');
  f := f || teste.v((select situacao = 'perdida' and id_externo = 'pedido-atrasado' from coleta.chamadas where id = (c1 ->> 'chamada')::bigint), 'o id do pedido perdido não ficou guardado');
  f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.registrar_envio(%s, %L, %L, 0.06)', c2 ->> 'chamada', p2 ->> 'token', 'pedido-2')) is null, 'não registrou o envio');
  perform teste.vence(t);
  p3 := teste.pega('robo-3'); c3 := teste.abre(p3);
  f := f || teste.v(not (c3 ->> 'nova')::boolean and c3 ->> 'id_externo' = 'pedido-2', 'dentro do prazo, quem retoma devia buscar pelo id: ' || c3::text);
  update coleta.chamadas set enviada_em = clock_timestamp() - interval '7 hours' where id = (c2 ->> 'chamada')::bigint;
  perform teste.vence(t);
  p3 := teste.pega('robo-4'); c3 := teste.abre(p3);
  f := f || teste.v((c3 ->> 'nova')::boolean and (select situacao = 'perdida' and custo_presumido from coleta.chamadas where id = (c2 ->> 'chamada')::bigint),
                    'o pedido sem resposta há 7 horas não virou perdido: ' || c3::text);
  perform teste.anota('i10', f);
exception when others then perform teste.anota('i10', 'erro: ' || sqlerrm); end $c$;

-- J e N. As leituras novas, e um caso para cada ponto que a revisão da parte 1 deixou para esta

-- j1: as leituras: o gasto do mês separa o que está em voo e o que é presumido; a história diz qual robô; as funções novas
--     conferem o acesso
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; m date := coleta_interno.mes_de(clock_timestamp()); q text; begin perform teste.zera();
  e := teste.estudo(2, 1);
  insert into coleta.gastos_fixos (mes, descricao, usd) values (m, 'infraestrutura', 40);
  p := teste.pega('robo-1'); c := teste.abre(p); perform teste.vence((p ->> 'tarefa')::bigint);
  p := teste.pega('robo-2'); c := teste.abre(p);                  -- a do robo-1 fica perdida: 0,20 presumidos; esta, 0,20 em voo
  perform teste.sou('le@motim.cc'); j := coleta.gasto_do_mes(); perform teste.dono();
  f := f || teste.v(j = jsonb_build_object('mes', m, 'limite_usd', 150.00, 'gasto_usd', 40.40, 'em_voo_usd', 0.20, 'presumido_usd', 0.20, 'fixos_usd', 40.00,
                                           'comprometido_usd', 1.20), 'o gasto do mês: ' || j::text);
  update coleta.config set limite_mensal_usd = 40.45;
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1));
  p := teste.pega('robo-3'); c := teste.abre(p);
  perform teste.sou('le@motim.cc');
  f := f || teste.v((select count(*) from coleta.listar_eventos(e) x where x.tipo = 'parado' and x.robo = 'robo-3' and x.por_email is null) = 1
                    and (select count(*) from coleta.listar_eventos(e) x where x.tipo = 'iniciado' and x.robo is null and x.por_email = 'pede@motim.cc') = 1,
                    'a história não diz quem fez cada passo');
  perform teste.dono();
  foreach q in array array['select coleta.fechamento(%s)', 'select * from coleta.resultado(%s)', 'select * from coleta.listar_achados(%s)',
                           'select * from coleta.listar_tarefas(%s)', 'select * from coleta.listar_eventos(%s)'] loop
    f := f || teste.v(teste.cod('le@motim.cc', format(q, e)) is null, 'o leitor não leu: ' || q);
    f := f || teste.v(teste.cod('membro@motim.cc', format(q, e)) = '42501' and teste.cod('inativo@motim.cc', format(q, e)) = '42501'
                      and teste.cod('anon', format(q, e)) = '42501', 'quem não tem acesso leu: ' || q);
  end loop;
  perform teste.anota('j1', f);
exception when others then perform teste.anota('j1', 'erro: ' || sqlerrm); end $c$;

-- n1: o mês é conferido a cada busca: um custo fixo lançado com o estudo já rodando faz a próxima busca parar o estudo
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1), true);
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'assinatura de teste', 149.75);
  c := teste.abre(p);                                             -- 149,75 + 0,10 + 0,20 passa de 150
  f := f || teste.v(not (c ->> 'ok')::boolean and c ->> 'motivo' = 'limite_mensal' and (c ->> 'gasto_do_mes_usd')::numeric = 149.85, 'a busca abriu além do mês: ' || c::text);
  f := f || teste.v((select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/limite_mensal' and (select count(*) from coleta.chamadas) = 1,
                    'o estudo não parou, ou a busca recusada nasceu');
  update coleta.gastos_fixos set usd = 149.70;                    -- agora cabe justo: 149,70 + 0,10 + 0,20 = 150
  update coleta.estudos set situacao = 'rodando', parada_motivo = null, parada_detalhe = null where id = e;
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v((c ->> 'ok')::boolean, 'recusou a busca que cabia justo no mês: ' || c::text);
  perform teste.anota('n1', f);
exception when others then perform teste.anota('n1', 'erro: ' || sqlerrm); end $c$;

-- n2: estudo marcado para OK novo, mas sem nada por buscar, conclui ao iniciar, mesmo com o mês acima do limite; e o que estoura
--     a reserva justo na última busca já conclui sozinho
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1);
  j := teste.volta('robo-1', 'ok', 0.50, teste.itens(1));
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'concluido' and (select count(*) from coleta.eventos where estudo_id = e and tipo = 'custo_acima_da_reserva') = 1,
                    'o estouro na última busca não concluiu o estudo, ou não ficou registrado');
  perform teste.zera();
  e := teste.estudo(1, 1);
  update coleta.tarefas set situacao = 'encerrada', desfecho = 'falhou', encerrada_em = now() where estudo_id = e;
  update coleta.estudos set situacao = 'parado', parada_motivo = 'custo_acima_da_reserva', exige_ok_novo = true where id = e;
  insert into coleta.gastos_fixos (mes, descricao, usd) values (coleta_interno.mes_de(clock_timestamp()), 'assinatura de teste', 151);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'ok')::boolean and (j ->> 'concluido')::boolean and (select situacao = 'concluido' and parada_motivo is null from coleta.estudos where id = e),
                    'o estudo sem nada por buscar ficou preso: ' || j::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'concluido' and (detalhe ->> 'fecha')::boolean) = 1, 'faltou o evento de conclusão');
  perform teste.anota('n2', f);
exception when others then perform teste.anota('n2', 'erro: ' || sqlerrm); end $c$;

-- n3: a estimativa feita antes de o custo passar da reserva não destrava: planejou, a busca em voo estourou, e aprovar recusa
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; a jsonb; begin perform teste.zera();
  e := teste.estudo(2, 1);
  p := teste.pega(); c := teste.abre(p);
  perform teste.sou('pede@motim.cc'); perform coleta.parar(e); j := coleta.planejar(e); perform teste.dono();
  perform teste.fecha(p, c, 'ok', 0.50, teste.itens(1));          -- a conta chega depois da estimativa nova
  f := f || teste.v((select exige_ok_novo and estimativa_do_estouro = (j ->> 'estimativa')::bigint from coleta.estudos where id = e), 'o estouro não anotou a estimativa vigente');
  perform teste.sou('aprova@motim.cc'); a := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric); perform teste.dono();
  f := f || teste.v(not (a ->> 'ok')::boolean and a ->> 'motivo' = 'estimativa_antiga' and (select exige_ok_novo from coleta.estudos where id = e),
                    'a estimativa de antes do estouro limpou a marca: ' || a::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'recusado' and detalhe ->> 'motivo' = 'estimativa_antiga' and por_email = 'aprova@motim.cc') = 1
                    and (select count(*) from coleta.aprovacoes where estudo_id = e) = 1, 'a recusa não ficou registrada, ou ficou aprovação');
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); a := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((a ->> 'ok')::boolean and (j ->> 'ok')::boolean and (select not exige_ok_novo from coleta.estudos where id = e), 'a estimativa de depois do estouro não destravou: ' || a::text || j::text);
  perform teste.anota('n3', f);
exception when others then perform teste.anota('n3', 'erro: ' || sqlerrm); end $c$;

-- n4: parar e cancelar soltam o teto do estudo na hora, mas a busca que já saiu continua contando no mês, e quem aprova outro
--     estudo a enxerga
do $c$ declare f text := ''; a bigint; b bigint; p jsonb; c jsonb; j jsonb; k text; s bigint; begin
  foreach k in array array['parar', 'cancelar'] loop
    perform teste.zera();
    update coleta.config set limite_mensal_usd = 1.00;
    a := teste.estudo(1, 1); b := teste.estudo(1, 3, null, 'estimado');
    select estimativa_id into s from coleta.estudos where id = b;
    p := teste.pega(); c := teste.abre(p);
    perform teste.sou('pede@motim.cc'); execute format('select coleta.%s(%s)', k, a); perform teste.dono();
    f := f || teste.v(coleta_interno.comprometido(null) = 0 and teste.gasto() = 0.20, k || ': o teto não soltou, ou a busca em voo sumiu da conta: ' || teste.gasto());
    perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(b, s, 0.81); perform teste.dono();
    f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'limite_mensal' and (j ->> 'gasto_do_mes_usd')::numeric = 0.20, k || ': aprovou sem contar a busca em voo: ' || j::text);
    perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(b, s, 0.80); perform teste.dono();
    f := f || teste.v((j ->> 'ok')::boolean, k || ': recusou o teto que cabia: ' || j::text);
    perform teste.fecha(p, c, 'ok', 0.10, teste.itens(1));
    f := f || teste.v(teste.gasto() = 0.10, k || ': a busca não fechou com o custo real: ' || teste.gasto());
  end loop;
  perform teste.anota('n4', f);
exception when others then perform teste.anota('n4', 'erro: ' || sqlerrm); end $c$;

-- n5: 12 meses são no máximo 12 buscas por consulta, comece no dia que começar, sem buraco, sem sobreposição e sem sobra; um dia a
--     mais que 12 meses não entra
do $c$ declare f text := ''; e bigint; d date; ate date; q jsonb := '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 1}]'; r record; begin
  perform teste.zera();
  foreach d in array array['2026-01-01', '2026-01-21', '2026-01-29', '2026-01-30', '2026-01-31', '2025-08-31', '2026-12-31', '2024-02-29', '2023-03-01']::date[] loop
    ate := (d + interval '1 year')::date - 1;
    perform teste.sou('pede@motim.cc');
    e := coleta.pedir_estudo('por_nome', 'Um ano', d, ate, '["Marca Alfa"]', q);
    perform coleta.planejar(e); perform teste.dono();
    select count(*) as n, min(x.de) as de, max(x.ate) as ate, sum(x.ate - x.de + 1) as dias, bool_and(x.de = x.antes + 1) as seguidas, bool_and(x.ate >= x.de) as certas into r
      from (select (t.parametros ->> 'de')::date as de, (t.parametros ->> 'ate')::date as ate,
                   lag((t.parametros ->> 'ate')::date, 1, d - 1) over (order by (t.parametros ->> 'de')::date) as antes from coleta.tarefas t where t.estudo_id = e) x;
    f := f || teste.v(r.n = 12 and r.de = d and r.ate = ate and r.dias = ate - d + 1 and r.seguidas and r.certas, format('um ano a partir de %s: %s', d, to_jsonb(r)));
    f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.pedir_estudo(%L, %L, %L, %L, %L)', 'por_nome', 'Um dia a mais', d, ate + 1, '["Marca Alfa"]')) = '23514',
                      'aceitou 12 meses e um dia a partir de ' || d);
  end loop;
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Um dia', '2026-01-31', '2026-01-31', '["Marca Alfa"]', q); perform coleta.planejar(e); perform teste.dono();
  f := f || teste.v((select count(*) = 1 and min(parametros ->> 'ate') = '2026-01-31' from coleta.tarefas where estudo_id = e), 'o estudo de um dia');
  perform teste.anota('n5', f);
exception when others then perform teste.anota('n5', 'erro: ' || sqlerrm); end $c$;

-- n6: o preço subiu com o estudo rodando: ele para, não retoma sozinho, e planejar, aprovar e iniciar o fazem seguir da página em que estava
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(1), true);
  update coleta.operacoes set reserva_usd = 0.30 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  c := teste.abre(p);
  f := f || teste.v(c ->> 'motivo' = 'preco_mudou' and (select situacao || '/' || parada_motivo from coleta.estudos where id = e) = 'parado/preco_mudou', 'não parou pelo preço: ' || c::text);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'preco_mudou', 'retomou com o preço novo sem OK: ' || j::text);
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
  f := f || teste.v((j ->> 'custo_maximo_usd')::numeric = 2.40, 'a estimativa nova devia ter 2 páginas ao preço novo (2 x 4 x 0,30): ' || j::text);
  perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  p := teste.pega(); c := teste.abre(p);
  f := f || teste.v((j ->> 'ok')::boolean and (c ->> 'ok')::boolean and (c ->> 'pagina')::int = 2 and (c ->> 'reserva_usd')::numeric = 0.30, 'não seguiu da página 2 ao preço novo: ' || j::text || c::text);
  perform teste.anota('n6', f);
exception when others then perform teste.anota('n6', 'erro: ' || sqlerrm); end $c$;

-- n7: aprovar também olha o preço: se subiu depois da estimativa, recusa e registra; se caiu, aprova
do $c$ declare f text := ''; e bigint; j jsonb; a jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3, null, 'estimado');
  update coleta.operacoes set reserva_usd = 0.30 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  perform teste.sou('aprova@motim.cc'); a := coleta.aprovar(e, (select estimativa_id from coleta.listar_estudos() where id = e), 1.00); perform teste.dono();
  f := f || teste.v(not (a ->> 'ok')::boolean and a ->> 'motivo' = 'preco_mudou' and not exists (select 1 from coleta.aprovacoes)
                    and (select situacao from coleta.estudos where id = e) = 'estimado', 'aprovou a estimativa de preço velho: ' || a::text);
  f := f || teste.v((select count(*) from coleta.eventos where estudo_id = e and tipo = 'recusado' and detalhe ->> 'motivo' = 'preco_mudou' and por_email = 'aprova@motim.cc') = 1,
                    'a recusa não ficou registrada');
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e); perform teste.dono();
  update coleta.operacoes set reserva_usd = 0.15 where fornecedor = 'alfa' and operacao = 'busca_noticias';
  perform teste.sou('aprova@motim.cc'); a := coleta.aprovar(e, (j ->> 'estimativa')::bigint, 1.00); perform teste.dono();
  f := f || teste.v((a ->> 'ok')::boolean, 'recusou com o preço em queda: ' || a::text);
  perform teste.anota('n7', f);
exception when others then perform teste.anota('n7', 'erro: ' || sqlerrm); end $c$;

-- n8: a operação grátis que cobrou: o resto do estudo custa zero, e quem destrava é o aprovador, com um OK de teto zero. Teto zero
--     continua recusado quando há custo
do $c$ declare f text := ''; e bigint; j jsonb; a jsonb; t text; begin perform teste.zera(); perform teste.gratis();
  e := teste.estudo_gratis(2);
  perform teste.volta('robo-1', 'ok', 0.40, teste.itens(1));
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e); a := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((j ->> 'custo_maximo_usd')::numeric = 0 and not (a ->> 'ok')::boolean and a ->> 'por' = 'custo_acima_da_reserva', 'retomou só com a estimativa nova: ' || j::text || a::text);
  t := format('select coleta.aprovar(%s, %s, ', e, j ->> 'estimativa');
  f := f || teste.v(teste.cod('pede@motim.cc', t || '0)') = '42501', 'o solicitante deu o OK de teto zero');
  f := f || teste.v(teste.cod('aprova@motim.cc', t || '0.01)') = '22023' and teste.cod('aprova@motim.cc', t || '-1)') = '22023', 'aceitou teto fora do custo máximo zero');
  perform teste.sou('aprova@motim.cc'); a := coleta.aprovar(e, (j ->> 'estimativa')::bigint, 0);
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
  f := f || teste.v((a ->> 'ok')::boolean and (j ->> 'ok')::boolean, 'o OK de teto zero não destravou: ' || a::text || j::text);
  j := teste.volta('robo-1', 'ok', 0, teste.itens(1));
  f := f || teste.v(j ->> 'desfecho' = 'lido' and (select situacao from coleta.estudos where id = e) = 'concluido', 'o estudo destravado não terminou: ' || j::text);
  update coleta.config set fornecedor_de_busca = 'alfa';
  e := teste.estudo(1, 1, null, 'estimado');
  f := f || teste.v(teste.cod('aprova@motim.cc', format('select coleta.aprovar(%s, (select estimativa_id from coleta.listar_estudos() where id = %s), 0)', e, e)) = '22023', 'aceitou teto zero com custo');
  perform teste.anota('n8', f);
exception when others then perform teste.anota('n8', 'erro: ' || sqlerrm); end $c$;

-- n9: sem a linha de coleta.config, tudo o que faz conta para, com o código de antes e a mensagem em português; parar, que é o
--     freio, continua funcionando
do $c$ declare f text := ''; a bigint; b bigint; e bigint; s bigint; p jsonb; c jsonb; x record; begin perform teste.zera();
  e := teste.estudo(2, 1); a := teste.estudo(1, 1, null, 'estimado'); b := teste.estudo(1, 1, null, 'aprovado');
  select estimativa_id into s from coleta.estudos where id = a;
  p := teste.pega(); c := teste.abre(p);
  delete from coleta.config;
  for x in select * from (values ('pede@motim.cc', format('select coleta.planejar(%s)', a)), ('aprova@motim.cc', format('select coleta.aprovar(%s, %s, 0.80)', a, s)),
      ('pede@motim.cc', format('select coleta.iniciar(%s)', b)), ('pede@motim.cc', format('select coleta.cancelar(%s)', b)),
      ('coleta_robo', $q$select coleta_interno.pegar('robo-2', 1)$q$), ('coleta_robo', format('select coleta_interno.abrir_chamada(%s, %L, 1)', p ->> 'tarefa', p ->> 'token')),
      ('coleta_robo', format('select coleta_interno.fechar_chamada(%s, %L, %L, 0.10, %L, false)', c ->> 'chamada', p ->> 'token', 'ok', '[]'))) v(quem, q) loop
    f := f || teste.v(teste.msg(x.quem, x.q) like 'P0002 coleta: falta a linha de coleta.config%', x.q || ': ' || coalesce(teste.msg(x.quem, x.q), 'passou'));
  end loop;
  f := f || teste.v(teste.cod('pede@motim.cc', format('select coleta.parar(%s)', e)) is null, 'parar deu erro sem a config');
  f := f || teste.v((select situacao from coleta.estudos where id = e) = 'parado', 'parar não parou o estudo sem a config');
  perform teste.anota('n9', f);
exception when others then perform teste.anota('n9', 'erro: ' || sqlerrm); end $c$;

-- n10: endereço que a forma canônica recusa (site que começa com acento, espaço no meio) não derruba a resposta paga: a matéria entra sem link
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1);
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Site com acento", "url": "https://água.example/m"},
    {"veiculo": "Jornal B", "titulo": "Espaço no meio", "url": "https://jornalb.example :80/m"}, {"veiculo": "Jornal C", "titulo": "Com link", "url": "https://jornalc.example/m"}]');
  f := f || teste.v(j ->> 'desfecho' = 'lido' and (select count(*) = 3 and count(url) = 1 from coleta.achados), 'a resposta com endereço torto: ' || j::text);
  perform teste.anota('n10', f);
exception when others then perform teste.anota('n10', 'erro: ' || sqlerrm); end $c$;

-- n12: a matéria chegou sem data, e a data veio numa busca seguinte: se for de fora do período, ela sai da contagem
do $c$ declare f text := ''; e bigint; j jsonb; r record; begin perform teste.zera();
  e := teste.estudo(3, 1);
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Sem data", "url": "https://jornala.example/v"}, {"veiculo": "Jornal B", "titulo": "Sem data também", "url": "https://jornalb.example/d"}]');
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Sem data", "url": "https://jornala.example/v", "publicado_em": "2019-05-10"}, {"veiculo": "Jornal B", "titulo": "Sem data também", "url": "https://jornalb.example/d", "publicado_em": "2026-05-10"}]');
  j := teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Sem data", "url": "https://jornala.example/v", "publicado_em": "2026-05-10"}]');
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias = 1 and r.fora_da_janela = 1 and r.completo, 'a matéria antiga entrou na contagem: ' || to_jsonb(r)::text);
  f := f || teste.v((select min(publicado_em) = '2019-05-10' and max(publicado_em) = '2026-05-10' from coleta.achados), 'a data gravada');
  perform teste.anota('n12', f);
exception when others then perform teste.anota('n12', 'erro: ' || sqlerrm); end $c$;

-- n11: o custo dito no envio já parou o estudo uma vez: com estimativa e OK novos, o fechamento com o mesmo custo não o para de
--      novo; com custo ainda maior, para
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; k numeric; begin
  foreach k in array array[0.50, 0.60] loop
    perform teste.zera();
    update coleta.config set fornecedor_de_busca = 'beta';
    e := teste.estudo(2, 1);
    p := teste.pega(); c := teste.abre(p);
    perform teste.papel('coleta_robo'); perform coleta_interno.registrar_envio((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, 'pedido-1', 0.50); perform teste.dono();
    perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
    perform teste.sou('aprova@motim.cc'); perform coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
    perform teste.sou('pede@motim.cc'); j := coleta.iniciar(e); perform teste.dono();
    f := f || teste.v((j ->> 'ok')::boolean, 'não retomou: ' || j::text);
    perform teste.fecha(p, c, 'ok', k, teste.itens(1));
    f := f || teste.v((select situacao from coleta.estudos where id = e) = case when k = 0.50 then 'rodando' else 'parado' end and teste.gasto() = k,
                      format('fechar com %s: o estudo ficou %s', k, (select situacao from coleta.estudos where id = e)));
  end loop;
  perform teste.anota('n11', f);
exception when others then perform teste.anota('n11', 'erro: ' || sqlerrm); end $c$;

-- R. O que a revisão local achou

-- r1: o custo que o fornecedor diz no envio de uma busca já dada como perdida entra na hora no mês e na aprovação
do $c$ declare f text := ''; p1 jsonb; p2 jsonb; c1 jsonb; c jsonb; begin perform teste.zera(); perform teste.beta();
  update coleta.config set limite_mensal_usd = 3;
  perform teste.estudo(1, 3); perform teste.estudo(1, 1);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence((p1 ->> 'tarefa')::bigint);
  p2 := teste.pega('robo-2'); c := teste.abre(p2);
  perform teste.envia(p1, c1, 'pedido-tarde', 5.00);
  f := f || teste.v(teste.gasto() = 5.12 and coleta_interno.gasto_da_aprovacao(1) = 5.12, format('o mês mostra %s, e a aprovação, %s', teste.gasto(), coleta_interno.gasto_da_aprovacao(1)));
  c := teste.abre(teste.pega('robo-3'));
  f := f || teste.v(c ->> 'motivo' = 'limite_mensal', 'o outro estudo gastou além do limite: ' || c::text);
  perform teste.anota('r1', f);
exception when others then perform teste.anota('r1', 'erro: ' || sqlerrm); end $c$;

-- r2: a página que a resposta atrasada leu, com outra busca em voo, não é paga de novo, não importa como a outra termina
do $c$ declare f text := ''; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; fim text; begin
  -- a outra falha, vem vazia, é recusada: com mais páginas, segue da 2; sem mais, a tarefa fica lida
  foreach fim in array array['falhou', 'ok', 'recusada'] loop
    for paginas in 1 .. 3 loop
      perform teste.zera(); perform teste.estudo(1, paginas);
      p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1);
      p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
      j := teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), paginas <> 2);
      f := f || teste.v(j ->> 'efeito' = 'so_registro', 'a atrasada mexeu na tarefa com outra em voo: ' || j::text);
      j := teste.fecha(p2, c2, fim, 0, '[]');
      if paginas = 3 then
        f := f || teste.v(j ->> 'efeito' = 'continua' and (j ->> 'pagina')::int = 2, fim || ': não seguiu para a página 2: ' || j::text);
        c2 := teste.abre(p2);
        f := f || teste.v((c2 ->> 'nova')::boolean and (c2 ->> 'pagina')::int = 2, fim || ': a página 1 foi pedida de novo: ' || c2::text);
      else
        f := f || teste.v(j ->> 'desfecho' = 'lido' and (select desfecho = 'lido' and achados = 2 and cortada = (paginas = 1) from coleta.tarefas),
                          format('%s, %s página(s): %s', fim, paginas, j));
      end if;
    end loop;
  end loop;
  -- a outra some: quem retoma recebe pagina_ja_lida, mesmo no limite de perdas, e a tarefa não falha
  perform teste.zera(); update coleta.config set perdidas_max = 1; perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  perform teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), true); perform teste.vence(1);
  p2 := teste.pega('robo-3'); j := teste.abre(p2);
  f := f || teste.v(not (j ->> 'ok')::boolean and j ->> 'motivo' = 'pagina_ja_lida' and j ->> 'efeito' = 'continua' and (j ->> 'pagina')::int = 2, 'a outra sumiu: ' || j::text);
  c2 := teste.abre(p2);
  f := f || teste.v((c2 ->> 'nova')::boolean and (c2 ->> 'pagina')::int = 2 and teste.gasto() = 0.50, format('depois do aviso: %s, gasto %s', c2, teste.gasto()));
  -- o mesmo, com a página lida sendo a última
  perform teste.zera(); perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  perform teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), false); perform teste.vence(1);
  j := teste.abre(teste.pega('robo-3'));
  f := f || teste.v(j ->> 'motivo' = 'pagina_ja_lida' and j ->> 'efeito' = 'encerrada' and (select desfecho = 'lido' and not cortada from coleta.tarefas)
                    and (select situacao from coleta.estudos) = 'concluido', 'a última já lida: ' || j::text);
  -- a atrasada trouxe duas páginas de uma vez, e a outra só leu a primeira
  perform teste.zera(); perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1, 2); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2);
  perform teste.fecha(p1, c1, 'ok', 0.20, teste.itens(4), true);
  perform teste.fecha(p2, c2, 'ok', 0.10, teste.itens(2), true);
  j := teste.abre(p2);
  f := f || teste.v(j ->> 'motivo' = 'pagina_ja_lida' and (j ->> 'pagina')::int = 3, 'a página 2 já estava lida: ' || j::text);
  perform teste.anota('r2', f);
exception when others then perform teste.anota('r2', 'erro: ' || sqlerrm); end $c$;

-- r3: o estudo fica parado mais que o prazo de resposta, e o pedido que já tinha saído não é pago de novo na retomada
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; begin perform teste.zera(); perform teste.beta();
  e := teste.estudo(1, 3);
  p := teste.pega('robo-1'); c := teste.abre(p); perform teste.envia(p, c, 'pedido-1', 0.06);
  perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono();
  update coleta.chamadas set aberta_em = aberta_em - interval '7 hours', enviada_em = enviada_em - interval '7 hours';
  perform teste.vence(1);
  perform teste.sou('pede@motim.cc'); perform coleta.iniciar(e); perform teste.dono();
  c := teste.abre(teste.pega('robo-2'));
  f := f || teste.v(c ->> 'id_externo' = 'pedido-1' and teste.gasto() = 0.12, format('a fila abriu outra busca: %s, gasto %s', c, teste.gasto()));
  perform teste.anota('r3', f);
exception when others then perform teste.anota('r3', 'erro: ' || sqlerrm); end $c$;

-- r4: 3 x 0,05 em ponto flutuante não passa da reserva de 0,15, nem no envio nem no fechamento
do $c$ declare f text := ''; p jsonb; c jsonb; begin perform teste.zera();
  insert into coleta.operacoes (fornecedor, operacao, modo, preco_usd, reserva_usd) values ('gama', 'busca_noticias', 'por_tarefa', 0.05, 0.05);
  update coleta.config set fornecedor_de_busca = 'gama';
  perform teste.estudo(2, 3);
  p := teste.pega(); c := teste.abre(p, 3); perform teste.envia(p, c, 'pedido-1', 0.15000000000000002);
  f := f || teste.v((select situacao from coleta.estudos) = 'rodando', 'o envio parou o estudo');
  p := teste.pega(); c := teste.abre(p, 3); perform teste.fecha(p, c, 'ok', 0.15000000000000002, teste.itens(2));
  f := f || teste.v((select situacao from coleta.estudos) = 'rodando', 'o fechamento parou o estudo');
  perform teste.anota('r4', f);
exception when others then perform teste.anota('r4', 'erro: ' || sqlerrm); end $c$;

-- r5: página vazia com o fornecedor dizendo que há mais nunca vira zero nem leitura completa
do $c$ declare f text := ''; p jsonb; c jsonb; r record; begin
  foreach p in array array['{"antes": 0}', '{"antes": 2}']::jsonb[] loop
    perform teste.zera(); perform teste.estudo(1, 3);
    r := null;
    declare antes int := (p ->> 'antes')::int; q jsonb := teste.pega(); begin
      if antes > 0 then c := teste.abre(q); perform teste.fecha(q, c, 'ok', 0.10, teste.itens(antes), true); end if;
      for i in 1 .. 4 loop c := teste.abre(q); perform teste.fecha(q, c, 'ok', 0.10, '[]', true); end loop;
      perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
      f := f || teste.v((select situacao = 'encerrada' and cortada and desfecho = case when antes > 0 then 'lido' else 'vazio_suspeito' end from coleta.tarefas)
                        and not r.completo and r.materias is null, format('%s antes: %s', antes, to_jsonb(r)));
    end;
  end loop;
  perform teste.anota('r5', f);
exception when others then perform teste.anota('r5', 'erro: ' || sqlerrm); end $c$;

-- r6: sem repetição de vazias (vazias_max = 0), a página 2 vazia não deixa a leitura completa
do $c$ declare f text := ''; p jsonb; c jsonb; r record; begin perform teste.zera();
  update coleta.config set vazias_max = 0; perform teste.estudo(1, 3); p := teste.pega();
  c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, '[]', false);
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(not r.completo and r.materias is null and (select desfecho = 'lido' and achados = 2 from coleta.tarefas), 'saiu completa: ' || to_jsonb(r)::text);
  perform teste.anota('r6', f);
exception when others then perform teste.anota('r6', 'erro: ' || sqlerrm); end $c$;

-- r7: coluna de título fixo: a matéria do período não some dentro da de fora, com link ou sem, em qualquer ordem
do $c$ declare f text := ''; r record; par jsonb; velha text := '{"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2019-05-10"}';
  nova text := '{"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2026-05-10"}'; link text := '{"url": "https://jornala.example/2026/editorial"}'; begin
  for par in select x from unnest(array[jsonb_build_array(velha::jsonb, nova::jsonb || link::jsonb), jsonb_build_array(nova::jsonb || link::jsonb, velha::jsonb),
                                        jsonb_build_array(velha::jsonb, nova::jsonb), jsonb_build_array(nova::jsonb, velha::jsonb)]) x loop
    perform teste.zera(); perform teste.estudo(1, 1);
    perform teste.volta('robo-1', 'ok', 0.10, par);
    perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
    f := f || teste.v(r.materias = 1 and (select count(*) = 2 and count(*) filter (where fora_da_janela) = 1 from coleta.achados), par::text || ': ' || to_jsonb(r)::text);
  end loop;
  -- as duas sem link já gravadas: a terceira, sem data, cai na do período; e o link dela também
  perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, jsonb_build_array(velha::jsonb, nova::jsonb, nova::jsonb - 'publicado_em', nova::jsonb - 'publicado_em' || link::jsonb));
  f := f || teste.v((select count(*) = 2 and count(*) filter (where url is not null and publicado_em = '2026-05-10') = 1 from coleta.achados),
                    'a sem data: ' || (select jsonb_agg(to_jsonb(h) - 'impressao')::text from coleta.achados h));
  -- a sem data que outra busca trouxe conta como a do período, embora a de fora tenha entrado antes
  perform teste.zera(); perform teste.estudo(2, 1);
  perform teste.volta('robo-1', 'ok', 0.10, jsonb_build_array(velha::jsonb, nova::jsonb)); perform teste.volta('robo-1', 'ok', 0.10, jsonb_build_array(nova::jsonb - 'publicado_em'));
  f := f || teste.v((select count(*) = 1 and bool_and(not h.fora_da_janela) from coleta.achado_ocorrencias o join coleta.achados h on h.id = o.achado_id
                      where o.chamada_id = (select max(id) from coleta.chamadas)), 'a sem data de outra busca caiu na de fora');
  perform teste.anota('r7', f);
exception when others then perform teste.anota('r7', 'erro: ' || sqlerrm); end $c$;

-- r8: endereço que cabe, mas cuja forma canônica não cabe no índice, entra como link a completar, e a resposta paga não se perde
do $c$ declare f text := ''; u text; j jsonb; begin perform teste.zera(); perform teste.estudo(1, 1);
  select 'https://j.example/' || string_agg(chr(19968 + ('x' || substr(md5(i::text), 1, 4))::bit(16)::int % 20000), '' order by i) filter (where i <= 485)
         || '?q=' || string_agg(chr(19968 + ('x' || substr(md5(i::text), 1, 4))::bit(16)::int % 20000), '' order by i) filter (where i > 485)
    into u from generate_series(1, 650) i;
  f := f || teste.v(octet_length(u) <= 2000 and octet_length(clipping.url_canonica(u)) > 2704, 'o endereço do caso não serve para o caso');
  j := teste.volta('robo-1', 'ok', 0.10, jsonb_build_array(jsonb_build_object('veiculo', 'Jornal A', 'titulo', 'Comprida', 'url', u)));
  f := f || teste.v(j ->> 'desfecho' = 'lido' and (select count(*) = 1 and bool_and(url is null and url_canonica is null) from coleta.achados), 'a gravação: ' || j::text);
  perform teste.anota('r8', f);
exception when others then perform teste.anota('r8', 'erro: ' || sqlerrm); end $c$;

-- r9: uma busca de 3 páginas com mais adiante segue da página 4; e reserva acima de 100 dólares é recusada antes de gravar, sem prender a tarefa
do $c$ declare f text := ''; p jsonb; c jsonb; j jsonb; begin perform teste.zera(); perform teste.beta();
  perform teste.estudo(1, 6); p := teste.pega(); c := teste.abre(p, 3);
  j := teste.fecha(p, c, 'ok', 0.18, teste.itens(3), true);
  f := f || teste.v((j ->> 'pagina')::int = 4 and (select pagina from coleta.tarefas) = 4, 'depois de 3 páginas: ' || j::text);
  perform teste.zera(); perform teste.beta();
  update coleta.operacoes set preco_usd = 6, reserva_usd = 6 where fornecedor = 'beta'; update coleta.config set limite_mensal_usd = 1000, vazias_max = 0;
  perform teste.estudo(1, 20); p := teste.pega();
  f := f || teste.v(teste.msg('coleta_robo', format('select coleta_interno.abrir_chamada(%s, %L, 17)', p ->> 'tarefa', p ->> 'token')) like '22023%menos unidades%', 'a reserva de 102');
  f := f || teste.v((teste.abre(p, 16) ->> 'nova')::boolean, 'a reserva de 96 não abriu');
  perform teste.anota('r9', f);
exception when others then perform teste.anota('r9', 'erro: ' || sqlerrm); end $c$;

-- r10: o custo dito no envio, acima da reserva, conta na aprovação e no em voo, e fica com a busca se ela for dada como perdida
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; a bigint; begin perform teste.zera(); perform teste.beta();
  e := teste.estudo(1, 3); select id into a from coleta.aprovacoes; p := teste.pega(); c := teste.abre(p); perform teste.envia(p, c, 'pedido-1', 0.50);
  f := f || teste.v(coleta_interno.gasto_da_aprovacao(a) = 0.50, 'na aprovação: ' || coleta_interno.gasto_da_aprovacao(a));
  perform teste.sou('le@motim.cc'); j := coleta.gasto_do_mes(); perform teste.dono();
  f := f || teste.v((j ->> 'em_voo_usd')::numeric = 0.50, 'em voo: ' || j::text);
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(e);
  perform teste.sou('aprova@motim.cc'); perform coleta.aprovar(e, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
  perform teste.sou('pede@motim.cc'); perform coleta.iniciar(e); perform teste.dono();
  update coleta.chamadas set enviada_em = enviada_em - interval '7 hours';
  perform teste.vence(1); c := teste.abre(teste.pega('robo-2'));
  f := f || teste.v((select custo_usd from coleta.chamadas where situacao = 'perdida') = 0.50 and teste.gasto() = 0.62, 'a perdida: gasto ' || teste.gasto());
  perform teste.anota('r10', f);
exception when others then perform teste.anota('r10', 'erro: ' || sqlerrm); end $c$;

-- r11: a resposta atrasada de uma página já passada só fica registrada
do $c$ declare f text := ''; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; begin perform teste.zera(); perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2); perform teste.fecha(p2, c2, 'ok', 0.10, teste.itens(2), true);
  j := teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), false);
  f := f || teste.v(j ->> 'efeito' = 'so_registro' and (select pagina = 2 and situacao = 'em_andamento' from coleta.tarefas), 'mexeu na tarefa: ' || j::text);
  perform teste.anota('r11', f);
exception when others then perform teste.anota('r11', 'erro: ' || sqlerrm); end $c$;

-- r12: o vazio confirmado que depois recebe a resposta atrasada com matérias vira lido, com a contagem
do $c$ declare f text := ''; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; begin perform teste.zera(); perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1); p2 := teste.pega('robo-2');
  for i in 1 .. 4 loop c2 := teste.abre(p2); perform teste.fecha(p2, c2, 'ok', 0.10, '[]'); end loop;
  f := f || teste.v((select desfecho from coleta.tarefas) = 'vazio_confirmado', 'não ficou vazio confirmado');
  perform teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), false);
  f := f || teste.v((select desfecho = 'lido' and achados = 2 from coleta.tarefas), 'a contagem não acompanhou: ' || (select desfecho || ' ' || achados from coleta.tarefas));
  perform teste.anota('r12', f);
exception when others then perform teste.anota('r12', 'erro: ' || sqlerrm); end $c$;

-- r13: abrir e avançar renovam o prazo; avançar zera falhas, vazias e perdas, que são por página
do $c$ declare f text := ''; p jsonb; c jsonb; j jsonb; begin perform teste.zera(); perform teste.estudo(1, 3);
  p := teste.pega(); update coleta.tarefas set prazo = clock_timestamp() + interval '5 seconds'; c := teste.abre(p);
  f := f || teste.v((select prazo > clock_timestamp() + interval '9 minutes' from coleta.tarefas), 'abrir não renovou o prazo');
  perform teste.fecha(p, c, 'falhou', 0); perform teste.sem_espera();
  for i in 1 .. 2 loop p := teste.pega('robo-' || i); c := teste.abre(p); perform teste.vence(1); end loop;
  p := teste.pega(); c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, '[]');
  c := teste.abre(p); update coleta.tarefas set prazo = clock_timestamp() + interval '5 seconds';
  f := f || teste.v((select falhas = 1 and vazias = 1 and perdidas = 2 from coleta.tarefas), 'o preparo do caso');
  perform teste.fecha(p, c, 'ok', 0.10, teste.itens(1), true);
  f := f || teste.v((select pagina = 2 and falhas = 0 and vazias = 0 and perdidas = 0 from coleta.tarefas), 'a página 2 começou com a conta da 1: '
                    || (select format('%s falhas, %s vazias, %s perdas', falhas, vazias, perdidas) from coleta.tarefas));
  f := f || teste.v((select prazo > clock_timestamp() + interval '9 minutes' from coleta.tarefas), 'avançar não renovou o prazo');
  perform teste.anota('r13', f);
exception when others then perform teste.anota('r13', 'erro: ' || sqlerrm); end $c$;

-- r14: o papel do robô e as contas: nenhuma coluna aberta, os prazos do papel, e cancelar com prazo de trava
do $c$ declare f text := ''; n int; begin perform teste.zera();
  select count(*) into n from pg_class k, unnest(array['anon', 'authenticated', 'service_role', 'coleta_robo']) r(papel), unnest(array['SELECT', 'INSERT', 'UPDATE', 'REFERENCES']) q(priv)
   where k.relnamespace = 'coleta'::regnamespace and k.relkind = 'r' and has_any_column_privilege(r.papel, k.oid, q.priv);
  f := f || teste.v(n = 0, n || ' privilégios de coluna');
  f := f || teste.v((select rolconfig @> array['statement_timeout=30s', 'idle_in_transaction_session_timeout=15s'] and not rolcreatedb and not rolcreaterole and not rolreplication
                       from pg_roles where rolname = 'coleta_robo'), 'os prazos ou os atributos do papel');
  f := f || teste.v((select proconfig @> array['lock_timeout=10s'] from pg_proc where oid = 'coleta.cancelar(bigint)'::regprocedure), 'cancelar sem prazo de trava');
  perform teste.anota('r14', f);
exception when others then perform teste.anota('r14', 'erro: ' || sqlerrm); end $c$;

-- r15: devolver com busca aberta, ou por mais tempo do que resta ao pedido enviado, é recusado e não muda nada
do $c$ declare f text := ''; p jsonb; c jsonb; m text; begin perform teste.zera(); perform teste.beta(); perform teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p);
  m := teste.msg('coleta_robo', format('select coleta_interno.devolver(%s, %L, 0)', p ->> 'tarefa', p ->> 'token'));
  f := f || teste.v(m like '55000%' and (select situacao from coleta.tarefas) = 'em_andamento', 'com busca aberta: ' || coalesce(m, 'aceitou'));
  perform teste.envia(p, c, 'pedido-1', 0.06);
  m := teste.msg('coleta_robo', format('select coleta_interno.devolver(%s, %L, 21600)', p ->> 'tarefa', p ->> 'token'));
  f := f || teste.v(m like '22023%' and (select situacao from coleta.tarefas) = 'em_andamento', 'por 6 horas: ' || coalesce(m, 'aceitou'));
  m := teste.msg('coleta_robo', format('select coleta_interno.devolver(%s, %L, 18000)', p ->> 'tarefa', p ->> 'token'));
  f := f || teste.v(m is null, 'por 5 horas: ' || m);
  perform teste.sem_espera(); c := teste.abre(teste.pega('robo-2'));
  f := f || teste.v(c ->> 'id_externo' = 'pedido-1', 'quem retomou não recebeu o pedido: ' || c::text);
  perform teste.anota('r15', f);
exception when others then perform teste.anota('r15', 'erro: ' || sqlerrm); end $c$;

-- r16: a filha herda o limite de páginas e sobe um nível, até 3; e a tarefa do estudo parado volta à fila quando o robô pergunta
do $c$ declare f text := ''; e bigint; p jsonb; m text; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 3);
  for i in 1 .. 4 loop
    p := teste.pega();
    m := teste.msg('coleta_robo', format('select coleta_interno.dividir_tarefa(%s, %L, %L)', p ->> 'tarefa', p ->> 'token',
      jsonb_build_array(jsonb_build_object('de', p -> 'parametros' ->> 'de', 'ate', p -> 'parametros' ->> 'de'),
                        jsonb_build_object('de', (p -> 'parametros' ->> 'de')::date + 1, 'ate', p -> 'parametros' ->> 'ate'))));
    if i < 4 then
      f := f || teste.v(m is null, format('divisão %s: %s', i, m));
      f := f || teste.v((select count(*) = 2 and bool_and(paginas_max = 3 and nivel = i) from coleta.tarefas where mae_id = (p ->> 'tarefa')::bigint), format('as filhas da divisão %s', i));
      -- a mais nova, com a janela larga, é a próxima a sair
      update coleta.tarefas set nao_antes_de = 'infinity' where situacao = 'pendente';
      update coleta.tarefas set nao_antes_de = null where id = (select max(id) from coleta.tarefas);
    else
      f := f || teste.v(m like '55000%', 'dividiu além do nível 3: ' || coalesce(m, 'aceitou'));
    end if;
  end loop;
  perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono();
  j := teste.abre(p);
  f := f || teste.v(j ->> 'motivo' = 'estudo_parado' and (select situacao = 'pendente' and token_hash is null from coleta.tarefas where id = (p ->> 'tarefa')::bigint), 'a tarefa ficou presa: ' || j::text);
  perform teste.anota('r16', f);
exception when others then perform teste.anota('r16', 'erro: ' || sqlerrm); end $c$;

-- r17: a resposta atrasada que chega com a tarefa fechada: a leitura que não chegou ao fim deixa de valer como completa
do $c$ declare f text := ''; s record; c jsonb; m text; begin
  -- quatro vazias, e a atrasada traz 2 matérias dizendo que há mais: a página 2 nunca foi pedida
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, '[]');
  for i in 1 .. 3 loop c := teste.abre(s.p[2]); perform teste.fecha(s.p[2], c, 'ok', 0.10, '[]'); end loop;
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true); m := teste.fim();
  f := f || teste.v(m = 'lido cortada 2 | incompleto nulo 2', 'vazias e atrasada com mais: ' || m);
  -- a atrasada vazia que diz que há mais: o zero não é certo
  foreach c in array array['true', 'false']::jsonb[] loop
    perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
    perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, '[]');
    declare x jsonb; begin for i in 1 .. 3 loop x := teste.abre(s.p[2]); perform teste.fecha(s.p[2], x, 'ok', 0.10, '[]'); end loop; end;
    perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, '[]', c::text::boolean); m := teste.fim();
    f := f || teste.v(m = case when c::text = 'true' then 'vazio_suspeito cortada nulo | incompleto nulo 0' else 'vazio_confirmado inteira 0 | completo 0 0' end,
                      format('vazias e atrasada vazia, mais = %s: %s', c, m));
  end loop;
  -- uma disse que não há mais, e a atrasada diz que há
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(1), false);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true); m := teste.fim();
  f := f || teste.v(m = 'lido cortada 2 | incompleto nulo 2', 'lida e atrasada com mais: ' || m);
  -- a página seguinte já foi lida, numa busca própria ou no meio de uma de três páginas: continua completa
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), true);
  c := teste.abre(s.p[2]); perform teste.fecha(s.p[2], c, 'ok', 0.10, teste.itens(2, 'Outra'), false);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(3), true); m := teste.fim();
  f := f || teste.v(m = 'lido inteira 5 | completo 5 5', 'a página 2 já lida: ' || m);
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,3}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.30, teste.itens(4), false);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true); m := teste.fim();
  f := f || teste.v(m = 'lido inteira 4 | completo 4 4', 'a página 2 lida numa busca de três: ' || m);
  -- uma vazia de três páginas, aberta na 1, não prova que a 2 foi lida
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{3,1,1}');
  perform teste.fecha(s.p[3], s.c[3], 'ok', 0.10, teste.itens(2), false);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.30, '[]', false);
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), true); m := teste.fim();
  f := f || teste.v(m = 'lido cortada 2 | incompleto nulo 2', 'a vazia de três páginas: ' || m);
  -- a tarefa que já tinha saído incompleta não vira completa com a atrasada
  perform teste.zera(); update coleta.config set vazias_max = 0; perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), true);
  c := teste.abre(s.p[2]); perform teste.fecha(s.p[2], c, 'ok', 0.10, '[]', false);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(3), false); m := teste.fim();
  f := f || teste.v(m = 'lido cortada 3 | incompleto nulo 3', 'a que já estava incompleta: ' || m);
  perform teste.anota('r17', f);
exception when others then perform teste.anota('r17', 'erro: ' || sqlerrm); end $c$;

-- r18: com a tarefa ainda aberta, "há mais" vale se qualquer resposta dela disse, em qualquer ordem
do $c$ declare f text := ''; s record; p jsonb; c jsonb; j jsonb; m text; begin
  -- quatro vazias, e só uma delas diz que há mais
  for k in 1 .. 4 loop
    perform teste.zera(); perform teste.estudo(1, 3); p := teste.pega();
    for i in 1 .. 4 loop c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, '[]', i = k); end loop; m := teste.fim();
    f := f || teste.v(m = 'vazio_suspeito cortada nulo | incompleto nulo 0', format('só a vazia %s diz que há mais: %s', k, m));
  end loop;
  -- a atrasada disse que há mais, e a que fecha diz que não: lê a página 2, e só então sai completa
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true);
  j := teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), false);
  f := f || teste.v(j ->> 'efeito' = 'continua' and (j ->> 'pagina')::int = 2, 'a atrasada disse que há mais: ' || j::text);
  c := teste.abre(s.p[2]); perform teste.fecha(s.p[2], c, 'ok', 0.10, teste.itens(1, 'Outra'), false); m := teste.fim();
  f := f || teste.v(m = 'lido inteira 3 | completo 3 3', 'depois da página 2: ' || m);
  -- o mesmo, com a tarefa limitada a uma página
  perform teste.zera(); perform teste.estudo(1, 1); select * into s from teste.sumidos('{1,1}');
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true);
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), false); m := teste.fim();
  f := f || teste.v(m = 'lido cortada 2 | incompleto nulo 2', 'limitada a uma página: ' || m);
  -- duas atrasadas leram a página 1 e discordam, e a que estava em voo falha: segue da página 2
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{1,1,1}');
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.10, teste.itens(2), true);
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), false);
  j := teste.fecha(s.p[3], s.c[3], 'falhou', 0);
  f := f || teste.v(j ->> 'efeito' = 'continua' and (j ->> 'pagina')::int = 2, 'duas atrasadas que discordam: ' || j::text);
  -- a vazia, ou a falha, que disse que há mais não vale depois que a mesma página veio com matérias e sem mais
  foreach m in array array['ok', 'falhou'] loop
    perform teste.zera(); perform teste.estudo(1, 3); p := teste.pega(); c := teste.abre(p);
    perform teste.fecha(p, c, m, 0.10, '[]', true);
    if m = 'falhou' then perform teste.sem_espera(); p := teste.pega(); end if;
    c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), false);
    f := f || teste.v(teste.fim() = 'lido inteira 2 | completo 2 2', format('%s com mais, e depois a página: %s %s', m, j, teste.fim()));
  end loop;
  -- também quando quem trouxe a página foi uma busca de três páginas que chegou atrasada
  perform teste.zera(); perform teste.estudo(1, 3); select * into s from teste.sumidos('{3,1}');
  perform teste.fecha(s.p[2], s.c[2], 'ok', 0.10, teste.itens(2), true);
  c := teste.abre(s.p[2], 2); perform teste.fecha(s.p[2], c, 'ok', 0.20, '[]', true);
  perform teste.fecha(s.p[1], s.c[1], 'ok', 0.30, teste.itens(4), false);
  j := teste.abre(s.p[2]); m := teste.fim();
  f := f || teste.v(j ->> 'efeito' = 'encerrada' and m = 'lido inteira 4 | completo 4 4', format('a atrasada de três páginas: %s %s', j, m));
  -- a página 2 pedida e repetida vazia é o fim da leitura
  perform teste.zera(); perform teste.estudo(1, 3); p := teste.pega(); c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  for i in 1 .. 4 loop c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, '[]', false); end loop; m := teste.fim();
  f := f || teste.v(m = 'lido inteira 2 | completo 2 2', 'a página 2 vazia: ' || m);
  perform teste.anota('r18', f);
exception when others then perform teste.anota('r18', 'erro: ' || sqlerrm); end $c$;

-- r19: seguir para a página seguinte, com a da vez já lida, zera as contas da página e dá prazo novo ao robô
do $c$ declare f text := ''; p1 jsonb; p2 jsonb; c1 jsonb; c2 jsonb; j jsonb; t coleta.tarefas; begin
  perform teste.zera(); perform teste.estudo(1, 3);
  p1 := teste.pega('robo-1'); c1 := teste.abre(p1); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2); perform teste.fecha(p2, c2, 'ok', 0.10, '[]');
  c2 := teste.abre(p2); perform teste.fecha(p2, c2, 'falhou', 0); perform teste.sem_espera();
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2); perform teste.fecha(p1, c1, 'ok', 0.10, teste.itens(2), true);
  update coleta.tarefas set prazo = clock_timestamp() + interval '5 seconds' returning * into t;
  f := f || teste.v(t.pagina = 1 and t.falhas > 0 and t.vazias > 0 and t.perdidas > 0, format('o caso não montou: página %s, %s falhas, %s vazias, %s perdidas', t.pagina, t.falhas, t.vazias, t.perdidas));
  j := teste.fecha(p2, c2, 'ok', 0.10, '[]'); select * into t from coleta.tarefas;
  f := f || teste.v(j ->> 'efeito' = 'continua' and t.pagina = 2 and t.falhas = 0 and t.vazias = 0 and t.perdidas = 0, format('contas: %s, página %s, %s falhas, %s vazias, %s perdidas', j, t.pagina, t.falhas, t.vazias, t.perdidas));
  f := f || teste.v(t.prazo > clock_timestamp() + interval '9 minutes', format('prazo em %s', t.prazo - clock_timestamp()));
  perform teste.anota('r19', f);
exception when others then perform teste.anota('r19', 'erro: ' || sqlerrm); end $c$;

-- S. O que a revisão da PR achou

-- s1: "ok" sem dizer se há mais páginas, ou sem a lista de matérias, é recusado: não pode sair como leitura completa nem como zero confirmado
do $c$ declare f text := ''; p jsonb; c jsonb; s text; x text; begin perform teste.zera(); perform teste.estudo(1, 3);
  p := teste.pega(); c := teste.abre(p); s := format('select coleta_interno.fechar_chamada(%s, %L, %%L, 0.10%%s)', c ->> 'chamada', p ->> 'token');
  foreach x in array array[', ''[]'', null', ', null, false', ', ''[]''', ''] loop
    f := f || teste.v(teste.msg('coleta_robo', format(s, 'ok', x)) like '22023%sem a lista%', 'aceitou ok com' || x || ': ' || coalesce(teste.fim(), '?'));
  end loop;
  f := f || teste.v((select situacao from coleta.chamadas) = 'aberta', 'a recusa mexeu na busca');
  x := teste.msg('coleta_robo', format(s, 'falhou', ''));
  f := f || teste.v(x is null and (select falhas from coleta.tarefas) = 1, 'a falha não precisa da lista: ' || coalesce(x, 'sem erro'));
  perform teste.anota('s1', f);
exception when others then perform teste.anota('s1', 'erro: ' || sqlerrm); end $c$;

-- s2: quando a tarefa encerra lida ou vazia, a resposta diz se a leitura foi cortada; a última página permitida encerra, e aí não dá para dividir;
--     antes dela, dá
do $c$ declare f text := ''; p jsonb; c jsonb; j jsonb; k text; p2 jsonb; c2 jsonb; metades text := '[{"de":"2026-01-01","ate":"2026-06-30"},{"de":"2026-07-01","ate":"2026-12-31"}]'; begin
  perform teste.zera(); perform teste.estudo(1, 2); p := teste.pega(); c := teste.abre(p);
  j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true); c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2, 'Outra'), true);
  k := teste.cod('coleta_robo', format('select coleta_interno.dividir_tarefa(%s, %L, %L)', p ->> 'tarefa', p ->> 'token', metades));
  f := f || teste.v((j -> 'cortada')::boolean and j ->> 'efeito' = 'encerrada' and k = '42501', format('bateu no limite: %s, dividir deu %s', j, k));
  perform teste.zera(); perform teste.estudo(1, 2); p := teste.pega(); c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true);
  k := teste.cod('coleta_robo', format('select coleta_interno.dividir_tarefa(%s, %L, %L)', p ->> 'tarefa', p ->> 'token', metades));
  f := f || teste.v(k is null and (select count(*) from coleta.tarefas where mae_id is not null) = 2, 'antes da última página não dividiu: ' || coalesce(k, 'sem filhas'));
  perform teste.zera(); perform teste.estudo(1, 2); j := teste.volta('robo-1', 'ok', 0.10, teste.itens(2), false);
  f := f || teste.v((j -> 'cortada') = 'false', 'a leitura inteira: ' || j::text);
  -- vazia até o fim: sem mais páginas, inteira; com o fornecedor dizendo que há mais, cortada
  foreach k in array array['false', 'true'] loop
    perform teste.zera(); perform teste.estudo(1, 2); update coleta.config set vazias_max = 1; p := teste.pega();
    for i in 1 .. 2 loop c := teste.abre(p); j := teste.fecha(p, c, 'ok', 0.10, '[]', k::boolean); end loop;
    f := f || teste.v(j ->> 'efeito' = 'encerrada' and j ->> 'cortada' = k, format('vazia, há mais = %s: %s', k, j));
  end loop;
  -- a página que a resposta atrasada já leu, com mais adiante e no limite
  perform teste.zera(); perform teste.estudo(1, 1); p := teste.pega('robo-1'); c := teste.abre(p); perform teste.vence(1);
  p2 := teste.pega('robo-2'); c2 := teste.abre(p2); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(2), true); j := teste.fecha(p2, c2, 'falhou', 0);
  f := f || teste.v(j ->> 'efeito' = 'encerrada' and (j -> 'cortada')::boolean, 'a aproveitada: ' || j::text);
  perform teste.anota('s2', f);
exception when others then perform teste.anota('s2', 'erro: ' || sqlerrm); end $c$;

-- s3: a matéria que chegou uma vez com link e outra sem ele, com outro título, vira uma só quando o link aparece com esse título. Fica a do link,
--     com o que só a outra sabia, e a tarefa já lida passa a contar uma
do $c$ declare f text := ''; r record; t record; v bigint; m text; begin perform teste.zera(); perform teste.estudo(2, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Marca abre fábrica (atualizada)", "url": "https://jornala.example/m1"},
    {"veiculo": "Jornal A", "titulo": "Marca abre fábrica", "publicado_em": "2026-05-10", "data_texto": "há 2 dias"}, {"veiculo": "Jornal Z", "titulo": "Outra"}]');
  f := f || teste.v((select achados from coleta.tarefas where id = 1) = 3, 'o caso não montou');
  update coleta.achados set conferida_a_mao = true, resumo = 'Resumo.' where titulo = 'Marca abre fábrica';
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Marca abre fábrica", "url": "https://jornala.example/m1"}]');
  select count(*) as n, min(titulo) as titulo, min(publicado_em) as dia, min(data_texto) as texto, bool_and(conferida_a_mao) as conferida, min(resumo) as resumo,
         min(primeira_chamada) as primeira into t from coleta.achados where veiculo = 'Jornal A';
  f := f || teste.v(t.n = 1 and t.titulo like '%(atualizada)' and t.dia = '2026-05-10' and t.texto = 'há 2 dias' and t.conferida and t.resumo = 'Resumo.' and t.primeira = 1, 'a que ficou: ' || to_jsonb(t)::text);
  f := f || teste.v((select count(*) from coleta.achado_ocorrencias) = 4 and (select array_agg(achados order by id) from coleta.tarefas) = array[2, 1],
                    'as ocorrências ou a contagem das tarefas: ' || (select array_agg(achados order by id)::text from coleta.tarefas));
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias = 2 and r.sem_link = 1, 'o resultado: ' || to_jsonb(r)::text);
  -- na ordem inversa, o link chega com os dois títulos antes de ela voltar sem link: também é uma só
  perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Dois", "url": "https://jornala.example/m1"}, {"veiculo": "Jornal A", "titulo": "Um", "url": "https://jornala.example/m1"},
    {"veiculo": "Jornal A", "titulo": "Um"}]');
  f := f || teste.v((select count(*) = 1 and bool_and(url is not null) from coleta.achados), 'na ordem inversa: ' || (select jsonb_agg(to_jsonb(h) - 'impressao')::text from coleta.achados h));
  -- duas marcas, uma versão para cada. A que sai era de fora do período, e a que fica, sem data até aqui, sai da contagem das duas marcas
  perform teste.zera(); v := teste.duas_marcas();
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Um", "url": "https://jornala.example/m1"}, {"veiculo": "Jornal B", "titulo": "Da Alfa", "publicado_em": "2026-05-10"}]');
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Dois", "publicado_em": "2019-05-10"}, {"veiculo": "Jornal A", "titulo": "Dois", "url": "https://jornala.example/m1"}]');
  perform teste.sou('le@motim.cc');
  select string_agg(format('%s: %s matérias, %s fora, %s sem link, completo %s', x.marca_ordem, x.materias, x.fora_da_janela, x.sem_link, x.completo), '; ' order by x.marca_ordem) into m from coleta.resultado(v) x;
  perform teste.dono();
  f := f || teste.v(m = '0: 1 matérias, 1 fora, 1 sem link, completo t; 1: 0 matérias, 1 fora, 0 sem link, completo t', 'as duas marcas: ' || m);
  f := f || teste.v((select array_agg(achados order by id) from coleta.tarefas) = array[2, 1] and (select count(*) from coleta.achados) = 2, 'a contagem das tarefas das duas marcas: ' || (select array_agg(achados order by id)::text from coleta.tarefas));
  -- a que saiu era de fora do período, tudo numa resposta só
  perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Um", "url": "https://jornala.example/m1"}, {"veiculo": "Jornal A", "titulo": "Dois", "publicado_em": "2019-05-10"},
    {"veiculo": "Jornal A", "titulo": "Dois", "url": "https://jornala.example/m1"}]');
  f := f || teste.v((select count(*) = 1 and bool_and(fora_da_janela and publicado_em = '2019-05-10') from coleta.achados), 'a de fora: ' || (select jsonb_agg(to_jsonb(h) - 'impressao')::text from coleta.achados h));
  -- o mesmo título em outra data não é a mesma matéria, mesmo quando o link volta sem data
  perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2026-03-01", "url": "https://jornala.example/marco"},
    {"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2026-05-10"}, {"veiculo": "Jornal A", "titulo": "Editorial", "url": "https://jornala.example/marco"}]');
  f := f || teste.v((select count(*) from coleta.achados) = 2, 'o editorial de maio sumiu no de março');
  perform teste.anota('s3', f);
exception when others then perform teste.anota('s3', 'erro: ' || sqlerrm); end $c$;

-- s4: duas matérias do período com o mesmo título e datas conhecidas e diferentes são duas, com link ou sem, em qualquer ordem, e cada uma guarda o que é dela
do $c$ declare f text := ''; r record; par jsonb; a jsonb := '{"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2026-03-01"}';
  b jsonb := '{"veiculo": "Jornal A", "titulo": "Editorial", "publicado_em": "2026-05-10"}'; link jsonb := '{"url": "https://jornala.example/maio/editorial"}'; begin
  foreach par in array array[jsonb_build_array(a, b || link), jsonb_build_array(b || link, a), jsonb_build_array(a, b), jsonb_build_array(b, a)] loop
    perform teste.zera(); perform teste.estudo(1, 1); perform teste.volta('robo-1', 'ok', 0.10, par || par);
    perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
    f := f || teste.v(r.materias = 2 and not exists (select 1 from coleta.achados where url is not null and publicado_em <> '2026-05-10'),
                      format('contou %s; gravado: %s', r.materias, (select jsonb_agg(jsonb_build_array(publicado_em, url)) from coleta.achados)));
  end loop;
  perform teste.anota('s4', f);
exception when others then perform teste.anota('s4', 'erro: ' || sqlerrm); end $c$;

-- s5: o endereço do buscador com usuário na frente, ou com ponto no fim do site, não entra como link; o de um jornal que só cita o buscador entra
do $c$ declare f text := ''; begin perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Um", "url": "https://x@www.google.com/url?q=abc"}, {"veiculo": "Jornal B", "titulo": "Dois", "url": "https://www.google.com./url?q=def"},
    {"veiculo": "Jornal C", "titulo": "Três", "url": "https://www.google.com@jornalc.example/m"}, {"veiculo": "Jornal D", "titulo": "Quatro", "url": "https://jornald.example/a@www.google.com/m"}]');
  f := f || teste.v((select array_agg(url is not null order by id) from coleta.achados) = array[false, false, true, true], 'os links: ' || (select string_agg(coalesce(url_canonica, '-'), ' ' order by id) from coleta.achados));
  perform teste.anota('s5', f);
exception when others then perform teste.anota('s5', 'erro: ' || sqlerrm); end $c$;

-- s6: veículo ou título que só tem caractere invisível é item sem veículo ou sem título, como no g6
do $c$ declare f text := ''; p jsonb; c jsonb; x jsonb; begin perform teste.zera(); perform teste.estudo(1, 1); p := teste.pega(); c := teste.abre(p);
  foreach x in array array[jsonb_build_object('veiculo', 'Jornal A', 'titulo', chr(8203) || ' ' || chr(173)), jsonb_build_object('veiculo', chr(65279), 'titulo', 'Um')] loop
    f := f || teste.v(teste.cod('coleta_robo', format('select coleta_interno.fechar_chamada(%s, %L, %L, 0.10, %L, false)', c ->> 'chamada', p ->> 'token', 'ok', jsonb_build_array(x))) = '22023', 'aceitou ' || x::text);
  end loop;
  perform teste.anota('s6', f);
exception when others then perform teste.anota('s6', 'erro: ' || sqlerrm); end $c$;

-- s7: data com hora vale pelo dia escrito nela (a de 2019 não conta no período); o que não é data vira "sem data" e não derruba a resposta
do $c$ declare f text := ''; v date[]; begin perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, (select jsonb_agg(jsonb_build_object('veiculo', 'Jornal ' || o, 'titulo', 'Um', 'publicado_em', x) order by o)
    from unnest(array['2019-05-10T12:00:00Z', '2026-05-10 23:30', '2026-05-10T00:00:00-03:00', ' 2026-05-10 ', '2026-02-30T10:00:00Z', '2026-05-10 e pouco', '10/05/2026']) with ordinality u(x, o)));
  select array_agg(publicado_em order by id) into v from coleta.achados;
  f := f || teste.v(v = array['2019-05-10', '2026-05-10', '2026-05-10', '2026-05-10', null, null, null]::date[], 'as datas: ' || v::text);
  f := f || teste.v((select array_agg(id) from coleta.achados where fora_da_janela) = array[1::bigint], 'só a de 2019 é de fora do período');
  perform teste.anota('s7', f);
exception when others then perform teste.anota('s7', 'erro: ' || sqlerrm); end $c$;

-- s8: o robô de verdade entra com o próprio papel, sem set role: o evento dele também não sai com o nome da conta que ele escreveu na sessão
do $c$ declare f text := ''; p jsonb; c jsonb; begin perform teste.zera(); perform teste.estudo(1, 1);
  perform set_config('session_authorization', 'coleta_robo', true);
  perform set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-000000000001"}', true);
  select x into p from coleta_interno.pegar('robo-1', 1) x limit 1;
  c := coleta_interno.abrir_chamada((p ->> 'tarefa')::bigint, (p ->> 'token')::uuid, 1);
  perform coleta_interno.fechar_chamada((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, 'ok', 0.50, '[{"veiculo": "Jornal A", "titulo": "Um"}]', false);
  perform set_config('session_authorization', 'postgres', true); perform teste.dono();
  f := f || teste.v((select count(*) = 3 and bool_and(por is null and por_email is null and robo is not null) from coleta.eventos where tipo in ('custo_acima_da_reserva', 'parado', 'concluido')),
                    'eventos do robô: ' || (select jsonb_agg(jsonb_build_array(tipo, por_email, robo))::text from coleta.eventos));
  perform teste.anota('s8', f);
exception when others then perform teste.anota('s8', 'erro: ' || sqlerrm); end $c$;

-- s9: dois estudos com a mesma matéria não se misturam; depois do fim do período é fora; o Google de outro país é buscador; veículo comprido não
--     derruba a resposta; hífen invisível não separa a mesma matéria; a conferida à mão sai do "sem link"
do $c$ declare f text := ''; a bigint; b bigint; na int; nb int; r record; begin perform teste.zera();
  a := teste.estudo(1, 1); b := teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, teste.itens(2)); perform teste.volta('robo-1', 'ok', 0.10, teste.itens(2));
  perform teste.sou('le@motim.cc'); select count(*) into na from coleta.listar_achados(a); select count(*) into nb from coleta.listar_achados(b); perform teste.dono();
  f := f || teste.v(na = 2 and nb = 2, format('os dois estudos listam %s e %s', na, nb));
  perform teste.zera(); perform teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, jsonb_build_array(
    jsonb_build_object('veiculo', 'Jornal A', 'titulo', 'Depois do fim', 'url', 'https://jornala.example/f', 'publicado_em', '2027-01-01'),
    jsonb_build_object('veiculo', 'Jornal B', 'titulo', 'Do buscador', 'url', 'https://www.google.com.br/url?q=x', 'publicado_em', '2026-01-01'),
    jsonb_build_object('veiculo', repeat('V', 250), 'titulo', 'Veículo comprido', 'url', 'https://jornalc.example/c', 'publicado_em', '2026-12-31'),
    jsonb_build_object('veiculo', 'Jornal D', 'titulo', 'Matéria', 'publicado_em', '2026-02-02'),
    jsonb_build_object('veiculo', 'Jornal D', 'titulo', 'Maté' || chr(173) || 'ria', 'publicado_em', '2026-02-02')));
  update coleta.achados set conferida_a_mao = true where veiculo = 'Jornal D';
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(1) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(r.materias = 3 and r.fora_da_janela = 1 and r.sem_link = 1, 'a contagem (esperado 3 matérias, 1 fora, 1 sem link): ' || to_jsonb(r)::text);
  perform teste.anota('s9', f);
exception when others then perform teste.anota('s9', 'erro: ' || sqlerrm); end $c$;

-- s10: sessão com objeto temporário é recusada. Fica por último: se a guarda faltar, a sessão segue com o esquema temporário
do $c$ declare f text := ''; m text; begin perform teste.zera(); perform teste.estudo(1, 1);
  m := teste.msg('coleta_robo', 'create temp table zz_teste (n int); select coleta_interno.pegar(''robo-1'', 1)');
  f := f || teste.v(m like '42501%objetos temporários%', 'a sessão com tabela temporária: ' || coalesce(m, 'aceita'));
  perform teste.anota('s10', f);
exception when others then perform teste.anota('s10', 'erro: ' || sqlerrm); end $c$;

select 'ENSAIO coleta_2: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
