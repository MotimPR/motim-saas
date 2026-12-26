-- Apoio do ensaio da saas_coleta_1 (MOT-533): contas, preços e atalhos. Só para o Postgres local descartável. Só dados INVENTADOS.
-- Os atalhos trocam de papel de verdade (set role): cada chamada passa pela conferência de privilégio do papel que a faz.

create schema teste;
grant usage on schema teste to public;
create table teste.r (caso text primary key, resultado text not null);
create table teste.acabou (n int);

-- a0: o que a migração deixa: a config com o limite de US$ 150 e sem fornecedor, e o resto vazio. Lido antes de semear
insert into teste.r
select 'a0', case when (select count(*) = 1 and min(limite_mensal_usd) = 150 and min(fornecedor_de_busca) is null from coleta.config)
                   and not exists (select 1 from coleta.acessos) and not exists (select 1 from coleta.operacoes) and not exists (select 1 from coleta.gastos_fixos)
                   and not exists (select 1 from coleta.estudos) then 'ok' else 'FALHOU: a migração não deixou a base vazia' end;

-- contas com Google válido, como a saas.e_membro() da cadeia exige; a de fora tem Google, mas não é da MOTIM
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-000000000001', 'aprova@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000002', 'pede@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000003', 'le@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000004', 'membro@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000005', 'fora@exemplo.com', now()),
  ('00000000-0000-4000-8000-000000000006', 'bloqueado@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000007', 'inativo@motim.cc', now()),
  ('00000000-0000-4000-8000-000000000008', 'outro@motim.cc', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
  from auth.users u where u.id::text like '00000000-0000-4000-8000-00000000000%';
insert into saas.membros (email, nome, ativo) values ('bloqueado@motim.cc', 'Pessoa Bloqueada', false);

create function teste.semente() returns void language sql as $$
  insert into coleta.acessos (email, papel, ativo) values
    ('aprova@motim.cc', 'aprovador', true), ('pede@motim.cc', 'solicitante', true), ('outro@motim.cc', 'solicitante', true),
    ('le@motim.cc', 'leitor', true), ('bloqueado@motim.cc', 'aprovador', true), ('inativo@motim.cc', 'aprovador', false);
  insert into coleta.operacoes (fornecedor, operacao, modo, preco_usd, reserva_usd) values
    -- preços de mentira, para as contas do ensaio caberem em centavos
    ('alfa', 'busca_noticias', 'na_hora', 0.10, 0.20), ('alfa', 'busca_geral', 'na_hora', 0.10, 0.20),
    ('beta', 'busca_noticias', 'por_tarefa', 0.06, 0.12), ('beta', 'busca_geral', 'por_tarefa', 0.12, 0.24);
  insert into coleta.config (fornecedor_de_busca) values ('alfa');
$$;

-- Começa cada caso do zero. Com session_replication_role = replica (só o superusuário consegue) os gatilhos param: as tabelas
-- que só crescem se esvaziam e a ordem das chaves estrangeiras não importa. As sequências voltam ao 1.
create function teste.zera() returns void language plpgsql as $$
declare t text; q record;
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('session_replication_role', 'replica', true);
  foreach t in array array['coleta.tarefas', 'coleta.eventos', 'coleta.aprovacoes', 'coleta.estimativas', 'coleta.estudo_consultas',
      'coleta.estudo_marcas', 'coleta.estudos', 'coleta.gastos_fixos', 'coleta.operacoes', 'coleta.acessos', 'coleta.config'] loop
    execute 'delete from ' || t;
  end loop;
  for q in select c.oid::regclass as seq from pg_class c where c.relkind = 'S' and c.relnamespace = 'coleta'::regnamespace loop
    perform setval(q.seq, 1, false);
  end loop;
  perform teste.semente();
  perform set_config('session_replication_role', 'origin', true);
end $$;

create function teste.dono() returns void language plpgsql as $$
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
end $$;

create function teste.sou(p_email text) returns void language plpgsql as $$
begin
  perform teste.dono();
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select id from auth.users where email = p_email))::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create function teste.papel(p text) returns void language plpgsql as $$
begin
  perform teste.dono();
  perform set_config('role', p, true);
end $$;

-- O código do erro de um comando rodado por quem (e-mail de conta logada, ou nome de papel); nulo = sem erro.
create function teste.cod(p_quem text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  begin
    if p_quem like '%@%' then perform teste.sou(p_quem); else perform teste.papel(p_quem); end if;
    execute p_sql;
  exception when others then v := sqlstate;
  end;
  perform teste.dono();
  return v;
end $$;

-- '' quando a condição vale; o texto, quando não vale (ou é nula).
create function teste.v(p_cond boolean, p_msg text) returns text language sql as $$
  select case when coalesce(p_cond, false) then '' else p_msg || '; ' end;
$$;

-- Um estudo por nome, com p_consultas consultas de p_paginas páginas, planejado. Aprovado (teto p_teto; nulo = o máximo)
-- e iniciado conforme p_ate: 'estimado', 'aprovado' ou 'rodando'.
create function teste.estudo(p_consultas integer default 1, p_paginas integer default 3, p_teto numeric default null,
  p_ate text default 'rodando', p_janelas text default 'unica') returns bigint language plpgsql as $$
declare v_id bigint; j jsonb;
begin
  perform teste.sou('pede@motim.cc');
  v_id := coleta.pedir_estudo('por_nome', 'Estudo de teste', '2026-01-01', '2026-12-31', '["Marca Alfa", "Marca Beta"]',
    (select jsonb_agg(jsonb_build_object('marca', 0, 'termo', 'termo ' || i, 'tipo', 'nome', 'busca', 'noticias', 'janelas', p_janelas,
                                         'paginas', p_paginas)) from generate_series(1, p_consultas) i));
  j := coleta.planejar(v_id);
  if p_ate in ('aprovado', 'rodando') then
    perform teste.sou('aprova@motim.cc');
    j := coleta.aprovar(v_id, (j ->> 'estimativa')::bigint, coalesce(p_teto, (j ->> 'custo_maximo_usd')::numeric));
    if not (j ->> 'ok')::boolean then raise exception 'teste: a aprovação foi recusada: %', j; end if;
  end if;
  if p_ate = 'rodando' then
    perform teste.sou('pede@motim.cc');
    j := coleta.iniciar(v_id);
    if not (j ->> 'ok')::boolean then raise exception 'teste: o início foi recusado: %', j; end if;
  end if;
  perform teste.dono();
  return v_id;
end $$;

create function teste.anota(p_caso text, p_falha text) returns void language sql as $$
  insert into teste.r values (p_caso, case when p_falha = '' then 'ok' else 'FALHOU: ' || coalesce(p_falha, 'resultado nulo') end);
$$;
