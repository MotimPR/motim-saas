-- Migração do S10: camada de captura de investimento e M&A (RASCUNHO para revisão).
--
-- Decisões do growth em 24/11/2026 (contrato do motor de sinais, seções 8 e 11):
-- captar toda operação anunciada, de qualquer empresa, com a data de cada
-- matéria e 12 meses de histórico, e só depois qualificar a empresa como ICP.
-- Estas tabelas NÃO são tabelas de sinais: a linha só vira sinal, na estrutura
-- da migração base do motor, depois de o ICP ser decidido.
--
-- Depende da 0001, do repositório do outbound (tabela cargas com o tipo
-- motor_sinais, carimbo, auditoria e exclusão como marcação) e das duas
-- migrações do S01 (usa sinal_fonte_valida e empresa_decide_icp). Não toca em
-- sinais, pessoas, contatos nem em nenhuma tabela existente. A geração do sinal
-- a partir da parte decidida entra numa migração seguinte. O papel restrito do
-- coletor fica em s10_papel_captura_rascunho.sql, aprovado à parte.
--
-- Sobre nome de pessoa: estas tabelas não têm coluna de pessoa, mas o título e
-- o trecho de uma matéria pública podem citar executivo, fundador ou
-- investidor, e ficam guardados como vieram. Nos campos estruturados (nome da
-- parte, investidores), o coletor tira o nome com cara de pessoa física por um
-- filtro de prenomes, que reduz o risco e não o elimina.
--
-- RLS ligada e forçada e nenhum privilégio para public, anon, authenticated e
-- service_role, como na 0001. Auditoria só em operações e partes, onde ficam as
-- decisões de pessoa; matéria é notícia pública, que dá para coletar de novo.
-- Migração aplicada não se edita.

-- 1. Chave de nome. Os mesmos passos, na mesma ordem, de
-- motim_crawler.s10.texto.nome_chave: decomposição NFKD, tira os sinais
-- combinantes (U+0300 a U+036F), minúsculas e só letras e números. O roteiro
-- de teste confere uma lista de pares dos dois lados.
create function banco_central.s10_nome_chave(p text) returns text
    language sql immutable set search_path = banco_central, pg_catalog, pg_temp as $$
    select regexp_replace(
        lower(regexp_replace(normalize(coalesce(p, ''), NFKD), '[\u0300-\u036F]', '', 'g')),
        '[^a-z0-9]+', '', 'g')
$$;

-- 2. Operações: uma linha por operação, depois da deduplicação.
create table banco_central.s10_operacoes (
  id bigint generated always as identity not null,
  chave text not null,
  familia text not null,
  -- A chave de nome da empresa principal (quem captou; no M&A, a comprada).
  empresa_chave text not null,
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
  -- nao_precisa, pendente (a carga pede), feita (uma pessoa reviu) ou reaberta
  -- (uma pessoa reviu e apareceu uma contradição nova). Em feita e reaberta a
  -- carga não troca o tipo, a origem nem a confiança.
  revisao text default 'nao_precisa' not null,
  -- Todos os motivos já levantados, separados por '; '. Quem marca a revisão
  -- como feita não apaga o motivo: é por ele que a carga sabe que a
  -- contradição já foi vista e não reabre de novo.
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
  constraint s10_operacoes_revisao_check check (revisao = any (array['nao_precisa', 'pendente', 'feita', 'reaberta']))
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
  -- O vocabulário de fonte é o do motor de sinais, numa função só.
  constraint s10_materias_fonte_check check (banco_central.sinal_fonte_valida(fonte)),
  constraint s10_materias_descoberta_check check (descoberta is null or descoberta = any (array['rss', 'google_news', 'google_alerts', 'brave', 'cvm', 'cade', 'cowork', 'manual'])),
  constraint s10_materias_trecho_check check (trecho is null or char_length(trecho) <= 500),
  constraint s10_materias_data_origem_check check (publicado_em_origem = any (array['rss', 'feed_atualizado', 'metadado_pagina', 'registro_oficial', 'trecho_busca', 'sem_data'])),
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
create index s10_operacoes_empresa_idx on banco_central.s10_operacoes (familia, empresa_chave, data_primeira_materia);
create index s10_operacao_partes_empresa_id_idx on banco_central.s10_operacao_partes (empresa_id);
create index s10_operacao_partes_nome_chave_idx on banco_central.s10_operacao_partes (nome_chave);
create index s10_operacao_partes_pendente_idx on banco_central.s10_operacao_partes (icp_proposto) where icp_decisao is null;
-- Índices de expressão em empresas, para o casamento da carga não varrer a
-- tabela três vezes por parte (domínio, LinkedIn e chave de nome).
create index if not exists empresas_s10_nome_chave_idx on banco_central.empresas (banco_central.s10_nome_chave(nome));
create index if not exists empresas_dominio_minusculo_idx on banco_central.empresas (lower(dominio));
create index if not exists empresas_linkedin_minusculo_idx on banco_central.empresas (lower(linkedin_url));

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
       o.faixa_idade, o.na_janela, o.materias,
       -- a revisão da operação, para ninguém decidir o ICP sem ver que ela está pendente ou reaberta
       o.revisao, o.revisao_motivo
  from banco_central.s10_operacao_partes p
  join banco_central.v_s10_operacoes o on o.id = p.operacao_id
  left join banco_central.empresas e on e.id = p.empresa_id
 where p.excluido_em is null;

-- 6. Função de carga: recebe o lote do coletor e grava matérias, operações e
-- partes. Abre uma linha em cargas, com o tipo motor_sinais, e a fecha com o
-- resumo. Pode rodar de novo com o mesmo lote sem duplicar. Não lê nem devolve
-- dado de pessoa: devolve contagens.
--
-- Quem gravou é sempre 'coletor_s10': o autor não vem do lote, para quem só
-- tem permissão de executar não gravar em nome de outra pessoa.
--
-- Como acha a operação que já existe:
--   1. pela chave do lote.
--   2. sem a chave, por família, empresa e data da primeira matéria a até 45
--      dias, a mais próxima. A chave do coletor leva o mês da primeira matéria
--      que ele viu, e esse mês muda quando a matéria mais antiga sai da janela
--      de leitura; sem este passo a operação duplicaria. Não vale como a mesma
--      operação quando as duas dizem o tipo, os tipos são diferentes e as
--      datas estão a mais de 10 dias (semente em novembro e série A em
--      dezembro são duas rodadas).
-- Os dois passos olham também as operações excluídas. Operação excluída é o
-- falso positivo que alguém apagou e não volta, nem quando a chave do coletor
-- muda de mês: nada nela muda, nenhuma parte entra, e as matérias novas ficam
-- ligadas a ela, fora das filas. A operação viva vem sempre antes: a carga só
-- cai na excluída quando nenhuma viva serve.
-- A excluída não engole operação de outro tipo: se o lote diz um tipo
-- diferente do dela, a mais de 10 dias, é outra operação, seja o tipo da
-- excluída dito, inferido ou vazio, e mesmo que a chave do lote seja a dela
-- (a operação nova entra com a chave do lote mais o tipo e a data).
-- Consequência que fica: por 45 dias, uma operação nova da mesma família e da
-- mesma empresa cai na excluída quando não diz o tipo, diz o mesmo tipo, ou
-- está a até 10 dias dela. Isso inclui a rodada em que o coletor ainda lê a
-- matéria do falso positivo e a junta com a nova. Para a operação voltar, uma
-- pessoa restaura a excluída.
--
-- Dado melhor numa rodada seguinte entra: subtipo que estava vazio é
-- preenchido, e tipo dito pela matéria vence tipo inferido. Pedem revisão, com
-- o motivo escrito: dois tipos ditos diferentes para a mesma operação (a
-- confiança cai para baixa); a mais de 10 dias, tipo inferido e tipo dito
-- diferentes, dois tipos inferidos diferentes, e tipo que chega para uma
-- operação sem tipo; e compradora nova numa operação que já tem outra.
--
-- Revisão de pessoa: com a revisão feita ou reaberta, a carga não troca o
-- tipo, a origem nem a confiança. Contradição nova (um motivo que ainda não
-- está em revisao_motivo) grava o motivo e passa a revisão para reaberta, para
-- a pessoa olhar o que mudou. Contradição que já está no motivo não reabre.
-- Cada compradora nova tem o seu motivo, com a chave do nome dela.
--
-- Parte cujo nome não vira chave (alfabeto não latino): a chave da parte é o
-- nome em minúsculas, e ela não ganha candidata por nome.
--
-- A carga só grava a linha quando algum campo muda, para a auditoria guardar
-- mudança de verdade e não uma linha por operação a cada rodada.
--
-- Casa a parte com o banco só por domínio ou por página do LinkedIn; nome
-- igual vira candidata a revisar, nunca casamento (ver s10_confirma_empresa).
create function banco_central.s10_carga(p jsonb) returns jsonb
    language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_lote text := p->>'lote';
    v_por constant text := 'coletor_s10';
    v_carga bigint;
    v_mapa jsonb := '{}'::jsonb;
    o jsonb; q jsonb; m jsonb;
    v_op bigint; v_emp bigint; v_cand bigint; v_n int; v_casamento text;
    v_data date; v_sub text; v_orig text; v_conf text; v_brl numeric;
    e record;
    n_sub text; n_orig text; n_inf text; n_conf text; n_rev text; n_motivo text; v_diverge boolean;
    v_lote_motivo text; v_motivos text[]; v_m text; v_reabre boolean; v_revista boolean;
    v_chave text; v_pchave text; v_tem_chave boolean;
    n_op int := 0; n_op_novas int := 0; n_op_excluidas int := 0; n_partes int := 0; n_mat int := 0; n_mat_novas int := 0;
    v_resumo jsonb;
begin
    if v_lote is null or v_lote = '' then
        raise exception 's10_carga: lote obrigatório';
    end if;
    perform set_config('app.usuario', v_por, true);
    perform set_config('app.origem', 's10_captura', true);
    insert into cargas (tipo, observacao) values ('motor_sinais', 's10_captura: ' || v_lote) returning id into v_carga;
    perform set_config('app.carga_id', v_carga::text, true);

    for o in select * from jsonb_array_elements(coalesce(p->'operacoes', '[]'::jsonb)) loop
        if nullif(o->>'empresa_chave', '') is null then
            raise exception 's10_carga: operação % sem empresa_chave', o->>'chave';
        end if;
        v_data := (o->>'data_primeira_materia')::date;
        v_sub := nullif(o->>'subtipo', '');
        v_orig := o->>'classificacao_origem';
        v_conf := o->>'confianca';
        v_brl := nullif(o->>'valor_brl', '')::numeric;
        -- o coletor já pode trazer um motivo de revisão, de quando juntou as matérias
        v_lote_motivo := nullif(o->>'revisao_motivo', '');

        select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
               x.valor_brl, x.excluido_em, x.data_primeira_materia
          into e from s10_operacoes x where x.chave = o->>'chave';
        v_chave := o->>'chave';
        if found and e.excluido_em is not null and v_orig = 'dito' and e.subtipo is distinct from v_sub
           and abs(e.data_primeira_materia - v_data) > 10 then
            -- a chave é a de uma operação excluída, mas o lote diz outro tipo a mais de 10 dias: é outra
            -- operação. Ela ganha uma chave própria, e a busca recomeça por essa chave.
            v_chave := v_chave || '|' || coalesce(v_sub, 'sem_tipo') || '|' || to_char(v_data, 'YYYYMMDD');
            select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
                   x.valor_brl, x.excluido_em, x.data_primeira_materia
              into e from s10_operacoes x where x.chave = v_chave;
        end if;
        if not found then
            -- Também entre as excluídas: o falso positivo apagado não volta com a chave do mês seguinte.
            -- É outra operação quando as duas dizem o tipo, os tipos são diferentes e as datas estão a mais
            -- de 10 dias. Para a excluída basta o lote dizer um tipo diferente do dela, seja qual for a
            -- origem do tipo dela, para ela não engolir uma operação real. A viva vem sempre antes.
            select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
                   x.valor_brl, x.excluido_em, x.data_primeira_materia
              into e from s10_operacoes x
             where x.familia = o->>'familia' and x.empresa_chave = o->>'empresa_chave'
               and abs(x.data_primeira_materia - v_data) <= 45
               and not ((x.excluido_em is not null or x.classificacao_origem = 'dito') and v_orig = 'dito'
                        and x.subtipo is distinct from v_sub and abs(x.data_primeira_materia - v_data) > 10)
             order by (x.excluido_em is not null), abs(x.data_primeira_materia - v_data), x.id
             limit 1;
        end if;
        v_op := e.id;
        n_op := n_op + 1;

        if v_op is null then
            insert into s10_operacoes (chave, familia, empresa_chave, subtipo, classificacao_origem, inferido_por, confianca,
                tipo_dito, data_primeira_materia, data_fato, valor, moeda, valor_brl, investidores, investidor_lider, extensao,
                parceria_anunciada, encerramento_oferta, regra_versao, revisao, revisao_motivo, carga_id)
            values (v_chave, o->>'familia', o->>'empresa_chave', v_sub, v_orig, nullif(o->>'inferido_por', ''), v_conf,
                nullif(o->>'tipo_dito', ''), v_data, nullif(o->>'data_fato', '')::date,
                nullif(o->>'valor', '')::numeric, nullif(o->>'moeda', ''), v_brl,
                case when jsonb_typeof(o->'investidores') = 'array' then array(select jsonb_array_elements_text(o->'investidores')) end,
                nullif(o->>'investidor_lider', ''), coalesce((o->>'extensao')::boolean, false),
                (o->>'parceria_anunciada')::boolean, nullif(o->>'encerramento_oferta', '')::date, o->>'regra_versao',
                case when v_conf = 'baixa' or v_sub is null or v_lote_motivo is not null then 'pendente' else 'nao_precisa' end,
                v_lote_motivo, v_carga)
            returning id into v_op;
            n_op_novas := n_op_novas + 1;
        elsif e.excluido_em is not null then
            n_op_excluidas := n_op_excluidas + 1;
        else
            v_diverge := v_brl is not null and e.valor_brl is not null
                         and abs(v_brl - e.valor_brl) > 0.15 * greatest(v_brl, e.valor_brl);
            n_sub := e.subtipo; n_orig := e.classificacao_origem; n_inf := e.inferido_por; n_conf := e.confianca;
            n_motivo := e.revisao_motivo;
            v_revista := e.revisao in ('feita', 'reaberta');
            v_reabre := false;
            v_motivos := array[v_lote_motivo];
            if v_revista then
                -- uma pessoa já reviu: a carga não troca o tipo, a origem nem a confiança, só aponta a contradição
                if v_orig = 'dito' and v_sub is not null and e.subtipo is distinct from v_sub then
                    v_motivos := v_motivos || format('matéria diz %s, a operação está como %s', v_sub, coalesce(e.subtipo, 'sem tipo'));
                end if;
            else
                if v_sub is not null and (e.subtipo is null or (e.classificacao_origem <> 'dito' and v_orig = 'dito')) then
                    if abs(e.data_primeira_materia - v_data) > 10 then
                        -- o tipo entra, mas de matéria distante: uma pessoa confere se é a mesma operação
                        if e.subtipo is null then
                            v_motivos := v_motivos || 'operação sem tipo recebeu o tipo de matéria a mais de 10 dias'::text;
                        elsif e.subtipo <> v_sub then
                            v_motivos := v_motivos || 'tipo inferido diferente do tipo dito'::text;
                        end if;
                    end if;
                    -- dado melhor: preenche o que estava vazio, e o tipo dito vence o inferido
                    n_sub := v_sub; n_orig := v_orig; n_inf := nullif(o->>'inferido_por', ''); n_conf := v_conf;
                elsif e.classificacao_origem = 'dito' and v_orig = 'dito' and e.subtipo is distinct from v_sub then
                    n_conf := 'baixa';
                    v_motivos := v_motivos || format('matéria diz %s, a operação está como %s', coalesce(v_sub, 'sem tipo'), coalesce(e.subtipo, 'sem tipo'));
                elsif e.subtipo is not null and v_sub is not null and e.subtipo <> v_sub
                      and abs(e.data_primeira_materia - v_data) > 10 then
                    -- sobram o dito com o inferido e os dois inferidos: o tipo da operação fica, e ela pede revisão
                    v_motivos := v_motivos || (case when e.classificacao_origem = 'dito' or v_orig = 'dito'
                                                    then 'tipo inferido diferente do tipo dito'
                                                    else 'tipos inferidos diferentes' end)::text;
                end if;
                if n_conf = 'alta' and v_diverge then
                    n_conf := 'media';
                end if;
            end if;
            -- só motivo que ainda não está escrito conta como contradição nova
            foreach v_m in array v_motivos loop
                if v_m is not null and not (v_m = any(string_to_array(coalesce(n_motivo, ''), '; '))) then
                    n_motivo := concat_ws('; ', n_motivo, v_m);
                    v_reabre := true;
                end if;
            end loop;
            n_rev := case when v_revista and v_reabre then 'reaberta'
                          when v_revista then e.revisao
                          when n_sub is null or n_conf = 'baixa' or n_motivo is not null then 'pendente'
                          else 'nao_precisa' end;
            update s10_operacoes set
                subtipo = n_sub, classificacao_origem = n_orig, inferido_por = n_inf, confianca = n_conf,
                revisao = n_rev, revisao_motivo = n_motivo,
                tipo_dito = coalesce(tipo_dito, nullif(o->>'tipo_dito', '')),
                -- a data só anda para trás: vale a primeira matéria
                data_primeira_materia = least(data_primeira_materia, v_data),
                data_fato = coalesce(data_fato, nullif(o->>'data_fato', '')::date),
                valor = coalesce(valor, nullif(o->>'valor', '')::numeric),
                moeda = coalesce(moeda, nullif(o->>'moeda', '')),
                valor_brl = coalesce(valor_brl, v_brl),
                valor_divergente = valor_divergente or v_diverge,
                investidor_lider = coalesce(investidor_lider, nullif(o->>'investidor_lider', '')),
                extensao = extensao or coalesce((o->>'extensao')::boolean, false),
                encerramento_oferta = coalesce(encerramento_oferta, nullif(o->>'encerramento_oferta', '')::date)
             where id = v_op
               -- só grava quando algum campo muda
               and (subtipo, classificacao_origem, inferido_por, confianca, revisao, revisao_motivo, tipo_dito,
                    data_primeira_materia, data_fato, valor, moeda, valor_brl, valor_divergente, investidor_lider,
                    extensao, encerramento_oferta)
                   is distinct from
                   (n_sub, n_orig, n_inf, n_conf, n_rev, n_motivo, coalesce(tipo_dito, nullif(o->>'tipo_dito', '')),
                    least(data_primeira_materia, v_data), coalesce(data_fato, nullif(o->>'data_fato', '')::date),
                    coalesce(valor, nullif(o->>'valor', '')::numeric), coalesce(moeda, nullif(o->>'moeda', '')),
                    coalesce(valor_brl, v_brl), valor_divergente or v_diverge,
                    coalesce(investidor_lider, nullif(o->>'investidor_lider', '')),
                    extensao or coalesce((o->>'extensao')::boolean, false),
                    coalesce(encerramento_oferta, nullif(o->>'encerramento_oferta', '')::date));
        end if;
        v_mapa := v_mapa || jsonb_build_object(o->>'chave', v_op);
        continue when e.excluido_em is not null;

        for q in select * from jsonb_array_elements(coalesce(o->'partes', '[]'::jsonb)) loop
            v_emp := null; v_cand := null; v_casamento := 'sem_par';
            -- nome que não vira chave (alfabeto não latino): a chave da parte é o nome em minúsculas
            v_pchave := nullif(s10_nome_chave(q->>'nome'), '');
            v_tem_chave := v_pchave is not null;
            if not v_tem_chave then
                v_pchave := lower(btrim(coalesce(q->>'nome', '')));
            end if;
            continue when v_pchave = '';
            if nullif(q->>'dominio', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(dominio) = lower(q->>'dominio');
                if v_n = 1 then v_casamento := 'dominio'; else v_emp := null; end if;
            end if;
            if v_emp is null and nullif(q->>'linkedin_url', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(linkedin_url) = lower(q->>'linkedin_url');
                if v_n = 1 then v_casamento := 'linkedin'; else v_emp := null; end if;
            end if;
            if v_emp is null and v_tem_chave then
                select min(id), count(*) into v_cand, v_n from empresas where s10_nome_chave(nome) = v_pchave;
                if v_n >= 1 then v_casamento := 'nome_a_revisar'; end if;
                if v_n <> 1 then v_cand := null; end if;
            end if;
            -- Compradora que a operação ainda não tinha, numa operação que já tem outra: pede revisão, e a
            -- revisão já feita por pessoa volta como reaberta. Cada compradora nova tem o seu motivo, e
            -- só conta uma vez, quando a parte entra.
            if q->>'papel' = 'compradora'
               and not exists (select 1 from s10_operacao_partes x
                                where x.operacao_id = v_op and x.papel = 'compradora' and x.nome_chave = v_pchave)
               and exists (select 1 from s10_operacao_partes x
                            where x.operacao_id = v_op and x.papel = 'compradora' and x.excluido_em is null
                              and x.nome_chave <> v_pchave) then
                update s10_operacoes set
                    revisao = case when revisao in ('feita', 'reaberta') then 'reaberta' else 'pendente' end,
                    revisao_motivo = concat_ws('; ', revisao_motivo, 'compradora nova: ' || v_pchave)
                 where id = v_op;
            end if;
            insert into s10_operacao_partes (operacao_id, papel, nome, nome_chave, dominio, linkedin_url, cnpj,
                empresa_id, empresa_candidata_id, casamento, carga_id)
            values (v_op, q->>'papel', q->>'nome', v_pchave, nullif(lower(q->>'dominio'), ''),
                nullif(q->>'linkedin_url', ''), nullif(q->>'cnpj', ''), v_emp, v_cand, v_casamento, v_carga)
            on conflict (operacao_id, papel, nome_chave) do update set
                dominio = coalesce(s10_operacao_partes.dominio, excluded.dominio),
                linkedin_url = coalesce(s10_operacao_partes.linkedin_url, excluded.linkedin_url),
                cnpj = coalesce(s10_operacao_partes.cnpj, excluded.cnpj),
                -- casamento decidido por pessoa (confirmado ou recusado) nunca é trocado pela carga
                empresa_id = case when s10_operacao_partes.casamento in ('confirmado', 'recusado') then s10_operacao_partes.empresa_id
                                  else coalesce(s10_operacao_partes.empresa_id, excluded.empresa_id) end,
                casamento = case when s10_operacao_partes.casamento in ('confirmado', 'recusado', 'dominio', 'linkedin', 'cnpj') then s10_operacao_partes.casamento
                                 else excluded.casamento end
            -- só grava quando a carga traz algo que a parte ainda não tem
            where (s10_operacao_partes.dominio is null and excluded.dominio is not null)
               or (s10_operacao_partes.linkedin_url is null and excluded.linkedin_url is not null)
               or (s10_operacao_partes.cnpj is null and excluded.cnpj is not null)
               or (s10_operacao_partes.casamento not in ('confirmado', 'recusado')
                   and s10_operacao_partes.empresa_id is null and excluded.empresa_id is not null)
               or (s10_operacao_partes.casamento not in ('confirmado', 'recusado', 'dominio', 'linkedin', 'cnpj')
                   and s10_operacao_partes.casamento <> excluded.casamento);
            n_partes := n_partes + 1;
        end loop;
    end loop;

    for m in select * from jsonb_array_elements(coalesce(p->'materias', '[]'::jsonb)) loop
        v_op := null;
        if nullif(m->>'operacao_chave', '') is not null then
            -- a operação do lote pode ter caído numa operação que já existia, com outra chave
            v_op := (v_mapa->>(m->>'operacao_chave'))::bigint;
            if v_op is null then
                select id into v_op from s10_operacoes where chave = m->>'operacao_chave';
            end if;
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
        'operacoes_excluidas', n_op_excluidas, 'partes', n_partes, 'materias', n_mat, 'materias_novas', n_mat_novas);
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

-- 6c. Confirma ou recusa a empresa do banco para uma parte. É o que resolve o
-- casamento "nome_a_revisar": nome igual nunca casa sozinho. Com p_empresa_id,
-- liga a parte à empresa (casamento confirmado); sem ele, recusa a candidata.
-- Se a parte já tinha decisão de ICP, a decisão passa a valer também na empresa.
create function banco_central.s10_confirma_empresa(p_parte_id bigint, p_empresa_id bigint, p_por text)
    returns void language plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v record;
begin
    if coalesce(p_por, '') = '' then
        raise exception 's10_confirma_empresa: falta quem confirmou';
    end if;
    if p_empresa_id is not null and not exists (select 1 from empresas where id = p_empresa_id) then
        raise exception 's10_confirma_empresa: empresa % não encontrada', p_empresa_id;
    end if;
    perform set_config('app.usuario', p_por, true);
    update s10_operacao_partes
       set empresa_id = p_empresa_id, empresa_candidata_id = null,
           casamento = case when p_empresa_id is null then 'recusado' else 'confirmado' end
     where id = p_parte_id and excluido_em is null
    returning icp_decisao, icp_decisao_por, icp_observacao into v;
    if not found then
        raise exception 's10_confirma_empresa: parte % não encontrada', p_parte_id;
    end if;
    if p_empresa_id is not null and v.icp_decisao in ('ICP', 'não é ICP', 'conferir porte') then
        perform empresa_decide_icp(p_empresa_id, v.icp_decisao, v.icp_decisao_por, v.icp_observacao);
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
    banco_central.s10_decide_icp(bigint, text, text, text),
    banco_central.s10_confirma_empresa(bigint, bigint, text) from public, anon, authenticated, service_role;

-- 8. Carimbo, exclusão como marcação e auditoria, como no repositório.
-- Apagar vira marcação só no apagamento direto, como na base do motor de
-- sinais: o que chega em cascata (pg_trigger_depth() maior que zero) passa.
-- Nas tabelas do S10 só há uma cascata de apagamento, da operação para as
-- partes dela. Apagar uma empresa ou um sinal não apaga nada aqui: a parte
-- perde a ligação (a chave fica vazia) e continua com o nome da empresa, que
-- veio de matéria pública.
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
-- Auditoria só onde há decisão de pessoa. Matéria é notícia pública.
select banco_central.ligar_auditoria('s10_operacoes');
select banco_central.ligar_auditoria('s10_operacao_partes');

comment on table banco_central.s10_operacoes is 'S10, camada de captura: uma linha por operação de investimento ou M&A, de qualquer empresa, depois da deduplicação. Não é tabela de sinais.';
comment on table banco_central.s10_materias is 'S10, camada de captura: uma linha por matéria ou registro oficial lido, com a data de publicação da própria matéria e o trecho curto que prova.';
comment on table banco_central.s10_operacao_partes is 'S10, camada de captura: cada empresa da operação, o casamento com o banco e a qualificação de ICP (proposta da máquina e confirmação de uma pessoa).';
