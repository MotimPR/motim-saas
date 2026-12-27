-- Apoio do ensaio da saas_coleta_2 (MOT-533), depois do 1_apoio.sql: os atalhos do robô e das corridas. Só para o Postgres local
-- descartável. Só dados INVENTADOS.

-- a0: o que a migração deixa na config, lido antes de semear
truncate teste.r;
insert into teste.r
select 'a0', case when (select count(*) = 1 and bool_and(limite_mensal_usd = 150 and fornecedor_de_busca is null and prazo_da_tarefa = interval '10 minutes'
                               and tentativas_max = 4 and vazias_max = 3 and perdidas_max = 2 and resposta_max = interval '6 hours' and not guardar_resposta_crua) from coleta.config)
                   and not exists (select 1 from coleta.operacoes) and not exists (select 1 from coleta.chamadas) and not exists (select 1 from coleta.tarefas)
                  then 'ok' else 'FALHOU: a config ou as tabelas não ficaram como a migração promete' end;

-- como o do 1_apoio.sql, com as tabelas da parte 2
create or replace function teste.zera() returns void language plpgsql as $$
declare t text; q record;
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('session_replication_role', 'replica', true);
  foreach t in array array['coleta.achado_ocorrencias', 'coleta.achados', 'coleta.chamadas', 'coleta.tarefas', 'coleta.eventos', 'coleta.aprovacoes',
      'coleta.estimativas', 'coleta.estudo_consultas', 'coleta.estudo_marcas', 'coleta.estudos', 'coleta.gastos_fixos', 'coleta.operacoes',
      'coleta.acessos', 'coleta.config'] loop
    execute 'delete from ' || t;
  end loop;
  for q in select c.oid::regclass as seq from pg_class c where c.relkind = 'S' and c.relnamespace = 'coleta'::regnamespace loop
    perform setval(q.seq, 1, false);
  end loop;
  perform teste.semente();
  perform set_config('session_replication_role', 'origin', true);
end $$;

-- um fornecedor de custo zero, e um estudo dele iniciado sem aprovação
create function teste.gratis() returns void language sql as $$
  insert into coleta.operacoes (fornecedor, operacao, modo, preco_usd, reserva_usd) values ('zero', 'busca_noticias', 'na_hora', 0, 0);
  update coleta.config set fornecedor_de_busca = 'zero';
$$;
create function teste.estudo_gratis(p_consultas integer) returns bigint language plpgsql as $$
declare v_id bigint; j jsonb;
begin
  v_id := teste.estudo(p_consultas, 1, null, 'estimado');
  perform teste.sou('pede@motim.cc'); j := coleta.iniciar(v_id); perform teste.dono();
  if not (j ->> 'ok')::boolean then raise exception 'teste: o início foi recusado: %', j; end if;
  return v_id;
end $$;

-- um estudo rodando com duas marcas e uma busca de uma página para cada
create function teste.duas_marcas() returns bigint language plpgsql as $$
declare v_id bigint; j jsonb;
begin
  perform teste.sou('pede@motim.cc');
  v_id := coleta.pedir_estudo('por_nome', 'Duas marcas', '2026-01-01', '2026-12-31', '["Marca Alfa", "Marca Beta"]',
    '[{"marca": 0, "termo": "marca alfa", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1},
      {"marca": 1, "termo": "marca beta", "tipo": "nome", "busca": "noticias", "janelas": "unica", "paginas": 1}]');
  j := coleta.planejar(v_id);
  perform teste.sou('aprova@motim.cc'); perform coleta.aprovar(v_id, (j ->> 'estimativa')::bigint, 1.60);
  perform teste.sou('pede@motim.cc'); perform coleta.iniciar(v_id); perform teste.dono();
  return v_id;
end $$;

-- A mensagem do erro de um comando rodado por quem; nulo = sem erro.
create function teste.msg(p_quem text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin
    if p_quem like '%@%' then perform teste.sou(p_quem); else perform teste.papel(p_quem); end if;
    execute p_sql;
  exception when others then v := sqlstate || ' ' || sqlerrm;
  end;
  perform teste.dono();
  return v;
end $$;

create function teste.pega(p_robo text default 'robo-1') returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.papel('coleta_robo');
  select x into j from coleta_interno.pegar(p_robo, 1) x limit 1;
  perform teste.dono();
  return j;
end $$;

create function teste.abre(p jsonb, p_unidades integer default 1) returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.papel('coleta_robo');
  j := coleta_interno.abrir_chamada((p ->> 'tarefa')::bigint, (p ->> 'token')::uuid, p_unidades);
  perform teste.dono();
  return j;
end $$;

create function teste.fecha(p jsonb, c jsonb, p_resultado text, p_custo numeric, p_itens jsonb default '[]', p_tem_mais boolean default false,
  p_detalhe jsonb default '{}') returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform teste.papel('coleta_robo');
  j := coleta_interno.fechar_chamada((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, p_resultado, p_custo, p_itens, p_tem_mais, p_detalhe);
  perform teste.dono();
  return j;
end $$;

create function teste.envia(p jsonb, c jsonb, p_id text, p_custo numeric) returns void language plpgsql as $$
begin
  perform teste.papel('coleta_robo');
  perform coleta_interno.registrar_envio((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, p_id, p_custo);
  perform teste.dono();
end $$;
create function teste.beta() returns void language sql as $$ update coleta.config set fornecedor_de_busca = 'beta' $$;

-- pega uma tarefa, abre a chamada e fecha: uma volta inteira do robô
create function teste.volta(p_robo text, p_resultado text, p_custo numeric, p_itens jsonb default '[]', p_tem_mais boolean default false,
  p_detalhe jsonb default '{}') returns jsonb language plpgsql as $$
declare p jsonb; c jsonb;
begin
  p := teste.pega(p_robo);
  if p is null then return jsonb_build_object('efeito', 'nada_na_fila'); end if;
  c := teste.abre(p);
  if not (c ->> 'ok')::boolean then return c || jsonb_build_object('efeito', 'nao_abriu', 'tarefa', p -> 'tarefa'); end if;
  return teste.fecha(p, c, p_resultado, p_custo, p_itens, p_tem_mais, p_detalhe) || jsonb_build_object('tarefa', p -> 'tarefa', 'chamada', c -> 'chamada');
end $$;

-- n itens inventados: "Jornal i", título "<prefixo> i" e link próprio.
create function teste.itens(n integer, p_prefixo text default 'Notícia') returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('veiculo', 'Jornal ' || i, 'titulo', p_prefixo || ' ' || i,
           'url', format('https://jornal%s.example/%s-%s', i, lower(replace(p_prefixo, ' ', '-')), i), 'publicado_em', '2026-03-0' || (i % 9 + 1))), '[]')
    from generate_series(1, n) i;
$$;

-- O prazo da tarefa venceu (o robô sumiu); e a espera depois de uma falha acabou.
create function teste.vence(p_tarefa bigint) returns void language sql as $$
  update coleta.tarefas set prazo = clock_timestamp() - interval '1 second' where id = p_tarefa and situacao = 'em_andamento';
$$;
create function teste.sem_espera() returns void language sql as $$
  update coleta.tarefas set nao_antes_de = null where nao_antes_de is not null;
$$;

create function teste.gasto() returns numeric language sql as $$
  select coleta_interno.gasto_do_mes(coleta_interno.mes_de(clock_timestamp()));
$$;

-- Como a primeira tarefa terminou e o que o resultado da marca mostra: "desfecho cortada achados | completo materias parciais".
create function teste.fim() returns text language plpgsql as $$
declare s text; r record;
begin
  select concat_ws(' ', coalesce(desfecho, situacao || ' na ' || pagina), case when cortada then 'cortada' else 'inteira' end, coalesce(achados::text, 'nulo'))
    into s from coleta.tarefas order by id limit 1;
  perform teste.sou('le@motim.cc');
  select * into r from coleta.resultado(1) x where x.marca_ordem = 0;
  perform teste.dono();
  return s || format(' | %s %s %s', case when r.completo then 'completo' else 'incompleto' end, coalesce(r.materias::text, 'nulo'), r.materias_parciais);
end $$;
-- p robôs, cada um com a sua busca aberta na página 1, e todos menos o último dados como sumidos. p_unidades: quantas páginas cada um pediu
create function teste.sumidos(p_unidades integer[], out p jsonb[], out c jsonb[]) language plpgsql as $$
begin
  for i in 1 .. cardinality(p_unidades) loop
    p[i] := teste.pega('robo-' || i); c[i] := teste.abre(p[i], p_unidades[i]);
    if i < cardinality(p_unidades) then perform teste.vence(1); end if;
  end loop;
end $$;

-- espera até 2 min a consulta dar verdadeiro; se não der, erro: seguir deixaria o caso passar sem a corrida. O ensaio_2.py trata
-- este erro como falha do ambiente, nunca como mutante morto
create procedure teste.esperar(q text) language plpgsql as $$
declare ok boolean;
begin
  for i in 1 .. 6000 loop
    execute q into ok;
    if ok then return; end if;
    perform pg_sleep(0.02);
  end loop;
  raise exception 'a outra sessão não chegou: %', q;
end $$;
create table teste.cheguei (n int);
create table teste.porteira (aberta boolean not null);
insert into teste.porteira values (false);
-- alguém deste banco está esperando uma trava? Só com pg_locks: a lista de sessões (pg_stat_activity) fica guardada do primeiro uso até
-- o fim da transação, e quem espera dentro de uma nunca veria a sessão que conectou depois. A espera por linha não diz o banco, mas a
-- sessão que espera já segura a trava da tabela, que diz
create function teste.presa() returns boolean language sql volatile as $$
  select exists (select 1 from pg_locks l join pg_locks m on m.pid = l.pid
                  where not l.granted and m.database = (select oid from pg_database where datname = current_database()));
$$;
-- alguém deste banco segura esta trava de aviso?
create function teste.aviso(p integer) returns boolean language sql volatile as $$
  select exists (select 1 from pg_locks where locktype = 'advisory' and objid = p and granted
                    and database = (select oid from pg_database where datname = current_database()));
$$;

-- Um robô de mentira, em laço: cada chamada é uma transação própria, como o robô de verdade faz. O "fornecedor" de mentira
-- responde conforme o número da tarefa: vazia sempre, três páginas cheias, recusa, ou as duas matérias que todo mundo acha
-- (para as tarefas disputarem a mesma matéria).
create procedure teste.robo_em_laco(p_robo text, p_custo numeric default 0.10) language plpgsql as $$
declare p jsonb; c jsonb; j jsonb; ocioso int := 0; t bigint; pg int; it jsonb; mais boolean; res text;
begin
  loop
    select x into p from coleta_interno.pegar(p_robo, 1) x limit 1;
    commit;
    if p is null then
      ocioso := ocioso + 1;
      exit when ocioso > 40;
      perform pg_sleep(0.05);
      continue;
    end if;
    ocioso := 0;
    t := (p ->> 'tarefa')::bigint;
    loop
      c := coleta_interno.abrir_chamada(t, (p ->> 'token')::uuid, 1);
      commit;
      exit when not (c ->> 'ok')::boolean;
      pg := (c ->> 'pagina')::int;
      perform pg_sleep(0.1);
      case t % 4
        when 0 then res := 'ok'; it := '[]'; mais := false;
        when 1 then res := 'ok'; it := teste.itens(3, 'T' || t || ' P' || pg); mais := true;
        when 2 then res := 'recusada'; it := '[]'; mais := false;
        else res := 'ok'; it := teste.itens(2, 'Comum'); mais := false;
      end case;
      j := coleta_interno.fechar_chamada((c ->> 'chamada')::bigint, (p ->> 'token')::uuid, res, p_custo, it, mais);
      commit;
      exit when j ->> 'efeito' not in ('continua', 'repetir');
    end loop;
  end loop;
end $$;
