-- Migração do S10: correções na função de carga (nome no Supabase: s10_carga_correcoes).
--
-- Vem depois das duas migrações do S10 já aplicadas (s10_captura, versão
-- 20261125024852, e s10_papel_captura, versão 20261125024907). Só troca o corpo
-- da função banco_central.s10_carga, com "create or replace": o dono e os
-- privilégios ficam como estão, e nenhuma tabela, visão ou índice muda. É a
-- condição para ligar a gravação do coletor.
--
-- O que muda na função:
--   1. Chave do lote que acha uma operação viva de outro tipo dito, a mais de
--      10 dias: é outra operação, como já valia na busca por família, empresa e
--      data e para a operação excluída. Antes, a série B caía na série A quando
--      a matéria da série A já tinha saído da janela de leitura do coletor.
--      Só separa quando nenhuma matéria do lote, para essa operação, já está
--      ligada à operação viva: se alguma está, o lote é a mesma operação vista
--      de novo, com a janela de leitura mais curta, e separar criaria uma
--      operação duplicada, sem matéria.
--      A separação vale também para a operação com revisão feita ou reaberta:
--      a operação revista fica intacta, e a outra nasce ao lado.
--   2. Matéria que caiu numa operação excluída depois de ela ser apagada passa
--      para a operação viva quando o lote a manda para lá. Antes ficava presa à
--      excluída, e a operação real aparecia na fila sem nenhuma matéria. A
--      matéria que já era da operação quando ela foi apagada não migra.
--   3. Operação sem tipo só pede revisão quando o tipo chega de matéria mais de
--      10 dias depois, não antes. É a mesma regra do coletor. Efeito: a
--      operação sem tipo, que estava pendente, passa a "nao_precisa" quando o
--      tipo vem de uma matéria mais antiga.
--   4. Nome de parte que fica vazio depois de tirar espaço, espaço especial e
--      caractere de largura zero é ignorado.
--
-- Limites conhecidos, que ficam para depois:
--   - A regra do item 2 compara a hora em que a matéria entrou no banco com a
--     hora da exclusão. Por isso não migra: a matéria real que o coletor juntou
--     com a do falso positivo antes de a operação ser apagada; a matéria que
--     entrou sem operação antes da exclusão e só depois foi ligada à excluída;
--     e a matéria que entrou na mesma transação da exclusão, em que as duas
--     horas são iguais.
--   - A guarda do item 1 percorre as matérias do lote uma vez por operação que
--     cai nesse caso. Com o tamanho de lote de hoje, o custo é aceitável.
--
-- O que não muda, por decisão do growth em 25/11/2026: no M&A, uma segunda
-- aquisição da mesma empresa por outra compradora, a mais de 10 dias, continua
-- entrando na primeira operação, com o motivo "compradora nova: <chave>" e
-- revisão pendente ou reaberta. A leitura do nome da empresa ainda erra muito,
-- e separar pela compradora poderia partir a mesma aquisição em duas. Rever
-- depois da leitura do nome por IA (MOT-289).
--
-- Migração aplicada não se edita.

create or replace function banco_central.s10_carga(p jsonb) returns jsonb
    language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
    v_lote text := p->>'lote';
    v_por constant text := 'coletor_s10';
    v_carga bigint;
    v_mapa jsonb := '{}'::jsonb;
    o jsonb; q jsonb; m jsonb;
    v_op bigint; v_emp bigint; v_cand bigint; v_n int; v_casamento text;
    v_data date; v_sub text; v_orig text; v_conf text; v_brl numeric;
    e record;
    n_sub text; n_orig text; n_inf text; n_conf text; n_rev text; n_motivo text; v_diverge boolean;
    v_lote_motivo text; v_motivos text[]; v_m text; v_reabre boolean; v_revista boolean;
    v_chave text; v_pchave text; v_tem_chave boolean;
    n_op int := 0; n_op_novas int := 0; n_op_excluidas int := 0; n_partes int := 0; n_mat int := 0; n_mat_novas int := 0;
    v_resumo jsonb;
begin
    if v_lote is null or v_lote = '' then
        raise exception 's10_carga: lote obrigatório';
    end if;
    perform set_config('app.usuario', v_por, true);
    perform set_config('app.origem', 's10_captura', true);
    insert into cargas (tipo, observacao) values ('motor_sinais', 's10_captura: ' || v_lote) returning id into v_carga;
    perform set_config('app.carga_id', v_carga::text, true);

    for o in select * from jsonb_array_elements(coalesce(p->'operacoes', '[]'::jsonb)) loop
        if nullif(o->>'empresa_chave', '') is null then
            raise exception 's10_carga: operação % sem empresa_chave', o->>'chave';
        end if;
        v_data := (o->>'data_primeira_materia')::date;
        v_sub := nullif(o->>'subtipo', '');
        v_orig := o->>'classificacao_origem';
        v_conf := o->>'confianca';
        v_brl := nullif(o->>'valor_brl', '')::numeric;
        -- o coletor já pode trazer um motivo de revisão, de quando juntou as matérias
        v_lote_motivo := nullif(o->>'revisao_motivo', '');

        select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
               x.valor_brl, x.excluido_em, x.data_primeira_materia
          into e from s10_operacoes x where x.chave = o->>'chave';
        v_chave := o->>'chave';
        if found and (e.excluido_em is not null
                      or (e.classificacao_origem = 'dito'
                          and not exists (select 1 from jsonb_array_elements(coalesce(p->'materias', '[]'::jsonb)) mm
                                            join s10_materias sm on sm.url_chave = mm->>'url_chave'
                                           where mm->>'operacao_chave' = o->>'chave' and sm.operacao_id = e.id)))
           and v_orig = 'dito' and e.subtipo is distinct from v_sub and abs(e.data_primeira_materia - v_data) > 10 then
            -- A chave achou uma operação, mas o lote diz outro tipo a mais de 10 dias: é outra operação.
            -- É a mesma regra do passo seguinte: vale para a operação viva quando as duas dizem o tipo,
            -- e para a excluída seja qual for a origem do tipo dela. A operação nova ganha uma chave
            -- própria, e a busca recomeça por essa chave e depois por família, empresa e data.
            -- Da operação viva só separa quando nenhuma matéria deste lote, para esta operação, já está
            -- ligada a ela. Se alguma está, é a mesma operação lida de novo com a janela mais curta
            -- (as matérias antigas saíram, e a data e o tipo do lote mudaram): separar criaria uma
            -- operação duplicada, sem matéria. O lote segue para a operação de sempre.
            v_chave := v_chave || '|' || coalesce(v_sub, 'sem_tipo') || '|' || to_char(v_data, 'YYYYMMDD');
            select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
                   x.valor_brl, x.excluido_em, x.data_primeira_materia
              into e from s10_operacoes x where x.chave = v_chave;
        end if;
        if not found then
            -- Também entre as excluídas: o falso positivo apagado não volta com a chave do mês seguinte.
            -- É outra operação quando as duas dizem o tipo, os tipos são diferentes e as datas estão a mais
            -- de 10 dias. Para a excluída basta o lote dizer um tipo diferente do dela, seja qual for a
            -- origem do tipo dela, para ela não engolir uma operação real. A viva vem sempre antes.
            select x.id, x.subtipo, x.classificacao_origem, x.inferido_por, x.confianca, x.revisao, x.revisao_motivo,
                   x.valor_brl, x.excluido_em, x.data_primeira_materia
              into e from s10_operacoes x
             where x.familia = o->>'familia' and x.empresa_chave = o->>'empresa_chave'
               and abs(x.data_primeira_materia - v_data) <= 45
               and not ((x.excluido_em is not null or x.classificacao_origem = 'dito') and v_orig = 'dito'
                        and x.subtipo is distinct from v_sub and abs(x.data_primeira_materia - v_data) > 10)
             order by (x.excluido_em is not null), abs(x.data_primeira_materia - v_data), x.id
             limit 1;
        end if;
        v_op := e.id;
        n_op := n_op + 1;

        if v_op is null then
            insert into s10_operacoes (chave, familia, empresa_chave, subtipo, classificacao_origem, inferido_por, confianca,
                tipo_dito, data_primeira_materia, data_fato, valor, moeda, valor_brl, investidores, investidor_lider, extensao,
                parceria_anunciada, encerramento_oferta, regra_versao, revisao, revisao_motivo, carga_id)
            values (v_chave, o->>'familia', o->>'empresa_chave', v_sub, v_orig, nullif(o->>'inferido_por', ''), v_conf,
                nullif(o->>'tipo_dito', ''), v_data, nullif(o->>'data_fato', '')::date,
                nullif(o->>'valor', '')::numeric, nullif(o->>'moeda', ''), v_brl,
                case when jsonb_typeof(o->'investidores') = 'array' then array(select jsonb_array_elements_text(o->'investidores')) end,
                nullif(o->>'investidor_lider', ''), coalesce((o->>'extensao')::boolean, false),
                (o->>'parceria_anunciada')::boolean, nullif(o->>'encerramento_oferta', '')::date, o->>'regra_versao',
                case when v_conf = 'baixa' or v_sub is null or v_lote_motivo is not null then 'pendente' else 'nao_precisa' end,
                v_lote_motivo, v_carga)
            returning id into v_op;
            n_op_novas := n_op_novas + 1;
        elsif e.excluido_em is not null then
            n_op_excluidas := n_op_excluidas + 1;
        else
            v_diverge := v_brl is not null and e.valor_brl is not null
                         and abs(v_brl - e.valor_brl) > 0.15 * greatest(v_brl, e.valor_brl);
            n_sub := e.subtipo; n_orig := e.classificacao_origem; n_inf := e.inferido_por; n_conf := e.confianca;
            n_motivo := e.revisao_motivo;
            v_revista := e.revisao in ('feita', 'reaberta');
            v_reabre := false;
            v_motivos := array[v_lote_motivo];
            if v_revista then
                -- uma pessoa já reviu: a carga não troca o tipo, a origem nem a confiança, só aponta a contradição
                if v_orig = 'dito' and v_sub is not null and e.subtipo is distinct from v_sub then
                    v_motivos := v_motivos || format('matéria diz %s, a operação está como %s', v_sub, coalesce(e.subtipo, 'sem tipo'));
                end if;
            else
                if v_sub is not null and (e.subtipo is null or (e.classificacao_origem <> 'dito' and v_orig = 'dito')) then
                    if abs(e.data_primeira_materia - v_data) > 10 then
                        -- o tipo entra, mas de matéria distante: uma pessoa confere se é a mesma operação
                        if e.subtipo is null then
                            -- só quando o tipo chega depois: matéria de acompanhamento sem tipo, semanas
                            -- depois de uma matéria com tipo, é comum e não pede revisão
                            if v_data - e.data_primeira_materia > 10 then
                                v_motivos := v_motivos || 'operação sem tipo recebeu o tipo de matéria a mais de 10 dias'::text;
                            end if;
                        elsif e.subtipo <> v_sub then
                            v_motivos := v_motivos || 'tipo inferido diferente do tipo dito'::text;
                        end if;
                    end if;
                    -- dado melhor: preenche o que estava vazio, e o tipo dito vence o inferido
                    n_sub := v_sub; n_orig := v_orig; n_inf := nullif(o->>'inferido_por', ''); n_conf := v_conf;
                elsif e.classificacao_origem = 'dito' and v_orig = 'dito' and e.subtipo is distinct from v_sub then
                    n_conf := 'baixa';
                    v_motivos := v_motivos || format('matéria diz %s, a operação está como %s', coalesce(v_sub, 'sem tipo'), coalesce(e.subtipo, 'sem tipo'));
                elsif e.subtipo is not null and v_sub is not null and e.subtipo <> v_sub
                      and abs(e.data_primeira_materia - v_data) > 10 then
                    -- sobram o dito com o inferido e os dois inferidos: o tipo da operação fica, e ela pede revisão
                    v_motivos := v_motivos || (case when e.classificacao_origem = 'dito' or v_orig = 'dito'
                                                    then 'tipo inferido diferente do tipo dito'
                                                    else 'tipos inferidos diferentes' end)::text;
                end if;
                if n_conf = 'alta' and v_diverge then
                    n_conf := 'media';
                end if;
            end if;
            -- só motivo que ainda não está escrito conta como contradição nova
            foreach v_m in array v_motivos loop
                if v_m is not null and not (v_m = any(string_to_array(coalesce(n_motivo, ''), '; '))) then
                    n_motivo := concat_ws('; ', n_motivo, v_m);
                    v_reabre := true;
                end if;
            end loop;
            n_rev := case when v_revista and v_reabre then 'reaberta'
                          when v_revista then e.revisao
                          when n_sub is null or n_conf = 'baixa' or n_motivo is not null then 'pendente'
                          else 'nao_precisa' end;
            update s10_operacoes set
                subtipo = n_sub, classificacao_origem = n_orig, inferido_por = n_inf, confianca = n_conf,
                revisao = n_rev, revisao_motivo = n_motivo,
                tipo_dito = coalesce(tipo_dito, nullif(o->>'tipo_dito', '')),
                -- a data só anda para trás: vale a primeira matéria
                data_primeira_materia = least(data_primeira_materia, v_data),
                data_fato = coalesce(data_fato, nullif(o->>'data_fato', '')::date),
                valor = coalesce(valor, nullif(o->>'valor', '')::numeric),
                moeda = coalesce(moeda, nullif(o->>'moeda', '')),
                valor_brl = coalesce(valor_brl, v_brl),
                valor_divergente = valor_divergente or v_diverge,
                investidor_lider = coalesce(investidor_lider, nullif(o->>'investidor_lider', '')),
                extensao = extensao or coalesce((o->>'extensao')::boolean, false),
                encerramento_oferta = coalesce(encerramento_oferta, nullif(o->>'encerramento_oferta', '')::date)
             where id = v_op
               -- só grava quando algum campo muda
               and (subtipo, classificacao_origem, inferido_por, confianca, revisao, revisao_motivo, tipo_dito,
                    data_primeira_materia, data_fato, valor, moeda, valor_brl, valor_divergente, investidor_lider,
                    extensao, encerramento_oferta)
                   is distinct from
                   (n_sub, n_orig, n_inf, n_conf, n_rev, n_motivo, coalesce(tipo_dito, nullif(o->>'tipo_dito', '')),
                    least(data_primeira_materia, v_data), coalesce(data_fato, nullif(o->>'data_fato', '')::date),
                    coalesce(valor, nullif(o->>'valor', '')::numeric), coalesce(moeda, nullif(o->>'moeda', '')),
                    coalesce(valor_brl, v_brl), valor_divergente or v_diverge,
                    coalesce(investidor_lider, nullif(o->>'investidor_lider', '')),
                    extensao or coalesce((o->>'extensao')::boolean, false),
                    coalesce(encerramento_oferta, nullif(o->>'encerramento_oferta', '')::date));
        end if;
        v_mapa := v_mapa || jsonb_build_object(o->>'chave', v_op);
        continue when e.excluido_em is not null;

        for q in select * from jsonb_array_elements(coalesce(o->'partes', '[]'::jsonb)) loop
            v_emp := null; v_cand := null; v_casamento := 'sem_par';
            -- nome que não vira chave (alfabeto não latino): a chave da parte é o nome em minúsculas
            v_pchave := nullif(s10_nome_chave(q->>'nome'), '');
            v_tem_chave := v_pchave is not null;
            if not v_tem_chave then
                -- sem espaço, espaço especial (NBSP, U+2028, U+3000 e outros) nem caractere de largura zero
                v_pchave := lower(regexp_replace(coalesce(q->>'nome', ''),
                    '[[:space:]\u0085\u00A0\u1680\u180E\u2000-\u200F\u2028-\u202F\u205F-\u2064\u3000\uFEFF]', '', 'g'));
            end if;
            continue when v_pchave = '';
            if nullif(q->>'dominio', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(dominio) = lower(q->>'dominio');
                if v_n = 1 then v_casamento := 'dominio'; else v_emp := null; end if;
            end if;
            if v_emp is null and nullif(q->>'linkedin_url', '') is not null then
                select min(id), count(*) into v_emp, v_n from empresas where lower(linkedin_url) = lower(q->>'linkedin_url');
                if v_n = 1 then v_casamento := 'linkedin'; else v_emp := null; end if;
            end if;
            if v_emp is null and v_tem_chave then
                select min(id), count(*) into v_cand, v_n from empresas where s10_nome_chave(nome) = v_pchave;
                if v_n >= 1 then v_casamento := 'nome_a_revisar'; end if;
                if v_n <> 1 then v_cand := null; end if;
            end if;
            -- Compradora que a operação ainda não tinha, numa operação que já tem outra: pede revisão, e a
            -- revisão já feita por pessoa volta como reaberta. Cada compradora nova tem o seu motivo, e
            -- só conta uma vez, quando a parte entra.
            if q->>'papel' = 'compradora'
               and not exists (select 1 from s10_operacao_partes x
                                where x.operacao_id = v_op and x.papel = 'compradora' and x.nome_chave = v_pchave)
               and exists (select 1 from s10_operacao_partes x
                            where x.operacao_id = v_op and x.papel = 'compradora' and x.excluido_em is null
                              and x.nome_chave <> v_pchave) then
                update s10_operacoes set
                    revisao = case when revisao in ('feita', 'reaberta') then 'reaberta' else 'pendente' end,
                    revisao_motivo = concat_ws('; ', revisao_motivo, 'compradora nova: ' || v_pchave)
                 where id = v_op;
            end if;
            insert into s10_operacao_partes (operacao_id, papel, nome, nome_chave, dominio, linkedin_url, cnpj,
                empresa_id, empresa_candidata_id, casamento, carga_id)
            values (v_op, q->>'papel', q->>'nome', v_pchave, nullif(lower(q->>'dominio'), ''),
                nullif(q->>'linkedin_url', ''), nullif(q->>'cnpj', ''), v_emp, v_cand, v_casamento, v_carga)
            on conflict (operacao_id, papel, nome_chave) do update set
                dominio = coalesce(s10_operacao_partes.dominio, excluded.dominio),
                linkedin_url = coalesce(s10_operacao_partes.linkedin_url, excluded.linkedin_url),
                cnpj = coalesce(s10_operacao_partes.cnpj, excluded.cnpj),
                -- casamento decidido por pessoa (confirmado ou recusado) nunca é trocado pela carga
                empresa_id = case when s10_operacao_partes.casamento in ('confirmado', 'recusado') then s10_operacao_partes.empresa_id
                                  else coalesce(s10_operacao_partes.empresa_id, excluded.empresa_id) end,
                casamento = case when s10_operacao_partes.casamento in ('confirmado', 'recusado', 'dominio', 'linkedin', 'cnpj') then s10_operacao_partes.casamento
                                 else excluded.casamento end
            -- só grava quando a carga traz algo que a parte ainda não tem
            where (s10_operacao_partes.dominio is null and excluded.dominio is not null)
               or (s10_operacao_partes.linkedin_url is null and excluded.linkedin_url is not null)
               or (s10_operacao_partes.cnpj is null and excluded.cnpj is not null)
               or (s10_operacao_partes.casamento not in ('confirmado', 'recusado')
                   and s10_operacao_partes.empresa_id is null and excluded.empresa_id is not null)
               or (s10_operacao_partes.casamento not in ('confirmado', 'recusado', 'dominio', 'linkedin', 'cnpj')
                   and s10_operacao_partes.casamento <> excluded.casamento);
            n_partes := n_partes + 1;
        end loop;
    end loop;

    for m in select * from jsonb_array_elements(coalesce(p->'materias', '[]'::jsonb)) loop
        v_op := null;
        if nullif(m->>'operacao_chave', '') is not null then
            -- a operação do lote pode ter caído numa operação que já existia, com outra chave
            v_op := (v_mapa->>(m->>'operacao_chave'))::bigint;
            if v_op is null then
                select id into v_op from s10_operacoes where chave = m->>'operacao_chave';
            end if;
        end if;
        insert into s10_materias (fonte, url, url_chave, veiculo, titulo, trecho, publicado_em, publicado_em_origem,
            descoberta, consulta, leitura, leitura_motivo, operacao_id, carga_id)
        values (m->>'fonte', m->>'url', m->>'url_chave', nullif(m->>'veiculo', ''), m->>'titulo', left(nullif(m->>'trecho', ''), 500),
            nullif(m->>'publicado_em', '')::date,
            case when nullif(m->>'publicado_em', '') is null then 'sem_data' else coalesce(nullif(m->>'publicado_em_origem', ''), 'trecho_busca') end,
            nullif(m->>'descoberta', ''), nullif(m->>'consulta', ''), coalesce(nullif(m->>'leitura', ''), 'nova'), nullif(m->>'leitura_motivo', ''),
            v_op, v_carga)
        on conflict (url_chave) do update set
            -- A matéria fica na operação em que já está, com uma exceção: se ela caiu numa operação
            -- excluída depois de a operação ser apagada, e o lote agora a manda para uma operação viva,
            -- ela passa para a viva. A matéria que já era da operação quando ela foi apagada é a do
            -- próprio falso positivo, e não sai de lá.
            operacao_id = case
                when s10_materias.operacao_id is null then excluded.operacao_id
                when excluded.operacao_id is not null and excluded.operacao_id <> s10_materias.operacao_id
                     and exists (select 1 from s10_operacoes a
                                  where a.id = s10_materias.operacao_id and a.excluido_em is not null
                                    and s10_materias.criado_em > a.excluido_em)
                     and exists (select 1 from s10_operacoes b
                                  where b.id = excluded.operacao_id and b.excluido_em is null)
                    then excluded.operacao_id
                else s10_materias.operacao_id end,
            leitura = case when s10_materias.leitura = 'nova' then excluded.leitura else s10_materias.leitura end,
            publicado_em = coalesce(s10_materias.publicado_em, excluded.publicado_em),
            publicado_em_origem = case when s10_materias.publicado_em is null then excluded.publicado_em_origem else s10_materias.publicado_em_origem end
        returning (xmax = 0)::int into v_n;
        n_mat := n_mat + 1; n_mat_novas := n_mat_novas + v_n;
    end loop;

    v_resumo := jsonb_build_object('lote', v_lote, 'operacoes', n_op, 'operacoes_novas', n_op_novas,
        'operacoes_excluidas', n_op_excluidas, 'partes', n_partes, 'materias', n_mat, 'materias_novas', n_mat_novas);
    update cargas set situacao = 'ok', terminada_em = now(), resumo = v_resumo where id = v_carga;
    return v_resumo || jsonb_build_object('carga_id', v_carga);
end;
$$;
