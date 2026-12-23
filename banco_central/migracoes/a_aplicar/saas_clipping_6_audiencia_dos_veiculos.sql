-- SaaS da MOTIM, Links de PR, parte 6: o histórico de audiência do veículo (MOT-514).
-- Nome no Supabase: saas_clipping_6_audiencia_dos_veiculos. Precisa da saas_clipping_1 a saas_clipping_3, já aplicadas.
-- NÃO depende da saas_clipping_4 (MOT-511) nem da saas_clipping_5 (MOT-512): pode entrar antes ou depois delas.
--
-- Por quê: a tela somava o alcance matéria por matéria (materias.alcance), então um veículo com três matérias no mês
-- contava três vezes, e o alcance das planilhas não diz de onde veio. Em 18/12/2026 o Felipe decidiu (D7, DECIDIDO no
-- MOT-417): "Impactos" vira "Audiência potencial dos veículos"; cada veículo conta uma vez no mês, com a fonte e o mês
-- da medição; veículo sem dado mostra "sem dado"; nunca vira valor em reais. E em 23/12/2026 (DECIDIDO no MOT-514):
--   fonte "usa o semrush" e total "Troca a regra" (de só visitantes únicos para só o tráfego de busca do Semrush);
--   vigência "Até 3 meses".
-- O total e a vigência são regra do cálculo, em app/src/links/mes.ts, não daqui: a tabela guarda métrica, fonte e mês em
-- cada linha e aceita outras métricas e fontes, para a regra poder mudar sem migração. Ela nasce vazia.
--
-- O que muda:
--   - clipping.veiculo_audiencia          uma linha por veículo, métrica, fonte e mês de referência, com o valor;
--   - clipping.listar_audiencias(marca)   as medições dos veículos com matéria não excluída do cliente, como membro.
--
-- Os valores de planilha não entram. Medido em 23/12/2026: 295 matérias com alcance, todas de planilha, 26 delas com
-- 5.000 e 14 com 10.000 exatos (preenchimento, não medição) e 3 com zero. A lista de fontes é fechada e não tem
-- "planilha" nem "manual". materias.alcance e alcance_fonte ficam como estão, e a tela deixa de somá-los.
--
-- Uma medição só por veículo, métrica, fonte e mês. A fonte faz parte da chave para a linha de uma fonte nunca barrar a de
-- outra; o total não fica ambíguo, porque o cálculo do app soma uma métrica de uma fonte só.
--
-- O que não muda: listar_materias, incluir_materia, corrigir_materia e as tabelas de hoje.
--
-- Quem lê e quem escreve:
--   - anon: nada;
--   - authenticated: só execute em listar_audiencias; nenhum grant na tabela;
--   - service_role (a carga, com a chave secreta): select e insert, sem id nem criado_em. Sem update nem delete:
--     medição gravada não se troca nem se apaga pela carga; a errada se corrige como dono do banco. Medição nova do mês do
--     relatório ou dos 3 anteriores, que chegue depois, entra na conta e muda o número daquele mês.
-- A RLS é ligada e forçada, sem política nenhuma: só quem tem BYPASSRLS lê. A trava abaixo confere que quem aplica (o
-- dono da função security definer) tem. Os esquemas banco_central, saas e geo não são tocados.
--
-- Aplicar só numa transação (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1): uma segunda aplicação para no
-- "create table", sem gravar nada.

do $conferir$
begin
  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then
    raise exception 'MOT-514: quem aplica (%) não tem BYPASSRLS; a leitura da audiência viria sempre vazia', current_user;
  end if;
end;
$conferir$;

create table clipping.veiculo_audiencia (
  id             bigint generated always as identity primary key,
  veiculo_id     bigint not null references clipping.veiculos (id),
  metrica        text not null,
  mes_referencia date not null,
  valor          bigint not null,
  fonte          text not null,
  criado_em      timestamptz not null default now(),
  constraint veiculo_audiencia_uma_por_mes unique (veiculo_id, metrica, fonte, mes_referencia),
  constraint veiculo_audiencia_metrica check (metrica in ('trafego_de_busca', 'visitantes_unicos', 'visitas', 'circulacao')),
  constraint veiculo_audiencia_fonte check (fonte in ('similarweb', 'semrush', 'comscore', 'ivc', 'midia_kit')),
  constraint veiculo_audiencia_valor check (valor > 0),
  constraint veiculo_audiencia_dia_1 check (extract(day from mes_referencia) = 1),
  -- '-infinity' passa pelo check do dia 1 (o dia dele é nulo): o piso recusa
  constraint veiculo_audiencia_piso check (mes_referencia >= date '2000-01-01'),
  constraint veiculo_audiencia_nao_futura check (mes_referencia <= (criado_em at time zone 'UTC')::date)
);

comment on table clipping.veiculo_audiencia is
  'O histórico de audiência do veículo inteiro (não da matéria): uma medição por veículo, métrica, fonte e mês. Só medição com fonte; valor de preenchimento de planilha não entra. Métricas diferentes nunca se somam. Nunca vira valor em reais (D7, 18/12/2026).';
comment on column clipping.veiculo_audiencia.metrica is
  'trafego_de_busca (estimativa de visitas no mês vindas da busca orgânica do Google; não é a audiência total: fica fora o acesso direto, redes, newsletter e app), visitantes_unicos (pessoas no mês), visitas (sessões no mês) ou circulacao (exemplares).';
comment on column clipping.veiculo_audiencia.mes_referencia is
  'O mês medido, sempre no dia 1. Não é a data da coleta (criado_em).';
comment on column clipping.veiculo_audiencia.valor is
  'Maior que zero: sem medição, não há linha.';

alter table clipping.veiculo_audiencia enable row level security;
alter table clipping.veiculo_audiencia force row level security;

revoke all on table clipping.veiculo_audiencia from public, anon, authenticated, service_role;
revoke all on sequence clipping.veiculo_audiencia_id_seq from public, anon, authenticated, service_role;
grant select on table clipping.veiculo_audiencia to service_role;
grant insert (veiculo_id, metrica, mes_referencia, valor, fonte) on clipping.veiculo_audiencia to service_role;

create function clipping.listar_audiencias(p_marca text)
returns table (veiculo text, metrica text, mes_referencia date, valor bigint, fonte text)
language sql
stable
security definer
set search_path = ''
as $$
  select v.nome, a.metrica, a.mes_referencia, a.valor, a.fonte
    from clipping.veiculo_audiencia a
    join clipping.veiculos v on v.id = a.veiculo_id
   where (select saas.e_membro())
     and exists (
       select 1 from clipping.materias m
        where m.veiculo_id = a.veiculo_id
          and m.marca = p_marca
          and m.excluida_em is null
     )
   order by a.mes_referencia desc, a.id desc;
$$;

comment on function clipping.listar_audiencias(text) is
  'As medições de audiência dos veículos que têm matéria não excluída do cliente, da mais nova para a mais antiga, em ordem estável (o app lê em páginas). veiculo é o mesmo nome de listar_materias. Zero linhas para quem não é membro (saas.e_membro). Qual medição vale no mês é regra do app.';

revoke all on function clipping.listar_audiencias(text) from public, anon, service_role;
grant execute on function clipping.listar_audiencias(text) to authenticated;
