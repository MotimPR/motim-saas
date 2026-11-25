-- Repositório de dados, parte 6: cópia diária da Central de Controle (decisões do growth em 24/11/2026).
-- A planilha manda as abas por um Apps Script às 6h30 de dia útil para a Edge Function copia-central, que monta
-- o mesmo payload das cargas iniciais e chama banco_central.carga_central_diaria. A função:
--   - guarda a foto de cada aba em central_fotos quando ela mudou desde a última (90 dias, decisão 7); o estado
--     de um dia passado é a foto mais recente até aquele dia;
--   - acrescenta o que é novo e atualiza só o que mudou (estratégias, cadências, copies, inscrições, toques e
--     respostas), com a auditoria marcando a carga;
--   - não apaga nada: o que sumiu da aba aparece no resumo para alguém conferir;
--   - não mexe em estratégia ou cadência fechada (trava do repositório): a mudança vira divergência no resumo;
--   - anota como aviso a mudança em toque enviado há mais de p_prazo_aviso dias (decisão 2: 7 dias até o CEO
--     decidir) e qualquer mudança em estratégia encerrada; a rotina diária das cadências lê os avisos e posta
--     no #revenue-qualificador (decisão 3).
-- As chaves das rotinas que chamam funções do banco ficam em chaves_rotina, só com o sha256.

create table if not exists banco_central.chaves_rotina (
  nome text primary key,
  token_sha256 text not null check (token_sha256 ~ '^[0-9a-f]{64}$'),
  ativa boolean not null default true,
  criada_em timestamptz not null default now(),
  ultimo_uso timestamptz,
  observacao text
);
comment on table banco_central.chaves_rotina is 'Código de cada rotina que chama o banco por Edge Function (por exemplo, a cópia diária da Central pelo Apps Script). Só o sha256; desligar = ativa false.';
alter table banco_central.chaves_rotina enable row level security;
alter table banco_central.chaves_rotina force row level security;
revoke all on banco_central.chaves_rotina from public, anon, authenticated, service_role;

create or replace function banco_central.empresa_da_aba(p_nome text, p_pessoa_empresa bigint)
returns bigint language plpgsql set search_path = banco_central, pg_catalog as $$
-- A empresa da inscrição é a da aba: a da pessoa se o nome bate, senão a de nome normalizado único,
-- senão uma nova com chave fraca por nome.
declare v bigint; n text;
begin
  if p_nome is null or btrim(p_nome) = '' then return p_pessoa_empresa; end if;
  n := regexp_replace(translate(lower(p_nome), 'áàâãäéèêëíìîïóòôõöúùûüçñ’''', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9]+', '', 'g');
  if p_pessoa_empresa is not null and exists (select 1 from empresas e where e.id = p_pessoa_empresa
       and regexp_replace(translate(lower(e.nome), 'áàâãäéèêëíìîïóòôõöúùûüçñ’''', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9]+', '', 'g') = n) then
    return p_pessoa_empresa;
  end if;
  select min(e.id) into v from empresas e
   where regexp_replace(translate(lower(e.nome), 'áàâãäéèêëíìîïóòôõöúùûüçñ’''', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9]+', '', 'g') = n
  having count(*) = 1;
  if v is not null then return v; end if;
  insert into empresas (chave, chave_fraca, nome, observacoes)
  values ('nome:' || lower(btrim(p_nome)), true, btrim(p_nome), 'Criada pela cópia diária da Central (contato de cadência sem a empresa no banco).')
  on conflict (chave) do update set atualizado_em = now()
  returning id into v;
  return v;
end $$;
revoke all on function banco_central.empresa_da_aba(text, bigint) from public, anon, authenticated, service_role;

create or replace function banco_central.carga_central_diaria(p jsonb, p_observacao text default null, p_prazo_aviso integer default 7)
returns jsonb language plpgsql set search_path = banco_central, pg_catalog as $$
declare
  v_carga bigint; v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  e jsonb; a jsonb; c jsonb; i jsonb; t jsonb; f jsonb;
  v_est bigint; v_est_sit text; v_est_fechada boolean; v_cad bigint; v_cad_fechada boolean;
  v_pes bigint; v_pes_emp bigint; v_emp bigint; v_ins bigint; v_toq bigint; v_copy bigint; v_resp bigint;
  v_chave text; v_tipo text; v_int text;
  ve banco_central.estrategias%rowtype; vc banco_central.copies%rowtype; vi banco_central.inscricoes%rowtype;
  vt banco_central.toques%rowtype; vr banco_central.respostas%rowtype;
  n jsonb := '{}'::jsonb; div jsonb := '[]'::jsonb; avisos jsonb := '[]'::jsonb;
  chaves_vistas text[];
begin
  perform set_config('app.usuario', 'cópia diária da Central', true);
  perform set_config('app.origem', 'copia_diaria', true);
  insert into cargas (tipo, abas, observacao)
  values ('copia_diaria', array(select jsonb_array_elements_text(p->'abas_lidas')), p_observacao)
  returning id into v_carga;
  perform set_config('app.carga_id', v_carga::text, true);

  -- foto do dia
  for f in select * from jsonb_array_elements(coalesce(p->'fotos', '[]'::jsonb)) loop
    -- só guarda quando a aba mudou desde a última foto; um dia passado é a foto mais recente até ele
    continue when exists (select 1 from central_fotos cf where cf.aba = f->>'aba' and cf.data < v_hoje
                            and cf.assinatura = md5((f->'conteudo')::text)
                            and cf.data = (select max(cf2.data) from central_fotos cf2 where cf2.aba = f->>'aba' and cf2.data < v_hoje));
    insert into central_fotos (data, aba, conteudo, assinatura, linhas, carga_id)
    values (v_hoje, f->>'aba', f->'conteudo', md5((f->'conteudo')::text), (f->>'linhas')::int, v_carga)
    on conflict (data, aba) do update set conteudo = excluded.conteudo, assinatura = excluded.assinatura,
      linhas = excluded.linhas, carga_id = excluded.carga_id;
    n := jsonb_set(n, '{fotos}', to_jsonb(coalesce((n->>'fotos')::int, 0) + 1));
  end loop;

  -- estratégias
  for e in select * from jsonb_array_elements(coalesce(p->'estrategias', '[]'::jsonb)) loop
    select * into ve from estrategias where codigo = e->>'codigo' and excluido_em is null;
    if not found then
      insert into estrategias (codigo, nome, situacao, aba_central, lista_id, inicio, usa_sequencia_hubspot, link_sequencia_hubspot, fonte, fonte_ref, carga_id)
      values (e->>'codigo', e->>'nome', e->>'situacao', e->>'aba_central', (select id from listas where codigo = e->>'lista'),
              (e->>'inicio')::date, (e->>'usa_hs')::boolean, e->>'link_hs', 'central', 'Estratégias: ' || (e->>'nome'), v_carga);
      n := jsonb_set(n, '{estrategias_novas}', to_jsonb(coalesce((n->>'estrategias_novas')::int, 0) + 1));
    elsif ve.nome is distinct from e->>'nome' or ve.situacao is distinct from e->>'situacao'
       or ve.inicio is distinct from (e->>'inicio')::date or ve.usa_sequencia_hubspot is distinct from (e->>'usa_hs')::boolean
       or ve.link_sequencia_hubspot is distinct from e->>'link_hs' then
      if ve.fechada_em is not null then
        div := div || jsonb_build_object('tipo', 'estrategia_fechada_mudou_na_aba', 'codigo', ve.codigo);
      else
        update estrategias set nome = e->>'nome', situacao = e->>'situacao', inicio = (e->>'inicio')::date,
          usa_sequencia_hubspot = (e->>'usa_hs')::boolean, link_sequencia_hubspot = e->>'link_hs', carga_id = v_carga
        where id = ve.id;
        n := jsonb_set(n, '{estrategias_alteradas}', to_jsonb(coalesce((n->>'estrategias_alteradas')::int, 0) + 1));
      end if;
    end if;
  end loop;

  -- abas de cadência
  for a in select * from jsonb_array_elements(coalesce(p->'abas', '[]'::jsonb)) loop
    select id, situacao, fechada_em is not null into v_est, v_est_sit, v_est_fechada
      from estrategias where codigo = a->>'estrategia' and excluido_em is null;
    if v_est is null then
      div := div || jsonb_build_object('tipo', 'aba_sem_estrategia', 'estrategia', a->>'estrategia'); continue;
    end if;
    chaves_vistas := '{}';

    -- cadências que a aba usa
    for c in select distinct x from (
        select jsonb_array_elements(a->'inscricoes')->'cadencia' x union select jsonb_array_elements(a->'copies')->'cadencia'
        union select a->'cadencia_padrao') s loop
      if not exists (select 1 from cadencias where estrategia_id = v_est and nome = c #>> '{}' and excluido_em is null) then
        if v_est_fechada then
          div := div || jsonb_build_object('tipo', 'cadencia_nova_em_estrategia_fechada', 'estrategia', a->>'estrategia');
        else
          insert into cadencias (estrategia_id, codigo, nome, situacao, fonte, fonte_ref, carga_id)
          values (v_est, case when c #>> '{}' = a->>'cadencia_padrao' then 'principal' else 'principal_' || md5(c #>> '{}') end,
                  c #>> '{}', v_est_sit, 'central', (select aba_central from estrategias where id = v_est), v_carga)
          on conflict (estrategia_id, codigo) do nothing;
          n := jsonb_set(n, '{cadencias_novas}', to_jsonb(coalesce((n->>'cadencias_novas')::int, 0) + 1));
        end if;
      end if;
    end loop;

    -- copies dos modelos
    for c in select * from jsonb_array_elements(a->'copies') loop
      select id, cadencia_fechada(id) into v_cad, v_cad_fechada from cadencias where estrategia_id = v_est and nome = c->>'cadencia' and excluido_em is null;
      if v_cad is null then continue; end if;
      select * into vc from copies where cadencia_id = v_cad and toque_n = (c->>'toque_n')::smallint and variacao is not distinct from c->>'variacao' and excluido_em is null order by id limit 1;
      if not found then
        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'copy_nova_em_cadencia_fechada', 'ref', c->>'ref'); continue; end if;
        insert into copies (cadencia_id, toque_n, variacao, canal, assunto, texto, aprovacao, fonte, fonte_ref, carga_id)
        values (v_cad, (c->>'toque_n')::smallint, c->>'variacao', c->>'canal',
                nullif(substring(c->>'texto' from '(?i)assunto:\s*([^\n]+)'), ''), c->>'texto', c->>'aprovacao', 'central', c->>'ref', v_carga);
        n := jsonb_set(n, '{copies_novas}', to_jsonb(coalesce((n->>'copies_novas')::int, 0) + 1));
      elsif vc.texto is distinct from c->>'texto' or vc.canal is distinct from c->>'canal' or vc.aprovacao is distinct from c->>'aprovacao' then
        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'copy_mudou_em_cadencia_fechada', 'ref', c->>'ref'); continue; end if;
        update copies set texto = c->>'texto', canal = c->>'canal', aprovacao = c->>'aprovacao',
          assunto = nullif(substring(c->>'texto' from '(?i)assunto:\s*([^\n]+)'), ''), fonte_ref = c->>'ref', carga_id = v_carga
        where id = vc.id;
        n := jsonb_set(n, '{copies_alteradas}', to_jsonb(coalesce((n->>'copies_alteradas')::int, 0) + 1));
      end if;
    end loop;

    -- contatos
    for i in select * from jsonb_array_elements(a->'inscricoes') loop
      select id, cadencia_fechada(id) into v_cad, v_cad_fechada from cadencias where estrategia_id = v_est and nome = i->>'cadencia' and excluido_em is null;
      if v_cad is null then continue; end if;
      v_chave := case when i->>'slug' is not null then 'linkedin:' || slug_pct(i->>'slug')
                      else 'nome:' || lower(i->>'nome') || '|' || lower(coalesce(i->>'empresa', '')) end;
      chaves_vistas := chaves_vistas || (v_cad::text || '|' || v_chave);
      select * into vi from inscricoes where cadencia_id = v_cad and chave_contato = v_chave and excluido_em is null;
      if not found then
        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'contato_novo_em_cadencia_fechada', 'ref', i->>'ref'); continue; end if;
        v_pes := null; v_pes_emp := null;
        if i->>'slug' is not null then
          select id, empresa_id into v_pes, v_pes_emp from pessoas where chave = v_chave;
          if v_pes is null then
            v_emp := empresa_da_aba(i->>'empresa', null);
            insert into pessoas (chave, nome, cargo, empresa_id, linkedin_url, fontes)
            values (v_chave, i->>'nome', i->>'cargo', v_emp, i->>'linkedin_url', array['central'])
            returning id into v_pes;
            n := jsonb_set(n, '{pessoas_criadas}', to_jsonb(coalesce((n->>'pessoas_criadas')::int, 0) + 1));
          end if;
        end if;
        v_emp := empresa_da_aba(i->>'empresa', v_pes_emp);
        insert into inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, andamento, gerou_reuniao, conexao_em, conexao_linkedin, entrou_em, fonte, fonte_ref, carga_id)
        values (v_cad, v_pes, v_emp, v_chave, i->>'andamento', i->>'gerou_reuniao', (i->>'conexao_em')::date, i->>'conexao_linkedin',
                (select min((x->>'enviado_em')::date) from jsonb_array_elements(i->'toques') x), 'central', i->>'ref', v_carga)
        returning * into vi;
        n := jsonb_set(n, '{inscricoes_novas}', to_jsonb(coalesce((n->>'inscricoes_novas')::int, 0) + 1));
      elsif vi.andamento is distinct from i->>'andamento' or vi.gerou_reuniao is distinct from i->>'gerou_reuniao'
         or vi.conexao_em is distinct from (i->>'conexao_em')::date or vi.conexao_linkedin is distinct from i->>'conexao_linkedin' then
        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'contato_mudou_em_cadencia_fechada', 'ref', i->>'ref'); continue; end if;
        update inscricoes set andamento = i->>'andamento', gerou_reuniao = i->>'gerou_reuniao', conexao_em = (i->>'conexao_em')::date,
          conexao_linkedin = i->>'conexao_linkedin', fonte_ref = i->>'ref', carga_id = v_carga
        where id = vi.id;
        n := jsonb_set(n, '{inscricoes_alteradas}', to_jsonb(coalesce((n->>'inscricoes_alteradas')::int, 0) + 1));
      end if;
      v_ins := vi.id;

      for t in select * from jsonb_array_elements(i->'toques') loop
        select * into vt from toques where inscricao_id = v_ins and toque_n = (t->>'toque_n')::smallint and excluido_em is null;
        if not found then
          if v_cad_fechada then div := div || jsonb_build_object('tipo', 'toque_novo_em_cadencia_fechada', 'ref', t->>'ref'); continue; end if;
          select id into v_copy from copies where cadencia_id = v_cad and toque_n = (t->>'toque_n')::smallint and excluido_em is null
             and coalesce(t->>'nome', '') ~* 'padr' order by id limit 1;
          insert into toques (inscricao_id, toque_n, nome, canal, copy_id, texto, aprovacao, envio, enviado_em, fonte, fonte_ref, carga_id)
          values (v_ins, (t->>'toque_n')::smallint, t->>'nome', t->>'canal', v_copy, t->>'texto', t->>'aprovacao', t->>'envio',
                  (t->>'enviado_em')::date::timestamp at time zone 'America/Sao_Paulo', 'central', t->>'ref', v_carga)
          returning * into vt;
          n := jsonb_set(n, '{toques_novos}', to_jsonb(coalesce((n->>'toques_novos')::int, 0) + 1));
        elsif vt.nome is distinct from t->>'nome' or vt.canal is distinct from t->>'canal' or vt.texto is distinct from t->>'texto'
           or vt.aprovacao is distinct from t->>'aprovacao' or vt.envio is distinct from t->>'envio'
           or (vt.enviado_em at time zone 'America/Sao_Paulo')::date is distinct from (t->>'enviado_em')::date then
          if v_cad_fechada then div := div || jsonb_build_object('tipo', 'toque_mudou_em_cadencia_fechada', 'ref', t->>'ref'); continue; end if;
          if vt.envio = 'enviado' and vt.enviado_em < now() - make_interval(days => p_prazo_aviso) then
            avisos := avisos || jsonb_build_object('tipo', 'toque_antigo_alterado', 'ref', t->>'ref', 'estrategia', a->>'estrategia',
              'enviado_em', (vt.enviado_em at time zone 'America/Sao_Paulo')::date);
          elsif v_est_sit = 'encerrada' then
            avisos := avisos || jsonb_build_object('tipo', 'alteracao_em_estrategia_encerrada', 'ref', t->>'ref', 'estrategia', a->>'estrategia');
          end if;
          update toques set nome = t->>'nome', canal = t->>'canal', texto = t->>'texto', aprovacao = t->>'aprovacao', envio = t->>'envio',
            enviado_em = (t->>'enviado_em')::date::timestamp at time zone 'America/Sao_Paulo', fonte_ref = t->>'ref', carga_id = v_carga
          where id = vt.id;
          n := jsonb_set(n, '{toques_alterados}', to_jsonb(coalesce((n->>'toques_alterados')::int, 0) + 1));
        end if;
        v_toq := vt.id;

        if jsonb_typeof(t->'resposta') = 'object' then
          select * into vr from respostas where toque_id = v_toq and fonte = 'central' and excluido_em is null order by id limit 1;
          v_tipo := case when t#>>'{resposta,analise}' ~* '^\s*falha de entrega' then 'falha_entrega'
                         when t#>>'{resposta,analise}' ~* '^\s*resposta autom[aá]tica' then 'automatica' else 'humana' end;
          v_int := case when v_tipo <> 'humana' then null
                        when t#>>'{resposta,analise}' ~* '^\s*(sem interesse|n[aã]o tem interesse|recusou|declinou|n[aã]o h[aá] interesse)' then 'nao'
                        when t#>>'{resposta,analise}' ~* '^\s*(indicou|indica[cç][aã]o)' then 'indicou'
                        when t#>>'{resposta,analise}' ~* '^\s*(interesse|reuni[aã]o (confirmada|agendada|marcada)|aceitou)' then 'interessado'
                        else t#>>'{resposta,interesse}' end;
          if not found then
            insert into respostas (inscricao_id, toque_id, recebida_em, canal, tipo, resumo, analise, interesse, fonte, fonte_ref, carga_id)
            values (v_ins, v_toq, (t#>>'{resposta,data}')::date::timestamp at time zone 'America/Sao_Paulo', t->>'canal', v_tipo,
                    t#>>'{resposta,texto}', t#>>'{resposta,analise}', v_int, 'central', t->>'ref', v_carga);
            n := jsonb_set(n, '{respostas_novas}', to_jsonb(coalesce((n->>'respostas_novas')::int, 0) + 1));
          elsif vr.resumo is distinct from t#>>'{resposta,texto}' or vr.analise is distinct from t#>>'{resposta,analise}'
             or (vr.recebida_em at time zone 'America/Sao_Paulo')::date is distinct from (t#>>'{resposta,data}')::date then
            -- tipo e interesse ajustados à mão ficam; só a análise nova pode reclassificar
            update respostas set resumo = t#>>'{resposta,texto}', analise = t#>>'{resposta,analise}',
              recebida_em = (t#>>'{resposta,data}')::date::timestamp at time zone 'America/Sao_Paulo',
              tipo = case when vr.analise is distinct from t#>>'{resposta,analise}' then v_tipo else vr.tipo end,
              interesse = case when vr.analise is distinct from t#>>'{resposta,analise}' then v_int else vr.interesse end,
              fonte_ref = t->>'ref', carga_id = v_carga
            where id = vr.id;
            n := jsonb_set(n, '{respostas_alteradas}', to_jsonb(coalesce((n->>'respostas_alteradas')::int, 0) + 1));
          end if;
        end if;
      end loop;
    end loop;

    -- o que estava no banco por esta aba e sumiu dela: só aviso, nada é apagado
    div := div || coalesce((select jsonb_agg(jsonb_build_object('tipo', 'sumiu_da_aba', 'ref', ix.fonte_ref))
      from inscricoes ix join cadencias cx on cx.id = ix.cadencia_id
      where cx.estrategia_id = v_est and ix.excluido_em is null and ix.fonte = 'central'
        and not ((ix.cadencia_id::text || '|' || ix.chave_contato) = any (chaves_vistas))), '[]'::jsonb);
  end loop;

  update cargas set terminada_em = now(),
    situacao = case when jsonb_array_length(div) > 0 or jsonb_array_length(avisos) > 0 then 'com_divergencia' else 'ok' end,
    resumo = jsonb_build_object('contagens', n, 'avisos', avisos, 'divergencias', div, 'prazo_aviso_dias', p_prazo_aviso)
  where id = v_carga;
  return jsonb_build_object('carga_id', v_carga, 'contagens', n, 'avisos', jsonb_array_length(avisos), 'divergencias', jsonb_array_length(div));
end $$;
comment on function banco_central.carga_central_diaria(jsonb, text, integer) is 'Cópia diária da Central de Controle: foto do dia de cada aba, acréscimo do que é novo e atualização do que mudou, sem apagar nada e sem mexer em cadência fechada. Avisos (toque enviado há mais de 7 dias alterado, mudança em estratégia encerrada) e divergências ficam no resumo da carga, para a rotina diária das cadências postar.';
revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;

-- a última cópia, para a rotina das 8h ler sem dado pessoal
create or replace view banco_central.v_copia_diaria_ultima with (security_invoker = true) as
select id as carga_id, iniciada_em, terminada_em, situacao, resumo->'contagens' as contagens,
       resumo->'avisos' as avisos, jsonb_array_length(coalesce(resumo->'divergencias', '[]'::jsonb)) as divergencias
from banco_central.cargas where tipo = 'copia_diaria' order by id desc limit 1;
comment on view banco_central.v_copia_diaria_ultima is 'A última cópia diária da Central: situação, contagens e avisos (refs de célula, sem dado pessoal), para a rotina diária das cadências.';
