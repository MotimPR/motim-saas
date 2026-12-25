-- Cockpit de pré-vendas, parte 9: o qualificador escolhe quais aberturas viram relacionamento (MOT-561, épico MOT-212).
-- Nome no Supabase: cockpit_9_escolher_aberturas. Vem depois da cockpit_8, que tem de estar aplicada.
--
-- Por quê: a cópia diária não cria relacionamento, e as aberturas novas ficam sem lugar na tela. Em 24/12/2026, só com
-- SELECT: 23 inscrições com resposta humana "interessado" ou "indicou" e sem relacionamento, de 23 pessoas; nenhuma
-- bloqueada nem sem pessoa ligada. Quem escolhe é o qualificador, uma a uma (decisão do Felipe); nada nasce sozinho.
--
-- O que cria ou troca (só no esquema cockpit; nada muda no banco_central):
--   1. cockpit.contatos_bloqueados() e cockpit.inscricoes_bloqueadas(): quem o Cockpit não pode mostrar. Um "não quero" em
--      qualquer cadência bloqueia o contato em todas (decisão do Felipe em 24/12/2026). O contato é reconhecido pela chave:
--      a da pessoa e as de todas as inscrições dela. Depois da juntar_pessoas, a chave antiga só está na inscrição, e a
--      planilha pode recriar a pessoa com ela: o bloqueio de um dos dois registros vale para o outro, também o do histórico
--      de abordagens (descadastro, recusou), que é casado pelo perfil.
--      Limites:
--        - Por nome não bloqueia (decisão do Felipe em 25/12/2026). Sem o LinkedIn na planilha, a cópia diária grava a chave
--          "nome:<nome>|<empresa>", sem pessoa ligada. Um "não quero" ali não tira da lista a pessoa de mesmo nome na mesma
--          empresa. Em 25/12/2026 há 1 "não quero" assim, e nenhuma pessoa com o nome dele.
--        - A pessoa que saiu numa junção sem deixar a chave dela numa inscrição leva a chave embora, e só a auditoria a
--          guarda. Sem inscrição: em 25/12/2026 há 6 assim, todas com chave da CVM, que a planilha não usa. Com a inscrição
--          gravada como "pessoa:<id>", em vez do perfil: há 32, todas da carga de 04/12/2026 (leitura_cowork); nenhuma é de
--          pessoa bloqueada ou que saiu numa junção, e nenhuma função do banco grava essa chave. O conserto é na juntar_pessoas.
--        - Três registros da mesma pessoa: o "não quero" de um recriado bloqueia quem ficou, e não o outro recriado.
--        - O bloqueio do histórico casado só pelo id do HubSpot ou do Apollo se perde quando os dois registros têm ids diferentes.
--   2. cockpit.relacionamentos_bloqueados(): mesma assinatura. O relacionamento passa a ser bloqueado também pelo contato e
--      pela inscrição do item 1; antes, só por cockpit.pessoas_bloqueadas() e pelo "não quero" na própria inscrição. Vale nas
--      abas e nas duas escritas da cockpit_8 (MOT-523).
--   3. cockpit.aberturas(): as inscrições que podem virar relacionamento, com a resposta mais recente que abriu. A lista e
--      a criação leem daqui: o que não aparece na lista não pode ser criado.
--   4. cockpit.ler_aberturas(): a lista da tela, em JSON. Mostra a análise do time, e não o resumo, que traz o que a
--      pessoa escreveu (decisão do Felipe em 24/12/2026). A abertura sem pessoa ligada não vira relacionamento, porque a
--      tabela exige a pessoa: sai da lista e entra na contagem sem_pessoa, para não sumir calada.
--   5. cockpit.criar_relacionamento(inscrição, situação, motivo): cria em "retomar", ou direto em "historico" quando o
--      qualificador não quer retomar (decisão do Felipe em 24/12/2026: guardar, em vez de descartar). Pessoa, empresa,
--      estratégia, canal e contexto (a análise do time) saem da inscrição e da resposta, nunca de parâmetro.
--        - Trava a pessoa com for share, como a cockpit_8: a exclusão por LGPD e o opt-out esperam a criação, ou a
--          criação espera por eles e é recusada, porque confere tudo de novo depois da trava. A empresa é travada antes,
--          na mesma ordem da juntar_empresas.
--        - Clique duplo ou duas pessoas ao mesmo tempo: o índice único relacionamentos_pessoa_estrategia_ativo deixa
--          entrar um só. O segundo pedido espera o primeiro e devolve o que já existe, com criado = false.
--        - Inscrição inexistente, excluída, sem pessoa, sem abertura e bloqueada dão a mesma recusa (P0002).
--        - Um "não quero" gravado no mesmo instante não espera a criação, como na cockpit_8: o relacionamento sai das abas
--          na leitura seguinte.
--   A cockpit.pessoas_bloqueadas() não muda: a Fila, o chat e a cópia diária a usam, e seguem sem o que o item 1 acrescenta.
--
-- Erros, sempre com texto fixo: 42501 (não é membro), 22023 (valor fora da lista) e P0002 (não está disponível).

do $$
begin
  if to_regprocedure('cockpit.travar_relacionamento(bigint)') is null then
    raise exception 'cockpit_9: aplique antes a cockpit_8_escrever_nos_relacionamentos';
  end if;
  -- as funções de filtro são sem execute para papel de fora: só o mesmo dono as chama
  if exists (select 1 from pg_proc f
             where f.oid in ('cockpit.pessoas_bloqueadas()'::regprocedure, 'cockpit.relacionamentos_bloqueados()'::regprocedure)
               and pg_get_userbyid(f.proowner) is distinct from current_user) then
    raise exception 'cockpit_9: aplique como o dono das funções do Cockpit, não como %', current_user;
  end if;
  if exists (select 1 from pg_proc f where f.pronamespace = 'cockpit'::regnamespace
             and f.proname in ('contatos_bloqueados', 'inscricoes_bloqueadas', 'aberturas', 'ler_aberturas', 'criar_relacionamento')) then
    raise exception 'cockpit_9: já aplicada';
  end if;
  -- sem o gatilho, a criação não deixaria registro de quem criou
  if not exists (select 1 from pg_trigger g where g.tgrelid = 'banco_central.relacionamentos'::regclass
                 and g.tgname = 'zz_auditoria' and not g.tgisinternal and g.tgenabled = 'O') then
    raise exception 'cockpit_9: falta o gatilho de auditoria em relacionamentos';
  end if;
  -- sem o índice, o clique duplo criaria dois
  if not exists (select 1 from pg_index x where x.indexrelid = to_regclass('banco_central.relacionamentos_pessoa_estrategia_ativo')
                 and x.indisunique and x.indisvalid) then
    raise exception 'cockpit_9: falta o índice único de um relacionamento por pessoa e estratégia';
  end if;
end;
$$;

-- 1. Quem não pode aparecer: o contato e a inscrição dele ------------------------------------------------------------

create function cockpit.contatos_bloqueados()
returns table (chave text, pessoa_id bigint)
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  with b as materialized (select x.pessoa_id from cockpit.pessoas_bloqueadas() x),
  k as materialized (
    -- a chave em que foi dito "não quero", em qualquer cadência, com ou sem pessoa ligada, inclusive em inscrição excluída
    select i.chave_contato chave from banco_central.inscricoes i
    join banco_central.respostas x on x.inscricao_id = i.id
    where x.excluido_em is null and x.interesse = 'nao'
    union
    -- a do perfil com bloqueio no histórico de abordagens: depois de uma junção, nenhuma pessoa tem mais essa chave
    select hc.chave_linkedin from banco_central.historico_contatos hc where hc.bloqueio is not null and hc.chave_linkedin is not null
    union
    -- e as de quem já está bloqueado: a da pessoa e as das inscrições dela
    select p.chave from banco_central.pessoas p join b on b.pessoa_id = p.id
    union
    select i.chave_contato from banco_central.inscricoes i join b on b.pessoa_id = i.pessoa_id)
  select k.chave, null::bigint from k
  union all
  select null, z.id from (
    -- as pessoas com uma dessas chaves. A de quem está bloqueado está na lista acima, então ninguém de antes fica de fora
    select p.id from banco_central.pessoas p join k on k.chave = p.chave
    union
    -- depois de uma junção, a chave antiga da pessoa só está nas inscrições dela
    select i.pessoa_id from banco_central.inscricoes i join k on k.chave = i.chave_contato where i.pessoa_id is not null) z
$f$;

comment on function cockpit.contatos_bloqueados() is
  'Filtro único do contato nos Relacionamentos (MOT-561): as chaves de contato e as pessoas que o Cockpit não pode mostrar, cada linha com uma das duas. Chaves: a de toda inscrição com "não quero" (interesse = nao, não excluída), a do perfil com bloqueio no histórico de abordagens e todas as de quem está em cockpit.pessoas_bloqueadas(). Pessoas: as que têm uma dessas chaves, a dela ou a de uma inscrição dela. Não casa por nome e empresa. Sem execute para papel de fora: só as funções do Cockpit a chamam.';

revoke all on function cockpit.contatos_bloqueados() from public, anon, authenticated, service_role;

create function cockpit.inscricoes_bloqueadas()
returns table (inscricao_id bigint)
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  with b as materialized (select x.chave, x.pessoa_id from cockpit.contatos_bloqueados() x)
  select i.id from banco_central.inscricoes i join b on b.pessoa_id = i.pessoa_id
  union
  -- pela chave da própria inscrição, que vale também sem pessoa ligada
  select i.id from banco_central.inscricoes i join b on b.chave = i.chave_contato
$f$;

comment on function cockpit.inscricoes_bloqueadas() is
  'Filtro único da inscrição no Cockpit (MOT-561): os ids de inscrição de uma pessoa de cockpit.contatos_bloqueados(), ou com uma chave de lá, com ou sem pessoa ligada. Não vira relacionamento nem aparece nas aberturas. Sem execute para papel de fora: só as funções do Cockpit a chamam.';

revoke all on function cockpit.inscricoes_bloqueadas() from public, anon, authenticated, service_role;

-- 2. O filtro único do relacionamento, agora com o do contato e o da inscrição --------------------------------------

create or replace function cockpit.relacionamentos_bloqueados()
returns table (relacionamento_id bigint)
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  -- a pessoa do relacionamento, mesmo quando ele não tem inscrição
  select r.id from banco_central.v_relacionamentos r
  join cockpit.contatos_bloqueados() b on b.pessoa_id = r.pessoa_id
  union
  -- a inscrição do relacionamento, mesmo sem pessoa ligada ou ligada a outra pessoa
  select r.id from banco_central.v_relacionamentos r
  join cockpit.inscricoes_bloqueadas() b on b.inscricao_id = r.inscricao_id
$f$;

comment on function cockpit.relacionamentos_bloqueados() is
  'Filtro único do relacionamento no Cockpit (MOT-523, MOT-561): os ids de relacionamento de pessoa em cockpit.contatos_bloqueados() ou com a inscrição em cockpit.inscricoes_bloqueadas(). O Cockpit não mostra nem grava nesses relacionamentos. Sem execute para papel de fora: só as funções do Cockpit a chamam.';

revoke all on function cockpit.relacionamentos_bloqueados() from public, anon, authenticated, service_role;

-- 3. As aberturas que podem virar relacionamento --------------------------------------------------------------------

create function cockpit.aberturas()
returns table (inscricao_id bigint, pessoa_id bigint, empresa_id bigint, estrategia_id bigint, respondeu_em timestamptz,
               interesse text, canal text, analise text)
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  select distinct on (i.id) i.id, i.pessoa_id, coalesce(i.empresa_id, p.empresa_id), c.estrategia_id, x.recebida_em, x.interesse,
         -- sem olhar a caixa: a planilha escreve "WhatsApp" e "Whatsapp"
         case lower(x.canal) when 'linkedin' then 'linkedin' when 'e-mail' then 'email' when 'whatsapp' then 'whatsapp'
                             when 'telefone' then 'telefone' end,
         nullif(btrim(x.analise, E' \t\r\n'), '')
  from banco_central.inscricoes i
  join banco_central.cadencias c on c.id = i.cadencia_id
  join banco_central.respostas x on x.inscricao_id = i.id
  left join banco_central.pessoas p on p.id = i.pessoa_id
  where i.excluido_em is null and x.excluido_em is null
    and x.tipo = 'humana' and x.interesse in ('interessado', 'indicou')
    -- LGPD e "não quero", da pessoa ou pela chave de contato
    and not exists (select 1 from cockpit.inscricoes_bloqueadas() b where b.inscricao_id = i.id)
    -- já tem relacionamento: pela própria inscrição, ou da mesma pessoa na mesma estratégia, que só pode ter um
    and not exists (select 1 from banco_central.relacionamentos r
                    where r.excluido_em is null
                      and (r.inscricao_id = i.id or (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id)))
  order by i.id, x.recebida_em desc nulls last, x.id desc
$f$;

comment on function cockpit.aberturas() is
  'As inscrições que podem virar relacionamento (MOT-561): não excluídas, com resposta humana "interessado" ou "indicou", sem relacionamento vivo da inscrição nem da mesma pessoa na mesma estratégia, e fora de cockpit.inscricoes_bloqueadas(). Uma linha por inscrição, com a resposta mais recente que abriu. pessoa_id nulo: a inscrição está sem pessoa ligada e não pode virar relacionamento. Sem execute para papel de fora: só a cockpit.ler_aberturas() e a cockpit.criar_relacionamento() a chamam.';

revoke all on function cockpit.aberturas() from public, anon, authenticated, service_role;

-- 4. A lista da tela ------------------------------------------------------------------------------------------------

create function cockpit.ler_aberturas()
returns table (aberturas jsonb)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $f$
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro.
  with a as materialized (select * from cockpit.aberturas())
  select jsonb_build_object(
    'versao', 'aberturas_1',
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object(
      'aberturas', (select count(*) from a where a.pessoa_id is not null),
      'sem_pessoa', (select count(*) from a where a.pessoa_id is null)),
    'aberturas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'inscricao', a.inscricao_id,
               'respondeu_em', (a.respondeu_em at time zone 'America/Sao_Paulo')::date,
               'interesse', a.interesse, 'canal', a.canal, 'analise', a.analise,
               'estrategia', e.codigo, 'nome', p.nome, 'cargo', nullif(btrim(p.cargo), ''),
               'empresa', nullif(btrim(m.nome), ''))
             order by a.respondeu_em desc nulls last, a.inscricao_id desc)
      from a
      join banco_central.pessoas p on p.id = a.pessoa_id
      left join banco_central.v_estrategias e on e.id = a.estrategia_id
      left join banco_central.empresas m on m.id = a.empresa_id), '[]'::jsonb));
end;
$f$;

comment on function cockpit.ler_aberturas() is
  'As aberturas que ainda não viraram relacionamento (cockpit.aberturas()), do time inteiro, em JSON, da resposta mais recente para a mais antiga: inscrição, dia da resposta, interesse (interessado ou indicou), canal, análise do time, estratégia, nome, cargo e empresa; e as contagens, com as que estão sem pessoa ligada, que não entram na lista. Não traz o resumo da resposta. Pessoa bloqueada e "não quero" nunca aparecem nem contam (cockpit.inscricoes_bloqueadas()). Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-561).';

revoke all on function cockpit.ler_aberturas() from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_aberturas() to authenticated;

-- 5. Criar o relacionamento -----------------------------------------------------------------------------------------

create function cockpit.criar_relacionamento(p_inscricao bigint, p_situacao text, p_motivo text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
as $f$
declare
  v_pessoa bigint;
  v_email text;
  v_id bigint;
  v_situacao text;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';
  end if;
  if p_situacao is null or p_situacao not in ('retomar', 'historico') then
    raise exception 'cockpit: situação fora da lista' using errcode = '22023';
  end if;
  -- o motivo é opcional
  if p_motivo not in ('pediu_material', 'indicou', 'pediu_reuniao', 'reuniao_realizada', 'mais_para_frente', 'outro') then
    raise exception 'cockpit: motivo fora da lista' using errcode = '22023';
  end if;

  select i.pessoa_id into v_pessoa from banco_central.inscricoes i where i.id = p_inscricao;
  -- a empresa antes da pessoa, na ordem da juntar_empresas: ao contrário, as duas podem travar em círculo
  perform 1 from banco_central.empresas e
   where e.id = (select coalesce(i.empresa_id, p.empresa_id) from banco_central.inscricoes i
                 left join banco_central.pessoas p on p.id = i.pessoa_id where i.id = p_inscricao) for key share;
  perform 1 from banco_central.pessoas p where p.id = v_pessoa for share;

  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());
  perform set_config('app.usuario', v_email, true), set_config('app.origem', 'cockpit', true);

  -- numa consulta nova, depois da trava: vê o que foi confirmado enquanto esta criação esperava. A pessoa tem de ser a
  -- que foi travada: se a inscrição mudou de pessoa na espera, a criação é recusada, e tentar de novo trava a certa.
  insert into banco_central.relacionamentos (pessoa_id, empresa_id, estrategia_id, inscricao_id, situacao, motivo_abertura,
                                             contexto, canal, fonte)
  select a.pessoa_id, a.empresa_id, a.estrategia_id, a.inscricao_id, p_situacao, p_motivo, a.analise,
         nullif(a.canal, 'telefone'),  -- a tabela não aceita telefone
         'cockpit'
  from cockpit.aberturas() a
  where a.inscricao_id = p_inscricao and a.pessoa_id = v_pessoa
  on conflict do nothing
  returning id, situacao into v_id, v_situacao;
  if v_id is not null then
    return jsonb_build_object('relacionamento', v_id, 'situacao', v_situacao, 'criado', true);
  end if;

  -- já existe: o segundo clique, ou outra pessoa do time criou antes
  select r.id, r.situacao into v_id, v_situacao
  from banco_central.inscricoes i
  join banco_central.cadencias c on c.id = i.cadencia_id
  join banco_central.relacionamentos r
    on r.inscricao_id = i.id or (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id)
  where i.id = p_inscricao and r.excluido_em is null
    and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)
  -- o da mesma pessoa e estratégia primeiro: pela inscrição pode haver um de outra pessoa ou de outra estratégia
  order by (r.pessoa_id = i.pessoa_id and r.estrategia_id = c.estrategia_id) is true desc, r.id
  limit 1;
  if v_id is null then
    raise exception 'cockpit: esta abertura não está mais disponível' using errcode = 'P0002';
  end if;
  return jsonb_build_object('relacionamento', v_id, 'situacao', v_situacao, 'criado', false);
end;
$f$;

comment on function cockpit.criar_relacionamento(bigint, text, text) is
  'Cria o relacionamento de uma abertura (cockpit.aberturas()), só para membro (saas.e_membro): em retomar, ou em historico para guardar sem retomar, com o motivo opcional. Pessoa, empresa, estratégia, canal e contexto (a análise do time) saem da inscrição e da resposta. Se já existe um relacionamento vivo da inscrição, ou da mesma pessoa na mesma estratégia, devolve esse, com criado = false, e não muda nada. Recusa com P0002 a inscrição inexistente, excluída, sem pessoa, sem abertura ou bloqueada (cockpit.inscricoes_bloqueadas). Quem criou sai do login, na auditoria. Devolve o id, a situação e se criou. Rota de escrita do app do SaaS (MOT-561).';

revoke all on function cockpit.criar_relacionamento(bigint, text, text) from public, anon, authenticated, service_role;
grant execute on function cockpit.criar_relacionamento(bigint, text, text) to authenticated;
