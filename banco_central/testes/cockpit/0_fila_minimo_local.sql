-- Só para o ensaio fora do Supabase (run_local_2.sh e mutantes_2.py), depois do 0_banco_central_minimo_local.sql. Nunca
-- rodar no Supabase.
-- As 4 tabelas e a 1 visão do banco_central que a cockpit_2 (MOT-477) lê além das 9 visões da cockpit_1, com as mesmas
-- colunas e tipos de produção (information_schema.columns, medido em 17/12/2026). A visão v_historico_pessoa vira tabela,
-- como as v_* do outro arquivo. Sem grant nenhum, para o ensaio pegar qualquer leitura que não passe pela função.
-- Os checks de produção vão junto (pg_constraint, 17/12/2026): o ensaio confere que cada valor deles tem linha.

create table banco_central.empresas (
  id bigint, chave text, chave_fraca boolean, nome text, dominio text, linkedin_url text, funcionarios integer,
  porte_faixa text check (porte_faixa is null or porte_faixa in ('1-50', '51-200', '201-500', '51-500', '501-1000',
    '1001-5000', '5001-10000', '10001+', 'fora_51_500_ou_sem_dado', 'sem_dado')),
  setor text, cidade text, pais text,
  icp text check (icp is null or icp in ('sim', 'nao_501_1000', 'nao_mais_1000', 'nao_ate_50', 'nao_fora_do_alvo',
    'sem_dado')),
  hubspot_id text, apollo_id text,
  situacao_hubspot text check (situacao_hubspot is null or situacao_hubspot in ('cliente', 'ex_cliente',
    'negociacao_aberta', 'negociacao_perdida', 'lead', 'nenhuma')),
  warm_leads_prioridade text, warm_leads_rotulo text, agencia_ou_time_pr boolean, observacoes text,
  criado_em timestamptz, atualizado_em timestamptz, porte_fonte text, porte_em date, crescimento_12m numeric,
  setor_fonte text);

create table banco_central.pessoas (
  id bigint, chave text, nome text, cargo text, empresa_id bigint, linkedin_url text, cidade text, pais text,
  senioridade text, departamento text,
  papel text check (papel is null or papel in ('decisor', 'ponte', 'fora', 'a_classificar')),
  contexto text check (contexto is null or contexto in ('empresa', 'escritorio_advocacia', 'academia', 'setor_publico',
    'entidade_classe', 'imprensa', 'autonomo', 'sem_cargo')),
  direito_usp boolean, direito_usp_turma integer,
  direito_usp_epoca text check (direito_usp_epoca is null or direito_usp_epoca in ('antes', 'contemporaneo', 'depois',
    'sem_ano')),
  direito_usp_graduacao_confirmada boolean,
  grau_ceo text check (grau_ceo is null or grau_ceo in ('1', '2', '3')),
  conexao_ceo_desde date, conversou_com_ceo boolean,
  relacao_ceo text check (relacao_ceo is null or relacao_ceo in ('conhecido', 'conexao_fria', 'frio', 'proximo_demais')),
  hubspot_id text, apollo_id text, piloto_usp boolean, opt_out boolean, excluido_motivo text, fontes text[],
  criado_em timestamptz, atualizado_em timestamptz, listas_apollo text[], papel_fonte text,
  area text check (area is null or area in ('marketing_comunicacao', 'juridico', 'compliance_risco', 'regulatorio',
    'relacoes_governamentais', 'financeiro', 'gestao_geral', 'outra')),
  formacao_completa text, formacao_completa_fonte text);

-- status não tem check em produção (texto livre da carga); a função usa uma lista fechada.
create table banco_central.contatos (
  id bigint, pessoa_id bigint, tipo text check (tipo in ('email', 'telefone')), valor text, origem text, status text,
  visto_em timestamptz);

create table banco_central.historico_contatos (
  id bigint, fonte text check (fonte in ('pipedrive', 'rd_station', 'apollo', 'hubspot')), id_na_fonte text,
  chave_linkedin text, emails text[], apollo_id text, hubspot_id text, empresa_nome text, empresa_nome_norm text,
  empresa_dominio text, empresa_linkedin text,
  bloqueio text check (bloqueio in ('descadastro', 'recusou_comunicacao', 'eliminacao_lgpd')),
  carga_id bigint, criado_em timestamptz, atualizado_em timestamptz);

create table banco_central.v_historico_pessoa (pessoa_id bigint, contato_id bigint, casou_por text);

revoke all on schema banco_central from public, anon, authenticated;
do $$
declare t text;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'banco_central' and c.relkind = 'r' loop
    execute format('revoke all on table banco_central.%I from public, anon, authenticated', t);
  end loop;
end;
$$;
