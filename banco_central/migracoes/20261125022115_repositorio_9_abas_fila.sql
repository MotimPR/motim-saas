-- Repositório do outbound, parte 9: abas [Fila] da Central de Controle (decisões do growth em 24/11/2026).
-- Nome no Supabase: repositorio_9_abas_fila
--
-- Uma aba [Fila] mistura colunas do time e colunas das rotinas (Cowork, crawler, cargas):
--   - o nome da aba começa com "[Fila] "; uma aba "[Base] " é só leitura do banco e nunca volta para ele;
--   - na linha 2, o cabeçalho das colunas das rotinas termina com "(rotina)"; as colunas sem a marca são
--     do time, e a coluna "ID no banco central" liga a linha à pessoa;
--   - a cópia diária manda de volta só o id e as colunas do time; o banco grava só a célula que mudou, e a
--     auditoria guarda o valor anterior (sem tabela de versões);
--   - depois da cópia, o banco devolve as linhas da visão da aba, e o Apps Script regrava só as colunas
--     (rotina). Pessoa nova entra no fim da aba; pessoa que saiu fica, com o motivo marcado.
-- A primeira aba é a [Fila] Direito USP, que passa a ser o único lugar onde o CEO marca seleção, relação,
-- comentário e onda dos ex-alunos (a planilha própria dele deixa de ser lida). A coluna livre
-- "Observação do time" entra no fim da aba.
--
-- O que não faz: não envia nada, não apaga linha e não grava coluna das rotinas a partir da planilha.

-- 1. Coluna livre do time ------------------------------------------------------------

alter table banco_central.selecao_campanha add column observacao_time text;
comment on column banco_central.selecao_campanha.observacao_time is 'Coluna livre "Observação do time" da aba [Fila] da lista, escrita por qualquer pessoa do time.';

-- 2. Cadastro das abas [Fila] -----------------------------------------------------

create table banco_central.abas_fila (
  aba text primary key check (aba like '[Fila] %'),
  lista_id bigint not null references banco_central.listas(id),
  visao text not null check (visao ~ '^[a-z_][a-z0-9_]*$'),
  coluna_id text not null default 'ID no banco central',
  observacao text,
  criada_em timestamptz not null default now()
);
alter table banco_central.abas_fila enable row level security;
comment on table banco_central.abas_fila is 'Abas [Fila] da Central de Controle: a lista de cada uma e a visão que entrega as linhas na ordem das colunas da aba (a última coluna da visão é a coluna livre do time; a coluna_id liga a linha à pessoa).';

-- 3. Visão da [Fila] Direito USP: as 78 colunas da aba e a coluna livre do time ------

create view banco_central.v_fila_direito_usp_aba with (security_invoker = true) as
select v.ordem,
       nullif(v.linha ->> 77, '')::bigint as pessoa_id,
       v.linha || jsonb_build_array(coalesce(sc.observacao_time, '')) as linha
from banco_central.v_aba_usp_novembro v
left join banco_central.selecao_campanha sc
       on sc.pessoa_id = nullif(v.linha ->> 77, '')::bigint and sc.lista_id = 9;
comment on view banco_central.v_fila_direito_usp_aba is 'Linhas da aba [Fila] Direito USP: as 78 colunas da v_aba_usp_novembro (A a BZ, a BZ é o id da pessoa) e a coluna CA, "Observação do time".';

insert into banco_central.abas_fila (aba, lista_id, visao, observacao)
values ('[Fila] Direito USP', 9, 'v_fila_direito_usp_aba',
        'Ex-alunos de Direito da USP. Colunas do time: seleção, relação, comentário e onda do CEO, e a observação do time.');

-- 4. Gravação das colunas do time ------------------------------------------------

-- p_linhas: [{ "id": "745", "campos": { "<cabeçalho da coluna>": "<valor>", ... } }, ...]
-- O cabeçalho decide o campo pelo começo do texto: Seleção, Relação, Comentário, Onda, Observação do time.
-- Os textos livres são comparados sem os espaços das pontas: espaço sobrando não conta como mudança.
-- Só os campos presentes são tocados; célula vazia limpa o campo; valor fora do vocabulário vira aviso e não
-- muda nada. Com p_conferir, só conta e lista as diferenças, sem gravar.
create function banco_central.fila_grava_time(p_aba text, p_linhas jsonb, p_carga_id bigint default null, p_conferir boolean default false)
returns jsonb
language plpgsql set search_path = banco_central, pg_temp as $$
declare
  cfg banco_central.abas_fila%rowtype;
  r jsonb; c record; v_id bigint; lk text; v text; x text;
  t_sel boolean; t_rel boolean; t_com boolean; t_onda boolean; t_obs boolean;
  v_sel text; v_rel text; v_com text; v_onda text; v_obs text;
  sc banco_central.selecao_campanha%rowtype; v_rel_atual text; tem_sc boolean;
  n jsonb := jsonb_build_object('linhas', 0, 'sem_id', 0, 'id_desconhecido', 0, 'selecao', 0, 'relacao', 0,
                                'comentario', 0, 'onda', 0, 'observacao', 0);
  avisos jsonb := '[]'::jsonb; exemplos jsonb := '[]'::jsonb; mudou boolean;
begin
  select * into cfg from banco_central.abas_fila where aba = p_aba;
  if not found then raise exception 'a aba % não é uma aba [Fila] cadastrada', p_aba; end if;
  if not p_conferir then
    perform set_config('app.usuario', 'cópia diária da Central (' || p_aba || ')', true);
    perform set_config('app.origem', 'copia_diaria_fila', true);
    if p_carga_id is not null then perform set_config('app.carga_id', p_carga_id::text, true); end if;
  end if;

  for r in select * from jsonb_array_elements(coalesce(p_linhas, '[]'::jsonb)) loop
    n := jsonb_set(n, '{linhas}', to_jsonb((n->>'linhas')::int + 1));
    if coalesce(r->>'id', '') !~ '^[0-9]+$' then
      n := jsonb_set(n, '{sem_id}', to_jsonb((n->>'sem_id')::int + 1)); continue;
    end if;
    v_id := (r->>'id')::bigint;
    if not exists (select 1 from banco_central.pessoas where id = v_id) then
      n := jsonb_set(n, '{id_desconhecido}', to_jsonb((n->>'id_desconhecido')::int + 1)); continue;
    end if;

    t_sel := false; t_rel := false; t_com := false; t_onda := false; t_obs := false;
    v_sel := null; v_rel := null; v_com := null; v_onda := null; v_obs := null;
    for c in select key, nullif(btrim(value), '') as val from jsonb_each_text(coalesce(r->'campos', '{}'::jsonb)) loop
      lk := lower(btrim(c.key)); v := c.val; x := lower(coalesce(v, ''));
      if lk like 'seleção%' or lk like 'selecao%' then
        if v is null or x in ('entra', 'talvez', 'não', 'nao') then
          t_sel := true; v_sel := case x when 'entra' then 'entra' when 'talvez' then 'talvez' when '' then null else 'nao' end;
        else avisos := avisos || jsonb_build_object('tipo', 'valor_invalido', 'aba', p_aba, 'id', v_id, 'coluna', 'seleção'); end if;
      elsif lk like 'relação%' or lk like 'relacao%' then
        v_rel := case x when '' then null when 'conhecido' then 'conhecido'
                        when 'conexão fria' then 'conexao_fria' when 'conexao fria' then 'conexao_fria'
                        when 'intermediário' then 'conexao_fria' when 'intermediario' then 'conexao_fria'
                        when 'desconhecido' then 'desconhecido' when 'dúvida' then 'duvida' when 'duvida' then 'duvida'
                        when 'próximo demais' then 'proximo_demais' when 'proximo demais' then 'proximo_demais' else '?' end;
        if v_rel = '?' then
          v_rel := null;
          avisos := avisos || jsonb_build_object('tipo', 'valor_invalido', 'aba', p_aba, 'id', v_id, 'coluna', 'relação');
        else t_rel := true; end if;
      elsif lk like 'comentário%' or lk like 'comentario%' then
        t_com := true; v_com := v;
      elsif lk like 'onda%' then
        v_onda := case x when '' then null when 'v0' then 'V0' when 'v1' then 'V1'
                         when 'segunda onda' then 'segunda_onda' when 'segunda_onda' then 'segunda_onda' else '?' end;
        if v_onda = '?' then
          v_onda := null;
          avisos := avisos || jsonb_build_object('tipo', 'valor_invalido', 'aba', p_aba, 'id', v_id, 'coluna', 'onda');
        else t_onda := true; end if;
      elsif lk like 'observação do time%' or lk like 'observacao do time%' then
        t_obs := true; v_obs := v;
      end if;
    end loop;

    select * into sc from banco_central.selecao_campanha where pessoa_id = v_id and lista_id = cfg.lista_id;
    tem_sc := found;
    select rc.relacao into v_rel_atual from banco_central.relacao_ceo rc where rc.pessoa_id = v_id;

    mudou := false;
    if t_sel and v_sel is distinct from sc.selecao then n := jsonb_set(n, '{selecao}', to_jsonb((n->>'selecao')::int + 1)); mudou := true; end if;
    if t_com and v_com is distinct from nullif(btrim(sc.comentario), '') then n := jsonb_set(n, '{comentario}', to_jsonb((n->>'comentario')::int + 1)); mudou := true; end if;
    if t_onda and v_onda is distinct from sc.onda then n := jsonb_set(n, '{onda}', to_jsonb((n->>'onda')::int + 1)); mudou := true; end if;
    if t_obs and v_obs is distinct from nullif(btrim(sc.observacao_time), '') then n := jsonb_set(n, '{observacao}', to_jsonb((n->>'observacao')::int + 1)); mudou := true; end if;
    if t_rel and v_rel is distinct from v_rel_atual then n := jsonb_set(n, '{relacao}', to_jsonb((n->>'relacao')::int + 1)); mudou := true; end if;

    if mudou and p_conferir and jsonb_array_length(exemplos) < 20 then exemplos := exemplos || to_jsonb(v_id); end if;
    continue when p_conferir or not mudou;

    -- seleção, comentário, onda e observação: uma linha por pessoa e lista
    if (t_sel and v_sel is distinct from sc.selecao) or (t_com and v_com is distinct from nullif(btrim(sc.comentario), ''))
       or (t_onda and v_onda is distinct from sc.onda) or (t_obs and v_obs is distinct from nullif(btrim(sc.observacao_time), '')) then
      if tem_sc then
        update banco_central.selecao_campanha set
          selecao = case when t_sel then v_sel else selecao end,
          comentario = case when t_com then v_com else comentario end,
          onda = case when t_onda then v_onda else onda end,
          observacao_time = case when t_obs then v_obs else observacao_time end,
          fonte = 'central_fila', marcado_em = now()
        where pessoa_id = v_id and lista_id = cfg.lista_id;
      else
        insert into banco_central.selecao_campanha (pessoa_id, lista_id, selecao, comentario, onda, observacao_time, fonte)
        values (v_id, cfg.lista_id, case when t_sel then v_sel end, case when t_com then v_com end,
                case when t_onda then v_onda end, case when t_obs then v_obs end, 'central_fila');
      end if;
    end if;

    -- relação com o CEO
    if t_rel and v_rel is distinct from v_rel_atual then
      insert into banco_central.relacao_ceo as rc (pessoa_id, relacao, fonte, relacao_fonte, relacao_em)
      values (v_id, v_rel, 'central_fila', 'central_fila', now())
      on conflict (pessoa_id) do update set relacao = excluded.relacao, relacao_fonte = 'central_fila',
        relacao_em = now(), atualizado_em = now();
    end if;
  end loop;

  return jsonb_build_object('aba', p_aba, 'conferir', p_conferir, 'contagens', n, 'avisos', avisos)
         || case when p_conferir then jsonb_build_object('exemplos_ids', exemplos) else '{}'::jsonb end;
end $$;

comment on function banco_central.fila_grava_time(text, jsonb, bigint, boolean) is 'Grava as colunas do time de uma aba [Fila] (seleção, relação, comentário e onda do CEO, e a observação do time), só quando a célula mudou. Célula vazia limpa o campo; valor fora do vocabulário vira aviso e não muda nada. Com p_conferir, só conta as diferenças, sem gravar.';

-- 5. Linhas de uma aba [Fila] -------------------------------------------------

create function banco_central.fila_linhas(p_aba text)
returns jsonb
language plpgsql stable set search_path = banco_central, pg_temp as $$
declare cfg banco_central.abas_fila%rowtype; res jsonb;
begin
  select * into cfg from banco_central.abas_fila where aba = p_aba;
  if not found then raise exception 'a aba % não é uma aba [Fila] cadastrada', p_aba; end if;
  execute format('select coalesce(jsonb_agg(linha order by ordem), ''[]''::jsonb) from banco_central.%I', cfg.visao) into res;
  return res;
end $$;

comment on function banco_central.fila_linhas(text) is 'As linhas de uma aba [Fila], na ordem da visão cadastrada em abas_fila, como listas de textos na ordem das colunas da aba.';

revoke all on table banco_central.abas_fila from public, anon, authenticated, service_role;
revoke all on table banco_central.v_fila_direito_usp_aba from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_grava_time(text, jsonb, bigint, boolean) from public, anon, authenticated, service_role;
revoke all on function banco_central.fila_linhas(text) from public, anon, authenticated, service_role;
