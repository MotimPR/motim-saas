\set ON_ERROR_STOP on
-- Casos de teste da regra de cargo: cargo, nível esperado, subárea esperada
create temp table casos (cargo text, nivel_esp text, sub_esp boolean);
insert into casos values
 ('CMO', 'c_level', false),
 ('Chief Marketing Officer', 'c_level', false),
 ('Founder & CMO', 'c_level', false),
 ('Chief Communications Officer', 'c_level', false),
 ('Chief Brand Officer', 'c_level', false),
 ('VP de Marketing', 'vp', false),
 ('Vice-Presidente de Marketing e Comunicação', 'vp', false),
 ('SVP Marketing', 'vp', false),
 ('Diretora de Marketing', 'diretor', false),
 ('Diretor(a) de Comunicação Corporativa', 'diretor', false),
 ('Marketing Director LATAM', 'diretor', false),
 ('Diretor Comercial e de Marketing', 'diretor', false),
 ('Diretor de Marketing e Produto', 'diretor', false),
 ('Diretora de Marca', 'diretor', false),
 ('Diretor de Assuntos Corporativos', 'diretor', false),
 ('Head de Marketing', 'head', false),
 ('Head of Brand & Communications', 'head', false),
 ('Head de Comunicação e PR', 'head', false),
 ('Marketing Lead', 'head', false),
 ('Líder de Marketing', 'head', false),
 ('Superintendente de Marketing', 'head', false),
 ('Gerente de Marketing', 'gerente', false),
 ('Gerente Sênior de Comunicação', 'gerente', false),
 ('Marketing Manager', 'gerente', false),
 ('Brand Manager', 'gerente', false),
 ('Head de Marketing Digital', 'head', true),
 ('Product Marketing Manager', 'gerente', true),
 ('Gerente de Marketing de Produto', 'gerente', true),
 ('Gerente de Trade Marketing', 'gerente', true),
 ('Diretor de Marketing Digital', 'diretor', true),
 ('Gerente de Comunicação Interna', 'gerente', true),
 ('Social Media Manager', null, null),
 -- não conta
 ('Analista de Marketing Sênior', null, null),
 ('Coordenadora de Marketing', null, null),
 ('Especialista em Comunicação', null, null),
 ('Assistente de Marketing', null, null),
 ('Assistant Marketing Manager', null, null),
 ('Estagiária de Comunicação', null, null),
 ('Diretor de Arte', null, null),
 ('Creative Director, Brand', null, null),
 ('Marketing Account Manager', null, null),
 ('Gerente de Projetos de Marketing', null, null),
 ('Analista de Lead Generation, Marketing', null, null),
 ('Diretor Comercial', null, null),
 ('CEO', null, null),
 ('Head de Vendas', null, null),
 ('Chief Growth Officer', null, null),
 ('Gerente Jurídico', null, null),
 ('Sócio', null, null),
 ('DIRETORA DE COMUNICAÇÃO', 'diretor', false),
 ('GERENTE DE MARKETING', 'gerente', false),
 (null, null, null),
 ('', null, null),
 -- revisão do PR 24, item 14: "pr" solto é Paraná, não área
 ('Diretor Comercial - Curitiba, PR', null, null),
 ('Gerente Regional PR/SC', null, null),
 ('Head of PR', 'head', false),
 ('PR Manager', 'gerente', false),
 ('Gerente de PR', 'gerente', false),
 -- como o Sales Navigator mostra em português
 ('Chefe de marketing', 'head', false),
 ('Chefe de vendas e marketing', 'head', false),
 ('Chefe de gabinete', null, null);
select c.cargo, c.nivel_esp, r.nivel, c.sub_esp, r.subarea
from casos c cross join lateral banco_central.s01_classifica_cargo(c.cargo) r
where r.nivel is distinct from c.nivel_esp or r.subarea is distinct from c.sub_esp;
do $$ declare n int; t int; begin
  select count(*) filter (where r.nivel is distinct from c.nivel_esp or r.subarea is distinct from c.sub_esp), count(*)
    into n, t from casos c cross join lateral banco_central.s01_classifica_cargo(c.cargo) r;
  assert n = 0, 'regra de cargo: ' || n || ' de ' || t || ' casos falharam (lista acima)';
  raise notice 'REGRA DE CARGO: % casos, 0 falhas', t;
end $$;
