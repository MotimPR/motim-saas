-- Migração banco_central_export_linkedin_ceo (versão 20261118181605).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.
-- Valor real omitido do repositório (nome do CEO); a versão aplicada no banco tem o literal.

-- Export oficial do LinkedIn do CEO: relação, mensagens (só o resumo), convites, endossos e quem ele segue.
alter table banco_central.relacao_ceo
  add column if not exists conversas integer,
  add column if not exists mensagens_total integer,
  add column if not exists mensagens_do_ceo integer,
  add column if not exists mensagens_do_contato integer,
  add column if not exists primeira_mensagem_em date,
  add column if not exists ultima_mensagem_em date,
  add column if not exists quem_iniciou text check (quem_iniciou is null or quem_iniciou in ('ceo','contato')),
  add column if not exists convite_direcao text check (convite_direcao is null or convite_direcao in ('enviado','recebido')),
  add column if not exists convite_em date,
  add column if not exists convite_com_nota boolean,
  add column if not exists endossos_do_contato integer,
  add column if not exists endossos_do_ceo integer,
  add column if not exists ceo_recomendou boolean,
  add column if not exists ceo_segue boolean;
comment on column banco_central.relacao_ceo.mensagens_total is 'Resumo das conversas no LinkedIn do CEO (export oficial). O texto das mensagens não é guardado.';
comment on column banco_central.relacao_ceo.quem_iniciou is 'Quem mandou a primeira mensagem da conversa mais antiga.';

insert into banco_central.listas (codigo, nome, tipo, descricao) values
 ('linkedin_conexoes_ceo','LinkedIn - conexões do CEO','origem','Export oficial do LinkedIn do CEO: conexões de 1º grau, com data e e-mail quando a pessoa deixou à vista'),
 ('linkedin_convites_ceo','LinkedIn - convites do CEO','origem','Export oficial: convites enviados e recebidos pelo CEO'),
 ('linkedin_conversas_ceo','LinkedIn - conversas do CEO','origem','Export oficial: pessoas com quem o CEO trocou mensagens (só o resumo)'),
 ('linkedin_empresas_seguidas_ceo','LinkedIn - empresas que o CEO segue','origem','Export oficial: empresas seguidas pelo CEO')
on conflict (codigo) do nothing;

create or replace function banco_central.carga_export_linkedin(p jsonb) returns jsonb
language plpgsql security invoker set search_path = banco_central, pg_temp as $f$
declare
  r jsonb; v_chave text; v_pid bigint; v_emp bigint; v_novo boolean; n int := 0; n_novas int := 0;
  l_con bigint; l_conv bigint; l_msg bigint; x text;
begin
  select id into l_con from listas where codigo='linkedin_conexoes_ceo';
  select id into l_conv from listas where codigo='linkedin_convites_ceo';
  select id into l_msg from listas where codigo='linkedin_conversas_ceo';
  for r in select * from jsonb_array_elements(p) loop
    continue when coalesce(r->>'slug','') = '';
    v_chave := 'linkedin:' || slug_pct(r->>'slug');
    v_emp := null;
    if r->>'empresa' is not null then
      select id into v_emp from empresas where lower(nome) = lower(r->>'empresa') order by chave_fraca, id limit 1;
      if v_emp is null then
        insert into empresas (chave, chave_fraca, nome, icp) values ('nome:'||lower(r->>'empresa'), true, r->>'empresa', 'sem_dado')
        on conflict (chave) do update set atualizado_em = now() returning id into v_emp;
      end if;
    end if;
    select id into v_pid from pessoas where chave = v_chave;
    v_novo := v_pid is null;
    if v_novo then
      insert into pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel, fontes)
      values (v_chave, r->>'nome', r->>'cargo', v_emp, 'https://www.linkedin.com/in/'||(r->>'slug'), 'a_classificar', array['export_linkedin_ceo'])
      returning id into v_pid;
      n_novas := n_novas + 1;
    else
      update pessoas set nome = coalesce(nome, r->>'nome'),
        cargo = case when papel_fonte = 'cowork_sales_navigator' then cargo else coalesce(r->>'cargo', cargo) end,
        empresa_id = case when papel_fonte = 'cowork_sales_navigator' then empresa_id else coalesce(v_emp, empresa_id) end,
        fontes = array(select distinct unnest(fontes || array['export_linkedin_ceo'])), atualizado_em = now()
      where id = v_pid;
    end if;
    if r->>'cargo' is not null or v_emp is not null then
      insert into vinculos (pessoa_id, empresa_id, empresa_texto, cargo, atual, fonte)
      values (v_pid, v_emp, r->>'empresa', r->>'cargo', true, 'export_linkedin_ceo') on conflict do nothing;
    end if;
    if (r->>'conexao')::boolean then insert into pessoa_lista (pessoa_id, lista_id) values (v_pid, l_con) on conflict do nothing; end if;
    if r ? 'convite' then insert into pessoa_lista (pessoa_id, lista_id) values (v_pid, l_conv) on conflict do nothing; end if;
    if r ? 'msg' then insert into pessoa_lista (pessoa_id, lista_id) values (v_pid, l_msg) on conflict do nothing; end if;
    insert into relacao_ceo as rc (pessoa_id, grau, conectados_desde, conversou, conversas, mensagens_total, mensagens_do_ceo, mensagens_do_contato,
      primeira_mensagem_em, ultima_mensagem_em, quem_iniciou, convite_direcao, convite_em, convite_com_nota, endossos_do_contato, endossos_do_ceo, ceo_recomendou, ceo_segue, fonte)
    values (v_pid, case when (r->>'conexao')::boolean then 1 end, (r->>'desde')::date,
      case when r ? 'msg' then true end,
      (r->'msg'->>'conv')::int, (r->'msg'->>'total')::int, (r->'msg'->>'ceo')::int, (r->'msg'->>'contato')::int,
      (r->'msg'->>'primeira')::date, (r->'msg'->>'ultima')::date, r->'msg'->>'iniciou',
      r->'convite'->>'dir', (r->'convite'->>'em')::date, (r->'convite'->>'nota')::boolean,
      (r->>'end_contato')::int, (r->>'end_ceo')::int, (r->>'recomendou')::boolean, (r->>'segue')::boolean, 'export_linkedin_ceo')
    on conflict (pessoa_id) do update set
      grau = coalesce(excluded.grau, rc.grau), conectados_desde = coalesce(excluded.conectados_desde, rc.conectados_desde),
      conversou = coalesce(excluded.conversou, rc.conversou), conversas = coalesce(excluded.conversas, rc.conversas),
      mensagens_total = coalesce(excluded.mensagens_total, rc.mensagens_total), mensagens_do_ceo = coalesce(excluded.mensagens_do_ceo, rc.mensagens_do_ceo),
      mensagens_do_contato = coalesce(excluded.mensagens_do_contato, rc.mensagens_do_contato),
      primeira_mensagem_em = coalesce(excluded.primeira_mensagem_em, rc.primeira_mensagem_em), ultima_mensagem_em = coalesce(excluded.ultima_mensagem_em, rc.ultima_mensagem_em),
      quem_iniciou = coalesce(excluded.quem_iniciou, rc.quem_iniciou), convite_direcao = coalesce(excluded.convite_direcao, rc.convite_direcao),
      convite_em = coalesce(excluded.convite_em, rc.convite_em), convite_com_nota = coalesce(excluded.convite_com_nota, rc.convite_com_nota),
      endossos_do_contato = coalesce(excluded.endossos_do_contato, rc.endossos_do_contato), endossos_do_ceo = coalesce(excluded.endossos_do_ceo, rc.endossos_do_ceo),
      ceo_recomendou = coalesce(excluded.ceo_recomendou, rc.ceo_recomendou), ceo_segue = coalesce(excluded.ceo_segue, rc.ceo_segue),
      fonte = case when rc.fonte = 'cowork_sales_navigator' then rc.fonte else 'export_linkedin_ceo' end, atualizado_em = now();
    if r->>'email' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(r->>'email'), '<export_ + nome do CEO + _conexoes>', 'visto_no_perfil') on conflict do nothing; end if;
    for x in select jsonb_array_elements_text(coalesce(r->'emails_msg','[]')) loop
      insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(x), '<export_ + nome do CEO + _mensagens>', 'mandado_pela_pessoa') on conflict do nothing;
    end loop;
    for x in select jsonb_array_elements_text(coalesce(r->'tels','[]')) loop
      insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'telefone', x, '<export_ + nome do CEO + _mensagens>', 'mandado_pela_pessoa') on conflict do nothing;
    end loop;
    n := n + 1;
  end loop;
  return jsonb_build_object('processadas', n, 'novas', n_novas);
end $f$;
revoke all on function banco_central.carga_export_linkedin(jsonb) from public, anon, authenticated, service_role;
