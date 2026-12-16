-- Ensaio da migração saas_geo_2_toda_coleta_em_respostas (MOT-418): a chave única de geo.respostas inclui a hora da
-- coleta. Para repetir num banco com a migração: rodar este arquivo numa chamada só; o raise do fim desfaz tudo e
-- devolve o resultado de cada caso. Usa só a marca de teste "teste-saas-geo-2". Grava como service_role, o papel da
-- chave da rodada.
--
-- Resultado esperado (cada chave "ok" quando o caso passa; o raise devolve o jsonb inteiro):
--   g1 a restrição respostas_unica tem exatamente (rodada_id, motor, prompt_id, coletado_em), e não sobra outra
--      restrição única em geo.respostas além da chave primária
--   g2 duas coletas da mesma pergunta e motor, em horas diferentes, entram as duas
--   g3 a mesma coleta de novo (mesma hora, escrita em outro fuso), com o conflito que o gravador pede, não duplica e
--      não muda a linha que já está lá
--   g4 o insert sem on conflict da mesma coleta dá unique_violation (a restrição existe de fato)
--   g5 as fontes de cada coleta ficam presas a ela: a mesma posição em coletas diferentes não conflita
do $t$
declare
  r jsonb := '{}'::jsonb;
  v_rodada bigint; v_a bigint; v_b bigint;
  n int; v_texto text;
begin
  -- g1: a forma da restrição
  r := r || jsonb_build_object('g1', case when (
      select array_agg(a.attname::text order by k.ord)
      from pg_constraint c
      cross join lateral unnest(c.conkey) with ordinality as k(attnum, ord)
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.attnum
      where c.conrelid = 'geo.respostas'::regclass and c.conname = 'respostas_unica' and c.contype = 'u'
    ) = array['rodada_id', 'motor', 'prompt_id', 'coletado_em']
    and (select count(*) from pg_constraint where conrelid = 'geo.respostas'::regclass and contype = 'u') = 1
    then 'ok' else 'FALHOU' end);

  execute 'set local role service_role';
  insert into geo.rodadas (marca, rodada) values ('teste-saas-geo-2', '2026-12-16') returning id into v_rodada;

  -- g2: duas coletas da mesma pergunta
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (v_rodada, 'claude', 'p01', '2026-12-16T03:12:00+00:00', 'ok', 'COLETA-A', '{}')
    returning id into v_a;
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (v_rodada, 'claude', 'p01', '2026-12-16T15:40:00-03:00', 'ok', 'COLETA-B', '{}')
    returning id into v_b;
  select count(*) into n from geo.respostas where rodada_id = v_rodada;
  r := r || jsonb_build_object('g2', case when n = 2 then 'ok' else format('FALHOU: %s linhas', n) end);

  -- g3: a mesma coleta, em outro fuso, com o conflito do gravador (on conflict do nothing)
  insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, texto, registro)
    values (v_rodada, 'claude', 'p01', '2026-12-16T00:12:00-03:00', 'ok', 'OUTRO-TEXTO', '{}')
    on conflict (rodada_id, motor, prompt_id, coletado_em) do nothing;
  select count(*) into n from geo.respostas where rodada_id = v_rodada;
  select texto into v_texto from geo.respostas where id = v_a;
  r := r || jsonb_build_object('g3', case when n = 2 and v_texto = 'COLETA-A' then 'ok'
                                     else format('FALHOU: %s linhas, texto %s', n, v_texto) end);

  -- g4: sem on conflict, a mesma coleta é recusada
  begin
    insert into geo.respostas (rodada_id, motor, prompt_id, coletado_em, desfecho, registro)
      values (v_rodada, 'claude', 'p01', '2026-12-16T03:12:00Z', 'ok', '{}');
    r := r || jsonb_build_object('g4', 'FALHOU: entrou');
  exception when unique_violation then
    r := r || jsonb_build_object('g4', 'ok');
  end;

  -- g5: as fontes de cada coleta
  insert into geo.fontes (resposta_id, posicao, url) values (v_a, 1, 'https://a.invalid/1'), (v_b, 1, 'https://b.invalid/1')
    on conflict (resposta_id, posicao) do nothing;
  select count(*) into n from geo.fontes where resposta_id in (v_a, v_b);
  r := r || jsonb_build_object('g5', case when n = 2 then 'ok' else format('FALHOU: %s fontes', n) end);

  execute 'reset role';
  raise exception 'ENSAIO saas_geo_2: %', r;
end
$t$;
