-- Casos de uma sessão da saas_eventos_2 (P-MOT-28), sobre a saas_eventos_1. Quem roda é o ensaio_2.py, depois do preparo do 1_casos.sql.
-- Cada caso começa com as tabelas vazias e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS.

create or replace function teste.zera() returns void language plpgsql as $$
begin
  perform teste.dono();
  delete from eventos.cargas;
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

-- a1: a migração não traz evento; a tabela nova não dá privilégio a ninguém, com RLS ligada e forçada
do $c$ declare f text := ''; n int; begin
  f := f || teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.cargas), 'a base não nasceu vazia');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f') and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity;
  f := f || teste.v(n = 3, n || ' de 3 tabelas com RLS ligada e forçada');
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
  f := f || teste.v((select 'statement_timeout=30s' = any (p.proconfig) from pg_proc p where p.oid = 'eventos.carregar_eventos(jsonb, boolean)'::regprocedure), 'a rota ficou sem o limite de tempo dela');
  f := f || teste.v(has_schema_privilege('service_role', 'eventos', 'USAGE') and not has_schema_privilege('service_role', 'eventos', 'CREATE'), 'a service_role não entra, ou cria, no esquema');
  f := f || teste.v(not (has_schema_privilege('anon', 'eventos', 'USAGE') or has_schema_privilege('public', 'eventos', 'USAGE')), 'anon ou public entra no esquema');
  f := f || teste.v(teste.carrega('[]', true, 'ana@motim.cc') = '42501' and teste.carrega('[]', true, 'anon') = '42501', 'a conta logada ou o anon carrega');
  f := f || teste.v(teste.faz('service_role', 'select count(*) from eventos.listar_eventos()') = '42501' and teste.faz('service_role', 'select count(*) from eventos.cargas') = '42501', 'a service_role lê os eventos');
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
  f := f || teste.v(s::jsonb -> 'novo' = (select jsonb_agg(jsonb_build_object('linha', n, 'id', e.id) order by n) from (select e.id, row_number() over (order by e.id) n from eventos.eventos e) e), 'as linhas e os ids não são os dos eventos: ' || s);
  select to_jsonb(e) into g from eventos.eventos e where e.nome = 'Evento Alfa';
  f := f || teste.v(g @> j and g -> 'fontes' = j -> 'fontes' and g -> 'outros_segmentos' = j -> 'outros_segmentos', 'gravou: ' || g::text);
  select jsonb_strip_nulls(to_jsonb(e)) - 'id' into g from eventos.eventos e where e.nome = 'Evento Beta';
  f := f || teste.v(g = '{"nome": "Evento Beta", "link": "https://beta.exemplo.com", "perfil": "mercado", "fontes": [], "outros_segmentos": [], "acompanhado": false}', 'inventou valor: ' || g::text);
  f := f || teste.v(teste.campo('Evento Gama', 'previsto') = '2027-05', 'a previsão não ficou');
  f := f || teste.v((select count(*) = 3 and bool_and(m.tipo = 'inclusao' and m.por is null and m.por_email is null) from eventos.mudancas m), 'a história da inclusão está errada');
  f := f || teste.v(not exists (select 1 from eventos.cargas c where c::text ~* 'alfa|beta|gama|paulo'), 'a tabela da carga guarda texto do evento');
  perform teste.anota('b1', f);
end $c$;

-- b2: sem p_gravar = true é simulação: conta igual e não deixa nada, nem na primeira carga nem na seguinte
do $c$ declare f text := ''; j jsonb; s text; begin perform teste.zera();
  j := jsonb_build_array(teste.linha(1), teste.linha(2));
  foreach s in array array[teste.carrega(j, false), teste.carrega(j, null), teste.faz('service_role', format('select eventos.carregar_eventos(%L)', j))] loop
    f := f || teste.v(teste.conta(s) = 'novo 2' and not (s::jsonb ->> 'gravado')::boolean, 'a simulação devolveu: ' || s);
  end loop;
  f := f || teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.cargas) and not exists (select 1 from eventos.mudancas), 'a simulação gravou');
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
  select md5(string_agg(x::text, '|' order by x::text)) into antes from (select e::text from eventos.eventos e union all select m::text from eventos.mudancas m union all select c::text from eventos.cargas c) x;
  s := teste.carrega(j);
  f := f || teste.v(teste.conta(s) = 'igual 4', 'a segunda carga: ' || s);
  f := f || teste.v(antes = (select md5(string_agg(x::text, '|' order by x::text)) from (select e::text from eventos.eventos e union all select m::text from eventos.mudancas m union all select c::text from eventos.cargas c) x), 'a segunda carga mudou o banco');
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
  perform teste.anota('c6', f);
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
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"modalidade": "presencial"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and (select count(*) = 2 from eventos.eventos), 'a primeira carga: ' || s);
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
  update eventos.eventos set nome = 'Palestra' where nome = 'Palestra de Fulana';
  delete from eventos.mudancas where campos ? 'nome';
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1b"}'), teste.linha(2, '{"nome": "Palestra de Fulana", "link": "https://exemplo.com/2b"}'), teste.linha(3, '{"link": "https://exemplo.com/3b"}'), teste.linha(4, '{"link": "https://exemplo.com/4b", "cidade": null, "uf": null, "local": null}'), teste.linha(5, '{"link": "https://exemplo.com/5b"}'), teste.linha(6, sd || '{"link": "https://exemplo.com/6b"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 6' and (select count(*) = 6 and bool_and(e.link like '%b') from eventos.eventos e), 'o link mudou: ' || s);
  f := f || teste.v(concat_ws(' ', teste.campo('Evento 1', 'inicio'), teste.campo('Evento 1', 'cidade'), teste.campo('Palestra', 'inicio'), teste.campo('Evento 3', 'cidade'), teste.campo('Evento 4', 'inicio'), teste.campo('Evento 5', 'inicio')) = '2028-04-11 Olinda 2027-04-10 Recife 2027-04-10 2027-04-10', 'perdeu a correção, o apagado ou a data');
  -- e as marcas vieram junto: na carga seguinte, com o link novo, o que ninguém corrigiu ainda muda
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1b", "organizador": "Entidade B", "cidade": "Natal", "uf": "RN"}'), teste.linha(3, '{"link": "https://exemplo.com/3b", "inicio": "2027-08-01", "fim": "2027-08-02", "cidade": "Natal", "uf": "RN"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'organizador') = 'Entidade B' and teste.campo('Evento 3', 'inicio') = '2027-08-01', 'congelou depois do link novo: ' || s);
  -- o dia e a cidade mudaram com o link igual, e só depois o link mudou: a tabela guarda o que o arquivo trouxe por último
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/1c", "cidade": "Natal", "uf": "RN"}'), teste.linha(3, '{"link": "https://exemplo.com/3c", "inicio": "2027-08-01", "fim": "2027-08-02", "cidade": "Natal", "uf": "RN"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 2' and teste.campo('Evento 1', 'cidade') = 'Olinda' and (select count(*) = 6 from eventos.eventos), 'o link mudou depois do dia: ' || s);
  perform teste.anota('d5', f);
end $c$;

-- d6: o que não é continuação entra como novo, e a resposta diz que linhas são e que eventos ficaram fora do arquivo
do $c$ declare f text := ''; s text; j jsonb; sd jsonb := '{"inicio": null, "fim": null, "cidade": null, "uf": null, "local": null}'; begin perform teste.zera();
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
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/b", "inicio": "2027-09-10", "fim": null}'), teste.linha(1), teste.linha(2, '{"link": "https://exemplo.com/2b", "cidade": null}'), teste.linha(2, '{"link": "https://exemplo.com/2c", "inicio": "2027-09-10", "fim": null, "cidade": null}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 3, novo 1' and s::jsonb -> 'novo' -> 0 ->> 'linha' = '1' and teste.campo('Evento 1', 'inicio') = '2027-04-10|2027-09-10', 'a linha errada ficou com o sem data: ' || s);
  f := f || teste.v(teste.campo('Evento 2', 'inicio') = '2027-09-10|2027-04-10' and teste.campo('Evento 2', 'link') = 'https://exemplo.com/2c|https://exemplo.com/2b', 'trocou o sem data pelo de link novo');
  -- entre dois do mesmo mês, o da mesma cidade; e o do mês antes do que só tem o ano
  perform teste.zera();
  j := teste.linha(1, '{"inicio": null, "fim": null, "previsto": "2027-04", "cidade": null, "uf": null, "local": null}');
  perform teste.carrega(jsonb_build_array(j));
  perform teste.corrige(teste.id('Evento 1'), '{"previsto": "2027-06"}');  -- sem isto, os dois do mesmo mês seriam um só
  perform teste.carrega(jsonb_build_array(j, teste.linha(1, '{"link": "https://exemplo.com/r", "inicio": null, "fim": null, "previsto": "2027-04", "cidade": "Natal"}'),
                                          teste.linha(1, '{"link": "https://exemplo.com/s", "inicio": null, "fim": null, "previsto": "2027-05", "cidade": "Natal"}'), teste.linha(1, '{"link": "https://exemplo.com/t", "inicio": null, "fim": null, "previsto": "2027", "cidade": "Natal"}')));
  s := teste.carrega(jsonb_build_array(teste.linha(1, '{"link": "https://exemplo.com/novo", "cidade": "Natal"}')));
  f := f || teste.v(teste.conta(s) = 'atualizado 1' and (select string_agg(coalesce(e.inicio::text, e.previsto), ' ' order by e.id) = '2027-06 2027-04-10 2027-05 2027' from eventos.eventos e), 'não achou o da mesma cidade e do mesmo mês: ' || s);
  perform teste.anota('d6', f);
end $c$;

-- d7: a ordem das linhas não muda o resultado, com mesmo nome e um link por data
do $c$ declare f text := ''; s text; a jsonb; b jsonb; j jsonb; begin
  -- um toma a data que o outro deixa, em cadeia
  foreach j in array array['[1, 2, 3]'::jsonb, '[3, 2, 1]', '[2, 3, 1]'] loop
    perform teste.zera();
    perform teste.carrega((select jsonb_agg(teste.linha(1, jsonb_build_object('link', 'https://exemplo.com/' || n, 'inicio', '2027-0' || n || '-10', 'fim', null)) order by n) from generate_series(1, 3) n));
    a := (select jsonb_agg(teste.linha(1, jsonb_build_object('link', 'https://exemplo.com/' || o.n, 'inicio', '2027-0' || o.n::int + 1 || '-10', 'fim', null)) order by o.i) from jsonb_array_elements_text(j) with ordinality o(n, i));
    s := teste.carrega(a);
    f := f || teste.v(teste.conta(s) = 'atualizado 3' and teste.campo('Evento 1', 'inicio') = '2027-02-10|2027-03-10|2027-04-10', 'a cadeia ' || j::text || ': ' || s);
    f := f || teste.v(teste.conta(teste.carrega(a)) = 'igual 3', 'a cadeia de novo');
  end loop;
  -- o novo fica na data que o antigo deixa, venha antes ou depois dele
  a := teste.linha(1, '{"link": "https://exemplo.com/b"}'); b := teste.linha(1, '{"inicio": "2027-08-01", "fim": "2027-08-02"}');
  foreach j in array array[jsonb_build_array(a, b), jsonb_build_array(b, a)] loop
    perform teste.zera();
    perform teste.carrega(jsonb_build_array(teste.linha(1)));
    s := teste.carrega(j);
    f := f || teste.v(teste.conta(s) = 'atualizado 1, novo 1' and teste.campo('Evento 1', 'inicio') = '2027-08-01|2027-04-10' and teste.campo('Evento 1', 'link') = 'https://exemplo.com/1|https://exemplo.com/b', 'o novo na data do antigo: ' || s);
  end loop;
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
  f := f || teste.v(teste.carrega('{"nome": "x"}') = '22P02' and teste.carrega(null) = '22P02', 'aceitou o que não é lista');
  perform teste.anota('e1', f);
end $c$;

select 'ENSAIO eventos_2: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
