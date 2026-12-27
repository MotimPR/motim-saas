-- Migração do S16, parte 2: acertos na carga antes da primeira gravação (MOT-581, épico MOT-408).
-- Nome no Supabase: s16_2_acertos_antes_da_primeira_gravacao. Vem depois da s16_1_vaga_como_sinal, que fica como foi aprovada.
--
-- De onde vem: os achados da terceira revisão da s16_1 (#198) que ficaram para antes da primeira carga. Enquanto o papel
-- s16_captura não tiver senha, ninguém executa a carga: esta migração não encontra nenhum sinal S16 gravado.
--
-- O que muda:
--   s16_carga      a função inteira é regravada. O que é diferente da s16_1:
--     1. prova excluída por uma pessoa: a vaga dela, vista no lote, não segura mais o sinal quando outra vaga do endereço vem
--        ilegível. Se era a prova da tela e o lote não trouxe outra, a tela passa para outra que siga guardada e o sinal
--        conta como não visto, mesmo que a carga anterior seja do mesmo dia. Sem outra, encerra nesta carga;
--     2. depois de juntar duas contas, a mesma vaga pode ter dois sinais: ela atualiza o que pode ser atualizado e, desses,
--        o que guarda mais trabalho de uma pessoa (o enviado; o rascunho aprovado e conferido; o aprovado sem conferência; e
--        o que está ou estava em acompanhar ou tem outro rascunho). Sem isso em nenhum, o que está em vigor. Não mais o mais antigo. E a vaga de um sinal que uma pessoa excluiu
--        continua sendo dele: não vira prova de outro sinal da conta com o mesmo título;
--     3. o endereço guardado no sinal acompanha o endereço de onde a vaga da tela veio no lote, também quando o link é o
--        mesmo: é por ele que a s16_decide_ligacao tira o sinal de vigor na hora da recusa;
--     4. a vaga que volta num lote já vencido não apaga mais o dia em que o sinal encerrou: um lote antigo que chegue depois
--        não o reabre;
--     5. o sinal que já encerrou não encerra de novo. O enviado, que mantém a situação, encerrava outra vez num lote mais
--        antigo, com o dia do fim recuado, e a repetição desse lote o reabria;
--     6. o sinal que já tinha saído de vigor pela validade e que uma leitura completa não vê também guarda o dia dessa
--        leitura: um lote antigo que chegue depois não o reabre.
--   sinais_expira  quem estava em "acompanhar" guarda a marca ao vencer, como a s16_encerra já faz. Vale para todo sinal do
--     motor. Hoje só a carga do S16 lê a marca: ela devolve o "acompanhar" quando a vaga volta.
--     E a rotina passa a esperar a carga e a decisão de ligação do S16, pela mesma trava. Sem isso, ela vencia um sinal
--     entre a leitura e a gravação da carga, que o reabria como novo sem olhar os rascunhos; e as duas travavam linhas de
--     sinais sem ordem combinada.
--   configuração  a s16_coletor.carga, a sinais_expira e as cinco funções de apoio que a s16_1 criou
--     (s16_identificador_valido, s16_link_valido, s16_palavras, s16_compara e s16_leitura_dos_enderecos) passam a ter a
--     configuração igual à das funções mais novas. O resultado de cada uma segue o mesmo.
--   s16_coletor.carga  a sessão do coletor precisa ser nova: a que não é nova é recusada antes de qualquer outra coisa, e
--     nada é gravado. Para isso a função é regravada, em plpgsql.
--
-- Dono e permissões das funções ficam como estão: "create or replace" e "alter function" não mexem neles. A
-- configuração muda só nas funções ditas acima.

-- As três funções regravadas têm de ser as que esta migração conhece: se alguma mudou, ela para em vez de desfazer a mudança.
do $$
declare r record;
begin
  for r in select * from (values ('banco_central.s16_carga(jsonb)', 'f30e586cf00297cbcf54a004fd2cb988'), ('banco_central.sinais_expira()', '420f94b86872dabbae0557248ee478b5'),
                                 ('s16_coletor.carga(jsonb)', 'dcfce17d832359770c2aaba6f6b0c3b6')) v(f, m) loop
    if (select md5(replace(p.prosrc, E'\r', '')) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 's16_2: a função % não é a que esta migração conhece; refazer a migração sobre a versão nova', r.f;
    end if;
  end loop;
end $$;

-- 1. A carga ------------------------------------------------------------------------------------------------------------

create or replace function banco_central.s16_carga(p jsonb) returns jsonb
language plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$
declare
  c_contato constant text := '@|https?:|www\.|[a-z0-9-]\.(com|br|net|org|io|ly|me|in|ee|app|link|site)/|([0-9][ ().+-]{0,3}){8,}';
  -- "2026-2027" num título não é telefone, se não houver outro número colado
  c_anos constant text := '(?<![0-9)+-] ?)\m20[2-3][0-9] ?- ?20[2-3][0-9]\M(?![ ().+-]{0,3}[0-9])';
  c_ufs constant text[] := string_to_array('AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO', ' ');
  v_hoje constant date := (now() at time zone 'America/Sao_Paulo')::date;
  v_leituras jsonb := p -> 'leituras';
  v_vagas jsonb := p -> 'vagas';
  v_lido date;
  v_carga bigint;
  v_conta text[] := '{}';   -- o destino de cada vaga, um por vaga
  v_vistas text[] := '{}';  -- fonte|empresa de cada vaga no prazo
  v_links text[] := '{}';   -- empresa|link de cada vaga no prazo
  v_origens text[] := '{}'; -- e, na mesma ordem, o endereço e o número dela
  v_no_ar jsonb;            -- os dois juntos: empresa|link -> as origens dela no lote, na ordem em que vieram
  v_sem_prova bigint[];     -- sinais em vigor que ficaram sem prova para a tela
  v_outra_prova bigint[];   -- e os que passaram a mostrar outra prova, que o lote não trouxe
  v_recusadas text[] := '{}';  -- fonte|endereço de cada vaga recusada pela validação
  v_fim bigint[];           -- os sinais que saem nesta carga: sem prova para a tela, ou não vistos com os endereços deles lidos
  v_motivo text;
  v_evidencias integer := 0;
  v_ligacoes integer;
  v_encerrados integer;
  v_resumo jsonb;
  v_empresa bigint;
  v_base date;
  v_ate date;
  v_chave text;
  v_trecho text;
  v_id bigint;
  n integer;
  r record;
  s record;
begin
  -- As mensagens não repetem o conteúdo do lote: elas podem parar num log público.
  if jsonb_typeof(p) is distinct from 'object' or p ->> 'formato' is distinct from 's16-1' then
    raise exception 's16_carga: formato desconhecido';
  end if;
  if coalesce(p ->> 'lido_em', '') !~ '^\d{4}-\d{2}-\d{2}$' or not pg_input_is_valid(p ->> 'lido_em', 'date') then
    raise exception 's16_carga: falta o dia da leitura';
  end if;
  v_lido := (p ->> 'lido_em')::date;
  if v_lido not between v_hoje - 10 and v_hoje then raise exception 's16_carga: leitura no futuro ou de mais de 10 dias'; end if;
  if jsonb_typeof(v_leituras) is distinct from 'array' or jsonb_typeof(v_vagas) is distinct from 'array'
     or jsonb_array_length(v_leituras) not between 1 and 5000 or jsonb_array_length(v_vagas) > 5000 then
    raise exception 's16_carga: leituras e vagas são listas, com ao menos 1 leitura e no máximo 5000 itens cada';
  end if;
  if exists (select 1 from jsonb_array_elements(v_leituras) e
             where (e ->> 'fonte' in ('portal_solides', 'portal_site_empresa')
                    and e ->> 'situacao' in ('lida', 'recusou', 'falhou')) is not true)
     or (select count(*) <> count(distinct (e ->> 'fonte', e ->> 'identificador')) from jsonb_array_elements(v_leituras) e) then
    raise exception 's16_carga: leitura repetida, ou com fonte ou situação fora da lista';
  end if;
  -- Busca inteira sem nenhuma vaga é defeito da leitura, não falta de vaga: encerraria todos os sinais da fonte.
  if exists (select 1 from jsonb_array_elements(v_leituras) e
             where e ->> 'situacao' = 'lida' and e ->> 'identificador' is null
               and not exists (select 1 from jsonb_array_elements(v_vagas) v where v ->> 'fonte' = e ->> 'fonte')) then
    raise exception 's16_carga: fonte lida por inteiro sem nenhuma vaga';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));
  perform set_config('app.usuario', 'coletor_s16', true);
  perform set_config('app.origem', 's16_captura', true);
  insert into cargas (tipo, observacao) values ('motor_sinais', 'S16, leitura de ' || v_lido) returning id into v_carga;
  perform set_config('app.carga_id', v_carga::text, true);

  -- 5a. Ligação nova espera uma pessoa. A que já existe, em qualquer situação ou excluída, fica como está.
  insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id)
  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga
    from s16_compara(v_vagas) c
   where c.situacao = 'a_confirmar' and c.nome_na_fonte !~* c_contato
     and not exists (select 1 from s16_ligacoes l where l.empresa_id = c.empresa_id and l.fonte = c.fonte
                       and l.identificador = c.identificador);
  get diagnostics v_ligacoes = row_count;

  -- 5b. As vagas, da publicada há mais tempo para a mais nova: a primeira é o sinal, a republicada é evidência.
  for r in
    select x.*, s10_nome_chave(x.titulo) titulo_chave, s10_nome_chave(x.cidade) cidade_chave
    from (select v ->> 'fonte' fonte, v ->> 'identificador' identificador, nullif(v ->> 'numero', '') numero,
                 btrim(v ->> 'titulo') titulo, nullif(btrim(v ->> 'cidade'), '') cidade, nullif(v ->> 'uf', '') uf,
                 v ->> 'pais' pais, nullif(v ->> 'publicada_em', '') publicada, v ->> 'link' link, v ->> 'grupo' grupo,
                 v ->> 'nivel' nivel, o
          from jsonb_array_elements(v_vagas) with ordinality e(v, o)) x
    order by x.publicada nulls last, x.o
  loop
    v_motivo := case
      when (r.titulo <> '' and char_length(r.titulo) <= 200 and char_length(coalesce(r.cidade, '')) <= 100
            and r.grupo in ('marketing', 'comunicacao', 'conteudo') and r.nivel ~ '^[0-9]$'
            and coalesce(r.publicada, '2000-01-01') ~ '^20\d{2}-\d{2}-\d{2}$'
            and pg_input_is_valid(coalesce(r.publicada, '2000-01-01'), 'date')) is not true then 'invalida'
      when not s16_link_valido(r.fonte, r.identificador, r.numero, r.link) then 'link_invalido'
      when regexp_replace(r.titulo, c_anos, '', 'g') ~* c_contato or coalesce(r.cidade, '') ~* (c_contato || '|[0-9]') then 'com_contato'
      when r.pais is distinct from 'BR' or r.uf <> all (c_ufs) then 'fora_do_brasil' end;
    if v_motivo is not null then
      v_conta := v_conta || v_motivo;
      -- Ela está na lista. Só o país escrito certo, e que não é o Brasil, diz que a vaga daqui acabou; o resto é formato que
      -- não deu para ler, e segura o fim dos sinais do endereço.
      if (v_motivo = 'fora_do_brasil' and r.pais ~ '^[A-Z]{2}$' and r.pais <> 'BR') is not true then
        v_recusadas := v_recusadas || (coalesce(r.fonte, '') || '|'
                       || case when s16_identificador_valido(r.fonte, r.identificador) then r.identificador else '' end);
      end if;
      continue;
    end if;
    select l.empresa_id into v_empresa from s16_ligacoes l
     where l.fonte = r.fonte and l.identificador = r.identificador and l.situacao = 'confirmada' and l.excluido_em is null;
    if not found then v_conta := v_conta || 'sem_ligacao'::text; continue; end if;
    v_chave := 'S16|' || v_empresa || '|' || r.fonte || '|' || coalesce(r.identificador || '|' || r.numero, r.link);

    -- O sinal desta vaga: pela chave ou pelo link já guardado; senão, pelo título e pela cidade.
    select g.*, e.data_lida, e.prova_excluida into s
      from sinais g
      left join lateral (select v.data_lida, v.excluido_em is not null prova_excluida from sinal_evidencias v
                          where v.sinal_id = g.id and v.fonte = r.fonte and v.url = r.link order by v.excluido_em is null desc, v.id limit 1) e on true
     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16'
       and (g.chave_dedup = v_chave or e.data_lida is not null
            or (s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave
                and (g.detalhes ->> 'uf' <> r.uf) is not true and abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90))
     -- Depois de juntar duas contas, a mesma vaga pode ter dois sinais. Primeiro os que são dela, mesmo que uma pessoa tenha
     -- excluído: a vaga não passa para um vizinho de mesmo título. Desses, o que ela pode atualizar: sem a prova excluída, sem o
     -- descarte de uma pessoa e que uma leitura mais nova que este lote não encerrou. Depois, o que guarda mais trabalho de
     -- uma pessoa: o outro sai de vigor quando a leitura for completa, e o que já foi tratado não reaparece como novo.
     --   0  o enviado: a empresa já foi abordada por esta vaga;
     --   1  o rascunho aprovado e conferido: o texto já passou por duas pessoas. Vem antes do acompanhar porque ninguém o vê
     --      num sinal fora de vigor, e nada sai sem uma pessoa enviar; o acompanhar do outro sinal fica guardado na marca;
     --   2  o aprovado que espera a conferência;
     --   3  quem está ou estava em acompanhar e quem tem outro rascunho: o cortado também guarda o texto e o porquê do corte.
     -- Do rascunho vale a última versão de cada canal, como na sinal_situacao_recalcula. No empate, o que está em vigor.
     order by (g.chave_dedup = v_chave or e.data_lida is not null) desc, g.excluido_em is null desc,
              (e.prova_excluida is true or g.situacao = 'descartado' or (v_lido < (g.detalhes ->> 'encerrada_em')::date) is true),
              least(case when g.situacao = 'enviado' then 0 when g.situacao = 'acompanhar' or g.detalhes ? 'acompanhava' then 3 end,
                    (select min(case when u.status = 'aprovado' and u.conferido_em is not null then 1 when u.status = 'aprovado' then 2 else 3 end)
                       from (select distinct on (w.canal) w.status, w.conferido_em from sinal_rascunhos w
                              where w.sinal_id = g.id and w.excluido_em is null order by w.canal, w.versao desc) u)),
              (g.situacao = 'expirado' or g.valido_ate < v_hoje), g.id
     limit 1;
    v_id := s.id;

    v_base := coalesce(r.publicada::date, s.data_lida, v_lido);
    if v_lido - v_base not between 0 and 90 then
      v_conta := v_conta || 'fora_do_prazo'::text;
      if v_base > v_lido then v_recusadas := v_recusadas || (r.fonte || '|' || r.identificador); end if;  -- data errada, não vaga velha
      continue;
    end if;
    v_vistas := v_vistas || (r.fonte || '|' || v_empresa);
    v_links := v_links || (v_empresa || '|' || r.link);
    v_origens := v_origens || jsonb_strip_nulls(jsonb_build_object('identificador', r.identificador, 'numero', r.numero))::text;
    v_ate := least(v_lido + 17, v_base + 90);
    v_trecho := r.titulo || coalesce(' (' || nullif(concat_ws('/', r.cidade, r.uf), '') || ')', '');

    if v_id is null then
      if not exists (select 1 from v_pool_icp po where po.empresa_id = v_empresa) then
        v_conta := v_conta || 'fora_do_pool'::text; continue;
      end if;
      insert into sinais (empresa_id, tipo, data, fonte, codigo_sinal, subtipo, classificacao_origem, confianca,
                          evidencia_url, evidencia_trecho, detalhes, pontos, valido_ate, situacao, chave_dedup, carga_id)
      values (v_empresa, 'vaga_marketing', v_base, r.fonte, 'S16', r.grupo,
              case when r.publicada is null then 'inferido' else 'dito' end, case when r.publicada is null then 'media' else 'alta' end,
              r.link, v_trecho, jsonb_strip_nulls(jsonb_build_object('titulo', r.titulo, 'cidade', r.cidade, 'uf', r.uf,
                'publicada_em', r.publicada, 'numero', r.numero, 'identificador', r.identificador, 'grupo_termo', r.grupo,
                'nivel', r.nivel::int, 'regra', left(p ->> 'regra', 20), 'primeira_vez_vista', v_lido, 'ultima_vez_vista', v_lido)),
              0, v_ate, 'novo', v_chave, v_carga)
      on conflict (chave_dedup) where excluido_em is null do nothing
      returning id into v_id;
      -- só depois de desfazer à mão uma junção de empresas: a chave ficou num sinal da outra conta. Não derruba o lote
      if v_id is null then v_conta := v_conta || 'chave_de_outra_conta'::text; continue; end if;
      v_conta := v_conta || 'nova'::text;
    elsif s.excluido_em is not null then
      v_conta := v_conta || 'sinal_excluido'::text; continue;
    elsif s.situacao = 'descartado' then
      v_conta := v_conta || 'sinal_descartado'::text; continue;
    elsif s.prova_excluida then  -- não segura o sinal nem o reabre
      v_conta := v_conta || 'prova_excluida'::text; continue;
    elsif v_lido < (s.detalhes ->> 'encerrada_em')::date then  -- lote antigo não reabre o que uma leitura mais nova encerrou
      v_conta := v_conta || 'conhecida'::text; continue;
    else
      v_conta := v_conta || 'conhecida'::text;
      update sinais g set
             valido_ate = greatest(g.valido_ate, v_ate),
             fontes_extra = case when r.fonte = g.fonte or r.fonte = any (g.fontes_extra) then g.fontes_extra
                                 else g.fontes_extra || r.fonte end,
             situacao = case when g.situacao <> 'expirado' or v_ate < v_hoje then g.situacao
                             when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end,
             -- o dia em que encerrou e a marca do acompanhar só saem quando o sinal volta a vigorar: num lote já vencido ele
             -- segue como estava, e um lote antigo que chegue depois não o reabre
             detalhes = (g.detalhes - case when v_ate < v_hoje then '{}' else '{encerrada_em,acompanhava}' end::text[])
                        || jsonb_build_object('ultima_vez_vista',
                          greatest((g.detalhes ->> 'ultima_vez_vista')::date, v_lido))
       where g.id = v_id
         and (g.valido_ate < v_ate or (v_ate >= v_hoje and (g.situacao = 'expirado' or g.detalhes ? 'encerrada_em'))
              or (g.detalhes ->> 'ultima_vez_vista')::date < v_lido
              or not (r.fonte = g.fonte or r.fonte = any (g.fontes_extra)));
      if s.situacao = 'expirado' then perform sinal_situacao_recalcula(v_id); end if;  -- reaberto, volta aonde os rascunhos estão
    end if;

    insert into sinal_evidencias (sinal_id, fonte, url, trecho, data_lida, fonte_da_data, carga_id)
    select v_id, r.fonte, r.link, v_trecho, v_base, case when r.publicada is null then 'primeira_vez_vista' else 'publicacao' end, v_carga
     where not exists (select 1 from sinal_evidencias x where x.sinal_id = v_id and x.fonte = r.fonte and x.url = r.link);  -- nem a excluída volta
    get diagnostics n = row_count;
    v_evidencias := v_evidencias + n;
  end loop;

  -- A prova principal é a que a tela mostra. Se ela não foi vista nesta leitura, ou se uma pessoa a excluiu, entra a mais nova
  -- das que foram, com o endereço e o número dela: é por eles que a s16_decide_ligacao sabe de onde o sinal vem. A vaga no ar
  -- tem de ser da própria conta: o endereço recusado aqui pode ter sido confirmado em outra. Se o mesmo link passa a vir de
  -- outro endereço da conta (o domínio e um subdomínio dele), o sinal passa a guardar esse.
  select coalesce(jsonb_object_agg(x.l, x.os), '{}') into v_no_ar
    from (select u.l, jsonb_agg(u.o::jsonb order by u.n) os from unnest(v_links, v_origens) with ordinality u(l, o, n) group by u.l) x;
  -- materialized: calculado uma vez só. Sem isso, com a estatística da tabela velha, o banco refaz a conta para cada sinal
  with no_ar as materialized (
    select distinct on (x.sinal_id) x.sinal_id, x.fonte, x.url, x.trecho,
           -- o link que veio por dois endereços fica com o que o sinal já guarda; senão, com o primeiro do lote
           (select t.o from jsonb_array_elements(v_no_ar -> (y.empresa_id || '|' || x.url)) with ordinality t(o, n)
             order by (t.o ->> 'identificador' = y.detalhes ->> 'identificador') desc nulls last, t.n limit 1) origem
      from sinal_evidencias x join sinais y on y.id = x.sinal_id
     where v_no_ar ? (y.empresa_id || '|' || x.url) and x.excluido_em is null
     order by x.sinal_id, x.url = y.evidencia_url desc, x.data_lida desc, x.id)
  update sinais g set fonte = e.fonte, evidencia_url = e.url, evidencia_trecho = e.trecho,
         fontes_extra = array_remove(g.fontes_extra || g.fonte, e.fonte), detalhes = (g.detalhes - 'numero') || e.origem
    from no_ar e
   where g.id = e.sinal_id and g.codigo_sinal = 'S16' and g.excluido_em is null and g.situacao <> 'descartado'
     and (g.detalhes ->> 'ultima_vez_vista')::date = v_lido
     and (e.url <> g.evidencia_url or e.origem ->> 'identificador' is distinct from g.detalhes ->> 'identificador');

  -- A prova da tela foi excluída por uma pessoa e o lote não trouxe outra viva: o sinal não foi visto nesta leitura, mesmo
  -- que a anterior seja do mesmo dia. Passa a mostrar a mais nova das que seguem guardadas e são de um endereço confirmado
  -- da conta, com esse endereço, e o 5d decide se ele segue. Sem nenhuma, encerra no 5d, lido o endereço ou não: a tela não
  -- mostra o link que uma pessoa tirou. Só os sinais em vigor hoje: os outros não estão na tela.
  with sem as materialized (
    select g.id, g.empresa_id from sinais g
     where g.codigo_sinal = 'S16' and g.excluido_em is null and g.situacao not in ('descartado', 'expirado') and g.valido_ate >= v_hoje
       and exists (select 1 from sinal_evidencias t where t.sinal_id = g.id and t.fonte = g.fonte and t.url = g.evidencia_url and t.excluido_em is not null)
       and not exists (select 1 from sinal_evidencias t where t.sinal_id = g.id and t.fonte = g.fonte and t.url = g.evidencia_url and t.excluido_em is null)),
  outra as materialized (
    select distinct on (x.sinal_id) x.sinal_id, x.fonte, x.url, x.trecho, l.identificador,
           case when x.fonte = 'portal_solides' then regexp_replace(x.url, '^.*/', '') end numero
      from sem p join sinal_evidencias x on x.sinal_id = p.id and x.excluido_em is null
      join s16_ligacoes l on l.empresa_id = p.empresa_id and l.fonte = x.fonte and l.situacao = 'confirmada' and l.excluido_em is null
       and s16_link_valido(x.fonte, l.identificador, case when x.fonte = 'portal_solides' then regexp_replace(x.url, '^.*/', '') end, x.url)
     order by x.sinal_id, x.data_lida desc, x.id, length(l.identificador) desc, l.identificador),
  trocou as (
    update sinais g set fonte = o.fonte, evidencia_url = o.url, evidencia_trecho = o.trecho,
           fontes_extra = array_remove(g.fontes_extra || g.fonte, o.fonte),
           detalhes = (g.detalhes - 'numero') || jsonb_strip_nulls(jsonb_build_object('identificador', o.identificador, 'numero', o.numero))
      from outra o where g.id = o.sinal_id returning g.id)
  select coalesce(array_agg(p.id) filter (where t.id is null), '{}'), coalesce(array_agg(p.id) filter (where t.id is not null), '{}')
    into v_sem_prova, v_outra_prova
    from sem p left join trocou t on t.id = p.id;

  -- 5c. A leitura por conta e fonte. Vaga vista vence: a conta tem vaga, mesmo que parte da lista não tenha sido lida. Para
  -- dizer que não tem, todos os endereços dela na fonte têm de ter sido lidos por inteiro. Duas linhas da mesma conta só
  -- existem depois de uma juntar_empresas: fica a mais nova.
  delete from s16_leituras a using s16_leituras b
   where a.empresa_id = b.empresa_id and a.fonte = b.fonte and (a.lida_em, a.id) < (b.lida_em, b.id)
     and a.excluido_em is null and b.excluido_em is null;
  with vistas as (select x, count(*) n from unnest(v_vistas) x group by 1),
  alvo as materialized (
    select l.empresa_id, l.fonte, case when v.n > 0 then 'lista_com_vagas' when l.recusou then 'site_recusou'
                                       when l.inteira then 'lista_zero_vaga' else 'site_falhou' end situacao,
           case when v.n > 0 then v.n when l.inteira then 0 end::int vagas
      from (select i.empresa_id, i.fonte, bool_or(i.situacao = 'recusou') recusou, bool_and(i.inteira) inteira
              from s16_leitura_dos_enderecos(v_leituras, v_recusadas) i
             group by 1, 2 having bool_or(i.situacao is not null)) l left join vistas v on v.x = l.fonte || '|' || l.empresa_id
    union all
    select po.empresa_id, e ->> 'fonte', 'pagina_nao_achada', null
      from v_pool_icp po cross join jsonb_array_elements(v_leituras) e
     where e ->> 'identificador' is null
       and not exists (select 1 from s16_ligacoes l where l.empresa_id = po.empresa_id and l.fonte = e ->> 'fonte'
                         and l.situacao = 'confirmada' and l.excluido_em is null)),
  mudou as (
    update s16_leituras t set situacao = a.situacao, vagas = a.vagas, lida_em = v_lido, carga_id = v_carga,
           ultima_lista_em = case when a.vagas is not null then v_lido else t.ultima_lista_em end
      from alvo a
     where t.empresa_id = a.empresa_id and t.fonte = a.fonte and t.excluido_em is null and t.lida_em <= v_lido
       and (t.situacao, t.vagas, t.lida_em) is distinct from (a.situacao, a.vagas, v_lido))
  insert into s16_leituras (empresa_id, fonte, situacao, vagas, lida_em, ultima_lista_em, carga_id)
  select a.empresa_id, a.fonte, a.situacao, a.vagas, v_lido, case when a.vagas is not null then v_lido end, v_carga
    from alvo a
   where not exists (select 1 from s16_leituras t where t.empresa_id = a.empresa_id and t.fonte = a.fonte and t.excluido_em is null);

  -- 5d. Encerra o que saiu da lista: não foi visto nesta leitura, e todo endereço da conta que o mostrava foi lido por
  -- inteiro. A prova que uma pessoa excluiu também diz em que endereço procurar, se a vaga dela não veio no lote: a que veio
  -- está na lista e não segura o sinal, mesmo com outra vaga do endereço ilegível. A de um endereço que não é mais da conta
  -- não segura. O sinal que passou a mostrar outra prova entra na conta mesmo visto no dia desta leitura; visto depois
  -- dela, não: lote antigo não encerra. O que ficou sem prova para a tela encerra sempre. O que já encerrou não encerra de
  -- novo: o enviado mantém a situação, e um lote antigo recuaria o dia em que ele encerrou.
  v_fim := array(
    with abertos as materialized (
      select i.empresa_id, i.fonte, i.identificador from s16_leitura_dos_enderecos(v_leituras, v_recusadas) i where not i.inteira)
    select g.id from sinais g
     where g.codigo_sinal = 'S16' and not g.detalhes ? 'encerrada_em'
       and (g.id = any (v_sem_prova)
            or (((g.detalhes ->> 'ultima_vez_vista')::date < v_lido
                 or ((g.detalhes ->> 'ultima_vez_vista')::date = v_lido and g.id = any (v_outra_prova)))
                and not exists (select 1 from sinal_evidencias e join abertos a on a.empresa_id = g.empresa_id and a.fonte = e.fonte
                                  and s16_link_valido(e.fonte, a.identificador, case when e.fonte = 'portal_solides' then regexp_replace(e.url, '^.*/', '') end, e.url)
                                 where e.sinal_id = g.id and (e.excluido_em is null or not v_no_ar ? (g.empresa_id || '|' || e.url))))));
  v_encerrados := s16_encerra(v_fim, v_lido);
  -- Quem já tinha saído de vigor pela validade guarda o dia desta leitura do mesmo jeito, sem mudar de situação nem de
  -- validade: sem ele, um lote antigo que chegasse depois o reabriria, contra a leitura mais nova.
  update sinais g set detalhes = g.detalhes || jsonb_build_object('encerrada_em', v_lido)
   where g.id = any (v_fim) and g.excluido_em is null and g.situacao <> 'descartado' and not g.detalhes ? 'encerrada_em';

  -- 5e. Os pontos: 15 na vaga de nível mais alto de cada conta (empate: a mais nova) e 0 nas outras.
  update sinais g set pontos = a.pontos
    from (select x.id, case when row_number() over (partition by x.empresa_id
                   order by coalesce((x.detalhes ->> 'nivel')::int, 0) desc, x.data desc, x.id) = 1 then 15 else 0 end pontos
            from sinais x
           where x.codigo_sinal = 'S16' and x.excluido_em is null and x.situacao not in ('descartado', 'expirado')
             and x.valido_ate >= v_hoje) a
   where a.id = g.id and g.pontos is distinct from a.pontos;

  select jsonb_build_object('vagas', jsonb_array_length(v_vagas), 'ligacoes_novas', v_ligacoes, 'evidencias_novas', v_evidencias,
           'sinais_encerrados', v_encerrados) || coalesce(jsonb_object_agg(x.k, x.n), '{}')
    into v_resumo from (select k, count(*) n from unnest(v_conta) k group by 1) x;
  update cargas set situacao = 'ok', terminada_em = now(), resumo = v_resumo where id = v_carga;
  return v_resumo || jsonb_build_object('carga_id', v_carga);
end;
$$;

-- 2. O vencimento, de todo sinal do motor ---------------------------------------------------------------------------------

-- Igual à anterior, mais a marca e a trava. A marca: o sinal que estava em acompanhar e vence guarda isso. Se a prova voltar,
-- quem reabre o sinal devolve a decisão da pessoa e tira a marca (hoje, só a s16_carga reabre). Só a marca é escrita: o
-- detalhes de quem não estava em acompanhar fica como era, e o que não é objeto não é tocado.
-- A trava é a da s16_carga e da s16_decide_ligacao, pega antes de tocar em qualquer sinal: a rotina roda inteira antes ou
-- depois delas. Enquanto uma carga estiver aberta, a rotina espera. Chamar em transação própria: dentro de uma que já mexeu num
-- sinal do S16, a rotina e a carga podem esperar uma pela outra, e o banco derruba uma das duas.
-- E a configuração passa a ser igual à das funções mais novas.
create or replace function banco_central.sinais_expira() returns integer
language plpgsql set search_path = pg_catalog, pg_temp as $$
declare n integer;
begin
  perform set_config('app.usuario', 'rotina do motor de sinais', true);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('s16_carga', 0));
  update banco_central.sinais
     set detalhes = case when situacao = 'acompanhar' and jsonb_typeof(detalhes) = 'object' then detalhes || '{"acompanhava": true}'::jsonb else detalhes end,
         situacao = 'expirado'
  where codigo_sinal is not null and excluido_em is null and valido_ate < current_date
    and situacao in ('novo', 'registrado', 'acompanhar', 'rascunho', 'em_revisao', 'ajustar', 'aprovado');
  get diagnostics n = row_count;
  return n;
end;
$$;
comment on function banco_central.sinais_expira() is 'Motor de sinais: tira de vigor o sinal que passou da validade, e devolve quantos. O enviado mantém a situação. O que estava em acompanhar guarda a marca detalhes.acompanhava, para quem reabrir o sinal devolver a decisão da pessoa. Espera a carga e a decisão de ligação do S16, pela trava s16_carga: chamar em transação própria.';

-- 3. A porta do coletor ---------------------------------------------------------------------------------------------------

-- Igual à anterior, mais a recusa e a configuração. A sessão do coletor precisa ser nova: a que não é nova é recusada antes de
-- qualquer outra coisa. Por isso a função passa de sql a plpgsql. Segue security definer, com o mesmo dono e as mesmas
-- permissões: só o papel s16_captura a executa.
create or replace function s16_coletor.carga(p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
begin
  if pg_catalog.pg_my_temp_schema() <> 0 then
    raise exception 's16_coletor: a sessão do coletor precisa ser nova' using errcode = '42501';
  end if;
  return banco_central.s16_carga(p);
end;
$$;

-- 4. A configuração das funções de apoio que a s16_1 criou ----------------------------------------------------------------

-- Igual à das funções mais novas, como a sinais_expira e a porta acima. "alter function" não mexe em corpo, dono, permissão
-- nem volatilidade, e a restrição da s16_ligacoes que usa a s16_identificador_valido segue como está, validada.
alter function banco_central.s16_identificador_valido(text, text) set search_path = pg_catalog, pg_temp;
alter function banco_central.s16_link_valido(text, text, text, text) set search_path = pg_catalog, pg_temp;
alter function banco_central.s16_palavras(text) set search_path = pg_catalog, pg_temp;
alter function banco_central.s16_compara(jsonb) set search_path = pg_catalog, pg_temp;
alter function banco_central.s16_leitura_dos_enderecos(jsonb, text[]) set search_path = pg_catalog, pg_temp;
