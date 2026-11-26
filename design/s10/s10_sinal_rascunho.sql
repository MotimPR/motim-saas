-- S10: a parte confirmada vira sinal (MOT-288). Nome no Supabase: s10_sinal.
-- Depende da s10_revisao_e_limites (usa a s10_fecha_revisao).
--
-- O que faz:
--   1. s10_tipos_rodada: pontos, ação, família e janela de cada tipo, espelho
--      da aba Tipos de rodada da planilha do motor. Os pontos são hipótese até
--      a revisão do CEO; a planilha é a fonte e a rotina diária atualiza a tabela.
--   2. s10_registra_sinal(parte, por): a parte com decisão ICP ou acompanhar
--      vira uma linha em sinais, com as matérias da operação em sinal_evidencias.
--   3. s10_corrige_tipo(parte, tipo, por): o growth corrige o tipo de uma
--      operação pela parte (por exemplo, a máquina disse semente e é série A).
--      Os sinais de todas as partes da operação são descartados e excluídos, a
--      revisão é fechada com o tipo certo e todas as partes voltam para a
--      qualificação, sem decisão. Recusa se alguma parte tem sinal enviado.
--   4. s10_fecha_revisao refeita: confere o tipo contra s10_tipos_rodada e,
--      quando a pessoa troca o tipo, a origem deixa de ser 'dito' e passa a
--      'inferido' (o texto não diz o tipo novo).
--
-- Decisões do growth usadas aqui (25 e 26/11/2026): só operação dentro da
-- janela vira sinal; abertura de capital entra na fila (abordar); dívida fica
-- registrada; anjo, pré-semente e semente ficam em acompanhar; corporate sem
-- parceria anunciada fica em acompanhar; participação minoritária sem controle
-- é corporate (a regra já faz isso); a decisão acompanhar vale 5 pontos.

-- 1. Tipos de rodada -------------------------------------------------------------

create table banco_central.s10_tipos_rodada (
  subtipo text not null,
  familia text not null,
  pontos smallint not null,
  acao text not null,
  janela_dias smallint not null,
  selo text default 'hipótese' not null,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone,
  atualizado_por text,
  constraint s10_tipos_rodada_pkey primary key (subtipo),
  constraint s10_tipos_rodada_subtipo_check check (subtipo = any (array['anjo', 'pre_semente', 'semente', 'serie_a',
    'serie_b', 'serie_c_mais', 'crescimento', 'private_equity', 'corporate', 'divida', 'abertura_capital',
    'ma_aquisicao', 'ma_fusao'])),
  constraint s10_tipos_rodada_familia_check check (familia = any (array['investimento', 'divida', 'oferta', 'ma'])),
  constraint s10_tipos_rodada_pontos_check check (pontos between 0 and 100),
  constraint s10_tipos_rodada_acao_check check (acao = any (array['abordar', 'abordar_se_parceria', 'acompanhar', 'registrar'])),
  constraint s10_tipos_rodada_janela_check check (janela_dias between 1 and 365),
  constraint s10_tipos_rodada_selo_check check (selo = any (array['hipótese', 'medido', 'decisão']))
);

-- Valores da aba Tipos de rodada em 26/11/2026, com a abertura de capital em
-- abordar (decisão do growth de 25/11, posterior à aba).
insert into banco_central.s10_tipos_rodada (subtipo, familia, pontos, acao, janela_dias) values
  ('anjo', 'investimento', 5, 'acompanhar', 30),
  ('pre_semente', 'investimento', 5, 'acompanhar', 30),
  ('semente', 'investimento', 5, 'acompanhar', 30),
  ('serie_a', 'investimento', 20, 'abordar', 30),
  ('serie_b', 'investimento', 20, 'abordar', 30),
  ('serie_c_mais', 'investimento', 15, 'abordar', 30),
  ('crescimento', 'investimento', 15, 'abordar', 30),
  ('private_equity', 'investimento', 15, 'abordar', 30),
  ('corporate', 'investimento', 10, 'abordar_se_parceria', 30),
  ('divida', 'divida', 5, 'registrar', 30),
  ('abertura_capital', 'oferta', 10, 'abordar', 30),
  ('ma_aquisicao', 'ma', 15, 'abordar', 60),
  ('ma_fusao', 'ma', 15, 'abordar', 60);

comment on table banco_central.s10_tipos_rodada is 'S10: pontos, ação, família e janela de cada tipo de operação. Espelho da aba Tipos de rodada da planilha do motor, que é a fonte. Pontos e ações são hipótese até a revisão do CEO.';

-- 1b. Fechar a revisão, refeita ---------------------------------------------------
-- Revisão da s10_sinal (26/11/2026): a versão da s10_revisao_e_limites trocava o
-- subtipo sem mexer na origem, e um tipo corrigido por pessoa numa operação em
-- que o texto dizia outro tipo seguia como 'dito'. Agora, quando o tipo muda, a
-- origem passa a 'inferido' (sem inferido_por: quem decidiu foi a pessoa) e o
-- tipo_dito fica como registro do que o texto dizia. O tipo é conferido contra
-- s10_tipos_rodada, com mensagem própria. revisao_motivo continua intocado.
create or replace function banco_central.s10_fecha_revisao(p_operacao_id bigint, p_por text, p_subtipo text default null)
    returns void language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_atual text;
    v_subtipo text;
begin
    if coalesce(p_por, '') = '' then
        raise exception 's10_fecha_revisao: falta quem reviu';
    end if;
    if nullif(p_subtipo, '') is not null and not exists (select 1 from s10_tipos_rodada where subtipo = p_subtipo) then
        raise exception 's10_fecha_revisao: tipo inválido: %', p_subtipo;
    end if;
    select subtipo into v_atual from s10_operacoes where id = p_operacao_id and excluido_em is null;
    if not found then
        raise exception 's10_fecha_revisao: operação % não encontrada', p_operacao_id;
    end if;
    v_subtipo := coalesce(nullif(p_subtipo, ''), v_atual);
    if v_subtipo is null then
        raise exception 's10_fecha_revisao: a operação % está sem tipo; informe o tipo ou exclua a operação', p_operacao_id;
    end if;
    perform set_config('app.usuario', p_por, true);
    if v_subtipo is distinct from v_atual then
        update s10_operacoes
           set revisao = 'feita', subtipo = v_subtipo, classificacao_origem = 'inferido', inferido_por = null
         where id = p_operacao_id;
    else
        update s10_operacoes set revisao = 'feita' where id = p_operacao_id and revisao is distinct from 'feita';
    end if;
end;
$$;

-- 2. A parte vira sinal ----------------------------------------------------------

create function banco_central.s10_registra_sinal(p_parte_id bigint, p_por text)
    returns bigint language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_parte record;
    v_op record;
    v_tipo record;
    v_mat record;
    v_sit text;
    v_origem text;
    v_chave text;
    v_id bigint;
    v_existente record;
    v_contraparte text;
begin
    if coalesce(p_por, '') = '' then
        raise exception 's10_registra_sinal: falta quem registrou';
    end if;
    perform set_config('app.usuario', p_por, true);
    select * into v_parte from s10_operacao_partes where id = p_parte_id and excluido_em is null for update;
    if not found then
        raise exception 's10_registra_sinal: parte % não encontrada', p_parte_id;
    end if;
    -- Já virou sinal (e o sinal segue vivo): devolve o mesmo, sem gravar nada.
    if v_parte.sinal_id is not null and exists (select 1 from sinais s where s.id = v_parte.sinal_id
                                                and s.excluido_em is null and s.situacao <> 'descartado') then
        return v_parte.sinal_id;
    end if;
    if v_parte.icp_decisao is null or v_parte.icp_decisao not in ('ICP', 'acompanhar') then
        raise exception 's10_registra_sinal: a parte % não tem decisão ICP nem acompanhar', p_parte_id;
    end if;
    if v_parte.empresa_id is null then
        raise exception 's10_registra_sinal: a parte % não tem empresa confirmada no banco; confirme com s10_confirma_empresa', p_parte_id;
    end if;
    select * into v_op from s10_operacoes where id = v_parte.operacao_id;
    if v_op.excluido_em is not null then
        raise exception 's10_registra_sinal: a operação % foi excluída', v_op.id;
    end if;
    if v_op.revisao in ('pendente', 'reaberta') then
        raise exception 's10_registra_sinal: a operação % tem revisão aberta; feche com s10_fecha_revisao', v_op.id;
    end if;
    if v_op.subtipo is null then
        raise exception 's10_registra_sinal: a operação % está sem tipo; feche a revisão com o tipo', v_op.id;
    end if;
    select * into v_tipo from s10_tipos_rodada where subtipo = v_op.subtipo;
    if not found then
        raise exception 's10_registra_sinal: tipo % sem linha em s10_tipos_rodada', v_op.subtipo;
    end if;
    if v_op.data_primeira_materia + v_tipo.janela_dias < current_date then
        raise exception 's10_registra_sinal: a operação % saiu da janela de % dias; não vira sinal', v_op.id, v_tipo.janela_dias;
    end if;
    -- A matéria mais antiga é a evidência principal.
    select * into v_mat from s10_materias
     where operacao_id = v_op.id and excluido_em is null
     order by publicado_em nulls last, id limit 1;
    if not found then
        raise exception 's10_registra_sinal: a operação % não tem matéria; sem prova, não é sinal', v_op.id;
    end if;

    v_sit := case
        when v_parte.icp_decisao = 'acompanhar' then 'acompanhar'
        when v_tipo.acao = 'abordar' then 'novo'
        when v_tipo.acao = 'abordar_se_parceria' then case when v_op.parceria_anunciada then 'novo' else 'acompanhar' end
        when v_tipo.acao = 'acompanhar' then 'acompanhar'
        else 'registrado' end;
    -- O tipo que uma pessoa confirmou sem o texto dizer conta como inferido.
    v_origem := case when v_op.classificacao_origem = 'dito' then 'dito' else 'inferido' end;
    v_chave := 'S10|' || v_parte.empresa_id || '|' || v_tipo.familia || '|' || to_char(v_op.data_primeira_materia, 'YYYY-MM');
    select string_agg(p.nome, '; ' order by p.id) into v_contraparte
      from s10_operacao_partes p where p.operacao_id = v_op.id and p.id <> v_parte.id and p.excluido_em is null;

    insert into sinais (empresa_id, tipo, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca,
                        evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup)
    values (v_parte.empresa_id, 'rodada_ou_ma', v_op.data_primeira_materia, v_mat.fonte, 'S10', v_op.subtipo, v_origem,
            v_op.confianca, v_mat.url, coalesce(nullif(btrim(v_mat.trecho), ''), v_mat.titulo),
            jsonb_strip_nulls(jsonb_build_object(
                'operacao_id', v_op.id, 'parte_id', v_parte.id, 'papel_na_operacao', v_parte.papel,
                'valor', v_op.valor, 'moeda', v_op.moeda, 'valor_brl', v_op.valor_brl,
                'valor_divergente', v_op.valor_divergente, 'investidores', to_jsonb(v_op.investidores),
                'investidor_lider', v_op.investidor_lider, 'contraparte', v_contraparte,
                'tipo_dito', v_op.tipo_dito, 'inferido_por', v_op.inferido_por, 'data_fato', v_op.data_fato,
                'extensao', v_op.extensao, 'parceria_anunciada', v_op.parceria_anunciada,
                'encerramento_oferta', v_op.encerramento_oferta,
                'tipo_confirmado_por_pessoa', v_op.revisao = 'feita' and v_op.classificacao_origem <> 'dito')),
            case when v_parte.icp_decisao = 'acompanhar' then 5 else v_tipo.pontos end,
            v_op.data_primeira_materia + v_tipo.janela_dias, v_sit, v_chave)
    on conflict (chave_dedup) where excluido_em is null do nothing
    returning id into v_id;

    if v_id is null then
        -- A mesma empresa já tem um sinal desta família neste mês (outra parte
        -- ou outra operação que caiu na mesma chave): liga a parte a ele.
        select id, situacao into v_existente from sinais where chave_dedup = v_chave and excluido_em is null;
        if v_existente.situacao = 'descartado' then
            raise exception 's10_registra_sinal: já existe o sinal % descartado com a mesma chave', v_existente.id;
        end if;
        v_id := v_existente.id;
    end if;

    insert into sinal_evidencias (sinal_id, fonte, url, trecho, data_lida, fonte_da_data)
    select v_id, m.fonte, m.url, coalesce(nullif(btrim(m.trecho), ''), m.titulo), m.publicado_em, m.publicado_em_origem
      from s10_materias m
     where m.operacao_id = v_op.id and m.excluido_em is null and banco_central.sinal_fonte_valida(m.fonte)
    on conflict (sinal_id, fonte, coalesce(url, '')) where excluido_em is null do nothing;

    update s10_operacao_partes set sinal_id = v_id where id = v_parte.id and sinal_id is distinct from v_id;
    return v_id;
end;
$$;

comment on function banco_central.s10_registra_sinal(bigint, text) is 'S10: a parte com decisão ICP ou acompanhar vira sinal, com as matérias da operação como evidências. Recusa parte sem empresa confirmada, operação com revisão aberta, sem tipo, sem matéria ou fora da janela. Roda de novo sem duplicar.';

-- 3. Correção de tipo --------------------------------------------------------------

create function banco_central.s10_corrige_tipo(p_parte_id bigint, p_subtipo text, p_por text)
    returns void language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_operacao bigint;
    v_enviado bigint;
    r record;
begin
    if coalesce(p_por, '') = '' then
        raise exception 's10_corrige_tipo: falta quem corrigiu';
    end if;
    if not exists (select 1 from s10_tipos_rodada where subtipo = p_subtipo) then
        raise exception 's10_corrige_tipo: tipo inválido: %', p_subtipo;
    end if;
    perform set_config('app.usuario', p_por, true);
    select operacao_id into v_operacao from s10_operacao_partes where id = p_parte_id and excluido_em is null;
    if not found then
        raise exception 's10_corrige_tipo: parte % não encontrada', p_parte_id;
    end if;
    -- O tipo é da operação: vale para todas as partes. Com um sinal já enviado
    -- em qualquer parte, a correção é recusada.
    perform 1 from s10_operacao_partes where operacao_id = v_operacao and excluido_em is null for update;
    select s.id into v_enviado
      from s10_operacao_partes p join sinais s on s.id = p.sinal_id
     where p.operacao_id = v_operacao and p.excluido_em is null and s.excluido_em is null and s.situacao = 'enviado'
     limit 1;
    if v_enviado is not null then
        raise exception 's10_corrige_tipo: o sinal % de uma parte da operação já foi enviado; não dá para corrigir o tipo', v_enviado;
    end if;
    for r in select distinct s.id, s.situacao
               from s10_operacao_partes p join sinais s on s.id = p.sinal_id
              where p.operacao_id = v_operacao and p.excluido_em is null and s.excluido_em is null loop
        if r.situacao <> 'descartado' then
            perform sinal_descarta(r.id, 'tipo corrigido para ' || p_subtipo, p_por);
        end if;
        -- Excluído (marcação) para liberar a chave: o sinal novo nasce depois da nova decisão.
        perform set_config('app.motivo_exclusao', 'tipo corrigido para ' || p_subtipo, true);
        delete from sinais where id = r.id;
        perform set_config('app.motivo_exclusao', '', true);
    end loop;
    perform s10_fecha_revisao(v_operacao, p_por, p_subtipo);
    update s10_operacao_partes
       set icp_decisao = null, icp_decisao_por = null, icp_decisao_em = null, sinal_id = null
     where operacao_id = v_operacao and excluido_em is null
       and (icp_decisao, sinal_id) is distinct from (null::text, null::bigint);
end;
$$;

comment on function banco_central.s10_corrige_tipo(bigint, text, text) is 'S10: corrige o tipo de uma operação pela parte. Descarta e exclui os sinais de todas as partes da operação, fecha a revisão com o tipo certo (a origem passa a inferido) e devolve todas as partes à qualificação, sem decisão. Recusa se alguma parte tem sinal enviado.';

-- 4. Segurança e rastro -------------------------------------------------------------

alter table banco_central.s10_tipos_rodada enable row level security;
alter table banco_central.s10_tipos_rodada force row level security;
revoke all on banco_central.s10_tipos_rodada from public, anon, authenticated, service_role;
revoke all on function banco_central.s10_registra_sinal(bigint, text), banco_central.s10_corrige_tipo(bigint, text, text),
    banco_central.s10_fecha_revisao(bigint, text, text)
    from public, anon, authenticated, service_role;

create trigger c_carimbo before update on banco_central.s10_tipos_rodada
    for each row execute function banco_central.fn_carimbo();
select banco_central.ligar_auditoria('s10_tipos_rodada');
