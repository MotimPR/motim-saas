-- SaaS da MOTIM, parte 2: toda coleta paga entra em geo.respostas, inclusive a de uma reexecução (MOT-418).
-- Nome no Supabase: saas_geo_2_toda_coleta_em_respostas
--
-- Por quê: regra do Felipe de 16/12/2026, "tudo sempre é gravado no banco". Uma reexecução do workflow do monitor de
-- GEO (Re-run) paga as IAs de novo e grava a mesma rodada. Com a chave única rodada + motor + pergunta, o banco ficava
-- só com a primeira coleta, e a segunda (com o custo dela) ficava só no artefato de 90 dias. A chave passa a incluir a
-- hora da coleta: duas coletas da mesma pergunta viram duas linhas, e gravar de novo a mesma linha do arquivo (mesma
-- hora) continua sem duplicar. A primeira coleta de cada pergunta numa rodada é a de menor coletado_em, a mesma que a
-- leitura do painel usa.
--
-- O que muda: só a restrição respostas_unica de geo.respostas. Tabelas, permissões, regras de acesso por linha e o
-- esquema banco_central ficam como estão. A chave nova contém a antiga, então vale para qualquer dado que já exista;
-- drop e add vão no mesmo alter table, sem janela sem chave única.
--
-- Ordem: aplicar antes do merge da PR que traz o gravador (python -m motim_crawler.geo.banco), que pede o conflito por
-- (rodada_id, motor, prompt_id, coletado_em). Sem esta migração, o PostgREST recusa o pedido (nenhuma restrição única
-- com essas colunas) e o passo "Gravar no banco" fica vermelho, sem gravar resposta.

alter table geo.respostas
  drop constraint respostas_unica,
  add constraint respostas_unica unique (rodada_id, motor, prompt_id, coletado_em);

comment on constraint respostas_unica on geo.respostas is 'Uma linha por coleta: rodada, motor, pergunta e hora da coleta (saas_geo_2, MOT-418). Reexecução da mesma rodada vira outra linha; a primeira coleta é a de menor coletado_em.';
