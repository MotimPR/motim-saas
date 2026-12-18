-- Cockpit de pré-vendas, parte 3: Relacionamentos, quem deu abertura, em 3 abas (MOT-496, épico MOT-212).
-- Nome no Supabase: cockpit_3_relacionamentos. Vem depois da cockpit_2 (a Fila de hoje).
--
-- Por quê: a Fila de hoje diz quem tocar; Relacionamentos é onde o qualificador acompanha quem já respondeu até virar
-- reunião. Medição da fonte no comentário 164d317f do MOT-496 e desenho no dadbbd36. Decisões do Felipe:
--   - 17/12/2026: a tela mostra nome, empresa e contato, com o mesmo filtro de LGPD da Fila (excluído, opt-out e
--     bloqueio do histórico nunca aparecem); quem respondeu "não quero" sai, como na Fila;
--   - 18/12/2026, respostas ao desenho: "não quero" = "Sai das 3 abas" (qualquer resposta não excluída com
--     interesse = 'nao', de qualquer inscrição da pessoa, tira o relacionamento de Retomar, Com Vendas e Histórico);
--     agendados = "Todos, em 3 grupos" (a aba Retomar mostra até hoje, agendados e sem data); "Aprovo, pode construir".
--
-- O que cria:
--   - a função cockpit.ler_relacionamentos(dia), a única rota de leitura de Relacionamentos. Devolve uma linha com um
--     JSON, ou zero linhas para quem não passa em saas.e_membro();
--   - nenhuma tabela, visão, grant ou política no banco_central. O esquema banco_central não é tocado. Só leitura:
--     registrar conversa, promessa, dono e criar relacionamento é outro card (escrita).
--
-- Regras:
--   - entra todo relacionamento da v_relacionamentos (sem excluido_em) com a pessoa existente, em qualquer estado da
--     inscrição e da cadência: o relacionamento continua depois da cadência (medido em 18/12/2026: 7 de 10 estão em
--     "Reunião marcada" e 1 tem a cadência encerrada; o filtro de "ativa" da Fila tiraria esses);
--   - aba pela situacao: retomar -> retomar; com_vendas -> com_vendas; historico e concluido -> historico; fora da
--     lista não aparece;
--   - LGPD, fora sempre, também das contagens: pessoa com opt_out, com excluido_motivo, ou com qualquer bloqueio no
--     histórico (v_historico_pessoa + historico_contatos.bloqueio). Pessoa apagada não tem linha em pessoas e cai pelo
--     join;
--   - "não quero": fora se existe resposta não excluída com interesse = 'nao' em qualquer inscrição da pessoa,
--     inclusive inscrição excluída (a tabela inscricoes, não a visão: a resposta é da pessoa, a inscrição pode ter sido
--     limpa como duplicada);
--   - faixa (só na aba Retomar; nas outras sai null): ate_hoje se retomar_em <= dia, ou, sem dia, retomar_mes já
--     chegou; agendado se há data no futuro; sem_data se não há dia nem mês. dias_de_atraso = dia - retomar_em, só no
--     ate_hoje com dia;
--   - ordem, sempre com o desempate pela data e depois pelo id: Retomar pela faixa (ate_hoje, agendado, sem_data),
--     depois a data efetiva (retomar_em, ou o dia 1 do mês), depois o id; Com Vendas pela reunião mais recente
--     (sem data por último), depois o id; Histórico pela última atualização mais recente (sem ela, a criação), depois o
--     id;
--   - reunião, segundo a Central: a mais recente da inscrição do relacionamento (data mais nova; sem data por último;
--     desempate pelo id maior). A oficial é do HubSpot (MOT-315) e sai como "falta: …";
--   - histórico da conversa: as interações não excluídas do relacionamento, da mais nova para a mais velha, até 20,
--     cada uma só com {em (dia em São Paulo), canal, resumo};
--   - empresa: a do relacionamento; sem ela, a da pessoa. E-mail e telefone pela mesma regra da Fila (cockpit_2);
--   - dia: hoje em São Paulo por padrão, e nunca depois de hoje (achado da revisão da #131: p_dia limitado a hoje).
--
-- O que sai de cada item, e nada além (o ensaio 3_relacionamentos.sql confere as 24 chaves, põe uma frase-sentinela em
-- toda outra coluna de texto, data e número das tabelas e visões lidas, e confere que trocar qualquer outra coluna,
-- booleana inclusive, não muda a saída): relacionamento, situacao, motivo_abertura, canal, contexto, proximo_passo,
-- prometido, responsavel, retomar_em, retomar_mes, faixa, dias_de_atraso, atualizado_em, estrategia (código),
-- inscricao, reuniao_situacao, reuniao_em, historico, nome, cargo, empresa, email, telefone, linkedin. Campo vazio sai
-- null (o historico vazio sai []); a tela escreve "falta: …". Não saem: hubspot_deal_id, fonte, fonte_ref, carga_id,
-- versao, criado_por, atualizado_por, excluido_*, motivo_exclusao e o quem da interação.
--
-- Escopo: o time inteiro. A separação por qualificador é do MOT-466 e entra depois, num ponto só (a CTE rels).

do $$
begin
  if to_regprocedure('cockpit.ler_fila_do_dia(date)') is null then
    raise exception 'cockpit_3: aplique antes a cockpit_2_fila_de_hoje';
  end if;
end;
$$;

create function cockpit.ler_relacionamentos(p_dia date default null)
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
  with bloqueadas as (  -- LGPD: opt-out, exclusão marcada e bloqueio do histórico
    select p.id pessoa_id from banco_central.pessoas p
    where coalesce(p.opt_out, false) or p.excluido_motivo is not null
    union
    select hp.pessoa_id from banco_central.v_historico_pessoa hp
    join banco_central.historico_contatos hc on hc.id = hp.contato_id
    where hc.bloqueio is not null
    union  -- "não quero" em qualquer inscrição da pessoa (decisão do Felipe, 18/12/2026: "Sai das 3 abas")
    select i.pessoa_id from banco_central.inscricoes i
    join banco_central.v_respostas x on x.inscricao_id = i.id
    where x.excluido_em is null and x.interesse = 'nao'),
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro.
  rels as (
    select r.*,
           case r.situacao when 'retomar' then 'retomar' when 'com_vendas' then 'com_vendas'
                           when 'historico' then 'historico' when 'concluido' then 'historico' end aba
    from banco_central.v_relacionamentos r
    where r.excluido_em is null  -- a v_relacionamentos já tira; a função não depende disso
      and r.situacao in ('retomar', 'com_vendas', 'historico', 'concluido')
      and not exists (select 1 from bloqueadas b where b.pessoa_id = r.pessoa_id)),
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
  'Relacionamentos do Cockpit de pré-vendas (quem deu abertura) para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: três listas, retomar (com a faixa até hoje, agendado ou sem data), com_vendas e historico, com contexto, próximo passo, o que prometemos, retomada, dono, estratégia, a reunião segundo a Central, o histórico da conversa, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. Pessoa com opt-out, exclusão, bloqueio no histórico ou "não quero" nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-496).';

-- Função nova nasce com execute para public: revoke de public e anon, e execute só para authenticated (padrão da
-- cockpit_1 e da cockpit_2). Sem execute para a service_role: a chave secreta não tem "sub", saas.e_membro() daria falso.
revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to authenticated;
