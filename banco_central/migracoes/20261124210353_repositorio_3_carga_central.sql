-- Migração repositorio_3_carga_central (versão 20261124210353).
-- Aplicada no Supabase (projeto do banco central) pelo conector; arquivo exportado de supabase_migrations.schema_migrations em 24/11/2026.

-- Repositório de dados, parte 3: primeira carga da Central de Controle (estratégias, cadências, copies, inscrições, toques e respostas).
-- Recebe a leitura das abas já interpretada (jsonb) e grava tudo numa transação, com histórico (auditoria) e o resumo na tabela cargas.
-- Pessoa casa pela chave do LinkedIn (linkedin: + slug_pct); sem casamento, é criada com fonte 'central'. Empresa casa pela pessoa ou pelo nome exato, único.
-- Só para a primeira carga de cada estratégia: os códigos de estratégia são únicos, então uma segunda chamada com a mesma estratégia falha inteira.
create or replace function banco_central.carga_central_inicial(p jsonb, p_observacao text default null)
returns jsonb language plpgsql set search_path = banco_central, pg_catalog as $fn$
declare
  v_carga bigint; e jsonb; a jsonb; c jsonb; i jsonb; t jsonb;
  v_est bigint; v_cad bigint; v_pes bigint; v_emp bigint; v_ins bigint; v_toq bigint; v_copy bigint;
  v_chave text; n_pes_criadas int := 0; n_pes_casadas int := 0; div jsonb := '[]'::jsonb;
begin
  perform set_config('app.usuario', 'claude: carga da Central', true);
  perform set_config('app.origem', 'carga', true);
  insert into banco_central.cargas (tipo, abas, observacao)
  values ('carga_central', array(select jsonb_array_elements_text(p->'abas_lidas')),
          p_observacao)
  returning id into v_carga;
  perform set_config('app.carga_id', v_carga::text, true);

  for e in select * from jsonb_array_elements(p->'estrategias') loop
    insert into banco_central.estrategias (codigo, nome, situacao, aba_central, lista_id, inicio, usa_sequencia_hubspot, link_sequencia_hubspot, fonte, fonte_ref, carga_id)
    values (e->>'codigo', e->>'nome', e->>'situacao', e->>'aba_central',
            (select id from banco_central.listas where codigo = e->>'lista'),
            (e->>'inicio')::date, (e->>'usa_hs')::boolean, e->>'link_hs', 'central', 'Estratégias: ' || (e->>'nome'), v_carga);
  end loop;

  for a in select * from jsonb_array_elements(p->'abas') loop
    select id into v_est from banco_central.estrategias where codigo = a->>'estrategia';
    -- cadências (uma por nome usado na aba)
    for c in select distinct x from (
        select jsonb_array_elements(a->'inscricoes')->'cadencia' x union select jsonb_array_elements(a->'copies')->'cadencia'
        union select a->'cadencia_padrao') s loop
      insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao, fonte, fonte_ref, carga_id)
      select v_est, 'principal' || case when c #>> '{}' = a->>'cadencia_padrao' then '' else '_' || md5(c #>> '{}') end,
             c #>> '{}', e2.situacao, 'central', e2.aba_central, v_carga
      from banco_central.estrategias e2 where e2.id = v_est;
    end loop;

    for c in select * from jsonb_array_elements(a->'copies') loop
      insert into banco_central.copies (cadencia_id, toque_n, variacao, canal, assunto, texto, aprovacao, fonte, fonte_ref, carga_id)
      values ((select id from banco_central.cadencias where estrategia_id = v_est and nome = c->>'cadencia'),
              (c->>'toque_n')::smallint, c->>'variacao', c->>'canal',
              nullif(substring(c->>'texto' from '(?i)assunto:\s*([^\n]+)'), ''), c->>'texto', c->>'aprovacao', 'central', c->>'ref', v_carga);
    end loop;

    for i in select * from jsonb_array_elements(a->'inscricoes') loop
      select id into v_cad from banco_central.cadencias where estrategia_id = v_est and nome = i->>'cadencia';
      v_pes := null; v_emp := null; v_chave := null;
      if i->>'slug' is not null then
        v_chave := 'linkedin:' || banco_central.slug_pct(i->>'slug');
        select id, empresa_id into v_pes, v_emp from banco_central.pessoas where chave = v_chave;
        if v_pes is not null then n_pes_casadas := n_pes_casadas + 1; end if;
      end if;
      if v_emp is null and i->>'empresa' is not null then
        select min(id) into v_emp from banco_central.empresas where lower(nome) = lower(i->>'empresa')
        having count(*) = 1;
      end if;
      if v_pes is null and i->>'slug' is not null then
        insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, fontes)
        values (v_chave, i->>'nome', i->>'cargo', v_emp, i->>'linkedin_url', array['central'])
        returning id into v_pes;
        n_pes_criadas := n_pes_criadas + 1;
      end if;
      if v_emp is null then div := div || jsonb_build_object('tipo','empresa_sem_casamento','ref',i->>'ref','empresa',i->>'empresa'); end if;
      if v_pes is null then div := div || jsonb_build_object('tipo','pessoa_sem_linkedin','ref',i->>'ref'); end if;

      insert into banco_central.inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, andamento, gerou_reuniao, conexao_em, conexao_linkedin, entrou_em, fonte, fonte_ref, carga_id)
      values (v_cad, v_pes, v_emp,
              coalesce(v_chave, 'nome:' || lower(i->>'nome') || '|' || lower(coalesce(i->>'empresa',''))),
              i->>'andamento', i->>'gerou_reuniao', (i->>'conexao_em')::date, i->>'conexao_linkedin',
              (select min((x->>'enviado_em')::date) from jsonb_array_elements(i->'toques') x),
              'central', i->>'ref', v_carga)
      returning id into v_ins;

      for t in select * from jsonb_array_elements(i->'toques') loop
        select id into v_copy from banco_central.copies
         where cadencia_id = v_cad and toque_n = (t->>'toque_n')::smallint and excluido_em is null
           and coalesce(t->>'nome','') ~* 'padr' order by id limit 1;
        insert into banco_central.toques (inscricao_id, toque_n, nome, canal, copy_id, texto, aprovacao, envio, enviado_em, fonte, fonte_ref, carga_id)
        values (v_ins, (t->>'toque_n')::smallint, t->>'nome', t->>'canal', v_copy, t->>'texto', t->>'aprovacao', t->>'envio',
                (t->>'enviado_em')::date::timestamp at time zone 'America/Sao_Paulo', 'central', t->>'ref', v_carga)
        returning id into v_toq;
        if jsonb_typeof(t->'resposta') = 'object' then
          insert into banco_central.respostas (inscricao_id, toque_id, recebida_em, canal, tipo, resumo, analise, interesse, fonte, fonte_ref, carga_id)
          values (v_ins, v_toq, (t#>>'{resposta,data}')::date::timestamp at time zone 'America/Sao_Paulo', t->>'canal', 'humana',
                  t#>>'{resposta,texto}', t#>>'{resposta,analise}', t#>>'{resposta,interesse}', 'central', t->>'ref', v_carga);
          if (t#>>'{resposta,data}')::date < (t->>'enviado_em')::date then
            div := div || jsonb_build_object('tipo','resposta_antes_do_envio','ref',t->>'ref','resposta',t#>>'{resposta,data}','envio',t->>'enviado_em');
          end if;
        end if;
      end loop;
    end loop;
  end loop;

  update banco_central.cargas set terminada_em = now(),
    situacao = case when jsonb_array_length(div) > 0 then 'com_divergencia' else 'ok' end,
    resumo = jsonb_build_object('pessoas_casadas', n_pes_casadas, 'pessoas_criadas', n_pes_criadas, 'divergencias', div,
                                'estrategias_na_aba', (select jsonb_agg(jsonb_build_object('codigo', x->>'codigo', 'ref', x->'ref')) from jsonb_array_elements(p->'estrategias') x))
  where id = v_carga;
  return (select jsonb_build_object('carga_id', id, 'situacao', situacao) || (resumo - 'estrategias_na_aba') from banco_central.cargas where id = v_carga);
end $fn$;
comment on function banco_central.carga_central_inicial(jsonb, text) is 'Primeira carga de estratégias da Central de Controle no repositório do outbound (24/11/2026). A cópia diária usa outra função, com atualização.';
revoke all on function banco_central.carga_central_inicial(jsonb, text) from public, anon, authenticated;
