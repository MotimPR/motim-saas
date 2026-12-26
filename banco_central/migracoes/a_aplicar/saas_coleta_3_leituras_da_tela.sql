-- Coleta de notícias, parte 3: as leituras da tela (MOT-533, projeto P-MOT-27).
-- Nome no Supabase: saas_coleta_3_leituras_da_tela. Vem depois da saas_coleta_2.
--
-- Só leituras: nenhuma tabela nova, nenhuma escrita, nenhuma regra de gasto. Todas pedem nível 1 (leitor).
--   1. coleta.prontidao(): dá para pedir estudo? o robô está ligado?
--   2. coleta.resumo_dos_estudos(): uma linha por estudo, com a conta, o OK, o gasto e o andamento.
--   3. coleta.ler_pedido(estudo): o que foi pedido, no formato que coleta.pedir_estudo recebe.
--   4. coleta.listar_achados ganha a coluna fora_do_periodo, no fim. Mudar a tabela devolvida obriga a apagar e criar de novo.
--
-- Toda função leva search_path = pg_catalog, pg_temp, e todo nome de fora do pg_catalog vai escrito com o esquema.

do $$
begin
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_coleta_3: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regclass('coleta.chamadas') is null or to_regprocedure('coleta.listar_achados(bigint)') is null then
    raise exception 'saas_coleta_3: aplique antes a saas_coleta_2_fila_e_gasto';
  end if;
  if to_regprocedure('coleta.resumo_dos_estudos()') is not null then
    raise exception 'saas_coleta_3: já aplicada';
  end if;
end $$;

create function coleta.prontidao() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return jsonb_build_object(
    'fornecedor_pronto', (select count(*) = 2 from coleta.operacoes o join coleta.config c on c.fornecedor_de_busca = o.fornecedor
                           where o.operacao in ('busca_noticias', 'busca_geral') and o.ativa),
    'robo_ligado', false);  -- quem define a regra é o card do robô; até lá não há robô
end $$;
comment on function coleta.prontidao() is
  'fornecedor_pronto: há fornecedor escolhido, com a busca de notícias e a geral ativas e com preço. robo_ligado: sempre falso até o robô existir.';

-- Quanto a próxima busca que a fila entrega vai reservar, por uma página: 0 = ela segue sem reserva nova; nulo = nada por buscar.
-- É a ordem de coleta_interno.pegar, e não a mais barata: a que não cabe para o estudo, mesmo que outra adiante coubesse. Como lá, a tarefa
-- em espera e a que está na mão de um robô não saem agora. Se nenhuma sai, vale a que sai antes.
create function coleta_interno.proxima_reserva(p_estudo bigint) returns numeric
language sql stable set search_path = pg_catalog, pg_temp as $$
  select case when exists (select 1 from coleta.chamadas c where c.tarefa_id = t.id
                              -- segue sem reserva nova: o pedido enviado, a busca na mão de um robô e a página já lida, se não faltar a
                              -- seguinte. Não seguem: a busca aberta de um robô que sumiu (quem retomar abre outra) e, com o estudo
                              -- rodando, o pedido que passou do prazo de resposta. Parado, iniciar recomeça esse prazo
                              and (c.situacao = 'enviada' and (e.situacao <> 'rodando' or c.enviada_em >= clock_timestamp() - (select g.resposta_max from coleta.config g))
                                   or c.situacao = 'aberta' and c.token_hash = t.token_hash and t.prazo > clock_timestamp()
                                   or c.situacao = 'ok' and t.pagina >= c.pagina and t.pagina < c.pagina + c.unidades
                                      and not (c.pagina + c.unidades <= t.paginas_max and coleta_interno.falta_pagina(t.id))))
              then 0 else o.reserva_usd end
    from coleta.tarefas t join coleta.estudos e on e.id = t.estudo_id join coleta.operacoes o on o.fornecedor = t.fornecedor and o.operacao = t.operacao
   where t.estudo_id = p_estudo and t.situacao <> 'encerrada'
   order by case when greatest(t.prazo, t.nao_antes_de) > clock_timestamp() then greatest(t.prazo, t.nao_antes_de) end nulls first, t.id limit 1;
$$;

-- A conta vigente do estudo ainda serve? Verdadeiro = só planejar de novo resolve. São os mesmos motivos de iniciar e de abrir_chamada:
--   - um custo passou da reserva depois dela (iniciar recusa com sem_aprovacao, e aprovar com estimativa_antiga);
--   - o preço subiu (preco_mudou);
--   - o que resta do OK vigente não comporta a próxima busca que a fila entrega (teto_do_estudo).
-- O limite do mês não entra: refazer a conta com o mesmo teto não resolve. Estudo sem nada por buscar também não: iniciar só o conclui.
create function coleta_interno.conta_vencida(p_estudo bigint) returns boolean
language sql stable set search_path = pg_catalog, pg_temp as $$
  select e.estimativa_id is not null
     and exists (select 1 from coleta.tarefas t where t.estudo_id = e.id and t.situacao <> 'encerrada')
     and (e.exige_ok_novo and e.estimativa_id <= e.estimativa_do_estouro
          or coleta_interno.preco_subiu(e.id, e.estimativa_id)
          or coalesce(a.teto_usd - coleta_interno.gasto_da_aprovacao(a.id) < coleta_interno.proxima_reserva(e.id), false))
    from coleta.estudos e left join coleta.aprovacoes a on a.estudo_id = e.id and a.estimativa_id = e.estimativa_id
   where e.id = p_estudo;
$$;

create function coleta.resumo_dos_estudos() returns table (id bigint, titulo text, situacao text, parada_motivo text, pedido_por_email text,
  pedido_em timestamptz, meu boolean, inicio date, fim date, marcas text[], estimativa_id bigint, custo_esperado_usd numeric,
  custo_maximo_usd numeric, tarefas_da_conta integer, chamadas_max integer, estimativa_aprovada boolean, precisa_de_conta_nova boolean,
  precisa_de_ok boolean, autorizado_usd numeric, gasto_usd numeric, buscas bigint, buscas_encerradas bigint, buscas_com_problema bigint,
  materias bigint, materias_parciais bigint, proxima_reserva_usd numeric)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query
  select e.id, e.titulo, e.situacao, e.parada_motivo, e.pedido_por_email, e.pedido_em, e.pedido_por = auth.uid(),
         e.janela_inicio, e.janela_fim,
         array(select m.nome from coleta.estudo_marcas m where m.estudo_id = e.id order by m.ordem),
         e.estimativa_id, s.custo_esperado_usd, s.custo_maximo_usd, s.tarefas, s.chamadas_max,
         a.id is not null,
         coalesce(coleta_interno.conta_vencida(e.id), false),
         a.id is null and coalesce(s.custo_maximo_usd > 0 or s.id is not null and e.exige_ok_novo, false),
         ok.autorizado, g.gasto,
         n.buscas, n.encerradas, n.problema,
         case when n.buscas > 0 and n.lidas = n.buscas then h.materias end, h.materias,
         coleta_interno.proxima_reserva(e.id)
    from coleta.estudos e
    left join coleta.estimativas s on s.id = e.estimativa_id
    left join coleta.aprovacoes a on a.estudo_id = e.id and a.estimativa_id = e.estimativa_id
    cross join lateral (
      -- o que os OKs anteriores gastaram, mais o teto do vigente. Sem linha nenhuma a soma é nula: nunca houve OK
      select sum(case when x.estimativa_id = e.estimativa_id then x.teto_usd else coleta_interno.gasto_da_aprovacao(x.id) end) as autorizado
        from coleta.aprovacoes x where x.estudo_id = e.id) ok
    cross join lateral (
      select coalesce(sum(coalesce(c.custo_usd, greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0)))), 0) as gasto
        from coleta.chamadas c where c.estudo_id = e.id) g
    cross join lateral (
      select count(*) as buscas, count(*) filter (where t.situacao = 'encerrada') as encerradas,
             count(*) filter (where t.desfecho in ('falhou', 'recusado', 'vazio_suspeito') or t.desfecho = 'lido' and t.cortada) as problema,
             -- a mesma regra de coleta.resultado
             count(*) filter (where t.desfecho in ('lido', 'vazio_confirmado') and not t.cortada) as lidas
        from coleta.tarefas t where t.estudo_id = e.id and t.desfecho is distinct from 'dividida') n
    cross join lateral (
      select count(distinct o.achado_id) as materias
        from coleta.tarefas t join coleta.chamadas c on c.tarefa_id = t.id join coleta.achado_ocorrencias o on o.chamada_id = c.id
        join coleta.achados z on z.id = o.achado_id
       where t.estudo_id = e.id and t.desfecho is distinct from 'dividida' and not z.fora_da_janela) h
   order by e.id desc;
end $$;
comment on function coleta.resumo_dos_estudos() is
  'Uma linha por estudo, do mais novo para o mais antigo. precisa_de_conta_nova: a conta vigente não serve mais (um custo passou da reserva depois dela, o preço subiu, ou o OK não comporta a próxima busca da fila); o limite do mês não entra. precisa_de_ok: a conta vigente ainda não tem OK e ele é exigido. autorizado_usd: o gasto dos OKs anteriores mais o teto do vigente; nulo = nunca houve OK. gasto_usd conta as reservas em voo. buscas não conta as divididas; com problema = falhou, recusado, vazio suspeito ou lido cortado. materias: diferentes, dentro do período; nulo enquanto alguma busca não terminou lida inteira. materias_parciais: as achadas até agora. proxima_reserva_usd: quanto a próxima busca da fila vai reservar, por uma página; zero se ela segue sem reserva nova, nulo se não há nada por buscar.';

create function coleta.ler_pedido(p_estudo bigint) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare j jsonb;
begin
  perform coleta_interno.exigir(1);
  select jsonb_build_object('tipo', e.tipo, 'titulo', e.titulo, 'inicio', e.janela_inicio, 'fim', e.janela_fim,
           'marcas', (select jsonb_agg(m.nome order by m.ordem) from coleta.estudo_marcas m where m.estudo_id = e.id),
           'consultas', coalesce((select jsonb_agg(jsonb_build_object('marca', q.marca_ordem, 'termo', q.termo, 'tipo', q.tipo_termo, 'busca', q.busca,
                                                                       'janelas', q.janelas, 'paginas', q.paginas_max, 'excluir', q.excluir) order by q.id)
                                    from coleta.estudo_consultas q where q.estudo_id = e.id), '[]'))
    into j from coleta.estudos e where e.id = p_estudo;
  if not found then raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023'; end if;
  return j;
end $$;
comment on function coleta.ler_pedido(bigint) is
  'O pedido do estudo, no formato que coleta.pedir_estudo recebe: {tipo, titulo, inicio, fim, marcas, consultas}. O termo de porta-voz é nome de pessoa.';

drop function coleta.listar_achados(bigint);
create function coleta.listar_achados(p_estudo bigint) returns table (id bigint, veiculo text, titulo text, publicado_em date, data_texto text,
  url text, resumo text, conferida_a_mao boolean, marcas smallint[], fora_do_periodo boolean)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query
  select h.id, h.veiculo, h.titulo, h.publicado_em, h.data_texto, h.url, h.resumo, h.conferida_a_mao,
         array(select distinct q.marca_ordem from coleta.achado_ocorrencias o join coleta.chamadas c on c.id = o.chamada_id
                 join coleta.tarefas x on x.id = c.tarefa_id join coleta.estudo_consultas q on q.id = x.consulta_id
                where o.achado_id = h.id order by 1), h.fora_da_janela
    from coleta.achados h where h.estudo_id = p_estudo order by h.id;
end $$;
comment on function coleta.listar_achados(bigint) is
  'As matérias do estudo, com as marcas em que cada uma apareceu. Sem url = link a completar. fora_do_periodo: a data dela não é do período pedido, e ela não entra na contagem. Traz também o que uma tarefa leu antes de ser dividida, que o resultado não conta: lá contam as filhas.';

-- função nova nasce aberta a todos: fecha as seis e abre só as quatro da conta logada
revoke all on function coleta.prontidao(), coleta.resumo_dos_estudos(), coleta.ler_pedido(bigint), coleta.listar_achados(bigint),
  coleta_interno.conta_vencida(bigint), coleta_interno.proxima_reserva(bigint) from public, anon, authenticated, service_role;
grant execute on function coleta.prontidao(), coleta.resumo_dos_estudos(), coleta.ler_pedido(bigint), coleta.listar_achados(bigint) to authenticated;
