-- Migração base do motor de sinais e do sinal S01 (troca do CMO ou da
-- liderança de marketing ou comunicação). MOT-273, Épico C1 do cockpit.
--
-- Segue o contrato entre os chats do S01 e do S10 (vault, "Motor de sinais -
-- contrato entre os chats do S01 e do S10", seção 2), com os seis pontos que o
-- growth aprovou em 24/11/2026: tabela de evidências por fonte, envio fora da
-- tabela sinais (fica em toques), conferência do growth no rascunho, dois
-- subtipos a mais no S01, tolerância de 45 dias na deduplicação e pool sem
-- filtro de setor.
--
-- Parte comum aos sinais do motor (o S10 reaproveita, sem migração própria):
--   1. sinais ganha as colunas do motor e as colunas comuns do repositório;
--      o tipo ganha rodada_ou_ma e a situação aceita registrado (seção 8 do
--      contrato). chave_dedup é única só quando preenchida. Nada é apagado nem renomeado: as 215 linhas
--      atuais ficam com codigo_sinal nulo.
--   2. sinal_evidencias (uma linha por fonte e link que confirmou o sinal) e
--      sinal_rascunhos (uma linha por versão de rascunho, com a revisão do
--      CEO e a conferência do growth).
--   3. Visões v_pool_icp, v_sinais_ativos e v_pontuacao_conta.
--   4. Funções sinal_rascunho_revisa, sinal_rascunho_confere,
--      sinal_marca_enviado e sinais_expira, e a visão v_performance_sinal.
--      Nenhuma envia nada.
-- Parte do S01:
--   5. s01_classifica_cargo (a regra de cargo) e s01_registra (gravação com
--      deduplicação entre fontes).
--   6. Visões v_lideres_marketing, v_pool_lider_marketing, v_s01_avaliacao e
--      v_s01_fila.
--
-- Convive com o repositório do outbound, já aplicado (seção 10 do contrato):
--   - carga_id é bigint, com chave para banco_central.cargas;
--   - o carimbo de atualização é o gatilho c_carimbo, com fn_carimbo();
--   - a auditoria (zz_auditoria) já cobre sinais e é ligada aqui nas duas
--     tabelas novas;
--   - apagar vira marcação (gatilho b_exclusao, com
--     fn_excluir_como_marcacao()) nas duas tabelas novas e, em sinais, só nas
--     linhas do motor, e só no apagamento direto: o que chega em cascata de
--     pessoa ou de empresa apagada é apagado de verdade. As linhas antigas de sinais continuam sendo apagadas de
--     verdade, porque a função carga_cowork_1o_grau apaga e regrava os sinais
--     de uma pessoa a cada carga; se o apagar virasse marcação nelas, as visões
--     que já leem sinais contariam em dobro.
--   - o envio é um toque em toques, com o sinal_id; a v_performance_sinal lê
--     toques, respostas e reuniões.
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_motor_sinais_base_e_s01.sql
-- no MotimPR/motim-saas, com a versão que o banco devolver ao aplicar.
--
-- O que não faz: não cria pessoa nem empresa e não altera nenhuma tabela, visão
-- ou função do repositório do outbound.

-- 0. Vocabulário de fonte (seção 5 do contrato) --------------------------------

create function banco_central.sinal_fonte_valida(p_fonte text) returns boolean
language sql immutable parallel safe set search_path = '' as $$
  select p_fonte in ('cowork_sales_navigator', 'apollo', 'brave', 'google_alerts', 'cvm', 'cade',
                     'knewin', 'hubspot', 'linkedin_post', 'manual')
      or p_fonte ~ '^portal_[a-z0-9_]+$';
$$;

-- 1. Colunas do motor na tabela sinais ------------------------------------------

alter table banco_central.sinais
  add column codigo_sinal text,
  add column subtipo text,
  add column classificacao_origem text,
  add column confianca text,
  add column evidencia_url text,
  add column evidencia_trecho text,
  add column fontes_extra text[] default '{}'::text[] not null,
  add column detalhes jsonb default '{}'::jsonb not null,
  add column pontos smallint,
  add column valido_ate date,
  add column situacao text,
  add column motivo_descarte text,
  add column chave_dedup text,
  add column criado_em timestamp with time zone,
  add column criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
  add column atualizado_em timestamp with time zone,
  add column atualizado_por text,
  add column excluido_em timestamp with time zone,
  add column excluido_por text,
  add column motivo_exclusao text,
  add column carga_id bigint references banco_central.cargas(id);

update banco_central.sinais set criado_em = coletado_em, atualizado_em = coletado_em where criado_em is null;

alter table banco_central.sinais
  alter column criado_em set default now(),
  alter column criado_em set not null,
  alter column atualizado_em set default now(),
  alter column atualizado_em set not null;

alter table banco_central.sinais drop constraint sinais_tipo_check;

alter table banco_central.sinais
  add constraint sinais_tipo_check check (tipo = any (array['troca_cargo', 'publicacao', 'viu_perfil_ceo',
    'interagiu_ceo_motim', 'segue_motim', 'crescimento_time', 'vaga_marketing', 'noticia', 'lancamento',
    'crise', 'rebranding', 'premio', 'rodada_ou_ma', 'outro'])),
  add constraint sinais_codigo_sinal_check check (codigo_sinal is null or codigo_sinal ~ '^S[0-9]{2}$'),
  add constraint sinais_classificacao_origem_check check (classificacao_origem is null or classificacao_origem in ('dito', 'inferido')),
  add constraint sinais_confianca_check check (confianca is null or confianca in ('alta', 'media', 'baixa')),
  add constraint sinais_situacao_check check (situacao is null or situacao in
    ('novo', 'registrado', 'acompanhar', 'rascunho', 'em_revisao', 'aprovado', 'ajustar', 'descartado', 'enviado', 'expirado')),
  add constraint sinais_chave_dedup_key unique (chave_dedup),
  -- Sinal do motor só existe com empresa, data, trecho que prova, origem,
  -- confiança, pontos, validade, situação, chave e fonte do vocabulário.
  add constraint sinais_motor_check check (
    codigo_sinal is null
    or (empresa_id is not null and data is not null
        and evidencia_trecho is not null and btrim(evidencia_trecho) <> ''
        and classificacao_origem is not null and confianca is not null
        and pontos is not null and valido_ate is not null and situacao is not null
        and chave_dedup is not null and banco_central.sinal_fonte_valida(fonte))),
  add constraint sinais_descarte_motivo_check check (
    situacao is distinct from 'descartado' or (motivo_descarte is not null and btrim(motivo_descarte) <> ''));

create index sinais_codigo_situacao_idx on banco_central.sinais (codigo_sinal, situacao) where codigo_sinal is not null;
create index sinais_codigo_empresa_idx on banco_central.sinais (codigo_sinal, empresa_id) where codigo_sinal is not null;

comment on column banco_central.sinais.codigo_sinal is 'Código do sinal no catálogo do motor (S01, S10 e os próximos; aba Sinais da planilha). Nulo nos sinais de antes do motor.';
comment on column banco_central.sinais.subtipo is 'O resultado do sinal, que escolhe a diretriz. S01: mesmo_setor, outro_setor, primeira_lideranca, promovida_de_dentro, mudanca_lateral. S10: o tipo da aba Tipos de rodada.';
comment on column banco_central.sinais.classificacao_origem is 'dito (a fonte diz) ou inferido (deduzido). No S01, inferido é a data estimada.';
comment on column banco_central.sinais.confianca is 'alta, media ou baixa. Baixa vai para revisão.';
comment on column banco_central.sinais.evidencia_trecho is 'O trecho que prova o sinal, da fonte principal. Sem trecho, não é sinal. Só fato profissional e público.';
comment on column banco_central.sinais.fontes_extra is 'As outras fontes da mesma ocorrência, depois da deduplicação. O link e o trecho de cada uma ficam em sinal_evidencias.';
comment on column banco_central.sinais.detalhes is 'Campos de cada sinal (seção 3 do contrato). S01: cargo_novo, cargo_anterior, empresa_anterior, data_inicio_cargo, fonte_da_data, tipo_troca, tem_superior e universo.';
comment on column banco_central.sinais.situacao is 'novo (detectado), registrado (existe e soma pontos, sem pedir ação; pedido do S10), acompanhar (vale, mas ainda não entra na fila), rascunho (com rascunho), em_revisao (na fila do CEO), ajustar (o CEO pediu ajuste), aprovado (CEO aprovou e growth conferiu), descartado (com o motivo), enviado (toque registrado) ou expirado (passou da janela).';
comment on column banco_central.sinais.chave_dedup is 'Identidade da ocorrência (seção 4 do contrato). S01: S01|empresa|pessoa|mês de início no cargo.';
comment on column banco_central.sinais.valido_ate is 'Fim da janela do sinal. O ponto só vale até esta data.';

create trigger c_carimbo before update on banco_central.sinais
  for each row execute function banco_central.fn_carimbo();

-- Apagar vira marcação só nas linhas do motor (ver o cabeçalho) e só no
-- apagamento direto. Quando a pessoa ou a empresa é apagada (pedido de exclusão
-- de dados, por exemplo), o apagamento chega em cascata, com
-- pg_trigger_depth() maior que zero, e passa: o sinal, as evidências e os
-- rascunhos somem junto, sem depender de app.apagar_de_vez.
create trigger b_exclusao before delete on banco_central.sinais
  for each row when (old.codigo_sinal is not null and pg_trigger_depth() = 0)
  execute function banco_central.fn_excluir_como_marcacao();

-- 2. Evidências por fonte e rascunhos ---------------------------------------------

create table banco_central.sinal_evidencias (
  id bigint generated always as identity not null,
  sinal_id bigint not null,
  fonte text not null,
  url text,
  trecho text not null,
  data_lida date,
  fonte_da_data text,
  coletado_em timestamp with time zone default now() not null,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone default now() not null,
  atualizado_por text,
  excluido_em timestamp with time zone,
  excluido_por text,
  motivo_exclusao text,
  carga_id bigint,
  constraint sinal_evidencias_pkey primary key (id),
  constraint sinal_evidencias_carga_id_fkey foreign key (carga_id) references banco_central.cargas(id),
  constraint sinal_evidencias_sinal_id_fkey foreign key (sinal_id) references banco_central.sinais(id) on delete cascade,
  constraint sinal_evidencias_fonte_check check (banco_central.sinal_fonte_valida(fonte)),
  constraint sinal_evidencias_trecho_check check (btrim(trecho) <> '')
);

create unique index sinal_evidencias_sinal_fonte_url_key
  on banco_central.sinal_evidencias (sinal_id, fonte, coalesce(url, '')) where excluido_em is null;

comment on table banco_central.sinal_evidencias is 'Uma linha por fonte e link que confirmou o sinal, com o trecho e a data lida em cada uma. A mesma troca no Sales Navigator, no Apollo e num post é um sinal com três evidências; a mesma rodada em quatro notícias é um sinal com quatro.';

create table banco_central.sinal_rascunhos (
  id bigint generated always as identity not null,
  sinal_id bigint not null,
  versao smallint default 1 not null,
  canal text not null,
  assunto text,
  texto text not null,
  diretrizes text[] default '{}'::text[] not null,
  case_usado text,
  case_tipo text,
  limite_caracteres integer,
  palavras integer generated always as (coalesce(array_length(regexp_split_to_array(btrim(texto), '\s+'), 1), 0)) stored,
  caracteres integer generated always as (char_length(texto)) stored,
  status text default 'pendente' not null,
  comentario_gaba text,
  revisado_por text,
  revisado_em timestamp with time zone,
  conferido_por text,
  conferido_em timestamp with time zone,
  criado_em timestamp with time zone default now() not null,
  criado_por text default coalesce(nullif(current_setting('app.usuario', true), ''), session_user) not null,
  atualizado_em timestamp with time zone default now() not null,
  atualizado_por text,
  excluido_em timestamp with time zone,
  excluido_por text,
  motivo_exclusao text,
  carga_id bigint,
  constraint sinal_rascunhos_pkey primary key (id),
  constraint sinal_rascunhos_carga_id_fkey foreign key (carga_id) references banco_central.cargas(id),
  constraint sinal_rascunhos_sinal_id_fkey foreign key (sinal_id) references banco_central.sinais(id) on delete cascade,
  constraint sinal_rascunhos_versao_key unique (sinal_id, canal, versao),
  constraint sinal_rascunhos_canal_check check (canal in ('email', 'linkedin')),
  constraint sinal_rascunhos_status_check check (status in ('pendente', 'aprovado', 'ajustar', 'cortar')),
  constraint sinal_rascunhos_case_tipo_check check (case_tipo is null or case_tipo in ('setor', 'porte', 'nenhum')),
  -- Limite do canal quando houver (o convite do LinkedIn tem 300 caracteres).
  constraint sinal_rascunhos_limite_check check (limite_caracteres is null or char_length(texto) <= limite_caracteres),
  -- A escrita da Motim não usa travessão.
  constraint sinal_rascunhos_sem_travessao_check check (texto !~ '[—–]' and coalesce(assunto, '') !~ '[—–]'),
  -- Ajustar e cortar pedem o porquê (pilar 6 da Arautos).
  constraint sinal_rascunhos_porque_check check (
    status not in ('ajustar', 'cortar') or (comentario_gaba is not null and btrim(comentario_gaba) <> '')),
  constraint sinal_rascunhos_revisao_check check (
    status = 'pendente' or (revisado_por is not null and revisado_em is not null)),
  -- A conferência do growth só existe sobre rascunho aprovado pelo CEO.
  constraint sinal_rascunhos_conferencia_check check (
    conferido_em is null or (status = 'aprovado' and conferido_por is not null))
);

comment on table banco_central.sinal_rascunhos is 'Rascunho de mensagem por sinal, uma linha por versão; gerar de novo cria a versão seguinte e nada é sobrescrito. Guarda a revisão do CEO (status, comentário) e a conferência do growth. O banco não envia nada.';
comment on column banco_central.sinal_rascunhos.diretrizes is 'As diretrizes usadas, da aba Diretrizes de mensagem (por exemplo, S01:mesmo_setor).';

create trigger c_carimbo before update on banco_central.sinal_rascunhos
  for each row execute function banco_central.fn_carimbo();
create trigger b_exclusao before delete on banco_central.sinal_rascunhos
  for each row when (pg_trigger_depth() = 0)
  execute function banco_central.fn_excluir_como_marcacao();

create trigger c_carimbo before update on banco_central.sinal_evidencias
  for each row execute function banco_central.fn_carimbo();
create trigger b_exclusao before delete on banco_central.sinal_evidencias
  for each row when (pg_trigger_depth() = 0)
  execute function banco_central.fn_excluir_como_marcacao();

select banco_central.ligar_auditoria('sinal_evidencias');
select banco_central.ligar_auditoria('sinal_rascunhos');

alter table banco_central.sinal_evidencias enable row level security;
alter table banco_central.sinal_evidencias force row level security;
alter table banco_central.sinal_rascunhos enable row level security;
alter table banco_central.sinal_rascunhos force row level security;

-- Sem envio automático: o sinal só fica "aprovado" ou "enviado" se tiver um
-- rascunho aprovado pelo CEO e conferido pelo growth. Vale para todo sinal.
create function banco_central.sinais_trava_aprovacao() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.situacao in ('aprovado', 'enviado')
     and (tg_op = 'INSERT' or new.situacao is distinct from old.situacao) then
    if tg_op = 'INSERT' or not exists (
      select 1 from banco_central.sinal_rascunhos r
      where r.sinal_id = new.id and r.status = 'aprovado'
        and r.conferido_em is not null and r.excluido_em is null) then
      raise exception 'sinal % sem rascunho aprovado pelo CEO e conferido pelo growth: não pode ficar %',
        new.id, new.situacao using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$$;

create trigger a_trava_aprovacao before insert or update of situacao on banco_central.sinais
  for each row execute function banco_central.sinais_trava_aprovacao();

-- 3. Visões comuns ------------------------------------------------------------------

create view banco_central.v_pool_icp with (security_invoker = true) as
select e.id as empresa_id, e.nome, e.dominio, e.linkedin_url, e.apollo_id, e.porte_faixa,
       e.funcionarios, e.setor, e.situacao_hubspot, e.agencia_ou_time_pr
from banco_central.empresas e
where e.icp = 'sim'
  and coalesce(e.situacao_hubspot, 'nenhuma') not in ('cliente', 'negociacao_aberta');

comment on view banco_central.v_pool_icp is 'Pool do motor de sinais: empresas marcadas como ICP (51 a 500 funcionários), fora de cliente ativo e de negociação aberta. Sem filtro de setor: o sinal vale para qualquer setor, e metade do pool ainda está sem setor (decisão de 24/11/2026).';

create view banco_central.v_sinais_ativos with (security_invoker = true) as
select s.*
from banco_central.sinais s
where s.codigo_sinal is not null
  and s.excluido_em is null
  and s.situacao not in ('descartado', 'expirado')
  and s.valido_ate >= current_date;

comment on view banco_central.v_sinais_ativos is 'Sinais do motor que contam hoje: não excluídos, fora de descartado e expirado, dentro da janela.';

create view banco_central.v_pontuacao_conta with (security_invoker = true) as
with por_sinal as (
  -- cada sinal conta uma vez por conta, mesmo que apareça em mais de uma ocorrência
  select empresa_id, codigo_sinal, max(pontos) as pontos
  from banco_central.v_sinais_ativos
  group by empresa_id, codigo_sinal
), soma as (
  select empresa_id, sum(pontos)::int as pontos_sinais,
         array_agg(codigo_sinal order by codigo_sinal) as sinais_ativos
  from por_sinal group by empresa_id
)
select e.id as empresa_id,
       coalesce(sm.pontos_sinais, 0) as pontos_sinais,
       case when e.agencia_ou_time_pr then 10 else 0 end as desconto_agencia,
       greatest(coalesce(sm.pontos_sinais, 0) - case when e.agencia_ou_time_pr then 10 else 0 end, 0) as pontos,
       case
         when greatest(coalesce(sm.pontos_sinais, 0) - case when e.agencia_ou_time_pr then 10 else 0 end, 0) >= 60 then 'quente'
         when greatest(coalesce(sm.pontos_sinais, 0) - case when e.agencia_ou_time_pr then 10 else 0 end, 0) >= 30 then 'morna'
         else 'fria'
       end as faixa,
       coalesce(sm.sinais_ativos, '{}'::text[]) as sinais_ativos,
       (po.empresa_id is not null) as no_pool
from banco_central.empresas e
left join soma sm on sm.empresa_id = e.id
left join banco_central.v_pool_icp po on po.empresa_id = e.id
where po.empresa_id is not null or sm.empresa_id is not null;

comment on view banco_central.v_pontuacao_conta is 'Pontos ativos por conta (pool e contas com sinal ativo), com a faixa: fria de 0 a 29, morna de 30 a 59, quente com 60 ou mais. Desconto de 10 pontos quando a empresa tem agência ou time de PR; o banco ainda não registra se há insatisfação. A pontuação só ordena a fila: nenhuma faixa envia sozinha.';

-- A conta da aba Performance por sinal, direto do banco: o envio é o toque
-- enviado com sinal_id; resposta só conta a humana; reunião conta marcada ou
-- realizada.
create view banco_central.v_performance_sinal with (security_invoker = true) as
with env as (
  select s.codigo_sinal, s.id as sinal_id, tq.inscricao_id, i.pessoa_id
  from banco_central.sinais s
  join banco_central.v_toques tq on tq.sinal_id = s.id and tq.envio = 'enviado'
  join banco_central.v_inscricoes i on i.id = tq.inscricao_id
  where s.codigo_sinal is not null and s.excluido_em is null
)
select s.codigo_sinal,
       max(s.pontos) as pontos_atuais,
       count(*) as sinais_detectados,
       count(*) filter (where s.situacao = 'descartado') as descartados,
       (select count(distinct coalesce(e.pessoa_id, -e.inscricao_id)) from env e where e.codigo_sinal = s.codigo_sinal) as contatos_abordados,
       (select count(distinct coalesce(e.pessoa_id, -e.inscricao_id)) from env e
         where e.codigo_sinal = s.codigo_sinal
           and exists (select 1 from banco_central.v_respostas r where r.inscricao_id = e.inscricao_id and r.tipo = 'humana')) as responderam,
       (select count(distinct coalesce(e.pessoa_id, -e.inscricao_id)) from env e
         where e.codigo_sinal = s.codigo_sinal
           and exists (select 1 from banco_central.v_reunioes ru where ru.inscricao_id = e.inscricao_id and ru.situacao in ('marcada', 'realizada'))) as reunioes
from banco_central.sinais s
where s.codigo_sinal is not null and s.excluido_em is null
group by s.codigo_sinal;

comment on view banco_central.v_performance_sinal is 'Por sinal do motor: detectados, descartados, contatos abordados (toque enviado com sinal_id), quem respondeu (resposta humana) e reuniões (marcada ou realizada). Alimenta a aba Performance por sinal.';

-- 4. Funções comuns -----------------------------------------------------------------

-- A decisão do CEO sobre um rascunho: aprovado, ajustar ou cortar, com o porquê.
create function banco_central.sinal_rascunho_revisa(p_rascunho_id bigint, p_status text, p_comentario text, p_por text)
returns text language plpgsql set search_path = '' as $$
declare v_sinal bigint; v_sit text;
begin
  if p_status not in ('aprovado', 'ajustar', 'cortar') then
    raise exception 'status de revisão inválido: %', p_status;
  end if;
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem revisou'; end if;
  perform set_config('app.usuario', p_por, true);
  select r.sinal_id, s.situacao into v_sinal, v_sit
  from banco_central.sinal_rascunhos r join banco_central.sinais s on s.id = r.sinal_id
  where r.id = p_rascunho_id and r.excluido_em is null for update of r, s;
  if v_sinal is null then raise exception 'rascunho % não existe', p_rascunho_id; end if;
  if v_sit = 'enviado' then raise exception 'sinal % já foi enviado', v_sinal; end if;
  update banco_central.sinal_rascunhos set
    status = p_status, comentario_gaba = nullif(btrim(p_comentario), ''),
    revisado_por = p_por, revisado_em = now(), conferido_por = null, conferido_em = null
  where id = p_rascunho_id;
  update banco_central.sinais set
    situacao = case p_status when 'cortar' then 'descartado' when 'ajustar' then 'ajustar' else 'em_revisao' end,
    motivo_descarte = case p_status when 'cortar' then 'decisão do CEO: ' || btrim(p_comentario) else motivo_descarte end
  where id = v_sinal;
  return (select situacao from banco_central.sinais where id = v_sinal);
end;
$$;

-- A conferência do growth: só depois dela o sinal fica "aprovado".
create function banco_central.sinal_rascunho_confere(p_rascunho_id bigint, p_por text)
returns text language plpgsql set search_path = '' as $$
declare v_sinal bigint; v_status text;
begin
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem conferiu'; end if;
  perform set_config('app.usuario', p_por, true);
  select r.sinal_id, r.status into v_sinal, v_status
  from banco_central.sinal_rascunhos r where r.id = p_rascunho_id and r.excluido_em is null for update;
  if v_status is distinct from 'aprovado' then
    raise exception 'rascunho % ainda não foi aprovado pelo CEO', p_rascunho_id;
  end if;
  update banco_central.sinal_rascunhos set conferido_por = p_por, conferido_em = now()
  where id = p_rascunho_id;
  update banco_central.sinais set situacao = 'aprovado'
  where id = v_sinal and situacao in ('em_revisao', 'rascunho', 'aprovado');
  return (select situacao from banco_central.sinais where id = v_sinal);
end;
$$;

-- Marca o sinal como enviado depois do envio manual. O toque em si é
-- registrado em toques (repositório do outbound), com o sinal_id, pela rotina.
create function banco_central.sinal_marca_enviado(p_sinal_id bigint, p_por text)
returns text language plpgsql set search_path = '' as $$
begin
  perform set_config('app.usuario', coalesce(nullif(btrim(p_por), ''), 'rotina'), true);
  update banco_central.sinais set situacao = 'enviado'
  where id = p_sinal_id and codigo_sinal is not null and situacao in ('aprovado', 'enviado');
  if not found then
    raise exception 'sinal % não está aprovado: envio não registrado', p_sinal_id;
  end if;
  return 'enviado';
end;
$$;

-- Passou da janela sem envio: expira. Devolve quantos expiraram.
create function banco_central.sinais_expira() returns integer
language plpgsql set search_path = '' as $$
declare n integer;
begin
  perform set_config('app.usuario', 'rotina do motor de sinais', true);
  update banco_central.sinais set situacao = 'expirado'
  where codigo_sinal is not null and excluido_em is null and valido_ate < current_date
    and situacao in ('novo', 'registrado', 'acompanhar', 'rascunho', 'em_revisao', 'ajustar', 'aprovado');
  get diagnostics n = row_count;
  return n;
end;
$$;

-- 5. S01: a regra de cargo ------------------------------------------------------------

create function banco_central.s01_classifica_cargo(p_cargo text)
returns table (nivel text, subarea boolean)
language sql immutable parallel safe set search_path = '' as $$
  with n as (
    -- minúsculas, sem acento, só letras e números separados por um espaço
    select btrim(regexp_replace(
             translate(lower(coalesce(p_cargo, '')),
                       'áàâãäéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ',
                       'aaaaaeeeeiiiiooooouuuucnaaaaaeeeeiiiiooooouuuucn'),
             '[^a-z0-9]+', ' ', 'g')) as t
  ), f as (
    select t,
      t ~ '\m(cmo|marketing|mkt|comunicacao|comunicacoes|communication|communications|comms|marca|marcas|brand|branding|relacoes publicas|public relations|pr|assuntos corporativos|corporate affairs|reputacao)\M' as area,
      -- não conta: abaixo de liderança, arte e criação, e cargos de conta ou projeto
      t ~ '\m(assistant|assistente|junior|jr|trainee|estagiario|estagiaria|intern|aprendiz)\M'
        or t ~ '\m(diretor|diretora) (de )?(arte|criacao)\M'
        or t ~ '\m(art|creative) director\M'
        or t ~ '\m(diretor|diretora) criativ[oa]\M'
        or t ~ '\m(account|project|community) manager\M'
        or t ~ '\mgerente de (contas|projetos|comunidade)\M' as fora,
      case
        when t ~ '\m(cmo|chief)\M' then 'c_level'
        when t ~ '\m(vp|svp|evp|vice president|vice presidente)\M' then 'vp'
        when t ~ '\m(diretor|diretora|director|directora)\M' then 'diretor'
        when t ~ '\m(head|lider|superintendente)\M'
          or t ~ '\m(marketing|communications?|comms|brand|pr) (lead|leader)\M'
          or t ~ '\m(lead|leader) (de |of )?(marketing|comunicacao|communications?|brand|marca)\M' then 'head'
        when t ~ '\m(gerente|manager|gestor|gestora)\M' then 'gerente'
      end as nv,
      t ~ '\m(product marketing|marketing de produtos?|pmm|trade marketing|marketing digital|digital marketing|performance|content|conteudo|eventos|events|crm|social media|midias sociais|redes sociais|comunicacao interna|internal communications?|endomarketing)\M' as sub
    from n
  )
  select case when area and not fora then nv end,
         case when area and not fora and nv is not null then sub end
  from f;
$$;

comment on function banco_central.s01_classifica_cargo(text) is 'Regra de cargo do S01. Devolve o nível (c_level, vp, diretor, head, gerente) quando o cargo é de liderança de marketing, comunicação ou marca, e se é de subárea (produto, trade, digital, performance, conteúdo, eventos, CRM, social, comunicação interna). Nível nulo: não conta (analista, coordenador, especialista, assistente, arte e criação, contas e projetos, ou fora da área).';

-- 6. S01: visões ------------------------------------------------------------------------

-- Quem tem cargo de liderança de marketing em cada empresa do banco, e se
-- lidera a área: c_level, vp ou diretor sem subárea lidera sempre; head,
-- gerente e subárea só lideram se a empresa não tiver ninguém acima no banco.
create view banco_central.v_lideres_marketing with (security_invoker = true) as
with p as (
  select pe.id as pessoa_id, pe.empresa_id, pe.cargo, c.nivel, c.subarea
  from banco_central.pessoas pe
  cross join lateral banco_central.s01_classifica_cargo(pe.cargo) c
  where pe.empresa_id is not null and c.nivel is not null
    and pe.excluido_motivo is null and not pe.opt_out
), topo as (
  select empresa_id, bool_or(nivel in ('c_level', 'vp', 'diretor') and not subarea) as tem_topo
  from p group by empresa_id
)
select p.pessoa_id, p.empresa_id, p.cargo, p.nivel, p.subarea,
       ((p.nivel in ('c_level', 'vp', 'diretor') and not p.subarea) or not t.tem_topo) as lidera
from p join topo t using (empresa_id);

create view banco_central.v_pool_lider_marketing with (security_invoker = true) as
select po.empresa_id,
       count(l.pessoa_id) filter (where l.lidera) as lideres,
       count(l.pessoa_id) as pessoas_com_cargo_de_lideranca,
       exists (select 1 from banco_central.responsaveis_marketing rm where rm.empresa_id = po.empresa_id) as tem_responsavel_anotado,
       (count(l.pessoa_id) filter (where l.lidera) > 0
        or exists (select 1 from banco_central.responsaveis_marketing rm where rm.empresa_id = po.empresa_id)) as lider_conhecido
from banco_central.v_pool_icp po
left join banco_central.v_lideres_marketing l on l.empresa_id = po.empresa_id
group by po.empresa_id;

comment on view banco_central.v_pool_lider_marketing is 'Uma linha por conta do pool: quantas pessoas lideram marketing ou comunicação no banco e se o líder é conhecido. Conta sem líder conhecido é a fila de levantamento do Cowork.';

-- A regra inteira do S01, sinal por sinal, com o primeiro motivo de saída.
create view banco_central.v_s01_avaliacao with (security_invoker = true) as
with abordadas as (
  -- pessoas abordadas nos últimos 180 dias: o que havia antes do repositório
  -- (abordagens e pessoa_lista) e os toques enviados do repositório
  select a.pessoa_id from banco_central.abordagens a where a.enviado_em >= now() - interval '180 days'
  union
  select i.pessoa_id from banco_central.v_toques tq join banco_central.v_inscricoes i on i.id = tq.inscricao_id
   where tq.envio = 'enviado' and tq.enviado_em >= now() - interval '180 days' and i.pessoa_id is not null
  union
  select pl.pessoa_id from banco_central.pessoa_lista pl where pl.abordado_em >= now() - interval '180 days'
  union
  select s2.pessoa_id from banco_central.sinais s2
   where s2.situacao = 'enviado' and s2.atualizado_em >= now() - interval '180 days' and s2.pessoa_id is not null
), base as (
  select s.id as sinal_id, s.pessoa_id, s.empresa_id, s.situacao, s.subtipo, s.data, s.valido_ate, s.pontos,
         s.fonte, s.fontes_extra, s.confianca, s.detalhes,
         (current_date - s.data) as dias_no_cargo,
         coalesce(s.detalhes ->> 'cargo_novo', pe.cargo) as cargo_novo,
         c.nivel, c.subarea,
         e.icp, e.situacao_hubspot,
         coalesce(pe.opt_out, false) or pe.excluido_motivo is not null as fora_por_pedido,
         (s.situacao <> 'enviado' and s.pessoa_id in (select pessoa_id from abordadas)) as abordado_180d,
         -- o que o Cowork leu vale mais que o banco, que pode estar com o líder antigo
         coalesce((s.detalhes ->> 'tem_superior')::boolean,
                  exists (select 1 from banco_central.v_lideres_marketing l
                          where l.empresa_id = s.empresa_id and l.pessoa_id <> s.pessoa_id
                            and l.nivel in ('c_level', 'vp', 'diretor') and not l.subarea)) as tem_superior,
         (select count(distinct p2.id) from banco_central.pessoas p2
           where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id
             and p2.id in (select pessoa_id from abordadas)) as outras_abordadas_na_empresa,
         coalesce(pc.pontos, 0) as pontos_conta
  from banco_central.sinais s
  join banco_central.empresas e on e.id = s.empresa_id
  left join banco_central.pessoas pe on pe.id = s.pessoa_id
  cross join lateral banco_central.s01_classifica_cargo(coalesce(s.detalhes ->> 'cargo_novo', pe.cargo)) c
  left join banco_central.v_pontuacao_conta pc on pc.empresa_id = s.empresa_id
  where s.codigo_sinal = 'S01' and s.excluido_em is null
), motivo as (
  select b.*,
    case
      when b.pessoa_id is null then 'sem_pessoa'
      when b.fora_por_pedido then 'pediu_para_nao_ser_abordado'
      when b.nivel is null then 'cargo_fora_da_regra'
      when not ((b.nivel in ('c_level', 'vp', 'diretor') and not b.subarea) or not b.tem_superior) then 'nao_lidera_a_area'
      when b.data < current_date - 90 or b.valido_ate < current_date then 'fora_da_janela_de_90_dias'
      when b.data > current_date then 'data_no_futuro'
      when b.icp is distinct from 'sim' then 'empresa_fora_do_icp_ou_sem_porte'
      when b.situacao_hubspot = 'cliente' then 'cliente_ativo'
      when b.situacao_hubspot = 'negociacao_aberta' then 'negociacao_aberta'
      when b.abordado_180d then 'abordado_nos_ultimos_180_dias'
    end as motivo_regra
  from base b
), ordem as (
  select m.*,
    row_number() over (
      partition by m.empresa_id, (m.motivo_regra is null)
      order by case m.nivel when 'c_level' then 1 when 'vp' then 2 when 'diretor' then 3 when 'head' then 4 else 5 end,
               m.subarea, m.data desc, m.sinal_id) as ordem_na_empresa
  from motivo m
)
select o.sinal_id, o.pessoa_id, o.empresa_id, o.detalhes ->> 'universo' as universo, o.situacao, o.subtipo,
       o.data, o.dias_no_cargo, o.valido_ate, o.cargo_novo, o.nivel, o.subarea, o.tem_superior,
       o.fonte, o.fontes_extra, o.confianca, o.pontos, o.pontos_conta,
       o.detalhes ->> 'tipo_troca' as tipo_troca,
       o.outras_abordadas_na_empresa, o.ordem_na_empresa,
       coalesce(o.motivo_regra,
                case when o.ordem_na_empresa + o.outras_abordadas_na_empresa > 2 then 'mais_de_2_pessoas_na_empresa' end) as motivo_fora,
       (o.motivo_regra is null and o.ordem_na_empresa + o.outras_abordadas_na_empresa <= 2) as elegivel
from ordem o;

comment on view banco_central.v_s01_avaliacao is 'A regra do S01 aplicada a cada sinal: sem opt-out, cargo de liderança, lidera a área, janela de 90 dias, empresa no ICP, fora de cliente e de negociação aberta, sem abordagem em 180 dias e no máximo 2 pessoas por empresa. motivo_fora diz o primeiro motivo de saída.';

-- A fila que vai para a planilha restrita "Fila S01". Tem dado pessoal: não
-- sai do banco para o vault, o repositório ou o chat.
create view banco_central.v_s01_fila with (security_invoker = true) as
select a.sinal_id, a.situacao, a.pontos_conta, a.data as data_evento, a.dias_no_cargo, a.valido_ate,
       e.nome as empresa, e.setor, e.porte_faixa, a.universo,
       pe.nome as pessoa, a.cargo_novo, a.nivel, a.tipo_troca, a.subtipo, a.confianca,
       a.fonte, a.fontes_extra, s.evidencia_trecho, s.evidencia_url,
       re.id as email_rascunho_id, re.versao as email_versao, re.assunto as email_assunto, re.texto as email_texto,
       re.palavras as email_palavras, re.case_usado, re.case_tipo,
       re.status as email_status, re.comentario_gaba as email_comentario_gaba, re.conferido_em as email_conferido_em,
       rl.id as linkedin_rascunho_id, rl.texto as linkedin_texto, rl.caracteres as linkedin_caracteres,
       rl.status as linkedin_status, rl.comentario_gaba as linkedin_comentario_gaba, rl.conferido_em as linkedin_conferido_em
from banco_central.v_s01_avaliacao a
join banco_central.sinais s on s.id = a.sinal_id
join banco_central.empresas e on e.id = a.empresa_id
join banco_central.pessoas pe on pe.id = a.pessoa_id
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'email' and r.excluido_em is null
                    order by r.versao desc limit 1) re on true
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'linkedin' and r.excluido_em is null
                    order by r.versao desc limit 1) rl on true
where (a.elegivel and a.situacao in ('novo', 'rascunho', 'em_revisao', 'ajustar'))
   or a.situacao in ('aprovado', 'enviado');

-- 7. S01: gravação ------------------------------------------------------------------------

-- Grava uma leitura do S01. A chave é S01|empresa|pessoa|mês de início no cargo
-- (seção 4 do contrato). Como duas fontes podem divergir em um mês, a mesma
-- pessoa na mesma empresa com datas a até 45 dias uma da outra é a mesma
-- troca: a fonte nova entra em fontes_extra e em sinal_evidencias. A data mais
-- precisa vence (post, depois período do cargo, depois estimada) e leva a
-- chave junto.
create function banco_central.s01_registra(
  p_pessoa_id bigint,
  p_empresa_id bigint,
  p_cargo_novo text,
  p_data date,
  p_fonte_da_data text,
  p_fonte text,
  p_trecho text,
  p_url text default null,
  p_cargo_anterior text default null,
  p_empresa_anterior text default null,
  p_tipo_troca text default null,
  p_subtipo text default null,
  p_tem_superior boolean default null,
  p_universo text default 'pool',
  p_carga_id bigint default null,
  p_por text default 'claude'
) returns table (sinal_id bigint, acao text)
language plpgsql set search_path = '' as $$
#variable_conflict use_column
declare
  v_id bigint;
  v_fonte text;
  v_extras text[];
  v_fdd_atual text;
  v_vence boolean;
  v_detalhes jsonb;
  v_todas text[];
  v_fdd text;
  v_ordem constant text[] := array['estimada', 'periodo_do_cargo', 'post'];
begin
  if p_pessoa_id is null or p_empresa_id is null then
    raise exception 'S01 precisa de pessoa e de empresa';
  end if;
  if p_trecho is null or btrim(p_trecho) = '' then
    raise exception 'S01 sem trecho que prove não é sinal';
  end if;
  if p_data is null or p_fonte_da_data is null or array_position(v_ordem, p_fonte_da_data) is null then
    raise exception 'S01 precisa da data do evento e da fonte da data (post, periodo_do_cargo ou estimada)';
  end if;
  if not banco_central.sinal_fonte_valida(p_fonte) then
    raise exception 'fonte fora do vocabulário do contrato: %', p_fonte;
  end if;
  if p_tipo_troca is not null and p_tipo_troca not in ('externa', 'promocao', 'lateral') then
    raise exception 'tipo_troca inválido: %', p_tipo_troca;
  end if;
  if p_subtipo is not null and p_subtipo not in
     ('mesmo_setor', 'outro_setor', 'primeira_lideranca', 'promovida_de_dentro', 'mudanca_lateral') then
    raise exception 'subtipo do S01 inválido: %', p_subtipo;
  end if;
  if p_universo not in ('pool', 'busca_salva') then
    raise exception 'universo inválido: %', p_universo;
  end if;

  perform set_config('app.usuario', p_por, true);

  -- duas rotinas gravando a mesma pessoa ao mesmo tempo esperam uma pela outra
  perform pg_advisory_xact_lock(hashtextextended('s01:' || p_pessoa_id || ':' || p_empresa_id, 0));

  v_detalhes := jsonb_strip_nulls(jsonb_build_object(
    'cargo_novo', p_cargo_novo, 'cargo_anterior', p_cargo_anterior,
    'empresa_anterior', p_empresa_anterior, 'tipo_troca', p_tipo_troca,
    'tem_superior', p_tem_superior, 'universo', p_universo,
    'data_inicio_cargo', p_data, 'fonte_da_data', p_fonte_da_data));

  select s.id, s.fonte, s.fontes_extra, s.detalhes ->> 'fonte_da_data'
    into v_id, v_fonte, v_extras, v_fdd_atual
  from banco_central.sinais s
  where s.codigo_sinal = 'S01' and s.pessoa_id = p_pessoa_id and s.empresa_id = p_empresa_id
    and s.excluido_em is null and abs(s.data - p_data) <= 45
  order by abs(s.data - p_data), s.id
  limit 1;

  if v_id is null then
    insert into banco_central.sinais as s
      (pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca,
       evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup,
       criado_por, carga_id)
    values
      (p_pessoa_id, p_empresa_id, 'troca_cargo', p_cargo_novo, p_data, p_fonte, 'S01', p_subtipo,
       case when p_fonte_da_data = 'estimada' then 'inferido' else 'dito' end,
       case p_fonte_da_data when 'post' then 'alta' when 'periodo_do_cargo' then 'media' else 'baixa' end,
       p_url, p_trecho, v_detalhes, 20, p_data + 90, 'novo',
       'S01|' || p_empresa_id || '|' || p_pessoa_id || '|' || to_char(p_data, 'YYYY-MM'),
       p_por, p_carga_id)
    returning s.id into v_id;
    acao := 'novo';
  else
    v_vence := array_position(v_ordem, p_fonte_da_data) > coalesce(array_position(v_ordem, v_fdd_atual), 0);
    v_todas := (select array_agg(distinct f order by f) from unnest(v_extras || v_fonte || p_fonte) f);
    v_fdd := case when v_vence then p_fonte_da_data else v_fdd_atual end;
    update banco_central.sinais s set
      fonte = case when v_vence then p_fonte else s.fonte end,
      fontes_extra = array_remove(v_todas, case when v_vence then p_fonte else s.fonte end),
      -- o que já estava gravado vale; a fonte nova só completa, e a data nova só entra se vencer
      detalhes = case when v_vence
                   then (v_detalhes || s.detalhes) || jsonb_build_object('data_inicio_cargo', p_data, 'fonte_da_data', p_fonte_da_data)
                   else v_detalhes || s.detalhes end,
      subtipo = coalesce(s.subtipo, p_subtipo),
      data = case when v_vence then p_data else s.data end,
      valido_ate = case when v_vence then p_data + 90 else s.valido_ate end,
      evidencia_trecho = case when v_vence then p_trecho else s.evidencia_trecho end,
      evidencia_url = case when v_vence then p_url else s.evidencia_url end,
      chave_dedup = case when v_vence
                      then 'S01|' || p_empresa_id || '|' || p_pessoa_id || '|' || to_char(p_data, 'YYYY-MM')
                      else s.chave_dedup end,
      classificacao_origem = case when v_fdd = 'estimada' then 'inferido' else 'dito' end,
      -- duas fontes ou o post: alta
      confianca = case when v_fdd = 'post' or cardinality(v_todas) >= 2 then 'alta'
                       when v_fdd = 'periodo_do_cargo' then 'media' else 'baixa' end
    where s.id = v_id;
    acao := 'fundido';
  end if;

  insert into banco_central.sinal_evidencias (sinal_id, fonte, url, trecho, data_lida, fonte_da_data, carga_id, criado_por)
  values (v_id, p_fonte, p_url, p_trecho, p_data, p_fonte_da_data, p_carga_id, p_por)
  on conflict (sinal_id, fonte, coalesce(url, '')) where excluido_em is null do update
    set trecho = excluded.trecho, data_lida = excluded.data_lida, fonte_da_data = excluded.fonte_da_data,
        carga_id = excluded.carga_id, coletado_em = now();

  sinal_id := v_id;
  return next;
end;
$$;

-- 8. Privilégios --------------------------------------------------------------------------

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all sequences in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
