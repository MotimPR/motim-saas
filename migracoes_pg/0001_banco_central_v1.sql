-- Migração 0001 do Postgres: a linha de base do esquema banco_central.
--
-- O banco_central (Postgres 17 no Supabase da Motim) foi montado direto em
-- produção em 18/11/2026, sem migração no repositório. Este arquivo descreve
-- esse estado, sem mudar nada: as 17 tabelas, as restrições, os índices, as
-- funções carga_apollo, carga_cowork_1o_grau, carga_export_linkedin, slug_pct
-- e sincroniza_listas_apollo, o gatilho trg_listas_apollo, as visões
-- v_contatos, v_fila_direito_usp e v_pessoas_completo, os comentários, a RLS
-- ligada e forçada e os revokes. O texto de cada objeto é o do dump de estrutura de 18/11/2026
-- (a versão depois da carga do export do LinkedIn do CEO), mais a visão
-- v_pessoas_completo, criada depois do dump, com o texto exato da migração
-- aplicada; só a ordem mudou, para o arquivo aplicar num banco vazio.
--
-- Em produção esta migração NÃO roda: o esquema já existe. O aplicador
-- (motim_crawler.pg_migracoes, opção de adotar a base) só a registra em
-- versao_esquema, com o sha256 do arquivo, depois de conferir que as tabelas
-- dela existem. Num banco vazio (os testes) ela roda inteira.
--
-- Migração aplicada não se edita: mudança de esquema entra num arquivo novo,
-- com o próximo número. O aplicador recusa arquivo aplicado com sha256 mudado.

create schema banco_central;

-- Tabelas, na ordem das chaves estrangeiras (empresas e listas antes de pessoas,
-- pessoas antes das que apontam para ela). O texto de cada uma é o do dump.

create table banco_central.empresas (
  id bigint generated always as identity not null,
  chave text not null,
  chave_fraca boolean default true not null,
  nome text not null,
  dominio text,
  linkedin_url text,
  funcionarios integer,
  porte_faixa text,
  setor text,
  cidade text,
  pais text,
  icp text,
  hubspot_id text,
  apollo_id text,
  situacao_hubspot text,
  warm_leads_prioridade text,
  warm_leads_rotulo text,
  agencia_ou_time_pr boolean,
  observacoes text,
  criado_em timestamp with time zone default now() not null,
  atualizado_em timestamp with time zone default now() not null,
  porte_fonte text,
  porte_em date,
  crescimento_12m numeric(6,3),
  setor_fonte text,
  constraint empresas_icp_check CHECK (((icp IS NULL) OR (icp = ANY (ARRAY['sim'::text, 'nao_501_1000'::text, 'nao_mais_1000'::text, 'nao_ate_50'::text, 'sem_dado'::text])))),
  constraint empresas_porte_faixa_check CHECK (((porte_faixa IS NULL) OR (porte_faixa = ANY (ARRAY['1-50'::text, '51-200'::text, '201-500'::text, '51-500'::text, '501-1000'::text, '1001-5000'::text, '5001-10000'::text, '10001+'::text, 'fora_51_500_ou_sem_dado'::text, 'sem_dado'::text])))),
  constraint empresas_situacao_hubspot_check CHECK (((situacao_hubspot IS NULL) OR (situacao_hubspot = ANY (ARRAY['cliente'::text, 'ex_cliente'::text, 'negociacao_aberta'::text, 'negociacao_perdida'::text, 'lead'::text, 'nenhuma'::text])))),
  constraint empresas_pkey PRIMARY KEY (id),
  constraint empresas_chave_key UNIQUE (chave)
);

create table banco_central.listas (
  id bigint generated always as identity not null,
  codigo text not null,
  nome text not null,
  tipo text not null,
  descricao text,
  criada_em timestamp with time zone default now() not null,
  constraint listas_codigo_check CHECK ((codigo ~ '^[a-z][a-z0-9_]*$'::text)),
  constraint listas_tipo_check CHECK ((tipo = ANY (ARRAY['afinidade'::text, 'origem'::text, 'campanha'::text]))),
  constraint listas_pkey PRIMARY KEY (id),
  constraint listas_codigo_key UNIQUE (codigo)
);

create table banco_central.pessoas (
  id bigint generated always as identity not null,
  chave text not null,
  nome text not null,
  cargo text,
  empresa_id bigint,
  linkedin_url text,
  cidade text,
  pais text,
  senioridade text,
  departamento text,
  papel text,
  contexto text,
  direito_usp boolean default false not null,
  direito_usp_turma integer,
  direito_usp_epoca text,
  direito_usp_graduacao_confirmada boolean,
  grau_ceo text,
  conexao_ceo_desde date,
  conversou_com_ceo boolean,
  relacao_ceo text,
  hubspot_id text,
  apollo_id text,
  piloto_usp boolean default false not null,
  opt_out boolean default false not null,
  excluido_motivo text,
  fontes text[] default '{}'::text[] not null,
  criado_em timestamp with time zone default now() not null,
  atualizado_em timestamp with time zone default now() not null,
  listas_apollo text[] default '{}'::text[] not null,
  papel_fonte text,
  area text,
  constraint pessoas_area_check CHECK (((area IS NULL) OR (area = ANY (ARRAY['marketing_comunicacao'::text, 'juridico'::text, 'compliance_risco'::text, 'regulatorio'::text, 'relacoes_governamentais'::text, 'financeiro'::text, 'gestao_geral'::text, 'outra'::text])))),
  constraint pessoas_contexto_check CHECK (((contexto IS NULL) OR (contexto = ANY (ARRAY['empresa'::text, 'escritorio_advocacia'::text, 'academia'::text, 'setor_publico'::text, 'entidade_classe'::text, 'imprensa'::text, 'autonomo'::text, 'sem_cargo'::text])))),
  constraint pessoas_direito_usp_epoca_check CHECK (((direito_usp_epoca IS NULL) OR (direito_usp_epoca = ANY (ARRAY['antes'::text, 'contemporaneo'::text, 'depois'::text, 'sem_ano'::text])))),
  constraint pessoas_grau_ceo_check CHECK (((grau_ceo IS NULL) OR (grau_ceo = ANY (ARRAY['1'::text, '2'::text, '3'::text])))),
  constraint pessoas_papel_check CHECK (((papel IS NULL) OR (papel = ANY (ARRAY['decisor'::text, 'ponte'::text, 'fora'::text, 'a_classificar'::text])))),
  constraint pessoas_relacao_ceo_check CHECK (((relacao_ceo IS NULL) OR (relacao_ceo = ANY (ARRAY['conhecido'::text, 'conexao_fria'::text, 'frio'::text, 'proximo_demais'::text])))),
  constraint pessoas_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id),
  constraint pessoas_pkey PRIMARY KEY (id),
  constraint pessoas_chave_key UNIQUE (chave)
);

create table banco_central.abordagens (
  id bigint generated always as identity not null,
  pessoa_id bigint not null,
  lista_id bigint not null,
  microcluster smallint,
  toque smallint,
  canal text,
  enviado_em timestamp with time zone,
  resposta text,
  reuniao_em timestamp with time zone,
  observacao text,
  registrado_em timestamp with time zone default now() not null,
  constraint abordagens_canal_check CHECK (((canal IS NULL) OR (canal = ANY (ARRAY['linkedin'::text, 'sales_navigator'::text, 'email'::text, 'whatsapp'::text, 'telefone'::text, 'evento'::text])))),
  constraint abordagens_microcluster_check CHECK (((microcluster IS NULL) OR ((microcluster >= 1) AND (microcluster <= 5)))),
  constraint abordagens_resposta_check CHECK (((resposta IS NULL) OR (resposta = ANY (ARRAY['sem_resposta'::text, 'positiva'::text, 'negativa'::text, 'indicacao'::text, 'reuniao'::text, 'pediu_sair'::text])))),
  constraint abordagens_toque_check CHECK (((toque IS NULL) OR ((toque >= 1) AND (toque <= 9)))),
  constraint abordagens_lista_id_fkey FOREIGN KEY (lista_id) REFERENCES banco_central.listas(id),
  constraint abordagens_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint abordagens_pkey PRIMARY KEY (id)
);

create table banco_central.cargas_temporarias (
  token_sha256 text not null,
  finalidade text not null,
  expira_em timestamp with time zone not null,
  criada_em timestamp with time zone default now() not null,
  constraint cargas_temporarias_token_sha256_check CHECK ((token_sha256 ~ '^[0-9a-f]{64}$'::text)),
  constraint cargas_temporarias_pkey PRIMARY KEY (token_sha256)
);

create table banco_central.contatos (
  id bigint generated always as identity not null,
  pessoa_id bigint not null,
  tipo text not null,
  valor text not null,
  origem text not null,
  status text,
  visto_em timestamp with time zone default now() not null,
  constraint contatos_tipo_check CHECK ((tipo = ANY (ARRAY['email'::text, 'telefone'::text]))),
  constraint contatos_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint contatos_pkey PRIMARY KEY (id),
  constraint contatos_pessoa_id_tipo_valor_key UNIQUE (pessoa_id, tipo, valor)
);

create table banco_central.empresa_lista (
  empresa_id bigint not null,
  lista_id bigint not null,
  prioridade text,
  rotulo text,
  entrou_em timestamp with time zone default now() not null,
  constraint empresa_lista_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id) ON DELETE CASCADE,
  constraint empresa_lista_lista_id_fkey FOREIGN KEY (lista_id) REFERENCES banco_central.listas(id),
  constraint empresa_lista_pkey PRIMARY KEY (empresa_id, lista_id)
);

create table banco_central.formacoes (
  id bigint generated always as identity not null,
  pessoa_id bigint not null,
  instituicao text not null,
  unidade text,
  curso text not null,
  grau text not null,
  ano_inicio smallint,
  ano_conclusao smallint,
  turma smallint generated always as (
CASE
    WHEN (ano_inicio IS NOT NULL) THEN (ano_inicio - 1827)
    ELSE NULL::integer
END) stored,
  confirmada boolean,
  fonte text not null,
  coletada_em timestamp with time zone default now() not null,
  constraint formacoes_ano_conclusao_check CHECK (((ano_conclusao IS NULL) OR ((ano_conclusao >= 1900) AND (ano_conclusao <= 2100)))),
  constraint formacoes_ano_inicio_check CHECK (((ano_inicio IS NULL) OR ((ano_inicio >= 1900) AND (ano_inicio <= 2100)))),
  constraint formacoes_grau_check CHECK ((grau = ANY (ARRAY['graduacao'::text, 'pos'::text, 'mba'::text, 'mestrado'::text, 'doutorado'::text, 'outro'::text]))),
  constraint formacoes_unidade_check CHECK (((unidade IS NULL) OR (unidade = ANY (ARRAY['largo'::text, 'ribeirao_preto'::text])))),
  constraint formacoes_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint formacoes_pkey PRIMARY KEY (id),
  constraint formacoes_pessoa_id_instituicao_curso_grau_key UNIQUE (pessoa_id, instituicao, curso, grau)
);

create table banco_central.lapides (
  id bigint generated always as identity not null,
  chave_hash text not null,
  motivo text not null,
  criada_em timestamp with time zone default now() not null,
  constraint lapides_chave_hash_check CHECK ((chave_hash ~ '^[0-9a-f]{64}$'::text)),
  constraint lapides_motivo_check CHECK ((motivo = ANY (ARRAY['pediu_nao_abordar'::text, 'eliminacao_lgpd'::text]))),
  constraint lapides_pkey PRIMARY KEY (id),
  constraint lapides_chave_hash_key UNIQUE (chave_hash)
);

create table banco_central.marcacoes_v0 (
  pessoa_id bigint,
  empresa_id bigint,
  lista text not null,
  origem text not null,
  entrou_em timestamp with time zone default now() not null,
  constraint listas_check CHECK (((pessoa_id IS NOT NULL) OR (empresa_id IS NOT NULL))),
  constraint listas_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id) ON DELETE CASCADE,
  constraint listas_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE
);

create table banco_central.perfil_profissional (
  pessoa_id bigint not null,
  resumo_sobre text,
  seguidores integer,
  frequencia_publicacao text,
  recomendacoes text,
  competencias text,
  idiomas text,
  carreira_anterior text,
  ganchos text[] default '{}'::text[] not null,
  fonte text not null,
  coletado_em timestamp with time zone default now() not null,
  constraint perfil_profissional_frequencia_publicacao_check CHECK (((frequencia_publicacao IS NULL) OR (frequencia_publicacao = ANY (ARRAY['semanal'::text, 'mensal'::text, 'rara'::text, 'nunca'::text])))),
  constraint perfil_profissional_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint perfil_profissional_pkey PRIMARY KEY (pessoa_id)
);

create table banco_central.pessoa_lista (
  pessoa_id bigint not null,
  lista_id bigint not null,
  status text default 'candidato'::text not null,
  motivo_saida text,
  entrou_em timestamp with time zone default now() not null,
  abordado_em timestamp with time zone,
  hubspot_id text,
  constraint pessoa_lista_motivo_saida_check CHECK (((motivo_saida IS NULL) OR (motivo_saida = ANY (ARRAY['cliente'::text, 'ex_cliente'::text, 'negociacao_aberta'::text, 'contato_hubspot'::text, 'piloto'::text, 'escritorio'::text, 'academia'::text, 'setor_publico'::text, 'fora_do_brasil'::text, 'proximo_demais'::text, 'opt_out'::text, 'outra_pessoa_da_empresa'::text, 'sem_graduacao'::text, 'outro'::text])))),
  constraint pessoa_lista_status_check CHECK ((status = ANY (ARRAY['candidato'::text, 'na_fila'::text, 'fora_da_fila'::text, 'abordado'::text, 'convertido'::text]))),
  constraint pessoa_lista_lista_id_fkey FOREIGN KEY (lista_id) REFERENCES banco_central.listas(id),
  constraint pessoa_lista_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint pessoa_lista_pkey PRIMARY KEY (pessoa_id, lista_id)
);

create table banco_central.registros_fonte (
  id bigint generated always as identity not null,
  fonte text not null,
  id_na_fonte text,
  pessoa_id bigint,
  empresa_id bigint,
  lote text not null,
  coletado_em timestamp with time zone default now() not null,
  dados jsonb default '{}'::jsonb not null,
  constraint registros_fonte_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id) ON DELETE SET NULL,
  constraint registros_fonte_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE SET NULL,
  constraint registros_fonte_pkey PRIMARY KEY (id)
);

create table banco_central.relacao_ceo (
  pessoa_id bigint not null,
  grau smallint,
  relacao text,
  conectados_desde date,
  conversou boolean,
  conexoes_em_comum integer,
  fonte text not null,
  atualizado_em timestamp with time zone default now() not null,
  conversas integer,
  mensagens_total integer,
  mensagens_do_ceo integer,
  mensagens_do_contato integer,
  primeira_mensagem_em date,
  ultima_mensagem_em date,
  quem_iniciou text,
  convite_direcao text,
  convite_em date,
  convite_com_nota boolean,
  endossos_do_contato integer,
  endossos_do_ceo integer,
  ceo_recomendou boolean,
  ceo_segue boolean,
  constraint relacao_ceo_convite_direcao_check CHECK (((convite_direcao IS NULL) OR (convite_direcao = ANY (ARRAY['enviado'::text, 'recebido'::text])))),
  constraint relacao_ceo_grau_check CHECK (((grau IS NULL) OR ((grau >= 1) AND (grau <= 3)))),
  constraint relacao_ceo_quem_iniciou_check CHECK (((quem_iniciou IS NULL) OR (quem_iniciou = ANY (ARRAY['ceo'::text, 'contato'::text])))),
  constraint relacao_ceo_relacao_check CHECK (((relacao IS NULL) OR (relacao = ANY (ARRAY['conhecido'::text, 'conexao_fria'::text, 'frio'::text, 'proximo_demais'::text])))),
  constraint relacao_ceo_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint relacao_ceo_pkey PRIMARY KEY (pessoa_id)
);

create table banco_central.responsaveis_marketing (
  id bigint generated always as identity not null,
  empresa_id bigint not null,
  pessoa_id bigint,
  nome text not null,
  cargo text,
  fonte text not null,
  visto_em timestamp with time zone default now() not null,
  constraint responsaveis_marketing_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id) ON DELETE CASCADE,
  constraint responsaveis_marketing_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE SET NULL,
  constraint responsaveis_marketing_pkey PRIMARY KEY (id)
);

create table banco_central.sinais (
  id bigint generated always as identity not null,
  pessoa_id bigint,
  empresa_id bigint,
  tipo text not null,
  valor text,
  data date,
  fonte text not null,
  coletado_em timestamp with time zone default now() not null,
  constraint sinais_check CHECK (((pessoa_id IS NOT NULL) OR (empresa_id IS NOT NULL))),
  constraint sinais_tipo_check CHECK ((tipo = ANY (ARRAY['troca_cargo'::text, 'publicacao'::text, 'viu_perfil_ceo'::text, 'interagiu_ceo_motim'::text, 'segue_motim'::text, 'crescimento_time'::text, 'vaga_marketing'::text, 'noticia'::text, 'lancamento'::text, 'crise'::text, 'rebranding'::text, 'premio'::text, 'outro'::text]))),
  constraint sinais_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id) ON DELETE CASCADE,
  constraint sinais_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint sinais_pkey PRIMARY KEY (id)
);

create table banco_central.vinculos (
  id bigint generated always as identity not null,
  pessoa_id bigint not null,
  empresa_id bigint,
  empresa_texto text,
  cargo text,
  inicio date,
  fim date,
  atual boolean default true not null,
  fonte text not null,
  visto_em timestamp with time zone default now() not null,
  constraint vinculos_empresa_id_fkey FOREIGN KEY (empresa_id) REFERENCES banco_central.empresas(id),
  constraint vinculos_pessoa_id_fkey FOREIGN KEY (pessoa_id) REFERENCES banco_central.pessoas(id) ON DELETE CASCADE,
  constraint vinculos_pkey PRIMARY KEY (id)
);

-- Índices.

CREATE INDEX abordagens_pessoa_id_idx ON banco_central.abordagens USING btree (pessoa_id);

CREATE UNIQUE INDEX listas_coalesce_coalesce1_lista_idx ON banco_central.marcacoes_v0 USING btree (COALESCE(pessoa_id, (0)::bigint), COALESCE(empresa_id, (0)::bigint), lista);

CREATE INDEX pessoa_lista_lista_id_status_idx ON banco_central.pessoa_lista USING btree (lista_id, status);

CREATE INDEX pessoas_direito_usp_idx ON banco_central.pessoas USING btree (direito_usp) WHERE direito_usp;

CREATE INDEX pessoas_empresa_id_idx ON banco_central.pessoas USING btree (empresa_id);

CREATE INDEX registros_fonte_fonte_id_na_fonte_idx ON banco_central.registros_fonte USING btree (fonte, id_na_fonte);

CREATE INDEX sinais_empresa_id_tipo_idx ON banco_central.sinais USING btree (empresa_id, tipo);

CREATE INDEX sinais_pessoa_id_tipo_idx ON banco_central.sinais USING btree (pessoa_id, tipo);

CREATE UNIQUE INDEX vinculos_atual_unico ON banco_central.vinculos USING btree (pessoa_id, COALESCE(empresa_id, (0)::bigint), COALESCE(cargo, ''::text)) WHERE atual;

CREATE INDEX vinculos_pessoa_id_idx ON banco_central.vinculos USING btree (pessoa_id);

-- Funções. O corpo plpgsql só é resolvido na execução, mas elas vêm depois
-- das tabelas para o gatilho e as visões acharem tudo pronto.

CREATE OR REPLACE FUNCTION banco_central.carga_apollo(p jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
declare n int;
begin
drop table if exists pg_temp.s;
create temp table s on commit drop as
select x.l, x.cid, x.pch, x.n, x.t,
 coalesce(x.li, case when x.pch like 'linkedin:%' then 'http://www.linkedin.com/in/'||substr(x.pch,10) end) as li,
 x.ci, x.pa, x.se, x.de, x.ech, coalesce(x.ef,false) as ef, x.en, x.ed,
 coalesce(x.eli, case when x.ech like 'linkedin:%' then 'http://www.linkedin.com/company/'||substr(x.ech,10) end) as eli,
 x.eid, x.emp, x.ind, coalesce(x."on", x.en) as "on", coalesce(x.es, x.em->0->>1) as es, x.dep,
 coalesce(x.em,'[]'::jsonb) as em, coalesce(x.ph,'[]'::jsonb) as ph,
 case x.l when 'D' then 'apollo_usp_direito_decisores' else 'apollo_usp_direito_ampla' end as lista_codigo
from jsonb_to_recordset(p) as x(l text, cid text, pch text, n text, t text, li text, ci text, pa text, se text, de text, ech text, ef boolean, en text, ed text, eli text, eid text, emp int, ind text, "on" text, es text, dep jsonb, em jsonb, ph jsonb);
insert into banco_central.empresas as e (chave, chave_fraca, nome, dominio, linkedin_url, funcionarios, setor, apollo_id, icp)
select distinct on (ech) ech, ef, en, ed, eli, emp, ind, eid,
 case when emp is null then 'sem_dado' when emp<=50 then 'nao_ate_50' when emp<=500 then 'sim' when emp<=1000 then 'nao_501_1000' else 'nao_mais_1000' end
from s where ech is not null and en is not null
order by ech, emp nulls last
on conflict (chave) do update set
 nome=coalesce(excluded.nome,e.nome), dominio=coalesce(excluded.dominio,e.dominio), linkedin_url=coalesce(excluded.linkedin_url,e.linkedin_url),
 funcionarios=coalesce(excluded.funcionarios,e.funcionarios), setor=coalesce(excluded.setor,e.setor), apollo_id=coalesce(excluded.apollo_id,e.apollo_id),
 icp=case when excluded.funcionarios is not null then excluded.icp else coalesce(e.icp,excluded.icp) end, atualizado_em=now();
insert into banco_central.pessoas as pp (chave, nome, cargo, empresa_id, linkedin_url, cidade, pais, senioridade, departamento, apollo_id, direito_usp, papel, fontes)
select distinct on (s.pch) s.pch, s.n, s.t, e.id, s.li, s.ci, s.pa, s.se, s.de, s.cid, true, 'a_classificar', array['apollo']
from s left join banco_central.empresas e on e.chave=s.ech
order by s.pch
on conflict (chave) do update set
 nome=coalesce(excluded.nome,pp.nome), cargo=coalesce(excluded.cargo,pp.cargo), empresa_id=coalesce(excluded.empresa_id,pp.empresa_id),
 linkedin_url=coalesce(excluded.linkedin_url,pp.linkedin_url), cidade=coalesce(excluded.cidade,pp.cidade), pais=coalesce(excluded.pais,pp.pais),
 senioridade=coalesce(excluded.senioridade,pp.senioridade), departamento=coalesce(excluded.departamento,pp.departamento),
 apollo_id=coalesce(excluded.apollo_id,pp.apollo_id), direito_usp=true, papel=coalesce(pp.papel,'a_classificar'),
 fontes=array(select distinct unnest(pp.fontes || array['apollo'])), atualizado_em=now();
insert into banco_central.vinculos (pessoa_id, empresa_id, cargo, atual, fonte)
select q.id, q.empresa_id, q.cargo, true, 'apollo' from s join banco_central.pessoas q on q.chave=s.pch
on conflict do nothing;
insert into banco_central.formacoes (pessoa_id, instituicao, unidade, curso, grau, fonte)
select q.id, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao', 'apollo' from s join banco_central.pessoas q on q.chave=s.pch
on conflict do nothing;
insert into banco_central.contatos (pessoa_id, tipo, valor, origem, status)
select q.id, 'email', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.em) v
union all
select q.id, 'telefone', v->>0, 'apollo', v->>1 from s join banco_central.pessoas q on q.chave=s.pch, jsonb_array_elements(s.ph) v
on conflict do nothing;
insert into banco_central.pessoa_lista (pessoa_id, lista_id)
select distinct q.id, l.id from s join banco_central.pessoas q on q.chave=s.pch
 join banco_central.listas l on l.codigo in (s.lista_codigo, 'direito_usp')
on conflict do nothing;
insert into banco_central.registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
select 'apollo', s.cid, q.id, q.empresa_id, 'apollo-'||s.lista_codigo||'-'||to_char(now(),'YYYY-MM-DD'),
 jsonb_build_object('title',s.t,'organization_name',s."on",'email_status',s.es,'seniority',s.se,'departments',s.dep)
from s join banco_central.pessoas q on q.chave=s.pch
where not exists (select 1 from banco_central.registros_fonte r where r.fonte='apollo' and r.id_na_fonte=s.cid and r.pessoa_id=q.id);
select count(*) into n from s;
drop table if exists pg_temp.s;
return n;
end $function$
;

CREATE OR REPLACE FUNCTION banco_central.carga_cowork_1o_grau(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
declare
  hdr jsonb := p->0; row_ jsonb; o jsonb; i int; n_ok int := 0; n_fora int := 0;
  v_slug text; v_chave text; v_emp_slug text; v_emp_chave text; v_emp_id bigint; v_pid bigint; v_faixa text; v_icp text;
  v_ano_ini int; v_ano_fim int; v_fora boolean; v_motivo_turma text; v_papel text; v_pais text; v_desde date; v_inicio date;
  v_anos int; v_meses int; v_seg int; v_freq text; v_comp text; v_idio text; v_lista_usp bigint; v_lista_sn bigint; v_troca date;
begin
  select id into v_lista_usp from listas where codigo='direito_usp';
  select id into v_lista_sn from listas where codigo='sales_navigator_1o_grau';
  for i in 1..jsonb_array_length(p)-1 loop
    row_ := p->i;
    select jsonb_object_agg(regexp_replace(regexp_replace(hdr->>k, '^viu_perfil_[a-z]+$', 'viu_perfil_ceo'), '^interagiu_[a-z]+_motim$', 'interagiu_ceo_motim'), nullif(trim(coalesce(row_->>k,'')),'')) into o from generate_series(0, jsonb_array_length(hdr)-1) k;
    v_slug := slug_pct(substring(o->>'url_perfil' from '/in/([^/?#]+)'));
    continue when v_slug is null;
    v_chave := 'linkedin:' || v_slug;
    v_motivo_turma := case
      when lower(coalesce(o->>'turma','')) in ('só pós','so pos','outra universidade','ribeirão preto','ribeirao preto') then o->>'turma'
      when lower(coalesce(o->>'turma','')) like 'outro curso%' then o->>'turma'
      when o->>'papel_sugerido' = 'fora' and o->>'turma' is not null and o->>'turma' !~ '^\d{4}$' and lower(o->>'turma') not in ('sem ano','sem_ano') then o->>'turma'
    end;
    v_fora := v_motivo_turma is not null;
    v_papel := case when o->>'papel_sugerido' in ('decisor','ponte','fora') then o->>'papel_sugerido' end;
    v_pais := case when o->>'local' ~* '(brasil|brazil)' then 'Brazil' end;

    -- empresa
    v_emp_id := null;
    if o->>'empresa' is not null then
      v_emp_slug := lower(substring(o->>'url_empresa_linkedin' from '/company/([^/?#]+)'));
      v_faixa := case replace(replace(coalesce(o->>'funcionarios',''),'.',''),' ','')
        when '1-10' then '1-50' when '2-10' then '1-50' when '11-50' then '1-50' when '51-200' then '51-200' when '201-500' then '201-500'
        when '501-1000' then '501-1000' when '1001-5000' then '1001-5000' when '5001-10000' then '5001-10000' when '10001+' then '10001+' end;
      v_icp := case v_faixa when '1-50' then 'nao_ate_50' when '51-200' then 'sim' when '201-500' then 'sim' when '501-1000' then 'nao_501_1000'
        when '1001-5000' then 'nao_mais_1000' when '5001-10000' then 'nao_mais_1000' when '10001+' then 'nao_mais_1000' end;
      select id into v_emp_id from empresas where (v_emp_slug is not null and chave = 'linkedin:'||v_emp_slug)
        or (linkedin_url is not null and v_emp_slug is not null and lower(linkedin_url) like '%/company/'||v_emp_slug||'%') limit 1;
      if v_emp_id is null then select id into v_emp_id from empresas where lower(nome) = lower(o->>'empresa') order by chave_fraca, id limit 1; end if;
      if v_emp_id is null then
        insert into empresas (chave, chave_fraca, nome, linkedin_url, setor, setor_fonte, porte_faixa, porte_fonte, porte_em, icp)
        values (coalesce('linkedin:'||v_emp_slug, 'nome:'||lower(o->>'empresa')), v_emp_slug is null, o->>'empresa',
          case when v_emp_slug is not null then 'https://www.linkedin.com/company/'||v_emp_slug end, o->>'setor', 'sales_navigator',
          v_faixa, case when v_faixa is not null then 'sales_navigator' end, case when v_faixa is not null then current_date end, coalesce(v_icp,'sem_dado'))
        on conflict (chave) do update set atualizado_em = now() returning id into v_emp_id;
      else
        update empresas set setor = coalesce(o->>'setor', setor), setor_fonte = case when o->>'setor' is not null then 'sales_navigator' else setor_fonte end,
          porte_faixa = coalesce(v_faixa, porte_faixa), porte_fonte = case when v_faixa is not null then 'sales_navigator' else porte_fonte end,
          porte_em = case when v_faixa is not null then current_date else porte_em end, icp = coalesce(v_icp, icp),
          linkedin_url = coalesce(linkedin_url, case when v_emp_slug is not null then 'https://www.linkedin.com/company/'||v_emp_slug end), atualizado_em = now()
        where id = v_emp_id;
      end if;
    end if;

    -- pessoa
    insert into pessoas as pp (chave, nome, cargo, empresa_id, linkedin_url, cidade, pais, papel, papel_fonte, area, contexto, direito_usp, fontes)
    values (v_chave, o->>'nome', o->>'cargo', v_emp_id, 'https://www.'||regexp_replace(o->>'url_perfil','^https?://(www\.)?',''), o->>'local', v_pais,
      coalesce(v_papel,'a_classificar'), 'cowork_sales_navigator',
      case when o->>'area' in ('marketing_comunicacao','compliance_risco','regulatorio','relacoes_governamentais','financeiro','gestao_geral','outra') then o->>'area' when o->>'area'='juridico' then 'juridico' end,
      case o->>'trabalha_em_empresa' when 'sim' then 'empresa' when 'escritorio_advocacia' then 'escritorio_advocacia' when 'academia' then 'academia'
        when 'setor_publico' then 'setor_publico' when 'entidade_classe' then 'entidade_classe' when 'autonomo' then 'autonomo' when 'sem_cargo' then 'sem_cargo' end,
      not v_fora, array['cowork_sales_navigator'])
    on conflict (chave) do update set
      nome = coalesce(excluded.nome, pp.nome), cargo = coalesce(excluded.cargo, pp.cargo), empresa_id = coalesce(excluded.empresa_id, pp.empresa_id),
      cidade = coalesce(excluded.cidade, pp.cidade), pais = coalesce(excluded.pais, pp.pais),
      papel = case when excluded.papel <> 'a_classificar' and (pp.papel_fonte is null or pp.papel_fonte like 'regra%' or pp.papel_fonte = 'cowork_sales_navigator') then excluded.papel else pp.papel end,
      papel_fonte = case when excluded.papel <> 'a_classificar' and (pp.papel_fonte is null or pp.papel_fonte like 'regra%' or pp.papel_fonte = 'cowork_sales_navigator') then 'cowork_sales_navigator' else pp.papel_fonte end,
      area = coalesce(excluded.area, pp.area), contexto = coalesce(excluded.contexto, pp.contexto),
      direito_usp = case when v_fora then false else pp.direito_usp end,
      fontes = array(select distinct unnest(pp.fontes || array['cowork_sales_navigator'])), atualizado_em = now()
    returning id into v_pid;

    -- listas
    insert into pessoa_lista (pessoa_id, lista_id) values (v_pid, v_lista_sn) on conflict do nothing;
    insert into pessoa_lista (pessoa_id, lista_id, status, motivo_saida) values (v_pid, v_lista_usp, case when v_fora then 'fora_da_fila' else 'candidato' end, case when v_fora then 'sem_graduacao' end)
      on conflict (pessoa_id, lista_id) do update set status = case when v_fora then 'fora_da_fila' else pessoa_lista.status end,
        motivo_saida = case when v_fora then 'sem_graduacao' else pessoa_lista.motivo_saida end;

    -- formação
    v_ano_ini := case when o->>'turma' ~ '^\d{4}$' then (o->>'turma')::int end;
    v_ano_fim := case when o->>'ano_conclusao' ~ '^\d{4}$' then (o->>'ano_conclusao')::int end;
    if v_fora then
      delete from formacoes where pessoa_id = v_pid and instituicao = 'Universidade de São Paulo' and curso = 'Direito' and grau = 'graduacao' and fonte <> 'cowork_sales_navigator';
      if lower(v_motivo_turma) in ('só pós','so pos') then
        insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, confirmada, fonte) values (v_pid, 'Universidade de São Paulo', 'largo', 'Direito', 'pos', true, 'cowork_sales_navigator') on conflict do nothing;
      elsif lower(v_motivo_turma) in ('ribeirão preto','ribeirao preto') then
        insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, confirmada, fonte) values (v_pid, 'Universidade de São Paulo', 'ribeirao_preto', 'Direito (Ribeirão Preto)', 'graduacao', true, 'cowork_sales_navigator') on conflict do nothing;
      end if;
    else
      insert into formacoes (pessoa_id, instituicao, unidade, curso, grau, ano_inicio, ano_conclusao, confirmada, fonte)
      values (v_pid, 'Universidade de São Paulo', 'largo', 'Direito', 'graduacao', v_ano_ini, v_ano_fim, true, 'cowork_sales_navigator')
      on conflict (pessoa_id, instituicao, curso, grau) do update set ano_inicio = coalesce(excluded.ano_inicio, formacoes.ano_inicio),
        ano_conclusao = coalesce(excluded.ano_conclusao, formacoes.ano_conclusao), confirmada = true, fonte = 'cowork_sales_navigator', coletada_em = now();
    end if;

    -- vínculo atual, com início estimado pelo tempo no cargo
    v_anos := coalesce((substring(o->>'tempo_no_cargo' from '(\d+)\s*ano'))::int, 0);
    v_meses := coalesce((substring(o->>'tempo_no_cargo' from '(\d+)\s*m[eê]s'))::int, 0);
    v_inicio := case when o->>'tempo_no_cargo' is not null then (date_trunc('month', current_date) - make_interval(years => v_anos, months => v_meses))::date end;
    update vinculos set atual = false, fim = coalesce(fim, current_date) where pessoa_id = v_pid and atual and (coalesce(empresa_id,0) <> coalesce(v_emp_id,0) or coalesce(cargo,'') <> coalesce(o->>'cargo',''));
    insert into vinculos (pessoa_id, empresa_id, empresa_texto, cargo, inicio, atual, fonte)
    values (v_pid, v_emp_id, o->>'empresa', o->>'cargo', v_inicio, true, 'cowork_sales_navigator')
    on conflict (pessoa_id, coalesce(empresa_id,0), coalesce(cargo,'')) where atual do update set inicio = coalesce(excluded.inicio, vinculos.inicio), fonte = 'cowork_sales_navigator', visto_em = now();

    -- relação com o CEO
    v_desde := case when o->>'conectados_desde' ~ '^\d{2}/\d{2}/\d{4}$' then to_date(o->>'conectados_desde','DD/MM/YYYY') end;
    insert into relacao_ceo (pessoa_id, grau, conectados_desde, conversou, conexoes_em_comum, fonte)
    values (v_pid, case when o->>'grau' ~ '^[123]$' then (o->>'grau')::smallint end, v_desde,
      case lower(o->>'conversou_com_ceo') when 'sim' then true when 'não' then false when 'nao' then false end,
      case when o->>'conexoes_em_comum' ~ '^\d+$' then (o->>'conexoes_em_comum')::int end, 'cowork_sales_navigator')
    on conflict (pessoa_id) do update set grau = coalesce(excluded.grau, relacao_ceo.grau), conectados_desde = coalesce(excluded.conectados_desde, relacao_ceo.conectados_desde),
      conversou = coalesce(excluded.conversou, relacao_ceo.conversou), conexoes_em_comum = coalesce(excluded.conexoes_em_comum, relacao_ceo.conexoes_em_comum),
      fonte = 'cowork_sales_navigator', atualizado_em = now();

    -- sinais (substitui os desta fonte para a pessoa)
    delete from sinais where pessoa_id = v_pid and fonte = 'cowork_sales_navigator';
    if lower(coalesce(o->>'viu_perfil_ceo','')) like 'sim%' then insert into sinais (pessoa_id, tipo, fonte) values (v_pid, 'viu_perfil_ceo', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'interagiu_ceo_motim','')) like 'sim%' then insert into sinais (pessoa_id, tipo, valor, fonte) values (v_pid, 'interagiu_ceo_motim', o->>'interagiu_ceo_motim', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'segue_motim','')) = 'sim' then insert into sinais (pessoa_id, tipo, fonte) values (v_pid, 'segue_motim', 'cowork_sales_navigator'); end if;
    if lower(coalesce(o->>'mudou_cargo_recente','')) like 'sim%' then
      v_troca := case when o->>'mudou_cargo_recente' ~ '\d{2}/\d{4}' then to_date('01/'||substring(o->>'mudou_cargo_recente' from '(\d{2}/\d{4})'),'DD/MM/YYYY') end;
      insert into sinais (pessoa_id, tipo, data, fonte) values (v_pid, 'troca_cargo', v_troca, 'cowork_sales_navigator');
    end if;
    if o->>'sinais' is not null then insert into sinais (pessoa_id, tipo, valor, fonte) values (v_pid,
      case when o->>'sinais' ~* 'troc|emprego|cargo' then 'troca_cargo' when o->>'sinais' ~* 'public' then 'publicacao' else 'outro' end, o->>'sinais', 'cowork_sales_navigator'); end if;

    if not v_fora then
      -- perfil profissional
      v_seg := (replace(substring(o->>'publicacao' from '([\d\.]+)\s*seguidor'), '.', ''))::int;
      v_freq := lower(trim(substring(o->>'publicacao' from ';\s*([a-zA-Zçã]+)')));
      v_comp := nullif(trim(split_part(coalesce(o->>'competencias_idiomas',''), ';', 1)), '');
      v_idio := nullif(trim(split_part(coalesce(o->>'competencias_idiomas',''), ';', 2)), '');
      insert into perfil_profissional (pessoa_id, resumo_sobre, seguidores, frequencia_publicacao, recomendacoes, competencias, idiomas, carreira_anterior, ganchos, fonte)
      values (v_pid, o->>'resumo_sobre', v_seg, case when v_freq in ('semanal','mensal','rara','nunca') then v_freq end, o->>'recomendacoes', v_comp, v_idio, o->>'carreira_anterior',
        coalesce(array(select trim(x) from unnest(string_to_array(o->>'ganchos_personalizacao', ';')) x where trim(x) <> ''), '{}'), 'cowork_sales_navigator')
      on conflict (pessoa_id) do update set resumo_sobre = coalesce(excluded.resumo_sobre, perfil_profissional.resumo_sobre), seguidores = coalesce(excluded.seguidores, perfil_profissional.seguidores),
        frequencia_publicacao = coalesce(excluded.frequencia_publicacao, perfil_profissional.frequencia_publicacao), recomendacoes = coalesce(excluded.recomendacoes, perfil_profissional.recomendacoes),
        competencias = coalesce(excluded.competencias, perfil_profissional.competencias), idiomas = coalesce(excluded.idiomas, perfil_profissional.idiomas),
        carreira_anterior = coalesce(excluded.carreira_anterior, perfil_profissional.carreira_anterior),
        ganchos = case when cardinality(excluded.ganchos) > 0 then excluded.ganchos else perfil_profissional.ganchos end, coletado_em = now();
      -- contatos que a conexão deixa à vista (decisão 34: só para a caixa pessoal do CEO)
      if o->>'email_contato' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(o->>'email_contato'), 'linkedin_contato_1o_grau', 'visto_no_perfil') on conflict do nothing; end if;
      if o->>'telefone_contato' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'telefone', regexp_replace(o->>'telefone_contato','[^0-9+]','','g'), 'linkedin_contato_1o_grau', 'visto_no_perfil') on conflict do nothing; end if;
      n_ok := n_ok + 1;
    else
      n_fora := n_fora + 1;
    end if;

    -- registro bruto
    insert into registros_fonte (fonte, id_na_fonte, pessoa_id, empresa_id, lote, dados)
    select 'cowork_sales_navigator', v_slug, v_pid, v_emp_id, 'cowork-1o-grau-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')),
      case when v_fora then jsonb_build_object('turma', o->>'turma', 'observacao', o->>'observacao', 'papel_sugerido', o->>'papel_sugerido') else o end
    where not exists (select 1 from registros_fonte r where r.fonte = 'cowork_sales_navigator' and r.id_na_fonte = v_slug and r.lote = 'cowork-1o-grau-'||coalesce(left(o->>'sessao',10), to_char(now(),'YYYY-MM-DD')));
  end loop;
  return jsonb_build_object('carregadas', n_ok, 'fora_sem_graduacao', n_fora);
end $function$
;

CREATE OR REPLACE FUNCTION banco_central.carga_export_linkedin(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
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
    if r->>'email' is not null then insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(r->>'email'), 'export_ceo_conexoes', 'visto_no_perfil') on conflict do nothing; end if;
    for x in select jsonb_array_elements_text(coalesce(r->'emails_msg','[]')) loop
      insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'email', lower(x), 'export_ceo_mensagens', 'mandado_pela_pessoa') on conflict do nothing;
    end loop;
    for x in select jsonb_array_elements_text(coalesce(r->'tels','[]')) loop
      insert into contatos (pessoa_id, tipo, valor, origem, status) values (v_pid, 'telefone', x, 'export_ceo_mensagens', 'mandado_pela_pessoa') on conflict do nothing;
    end loop;
    n := n + 1;
  end loop;
  return jsonb_build_object('processadas', n, 'novas', n_novas);
end $function$
;

CREATE OR REPLACE FUNCTION banco_central.sincroniza_listas_apollo()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
declare n text;
begin
  select nome into n from banco_central.listas where id = new.lista_id and codigo like 'apollo\_%';
  if n is not null then
    update banco_central.pessoas set listas_apollo = array(select distinct unnest(listas_apollo || array[n]) order by 1) where id = new.pessoa_id;
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION banco_central.slug_pct(t text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'banco_central', 'pg_temp'
AS $function$
declare r text := ''; ch text; i int;
begin
  if t is null then return null; end if;
  t := lower(trim(both '/' from t));
  for i in 1..char_length(t) loop
    ch := substr(t, i, 1);
    if ch ~ '[a-z0-9_.%~-]' then r := r || ch;
    else r := r || (select string_agg('%' || substr(h, k, 2), '' order by k) from (select encode(convert_to(ch, 'UTF8'), 'hex') h) x, generate_series(1, length(encode(convert_to(ch, 'UTF8'), 'hex')), 2) k);
    end if;
  end loop;
  return r;
end $function$
;

-- Gatilhos.

CREATE TRIGGER trg_listas_apollo AFTER INSERT ON banco_central.pessoa_lista FOR EACH ROW EXECUTE FUNCTION banco_central.sincroniza_listas_apollo();

-- Visões (security_invoker: rodam com o privilégio de quem consulta).

create view banco_central.v_contatos with (security_invoker = true) as
 SELECT p.id,
    p.nome,
    p.cargo,
    e.nome AS empresa,
    e.porte_faixa,
    e.icp,
    e.crescimento_12m,
    e.setor,
    e.situacao_hubspot,
    p.papel,
    p.area,
    p.contexto,
    p.pais,
    f.ano_inicio,
    f.ano_conclusao,
    f.turma,
    r.grau AS grau_ceo,
    r.relacao AS relacao_ceo,
    r.conversou AS conversou_com_ceo,
    ( SELECT string_agg(c.valor, ', '::text) AS string_agg
           FROM banco_central.contatos c
          WHERE ((c.pessoa_id = p.id) AND (c.tipo = 'email'::text))) AS emails,
    ( SELECT string_agg(c.valor, ', '::text) AS string_agg
           FROM banco_central.contatos c
          WHERE ((c.pessoa_id = p.id) AND (c.tipo = 'telefone'::text))) AS telefones,
    array_to_string(p.listas_apollo, ', '::text) AS listas_apollo,
    ( SELECT string_agg(l.codigo, ', '::text ORDER BY l.codigo) AS string_agg
           FROM (banco_central.pessoa_lista pl
             JOIN banco_central.listas l ON ((l.id = pl.lista_id)))
          WHERE (pl.pessoa_id = p.id)) AS listas,
    p.linkedin_url,
    array_to_string(p.fontes, ', '::text) AS fontes,
    p.atualizado_em
   FROM (((banco_central.pessoas p
     LEFT JOIN banco_central.empresas e ON ((e.id = p.empresa_id)))
     LEFT JOIN banco_central.formacoes f ON (((f.pessoa_id = p.id) AND (f.instituicao = 'Universidade de São Paulo'::text) AND (f.curso = 'Direito'::text) AND (f.grau = 'graduacao'::text))))
     LEFT JOIN banco_central.relacao_ceo r ON ((r.pessoa_id = p.id)));

create view banco_central.v_fila_direito_usp with (security_invoker = true) as
 WITH base AS (
         SELECT p.id,
            p.nome,
            p.cargo,
            p.papel,
            p.area,
            p.contexto,
            p.pais,
            p.linkedin_url,
            p.listas_apollo,
            p.opt_out,
            p.piloto_usp,
            p.hubspot_id AS pessoa_hubspot_id,
            e.id AS empresa_id,
            e.nome AS empresa,
            e.porte_faixa,
            e.icp,
            e.crescimento_12m,
            e.setor,
            e.situacao_hubspot,
            f.ano_inicio,
            f.ano_conclusao,
            f.turma,
            f.confirmada AS graduacao_confirmada,
                CASE
                    WHEN (f.ano_inicio IS NOT NULL) THEN
                    CASE
                        WHEN (f.ano_inicio <= 2000) THEN 'antes'::text
                        WHEN (f.ano_inicio <= 2015) THEN 'contemporaneo'::text
                        ELSE 'depois'::text
                    END
                    WHEN (f.ano_conclusao IS NOT NULL) THEN
                    CASE
                        WHEN (f.ano_conclusao <= 2005) THEN 'antes'::text
                        WHEN (f.ano_conclusao <= 2020) THEN 'contemporaneo'::text
                        ELSE 'depois'::text
                    END
                    ELSE 'sem_ano'::text
                END AS epoca,
            r_1.grau AS grau_ceo,
            COALESCE(r_1.relacao,
                CASE
                    WHEN (r_1.grau = 1) THEN 'conexao_fria'::text
                    ELSE 'frio'::text
                END) AS relacao,
            r_1.conversou AS conversou_com_ceo,
            r_1.conexoes_em_comum,
            r_1.conectados_desde,
            (EXISTS ( SELECT 1
                   FROM banco_central.sinais s
                  WHERE ((s.pessoa_id = p.id) AND (s.tipo = 'viu_perfil_ceo'::text)))) AS viu_perfil_ceo,
            (EXISTS ( SELECT 1
                   FROM banco_central.sinais s
                  WHERE ((s.pessoa_id = p.id) AND (s.tipo = 'interagiu_ceo_motim'::text)))) AS interagiu_ceo_motim,
            (EXISTS ( SELECT 1
                   FROM banco_central.sinais s
                  WHERE ((s.pessoa_id = p.id) AND (s.tipo = 'segue_motim'::text)))) AS segue_motim,
            (EXISTS ( SELECT 1
                   FROM banco_central.sinais s
                  WHERE ((s.pessoa_id = p.id) AND (s.tipo = 'troca_cargo'::text) AND ((s.data IS NULL) OR (s.data >= (CURRENT_DATE - 365)))))) AS troca_cargo_recente,
            pl.status AS status_lista,
            pl.motivo_saida AS motivo_saida_marcado,
            (EXISTS ( SELECT 1
                   FROM banco_central.abordagens a
                  WHERE (a.pessoa_id = p.id))) AS ja_abordado,
            ( SELECT string_agg(c.valor, ', '::text) AS string_agg
                   FROM banco_central.contatos c
                  WHERE ((c.pessoa_id = p.id) AND (c.tipo = 'email'::text))) AS emails,
            pp.ganchos
           FROM (((((banco_central.pessoas p
             JOIN banco_central.pessoa_lista pl ON (((pl.pessoa_id = p.id) AND (pl.lista_id = ( SELECT listas.id
                   FROM banco_central.listas
                  WHERE (listas.codigo = 'direito_usp'::text))))))
             LEFT JOIN banco_central.empresas e ON ((e.id = p.empresa_id)))
             LEFT JOIN banco_central.formacoes f ON (((f.pessoa_id = p.id) AND (f.instituicao = 'Universidade de São Paulo'::text) AND (f.curso = 'Direito'::text) AND (f.grau = 'graduacao'::text))))
             LEFT JOIN banco_central.relacao_ceo r_1 ON ((r_1.pessoa_id = p.id)))
             LEFT JOIN banco_central.perfil_profissional pp ON ((pp.pessoa_id = p.id)))
        ), regras AS (
         SELECT b.id,
            b.nome,
            b.cargo,
            b.papel,
            b.area,
            b.contexto,
            b.pais,
            b.linkedin_url,
            b.listas_apollo,
            b.opt_out,
            b.piloto_usp,
            b.pessoa_hubspot_id,
            b.empresa_id,
            b.empresa,
            b.porte_faixa,
            b.icp,
            b.crescimento_12m,
            b.setor,
            b.situacao_hubspot,
            b.ano_inicio,
            b.ano_conclusao,
            b.turma,
            b.graduacao_confirmada,
            b.epoca,
            b.grau_ceo,
            b.relacao,
            b.conversou_com_ceo,
            b.conexoes_em_comum,
            b.conectados_desde,
            b.viu_perfil_ceo,
            b.interagiu_ceo_motim,
            b.segue_motim,
            b.troca_cargo_recente,
            b.status_lista,
            b.motivo_saida_marcado,
            b.ja_abordado,
            b.emails,
            b.ganchos,
            COALESCE(b.motivo_saida_marcado,
                CASE
                    WHEN b.opt_out THEN 'opt_out'::text
                    WHEN (b.relacao = 'proximo_demais'::text) THEN 'proximo_demais'::text
                    WHEN b.piloto_usp THEN 'piloto'::text
                    WHEN (b.situacao_hubspot = ANY (ARRAY['cliente'::text, 'ex_cliente'::text, 'negociacao_aberta'::text])) THEN b.situacao_hubspot
                    WHEN (b.pessoa_hubspot_id IS NOT NULL) THEN 'contato_hubspot'::text
                    WHEN (b.contexto = 'escritorio_advocacia'::text) THEN 'escritorio'::text
                    WHEN (b.contexto = 'academia'::text) THEN 'academia'::text
                    WHEN (b.contexto = 'setor_publico'::text) THEN 'setor_publico'::text
                    WHEN (b.papel = 'fora'::text) THEN 'outro'::text
                    ELSE NULL::text
                END) AS motivo_saida,
                CASE
                    WHEN ((b.relacao = 'conhecido'::text) AND (b.papel = 'decisor'::text)) THEN 1
                    WHEN ((b.relacao = 'conhecido'::text) AND (b.papel = 'ponte'::text)) THEN 2
                    WHEN ((b.papel = 'decisor'::text) AND (b.pais IS NOT NULL) AND (b.pais <> 'Brazil'::text)) THEN 5
                    WHEN (b.papel = 'decisor'::text) THEN 3
                    WHEN (b.papel = 'ponte'::text) THEN 4
                    ELSE NULL::integer
                END AS microcluster,
            LEAST(100, GREATEST(0, (((((((((((((
                CASE
                    WHEN (b.relacao = 'conhecido'::text) THEN 28
                    WHEN (b.grau_ceo = 1) THEN 10
                    ELSE 0
                END +
                CASE
                    WHEN (b.icp = 'sim'::text) THEN 22
                    ELSE 0
                END) +
                CASE
                    WHEN (b.setor ~* '(software|tecnolog|technology|saas|internet|marketing|comunica|publicidade|advertising|m[ií]dia|media|produtora|financ|banco|bank|fintech|seguro|insurance|educa|education)'::text) THEN 10
                    WHEN (b.setor ~* '(aliment|food|varejo|retail|bebida|beverage)'::text) THEN '-5'::integer
                    ELSE 0
                END) +
                CASE
                    WHEN (b.papel = 'decisor'::text) THEN 12
                    WHEN (b.papel = 'ponte'::text) THEN 10
                    ELSE 0
                END) +
                CASE
                    WHEN (b.area = 'marketing_comunicacao'::text) THEN 8
                    ELSE 0
                END) +
                CASE
                    WHEN b.viu_perfil_ceo THEN 6
                    ELSE 0
                END) +
                CASE
                    WHEN b.interagiu_ceo_motim THEN 5
                    ELSE 0
                END) +
                CASE
                    WHEN b.segue_motim THEN 3
                    ELSE 0
                END) +
                CASE
                    WHEN b.troca_cargo_recente THEN 4
                    ELSE 0
                END) +
                CASE
                    WHEN (COALESCE(b.crescimento_12m, (0)::numeric) >= 0.15) THEN 2
                    ELSE 0
                END) +
                CASE
                    WHEN (b.epoca = 'contemporaneo'::text) THEN 7
                    ELSE 0
                END) +
                CASE
                    WHEN (b.turma = 179) THEN 5
                    ELSE 0
                END) +
                CASE
                    WHEN (b.emails IS NOT NULL) THEN 2
                    ELSE 0
                END) -
                CASE
                    WHEN (b.situacao_hubspot = 'negociacao_perdida'::text) THEN 15
                    ELSE 0
                END))) AS nota
           FROM base b
        )
 SELECT id,
    nome,
    cargo,
    papel,
    area,
    contexto,
    pais,
    linkedin_url,
    listas_apollo,
    opt_out,
    piloto_usp,
    pessoa_hubspot_id,
    empresa_id,
    empresa,
    porte_faixa,
    icp,
    crescimento_12m,
    setor,
    situacao_hubspot,
    ano_inicio,
    ano_conclusao,
    turma,
    graduacao_confirmada,
    epoca,
    grau_ceo,
    relacao,
    conversou_com_ceo,
    conexoes_em_comum,
    conectados_desde,
    viu_perfil_ceo,
    interagiu_ceo_motim,
    segue_motim,
    troca_cargo_recente,
    status_lista,
    motivo_saida_marcado,
    ja_abordado,
    emails,
    ganchos,
    motivo_saida,
    microcluster,
    nota,
    row_number() OVER (PARTITION BY empresa_id ORDER BY (motivo_saida IS NULL) DESC, nota DESC, id) AS ordem_na_empresa,
    ((motivo_saida IS NULL) AND (NOT ja_abordado)) AS elegivel
   FROM regras r;

-- Acréscimo de 18/11/2026, depois do dump: a visão v_pessoas_completo, com o
-- texto exato da migração aplicada em produção. Depende da v_fila_direito_usp.

create or replace view banco_central.v_pessoas_completo with (security_invoker = true) as
with vin as (
  select distinct on (v.pessoa_id) v.pessoa_id, v.cargo, v.empresa_id, v.empresa_texto, v.inicio, v.fonte
  from banco_central.vinculos v
  where v.atual
  order by v.pessoa_id,
    case v.fonte when 'cowork_sales_navigator' then 1 when 'export_linkedin_ceo' then 2 when 'hubspot' then 3 when 'apollo' then 4 else 5 end,
    v.visto_em desc
), ct as (
  select c.pessoa_id,
    (array_agg(c.valor order by
       case when c.origem = 'apollo' and c.status = 'verified' then 1 when c.origem like 'linkedin_contato%' then 2 when c.origem = 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) !~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_trabalho,
    (array_agg(c.origem order by
       case when c.origem = 'apollo' and c.status = 'verified' then 1 when c.origem like 'linkedin_contato%' then 2 when c.origem = 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) !~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_trabalho_origem,
    (array_agg(c.valor order by case c.origem when 'export_ceo_mensagens' then 1 when 'linkedin_contato_1o_grau' then 2 when 'export_ceo_conexoes' then 3 else 4 end)
       filter (where c.tipo = 'email' and split_part(c.valor, '@', 2) ~* '^(gmail|hotmail|yahoo|outlook|live|icloud|me|uol|bol|terra|ig|globo|msn|aol|protonmail)\.'))[1] as email_pessoal,
    (array_agg(c.valor order by case c.origem when 'export_ceo_mensagens' then 1 when 'linkedin_contato_1o_grau' then 2 else 3 end)
       filter (where c.tipo = 'telefone' and coalesce(c.status, '') <> 'work_hq'))[1] as telefone_direto,
    (array_agg(c.valor) filter (where c.tipo = 'telefone' and c.status = 'work_hq'))[1] as telefone_empresa,
    string_agg(distinct c.valor, ', ') filter (where c.tipo = 'email') as emails_todos,
    string_agg(distinct c.valor, ', ') filter (where c.tipo = 'telefone') as telefones_todos,
    bool_or(c.origem in ('export_ceo_conexoes', 'export_ceo_mensagens', 'linkedin_contato_1o_grau')) as contato_so_caixa_do_ceo
  from banco_central.contatos c group by c.pessoa_id
), ls as (
  select pl.pessoa_id,
    string_agg(l.codigo, ', ' order by l.codigo) as listas,
    bool_or(l.codigo = 'direito_usp' and pl.status <> 'fora_da_fila') as direito_usp,
    max(pl.motivo_saida) filter (where l.codigo = 'direito_usp') as direito_usp_motivo_saida,
    bool_or(l.codigo = 'usp_novembro_2026') as candidato_teste_novembro,
    bool_or(l.codigo = 'linkedin_conversas_ceo') as conversou_linkedin
  from banco_central.pessoa_lista pl join banco_central.listas l on l.id = pl.lista_id
  group by pl.pessoa_id
), sg as (
  select s.pessoa_id,
    bool_or(s.tipo = 'viu_perfil_ceo') as viu_perfil_ceo,
    bool_or(s.tipo = 'interagiu_ceo_motim') as interagiu_ceo_motim,
    bool_or(s.tipo = 'segue_motim') as segue_motim,
    bool_or(s.tipo = 'troca_cargo' and (s.data is null or s.data >= current_date - 365)) as troca_cargo_recente,
    max(s.data) filter (where s.tipo = 'troca_cargo') as troca_cargo_em
  from banco_central.sinais s where s.pessoa_id is not null group by s.pessoa_id
)
select
  p.id, p.nome,
  coalesce(vin.cargo, p.cargo) as cargo,
  coalesce(vin.fonte, case when p.cargo is not null then 'pessoas' end) as cargo_fonte,
  e.nome as empresa, vin.inicio as no_cargo_desde,
  p.papel, p.papel_fonte, p.area, p.contexto, p.cidade, p.pais,
  e.setor, e.porte_faixa, e.icp, e.crescimento_12m, e.situacao_hubspot, e.warm_leads_prioridade, e.warm_leads_rotulo,
  exists (select 1 from banco_central.empresa_lista el join banco_central.listas l2 on l2.id = el.lista_id
          where el.empresa_id = e.id and l2.codigo = 'linkedin_empresas_seguidas_ceo') as empresa_seguida_pelo_ceo,
  coalesce(ls.direito_usp, false) as direito_usp, ls.direito_usp_motivo_saida,
  f.ano_inicio, f.ano_conclusao, f.turma,
  case
    when f.ano_inicio is not null then case when f.ano_inicio <= 2000 then 'antes' when f.ano_inicio <= 2015 then 'contemporaneo' else 'depois' end
    when f.ano_conclusao is not null then case when f.ano_conclusao <= 2005 then 'antes' when f.ano_conclusao <= 2020 then 'contemporaneo' else 'depois' end
  end as epoca,
  (f.turma = 179) as mesma_turma_ceo,
  fila.microcluster, fila.nota, fila.elegivel as elegivel_direito_usp,
  coalesce(ls.candidato_teste_novembro, false) as candidato_teste_novembro,
  r.grau as grau_ceo, r.relacao as relacao_ceo, r.conectados_desde,
  coalesce(r.conversou, false) as conversou_com_ceo, r.conversas, r.mensagens_total, r.primeira_mensagem_em, r.ultima_mensagem_em, r.quem_iniciou,
  r.convite_direcao, r.convite_em, r.endossos_do_contato, r.endossos_do_ceo, r.ceo_recomendou, r.ceo_segue, r.conexoes_em_comum,
  coalesce(sg.viu_perfil_ceo, false) as viu_perfil_ceo, coalesce(sg.interagiu_ceo_motim, false) as interagiu_ceo_motim,
  coalesce(sg.segue_motim, false) as segue_motim, coalesce(sg.troca_cargo_recente, false) as troca_cargo_recente, sg.troca_cargo_em,
  pp.resumo_sobre, pp.seguidores, array_to_string(pp.ganchos, '; ') as ganchos,
  ct.email_trabalho, ct.email_trabalho_origem, ct.email_pessoal, ct.telefone_direto, ct.telefone_empresa, ct.emails_todos, ct.telefones_todos,
  coalesce(ct.contato_so_caixa_do_ceo, false) as contato_so_caixa_do_ceo,
  ls.listas, array_to_string(p.listas_apollo, ', ') as listas_apollo, array_to_string(p.fontes, ', ') as fontes,
  p.linkedin_url, p.hubspot_id, p.apollo_id, p.opt_out, p.criado_em, p.atualizado_em
from banco_central.pessoas p
left join vin on vin.pessoa_id = p.id
left join banco_central.empresas e on e.id = coalesce(vin.empresa_id, p.empresa_id)
left join banco_central.formacoes f on f.pessoa_id = p.id and f.instituicao = 'Universidade de São Paulo' and f.curso = 'Direito' and f.grau = 'graduacao'
left join banco_central.relacao_ceo r on r.pessoa_id = p.id
left join banco_central.perfil_profissional pp on pp.pessoa_id = p.id
left join ct on ct.pessoa_id = p.id
left join ls on ls.pessoa_id = p.id
left join sg on sg.pessoa_id = p.id
left join banco_central.v_fila_direito_usp fila on fila.id = p.id;
comment on view banco_central.v_pessoas_completo is 'Visão única: uma linha por pessoa com todas as fontes (Apollo, Cowork, export do LinkedIn do CEO, HubSpot, warm leads). Cargo e empresa pela ordem Cowork, export do LinkedIn, HubSpot, Apollo; cargo_fonte diz a origem. contato_so_caixa_do_ceo = verdadeiro quando há contato vindo da rede do CEO, que só pode ser usado pela caixa pessoal dele (decisão 34).';
revoke all on banco_central.v_pessoas_completo from public, anon, authenticated, service_role;

-- Comentários.

comment on table banco_central.cargas_temporarias is 'Autorização de cargas pontuais por função temporária: guarda só o hash do código, com validade curta. Apagar a linha revoga.';

comment on column banco_central.formacoes.turma is 'Turma do Largo São Francisco: ano de início menos 1827.';

comment on column banco_central.listas.tipo is 'afinidade: a lista de venda (direito_usp, warm_leads); origem: de onde a pessoa veio (lista do Apollo, busca do Sales Navigator, planilha); campanha: um teste ou cadência (usp_novembro_2026).';

comment on table banco_central.marcacoes_v0 is 'v0: listas, origens e marcas de processo misturadas como texto. Substituída em 18/11/2026 por listas, pessoa_lista e empresa_lista. Só leitura.';

comment on column banco_central.pessoas.direito_usp is 'v0: mantida por compatibilidade. A fonte é a tabela formacoes e a lista direito_usp.';

comment on column banco_central.pessoas.direito_usp_epoca is 'v0, sem uso: a época é calculada na v_fila_direito_usp a partir de formacoes.';

comment on column banco_central.pessoas.empresa_id is 'Empresa atual. O histórico está em vinculos.';

comment on column banco_central.pessoas.listas_apollo is 'Listas do Apollo de onde a pessoa veio (o nome de cada lista, como está no Apollo). Mantida pelo gatilho a partir de banco_central.pessoa_lista.';

comment on column banco_central.relacao_ceo.mensagens_total is 'Resumo das conversas no LinkedIn do CEO (export oficial). O texto das mensagens não é guardado.';

comment on column banco_central.relacao_ceo.quem_iniciou is 'Quem mandou a primeira mensagem da conversa mais antiga.';

comment on column banco_central.relacao_ceo.relacao is 'Só o CEO marca conhecido ou próximo demais.';

comment on view banco_central.v_fila_direito_usp is 'Fila da Direito USP. Época contemporânea = esteve na faculdade entre 2006 e 2015, a janela de convivência do CEO. Nota v2.2 (18/11/2026), de 0 a 100, pesos pelo Estudo Revenue; os de hipótese são relidos depois do report de 07/12.';

-- Segurança, como em produção: RLS ligada e forçada em toda tabela, sem
-- política nenhuma, e nenhum privilégio para public, anon, authenticated e
-- service_role no esquema, nas tabelas, nas visões, nas sequências e nas funções.

alter table banco_central.abordagens enable row level security;
alter table banco_central.abordagens force row level security;
alter table banco_central.cargas_temporarias enable row level security;
alter table banco_central.cargas_temporarias force row level security;
alter table banco_central.contatos enable row level security;
alter table banco_central.contatos force row level security;
alter table banco_central.empresa_lista enable row level security;
alter table banco_central.empresa_lista force row level security;
alter table banco_central.empresas enable row level security;
alter table banco_central.empresas force row level security;
alter table banco_central.formacoes enable row level security;
alter table banco_central.formacoes force row level security;
alter table banco_central.lapides enable row level security;
alter table banco_central.lapides force row level security;
alter table banco_central.listas enable row level security;
alter table banco_central.listas force row level security;
alter table banco_central.marcacoes_v0 enable row level security;
alter table banco_central.marcacoes_v0 force row level security;
alter table banco_central.perfil_profissional enable row level security;
alter table banco_central.perfil_profissional force row level security;
alter table banco_central.pessoa_lista enable row level security;
alter table banco_central.pessoa_lista force row level security;
alter table banco_central.pessoas enable row level security;
alter table banco_central.pessoas force row level security;
alter table banco_central.registros_fonte enable row level security;
alter table banco_central.registros_fonte force row level security;
alter table banco_central.relacao_ceo enable row level security;
alter table banco_central.relacao_ceo force row level security;
alter table banco_central.responsaveis_marketing enable row level security;
alter table banco_central.responsaveis_marketing force row level security;
alter table banco_central.sinais enable row level security;
alter table banco_central.sinais force row level security;
alter table banco_central.vinculos enable row level security;
alter table banco_central.vinculos force row level security;

revoke all on schema banco_central from public, anon, authenticated, service_role;
revoke all on all tables in schema banco_central from public, anon, authenticated, service_role;
revoke all on all sequences in schema banco_central from public, anon, authenticated, service_role;
revoke all on all functions in schema banco_central from public, anon, authenticated, service_role;
