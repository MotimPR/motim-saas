-- Repositório do outbound, parte 8: fotos da Central por 30 dias e aviso separado de divergência.
-- Nome no Supabase: repositorio_8_fotos_30_dias_e_avisos
--
-- Decisões do growth em 24/11/2026, depois da primeira cópia diária com a chave definitiva:
-- 1. A foto de cada aba (central_fotos) fica 30 dias, e não mais 90. O histórico de verdade está nos
--    toques, nas inscrições e na auditoria; a foto só serve para conferir ou desfazer um erro recente.
--    A própria cópia apaga as fotos com mais de 30 dias, antes de gravar a do dia. Continua a regra de
--    só gravar a foto da aba que mudou desde a última.
-- 2. A carga com aviso (toque enviado há mais de 7 dias que mudou, mudança em estratégia encerrada) e sem
--    divergência termina como 'com_aviso', e não mais como 'com_divergencia'. A rotina diária posta um
--    resumo por estratégia só nos dias com aviso.
--
-- O que não faz: não muda o que a cópia grava nos toques, inscrições e copies, e não envia nada.

alter table banco_central.cargas drop constraint cargas_situacao_check;
alter table banco_central.cargas add constraint cargas_situacao_check
  check (situacao = any (array['rodando', 'ok', 'com_aviso', 'com_divergencia', 'falhou']));

do $$
declare
  v_def text;
  v_foto_velho constant text := '  -- foto do dia
  for f in select * from jsonb_array_elements(coalesce(p->''fotos'', ''[]''::jsonb)) loop';
  v_foto_novo constant text := '  -- fotos com mais de 30 dias saem (decisão do growth, 24/11/2026)
  delete from central_fotos where data < v_hoje - 30;

  -- foto do dia
  for f in select * from jsonb_array_elements(coalesce(p->''fotos'', ''[]''::jsonb)) loop';
  v_sit_velho constant text := 'situacao = case when jsonb_array_length(div) > 0 or jsonb_array_length(avisos) > 0 then ''com_divergencia'' else ''ok'' end,';
  v_sit_novo constant text := 'situacao = case when jsonb_array_length(div) > 0 then ''com_divergencia''
                    when jsonb_array_length(avisos) > 0 then ''com_aviso'' else ''ok'' end,';
begin
  v_def := pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure);
  if position(v_foto_velho in v_def) = 0 then
    raise exception 'carga_central_diaria mudou: o trecho da foto do dia não foi encontrado';
  end if;
  if position(v_sit_velho in v_def) = 0 then
    raise exception 'carga_central_diaria mudou: o trecho da situação da carga não foi encontrado';
  end if;
  execute replace(replace(v_def, v_foto_velho, v_foto_novo), v_sit_velho, v_sit_novo);
end $$;

comment on function banco_central.carga_central_diaria(jsonb, text, integer) is 'Cópia diária da Central de Controle: foto da aba que mudou (guardada por 30 dias), acréscimo do que é novo e atualização do que mudou, sem apagar nada e sem mexer em cadência fechada. Termina como ok, com_aviso (toque enviado há mais de 7 dias alterado, mudança em estratégia encerrada) ou com_divergencia. Avisos e divergências ficam no resumo da carga, para a rotina diária das cadências postar.';

-- a carga de 24/11 que só teve aviso passa a constar como com_aviso
update banco_central.cargas set situacao = 'com_aviso'
 where tipo = 'copia_diaria' and situacao = 'com_divergencia'
   and jsonb_array_length(coalesce(resumo->'divergencias', '[]'::jsonb)) = 0
   and jsonb_array_length(coalesce(resumo->'avisos', '[]'::jsonb)) > 0;

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
