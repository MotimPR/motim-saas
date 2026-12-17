-- Migração repositorio_17_inscricao_358_duplicada (MOT-383). A aplicar depois da revisão e do OK do growth, junto
-- com a repositorio_16 (que impede a duplicata de voltar).
--
-- Dado, não estrutura. Em 09/12/2026 a chave de um contato da aba 'Sinais CMO - Copies', coluna Y, subiu de nome para
-- LinkedIn e a cópia diária criou a inscrição 361 para o mesmo contato da inscrição 358 (medido no MOT-451). Desde a
-- carga 54, toda cópia termina com_divergencia só pelo 'sumiu_da_aba' da 358, e o toque 1, enviado em 04/12, conta
-- duas vezes na estratégia sinais_novas_liderancas_marketing.
--
-- O que faz: marca como excluídos, pelo mecanismo do esquema (delete vira marcação pelo gatilho b_exclusao, com
-- excluido_em, excluido_por e motivo_exclusao, e a auditoria registra), o toque 1432 (o toque 1 da 358) e a
-- inscrição 358. Fica a 361, com a pessoa, os dois toques e a chave do LinkedIn. Nada é apagado de vez.
--
-- Travas (para com erro e não muda nada se o banco não estiver como medido em 17/12/2026):
--   - a 358 e a 361 estão ativas, na mesma cadência, empresa e coluna ('Sinais CMO - Copies!Y'); a 358 tem chave de
--     nome e não tem pessoa; a 361 tem chave de LinkedIn e pessoa;
--   - a 358 tem um toque só, o 1432, ativo, que é o toque 1 e bate com o toque 1 da 361 (envio, data, célula e texto);
--   - nenhuma resposta, reunião, relacionamento ou rascunho de sinal aponta para a 358 ou para o 1432.
-- Idempotente: se a 358 já está excluída com o motivo do MOT-383, não faz nada. Num banco sem a inscrição 358 (o
-- ensaio da cadeia, banco vazio), também não faz nada.

do $$
declare
  c_motivo constant text := 'duplicata da inscrição 361: a chave do contato subiu de nome para LinkedIn em 09/12/2026 (MOT-383)';
begin
  if exists (select 1 from banco_central.inscricoes where id = 358 and excluido_em is not null
              and motivo_exclusao = c_motivo) then
    raise notice 'repositorio_17: a inscrição 358 já está excluída como duplicata; nada a fazer';
    return;
  end if;
  if not exists (select 1 from banco_central.inscricoes where id = 358) then
    raise notice 'repositorio_17: banco sem a inscrição 358 (banco de ensaio); nada a fazer';
    return;
  end if;

  if not exists (
    select 1 from banco_central.inscricoes a join banco_central.inscricoes b on b.id = 361
     where a.id = 358 and a.excluido_em is null and b.excluido_em is null
       and a.fonte = 'central' and b.fonte = 'central'
       and a.cadencia_id = b.cadencia_id and a.empresa_id is not distinct from b.empresa_id
       and a.fonte_ref = 'Sinais CMO - Copies!Y' and b.fonte_ref = a.fonte_ref
       and a.chave_contato like 'nome:%' and a.pessoa_id is null
       and b.chave_contato like 'linkedin:%' and b.pessoa_id is not null) then
    raise exception 'repositorio_17: as inscrições 358 e 361 não estão como medido em 17/12/2026 (MOT-451); nada mudou';
  end if;

  if (select count(*) from banco_central.toques where inscricao_id = 358) <> 1
     or not exists (
       select 1 from banco_central.toques a
         join banco_central.toques b on b.inscricao_id = 361 and b.toque_n = a.toque_n and b.excluido_em is null
        where a.id = 1432 and a.inscricao_id = 358 and a.excluido_em is null and a.toque_n = 1
          and a.envio = b.envio and a.enviado_em = b.enviado_em and a.fonte_ref = b.fonte_ref
          and a.texto is not distinct from b.texto) then
    raise exception 'repositorio_17: o toque da inscrição 358 não é o 1432 igual ao toque 1 da 361; nada mudou';
  end if;

  if exists (select 1 from banco_central.respostas where inscricao_id = 358 or toque_id = 1432)
     or exists (select 1 from banco_central.reunioes where inscricao_id = 358 or toque_id = 1432)
     or exists (select 1 from banco_central.relacionamentos where inscricao_id = 358)
     or exists (select 1 from banco_central.sinal_rascunhos where toque_id = 1432) then
    raise exception 'repositorio_17: há registro apontando para a inscrição 358 ou o toque 1432; nada mudou';
  end if;

  perform set_config('app.usuario', 'migração repositorio_17 (MOT-383)', true);
  perform set_config('app.motivo_exclusao', c_motivo, true);
  delete from banco_central.toques where id = 1432;
  delete from banco_central.inscricoes where id = 358;
  perform set_config('app.motivo_exclusao', '', true);

  if (select count(*) from banco_central.inscricoes where id = 358 and excluido_em is not null and motivo_exclusao = c_motivo) <> 1
     or (select count(*) from banco_central.toques where id = 1432 and excluido_em is not null and motivo_exclusao = c_motivo) <> 1
     or not exists (select 1 from banco_central.inscricoes where id = 361 and excluido_em is null) then
    raise exception 'repositorio_17: a marcação não ficou como esperado; nada mudou';
  end if;
end $$;
