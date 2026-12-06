-- Repositório do outbound, parte 13: quem não fez graduação em Direito na USP (decisões do growth em 04/12/2026).
-- Nome no Supabase: repositorio_13_nao_e_direito_usp
--
-- Por quê: o motivo de saída "sem_graduacao" dava a entender que a pessoa não tem faculdade. As 252 pessoas da
-- lista Direito USP com esse motivo têm graduação, só que não em Direito na USP (Largo São Francisco): fizeram outra
-- universidade, outro curso na USP, só pós ou especialização na USP, Direito em Ribeirão Preto, ou não concluíram.
-- A regra da frente é a graduação (bacharelado, LL.B.); pós, especialização, mestrado, doutorado e MBA não contam.
-- Essas pessoas saíram da aba "Fila | Direito USP" da Central em 04/12/2026 e ficam só no banco (e na espelho da coleta).
--
-- O que muda:
--   1. motivo_saida "sem_graduacao" passa a se chamar "nao_e_direito_usp" (regra da tabela, dados, função de carga e visão);
--   2. pessoa_lista ganha motivo_detalhe, com o que a checagem do Cowork viu: outra_universidade, outro_curso_usp,
--      so_pos_usp, direito_ribeirao_preto, nao_concluiu ou nao_informado (quem veio da leitura do 1º grau, que guardou
--      o motivo só em texto livre);
--   3. a visão da aba (v_fila_direito_usp_aba) deixa de devolver quem está como nao_e_direito_usp, para a cópia diária
--      não trazer essas pessoas de volta para a aba quando a sincronização do PR 43 for publicada.
--
-- Já feito fora desta migração (cargas 31, 35 e 39, 04 a 06/12/2026): pessoas.direito_usp_graduacao_confirmada = false nas 252
-- (checadas e fora; nenhuma checagem nem o crawler abre o perfil de novo).
--
-- Atualização de 05/12/2026: entram 3 pessoas que vieram da CVM e a checagem do Cowork de 05/12 deu fora (carga 35).
-- Atualização de 06/12/2026: entra 1 pessoa da CVM de 2024 que a checagem do Cowork de 06/12 deu fora (carga 39).
-- Travas: para sem mudar nada se o número de pessoas com sem_graduacao não for 252, se algum ID da lista de detalhes não
-- estiver entre elas, ou se o texto da função ou da visão não tiver os trechos esperados.

do $trava$
declare v_n int;
begin
  select count(*) into v_n from banco_central.pessoa_lista where lista_id = 1 and motivo_saida = 'sem_graduacao';
  if v_n <> 252 then
    raise exception 'repositorio_13: esperava 252 pessoas com sem_graduacao na lista 1 e achou %; nada foi mudado', v_n;
  end if;
end $trava$;

alter table banco_central.pessoa_lista drop constraint pessoa_lista_motivo_saida_check;

alter table banco_central.pessoa_lista add column motivo_detalhe text;
alter table banco_central.pessoa_lista add constraint pessoa_lista_motivo_detalhe_check
  check (motivo_detalhe is null or motivo_detalhe = any (array['outra_universidade','outro_curso_usp','so_pos_usp','direito_ribeirao_preto','nao_concluiu','nao_informado']));
comment on column banco_central.pessoa_lista.motivo_detalhe is 'Detalhe do motivo de saída. Para nao_e_direito_usp: outra_universidade, outro_curso_usp, so_pos_usp (pós, especialização, mestrado, doutorado ou MBA na USP, sem a graduação em Direito), direito_ribeirao_preto, nao_concluiu ou nao_informado.';

create temp table t_detalhe (pessoa_id bigint primary key, detalhe text not null);
insert into t_detalhe (pessoa_id, detalhe) values
(2,'outra_universidade'),
(4,'outro_curso_usp'),
(6,'outra_universidade'),
(13,'outra_universidade'),
(14,'so_pos_usp'),
(18,'outra_universidade'),
(23,'outra_universidade'),
(38,'so_pos_usp'),
(40,'so_pos_usp'),
(42,'outra_universidade'),
(44,'outra_universidade'),
(46,'outra_universidade'),
(62,'outra_universidade'),
(69,'so_pos_usp'),
(70,'nao_concluiu'),
(74,'so_pos_usp'),
(75,'outra_universidade'),
(85,'so_pos_usp'),
(89,'outra_universidade'),
(94,'outra_universidade'),
(96,'so_pos_usp'),
(97,'outra_universidade'),
(99,'outra_universidade'),
(104,'nao_informado'),
(105,'so_pos_usp'),
(106,'outra_universidade'),
(108,'outra_universidade'),
(112,'outra_universidade'),
(120,'outra_universidade'),
(129,'so_pos_usp'),
(130,'outra_universidade'),
(131,'outra_universidade'),
(133,'outra_universidade'),
(134,'outra_universidade'),
(136,'outro_curso_usp'),
(145,'outra_universidade'),
(151,'outro_curso_usp'),
(154,'so_pos_usp'),
(159,'outro_curso_usp'),
(163,'outra_universidade'),
(165,'outra_universidade'),
(168,'outro_curso_usp'),
(169,'nao_informado'),
(170,'outro_curso_usp'),
(171,'so_pos_usp'),
(173,'outra_universidade'),
(174,'so_pos_usp'),
(178,'outro_curso_usp'),
(179,'outra_universidade'),
(180,'outra_universidade'),
(181,'outra_universidade'),
(182,'outro_curso_usp'),
(185,'outro_curso_usp'),
(186,'outra_universidade'),
(187,'outro_curso_usp'),
(189,'outra_universidade'),
(192,'so_pos_usp'),
(193,'so_pos_usp'),
(196,'outro_curso_usp'),
(199,'so_pos_usp'),
(201,'outra_universidade'),
(203,'outro_curso_usp'),
(204,'direito_ribeirao_preto'),
(207,'outro_curso_usp'),
(213,'outra_universidade'),
(215,'outro_curso_usp'),
(217,'so_pos_usp'),
(219,'outra_universidade'),
(221,'outra_universidade'),
(222,'outra_universidade'),
(224,'outro_curso_usp'),
(225,'outra_universidade'),
(230,'outra_universidade'),
(232,'outra_universidade'),
(233,'outra_universidade'),
(235,'outra_universidade'),
(237,'outra_universidade'),
(239,'outra_universidade'),
(244,'outra_universidade'),
(245,'outra_universidade'),
(247,'so_pos_usp'),
(249,'outro_curso_usp'),
(251,'outro_curso_usp'),
(254,'outro_curso_usp'),
(256,'outra_universidade'),
(257,'outro_curso_usp'),
(259,'outro_curso_usp'),
(263,'outro_curso_usp'),
(267,'outra_universidade'),
(268,'outro_curso_usp'),
(271,'outro_curso_usp'),
(272,'so_pos_usp'),
(274,'outro_curso_usp'),
(275,'outra_universidade'),
(277,'so_pos_usp'),
(278,'so_pos_usp'),
(282,'outro_curso_usp'),
(283,'so_pos_usp'),
(285,'so_pos_usp'),
(287,'outra_universidade'),
(289,'outra_universidade'),
(290,'outra_universidade'),
(291,'outro_curso_usp'),
(294,'outra_universidade'),
(295,'outra_universidade'),
(297,'so_pos_usp'),
(300,'nao_informado'),
(304,'outro_curso_usp'),
(305,'outro_curso_usp'),
(319,'so_pos_usp'),
(320,'outro_curso_usp'),
(321,'outra_universidade'),
(323,'so_pos_usp'),
(324,'outro_curso_usp'),
(326,'outro_curso_usp'),
(336,'so_pos_usp'),
(337,'outra_universidade'),
(342,'outra_universidade'),
(343,'so_pos_usp'),
(345,'outra_universidade'),
(346,'outro_curso_usp'),
(348,'outro_curso_usp'),
(353,'outra_universidade'),
(354,'outro_curso_usp'),
(357,'outra_universidade'),
(359,'outro_curso_usp'),
(362,'outra_universidade'),
(367,'outro_curso_usp'),
(370,'outra_universidade'),
(371,'outro_curso_usp'),
(372,'so_pos_usp'),
(373,'outro_curso_usp'),
(379,'outra_universidade'),
(384,'outro_curso_usp'),
(385,'so_pos_usp'),
(388,'outra_universidade'),
(389,'outra_universidade'),
(394,'outra_universidade'),
(397,'outra_universidade'),
(401,'outra_universidade'),
(403,'outro_curso_usp'),
(405,'outra_universidade'),
(406,'outra_universidade'),
(408,'so_pos_usp'),
(409,'outro_curso_usp'),
(412,'outra_universidade'),
(413,'outro_curso_usp'),
(416,'outra_universidade'),
(418,'outra_universidade'),
(419,'outra_universidade'),
(421,'outro_curso_usp'),
(423,'outro_curso_usp'),
(426,'outro_curso_usp'),
(427,'outro_curso_usp'),
(429,'outra_universidade'),
(430,'outro_curso_usp'),
(432,'so_pos_usp'),
(435,'outra_universidade'),
(436,'outra_universidade'),
(440,'outro_curso_usp'),
(444,'outra_universidade'),
(446,'outra_universidade'),
(448,'outra_universidade'),
(449,'outra_universidade'),
(450,'outro_curso_usp'),
(451,'outro_curso_usp'),
(452,'outra_universidade'),
(462,'outra_universidade'),
(463,'outra_universidade'),
(465,'outro_curso_usp'),
(480,'outra_universidade'),
(485,'outra_universidade'),
(486,'outra_universidade'),
(490,'outro_curso_usp'),
(491,'so_pos_usp'),
(492,'outro_curso_usp'),
(493,'outra_universidade'),
(494,'outra_universidade'),
(501,'outra_universidade'),
(503,'nao_informado'),
(504,'outro_curso_usp'),
(505,'outra_universidade'),
(506,'outra_universidade'),
(509,'outro_curso_usp'),
(510,'outra_universidade'),
(512,'outra_universidade'),
(514,'outra_universidade'),
(519,'outro_curso_usp'),
(521,'outra_universidade'),
(526,'outra_universidade'),
(527,'so_pos_usp'),
(532,'outra_universidade'),
(535,'outro_curso_usp'),
(537,'so_pos_usp'),
(538,'so_pos_usp'),
(539,'outro_curso_usp'),
(540,'outro_curso_usp'),
(546,'outro_curso_usp'),
(551,'outra_universidade'),
(556,'outra_universidade'),
(560,'outra_universidade'),
(561,'outra_universidade'),
(563,'outra_universidade'),
(567,'so_pos_usp'),
(569,'outra_universidade'),
(570,'nao_informado'),
(574,'nao_informado'),
(578,'nao_informado'),
(579,'nao_informado'),
(680,'nao_informado'),
(719,'nao_informado'),
(926,'nao_informado'),
(1206,'nao_informado'),
(1493,'nao_informado'),
(1548,'nao_informado'),
(1752,'nao_informado'),
(1802,'nao_informado'),
(1914,'nao_informado'),
(2374,'nao_informado'),
(2621,'nao_informado'),
(2788,'nao_informado'),
(3294,'nao_informado'),
(3355,'nao_informado'),
(3598,'nao_informado'),
(3706,'nao_informado'),
(4045,'nao_informado'),
(4143,'nao_informado'),
(4165,'nao_informado'),
(4878,'nao_informado'),
(4911,'nao_informado'),
(4978,'nao_informado'),
(5005,'nao_informado'),
(5164,'nao_informado'),
(5234,'nao_informado'),
(5236,'nao_informado'),
(5304,'nao_informado'),
(5377,'nao_informado'),
(5440,'nao_informado'),
(5463,'nao_informado'),
(5541,'nao_informado'),
(5584,'nao_informado'),
(5629,'nao_informado'),
(5637,'nao_informado'),
(5653,'nao_informado'),
(5655,'nao_informado'),
(5665,'nao_informado'),
(5679,'nao_informado'),
(5682,'nao_informado'),
(7286,'so_pos_usp'),
(7308,'outra_universidade'),
(7343,'so_pos_usp'),
(7459,'outra_universidade');

do $dados$
declare v_fora int; v_n int;
begin
  select count(*) into v_fora from t_detalhe d
   where not exists (select 1 from banco_central.pessoa_lista pl
                      where pl.pessoa_id = d.pessoa_id and pl.lista_id = 1 and pl.motivo_saida = 'sem_graduacao');
  if v_fora > 0 then
    raise exception 'repositorio_13: % IDs da lista de detalhes não estão com sem_graduacao; nada foi mudado', v_fora;
  end if;
  update banco_central.pessoa_lista pl
     set motivo_saida = 'nao_e_direito_usp', motivo_detalhe = d.detalhe
    from t_detalhe d
   where pl.pessoa_id = d.pessoa_id and pl.lista_id = 1 and pl.motivo_saida = 'sem_graduacao';
  get diagnostics v_n = row_count;
  if v_n <> 252 then
    raise exception 'repositorio_13: esperava atualizar 252 linhas e atualizou %; nada foi mudado', v_n;
  end if;
  if exists (select 1 from banco_central.pessoa_lista where motivo_saida = 'sem_graduacao') then
    raise exception 'repositorio_13: ainda há sem_graduacao em outra lista; nada foi mudado';
  end if;
end $dados$;

alter table banco_central.pessoa_lista add constraint pessoa_lista_motivo_saida_check
  check (motivo_saida is null or motivo_saida = any (array['cliente','ex_cliente','negociacao_aberta','contato_hubspot','piloto','escritorio','academia','setor_publico','fora_do_brasil','proximo_demais','opt_out','outra_pessoa_da_empresa','nao_e_direito_usp','outro']));
comment on column banco_central.pessoa_lista.motivo_saida is 'Por que a pessoa saiu da lista. nao_e_direito_usp: checada e sem a graduação (bacharelado) em Direito na USP, Largo São Francisco; até 04/12/2026 se chamava sem_graduacao.';

-- Função de carga do 1º grau e visão da aba: troca do texto, a partir do que está no banco, com trava de trecho.
do $codigo$
declare v_def text; v_n int;
begin
  v_def := pg_get_functiondef('banco_central.carga_cowork_1o_grau(jsonb)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, '''sem_graduacao''', ''))) / length('''sem_graduacao''');
  if v_n <> 2 then
    raise exception 'repositorio_13: a função carga_cowork_1o_grau tem % trechos sem_graduacao entre aspas (esperava 2); nada foi mudado', v_n;
  end if;
  execute replace(v_def, '''sem_graduacao''', '''nao_e_direito_usp''');

  v_def := pg_get_viewdef('banco_central.v_aba_usp_novembro'::regclass);
  v_n := (length(v_def) - length(replace(v_def, '''sem_graduacao''::text', ''))) / length('''sem_graduacao''::text');
  if v_n <> 1 then
    raise exception 'repositorio_13: a visão v_aba_usp_novembro tem % trechos sem_graduacao (esperava 1); nada foi mudado', v_n;
  end if;
  execute 'create or replace view banco_central.v_aba_usp_novembro as ' || replace(v_def, '''sem_graduacao''::text', '''nao_e_direito_usp''::text');
end $codigo$;

create or replace view banco_central.v_fila_direito_usp_aba as
 select v.ordem,
    (nullif(v.linha ->> 77, ''::text))::bigint as pessoa_id,
    v.linha || jsonb_build_array(coalesce(sc.observacao_time, ''::text)) as linha
   from banco_central.v_aba_usp_novembro v
     left join banco_central.selecao_campanha sc
       on sc.pessoa_id = (nullif(v.linha ->> 77, ''::text))::bigint and sc.lista_id = 9
  where not exists (
    select 1 from banco_central.pessoa_lista pl
     where pl.pessoa_id = (nullif(v.linha ->> 77, ''::text))::bigint
       and pl.lista_id = 1 and pl.motivo_saida = 'nao_e_direito_usp');
comment on view banco_central.v_fila_direito_usp_aba is 'Linhas da aba "Fila | Direito USP": a v_aba_usp_novembro com a observação do time no fim, sem quem foi checado e não fez a graduação em Direito na USP (motivo nao_e_direito_usp, desde 04/12/2026).';

drop table t_detalhe;
