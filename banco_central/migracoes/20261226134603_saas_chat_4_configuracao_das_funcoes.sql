-- Chat do Cockpit e public.rls_auto_enable: configuração das funções (épico MOT-212).
-- Nome no Supabase: saas_chat_4_configuracao_das_funcoes. Vem depois da saas_chat_3.
-- Deixa o search_path destas 5 funções igual ao das funções mais novas do projeto: "pg_catalog, pg_temp".
-- Só a configuração muda. Corpo, assinatura, dono, permissões e volatilidade ficam como estavam, e nenhuma tabela é tocada.

-- 0. Travas: cada função existe, é de quem aplica, e tem o corpo e a configuração conferidos em produção em 25/12/2026 --------

do $$
declare r record; f pg_catalog.pg_proc;
begin
  for r in select * from (values
      ('saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)', '6b282fea585a7906295f71fabdb0fd63', 'search_path=""'),
      ('saas_chat.chat_gravar_falha(bigint,uuid,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)', '218674cf54cce3817795c7bd45060d16', 'search_path=""'),
      ('saas_chat.fechar_uso(bigint,uuid,text,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)', '0d77162c425de6a6ce55a1f3123aa398', 'search_path=""'),
      ('saas_chat.texto_removido()', '0e23192aa100adb2e11dcfe3d3f54a89', 'search_path=""'),
      ('public.rls_auto_enable()', '99be20677b456ea8d3be47bdd44fb369', 'search_path=pg_catalog')) v(funcao, corpo, antes) loop
    select p.* into f from pg_catalog.pg_proc p where p.oid = to_regprocedure(r.funcao);
    if not found then
      raise exception 'saas_chat_4: falta a %', r.funcao;
    end if;
    if f.proconfig = array['search_path=pg_catalog, pg_temp'] then
      raise exception 'saas_chat_4: já aplicada (a % já tem a configuração nova)', r.funcao;
    end if;
    if f.proconfig is distinct from array[r.antes] then
      raise exception 'saas_chat_4: a % não tem a configuração conferida: %', r.funcao, f.proconfig;
    end if;
    if md5(replace(f.prosrc, E'\r', '')) <> r.corpo then
      raise exception 'saas_chat_4: a % não é a versão conferida; releia antes de mudar', r.funcao;
    end if;
    if pg_get_userbyid(f.proowner) <> current_user then
      raise exception 'saas_chat_4: aplique como o dono da %, não como %', r.funcao, current_user;
    end if;
  end loop;
end $$;

-- 1. A configuração ----------------------------------------------------------------------------------------------------

alter function saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)
  set search_path = pg_catalog, pg_temp;
alter function saas_chat.chat_gravar_falha(bigint,uuid,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)
  set search_path = pg_catalog, pg_temp;
alter function saas_chat.fechar_uso(bigint,uuid,text,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)
  set search_path = pg_catalog, pg_temp;
alter function saas_chat.texto_removido() set search_path = pg_catalog, pg_temp;
alter function public.rls_auto_enable() set search_path = pg_catalog, pg_temp;

-- 2. Conferência -------------------------------------------------------------------------------------------------------

do $$
declare n int;
begin
  select count(*) into n from pg_catalog.pg_proc p
   where p.proconfig = array['search_path=pg_catalog, pg_temp'] and p.oid = any (array[
      'saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)',
      'saas_chat.chat_gravar_falha(bigint,uuid,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)',
      'saas_chat.fechar_uso(bigint,uuid,text,jsonb,bigint,bigint,bigint,bigint,numeric,text,text)',
      'saas_chat.texto_removido()',
      'public.rls_auto_enable()']::regprocedure[]);
  if n <> 5 then
    raise exception 'saas_chat_4: % de 5 funções ficaram com a configuração nova', n;
  end if;
end $$;
