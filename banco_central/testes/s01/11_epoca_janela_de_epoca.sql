\set ON_ERROR_STOP on
-- Grupo da janela de época (MOT-444). Dados inventados.
-- Confere em que grupo cada pessoa cai (antes, contemporâneo, depois, sem ano) nos dois lados de cada corte da
-- janela nova (migração banco_central_epoca_janela_nova), pela entrada e, sem entrada, pela conclusão. Olha as três
-- superfícies que mostram o grupo: a v_fila_direito_usp (coluna epoca), a v_pessoas_completo (coluna epoca) e a aba
-- da fila (v_fila_direito_usp_aba, coluna "Época"). Confere também que a coluna pessoas.direito_usp_epoca, da v0 e
-- sem uso desde a nota v2.2, segue vazia: o grupo vem só das visões.
--
-- Os anos são os de TESTE que o roda.sh põe no lugar dos marcadores (sed do roda.sh), nunca os reais:
--   corte de antes pela entrada, janela nova         -> 1996  (entrada <= 1996: antes)
--   corte de contemporâneo pela entrada, janela nova -> 2008  (entrada <= 2008: contemporâneo; depois disso: depois)
--   corte de antes pela conclusão, janela nova       -> 2002  (sem entrada, conclusão <= 2002: antes)
--   corte de contemporâneo pela conclusão, janela nova -> 2012 (sem entrada, conclusão <= 2012: contemporâneo)
-- Se o sed do roda.sh mudar esses anos, este caso muda junto.

create temp table caso (chave text primary key, ano_inicio smallint, ano_conclusao smallint, com_formacao boolean,
                        fila text, completo text, aba text);
insert into caso values
 -- pela entrada, nos dois lados de cada corte
 ('teste:epoca-e1996', 1996, null, true, 'antes',         'antes',         'antes'),
 ('teste:epoca-e1997', 1997, null, true, 'contemporaneo', 'contemporaneo', 'contemporaneo'),
 ('teste:epoca-e2008', 2008, null, true, 'contemporaneo', 'contemporaneo', 'contemporaneo'),
 ('teste:epoca-e2009', 2009, null, true, 'depois',        'depois',        'depois'),
 -- sem entrada, pela conclusão, nos dois lados de cada corte
 ('teste:epoca-c2002', null, 2002, true, 'antes',         'antes',         'antes'),
 ('teste:epoca-c2003', null, 2003, true, 'contemporaneo', 'contemporaneo', 'contemporaneo'),
 ('teste:epoca-c2012', null, 2012, true, 'contemporaneo', 'contemporaneo', 'contemporaneo'),
 ('teste:epoca-c2013', null, 2013, true, 'depois',        'depois',        'depois'),
 -- com as duas, a entrada decide (a conclusão daria o grupo oposto)
 ('teste:epoca-e2009-c2002', 2009, 2002, true, 'depois', 'depois', 'depois'),
 ('teste:epoca-e1996-c2013', 1996, 2013, true, 'antes',  'antes',  'antes'),
 -- sem ano: a fila diz sem_ano; a v_pessoas_completo não tem "else" (fica nula) e a aba mostra vazio
 ('teste:epoca-sem-ano',      null, null, true,  'sem_ano', null, ''),
 ('teste:epoca-sem-formacao', null, null, false, 'sem_ano', null, '');

insert into banco_central.pessoas (chave, nome)
select chave, 'Pessoa de teste ' || substr(chave, 13) from caso;
insert into banco_central.pessoa_lista (pessoa_id, lista_id)
select p.id, (select id from banco_central.listas where codigo = 'direito_usp')
  from caso c join banco_central.pessoas p on p.chave = c.chave;
insert into banco_central.formacoes (pessoa_id, instituicao, unidade, curso, grau, ano_inicio, ano_conclusao, confirmada, fonte)
select p.id, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao', c.ano_inicio, c.ano_conclusao, true, 'teste'
  from caso c join banco_central.pessoas p on p.chave = c.chave where c.com_formacao;

do $$
declare
  r record; v_pos int; v_n int; v_erros text := '';
begin
  select count(*) into v_n from banco_central.abas_fila a, unnest(a.cabecalhos) h
   where a.visao = 'v_fila_direito_usp_aba' and h like 'Época%';
  if v_n <> 1 then raise exception 'a aba da fila tem % cabeçalhos de Época (esperava 1)', v_n; end if;
  select array_position(a.cabecalhos, h) into v_pos from banco_central.abas_fila a, unnest(a.cabecalhos) h
   where a.visao = 'v_fila_direito_usp_aba' and h like 'Época%';

  for r in
    select c.*, p.direito_usp_epoca,
           (select count(*) from banco_central.v_fila_direito_usp f where f.id = p.id) as n_fila,
           (select f.epoca from banco_central.v_fila_direito_usp f where f.id = p.id) as viu_fila,
           (select count(*) from banco_central.v_pessoas_completo v where v.id = p.id) as n_completo,
           (select v.epoca from banco_central.v_pessoas_completo v where v.id = p.id) as viu_completo,
           (select count(*) from banco_central.v_fila_direito_usp_aba a where a.pessoa_id = p.id) as n_aba,
           (select a.linha ->> (v_pos - 1) from banco_central.v_fila_direito_usp_aba a where a.pessoa_id = p.id) as viu_aba
      from caso c join banco_central.pessoas p on p.chave = c.chave order by c.chave
  loop
    if r.n_fila <> 1 or r.n_completo <> 1 or r.n_aba <> 1 then
      v_erros := v_erros || format(E'\n  %s: linhas na fila %s, na v_pessoas_completo %s, na aba %s (esperava 1 em cada)',
                                   r.chave, r.n_fila, r.n_completo, r.n_aba);
      continue;
    end if;
    if r.viu_fila is distinct from r.fila then
      v_erros := v_erros || format(E'\n  %s: v_fila_direito_usp deu %s, esperava %s', r.chave, coalesce(r.viu_fila, 'nulo'), r.fila);
    end if;
    if r.viu_completo is distinct from r.completo then
      v_erros := v_erros || format(E'\n  %s: v_pessoas_completo deu %s, esperava %s', r.chave, coalesce(r.viu_completo, 'nulo'), coalesce(r.completo, 'nulo'));
    end if;
    if r.viu_aba is distinct from r.aba then
      v_erros := v_erros || format(E'\n  %s: aba da fila deu "%s", esperava "%s"', r.chave, coalesce(r.viu_aba, 'nulo'), r.aba);
    end if;
    if r.direito_usp_epoca is not null then
      v_erros := v_erros || format(E'\n  %s: pessoas.direito_usp_epoca = %s, esperava vazia (v0, sem uso)', r.chave, r.direito_usp_epoca);
    end if;
  end loop;
  if v_erros <> '' then raise exception 'grupo da janela de época errado:%', v_erros; end if;

  select count(*) into v_n from caso;
  raise notice 'janela de época: % pessoas de teste, nos dois lados dos 4 cortes, com o grupo certo na fila, na v_pessoas_completo e na aba', v_n;
end $$;
