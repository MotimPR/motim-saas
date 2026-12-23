-- Cockpit de pré-vendas, parte 5: taxa de resposta e taxa de reunião em 30 dias (MOT-522, épico MOT-212).
-- Nome no Supabase: cockpit_5_taxas. Vem depois da cockpit_1 (o esquema cockpit); não depende da cockpit_2 à cockpit_4.
--
-- Por quê: pedido do Felipe em 18/12/2026. Fórmula "por pessoa abordada":
--   taxa de resposta = pessoas que responderam / pessoas com pelo menos 1 toque;
--   taxa de reunião  = pessoas com reunião marcada / pessoas com pelo menos 1 toque.
-- No time, por cadência e por qualificador, em 30 dias. A função devolve o numerador e o denominador; a tela divide.
--
-- O que cria: a função cockpit.ler_taxas(dia). Nenhuma tabela, visão, coluna, política ou grant no banco_central.
--
-- Regras (medição e decisões do Felipe em 23/12/2026, nos comentários do MOT-522):
--   - janela: os 30 dias que terminam no dia pedido, em São Paulo. Padrão: ontem, como o Painel; dia no futuro vira hoje;
--   - pessoa tocada: toque com envio = 'enviado' e data na janela. Pessoa = pessoa_id; sem pessoa ligada, a chave de
--     contato. A mesma pessoa em duas inscrições conta uma vez em cada corte;
--   - respondeu: resposta 'humana' na inscrição tocada, do primeiro toque da janela até o dia pedido. "Não quero" conta.
--     A data é a da resposta; sem ela, a do toque ENVIADO a que a resposta está ligada; sem nenhuma das duas, a resposta
--     não conta. Em 23/12/2026 eram 28 ligações anotadas "sem conexão" como resposta humana, presas a toque planejado:
--     contá-las mais que dobraria a taxa do time. so_resposta_sem_data diz quantas pessoas ficaram fora por isso;
--   - reunião marcada: a mesma regra da coluna "Marcadas" do funil (v_resumo_estrategia): gerou_reuniao = 'Sim' ou linha
--     em reunioes marcada ou realizada. A marcação não tem data no banco, então a tela avisa;
--   - qualificador: enviado_por do toque; sem ele, quem_envia da cadência; sem os dois, nulo ("sem qualificador
--     anotado"). Quem foi tocado por dois qualificadores conta nos dois. A atribuição de verdade é o MOT-466.
--
-- LGPD: só saem totais, então quem disse "não quero" ou pediu para sair ENTRA na conta (decisão do Felipe, 23/12/2026) e
-- a função não usa a cockpit.pessoas_bloqueadas(): tirar essas pessoas apagaria respostas do numerador. Nenhum nome, id,
-- chave ou contato de pessoa abordada sai. O único nome é o do qualificador, colega do time, como anotado na Central; o
-- que tem cara de contato (arroba ou algarismo) ou passa de 40 caracteres vira "sem qualificador anotado".

do $$
begin
  if to_regprocedure('saas.e_membro()') is null then
    raise exception 'cockpit_5: falta a saas.e_membro() (saas_geo_4)';
  end if;
  if to_regprocedure('cockpit.ler_painel_do_dia(date)') is null then
    raise exception 'cockpit_5: aplique antes a cockpit_1_painel_e_atividades';
  end if;
  if to_regprocedure('cockpit.ler_taxas(date)') is not null then
    raise exception 'cockpit_5: já aplicada';
  end if;
end;
$$;

create function cockpit.ler_taxas(p_dia date default null)
returns table (taxas jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_dia date := least(coalesce(p_dia, v_hoje - 1), v_hoje);
  v_de date := v_dia - 29;  -- 30 dias, contando o dia pedido
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  with tocados as (  -- um toque enviado na janela
    select i.id insc, coalesce('p' || i.pessoa_id, 'c' || i.chave_contato, 'i' || i.id) pes, i.cadencia_id cad,
           case when q.nome !~ '[@0-9]' and length(q.nome) <= 40 then q.nome end quem,
           (t.enviado_em at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_toques t
    join banco_central.v_inscricoes i on i.id = t.inscricao_id
    left join banco_central.v_cadencias c on c.id = i.cadencia_id
    cross join lateral (
      select coalesce(nullif(btrim(t.enviado_por), ''), nullif(btrim(c.quem_envia), '')) nome) q
    where t.excluido_em is null and i.excluido_em is null and t.envio = 'enviado'
      and (t.enviado_em at time zone 'America/Sao_Paulo')::date between v_de and v_dia),
  respostas as (  -- resposta humana com a data que vale; nula quando não há como datar
    select r.inscricao_id insc,
           (coalesce(r.recebida_em, t.enviado_em) at time zone 'America/Sao_Paulo')::date d
    from banco_central.v_respostas r
    left join banco_central.v_toques t on t.id = r.toque_id and t.excluido_em is null and t.envio = 'enviado'
    where r.excluido_em is null and r.tipo = 'humana'),
  marcadas as (  -- a regra de "Marcadas" da v_resumo_estrategia
    select i.id insc
    from banco_central.v_inscricoes i
    where i.excluido_em is null
      and (i.gerou_reuniao = 'Sim'
           or exists (select 1 from banco_central.v_reunioes re
                      where re.inscricao_id = i.id and re.excluido_em is null
                        and re.situacao in ('marcada', 'realizada')))),
  cortes as (  -- cada inscrição tocada em cada corte, com o primeiro toque da janela naquele corte
    select 'time' corte, null::bigint cad, null::text quem, null::text nome, tc.insc, tc.pes, min(tc.d) d1
    from tocados tc group by tc.insc, tc.pes
    union all
    select 'cadencia', tc.cad, null, null, tc.insc, tc.pes, min(tc.d)
    from tocados tc group by tc.cad, tc.insc, tc.pes
    union all
    select 'qualificador', null, lower(tc.quem), min(tc.quem collate "C"), tc.insc, tc.pes, min(tc.d)
    from tocados tc group by lower(tc.quem), tc.insc, tc.pes),
  pessoas as (  -- uma linha por pessoa em cada corte
    select ct.corte, ct.cad, ct.quem, min(ct.nome collate "C") nome, ct.pes,
           bool_or(exists (select 1 from respostas r where r.insc = ct.insc and r.d between ct.d1 and v_dia)) respondeu,
           bool_or(exists (select 1 from respostas r where r.insc = ct.insc and r.d is null)) sem_data,
           bool_or(exists (select 1 from marcadas m where m.insc = ct.insc)) marcou
    from cortes ct group by ct.corte, ct.cad, ct.quem, ct.pes),
  contas as (
    select ps.corte, ps.cad, ps.quem, min(ps.nome collate "C") nome, count(*) tocadas,
           count(*) filter (where ps.respondeu) responderam,
           count(*) filter (where ps.marcou) com_reuniao,
           count(*) filter (where ps.sem_data and not ps.respondeu) so_resposta_sem_data
    from pessoas ps group by ps.corte, ps.cad, ps.quem)
  select jsonb_build_object(
    'versao', 'cockpit_5',
    'dia', v_dia,
    'de', v_de,
    'escopo', 'time inteiro',
    'time', jsonb_build_object(
      'tocadas', coalesce((select x.tocadas from contas x where x.corte = 'time'), 0),
      'responderam', coalesce((select x.responderam from contas x where x.corte = 'time'), 0),
      'com_reuniao', coalesce((select x.com_reuniao from contas x where x.corte = 'time'), 0),
      'so_resposta_sem_data', coalesce((select x.so_resposta_sem_data from contas x where x.corte = 'time'), 0)),
    'por_cadencia', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cadencia', x.cad, 'estrategia', e.codigo, 'situacao', c.situacao, 'tocadas', x.tocadas,
               'responderam', x.responderam, 'com_reuniao', x.com_reuniao) order by x.tocadas desc, x.cad)
      from contas x
      left join banco_central.v_cadencias c on c.id = x.cad
      left join banco_central.v_estrategias e on e.id = c.estrategia_id
      where x.corte = 'cadencia'), '[]'::jsonb),
    'por_qualificador', coalesce((
      select jsonb_agg(jsonb_build_object(
               'qualificador', x.nome, 'tocadas', x.tocadas, 'responderam', x.responderam,
               'com_reuniao', x.com_reuniao) order by (x.quem is null), x.tocadas desc, x.quem)
      from contas x where x.corte = 'qualificador'), '[]'::jsonb));
end;
$f$;

comment on function cockpit.ler_taxas(date) is
  'Taxas do Cockpit de pré-vendas nos 30 dias que terminam no dia (padrão: ontem em São Paulo; teto: hoje), em JSON: pessoas tocadas, que responderam e com reunião marcada, no time, por cadência e por qualificador. Só totais: quem disse "não quero" ou pediu para sair entra na conta, e nenhum nome, id ou contato de pessoa abordada sai; o único nome é o do qualificador, como anotado na Central. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-522).';

revoke all on function cockpit.ler_taxas(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_taxas(date) to authenticated;
