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
-- O que cria, no esquema cockpit, que já está exposto na API (o padrão é o da cockpit.ler_sinais() e das escritas da
-- cockpit_8). Nenhuma tabela, visão, política ou grant de tabela. Nada do banco_central muda.
--   cockpit.pode_decidir_ligacao_de_vagas()   quem lê e decide. Um lugar só, usado pelas duas de baixo; ninguém a executa
--                                             de fora.
--   cockpit.ler_ligacoes_de_vagas(p_situacao) as ligações de uma situação (padrão: a_confirmar), em JSON. Só lê.
--   cockpit.decidir_ligacao_de_vagas(p_id, p_decisao, p_situacao_lida, p_observacao)
--                                             grava a decisão e devolve o id da ligação.
--
-- Quem pode ler e decidir: quem passa em saas.e_membro() e tem linha ativa de papel 'admin' em saas.membros. É a
-- escolha mais fechada, e é a primeira regra do banco que olha o papel. Se a decisão for abrir para todo membro, muda
-- só o corpo da cockpit.pode_decidir_ligacao_de_vagas().
--
-- A leitura. Devolve uma linha com um JSON, ou zero linhas para quem não pode. O que sai, e nada além (o ensaio confere
-- as chaves e põe uma frase-sentinela em toda outra coluna de texto lida):
--   versao ('ligacoes_de_vagas_1'), situacao (a pedida), teto (200);
--   contagens: a_confirmar, confirmada, recusada (todas as ligações não excluídas, não só as 200 da lista);
--   ligacoes, até 200: id, empresa e dominio (da conta), fonte, endereco (o da conta na fonte), pagina (o link da
--   empresa na fonte, montado do endereço), nome_na_fonte, motivo (por que o par foi apontado), desde (o dia em que
--   foi apontado), decidida_em (o dia), observacao e confirmada_para: quando o mesmo endereço já está confirmado em
--   outra ligação, o id dela e o nome da conta, porque um endereço é de uma conta só e a pessoa precisa recusar aquela
--   antes de confirmar esta. Campo vazio sai null. Quem decidiu não sai. Os dias são os de São Paulo.
-- Ordem: a confirmar, pelo endereço (as contas parecidas com o mesmo endereço ficam juntas) e pelo nome da conta; as
-- decididas, da mais recente para a mais antiga.
--
-- A escrita. Passos, nesta ordem: quem pode, os valores, as travas, o estado, a gravação.
--   - quem decidiu é o e-mail do login (auth.users pelo auth.uid()), que vai para decidida_por e para a auditoria, com a
--     origem 'cockpit'. Não há parâmetro para a pessoa, e o app.usuario posto por fora não vale;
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
--   42501  quem não é membro, ou é membro e não pode decidir (antes de olhar qualquer valor ou ligação);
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
  if to_regnamespace('cockpit') is null or to_regprocedure('saas.e_membro()') is null or to_regclass('saas.membros') is null then
    raise exception 's16_3: faltam o esquema cockpit, a saas.e_membro() ou a saas.membros';
  end if;
  -- as funções novas rodam como o dono: ele tem de poder executar a s16_decide_ligacao, que não tem execute para ninguém
  if (select pg_get_userbyid(f.proowner) from pg_proc f
       where f.oid = 'banco_central.s16_decide_ligacao(bigint, text, text, text)'::regprocedure) is distinct from current_user then
    raise exception 's16_3: aplique como o dono da s16_decide_ligacao, não como %', current_user;
  end if;
  -- a s16_ligacoes tem RLS forçada: sem bypassrls a leitura devolveria uma lista vazia, sem erro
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

-- 1. Quem pode ----------------------------------------------------------------------------------------------------------

create function cockpit.pode_decidir_ligacao_de_vagas()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $f$
  select coalesce((select saas.e_membro()), false)
     and exists (select 1 from auth.users u join saas.membros m on m.email = lower(u.email)
                  where u.id = (select auth.uid()) and m.ativo and m.papel = 'admin');
$f$;

comment on function cockpit.pode_decidir_ligacao_de_vagas() is
  'S16 (MOT-581): a conta logada pode ler e decidir as ligações de vagas? Hoje: passa em saas.e_membro() e tem linha ativa de papel admin em saas.membros. Só as funções do Cockpit a chamam; ninguém a executa de fora.';

revoke all on function cockpit.pode_decidir_ligacao_de_vagas() from public, anon, authenticated, service_role;

-- 2. A leitura ----------------------------------------------------------------------------------------------------------

create function cockpit.ler_ligacoes_de_vagas(p_situacao text default 'a_confirmar')
returns table (ligacoes jsonb)
language plpgsql
stable
security definer
set search_path = ''
set timezone = 'America/Sao_Paulo'  -- os dias que saem são os de São Paulo
as $f$
declare
  v_situacao text := coalesce(p_situacao, 'a_confirmar');
begin
  if not coalesce((select cockpit.pode_decidir_ligacao_de_vagas()), false) then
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
  'S16 (MOT-581), em JSON: as ligações entre conta e endereço na fonte de vagas que estão numa situação (padrão: a_confirmar; também confirmada e recusada), até 200, com a contagem de cada situação. De cada uma: id, nome e domínio da conta, fonte, endereço, link da empresa na fonte, nome na fonte, motivo, o dia em que foi apontada, o dia da decisão, a observação e, se o endereço já está confirmado em outra ligação, o id dela e o nome da conta. Não excluídas. Quem decidiu não sai. Devolve zero linhas para quem não passa em cockpit.pode_decidir_ligacao_de_vagas(); situação fora da lista dá 22023. Rota de leitura do app do SaaS.';

-- Função nova nasce com execute para public: revoke de todos, e execute só para authenticated (padrão da cockpit_1).
revoke all on function cockpit.ler_ligacoes_de_vagas(text) from public, anon, authenticated, service_role;
grant execute on function cockpit.ler_ligacoes_de_vagas(text) to authenticated;

-- 3. A decisão ----------------------------------------------------------------------------------------------------------

create function cockpit.decidir_ligacao_de_vagas(p_id bigint, p_decisao text, p_situacao_lida text,
                                                 p_observacao text default null)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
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

    select lower(u.email) into strict v_email from auth.users u where u.id = (select auth.uid());
    perform set_config('app.origem', 'cockpit', true);
    perform banco_central.s16_decide_ligacao(v_id, p_decisao, v_email, v_observacao);
  exception when lock_not_available then
    raise exception 'cockpit: outra gravação está em andamento; tente de novo' using errcode = 'PT503';
  end;
  return v_id;
end;
$f$;

comment on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) is
  'S16 (MOT-581): grava a decisão (confirmada ou recusada) de quem está logado sobre uma ligação entre conta e endereço na fonte de vagas, e devolve o id dela. Só para quem passa em cockpit.pode_decidir_ligacao_de_vagas(). Quem decidiu é o e-mail do login; não há parâmetro para a pessoa. p_situacao_lida é a situação que a tela mostrava: se mudou, PT409. Recusar uma confirmada tira de vigor os sinais que vieram dela (banco_central.s16_decide_ligacao). Recusas, com texto fixo: 42501 (quem não pode), 22023 (valor fora do aceito), PT503 (a carga ou outra gravação segurou a trava por 3 s), P0002 (não existe ou excluída), PT409 (mudou depois da leitura, ou o endereço já está confirmado em outra ligação). Rota de escrita do app do SaaS.';

revoke all on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) from public, anon, authenticated, service_role;
grant execute on function cockpit.decidir_ligacao_de_vagas(bigint, text, text, text) to authenticated;
