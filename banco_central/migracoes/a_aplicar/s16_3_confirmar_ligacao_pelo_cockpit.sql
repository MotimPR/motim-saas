-- S16, vagas: a pessoa confirma ou recusa, pelo app, a ligação entre a conta e o endereço dela numa fonte de vagas
-- (MOT-581, etapa 4 do S16, épico MOT-408).
-- Nome no Supabase: s16_3_confirmar_ligacao_pelo_cockpit. Vem depois da s16_1_vaga_como_sinal. Não depende da s16_2, que
-- só regrava a carga e a rotina de vencimento, nem de outra migração que ainda esteja em a_aplicar/.
--
-- Por quê: a s16_1 guarda em banco_central.s16_ligacoes o par conta e endereço na fonte, e só o par confirmado por uma
-- pessoa deixa a vaga virar sinal. A função que grava a decisão (banco_central.s16_decide_ligacao) existe, mas ninguém do
-- app pode executá-la, e ela recebe quem decidiu como parâmetro. Esta migração cria a rota do app: quem decide é a pessoa
-- do login, nunca um parâmetro.
--
-- O que cria:
--   banco_central.s16_quem_decide_ligacao     a lista de quem pode decidir, por pessoa. Uma tabela, que nasce vazia.
--   cockpit.pode_decidir_ligacao_de_vagas()   a regra de quem decide. Um lugar só, usado pelas duas de baixo; ninguém a
--                                             executa de fora.
--   cockpit.ler_ligacoes_de_vagas(p_situacao) as ligações de uma situação (padrão: a_confirmar), em JSON. Só lê.
--   cockpit.decidir_ligacao_de_vagas(p_id, p_decisao, p_situacao_lida, p_observacao)
--                                             grava a decisão e devolve o id da ligação.
-- As três funções ficam no esquema cockpit, que já está exposto na API (o padrão é o da cockpit.ler_sinais() e das
-- escritas da cockpit_8). As três têm a configuração igual à das funções mais novas. Nenhuma visão, política ou grant de tabela. Nada do que já existe no banco_central muda.
--
-- Quem lê: todo membro do SaaS (saas.e_membro()).
-- Quem decide: quem é membro e está na lista (decisão do growth de 25/12/2026, no MOT-581: são pessoas escolhidas, e o
-- resto do time só vê). O papel de saas.membros não entra na conta: administrador do SaaS que não está na lista não
-- decide, e quem está na lista decide sem ter linha em saas.membros.
--
-- A lista. Uma linha por pessoa, pelo e-mail do login, em minúsculas. RLS ligada e forçada, sem política e sem grant:
-- ninguém do app lê nem escreve, e nenhuma função desta migração grava nela. Quem põe e tira gente é quem aplica as
-- migrações, por SQL, com a autorização do growth. O repositório é público: nenhum nome ou e-mail entra aqui, e com a
-- lista vazia ninguém decide. Tirar alguém é apagar a linha, que vira marcação (excluido_em), como no resto do
-- banco_central: a pessoa deixa de decidir na hora, e a história fica. Pôr e tirar ficam na auditoria, com quem fez.
-- "Na hora" tem um limite dito: a escrita confere a regra na entrada e de novo com as travas na mão, logo antes de
-- gravar. A saída que entra depois dessa segunda conferência vale da decisão seguinte em diante.
-- O e-mail fora do domínio do SaaS, de conta banida ou de membro desativado pode até estar na lista: não decide, porque
-- a regra pede as duas coisas.
--
-- A leitura. Devolve uma linha com um JSON, ou zero linhas para quem não é membro. O que sai, e nada além (o ensaio
-- confere as chaves e põe uma frase-sentinela em toda outra coluna de texto lida):
--   versao ('ligacoes_de_vagas_1'), situacao (a pedida), teto (200);
--   pode_decidir: se quem está logado pode gravar decisão, para a tela mostrar ou esconder os botões. É só aviso: quem
--   barra é a escrita;
--   contagens: a_confirmar, confirmada, recusada (todas as ligações não excluídas, não só as 200 da lista);
--   ligacoes, até 200: id, empresa e dominio (da conta), fonte, endereco (o da conta na fonte), pagina (o link da
--   empresa na fonte, montado do endereço), nome_na_fonte, motivo (por que o par foi apontado), desde (o dia em que
--   foi apontado), decidida_em (o dia), observacao e confirmada_para: quando o mesmo endereço já está confirmado em
--   outra ligação, o id dela e o nome da conta, porque um endereço é de uma conta só e a pessoa precisa recusar aquela
--   antes de confirmar esta. Campo vazio sai null. Quem decidiu não sai. Os dias são os de São Paulo.
-- Ordem: a confirmar, pelo endereço (as contas parecidas com o mesmo endereço ficam juntas) e pelo nome da conta; as
-- decididas, da mais recente para a mais antiga.
--
-- A escrita. Passos, nesta ordem: quem pode, os valores, as travas, quem pode de novo, o estado, a gravação.
--   - quem decidiu é o e-mail do login (auth.users pelo auth.uid()), que vai para decidida_por e para a auditoria, com a
--     origem 'cockpit'. Não há parâmetro para a pessoa, e o app.usuario posto por fora não vale;
--   - quem pode é conferido duas vezes. Na entrada, para quem não pode não chegar às travas. E depois delas, porque a
--     espera pode durar segundos: quem saiu da lista, foi desativado ou banido nesse meio recebe 42501 e nada é gravado.
--     Dessa segunda conferência até o fim da gravação não há outra (são milissegundos, ou até 3 s quando a recusa de
--     uma confirmada espera um sinal preso);
--   - desfazer é gravar a decisão contrária: recusar a confirmada (os sinais que vieram dela saem de vigor) ou confirmar
--     a recusada. A linha fica com quem fez por último e quando, e a auditoria guarda cada passo. Voltar a "a
--     confirmar" não existe na s16_decide_ligacao, e esta migração não muda isso;
--   - p_situacao_lida é a situação que a tela mostrava. Se a ligação já mudou, recusa: sem isso, o clique atrasado de
--     uma pessoa desfaria a decisão de outra, e recusar uma confirmada tira sinais de vigor. A tabela não tem coluna
--     de versão;
--   - pedir a situação em que a ligação já está é recusado: a s16_decide_ligacao voltaria calada, sem gravar a
--     observação, e a tela diria "gravado";
--   - a observação é aparada, tem até 500 caracteres e, vazia, apaga a anterior;
--   - as travas vêm na ordem da carga e da s16_decide_ligacao: primeiro a trava da carga, depois a linha. A espera por
--     cada trava acaba em 3 s (lock_timeout), antes dos 8 s que o papel authenticated tem por consulta. Vale também
--     para o sinal que a recusa de uma confirmada tira de vigor, se outra gravação o estiver segurando. Três esperas
--     longas seguidas (a carga, a linha e o sinal) passariam dos 8 s: aí quem corta é o statement_timeout do papel,
--     com 57014, e nada é gravado.
-- Erros, sempre com texto fixo, sem nada do que foi digitado:
--   42501  quem não é membro, ou é membro e não está na lista (antes de olhar qualquer valor ou ligação), e quem
--          deixou de poder enquanto esperava as travas (antes de olhar a ligação);
--   22023  decisão ou situação fora da lista, situação lida igual à decisão, observação longa demais;
--   PT503  a carga ou outra gravação segurou uma trava por mais de 3 s: nada é gravado, tentar de novo;
--   P0002  a ligação não existe ou foi excluída (a mesma recusa, de propósito);
--   PT409  a ligação mudou depois que a tela leu, ou o endereço já está confirmado em outra ligação: recarregar.
-- Fora dessa lista, o que a s16_decide_ligacao recusar sai como ela escreve (P0001). Com as conferências de cima feitas
-- sob as duas travas, não deve acontecer.

do $$
begin
  if to_regclass('banco_central.s16_ligacoes') is null
     or to_regprocedure('banco_central.s16_decide_ligacao(bigint, text, text, text)') is null
     or to_regprocedure('banco_central.s16_carga(jsonb)') is null then
    raise exception 's16_3: aplique antes a s16_1_vaga_como_sinal';
  end if;
  if to_regnamespace('cockpit') is null or to_regprocedure('saas.e_membro()') is null then
    raise exception 's16_3: faltam o esquema cockpit ou a saas.e_membro()';
  end if;
  -- as funções novas rodam como o dono: ele tem de poder executar a s16_decide_ligacao, que não tem execute para ninguém
  if (select pg_get_userbyid(f.proowner) from pg_proc f
       where f.oid = 'banco_central.s16_decide_ligacao(bigint, text, text, text)'::regprocedure) is distinct from current_user then
    raise exception 's16_3: aplique como o dono da s16_decide_ligacao, não como %', current_user;
  end if;
  -- a s16_ligacoes e a lista têm RLS forçada: sem bypassrls a leitura devolveria uma lista vazia, sem erro, e ninguém
  -- poderia decidir
  if not (select r.rolbypassrls from pg_roles r where r.rolname = current_user) then
    raise exception 's16_3: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  -- a rota nova espera a carga pela mesma trava que as duas funções da s16_1 pegam
  if exists (select 1 from pg_proc f
              where f.oid in ('banco_central.s16_decide_ligacao(bigint, text, text, text)'::regprocedure,
                              'banco_central.s16_carga(jsonb)'::regprocedure)
                and position('pg_advisory_xact_lock(hashtextextended(''s16_carga'', 0))' in f.prosrc) = 0) then
    raise exception 's16_3: a trava da carga do S16 mudou; refazer esta migração sobre a trava nova';
  end if;
end $$;

-- 1. A lista de quem decide ----------------------------------------------------------------------------------------------

create table banco_central.s16_quem_decide_ligacao (
  id bigint generated always as identity primary key,
  email text not null,
  criado_em timestamptz not null default now(),
  criado_por text not null default coalesce(nullif(current_setting('app.usuario', true), ''), session_user),
  atualizado_em timestamptz not null default now(),
  atualizado_por text,
  excluido_em timestamptz,
  excluido_por text,
  motivo_exclusao text,
  -- o e-mail como a regra compara: minúsculas, sem espaço, no formato que a saas.e_membro() aceita. O que não passa é
  -- recusado ao entrar, em vez de ficar na lista sem nunca valer
  constraint s16_quem_decide_ligacao_email_check check (email ~ '^[a-z0-9._%+-]+@[a-z0-9.-]+$')
);
-- uma linha vigente por pessoa; quem saiu pode voltar, e a linha antiga fica
create unique index s16_quem_decide_ligacao_email_key on banco_central.s16_quem_decide_ligacao (email)
  where excluido_em is null;

comment on table banco_central.s16_quem_decide_ligacao is
  'S16 (MOT-581): quem pode confirmar ou recusar a ligação entre a conta e o endereço na fonte de vagas, por pessoa, pelo e-mail do login em minúsculas. Vale junto com saas.e_membro(). Nasce vazia; quem põe e tira é quem aplica as migrações, com a autorização do growth. Tirar é apagar a linha, que vira marcação. Ninguém do app lê nem escreve.';

alter table banco_central.s16_quem_decide_ligacao enable row level security;
alter table banco_central.s16_quem_decide_ligacao force row level security;
revoke all on banco_central.s16_quem_decide_ligacao from public, anon, authenticated, service_role;
revoke all on sequence banco_central.s16_quem_decide_ligacao_id_seq from public, anon, authenticated, service_role;

create trigger c_carimbo before update on banco_central.s16_quem_decide_ligacao
  for each row execute function banco_central.fn_carimbo();
create trigger b_exclusao before delete on banco_central.s16_quem_decide_ligacao
  for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();
select banco_central.ligar_auditoria('s16_quem_decide_ligacao');

-- 2. Quem decide --------------------------------------------------------------------------------------------------------

create function cockpit.pode_decidir_ligacao_de_vagas()
returns boolean
language sql
stable
security invoker
set search_path = pg_catalog, pg_temp
as $f$
  select coalesce((select saas.e_membro()), false)
     and exists (select 1 from auth.users u join banco_central.s16_quem_decide_ligacao q on q.email = lower(u.email)
                  where u.id = (select auth.uid()) and q.excluido_em is null);
$f$;

comment on function cockpit.pode_decidir_ligacao_de_vagas() is
  'S16 (MOT-581): a conta logada pode decidir as ligações de vagas? Passa em saas.e_membro() e tem linha vigente, pelo e-mail do login, em banco_central.s16_quem_decide_ligacao. O papel de saas.membros não conta. Só as funções do Cockpit a chamam; ninguém a executa de fora.';

revoke all on function cockpit.pode_decidir_ligacao_de_vagas() from public, anon, authenticated, service_role;

-- 3. A leitura ----------------------------------------------------------------------------------------------------------

create function cockpit.ler_ligacoes_de_vagas(p_situacao text default 'a_confirmar')
returns table (ligacoes jsonb)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
set timezone = 'America/Sao_Paulo'  -- os dias que saem são os de São Paulo
as $f$
declare
  v_situacao text := coalesce(p_situacao, 'a_confirmar');
begin
  if not coalesce((select saas.e_membro()), false) then
    return;
  end if;
  if v_situacao not in ('a_confirmar', 'confirmada', 'recusada') then
    raise exception 'cockpit: situação fora da lista' using errcode = '22023';
  end if;

  return query
  with vivas as (
    select l.id, l.empresa_id, l.fonte, l.identificador, l.nome_na_fonte, l.motivo, l.situacao, l.criado_em,
           l.decidida_em, l.observacao
    from banco_central.s16_ligacoes l
    where l.excluido_em is null),
  da_vez as (
    select v.*, e.nome empresa, e.dominio,
           row_number() over (order by case when v.situacao <> 'a_confirmar' then v.decidida_em end desc nulls last,
                                       v.fonte, v.identificador, lower(btrim(e.nome)), v.id) n
    from vivas v join banco_central.empresas e on e.id = v.empresa_id
    where v.situacao = v_situacao)
  select jsonb_build_object(
    'versao', 'ligacoes_de_vagas_1',
    'situacao', v_situacao,
    'teto', 200,
    'pode_decidir', coalesce((select cockpit.pode_decidir_ligacao_de_vagas()), false),
    'contagens', (select jsonb_build_object('a_confirmar', count(*) filter (where v.situacao = 'a_confirmar'),
                                            'confirmada', count(*) filter (where v.situacao = 'confirmada'),
                                            'recusada', count(*) filter (where v.situacao = 'recusada'))
                  from vivas v),
    'ligacoes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', d.id,
               'empresa', nullif(btrim(d.empresa), ''),
               'dominio', nullif(btrim(d.dominio), ''),
               'fonte', d.fonte,
               'endereco', d.identificador,
               'pagina', case d.fonte when 'portal_solides' then 'https://' || d.identificador || '.vagas.solides.com.br/'
                                      when 'portal_site_empresa' then 'https://' || d.identificador || '/' end,
               'nome_na_fonte', nullif(btrim(d.nome_na_fonte), ''),
               'motivo', nullif(btrim(d.motivo), ''),
               'desde', d.criado_em::date,
               'decidida_em', d.decidida_em::date,
               'observacao', nullif(btrim(d.observacao, E' \t\r\n'), ''),
               'confirmada_para', (
                 select jsonb_build_object('id', o.id, 'empresa', nullif(btrim(oe.nome), ''))
                 from vivas o join banco_central.empresas oe on oe.id = o.empresa_id
                 where o.fonte = d.fonte and o.identificador = d.identificador and o.situacao = 'confirmada'
                   and o.id <> d.id))
             order by d.n)
      from da_vez d where d.n <= 200), '[]'::jsonb));
end;
$f$;

comment on function cockpit.ler_ligacoes_de_vagas(text) is
  'S16 (MOT-581), em JSON: as ligações entre conta e endereço na fonte de vagas que estão numa situação (padrão: a_confirmar; também confirmada e recusada), até 200, com a contagem de cada situação. De cada uma: id, nome e domínio da conta, fonte, endereço, link da empresa na fonte, nome na fonte, motivo, o dia em que foi apontada, o dia da decisão, a observação e, se o endereço já está confirmado em outra ligação, o id dela e o nome da conta. Não excluídas. Quem decidiu não sai. Traz também pode_decidir: se quem está logado pode gravar decisão. Devolve zero linhas para quem não passa em saas.e_membro(); situação fora da lista dá 22023. Rota de leitura do app do SaaS.';

-- Função nova nasce com execute para public: revoke de todos, e execute só para authenticated (padrão da cockpit_1).
revoke all on function cockpit.ler_ligacoes_de_vagas(text) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_ligacoes_de_vagas(text) to authenticated;

-- 4. A decisão ----------------------------------------------------------------------------------------------------------

create function cockpit.decidir_ligacao_de_vagas(p_id bigint, p_decisao text, p_situacao_lida text,
                                                 p_observacao text default null)
returns bigint
language plpgsql
volatile
security definer
set search_path = pg_catalog, pg_temp
set lock_timeout = '3s'  -- a espera pela carga, ou por outra gravação, acaba antes dos 8 s do papel authenticated
as $f$
declare
  v_observacao text := nullif(btrim(p_observacao, E' \t\r\n'), '');
  v_email text;
  v_id bigint;
  v_fonte text;
  v_identificador text;
  v_situacao text;
begin
  if not coalesce((select saas.e_membro()), false) then
    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';
  end if;
  if not coalesce((select cockpit.pode_decidir_ligacao_de_vagas()), false) then
    raise exception 'cockpit: sem permissão para decidir ligação de vagas' using errcode = '42501';
  end if;
  if p_decisao is null or p_decisao not in ('confirmada', 'recusada') then
    raise exception 'cockpit: decisão fora da lista' using errcode = '22023';
  end if;
  if p_situacao_lida is null or p_situacao_lida not in ('a_confirmar', 'confirmada', 'recusada') then
    raise exception 'cockpit: situação fora da lista' using errcode = '22023';
  end if;
  if p_situacao_lida = p_decisao then
    raise exception 'cockpit: a ligação já está nessa situação' using errcode = '22023';
  end if;
  if length(v_observacao) > 500 then
    raise exception 'cockpit: texto longo demais' using errcode = '22023';
  end if;

  -- A ordem da carga e da s16_decide_ligacao: primeiro a trava da carga, depois a linha. Daqui até o fim, a espera por
  -- qualquer trava (a da carga, a da linha, a de um sinal que a recusa tira de vigor) acaba em 3 s e sai como PT503.
  begin
    perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));
    select l.id, l.fonte, l.identificador, l.situacao into v_id, v_fonte, v_identificador, v_situacao
      from banco_central.s16_ligacoes l
     where l.id = p_id and l.excluido_em is null
       for update;
    -- Quem pode, de novo, com as travas na mão: quem deixou de poder durante a espera não grava, nem fica sabendo do
    -- estado da ligação. O e-mail do login sai da mesma consulta, para a regra e a pessoa serem da mesma leitura.
    select lower(u.email) into v_email from auth.users u
     where u.id = (select auth.uid()) and cockpit.pode_decidir_ligacao_de_vagas();
    if v_email is null then
      raise exception 'cockpit: sem permissão para decidir ligação de vagas' using errcode = '42501';
    end if;
    if v_id is null then
      raise exception 'cockpit: esta ligação não está mais disponível' using errcode = 'P0002';
    end if;
    if v_situacao is distinct from p_situacao_lida then
      raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';
    end if;
    if p_decisao = 'confirmada' and exists (
         select 1 from banco_central.s16_ligacoes o
          where o.fonte = v_fonte and o.identificador = v_identificador and o.situacao = 'confirmada'
            and o.excluido_em is null) then
      raise exception 'cockpit: este endereço já está confirmado em outra ligação' using errcode = 'PT409';
    end if;

    perform set_config('app.origem', 'cockpit', true);
    perform banco_central.s16_decide_ligacao(v_id, p_decisao, v_email, v_observacao);
  exception when lock_not_available then
    raise exception 'cockpit: outra gravação está em andamento; tente de novo' using errcode = 'PT503';
  end;
  return v_id;
end;
$f$;

comment on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) is
  'S16 (MOT-581): grava a decisão (confirmada ou recusada) de quem está logado sobre uma ligação entre conta e endereço na fonte de vagas, e devolve o id dela. Só para quem passa em cockpit.pode_decidir_ligacao_de_vagas(): membro do SaaS que está na lista. Quem decidiu é o e-mail do login; não há parâmetro para a pessoa. p_situacao_lida é a situação que a tela mostrava: se mudou, PT409. Desfazer é gravar a decisão contrária; recusar uma confirmada tira de vigor os sinais que vieram dela (banco_central.s16_decide_ligacao). Recusas, com texto fixo: 42501 (quem não pode), 22023 (valor fora do aceito), PT503 (a carga ou outra gravação segurou a trava por 3 s), P0002 (não existe ou excluída), PT409 (mudou depois da leitura, ou o endereço já está confirmado em outra ligação). Rota de escrita do app do SaaS.';

revoke all on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) from public, anon, authenticated, service_role;
grant execute on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) to authenticated;
