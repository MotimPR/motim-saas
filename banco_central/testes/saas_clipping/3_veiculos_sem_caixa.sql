-- Ensaio da migração saas_clipping_3_veiculos_sem_caixa (MOT-490): a junção dos 9 pares, o índice único em
-- lower(nome) e a clipping.veiculo_por_nome nova.
-- Roda num banco com a saas_geo_1 a saas_geo_4, a saas_clipping_1, a saas_clipping_2, a semente
-- 3_semente_veiculos.sql e a saas_clipping_3, numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada
-- caso. Usa só registros de teste: contas teste-clip3*@motim.cc, ids 00000000-0000-4000-8000-0000000e...., o cliente
-- "teste-clip3" e veículos "Veiculo de teste 3 ...".
-- A recusa de cada desvio do levantamento e a corrida de duas criações simultâneas ficam no run_local.sh (pedem mais de
-- uma sessão ou um banco diferente).
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   c1 302 veículos; os 9 ids que saem não existem; os 9 que ficam existem com o nome final (o 10 como "AdNews") e os
--      outros 293 seguem iguais; nenhum nome repetido sem diferenciar maiúscula
--   c2 99 matérias, como na semente; cada uma está no veículo que fica do par em que nasceu (ou no mesmo, fora dos
--      pares); as contagens por veículo que fica somam as do par
--   c3 os índices únicos além da chave são dois: a restrição veiculos_nome_unico (nome exato, a do on_conflict=nome da
--      carga) e veiculos_nome_unico_sem_caixa, em lower(nome)
--   c4 como dono, inserir "adnews", "PROPMARK" ou "abc da comunicação" dá 23505; um nome novo entra
--   c5 veiculo_por_nome acha o veículo em qualquer caixa e com espaço nas pontas, cria um nome novo uma vez só, segue
--      security invoker com search_path vazio, e ninguém além do dono a executa
--   c6 membro: incluir_materia com o veículo "adnews" grava no 10, e corrigir_materia com "PropMark" move para o 239,
--      sem criar veículo
--   c7 os privilégios de clipping.veiculos não mudaram: RLS ligada e forçada, a política de leitura do membro, a
--      service_role com select, insert e update e nada para anon e authenticated
--   c8 o caminho da carga em Python (PostgREST on_conflict=nome, ON CONFLICT (nome) DO NOTHING), como service_role:
--      o nome que já existe é ignorado, um nome novo entra, e o mesmo nome em outra caixa dá 23505
--   c9 veiculo_por_nome não engole 23505 de outra restrição: com a sequência atrasada (o próximo id já existe), o nome
--      novo dá 23505 da veiculos_pkey, nada é gravado, e não volta id nulo nem o id de outro veículo
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000e0001';
  n int; falhas text; v bigint; v2 bigint; m_id bigint;
  pares constant jsonb := '{"7": 8, "15": 10, "38": 37, "116": 310, "147": 146, "129": 149, "238": 239, "264": 262, "277": 276}';
begin
  -- c1
  falhas := '';
  select count(*) into n from clipping.veiculos;
  if n <> 302 then falhas := falhas || format(' %s veículos;', n); end if;
  if exists (select 1 from clipping.veiculos where id in (7, 15, 38, 116, 147, 129, 238, 264, 277)) then
    falhas := falhas || ' um id que sai ficou;';
  end if;
  select count(*) into n from clipping.veiculos v
    join (values (8, 'ABC da Comunicação'), (10, 'AdNews'), (37, 'Blog do Lago'), (310, 'iG'), (146, 'Jornalistas & Cia'),
                 (149, 'Jornow'), (239, 'Propmark'), (262, 'SEGS'), (276, 'TecFlow')) as f (id, nome)
      on f.id = v.id and f.nome = v.nome;
  if n <> 9 then falhas := falhas || format(' %s dos 9 que ficam com o nome final;', n); end if;
  select count(*) into n from clipping.veiculos where nome = 'Veículo de teste 3 ' || id;
  if n <> 293 then falhas := falhas || format(' %s dos 293 de fora iguais;', n); end if;
  if exists (select 1 from clipping.veiculos group by lower(nome) having count(*) > 1) then
    falhas := falhas || ' nome repetido pela caixa;';
  end if;
  r := r || jsonb_build_object('c1', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c2
  falhas := '';
  select count(*) into n from clipping.materias;
  if n <> 99 then falhas := falhas || format(' %s matérias;', n); end if;
  select count(*) into n from clipping.materias m,
    lateral (select (regexp_match(m.url_canonica, '^https://exemplo3\.test/v([0-9]+)/'))[1]::bigint) as o (id)
   where m.veiculo_id <> coalesce((pares ->> o.id::text)::bigint, o.id);
  if n <> 0 then falhas := falhas || format(' %s matérias fora do veículo esperado;', n); end if;
  select count(*) into n from (
    select v.id, count(m.id) as qtd from clipping.veiculos v left join clipping.materias m on m.veiculo_id = v.id
     where v.id in (8, 10, 37, 310, 146, 149, 239, 262, 276) group by v.id) c
    join (values (8, 24), (10, 5), (37, 2), (310, 12), (146, 4), (149, 8), (239, 19), (262, 13), (276, 2)) as e (id, qtd)
      on e.id = c.id and e.qtd = c.qtd;
  if n <> 9 then falhas := falhas || format(' %s dos 9 com a contagem somada;', n); end if;
  r := r || jsonb_build_object('c2', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c3
  falhas := '';
  if not exists (select 1 from pg_constraint where conrelid = 'clipping.veiculos'::regclass and conname = 'veiculos_nome_unico'
                   and contype = 'u' and pg_get_constraintdef(oid) = 'UNIQUE (nome)') then
    falhas := falhas || ' a restrição do nome exato saiu;';
  end if;
  select count(*) into n from pg_index i where i.indrelid = 'clipping.veiculos'::regclass and i.indisunique
     and not i.indisprimary;
  if n <> 2 or not exists (
      select 1 from pg_indexes where schemaname = 'clipping' and tablename = 'veiculos'
         and indexname = 'veiculos_nome_unico_sem_caixa'
         and indexdef = 'CREATE UNIQUE INDEX veiculos_nome_unico_sem_caixa ON clipping.veiculos USING btree (lower(nome))') then
    falhas := falhas || format(' %s índices únicos além da chave, ou o novo não é em lower(nome);', n);
  end if;
  r := r || jsonb_build_object('c3', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c4
  falhas := '';
  declare
    nome_teste text;
  begin
    foreach nome_teste in array array['adnews', 'PROPMARK', 'abc da comunicação'] loop
      begin
        insert into clipping.veiculos (nome) values (nome_teste);
        falhas := falhas || ' entrou ' || nome_teste || ';';
      exception when unique_violation then null;
      when others then falhas := falhas || ' ' || nome_teste || ' deu ' || sqlstate || ';';
      end;
    end loop;
    insert into clipping.veiculos (nome) values ('Veiculo de teste 3 novo direto');
  exception when others then
    falhas := falhas || ' nome novo deu ' || sqlerrm || ';';
  end;
  r := r || jsonb_build_object('c4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c5
  falhas := '';
  if clipping.veiculo_por_nome('ADNEWS') is distinct from 10 then falhas := falhas || ' ADNEWS;'; end if;
  if clipping.veiculo_por_nome('  propMark ') is distinct from 239 then falhas := falhas || ' propMark;'; end if;
  if clipping.veiculo_por_nome('segs') is distinct from 262 then falhas := falhas || ' segs;'; end if;
  if clipping.veiculo_por_nome('ig') is distinct from 310 then falhas := falhas || ' ig;'; end if;
  v := clipping.veiculo_por_nome('Veiculo de teste 3 Funcao');
  v2 := clipping.veiculo_por_nome('VEICULO DE TESTE 3 FUNCAO');
  if v is null or v is distinct from v2 or v <= 311 then falhas := falhas || format(' nome novo %s e %s;', v, v2); end if;
  select count(*) into n from clipping.veiculos where lower(nome) = 'veiculo de teste 3 funcao';
  if n <> 1 then falhas := falhas || format(' %s linhas do nome novo;', n); end if;
  if not exists (select 1 from pg_proc p where p.oid = 'clipping.veiculo_por_nome(text)'::regprocedure
                   and not p.prosecdef and p.provolatile = 'v' and p.proconfig = array['search_path=""']) then
    falhas := falhas || ' não é security invoker volátil com search_path vazio;';
  end if;
  if exists (select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
              where p.oid = 'clipping.veiculo_por_nome(text)'::regprocedure and a.grantee <> p.proowner) then
    falhas := falhas || ' alguém além do dono executa;';
  end if;
  r := r || jsonb_build_object('c5', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c6
  falhas := '';
  insert into clipping.clientes (marca, nome) values ('teste-clip3', 'Teste clip3');
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-clip3@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-e-1',
     '{"email": "teste-clip3@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());
  select count(*) into n from clipping.veiculos;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    m_id := clipping.incluir_materia('teste-clip3', 'adnews', 'https://exemplo3.test/app/1', 'Matéria pelo app',
                                     '2026-03-01', 'materia');
    perform clipping.corrigir_materia(m_id, 'PropMark', 'https://exemplo3.test/app/1', 'Matéria pelo app',
                                      '2026-03-01', 'materia');
  exception when others then
    falhas := falhas || ' erro: ' || sqlerrm || ';';
  end;
  execute 'reset role';
  if not exists (select 1 from clipping.materias where id = m_id and veiculo_id = 239 and marca = 'teste-clip3') then
    falhas := falhas || ' a matéria não foi para o 239;';
  end if;
  if (select count(*) from clipping.veiculos) <> n then falhas := falhas || ' criou veículo;'; end if;
  r := r || jsonb_build_object('c6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c7
  falhas := '';
  if not exists (select 1 from pg_class where oid = 'clipping.veiculos'::regclass and relrowsecurity and relforcerowsecurity) then
    falhas := falhas || ' RLS;';
  end if;
  if (select count(*) from pg_policies where schemaname = 'clipping' and tablename = 'veiculos') <> 1
     or not exists (select 1 from pg_policies where schemaname = 'clipping' and tablename = 'veiculos'
                      and policyname = 'veiculos_leitura_membro' and cmd = 'SELECT' and roles = '{authenticated}') then
    falhas := falhas || ' política;';
  end if;
  if (select array_agg(privilege_type::text order by privilege_type) from information_schema.role_table_grants
       where table_schema = 'clipping' and table_name = 'veiculos' and grantee = 'service_role')
     is distinct from array['INSERT', 'SELECT', 'UPDATE'] then
    falhas := falhas || ' grants da service_role;';
  end if;
  if exists (select 1 from information_schema.role_table_grants
              where table_schema = 'clipping' and table_name = 'veiculos' and grantee in ('anon', 'authenticated', 'PUBLIC'))
     or exists (select 1 from information_schema.column_privileges
              where table_schema = 'clipping' and table_name = 'veiculos' and grantee in ('anon', 'authenticated', 'PUBLIC')) then
    falhas := falhas || ' anon ou authenticated com privilégio;';
  end if;
  r := r || jsonb_build_object('c7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c8
  falhas := '';
  execute 'set local role service_role';
  begin
    insert into clipping.veiculos (nome) values ('Propmark') on conflict (nome) do nothing;
    insert into clipping.veiculos (nome) values ('Veiculo de teste 3 da carga') on conflict (nome) do nothing;
  exception when others then
    falhas := falhas || ' on conflict (nome) deu ' || sqlstate || ' ' || sqlerrm || ';';
  end;
  begin
    insert into clipping.veiculos (nome) values ('PROPMARK') on conflict (nome) do nothing;
    falhas := falhas || ' PROPMARK entrou;';
  exception when unique_violation then null;
  when others then falhas := falhas || ' PROPMARK deu ' || sqlstate || ';';
  end;
  execute 'reset role';
  if (select count(*) from clipping.veiculos where lower(nome) = 'propmark') <> 1
     or (select count(*) from clipping.veiculos where nome = 'Veiculo de teste 3 da carga') <> 1 then
    falhas := falhas || ' contagem depois do caminho da carga;';
  end if;
  r := r || jsonb_build_object('c8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- c9
  falhas := '';
  perform setval(pg_get_serial_sequence('clipping.veiculos', 'id'), 299);
  declare
    restricao text;
  begin
    v := clipping.veiculo_por_nome('Veiculo de teste 3 sequencia atrasada');
    falhas := falhas || format(' devolveu %s;', v);
  exception when unique_violation then
    get stacked diagnostics restricao = constraint_name;
    if restricao is distinct from 'veiculos_pkey' then
      falhas := falhas || ' 23505 de ' || coalesce(restricao, '?') || ';';
    end if;
  when others then
    falhas := falhas || ' deu ' || sqlstate || ';';
  end;
  perform setval(pg_get_serial_sequence('clipping.veiculos', 'id'), (select max(id) from clipping.veiculos));
  if exists (select 1 from clipping.veiculos where nome = 'Veiculo de teste 3 sequencia atrasada') then
    falhas := falhas || ' gravou;';
  end if;
  r := r || jsonb_build_object('c9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  raise exception 'ENSAIO saas_clipping_3: %', r;
end;
$t$;
