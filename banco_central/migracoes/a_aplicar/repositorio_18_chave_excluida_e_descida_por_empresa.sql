-- Migração repositorio_18_chave_excluida_e_descida_por_empresa (MOT-471). A aplicar depois da revisão e do OK do Felipe,
-- e só depois da repositorio_16 (MOT-383), que ela pressupõe.
--
-- Saiu das ressalvas do veredito da PR 117 (MOT-383). Três mudanças na banco_central.carga_central_diaria, todas no
-- bloco dos contatos:
--   1. Contato de inscrição excluída. O índice inscricoes_unica (cadencia_id, chave_contato) vale também para inscrição
--      excluída, e o insert da inscrição nova não tem on conflict: se a chave de uma inscrição excluída voltava à aba, a
--      carga inteira abortava. Agora, antes do insert, a carga procura uma inscrição excluída do mesmo contato nesta
--      cadência: com a mesma chave, ou, na mesma coluna da aba (fonte_ref), com a outra forma da chave (a chave de nome
--      da linha, quando a linha tem perfil; uma chave de LinkedIn cuja pessoa tem o nome da linha, quando não tem). Achou:
--      registra a divergência 'contato_de_inscricao_excluida' (com o ref e o id da excluída) e pula o contato. O índice
--      não muda: um índice parcial deixaria a carga recriar em silêncio o contato excluído (no caso da inscrição 358, a
--      duplicata que a repositorio_17 tirou voltaria, e o toque contaria duas vezes de novo).
--   2. Descida (o perfil saiu da linha). A candidata precisa ter também a empresa da linha, comparada pelo nome
--      normalizado como na empresa_da_aba (sem chamá-la, para não criar empresa): vale se um nome é igual ao outro ou
--      contém o outro (sufixo, nome curto). Linha sem empresa casa com inscrição sem empresa ou com a empresa da pessoa
--      (é o que a empresa_da_aba grava nesse caso). E, na subida e na descida, não é candidata a inscrição cuja chave é a
--      de outra coluna da mesma aba e da mesma cadência: com fonte_ref velho, a busca podia achar a inscrição de um
--      homônimo que mudou de coluna.
--   3. Descida em cadência fechada. Não gera mais 'chave_mudou_em_cadencia_fechada' (saía todo dia): a descida não muda
--      nada no banco, a inscrição continua valendo e conta como vista, como em cadência aberta. A subida em cadência
--      fechada continua com a divergência, porque ela teria de trocar a chave.
--
-- Idempotente: se a função já tem o trecho do MOT-471, não faz nada. Sem o trecho do MOT-383 (repositorio_16), para com
-- erro. Se um trecho que ela troca não estiver lá exatamente uma vez, para com erro e não muda nada.
-- Ensaio: banco_central/testes/copia_diaria/2_excluida_e_descida.sql (num Postgres descartável, com a cadeia inteira).

create or replace function pg_temp.trocar_trecho(p_funcao regprocedure, p_trocas text[][])
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); i int; n int;
begin
  for i in 1 .. array_length(p_trocas, 1) loop
    n := (length(d) - length(replace(d, p_trocas[i][1], ''))) / length(p_trocas[i][1]);
    if n <> 1 then
      raise exception 'repositorio_18: trecho % de % aparece % vez(es), esperado 1', i, p_funcao, n;
    end if;
    d := replace(d, p_trocas[i][1], p_trocas[i][2]);
  end loop;
  execute d;
end $$;

do $$
begin
  if to_regprocedure('banco_central.carga_central_diaria(jsonb,text,integer)') is null then
    raise exception 'repositorio_18: falta a cópia diária da Central (repositorio_6)';
  end if;
  if position('MOT-471' in pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure)) > 0 then
    raise notice 'repositorio_18: a carga_central_diaria já tem o trecho do MOT-471; nada a fazer';
    return;
  end if;
  if position('MOT-383' in pg_get_functiondef('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure)) = 0 then
    raise exception 'repositorio_18: falta o trecho do MOT-383 na carga_central_diaria (aplique a repositorio_16 antes)';
  end if;
  perform pg_temp.trocar_trecho('banco_central.carga_central_diaria(jsonb,text,integer)'::regprocedure, array[
  -- 1. a variável da inscrição excluída do mesmo contato
  [$v$  v_achou boolean; v_ant bigint; v_ant_n int;   -- MOT-383: inscrição do mesmo contato com a outra chave
$v$,
   $n$  v_achou boolean; v_ant bigint; v_ant_n int;   -- MOT-383: inscrição do mesmo contato com a outra chave
  v_exc bigint;   -- MOT-471: inscrição excluída do mesmo contato
$n$],
  -- 2. a chave de outra coluna da mesma aba e cadência não é candidata
  [$v$           and not ((ix.cadencia_id::text || '|' || ix.chave_contato) = any (chaves_vistas))
           and ((i->>'slug' is not null and ix.pessoa_id is null
$v$,
   $n$           and not ((ix.cadencia_id::text || '|' || ix.chave_contato) = any (chaves_vistas))
           -- MOT-471: a chave de outra coluna da mesma aba e cadência não é candidata (homônimo com fonte_ref velho)
           and not exists (select 1 from jsonb_array_elements(a->'inscricoes') i2
                            where i2->>'cadencia' = i->>'cadencia' and i2->>'ref' is distinct from i->>'ref'
                              and ix.chave_contato = case when i2->>'slug' is not null then 'linkedin:' || slug_pct(i2->>'slug')
                                    else 'nome:' || lower(i2->>'nome') || '|' || lower(coalesce(i2->>'empresa', '')) end)
           and ((i->>'slug' is not null and ix.pessoa_id is null
$n$],
  -- 2. na descida, a mesma empresa
  [$v$                 and exists (select 1 from pessoas pz where pz.id = ix.pessoa_id and lower(pz.nome) = lower(i->>'nome'))));
$v$,
   $n$                 and exists (select 1 from pessoas pz where pz.id = ix.pessoa_id and lower(pz.nome) = lower(i->>'nome')
                   -- MOT-471: e a mesma empresa (nome normalizado como na empresa_da_aba; igual, ou um contém o outro).
                   -- Linha sem empresa: inscrição sem empresa ou com a empresa da pessoa (o que a empresa_da_aba grava).
                   and case when btrim(coalesce(i->>'empresa', '')) = '' then ix.empresa_id is null or ix.empresa_id = pz.empresa_id
                       else exists (select 1 from empresas ez
                         cross join lateral (select regexp_replace(translate(lower(ez.nome), 'áàâãäéèêëíìîïóòôõöúùûüçñ’''', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9]+', '', 'g') en,
                                                    regexp_replace(translate(lower(i->>'empresa'), 'áàâãäéèêëíìîïóòôõöúùûüçñ’''', 'aaaaaeeeeiiiiooooouuuucn'), '[^a-z0-9]+', '', 'g') ea) w
                         where ez.id = ix.empresa_id and w.en <> '' and w.ea <> ''
                           and (position(w.ea in w.en) > 0 or position(w.en in w.ea) > 0)) end)));
$n$],
  -- 3. a descida em cadência fechada não diverge (só a subida, que trocaria a chave)
  [$v$          if v_cad_fechada then
            chaves_vistas := chaves_vistas || (v_cad::text || '|' || vi.chave_contato);
            div := div || jsonb_build_object('tipo', 'chave_mudou_em_cadencia_fechada', 'ref', i->>'ref'); continue;
$v$,
   $n$          if v_cad_fechada and i->>'slug' is not null then   -- MOT-471: só a subida; a descida não escreve nada
            chaves_vistas := chaves_vistas || (v_cad::text || '|' || vi.chave_contato);
            div := div || jsonb_build_object('tipo', 'chave_mudou_em_cadencia_fechada', 'ref', i->>'ref'); continue;
$n$],
  -- 1. chave de inscrição excluída: divergência em vez do insert
  [$v$        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'contato_novo_em_cadencia_fechada', 'ref', i->>'ref'); continue; end if;
$v$,
   $n$        if v_cad_fechada then div := div || jsonb_build_object('tipo', 'contato_novo_em_cadencia_fechada', 'ref', i->>'ref'); continue; end if;
        -- MOT-471: o contato é de uma inscrição excluída nesta cadência, com a mesma chave ou, na mesma coluna da aba, com
        -- a outra forma da chave. Não recria (com a mesma chave, o insert bateria na inscricoes_unica e a carga inteira
        -- abortaria; com a outra, o contato excluído voltaria em silêncio): fica a divergência, até alguém decidir.
        select ie.id into v_exc from inscricoes ie
         where ie.cadencia_id = v_cad and ie.excluido_em is not null
           and (ie.chave_contato = v_chave
             or (ie.fonte = 'central' and ie.fonte_ref = i->>'ref'
                 and ((i->>'slug' is not null
                       and ie.chave_contato = 'nome:' || lower(i->>'nome') || '|' || lower(coalesce(i->>'empresa', '')))
                   or (i->>'slug' is null and ie.chave_contato like 'linkedin:%'
                       and exists (select 1 from pessoas pz where pz.id = ie.pessoa_id and lower(pz.nome) = lower(i->>'nome'))))))
         order by (ie.chave_contato = v_chave) desc, ie.id limit 1;
        if v_exc is not null then
          div := div || jsonb_build_object('tipo', 'contato_de_inscricao_excluida', 'ref', i->>'ref', 'inscricao_id', v_exc); continue;
        end if;
$n$]]);
end $$;

revoke all on function banco_central.carga_central_diaria(jsonb, text, integer) from public, anon, authenticated, service_role;
