-- Casos da saas_coleta_3 (MOT-533), uma sessão. Roda depois de 1_apoio.sql e 3_apoio_fila.sql; quem monta é o ensaio_3.py.
-- Só para o Postgres local descartável. Só dados INVENTADOS.

-- a linha do resumo, como o leitor a vê
create function teste.resumo(p_estudo bigint) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.sou('le@motim.cc'); select to_jsonb(x) into j from coleta.resumo_dos_estudos() x where x.id = p_estudo; perform teste.dono();
  return j;
end $$;
-- os três avisos da conta, em uma palavra cada: conta nova, ok, ou nada
create function teste.avisos(p_estudo bigint) returns text language sql as $$
  select concat_ws(' ', case when (j ->> 'precisa_de_conta_nova')::boolean then 'conta' end, case when (j ->> 'precisa_de_ok')::boolean then 'ok' end,
                   case when j ->> 'precisa_de_conta_nova' is null or j ->> 'precisa_de_ok' is null then 'nulo' end)
    from teste.resumo(p_estudo) j;
$$;
create function teste.inicia(p_estudo bigint) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(p_estudo); perform teste.dono();
  return j;
end $$;
-- conta nova e OK novo
create function teste.refaz(p_estudo bigint, p_aprovar boolean default true) returns void language plpgsql as $$
declare j jsonb;
begin
  perform teste.sou('pede@motim.cc'); j := coleta.planejar(p_estudo);
  if p_aprovar then
    perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(p_estudo, (j ->> 'estimativa')::bigint, (j ->> 'custo_maximo_usd')::numeric);
    if not (j ->> 'ok')::boolean then raise exception 'teste: a aprovação foi recusada: %', j; end if;
  end if;
  perform teste.dono();
end $$;

-- um estudo com duas buscas, nesta ordem na fila: geral custa mais que noticias
create function teste.duas(p_primeira text, p_segunda text, p_teto numeric) returns bigint language plpgsql as $$
declare e bigint; j jsonb;
begin
  perform teste.sou('pede@motim.cc');
  e := coleta.pedir_estudo('por_nome', 'Duas buscas', '2026-01-01', '2026-03-31', '["Marca Alfa"]',
    (select jsonb_agg(jsonb_build_object('marca', 0, 'termo', 'a', 'tipo', 'nome', 'busca', x.b, 'janelas', 'unica', 'paginas', 1) order by x.o)
       from unnest(array[p_primeira, p_segunda]) with ordinality x(b, o)));
  j := coleta.planejar(e); perform teste.sou('aprova@motim.cc'); j := coleta.aprovar(e, (j ->> 'estimativa')::bigint, p_teto);
  if not (j ->> 'ok')::boolean then raise exception 'teste: a aprovação foi recusada: %', j; end if;
  perform teste.inicia(e);
  return e;
end $$;
create function teste.proxima(p_estudo bigint) returns numeric language sql as $$ select (teste.resumo(p_estudo) ->> 'proxima_reserva_usd')::numeric $$;
create function teste.devolve(p jsonb, p_espera_s integer) returns void language plpgsql as $$
begin
  perform teste.papel('coleta_robo'); perform coleta_interno.devolver((p ->> 'tarefa')::bigint, (p ->> 'token')::uuid, p_espera_s); perform teste.dono();
end $$;
-- tudo o que o leitor vê de um estudo
create function teste.foto(p_estudo bigint) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.sou('le@motim.cc');
  select jsonb_build_object('resumo', (select to_jsonb(x) from coleta.resumo_dos_estudos() x where x.id = p_estudo), 'pedido', coleta.ler_pedido(p_estudo),
                            'achados', (select jsonb_agg(to_jsonb(x)) from coleta.listar_achados(p_estudo) x)) into j;
  perform teste.dono();
  return j;
end $$;

-- l1: quem executa, com que dono e com que search_path; e sem acesso é 42501
do $c$ declare f text := ''; s text; n int; q text; quem text; begin perform teste.zera(); perform teste.estudo(1, 1);
  select coalesce(string_agg(p.proname, ',' order by p.proname), '') into s from pg_proc p
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || teste.v(s = 'aprovar,cancelar,fechamento,gasto_do_mes,iniciar,ler_pedido,listar_achados,listar_estudos,listar_eventos,listar_tarefas,nivel_de_acesso,parar,pedir_estudo,planejar,prontidao,resultado,resumo_dos_estudos',
                    'a conta logada executa: ' || s);
  select count(*) into n from pg_proc p, unnest(array['public', 'anon', 'service_role']) r(papel)
   where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace) and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public, anon ou service_role');
  select count(*) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace)
     and not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false);
  f := f || teste.v(n = 0, n || ' funções sem o search_path fixo');
  select count(distinct p.proowner) into n from pg_proc p where p.pronamespace in ('coleta'::regnamespace, 'coleta_interno'::regnamespace);
  f := f || teste.v(n = 1, 'as funções têm ' || n || ' donos');
  select count(*) into n from pg_proc p where p.oid in ('coleta.prontidao()'::regprocedure, 'coleta.resumo_dos_estudos()'::regprocedure,
     'coleta.ler_pedido(bigint)'::regprocedure, 'coleta.listar_achados(bigint)'::regprocedure) and p.prosecdef and p.provolatile = 's';
  f := f || teste.v(n = 4, 'só ' || n || ' das 4 leituras são security definer e estáveis');
  foreach q in array array['select coleta.prontidao()', 'select * from coleta.resumo_dos_estudos()', 'select coleta.ler_pedido(1)', 'select * from coleta.listar_achados(1)'] loop
    f := f || teste.v(teste.cod('le@motim.cc', q) is null, 'o leitor não leu: ' || q);
    foreach quem in array array['membro@motim.cc', 'bloqueado@motim.cc', 'inativo@motim.cc', 'fora@exemplo.com', 'anon', 'service_role', 'coleta_robo'] loop
      f := f || teste.v(teste.cod(quem, q) = '42501', quem || ' leu: ' || q);
    end loop;
  end loop;
  f := f || teste.v(teste.cod('le@motim.cc', 'select coleta_interno.conta_vencida(1)') = '42501' and teste.cod('le@motim.cc', 'select coleta_interno.proxima_reserva(1)') = '42501', 'o leitor usou a peça interna');
  perform teste.anota('l1', f);
exception when others then perform teste.anota('l1', 'erro: ' || sqlerrm); end $c$;

-- l2: prontidão: só com fornecedor escolhido e as duas buscas dele ativas; o robô ainda não existe
do $c$ declare f text := ''; j jsonb; q text; certo boolean; begin
  for q, certo in values ('select 1', true), ('update coleta.config set fornecedor_de_busca = null', false),
      ($q$update coleta.operacoes set ativa = false where fornecedor = 'alfa' and operacao = 'busca_geral'$q$, false),
      ($q$delete from coleta.operacoes where fornecedor = 'alfa' and operacao = 'busca_noticias'$q$, false),
      ($q$update coleta.operacoes set ativa = false where fornecedor = 'beta'$q$, true),
      ($q$update coleta.operacoes set ativa = false, preco_usd = 0, reserva_usd = 0 where fornecedor = 'alfa' and operacao = 'busca_geral'$q$, false),
      ($q$update coleta.config set fornecedor_de_busca = 'sem_preco'$q$, false) loop
    perform teste.zera(); execute q;
    perform teste.sou('le@motim.cc'); j := coleta.prontidao(); perform teste.dono();
    f := f || teste.v(j = jsonb_build_object('fornecedor_pronto', certo, 'robo_ligado', false), q || ': ' || j::text);
  end loop;
  perform teste.anota('l2', f);
exception when others then perform teste.anota('l2', 'erro: ' || sqlerrm); end $c$;

-- l3: a linha do estudo, do pedido ao gasto em voo; a do mais novo vem primeiro, e "meu" é de quem está logado
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; s text; p jsonb; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  a := coleta.pedir_estudo('por_nome', 'Sem conta', '2026-01-01', '2026-03-31', '["Marca Alfa", "Aurora", "Beta"]', '[]'); perform teste.dono();
  b := teste.estudo(2, 3);
  j := teste.resumo(a);
  f := f || teste.v(j - 'pedido_em' - 'pedido_por_email' = jsonb_build_object('id', a, 'titulo', 'Sem conta', 'situacao', 'rascunho', 'parada_motivo', null, 'meu', false,
         'inicio', '2026-01-01', 'fim', '2026-03-31', 'marcas', jsonb_build_array('Marca Alfa', 'Aurora', 'Beta'), 'estimativa_id', null, 'custo_esperado_usd', null,
         'custo_maximo_usd', null, 'tarefas_da_conta', null, 'chamadas_max', null, 'estimativa_aprovada', false, 'precisa_de_conta_nova', false, 'precisa_de_ok', false,
         'autorizado_usd', null, 'gasto_usd', 0, 'buscas', 0, 'buscas_encerradas', 0, 'buscas_com_problema', 0, 'materias', null, 'materias_parciais', 0,
         'proxima_reserva_usd', null), 'sem conta: ' || j::text);
  f := f || teste.v(j ->> 'pedido_por_email' = 'pede@motim.cc' and j ->> 'pedido_em' is not null, 'quem pediu');
  perform teste.abre(teste.pega());
  j := teste.resumo(b);
  -- 2 tarefas x 3 páginas x 4 pedidos = 24 buscas de 0,20 no pior caso; 2 x 5 x 0,10 no provável
  f := f || teste.v(j @> '{"situacao": "rodando", "custo_esperado_usd": 1.0, "custo_maximo_usd": 4.8, "tarefas_da_conta": 2, "chamadas_max": 24, "estimativa_aprovada": true,
         "precisa_de_conta_nova": false, "precisa_de_ok": false, "autorizado_usd": 4.8, "gasto_usd": 0.2, "buscas": 2, "buscas_encerradas": 0, "materias": null, "materias_parciais": 0}',
         'rodando: ' || j::text);
  f := f || teste.v((j ->> 'estimativa_id')::bigint = (select estimativa_id from coleta.estudos where id = b), 'a conta vigente');
  perform teste.sou('pede@motim.cc'); select string_agg(x.id || ':' || x.meu, ' ' order by o) into s from (select *, row_number() over () as o from coleta.resumo_dos_estudos()) x; perform teste.dono();
  f := f || teste.v(s = b || ':true ' || a || ':true', 'a ordem ou o dono: ' || s);
  -- pedido enviado e sem resposta: conta o maior entre a reserva (0,12) e o que o fornecedor disse no envio
  for s in select unnest(array['0.05', '0.15']) loop
    perform teste.zera(); perform teste.beta(); a := teste.estudo(1, 1); p := teste.pega(); perform teste.envia(p, teste.abre(p), 'pedido-1', s::numeric);
    j := teste.resumo(a); f := f || teste.v((j ->> 'gasto_usd')::numeric = greatest(s::numeric, 0.12), format('enviado por %s: %s', s, j ->> 'gasto_usd'));
  end loop;
  perform teste.anota('l3', f);
exception when others then perform teste.anota('l3', 'erro: ' || sqlerrm); end $c$;

-- l4: o preço subiu: pede conta nova, e iniciar recusa; preço que cai não pede; e com a conta refeita e aprovada, anda
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1, null, 'estimado');
  f := f || teste.v(teste.avisos(e) = 'ok', 'com a conta feita: ' || teste.avisos(e));
  update coleta.operacoes set reserva_usd = 0.19 where fornecedor = 'alfa';
  f := f || teste.v(teste.avisos(e) = 'ok', 'com o preço menor: ' || teste.avisos(e));
  update coleta.operacoes set reserva_usd = 0.21 where fornecedor = 'alfa';
  j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = 'conta ok' and j ->> 'motivo' = 'preco_mudou', format('com o preço maior: %s, iniciar %s', teste.avisos(e), j));
  perform teste.refaz(e); j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '' and (j ->> 'ok')::boolean, format('refeita: %s, iniciar %s', teste.avisos(e), j));
  perform teste.anota('l4', f);
exception when others then perform teste.anota('l4', 'erro: ' || sqlerrm); end $c$;

-- l5: custo acima da reserva: pede conta nova; feita a conta, pede só o OK; dado o OK, nada. Autorizado = o que o OK antigo gastou + o teto novo
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(2, 1);
  perform teste.volta('robo-1', 'ok', 0.50, teste.itens(1));
  j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = 'conta' and j ->> 'motivo' = 'sem_aprovacao', format('depois do estouro: %s, iniciar %s', teste.avisos(e), j));
  perform teste.refaz(e, false); j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = 'ok' and j ->> 'motivo' = 'sem_aprovacao', format('com a conta nova: %s, iniciar %s', teste.avisos(e), j));
  f := f || teste.v((teste.resumo(e) ->> 'autorizado_usd')::numeric = 0.50, 'sem OK vigente, autorizado: ' || (teste.resumo(e) ->> 'autorizado_usd'));
  perform teste.refaz(e); j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '' and (j ->> 'ok')::boolean, format('com o OK novo: %s, iniciar %s', teste.avisos(e), j));
  j := teste.resumo(e);  -- falta uma busca de 1 página: 4 pedidos de 0,20
  f := f || teste.v((j ->> 'autorizado_usd')::numeric = 1.30 and (j ->> 'gasto_usd')::numeric = 0.50, 'o autorizado: ' || j::text);
  -- estudo de custo zero: roda sem OK; se um custo aparece, pede conta nova e depois OK, mesmo com a conta em zero
  perform teste.zera(); perform teste.gratis(); e := teste.estudo_gratis(2);
  j := teste.resumo(e);
  f := f || teste.v(teste.avisos(e) = '' and not (j ->> 'estimativa_aprovada')::boolean and j ->> 'autorizado_usd' is null, 'custo zero: ' || j::text);
  perform teste.volta('robo-1', 'ok', 0.10, teste.itens(1));
  f := f || teste.v(teste.avisos(e) = 'conta ok', 'custo zero que cobrou: ' || teste.avisos(e));
  perform teste.refaz(e, false);
  f := f || teste.v(teste.avisos(e) = 'ok' and teste.inicia(e) ->> 'motivo' = 'sem_aprovacao', 'custo zero com conta nova: ' || teste.avisos(e));
  perform teste.refaz(e);
  f := f || teste.v(teste.avisos(e) = '' and (teste.inicia(e) ->> 'ok')::boolean and (teste.resumo(e) ->> 'autorizado_usd')::numeric = 0, 'custo zero com OK de zero: ' || teste.avisos(e));
  perform teste.anota('l5', f);
exception when others then perform teste.anota('l5', 'erro: ' || sqlerrm); end $c$;

-- l6: o que resta do OK: não cabe a próxima busca da fila = conta nova, e retomar não anda; cabe justo = nada, e anda
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; begin
  perform teste.zera(); e := teste.estudo(3, 1, 0.39);
  perform teste.volta('robo-1', 'ok', 0.20, teste.itens(1));
  f := f || teste.v(teste.avisos(e) = 'conta', 'restam 0,19 para 0,20: ' || teste.avisos(e));
  j := teste.volta('robo-1', 'ok', 0.20); f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo', 'a fila andou: ' || j::text);
  j := teste.inicia(e); c := teste.volta('robo-1', 'ok', 0.20);
  f := f || teste.v((j ->> 'ok')::boolean and c ->> 'motivo' = 'teto_do_estudo' and teste.avisos(e) = 'conta', format('retomado: %s, %s', j, c));
  perform teste.refaz(e); perform teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '' and teste.volta('robo-1', 'ok', 0.20) ->> 'efeito' = 'repetir', 'depois da conta nova: ' || teste.avisos(e));
  perform teste.zera(); e := teste.estudo(3, 1, 0.40);
  perform teste.volta('robo-1', 'ok', 0.20, teste.itens(1));
  f := f || teste.v(teste.avisos(e) = '', 'restam 0,20 para 0,20: ' || teste.avisos(e));
  j := teste.volta('robo-1', 'ok', 0.20); f := f || teste.v(j ->> 'efeito' = 'repetir', 'cabia justo, e a fila parou: ' || j::text);
  -- a próxima da fila: resta para a de notícias (0,12), que vem primeiro, e não para a geral (0,24)
  perform teste.zera(); perform teste.beta(); e := teste.duas('noticias', 'geral', 0.12);
  f := f || teste.v(teste.avisos(e) = '', 'cabe a próxima: ' || teste.avisos(e));
  -- pedido já enviado não precisa de reserva nova: a resposta se busca pelo id
  p := teste.pega(); perform teste.envia(p, teste.abre(p), 'pedido-1', 0.06); perform teste.devolve(p, 0);
  f := f || teste.v(teste.avisos(e) = '', 'com o pedido enviado: ' || teste.avisos(e));
  p := teste.pega(); c := teste.abre(p);
  perform teste.fecha(p, c, 'ok', 0.06, teste.itens(1));
  f := f || teste.v(teste.avisos(e) = 'conta', 'resta 0,06 para a geral: ' || teste.avisos(e));
  -- a busca aberta na mão do robô não precisa de reserva nova; se ele some, precisa, e a fila para
  perform teste.zera(); e := teste.estudo(1, 1, 0.39); p := teste.pega(); perform teste.abre(p);
  f := f || teste.v(teste.avisos(e) = '', 'com a busca em voo: ' || teste.avisos(e));
  perform teste.vence(1);
  f := f || teste.v(teste.avisos(e) = 'conta', 'com o robô sumido: ' || teste.avisos(e));
  j := teste.abre(teste.pega('robo-2'));
  f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo' and teste.avisos(e) = 'conta', 'a fila andou sem o robô: ' || j::text);
  -- a página que uma resposta atrasada já leu não é paga de novo, mesmo com o segundo robô sumido
  perform teste.zera(); e := teste.estudo(1, 1, 0.45); p := teste.pega(); c := teste.abre(p); perform teste.vence(1);
  perform teste.abre(teste.pega('robo-2')); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(1)); perform teste.vence(1);
  f := f || teste.v(teste.avisos(e) = '', 'com a página já lida: ' || teste.avisos(e));
  j := teste.abre(teste.pega('robo-3'));
  f := f || teste.v(j ->> 'motivo' = 'pagina_ja_lida' and (select situacao = 'concluido' from coleta.estudos), 'a página já lida: ' || j::text);
  -- a página lida que diz que há mais: a seguinte precisa de reserva, a não ser que a tarefa já esteja no limite de páginas
  for paginas in 1 .. 2 loop
    perform teste.zera(); e := teste.estudo(1, paginas, 0.45); p := teste.pega(); c := teste.abre(p); perform teste.vence(1);
    perform teste.abre(teste.pega('robo-2')); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(1), true); perform teste.vence(1);
    f := f || teste.v(teste.avisos(e) = case paginas when 1 then '' else 'conta' end, format('lida e com mais, limite de %s: %s', paginas, teste.avisos(e)));
    p := teste.pega('robo-3'); j := teste.abre(p); if paginas = 2 then j := teste.abre(p); end if;
    f := f || teste.v(j ->> 'motivo' = case paginas when 1 then 'pagina_ja_lida' else 'teto_do_estudo' end, format('limite de %s, a fila: %s', paginas, j));
  end loop;
  perform teste.anota('l6', f);
exception when others then perform teste.anota('l6', 'erro: ' || sqlerrm); end $c$;

-- l7: o que não pede conta nova: o limite do mês, e estudo sem nada por buscar, concluído ou cancelado, mesmo com o preço maior
do $c$ declare f text := ''; e bigint; j jsonb; begin perform teste.zera();
  e := teste.estudo(1, 1, null, 'aprovado'); update coleta.config set limite_mensal_usd = 0.10;
  j := teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '' and j ->> 'motivo' = 'limite_mensal', format('limite do mês: %s, iniciar %s', teste.avisos(e), j));
  perform teste.zera(); e := teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.50, teste.itens(1)); update coleta.operacoes set reserva_usd = 9;
  f := f || teste.v((select situacao from coleta.estudos) = 'concluido' and teste.avisos(e) = '', 'concluído com o custo acima da reserva: ' || teste.avisos(e));
  perform teste.zera(); e := teste.estudo(2, 1); update coleta.operacoes set reserva_usd = 9;
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(e); perform teste.dono();
  j := teste.resumo(e);
  f := f || teste.v(teste.avisos(e) = '' and j @> '{"situacao": "cancelado", "buscas": 2, "buscas_encerradas": 2, "buscas_com_problema": 0, "materias": null}', 'cancelado: ' || j::text);
  perform teste.anota('l7', f);
exception when others then perform teste.anota('l7', 'erro: ' || sqlerrm); end $c$;

-- l8: a contagem: igual à de coleta.resultado, sem a mãe dividida e sem a matéria de fora; número só com tudo lido inteiro
do $c$ declare f text := ''; e bigint; p jsonb; c jsonb; j jsonb; r record; fim text; begin
  perform teste.zera(); e := teste.estudo(2, 1);
  perform teste.volta('robo-1', 'ok', 0.10, teste.itens(3) || '[{"veiculo": "Jornal Z", "titulo": "Antiga", "publicado_em": "2019-05-10"}]');
  j := teste.resumo(e);
  f := f || teste.v(j @> '{"buscas": 2, "buscas_encerradas": 1, "buscas_com_problema": 0, "materias": null, "materias_parciais": 3}', 'pela metade: ' || j::text);
  perform teste.volta('robo-1', 'ok', 0.10, teste.itens(4));  -- três são as mesmas
  j := teste.resumo(e);
  perform teste.sou('le@motim.cc'); select * into r from coleta.resultado(e) x where x.marca_ordem = 0; perform teste.dono();
  f := f || teste.v(j @> '{"situacao": "concluido", "buscas_encerradas": 2, "materias": 4, "materias_parciais": 4}' and r.materias = 4, format('tudo lido: %s, resultado %s', j, r.materias));
  -- um fim que não é leitura inteira: nulo, nunca zero
  foreach fim in array array['recusada', 'falhou', 'cortada', 'suspeita'] loop
    perform teste.zera(); update coleta.config set tentativas_max = 1, vazias_max = case when fim = 'suspeita' then 0 else 3 end; e := teste.estudo(1, 1);
    perform teste.volta('robo-1', case when fim in ('recusada', 'falhou') then fim else 'ok' end, 0.10, case when fim = 'cortada' then teste.itens(2) else '[]' end, fim = 'cortada');
    j := teste.resumo(e);
    f := f || teste.v(j @> '{"buscas": 1, "buscas_encerradas": 1, "buscas_com_problema": 1, "materias": null}', fim || ': ' || j::text);
  end loop;
  -- vazio confirmado é zero de verdade
  perform teste.zera(); e := teste.estudo(1, 1); p := teste.pega();
  for i in 1 .. 4 loop c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, '[]'); end loop;
  j := teste.resumo(e);
  f := f || teste.v(j @> '{"buscas_com_problema": 0, "materias": 0}', 'vazio confirmado: ' || j::text);
  -- dividida: contam as filhas, e não o que a mãe leu
  perform teste.zera(); e := teste.estudo(1, 3); p := teste.pega(); c := teste.abre(p); perform teste.fecha(p, c, 'ok', 0.10, teste.itens(3, 'Da mãe'), true);
  perform teste.papel('coleta_robo'); perform coleta_interno.dividir_tarefa((p ->> 'tarefa')::bigint, (p ->> 'token')::uuid,
    '[{"de": "2026-01-01", "ate": "2026-06-30"}, {"de": "2026-07-01", "ate": "2026-12-31"}]'); perform teste.dono();
  for i in 1 .. 2 loop perform teste.volta('robo-1', 'ok', 0.10, teste.itens(1, 'Filha ' || i)); end loop;
  j := teste.resumo(e);
  f := f || teste.v(j @> '{"buscas": 2, "buscas_encerradas": 2, "materias": 2, "materias_parciais": 2}' and (j ->> 'gasto_usd')::numeric = 0.30, 'dividida: ' || j::text);
  perform teste.anota('l8', f);
exception when others then perform teste.anota('l8', 'erro: ' || sqlerrm); end $c$;

-- l9: o pedido volta no formato que pedir_estudo recebe: pedir de novo com ele dá o mesmo pedido
do $c$ declare f text := ''; a bigint; b bigint; j jsonb; k jsonb; begin perform teste.zera();
  perform teste.sou('pede@motim.cc');
  a := coleta.pedir_estudo('por_nome', 'Ida e volta', '2026-02-03', '2026-08-04', '["Marca Alfa", "Zeta", "Aurora"]',
    '[{"marca": 2, "termo": "Aurora Verde", "tipo": "variacao", "busca": "geral", "janelas": "unica", "paginas": 2, "excluir": ["hotel", "novela"]},
      {"marca": 0, "termo": "Marca Alfa", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 5}]');
  perform teste.sou('le@motim.cc'); j := coleta.ler_pedido(a);
  f := f || teste.v(j = '{"tipo": "por_nome", "titulo": "Ida e volta", "inicio": "2026-02-03", "fim": "2026-08-04", "marcas": ["Marca Alfa", "Zeta", "Aurora"], "consultas": [
      {"marca": 2, "termo": "Aurora Verde", "tipo": "variacao", "busca": "geral", "janelas": "unica", "paginas": 2, "excluir": ["hotel", "novela"]},
      {"marca": 0, "termo": "Marca Alfa", "tipo": "nome", "busca": "noticias", "janelas": "mensal", "paginas": 5, "excluir": []}]}', 'o pedido: ' || j::text);
  perform teste.sou('pede@motim.cc');
  b := coleta.pedir_estudo(j ->> 'tipo', j ->> 'titulo', (j ->> 'inicio')::date, (j ->> 'fim')::date, j -> 'marcas', j -> 'consultas'); k := coleta.ler_pedido(b);
  f := f || teste.v(k = j and b <> a, 'a volta: ' || k::text);
  a := coleta.pedir_estudo('por_nome', 'Sem consulta', '2026-02-03', '2026-08-04', '["Marca Alfa"]'); k := coleta.ler_pedido(a); perform teste.dono();
  f := f || teste.v(k -> 'consultas' = '[]', 'sem consulta: ' || k::text);
  f := f || teste.v(teste.cod('le@motim.cc', 'select coleta.ler_pedido(999)') = '22023' and teste.cod('le@motim.cc', 'select coleta.ler_pedido(null)') = '22023', 'estudo inexistente');
  perform teste.anota('l9', f);
exception when others then perform teste.anota('l9', 'erro: ' || sqlerrm); end $c$;

-- l10: a matéria de fora do período vem marcada, e as outras colunas são as de antes, na mesma ordem
do $c$ declare f text := ''; e bigint; s text; begin perform teste.zera(); e := teste.estudo(1, 1);
  perform teste.volta('robo-1', 'ok', 0.10, '[{"veiculo": "Jornal A", "titulo": "Do período", "publicado_em": "2026-05-10"}, {"veiculo": "Jornal A", "titulo": "Antiga", "publicado_em": "2019-05-10"},
    {"veiculo": "Jornal A", "titulo": "Sem data"}]');
  perform teste.sou('le@motim.cc'); select string_agg(x.titulo || ':' || x.fora_do_periodo || ':' || x.marcas::text, ' ') into s from coleta.listar_achados(e) x; perform teste.dono();
  f := f || teste.v(s = 'Do período:false:{0} Antiga:true:{0} Sem data:false:{0}', 'as matérias: ' || s);
  select pg_get_function_result('coleta.listar_achados(bigint)'::regprocedure) into s;
  f := f || teste.v(s = 'TABLE(id bigint, veiculo text, titulo text, publicado_em date, data_texto text, url text, resumo text, conferida_a_mao boolean, marcas smallint[], fora_do_periodo boolean)', 'as colunas: ' || s);
  perform teste.anota('l10', f);
exception when others then perform teste.anota('l10', 'erro: ' || sqlerrm); end $c$;

-- l11: quem decide é a próxima busca que a fila entrega, e não a mais barata: senão retomar para sempre no mesmo ponto, sem aviso
do $c$ declare f text := ''; e bigint; j jsonb; p jsonb; p2 jsonb; c jsonb; c2 jsonb; begin
  -- a geral (0,24) vem antes da de notícias (0,12), e o OK é de 0,20
  perform teste.zera(); perform teste.beta(); e := teste.duas('geral', 'noticias', 0.20);
  for i in 1 .. 2 loop
    f := f || teste.v(teste.avisos(e) = 'conta', format('a cara primeiro, volta %s: %s', i, teste.avisos(e)));
    j := teste.abre(teste.pega()); f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo', 'a cara primeiro, a fila: ' || j::text);
    f := f || teste.v(teste.avisos(e) = 'conta', format('a cara primeiro, parado, volta %s: %s', i, teste.avisos(e)));
    perform teste.inicia(e);
  end loop;
  perform teste.abre(teste.pega()); perform teste.refaz(e); perform teste.inicia(e); j := teste.abre(teste.pega());
  f := f || teste.v((j ->> 'ok')::boolean and teste.avisos(e) = '', format('com a conta nova: %s %s', j, teste.avisos(e)));
  -- mesmo preço: a segunda já foi enviada, e a primeira precisa da página 2, que o OK não paga
  perform teste.zera(); perform teste.beta(); e := teste.estudo(2, 3, 0.30); p := teste.pega(); p2 := teste.pega('robo-2'); c := teste.abre(p); c2 := teste.abre(p2);
  perform teste.envia(p, c, 'pedido-1', 0.12); perform teste.envia(p2, c2, 'pedido-2', 0.12); perform teste.devolve(p2, 0);
  perform teste.fecha(p, c, 'ok', 0.12, teste.itens(2), true);
  j := teste.abre(p);
  f := f || teste.v(teste.avisos(e) = 'conta', 'falta a página 2 da primeira: ' || teste.avisos(e));
  perform teste.inicia(e); c := teste.abre(teste.pega());
  f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo' and c ->> 'motivo' = 'teto_do_estudo' and teste.avisos(e) = 'conta', format('retomado: %s, %s, %s', j, c, teste.avisos(e)));
  -- a primeira foi enviada e está em espera: a fila entrega a segunda, que não cabe. Acabada a espera, a primeira anda sem reserva nova
  perform teste.zera(); perform teste.beta(); e := teste.estudo(2, 1, 0.20); p := teste.pega(); perform teste.envia(p, teste.abre(p), 'pedido-1', 0.12); perform teste.devolve(p, 3600);
  f := f || teste.v(teste.avisos(e) = 'conta', 'a primeira em espera: ' || teste.avisos(e));
  j := teste.abre(teste.pega()); perform teste.inicia(e); c := teste.abre(teste.pega());
  f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo' and c ->> 'motivo' = 'teto_do_estudo' and teste.avisos(e) = 'conta', format('em espera, retomado: %s, %s, %s', j, c, teste.avisos(e)));
  perform teste.sem_espera(); perform teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '', 'acabou a espera: ' || teste.avisos(e));
  j := teste.abre(teste.pega()); f := f || teste.v(j ->> 'id_externo' = 'pedido-1', 'acabou a espera, a fila: ' || j::text);
  -- a primeira está na mão de um robô vivo: a fila entrega a segunda, que não cabe. Fechada a primeira por menos que a reserva, cabe
  perform teste.zera(); perform teste.beta(); e := teste.estudo(2, 1, 0.20); p := teste.pega(); c2 := teste.abre(p); perform teste.envia(p, c2, 'pedido-1', 0.06);
  f := f || teste.v(teste.avisos(e) = 'conta', 'a primeira na mão: ' || teste.avisos(e));
  j := teste.abre(teste.pega('robo-2')); perform teste.inicia(e); c := teste.abre(teste.pega('robo-2'));
  f := f || teste.v(j ->> 'motivo' = 'teto_do_estudo' and c ->> 'motivo' = 'teto_do_estudo' and teste.avisos(e) = 'conta', format('na mão, retomado: %s, %s, %s', j, c, teste.avisos(e)));
  -- o aviso vale para o momento da leitura: ainda parado, ele apaga quando a primeira fecha
  f := f || teste.v((select situacao from coleta.estudos) = 'parado' and teste.proxima(e) = 0.12, 'parado, com a primeira na mão: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  perform teste.fecha(p, c2, 'ok', 0.06, teste.itens(1));
  f := f || teste.v((select situacao from coleta.estudos) = 'parado' and teste.avisos(e) = '' and teste.proxima(e) = 0.12, 'parado, fechada a primeira: ' || teste.avisos(e));
  perform teste.inicia(e);
  f := f || teste.v(teste.avisos(e) = '' and (teste.abre(teste.pega('robo-2')) ->> 'ok')::boolean, 'fechada a primeira: ' || teste.avisos(e));
  -- o pedido enviado que passou do prazo de resposta: com o estudo rodando, a fila o dá como perdido e reserva outro; parado, retomar o busca pelo id
  for parado in 0 .. 1 loop
    perform teste.zera(); perform teste.beta(); e := teste.estudo(1, 1, 0.20); p := teste.pega(); perform teste.envia(p, teste.abre(p), 'pedido-1', 0.12); perform teste.devolve(p, 0);
    update coleta.chamadas set enviada_em = clock_timestamp() - interval '7 hours';
    if parado = 1 then perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono(); end if;
    f := f || teste.v(teste.avisos(e) = case parado when 1 then '' else 'conta' end, format('pedido vencido, parado %s: %s', parado, teste.avisos(e)));
    if parado = 1 then perform teste.inicia(e); end if;
    j := teste.abre(teste.pega());
    f := f || teste.v(case parado when 1 then j ->> 'id_externo' = 'pedido-1' else j ->> 'motivo' = 'teto_do_estudo' end, format('pedido vencido, parado %s, a fila: %s', parado, j));
  end loop;
  -- todas em espera: vale a que acorda antes
  perform teste.zera(); perform teste.beta(); e := teste.duas('geral', 'noticias', 0.20);
  p := teste.pega(); p2 := teste.pega('robo-2'); perform teste.devolve(p, 3600); perform teste.devolve(p2, 60);
  f := f || teste.v(teste.avisos(e) = '', 'a barata acorda antes: ' || teste.avisos(e));
  perform teste.sem_espera(); p := teste.pega(); p2 := teste.pega('robo-2'); perform teste.devolve(p, 60); perform teste.devolve(p2, 3600);
  f := f || teste.v(teste.avisos(e) = 'conta', 'a cara acorda antes: ' || teste.avisos(e));
  -- o robô novo pegou a tarefa do que sumiu com a busca aberta: vai abrir outra, e precisa de reserva
  perform teste.zera(); e := teste.estudo(1, 1, 0.39); perform teste.abre(teste.pega()); perform teste.vence(1); perform teste.pega('robo-2');
  f := f || teste.v(teste.avisos(e) = 'conta', 'com o robô novo: ' || teste.avisos(e));
  perform teste.anota('l11', f);
exception when others then perform teste.anota('l11', 'erro: ' || sqlerrm); end $c$;

-- l12: com dois estudos cheios, cada leitura mostra só o seu: o segundo não muda nada do primeiro, e não recebe nada dele
do $c$ declare f text := ''; a bigint; b bigint; antes jsonb; j jsonb; begin
  perform teste.zera(); perform teste.beta(); a := teste.estudo(2, 1, 0.30);
  perform teste.volta('robo-1', 'ok', 0.06, teste.itens(2)); perform teste.abre(teste.pega());  -- a segunda fica em voo, na mão do robô
  antes := teste.foto(a);
  f := f || teste.v(antes -> 'resumo' @> '{"gasto_usd": 0.18, "autorizado_usd": 0.30, "buscas": 2, "buscas_encerradas": 1, "materias": null, "materias_parciais": 2, "precisa_de_conta_nova": false, "proxima_reserva_usd": 0}'
                    and jsonb_array_length(antes -> 'achados') = 2, 'o primeiro, sozinho: ' || antes::text);
  update coleta.config set fornecedor_de_busca = 'alfa'; b := teste.estudo(3, 1, 0.39);
  -- duas buscas da mesma marca acham a mesma matéria, e as matérias são as mesmas do primeiro estudo
  perform teste.volta('robo-2', 'ok', 0.10, teste.itens(3)); perform teste.volta('robo-2', 'ok', 0.10, teste.itens(1));
  f := f || teste.v(teste.foto(a) = antes, 'o segundo mudou o primeiro: ' || teste.foto(a)::text);
  j := teste.foto(b);
  f := f || teste.v(j -> 'resumo' @> '{"gasto_usd": 0.20, "autorizado_usd": 0.39, "buscas": 3, "buscas_encerradas": 2, "materias": null, "materias_parciais": 3, "precisa_de_conta_nova": true, "proxima_reserva_usd": 0.20}'
                    and jsonb_path_query_array(j, '$.achados[*].marcas') = '[[0], [0], [0]]', 'o segundo: ' || j::text);
  perform teste.anota('l12', f);
exception when others then perform teste.anota('l12', 'erro: ' || sqlerrm); end $c$;

-- l13: quanto a próxima busca da fila vai reservar: zero se ela segue sem reserva nova, nulo se não há nada por buscar
do $c$ declare f text := ''; e bigint; p jsonb; begin
  perform teste.zera(); perform teste.beta(); e := teste.duas('geral', 'noticias', 1.00);
  f := f || teste.v(teste.proxima(e) = 0.24, 'a cara primeiro: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  p := teste.pega(); perform teste.envia(p, teste.abre(p), 'pedido-1', 0.12);
  f := f || teste.v(teste.proxima(e) = 0.12, 'a primeira na mão do robô: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  perform teste.devolve(p, 0);
  f := f || teste.v(teste.proxima(e) = 0, 'a primeira já enviada: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  perform teste.devolve(teste.pega(), 3600); perform teste.sou('pede@motim.cc'); perform coleta.parar(e); perform teste.dono();
  f := f || teste.v(teste.proxima(e) = 0.12, 'a primeira em espera, e o estudo parado a pedido: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  perform teste.sou('pede@motim.cc'); perform coleta.cancelar(e); perform teste.dono();
  f := f || teste.v(teste.proxima(e) is null, 'cancelado: ' || teste.proxima(e));
  perform teste.zera(); e := teste.estudo(1, 1, null, 'estimado');
  f := f || teste.v(teste.proxima(e) = 0.20, 'com conta e sem OK: ' || coalesce(teste.proxima(e)::text, 'nulo'));
  perform teste.zera(); e := teste.estudo(1, 1); perform teste.volta('robo-1', 'ok', 0.10, teste.itens(1));
  f := f || teste.v((select situacao from coleta.estudos) = 'concluido' and teste.proxima(e) is null, 'concluído: ' || teste.proxima(e));
  perform teste.anota('l13', f);
exception when others then perform teste.anota('l13', 'erro: ' || sqlerrm); end $c$;

select 'ENSAIO coleta_3: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
