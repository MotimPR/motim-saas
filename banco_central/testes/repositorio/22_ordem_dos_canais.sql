\set ON_ERROR_STOP on
-- Ensaio da repositorio_22 (MOT-571, a ordem dos canais de três cadências), nas tabelas, gatilhos e funções reais da
-- cadeia. Quem roda é o ensaio_22.py, num banco descartável, com o caminho da migração em MIGRACAO_22. Nunca rodar no
-- Supabase. Dados inventados; só os ids, os códigos e os passos com copy são os medidos.
--   v1  num banco sem as três cadências, aplica e não muda nada
--   t1 a t7  recusa sem mudar nada: n_toques já preenchido (t1), ordem_canais já preenchida (t2), falta uma das três (t3),
--       não é a principal (t4), a estratégia é outra (t5), excluída (t6) e fechada (t7)
--   t8  copy além do último toque recusa; a mesma copy excluída não atrapalha
--   o1  as três ficam com a ordem do card, e n_toques é o total de toques
--   o2  nada mais muda: as outras colunas, as outras cadências, as copies, as inscrições e os toques
--   o3  na Fila, só muda o canal de quem estava "sem canal"; contagens, datas, passos e a ordem da lista ficam iguais
--   o4  o fim da Direito USP passa a ser o toque 7: quem recebeu o 6 está na Fila, e quem recebeu o 7 terminou
--   o5  a auditoria tem as três linhas, com quem e de onde
--   o6  a cópia diária roda por cima, com o nome da cadência igual e trocado, e não desfaz
--   o7  aplicar de novo dá erro e não muda nada
--   o8  restaurar as três linhas da auditoria devolve as colunas vazias

\set mig `cat "$MIGRACAO_22"`
select set_config('teste.mig', :'mig', false) is not null as lida \gset
\if :lida
\else
  \quit 3
\endif

create temp table casos (k text primary key, v text not null);
create function pg_temp.caso(p_k text, p_ok boolean, p_detalhe text default '') returns void language sql as $$
  insert into casos values (p_k, case when p_ok then 'ok' else 'FALHOU ' || coalesce(p_detalhe, '') end) $$;
-- aplica o arquivo de verdade e devolve 'aplicou' ou o erro
create function pg_temp.aplicar() returns text language plpgsql as $$
begin
  execute current_setting('teste.mig');
  return 'aplicou';
exception when others then return sqlerrm;
end $$;
create function pg_temp.foto() returns jsonb language sql as $$
  select jsonb_build_object('cadencias', (select jsonb_object_agg(id, to_jsonb(c)) from banco_central.cadencias c),
    'resto', md5(concat((select jsonb_agg(to_jsonb(x) order by id) from banco_central.copies x),
                        (select jsonb_agg(to_jsonb(x) order by id) from banco_central.inscricoes x),
                        (select jsonb_agg(to_jsonb(x) order by id) from banco_central.toques x),
                        (select jsonb_agg(to_jsonb(x) order by id) from banco_central.estrategias x)))) $$;
-- estraga uma coisa, aplica, confere o erro e que nada mudou, e desfaz tudo
create function pg_temp.trava(p_k text, p_estrago text, p_erro text) returns void language plpgsql as $$
declare antes jsonb; r text; igual boolean;
begin
  begin
    perform set_config('app.apagar_de_vez', 'on', true);
    execute p_estrago;
    perform set_config('app.apagar_de_vez', '', true);
    antes := pg_temp.foto();
    r := pg_temp.aplicar();
    igual := antes = pg_temp.foto();
    raise exception using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then null;
  end;
  perform pg_temp.caso(p_k, r like p_erro and (igual or p_erro = 'aplicou'), r);
end $$;
create function pg_temp.fila() returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-000000000571", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  select fila into j from cockpit.ler_fila_do_dia('2026-12-15');
  execute 'reset role';
  return j;
end $$;
-- os itens das duas listas, na ordem, sem o canal; e { nome: canal }
create function pg_temp.sem_o_canal(j jsonb) returns jsonb language sql as $$
  select (j - 'vence_hoje' - 'atrasadas') || jsonb_build_object('itens',
    (select jsonb_agg(x - 'canal' order by l, o) from (values (1, j -> 'vence_hoje'), (2, j -> 'atrasadas')) v(l, a),
       jsonb_array_elements(a) with ordinality z(x, o))) $$;
create function pg_temp.canais(j jsonb) returns jsonb language sql as $$
  select jsonb_object_agg(x ->> 'nome', x ->> 'canal') from jsonb_array_elements((j -> 'vence_hoje') || (j -> 'atrasadas')) x $$;

-- v1, antes de existir qualquer cadência
do $$ declare a jsonb := pg_temp.foto(); r text := pg_temp.aplicar(); begin
  perform pg_temp.caso('v1', r = 'aplicou' and a = pg_temp.foto(), r); end $$;

-- Dados -------------------------------------------------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-4000-8000-000000000571', 'teste-571@motim.cc', now(), 'authenticated', 'authenticated');
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
  (gen_random_uuid(), '00000000-0000-4000-8000-000000000571', 'google', 'teste-571',
   '{"email": "teste-571@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now());

insert into banco_central.estrategias (codigo, nome, situacao)
select x, 'Teste ' || x, 'em_andamento' from unnest(array['apas_tech', 'superminas', 'usp_direito_novembro', 'vizinha_teste']) x;
insert into banco_central.cadencias (id, estrategia_id, codigo, nome, situacao) overriding system value
select v.id, e.id, 'principal', 'Cadência ' || v.cod, 'em_andamento'
from (values (11, 'apas_tech'), (12, 'superminas'), (19, 'usp_direito_novembro'), (15, 'vizinha_teste')) v(id, cod)
join banco_central.estrategias e on e.codigo = v.cod;
insert into banco_central.copies (cadencia_id, toque_n, canal, texto)
select c, n, k, 'Texto de teste' from (values
  (11, 1, 'LinkedIn'), (11, 2, 'E-mail'), (11, 3, 'LinkedIn'), (11, 4, 'E-mail'), (11, 5, 'WhatsApp'), (11, 7, 'WhatsApp'),
  (12, 1, 'LinkedIn'), (12, 3, 'LinkedIn'), (12, 4, 'E-mail'), (12, 5, 'WhatsApp'), (12, 7, 'LinkedIn'), (12, 8, 'WhatsApp'),
  (12, 9, 'E-mail'), (12, 11, 'LinkedIn'), (12, 13, 'WhatsApp'), (15, 1, 'E-mail'), (15, 2, 'LinkedIn')) v(c, n, k);

-- quem recebeu até o toque n; "para" é o canal que a Fila mostra depois (nulo = terminou, fora da lista)
create temp table gente (nome text, cad bigint, n int, dia date, de text, para text);
insert into gente values
  ('apas 2', 11, 1, '2026-12-01', 'E-mail', 'E-mail'), ('apas 6', 11, 5, '2026-12-01', 'sem canal', 'E-mail'),
  ('apas 6 parada', 11, 5, '2026-10-01', 'sem canal', 'E-mail'), ('apas 6 vence hoje', 11, 5, '2026-12-08', 'sem canal', 'E-mail'),
  ('apas 7', 11, 6, '2026-12-01', 'WhatsApp', 'WhatsApp'), ('apas terminou', 11, 7, '2026-12-01', null, null),
  ('minas 2', 12, 1, '2026-12-01', 'sem canal', 'E-mail'), ('minas 6', 12, 5, '2026-12-01', 'sem canal', 'Telefone'),
  ('minas 10', 12, 9, '2026-12-01', 'sem canal', 'Telefone'), ('minas 12', 12, 11, '2026-12-01', 'sem canal', 'E-mail'),
  ('minas 13', 12, 12, '2026-12-01', 'WhatsApp', 'WhatsApp'), ('minas terminou', 12, 13, '2026-12-01', null, null),
  ('minas planejado vazio', 12, 9, '2026-12-01', 'sem canal', 'sem canal'), ('minas planejado', 12, 9, '2026-12-01', 'Telefone', 'Telefone'),
  ('usp 1', 19, 0, '2026-12-01', 'sem canal', 'LinkedIn'), ('usp 2', 19, 1, '2026-12-01', 'sem canal', 'LinkedIn'),
  ('vizinha 2', 15, 1, '2026-12-01', 'LinkedIn', 'LinkedIn'), ('vizinha terminou', 15, 2, '2026-12-01', null, null);
create procedure pg_temp.semear(p_nome text, p_cad bigint, p_n int, p_dia date) language plpgsql as $$
declare i bigint;
begin
  insert into banco_central.pessoas (chave, nome) values ('linkedin:teste-571-' || replace(p_nome, ' ', '-'), p_nome) returning id into i;
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, andamento)
  values (p_cad, i, 'linkedin:teste-571-' || replace(p_nome, ' ', '-'), 'Em trabalho') returning id into i;
  insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em)
  values (i, p_n, 'LinkedIn', 'enviado', p_dia + time '15:00' at time zone 'UTC');
end $$;
do $$ declare g record; begin
  for g in select * from gente loop call pg_temp.semear(g.nome, g.cad, g.n, g.dia); end loop;
  insert into banco_central.toques (inscricao_id, toque_n, canal, envio, enviado_em)
  select i.id, 10, case p.nome when 'minas planejado' then 'Telefone' end, 'planejado', '2026-12-07 15:00+00'
  from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id where p.nome like 'minas planejado%';
end $$;

-- As travas ---------------------------------------------------------------------------------------------------------
select pg_temp.trava('t1', 'update banco_central.cadencias set n_toques = 13 where id = 12', '%a cadência 12 não está como medido%');
select pg_temp.trava('t2', 'update banco_central.cadencias set ordem_canais = ''{}'' where id = 19', '%a cadência 19 não está como medido%');
select pg_temp.trava('t3', 'delete from banco_central.toques where inscricao_id in (select id from banco_central.inscricoes where cadencia_id = 19);
  delete from banco_central.inscricoes where cadencia_id = 19; delete from banco_central.cadencias where id = 19', '%a cadência 19 não está como medido%');
select pg_temp.trava('t4', 'update banco_central.cadencias set codigo = ''outra'' where id = 11', '%a cadência 11 não está como medido%');
select pg_temp.trava('t5', 'update banco_central.estrategias set codigo = ''trocada'' where codigo = ''superminas''', '%a cadência 12 não está como medido%');
select pg_temp.trava('t6', 'update banco_central.cadencias set excluido_em = now() where id = 19', '%a cadência 19 não está como medido%');
select pg_temp.trava('t7', 'update banco_central.cadencias set fechada_em = now() where id = 11', 'Cadência fechada%');
select pg_temp.trava('t8', 'insert into banco_central.copies (cadencia_id, toque_n, canal) values (11, 8, ''E-mail'')', '%a cadência 11 tem copy além do toque 7%');
select pg_temp.trava('t8b', 'insert into banco_central.copies (cadencia_id, toque_n, canal, excluido_em) values (11, 8, ''E-mail'', now())', 'aplicou');

-- A gravação --------------------------------------------------------------------------------------------------------
create temp table antes as select pg_temp.foto() foto, pg_temp.fila() fila;
do $$ declare r text := pg_temp.aplicar(); begin perform pg_temp.caso('aplica', r = 'aplicou', r); end $$;
create temp table depois as select pg_temp.foto() foto, pg_temp.fila() fila;

select pg_temp.caso('o1', count(*) = 3 and bool_and(n_toques = total and array_to_string(ordem_canais, ' ') = ordem), string_agg(id || ' ' || n_toques, ', '))
from banco_central.cadencias join (values
  (11, 7, 'LinkedIn E-mail LinkedIn E-mail WhatsApp E-mail WhatsApp'),
  (12, 13, 'LinkedIn E-mail LinkedIn E-mail WhatsApp Telefone LinkedIn WhatsApp E-mail Telefone LinkedIn E-mail WhatsApp'),
  (19, 7, 'LinkedIn LinkedIn E-mail WhatsApp LinkedIn E-mail LinkedIn')) v(cad, total, ordem) on cad = id;

select pg_temp.caso('o2', a.foto -> 'resto' = d.foto -> 'resto' and a.foto #> '{cadencias,15}' = d.foto #> '{cadencias,15}'
  and (select bool_and((a.foto #> array['cadencias', k]) - m = (d.foto #> array['cadencias', k]) - m)
       from unnest(array['11', '12', '19']) k, (values (array['ordem_canais', 'n_toques', 'atualizado_em', 'atualizado_por'])) v(m)))
from antes a, depois d;

select pg_temp.caso('o3', pg_temp.sem_o_canal(a.fila) = pg_temp.sem_o_canal(d.fila)
  and pg_temp.canais(a.fila) = (select jsonb_object_agg(nome, de) from gente where de is not null)
  and pg_temp.canais(d.fila) = (select jsonb_object_agg(nome, para) from gente where para is not null)
  and a.fila #>> '{sem_data_por_motivo,cadencia_terminada}' = '3' and jsonb_array_length(a.fila -> 'vence_hoje') = 1,
  concat(a.fila -> 'contagens', d.fila -> 'contagens', pg_temp.canais(d.fila)))
from antes a, depois d;

do $$ declare j jsonb; begin
  call pg_temp.semear('usp 7', 19, 6, '2026-12-01');
  call pg_temp.semear('usp terminou', 19, 7, '2026-12-01');
  j := pg_temp.fila();
  perform pg_temp.caso('o4', pg_temp.canais(j) ->> 'usp 7' = 'LinkedIn' and not pg_temp.canais(j) ? 'usp terminou'
    and j #>> '{sem_data_por_motivo,cadencia_terminada}' = '4', j ->> 'sem_data_por_motivo');
end $$;

create temp table trilha as select id, chave, campos_alterados, feito_por, origem from banco_central.auditoria
 where tabela = 'cadencias' and operacao = 'UPDATE' and feito_por = 'migração repositorio_22 (MOT-571)';
select pg_temp.caso('o5', count(*) = 3 and bool_and(origem = 'repositorio_22: ordem dos canais'
  and campos_alterados @> array['n_toques', 'ordem_canais'] and campos_alterados <@ array['n_toques', 'ordem_canais', 'atualizado_em', 'atualizado_por']), string_agg(campos_alterados::text, ' '))
from trilha;

do $$
declare a jsonb := pg_temp.foto() -> 'cadencias'; nome text; r jsonb; n int;
begin
  foreach nome in array array['Cadência apas_tech', 'Nome trocado na Central'] loop
    r := banco_central.carga_central_diaria(jsonb_build_object(
      'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'apas_tech', 'nome', 'Teste apas_tech', 'situacao', 'em_andamento', 'aba_central', 'apas')),
      'abas_lidas', jsonb_build_array('apas'), 'fotos', '[]'::jsonb,
      'abas', jsonb_build_array(jsonb_build_object('estrategia', 'apas_tech', 'cadencia_padrao', nome, 'copies', '[]'::jsonb,
        'inscricoes', jsonb_build_array(jsonb_build_object('cadencia', nome, 'nome', 'Pessoa da carga', 'empresa', 'Empresa Teste',
          'slug', 'teste-571-carga', 'linkedin_url', 'https://www.linkedin.com/in/teste-571-carga', 'andamento', 'Em trabalho', 'ref', 'apas!C1', 'toques', '[]'::jsonb))))), 'teste MOT-571');
  end loop;
  select count(*) into n from banco_central.inscricoes where cadencia_id = 11 and chave_contato = 'linkedin:teste-571-carga';
  perform pg_temp.caso('o6', n = 1 and a = pg_temp.foto() -> 'cadencias', n || ' ' || r::text);
end $$;

do $$ declare a jsonb := pg_temp.foto(); r text := pg_temp.aplicar(); begin
  perform pg_temp.caso('o7', r like '%a cadência 11 não está como medido%' and a = pg_temp.foto(), r); end $$;

do $$ declare x bigint; begin
  for x in select id from trilha loop perform banco_central.restaurar(x); end loop;
  perform pg_temp.caso('o8', (select count(*) from banco_central.cadencias where id in (11, 12, 19) and ordem_canais is null and n_toques is null) = 3);
end $$;

select 'ENSAIO repositorio_22: ' || jsonb_object_agg(k, v)::text from casos;
