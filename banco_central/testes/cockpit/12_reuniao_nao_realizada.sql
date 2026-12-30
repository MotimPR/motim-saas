\set ON_ERROR_STOP on
-- Ensaio da cockpit_12 (MOT-569, a reunião que não aconteceu), nas tabelas, visões e gatilhos reais da cadeia inteira. Quem
-- roda é o ensaio_12.py, num banco descartável, depois das funções de apoio do 9_escolher_aberturas.sql. Nunca rodar no
-- Supabase. Dados inventados.
-- A Fila só lê até hoje. Para ver o dia da retomada chegar, o caso grava pela função e depois recua o dia no banco (recuar).
--   m1  "não compareceu", com o relacionamento em Com Vendas: a situação da reunião, o próximo passo e o dia entram juntos,
--       e nenhuma outra coluna nem linha muda
--   m2  "cancelada" e "não compareceu", de cada situação da reunião e do relacionamento; o mês de retomada sai
--   m3  valor fora do aceito é 22023, sem o texto digitado, e nada muda; nos limites, grava
--   m4  situação da reunião ou versão do relacionamento velha é PT409, e nenhuma das duas gravações fica; o segundo envio também
--   m5  reunião ou relacionamento inexistente, nulo, excluído ou de outra inscrição dão o mesmo P0002, e nada muda, também
--       quando a pessoa do relacionamento já voltaria à Fila por outra falta
--   m6  quando a pessoa não voltaria à Fila (reunião mais nova, outra em agendamento sem data, inscrição excluída, cadência
--       excluída, inscrição de outra pessoa), P0002 e nada muda; desfeito o motivo, grava
--   m7  se uma das duas gravações falha, a outra é desfeita
--   m8  "não compareceu" numa reunião de um dia que ainda não chegou, em Brasília, é 22023 e nada muda, também para a pessoa
--       bloqueada; a de hoje até as 23h59, a sem data e a "cancelada" de qualquer dia gravam; com a situação velha, PT409
--   b1 a b8  pessoa bloqueada: a reunião é marcada, o próximo passo não é gravado, e ela não aparece na Fila, nas contagens nem
--       no chat; sem o bloqueio, grava e aparece (controle negativo). opt-out, exclusão marcada, descadastro, recusou,
--       eliminação, "não quero" na própria inscrição, "não quero" pela chave, noutra inscrição, e bloqueio de outra
--       pessoa que é dona da chave de contato da inscrição, como fica depois de uma junção
--   f1  o item da Fila, chave a chave; os outros itens seguem com as 15 chaves
--   f2  o dia: na véspera não aparece, no dia vence, depois atrasa; fim de semana e feriado passam para o dia útil seguinte
--   f3  volta com qualquer andamento e qualquer situação da cadência
--   f4  o dia marcado vale no lugar do toque da cadência, sem repetir a pessoa; sem ele, o toque volta a valer
--   f5  sai da Fila quando o relacionamento muda de situação, perde o dia, fica só com o mês ou é excluído, e quando a reunião
--       muda ou há uma mais nova; sai também da contagem das ativas; com outro dia, aparece no outro dia
--   f10 quem já tem outra reunião em agendamento ou marcada, com ou sem data, ou realizada depois, não volta pela antiga; volta
--       quando a nova também não acontece. A realizada de antes e a excluída não tiram
--   f6  as contagens fecham: ativas = vence_hoje + atrasadas + sem_data + depois_do_dia, e sem_data é a soma dos motivos
--   f7  dois relacionamentos na mesma inscrição: um item só, no dia mais cedo
--   f8  o canal do relacionamento vira o nome que a Fila usa; o próximo passo em branco vem nulo
--   f9  sem nenhum retorno, a Fila, os Relacionamentos e o chat são, letra por letra, os de antes; com retornos, o resto da
--       Fila é o de antes
--   c1  o chat recebe a pessoa e o motivo, sem o texto do próximo passo, na mesma ordem da tela
--   r1  a lista de Relacionamentos traz o id da última reunião, e nulo para quem não tem
--   r2  reunião sem relacionamento: cria pela abertura (cockpit_9), aparece na lista, marca, e a pessoa volta à Fila
--   t1  Painel, funil, atividades e taxas antes e depois; quem a Central diz que gerou reunião continua em "Marcadas"
--   d1  a cópia diária real não desfaz: nem igual, nem com outro andamento e toque novo, nem sem a linha, nem com a cadência
--       encerrada; a pessoa aparece no dia marcado, e não antes
--   a1  anon e service_role são recusados; a2  logado que não é membro, e sem login, também, sem pista do resto
--   a3  quem executa o quê, security definer/invoker, search_path e volatilidade; as tabelas seguem fechadas
--   u1  a auditoria e o carimbo das duas gravações trazem o e-mail de quem marcou e a origem; app.usuario de fora não vale
--   u2  depois da gravação, o e-mail e a origem não ficam na conexão

insert into auth.users (id, email, email_confirmed_at) values
  (public.um()::uuid, 'Qualificadora.Um@motim.cc', now()), (public.dois()::uuid, 'qualificador.dois@motim.cc', now()), (public.fora()::uuid, 'alguem@fora.test', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text, jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id in (public.um()::uuid, public.dois()::uuid, public.fora()::uuid);
insert into banco_central.estrategias (codigo, nome, situacao) values ('E-REU', 'Estratégia de teste', 'em_andamento'), ('E-REU2', 'Outra de teste', 'em_andamento'), ('E-TAX', 'Das taxas', 'em_andamento'), ('E-ABR', 'Da cópia', 'em_andamento');
insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao)
select e.id, v.c, v.c, v.s from (values ('E-REU', 'C-REU', 'em_andamento'), ('E-REU', 'C-ENC', 'encerrada'), ('E-REU', 'C-PAU', 'em_pausa'), ('E-REU', 'C-PLA', 'planejada'), ('E-REU', 'C-FORA', 'em_andamento'),
                                     ('E-REU2', 'C-REU2', 'em_andamento'), ('E-TAX', 'C-TAX', 'em_andamento'), ('E-ABR', 'C-ABR', 'em_andamento')) v(e, c, s) join banco_central.estrategias e on e.codigo = v.e;

create function public.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
-- a última reunião da inscrição, pelo rótulo
-- cada consulta procura a pessoa uma vez só: chamada na comparação, a função roda de novo a cada linha lida
create or replace function public.rel(p_rotulo text) returns bigint language sql as $$
  select r.id from banco_central.relacionamentos r where r.inscricao_id = (select public.insc(p_rotulo)) and r.excluido_em is null $$;
create function public.reu(p_rotulo text) returns bigint language sql as $$
  select m.id from banco_central.v_reunioes m where m.inscricao_id = (select public.insc(p_rotulo)) order by m.data_reuniao desc nulls last, m.id desc limit 1 $$;
create function public.sit(p_rotulo text) returns text language sql as $$ select m.situacao from banco_central.reunioes m where m.id = (select public.reu(p_rotulo)) $$;
create function public.fotos() returns text language sql as $$
  select md5(concat((select jsonb_agg(to_jsonb(r) order by r.id) from banco_central.relacionamentos r), (select jsonb_agg(to_jsonb(m) order by m.id) from banco_central.reunioes m))) $$;
-- pessoa, inscrição, reunião e relacionamento
create function public.montar(p_rotulo text, p_reuniao text default 'marcada', p_rel text default 'retomar', p_cadencia text default 'C-REU', p_andamento text default 'Reunião marcada', p_gerou text default 'Sim', p_em timestamptz default null)
returns void language plpgsql as $$
declare v_pes bigint := public.nova(p_rotulo, p_cadencia, null);
begin
  update banco_central.inscricoes set andamento = p_andamento, gerou_reuniao = p_gerou where id = (select public.insc(p_rotulo));
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao, responsavel) values (public.insc(p_rotulo), p_reuniao, p_em, 'Vendas de ' || p_rotulo);
  if p_rel is not null then
    insert into banco_central.relacionamentos (pessoa_id, estrategia_id, inscricao_id, situacao, motivo_abertura, contexto, proximo_passo, prometido, canal, responsavel, retomar_em)
    select v_pes, c.estrategia_id, public.insc(p_rotulo), p_rel, 'pediu_reuniao', 'Contexto de ' || p_rotulo, 'Passo antigo de ' || p_rotulo, 'Prometido a ' || p_rotulo, 'linkedin', 'Dono de ' || p_rotulo, '2026-06-15'
    from banco_central.cadencias c where c.codigo = p_cadencia;
  end if;
end $$;
-- a chamada da tela, com a situação e a versão que ela leu (as de agora, se não vierem)
create function public.marcar(p_sub text, p_rotulo text, p_motivo text default 'nao_compareceu', p_dia text default public.hoje()::text, p_passo text default 'Ligar para remarcar',
                              p_lida text default null, p_versao int default null, p_reuniao text default null, p_rel text default null) returns text language sql as $$
  select public.como(p_sub, format('select cockpit.marcar_reuniao_nao_realizada(%s, %L, %L, %s, %s, %L, %L)', coalesce(p_reuniao, public.reu(p_rotulo)::text, 'null'), coalesce(p_lida, public.sit(p_rotulo)), p_motivo,
    coalesce(p_rel, public.rel(p_rotulo)::text, 'null'), coalesce(p_versao, (select r.versao from banco_central.relacionamentos r where r.id = (select public.rel(p_rotulo))), 0), p_passo, p_dia)) $$;
create function public.recuar(p_rotulo text, p_dia date) returns void language sql as $$ update banco_central.relacionamentos set retomar_em = p_dia where id = (select public.rel(p_rotulo)) $$;
-- a leitura recusada vira um caso que falha, e não um arquivo que para
create function public.json_ou_erro(p text) returns jsonb language sql as $$ select case when left(p, 1) = '{' then p::jsonb else jsonb_build_object('erro', p) end $$;
create function public.fila(p_dia date) returns jsonb language sql as $$ select public.json_ou_erro(public.como(public.um(), format('select fila from cockpit.ler_fila_do_dia(%L)', p_dia))) $$;
create function public.item(p_rotulo text, p_dia date) returns jsonb language sql as $$
  select x from public.fila(p_dia) f, jsonb_array_elements((f -> 'vence_hoje') || (f -> 'atrasadas')) x where x ->> 'inscricao' = (select public.insc(p_rotulo)::text) $$;
-- onde a pessoa está na Fila de um dia: fora, hoje ou os dias de atraso
create function public.onde(p_rotulo text, p_dia date default '2026-06-15') returns text language plpgsql as $$
declare f jsonb := public.fila(p_dia); v text; begin
  if f ? 'erro' then return 'leitura recusada'; end if;
  select string_agg(case when l.k = 'vence_hoje' then 'hoje' else x ->> 'dias_de_atraso' end, '+') into v
  from (values ('vence_hoje'), ('atrasadas')) l(k), jsonb_array_elements(f -> l.k) x where x ->> 'inscricao' = (select public.insc(p_rotulo)::text);
  return coalesce(v, 'fora');
end $$;
create function public.toque(p_rotulo text, p_n int, p_envio text, p_em date, p_canal text default 'LinkedIn') returns void language sql as $$
  insert into banco_central.toques (inscricao_id, toque_n, nome, canal, envio, enviado_em) values (public.insc(p_rotulo), p_n, 'T' || p_n, p_canal, p_envio, (p_em + time '12:00') at time zone 'America/Sao_Paulo') $$;
create function public.dizer(p_rotulo text) returns text language sql as $$
  select format('insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (%s, ''humana'', ''nao'', ''ensaio'')', public.insc(p_rotulo)) $$;
create function public.desdizer(p_rotulo text) returns text language sql as $$
  select format('update banco_central.respostas set interesse = ''neutro'' where inscricao_id = %s and interesse = ''nao''', public.insc(p_rotulo)) $$;

-- quem está na Fila só pela cadência: sem estas pessoas, o f9 compararia listas vazias
do $$
declare k text; begin
  foreach k in array array['cad-planejado', 'cad-enviado', 'cad-terminou', 'cad-nenhum', 'cad-respondeu', 'cad-semrel'] loop
    perform public.montar(k, 'realizada', case k when 'cad-semrel' then null else 'historico' end, 'C-REU', 'Em trabalho');
  end loop;
  delete from banco_central.reunioes where inscricao_id = (select public.insc('cad-semrel'));
  insert into banco_central.copies (cadencia_id, toque_n, canal, texto) select c.id, n, 'E-mail', 'copy ' || n from banco_central.cadencias c, generate_series(1, 3) n where c.codigo = 'C-REU';
  perform public.toque('cad-planejado', 1, 'enviado', '2026-06-08'), public.toque('cad-planejado', 2, 'planejado', '2026-06-15', 'WhatsApp'), public.toque('cad-enviado', 1, 'enviado', '2026-06-05'),
          public.toque('cad-terminou', 3, 'enviado', '2026-06-01'), public.toque('cad-respondeu', 1, 'enviado', '2026-06-02'), public.toque('cad-semrel', 2, 'planejado', '2026-06-11');
  insert into banco_central.respostas (inscricao_id, tipo, interesse) values (public.insc('cad-respondeu'), 'humana', 'interessado');
end $$;

-- daqui em diante, um caso que der erro não esconde os outros: ele fica sem resultado, e o ensaio_12.py o conta como falha
\set ON_ERROR_STOP off

-- m1 a m8 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; r banco_central.relacionamentos; r0 banco_central.relacionamentos; m banco_central.reunioes; m0 banco_central.reunioes; resto text; t text; amanha date := public.hoje() + 1;
begin
  perform public.montar('faltou', 'realizada', 'com_vendas', p_em => '2026-06-10 15:00-03');
  update banco_central.relacionamentos set retomar_em = null, retomar_mes = '2026-07-01' where id = (select public.rel('faltou'));
  select * into r0 from banco_central.relacionamentos where id = (select public.rel('faltou')); select * into m0 from banco_central.reunioes where id = (select public.reu('faltou'));
  resto := (select md5(concat((select jsonb_agg(to_jsonb(x) order by x.id) from banco_central.relacionamentos x where x.id <> r0.id), (select jsonb_agg(to_jsonb(x) order by x.id) from banco_central.reunioes x where x.id <> m0.id))));
  t := public.marcar(public.um(), 'faltou', 'nao_compareceu', amanha::text, E' \n Ligar na segunda e\noferecer dois horários. \t');
  select * into r from banco_central.relacionamentos where id = r0.id; select * into m from banco_central.reunioes where id = m0.id;
  if t is distinct from 'true' then f := f || ' devolveu ' || coalesce(t, 'nada'); end if;
  if (m.situacao, m.atualizado_por) is distinct from ('nao_compareceu', 'qualificadora.um@motim.cc')
     or to_jsonb(m) - '{situacao,atualizado_em,atualizado_por}'::text[] is distinct from to_jsonb(m0) - '{situacao,atualizado_em,atualizado_por}'::text[] then f := f || ' reunião: ' || to_jsonb(m)::text; end if;
  if (r.situacao, r.proximo_passo, r.retomar_em, r.retomar_mes, r.versao, r.atualizado_por) is distinct from ('retomar', E'Ligar na segunda e\noferecer dois horários.', amanha, null::date, r0.versao + 1, 'qualificadora.um@motim.cc')
     or to_jsonb(r) - '{situacao,proximo_passo,retomar_em,retomar_mes,versao,atualizado_em,atualizado_por}'::text[] is distinct from to_jsonb(r0) - '{situacao,proximo_passo,retomar_em,retomar_mes,versao,atualizado_em,atualizado_por}'::text[] then
    f := f || ' relacionamento: ' || to_jsonb(r)::text; end if;
  if resto <> (select md5(concat((select jsonb_agg(to_jsonb(x) order by x.id) from banco_central.relacionamentos x where x.id <> r0.id), (select jsonb_agg(to_jsonb(x) order by x.id) from banco_central.reunioes x where x.id <> m0.id)))) then f := f || ' mexeu em outra linha;'; end if;
  call public.caso('m1', f);
end $$;

do $$
declare f text := ''; v record; t text; r banco_central.relacionamentos; foto text; d date := public.hoje() + 9;
begin
  for v in select a, b, c, 'm2-' || row_number() over () k from unnest(array['em_agendamento', 'marcada', 'realizada']) a, unnest(array['retomar', 'com_vendas', 'historico', 'concluido']) b, unnest(array['nao_compareceu', 'cancelada']) c loop
    perform public.montar(v.k, v.a, v.b);
    update banco_central.relacionamentos set retomar_em = null, retomar_mes = '2026-07-01' where id = (select public.rel(v.k));
    t := public.marcar(public.dois(), v.k, v.c, d::text);
    select * into r from banco_central.relacionamentos where id = (select public.rel(v.k));
    if t is distinct from 'true' or public.sit(v.k) <> v.c or (r.situacao, r.retomar_em, r.retomar_mes, r.proximo_passo) is distinct from ('retomar', d, null::date, 'Ligar para remarcar') then
      f := f || format(' %s/%s/%s: %s %s', v.a, v.b, v.c, t, to_jsonb(r)); end if;
  end loop;
  call public.caso('m2', f);

  f := ''; perform public.montar('valores'); foto := public.fotos();
  for v in select * from (values
      ('sem motivo', null, 'x', 'marcada', public.hoje()::text), ('motivo realizada', 'realizada', 'x', 'marcada', public.hoje()::text), ('motivo em branco', '', 'x', 'marcada', public.hoje()::text),
      ('motivo livre', 'SEGREDO', 'x', 'marcada', public.hoje()::text), ('lida livre', 'cancelada', 'x', 'SEGREDO', public.hoje()::text), ('lida nao_compareceu', 'cancelada', 'x', 'nao_compareceu', public.hoje()::text),
      ('lida cancelada', 'cancelada', 'x', 'cancelada', public.hoje()::text), ('sem passo', 'cancelada', null, 'marcada', public.hoje()::text), ('passo em branco', 'cancelada', E' \t\r\n ', 'marcada', public.hoje()::text),
      ('passo longo', 'cancelada', 'SEGREDO' || repeat('x', 1994), 'marcada', public.hoje()::text), ('sem dia', 'cancelada', 'SEGREDO', 'marcada', null), ('ontem', 'cancelada', 'SEGREDO', 'marcada', (public.hoje() - 1)::text),
      ('dia longe', 'cancelada', 'x', 'marcada', '2100-01-01'), ('infinito', 'cancelada', 'x', 'marcada', 'infinity'), ('menos infinito', 'cancelada', 'x', 'marcada', '-infinity')) z(k, motivo, passo, lida, dia) loop
    t := public.marcar(public.um(), 'valores', v.motivo, v.dia, v.passo, v.lida);
    if t not like '22023|cockpit: %|||%' or t like '%SEGREDO%' then f := f || ' [' || v.k || ']: ' || coalesce(t, 'nulo'); end if;
  end loop;
  t := public.como(public.um(), format('select cockpit.marcar_reuniao_nao_realizada(%s, null, ''cancelada'', %s, 0, ''x'', %L)', public.reu('valores'), public.rel('valores'), public.hoje()));
  if t not like '22023|%' then f := f || ' lida nula: ' || t; end if;
  if foto <> public.fotos() then f := f || ' gravou;'; end if;
  t := public.marcar(public.um(), 'valores', 'cancelada', public.hoje()::text, repeat('é', 2000));
  if t is distinct from 'true' then f := f || ' no limite, hoje: ' || t; end if;
  perform public.montar('valores2'); t := public.marcar(public.um(), 'valores2', 'cancelada', '2099-12-31', 'x');
  if t is distinct from 'true' then f := f || ' no limite, 2099: ' || t; end if;
  call public.caso('m3', f);

  f := ''; perform public.montar('velha'); foto := public.fotos();
  foreach t in array array[public.marcar(public.um(), 'velha', p_lida => 'realizada'), public.marcar(public.um(), 'velha', p_lida => 'em_agendamento'), public.marcar(public.um(), 'velha', p_versao => 1), public.marcar(public.um(), 'velha', p_versao => -1),
                           public.como(public.um(), format('select cockpit.marcar_reuniao_nao_realizada(%s, ''marcada'', ''cancelada'', %s, null, ''x'', %L)', public.reu('velha'), public.rel('velha'), public.hoje()))] loop
    if t not like 'PT409|cockpit: outra pessoa gravou antes; recarregue|||%' then f := f || ' ' || coalesce(t, 'nulo'); end if;
  end loop;
  if foto <> public.fotos() then f := f || ' gravou uma das duas;'; end if;
  t := public.marcar(public.um(), 'velha', p_lida => 'marcada', p_versao => 0); foto := public.fotos();
  if t is distinct from 'true' then f := f || ' com a versão certa: ' || t; end if;
  t := public.marcar(public.um(), 'velha', p_lida => 'marcada', p_versao => 0);
  if t not like 'PT409|%' or foto <> public.fotos() then f := f || ' segundo envio: ' || t; end if;
  call public.caso('m4', f);
end $$;

do $$
declare f text := ''; v record; t text; foto text; unico text; b_reu bigint; b_rel bigint;
begin
  perform public.montar('par-a'), public.montar('par-c', 'nao_compareceu', p_em => '2026-06-10 15:00-03'), public.montar('par-b'), public.montar('rel-ex'), public.montar('reu-ex'), public.montar('sem-insc');
  b_reu := public.reu('par-b'); b_rel := public.rel('par-b');
  update banco_central.relacionamentos set inscricao_id = null where id = (select public.rel('sem-insc'));
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao, excluido_em) values (public.insc('par-c'), 'marcada', '2026-06-01 15:00-03', now());
  if public.onde('par-c') <> 'hoje' then f := f || ' a que já faltou não estava na Fila;'; end if;
  create temp table ids as select (select m.id from banco_central.reunioes m where m.inscricao_id = (select public.insc('par-c')) and m.excluido_em is not null) reu_ex_c, public.rel('rel-ex') rel_ex, public.reu('rel-ex') reu_do_rel_ex, public.rel('reu-ex') rel_da_reu_ex, public.reu('reu-ex') reu_ex, (select id from banco_central.relacionamentos where contexto = 'Contexto de sem-insc') sem_insc;
  update banco_central.relacionamentos set excluido_em = now() where id = (select rel_ex from ids);
  update banco_central.reunioes set excluido_em = now() where id = (select reu_ex from ids);
  foto := public.fotos();
  for v in select * from (values ('reunião inexistente', '999999', public.rel('par-a')::text), ('reunião nula', 'null', public.rel('par-a')::text), ('relacionamento inexistente', public.reu('par-a')::text, '999999'),
      ('relacionamento nulo', public.reu('par-a')::text, 'null'), ('reunião de outra', b_reu::text, public.rel('par-a')::text), ('relacionamento de outra', public.reu('par-a')::text, b_rel::text),
      ('relacionamento sem inscrição', public.reu('sem-insc')::text, (select sem_insc::text from ids)), ('relacionamento excluído', (select reu_do_rel_ex::text from ids), (select rel_ex::text from ids)),
      ('reunião excluída', (select reu_ex::text from ids), (select rel_da_reu_ex::text from ids)), ('reunião de outra, para quem já faltou', b_reu::text, public.rel('par-c')::text),
      ('reunião excluída, para quem já faltou', (select reu_ex_c::text from ids), public.rel('par-c')::text)) z(k, reu, rel) loop
    t := public.marcar(public.um(), 'par-a', p_lida => 'marcada', p_versao => 0, p_reuniao => v.reu, p_rel => v.rel);
    unico := coalesce(unico, regexp_replace(t, 'line \d+.*', ''));
    if t not like 'P0002|cockpit: esta reunião não está mais disponível|||%' or regexp_replace(t, 'line \d+.*', '') <> unico then f := f || ' [' || v.k || ']: ' || coalesce(t, 'nulo'); end if;
  end loop;
  if foto <> public.fotos() then f := f || ' gravou;'; end if;
  if public.marcar(public.um(), 'par-a') is distinct from 'true' then f := f || ' o par certo não gravou;'; end if;
  call public.caso('m5', f);

  f := '';
  for v in select * from (values
      ('reunião mais nova', 'C-REU', $q$insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (%1$s, 'marcada', now() + interval '3 days')$q$, $q$delete from banco_central.reunioes where inscricao_id = %1$s and data_reuniao > now()$q$),
      ('outra em agendamento', 'C-REU', $q$insert into banco_central.reunioes (inscricao_id, situacao) values (%1$s, 'em_agendamento')$q$, $q$delete from banco_central.reunioes where inscricao_id = %1$s and data_reuniao is null$q$),
      ('inscrição excluída', 'C-REU', 'update banco_central.inscricoes set excluido_em = now() where id = %1$s', 'update banco_central.inscricoes set excluido_em = null where id = %1$s'),
      ('cadência excluída', 'C-FORA', $q$update banco_central.cadencias set excluido_em = now() where codigo = 'C-FORA'$q$, $q$update banco_central.cadencias set excluido_em = null where codigo = 'C-FORA'$q$),
      ('inscrição de outra pessoa', 'C-REU', $q$update banco_central.inscricoes set pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:abr-par-b') where id = %1$s$q$,
        $q$update banco_central.inscricoes i set pessoa_id = (select p.id from banco_central.pessoas p where p.chave = i.chave_contato) where i.id = %1$s$q$)) z(k, cad, por, tirar) loop
    perform public.montar('volta ' || v.k, p_em => '2026-06-10 15:00-03', p_cadencia => v.cad); b_reu := public.reu('volta ' || v.k); b_rel := public.rel('volta ' || v.k);
    execute format(v.por, public.insc('volta ' || v.k)); foto := public.fotos();
    t := public.marcar(public.um(), 'volta ' || v.k, p_lida => 'marcada', p_versao => 0, p_reuniao => b_reu::text, p_rel => b_rel::text);
    if t not like 'P0002|cockpit: esta reunião não está mais disponível|||%' or foto <> public.fotos() then f := f || ' [' || v.k || ']: ' || t; end if;
    execute format(v.tirar, public.insc('volta ' || v.k));
    t := public.marcar(public.um(), 'volta ' || v.k);
    if t is distinct from 'true' then f := f || ' controle [' || v.k || ']: ' || t; end if;
  end loop;
  call public.caso('m6', f);
end $$;

create function public.quebrar() returns trigger language plpgsql as $$ begin raise exception 'quebrou' using errcode = 'P0077'; end $$;
do $$
declare f text := ''; t text; foto text; x text;
begin
  perform public.montar('quebra'); foto := public.fotos();
  foreach x in array array['relacionamentos', 'reunioes'] loop
    execute format('create trigger zzz_quebra after update on banco_central.%I for each row execute function public.quebrar()', x);
    t := public.marcar(public.um(), 'quebra');
    execute format('drop trigger zzz_quebra on banco_central.%I', x);
    if t not like 'P0077|%' or foto <> public.fotos() then f := f || ' ' || x || ': ' || t; end if;
  end loop;
  if public.marcar(public.um(), 'quebra') is distinct from 'true' then f := f || ' sem a quebra não gravou;'; end if;
  call public.caso('m7', f);
end $$;

do $$
declare f text := ''; v record; t text; foto text; dia0 timestamp := public.hoje();
begin
  for v in select * from (values  -- os horários são os de Brasília
      ('amanhã, no primeiro minuto', 'nao_compareceu', dia0 + interval '1 day 1 minute', '22023'), ('daqui a 10 dias', 'nao_compareceu', dia0 + interval '10 days 15 hours', '22023'),
      ('hoje, no último minuto', 'nao_compareceu', dia0 + interval '23 hours 59 minutes', 'true'), ('hoje, no primeiro minuto', 'nao_compareceu', dia0 + interval '1 minute', 'true'), ('ontem', 'nao_compareceu', dia0 - interval '9 hours', 'true'),
      ('sem data', 'nao_compareceu', null, 'true'), ('cancelada de amanhã', 'cancelada', dia0 + interval '1 day 15 hours', 'true'), ('cancelada daqui a 10 dias', 'cancelada', dia0 + interval '10 days 15 hours', 'true')) z(k, motivo, em, sai) loop
    perform public.montar('m8 ' || v.k, p_em => v.em at time zone 'America/Sao_Paulo'); foto := public.fotos();
    t := public.marcar(public.um(), 'm8 ' || v.k, v.motivo);
    if v.sai = 'true' and (t is distinct from 'true' or public.sit('m8 ' || v.k) <> v.motivo) or v.sai <> 'true' and (t not like '22023|cockpit: a reunião ainda não aconteceu|||%' or foto <> public.fotos()) then
      f := f || ' [' || v.k || ']: ' || coalesce(t, 'nulo') || ' ' || public.sit('m8 ' || v.k); end if;
  end loop;
  -- a mesma pessoa recusada acima: a situação velha segue PT409, a bloqueada também é recusada, e a cancelada grava
  foto := public.fotos();
  t := public.marcar(public.um(), 'm8 daqui a 10 dias', p_lida => 'realizada');
  if t not like 'PT409|%' or foto <> public.fotos() then f := f || ' situação velha: ' || t; end if;
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-m8 daqui a 10 dias';
  t := public.marcar(public.um(), 'm8 daqui a 10 dias');
  if t not like '22023|%' or foto <> public.fotos() then f := f || ' bloqueada: ' || t; end if;
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-m8 daqui a 10 dias';
  t := public.marcar(public.um(), 'm8 daqui a 10 dias', 'cancelada');
  if t is distinct from 'true' then f := f || ' a cancelada, depois da recusa: ' || t; end if;
  call public.caso('m8', f);
end $$;

-- b1 a b8 -----------------------------------------------------------------------------------------------------------
create procedure public.bloqueio_reuniao(p_k text, p_rotulo text, p_por text, p_tirar text) language plpgsql as $$
declare f text := ''; v_id bigint; antes jsonb; t text; n int; pes text;
begin
  v_id := public.rel(p_rotulo); pes := (select i.pessoa_id::text from banco_central.inscricoes i where i.id = (select public.insc(p_rotulo)));
  select to_jsonb(r) into antes from banco_central.relacionamentos r where r.id = v_id;
  execute p_por;
  t := public.marcar(public.um(), p_rotulo);
  if t is distinct from 'false' or public.sit(p_rotulo) <> 'nao_compareceu' then f := f || ' bloqueada: ' || t || ' ' || public.sit(p_rotulo); end if;
  if (select to_jsonb(r) from banco_central.relacionamentos r where r.id = v_id) is distinct from antes then f := f || ' gravou o próximo passo;'; end if;
  if (select m.atualizado_por from banco_central.reunioes m where m.id = (select public.reu(p_rotulo))) is distinct from 'qualificadora.um@motim.cc' then f := f || ' sem autoria;'; end if;
  if public.onde(p_rotulo) <> 'fora' then f := f || ' bloqueada na Fila;'; end if;
  t := public.marcar(public.um(), p_rotulo, 'cancelada', p_lida => 'marcada');  -- a situação lida ainda trava
  if t not like 'PT409|%' then f := f || ' segundo envio: ' || t; end if;
  execute p_tirar;
  if public.onde(p_rotulo) <> 'hoje' then f := f || ' controle fora da Fila: ' || public.onde(p_rotulo); end if;
  update banco_central.reunioes set situacao = 'marcada' where reunioes.id = (select public.reu(p_rotulo));
  if public.onde(p_rotulo) <> 'fora' then f := f || ' marcada e na Fila;'; end if;
  t := public.marcar(public.um(), p_rotulo, 'cancelada'); perform public.recuar(p_rotulo, '2026-06-15');
  if t is distinct from 'true' or public.onde(p_rotulo) <> 'hoje' then f := f || ' controle não gravou: ' || t || ' ' || public.onde(p_rotulo); end if;
  n := (public.fila('2026-06-15') #>> '{contagens,ativas}')::int;
  if public.como(public.um(), format('select %s = any (pessoas) from cockpit.ler_fila_do_chat(%L)', pes, '2026-06-15')) <> 'true' then f := f || ' controle fora do chat;'; end if;
  execute p_por;
  if public.onde(p_rotulo) <> 'fora' or (public.fila('2026-06-15') #>> '{contagens,ativas}')::int <> n - 1 then f := f || ' bloqueada depois, e na Fila ou na contagem;'; end if;
  if public.como(public.um(), format('select %s = any (pessoas) from cockpit.ler_fila_do_chat(%L)', pes, '2026-06-15')) <> 'false' then f := f || ' bloqueada no chat;'; end if;
  execute p_tirar;
  if public.onde(p_rotulo) <> 'hoje' then f := f || ' não voltou;'; end if;
  call public.caso(p_k, f);
end $$;
do $$
declare v record; begin
  for v in select * from (values
      ('b1', $q$update banco_central.pessoas set opt_out = true where chave = %1$L$q$, $q$update banco_central.pessoas set opt_out = false where chave = %1$L$q$),
      ('b2', $q$update banco_central.pessoas set excluido_motivo = 'pedido do contato' where chave = %1$L$q$, $q$update banco_central.pessoas set excluido_motivo = null where chave = %1$L$q$),
      ('b3', 'descadastro', null), ('b4', 'recusou_comunicacao', null), ('b5', 'eliminacao_lgpd', null)) z(k, por, tirar) loop
    perform public.montar('bloq-' || v.k);
    call public.bloqueio_reuniao(v.k, 'bloq-' || v.k,
      case when v.tirar is null then format($q$insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values ('apollo', 'abr-' || clock_timestamp(), %L, %L)$q$, 'linkedin:abr-bloq-' || v.k, v.por) else format(v.por, 'linkedin:abr-bloq-' || v.k) end,
      case when v.tirar is null then format('update banco_central.historico_contatos set bloqueio = null where chave_linkedin = %L', 'linkedin:abr-bloq-' || v.k) else format(v.tirar, 'linkedin:abr-bloq-' || v.k) end);
  end loop;
  perform public.montar('bloq-b6'); call public.bloqueio_reuniao('b6', 'bloq-b6', public.dizer('bloq-b6'), public.desdizer('bloq-b6'));
  perform public.montar('bloq-b7');
  insert into banco_central.inscricoes (cadencia_id, chave_contato, fonte_ref) select c.id, 'linkedin:abr-bloq-b7', 'n-bloq-b7' from banco_central.cadencias c where c.codigo = 'C-REU2';
  call public.bloqueio_reuniao('b7', 'bloq-b7', public.dizer('n-bloq-b7'), public.desdizer('n-bloq-b7'));
  perform public.montar('bloq-b8'); insert into banco_central.pessoas (chave, nome) values ('linkedin:abr-dona-b8', 'Dona da chave');
  update banco_central.inscricoes set chave_contato = 'linkedin:abr-dona-b8' where id = (select public.insc('bloq-b8'));
  call public.bloqueio_reuniao('b8', 'bloq-b8', $q$update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-dona-b8'$q$, $q$update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-dona-b8'$q$);
end $$;

-- f1 a f10, c1, r1 e r2 ------------------------------------------------------------------------------------------------
do $$
declare f text := ''; x jsonb; v record; t text; n int; k15 text[] := array['atrasadas']; d date; j jsonb;
begin
  perform public.montar('volta', 'realizada', 'com_vendas', 'C-REU', 'Reunião marcada', 'Sim', '2026-06-10 15:00-03');
  perform public.toque('volta', 1, 'enviado', '2026-06-01');
  update banco_central.pessoas set cargo = ' Cargo de teste ', linkedin_url = 'https://www.linkedin.com/in/abr-volta' where chave = 'linkedin:abr-volta';
  if public.onde('volta') <> 'fora' then f := f || ' já estava na Fila;'; end if;
  t := public.marcar(public.um(), 'volta', 'nao_compareceu', p_passo => 'SEGREDO: ligar às 10h'); perform public.recuar('volta', '2026-06-15');
  x := public.item('volta', '2026-06-16');
  if x is distinct from jsonb_build_object('inscricao', public.insc('volta'), 'cadencia', (select id from banco_central.cadencias where codigo = 'C-REU'), 'estrategia', 'E-REU', 'passo', null, 'canal', 'LinkedIn', 'vence_em', '2026-06-15',
       'dias_de_atraso', 1, 'respondeu', false, 'ultimo_toque_em', '2026-06-01', 'nome', 'Pessoa Teste volta', 'cargo', 'Cargo de teste', 'empresa', null, 'email', null, 'telefone', null, 'linkedin', 'https://www.linkedin.com/in/abr-volta',
       'reuniao_nao_realizada', 'nao_compareceu', 'proximo_passo', 'SEGREDO: ligar às 10h') then f := f || ' ' || coalesce(x::text, 'fora'); end if;
  x := public.item('cad-planejado', '2026-06-16');
  if (select count(*) from jsonb_object_keys(x)) is distinct from 15 or x ?| array['reuniao_nao_realizada', 'proximo_passo'] then f := f || ' item da cadência: ' || coalesce(x::text, 'fora'); end if;
  if public.fila('2026-06-16') ->> 'versao' <> 'cockpit_2' then f := f || ' versão;'; end if;
  call public.caso('f1', f);

  f := '';
  for v in select * from (values ('2026-06-15', '2026-06-12', 'fora'), ('2026-06-15', '2026-06-14', 'fora'), ('2026-06-15', '2026-06-15', 'hoje'), ('2026-06-15', '2026-06-16', '1'), ('2026-06-15', '2026-07-31', '46'),
      ('2026-06-13', '2026-06-13', 'fora'), ('2026-06-13', '2026-06-14', 'fora'), ('2026-06-13', '2026-06-15', 'hoje'), ('2026-06-04', '2026-06-04', 'fora'), ('2026-06-04', '2026-06-05', 'hoje')) z(marcado, dia, onde) loop
    perform public.recuar('volta', v.marcado::date);
    if public.onde('volta', v.dia::date) <> v.onde then f := f || format(' marcada %s, vista em %s: %s;', v.marcado, v.dia, public.onde('volta', v.dia::date)); end if;
  end loop;
  -- gravada para hoje, sem recuar: hoje mesmo, se for dia útil; senão, conta como depois
  perform public.montar('hoje mesmo'); n := (public.fila(public.hoje()) #>> '{contagens,depois_do_dia}')::int; t := public.marcar(public.um(), 'hoje mesmo');
  if public.onde('hoje mesmo', public.hoje()) || ((public.fila(public.hoje()) #>> '{contagens,depois_do_dia}')::int - n) <> (case when cockpit.dia_util(public.hoje()) then 'hoje0' else 'fora1' end) then
    f := f || ' hoje: ' || public.onde('hoje mesmo', public.hoje()); end if;
  call public.caso('f2', f);

  f := '';
  for v in select a, c, 'f3-' || row_number() over () k from unnest(array['Reunião marcada', 'Em trabalho', 'Finalizou', null]) a, unnest(array['C-REU', 'C-ENC', 'C-PAU', 'C-PLA']) c loop
    perform public.montar(v.k, 'marcada', 'retomar', v.c, v.a);
    t := public.marcar(public.um(), v.k); perform public.recuar(v.k, '2026-06-15');
    if t is distinct from 'true' or public.onde(v.k) <> 'hoje' then f := f || format(' %s/%s: %s %s;', coalesce(v.a, 'nulo'), v.c, t, public.onde(v.k)); end if;
  end loop;
  call public.caso('f3', f);

  f := '';
  perform public.montar('troca', 'marcada', 'retomar', 'C-REU', 'Em trabalho'); perform public.toque('troca', 1, 'enviado', '2026-06-01'), public.toque('troca', 2, 'planejado', '2026-06-10', 'WhatsApp');
  perform public.montar('troca2', 'marcada', 'retomar', 'C-REU', 'Em trabalho'); perform public.toque('troca2', 1, 'enviado', '2026-06-03');  -- 5 dias úteis, com o feriado de 04/06: vence em 11/06
  if public.onde('troca', '2026-06-12') || public.onde('troca2', '2026-06-12') <> '21' then f := f || ' antes: ' || public.onde('troca', '2026-06-12') || ' ' || public.onde('troca2', '2026-06-12'); end if;
  t := public.marcar(public.um(), 'troca') || public.marcar(public.um(), 'troca2'); perform public.recuar('troca', '2026-06-15'), public.recuar('troca2', '2026-06-15');
  if concat_ws(' ', public.onde('troca', '2026-06-12'), public.onde('troca'), public.onde('troca2', '2026-06-12'), public.onde('troca2')) <> 'fora hoje fora hoje' then
    f := f || ' marcada: ' || concat_ws(' ', public.onde('troca', '2026-06-12'), public.onde('troca'), public.onde('troca2', '2026-06-12'), public.onde('troca2')); end if;
  update banco_central.relacionamentos set situacao = 'historico' where id in (public.rel('troca'), public.rel('troca2'));
  x := public.item('troca', '2026-06-12');
  if public.onde('troca2', '2026-06-12') <> '1' or (x ->> 'passo', x ->> 'canal', x ->> 'vence_em') is distinct from ('2', 'WhatsApp', '2026-06-10') then f := f || ' depois: ' || coalesce(x::text, 'fora'); end if;
  call public.caso('f4', f);

  f := ''; perform public.montar('sai', 'marcada', 'retomar', p_em => '2026-06-10 15:00-03'); t := public.marcar(public.um(), 'sai'); perform public.recuar('sai', '2026-06-15');
  for v in select * from (values ('com vendas', $q$situacao = 'com_vendas'$q$), ('histórico', $q$situacao = 'historico'$q$), ('concluído', $q$situacao = 'concluido'$q$), ('sem dia', 'retomar_em = null'),
      ('só o mês', $q$retomar_em = null, retomar_mes = '2026-06-01'$q$), ('excluído', 'excluido_em = now()')) z(k, muda) loop
    begin
      if public.onde('sai') <> 'hoje' then f := f || ' ' || v.k || ' não estava;'; end if;
      n := (public.fila('2026-06-15') #>> '{contagens,ativas}')::int;
      execute format('update banco_central.relacionamentos set %s where id = %s', v.muda, public.rel('sai'));
      if public.onde('sai') <> 'fora' or (public.fila('2026-06-15') #>> '{contagens,ativas}')::int <> n - 1 then f := f || ' ' || v.k || ' segue na Fila ou nas ativas;'; end if;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  foreach t in array array['em_agendamento', 'marcada', 'realizada'] loop
    begin
      update banco_central.reunioes set situacao = t where id = (select public.reu('sai'));
      if public.onde('sai') <> 'fora' then f := f || ' reunião ' || t || ' segue na Fila;'; end if;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    begin
      insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('sai'), t, '2026-06-20 15:00-03');
      if public.onde('sai') <> 'fora' then f := f || ' reunião mais nova ' || t || ' e segue na Fila;'; end if;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('sai'), 'realizada', '2026-05-20 15:00-03'), (public.insc('sai'), 'cancelada', null);
  if public.onde('sai') <> 'hoje' then f := f || ' a realizada de antes e a cancelada sem data tiraram da Fila;'; end if;
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao, excluido_em) values (public.insc('sai'), 'realizada', '2026-06-20 15:00-03', now());
  if public.onde('sai') <> 'hoje' then f := f || ' a excluída tirou da Fila;'; end if;
  begin  -- no mesmo horário, vale a de maior id
    insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('sai'), 'realizada', '2026-06-10 15:00-03');
    if public.onde('sai') <> 'fora' then f := f || ' empate no horário;'; end if;
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  perform public.recuar('sai', '2026-06-17');
  if public.onde('sai') || public.onde('sai', '2026-06-17') <> 'forahoje' then f := f || ' outro dia;'; end if;
  call public.caso('f5', f);

  f := ''; perform public.montar('outra', 'realizada', p_em => '2026-06-10 15:00-03'); t := public.marcar(public.um(), 'outra'); perform public.recuar('outra', '2026-06-15');
  if public.onde('outra') <> 'hoje' then f := f || ' não estava na Fila;'; end if;
  for v in select * from (values ('em_agendamento', null::timestamptz, 'fora'), ('marcada', null, 'fora'), ('em_agendamento', '2026-06-20 15:00-03', 'fora'), ('marcada', '2026-06-20 15:00-03', 'fora'), ('em_agendamento', '2026-06-01 15:00-03', 'fora'),
      ('marcada', '2026-06-01 15:00-03', 'fora'), ('realizada', '2026-06-20 15:00-03', 'fora'), ('realizada', null, 'fora'), ('realizada', '2026-06-01 15:00-03', 'hoje')) z(sit, em, onde) loop
    begin
      insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('outra'), v.sit, v.em) returning id into n;
      if public.onde('outra') <> v.onde then f := f || format(' %s em %s: %s;', v.sit, coalesce(v.em::date::text, 'nenhum dia'), public.onde('outra')); end if;
      update banco_central.reunioes set situacao = 'cancelada' where id = n;
      if public.onde('outra') <> 'hoje' then f := f || format(' %s em %s, depois cancelada, e fora da Fila;', v.sit, coalesce(v.em::date::text, 'nenhum dia')); end if;
      update banco_central.reunioes set situacao = v.sit, excluido_em = now() where id = n;
      if public.onde('outra') <> 'hoje' then f := f || format(' %s em %s, excluída, e fora da Fila;', v.sit, coalesce(v.em::date::text, 'nenhum dia')); end if;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  -- a realizada sem data que já estava no banco antes da falta não conta como nova; a de outra pessoa também não
  perform public.montar('antiga', 'realizada'), public.montar('vizinha', 'em_agendamento');
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('antiga'), 'marcada', '2026-06-10 15:00-03');
  t := public.marcar(public.um(), 'antiga'); perform public.recuar('antiga', '2026-06-15');
  if t is distinct from 'true' or public.onde('antiga') <> 'hoje' then f := f || ' com a realizada sem data de antes: ' || t || ' ' || public.onde('antiga'); end if;
  call public.caso('f10', f);

  f := '';
  for d in select g::date from generate_series('2026-06-01'::date, '2026-06-30', '1 day') g union all select public.hoje() loop
    j := public.fila(d);
    if coalesce(jsonb_typeof(j #> '{contagens,ativas}'), '') <> 'number' then f := f || ' ' || d || ': ' || j::text; continue; end if;
    if (j #>> '{contagens,ativas}')::int <> (j #>> '{contagens,vence_hoje}')::int + (j #>> '{contagens,atrasadas}')::int + (j #>> '{contagens,sem_data}')::int + (j #>> '{contagens,depois_do_dia}')::int
       or (j #>> '{contagens,sem_data}')::int <> (j #>> '{sem_data_por_motivo,nenhum_toque}')::int + (j #>> '{sem_data_por_motivo,cadencia_terminada}')::int
       or (j #>> '{contagens,vence_hoje}')::int <> jsonb_array_length(j -> 'vence_hoje') or (j #>> '{contagens,atrasadas}')::int <> jsonb_array_length(j -> 'atrasadas')
       or (j #>> '{sem_data_por_motivo,nenhum_toque}')::int < 1 or (j #>> '{sem_data_por_motivo,cadencia_terminada}')::int < 1 then f := f || ' ' || d || (j -> 'contagens')::text || (j -> 'sem_data_por_motivo')::text; end if;
  end loop;
  call public.caso('f6', left(f, 600));

  f := ''; perform public.montar('dobro'); t := public.marcar(public.um(), 'dobro'); perform public.recuar('dobro', '2026-06-17');
  insert into banco_central.relacionamentos (pessoa_id, inscricao_id, situacao, proximo_passo, retomar_em) select i.pessoa_id, i.id, 'retomar', 'o de antes', '2026-06-15' from banco_central.inscricoes i where i.fonte_ref = 'dobro';
  if public.onde('dobro') || ' ' || public.onde('dobro', '2026-06-17') <> 'hoje 2' or public.item('dobro', '2026-06-17') ->> 'proximo_passo' <> 'o de antes' then f := public.onde('dobro') || ' ' || public.onde('dobro', '2026-06-17'); end if;
  call public.caso('f7', f);

  f := '';
  for v in select * from (values ('linkedin', 'LinkedIn'), ('email', 'E-mail'), ('whatsapp', 'WhatsApp'), ('reuniao', 'sem canal'), (null, 'sem canal')) z(c, nome) loop
    update banco_central.relacionamentos set canal = v.c where id = (select public.rel('volta'));
    if public.item('volta', '2026-06-16') ->> 'canal' is distinct from v.nome then f := f || ' ' || coalesce(v.c, 'nulo') || ': ' || coalesce(public.item('volta', '2026-06-16') ->> 'canal', 'fora'); end if;
  end loop;
  update banco_central.relacionamentos set proximo_passo = '  ' where id = (select public.rel('volta'));
  if public.item('volta', '2026-06-16') -> 'proximo_passo' is distinct from 'null'::jsonb then f := f || ' passo em branco não veio nulo;'; end if;
  update banco_central.relacionamentos set proximo_passo = 'SEGREDO: ligar às 10h' where id = (select public.rel('volta'));
  call public.caso('f8', f);
end $$;

do $$
declare f text := ''; d date; a jsonb; b jsonb; n int := 0; l text; voltas text[]; t text; x jsonb;
begin
  select array_agg(v.inscricao_id::text) into voltas from cockpit.voltas_a_fila() v;
  for d in select g::date from generate_series('2026-06-08'::date, '2026-06-24', '1 day') g union all select public.hoje() loop
    a := public.fila(d); b := public.json_ou_erro(public.como(public.um(), format('select fila from public.fila_antes(%L)', d)));
    foreach l in array array['vence_hoje', 'atrasadas'] loop
      if (select jsonb_agg(z.v order by z.o) from jsonb_array_elements(a -> l) with ordinality z(v, o) where not z.v ? 'reuniao_nao_realizada')
         is distinct from (select jsonb_agg(z.v order by z.o) from jsonb_array_elements(b -> l) with ordinality z(v, o) where not z.v ->> 'inscricao' = any (voltas)) then f := f || ' com retornos, ' || l || ' de ' || d || ';'; end if;
      n := n + jsonb_array_length(b -> l);
    end loop;
  end loop;
  if coalesce(n, 0) < 30 or cardinality(voltas) < 20 then f := f || ' a comparação ficou quase vazia: ' || coalesce(n, 0) || ' itens e ' || cardinality(voltas) || ' retornos;'; end if;

  perform public.montar('segue com vendas', 'realizada', 'com_vendas');  -- quem foi marcado voltou para "retomar"
  a := public.json_ou_erro(public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)'));
  b := public.json_ou_erro(public.como(public.um(), 'select relacionamentos from public.rel_antes(null)'));
  foreach l in array array['retomar', 'com_vendas', 'historico'] loop
    if exists (select 1 from jsonb_array_elements(a -> l) y where not y ? 'reuniao') or jsonb_array_length(a -> l) < 1 then f := f || ' item sem a chave reuniao em ' || l || ';'; end if;
    a := jsonb_set(a, array[l], coalesce((select jsonb_agg(z.v - 'reuniao' order by z.o) from jsonb_array_elements(a -> l) with ordinality z(v, o)), '[]'));
  end loop;
  if a is distinct from b then f := f || ' relacionamentos mudaram;'; end if;

  begin  -- sem nenhum retorno: tudo realizado
    update banco_central.reunioes set situacao = 'realizada';
    for d in select g::date from generate_series('2026-06-08'::date, '2026-06-24', '1 day') g union all select public.hoje() union all select null loop
      if public.fila(d)::text is distinct from public.como(public.um(), format('select fila from public.fila_antes(%L)', d)) then f := f || ' sem retornos, a Fila de ' || coalesce(d::text, 'nulo') || ' mudou;'; end if;
      if public.como(public.um(), format('select row_to_json(c) from cockpit.ler_fila_do_chat(%L) c', d)) is distinct from public.como(public.um(), format('select row_to_json(c) from public.chat_antes(%L) c', d)) then f := f || ' sem retornos, o chat de ' || coalesce(d::text, 'nulo') || ' mudou;'; end if;
    end loop;
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  call public.caso('f9', left(f, 900));

  f := '';
  foreach d in array array['2026-06-15', '2026-06-16', '2026-06-24']::date[] loop
    a := public.fila(d); b := public.json_ou_erro(public.como(public.um(), format('select fila from cockpit.ler_fila_do_chat(%L)', d)));
    if b::text like '%SEGREDO%' or b::text like '%proximo_passo%' or b::text not like '%"reuniao_nao_realizada": "nao_compareceu"%' then f := f || ' texto ou motivo em ' || d || ';'; end if;
    foreach l in array array['vence_hoje', 'atrasadas'] loop
      a := jsonb_set(a, array[l], coalesce((select jsonb_agg(z.v - 'proximo_passo' order by z.o) from jsonb_array_elements(a -> l) with ordinality z(v, o)), '[]'));
    end loop;
    if a is distinct from b then f := f || ' o resto mudou em ' || d || ';'; end if;
    if public.como(public.um(), format('select pessoas from cockpit.ler_fila_do_chat(%L)', d))::bigint[] is distinct from
       (select array_agg(distinct i.pessoa_id) from jsonb_array_elements((a -> 'vence_hoje') || (a -> 'atrasadas')) y join banco_central.inscricoes i on i.id = (y ->> 'inscricao')::bigint) then f := f || ' pessoas de ' || d || ';'; end if;
  end loop;
  call public.caso('c1', f);

  f := ''; b := public.json_ou_erro(public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)'));
  for x in select y from jsonb_array_elements((b -> 'retomar') || (b -> 'com_vendas') || (b -> 'historico')) y loop
    if (x ->> 'reuniao')::bigint is distinct from (select m.id from banco_central.v_reunioes m where m.inscricao_id = (x ->> 'inscricao')::bigint order by m.data_reuniao desc nulls last, m.id desc limit 1)
       or (x ->> 'reuniao' is null) <> (x ->> 'reuniao_situacao' is null) then f := f || ' ' || x::text; end if;
  end loop;
  update banco_central.reunioes set excluido_em = now() where id = (select public.reu('cad-enviado'));
  b := public.json_ou_erro(public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)'));
  if (select y -> 'reuniao' from jsonb_array_elements(b -> 'historico') y where y ->> 'inscricao' = (select public.insc('cad-enviado')::text)) is distinct from 'null'::jsonb then f := f || ' sem reunião não veio nulo;'; end if;
  update banco_central.reunioes set excluido_em = null where inscricao_id = (select public.insc('cad-enviado'));
  call public.caso('r1', left(f, 900));

  f := ''; perform public.montar('semrel', 'marcada', null);
  insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (public.insc('semrel'), 'humana', 'interessado', 'Aceitou a reunião.');
  t := public.marcar(public.um(), 'semrel');
  if t not like 'P0002|%' then f := f || ' sem relacionamento: ' || t; end if;
  t := public.criar(public.um(), 'semrel', 'retomar', 'pediu_reuniao'); b := public.json_ou_erro(public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)'));
  if t not like '{%"criado": true%' or not exists (select 1 from jsonb_array_elements(b -> 'retomar') y where y ->> 'relacionamento' = (select public.rel('semrel')::text) and y ->> 'reuniao' = (select public.reu('semrel')::text)) then f := f || ' criou: ' || t; end if;
  t := public.marcar(public.um(), 'semrel'); perform public.recuar('semrel', '2026-06-15');
  if t is distinct from 'true' or public.onde('semrel') <> 'hoje' then f := f || ' marcou: ' || t; end if;
  call public.caso('r2', f);
end $$;

-- t1 ----------------------------------------------------------------------------------------------------------------
create function public.contas() returns jsonb language sql as $$
  with p as (select public.como(public.um(), $q$select painel from cockpit.ler_painel_do_dia('2026-06-20') painel$q$) j), q as (select public.como(public.um(), $q$select to_jsonb(x) from cockpit.ler_painel_do_dia('2026-06-20') x$q$)::jsonb j),
       t as (select public.como(public.um(), $q$select to_jsonb(x) from cockpit.ler_taxas('2026-06-20') x$q$)::jsonb j), a as (select public.como(public.um(), $q$select to_jsonb(x) from cockpit.ler_atividades_por_estrategia('2026-06-01', '2026-06-30', 'E-TAX') x$q$)::jsonb j)
  select jsonb_build_object(
    'painel_realizadas_no_mes', jsonb_path_query_first((select j from q), '$.**.realizadas_com_data_no_mes_ate_o_dia'),
    'funil_pedidas', jsonb_path_query_first((select j from q), '$.**.funil_acumulado_por_estrategia[*] ? (@.estrategia == "E-TAX").reunioes_pedidas'),
    'funil_marcadas', jsonb_path_query_first((select j from q), '$.**.funil_acumulado_por_estrategia[*] ? (@.estrategia == "E-TAX").reunioes_marcadas'),
    'funil_realizadas', jsonb_path_query_first((select j from q), '$.**.funil_acumulado_por_estrategia[*] ? (@.estrategia == "E-TAX").reunioes_realizadas'),
    'taxa_abordadas', jsonb_path_query_first((select j from t), '$.**.por_cadencia[*] ? (@.estrategia == "E-TAX").tocadas'),
    'taxa_com_reuniao', jsonb_path_query_first((select j from t), '$.**.por_cadencia[*] ? (@.estrategia == "E-TAX").com_reuniao'),
    'atividades_realizadas', (select sum((x ->> 'reunioes_realizadas')::int) from a, jsonb_path_query(a.j, '$.**.por_estrategia[*]') x),
    'na_fila_do_dia_20', (select count(*) from unnest(array['tax-sim', 'tax-confirmar', 'tax-fica']) k where public.onde(k, '2026-06-20') <> 'fora')) $$;
do $$
declare f text := ''; a jsonb; b jsonb; c jsonb; k text;
begin
  foreach k in array array['tax-sim', 'tax-confirmar', 'tax-fica'] loop
    perform public.montar(k, 'realizada', 'com_vendas', 'C-TAX', 'Reunião marcada', case k when 'tax-confirmar' then 'A confirmar' else 'Sim' end, '2026-06-15 15:00-03'); perform public.toque(k, 1, 'enviado', '2026-06-10');
  end loop;
  -- só as reuniões deste caso contam em junho
  update banco_central.reunioes set data_reuniao = data_reuniao - interval '1 year' where data_reuniao between '2026-06-01' and '2026-07-01' and inscricao_id not in (select public.insc(z) from unnest(array['tax-sim', 'tax-confirmar', 'tax-fica']) z);
  a := public.contas();
  if public.marcar(public.um(), 'tax-sim') || public.marcar(public.um(), 'tax-confirmar', 'cancelada') is distinct from 'truetrue' then f := f || ' não marcou;'; end if;
  c := public.contas(); perform public.recuar('tax-sim', '2026-06-18'), public.recuar('tax-confirmar', '2026-06-18'); b := public.contas();
  if a is distinct from '{"painel_realizadas_no_mes": 3, "funil_pedidas": 3, "funil_marcadas": 3, "funil_realizadas": 3, "taxa_abordadas": 3, "taxa_com_reuniao": 3, "atividades_realizadas": 3, "na_fila_do_dia_20": 0}'::jsonb then f := f || ' antes: ' || a::text; end if;
  if b is distinct from '{"painel_realizadas_no_mes": 1, "funil_pedidas": 3, "funil_marcadas": 2, "funil_realizadas": 1, "taxa_abordadas": 3, "taxa_com_reuniao": 2, "atividades_realizadas": 1, "na_fila_do_dia_20": 2}'::jsonb then f := f || ' depois: ' || b::text; end if;
  if c - 'na_fila_do_dia_20' is distinct from b - 'na_fila_do_dia_20' or c ->> 'na_fila_do_dia_20' <> '0' then f := f || ' antes do dia marcado: ' || c::text; end if;
  call public.caso('t1', f);
  raise notice 'NOTAS cockpit_12: %', jsonb_build_object('antes', a, 'depois', b);
end $$;

-- d1: a cópia diária real ---------------------------------------------------------------------------------------------
create function public.copia(p_slug text, p_andamento text, p_planejado date default null) returns void language sql as $$
  select banco_central.carga_central_diaria(jsonb_build_object('abas_lidas', jsonb_build_array('REU'), 'estrategias', '[]'::jsonb, 'abas', jsonb_build_array(jsonb_build_object('estrategia', 'E-ABR', 'cadencia_padrao', 'C-ABR', 'copies', '[]'::jsonb,
    'inscricoes', jsonb_build_array(jsonb_build_object('cadencia', 'C-ABR', 'slug', p_slug, 'nome', 'Pessoa Teste da Central', 'empresa', null, 'ref', p_slug, 'linkedin_url', 'https://www.linkedin.com/in/' || p_slug, 'andamento', p_andamento, 'gerou_reuniao', 'Sim',
      'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'T1', 'canal', 'LinkedIn', 'texto', 'oi', 'aprovacao', 'aprovado', 'envio', 'enviado', 'enviado_em', '2026-06-01', 'ref', p_slug || '-t1'))
        || case when p_planejado is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('toque_n', 2, 'nome', 'T2', 'canal', 'E-mail', 'texto', 'oi', 'aprovacao', 'aprovado', 'envio', 'planejado', 'enviado_em', p_planejado, 'ref', p_slug || '-t2')) end))))))$$;
do $$
declare f text := ''; foto text; t text; v record;
begin
  perform public.copia('reu-central', 'Reunião marcada');
  insert into banco_central.reunioes (inscricao_id, situacao, data_reuniao) values (public.insc('reu-central'), 'marcada', '2026-06-10 15:00-03');
  insert into banco_central.relacionamentos (pessoa_id, estrategia_id, inscricao_id, situacao) select i.pessoa_id, c.estrategia_id, i.id, 'com_vendas' from banco_central.inscricoes i join banco_central.cadencias c on c.id = i.cadencia_id where i.id = (select public.insc('reu-central'));
  if public.onde('reu-central') <> 'fora' then f := f || ' já estava na Fila;'; end if;
  t := public.marcar(public.um(), 'reu-central'); perform public.recuar('reu-central', '2026-06-15');
  foto := (select md5(concat(to_jsonb(r), to_jsonb(m))) from banco_central.relacionamentos r, banco_central.reunioes m where r.id = (select public.rel('reu-central')) and m.id = (select public.reu('reu-central')));
  for v in select * from (values ('igual', 'reu-central', 'Reunião marcada', null::date), ('outro andamento e toque novo', 'reu-central', 'Em trabalho', '2026-06-09'), ('finalizou', 'reu-central', 'Finalizou', '2026-06-09'),
                                 ('sumiu da aba', 'reu-outra', 'Em trabalho', null), ('cadência encerrada', 'reu-central', 'Reunião marcada', '2026-06-09')) z(k, slug, andamento, planejado) loop
    if v.k = 'cadência encerrada' then
      update banco_central.estrategias set situacao = 'encerrada' where codigo = 'E-ABR'; update banco_central.cadencias set situacao = 'encerrada' where codigo = 'C-ABR';
    end if;
    perform public.copia(v.slug, v.andamento, v.planejado);
    if v.k in ('outro andamento e toque novo', 'finalizou') and (select i.andamento from banco_central.inscricoes i where i.id = (select public.insc('reu-central'))) is distinct from v.andamento then f := f || ' a cópia não gravou o andamento;'; end if;
    if concat_ws(' ', public.onde('reu-central', '2026-06-12'), public.onde('reu-central'), public.onde('reu-central', '2026-06-16')) <> 'fora hoje 1' then
      f := f || ' ' || v.k || ': ' || concat_ws(' ', public.onde('reu-central', '2026-06-12'), public.onde('reu-central'), public.onde('reu-central', '2026-06-16')); end if;
    if foto <> (select md5(concat(to_jsonb(r), to_jsonb(m))) from banco_central.relacionamentos r, banco_central.reunioes m where r.id = (select public.rel('reu-central')) and m.id = (select public.reu('reu-central'))) then f := f || ' ' || v.k || ' mexeu nas linhas;'; end if;
  end loop;
  if t is distinct from 'true' then f := f || ' não marcou: ' || t; end if;
  call public.caso('d1', f);
end $$;

-- a1 a a3, u1 e u2 ----------------------------------------------------------------------------------------------------
do $$
declare f text := ''; foto text; v text; x text; c text;
begin
  perform public.montar('acesso'); foto := public.fotos();
  c := format($q$select cockpit.marcar_reuniao_nao_realizada(%s, 'marcada', 'cancelada', %s, 0, 'x', %L)$q$, public.reu('acesso'), public.rel('acesso'), public.hoje());
  foreach v in array array[public.como(null, c, 'anon'), public.como(public.um(), c, 'anon'), public.como(public.um(), c, 'service_role'), public.como(public.um(), 'select * from cockpit.voltas_a_fila()'), public.como(public.um(), 'select * from cockpit.voltas_a_fila()', 'service_role')] loop
    if v is null or v not like '42501|permission denied%' then f := f || ' ' || coalesce(v, 'nulo'); end if;
  end loop;
  if foto <> public.fotos() then f := f || ' escreveu;'; end if;
  call public.caso('a1', f);

  f := '';
  foreach x in array array[public.fora(), null, '00000000-0000-4000-8000-000000000999'] loop
    foreach v in array array[public.como(x, c), public.como(x, $q$select cockpit.marcar_reuniao_nao_realizada(999999, 'errada', 'errado', 999999, 0, null, null)$q$)] loop
      if v not like '42501|cockpit: só para membro do SaaS|||%' then f := f || ' ' || v; end if;
    end loop;
    if public.como(x, 'select count(*) from cockpit.ler_fila_do_dia()') || public.como(x, 'select count(*) from cockpit.ler_fila_do_chat()') || public.como(x, 'select count(*) from cockpit.ler_relacionamentos()') <> '000' then f := f || ' leu;'; end if;
  end loop;
  if foto <> public.fotos() then f := f || ' escreveu;'; end if;
  if public.como(public.um(), c) is distinct from 'true' then f := f || ' o membro não gravou;'; end if;
  call public.caso('a2', f);

  f := '';
  select string_agg(p.proname || ':' || p.prosecdef || ':' || p.provolatile::text || ':' || coalesce(array_to_string(p.proconfig, ','), 'sem') || ':'
                    || (select coalesce(string_agg(r, '' order by r), '-') from unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, p.oid, 'execute'))
                    || ':' || exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0), ' ' order by p.proname)
    into v from pg_proc p where p.pronamespace = 'cockpit'::regnamespace and p.proname in ('voltas_a_fila', 'marcar_reuniao_nao_realizada', 'ler_fila_do_dia', 'ler_fila_do_chat', 'ler_relacionamentos');
  if v is distinct from 'ler_fila_do_chat:true:s:search_path=pg_catalog, pg_temp:authenticated:false ler_fila_do_dia:true:s:search_path=pg_catalog, pg_temp:authenticated:false ler_relacionamentos:true:s:search_path=pg_catalog, pg_temp:authenticated:false '
       || 'marcar_reuniao_nao_realizada:true:v:search_path=pg_catalog, pg_temp:authenticated:false voltas_a_fila:false:s:search_path=pg_catalog, pg_temp:-:false' then f := f || ' ' || coalesce(v, 'nenhuma'); end if;
  foreach x in array array['select count(*) from banco_central.reunioes', 'select count(*) from banco_central.relacionamentos', 'update banco_central.reunioes set situacao = ''cancelada'' returning 1'] loop
    v := public.como(public.um(), x);
    if v not like '42501|%' then f := f || ' ' || x || ': ' || coalesce(v, 'nulo'); end if;
  end loop;
  call public.caso('a3', f);
end $$;

do $$
declare f text := ''; v text; t text; n bigint;
begin
  perform public.montar('auditada'), public.montar('auditada2'); n := (select max(id) from banco_central.auditoria);
  perform set_config('app.usuario', 'FALSO', true), set_config('app.origem', 'FALSA', true);
  v := public.marcar(public.um(), 'auditada');
  select string_agg(tabela || ':' || operacao || ':' || feito_por || ':' || coalesce(origem, '-'), ' ' order by id) into t from banco_central.auditoria where id > n;
  if t is distinct from 'reunioes:UPDATE:qualificadora.um@motim.cc:cockpit relacionamentos:UPDATE:qualificadora.um@motim.cc:cockpit' then f := f || ' ' || coalesce(t, 'sem linha') || ' ' || v; end if;
  if not exists (select 1 from banco_central.auditoria a where a.id > n and a.tabela = 'reunioes' and a.antes ->> 'situacao' = 'marcada' and a.depois ->> 'situacao' = 'nao_compareceu') then f := f || ' sem a situação de antes;'; end if;
  call public.caso('u1', f);
end $$;
create temp table marcou as select public.marcar(public.um(), 'auditada2') v;
insert into public.casos select 'u2', case when v = 'true' and coalesce(current_setting('app.usuario', true), '') = '' and coalesce(current_setting('app.origem', true), '') = '' then 'ok'
  else concat_ws(' ', 'ficou na conexão:', current_setting('app.usuario', true), current_setting('app.origem', true), v) end from marcou;

do $$ begin raise notice 'ENSAIO cockpit_12: %', (select jsonb_object_agg(k, v) from public.casos); end $$;
