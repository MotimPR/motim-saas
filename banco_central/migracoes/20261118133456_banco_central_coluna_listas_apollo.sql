-- Migração banco_central_coluna_listas_apollo (versão 20261118133456).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do growth); a versão aplicada no banco tem o literal.

alter table banco_central.pessoas add column if not exists listas_apollo text[] not null default '{}';
comment on column banco_central.pessoas.listas_apollo is 'Listas do Apollo de onde a pessoa veio (USP - Direito, <nome da lista de decisores do growth no Apollo>). Mantida pelo gatilho a partir de banco_central.listas.';

create or replace function banco_central.sincroniza_listas_apollo() returns trigger
language plpgsql security invoker set search_path = banco_central, pg_temp as $$
begin
  if new.pessoa_id is not null and new.lista like 'apollo:%' then
    update banco_central.pessoas
       set listas_apollo = array(select distinct unnest(listas_apollo || array[substr(new.lista, 8)]) order by 1)
     where id = new.pessoa_id;
  end if;
  return new;
end $$;
revoke all on function banco_central.sincroniza_listas_apollo() from public, anon, authenticated, service_role;

drop trigger if exists trg_listas_apollo on banco_central.listas;
create trigger trg_listas_apollo after insert on banco_central.listas
for each row execute function banco_central.sincroniza_listas_apollo();

update banco_central.pessoas p
   set listas_apollo = coalesce((select array_agg(distinct substr(l.lista, 8) order by substr(l.lista, 8))
                                   from banco_central.listas l where l.pessoa_id = p.id and l.lista like 'apollo:%'), '{}');

drop view if exists banco_central.v_contatos;
create view banco_central.v_contatos with (security_invoker = true) as
select p.id, p.nome, p.cargo, e.nome as empresa, e.porte_faixa, e.funcionarios, e.setor, e.icp,
       e.situacao_hubspot, e.warm_leads_prioridade,
       p.papel, p.contexto, p.direito_usp, p.direito_usp_turma, p.direito_usp_epoca,
       p.grau_ceo, p.relacao_ceo, p.conversou_com_ceo, p.piloto_usp, p.opt_out,
       (select string_agg(valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='email') as emails,
       (select string_agg(valor, ', ') from banco_central.contatos c where c.pessoa_id=p.id and c.tipo='telefone') as telefones,
       array_to_string(p.listas_apollo, ', ') as listas_apollo,
       (select string_agg(lista, ', ' order by lista) from banco_central.listas l where l.pessoa_id=p.id) as listas,
       p.linkedin_url, array_to_string(p.fontes, ', ') as fontes, p.atualizado_em
from banco_central.pessoas p left join banco_central.empresas e on e.id=p.empresa_id;
revoke all on banco_central.v_contatos from public, anon, authenticated, service_role;
