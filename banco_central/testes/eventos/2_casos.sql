-- Casos de uma sessão da saas_eventos_2 (P-MOT-28), sobre a saas_eventos_1. Quem roda é o ensaio_2.py, depois do preparo do 1_casos.sql.
-- Cada caso começa com as tabelas vazias e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS.

create or replace function teste.zera() returns void language plpgsql as $$
begin
  perform teste.dono();
  delete from eventos.cargas;
  delete from eventos.marcas;
  delete from eventos.mudancas;
  delete from eventos.eventos;
end $$;
-- Uma linha do arquivo, completa, com o que o caso trocar. Nulo em p_troca tira o campo da linha.
create function teste.linha(p_n int, p_troca jsonb default '{}') returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('nome', 'Evento ' || p_n, 'link', 'https://exemplo.com/' || p_n, 'inicio', '2027-04-10', 'fim', '2027-04-12',
    'cidade', 'Recife', 'uf', 'PE', 'local', 'Centro A', 'organizador', 'Entidade A', 'fontes', array['Fonte A']) || p_troca);
$$;
create function teste.carrega(p_eventos jsonb, p_gravar boolean default true, p_quem text default 'service_role') returns text language sql as $$
  select teste.faz(p_quem, format('select eventos.carregar_eventos(%L, %L)', p_eventos, p_gravar));
$$;
-- "atualizado 1, novo 2": quantas linhas em cada resultado. A recusa da rota volta como veio, com o código do erro
create function teste.conta(p_saida text) returns text language sql as $$
  select case when p_saida ~ '^\{' then (select string_agg(s.key || ' ' || jsonb_array_length(s.value), ', ' order by s.key)
      from jsonb_each(p_saida::jsonb) s where jsonb_typeof(s.value) = 'array' and s.value <> '[]' and s.key <> 'fora_do_arquivo') else p_saida end;
$$;
-- O que a rota disse da primeira linha de um resultado: "id 7: local, organizador", com os campos em que ficou o valor do banco
create function teste.disse(p_saida text, p_resultado text) returns text language sql as $$
  select 'id ' || (j ->> 'id') || ':' || coalesce(' ' || (select string_agg(f, ', ') from jsonb_array_elements_text(j -> 'ficou') f), '') from (select p_saida::jsonb -> p_resultado -> 0 as j) x;
$$;
create function teste.id(p_nome text) returns text language sql as $$ select min(e.id)::text from eventos.eventos e where e.nome = p_nome; $$;
create function teste.campo(p_nome text, p_campo text) returns text language sql as $$
  select string_agg(coalesce(to_jsonb(e) ->> p_campo, 'nulo'), '|' order by e.id) from eventos.eventos e where e.nome = p_nome;
$$;
-- Tudo o que está gravado, para saber se uma carga mudou alguma coisa
create function teste.foto() returns text language sql as $$
  select md5(string_agg(x::text, '|' order by x::text)) from (select e::text from eventos.eventos e union all select m::text from eventos.mudancas m
    union all select c::text from eventos.cargas c union all select m::text from eventos.marcas m) x;
$$;
-- O roteiro do pedido de uma pessoa: o dono do banco apaga o campo e a história dele
create function teste.apaga(p_nome text, p_campo text) returns void language plpgsql as $$
begin
  execute format('update eventos.eventos set %I = null where nome = %L', p_campo, p_nome);
  delete from eventos.mudancas where campos ? p_campo;
end $$;

-- Carrega a base, corrige o evento e carrega o arquivo na ordem dita: "data cidade organizador /link" de cada evento, na ordem dos ids da base e depois das datas
create function teste.na_ordem(p_x jsonb, p_ordem text) returns text language plpgsql as $$
declare v bigint;
begin
  perform teste.zera();
  perform teste.carrega(p_x -> 'base');
  v := coalesce((select max(e.id) from eventos.eventos e), 0);
  if p_x ? 'corrige' then
    perform teste.corrige(v::text, p_x -> 'corrige');
  end if;
  perform teste.carrega((select jsonb_agg(p_x -> 'arquivo' -> (o.i::int - 1) order by o.n) from string_to_table(p_ordem, ' ') with ordinality o(i, n) where p_x -> 'arquivo' -> (o.i::int - 1) is not null));
  return (select string_agg(concat_ws(' ', coalesce(e.inicio::text, 'sem data'), e.cidade, e.organizador, substring(e.link from '/[^/]*$')), ' + ' order by e.id > v, e.inicio, e.cidade) from eventos.eventos e);
end $$;

-- Uma linha curta do Evento 1: o link, o dia ou a previsão, e o que o caso trocar
create function teste.curta(p_link text, p_data text, p_troca jsonb default '{}') returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('nome', 'Evento 1', 'link', 'https://exemplo.com/' || p_link, case when length(p_data) = 10 then 'inicio' else 'previsto' end, p_data, 'cidade', 'Recife') || p_troca);
$$;
-- Roda os passos, com as linhas chamadas pela letra: {"carga": "a b"}, {"inclui": "m"}, {"corrige": {...}, "n": 1} e {"exclui": 1}, sendo n a ordem do evento.
-- Devolve o que a rota disse de cada linha em cada carga (com * se a linha continua um evento) e como ficou cada evento. A última carga roda de novo, e não pode mudar nada.
create function teste.passos(p_linhas jsonb, p_passos jsonb) returns text language plpgsql as $$
declare p jsonb; s text; disse text; ids bigint[]; arq jsonb; antes text;
begin
  perform teste.zera();
  for p in select x.value from jsonb_array_elements(p_passos) with ordinality x order by x.ordinality loop
    ids := array(select e.id from eventos.eventos e order by e.id);
    if p ? 'carga' then
      arq := (select jsonb_agg(p_linhas -> l order by n) from string_to_table(p ->> 'carga', ' ') with ordinality o(l, n));
      s := teste.carrega(arq);
      disse := concat_ws(' / ', disse, case when s ~ '^\{' then (select string_agg(k.key || case when i.value ? 'continua' then '*' else '' end, ' ' order by (i.value ->> 'linha')::int)
        from jsonb_each(s::jsonb) k, jsonb_array_elements(case when jsonb_typeof(k.value) = 'array' and k.key <> 'fora_do_arquivo' then k.value else '[]' end) i) else s end);
    elsif p ? 'inclui' then
      perform teste.inclui(p_linhas -> (p ->> 'inclui'));
    elsif p ? 'corrige' then
      perform teste.corrige(ids[(p ->> 'n')::int]::text, p -> 'corrige');
    elsif p ? 'exclui' then
      perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, %L)', ids[(p ->> 'exclui')::int], 'repetido'));
    end if;
  end loop;
  ids := array(select e.id from eventos.eventos e order by e.id);
  antes := teste.foto();
  perform teste.carrega(arq);
  return disse || ' = ' || (select string_agg(concat_ws(' ', coalesce(e.inicio::text, e.previsto, 'sem data'), coalesce(e.cidade, 'sem cidade'), e.organizador, substring(e.link from '/[^/]*$'), case when e.excluido_em is not null then 'excluído' end,
    case when s::jsonb -> 'fora_do_arquivo' @> to_jsonb(e.id) then 'fora' end), ' + ' order by e.id) from eventos.eventos e) || case when antes = teste.foto() then '' else ' MUDOU DE NOVO' end;
end $$;

-- a1: a migração não traz evento; a tabela nova não dá privilégio a ninguém, com RLS ligada e forçada
do $c$ declare f text := ''; n int; begin
  f := f || teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.cargas) and not exists (select 1 from eventos.marcas), 'a base não nasceu vazia');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f') and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity;
  f := f || teste.v(n = 4, n || ' de 4 tabelas com RLS ligada e forçada');
  select count(*) into n from unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel), unnest(array['USAGE', 'SELECT', 'UPDATE']) p(priv) where has_sequence_privilege(r.papel, 'eventos.cargas_vez_seq', p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de sequência sobrando');
  f := f || teste.v(not exists (select 1 from pg_policies where schemaname = 'eventos'), 'há regra de RLS');
  perform teste.anota('a1', f);
end $c$;

-- a2: a service_role só executa a carregar_eventos; a conta logada segue com as sete de antes; peça interna não é security definer
do $c$ declare f text := ''; n int; s text; begin
  select string_agg(p.proname, ',' order by p.proname) into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('service_role', p.oid, 'execute');
  f := f || teste.v(s = 'carregar_eventos', 'a service_role executa: ' || coalesce(s, 'nada'));
  select string_agg(p.proname, ',' order by p.proname) into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || teste.v(s = 'acompanhar_evento,corrigir_evento,excluir_evento,incluir_evento,listar_eventos,listar_mudancas,restaurar_evento', 'a conta logada executa: ' || s);
  select count(*) into n from pg_proc p, unnest(array['public', 'anon']) r(papel) where p.pronamespace = 'eventos'::regnamespace and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public ou anon');
  select count(*) into n from pg_proc p where p.pronamespace = 'eventos'::regnamespace
     and (not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false)
          or p.prosecdef <> (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('service_role', p.oid, 'execute')));
  f := f || teste.v(n = 0, n || ' funções sem o search_path fixo, rota sem security definer ou peça interna com ele');
  -- sem limite próprio, a carga da base inteira fica com o da API, de 8 s
  f := f || teste.v((select 'statement_timeout=45s' = any (p.proconfig) from pg_proc p where p.oid = 'eventos.carregar_eventos(jsonb, boolean)'::regprocedure), 'a rota ficou sem o limite de tempo dela');
  -- com as tabelas anotadas como vazias, o plano da primeira linha leria a tabela inteira em todas as outras
  f := f || teste.v((select 'enable_seqscan=off' = any (p.proconfig) from pg_proc p where p.oid = 'eventos.carregar_eventos(jsonb, boolean)'::regprocedure), 'a rota pode ler a tabela inteira a cada linha');
  f := f || teste.v(has_schema_privilege('service_role', 'eventos', 'USAGE') and not has_schema_privilege('service_role', 'eventos', 'CREATE'), 'a service_role não entra, ou cria, no esquema');
  f := f || teste.v(not (has_schema_privilege('anon', 'eventos', 'USAGE') or has_schema_privilege('public', 'eventos', 'USAGE')), 'anon ou public entra no esquema');
  f := f || teste.v(teste.carrega('[]', true, 'ana@motim.cc') = '42501' and teste.carrega('[]', true, 'anon') = '42501', 'a conta logada ou o anon carrega');
  f := f || teste.v(teste.faz('service_role', 'select count(*) from eventos.listar_eventos()') = '42501' and teste.faz('service_role', 'select count(*) from eventos.cargas') = '42501' and teste.faz('service_role', 'select count(*) from eventos.marcas') = '42501', 'a service_role lê os eventos');
  perform teste.anota('a2', f);
end $c$;

-- b1: a linha inteira chega, cada campo no seu lugar; a história não tem nome de gente; a tabela da carga não guarda texto
do $c$ declare f text := ''; j jsonb; g jsonb; s text; begin perform teste.zera();
  j := '{"nome": "Evento Alfa", "inicio": "2027-04-10", "fim": "2027-04-12", "cidade": "São Paulo", "uf": "SP", "local": "Pavilhão A", "modalidade": "presencial",
         "segmento": "IA e dados", "outros_segmentos": ["Cibersegurança", "RH e liderança"], "formato": "Feira ou exposição", "perfil": "academico", "organizador": "Entidade Alfa",
         "link": "https://alfa.exemplo.com", "data_origem": "site oficial", "fontes": ["Fonte A", "Fonte B"], "observacao": "Nota alfa", "porta": "candidatura",
         "porta_situacao": "aberta", "porta_link": "https://alfa.exemplo.com/palestre", "prazo": "2027-01-15", "porta_conferida_em": "2026-12-20"}';
  s := teste.carrega(jsonb_build_array(j, '{"nome": "Evento Beta", "link": "https://beta.exemplo.com"}'::jsonb, '{"nome": "Evento Gama", "link": "https://gama.exemplo.com", "previsto": "2027-05"}'::jsonb));
  f := f || teste.v(teste.conta(s) = 'novo 3' and (s::jsonb ->> 'gravado')::boolean, 'a carga devolveu: ' || s);
  f := f || teste.v(s::jsonb -> 'novo' = (select jsonb_agg(jsonb_build_object('linha', n, 'id', teste.id(x)::bigint) order by n) from unnest(array['Evento Alfa', 'Evento Beta', 'Evento Gama']) with ordinality o(x, n)), 'as linhas e os ids não são os dos eventos: ' || s);
  select to_jsonb(e) into g from eventos.eventos e where e.nome = 'Evento Alfa';
  f := f || teste.v(g @> j and g -> 'fontes' = j -> 'fontes' and g -> 'outros_segmentos' = j -> 'outros_segmentos', 'gravou: ' || g::text);
  select jsonb_strip_nulls(to_jsonb(e)) - 'id' into g from eventos.eventos e where e.nome = 'Evento Beta';
  f := f || teste.v(g = '{"nome": "Evento Beta", "link": "https://beta.exemplo.com", "perfil": "mercado", "fontes": [], "outros_segmentos": [], "acompanhado": false}', 'inventou valor: ' || g::text);
  f := f || teste.v(teste.campo('Evento Gama', 'previsto') = '2027-05', 'a previsão não ficou');
  f := f || teste.v((select count(*) = 3 and bool_and(m.tipo = 'inclusao' and m.por is null and m.por_email is null) from eventos.mudancas m), 'a história da inclusão está errada');
  f := f || teste.v(not exists (select 1 from eventos.cargas c where c::text ~* 'alfa|beta|gama|paulo') and not exists (select 1 from eventos.marcas m where m::text ~* 'alfa|beta|gama|paulo'), 'as tabelas da carga guardam texto do evento');
  perform teste.anota('b1', f);
end $c$;

-- b2: sem p_gravar = true é simulação: conta igual e não deixa nada, nem na primeira carga nem na seguinte
do $c$ declare f text := ''; j jsonb; s text; begin perform teste.zera();
  j := jsonb_build_array(teste.linha(1), teste.linha(2));
  foreach s in array array[teste.carrega(j, false), teste.carrega(j, null), teste.faz('service_role', format('select eventos.carregar_eventos(%L)', j))] loop
    f := f || teste.v(teste.conta(s) = 'novo 2' and not (s::jsonb ->> 'gravado')::boolean, 'a simulação devolveu: ' || s);
  end loop;
  f := f || teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.cargas) and not exists (select 1 from eventos.marcas) and not exists (select 1 from eventos.mudancas), 'a simulação gravou');
  perform teste.carrega(j);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"local": "Centro B"}'), teste.linha(3)), false);
  f := f || teste.v(teste.conta(s) = 'atualizado 1, novo 1' and teste.campo('Evento 1', 'local') = 'Centro A' and teste.id('Evento 3') is null, 'a segunda simulação: ' || s);
  perform teste.anota('b2', f);
end $c$;

-- b3: a mesma carga de novo não muda nada, nem na história
do $c$ declare f text := ''; j jsonb; s text; antes text; begin perform teste.zera();
  j := jsonb_build_array(teste.linha(1), teste.linha(2, '{"outros_segmentos": ["Saúde"], "segmento": "Educação"}'), teste.linha(3, '{"inicio": null, "fim": null, "previsto": "2027-05"}'),
                         teste.linha(4, '{"inicio": null, "fim": null, "cidade": null}'));
  perform teste.carrega(j);
  antes := teste.foto();
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'igual 4', 'a segunda carga: ' || s);
  f := f || teste.v(antes = teste.foto(), 'a segunda carga mudou o banco');
  perform teste.anota('b3', f);
end $c$;

-- c1: a correção de uma pessoa sobrevive à mesma carga e a uma carga nova, que ainda atualiza o que ninguém corrigiu
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2)));
  perform teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade Certa"}');
  perform teste.corrige(teste.id('Evento 2'), '{"local": "Centro Certo"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and teste.disse(s, 'mantido') = 'id ' || teste.id('Evento 1') || ': organizador', 'a mesma carga: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'organizador') = 'Entidade Certa', 'a mesma carga desfez a correção');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"organizador": "Entidade Nova", "local": "Centro B", "fontes": ["Fonte A", "Fonte B"]}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') = 'id ' || teste.id('Evento 1') || ': organizador' and teste.campo('Evento 1', 'organizador') = 'Entidade Certa', 'a carga nova: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'local') = 'Centro B' and teste.campo('Evento 1', 'fontes') = '["Fonte A", "Fonte B"]', 'a carga nova não atualizou o que ninguém corrigiu');
  -- corrigir o nome não faz a linha virar outro evento
  perform teste.corrige(teste.id('Evento 1'), '{"nome": "Evento Um"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v((select count(*) = 2 from eventos.eventos) and teste.campo('Evento Um', 'organizador') = 'Entidade Certa', 'o nome corrigido duplicou o evento: ' || s);
  perform teste.anota('c1', f);
end $c$;

-- c2: a pessoa corrigiu e depois voltou ao valor da carga: o campo segue sendo dela
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade B"}');
  perform teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade A"}', 'bia@motim.cc');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"organizador": "Entidade C"}')));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and teste.campo('Evento 1', 'organizador') = 'Entidade A', 'a carga escreveu por cima: ' || s);
  perform teste.anota('c2', f);
end $c$;

-- c3: o que o robô ou o dono do banco escreveu também fica, mesmo sem o rastro na história (pedido de uma pessoa pela LGPD)
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"porta": "candidatura", "porta_link": "https://exemplo.com/p", "prazo": "2027-01-15"}'), teste.linha(2, '{"observacao": "Fala de Fulana"}')));
  update eventos.eventos set porta_situacao = 'aberta', prazo = '2027-02-01' where nome = 'Evento 1';
  update eventos.eventos set observacao = null where nome = 'Evento 2';
  delete from eventos.mudancas where campos ? 'observacao';
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"porta": "candidatura", "porta_link": "https://exemplo.com/p2", "prazo": "2027-01-20"}'), teste.linha(2, '{"observacao": "Fala de Fulana, nova"}')));
  f := f || teste.v(teste.conta(s) = 'mantido 2', 'a carga: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'prazo') = '2027-02-01' and teste.campo('Evento 1', 'porta_link') = 'https://exemplo.com/p', 'mexeu na porta que o robô leu');
  f := f || teste.v(teste.campo('Evento 2', 'observacao') = 'nulo', 'trouxe de volta o texto apagado');
  perform teste.anota('c3', f);
end $c$;

-- c4: corrigido um campo da data, do lugar ou do segmento, a carga não mexe nos outros do mesmo grupo
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"segmento": "Saúde"}')));
  perform teste.corrige(teste.id('Evento 1'), '{"inicio": "2027-06-01", "fim": "2027-06-02", "cidade": "Natal", "segmento": "Educação"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"fim": "2027-04-20", "uf": "PB", "local": "Centro B", "data_origem": "imprensa", "segmento": "Saúde", "outros_segmentos": ["Educação"]}')));
  f := f || teste.v(teste.conta(s) = 'mantido 1', 'a carga: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 1', 'inicio'), teste.campo('Evento 1', 'cidade'), teste.campo('Evento 1', 'uf'), teste.campo('Evento 1', 'local'), teste.campo('Evento 1', 'outros_segmentos'), teste.campo('Evento 1', 'data_origem'))
    = '2027-06-01 Natal PE Centro A [] nulo', 'misturou o corrigido com o do arquivo');
  perform teste.anota('c4', f);
end $c$;

-- c5: vazio no arquivo não apaga; o dia publicado aposenta a previsão, e não o contrário; a data segue sendo da carga
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-05"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-04"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'previsto') = '2027-04', 'a previsão nova não entrou: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"organizador": null, "local": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'organizador') = 'Entidade A' and teste.campo('Evento 1', 'local') = 'Centro A', 'o vazio apagou: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'inicio') = '2027-04-10' and teste.campo('Evento 1', 'previsto') = 'nulo', 'o dia não entrou no lugar da previsão');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": "2027-05-21"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'inicio') = '2027-05-20', 'a data nova não entrou: ' || s);
  -- o arquivo volta a ter só o mês: o dia fica, com aviso, e o resto da linha entra
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-06"}')));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and teste.campo('Evento 1', 'inicio') = '2027-05-20' and teste.campo('Evento 1', 'fim') = '2027-05-21', 'só com o mês: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-06", "local": "Centro B"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'local') = 'Centro B' and teste.campo('Evento 1', 'inicio') = '2027-05-20', 'só com o mês e outro local: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"previsto": "2027-06"}')));
  f := f || teste.v(s::jsonb -> 'recusado' = '[{"linha": 1, "erro": "eventos_dia_ou_previsto"}]', 'o dia e a previsão na mesma linha: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-07-01", "fim": "2027-07-02"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'inicio') = '2027-07-01', 'a data deixou de ser da carga: ' || s);
  -- mandado vazio é o mesmo que não mandado, e o perfil que a linha não traz não vira o de partida
  perform teste.carrega(jsonb_build_array(teste.linha(2, '{"perfil": "academico"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(2) || '{"organizador": "", "local": null, "fontes": []}'));
  f := f || teste.v(teste.conta(s) = 'igual 1', 'o vazio mandado apagou: ' || s);
  perform teste.anota('c5', f);
end $c$;

-- c6: com outro dia, outro lugar, outro segmento ou outra porta, o resto do grupo que a linha não traz sai; sem o principal, o grupo fica
do $c$ declare f text := ''; s text; j jsonb; begin perform teste.zera();
  j := teste.linha(1, '{"data_origem": "site oficial", "segmento": "Saúde", "outros_segmentos": ["Educação"], "porta": "candidatura", "porta_situacao": "aberta", "porta_link": "https://exemplo.com/a", "prazo": "2027-01-15", "porta_conferida_em": "2026-12-20"}');
  perform teste.carrega(jsonb_build_array(j));
  s := teste.carrega(jsonb_build_array(jsonb_strip_nulls(j || '{"inicio": "2027-06-15", "fim": null, "data_origem": null, "cidade": "Natal", "uf": null, "local": null, "segmento": "Educação", "outros_segmentos": null,
    "porta_link": "https://exemplo.com/b", "porta_situacao": null, "prazo": null, "porta_conferida_em": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') = 'id ' || teste.id('Evento 1') || ':', 'os grupos novos: ' || s);
  f := f || teste.v((select string_agg(concat_ws(' ', e.inicio, coalesce(e.fim::text, '-'), coalesce(e.data_origem, '-'), '/', e.cidade, coalesce(e.uf, '-'), coalesce(e.local, '-'), '/', e.segmento, e.outros_segmentos, '/', e.porta_link, coalesce(e.porta_situacao, '-'), coalesce(e.prazo::text, '-'), coalesce(e.porta_conferida_em::text, '-')), ' + ') from eventos.eventos e)
    = '2027-06-15 - - / Natal - - / Educação {} / https://exemplo.com/b - - -', 'misturou o valor novo com o antigo: ' || (select string_agg(e::text, ' + ') from eventos.eventos e));
  -- outra porta sem link, e outra UF sem cidade
  perform teste.carrega(jsonb_build_array(teste.linha(2, '{"cidade": null, "porta": "candidatura", "porta_link": "https://exemplo.com/a"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(2, '{"cidade": null, "uf": "RN", "local": null, "porta": "conversa"}')));
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 2', 'uf'), teste.campo('Evento 2', 'local'), teste.campo('Evento 2', 'porta'), teste.campo('Evento 2', 'porta_link')) = 'RN nulo conversa nulo', 'a UF ou a porta nova: ' || s);
  -- a mesma cidade em outra caixa é a mesma, e o que faltava entra sem tirar nada
  perform teste.carrega(jsonb_build_array(teste.linha(3, '{"uf": null}')));
  s := teste.carrega(jsonb_build_array(teste.linha(3, '{"cidade": "RECIFE", "local": null}')));
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 3', 'cidade'), teste.campo('Evento 3', 'uf'), teste.campo('Evento 3', 'local')) = 'RECIFE PE Centro A', 'tirou o local da mesma cidade: ' || s);
  -- a linha perdeu a cidade, o dia, o segmento e a porta: o que ela ainda traz do grupo não entra, e a saída diz
  perform teste.carrega(jsonb_build_array(teste.linha(4, '{"data_origem": "site oficial", "segmento": "Saúde", "porta": "candidatura", "porta_link": "https://exemplo.com/a"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(4, '{"inicio": null, "fim": null, "previsto": "2027-06", "data_origem": "imprensa", "cidade": null, "uf": null, "local": "Centro B", "outros_segmentos": ["Educação"], "organizador": "Entidade B"}')));
  f := f || teste.v(teste.disse(s, 'atualizado') = 'id ' || teste.id('Evento 4') || ': data_origem, fim, local, outros_segmentos, previsto', 'o grupo sem o principal: ' || s);
  f := f || teste.v((select string_agg(concat_ws(' ', e.inicio, e.fim, e.data_origem, e.cidade, e.local, e.segmento, e.outros_segmentos, e.organizador), ' + ') from eventos.eventos e where e.nome = 'Evento 4')
    = '2027-04-10 2027-04-12 site oficial Recife Centro A Saúde {} Entidade B', 'misturou o do arquivo com o do banco');
  -- do mês para o dia, a origem da previsão sai com ela
  perform teste.carrega(jsonb_build_array(teste.linha(5, '{"inicio": null, "fim": null, "previsto": "2027-05", "data_origem": "imprensa"}'), teste.linha(6, '{"inicio": null, "fim": null, "data_origem": "imprensa"}')));
  perform teste.carrega(jsonb_build_array(teste.linha(5, '{"inicio": "2027-05-20", "fim": null}'), teste.linha(6)));
  f := f || teste.v(teste.campo('Evento 5', 'inicio') = '2027-05-20' and teste.campo('Evento 5', 'data_origem') = 'nulo', 'ficou a origem da previsão');
  f := f || teste.v(teste.campo('Evento 6', 'inicio') = '2027-04-10' and teste.campo('Evento 6', 'data_origem') = 'nulo', 'ficou a origem de quem não tinha data');
  -- uma pessoa corrigiu só a UF: a cidade é a mesma, e o local novo entra. Tirou a cidade: o local novo é de outra, e não entra
  perform teste.carrega(jsonb_build_array(teste.linha(7), teste.linha(8)));
  perform teste.corrige(teste.id('Evento 7'), '{"uf": "PB"}');
  perform teste.corrige(teste.id('Evento 8'), '{"cidade": null}');
  s := teste.carrega(jsonb_build_array(teste.linha(7, '{"local": "Centro B"}'), teste.linha(8, '{"local": "Centro B"}')));
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 7', 'cidade'), teste.campo('Evento 7', 'uf'), teste.campo('Evento 7', 'local')) = 'Recife PB Centro B', 'a UF corrigida prendeu o local: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 8', 'cidade'), teste.campo('Evento 8', 'local')) = 'nulo Centro A', 'o local entrou sem a cidade: ' || s);
  perform teste.anota('c6', f);
end $c$;

-- c7: o texto apagado a pedido de uma pessoa não volta com a mesma carga, seja quem for que o escreveu
do $c$ declare f text := ''; s text; j jsonb; begin
  -- incluído à mão com a observação; escrito por uma pessoa onde a carga não trazia nada; e da outra linha do mesmo evento
  perform teste.zera();
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife", "observacao": "Fala de Fulana"}');
  perform teste.carrega(jsonb_build_array(teste.linha(2)));
  perform teste.corrige(teste.id('Evento 2'), '{"observacao": "Fala de Fulana"}');
  j := jsonb_build_array(teste.linha(1, '{"observacao": "Palestra de Fulana"}'), teste.linha(2, '{"observacao": "Palestra de Fulana"}'), teste.linha(3), teste.linha(3, '{"link": "https://exemplo.com/b", "observacao": "Palestra de Fulana"}'));
  perform teste.carrega(j);
  f := f || teste.v(concat_ws('|', teste.campo('Evento 1', 'observacao'), teste.campo('Evento 2', 'observacao'), teste.campo('Evento 3', 'observacao')) = 'Fala de Fulana|Fala de Fulana|Palestra de Fulana', 'não estava escrito antes do pedido');
  perform teste.apaga('Evento ' || n, 'observacao') from generate_series(1, 3) n;
  s := teste.carrega(j);
  f := f || teste.v(concat_ws('|', teste.campo('Evento 1', 'observacao'), teste.campo('Evento 2', 'observacao'), teste.campo('Evento 3', 'observacao')) = 'nulo|nulo|nulo', 'trouxe de volta o texto: ' || s);
  f := f || teste.v(not exists (select 1 from eventos.mudancas m where m::text like '%Fulana%'), 'a história voltou a ter o texto');
  -- também se a carga só viu o evento excluído, ou parado por ser igual a outro
  perform teste.zera();
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife", "observacao": "Fala de Fulana"}');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', teste.id('Evento 1')));
  perform teste.carrega(jsonb_build_array(teste.linha(2)));
  perform teste.corrige(teste.id('Evento 2'), '{"observacao": "Fala de Fulana"}');
  perform teste.inclui('{"nome": "Evento 2", "inicio": "2027-05-20"}');
  j := jsonb_build_array(teste.linha(1, '{"observacao": "Palestra de Fulana"}'), teste.linha(2, '{"observacao": "Palestra de Fulana", "inicio": "2027-05-20", "fim": null}'));
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'excluido 1, repetido 1', 'o excluído e o parado: ' || s);
  perform teste.apaga('Evento ' || n, 'observacao') from generate_series(1, 2) n;
  perform teste.faz('ana@motim.cc', format('select eventos.restaurar_evento(%s)', teste.id('Evento 1')));
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', (select max(e.id) from eventos.eventos e where e.nome = 'Evento 2')));
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'observacao') = 'nulo' and teste.campo('Evento 2', 'observacao') = 'nulo|nulo', 'depois de restaurado, o texto voltou: ' || s);
  -- escrito e apagado entre duas cargas, a carga não viu: é o que o passo da marca, no roteiro, resolve
  perform teste.zera();
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife", "observacao": "Fala de Fulana"}');
  perform teste.carrega(jsonb_build_array(teste.linha(2)));
  perform teste.apaga('Evento ' || n, 'observacao') from generate_series(1, 2) n;
  insert into eventos.marcas select teste.id('Evento ' || n)::bigint, '{"observacao": ""}' from generate_series(1, 2) n where teste.id('Evento ' || n) is not null
    on conflict (evento_id) do update set marcas = marcas.marcas || excluded.marcas;
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"observacao": "Palestra de Fulana"}'), teste.linha(2, '{"observacao": "Palestra de Fulana", "local": "Centro B"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'observacao') = 'nulo' and teste.campo('Evento 2', 'observacao') = 'nulo' and teste.campo('Evento 2', 'local') = 'Centro B', 'o passo da marca não segurou, ou soltou os outros campos: ' || s);
  perform teste.anota('c7', f);
end $c$;

-- c8: duas linhas do mesmo evento. Muda o evento a que está ligada há mais tempo; a que fica sozinha passa a mudar; as que se separam
-- viram dois eventos
do $c$ declare f text := ''; s text; a jsonb; b jsonb; j jsonb; antes text; begin
  a := teste.linha(1); b := teste.linha(1, '{"link": "https://exemplo.com/b", "organizador": "Entidade B", "modalidade": "online"}');
  -- a segunda só preenche o que está vazio, e de novo não muda nada, em qualquer ordem
  foreach j in array array[jsonb_build_array(a, b), jsonb_build_array(b, a)] loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(a));
    s := teste.carrega(j);
    f := f || teste.v(teste.conta(s) = 'atualizado 1, igual 1' and teste.disse(s, 'atualizado') = 'id ' || teste.id('Evento 1') || ': link, organizador' and teste.campo('Evento 1', 'modalidade') = 'online' and teste.campo('Evento 1', 'organizador') = 'Entidade A', 'a segunda linha: ' || s);
    antes := teste.foto();
    s := teste.carrega(j);
    f := f || teste.v(teste.conta(s) = 'igual 1, mantido 1' and antes = teste.foto(), 'as duas de novo: ' || s);
    -- a primeira segue mudando o evento, e a segunda não: nem o que ela mesma preencheu
    s := teste.carrega(jsonb_build_array(b || '{"modalidade": "hibrido", "organizador": "Entidade C"}', a || '{"organizador": "Entidade D"}'));
    f := f || teste.v(teste.campo('Evento 1', 'organizador') = 'Entidade D' and teste.campo('Evento 1', 'modalidade') = 'online', 'quem muda o evento: ' || s);
  end loop;
  -- a linha de outro evento, ligada há mais tempo, não tira a vez de quem muda este
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(3)));
  perform teste.carrega(jsonb_build_array(a));
  s := teste.carrega(jsonb_build_array(teste.linha(3), a || '{"organizador": "Entidade D"}'));
  f := f || teste.v(teste.conta(s) = 'atualizado 1, igual 1' and teste.campo('Evento 1', 'organizador') = 'Entidade D', 'a linha de outro evento tirou a vez: ' || s);
  -- a primeira saiu do arquivo: a que ficou traz a data nova, o link e o resto
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(a));
  perform teste.carrega(jsonb_build_array(a, b));
  s := teste.carrega(jsonb_build_array(b || '{"inicio": "2027-05-20", "fim": null, "local": "Centro B"}'));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and concat_ws(' ', teste.campo('Evento 1', 'inicio'), teste.campo('Evento 1', 'link'), teste.campo('Evento 1', 'organizador'), teste.campo('Evento 1', 'local')) = '2027-05-20 https://exemplo.com/b Entidade B Centro B', 'congelou com a linha que ficou: ' || s);
  -- uma das duas mudou de data, ou de cidade: são dois eventos, e o corrigido fica no da primeira
  foreach j in array array['{"inicio": "2027-05-20", "fim": null}'::jsonb, '{"cidade": "Natal", "uf": "RN"}'] loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(a, b));
    perform teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade Certa"}');
    s := teste.carrega(jsonb_build_array(b || j, a));
    antes := teste.foto();
    f := f || teste.v((select count(*) = 2 and count(*) filter (where e.organizador = 'Entidade Certa' and e.inicio = '2027-04-10' and e.cidade = 'Recife') = 1 from eventos.eventos e) and jsonb_array_length(s::jsonb -> 'novo') = 1 and s::jsonb -> 'fora_do_arquivo' = '[]', 'não separou ' || j::text || ': ' || s);
    s := teste.carrega(jsonb_build_array(a, b || j));
    f := f || teste.v(antes = teste.foto(), 'separados, mudou de novo: ' || s);
  end loop;
  -- as duas concordam, e foi uma pessoa que mudou a data, ou a cidade: segue um evento só. Excluído, também não volta por uma delas
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(a, b));
  perform teste.corrige(teste.id('Evento 1'), '{"inicio": "2027-06-01", "fim": null, "cidade": "Olinda"}');
  s := teste.carrega(jsonb_build_array(a, b));
  f := f || teste.v((select count(*) = 1 from eventos.eventos) and s::jsonb -> 'novo' = '[]', 'separou o que uma pessoa corrigiu: ' || s);
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', teste.id('Evento 1')));
  s := teste.carrega(jsonb_build_array(a, b || '{"inicio": "2027-05-20", "fim": null}'));
  f := f || teste.v(teste.conta(s) = 'excluido 2', 'o excluído voltou pela segunda linha: ' || s);
  -- a linha que veio com a data e a cidade que uma pessoa pôs é do evento dela, e continua sendo
  foreach j in array array['{"cidade": "Olinda"}'::jsonb, '{"inicio": "2027-04-11"}'] loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(a));
    perform teste.corrige(teste.id('Evento 1'), j);
    perform teste.carrega(jsonb_build_array(a, b || j));
    antes := teste.foto();
    s := teste.carrega(jsonb_build_array(a, b || j));
    f := f || teste.v((select count(*) = 1 from eventos.eventos) and antes = teste.foto(), 'a linha do que uma pessoa pôs ' || j::text || ': ' || s);
  end loop;
  -- e, se só ela ficar no arquivo, o que ninguém corrigiu ainda muda
  s := teste.carrega(jsonb_build_array(b || '{"inicio": "2027-04-11", "organizador": "Entidade C"}'));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 1', 'organizador') = 'Entidade C' and teste.campo('Evento 1', 'inicio') = '2027-04-11', 'congelou depois da data corrigida: ' || s);
  -- duas sem data, com o mesmo nome: cada uma fica com a data dela
  perform teste.zera();
  j := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}';
  perform teste.carrega(jsonb_build_array(teste.linha(1, j), teste.linha(1, j || '{"link": "https://exemplo.com/b"}')));
  s := teste.carrega(jsonb_build_array(a, b || '{"inicio": "2027-09-10", "fim": null}'));
  f := f || teste.v((select string_agg(e.inicio::text, ' ' order by e.inicio) = '2027-04-10 2027-09-10' from eventos.eventos e), 'a data de uma das duas se perdeu: ' || s);
  perform teste.anota('c8', f);
end $c$;

-- d1: o evento que uma pessoa excluiu não volta, venha ele da carga ou da inclusão à mão
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.inclui(teste.linha(2) - 'fontes');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', teste.id(n))) from unnest(array['Evento 1', 'Evento 2']) n;
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"local": "Centro B"}'), teste.linha(2)));
  f := f || teste.v(teste.conta(s) = 'excluido 2' and (select count(*) = 2 and bool_and(e.excluido_em is not null and e.local = 'Centro A') from eventos.eventos e), 'a carga: ' || s);
  -- excluído um e incluído outro igual, vale o que está em uso
  perform teste.zera();
  perform teste.inclui(teste.linha(3) - 'fontes');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', teste.id('Evento 3')));
  perform teste.inclui(teste.linha(3) - 'fontes');
  s := teste.carrega(jsonb_build_array(teste.linha(3)));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') = 'id ' || (select max(e.id) from eventos.eventos e) || ':', 'ligou ao excluído: ' || s);
  perform teste.anota('d1', f);
end $c$;

-- d2: o evento que uma pessoa já incluiu à mão não duplica: a carga só preenche o que ela deixou vazio, e segue ligada a ele
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.inclui('{"nome": "EVENTO 1", "inicio": "2027-04-10", "cidade": "Natal"}');
  perform teste.inclui('{"nome": "EVENTO 1", "inicio": "2027-04-10", "cidade": "recife", "organizador": "Entidade Certa"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"modalidade": "presencial", "data_origem": "site oficial"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and (select count(*) = 2 from eventos.eventos), 'a primeira carga: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('EVENTO 1', 'fim'), teste.campo('EVENTO 1', 'data_origem'), teste.campo('EVENTO 1', 'uf'), teste.campo('EVENTO 1', 'local'))
    = 'nulo|2027-04-12 nulo|site oficial nulo|PE nulo|Centro A', 'o fim, a origem, a UF ou o local não entrou: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('EVENTO 1', 'modalidade'), teste.campo('EVENTO 1', 'organizador'), teste.campo('EVENTO 1', 'cidade'), teste.campo('EVENTO 1', 'link'))
    = 'nulo|presencial nulo|Entidade Certa Natal|recife https://exemplo.com/evento|https://exemplo.com/evento', 'preencheu errado');
  perform teste.corrige((select max(e.id)::text from eventos.eventos e), '{"inicio": "2027-08-01"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"modalidade": "presencial"}')));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and (select count(*) = 2 from eventos.eventos), 'a data corrigida duplicou o evento: ' || s);
  -- sem cidade de um dos lados também é o mesmo evento
  perform teste.inclui('{"nome": "Evento 5", "inicio": "2027-04-10"}');
  s := teste.carrega(jsonb_build_array(teste.linha(5)));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 5', 'cidade') = 'Recife', 'sem cidade: ' || s);
  -- segmento e fontes de quem incluiu à mão nascem vazios, e a carga preenche; o que a pessoa esvaziou depois fica vazio
  perform teste.inclui('{"nome": "Evento 7", "inicio": "2027-04-10"}');
  s := teste.carrega(jsonb_build_array(teste.linha(7, '{"segmento": "Saúde", "outros_segmentos": ["Educação"]}')));
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 7', 'segmento'), teste.campo('Evento 7', 'outros_segmentos'), teste.campo('Evento 7', 'fontes')) = 'Saúde ["Educação"] ["Fonte A"]', 'não preencheu o segmento ou as fontes: ' || s);
  update eventos.eventos set outros_segmentos = '{}' where nome = 'Evento 7';
  s := teste.carrega(jsonb_build_array(teste.linha(7, '{"segmento": "Saúde", "outros_segmentos": ["Educação"]}')));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and teste.campo('Evento 7', 'outros_segmentos') = '[]', 'encheu de novo a lista esvaziada: ' || s);
  -- com um sem cidade e outro na mesma cidade, vale o da mesma cidade, e o par que já estava lá não trava os outros campos
  insert into eventos.eventos (nome, inicio, cidade, link) values ('Evento 6', '2027-04-10', null, 'https://exemplo.com/evento'), ('Evento 6', '2027-04-10', 'Recife', 'https://exemplo.com/evento');
  s := teste.carrega(jsonb_build_array(teste.linha(6)));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.campo('Evento 6', 'organizador') = 'nulo|Entidade A', 'ligou ao que não tem cidade: ' || s);
  perform teste.anota('d2', f);
end $c$;

-- d3: a data nova deixaria o evento igual a outro em uso: ele fica como está, com aviso, e o resto da carga entra
do $c$ declare f text := ''; s text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20", "cidade": "Recife"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": "2027-05-21"}'), teste.linha(2)));
  f := f || teste.v(teste.conta(s) = 'novo 1, repetido 1' and teste.disse(s, 'repetido') = 'id ' || teste.id('Evento 1') || ':' and (s::jsonb ->> 'gravado')::boolean, 'a carga: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'inicio') = '2027-04-10|2027-05-20' and teste.id('Evento 2') is not null, 'o banco não ficou como devia');
  -- sem cidade de um dos lados também é repetido, como na correção de uma pessoa
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": "2027-05-21"}')));
  f := f || teste.v(teste.conta(s) = 'repetido 1' and teste.campo('Evento 1', 'inicio') = '2027-04-10|2027-05-20', 'ficou igual ao que não tem cidade: ' || s);
  perform teste.anota('d3', f);
end $c$;

-- d4: o que separa um evento de outro na chave: o nome, o link e o ano. Mesmo nome, data e cidade com outro link é um evento só
do $c$ declare f text := ''; s text; j jsonb; begin perform teste.zera();
  j := jsonb_build_array(teste.linha(1), teste.linha(1, '{"nome": "Evento Outro", "cidade": "Natal"}'), teste.linha(1, '{"inicio": "2028-04-10", "fim": "2028-04-12"}'),
                         teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2029-04"}'), teste.linha(1, '{"inicio": null, "fim": null}'),
                         teste.linha(1, '{"link": "https://exemplo.com/natal", "cidade": "Natal"}'));
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'novo 6', 'juntou eventos diferentes: ' || s);
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'igual 6', 'a segunda carga trocou um pelo outro: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/novo", "organizador": "Entidade C"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and (select count(*) = 6 from eventos.eventos) and (select e.inicio = '2027-04-10' and e.cidade = 'Recife' and e.organizador = 'Entidade C' from eventos.eventos e where e.link = 'https://exemplo.com/novo'),
    'o link novo duplicou o evento, ou foi para outro: ' || s);
  perform teste.anota('d4', f);
end $c$;

-- d5: a linha que muda de chave continua sendo o mesmo evento, com o que a pessoa corrigiu, excluiu ou mandou apagar
do $c$ declare f text := ''; s text; sd jsonb := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}'; begin perform teste.zera();
  -- sem data, ganhou data, e com outro link
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd), teste.linha(2, sd), teste.linha(3, sd)));
  perform teste.corrige(teste.id('Evento 1'), '{"organizador": "Entidade Certa"}');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''não interessa'')', teste.id('Evento 2')));
  perform teste.corrige(teste.id('Evento 3'), '{"inicio": "2027-04-09"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/2027"}'), teste.linha(2), teste.linha(3)));
  f := f || teste.v(teste.conta(s) = 'atualizado 2, excluido 1' and (select count(*) = 3 from eventos.eventos) and s::jsonb -> 'fora_do_arquivo' = '[]', 'o sem data que ganhou data: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 1', 'inicio'), teste.campo('Evento 1', 'organizador'), teste.campo('Evento 1', 'link'), teste.campo('Evento 3', 'inicio')) = '2027-04-10 Entidade Certa https://exemplo.com/2027 2027-04-09', 'não ficou como devia');
  -- só o link mudou: o corrigido fica, o apagado a pedido de alguém não volta, e o resto segue sendo da carga
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"nome": "Palestra de Fulana"}'), teste.linha(3, '{"cidade": null, "uf": null}'), teste.linha(4, '{"inicio": null, "fim": null, "previsto": "2027-04"}'), teste.linha(5, '{"inicio": null, "fim": null, "previsto": "2027"}'), teste.linha(6, sd)));
  perform teste.corrige(teste.id('Evento 1'), '{"inicio": "2028-04-11", "fim": null, "cidade": "Olinda"}');
  perform teste.corrige(teste.id('Evento 6'), '{"inicio": "2027-06-01"}');  -- a linha dele segue sem data
  update eventos.eventos set nome = 'Palestra' where nome = 'Palestra de Fulana';
  delete from eventos.mudancas where campos ? 'nome';
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1b"}'), teste.linha(2, '{"nome": "Palestra de Fulana", "link": "https://exemplo.com/2b"}'), teste.linha(3, '{"link": "https://exemplo.com/3b"}'), teste.linha(4, '{"link": "https://exemplo.com/4b", "cidade": null, "uf": null, "local": null}'), teste.linha(5, '{"link": "https://exemplo.com/5b"}'), teste.linha(6, sd || '{"link": "https://exemplo.com/6b"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 6' and (select count(*) = 6 and bool_and(e.link like '%b') from eventos.eventos e), 'o link mudou: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 1', 'inicio'), teste.campo('Evento 1', 'cidade'), teste.campo('Palestra', 'inicio'), teste.campo('Evento 3', 'cidade'), teste.campo('Evento 4', 'inicio'), teste.campo('Evento 5', 'inicio'), teste.campo('Evento 6', 'inicio')) = '2028-04-11 Olinda 2027-04-10 Recife 2027-04-10 2027-04-10 2027-06-01', 'perdeu a correção, o apagado ou a data');
  -- e as marcas vieram junto: na carga seguinte, com o link novo, o que ninguém corrigiu ainda muda
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1b", "organizador": "Entidade B", "inicio": "2027-04-15", "fim": null, "cidade": "Natal", "uf": "RN"}'), teste.linha(3, '{"link": "https://exemplo.com/3b", "inicio": "2027-08-01", "fim": "2027-08-02", "cidade": "Natal", "uf": "RN"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'organizador') = 'Entidade B' and teste.campo('Evento 3', 'inicio') = '2027-08-01', 'congelou depois do link novo: ' || s);
  -- o dia e a cidade mudaram com o link igual, e só depois o link mudou: a tabela guarda o que o arquivo trouxe por último
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1c", "inicio": "2027-04-15", "fim": null, "cidade": "Natal", "uf": "RN"}'), teste.linha(3, '{"link": "https://exemplo.com/3c", "inicio": "2027-08-01", "fim": "2027-08-02", "cidade": "Natal", "uf": "RN"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'cidade') = 'Olinda' and (select count(*) = 6 from eventos.eventos), 'o link mudou depois do dia: ' || s);
  perform teste.anota('d5', f);
end $c$;

-- d6: o que não é continuação entra como novo, e a resposta diz que linhas são e que eventos ficaram fora do arquivo
do $c$ declare f text := ''; s text; v bigint; j jsonb; sd jsonb := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}'; begin perform teste.zera();
  -- a linha sem data segue no arquivo: a outra, com data, é outro evento
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd)));
  s := teste.carrega(jsonb_build_array(teste.linha(1, sd), teste.linha(1, '{"link": "https://exemplo.com/b"}')));
  f := f || teste.v(teste.conta(s) = 'igual 1, novo 1' and s::jsonb -> 'novo' -> 0 ->> 'linha' = '2', 'juntou com a que segue no arquivo: ' || s);
  -- ganhou a data de 2027; no ano seguinte, a de 2028 é outra edição, também quando foi uma pessoa que pôs o dia de 2027
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd), teste.linha(2, sd), teste.linha(3, sd)));
  perform teste.corrige(teste.id('Evento 2'), '{"inicio": "2027-04-10"}');
  perform teste.corrige(teste.id('Evento 3'), '{"previsto": "2027-05"}');
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2028-04-10", "fim": null}'), teste.linha(2, '{"inicio": "2028-04-10", "fim": null}'), teste.linha(3, '{"inicio": "2028-04-10", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'novo 3' and teste.campo('Evento 1', 'inicio') = '2027-04-10|2028-04-10' and teste.campo('Evento 2', 'inicio') = '2027-04-10|2028-04-10', 'a edição seguinte tomou o lugar da anterior: ' || s);
  f := f || teste.v(s::jsonb -> 'fora_do_arquivo' = (select jsonb_agg(e.id order by e.id) from eventos.eventos e where e.inicio is distinct from '2028-04-10'), 'os que saíram do arquivo: ' || s);
  -- a linha que perdeu a data é a edição que falta: a que já tem data fica
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  s := teste.carrega(jsonb_build_array(teste.linha(1, sd)));
  f := f || teste.v(teste.conta(s) = 'novo 1' and teste.campo('Evento 1', 'inicio') = '2027-04-10|nulo' and jsonb_array_length(s::jsonb -> 'fora_do_arquivo') = 1, 'a linha que perdeu a data: ' || s);
  -- o link mudou, e a cidade ou o dia também: não dá para saber que é o mesmo. O excluído e o incluído à mão não estão fora do arquivo
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2), teste.linha(3)));
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', teste.id('Evento 3')));
  perform teste.inclui('{"nome": "Evento 4"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "cidade": "Natal", "uf": "RN"}'), teste.linha(2, '{"link": "https://exemplo.com/b", "inicio": "2027-04-11"}')));
  f := f || teste.v(teste.conta(s) = 'novo 2' and s::jsonb -> 'fora_do_arquivo' = (select jsonb_agg(e.id order by e.id) from eventos.eventos e where e.link ~ '/[12]$'), 'juntou outra cidade ou outro dia: ' || s);
  -- duas datas para uma linha sem data: fica com ela a do mesmo link, e a outra é nova. A que só mudou de link acha a dela primeiro
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd), teste.linha(2, sd), teste.linha(2, '{"link": "https://exemplo.com/2a", "cidade": null}')));
  v := (select e.id from eventos.eventos e where e.nome = 'Evento 2' and e.inicio is null);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-02-10", "fim": null}'), teste.linha(1), teste.linha(2, '{"link": "https://exemplo.com/2b", "cidade": null}'), teste.linha(2, '{"link": "https://exemplo.com/2c", "inicio": "2027-09-10", "fim": null, "cidade": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 3, novo 1' and s::jsonb -> 'novo' -> 0 ->> 'linha' = '1' and teste.campo('Evento 1', 'inicio') = '2027-04-10|2027-02-10', 'a linha errada ficou com o sem data: ' || s);
  f := f || teste.v((select string_agg(e.inicio || ' ' || e.link || ' ' || (e.id = v)::text, ' ' order by e.inicio) = '2027-04-10 https://exemplo.com/2b false 2027-09-10 https://exemplo.com/2c true' from eventos.eventos e where e.nome = 'Evento 2'), 'trocou o sem data pelo de link novo');
  -- entre dois do mesmo mês, o da mesma cidade; e o do mês antes do que só tem o ano
  perform teste.zera();
  j := teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-04", "cidade": null, "uf": null, "local": null}');
  perform teste.carrega(jsonb_build_array(j));
  perform teste.corrige(teste.id('Evento 1'), '{"previsto": "2027-06"}');  -- sem isto, os dois do mesmo mês seriam um só
  perform teste.carrega(jsonb_build_array(j, teste.linha(1, '{"link": "https://exemplo.com/r", "inicio": null, "fim": null, "previsto": "2027-04", "cidade": "Natal"}'),
                                          teste.linha(1, '{"link": "https://exemplo.com/s", "inicio": null, "fim": null, "previsto": "2027-05", "cidade": "Natal"}'), teste.linha(1, '{"link": "https://exemplo.com/t", "inicio": null, "fim": null, "previsto": "2027", "cidade": "Natal"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/novo", "cidade": "Natal"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and (select string_agg(coalesce(e.inicio::text, e.previsto) || substring(e.link from '/[^/]*$'), ' ' order by e.link) = '2027-06/1 2027-04-10/novo 2027-05/s 2027/t' from eventos.eventos e), 'não achou o da mesma cidade e do mesmo mês: ' || s);
  perform teste.anota('d6', f);
end $c$;

-- d7: a ordem das linhas não muda o resultado, com mesmo nome e um link por data
do $c$ declare f text := ''; s text; a jsonb; b jsonb; j jsonb; begin
  -- um toma a data que o outro deixa, em cadeia
  foreach j in array array['[1, 2, 3, 4, 5, 6]'::jsonb, '[6, 5, 4, 3, 2, 1]', '[2, 5, 3, 1, 6, 4]'] loop
    perform teste.zera();
    perform teste.carrega((select jsonb_agg(teste.linha(1, jsonb_build_object('link', 'https://exemplo.com/' || n, 'inicio', '2027-0' || n || '-10', 'fim', null)) order by n) from generate_series(1, 6) n));
    a := (select jsonb_agg(teste.linha(1, jsonb_build_object('link', 'https://exemplo.com/' || o.n, 'inicio', '2027-0' || o.n::int + 1 || '-10', 'fim', null)) order by o.i) from jsonb_array_elements_text(j) with ordinality o(n, i));
    s := teste.carrega(a);
    f := f || teste.v(teste.conta(s) = 'atualizado 6' and teste.campo('Evento 1', 'inicio') = '2027-02-10|2027-03-10|2027-04-10|2027-05-10|2027-06-10|2027-07-10', 'a cadeia ' || j::text || ': ' || s);
    f := f || teste.v(teste.conta(teste.carrega(a)) = 'igual 6', 'a cadeia de novo');
  end loop;
  -- o novo fica na data que o antigo deixa, venha antes ou depois dele
  a := teste.linha(1, '{"link": "https://exemplo.com/b"}'); b := teste.linha(1, '{"inicio": "2027-08-01", "fim": "2027-08-02"}');
  foreach j in array array[jsonb_build_array(a, b), jsonb_build_array(b, a)] loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(teste.linha(1)));
    s := teste.carrega(j);
    f := f || teste.v(teste.conta(s) = 'atualizado 1, novo 1' and teste.campo('Evento 1', 'inicio') = '2027-08-01|2027-04-10' and teste.campo('Evento 1', 'link') = 'https://exemplo.com/1|https://exemplo.com/b', 'o novo na data do antigo: ' || s);
  end loop;
  -- e, se o antigo só sai dela depois que outro anda, a nova espera: não preenche nada no antigo
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-01-10", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/2", "inicio": "2027-02-10", "fim": null}')));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-01-10", "fim": null, "modalidade": "online"}'), teste.linha(1, '{"inicio": "2027-02-10", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/2", "inicio": "2027-03-10", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2, novo 1' and teste.campo('Evento 1', 'inicio') = '2027-02-10|2027-03-10|2027-01-10' and teste.campo('Evento 1', 'modalidade') = 'nulo|nulo|online', 'a nova não esperou a cadeia: ' || s);
  -- a linha nova dá cidade ao que não tinha, e só aí a que já estava na base pode ir para a data dele
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null, "cidade": "Natal", "uf": "RN"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'inicio') = '2027-05-20|2027-05-20' and teste.campo('Evento 1', 'cidade') = 'Recife|Natal', 'não tentou de novo depois das novas: ' || s);
  -- dois trocam de data entre si: ficam como estão, com aviso, e o resto da carga entra
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(a, b));
  s := teste.carrega(jsonb_build_array(a || '{"inicio": "2027-08-01", "fim": "2027-08-02"}', b || '{"inicio": "2027-04-10", "fim": "2027-04-12"}', teste.linha(2)));
  f := f || teste.v(teste.conta(s) = 'novo 1, repetido 2' and (s::jsonb ->> 'gravado')::boolean, 'a troca entre os dois: ' || s);
  perform teste.anota('d7', f);
end $c$;

-- d8: a linha que ficaria com um evento repetido, ou com um excluído, passa para o igual a ela que está em uso, se ele não vai mudar
do $c$ declare f text := ''; s text; antes text; v bigint; w bigint; sd jsonb := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}'; begin
  -- em vigia; uma pessoa viu a data e incluiu à mão; o arquivo traz a data
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd)));
  v := teste.id('Evento 1'); w := teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife", "organizador": "Entidade Certa"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') = 'id ' || w || ': link, organizador' and s::jsonb -> 'fora_do_arquivo' = to_jsonb(array[v]), 'o incluído à mão não recebeu a linha: ' || s);
  f := f || teste.v(teste.campo('Evento 1', 'inicio') = 'nulo|2027-04-10' and teste.campo('Evento 1', 'uf') = 'nulo|PE' and not s::jsonb -> 'atualizado' -> 0 ? 'continua', 'mexeu no que não devia: ' || s);
  antes := teste.foto();
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and antes = teste.foto() and s::jsonb -> 'fora_do_arquivo' = to_jsonb(array[v]), 'de novo: ' || s);
  -- o mesmo, com o em vigia excluído pela pessoa, antes da carga
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd)));
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', teste.id('Evento 1')));
  w := teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') = 'id ' || w || ': link' and s::jsonb -> 'fora_do_arquivo' = '[]', 'ficou com o excluído: ' || s);
  antes := teste.foto();
  s := teste.carrega(jsonb_build_array(teste.linha(1)));
  f := f || teste.v(teste.conta(s) = 'mantido 1' and antes = teste.foto(), 'o excluído, de novo: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"local": "Centro B"}')));
  f := f || teste.v(teste.campo('Evento 1', 'local') = 'Centro A|Centro B' or teste.campo('Evento 1', 'local') = 'nulo|Centro B', 'não segue mais o em uso: ' || s);
  -- excluído um de dois iguais, depois de a linha já ser dele: passa para o que ficou
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  w := teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20", "cidade": "Recife"}');
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}')));
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', teste.id('Evento 1')));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(teste.disse(s, 'atualizado') = 'id ' || w || ': link', 'a linha ficou com o excluído: ' || s);
  -- a linha mudou para o dia de um incluído à mão: fica com o evento dela, com aviso. Muda também de link, e passa para o incluído
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  v := teste.id('Evento 1'); w := teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20", "cidade": "Recife"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'repetido 1' and s::jsonb -> 'fora_do_arquivo' = '[]', 'de dia para dia, a linha não ficou: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and teste.disse(s, 'atualizado') like 'id ' || w || ': %' and s::jsonb -> 'fora_do_arquivo' = to_jsonb(array[v]), 'com outro link, não passou: ' || s);
  -- quem ocupa a data vai sair dela nesta carga: a linha espera, e fica com o evento que já era o dela
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, sd), teste.linha(1, '{"link": "https://exemplo.com/b"}')));
  v := (select e.id from eventos.eventos e where e.inicio is null);
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-08-01", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and (select e.inicio = '2027-04-10' and e.link = 'https://exemplo.com/1' from eventos.eventos e where e.id = v), 'tomou o evento que ia mudar: ' || s);
  -- quem ocupa a data quer sair e não pode: o excluído não toma o lugar dele, nem depois que ele sai
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-03-01", "fim": null}')));
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''não interessa'')', (select e.id from eventos.eventos e where e.link = 'https://exemplo.com/1')));
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b"}')));
  w := teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20", "cidade": "Recife"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'excluido 1, repetido 1', 'o excluído tomou o lugar de quem quer sair: ' || s);
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', w));
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1, excluido 1', 'o excluído voltou: ' || s);
  -- a linha nova na data de quem quer sair espera: se ele sai, ela entra; se não sai, ela fica de fora, com aviso
  perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  perform teste.inclui('{"nome": "Evento 1", "inicio": "2027-05-20"}');
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}')));
  antes := teste.foto();
  f := f || teste.v(teste.conta(s) = 'repetido 2' and (select count(*) = 2 from eventos.eventos), 'a linha nova ficou com o evento que quer sair: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}')));
  f := f || teste.v(teste.conta(s) = 'repetido 2' and antes = teste.foto(), 'as duas à espera, de novo: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"inicio": "2027-05-20", "fim": null}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}'),
                                       teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null, "cidade": "Natal", "uf": "RN"}')));
  antes := teste.foto();
  f := f || teste.v(teste.conta(s) = 'atualizado 2, novo 1' and (select string_agg(concat_ws(' ', e.inicio, e.cidade, e.organizador), ' + ' order by e.id) = '2027-05-20 Recife Entidade A + 2027-05-20 Natal Entidade A + 2027-04-10 Recife Entidade C' from eventos.eventos e), 'as três linhas: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}'), teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-05-20", "fim": null, "cidade": "Natal", "uf": "RN"}'),
                                       teste.linha(1, '{"inicio": "2027-05-20", "fim": null}')));
  f := f || teste.v(antes = teste.foto(), 'as três linhas, de novo: ' || s);
  -- duas linhas do excluído, e um igual incluído à mão: passa primeiro a mais antiga, esteja onde estiver no arquivo
  for i in 1..2 loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}')));
    perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', teste.id('Evento 1')));
    perform teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}'), teste.linha(1, '{"link": "https://exemplo.com/b", "organizador": "Entidade B"}')));
    w := substring(teste.inclui('{"nome": "Evento 1", "inicio": "2027-04-10", "cidade": "Recife"}') from '^[0-9]+$')::bigint;
    s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "organizador": "Entidade B"}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}'), teste.linha(1, '{"link": "https://exemplo.com/b", "organizador": "Entidade B"}')) - (4 - 2 * i));
    f := f || teste.v((select e.organizador = 'Entidade C' and e.uf = 'PE' from eventos.eventos e where e.id = w), 'as duas do excluído, ordem ' || i || ': ' || s);
  end loop;
  perform teste.anota('d8', f);
end $c$;

-- d9: a ordem das linhas do arquivo não muda o resultado, também quando mais de uma serve ao mesmo evento
do $c$ declare f text := ''; r text[]; x jsonb; sd jsonb := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}'; begin
  for x in select * from jsonb_array_elements(jsonb_build_array(
    -- o sem data vira a edição de 2027 e a de 2028, do mesmo link: a mais próxima fica com o corrigido
    jsonb_build_object('base', jsonb_build_array(teste.linha(1, sd)), 'corrige', '{"organizador": "Entidade Certa"}'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"inicio": "2028-03-01", "fim": null}'), teste.linha(1, '{"inicio": "2027-03-01", "fim": null}')),
      'fica', '2027-03-01 Recife Entidade Certa /1 + 2028-03-01 Recife Entidade A /1'),
    -- uma pessoa pôs a cidade no sem data: fica com ele a linha da mesma cidade, e a data que ela pôs vale do mesmo jeito
    jsonb_build_object('base', jsonb_build_array(teste.linha(1, sd)), 'corrige', '{"cidade": "Recife"}'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/n", "cidade": "Natal", "uf": "RN"}'), teste.linha(1, '{"link": "https://exemplo.com/r", "inicio": "2027-09-10", "fim": null}')),
      'fica', '2027-09-10 Recife Entidade A /r + 2027-04-10 Natal Entidade A /n'),
    jsonb_build_object('base', jsonb_build_array(teste.linha(1, sd)), 'corrige', '{"inicio": "2027-09-10"}'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/n"}'), teste.linha(1, '{"link": "https://exemplo.com/r", "inicio": "2027-09-10", "fim": null}')),
      'fica', '2027-09-10 Recife Entidade A /r + 2027-04-10 Recife Entidade A /n'),
    -- a cidade de uma pessoa com uma linha só, de outra cidade: não é a continuação
    jsonb_build_object('base', jsonb_build_array(teste.linha(1, sd)), 'corrige', '{"cidade": "Natal"}'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/r"}')),
      'fica', 'sem data Natal Entidade A /1 + 2027-04-10 Recife Entidade A /r'),
    -- três do mesmo nome e dia, uma sem cidade: ela é de uma das outras duas, e quem muda o evento é a que diz a cidade. A chave dela
    -- vem antes das outras (link a)
    jsonb_build_object('base', '[]'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/a", "cidade": null, "uf": null, "organizador": "Entidade X"}'), teste.linha(1, '{"link": "https://exemplo.com/r"}'), teste.linha(1, '{"link": "https://exemplo.com/n", "cidade": "Natal", "uf": "RN"}')),
      'fica', '2027-04-10 Natal Entidade A /n + 2027-04-10 Recife Entidade A /r'),
    -- três do mês, do mesmo evento, passam para o do dia, que não diz o organizador: quem o preenche é a que diz a cidade. A chave da
    -- que não diz vem antes das outras (link e)
    jsonb_build_object('base', jsonb_build_array(teste.curta('b', '2027-04'), teste.curta('e', '2027-04', '{"cidade": null}'), teste.curta('d', '2027-04'), teste.curta('x', '2027-04-10')),
      'arquivo', jsonb_build_array(teste.curta('b', '2027-04-10', '{"organizador": "Org B"}'), teste.curta('e', '2027-04-10', '{"organizador": "Org E", "cidade": null}'), teste.curta('d', '2027-04-10', '{"organizador": "Org D"}'), teste.curta('x', '2027-04-10')),
      'fica', '2027-04-10 Recife Org D /x + sem data Recife /d'),
    -- duas novas para a que saiu, e duas novas do mesmo evento
    jsonb_build_object('base', jsonb_build_array(teste.linha(1)), 'arquivo', jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "organizador": "Entidade B"}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}')), 'conta', 1),
    jsonb_build_object('base', '[]'::jsonb, 'arquivo', jsonb_build_array(teste.linha(1, '{"organizador": "Entidade B"}'), teste.linha(1, '{"link": "https://exemplo.com/c", "organizador": "Entidade C"}')), 'conta', 1))) loop
    r := array(select distinct teste.na_ordem(x, o) from unnest(array['1 2 3 4', '4 3 2 1', '2 3 1 4', '2 1 3 4']) o);
    f := f || teste.v(cardinality(r) = 1 and (r[1] = x ->> 'fica' or cardinality(string_to_array(r[1], ' + ')) = (x ->> 'conta')::int), 'a ordem mudou, ou não ficou como devia: ' || array_to_string(r, ' // '));
  end loop;
  perform teste.anota('d9', f);
end $c$;

-- d10: a linha que ficou mais exata que o evento dela passa para o igual a ela que está em uso, mude ou não a chave, e mesmo com a data presa por uma pessoa
do $c$ declare f text := ''; r text; x record; v jsonb; begin
  v := jsonb_build_object(
    'm', teste.curta('a', '2027-04', '{"organizador": "Org mês"}'), 'a', teste.curta('a', '2027-04-10', '{"organizador": "Org A"}'), 'aa', teste.curta('a', '2027-04-10', '{"organizador": "Org nova"}'),
    's', teste.curta('a', null, '{"organizador": "Org vigia"}'), 'set', teste.curta('a', '2027-09-10', '{"organizador": "Org A"}'), 'ano', teste.curta('a', '2028-03-01', '{"organizador": "Org A"}'),
    'z', teste.curta('z', '2027-04-10', '{"organizador": "Org Z"}'), 'zset', teste.curta('z', '2027-09-10', '{"organizador": "Org Z"}'), 'z20', teste.curta('z', '2027-04-20', '{"organizador": "Org Z"}'), 'y20', teste.curta('y', '2027-04-20', '{"organizador": "Org Y"}'),
    'b', teste.curta('b', '2027-04-10', '{"organizador": "Org B"}'), 'bset', teste.curta('b', '2027-09-10', '{"organizador": "Org B"}'),
    'semcid', teste.curta('a', '2027-04-10', '{"organizador": "Org A", "cidade": null}'), 'anosemcid', teste.curta('a', '2028-03-01', '{"organizador": "Org A", "cidade": null}'),
    'hoje', teste.curta('mao', '2027-04-10'), 'hset', teste.curta('mao', '2027-09-10'), 'hnatal', teste.curta('mao', '2027-04-10', '{"cidade": "Natal"}'));
  for x in select * from (values
    ('o mês vira dia, com o mesmo link, e o dia já tinha sido incluído à mão',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "aa"}]', 'novo / atualizado / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org nova /mao'),
    ('o mês e o dia em duas linhas, que passam a dizer o mesmo dia',
     '[{"carga": "m b"}, {"carga": "a b"}]', 'novo novo / mantido igual = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org B /b'),
    ('o mês vira dia, e o igual foi excluído: a linha fica no evento dela',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"exclui": 2}, {"carga": "a"}]', 'novo / atualizado = 2027-04-10 Recife Org A /a + 2027-04-10 Recife /mao excluído'),
    ('o mês vira o dia que uma pessoa já tinha posto: é o mesmo evento',
     '[{"carga": "m"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "a"}]', 'novo / atualizado = 2027-04-10 Recife Org A /a'),
    ('o mês vira dia, sem a cidade, e o igual é de outra cidade',
     '[{"inclui": "hnatal"}, {"carga": "m"}, {"carga": "semcid"}]', 'novo / atualizado = 2027-04-10 Natal /mao + 2027-04-10 Recife Org A /a'),
    ('uma pessoa mudou a previsão, e o dia foi incluído à parte',
     '[{"carga": "m"}, {"corrige": {"previsto": "2027-05"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}]', 'novo / atualizado = 2027-05 Recife Org mês /a fora + 2027-04-10 Recife Org A /mao'),
    ('a linha já dizia o dia, e só depois ele foi incluído à parte',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-03"}, "n": 1}, {"carga": "a"}, {"inclui": "hoje"}, {"carga": "aa"}]', 'novo / atualizado* / atualizado = 2027-03 Recife Org A /a fora + 2027-04-10 Recife Org nova /mao'),
    ('a mesma, com outro link',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-03"}, "n": 1}, {"carga": "a"}, {"inclui": "hoje"}, {"carga": "z"}]', 'novo / atualizado* / atualizado = 2027-03 Recife Org A /a fora + 2027-04-10 Recife Org Z /mao'),
    ('em vigia, com a previsão que uma pessoa pôs, e o dia incluído à parte',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-03"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}]', 'novo / atualizado = 2027-03 Recife Org vigia /a fora + 2027-04-10 Recife Org A /mao'),
    ('em vigia, com o dia da 1ª edição, e a 2ª incluída à parte',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"inclui": "hset"}, {"carga": "set"}]', 'novo / atualizado = 2027-04-10 Recife Org vigia /a fora + 2027-09-10 Recife Org A /mao'),
    ('o mês com o dia da 1ª edição, e a 2ª incluída à parte, com outro link',
     '[{"carga": "m"}, {"corrige": {"inicio": "2027-04-20"}, "n": 1}, {"inclui": "hoje"}, {"carga": "z"}]', 'novo / atualizado = 2027-04-20 Recife Org mês /a fora + 2027-04-10 Recife Org Z /mao'),
    ('a 2ª edição veio de outra linha do arquivo',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "s bset"}, {"carga": "set bset"}]', 'novo / igual novo / mantido igual = 2027-04-10 Recife Org vigia /a fora + 2027-09-10 Recife Org B /b'),
    ('sem outro evento em uso, a linha segue com o corrigido',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "set"}]', 'novo / atualizado* = 2027-04-10 Recife Org A /a'),
    ('o corrigido fica com a edição que ainda não tem evento',
     '[{"carga": "s"}, {"corrige": {"local": "Sala 1"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a ano"}]', 'novo / atualizado atualizado* = 2028-03-01 Recife Org A /a + 2027-04-10 Recife Org A /mao'),
    ('o igual foi excluído: a edição mais próxima fica com o corrigido',
     '[{"carga": "s"}, {"corrige": {"local": "Sala 1"}, "n": 1}, {"inclui": "hoje"}, {"exclui": 2}, {"carga": "a ano"}]', 'novo / atualizado* novo = 2027-04-10 Recife Org A /a + 2027-04-10 Recife /mao excluído + 2028-03-01 Recife Org A /a'),
    ('o igual é de outra cidade: a edição mais próxima fica com o corrigido',
     '[{"inclui": "hnatal"}, {"carga": "s"}, {"corrige": {"local": "Sala 1"}, "n": 2}, {"carga": "semcid anosemcid"}]', 'novo / atualizado* novo = 2027-04-10 Natal /mao + 2027-04-10 Recife Org A /a + 2028-03-01 sem cidade Org A /a'),
    ('o igual é o próprio evento: a linha do dia que a pessoa pôs fica com ele',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "a zset"}]', 'novo / atualizado* novo = 2027-04-10 Recife Org A /a + 2027-09-10 Recife Org Z /z'),
    ('o outro evento nasce na mesma carga: a linha passa já nela',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-03"}, "n": 1}, {"carga": "a"}, {"carga": "a b"}]', 'novo / atualizado* / mantido novo = 2027-03 Recife Org A /a fora + 2027-04-10 Recife Org B /b'),
    -- o evento largado guarda uma linha, para sair entre os que estão fora do arquivo
    ('a mesma linha larga o mesmo evento duas vezes',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"exclui": 2}, {"carga": "m"}, {"inclui": "hoje"}, {"carga": "aa"}]', 'novo / atualizado / igual / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org A /mao excluído + 2027-04-10 Recife Org nova /mao'),
    ('a mesma linha larga dois eventos',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"corrige": {"inicio": null, "previsto": "2027-06"}, "n": 2}, {"inclui": "hoje"}, {"carga": "aa"}]', 'novo / atualizado / atualizado = 2027-04 Recife Org mês /a fora + 2027-06 Recife Org A /mao fora + 2027-04-10 Recife Org nova /mao'),
    ('o largado tem o dia que a pessoa pôs: outro dia do mesmo mês é outro evento',
     '[{"carga": "m"}, {"corrige": {"inicio": "2027-04-12"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a z20"}]', 'novo / atualizado / mantido novo = 2027-04-12 Recife Org mês /a fora + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z'),
    ('o largado tem a cidade que a pessoa pôs: outra cidade é outro evento',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a z20"}]', 'novo / atualizado / mantido novo = 2027-04 Olinda Org mês /a fora + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z'),
    ('o mesmo dia, com a linha que largou de outro link',
     '[{"carga": "m"}, {"corrige": {"inicio": "2027-04-12"}, "n": 1}, {"inclui": "hoje"}, {"carga": "z"}, {"carga": "z y20"}]', 'novo / atualizado / mantido novo = 2027-04-12 Recife Org mês /a fora + 2027-04-10 Recife Org Z /mao + 2027-04-20 Recife Org Y /y'),
    ('a mesma cidade, com a linha que largou de outro link',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"inclui": "hoje"}, {"carga": "z"}, {"carga": "z y20"}]', 'novo / atualizado / mantido novo = 2027-04 Olinda Org mês /a fora + 2027-04-10 Recife Org Z /mao + 2027-04-20 Recife Org Y /y'),
    ('largado o excluído, a linha nova do mesmo mês não cai nele',
     '[{"carga": "m"}, {"exclui": 1}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a z20"}]', 'novo / atualizado / mantido novo = 2027-04 Recife Org mês /a excluído + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z')
    ) y(que, passos, fica) loop
    r := teste.passos(v, x.passos::jsonb);
    f := f || teste.v(r = x.fica, x.que || ': ' || r);
  end loop;
  perform teste.anota('d10', f);
end $c$;

-- d11: a linha que saiu do arquivo e deixou outra no evento volta depois dela; e a cidade de referência é a da primeira linha que a diz
do $c$ declare f text := ''; r text; x record; v jsonb; begin
  v := jsonb_build_object(
    'a', teste.curta('a', '2027-04-10', '{"organizador": "Org A"}'), 'aset', teste.curta('a', '2027-09-10', '{"organizador": "Org A"}'), 'b', teste.curta('b', '2027-04-10', '{"organizador": "Org B"}'),
    'bset', teste.curta('b', '2027-09-10', '{"organizador": "Org B"}'), 'c', teste.curta('c', '2027-04-10', '{"organizador": "Org C"}'),
    'a0', teste.curta('a', '2027-04-10', '{"cidade": null}'), 'b0', teste.curta('b', '2027-04-10', '{"cidade": null}'), 'c0', teste.curta('c', '2027-04-10', '{"cidade": null}'),
    'bnatal', teste.curta('b', '2027-04-10', '{"cidade": "Natal", "organizador": "Org B"}'), 'anatal', teste.curta('a', '2027-04-10', '{"cidade": "Natal"}'));
  for x in select * from (values
    ('a que saiu volta com a data velha: o corrigido fica com a que não saiu',
     '[{"carga": "a"}, {"carga": "a b"}, {"carga": "bset"}, {"corrige": {"organizador": "Pessoa"}, "n": 1}, {"carga": "a bset"}]', 'novo / igual mantido / atualizado / novo mantido = 2027-09-10 Recife Pessoa /b + 2027-04-10 Recife Org A /a'),
    ('em vez dela, chega uma de outro link com a data velha',
     '[{"carga": "a"}, {"carga": "a b"}, {"carga": "bset"}, {"corrige": {"organizador": "Pessoa"}, "n": 1}, {"carga": "bset"}, {"carga": "c bset"}]', 'novo / igual mantido / atualizado / mantido / novo mantido = 2027-09-10 Recife Pessoa /b + 2027-04-10 Recife Org C /c'),
    ('saiu a do meio, e volta quando a primeira sai',
     '[{"carga": "a"}, {"carga": "a c"}, {"carga": "a c b"}, {"carga": "a b"}, {"carga": "c bset"}]', 'novo / igual mantido / igual mantido mantido / igual mantido / novo atualizado = 2027-09-10 Recife Org B /b + 2027-04-10 Recife Org C /c'),
    ('as que saíram guardam a ordem entre si',
     '[{"carga": "a"}, {"carga": "a c"}, {"carga": "a c b"}, {"carga": "b"}, {"carga": "c aset"}]', 'novo / igual mantido / igual mantido mantido / atualizado / novo atualizado = 2027-09-10 Recife Org A /a + 2027-04-10 Recife Org C /c'),
    ('duas fora do arquivo: a carga repetida não troca a vez de nenhuma',
     '[{"carga": "a"}, {"carga": "a c"}, {"carga": "a c b"}, {"carga": "b"}]', 'novo / igual mantido / igual mantido mantido / atualizado = 2027-04-10 Recife Org B /b'),
    ('a primeira não diz a cidade, e as outras se separam',
     '[{"carga": "a0"}, {"carga": "a0 b0 c0"}, {"carga": "a0 bnatal c"}]', 'novo / igual mantido mantido / igual atualizado novo = 2027-04-10 Natal Org B /a + 2027-04-10 Recife Org C /c'),
    ('a primeira não diz a cidade, e uma pessoa corrigiu a da outra, que não mudou',
     '[{"carga": "a0"}, {"carga": "a0 b"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a0 b"}]', 'novo / igual atualizado / igual mantido = 2027-04-10 Olinda Org B /a'),
    ('uma pessoa tirou a cidade, e a segunda linha diz outra',
     '[{"carga": "anatal"}, {"carga": "anatal bnatal"}, {"corrige": {"cidade": null}, "n": 1}, {"carga": "anatal b"}]', 'novo / igual atualizado / mantido mantido = 2027-04-10 sem cidade Org B /a')
    ) y(que, passos, fica) loop
    r := teste.passos(v, x.passos::jsonb);
    f := f || teste.v(r = x.fica, x.que || ': ' || r);
  end loop;
  perform teste.anota('d11', f);
end $c$;

-- d12: o evento que ficou sem linha não recebe a edição seguinte, excluído ou corrigido; e a linha sem cidade passa para o igual da cidade do evento dela
do $c$ declare f text := ''; r text; x record; v jsonb; begin
  v := jsonb_build_object(
    'm', teste.curta('a', '2027-04', '{"organizador": "Org mês"}'), 'a', teste.curta('a', '2027-04-10', '{"organizador": "Org A"}'), 's', teste.curta('a', null, '{"organizador": "Org vigia"}'), 'ano', teste.curta('a', '2028-03-01', '{"organizador": "Org A"}'),
    'b', teste.curta('b', '2027-04-10', '{"organizador": "Org B"}'), 'b0', teste.curta('b', '2027-04-10', '{"organizador": "Org B", "cidade": null}'), 'bm', teste.curta('b', '2027-04'), 'z20', teste.curta('z', '2027-04-20', '{"organizador": "Org Z"}'),
    'a0', teste.curta('a', '2027-04-10', '{"organizador": "Org A", "cidade": null}'), 'z0', teste.curta('z', '2027-04-10', '{"organizador": "Org Z", "cidade": null}'),
    'y', teste.curta('a', '2027', '{"organizador": "Org ano"}'), 'hmes', teste.curta('mao', '2027-04'),
    'hoje', teste.curta('mao', '2027-04-10'), 'hnatal', teste.curta('natal', '2027-04-10', '{"cidade": "Natal"}'));
  for x in select * from (values
    ('o do mês sobrou e foi excluído: outro dia do mesmo mês, com outro link, é evento novo',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"exclui": 1}, {"carga": "a z20"}]', 'novo / atualizado / mantido novo = 2027-04 Recife Org mês /a excluído + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z'),
    ('o mesmo, e é a própria linha que muda de link e de dia',
     '[{"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"exclui": 1}, {"carga": "z20"}]', 'novo / atualizado / novo = 2027-04 Recife Org mês /a excluído + 2027-04-10 Recife Org A /mao fora + 2027-04-20 Recife Org Z /z'),
    ('o sem data sobrou e foi excluído: a edição do ano seguinte é evento novo',
     '[{"carga": "s"}, {"inclui": "hoje"}, {"carga": "a"}, {"exclui": 1}, {"carga": "ano"}]', 'novo / atualizado / novo = sem data Recife Org vigia /a excluído + 2027-04-10 Recife Org A /mao fora + 2028-03-01 Recife Org A /a'),
    ('o do mês sobrou sem ninguém incluir à mão, e foi excluído',
     '[{"carga": "m b"}, {"carga": "a b"}, {"exclui": 1}, {"carga": "a b z20"}]', 'novo novo / mantido igual / mantido igual novo = 2027-04 Recife Org mês /a excluído + 2027-04-10 Recife Org B /b + 2027-04-20 Recife Org Z /z'),
    ('o que sobrou está em uso, com a correção de uma pessoa',
     '[{"carga": "m"}, {"corrige": {"organizador": "Pessoa"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a z20"}]', 'novo / atualizado / mantido novo = 2027-04 Recife Pessoa /a fora + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z'),
    ('sobrou com a linha que já tinha saído do arquivo: a edição nova também não é dele',
     '[{"carga": "m"}, {"carga": "m bm"}, {"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a z20"}]', 'novo / igual mantido / igual / atualizado / mantido novo = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org A /mao + 2027-04-20 Recife Org Z /z'),
    ('essa linha volta ao evento dela, e depois muda de link e de dia',
     '[{"carga": "m"}, {"carga": "m bm"}, {"carga": "m"}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "a bm"}, {"carga": "a z20"}]', 'novo / igual mantido / igual / atualizado / mantido atualizado / mantido atualizado* = 2027-04-20 Recife Org Z /z + 2027-04-10 Recife Org A /mao'),
    ('a linha volta a ficar sem data, e o que sobrou tem a previsão de uma pessoa: é a edição que falta',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-05"}, "n": 1}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "s"}]', 'novo / atualizado / novo = 2027-05 Recife Org vigia /a fora + 2027-04-10 Recife Org A /mao fora + sem data Recife Org vigia /a'),
    ('a linha volta a ficar sem data, e o sem data que sobrou não foi excluído: ele recebe a edição seguinte',
     '[{"carga": "s"}, {"inclui": "hoje"}, {"carga": "a"}, {"carga": "s"}, {"carga": "ano"}]', 'novo / atualizado / igual / atualizado* = 2028-03-01 Recife Org A /a + 2027-04-10 Recife Org A /mao fora'),
    ('o ano vira mês, e o mês já tinha sido incluído à mão',
     '[{"carga": "y"}, {"inclui": "hmes"}, {"carga": "m"}]', 'novo / atualizado = 2027 Recife Org ano /a fora + 2027-04 Recife Org mês /mao'),
    ('o dia sem a cidade, com um igual em cada cidade: é o da cidade do evento dela',
     '[{"carga": "m"}, {"inclui": "hnatal"}, {"inclui": "hoje"}, {"carga": "a0"}]', 'novo / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Natal /natal + 2027-04-10 Recife Org A /mao'),
    ('duas linhas saem juntas do evento: no outro manda a que diz a cidade',
     '[{"carga": "m"}, {"carga": "m bm"}, {"inclui": "hoje"}, {"carga": "a0 b"}]', 'novo / igual mantido / mantido atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org B /mao'),
    ('o mesmo, com os links trocados',
     '[{"carga": "bm"}, {"carga": "bm m"}, {"inclui": "hoje"}, {"carga": "b0 a"}]', 'novo / igual atualizado / mantido atualizado = 2027-04 Recife Org mês /b fora + 2027-04-10 Recife Org A /mao'),
    ('o mesmo, com outro link',
     '[{"carga": "m"}, {"inclui": "hnatal"}, {"inclui": "hoje"}, {"carga": "z0"}]', 'novo / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Natal /natal + 2027-04-10 Recife Org Z /mao'),
    ('o mesmo, com o evento dela excluído',
     '[{"carga": "a"}, {"exclui": 1}, {"inclui": "hnatal"}, {"inclui": "hoje"}, {"carga": "z0"}]', 'novo / atualizado = 2027-04-10 Recife Org A /a excluído + 2027-04-10 Natal /natal + 2027-04-10 Recife Org Z /mao')
    ) y(que, passos, fica) loop
    r := teste.passos(v, x.passos::jsonb);
    f := f || teste.v(r = x.fica, x.que || ': ' || r);
  end loop;
  perform teste.anota('d12', f);
end $c$;

-- d13: a linha mais exata não escreve no evento preso em outra data ou cidade, se o igual a ela nasce na mesma carga ou está para mudar
do $c$ declare f text := ''; r text; x record; v jsonb; begin
  v := jsonb_build_object(
    's', teste.curta('a', null, '{"organizador": "Org vigia"}'), 'sb', teste.curta('b', null, '{"organizador": "Org B"}'), 'm', teste.curta('a', '2027-04', '{"organizador": "Org mês"}'), 'a', teste.curta('a', '2027-04-10', '{"organizador": "Org A"}'), 'y', teste.curta('a', '2027', '{"organizador": "Org A"}'),
    'set', teste.curta('a', '2027-09-10', '{"organizador": "Org set"}'), 'mset', teste.curta('a', '2027-09', '{"organizador": "Org set"}'), 'n', teste.curta('n', '2027-04-10'), 'nset', teste.curta('n', '2027-09-10'), 'nmset', teste.curta('n', '2027-09'),
    'c9', teste.curta('c', '2027-09-10', '{"organizador": "Org C"}'), 'c10', teste.curta('c', '2027-10-20', '{"organizador": "Org C"}'), 'd9', teste.curta('d', '2027-09-10', '{"organizador": "Org D"}'), 'd10', teste.curta('d', '2027-10-20', '{"organizador": "Org D"}'),
    'hset', teste.curta('mao', '2027-09-10'), 'hsetnatal', teste.curta('mao', '2027-09-10', '{"cidade": "Natal"}'), 'set0', teste.curta('a', '2027-09-10', '{"organizador": "Org set", "cidade": null}'),
    'sbo', teste.curta('b', null, '{"organizador": "Org B", "observacao": "Nota"}'), 'bset', teste.curta('b', '2027-09-10', '{"organizador": "Org set"}'), 'sd', teste.curta('d', null, '{"organizador": "Org D"}'), 'bm', teste.curta('b', '2027-04'), 'bmaio', teste.curta('b', '2027-05'),
    'p', teste.curta('p', '2027', '{"cidade": "Natal"}'), 'q', teste.curta('q', '2027', '{"cidade": "Natal"}'), 'q10', teste.curta('q', '2027-10-20', '{"cidade": "Natal"}'), 'p9', teste.curta('p', '2027-09-10'), 'p10', teste.curta('p', '2027-10-20', '{"cidade": "Natal"}'), 'q9', teste.curta('q', '2027-09-10'),
    'r', teste.curta('r', '2027-10', '{"cidade": "Natal"}'), 'r10', teste.curta('r', '2027-10-20', '{"cidade": "Natal"}'));
  for x in select * from (values
    ('uma pessoa pôs outro dia, e a linha nova do mesmo dia nasce na mesma carga',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "set nset"}]', 'novo / atualizado novo = 2027-04-10 Recife Org vigia /a fora + 2027-09-10 Recife Org set /n'),
    ('uma pessoa pôs outra cidade',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a n"}]', 'novo / atualizado novo = 2027-04 Olinda Org mês /a fora + 2027-04-10 Recife Org A /n'),
    ('ninguém mexeu: a linha trocou o dia pelo ano, e depois diz outro mês',
     '[{"carga": "a"}, {"carga": "y"}, {"carga": "mset nmset"}]', 'novo / mantido / atualizado novo = 2027-04-10 Recife Org A /a fora + 2027-09 Recife Org set /n'),
    ('eram duas linhas do evento: a que fica passa a mudá-lo já nesta carga',
     '[{"carga": "s"}, {"carga": "s sb"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "set sb nset"}]', 'novo / igual mantido / atualizado atualizado novo = 2027-04-10 Recife Org B /b + 2027-09-10 Recife Org set /n'),
    ('o mesmo, com links em que a chave da que fica vem antes da que sai',
     '[{"carga": "sb"}, {"carga": "sb sd"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"carga": "bset sd nset"}]', 'novo / igual mantido / atualizado atualizado novo = 2027-04-10 Recife Org D /d + 2027-09-10 Recife Org set /n'),
    ('a que fica já tinha escrito no evento antes de a outra sair: a resposta diz que ela o mudou',
     '[{"carga": "s"}, {"carga": "s sb"}, {"corrige": {"inicio": "2027-04-10", "organizador": "Pessoa", "link": "https://exemplo.com/pessoa"}, "n": 1}, {"carga": "set sbo nset"}]', 'novo / igual mantido / atualizado atualizado novo = 2027-04-10 Recife Pessoa /pessoa + 2027-09-10 Recife Org set /n'),
    ('ninguém mexeu: a linha põe o dia na hora, e a nova do mesmo dia é do evento dela',
     '[{"carga": "m"}, {"carga": "a n"}]', 'novo / atualizado mantido = 2027-04-10 Recife Org A /a'),
    ('ninguém mexeu, e são duas linhas: uma põe o dia, e a de outro mês é evento novo',
     '[{"carga": "m"}, {"carga": "m bm"}, {"carga": "a bmaio"}]', 'novo / igual mantido / atualizado novo = 2027-04-10 Recife Org A /a + 2027-05 Recife /b'),
    ('uma pessoa pôs o mesmo dia e tirou a cidade: o igual à linha é o próprio evento, e ela o muda',
     '[{"carga": "m"}, {"corrige": {"inicio": "2027-04-10", "previsto": null, "cidade": null}, "n": 1}, {"carga": "a"}]', 'novo / atualizado = 2027-04-10 sem cidade Org A /a'),
    ('o igual a ela nasce da segunda linha de outro evento, em que a primeira também espera',
     '[{"carga": "s p q"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"corrige": {"inicio": "2027-04-10"}, "n": 2}, {"carga": "set p9 q10"}]', 'novo mantido novo / atualizado novo mantido = 2027-04-10 Natal /q + 2027-04-10 Recife Org vigia /a fora + 2027-09-10 Recife Org set /p'),
    ('o mesmo, e a primeira espera uma que também espera: só depois de as outras saírem a que esperava escreve',
     '[{"carga": "s p q r"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"corrige": {"inicio": "2027-04-11"}, "n": 2}, {"corrige": {"inicio": "2027-04-10"}, "n": 3}, {"carga": "set p9 q10 r10"}]', 'novo mantido novo novo / atualizado novo mantido mantido = 2027-04-10 Natal /q + 2027-04-11 Natal /r + 2027-04-10 Recife Org vigia /a fora + 2027-09-10 Recife Org set /p'),
    ('a primeira linha do evento espera para sempre: a segunda, de outro dia, é evento novo',
     '[{"carga": "s p q"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"corrige": {"inicio": "2027-04-10"}, "n": 2}, {"carga": "set p10 q9"}]', 'novo mantido novo / atualizado* novo repetido = 2027-04-10 Natal /q + 2027-04-10 Recife Org set /a + 2027-10-20 Natal /p'),
    ('o igual a ela foi excluído: a linha segue com o corrigido',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"inclui": "hset"}, {"exclui": 2}, {"carga": "set"}]', 'novo / atualizado* = 2027-04-10 Recife Org set /a + 2027-09-10 Recife /mao excluído'),
    ('o igual a ela, sem a cidade, é de outra: a linha segue com o corrigido',
     '[{"carga": "s"}, {"corrige": {"inicio": "2027-04-10"}, "n": 1}, {"inclui": "hsetnatal"}, {"carga": "set0"}]', 'novo / atualizado* = 2027-04-10 Recife Org set /a + 2027-09-10 Natal /mao'),
    ('o igual a ela está numa troca de datas: a linha espera, nesta carga e nas seguintes',
     '[{"carga": "s c9 d10"}, {"corrige": {"inicio": "2027-04-10"}, "n": 3}, {"carga": "set c10 d9"}, {"carga": "set c10 d9"}]', 'novo novo novo / repetido* repetido repetido / repetido repetido repetido = 2027-09-10 Recife Org C /c + 2027-10-20 Recife Org D /d + 2027-04-10 Recife Org vigia /a'),
    ('desfeita a troca, ela passa para o igual',
     '[{"carga": "s c9 d10"}, {"corrige": {"inicio": "2027-04-10"}, "n": 3}, {"carga": "set c10 d9"}, {"carga": "set c9 d10"}]', 'novo novo novo / repetido* repetido repetido / mantido igual igual = 2027-09-10 Recife Org C /c + 2027-10-20 Recife Org D /d + 2027-04-10 Recife Org vigia /a fora')
    ) y(que, passos, fica) loop
    r := teste.passos(v, x.passos::jsonb);
    f := f || teste.v(r = x.fica, x.que || ': ' || r);
  end loop;
  perform teste.anota('d13', f);
end $c$;

-- d14: a linha mais exata só espera se, com o que ela pode mudar, o evento dela não fica igual a ela, e se outra linha do arquivo pode trazer o igual
do $c$ declare f text := ''; r text; x record; v jsonb; begin
  v := jsonb_build_object(
    'm', teste.curta('a', '2027-04', '{"organizador": "Org mês"}'), 'a', teste.curta('a', '2027-04-10', '{"organizador": "Org A"}'), 's', teste.curta('a', null, '{"organizador": "Org vigia"}'), 'anatal', teste.curta('a', '2027-04-10', '{"organizador": "Org A", "cidade": "Natal"}'), 'a0', teste.curta('a', '2027-04-10', '{"organizador": "Org A", "cidade": null}'),
    'msp', teste.curta('a', '2027-04', '{"cidade": "Sao Paulo"}'), 'asp', teste.curta('a', '2027-04-10', '{"cidade": "Sao Paulo", "organizador": "Org A"}'), 'nsp', teste.curta('n', '2027-04-10', '{"cidade": "São Paulo"}'),
    'mre', teste.curta('a', '2027-04', '{"cidade": "RECIFE"}'), 'are', teste.curta('a', '2027-04-10', '{"cidade": "RECIFE", "organizador": "Org A"}'),
    'n', teste.curta('n', '2027-04-10', '{"observacao": "Nota"}'), 'n0', teste.curta('n', '2027-04-10', '{"cidade": null, "observacao": "Nota"}'), 'nnatal', teste.curta('n', '2027-04-10', '{"cidade": "Natal"}'), 'no', teste.curta('n', '2027-04-10', '{"cidade": "Olinda", "observacao": "Nota"}'), 'k', teste.curta('k', '2027-04-10'), 'nm', teste.curta('n', '2027-04'),
    'bm', teste.curta('b', '2027-04', '{"observacao": "Nota"}'), 'b', teste.curta('b', '2027-04-10', '{"observacao": "Nota"}'), 'bs', teste.curta('b', null), 'b9', teste.curta('b', '2027-09-10', '{"organizador": "Org B"}'), 'h', teste.curta('mao', '2027-04-10'),
    'ncerto', teste.curta('n', '2027-04-10', '{"nome": "Evento certo", "observacao": "Nota"}'), 'b4', teste.curta('b', '2027-04'), 'bmaio', teste.curta('b', '2027-05', '{"observacao": "Nota"}'), 'kmaio', teste.curta('k', '2027-05', '{"observacao": "Nota"}'));
  for x in select * from (values
    ('uma pessoa corrigiu a cidade, e a linha nova é da cidade corrigida: é o mesmo evento',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a no"}]', 'novo / atualizado atualizado = 2027-04-10 Olinda Org A /a'),
    ('o mesmo, com outra linha da cidade do arquivo, noutro dia',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a no b9"}]', 'novo / atualizado atualizado novo = 2027-04-10 Olinda Org A /a + 2027-09-10 Recife Org B /b'),
    ('o mesmo, com a linha nova já na base', '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "m no"}, {"carga": "a no"}]', 'novo / mantido novo / repetido igual = 2027-04 Olinda Org mês /a + 2027-04-10 Olinda /n'),
    ('ela corrigiu a grafia', '[{"carga": "msp"}, {"corrige": {"cidade": "São Paulo"}, "n": 1}, {"carga": "asp nsp"}]', 'novo / atualizado mantido = 2027-04-10 São Paulo Org A /a'),
    ('ela corrigiu a caixa', '[{"carga": "mre"}, {"corrige": {"cidade": "Recife"}, "n": 1}, {"carga": "are n"}]', 'novo / atualizado atualizado = 2027-04-10 Recife Org A /a'),
    ('a linha nova não diz a cidade: é o evento corrigido', '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a n0"}]', 'novo / atualizado atualizado = 2027-04-10 Olinda Org A /a'),
    ('duas linhas do evento dizem o mesmo dia: uma não é a nova da outra',
     '[{"carga": "m"}, {"carga": "m bm"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a b no"}]', 'novo / igual atualizado / atualizado mantido mantido = 2027-04-10 Olinda Org A /a'),
    ('uma linha nova na cidade do arquivo e outra na corrigida: a linha passa para a do arquivo',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "a k no"}]', 'novo / atualizado novo novo = 2027-04 Olinda Org mês /a fora + 2027-04-10 Recife Org A /k + 2027-04-10 Olinda /n'),
    ('ela tirou a cidade: sem cidade, o evento é igual à linha, e a nova é dele',
     '[{"carga": "m"}, {"corrige": {"cidade": null}, "n": 1}, {"carga": "a n"}]', 'novo / atualizado atualizado = 2027-04-10 sem cidade Org A /a'),
    ('ela pôs outra previsão, e a linha nova da previsão do arquivo nasce na mesma carga',
     '[{"carga": "s"}, {"corrige": {"previsto": "2027-06"}, "n": 1}, {"carga": "m nm"}]', 'novo / atualizado novo = 2027-06 Recife Org vigia /a fora + 2027-04 Recife Org mês /n'),
    ('ela corrigiu o nome, e o de antes foi incluído à mão: nada da linha entra no corrigido',
     '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"inclui": "h"}, {"carga": "a"}]', 'novo / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org A /mao'),
    ('o mesmo, e a linha diz outra cidade', '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"inclui": "nnatal"}, {"carga": "anatal"}]', 'novo / atualizado = 2027-04 Recife Org mês /a fora + 2027-04-10 Natal Org A /n'),
    ('ela corrigiu o nome, e o de antes nasce na mesma carga',
     '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"carga": "a n"}]', 'novo / atualizado novo = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org A /n'),
    ('o mesmo, e a linha nova não diz a cidade', '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"carga": "a n0"}]', 'novo / atualizado novo = 2027-04 Recife Org mês /a fora + 2027-04-10 Recife Org A /n'),
    ('ela corrigiu o nome, e mais ninguém tem o de antes: a linha segue com o corrigido', '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"carga": "a"}]', 'novo / atualizado = 2027-04-10 Recife Org A /a'),
    ('ela corrigiu a caixa do nome: é o mesmo nome', '[{"carga": "m"}, {"corrige": {"nome": "EVENTO 1"}, "n": 1}, {"carga": "a n"}]', 'novo / atualizado atualizado = 2027-04-10 Recife Org A /a'),
    ('ela corrigiu o nome, e a linha, sem a cidade, não é a nova de outra cidade',
     '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"carga": "a0 nnatal"}]', 'novo / atualizado novo = 2027-04-10 Recife Org A /a + 2027-04-10 Natal /n'),
    ('o mesmo, e a do nome corrigido também chega: é o mesmo evento',
     '[{"carga": "m"}, {"corrige": {"nome": "Evento certo"}, "n": 1}, {"carga": "a0 nnatal ncerto"}]', 'novo / atualizado novo atualizado = 2027-04-10 Recife Org A /a + 2027-04-10 Natal /n'),
    ('a outra linha igual a ela é de um excluído: não há o que esperar',
     '[{"carga": "m"}, {"corrige": {"cidade": "Olinda"}, "n": 1}, {"carga": "m k"}, {"exclui": 2}, {"carga": "a k no"}]', 'novo / mantido novo / atualizado excluido atualizado = 2027-04-10 Olinda Org A /a + 2027-04-10 Recife /k excluído'),
    ('a segunda linha escreveu no evento, e as duas saíram dele: a resposta fala do evento em que ela está',
     '[{"carga": "m"}, {"carga": "m b4"}, {"corrige": {"previsto": "2027-06"}, "n": 1}, {"carga": "a bmaio n kmaio"}]', 'novo / igual mantido / atualizado mantido novo novo = 2027-06 Recife Org mês /a fora + 2027-04-10 Recife Org A /n + 2027-05 Recife /k'),
    ('a segunda linha sem data faltou uma carga, e volta com o dia: é o evento que sobrou, e não um novo',
     '[{"carga": "s"}, {"carga": "s bs"}, {"inclui": "h"}, {"carga": "a"}, {"carga": "a b9"}]', 'novo / igual mantido / atualizado / mantido atualizado* = 2027-09-10 Recife Org B /b + 2027-04-10 Recife Org A /mao')
    ) y(que, passos, fica) loop
    r := teste.passos(v, x.passos::jsonb);
    f := f || teste.v(r = x.fica, x.que || ': ' || r);
  end loop;
  perform teste.anota('d14', f);
end $c$;

-- e1: uma linha recusada e nada entra; a resposta diz a linha e a regra, sem o texto do evento
do $c$ declare f text := ''; s text; begin perform teste.zera();
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"uf": "XX"}'), teste.linha(3), teste.linha(4, '{"inicio": "10/04/2027"}'), teste.linha(5, '{"contato": "x"}'), '"solto"'::jsonb,
                                       teste.linha(6, '{"fontes": "Fonte A"}'), teste.linha(7, '{"nome": null}')));
  f := f || teste.v(s::jsonb -> 'recusado' = '[{"linha": 2, "erro": "eventos_uf"}, {"linha": 4, "erro": "22007"}, {"linha": 5, "erro": "22P02"}, {"linha": 6, "erro": "22023"}, {"linha": 7, "erro": "22023"}, {"linha": 8, "erro": "23502"}]', 'recusou: ' || s);
  f := f || teste.v(not (s::jsonb ->> 'gravado')::boolean and jsonb_array_length(s::jsonb -> 'novo') = 2, 'a resposta: ' || s);
  f := f || teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.cargas), 'entrou parte da carga');
  -- a mesma chave em duas datas: a segunda linha cairia no evento da primeira
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(1, '{"inicio": "2027-05-20", "fim": "2027-05-21"}')));
  f := f || teste.v(s::jsonb -> 'recusado' = '[{"linha": 2, "erro": "linha_repetida"}]' and not exists (select 1 from eventos.eventos), 'a linha repetida: ' || s);
  -- recusada a primeira linha, o resultado das outras segue com o número delas
  s := teste.carrega(jsonb_build_array('{}'::jsonb, teste.linha(1), teste.linha(2, '{"uf": "XX"}')));
  f := f || teste.v(s::jsonb -> 'recusado' = '[{"linha": 1, "erro": "23502"}, {"linha": 3, "erro": "eventos_uf"}]' and s::jsonb -> 'novo' -> 0 ->> 'linha' = '2', 'a primeira linha recusada: ' || s);
  perform teste.carrega(jsonb_build_array(teste.linha(1)));
  s := teste.carrega(jsonb_build_array('"solto"'::jsonb, teste.linha(1, '{"link": "https://exemplo.com/b"}')));
  f := f || teste.v(s::jsonb -> 'atualizado' = jsonb_build_array(jsonb_build_object('linha', 2, 'id', teste.id('Evento 1')::bigint, 'continua', true)), 'a primeira recusada e a segunda com outro link: ' || s);
  f := f || teste.v(teste.carrega('{"nome": "x"}') = '22P02' and teste.carrega(null) = '22P02', 'aceitou o que não é lista');
  perform teste.anota('e1', f);
end $c$;

select 'ENSAIO eventos_2: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
