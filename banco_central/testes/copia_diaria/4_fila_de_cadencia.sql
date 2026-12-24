-- MOT-560 (repositorio_20): a aba de fila que alimenta uma cadência. Cada linha com toque anotado vira inscrição, toque
-- com sinal_id e resposta, sem contar duas vezes, sem adivinhar e sem guardar o texto. Roda sobre a cadeia inteira de
-- migrações, num banco descartável. Só dado inventado.
--
-- O roda.sh passa em MIGRACAO_20 o caminho da migração: o cadastro da aba (parte 4) é executado do arquivo de verdade,
-- porque na cadeia vazia a cadência do S01 ainda não existe (ela nasce da cópia diária, como em produção).
\set ON_ERROR_STOP on
\set cadastro `sed -n '/^-- 4\. A aba/,/^-- 5\. /p' "$MIGRACAO_20"`

-- 1. A leitura do texto ---------------------------------------------------------------------------------------------
do $t$
declare
  c_passos constant jsonb := '[{"rotulo": "Convite de conexão", "toque_n": 0, "canal": "LinkedIn"},
    {"rotulo": "LinkedIn 1", "toque_n": 1, "canal": "LinkedIn"}, {"rotulo": "E-mail 1", "toque_n": 2, "canal": "E-mail"}]';
  c record; r record; v_n int; v_ruim text;
begin
  -- (texto, hoje, tipo esperado, dia esperado, toque esperado)
  for c in select * from (values
    ('10/12 · Convite de conexão enviado',        date '2026-12-24', 'toque',         date '2026-12-10', 0),
    ('14/12 · LinkedIn 1 enviada',                date '2026-12-24', 'toque',         date '2026-12-14', 1),
    ('  9/2 ·  linkedin 1  ENVIADO, com nota',    date '2026-12-24', 'toque',         date '2026-02-09', 1),
    ('14/12 · Email 1 enviado',                   date '2026-12-24', 'toque',         date '2026-12-14', 2),
    ('14/12/2025 · E-mail 1 enviado',             date '2026-12-24', 'toque',         date '2025-12-14', 2),
    ('24/12 · LinkedIn 1 enviado',                date '2026-12-24', 'toque',         date '2026-12-24', 1),
    ('28/12 · LinkedIn 1 enviado',                date '2027-01-04', 'toque',         date '2026-12-28', 1),
    ('29/02 · LinkedIn 1 enviado',                date '2028-03-10', 'toque',         date '2028-02-29', 1),
    ('14/12 · LinkedIn 1 não enviado',            date '2026-12-24', 'nao_enviado',   date '2026-12-14', 1),
    ('31/02 · LinkedIn 1 enviado',                date '2026-12-24', 'data_invalida', null,              1),
    ('14/13 · LinkedIn 1 enviado',                date '2026-12-24', 'data_invalida', null,              1),
    ('00/00 · LinkedIn 1 enviado',                date '2026-12-24', 'data_invalida', null,              1),
    ('25/12/2026 · LinkedIn 1 enviado',           date '2026-12-24', 'data_invalida', null,              1),
    ('14/12/0000 · LinkedIn 1 enviado',           date '2026-12-24', 'data_invalida', null,              1),
    ('14/12 · WhatsApp 1 enviado',                date '2026-12-24', 'parecido',      date '2026-12-14', null),
    ('14/12 · LinkedIn 11 enviado',               date '2026-12-24', 'parecido',      date '2026-12-14', null),
    ('LinkedIn 1 enviado em 14/12',               date '2026-12-24', 'parecido',      null,              null),
    ('14/12 - LinkedIn 1 enviado',                date '2026-12-24', 'parecido',      null,              null),
    ('14/12 · LinkedIn 1',                        date '2026-12-24', 'outra',         date '2026-12-14', null),
    ('16/12 · Respondeu que volta em janeiro',    date '2026-12-24', 'outra',         date '2026-12-16', null),
    ('Retirar da cadência',                       date '2026-12-24', 'outra',         null,              null)
  ) v(texto, hoje, tipo, dia, toque_n) loop
    select count(*) into v_n from banco_central.fila_le_observacao(c.texto, c_passos, c.hoje);
    select * into r from banco_central.fila_le_observacao(c.texto, c_passos, c.hoje);
    if v_n is distinct from 1 or r.tipo is distinct from c.tipo or r.dia is distinct from c.dia or r.toque_n is distinct from c.toque_n::smallint then
      raise exception 'FALHOU leitura de "%": veio % % %, esperado % % %', c.texto, r.tipo, r.dia, r.toque_n, c.tipo, c.dia, c.toque_n;
    end if;
  end loop;
  -- várias linhas: a ordem é a do texto, a linha vazia não conta, e a quebra do Windows e o espaço duro não atrapalham
  select string_agg(ordem || ':' || tipo || ':' || coalesce(toque_n::text, '-'), ' ' order by ordem) into v_ruim
    from banco_central.fila_le_observacao(E'10/12 · Convite de conexão enviado\r\n\r\n14/12' || chr(160) || E'· LinkedIn 1 enviado\nconversa', c_passos, date '2026-12-24');
  if v_ruim is distinct from '1:toque:0 2:toque:1 3:outra:-' then raise exception 'FALHOU leitura de várias linhas: %', v_ruim; end if;
  if exists (select 1 from banco_central.fila_le_observacao(null, c_passos, date '2026-12-24')) then raise exception 'FALHOU leitura de texto nulo'; end if;
  raise notice 'leitura: 21 linhas soltas e o texto de várias linhas';
end $t$;

-- 2. A cadência nasce da cópia diária, com uma pessoa que só está na Copies; depois, o cadastro da aba -----------------
create function pg_temp.carga(p_inscricoes jsonb, p_dia text) returns jsonb language sql as $$
  select banco_central.carga_central_diaria(jsonb_build_object(
    'estrategias', jsonb_build_array(jsonb_build_object('codigo', 'sinais_novas_liderancas_marketing', 'nome', 'Sinais de teste',
                     'situacao', 'em_andamento', 'aba_central', 'Aba Copies de teste')),
    'abas_lidas', '["Aba Copies de teste"]'::jsonb, 'fotos', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', 'sinais_novas_liderancas_marketing', 'cadencia_padrao', 'Cadência de teste',
              'copies', '[]'::jsonb, 'inscricoes', p_inscricoes))), 'teste MOT-560 ' || p_dia) $$;
create function pg_temp.contato(p_k text, p_andamento text, p_toques jsonb, p_perfil boolean default true) returns jsonb language sql as $$
  select jsonb_build_object('cadencia', 'Cadência de teste', 'nome', 'Pessoa Teste ' || p_k, 'empresa', 'Empresa Teste ' || p_k, 'andamento', p_andamento,
    'slug', case when p_perfil then 'pessoa-teste-' || lower(p_k) end,
    'linkedin_url', case when p_perfil then 'https://www.linkedin.com/in/pessoa-teste-' || lower(p_k) end,
    'ref', 'Aba Copies de teste!' || p_k, 'toques', p_toques) $$;
create function pg_temp.toque(p_n int, p_dia date, p_resposta text default null) returns jsonb language sql as $$
  select jsonb_build_object('toque_n', p_n, 'nome', 'Toque ' || p_n, 'canal', 'LinkedIn', 'texto', 'Texto da copy', 'envio', 'enviado',
    'enviado_em', p_dia, 'ref', 'Aba Copies de teste!T' || p_n)
    || case when p_resposta is null then '{}'::jsonb
            else jsonb_build_object('resposta', jsonb_build_object('texto', p_resposta, 'data', p_dia + 1)) end $$;
-- o dia de hoje em São Paulo menos n, no jeito que a pessoa escreve
create function pg_temp.dia(n int) returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date - n $$;
create function pg_temp.dm(n int) returns text language sql as $$ select to_char(pg_temp.dia(n), 'DD/MM') $$;
create function pg_temp.linha(p_k text, p_andamento text, p_obs text default '', p_primeiro text default '', p_id text default '', p_link text default null)
returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'campos', jsonb_build_object('andamento', p_andamento, 'observacao', p_obs, 'primeiro_toque', p_primeiro,
    'linkedin', coalesce(p_link, 'https://www.linkedin.com/in/pessoa-teste-' || lower(p_k)))) $$;
create function pg_temp.insc(p_k text) returns banco_central.inscricoes language sql as $$
  select i from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id where p.nome = 'Pessoa Teste ' || p_k $$;
create function pg_temp.toques(p_k text) returns text language sql as $$
  select string_agg(t.toque_n || ':' || (pg_temp.dia(0) - (t.enviado_em at time zone 'America/Sao_Paulo')::date) || ':' || coalesce(t.fonte, '') || ':'
                    || case when t.sinal_id is null then 'sem' else 'com' end, ' ' order by t.toque_n)
    from banco_central.toques t where t.inscricao_id = (pg_temp.insc(p_k)).id and t.excluido_em is null $$;
-- só as contagens diferentes de zero
create function pg_temp.cont(r jsonb) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from jsonb_each(r->'contagens') x(k, v) where v is distinct from '0'::jsonb $$;
create function pg_temp.confere(p_nome text, p_veio jsonb, p_esperado jsonb) returns void language plpgsql as $$
begin
  if p_veio is distinct from p_esperado then raise exception 'FALHOU %: veio %, esperado %', p_nome, p_veio, p_esperado; end if;
end $$;
-- o retrato do que a fila pode mudar: para provar que nada mudou, com o carimbo de alteração junto
create function pg_temp.retrato() returns text language sql as $$
  select md5(coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.inscricoes x), '')
          || coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.toques x), '')
          || coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.respostas x), '')
          || coalesce((select string_agg(x::text, '|' order by x.id) from banco_central.sinais x), '')) $$;

select pg_temp.carga(jsonb_build_array(
  pg_temp.contato('A', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(12)), pg_temp.toque(1, pg_temp.dia(8)))),
  pg_temp.contato('N', 'Em trabalho', '[]'::jsonb, false),
  pg_temp.contato('T', 'Vai começar', '[]'::jsonb)), 'dia 1') is not null as carga_do_dia_1 \gset

do $t$ begin
  if exists (select 1 from banco_central.abas_fila where aba = 'Fila | Sinais CMO') then raise exception 'FALHOU: a aba já estava cadastrada na cadeia vazia'; end if;
end $t$;
:cadastro

do $t$
declare c banco_central.abas_fila%rowtype; v_ok boolean; v_passos jsonb;
begin
  select * into c from banco_central.abas_fila where aba = 'Fila | Sinais CMO';
  if not found or c.tipo is distinct from 'cadencia' or c.ligada or c.codigo_sinal is distinct from 'S01' or c.lista_id is not null or c.visao is not null
     or c.cadencia_id is distinct from (select id from banco_central.cadencias where codigo = 'principal' and nome = 'Cadência de teste')
     or (select string_agg(p->>'toque_n' || '=' || (p->>'rotulo') || '/' || (p->>'canal'), ' ' order by o) from jsonb_array_elements(c.passos) with ordinality x(p, o))
        is distinct from '0=Convite de conexão/LinkedIn 1=LinkedIn 1/LinkedIn 2=E-mail 1/E-mail 3=LinkedIn 2/LinkedIn 4=E-mail 2/E-mail' then
    raise exception 'FALHOU o cadastro da aba: %', to_jsonb(c);
  end if;
  -- o cadastro não aceita tipo pela metade
  begin insert into banco_central.abas_fila (aba, tipo) values ('Fila | Teste sem cadência', 'cadencia'); v_ok := false; exception when check_violation then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aceitou aba de cadência sem cadência'; end if;
  begin insert into banco_central.abas_fila (aba) values ('Fila | Teste sem lista'); v_ok := false; exception when check_violation then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aceitou aba de seleção sem lista e visão'; end if;
  -- nem passo sem número, sem rótulo ou lista vazia: sem o número, o mesmo toque entraria de novo a cada dia
  for v_passos in select * from (values ('[]'::jsonb), ('[{"rotulo": "LinkedIn 1"}]'), ('[{"rotulo": "LinkedIn 1", "toque_n": "1"}]'), ('[{"toque_n": 1}]'),
      ('[{"rotulo": "", "toque_n": 1}]'), ('[{"rotulo": "LinkedIn 1", "toque_n": 1}, {"rotulo": "E-mail 1", "toque_n": null}]')) v(p) loop
    begin
      insert into banco_central.abas_fila (aba, tipo, cadencia_id, passos, ligada) values ('Fila | Teste de passos', 'cadencia', c.cadencia_id, v_passos, false);
      v_ok := false; exception when check_violation then v_ok := true;
    end;
    if not v_ok then raise exception 'FALHOU: aceitou os passos %', v_passos; end if;
  end loop;
  -- a visão refeita continua lendo com a permissão de quem consulta
  if not exists (select 1 from pg_class where oid = 'banco_central.v_s01_avaliacao'::regclass and 'security_invoker=true' = any (reloptions)) then
    raise exception 'FALHOU: a v_s01_avaliacao perdeu o security_invoker';
  end if;
  -- ninguém de fora executa as funções novas
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role', 'public']) p(papel),
               unnest(array['banco_central.fila_chave(text)', 'banco_central.fila_le_observacao(text,jsonb,date)',
                            'banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)']) f(funcao)
              where has_function_privilege(p.papel, f.funcao, 'execute')) then
    raise exception 'FALHOU: papel de fora executa função da fila';
  end if;
end $t$;

-- 3. As pessoas da fila ---------------------------------------------------------------------------------------------
insert into banco_central.empresas (chave, nome, icp, porte_faixa) select 'teste:emp-' || lower(k), 'Empresa Teste ' || k, 'sim', '51-200'
  from unnest(string_to_array('B C D E F G H I J K L M N O P Q R S U V', ' ')) k;
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'linkedin:pessoa-teste-' || lower(k), 'Pessoa Teste ' || k, 'CMO', (select id from banco_central.empresas where chave = 'teste:emp-' || lower(k)),
       'https://www.linkedin.com/in/pessoa-teste-' || lower(k)
  from unnest(string_to_array('B C D E F G H I J K L M N O P Q R S U V', ' ')) k;
-- um perfil com acento: a chave guarda o texto codificado do jeito da slug_pct
insert into banco_central.pessoas (chave, nome, cargo, empresa_id)
select 'linkedin:' || banco_central.slug_pct('pessoa-teste-josé'), 'Pessoa Teste Acento', 'CMO', id from banco_central.empresas where chave = 'teste:emp-b';
-- o sinal do S01 de cada uma, menos o de H, que não tem; o de B tem dois, e vale o mais novo
select count(*) as sinais from banco_central.pessoas p
 cross join lateral banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 20, 'periodo_do_cargo', 'cowork_sales_navigator',
   'Assumiu como CMO (texto de teste)', null, null, null, 'externa', null, null) x
 where p.nome like 'Pessoa Teste %' and p.nome is distinct from 'Pessoa Teste H' \gset
insert into banco_central.sinais (empresa_id, pessoa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho,
                                  pontos, valido_ate, situacao, chave_dedup, criado_em)
select empresa_id, pessoa_id, tipo, valor, data - 200, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho,
       pontos, valido_ate - 200, situacao, chave_dedup || '|antigo', criado_em - interval '200 days'
  from banco_central.sinais where pessoa_id = (select id from banco_central.pessoas where nome = 'Pessoa Teste B');

-- U pediu para não ser abordada. V respondeu "não quero" em outra cadência. As duas têm toque anotado na fila
update banco_central.pessoas set opt_out = true where nome = 'Pessoa Teste U';
with c as (insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao, fonte)
           select estrategia_id, 'outra', 'Outra cadência de teste', 'em_andamento', 'manual' from banco_central.cadencias where nome = 'Cadência de teste' returning id),
     i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, andamento, fonte)
           select c.id, p.id, p.empresa_id, p.chave, 'Retirar da cadência', 'manual' from c, banco_central.pessoas p where p.nome = 'Pessoa Teste V' returning id)
insert into banco_central.respostas (inscricao_id, tipo, interesse, fonte) select id, 'humana', 'nao', 'manual' from i;

create temp table dia1 as select jsonb_build_array(
  pg_temp.linha('A', 'enviado', pg_temp.dm(12) || ' · Convite de conexão enviado' || E'\n' || pg_temp.dm(8) || ' · LinkedIn 1 enviado'),
  -- T: também é da Copies, onde ainda não tem toque nenhum; o que só a fila sabe é contado, não gravado
  pg_temp.linha('T', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  -- B: o caso comum. A coluna da data traz a do convite, como as pessoas anotam
  pg_temp.linha('B', 'enviado', pg_temp.dm(14) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || ' · LinkedIn 1 enviado', to_char(pg_temp.dia(14), 'DD/MM/YYYY')),
  -- C: respondeu, com a data da resposta na linha seguinte; a coluna da data diverge do texto
  pg_temp.linha('C', 'Respondeu', pg_temp.dm(14) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n'
    || pg_temp.dm(7) || ' · SEGREDO-560 disse que volta em janeiro', to_char(pg_temp.dia(7), 'DD/MM/YYYY')),
  -- D: cortado depois do convite. E: cortado sem nenhum toque
  pg_temp.linha('D', 'cortado', pg_temp.dm(14) || E' · Convite de conexão enviado\nRetirar da cadência'),
  pg_temp.linha('E', 'cortado', 'Retirar da cadência'),
  -- F e G: nada foi enviado. H: sem sinal. I: enviado sem linha que dê para ler
  pg_temp.linha('F', 'a fazer', ''), pg_temp.linha('G', '', ''),
  pg_temp.linha('H', 'Enviado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  pg_temp.linha('I', 'enviado', 'LinkedIn 1 enviado na semana passada'),
  -- J: reunião, sem data da resposta. K: andamento fora da lista. L: aguardando
  pg_temp.linha('J', 'reunião', pg_temp.dm(9) || E' · Convite de conexão enviado\nReunião marcada'),
  pg_temp.linha('K', 'talvez', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  pg_temp.linha('L', 'aguardando o CEO', ''),
  -- M: a data é de mais de 90 dias atrás, então o ano foi mal entendido. N: há alguém de mesmo nome sem perfil na cadência
  pg_temp.linha('M', 'enviado', pg_temp.dm(200) || ' · Convite de conexão enviado'),
  pg_temp.linha('N', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  -- O: não enviado e um toque fora da lista não viram toque; o repetido vale uma vez, pela primeira linha
  pg_temp.linha('O', 'sem resposta', pg_temp.dm(9) || E' · Convite de conexão enviado\n' || pg_temp.dm(8) || E' · LinkedIn 1 não enviado\n'
    || pg_temp.dm(7) || E' · Áudio enviado\n' || pg_temp.dm(6) || ' · Convite de conexão enviado'),
  -- P: o andamento ainda está em branco, mas já há toque anotado
  pg_temp.linha('P', '', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  -- o perfil com acento, escrito sem codificar e com o resto do endereço
  pg_temp.linha('x', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado', '', '', 'linkedin.com/in/Pessoa-Teste-José/?utm=1'),
  pg_temp.linha('U', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  pg_temp.linha('V', 'respondeu', pg_temp.dm(9) || ' · Convite de conexão enviado'),
  -- quem não dá para ligar a ninguém
  pg_temp.linha('x', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado', '', '', ''),
  pg_temp.linha('x', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado', '', '', 'https://www.linkedin.com/in/ninguem-de-teste'),
  pg_temp.linha('x', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado', '', '999999999', ''),
  pg_temp.linha('Q', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado', '', (select id::text from banco_central.pessoas where nome = 'Pessoa Teste R')),
  pg_temp.linha('B', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado')) as l;

do $t$
declare
  r jsonb; r2 jsonb; v_antes text; v_carga bigint; v_id bigint; v_ins banco_central.inscricoes%rowtype; v_resp banco_central.respostas%rowtype;
  c_dia1 constant jsonb := '{"linhas": 25, "a_fazer": 2, "sem_andamento": 2, "ja_na_cadencia": 2, "toques_so_na_fila": 1, "inscricoes_novas": 7, "toques_novos": 9,
    "respostas_novas": 2, "ids_a_preencher": 20, "bloqueada": 2, "sem_id_nem_link": 1, "sem_pessoa": 1, "id_desconhecido": 1, "id_e_link_diferentes": 1,
    "linha_repetida": 1, "andamento_desconhecido": 1, "andamento_por_preencher": 1, "sem_toque_reconhecido": 2, "cortado_sem_toque": 1,
    "toques_parecidos": 2, "toque_repetido": 1, "data_antiga": 1, "data_1o_toque_diverge": 1, "resposta_sem_data": 1, "resposta_a_classificar": 2, "sem_sinal": 1,
    "mesmo_nome_sem_perfil": 1}';
begin
  -- desligada, a cópia confere e guarda as contagens na carga, sem gravar nem devolver ID
  v_antes := pg_temp.retrato();
  select max(id) into v_carga from banco_central.cargas;
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), v_carga, false);
  perform pg_temp.confere('desligada', pg_temp.cont(r), c_dia1);
  if pg_temp.retrato() is distinct from v_antes or r->'ids' is distinct from '[]'::jsonb or not (r->>'conferir')::boolean or (r->>'ligada')::boolean then
    raise exception 'FALHOU: a aba desligada gravou ou devolveu ID';
  end if;
  if (select resumo#>'{filas,Fila | Sinais CMO,gravou}' from banco_central.cargas where id = v_carga) is distinct from 'false'::jsonb
     or (select resumo#>'{filas,Fila | Sinais CMO,contagens}' from banco_central.cargas where id = v_carga) is distinct from r->'contagens'
     or (select resumo->'contagens' from banco_central.cargas where id = v_carga) is null then
    raise exception 'FALHOU: as contagens da aba não ficaram na carga, ou apagaram as da cópia';
  end if;

  -- ligada, mas no modo de conferência: também não grava, e as contagens são as mesmas da gravação
  update banco_central.abas_fila set ligada = true where aba = 'Fila | Sinais CMO';
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), null, true);
  if pg_temp.retrato() is distinct from v_antes or r->'ids' is distinct from '[]'::jsonb then raise exception 'FALHOU: a conferência gravou ou devolveu ID'; end if;
  r2 := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), v_carga, false);
  perform pg_temp.confere('conferência igual à gravação', r->'contagens', r2->'contagens');
  perform pg_temp.confere('dia 1', pg_temp.cont(r2), c_dia1);
  perform pg_temp.confere('dia 1, avisos', r2->'avisos', '[{"tipo": "resposta_a_classificar", "aba": "Fila | Sinais CMO", "quantas": 2}]'::jsonb);

  -- A continua da Copies, sem toque a mais
  perform pg_temp.confere('A', to_jsonb(pg_temp.toques('A')), to_jsonb('0:12:central:sem 1:8:central:sem'::text));
  if (pg_temp.insc('T')).andamento is distinct from 'Vai começar' or pg_temp.toques('T') is not null then raise exception 'FALHOU: a fila escreveu em T, que é da Copies'; end if;
  -- B: os dois toques, com o sinal mais novo
  perform pg_temp.confere('B', to_jsonb(pg_temp.toques('B')), to_jsonb('0:14:central_fila:com 1:10:central_fila:com'::text));
  v_ins := pg_temp.insc('B');
  if v_ins.andamento is distinct from 'Em trabalho' or v_ins.fonte is distinct from 'central_fila' or v_ins.fonte_ref is distinct from 'Fila | Sinais CMO' or v_ins.entrou_em is distinct from pg_temp.dia(14)
     or v_ins.chave_contato is distinct from 'linkedin:pessoa-teste-b' or v_ins.carga_id is distinct from v_carga
     or v_ins.empresa_id is distinct from (select empresa_id from banco_central.pessoas where nome = 'Pessoa Teste B')
     or v_ins.criado_por is distinct from 'cópia diária da Central (Fila | Sinais CMO)' then
    raise exception 'FALHOU a inscrição de B: %', to_jsonb(v_ins);
  end if;
  if exists (select 1 from banco_central.toques t join banco_central.sinais s on s.id = t.sinal_id where t.inscricao_id = v_ins.id
              and (s.chave_dedup like '%antigo' or t.envio is distinct from 'enviado' or t.canal is distinct from 'LinkedIn' or t.texto is not null)) then
    raise exception 'FALHOU: os toques de B não estão no sinal mais novo, enviados e sem texto';
  end if;
  -- C: a resposta vem com a data da linha seguinte e sem o texto; vale o texto, não a coluna da data
  perform pg_temp.confere('C', to_jsonb(pg_temp.toques('C')), to_jsonb('0:14:central_fila:com 1:10:central_fila:com'::text));
  select x.* into v_resp from banco_central.respostas x where x.inscricao_id = (pg_temp.insc('C')).id;
  if (v_resp.recebida_em at time zone 'America/Sao_Paulo')::date is distinct from pg_temp.dia(7) or v_resp.tipo is distinct from 'humana' or v_resp.interesse is not null
     or v_resp.toque_id is distinct from (select id from banco_central.toques where inscricao_id = v_resp.inscricao_id and toque_n = 1)
     or (pg_temp.insc('C')).andamento is distinct from 'Em trabalho' then
    raise exception 'FALHOU a resposta de C: %', to_jsonb(v_resp) - 'resumo';
  end if;
  if (pg_temp.insc('D')).andamento is distinct from 'Retirar da cadência' or pg_temp.toques('D') is distinct from '0:14:central_fila:com' then
    raise exception 'FALHOU D (cortado depois do convite)';
  end if;
  if pg_temp.toques('H') is distinct from '0:9:central_fila:sem' then raise exception 'FALHOU H (sem sinal): %', pg_temp.toques('H'); end if;
  select x.* into v_resp from banco_central.respostas x where x.inscricao_id = (pg_temp.insc('J')).id;
  if (pg_temp.insc('J')).andamento is distinct from 'Reunião marcada' or v_resp.id is null or v_resp.recebida_em is not null
     or exists (select 1 from banco_central.reunioes) then
    raise exception 'FALHOU J (reunião): devia ter a resposta sem data e nenhuma linha em reunioes';
  end if;
  if pg_temp.toques('O') is distinct from '0:9:central_fila:com' then raise exception 'FALHOU O (não enviado, repetido): %', pg_temp.toques('O'); end if;
  if pg_temp.toques('Acento') is distinct from '0:9:central_fila:com' then raise exception 'FALHOU o perfil com acento: %', pg_temp.toques('Acento'); end if;
  if (pg_temp.insc('U')).id is not null or exists (select 1 from banco_central.inscricoes i join banco_central.pessoas p on p.id = i.pessoa_id
       where p.nome = 'Pessoa Teste V' and i.fonte = 'central_fila') then
    raise exception 'FALHOU: a fila inscreveu quem pediu para não ser abordada';
  end if;
  if exists (select 1 from unnest(string_to_array('E F G I K L M N P Q R S', ' ')) k where (pg_temp.insc(k)).id is not null) then
    raise exception 'FALHOU: alguém sem toque reconhecido ganhou inscrição';
  end if;
  -- os IDs que faltavam voltam com o link de cada linha, e só os certos
  if jsonb_array_length(r2->'ids') is distinct from 20 or exists (select 1 from jsonb_array_elements(r2->'ids') x
       where not exists (select 1 from banco_central.pessoas p where p.id = (x->>'id')::bigint
                          and p.chave = 'linkedin:' || banco_central.slug_pct(substring(x->>'link' from '/in/([^/?]+)')))) then
    raise exception 'FALHOU: os IDs devolvidos não são os das linhas';
  end if;
  -- o texto da observação não fica em lugar nenhum: nem nas tabelas, nem na auditoria, nem na carga, nem no retorno
  if r2::text like '%SEGREDO-560%' or exists (select 1 from banco_central.respostas x where x::text like '%SEGREDO-560%')
     or exists (select 1 from banco_central.toques x where x::text like '%SEGREDO-560%') or exists (select 1 from banco_central.auditoria x where x::text like '%SEGREDO-560%')
     or exists (select 1 from banco_central.cargas x where x::text like '%SEGREDO-560%') then
    raise exception 'FALHOU: o texto da observação foi guardado ou devolvido';
  end if;
  raise notice 'dia 1: 25 linhas, 7 inscrições, 9 toques, 2 respostas; desligada e em conferência não gravam';
end $t$;

-- 3a. A resposta sem interesse é contada até alguém classificar; o "não quero" que a pessoa marcou fica e bloqueia -----
do $t$
declare r jsonb; v_caso text; v_quer int; v_c bigint := (pg_temp.insc('C')).id;
begin
  foreach v_caso in array array['ninguém classificou', 'marcou não quero', 'resposta excluída', 'inscrição excluída', 'resposta da Copies'] loop
    begin
      v_quer := case when v_caso in ('ninguém classificou', 'resposta da Copies') then 2 else 1 end;
      if v_caso = 'marcou não quero' then update banco_central.respostas set interesse = 'nao' where inscricao_id = v_c;
      elsif v_caso = 'resposta excluída' then update banco_central.respostas set excluido_em = now() where inscricao_id = v_c;
      elsif v_caso = 'inscrição excluída' then update banco_central.inscricoes set excluido_em = now() where id = v_c;
      elsif v_caso = 'resposta da Copies' then
        insert into banco_central.respostas (inscricao_id, tipo, fonte, fonte_ref) values ((pg_temp.insc('A')).id, 'humana', 'central', 'Fila | Sinais CMO');
      end if;
      r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), null, false);
      if (r#>>'{contagens,resposta_a_classificar}')::int is distinct from v_quer or r#>>'{avisos,0,quantas}' is distinct from v_quer::text then
        raise exception 'FALHOU a classificar, %: % %', v_caso, pg_temp.cont(r), r->'avisos';
      end if;
      if v_caso = 'marcou não quero' and ((select interesse from banco_central.respostas where inscricao_id = v_c) is distinct from 'nao'
           or not exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = (pg_temp.insc('C')).pessoa_id)) then
        raise exception 'FALHOU: a fila desfez o "não quero", ou ele não bloqueou';
      end if;
      raise exception 'desfaz' using errcode = 'P0560';
    exception when sqlstate 'P0560' then null;
    end;
  end loop;
  raise notice 'resposta sem interesse: contada e avisada até alguém classificar; o "não quero" marcado à mão fica';
end $t$;

-- 3b. A pessoa já está na cadência com outra chave, ou a chave dela está lá sem a pessoa ligada: a fila não cria outra --
do $t$
declare r jsonb; v_f banco_central.pessoas%rowtype; v_caso text;
begin
  select * into v_f from banco_central.pessoas where nome = 'Pessoa Teste F';
  foreach v_caso in array array['outra chave', 'sem pessoa ligada'] loop
    begin
      insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, andamento, fonte)
      select cadencia_id, case v_caso when 'outra chave' then v_f.id end, v_f.empresa_id,
             case v_caso when 'outra chave' then 'nome:outra chave|teste' else v_f.chave end, 'Em trabalho', 'manual'
        from banco_central.abas_fila where aba = 'Fila | Sinais CMO';
      r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('F', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
      perform pg_temp.confere('F já na cadência, ' || v_caso, pg_temp.cont(r), '{"linhas":1,"ja_na_cadencia":1,"toques_so_na_fila":1,"ids_a_preencher":1,"fora_da_aba":7,"resposta_a_classificar":2}');
      raise exception 'desfaz' using errcode = 'P0560';
    exception when sqlstate 'P0560' then null;
    end;
  end loop;
  raise notice 'a mesma pessoa com outra chave, ou a chave sem a pessoa ligada: uma inscrição só';
end $t$;

-- 3c. Casos de uma linha só: quem não entra, o sinal que vale, a data da resposta anotada depois e o corte a conferir ------
do $t$
declare
  r jsonb; v_caso text; l jsonb; v_quer jsonb; v_f bigint := (select id from banco_central.pessoas where nome = 'Pessoa Teste F');
  v_s01 bigint := (select id from banco_central.sinais where pessoa_id = (select id from banco_central.pessoas where nome = 'Pessoa Teste F'));
  v_antes text; v_resp banco_central.respostas%rowtype; v_convite text := pg_temp.dm(5) || ' · Convite de conexão enviado';
begin
  foreach v_caso in array array['só o Sales Navigator', 'Sales Navigator, com o perfil no cadastro', 'ID de uma pessoa, link de ninguém', 'data de amanhã',
                                'sinal excluído', 'sinal novo de outro código', 'data da resposta anotada depois', 'data depois de outro toque',
                                'cortado com linha datada', 'cortado de quem já respondeu'] loop
    begin
      l := pg_temp.linha('F', 'enviado', v_convite);
      v_quer := '{"linhas": 1, "ids_a_preencher": 1, "inscricoes_novas": 1, "toques_novos": 1}';
      if v_caso like '%Sales Navigator%' then
        -- a chave da coleta do Sales Navigator: só com o ID a linha chega a ela
        update banco_central.pessoas set chave = 'salesnav:teste-f', linkedin_url = case when v_caso like '%cadastro' then linkedin_url end where id = v_f;
        l := jsonb_set(l, '{id}', to_jsonb(v_f::text));
        if v_caso not like '%cadastro' then l := jsonb_set(l, '{campos,linkedin}', '""'); end if;
        v_quer := '{"linhas": 1, "sem_perfil_publico": 1}';
      elsif v_caso like 'ID de uma pessoa%' then
        l := jsonb_set(jsonb_set(l, '{id}', to_jsonb(v_f::text)), '{campos,linkedin}', '"https://www.linkedin.com/in/ninguem-de-teste"');
        v_quer := '{"linhas": 1, "id_e_link_diferentes": 1}';
      elsif v_caso = 'data de amanhã' then
        l := pg_temp.linha('F', 'enviado', to_char(pg_temp.dia(-1), 'DD/MM/YYYY') || ' · Convite de conexão enviado');
        v_quer := '{"linhas": 1, "ids_a_preencher": 1, "data_invalida": 1, "sem_toque_reconhecido": 1}';
      elsif v_caso = 'sinal excluído' then
        update banco_central.sinais set excluido_em = now() where id = v_s01;
        v_quer := v_quer || '{"sem_sinal": 1}';
      elsif v_caso = 'sinal novo de outro código' then
        insert into banco_central.sinais (empresa_id, pessoa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho,
                                          pontos, valido_ate, situacao, chave_dedup, criado_em)
        select empresa_id, pessoa_id, tipo, valor, data, fonte, 'S02', subtipo, classificacao_origem, confianca, evidencia_trecho,
               pontos, valido_ate, situacao, chave_dedup || '|S02', criado_em + interval '1 hour' from banco_central.sinais where id = v_s01;
      elsif v_caso like 'data %' then
        -- J está em "reunião", com a resposta ainda sem data
        l := pg_temp.linha('J', 'reunião', pg_temp.dm(9) || E' · Convite de conexão enviado\n' || case when v_caso like '%outro toque' then pg_temp.dm(6) || E' · LinkedIn 1 enviado\n' else '' end
               || pg_temp.dm(4) || ' · reunião marcada para janeiro');
        v_quer := case when v_caso like '%outro toque' then '{"linhas": 1, "ids_a_preencher": 1, "toques_novos": 1}'::jsonb
                       else '{"linhas": 1, "ids_a_preencher": 1, "respostas_com_data": 1}'::jsonb end;
      elsif v_caso = 'cortado com linha datada' then
        l := pg_temp.linha('F', 'cortado', v_convite || E'\n' || pg_temp.dm(2) || ' · SEGREDO-560 pediu para sair');
        v_quer := v_quer || '{"cortado_a_conferir": 1}';
      elsif v_caso = 'cortado de quem já respondeu' then
        l := pg_temp.linha('C', 'cortado', pg_temp.dm(14) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n' || pg_temp.dm(7) || ' · agradeceu');
        v_quer := '{"linhas": 1, "ids_a_preencher": 1, "inscricoes_alteradas": 1}';
      end if;
      -- a conferência conta o mesmo que a gravação, sem gravar
      v_antes := pg_temp.retrato();
      r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(l), null, true);
      perform pg_temp.confere(v_caso || ', em conferência', pg_temp.cont(r) - 'fora_da_aba' - 'resposta_a_classificar', v_quer);
      if pg_temp.retrato() is distinct from v_antes then raise exception 'FALHOU %: a conferência gravou', v_caso; end if;
      r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(l), null, false);
      perform pg_temp.confere(v_caso, pg_temp.cont(r) - 'fora_da_aba' - 'resposta_a_classificar', v_quer);
      if (v_quer ? 'inscricoes_novas') is distinct from ((pg_temp.insc('F')).id is not null) then raise exception 'FALHOU %: a inscrição de F', v_caso; end if;
      if (v_quer ? 'cortado_a_conferir') is distinct from (r->'avisos' @> '[{"tipo": "cortado_a_conferir", "aba": "Fila | Sinais CMO", "quantas": 1}]') then
        raise exception 'FALHOU %: avisos %', v_caso, r->'avisos';
      end if;
      if v_caso like 'sinal%' and (select t.sinal_id from banco_central.toques t where t.inscricao_id = (pg_temp.insc('F')).id)
           is distinct from (case v_caso when 'sinal excluído' then null else v_s01 end) then
        raise exception 'FALHOU %: o toque ficou com outro sinal', v_caso;
      end if;
      if v_caso like 'data%toque' or v_caso like 'data da resposta%' then
        select x.* into v_resp from banco_central.respostas x where x.inscricao_id = (pg_temp.insc('J')).id;
        if (v_resp.recebida_em at time zone 'America/Sao_Paulo')::date is distinct from (case when v_quer ? 'respostas_com_data' then pg_temp.dia(4) end) then
          raise exception 'FALHOU %: a resposta de J ficou com a data %', v_caso, v_resp.recebida_em;
        end if;
      end if;
      if v_caso = 'só o Sales Navigator' then
        -- a coleta do S01 descobre o perfil e troca a chave: aí ela entra, e a Copies acha a mesma inscrição
        update banco_central.pessoas set chave = 'linkedin:pessoa-teste-f', linkedin_url = 'https://www.linkedin.com/in/pessoa-teste-f' where id = v_f;
        perform banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(l), null, false);
        perform pg_temp.carga(jsonb_build_array(pg_temp.contato('F', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(5))))), 'F na Copies');
        -- a origem do toque não importa aqui: com a repositorio_21 (MOT-562), a Central que confirma o envio passa a ser ela
        if (select count(*) from banco_central.inscricoes i where i.pessoa_id = v_f) is distinct from 1
           or replace(pg_temp.toques('F'), 'central_fila', 'central') is distinct from '0:5:central:com' then
          raise exception 'FALHOU: F ficou com mais de uma inscrição, ou com o toque repetido';
        end if;
      end if;
      raise exception 'desfaz' using errcode = 'P0560';
    exception when sqlstate 'P0560' then null;
    end;
  end loop;
  raise notice 'uma linha por caso: sem perfil público, link de ninguém, amanhã, sinal que vale, data anotada depois, corte a conferir';
end $t$;

-- 4. Quem já recebeu toque pelo próprio sinal sai da lista de elegíveis; o sinal aprovado, não --------------------------
do $t$
declare v_motivo text; v_eleg boolean; v_sinal bigint; v_rasc bigint; v_rasc2 bigint; v_toque bigint; v_toque2 bigint; v_fonte text; v_ok boolean;
begin
  select a.motivo_fora into v_motivo from banco_central.v_s01_avaliacao a join banco_central.toques t on t.sinal_id = a.sinal_id
   where t.inscricao_id = (pg_temp.insc('B')).id limit 1;
  if v_motivo is distinct from 'abordado_nos_ultimos_180_dias' then raise exception 'FALHOU: B já abordada, com motivo %', v_motivo; end if;
  select a.elegivel into v_eleg from banco_central.v_s01_avaliacao a join banco_central.pessoas p on p.id = a.pessoa_id where p.nome = 'Pessoa Teste F';
  if not v_eleg then raise exception 'FALHOU: F, sem toque, devia continuar elegível'; end if;
  -- e quem já recebeu o toque à mão não tem rascunho aprovado depois
  select sinal_id into v_sinal from banco_central.toques where inscricao_id = (pg_temp.insc('B')).id and toque_n = 0;
  insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v_sinal, 'email', 'Texto de teste.') returning id into v_rasc;
  begin perform banco_central.sinal_rascunho_revisa(v_rasc, 'aprovado', null, 'ceo'); v_ok := false; exception when others then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aprovou rascunho para B, que já foi abordada'; end if;
  -- as visões que leem a avaliação seguem de pé e contam a mesma história; a pontuação da conta não depende da abordagem
  if exists (select 1 from banco_central.v_s01_fila where sinal_id = v_sinal)
     or not exists (select 1 from banco_central.v_s01_fila f join banco_central.sinais s on s.id = f.sinal_id join banco_central.pessoas p on p.id = s.pessoa_id where p.nome = 'Pessoa Teste F')
     or (select elegiveis from banco_central.v_s01_resumo) is distinct from (select count(*) from banco_central.v_s01_avaliacao where elegivel)
     or (select pontos_sinais from banco_central.v_pontuacao_conta where empresa_id = (pg_temp.insc('B')).empresa_id) is distinct from
        (select c.pontos_sinais from banco_central.v_pontuacao_conta c join banco_central.pessoas p on p.empresa_id = c.empresa_id where p.nome = 'Pessoa Teste F')
     or banco_central.sinal_bloqueio(v_sinal) is distinct from 'fora da regra do S01: abordado_nos_ultimos_180_dias' then
    raise exception 'FALHOU: v_s01_fila, v_s01_resumo, v_pontuacao_conta ou sinal_bloqueio não acompanham a avaliação';
  end if;
  -- no fluxo formal, o toque nasce com o sinal já aprovado, antes da sinal_marca_enviado: ele não pode barrar o próprio envio
  begin
    select s.id into v_sinal from banco_central.sinais s join banco_central.pessoas p on p.id = s.pessoa_id where p.nome = 'Pessoa Teste F';
    insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v_sinal, 'email', 'Texto de teste.') returning id into v_rasc;
    insert into banco_central.sinal_rascunhos (sinal_id, canal, texto) values (v_sinal, 'linkedin', 'Texto de teste.') returning id into v_rasc2;
    update banco_central.sinais set situacao = 'em_revisao' where id = v_sinal;
    perform banco_central.sinal_rascunho_revisa(v_rasc, 'aprovado', null, 'ceo');
    perform banco_central.sinal_rascunho_revisa(v_rasc2, 'aprovado', null, 'ceo');
    perform banco_central.sinal_rascunho_confere(v_rasc2, 'growth');
    if banco_central.sinal_rascunho_confere(v_rasc, 'growth') is distinct from 'aprovado' then raise exception 'FALHOU: o sinal de F não ficou aprovado'; end if;
    with i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
               select (select cadencia_id from banco_central.abas_fila where aba = 'Fila | Sinais CMO'), pessoa_id, empresa_id, 'teste:f' from banco_central.sinais where id = v_sinal returning id)
    insert into banco_central.toques (inscricao_id, envio, enviado_em, sinal_id) select id, 'enviado', now(), v_sinal from i returning id into v_toque;
    v_motivo := banco_central.sinal_bloqueio(v_sinal);
    if v_motivo is not null then raise exception 'FALHOU: o toque do próprio sinal aprovado barra o envio dele (%)', v_motivo; end if;
    -- o mesmo toque, se veio da planilha, barra: a pessoa já foi abordada por fora do rascunho aprovado
    foreach v_fonte in array array['central', 'central_fila'] loop
      update banco_central.toques set fonte = v_fonte where id = v_toque;
      if banco_central.sinal_bloqueio(v_sinal) is null then raise exception 'FALHOU: o sinal aprovado passou por cima do toque da planilha (%)', v_fonte; end if;
      begin perform banco_central.sinal_marca_enviado(v_sinal, v_rasc, 'bdr', v_toque); v_ok := false; exception when others then v_ok := true; end;
      if not v_ok then raise exception 'FALHOU: registrou o envio de quem já tinha o toque da planilha (%)', v_fonte; end if;
    end loop;
    update banco_central.toques set fonte = null where id = v_toque;
    if banco_central.sinal_marca_enviado(v_sinal, v_rasc, 'bdr', v_toque) is distinct from 'enviado' then raise exception 'FALHOU: o fluxo formal não registrou o envio'; end if;
    -- o segundo canal do mesmo sinal também passa, com o toque dele
    insert into banco_central.toques (inscricao_id, envio, enviado_em, sinal_id) select inscricao_id, 'enviado', now(), v_sinal from banco_central.toques where id = v_toque returning id into v_toque2;
    perform banco_central.sinal_marca_enviado(v_sinal, v_rasc2, 'bdr', v_toque2);
    if (select count(*) from banco_central.sinal_rascunhos where sinal_id = v_sinal and enviado_em is not null and toque_id in (v_toque, v_toque2)) <> 2 then
      raise exception 'FALHOU: o fluxo formal não registrou os dois canais';
    end if;
    raise exception 'desfaz' using errcode = 'P0560';
  exception when sqlstate 'P0560' then null;
  end;
  -- toque do próprio sinal sem rascunho aprovado também barra, de qualquer origem
  begin
    with i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
               select (select cadencia_id from banco_central.abas_fila where aba = 'Fila | Sinais CMO'), pessoa_id, empresa_id, 'teste:f' from banco_central.sinais where id = v_sinal returning id)
    insert into banco_central.toques (inscricao_id, envio, enviado_em, sinal_id, fonte) select id, 'enviado', now(), v_sinal, 'manual' from i;
    if banco_central.sinal_bloqueio(v_sinal) is null then raise exception 'FALHOU: toque sem rascunho aprovado não barrou'; end if;
    raise exception 'desfaz' using errcode = 'P0560';
  exception when sqlstate 'P0560' then null;
  end;
  raise notice 'elegíveis: quem já recebeu toque pelo próprio sinal sai da lista';
end $t$;

-- 5. Segunda rodada: nada muda, com e sem os IDs preenchidos -----------------------------------------------------------
do $t$
declare r jsonb; v_antes text := pg_temp.retrato(); v_aud bigint; v_com_id jsonb;
begin
  select count(*) into v_aud from banco_central.auditoria where tabela in ('inscricoes', 'toques', 'respostas');
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), null, false);
  if (r#>>'{contagens,inscricoes_novas}')::int + (r#>>'{contagens,inscricoes_alteradas}')::int + (r#>>'{contagens,toques_novos}')::int
     + (r#>>'{contagens,toques_alterados}')::int + (r#>>'{contagens,respostas_novas}')::int + (r#>>'{contagens,respostas_trocadas}')::int
     + (r#>>'{contagens,respostas_com_data}')::int is distinct from 0
     or pg_temp.retrato() is distinct from v_antes then
    raise exception 'FALHOU a segunda rodada: %', pg_temp.cont(r);
  end if;
  -- com o ID na linha e sem o link, a pessoa é a mesma
  select jsonb_agg(case when p.id is null then x else jsonb_set(jsonb_set(x, '{id}', to_jsonb(p.id::text)), '{campos,linkedin}', '""') end) into v_com_id
    from jsonb_array_elements((select l from dia1)) x
    left join banco_central.pessoas p on x->>'id' = '' and p.chave = 'linkedin:' || banco_central.slug_pct(substring(x#>>'{campos,linkedin}' from '/in/([^/?]+)'));
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', v_com_id, null, false);
  if pg_temp.retrato() is distinct from v_antes or r->'ids' is distinct from '[]'::jsonb or r#>>'{contagens,ids_a_preencher}' is distinct from '0'
     or (select count(*) from banco_central.auditoria where tabela in ('inscricoes', 'toques', 'respostas')) is distinct from v_aud then
    raise exception 'FALHOU a rodada com os IDs preenchidos: %', pg_temp.cont(r);
  end if;
  -- quem pede para não ser abordada depois de entrar na cadência: a inscrição fica como está, e nada novo entra
  begin
    update banco_central.pessoas set opt_out = true where nome = 'Pessoa Teste B';
    r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('B', 'respondeu',
      pg_temp.dm(14) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n' || pg_temp.dm(2) || ' · E-mail 1 enviado')), null, false);
    if r#>>'{contagens,bloqueada}' is distinct from '1' or pg_temp.retrato() is distinct from v_antes then raise exception 'FALHOU: gravou para quem pediu para não ser abordada: %', pg_temp.cont(r); end if;
    raise exception 'desfaz' using errcode = 'P0560';
  exception when sqlstate 'P0560' then null;
  end;
  raise notice 'segunda rodada: zero mudança, com e sem os IDs; pedido de não abordar trava a inscrição';
end $t$;

-- 6. O dia seguinte: o que muda na aba chega; o que some só é contado ----------------------------------------------------
do $t$
declare r jsonb; v_h bigint; v_b bigint := (select sinal_id from banco_central.toques where inscricao_id = (pg_temp.insc('B')).id and toque_n = 0);
begin
  -- H ganha o sinal que faltava, e o toque dela passa a ter o sinal_id
  select x.sinal_id into v_h from banco_central.pessoas p cross join lateral banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 15,
    'periodo_do_cargo', 'cowork_sales_navigator', 'Assumiu como CMO (texto de teste)', null, null, null, 'externa', null, null) x where p.nome = 'Pessoa Teste H';
  -- B ganha um sinal mais novo: os toques que já têm sinal ficam com o deles
  insert into banco_central.sinais (empresa_id, pessoa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho,
                                    pontos, valido_ate, situacao, chave_dedup, criado_em)
  select empresa_id, pessoa_id, tipo, valor, data + 1, fonte, codigo_sinal, subtipo, classificacao_origem, confianca, evidencia_trecho,
         pontos, valido_ate, 'novo', chave_dedup || '|novo', criado_em + interval '1 hour'
    from banco_central.sinais where id = v_b;
  -- a reunião de J foi realizada: a fila, que só sabe dizer "reunião", não volta a inscrição para marcada
  update banco_central.inscricoes set andamento = 'Reunião realizada' where id = (pg_temp.insc('J')).id;
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(
    -- B: respondeu, o convite teve a data corrigida, e entrou um e-mail
    pg_temp.linha('B', 'respondeu', pg_temp.dm(13) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n'
      || pg_temp.dm(2) || E' · E-mail 1 enviado\n' || pg_temp.dm(1) || ' · pediu para falar depois'),
    -- C: o LinkedIn 1 sumiu do texto. D: voltou para a fazer. O: cortada
    pg_temp.linha('C', 'respondeu', pg_temp.dm(14) || ' · Convite de conexão enviado'),
    pg_temp.linha('D', 'a fazer', pg_temp.dm(14) || ' · Convite de conexão enviado'),
    pg_temp.linha('O', 'cortado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
    pg_temp.linha('H', 'enviado', pg_temp.dm(9) || ' · Convite de conexão enviado'),
    pg_temp.linha('J', 'reunião', pg_temp.dm(9) || E' · Convite de conexão enviado\nReunião marcada'),
    -- S: pessoa nova na aba
    pg_temp.linha('S', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
  perform pg_temp.confere('dia 2', pg_temp.cont(r), '{"linhas": 7, "a_fazer": 1, "andamento_voltou": 1, "inscricoes_novas": 1, "inscricoes_alteradas": 1,
    "toques_novos": 2, "toques_alterados": 2, "respostas_novas": 1, "ids_a_preencher": 7, "toque_sumiu_do_texto": 1, "fora_da_aba": 1, "resposta_a_classificar": 3}'::jsonb);
  if pg_temp.toques('B') is distinct from '0:13:central_fila:com 1:10:central_fila:com 2:2:central_fila:com'
     or (select (recebida_em at time zone 'America/Sao_Paulo')::date from banco_central.respostas where inscricao_id = (pg_temp.insc('B')).id) is distinct from pg_temp.dia(1)
     or (select canal from banco_central.toques where inscricao_id = (pg_temp.insc('B')).id and toque_n = 2) is distinct from 'E-mail' then
    raise exception 'FALHOU B no dia 2: %', pg_temp.toques('B');
  end if;
  if (select count(*) from banco_central.toques where inscricao_id = (pg_temp.insc('B')).id and sinal_id = v_b) is distinct from 2 then
    raise exception 'FALHOU B: um toque trocou de sinal';
  end if;
  if pg_temp.toques('C') is distinct from '0:14:central_fila:com 1:10:central_fila:com' then raise exception 'FALHOU C: o toque que sumiu do texto foi apagado'; end if;
  if (pg_temp.insc('D')).andamento is distinct from 'Retirar da cadência' then raise exception 'FALHOU D: o andamento que voltou mudou a inscrição'; end if;
  if (pg_temp.insc('O')).andamento is distinct from 'Retirar da cadência' then raise exception 'FALHOU O: cortada'; end if;
  if (select sinal_id from banco_central.toques where inscricao_id = (pg_temp.insc('H')).id) is distinct from v_h then raise exception 'FALHOU H: o toque não ganhou o sinal'; end if;
  if (pg_temp.insc('J')).andamento is distinct from 'Reunião realizada' then raise exception 'FALHOU J: a reunião realizada voltou para marcada'; end if;
  raise notice 'dia 2: data corrigida, toque novo, corte, sinal preenchido; o que some só é contado';
end $t$;

-- 7. Erro numa linha: desfaz só ela, e a mensagem não sai -----------------------------------------------------------------
create function pg_temp.quebra() returns trigger language plpgsql as $$
begin
  if new.toque_n = 1 and new.inscricao_id = (select i.id from banco_central.inscricoes i where i.chave_contato = 'linkedin:pessoa-teste-q') then
    raise exception 'SEGREDO-560 na mensagem do banco';
  end if;
  return new;
end $$;
create trigger teste_quebra before insert on banco_central.toques for each row execute function pg_temp.quebra();
do $t$
declare r jsonb;
begin
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(
    pg_temp.linha('Q', 'enviado', pg_temp.dm(5) || E' · Convite de conexão enviado\n' || pg_temp.dm(3) || ' · LinkedIn 1 enviado'),
    pg_temp.linha('R', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
  if (pg_temp.insc('Q')).id is not null or pg_temp.toques('R') is distinct from '0:5:central_fila:com' then
    raise exception 'FALHOU: o erro de uma linha não ficou só nela';
  end if;
  if r#>>'{contagens,erro_na_linha}' is distinct from '1' or r#>>'{contagens,inscricoes_novas}' is distinct from '1' or r#>>'{contagens,toques_novos}' is distinct from '1'
     or jsonb_array_length(r->'ids') is distinct from 1 or r#>>'{avisos,0,codigo}' is distinct from 'P0001' or r::text like '%SEGREDO%' then
    raise exception 'FALHOU: contagens ou aviso do erro: % %', pg_temp.cont(r), r->'avisos';
  end if;
  raise notice 'erro numa linha: só ela é desfeita, e a mensagem do banco não sai';
end $t$;
drop trigger teste_quebra on banco_central.toques;

-- 7a. O "não quero" marcado na resposta da fila só sai com o "interessado" da mesma resposta na Copies: mesmo toque, com data
--     igual ou posterior. Cada caso roda em dois dias seguidos, sempre com a aba desligada e a conferência antes da gravação ----
create function pg_temp.resp(p_n int, p_envio int, p_data int, p_analise text) returns jsonb language sql as $$
  select pg_temp.toque(p_n, pg_temp.dia(p_envio)) || jsonb_build_object('resposta', jsonb_build_object('texto', 'Resposta na Copies', 'data', pg_temp.dia(p_data), 'analise', p_analise)) $$;
do $t$
declare
  r jsonb; x record; v_c bigint := (pg_temp.insc('C')).id; v_p bigint := (pg_temp.insc('C')).pessoa_id; v_veio text; v_antes text; v_t1 bigint;
  t0 constant jsonb := pg_temp.toque(0, pg_temp.dia(14)); t1 constant jsonb := pg_temp.toque(1, pg_temp.dia(10));
  c_linha constant jsonb := jsonb_build_array(pg_temp.linha('C', 'respondeu', pg_temp.dm(14) || ' · Convite de conexão enviado'));
begin
  select id into v_t1 from banco_central.toques where inscricao_id = v_c and toque_n = 1;
  -- a resposta da fila é do toque 1, de 7 dias atrás. conta: trocas/recusas mantidas em cada dia. fica: toque:origem/interesse
  for x in select * from (values
    ('a mesma resposta, sem interesse reconhecido', 'nao', '', array[t0, pg_temp.resp(1, 10, 7, 'Vai ver com o time')], null, '1/0 0/0', '1:central/nao', null),
    ('a mesma resposta, sem análise', 'nao', '', array[t0, pg_temp.resp(1, 10, 7, null)], null, '1/0 0/0', '1:central/nao', null),
    ('a mesma resposta, indicou', 'nao', '', array[t0, pg_temp.resp(1, 10, 7, 'Indicou outra pessoa')], null, '1/0 0/0', '1:central/nao', null),
    ('a mesma resposta, sem interesse', 'nao', '', array[t0, pg_temp.resp(1, 10, 7, 'Sem interesse agora')], null, '1/0 0/0', '1:central/nao', null),
    ('a mesma resposta, interessado', 'nao', '', array[t0, pg_temp.resp(1, 10, 7, 'Interesse em conversar')], null, '1/0 0/0', '1:central/interessado', null),
    ('o mesmo toque, interessado depois da recusa', 'nao', '', array[t0, pg_temp.resp(1, 10, 6, 'Interesse em conversar')], null, '1/0 0/0', '1:central/interessado', null),
    -- os três primeiros da tabela do veredito da PR 186
    ('interessado de 12 dias atrás, em outro toque', 'nao', '', array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), t1], null, '0/1 0/1', '0:central/interessado 1:central_fila/nao', null),
    ('interessado depois da recusa, mas em outro toque', 'nao', '', array[pg_temp.resp(0, 14, 5, 'Interesse em conversar'), t1], null, '0/1 0/1', '0:central/interessado 1:central_fila/nao', null),
    ('interessado em outro toque; no da recusa, resposta sem interesse', 'nao', '', array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), pg_temp.resp(1, 10, 6, 'Vai ver com o time')], null,
      '1/0 0/0', '0:central/interessado 1:central/nao', null),
    ('recusa no toque 2, que a cópia não reconhece; interessado no toque 1', 'nao', 'toque 2', array[t0, pg_temp.resp(1, 10, 9, 'Interesse em conversar'), pg_temp.resp(2, 8, 6, 'Não quer mais ser contatado')], null,
      '1/0 0/0', '1:central/interessado 2:central/nao', null),
    ('o mesmo toque, interessado antes da recusa', 'nao', '', array[t0, pg_temp.resp(1, 10, 8, 'Interesse em conversar')], null, '0/1 0/1', '1:central/interessado 1:central_fila/nao', null),
    ('interessado sem data', 'nao', '', array[t0, pg_temp.resp(1, 10, null, 'Interesse em conversar')], null, '0/1 0/1', '1:central/interessado 1:central_fila/nao', null),
    ('recusa sem data', 'nao', 'sem data', array[t0, pg_temp.resp(1, 10, 7, 'Interesse em conversar')], null, '0/1 0/1', '1:central/interessado 1:central_fila/nao', null),
    ('no toque da recusa, só a resposta automática', 'nao', '', array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), pg_temp.resp(1, 10, 6, 'Resposta automática')], null,
      '0/1 0/1', '0:central/interessado 1:central/vazio 1:central_fila/nao', null),
    ('no toque da recusa, só uma resposta excluída', 'nao', 'excluída', array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), t1], null, '0/1 0/1', '0:central/interessado 1:central_fila/nao', null),
    ('duas no mesmo toque: vale a mais nova', 'nao', 'duas', array[t0, pg_temp.resp(1, 10, 6, 'Vai ver com o time')], null, '1/0 0/0', '1:central/nao 1:central/vazio', null),
    -- o que muda de um dia para o outro: a recusa não pode ter ido para uma resposta que a análise ainda vai mudar
    ('a análise de outro toque chega no dia 2', 'nao', '', array[pg_temp.resp(0, 14, 12, null), t1], array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), t1],
      '0/1 0/1', '0:central/vazio 1:central_fila/nao', '0:central/interessado 1:central_fila/nao'),
    ('a análise da resposta antiga chega no dia 2', 'nao', '', array[t0, pg_temp.resp(1, 10, 9, null)], array[t0, pg_temp.resp(1, 10, 9, 'Interesse em conversar')],
      '0/1 0/1', '1:central/vazio 1:central_fila/nao', '1:central/interessado 1:central_fila/nao'),
    ('a recusa de outro toque é corrigida no dia 2', 'nao', '', array[pg_temp.resp(0, 14, 12, 'Recusou'), t1], array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), t1],
      '0/1 0/1', '0:central/nao 1:central_fila/nao', '0:central/interessado 1:central_fila/nao'),
    ('a mesma resposta só chega no dia 2', 'nao', '', array[t0, pg_temp.resp(1, 10, 9, null)], array[t0, pg_temp.resp(1, 10, 6, 'Interesse em conversar')],
      '0/1 1/0', '1:central/vazio 1:central_fila/nao', '1:central/interessado'),
    -- sem recusa marcada, a da fila sai quando a Copies tem qualquer resposta de gente, e o interesse de lá fica como está
    ('ninguém marcou, sem interesse reconhecido', null, '', array[t0, pg_temp.resp(1, 10, 7, 'Vai ver com o time')], null, '1/0 0/0', '1:central/vazio', null),
    ('ninguém marcou, indicou', null, '', array[t0, pg_temp.resp(1, 10, 7, 'Indicou outra pessoa')], null, '1/0 0/0', '1:central/indicou', null),
    ('ninguém marcou, interessado', null, '', array[t0, pg_temp.resp(1, 10, 7, 'Interesse em conversar')], null, '1/0 0/0', '1:central/interessado', null),
    ('ninguém marcou, resposta de outro toque', null, '', array[pg_temp.resp(0, 14, 12, 'Interesse em conversar'), t1], null, '1/0 0/0', '0:central/interessado', null),
    ('ninguém marcou, só a automática', null, '', array[t0, pg_temp.resp(1, 10, 7, 'Resposta automática')], null, '0/0 0/0', '1:central/vazio 1:central_fila/vazio', null)
    ) v(nome, na_fila, preparo, dia1, dia2, conta, fica1, fica2) loop
    begin
      if x.preparo = 'toque 2' then
        perform banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'respondeu', pg_temp.dm(14) || E' · Convite de conexão enviado\n'
          || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n' || pg_temp.dm(8) || ' · E-mail 1 enviado')), null, false);
        update banco_central.respostas set toque_id = (select id from banco_central.toques where inscricao_id = v_c and toque_n = 2) where inscricao_id = v_c;
      elsif x.preparo = 'sem data' then
        update banco_central.respostas set recebida_em = null where inscricao_id = v_c;
      elsif x.preparo in ('excluída', 'duas') then
        insert into banco_central.respostas (inscricao_id, toque_id, recebida_em, tipo, interesse, fonte, excluido_em)
        select v_c, v_t1, pg_temp.dia(d)::timestamp at time zone 'America/Sao_Paulo', 'humana', case x.preparo when 'excluída' then 'interessado' end, 'central',
               case x.preparo when 'excluída' then now() end
          from unnest(case x.preparo when 'duas' then array[6, 5] else array[5] end) d;
      end if;
      update banco_central.respostas set interesse = x.na_fila where inscricao_id = v_c and fonte = 'central_fila';
      if (x.na_fila is not null) is distinct from exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = v_p) then raise exception 'FALHOU o preparo do 7a'; end if;
      for d in 1..2 loop
        perform pg_temp.carga(jsonb_build_array(pg_temp.contato('C', 'Em trabalho', to_jsonb(case when d = 2 then coalesce(x.dia2, x.dia1) else x.dia1 end))), '7a, dia ' || d);
        v_antes := pg_temp.retrato();
        update banco_central.abas_fila set ligada = false where aba = 'Fila | Sinais CMO';
        r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', c_linha, null, false);
        update banco_central.abas_fila set ligada = true where aba = 'Fila | Sinais CMO';
        if pg_temp.retrato() is distinct from v_antes then raise exception 'FALHOU 7a, %, dia %: a aba desligada mexeu na resposta', x.nome, d; end if;
        perform pg_temp.confere('7a, ' || x.nome || ', em conferência', banco_central.fila_grava_cadencia('Fila | Sinais CMO', c_linha, null, true)->'contagens', r->'contagens');
        if pg_temp.retrato() is distinct from v_antes then raise exception 'FALHOU 7a, %, dia %: a conferência mexeu na resposta', x.nome, d; end if;
        perform pg_temp.confere('7a, ' || x.nome || ', gravando', (banco_central.fila_grava_cadencia('Fila | Sinais CMO', c_linha, null, false)->'contagens') - 'resposta_a_classificar'::text,
                                (r->'contagens') - 'resposta_a_classificar'::text);
        if (r#>>'{contagens,respostas_trocadas}') || '/' || (r#>>'{contagens,nao_quero_mantido}') is distinct from split_part(x.conta, ' ', d) then
          raise exception 'FALHOU 7a, %, dia %: contagens %', x.nome, d, pg_temp.cont(r);
        end if;
        select string_agg(t.toque_n || ':' || y.fonte || '/' || coalesce(y.interesse, 'vazio'), ' ' order by t.toque_n, y.fonte, y.interesse) into v_veio
          from banco_central.respostas y join banco_central.toques t on t.id = y.toque_id where y.inscricao_id = v_c and y.excluido_em is null;
        if v_veio is distinct from (case when d = 2 then coalesce(x.fica2, x.fica1) else x.fica1 end)
           or (v_veio like '%/nao%') is distinct from exists (select 1 from cockpit.pessoas_bloqueadas() b where b.pessoa_id = v_p) then
          raise exception 'FALHOU 7a, %, dia %: ficou %', x.nome, d, v_veio;
        end if;
        if x.preparo = 'duas' and (select interesse from banco_central.respostas where inscricao_id = v_c and fonte = 'central' and excluido_em is null order by recebida_em desc limit 1) is distinct from 'nao' then
          raise exception 'FALHOU 7a, %: a recusa foi para a mais antiga', x.nome;
        end if;
      end loop;
      raise exception 'desfaz' using errcode = 'P0560';
    exception when sqlstate 'P0560' then null;
    end;
  end loop;
  raise notice 'o "não quero" da fila só sai com o "interessado" da mesma resposta: 25 casos, dois dias seguidos';
end $t$;

-- 7b. O envio anotado errado na fila: quem corrige, e quem não corrige, antes e depois de a Copies assumir ------------------
create function pg_temp.envios(p_k text) returns text language sql as $$
  select string_agg(t.toque_n || ':' || t.envio || ':' || coalesce((pg_temp.dia(0) - (t.enviado_em at time zone 'America/Sao_Paulo')::date)::text, '-'), ' ' order by t.toque_n)
    from banco_central.toques t where t.inscricao_id = (pg_temp.insc(p_k)).id and t.excluido_em is null $$;
do $t$
declare r jsonb; x record; v_antes text; v_convite text := pg_temp.dm(14) || E' · Convite de conexão enviado\n';
begin
  -- C: o convite saiu há 14 dias, e o LinkedIn 1 está anotado como enviado há 10. Primeiro, só na fila: a data nova vale
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'enviado', v_convite || pg_temp.dm(9) || ' · LinkedIn 1 enviado')), null, false);
  if r#>>'{contagens,toques_alterados}' is distinct from '1' or pg_temp.envios('C') is distinct from '0:enviado:14 1:enviado:9' then
    raise exception 'FALHOU: a data corrigida na fila não chegou: % %', pg_temp.envios('C'), pg_temp.cont(r);
  end if;
  -- "não enviado" no lugar de "enviado", ou a linha tirada: o envio fica, e é contado
  for x in select * from (values ('não enviado', pg_temp.dm(9) || ' · LinkedIn 1 não enviado'), ('linha tirada', '')) v(nome, linha) loop
    v_antes := pg_temp.retrato();
    r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'enviado', v_convite || x.linha)), null, false);
    if pg_temp.retrato() is distinct from v_antes or r#>>'{contagens,toque_sumiu_do_texto}' is distinct from '1' then
      raise exception 'FALHOU, antes da Copies, %: % %', x.nome, pg_temp.envios('C'), pg_temp.cont(r);
    end if;
  end loop;

  -- a Copies assume a inscrição, sem falar do LinkedIn 1: nenhuma correção na fila muda o envio, e a linha é contada
  perform pg_temp.carga(jsonb_build_array(pg_temp.contato('C', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(14)), pg_temp.toque(2, pg_temp.dia(1))))), 'errado 1');
  v_antes := pg_temp.retrato();
  for x in select * from (values ('data', pg_temp.dm(8) || ' · LinkedIn 1 enviado'), ('não enviado', pg_temp.dm(9) || ' · LinkedIn 1 não enviado'), ('linha tirada', '')) v(nome, linha) loop
    r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'enviado', v_convite || x.linha)), null, false);
    if pg_temp.retrato() is distinct from v_antes or pg_temp.envios('C') is distinct from '0:enviado:14 1:enviado:9 2:enviado:1'
       or r#>>'{contagens,ja_na_cadencia}' is distinct from '1' or r#>>'{contagens,toques_so_na_fila}' is distinct from '0'
       or r#>>'{contagens,toque_sumiu_do_texto}' is distinct from '0' then
      raise exception 'FALHOU, depois da Copies, %: % %', x.nome, pg_temp.envios('C'), pg_temp.cont(r);
    end if;
  end loop;

  -- quem corrige é a Copies: "Enviado" com a data certa e, na cópia seguinte, "Não enviado". A fila segue com a linha errada
  for x in select * from (values (1, pg_temp.toque(1, pg_temp.dia(8)), '1:enviado:8'),
                                 (2, pg_temp.toque(1, pg_temp.dia(8)) || '{"envio": "nao_enviado", "enviado_em": null}', '1:nao_enviado:-')) v(n, toque, fica) loop
    perform pg_temp.carga(jsonb_build_array(pg_temp.contato('C', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(14)), x.toque, pg_temp.toque(2, pg_temp.dia(1))))), 'errado, cópia ' || x.n);
    r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'enviado', v_convite || pg_temp.dm(9) || ' · LinkedIn 1 enviado')), null, false);
    if pg_temp.envios('C') is distinct from '0:enviado:14 ' || x.fica || ' 2:enviado:1' or r#>>'{contagens,toques_so_na_fila}' is distinct from (x.n - 1)::text then
      raise exception 'FALHOU a correção pela Copies, cópia %: % %', x.n, pg_temp.envios('C'), pg_temp.cont(r);
    end if;
  end loop;
  raise notice 'envio errado: a fila corrige a data até a Copies assumir; o envio que não houve, só a Copies desfaz';
  raise exception 'desfaz' using errcode = 'P0560';
exception when sqlstate 'P0560' then null;
end $t$;

-- 8. A pessoa entra depois na Copies: a cópia acha a mesma inscrição, passa a mandar nela, e a fila para -------------------
do $t$
declare
  r jsonb; v_ins bigint := (pg_temp.insc('C')).id; v_resp int; v_antes text;
  -- com a repositorio_21 (MOT-562), a Central que confirma o envio com a data passa a ser a origem do toque
  v_toques constant text := format('0:14:%1$s:com 1:10:%1$s:com 2:1:central:sem', case when exists (select 1 from information_schema.columns
    where table_schema = 'banco_central' and table_name = 'toques' and column_name = 'envio_cockpit_em') then 'central' else 'central_fila' end);
begin
  r := pg_temp.carga(jsonb_build_array(
    pg_temp.contato('A', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(12)), pg_temp.toque(1, pg_temp.dia(8)))),
    pg_temp.contato('N', 'Em trabalho', '[]'::jsonb, false),
    pg_temp.contato('T', 'Vai começar', '[]'::jsonb),
    -- C tem o mesmo andamento nas duas abas: só os toques dizem que a Copies assumiu. Em D, só o andamento diz
    pg_temp.contato('D', 'Pausado', '[]'::jsonb),
    pg_temp.contato('C', 'Em trabalho', jsonb_build_array(pg_temp.toque(0, pg_temp.dia(14)), pg_temp.toque(1, pg_temp.dia(10), 'Resposta na Copies'),
                    pg_temp.toque(2, pg_temp.dia(1))))), 'dia 3');
  -- zero divergência: a inscrição criada pela fila não vira "sumiu_da_aba" nem contato novo
  if r->>'divergencias' is distinct from '0' or r#>>'{contagens,inscricoes_novas}' is not null then raise exception 'FALHOU a carga do dia 3: %', r; end if;
  if (pg_temp.insc('C')).id is distinct from v_ins or pg_temp.toques('C') is distinct from v_toques then
    raise exception 'FALHOU: a Copies não reaproveitou a inscrição de C: %', pg_temp.toques('C');
  end if;
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(
    pg_temp.linha('C', 'cortado', pg_temp.dm(13) || E' · Convite de conexão enviado\n' || pg_temp.dm(4) || ' · LinkedIn 2 enviado'),
    pg_temp.linha('D', 'enviado', pg_temp.dm(14) || E' · Convite de conexão enviado\n' || pg_temp.dm(3) || ' · Convite de conexão enviado')), null, false);
  if r#>>'{contagens,ja_na_cadencia}' is distinct from '2' or r#>>'{contagens,toques_so_na_fila}' is distinct from '1' or r#>>'{contagens,respostas_trocadas}' is distinct from '1' then
    raise exception 'FALHOU: a fila ainda manda em C: %', pg_temp.cont(r);
  end if;
  if (pg_temp.insc('D')).andamento is distinct from 'Pausado' then raise exception 'FALHOU: a fila escreveu em D depois de a Copies assumir'; end if;
  if (pg_temp.insc('C')).andamento is distinct from 'Em trabalho' or pg_temp.toques('C') is distinct from v_toques then
    raise exception 'FALHOU: a fila escreveu em C depois de a Copies assumir';
  end if;
  -- uma resposta só, a da Copies; a da fila fica marcada como excluída, não apagada
  if (select string_agg(fonte || ':' || (excluido_em is not null)::text, ' ' order by fonte) from banco_central.respostas where inscricao_id = v_ins)
     is distinct from 'central:false central_fila:true' then
    raise exception 'FALHOU: C ficou com a resposta em dobro, ou sem a da Copies';
  end if;
  v_antes := pg_temp.retrato();
  perform banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('C', 'respondeu', pg_temp.dm(13) || ' · Convite de conexão enviado')), null, false);
  if pg_temp.retrato() is distinct from v_antes then raise exception 'FALHOU: a fila escreveu em C na rodada seguinte'; end if;

  -- o que alguém excluiu não volta
  delete from banco_central.inscricoes where id = (pg_temp.insc('H')).id;
  delete from banco_central.toques where inscricao_id = (pg_temp.insc('B')).id and toque_n = 2;
  delete from banco_central.respostas where inscricao_id = (pg_temp.insc('B')).id;
  v_antes := pg_temp.retrato();
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(
    pg_temp.linha('H', 'enviado', pg_temp.dm(9) || E' · Convite de conexão enviado\n' || pg_temp.dm(6) || ' · LinkedIn 1 enviado'),
    pg_temp.linha('B', 'respondeu', pg_temp.dm(13) || E' · Convite de conexão enviado\n' || pg_temp.dm(10) || E' · LinkedIn 1 enviado\n' || pg_temp.dm(2) || ' · E-mail 1 enviado')), null, false);
  if pg_temp.retrato() is distinct from v_antes or r#>>'{contagens,inscricao_excluida}' is distinct from '1' or r#>>'{contagens,toque_excluido}' is distinct from '1' then
    raise exception 'FALHOU: algo excluído voltou: %', pg_temp.cont(r);
  end if;

  -- o texto não tem o ano: um toque gravado em outro ano, com o mesmo dia e mês, fica como está
  update banco_central.toques set enviado_em = enviado_em - interval '4 years' where inscricao_id = (pg_temp.insc('R')).id;
  v_antes := pg_temp.retrato();
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('R', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
  if pg_temp.retrato() is distinct from v_antes or r#>>'{contagens,toques_alterados}' is distinct from '0' then raise exception 'FALHOU: o ano do toque gravado mudou: %', pg_temp.cont(r); end if;
  -- nem quando a linha muda por outro motivo, como o sinal que faltava
  update banco_central.toques set sinal_id = null where inscricao_id = (pg_temp.insc('R')).id;
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('R', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
  if r#>>'{contagens,toques_alterados}' is distinct from '1' or exists (select 1 from banco_central.toques where inscricao_id = (pg_temp.insc('R')).id
       and (sinal_id is null or (enviado_em at time zone 'America/Sao_Paulo')::date is distinct from (pg_temp.dia(5) - interval '4 years')::date)) then
    raise exception 'FALHOU: ao ganhar o sinal, o toque de outro ano mudou de data, ou não ganhou';
  end if;

  -- R entra na Copies sem o perfil: a cópia não tem como ligar as duas, então a fila avisa e segue com a dela
  perform pg_temp.carga(jsonb_build_array(pg_temp.contato('R', 'Em trabalho', '[]'::jsonb, false)), 'dia 4');
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(pg_temp.linha('R', 'cortado', pg_temp.dm(5) || ' · Convite de conexão enviado')), null, false);
  if r#>>'{contagens,mesmo_nome_sem_perfil}' is distinct from '1' or r#>>'{contagens,inscricoes_alteradas}' is distinct from '1' then
    raise exception 'FALHOU: R também está na Copies sem perfil, e a fila não avisou ou parou: %', pg_temp.cont(r);
  end if;
  raise notice 'Copies depois da fila: a mesma inscrição, uma resposta só, 0 divergências; excluído não volta';
end $t$;

-- 9. Cadência fechada, aba do outro tipo e pessoa com pedido de exclusão ----------------------------------------------------
do $t$
declare r jsonb; v_antes text; v_ok boolean; v_caso text; v_cad bigint := (select cadencia_id from banco_central.abas_fila where aba = 'Fila | Sinais CMO');
begin
  begin perform banco_central.fila_grava_cadencia('Fila | Direito USP', '[]'::jsonb); v_ok := false; exception when raise_exception then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: a aba de seleção passou pela função de cadência'; end if;
  begin perform banco_central.fila_grava_cadencia('Fila | Não existe', '[]'::jsonb); v_ok := false; exception when raise_exception then v_ok := true; end;
  if not v_ok then raise exception 'FALHOU: aba sem cadastro passou'; end if;

  insert into banco_central.lapides (chave_hash, motivo, versao_hash)
    select h, 'eliminacao_lgpd', 1 from unnest(banco_central.hashes_lapide(array['linkedin:pedido-de-exclusao-teste'])) h;
  r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', jsonb_build_array(
    pg_temp.linha('x', 'enviado', pg_temp.dm(5) || ' · Convite de conexão enviado', '', '', 'https://www.linkedin.com/in/pedido-de-exclusao-teste')), null, false);
  if r#>>'{contagens,fora_por_lapide}' is distinct from '1' or r#>>'{contagens,sem_pessoa}' is distinct from '0' then raise exception 'FALHOU a pessoa com pedido de exclusão: %', pg_temp.cont(r); end if;

  foreach v_caso in array array['cadência fechada', 'cadência excluída', 'estratégia excluída'] loop
    begin
      if v_caso = 'cadência fechada' then update banco_central.cadencias set fechada_em = now() where id = v_cad;
      elsif v_caso = 'cadência excluída' then update banco_central.cadencias set excluido_em = now() where id = v_cad;
      else update banco_central.estrategias set excluido_em = now() where id = (select estrategia_id from banco_central.cadencias where id = v_cad);
      end if;
      v_antes := pg_temp.retrato();
      r := banco_central.fila_grava_cadencia('Fila | Sinais CMO', (select l from dia1), null, false);
      if pg_temp.retrato() is distinct from v_antes or r#>>'{avisos,0,tipo}' is distinct from 'cadencia_fechada_ou_excluida' then raise exception 'FALHOU %: %', v_caso, r->'avisos'; end if;
      raise exception 'desfaz' using errcode = 'P0560';
    exception when sqlstate 'P0560' then null;
    end;
  end loop;
  raise notice 'cadência fechada ou excluída, aba do outro tipo e pedido de exclusão: nada é gravado';
end $t$;
