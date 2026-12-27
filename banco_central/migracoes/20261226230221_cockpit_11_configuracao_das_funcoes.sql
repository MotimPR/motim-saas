-- Cockpit, Sinais e as leituras do chat: configuração das funções (épico MOT-212).
-- Nome no Supabase: cockpit_11_configuracao_das_funcoes. Vem depois da saas_chat_4 e da saas_chat_5, já conferidas em produção.
-- Deixa o search_path destas 13 funções igual ao das funções mais novas do projeto: "pg_catalog, pg_temp".
-- Só a configuração muda. Corpo, assinatura, dono, permissões e volatilidade ficam como estavam, o TimeZone da
-- cockpit.ler_sinais continua America/Sao_Paulo, e nenhuma tabela nem regra de linha é tocada.

-- 0. Travas: cada função existe, é de quem aplica, e tem o corpo e a configuração conferidos em produção em 26/12/2026 --------

do $$
declare r record; f pg_catalog.pg_proc;
begin
  for r in select v.funcao, v.corpo, v.outras::text[] outras from (values
      ('cockpit.dia_util(date)', '14e0681e28bd7e3b2a7b0e59f7fbf7b7', '{}'),
      ('cockpit.somar_dias_uteis(date,integer)', 'f35b5e202b2fce99b0289d2099b98420', '{}'),
      ('cockpit.travar_relacionamento(bigint)', '2fbc5bce2f98b6483218d64ba21c4b2d', '{}'),
      ('cockpit.gravar_relacionamento(bigint,integer,text,text,text,text,date,date)', '4cc15d1cb81cff5646d2613848d7ebe1', '{}'),
      ('cockpit.registrar_interacao(bigint,date,text,text)', 'c03fb0dcb657b6ccd555a47d6ce95431', '{}'),
      ('cockpit.ler_painel_do_dia(date)', '6e951f3a8f7a1792882e454ce4ab0afb', '{}'),
      ('cockpit.ler_fila_do_dia(date)', '1c9130bd57c640060850a53cd57ca75c', '{}'),
      ('cockpit.ler_relacionamentos(date)', 'ff4225c931107ac2a7da0b267600a687', '{}'),
      ('cockpit.ler_taxas(date)', '1add61372f012415b0ad8d2faef56eff', '{}'),
      ('cockpit.ler_sinais()', 'e5a390ce35d42713bb681a37cab05b42', '{TimeZone=America/Sao_Paulo}'),
      ('cockpit.ler_fila_do_chat(date)', '96a0ecb4b8940ed3d42aa831ccf5f39f', '{}'),
      ('cockpit.ler_atividades_por_estrategia(date,date,text)', '5ad05946f8dfe9568383cad212c3a550', '{}'),
      ('cockpit.ler_historico_do_chat(bigint)', '610142952447ad75937e6ea75f68d59f', '{}')) v(funcao, corpo, outras) loop
    select p.* into f from pg_catalog.pg_proc p where p.oid = to_regprocedure(r.funcao);
    if not found then
      raise exception 'cockpit_11: falta a %', r.funcao;
    end if;
    if f.proconfig = array['search_path=pg_catalog, pg_temp'] || r.outras then
      raise exception 'cockpit_11: já aplicada (a % já tem a configuração nova)', r.funcao;
    end if;
    if f.proconfig is distinct from array['search_path=""'] || r.outras then
      raise exception 'cockpit_11: a % não tem a configuração conferida: %', r.funcao, f.proconfig;
    end if;
    if md5(replace(f.prosrc, E'\r', '')) <> r.corpo then
      raise exception 'cockpit_11: a % não é a versão conferida; releia antes de mudar', r.funcao;
    end if;
    if pg_get_userbyid(f.proowner) <> current_user then
      raise exception 'cockpit_11: aplique como o dono da %, não como %', r.funcao, current_user;
    end if;
  end loop;
end $$;

-- 1. A configuração ----------------------------------------------------------------------------------------------------

alter function cockpit.dia_util(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.somar_dias_uteis(date,integer) set search_path = pg_catalog, pg_temp;
alter function cockpit.travar_relacionamento(bigint) set search_path = pg_catalog, pg_temp;
alter function cockpit.gravar_relacionamento(bigint,integer,text,text,text,text,date,date)
  set search_path = pg_catalog, pg_temp;
alter function cockpit.registrar_interacao(bigint,date,text,text) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_painel_do_dia(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_fila_do_dia(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_relacionamentos(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_taxas(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_sinais() set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_fila_do_chat(date) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_atividades_por_estrategia(date,date,text) set search_path = pg_catalog, pg_temp;
alter function cockpit.ler_historico_do_chat(bigint) set search_path = pg_catalog, pg_temp;

-- 2. Conferência -------------------------------------------------------------------------------------------------------

do $$
declare n int;
begin
  select count(*) into n from (values
      ('cockpit.dia_util(date)', '14e0681e28bd7e3b2a7b0e59f7fbf7b7', '{}'),
      ('cockpit.somar_dias_uteis(date,integer)', 'f35b5e202b2fce99b0289d2099b98420', '{}'),
      ('cockpit.travar_relacionamento(bigint)', '2fbc5bce2f98b6483218d64ba21c4b2d', '{}'),
      ('cockpit.gravar_relacionamento(bigint,integer,text,text,text,text,date,date)', '4cc15d1cb81cff5646d2613848d7ebe1', '{}'),
      ('cockpit.registrar_interacao(bigint,date,text,text)', 'c03fb0dcb657b6ccd555a47d6ce95431', '{}'),
      ('cockpit.ler_painel_do_dia(date)', '6e951f3a8f7a1792882e454ce4ab0afb', '{}'),
      ('cockpit.ler_fila_do_dia(date)', '1c9130bd57c640060850a53cd57ca75c', '{}'),
      ('cockpit.ler_relacionamentos(date)', 'ff4225c931107ac2a7da0b267600a687', '{}'),
      ('cockpit.ler_taxas(date)', '1add61372f012415b0ad8d2faef56eff', '{}'),
      ('cockpit.ler_sinais()', 'e5a390ce35d42713bb681a37cab05b42', '{TimeZone=America/Sao_Paulo}'),
      ('cockpit.ler_fila_do_chat(date)', '96a0ecb4b8940ed3d42aa831ccf5f39f', '{}'),
      ('cockpit.ler_atividades_por_estrategia(date,date,text)', '5ad05946f8dfe9568383cad212c3a550', '{}'),
      ('cockpit.ler_historico_do_chat(bigint)', '610142952447ad75937e6ea75f68d59f', '{}')) v(funcao, corpo, outras)
    join pg_catalog.pg_proc p on p.oid = to_regprocedure(v.funcao)
   where p.proconfig = array['search_path=pg_catalog, pg_temp'] || v.outras::text[]
     and md5(replace(p.prosrc, E'\r', '')) = v.corpo;
  if n <> 13 then
    raise exception 'cockpit_11: % de 13 funções ficaram com a configuração nova', n;
  end if;
end $$;
