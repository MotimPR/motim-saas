-- Ensaio da migração saas_sinais_1 (MOT-556) sobre a cadeia de migrações do banco central. Só dados INVENTADOS. Quem
-- chama é o ensaio.py. Tudo numa transação que é desfeita no fim; a última linha devolve o resultado de cada caso.
--
--   g1  a função: definer, stable, search_path vazio, fuso de São Paulo, execute só para authenticated; anon e
--       authenticated seguem sem select em empresas, pessoas, sinais e nas duas visões lidas, e sem a pessoas_bloqueadas()
--   g2  anon e service_role não executam (42501); sem login, conta de fora e membro desativado recebem zero linhas
--   e1  as empresas: prospecção sem cliente nem ex-cliente, negociação aberta de qualquer porte, e mais nenhuma
--   e2  as chaves do JSON são as do topo da migração, nem uma a mais
--   e3  mudar toda outra coluna das tabelas lidas, ou pôr e-mail e trecho nas vizinhas, não muda a saída, e a frase-sentinela
--       não aparece
--   e4  campo vazio sai nulo; setor e porte saem como estão no banco
--   s1  só sinal válido: sem código, excluído, descartado, expirado e vencido ficam fora; o que vence hoje entra
--   s2  "hoje" é o dia de São Paulo, seja qual for o fuso da sessão. Limite: um dia preso em UTC só seria pego com o
--       ensaio rodando entre 21h e 24h de São Paulo, quando os dois dias são diferentes
--   s3  a ordem: sinal mais recente, depois as sem sinal, pelo nome; e os sinais do mais novo para o mais antigo
--   s4  sinal só da empresa tem pessoa nula; o cargo é o do sinal e, sem ele, o da pessoa
--   s5  sinal de empresa que não é monitorada não aparece nem conta
--   l1  LGPD: opt-out, exclusão marcada, os três bloqueios do histórico e "não quero" (com e sem pessoa ligada) não
--       aparecem nem contam, e a empresa continua na lista
--   l2  quem é bloqueado depois some na leitura seguinte
--   l3  pessoa apagada pela apagar_pessoa_lgpd (com lápide) some, e a empresa continua
--   c1  as contagens batem com um SELECT direto nas tabelas e com a lista
--   v1  sem empresa monitorada, as três listas saem vazias, não nulas
begin;
create temp table res (k text primary key, v text);
create function pg_temp.ok(p text, c boolean, d text default '') returns void language sql as $$
  insert into res values (p, case when coalesce(c, false) then 'ok' else 'FALHOU: ' || left(coalesce(d, 'nulo'), 700) end)
  on conflict (k) do update set v = case when res.v = 'ok' then excluded.v else res.v end $$;
create function pg_temp.dono() returns void language plpgsql as $$ begin perform set_config('role', 'none', true); end $$;
create function pg_temp.sou(p uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', case when p is null then '' else jsonb_build_object('sub', p)::text end, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.linhas(p uuid) returns bigint language plpgsql as $$
declare n bigint;
begin perform pg_temp.sou(p); select count(*) into n from cockpit.ler_sinais(); perform pg_temp.dono(); return n;
exception when others then perform pg_temp.dono(); return -1; end $$;
create function pg_temp.ler() returns jsonb language plpgsql as $$
declare j jsonb;
begin
  perform pg_temp.sou('00000000-0000-4000-8000-0000000000a1');
  select x.sinais into strict j from cockpit.ler_sinais() x;
  perform pg_temp.dono();
  return j;
exception when others then   -- a leitura que falha derruba os casos, não o ensaio
  perform pg_temp.dono();
  return jsonb_build_object('erro', sqlerrm);
end $$;
create function pg_temp.erro(papel text) returns text language plpgsql as $$
begin
  perform set_config('role', papel, true);
  perform * from cockpit.ler_sinais();
  perform pg_temp.dono();
  return null;
exception when others then
  perform pg_temp.dono();
  return sqlstate;
end $$;
-- a empresa e os nomes das pessoas dos sinais dela, na ordem da saída ('-' = sinal só da empresa); nulo = não está
create function pg_temp.de(j jsonb, empresa text) returns text language sql as $$
  select (select coalesce(string_agg(coalesce(s.v #>> '{pessoa,nome}', '-'), ',' order by s.o), '')
          from jsonb_array_elements(e.v -> 'sinais') with ordinality s(v, o))
  from jsonb_array_elements(j -> 'empresas') e(v) where e.v ->> 'nome' = empresa limit 1 $$;
create function pg_temp.uma(j jsonb, empresa text) returns jsonb language sql as $$
  select e from jsonb_array_elements(j -> 'empresas') e where e ->> 'nome' = empresa limit 1 $$;
create function pg_temp.nomes(j jsonb) returns text language sql as $$
  select string_agg(coalesce(e.v ->> 'nome', '(nulo)'), ',' order by e.o)
  from jsonb_array_elements(j -> 'empresas') with ordinality e(v, o) $$;

insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-4000-8000-0000000000a1', 'ana.inventada@motim.cc', now()),
  ('00000000-0000-4000-8000-0000000000d1', 'desativada.inventada@motim.cc', now()),
  ('00000000-0000-4000-8000-0000000000f1', 'fora@exemplo.test', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id::text like '00000000-0000-4000-8000-0000000000%';

-- a cadeia não pode trazer empresa que passe no recorte: v1
do $$ declare j jsonb := pg_temp.ler(); begin
  perform pg_temp.ok('v1', j -> 'empresas' = '[]' and j -> 'contagens' = '{"por_grupo": [], "por_sinal": []}', j::text);
end $$;

-- As empresas. beta e caju em minúscula: a ordem pelo nome não vê a caixa.
insert into banco_central.empresas (chave, nome, icp, situacao_hubspot, setor, porte_faixa)
select 'nome:SENTINELA ' || n, n, icp, sit, setor, porte from (values
  ('Alfa', 'sim', null, 'Energia', '51-200'), ('beta', 'sim', 'nenhuma', null, null), ('Gama', 'sim', 'lead', '  ', '51-500'),
  ('Delta', 'sim', 'negociacao_perdida', 'Moda', 'fora_51_500_ou_sem_dado'), ('Zeta', 'sim', null, 'Saúde', '201-500'),
  ('Aberta', 'nao_mais_1000', 'negociacao_aberta', 'Varejo', '10001+'), ('Aberta Sim', 'sim', 'negociacao_aberta', null, null),
  ('Aberta Sem Icp', null, 'negociacao_aberta', null, null),
  ('Cliente', 'sim', 'cliente', null, null), ('Ex Cliente', 'sim', 'ex_cliente', null, null),
  ('Pequena', 'nao_ate_50', null, null, null), ('Sem Icp', null, 'lead', null, null), ('caju', 'sim', null, null, null)) v(n, icp, sit, setor, porte);
create function pg_temp.emp(n text) returns bigint language sql as $$ select id from banco_central.empresas where nome = n $$;
insert into banco_central.pessoas (chave, nome, cargo, linkedin_url)
select 'linkedin:sentinela-' || lower(k), k, 'Cargo da pessoa ' || k, 'https://www.linkedin.com/in/perfil-inventado-' || lower(k) || '/'
from unnest(array['Ok', 'Dois', 'Tres', 'Quatro', 'Vence', 'Opt', 'Marcada', 'Descadastro', 'Recusou', 'Eliminada', 'Nao', 'NaoSolta', 'Depois',
                  'Apagada', 'Vazia', 'Invalida', 'Valida']) k;
create function pg_temp.pes(n text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 'linkedin:sentinela-' || lower(n) $$;
create function pg_temp.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
-- c1: grupo sem nenhum sinal continua na contagem
do $$ declare j jsonb := pg_temp.ler(); begin
  perform pg_temp.ok('c1', j #> '{contagens,por_grupo}' = '[{"grupo": "negociacao", "empresas": 3, "com_sinal": 0, "sem_sinal": 3}, {"grupo": "prospeccao", "empresas": 6, "com_sinal": 0, "sem_sinal": 6}]', 'sem sinal: ' || (j ->> 'contagens'));
end $$;
-- o sinal: data e validade em dias a partir de hoje
create function pg_temp.sinal(e text, p text, d int, v int, sit text default 'novo', cod text default 'S01', det jsonb default '{}') returns bigint language sql as $$
  insert into banco_central.sinais (tipo, fonte, empresa_id, pessoa_id, data, valido_ate, situacao, codigo_sinal, subtipo, detalhes,
    evidencia_trecho, evidencia_url, classificacao_origem, confianca, pontos, chave_dedup, motivo_descarte)
  values ('troca_cargo', 'manual', pg_temp.emp(e), pg_temp.pes(p), pg_temp.hoje() + d, pg_temp.hoje() + v, sit, cod, 'mesmo_setor',
    det || '{"empresa_anterior": "SENTINELA"}', 'SENTINELA trecho', 'https://prova.exemplo.test/' || coalesce(p, 'empresa'), 'dito', 'alta', 20,
    'SENTINELA ' || gen_random_uuid(), 'SENTINELA motivo') returning id $$;
select pg_temp.sinal('Zeta', 'Ok', -10, 80, det => '{"cargo_novo": "CMO do sinal"}'),
       pg_temp.sinal('Alfa', 'Dois', -20, 70), pg_temp.sinal('Alfa', 'Tres', -5, 15), pg_temp.sinal('Alfa', null, -30, 60, 'registrado', 'S10'),
       pg_temp.sinal('beta', 'Vence', -90, 0), pg_temp.sinal('Aberta', 'Quatro', -10, 80),
       pg_temp.sinal('Cliente', 'Ok', -1, 80), pg_temp.sinal('Ex Cliente', 'Ok', -1, 80), pg_temp.sinal('Pequena', 'Ok', -1, 80) \g /dev/null

-- g: acesso
select pg_temp.ok('g1', count(*) = 1 and bool_and(p.prosecdef and p.provolatile = 's'
    and p.proconfig = array['search_path=""', 'TimeZone=America/Sao_Paulo']
    and (select array_agg(distinct a.grantee::regrole::text order by a.grantee::regrole::text) from aclexplode(p.proacl) a) = array['authenticated', 'postgres']),
    string_agg(p.proconfig::text || ' ' || p.proacl::text, '; '))
from pg_proc p where p.pronamespace = 'cockpit'::regnamespace and p.proname = 'ler_sinais';
select pg_temp.ok('g1', not has_schema_privilege(r, 'banco_central', 'usage') and not has_table_privilege(r, 'banco_central.' || t, 'select')
    and not has_function_privilege(r, 'cockpit.pessoas_bloqueadas()', 'execute'), r || ' lê ' || t)
from unnest(array['anon', 'authenticated']) r, unnest(array['v_pool_icp', 'v_sinais_ativos', 'sinais', 'empresas', 'pessoas']) t;
select pg_temp.ok('g2', pg_temp.erro(r) = '42501', r || ' executou') from unnest(array['anon', 'service_role']) r;
do $$ begin
  perform pg_temp.ok('g2', pg_temp.linhas('00000000-0000-4000-8000-0000000000d1') = 1, 'a conta do domínio deveria ler');
  insert into saas.membros (email, nome, ativo) values ('desativada.inventada@motim.cc', 'Desativada Inventada', false);
  perform pg_temp.ok('g2', pg_temp.linhas('00000000-0000-4000-8000-0000000000d1') = 0, 'membro desativado leu');
  perform pg_temp.ok('g2', pg_temp.linhas('00000000-0000-4000-8000-0000000000f1') = 0, 'conta de fora leu');
  perform pg_temp.ok('g2', pg_temp.linhas(null) = 0, 'sem login leu');
end $$;

-- e, s: a lista
do $$
declare j jsonb := pg_temp.ler(); h date := pg_temp.hoje(); x jsonb; t text; f text; q record;
begin
  perform pg_temp.ok('e1', (select string_agg((e ->> 'nome') || ':' || (e ->> 'grupo'), ',' order by e ->> 'nome' collate "C") from jsonb_array_elements(j -> 'empresas') e)
    = 'Aberta:negociacao,Aberta Sem Icp:negociacao,Aberta Sim:negociacao,Alfa:prospeccao,Delta:prospeccao,Gama:prospeccao,Zeta:prospeccao,beta:prospeccao,caju:prospeccao', pg_temp.nomes(j));
  perform pg_temp.ok('e2', j ->> 'versao' = 'sinais_1' and j ->> 'dia' = h::text
    and (select array_agg(k order by k) from jsonb_object_keys(j) k) = array['contagens', 'dia', 'empresas', 'versao']
    and (select array_agg(k order by k) from jsonb_object_keys(j -> 'contagens') k) = array['por_grupo', 'por_sinal']
    and (select array_agg(distinct k order by k) from jsonb_array_elements(j #> '{contagens,por_grupo}') g, jsonb_object_keys(g) k) = array['com_sinal', 'empresas', 'grupo', 'sem_sinal']
    and (select array_agg(distinct k order by k) from jsonb_array_elements(j #> '{contagens,por_sinal}') g, jsonb_object_keys(g) k) = array['codigo', 'empresas', 'sinais']
    and (select bool_and((select array_agg(k order by k) from jsonb_object_keys(e) k) = array['grupo', 'nome', 'porte', 'setor', 'sinais']) from jsonb_array_elements(j -> 'empresas') e)
    and (select bool_and((select array_agg(k order by k) from jsonb_object_keys(s) k) = array['codigo', 'data', 'evidencia', 'pessoa', 'subtipo', 'valido_ate'])
           from jsonb_array_elements(j -> 'empresas') e, jsonb_array_elements(e -> 'sinais') s)
    and (select bool_and((select array_agg(k order by k) from jsonb_object_keys(s -> 'pessoa') k) = array['cargo', 'linkedin', 'nome'])
           from jsonb_array_elements(j -> 'empresas') e, jsonb_array_elements(e -> 'sinais') s where s -> 'pessoa' <> 'null'), j::text);
  perform pg_temp.ok('e4', pg_temp.uma(j, 'Delta') - 'sinais' - 'grupo' = '{"nome": "Delta", "setor": "Moda", "porte": "fora_51_500_ou_sem_dado"}'
    and pg_temp.uma(j, 'Gama') - 'sinais' - 'grupo' = '{"nome": "Gama", "setor": null, "porte": "51-500"}'
    and pg_temp.uma(j, 'beta') - 'sinais' - 'grupo' = '{"nome": "beta", "setor": null, "porte": null}', j::text);
  -- Alfa (5 dias) antes de Zeta e Aberta (10 dias, pelo nome) e de beta (90); depois as sem sinal pelo nome, sem ver a caixa
  perform pg_temp.ok('s3', pg_temp.nomes(j) = 'Alfa,Aberta,Zeta,beta,Aberta Sem Icp,Aberta Sim,caju,Delta,Gama' and pg_temp.de(j, 'Alfa') = 'Tres,Dois,-', pg_temp.nomes(j) || ' ' || pg_temp.de(j, 'Alfa'));
  x := pg_temp.uma(j, 'Alfa') #> '{sinais,2}';
  perform pg_temp.ok('s4', x = jsonb_build_object('codigo', 'S10', 'subtipo', 'mesmo_setor', 'data', h - 30, 'valido_ate', h + 60, 'evidencia', 'https://prova.exemplo.test/empresa', 'pessoa', null), x::text);
  x := pg_temp.uma(j, 'Zeta') #> '{sinais,0}';
  perform pg_temp.ok('s4', x = jsonb_build_object('codigo', 'S01', 'subtipo', 'mesmo_setor', 'data', h - 10, 'valido_ate', h + 80, 'evidencia', 'https://prova.exemplo.test/Ok',
    'pessoa', jsonb_build_object('nome', 'Ok', 'cargo', 'CMO do sinal', 'linkedin', 'https://www.linkedin.com/in/perfil-inventado-ok/')), x::text);
  x := pg_temp.uma(j, 'Aberta') #> '{sinais,0,pessoa}';
  perform pg_temp.ok('s4', x ->> 'cargo' = 'Cargo da pessoa Quatro', x::text);
  perform pg_temp.ok('s5', pg_temp.nomes(j) !~ 'Cliente|Pequena' and j #> '{contagens,por_sinal}' = '[{"codigo": "S01", "sinais": 5, "empresas": 4}, {"codigo": "S10", "sinais": 1, "empresas": 1}]', j ->> 'contagens');

  -- s1: um sinal inválido por motivo na Delta e na Gama, que seguem sem sinal; depois um válido em cada situação
  perform pg_temp.sinal('Delta', 'Invalida', -1, 80, 'descartado'), pg_temp.sinal('Delta', 'Invalida', -1, 80, 'expirado'),
          pg_temp.sinal('Delta', 'Invalida', -91, -1), pg_temp.sinal('Gama', 'Invalida', -1, 80), pg_temp.sinal('Gama', 'Invalida', -2, 80);
  update banco_central.sinais set excluido_em = now() where empresa_id = pg_temp.emp('Gama') and data = h - 1;
  update banco_central.sinais set codigo_sinal = null where empresa_id = pg_temp.emp('Gama') and data = h - 2;
  x := pg_temp.ler();
  perform pg_temp.ok('s1', x = j and pg_temp.de(x, 'Delta') = '' and pg_temp.de(x, 'beta') = 'Vence', pg_temp.de(x, 'Delta') || ' ' || pg_temp.de(x, 'Gama') || ' ' || pg_temp.de(x, 'beta'));
  set local session_replication_role = 'replica';   -- 'aprovado' e 'enviado' pedem rascunho aprovado: aqui só a leitura importa
  perform pg_temp.sinal('Aberta Sim', 'Valida', -1, 80, sit) from unnest(array['novo', 'registrado', 'acompanhar', 'rascunho', 'em_revisao', 'aprovado', 'ajustar', 'enviado']) sit;
  set local session_replication_role = 'origin';
  x := pg_temp.ler();
  perform pg_temp.ok('s1', jsonb_array_length(pg_temp.uma(x, 'Aberta Sim') -> 'sinais') = 8, pg_temp.de(x, 'Aberta Sim'));
  set local session_replication_role = 'replica';
  delete from banco_central.sinais where empresa_id = pg_temp.emp('Aberta Sim');
  set local session_replication_role = 'origin';

  -- s2: em qualquer hora do dia, um destes dois fusos está em outra data que não a de São Paulo
  foreach t in array array['Pacific/Kiritimati', 'Etc/GMT+12', 'UTC'] loop
    perform set_config('timezone', t, true);
    x := pg_temp.ler();
    perform pg_temp.ok('s2', x = j and current_setting('timezone') = t, t || ' ' || (x ->> 'dia') || ' ' || pg_temp.de(x, 'beta') || ' ' || pg_temp.de(x, 'Delta'));
  end loop;

  -- e4: campos da pessoa e do sinal vazios (sem gatilho: o do banco troca o nome em branco por um aviso)
  set local session_replication_role = 'replica';
  update banco_central.pessoas set nome = ' ', cargo = '', linkedin_url = ' ' where id = pg_temp.pes('Vazia');
  set local session_replication_role = 'origin';
  perform pg_temp.sinal('Gama', 'Vazia', -3, 80, det => '{"cargo_novo": " "}');
  update banco_central.sinais set evidencia_url = ' ', subtipo = null where pessoa_id = pg_temp.pes('Vazia');
  x := pg_temp.uma(pg_temp.ler(), 'Gama') -> 'sinais';
  perform pg_temp.ok('e4', x = jsonb_build_array(jsonb_build_object('codigo', 'S01', 'subtipo', null, 'data', h - 3, 'valido_ate', h + 80, 'evidencia', null,
    'pessoa', '{"nome": null, "cargo": null, "linkedin": null}'::jsonb)), x::text);
  set local session_replication_role = 'replica';
  delete from banco_central.sinais where pessoa_id = pg_temp.pes('Vazia');
  set local session_replication_role = 'origin';
end $$;

-- l: LGPD e "não quero", variando o grupo, o código e a situação do sinal. Na Delta (prospecção) e na Aberta (negociação), que
-- seguem na lista; a Depois divide a Gama com a Dois
insert into banco_central.estrategias (codigo, nome) values ('E-SINAIS', 'SENTINELA');
insert into banco_central.cadencias (estrategia_id, codigo, nome) select id, 'C-SINAIS', 'SENTINELA' from banco_central.estrategias where codigo = 'E-SINAIS';
create function pg_temp.nao_quero(pessoa bigint, chave text) returns void language sql as $$
  with i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato)
             select id, pessoa, chave from banco_central.cadencias where codigo = 'C-SINAIS' returning id)
  insert into banco_central.respostas (inscricao_id, tipo, resumo, interesse) select id, 'humana', 'SENTINELA', 'nao' from i $$;
do $$
declare j jsonb := pg_temp.ler(); x jsonb; k text; b text;
begin
  update banco_central.pessoas set opt_out = true where id = pg_temp.pes('Opt');
  update banco_central.pessoas set excluido_motivo = 'SENTINELA' where id = pg_temp.pes('Marcada');
  foreach k in array array['Descadastro:descadastro', 'Recusou:recusou_comunicacao', 'Eliminada:eliminacao_lgpd'] loop
    insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio)
    values ('pipedrive', 'SENTINELA ' || k, 'linkedin:sentinela-' || lower(split_part(k, ':', 1)), split_part(k, ':', 2));
  end loop;
  perform pg_temp.nao_quero(pg_temp.pes('Nao'), 'linkedin:sentinela-nao');
  perform pg_temp.nao_quero(null, 'linkedin:sentinela-naosolta');   -- inscrição sem pessoa: a pessoas_bloqueadas() passa a devolver um id nulo
  perform pg_temp.ok('l1', (select count(*) from cockpit.pessoas_bloqueadas()) = 8
    and exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id is null), 'o ensaio não montou os 7 bloqueados e o id nulo');
  foreach k in array array['Opt', 'Marcada', 'Descadastro', 'Recusou', 'Eliminada', 'Nao', 'NaoSolta'] loop
    perform pg_temp.sinal(case when k in ('Opt', 'Nao') then 'Aberta' else 'Delta' end, k, -1, 80,
      case when k in ('Opt', 'Marcada') then 'registrado' else 'novo' end, case when k in ('Opt', 'Recusou') then 'S10' else 'S01' end);
    x := pg_temp.ler();
    perform pg_temp.ok('l1', x = j and x::text !~* ('"' || k || '"|/' || k || '"|inventado-' || k || '/'), k || ' apareceu ou contou: ' || pg_temp.de(x, 'Delta') || ' ' || (x ->> 'contagens'));
  end loop;

  perform pg_temp.sinal('Gama', 'Dois', -40, 50), pg_temp.sinal('Gama', 'Depois', -1, 80);
  x := pg_temp.ler();
  perform pg_temp.ok('l2', pg_temp.de(x, 'Gama') = 'Depois,Dois', pg_temp.de(x, 'Gama'));
  update banco_central.pessoas set opt_out = true where id = pg_temp.pes('Depois');
  x := pg_temp.ler();
  perform pg_temp.ok('l2', pg_temp.de(x, 'Gama') = 'Dois' and pg_temp.nomes(x) like 'Alfa,Aberta,Zeta,Gama,beta,%', pg_temp.de(x, 'Gama') || ' ' || pg_temp.nomes(x));

  j := x;
  perform pg_temp.sinal('Delta', 'Apagada', -2, 80);
  perform pg_temp.ok('l3', pg_temp.de(pg_temp.ler(), 'Delta') = 'Apagada', 'antes de apagar deveria aparecer');
  perform banco_central.apagar_pessoa_lgpd(pg_temp.pes('Apagada'), 'pedido do titular', 'ensaio');
  perform pg_temp.ok('l3', pg_temp.ler() = j and banco_central.tem_lapide(array['linkedin:sentinela-apagada']), pg_temp.de(pg_temp.ler(), 'Delta'));
end $$;

-- c1: um SELECT direto nas tabelas, sem as visões da função, e a soma da própria lista
do $$
declare j jsonb := pg_temp.ler(); g jsonb; s jsonb; lg jsonb; ls jsonb;
begin
  with e as (select id, case when situacao_hubspot = 'negociacao_aberta' then 'negociacao' else 'prospeccao' end grupo from banco_central.empresas
             where situacao_hubspot = 'negociacao_aberta' or (icp = 'sim' and coalesce(situacao_hubspot, '') not in ('cliente', 'ex_cliente'))),
       v as (select x.codigo_sinal, x.empresa_id from banco_central.sinais x join e on e.id = x.empresa_id
             where x.codigo_sinal is not null and x.excluido_em is null and x.situacao not in ('descartado', 'expirado') and x.valido_ate >= pg_temp.hoje()
               and not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = x.pessoa_id))
  select (select jsonb_agg(jsonb_build_object('grupo', y.grupo, 'empresas', y.n, 'com_sinal', y.c, 'sem_sinal', y.n - y.c) order by y.grupo)
            from (select grupo, count(*) n, count(*) filter (where id in (select empresa_id from v)) c from e group by 1) y),
         (select jsonb_agg(jsonb_build_object('codigo', y.codigo_sinal, 'sinais', y.n, 'empresas', y.c) order by y.codigo_sinal)
            from (select codigo_sinal, count(*) n, count(distinct empresa_id) c from v group by 1) y) into g, s;
  select (select jsonb_agg(jsonb_build_object('grupo', y.grupo, 'empresas', y.n, 'com_sinal', y.c, 'sem_sinal', y.n - y.c) order by y.grupo)
            from (select e ->> 'grupo' grupo, count(*) n, count(*) filter (where e -> 'sinais' <> '[]') c from jsonb_array_elements(j -> 'empresas') e group by 1) y),
         (select jsonb_agg(jsonb_build_object('codigo', y.cod, 'sinais', y.n, 'empresas', y.c) order by y.cod)
            from (select x ->> 'codigo' cod, count(*) n, count(distinct e ->> 'nome') c from jsonb_array_elements(j -> 'empresas') e, jsonb_array_elements(e -> 'sinais') x group by 1) y) into lg, ls;
  perform pg_temp.ok('c1', j #> '{contagens,por_grupo}' = g and j #> '{contagens,por_sinal}' = s, 'função ' || (j ->> 'contagens') || ' select ' || g::text || s::text);
  perform pg_temp.ok('c1', lg = g and ls = s and s = '[{"codigo": "S01", "sinais": 6, "empresas": 5}, {"codigo": "S10", "sinais": 1, "empresas": 1}]', 'lista ' || lg::text || ls::text);
end $$;

-- e3: toda outra coluna das tabelas lidas muda, e a saída tem de ficar igual. Ficam como estão as colunas que saem, as que
-- decidem o recorte, a chave e o perfil da pessoa (casam o histórico) e os ids. A Vazia entra com cargo, perfil, prova e subtipo
-- vazios, para um campo vazio não poder cair para outra coluna.
do $$
declare j jsonb; x jsonb; c record; mudou int := 0; presas text[] := '{}';
begin
  set local session_replication_role = 'replica';   -- sem gatilho: nada normaliza a sentinela
  perform pg_temp.sinal('Delta', 'Vazia', -1, 80);
  update banco_central.sinais set evidencia_url = null, subtipo = null where pessoa_id = pg_temp.pes('Vazia');
  j := pg_temp.ler();
  for c in select table_name t, column_name n, data_type d from information_schema.columns
           where table_schema = 'banco_central' and is_generated = 'NEVER' and is_identity = 'NO' and table_name in ('empresas', 'pessoas', 'sinais')
             and (table_name, column_name) not in (('empresas', 'nome'), ('empresas', 'setor'), ('empresas', 'porte_faixa'), ('empresas', 'icp'), ('empresas', 'situacao_hubspot'),
               ('pessoas', 'nome'), ('pessoas', 'cargo'), ('pessoas', 'linkedin_url'), ('pessoas', 'chave'), ('pessoas', 'opt_out'), ('pessoas', 'excluido_motivo'),
               ('sinais', 'pessoa_id'), ('sinais', 'empresa_id'), ('sinais', 'data'), ('sinais', 'valido_ate'), ('sinais', 'codigo_sinal'), ('sinais', 'subtipo'),
               ('sinais', 'evidencia_url'), ('sinais', 'situacao'), ('sinais', 'excluido_em')) loop
    begin
      execute format('update banco_central.%I set %I = %s', c.t, c.n, case
        when c.n = 'detalhes' then $q$ detalhes || '{"cargo_anterior": "SENTINELA", "empresa_anterior": "SENTINELA"}' $q$
        when c.d = 'text' then $q$ 'SENTINELA ' || id $q$ when c.d = 'ARRAY' then $q$ array['SENTINELA'] $q$
        when c.d = 'boolean' then 'true' when c.d = 'date' then $q$ '1999-09-09' $q$ when c.d like 'timestamp%' then $q$ '1999-09-09' $q$ else '77' end);
      mudou := mudou + 1;
    exception when check_violation or not_null_violation then presas := presas || (c.t || '.' || c.n);
    end;
  end loop;
  -- as presas têm lista fechada de valores no banco: mudam para outro valor da lista
  update banco_central.pessoas set relacao_ceo = 'conhecido', papel = 'ponte', contexto = 'imprensa', area = 'outra', grau_ceo = '3', direito_usp_epoca = 'antes';
  update banco_central.sinais set tipo = 'outro', fonte = 'apollo', confianca = 'baixa', classificacao_origem = 'inferido';
  -- e o e-mail e o trecho que moram nas tabelas vizinhas
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem) select id, 'email', 'sentinela-' || id || '@exemplo.test', 'ensaio' from banco_central.pessoas;
  insert into banco_central.sinal_evidencias (sinal_id, fonte, url, trecho) select id, 'manual', 'https://sentinela.exemplo.test/' || id, 'SENTINELA' from banco_central.sinais;
  set local session_replication_role = 'origin';
  x := pg_temp.ler();
  perform pg_temp.ok('e3', x = j and x::text !~* 'sentinela' and mudou >= 50, format('mudou %s, presas %s, igual %s', mudou, presas, x = j));
end $$;

select 'ENSAIO saas_sinais_1: ' || jsonb_object_agg(k, v)::text from res;
rollback;
