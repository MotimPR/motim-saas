-- Cockpit de pré-vendas, parte 4: a Fila de hoje sem quem respondeu "não quero", e o filtro único de LGPD (MOT-499,
-- épico MOT-212; é também a PR 1 do chat do Cockpit, MOT-497).
-- Nome no Supabase: cockpit_4_fila_ajustes. Vem depois da cockpit_3 (Relacionamentos), que tem de estar aplicada.
--
-- Por quê:
--   - decisão do Felipe em 17/12/2026 (MOT-499): quem respondeu "não quero" (interesse = 'nao') "Tira da Fila". Até
--     aqui a ler_fila_do_dia contava qualquer resposta humana como "respondeu" e punha a pessoa no topo;
--   - decisão do Felipe em 18/12/2026 (MOT-499, comentário 8510481d; MOT-497, comentários a12a435d seção 10 e 3b95e19b
--     resposta 5): o filtro de LGPD vira uma função única, cockpit.pessoas_bloqueadas(), com opt-out, exclusão marcada,
--     bloqueio do histórico e "não quero". A Fila e os Relacionamentos (que tinham cada um a sua CTE bloqueadas)
--     convergem para ela, e o chat do Cockpit vai usá-la. E a banco_central.lapide_contem(chaves) confere chaves contra
--     a lápide da exclusão por LGPD, devolvendo só booleanos;
--   - achados não bloqueantes do veredito da #131 (MOT-477): p_dia limitado a hoje; o próximo toque desempata pelo dia
--     em São Paulo e depois pelo menor toque_n (antes, pelo horário); canal em branco vira "sem canal".
--
-- O que cria ou troca:
--   1. cockpit.pessoas_bloqueadas(): os ids de pessoa que nenhuma leitura do Cockpit pode mostrar nem contar:
--      - opt_out ou excluido_motivo em pessoas;
--      - qualquer bloqueio no histórico de abordagens (v_historico_pessoa + historico_contatos.bloqueio: descadastro,
--        recusou_comunicacao, eliminacao_lgpd);
--      - "não quero": resposta não excluída com interesse = 'nao' em qualquer inscrição da pessoa, inclusive inscrição
--        excluída (a tabela inscricoes, não a visão: a resposta é da pessoa; mesma regra da cockpit_3). Na inscrição
--        sem pessoa ligada (pessoa_id nulo; 1 caso em produção em 18/12/2026), o "não quero" vale pela chave de contato:
--        para a pessoa com essa chave e para a pessoa de qualquer outra inscrição com a mesma chave (pré-revisão da #147).
--      Pessoa apagada por LGPD não tem linha em pessoas e cai pelo join de quem lê. Security invoker, sem execute para
--      nenhum papel de fora: só as funções security definer do Cockpit (do mesmo dono) a chamam.
--   2. cockpit.ler_fila_do_dia(dia), mesma assinatura, mesmo JSON (versao continua 'cockpit_2': a forma não mudou, e o
--      app publicado antes da migração segue lendo), com o filtro único, o dia limitado a hoje, o desempate pelo dia e
--      pelo toque_n e o canal em branco como "sem canal". Quem respondeu "não quero" sai das listas e das contagens,
--      como o excluído e o bloqueado (sem contagem própria: nenhum motivo de bloqueio aparece na tela).
--   3. cockpit.ler_relacionamentos(dia), mesma assinatura e mesmo JSON, com o filtro único no lugar da CTE própria (a
--      cockpit_3 já tinha as quatro fontes; ganha só o "não quero" da inscrição sem pessoa, do item 1).
--   4. banco_central.lapide_contem(chaves text[]): para cada chave, na mesma ordem, se ela tem lápide. Só booleanos:
--      nunca o hash, a chave guardada nem qual lápide. Usa a banco_central.tem_lapide da lgpd_1 chave a chave (a mesma
--      normalização e o mesmo segredo). Nula para a chave que não dá para conferir (nula, em branco, longa demais ou
--      fora do formato), para quem chama não ler "sem lápide" onde só houve chave errada. Security definer, sem execute para nenhum papel de fora nesta migração: o chat
--      (PR 4 do MOT-497) ganha o acesso por uma função do Cockpit que confere saas.e_membro(), revisada lá.
--   Nenhuma tabela, visão, coluna, grant de tabela ou política. O esquema banco_central ganha só a função do item 4.

do $$
begin
  if to_regprocedure('cockpit.ler_relacionamentos(date)') is null then
    raise exception 'cockpit_4: aplique antes a cockpit_3_relacionamentos';
  end if;
  if to_regprocedure('cockpit.ler_fila_do_dia(date)') is null then
    raise exception 'cockpit_4: aplique antes a cockpit_2_fila_de_hoje';
  end if;
  if to_regprocedure('banco_central.tem_lapide(text[])') is null then
    raise exception 'cockpit_4: falta a banco_central.tem_lapide (lgpd_1_apagar_pessoa)';
  end if;
  if to_regclass('banco_central.inscricoes') is null then
    raise exception 'cockpit_4: falta a tabela banco_central.inscricoes';
  end if;
  -- a pessoas_bloqueadas() é security invoker e sem execute para papel de fora: só funciona chamada pelas funções do
  -- Cockpit se tiver o mesmo dono delas (criada por outro papel, a Fila e os Relacionamentos dariam erro 42501)
  if (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.ler_fila_do_dia(date)'::regprocedure)
     is distinct from current_user then
    raise exception 'cockpit_4: aplique como o dono das funções do Cockpit (%), não como %',
      (select pg_get_userbyid(f.proowner) from pg_proc f where f.oid = 'cockpit.ler_fila_do_dia(date)'::regprocedure),
      current_user;
  end if;
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is not null
     or to_regprocedure('banco_central.lapide_contem(text[])') is not null then
    raise exception 'cockpit_4: já aplicada';
  end if;
end;
$$;

-- 1. O filtro único ------------------------------------------------------------------------------------------------

create function cockpit.pessoas_bloqueadas()
returns table (pessoa_id bigint)
language sql
stable
security invoker
set search_path = ''
as $f$
  -- opt-out e exclusão marcada
  select p.id from banco_central.pessoas p
  where coalesce(p.opt_out, false) or p.excluido_motivo is not null
  union
  -- qualquer bloqueio no histórico de abordagens
  select hp.pessoa_id from banco_central.v_historico_pessoa hp
  join banco_central.historico_contatos hc on hc.id = hp.contato_id
  where hc.bloqueio is not null
  union
  -- "não quero" em qualquer inscrição da pessoa, inclusive a excluída
  select i.pessoa_id from banco_central.inscricoes i
  join banco_central.v_respostas x on x.inscricao_id = i.id
  where x.excluido_em is null and x.interesse = 'nao'
  union
  -- "não quero" em inscrição sem pessoa ligada (pessoa_id nulo): vale pela chave de contato, para a pessoa com essa chave
  select p.id from banco_central.inscricoes i
  join banco_central.v_respostas x on x.inscricao_id = i.id
  join banco_central.pessoas p on p.chave = i.chave_contato
  where i.pessoa_id is null and x.excluido_em is null and x.interesse = 'nao'
  union
  -- e para a pessoa de qualquer outra inscrição com a mesma chave de contato
  select o.pessoa_id from banco_central.inscricoes i
  join banco_central.v_respostas x on x.inscricao_id = i.id
  join banco_central.inscricoes o on o.chave_contato = i.chave_contato
  where i.pessoa_id is null and o.pessoa_id is not null and x.excluido_em is null and x.interesse = 'nao'
$f$;

comment on function cockpit.pessoas_bloqueadas() is
  'Filtro único de LGPD do Cockpit (MOT-499): os ids de pessoa com opt-out, exclusão marcada, bloqueio no histórico de abordagens ou resposta "não quero" (interesse = nao, não excluída, em qualquer inscrição; na inscrição sem pessoa ligada, pela chave de contato). Nenhuma leitura do Cockpit mostra nem conta essas pessoas. Sem execute para papel de fora: só as funções do Cockpit a chamam.';

revoke all on function cockpit.pessoas_bloqueadas() from public, anon, authenticated, service_role;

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
    select i.id, i.cadencia_id, i.pessoa_id, i.empresa_id
    from banco_central.v_inscricoes i
    join banco_central.v_cadencias c on c.id = i.cadencia_id
    join banco_central.pessoas p on p.id = i.pessoa_id
    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso
      and c.situacao = 'em_andamento'
      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')
      -- LGPD e "não quero": o filtro único (MOT-499)
      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = i.pessoa_id)),
  proximo as (  -- o toque planejado com o dia (em São Paulo) mais antigo de cada inscrição; empate: o menor toque_n
    select distinct on (t.inscricao_id)
           t.inscricao_id, t.toque_n, t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date vence_em
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'planejado' and t.enviado_em is not null
    order by t.inscricao_id, (t.enviado_em at time zone 'America/Sao_Paulo')::date, t.toque_n nulls last,
             t.enviado_em, t.id),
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
           order by i.respondeu desc, i.vence_em, i.cadencia, i.passo nulls last, i.inscricao) j,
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
    'vence_hoje', coalesce((select j from lista where hoje), '[]'::jsonb),
    'atrasadas', coalesce((select j from lista where not hoje), '[]'::jsonb),
    'sem_dado', jsonb_build_object(
      'data_do_proximo_toque', 'falta: data do próximo toque',
      'tarefas_hubspot', 'falta: HubSpot'));
end;
$f$;


comment on function cockpit.ler_fila_do_dia(date) is
  'Fila de hoje do Cockpit de pré-vendas para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: as inscrições ativas cujo próximo toque planejado vence no dia e as atrasadas, com cadência, estratégia, passo, canal, data, se respondeu, último toque, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens, com as ativas sem data. Pessoa de cockpit.pessoas_bloqueadas() (opt-out, exclusão, bloqueio no histórico ou "não quero") nunca aparece nem conta. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-477, MOT-499).';

-- create or replace mantém os grants; repetidos para a função ficar igual à da cockpit_2 mesmo que alguém tenha mexido.
revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;

-- 3. Relacionamentos -----------------------------------------------------------------------------------------------

create or replace function cockpit.ler_relacionamentos(p_dia date default null)
returns table (relacionamentos jsonb)
language plpgsql
stable
security definer
set search_path = ''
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
      -- LGPD e "não quero": o filtro único (MOT-499)
      and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = r.pessoa_id)),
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
           re.situacao reuniao_situacao, re.data_reuniao,
           rl.situacao, rl.motivo_abertura, rl.canal,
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
      select r2.situacao, r2.data_reuniao from banco_central.v_reunioes r2
      where r2.inscricao_id = rl.inscricao_id and r2.excluido_em is null
      order by r2.data_reuniao desc nulls last, r2.id desc
      limit 1) re on true),
  objetos as (
    select i.*, jsonb_build_object(
             'relacionamento', i.id, 'situacao', i.situacao, 'motivo_abertura', i.motivo_abertura, 'canal', i.canal,
             'contexto', i.contexto, 'proximo_passo', i.proximo_passo, 'prometido', i.prometido,
             'responsavel', i.responsavel, 'retomar_em', i.retomar_em, 'retomar_mes', i.retomar_mes,
             'faixa', i.faixa,
             'dias_de_atraso', case when i.faixa = 'ate_hoje' and i.retomar_em is not null
                                    then v_dia - i.retomar_em end,
             'atualizado_em', (i.mexido_em at time zone 'America/Sao_Paulo')::date,
             'estrategia', i.estrategia, 'inscricao', i.inscricao_id,
             'reuniao_situacao', i.reuniao_situacao,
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
  'Relacionamentos do Cockpit de pré-vendas (quem deu abertura) para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: três listas, retomar (com a faixa até hoje, agendado ou sem data), com_vendas e historico, com contexto, próximo passo, o que prometemos, retomada, dono, estratégia, a reunião segundo a Central, o histórico da conversa, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. Pessoa de cockpit.pessoas_bloqueadas() (opt-out, exclusão, bloqueio no histórico ou "não quero") nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-496, MOT-499).';

revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to authenticated;

-- 4. A lápide, só em booleanos -------------------------------------------------------------------------------------

-- Cada chave no formato da lápide (lgpd_1, banco_central.chave_lapide): email:<endereço>, linkedin:<slug>,
-- hubspot:<id>, apollo:<id>, nome:<nome>|<empresa>, historico:<fonte>:<id>. A normalização é a da tem_lapide
-- (e-mail em minúsculas, sem mailto: e sem o nome antes de <...>; perfil por slug_pct).
-- Resposta nula quando a chave não dá para conferir: nula, em branco, com mais de 400 caracteres ou fora do formato
-- (sem um dos prefixos; apollo:, hubspot:, historico:, salesnav: e linkedin_md5: em minúsculas, como a lápide os guarda).
-- false quer dizer "pode mostrar"; quem chama trata tudo que não é false como bloqueado.
-- No máximo 1000 chaves por chamada (cada uma pode pedir o segredo e um HMAC); lista de mais de uma dimensão é recusada,
-- para a posição de cada resposta ser a da chave.
create function banco_central.lapide_contem(chaves text[])
returns boolean[]
language plpgsql
volatile
security definer
set search_path = ''
as $f$
begin
  if chaves is null then
    return '{}'::boolean[];
  end if;
  if coalesce(array_ndims(chaves), 1) > 1 then
    raise exception 'lapide_contem: a lista de chaves tem de ter uma dimensão' using errcode = '22023';
  end if;
  if cardinality(chaves) > 1000 then
    raise exception 'lapide_contem: no máximo 1000 chaves por chamada' using errcode = '22023';
  end if;
  return array(
    select case
             when u.chave is null or length(u.chave) > 400
               or not (btrim(u.chave) ~* '^(email|linkedin|nome):\s*\S'
                       or btrim(u.chave) ~ '^(apollo|hubspot|historico|salesnav|linkedin_md5):\s*\S')
               then null
             else coalesce(banco_central.tem_lapide(array[u.chave]), false)
           end
    from unnest(chaves) with ordinality u(chave, posicao)
    order by u.posicao);
end;
$f$;

comment on function banco_central.lapide_contem(text[]) is
  'Para cada chave (formato da lápide: email:, linkedin:, hubspot:, apollo:, nome:, historico:), na mesma ordem, diz se ela tem lápide da exclusão por LGPD. Só booleanos: nunca o hash nem qual lápide; nulo para a chave que não dá para conferir (nula, em branco, longa demais ou fora do formato), que quem chama trata como bloqueada. Até 1000 chaves. Sem execute para papel de fora: o acesso do chat do Cockpit vem por uma função do Cockpit que confere o membro (MOT-497, PR 4). MOT-499.';

revoke all on function banco_central.lapide_contem(text[]) from public, anon, authenticated, service_role;
