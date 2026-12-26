-- Módulo Porta-vozes, fase 1A, parte 2: a rota por onde a base de eventos entra no banco (projeto P-MOT-28).
-- Nome no Supabase: saas_eventos_2_carga. Vem depois da saas_eventos_1_base_porta_e_historico.
--
-- Nenhum evento entra por esta migração: quem manda os dados é o python -m motim_crawler.eventos, de arquivos fora do repositório.
--
-- O que cria, no esquema eventos:
--   - eventos.cargas             de que linha do arquivo veio cada evento, e o que a carga escreveu nele por último;
--   - eventos.carregar_eventos   a rota, só para a service_role; simula, a não ser com p_gravar = true.
--
-- Rodar de novo não duplica: a linha do arquivo é achada pela chave (nome, link e ano, como estão no arquivo), que não muda quando
-- alguém corrige o evento. O link sozinho não serve de chave: o site de um organizador é o link de mais de um evento dele. Sem a
-- chave, vale a regra da incluir_evento: mesmo nome, data e cidade é o mesmo evento.
--
-- Rodar de novo não apaga correção: a carga só muda o campo que ainda está como ela deixou e em que nenhuma pessoa mexeu, pelo
-- histórico. Vale também para o que o robô ou o dono do banco escreveu. Campos que só fazem sentido juntos (data, lugar, segmento e
-- porta) ficam ou mudam juntos. Vazio no arquivo não apaga o que está no banco, e a previsão não tira o dia que já está nele.
-- Evento excluído por uma pessoa não volta.
--
-- É tudo ou nada: uma linha recusada, e nada é gravado. Duas linhas com a mesma chave na mesma carga também são recusa. A resposta
-- traz só ids, números de linha e o nome da regra que recusou.
--
-- Dado pessoal: a chave e as marcas são md5, então não guardam o texto. O roteiro da saas_eventos_1 para o pedido de uma pessoa
-- segue o mesmo, e a carga seguinte não traz o texto de volta, porque o campo deixou de estar como ela o escreveu.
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
  marcas     jsonb not null default '{}'
);
comment on table eventos.cargas is
  'De que linha do arquivo da carga veio cada evento. Um evento pode ter mais de uma, se a base mudar o link dele.';
comment on column eventos.cargas.chave is 'md5 do nome, do link e do ano, como estão no arquivo.';
comment on column eventos.cargas.marcas is
  '{"campo": md5 do valor que a carga deixou}. Campo com outro valor hoje foi mudado depois: a carga não mexe mais nele.';

alter table eventos.cargas enable row level security;
alter table eventos.cargas force row level security;
revoke all on table eventos.cargas from public, anon, authenticated, service_role;

-- 1. Peças internas: ninguém executa por fora ------------------------------------------------------------------------

-- A com_dados da saas_eventos_1, mais as fontes, que só a carga escreve.
create function eventos.com_carga(p_evento eventos.eventos, p_dados jsonb) returns eventos.eventos
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos;
begin
  v := eventos.com_dados(p_evento, p_dados - 'fontes');
  if p_dados ? 'fontes' then
    v.fontes := array(select jsonb_array_elements_text(p_dados -> 'fontes'));
  end if;
  return v;
end $$;

-- Uma linha do arquivo. Devolve o evento dela e o que aconteceu: novo, atualizado, igual, mantido (o arquivo traz outro valor, e
-- vale o do banco), excluido ou repetido (mudar o evento o deixaria igual a outro, então ele fica como está).
create function eventos.carregar_um(p_dados jsonb, out p_id bigint, out p_resultado text, out p_chave text)
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v eventos.eventos; v_novo eventos.eventos; v_atual jsonb; v_aceitos jsonb; v_marcas jsonb; v_livres text[]; v_pessoa text[];
begin
  v.perfil := 'mercado';
  v.fontes := '{}';
  v_novo := eventos.com_carga(v, p_dados);
  p_chave := md5(concat_ws('|', lower(v_novo.nome), v_novo.link, coalesce(extract(year from v_novo.inicio)::text, left(v_novo.previsto, 4))));

  select c.evento_id, c.marcas into p_id, v_marcas from eventos.cargas c where c.chave = p_chave;
  if p_id is null then
    -- o em uso vem antes do excluído, e o da mesma cidade antes do que não tem cidade
    select e.id into p_id from eventos.eventos e
     where lower(e.nome) = lower(v_novo.nome)
       and e.inicio is not distinct from v_novo.inicio and e.previsto is not distinct from v_novo.previsto
       and (e.cidade is null or v_novo.cidade is null or lower(e.cidade) = lower(v_novo.cidade))
     order by e.excluido_em is not null, lower(e.cidade) is distinct from lower(v_novo.cidade), e.id limit 1;
    if p_id is null then
      insert into eventos.eventos (nome, inicio, fim, previsto, cidade, uf, local, modalidade, segmento, outros_segmentos, formato,
          perfil, organizador, link, data_origem, fontes, observacao, porta, porta_situacao, porta_link, prazo, porta_conferida_em)
      values (v_novo.nome, v_novo.inicio, v_novo.fim, v_novo.previsto, v_novo.cidade, v_novo.uf, v_novo.local, v_novo.modalidade,
          v_novo.segmento, v_novo.outros_segmentos, v_novo.formato, v_novo.perfil, v_novo.organizador, v_novo.link, v_novo.data_origem,
          v_novo.fontes, v_novo.observacao, v_novo.porta, v_novo.porta_situacao, v_novo.porta_link, v_novo.prazo, v_novo.porta_conferida_em)
      returning id into p_id;
      insert into eventos.cargas (chave, evento_id, marcas)
      select p_chave, p_id, jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(to_jsonb(v_novo)) n;
      p_resultado := 'novo';
      return;
    end if;
    -- já estava na base sem ser desta linha: sem marcas, a carga só preenche o que está vazio
    v_marcas := '{}';
    insert into eventos.cargas (chave, evento_id) values (p_chave, p_id);
  end if;

  select e.* into v from eventos.eventos e where e.id = p_id;
  if v.excluido_em is not null then
    p_resultado := 'excluido';
    return;
  end if;

  v_atual := to_jsonb(v);
  v_pessoa := array(select jsonb_object_keys(m.campos) from eventos.mudancas m where m.evento_id = p_id and m.por is not null);
  with campos as (
    select c.campo, c.grupo, md5(v_atual ->> c.campo) is not distinct from v_marcas ->> c.campo and c.campo <> all (v_pessoa) as livre
      from (values ('nome', 'nome'), ('link', 'link'), ('modalidade', 'modalidade'), ('formato', 'formato'), ('perfil', 'perfil'),
              ('organizador', 'organizador'), ('fontes', 'fontes'), ('observacao', 'observacao'),
              ('inicio', 'data'), ('fim', 'data'), ('previsto', 'data'), ('data_origem', 'data'),
              ('cidade', 'lugar'), ('uf', 'lugar'), ('local', 'lugar'), ('segmento', 'segmento'), ('outros_segmentos', 'segmento'),
              ('porta', 'porta'), ('porta_situacao', 'porta'), ('porta_link', 'porta'), ('prazo', 'porta'), ('porta_conferida_em', 'porta')
           ) c(campo, grupo))
  select coalesce(array_agg(c.campo), '{}') into v_livres from campos c
   where not exists (select 1 from campos x where x.grupo = c.grupo and not x.livre);
  if v.inicio is not null and not p_dados ? 'inicio' then
    v_livres := array_remove(v_livres, 'previsto');  -- o arquivo voltou a ter só a previsão: fica o dia do banco
  end if;

  select coalesce(jsonb_object_agg(d.key, d.value), '{}') into v_aceitos from jsonb_each(p_dados) d where d.key = any (v_livres);
  v_novo := eventos.com_carga(v, v_aceitos);
  if v_novo is not distinct from v then
    p_resultado := case when v_aceitos <> p_dados and eventos.com_carga(v, p_dados) is distinct from v then 'mantido' else 'igual' end;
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
       set marcas = marcas || (select jsonb_object_agg(n.key, md5(n.value)) from jsonb_each_text(to_jsonb(v_novo)) n where n.key = any (v_livres))
     where chave = p_chave;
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
  v_dados jsonb; v_linha bigint; r record; v_chaves text[] := '{}'; v_estado text; v_regra text;
begin
  if jsonb_typeof(p_eventos) is distinct from 'array' then
    raise exception 'eventos: p_eventos tem de ser uma lista' using errcode = '22P02';
  end if;
  -- Quem corrige ou inclui espera a carga acabar, e outra carga também: sem isto, a carga regravaria por cima de uma correção feita
  -- depois da leitura. Quem só lê não espera.
  lock table eventos.eventos in exclusive mode;
  begin
    for v_dados, v_linha in select d.value, d.ordinality from jsonb_array_elements(p_eventos) with ordinality d order by d.ordinality loop
      begin
        select * into r from eventos.carregar_um(v_dados);
        if r.p_chave = any (v_chaves) then  -- a segunda apagaria a primeira, sem aviso
          raise exception 'eventos: a chave já veio nesta carga' using errcode = '23505', constraint = 'linha_repetida';
        end if;
        v_chaves := v_chaves || r.p_chave;
        v_saida := jsonb_insert(v_saida, array[r.p_resultado, '-1'], to_jsonb(r.p_id), true);
      exception when others then
        -- a mensagem e o detalhe do Postgres citam o valor recusado: sai só o nome da regra, ou o código do erro
        get stacked diagnostics v_estado = returned_sqlstate, v_regra = constraint_name;
        v_saida := jsonb_insert(v_saida, '{recusado,-1}', jsonb_build_object('linha', v_linha, 'erro', coalesce(nullif(v_regra, ''), v_estado)), true);
      end;
    end loop;
    if p_gravar is not true or v_saida -> 'recusado' <> '[]' then
      raise exception 'eventos: desfaz a simulação' using errcode = 'EV000';
    end if;
    return v_saida || '{"gravado": true}';
  exception when sqlstate 'EV000' then
    return v_saida || '{"gravado": false}';
  end;
end $$;
comment on function eventos.carregar_eventos(jsonb, boolean) is
  'Carrega uma lista de eventos, com os campos da incluir_evento e fontes. Sem p_gravar = true, ou com linha recusada, nada fica gravado. Devolve os ids por resultado: novo, atualizado, igual, mantido, excluido e repetido; em recusado, a linha e o erro.';

-- 3. Quem executa o quê ----------------------------------------------------------------------------------------------

revoke all on function eventos.com_carga(eventos.eventos, jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_um(jsonb) from public, anon, authenticated, service_role;
revoke all on function eventos.carregar_eventos(jsonb, boolean) from public, anon, authenticated, service_role;
grant usage on schema eventos to service_role;
grant execute on function eventos.carregar_eventos(jsonb, boolean) to service_role;
