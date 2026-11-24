-- Migração do S10: camada de captura de investimento e M&A (RASCUNHO para revisão).
--
-- Decisões do Felipe em 24/11/2026 (contrato do motor de sinais, seção 8):
-- captar toda operação anunciada, de qualquer empresa, com a data de cada
-- matéria e 12 meses de histórico, e só depois qualificar a empresa como ICP.
-- Estas tabelas NÃO são tabelas de sinais: a linha só vira sinal, na estrutura
-- da migração base do motor (chat do S01), depois de o ICP ser confirmado.
--
-- Depende da 0001 e do repositório do outbound (repositorio_1_auditoria e
-- repositorio_2_outbound, aplicadas em 24/11/2026): usa a tabela cargas, o
-- carimbo, a auditoria e a exclusão como marcação de lá. Não toca em sinais,
-- pessoas, contatos nem em nenhuma tabela existente. A geração do sinal a
-- partir da parte confirmada entra numa migração seguinte, depois de a base
-- do motor de sinais estar aplicada. Usa também a função comum
-- empresa_decide_icp, da migração s01_carga_e_classificacao, e por isso vem
-- depois das duas migrações do S01. O papel restrito do coletor fica em
-- s10_papel_captura_rascunho.sql, aprovado à parte.
--
-- Nenhum dado de pessoa: investidor pessoa física entra como "investidores-anjo".
-- RLS ligada e forçada e nenhum privilégio para public, anon, authenticated e
-- service_role, como na 0001. Colunas comuns, carimbo, auditoria e exclusão
-- como marcação seguem o repositório. Migração aplicada não se edita.

-- 1. Chave de nome: minúsculas, sem acento e só letras e números. O coletor
-- calcula a mesma chave em Python, e um teste confere as duas.
create function banco_central.s10_nome_chave(p text) returns text
    language sql immutable set search_path = banco_central, pg_temp as $$
    select regexp_replace(
        translate(lower(coalesce(p, '')),
                  'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn'),
        '[^a-z0-9]+', '', 'g')
$$;

-- 2. Operações: uma linha por operação, depois da deduplicação.
create table banco_central.s10_operacoes (
  id bigint generated always as identity not null,
  chave text not null,
  familia text not null,
  subtipo text,
  classificacao_origem text not null,
  inferido_por text,
  confianca text not null,
  tipo_dito text,
  data_primeira_materia date not null,
  data_fato date,
  valor numeric,
  moeda text,
  valor_brl numeric,
  valor_divergente boolean default false not null,
  investidores text[],
  investidor_lider text,
  extensao boolean default false not null,
  parceria_anunciada boolean,
  encerramento_oferta date,
  regra_versao text not null,
  revisao text default 'nao_precisa' not null,
  revisao_motivo text,
  carga_id bigint,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone,
  atualizado_por text,
  excluido_em timestamp with time zone,
  excluido_por text,
  motivo_exclusao text,
  constraint s10_operacoes_pkey primary key (id),
  constraint s10_operacoes_chave_key unique (chave),
  constraint s10_operacoes_carga_id_fkey foreign key (carga_id) references banco_central.cargas(id),
  constraint s10_operacoes_familia_check check (familia = any (array['investimento', 'divida', 'oferta', 'ma'])),
  constraint s10_operacoes_subtipo_check check (subtipo is null or subtipo = any (array[
    'anjo', 'pre_semente', 'semente', 'serie_a', 'serie_b', 'serie_c_mais', 'crescimento',
    'private_equity', 'corporate', 'divida', 'abertura_capital', 'ma_aquisicao', 'ma_fusao'])),
  constraint s10_operacoes_origem_check check (classificacao_origem = any (array['dito', 'inferido', 'sem_base'])),
  constraint s10_operacoes_inferido_check check (inferido_por is null or inferido_por = any (array['valor', 'investidores', 'contraparte', 'combinado'])),
  constraint s10_operacoes_confianca_check check (confianca = any (array['alta', 'media', 'baixa'])),
  constraint s10_operacoes_revisao_check check (revisao = any (array['nao_precisa', 'pendente', 'feita']))
);

-- 3. Matérias: uma linha por matéria ou registro oficial lido, com a data da
-- própria matéria. Guarda só o trecho curto que prova, nunca o texto inteiro.
-- A fonte segue o vocabulário do contrato (o veículo, como portal_<nome>); por
-- onde a matéria foi achada (RSS, Google News, Brave) fica em descoberta.
create table banco_central.s10_materias (
  id bigint generated always as identity not null,
  fonte text not null,
  url text not null,
  url_chave text not null,
  veiculo text,
  titulo text not null,
  trecho text,
  publicado_em date,
  publicado_em_origem text default 'sem_data' not null,
  descoberta text,
  consulta text,
  leitura text default 'nova' not null,
  leitura_motivo text,
  operacao_id bigint,
  carga_id bigint,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone,
  atualizado_por text,
  excluido_em timestamp with time zone,
  excluido_por text,
  motivo_exclusao text,
  constraint s10_materias_pkey primary key (id),
  constraint s10_materias_url_chave_key unique (url_chave),
  constraint s10_materias_carga_id_fkey foreign key (carga_id) references banco_central.cargas(id),
  constraint s10_materias_fonte_check check (fonte ~ '^(portal_[a-z0-9_]+|google_alerts|brave|cvm|cade|cowork_sales_navigator|apollo|manual)$'),
  constraint s10_materias_descoberta_check check (descoberta is null or descoberta = any (array['rss', 'google_news', 'google_alerts', 'brave', 'cvm', 'cade', 'cowork', 'manual'])),
  constraint s10_materias_trecho_check check (trecho is null or char_length(trecho) <= 500),
  constraint s10_materias_data_origem_check check (publicado_em_origem = any (array['rss', 'metadado_pagina', 'registro_oficial', 'trecho_busca', 'sem_data'])),
  constraint s10_materias_data_check check ((publicado_em is null) = (publicado_em_origem = 'sem_data')),
  constraint s10_materias_leitura_check check (leitura = any (array['nova', 'operacao', 'boato', 'fora_do_tema', 'sem_trecho'])),
  constraint s10_materias_operacao_id_fkey foreign key (operacao_id) references banco_central.s10_operacoes(id) on delete set null
);

-- 4. Partes: cada empresa da operação, o casamento com o banco e a
-- qualificação de ICP (a máquina propõe, uma pessoa confirma).
create table banco_central.s10_operacao_partes (
  id bigint generated always as identity not null,
  operacao_id bigint not null,
  papel text not null,
  nome text not null,
  nome_chave text not null,
  dominio text,
  linkedin_url text,
  cnpj text,
  empresa_id bigint,
  empresa_candidata_id bigint,
  casamento text default 'sem_par' not null,
  icp_proposto text default 'sem porte' not null,
  icp_motivo text,
  icp_fonte text,
  funcionarios integer,
  setor text,
  pais text,
  exclusao text,
  icp_decisao text,
  icp_decisao_por text,
  icp_decisao_em timestamp with time zone,
  icp_observacao text,
  sinal_id bigint,
  carga_id bigint,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone,
  atualizado_por text,
  excluido_em timestamp with time zone,
  excluido_por text,
  motivo_exclusao text,
  constraint s10_operacao_partes_pkey primary key (id),
  constraint s10_operacao_partes_unica unique (operacao_id, papel, nome_chave),
  constraint s10_operacao_partes_carga_id_fkey foreign key (carga_id) references banco_central.cargas(id),
  constraint s10_operacao_partes_papel_check check (papel = any (array['captou', 'compradora', 'comprada', 'fusao'])),
  constraint s10_operacao_partes_casamento_check check (casamento = any (array['dominio', 'linkedin', 'cnpj', 'nome_a_revisar', 'sem_par', 'confirmado', 'recusado'])),
  -- Os mesmos valores da fila de classificação do S01, mais acompanhar (anjo e
  -- semente). Exceção não é valor: a proposta explica no motivo e a decisão é ICP ou não é ICP.
  constraint s10_operacao_partes_icp_proposto_check check (icp_proposto = any (array['ICP', 'não é ICP', 'acompanhar', 'sem porte'])),
  constraint s10_operacao_partes_icp_decisao_check check (icp_decisao is null or icp_decisao = any (array['ICP', 'não é ICP', 'conferir porte', 'acompanhar'])),
  constraint s10_operacao_partes_decisao_check check ((icp_decisao is null) = (icp_decisao_em is null)),
  constraint s10_operacao_partes_exclusao_check check (exclusao is null or exclusao = any (array[
    'cliente_ativo', 'negociacao_aberta', 'abordado_180_dias', 'opt_out', 'concorrente_da_motim', 'trilha_enterprise', 'ex_cliente'])),
  constraint s10_operacao_partes_operacao_id_fkey foreign key (operacao_id) references banco_central.s10_operacoes(id) on delete cascade,
  constraint s10_operacao_partes_empresa_id_fkey foreign key (empresa_id) references banco_central.empresas(id) on delete set null,
  constraint s10_operacao_partes_candidata_fkey foreign key (empresa_candidata_id) references banco_central.empresas(id) on delete set null,
  constraint s10_operacao_partes_sinal_id_fkey foreign key (sinal_id) references banco_central.sinais(id) on delete set null
);

create index s10_materias_operacao_id_idx on banco_central.s10_materias (operacao_id);
create index s10_materias_publicado_em_idx on banco_central.s10_materias (publicado_em);
create index s10_operacoes_data_idx on banco_central.s10_operacoes (data_primeira_materia);
create index s10_operacao_partes_empresa_id_idx on banco_central.s10_operacao_partes (empresa_id);
create index s10_operacao_partes_nome_chave_idx on banco_central.s10_operacao_partes (nome_chave);
create index s10_operacao_partes_pendente_idx on banco_central.s10_operacao_partes (icp_proposto) where icp_decisao is null;

-- 5. Visões. A idade é calculada na leitura, porque muda todo dia.
create view banco_central.v_s10_operacoes with (security_invoker = true) as
select o.*,
       (current_date - o.data_primeira_materia) as idade_dias,
       case when current_date - o.data_primeira_materia <= 7 then '1. até 7 dias'
            when current_date - o.data_primeira_materia <= 30 then '2. de 8 a 30 dias'
            when current_date - o.data_primeira_materia <= 60 then '3. de 31 a 60 dias'
            when current_date - o.data_primeira_materia <= 90 then '4. de 61 a 90 dias'
            when current_date - o.data_primeira_materia <= 365 then '5. de 91 a 365 dias'
            else '6. mais de 365 dias' end as faixa_idade,
       case when o.familia = 'ma' then 60 else 30 end as janela_dias,
       (current_date - o.data_primeira_materia) <= case when o.familia = 'ma' then 60 else 30 end as na_janela,
       (select count(*) from banco_central.s10_materias m where m.operacao_id = o.id and m.excluido_em is null) as materias
  from banco_central.s10_operacoes o
 where o.excluido_em is null;

-- A fila de qualificação, com as mesmas colunas centrais da fila do S01
-- (proposta, motivo, decisão e observação), uma linha por empresa de operação.
create view banco_central.v_s10_qualificacao with (security_invoker = true) as
select p.id as parte_id, o.id as operacao_id, p.empresa_id, p.nome as empresa, p.papel,
       coalesce(p.dominio, e.dominio) as dominio, coalesce(p.linkedin_url, e.linkedin_url) as linkedin_url,
       p.casamento, p.empresa_candidata_id,
       coalesce(p.funcionarios, e.funcionarios) as funcionarios, e.porte_faixa, p.icp_fonte as fonte_do_porte,
       coalesce(p.setor, e.setor) as setor, e.situacao_hubspot, p.exclusao,
       p.icp_proposto as proposta, p.icp_motivo as motivo_da_proposta,
       p.icp_decisao as decisao, p.icp_observacao as observacao, p.icp_decisao_por, p.icp_decisao_em,
       o.familia, o.subtipo, o.confianca, o.classificacao_origem, o.tipo_dito,
       o.valor, o.moeda, o.investidor_lider, o.data_primeira_materia, o.idade_dias,
       o.faixa_idade, o.na_janela, o.materias
  from banco_central.s10_operacao_partes p
  join banco_central.v_s10_operacoes o on o.id = p.operacao_id
  left join banco_central.empresas e on e.id = p.empresa_id
 where p.excluido_em is null;

-- 6. Função de carga: recebe o lote do coletor e grava matérias, operações e
-- partes. Abre uma linha em cargas e a fecha com o resumo. Pode rodar de novo
-- com o mesmo lote sem duplicar. Casa a parte com o banco só por domínio ou
-- por página do LinkedIn; nome igual vira candidata a revisar, nunca
-- casamento. Não lê nem devolve dado de pessoa: devolve contagens.
-- O tipo da carga é "manual", o único da lista de cargas que serve; um tipo
-- próprio do motor de sinais é proposta para o contrato.
create function banco_central.s10_carga(p jsonb) returns jsonb
    language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_lote text := p->>'lote';
    v_por text := coalesce(nullif(p->>'criado_por', ''), 'coletor_s10');
    v_carga bigint;
    o jsonb; q jsonb; m jsonb;
    v_op bigint; v_emp bigint; v_cand bigint; v_n int; v_casamento text;
    v_brl numeric; v_brl_antes numeric;
    n_op int := 0; n_op_novas int := 0; n_partes int := 0; n_mat int := 0; n_mat_novas int := 0;
    v_resumo jsonb;
begin
    if v_lote is null or v_lote = '' then
        raise exception 's10_carga: lote obrigatório';
    end if;
    -- Quem gravou e de onde, para as colunas comuns e para a auditoria.
    perform set_config('app.usuario', v_por, true);
    perform set_config('app.origem', 's10_captura', true);
    insert into cargas (tipo, observacao) values ('manual', 's10_captura: ' || v_lote) returning id into v_carga;
    perform set_config('app.carga_id', v_carga::text, true);

    for o in select * from jsonb_array_elements(coalesce(p->'operacoes', '[]'::jsonb)) loop
        v_brl := nullif(o->>'valor_brl', '')::numeric;
        v_op := null; v_brl_antes := null;
        select id, valor_brl into v_op, v_brl_antes from s10_operacoes where chave = o->>'chave';
        if v_op is null then
            insert into s10_operacoes (chave, familia, subtipo, classificacao_origem, inferido_por, confianca, tipo_dito,
                data_primeira_materia, data_fato, valor, moeda, valor_brl, investidores, investidor_lider, extensao,
                parceria_anunciada, encerramento_oferta, regra_versao, revisao, carga_id)
            values (o->>'chave', o->>'familia', nullif(o->>'subtipo', ''), o->>'classificacao_origem', nullif(o->>'inferido_por', ''),
                o->>'confianca', nullif(o->>'tipo_dito', ''), (o->>'data_primeira_materia')::date, nullif(o->>'data_fato', '')::date,
                nullif(o->>'valor', '')::numeric, nullif(o->>'moeda', ''), v_brl,
                case when jsonb_typeof(o->'investidores') = 'array' then array(select jsonb_array_elements_text(o->'investidores')) end,
                nullif(o->>'investidor_lider', ''), coalesce((o->>'extensao')::boolean, false),
                (o->>'parceria_anunciada')::boolean, nullif(o->>'encerramento_oferta', '')::date, o->>'regra_versao',
                case when o->>'confianca' = 'baixa' or nullif(o->>'subtipo', '') is null then 'pendente' else 'nao_precisa' end,
                v_carga)
            returning id into v_op;
            n_op_novas := n_op_novas + 1;
        else
            -- A operação já existe: a data só anda para trás (primeira matéria),
            -- campo vazio é completado e valor que diverge mais de 15% baixa a confiança.
            update s10_operacoes set
                data_primeira_materia = least(data_primeira_materia, (o->>'data_primeira_materia')::date),
                data_fato = coalesce(data_fato, nullif(o->>'data_fato', '')::date),
                valor = coalesce(valor, nullif(o->>'valor', '')::numeric),
                moeda = coalesce(moeda, nullif(o->>'moeda', '')),
                valor_brl = coalesce(valor_brl, v_brl),
                investidor_lider = coalesce(investidor_lider, nullif(o->>'investidor_lider', '')),
                encerramento_oferta = coalesce(encerramento_oferta, nullif(o->>'encerramento_oferta', '')::date),
                valor_divergente = valor_divergente or (v_brl is not null and v_brl_antes is not null
                    and abs(v_brl - v_brl_antes) > 0.15 * greatest(v_brl, v_brl_antes)),
                confianca = case when confianca = 'alta' and v_brl is not null and v_brl_antes is not null
                    and abs(v_brl - v_brl_antes) > 0.15 * greatest(v_brl, v_brl_antes) then 'media' else confianca end
             where id = v_op;
        end if;
        n_op := n_op + 1;

        for q in select * from jsonb_array_elements(coalesce(o->'partes', '[]'::jsonb)) loop
            v_emp := null; v_cand := null; v_casamento := 'sem_par';
            if nullif(q->>'dominio', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(dominio) = lower(q->>'dominio');
                if v_n = 1 then v_casamento := 'dominio'; else v_emp := null; end if;
            end if;
            if v_emp is null and nullif(q->>'linkedin_url', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(linkedin_url) = lower(q->>'linkedin_url');
                if v_n = 1 then v_casamento := 'linkedin'; else v_emp := null; end if;
            end if;
            if v_emp is null then
                select min(id), count(*) into v_cand, v_n from empresas where s10_nome_chave(nome) = s10_nome_chave(q->>'nome');
                if v_n >= 1 then v_casamento := 'nome_a_revisar'; end if;
                if v_n <> 1 then v_cand := null; end if;
            end if;
            insert into s10_operacao_partes (operacao_id, papel, nome, nome_chave, dominio, linkedin_url, cnpj,
                empresa_id, empresa_candidata_id, casamento, carga_id)
            values (v_op, q->>'papel', q->>'nome', s10_nome_chave(q->>'nome'), nullif(lower(q->>'dominio'), ''),
                nullif(q->>'linkedin_url', ''), nullif(q->>'cnpj', ''), v_emp, v_cand, v_casamento, v_carga)
            on conflict (operacao_id, papel, nome_chave) do update set
                dominio = coalesce(s10_operacao_partes.dominio, excluded.dominio),
                linkedin_url = coalesce(s10_operacao_partes.linkedin_url, excluded.linkedin_url),
                cnpj = coalesce(s10_operacao_partes.cnpj, excluded.cnpj),
                -- casamento decidido por pessoa (confirmado ou recusado) nunca é trocado pela carga
                empresa_id = case when s10_operacao_partes.casamento in ('confirmado', 'recusado') then s10_operacao_partes.empresa_id
                                  else coalesce(s10_operacao_partes.empresa_id, excluded.empresa_id) end,
                casamento = case when s10_operacao_partes.casamento in ('confirmado', 'recusado', 'dominio', 'linkedin', 'cnpj') then s10_operacao_partes.casamento
                                 else excluded.casamento end;
            n_partes := n_partes + 1;
        end loop;
    end loop;

    for m in select * from jsonb_array_elements(coalesce(p->'materias', '[]'::jsonb)) loop
        v_op := null;
        if nullif(m->>'operacao_chave', '') is not null then
            select id into v_op from s10_operacoes where chave = m->>'operacao_chave';
        end if;
        insert into s10_materias (fonte, url, url_chave, veiculo, titulo, trecho, publicado_em, publicado_em_origem,
            descoberta, consulta, leitura, leitura_motivo, operacao_id, carga_id)
        values (m->>'fonte', m->>'url', m->>'url_chave', nullif(m->>'veiculo', ''), m->>'titulo', left(nullif(m->>'trecho', ''), 500),
            nullif(m->>'publicado_em', '')::date,
            case when nullif(m->>'publicado_em', '') is null then 'sem_data' else coalesce(nullif(m->>'publicado_em_origem', ''), 'trecho_busca') end,
            nullif(m->>'descoberta', ''), nullif(m->>'consulta', ''), coalesce(nullif(m->>'leitura', ''), 'nova'), nullif(m->>'leitura_motivo', ''),
            v_op, v_carga)
        on conflict (url_chave) do update set
            operacao_id = coalesce(s10_materias.operacao_id, excluded.operacao_id),
            leitura = case when s10_materias.leitura = 'nova' then excluded.leitura else s10_materias.leitura end,
            publicado_em = coalesce(s10_materias.publicado_em, excluded.publicado_em),
            publicado_em_origem = case when s10_materias.publicado_em is null then excluded.publicado_em_origem else s10_materias.publicado_em_origem end
        returning (xmax = 0)::int into v_n;
        n_mat := n_mat + 1; n_mat_novas := n_mat_novas + v_n;
    end loop;

    v_resumo := jsonb_build_object('lote', v_lote, 'operacoes', n_op, 'operacoes_novas', n_op_novas,
        'partes', n_partes, 'materias', n_mat, 'materias_novas', n_mat_novas);
    update cargas set situacao = 'ok', terminada_em = now(), resumo = v_resumo where id = v_carga;
    return v_resumo || jsonb_build_object('carga_id', v_carga);
end;
$$;

-- 6b. Decisão de ICP de uma parte: ICP, não é ICP, conferir porte ou acompanhar.
-- Fica na parte, porque a empresa pode ainda não estar em empresas. Quando a
-- parte tem empresa no banco, a decisão também vai pela função comum do motor,
-- para o banco ter um registro só. Acompanhar (anjo e semente) fica só na
-- parte: não põe a empresa no pool do ICP.
create function banco_central.s10_decide_icp(p_parte_id bigint, p_decisao text, p_por text, p_observacao text default null)
    returns void language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_empresa bigint;
begin
    if p_decisao not in ('ICP', 'não é ICP', 'conferir porte', 'acompanhar') then
        raise exception 's10_decide_icp: decisão inválida: %', p_decisao;
    end if;
    if coalesce(p_por, '') = '' then
        raise exception 's10_decide_icp: falta quem decidiu';
    end if;
    perform set_config('app.usuario', p_por, true);
    update s10_operacao_partes
       set icp_decisao = p_decisao, icp_decisao_por = p_por, icp_decisao_em = now(), icp_observacao = p_observacao
     where id = p_parte_id and excluido_em is null
    returning empresa_id into v_empresa;
    if not found then
        raise exception 's10_decide_icp: parte % não encontrada', p_parte_id;
    end if;
    if v_empresa is not null and p_decisao <> 'acompanhar' then
        perform empresa_decide_icp(v_empresa, p_decisao, p_por, p_observacao);
    end if;
end;
$$;

-- 7. Segurança, como na 0001.
alter table banco_central.s10_operacoes enable row level security;
alter table banco_central.s10_operacoes force row level security;
alter table banco_central.s10_materias enable row level security;
alter table banco_central.s10_materias force row level security;
alter table banco_central.s10_operacao_partes enable row level security;
alter table banco_central.s10_operacao_partes force row level security;

revoke all on banco_central.s10_operacoes, banco_central.s10_materias, banco_central.s10_operacao_partes,
    banco_central.v_s10_operacoes, banco_central.v_s10_qualificacao from public, anon, authenticated, service_role;
revoke all on function banco_central.s10_carga(jsonb), banco_central.s10_nome_chave(text),
    banco_central.s10_decide_icp(bigint, text, text, text) from public, anon, authenticated, service_role;

-- 8. Carimbo, exclusão como marcação e auditoria, como no repositório.
-- Apagar vira marcação só no apagamento direto, como na base do motor de
-- sinais: o que chega em cascata (pg_trigger_depth() maior que zero) passa.
-- Nas tabelas do S10 só há uma cascata de apagamento, da operação para as
-- partes dela. Apagar uma empresa ou um sinal não apaga nada aqui: a parte
-- perde a ligação (a chave fica vazia) e continua com o nome da empresa, que
-- veio de matéria pública. Não há dado de pessoa nestas tabelas.
create trigger c_carimbo before update on banco_central.s10_operacoes
    for each row execute function banco_central.fn_carimbo();
create trigger c_carimbo before update on banco_central.s10_materias
    for each row execute function banco_central.fn_carimbo();
create trigger c_carimbo before update on banco_central.s10_operacao_partes
    for each row execute function banco_central.fn_carimbo();
create trigger b_exclusao before delete on banco_central.s10_operacoes
    for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
create trigger b_exclusao before delete on banco_central.s10_materias
    for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
create trigger b_exclusao before delete on banco_central.s10_operacao_partes
    for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
select banco_central.ligar_auditoria('s10_operacoes');
select banco_central.ligar_auditoria('s10_materias');
select banco_central.ligar_auditoria('s10_operacao_partes');

comment on table banco_central.s10_operacoes is 'S10, camada de captura: uma linha por operação de investimento ou M&A, de qualquer empresa, depois da deduplicação. Não é tabela de sinais.';
comment on table banco_central.s10_materias is 'S10, camada de captura: uma linha por matéria ou registro oficial lido, com a data de publicação da própria matéria e o trecho curto que prova.';
comment on table banco_central.s10_operacao_partes is 'S10, camada de captura: cada empresa da operação, o casamento com o banco e a qualificação de ICP (proposta da máquina e confirmação de uma pessoa).';
