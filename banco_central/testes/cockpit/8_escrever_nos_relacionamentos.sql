\set ON_ERROR_STOP on
-- Ensaio da cockpit_8 (MOT-510, escrever nos Relacionamentos), nas tabelas, visões e gatilhos reais da cadeia inteira.
-- Quem roda é o ensaio_8.py, num banco descartável. Nunca rodar no Supabase. Dados inventados.
--   g1  grava os seis campos, devolve a versão seguinte, e nenhuma outra coluna do relacionamento muda
--   g2  a leitura mostra o que foi gravado, com a versão nova, e o relacionamento troca de aba com a situação
--   g3  em branco (vazio, espaços, quebra de linha, nulo) apaga; o texto gravado perde só as pontas
--   g4  versão velha, futura e nula: PT409, e nada muda
--   g5  valor fora do aceito: 22023, nada muda, e o erro não traz nada do que foi digitado
--   g6  retomada: só dia, só mês, nenhum; os limites de data valem
--   g7  o tamanho do limite passa; um a mais, não
--   g8  inexistente, excluído, sem número e bloqueado dão exatamente o mesmo erro, nas duas funções
--   i1  a conversa entra com canal, resumo sem as pontas, quem do login e fonte; a leitura mostra
--   i2  hoje guarda a hora; dia passado fica no mesmo dia em São Paulo; amanhã, sem dia e antigo demais são recusados
--   i3  canal fora da lista, resumo vazio e longo demais: 22023, sem o texto no erro, e nada entra
--   i4  a mesma conversa de novo devolve a mesma linha; outro resumo, canal, dia, pessoa, relacionamento ou uma excluída, não
--   b1 a b9  cada bloqueio recusa as duas escritas, e o mesmo relacionamento sem o bloqueio grava (controle negativo):
--       opt-out, exclusão marcada, descadastro, recusou, eliminação, "não quero" da pessoa, "não quero" pela chave de uma
--       inscrição sem pessoa, e o caso do MOT-523: "não quero" na própria inscrição, sem pessoa (b8) e de outra (b9)
--   a1  anon é recusado; a2  logado que não é membro, e sem login, é recusado e não escreve
--   a3  quem executa o quê, security definer/invoker, search_path e volatilidade; as tabelas seguem fechadas
--   u1  a auditoria das duas escritas traz o e-mail de quem gravou, de cada pessoa, e a origem; app.usuario de fora não vale
--   l1  a leitura é a da cockpit_7 com um campo a mais por item, com a versão certa

create table public.casos (k text primary key, v text not null);

-- Roda a consulta como um papel, com o login dado, e devolve o resultado ou "SQLSTATE|mensagem|detalhe|dica|contexto"
create function public.como(p_sub text, p_sql text, p_papel text default 'authenticated') returns text
language plpgsql as $$
declare v text; m text; d text; h text; c text;
begin
  perform set_config('request.jwt.claims', case when p_sub is null then '' else json_build_object('sub', p_sub)::text end, true);
  perform set_config('role', p_papel, true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
exception when others then
  get stacked diagnostics m = message_text, d = pg_exception_detail, h = pg_exception_hint, c = pg_exception_context;
  -- do contexto, só os quadros das funções do Cockpit: os de baixo são este ensaio, com a consulta escrita por extenso
  return sqlstate || '|' || m || '|' || d || '|' || h || '|' || split_part(c, E'\nSQL statement "select cockpit.', 1);
end $$;

create function public.um() returns text language sql as $$ select '00000000-0000-4000-8000-000000000801' $$;
create function public.dois() returns text language sql as $$ select '00000000-0000-4000-8000-000000000802' $$;
create function public.fora() returns text language sql as $$ select '00000000-0000-4000-8000-000000000803' $$;
create function public.rel(p_rotulo text) returns bigint language sql as $$
  select r.id from banco_central.relacionamentos r where r.fonte_ref = p_rotulo $$;
create function public.versao(p_rotulo text) returns int language sql as $$
  select r.versao from banco_central.relacionamentos r where r.fonte_ref = p_rotulo $$;
create function public.foto() returns text language sql as $$
  select md5(coalesce((select jsonb_agg(to_jsonb(r) order by r.id) from banco_central.relacionamentos r), '[]')::text
          || coalesce((select jsonb_agg(to_jsonb(h) order by h.id) from banco_central.relacionamento_interacoes h), '[]')::text) $$;
-- grava só o próximo passo e registra uma conversa, na versão atual
create function public.gravar(p_sub text, p_rotulo text, p_passo text) returns text language sql as $$
  select public.como(p_sub, format('select cockpit.gravar_relacionamento(%s, %s, ''retomar'', %L, null, null, null, null)',
                                   public.rel(p_rotulo), public.versao(p_rotulo), p_passo)) $$;
create function public.conversar(p_sub text, p_rotulo text, p_resumo text) returns text language sql as $$
  select public.como(p_sub, format('select cockpit.registrar_interacao(%s, (now() at time zone ''America/Sao_Paulo'')::date, ''email'', %L)',
                                   public.rel(p_rotulo), p_resumo)) $$;
create procedure public.caso(p_k text, p_falhas text) language sql as $$
  insert into public.casos values (p_k, coalesce(nullif(p_falhas, ''), 'ok')) $$;

-- Dados -------------------------------------------------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  (public.um()::uuid, 'Qualificadora.Um@motim.cc', now()), (public.dois()::uuid, 'qualificador.dois@motim.cc', now()),
  (public.fora()::uuid, 'alguem@fora.test', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id in (public.um()::uuid, public.dois()::uuid, public.fora()::uuid);

insert into banco_central.empresas (chave, chave_fraca, nome) values ('linkedin:empresa-esc', false, 'Empresa Escrita Teste');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'linkedin:esc-' || k, 'Pessoa Teste ' || k, 'Cargo', (select id from banco_central.empresas where chave = 'linkedin:empresa-esc'),
       'https://www.linkedin.com/in/esc-' || k
from unnest(array['livre', 'outra', 'excluida', 'optout', 'marcada', 'descadastro', 'recusou', 'eliminacao', 'naoquero',
                  'chave', 'semdono', 'deoutra', 'quemdisse', 'corrida', 'apagada', 'apagada2', 'saiu', 'clique']) k;
insert into banco_central.estrategias (codigo, nome) values ('E-ESC', 'Estratégia de teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select id, v.c, v.c from banco_central.estrategias, (values ('C-ESC'), ('C-ESC2')) v(c) where codigo = 'E-ESC';
-- uma inscrição por pessoa; a de semdono e a solta ficam sem pessoa ligada
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, p.id, p.empresa_id, p.chave from banco_central.cadencias c, banco_central.pessoas p
where c.codigo = 'C-ESC' and p.chave like 'linkedin:esc-%';
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato)
select c.id, null, null, k from banco_central.cadencias c, unnest(array['linkedin:esc-chave', 'linkedin:esc-solta']) k where c.codigo = 'C-ESC2';
insert into banco_central.relacionamentos (pessoa_id, empresa_id, estrategia_id, inscricao_id, situacao, motivo_abertura, contexto,
                                           proximo_passo, prometido, canal, responsavel, retomar_em, hubspot_deal_id, fonte, fonte_ref)
select p.id, p.empresa_id, e.id, i.id, 'retomar', 'pediu_material', 'Contexto de antes', 'Passo de antes', 'Promessa de antes',
       'linkedin', 'Dono de antes', '2026-12-01', 'negocio-1', 'carga de teste', substr(p.chave, 14)
from banco_central.pessoas p join banco_central.estrategias e on e.codigo = 'E-ESC'
join banco_central.inscricoes i on i.chave_contato =
     case p.chave when 'linkedin:esc-semdono' then 'linkedin:esc-solta' when 'linkedin:esc-deoutra' then 'linkedin:esc-quemdisse' else p.chave end
 and i.cadencia_id = (select id from banco_central.cadencias where codigo = case p.chave when 'linkedin:esc-semdono' then 'C-ESC2' else 'C-ESC' end)
where p.chave like 'linkedin:esc-%' and p.chave <> 'linkedin:esc-quemdisse';
update banco_central.relacionamentos set excluido_em = now() where fonte_ref = 'excluida';

-- daqui em diante, um caso que der erro não esconde os outros: ele fica sem resultado, e o ensaio_8.py o conta como falha
\set ON_ERROR_STOP off

-- l1, antes de qualquer escrita: a public.ler_antes é a ler_relacionamentos da cockpit_7, guardada pelo ensaio_8.py
do $$
declare f text := ''; novo jsonb; antes jsonb; n int;
begin
  update banco_central.relacionamentos set contexto = 'Contexto de antes ' where fonte_ref = 'outra';  -- a versão vai a 1
  novo := public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)');
  antes := public.como(public.um(), 'select relacionamentos from public.ler_antes(null)');
  select count(*) into n from jsonb_array_elements(novo -> 'retomar');
  if n < 15 then f := f || ' só ' || n || ' itens;'; end if;
  if (select jsonb_agg(x - 'versao_do_registro' order by o) from jsonb_array_elements(novo -> 'retomar') with ordinality t(x, o))
       is distinct from antes -> 'retomar' or novo - 'retomar' is distinct from antes - 'retomar' then
    f := f || ' não é a de antes com um campo a mais;'; end if;
  if exists (select 1 from jsonb_array_elements(novo -> 'retomar') x join banco_central.relacionamentos r on r.id = (x ->> 'relacionamento')::bigint
             where jsonb_typeof(x -> 'versao_do_registro') is distinct from 'number' or (x ->> 'versao_do_registro')::int <> r.versao)
     or public.versao('outra') <> 1 then f := f || ' versão errada;'; end if;
  call public.caso('l1', f);
end $$;

-- g1 a g3 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; antes jsonb; depois jsonb; v text; j jsonb; mudou text;
begin
  select to_jsonb(r) into antes from banco_central.relacionamentos r where r.fonte_ref = 'livre';
  v := public.como(public.um(), format($q$select cockpit.gravar_relacionamento(%s, 0, 'com_vendas', E'  Mandar a proposta.\nNa segunda. \n', 'Proposta até sexta', ' Fulana do time ', '2027-02-10', null)$q$, public.rel('livre')));
  select to_jsonb(r) into depois from banco_central.relacionamentos r where r.fonte_ref = 'livre';
  if v is distinct from '1' or depois ->> 'versao' <> '1' then f := f || ' devolveu ' || coalesce(v, 'nada') || ';'; end if;
  if (depois ->> 'situacao', depois ->> 'proximo_passo', depois ->> 'prometido', depois ->> 'responsavel', depois ->> 'retomar_em', depois ->> 'retomar_mes')
     is distinct from ('com_vendas', E'Mandar a proposta.\nNa segunda.', 'Proposta até sexta', 'Fulana do time', '2027-02-10', null) then
    f := f || ' campos errados: ' || depois::text; end if;
  select string_agg(k, ',' order by k) into mudou from jsonb_object_keys(depois) k where antes -> k is distinct from depois -> k;
  if mudou <> 'atualizado_em,atualizado_por,prometido,proximo_passo,responsavel,retomar_em,situacao,versao' then f := f || ' mudou: ' || mudou; end if;
  call public.caso('g1', f);

  f := '';
  j := public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)');
  if not exists (select 1 from jsonb_array_elements(j -> 'com_vendas') x where x ->> 'relacionamento' = public.rel('livre')::text
                 and x ->> 'versao_do_registro' = '1' and x ->> 'prometido' = 'Proposta até sexta' and x ->> 'responsavel' = 'Fulana do time'
                 and x ->> 'proximo_passo' = E'Mandar a proposta.\nNa segunda.' and x ->> 'retomar_em' = '2027-02-10')
     or exists (select 1 from jsonb_array_elements(j -> 'retomar') x where x ->> 'relacionamento' = public.rel('livre')::text) then
    f := f || ' a leitura não mostra: ' || (j -> 'com_vendas')::text; end if;
  call public.caso('g2', f);

  f := '';
  v := public.como(public.dois(), format($q$select cockpit.gravar_relacionamento(%s, 1, 'historico', '', E' \t\r\n', null, null, null)$q$, public.rel('livre')));
  select to_jsonb(r) into depois from banco_central.relacionamentos r where r.fonte_ref = 'livre';
  if v is distinct from '2' or depois ->> 'situacao' <> 'historico'
     or num_nonnulls(depois ->> 'proximo_passo', depois ->> 'prometido', depois ->> 'responsavel', depois ->> 'retomar_em', depois ->> 'retomar_mes') <> 0 then
    f := f || ' ' || coalesce(v, 'nulo') || ' ' || depois::text; end if;
  call public.caso('g3', f);
end $$;

-- g4 a g8 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; foto text; v text; x text; c text; bons text[];
begin
  foto := public.foto();
  foreach x in array array['0', '1', '3', 'null'] loop
    v := public.como(public.um(), format($q$select cockpit.gravar_relacionamento(%s, %s, 'retomar', 'SEGREDO-DIGITADO', null, null, null, null)$q$, public.rel('livre'), x));
    if v not like 'PT409|cockpit: outra pessoa gravou antes; recarregue|||%' or v like '%SEGREDO-DIGITADO%' then f := f || ' versão ' || x || ': ' || v; end if;
  end loop;
  if foto <> public.foto() then f := f || ' mudou;'; end if;
  call public.caso('g4', f);

  -- os argumentos depois do id e da versão; o texto digitado não pode voltar no erro
  f := '';
  foreach x in array array[
    $q$'SEGREDO-DIGITADO', 'SEGREDO-DIGITADO', null, null, null, null$q$, $q$null, 'SEGREDO-DIGITADO', null, null, null, null$q$,
    $q$'', 'SEGREDO-DIGITADO', null, null, null, null$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, '2027-01-05', '2027-01-01'$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, null, '2027-01-02'$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, 'infinity', null$q$, $q$'retomar', 'SEGREDO-DIGITADO', null, null, '-infinity', null$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, null, 'infinity'$q$, $q$'retomar', 'SEGREDO-DIGITADO', null, null, null, '-infinity'$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, '2019-12-31', null$q$, $q$'retomar', 'SEGREDO-DIGITADO', null, null, '2100-01-01', null$q$,
    $q$'retomar', 'SEGREDO-DIGITADO', null, null, null, '2019-12-01'$q$, $q$'retomar', 'SEGREDO-DIGITADO', null, null, null, '2100-01-01'$q$,
    $q$'retomar', 'SEGREDO-DIGITADO' || repeat('x', 1985), null, null, null, null$q$,
    $q$'retomar', null, 'SEGREDO-DIGITADO' || repeat('x', 1985), null, null, null$q$,
    $q$'retomar', null, null, 'SEGREDO-DIGITADO' || repeat('x', 185), null, null$q$] loop
    v := public.como(public.um(), format('select cockpit.gravar_relacionamento(%s, 2, %s)', public.rel('livre'), x));
    if v not like '22023|cockpit: %|||%' or v like '%SEGREDO%' then f := f || ' [' || x || ']: ' || coalesce(v, 'nulo'); end if;
  end loop;
  if foto <> public.foto() then f := f || ' mudou;'; end if;
  call public.caso('g5', f);

  f := '';
  foreach x in array array[$q$'2020-01-01', null|2020-01-01|$q$, $q$'2099-12-31', null|2099-12-31|$q$, $q$null, '2020-01-01'||2020-01-01$q$,
                           $q$null, '2099-12-01'||2099-12-01$q$, $q$null, '2027-03-01'||2027-03-01$q$, $q$null, null||$q$] loop
    v := public.como(public.um(), format($q$select cockpit.gravar_relacionamento(%s, %s, 'concluido', null, null, null, %s)$q$, public.rel('livre'), public.versao('livre'), split_part(x, '|', 1)));
    select coalesce(r.retomar_em::text, '') || '|' || coalesce(r.retomar_mes::text, '') into c from banco_central.relacionamentos r where r.fonte_ref = 'livre';
    if v !~ '^\d+$' or c <> split_part(x, '|', 2) || '|' || split_part(x, '|', 3) then f := f || ' [' || x || ']: ' || coalesce(v, 'nulo') || ' ' || c; end if;
  end loop;
  call public.caso('g6', f);

  f := '';
  v := public.como(public.um(), format($q$select cockpit.gravar_relacionamento(%s, %s, 'retomar', repeat('é', 2000), repeat('é', 2000), repeat('é', 200), null, null)$q$, public.rel('livre'), public.versao('livre')));
  if v !~ '^\d+$' or not exists (select 1 from banco_central.relacionamentos r where r.fonte_ref = 'livre' and length(r.proximo_passo) = 2000
                                 and length(r.prometido) = 2000 and length(r.responsavel) = 200) then f := v; end if;
  call public.caso('g7', f);

  f := ''; foto := public.foto(); bons := '{}';
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:esc-optout';
  foreach x in array array['999999', 'null', public.rel('excluida')::text, public.rel('optout')::text] loop
    bons := bons || public.como(public.um(), format($q$select cockpit.gravar_relacionamento(%s, 0, 'retomar', 'SEGREDO', null, null, null, null)$q$, x))
                 || public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-01', 'email', 'SEGREDO')$q$, x));
  end loop;
  -- o contexto (a pilha das funções) muda entre as duas; o que a API devolve é código, mensagem, detalhe e dica
  if (select count(*) from unnest(bons) b where b like 'P0002|cockpit: este relacionamento não está mais disponível|||%' and b not like '%SEGREDO%') <> 8 then
    f := f || ' ' || array_to_string(bons, ' // '); end if;
  if foto <> public.foto() then f := f || ' mudou;'; end if;
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:esc-optout';
  call public.caso('g8', f);
end $$;

-- i1 a i4 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; v text; h record; j jsonb; hoje date := (now() at time zone 'America/Sao_Paulo')::date; foto text; x text; a text; b text;
begin
  v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, %L, 'telefone', E' Ligou e pediu\no material. \n')$q$, public.rel('outra'), hoje));
  select * into h from banco_central.relacionamento_interacoes where id::text = v;
  if (h.relacionamento_id, h.canal, h.quem, h.resumo, h.fonte, h.excluido_em) is distinct from
     (public.rel('outra'), 'telefone', 'qualificadora.um@motim.cc', E'Ligou e pediu\no material.', 'cockpit', null::timestamptz) then
    f := f || ' ' || coalesce(v, 'nulo') || ' ' || coalesce(h::text, 'sem linha'); end if;
  j := public.como(public.dois(), 'select relacionamentos from cockpit.ler_relacionamentos(null)');
  if (select y -> 'historico' from jsonb_array_elements(j -> 'retomar') y where y ->> 'relacionamento' = public.rel('outra')::text)
     is distinct from jsonb_build_array(jsonb_build_object('em', hoje, 'canal', 'telefone', 'resumo', E'Ligou e pediu\no material.')) then f := f || ' a leitura não mostra;'; end if;
  if public.versao('outra') <> 1 then f := f || ' a conversa mexeu na versão;'; end if;
  call public.caso('i1', f);

  f := '';
  if h.em <> now() then f := f || ' hoje sem a hora: ' || h.em; end if;
  v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2020-01-01', 'reuniao', 'dia antigo')$q$, public.rel('outra')));
  if (select (i.em at time zone 'America/Sao_Paulo') from banco_central.relacionamento_interacoes i where i.id::text = v) is distinct from '2020-01-01 12:00'::timestamp then f := f || ' dia passado: ' || v; end if;
  foto := public.foto();
  foreach x in array array[quote_literal(hoje + 1), 'null', '''2019-12-31''', '''infinity''', '''-infinity'''] loop
    v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, %s, 'email', 'SEGREDO')$q$, public.rel('outra'), x));
    if v not like '22023|cockpit: %|||%' or v like '%SEGREDO%' then f := f || ' ' || x || ': ' || coalesce(v, 'nulo'); end if;
  end loop;
  if foto <> public.foto() then f := f || ' entrou;'; end if;
  call public.caso('i2', f);

  f := '';
  foreach x in array array[$q$'SEGREDO', 'SEGREDO'$q$, $q$null, 'SEGREDO'$q$, $q$'email', null$q$, $q$'email', E' \t\r\n'$q$, $q$'email', 'SEGREDO' || repeat('x', 3994)$q$] loop
    v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-01', %s)$q$, public.rel('outra'), x));
    if v not like '22023|cockpit: %|||%' or v like '%SEGREDO%' then f := f || ' [' || x || ']: ' || coalesce(v, 'nulo'); end if;
  end loop;
  if foto <> public.foto() then f := f || ' entrou;'; end if;
  foreach x in array array['linkedin', 'email', 'whatsapp', 'reuniao', 'telefone'] loop
    v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-01', %L, repeat('é', 4000))$q$, public.rel('outra'), x));
    if v !~ '^\d+$' then f := f || ' ' || x || ': ' || v; end if;
  end loop;
  call public.caso('i3', f);

  f := '';
  a := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-02', 'email', 'a mesma')$q$, public.rel('outra')));
  b := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-02', 'email', ' a mesma ')$q$, public.rel('outra')));
  if a !~ '^\d+$' or a <> b then f := f || ' repetiu: ' || a || ' ' || b; end if;
  foreach x in array array[public.um() || '|outra|2026-12-02|email|outra coisa', public.um() || '|outra|2026-12-02|whatsapp|a mesma',
                           public.um() || '|outra|2026-12-03|email|a mesma', public.dois() || '|outra|2026-12-02|email|a mesma',
                           public.um() || '|corrida|2026-12-02|email|a mesma'] loop
    v := public.como(split_part(x, '|', 1), format('select cockpit.registrar_interacao(%s, %L, %L, %L)', public.rel(split_part(x, '|', 2)),
                     split_part(x, '|', 3), split_part(x, '|', 4), split_part(x, '|', 5)));
    if v !~ '^\d+$' or v = a then f := f || ' ' || x || ': ' || v; end if;
  end loop;
  update banco_central.relacionamento_interacoes set excluido_em = now() where id::text = a;
  v := public.como(public.um(), format($q$select cockpit.registrar_interacao(%s, '2026-12-02', 'email', 'a mesma')$q$, public.rel('outra')));
  if v !~ '^\d+$' or v = a then f := f || ' a excluída voltou;'; end if;
  call public.caso('i4', f);
end $$;

-- b1 a b9: põe o bloqueio, as duas recusam; tira o bloqueio, as duas gravam ------------------------------------------
create procedure public.bloqueio(p_k text, p_rotulo text, p_por text, p_tirar text) language plpgsql as $$
declare f text := ''; foto text; a text; b text;
begin
  execute p_por;
  foto := public.foto();
  a := public.gravar(public.um(), p_rotulo, 'passo do bloqueado'); b := public.conversar(public.um(), p_rotulo, 'conversa do bloqueado');
  if a not like 'P0002|%' then f := f || ' bloqueada gravou: ' || a; end if;
  if b not like 'P0002|%' then f := f || ' bloqueada conversou: ' || b; end if;
  if foto <> public.foto() then f := f || ' mudou;'; end if;
  execute p_tirar;
  a := public.gravar(public.um(), p_rotulo, 'passo do livre'); b := public.conversar(public.um(), p_rotulo, 'conversa do livre');
  if a !~ '^\d+$' or b !~ '^\d+$' then f := f || ' controle não gravou: ' || a || ' ' || b; end if;
  call public.caso(p_k, f);
end $$;

call public.bloqueio('b1', 'optout', $$update banco_central.pessoas set opt_out = true where chave = 'linkedin:esc-optout'$$,
                                     $$update banco_central.pessoas set opt_out = false where chave = 'linkedin:esc-optout'$$);
call public.bloqueio('b2', 'marcada', $$update banco_central.pessoas set excluido_motivo = 'pedido do contato' where chave = 'linkedin:esc-marcada'$$,
                                      $$update banco_central.pessoas set excluido_motivo = null where chave = 'linkedin:esc-marcada'$$);
call public.bloqueio('b3', 'descadastro', $$insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values ('apollo', 'esc-descadastro', 'linkedin:esc-descadastro', 'descadastro')$$,
  $$update banco_central.historico_contatos set bloqueio = null where id_na_fonte = 'esc-descadastro'$$);
call public.bloqueio('b4', 'recusou', $$insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values ('apollo', 'esc-recusou', 'linkedin:esc-recusou', 'recusou_comunicacao')$$,
  $$update banco_central.historico_contatos set bloqueio = null where id_na_fonte = 'esc-recusou'$$);
call public.bloqueio('b5', 'eliminacao', $$insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values ('apollo', 'esc-eliminacao', 'linkedin:esc-eliminacao', 'eliminacao_lgpd')$$,
  $$update banco_central.historico_contatos set bloqueio = null where id_na_fonte = 'esc-eliminacao'$$);
call public.bloqueio('b6', 'naoquero', $$insert into banco_central.respostas (inscricao_id, tipo, interesse) select id, 'humana', 'nao' from banco_central.inscricoes where chave_contato = 'linkedin:esc-naoquero'$$,
  $$update banco_central.respostas set interesse = 'interessado' where inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:esc-naoquero')$$);
call public.bloqueio('b7', 'chave', $$insert into banco_central.respostas (inscricao_id, tipo, interesse) select id, 'humana', 'nao' from banco_central.inscricoes where chave_contato = 'linkedin:esc-chave' and pessoa_id is null$$,
  $$update banco_central.respostas set interesse = 'interessado' where inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:esc-chave' and pessoa_id is null)$$);
call public.bloqueio('b8', 'semdono', $$insert into banco_central.respostas (inscricao_id, tipo, interesse) select id, 'humana', 'nao' from banco_central.inscricoes where chave_contato = 'linkedin:esc-solta'$$,
  $$update banco_central.respostas set interesse = 'interessado' where inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:esc-solta')$$);
call public.bloqueio('b9', 'deoutra', $$insert into banco_central.respostas (inscricao_id, tipo, interesse) select id, 'humana', 'nao' from banco_central.inscricoes where chave_contato = 'linkedin:esc-quemdisse'$$,
  $$update banco_central.respostas set interesse = 'interessado' where inscricao_id = (select id from banco_central.inscricoes where chave_contato = 'linkedin:esc-quemdisse')$$);

-- a1 a a3 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; g text; i text; foto text := public.foto(); v text; x text;
begin
  g := format($q$select cockpit.gravar_relacionamento(%s, %s, 'retomar', 'SEGREDO', null, null, null, null)$q$, public.rel('outra'), public.versao('outra'));
  i := format($q$select cockpit.registrar_interacao(%s, '2026-12-04', 'email', 'SEGREDO')$q$, public.rel('outra'));
  foreach x in array array[g, i] loop
    foreach v in array array[public.como(null, x, 'anon'), public.como(public.um(), x, 'anon'), public.como(public.um(), x, 'service_role')] loop
      if v not like '42501|permission denied%' then f := f || ' ' || v; end if;
    end loop;
  end loop;
  if foto <> public.foto() then f := f || ' escreveu;'; end if;
  call public.caso('a1', f);

  f := '';
  foreach x in array array[g, i] loop
    foreach v in array array[public.como(public.fora(), x), public.como(null, x), public.como('00000000-0000-4000-8000-000000000899', x)] loop
      if v not like '42501|cockpit: só para membro do SaaS|||%' then f := f || ' ' || v; end if;
    end loop;
  end loop;
  -- quem não é membro não descobre por outro erro se o relacionamento existe nem se o valor vale
  v := public.como(public.fora(), $q$select cockpit.gravar_relacionamento(999999, 0, 'errada', null, null, null, null, null)$q$)
    || public.como(public.fora(), $q$select cockpit.registrar_interacao(999999, null, 'errado', null)$q$);
  if v ~ '22023|P0002' then f := f || ' recusou depois: ' || v; end if;
  if foto <> public.foto() then f := f || ' escreveu;'; end if;
  call public.caso('a2', f);

  f := '';
  select string_agg(p.proname || ':' || p.prosecdef || ':' || p.provolatile::text || ':' || coalesce(array_to_string(p.proconfig, ','), 'sem') || ':'
                    || (select string_agg(r, '' order by r) from unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, p.oid, 'execute')), ' ' order by p.proname)
    into v from pg_proc p where p.pronamespace = 'cockpit'::regnamespace
     and p.proname in ('gravar_relacionamento', 'registrar_interacao', 'ler_relacionamentos');
  if v is distinct from 'gravar_relacionamento:true:v:search_path="":authenticated ler_relacionamentos:true:s:search_path="":authenticated registrar_interacao:true:v:search_path="":authenticated' then f := f || ' ' || coalesce(v, 'nenhuma'); end if;
  if not exists (select 1 from pg_proc p where p.oid = 'cockpit.travar_relacionamento(bigint)'::regprocedure and not p.prosecdef and p.provolatile = 'v'
                 and p.proconfig = array['search_path=""'] and not has_function_privilege('anon', p.oid, 'execute')
                 and not has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('service_role', p.oid, 'execute')) then f := f || ' travar_relacionamento;'; end if;
  if exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.pronamespace = 'cockpit'::regnamespace and a.grantee = 0
             and p.proname in ('gravar_relacionamento', 'registrar_interacao', 'ler_relacionamentos', 'travar_relacionamento')) then f := f || ' public executa;'; end if;
  foreach x in array array['select count(*) from banco_central.relacionamentos', 'select count(*) from banco_central.relacionamento_interacoes',
                           'update banco_central.relacionamentos set contexto = ''x'' returning 1'] loop
    v := public.como(public.um(), x);
    if v not like '42501|%' then f := f || ' ' || x || ': ' || coalesce(v, 'nulo'); end if;
  end loop;
  call public.caso('a3', f);
end $$;

-- u1 ----------------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; v text; a record; i bigint; n bigint;
begin
  select max(id) into n from banco_central.auditoria;
  perform set_config('app.usuario', 'FALSO', true), set_config('app.origem', 'FALSA', true);
  v := public.gravar(public.dois(), 'corrida', 'passo auditado');
  i := public.conversar(public.um(), 'corrida', 'conversa auditada')::bigint;
  select count(*) k, string_agg(tabela || ':' || operacao || ':' || feito_por || ':' || coalesce(origem, '-'), ' ' order by id) t,
         bool_or(depois ->> 'proximo_passo' = 'passo auditado' and antes ->> 'proximo_passo' = 'Passo de antes') passo into a
  from banco_central.auditoria where id > n;
  if a.t is distinct from 'relacionamentos:UPDATE:qualificador.dois@motim.cc:cockpit relacionamento_interacoes:INSERT:qualificadora.um@motim.cc:cockpit' or not a.passo then
    f := f || ' ' || coalesce(a.t, 'sem linha') || ' ' || v; end if;
  if (select atualizado_por from banco_central.relacionamentos where fonte_ref = 'corrida') is distinct from 'qualificador.dois@motim.cc'
     or (select criado_por || quem from banco_central.relacionamento_interacoes where id = i) is distinct from 'qualificadora.um@motim.ccqualificadora.um@motim.cc' then f := f || ' carimbo;'; end if;
  call public.caso('u1', f);
end $$;

do $$ begin raise notice 'ENSAIO cockpit_8: %', (select jsonb_object_agg(k, v) from public.casos); end $$;
