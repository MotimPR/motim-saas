-- Módulo Porta-vozes, fase 1A, parte 2: a rota por onde a base de eventos entra no banco (projeto P-MOT-28).
-- Nome no Supabase: saas_eventos_2_carga. Vem depois da saas_eventos_1_base_porta_e_historico.
--
-- Nenhum evento entra por esta migração: quem manda os dados é o python -m motim_crawler.eventos, de arquivos fora do repositório.
--
-- O que cria, no esquema eventos:
--   - eventos.cargas             de que linha do arquivo veio cada evento, e o que a carga escreveu nele por último;
--   - eventos.carregar_eventos   a rota, só para a service_role; simula, a não ser com p_gravar = true.
--
-- Rodar de novo não duplica. A linha do arquivo é achada, nesta ordem:
--   1. pela chave: nome, link e ano, como estão no arquivo. Ela não muda quando alguém corrige o evento. O link sozinho não serve,
--      porque o site de um organizador é o link de mais de um evento dele;
--   2. pela linha que saiu do arquivo, do mesmo nome e da mesma cidade (ou sem cidade em uma das duas), com a mesma data (só o link
--      mudou) ou com uma menos exata (o evento sem data ganhou uma, ou o mês virou dia), se o banco não tiver o evento em outro ano.
--      A linha nova fica com o evento e com as marcas da antiga: o corrigido, o excluído e o apagado continuam assim;
--   3. pela regra da incluir_evento: mesmo nome, data e cidade é o mesmo evento. É como se acha o que foi incluído à mão, e nele a
--      carga só preenche o que está vazio.
-- Fora disso é evento novo: o outro ano é outra edição, a linha que perde a data é a edição que falta, e quem muda de nome, ou de
-- link e de dia ao mesmo tempo, não é reconhecido. Por isso a resposta diz a linha de cada novo e os eventos cuja linha saiu do
-- arquivo, que ficam no banco como estão.
--
-- Rodar de novo não apaga correção: a carga só muda o campo que ainda está como ela deixou e em que nenhuma pessoa mexeu, pelo
-- histórico. Vale também para o que o robô ou o dono do banco escreveu. Campos que só fazem sentido juntos (data, lugar, segmento e
-- porta) ficam ou mudam juntos. Evento excluído por uma pessoa não volta.
--
-- Vazio no arquivo não apaga o que está no banco, com uma exceção: se o dia, a cidade, o segmento ou a porta mudou, o resto do grupo
-- que a linha não traz é do valor antigo, e sai. E a linha que perdeu o dia, a cidade, o segmento ou a porta não mexe no grupo.
--
-- A ordem das linhas não muda o resultado: primeiro as que já têm evento, depois as novas. A mudança que deixaria um evento igual a
-- outro espera esse outro mudar. Se dois trocam de data entre si, ficam como estão, com aviso.
--
-- É tudo ou nada: uma linha recusada, e nada é gravado. Duas linhas com a mesma chave na mesma carga também são recusa. A resposta
-- traz só ids, números de linha, nomes de campo e o nome da regra que recusou.
--
-- Dado pessoal: nome, link, cidade e marcas são guardados em md5, sem o texto. O roteiro da saas_eventos_1 para o pedido de uma
-- pessoa segue o mesmo, e a carga seguinte não traz o texto de volta, porque o campo deixou de estar como ela o escreveu. Mas, se a
-- linha voltar como evento novo (outro nome, outro ano, ou outro link e outro dia), o texto volta com ela: tirar também do arquivo.
--
-- Quem lê e quem escreve: a service_role ganha a entrada no esquema e o execute na carregar_eventos, e nada mais. Ninguém tem
-- privilégio de tabela. As rotas da conta logada não mudam.
--
-- Tempo: a API corta em 8 s o comando de quem não tem limite próprio, e a base inteira pode passar disso. Por isso a rota traz o
-- dela, de 30 s, que o PostgREST aplica antes de chamar a função.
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
  marcas     jsonb not null default '{}'
);
comment on table eventos.cargas is
  'De que linha do arquivo da carga veio cada evento. Um evento pode ter mais de uma. A linha que sai do arquivo continua aqui.';
comment on column eventos.cargas.chave is 'md5 do nome, do link e do ano, como estão no arquivo.';
comment on column eventos.cargas.nome is 'md5 do nome no arquivo. Com a data e a cidade, acha o evento quando a chave da linha muda.';
comment on column eventos.cargas.data is 'O dia ou a previsão no arquivo. Nulo: a linha não tinha data.';
comment on column eventos.cargas.cidade is 'md5 da cidade no arquivo.';
comment on column eventos.cargas.marcas is
  '{"campo": md5 do valor que a carga deixou}. Campo com outro valor hoje foi mudado depois: a carga não mexe mais nele.';

alter table eventos.cargas enable row level security;
alter table eventos.cargas force row level security;
revoke all on table eventos.cargas from public, anon, authenticated, service_role;

-- 1. Peças internas: ninguém executa por fora ------------------------------------------------------------------------

-- A com_dados da saas_eventos_1, mais as fontes, que só a carga escreve, e com o grupo mudando inteiro: com outra data, outro lugar,
-- outro segmento ou outra porta, o que a linha não traz do grupo é do valor antigo, e sai.
create function eventos.com_carga(p_evento eventos.eventos, p_dados jsonb) returns eventos.eventos
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; a jsonb := to_jsonb(p_evento); n jsonb := p_dados - 'fontes'; v_saem jsonb := '{}';
begin
  if coalesce(n ->> 'inicio', n ->> 'previsto') <> coalesce(a ->> 'inicio', a ->> 'previsto', '') then
    v_saem := v_saem || '{"fim": null, "data_origem": null}';
  end if;
  if lower(n ->> 'cidade') <> lower(a ->> 'cidade') or n ->> 'uf' <> a ->> 'uf' then
    v_saem := v_saem || '{"uf": null, "local": null}';
  end if;
  if n ->> 'segmento' <> a ->> 'segmento' then
    v_saem := v_saem || '{"outros_segmentos": null}';
  end if;
  if n ->> 'porta' <> a ->> 'porta' or n ->> 'porta_link' <> a ->> 'porta_link' then
    v_saem := v_saem || '{"porta_situacao": null, "porta_link": null, "prazo": null, "porta_conferida_em": null}';
  end if;
  v := eventos.com_dados(p_evento, v_saem || n);
  if p_dados ? 'fontes' then
    v.fontes := array(select jsonb_array_elements_text(p_dados -> 'fontes'));
  end if;
  return v;
end $$;

-- O que a linha traz, limpo e sem o vazio, e o que a identifica, no formato da eventos.cargas. sem_ano é a chave que ela teria sem data.
create function eventos.ler_linha(p_dados jsonb) returns jsonb
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; j jsonb; v_data text;
begin
  v.perfil := 'mercado';
  v.fontes := '{}';
  j := to_jsonb(eventos.com_carga(v, p_dados));
  v_data := coalesce(j ->> 'inicio', j ->> 'previsto');
  return jsonb_build_object(
    'dados', (select coalesce(jsonb_object_agg(d.key, d.value), '{}') from jsonb_each(j) d where p_dados ? d.key and d.value not in ('null', '[]')),
    'chave', md5(concat_ws('|', lower(j ->> 'nome'), j ->> 'link', left(v_data, 4))), 'sem_ano', md5(concat_ws('|', lower(j ->> 'nome'), j ->> 'link')),
    'nome', md5(lower(j ->> 'nome')), 'data', v_data, 'cidade', md5(lower(j ->> 'cidade')));
end $$;

-- A linha com chave nova que é a continuação de uma que saiu do arquivo fica com o evento e as marcas dela. A data mais exata vem
-- antes, depois a mesma cidade e o mesmo link: assim a mesma data ganha da linha sem data. Cada linha antiga serve a uma nova só.
create function eventos.religar(p_linhas jsonb[]) returns void
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare r record;
begin
  for r in
    with linhas as (select l ->> 'chave' as chave, l ->> 'sem_ano' as sem_ano, l ->> 'nome' as nome, l ->> 'data' as data,
                           l ->> 'cidade' as cidade, u.ordem
                      from unnest(p_linhas) with ordinality u(l, ordem))
    select n.chave, c.chave as antiga
      from linhas n join eventos.cargas c on c.nome = n.nome join eventos.eventos e on e.id = c.evento_id
     where not exists (select 1 from linhas x where x.chave = c.chave)
       and (c.cidade is null or n.cidade is null or c.cidade = n.cidade)
       and (c.data is not distinct from n.data
            or starts_with(n.data, coalesce(c.data, ''))
               and left(n.data, 4) = coalesce(extract(year from e.inicio)::text, left(e.previsto, 4), left(n.data, 4)))
     order by length(c.data) desc nulls last, c.cidade is distinct from n.cidade, c.chave <> n.sem_ano, n.ordem, c.evento_id
  loop
    update eventos.cargas c set chave = r.chave
     where c.chave = r.antiga and not exists (select 1 from eventos.cargas x where x.chave = r.chave);
  end loop;
end $$;

-- Uma linha já lida. Devolve o evento dela e o que aconteceu: novo, atualizado, igual, mantido (o arquivo traz outro valor, e vale o
-- do banco), excluido ou repetido (mudar o evento o deixaria igual a outro, então ele fica como está). p_ficou são os campos em que
-- vale o do banco.
create function eventos.carregar_um(p_linha jsonb, out p_id bigint, out p_resultado text, out p_ficou text[])
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare
  v_dados jsonb := p_linha -> 'dados'; v_chave text := p_linha ->> 'chave';
  v eventos.eventos; v_novo eventos.eventos; v_atual jsonb; v_depois jsonb; v_marcas jsonb; v_livres text[]; v_pessoa text[];
begin
  select c.evento_id, c.marcas into p_id, v_marcas from eventos.cargas c where c.chave = v_chave;
  if p_id is not null then
    update eventos.cargas c set data = p_linha ->> 'data', cidade = p_linha ->> 'cidade'
     where c.chave = v_chave and (c.data, c.cidade) is distinct from (p_linha ->> 'data', p_linha ->> 'cidade');
  else
    v.perfil := 'mercado';
    v.fontes := '{}';
    v_novo := eventos.com_carga(v, v_dados);
    -- o em uso vem antes do excluído, e o da mesma cidade antes do que não tem cidade
    select e.id into p_id from eventos.eventos e
     where lower(e.nome) = lower(v_novo.nome)
       and e.inicio is not distinct from v_novo.inicio and e.previsto is not distinct from v_novo.previsto
       and (e.cidade is null or v_novo.cidade is null or lower(e.cidade) = lower(v_novo.cidade))
     order by e.excluido_em is not null, lower(e.cidade) is distinct from lower(v_novo.cidade), e.id limit 1;
    v_marcas := '{}';  -- já estava na base sem ser desta linha: sem marcas, a carga só preenche o que está vazio
    if p_id is null then
      insert into eventos.eventos (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
          perfil, organizador, link, data_origem, fontes, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
      values (v_novo.nome, v_novo.inicio, v_novo.fim, v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,
          v_novo.segmento, v_novo.outros_segmentos, v_novo.formato, v_novo.perfil, v_novo.organizador, v_novo.link, v_novo.data_origem,
          v_novo.fontes, v_novo.observacao, v_novo.porta, v_novo.porta_situacao, v_novo.porta_link, v_novo.prazo, v_novo.porta_conferida_em)
      returning id into p_id;
      v_marcas := (select jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(to_jsonb(v_novo)) n);
      p_resultado := 'novo';
    end if;
    insert into eventos.cargas (chave, evento_id, nome, data, cidade, marcas)
    values (v_chave, p_id, p_linha ->> 'nome', p_linha ->> 'data', p_linha ->> 'cidade', v_marcas);
  end if;

  select e.* into v from eventos.eventos e where e.id = p_id;
  if v.excluido_em is not null then
    p_resultado := 'excluido';
  end if;
  if p_resultado is not null then
    return;
  end if;

  v_atual := to_jsonb(v);
  v_pessoa := array(select jsonb_object_keys(m.campos) from eventos.mudancas m where m.evento_id = p_id and m.por is not null);
  with campos as (
    -- a lista vazia não aceita nulo: sem marca, é o vazio de quem incluiu à mão
    select c.campo, c.grupo, c.campo <> all (v_pessoa)
           and (md5(v_atual ->> c.campo) is not distinct from v_marcas ->> c.campo or v_atual ->> c.campo = '[]' and not v_marcas ? c.campo) as livre
      from (values ('nome', 'nome'), ('link', 'link'), ('modalidade', 'modalidade'), ('formato', 'formato'), ('perfil', 'perfil'),
              ('organizador', 'organizador'), ('fontes', 'fontes'), ('observacao', 'observacao'),
              ('inicio', 'inicio'), ('fim', 'inicio'), ('previsto', 'inicio'), ('data_origem', 'inicio'),
              ('cidade', 'cidade'), ('uf', 'cidade'), ('local', 'cidade'), ('segmento', 'segmento'), ('outros_segmentos', 'segmento'),
              ('porta', 'porta'), ('porta_situacao', 'porta'), ('porta_link', 'porta'), ('prazo', 'porta'), ('porta_conferida_em', 'porta')
           ) c(campo, grupo))  -- o grupo tem o nome do campo de que os outros dependem
  select coalesce(array_agg(c.campo), '{}') into v_livres from campos c
   where not exists (select 1 from campos x where x.grupo = c.grupo and not x.livre)
     -- a linha perdeu o dia, a cidade, o segmento ou a porta: o resto que ela traz é de outro valor
     and (v_atual ->> c.grupo is null or v_dados ? c.grupo);

  v_novo := eventos.com_carga(v, (select coalesce(jsonb_object_agg(d.key, d.value), '{}') from jsonb_each(v_dados) d where d.key = any (v_livres)));
  v_depois := to_jsonb(v_novo);
  p_ficou := array(select d.key from jsonb_each(to_jsonb(eventos.com_carga(v, v_dados))) d where d.value <> v_depois -> d.key order by d.key);
  if v_novo is not distinct from v then
    p_resultado := case when p_ficou = '{}' then 'igual' else 'mantido' end;
    return;
  end if;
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
    update eventos.cargas
       set marcas = marcas || (select jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(v_depois) n where n.key = any (v_livres))
     where chave = v_chave;
    p_resultado := 'atualizado';
  exception when unique_violation then
    p_resultado := 'repetido';
  end;
end $$;

-- 2. A rota ----------------------------------------------------------------------------------------------------------

create function eventos.carregar_eventos(p_eventos jsonb, p_gravar boolean default false) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set statement_timeout = '30s' as $$
declare
  v_saida jsonb := '{"novo": [], "atualizado": [], "igual": [], "mantido": [], "excluido": [], "repetido": [], "recusado": []}';
  v_dados jsonb; i int; r record; v_ja_tem boolean; v_estado text; v_regra text;
  -- por número de linha: a linha lida, a chave dela e o resultado
  v_lidas jsonb[] := '{}'; v_chaves text[] := '{}'; v_itens jsonb[] := '{}'; v_fila int[]; v_repetidas int[] := '{}';
begin
  if jsonb_typeof(p_eventos) is distinct from 'array' then
    raise exception 'eventos: p_eventos tem de ser uma lista' using errcode = '22P02';
  end if;
  -- Quem corrige ou inclui espera a carga acabar, e outra carga também: sem isto, a carga regravaria por cima de uma correção feita
  -- depois da leitura. Quem só lê não espera.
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
    perform eventos.religar(v_lidas);
    -- As que já têm evento vão antes: a linha nova pode estar na data que uma delas deixa. A repetida volta à fila enquanto alguma andar.
    foreach v_ja_tem in array array[true, false] loop
      v_fila := v_repetidas || array(
        select s from generate_subscripts(v_chaves, 1) s
         where v_chaves[s] is not null and exists (select 1 from eventos.cargas c where c.chave = v_chaves[s]) = v_ja_tem order by s);
      loop
        v_repetidas := '{}';
        foreach i in array v_fila loop
          begin
            select * into r from eventos.carregar_um(v_lidas[i]);
            v_itens[i] := jsonb_build_object('em', r.p_resultado, 'id', r.p_id)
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
    end loop;
    select v_saida || coalesce(jsonb_object_agg(x.em, x.itens), '{}') into v_saida
      from (select u.item ->> 'em' as em, jsonb_agg(jsonb_build_object('linha', u.linha) || (u.item - 'em') order by u.linha) as itens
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
  'Carrega uma lista de eventos, com os campos da incluir_evento e fontes. Sem p_gravar = true, ou com linha recusada, nada fica gravado. Devolve cada linha da lista em um destes: novo, atualizado, igual, mantido, excluido e repetido, com a linha, o id e, em ficou, os campos em que vale o do banco; ou recusado, com a linha e o erro. Em fora_do_arquivo, os ids dos eventos cuja linha não veio.';

-- 3. Quem executa o quê ----------------------------------------------------------------------------------------------

revoke all on function eventos.com_carga(eventos.eventos, jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.ler_linha(jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.religar(jsonb[]) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_um(jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_eventos(jsonb, boolean) from public, anon, authenticated, service_role;
grant usage on schema eventos to service_role;
grant execute on function eventos.carregar_eventos(jsonb, boolean) to service_role;
