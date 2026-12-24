-- Cockpit de pré-vendas, parte 6: a Fila de hoje com a data do próximo toque (MOT-478, épico MOT-212).
-- Nome no Supabase: cockpit_6_data_do_proximo_toque. Vem depois da cockpit_4 (a Fila) e da repositorio_19 ("sem conexão").
--
-- Por quê: as cadências estão sem dias, ordem_canais e n_toques, e a única data do banco era a do toque planejado. Em
-- 24/12/2026, 159 das 190 inscrições ativas apareciam sem data.
--
-- Decisões do Felipe em 24/12/2026 (MOT-478):
--   - "5 dias para todas", "Só dias úteis": 5 dias úteis depois do último toque enviado, ajustável por cadência depois;
--   - Carnaval (segunda e terça) e Corpus Christi "Não contam (sem toque)", como os feriados nacionais;
--   - quem já passou da última copy da cadência fica "Fora da lista, contadas";
--   - o toque planejado só vale se nada saiu depois dele, menos a ligação "sem conexão": "Seguem para nova tentativa"
--     (mantém a decisão de 23/12, MOT-540).
--
-- O que cria ou troca (nada muda no banco_central: nenhuma tabela, visão, coluna, política nem dado):
--   1. cockpit.dia_util(dia): falso no sábado, no domingo, nos 9 feriados nacionais de data fixa e nos móveis, calculados
--      pela Páscoa do ano (Sexta-feira Santa, segunda e terça de Carnaval, Corpus Christi). Sem tabela e sem ano limite;
--      feriado criado por lei nova pede migração. O 20/11 é nacional desde 2024 e aqui vale para qualquer ano. Feriado
--      estadual e municipal conta como dia útil.
--   2. cockpit.somar_dias_uteis(dia, n): o n-ésimo dia útil depois do dia; com n = 0, o próprio dia ou o útil seguinte.
--      As duas são security invoker, sem execute para nenhum papel de fora.
--   3. cockpit.ler_fila_do_dia(dia), mesma assinatura, mesmos itens (as 15 chaves) e versao 'cockpit_2'. Muda só o
--      próximo toque de cada inscrição, nesta ordem:
--      a. o toque planejado com data, se ainda vale; em dia que não é útil, passa para o seguinte;
--      b. senão, o passo depois do maior toque enviado (pulando o que está não enviado ou suspenso), 5 dias úteis depois
--         do último envio. Com cadencias.dias preenchido (o dia de cada toque na cadência), o intervalo é a diferença.
--         O canal vem de ordem_canais, depois da copy do passo, senão "sem canal";
--      c. sem data: nenhum toque enviado nem planejado, ou o passo é maior que n_toques (sem ele, que a última copy).
--      O JSON ganha a chave sem_data_por_motivo, com as duas contagens de (c). A soma delas é contagens.sem_data.
--   A cockpit.ler_fila_do_chat (saas_chat_3) chama esta função e tira os ids das pessoas de vence_hoje e de atrasadas:
--   por isso não há lista nova no JSON. A tela separa as paradas há mais de 30 dias pelos dias_de_atraso.
--   A ordem de atrasadas ganha um critério: entre as que não responderam (e entre as que responderam), as paradas há
--   mais de 30 dias vêm por último. O chat corta o fim da lista que passa de 40 mil caracteres, e sem isso o corte
--   tiraria as recentes e deixaria as paradas. A ordem dentro de cada lista da tela é a de antes.
-- O filtro único de LGPD e do "não quero" (cockpit.pessoas_bloqueadas) não muda.

do $$
begin
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null or to_regprocedure('cockpit.ler_fila_do_dia(date)') is null then
    raise exception 'cockpit_6: aplique antes a cockpit_4_fila_ajustes';
  end if;
  if to_regprocedure('banco_central.texto_sem_conexao(text)') is null then
    raise exception 'cockpit_6: aplique antes a repositorio_19_sem_conexao_nao_e_resposta';
  end if;
  -- a pessoas_bloqueadas() e as duas funções novas são security invoker, sem execute para papel de fora: a Fila só as
  -- chama se tiver o mesmo dono
  if (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure)
     is distinct from current_user then
    raise exception 'cockpit_6: aplique como o dono da cockpit.pessoas_bloqueadas(), não como %', current_user;
  end if;
  if to_regprocedure('cockpit.somar_dias_uteis(date,integer)') is not null then
    raise exception 'cockpit_6: já aplicada';
  end if;
end;
$$;

-- 1. O dia útil ----------------------------------------------------------------------------------------------------

create function cockpit.dia_util(p_dia date)
returns boolean
language plpgsql
immutable
strict
security invoker
set search_path = ''
as $f$
declare
  -- a Páscoa do ano, pelo cálculo gregoriano anônimo (Meeus/Jones/Butcher), só com divisão inteira
  y int := extract(year from p_dia)::int;
  a int := y % 19;
  b int := y / 100;
  c int := y % 100;
  h int := (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30;
  l int := (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7;
  m int := (a + 11 * h + 22 * l) / 451;
  n int := h + l - 7 * m + 114;
  v_pascoa date := make_date(y, n / 31, n % 31 + 1);
begin
  return extract(isodow from p_dia) < 6
    -- feriados nacionais de data fixa, em mês e dia
    and (extract(month from p_dia) * 100 + extract(day from p_dia))::int
        not in (101, 421, 501, 907, 1012, 1102, 1115, 1120, 1225)
    -- segunda e terça de Carnaval, Sexta-feira Santa e Corpus Christi, em dias a partir da Páscoa
    and p_dia - v_pascoa not in (-48, -47, -2, 60);
end;
$f$;

comment on function cockpit.dia_util(date) is
  'Se o dia conta para a cadência: não é sábado, domingo, feriado nacional, segunda nem terça de Carnaval, nem Corpus Christi (decisão do Felipe, 24/12/2026, MOT-478). Os móveis saem da Páscoa do ano, sem tabela. Feriado estadual e municipal conta como dia útil. Sem execute para papel de fora.';

revoke all on function cockpit.dia_util(date) from public, anon, authenticated, service_role;

create function cockpit.somar_dias_uteis(p_dia date, p_dias integer)
returns date
language plpgsql
immutable
strict
security invoker
set search_path = ''
as $f$
declare
  v date := p_dia;
begin
  if p_dias < 0 or p_dias > 366 then
    raise exception 'somar_dias_uteis: de 0 a 366 dias, não %', p_dias using errcode = '22023';
  end if;
  while p_dias = 0 and not cockpit.dia_util(v) loop
    v := v + 1;
  end loop;
  for i in 1 .. p_dias loop
    loop
      v := v + 1;
      exit when cockpit.dia_util(v);
    end loop;
  end loop;
  return v;
end;
$f$;

comment on function cockpit.somar_dias_uteis(date, integer) is
  'O n-ésimo dia útil (cockpit.dia_util) depois do dia; com n = 0, o próprio dia ou, se ele não for útil, o útil seguinte. MOT-478. Sem execute para papel de fora.';

revoke all on function cockpit.somar_dias_uteis(date, integer) from public, anon, authenticated, service_role;

-- 2. A Fila de hoje ------------------------------------------------------------------------------------------------

create or replace function cockpit.ler_fila_do_dia(p_dia date default null)
returns table (fila jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  -- Padrão: hoje em São Paulo (a Fila é do dia em curso; o Painel da cockpit_1 fecha o dia anterior). Um dia no futuro
  -- vira hoje (MOT-499: antes, uma data futura punha em "atrasadas" toda ativa com toque planejado).
  v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro. Quando a atribuição e o login forem decididos, o
  -- filtro entra aqui e só aqui.
  with ativas as (
    select i.id, i.cadencia_id, i.pessoa_id, i.empresa_id, c.dias, c.ordem_canais, c.n_toques
    from banco_central.v_inscricoes i
    join banco_central.v_cadencias c on c.id = i.cadencia_id
    join banco_central.pessoas p on p.id = i.pessoa_id
    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso
      and c.situacao = 'em_andamento'
      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')
      -- LGPD e "não quero": o filtro único (MOT-499)
      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),
  enviados as (  -- o último dia com envio (em São Paulo) e o maior toque enviado; o convite do LinkedIn é o toque 0
    select t.inscricao_id, max((t.enviado_em at time zone 'America/Sao_Paulo')::date) dia, max(t.toque_n)::int toque_n
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'enviado' and t.enviado_em is not null
    group by t.inscricao_id),
  planejado as (  -- o toque planejado com o dia (em São Paulo) mais antigo de cada inscrição; empate: o menor toque_n
    select distinct on (t.inscricao_id)
           t.inscricao_id, t.toque_n, t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date dia
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    left join enviados e on e.inscricao_id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'planejado' and t.enviado_em is not null
      -- só vale se nada saiu depois dele; no mesmo dia, decide o número do toque
      and (e.inscricao_id is null
           or (t.enviado_em at time zone 'America/Sao_Paulo')::date > e.dia
           or ((t.enviado_em at time zone 'America/Sao_Paulo')::date = e.dia and t.toque_n > e.toque_n)
           -- a ligação que não completou ("sem conexão", MOT-540) vale sempre: a pessoa segue para nova tentativa
           or exists (select 1 from banco_central.v_respostas r
                       where r.toque_id = t.id and r.excluido_em is null and r.tipo = 'registro_time'
                         and banco_central.texto_sem_conexao(r.resumo)))
    order by t.inscricao_id, (t.enviado_em at time zone 'America/Sao_Paulo')::date, t.toque_n nulls last,
             t.enviado_em, t.id),
  seguinte as (  -- sem planejado que valha: o passo depois do maior toque enviado, contado do último dia com envio
    select e.inscricao_id, e.dia, s.passo,
           coalesce(nullif(btrim(a.ordem_canais[s.passo]), ''),
                    (select cp.canal from banco_central.v_copies cp
                      where cp.cadencia_id = a.cadencia_id and cp.toque_n = s.passo and cp.excluido_em is null
                        and nullif(btrim(cp.canal), '') is not null
                      order by cp.id limit 1)) canal,
           -- dias é o dia de cada toque na cadência: o intervalo é a diferença. Sem ela, ou fora de 1 a 60, valem 5
           coalesce((select x.n from (select a.dias[s.passo]::int - a.dias[e.toque_n]::int n) x
                      where x.n between 1 and 60), 5) intervalo,
           -- passou do total de toques da cadência ou, sem ele, da última copy; sem nenhum dos dois, não há fim
           coalesce(s.passo > coalesce(a.n_toques, (select max(cp.toque_n) from banco_central.v_copies cp
                                                     where cp.cadencia_id = a.cadencia_id and cp.excluido_em is null)),
                    false) terminou
    from enviados e
    join ativas a on a.id = e.inscricao_id
    cross join lateral (  -- pula o passo que a Central marcou como não enviado ou suspenso
      select min(m.n) passo from generate_series(e.toque_n + 1, e.toque_n + 60) m(n)
      where not exists (select 1 from banco_central.v_toques t
                         where t.inscricao_id = e.inscricao_id and t.toque_n = m.n and t.excluido_em is null
                           and t.envio in ('nao_enviado', 'suspenso'))) s
    where not exists (select 1 from planejado pl where pl.inscricao_id = e.inscricao_id)),
  proximo as materialized (  -- calculado uma vez só. Nenhum toque vence em dia que não é útil: o planejado passa para o dia útil seguinte
    select pl.inscricao_id, pl.toque_n::int toque_n, pl.canal, cockpit.somar_dias_uteis(pl.dia, 0) vence_em
    from planejado pl
    union all
    select s.inscricao_id, s.passo, s.canal, cockpit.somar_dias_uteis(s.dia, s.intervalo)
    from seguinte s where not s.terminou),
  itens as (
    select a.id inscricao, a.cadencia_id cadencia, e.codigo estrategia, pr.toque_n passo,
           coalesce(nullif(btrim(pr.canal), ''), 'sem canal') canal, pr.vence_em, v_dia - pr.vence_em dias_de_atraso,
           exists (select 1 from banco_central.v_respostas r where r.inscricao_id = a.id and r.excluido_em is null
                                                          and r.tipo = 'humana') respondeu,
           (select max((t.enviado_em at time zone 'America/Sao_Paulo')::date) from banco_central.v_toques t
             where t.inscricao_id = a.id and t.excluido_em is null and t.envio = 'enviado') ultimo_toque_em,
           nullif(btrim(p.nome), '') nome, nullif(btrim(p.cargo), '') cargo,
           coalesce(nullif(btrim(ei.nome), ''), nullif(btrim(ep.nome), '')) empresa,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')
             order by array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status), ct.id
             limit 1) email,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'telefone' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')
             order by array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status), ct.id
             limit 1) telefone,
           nullif(btrim(p.linkedin_url), '') linkedin
    from ativas a
    join proximo pr on pr.inscricao_id = a.id
    join banco_central.pessoas p on p.id = a.pessoa_id
    join banco_central.v_cadencias c on c.id = a.cadencia_id
    left join banco_central.v_estrategias e on e.id = c.estrategia_id
    left join banco_central.empresas ei on ei.id = a.empresa_id
    left join banco_central.empresas ep on ep.id = p.empresa_id
    where pr.vence_em <= v_dia),
  lista as (
    select i.vence_em = v_dia hoje, jsonb_agg(jsonb_build_object(
             'inscricao', i.inscricao, 'cadencia', i.cadencia, 'estrategia', i.estrategia, 'passo', i.passo,
             'canal', i.canal, 'vence_em', i.vence_em, 'dias_de_atraso', i.dias_de_atraso, 'respondeu', i.respondeu,
             'ultimo_toque_em', i.ultimo_toque_em, 'nome', i.nome, 'cargo', i.cargo, 'empresa', i.empresa,
             'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin)
           order by i.respondeu desc, i.dias_de_atraso > 30, i.vence_em, i.cadencia, i.passo nulls last, i.inscricao) j,
           count(*) n
    from itens i group by 1)
  select jsonb_build_object(
    'versao', 'cockpit_2',
    'dia', v_dia,
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object(
      'ativas', (select count(*) from ativas),
      'vence_hoje', coalesce((select n from lista where hoje), 0),
      'atrasadas', coalesce((select n from lista where not hoje), 0),
      'sem_data', (select count(*) from ativas a where not exists (select 1 from proximo pr where pr.inscricao_id = a.id)),
      'depois_do_dia', (select count(*) from proximo pr where pr.vence_em > v_dia)),
    'sem_data_por_motivo', jsonb_build_object(
      'nenhum_toque', (select count(*) from ativas a
                        where not exists (select 1 from proximo pr where pr.inscricao_id = a.id)
                          and not exists (select 1 from seguinte s where s.inscricao_id = a.id)),
      'cadencia_terminada', (select count(*) from seguinte s where s.terminou)),
    'vence_hoje', coalesce((select j from lista where hoje), '[]'::jsonb),
    'atrasadas', coalesce((select j from lista where not hoje), '[]'::jsonb),
    'sem_dado', jsonb_build_object(
      'data_do_proximo_toque', 'falta: data do próximo toque',
      'tarefas_hubspot', 'falta: HubSpot'));
end;
$f$;

comment on function cockpit.ler_fila_do_dia(date) is
  'Fila de hoje do Cockpit de pré-vendas para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: as inscrições ativas cujo próximo toque vence no dia e as atrasadas, com cadência, estratégia, passo, canal, data, se respondeu, último toque, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. A data é a do toque planejado, se nada saiu depois dele ou se a ligação ficou "sem conexão"; senão, 5 dias úteis depois do último toque enviado, ou o ritmo de cadencias.dias. Sem data, com a contagem por motivo: nenhum toque, ou passou da última copy. Pessoa de cockpit.pessoas_bloqueadas() nunca aparece nem conta. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-477, MOT-499, MOT-478).';

-- create or replace mantém os grants; repetidos para a função ficar igual à da cockpit_4 mesmo que alguém tenha mexido.
revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;
