-- Módulo Porta-vozes, cadastro das contas: o perfil de cada conta e a rota da carga dele (MOT-587, com o que a MOT-588 e a MOT-589
-- pedem do banco).
-- Nome no Supabase: saas_eventos_3_perfil_das_contas. Vem depois da saas_eventos_1. Não depende da saas_eventos_2, que é a carga dos
-- eventos: as duas podem ser aplicadas em qualquer ordem.
--
-- Nenhuma conta entra por esta migração: quem manda os dados é o python -m motim_crawler.contas, de arquivos fora do repositório.
--
-- O que cria, no esquema eventos:
--   - eventos.contas               o perfil, um por cliente de clipping.clientes, que continua sendo o cadastro das contas;
--   - eventos.contas_mudancas      a história do perfil, gravada por gatilho: vale também para a mudança feita por SQL;
--   - eventos.contas_cargas        o que cada carga gravada fez: a conta que entrou ou mudou, e a que ficou de fora com o motivo;
--   - eventos.porta_vozes_mudancas a história da correção de porta-voz, que o clipping não guarda;
--   - as rotas da conta logada: listar_contas, listar_mudancas_da_conta, conferir_conta, corrigir_conta e corrigir_porta_voz;
--   - a rota da carga, carregar_contas, só para a service_role: simula, a não ser com p_gravar = true.
--
-- Nada do clipping muda: a carga inclui em clipping.clientes a conta que falta, com marca e nome, e nunca altera a que já existe. O
-- setor de lá (setor_id) é da régua de tier e não tem relação com os setores daqui, que são os 16 segmentos da base de eventos.
--
-- Nulo é sempre "não encontrado". Só setores_de_quem_compra aceita a lista vazia, que quer dizer "nenhum".
--
-- O perfil nasce como rascunho, "não conferido". Quem confirma ou corrige passa a responder por ele inteiro, e por isso:
--   - a carga não muda mais nada nele, nem o que estava vazio: diz no relatório os campos em que o arquivo traz outro valor;
--   - confirmar e corrigir pedem a versão que a pessoa leu. Se alguém ou a carga mudou o perfil depois disso, dão PT409 e nada é gravado.
-- "Quem atende" anda à parte: trocar o nome não confere o perfil, e a carga só deixa de mexer nele depois que uma pessoa o mudou.
-- Vazio no arquivo nunca apaga.
--
-- A versão é o id da última linha da história da conta: o que mudou desde então é o que vem depois dela na listar_mudancas_da_conta.
--
-- A carga é tudo ou nada: uma linha com erro, e nada fica gravado. A conta com saída não entra, e a que já estava no SaaS continua lá.
--
-- Os eventos de analytics das três stories saem daqui: conta carregada e conta recusada, de contas_cargas; perfil conferido (só os
-- campos conferido_*) e perfil corrigido, de contas_mudancas com por preenchido; porta-voz desativado, de porta_vozes_mudancas; e
-- porta-voz incluído, de clipping.porta_vozes.criado_em.
--
-- Erros: 42501 sem acesso; P0002 conta ou porta-voz inexistente; PT409 outra pessoa gravou antes; 22P02, 22007, 22008 e 23514 dado fora
-- da regra, e entre eles o perfil sem setor; 23505 nome repetido de porta-voz; 57014 passou do limite de tempo, o que quem corrige pode
-- receber enquanto uma carga longa não acaba.
--
-- Dado pessoal: o nome de quem atende, o nome e o e-mail de quem conferiu ou mudou, o que alguém escrever no escopo ou no motivo da saída,
-- e na porta_vozes_mudancas o nome e o cargo do porta-voz, de antes e de agora. A banco_central.apagar_pessoa_lgpd não olha este esquema.
-- A pedido da pessoa, como dono do banco, numa transação:
--   1. Tirar o nome do arquivo da carga, ou a próxima o traz de volta.
--   2. Antes de apagar qualquer porta-voz, procurar uma vez para cada nome por que ela é conhecida, do completo ao mais curto, e para o e-mail.
--      O <padrão> é o que a saas_clipping_5 explica, com % também no lugar de aspas, apóstrofo e barra: a busca olha o texto do jsonb, em que
--      as aspas saem como \", e com elas no <padrão> não acharia nada, sem avisar:
--        select 'contas' as tabela, c.marca as qual, to_jsonb(c) as linha from eventos.contas c where to_jsonb(c)::text ilike '%<padrão>%'
--        union all select 'contas_mudancas', m.id::text, to_jsonb(m) from eventos.contas_mudancas m where to_jsonb(m)::text ilike '%<padrão>%'
--        union all select 'contas_cargas', g.id::text, to_jsonb(g) from eventos.contas_cargas g where to_jsonb(g)::text ilike '%<padrão>%'
--        union all select 'porta_vozes_mudancas', p.id::text, to_jsonb(p) from eventos.porta_vozes_mudancas p where to_jsonb(p)::text ilike '%<padrão>%'
--        union all select 'mudancas', d.id::text, to_jsonb(d) from eventos.mudancas d where d.por_email ilike '%<padrão>%';
--      Conferir as linhas uma a uma: a busca traz também o homônimo, quem tem esse nome dentro do próprio e a cidade de mesmo nome.
--   3. O cadastro de porta-voz que é dela sai pela receita da saas_clipping_5, e a história dele sai junto, por cascata. Aquela receita só
--      procura o nome de agora. O cadastro que já teve o nome dela aparece aqui, na porta_vozes_mudancas: se ainda é dela, com outra
--      grafia, sai pela mesma receita; se hoje é de outra pessoa, fica, e o nome antigo não some por cascata: sai no passo 5.
--   4. Corrigir a conta, só nas marcas conferidas, uma vez para cada grafia, da mais longa para a mais curta, ou a curta deixa o sobrenome para
--      trás. O <achado> é o texto como está na linha, com o apóstrofo dobrado. Quem conferiu vira 'removido', e não nulo: nulo só nesse campo a
--      contas_conferido recusa, e nulo nos três devolveria a conta a rascunho, e a carga gravaria por cima. Quem não tem nome no cadastro
--      confere com o e-mail, e por isso o e-mail também é uma grafia, aqui e no passo 5. A cidade de mesmo nome fica:
--        update eventos.contas set quem_atende = nullif(quem_atende, '<achado>'), escopo = replace(escopo, '<achado>', 'removido'),
--               setor_na_ficha = replace(setor_na_ficha, '<achado>', 'removido'), concorrentes = nullif(array_remove(concorrentes, '<achado>'), '{}'),
--               conferido_por_nome = case conferido_por_nome when '<achado>' then 'removido' else conferido_por_nome end
--         where marca in (<marcas conferidas>);
--   5. O passo 4 deixou o nome antigo na história: repetir a busca do passo 2, conferir as linhas novas e trocar só nas que são dela, na mesma
--      ordem de grafias. No jsonb, o <achado> leva \" no lugar de cada aspa e \\ no de cada barra; no motivo, vai como a pessoa o escreve.
--      A <troca> é removido. Quando o nome é o valor inteiro, levar as aspas de fora nos dois, "Vitória" por "removido", com elas: sem elas,
--      o "Vitória/ES" da mesma linha também mudaria. Quando a mesma linha tem o nome no meio de uma frase e também numa cidade ou no nome de
--      outra pessoa, o replace pega os dois: aqui e no passo 4, editar esse texto à mão. Tabela sem nenhum id conferido: pular o comando,
--      porque "in ()" é erro de sintaxe e aborta a transação. Depois do commit não há como desfazer:
--        update eventos.contas_mudancas set campos = replace(campos::text, '<achado no jsonb>', '<troca>')::jsonb where id in (<ids conferidos>);
--        update eventos.porta_vozes_mudancas set campos = replace(campos::text, '<achado no jsonb>', '<troca>')::jsonb where id in (<ids conferidos>);
--        update eventos.contas_cargas set motivo = replace(motivo, '<achado>', 'removido') where id in (<ids conferidos>);
--   6. Tirar o e-mail de quem mudou, também da história dos eventos, que é da saas_eventos_1. Vira 'removido', porque nulo quer dizer que não foi
--      uma pessoa. Os uuids em por e conferido_por ficam: são a chave do cadastro de acesso, e sozinhos não dizem quem é. O <e-mail> vai
--      em minúsculas, como as rotas o gravam: com maiúscula, a troca não acha linha nenhuma e não avisa:
--        update eventos.contas_mudancas set por_email = 'removido' where por_email = '<e-mail>';
--        update eventos.porta_vozes_mudancas set por_email = 'removido' where por_email = '<e-mail>';
--        update eventos.mudancas set por_email = 'removido' where por_email = '<e-mail>';
--   7. Antes do commit, reler as linhas trocadas e repetir o passo 2: só pode sobrar linha que a conferência disse não ser dela.
--
-- Quem lê e quem escreve: anon, nada; authenticated, só execute nas rotas, que recusam com 42501 quem não é membro; service_role, a
-- entrada no esquema e o execute na carregar_contas. Ninguém tem privilégio de tabela.
--
-- Aplicar numa transação só (apply_migration do Supabase, ou psql -1 -v ON_ERROR_STOP=1). O app e a carga pela API pedem o esquema
-- eventos nos "Exposed schemas".

do $$
begin
  if not (select r.rolbypassrls or r.rolsuper from pg_catalog.pg_roles r where r.rolname = current_user) then
    raise exception 'saas_eventos_3: aplique com um papel que tenha bypassrls, não como %', current_user;
  end if;
  if to_regprocedure('eventos.exigir_membro()') is null then
    raise exception 'saas_eventos_3: aplique antes a saas_eventos_1_base_porta_e_historico';
  end if;
  if to_regclass('eventos.contas') is not null then
    raise exception 'saas_eventos_3: já aplicada';
  end if;
end $$;

-- 1. Tabelas ---------------------------------------------------------------------------------------------------------

-- Os mesmos 16 da regra eventos_segmento da saas_eventos_1; o ensaio compara as duas listas.
create function eventos.segmentos() returns text[]
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select array['Agro e alimentos', 'Cibersegurança', 'Construção, imóveis e arquitetura', 'ESG e sustentabilidade', 'Educação',
    'Empreendedorismo e negócios', 'Finanças e fintech', 'IA e dados', 'Indústria, energia e logística', 'Jurídico e setor público',
    'Marketing, vendas e comunicação', 'RH e liderança', 'Saúde', 'Tecnologia e software', 'Turismo, eventos e hospitalidade',
    'Varejo e e-commerce'];
$$;

-- Se todo item da lista é um texto limpo, do tamanho dito e, com p_uf, terminado em /UF.
create function eventos.lista_certa(p_lista text[], p_tamanho int, p_uf boolean default false) returns boolean
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select coalesce(bool_and(coalesce(i <> '' and i = clipping.nome_limpo(i) and length(i) <= p_tamanho
           and (not p_uf or i ~ '^[^/]*[^/ ]/(AC|AL|AM|AP|BA|CE|DF|ES|GO|MA|MG|MS|MT|PA|PB|PE|PI|PR|RJ|RN|RO|RR|RS|SC|SE|SP|TO)$'), false)), true)
    from unnest(p_lista) i;
$$;

create table eventos.contas (
  marca                  text primary key references clipping.clientes (marca),
  setores                text[],
  setor_na_ficha         text,
  setores_de_quem_compra text[],
  cidades                text[],
  concorrentes           text[],
  escopo                 text,
  renovacao              date,
  quem_atende            text,
  conferido_em           timestamptz,
  conferido_por          uuid,
  conferido_por_nome     text,
  constraint contas_setores check (setores <@ eventos.segmentos() and cardinality(setores) between 1 and 16),
  constraint contas_setor_na_ficha check (setor_na_ficha = clipping.nome_limpo(setor_na_ficha) and length(setor_na_ficha) between 1 and 500),
  constraint contas_setores_de_quem_compra check (setores_de_quem_compra <@ eventos.segmentos() and cardinality(setores_de_quem_compra) <= 16),
  constraint contas_cidades check (eventos.lista_certa(cidades, 100, true) and cardinality(cidades) between 1 and 50),
  constraint contas_concorrentes check (eventos.lista_certa(concorrentes, 120) and cardinality(concorrentes) between 1 and 50),
  constraint contas_escopo check (escopo = clipping.nome_limpo(escopo) and length(escopo) between 1 and 1000),
  constraint contas_renovacao check (renovacao between '2020-01-01' and '2039-12-31'),
  constraint contas_quem_atende check (quem_atende = clipping.nome_limpo(quem_atende) and length(quem_atende) between 1 and 120),
  constraint contas_conferido check (num_nulls(conferido_em, conferido_por, conferido_por_nome) in (0, 3) and (conferido_em is null or setores is not null))
);
comment on table eventos.contas is
  'O perfil de uma conta para o módulo Porta-vozes, um por cliente de clipping.clientes. Nulo é "não encontrado". Sem conferido_em, é rascunho que ninguém conferiu.';
comment on column eventos.contas.setores is 'Os setores da conta, dos 16 segmentos da base de eventos. Não é o clipping.clientes.setor_id, que é da régua de tier.';
comment on column eventos.contas.setor_na_ficha is 'O setor como estava na ficha, em texto livre. Só a carga escreve.';
comment on column eventos.contas.setores_de_quem_compra is 'Os setores de quem compra da conta, dos mesmos 16. Lista vazia: nenhum. Nulo: não encontrado.';
comment on column eventos.contas.cidades is 'Onde a conta atua, uma por item, como Recife/PE.';
comment on column eventos.contas.quem_atende is 'A pessoa da MOTIM que atende a conta, em texto. Nulo: não informado.';

create table eventos.contas_mudancas (
  id         bigint generated always as identity primary key,
  marca      text not null references eventos.contas (marca),
  quando     timestamptz not null default clock_timestamp(),
  tipo       text not null,
  campos     jsonb not null,
  por        uuid,
  por_email  text,
  constraint contas_mudancas_tipo check (tipo in ('inclusao', 'mudanca'))
);
create index contas_mudancas_marca on eventos.contas_mudancas (marca, id);
comment on table eventos.contas_mudancas is
  'A história de cada perfil, no formato da eventos.mudancas: campos = {"campo": {"de": valor, "para": valor}}, vazio na inclusão. O maior id de uma conta é a versão dela. por nulo: não foi uma pessoa logada (carga ou SQL do dono).';

create table eventos.contas_cargas (
  id              bigint generated always as identity primary key,
  quando          timestamptz not null default now(),
  marca           text not null,  -- sem referência: a conta que fica de fora não tem perfil
  resultado       text not null,
  motivo          text,
  preenchidos     text[],
  nao_encontrados text[],
  mantidos        text[],
  constraint contas_cargas_resultado check (resultado in ('nova', 'atualizada', 'fora')),
  constraint contas_cargas_marca check (marca ~ '^[a-z0-9-]+$' and length(marca) <= 60),
  constraint contas_cargas_forma check ((resultado = 'fora') = (motivo is not null) and (resultado = 'fora') = (preenchidos is null)
                                        and (resultado = 'fora') = (nao_encontrados is null))
);
comment on table eventos.contas_cargas is
  'O que cada carga gravada fez: uma linha por conta que entrou ou mudou, com os campos preenchidos, os não encontrados e os que ficaram como a pessoa deixou, e uma por conta que ficou de fora, com o motivo. A mesma saída não entra outra vez enquanto o motivo não mudar.';

create table eventos.porta_vozes_mudancas (
  id            bigint generated always as identity primary key,
  porta_voz_id  bigint not null references clipping.porta_vozes (id) on delete cascade,
  quando        timestamptz not null default clock_timestamp(),
  campos        jsonb not null,
  por           uuid not null,
  por_email     text
);
create index porta_vozes_mudancas_porta_voz on eventos.porta_vozes_mudancas (porta_voz_id, id);
comment on table eventos.porta_vozes_mudancas is
  'A história da correção de um porta-voz pela eventos.corrigir_porta_voz: nome, cargo e ativo, de e para. Apagado o porta-voz, sai junto.';

do $$
declare t text;
begin
  foreach t in array array['contas', 'contas_mudancas', 'contas_cargas', 'porta_vozes_mudancas'] loop
    execute format('alter table eventos.%I enable row level security', t);
    execute format('alter table eventos.%I force row level security', t);
    execute format('revoke all on table eventos.%I from public, anon, authenticated, service_role', t);
  end loop;
end $$;
revoke all on sequence eventos.contas_mudancas_id_seq, eventos.contas_cargas_id_seq, eventos.porta_vozes_mudancas_id_seq
  from public, anon, authenticated, service_role;

-- 2. Peças internas: ninguém executa por fora ------------------------------------------------------------------------

-- O que mudou de uma linha para a outra, no formato da história.
create function eventos.diferenca(p_antes jsonb, p_depois jsonb) returns jsonb
language sql immutable set search_path = pg_catalog, pg_temp as $$
  select coalesce(jsonb_object_agg(d.key, jsonb_build_object('de', p_antes -> d.key, 'para', d.value)), '{}')
    from jsonb_each(p_depois) d where d.value is distinct from p_antes -> d.key;
$$;

create function eventos.registrar_mudanca_da_conta() returns trigger
language plpgsql set search_path = pg_catalog, pg_temp as $$
declare v_campos jsonb := '{}';
begin
  if tg_op = 'UPDATE' then
    v_campos := eventos.diferenca(to_jsonb(old), to_jsonb(new));
    if v_campos = '{}' then
      return null;
    end if;
  end if;
  insert into eventos.contas_mudancas (marca, tipo, campos, por, por_email)
  values (new.marca, case tg_op when 'INSERT' then 'inclusao' else 'mudanca' end, v_campos, auth.uid(),
          (select lower(u.email) from auth.users u where u.id = auth.uid()));
  return null;
end $$;
create trigger contas_registrar after insert or update on eventos.contas
  for each row execute function eventos.registrar_mudanca_da_conta();

create function eventos.versao_da_conta(p_marca text) returns bigint
language sql stable set search_path = pg_catalog, pg_temp as $$
  select max(m.id) from eventos.contas_mudancas m where m.marca = p_marca;
$$;

-- A conta com os campos de p_dados por cima, limpos: texto numa linha só, vazio vira nulo, lista sem repetido, e os setores em ordem
-- alfabética, para a mesma escolha não parecer mudança. Chave ausente não muda nada, e null limpa.
create function eventos.com_perfil(p_conta eventos.contas, p_dados jsonb) returns eventos.contas
language plpgsql stable set search_path = pg_catalog, pg_temp as $$
declare
  v_listas constant text[] := '{setores,setores_de_quem_compra,cidades,concorrentes}';
  v_limpos jsonb := '{}'; k text; j jsonb; v_lista text[];
begin
  if jsonb_typeof(p_dados) is distinct from 'object' then
    raise exception 'eventos: p_dados tem de ser um objeto' using errcode = '22P02';
  end if;
  for k, j in select d.key, d.value from jsonb_each(p_dados) d loop
    if k <> all (v_listas || '{setor_na_ficha,escopo,renovacao,quem_atende}') then
      raise exception 'eventos: p_dados com campo desconhecido' using errcode = '22P02';
    end if;
    if jsonb_typeof(j) not in ('null', case when k = any (v_listas) then 'array' else 'string' end)
       or jsonb_typeof(j) = 'array' and exists (select 1 from jsonb_array_elements(j) i where jsonb_typeof(i) <> 'string') then
      raise exception 'eventos: p_dados com valor de outro tipo' using errcode = '22P02';
    end if;
    if jsonb_typeof(j) = 'array' then
      select array_agg(x.item order by case when k like 'setores%' then x.item end collate "C", x.n) into v_lista
        from (select distinct on (lower(l.item)) l.item, l.n
                from (select clipping.nome_limpo(i.item) as item, i.n from jsonb_array_elements_text(j) with ordinality i(item, n)) l
               where l.item <> '' order by lower(l.item), l.n) x;
      -- "nenhum" só existe para quem compra, e escrito como []: a lista só com item vazio é "não encontrado"
      j := coalesce(to_jsonb(v_lista), case when k = 'setores_de_quem_compra' and j = '[]' then j end, 'null');
    elsif jsonb_typeof(j) = 'string' then
      j := coalesce(to_jsonb(nullif(clipping.nome_limpo(j #>> '{}'), '')), 'null');
      -- sem isto, "10/04/2027" entraria como 4 de outubro
      if k = 'renovacao' and j #>> '{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception 'eventos: data fora do formato AAAA-MM-DD' using errcode = '22007';
      end if;
    end if;
    v_limpos := v_limpos || jsonb_build_object(k, j);
  end loop;
  return jsonb_populate_record(p_conta, v_limpos);
end $$;

-- A conta, travada para esta gravação, se ainda está na versão que a pessoa leu.
create function eventos.travar_conta(p_marca text, p_versao bigint) returns eventos.contas
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare v eventos.contas;
begin
  select c.* into v from eventos.contas c where c.marca = p_marca for update;
  if not found then
    raise exception 'eventos: conta inexistente' using errcode = 'P0002';
  end if;
  if eventos.versao_da_conta(p_marca) is distinct from p_versao then
    raise exception 'eventos: o perfil mudou depois que você abriu' using errcode = 'PT409';
  end if;
  return v;
end $$;

-- Grava o perfil e devolve a versão. p_conferir: quem está logado passa a responder por ele, com o nome que o Google diz.
create function eventos.gravar_conta(p_conta eventos.contas, p_conferir boolean) returns bigint
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
begin
  if p_conferir then
    if p_conta.setores is null then
      raise exception 'eventos: a conta precisa de pelo menos um setor' using errcode = '23514';
    end if;
    p_conta.conferido_em := now();
    p_conta.conferido_por := auth.uid();
    p_conta.conferido_por_nome := (select coalesce(nullif(left(clipping.nome_limpo(i.identity_data ->> 'full_name'), 200), ''), lower(u.email))
      from auth.users u left join auth.identities i on i.user_id = u.id and i.provider = 'google' where u.id = auth.uid() order by i.created_at limit 1);
  end if;
  update eventos.contas c
     set (setores, setor_na_ficha, setores_de_quem_compra, cidades, concorrentes, escopo, renovacao, quem_atende, conferido_em, conferido_por,
          conferido_por_nome)
       = (p_conta.setores, p_conta.setor_na_ficha, p_conta.setores_de_quem_compra, p_conta.cidades, p_conta.concorrentes, p_conta.escopo,
          p_conta.renovacao, p_conta.quem_atende, p_conta.conferido_em, p_conta.conferido_por, p_conta.conferido_por_nome)
   where c.marca = p_conta.marca;
  return eventos.versao_da_conta(p_conta.marca);
end $$;

-- 3. As rotas da conta logada ----------------------------------------------------------------------------------------

create function eventos.listar_contas()
returns table (marca text, nome text, setores text[], setor_na_ficha text, setores_de_quem_compra text[], cidades text[], concorrentes text[],
               escopo text, renovacao date, quem_atende text, conferido_em timestamptz, conferido_por_nome text, versao bigint)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  return query select c.marca, k.nome, c.setores, c.setor_na_ficha, c.setores_de_quem_compra, c.cidades, c.concorrentes, c.escopo, c.renovacao,
      c.quem_atende, c.conferido_em, c.conferido_por_nome, eventos.versao_da_conta(c.marca)
    from eventos.contas c join clipping.clientes k on k.marca = c.marca order by lower(k.nome), c.marca;
end $$;
comment on function eventos.listar_contas() is
  'As contas com perfil, por nome. versao é o que a conferir_conta e a corrigir_conta pedem. Quem não é membro recebe 42501, e não uma lista vazia.';

create function eventos.listar_mudancas_da_conta(p_marca text, p_depois_de bigint default 0)
returns table (id bigint, quando timestamptz, tipo text, campos jsonb, por_email text)
language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  return query select m.id, m.quando, m.tipo, m.campos, m.por_email from eventos.contas_mudancas m
    where m.marca = p_marca and m.id > coalesce(p_depois_de, 0) order by m.id;
end $$;
comment on function eventos.listar_mudancas_da_conta(text, bigint) is
  'A história do perfil de uma conta. Com p_depois_de igual à versão que a pessoa leu, só o que mudou desde então. por_email nulo: não foi uma pessoa logada.';

create function eventos.conferir_conta(p_marca text, p_versao bigint) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
begin
  perform eventos.exigir_membro();
  return eventos.gravar_conta(eventos.travar_conta(p_marca, p_versao), true);
end $$;
comment on function eventos.conferir_conta(text, bigint) is
  'Confirma o perfil como está: fica com o nome de quem confirmou e a data. Perfil sem setor: 23514. Mudou depois de p_versao: PT409. Devolve a versão nova.';

create function eventos.corrigir_conta(p_marca text, p_versao bigint, p_dados jsonb) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v eventos.contas;
begin
  perform eventos.exigir_membro();
  if p_dados = '{}' or p_dados ? 'setor_na_ficha' then
    raise exception 'eventos: p_dados vazio ou com campo que só a carga escreve' using errcode = '22P02';
  end if;
  v := eventos.com_perfil(eventos.travar_conta(p_marca, p_versao), p_dados);
  return eventos.gravar_conta(v, p_dados - 'quem_atende' <> '{}');
end $$;
comment on function eventos.corrigir_conta(text, bigint, jsonb) is
  'Corrige só os campos que vierem em p_dados; null limpa. O perfil fica conferido por quem corrigiu, a não ser que só quem_atende venha. Sem nenhum setor: 23514. Mudou depois de p_versao, em qualquer campo: PT409, e nada é gravado. Devolve a versão nova.';

create function eventos.corrigir_porta_voz(p_id bigint, p_nome text, p_cargo text, p_ativo boolean) returns bigint
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp as $$
declare v_antes jsonb; v_campos jsonb;
begin
  perform eventos.exigir_membro();
  select jsonb_build_object('nome', p.nome, 'cargo', p.cargo, 'ativo', p.ativo) into v_antes from clipping.porta_vozes p where p.id = p_id for update;
  perform clipping.corrigir_porta_voz(p_id, p_nome, p_cargo, p_ativo);
  select eventos.diferenca(v_antes, jsonb_build_object('nome', p.nome, 'cargo', p.cargo, 'ativo', p.ativo)) into v_campos
    from clipping.porta_vozes p where p.id = p_id;
  if v_campos <> '{}' then
    insert into eventos.porta_vozes_mudancas (porta_voz_id, campos, por, por_email)
    values (p_id, v_campos, auth.uid(), (select lower(u.email) from auth.users u where u.id = auth.uid()));
  end if;
  return p_id;
end $$;
comment on function eventos.corrigir_porta_voz(bigint, text, text, boolean) is
  'A clipping.corrigir_porta_voz, com as mesmas regras e os mesmos erros, mais a história do que mudou. Devolve o id.';

-- 4. A carga ---------------------------------------------------------------------------------------------------------

-- Uma linha do arquivo. Devolve o que aconteceu com a conta (nova, atualizada, igual, mantida ou fora) e o que o relatório conta dela.
-- mantida: o arquivo traz outro valor, e vale o do banco.
create function eventos.carregar_conta(p_linha jsonb) returns jsonb
language plpgsql volatile set search_path = pg_catalog, pg_temp as $$
declare
  v_campos constant text[] := '{setores,setores_de_quem_compra,cidades,concorrentes,escopo,renovacao,quem_atende}';
  v_marca text := p_linha ->> 'marca'; v_nome text := clipping.nome_limpo(p_linha ->> 'nome'); v_saida text := nullif(clipping.nome_limpo(p_linha ->> 'saida'), '');
  v_no_saas text; v_em text; v eventos.contas; v_quer jsonb; v_tem jsonb; v_mudam text[] := '{}'; v_ficam text[] := '{}'; v_faltam text[];
begin
  if p_linha ? 'saida' and v_saida is null or jsonb_typeof(p_linha -> 'perfil') is distinct from 'object' then
    raise exception 'eventos: saída sem motivo, ou linha sem perfil' using errcode = '22P02';
  end if;
  if p_linha - '{marca,nome,saida,perfil}'::text[] <> '{}' then  -- com "Saida" no lugar de "saida", a conta que saiu entraria
    raise exception 'eventos: linha com chave desconhecida' using errcode = '22P02';
  end if;
  select k.nome into v_no_saas from clipping.clientes k where k.marca = v_marca;
  if v_saida is not null then
    -- repetir a carga não registra a mesma saída outra vez
    if (select g.motivo from eventos.contas_cargas g where g.marca = v_marca order by g.id desc limit 1) is distinct from v_saida then
      insert into eventos.contas_cargas (marca, resultado, motivo) values (v_marca, 'fora', v_saida);
    end if;
    -- pela marca ou pelo nome: a que está no SaaS com outra marca também continua lá
    return jsonb_build_object('em', 'fora', 'ja_no_saas', v_no_saas is not null
      or exists (select 1 from clipping.clientes k where lower(clipping.nome_limpo(k.nome)) = lower(v_nome)));
  end if;

  -- a marca é de outro cliente, ou o cliente já existe com outra marca: gravar daria o perfil de uma conta a outra
  if v_no_saas is not null and lower(clipping.nome_limpo(v_no_saas)) is distinct from lower(v_nome) then
    raise exception 'eventos: a marca é de outro cliente' using errcode = '23505', constraint = 'marca_com_outro_nome';
  end if;
  if v_no_saas is null then
    if exists (select 1 from clipping.clientes k where lower(clipping.nome_limpo(k.nome)) = lower(v_nome)) then
      raise exception 'eventos: o cliente já existe com outra marca' using errcode = '23505', constraint = 'nome_com_outra_marca';
    end if;
    insert into clipping.clientes (marca, nome) values (v_marca, v_nome);
  end if;

  select c.* into v from eventos.contas c where c.marca = v_marca;
  if not found then
    v_em := 'nova';
    v.marca := v_marca;
    v := eventos.com_perfil(v, p_linha -> 'perfil');
    insert into eventos.contas select v.*;
  else
    v_tem := to_jsonb(v);
    v_quer := to_jsonb(eventos.com_perfil(v, p_linha -> 'perfil'));
    select coalesce(array_agg(d.key order by d.key collate "C") filter (where x.livre), '{}'),
           coalesce(array_agg(d.key order by d.key collate "C") filter (where not x.livre), '{}')
      into v_mudam, v_ficam
      from jsonb_each(v_quer) d,
           lateral (select case when d.key = 'quem_atende'
             then not exists (select 1 from eventos.contas_mudancas m where m.marca = v_marca and m.por is not null and m.campos ? 'quem_atende')
             else v.conferido_em is null end as livre) x
     where d.value <> 'null' and d.value <> v_tem -> d.key;  -- vazio no arquivo nunca apaga
    v_em := case when v_mudam <> '{}' then 'atualizada' when v_ficam <> '{}' then 'mantida' else 'igual' end;
    if v_mudam <> '{}' then
      v := jsonb_populate_record(v, (select jsonb_object_agg(d.key, d.value) from jsonb_each(v_quer) d where d.key = any (v_mudam)));
      perform eventos.gravar_conta(v, false);
    end if;
  end if;

  v_faltam := array(select c from unnest(v_campos) c where to_jsonb(v) -> c = 'null');
  if v_em in ('nova', 'atualizada') then
    insert into eventos.contas_cargas (marca, resultado, preenchidos, nao_encontrados, mantidos)
    values (v_marca, v_em, array(select c from unnest(v_campos) c where c <> all (v_faltam)), v_faltam, v_ficam);
  end if;
  return jsonb_build_object('em', v_em, 'ja_no_saas', v_no_saas is not null, 'conferida', v.conferido_em is not null,
                            'nao_encontrados', v_faltam, 'mudaram', v_mudam, 'mantidos', v_ficam);
end $$;

-- A API corta em 8 s o comando sem limite próprio; o PostgREST aplica o da função antes de chamá-la. Passou de 45 s, nada fica gravado.
create function eventos.carregar_contas(p_contas jsonb, p_gravar boolean default false) returns jsonb
language plpgsql volatile security definer set search_path = pg_catalog, pg_temp set statement_timeout = '45s' as $$
declare v_linha jsonb; i int; v_itens jsonb := '[]'; v_marcas text[] := '{}'; v_erros int := 0; v_estado text; v_regra text;
begin
  if jsonb_typeof(p_contas) is distinct from 'array' then
    raise exception 'eventos: p_contas tem de ser uma lista' using errcode = '22P02';
  end if;
  -- Quem corrige espera a carga acabar, e outra carga também. Depois disso, a versão que a pessoa leu já não vale, e ela é avisada.
  lock table eventos.contas in exclusive mode;
  begin
    for v_linha, i in select d.value, d.ordinality from jsonb_array_elements(p_contas) with ordinality d order by d.ordinality loop
      begin
        if v_linha ->> 'marca' = any (v_marcas) then
          raise exception 'eventos: a conta já veio nesta carga' using errcode = '23505', constraint = 'conta_repetida';
        end if;
        v_marcas := v_marcas || (v_linha ->> 'marca');
        v_itens := v_itens || (eventos.carregar_conta(v_linha) || jsonb_build_object('linha', i));
      exception when others then
        -- a mensagem e o detalhe do Postgres citam o valor recusado: sai só o nome da regra, ou o código do erro
        get stacked diagnostics v_estado = returned_sqlstate, v_regra = constraint_name;
        v_itens := v_itens || jsonb_build_object('em', 'com_erro', 'linha', i, 'erro', coalesce(nullif(v_regra, ''), v_estado));
        v_erros := v_erros + 1;
      end;
    end loop;
    if p_gravar is not true or v_erros > 0 then
      raise exception 'eventos: desfaz a simulação' using errcode = 'EV000';
    end if;
    return jsonb_build_object('gravado', true, 'contas', v_itens);
  exception when sqlstate 'EV000' then
    return jsonb_build_object('gravado', false, 'contas', v_itens);
  end;
end $$;
comment on function eventos.carregar_contas(jsonb, boolean) is
  'Carrega uma lista de contas: {"marca", "nome", "perfil": {campos}} ou, na que saiu, também "saida" com o motivo. Sem p_gravar = true, ou com uma linha com erro, nada fica gravado. Devolve {"gravado", "contas"}, um item por linha da lista, na ordem: em (nova, atualizada, igual, mantida, fora ou com_erro), ja_no_saas, conferida, nao_encontrados, mudaram e mantidos, os campos em que o arquivo traz outro valor e ficou o do banco.';

-- 5. Quem executa o quê ----------------------------------------------------------------------------------------------

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p where p.pronamespace = 'eventos'::regnamespace
              and p.proname in ('segmentos', 'lista_certa', 'diferenca', 'registrar_mudanca_da_conta', 'versao_da_conta', 'com_perfil', 'travar_conta',
                                'gravar_conta', 'listar_contas', 'listar_mudancas_da_conta', 'conferir_conta', 'corrigir_conta', 'corrigir_porta_voz',
                                'carregar_conta', 'carregar_contas') loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $$;

grant execute on function eventos.listar_contas() to authenticated;
grant execute on function eventos.listar_mudancas_da_conta(text, bigint) to authenticated;
grant execute on function eventos.conferir_conta(text, bigint) to authenticated;
grant execute on function eventos.corrigir_conta(text, bigint, jsonb) to authenticated;
grant execute on function eventos.corrigir_porta_voz(bigint, text, text, boolean) to authenticated;
grant usage on schema eventos to service_role;
grant execute on function eventos.carregar_contas(jsonb, boolean) to service_role;
