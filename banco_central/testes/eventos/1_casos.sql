-- Casos de uma sessão da saas_eventos_1 (P-MOT-28), sobre a cadeia de migrações do banco_central. Quem roda é o ensaio.py. Cada caso
-- começa com as tabelas vazias e anota 'ok' ou 'FALHOU: ...'. Só dados INVENTADOS. Os atalhos trocam de papel de verdade (set role).

create schema teste;
grant usage on schema teste to public;
create table teste.r (caso text primary key, resultado text not null);

-- contas com Google válido, como a saas.e_membro() da cadeia exige; a de fora tem Google, mas não é da MOTIM
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-000000000001', 'ana@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000002', 'bia@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000003', 'bloqueada@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000004', 'fora@exemplo.com', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
  from auth.users u where u.id::text like '00000000-0000-4000-8000-00000000000%';
insert into saas.membros (email, nome, ativo) values ('bloqueada@motim.cc', 'Pessoa Bloqueada', false);

create function teste.dono() returns void language plpgsql as $$
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
end $$;
create function teste.sou(p_quem text) returns void language plpgsql as $$
begin
  perform teste.dono();
  if p_quem like '%@%' then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', (select id from auth.users where email = p_quem))::text, true);
    p_quem := 'authenticated';
  end if;
  perform set_config('role', p_quem, true);
end $$;
create function teste.zera() returns void language plpgsql as $$
begin
  perform teste.dono();
  delete from eventos.mudancas;
  delete from eventos.eventos;
end $$;
-- O que um comando devolve, rodado por quem (e-mail de conta logada, ou nome de papel): o valor, ou o código do erro com o detalhe.
create function teste.faz(p_quem text, p_sql text) returns text language plpgsql as $$
declare v text; d text;
begin
  begin
    perform teste.sou(p_quem);
    execute p_sql into v;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v := sqlstate || case when sqlstate = '23505' and d like 'id %' then ' ' || d else '' end;
  end;
  perform teste.dono();
  return v;
end $$;
create function teste.inclui(p_dados jsonb, p_quem text default 'ana@motim.cc') returns text language sql as $$
  select teste.faz(p_quem, format('select eventos.incluir_evento(%L)', '{"link": "https://exemplo.com/evento"}'::jsonb || p_dados));
$$;
create function teste.corrige(p_id text, p_dados jsonb, p_quem text default 'ana@motim.cc') returns text language sql as $$
  select teste.faz(p_quem, format('select eventos.corrigir_evento(%s, %L)', p_id, p_dados));
$$;
-- Se o que voltou é o id de um evento gravado. Olhar só se são dígitos aceitaria um código de erro, como 23514.
create function teste.entrou(p_id text) returns boolean language sql as $$
  select exists (select 1 from eventos.eventos e where e.id::text = p_id);
$$;
create function teste.v(p_cond boolean, p_msg text) returns text language sql as $$
  select case when coalesce(p_cond, false) then '' else coalesce(p_msg, 'mensagem nula') || '; ' end;
$$;
create function teste.anota(p_caso text, p_falha text) returns void language sql as $$
  insert into teste.r values (p_caso, case when p_falha = '' then 'ok' else 'FALHOU: ' || coalesce(p_falha, 'resultado nulo') end);
$$;

-- a0: a migração não traz nenhum evento
select teste.anota('a0', teste.v(not exists (select 1 from eventos.eventos) and not exists (select 1 from eventos.mudancas), 'a base não nasceu vazia'));

-- a1: ninguém tem privilégio em tabela nem em sequência; RLS ligada e forçada, sem nenhuma regra
do $c$ declare f text := ''; n int; begin
  select count(*) into n from pg_class c where c.relnamespace = 'eventos'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f');
  f := f || teste.v(n = 2, 'esperava só 2 tabelas, achei ' || n);
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f') and has_table_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de tabela sobrando');
  select count(*) into n from pg_class c, unnest(array['public', 'anon', 'authenticated', 'service_role']) r(papel),
         unnest(array['USAGE', 'SELECT', 'UPDATE']) p(priv)
   where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'S' and has_sequence_privilege(r.papel, c.oid, p.priv);
  f := f || teste.v(n = 0, n || ' privilégios de sequência sobrando');
  select count(*) into n from pg_class c where c.relnamespace = 'eventos'::regnamespace and c.relkind = 'r' and not (c.relrowsecurity and c.relforcerowsecurity);
  f := f || teste.v(n = 0, n || ' tabelas sem RLS ligada e forçada');
  f := f || teste.v(not exists (select 1 from pg_policies where schemaname = 'eventos'), 'há regra de RLS: tudo devia passar por função');
  perform teste.anota('a1', f);
end $c$;

-- a2: lista fechada de quem executa o quê; toda função com search_path fixo; as rotas são security definer
do $c$ declare f text := ''; n int; s text; begin
  select string_agg(p.proname, ',' order by p.proname) into s from pg_proc p
   where p.pronamespace = 'eventos'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute');
  f := f || teste.v(s = 'acompanhar_evento,corrigir_evento,excluir_evento,incluir_evento,listar_eventos,listar_mudancas,restaurar_evento', 'a conta logada executa: ' || s);
  select count(*) into n from pg_proc p, unnest(array['public', 'anon', 'service_role']) r(papel)
   where p.pronamespace = 'eventos'::regnamespace and has_function_privilege(r.papel, p.oid, 'execute');
  f := f || teste.v(n = 0, n || ' funções abertas a public, anon ou service_role');
  select count(*) into n from pg_proc p where p.pronamespace = 'eventos'::regnamespace
     and (not coalesce('search_path=pg_catalog, pg_temp' = any (p.proconfig), false)
          or p.prosecdef <> has_function_privilege('authenticated', p.oid, 'execute'));
  f := f || teste.v(n = 0, n || ' funções sem o search_path fixo, rota sem security definer ou peça interna com ele');
  f := f || teste.v(has_schema_privilege('authenticated', 'eventos', 'USAGE') and not has_schema_privilege('authenticated', 'eventos', 'CREATE'), 'a conta logada não entra, ou cria, no esquema');
  f := f || teste.v(not (has_schema_privilege('anon', 'eventos', 'USAGE') or has_schema_privilege('service_role', 'eventos', 'USAGE') or has_schema_privilege('public', 'eventos', 'USAGE')), 'anon, service_role ou public entra no esquema');
  perform teste.anota('a2', f);
end $c$;

-- a3: as sete rotas recusam quem não é membro, e o membro passa
do $c$ declare f text := ''; q text; s text; i text; begin perform teste.zera();
  i := teste.inclui('{"nome": "Evento Alfa"}');
  foreach q in array array['fora@exemplo.com', 'bloqueada@motim.cc', 'anon', 'service_role'] loop
    foreach s in array array['select count(*) from eventos.listar_eventos()', 'select count(*) from eventos.listar_mudancas(' || i || ')',
        'select eventos.incluir_evento(''{"nome": "X", "link": "https://exemplo.com"}'')', 'select eventos.corrigir_evento(' || i || ', ''{"cidade": "X"}'')',
        'select eventos.acompanhar_evento(' || i || ', true)', 'select eventos.excluir_evento(' || i || ', ''teste'')', 'select eventos.restaurar_evento(' || i || ')'] loop
      f := f || teste.v(teste.faz(q, s) = '42501', q || ' passou em: ' || s);
    end loop;
  end loop;
  f := f || teste.v(teste.faz('bia@motim.cc', 'select count(*) from eventos.listar_eventos()') = '1', 'a outra pessoa do time não vê o evento');
  perform teste.anota('a3', f);
end $c$;

-- b1: nome e link bastam; o que não veio fica nulo, e não com um valor inventado
do $c$ declare f text := ''; e eventos.eventos; begin perform teste.zera();
  perform teste.inclui('{"nome": "Evento Alfa"}');
  select * into e from eventos.eventos;
  f := f || teste.v(jsonb_strip_nulls(to_jsonb(e)) - 'id' = '{"nome": "Evento Alfa", "link": "https://exemplo.com/evento", "perfil": "mercado", "fontes": [], "outros_segmentos": [], "acompanhado": false}',
                    'gravou: ' || to_jsonb(e)::text);
  perform teste.anota('b1', f);
end $c$;

-- b2: os 21 campos vão e voltam pela inclusão e pela correção, cada um no seu lugar, com o texto limpo
do $c$ declare f text := ''; j jsonb; k jsonb; i text; g jsonb; begin perform teste.zera();
  j := '{"nome": "Evento  Alfa ", "inicio": "2027-04-10", "fim": "2027-04-12", "cidade": " São Paulo", "uf": "SP", "local": "Pavilhão A", "modalidade": "presencial",
         "segmento": "IA e dados", "outros_segmentos": ["Cibersegurança", "RH e liderança"], "formato": "Feira ou exposição", "perfil": "academico", "organizador": "Entidade Alfa",
         "link": "https://alfa.exemplo.com", "data_origem": "site oficial", "observacao": "Nota alfa", "porta": "candidatura", "porta_situacao": "aberta",
         "porta_link": "https://alfa.exemplo.com/palestre", "prazo": "2027-01-15", "porta_conferida_em": "2026-12-20"}';
  i := teste.inclui(j);
  select to_jsonb(e) into g from eventos.eventos e where e.id = i::bigint;
  f := f || teste.v(g @> (j || '{"nome": "Evento Alfa", "cidade": "São Paulo", "previsto": null}'), 'a inclusão gravou: ' || g::text);
  k := '{"nome": "Evento Beta", "inicio": null, "fim": null, "previsto": "2027-05", "cidade": "Recife", "uf": "PE", "local": "Centro B", "modalidade": "hibrido",
         "segmento": "Saúde", "outros_segmentos": ["Educação"], "formato": "Outro", "perfil": "mercado", "organizador": "Entidade Beta",
         "link": "https://beta.exemplo.com", "data_origem": "imprensa", "observacao": "Nota beta", "porta": "cota", "porta_situacao": "encerrada",
         "porta_link": "https://beta.exemplo.com/cotas", "prazo": "2027-02-20", "porta_conferida_em": "2026-12-22"}';
  f := f || teste.v(teste.corrige(i, k) = i, 'a correção não devolveu o id');
  select to_jsonb(e) into g from eventos.eventos e where e.id = i::bigint;
  f := f || teste.v(g @> k, 'a correção gravou: ' || g::text);
  perform teste.anota('b2', f);
end $c$;

-- b3: o que fica de fora, com o código que o app traduz
do $c$ declare f text := ''; c record; r text; begin perform teste.zera();
  for c in select * from (values
      ('{"cidade": "Recife"}', '23502', 'sem nome'), ('{"nome": "  "}', '23502', 'nome vazio'), ('{"nome": "A", "link": null}', '23502', 'sem link'),
      ('{"nome": "A", "link": "javascript:alert(1)"}', '23514', 'link que roda código'), ('{"nome": "A", "link": "#https://exemplo.com"}', '23514', 'link com cerquilha'),
      ('{"nome": "A", "link": "https://exemplo.com/a b"}', '23514', 'link com espaço'), ('{"nome": "A", "porta": "candidatura", "porta_link": "javascript:alert(1)"}', '23514', 'link da porta que roda código'),
      ('{"nome": "A", "uf": "XX"}', '23514', 'UF'), ('{"nome": "A", "inicio": "2027-04-12", "fim": "2027-04-10"}', '23514', 'fim antes do início'),
      ('{"nome": "A", "fim": "2027-04-10"}', '23514', 'fim sem início'), ('{"nome": "A", "inicio": "2072-04-10"}', '23514', 'ano trocado'),
      ('{"nome": "A", "previsto": "2027-13"}', '23514', 'mês 13'), ('{"nome": "A", "inicio": "10/04/2027"}', '22007', 'data em outro formato'),
      ('{"nome": "A", "porta": "cota", "prazo": "tomorrow"}', '22007', 'prazo em palavra'), ('{"nome": "A", "inicio": "2027-02-30"}', '22008', 'dia que não existe'),
      ('{"nome": "A", "segmento": "Outro qualquer"}', '23514', 'segmento'), ('{"nome": "A", "outros_segmentos": ["Outro qualquer"]}', '23514', 'outro segmento'),
      ('{"nome": "A", "outros_segmentos": ["Saúde", null]}', '23514', 'outro segmento nulo'), ('{"nome": "A", "formato": "Show"}', '23514', 'formato'), ('{"nome": "A", "perfil": "social"}', '23514', 'perfil'),
      ('{"nome": "A", "modalidade": "remoto"}', '23514', 'modalidade'), ('{"nome": "A", "porta": "indicação"}', '23514', 'porta'),
      ('{"nome": "A", "porta": "cota", "porta_situacao": "talvez"}', '23514', 'situação da porta'), ('{"nome": "A", "prazo": "2027-01-15"}', '23514', 'prazo sem porta'),
      ('{"nome": "A", "porta_situacao": "encerrada"}', '23514', 'chamada fechada sem porta'), ('{"nome": "A", "contato": "x"}', '22P02', 'campo desconhecido'),
      ('{"nome": "A", "acompanhado": true}', '22P02', 'acompanhado pela porta errada'), ('{"nome": "A", "fontes": ["x"]}', '22P02', 'fontes'),
      ('{"nome": "A", "inicio": "2027-04-10", "previsto": "2027-05"}', '23514', 'dia e previsão juntos'),
      ('{"nome": "A", "inicio": "2027-04-01", "fim": "10/04/2027"}', '22007', 'fim em outro formato'),
      ('{"nome": "A", "porta_conferida_em": "10/04/2026"}', '22007', 'conferência em outro formato'),
      ('{"nome": "A", "porta": "cota", "prazo": "2072-01-15"}', '23514', 'ano trocado no prazo'),
      ('{"nome": "A", "porta_conferida_em": "2062-12-20"}', '23514', 'ano trocado na conferência'),
      ('{"nome": "A", "cidade": ["Recife"]}', '22P02', 'lista em campo de texto'), ('{"nome": "A", "local": {"x": 1}}', '22P02', 'objeto em campo de texto'),
      ('{"nome": "A", "previsto": 2027}', '22P02', 'número em campo de texto'), ('{"nome": "A", "outros_segmentos": "Saúde"}', '22P02', 'texto em campo de lista')) t(j, cod, oque) loop
    r := teste.inclui(c.j::jsonb);
    f := f || teste.v(r = c.cod, c.oque || ': ' || coalesce(r, 'nulo'));
  end loop;
  f := f || teste.v(teste.faz('ana@motim.cc', 'select eventos.incluir_evento(null)') = '22P02', 'p_dados nulo');
  f := f || teste.v(teste.faz('ana@motim.cc', 'select eventos.incluir_evento(''["nome"]'')') = '22P02', 'p_dados em lista');
  f := f || teste.v(not exists (select 1 from eventos.eventos), 'algum entrou');
  f := f || teste.v(teste.entrou(teste.inclui('{"nome": "A", "porta_conferida_em": "2026-12-20"}')), 'porta procurada e não encontrada foi recusada');
  foreach r in array string_to_array('AC AL AM AP BA CE DF ES GO MA MG MS MT PA PB PE PI PR RJ RN RO RR RS SC SE SP TO', ' ') loop
    f := f || teste.v(teste.entrou(teste.inclui(jsonb_build_object('nome', 'Evento ' || r, 'uf', r))), 'recusou a UF ' || r);
  end loop;
  perform teste.anota('b3', f);
end $c$;

-- b4: o repetido é recusado com o id do que já existe; outra data ou outra cidade é outro evento
do $c$ declare f text := ''; i text; vigia text; natal text; begin perform teste.zera();
  i := teste.inclui('{"nome": "Evento Alfa", "inicio": "2027-04-10", "cidade": "Recife"}');
  f := f || teste.v(teste.inclui('{"nome": "EVENTO  alfa", "inicio": "2027-04-10", "cidade": "recife"}') = '23505 id ' || i, 'repetido com outra caixa entrou');
  f := f || teste.v(teste.inclui('{"nome": "Evento Alfa", "inicio": "2027-04-10"}') = '23505 id ' || i, 'repetido sem cidade entrou');
  natal := teste.inclui('{"nome": "Evento Alfa", "inicio": "2027-04-10", "cidade": "Natal"}');
  f := f || teste.v(teste.entrou(natal), 'outra cidade foi recusada: ' || natal);
  f := f || teste.v(teste.entrou(teste.inclui('{"nome": "Evento Alfa", "inicio": "2028-04-10", "cidade": "Recife"}')), 'outra edição foi recusada');
  vigia := teste.inclui('{"nome": "Evento Beta"}');
  f := f || teste.v(teste.inclui('{"nome": "Evento Beta"}') = '23505 id ' || vigia, 'repetido sem data entrou');
  f := f || teste.v(teste.entrou(teste.inclui('{"nome": "Evento Beta", "previsto": "2027-04"}')), 'com previsão foi recusado');
  f := f || teste.v(teste.corrige(i, '{"cidade": "Natal"}') = '23505 id ' || natal, 'a correção criou um repetido');
  f := f || teste.v(teste.corrige(i, '{"cidade": null}') = '23505 id ' || natal, 'a correção que tira a cidade criou um repetido');
  f := f || teste.v(teste.corrige(i, '{"cidade": "RECIFE", "local": "Centro A"}') = i, 'a correção achou repetido nela mesma');
  -- um par que já estava na base (carga, SQL ou duas inclusões juntas) não trava a correção dos outros campos
  i := teste.inclui('{"nome": "Evento Gama", "inicio": "2027-04-10", "cidade": "Recife"}');
  f := f || teste.v(teste.entrou(teste.faz('none', 'insert into eventos.eventos (nome, inicio, link) values (''Evento Gama'', ''2027-04-10'', ''https://exemplo.com'') returning id')), 'o par antigo não entrou');
  f := f || teste.v(teste.corrige(i, '{"nome": "Evento Gama", "local": "Centro B"}') = i, 'o par antigo travou outra correção');
  perform teste.anota('b4', f);
end $c$;

-- b5: o que a tabela barra por conta própria, para quem escreve sem passar pelas rotas (carga, robô ou SQL do dono)
do $c$ declare f text := ''; c record; r text; begin perform teste.zera();
  insert into eventos.eventos (nome, inicio, cidade, link) values ('Evento Alfa', '2027-04-10', 'Recife', 'https://exemplo.com');
  for c in select * from (values
      ('(nome, link, inicio, cidade) values (''EVENTO ALFA'', ''https://exemplo.com'', ''2027-04-10'', ''Recife'')', '23505', 'repetido com o nome em outra caixa'),
      ('(nome, link, inicio, cidade) values (''Evento Alfa'', ''https://exemplo.com'', ''2027-04-10'', ''RECIFE'')', '23505', 'repetido com a cidade em outra caixa'),
      ('(nome, link, cidade) values (''Evento Beta'', ''https://exemplo.com'', ''Recife '')', '23514', 'cidade com espaço sobrando'),
      ('(nome, link, inicio, previsto) values (''Evento Beta'', ''https://exemplo.com'', ''2027-04-10'', ''2027-04'')', '23514', 'dia e previsão juntos'),
      ('(nome, link) values (''Evento  Beta'', ''https://exemplo.com'')', '23514', 'nome com espaço sobrando'),
      ('(nome, link) values (repeat(''x'', 301), ''https://exemplo.com'')', '23514', 'nome longo demais'),
      ('(nome, link, excluido_em) values (''Evento Beta'', ''https://exemplo.com'', now())', '23514', 'excluído sem motivo'),
      ('(nome, link, acompanhado, excluido_em, motivo_exclusao) values (''Evento Beta'', ''https://exemplo.com'', true, now(), ''cancelado'')', '23514', 'excluído e acompanhado')) t(q, cod, oque) loop
    r := teste.faz('none', 'insert into eventos.eventos ' || c.q || ' returning id');
    f := f || teste.v(r = c.cod, c.oque || ': ' || coalesce(r, 'nulo'));
  end loop;
  perform teste.anota('b5', f);
end $c$;

-- c1: a correção só mexe no que veio; o dia publicado aposenta a previsão; excluído ou inexistente não se corrige
do $c$ declare f text := ''; i text; e eventos.eventos; begin perform teste.zera();
  i := teste.inclui('{"nome": "Evento Alfa", "previsto": "2027-04", "cidade": "Recife", "outros_segmentos": ["Saúde"], "porta": "conversa"}');
  perform teste.corrige(i, '{"cidade": null, "outros_segmentos": null, "inicio": "2027-04-10"}', 'bia@motim.cc');
  select * into e from eventos.eventos;
  f := f || teste.v(e.cidade is null and e.outros_segmentos = '{}' and e.inicio = '2027-04-10' and e.previsto is null and e.nome = 'Evento Alfa' and e.porta = 'conversa', 'ficou: ' || to_jsonb(e)::text);
  f := f || teste.v(teste.corrige(i, '{"id": 99}') = '22P02' and teste.corrige(i, '{"acompanhado": true}') = '22P02' and teste.corrige(i, '{"motivo_exclusao": "x"}') = '22P02', 'aceitou campo que não é de correção');
  f := f || teste.v(teste.corrige(i, '{"nome": null}') = '23502', 'ficou sem nome');
  f := f || teste.v(teste.corrige('-1', '{"cidade": "Natal"}') = 'P0002', 'corrigiu o inexistente');
  -- evento adiado: a previsão sobre o dia já publicado é recusada, e não some; com inicio null, o dia e o fim saem juntos
  perform teste.corrige(i, '{"fim": "2027-04-12", "porta_situacao": "aberta", "porta_link": "https://exemplo.com/p", "prazo": "2027-01-15"}');
  f := f || teste.v(teste.corrige(i, '{"previsto": "2027-09"}') = '23514', 'a previsão sobre o dia sumiu calada');
  f := f || teste.v(teste.corrige(i, '{"inicio": "2027-04-11", "previsto": "2027-09"}') = '23514', 'a previsão mandada junto com o dia sumiu calada');
  f := f || teste.v(teste.corrige(i, '{"inicio": null, "fim": "2027-04-12"}') = '23514', 'o fim mandado sem início sumiu calado');
  f := f || teste.v(teste.corrige(i, '{"inicio": null, "previsto": "2027-09"}') = i, 'não aceitou o adiamento');
  f := f || teste.v(teste.corrige(i, '{"porta": null, "prazo": "2027-02-15"}') = '23514', 'o prazo mandado sem porta sumiu calado');
  f := f || teste.v(teste.corrige(i, '{"porta": " "}') = i, 'não tirou a porta');
  select * into e from eventos.eventos;
  f := f || teste.v(e.inicio is null and e.fim is null and e.previsto = '2027-09' and num_nonnulls(e.porta, e.porta_situacao, e.porta_link, e.prazo) = 0, 'depois do adiamento e sem a porta ficou: ' || to_jsonb(e)::text);
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', i));
  f := f || teste.v(teste.corrige(i, '{"cidade": "Natal"}') = 'P0002', 'corrigiu o excluído');
  perform teste.anota('c1', f);
end $c$;

-- d1: a história: quem, o quê, de quanto para quanto; sem mudança não há linha; a mudança por SQL também fica, sem nome
do $c$ declare f text := ''; i text; outro text; s text; begin perform teste.zera();
  i := teste.inclui('{"nome": "Evento Alfa", "cidade": "Recife"}');
  outro := teste.inclui('{"nome": "Evento Beta"}');
  perform teste.corrige(i, '{"cidade": "Natal", "uf": "RN", "nome": "Evento Alfa"}', 'bia@motim.cc');
  perform teste.corrige(i, '{"cidade": "Natal"}');
  perform teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i));
  update eventos.eventos e set porta = 'cota' where e.id = i::bigint;
  s := teste.faz('ana@motim.cc', format('select string_agg(concat_ws('' '', tipo, campos, coalesce(por_email, ''ninguém'')), '' | '') from eventos.listar_mudancas(%s)', i));
  f := f || teste.v(s = 'inclusao {} ana@motim.cc | mudanca {"uf": {"de": null, "para": "RN"}, "cidade": {"de": "Recife", "para": "Natal"}} bia@motim.cc'
    || ' | mudanca {"acompanhado": {"de": false, "para": true}} ana@motim.cc | mudanca {"porta": {"de": null, "para": "cota"}} ninguém', 'a história ficou: ' || s);
  f := f || teste.v((select count(*) = 1 from eventos.mudancas m where m.evento_id = outro::bigint), 'a história do outro evento mudou');
  f := f || teste.v((select bool_and(m.por = '00000000-0000-4000-8000-000000000001') from eventos.mudancas m where m.por_email = 'ana@motim.cc'), 'por não é a conta de quem mudou');
  perform teste.anota('d1', f);
end $c$;

-- e1: acompanhar: 30 ao mesmo tempo e não 31; repetir a marca não conta duas vezes; tirar abre vaga; excluído não se acompanha
do $c$ declare f text := ''; i bigint[]; n int; begin perform teste.zera();
  insert into eventos.eventos (nome, link) select 'Evento ' || x, 'https://exemplo.com' from generate_series(1, 32) x;
  select array_agg(e.id order by e.id) into i from eventos.eventos e;
  for n in 1..30 loop
    f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i[n])) = i[n]::text, 'recusou o ' || n);
  end loop;
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i[31])) = '54000', 'aceitou o 31');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i[30])) = i[30]::text, 'recusou marcar de novo quem já está');
  f := f || teste.v(teste.faz('bia@motim.cc', format('select eventos.acompanhar_evento(%s, false)', i[1])) = i[1]::text, 'não tirou');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i[31])) = i[31]::text, 'a vaga não abriu');
  f := f || teste.v((select count(*) = 30 from eventos.eventos e where e.acompanhado), 'a conta não deu 30');
  f := f || teste.v(teste.faz('ana@motim.cc', 'select eventos.acompanhar_evento(-1, false)') = 'P0002', 'mexeu no inexistente');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''cancelado'')', i[2]));
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i[2])) = 'P0002', 'acompanhou o excluído');
  perform teste.anota('e1', f);
end $c$;

-- e2: excluir pede motivo, tira da lista e do acompanhamento, e nada se apaga; restaurar devolve, menos se houver outro igual em uso
do $c$ declare f text := ''; i text; s text; beta text; lista text := 'select count(*) || '' '' || coalesce(min(motivo_exclusao), '''') from eventos.listar_eventos(%s)'; begin perform teste.zera();
  i := teste.inclui('{"nome": "Evento Zeta"}');
  -- Zeta entra antes de Beta: a ordem por nome, a do índice, não pode coincidir com a do id
  beta := teste.inclui('{"nome": "Evento Beta"}');
  perform teste.faz('ana@motim.cc', format('select eventos.acompanhar_evento(%s, true)', i));
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''  '')', i)) = '23514' and teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, null)', i)) = '23514', 'excluiu sem motivo');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.restaurar_evento(%s)', i)) = 'P0002', 'restaurou quem está em uso');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, '' evento  cancelado '')', i)) = i, 'não excluiu');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''de novo'')', i)) = 'P0002', 'excluiu duas vezes');
  s := concat_ws('|', teste.faz('bia@motim.cc', format(lista, '')), teste.faz('bia@motim.cc', format(lista, 'null')), teste.faz('bia@motim.cc', format(lista, 'true')));
  f := f || teste.v(s = '1 |1 |1 evento cancelado', 'as listas ficaram: ' || s);
  s := teste.inclui('{"nome": "Evento Zeta", "cidade": "Recife"}');
  f := f || teste.v(teste.entrou(s), 'o excluído ainda conta como repetido');
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.restaurar_evento(%s)', i)) = '23505 id ' || s, 'restaurou com outro igual em uso');
  perform teste.faz('ana@motim.cc', format('select eventos.excluir_evento(%s, ''repetido'')', s));
  f := f || teste.v(teste.faz('ana@motim.cc', format('select eventos.restaurar_evento(%s)', i)) = i, 'não restaurou');
  f := f || teste.v((select e.excluido_em is null and e.motivo_exclusao is null and not e.acompanhado from eventos.eventos e where e.id = i::bigint), 'voltou com resto da exclusão');
  s := teste.faz('ana@motim.cc', 'select string_agg(e.id::text, '' '') from eventos.listar_eventos() e');
  f := f || teste.v(s = i || ' ' || beta, 'a lista saiu fora da ordem do id, e o app lê em páginas: ' || s);
  perform teste.anota('e2', f);
end $c$;

select 'ENSAIO eventos_1: ' || jsonb_object_agg(caso, resultado)::text from teste.r;
