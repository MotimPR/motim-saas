-- LGPD: a exclusão de uma pessoa limpa também a auditoria do que foi desfeito antes (MOT-573, épico MOT-212).
-- Nome no Supabase: lgpd_2_auditoria_do_que_foi_desfeito. Vem antes de o time registrar conversa pela tela (MOT-510).
--
-- O defeito: a banco_central.restaurar, ao desfazer uma inclusão, apaga a linha de vez, e o texto fica na auditoria. A
-- banco_central.apagar_pessoa_lgpd limpava a auditoria das tabelas filhas (toques, respostas, reuniões, evidências,
-- rascunhos e conversas) pelos ids das linhas que ainda existem. Filha desfeita não existe mais, e a linha dela na
-- auditoria não tem pessoa_id: o texto ficava, e nada avisava.
--
-- O que muda, só no passo 11 (a limpeza da auditoria):
--   1. nas seis tabelas filhas, sai também a linha que aponta para uma inscrição, um sinal ou um relacionamento da pessoa;
--   2. contam como da pessoa também a inscrição, o sinal e o relacionamento desfeitos: os que saíram do banco quando eram
--      dela. O que hoje é de outra pessoa, ou era de outra na última vez em que saiu, não conta.
-- Nenhuma tabela, grant ou linha muda, e o que a função devolve tem os mesmos campos (auditoria_limpa conta mais linhas).
--
-- Fora daqui, de propósito:
--   - a parte de operação do S10 (s10_operacao_partes) desfeita. A auditoria dela tem o perfil da pessoa, e a exclusão já a
--     devolve em citacoes_para_revisar, para conferir à mão;
--   - dois caminhos em que a filha desfeita ainda sobra na auditoria, com o texto e sem aviso. Os dois pedem uma troca de
--     dono feita à mão ou por restaurar, e até 24/12/2026 nenhuma linha de produção tinha trocado:
--       a filha nasceu num pai de outra pessoa, passou para um da pessoa e foi desfeita: fica a linha da inclusão;
--       a filha foi desfeita quando o pai era da pessoa, e depois o pai passou para outra: ficam as linhas dela.
--
-- Trava: a função tem de ser a conferida em produção em 24/12/2026, e quem aplica tem de ser o dono dela. Aplicar de novo dá
-- erro. Para desfazer: aplicar a função de antes (o texto está em lgpd_1, saas_chat_1 e saas_chat_2, nessa ordem).
-- Ensaio e mutantes: banco_central/testes/lgpd/ensaio_2.py.

do $migracao$
declare
  c_funcao constant regprocedure := 'banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure;
  d text := pg_get_functiondef(c_funcao);
  c_de constant text := $v$  delete from auditoria a
   where (a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]))
$v$;
  c_para constant text := $n$  --     O que foi desfeito com a restaurar não está mais na tabela (MOT-573): as inscrições, os sinais e os
  --     relacionamentos que eram dela na última vez em que saíram do banco entram aqui, e as filhas saem pelo id deles.
  v_ins := v_ins || array(select (a.chave ->> 'id')::bigint from auditoria a
    where a.tabela = 'inscricoes' and a.operacao = 'DELETE'
      and (a.antes ->> 'pessoa_id' = any(v_ids::text[])
           or (a.antes ->> 'pessoa_id' is null and chave_lapide(a.antes ->> 'chave_contato') = any(v_lap)))
      and not exists (select 1 from inscricoes x where x.id = (a.chave ->> 'id')::bigint)
      and not exists (select 1 from auditoria u where u.tabela = a.tabela and u.chave = a.chave and u.operacao = 'DELETE' and u.id > a.id));
  v_sin := v_sin || array(select (a.chave ->> 'id')::bigint from auditoria a
    where a.tabela = 'sinais' and a.operacao = 'DELETE' and a.antes ->> 'pessoa_id' = any(v_ids::text[])
      and not exists (select 1 from sinais x where x.id = (a.chave ->> 'id')::bigint)
      and not exists (select 1 from auditoria u where u.tabela = a.tabela and u.chave = a.chave and u.operacao = 'DELETE' and u.id > a.id));
  v_rel := v_rel || array(select (a.chave ->> 'id')::bigint from auditoria a
    where a.tabela = 'relacionamentos' and a.operacao = 'DELETE' and a.antes ->> 'pessoa_id' = any(v_ids::text[])
      and not exists (select 1 from relacionamentos x where x.id = (a.chave ->> 'id')::bigint)
      and not exists (select 1 from auditoria u where u.tabela = a.tabela and u.chave = a.chave and u.operacao = 'DELETE' and u.id > a.id));
  delete from auditoria a
   where (a.tabela = 'pessoas' and a.chave ->> 'id' = any(v_ids::text[]))
      or (a.tabela in ('toques', 'respostas', 'reunioes')
          and (a.antes ->> 'inscricao_id' = any(v_ins::text[]) or a.depois ->> 'inscricao_id' = any(v_ins::text[])))
      or (a.tabela in ('sinal_evidencias', 'sinal_rascunhos')
          and (a.antes ->> 'sinal_id' = any(v_sin::text[]) or a.depois ->> 'sinal_id' = any(v_sin::text[])))
      or (a.tabela = 'relacionamento_interacoes'
          and (a.antes ->> 'relacionamento_id' = any(v_rel::text[]) or a.depois ->> 'relacionamento_id' = any(v_rel::text[])))
$n$;
begin
  if md5(d) <> 'd2c04ef496cd081b71da2a62d7290a72' then
    raise exception 'lgpd_2: já aplicada, ou a apagar_pessoa_lgpd não é a versão conferida; releia antes de mudar';
  end if;
  if (select pg_get_userbyid(proowner) from pg_catalog.pg_proc where oid = c_funcao) <> current_user then
    raise exception 'lgpd_2: aplique como o dono da apagar_pessoa_lgpd, não como %', current_user;
  end if;
  if (length(d) - length(replace(d, c_de, ''))) <> length(c_de) then
    raise exception 'lgpd_2: o trecho da limpeza da auditoria não aparece uma vez só';
  end if;
  execute replace(d, c_de, c_para);
end $migracao$;
