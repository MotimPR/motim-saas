-- Módulo Porta-vozes, fase 1A, parte 2: a rota por onde a base de eventos entra no banco (projeto P-MOT-28).
-- Nome no Supabase: saas_eventos_2_carga. Vem depois da saas_eventos_1_base_porta_e_historico.
--
-- Nenhum evento entra por esta migração: quem manda os dados é o python -m motim_crawler.eventos, de arquivos fora do repositório.
--
-- O que cria, no esquema eventos:
--   - eventos.cargas             de que linha do arquivo veio cada evento;
--   - eventos.marcas             o que a carga escreveu em cada evento por último, e o que já viu ali de outra origem;
--   - eventos.carregar_eventos   a rota, só para a service_role; simula, a não ser com p_gravar = true.
--
-- Rodar de novo não duplica. A linha do arquivo é achada, nesta ordem:
--   1. pela chave: nome, link e ano, como estão no arquivo. Ela não muda quando alguém corrige o evento. O link sozinho não serve,
--      porque o site de um organizador é o link de mais de um evento dele;
--   2. pela linha que saiu do arquivo, do mesmo nome e da mesma cidade, com a mesma data (só o link mudou) ou com uma menos exata (o
--      evento sem data ganhou uma, ou o mês virou dia), se o banco não tiver o evento em outro ano. O corrigido, o excluído e o
--      apagado continuam assim;
--   3. pela regra da incluir_evento: mesmo nome, data e cidade é o mesmo evento. É como se acha o que foi incluído à mão, e nele a
--      carga só preenche o que está vazio.
-- Fora disso é evento novo: o outro ano é outra edição, a linha que perde a data é a edição que falta, e quem muda de nome, ou de
-- link e, junto, de dia ou de grafia da cidade, não é reconhecido. Por isso a resposta diz a linha de cada novo e os eventos cuja
-- linha saiu do arquivo, que ficam no banco como estão. Repetido, exclui-se o que saiu do arquivo, menos o sem data, que recebe a
-- edição seguinte. Excluído o outro, a linha dele fica excluída, e o que sobrou não recebe mais nada. A restaurar_evento desfaz.
--
-- Duas linhas podem ser do mesmo evento. Quem muda o evento é a que está ligada a ele há mais tempo, das que estão no arquivo; a outra
-- só preenche o que está vazio. A que sai do arquivo e volta conta da volta. Quando as duas passam a dizer outra data ou outra
-- cidade, a mais nova vira outro evento.
--
-- A linha passa para outro evento, em uso e com o nome, a data e a cidade dela, em três casos: o dela foi excluído; ela mudou de link
-- e o dela ficaria repetido; ou ela ficou mais exata que o dela (ganhou a data, ou o mês virou dia), mesmo que uma pessoa tenha posto
-- outro nome, outra data ou outra cidade nele. Se o outro ainda vai nascer nesta carga, de outra linha do arquivo, a linha o espera, e
-- nada dela entra no que ela deixa. Não é outro o que também seria igual ao dela, como a pessoa o deixou: corrigida a cidade, a linha
-- nova da cidade corrigida é do mesmo evento; tirada a cidade, a de qualquer cidade. De um dia para outro, a linha fica onde está.
-- O evento que ficou sem linha sai entre os que estão fora do arquivo, se não estiver excluído. A linha de outra data não continua nele,
-- que seria outra edição; só a dele mesmo, se tinha faltado, e a que é igual a ele em nome, data e cidade.
--
-- Rodar de novo não apaga correção: a carga só muda o campo que ainda está como ela deixou e em que nenhuma pessoa mexeu, pelo
-- histórico. Vale também para o que o robô ou o dono do banco escreveu. Mudou o dia, a cidade, o segmento ou a porta, o que depende
-- dele muda junto, ou nada muda; se é o mesmo, cada campo vai por si. Evento excluído por uma pessoa não volta.
--
-- Vazio no arquivo não apaga o que está no banco, com uma exceção: se o dia, a cidade, o segmento ou a porta mudou, o resto do grupo
-- que a linha não traz é do valor antigo, e sai. E a linha que perdeu o dia, a cidade, o segmento ou a porta não mexe no grupo.
--
-- A ordem das linhas no arquivo não muda o resultado. A mudança que deixaria um evento igual a outro espera esse outro mudar. Se dois
-- trocam de data entre si, ficam como estão, com aviso.
--
-- É tudo ou nada: uma linha recusada, e nada é gravado. Duas linhas com a mesma chave na mesma carga também são recusa. A resposta
-- traz só ids, números de linha, nomes de campo e o nome da regra que recusou.
--
-- Dado pessoal: nome, link, cidade e marcas são guardados em md5, sem o texto. No pedido de uma pessoa, segue-se o roteiro da
-- saas_eventos_1, com três passos a mais, os três sempre:
--   - tirar o texto na fonte, ou do arquivo a cada vez que a base for refeita. A marca abaixo é do evento, e não da linha: se a linha
--     passar a outro, o texto volta com ela. Acontece quando mudam o link e o dia; quando duas linhas dele se separam; e quando há em
--     uso um igual a ela, e o evento foi excluído ou a linha ficou mais exata que ele;
--   - ver se o log do banco guardou o texto. Com o auto_explain ou o log_min_duration_statement ligado, o comando lento vai para o log
--     com o arquivo inteiro, e com o log_statement em all vão todos. Fica lá até o fim da retenção do plano;
--   - marcar o campo apagado, para nenhuma carga escrever nele:
--       insert into eventos.marcas values (<id>, '{"<campo>": ""}')
--         on conflict (evento_id) do update set marcas = marcas.marcas || excluded.marcas;
-- Sem a marca, a carga só não escreve no campo se antes ela mesma o escreveu ou viu preenchido. E o campo marcado prende o grupo dele:
-- com o local marcado, a carga não troca mais a cidade; com a data_origem, não troca mais o dia.
--
-- Limite conhecido: a linha sem data não diz o ano. Se uma pessoa pôs o dia no evento dela, a linha segue ligada a ele no ano
-- seguinte, e a edição que falta tem de ser incluída à mão. Publicada a data, ela entra como evento novo.
--
-- Quem lê e quem escreve: a service_role ganha a entrada no esquema e o execute na carregar_eventos, e nada mais. Ninguém tem
-- privilégio de tabela. As rotas da conta logada não mudam.
--
-- Tempo: a API corta em 8 s o comando de quem não tem limite próprio, e a base inteira passa disso. Por isso a rota traz o dela, de
-- 45 s, que o PostgREST aplica antes de chamar a função. E ela procura sempre pelo índice (enable_seqscan = off): depois de uma
-- simulação, o vacuum anota as tabelas como vazias, e o banco escolheria ler a tabela inteira a cada linha e guardaria esse plano.
--
-- Aplicar numa transação só (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1). A carga pela API pede o esquema eventos
-- nos "Exposed schemas".

do $$
begin
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_eventos_2: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('eventos.recusar_repetido(eventos.eventos)') is null then
    raise exception 'saas_eventos_2: aplique antes a saas_eventos_1_base_porta_e_historico';
  end if;
  if to_regclass('eventos.cargas') is not null then
    raise exception 'saas_eventos_2: já aplicada';
  end if;
end $$;

create table eventos.cargas (
  chave      text primary key,
  evento_id  bigint not null references eventos.eventos (id),
  nome       text not null,
  data       text,
  cidade     text,
  vez        bigint not null generated always as identity
);
create index cargas_evento on eventos.cargas (evento_id, vez);
comment on table eventos.cargas is
  'De que linha do arquivo da carga veio cada evento. Um evento pode ter mais de uma. A linha que sai do arquivo continua aqui.';
comment on column eventos.cargas.chave is
  'md5 do nome, do link e do ano, como estão no arquivo. No evento que perdeu a linha para outro, é o md5 dessa chave e do id dele, que não está em arquivo nenhum.';
comment on column eventos.cargas.nome is 'md5 do nome no arquivo. Com a data e a cidade, acha o evento quando a chave da linha muda. Vazio: o evento perdeu as linhas para outro, e por aqui nenhuma continua nele, só a linha dele que tinha faltado.';
comment on column eventos.cargas.data is 'O dia ou a previsão no arquivo. Nulo: a linha não tinha data.';
comment on column eventos.cargas.cidade is 'md5 da cidade no arquivo.';
comment on column eventos.cargas.vez is 'A ordem em que as linhas se ligaram. Das que estão no arquivo, a primeira muda o evento.';

-- a carga procura o evento igual a cada linha nova, também entre os excluídos, que o eventos_sem_repetir não tem
create index eventos_nome on eventos.eventos (lower(nome));

create table eventos.marcas (
  evento_id  bigint primary key references eventos.eventos (id),
  marcas     jsonb not null
);
comment on table eventos.marcas is 'O que a carga sabe de cada campo do evento: se o valor é dela, a carga pode mudar.';
comment on column eventos.marcas.marcas is
  '{"campo": md5 do valor que a carga deixou}. Com outro valor no evento, foi mudado depois. Texto vazio: o valor não é da carga, e ela nunca mexe. Nulo ou sem o campo: sempre esteve vazio.';

alter table eventos.cargas enable row level security;
alter table eventos.cargas force row level security;
alter table eventos.marcas enable row level security;
alter table eventos.marcas force row level security;
revoke all on table eventos.cargas, eventos.marcas from public, anon, authenticated, service_role;
revoke all on sequence eventos.cargas_vez_seq from public, anon, authenticated, service_role;

-- 1. Peças internas: ninguém executa por fora ------------------------------------------------------------------------
-- Em plpgsql, e não em sql, porque com search_path fixo a função em sql é planejada de novo a cada chamada, e são três por linha.

-- Em que grupos de campos o que vem é de outro dia, outro lugar, outro segmento ou outra porta. Cada grupo tem o nome do campo
-- principal. A UF sozinha só é outro lugar quando falta a cidade: com a cidade igual, é correção.
create function eventos.grupos_que_mudam(p_tem jsonb, p_vem jsonb) returns text[]
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  return array_remove(array[
    case when coalesce(p_vem ->> 'inicio', p_vem ->> 'previsto') <> coalesce(p_tem ->> 'inicio', p_tem ->> 'previsto', '') then 'inicio' end,
    case when lower(p_vem ->> 'cidade') <> lower(p_tem ->> 'cidade')
           or p_vem ->> 'uf' <> p_tem ->> 'uf' and (p_vem ->> 'cidade' is null or p_tem ->> 'cidade' is null) then 'cidade' end,
    case when p_vem ->> 'segmento' <> p_tem ->> 'segmento' then 'segmento' end,
    case when p_vem ->> 'porta' <> p_tem ->> 'porta' or p_vem ->> 'porta_link' <> p_tem ->> 'porta_link' then 'porta' end], null);
end $$;

-- O evento com os dados de uma linha já lida. O grupo que muda, muda inteiro: o que a linha não traz dele é do valor antigo, e sai.
create function eventos.com_carga(p_tem jsonb, p_vem jsonb, p_mudam text[]) returns jsonb
language plpgsql immutable set search_path = pg_catalog, pg_temp as $$
begin
  return p_tem || case when 'inicio' = any (p_mudam) then '{"fim": null, "data_origem": null}'::jsonb else '{}' end
               || case when p_vem ? 'inicio' then '{"previsto": null}'::jsonb else '{}' end  -- o dia publicado apaga a previsão
               || case when 'cidade' = any (p_mudam) then '{"uf": null, "local": null}'::jsonb else '{}' end
               || case when 'segmento' = any (p_mudam) then '{"outros_segmentos": []}'::jsonb else '{}' end
               || case when 'porta' = any (p_mudam) then '{"porta_situacao": null, "porta_link": null, "prazo": null, "porta_conferida_em": null}'::jsonb else '{}' end
               || p_vem;
end $$;

-- O que a linha traz, limpo e sem o vazio, e o que a identifica, no formato da eventos.cargas. sem_ano é a chave que ela teria sem data.
create function eventos.ler_linha(p_dados jsonb) returns jsonb
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; j jsonb; v_data text;
begin
  v.perfil := 'mercado';
  v.fontes := '{}';
  v := eventos.com_dados(v, p_dados - 'fontes');
  if p_dados ? 'fontes' then  -- só a carga escreve as fontes, e a com_dados não as conhece
    v.fontes := array(select jsonb_array_elements_text(p_dados -> 'fontes'));
  end if;
  j := to_jsonb(v);
  v_data := coalesce(j ->> 'inicio', j ->> 'previsto');
  return jsonb_build_object(
    'dados', (select coalesce(jsonb_object_agg(d.key, d.value), '{}') from jsonb_each(j) d where p_dados ? d.key and d.value not in ('null', '[]')),
    'chave', md5(concat_ws('|', lower(j ->> 'nome'), j ->> 'link', left(v_data, 4))), 'sem_ano', md5(concat_ws('|', lower(j ->> 'nome'), j ->> 'link')),
    'nome', md5(lower(j ->> 'nome')), 'data', v_data, 'cidade', md5(lower(j ->> 'cidade')));
end $$;

-- O evento igual a uma linha: mesmo nome, data e cidade, e a cidade não informada casa com qualquer uma. O em uso vem antes do
-- excluído, e o da mesma cidade antes do que não tem cidade.
create function eventos.achar_igual(p_dados jsonb, out p_id bigint, out p_em_uso boolean)
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
begin
  select e.id, e.excluido_em is null into p_id, p_em_uso from eventos.eventos e
   where lower(e.nome) = lower(p_dados ->> 'nome')
     and e.inicio is not distinct from (p_dados ->> 'inicio')::date and e.previsto is not distinct from p_dados ->> 'previsto'
     and (e.cidade is null or p_dados ->> 'cidade' is null or lower(e.cidade) = lower(p_dados ->> 'cidade'))
   order by e.excluido_em is not null, lower(e.cidade) is distinct from lower(p_dados ->> 'cidade'), e.id limit 1;
end $$;

-- Liga a linha de chave nova ao evento da que saiu do arquivo, se é a continuação dela. A data mais exata vem antes: assim a mesma data ganha da linha sem data. Depois, a linha que não tem outro evento
-- igual a ela em uso, a cidade e a data que o evento tem hoje e o mesmo link. Cada linha antiga serve a uma nova só. A do evento que
-- perdeu a linha para outro não tem o nome: serve só à mesma linha, que faltou e volta com a data.
-- Devolve as linhas com dois sinais:
--   - continua: tem outra chave, e foi ligada ao evento da que saiu;
--   - exata: diz a data com mais precisão do que dizia, ou do que o evento diz.
create function eventos.religar(p_linhas jsonb[]) returns jsonb[]
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare r record;
begin
  for r in
    select x.i::int as i
      from unnest(p_linhas) with ordinality x(l, i) join eventos.cargas c on c.chave = x.l ->> 'chave' join eventos.eventos e on e.id = c.evento_id
     where length(x.l ->> 'data') > least(length(coalesce(c.data, '')), length(coalesce(e.inicio::text, e.previsto, '')))
  loop
    p_linhas[r.i] := p_linhas[r.i] || '{"exata": true}';
  end loop;
  for r in
    with linhas as (select i::int as i, l ->> 'chave' as chave, l ->> 'sem_ano' as sem_ano, l ->> 'nome' as nome, l ->> 'data' as data, l ->> 'cidade' as cidade
                      from unnest(p_linhas) with ordinality x(l, i) where l is not null),
         antigas as (select c.*, case when c.nome = '' then c.chave else c.nome end as procura, e.cidade as cidade_evento, md5(lower(e.cidade)) as cidade_hoje, coalesce(e.inicio::text, e.previsto) as data_hoje
                       from eventos.cargas c join eventos.eventos e on e.id = c.evento_id
                      where not exists (select 1 from linhas x where x.chave = c.chave))
    select n.i, n.chave, c.chave as antiga,
           length(n.data) > least(length(coalesce(c.data, '')), length(coalesce(c.data_hoje, ''))) as exata
      from linhas n cross join lateral (values (n.nome), (n.sem_ano)) p(procura) join antigas c on c.procura = p.procura
     where (n.cidade is null or n.cidade in (c.cidade, c.cidade_hoje) or c.cidade is null and c.cidade_hoje is null)
       and (c.data is not distinct from n.data
            or starts_with(n.data, coalesce(c.data, '')) and left(n.data, 4) = coalesce(left(c.data_hoje, 4), left(n.data, 4)))
     order by length(c.data) desc nulls last,
              coalesce((select a.p_em_uso and a.p_id <> c.evento_id from eventos.achar_igual(jsonb_build_object('cidade', c.cidade_evento) || (p_linhas[n.i] -> 'dados')) a), false),
              coalesce(n.cidade in (c.cidade, c.cidade_hoje), false) desc, n.data is distinct from c.data_hoje,
              c.chave <> n.sem_ano, n.data, n.chave, c.vez
  loop
    update eventos.cargas c set chave = r.chave
     where c.chave = r.antiga and not exists (select 1 from eventos.cargas x where x.chave = r.chave);
    if found then
      p_linhas[r.i] := p_linhas[r.i] || jsonb_build_object('continua', true, 'exata', r.exata);
    end if;
  end loop;
  return p_linhas;
end $$;

-- Solta do evento a linha que não é mais dele, e devolve o número dela, para ser carregada de novo:
--   - a que diz outra data que a primeira linha do evento, ou outra cidade que a primeira que diz uma, se o evento também não está na
--     data e na cidade dela;
--   - a do evento excluído, a religada que o deixaria repetido, ou a que ficou mais exata que ele, se há em uso um igual a ela que não
--     esteja para mudar.
-- Ela já fica ligada a esse igual. À linha sem cidade serve só o da cidade do evento dela, e carregada de novo ela não a diz mais.
-- p_espera diz se a mais exata que não pôde mudar o evento ainda pode sair dele.
create function eventos.soltar(p_linhas jsonb[], p_itens jsonb[], p_chaves text[], p_presos bigint[], p_espera boolean) returns int[]
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v_soltas int[] := '{}'; v_outro bigint; v_deixados bigint[] := '{}'; r record;
begin
  for r in
    with linhas as materialized (
      select u.i::int as i, u.l, u.l ->> 'chave' as chave, u.l ->> 'data' as data, u.l ->> 'cidade' as cidade, u.item ->> 'em' as em, c.evento_id,
             first_value(u.l ->> 'data') over (partition by c.evento_id order by c.vez) as data_dona,
             first_value(u.l ->> 'cidade') over (partition by c.evento_id order by u.l ->> 'cidade' is null, c.vez) as cidade_dona,
             e.cidade as cidade_evento, e.excluido_em is null as em_uso, coalesce(e.inicio::text, e.previsto) as data_hoje, md5(lower(e.cidade)) as cidade_hoje
        from unnest(p_linhas, p_itens) with ordinality u(l, item, i) join eventos.cargas c on c.chave = u.l ->> 'chave' join eventos.eventos e on e.id = c.evento_id),
    vistas as (
      select x.*, coalesce(x.em_uso and (x.data is distinct from x.data_dona or x.cidade <> x.cidade_dona)
                           and (x.data is distinct from x.data_hoje or x.cidade <> x.cidade_hoje), false) as separa from linhas x)
    select x.* from vistas x where x.separa or x.em = 'excluido' or x.em = 'repetido' and x.l ? 'continua' or (x.l ->> 'exata')::boolean
     order by x.separa, x.cidade is null, x.chave
  loop
    v_outro := (select a.p_id from eventos.achar_igual(jsonb_build_object('cidade', r.cidade_evento) || (r.l -> 'dados')) a
                 where a.p_em_uso and a.p_id <> r.evento_id and a.p_id <> all (p_presos));
    -- enquanto uma linha sai do evento, ou espera para sair, as outras dele não se comparam com ela
    if not r.separa and (v_outro is not null or p_espera and (r.l ->> 'exata')::boolean and r.em = 'repetido') then
      v_deixados := v_deixados || r.evento_id;
    end if;
    continue when v_outro is null and (not r.separa or r.evento_id = any (v_deixados));
    -- O evento que fica sem linha no arquivo guarda uma, para a resposta o mostrar. Sem o nome, a religar não põe nele a linha de outra
    -- data, que seria outra edição. A chave da que saiu leva o id dele, e não está em arquivo nenhum.
    delete from eventos.cargas c where c.chave = r.chave and exists (select 1 from eventos.cargas k where k.evento_id = c.evento_id and k.chave <> c.chave);
    update eventos.cargas c set nome = '', chave = case when c.chave = r.chave then md5(c.chave || '|' || c.evento_id) else c.chave end
     where c.evento_id = r.evento_id
       and not exists (select 1 from eventos.cargas k where k.evento_id = c.evento_id and k.chave <> r.chave and k.chave = any (p_chaves));
    if v_outro is not null then
      insert into eventos.cargas (chave, evento_id, nome, data, cidade) values (r.chave, v_outro, r.l ->> 'nome', r.data, r.cidade);
    end if;
    v_soltas := v_soltas || r.i;
  end loop;
  return v_soltas;
end $$;

-- Uma linha já lida. Devolve o evento dela e o que aconteceu: novo, atualizado, igual, mantido (o arquivo traz outro valor, e vale o
-- do banco), excluido ou repetido (mudar o evento o deixaria igual a outro, então ele fica como está). p_ficou são os campos em que
-- vale o do banco. p_chaves são as linhas do arquivo, p_presos os eventos que querem mudar e não podem, e p_espera diz se o evento
-- igual a uma linha ainda pode nascer nesta carga.
create function eventos.carregar_um(p_linha jsonb, p_chaves text[], p_presos bigint[], p_espera boolean, out p_id bigint, out p_resultado text, out p_ficou text[])
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare
  v_dados jsonb := p_linha -> 'dados'; v_vazio constant text := md5('[]'); v_vez bigint; v_dona boolean; v_mudam text[]; v_livres text[]; v_pessoa text[];
  v eventos.eventos; v_novo eventos.eventos; v_atual jsonb; v_depois jsonb; v_marcas jsonb; v_eram jsonb;
begin
  select c.evento_id, c.vez into p_id, v_vez from eventos.cargas c where c.chave = p_linha ->> 'chave';
  if p_id is null then
    p_id := (select a.p_id from eventos.achar_igual(v_dados) a);
    if p_id = any (p_presos) then  -- o evento igual a ela está para mudar: a linha espera
      p_resultado := 'repetido';
      return;
    end if;
    if p_id is null then
      v.perfil := 'mercado';
      v.fontes := '{}';
      v.outros_segmentos := '{}';
      v_novo := jsonb_populate_record(v, v_dados);
      insert into eventos.eventos (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
          perfil, organizador, link, data_origem, fontes, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
      values (v_novo.nome, v_novo.inicio, v_novo.fim, v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,
          v_novo.segmento, v_novo.outros_segmentos, v_novo.formato, v_novo.perfil, v_novo.organizador, v_novo.link, v_novo.data_origem,
          v_novo.fontes, v_novo.observacao, v_novo.porta, v_novo.porta_situacao, v_novo.porta_link, v_novo.prazo, v_novo.porta_conferida_em)
      returning id into p_id;
      insert into eventos.marcas (evento_id, marcas)
      select p_id, jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(to_jsonb(v_novo) - '{id,acompanhado,excluido_em,motivo_exclusao}'::text[]) n;
      p_resultado := 'novo';
    end if;
    insert into eventos.cargas (chave, evento_id, nome, data, cidade)
    values (p_linha ->> 'chave', p_id, p_linha ->> 'nome', p_linha ->> 'data', p_linha ->> 'cidade') returning vez into v_vez;
    if p_resultado is not null then
      return;
    end if;
  end if;

  select e.* into v from eventos.eventos e where e.id = p_id;
  v_atual := to_jsonb(v) - '{id,acompanhado,excluido_em,motivo_exclusao}'::text[];
  -- o valor que a carga não escreveu ganha a marca vazia, que nunca bate: apagado depois, também não é dela
  select m.marcas into v_eram from eventos.marcas m where m.evento_id = p_id;
  v_marcas := coalesce(v_eram, '{}') || (select coalesce(jsonb_object_agg(n.key, ''), '{}') from jsonb_each_text(v_atual) n
                                          where n.value <> '[]' and md5(n.value) is distinct from v_eram ->> n.key);
  if v_marcas is distinct from v_eram then
    insert into eventos.marcas (evento_id, marcas) values (p_id, v_marcas) on conflict (evento_id) do update set marcas = excluded.marcas;
  end if;
  if v.excluido_em is not null then
    p_resultado := 'excluido';
    return;
  end if;

  if v_atual || v_dados = v_atual then  -- nada novo na linha, que é o caso comum
    p_resultado := 'igual';
    p_ficou := '{}';
    return;
  end if;

  v_dona := not exists (select 1 from eventos.cargas c where c.evento_id = p_id and c.vez < v_vez and c.chave = any (p_chaves));
  v_pessoa := array(select jsonb_object_keys(m.campos) from eventos.mudancas m where m.evento_id = p_id and m.por is not null);
  v_mudam := eventos.grupos_que_mudam(v_atual, v_dados);
  with campos as (
    -- livre: vazio desde sempre, ou como a carga deixou, se a linha é a que muda o evento. A lista vazia não aceita nulo
    select c.campo, c.grupo, c.campo <> all (v_pessoa)
           and (coalesce(v_atual ->> c.campo, '[]') = '[]' and coalesce(v_marcas ->> c.campo, v_vazio) = v_vazio
                or v_dona and coalesce(md5(v_atual ->> c.campo) = v_marcas ->> c.campo, false)) as livre
      from (values ('nome', 'nome'), ('link', 'link'), ('modalidade', 'modalidade'), ('formato', 'formato'), ('perfil', 'perfil'),
              ('organizador', 'organizador'), ('fontes', 'fontes'), ('observacao', 'observacao'),
              ('inicio', 'inicio'), ('fim', 'inicio'), ('previsto', 'inicio'), ('data_origem', 'inicio'),
              ('cidade', 'cidade'), ('uf', 'cidade'), ('local', 'cidade'), ('segmento', 'segmento'), ('outros_segmentos', 'segmento'),
              ('porta', 'porta'), ('porta_situacao', 'porta'), ('porta_link', 'porta'), ('prazo', 'porta'), ('porta_conferida_em', 'porta')
           ) c(campo, grupo))  -- o grupo tem o nome do campo de que os outros dependem
  select coalesce(array_agg(c.campo), '{}') into v_livres from campos c join campos p on p.campo = c.grupo
   where c.livre
     -- a linha perdeu o dia, a cidade, o segmento ou a porta, ou alguém tirou: o resto que ela traz é de outro valor
     and case when v_atual ->> c.grupo is null then p.livre or not v_dados ? c.grupo else v_dados ? c.grupo end
     and not (c.grupo = any (v_mudam) and exists (select 1 from campos x where x.grupo = c.grupo and not x.livre));

  -- o grupo que muda, e não está preso, tem o principal entre os livres
  v_depois := eventos.com_carga(v_atual, (select coalesce(jsonb_object_agg(d.key, d.value), '{}') from jsonb_each(v_dados) d where d.key = any (v_livres)),
                                array(select m from unnest(v_mudam) m where m = any (v_livres)));
  p_ficou := array(select d.key from jsonb_each(eventos.com_carga(v_atual, v_dados, v_mudam)) d where d.value <> v_depois -> d.key order by d.key);
  -- Nada da linha mais exata entra no evento dela se há outro igual a ela em uso, ou se outra linha do arquivo ainda pode trazer esse
  -- outro nesta carga: a soltar a passa para ele. Não é outro o que também seria igual ao evento dela, como ele fica.
  if (p_linha ->> 'exata')::boolean
     and ((select a.p_em_uso and a.p_id <> v.id from eventos.achar_igual(jsonb_build_object('cidade', v.cidade) || v_dados) a)
          or p_espera and p_linha ? 'par'
             and ((lower(v_depois ->> 'nome'), v_depois ->> 'inicio', v_depois ->> 'previsto')
                    is distinct from (lower(v_dados ->> 'nome'), v_dados ->> 'inicio', v_dados ->> 'previsto')
                  or (p_linha ->> 'par')::boolean and lower(v_depois ->> 'cidade') <> lower(v_dados ->> 'cidade'))) then
    p_resultado := 'repetido';
    return;
  end if;
  if v_depois = v_atual then
    p_resultado := 'mantido';
    return;
  end if;
  v_novo := jsonb_populate_record(v, v_depois);
  begin
    -- a regra da corrigir_evento: um par que já estava na base não trava os outros campos
    if (lower(v_novo.nome), v_novo.inicio, v_novo.previsto, lower(v_novo.cidade))
       is distinct from (lower(v.nome), v.inicio, v.previsto, lower(v.cidade)) then
      perform eventos.recusar_repetido(v_novo);
    end if;
    update eventos.eventos
       set (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
            perfil, organizador, link, data_origem, fontes, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
         = (v_novo.nome, v_novo.inicio, v_novo.fim, v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,
            v_novo.segmento, v_novo.outros_segmentos, v_novo.formato, v_novo.perfil, v_novo.organizador, v_novo.link, v_novo.data_origem,
            v_novo.fontes, v_novo.observacao, v_novo.porta, v_novo.porta_situacao, v_novo.porta_link, v_novo.prazo, v_novo.porta_conferida_em)
     where id = p_id;
    -- todos os campos livres, e não só os que vieram: o dia publicado também apaga a previsão
    update eventos.marcas m
       set marcas = m.marcas || (select jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(v_depois) n where n.key = any (v_livres))
     where m.evento_id = p_id;
    p_resultado := 'atualizado';
  exception when unique_violation then
    p_resultado := 'repetido';
  end;
end $$;

-- 2. A rota ----------------------------------------------------------------------------------------------------------

create function eventos.carregar_eventos(p_eventos jsonb, p_gravar boolean default false) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set statement_timeout = '45s' set enable_seqscan = off as $$
declare
  v_saida jsonb := '{"novo": [], "atualizado": [], "igual": [], "mantido": [], "excluido": [], "repetido": [], "recusado": []}';
  v_dados jsonb; i int; r record; v_estado text; v_regra text;
  -- por número de linha: a linha lida, a chave dela e o resultado
  v_lidas jsonb[]; v_chaves text[] := '{}'; v_itens jsonb[];
  v_fila int[]; v_resto int[]; v_repetidas int[] := '{}'; v_soltas int[]; v_presos bigint[];
  v_fase int := 1;  -- 1: todas entram; 2: as linhas de um mesmo evento se separam; 3: a que esperava um igual a ela fica com o que tem
begin
  if jsonb_typeof(p_eventos) is distinct from 'array' then
    raise exception 'eventos: p_eventos tem de ser uma lista' using errcode = '22P02';
  end if;
  -- As duas vão inteiras às peças, que contam a partir de 1. Gravada primeiro na posição 2, a lista vazia passaria a começar nela.
  v_lidas := array_fill(null::jsonb, array[jsonb_array_length(p_eventos)]);
  v_itens := v_lidas;
  -- Quem corrige ou inclui espera a carga acabar, e outra carga também: sem isto, a carga regravaria por cima de uma correção feita
  -- depois da leitura. Pela API, quem espera mais que o lock_timeout dela recebe 55P03, sem gravar nada. Quem só lê não espera.
  lock table eventos.eventos in exclusive mode;
  begin
    for v_dados, i in select d.value, d.ordinality from jsonb_array_elements(p_eventos) with ordinality d order by d.ordinality loop
      begin
        v_dados := eventos.ler_linha(v_dados);
        if v_dados ->> 'chave' = any (v_chaves) then  -- a segunda apagaria a primeira, sem aviso
          raise exception 'eventos: a chave já veio nesta carga' using errcode = '23505', constraint = 'linha_repetida';
        end if;
        v_lidas[i] := v_dados;
        v_chaves[i] := v_dados ->> 'chave';
      exception when others then
        -- a mensagem e o detalhe do Postgres citam o valor recusado: sai só o nome da regra, ou o código do erro
        get stacked diagnostics v_estado = returned_sqlstate, v_regra = constraint_name;
        v_itens[i] := jsonb_build_object('em', 'recusado', 'erro', coalesce(nullif(v_regra, ''), v_estado));
      end;
    end loop;
    v_lidas := eventos.religar(v_lidas);
    -- a mais exata que tem no arquivo outra linha igual a ela, de outro evento em uso ou ainda sem evento. par diz se essa outra traz a cidade
    for r in with linhas as materialized (
               select u.i::int as i, u.l ->> 'nome' as nome, u.l ->> 'data' as data, u.l ->> 'cidade' as cidade, (u.l ->> 'exata')::boolean as exata,
                      c.evento_id, md5(lower(e.cidade)) as cidade_hoje, e.excluido_em
                 from unnest(v_lidas) with ordinality u(l, i) left join eventos.cargas c on c.chave = u.l ->> 'chave' left join eventos.eventos e on e.id = c.evento_id)
             select a.i, bool_or(b.cidade is not null) as com_cidade from linhas a join linhas b on b.nome = a.nome and b.data = a.data
              where a.exata and b.evento_id is distinct from a.evento_id and b.excluido_em is null
                and coalesce(b.cidade = coalesce(a.cidade, a.cidade_hoje), true)
              group by a.i loop
      v_lidas[r.i] := v_lidas[r.i] || jsonb_build_object('par', r.com_cidade);
    end loop;
    -- Antes vai a primeira linha de cada evento, que é quem o muda: as outras dependem de onde ele fica, e a nova pode estar na data
    -- que ele deixa. A ordem é a da ligação e, nas que ainda não têm evento, a da cidade, da data e da chave, nunca a do arquivo.
    v_fila := array(select x.i from (select s.i, c.vez, min(c.vez) over (partition by c.evento_id) as primeira
                                       from generate_subscripts(v_chaves, 1) s(i) join eventos.cargas c on c.chave = v_chaves[s.i]) x
                     where x.vez = x.primeira order by x.vez);
    v_resto := array(select s.i from generate_subscripts(v_chaves, 1) s(i) where v_chaves[s.i] is not null and s.i <> all (v_fila));
    loop
      loop  -- a repetida volta à fila enquanto alguma andar
        v_presos := array(select c.evento_id from unnest(v_repetidas) u(i) join eventos.cargas c on c.chave = v_chaves[u.i]);
        v_repetidas := '{}';
        foreach i in array v_fila loop
          begin
            select * into r from eventos.carregar_um(v_lidas[i], v_chaves, v_presos, v_fase < 3);
            v_itens[i] := jsonb_build_object('em', case when r.p_resultado in ('igual', 'mantido') and v_itens[i] @> jsonb_build_object('em', 'atualizado', 'id', r.p_id)
                                                     then 'atualizado' else r.p_resultado end, 'id', r.p_id)  -- já tinha mudado o evento nesta carga
                          || case when r.p_ficou <> '{}' then jsonb_build_object('ficou', r.p_ficou) else '{}' end;
            if r.p_resultado = 'repetido' then
              v_repetidas := v_repetidas || i;
            end if;
          exception when others then
            get stacked diagnostics v_estado = returned_sqlstate, v_regra = constraint_name;
            v_itens[i] := jsonb_build_object('em', 'recusado', 'erro', coalesce(nullif(v_regra, ''), v_estado));
          end;
        end loop;
        exit when cardinality(v_repetidas) in (0, cardinality(v_fila));
        v_fila := v_repetidas;
      end loop;
      v_presos := array(select c.evento_id from unnest(v_repetidas) u(i) join eventos.cargas c on c.chave = v_chaves[u.i]);
      v_soltas := eventos.soltar(v_lidas, v_itens, v_chaves, v_presos, v_fase = 1);
      if v_resto || v_soltas = '{}' then
        exit when v_repetidas = '{}' or v_fase = 3;
        v_fase := v_fase + 1;
        v_fila := v_repetidas;
        continue;
      end if;
      foreach i in array v_soltas loop
        v_lidas[i] := v_lidas[i] - '{exata,continua}'::text[];
      end loop;
      -- as outras linhas do evento que uma deixou também voltam: a primeira delas passa a mudá-lo
      v_fila := array(select u.i from unnest(v_repetidas) with ordinality u(i, o) where u.i <> all (v_soltas) order by u.o)
                || array(select s.i from generate_subscripts(v_chaves, 1) s(i) left join eventos.cargas c on c.chave = v_chaves[s.i]
                          where s.i = any (v_resto || v_soltas) or s.i <> all (v_repetidas) and v_itens[s.i] ? 'ficou'
                                and c.evento_id in (select (v_itens[k.i] ->> 'id')::bigint from unnest(v_soltas) k(i))
                          order by c.vez, v_lidas[s.i] ->> 'cidade' is null, v_lidas[s.i] ->> 'data', v_chaves[s.i]);
      v_resto := '{}';
    end loop;
    -- a mais exata que ficou esperando guarda a data que dizia: na carga seguinte ela ainda é a mais exata
    update eventos.cargas c set nome = u.l ->> 'nome', data = u.l ->> 'data', cidade = u.l ->> 'cidade' from unnest(v_lidas, v_itens) u(l, item)
     where c.chave = u.l ->> 'chave' and (c.nome, c.data, c.cidade) is distinct from (u.l ->> 'nome', u.l ->> 'data', u.l ->> 'cidade')
       and ((u.l ->> 'exata')::boolean and u.item ->> 'em' = 'repetido') is not true;
    -- a linha que saiu do arquivo, e deixou outra no evento, perde a vez: se voltar, não tira dela o evento
    for r in select c.chave from eventos.cargas c
               join (select k.evento_id, max(k.vez) as ultima from eventos.cargas k where k.chave = any (v_chaves) group by k.evento_id) d on d.evento_id = c.evento_id
              where c.vez < d.ultima and c.chave <> all (v_chaves) order by c.vez loop
      update eventos.cargas c set vez = default where c.chave = r.chave;
    end loop;
    select v_saida || coalesce(jsonb_object_agg(x.em, x.itens), '{}') into v_saida
      from (select u.item ->> 'em' as em, jsonb_agg(jsonb_build_object('linha', u.linha) || (u.item - 'em')
                     || case when v_lidas[u.linha] ? 'continua' then '{"continua": true}' else '{}'::jsonb end order by u.linha) as itens
              from unnest(v_itens) with ordinality u(item, linha) group by 1) x;
    v_saida := v_saida || jsonb_build_object('fora_do_arquivo', (select coalesce(jsonb_agg(e.id order by e.id), '[]') from eventos.eventos e
      where e.excluido_em is null and exists (select 1 from eventos.cargas c where c.evento_id = e.id)
        and not exists (select 1 from eventos.cargas c where c.evento_id = e.id and c.chave = any (v_chaves))));
    if p_gravar is not true or v_saida -> 'recusado' <> '[]' then
      raise exception 'eventos: desfaz a simulação' using errcode = 'EV000';
    end if;
    return v_saida || '{"gravado": true}';
  exception when sqlstate 'EV000' then
    return v_saida || '{"gravado": false}';
  end;
end $$;
comment on function eventos.carregar_eventos(jsonb, boolean) is
  'Carrega uma lista de eventos, com os campos da incluir_evento e fontes. Sem p_gravar = true, ou com linha recusada, nada fica gravado. Devolve cada linha da lista em um destes: novo, atualizado, igual, mantido, excluido e repetido, com a linha, o id e, em ficou, os campos em que vale o do banco; ou recusado, com a linha e o erro. continua: a linha tem outra chave, e foi ligada ao evento da que saiu do arquivo. Em fora_do_arquivo, os ids dos eventos cuja linha não veio.';

-- 3. Quem executa o quê ----------------------------------------------------------------------------------------------

revoke all on function eventos.grupos_que_mudam(jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.com_carga(jsonb, jsonb, text[]) from public, anon, authenticated, service_role;
revoke all on function eventos.ler_linha(jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.achar_igual(jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.religar(jsonb[]) from public, anon, authenticated, service_role;
revoke all on function eventos.soltar(jsonb[], jsonb[], text[], bigint[], boolean) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_um(jsonb, text[], bigint[], boolean) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_eventos(jsonb, boolean) from public, anon, authenticated, service_role;
grant usage on schema eventos to service_role;
grant execute on function eventos.carregar_eventos(jsonb, boolean) to service_role;
