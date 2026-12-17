-- Migração banco_central_v1_modelo_crawler (versão 20261118161924).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO e do growth; anos da janela de época); a versão aplicada no banco tem o literal.

-- v1 do banco central: tabelas com os nomes do desenho do crawler (motim-saas), sem perder dado da v0.

-- 1. As marcações da v0 (lista, origem e processo misturados) viram registro histórico.
drop trigger if exists trg_listas_apollo on banco_central.listas;
alter table banco_central.listas rename to marcacoes_v0;
comment on table banco_central.marcacoes_v0 is 'v0: listas, origens e marcas de processo misturadas como texto. Substituída em 18/11/2026 por listas, pessoa_lista e empresa_lista. Só leitura.';

-- 2. Catálogo de listas e pertencimento.
create table banco_central.listas (
  id bigint generated always as identity primary key,
  codigo text not null unique check (codigo ~ '^[a-z][a-z0-9_]*$'),
  nome text not null,
  tipo text not null check (tipo in ('afinidade','origem','campanha')),
  descricao text,
  criada_em timestamptz not null default now()
);
comment on column banco_central.listas.tipo is 'afinidade: a lista de venda (direito_usp, warm_leads); origem: de onde a pessoa veio (lista do Apollo, busca do Sales Navigator, planilha); campanha: um teste ou cadência (usp_novembro_2026).';

create table banco_central.pessoa_lista (
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  lista_id bigint not null references banco_central.listas(id),
  status text not null default 'candidato' check (status in ('candidato','na_fila','fora_da_fila','abordado','convertido')),
  motivo_saida text check (motivo_saida is null or motivo_saida in ('cliente','ex_cliente','negociacao_aberta','contato_hubspot','piloto','escritorio','academia','setor_publico','fora_do_brasil','proximo_demais','opt_out','outra_pessoa_da_empresa','sem_graduacao','outro')),
  entrou_em timestamptz not null default now(),
  abordado_em timestamptz,
  hubspot_id text,
  primary key (pessoa_id, lista_id)
);
create index on banco_central.pessoa_lista (lista_id, status);

create table banco_central.empresa_lista (
  empresa_id bigint not null references banco_central.empresas(id) on delete cascade,
  lista_id bigint not null references banco_central.listas(id),
  prioridade text,
  rotulo text,
  entrou_em timestamptz not null default now(),
  primary key (empresa_id, lista_id)
);

insert into banco_central.listas (codigo, nome, tipo, descricao) values
 ('direito_usp','Direito USP','afinidade','Ex-alunos de graduação em Direito no Largo São Francisco que trabalham em empresa'),
 ('warm_leads','Warm leads','afinidade','Empresas aquecidas pelo LinkedIn Ads (P1, P2 e P3)'),
 ('apollo_usp_direito_ampla','USP - Direito','origem','Lista do Apollo montada por outra pessoa do time; não filtra decisores'),
 ('apollo_usp_direito_decisores','<nome da lista de decisores do growth no Apollo>','origem','Lista do Apollo da busca salva de decisores'),
 ('sales_navigator_1o_grau','Sales Navigator - 1º grau do CEO','origem','Tarefa 1 do Cowork: ex-alunos em 1º grau, com perfil aberto'),
 ('sales_navigator_icp','Sales Navigator - cliente ideal','origem','Tarefa 2 do Cowork: cartões do alvo real em empresas de 51 a 500'),
 ('contatos_usp','Planilha Contatos USP','origem','Contatos indicados na planilha Contatos USP'),
 ('piloto_usp','Piloto Direito USP','origem','Os 12 contatos do piloto'),
 ('usp_novembro_2026','Teste Direito USP - novembro de 2026','campanha','As 50 contas do teste de novembro');

insert into banco_central.pessoa_lista (pessoa_id, lista_id, entrou_em)
select m.pessoa_id, l.id, min(m.entrou_em)
from banco_central.marcacoes_v0 m
join banco_central.listas l on l.codigo = case m.lista
  when 'direito_usp' then 'direito_usp'
  when 'apollo:USP - Direito' then 'apollo_usp_direito_ampla'
  when 'apollo:<nome da lista de decisores do growth no Apollo>' then 'apollo_usp_direito_decisores' end
where m.pessoa_id is not null
group by 1,2
on conflict do nothing;

insert into banco_central.empresa_lista (empresa_id, lista_id, prioridade, rotulo, entrou_em)
select m.empresa_id, l.id, e.warm_leads_prioridade, e.warm_leads_rotulo, min(m.entrou_em)
from banco_central.marcacoes_v0 m
join banco_central.empresas e on e.id = m.empresa_id
join banco_central.listas l on l.codigo = 'warm_leads'
where m.lista = 'warm_leads'
group by 1,2,3,4
on conflict do nothing;

-- 3. Pessoas: de onde veio o papel e a área de atuação em coluna própria.
alter table banco_central.pessoas add column if not exists papel_fonte text, add column if not exists area text
  check (area is null or area in ('marketing_comunicacao','juridico','compliance_risco','regulatorio','relacoes_governamentais','financeiro','gestao_geral','outra'));
update banco_central.pessoas p set papel_fonte = 'regra_cargo_v1_2026-11-18'
 where exists (select 1 from banco_central.marcacoes_v0 m where m.pessoa_id = p.id and m.lista = 'classificacao:regra_cargo_v1_2026-11-18');
update banco_central.pessoas set area = case departamento
  when 'marketing_comunicacao' then 'marketing_comunicacao' when 'juridico_contratos' then 'juridico'
  when 'compliance_risco_governanca' then 'compliance_risco' when 'regulatorio' then 'regulatorio'
  when 'relacoes_governamentais' then 'relacoes_governamentais' when 'financeiro' then 'financeiro'
  when 'gestao_geral_conselho' then 'gestao_geral' when 'outra' then 'outra' end,
  departamento = null
 where departamento in ('marketing_comunicacao','juridico_contratos','compliance_risco_governanca','regulatorio','relacoes_governamentais','financeiro','gestao_geral_conselho','outra');
comment on column banco_central.pessoas.direito_usp is 'v0: mantida por compatibilidade. A fonte é a tabela formacoes e a lista direito_usp.';
comment on column banco_central.pessoas.empresa_id is 'Empresa atual. O histórico está em vinculos.';

-- listas_apollo segue preenchida sozinha, agora a partir de pessoa_lista.
create or replace function banco_central.sincroniza_listas_apollo() returns trigger
language plpgsql security invoker set search_path = banco_central, pg_temp as $$
declare n text;
begin
  select nome into n from banco_central.listas where id = new.lista_id and codigo like 'apollo\_%';
  if n is not null then
    update banco_central.pessoas set listas_apollo = array(select distinct unnest(listas_apollo || array[n]) order by 1) where id = new.pessoa_id;
  end if;
  return new;
end $$;
create trigger trg_listas_apollo after insert on banco_central.pessoa_lista for each row execute function banco_central.sincroniza_listas_apollo();

-- 4. Formações.
create table banco_central.formacoes (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  instituicao text not null,
  unidade text check (unidade is null or unidade in ('largo','ribeirao_preto')),
  curso text not null,
  grau text not null check (grau in ('graduacao','pos','mba','mestrado','doutorado','outro')),
  ano_inicio smallint check (ano_inicio is null or ano_inicio between 1900 and 2100),
  ano_conclusao smallint check (ano_conclusao is null or ano_conclusao between 1900 and 2100),
  turma smallint generated always as (case when ano_inicio is not null then ano_inicio - 1827 end) stored,
  confirmada boolean,
  fonte text not null,
  coletada_em timestamptz not null default now(),
  unique (pessoa_id, instituicao, curso, grau)
);
comment on column banco_central.formacoes.turma is 'Turma do Largo São Francisco: ano de início menos 1827.';
insert into banco_central.formacoes (pessoa_id, instituicao, unidade, curso, grau, ano_inicio, confirmada, fonte)
select id, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao',
  case when direito_usp_turma is not null then direito_usp_turma + 1827 end,
  direito_usp_graduacao_confirmada, coalesce(fontes[1], 'v0')
from banco_central.pessoas where direito_usp
on conflict do nothing;

-- 5. Vínculos (cargo atual e anteriores).
create table banco_central.vinculos (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  empresa_id bigint references banco_central.empresas(id),
  empresa_texto text,
  cargo text,
  inicio date,
  fim date,
  atual boolean not null default true,
  fonte text not null,
  visto_em timestamptz not null default now()
);
create index on banco_central.vinculos (pessoa_id);
create unique index vinculos_atual_unico on banco_central.vinculos (pessoa_id, coalesce(empresa_id,0), coalesce(cargo,'')) where atual;
insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, atual, fonte)
select id, empresa_id, cargo, true, coalesce(fontes[1], 'v0') from banco_central.pessoas
where empresa_id is not null or cargo is not null
on conflict do nothing;

-- 6. Sinais de momento e de calor, com tipo e data.
create table banco_central.sinais (
  id bigint generated always as identity primary key,
  pessoa_id bigint references banco_central.pessoas(id) on delete cascade,
  empresa_id bigint references banco_central.empresas(id) on delete cascade,
  tipo text not null check (tipo in ('troca_cargo','publicacao','viu_perfil_ceo','interagiu_ceo_motim','segue_motim','crescimento_time','vaga_marketing','noticia','lancamento','crise','rebranding','premio','outro')),
  valor text,
  data date,
  fonte text not null,
  coletado_em timestamptz not null default now(),
  check (pessoa_id is not null or empresa_id is not null)
);
create index on banco_central.sinais (pessoa_id, tipo);
create index on banco_central.sinais (empresa_id, tipo);

-- 7. Relação com o CEO.
create table banco_central.relacao_ceo (
  pessoa_id bigint primary key references banco_central.pessoas(id) on delete cascade,
  grau smallint check (grau is null or grau between 1 and 3),
  relacao text check (relacao is null or relacao in ('conhecido','conexao_fria','frio','proximo_demais')),
  conectados_desde date,
  conversou boolean,
  conexoes_em_comum integer,
  fonte text not null,
  atualizado_em timestamptz not null default now()
);
comment on column banco_central.relacao_ceo.relacao is 'Só o CEO marca conhecido ou próximo demais.';
insert into banco_central.relacao_ceo (pessoa_id, grau, relacao, conectados_desde, conversou, fonte)
select id, grau_ceo::smallint, relacao_ceo, conexao_ceo_desde, conversou_com_ceo, coalesce(fontes[1],'v0')
from banco_central.pessoas
where grau_ceo is not null or relacao_ceo is not null or conexao_ceo_desde is not null or conversou_com_ceo is not null
on conflict do nothing;

-- 8. Perfil profissional para personalizar a mensagem (só dado profissional; nada do art. 5º, II da LGPD).
create table banco_central.perfil_profissional (
  pessoa_id bigint primary key references banco_central.pessoas(id) on delete cascade,
  resumo_sobre text,
  seguidores integer,
  frequencia_publicacao text check (frequencia_publicacao is null or frequencia_publicacao in ('semanal','mensal','rara','nunca')),
  recomendacoes text,
  competencias text,
  idiomas text,
  carreira_anterior text,
  ganchos text[] not null default '{}',
  fonte text not null,
  coletado_em timestamptz not null default now()
);

-- 9. Abordagens (cada toque de cada campanha).
create table banco_central.abordagens (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references banco_central.pessoas(id) on delete cascade,
  lista_id bigint not null references banco_central.listas(id),
  microcluster smallint check (microcluster is null or microcluster between 1 and 5),
  toque smallint check (toque is null or toque between 1 and 9),
  canal text check (canal is null or canal in ('linkedin','sales_navigator','email','whatsapp','telefone','evento')),
  enviado_em timestamptz,
  resposta text check (resposta is null or resposta in ('sem_resposta','positiva','negativa','indicacao','reuniao','pediu_sair')),
  reuniao_em timestamptz,
  observacao text,
  registrado_em timestamptz not null default now()
);
create index on banco_central.abordagens (pessoa_id);

-- 10. Lápides: quem pediu para não ser abordado não volta ao banco.
create table banco_central.lapides (
  id bigint generated always as identity primary key,
  chave_hash text not null unique check (chave_hash ~ '^[0-9a-f]{64}$'),
  motivo text not null check (motivo in ('pediu_nao_abordar','eliminacao_lgpd')),
  criada_em timestamptz not null default now()
);

-- 11. Empresas: porte em faixa fixa, com fonte e data; crescimento do time.
alter table banco_central.empresas
  add column if not exists porte_fonte text,
  add column if not exists porte_em date,
  add column if not exists crescimento_12m numeric(6,3),
  add column if not exists setor_fonte text;
update banco_central.empresas set
  porte_faixa = case porte_faixa
    when 'até 50' then '1-50'
    when 'fora de 51-500 ou sem dado (Apollo)' then 'fora_51_500_ou_sem_dado'
    else porte_faixa end,
  porte_fonte = case when porte_faixa is not null then 'apollo' end,
  porte_em = case when porte_faixa is not null then date '2026-11-18' end,
  crescimento_12m = (substring(observacoes from 'crescimento do time em 12 meses (-?[0-9]+)%'))::numeric / 100
 where porte_faixa is not null or observacoes like '%crescimento do time%';
alter table banco_central.empresas add constraint empresas_porte_faixa_check check (porte_faixa is null or porte_faixa in
  ('1-50','51-200','201-500','51-500','501-1000','1001-5000','5001-10000','10001+','fora_51_500_ou_sem_dado','sem_dado'));

-- 12. Carga do Apollo passa a gravar nas tabelas novas.
create or replace function banco_central.carga_apollo(p jsonb) returns integer
language plpgsql security invoker set search_path = banco_central, pg_temp as $f$
declare n int;
begin
drop table if exists pg_temp.s;
create temp table s on commit drop as
select x.l, x.cid, x.pch, x.n, x.t,
 coalesce(x.li, case when x.pch like 'linkedin:%' then 'http://www.linkedin.com/in/'||substr(x.pch,10) end) as li,
 x.ci, x.pa, x.se, x.de, x.ech, coalesce(x.ef,false) as ef, x.en, x.ed,
 coalesce(x.eli, case when x.ech like 'linkedin:%' then 'http://www.linkedin.com/company/'||substr(x.ech,10) end) as eli,
 x.eid, x.emp, x.ind, coalesce(x."on", x.en) as "on", coalesce(x.es, x.em->0->>1) as es, x.dep,
 coalesce(x.em,'[]'::jsonb) as em, coalesce(x.ph,'[]'::jsonb) as ph,
 case x.l when 'D' then 'apollo_usp_direito_decisores' else 'apollo_usp_direito_ampla' end as lista_codigo
from jsonb_to_recordset(p) as x(l text, cid text, pch text, n text, t text, li text, ci text, pa text, se text, de text, ech text, ef boolean, en text, ed text, eli text, eid text, emp int, ind text, "on" text, es text, dep jsonb, em jsonb, ph jsonb);
insert into banco_central.empresas as e (chave, chave_fraca, nome, dominio, linkedin_url, funcionarios, setor, apollo_id, icp)
select distinct on (ech) ech, ef, en, ed, eli, emp, ind, eid,
 case when emp is null then 'sem_dado' when emp<=50 then 'nao_ate_50' when emp<=500 then 'sim' when emp<=1000 then 'nao_501_1000' else 'nao_mais_1000' end
from s where ech is not null and en is not null
order by ech, emp nulls last
on conflict (chave) do update set
 nome=coalesce(excluded.nome,e.nome), dominio=coalesce(excluded.dominio,e.dominio), linkedin_url=coalesce(excluded.linkedin_url,e.linkedin_url),
 funcionarios=coalesce(excluded.funcionarios,e.funcionarios), setor=coalesce(excluded.setor,e.setor), apollo_id=coalesce(excluded.apollo_id,e.apollo_id),
 icp=case when excluded.funcionarios is not null then excluded.icp else coalesce(e.icp,excluded.icp) end, atualizado_em=now();
insert into banco_central.pessoas as pp (chave, nome, cargo, empresa_id, linkedin_url, cidade, pais, senioridade, departamento, apollo_id, direito_usp, papel, fontes)
select distinct on (s.pch) s.pch, s.n, s.t, e.id, s.li, s.ci, s.pa, s.se, s.de, s.cid, true, 'a_classificar', array['apollo']
from s left join banco_central.empresas e on e.chave=s.ech
order by s.pch
on conflict (chave) do update set
 nome=coalesce(excluded.nome,pp.nome), cargo=coalesce(excluded.cargo,pp.cargo), empresa_id=coalesce(excluded.empresa_id,pp.empresa_id),
 linkedin_url=coalesce(excluded.linkedin_url,pp.linkedin_url), cidade=coalesce(excluded.cidade,pp.cidade), pais=coalesce(excluded.pais,pp.pais),
 senioridade=coalesce(excluded.senioridade,pp.senioridade), departamento=coalesce(excluded.departamento,pp.departamento),
 apollo_id=coalesce(excluded.apollo_id,pp.apollo_id), direito_usp=true, papel=coalesce(pp.papel,'a_classificar'),
 fontes=array(select distinct unnest(pp.fontes || array['apollo'])), atualizado_em=now();
insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, atual, fonte)
select q.id, q.empresa_id, q.cargo, true, 'apollo' from s join banco_central.pessoas q on q.chave=s.pch
on conflict do nothing;
insert into banco_central.formacoes (pessoa_id, instituicao, unidade, curso, grau, fonte)
select q.id, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao', 'apollo' from s join banco_central.pessoas q on q.chave=s.pch
on conflict do nothing;
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status)
select q.id, 'email', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.em) v
union all
select q.id, 'telefone', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.ph) v
on conflict do nothing;
insert into banco_central.pessoa_lista (pessoa_id, lista_id)
select distinct q.id, l.id from s join banco_central.pessoas q on q.chave=s.pch
 join banco_central.listas l on l.codigo in (s.lista_codigo, 'direito_usp')
on conflict do nothing;
insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
select 'apollo', s.cid, q.id, q.empresa_id, 'apollo-'||s.lista_codigo||'-'||to_char(now(),'YYYY-MM-DD'),
 jsonb_build_object('title',s.t,'organization_name',s."on",'email_status',s.es,'seniority',s.se,'departments',s.dep)
from s join banco_central.pessoas q on q.chave=s.pch
where not exists (select 1 from banco_central.registros_fonte r where r.fonte='apollo' and r.id_na_fonte=s.cid and r.pessoa_id=q.id);
select count(*) into n from s;
drop table if exists pg_temp.s;
return n;
end $f$;

-- 13. Visões.
drop view if exists banco_central.v_contatos;
create view banco_central.v_contatos with (security_invoker = true) as
select p.id, p.nome, p.cargo, e.nome as empresa, e.porte_faixa, e.icp, e.crescimento_12m, e.setor, e.situacao_hubspot,
  p.papel, p.area, p.contexto, p.pais,
  f.ano_inicio, f.ano_conclusao, f.turma,
  r.grau as grau_ceo, r.relacao as relacao_ceo, r.conversou as conversou_com_ceo,
  (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='email') as emails,
  (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='telefone') as telefones,
  array_to_string(p.listas_apollo, ', ') as listas_apollo,
  (select string_agg(l.codigo, ', ' order by l.codigo) from banco_central.pessoa_lista pl join banco_central.listas l on l.id=pl.lista_id where pl.pessoa_id=p.id) as listas,
  p.linkedin_url, array_to_string(p.fontes, ', ') as fontes, p.atualizado_em
from banco_central.pessoas p
left join banco_central.empresas e on e.id=p.empresa_id
left join banco_central.formacoes f on f.pessoa_id=p.id and f.instituicao='Universidade de São Paulo' and f.curso='Direito' and f.grau='graduacao'
left join banco_central.relacao_ceo r on r.pessoa_id=p.id;

create view banco_central.v_fila_direito_usp with (security_invoker = true) as
with base as (
 select p.id, p.nome, p.cargo, p.papel, p.area, p.contexto, p.pais, p.linkedin_url, p.listas_apollo, p.opt_out, p.piloto_usp, p.hubspot_id as pessoa_hubspot_id,
   e.id as empresa_id, e.nome as empresa, e.porte_faixa, e.icp, e.crescimento_12m, e.setor, e.situacao_hubspot,
   f.ano_inicio, f.ano_conclusao, f.turma, f.confirmada as graduacao_confirmada,
   case when f.ano_inicio is null then 'sem_ano' when f.ano_inicio <= <corte de antes pela entrada, janela antiga> then 'antes' when f.ano_inicio <= <corte de contemporâneo pela entrada, janela antiga> then 'contemporaneo' else 'depois' end as epoca,
   r.grau as grau_ceo, coalesce(r.relacao, case when r.grau = 1 then 'conexao_fria' else 'frio' end) as relacao, r.conversou as conversou_com_ceo, r.conexoes_em_comum, r.conectados_desde,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='viu_perfil_ceo') as viu_perfil_ceo,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='interagiu_ceo_motim') as interagiu_ceo_motim,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='segue_motim') as segue_motim,
   exists (select 1 from banco_central.sinais s where s.pessoa_id=p.id and s.tipo='troca_cargo' and (s.data is null or s.data >= current_date - 365)) as troca_cargo_recente,
   pl.status as status_lista, pl.motivo_saida as motivo_saida_marcado,
   exists (select 1 from banco_central.abordagens a where a.pessoa_id=p.id) as ja_abordado,
   (select string_agg(c.valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='email') as emails,
   pp.ganchos
 from banco_central.pessoas p
 join banco_central.pessoa_lista pl on pl.pessoa_id=p.id and pl.lista_id=(select id from banco_central.listas where codigo='direito_usp')
 left join banco_central.empresas e on e.id=p.empresa_id
 left join banco_central.formacoes f on f.pessoa_id=p.id and f.instituicao='Universidade de São Paulo' and f.curso='Direito' and f.grau='graduacao'
 left join banco_central.relacao_ceo r on r.pessoa_id=p.id
 left join banco_central.perfil_profissional pp on pp.pessoa_id=p.id
), regras as (
 select b.*,
  coalesce(b.motivo_saida_marcado, case
   when b.opt_out then 'opt_out'
   when b.relacao='proximo_demais' then 'proximo_demais'
   when b.piloto_usp then 'piloto'
   when b.situacao_hubspot in ('cliente','ex_cliente','negociacao_aberta') then b.situacao_hubspot
   when b.pessoa_hubspot_id is not null then 'contato_hubspot'
   when b.contexto='escritorio_advocacia' then 'escritorio'
   when b.contexto='academia' then 'academia'
   when b.contexto='setor_publico' then 'setor_publico'
   when b.papel='fora' then 'outro' end) as motivo_saida,
  case
   when b.relacao='conhecido' and b.papel='decisor' then 1
   when b.relacao='conhecido' and b.papel='ponte' then 2
   when b.papel='decisor' and b.pais is not null and b.pais<>'Brazil' then 5
   when b.papel='decisor' then 3
   when b.papel='ponte' then 4 end as microcluster,
  ( case when b.icp='sim' then 30 else 0 end
  + case when b.relacao='conhecido' then 25 when b.grau_ceo=1 then 10 else 0 end
  + case when b.papel='decisor' then 15 when b.papel='ponte' then 8 else 0 end
  + case when b.area='marketing_comunicacao' then 10 else 0 end
  + case when b.viu_perfil_ceo then 10 else 0 end
  + case when b.interagiu_ceo_motim then 8 else 0 end
  + case when b.segue_motim then 5 else 0 end
  + case when b.troca_cargo_recente then 7 else 0 end
  + case when coalesce(b.crescimento_12m,0) >= 0.15 then 5 else 0 end
  + case when b.epoca='contemporaneo' then 5 else 0 end
  + case when b.emails is not null then 3 else 0 end ) as nota
 from base b
)
select r.*,
  row_number() over (partition by r.empresa_id order by (r.motivo_saida is null) desc, r.nota desc, r.id) as ordem_na_empresa,
  (r.motivo_saida is null and not r.ja_abordado) as elegivel
from regras r;
comment on view banco_central.v_fila_direito_usp is 'Fila da Direito USP com os filtros do teste (relação, papel, época, microcluster, área, país), da empresa (porte, cliente ideal, crescimento, setor, HubSpot), de exclusão (motivo de saída, já abordado, ordem na empresa) e de calor (sinais e nota v1).';

-- 14. Segurança: as tabelas novas seguem a regra da v0.
do $$ declare t text; begin
 foreach t in array array['listas','pessoa_lista','empresa_lista','formacoes','vinculos','sinais','relacao_ceo','perfil_profissional','abordagens','lapides'] loop
  execute format('alter table banco_central.%I enable row level security', t);
  execute format('alter table banco_central.%I force row level security', t);
  execute format('revoke all on banco_central.%I from public, anon, authenticated, service_role', t);
 end loop;
end $$;
revoke all on banco_central.v_contatos, banco_central.v_fila_direito_usp from public, anon, authenticated, service_role;
revoke all on function banco_central.carga_apollo(jsonb) from public, anon, authenticated, service_role;
