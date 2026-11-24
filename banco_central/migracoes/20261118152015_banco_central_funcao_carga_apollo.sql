-- Migração banco_central_funcao_carga_apollo (versão 20261118152015).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do growth); a versão aplicada no banco tem o literal.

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
 case x.l when 'D' then '<nome da lista de decisores do growth no Apollo>' else 'USP - Direito' end as lista_nome
from jsonb_to_recordset(p) as x(l text, cid text, pch text, n text, t text, li text, ci text, pa text, se text, de text, ech text, ef boolean, en text, ed text, eli text, eid text, emp int, ind text, "on" text, es text, dep jsonb, em jsonb, ph jsonb);
insert into banco_central.empresas as e (chave, chave_fraca, nome, dominio, linkedin_url, funcionarios, porte_faixa, setor, apollo_id, icp)
select distinct on (ech) ech, ef, en, ed, eli, emp,
 case when emp is null then null when emp<=50 then 'até 50' when emp<=200 then '51-200' when emp<=500 then '201-500' when emp<=1000 then '501-1000' when emp<=5000 then '1001-5000' when emp<=10000 then '5001-10000' else '10001+' end,
 ind, eid,
 case when emp is null then 'sem_dado' when emp<=50 then 'nao_ate_50' when emp<=500 then 'sim' when emp<=1000 then 'nao_501_1000' else 'nao_mais_1000' end
from s where ech is not null and en is not null
order by ech, emp nulls last
on conflict (chave) do update set
 nome=coalesce(excluded.nome,e.nome), dominio=coalesce(excluded.dominio,e.dominio), linkedin_url=coalesce(excluded.linkedin_url,e.linkedin_url),
 funcionarios=coalesce(excluded.funcionarios,e.funcionarios), porte_faixa=coalesce(excluded.porte_faixa,e.porte_faixa), setor=coalesce(excluded.setor,e.setor),
 apollo_id=coalesce(excluded.apollo_id,e.apollo_id),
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
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status)
select q.id, 'email', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.em) v
union all
select q.id, 'telefone', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.ph) v
on conflict do nothing;
insert into banco_central.listas (pessoa_id, empresa_id, lista, origem)
select distinct q.id, null::bigint, x.lista, 'apollo' from s join banco_central.pessoas q on q.chave=s.pch,
 lateral (values ('apollo:'||s.lista_nome), ('direito_usp')) x(lista)
on conflict do nothing;
insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
select 'apollo', s.cid, q.id, q.empresa_id, 'apollo-'||s.lista_nome||'-2026-11-18',
 jsonb_build_object('title',s.t,'organization_name',s."on",'email_status',s.es,'seniority',s.se,'departments',s.dep)
 || case when s.l='U' then '{"lista_ampla":true,"criada_por":"outra pessoa do time"}'::jsonb else '{}'::jsonb end
from s join banco_central.pessoas q on q.chave=s.pch
where not exists (select 1 from banco_central.registros_fonte r where r.fonte='apollo' and r.id_na_fonte=s.cid and r.lote='apollo-'||s.lista_nome||'-2026-11-18');
select count(*) into n from s;
drop table if exists pg_temp.s;
return n;
end $f$;
revoke all on function banco_central.carga_apollo(jsonb) from public, anon, authenticated, service_role;
