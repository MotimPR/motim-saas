-- Repositório do outbound, parte 20: a aba de fila que alimenta uma cadência (MOT-560, épico MOT-273).
-- Nome no Supabase: repositorio_20_fila_de_cadencia. Vem depois da repositorio_19. A aplicar depois da revisão e do OK do
-- Felipe, fora da janela da cópia diária (nunca entre 09h00 e 10h30 UTC).
--
-- Por quê: o pré-vendedor anota os toques do S01 (troca na liderança de marketing) nas colunas dele da aba
-- "Fila | Sinais CMO", e essa aba nunca chegou ao banco. Em 24/12/2026, 27 pessoas já abordadas não tinham inscrição nem
-- toque aqui. Decisão do Felipe em 24/12/2026: "pode incluir a aba Fila | Sinais CMO na cópia diária".
--
-- O que cria ou troca:
--   1. abas_fila ganha o tipo da aba. 'selecao' é a de antes (Direito USP, gravada pela fila_grava_time, que não muda).
--      'cadencia' é a nova: cada linha é uma pessoa numa cadência, com o andamento e os toques anotados à mão. Ela tem a
--      cadência, o código do sinal, a lista fechada de toques (passos) e a chave ligada. Desligada, a cópia só confere.
--   2. fila_chave(texto): o texto só com letras sem acento e algarismos, em minúscula, para comparar rótulos.
--   3. fila_le_observacao(texto, passos, hoje): as linhas "DD/MM · <toque> enviado(a)" da observação. Só reconhece os
--      toques da lista; o resto sai classificado, sem virar toque. Nunca dá erro por causa do texto.
--   4. fila_grava_cadencia(aba, linhas, carga, conferir): cada linha vira inscrição, toque com sinal_id e resposta.
--   5. O cadastro da aba "Fila | Sinais CMO" na cadência principal do S01, DESLIGADA.
--   6. v_s01_avaliacao: o toque que veio da planilha barra a pessoa mesmo quando é do próprio sinal (escopo combinado
--      com a mãe autora e com a mãe do Cockpit no card, em 24/12/2026).
--
-- As regras da fila_grava_cadencia:
--   - a pessoa sai do ID ou, na linha sem ID, do link do LinkedIn, pela mesma chave da cópia (slug_pct). ID e link de
--     pessoas diferentes: a linha não é gravada. Os IDs que faltavam voltam em "ids", para o Apps Script preencher;
--   - andamento: enviado, sem resposta e respondeu viram "Em trabalho"; reunião, "Reunião marcada"; cortado, "Retirar da
--     cadência"; a fazer, aguardando e vazio não gravam nada. Outro valor é contado e não grava;
--   - só cria inscrição para quem tem pelo menos um toque reconhecido: sem toque, ninguém foi abordado;
--   - quem já está na cadência por outra origem (a aba de cadência da Central) não é tocado. Se a pessoa entrar lá depois,
--     a carga_central_diaria acha a mesma inscrição, pela mesma chave, e passa a mandar nela; a fila para de escrever;
--   - quem está em cockpit.pessoas_bloqueadas() (opt-out, exclusão, bloqueio no histórico, "não quero") não ganha inscrição,
--     toque nem resposta, e a inscrição que a fila já criou fica como está. Inscrição excluída não é recriada;
--   - a origem é 'central_fila': o aviso sumiu_da_aba da carga_central_diaria só olha a origem 'central';
--   - quem não tem a chave do perfil público (só o link do Sales Navigator) não ganha inscrição: a coleta do S01 troca essa
--     chave depois, e a Copies criaria outra inscrição da mesma pessoa. É contado em sem_perfil_publico;
--   - resposta: uma por inscrição, do tipo humana, com a data da primeira linha datada depois do último toque. A data que
--     alguém anotar depois entra na resposta que ficou sem ela;
--   - nada é apagado: toque que some do texto e andamento que volta são contados. A única troca é a da resposta: quando a
--     cópia da Central traz a dela para a mesma inscrição, a da fila é marcada como excluída, para não contar em dobro;
--   - o "não quero" marcado na resposta da fila só sai com o "interessado" da mesma resposta na Copies: mesmo toque, com data
--     igual ou posterior. Se a Copies tem a mesma resposta sem dizer "interessado", o "não quero" passa para ela. Se não
--     tem, ou se falta a data em uma das duas, a da fila fica (nao_quero_mantido), e a pessoa segue bloqueada;
--   - cortado com uma linha datada depois do último toque pode ser recusa, e a função não lê o texto: conta e avisa;
--   - o texto da observação tem conversa e dado de pessoa: não é gravado, nem devolvido, nem entra em aviso ou erro;
--   - erro numa linha desfaz só aquela linha e vira aviso com o código do erro. A cópia do dia não cai por causa dela.
--
-- O que não faz: não muda a carga_central_diaria, a fila_grava_time nem a fila_linhas; não cria reunião nem preenche o
-- sinal_id dos toques que já existem (MOT-386); não envia nada.
--
-- A ordem da ativação, cada passo com o OK do Felipe (o passo a passo está na PR 186):
--   1. a função copia-central nova. Sem esta migração, ela trata toda aba como de seleção, como antes;
--   2. esta migração. A aba nasce desligada;
--   3. o Apps Script novo, e só depois a coluna "ID no banco central" na aba. Com a coluna criada e a função antiga no ar, a
--      aba iria para a fila_grava_time e a fila_linhas, que não a conhecem, e a cópia inteira do dia cairia;
--   4. ligar (abas_fila.ligada = true), só com a repositorio_21 (MOT-562) aplicada. Sem ela, a carga_central_diaria troca por
--      "planejado" o toque que a fila gravou como enviado, e a pessoa já abordada volta a ser elegível no S01.
-- A volta: ligada = false para a gravação na hora. Para voltar a função antiga, antes tirar a linha da aba de abas_fila.
--
-- Limite: o envio anotado errado na fila, depois de gravado (ensaio 7b):
--   - antes de a Copies assumir a inscrição, corrigir a data na linha da fila corrige o toque. Trocar "enviado" por "não
--     enviado", ou tirar a linha, não desfaz o envio: só conta em toque_sumiu_do_texto;
--   - depois que a Copies assume, a linha da fila não muda mais nada, e só conta em ja_na_cadencia. Quem corrige é a Copies:
--     "Enviado" com a data certa troca a data. O envio que não houve pede duas cópias: "Enviado" com data e, depois da
--     cópia do dia, "Não enviado", com o texto na célula. O "Não enviado" direto não basta: com a repositorio_21, o envio
--     da fila fica até a Central confirmar;
--   - quem não está na Copies só se corrige no banco, com o OK do Felipe, até existir a marca de envio no Cockpit (MOT-567).
-- Ensaio: banco_central/testes/copia_diaria/4_fila_de_cadencia.sql e mutantes_4.py.

set local lock_timeout = '15s';

do $$
begin
  if to_regprocedure('banco_central.texto_sem_conexao(text)') is null then
    raise exception 'repositorio_20: aplique antes a repositorio_19_sem_conexao_nao_e_resposta';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'banco_central' and table_name = 'abas_fila' and column_name = 'cabecalhos') then
    raise exception 'repositorio_20: aplique antes a repositorio_12_abas_fila_por_nome';
  end if;
  if to_regprocedure('cockpit.pessoas_bloqueadas()') is null then
    raise exception 'repositorio_20: aplique antes a cockpit_4_fila_ajustes';
  end if;
  if to_regprocedure('banco_central.fila_grava_cadencia(text,jsonb,bigint,boolean)') is not null then
    raise exception 'repositorio_20: já aplicada';
  end if;
end $$;

-- 1. O cadastro ----------------------------------------------------------------------------------------------------

alter table banco_central.abas_fila
  add column tipo text not null default 'selecao',
  add column cadencia_id bigint references banco_central.cadencias(id),
  add column codigo_sinal text,
  add column passos jsonb,
  add column ligada boolean not null default true,
  alter column lista_id drop not null,
  alter column visao drop not null;

alter table banco_central.abas_fila add constraint abas_fila_tipo_check check (
  (tipo = 'selecao' and lista_id is not null and visao is not null and ligada
   and cadencia_id is null and codigo_sinal is null and passos is null)
  or
  (tipo = 'cadencia' and cadencia_id is not null and passos is not null and jsonb_typeof(passos) = 'array'
   -- todo passo tem rótulo e número: sem o número, o mesmo toque entraria de novo a cada dia
   and passos @? '$[0]' and not passos @? '$[*] ? (!exists(@.rotulo ? (@.type() == "string" && @ != ""))
                                                   || !exists(@.toque_n ? (@.type() == "number")))'
   and lista_id is null and visao is null and cabecalhos is null));

create index on banco_central.abas_fila (cadencia_id);

comment on column banco_central.abas_fila.tipo is
  'selecao: colunas de seleção de uma lista, gravadas pela fila_grava_time (Direito USP). cadencia: andamento e toques de uma cadência, gravados pela fila_grava_cadencia (MOT-560).';
comment on column banco_central.abas_fila.cadencia_id is 'Só no tipo cadencia: a cadência em que a aba inscreve as pessoas.';
comment on column banco_central.abas_fila.codigo_sinal is
  'Só no tipo cadencia: o código do sinal (sinais.codigo_sinal) ligado aos toques, ou nulo quando a cadência não vem de sinal.';
comment on column banco_central.abas_fila.passos is
  'Só no tipo cadencia: a lista fechada de toques que a observação pode ter, [{"rotulo", "toque_n", "canal"}]. O que não está nela não vira toque.';
comment on column banco_central.abas_fila.ligada is
  'Só no tipo cadencia: com false, a cópia diária confere a aba e devolve as contagens, sem gravar nada. O tipo selecao é sempre true: quem liga é o Apps Script (ligarFilas).';

-- 2. A leitura do texto --------------------------------------------------------------------------------------------

create function banco_central.fila_chave(p_texto text)
returns text language sql immutable set search_path = '' as $$
  -- NFD separa o acento da letra; o que não é letra nem algarismo sai
  select regexp_replace(lower(normalize(coalesce(p_texto, ''), NFD)), '[^a-z0-9]+', '', 'g');
$$;
comment on function banco_central.fila_chave(text) is
  'O texto em minúscula, só com letras sem acento e algarismos, para comparar rótulos escritos à mão ("E-mail 1" e "email 1"). Nulo vira vazio (MOT-560).';

-- Uma linha por linha não vazia do texto. tipo:
--   toque: "DD/MM · <rótulo da lista> enviado(a)", com dia válido e não futuro;
--   nao_enviado: "DD/MM · <rótulo da lista> não enviado(a)";
--   data_invalida: um toque da lista com dia que não existe ou que está no futuro;
--   parecido: fala de algo enviado, mas fora do padrão ou da lista (para alguém olhar);
--   outra: o resto. Vem com o dia quando a linha começa com data.
-- Sem o ano, vale o mais recente que não está no futuro.
create function banco_central.fila_le_observacao(p_texto text, p_passos jsonb, p_hoje date)
returns table (ordem int, dia date, tipo text, toque_n smallint, rotulo text, canal text)
language plpgsql immutable set search_path = '' as $$
declare
  v_linha text; m text[]; v_resto text; v_passo jsonb; v_chave text; d int; mes int; ano int; v_dia date; v_tem_data boolean;
begin
  ordem := 0;
  for v_linha in select x from regexp_split_to_table(replace(coalesce(p_texto, ''), chr(160), ' '), '\r?\n') x loop
    continue when btrim(v_linha) = '';
    ordem := ordem + 1; dia := null; tipo := 'outra'; toque_n := null; rotulo := null; canal := null;
    m := regexp_match(v_linha, '^\s*(\d{1,2})/(\d{1,2})(?:/(\d{4}))?\s*·\s*(.+)$');
    v_tem_data := m is not null;
    v_resto := banco_central.fila_chave(coalesce(m[4], v_linha));

    if v_tem_data then
      d := m[1]::int; mes := m[2]::int;
      foreach ano in array case when m[3] is not null then array[m[3]::int]
                                else array[extract(year from p_hoje)::int, extract(year from p_hoje)::int - 1] end loop
        -- em dois passos: o make_date do segundo só roda com ano e mês válidos
        continue when mes not between 1 and 12 or ano not between 2000 and 2100;
        continue when d < 1 or d > extract(day from (make_date(ano, mes, 1) + interval '1 month' - interval '1 day'));
        v_dia := make_date(ano, mes, d);
        if v_dia <= p_hoje then dia := v_dia; exit; end if;
      end loop;

      for v_passo in select * from jsonb_array_elements(p_passos) loop
        v_chave := banco_central.fila_chave(v_passo ->> 'rotulo');
        continue when v_chave = '' or not starts_with(v_resto, v_chave);
        if substr(v_resto, length(v_chave) + 1) ~ '^enviad[oa]' then
          tipo := case when dia is null then 'data_invalida' else 'toque' end;
        elsif substr(v_resto, length(v_chave) + 1) ~ '^naoenviad[oa]' then
          tipo := 'nao_enviado';
        else
          continue;
        end if;
        toque_n := (v_passo ->> 'toque_n')::smallint; rotulo := v_passo ->> 'rotulo'; canal := v_passo ->> 'canal';
        exit;
      end loop;
    end if;

    if tipo = 'outra' and v_resto ~ 'enviad[oa]' and v_resto !~ 'naoenviad[oa]' then tipo := 'parecido'; end if;
    return next;
  end loop;
end $$;
comment on function banco_central.fila_le_observacao(text, jsonb, date) is
  'As linhas da observação de uma aba de fila, classificadas: só "DD/MM · <toque da lista> enviado(a)" é toque. Não devolve o texto lido (MOT-560).';

-- 3. A gravação ----------------------------------------------------------------------------------------------------

-- p_linhas: [{ "id": "123" ou "", "campos": { "linkedin", "andamento", "primeiro_toque", "observacao" } }, ...]
create function banco_central.fila_grava_cadencia(p_aba text, p_linhas jsonb, p_carga_id bigint default null, p_conferir boolean default false)
returns jsonb
language plpgsql set search_path = banco_central, pg_temp as $$
declare
  c_origem constant text := 'central_fila';
  c_prazo_dias constant int := 90;   -- toque novo com data mais velha que isso é ano errado, não toque
  cfg banco_central.abas_fila%rowtype;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_conferir boolean;
  r jsonb; q record;
  v_id bigint; v_por_link bigint; v_slug text; v_and text; v_situacao text;
  vp banco_central.pessoas%rowtype; vi banco_central.inscricoes%rowtype; vt banco_central.toques%rowtype;
  v_tem_insc boolean; v_tem_resp boolean; v_sinal bigint; v_sinal_empresa bigint; v_ins bigint;
  v_ult_ordem int; v_ult_dia date; v_ult_n smallint; v_ult_toque bigint; v_resp_dia date; v_n int; v_primeiro date;
  v_vistos bigint[] := '{}';
  v_bloqueadas bigint[] := coalesce((select array_agg(b.pessoa_id) from cockpit.pessoas_bloqueadas() b where b.pessoa_id is not null), '{}');
  n jsonb := jsonb_build_object(
    'linhas', 0, 'a_fazer', 0, 'sem_andamento', 0, 'ja_na_cadencia', 0,
    'inscricoes_novas', 0, 'inscricoes_alteradas', 0, 'toques_novos', 0, 'toques_alterados', 0, 'respostas_novas', 0,
    'respostas_com_data', 0, 'respostas_trocadas', 0, 'ids_a_preencher', 0,
    -- daqui para baixo, o que alguém precisa olhar
    'sem_id_nem_link', 0, 'sem_pessoa', 0, 'fora_por_lapide', 0, 'bloqueada', 0, 'id_desconhecido', 0, 'id_e_link_diferentes', 0,
    'linha_repetida', 0, 'andamento_desconhecido', 0, 'andamento_por_preencher', 0, 'andamento_voltou', 0,
    'sem_toque_reconhecido', 0, 'cortado_sem_toque', 0, 'toques_parecidos', 0, 'toque_repetido', 0,
    'data_invalida', 0, 'data_antiga', 0, 'data_1o_toque_diverge', 0, 'toque_sumiu_do_texto', 0, 'toque_excluido', 0,
    'toques_so_na_fila', 0, 'resposta_sem_data', 0, 'resposta_a_classificar', 0, 'nao_quero_mantido', 0, 'cortado_a_conferir', 0,
    'sem_sinal', 0, 'sem_perfil_publico', 0, 'inscricao_excluida', 0,
    'mesmo_nome_sem_perfil', 0, 'fora_da_aba', 0, 'erro_na_linha', 0);
  n_antes jsonb; ids_antes jsonb;
  avisos jsonb := '[]'::jsonb; ids jsonb := '[]'::jsonb;
begin
  select * into cfg from abas_fila where aba = p_aba;
  if not found or cfg.tipo <> 'cadencia' then
    raise exception 'a aba % não está cadastrada como fila de cadência', p_aba;
  end if;
  v_conferir := p_conferir or not cfg.ligada;
  if cadencia_fechada(cfg.cadencia_id)
     or exists (select 1 from cadencias c join estrategias e on e.id = c.estrategia_id
                 where c.id = cfg.cadencia_id and (c.excluido_em is not null or e.excluido_em is not null)) then
    return jsonb_build_object('aba', p_aba, 'conferir', true, 'ligada', cfg.ligada, 'contagens', n,
      'avisos', jsonb_build_array(jsonb_build_object('tipo', 'cadencia_fechada_ou_excluida', 'aba', p_aba)), 'ids', '[]'::jsonb);
  end if;
  if not v_conferir then
    perform set_config('app.usuario', 'cópia diária da Central (' || p_aba || ')', true);
    perform set_config('app.origem', 'copia_diaria_fila', true);
    if p_carga_id is not null then perform set_config('app.carga_id', p_carga_id::text, true); end if;
  end if;

  for r in select * from jsonb_array_elements(coalesce(p_linhas, '[]'::jsonb)) loop
    n := jsonb_set(n, '{linhas}', to_jsonb((n->>'linhas')::int + 1));
    n_antes := n; ids_antes := ids; v_id := null;
    begin
      -- a pessoa
      v_slug := substring(r#>>'{campos,linkedin}' from '(?i)/in/([^/?#[:space:]]+)');
      v_por_link := null;
      if v_slug is not null then
        select id into v_por_link from pessoas where chave = 'linkedin:' || slug_pct(v_slug);
      end if;
      if coalesce(r->>'id', '') ~ '^[0-9]{1,18}$' then
        v_id := (r->>'id')::bigint;
        select * into vp from pessoas where id = v_id;
        if not found then n := jsonb_set(n, '{id_desconhecido}', to_jsonb((n->>'id_desconhecido')::int + 1)); continue; end if;
        if v_slug is not null and v_por_link is distinct from v_id
           and (v_por_link is not null
                or slug_pct(substring(vp.linkedin_url from '(?i)/in/([^/?#[:space:]]+)')) is distinct from slug_pct(v_slug)) then
          n := jsonb_set(n, '{id_e_link_diferentes}', to_jsonb((n->>'id_e_link_diferentes')::int + 1)); continue;
        end if;
      elsif v_slug is null then
        n := jsonb_set(n, '{sem_id_nem_link}', to_jsonb((n->>'sem_id_nem_link')::int + 1)); continue;
      elsif v_por_link is null then
        if tem_lapide(chaves_lapide('linkedin:' || slug_pct(v_slug), null, null, null, array['linkedin:' || v_slug])) then
          n := jsonb_set(n, '{fora_por_lapide}', to_jsonb((n->>'fora_por_lapide')::int + 1));
        else
          n := jsonb_set(n, '{sem_pessoa}', to_jsonb((n->>'sem_pessoa')::int + 1));
        end if;
        continue;
      else
        v_id := v_por_link;
        select * into vp from pessoas where id = v_id;
      end if;
      if v_id = any (v_vistos) then n := jsonb_set(n, '{linha_repetida}', to_jsonb((n->>'linha_repetida')::int + 1)); continue; end if;
      v_vistos := v_vistos || v_id;
      if coalesce(r->>'id', '') = '' then
        n := jsonb_set(n, '{ids_a_preencher}', to_jsonb((n->>'ids_a_preencher')::int + 1));
        ids := ids || jsonb_build_object('link', r#>>'{campos,linkedin}', 'id', v_id);
      end if;

      -- a inscrição que já existe na cadência: a da própria fila continua dela até outra origem escrever
      select * into vi from inscricoes i
       where i.cadencia_id = cfg.cadencia_id and (i.pessoa_id = v_id or i.chave_contato = vp.chave)
       order by i.excluido_em is not null, (i.fonte = c_origem and i.fonte_ref = p_aba), i.id limit 1;
      v_tem_insc := found;
      if v_tem_insc and vi.excluido_em is not null then
        n := jsonb_set(n, '{inscricao_excluida}', to_jsonb((n->>'inscricao_excluida')::int + 1)); continue;
      end if;
      if v_tem_insc and (vi.fonte is distinct from c_origem or vi.fonte_ref is distinct from p_aba
           or exists (select 1 from toques t where t.inscricao_id = vi.id and t.excluido_em is null
                       and (t.fonte = 'central' or (t.fonte = c_origem and t.fonte_ref is distinct from p_aba)))) then
        n := jsonb_set(n, '{ja_na_cadencia}', to_jsonb((n->>'ja_na_cadencia')::int + 1));
        select count(distinct o.toque_n) into v_n from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o
         where o.tipo = 'toque' and not exists (select 1 from toques t where t.inscricao_id = vi.id and t.toque_n = o.toque_n
                                                  and t.excluido_em is null and t.envio = 'enviado');
        n := jsonb_set(n, '{toques_so_na_fila}', to_jsonb((n->>'toques_so_na_fila')::int + v_n));
        -- a carga_central_diaria não vê a resposta que a fila gravou e cria a dela: fica uma só, a de lá. Menos no "não
        -- quero": só "interessado", na própria resposta, desbloqueia (Felipe, 24/12/2026, MOT-545). A própria resposta é a do
        -- mesmo toque, com data igual ou posterior. Ela recebe o "não quero" antes de a da fila sair; se a Copies não a tem,
        -- ou se falta a data em uma das duas, a da fila fica, e a pessoa segue bloqueada
        for q in select x.id, x.interesse, m.id as la, m.interesse as interesse_la
                   from respostas x
                   left join lateral (select y.id, y.interesse from respostas y
                                       where y.toque_id = x.toque_id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana'
                                         and y.recebida_em >= x.recebida_em
                                       order by y.recebida_em desc, y.id desc limit 1) m on true
                  where x.inscricao_id = vi.id and x.excluido_em is null and x.fonte = c_origem
                    and exists (select 1 from respostas y where y.inscricao_id = vi.id and y.excluido_em is null and y.fonte = 'central' and y.tipo = 'humana') loop
          if q.interesse = 'nao' and q.la is null then
            n := jsonb_set(n, '{nao_quero_mantido}', to_jsonb((n->>'nao_quero_mantido')::int + 1)); continue;
          end if;
          n := jsonb_set(n, '{respostas_trocadas}', to_jsonb((n->>'respostas_trocadas')::int + 1));
          continue when v_conferir;
          if q.interesse = 'nao' and q.interesse_la is distinct from 'interessado' then
            update respostas set interesse = 'nao' where id = q.la;
          end if;
          -- o apagar vira marcação (fn_excluir_como_marcacao)
          delete from respostas where id = q.id;
        end loop;
        continue;
      end if;
      -- alguém de mesmo nome sem perfil na cadência pode ser a mesma pessoa: não cria outra, e avisa se já criou
      if exists (select 1 from inscricoes i where i.cadencia_id = cfg.cadencia_id and i.excluido_em is null
                  and i.pessoa_id is null and starts_with(i.chave_contato, 'nome:' || lower(vp.nome) || '|')) then
        n := jsonb_set(n, '{mesmo_nome_sem_perfil}', to_jsonb((n->>'mesmo_nome_sem_perfil')::int + 1));
        continue when not v_tem_insc;
      end if;

      -- o andamento
      v_and := fila_chave(r#>>'{campos,andamento}');
      v_situacao := case v_and when 'enviado' then 'Em trabalho' when 'semresposta' then 'Em trabalho'
                               when 'respondeu' then 'Em trabalho' when 'reuniao' then 'Reunião marcada'
                               when 'cortado' then 'Retirar da cadência' end;
      if v_and in ('', 'afazer') or v_and like 'aguardando%' then
        n := jsonb_set(n, array[case when v_and = '' then 'sem_andamento' else 'a_fazer' end],
               to_jsonb((n->>case when v_and = '' then 'sem_andamento' else 'a_fazer' end)::int + 1));
        if v_tem_insc then
          n := jsonb_set(n, '{andamento_voltou}', to_jsonb((n->>'andamento_voltou')::int + 1));
        elsif btrim(coalesce(r#>>'{campos,primeiro_toque}', '')) <> ''
           or exists (select 1 from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o where o.tipo = 'toque') then
          n := jsonb_set(n, '{andamento_por_preencher}', to_jsonb((n->>'andamento_por_preencher')::int + 1));
        end if;
        continue;
      end if;
      if v_situacao is null then
        n := jsonb_set(n, '{andamento_desconhecido}', to_jsonb((n->>'andamento_desconhecido')::int + 1)); continue;
      end if;
      -- opt-out, exclusão, bloqueio no histórico ou "não quero": nada novo entra para ela
      if v_id = any (v_bloqueadas) then n := jsonb_set(n, '{bloqueada}', to_jsonb((n->>'bloqueada')::int + 1)); continue; end if;

      -- as linhas da observação
      select n || jsonb_build_object(
               'toques_parecidos', (n->>'toques_parecidos')::int + count(*) filter (where o.tipo = 'parecido'),
               'data_invalida', (n->>'data_invalida')::int + count(*) filter (where o.tipo = 'data_invalida'),
               'toque_repetido', (n->>'toque_repetido')::int + count(*) filter (where o.tipo = 'toque')
                                 - count(distinct o.toque_n) filter (where o.tipo = 'toque')),
             min(o.dia) filter (where o.tipo = 'toque')
        into n, v_primeiro
        from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o;
      if v_primeiro is not null and btrim(coalesce(r#>>'{campos,primeiro_toque}', '')) <> ''
         and btrim(r#>>'{campos,primeiro_toque}') is distinct from to_char(v_primeiro, 'DD/MM/YYYY') then
        n := jsonb_set(n, '{data_1o_toque_diverge}', to_jsonb((n->>'data_1o_toque_diverge')::int + 1));
      end if;

      if not v_tem_insc then
        select count(*), min(o.dia) into v_n, v_primeiro from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o
         where o.tipo = 'toque' and o.dia >= v_hoje - c_prazo_dias;
        if v_n = 0 then
          if exists (select 1 from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o where o.tipo = 'toque') then
            n := jsonb_set(n, '{data_antiga}', to_jsonb((n->>'data_antiga')::int + 1));
          end if;
          n := jsonb_set(n, array[case when v_and = 'cortado' then 'cortado_sem_toque' else 'sem_toque_reconhecido' end],
                 to_jsonb((n->>case when v_and = 'cortado' then 'cortado_sem_toque' else 'sem_toque_reconhecido' end)::int + 1));
          continue;
        end if;
        -- sem o perfil público, a chave ainda vai mudar (a coleta do S01 troca "salesnav:" por "linkedin:"), e a Copies
        -- criaria outra inscrição da mesma pessoa, com os toques de novo
        if not starts_with(vp.chave, 'linkedin:') then
          n := jsonb_set(n, '{sem_perfil_publico}', to_jsonb((n->>'sem_perfil_publico')::int + 1)); continue;
        end if;
      end if;

      -- o sinal da pessoa: o mais recente
      v_sinal := null; v_sinal_empresa := null;
      if cfg.codigo_sinal is not null then
        select s.id, s.empresa_id into v_sinal, v_sinal_empresa from sinais s
         where s.pessoa_id = v_id and s.codigo_sinal = cfg.codigo_sinal and s.excluido_em is null
         order by s.criado_em desc, s.id desc limit 1;
        if v_sinal is null then n := jsonb_set(n, '{sem_sinal}', to_jsonb((n->>'sem_sinal')::int + 1)); end if;
      end if;

      -- a inscrição
      v_ins := vi.id;
      if not v_tem_insc then
        v_ins := null;
        n := jsonb_set(n, '{inscricoes_novas}', to_jsonb((n->>'inscricoes_novas')::int + 1));
        if not v_conferir then
          insert into inscricoes (cadencia_id, pessoa_id, empresa_id, chave_contato, andamento, entrou_em, fonte, fonte_ref, carga_id)
          values (cfg.cadencia_id, v_id, coalesce(v_sinal_empresa, vp.empresa_id), vp.chave, v_situacao, v_primeiro, c_origem, p_aba, p_carga_id)
          returning id into v_ins;
        end if;
      elsif vi.andamento is distinct from v_situacao
        -- a reunião que alguém já marcou como realizada não volta para marcada
        and not (v_and = 'reuniao' and vi.andamento like 'Reunião%') then
        n := jsonb_set(n, '{inscricoes_alteradas}', to_jsonb((n->>'inscricoes_alteradas')::int + 1));
        if not v_conferir then
          update inscricoes set andamento = v_situacao, carga_id = p_carga_id where id = vi.id;
        end if;
      end if;

      -- os toques: a primeira linha de cada um
      v_ult_ordem := null; v_ult_dia := null; v_ult_n := null; v_ult_toque := null;
      for q in select distinct on (o.toque_n) o.* from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o
                where o.tipo = 'toque' order by o.toque_n, o.ordem loop
        select * into vt from toques where inscricao_id = v_ins and toque_n = q.toque_n;
        if not found then
          if q.dia < v_hoje - c_prazo_dias then n := jsonb_set(n, '{data_antiga}', to_jsonb((n->>'data_antiga')::int + 1)); continue; end if;
          n := jsonb_set(n, '{toques_novos}', to_jsonb((n->>'toques_novos')::int + 1));
          if not v_conferir then
            insert into toques (inscricao_id, toque_n, nome, canal, envio, enviado_em, sinal_id, fonte, fonte_ref, carga_id)
            values (v_ins, q.toque_n, q.rotulo, q.canal, 'enviado', q.dia::timestamp at time zone 'America/Sao_Paulo', v_sinal,
                    c_origem, p_aba, p_carga_id)
            returning * into vt;
          end if;
        elsif vt.excluido_em is not null then
          n := jsonb_set(n, '{toque_excluido}', to_jsonb((n->>'toque_excluido')::int + 1)); continue;
        -- só dia e mês: o texto não tem o ano, e o do toque gravado é o certo
        elsif to_char(vt.enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') is distinct from to_char(q.dia, 'DD/MM')
           or (vt.sinal_id is null and v_sinal is not null) then
          if q.dia < v_hoje - c_prazo_dias then n := jsonb_set(n, '{data_antiga}', to_jsonb((n->>'data_antiga')::int + 1)); continue; end if;
          n := jsonb_set(n, '{toques_alterados}', to_jsonb((n->>'toques_alterados')::int + 1));
          if not v_conferir then
            update toques set enviado_em = case when to_char(enviado_em at time zone 'America/Sao_Paulo', 'DD/MM') = to_char(q.dia, 'DD/MM')
                                                then enviado_em else q.dia::timestamp at time zone 'America/Sao_Paulo' end,
              sinal_id = coalesce(sinal_id, v_sinal), carga_id = p_carga_id
             where id = vt.id;
          end if;
        end if;
        if v_ult_dia is null or (q.dia, q.toque_n) > (v_ult_dia, v_ult_n) then
          v_ult_dia := q.dia; v_ult_n := q.toque_n; v_ult_ordem := q.ordem; v_ult_toque := vt.id;
        end if;
      end loop;
      if v_tem_insc then
        select count(*) into v_n from toques t where t.inscricao_id = vi.id and t.excluido_em is null and t.fonte = c_origem
           and not exists (select 1 from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o
                            where o.tipo = 'toque' and o.toque_n = t.toque_n);
        n := jsonb_set(n, '{toque_sumiu_do_texto}', to_jsonb((n->>'toque_sumiu_do_texto')::int + v_n));
      end if;

      -- a primeira linha datada depois do último toque
      select o.dia into v_resp_dia from fila_le_observacao(r#>>'{campos,observacao}', cfg.passos, v_hoje) o
       where o.tipo in ('outra', 'parecido') and o.dia is not null and o.ordem > v_ult_ordem and o.dia >= v_ult_dia
       order by o.ordem limit 1;
      -- a resposta: uma por inscrição, e a que alguém excluiu não volta
      v_tem_resp := exists (select 1 from respostas x where x.inscricao_id = v_ins
                             and ((x.excluido_em is null and x.tipo = 'humana') or x.fonte = c_origem));
      if v_and in ('respondeu', 'reuniao') and not v_tem_resp then
        n := jsonb_set(n, '{respostas_novas}', to_jsonb((n->>'respostas_novas')::int + 1));
        if v_resp_dia is null then n := jsonb_set(n, '{resposta_sem_data}', to_jsonb((n->>'resposta_sem_data')::int + 1)); end if;
        if not v_conferir then
          insert into respostas (inscricao_id, toque_id, recebida_em, tipo, resumo, fonte, fonte_ref, carga_id)
          values (v_ins, v_ult_toque, v_resp_dia::timestamp at time zone 'America/Sao_Paulo', 'humana',
                  'Respondeu (anotado na fila; o texto fica na planilha)', c_origem, p_aba, p_carga_id);
        end if;
      elsif v_and in ('respondeu', 'reuniao') and v_resp_dia is not null then
        -- a data que faltava e alguém anotou depois. Com um toque mais novo no meio, a linha datada pode ser de outra conversa
        select count(*) into v_n from respostas x
         where x.inscricao_id = v_ins and x.toque_id = v_ult_toque and x.fonte = c_origem and x.excluido_em is null and x.recebida_em is null;
        n := jsonb_set(n, '{respostas_com_data}', to_jsonb((n->>'respostas_com_data')::int + v_n));
        if v_n > 0 and not v_conferir then
          update respostas set recebida_em = v_resp_dia::timestamp at time zone 'America/Sao_Paulo', carga_id = p_carga_id
           where inscricao_id = v_ins and toque_id = v_ult_toque and fonte = c_origem and excluido_em is null and recebida_em is null;
        end if;
      elsif v_and = 'cortado' and v_resp_dia is not null and not v_tem_resp then
        n := jsonb_set(n, '{cortado_a_conferir}', to_jsonb((n->>'cortado_a_conferir')::int + 1));
      end if;
    exception when others then
      -- o bloco desfez o que esta linha gravou; as contagens dela também voltam. A mensagem não sai: pode ter dado da linha
      n := jsonb_set(n_antes, '{erro_na_linha}', to_jsonb((n_antes->>'erro_na_linha')::int + 1)); ids := ids_antes;
      avisos := avisos || jsonb_build_object('tipo', 'erro_na_linha', 'aba', p_aba, 'id', v_id, 'codigo', sqlstate);
    end;
  end loop;

  select count(*) into v_n from inscricoes i
   where i.cadencia_id = cfg.cadencia_id and i.excluido_em is null and i.fonte = c_origem and i.fonte_ref = p_aba
     and not (i.pessoa_id = any (v_vistos));
  n := jsonb_set(n, '{fora_da_aba}', to_jsonb(v_n));

  -- a fila não lê o texto: a resposta entra sem interesse, e até alguém classificar a pessoa que recusou não fica bloqueada
  -- (cockpit.pessoas_bloqueadas() só olha interesse = 'nao'). Conta todas as que esperam, não só as de hoje, e avisa
  select count(*) into v_n from respostas x join inscricoes i on i.id = x.inscricao_id
   where x.fonte = c_origem and x.fonte_ref = p_aba and x.interesse is null and x.excluido_em is null and i.excluido_em is null;
  if v_conferir then v_n := v_n + (n->>'respostas_novas')::int; end if;
  if v_n > 0 then
    n := jsonb_set(n, '{resposta_a_classificar}', to_jsonb(v_n));
    avisos := avisos || jsonb_build_object('tipo', 'resposta_a_classificar', 'aba', p_aba, 'quantas', v_n);
  end if;
  -- cortado com anotação depois do último toque: se foi recusa, ninguém registrou, e a pessoa não está bloqueada
  if (n->>'cortado_a_conferir')::int > 0 then
    avisos := avisos || jsonb_build_object('tipo', 'cortado_a_conferir', 'aba', p_aba, 'quantas', (n->>'cortado_a_conferir')::int);
  end if;

  -- as contagens ficam na carga do dia: o registro do Apps Script ninguém lê todo dia. A situação da carga não muda
  if p_carga_id is not null and not p_conferir then
    update cargas set resumo = jsonb_set(coalesce(resumo, '{}'::jsonb), '{filas}',
             coalesce(resumo->'filas', '{}'::jsonb) || jsonb_build_object(p_aba, jsonb_build_object('gravou', not v_conferir, 'contagens', n)))
     where id = p_carga_id;
  end if;
  return jsonb_build_object('aba', p_aba, 'conferir', v_conferir, 'ligada', cfg.ligada, 'contagens', n, 'avisos', avisos,
                            'ids', case when v_conferir then '[]'::jsonb else ids end);
end $$;

comment on function banco_central.fila_grava_cadencia(text, jsonb, bigint, boolean) is
  'Grava uma aba de fila do tipo cadencia (abas_fila): cada linha com toque anotado vira inscrição, toques com sinal_id e resposta, com origem central_fila. Não toca em quem já está na cadência por outra origem, não apaga nada e não guarda o texto da observação. Com p_conferir, ou com a aba desligada, só conta (MOT-560).';

revoke all on function banco_central.fila_chave(text) from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_le_observacao(text, jsonb, date) from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_grava_cadencia(text, jsonb, bigint, boolean) from public, anon, authenticated, service_role;

-- 4. A aba "Fila | Sinais CMO", desligada ----------------------------------------------------------------------------

-- Os números são os da cadência: 1 a 4 são as copies dela, e o convite de conexão é o toque 0, como nos já gravados.
do $$
declare n int;
begin
  insert into banco_central.abas_fila (aba, tipo, cadencia_id, codigo_sinal, passos, ligada, observacao)
  select 'Fila | Sinais CMO', 'cadencia', c.id, 'S01',
         '[{"rotulo": "Convite de conexão", "toque_n": 0, "canal": "LinkedIn"},
           {"rotulo": "LinkedIn 1", "toque_n": 1, "canal": "LinkedIn"},
           {"rotulo": "E-mail 1", "toque_n": 2, "canal": "E-mail"},
           {"rotulo": "LinkedIn 2", "toque_n": 3, "canal": "LinkedIn"},
           {"rotulo": "E-mail 2", "toque_n": 4, "canal": "E-mail"}]'::jsonb,
         false, 'Fila do S01. Do time: andamento, data do 1º toque e observação. Nasce desligada: ligar depois da conferência.'
    from banco_central.cadencias c join banco_central.estrategias e on e.id = c.estrategia_id
   where e.codigo = 'sinais_novas_liderancas_marketing' and c.codigo = 'principal'
     and c.excluido_em is null and e.excluido_em is null;
  get diagnostics n = row_count;
  if n = 0 and exists (select 1 from banco_central.estrategias) then
    raise exception 'repositorio_20: não achei a cadência principal do S01; nada foi mudado';
  elsif n = 0 then
    raise notice 'repositorio_20: banco sem nenhuma estratégia (banco de ensaio); a aba não foi cadastrada';
  end if;
end $$;

-- 5. Quem já recebeu toque pela planilha não é mais elegível --------------------------------------------------------

-- A visão barra quem foi abordado nos últimos 180 dias, menos quando o toque é do próprio sinal: ela supõe que o sinal
-- enviado vira 'enviado', o que só acontece no fluxo formal (rascunho aprovado e sinal_marca_enviado). O toque feito à mão
-- deixa o sinal como estava, e com o sinal_id preenchido a pessoa já abordada voltaria para a lista. Então:
--   - o toque que veio da planilha (origem 'central' ou 'central_fila') barra sempre, também com o sinal aprovado depois;
--   - o de outra origem, do próprio sinal, só não barra com o sinal 'aprovado': no fluxo formal ele é criado antes de a
--     sinal_marca_enviado conferir o bloqueio e marcar o envio.
do $$
declare
  d text := pg_get_viewdef('banco_central.v_s01_avaliacao'::regclass);
  c_trocas constant text[] := array[
    'tq.sinal_id',
    'CASE WHEN tq.fonte = ANY (ARRAY[''central''::text, ''central_fila''::text]) THEN NULL::bigint ELSE tq.sinal_id END',
    '(a.sinal_id IS DISTINCT FROM s.id)',
    '((a.sinal_id IS DISTINCT FROM s.id) OR (s.situacao <> ''aprovado''::text))'];
  n int;
begin
  for i in 1..array_length(c_trocas, 1) by 2 loop
    n := (length(d) - length(replace(d, c_trocas[i], ''))) / length(c_trocas[i]);
    if n <> 1 then
      raise exception 'repositorio_20: o trecho "%" da v_s01_avaliacao aparece % vez(es), esperado 1; nada foi mudado', c_trocas[i], n;
    end if;
    d := replace(d, c_trocas[i], c_trocas[i + 1]);
  end loop;
  execute 'create or replace view banco_central.v_s01_avaliacao with (security_invoker = true) as ' || d;
end $$;
