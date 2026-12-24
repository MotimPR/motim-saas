\set ON_ERROR_STOP on
-- Ensaio da lgpd_2 (MOT-573), com as tabelas, os gatilhos e as funções reais da cadeia: restaurar, juntar_pessoas e
-- apagar_pessoa_lgpd. Quem roda é o ensaio_2.py, num banco descartável, com o caminho da migração em MIGRACAO_LGPD_2. Nunca
-- rodar no Supabase. Dados inventados.
-- Cada texto gravado leva uma marca: tabela, caso e pessoa. Pessoa a = a que será excluída; c = um registro juntado a ela;
-- b = outra pessoa, com tudo igual.
--   a0  controle negativo: com a função de antes, todas as marcas dos casos vivo e desfeito ficam na auditoria
--   Depois da migração, para a e c, a contagem é 0 na auditoria e nas tabelas:
--   vivo_*      a filha foi desfeita e o pai (inscrição, sinal ou relacionamento) continua no banco
--   desfeito_*  a filha e o pai foram desfeitos
--   chave_*     a inscrição sem pessoa, só com a chave dela (em outra grafia), foi desfeita com as filhas
--   normal      nada foi desfeito
--   b1  outra pessoa: tudo o que era dela continua, na auditoria e nas tabelas
--   b2 a b4  o pai já foi da pessoa e passou para outra: as filhas ficam. Pai no banco (b2); desfeito quando já era da outra
--       (b3); desfeito quando era da pessoa, devolvido e passado para a outra (b4)
--   b5  o toque e o relacionamento de outra pessoa que só apontam para o sinal e a inscrição dela continuam na auditoria
--   b6  a filha que passou da pessoa para a outra: a linha viva fica igual, saem as linhas da auditoria que citam a
--       pessoa (a inclusão e a troca, inteiras) e fica a edição feita depois, já só da outra
--   b7  o pai desfeito duas vezes: a primeira quando era da pessoa, a última quando já era da outra. As filhas da outra ficam
--   b8 a b11  a inscrição achada só pela chave, com filhas da outra que ficam: já é da outra e tem a chave dela (b8); saiu só
--       com a chave, voltou e passou para a outra, desfeita de novo (b9) ou no banco (b10); e-mail compartilhado, que só o
--       histórico liga a ela (b11)
--   s1  a parte de operação do S10 desfeita volta em citacoes_para_revisar
--   f1  dono, grants, security definer, search_path e campos da resposta iguais aos de antes
--   f2  aplicar de novo dá erro e não muda a função; f3  outro dono é recusado
--   f4  outra versão da função é recusada; f5  o arquivo com CRLF, em que o trecho não casa, é recusado

\set mig `cat "$MIGRACAO_LGPD_2"`
select set_config('teste.mig', :'mig', false) is not null as lida \gset
\if :lida
\else
  \quit 3
\endif

create temp table casos (k text primary key, v text not null);
create function pg_temp.caso(p_k text, p_ok boolean, p_detalhe text default '') returns void language sql as $$
  insert into casos values (p_k, case when p_ok then 'ok' else 'FALHOU ' || coalesce(p_detalhe, '') end) $$;
create function pg_temp.aplicar() returns text language plpgsql as $$
begin
  execute current_setting('teste.mig');
  return 'aplicou';
exception when others then return sqlerrm;
end $$;

-- As peças ----------------------------------------------------------------------------------------------------------
create function pg_temp.pessoa(k text, p_nome text) returns bigint language sql as $$
  insert into banco_central.pessoas (chave, nome, linkedin_url) values ('linkedin:lgpd2-' || k, p_nome, 'https://www.linkedin.com/in/lgpd2-' || k) returning id $$;
create temp table gente (k text primary key, id bigint);
insert into gente values ('a', pg_temp.pessoa('a', 'Fulana Primeira')), ('b', pg_temp.pessoa('b', 'Beltrana Segunda')), ('c', pg_temp.pessoa('c', 'Sicrana Terceira'));
create function pg_temp.id(p_k text) returns bigint language sql as $$ select id from gente where k = p_k $$;
insert into banco_central.estrategias (codigo, nome) values ('lgpd2', 'Teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome) select id, 'principal', 'Teste' from banco_central.estrategias where codigo = 'lgpd2';

create function pg_temp.pai(p_tipo text, p_pessoa bigint, p_chave text) returns bigint language plpgsql as $$
declare i bigint;
begin
  if p_tipo = 'inscricoes' then
    insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato)
    select id, p_pessoa, p_chave from banco_central.cadencias where nome = 'Teste' returning id into i;
  elsif p_tipo = 'sinais' then
    insert into banco_central.sinais (pessoa_id, tipo, fonte) values (p_pessoa, 'outro', 'manual') returning id into i;
  else
    -- um relacionamento ativo por pessoa e estratégia: cada um ganha a sua
    insert into banco_central.estrategias (codigo, nome) values ('lgpd2-' || gen_random_uuid(), 'Teste') returning id into i;
    insert into banco_central.relacionamentos (pessoa_id, estrategia_id, situacao) values (p_pessoa, i, 'historico') returning id into i;
  end if;
  return i;
end $$;
-- cria uma filha de cada tabela ligada ao pai e devolve { tabela: id }
create function pg_temp.filhas(p_tipo text, p_pai bigint, p_marca text) returns jsonb language plpgsql as $$
declare t bigint; r bigint; u bigint;
begin
  if p_tipo = 'inscricoes' then
    insert into banco_central.toques (inscricao_id, texto) values (p_pai, 'marca:toques:' || p_marca || ';') returning id into t;
    insert into banco_central.respostas (inscricao_id, tipo, resumo) values (p_pai, 'humana', 'marca:respostas:' || p_marca || ';') returning id into r;
    insert into banco_central.reunioes (inscricao_id, situacao, responsavel) values (p_pai, 'marcada', 'marca:reunioes:' || p_marca || ';') returning id into u;
    return jsonb_build_object('toques', t, 'respostas', r, 'reunioes', u);
  elsif p_tipo = 'sinais' then
    insert into banco_central.sinal_evidencias (sinal_id, fonte, trecho) values (p_pai, 'manual', 'marca:sinal_evidencias:' || p_marca || ';') returning id into t;
    insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (p_pai, 'email', 'marca:sinal_rascunhos:' || p_marca || ';') returning id into r;
    return jsonb_build_object('sinal_evidencias', t, 'sinal_rascunhos', r);
  end if;
  insert into banco_central.relacionamento_interacoes (relacionamento_id, resumo) values (p_pai, 'marca:relacionamento_interacoes:' || p_marca || ';') returning id into t;
  return jsonb_build_object('relacionamento_interacoes', t);
end $$;
-- desfaz a última operação daquele tipo na linha, com a função de verdade
create function pg_temp.desfazer(p_tabela text, p_id bigint, p_operacao text default 'INSERT') returns void language plpgsql as $$
begin
  perform banco_central.restaurar((select max(id) from banco_central.auditoria
                                    where tabela = p_tabela and chave ->> 'id' = p_id::text and operacao = p_operacao), 'teste');
end $$;
create function pg_temp.desfazer_filhas(p_filhas jsonb) returns void language plpgsql as $$
declare f record;
begin
  for f in select * from jsonb_each_text(p_filhas) loop perform pg_temp.desfazer(f.key, f.value::bigint); end loop;
end $$;
create function pg_temp.passar(p_tipo text, p_id bigint, p_para bigint) returns void language plpgsql as $$
begin execute format('update banco_central.%I set pessoa_id = $1 where id = $2', p_tipo) using p_para, p_id; end $$;

-- { marca: linhas }, na auditoria e nas tabelas
create function pg_temp.marcas() returns table (marca text, tabela text, caso text, quem text, linhas bigint, vivas bigint) language sql as $$
  select m, split_part(m, ':', 1), split_part(m, ':', 2), split_part(m, ':', 3), count(*), count(*) filter (where viva)
  from (select substring(coalesce(antes::text, '') || coalesce(depois::text, '') from 'marca:([^;]+);') m, false viva from banco_central.auditoria
        union all select substring(texto from 'marca:([^;]+);'), true from banco_central.toques
        union all select substring(resumo from 'marca:([^;]+);'), true from banco_central.respostas
        union all select substring(responsavel from 'marca:([^;]+);'), true from banco_central.reunioes
        union all select substring(trecho from 'marca:([^;]+);'), true from banco_central.sinal_evidencias
        union all select substring(texto from 'marca:([^;]+);'), true from banco_central.sinal_rascunhos
        union all select substring(resumo from 'marca:([^;]+);'), true from banco_central.relacionamento_interacoes
        union all select substring(contexto from 'marca:([^;]+);'), true from banco_central.relacionamentos) z
  where m is not null group by m $$;

create temp table trocadas (tabela text, id bigint, viva jsonb);
create function pg_temp.linha(p_tabela text, p_id bigint) returns jsonb language plpgsql as $$
declare r jsonb;
begin execute format('select to_jsonb(x) from banco_central.%I x where id = $1', p_tabela) into r using p_id; return r; end $$;
-- Os casos ----------------------------------------------------------------------------------------------------------
do $$
declare g record; t text; p bigint; f jsonb; a bigint := pg_temp.id('a'); b bigint := pg_temp.id('b');
begin
  for g in select * from gente loop
    foreach t in array array['inscricoes', 'sinais', 'relacionamentos'] loop
      p := pg_temp.pai(t, g.id, 'nome:vivo|' || g.k);
      perform pg_temp.desfazer_filhas(pg_temp.filhas(t, p, 'vivo:' || g.k));
      perform pg_temp.filhas(t, p, 'normal:' || g.k);
      p := pg_temp.pai(t, g.id, 'nome:desfeito|' || g.k);
      f := pg_temp.filhas(t, p, 'desfeito:' || g.k);
      if t <> 'sinais' then perform pg_temp.desfazer_filhas(f); end if;   -- as do sinal saem em cascata com ele
      perform pg_temp.desfazer(t, p);
    end loop;
    p := pg_temp.pai('inscricoes', null, ' LinkedIn:LGPD2-' || upper(g.k));
    perform pg_temp.desfazer_filhas(pg_temp.filhas('inscricoes', p, 'chave:' || g.k));
    perform pg_temp.desfazer('inscricoes', p);
  end loop;

  foreach t in array array['inscricoes', 'sinais', 'relacionamentos'] loop
    p := pg_temp.pai(t, a, 'nome:b2|x');
    perform pg_temp.passar(t, p, b);
    perform pg_temp.desfazer_filhas(pg_temp.filhas(t, p, 'b2:outra'));
    p := pg_temp.pai(t, a, 'nome:b3|x');
    perform pg_temp.passar(t, p, b);
    f := pg_temp.filhas(t, p, 'b3:outra');
    if t <> 'sinais' then perform pg_temp.desfazer_filhas(f); end if;
    perform pg_temp.desfazer(t, p);
    p := pg_temp.pai(t, a, 'nome:b4|x');
    perform pg_temp.desfazer(t, p);
    perform pg_temp.desfazer(t, p, 'DELETE');
    perform pg_temp.passar(t, p, b);
    perform pg_temp.desfazer_filhas(pg_temp.filhas(t, p, 'b4:outra'));
    p := pg_temp.pai(t, a, 'nome:b7|x');
    perform pg_temp.desfazer(t, p);
    perform pg_temp.desfazer(t, p, 'DELETE');
    perform pg_temp.passar(t, p, b);
    f := pg_temp.filhas(t, p, 'b7:outra');
    if t <> 'sinais' then perform pg_temp.desfazer_filhas(f); end if;
    perform pg_temp.desfazer(t, p);
  end loop;

  -- b8 a b11: a inscrição achada só pela chave
  p := pg_temp.pai('inscricoes', b, 'linkedin:lgpd2-a');
  perform pg_temp.desfazer_filhas(pg_temp.filhas('inscricoes', p, 'b8:outra'));
  perform pg_temp.desfazer('inscricoes', p);
  p := pg_temp.pai('inscricoes', null, 'linkedin:lgpd2-a');
  perform pg_temp.desfazer('inscricoes', p);
  perform pg_temp.desfazer('inscricoes', p, 'DELETE');
  perform pg_temp.passar('inscricoes', p, b);
  f := pg_temp.filhas('inscricoes', p, 'b9:outra');
  perform pg_temp.desfazer_filhas(f);
  perform pg_temp.desfazer('inscricoes', p);
  p := pg_temp.pai('inscricoes', null, 'linkedin:lgpd2-a');
  perform pg_temp.desfazer('inscricoes', p);
  perform pg_temp.desfazer('inscricoes', p, 'DELETE');
  perform pg_temp.passar('inscricoes', p, b);
  perform pg_temp.desfazer_filhas(pg_temp.filhas('inscricoes', p, 'b10:outra'));

  insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, emails)
  values ('apollo', 'lgpd2-1', 'linkedin:lgpd2-a', '{marketing@lgpd2.example}'), ('apollo', 'lgpd2-2', 'linkedin:lgpd2-outra', '{marketing@lgpd2.example}');
  p := pg_temp.pai('inscricoes', null, 'email:marketing@lgpd2.example');
  perform pg_temp.desfazer_filhas(pg_temp.filhas('inscricoes', p, 'b11:outra'));
  perform pg_temp.desfazer('inscricoes', p);

  -- b6: a filha muda de pai; os textos ficam sem a marca, para não entrar nas contagens de cima
  for g in select * from (values ('toques', 'inscricoes', 'inscricao_id', 'texto'), ('respostas', 'inscricoes', 'inscricao_id', 'resumo'),
      ('reunioes', 'inscricoes', 'inscricao_id', 'responsavel'), ('sinal_evidencias', 'sinais', 'sinal_id', 'trecho'),
      ('sinal_rascunhos', 'sinais', 'sinal_id', 'texto'), ('relacionamento_interacoes', 'relacionamentos', 'relacionamento_id', 'resumo')) x(tab, pai, col, txt) loop
    p := (pg_temp.filhas(g.pai, pg_temp.pai(g.pai, a, 'nome:b6|' || g.tab), 'x:x') ->> g.tab)::bigint;
    execute format('update banco_central.%I set %I = $1, %I = $2 where id = $3', g.tab, g.col, g.txt) using pg_temp.pai(g.pai, b, 'nome:b6b|' || g.tab), 'troca', p;
    execute format('update banco_central.%I set %I = $1 where id = $2', g.tab, g.txt) using 'só da outra', p;
    insert into trocadas values (g.tab, p, pg_temp.linha(g.tab, p));
  end loop;

  insert into banco_central.toques (inscricao_id, sinal_id, texto)
  values (pg_temp.pai('inscricoes', b, 'nome:b5|x'), pg_temp.pai('sinais', a, null), 'marca:toques:b5:outra;');
  insert into banco_central.relacionamentos (pessoa_id, inscricao_id, situacao, contexto)
  values (b, pg_temp.pai('inscricoes', a, 'nome:b5|a'), 'historico', 'marca:relacionamentos:b5:outra;');

  insert into banco_central.s10_operacoes (chave, familia, empresa_chave, classificacao_origem, confianca, data_primeira_materia, regra_versao)
  values ('lgpd2', 'investimento', 'lgpd2', 'dito', 'alta', '2026-12-01', 'teste') returning id into p;
  insert into banco_central.s10_operacao_partes (operacao_id, papel, nome, nome_chave, linkedin_url)
  values (p, 'captou', 'Parte de teste', 'parte de teste', 'https://www.linkedin.com/in/lgpd2-a') returning id into p;
  perform pg_temp.desfazer('s10_operacao_partes', p);
  perform banco_central.juntar_pessoas(a, pg_temp.id('c'), 'teste', 'teste');
end $$;

create temp table estado (quando text, marca text, tabela text, caso text, quem text, linhas bigint, vivas bigint);
create temp table funcao (quando text, v jsonb, d text);
create function pg_temp.fotografar(p_quando text) returns void language sql as $$
  insert into estado select p_quando, m.* from pg_temp.marcas() m;
  insert into funcao select p_quando, to_jsonb(p) - 'prosrc' - 'oid', pg_get_functiondef(p.oid)
    from pg_catalog.pg_proc p where p.oid = 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure $$;
select pg_temp.fotografar('inicio');

-- a0: a função de antes, desfeita no fim
create temp table volta (quando text, r jsonb);
do $$
declare r jsonb; e jsonb;
begin
  begin
    r := banco_central.apagar_pessoa_lgpd(pg_temp.id('a'), 'teste', 'teste');
    select jsonb_agg(to_jsonb(m)) into e from pg_temp.marcas() m;
    raise exception using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then null;
  end;
  insert into volta values ('antes', r);
  insert into estado select 'antes', x.* from jsonb_to_recordset(e) x(marca text, tabela text, caso text, quem text, linhas bigint, vivas bigint);
end $$;
select pg_temp.caso('a0', count(*) = 30 and count(distinct tabela) = 6, count(*) || ' marcas: ' || string_agg(marca, ' '))
from estado where quando = 'antes' and quem in ('a', 'c');

-- f3: outro dono é recusado
do $$
declare r text;
begin
  begin
    create role lgpd2_outro;
    execute 'alter function banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[]) owner to lgpd2_outro';
    r := pg_temp.aplicar();
    raise exception using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then null;
  end;
  perform pg_temp.caso('f3', r like '%aplique como o dono%', r);
end $$;

-- f4 e f5: outra versão da função, e o trecho que não casa
do $$
declare r text;
begin
  begin
    execute replace(pg_get_functiondef('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure), '-- 8. Apaga', '-- 8. apaga');
    r := pg_temp.aplicar();
    raise exception using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then null;
  end;
  perform pg_temp.caso('f4', r like '%não é a versão conferida%', r);
  begin
    execute replace(current_setting('teste.mig'), E'\n', E'\r\n');
    r := 'aplicou';
    raise exception using errcode = 'ZZ999';
  exception when sqlstate 'ZZ999' then null; when others then r := sqlerrm;
  end;
  perform pg_temp.caso('f5', r like '%não aparece uma vez só%', r);
end $$;
do $$ declare r text := pg_temp.aplicar(); begin perform pg_temp.caso('aplica', r = 'aplicou', r); end $$;
insert into volta select 'depois', banco_central.apagar_pessoa_lgpd(pg_temp.id('a'), 'teste', 'teste');
select pg_temp.fotografar('depois');

select pg_temp.caso(i.caso || '_' || i.tabela, count(*) = 2 and sum(coalesce(d.linhas, 0)) = 0, string_agg(d.marca || ' ' || d.linhas, ', '))
from estado i left join estado d on d.quando = 'depois' and d.marca = i.marca
where i.quando = 'inicio' and i.quem in ('a', 'c') and i.caso <> 'normal' group by i.caso, i.tabela;
select pg_temp.caso('normal', count(*) = 12 and sum(coalesce(d.linhas, 0)) = 0, string_agg(d.marca, ', '))
from estado i left join estado d on d.quando = 'depois' and d.marca = i.marca
where i.quando = 'inicio' and i.quem in ('a', 'c') and i.caso = 'normal';
-- o que é da outra fica com as mesmas linhas; no b5 entra 1 linha de auditoria a mais, a do ponteiro que a função tira
select pg_temp.caso(x.k, count(*) = x.n and bool_and(coalesce(d.linhas, 0) = i.linhas + case when i.caso = 'b5' then 1 else 0 end and coalesce(d.vivas, 0) = i.vivas),
                    count(*) || ' marcas; ' || string_agg(i.marca || ' ' || i.linhas || '>' || coalesce(d.linhas, 0), ', '))
from (values ('b1', 'b', null, 21), ('b2', 'outra', 'b2', 6), ('b3', 'outra', 'b3', 6), ('b4', 'outra', 'b4', 6), ('b5', 'outra', 'b5', 2), ('b7', 'outra', 'b7', 6), ('b8', 'outra', 'b8', 3), ('b9', 'outra', 'b9', 3), ('b10', 'outra', 'b10', 3), ('b11', 'outra', 'b11', 3)) x(k, quem, caso, n)
join estado i on i.quando = 'inicio' and i.quem = x.quem and (x.caso is null or i.caso = x.caso)
left join estado d on d.quando = 'depois' and d.marca = i.marca group by x.k, x.n;

select pg_temp.caso('b6', count(*) = 6 and bool_and(viva is not null and viva = pg_temp.linha(tabela, id) and linhas = 1 and so_da_outra), string_agg(tabela || ' ' || linhas, ', '))
from (select t.*, (select count(*) from banco_central.auditoria x where x.tabela = t.tabela and x.chave ->> 'id' = t.id::text) linhas,
        exists (select 1 from banco_central.auditoria x where x.tabela = t.tabela and x.chave ->> 'id' = t.id::text and x.operacao = 'UPDATE'
                and x.antes::text like '%"troca"%' and x.depois::text like '%"só da outra"%') so_da_outra from trocadas t) z;
select pg_temp.caso('s1', r #> '{citacoes_para_revisar,auditoria,ids}' @> (select jsonb_agg(id) from banco_central.auditoria where tabela = 's10_operacao_partes')
  and (select count(*) from banco_central.auditoria where tabela = 's10_operacao_partes') = 2, r ->> 'citacoes_para_revisar')
from volta where quando = 'depois';
select pg_temp.caso('f1', i.v = d.v and i.d <> d.d and (a.r - 'auditoria_limpa') = (z.r - 'auditoria_limpa')
  and (z.r ->> 'auditoria_limpa')::int > (a.r ->> 'auditoria_limpa')::int, a.r::text || z.r::text)
from funcao i, funcao d, volta a, volta z where i.quando = 'inicio' and d.quando = 'depois' and a.quando = 'antes' and z.quando = 'depois';
do $$ declare r text := pg_temp.aplicar(); begin
  perform pg_temp.caso('f2', r like '%já aplicada%' and (select d from funcao where quando = 'depois')
    = pg_get_functiondef('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure), r); end $$;

select 'ENSAIO lgpd_2: ' || jsonb_object_agg(k, v)::text from casos;
