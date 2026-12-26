\set ON_ERROR_STOP on
-- Ensaio da cockpit_9 (MOT-561, escolher as aberturas que viram relacionamento), nas tabelas, visões e gatilhos reais da
-- cadeia inteira. Quem roda é o ensaio_9.py, num banco descartável. Nunca rodar no Supabase. Dados inventados.
--   l1  cada campo da lista, e nenhum a mais: a análise do time vai, o resumo da resposta não
--   l2  quem está na lista: só resposta humana "interessado" ou "indicou", sem relacionamento vivo da inscrição nem da
--       mesma pessoa na mesma estratégia; relacionamento excluído, de outra estratégia ou sem estratégia não tira
--   l3  a ordem (mais recente primeiro, sem data no fim) e as contagens
--   l4  com várias respostas, vale a mais recente que abriu; a sem data perde da com data; o canal vira o código da tela
--   l5  a inscrição sem pessoa ligada não entra na lista, conta em sem_pessoa e não pode ser criada
--   l6  sem nenhuma abertura, a lista vem vazia, e não nula
--   c1  a criação em retomar: cada coluna, o retorno, a aba Retomar mostra e a lista perde
--   c2  guardar no Histórico, sem motivo: a aba Histórico mostra e a lista perde
--   c3  os seis motivos e nenhum são aceitos; motivo e situação fora da lista são 22023, sem o texto, e nada é criado
--   c4  o segundo pedido (mesma pessoa, outra pessoa do time, outra situação, outra inscrição da mesma estratégia) devolve
--       o que existe e não muda nada; se o existente foi excluído, cria outro
--   c5  inexistente, nula, excluída, sem pessoa, sem abertura e bloqueada dão exatamente o mesmo erro, e nada é criado
--   c6  telefone vira canal vazio, e "Whatsapp" vale como "WhatsApp"; análise em branco vira contexto vazio; a empresa vem da pessoa quando a inscrição não tem
--   c7  duas aberturas da mesma pessoa em estratégias diferentes: cada criação cria a sua e não toca na outra; sem abertura
--       na segunda, a criação é recusada, e não devolve o relacionamento da primeira
--   c8  o relacionamento foi excluído e a abertura não existe mais: recusada, e não devolve o excluído
--   c9  relacionamento de antes em qualquer situação, até concluído ou com Vendas, tira da lista e é o que volta no pedido
--   c10 com três candidatos, volta o da mesma pessoa e estratégia, e não os de menor id, de outra pessoa ou sem estratégia
--   b1 a b11  cada bloqueio tira da lista e da contagem, recusa a criação e, com o relacionamento já criado, tira das abas
--       e recusa as escritas; sem o bloqueio, tudo volta (controle negativo). opt-out, exclusão marcada, descadastro,
--       recusou, eliminação, e o "não quero": na própria inscrição, noutra da pessoa, pela chave sem pessoa, pela chave com
--       outra pessoa, em inscrição excluída, e pela chave da pessoa quando a da inscrição é outra
--   b12 a b16  os mesmos passos quando a chave do bloqueio é outra, com a juntar_pessoas e a cópia diária reais:
--       (em b12, b13 e b16 a inscrição de quem saiu está excluída)
--       b12 pessoas juntadas, e a planilha traz o "não quero" com a chave antiga, numa pessoa que a cópia recria
--       b13 o contrário: o opt-out é de quem ficou, e a abertura é da pessoa recriada com a chave antiga
--       b14 a inscrição da pessoa guarda a chave de outra, que pediu opt-out e não tem inscrição
--       b15 "não quero" em registro do time, numa inscrição excluída e sem pessoa, com um "interessado" mais novo nela: bloqueia
--       b16 pessoas juntadas, e o descadastro está no histórico pelo perfil de quem saiu, que ninguém recriou
--   n1  o "não quero" excluído e o de outra chave não bloqueiam ninguém
--   n2  limite aceito (decisão do Felipe em 25/12/2026): o "não quero" gravado só com nome e empresa não bloqueia a pessoa
--       de mesmo nome na mesma empresa, nem na lista, nem na criação, nem nas abas
--   n3  a inscrição sem pessoa sai da contagem sem_pessoa pela chave de quem pediu opt-out e pelo "não quero" do b15, quando
--       nenhuma pessoa tem a chave; o filtro não devolve linha vazia
--   v1  relacionamento com a inscrição de outra pessoa, bloqueada: sai das abas; sem o bloqueio, volta
--   v2  relacionamento sem inscrição, de pessoa bloqueada: sai das abas; sem o bloqueio, volta
--   v3  relacionamento sem inscrição, e o "não quero" com a chave da pessoa numa inscrição de outra: sai das abas e recusa a escrita
--   a1  anon e service_role são recusados; a2  logado que não é membro, e sem login: a lista vem sem linha e a criação é recusada
--   a3  quem executa o quê, security definer/invoker, search_path e volatilidade; as tabelas seguem fechadas
--   u1  a auditoria da criação traz o e-mail de quem criou e a origem; app.usuario de fora não vale
--   u2  depois da criação, o e-mail e a origem não ficam na conexão, que o próximo pedido reaproveita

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

create function public.um() returns text language sql as $$ select '00000000-0000-4000-8000-000000000901' $$;
create function public.dois() returns text language sql as $$ select '00000000-0000-4000-8000-000000000902' $$;
create function public.fora() returns text language sql as $$ select '00000000-0000-4000-8000-000000000903' $$;
-- a inscrição e o relacionamento vivo dela, pelo rótulo
create function public.insc(p_rotulo text) returns bigint language sql as $$
  select i.id from banco_central.inscricoes i where i.fonte_ref = p_rotulo $$;
create function public.rel(p_rotulo text) returns bigint language sql as $$
  select r.id from banco_central.relacionamentos r where r.inscricao_id = public.insc(p_rotulo) and r.excluido_em is null $$;
create function public.foto() returns text language sql as $$
  select md5(coalesce((select jsonb_agg(to_jsonb(r) order by r.id) from banco_central.relacionamentos r), '[]')::text) $$;
create function public.lista() returns jsonb language sql as $$
  select public.como(public.um(), 'select aberturas from cockpit.ler_aberturas()')::jsonb $$;
create function public.na_lista(p_rotulo text) returns boolean language sql as $$
  select exists (select 1 from jsonb_array_elements(public.lista() -> 'aberturas') x where x ->> 'inscricao' = public.insc(p_rotulo)::text) $$;
create function public.aba(p_rel bigint) returns text language sql as $$
  select coalesce((select a from unnest(array['retomar', 'com_vendas', 'historico']) a,
                   lateral jsonb_array_elements(public.como(public.um(), 'select relacionamentos from cockpit.ler_relacionamentos(null)')::jsonb -> a) x
                   where x ->> 'relacionamento' = p_rel::text), 'nenhuma') $$;
create function public.criar(p_sub text, p_rotulo text, p_situacao text default 'retomar', p_motivo text default null) returns text language sql as $$
  select public.como(p_sub, format('select cockpit.criar_relacionamento(%s, %L, %L)', public.insc(p_rotulo), p_situacao, p_motivo)) $$;
create procedure public.caso(p_k text, p_falhas text) language sql as $$
  insert into public.casos values (p_k, coalesce(nullif(p_falhas, ''), 'ok')) $$;

-- uma pessoa nova, com uma inscrição na cadência e, se vier o interesse, uma resposta; devolve a pessoa
create function public.nova(p_rotulo text, p_cadencia text, p_interesse text, p_nome text default null, p_empresa text default null) returns bigint
language plpgsql as $$
declare v bigint;
begin
  insert into banco_central.pessoas (chave, nome, empresa_id) values ('linkedin:abr-' || p_rotulo, coalesce(p_nome, 'Pessoa Teste ' || p_rotulo),
    (select id from banco_central.empresas where nome = p_empresa)) returning id into v;
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, fonte_ref)
  select c.id, v, 'linkedin:abr-' || p_rotulo, p_rotulo from banco_central.cadencias c where c.codigo = p_cadencia;
  if p_interesse is not null then
    insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (public.insc(p_rotulo), 'humana', p_interesse, 'Análise de ' || p_rotulo);
  end if;
  return v;
end $$;
-- a cópia diária real, com um contato numa cadência; o rótulo da inscrição que ela cria é o p_ref
create function public.planilha(p_ref text, p_cadencia text, p_slug text, p_nome text, p_empresa text, p_interesse text) returns void language sql as $$
  select banco_central.carga_central_diaria(jsonb_build_object('abas_lidas', jsonb_build_array(split_part(p_ref, '!', 1)), 'estrategias', '[]'::jsonb,
    'abas', jsonb_build_array(jsonb_build_object('estrategia', case p_cadencia when 'C-ABR2' then 'E-ABR2' else 'E-ABR' end, 'cadencia_padrao', p_cadencia, 'copies', '[]'::jsonb,
      'inscricoes', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('cadencia', p_cadencia, 'slug', p_slug, 'nome', p_nome, 'empresa', p_empresa, 'ref', p_ref,
        'linkedin_url', 'https://www.linkedin.com/in/' || p_slug, 'toques', jsonb_build_array(jsonb_build_object('toque_n', 1, 'nome', 'T1', 'canal', 'LinkedIn',
          'texto', 'oi', 'aprovacao', 'aprovado', 'envio', 'enviado', 'enviado_em', '2026-12-10', 'ref', p_ref || '5',
          'resposta', jsonb_build_object('data', '2026-12-11', 'texto', 'texto inventado', 'analise', 'ensaio', 'interesse', p_interesse))))))))));
$$;

-- Dados -------------------------------------------------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  (public.um()::uuid, 'Qualificadora.Um@motim.cc', now()), (public.dois()::uuid, 'qualificador.dois@motim.cc', now()),
  (public.fora()::uuid, 'alguem@fora.test', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id in (public.um()::uuid, public.dois()::uuid, public.fora()::uuid);

insert into banco_central.empresas (chave, chave_fraca, nome) values
  ('linkedin:empresa-abr', false, ' Empresa Abertura Teste '), ('linkedin:empresa-abr2', false, 'Empresa da Pessoa Teste');
insert into banco_central.estrategias (codigo, nome) values ('E-ABR', 'Estratégia de teste'), ('E-ABR2', 'Outra estratégia de teste');
insert into banco_central.cadencias (estrategia_id, codigo, nome)
select e.id, v.c, v.c from (values ('E-ABR', 'C-ABR'), ('E-ABR', 'C-ABR-B'), ('E-ABR2', 'C-ABR2')) v(e, c) join banco_central.estrategias e on e.codigo = v.e;

-- uma pessoa, uma inscrição na C-ABR e uma resposta por linha; tipo nulo = sem resposta
create table public.semente (o int generated always as identity, rotulo text, tipo text, interesse text, em timestamptz, canal text, analise text);
insert into public.semente (rotulo, tipo, interesse, em, canal, analise) values
  ('interessada', 'humana', 'interessado', '2026-12-02 01:30+00', 'LinkedIn', E' Pediu o preço.\nVoltar em janeiro. \n'),
  ('indicou', 'humana', 'indicou', '2026-12-03 12:00+00', 'E-mail', 'Indicou outra pessoa da empresa.'),
  ('guardada', 'humana', 'interessado', '2026-11-20 12:00+00', 'WhatsApp', 'Agradeceu.'),
  ('telefone', 'humana', 'interessado', null, 'Telefone', E' \t\n'),
  ('recente', 'humana', 'interessado', '2026-10-01 12:00+00', 'LinkedIn', 'a mais velha'),
  ('neutra', 'humana', 'neutro', '2026-12-01 12:00+00', 'LinkedIn', 'neutra'),
  ('semsinal', 'humana', null, '2026-12-01 12:00+00', 'LinkedIn', 'sem sinal'),
  ('automatica', 'automatica', 'interessado', '2026-12-01 12:00+00', 'E-mail', 'fora do escritório'),
  ('registro', 'registro_time', 'indicou', '2026-12-01 12:00+00', 'E-mail', 'anotação do time'),
  ('semresposta', null, null, null, null, null),
  ('respexcluida', 'humana', 'interessado', '2026-12-01 12:00+00', 'E-mail', 'resposta excluída'),
  ('inscexcluida', 'humana', 'interessado', '2026-12-01 12:00+00', 'E-mail', 'inscrição excluída'),
  ('comrel', 'humana', 'interessado', null, null, 'já tem'), ('relpessoa', 'humana', 'interessado', null, null, 'a pessoa já tem'),
  ('reldeoutra', 'humana', 'interessado', null, null, 'a inscrição já tem'), ('relexcluido', 'humana', 'interessado', null, null, 'o relacionamento foi excluído'),
  ('reloutra', 'humana', 'interessado', null, null, 'tem noutra estratégia'), ('relnula', 'humana', 'interessado', null, null, 'tem sem estratégia'),
  ('duas', 'humana', 'interessado', null, null, 'a primeira das duas'), ('semempresa', 'humana', 'interessado', null, 'Whatsapp', 'sem empresa na inscrição');
insert into public.semente (rotulo, tipo, interesse, analise)
select k, 'humana', 'interessado', 'Análise de ' || k
from unnest(array['optout', 'marcada', 'descadastro', 'recusou', 'eliminacao', 'propria', 'outrainsc', 'chavesolta', 'chavedeoutra', 'chaveexcluida',
                  'chavedapessoa', 'naoexcluido', 'emprestada', 'motivos', 'auditada', 'corrida', 'corrida2', 'apagada', 'apagada2', 'saiu', 'trocada']) k;
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url)
select 'linkedin:abr-' || k, ' Pessoa Teste ' || k || ' ', 'Cargo de teste ', (select id from banco_central.empresas where chave = 'linkedin:empresa-abr2'),
       'https://www.linkedin.com/in/abr-' || k
from (select rotulo from public.semente union all select unnest(array['terceira', 'terceira2', 'terceira3', 'bloqueavel', 'nova'])) s(k);
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, fonte_ref)
select (select id from banco_central.cadencias where codigo = 'C-ABR'), p.id,
       case s.rotulo when 'semempresa' then null else (select id from banco_central.empresas where chave = 'linkedin:empresa-abr') end,
       case s.rotulo when 'chavedapessoa' then 'email:outra-chave@exemplo.test' else p.chave end, s.rotulo
from public.semente s join banco_central.pessoas p on p.chave = 'linkedin:abr-' || s.rotulo order by s.o;
insert into banco_central.respostas (inscricao_id, tipo, interesse, recebida_em, canal, analise, resumo)
select public.insc(s.rotulo), s.tipo, s.interesse, s.em, s.canal, s.analise, 'RESUMO-DA-PESSOA fulana@exemplo.test' from public.semente s where s.tipo is not null order by s.o;
update banco_central.respostas set excluido_em = now() where inscricao_id = public.insc('respexcluida');
update banco_central.inscricoes set excluido_em = now() where id = public.insc('inscexcluida');
-- as outras respostas da "recente": a que vale é a de 05/12; a mais nova é neutra, a excluída e a automática não contam, a sem data perde
insert into banco_central.respostas (inscricao_id, tipo, interesse, recebida_em, canal, analise, excluido_em) values
  (public.insc('recente'), 'humana', 'indicou', '2026-12-05 12:00+00', 'WhatsApp', 'empatada, a de antes', null),
  (public.insc('recente'), 'humana', 'indicou', '2026-12-05 12:00+00', 'E-mail', 'a que vale', null),
  (public.insc('recente'), 'humana', 'interessado', null, 'LinkedIn', 'sem data', null),
  (public.insc('recente'), 'humana', 'interessado', '2026-12-08 12:00+00', 'LinkedIn', 'excluída', now()),
  (public.insc('recente'), 'automatica', 'interessado', '2026-12-08 12:00+00', 'LinkedIn', 'automática', null),
  (public.insc('recente'), 'humana', 'neutro', '2026-12-09 12:00+00', 'LinkedIn', 'neutra', null);
-- as inscrições a mais: outra cadência da mesma estratégia, sem pessoa ligada, e as que vão guardar os "não quero"
insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, fonte_ref, excluido_em)
select (select id from banco_central.cadencias where codigo = v.c), (select id from banco_central.pessoas where chave = v.p), null, v.chave, v.rotulo, v.ex
from (values ('C-ABR-B', 'linkedin:abr-duas', 'linkedin:abr-duas', 'duas-b', null::timestamptz),
             ('C-ABR', null, 'linkedin:abr-solta', 'solta', null), ('C-ABR', null, 'linkedin:abr-solta-nao', 'solta-nao', null),
             ('C-ABR2', 'linkedin:abr-outrainsc', 'email:outra-da-pessoa@exemplo.test', 'n-outrainsc', null),
             ('C-ABR2', null, 'linkedin:abr-chavesolta', 'n-chavesolta', null),
             ('C-ABR2', 'linkedin:abr-terceira', 'linkedin:abr-chavedeoutra', 'n-chavedeoutra', null),
             ('C-ABR2', 'linkedin:abr-terceira2', 'linkedin:abr-chaveexcluida', 'n-chaveexcluida', now()),
             ('C-ABR2', 'linkedin:abr-terceira3', 'linkedin:abr-chavedapessoa', 'n-chavedapessoa', null),
             ('C-ABR2', 'linkedin:abr-naoexcluido', 'linkedin:abr-naoexcluido', 'n-naoexcluido', null),
             ('C-ABR2', 'linkedin:abr-bloqueavel', 'linkedin:abr-bloqueavel', 'bloqueavel', null)) v(c, p, chave, rotulo, ex);
insert into banco_central.respostas (inscricao_id, tipo, interesse, analise, excluido_em) values
  (public.insc('duas-b'), 'humana', 'interessado', 'a segunda das duas', null), (public.insc('solta'), 'humana', 'interessado', 'solta', null),
  (public.insc('solta-nao'), 'humana', 'interessado', 'solta', null), (public.insc('solta-nao'), 'humana', 'nao', 'solta', null),
  (public.insc('n-naoexcluido'), 'humana', 'nao', 'excluído', now()),
  -- o "não quero" da terceira, com a chave dela, não é de mais ninguém
  (public.insc('n-chavedeoutra'), 'humana', 'neutro', null, null);
-- os relacionamentos que já existem
insert into banco_central.relacionamentos (pessoa_id, estrategia_id, inscricao_id, situacao, fonte_ref, excluido_em)
select (select id from banco_central.pessoas where chave = 'linkedin:abr-' || v.p), (select id from banco_central.estrategias where codigo = v.e),
       public.insc(v.i), 'historico', 'antes-' || v.r, v.ex
from (values ('comrel', 'E-ABR', 'comrel', 'comrel', null::timestamptz), ('relpessoa', 'E-ABR', null, 'relpessoa', null),
             ('terceira', 'E-ABR2', 'reldeoutra', 'reldeoutra', null), ('relexcluido', 'E-ABR', 'relexcluido', 'relexcluido', now()),
             ('reloutra', 'E-ABR2', null, 'reloutra', null), ('relnula', null, null, 'relnula', null),
             ('emprestada', 'E-ABR2', 'bloqueavel', 'emprestada', null)) v(p, e, i, r, ex);

-- daqui em diante, um caso que der erro não esconde os outros: ele fica sem resultado, e o ensaio_9.py o conta como falha
\set ON_ERROR_STOP off

-- l1 a l5 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; j jsonb := public.lista(); x jsonb; t text;
begin
  select y into x from jsonb_array_elements(j -> 'aberturas') y where y ->> 'inscricao' = public.insc('interessada')::text;
  if x is distinct from jsonb_build_object('inscricao', public.insc('interessada'), 'respondeu_em', '2026-12-01', 'interesse', 'interessado',
       'canal', 'linkedin', 'analise', E'Pediu o preço.\nVoltar em janeiro.', 'estrategia', 'E-ABR', 'nome', 'Pessoa Teste interessada',
       'cargo', 'Cargo de teste', 'empresa', 'Empresa Abertura Teste') then f := f || ' ' || coalesce(x::text, 'fora da lista'); end if;
  if j::text ~ 'RESUMO-DA-PESSOA|exemplo\.test|linkedin\.com' then f := f || ' traz dado a mais;'; end if;
  if (j - 'aberturas' - 'contagens') is distinct from '{"versao": "aberturas_1", "escopo": "time inteiro"}'::jsonb then f := f || ' ' || (j - 'aberturas')::text; end if;
  call public.caso('l1', f);

  f := '';
  select string_agg(i.fonte_ref, ' ' order by i.fonte_ref collate "C") into t
  from jsonb_array_elements(j -> 'aberturas') y join banco_central.inscricoes i on i.id = (y ->> 'inscricao')::bigint;
  if t is distinct from 'apagada apagada2 auditada chavedapessoa chavedeoutra chaveexcluida chavesolta corrida corrida2 descadastro duas duas-b eliminacao '
       || 'emprestada guardada indicou interessada marcada motivos naoexcluido optout outrainsc propria recente recusou relexcluido relnula reloutra '
       || 'saiu semempresa telefone trocada' then f := coalesce(t, 'vazia'); end if;
  call public.caso('l2', f);

  f := '';
  select string_agg(i.fonte_ref, ' ' order by y.o) into t
  from jsonb_array_elements(j -> 'aberturas') with ordinality y(v, o) join banco_central.inscricoes i on i.id = (y.v ->> 'inscricao')::bigint where y.o <= 6;
  if t is distinct from 'recente indicou interessada guardada duas-b trocada' then f := f || ' ' || coalesce(t, 'vazia'); end if;
  if j -> 'contagens' is distinct from '{"aberturas": 32, "sem_pessoa": 1}'::jsonb or jsonb_array_length(j -> 'aberturas') <> 32 then f := f || ' ' || (j -> 'contagens')::text; end if;
  call public.caso('l3', f);

  f := '';
  select string_agg(concat_ws(':', i.fonte_ref, y ->> 'respondeu_em', y ->> 'interesse', coalesce(y ->> 'canal', '-'), coalesce(y ->> 'analise', '-')), '; ' order by i.fonte_ref) into t
  from jsonb_array_elements(j -> 'aberturas') y join banco_central.inscricoes i on i.id = (y ->> 'inscricao')::bigint
  where i.fonte_ref in ('recente', 'guardada', 'telefone', 'duas');
  if t is distinct from 'duas:interessado:-:a primeira das duas; guardada:2026-11-20:interessado:whatsapp:Agradeceu.; recente:2026-12-05:indicou:email:a que vale; telefone:interessado:telefone:-' then f := coalesce(t, 'vazia'); end if;
  call public.caso('l4', f);

  f := '';
  if public.na_lista('solta') then f := f || ' na lista;'; end if;
  t := public.criar(public.um(), 'solta');
  if t not like 'P0002|%' then f := f || ' criou: ' || t; end if;
  -- o "não quero" tira também da contagem; sem ele, conta
  update banco_central.respostas set excluido_em = now() where inscricao_id = public.insc('solta-nao') and interesse = 'nao';
  if public.lista() #>> '{contagens,sem_pessoa}' is distinct from '2' then f := f || ' controle da contagem;'; end if;
  update banco_central.respostas set excluido_em = null where inscricao_id = public.insc('solta-nao') and interesse = 'nao';
  if public.lista() #>> '{contagens,sem_pessoa}' is distinct from '1' then f := f || ' contagem;'; end if;
  call public.caso('l5', f);

  begin
    update banco_central.respostas set excluido_em = now() where excluido_em is null;
    j := public.lista();
    raise exception using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;  -- desfaz a exclusão; o j fica
  end;
  call public.caso('l6', case when j is distinct from '{"versao": "aberturas_1", "escopo": "time inteiro", "contagens": {"aberturas": 0, "sem_pessoa": 0}, "aberturas": []}'::jsonb
                              or jsonb_array_length(public.lista() -> 'aberturas') <> 32 then coalesce(j::text, 'sem linha') end);
end $$;

-- c1 a c8 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; v jsonb; r banco_central.relacionamentos; t text; n int; x text; foto text; j jsonb;
begin
  select count(*) into n from banco_central.relacionamentos;
  v := public.criar(public.um(), 'interessada', 'retomar', 'pediu_material')::jsonb;
  select * into r from banco_central.relacionamentos where id = public.rel('interessada');
  if v is distinct from jsonb_build_object('relacionamento', r.id, 'situacao', 'retomar', 'criado', true) then f := f || ' devolveu ' || coalesce(v::text, 'nada'); end if;
  if (r.pessoa_id, r.empresa_id, r.estrategia_id, r.situacao, r.motivo_abertura, r.contexto, r.canal, r.fonte, r.versao) is distinct from
     ((select id from banco_central.pessoas where chave = 'linkedin:abr-interessada'), (select id from banco_central.empresas where chave = 'linkedin:empresa-abr'),
      (select id from banco_central.estrategias where codigo = 'E-ABR'), 'retomar', 'pediu_material', E'Pediu o preço.\nVoltar em janeiro.', 'linkedin', 'cockpit', 0)
     or num_nonnulls(r.proximo_passo, r.prometido, r.responsavel, r.retomar_em, r.retomar_mes, r.hubspot_deal_id, r.fonte_ref, r.carga_id, r.excluido_em) <> 0 then
    f := f || ' ' || coalesce(to_jsonb(r)::text, 'sem linha'); end if;
  if (select count(*) from banco_central.relacionamentos) <> n + 1 then f := f || ' mais de uma linha;'; end if;
  j := public.como(public.dois(), 'select relacionamentos from cockpit.ler_relacionamentos(null)');
  if not exists (select 1 from jsonb_array_elements(j -> 'retomar') y where y ->> 'relacionamento' = r.id::text and y ->> 'contexto' = r.contexto
                 and y ->> 'nome' = 'Pessoa Teste interessada' and y ->> 'motivo_abertura' = 'pediu_material' and y ->> 'versao_do_registro' = '0') then f := f || ' a aba não mostra;'; end if;
  if public.na_lista('interessada') then f := f || ' segue na lista;'; end if;
  call public.caso('c1', f);

  f := '';
  v := public.criar(public.um(), 'guardada', 'historico')::jsonb;
  select * into r from banco_central.relacionamentos where id = public.rel('guardada');
  if v is distinct from jsonb_build_object('relacionamento', r.id, 'situacao', 'historico', 'criado', true) or r.situacao is distinct from 'historico'
     or r.motivo_abertura is not null or r.canal is distinct from 'whatsapp' then f := f || ' ' || coalesce(v::text, 'nada') || coalesce(to_jsonb(r)::text, ''); end if;
  if public.aba(r.id) <> 'historico' or public.na_lista('guardada') then f := f || ' aba ' || public.aba(r.id); end if;
  call public.caso('c2', f);

  f := ''; foto := public.foto();
  foreach x in array array[$q$'com_vendas', null$q$, $q$'concluido', null$q$, $q$null, null$q$, $q$'', null$q$, $q$'SEGREDO', 'outro'$q$, $q$'retomar', 'SEGREDO'$q$, $q$'retomar', ''$q$] loop
    t := public.como(public.um(), format('select cockpit.criar_relacionamento(%s, %s)', public.insc('motivos'), x));
    if t not like '22023|cockpit: % fora da lista|||%' or t like '%SEGREDO%' then f := f || ' [' || x || ']: ' || t; end if;
  end loop;
  if foto <> public.foto() then f := f || ' criou;'; end if;
  foreach x in array array['pediu_material', 'indicou', 'pediu_reuniao', 'reuniao_realizada', 'mais_para_frente', 'outro', null] loop
    t := public.criar(public.um(), 'motivos', 'retomar', x);
    select * into r from banco_central.relacionamentos where id = public.rel('motivos');
    if t not like '{%"criado": true%' or r.motivo_abertura is distinct from x then f := f || ' ' || coalesce(x, 'nulo') || ': ' || t; end if;
    update banco_central.relacionamentos set excluido_em = now() where id = r.id;
  end loop;
  call public.caso('c3', f);

  f := ''; foto := public.foto();
  v := jsonb_build_object('relacionamento', public.rel('interessada'), 'situacao', 'retomar', 'criado', false);
  foreach t in array array[public.criar(public.um(), 'interessada', 'retomar', 'pediu_material'), public.criar(public.dois(), 'interessada', 'historico', 'outro')] loop
    if t::jsonb is distinct from v then f := f || ' ' || t; end if;
  end loop;
  -- os que já existiam: pela inscrição (de outra pessoa e estratégia) e pela pessoa na estratégia
  foreach x in array array['comrel', 'relpessoa', 'reldeoutra'] loop
    t := public.criar(public.um(), x);
    if t::jsonb is distinct from jsonb_build_object('relacionamento', (select id from banco_central.relacionamentos where fonte_ref = 'antes-' || x), 'situacao', 'historico', 'criado', false) then
      f := f || ' ' || x || ': ' || t; end if;
  end loop;
  if foto <> public.foto() then f := f || ' mudou;'; end if;
  -- outra inscrição da mesma pessoa, na mesma estratégia: some da lista junto, e o pedido velho devolve o primeiro
  v := public.criar(public.um(), 'duas')::jsonb; foto := public.foto();
  if public.na_lista('duas-b') then f := f || ' duas-b segue na lista;'; end if;
  t := public.criar(public.um(), 'duas-b');
  if v ->> 'criado' <> 'true' or t::jsonb is distinct from v || '{"criado": false}' or foto <> public.foto() then f := f || ' duas: ' || v::text || ' ' || t; end if;
  -- os três que não tiram da lista criam
  foreach x in array array['relexcluido', 'reloutra', 'relnula'] loop
    t := public.criar(public.um(), x);
    if t not like '{%"criado": true%' or public.rel(x) is null then f := f || ' ' || x || ': ' || t; end if;
  end loop;
  call public.caso('c4', f);

  f := ''; foto := public.foto();
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-optout';
  foreach x in array array['999999', 'null', public.insc('inscexcluida')::text, public.insc('solta')::text, public.insc('neutra')::text, public.insc('semresposta')::text,
                           public.insc('respexcluida')::text, public.insc('automatica')::text, public.insc('optout')::text] loop
    t := public.como(public.um(), format($q$select cockpit.criar_relacionamento(%s, 'retomar', 'outro')$q$, x));
    if t not like 'P0002|cockpit: esta abertura não está mais disponível|||PL/pgSQL function cockpit.criar_relacionamento(bigint,text,text) line%' then f := f || ' ' || x || ': ' || t; end if;
  end loop;
  if foto <> public.foto() then f := f || ' criou;'; end if;
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-optout';
  call public.caso('c5', f);

  f := '';
  t := public.criar(public.um(), 'telefone') || public.criar(public.um(), 'semempresa');
  select string_agg(i.fonte_ref || ':' || coalesce(q.canal, '-') || ':' || coalesce(q.contexto, '-') || ':' || m.chave, ' ' order by i.fonte_ref) into x
  from banco_central.relacionamentos q join banco_central.inscricoes i on i.id = q.inscricao_id left join banco_central.empresas m on m.id = q.empresa_id
  where i.fonte_ref in ('telefone', 'semempresa');
  if x is distinct from 'semempresa:whatsapp:sem empresa na inscrição:linkedin:empresa-abr2 telefone:-:-:linkedin:empresa-abr' then f := t || ' ' || coalesce(x, 'nada'); end if;
  call public.caso('c6', f);

  f := '';
  insert into banco_central.pessoas (chave, nome) values ('linkedin:abr-lados', 'Pessoa Teste lados');
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, fonte_ref)
  select c.id, p.id, p.chave, 'lado-' || c.codigo from banco_central.cadencias c, banco_central.pessoas p where c.codigo in ('C-ABR', 'C-ABR2') and p.chave = 'linkedin:abr-lados';
  insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (public.insc('lado-C-ABR'), 'humana', 'interessado', 'de um lado');
  v := public.criar(public.um(), 'lado-C-ABR')::jsonb; foto := public.foto();
  t := public.criar(public.um(), 'lado-C-ABR2');
  if v ->> 'criado' <> 'true' or t not like 'P0002|%' or foto <> public.foto() then f := f || ' sem abertura: ' || v::text || ' ' || t; end if;
  update banco_central.relacionamentos set excluido_em = now() where id = public.rel('lado-C-ABR');
  insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (public.insc('lado-C-ABR2'), 'humana', 'indicou', 'do outro lado');
  select count(*) into n from banco_central.relacionamentos;
  t := public.criar(public.um(), 'lado-C-ABR2');  -- as duas aberturas estão na lista: só a pedida vira relacionamento
  if t not like '{%"criado": true%' or not public.na_lista('lado-C-ABR') or (select count(*) from banco_central.relacionamentos) <> n + 1
     or (select contexto from banco_central.relacionamentos where id = public.rel('lado-C-ABR2')) is distinct from 'do outro lado' then f := f || ' a segunda: ' || t; end if;
  t := public.criar(public.um(), 'lado-C-ABR');
  if t not like '{%"criado": true%' or public.rel('lado-C-ABR') is null then f := f || ' a primeira de novo: ' || t; end if;
  call public.caso('c7', f);

  update banco_central.relacionamentos set excluido_em = now() where id = public.rel('lado-C-ABR');
  update banco_central.respostas set excluido_em = now() where inscricao_id = public.insc('lado-C-ABR');
  foto := public.foto(); t := public.criar(public.um(), 'lado-C-ABR');
  call public.caso('c8', case when t not like 'P0002|%' or foto <> public.foto() then t end);

  f := '';
  foreach x in array array['retomar', 'com_vendas', 'historico', 'concluido'] loop
    perform public.nova('sit-' || x, 'C-ABR', 'interessado');
    if not public.na_lista('sit-' || x) then f := f || ' ' || x || ' não estava na lista;'; end if;
    insert into banco_central.relacionamentos (pessoa_id, estrategia_id, situacao)
    select p.id, e.id, x from banco_central.pessoas p, banco_central.estrategias e where p.chave = 'linkedin:abr-sit-' || x and e.codigo = 'E-ABR' returning id into n;
    t := public.criar(public.um(), 'sit-' || x);
    if public.na_lista('sit-' || x) or t::jsonb is distinct from jsonb_build_object('relacionamento', n, 'situacao', x, 'criado', false) then f := f || ' ' || x || ': ' || t; end if;
  end loop;
  call public.caso('c9', f);

  -- os de menor id têm esta inscrição, mas um é de outra pessoa e o outro não tem estratégia
  perform public.nova('dono', 'C-ABR', 'interessado');
  insert into banco_central.relacionamentos (pessoa_id, estrategia_id, inscricao_id, situacao)
  select p.id, e.id, public.insc('dono'), 'historico' from banco_central.pessoas p, banco_central.estrategias e where p.chave = 'linkedin:abr-nova' and e.codigo = 'E-ABR2';
  insert into banco_central.relacionamentos (pessoa_id, inscricao_id, situacao)
  select p.id, public.insc('dono'), 'historico' from banco_central.pessoas p where p.chave = 'linkedin:abr-dono';
  insert into banco_central.relacionamentos (pessoa_id, estrategia_id, situacao)
  select p.id, e.id, 'com_vendas' from banco_central.pessoas p, banco_central.estrategias e where p.chave = 'linkedin:abr-dono' and e.codigo = 'E-ABR' returning id into n;
  t := public.criar(public.um(), 'dono');
  call public.caso('c10', case when t::jsonb is distinct from jsonb_build_object('relacionamento', n, 'situacao', 'com_vendas', 'criado', false) then t end);
end $$;

-- b1 a b11: bloqueada, livre, criada, bloqueada de novo e livre de novo -------------------------------------------------
create procedure public.bloqueio(p_k text, p_rotulo text, p_por text, p_tirar text) language plpgsql as $$
declare f text := ''; n int := (public.lista() #>> '{contagens,aberturas}')::int; t text; foto text := public.foto(); id bigint;
begin
  if not public.na_lista(p_rotulo) then f := f || ' não estava na lista;'; end if;
  execute p_por;
  if public.na_lista(p_rotulo) or (public.lista() #>> '{contagens,aberturas}')::int <> n - 1 then f := f || ' bloqueada na lista ou na contagem;'; end if;
  t := public.criar(public.um(), p_rotulo);
  if t not like 'P0002|%' or foto <> public.foto() then f := f || ' bloqueada criou: ' || t; end if;
  execute p_tirar;
  if not public.na_lista(p_rotulo) then f := f || ' controle fora da lista;'; end if;
  t := public.criar(public.um(), p_rotulo); id := public.rel(p_rotulo);
  if t not like '{%"criado": true%' or public.aba(id) <> 'retomar' then f := f || ' controle não criou: ' || t; end if;
  execute p_por;
  if public.aba(id) <> 'nenhuma' then f := f || ' bloqueada segue na aba;'; end if;
  t := public.criar(public.um(), p_rotulo) || ' ' || public.como(public.um(), format('select cockpit.gravar_relacionamento(%s, 0, ''retomar'', ''x'', null, null, null, null)', id));
  if t !~ '^P0002.* P0002' then f := f || ' bloqueada depois de criada: ' || t; end if;
  execute p_tirar;
  if public.aba(id) <> 'retomar' then f := f || ' não voltou para a aba;'; end if;
  call public.caso(p_k, f);
end $$;
create function public.dizer(p_rotulo text) returns text language sql as $$
  select format('insert into banco_central.respostas (inscricao_id, tipo, interesse, analise) values (%s, ''humana'', ''nao'', ''ensaio'')', public.insc(p_rotulo)) $$;
create function public.desdizer(p_rotulo text) returns text language sql as $$
  select format('update banco_central.respostas set interesse = ''neutro'' where inscricao_id = %s and interesse = ''nao''', public.insc(p_rotulo)) $$;
create function public.historico(p_rotulo text, p_bloqueio text) returns text language sql as $$
  select format('insert into banco_central.historico_contatos (fonte, id_na_fonte, chave_linkedin, bloqueio) values (''apollo'', %1$L || clock_timestamp(), %2$L, %3$L)',
                'abr-' || p_rotulo, 'linkedin:abr-' || p_rotulo, p_bloqueio) $$;

call public.bloqueio('b1', 'optout', $$update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-optout'$$,
                                     $$update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-optout'$$);
call public.bloqueio('b2', 'marcada', $$update banco_central.pessoas set excluido_motivo = 'pedido do contato' where chave = 'linkedin:abr-marcada'$$,
                                      $$update banco_central.pessoas set excluido_motivo = null where chave = 'linkedin:abr-marcada'$$);
do $$ declare v record; begin
  for v in select * from (values ('b3', 'descadastro', 'descadastro'), ('b4', 'recusou', 'recusou_comunicacao'), ('b5', 'eliminacao', 'eliminacao_lgpd')) x(k, r, b) loop
    call public.bloqueio(v.k, v.r, public.historico(v.r, v.b), format('update banco_central.historico_contatos set bloqueio = null where chave_linkedin = %L', 'linkedin:abr-' || v.r));
  end loop;
end $$;
call public.bloqueio('b6', 'propria', public.dizer('propria'), public.desdizer('propria'));
call public.bloqueio('b7', 'outrainsc', public.dizer('n-outrainsc'), public.desdizer('n-outrainsc'));
call public.bloqueio('b8', 'chavesolta', public.dizer('n-chavesolta'), public.desdizer('n-chavesolta'));
call public.bloqueio('b9', 'chavedeoutra', public.dizer('n-chavedeoutra'), public.desdizer('n-chavedeoutra'));
call public.bloqueio('b10', 'chaveexcluida', public.dizer('n-chaveexcluida'), public.desdizer('n-chaveexcluida'));
call public.bloqueio('b11', 'chavedapessoa', public.dizer('n-chavedapessoa'), public.desdizer('n-chavedapessoa'));

-- b12 a b16: a chave do bloqueio é outra --------------------------------------------------------------------------------
do $$
declare fica bigint; f text := ''; r text;
begin
  foreach r in array array['j1', 'j2'] loop  -- j1: a abertura é de quem ficou; j2: é da pessoa que a planilha recria
    fica := public.nova(r || '-fica', 'C-ABR', case r when 'j1' then 'interessado' end);
    perform banco_central.juntar_pessoas(fica, public.nova(r || '-sai', 'C-ABR2', null), 'mesma pessoa em dois registros', 'ensaio');
    perform public.planilha('ABR!' || r, 'C-ABR-B', 'abr-' || r || '-sai', 'Pessoa Teste ' || r || '-sai', null, case r when 'j1' then 'neutro' else 'interessado' end);
    if (select i.pessoa_id from banco_central.inscricoes i where i.id = public.insc('ABR!' || r)) is not distinct from fica
       or (select i.pessoa_id from banco_central.inscricoes i where i.id = public.insc(r || '-sai')) is distinct from fica then f := f || ' ' || r || ' não montou o caso;'; end if;
  end loop;
  fica := public.nova('j3-fica', 'C-ABR', 'interessado');
  perform banco_central.juntar_pessoas(fica, public.nova('j3-sai', 'C-ABR2', null), 'mesma pessoa em dois registros', 'ensaio');
  update banco_central.inscricoes set excluido_em = now() where fonte_ref in ('j1-sai', 'j2-sai', 'j3-sai');
  if (select count(*) from banco_central.inscricoes i where i.fonte_ref in ('j1-sai', 'j2-sai', 'j3-sai') and i.excluido_em is not null) <> 3 then f := f || ' não excluiu as inscrições;'; end if;
  perform public.nova('guarda', 'C-ABR', 'interessado');
  insert into banco_central.pessoas (chave, nome) values ('linkedin:abr-dona-da-chave', 'Pessoa Teste dona');
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, fonte_ref)
  select c.id, p.id, 'linkedin:abr-dona-da-chave', 'n-guarda' from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-ABR2' and p.chave = 'linkedin:abr-guarda';
  -- sem o LinkedIn na planilha, a cópia diária grava só o nome e a empresa
  insert into banco_central.empresas (chave, chave_fraca, nome) values ('nome:abr-n1', true, 'Empresa Nome Um');
  perform public.nova('nome1', 'C-ABR', 'interessado', 'Carla Teste Nome', 'Empresa Nome Um');
  perform public.planilha('ABR!nome1', 'C-ABR2', null, 'Carla Teste Nome', 'Empresa Nome Um', 'neutro');
  perform public.nova('time', 'C-ABR', 'interessado');
  insert into banco_central.inscricoes (cadencia_id, chave_contato, fonte_ref, excluido_em) select c.id, 'linkedin:abr-time', 'n-time', now() from banco_central.cadencias c where c.codigo = 'C-ABR2';
  if not exists (select 1 from banco_central.inscricoes i where i.id = public.insc('ABR!nome1') and i.pessoa_id is null and i.chave_contato = 'nome:carla teste nome|empresa nome um') then
    f := f || ' a cópia diária não gravou o contato só com nome e empresa;'; end if;
  call public.caso('montagem', f);
end $$;
call public.bloqueio('b12', 'j1-fica', public.dizer('ABR!j1'), public.desdizer('ABR!j1'));
call public.bloqueio('b13', 'ABR!j2', $$update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-j2-fica'$$,
                                      $$update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-j2-fica'$$);
call public.bloqueio('b14', 'guarda', $$update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-dona-da-chave'$$,
                                      $$update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-dona-da-chave'$$);
call public.bloqueio('b15', 'time', format($$insert into banco_central.respostas (inscricao_id, tipo, interesse, recebida_em) values (%1$s, 'registro_time', 'nao', '2026-12-01'), (%1$s, 'humana', 'interessado', '2026-12-09')$$, public.insc('n-time')),
                                    public.desdizer('n-time'));
call public.bloqueio('b16', 'j3-fica', public.historico('j3-sai', 'descadastro'), $$update banco_central.historico_contatos set bloqueio = null where chave_linkedin = 'linkedin:abr-j3-sai'$$);

do $$
declare f text := ''; id bigint; t text; n int;
begin
  execute public.dizer('ABR!nome1');
  if not public.na_lista('nome1') then f := f || ' saiu da lista;'; end if;
  t := public.criar(public.um(), 'nome1');
  if t not like '{%"criado": true%' then f := f || ' não criou: ' || t; end if;
  if public.aba(public.rel('nome1')) <> 'retomar' then f := f || ' fora das abas: ' || public.aba(public.rel('nome1')); end if;
  execute public.desdizer('ABR!nome1');
  call public.caso('n2', f);

  f := ''; n := (public.lista() #>> '{contagens,sem_pessoa}')::int;
  insert into banco_central.inscricoes (cadencia_id, chave_contato, fonte_ref, excluido_em) select c.id, 'linkedin:abr-solta', 'n-solta', now() from banco_central.cadencias c where c.codigo = 'C-ABR-B';
  insert into banco_central.respostas (inscricao_id, tipo, interesse, recebida_em) values (public.insc('n-solta'), 'registro_time', 'nao', '2026-12-01'), (public.insc('n-solta'), 'humana', 'interessado', '2026-12-09');
  if (public.lista() #>> '{contagens,sem_pessoa}')::int <> n - 1 then f := f || ' o "não quero" sem pessoa não contou;'; end if;
  execute public.desdizer('n-solta');
  insert into banco_central.pessoas (chave, nome) values ('linkedin:abr-solta', 'Pessoa Teste solta');
  if (public.lista() #>> '{contagens,sem_pessoa}')::int <> n then f := f || ' mudou sem bloqueio;'; end if;
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-solta';
  if (public.lista() #>> '{contagens,sem_pessoa}')::int <> n - 1 then f := f || ' segue na contagem;'; end if;
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-solta';
  insert into banco_central.historico_contatos (fonte, id_na_fonte, emails, bloqueio) values ('apollo', 'abr-n3', array['abr-n3@exemplo.test'], 'descadastro');  -- sem perfil
  if exists (select 1 from cockpit.contatos_bloqueados() b where num_nonnulls(b.chave, b.pessoa_id) <> 1) then f := f || ' linha sem chave nem pessoa;'; end if;
  call public.caso('n3', f);

  -- a inscrição que tem a chave da "semrel" é da "terceira"
  insert into banco_central.pessoas (chave, nome) values ('linkedin:abr-semrel', 'Pessoa Teste semrel');
  insert into banco_central.relacionamentos (pessoa_id, estrategia_id, situacao) select p.id, e.id, 'retomar' from banco_central.pessoas p, banco_central.estrategias e
  where p.chave = 'linkedin:abr-semrel' and e.codigo = 'E-ABR' returning relacionamentos.id into id;
  insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato, fonte_ref)
  select c.id, p.id, 'linkedin:abr-semrel', 'n-semrel' from banco_central.cadencias c, banco_central.pessoas p where c.codigo = 'C-ABR2' and p.chave = 'linkedin:abr-terceira';
  f := public.aba(id);
  execute public.dizer('n-semrel');
  t := public.como(public.um(), format('select cockpit.gravar_relacionamento(%s, 0, ''retomar'', ''x'', null, null, null, null)', id));
  f := f || ' ' || public.aba(id) || ' ' || split_part(t, '|', 1);
  execute public.desdizer('n-semrel');
  f := f || ' ' || public.aba(id);
  call public.caso('v3', nullif(f, 'retomar nenhuma P0002 retomar'));
end $$;

do $$
declare f text := ''; id bigint := (select r.id from banco_central.relacionamentos r where r.fonte_ref = 'antes-emprestada');
begin
  if not public.na_lista('naoexcluido') then f := f || ' o "não quero" excluído bloqueou;'; end if;
  insert into banco_central.respostas (inscricao_id, tipo, interesse) values (public.insc('neutra'), 'humana', 'nao');
  if public.lista() #>> '{contagens,aberturas}' is distinct from (select count(*)::text from jsonb_array_elements(public.lista() -> 'aberturas'))
     or not public.na_lista('naoexcluido') or not public.na_lista('auditada') or public.aba(public.rel('interessada')) <> 'retomar' then f := f || ' o de outra chave bloqueou;'; end if;
  call public.caso('n1', f);

  -- a inscrição do relacionamento "emprestada" é da "bloqueavel"
  f := public.aba(id);
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-bloqueavel';
  f := f || ' ' || public.aba(id);
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-bloqueavel';
  f := f || ' ' || public.aba(id);
  call public.caso('v1', nullif(f, 'historico nenhuma historico'));

  select r.id into id from banco_central.relacionamentos r where r.fonte_ref = 'antes-relpessoa' and r.inscricao_id is null;
  f := public.aba(id);
  update banco_central.pessoas set opt_out = true where chave = 'linkedin:abr-relpessoa';
  f := f || ' ' || public.aba(id);
  update banco_central.pessoas set opt_out = false where chave = 'linkedin:abr-relpessoa';
  f := f || ' ' || public.aba(id);
  call public.caso('v2', nullif(f, 'historico nenhuma historico'));
end $$;

-- a1 a a3 -----------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; ler text := 'select aberturas from cockpit.ler_aberturas()'; c text; foto text := public.foto(); v text; x text;
begin
  c := format($q$select cockpit.criar_relacionamento(%s, 'retomar', null)$q$, public.insc('auditada'));
  foreach x in array array[ler, c] loop
    foreach v in array array[public.como(null, x, 'anon'), public.como(public.um(), x, 'anon'), public.como(public.um(), x, 'service_role')] loop
      if v is null or v not like '42501|permission denied%' then f := f || ' ' || coalesce(v, 'nulo'); end if;
    end loop;
  end loop;
  if foto <> public.foto() then f := f || ' escreveu;'; end if;
  call public.caso('a1', f);

  f := '';
  foreach x in array array[public.fora(), null, '00000000-0000-4000-8000-000000000999'] loop
    v := public.como(x, 'select count(*) from cockpit.ler_aberturas()');
    if v is distinct from '0' then f := f || ' leu ' || coalesce(v, 'nulo'); end if;
    v := public.como(x, c);
    if v not like '42501|cockpit: só para membro do SaaS|||%' then f := f || ' ' || v; end if;
    -- quem não é membro não descobre por outro erro se a abertura existe nem se o valor vale
    v := public.como(x, $q$select cockpit.criar_relacionamento(999999, 'errada', 'errado')$q$);
    if v not like '42501|cockpit: só para membro do SaaS|||%' then f := f || ' ' || v; end if;
  end loop;
  if public.como(public.um(), 'select count(*) from cockpit.ler_aberturas()') is distinct from '1' then f := f || ' o membro não leu;'; end if;
  if foto <> public.foto() then f := f || ' escreveu;'; end if;
  call public.caso('a2', f);

  f := '';
  select string_agg(p.proname || ':' || p.prosecdef || ':' || p.provolatile::text || ':' || coalesce(array_to_string(p.proconfig, ','), 'sem') || ':'
                    || (select coalesce(string_agg(r, '' order by r), '-') from unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, p.oid, 'execute'))
                    || ':' || exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0), ' ' order by p.proname)
    into v from pg_proc p where p.pronamespace = 'cockpit'::regnamespace
     and p.proname in ('contatos_bloqueados', 'inscricoes_bloqueadas', 'relacionamentos_bloqueados', 'aberturas', 'ler_aberturas', 'criar_relacionamento');
  if v is distinct from 'aberturas:false:s:search_path=pg_catalog, pg_temp:-:false contatos_bloqueados:false:s:search_path=pg_catalog, pg_temp:-:false criar_relacionamento:true:v:search_path=pg_catalog, pg_temp:authenticated:false inscricoes_bloqueadas:false:s:search_path=pg_catalog, pg_temp:-:false '
       || 'ler_aberturas:true:s:search_path=pg_catalog, pg_temp:authenticated:false relacionamentos_bloqueados:false:s:search_path=pg_catalog, pg_temp:-:false' then f := f || ' ' || coalesce(v, 'nenhuma'); end if;
  foreach x in array array['select count(*) from banco_central.inscricoes', 'select count(*) from banco_central.respostas',
                           'insert into banco_central.relacionamentos (pessoa_id) values (1) returning 1'] loop
    v := public.como(public.um(), x);
    if v not like '42501|%' then f := f || ' ' || x || ': ' || coalesce(v, 'nulo'); end if;
  end loop;
  call public.caso('a3', f);
end $$;

-- u1 ----------------------------------------------------------------------------------------------------------------
do $$
declare f text := ''; v text; t text; n bigint := (select max(id) from banco_central.auditoria);
begin
  perform set_config('app.usuario', 'FALSO', true), set_config('app.origem', 'FALSA', true);
  v := public.criar(public.um(), 'auditada', 'retomar', 'outro');
  select string_agg(tabela || ':' || operacao || ':' || feito_por || ':' || coalesce(origem, '-'), ' ' order by id) into t from banco_central.auditoria where id > n;
  if t is distinct from 'relacionamentos:INSERT:qualificadora.um@motim.cc:cockpit' then f := f || ' ' || coalesce(t, 'sem linha') || ' ' || v; end if;
  if (select criado_por from banco_central.relacionamentos where id = public.rel('auditada')) is distinct from 'qualificadora.um@motim.cc' then f := f || ' carimbo;'; end if;
  call public.caso('u1', f);
end $$;

-- a criação numa transação, e a leitura na seguinte, da mesma conexão
create temp table criou as select public.criar(public.um(), 'motivos') v;
insert into public.casos select 'u2', case when v like '{%"criado": true%' and coalesce(current_setting('app.usuario', true), '') = '' and coalesce(current_setting('app.origem', true), '') = '' then 'ok'
  else concat_ws(' ', 'ficou na conexão:', current_setting('app.usuario', true), current_setting('app.origem', true), v) end from criou;

do $$ begin raise notice 'ENSAIO cockpit_9: %', (select jsonb_object_agg(k, v) from public.casos); end $$;
