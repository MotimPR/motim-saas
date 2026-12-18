-- Cockpit de pré-vendas, parte 2: a Fila de hoje do qualificador, com nome, empresa e contato (MOT-477, épico MOT-212).
-- Nome no Supabase: cockpit_2_fila_de_hoje. Vem depois da cockpit_1 (o esquema cockpit e o desenho de leitura).
--
-- Por quê: a Fila de hoje mostra ao qualificador quem ele toca hoje. Decisões do Felipe em 17/12/2026 (MOT-477):
--   - "nao precisamos esperar o gaba, podemos seguir";
--   - a Fila mostra nome, empresa e contato (e-mail, telefone, LinkedIn). Isto muda a regra da V0 ("nunca nome nem
--     contato") só para esta função e só para quem passa em saas.e_membro();
--   - fonte (resposta à medição do comentário dd05200c do MOT-477): "Toques planejados + falta". A data do próximo
--     toque é o enviado_em do toque com envio = 'planejado'; a inscrição ativa sem essa data entra só na contagem,
--     com o rótulo "falta: data do próximo toque". As cadências não têm dias nem ordem de canais no banco (medido em
--     17/12/2026: 14 de 14 nulas), então nada é calculado pela cadência;
--   - e-mail: "Um, sem adivinhado". Um e-mail por pessoa, na ordem mandado_pela_pessoa, verified, visto_no_perfil; o
--     status extrapolated (adivinhado pelo Apollo) e qualquer status fora da lista não aparecem. Telefone: um, na ordem
--     mandado_pela_pessoa, visto_no_perfil, work_hq; status fora da lista também não aparece.
--
-- O que cria:
--   - a função cockpit.ler_fila_do_dia(dia), a única rota de leitura da Fila. Devolve uma linha com um JSON, ou zero
--     linhas para quem não passa em saas.e_membro();
--   - nenhuma tabela, visão, grant ou política no banco_central. O esquema banco_central não é tocado.
--
-- Regras (desenho no comentário 9e3bc559 do MOT-477):
--   - inscrição ativa: na v_inscricoes (sem excluido_em), de cadência em_andamento, com andamento na lista fechada
--     "Em trabalho", "Vai começar", "Aguardando resposta" (andamento nulo ou novo fica fora), com a pessoa existente;
--   - LGPD, fora sempre: pessoa com opt_out, com excluido_motivo, ou com qualquer bloqueio no histórico de abordagens
--     (v_historico_pessoa + historico_contatos.bloqueio: descadastro, recusou_comunicacao, eliminacao_lgpd). Pessoa
--     apagada por LGPD não tem linha em pessoas e cai pelo join. O excluído e o bloqueado não entram nem nas contagens;
--   - próximo toque: o toque planejado com data mais antiga da inscrição (empate: o menor toque_n), dia em São Paulo;
--   - vence hoje: data = dia; atrasada: data < dia; data futura não entra; sem data: ativa sem toque planejado com data;
--   - ordem nas duas listas: quem respondeu (resposta humana) primeiro, depois a data mais antiga, a cadência, o passo
--     e a inscrição;
--   - empresa: a da inscrição; sem ela, a da pessoa.
--
-- O que sai de cada item, e nada além (o ensaio 2_fila_do_dia.sql confere as 15 chaves e põe uma frase-sentinela em
-- toda outra coluna de texto das tabelas e visões lidas): inscricao, cadencia, estrategia (código), passo, canal,
-- vence_em, dias_de_atraso, respondeu, ultimo_toque_em, nome, cargo, empresa, email, telefone, linkedin. Campo vazio
-- sai null; a tela escreve "falta: …".
--
-- Escopo: o time inteiro. A separação por qualificador é do MOT-466 e entra depois, num ponto só (a CTE ativas).

do $$
begin
  if to_regprocedure('cockpit.ler_painel_do_dia(date)') is null then
    raise exception 'cockpit_2: aplique antes a cockpit_1_painel_e_atividades';
  end if;
end;
$$;

create function cockpit.ler_fila_do_dia(p_dia date default null)
returns table (fila jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  -- Padrão: hoje em São Paulo (a Fila é do dia em curso; o Painel da cockpit_1 fecha o dia anterior).
  v_dia date := coalesce(p_dia, (now() at time zone 'America/Sao_Paulo')::date);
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
    where hc.bloqueio is not null),
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro. Quando a atribuição e o login forem decididos, o
  -- filtro entra aqui e só aqui.
  ativas as (
    select i.id, i.cadencia_id, i.pessoa_id, i.empresa_id
    from banco_central.v_inscricoes i
    join banco_central.v_cadencias c on c.id = i.cadencia_id
    join banco_central.pessoas p on p.id = i.pessoa_id
    where i.excluido_em is null  -- a v_inscricoes já tira; a função não depende disso
      and c.situacao = 'em_andamento'
      and i.andamento in ('Em trabalho', 'Vai começar', 'Aguardando resposta')
      and not exists (select 1 from bloqueadas b where b.pessoa_id = i.pessoa_id)),
  proximo as (  -- o toque planejado com data mais antiga de cada inscrição ativa
    select distinct on (t.inscricao_id)
           t.inscricao_id, t.toque_n, t.canal, (t.enviado_em at time zone 'America/Sao_Paulo')::date vence_em
    from banco_central.v_toques t
    join ativas a on a.id = t.inscricao_id
    where t.excluido_em is null and t.envio = 'planejado' and t.enviado_em is not null
    order by t.inscricao_id, t.enviado_em, t.toque_n nulls last, t.id),
  itens as (
    select a.id inscricao, a.cadencia_id cadencia, e.codigo estrategia, pr.toque_n passo,
           coalesce(pr.canal, 'sem canal') canal, pr.vence_em, v_dia - pr.vence_em dias_de_atraso,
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
  'Fila de hoje do Cockpit de pré-vendas para um dia (padrão: hoje em São Paulo), do time inteiro, em JSON: as inscrições ativas cujo próximo toque planejado vence no dia e as atrasadas, com cadência, estratégia, passo, canal, data, se respondeu, último toque, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens, com as ativas sem data. Pessoa com opt-out, exclusão ou bloqueio no histórico nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-477).';

-- Função nova nasce com execute para public: revoke de public e anon, e execute só para authenticated (padrão da
-- cockpit_1). Sem execute para a service_role: a chave secreta não tem "sub", saas.e_membro() daria falso.
revoke all on function cockpit.ler_fila_do_dia(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_fila_do_dia(date) to authenticated;
