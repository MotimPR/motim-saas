-- Chat do Cockpit: a exclusão pela LGPD não pode apagar conversa de outra pessoa (MOT-543, épico MOT-212).
-- Nome no Supabase: saas_chat_2_exclusao_ressalvas. Vem depois da saas_chat_1 e antes de a edge function do chat (MOT-542) ir ao
-- ar. São as ressalvas da revisão da saas_chat_1 (PR 159). Só troca funções: nenhuma tabela, grant ou linha muda, e as funções
-- que a edge function chama ficam com a mesma assinatura, o mesmo retorno e os mesmos códigos de erro.
--
-- O que muda:
--   1. saas_chat.mascarar_pessoa ganha p_juntados. O nome de um registro juntado pode ser um cargo ou uma empresa, e em partes
--      ele mascarava, sem volta, conversa de outra gente ("Quem cuida do marketing na Acme?"). Agora só vale inteiro, e nem
--      inteiro se for igual ao nome de uma empresa ou a um cargo do banco (isso vale também para o nome antigo). O que deixa de
--      sair vai para a lista de revisão, com o que vem depois na mesma conversa.
--   2. A resposta de uma pergunta que vai para a revisão vai junto.
--   3. As palavras vazias do nome ("na", "at") não valem mais, nem para mascarar nem para a revisão.
--   4. O telefone escrito com 0055 é achado também quando foi gravado sem o 55.
--   5. saas_chat.chat_gravar_resposta recusa a resposta feita só de espaço, tab, quebra de linha ou caractere invisível.
--
-- O que continua valendo, de propósito: o nome de hoje mascara inteiro e em partes, mesmo que seja um cargo ou uma empresa.
-- Antes de excluir um registro assim, corrija o nome dele: o errado vira nome antigo, e em partes só mascara com uma palavra que
-- o nome corrigido também tem.

-- 0. Travas de ordem -----------------------------------------------------------------------------------------------

do $$
declare r record;
begin
  if to_regprocedure('saas_chat.mascarar_pessoa(bigint[],text[],text[],text,text[],text[],text[])') is null then
    raise exception 'saas_chat_2: já aplicada, ou falta a saas_chat_1';
  end if;
  -- as três funções têm de ser as conferidas em produção em 24/12/2026. Se uma mudou, pare e refaça o passo.
  for r in select * from (values
      ('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])', '2e3372094eea2591d1d197974b8631af'),
      ('saas_chat.mascarar_pessoa(bigint[],text[],text[],text,text[],text[],text[])', '0937fd13786ef5dfbf008b4e24857bf7'),
      ('saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)', 'f82e078c8301e713bfb7af2f9254ad1d')) v(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception 'saas_chat_2: a % não é a versão conferida; releia antes de mudar', r.funcao;
    end if;
    -- a mascarar_pessoa é security invoker: só funciona se for do mesmo dono da apagar_pessoa_lgpd
    if (select pg_get_userbyid(f.proowner) from pg_catalog.pg_proc f where f.oid = r.funcao::regprocedure) <> current_user then
      raise exception 'saas_chat_2: aplique como o dono da %, não como %', r.funcao, current_user;
    end if;
  end loop;
end $$;

-- 1. A busca e a máscara ---------------------------------------------------------------------------------------------

drop function saas_chat.mascarar_pessoa(bigint[],text[],text[],text,text[],text[],text[]);

-- Mascara o que cita a pessoa, em quatro voltas:
--   a. as respostas em que as ferramentas devolveram a pessoa, e toda mensagem com o nome (duas palavras quaisquer do nome,
--      juntas ou a até 3 palavras; ou uma delas a até 8 palavras do nome da empresa), o e-mail, o perfil do LinkedIn ou o
--      telefone;
--   b. nas conversas atingidas, também a mensagem que só tem uma palavra do nome;
--   c. nas mesmas conversas, a resposta posterior sem pessoa ligada (as ferramentas não devolveram ninguém, ou não houve
--      ferramenta): ela pode falar da pessoa sem o nome;
--   d. a resposta de cada pergunta mascarada.
-- O título é o começo da primeira pergunta, às vezes cortado no meio do nome: sai quando ela sai.
-- Devolve só contagens, e os ids para revisão manual: as mensagens que têm só uma palavra do nome, as respostas delas e, nas
-- conversas atingidas, o que veio depois e ficou (pergunta sem o nome, resposta ligada só a outra pessoa).
-- p_nomes: o nome de hoje. Vale inteiro e em partes.
-- p_juntados: os nomes dos registros juntados a este. Pode ser um cargo ou uma empresa gravado no lugar do nome, e mascarar não
-- tem volta: só vale inteiro, e em partes vai para revisão. O que é igual ao nome de uma empresa ou a um cargo do banco vai
-- para revisão também inteiro (o nome antigo segue a mesma regra).
-- p_antigos: os que este registro já teve. Em partes, só mascara com uma palavra que o nome de hoje também tem; o resto vai para
-- revisão. Assim, "Zulmira | Gerente Comercial" corrigido para "Zulmira Prado" não mascara "o gerente comercial da Record".
create function saas_chat.mascarar_pessoa(p_ids bigint[], p_nomes text[], p_juntados text[], p_antigos text[], p_empresa text,
                                          p_emails text[], p_slugs text[], p_telefones text[]) returns jsonb
language plpgsql volatile set search_path = '' set lock_timeout = '10s' as $$
declare
  v_nome text; v_tipo text; v_igual boolean; v_parte boolean; v_pal text[]; v_pares text[]; v_achadas text[]; v_cheias text[]; v_atual text[];
  v_emp text; v_n text; v_s text; v_ini text; i int;
  v_fortes text[] := '{}';     -- só pelo nome
  v_chaves text[] := '{}';     -- e-mail e perfil
  v_fracas text[] := '{}';     -- palavras soltas do nome, de 3 letras ou mais
  v_todas text[] := '{}';      -- para a revisão: as palavras de todos os nomes, também as de 2
  v_rever text[] := '{}';      -- para a revisão: os pares do nome que só vale inteiro ("#BeatrizNunes"), e o nome igual a empresa ou cargo
  v_ancoras text[];            -- as palavras deste nome que mascaram: as do nome de hoje, e do antigo só as que o de hoje também tem
  v_soltas text[] := '{}';     -- as outras, de 3 letras ou mais: não mascaram
  v_prim text;                 -- a palavra vazia que abre o nome ("Na Young Kim")
  v_forte boolean;
  v_do_perfil text[] := '{}';  -- as palavras que, dentro de um perfil, dizem que ele é desta pessoa
  v_tels text[] := '{}';
  v_sufixo constant text := '( (ltda|s a|sa|eireli|inc|llc|me|epp))+$';
  v_vazias constant text[] := array['na', 'no', 'nas', 'nos', 'em', 'as', 'os', 'ao', 'aos', 'um', 'uma', 'por', 'para', 'com', 'que', 'ex',
                                    'at', 'of', 'in', 'on', 'to', 'and', 'the', 'for'];
  r_nome text; r_chave text; r_tel text; r_fraca text; r_parte text; r_rever text; r_segue text;
  v_ids bigint[]; v_ligadas bigint[]; v_so_nome int; v_conv bigint[]; v_titulos int; v_citam bigint[]; v_segue bigint[]; v_revisar bigint[]; v_homonimos int;
begin
  -- num isolamento mais alto, a consulta de depois da trava ainda veria o banco de antes da exclusão
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'chat: isolamento % não aceito', current_setting('transaction_isolation') using errcode = '25001';
  end if;
  -- a mesma ordem de travas da pergunta e da gravação: nenhuma mensagem entra entre a busca e o fim da exclusão
  -- O prazo (10 s) existe porque uma sessão presa do chat_registro seguraria a exclusão, e com ela todo o chat.
  begin
    lock table saas.chat_conversas in share row exclusive mode;
    lock table saas.chat_mensagens in share row exclusive mode;
  exception when lock_not_available then
    raise exception 'chat: outra sessão segura as conversas há mais que o prazo; nada foi excluído' using errcode = '55P03',
      hint = 'Ache a sessão em pg_locks e pg_stat_activity, encerre com pg_terminate_backend e repita. Se for do chat_registro, tire o login dele antes.';
  end;

  v_emp := saas_chat.texto_norm(p_empresa);
  v_atual := array(select w from unnest(p_nomes) x, unnest(saas_chat.palavras_do_nome(x)) w);
  for v_nome, v_tipo in select x, 'hoje' from unnest(p_nomes) x union all select x, 'antigo' from unnest(p_antigos) x
                        union all select x, 'juntado' from unnest(p_juntados) x loop
    v_n := saas_chat.texto_norm(v_nome);
    if v_n = '' then continue; end if;
    -- uma palavra só ("Marketing") nunca vale inteira: vai para a revisão com as outras, lá embaixo
    -- o cargo do banco às vezes traz mais coisa ("Gerente Comercial | Vendas"), e a empresa, o tipo dela ("Acme Ltda.")
    -- o cargo que só este registro teve, ou só o juntado, não está mais em pessoas: vem da auditoria
    v_igual := v_tipo <> 'hoje' and position(' ' in v_n) > 0
      and (exists (select 1 from banco_central.empresas e
                    where regexp_replace(saas_chat.texto_norm(e.nome), v_sufixo, '') = regexp_replace(v_n, v_sufixo, ''))
           or exists (select 1 from banco_central.pessoas p where starts_with(saas_chat.texto_norm(p.cargo) || ' ', v_n || ' '))
           or exists (select 1 from banco_central.auditoria a, lateral (values (a.antes ->> 'cargo'), (a.depois ->> 'cargo')) c(x)
                       where a.tabela = 'pessoas' and a.chave ->> 'id' = any (p_ids::text[])
                         and starts_with(saas_chat.texto_norm(c.x) || ' ', v_n || ' ')));
    if position(' ' in v_n) = 0 then null;
    elsif v_igual then
      v_rever := v_rever || v_n;
    else
      v_fortes := v_fortes || v_n;
    end if;
    -- sem as palavras vazias ("Marketing na Acme"), que trariam quase toda mensagem; ficam se são o próprio nome ("Xu Na")
    v_pal := saas_chat.palavras_do_nome(v_nome);
    v_cheias := array(select x from unnest(v_pal) with ordinality u(x, o) where x <> all (v_vazias) order by o);
    v_prim := case when cardinality(v_cheias) >= 2 and v_pal[1] = any (v_vazias) then v_pal[1] end;
    if cardinality(v_cheias) >= 2 then v_pal := v_cheias; end if;
    -- para a revisão, também o que vem depois de vírgula, parêntese ou barra: "José (Zeca) Dias", "Prado, Zulmira"
    v_achadas := v_pal || saas_chat.palavras_do_nome(translate(v_nome, ',(|/-–—', '       '));
    v_cheias := array(select distinct x from unnest(v_achadas) x where x <> all (v_vazias));
    v_todas := v_todas || case when cardinality(v_cheias) >= 2 then v_cheias else v_achadas end;
    -- vale em partes, a não ser que seja igual a uma empresa ou a um cargo. Se o nome de hoje não tem palavra nenhuma
    -- ("Z."), o antigo vale por ele, a não ser que haja um juntado
    v_parte := v_tipo <> 'juntado' and not v_igual and (cardinality(v_atual) = 0 and cardinality(p_juntados) = 0 or v_pal && v_atual);
    v_ancoras := array(select x from unnest(v_pal) x where v_parte and (cardinality(v_atual) = 0 or x = any (v_atual)));
    v_fracas := v_fracas || array(select x from unnest(v_ancoras) x where length(x) >= 3);
    -- a palavra que não mascara, perto do nome da empresa, conta como o par: o que vem depois na conversa vai para a revisão
    v_soltas := v_soltas || array(select x from unnest(v_pal) x where length(x) >= 3 and x <> all (v_ancoras));
    if v_parte or v_tipo = 'juntado' then v_do_perfil := v_do_perfil || array(select x from unnest(v_pal) x where length(x) >= 3); end if;
    -- cada palavra com as que vêm depois dela no nome: na ordem (também coladas, "#FulanaApagar") e na ordem trocada
    for i in 1 .. cardinality(v_pal) - 1 loop
      -- o par mascara se uma das duas é âncora; sem nenhuma, vai para a revisão
      for v_s, v_forte in select '(' || string_agg(w, '|') || ')', f
                            from (select w, v_pal[i] = any (v_ancoras) or w = any (v_ancoras) f from unnest(v_pal[i + 1:]) w) z group by f loop
        v_pares := array[v_pal[i] || '( ([^ ]+ ){0,3})?' || v_s, v_s || '( [^ ]+)? ' || v_pal[i]];
        if v_forte then v_fortes := v_fortes || v_pares; else v_rever := v_rever || v_pares; end if;
      end loop;
    end loop;
    -- "Na Young Kim": a palavra vazia que abre o nome vale colada na outra
    if v_prim is not null then
      v_s := v_prim || ' ?(' || array_to_string(v_pal, '|') || ')';
      if v_tipo = 'hoje' then v_fortes := v_fortes || v_s; else v_rever := v_rever || v_s; end if;
    end if;
  end loop;
  if length(v_emp) >= 3 and cardinality(v_fracas) > 0 then
    v_s := '(' || array_to_string(array(select distinct x from unnest(v_fracas) x), '|') || ')';
    v_fortes := v_fortes || (v_s || '( [^ ]+){0,8} ' || v_emp) || (v_emp || '( [^ ]+){0,8} ' || v_s);
  end if;
  if length(v_emp) >= 3 and cardinality(v_soltas) > 0 then
    v_s := '(' || array_to_string(array(select distinct x from unnest(v_soltas) x), '|') || ')';
    v_rever := v_rever || (v_s || '( [^ ]+){0,8} ' || v_emp) || (v_emp || '( [^ ]+){0,8} ' || v_s);
  end if;
  foreach v_s in array coalesce(p_emails, '{}') loop
    v_n := saas_chat.texto_norm(v_s);
    if position(' ' in v_n) > 0 then v_chaves := v_chaves || v_n; end if;
  end loop;
  for v_s in select distinct z from unnest(coalesce(p_slugs, '{}')) x, lateral (values (x), (saas_chat.sem_pct(x))) y(z) loop
    v_n := saas_chat.texto_norm(v_s);
    if v_n = '' then continue; end if;
    v_chaves := v_chaves || ('in ' || v_n);
    -- fora do endereço, um perfil de uma palavra só ("mariana") seria um nome comum: só vale com número ou se
    -- junta uma palavra do nome com mais alguma coisa ("fulanaapagar")
    if position(' ' in v_n) > 0 or (length(v_n) >= 5 and v_n ~ '[0-9]')
       or exists (select 1 from unnest(v_do_perfil) f where length(v_n) >= length(f) + 3 and position(f in v_n) > 0) then
      v_chaves := v_chaves || v_n;
    end if;
  end loop;

  r_nome := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_fortes) x), '|'), '') || ')( |$)';
  r_chave := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_chaves) x), '|'), '') || ')( |$)';
  r_fraca := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_fracas) x), '|'), '') || ')( |$)';
  r_parte := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_todas || v_rever) x), '|'), '') || ')( |$)';
  r_rever := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_rever) x), '|'), '') || ')( |$)';
  r_segue := '(^| )(' || nullif(array_to_string(array(select distinct x from unnest(v_rever || v_fracas || v_soltas) x), '|'), '') || ')( |$)';
  -- telefone: os 8 últimos dígitos, com até 3 sinais entre eles. Antes deles só pode vir o começo do próprio número, com ou
  -- sem 0, operadora e 55 (ou 0055), para "pedido 4412345678" não valer pelo telefone 1234-5678 de outro DDD.
  foreach v_s in array coalesce(p_telefones, '{}') loop
    v_n := regexp_replace(coalesce(v_s, ''), '[^0-9]', '', 'g');
    if length(v_n) < 8 then continue; end if;
    v_ini := case when length(v_n) <= 9 then '([0-9]_[0-9]_)?' else '' end;   -- gravado sem o DDD: qualquer um
    for i in 1 .. length(v_n) - 8 loop
      v_ini := '(' || v_ini || substr(v_n, i, 1) || '_)?';
    end loop;
    v_tels := v_tels || replace('((0_0_)?5_5_)?(0_([0-9]_[0-9]_)?)?' || v_ini || array_to_string(regexp_split_to_array(right(v_n, 8), ''), '_'),
                                '_', '[^0-9[:alpha:]]{0,3}');
  end loop;
  r_tel := '(^|[^0-9])(' || nullif(array_to_string(array(select distinct x from unnest(v_tels) x), '|'), '') || ')($|[^0-9])';

  -- a. ligadas às ferramentas, por chave ou telefone, e pelo nome
  select coalesce(array_agg(m.id), '{}') into v_ligadas
    from saas.chat_mensagens m, lateral (select saas_chat.texto_norm(m.texto) n) t
   where m.mascarada_em is null
     and (exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id and mp.pessoa_id = any (p_ids))
          or coalesce(t.n ~ r_chave, false) or coalesce(m.texto ~ r_tel, false));
  select v_ligadas || coalesce(array_agg(m.id), '{}'), count(*) into v_ids, v_so_nome
    from saas.chat_mensagens m
   where m.mascarada_em is null and not m.id = any (v_ligadas) and coalesce(saas_chat.texto_norm(m.texto) ~ r_nome, false);
  -- b. nas conversas atingidas, as palavras soltas do nome
  v_conv := array(select distinct m.conversa_id from saas.chat_mensagens m where m.id = any (v_ids));
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.conversa_id = any (v_conv) and m.mascarada_em is null and not m.id = any (v_ids)
                             and coalesce(saas_chat.texto_norm(m.texto) ~ r_fraca, false));
  -- c. a resposta que veio depois, sem pessoa ligada: o modelo respondeu com o que já estava na conversa ("Ela se formou em...")
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.papel = 'resposta' and m.mascarada_em is null and not m.id = any (v_ids)
                             and not exists (select 1 from saas.chat_mensagem_pessoas mp where mp.mensagem_id = m.id)
                             and exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.id < m.id and o.id = any (v_ids)));
  -- d. a resposta de cada pergunta mascarada
  v_ids := v_ids || array(select m.id from saas.chat_mensagens m
                           where m.pergunta_id = any (v_ids) and m.mascarada_em is null and not m.id = any (v_ids));

  update saas.chat_mensagens m set texto = saas_chat.texto_removido(), mascarada_em = clock_timestamp() where m.id = any (v_ids);
  update saas.chat_conversas c set titulo = saas_chat.texto_removido()
   where c.titulo <> saas_chat.texto_removido()
     and (select m.mascarada_em is not null from saas.chat_mensagens m where m.conversa_id = c.id order by m.id limit 1);
  get diagnostics v_titulos = row_count;
  delete from saas.chat_mensagem_pessoas mp where mp.mensagem_id = any (v_ids);

  -- as que ficaram e têm uma palavra de algum dos nomes. O r_parte contém o r_rever: o par só se procura aqui dentro
  v_citam := array(select m.id from saas.chat_mensagens m where m.mascarada_em is null and coalesce(saas_chat.texto_norm(m.texto) ~ r_parte, false));
  -- quem cita o juntado em partes não é mascarado, mas o que vem depois na conversa pode falar da pessoa sem o nome ("Ela se
  -- formou em..."): vai junto para a revisão, como o que vem depois de uma mensagem mascarada. Nessas conversas e nas atingidas,
  -- basta a palavra solta, mesmo antes da citação: "a Beatriz topou?", "onde ela mora?", "e a Beatriz Nunes?"
  v_conv := v_conv || array(select distinct m.conversa_id from saas.chat_mensagens m
                             where m.id = any (v_citam) and coalesce(saas_chat.texto_norm(m.texto) ~ r_rever, false));
  v_segue := v_ids || array(select min(m.id) from saas.chat_mensagens m
                             where m.conversa_id = any (v_conv) and m.mascarada_em is null and coalesce(saas_chat.texto_norm(m.texto) ~ r_segue, false)
                             group by m.conversa_id);
  v_revisar := array(select m.id from saas.chat_mensagens m
                      where m.mascarada_em is null
                        and (m.id = any (v_citam) or m.pergunta_id = any (v_citam)
                             or exists (select 1 from saas.chat_mensagens o where o.conversa_id = m.conversa_id and o.id < m.id and o.id = any (v_segue)))
                      order by m.id);
  select count(*) into v_homonimos from banco_central.pessoas o
   where not o.id = any (p_ids)
     and saas_chat.texto_norm(o.nome) = any (array(select saas_chat.texto_norm(x) from unnest(p_nomes || p_juntados || p_antigos) x where btrim(coalesce(x, '')) ~ '\s'));

  return jsonb_build_object(
    'contagens', jsonb_build_object('chat_mensagens', cardinality(v_ids), 'chat_mensagens_so_pelo_nome', v_so_nome,
                                    'chat_titulos', v_titulos, 'chat_pessoas_com_o_mesmo_nome', v_homonimos),
    'revisar', to_jsonb(v_revisar));
end $$;
comment on function saas_chat.mascarar_pessoa(bigint[], text[], text[], text[], text, text[], text[], text[]) is
  'O passo do chat na exclusão pela LGPD: troca por "[removido por pedido de exclusão]" toda mensagem e todo título que cita a pessoa. O nome de um registro juntado só mascara inteiro; em partes, vai para a revisão. Só a banco_central.apagar_pessoa_lgpd chama. Devolve contagens e ids, nunca o texto. MOT-539 e MOT-543.';
revoke all on function saas_chat.mascarar_pessoa(bigint[], text[], text[], text[], text, text[], text[], text[]) from public, anon, authenticated, service_role;

-- 2. A chamada e a gravação ------------------------------------------------------------------------------------------

-- A troca entra no texto que está no banco (conferido pelo md5 lá em cima); o trecho tem de aparecer uma vez só.
create or replace function pg_temp.trocar_um_trecho(p_funcao regprocedure, p_de text, p_para text)
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_funcao); n int := (length(d) - length(replace(d, p_de, ''))) / length(p_de);
begin
  if n <> 1 then
    raise exception 'saas_chat_2: o trecho de % aparece % vez(es), esperado 1', p_funcao, n;
  end if;
  execute replace(d, p_de, p_para);
end $$;

-- os nomes dos registros juntados saem de p_nomes e viram o argumento seguinte, p_juntados
select pg_temp.trocar_um_trecho('banco_central.apagar_pessoa_lgpd(bigint,text,text,bigint[])'::regprocedure,
$v$    vp.nome || array(select distinct v.x from auditoria a,$v$,
$n$    array[vp.nome],
    array(select distinct v.x from auditoria a,$n$);

select pg_temp.trocar_um_trecho('saas_chat.chat_gravar_resposta(bigint,uuid,text,bigint[],jsonb,bigint,bigint,bigint,bigint,numeric,text,text)'::regprocedure,
$v$btrim(p_texto) = ''$v$,
$n$p_texto !~ '[^[:space:]\u0001-\u001f\u007f-\u00a0\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180e\u2000-\u200f\u2028-\u202f\u205f-\u206f\u2800\u3000\u3164\ufe00-\ufe0f\ufeff\uffa0\U000e0000-\U000e0fff]'$n$);
