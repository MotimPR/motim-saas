-- Ensaio da Fila de hoje: cockpit.ler_fila_do_dia(dia) da cockpit_2 (MOT-477) como a cockpit_4 (MOT-499) e a
-- cockpit_6 (MOT-478) a deixaram:
-- devolve a Fila de hoje com nome, empresa e contato, só para membro, sem nunca mostrar excluído, opt-out, bloqueio ou
-- "não quero", e sem coluna além da lista; o filtro de LGPD é o único, cockpit.pessoas_bloqueadas().
-- Roda num banco com a saas_geo_1 a saas_geo_4, o banco_central mínimo (0_banco_central_minimo_local.sql,
-- 0_fila_minimo_local.sql e 0_relacionamentos_minimo_local.sql), a cockpit_1, a cockpit_2, a cockpit_3, a
-- cockpit_4 e a cockpit_6 (as datas que ela calcula têm o 6_data_do_proximo_toque.sql),
-- numa chamada só; o raise do fim desfaz tudo e devolve o resultado de cada caso. Só dados INVENTADOS: contas teste-fila*@motim.cc e de um domínio inventado, nomes "Pessoa … Teste",
-- e-mails @exemplo.test, telefones +55 11 0000-…, perfis teste-…-inventado, ids 00000000-0000-4000-8000-0000000f…., e o
-- dia 15/12/2026.
--
-- Pessoas que nunca podem aparecer: o nome, o e-mail e o perfil delas começam com BLOQUEADA (opt-out, excluido_motivo,
-- cada bloqueio do histórico, inscrição excluída, "não quero" na própria inscrição, "não quero" numa inscrição
-- excluída, "não quero" numa inscrição SEM pessoa ligada que casa pela chave de contato com a chave da pessoa 32 ou com
-- outra inscrição da pessoa 33). As pessoas 34 e 35 têm o mesmo caso com o "não quero" EXCLUÍDO e não podem estar entre
-- as bloqueadas (f14). Controles negativos que aparecem: a pessoa 27 tem histórico SEM bloqueio; a pessoa 30 tem um "não quero"
-- EXCLUÍDO e uma resposta humana "interessado"; e o caso f13 tira o "não quero" da pessoa 28 e confere que ela volta.
-- Os e-mails e telefones que a regra não mostra (status extrapolated ou fora da lista) começam com ADIVINHADO ou
-- DESCONHECIDO.
--
-- Frase-sentinela em TODA coluna que a função não pode mostrar (achado da revisão da #131, como no ensaio da
-- cockpit_3): depois dos inserts, toda coluna das tabelas e visões do banco_central fora da lista de livres (o que a
-- Fila mostra, as categorias com check e as colunas de filtro e de junção) recebe a sentinela do tipo dela: texto,
-- jsonb e lista viram "SENTINELA-NAO-PODE-SAIR"; data vira 1901-02-03; data e hora vira 1901-02-03 12:00 UTC; número
-- vira 987654321 (smallint: 32123). Booleano não tem valor-sentinela: o caso f12 inverte toda coluna booleana fora da
-- lista e confere que a saída não muda. O controle confere que a sentinela está em toda coluna marcada e que todo valor
-- de check das tabelas que a função lê tem linha: um vazamento condicionado a um valor (só o contato extrapolated, só o
-- histórico apollo) aparece.
--
-- Resultado esperado (cada chave "ok" quando o caso passa):
--   f1  execute de ler_fila_do_dia só para authenticated: nem public, nem anon, nem service_role
--   f2  as funções de cockpit que authenticated executa são exatamente ler_fila_do_dia, ler_painel_do_dia e
--       ler_relacionamentos; anon não executa nenhuma; o esquema segue sem usage para anon e sem create para
--       authenticated
--   f3  security definer, stable, search_path vazio, dono com bypassrls
--   f4  quem não é membro lê 0 linhas (sem conta, Google de outro domínio, e-mail e senha de @motim.cc); anon nem executa
--   f5  membro, dia 15/12/2026: o JSON inteiro é o esperado (vence hoje com a virada de dia em São Paulo, atrasadas
--       separadas, futura fora, sem data só na contagem, cadência e andamento fora da regra fora, a ordem, o e-mail e o
--       telefone pela ordem de status, empresa da inscrição antes da da pessoa, "sem canal" para canal nulo e em branco,
--       campo vazio nulo, e o próximo toque pelo dia em São Paulo e, no empate, pelo menor toque_n)
--   f6  LGPD e "não quero": nenhum BLOQUEADA na saída, nenhuma inscrição de pessoa bloqueada ou excluída; controle: as
--       pessoas 27 e 30 aparecem, e cada pessoa bloqueada tem um toque que venceria hoje
--   f7  forma: as chaves de cima, as de contagens, as de sem_data_por_motivo e as de sem_dado são exatamente as da lista; cada item tem
--       exatamente as 15 chaves
--   f8  sem coluna além da lista: nenhuma sentinela (texto, data ou número), ADIVINHADO ou DESCONHECIDO na saída;
--       controle: a sentinela está em toda coluna marcada de toda tabela com linha, e todo valor de check tem linha
--   f9  o membro, logado, não lê o banco_central direto (permission denied em cada tabela)
--   f10 coerência: contagens.vence_hoje e contagens.atrasadas são o tamanho das listas, e ativas = vence_hoje +
--       atrasadas + sem_data + depois_do_dia; sem_data é a soma dos motivos
--   f11 sem dia (null), a função usa hoje em São Paulo; um dia no futuro também vira hoje
--   f12 booleano: inverter toda coluna booleana fora da lista não muda a saída; controle: há coluna invertida
--   f13 controle do "não quero": a pessoa 28, com a resposta trocada de "nao" para "neutro", volta à Fila
--   f14 o filtro único: cockpit.pessoas_bloqueadas() é security invoker, stable, de search_path vazio, sem execute
--       para nenhum papel de fora; devolve exatamente as pessoas bloqueadas do fixture; e a ler_fila_do_dia e a
--       ler_relacionamentos a usam, sem CTE de bloqueio própria
do $t$
declare
  r jsonb := '{}'::jsonb;
  u_membro uuid := '00000000-0000-4000-8000-0000000f0001';
  u_fora   uuid := '00000000-0000-4000-8000-0000000f0002';
  u_senha  uuid := '00000000-0000-4000-8000-0000000f0003';
  sentinela constant text := 'SENTINELA-NAO-PODE-SAIR';
  s_data constant date := '1901-02-03';
  s_hora constant timestamptz := '1901-02-03 12:00+00';
  s_num constant bigint := 987654321;
  s_curto constant smallint := 32123;
  -- o que a Fila mostra, as categorias com check (não aceitam a sentinela) e as colunas de filtro e de junção
  livres constant text[] := array[
    'v_estrategias.id', 'v_estrategias.codigo', 'v_estrategias.situacao',
    'v_cadencias.id', 'v_cadencias.estrategia_id', 'v_cadencias.situacao',
    'v_cadencias.dias', 'v_cadencias.ordem_canais', 'v_cadencias.n_toques',      -- a cockpit_6 lê para achar a data
    'v_copies.cadencia_id', 'v_copies.toque_n', 'v_copies.canal', 'v_copies.excluido_em', 'v_respostas.toque_id',
    'v_inscricoes.id', 'v_inscricoes.cadencia_id', 'v_inscricoes.pessoa_id', 'v_inscricoes.empresa_id',
    'v_inscricoes.andamento', 'v_inscricoes.excluido_em',
    'v_toques.id', 'v_toques.inscricao_id', 'v_toques.toque_n', 'v_toques.canal', 'v_toques.envio',
    'v_toques.enviado_em', 'v_toques.excluido_em',
    'v_respostas.inscricao_id', 'v_respostas.tipo', 'v_respostas.interesse', 'v_respostas.excluido_em',
    'inscricoes.id', 'inscricoes.pessoa_id', 'inscricoes.chave_contato', 'pessoas.chave',
    'v_reunioes.situacao', 'v_copia_diaria_ultima.situacao', 'v_resumo_estrategia.codigo',
    'v_resumo_estrategia.situacao',
    'v_relacionamentos.situacao', 'v_relacionamentos.motivo_abertura', 'v_relacionamentos.canal',
    'v_relacionamentos.retomar_mes', 'v_relacionamento_interacoes.canal',
    'pessoas.id', 'pessoas.nome', 'pessoas.cargo', 'pessoas.empresa_id', 'pessoas.linkedin_url', 'pessoas.opt_out',
    'pessoas.excluido_motivo', 'pessoas.papel', 'pessoas.contexto', 'pessoas.direito_usp_epoca', 'pessoas.grau_ceo',
    'pessoas.relacao_ceo', 'pessoas.area',
    'empresas.id', 'empresas.nome', 'empresas.porte_faixa', 'empresas.icp', 'empresas.situacao_hubspot',
    'contatos.id', 'contatos.pessoa_id', 'contatos.tipo', 'contatos.valor', 'contatos.status',
    'historico_contatos.id', 'historico_contatos.fonte', 'historico_contatos.bloqueio',
    'v_historico_pessoa.pessoa_id', 'v_historico_pessoa.contato_id'];
  col record;
  saida jsonb; saida2 jsonb; esperado jsonb; item jsonb; n int; falhas text; t text; p jsonb; cond text;
  chaves_item constant text[] := array['cadencia', 'canal', 'cargo', 'dias_de_atraso', 'email', 'empresa',
    'estrategia', 'inscricao', 'linkedin', 'nome', 'passo', 'respondeu', 'telefone', 'ultimo_toque_em', 'vence_em'];
begin
  -- dados inventados, como dono
  insert into banco_central.v_estrategias (id, codigo, situacao) values
    (1, 'est_a', 'em_andamento'), (2, 'est_b', 'em_pausa'), (3, 'est_c', 'encerrada'), (4, 'est_d', 'planejada');
  insert into banco_central.v_cadencias (id, estrategia_id, situacao) values
    (10, 1, 'em_andamento'), (20, 2, 'em_pausa'), (30, 3, 'encerrada'), (40, 4, 'planejada');

  insert into banco_central.empresas (id, nome) values (1000, 'Empresa Um Teste'), (1001, 'Empresa Dois Teste');
  insert into banco_central.pessoas (id, nome, cargo, empresa_id, linkedin_url, opt_out, excluido_motivo) values
    (1,  'Pessoa Um Teste',    'Cargo Um',   1001, 'https://www.linkedin.com/in/teste-um-inventado', false, null),
    (7,  'Pessoa Sete Teste',  null,         1001, 'https://www.linkedin.com/in/teste-sete-inventado', null, null),
    (8,  'Pessoa Oito Teste',  'Cargo Oito', 1000, 'https://www.linkedin.com/in/teste-oito-inventado', false, null),
    (9,  'Pessoa Nove Teste',  'Cargo Nove', 1000, '   ', false, null),
    (10, 'Pessoa Dez Teste',   null, 1000, null, false, null),
    (11, 'Pessoa Onze Teste',  null, 1000, null, false, null),
    (12, 'Pessoa Doze Teste',  null, 1000, null, false, null),
    (13, 'Pessoa Treze Teste', null, 1000, null, false, null),
    (14, 'Pessoa Catorze Teste', null, 1000, null, false, null),
    (15, 'Pessoa Quinze Teste',  null, 1000, null, false, null),
    (16, 'Pessoa Dezesseis Teste', null, 1000, null, false, null),
    (20, 'BLOQUEADA-20', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-20', true, null),    -- opt-out
    (21, 'BLOQUEADA-21', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-21', false, 'pedido do contato'),  -- exclusão marcada
    (22, 'BLOQUEADA-22', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-22', false, null),   -- descadastro no histórico
    (23, 'BLOQUEADA-23', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-23', false, null),   -- recusou_comunicacao
    (24, 'BLOQUEADA-24', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-24', false, null),   -- eliminacao_lgpd
    (25, 'BLOQUEADA-25', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-25', false, null),   -- inscrição excluída
    (27, 'Pessoa Vinte e Sete Teste', '  ', 1001, 'https://www.linkedin.com/in/teste-vinte-e-sete-inventado', false, null),
    (28, 'BLOQUEADA-28', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-28', false, null),   -- "não quero" na inscrição
    (29, 'BLOQUEADA-29', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-29', false, null),   -- "não quero" em inscrição excluída
    (30, 'Pessoa Trinta Teste', null, 1000, null, false, null),     -- "não quero" excluído: aparece
    (31, 'Pessoa Trinta e Um Teste', null, 1001, null, false, null),  -- desempate do próximo toque
    (32, 'BLOQUEADA-32', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-32', false, null),   -- "não quero" sem pessoa, pela chave
    (33, 'BLOQUEADA-33', 'BLOQUEADA-CARGO', 1000, 'BLOQUEADA-PERFIL-33', false, null),   -- idem, pela outra inscrição
    (34, 'Pessoa Trinta e Quatro Teste', null, 1000, null, false, null),  -- o mesmo caso da 32, com o "nao" excluído
    (35, 'Pessoa Trinta e Cinco Teste', null, 1000, null, false, null);   -- o mesmo caso da 33, com o "nao" excluído
  -- a chave da pessoa (as outras ficam nulas: pessoas.chave é livre, para a sentinela não casar todas as chaves)
  update banco_central.pessoas set chave = 'linkedin:teste-sem-pessoa-32-inventado' where id = 32;
  update banco_central.pessoas set chave = 'linkedin:teste-pessoa-33-inventado' where id = 33;
  update banco_central.pessoas set chave = 'linkedin:teste-sem-pessoa-34-inventado' where id = 34;
  update banco_central.pessoas set chave = 'linkedin:teste-pessoa-35-inventado' where id = 35;
  -- a pessoa 26 não existe: apagada por LGPD, a inscrição 126 ficou sem pessoa
  insert into banco_central.contatos (id, pessoa_id, tipo, valor, status) values
    (1,  1, 'email',    'um-verificado@exemplo.test', 'verified'),
    (2,  1, 'email',    'um-pessoal@exemplo.test', 'mandado_pela_pessoa'),
    (3,  1, 'email',    'ADIVINHADO-1@exemplo.test', 'extrapolated'),
    (4,  1, 'telefone', '+55 11 0000-0001', 'work_hq'),
    (5,  1, 'telefone', '+55 11 0000-0002', 'visto_no_perfil'),
    (6,  7, 'email',    'ADIVINHADO-7@exemplo.test', 'extrapolated'),
    (7,  7, 'email',    'DESCONHECIDO-7@exemplo.test', 'status_novo'),
    (8,  7, 'telefone', 'DESCONHECIDO-TEL-7', null),
    (9,  8, 'email',    'oito@exemplo.test', 'visto_no_perfil'),
    (10, 8, 'telefone', '+55 11 0000-0010', 'work_hq'),
    (11, 9, 'email',    'nove@exemplo.test', 'verified'),
    (12, 9, 'telefone', '+55 11 0000-0013', 'visto_no_perfil'),
    (13, 9, 'telefone', '+55 11 0000-0012', 'mandado_pela_pessoa'),
    (14, 9, 'email',    '   ', 'mandado_pela_pessoa'),  -- em branco: não conta
    (20, 20, 'email', 'BLOQUEADA-EMAIL-20@exemplo.test', 'verified'),
    (21, 21, 'email', 'BLOQUEADA-EMAIL-21@exemplo.test', 'verified'),
    (22, 22, 'email', 'BLOQUEADA-EMAIL-22@exemplo.test', 'verified'),
    (23, 23, 'email', 'BLOQUEADA-EMAIL-23@exemplo.test', 'verified'),
    (24, 24, 'email', 'BLOQUEADA-EMAIL-24@exemplo.test', 'verified'),
    (25, 25, 'telefone', 'BLOQUEADA-TEL-25', 'mandado_pela_pessoa');
  insert into banco_central.historico_contatos (id, fonte, id_na_fonte, bloqueio) values
    (1, 'hubspot', 'h-1', 'descadastro'), (2, 'rd_station', 'h-2', 'recusou_comunicacao'),
    (3, 'apollo', 'h-3', 'eliminacao_lgpd'), (4, 'pipedrive', 'h-4', null);
  insert into banco_central.v_historico_pessoa (pessoa_id, contato_id) values (22, 1), (23, 2), (24, 3), (27, 4);

  insert into banco_central.v_inscricoes (id, cadencia_id, pessoa_id, empresa_id, andamento, excluido_em) values
    (100, 10, 1,  1000, 'Em trabalho', null),
    (101, 10, 7,  null, 'Vai começar', null),          -- sem empresa na inscrição: vale a da pessoa
    (102, 10, 8,  1000, 'Aguardando resposta', null),
    (103, 10, 9,  1001, 'Em trabalho', null),
    (104, 10, 10, 1000, 'Em trabalho', null),           -- vence depois do dia
    (105, 10, 11, 1000, 'Em trabalho', null),           -- sem data
    (106, 10, 12, 1000, 'Finalizou', null),             -- andamento fora da lista
    (107, 10, 13, 1000, null, null),                    -- andamento nulo
    (108, 20, 14, 1000, 'Em trabalho', null),           -- cadência em pausa
    (109, 30, 15, 1000, 'Em trabalho', null),           -- cadência encerrada
    (110, 40, 16, 1000, 'Em trabalho', null),           -- cadência planejada
    (120, 10, 20, 1000, 'Em trabalho', null),
    (121, 10, 21, 1000, 'Em trabalho', null),
    (122, 10, 22, 1000, 'Em trabalho', null),
    (123, 10, 23, 1000, 'Em trabalho', null),
    (124, 10, 24, 1000, 'Em trabalho', null),
    (125, 10, 25, 1000, 'Em trabalho', '2026-12-01 12:00+00'),  -- inscrição excluída
    (126, 10, 26, 1000, 'Em trabalho', null),
    (127, 10, 27, null, 'Em trabalho', null),
    (128, 10, 28, 1000, 'Em trabalho', null),
    (129, 10, 29, 1000, 'Em trabalho', null),
    (130, 10, 30, 1000, 'Em trabalho', null),
    (131, 10, 31, null, 'Em trabalho', null),
    (132, 10, 32, 1000, 'Em trabalho', null),
    (133, 10, 33, 1000, 'Em trabalho', null);
  -- a tabela inscricoes (o "não quero" vale para qualquer inscrição da pessoa, inclusive a excluída, que a v_inscricoes
  -- não mostra): as mesmas da visão e a 229, excluída, da pessoa 29
  insert into banco_central.inscricoes (id, cadencia_id, pessoa_id, empresa_id, andamento, excluido_em)
  select id, cadencia_id, pessoa_id, empresa_id, andamento, excluido_em from banco_central.v_inscricoes;
  insert into banco_central.inscricoes (id, cadencia_id, pessoa_id, empresa_id, andamento, excluido_em) values
    (229, 20, 29, 1000, 'Finalizou', '2026-12-01 12:00+00'),
    (135, 20, 35, 1000, 'Finalizou', null),
    -- inscrições sem pessoa ligada (pessoa_id nulo), com "não quero": 232 e 233 valem; 234 e 235 têm o "nao" excluído
    (232, 20, null, null, 'Finalizou', null),
    (233, 20, null, null, 'Finalizou', null),
    (234, 20, null, null, 'Finalizou', null),
    (235, 20, null, null, 'Finalizou', null);
  -- a chave de contato (as outras ficam nulas, como a pessoas.chave): a 232 casa com a chave da pessoa 32; a 233, com a
  -- inscrição 133 da pessoa 33 (a chave da pessoa 33 é outra); a 234 e a 235, o mesmo com as pessoas 34 e 35
  update banco_central.inscricoes set chave_contato = 'linkedin:teste-sem-pessoa-32-inventado' where id = 232;
  update banco_central.inscricoes set chave_contato = 'email:teste-33@exemplo.test' where id in (133, 233);
  update banco_central.inscricoes set chave_contato = 'linkedin:teste-sem-pessoa-34-inventado' where id = 234;
  update banco_central.inscricoes set chave_contato = 'email:teste-35@exemplo.test' where id in (135, 235);
  insert into banco_central.v_toques (id, inscricao_id, toque_n, canal, envio, enviado_em, excluido_em) values
    (1,  100, 3, 'Telefone', 'planejado',   '2026-12-15 12:00+00', null),
    (2,  100, 2, 'E-mail',   'enviado',     '2026-12-15 11:00+00', null),
    (3,  100, 5, 'E-mail',   'suspenso',    '2026-12-14 12:00+00', null),  -- os outros valores do check: não contam
    (4,  100, 6, 'E-mail',   'nao_enviado', '2026-12-13 12:00+00', null),
    (5,  101, 1, null,       'planejado',   '2026-12-16 02:30+00', null),  -- 15/12 23:30 em SP: vence hoje, sem canal
    (6,  102, 2, 'Whatsapp', 'planejado',   '2026-12-10 15:00+00', null),  -- o mais antigo da inscrição
    (7,  102, 4, 'Telefone', 'planejado',   '2026-12-12 15:00+00', null),
    (8,  102, 1, 'E-mail',   'enviado',     '2026-12-08 15:00+00', null),
    (9,  103, 2, 'LinkedIn', 'planejado',   '2026-12-15 02:00+00', null),  -- 14/12 23:00 em SP: atrasada
    (10, 104, 2, 'Telefone', 'planejado',   '2026-12-16 15:00+00', null),
    (11, 105, 2, 'Telefone', 'planejado',   null, null),                   -- sem data
    (12, 105, 3, 'Telefone', 'planejado',   '2026-12-15 15:00+00', '2026-12-14 12:00+00'),  -- toque excluído
    (13, 106, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (14, 107, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (15, 108, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (16, 109, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (17, 110, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (20, 120, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (21, 121, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (22, 122, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (23, 123, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (24, 124, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (25, 125, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (26, 126, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (27, 127, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (28, 127, 1, 'E-mail',   'enviado',     '2026-12-11 15:00+00', '2026-12-12 12:00+00'),  -- envio excluído
    (29, 128, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (30, 129, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (31, 130, 2, 'E-mail',   'planejado',   '2026-12-15 15:00+00', null),
    -- desempate: os dois no dia 15/12 em São Paulo; o de toque_n 2 é o mais tarde no horário e tem canal em branco
    (32, 131, 6, 'Telefone', 'planejado',   '2026-12-15 12:00+00', null),
    (33, 131, 2, '   ',      'planejado',   '2026-12-16 01:00+00', null),  -- 15/12 22:00 em SP
    (34, 132, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null),
    (35, 133, 2, 'Telefone', 'planejado',   '2026-12-15 15:00+00', null);
  insert into banco_central.v_respostas (id, inscricao_id, tipo, interesse, recebida_em, excluido_em) values
    (1, 100, 'humana',        null,          '2026-12-14 20:00+00', null),
    (2, 103, 'humana',        null,          '2026-12-14 20:00+00', null),
    (3, 102, 'automatica',    'interessado', '2026-12-14 20:00+00', null),  -- os outros tipos: não é resposta
    (4, 102, 'falha_entrega', 'neutro',      '2026-12-14 20:00+00', null),
    (5, 102, 'registro_time', 'neutro',      '2026-12-14 20:00+00', null),
    (6, 101, 'automatica',    'indicou',     '2026-12-14 20:00+00', null),
    (7, 101, 'humana',        null,          '2026-12-14 20:00+00', '2026-12-14 21:00+00'),  -- resposta excluída
    (8, 128, 'humana',        'nao',         '2026-12-14 20:00+00', null),   -- "não quero": sai
    (9, 229, 'humana',        'nao',         '2026-11-20 20:00+00', null),   -- "não quero" na inscrição excluída: sai
    (10, 130, 'humana',       'nao',         '2026-12-14 20:00+00', '2026-12-14 21:00+00'),  -- excluído: não conta
    (11, 130, 'humana',       'interessado', '2026-12-14 22:00+00', null),
    (12, 232, 'humana',       'nao',         '2026-12-10 20:00+00', null),   -- sem pessoa: sai a pessoa 32, pela chave
    (13, 233, 'humana',       'nao',         '2026-12-10 20:00+00', null),   -- sem pessoa: sai a pessoa 33, pela 133
    (14, 234, 'humana',       'nao',         '2026-12-10 20:00+00', '2026-12-11 20:00+00'),  -- excluído: não conta
    (15, 235, 'humana',       'nao',         '2026-12-10 20:00+00', '2026-12-11 20:00+00');  -- excluído: não conta

  -- controle dos checks: uma pessoa e uma empresa de enchimento para cada valor de check que a Fila não usou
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

  -- os booleanos fora da lista começam falsos (o f12 inverte todos)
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
    (u_membro, 'teste-fila@motim.cc', now(), 'authenticated', 'authenticated'),
    (u_fora,   'teste-fila@outro.example', now(), 'authenticated', 'authenticated'),
    (u_senha,  'teste-fila-senha@motim.cc', now(), 'authenticated', 'authenticated');
  insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at, updated_at) values
    (gen_random_uuid(), u_membro, 'google', 'teste-f-1',
     '{"email": "teste-fila@motim.cc", "email_verified": true, "custom_claims": {"hd": "motim.cc"}}', now(), now()),
    (gen_random_uuid(), u_fora, 'google', 'teste-f-2',
     '{"email": "teste-fila@outro.example", "email_verified": true, "custom_claims": {"hd": "outro.example"}}', now(), now()),
    (gen_random_uuid(), u_senha, 'email', 'teste-f-3',
     '{"email": "teste-fila-senha@motim.cc", "email_verified": true}', now(), now());

  -- f1: execute só para authenticated
  select count(*) into n
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace, aclexplode(f.proacl) a
  where ns.nspname = 'cockpit' and f.proname = 'ler_fila_do_dia' and a.privilege_type = 'EXECUTE'
    and a.grantee <> f.proowner;
  r := r || jsonb_build_object('f1', case when n = 1
      and has_function_privilege('authenticated', 'cockpit.ler_fila_do_dia(date)', 'execute')
      and not has_function_privilege('anon', 'cockpit.ler_fila_do_dia(date)', 'execute')
      and not has_function_privilege('service_role', 'cockpit.ler_fila_do_dia(date)', 'execute')
      and not exists (select 1 from pg_proc f, aclexplode(f.proacl) a
                      where f.oid = 'cockpit.ler_fila_do_dia(date)'::regprocedure and a.grantee = 0)
    then 'ok' else 'FALHOU' end);

  -- f2: a lista exata de funções e o esquema
  select string_agg(f.proname, ',' order by f.proname) into t
  from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
  where ns.nspname = 'cockpit' and has_function_privilege('authenticated', f.oid, 'execute');
  r := r || jsonb_build_object('f2', case when t = 'ler_fila_do_dia,ler_painel_do_dia,ler_relacionamentos'
      and has_schema_privilege('authenticated', 'cockpit', 'usage')
      and not has_schema_privilege('authenticated', 'cockpit', 'create')
      and not has_schema_privilege('anon', 'cockpit', 'usage')
      and not exists (select 1 from pg_proc f join pg_namespace ns on ns.oid = f.pronamespace
                      where ns.nspname = 'cockpit' and has_function_privilege('anon', f.oid, 'execute'))
    then 'ok' else 'FALHOU: ' || coalesce(t, '(nenhuma)') end);

  -- f3: security definer, stable, search_path vazio, dono com bypassrls
  r := r || jsonb_build_object('f3', case when (
      select f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']
             and (select rolbypassrls or rolsuper from pg_roles where oid = f.proowner)
      from pg_proc f where f.oid = 'cockpit.ler_fila_do_dia(date)'::regprocedure)
    then 'ok' else 'FALHOU' end);

  -- f4: quem não é membro lê 0 linhas; anon nem executa
  falhas := '';
  for p in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('quem', 'sem conta', 'claims', jsonb_build_object('role', 'authenticated')),
      jsonb_build_object('quem', 'outro domínio', 'claims', jsonb_build_object('sub', u_fora, 'role', 'authenticated')),
      jsonb_build_object('quem', 'e-mail e senha', 'claims', jsonb_build_object('sub', u_senha, 'role', 'authenticated'))))
  loop
    perform set_config('request.jwt.claims', (p -> 'claims')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from cockpit.ler_fila_do_dia('2026-12-15');
    execute 'reset role';
    if n <> 0 then falhas := falhas || ' ' || (p ->> 'quem') || ' leu ' || n || ';'; end if;
  end loop;
  begin
    perform set_config('request.jwt.claims', '{"role": "anon"}', true);
    execute 'set local role anon';
    perform cockpit.ler_fila_do_dia('2026-12-15');
    execute 'reset role';
    falhas := falhas || ' anon executou;';
  exception when insufficient_privilege then
    execute 'reset role';
  end;
  r := r || jsonb_build_object('f4', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- o membro lê o dia 15/12/2026
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*), max(x.fila::text)::jsonb into n, saida from cockpit.ler_fila_do_dia('2026-12-15') x;
  execute 'reset role';

  -- f5: o JSON inteiro
  esperado := jsonb_build_object(
    'versao', 'cockpit_2',
    'dia', '2026-12-15',
    'escopo', 'time inteiro',
    'contagens', jsonb_build_object('ativas', 9, 'vence_hoje', 5, 'atrasadas', 2, 'sem_data', 1, 'depois_do_dia', 1),
    'sem_data_por_motivo', jsonb_build_object('nenhum_toque', 1, 'cadencia_terminada', 0),
    'vence_hoje', jsonb_build_array(
      jsonb_build_object('inscricao', 130, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 2, 'canal', 'E-mail',
        'vence_em', '2026-12-15', 'dias_de_atraso', 0, 'respondeu', true, 'ultimo_toque_em', null,
        'nome', 'Pessoa Trinta Teste', 'cargo', null, 'empresa', 'Empresa Um Teste',
        'email', null, 'telefone', null, 'linkedin', null),
      jsonb_build_object('inscricao', 100, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 3, 'canal', 'Telefone',
        'vence_em', '2026-12-15', 'dias_de_atraso', 0, 'respondeu', true, 'ultimo_toque_em', '2026-12-15',
        'nome', 'Pessoa Um Teste', 'cargo', 'Cargo Um', 'empresa', 'Empresa Um Teste',
        'email', 'um-pessoal@exemplo.test', 'telefone', '+55 11 0000-0002',
        'linkedin', 'https://www.linkedin.com/in/teste-um-inventado'),
      jsonb_build_object('inscricao', 101, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 1, 'canal', 'sem canal',
        'vence_em', '2026-12-15', 'dias_de_atraso', 0, 'respondeu', false, 'ultimo_toque_em', null,
        'nome', 'Pessoa Sete Teste', 'cargo', null, 'empresa', 'Empresa Dois Teste',
        'email', null, 'telefone', null, 'linkedin', 'https://www.linkedin.com/in/teste-sete-inventado'),
      jsonb_build_object('inscricao', 127, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 2, 'canal', 'Telefone',
        'vence_em', '2026-12-15', 'dias_de_atraso', 0, 'respondeu', false, 'ultimo_toque_em', null,
        'nome', 'Pessoa Vinte e Sete Teste', 'cargo', null, 'empresa', 'Empresa Dois Teste',
        'email', null, 'telefone', null, 'linkedin', 'https://www.linkedin.com/in/teste-vinte-e-sete-inventado'),
      jsonb_build_object('inscricao', 131, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 2, 'canal', 'sem canal',
        'vence_em', '2026-12-15', 'dias_de_atraso', 0, 'respondeu', false, 'ultimo_toque_em', null,
        'nome', 'Pessoa Trinta e Um Teste', 'cargo', null, 'empresa', 'Empresa Dois Teste',
        'email', null, 'telefone', null, 'linkedin', null)),
    'atrasadas', jsonb_build_array(
      jsonb_build_object('inscricao', 103, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 2, 'canal', 'LinkedIn',
        'vence_em', '2026-12-14', 'dias_de_atraso', 1, 'respondeu', true, 'ultimo_toque_em', null,
        'nome', 'Pessoa Nove Teste', 'cargo', 'Cargo Nove', 'empresa', 'Empresa Dois Teste',
        'email', 'nove@exemplo.test', 'telefone', '+55 11 0000-0012', 'linkedin', null),
      jsonb_build_object('inscricao', 102, 'cadencia', 10, 'estrategia', 'est_a', 'passo', 2, 'canal', 'Whatsapp',
        'vence_em', '2026-12-10', 'dias_de_atraso', 5, 'respondeu', false, 'ultimo_toque_em', '2026-12-08',
        'nome', 'Pessoa Oito Teste', 'cargo', 'Cargo Oito', 'empresa', 'Empresa Um Teste',
        'email', 'oito@exemplo.test', 'telefone', '+55 11 0000-0010',
        'linkedin', 'https://www.linkedin.com/in/teste-oito-inventado')),
    'sem_dado', jsonb_build_object(
      'data_do_proximo_toque', 'falta: data do próximo toque', 'tarefas_hubspot', 'falta: HubSpot'));
  r := r || jsonb_build_object('f5', case when n = 1 and saida = esperado then 'ok'
    else 'FALHOU: linhas ' || n || ', saída ' || coalesce(saida::text, '(nula)') end);

  -- f6: LGPD, com o controle
  falhas := '';
  if saida is null then falhas := ' sem saída;'; end if;
  if strpos(coalesce(saida::text, ''), 'BLOQUEADA') > 0 then falhas := falhas || ' BLOQUEADA na saída;'; end if;
  select string_agg(x ->> 'inscricao', ',') into t
  from jsonb_array_elements(coalesce(saida -> 'vence_hoje', '[]') || coalesce(saida -> 'atrasadas', '[]')) x
  where (x ->> 'inscricao')::int in (120, 121, 122, 123, 124, 125, 126, 128, 129, 132, 133);
  if t is not null then falhas := falhas || ' inscrições bloqueadas na saída: ' || t || ';'; end if;
  -- controle: a pessoa com histórico sem bloqueio aparece; cada bloqueada tem um toque planejado que venceria hoje
  if not exists (select 1 from jsonb_array_elements(coalesce(saida -> 'vence_hoje', '[]')) x where x ->> 'inscricao' = '127')
    then falhas := falhas || ' controle: a 127 (histórico sem bloqueio) sumiu;'; end if;
  if not exists (select 1 from jsonb_array_elements(coalesce(saida -> 'vence_hoje', '[]')) x where x ->> 'inscricao' = '130')
    then falhas := falhas || ' controle: a 130 ("não quero" excluído) sumiu;'; end if;
  select count(distinct inscricao_id) into n from banco_central.v_toques
  where inscricao_id in (120, 121, 122, 123, 124, 125, 126, 128, 129, 132, 133) and envio = 'planejado'
    and (enviado_em at time zone 'America/Sao_Paulo')::date = '2026-12-15';
  if n <> 11 then falhas := falhas || ' controle: ' || n || ' de 11 bloqueadas com toque de hoje;'; end if;
  r := r || jsonb_build_object('f6', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- f7: a forma exata
  falhas := '';
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida, '{}')) k)
     is distinct from array['atrasadas', 'contagens', 'dia', 'escopo', 'sem_dado', 'sem_data_por_motivo', 'vence_hoje', 'versao'] then
    falhas := falhas || ' chaves de cima;'; end if;
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida -> 'contagens', '{}')) k)
     is distinct from array['ativas', 'atrasadas', 'depois_do_dia', 'sem_data', 'vence_hoje'] then
    falhas := falhas || ' chaves de contagens;'; end if;
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida -> 'sem_data_por_motivo', '{}')) k)
     is distinct from array['cadencia_terminada', 'nenhum_toque'] then
    falhas := falhas || ' chaves de sem_data_por_motivo;'; end if;
  if (select array_agg(k order by k collate "C") from jsonb_object_keys(coalesce(saida -> 'sem_dado', '{}')) k)
     is distinct from array['data_do_proximo_toque', 'tarefas_hubspot'] then
    falhas := falhas || ' chaves de sem_dado;'; end if;
  for item in select x from jsonb_array_elements(coalesce(saida -> 'vence_hoje', '[]') || coalesce(saida -> 'atrasadas', '[]')) x
  loop
    if (select array_agg(k order by k collate "C") from jsonb_object_keys(item) k) is distinct from chaves_item then
      falhas := falhas || ' item ' || coalesce(item ->> 'inscricao', '?') || ' com chaves fora da lista;';
    end if;
  end loop;
  if jsonb_array_length(coalesce(saida -> 'vence_hoje', '[]')) + jsonb_array_length(coalesce(saida -> 'atrasadas', '[]')) = 0
    then falhas := falhas || ' sem item para conferir;'; end if;
  r := r || jsonb_build_object('f7', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- f8: sem coluna além da lista, com o controle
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
  -- as colunas de texto, data e número (não booleanas) das 17 tabelas do ensaio menos as livres (contado em 24/12/2026)
  if n <> 236 then falhas := falhas || ' controle: ' || n || ' colunas marcadas, esperado 236;'; end if;
  -- todo valor de check das tabelas que a função lê tem linha (pg_constraint de produção, 17/12/2026)
  for t in
    select x from unnest(array[
      'v_estrategias.situacao=planejada', 'v_estrategias.situacao=em_andamento', 'v_estrategias.situacao=em_pausa',
      'v_estrategias.situacao=encerrada',
      'v_cadencias.situacao=planejada', 'v_cadencias.situacao=em_andamento', 'v_cadencias.situacao=em_pausa',
      'v_cadencias.situacao=encerrada',
      'v_toques.envio=planejado', 'v_toques.envio=enviado', 'v_toques.envio=nao_enviado', 'v_toques.envio=suspenso',
      'v_respostas.tipo=humana', 'v_respostas.tipo=automatica', 'v_respostas.tipo=falha_entrega',
      'v_respostas.tipo=registro_time',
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
  r := r || jsonb_build_object('f8', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- f9: o membro não lê o banco_central direto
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
  r := r || jsonb_build_object('f9', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- f10: coerência das contagens
  r := r || jsonb_build_object('f10', case when
      (saida #>> '{contagens,vence_hoje}')::int = jsonb_array_length(saida -> 'vence_hoje')
      and (saida #>> '{contagens,atrasadas}')::int = jsonb_array_length(saida -> 'atrasadas')
      and (saida #>> '{contagens,ativas}')::int = (saida #>> '{contagens,vence_hoje}')::int
          + (saida #>> '{contagens,atrasadas}')::int + (saida #>> '{contagens,sem_data}')::int
          + (saida #>> '{contagens,depois_do_dia}')::int
      and (saida #>> '{contagens,sem_data}')::int = (saida #>> '{sem_data_por_motivo,nenhum_toque}')::int
          + (saida #>> '{sem_data_por_motivo,cadencia_terminada}')::int
    then 'ok' else 'FALHOU' end);

  -- f11: sem dia, hoje em São Paulo
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.fila ->> 'dia') into t from cockpit.ler_fila_do_dia() x;
  select max(x.fila ->> 'dia') into cond from cockpit.ler_fila_do_dia('2999-01-01') x;
  execute 'reset role';
  r := r || jsonb_build_object('f11', case when t = ((now() at time zone 'America/Sao_Paulo')::date)::text
      and cond = t
    then 'ok' else 'FALHOU: sem dia ' || coalesce(t, '(nulo)') || ', futuro ' || coalesce(cond, '(nulo)') end);

  -- f12: inverter todo booleano fora da lista não muda a saída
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
  select max(x.fila::text)::jsonb into saida2 from cockpit.ler_fila_do_dia('2026-12-15') x;
  execute 'reset role';
  r := r || jsonb_build_object('f12', case when n > 0 and saida2 = saida and saida is not null then 'ok'
    else 'FALHOU: ' || n || ' colunas invertidas, saída ' || coalesce(saida2::text, '(nula)') end);

  -- f14 (antes do f13, que muda o fixture): o filtro único
  falhas := '';
  if not exists (select 1 from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure
                 and not f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=""']) then
    falhas := falhas || ' pessoas_bloqueadas não é invoker, stable e de search_path vazio;'; end if;
  if exists (select 1 from pg_proc f, aclexplode(f.proacl) a
             where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure and a.privilege_type = 'EXECUTE'
               and a.grantee <> f.proowner)
     or (select f.proacl is null from pg_proc f where f.oid = 'cockpit.pessoas_bloqueadas()'::regprocedure) then
    falhas := falhas || ' pessoas_bloqueadas com execute para papel de fora;'; end if;
  select string_agg(b.pessoa_id::text, ',' order by b.pessoa_id) into t from cockpit.pessoas_bloqueadas() b;
  if t is distinct from '20,21,22,23,24,28,29,32,33' then falhas := falhas || ' bloqueadas: ' || coalesce(t, '(nenhuma)') || ';'; end if;
  for t in select unnest(array['cockpit.ler_fila_do_dia(date)', 'cockpit.ler_relacionamentos(date)']) loop
    cond := pg_get_functiondef(t::regprocedure);
    if strpos(cond, 'cockpit.pessoas_bloqueadas()') = 0 then falhas := falhas || ' ' || t || ' sem o filtro único;'; end if;
    if strpos(cond, 'bloqueio is not null') > 0 or strpos(cond, 'opt_out') > 0 or strpos(cond, 'interesse') > 0 then
      falhas := falhas || ' ' || t || ' com filtro de bloqueio próprio;'; end if;
  end loop;
  r := r || jsonb_build_object('f14', case when falhas = '' then 'ok' else 'FALHOU:' || falhas end);

  -- f13: controle do "não quero": sem o "nao", a pessoa 28 volta
  update banco_central.v_respostas set interesse = 'neutro' where inscricao_id = 128 and interesse = 'nao';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u_membro, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select max(x.fila::text)::jsonb into saida2 from cockpit.ler_fila_do_dia('2026-12-15') x;
  execute 'reset role';
  r := r || jsonb_build_object('f13', case when exists (
      select 1 from jsonb_array_elements(coalesce(saida2 -> 'vence_hoje', '[]')) x
      where x ->> 'inscricao' = '128' and x ->> 'nome' = 'BLOQUEADA-28')
      and (saida2 #>> '{contagens,ativas}')::int = (saida #>> '{contagens,ativas}')::int + 1
    then 'ok' else 'FALHOU: ' || coalesce(saida2::text, '(nula)') end);

  raise exception 'ENSAIO cockpit_2: %', r;
end;
$t$;
