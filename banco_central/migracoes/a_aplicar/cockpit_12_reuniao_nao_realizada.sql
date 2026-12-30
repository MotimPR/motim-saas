-- Cockpit de pré-vendas, parte 12: a reunião que não aconteceu (MOT-569, US-16, épico MOT-212).
-- Nome no Supabase: cockpit_12_reuniao_nao_realizada. Vem depois da cockpit_11, que tem de estar aplicada.
--
-- Por quê: quando a pessoa falta à reunião, não há onde marcar isso, e ela não volta à lista de trabalho. A Fila só mostra
-- os andamentos "Em trabalho", "Vai começar" e "Aguardando resposta", e quem tinha reunião fica em "Reunião marcada", que a
-- cópia diária regrava com o valor da Central. Em 26/12/2026, só com SELECT: toda reunião tem relacionamento da
-- mesma pessoa e inscrição, e nenhuma é de pessoa bloqueada.
--
-- O que cria ou troca (só no esquema cockpit; nada muda no banco_central):
--   1. cockpit.voltas_a_fila(): quem volta à Fila por causa de uma reunião que não aconteceu, e em que dia. A Fila e a
--      escrita leem daqui. Entra o relacionamento em "retomar" com dia de retomada, se a última reunião da inscrição está
--      como "não compareceu" ou "cancelada". A última é a mesma que a aba de Relacionamentos mostra. Quem já tem outra
--      reunião em agendamento ou marcada, de qualquer data, não volta por causa da antiga; nem quem teve outra realizada
--      depois dela, também quando a realizada não tem data (aí vale a ordem de entrada no banco). O andamento e a situação
--      da cadência não contam. O dia que não é útil passa para o útil seguinte, como o resto da Fila (MOT-478). Só com o mês
--      de retomada, a pessoa não entra: não há dia para mostrar.
--   2. cockpit.marcar_reuniao_nao_realizada(...): a situação da reunião (o motivo é a própria situação) e, na mesma
--      transação, o próximo passo e o dia da retomada no relacionamento, que volta para "retomar" de qualquer situação. Os
--      dois campos são obrigatórios, e o dia é hoje ou depois.
--        - "Não compareceu" não vale para a reunião de um dia que ainda não chegou, em Brasília (decisão do Felipe,
--          27/12/2026: "Bloquear já"). A de hoje, a que não tem data e a "cancelada" de qualquer dia valem.
--        - Trava a pessoa, o relacionamento e a reunião, nessa ordem, a mesma da cockpit_8 e da apagar_pessoa_lgpd, que
--          começa com for update na pessoa e, nas linhas de outras pessoas, também mexe no relacionamento antes da reunião:
--          uma espera a outra, sem impasse. Só grava se a situação da reunião e a versão do relacionamento forem as que a
--          tela leu; senão, PT409 e nada muda. A reunião não tem coluna de versão: quem faz esse papel é a situação lida.
--        - Pessoa bloqueada (cockpit.relacionamentos_bloqueados): a reunião é marcada, e o próximo passo não é gravado
--          (card, item 5). Devolve false. A tela não lista quem está bloqueado; isto vale para o bloqueio que chegou depois
--          de a tela abrir.
--        - Antes de confirmar, confere em voltas_a_fila() que a pessoa volta mesmo. Se não voltar (há outra reunião nova, a
--          inscrição ou a cadência foi excluída, ou a inscrição é de outra pessoa), P0002 e nada fica gravado.
--        - Não há "desfazer": a correção é no banco, e o valor de antes está na auditoria.
--        - A reunião de quem não tem relacionamento não aparece na aba: o relacionamento nasce antes, em "Aberturas"
--          (cockpit.criar_relacionamento, cockpit_9). Em 26/12/2026 não há nenhuma assim.
--   3. cockpit.ler_fila_do_dia(dia): mesma assinatura e mesma versao, 'cockpit_2'. Quem está em voltas_a_fila() entra nas
--      listas vence_hoje e atrasadas e em contagens.ativas, com o dia do retorno no lugar do toque da cadência: antes dele,
--      não aparece. O item dessas pessoas tem passo nulo e duas chaves a mais, reuniao_nao_realizada (o motivo) e
--      proximo_passo. Os outros itens seguem com as 15 chaves de antes. A pessoa sai da Fila quando alguém muda o dia ou a
--      situação no relacionamento.
--   4. cockpit.ler_fila_do_chat(dia): tira o proximo_passo do JSON, que vai inteiro ao modelo. O texto é livre, escrito pelo
--      time. O modelo vê a pessoa e que a reunião não aconteceu. O resto da função é o de antes.
--   5. cockpit.ler_relacionamentos(dia): um campo a mais por item, reuniao, o id que a tela devolve no item 2.
-- As contas não mudam: Painel, funil, taxas e atividades contam a situação da reunião, e a que não aconteceu sai das
-- realizadas sozinha. Em "Marcadas" e na taxa de reunião, a pessoa continua se a Central diz "Sim" em "Gerou reunião?".
-- O que é reunião realizada (MOT-315) segue sem decisão e não muda aqui.
--
-- Erros da escrita, sempre com texto fixo, porque a mensagem vai para o navegador e para o log do banco: 42501 (não é membro),
-- 22023 (valor fora do aceito), P0002 (não está disponível) e PT409 (outra pessoa gravou antes).

do $$
declare r record; f pg_catalog.pg_proc;
begin
  if exists (select 1 from pg_catalog.pg_proc p where p.pronamespace = 'cockpit'::regnamespace
             and p.proname in ('voltas_a_fila', 'marcar_reuniao_nao_realizada')) then
    raise exception 'cockpit_12: já aplicada';
  end if;
  -- as três funções trocadas são as conferidas em produção em 26/12/2026, e as que esta migração chama têm o mesmo dono
  for r in select v.funcao, v.corpo from (values
      ('cockpit.ler_fila_do_dia(date)', '1c9130bd57c640060850a53cd57ca75c'),
      ('cockpit.ler_fila_do_chat(date)', '96a0ecb4b8940ed3d42aa831ccf5f39f'),
      ('cockpit.ler_relacionamentos(date)', 'ff4225c931107ac2a7da0b267600a687'),
      ('cockpit.somar_dias_uteis(date,integer)', null),
      ('cockpit.pessoas_bloqueadas()', null),
      ('cockpit.relacionamentos_bloqueados()', null)) v(funcao, corpo) loop
    select p.* into f from pg_catalog.pg_proc p where p.oid = to_regprocedure(r.funcao);
    if not found then
      raise exception 'cockpit_12: falta a %', r.funcao;
    end if;
    if md5(replace(f.prosrc, E'\r', '')) <> r.corpo then
      raise exception 'cockpit_12: a % não é a versão conferida; releia antes de mudar', r.funcao;
    end if;
    if pg_get_userbyid(f.proowner) <> current_user then
      raise exception 'cockpit_12: aplique como o dono da %, não como %', r.funcao, current_user;
    end if;
  end loop;
  -- a versão que sobe, o carimbo e a auditoria são gatilhos das tabelas: sem eles, a escrita perderia a trava e o registro
  if (select count(*) from pg_catalog.pg_trigger g
      where not g.tgisinternal and g.tgenabled = 'O'
        and (g.tgrelid, g.tgname) in (('banco_central.relacionamentos'::regclass, 'd_versao'),
                                      ('banco_central.relacionamentos'::regclass, 'c_carimbo'),
                                      ('banco_central.relacionamentos'::regclass, 'zz_auditoria'),
                                      ('banco_central.reunioes'::regclass, 'c_carimbo'),
                                      ('banco_central.reunioes'::regclass, 'zz_auditoria'))) <> 5 then
    raise exception 'cockpit_12: falta um gatilho de versão, carimbo ou auditoria nos relacionamentos ou nas reuniões';
  end if;
end;
$$;

-- 1. Quem volta à Fila ----------------------------------------------------------------------------------------------

create function cockpit.voltas_a_fila()
returns table (inscricao_id bigint, volta_em date, canal text, reuniao text, proximo_passo text)
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  select distinct on (i.id) i.id, cockpit.somar_dias_uteis(r.retomar_em, 0),
         case r.canal when 'linkedin' then 'LinkedIn' when 'email' then 'E-mail' when 'whatsapp' then 'WhatsApp' end,
         re.situacao, nullif(btrim(r.proximo_passo), '')
  from banco_central.v_relacionamentos r
  join banco_central.v_inscricoes i on i.id = r.inscricao_id and i.pessoa_id = r.pessoa_id
  join banco_central.v_cadencias c on c.id = i.cadencia_id
  cross join lateral (  -- a última reunião da inscrição, pela mesma ordem da cockpit.ler_relacionamentos
    select r2.id, r2.situacao from banco_central.v_reunioes r2
    where r2.inscricao_id = i.id
    order by r2.data_reuniao desc nulls last, r2.id desc
    limit 1) re
  where r.situacao = 'retomar' and r.retomar_em is not null
    and re.situacao in ('nao_compareceu', 'cancelada')
    and not exists (  -- já há outra: em aberto, de qualquer data, ou realizada sem data e registrada depois
      select 1 from banco_central.v_reunioes n
      where n.inscricao_id = i.id
        and (n.situacao in ('em_agendamento', 'marcada')
             or (n.situacao = 'realizada' and n.data_reuniao is null and n.id > re.id)))
    and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)
  order by i.id, r.retomar_em, r.id
$f$;

comment on function cockpit.voltas_a_fila() is
  'Quem volta à Fila de hoje porque a reunião não aconteceu, e em que dia (MOT-569): relacionamento em "retomar" com dia de retomada, cuja última reunião da inscrição está como nao_compareceu ou cancelada, sem outra em agendamento, marcada ou realizada depois; uma linha por inscrição. O dia é o da retomada ou, se ele não for útil, o útil seguinte. Não depende do andamento nem da situação da cadência. Sem relacionamento de cockpit.relacionamentos_bloqueados(). Sem execute para papel de fora: a cockpit.ler_fila_do_dia e a cockpit.marcar_reuniao_nao_realizada a chamam.';

revoke all on function cockpit.voltas_a_fila() from public, anon, authenticated, service_role;

-- 2. Marcar a reunião e o retorno, juntos ---------------------------------------------------------------------------

create function cockpit.marcar_reuniao_nao_realizada(p_reuniao bigint, p_situacao_lida text, p_motivo text, p_relacionamento bigint,
                                                     p_versao integer, p_proximo_passo text, p_retomar_em date)
returns boolean
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_passo text := nullif(btrim(p_proximo_passo, E' \t\r\n'), '');
  v_pessoa bigint;
  v_inscricao bigint;
  v_quando timestamptz;
  v_email text;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';
  end if;
  if p_motivo is null or p_motivo not in ('nao_compareceu', 'cancelada') then
    raise exception 'cockpit: motivo fora da lista' using errcode = '22023';
  end if;
  if p_situacao_lida is null or p_situacao_lida not in ('em_agendamento', 'marcada', 'realizada') then
    raise exception 'cockpit: situação da reunião fora da lista' using errcode = '22023';
  end if;
  if v_passo is null or length(v_passo) > 2000 then
    raise exception 'cockpit: o próximo passo tem de ter de 1 a 2000 caracteres' using errcode = '22023';
  end if;
  if p_retomar_em is null or p_retomar_em not between v_hoje and '2099-12-31' then
    raise exception 'cockpit: o dia da retomada tem de ser hoje ou depois' using errcode = '22023';
  end if;

  -- as travas da cockpit.travar_relacionamento, que recusa o bloqueado; aqui ele ainda pode ter a reunião marcada
  select r.pessoa_id, r.inscricao_id into v_pessoa, v_inscricao from banco_central.relacionamentos r where r.id = p_relacionamento;
  perform 1 from banco_central.pessoas p where p.id = v_pessoa for share;
  if found then
    perform 1 from banco_central.relacionamentos r
     where r.id = p_relacionamento and r.pessoa_id = v_pessoa and r.inscricao_id = v_inscricao and r.excluido_em is null for update;
  end if;
  if found then
    perform 1 from banco_central.reunioes m where m.id = p_reuniao and m.inscricao_id = v_inscricao and m.excluido_em is null for update;
  end if;
  if not found then
    raise exception 'cockpit: esta reunião não está mais disponível' using errcode = 'P0002';
  end if;
  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());
  perform set_config('app.usuario', v_email, true), set_config('app.origem', 'cockpit', true);

  update banco_central.reunioes m set situacao = p_motivo where m.id = p_reuniao and m.situacao = p_situacao_lida
  returning m.data_reuniao into v_quando;
  if not found then
    raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';
  end if;
  -- a data é a de depois das travas; a recusa desfaz a gravação de cima
  if p_motivo = 'nao_compareceu' and (v_quando at time zone 'America/Sao_Paulo')::date > v_hoje then
    raise exception 'cockpit: a reunião ainda não aconteceu' using errcode = '22023';
  end if;
  -- o bloqueio, numa consulta nova, depois das travas: vê o que foi confirmado enquanto esta escrita esperava
  if exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = p_relacionamento) then
    return false;
  end if;
  update banco_central.relacionamentos r
     set situacao = 'retomar', proximo_passo = v_passo, retomar_em = p_retomar_em, retomar_mes = null
   where r.id = p_relacionamento and r.versao = p_versao;
  if not found then
    raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';
  end if;
  -- a promessa da tela: gravou, a pessoa volta à Fila. Se não voltaria, nada fica gravado
  if not exists (select 1 from cockpit.voltas_a_fila() v where v.inscricao_id = v_inscricao) then
    raise exception 'cockpit: esta reunião não está mais disponível' using errcode = 'P0002';
  end if;
  return true;
end;
$f$;

comment on function cockpit.marcar_reuniao_nao_realizada(bigint, text, text, bigint, integer, text, date) is
  'Marca uma reunião como não realizada (nao_compareceu ou cancelada) e grava, na mesma transação, o próximo passo e o dia da retomada no relacionamento da mesma inscrição, que volta para "retomar"; a pessoa volta à Fila de hoje nesse dia. Só para membro (saas.e_membro). p_situacao_lida e p_versao são a situação da reunião e o versao_do_registro que a tela leu: se algum mudou, recusa com PT409 e nada muda. Recusa com 22023 o nao_compareceu de uma reunião de dia depois de hoje, em Brasília. Recusa com P0002 a reunião ou o relacionamento inexistente ou excluído, os que não são da mesma inscrição e o caso em que a pessoa não voltaria à Fila. Se o relacionamento está em cockpit.relacionamentos_bloqueados(), marca só a reunião e devolve false; senão, true. Quem gravou sai do login, na auditoria. Rota de escrita do app do SaaS (MOT-569).';

revoke all on function cockpit.marcar_reuniao_nao_realizada(bigint, text, text, bigint, integer, text, date)
  from public, anon, authenticated, service_role;
grant execute on function cockpit.marcar_reuniao_nao_realizada(bigint, text, text, bigint, integer, text, date) to authenticated;

-- 3. A Fila de hoje: o corpo da cockpit_6 com os retornos -----------------------------------------------------------

create or replace function cockpit.ler_fila_do_dia(p_dia date default null)
returns table (fila jsonb)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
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
  with voltas as materialized (  -- a reunião não aconteceu e o retorno tem dia marcado (cockpit_12)
    select v.* from cockpit.voltas_a_fila() v),
  ativas as (
    select i.id, i.cadencia_id, i.pessoa_id, i.empresa_id, c.dias, c.ordem_canais, c.n_toques,
           v.volta_em, v.canal volta_canal, v.reuniao, v.proximo_passo
    from banco_central.v_inscricoes i
    join banco_central.v_cadencias c on c.id = i.cadencia_id
    join banco_central.pessoas p on p.id = i.pessoa_id
    left join voltas v on v.inscricao_id = i.id
    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso
      -- o retorno marcado não depende da cadência nem do andamento, que a cópia diária regrava com o valor da Central
      and (v.inscricao_id is not null
           or (c.situacao = 'em_andamento'
               and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')))
      -- LGPD e "não quero": o filtro único (MOT-499)
      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),
  enviados as (  -- o último dia com envio (em São Paulo) e o maior toque enviado; o convite do LinkedIn é o toque 0
    select t.inscricao_id, max((t.enviado_em at time zone 'America/Sao_Paulo')::date) dia, max(t.toque_n)::int toque_n
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'enviado' and t.enviado_em is not null
      and a.volta_em is null  -- com o retorno marcado, o dia dele vale no lugar do toque da cadência
    group by t.inscricao_id),
  planejado as (  -- o toque planejado com o dia (em São Paulo) mais antigo de cada inscrição; empate: o menor toque_n
    select distinct on (t.inscricao_id)
           t.inscricao_id, t.toque_n, t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date dia
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    left join enviados e on e.inscricao_id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'planejado' and t.enviado_em is not null
      and a.volta_em is null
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
    from seguinte s where not s.terminou
    union all
    select a.id, null, a.volta_canal, a.volta_em from ativas a where a.volta_em is not null),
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
           nullif(btrim(p.linkedin_url), '') linkedin, a.reuniao, a.proximo_passo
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
             || case when i.reuniao is null then '{}'::jsonb
                     else jsonb_build_object('reuniao_nao_realizada', i.reuniao, 'proximo_passo', i.proximo_passo) end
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
  'Fila de hoje do Cockpit de pré-vendas para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: as inscrições ativas cujo próximo toque vence no dia e as atrasadas, com cadência, estratégia, passo, canal, data, se respondeu, último toque, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. A data é a do toque planejado, se nada saiu depois dele ou se a ligação ficou "sem conexão"; senão, 5 dias úteis depois do último toque enviado, ou o ritmo de cadencias.dias. Sem data, com a contagem por motivo: nenhum toque, ou passou da última copy. Quem teve a reunião não realizada (cockpit.voltas_a_fila) entra no dia marcado para o retorno, qualquer que seja o andamento, com o motivo e o próximo passo. Pessoa de cockpit.pessoas_bloqueadas() nunca aparece nem conta. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-477, MOT-499, MOT-478, MOT-569).';

-- create or replace mantém os grants; repetidos para a função ficar igual à da cockpit_6 mesmo que alguém tenha mexido.
revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;

-- 4. A Fila do chat: sem o texto do próximo passo -------------------------------------------------------------------

create or replace function cockpit.ler_fila_do_chat(p_dia date default null)
returns table (fila jsonb, pessoas bigint[])
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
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
  -- o próximo passo é texto livre do time e fica só na tela: a edge function manda este JSON inteiro ao modelo
  select v_fila || jsonb_object_agg(l.k, (select coalesce(jsonb_agg(x.v - 'proximo_passo' order by x.o), '[]'::jsonb)
                                            from jsonb_array_elements(v_fila -> l.k) with ordinality x(v, o)))
    into v_fila from (values ('vence_hoje'), ('atrasadas')) l(k);
  return query select v_fila, v_pessoas;
end;
$f$;

comment on function cockpit.ler_fila_do_chat(date) is
  'Ferramenta fila_do_dia do chat do Cockpit (MOT-542): o JSON da cockpit.ler_fila_do_dia, sem o texto do próximo passo (MOT-569), e os ids de todas as pessoas dele, que a edge function manda na chat_gravar_resposta e não mostra ao modelo. Erro 55000 se algum item não tiver pessoa ligada. Zero linhas para quem não é membro.';

revoke all on function cockpit.ler_fila_do_chat(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_fila_do_chat(date) to authenticated;

-- 5. Os Relacionamentos: o corpo da cockpit_8 com o id da reunião ---------------------------------------------------

create or replace function cockpit.ler_relacionamentos(p_dia date default null)
returns table (relacionamentos jsonb)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  -- Padrão: hoje em São Paulo; um dia no futuro vira hoje.
  v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro.
  with rels as (
    select r.*,
           case r.situacao when 'retomar' then 'retomar' when 'com_vendas' then 'com_vendas'
                           when 'historico' then 'historico' when 'concluido' then 'historico' end aba
    from banco_central.v_relacionamentos r
    where r.excluido_em is null  -- a v_relacionamentos já tira; a função não depende disso
      and r.situacao in ('retomar', 'com_vendas', 'historico', 'concluido')
      -- LGPD e "não quero", da pessoa ou da própria inscrição: o filtro único do relacionamento (MOT-523)
      and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)),
  itens as (
    select rl.aba, rl.id,
           case when rl.aba <> 'retomar' then null
                when rl.retomar_em is not null and rl.retomar_em <= v_dia then 'ate_hoje'
                when rl.retomar_em is null and rl.retomar_mes is not null
                     and rl.retomar_mes <= date_trunc('month', v_dia)::date then 'ate_hoje'
                when rl.retomar_em is not null or rl.retomar_mes is not null then 'agendado'
                else 'sem_data' end faixa,
           coalesce(rl.retomar_em, rl.retomar_mes) data_efetiva,
           coalesce(rl.atualizado_em, rl.criado_em) mexido_em,
           re.id reuniao, re.situacao reuniao_situacao, re.data_reuniao,
           rl.versao, rl.situacao, rl.motivo_abertura, rl.canal,
           nullif(btrim(rl.contexto), '') contexto, nullif(btrim(rl.proximo_passo), '') proximo_passo,
           nullif(btrim(rl.prometido), '') prometido, nullif(btrim(rl.responsavel), '') responsavel,
           rl.retomar_em, rl.retomar_mes, e.codigo estrategia, rl.inscricao_id,
           coalesce((select jsonb_agg(jsonb_build_object(
                               'em', (h.em at time zone 'America/Sao_Paulo')::date, 'canal', h.canal,
                               'resumo', h.resumo) order by h.em desc, h.id desc)
                     from (select ri.id, ri.em, ri.canal, ri.resumo
                           from banco_central.v_relacionamento_interacoes ri
                           where ri.relacionamento_id = rl.id and ri.excluido_em is null
                           order by ri.em desc, ri.id desc
                           limit 20) h), '[]'::jsonb) historico,
           nullif(btrim(p.nome), '') nome, nullif(btrim(p.cargo), '') cargo,
           coalesce(nullif(btrim(er.nome), ''), nullif(btrim(ep.nome), '')) empresa,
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
    from rels rl
    join banco_central.pessoas p on p.id = rl.pessoa_id
    left join banco_central.v_estrategias e on e.id = rl.estrategia_id
    left join banco_central.empresas er on er.id = rl.empresa_id
    left join banco_central.empresas ep on ep.id = p.empresa_id
    left join lateral (
      select r2.id, r2.situacao, r2.data_reuniao from banco_central.v_reunioes r2
      where r2.inscricao_id = rl.inscricao_id and r2.excluido_em is null
      order by r2.data_reuniao desc nulls last, r2.id desc
      limit 1) re on true),
  objetos as (
    select i.*, jsonb_build_object(
             'relacionamento', i.id, 'versao_do_registro', i.versao, 'situacao', i.situacao, 'motivo_abertura', i.motivo_abertura, 'canal', i.canal,
             'contexto', i.contexto, 'proximo_passo', i.proximo_passo, 'prometido', i.prometido,
             'responsavel', i.responsavel, 'retomar_em', i.retomar_em, 'retomar_mes', i.retomar_mes,
             'faixa', i.faixa,
             'dias_de_atraso', case when i.faixa = 'ate_hoje' and i.retomar_em is not null
                                    then v_dia - i.retomar_em end,
             'atualizado_em', (i.mexido_em at time zone 'America/Sao_Paulo')::date,
             'estrategia', i.estrategia, 'inscricao', i.inscricao_id,
             'reuniao', i.reuniao, 'reuniao_situacao', i.reuniao_situacao,
             'reuniao_em', (i.data_reuniao at time zone 'America/Sao_Paulo')::date,
             'historico', i.historico, 'nome', i.nome, 'cargo', i.cargo, 'empresa', i.empresa,
             'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin) j
    from itens i)
  select jsonb_build_object(
    'versao', 'cockpit_3',
    'dia', v_dia,
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object(
      'retomar', (select count(*) from objetos where aba = 'retomar'),
      'retomar_ate_hoje', (select count(*) from objetos where aba = 'retomar' and faixa = 'ate_hoje'),
      'retomar_agendados', (select count(*) from objetos where aba = 'retomar' and faixa = 'agendado'),
      'retomar_sem_data', (select count(*) from objetos where aba = 'retomar' and faixa = 'sem_data'),
      'com_vendas', (select count(*) from objetos where aba = 'com_vendas'),
      'historico', (select count(*) from objetos where aba = 'historico')),
    'retomar', coalesce((select jsonb_agg(o.j order by
                           array_position(array['ate_hoje', 'agendado', 'sem_data'], o.faixa),
                           o.data_efetiva nulls last, o.id)
                         from objetos o where o.aba = 'retomar'), '[]'::jsonb),
    'com_vendas', coalesce((select jsonb_agg(o.j order by o.data_reuniao desc nulls last, o.id)
                            from objetos o where o.aba = 'com_vendas'), '[]'::jsonb),
    'historico', coalesce((select jsonb_agg(o.j order by o.mexido_em desc nulls last, o.id)
                           from objetos o where o.aba = 'historico'), '[]'::jsonb),
    'sem_dado', jsonb_build_object(
      'historico_da_conversa', 'falta: histórico da conversa',
      'prometido', 'falta: o que prometemos',
      'responsavel', 'falta: dono',
      'reuniao_hubspot', 'falta: reunião realizada no HubSpot'));
end;
$f$;

comment on function cockpit.ler_relacionamentos(date) is
  'Relacionamentos do Cockpit de pré-vendas (quem deu abertura) para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: três listas, retomar (com a faixa até hoje, agendado ou sem data), com_vendas e historico, com contexto, próximo passo, o que prometemos, retomada, dono, estratégia, a versão do registro (a que a tela devolve nas escritas), a última reunião segundo a Central, com o id que a tela devolve em cockpit.marcar_reuniao_nao_realizada, o histórico da conversa, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. Relacionamento de cockpit.relacionamentos_bloqueados() (pessoa com opt-out, exclusão, bloqueio no histórico ou "não quero", ou "não quero" na própria inscrição) nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-496, MOT-499, MOT-510, MOT-523, MOT-569).';

revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to authenticated;
