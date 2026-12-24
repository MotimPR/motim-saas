-- Chat do Cockpit, PR 3: as leituras do banco que a edge function cockpit-chat usa (MOT-542, filho do MOT-497, épico
-- MOT-212).
-- Nome no Supabase: saas_chat_3_ferramentas_de_leitura. Vem depois da saas_chat_1 e da cockpit_4. Não depende da
-- saas_chat_2 (MOT-543), que já está aplicada.
--
-- O que cria: três funções no esquema cockpit. Nenhuma tabela, visão, política ou grant de tabela. Nenhuma escreve.
--   1. cockpit.ler_atividades_por_estrategia(de, ate, estrategia): só totais, por estratégia e canal e por dia e canal.
--   2. cockpit.ler_fila_do_chat(dia): o mesmo JSON da cockpit.ler_fila_do_dia e, à parte, os ids das pessoas dele. A fila
--      da tela não traz o id da pessoa, e a chat_gravar_resposta exige toda pessoa que o modelo recebeu.
--   3. cockpit.ler_historico_do_chat(pergunta): as perguntas e respostas anteriores da conversa e os ids das pessoas delas.
--
-- LGPD:
--   - todas usam o filtro único, cockpit.pessoas_bloqueadas(). No histórico ele importa porque a pessoa pode ter dito
--     "não quero" depois da resposta gravada: o par de pergunta e resposta ligado a ela não volta ao modelo;
--   - no histórico, o par ligado a uma pessoa que não existe mais em banco_central.pessoas (excluída ou juntada a outro
--     registro) também não volta. Sem isso, a chat_gravar_resposta mascararia toda resposta seguinte da conversa;
--   - as atividades são só totais, mas passam pelo filtro (decisão do DESENHO, MOT-497). Por isso podem dar menos que o
--     Painel, que conta todo mundo. Inscrição sem pessoa ligada não dá para conferir no filtro: fica fora, e a saída diz
--     quantos toques do período ficaram fora por isso.
--
-- Reuniões (decisão do Felipe, 24/12/2026): por período, só as realizadas. A marcação não tem data no banco (ver a
-- cockpit_5), então pedidas e marcadas ficam só no funil do Painel. Aqui entram também as estratégias encerradas e as
-- excluídas; o funil do Painel só conta as que têm cadência em andamento ou em
-- pausa. Por isso as realizadas podem dar mais que lá.
--
-- O histórico só abre com a pergunta já aberta: a função recebe o id da pergunta, confere que ela é de quem chama e que o
-- uso dela está em aberto. Assim a leitura é sempre depois da hora da pergunta, e a chat_gravar_resposta enxerga qualquer
-- exclusão feita a partir dela.

do $$
begin
  if to_regprocedure('saas.chat_abrir_pergunta(bigint,text)') is null or to_regclass('saas.chat_uso') is null then
    raise exception 'saas_chat_3: aplique antes a saas_chat_1_historico_e_registro';
  end if;
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null or to_regprocedure('cockpit.ler_fila_do_dia(date)') is null then
    raise exception 'saas_chat_3: aplique antes a cockpit_4_fila_ajustes';
  end if;
  -- a pessoas_bloqueadas() é security invoker, sem execute para papel de fora: só o dono dela a chama
  if (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure)
     is distinct from current_user then
    raise exception 'saas_chat_3: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;
  end if;
  -- as tabelas do chat têm RLS forçada
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_chat_3: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('cockpit.ler_atividades_por_estrategia(date,date,text)') is not null then
    raise exception 'saas_chat_3: já aplicada';
  end if;
end $$;

-- 1. As atividades, só em totais -------------------------------------------------------------------------------------

create function cockpit.ler_atividades_por_estrategia(p_de date, p_ate date, p_estrategia text default null)
returns table (atividades jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_ate date := least(p_ate, v_hoje);  -- como na Fila: o futuro vira hoje
  v_estrategia text := lower(nullif(btrim(p_estrategia), ''));
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;
  if p_de is null or p_ate is null or p_de > v_ate or v_ate - p_de > 30 then
    raise exception 'atividades: o período vai de 1 a 31 dias, e o começo não pode ser depois do fim nem de hoje'
      using errcode = '22023';
  end if;

  return query
  with insc as (  -- as inscrições do recorte; pes nulo = não dá para conferir no filtro
    select i.id, i.pessoa_id pes, coalesce(e.codigo, 'sem estratégia') est
    from banco_central.v_inscricoes i
    left join banco_central.v_cadencias c on c.id = i.cadencia_id
    left join banco_central.v_estrategias e on e.id = c.estrategia_id
    where i.excluido_em is null
      and (v_estrategia is null or lower(e.codigo) = v_estrategia)
      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),
  fatos as (  -- uma linha por toque enviado, resposta humana ou reunião realizada; d nulo = sem data
    select 'toque' tipo, t.inscricao_id insc, t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_toques t where t.excluido_em is null and t.envio = 'enviado'
    union all
    select 'resposta', r.inscricao_id, r.canal, (r.recebida_em at time zone 'America/Sao_Paulo')::date
    from banco_central.v_respostas r where r.excluido_em is null and r.tipo = 'humana'
    union all
    select 'reuniao', re.inscricao_id, re.canal_pedido, (re.data_reuniao at time zone 'America/Sao_Paulo')::date
    from banco_central.v_reunioes re where re.excluido_em is null and re.situacao = 'realizada'),
  base as (
    select f.tipo, f.d, n.est, n.pes,
           case when lower(btrim(f.canal)) = 'whatsapp' then 'WhatsApp'  -- a Central tem as duas grafias
                else coalesce(nullif(btrim(f.canal), ''), 'sem canal') end canal
    from fatos f join insc n on n.id = f.insc),
  janela as (select * from base b where b.pes is not null and b.d between p_de and v_ate),
  por_estrategia as (
    select j.est, j.canal, count(*) filter (where j.tipo = 'toque') toques,
           count(*) filter (where j.tipo = 'resposta') respostas, count(*) filter (where j.tipo = 'reuniao') realizadas
    from janela j group by 1, 2),
  por_dia as (
    select j.d, j.canal, count(*) filter (where j.tipo = 'toque') toques,
           count(*) filter (where j.tipo = 'resposta') respostas, count(*) filter (where j.tipo = 'reuniao') realizadas
    from janela j group by 1, 2)
  select jsonb_build_object(
    'versao', 'saas_chat_3',
    'de', p_de,
    'ate', v_ate,
    'escopo', 'time inteiro',
    'estrategia_existe', case when v_estrategia is not null then
      exists (select 1 from banco_central.v_estrategias e where lower(e.codigo) = v_estrategia) end,
    'por_estrategia', coalesce((select jsonb_agg(jsonb_build_object(
        'estrategia', x.est, 'canal', x.canal, 'toques', x.toques, 'respostas', x.respostas,
        'reunioes_realizadas', x.realizadas) order by x.est, x.canal)
      from por_estrategia x), '[]'::jsonb),
    'por_dia', coalesce((select jsonb_agg(jsonb_build_object(
        'dia', x.d, 'canal', x.canal, 'toques', x.toques, 'respostas', x.respostas,
        'reunioes_realizadas', x.realizadas) order by x.d, x.canal)
      from por_dia x), '[]'::jsonb),
    'fora_do_periodo_por_falta_de_data', jsonb_build_object(
      'toques', (select count(*) from base b where b.pes is not null and b.d is null and b.tipo = 'toque'),
      'respostas', (select count(*) from base b where b.pes is not null and b.d is null and b.tipo = 'resposta'),
      'reunioes_realizadas', (select count(*) from base b where b.pes is not null and b.d is null and b.tipo = 'reuniao')),
    'toques_sem_pessoa_ligada', (select count(*) from base b
      where b.pes is null and b.tipo = 'toque' and b.d between p_de and v_ate));
end;
$f$;

comment on function cockpit.ler_atividades_por_estrategia(date, date, text) is
  'Ferramenta atividades_por_estrategia do chat do Cockpit (MOT-542): toques enviados, respostas humanas e reuniões realizadas de um período de até 31 dias (fim no máximo hoje em São Paulo), por estratégia e canal e por dia e canal, com filtro opcional pelo código da estratégia. Só totais, sem pessoa de cockpit.pessoas_bloqueadas() nem inscrição sem pessoa ligada, e com as estratégias encerradas, então pode dar diferente do Painel. Zero linhas para quem não é membro (saas.e_membro).';

-- 2. A Fila, com as pessoas que ela traz -----------------------------------------------------------------------------

create function cockpit.ler_fila_do_chat(p_dia date default null)
returns table (fila jsonb, pessoas bigint[])
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_fila jsonb;
  v_pessoas bigint[];
  v_itens int;
begin
  -- a conferência do membro é a da ler_fila_do_dia: zero linhas dela, zero linhas daqui
  select f.fila into v_fila from cockpit.ler_fila_do_dia(p_dia) f;
  if v_fila is null then
    return;
  end if;
  -- stable: a mesma foto do banco nas duas consultas
  select coalesce(array_agg(distinct i.pessoa_id), '{}'), count(*) into v_pessoas, v_itens
    from jsonb_array_elements((v_fila -> 'vence_hoje') || (v_fila -> 'atrasadas')) x
    join banco_central.inscricoes i on i.id = (x ->> 'inscricao')::bigint and i.pessoa_id is not null;
  -- item sem pessoa achada: a exclusão pela LGPD não encontraria a resposta depois. Melhor não responder
  if v_itens <> jsonb_array_length(v_fila -> 'vence_hoje') + jsonb_array_length(v_fila -> 'atrasadas') then
    raise exception 'fila do chat: há item sem pessoa ligada' using errcode = '55000';
  end if;
  return query select v_fila, v_pessoas;
end;
$f$;

comment on function cockpit.ler_fila_do_chat(date) is
  'Ferramenta fila_do_dia do chat do Cockpit (MOT-542): o JSON da cockpit.ler_fila_do_dia, sem mudança, e os ids de todas as pessoas dele, que a edge function manda na chat_gravar_resposta e não mostra ao modelo. Erro 55000 se algum item não tiver pessoa ligada. Zero linhas para quem não é membro.';

-- 3. O histórico da conversa -----------------------------------------------------------------------------------------

create function cockpit.ler_historico_do_chat(p_pergunta bigint)
returns table (historico jsonb, pessoas bigint[])
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_conversa bigint;
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;
  select m.conversa_id into v_conversa
    from saas.chat_mensagens m
    join saas.chat_uso u on u.pergunta_id = m.id
   where m.id = p_pergunta and m.autor = auth.uid() and m.mascarada_em is null and u.situacao = 'aberta';
  if not found then
    return;
  end if;

  return query
  with pares as (  -- pergunta respondida, antes desta
    select q.id, q.texto pergunta, r.id resposta_id, r.texto resposta, q.mascarada_em is not null or r.mascarada_em is not null
             or exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = r.id
                          and (not exists (select 1 from banco_central.pessoas p where p.id = mp.pessoa_id)
                               or exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = mp.pessoa_id))) fora
    from saas.chat_mensagens q
    join saas.chat_mensagens r on r.pergunta_id = q.id
    where q.conversa_id = v_conversa and q.id < p_pergunta),
  recentes as (  -- os últimos 10 pares que podem voltar, até 40 mil caracteres somados do mais novo para o mais velho
    select x.id, x.pergunta, x.resposta_id, x.resposta
    from (select p.*, row_number() over (order by p.id desc) n,
                 sum(length(p.pergunta) + length(p.resposta)) over (order by p.id desc) tam
          from pares p where not p.fora) x
    where x.n <= 10 and x.tam <= 40000)
  select jsonb_build_object(
           'mensagens', coalesce((select jsonb_agg(jsonb_build_object('pergunta', c.pergunta, 'resposta', c.resposta)
                                                   order by c.id) from recentes c), '[]'::jsonb),
           'omitidas', (select count(*) from pares) - (select count(*) from recentes)),
         coalesce((select array_agg(distinct mp.pessoa_id) from saas.chat_mensagem_pessoas mp
                    where mp.mensagem_id in (select c.resposta_id from recentes c)), '{}'::bigint[]);
end;
$f$;

comment on function cockpit.ler_historico_do_chat(bigint) is
  'O começo da conversa para o modelo (MOT-542): até 10 pares de pergunta e resposta anteriores à pergunta dada, com no máximo 40 mil caracteres, e os ids das pessoas ligadas a eles, que a edge function repete na chat_gravar_resposta. Fica fora o par mascarado e o ligado a pessoa bloqueada (cockpit.pessoas_bloqueadas) ou que não existe mais; omitidas diz quantos pares ficaram fora. Zero linhas se a pergunta não é de quem chama, já fechou ou foi mascarada, e para quem não é membro.';

-- Acesso: só a conta logada, e cada função confere o membro. A service_role fica de fora, como na cockpit_1.
revoke all on function cockpit.ler_atividades_por_estrategia(date, date, text) from public, anon, authenticated, service_role;
revoke all on function cockpit.ler_fila_do_chat(date) from public, anon, authenticated, service_role;
revoke all on function cockpit.ler_historico_do_chat(bigint) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_atividades_por_estrategia(date, date, text) to authenticated;
grant execute on function cockpit.ler_fila_do_chat(date) to authenticated;
grant execute on function cockpit.ler_historico_do_chat(bigint) to authenticated;
