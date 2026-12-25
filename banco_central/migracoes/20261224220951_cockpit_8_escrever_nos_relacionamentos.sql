-- Cockpit de pré-vendas, parte 8: escrever nos Relacionamentos (MOT-510, épico MOT-212).
-- Nome no Supabase: cockpit_8_escrever_nos_relacionamentos. Vem depois da cockpit_7, que tem de estar aplicada.
--
-- Por quê: a etapa 3 só lê. Em 24/12/2026, só com SELECT: 10 relacionamentos, 0 conversas registradas e "prometido"
-- vazio nos 10. É a primeira escrita do Cockpit no banco.
--
-- O que cria ou troca (só no esquema cockpit; nada muda no banco_central):
--   1. cockpit.travar_relacionamento(id): a guarda das duas escritas. Trava a pessoa e o relacionamento, confere o
--      bloqueio (cockpit.relacionamentos_bloqueados(), da cockpit_7) depois da trava e põe o e-mail do login em
--      app.usuario, de onde a auditoria tira quem gravou. Security invoker, sem execute para papel de fora.
--        - A trava na pessoa é for share: a exclusão por LGPD (apagar_pessoa_lgpd) começa com for update na mesma linha,
--          então uma espera a outra, e nenhum texto entra depois de a exclusão ter listado o que apagar. O opt-out também
--          é um update nessa linha. Se o relacionamento mudar de pessoa durante a espera, a trava ficaria na pessoa
--          antiga: a escrita é recusada, e tentar de novo trava a certa.
--        - Relacionamento inexistente, excluído e bloqueado dão a mesma recusa: a tela não diz que a pessoa está
--          bloqueada nem por quê.
--        - Um "não quero" gravado no mesmo instante não espera a escrita. A escrita que passou antes fica, e o
--          relacionamento sai das abas na leitura seguinte.
--   2. cockpit.gravar_relacionamento(...): próximo passo, o que prometemos, dono (texto livre, decisão do Felipe em
--      18/12/2026), retomada (o dia ou o mês, nunca os dois) e situação. Os seis campos vão sempre juntos, e em branco
--      apaga. Grava só se a versão for a que a tela leu; senão, PT409 (a API responde 409) e nada muda. Pessoa, empresa,
--      inscrição, estratégia, contexto, motivo, fonte e carga não são parâmetros. Devolve a versão nova.
--   3. cockpit.registrar_interacao(...): uma conversa (dia, canal e resumo) em relacionamento_interacoes. Quem registrou
--      sai do login. A mesma conversa mandada de novo pela mesma pessoa (clique duplo, rede que caiu) devolve a que já
--      existe. Devolve o id.
--   4. cockpit.ler_relacionamentos(dia): o corpo da cockpit_7 com um campo a mais por item, versao_do_registro. A versao
--      do JSON continua 'cockpit_3': o app publicado antes ignora campo a mais e segue lendo.
--
-- Erros, sempre com texto fixo, porque a mensagem vai para o navegador e para o log do banco e nunca pode levar o que a
-- pessoa digitou: 42501 (não é membro), 22023 (valor fora do aceito), P0002 (não está disponível) e PT409 (versão velha).
-- Os valores são conferidos antes da gravação: o erro de um check da tabela traria a linha inteira no detalhe.
-- Quem mais grava nessas tabelas, em pg_proc de produção em 24/12/2026: a apagar_pessoa_lgpd e, chamadas à mão, a
-- juntar_pessoas, a juntar_empresas e a restaurar, que montam o SQL na hora. A cópia diária não as toca.

do $$
begin
  if to_regprocedure('cockpit.relacionamentos_bloqueados()') is null then
    raise exception 'cockpit_8: aplique antes a cockpit_7_nao_quero_da_inscricao';
  end if;
  -- as funções de filtro são sem execute para papel de fora: só o mesmo dono as chama
  if exists (select 1 from pg_proc f
             where f.oid in ('cockpit.relacionamentos_bloqueados()'::regprocedure, 'cockpit.ler_relacionamentos(date)'::regprocedure)
               and pg_get_userbyid(f.proowner) is distinct from current_user) then
    raise exception 'cockpit_8: aplique como o dono das funções do Cockpit, não como %', current_user;
  end if;
  if exists (select 1 from pg_proc f where f.pronamespace = 'cockpit'::regnamespace
             and f.proname in ('travar_relacionamento', 'gravar_relacionamento', 'registrar_interacao')) then
    raise exception 'cockpit_8: já aplicada';
  end if;
  -- a versão que sobe e a auditoria são gatilhos da tabela: sem eles, a escrita perderia a trava e o registro
  if (select count(*) from pg_trigger g
      where not g.tgisinternal and g.tgenabled = 'O'
        and (g.tgrelid, g.tgname) in (('banco_central.relacionamentos'::regclass, 'd_versao'),
                                      ('banco_central.relacionamentos'::regclass, 'c_carimbo'),
                                      ('banco_central.relacionamentos'::regclass, 'zz_auditoria'),
                                      ('banco_central.relacionamento_interacoes'::regclass, 'zz_auditoria'))) <> 4 then
    raise exception 'cockpit_8: falta um gatilho de versão, carimbo ou auditoria nas tabelas dos relacionamentos';
  end if;
end;
$$;

-- 1. A guarda das duas escritas -------------------------------------------------------------------------------------

create function cockpit.travar_relacionamento(p_id bigint)
returns text
language plpgsql
volatile
security invoker
set search_path = ''
as $f$
declare
  v_pessoa bigint;
  v_email text;
begin
  -- a pessoa primeiro, na mesma ordem da apagar_pessoa_lgpd, para uma não travar a outra
  select r.pessoa_id into v_pessoa from banco_central.relacionamentos r where r.id = p_id;
  perform 1 from banco_central.pessoas p where p.id = v_pessoa for share;
  if found then
    perform 1 from banco_central.relacionamentos r where r.id = p_id and r.pessoa_id = v_pessoa and r.excluido_em is null for update;
  end if;
  -- o bloqueio, numa consulta nova, depois das travas: vê o que foi confirmado enquanto esta escrita esperava
  if not found or exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = p_id) then
    raise exception 'cockpit: este relacionamento não está mais disponível' using errcode = 'P0002';
  end if;
  select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());
  perform set_config('app.usuario', v_email, true), set_config('app.origem', 'cockpit', true);
  return v_email;
end;
$f$;

comment on function cockpit.travar_relacionamento(bigint) is
  'Guarda das escritas do Cockpit nos relacionamentos (MOT-510): trava a pessoa e o relacionamento, recusa com P0002 o que não existe, está excluído ou está em cockpit.relacionamentos_bloqueados(), e põe o e-mail do login em app.usuario para a auditoria. Devolve o e-mail. Sem execute para papel de fora: só as funções do Cockpit a chamam, depois de conferir saas.e_membro().';

revoke all on function cockpit.travar_relacionamento(bigint) from public, anon, authenticated, service_role;

-- 2. Gravar o relacionamento ----------------------------------------------------------------------------------------

create function cockpit.gravar_relacionamento(p_id bigint, p_versao integer, p_situacao text, p_proximo_passo text,
                                              p_prometido text, p_responsavel text, p_retomar_em date, p_retomar_mes date)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $f$
declare
  v_passo text := nullif(btrim(p_proximo_passo, E' \t\r\n'), '');
  v_prometido text := nullif(btrim(p_prometido, E' \t\r\n'), '');
  v_dono text := nullif(btrim(p_responsavel, E' \t\r\n'), '');
  v_versao integer;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';
  end if;
  if p_situacao is null or p_situacao not in ('retomar', 'com_vendas', 'historico', 'concluido') then
    raise exception 'cockpit: situação fora da lista' using errcode = '22023';
  end if;
  if length(v_passo) > 2000 or length(v_prometido) > 2000 or length(v_dono) > 200 then
    raise exception 'cockpit: texto longo demais' using errcode = '22023';
  end if;
  if p_retomar_em is not null and p_retomar_mes is not null then
    raise exception 'cockpit: a retomada é um dia ou um mês, não os dois' using errcode = '22023';
  end if;
  -- os limites também recusam infinity, que a leitura não sabe mostrar
  if p_retomar_em not between '2020-01-01' and '2099-12-31' or p_retomar_mes not between '2020-01-01' and '2099-12-31'
     or p_retomar_mes <> date_trunc('month', p_retomar_mes)::date then
    raise exception 'cockpit: data de retomada fora do aceito' using errcode = '22023';
  end if;

  perform cockpit.travar_relacionamento(p_id);

  update banco_central.relacionamentos r
     set situacao = p_situacao, proximo_passo = v_passo, prometido = v_prometido, responsavel = v_dono,
         retomar_em = p_retomar_em, retomar_mes = p_retomar_mes
   where r.id = p_id and r.versao = p_versao
  returning r.versao into v_versao;
  if not found then
    raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';
  end if;
  return v_versao;
end;
$f$;

comment on function cockpit.gravar_relacionamento(bigint, integer, text, text, text, text, date, date) is
  'Grava situação, próximo passo, o que prometemos, dono (texto livre) e retomada (dia ou mês) de um relacionamento que já existe, só para membro (saas.e_membro). Os campos vão todos juntos; em branco apaga. p_versao é o versao_do_registro que a tela leu: se outra pessoa gravou antes, recusa com PT409 e nada muda. Recusa com P0002 o inexistente, o excluído e o bloqueado (cockpit.relacionamentos_bloqueados). Quem gravou sai do login, na auditoria. Devolve a versão nova. Rota de escrita do app do SaaS (MOT-510).';

revoke all on function cockpit.gravar_relacionamento(bigint, integer, text, text, text, text, date, date)
  from public, anon, authenticated, service_role;
grant execute on function cockpit.gravar_relacionamento(bigint, integer, text, text, text, text, date, date) to authenticated;

-- 3. Registrar uma conversa -----------------------------------------------------------------------------------------

create function cockpit.registrar_interacao(p_id bigint, p_dia date, p_canal text, p_resumo text)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_resumo text := nullif(btrim(p_resumo, E' \t\r\n'), '');
  v_quem text;
  v_id bigint;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';
  end if;
  if p_canal is null or p_canal not in ('linkedin', 'email', 'whatsapp', 'reuniao', 'telefone') then
    raise exception 'cockpit: canal fora da lista' using errcode = '22023';
  end if;
  if v_resumo is null or length(v_resumo) > 4000 then
    raise exception 'cockpit: o resumo tem de ter de 1 a 4000 caracteres' using errcode = '22023';
  end if;
  if p_dia is null or p_dia not between '2020-01-01' and v_hoje then
    raise exception 'cockpit: o dia da conversa tem de ser hoje ou antes' using errcode = '22023';
  end if;

  v_quem := cockpit.travar_relacionamento(p_id);

  -- a mesma conversa de novo: devolve a que já existe
  select h.id into v_id from banco_central.relacionamento_interacoes h
  where h.relacionamento_id = p_id and h.excluido_em is null and h.quem = v_quem and h.canal = p_canal
    and h.resumo = v_resumo and (h.em at time zone 'America/Sao_Paulo')::date = p_dia
  limit 1;
  if v_id is null then
    -- hoje guarda a hora; um dia passado, que a tela manda sem hora, fica ao meio-dia de São Paulo
    insert into banco_central.relacionamento_interacoes (relacionamento_id, em, canal, quem, resumo, fonte)
    values (p_id, case when p_dia = v_hoje then now() else (p_dia + time '12:00') at time zone 'America/Sao_Paulo' end,
            p_canal, v_quem, v_resumo, 'cockpit')
    returning id into v_id;
  end if;
  return v_id;
end;
$f$;

comment on function cockpit.registrar_interacao(bigint, date, text, text) is
  'Registra uma conversa (dia, canal e resumo) no histórico de um relacionamento que já existe, só para membro (saas.e_membro). Quem registrou é o e-mail do login. Recusa com P0002 o relacionamento inexistente, excluído ou bloqueado (cockpit.relacionamentos_bloqueados). A mesma conversa mandada de novo pela mesma pessoa devolve a que já existe. Devolve o id. Rota de escrita do app do SaaS (MOT-510).';

revoke all on function cockpit.registrar_interacao(bigint, date, text, text) from public, anon, authenticated, service_role;
grant execute on function cockpit.registrar_interacao(bigint, date, text, text) to authenticated;

-- 4. A leitura devolve a versão do registro ---------------------------------------------------------------------------

create or replace function cockpit.ler_relacionamentos(p_dia date default null)
returns table (relacionamentos jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  -- Padrão: hoje em São Paulo; um dia no futuro vira hoje.
  v_dia date := least(coalesce(p_dia, v_hoje), v_hoje);
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;

  return query
  -- PONTO DE CORTE POR QUALIFICADOR (MOT-466). Hoje: o time inteiro.
  with rels as (
    select r.*,
           case r.situacao when 'retomar' then 'retomar' when 'com_vendas' then 'com_vendas'
                           when 'historico' then 'historico' when 'concluido' then 'historico' end aba
    from banco_central.v_relacionamentos r
    where r.excluido_em is null  -- a v_relacionamentos já tira; a função não depende disso
      and r.situacao in ('retomar', 'com_vendas', 'historico', 'concluido')
      -- LGPD e "não quero", da pessoa ou da própria inscrição: o filtro único do relacionamento (MOT-523)
      and not exists (select 1 from cockpit.relacionamentos_bloqueados() b where b.relacionamento_id = r.id)),
  itens as (
    select rl.aba, rl.id,
           case when rl.aba <> 'retomar' then null
                when rl.retomar_em is not null and rl.retomar_em <= v_dia then 'ate_hoje'
                when rl.retomar_em is null and rl.retomar_mes is not null
                     and rl.retomar_mes <= date_trunc('month', v_dia)::date then 'ate_hoje'
                when rl.retomar_em is not null or rl.retomar_mes is not null then 'agendado'
                else 'sem_data' end faixa,
           coalesce(rl.retomar_em, rl.retomar_mes) data_efetiva,
           coalesce(rl.atualizado_em, rl.criado_em) mexido_em,
           re.situacao reuniao_situacao, re.data_reuniao,
           rl.versao, rl.situacao, rl.motivo_abertura, rl.canal,
           nullif(btrim(rl.contexto), '') contexto, nullif(btrim(rl.proximo_passo), '') proximo_passo,
           nullif(btrim(rl.prometido), '') prometido, nullif(btrim(rl.responsavel), '') responsavel,
           rl.retomar_em, rl.retomar_mes, e.codigo estrategia, rl.inscricao_id,
           coalesce((select jsonb_agg(jsonb_build_object(
                               'em', (h.em at time zone 'America/Sao_Paulo')::date, 'canal', h.canal,
                               'resumo', h.resumo) order by h.em desc, h.id desc)
                     from (select ri.id, ri.em, ri.canal, ri.resumo
                           from banco_central.v_relacionamento_interacoes ri
                           where ri.relacionamento_id = rl.id and ri.excluido_em is null
                           order by ri.em desc, ri.id desc
                           limit 20) h), '[]'::jsonb) historico,
           nullif(btrim(p.nome), '') nome, nullif(btrim(p.cargo), '') cargo,
           coalesce(nullif(btrim(er.nome), ''), nullif(btrim(ep.nome), '')) empresa,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'email' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'verified', 'visto_no_perfil')
             order by array_position(array['mandado_pela_pessoa', 'verified', 'visto_no_perfil'], ct.status), ct.id
             limit 1) email,
           (select ct.valor from banco_central.contatos ct
             where ct.pessoa_id = p.id and ct.tipo = 'telefone' and nullif(btrim(ct.valor), '') is not null
               and ct.status in ('mandado_pela_pessoa', 'visto_no_perfil', 'work_hq')
             order by array_position(array['mandado_pela_pessoa', 'visto_no_perfil', 'work_hq'], ct.status), ct.id
             limit 1) telefone,
           nullif(btrim(p.linkedin_url), '') linkedin
    from rels rl
    join banco_central.pessoas p on p.id = rl.pessoa_id
    left join banco_central.v_estrategias e on e.id = rl.estrategia_id
    left join banco_central.empresas er on er.id = rl.empresa_id
    left join banco_central.empresas ep on ep.id = p.empresa_id
    left join lateral (
      select r2.situacao, r2.data_reuniao from banco_central.v_reunioes r2
      where r2.inscricao_id = rl.inscricao_id and r2.excluido_em is null
      order by r2.data_reuniao desc nulls last, r2.id desc
      limit 1) re on true),
  objetos as (
    select i.*, jsonb_build_object(
             'relacionamento', i.id, 'versao_do_registro', i.versao, 'situacao', i.situacao, 'motivo_abertura', i.motivo_abertura, 'canal', i.canal,
             'contexto', i.contexto, 'proximo_passo', i.proximo_passo, 'prometido', i.prometido,
             'responsavel', i.responsavel, 'retomar_em', i.retomar_em, 'retomar_mes', i.retomar_mes,
             'faixa', i.faixa,
             'dias_de_atraso', case when i.faixa = 'ate_hoje' and i.retomar_em is not null
                                    then v_dia - i.retomar_em end,
             'atualizado_em', (i.mexido_em at time zone 'America/Sao_Paulo')::date,
             'estrategia', i.estrategia, 'inscricao', i.inscricao_id,
             'reuniao_situacao', i.reuniao_situacao,
             'reuniao_em', (i.data_reuniao at time zone 'America/Sao_Paulo')::date,
             'historico', i.historico, 'nome', i.nome, 'cargo', i.cargo, 'empresa', i.empresa,
             'email', i.email, 'telefone', i.telefone, 'linkedin', i.linkedin) j
    from itens i)
  select jsonb_build_object(
    'versao', 'cockpit_3',
    'dia', v_dia,
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object(
      'retomar', (select count(*) from objetos where aba = 'retomar'),
      'retomar_ate_hoje', (select count(*) from objetos where aba = 'retomar' and faixa = 'ate_hoje'),
      'retomar_agendados', (select count(*) from objetos where aba = 'retomar' and faixa = 'agendado'),
      'retomar_sem_data', (select count(*) from objetos where aba = 'retomar' and faixa = 'sem_data'),
      'com_vendas', (select count(*) from objetos where aba = 'com_vendas'),
      'historico', (select count(*) from objetos where aba = 'historico')),
    'retomar', coalesce((select jsonb_agg(o.j order by
                           array_position(array['ate_hoje', 'agendado', 'sem_data'], o.faixa),
                           o.data_efetiva nulls last, o.id)
                         from objetos o where o.aba = 'retomar'), '[]'::jsonb),
    'com_vendas', coalesce((select jsonb_agg(o.j order by o.data_reuniao desc nulls last, o.id)
                            from objetos o where o.aba = 'com_vendas'), '[]'::jsonb),
    'historico', coalesce((select jsonb_agg(o.j order by o.mexido_em desc nulls last, o.id)
                           from objetos o where o.aba = 'historico'), '[]'::jsonb),
    'sem_dado', jsonb_build_object(
      'historico_da_conversa', 'falta: histórico da conversa',
      'prometido', 'falta: o que prometemos',
      'responsavel', 'falta: dono',
      'reuniao_hubspot', 'falta: reunião realizada no HubSpot'));
end;
$f$;

comment on function cockpit.ler_relacionamentos(date) is
  'Relacionamentos do Cockpit de pré-vendas (quem deu abertura) para um dia (padrão e teto: hoje em São Paulo), do time inteiro, em JSON: três listas, retomar (com a faixa até hoje, agendado ou sem data), com_vendas e historico, com contexto, próximo passo, o que prometemos, retomada, dono, estratégia, a versão do registro (a que a tela devolve em cockpit.gravar_relacionamento), a reunião segundo a Central, o histórico da conversa, nome, cargo, empresa, um e-mail, um telefone e o LinkedIn; e as contagens. Relacionamento de cockpit.relacionamentos_bloqueados() (pessoa com opt-out, exclusão, bloqueio no histórico ou "não quero", ou "não quero" na própria inscrição) nunca aparece. Zero linhas para quem não é membro (saas.e_membro). Rota de leitura do app do SaaS (MOT-496, MOT-499, MOT-510, MOT-523).';

-- create or replace mantém os grants; repetidos para a função ficar igual à da cockpit_7 mesmo que alguém tenha mexido.
revoke all on function cockpit.ler_relacionamentos(date) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to authenticated;
