-- Migração repositorio_16_chave_sobe_de_nome_para_linkedin (MOT-383). A aplicar depois da revisão e do OK do growth.
--
-- A cópia diária da Central casa o contato da aba com a inscrição pela chave do contato: 'linkedin:<perfil>' quando a
-- coluna LinkedIn tem o perfil, senão 'nome:<nome>|<empresa>'. Quando o perfil é preenchido depois do primeiro toque, a
-- chave sobe de nome para LinkedIn, a cópia não acha a inscrição e cria outra para o mesmo contato. A antiga passa a
-- "sumir da aba" todo dia e o toque já enviado conta duas vezes (medido no MOT-451: inscrições 358 e 361 de
-- 'Sinais CMO - Copies!Y', desde a carga 54, de 09/12/2026).
--
-- O que muda na banco_central.carga_central_diaria, só no bloco dos contatos: quando a chave do contato não acha
-- inscrição, a cópia procura, na mesma cadência e na mesma coluna da aba (fonte_ref igual ao 'aba!coluna' da linha),
-- uma inscrição ativa da Central que ainda não foi vista nesta aba e que seja o mesmo contato com a outra chave:
--   - subiu (a linha tem perfil): a inscrição tem a chave de nome desta linha (mesmo nome e empresa) e não tem pessoa.
--     Ela passa a ter a chave do LinkedIn e a pessoa (achada pela chave ou criada, como na inscrição nova); empresa,
--     toques e respostas ficam onde estão. Se já existe outra inscrição com a chave do LinkedIn nesta cadência, mesmo
--     excluída, nada é juntado (a inscricoes_unica não deixaria);
--   - desceu (o perfil saiu da linha): a inscrição tem chave de LinkedIn e a pessoa dela tem o mesmo nome da linha. Ela
--     continua valendo com a chave que tem (a pessoa não se perde).
-- Só reaproveita com exatamente uma candidata; com zero ou mais de uma, segue como antes (inscrição nova). Em cadência
-- fechada não muda nada: a coluna conta como vista e entra a divergência 'chave_mudou_em_cadencia_fechada'.
-- O resumo da carga conta as subidas em 'inscricoes_rechaveadas' (a descida não muda nada no banco e não conta).
--
-- Por que fonte_ref: a coluna da aba é a do contato. Duas pessoas de mesmo nome em colunas diferentes nunca se juntam;
-- na mesma coluna, só se também tiverem a mesma empresa (subida) ou o mesmo nome da pessoa (descida).
--
-- Idempotente: se a função já tem o trecho do MOT-383, não faz nada. Se o trecho que ela troca não estiver lá
-- exatamente uma vez, para com erro e não muda nada.
-- Ensaio: banco_central/testes/copia_diaria/1_chave_nome_linkedin.sql (num Postgres descartável, com a cadeia inteira).
-- O dado que ficou duplicado (inscrição 358) sai pela repositorio_17_inscricao_358_duplicada.

create function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_16: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

do $$
begin
  if to_regprocedure('banco_central.carga_central_diaria(jsonb,text,integer)') is null then
    raise exception 'repositorio_16: falta a cópia diária da Central (repositorio_6)';
  end if;
  if position('MOT-383' in pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure)) > 0 then
    raise notice 'repositorio_16: a carga_central_diaria já tem o trecho do MOT-383; nada a fazer';
    return;
  end if;
  perform pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure, array[
  [$v$  v_chave text; v_tipo text; v_int text;
$v$,
   $n$  v_chave text; v_tipo text; v_int text;
  v_achou boolean; v_ant bigint; v_ant_n int;   -- MOT-383: inscrição do mesmo contato com a outra chave
$n$],
  [$v$      select * into vi from inscricoes where cadencia_id = v_cad and chave_contato = v_chave and excluido_em is null;
      if not found then
$v$,
   $n$      select * into vi from inscricoes where cadencia_id = v_cad and chave_contato = v_chave and excluido_em is null;
      v_achou := found;
      -- MOT-383: a chave do contato mudou entre nome e LinkedIn na mesma coluna da aba (mesmo fonte_ref).
      -- Subiu (a linha tem perfil): a inscrição de chave de nome desta linha, sem pessoa, ganha a chave do LinkedIn.
      -- Desceu (a linha não tem perfil): a inscrição de chave do LinkedIn cuja pessoa tem o nome da linha continua.
      -- Só com exatamente uma candidata; senão, segue como antes.
      if not v_achou then
        select count(*), min(ix.id) into v_ant_n, v_ant from inscricoes ix
         where ix.cadencia_id = v_cad and ix.excluido_em is null and ix.fonte = 'central' and ix.fonte_ref = i->>'ref'
           and not ((ix.cadencia_id::text || '|' || ix.chave_contato) = any (chaves_vistas))
           and ((i->>'slug' is not null and ix.pessoa_id is null
                 and ix.chave_contato = 'nome:' || lower(i->>'nome') || '|' || lower(coalesce(i->>'empresa', ''))
                 and not exists (select 1 from inscricoes iy where iy.cadencia_id = v_cad and iy.chave_contato = v_chave))
             or (i->>'slug' is null and ix.chave_contato like 'linkedin:%'
                 and exists (select 1 from pessoas pz where pz.id = ix.pessoa_id and lower(pz.nome) = lower(i->>'nome'))));
        if v_ant_n = 1 then
          select * into vi from inscricoes where id = v_ant;
          if v_cad_fechada then
            chaves_vistas := chaves_vistas || (v_cad::text || '|' || vi.chave_contato);
            div := div || jsonb_build_object('tipo', 'chave_mudou_em_cadencia_fechada', 'ref', i->>'ref'); continue;
          end if;
          if i->>'slug' is not null then
            v_pes := null; v_pes_emp := null;
            select id, empresa_id into v_pes, v_pes_emp from pessoas where chave = v_chave;
            if v_pes is null then
              v_emp := empresa_da_aba(i->>'empresa', null);
              insert into pessoas (chave, nome, cargo, empresa_id, linkedin_url, fontes)
              values (v_chave, i->>'nome', i->>'cargo', v_emp, i->>'linkedin_url', array['central'])
              returning id into v_pes;
              n := jsonb_set(n, '{pessoas_criadas}', to_jsonb(coalesce((n->>'pessoas_criadas')::int, 0) + 1));
            end if;
            update inscricoes set chave_contato = v_chave, pessoa_id = v_pes, carga_id = v_carga
             where id = vi.id returning * into vi;
            n := jsonb_set(n, '{inscricoes_rechaveadas}', to_jsonb(coalesce((n->>'inscricoes_rechaveadas')::int, 0) + 1));
          else
            chaves_vistas := chaves_vistas || (v_cad::text || '|' || vi.chave_contato);
          end if;
          v_achou := true;
        end if;
      end if;
      if not v_achou then
$n$]]);
end $$;

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
