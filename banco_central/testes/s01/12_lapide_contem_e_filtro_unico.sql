\set ON_ERROR_STOP on
-- A cockpit_4 (MOT-499) na cadeia inteira de migrações: a banco_central.lapide_contem com a tem_lapide de verdade da
-- lgpd_1 (segredo do Vault, HMAC da versão 1, sha256 da versão 0, a normalização das chaves) e o filtro único
-- cockpit.pessoas_bloqueadas() sobre as tabelas e visões reais (pessoas, histórico, inscricoes, v_respostas). Os
-- ensaios de banco_central/testes/cockpit/ rodam com tabelas no lugar das visões e um substituto da tem_lapide; este
-- confere que a migração aplica e funciona na cadeia de verdade. Dados inventados.

-- 1. Sem lápide nenhuma, tudo false, sem pedir o segredo -------------------------------------------------------------
do $$
begin
  assert not exists (select 1 from banco_central.lapides), 'a cadeia começa sem lápide';
  assert banco_central.lapide_contem(array['email:apagada@exemplo.test', 'linkedin:teste-apagada-inventado'])
         = array[false, false], 'sem lápide';
  raise notice 'lapide_contem: sem lápide nenhuma, tudo false';
end $$;

-- 2. Com lápides das duas versões ------------------------------------------------------------------------------------
insert into banco_central.lapides (chave_hash, motivo, versao_hash)
select h, 'eliminacao_lgpd', 1 from unnest(banco_central.hashes_lapide(array['email:apagada@exemplo.test'])) h;
insert into banco_central.lapides (chave_hash, motivo, versao_hash)
values (encode(sha256(convert_to('linkedin:teste-apagada-v0', 'UTF8')), 'hex'), 'pediu_nao_abordar', 0);

do $$
declare b boolean[];
begin
  b := banco_central.lapide_contem(array[
    'email:outra@exemplo.test',              -- sem lápide
    'email:mailto:APAGADA@Exemplo.test',      -- a mesma, com mailto e maiúsculas
    'email:Fulana Apagada <apagada@exemplo.test>',  -- a mesma, com o nome antes
    null, '   ',
    'linkedin:teste-apagada-v0',             -- lápide da versão 0 (sha256 puro)
    'linkedin:teste-outro-v0',
    'apagada@exemplo.test',                  -- sem o prefixo email: não dá para conferir (nula)
    'HUBSPOT:123']);                         -- a lápide guarda hubspot: em minúsculas: nula, nunca "sem lápide"
  assert b is not distinct from array[false, true, true, null, null, true, false, null, null]::boolean[],
    'respostas: ' || coalesce(b::text, '(nula)');
  assert banco_central.lapide_contem('{}') = '{}'::boolean[] and banco_central.lapide_contem(null) = '{}'::boolean[],
    'lista vazia e nula';
  raise notice 'lapide_contem: uma resposta por chave, na ordem, com a normalização e as duas versões do hash';
end $$;

-- 3. Acesso ---------------------------------------------------------------------------------------------------------
do $$
begin
  assert not has_function_privilege('anon', 'banco_central.lapide_contem(text[])', 'execute')
     and not has_function_privilege('authenticated', 'banco_central.lapide_contem(text[])', 'execute')
     and not has_function_privilege('service_role', 'banco_central.lapide_contem(text[])', 'execute')
     and not has_function_privilege('anon', 'cockpit.pessoas_bloqueadas()', 'execute')
     and not has_function_privilege('authenticated', 'cockpit.pessoas_bloqueadas()', 'execute')
     and not has_function_privilege('service_role', 'cockpit.pessoas_bloqueadas()', 'execute'), 'acesso';
  assert (select prosecdef from pg_proc where oid = 'banco_central.lapide_contem(text[])'::regprocedure)
     and not (select prosecdef from pg_proc where oid = 'cockpit.pessoas_bloqueadas()'::regprocedure), 'definer e invoker';
  raise notice 'lapide_contem e pessoas_bloqueadas: sem execute para papel de fora';
end $$;

-- 4. O filtro único nas tabelas reais --------------------------------------------------------------------------------
insert into banco_central.empresas (chave, chave_fraca, nome, icp, porte_faixa) values
 ('linkedin:empresa-filtro-unico', false, 'Empresa Filtro Teste', 'sim', '51-200');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel)
select 'linkedin:' || k, 'Pessoa ' || k, 'CMO', (select id from banco_central.empresas where chave = 'linkedin:empresa-filtro-unico'),
       'https://www.linkedin.com/in/' || k, 'decisor'
from (values ('fu-nao-quero'), ('fu-nao-quero-excluida'), ('fu-nao-excluido'), ('fu-interessada'), ('fu-opt-out'),
             ('fu-sem-pessoa')) v(k);
update banco_central.pessoas set opt_out = true where chave = 'linkedin:fu-opt-out';
insert into banco_central.estrategias (codigo, nome) values ('E-FU', 'Estratégia de teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select id, 'C-FU', 'Cadência de teste' from banco_central.estrategias where codigo = 'E-FU';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, p.id, p.empresa_id, p.chave from banco_central.cadencias c, banco_central.pessoas p
where c.codigo = 'C-FU' and p.chave like 'linkedin:fu-%';
insert into banco_central.respostas (inscricao_id, tipo, interesse)
select i.id, 'humana', v.interesse
from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id
join (values ('linkedin:fu-nao-quero', 'nao'), ('linkedin:fu-nao-quero-excluida', 'nao'),
             ('linkedin:fu-nao-excluido', 'nao'), ('linkedin:fu-interessada', 'interessado')) v(chave, interesse)
  on v.chave = p.chave;
-- o "não quero" da pessoa fu-nao-excluido foi excluído; a inscrição da fu-nao-quero-excluida foi excluída, mas a resposta
-- dela continua valendo
update banco_central.respostas set excluido_em = now()
where inscricao_id = (select i.id from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id
                      where p.chave = 'linkedin:fu-nao-excluido');
update banco_central.inscricoes set excluido_em = now()
where pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:fu-nao-quero-excluida');
-- "não quero" numa inscrição SEM pessoa ligada, com a chave de contato da fu-sem-pessoa (noutra cadência)
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select id, 'C-FU2', 'Cadência de teste 2' from banco_central.estrategias where codigo = 'E-FU';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, null, null, 'linkedin:fu-sem-pessoa' from banco_central.cadencias c where c.codigo = 'C-FU2';
insert into banco_central.respostas (inscricao_id, tipo, interesse)
select i.id, 'humana', 'nao' from banco_central.inscricoes i
join banco_central.cadencias c on c.id = i.cadencia_id
where c.codigo = 'C-FU2' and i.chave_contato = 'linkedin:fu-sem-pessoa';

do $$
declare t text;
begin
  select string_agg(substr(p.chave, 10), ',' order by p.chave) into t
  from banco_central.pessoas p join cockpit.pessoas_bloqueadas() b on b.pessoa_id = p.id
  where p.chave like 'linkedin:fu-%';
  assert t = 'fu-nao-quero,fu-nao-quero-excluida,fu-opt-out,fu-sem-pessoa', 'bloqueadas: ' || coalesce(t, '(nenhuma)');
  raise notice 'pessoas_bloqueadas: "não quero" (também em inscrição excluída e em inscrição sem pessoa, pela chave) e opt-out; o "não quero" excluído e o interessado ficam fora';
end $$;

-- 5. O "não quero" da inscrição do próprio relacionamento (cockpit_7, MOT-523), nas tabelas reais ---------------------
-- os 4 relacionamentos são da fu-interessada, que não está bloqueada; a inscrição é que muda
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, null, null, 'linkedin:fu-solta-' || v.k from banco_central.cadencias c, (values ('nao'), ('controle')) v(k)
where c.codigo = 'C-FU2';
insert into banco_central.respostas (inscricao_id, tipo, interesse)
select i.id, 'humana', case i.chave_contato when 'linkedin:fu-solta-nao' then 'nao' else 'interessado' end
from banco_central.inscricoes i where i.chave_contato in ('linkedin:fu-solta-nao', 'linkedin:fu-solta-controle');
insert into banco_central.estrategias (codigo, nome) values ('E-FU-A', 'a'), ('E-FU-B', 'b'), ('E-FU-C', 'c'), ('E-FU-D', 'd');
insert into banco_central.relacionamentos (pessoa_id, estrategia_id, inscricao_id, contexto)
select p.id, e.id, i.id, v.rotulo
from (values ('E-FU-A', 'linkedin:fu-solta-nao', 'sem pessoa, com não quero'), ('E-FU-B', 'linkedin:fu-nao-quero', 'de outra pessoa, com não quero'),
             ('E-FU-C', 'linkedin:fu-solta-controle', 'controle: sem pessoa'), ('E-FU-D', 'linkedin:fu-interessada', 'controle: a própria')) v(codigo, chave, rotulo)
join banco_central.pessoas p on p.chave = 'linkedin:fu-interessada'
join banco_central.estrategias e on e.codigo = v.codigo
join banco_central.inscricoes i on i.chave_contato = v.chave;

do $$
declare t text;
begin
  select string_agg(r.contexto, '; ' order by r.contexto) into t
  from banco_central.relacionamentos r join cockpit.relacionamentos_bloqueados() b on b.relacionamento_id = r.id;
  assert t = 'de outra pessoa, com não quero; sem pessoa, com não quero', 'relacionamentos bloqueados: ' || coalesce(t, '(nenhum)');
  raise notice 'relacionamentos_bloqueados: "não quero" na própria inscrição, sem pessoa ou de outra pessoa; os controles ficam fora';
end $$;
