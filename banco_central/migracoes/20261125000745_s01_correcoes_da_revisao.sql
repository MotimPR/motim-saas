-- Motor de sinais, correções da revisão do PR 24 (24/11/2026).
-- Nome no Supabase: s01_correcoes_da_revisao
--
-- Vem depois de motor_sinais_base_e_s01 (20261124214449), de
-- s01_carga_e_classificacao (20261124214625) e das cinco migrações do
-- repositório (a última, repositorio_5_correcoes_da_revisao, 20261124222930).
-- As duas primeiras já estão aplicadas; por isso a correção vem aqui, e não
-- nelas. Não há sinal do motor nem rascunho no banco (0 linhas em 24/11/2026).
--
-- Itens da revisão, pelo número do comentário no PR:
--    1. chave_dedup: única só entre os sinais não excluídos; leitura de troca
--       que alguém já apagou não é recriada.
--    2. a chave não colide mais na troca de mês da deduplicação.
--    3. a regra de 2 pessoas por empresa conta só os candidatos, e à parte quem
--       já foi abordado.
--    4. opt-out, pedido de exclusão, sinal vencido e sinal fora da regra não
--       passam por aprovação, conferência nem envio; a fila mostra o motivo.
--    5. texto, assunto ou canal alterado devolve o rascunho a pendente; quem
--       confere não é quem aprovou; rascunho nasce pendente.
--    6. aprovação por canal (decisão do growth em 24/11/2026): cada canal sai
--       só com o próprio rascunho aprovado e conferido, e o envio diz qual
--       rascunho saiu e em qual toque.
--    7. a pontuação do S01 só soma sinal que passa na regra; a carga não grava
--       sinal de cargo fora da regra.
--    8. a carga casa a empresa pela página exata do LinkedIn; pelo nome, só se
--       a página não divergir, e nunca grava a página nesse caso.
--    9. a carga pula, sem gravar nada, a pessoa com opt-out ou pedido de exclusão.
--   10. sem leitura de "tem alguém acima", líder antigo no banco não tira o
--       novo da fila: o caso vai marcado para conferência.
--   11. registros_fonte não duplica na recarga.
--   12. post distante não vira outro sinal; post sem data legível confirma a troca.
--   13. post_link e observacao não ficam em registros_fonte.dados.
--   14. "pr" solto não conta mais como área (Paraná); "chefe de marketing" conta.
--   19. a avaliação procura o superior só na empresa do sinal.
--
-- Decisões do growth em 24/11/2026, além da revisão:
--   - quando a leitura traz o perfil público de quem entrou pelo endereço do
--     Sales Navigator, a carga troca a chave na mesma pessoa;
--   - linha sem data de início usa o "N meses no cargo" do trecho, como data
--     estimada (o mês; medido em 42 linhas da coleta de 24/11: "3 meses" é o
--     mês de dois meses atrás).
--
-- O que não faz: não envia nada, não gasta crédito e não mexe nas tabelas do
-- repositório do outbound (sinal_rascunhos.toque_id aponta para toques, sem
-- alterar toques).
--
-- Arquivo: banco_central/migracoes/<versão do Supabase>_s01_correcoes_da_revisao.sql

-- 1. Chave de deduplicação ---------------------------------------------------------

alter table banco_central.sinais drop constraint sinais_chave_dedup_key;
create unique index sinais_chave_dedup_key on banco_central.sinais (chave_dedup) where excluido_em is null;

comment on column banco_central.sinais.chave_dedup is 'Identidade da ocorrência (seção 4 do contrato). S01: S01|empresa|pessoa|mês de início no cargo. Única entre os sinais não excluídos: quem usar on conflict precisa repetir o filtro (on conflict (chave_dedup) where excluido_em is null).';

-- 2. Rascunhos: envio por canal e travas -------------------------------------------

alter table banco_central.sinal_rascunhos
  add column enviado_em timestamp with time zone,
  add column enviado_por text,
  add column toque_id bigint references banco_central.toques(id) on delete set null,
  -- quem confere não é quem aprovou
  add constraint sinal_rascunhos_duas_pessoas_check check (
    conferido_por is null or revisado_por is null or lower(btrim(conferido_por)) <> lower(btrim(revisado_por))),
  -- só sai o rascunho aprovado e conferido
  add constraint sinal_rascunhos_envio_check check (
    enviado_em is null or (status = 'aprovado' and conferido_em is not null and enviado_por is not null));

comment on column banco_central.sinal_rascunhos.enviado_em is 'Quando este rascunho saiu, registrado por sinal_marca_enviado depois do envio manual. A aprovação é por canal: o e-mail aprovado não libera o convite do LinkedIn.';
comment on column banco_central.sinal_rascunhos.toque_id is 'O toque do repositório do outbound em que este rascunho saiu.';

-- Rascunho nasce pendente. Mudar texto, assunto ou canal desfaz a aprovação e a
-- conferência. Rascunho que já saiu não muda.
create function banco_central.sinal_rascunhos_trava() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'pendente' or new.revisado_em is not null or new.conferido_em is not null or new.enviado_em is not null then
      raise exception 'rascunho nasce pendente: a aprovação, a conferência e o envio entram pelas funções do motor'
        using errcode = 'check_violation';
    end if;
  elsif (new.texto, new.assunto, new.canal) is distinct from (old.texto, old.assunto, old.canal) then
    if old.enviado_em is not null then
      raise exception 'rascunho % já saiu: o texto enviado não muda', old.id using errcode = 'check_violation';
    end if;
    new.status := 'pendente';
    new.revisado_por := null; new.revisado_em := null;
    new.conferido_por := null; new.conferido_em := null;
  end if;
  return new;
end;
$$;

create trigger a_trava_revisao before insert or update on banco_central.sinal_rascunhos
  for each row execute function banco_central.sinal_rascunhos_trava();

-- A situação do sinal sai dos rascunhos, olhando a última versão de cada canal:
-- aprovado quando ao menos um canal está aprovado e conferido; ajustar quando o
-- CEO pediu ajuste; em_revisao enquanto falta a conferência ou a nova leitura do
-- CEO; descartado quando todos os canais foram cortados. Não mexe em sinal
-- enviado, expirado, descartado, registrado ou em acompanhar.
create function banco_central.sinal_situacao_recalcula(p_sinal_id bigint) returns text
language plpgsql set search_path = '' as $$
declare
  v_sit text; v_nova text;
  n int; n_prontos int; n_aprovados int; n_ajustar int; n_pendentes int; n_cortar int; v_porque text;
begin
  select s.situacao into v_sit from banco_central.sinais s where s.id = p_sinal_id for update;
  if v_sit is null or v_sit in ('enviado', 'expirado', 'descartado', 'registrado', 'acompanhar') then
    return v_sit;
  end if;
  with u as (
    select distinct on (r.canal) r.status, r.conferido_em, r.comentario_gaba
    from banco_central.sinal_rascunhos r
    where r.sinal_id = p_sinal_id and r.excluido_em is null
    order by r.canal, r.versao desc
  )
  select count(*), count(*) filter (where status = 'aprovado' and conferido_em is not null),
         count(*) filter (where status = 'aprovado' and conferido_em is null),
         count(*) filter (where status = 'ajustar'), count(*) filter (where status = 'pendente'),
         count(*) filter (where status = 'cortar'),
         string_agg(btrim(comentario_gaba), '; ') filter (where status = 'cortar')
    into n, n_prontos, n_aprovados, n_ajustar, n_pendentes, n_cortar, v_porque
  from u;
  v_nova := case
    when n = 0 then case when v_sit in ('rascunho', 'em_revisao', 'ajustar', 'aprovado') then 'novo' else v_sit end
    when n_prontos > 0 then 'aprovado'
    when n_ajustar > 0 then 'ajustar'
    when n_aprovados > 0 then 'em_revisao'
    when n_pendentes > 0 then case when v_sit in ('em_revisao', 'ajustar', 'aprovado') then 'em_revisao' else 'rascunho' end
    when n_cortar = n then 'descartado'
    else v_sit end;
  if v_nova is distinct from v_sit then
    update banco_central.sinais set
      situacao = v_nova,
      motivo_descarte = case when v_nova = 'descartado' then 'decisão do CEO: ' || coalesce(v_porque, 'sem comentário') else motivo_descarte end
    where id = p_sinal_id;
  end if;
  return v_nova;
end;
$$;

create function banco_central.sinal_rascunhos_recalcula() returns trigger
language plpgsql set search_path = '' as $$
begin
  perform banco_central.sinal_situacao_recalcula(new.sinal_id);
  return null;
end;
$$;

create trigger d_situacao_do_sinal after insert or update on banco_central.sinal_rascunhos
  for each row execute function banco_central.sinal_rascunhos_recalcula();

-- 3. S01: regra de cargo -----------------------------------------------------------

-- "pr" solto saiu da área: pegava Paraná ("Gerente Regional PR/SC"). Conta só
-- junto do nível ("Head of PR", "PR Manager"). "Chefe de marketing", como o
-- Sales Navigator mostra em português, vale como head.
create or replace function banco_central.s01_classifica_cargo(p_cargo text)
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
      t ~ '\m(cmo|marketing|mkt|comunicacao|comunicacoes|communication|communications|comms|marca|marcas|brand|branding|relacoes publicas|public relations|assuntos corporativos|corporate affairs|reputacao)\M'
        or t ~ '\m(head|diretor|diretora|director|gerente|manager|vp|lider|lead|chefe) (de |of )?(pr|rp)\M'
        or t ~ '\m(pr|rp) (manager|director|lead|leader|head)\M' as area,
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
        when t ~ '\m(head|lider|superintendente|chefe)\M'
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

-- 4. S01: avaliação, pontuação e fila ----------------------------------------------

drop view banco_central.v_s01_fila;
drop view banco_central.v_s01_avaliacao;

-- A regra inteira do S01, sinal por sinal, com o primeiro motivo de saída.
-- Não lê a pontuação da conta (a pontuação é que lê esta visão).
create view banco_central.v_s01_avaliacao with (security_invoker = true) as
with abordadas as (
  -- pessoas abordadas nos últimos 180 dias: o que havia antes do repositório
  -- (abordagens e pessoa_lista), os toques enviados do repositório e os sinais
  -- enviados. sinal_id diz de qual sinal veio o envio, para o próprio sinal não
  -- se barrar.
  select a.pessoa_id, null::bigint as sinal_id from banco_central.abordagens a where a.enviado_em >= now() - interval '180 days'
  union
  select i.pessoa_id, tq.sinal_id from banco_central.v_toques tq join banco_central.v_inscricoes i on i.id = tq.inscricao_id
   where tq.envio = 'enviado' and tq.enviado_em >= now() - interval '180 days' and i.pessoa_id is not null
  union
  select pl.pessoa_id, null::bigint from banco_central.pessoa_lista pl where pl.abordado_em >= now() - interval '180 days'
  union
  select s2.pessoa_id, s2.id from banco_central.sinais s2
   where s2.situacao = 'enviado' and s2.excluido_em is null and s2.atualizado_em >= now() - interval '180 days' and s2.pessoa_id is not null
), base as (
  select s.id as sinal_id, s.pessoa_id, s.empresa_id, s.situacao, s.subtipo, s.data, s.valido_ate, s.pontos,
         s.fonte, s.fontes_extra, s.confianca, s.detalhes,
         (current_date - s.data) as dias_no_cargo,
         coalesce(s.detalhes ->> 'cargo_novo', pe.cargo) as cargo_novo,
         c.nivel, c.subarea,
         e.icp, e.situacao_hubspot,
         coalesce(pe.opt_out, false) or pe.excluido_motivo is not null as fora_por_pedido,
         (s.situacao <> 'enviado'
          and exists (select 1 from abordadas a where a.pessoa_id = s.pessoa_id and a.sinal_id is distinct from s.id)) as abordado_180d,
         (s.detalhes ->> 'tem_superior')::boolean as superior_lido,
         sup.no_banco as superior_no_banco, sup.recente as superior_recente,
         (select count(distinct a.pessoa_id) from abordadas a join banco_central.pessoas p2 on p2.id = a.pessoa_id
           where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id) as outras_abordadas_na_empresa
  from banco_central.sinais s
  join banco_central.empresas e on e.id = s.empresa_id
  left join banco_central.pessoas pe on pe.id = s.pessoa_id
  cross join lateral banco_central.s01_classifica_cargo(coalesce(s.detalhes ->> 'cargo_novo', pe.cargo)) c
  -- quem está acima, só na empresa do sinal. "Recente" é quem começou na empresa
  -- de 90 dias antes do sinal para cá: esse está lá de fato. Líder mais antigo
  -- ou sem data pode ser justamente quem saiu.
  cross join lateral (
    select count(*) > 0 as no_banco,
           coalesce(bool_or(exists (
             select 1 from banco_central.vinculos v
              where v.pessoa_id = p2.id and v.empresa_id = s.empresa_id and v.atual and v.inicio >= s.data - 90)), false) as recente
    from banco_central.pessoas p2
    cross join lateral banco_central.s01_classifica_cargo(p2.cargo) c2
    where p2.empresa_id = s.empresa_id and p2.id <> s.pessoa_id
      and c2.nivel in ('c_level', 'vp', 'diretor') and not c2.subarea
      and p2.excluido_motivo is null and not p2.opt_out
  ) sup
  where s.codigo_sinal = 'S01' and s.excluido_em is null
), regra as (
  select b.*,
    -- o que o Cowork leu vale; sem leitura, só o superior recente tira da fila
    coalesce(b.superior_lido, b.superior_recente) as tem_superior,
    (b.nivel in ('c_level', 'vp', 'diretor') and not b.subarea) as topo
  from base b
), motivo as (
  select r.*,
    (r.superior_lido is null and r.superior_no_banco and not r.superior_recente and r.nivel is not null and not r.topo) as conferir_lideranca,
    case
      when r.pessoa_id is null then 'sem_pessoa'
      when r.fora_por_pedido then 'pediu_para_nao_ser_abordado'
      when r.situacao = 'descartado' then 'descartado'
      when r.nivel is null then 'cargo_fora_da_regra'
      when not (r.topo or not r.tem_superior) then 'nao_lidera_a_area'
      when r.data < current_date - 90 or r.valido_ate < current_date or r.situacao = 'expirado' then 'fora_da_janela_de_90_dias'
      when r.data > current_date then 'data_no_futuro'
      when r.icp is distinct from 'sim' then 'empresa_fora_do_icp_ou_sem_porte'
      when r.situacao_hubspot = 'cliente' then 'cliente_ativo'
      when r.situacao_hubspot = 'negociacao_aberta' then 'negociacao_aberta'
      when r.abordado_180d then 'abordado_nos_ultimos_180_dias'
    end as motivo_regra
  from regra r
), ordem as (
  select m.*,
    (m.motivo_regra is null and m.situacao <> 'enviado') as candidato,
    -- a vez na empresa só entre os candidatos; quem já foi abordado conta à parte
    row_number() over (
      partition by m.empresa_id, (m.motivo_regra is null and m.situacao <> 'enviado')
      order by case m.nivel when 'c_level' then 1 when 'vp' then 2 when 'diretor' then 3 when 'head' then 4 else 5 end,
               m.subarea, m.data desc, m.sinal_id) as ordem_na_empresa
  from motivo m
)
select o.sinal_id, o.pessoa_id, o.empresa_id, o.detalhes ->> 'universo' as universo, o.situacao, o.subtipo,
       o.data, o.dias_no_cargo, o.valido_ate, o.cargo_novo, o.nivel, o.subarea, o.tem_superior, o.conferir_lideranca,
       o.fonte, o.fontes_extra, o.confianca, o.pontos,
       o.detalhes ->> 'tipo_troca' as tipo_troca,
       o.outras_abordadas_na_empresa,
       case when o.candidato then o.ordem_na_empresa end as ordem_na_empresa,
       coalesce(o.motivo_regra,
                case when o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa > 2 then 'mais_de_2_pessoas_na_empresa' end) as motivo_fora,
       (o.candidato and o.ordem_na_empresa + o.outras_abordadas_na_empresa <= 2) as elegivel,
       -- soma pontos na conta: a troca vale como "por que agora" mesmo com a
       -- pessoa já abordada ou sendo a terceira da empresa
       (o.situacao <> 'acompanhar'
        and coalesce(o.motivo_regra, '') in ('', 'cliente_ativo', 'negociacao_aberta', 'abordado_nos_ultimos_180_dias')) as pontua
from ordem o;

comment on view banco_central.v_s01_avaliacao is 'A regra do S01 aplicada a cada sinal: sem opt-out, cargo de liderança, lidera a área, janela de 90 dias, empresa no ICP, fora de cliente e de negociação aberta, sem abordagem em 180 dias e no máximo 2 pessoas por empresa (os candidatos em ordem de nível, mais quem já foi abordado). motivo_fora diz o primeiro motivo de saída; conferir_lideranca marca o head ou gerente que tem um líder mais antigo no banco sem leitura de quem está acima; pontua diz se o sinal soma na pontuação da conta.';

-- A pontuação do S01 só soma o sinal que passa na regra (item 7 da revisão).
create or replace view banco_central.v_pontuacao_conta with (security_invoker = true) as
with por_sinal as (
  -- cada sinal conta uma vez por conta, mesmo que apareça em mais de uma ocorrência
  select a.empresa_id, a.codigo_sinal, max(a.pontos) as pontos
  from banco_central.v_sinais_ativos a
  where a.codigo_sinal <> 'S01'
     or exists (select 1 from banco_central.v_s01_avaliacao v where v.sinal_id = a.id and v.pontua)
  group by a.empresa_id, a.codigo_sinal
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

comment on view banco_central.v_pontuacao_conta is 'Pontos ativos por conta (pool e contas com sinal ativo), com a faixa: fria de 0 a 29, morna de 30 a 59, quente com 60 ou mais. O S01 só soma quando passa na regra (v_s01_avaliacao.pontua). Desconto de 10 pontos quando a empresa tem agência ou time de PR; o banco ainda não registra se há insatisfação. A pontuação só ordena a fila: nenhuma faixa envia sozinha.';

-- A fila que vai para a planilha restrita "Fila S01". Tem dado pessoal: não
-- sai do banco para o vault, o repositório ou o chat. Aprovado só aparece se
-- continua passando na regra; enviado fica como registro.
create view banco_central.v_s01_fila with (security_invoker = true) as
select a.sinal_id, a.situacao, coalesce(pc.pontos, 0) as pontos_conta, a.data as data_evento, a.dias_no_cargo, a.valido_ate,
       e.nome as empresa, e.setor, e.porte_faixa, a.universo,
       pe.nome as pessoa, a.cargo_novo, a.nivel, a.tipo_troca, a.subtipo, a.confianca,
       a.fonte, a.fontes_extra, s.evidencia_trecho, s.evidencia_url,
       a.motivo_fora, a.conferir_lideranca,
       s.detalhes ->> 'empresa_casada_por' as empresa_casada_por,
       s.detalhes ->> 'grau_ceo' as grau_ceo,
       re.id as email_rascunho_id, re.versao as email_versao, re.assunto as email_assunto, re.texto as email_texto,
       re.palavras as email_palavras, re.case_usado, re.case_tipo,
       re.status as email_status, re.comentario_gaba as email_comentario_gaba, re.conferido_em as email_conferido_em,
       (re.status = 'aprovado' and re.conferido_em is not null) as email_pronto, re.enviado_em as email_enviado_em,
       rl.id as linkedin_rascunho_id, rl.texto as linkedin_texto, rl.caracteres as linkedin_caracteres,
       rl.status as linkedin_status, rl.comentario_gaba as linkedin_comentario_gaba, rl.conferido_em as linkedin_conferido_em,
       (rl.status = 'aprovado' and rl.conferido_em is not null) as linkedin_pronto, rl.enviado_em as linkedin_enviado_em
from banco_central.v_s01_avaliacao a
join banco_central.sinais s on s.id = a.sinal_id
join banco_central.empresas e on e.id = a.empresa_id
join banco_central.pessoas pe on pe.id = a.pessoa_id
left join banco_central.v_pontuacao_conta pc on pc.empresa_id = a.empresa_id
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'email' and r.excluido_em is null
                    order by r.versao desc limit 1) re on true
left join lateral (select r.* from banco_central.sinal_rascunhos r
                    where r.sinal_id = a.sinal_id and r.canal = 'linkedin' and r.excluido_em is null
                    order by r.versao desc limit 1) rl on true
where (a.elegivel and a.situacao in ('novo', 'rascunho', 'em_revisao', 'ajustar', 'aprovado'))
   or a.situacao = 'enviado';

-- 5. Aprovação, conferência e envio ------------------------------------------------

-- Por que um sinal não pode ser aprovado, conferido nem enviado agora. Nulo: pode.
create function banco_central.sinal_bloqueio(p_sinal_id bigint) returns text
language sql stable set search_path = '' as $$
  select case
    when s.id is null then 'o sinal não existe'
    when s.excluido_em is not null then 'o sinal foi excluído'
    when coalesce(pe.opt_out, false) or pe.excluido_motivo is not null then 'a pessoa pediu para não ser abordada'
    when s.valido_ate < current_date then 'o sinal venceu em ' || to_char(s.valido_ate, 'DD/MM/YYYY')
    when s.situacao in ('descartado', 'expirado', 'acompanhar', 'registrado') then 'o sinal está como ' || s.situacao
    when s.codigo_sinal = 'S01' then
      (select 'fora da regra do S01: ' || a.motivo_fora from banco_central.v_s01_avaliacao a
        where a.sinal_id = s.id and a.motivo_fora is not null)
  end
  from (select p_sinal_id as id) x
  left join banco_central.sinais s on s.id = x.id
  left join banco_central.pessoas pe on pe.id = s.pessoa_id;
$$;

comment on function banco_central.sinal_bloqueio(bigint) is 'O motivo que impede aprovar, conferir ou registrar o envio de um sinal: excluído, opt-out ou pedido de exclusão da pessoa, vencido, fora de fila ou, no S01, fora da regra. Nulo quando pode seguir.';

-- A decisão do CEO sobre um rascunho: aprovado, ajustar ou cortar, com o porquê.
-- Vale para o canal daquele rascunho. A situação do sinal sai dos rascunhos.
create or replace function banco_central.sinal_rascunho_revisa(p_rascunho_id bigint, p_status text, p_comentario text, p_por text)
returns text language plpgsql set search_path = '' as $$
declare v_sinal bigint; v_enviado timestamptz; v_bloqueio text;
begin
  if p_status not in ('aprovado', 'ajustar', 'cortar') then
    raise exception 'status de revisão inválido: %', p_status;
  end if;
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem revisou'; end if;
  perform set_config('app.usuario', p_por, true);
  select r.sinal_id, r.enviado_em into v_sinal, v_enviado
  from banco_central.sinal_rascunhos r join banco_central.sinais s on s.id = r.sinal_id
  where r.id = p_rascunho_id and r.excluido_em is null for update of r, s;
  if v_sinal is null then raise exception 'rascunho % não existe', p_rascunho_id; end if;
  if v_enviado is not null then raise exception 'rascunho % já saiu', p_rascunho_id; end if;
  if p_status = 'aprovado' then
    v_bloqueio := banco_central.sinal_bloqueio(v_sinal);
    if v_bloqueio is not null then
      raise exception 'rascunho % não pode ser aprovado: %', p_rascunho_id, v_bloqueio;
    end if;
  end if;
  update banco_central.sinal_rascunhos set
    status = p_status, comentario_gaba = nullif(btrim(p_comentario), ''),
    revisado_por = p_por, revisado_em = now(), conferido_por = null, conferido_em = null
  where id = p_rascunho_id;
  return (select situacao from banco_central.sinais where id = v_sinal);
end;
$$;

-- A conferência do growth: só depois dela o canal fica pronto e o sinal, "aprovado".
create or replace function banco_central.sinal_rascunho_confere(p_rascunho_id bigint, p_por text)
returns text language plpgsql set search_path = '' as $$
declare v_sinal bigint; v_status text; v_revisor text; v_bloqueio text;
begin
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem conferiu'; end if;
  perform set_config('app.usuario', p_por, true);
  select r.sinal_id, r.status, r.revisado_por into v_sinal, v_status, v_revisor
  from banco_central.sinal_rascunhos r where r.id = p_rascunho_id and r.excluido_em is null for update;
  if v_status is distinct from 'aprovado' then
    raise exception 'rascunho % ainda não foi aprovado pelo CEO', p_rascunho_id;
  end if;
  if lower(btrim(v_revisor)) = lower(btrim(p_por)) then
    raise exception 'quem confere não pode ser quem aprovou o rascunho %', p_rascunho_id;
  end if;
  v_bloqueio := banco_central.sinal_bloqueio(v_sinal);
  if v_bloqueio is not null then
    raise exception 'rascunho % não pode ser conferido: %', p_rascunho_id, v_bloqueio;
  end if;
  update banco_central.sinal_rascunhos set conferido_por = p_por, conferido_em = now()
  where id = p_rascunho_id;
  return (select situacao from banco_central.sinais where id = v_sinal);
end;
$$;

-- Registra que um rascunho saiu, depois do envio manual: diz qual rascunho e,
-- quando houver, em qual toque do repositório. Só passa o rascunho aprovado e
-- conferido daquele canal, na última versão. Chamar de novo para o mesmo rascunho
-- não muda nada.
drop function banco_central.sinal_marca_enviado(bigint, text);

create function banco_central.sinal_marca_enviado(p_sinal_id bigint, p_rascunho_id bigint, p_por text, p_toque_id bigint default null)
returns text language plpgsql set search_path = '' as $$
declare r record; v_bloqueio text; v_toque_sinal bigint;
begin
  if p_por is null or btrim(p_por) = '' then raise exception 'falta quem enviou'; end if;
  perform set_config('app.usuario', p_por, true);
  select x.id, x.sinal_id, x.canal, x.versao, x.status, x.conferido_em, x.enviado_em into r
  from banco_central.sinal_rascunhos x join banco_central.sinais s on s.id = x.sinal_id
  where x.id = p_rascunho_id and x.excluido_em is null and s.codigo_sinal is not null for update of x, s;
  if r.id is null or r.sinal_id <> p_sinal_id then
    raise exception 'o rascunho % não é do sinal %: envio não registrado', p_rascunho_id, p_sinal_id;
  end if;
  if r.enviado_em is not null then return 'enviado'; end if;
  if r.status <> 'aprovado' or r.conferido_em is null then
    raise exception 'o rascunho % (%) não está aprovado pelo CEO e conferido pelo growth: envio não registrado', p_rascunho_id, r.canal;
  end if;
  if exists (select 1 from banco_central.sinal_rascunhos y
              where y.sinal_id = r.sinal_id and y.canal = r.canal and y.excluido_em is null and y.versao > r.versao) then
    raise exception 'o rascunho % (%) tem versão mais nova: envio não registrado', p_rascunho_id, r.canal;
  end if;
  v_bloqueio := banco_central.sinal_bloqueio(p_sinal_id);
  if v_bloqueio is not null then
    raise exception 'sinal %: envio não registrado, %', p_sinal_id, v_bloqueio;
  end if;
  if p_toque_id is not null then
    select t.sinal_id into v_toque_sinal from banco_central.toques t where t.id = p_toque_id;
    if not found then raise exception 'o toque % não existe', p_toque_id; end if;
    if v_toque_sinal is not null and v_toque_sinal <> p_sinal_id then
      raise exception 'o toque % é de outro sinal (%)', p_toque_id, v_toque_sinal;
    end if;
  end if;
  update banco_central.sinal_rascunhos set enviado_em = now(), enviado_por = p_por, toque_id = p_toque_id
  where id = p_rascunho_id;
  update banco_central.sinais set situacao = 'enviado'
  where id = p_sinal_id and situacao in ('aprovado', 'enviado');
  if not found then
    raise exception 'sinal % não está aprovado: envio não registrado', p_sinal_id;
  end if;
  return 'enviado';
end;
$$;

comment on function banco_central.sinal_marca_enviado(bigint, bigint, text, bigint) is 'Registra, depois do envio manual, qual rascunho saiu (e em qual toque). A aprovação é por canal: só passa o rascunho aprovado pelo CEO e conferido pelo growth. Recusa opt-out, pedido de exclusão, sinal vencido e sinal fora da regra. O banco não envia nada.';

-- 6. S01: gravação -----------------------------------------------------------------

-- Grava uma leitura do S01. A chave é S01|empresa|pessoa|mês de início no cargo.
-- A mesma pessoa na mesma empresa com datas a até 45 dias uma da outra é a mesma
-- troca; o sinal que já tem a chave do mês da leitura vem antes do mais próximo,
-- e por isso a chave nunca colide quando a data mais precisa muda o mês. Troca
-- que alguém apagou (sinal excluído) não é recriada: acao volta 'excluido_antes'
-- e sinal_id, nulo.
create or replace function banco_central.s01_registra(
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
  v_chave text;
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

  v_chave := 'S01|' || p_empresa_id || '|' || p_pessoa_id || '|' || to_char(p_data, 'YYYY-MM');
  v_detalhes := jsonb_strip_nulls(jsonb_build_object(
    'cargo_novo', p_cargo_novo, 'cargo_anterior', p_cargo_anterior,
    'empresa_anterior', p_empresa_anterior, 'tipo_troca', p_tipo_troca,
    'tem_superior', p_tem_superior, 'universo', p_universo,
    'data_inicio_cargo', p_data, 'fonte_da_data', p_fonte_da_data));

  select s.id, s.fonte, s.fontes_extra, s.detalhes ->> 'fonte_da_data'
    into v_id, v_fonte, v_extras, v_fdd_atual
  from banco_central.sinais s
  where s.codigo_sinal = 'S01' and s.pessoa_id = p_pessoa_id and s.empresa_id = p_empresa_id
    and s.excluido_em is null and (s.chave_dedup = v_chave or abs(s.data - p_data) <= 45)
  order by (s.chave_dedup = v_chave) desc, abs(s.data - p_data), s.id
  limit 1;

  if v_id is null and exists (
       select 1 from banco_central.sinais s
        where s.codigo_sinal = 'S01' and s.pessoa_id = p_pessoa_id and s.empresa_id = p_empresa_id
          and s.excluido_em is not null and (s.chave_dedup = v_chave or abs(s.data - p_data) <= 45)) then
    sinal_id := null; acao := 'excluido_antes';
    return next;
    return;
  end if;

  if v_id is null then
    insert into banco_central.sinais as s
      (pessoa_id, empresa_id, tipo, valor, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca,
       evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup,
       criado_por, carga_id)
    values
      (p_pessoa_id, p_empresa_id, 'troca_cargo', p_cargo_novo, p_data, p_fonte, 'S01', p_subtipo,
       case when p_fonte_da_data = 'estimada' then 'inferido' else 'dito' end,
       case p_fonte_da_data when 'post' then 'alta' when 'periodo_do_cargo' then 'media' else 'baixa' end,
       p_url, p_trecho, v_detalhes, 20, p_data + 90, 'novo', v_chave, p_por, p_carga_id)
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
      -- nenhum outro sinal vivo tem v_chave: se tivesse, teria sido o escolhido
      chave_dedup = case when v_vence then v_chave else s.chave_dedup end,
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

-- 7. S01: carga da coleta ----------------------------------------------------------

-- A página da empresa no LinkedIn, normalizada, para comparar por igualdade.
create function banco_central.s01_slug_empresa(p_url text) returns text
language sql immutable set search_path = '' as $$
  select banco_central.slug_pct(substring(p_url from '/(?:company|school|showcase)/([^/?#]+)'));
$$;

-- Sem data de início na leitura: o mês sai do "N meses no cargo" do cartão,
-- contado a partir do dia da leitura. O LinkedIn conta o mês de início e o mês
-- atual ("3 meses" em novembro é setembro). Devolve o dia 1 do mês.
create function banco_central.s01_data_estimada(p_trecho text, p_lido_em text) returns date
language plpgsql stable set search_path = '' as $$
declare
  t text := lower(coalesce(p_trecho, ''));
  m text[];
  n int;
  v_base date := coalesce(banco_central.s01_data_inicio(p_lido_em), current_date);
begin
  m := regexp_match(t, '(?:(\d+)\s*anos?\s*(?:e\s*)?)?(\d+)\s*m[eê]s(?:es)?\s+no cargo');
  if m is not null then
    n := coalesce(m[1], '0')::int * 12 + m[2]::int;
  else
    m := regexp_match(t, '(\d+)\s*anos?\s+no cargo');
    if m is null then return null; end if;
    n := m[1]::int * 12;
  end if;
  if n < 1 or n > 600 then return null; end if;
  return (date_trunc('month', v_base) - make_interval(months => n - 1))::date;
end;
$$;

-- p é a aba "Coleta S01" como vem da planilha: a primeira linha é o cabeçalho e
-- as outras são as leituras. Devolve um resumo só com contagens e ids.
create or replace function banco_central.s01_carga_coleta(p jsonb, p_carga_id bigint default null, p_por text default 'chat S01')
returns jsonb
language plpgsql set search_path = '' as $$
declare
  hdr jsonb := p -> 0;
  o jsonb;
  i int;
  x record;
  v_lote text := 'cowork-s01-' || to_char(current_date, 'YYYY-MM-DD');
  v_emp bigint; v_emp_slug text; v_como text;
  v_pid bigint; v_pid_li bigint; v_pid_sn bigint; v_fora boolean;
  v_slug text; v_sn text; v_chave text; v_chave_li text; v_chave_sn text; v_url text;
  v_data date; v_post date; v_fdd text; v_tipo text; v_sub text; v_sup boolean; v_uni text; v_nivel text;
  v_sinal bigint; v_acao text; v_porte text;
  v_pares jsonb := '[]'::jsonb;
  n_linhas int := 0; n_incompletas int := 0; n_sem_data int := 0; n_cargo_fora int := 0; n_pedido int := 0;
  n_novos int := 0; n_fundidos int := 0; n_excluidos int := 0; n_estimadas int := 0;
  n_posts int := 0; n_posts_confirmam int := 0; n_posts_distantes int := 0;
  n_emp_criadas int := 0; n_emp_nome int := 0; n_pes_criadas int := 0; n_chaves int := 0;
  n_acompanhar int := 0;
begin
  perform set_config('app.usuario', p_por, true);
  perform set_config('app.origem', v_lote, true);
  if p_carga_id is not null then perform set_config('app.carga_id', p_carga_id::text, true); end if;

  for i in 1 .. jsonb_array_length(p) - 1 loop
    select jsonb_object_agg(hdr ->> k, nullif(btrim(coalesce(p -> i ->> k, '')), '')) into o
      from generate_series(0, jsonb_array_length(hdr) - 1) k;
    continue when o is null or (o ->> 'pessoa' is null and o ->> 'empresa' is null);
    n_linhas := n_linhas + 1;

    if o ->> 'pessoa' is null or o ->> 'pessoa_link' is null or o ->> 'empresa' is null
       or o ->> 'cargo_novo' is null or o ->> 'trecho' is null then
      n_incompletas := n_incompletas + 1; continue;
    end if;

    v_data := banco_central.s01_data_inicio(o ->> 'inicio_no_cargo');
    v_fdd := case when o ->> 'precisao' = 'estimada' then 'estimada' else 'periodo_do_cargo' end;
    if v_data is null and o ->> 'inicio_no_cargo' is null then
      v_data := banco_central.s01_data_estimada(o ->> 'trecho', o ->> 'lido_em');
      v_fdd := 'estimada';
      if v_data is not null then n_estimadas := n_estimadas + 1; end if;
    end if;
    if v_data is null or v_data > current_date then n_sem_data := n_sem_data + 1; continue; end if;

    -- cargo fora da regra não é troca de liderança: nada é gravado
    select c.nivel into v_nivel from banco_central.s01_classifica_cargo(o ->> 'cargo_novo') c;
    if v_nivel is null then n_cargo_fora := n_cargo_fora + 1; continue; end if;

    -- pessoa: pelo perfil público e pelo endereço do lead no Sales Navigator
    v_slug := banco_central.slug_pct(substring(o ->> 'pessoa_link' from '/in/([^/?#]+)'));
    v_sn := coalesce(substring(o ->> 'pessoa_link' from '/sales/(?:lead|people)/([^,/?#]+)'),
                     substring(o ->> 'pessoa_link_sales_navigator' from '/sales/(?:lead|people)/([^,/?#]+)'));
    v_chave_li := 'linkedin:' || v_slug;
    v_chave_sn := case when v_sn is not null then 'salesnav:' || v_sn
                       when v_slug is null then 'salesnav:' || md5(o ->> 'pessoa_link') end;
    v_url := 'https://www.linkedin.com/in/' || v_slug;
    v_chave := coalesce(v_chave_li, v_chave_sn);
    v_pid_li := null; v_pid_sn := null;
    select pe.id into v_pid_li from banco_central.pessoas pe where pe.chave = v_chave_li;
    select pe.id into v_pid_sn from banco_central.pessoas pe where pe.chave = v_chave_sn;

    -- quem pediu para não ser abordado ou para ter os dados excluídos: a linha é pulada inteira
    select coalesce(bool_or(pe.opt_out or pe.excluido_motivo is not null), false) into v_fora
      from banco_central.pessoas pe where pe.id in (v_pid_li, v_pid_sn);
    if v_fora then n_pedido := n_pedido + 1; continue; end if;

    -- empresa: pelo id da aba Pool; pela página exata do LinkedIn; pelo nome, só
    -- se a empresa achada não tiver outra página do mesmo tipo; senão, cria sem ICP
    v_emp := null; v_como := null;
    v_emp_slug := banco_central.s01_slug_empresa(o ->> 'empresa_linkedin');
    if o ->> 'empresa_id' ~ '^[0-9]+$' then
      select e.id into v_emp from banco_central.empresas e where e.id = (o ->> 'empresa_id')::bigint;
      if v_emp is not null then v_como := 'id'; end if;
    end if;
    if v_emp is null and v_emp_slug is not null then
      select e.id into v_emp from banco_central.empresas e
       where e.chave = 'linkedin:' || v_emp_slug or banco_central.s01_slug_empresa(e.linkedin_url) = v_emp_slug
       order by e.chave_fraca, e.id limit 1;
      if v_emp is not null then v_como := 'link'; end if;
    end if;
    if v_emp is null then
      -- a página numérica e a página com nome são endereços da mesma empresa: só
      -- há conflito quando as duas são do mesmo tipo e diferentes
      select e.id into v_emp from banco_central.empresas e
       where lower(e.nome) = lower(o ->> 'empresa')
         and not (v_emp_slug is not null
                  and banco_central.s01_slug_empresa(e.linkedin_url) is not null
                  and banco_central.s01_slug_empresa(e.linkedin_url) <> v_emp_slug
                  and (banco_central.s01_slug_empresa(e.linkedin_url) ~ '^[0-9]+$') = (v_emp_slug ~ '^[0-9]+$'))
       order by e.chave_fraca, e.id limit 1;
      if v_emp is not null then v_como := 'nome'; n_emp_nome := n_emp_nome + 1; end if;
    end if;
    v_porte := banco_central.s01_porte_faixa(o ->> 'porte_lido');
    if v_emp is null then
      insert into banco_central.empresas as e (chave, chave_fraca, nome, linkedin_url, porte_faixa, porte_fonte, porte_em, setor, setor_fonte)
      values (coalesce('linkedin:' || v_emp_slug, 'nome:' || lower(o ->> 'empresa')), v_emp_slug is null, o ->> 'empresa',
              case when v_emp_slug is not null then o ->> 'empresa_linkedin' end, v_porte,
              case when v_porte is not null then 'sales_navigator' end,
              case when v_porte is not null then current_date end,
              o ->> 'setor_lido', case when o ->> 'setor_lido' is not null then 'sales_navigator' end)
      on conflict (chave) do update set atualizado_em = now()
      returning e.id into v_emp;
      v_como := 'criada';
      n_emp_criadas := n_emp_criadas + 1;
    else
      -- completa só o que falta; não troca porte nem setor que já estavam no banco,
      -- e não grava a página quando o casamento foi só pelo nome
      update banco_central.empresas e set
        linkedin_url = case when v_como = 'nome' or v_emp_slug is null then e.linkedin_url else coalesce(e.linkedin_url, o ->> 'empresa_linkedin') end,
        porte_faixa = case when e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado') then coalesce(v_porte, e.porte_faixa) else e.porte_faixa end,
        porte_fonte = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then 'sales_navigator' else e.porte_fonte end,
        porte_em = case when (e.porte_faixa is null or e.porte_faixa in ('sem_dado', 'fora_51_500_ou_sem_dado')) and v_porte is not null then current_date else e.porte_em end,
        setor = coalesce(e.setor, o ->> 'setor_lido'),
        setor_fonte = case when e.setor is null and o ->> 'setor_lido' is not null then 'sales_navigator' else e.setor_fonte end,
        atualizado_em = now()
      where e.id = v_emp;
    end if;

    if v_pid_li is not null and v_pid_sn is not null and v_pid_li <> v_pid_sn then
      -- a mesma pessoa em dois registros: a leitura vai para o do perfil público.
      -- Os sinais do S01 do outro passam para ele (ou saem, se ele já tem a mesma
      -- troca); a junção dos dois registros fica com o repositório.
      for x in select s.id, s.empresa_id, s.data from banco_central.sinais s
                where s.codigo_sinal = 'S01' and s.pessoa_id = v_pid_sn and s.excluido_em is null loop
        if exists (select 1 from banco_central.sinais s2
                    where s2.codigo_sinal = 'S01' and s2.pessoa_id = v_pid_li and s2.empresa_id = x.empresa_id
                      and s2.excluido_em is null and abs(s2.data - x.data) <= 45) then
          perform set_config('app.motivo_exclusao', 'mesma pessoa: perfil público encontrado em outro registro', true);
          delete from banco_central.sinais where id = x.id;
          perform set_config('app.motivo_exclusao', '', true);
        else
          update banco_central.sinais set pessoa_id = v_pid_li,
                 chave_dedup = 'S01|' || x.empresa_id || '|' || v_pid_li || '|' || to_char(x.data, 'YYYY-MM')
           where id = x.id;
        end if;
      end loop;
      v_pares := v_pares || jsonb_build_array(jsonb_build_array(v_pid_li, v_pid_sn));
      v_pid := v_pid_li;
    elsif v_pid_li is null and v_pid_sn is not null and v_chave_li is not null then
      -- entrou pelo Sales Navigator e agora tem perfil público: a chave troca na mesma pessoa
      update banco_central.pessoas set chave = v_chave_li, linkedin_url = v_url, atualizado_em = now() where id = v_pid_sn;
      v_pid := v_pid_sn;
      n_chaves := n_chaves + 1;
    else
      v_pid := coalesce(v_pid_li, v_pid_sn);
    end if;

    if v_pid is null then
      insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel, papel_fonte, area, contexto, fontes)
      values (v_chave, o ->> 'pessoa', o ->> 'cargo_novo', v_emp, v_url,
              case when v_nivel in ('c_level', 'vp', 'diretor', 'head') then 'decisor' when v_nivel = 'gerente' then 'ponte' end,
              'regra_s01', 'marketing_comunicacao', 'empresa', array['cowork_sales_navigator'])
      returning id into v_pid;
      n_pes_criadas := n_pes_criadas + 1;
    else
      -- a troca é o fato novo: cargo e empresa atuais passam a ser os lidos agora
      update banco_central.pessoas pe set
        cargo = o ->> 'cargo_novo', empresa_id = v_emp,
        linkedin_url = coalesce(pe.linkedin_url, v_url),
        area = coalesce(pe.area, 'marketing_comunicacao'),
        fontes = array(select distinct unnest(pe.fontes || array['cowork_sales_navigator'])),
        atualizado_em = now()
      where pe.id = v_pid;
    end if;

    -- vínculo: o novo vira o atual; os anteriores deixam de ser
    update banco_central.vinculos v set atual = false, fim = coalesce(v.fim, v_data)
     where v.pessoa_id = v_pid and v.atual and (v.empresa_id is distinct from v_emp or v.cargo is distinct from o ->> 'cargo_novo');
    if not exists (select 1 from banco_central.vinculos v where v.pessoa_id = v_pid and v.atual
                    and v.empresa_id is not distinct from v_emp and v.cargo is not distinct from o ->> 'cargo_novo') then
      insert into banco_central.vinculos (pessoa_id, empresa_id, empresa_texto, cargo, inicio, atual, fonte)
      values (v_pid, v_emp, o ->> 'empresa', o ->> 'cargo_novo', v_data, true, 'cowork_sales_navigator');
    end if;

    v_tipo := case when o ->> 'tipo_troca' in ('externa', 'promocao', 'lateral') then o ->> 'tipo_troca' end;
    v_sup := case when lower(o ->> 'tem_superior') like 'sim%' then true
                  when lower(o ->> 'tem_superior') in ('nao', 'não') then false end;
    v_uni := case when o ->> 'origem' like 'pool%' or o ->> 'empresa_id' ~ '^[0-9]+$' then 'pool' else 'busca_salva' end;
    v_sub := case
      when v_tipo = 'promocao' then 'promovida_de_dentro'
      when v_tipo = 'lateral' then 'mudanca_lateral'
      when lower(o ->> 'primeira_lideranca') like 'sim%' then 'primeira_lideranca'
      when v_tipo = 'externa' and o ->> 'setor_empresa_anterior' is not null and o ->> 'setor_lido' is not null then
        case when lower(o ->> 'setor_empresa_anterior') = lower(o ->> 'setor_lido') then 'mesmo_setor' else 'outro_setor' end
    end;

    select r.sinal_id, r.acao into v_sinal, v_acao
    from banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_data, v_fdd, 'cowork_sales_navigator',
           o ->> 'trecho', o ->> 'pessoa_link', o ->> 'cargo_anterior', o ->> 'empresa_anterior',
           v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por) r;
    if v_acao = 'novo' then n_novos := n_novos + 1;
    elsif v_acao = 'excluido_antes' then n_excluidos := n_excluidos + 1;
    else n_fundidos := n_fundidos + 1; end if;

    if v_sinal is not null then
      -- post de novo cargo: com data a até 45 dias, confirma e dá o dia; sem data
      -- legível, só confirma a troca; com data distante, não é desta troca
      if o ->> 'post_link' is not null or o ->> 'post_data' is not null then
        v_post := banco_central.s01_data_inicio(o ->> 'post_data');
        if v_post is not null and v_post <= current_date and abs(v_post - v_data) <= 45 then
          perform banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_post, 'post', 'linkedin_post',
                  'Post de novo cargo em ' || (o ->> 'post_data'), o ->> 'post_link',
                  o ->> 'cargo_anterior', o ->> 'empresa_anterior', v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por);
          n_posts := n_posts + 1;
        elsif v_post is null then
          perform banco_central.s01_registra(v_pid, v_emp, o ->> 'cargo_novo', v_data, v_fdd, 'linkedin_post',
                  'Post de novo cargo (' || coalesce(o ->> 'post_data', 'sem data lida') || ')', o ->> 'post_link',
                  o ->> 'cargo_anterior', o ->> 'empresa_anterior', v_tipo, v_sub, v_sup, v_uni, p_carga_id, p_por);
          n_posts_confirmam := n_posts_confirmam + 1;
        else
          n_posts_distantes := n_posts_distantes + 1;
        end if;
      end if;

      -- o grau de conexão com o CEO e as listas de origem, como lidos agora; como a
      -- empresa foi casada fica o da primeira carga (na recarga, a empresa que a
      -- própria carga criou casaria pelo nome)
      update banco_central.sinais s set detalhes =
               s.detalhes
               || jsonb_strip_nulls(jsonb_build_object('grau_ceo', o ->> 'grau', 'listas', o ->> 'lista_do_sales_navigator'))
               || case when s.detalhes ? 'empresa_casada_por' then '{}'::jsonb else jsonb_build_object('empresa_casada_por', v_como) end
       where s.id = v_sinal;

      -- empresa sem ICP confirmado: o sinal existe, mas fica fora da fila
      update banco_central.sinais s set situacao = 'acompanhar'
       where s.id = v_sinal and s.situacao = 'novo'
         and exists (select 1 from banco_central.empresas e where e.id = v_emp and e.icp is distinct from 'sim');
      if found then n_acompanhar := n_acompanhar + 1; end if;
    end if;

    -- uma linha por pessoa e por lote; a recarga atualiza a que já existe
    update banco_central.registros_fonte rf set
      dados = o - 'pessoa' - 'pessoa_link' - 'pessoa_link_sales_navigator' - 'post_link' - 'observacao',
      pessoa_id = v_pid, empresa_id = v_emp, id_na_fonte = v_chave, coletado_em = now()
     where rf.fonte = 'cowork_sales_navigator' and rf.lote = v_lote
       and (rf.pessoa_id = v_pid or rf.id_na_fonte in (v_chave_li, v_chave_sn));
    if not found then
      insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
      values ('cowork_sales_navigator', v_chave, v_pid, v_emp, v_lote,
              o - 'pessoa' - 'pessoa_link' - 'pessoa_link_sales_navigator' - 'post_link' - 'observacao');
    end if;
  end loop;

  return jsonb_build_object(
    'lote', v_lote, 'linhas', n_linhas, 'incompletas', n_incompletas, 'sem_data_legivel', n_sem_data,
    'datas_estimadas', n_estimadas, 'cargo_fora_da_regra', n_cargo_fora, 'puladas_por_pedido', n_pedido,
    'sinais_novos', n_novos, 'sinais_fundidos', n_fundidos, 'sinais_excluidos_antes', n_excluidos,
    'posts_confirmando_data', n_posts, 'posts_confirmando_a_troca', n_posts_confirmam, 'posts_com_data_distante', n_posts_distantes,
    'empresas_criadas', n_emp_criadas, 'empresas_casadas_pelo_nome', n_emp_nome,
    'pessoas_criadas', n_pes_criadas, 'chaves_trocadas', n_chaves, 'pessoas_em_dobro', v_pares,
    'sinais_em_acompanhar', n_acompanhar);
end;
$$;

comment on function banco_central.s01_carga_coleta(jsonb, bigint, text) is 'Carrega a aba "Coleta S01" (primeira linha é o cabeçalho). Pula, sem gravar nada, linha incompleta, sem data, de cargo fora da regra e de pessoa com opt-out ou pedido de exclusão. Casa a empresa pelo id, pela página exata do LinkedIn ou pelo nome (sem gravar a página nesse caso) e cria quem falta sem marcar ICP. Atualiza cargo e vínculo, troca a chave salesnav: pela linkedin: quando a leitura traz o perfil público, grava o sinal com s01_registra e deixa em acompanhar o sinal de empresa sem ICP confirmado. Pode rodar de novo sem duplicar. Devolve contagens e, em pessoas_em_dobro, os pares de ids [fica, sai] para o repositório juntar.';

-- 8. Privilégios -------------------------------------------------------------------

revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
