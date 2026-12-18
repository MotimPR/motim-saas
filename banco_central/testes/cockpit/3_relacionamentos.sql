-- Ensaio da migração cockpit_3_relacionamentos (MOT-496): cockpit.ler_relacionamentos(dia) devolve as 3 abas de
-- Relacionamentos com nome, empresa e contato, só para membro, sem nunca mostrar excluído, opt-out, bloqueio ou
-- "não quero", e sem coluna além da lista.
-- Roda num banco com a saas_geo_1 a saas_geo_4, o banco_central mínimo (0_banco_central_minimo_local.sql,
-- 0_fila_minimo_local.sql e 0_relacionamentos_minimo_local.sql), a cockpit_1, a cockpit_2 e a cockpit_3, numa chamada
-- só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Só dados INVENTADOS: contas teste-rel*@motim.cc e
-- de um domínio inventado, nomes "Pessoa … Teste", e-mails @exemplo.test, telefones +55 11 0000-…, perfis
-- teste-…-inventado, ids 00000000-0000-4000-8000-0000000e…., e o dia 15/12/2026.
--
-- Quem nunca pode aparecer: o nome, o cargo, o contexto e a interação começam com BLOQUEADA (opt-out, excluido_motivo,
-- cada bloqueio do histórico, "não quero" em outra inscrição, "não quero" em inscrição excluída, relacionamento
-- excluído, pessoa apagada). Controles negativos que aparecem: a pessoa 27 tem histórico SEM bloqueio; a pessoa 29 tem
-- respostas interessado, neutro e indicou e um "não quero" EXCLUÍDO.
--
-- Frase-sentinela em TODA coluna que a função não pode mostrar (achado da revisão da #131): depois dos inserts, toda
-- coluna das tabelas e visões do banco_central fora da lista de livres (o que a tela mostra, as categorias com check e
-- as colunas de filtro e de junção) recebe a sentinela do tipo dela: texto, jsonb e lista viram
-- "SENTINELA-NAO-PODE-SAIR"; data vira 1901-02-03; data e hora vira 1901-02-03 12:00 UTC; número vira 987654321
-- (smallint: 32123). Booleano não tem valor-sentinela: o caso r9 inverte toda coluna booleana fora da lista e confere
-- que a saída não muda. O controle confere que a sentinela está em toda coluna marcada e que todo valor de check das
-- tabelas que a função lê tem linha.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   r1  execute de ler_relacionamentos só para authenticated: nem public, nem anon, nem service_role
--   r2  as funções de cockpit que authenticated executa são exatamente ler_fila_do_dia, ler_painel_do_dia e
--       ler_relacionamentos; anon não executa nenhuma; o esquema segue sem usage para anon e sem create para
--       authenticated
--   r3  security definer, stable, search_path vazio, dono com bypassrls
--   r4  quem não é membro lê 0 linhas (sem conta, Google de outro domínio, e-mail e senha de @motim.cc); anon nem
--       executa (42501)
--   r5  membro, dia 15/12/2026: o JSON inteiro é o esperado (as 3 abas pela situacao, concluido no histórico, a faixa
--       e a ordem da aba Retomar, dias de atraso, a reunião mais recente sem a excluída, o histórico da conversa sem a
--       interação excluída e com o teto de 20, empresa do relacionamento antes da da pessoa, e-mail e telefone pela
--       ordem de status, campo em branco nulo, faixa nula fora da aba Retomar)
--   r6  LGPD e "não quero": nenhum BLOQUEADA na saída, nenhum relacionamento de pessoa bloqueada; controles: as
--       pessoas 27 e 29 aparecem, e cada relacionamento bloqueado estaria em "até hoje"
--   r7  forma: as chaves de cima, de contagens e de sem_dado são exatamente as da lista; cada item tem exatamente as
--       24 chaves; cada entrada do histórico tem exatamente em, canal e resumo
--   r8  sem coluna além da lista: nenhuma sentinela (texto, data ou número), ADIVINHADO ou DESCONHECIDO na saída;
--       controle: a sentinela está em toda coluna marcada de toda tabela com linha, e todo valor de check tem linha
--   r9  booleano: inverter toda coluna booleana fora da lista não muda a saída; controle: há coluna invertida
--   r10 o membro, logado, não lê o banco_central direto (permission denied em cada tabela)
--   r11 coerência: cada contagem é o tamanho da lista, e retomar = até hoje + agendados + sem data
--   r12 sem dia (null), a função usa hoje em São Paulo; um dia no futuro também vira hoje

create function pg_temp.item(
  relacionamento bigint, situacao text, nome text, motivo_abertura text default null, canal text default null,
  contexto text default null, proximo_passo text default null, prometido text default null,
  responsavel text default null, retomar_em date default null, retomar_mes date default null, faixa text default null,
  dias_de_atraso int default null, atualizado_em date default '2026-12-01', estrategia text default 'est_a',
  inscricao bigint default null, reuniao_situacao text default null, reuniao_em date default null,
  historico jsonb default '[]', cargo text default null, empresa text default 'Empresa Dois Teste',
  email text default null, telefone text default null, linkedin text default null)
returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'relacionamento', relacionamento, 'situacao', situacao, 'motivo_abertura', motivo_abertura, 'canal', canal,
    'contexto', contexto, 'proximo_passo', proximo_passo, 'prometido', prometido, 'responsavel', responsavel,
    'retomar_em', retomar_em, 'retomar_mes', retomar_mes, 'faixa', faixa, 'dias_de_atraso', dias_de_atraso,
    'atualizado_em', atualizado_em, 'estrategia', estrategia, 'inscricao', inscricao,
    'reuniao_situacao', reuniao_situacao, 'reuniao_em', reuniao_em, 'historico', historico, 'nome', nome,
    'cargo', cargo, 'empresa', empresa, 'email', email, 'telefone', telefone, 'linkedin', linkedin)
$$;

do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000e0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000e0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000e0003';
  sentinela constant text := 'SENTINELA-NAO-PODE-SAIR';
  s_data constant date := '1901-02-03';
  s_hora constant timestamptz := '1901-02-03 12:00+00';
  s_num constant bigint := 987654321;
  s_curto constant smallint := 32123;
  -- o que a tela mostra, as categorias com check (não aceitam a sentinela) e as colunas de filtro e de junção
  livres constant text[] := array[
    'v_relacionamentos.id', 'v_relacionamentos.pessoa_id', 'v_relacionamentos.empresa_id',
    'v_relacionamentos.estrategia_id', 'v_relacionamentos.inscricao_id', 'v_relacionamentos.situacao',
    'v_relacionamentos.motivo_abertura', 'v_relacionamentos.contexto', 'v_relacionamentos.proximo_passo',
    'v_relacionamentos.prometido', 'v_relacionamentos.canal', 'v_relacionamentos.responsavel',
    'v_relacionamentos.retomar_em', 'v_relacionamentos.retomar_mes', 'v_relacionamentos.criado_em',
    'v_relacionamentos.atualizado_em', 'v_relacionamentos.excluido_em',
    'v_relacionamento_interacoes.id', 'v_relacionamento_interacoes.relacionamento_id',
    'v_relacionamento_interacoes.em', 'v_relacionamento_interacoes.canal', 'v_relacionamento_interacoes.resumo',
    'v_relacionamento_interacoes.excluido_em',
    'pessoas.id', 'pessoas.nome', 'pessoas.cargo', 'pessoas.empresa_id', 'pessoas.linkedin_url', 'pessoas.opt_out',
    'pessoas.excluido_motivo', 'pessoas.papel', 'pessoas.contexto', 'pessoas.direito_usp_epoca', 'pessoas.grau_ceo',
    'pessoas.relacao_ceo', 'pessoas.area',
    'empresas.id', 'empresas.nome', 'empresas.porte_faixa', 'empresas.icp', 'empresas.situacao_hubspot',
    'contatos.id', 'contatos.pessoa_id', 'contatos.tipo', 'contatos.valor', 'contatos.status',
    'historico_contatos.id', 'historico_contatos.fonte', 'historico_contatos.bloqueio',
    'v_historico_pessoa.pessoa_id', 'v_historico_pessoa.contato_id',
    'inscricoes.id', 'inscricoes.pessoa_id', 'inscricoes.excluido_em',
    -- a chave de contato e a da pessoa ficam nulas: com a sentinela em todas, o "não quero" da inscrição sem pessoa
    -- (cockpit_4) casaria toda inscrição com toda outra
    'inscricoes.chave_contato', 'pessoas.chave',
    'v_respostas.inscricao_id', 'v_respostas.interesse', 'v_respostas.excluido_em',
    'v_reunioes.id', 'v_reunioes.inscricao_id', 'v_reunioes.situacao', 'v_reunioes.data_reuniao',
    'v_reunioes.excluido_em',
    'v_estrategias.id', 'v_estrategias.codigo'];
  col record;
  saida jsonb; saida2 jsonb; esperado jsonb; item jsonb; n int; falhas text; t text; p jsonb; cond text;
  chaves_item constant text[] := array['atualizado_em', 'canal', 'cargo', 'contexto', 'dias_de_atraso', 'email',
    'empresa', 'estrategia', 'faixa', 'historico', 'inscricao', 'linkedin', 'motivo_abertura', 'nome', 'prometido',
    'proximo_passo', 'relacionamento', 'responsavel', 'retomar_em', 'retomar_mes', 'reuniao_em', 'reuniao_situacao',
    'situacao', 'telefone'];
begin
  -- dados inventados, como dono
  insert into banco_central.v_estrategias (id, codigo) values (1, 'est_a'), (2, 'est_b');
  insert into banco_central.empresas (id, nome) values (1000, 'Empresa Um Teste'), (1001, 'Empresa Dois Teste');
  insert into banco_central.pessoas (id, nome, cargo, empresa_id, linkedin_url, opt_out, excluido_motivo) values
    (1,  'Pessoa Um Teste',     'Cargo Um', 1001, 'https://www.linkedin.com/in/teste-um-inventado', false, null),
    (2,  'Pessoa Dois Teste',   '  ',       1001, '   ', null, null),
    (3,  'Pessoa Tres Teste',   null, 1001, null, false, null),
    (4,  'Pessoa Quatro Teste', null, 1001, null, false, null),
    (5,  'Pessoa Cinco Teste',  null, 1001, null, false, null),
    (6,  'Pessoa Seis Teste',   null, null, null, false, null),
    (7,  'Pessoa Sete Teste',   null, 1001, null, false, null),
    (8,  'Pessoa Oito Teste',   null, 1001, null, false, null),
    (9,  'Pessoa Nove Teste',   null, 1001, null, false, null),
    (10, 'Pessoa Dez Teste',    null, 1001, null, false, null),
    (11, 'BLOQUEADA-11', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-11', false, null),  -- relacionamento excluído
    (20, 'BLOQUEADA-20', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-20', true, null),   -- opt-out
    (21, 'BLOQUEADA-21', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-21', false, 'pedido do contato'),  -- exclusão
    (22, 'BLOQUEADA-22', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-22', false, null),  -- descadastro no histórico
    (23, 'BLOQUEADA-23', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-23', false, null),  -- recusou_comunicacao
    (24, 'BLOQUEADA-24', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-24', false, null),  -- eliminacao_lgpd
    (25, 'BLOQUEADA-25', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-25', false, null),  -- "não quero" em outra inscrição
    (28, 'BLOQUEADA-28', 'BLOQUEADA-CARGO', 1001, 'BLOQUEADA-PERFIL-28', false, null),  -- "não quero" em inscrição excluída
    (27, 'Pessoa Vinte e Sete Teste', null, 1001, null, false, null),  -- controle: histórico sem bloqueio
    (29, 'Pessoa Vinte e Nove Teste', null, 1001, null, false, null);  -- controle: respostas sem "não quero" válido
  -- a pessoa 26 não existe: apagada por LGPD, o relacionamento 526 ficou sem pessoa
  insert into banco_central.contatos (id, pessoa_id, tipo, valor, status) values
    (1, 1, 'email',    'um-verificado@exemplo.test', 'verified'),
    (2, 1, 'email',    'um-pessoal@exemplo.test', 'mandado_pela_pessoa'),
    (3, 1, 'email',    'ADIVINHADO-1@exemplo.test', 'extrapolated'),
    (4, 1, 'telefone', '+55 11 0000-0001', 'work_hq'),
    (5, 1, 'telefone', '+55 11 0000-0002', 'visto_no_perfil'),
    (6, 2, 'email',    'ADIVINHADO-2@exemplo.test', 'extrapolated'),
    (7, 2, 'telefone', 'DESCONHECIDO-TEL-2', null),
    (8, 2, 'email',    '   ', 'mandado_pela_pessoa'),  -- em branco: não conta
    (20, 20, 'email', 'BLOQUEADA-EMAIL-20@exemplo.test', 'verified'),
    (21, 25, 'telefone', 'BLOQUEADA-TEL-25', 'mandado_pela_pessoa');
  insert into banco_central.historico_contatos (id, fonte, id_na_fonte, bloqueio) values
    (1, 'hubspot', 'h-1', 'descadastro'), (2, 'rd_station', 'h-2', 'recusou_comunicacao'),
    (3, 'apollo', 'h-3', 'eliminacao_lgpd'), (4, 'pipedrive', 'h-4', null);
  insert into banco_central.v_historico_pessoa (pessoa_id, contato_id) values (22, 1), (23, 2), (24, 3), (27, 4);

  -- inscrições (a tabela): 700 + pessoa é a do relacionamento; 825 e 828 são outras inscrições das pessoas 25 e 28
  insert into banco_central.inscricoes (id, pessoa_id, excluido_em)
    select 700 + x, x, null from unnest(array[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29]) x;
  insert into banco_central.inscricoes (id, pessoa_id, excluido_em) values
    (825, 25, null), (828, 28, '2026-12-01 12:00+00');
  insert into banco_central.v_respostas (id, inscricao_id, tipo, interesse, excluido_em) values
    (1, 825, 'humana',        'nao',         null),                    -- "não quero" em outra inscrição da 25
    (2, 828, 'automatica',    'nao',         null),                    -- "não quero" em inscrição excluída da 28
    (3, 729, 'humana',        'interessado', null),                    -- controle: os outros interesses não tiram
    (4, 729, 'falha_entrega', 'neutro',      null),
    (5, 729, 'registro_time', 'indicou',     null),
    (6, 729, 'humana',        'nao',         '2026-12-02 12:00+00');   -- controle: "não quero" excluído não tira

  insert into banco_central.v_reunioes (id, inscricao_id, situacao, data_reuniao, excluido_em) values
    (1, 701, 'marcada',        '2026-12-20 15:00+00', null),
    (2, 702, 'cancelada',      '2026-12-01 15:00+00', null),
    (3, 702, 'nao_compareceu', '2026-12-05 15:00+00', null),   -- a mais recente da 702
    (4, 707, 'realizada',      '2026-12-12 01:30+00', null),   -- a mais recente com data da 707; 11/12 22:30 em São Paulo
    (5, 707, 'em_agendamento', null, null),                    -- sem data: por último
    (6, 707, 'cancelada',      '2026-12-14 15:00+00', '2026-12-14 16:00+00'),  -- excluída: não conta
    (7, 708, 'realizada',      '2026-12-03 15:00+00', null);   -- Com Vendas: reunião mais recente primeiro (507 antes da 508)

  insert into banco_central.v_relacionamentos (id, pessoa_id, empresa_id, estrategia_id, inscricao_id, situacao,
      motivo_abertura, canal, contexto, proximo_passo, prometido, responsavel, retomar_em, retomar_mes, criado_em,
      atualizado_em, excluido_em) values
    (501, 1, 1000, 1, 701, 'retomar', 'pediu_material', 'linkedin', 'Contexto um teste', 'Passo um teste',
       'Prometido um teste', 'Dono Teste', '2026-12-10', null, '2026-12-01 12:00+00', '2026-12-11 02:30+00', null),
    (502, 2, null, null, 702, 'retomar', 'indicou', 'email', '  ', '  ', '  ', '  ', '2026-12-15', null,
       '2026-12-01 12:00+00', null, null),
    (503, 3, null, 1, 703, 'retomar', 'pediu_reuniao', 'whatsapp', null, null, null, null, null, '2026-12-01',
       '2026-12-01 12:00+00', null, null),
    (504, 4, null, 2, 704, 'retomar', 'reuniao_realizada', 'reuniao', null, null, null, null, '2026-12-16', null,
       '2026-12-01 12:00+00', null, null),
    (505, 5, null, 1, 705, 'retomar', 'mais_para_frente', null, null, null, null, null, null, '2027-01-01',
       '2026-12-01 12:00+00', null, null),
    (506, 6, null, 1, 706, 'retomar', 'outro', null, null, null, null, null, null, null,
       '2026-12-01 12:00+00', null, null),
    (507, 7, null, 1, 707, 'com_vendas', null, null, null, null, null, null, '2026-12-01', null,
       '2026-12-01 12:00+00', null, null),
    (508, 8, null, 1, 708, 'com_vendas', null, null, null, null, null, null, null, null,
       '2026-12-01 12:00+00', null, null),
    (509, 9, null, 1, 709, 'historico', null, null, null, null, null, null, null, null,
       '2026-12-01 12:00+00', '2026-12-14 12:00+00', null),
    (510, 10, null, 1, 710, 'concluido', null, null, null, null, null, null, null, null,
       '2026-12-13 12:00+00', null, null),
    (511, 11, null, 1, 711, 'retomar', null, null, 'BLOQUEADA-REL-EXCLUIDO', null, null, null, '2026-12-15', null,
       '2026-12-01 12:00+00', null, '2026-12-02 12:00+00'),
    (527, 27, null, 1, 727, 'retomar', null, null, null, null, null, null, '2026-12-15', null,
       '2026-12-01 12:00+00', null, null),
    (529, 29, null, 1, 729, 'retomar', null, null, null, null, null, null, '2026-12-15', null,
       '2026-12-01 12:00+00', null, null);
  insert into banco_central.v_relacionamentos (id, pessoa_id, estrategia_id, inscricao_id, situacao, contexto,
      retomar_em, criado_em)
    select 500 + x, x, 1, 700 + x, 'retomar', 'BLOQUEADA-CONTEXTO', '2026-12-15', '2026-12-01 12:00+00'
    from unnest(array[20, 21, 22, 23, 24, 25, 26, 28]) x;

  insert into banco_central.v_relacionamento_interacoes (id, relacionamento_id, em, canal, resumo, excluido_em) values
    (1, 501, '2026-12-11 02:30+00', 'whatsapp', 'Resumo um teste', null),     -- 10/12 23:30 em São Paulo
    (2, 501, '2026-12-12 15:00+00', 'email',    'Resumo dois teste', null),
    (3, 501, '2026-12-13 15:00+00', 'linkedin', 'BLOQUEADA-INTERACAO-EXCLUIDA', '2026-12-13 16:00+00'),
    (4, 509, '2026-12-14 12:00+00', 'reuniao',  'Resumo quatro teste', null),
    (5, 509, '2026-12-14 12:00+00', 'telefone', 'Resumo cinco teste', null),  -- empate na data: id maior primeiro
    (6, 520, '2026-12-14 12:00+00', 'email',    'BLOQUEADA-INTERACAO-20', null);
  -- 22 interações no 510: só as 20 mais novas saem
  insert into banco_central.v_relacionamento_interacoes (id, relacionamento_id, em, canal, resumo)
    select 100 + g, 510, '2026-11-01 12:00+00'::timestamptz + g * interval '1 day', 'email', 'Resumo gerado ' || g
    from generate_series(1, 22) g;

  -- controle dos checks: uma pessoa e uma empresa de enchimento para cada valor de check que o ensaio não usou
  insert into banco_central.pessoas (id, nome, papel) select 9000 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['decisor', 'ponte', 'fora', 'a_classificar']) with ordinality x(v, o);
  insert into banco_central.pessoas (id, nome, contexto) select 9100 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['empresa', 'escritorio_advocacia', 'academia', 'setor_publico', 'entidade_classe', 'imprensa',
                      'autonomo', 'sem_cargo']) with ordinality x(v, o);
  insert into banco_central.pessoas (id, nome, direito_usp_epoca) select 9200 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['antes', 'contemporaneo', 'depois', 'sem_ano']) with ordinality x(v, o);
  insert into banco_central.pessoas (id, nome, grau_ceo) select 9300 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['1', '2', '3']) with ordinality x(v, o);
  insert into banco_central.pessoas (id, nome, relacao_ceo) select 9400 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['conhecido', 'conexao_fria', 'frio', 'proximo_demais']) with ordinality x(v, o);
  insert into banco_central.pessoas (id, nome, area) select 9500 + x.o, 'Pessoa Enchimento Teste', x.v
    from unnest(array['marketing_comunicacao', 'juridico', 'compliance_risco', 'regulatorio',
                      'relacoes_governamentais', 'financeiro', 'gestao_geral', 'outra']) with ordinality x(v, o);
  insert into banco_central.empresas (id, nome, porte_faixa) select 9600 + x.o, 'Empresa Enchimento Teste', x.v
    from unnest(array['1-50', '51-200', '201-500', '51-500', '501-1000', '1001-5000', '5001-10000', '10001+',
                      'fora_51_500_ou_sem_dado', 'sem_dado']) with ordinality x(v, o);
  insert into banco_central.empresas (id, nome, icp) select 9700 + x.o, 'Empresa Enchimento Teste', x.v
    from unnest(array['sim', 'nao_501_1000', 'nao_mais_1000', 'nao_ate_50', 'nao_fora_do_alvo', 'sem_dado'])
    with ordinality x(v, o);
  insert into banco_central.empresas (id, nome, situacao_hubspot) select 9800 + x.o, 'Empresa Enchimento Teste', x.v
    from unnest(array['cliente', 'ex_cliente', 'negociacao_aberta', 'negociacao_perdida', 'lead', 'nenhuma'])
    with ordinality x(v, o);
  -- os booleanos fora da lista começam com valor, para o r9 ter o que inverter em toda linha
  update banco_central.pessoas set direito_usp = false, direito_usp_graduacao_confirmada = false,
    conversou_com_ceo = false, piloto_usp = false;
  update banco_central.empresas set chave_fraca = false, agencia_ou_time_pr = false;
  update banco_central.v_estrategias set usa_sequencia_hubspot = false;

  -- a sentinela, do tipo da coluna, em toda coluna que não é livre (a chave_linkedin tem check 'linkedin:%')
  for col in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    where c.table_schema = 'banco_central' and c.data_type <> 'boolean'
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    execute format('update banco_central.%I set %I = %s', col.table_name, col.column_name,
      case when col.data_type = 'jsonb' then format('jsonb_build_object(%L, %L)', sentinela, sentinela)
           when col.data_type = 'ARRAY' then format('array[%L]', sentinela)
           when col.data_type = 'date' then quote_literal(s_data)
           when col.data_type like 'timestamp%' then quote_literal(s_hora)
           when col.data_type = 'smallint' then s_curto::text
           when col.data_type in ('bigint', 'integer', 'numeric') then s_num::text
           when col.table_name || '.' || col.column_name = 'historico_contatos.chave_linkedin'
             then quote_literal('linkedin:' || sentinela)
           else quote_literal(sentinela) end);
  end loop;

  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (u_membro, 'teste-rel@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-rel@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-rel-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-e-1',
     '{"email": "teste-rel@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-e-2',
     '{"email": "teste-rel@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-e-3',
     '{"email": "teste-rel-senha@motim.cc", "email_verified": true}', now(), now());

  -- r1: execute só para authenticated
  select count(*) into n
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace, aclexplode(f.proacl) a
  where ns.nspname = 'cockpit' and f.proname = 'ler_relacionamentos' and a.privilege_type = 'EXECUTE'
    and a.grantee <> f.proowner;
  r := r || jsonb_build_object('r1', case when n = 1
      and has_function_privilege('authenticated', 'cockpit.ler_relacionamentos(date)', 'execute')
      and not has_function_privilege('anon', 'cockpit.ler_relacionamentos(date)', 'execute')
      and not has_function_privilege('service_role', 'cockpit.ler_relacionamentos(date)', 'execute')
      and not exists (select 1 from pg_proc f, aclexplode(f.proacl) a
                      where f.oid = 'cockpit.ler_relacionamentos(date)'::regprocedure and a.grantee = 0)
    then 'ok' else 'FALHOU' end);

  -- r2: a lista exata de funções e o esquema
  select string_agg(f.proname, ',' order by f.proname) into t
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
  where ns.nspname = 'cockpit' and has_function_privilege('authenticated', f.oid, 'execute');
  r := r || jsonb_build_object('r2', case when t = 'ler_fila_do_dia,ler_painel_do_dia,ler_relacionamentos'
      and has_schema_privilege('authenticated', 'cockpit', 'usage')
      and not has_schema_privilege('authenticated', 'cockpit', 'create')
      and not has_schema_privilege('anon', 'cockpit', 'usage')
      and not exists (select 1 from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
                      where ns.nspname = 'cockpit' and has_function_privilege('anon', f.oid, 'execute'))
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhuma)') end);

  -- r3: security definer, stable, search_path vazio, dono com bypassrls
  r := r || jsonb_build_object('r3', case when (
      select f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']
             and (select rolbypassrls or rolsuper from pg_roles where oid = f.proowner)
      from pg_proc f where f.oid = 'cockpit.ler_relacionamentos(date)'::regprocedure)
    then 'ok' else 'FALHOU' end);

  -- r4: quem não é membro lê 0 linhas; anon nem executa
  falhas := '';
  for p in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('quem', 'sem conta', 'claims', jsonb_build_object('role', 'authenticated')),
      jsonb_build_object('quem', 'outro domínio', 'claims', jsonb_build_object('sub', u_fora, 'role', 'authenticated')),
      jsonb_build_object('quem', 'e-mail e senha', 'claims', jsonb_build_object('sub', u_senha, 'role', 'authenticated'))))
  loop
    perform set_config('request.jwt.claims', (p -> 'claims')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from cockpit.ler_relacionamentos('2026-12-15');
    execute 'reset role';
    if n <> 0 then falhas := falhas || ' ' || (p ->> 'quem') || ' leu ' || n || ';'; end if;
  end loop;
  begin
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    execute 'set local role anon';
    perform cockpit.ler_relacionamentos('2026-12-15');
    execute 'reset role';
    falhas := falhas || ' anon executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  r := r || jsonb_build_object('r4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- o membro lê o dia 15/12/2026
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*), max(x.relacionamentos::text)::jsonb into n, saida from cockpit.ler_relacionamentos('2026-12-15') x;
  execute 'reset role';

  -- r5: o JSON inteiro
  esperado := jsonb_build_object(
    'versao', 'cockpit_3',
    'dia', '2026-12-15',
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object('retomar', 8, 'retomar_ate_hoje', 5, 'retomar_agendados', 2,
      'retomar_sem_data', 1, 'com_vendas', 2, 'historico', 2),
    'retomar', jsonb_build_array(
      pg_temp.item(503, 'retomar', 'Pessoa Tres Teste', motivo_abertura => 'pediu_reuniao', canal => 'whatsapp',
        retomar_mes => '2026-12-01', faixa => 'ate_hoje', inscricao => 703),
      pg_temp.item(501, 'retomar', 'Pessoa Um Teste', motivo_abertura => 'pediu_material', canal => 'linkedin',
        contexto => 'Contexto um teste', proximo_passo => 'Passo um teste', prometido => 'Prometido um teste',
        responsavel => 'Dono Teste', retomar_em => '2026-12-10', faixa => 'ate_hoje', dias_de_atraso => 5,
        atualizado_em => '2026-12-10', inscricao => 701, reuniao_situacao => 'marcada', reuniao_em => '2026-12-20',
        historico => jsonb_build_array(
          jsonb_build_object('em', '2026-12-12', 'canal', 'email', 'resumo', 'Resumo dois teste'),
          jsonb_build_object('em', '2026-12-10', 'canal', 'whatsapp', 'resumo', 'Resumo um teste')),
        cargo => 'Cargo Um', empresa => 'Empresa Um Teste', email => 'um-pessoal@exemplo.test',
        telefone => '+55 11 0000-0002', linkedin => 'https://www.linkedin.com/in/teste-um-inventado'),
      pg_temp.item(502, 'retomar', 'Pessoa Dois Teste', motivo_abertura => 'indicou', canal => 'email',
        retomar_em => '2026-12-15', faixa => 'ate_hoje', dias_de_atraso => 0, estrategia => null, inscricao => 702,
        reuniao_situacao => 'nao_compareceu', reuniao_em => '2026-12-05'),
      pg_temp.item(527, 'retomar', 'Pessoa Vinte e Sete Teste', retomar_em => '2026-12-15', faixa => 'ate_hoje',
        dias_de_atraso => 0, inscricao => 727),
      pg_temp.item(529, 'retomar', 'Pessoa Vinte e Nove Teste', retomar_em => '2026-12-15', faixa => 'ate_hoje',
        dias_de_atraso => 0, inscricao => 729),
      pg_temp.item(504, 'retomar', 'Pessoa Quatro Teste', motivo_abertura => 'reuniao_realizada', canal => 'reuniao',
        retomar_em => '2026-12-16', faixa => 'agendado', estrategia => 'est_b', inscricao => 704),
      pg_temp.item(505, 'retomar', 'Pessoa Cinco Teste', motivo_abertura => 'mais_para_frente',
        retomar_mes => '2027-01-01', faixa => 'agendado', inscricao => 705),
      pg_temp.item(506, 'retomar', 'Pessoa Seis Teste', motivo_abertura => 'outro', faixa => 'sem_data',
        inscricao => 706, empresa => null)),
    'com_vendas', jsonb_build_array(
      pg_temp.item(507, 'com_vendas', 'Pessoa Sete Teste', retomar_em => '2026-12-01', inscricao => 707,
        reuniao_situacao => 'realizada', reuniao_em => '2026-12-11'),
      pg_temp.item(508, 'com_vendas', 'Pessoa Oito Teste', inscricao => 708,
        reuniao_situacao => 'realizada', reuniao_em => '2026-12-03')),
    'historico', jsonb_build_array(
      pg_temp.item(509, 'historico', 'Pessoa Nove Teste', atualizado_em => '2026-12-14', inscricao => 709,
        historico => jsonb_build_array(
          jsonb_build_object('em', '2026-12-14', 'canal', 'telefone', 'resumo', 'Resumo cinco teste'),
          jsonb_build_object('em', '2026-12-14', 'canal', 'reuniao', 'resumo', 'Resumo quatro teste'))),
      pg_temp.item(510, 'concluido', 'Pessoa Dez Teste', atualizado_em => '2026-12-13', inscricao => 710,
        historico => (select jsonb_agg(jsonb_build_object('em', '2026-11-01'::date + g, 'canal', 'email',
                                                          'resumo', 'Resumo gerado ' || g) order by g desc)
                      from generate_series(3, 22) g))),
    'sem_dado', jsonb_build_object(
      'historico_da_conversa', 'falta: histórico da conversa', 'prometido', 'falta: o que prometemos',
      'responsavel', 'falta: dono', 'reuniao_hubspot', 'falta: reunião realizada no HubSpot'));
  r := r || jsonb_build_object('r5', case when n = 1 and saida = esperado then 'ok'
    else 'FALHOU: linhas ' || n || ', saída ' || coalesce(saida::text, '(nula)') end);

  -- r6: LGPD e "não quero", com os controles
  falhas := '';
  if saida is null then falhas := ' sem saída;'; end if;
  if strpos(coalesce(saida::text, ''), 'BLOQUEADA') > 0 then falhas := falhas || ' BLOQUEADA na saída;'; end if;
  select string_agg(x ->> 'relacionamento', ',') into t
  from jsonb_array_elements(coalesce(saida -> 'retomar', '[]') || coalesce(saida -> 'com_vendas', '[]')
                            || coalesce(saida -> 'historico', '[]')) x
  where (x ->> 'relacionamento')::int in (511, 520, 521, 522, 523, 524, 525, 526, 528);
  if t is not null then falhas := falhas || ' relacionamentos bloqueados na saída: ' || t || ';'; end if;
  if (select count(*) from jsonb_array_elements(coalesce(saida -> 'retomar', '[]')) x
      where x ->> 'relacionamento' in ('527', '529')) <> 2
    then falhas := falhas || ' controle: a 527 (histórico sem bloqueio) ou a 529 (sem "não quero" válido) sumiu;'; end if;
  select count(*) into n from banco_central.v_relacionamentos
  where id in (511, 520, 521, 522, 523, 524, 525, 526, 528) and situacao = 'retomar' and retomar_em = '2026-12-15';
  if n <> 9 then falhas := falhas || ' controle: ' || n || ' de 9 bloqueados estariam em até hoje;'; end if;
  r := r || jsonb_build_object('r6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- r7: a forma exata
  falhas := '';
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida, '{}')) k)
     is distinct from array['com_vendas', 'contagens', 'dia', 'escopo', 'historico', 'retomar', 'sem_dado', 'versao'] then
    falhas := falhas || ' chaves de cima;'; end if;
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida -> 'contagens', '{}')) k)
     is distinct from array['com_vendas', 'historico', 'retomar', 'retomar_agendados', 'retomar_ate_hoje',
                            'retomar_sem_data'] then
    falhas := falhas || ' chaves de contagens;'; end if;
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida -> 'sem_dado', '{}')) k)
     is distinct from array['historico_da_conversa', 'prometido', 'responsavel', 'reuniao_hubspot'] then
    falhas := falhas || ' chaves de sem_dado;'; end if;
  n := 0;
  for item in select x from jsonb_array_elements(coalesce(saida -> 'retomar', '[]') || coalesce(saida -> 'com_vendas', '[]')
                                                 || coalesce(saida -> 'historico', '[]')) x
  loop
    n := n + 1;
    if (select array_agg(k order by k collate "C") from jsonb_object_keys(item) k) is distinct from chaves_item then
      falhas := falhas || ' item ' || coalesce(item ->> 'relacionamento', '?') || ' com chaves fora da lista;';
    end if;
    if exists (select 1 from jsonb_array_elements(coalesce(item -> 'historico', '[]')) h
               where (select array_agg(k order by k collate "C") from jsonb_object_keys(h) k)
                     is distinct from array['canal', 'em', 'resumo']) then
      falhas := falhas || ' histórico do ' || coalesce(item ->> 'relacionamento', '?') || ' com chaves fora da lista;';
    end if;
  end loop;
  if n = 0 then falhas := falhas || ' sem item para conferir;'; end if;
  r := r || jsonb_build_object('r7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- r8: sem coluna além da lista, com o controle
  falhas := '';
  if strpos(coalesce(saida::text, ''), sentinela) > 0 then falhas := falhas || ' sentinela de texto na saída;'; end if;
  if strpos(coalesce(saida::text, ''), '1901') > 0 then falhas := falhas || ' sentinela de data na saída;'; end if;
  if strpos(coalesce(saida::text, ''), s_num::text) > 0 then falhas := falhas || ' sentinela de número na saída;'; end if;
  if strpos(coalesce(saida::text, ''), s_curto::text) > 0 then falhas := falhas || ' sentinela smallint na saída;'; end if;
  if strpos(coalesce(saida::text, ''), 'ADIVINHADO') > 0 then falhas := falhas || ' e-mail adivinhado na saída;'; end if;
  if strpos(coalesce(saida::text, ''), 'DESCONHECIDO') > 0 then falhas := falhas || ' contato de status fora da lista;'; end if;
  n := 0;
  for col in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns c
    where c.table_schema = 'banco_central' and c.data_type <> 'boolean'
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    n := n + 1;
    cond := case when col.data_type = 'date' then format('%I = %L', col.column_name, s_data)
                 when col.data_type like 'timestamp%' then format('%I = %L', col.column_name, s_hora)
                 when col.data_type = 'smallint' then format('%I = %s', col.column_name, s_curto)
                 when col.data_type in ('bigint', 'integer', 'numeric') then format('%I = %s', col.column_name, s_num)
                 else format('strpos(coalesce(%I::text, %L), %L) > 0', col.column_name, '', sentinela) end;
    execute format('select count(*) from banco_central.%I where not coalesce(%s, false)', col.table_name, cond) into t;
    if t::int > 0 then falhas := falhas || ' controle: ' || col.table_name || '.' || col.column_name || ' sem sentinela;'; end if;
  end loop;
  -- as colunas de texto, data e número (não booleanas) das 17 tabelas do ensaio menos as livres (contado em 18/12/2026)
  if n <> 242 then falhas := falhas || ' controle: ' || n || ' colunas marcadas, esperado 242;'; end if;
  -- todo valor de check das tabelas que a função lê tem linha (pg_constraint de produção, 18/12/2026)
  for t in
    select x from unnest(array[
      'v_relacionamentos.situacao=retomar', 'v_relacionamentos.situacao=com_vendas',
      'v_relacionamentos.situacao=historico', 'v_relacionamentos.situacao=concluido',
      'v_relacionamentos.motivo_abertura=pediu_material', 'v_relacionamentos.motivo_abertura=indicou',
      'v_relacionamentos.motivo_abertura=pediu_reuniao', 'v_relacionamentos.motivo_abertura=reuniao_realizada',
      'v_relacionamentos.motivo_abertura=mais_para_frente', 'v_relacionamentos.motivo_abertura=outro',
      'v_relacionamentos.canal=linkedin', 'v_relacionamentos.canal=email', 'v_relacionamentos.canal=whatsapp',
      'v_relacionamentos.canal=reuniao',
      'v_relacionamento_interacoes.canal=linkedin', 'v_relacionamento_interacoes.canal=email',
      'v_relacionamento_interacoes.canal=whatsapp', 'v_relacionamento_interacoes.canal=reuniao',
      'v_relacionamento_interacoes.canal=telefone',
      'v_reunioes.situacao=em_agendamento', 'v_reunioes.situacao=marcada', 'v_reunioes.situacao=realizada',
      'v_reunioes.situacao=cancelada', 'v_reunioes.situacao=nao_compareceu',
      'v_respostas.interesse=interessado', 'v_respostas.interesse=nao', 'v_respostas.interesse=neutro',
      'v_respostas.interesse=indicou',
      'contatos.tipo=email', 'contatos.tipo=telefone',
      'historico_contatos.fonte=pipedrive', 'historico_contatos.fonte=rd_station', 'historico_contatos.fonte=apollo',
      'historico_contatos.fonte=hubspot',
      'historico_contatos.bloqueio=descadastro', 'historico_contatos.bloqueio=recusou_comunicacao',
      'historico_contatos.bloqueio=eliminacao_lgpd',
      'pessoas.papel=decisor', 'pessoas.papel=ponte', 'pessoas.papel=fora', 'pessoas.papel=a_classificar',
      'pessoas.contexto=empresa', 'pessoas.contexto=escritorio_advocacia', 'pessoas.contexto=academia',
      'pessoas.contexto=setor_publico', 'pessoas.contexto=entidade_classe', 'pessoas.contexto=imprensa',
      'pessoas.contexto=autonomo', 'pessoas.contexto=sem_cargo',
      'pessoas.direito_usp_epoca=antes', 'pessoas.direito_usp_epoca=contemporaneo', 'pessoas.direito_usp_epoca=depois',
      'pessoas.direito_usp_epoca=sem_ano',
      'pessoas.grau_ceo=1', 'pessoas.grau_ceo=2', 'pessoas.grau_ceo=3',
      'pessoas.relacao_ceo=conhecido', 'pessoas.relacao_ceo=conexao_fria', 'pessoas.relacao_ceo=frio',
      'pessoas.relacao_ceo=proximo_demais',
      'pessoas.area=marketing_comunicacao', 'pessoas.area=juridico', 'pessoas.area=compliance_risco',
      'pessoas.area=regulatorio', 'pessoas.area=relacoes_governamentais', 'pessoas.area=financeiro',
      'pessoas.area=gestao_geral', 'pessoas.area=outra',
      'empresas.porte_faixa=1-50', 'empresas.porte_faixa=51-200', 'empresas.porte_faixa=201-500',
      'empresas.porte_faixa=51-500', 'empresas.porte_faixa=501-1000', 'empresas.porte_faixa=1001-5000',
      'empresas.porte_faixa=5001-10000', 'empresas.porte_faixa=10001+', 'empresas.porte_faixa=fora_51_500_ou_sem_dado',
      'empresas.porte_faixa=sem_dado',
      'empresas.icp=sim', 'empresas.icp=nao_501_1000', 'empresas.icp=nao_mais_1000', 'empresas.icp=nao_ate_50',
      'empresas.icp=nao_fora_do_alvo', 'empresas.icp=sem_dado',
      'empresas.situacao_hubspot=cliente', 'empresas.situacao_hubspot=ex_cliente',
      'empresas.situacao_hubspot=negociacao_aberta', 'empresas.situacao_hubspot=negociacao_perdida',
      'empresas.situacao_hubspot=lead', 'empresas.situacao_hubspot=nenhuma']) x
  loop
    execute format('select count(*) from banco_central.%I where %I = %L',
      split_part(split_part(t, '=', 1), '.', 1), split_part(split_part(t, '=', 1), '.', 2), split_part(t, '=', 2)) into n;
    if n = 0 then falhas := falhas || ' controle: sem linha com ' || t || ';'; end if;
  end loop;
  r := r || jsonb_build_object('r8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- r9: inverter todo booleano fora da lista não muda a saída
  n := 0;
  for col in
    select c.table_name, c.column_name
    from information_schema.columns c
    where c.table_schema = 'banco_central' and c.data_type = 'boolean'
      and not (c.table_name || '.' || c.column_name = any (livres))
  loop
    execute format('update banco_central.%I set %I = not coalesce(%I, false)', col.table_name, col.column_name,
                   col.column_name);
    n := n + 1;
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.relacionamentos::text)::jsonb into saida2 from cockpit.ler_relacionamentos('2026-12-15') x;
  execute 'reset role';
  r := r || jsonb_build_object('r9', case when n > 0 and saida2 = saida and saida is not null then 'ok'
    else 'FALHOU: ' || n || ' colunas invertidas, saída ' || coalesce(saida2::text, '(nula)') end);

  -- r10: o membro não lê o banco_central direto
  falhas := '';
  for t in select c.relname from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
           where ns.nspname = 'banco_central' and c.relkind = 'r' order by 1
  loop
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      execute format('select count(*) from banco_central.%I', t) into n;
      execute 'reset role';
      falhas := falhas || ' ' || t || ' leu;';
    exception when insufficient_privilege then
      execute 'reset role';
    end;
  end loop;
  r := r || jsonb_build_object('r10', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- r11: coerência das contagens
  r := r || jsonb_build_object('r11', case when
      (saida #>> '{contagens,retomar}')::int = jsonb_array_length(saida -> 'retomar')
      and (saida #>> '{contagens,com_vendas}')::int = jsonb_array_length(saida -> 'com_vendas')
      and (saida #>> '{contagens,historico}')::int = jsonb_array_length(saida -> 'historico')
      and (saida #>> '{contagens,retomar}')::int = (saida #>> '{contagens,retomar_ate_hoje}')::int
          + (saida #>> '{contagens,retomar_agendados}')::int + (saida #>> '{contagens,retomar_sem_data}')::int
      and (saida #>> '{contagens,retomar_ate_hoje}')::int
          = (select count(*) from jsonb_array_elements(saida -> 'retomar') x where x ->> 'faixa' = 'ate_hoje')
      and (saida #>> '{contagens,retomar_agendados}')::int
          = (select count(*) from jsonb_array_elements(saida -> 'retomar') x where x ->> 'faixa' = 'agendado')
    then 'ok' else 'FALHOU' end);

  -- r12: sem dia, hoje em São Paulo; dia no futuro também vira hoje
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.relacionamentos ->> 'dia') into t from cockpit.ler_relacionamentos() x;
  select max(x.relacionamentos ->> 'dia') into cond from cockpit.ler_relacionamentos('2999-01-01') x;
  execute 'reset role';
  r := r || jsonb_build_object('r12', case when t = ((now() at time zone 'America/Sao_Paulo')::date)::text
      and cond = t
    then 'ok' else 'FALHOU: sem dia ' || coalesce(t, '(nulo)') || ', futuro ' || coalesce(cond, '(nulo)') end);

  raise exception 'ENSAIO cockpit_3: %', r;
end;
$t$;
