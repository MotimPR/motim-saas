-- Coleta de notícias, parte 3: as leituras da tela (MOT-533, projeto P-MOT-27).
-- Nome no Supabase: saas_coleta_3_leituras_da_tela. Vem depois da saas_coleta_2.
--
-- Só leituras: nenhuma tabela nova, nenhuma escrita, nenhuma regra de gasto. Todas pedem nível 1 (leitor).
--   1. coleta.prontidao(): dá para pedir estudo? o robô está ligado?
--   2. coleta.resumo_dos_estudos(): uma linha por estudo, com a conta, o OK, o gasto e o andamento.
--   3. coleta.ler_pedido(estudo): o que foi pedido, no formato que coleta.pedir_estudo recebe.
--   4. coleta.listar_achados ganha a coluna fora_do_periodo, no fim.
--   5. coleta.resultado: "completo" passa a ser só das notícias por nome e por variação do nome, e cada grupo de buscas vem separado.
--   6. coleta.listar_tarefas ganha grupo, leitura e problema, no fim.
-- Mudar a tabela devolvida obriga a apagar e criar de novo (4, 5 e 6).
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

-- O que é "completo" (Felipe, 27/12/2026) --------------------------------------------------------------------------------

-- Cada busca é de um grupo só:
--   nome      = notícias por nome ou por variação do nome. É o único que decide se está completo;
--   geral     = a busca geral por nome ou variação. É complementar: ser cortada não derruba o completo;
--   porta_voz = tudo o que se pergunta por porta-voz, nas notícias ou na geral. Fica à parte, com o próprio aviso de até onde foi lido.
create function coleta_interno.grupo_da_busca(p_tipo_termo text, p_busca text) returns text
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select case when p_tipo_termo = 'porta_voz' then 'porta_voz' when p_busca = 'geral' then 'geral' else 'nome' end;
$$;

-- Como a busca foi lida, uma resposta só: inteira, cortada (havia mais do que se leu), falha (falhou, foi recusada ou voltou vazia sem
-- confirmação), cancelada, dividida (contam as filhas) ou pendente.
create function coleta_interno.leitura_da_tarefa(p_desfecho text, p_cortada boolean) returns text
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select case when p_desfecho is null then 'pendente' when p_desfecho in ('falhou', 'recusado', 'vazio_suspeito') then 'falha'
              when p_desfecho in ('cancelada', 'dividida') then p_desfecho when p_cortada then 'cortada' else 'inteira' end;
$$;

-- Falha é problema em qualquer grupo. Cortada, só no grupo que decide o completo.
create function coleta_interno.busca_com_problema(p_grupo text, p_leitura text) returns boolean
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select p_leitura = 'falha' or p_leitura = 'cortada' and p_grupo = 'nome';
$$;

-- A regra num lugar só, para o estudo inteiro (p_marca nula) ou para uma marca. Uma linha.
--   completo: toda marca pedida tem ao menos uma busca do grupo nome, e todas as desse grupo foram lidas inteiras. Marca só com a geral ou
--   só com porta-voz não fica completa: conjunto vazio não prova nada.
--   As matérias são diferentes entre si e do período. Dentro de cada grupo, materias = as que ele achou; a_mais = as que nenhum grupo
--   anterior achou (nome, geral, porta_voz, nesta ordem). A soma dos a_mais é materias_total.
create function coleta_interno.leitura(p_estudo bigint, p_marca smallint) returns table (completo boolean, marcas_sem_nome bigint, buscas bigint,
  encerradas bigint, problema bigint, com_falha bigint, lidas bigint, falhas bigint, suspeitas bigint, recusadas bigint, pendentes bigint,
  cortadas bigint, materias_do_nome bigint, materias_total bigint, sem_link bigint, fora bigint, nome jsonb, geral jsonb, porta_voz jsonb)
language sql stable set search_path = pg_catalog, pg_temp as $$
  with t as materialized (
    select x.id, q.marca_ordem, x.situacao, x.desfecho, coleta_interno.grupo_da_busca(q.tipo_termo, q.busca) as grupo,
           coleta_interno.leitura_da_tarefa(x.desfecho, x.cortada) as leitura
      from coleta.tarefas x join coleta.estudo_consultas q on q.id = x.consulta_id
     where x.estudo_id = p_estudo and (p_marca is null or q.marca_ordem = p_marca) and x.desfecho is distinct from 'dividida'),
  -- a última página que cada busca cortada leu
  p as (
    select t.id, max(c.pagina + c.unidades - 1) as ate from t join coleta.chamadas c on c.tarefa_id = t.id
     where t.leitura = 'cortada' and c.situacao = 'ok' group by t.id),
  a as (
    select o.achado_id, bool_or(t.grupo = 'nome') as nome, bool_or(t.grupo = 'geral') as geral, bool_or(t.grupo = 'porta_voz') as porta_voz
      from t join coleta.chamadas c on c.tarefa_id = t.id join coleta.achado_ocorrencias o on o.chamada_id = c.id group by o.achado_id),
  h as (
    select count(*) filter (where not z.fora_da_janela) as total,
           count(*) filter (where not z.fora_da_janela and a.nome) as nome,
           count(*) filter (where not z.fora_da_janela and a.geral) as geral,
           count(*) filter (where not z.fora_da_janela and a.geral and not a.nome) as geral_a_mais,
           count(*) filter (where not z.fora_da_janela and a.porta_voz) as porta_voz,
           count(*) filter (where not z.fora_da_janela and a.porta_voz and not a.nome and not a.geral) as porta_voz_a_mais,
           count(*) filter (where not z.fora_da_janela and z.url is null and not z.conferida_a_mao) as sem_link,
           count(*) filter (where z.fora_da_janela) as fora
      from a join coleta.achados z on z.id = a.achado_id),
  g as (
    select k.grupo, count(t.id) as buscas, count(*) filter (where t.leitura = 'inteira') as inteiras,
           jsonb_build_object('buscas', count(t.id), 'inteiras', count(*) filter (where t.leitura = 'inteira'),
             'cortadas', count(*) filter (where t.leitura = 'cortada'), 'com_falha', count(*) filter (where t.leitura = 'falha'),
             'pendentes', count(*) filter (where t.leitura = 'pendente'), 'canceladas', count(*) filter (where t.leitura = 'cancelada'),
             'lido_ate_o_fim', count(t.id) > 0 and count(*) filter (where t.leitura = 'inteira') = count(t.id),
             'ate_a_pagina', min(p.ate)) as j
      from (values ('nome'), ('geral'), ('porta_voz')) k (grupo) left join t on t.grupo = k.grupo left join p on p.id = t.id group by k.grupo),
  n as (
    select count(*) as buscas, count(*) filter (where t.situacao = 'encerrada') as encerradas,
           count(*) filter (where coleta_interno.busca_com_problema(t.grupo, t.leitura)) as problema,
           count(*) filter (where t.leitura = 'falha') as com_falha, count(*) filter (where t.leitura in ('inteira', 'cortada')) as lidas,
           count(*) filter (where t.desfecho = 'falhou') as falhas, count(*) filter (where t.desfecho = 'vazio_suspeito') as suspeitas,
           count(*) filter (where t.desfecho = 'recusado') as recusadas, count(*) filter (where t.leitura = 'pendente') as pendentes,
           count(*) filter (where t.leitura = 'cortada') as cortadas
      from t),
  s as (
    select count(*) as marcas from coleta.estudo_marcas m
     where m.estudo_id = p_estudo and (p_marca is null or m.ordem = p_marca)
       and not exists (select 1 from t where t.marca_ordem = m.ordem and t.grupo = 'nome'))
  select s.marcas = 0 and (select x.buscas > 0 and x.inteiras = x.buscas from g x where x.grupo = 'nome'), s.marcas,
         n.buscas, n.encerradas, n.problema, n.com_falha, n.lidas, n.falhas, n.suspeitas, n.recusadas, n.pendentes, n.cortadas,
         h.nome, h.total, h.sem_link, h.fora,
         (select x.j from g x where x.grupo = 'nome') || jsonb_build_object('materias', h.nome, 'a_mais', h.nome),
         (select x.j from g x where x.grupo = 'geral') || jsonb_build_object('materias', h.geral, 'a_mais', h.geral_a_mais),
         (select x.j from g x where x.grupo = 'porta_voz') || jsonb_build_object('materias', h.porta_voz, 'a_mais', h.porta_voz_a_mais)
    from n cross join h cross join s;
$$;
comment on function coleta_interno.leitura(bigint, smallint) is
  'O que o estudo, ou uma marca dele, leu e achou, por grupo de busca (nome, geral, porta_voz). É a única definição de completo: coleta.resultado e coleta.resumo_dos_estudos só repassam.';

create function coleta.resumo_dos_estudos() returns table (id bigint, titulo text, situacao text, parada_motivo text, pedido_por_email text,
  pedido_em timestamptz, meu boolean, inicio date, fim date, marcas text[], estimativa_id bigint, custo_esperado_usd numeric,
  custo_maximo_usd numeric, tarefas_da_conta integer, chamadas_max integer, estimativa_aprovada boolean, precisa_de_conta_nova boolean,
  precisa_de_ok boolean, autorizado_usd numeric, gasto_usd numeric, buscas bigint, buscas_encerradas bigint, buscas_com_problema bigint,
  materias bigint, materias_parciais bigint, proxima_reserva_usd numeric, completo boolean, buscas_com_falha bigint,
  marcas_sem_busca_por_nome bigint, materias_total bigint, nome jsonb, geral jsonb, porta_voz jsonb)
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
         l.buscas, l.encerradas, l.problema,
         case when l.completo then l.materias_do_nome end, l.materias_do_nome,
         coleta_interno.proxima_reserva(e.id), l.completo, l.com_falha, l.marcas_sem_nome, l.materias_total, l.nome, l.geral, l.porta_voz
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
    cross join lateral coleta_interno.leitura(e.id, null) l
   order by e.id desc;
end $$;
comment on function coleta.resumo_dos_estudos() is
  'Uma linha por estudo, do mais novo para o mais antigo. precisa_de_conta_nova: a conta vigente não serve mais (um custo passou da reserva depois dela, o preço subiu, ou o OK não comporta a próxima busca da fila); o limite do mês não entra. precisa_de_ok: a conta vigente ainda não tem OK e ele é exigido. autorizado_usd: o gasto dos OKs anteriores mais o teto do vigente; nulo = nunca houve OK. gasto_usd conta as reservas em voo. buscas não conta as divididas; com problema = falha em qualquer busca, ou cortada nas notícias por nome. completo: toda marca tem busca de notícias por nome ou variação, e todas essas foram lidas inteiras; a geral e o porta-voz não entram. materias: as das notícias por nome, diferentes e dentro do período; nulo se não está completo. materias_parciais: as mesmas, achadas até agora. materias_total: com a geral e o porta-voz. Completo pode vir com buscas_com_falha maior que zero, na geral ou no porta-voz: a tela mostra as duas coisas. nome, geral e porta_voz: cada grupo de buscas, no formato de coleta.resultado. proxima_reserva_usd: quanto a próxima busca da fila vai reservar, por uma página; zero se ela segue sem reserva nova, nulo se não há nada por buscar.';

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

drop function coleta.resultado(bigint);
create function coleta.resultado(p_estudo bigint) returns table (marca_ordem smallint, marca text, materias bigint, materias_parciais bigint,
  sem_link bigint, completo boolean, tarefas bigint, lidas bigint, falhas bigint, suspeitas bigint, recusadas bigint, pendentes bigint,
  cortadas bigint, fora_da_janela bigint, buscas_com_falha bigint, materias_total bigint, nome jsonb, geral jsonb, porta_voz jsonb)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  if not exists (select 1 from coleta.estudos e where e.id = p_estudo) then
    raise exception 'coleta: estudo % inexistente', p_estudo using errcode = '22023';
  end if;
  return query
  select m.ordem, m.nome, case when l.completo then l.materias_do_nome end, l.materias_do_nome, l.sem_link, l.completo,
         l.buscas, l.lidas, l.falhas, l.suspeitas, l.recusadas, l.pendentes, l.cortadas, l.fora, l.com_falha, l.materias_total,
         l.nome, l.geral, l.porta_voz
    from coleta.estudo_marcas m cross join lateral coleta_interno.leitura(p_estudo, m.ordem) l
   where m.estudo_id = p_estudo order by m.ordem;
end $$;
comment on function coleta.resultado(bigint) is
  'O resultado por marca. completo: há busca de notícias por nome ou variação, e todas foram lidas inteiras. materias: as dessas buscas; nula se não está completo, e materias_parciais traz o que já chegou. A geral e o porta-voz vêm à parte e não mudam o completo, mas a falha deles aparece em buscas_com_falha e no grupo: falha nunca aparece como zero. As colunas de sem_link a materias_total, fora completo, contam os três grupos. nome, geral, porta_voz: {buscas, inteiras, cortadas, com_falha, pendentes, canceladas, lido_ate_o_fim, ate_a_pagina, materias, a_mais}; as cinco contagens depois de buscas somam buscas. ate_a_pagina: a menor última página entre as cortadas; nula se nenhuma foi. a_mais: as matérias que os grupos anteriores não acharam.';

drop function coleta.listar_tarefas(bigint);
create function coleta.listar_tarefas(p_estudo bigint) returns table (id bigint, marca_ordem smallint, termo text, busca text,
  de date, ate date, situacao text, desfecho text, motivo text, pagina smallint, paginas_max smallint,
  achados integer, cortada boolean, falhas smallint, entregas integer, chamadas bigint, custo_usd numeric, grupo text, leitura text, problema boolean)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform coleta_interno.exigir(1);
  return query
  select t.id, q.marca_ordem, q.termo, q.busca, coleta_interno.data_ou_nula(t.parametros ->> 'de'),
         coleta_interno.data_ou_nula(t.parametros ->> 'ate'), t.situacao, t.desfecho, t.motivo, t.pagina, t.paginas_max,
         t.achados, t.cortada, t.falhas, t.entregas,
         (select count(*) from coleta.chamadas c where c.tarefa_id = t.id),
         (select coalesce(sum(coalesce(c.custo_usd, greatest(c.reserva_usd, coalesce(c.custo_no_envio, 0)))), 0)
            from coleta.chamadas c where c.tarefa_id = t.id),
         g.grupo, g.leitura, coleta_interno.busca_com_problema(g.grupo, g.leitura)
    from coleta.tarefas t join coleta.estudo_consultas q on q.id = t.consulta_id
    cross join lateral (select coleta_interno.grupo_da_busca(q.tipo_termo, q.busca) as grupo, coleta_interno.leitura_da_tarefa(t.desfecho, t.cortada) as leitura) g
   where t.estudo_id = p_estudo order by t.id;
end $$;
comment on function coleta.listar_tarefas(bigint) is
  'Cada tarefa do estudo, com o desfecho e o motivo: é aqui que se vê qual busca falhou ou foi recusada, e por quê. grupo: nome, geral ou porta_voz. leitura: inteira, cortada, falha, pendente, cancelada ou dividida. problema: falha em qualquer grupo, ou cortada no grupo nome.';

-- função nova nasce aberta a todos: fecha as doze e abre só as seis da conta logada
revoke all on function coleta.prontidao(), coleta.resumo_dos_estudos(), coleta.ler_pedido(bigint), coleta.listar_achados(bigint),
  coleta.resultado(bigint), coleta.listar_tarefas(bigint), coleta_interno.grupo_da_busca(text, text),
  coleta_interno.leitura_da_tarefa(text, boolean), coleta_interno.busca_com_problema(text, text), coleta_interno.leitura(bigint, smallint),
  coleta_interno.conta_vencida(bigint), coleta_interno.proxima_reserva(bigint) from public, anon, authenticated, service_role;
grant execute on function coleta.prontidao(), coleta.resumo_dos_estudos(), coleta.ler_pedido(bigint), coleta.listar_achados(bigint),
  coleta.resultado(bigint), coleta.listar_tarefas(bigint) to authenticated;
