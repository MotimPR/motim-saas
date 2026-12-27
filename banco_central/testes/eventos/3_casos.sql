-- Casos de uma sessão da saas_eventos_3 (MOT-587), sobre a saas_eventos_1. Quem roda é o ensaio_3.py, depois do preparo do 1_casos.sql.
-- Cada caso começa com as tabelas vazias e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS.

create or replace function teste.zera() returns void language plpgsql as $$
begin
  perform teste.dono();
  delete from eventos.contas_cargas;
  delete from eventos.contas_mudancas;
  delete from eventos.contas;
  delete from clipping.materias;
  delete from eventos.porta_vozes_mudancas;
  delete from clipping.porta_vozes;
  delete from clipping.clientes;
end $$;
update auth.identities i set identity_data = i.identity_data || '{"full_name": "Ana  Exemplo"}' from auth.users u where u.id = i.user_id and u.email = 'ana@motim.cc';

-- Uma linha do arquivo, completa, com o que o caso trocar no perfil e na linha. Nulo em p_perfil tira o campo.
create function teste.linha(p_n int, p_perfil jsonb default '{}', p_troca jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('marca', 'conta-' || p_n, 'nome', 'Conta ' || p_n, 'perfil', jsonb_strip_nulls('{"setores": ["Tecnologia e software"],
    "setor_na_ficha": "SaaS de gestão", "setores_de_quem_compra": ["Saúde", "Educação"], "cidades": ["Recife/PE", "São Paulo/SP"], "concorrentes": ["Rival A", "Rival B"],
    "escopo": "Assessoria de imprensa. Não cobre eventos", "renovacao": "2027-05-10", "quem_atende": "Pessoa A"}' || p_perfil)) || p_troca;
$$;
create function teste.carrega(p_contas jsonb, p_gravar boolean default true, p_quem text default 'service_role') returns text language sql as $$
  select teste.faz(p_quem, format('select eventos.carregar_contas(%L, %L)', case jsonb_typeof(p_contas) when 'object' then jsonb_build_array(p_contas) else p_contas end, p_gravar));
$$;
-- O que a rota disse de cada linha: "nova", "atualizada mudaram escopo mantidos cidades", "com_erro contas_setores", separados por vírgula
create function teste.disse(p_saida text) returns text language sql as $$
  select case when p_saida ~ '^\{' then (select string_agg(concat_ws(' ', c.j ->> 'em', c.j ->> 'erro',
      'mudaram ' || nullif((select string_agg(x, '+') from jsonb_array_elements_text(c.j -> 'mudaram') x), ''),
      'mantidos ' || nullif((select string_agg(x, '+') from jsonb_array_elements_text(c.j -> 'mantidos') x), '')), ', ' order by c.n)
    from jsonb_array_elements(p_saida::jsonb -> 'contas') with ordinality c(j, n)) else p_saida end;
$$;
create function teste.perfil(p_n int) returns jsonb language sql as $$
  select to_jsonb(c) - '{marca,conferido_em,conferido_por,conferido_por_nome}'::text[] from eventos.contas c where c.marca = 'conta-' || p_n;
$$;
create function teste.versao(p_n int) returns bigint language sql as $$ select max(m.id) from eventos.contas_mudancas m where m.marca = 'conta-' || p_n; $$;
-- Confere ou corrige como quem acabou de abrir a conta. Devolve "ok" no lugar da versão nova.
create function teste.confere(p_n int, p_quem text default 'ana@motim.cc', p_versao bigint default null) returns text language sql as $$
  select regexp_replace(teste.faz(p_quem, format('select %L || eventos.conferir_conta(%L, %L)', 'ok ', 'conta-' || p_n, coalesce(p_versao, teste.versao(p_n)))), '^ok .*', 'ok');
$$;
create function teste.muda(p_n int, p_dados jsonb, p_quem text default 'ana@motim.cc', p_versao bigint default null) returns text language sql as $$
  select regexp_replace(teste.faz(p_quem, format('select %L || eventos.corrigir_conta(%L, %L, %L)', 'ok ', 'conta-' || p_n, coalesce(p_versao, teste.versao(p_n)), p_dados)), '^ok .*', 'ok');
$$;
create function teste.conferida(p_n int) returns text language sql as $$ select coalesce(c.conferido_por_nome, 'ninguém') from eventos.contas c where c.marca = 'conta-' || p_n; $$;
-- Tudo o que está gravado, para saber se uma chamada mudou alguma coisa
create function teste.foto() returns text language sql as $$
  select md5(string_agg(x, '|' order by x)) from (select c::text from eventos.contas c union all select m::text from eventos.contas_mudancas m union all select g::text from eventos.contas_cargas g
    union all select k::text from clipping.clientes k union all select m::text from clipping.materias m union all select p::text from clipping.porta_vozes p) t(x);
$$;

-- a1: a migração não traz conta; ninguém tem privilégio em tabela nem em sequência; RLS ligada e forçada, sem nenhuma regra
do $c$ declare f text := ''; n int; begin
  f := f || teste.v(not exists (select 1 from eventos.contas) and not exists (select 1 from eventos.contas_mudancas) and not exists (select 1 from eventos.contas_cargas), 'a base não nasceu vazia');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f') and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel), unnest(array['USAGE', 'SELECT', 'UPDATE']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'S' and has_sequence_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de sequência sobrando');
  select count(*) into n from pg_class c where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'r' and c.relrowsecurity and c.relforcerowsecurity;
  f := f || teste.v(n = 6, n || ' de 6 tabelas com RLS ligada e forçada');
  f := f || teste.v(not exists (select 1 from pg_policies where schemaname = 'eventos'), 'há regra de RLS');
  perform teste.anota('a1', f);
end $c$;

-- a2: lista fechada de quem executa o quê; search_path fixo; só a rota é security definer; as sete rotas dos eventos seguem como estavam
do $c$ declare f text := ''; n int; s text; begin
  select string_agg(p.proname, ',' order by p.proname) into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || teste.v(s = 'acompanhar_evento,conferir_conta,corrigir_conta,corrigir_evento,corrigir_porta_voz,excluir_evento,incluir_evento,listar_contas,listar_eventos,listar_mudancas,listar_mudancas_da_conta,restaurar_evento', 'a conta logada executa: ' || s);
  select string_agg(p.proname, ',' order by p.proname) into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('service_role', p.oid, 'execute');
  f := f || teste.v(s = 'carregar_contas', 'a service_role executa: ' || coalesce(s, 'nada'));
  select count(*) into n from pg_proc p, unnest(array['public', 'anon']) r(papel) where p.pronamespace = 'eventos'::regnamespace and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public ou anon');
  select string_agg(p.proname, ',') into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace
     and (not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false)
          or p.prosecdef <> (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('service_role', p.oid, 'execute')));
  f := f || teste.v(s is null, 'sem o search_path fixo, rota sem security definer ou peça interna com ele: ' || s);
  f := f || teste.v((select 'statement_timeout=45s' = any (p.proconfig) from pg_proc p where p.oid = 'eventos.carregar_contas(jsonb, boolean)'::regprocedure), 'a carga ficou sem o limite de tempo dela');
  f := f || teste.v(has_schema_privilege('service_role', 'eventos', 'USAGE') and not has_schema_privilege('service_role', 'eventos', 'CREATE'), 'a service_role não entra, ou cria, no esquema');
  f := f || teste.v(not (has_schema_privilege('anon', 'eventos', 'USAGE') or has_schema_privilege('public', 'eventos', 'USAGE')), 'anon ou public entra no esquema');
  perform teste.anota('a2', f);
end $c$;

-- a3: as rotas recusam quem não é membro, a carga recusa a conta logada, e o membro lê
do $c$ declare f text := ''; q text; s text; p text; begin perform teste.zera();
  perform teste.carrega(teste.linha(1));
  p := teste.faz('ana@motim.cc', $q$select clipping.incluir_porta_voz('conta-1', 'Porta-voz A', 'CEO')$q$);
  foreach q in array array['fora@exemplo.com', 'bloqueada@motim.cc', 'anon', 'service_role'] loop
    foreach s in array array['select count(*) from eventos.listar_contas()', $q$select count(*) from eventos.listar_mudancas_da_conta('conta-1')$q$,
        format('select eventos.conferir_conta(%L, %s)', 'conta-1', teste.versao(1)), format('select eventos.corrigir_conta(%L, %s, %L)', 'conta-1', teste.versao(1), '{"escopo": "X"}'),
        format('select eventos.corrigir_porta_voz(%s, %L, null, true)', p, 'X')] loop
      f := f || teste.v(teste.faz(q, s) = '42501', q || ' passou em: ' || s);
    end loop;
  end loop;
  f := f || teste.v(teste.carrega('[]', true, 'ana@motim.cc') = '42501' and teste.carrega('[]', true, 'anon') = '42501', 'a conta logada ou o anon carrega');
  f := f || teste.v(teste.faz('bia@motim.cc', $q$select nome || ' ' || versao from eventos.listar_contas()$q$) = 'Conta 1 ' || teste.versao(1), 'o membro não lê a conta com a versão');
  -- a do porta-voz chama a do clipping, que também recusa: aqui se confere que ela não depende disso
  select string_agg(p.proname, ',') into s from pg_proc p where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')
     and p.prosrc not like '%perform eventos.exigir_membro();%';
  f := f || teste.v(s is null, 'rota que não confere o acesso ela mesma: ' || s);
  perform teste.anota('a3', f);
end $c$;

-- a4: os 16 setores são os 16 segmentos da base de eventos
select teste.anota('a4', teste.v((select array_agg(m[1] order by m[1]) from regexp_matches(pg_get_constraintdef((select oid from pg_constraint where conname = 'eventos_segmento')), '''([^'']+)''::text', 'g') m)
  = (select array_agg(x order by x) from unnest(eventos.segmentos()) x) and cardinality(eventos.segmentos()) = 16, 'a lista não é a da base de eventos'));

-- b1 (AC1): a conta nova passa a existir, com cada campo no seu lugar, sem ninguém ter conferido, e a carga fica registrada
do $c$ declare f text := ''; s text; r eventos.contas_cargas; begin perform teste.zera();
  s := teste.carrega(teste.linha(1));
  f := f || teste.v(s::jsonb = '{"gravado": true, "contas": [{"em": "nova", "linha": 1, "conferida": false, "ja_no_saas": false, "nao_encontrados": [], "mudaram": [], "mantidos": []}]}', 'a rota disse: ' || s);
  f := f || teste.v((select k.nome from clipping.clientes k where k.marca = 'conta-1') = 'Conta 1', 'o cliente não foi criado');
  f := f || teste.v(teste.perfil(1) = '{"setores": ["Tecnologia e software"], "setor_na_ficha": "SaaS de gestão", "setores_de_quem_compra": ["Educação", "Saúde"], "cidades": ["Recife/PE", "São Paulo/SP"],
    "concorrentes": ["Rival A", "Rival B"], "escopo": "Assessoria de imprensa. Não cobre eventos", "renovacao": "2027-05-10", "quem_atende": "Pessoa A"}', 'gravou: ' || teste.perfil(1)::text);
  f := f || teste.v(teste.conferida(1) = 'ninguém', 'nasceu conferida');
  select * into r from eventos.contas_cargas;
  f := f || teste.v(r.marca = 'conta-1' and r.resultado = 'nova' and cardinality(r.preenchidos) = 7 and r.nao_encontrados = '{}' and r.mantidos = '{}', 'a carga registrou: ' || r::text);
  s := teste.faz('ana@motim.cc', $q$select concat_ws('|', l.setores, l.setores_de_quem_compra, l.cidades, l.concorrentes, l.setor_na_ficha, l.escopo, l.renovacao, l.quem_atende, l.conferido_por_nome) from eventos.listar_contas() l$q$);
  f := f || teste.v(s = '{"Tecnologia e software"}|{Educação,Saúde}|{Recife/PE,"São Paulo/SP"}|{"Rival A","Rival B"}|SaaS de gestão|Assessoria de imprensa. Não cobre eventos|2027-05-10|Pessoa A', 'a lista: ' || s);
  perform teste.anota('b1', f);
end $c$;

-- b2 (AC2): só entra setor da lista, o texto da ficha fica como veio, e ficha sem segmento reconhecido entra sem setor
do $c$ declare f text := ''; s text; begin perform teste.zera();
  s := teste.disse(teste.carrega(teste.linha(1, '{"setores": ["SaaS"]}')));
  f := f || teste.v(s = 'com_erro contas_setores', 'setor fora da lista: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{"setores_de_quem_compra": ["Saúde", "Hospitais"]}')));
  f := f || teste.v(s = 'com_erro contas_setores_de_quem_compra', 'setor de quem compra fora da lista: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{"setores": null, "setor_na_ficha": "Outra coisa"}')));
  f := f || teste.v(s = 'nova' and teste.perfil(1) ->> 'setores' is null and teste.perfil(1) ->> 'setor_na_ficha' = 'Outra coisa', 'sem segmento: ' || s);
  perform teste.anota('b2', f);
end $c$;

-- b3 (AC3): o que a ficha não traz fica nulo e é dito, e a conta entra; "nenhum" setor de quem compra não é "não encontrado"
do $c$ declare f text := ''; s text; begin perform teste.zera();
  s := teste.carrega(teste.linha(1, '{"concorrentes": null, "renovacao": null}'));
  f := f || teste.v(teste.disse(s) = 'nova' and s::jsonb #> '{contas,0,nao_encontrados}' = '["concorrentes", "renovacao"]', 'a rota disse: ' || s);
  f := f || teste.v((teste.perfil(1) ->> 'concorrentes') is null and (teste.perfil(1) ->> 'renovacao') is null, 'o vazio não ficou nulo');
  f := f || teste.v((select g.nao_encontrados = '{concorrentes,renovacao}' and cardinality(g.preenchidos) = 5 from eventos.contas_cargas g), 'a carga não registrou o que faltou');
  s := teste.carrega(teste.linha(2, '{"setores_de_quem_compra": []}'));
  f := f || teste.v(s::jsonb #> '{contas,0,nao_encontrados}' = '[]' and teste.perfil(2) -> 'setores_de_quem_compra' = '[]', 'nenhum virou não encontrado: ' || s);
  s := teste.carrega('{"marca": "conta-3", "nome": "Conta 3", "perfil": {"setores": [], "cidades": [" "], "escopo": "  "}}');
  f := f || teste.v(jsonb_array_length(s::jsonb #> '{contas,0,nao_encontrados}') = 7 and jsonb_strip_nulls(teste.perfil(3)) = '{}', 'vazio escrito não virou nulo: ' || s);
  s := teste.carrega(teste.linha(4, '{"setores_de_quem_compra": ["", " "]}'));
  f := f || teste.v(s::jsonb #> '{contas,0,nao_encontrados}' = '["setores_de_quem_compra"]' and teste.perfil(4) -> 'setores_de_quem_compra' = 'null', 'item vazio virou "nenhum": ' || s);
  perform teste.anota('b3', f);
end $c$;

-- b4 (AC4): a conta que o clipping já usa ganha o perfil, e nada dela no clipping muda; marca e nome trocados são recusados
do $c$ declare f text := ''; s text; m text; k text; begin perform teste.zera();
  insert into clipping.clientes (marca, nome) values ('conta-1', 'CONTA 1'), ('outra', 'Conta 2');
  m := teste.faz('ana@motim.cc', $q$select clipping.incluir_materia('conta-1', 'Veículo A', 'https://exemplo.com/a', 'Título A', '2026-12-01', 'materia')$q$);
  select string_agg(x::text, '|') into k from (select c::text from clipping.clientes c union all select t::text from clipping.materias t order by 1) x;
  s := teste.carrega(teste.linha(1));
  f := f || teste.v(m ~ '^\d{1,4}$' and s::jsonb #> '{contas,0,ja_no_saas}' = 'true' and teste.disse(s) = 'nova', 'a rota disse: ' || s || ' ' || m);
  f := f || teste.v(k = (select string_agg(x::text, '|') from (select c::text from clipping.clientes c union all select t::text from clipping.materias t order by 1) x), 'a carga mudou o clipping');
  f := f || teste.v(teste.perfil(1) ->> 'escopo' is not null, 'a conta ficou sem perfil');
  s := teste.disse(teste.carrega(teste.linha(2)));
  f := f || teste.v(s = 'com_erro nome_com_outra_marca', 'o mesmo cliente entrou com outra marca: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{}', '{"nome": "Outra Empresa"}')));
  f := f || teste.v(s = 'com_erro marca_com_outro_nome', 'o perfil foi para outro cliente: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{}', '{"nome": null}')));
  f := f || teste.v(s = 'com_erro marca_com_outro_nome', 'linha sem nome passou: ' || s);
  s := teste.disse(teste.carrega(teste.linha(3, '{}', '{"marca": "Conta 3"}')));
  f := f || teste.v(s = 'com_erro clientes_marca', 'marca fora do formato: ' || s);
  perform teste.anota('b4', f);
end $c$;

-- b5 (AC5): a segunda carga igual não muda nada; o rascunho recebe o que mudou no arquivo; o que falta no arquivo não apaga
do $c$ declare f text := ''; s text; a text; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2)));
  a := teste.foto();
  s := teste.disse(teste.carrega(jsonb_build_array(teste.linha(1, '{"setores_de_quem_compra": ["Educação", "Saúde", "saúde"]}'), teste.linha(2))));
  f := f || teste.v(s = 'igual, igual' and teste.foto() = a, 'a segunda carga: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{"setores": [], "setores_de_quem_compra": [""], "cidades": null, "concorrentes": ["", " "], "escopo": " ", "renovacao": null, "quem_atende": ""}')));
  f := f || teste.v(s = 'igual' and teste.foto() = a, 'o vazio apagou: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{"escopo": "Cobre eventos", "setores": ["IA e dados"], "quem_atende": "Pessoa B"}')));
  f := f || teste.v(s = 'atualizada mudaram escopo+quem_atende+setores' and teste.perfil(1) @> '{"escopo": "Cobre eventos", "setores": ["IA e dados"], "quem_atende": "Pessoa B", "cidades": ["Recife/PE", "São Paulo/SP"]}'
                    and teste.conferida(1) = 'ninguém', 'o rascunho: ' || s);
  f := f || teste.v((select string_agg(g.resultado, ',' order by g.id) from eventos.contas_cargas g) = 'nova,nova,atualizada', 'a carga registrou a conta que não mudou');
  perform teste.anota('b5', f);
end $c$;

-- b6 (AC5): conferido ou corrigido por uma pessoa, o perfil fica inteiro como ela deixou, e a rota diz o que o arquivo traz de outro
do $c$ declare f text := ''; s text; p jsonb; novo jsonb := '{"escopo": "Do arquivo", "setores": ["IA e dados"], "concorrentes": ["Rival C"], "setor_na_ficha": "Outro texto"}'; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, '{"concorrentes": null}'), teste.linha(2, '{"concorrentes": null}')));
  s := teste.muda(1, '{"escopo": "Da pessoa"}') || teste.confere(2);
  p := jsonb_build_array(teste.perfil(1), teste.perfil(2));
  s := s || ' ' || teste.disse(teste.carrega(jsonb_build_array(teste.linha(1, novo), teste.linha(2, novo))));
  f := f || teste.v(s = 'okok mantida mantidos concorrentes+escopo+setor_na_ficha+setores, mantida mantidos concorrentes+escopo+setor_na_ficha+setores', 'a rota disse: ' || s);
  f := f || teste.v(jsonb_build_array(teste.perfil(1), teste.perfil(2)) = p and teste.conferida(1) = 'Ana Exemplo', 'a carga mexeu no conferido');
  perform teste.anota('b6', f);
end $c$;

-- b7 (AC6): a conta com saída não entra, o motivo fica registrado uma vez só, e a que já estava no SaaS continua como estava, com aviso
do $c$ declare f text := ''; s text; p jsonb; a text; begin perform teste.zera();
  s := teste.carrega(teste.linha(1, '{}', '{"saida": " Fim previsto  em janeiro "}'));
  f := f || teste.v(teste.disse(s) = 'fora' and s::jsonb #> '{contas,0,ja_no_saas}' = 'false', 'a rota disse: ' || s);
  f := f || teste.v(not exists (select 1 from eventos.contas) and not exists (select 1 from clipping.clientes), 'a conta entrou');
  f := f || teste.v((select g.motivo = 'Fim previsto em janeiro' and g.resultado = 'fora' and g.marca = 'conta-1' from eventos.contas_cargas g), 'o motivo não ficou registrado');
  a := teste.foto();
  s := teste.disse(teste.carrega(teste.linha(1, '{}', '{"saida": "Fim previsto em janeiro"}')));
  f := f || teste.v(s = 'fora' and teste.foto() = a, 'a mesma saída entrou outra vez: ' || s);
  perform teste.carrega(teste.linha(1, '{}', '{"saida": "Encerrou antes"}'));
  f := f || teste.v((select string_agg(g.motivo, ', ' order by g.id) from eventos.contas_cargas g) = 'Fim previsto em janeiro, Encerrou antes', 'o motivo novo não ficou registrado');
  perform teste.carrega(teste.linha(2));
  p := teste.perfil(2);
  s := teste.carrega(teste.linha(2, '{"escopo": "X"}', '{"saida": "Encerrou", "nome": "Nome novo"}'));
  f := f || teste.v(teste.disse(s) = 'fora' and s::jsonb #> '{contas,0,ja_no_saas}' = 'true' and teste.perfil(2) = p, 'a que já estava: ' || s);
  insert into clipping.clientes (marca, nome) values ('outra', 'CONTA 4');
  s := teste.carrega(teste.linha(4, '{}', '{"saida": "Encerrou"}'));
  f := f || teste.v(teste.disse(s) = 'fora' and s::jsonb #> '{contas,0,ja_no_saas}' = 'true', 'a que está no SaaS com outra marca: ' || s);
  s := teste.disse(teste.carrega(teste.linha(3, '{}', '{"saida": "Encerrou", "marca": "Conta 3"}')));
  f := f || teste.v(s = 'com_erro contas_cargas_marca', 'saída com a marca fora do formato: ' || s);
  s := teste.disse(teste.carrega(teste.linha(3, '{}', '{"saida": ""}')));
  f := f || teste.v(s = 'com_erro 22P02', 'saída sem motivo: ' || s);
  perform teste.anota('b7', f);
end $c$;

-- b8 (AC7): quem atende vem da lista, ou fica não informado; a carga troca enquanto ninguém mexeu, mesmo no perfil conferido
do $c$ declare f text := ''; s text; begin perform teste.zera();
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"quem_atende": null}')));
  f := f || teste.v(teste.perfil(1) ->> 'quem_atende' = 'Pessoa A' and teste.perfil(2) ->> 'quem_atende' is null and s::jsonb #> '{contas,1,nao_encontrados}' = '["quem_atende"]', 'a primeira carga: ' || s);
  perform teste.muda(2, '{"quem_atende": "Pessoa D"}');
  perform teste.muda(2, '{"quem_atende": null}');
  perform teste.confere(1);
  s := teste.disse(teste.carrega(teste.linha(1, '{"quem_atende": "Pessoa B"}')));
  f := f || teste.v(s = 'atualizada mudaram quem_atende' and teste.conferida(1) = 'Ana Exemplo', 'troca na lista, perfil conferido: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{"quem_atende": "Pessoa E"}')));
  f := f || teste.v(s = 'atualizada mudaram quem_atende', 'a troca feita pela carga não prende a seguinte: ' || s);
  perform teste.muda(1, '{"quem_atende": "Pessoa C"}');
  s := teste.disse(teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"escopo": "Novo"}'))));
  f := f || teste.v(s = 'mantida mantidos quem_atende, atualizada mudaram escopo mantidos quem_atende', 'depois da pessoa: ' || s);
  f := f || teste.v(teste.perfil(1) ->> 'quem_atende' = 'Pessoa C' and teste.perfil(2) ->> 'quem_atende' is null, 'a carga passou por cima da pessoa');
  f := f || teste.v((select g.mantidos = '{quem_atende}' from eventos.contas_cargas g order by g.id desc limit 1), 'a carga não registrou o que ficou');
  perform teste.anota('b8', f);
end $c$;

-- b9: simular não grava; uma linha com erro, e nada fica; conta repetida e linha fora do formato são erro
do $c$ declare f text := ''; s text; a text; begin perform teste.zera();
  a := coalesce(teste.foto(), 'vazia');
  s := teste.carrega(teste.linha(1), false);
  f := f || teste.v(s::jsonb -> 'gravado' = 'false' and teste.disse(s) = 'nova' and coalesce(teste.foto(), 'vazia') = a, 'a simulação: ' || s);
  s := teste.carrega(teste.linha(1), null);
  f := f || teste.v(s::jsonb -> 'gravado' = 'false' and coalesce(teste.foto(), 'vazia') = a, 'p_gravar nulo: ' || s);
  s := teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"renovacao": "10/05/2027"}'), teste.linha(1), teste.linha(3)));
  f := f || teste.v(teste.disse(s) = 'nova, com_erro 22007, com_erro conta_repetida, nova' and s::jsonb -> 'gravado' = 'false' and s::jsonb #> '{contas,2,linha}' = '3' and coalesce(teste.foto(), 'vazia') = a, 'com erro: ' || s);
  s := teste.disse(teste.carrega('[7, {"marca": "conta-1", "nome": "Conta 1"}, {"nome": "Conta 1", "perfil": {}}, {"marca": "conta-1", "nome": "Conta 1", "perfil": {"cor": "azul"}}]'));
  f := f || teste.v(s = 'com_erro 22P02, com_erro 22P02, com_erro 23502, com_erro conta_repetida', 'linha fora do formato: ' || s);
  s := teste.disse(teste.carrega(teste.linha(1, '{}', '{"Saida": "Encerrou"}')));
  f := f || teste.v(s = 'com_erro 22P02', 'chave desconhecida na linha: ' || s);
  s := teste.carrega('"x"');
  f := f || teste.v(s = '22P02', 'sem lista: ' || s);
  perform teste.anota('b9', f);
end $c$;

-- c1: o texto entra limpo, as listas sem repetido, os setores em ordem, e a tabela recusa o resto mesmo por fora das rotas
do $c$ declare f text := ''; s text; x text; begin perform teste.zera();
  perform teste.carrega(teste.linha(1));
  s := teste.muda(1, '{"setores": ["Saúde", "IA e dados", "Saúde"], "cidades": [" Natal/RN ", "natal/rn", "Olinda/PE"], "concorrentes": ["Rival  B", "Rival A", "rival b"], "escopo": " Uma\nlinha "}');
  f := f || teste.v(s = 'ok' and teste.perfil(1) @> '{"setores": ["IA e dados", "Saúde"], "cidades": ["Natal/RN", "Olinda/PE"], "concorrentes": ["Rival B", "Rival A"], "escopo": "Uma linha"}', s || ' gravou: ' || teste.perfil(1)::text);
  f := f || teste.v(teste.perfil(1) -> 'concorrentes' = '["Rival B", "Rival A"]' and teste.perfil(1) -> 'setores' = '["IA e dados", "Saúde"]', 'as listas fora de ordem: ' || teste.perfil(1)::text);
  s := teste.muda(1, '{"setores_de_quem_compra": []}') || ' ' || (teste.perfil(1) -> 'setores_de_quem_compra') || ' ' || teste.muda(1, '{"setores_de_quem_compra": [" "]}') || ' ' || (teste.perfil(1) -> 'setores_de_quem_compra');
  f := f || teste.v(s = 'ok [] ok null', 'nenhum e vazio na correção: ' || s);
  foreach x in array array['cidades = ''{Natal}''', 'cidades = ''{Natal/XX}''', 'cidades = ''{"Natal /RN"}''', 'cidades = ''{/RN}''', 'cidades = ''{}''', 'cidades = array[null]', 'setores = ''{}''', 'setores = array[null]', 'setores = ''{SaaS}''',
      'concorrentes = ''{""}''', 'concorrentes = ''{" A"}''', 'concorrentes = array[repeat(''a'', 121)]', 'concorrentes = array_fill(''A''::text, array[51])', 'escopo = ''''', 'escopo = '' a''', 'escopo = repeat(''a'', 1001)',
      'quem_atende = repeat(''a'', 121)', 'quem_atende = ''a ''', 'setor_na_ficha = '' a''', 'renovacao = ''2207-01-01''', 'renovacao = ''infinity''', 'setores = null', 'conferido_por = null'] loop
    s := teste.faz('postgres', 'update eventos.contas set ' || x);
    f := f || teste.v(s = '23514', x || ' deu ' || coalesce(s, 'certo'));
  end loop;
  perform teste.anota('c1', f);
end $c$;

-- c2: p_dados fora do formato é recusado, e nada fica
do $c$ declare f text := ''; s text; x text; a text; begin perform teste.zera();
  perform teste.carrega(teste.linha(1));
  a := teste.foto();
  foreach x in array array['{}|22P02', '[]|22P02', 'null|22P02', '{"cor": "azul"}|22P02', '{"setor_na_ficha": "X"}|22P02', '{"marca": "motim"}|22P02', '{"conferido_por_nome": "X"}|22P02', '{"escopo": ["X"]}|22P02', '{"escopo": 7}|22P02',
      '{"cidades": "Natal/RN"}|22P02', '{"cidades": [7]}|22P02', '{"cidades": [null]}|22P02', '{"renovacao": "10/05/2027"}|22007', '{"renovacao": "2027-02-30"}|22008', '{"renovacao": "2227-02-03"}|23514', '{"cidades": ["Natal"]}|23514', '{"setores": ["SaaS"]}|23514'] loop
    s := teste.muda(1, split_part(x, '|', 1)::jsonb);
    f := f || teste.v(s = split_part(x, '|', 2) and teste.foto() = a, x || ' deu ' || s);
  end loop;
  perform teste.anota('c2', f);
end $c$;

-- d1 (MOT-588, AC2): confirmar põe o nome e a data de quem confirmou e não muda o resto; sem setor não dá
do $c$ declare f text := ''; s text; p jsonb; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"setores": null}')));
  p := teste.perfil(1);
  s := teste.confere(1);
  f := f || teste.v(s = 'ok' and teste.conferida(1) = 'Ana Exemplo' and teste.perfil(1) = p, 'confirmou: ' || s || ' ' || teste.conferida(1));
  f := f || teste.v((select c.conferido_em = now() and c.conferido_por = '00000000-0000-4000-8000-000000000001' from eventos.contas c where c.marca = 'conta-1'), 'sem a data ou o id de quem confirmou');
  s := teste.confere(1, 'bia@motim.cc');
  f := f || teste.v(s = 'ok' and teste.conferida(1) = 'bia@motim.cc', 'quem não tem nome no Google fica com o e-mail: ' || teste.conferida(1));
  s := teste.confere(2);
  f := f || teste.v(s = '23514' and teste.conferida(2) = 'ninguém', 'confirmou sem setor: ' || s);
  p := to_jsonb(teste.versao(2));
  begin
    perform teste.sou('ana@motim.cc');
    perform eventos.conferir_conta('conta-2', (p #>> '{}')::bigint);
  exception when others then s := sqlerrm;
  end;
  perform teste.dono();
  f := f || teste.v(s = 'eventos: a conta precisa de pelo menos um setor', 'a recusa sem setor não diz o motivo: ' || s);
  s := teste.faz('ana@motim.cc', $q$select eventos.conferir_conta('conta-9', 1)$q$);
  f := f || teste.v(s = 'P0002', 'conta inexistente: ' || s);
  perform teste.anota('d1', f);
end $c$;

-- d2 (MOT-588, AC3, AC4 e AC5): corrigir muda só o que veio e confere; quem atende anda à parte; sem setor não grava
do $c$ declare f text := ''; s text; p jsonb; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2, '{"setores": null, "quem_atende": null}')));
  p := teste.perfil(1);
  s := teste.muda(1, '{"quem_atende": "Pessoa B"}');
  f := f || teste.v(s = 'ok' and teste.conferida(1) = 'ninguém' and teste.perfil(1) = p || '{"quem_atende": "Pessoa B"}', 'trocar quem atende: ' || s || ' ' || teste.conferida(1));
  s := teste.muda(1, '{"setores_de_quem_compra": ["Agro e alimentos"], "concorrentes": null}');
  f := f || teste.v(s = 'ok' and teste.conferida(1) = 'Ana Exemplo' and teste.perfil(1) = p || '{"quem_atende": "Pessoa B", "setores_de_quem_compra": ["Agro e alimentos"], "concorrentes": null}', 'corrigir: ' || s || teste.perfil(1)::text);
  s := teste.muda(1, '{"quem_atende": "Pessoa C"}', 'bia@motim.cc');
  f := f || teste.v(s = 'ok' and teste.conferida(1) = 'Ana Exemplo', 'trocar quem atende mudou quem conferiu: ' || teste.conferida(1));
  p := teste.perfil(1);
  s := teste.muda(1, '{"setores": [], "escopo": "Novo"}') || teste.muda(1, '{"setores": null}');
  f := f || teste.v(s = '2351423514' and teste.perfil(1) = p, 'ficou sem setor: ' || s);
  s := teste.muda(2, '{"escopo": "Novo"}') || ' ' || teste.muda(2, '{"quem_atende": "Ana Exemplo"}') || ' ' || teste.muda(2, '{"setores": ["Saúde"]}');
  f := f || teste.v(s = '23514 ok ok' and teste.perfil(2) @> '{"quem_atende": "Ana Exemplo", "setores": ["Saúde"]}', 'conta que veio sem setor: ' || s);
  perform teste.anota('d2', f);
end $c$;

-- d3 (MOT-588, AC6): quem abriu antes de outra gravação é recusado, em qualquer campo, e lê o que mudou; vale também para a carga
do $c$ declare f text := ''; s text; v bigint; p jsonb; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2)));
  v := teste.versao(1);
  perform teste.muda(1, '{"escopo": "Da Bia", "renovacao": null}', 'bia@motim.cc', v);
  p := teste.perfil(1);
  s := teste.muda(1, '{"escopo": "Da Ana"}', p_versao => v) || ' ' || teste.muda(1, '{"cidades": ["Natal/RN"]}', p_versao => v) || ' ' || teste.muda(1, '{"quem_atende": "Ana"}', p_versao => v) || ' ' || teste.confere(1, p_versao => v);
  f := f || teste.v(s = 'PT409 PT409 PT409 PT409' and teste.perfil(1) = p and teste.conferida(1) = 'bia@motim.cc', 'gravou por cima: ' || s);
  s := teste.faz('ana@motim.cc', format('select string_agg(coalesce(m.por_email, ''carga'') || (m.campos - %L::text[])::text, %L) from eventos.listar_mudancas_da_conta(%L, %s) m', '{conferido_em,conferido_por,conferido_por_nome}', '|', 'conta-1', v));
  f := f || teste.v(s = 'bia@motim.cc{"escopo": {"de": "Assessoria de imprensa. Não cobre eventos", "para": "Da Bia"}, "renovacao": {"de": "2027-05-10", "para": null}}', 'o que mudou: ' || s);
  s := teste.muda(1, '{"escopo": "Da Ana"}');
  f := f || teste.v(s = 'ok' and teste.perfil(1) ->> 'escopo' = 'Da Ana', 'com a versão nova: ' || s);
  v := teste.versao(2);
  perform teste.carrega(teste.linha(2, '{"escopo": "Da carga"}'));
  s := teste.confere(2, p_versao => v) || ' ' || teste.faz('ana@motim.cc', $q$select eventos.corrigir_conta('conta-2', null, '{"escopo": "X"}')$q$);
  f := f || teste.v(s = 'PT409 PT409', 'confirmou o que não leu: ' || s);
  s := teste.faz('ana@motim.cc', $q$select eventos.corrigir_conta('conta-9', 1, '{"escopo": "X"}')$q$);
  f := f || teste.v(s = 'P0002', 'conta inexistente: ' || s);
  perform teste.anota('d3', f);
end $c$;

-- d4: a história diz quem, o antes e o depois, só do que mudou; a da carga não tem nome; a rota não mistura as contas e devolve a versão nova
do $c$ declare f text := ''; s text; v bigint; begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1), teste.linha(2)));
  v := teste.versao(1);
  s := teste.faz('ana@motim.cc', format('select eventos.corrigir_conta(%L, %s, %L)', 'conta-1', v, '{"quem_atende": "Pessoa B"}'));
  f := f || teste.v(s = teste.versao(1)::text and s::bigint > v, 'a versão devolvida: ' || s);
  s := teste.muda(1, '{"quem_atende": "Pessoa B"}');
  perform teste.muda(2, '{"quem_atende": "Pessoa Z"}');
  s := s || ' ' || teste.faz('bia@motim.cc', $q$select string_agg(concat_ws(' ', m.tipo, m.campos, m.por_email), '|' order by m.id) from eventos.listar_mudancas_da_conta('conta-1', null) m$q$);
  f := f || teste.v(s = 'ok inclusao {}|mudanca {"quem_atende": {"de": "Pessoa A", "para": "Pessoa B"}} ana@motim.cc', 'a história: ' || s);
  perform teste.anota('d4', f);
end $c$;

-- e1 (MOT-589): a correção do porta-voz segue as regras do clipping e ganha história; apagada a pessoa, a história sai junto
do $c$ declare f text := ''; s text; a text; b text; h text := $q$select string_agg(m.porta_voz_id || ' ' || m.campos || ' ' || m.por_email, '|' order by m.id) from eventos.porta_vozes_mudancas m$q$; begin perform teste.zera();
  perform teste.carrega(teste.linha(1));
  a := teste.faz('ana@motim.cc', $q$select clipping.incluir_porta_voz('conta-1', 'Porta-voz A', 'CEO')$q$);
  b := teste.faz('ana@motim.cc', $q$select clipping.incluir_porta_voz('conta-1', 'Porta-voz B', null)$q$);
  s := teste.faz('bia@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, %L, false)', a, 'Porta-voz A', 'CTO'));
  f := f || teste.v(s = a and (select p.cargo = 'CTO' and not p.ativo from clipping.porta_vozes p where p.id = a::bigint), 'não corrigiu: ' || s);
  s := teste.faz('bia@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, %L, false)', a, 'Porta-voz A ', 'CTO'));
  execute h into s;
  f := f || teste.v(s = a || ' {"ativo": {"de": true, "para": false}, "cargo": {"de": "CEO", "para": "CTO"}} bia@motim.cc', 'a história: ' || s);
  s := teste.faz('ana@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, null, true)', b, 'porta-voz a')) || ' ' || teste.faz('ana@motim.cc', 'select eventos.corrigir_porta_voz(0, ''X'', null, true)')
       || ' ' || teste.faz('ana@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, null, true)', b, ''));
  f := f || teste.v(s = '23505 P0002 23514', 'os erros do clipping: ' || s);
  s := teste.faz('postgres', format('with d as (delete from clipping.porta_vozes where id = %s returning 1) select count(*) from d', a));
  f := f || teste.v(s = '1' and not exists (select 1 from eventos.porta_vozes_mudancas), 'apagar a pessoa: ' || s);
  perform teste.anota('e1', f);
end $c$;

-- e2: a receita da LGPD, lida do cabeçalho da migração (teste.receita), com o que ela manda conferir feito aqui. A pessoa é a dona do bia@motim.cc:
-- tem aspas no nome, aparece também só como Zélia, já foi porta-voz com outro nome, conferiu antes de ter nome no cadastro e incluiu um evento.
-- No fim não sobra nada dela, e ficam inteiros a homônima, Zélia Exemplo Souza, também chamada só de Zélia, e a cidade Zélia/ES, na mesma linha da história.
create function teste.busca(p_padrao text) returns table (tabela text, qual text, linha text) language plpgsql as $$
begin
  return query execute 'select t.tabela, t.qual, t.linha::text from (' || replace((teste.receita())[1], '<padrão>', p_padrao) || ') t';
end $$;
do $c$ declare f text := ''; s text; r text[] := teste.receita(); a text; x text; i int; v_ids text; v_homonima text; v_linhas text;
  v_nome text := 'Zélia "Zezé" Exemplo'; v_grafias text[] := array[v_nome, 'bia@motim.cc', 'Zélia'];
  v_tabelas text[] := '{contas_mudancas,porta_vozes_mudancas,contas_cargas}';
begin perform teste.zera();
  perform teste.carrega(jsonb_build_array(teste.linha(1, jsonb_build_object('quem_atende', v_nome, 'escopo', 'Falar com ' || v_nome, 'setor_na_ficha', 'Consultoria de ' || v_nome, 'concorrentes', jsonb_build_array(v_nome))),
    teste.linha(2, '{}', jsonb_build_object('saida', 'Pedido de ' || v_nome || ', a Zélia')), teste.linha(3, '{"quem_atende": "Zélia Exemplo Souza", "escopo": "Falar com Zélia Exemplo Souza"}'),
    teste.linha(4, '{}', '{"saida": "Pedido de Zélia Exemplo Souza"}'), teste.linha(5)));
  perform teste.muda(1, '{"renovacao": "2027-06-01"}', 'bia@motim.cc');  -- ainda sem nome no cadastro: confere com o e-mail, e a conta 5 fica assim
  perform teste.confere(5, 'bia@motim.cc');
  update auth.identities j set identity_data = j.identity_data || jsonb_build_object('full_name', v_nome) from auth.users u where u.id = j.user_id and u.email = 'bia@motim.cc';
  perform teste.muda(1, '{"quem_atende": "Zélia", "cidades": ["Zélia/ES"]}', 'bia@motim.cc');
  perform teste.muda(3, '{"quem_atende": "Zélia"}');
  a := teste.faz('ana@motim.cc', format('select clipping.incluir_porta_voz(%L, %L, %L)', 'conta-1', v_nome, 'CEO'));
  perform teste.faz('bia@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, %L, true)', a, 'Outra Pessoa', 'CEO'));
  perform teste.faz('ana@motim.cc', format('select clipping.incluir_porta_voz(%L, %L, %L)', 'conta-1', v_nome, 'CTO'));
  a := teste.faz('ana@motim.cc', $q$select clipping.incluir_porta_voz('conta-3', 'Zélia Exemplo Souza', 'CEO')$q$);
  perform teste.faz('ana@motim.cc', format('select eventos.corrigir_porta_voz(%s, %L, %L, true)', a, 'Zélia', 'CEO'));
  s := teste.inclui('{"nome": "Evento Alfa"}', 'bia@motim.cc') || teste.inclui('{"nome": "Evento Beta", "link": "https://exemplo.com/beta"}');
  f := f || teste.v(s ~ '^\d+$' and teste.conferida(1) = v_nome and teste.conferida(5) = 'bia@motim.cc'
                    and (select count(*) from eventos.contas_mudancas m where m.campos #>> '{conferido_por_nome,para}' = 'bia@motim.cc') = 2,
                    'o preparo: ' || s || ' ' || teste.conferida(1) || ' ' || teste.conferida(5));
  -- O passo 2: a busca acha a pessoa em todo lugar
  select string_agg(distinct b.tabela, ',' order by b.tabela) into s from teste.busca('Z_lia%Zez_%Exemplo') b;
  f := f || teste.v(s = 'contas,contas_cargas,contas_mudancas,porta_vozes_mudancas', 'pelo nome, a busca achou em: ' || coalesce(s, 'nada'));
  select string_agg(distinct b.tabela, ',' order by b.tabela) into s from teste.busca('bia@motim.cc') b;
  f := f || teste.v(s = 'contas,contas_mudancas,mudancas,porta_vozes_mudancas', 'pelo e-mail, a busca achou em: ' || coalesce(s, 'nada'));
  select string_agg(b.tabela || ' ' || b.linha, ' | ' order by b.tabela, b.qual) into v_homonima from teste.busca('Z_lia%Souza') b;
  select string_agg(l.id, ',' order by l.id) into v_linhas from (select 'c' || m.id from eventos.contas_mudancas m union all select 'p' || p.id from eventos.porta_vozes_mudancas p
    union all select 'g' || g.id from eventos.contas_cargas g) l(id);
  begin
    delete from clipping.porta_vozes p where p.nome = v_nome;
    foreach x in array v_grafias loop
      execute replace(replace(r[2], '<achado>', x), '<marcas conferidas>', $q$'conta-1', 'conta-5'$q$);
    end loop;
    foreach x in array v_grafias loop
      for i in 1..3 loop
        -- A conferência: tudo o que a busca traz, menos a homônima
        select coalesce(string_agg(b.qual, ','), '0') into v_ids from teste.busca('%') b where b.tabela = v_tabelas[i] and b.linha ~ 'Zélia|bia@motim.cc' and b.linha not like '%Souza%';
        s := case x when v_nome then 'Zélia \"Zezé\" Exemplo' else '"' || x || '"' end;
        execute replace(replace(replace(replace(r[i + 2], '<achado no jsonb>', s), '<troca>', case x when v_nome then 'removido' else '"removido"' end), '<achado>', x), '<ids conferidos>', v_ids);
      end loop;
    end loop;
    for i in 6..cardinality(r) loop
      execute replace(r[i], '<e-mail>', 'bia@motim.cc');
    end loop;
  exception when others then
    f := f || ' a receita parou: ' || sqlerrm;
  end;
  -- O passo 7
  select string_agg(b.tabela || ' ' || b.linha, ' | ') into s from (select * from teste.busca('Z_lia%Zez_') union all select * from teste.busca('bia@motim.cc') union all
    select * from teste.busca('Z_lia') z where z.linha not like '%Souza%' and replace(z.linha, 'Zélia/ES', '') ilike '%Z_lia%') b;
  f := f || teste.v(s is null, 'sobrou: ' || s);
  select string_agg(b.tabela || ' ' || b.linha, ' | ' order by b.tabela, b.qual) into s from teste.busca('Z_lia%Souza') b;
  f := f || teste.v(s = v_homonima, 'a homônima mudou: ' || coalesce(s, 'sumiu'));
  select jsonb_agg(m.campos - 'conferido_em')::text into s from eventos.contas_mudancas m where m.campos ? 'cidades';
  f := f || teste.v(s::jsonb = '[{"cidades": {"de": ["Recife/PE", "São Paulo/SP"], "para": ["Zélia/ES"]}, "quem_atende": {"de": "removido", "para": "removido"}, "conferido_por_nome": {"de": "removido", "para": "removido"}}]',
                    'a linha da cidade: ' || coalesce(s, 'sumiu'));
  select string_agg(g.motivo, ' | ' order by g.id) into s from eventos.contas_cargas g where g.motivo is not null;
  f := f || teste.v(s = 'Pedido de removido, a removido | Pedido de Zélia Exemplo Souza', 'os motivos: ' || coalesce(s, 'sumiram'));
  f := f || teste.v(exists (select 1 from eventos.contas c where c.marca = 'conta-1' and c.quem_atende is null and c.conferido_por_nome = 'removido' and c.conferido_por is not null
                             and c.escopo = 'Falar com removido' and c.setor_na_ficha = 'Consultoria de removido' and c.concorrentes is null and c.cidades = '{Zélia/ES}'), 'a conta não ficou como a receita diz');
  select string_agg(q.x, ' ' order by q.x) into s from (select distinct 'contas ' || coalesce(m.por_email, 'nulo') from eventos.contas_mudancas m
    union select 'eventos ' || coalesce(d.por_email, 'nulo') from eventos.mudancas d union select 'vozes ' || coalesce(p.por_email, 'nulo') from eventos.porta_vozes_mudancas p) q(x);
  f := f || teste.v(s = 'contas ana@motim.cc contas nulo contas removido eventos ana@motim.cc eventos removido vozes ana@motim.cc vozes removido', 'quem mudou: ' || s);
  f := f || teste.v(teste.conferida(5) = 'removido' and teste.perfil(5) ->> 'quem_atende' = 'Pessoa A', 'a conta conferida pelo e-mail: ' || teste.conferida(5) || ' ' || teste.perfil(5)::text);
  select string_agg(l.id, ',' order by l.id) into s from (select 'c' || m.id from eventos.contas_mudancas m union all select 'p' || p.id from eventos.porta_vozes_mudancas p
    union all select 'g' || g.id from eventos.contas_cargas g) l(id) where l.id = any (string_to_array(v_linhas, ','));
  f := f || teste.v(s = v_linhas and (select string_agg(p.nome, ',' order by p.nome) from clipping.porta_vozes p) = 'Outra Pessoa,Zélia', 'a receita apagou linha: ' || coalesce(s, 'todas'));
  perform teste.anota('e2', f);
end $c$;

select 'ENSAIO eventos_3: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
