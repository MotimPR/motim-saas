-- Cockpit de pré-vendas, parte 1: o app lê o Painel e as Atividades do dia por uma função só (MOT-455, épico MOT-212).
-- Nome no Supabase: cockpit_1_painel_e_atividades. Vem depois da saas_geo_4 (saas.e_membro() por domínio).
--
-- Por quê: a página saas.motim.cc/cockpit está vazia. Decisão do Felipe em 17/12/2026 (ordem de entrega no MOT-455):
-- primeiro o Painel e as Atividades, só com contagens, para o time inteiro. Desenho da leitura no comentário 9a68a094 do
-- MOT-455: o app lê o banco central só por função security definer que confere saas.e_membro(); as visões
-- banco_central.v_* continuam sem grant nenhum para anon e authenticated.
--
-- O que cria:
--   - o esquema cockpit, com usage só para authenticated;
--   - a função cockpit.ler_painel_do_dia(dia), a única rota de leitura do módulo. Devolve uma linha com um JSON, ou
--     zero linhas para quem não passa em saas.e_membro();
--   - nenhuma tabela, visão, grant ou política no banco_central. O esquema banco_central não é tocado.
--
-- Mesmos números da skill (as duas portas do MOT-455): a lógica copia, regra por regra, o consulta.sql da skill
-- cockpit-status-manha (MOT-449) e o complemento.sql da cockpit-rotina-qualificador (MOT-459, claude-skills#14):
--   - toque = v_toques com envio = 'enviado', no dia de enviado_em em America/Sao_Paulo (CTE tt do consulta.sql);
--   - resposta = v_respostas com tipo = 'humana', no dia de recebida_em em São Paulo (CTE rr);
--   - estado do dia = v_copia_diaria_ultima e o último dia com envio (CTE frescor);
--   - toques do dia por canal = passo 9 do complemento.sql (o mesmo "sem canal" para canal nulo);
--   - funil = passo 18: v_resumo_estrategia ACUMULADA (a visão não tem data), filtrada pela situação da CADÊNCIA
--     (em_andamento ou em_pausa), não da estratégia;
--   - meta do mês = 10 realizadas (PRD, seção 5; número fixo, não vem do banco) e as reuniões realizadas com data no
--     mês até o dia.
-- Escopo: o time inteiro. A separação por qualificador é do MOT-466 e entra depois, num ponto só (a CTE escopo).
--
-- Sem dado de pessoa (decisão do Felipe, 17/12/2026): sai só contagem, data, situação, canal, número da cadência e código
-- de estratégia. Nenhum nome, contato, texto, resumo, comentário, responsável ou "quem envia" entra no JSON. O ensaio
-- banco_central/testes/cockpit/1_painel_do_dia.sql põe uma frase-sentinela em toda coluna de texto livre ou de pessoa
-- das visões lidas e confere que ela não aparece na saída.
--
-- Linha sem dado não vira zero: o JSON leva "falta: HubSpot" (e-mail de sequência, ligação, realizada oficial do
-- MOT-315) e "sem meta definida" (meta diária por canal, PRD seção 11), para a tela e a conversa dizerem o mesmo.
--
-- Fora daqui, para o app ler: o esquema cockpit entra em "Exposed schemas" nas configurações da API do projeto (como
-- saas, geo e clipping). Sem isso a chamada /rpc devolve erro de esquema, e a tela mostra o erro.

create schema cockpit;

comment on schema cockpit is
  'Cockpit de pré-vendas (MOT-212): só funções de leitura para o app do SaaS, que conferem saas.e_membro(). Nenhuma tabela. Devolve só contagens, situações, canais, números de cadência e códigos de estratégia, nunca dado de pessoa.';

-- O esquema novo nasce só com o dono. O revoke cobre o privilégio padrão que um dia der usage ou create a public, anon ou
-- authenticated (o ensaio roda com o pior caso, saas_clipping/0_privilegio_padrao_hostil.sql).
revoke all on schema cockpit from public, anon, authenticated;
grant usage on schema cockpit to authenticated;

-- ---------------------------------------------------------------------------------------------------------------------
-- cockpit.ler_painel_do_dia(dia)

create function cockpit.ler_painel_do_dia(p_dia date default null)
returns table (painel jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  -- Padrão: o último dia fechado, ontem em São Paulo (o mesmo da skill).
  v_dia date := coalesce(p_dia, (now() at time zone 'America/Sao_Paulo')::date - 1);
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  with p as (
    select v_dia dia,
           date_trunc('month', v_dia)::date mes_ini,
           v_dia - 6 serie_ini),
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro (todas as cadências), como a CTE escopo do
  -- complemento.sql. Quando a atribuição e o login forem decididos, o filtro entra aqui e só aqui.
  escopo as (
    select c.id cadencia_id, c.estrategia_id, c.situacao
    from banco_central.v_cadencias c),
  cad as (  -- CTE cad do consulta.sql, só com as colunas que saem
    select c.id, e.codigo estrategia, c.situacao
    from banco_central.v_cadencias c
    left join banco_central.v_estrategias e on e.id = c.estrategia_id),
  tt as (  -- CTE tt do consulta.sql: toques enviados, com o dia em São Paulo; sem filtro de data
    select t.id, i.cadencia_id, (t.enviado_em at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_toques t
    join banco_central.v_inscricoes i on i.id = t.inscricao_id
    where t.envio = 'enviado'),
  rr as (  -- CTE rr do consulta.sql: respostas humanas, com o dia em São Paulo
    select r.id, i.cadencia_id, (r.recebida_em at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_respostas r
    join banco_central.v_inscricoes i on i.id = r.inscricao_id
    where r.tipo = 'humana'),
  tq as (  -- passo 9 do complemento.sql: toques enviados das cadências do escopo
    select coalesce(t.canal, 'sem canal') canal, i.cadencia_id,
           (t.enviado_em at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_toques t
    join banco_central.v_inscricoes i on i.id = t.inscricao_id
    join escopo e on e.cadencia_id = i.cadencia_id
    where t.envio = 'enviado'),
  estado as (  -- CTE frescor do consulta.sql
    select jsonb_build_object(
      'ultima_copia_situacao', (select u.situacao from banco_central.v_copia_diaria_ultima u),
      'ultima_copia_em_sp', (select to_char(u.terminada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')
                             from banco_central.v_copia_diaria_ultima u),
      'ultima_copia_divergencias', (select u.divergencias from banco_central.v_copia_diaria_ultima u),
      'ultimo_dia_com_envio', (select max(d) from tt),
      'ultimo_dia_com_envio_ate_o_dia', (select max(d) from tt, p where tt.d <= p.dia)) j),
  atividades as (
    select jsonb_build_object(
      -- L1 do consulta.sql
      'toques_do_dia', (select count(*) from tt, p where tt.d = p.dia),
      'cadencias_com_toque', (select count(distinct cadencia_id) from tt, p where tt.d = p.dia),
      'respostas_humanas_do_dia', (select count(*) from rr, p where rr.d = p.dia),
      -- passo 9 do complemento.sql; a soma tem de ser igual a toques_do_dia (o ensaio e a PR conferem)
      'toques_do_dia_por_canal', (select coalesce(jsonb_object_agg(x.canal, x.n), '{}'::jsonb) from (
          select tq.canal, count(*) n from tq, p where tq.d = p.dia group by 1) x),
      -- por estratégia: o par estratégia e cadência do L1 (por_estrategia), aberto por canal
      'toques_do_dia_por_estrategia', (select coalesce(jsonb_agg(jsonb_build_object(
            'estrategia', y.estrategia, 'cadencia', y.cadencia_id, 'toques', y.n, 'por_canal', y.por_canal)
            order by y.n desc, y.cadencia_id), '[]'::jsonb) from (
          select cad.estrategia, x.cadencia_id, sum(x.n)::bigint n, jsonb_object_agg(x.canal, x.n) por_canal
          from (select tq.cadencia_id, tq.canal, count(*) n from tq, p where tq.d = p.dia group by 1, 2) x
          join cad on cad.id = x.cadencia_id
          group by 1, 2) y),
      -- toques por dia: os 7 dias que terminam no dia pedido, cada um com a regra do passo 9 (dia sem toque sai com 0)
      'serie_7_dias', (select jsonb_agg(jsonb_build_object(
            'dia', s.d, 'toques', coalesce(z.n, 0), 'por_canal', coalesce(z.por_canal, '{}'::jsonb)) order by s.d)
          from (select p.serie_ini + k d from p, generate_series(0, 6) k) s
          left join (select w.d, sum(w.n)::bigint n, jsonb_object_agg(w.canal, w.n) por_canal
                     from (select tq.d, tq.canal, count(*) n from tq group by 1, 2) w group by 1) z on z.d = s.d),
      'sem_dado', jsonb_build_object(
          'email_de_sequencia', 'falta: HubSpot',
          'ligacao', 'falta: HubSpot',
          'meta_diaria_por_canal', 'sem meta definida')) j),
  funil as (  -- passo 18 do complemento.sql
    select coalesce(jsonb_agg(jsonb_build_object(
      'estrategia', r.codigo, 'situacao_estrategia', r.situacao,
      'empresas_trabalhadas', r.empresas_trabalhadas, 'contatos_trabalhados', r.contatos_trabalhados,
      'contatos_responderam', r.contatos_responderam, 'reunioes_pedidas', r.reunioes_pedidas,
      'reunioes_marcadas', r.reunioes_marcadas, 'reunioes_realizadas', r.reunioes_realizadas) order by r.estrategia_id),
      '[]'::jsonb) j
    from banco_central.v_resumo_estrategia r
    where r.estrategia_id in (select estrategia_id from escopo where situacao in ('em_andamento', 'em_pausa'))),
  mes as (  -- passo 18 do complemento.sql
    select jsonb_build_object(
      'mes_de', (select mes_ini from p),
      'meta_realizadas_mes', 10,  -- PRD, seção 5 (o quadro ainda diz 12): número fixo, não vem do banco
      'realizadas_com_data_no_mes_ate_o_dia', (select count(*) from banco_central.v_reunioes re
          join banco_central.v_inscricoes i on i.id = re.inscricao_id
          join escopo e on e.cadencia_id = i.cadencia_id, p
          where re.situacao = 'realizada'
            and (re.data_reuniao at time zone 'America/Sao_Paulo')::date between p.mes_ini and p.dia),
      'realizadas_sem_data', (select count(*) from banco_central.v_reunioes re
          join banco_central.v_inscricoes i on i.id = re.inscricao_id
          join escopo e on e.cadencia_id = i.cadencia_id
          where re.situacao = 'realizada' and re.data_reuniao is null),
      'realizada_oficial', 'falta: HubSpot') j)
  select jsonb_build_object(
    'versao', 'cockpit_1',
    'dia', (select dia from p),
    'escopo', 'time inteiro',
    'estado_do_dia', (select j from estado),
    'atividades', (select j from atividades),
    'painel', jsonb_build_object(
      'meta_do_mes', (select j from mes),
      'funil_acumulado_por_estrategia', (select j from funil)));
end;
$f$;

comment on function cockpit.ler_painel_do_dia(date) is
  'Painel e Atividades do Cockpit de pré-vendas para um dia (padrão: ontem em São Paulo), do time inteiro, em JSON: estado do dia, toques e respostas do dia, toques por canal e por estratégia, os 7 dias até o dia, o funil acumulado por estratégia e a meta do mês. Mesma lógica das skills cockpit-status-manha e cockpit-rotina-qualificador. Só contagens e códigos, nunca dado de pessoa. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-455).';

-- Função nova nasce com execute para public: revoke de public e anon, e execute só para authenticated (padrão da
-- saas_geo_3). Sem execute para a service_role: a chave secreta não tem "sub", saas.e_membro() daria falso e a função
-- devolveria zero linhas.
revoke all on function cockpit.ler_painel_do_dia(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_painel_do_dia(date) to authenticated;
