\set ON_ERROR_STOP on
-- O histórico de abordagens de 2023 a 2026 (migração historico_1): a carga, a
-- ligação com pessoas e empresas, a regra dos 180 dias no S01 e na fila da
-- Direito USP, o bloqueio e os avisos. Dados inventados.

insert into banco_central.empresas (chave, chave_fraca, nome, dominio, linkedin_url, icp, porte_faixa) values
 ('linkedin:empresa-a', false, 'Empresa A', 'empresa-a.com.br', 'https://www.linkedin.com/company/empresa-a/', 'sim', '51-200'),
 ('dominio:empresa-b.com', false, 'Empresa B', 'https://www.empresa-b.com/sobre', null, 'sim', '51-200'),
 ('nome:empresa c ltda', true, 'Empresa C Ltda', null, null, 'sim', '51-200'),
 ('nome:empresa d', true, 'Empresa D', null, null, 'sim', '51-200');

insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, apollo_id)
select 'linkedin:' || k, 'Pessoa ' || k, cargo, (select id from banco_central.empresas where nome = emp),
       'https://www.linkedin.com/in/' || k, ap
from (values
 ('h-recente', 'CMO', 'Empresa A', null),             -- histórico há 30 dias
 ('h-antigo', 'CMO', 'Empresa B', null),              -- histórico há 400 dias
 ('h-bloqueio', 'CMO', 'Empresa C Ltda', null),       -- recusou comunicação
 ('h-email', 'Diretora de Marketing', 'Empresa D', null), -- casa só pelo e-mail
 ('h-apollo', 'CMO', 'Empresa D', 'apo-77'),          -- casa só pelo id do Apollo
 ('h-limpo', 'VP de Marketing', 'Empresa A', null)    -- sem histórico; a empresa tem
) v(k, cargo, emp, ap);
insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
select id, 'email', 'Pessoa.Email@Empresa-D.com', 'teste' from banco_central.pessoas where chave = 'linkedin:h-email';

create function pg_temp.pessoa(k text) returns bigint language sql as $$ select id from banco_central.pessoas where chave = 'linkedin:' || k $$;
create function pg_temp.dia(n int) returns text language sql as $$ select to_char(current_date - n, 'YYYY-MM-DD') $$;

-- 1. A carga ---------------------------------------------------------------------------
do $$
declare r jsonb; r2 jsonb; p jsonb; n int;
begin
  p := jsonb_build_object('fonte', 'pipedrive', 'lote', 'teste', 'contatos', jsonb_build_array(
    -- perfil com maiúscula, barra e parâmetro: vira a chave do banco
    jsonb_build_object('id', '1', 'linkedin', 'https://www.LinkedIn.com/in/H-Recente/?utm=x', 'emails', jsonb_build_array('Fulano@Empresa-A.com.br'),
      'empresa', 'Empresa A', 'empresa_linkedin', 'https://www.linkedin.com/company/empresa-a',
      'abordagens', jsonb_build_array(
        jsonb_build_object('canal', 'email', 'primeira_em', pg_temp.dia(200), 'ultima_em', pg_temp.dia(30), 'quantidade', 4),
        jsonb_build_object('canal', 'ligacao', 'ultima_em', pg_temp.dia(60)))),
    jsonb_build_object('id', '2', 'linkedin', 'h-antigo', 'empresa', 'Empresa B', 'dominio', 'http://www.empresa-b.com/contato',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'whatsapp', 'primeira_em', pg_temp.dia(800), 'ultima_em', pg_temp.dia(400), 'quantidade', 2))),
    -- só e-mail pessoal: não dá empresa
    jsonb_build_object('id', '3', 'emails', jsonb_build_array('alguem@gmail.com', 'não é e-mail'),
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'negocio', 'ultima_em', pg_temp.dia(10)))),
    -- outra pessoa da Empresa A, que não está no banco, abordada há 20 dias
    jsonb_build_object('id', '4', 'emails', jsonb_build_array('outra@empresa-a.com.br'),
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(20)))),
    jsonb_build_object('id', '5', 'emails', jsonb_build_array('terceira@empresa-a.com.br'),
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'linkedin', 'ultima_em', pg_temp.dia(25)))),
    -- sem chave nenhuma: fica de fora
    jsonb_build_object('id', '6', 'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(5)))),
    -- data no futuro: o contato entra, a abordagem não
    jsonb_build_object('id', '7', 'emails', jsonb_build_array('futuro@empresa-x.com'),
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', to_char(current_date + 3, 'YYYY-MM-DD'))))
  ));
  r := banco_central.carga_abordagens_historicas(p, null, 'teste');
  assert (r ->> 'contatos_lidos')::int = 7 and (r ->> 'contatos_novos')::int = 6 and (r ->> 'sem_chave')::int = 1, 'carga 1: ' || r;
  assert (r ->> 'abordagens_novas')::int = 6 and (r ->> 'abordagens_recusadas')::int = 1, 'abordagens da carga 1: ' || r;
  assert (select situacao = 'com_divergencia' and tipo = 'historico' and terminada_em is not null from banco_central.cargas where id = (r ->> 'carga_id')::bigint),
    'a carga fica registrada, com divergência por causa da data no futuro';
  assert (select chave_linkedin = 'linkedin:h-recente' and emails = array['fulano@empresa-a.com.br']
                 and empresa_linkedin = 'empresa-a' and empresa_dominio = 'empresa-a.com.br' and empresa_nome_norm = 'empresaa'
            from banco_central.historico_contatos where id_na_fonte = '1'), 'chaves normalizadas no formato do banco';
  assert (select empresa_dominio = 'empresa-b.com' from banco_central.historico_contatos where id_na_fonte = '2'), 'domínio sem protocolo, www nem caminho';
  assert (select emails = array['alguem@gmail.com'] and empresa_dominio is null from banco_central.historico_contatos where id_na_fonte = '3'),
    'e-mail inválido sai e domínio pessoal não vira empresa';
  assert (select primeira_em = ultima_em and quantidade = 1 from banco_central.abordagens_historicas a
            join banco_central.historico_contatos c on c.id = a.contato_id where c.id_na_fonte = '1' and a.canal = 'ligacao'), 'sem primeira data, vale a última';

  -- a mesma carga de novo: nada muda e nada duplica

  r2 := banco_central.carga_abordagens_historicas(p, (r ->> 'carga_id')::bigint, 'teste');
  assert (r2 ->> 'contatos_novos')::int = 0 and (r2 ->> 'contatos_atualizados')::int = 0 and (r2 ->> 'contatos_iguais')::int = 6
     and (r2 ->> 'abordagens_novas')::int = 0 and (r2 ->> 'abordagens_atualizadas')::int = 0 and (r2 ->> 'abordagens_iguais')::int = 6, 'recarga igual: ' || r2;
  assert (select count(*) from banco_central.historico_contatos) = 6 and (select count(*) from banco_central.abordagens_historicas) = 6, 'sem duplicata';
  -- fora da auditoria (decisão de 25/11/2026): nenhuma linha lá, e nenhum gatilho nas duas tabelas
  assert (select count(*) from banco_central.auditoria where tabela in ('historico_contatos', 'abordagens_historicas')) = 0, 'o histórico não vai para a auditoria';
  assert not exists (select 1 from pg_trigger where tgname = 'zz_auditoria'
                      and tgrelid in ('banco_central.historico_contatos'::regclass, 'banco_central.abordagens_historicas'::regclass)), 'sem gatilho de auditoria';
  assert (select resumo -> 'lotes' -> 1 ->> 'contatos_iguais' from banco_central.cargas where id = (r ->> 'carga_id')::bigint) = '6',
    'a recarga fica registrada no resumo da carga, lote por lote';

  -- o que vem substitui o que havia; o bloqueio entra e não é desfeito
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
    jsonb_build_object('id', '2', 'bloqueio', 'descadastro', 'linkedin', 'h-antigo',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'whatsapp', 'primeira_em', pg_temp.dia(800), 'ultima_em', pg_temp.dia(390), 'quantidade', 3))))), null, 'teste');
  assert (r ->> 'contatos_atualizados')::int = 1 and (r ->> 'abordagens_atualizadas')::int = 1 and (r ->> 'com_bloqueio')::int = 1, 'atualização: ' || r;
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
    jsonb_build_object('id', '2', 'linkedin', 'h-antigo'))), null, 'teste');
  assert (select bloqueio = 'descadastro' and empresa_dominio = 'empresa-b.com' from banco_central.historico_contatos where id_na_fonte = '2'),
    'recarga sem bloqueio e sem empresa não desfaz o que havia';
  -- para os testes das filas, o h-antigo volta a não ter bloqueio
  update banco_central.historico_contatos set bloqueio = null where id_na_fonte = '2';

  -- lápide: quem pediu para sair do banco não volta pelo histórico
  -- (formato da migração lgpd_1: HMAC com o segredo do Vault)
  insert into vault.decrypted_secrets (name, decrypted_secret) values ('motim_lapide_segredo', 'segredo só de teste') on conflict do nothing;
  insert into banco_central.lapides (chave_hash, motivo)
  select h, 'eliminacao_lgpd' from unnest(banco_central.hashes_lapide(array['linkedin:apagada', 'email:apagada@empresa-y.com'])) h;
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'apollo', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'a1', 'linkedin', 'https://linkedin.com/in/apagada'),
    jsonb_build_object('id', 'a2', 'emails', jsonb_build_array('Apagada@empresa-y.com')))), null, 'teste');
  assert (r ->> 'fora_por_lapide')::int = 2 and (r ->> 'contatos_novos')::int = 0, 'lápide: ' || r;

  -- endereço do perfil repetido no cadastro de origem: vale o último /in/ (historico_3)
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'apollo', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'r1', 'linkedin', 'http://www.linkedin.com/in/http://www.linkedin.com/in/Nome-Um', 'emails', jsonb_build_array('r1@empresa-r.com')),
    jsonb_build_object('id', 'r2', 'linkedin', 'http://www.linkedin.com/in/https://br.linkedin.com/in/nome-dois/pt?u=/in/outro', 'emails', jsonb_build_array('r2@empresa-r.com')),
    jsonb_build_object('id', 'r3', 'linkedin', 'https://www.linkedin.com/in/joão-três/#sobre', 'emails', jsonb_build_array('r3@empresa-r.com')),
    jsonb_build_object('id', 'r4', 'linkedin', 'nome-quatro', 'emails', jsonb_build_array('r4@empresa-r.com')),
    jsonb_build_object('id', 'r5', 'linkedin', 'http://www.linkedin.com/in/https://www.linkedin.com/', 'emails', jsonb_build_array('r5@empresa-r.com')),
    jsonb_build_object('id', 'r6', 'linkedin', 'http://www.linkedin.com/in/www.linkedin.com/in/', 'emails', jsonb_build_array('r6@empresa-r.com')),
    jsonb_build_object('id', 'r7', 'linkedin', 'https://www.linkedin.com/pub/nome-sete/1/2/3', 'emails', jsonb_build_array('r7@empresa-r.com')))), null, 'teste');
  assert (select jsonb_object_agg(id_na_fonte, chave_linkedin) from banco_central.historico_contatos where id_na_fonte ~ '^r[1-7]$')
    = '{"r1": "linkedin:nome-um", "r2": "linkedin:nome-dois", "r3": "linkedin:jo%c3%a3o-tr%c3%aas", "r4": "linkedin:nome-quatro", "r5": null, "r6": null, "r7": null}'::jsonb,
    'endereço repetido: ' || (select jsonb_object_agg(id_na_fonte, chave_linkedin) from banco_central.historico_contatos where id_na_fonte ~ '^r[1-7]$')::text;
  delete from banco_central.historico_contatos where id_na_fonte ~ '^r[1-7]$';

  -- entradas inválidas param a carga inteira
  begin
    perform banco_central.carga_abordagens_historicas('{"fonte":"salesforce","contatos":[]}'::jsonb, null, 'teste');
    assert false, 'fonte desconhecida deveria falhar';
  exception when raise_exception then null; end;
  begin
    perform banco_central.carga_abordagens_historicas('{"fonte":"apollo","contatos":[{"id":"z","emails":["a@b.co"],"abordagens":[{"canal":"telegrama","ultima_em":"2024-01-01"}]}]}'::jsonb, null, 'teste');
    assert false, 'canal desconhecido deveria falhar';
  exception when check_violation then null; end;
  assert not exists (select 1 from banco_central.historico_contatos where id_na_fonte = 'z'), 'a carga que falha não deixa resto';
  raise notice 'HISTÓRICO: a carga normaliza as chaves, não duplica, não desfaz bloqueio e respeita a lápide';
end $$;

-- 2. A ligação com pessoas e empresas ----------------------------------------------------
do $$
declare r jsonb; z record;
begin
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'rd_station', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'pessoa.email@empresa-d.com', 'emails', jsonb_build_array('pessoa.email@empresa-d.com'), 'empresa', 'Empresa D',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email_marketing', 'primeira_em', pg_temp.dia(300), 'ultima_em', pg_temp.dia(100), 'quantidade', 9, 'precisao', 'estimada'))),
    jsonb_build_object('id', 'recusou@empresa-c.com', 'linkedin', 'h-bloqueio', 'emails', jsonb_build_array('recusou@empresa-c.com'),
      'empresa', 'EMPRESA C LTDA.', 'bloqueio', 'recusou_comunicacao'))), null, 'teste');
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'apollo', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'c-900', 'apollo_id', 'apo-77', 'emails', jsonb_build_array('outro.email@empresa-d.com'), 'empresa', 'Empresa D',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(500), 'precisao', 'inscricao'),
                                      jsonb_build_object('canal', 'linkedin', 'ultima_em', pg_temp.dia(480)))))), null, 'teste');

  assert (select casou_por from banco_central.v_historico_pessoa where pessoa_id = pg_temp.pessoa('h-recente')) = 'linkedin', 'casa pelo perfil';
  assert (select casou_por from banco_central.v_historico_pessoa where pessoa_id = pg_temp.pessoa('h-email')) = 'email', 'casa pelo e-mail, sem olhar maiúscula';
  assert (select casou_por from banco_central.v_historico_pessoa where pessoa_id = pg_temp.pessoa('h-apollo')) = 'apollo_id', 'casa pelo id do Apollo';
  assert not exists (select 1 from banco_central.v_historico_pessoa where pessoa_id = pg_temp.pessoa('h-limpo')), 'quem não tem histórico não casa';

  select * into z from banco_central.v_abordagens_historicas_pessoa where pessoa_id = pg_temp.pessoa('h-recente');
  assert z.ultima_em = current_date - 30 and z.primeira_em = current_date - 200 and z.quantidade = 5 and z.bloqueio is null, 'datas e quantidade da pessoa';
  assert z.aviso like 'histórico: Pipedrive %(e-mail, ligação)', 'aviso da pessoa: ' || z.aviso;
  select * into z from banco_central.v_abordagens_historicas_pessoa where pessoa_id = pg_temp.pessoa('h-bloqueio');
  assert z.bloqueio = 'recusou_comunicacao' and z.ultima_em is null and z.aviso = 'histórico: RD Station, recusou receber comunicação', 'bloqueio sem abordagem: ' || z.aviso;
  select * into z from banco_central.v_abordagens_historicas_pessoa where pessoa_id = pg_temp.pessoa('h-apollo');
  -- a ordem dos canais depende do idioma do banco; o teste não depende dela
  assert z.aviso like 'histórico: Apollo % (%)' and z.aviso like '%e-mail%' and z.aviso like '%LinkedIn%', 'aviso do Apollo: ' || z.aviso;

  -- pessoa que entra no banco depois casa sozinha, sem recarga
  insert into banco_central.pessoas (chave, nome) values ('linkedin:chegou-depois', 'Pessoa que chegou depois');
  insert into banco_central.contatos (pessoa_id, tipo, valor, origem) select id, 'email', 'outra@empresa-a.com.br', 'teste' from banco_central.pessoas where chave = 'linkedin:chegou-depois';
  assert (select ultima_em from banco_central.v_abordagens_historicas_pessoa where pessoa_id = pg_temp.pessoa('chegou-depois')) = current_date - 20,
    'quem entra depois já chega com o histórico';
  delete from banco_central.pessoas where chave = 'linkedin:chegou-depois';

  -- empresa: página do LinkedIn, domínio e, por último, nome
  select * into z from banco_central.v_abordagens_historicas_empresa e where e.empresa_id = (select id from banco_central.empresas where nome = 'Empresa A');
  assert z.pessoas = 3 and z.casou_por = 'linkedin' and z.ultima_em = current_date - 20, 'Empresa A: 3 pessoas do histórico, pela página e pelo domínio';
  assert z.aviso like 'empresa já abordada: Pipedrive %, 3 pessoas' and z.aviso not like '%pelo nome%', 'aviso da empresa: ' || z.aviso;
  select * into z from banco_central.v_abordagens_historicas_empresa e where e.empresa_id = (select id from banco_central.empresas where nome = 'Empresa B');
  assert z.pessoas = 1 and z.casou_por = 'dominio', 'Empresa B casa pelo domínio';
  select * into z from banco_central.v_abordagens_historicas_empresa e where e.empresa_id = (select id from banco_central.empresas where nome = 'Empresa D');
  assert z.pessoas = 2 and z.casou_por = 'nome' and z.aviso like '%(empresa casada só pelo nome)', 'Empresa D casa pelo nome, e o aviso diz: ' || z.aviso;
  assert not exists (select 1 from banco_central.v_abordagens_historicas_empresa e where e.empresa_id = (select id from banco_central.empresas where nome = 'Empresa C Ltda')),
    'bloqueio sem abordagem não vira aviso de empresa';

  -- o resumo só tem contagens
  assert (select contatos = 6 and com_abordagem = 5 and contatos_em_180_dias = 4 and pessoas_do_banco = 2 and pessoas_do_banco_em_180_dias = 1
            from banco_central.v_historico_resumo where fonte = 'pipedrive'), 'resumo do Pipedrive';
  assert (select com_bloqueio = 1 and abordagens = 9 from banco_central.v_historico_resumo where fonte = 'rd_station'), 'resumo da RD';
  assert not exists (select 1 from information_schema.columns
                      where table_schema = 'banco_central' and table_name = 'v_historico_resumo' and column_name <> 'fonte'
                        and data_type not in ('date', 'bigint', 'integer', 'numeric')), 'o resumo não tem coluna de texto além da fonte';
  raise notice 'HISTÓRICO: casa por perfil, e-mail e id; quem entra depois casa sozinho; empresa por página, domínio e nome';
end $$;

-- 3. O S01 -----------------------------------------------------------------------------
create function pg_temp.troca(k text, dias int) returns bigint language sql as $$
  select sinal_id from banco_central.s01_registra(pg_temp.pessoa(k), (select empresa_id from banco_central.pessoas where id = pg_temp.pessoa(k)),
    (select cargo from banco_central.pessoas where id = pg_temp.pessoa(k)),
    current_date - dias, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste', null, null, null, 'externa') $$;
do $$
declare z record;
begin
  perform pg_temp.troca('h-recente', 20); perform pg_temp.troca('h-antigo', 20); perform pg_temp.troca('h-bloqueio', 20);
  perform pg_temp.troca('h-email', 20); perform pg_temp.troca('h-limpo', 20);

  select * into z from banco_central.v_s01_avaliacao where pessoa_id = pg_temp.pessoa('h-recente');
  assert z.motivo_fora = 'abordado_nos_ultimos_180_dias' and not z.elegivel and z.pontua, 'histórico em 180 dias tira da fila e segue pontuando';
  select * into z from banco_central.v_s01_avaliacao where pessoa_id = pg_temp.pessoa('h-antigo');
  assert z.elegivel and z.motivo_fora is null and z.historico_pessoa like 'histórico: Pipedrive%' and z.historico_empresa like 'empresa já abordada:%',
    'histórico antigo: fica na fila, com o aviso';
  select * into z from banco_central.v_s01_avaliacao where pessoa_id = pg_temp.pessoa('h-bloqueio');
  assert z.motivo_fora = 'pediu_para_nao_ser_abordado', 'bloqueio do histórico vale como opt-out';
  select * into z from banco_central.v_s01_avaliacao where pessoa_id = pg_temp.pessoa('h-email');
  assert z.motivo_fora = 'abordado_nos_ultimos_180_dias', 'e-mail marketing em 180 dias também conta para a própria pessoa';
  -- a Empresa A tem 3 pessoas do histórico em 180 dias, e nenhuma soma no teto de 2
  select * into z from banco_central.v_s01_avaliacao where pessoa_id = pg_temp.pessoa('h-limpo');
  assert z.elegivel and z.outras_abordadas_na_empresa = 0 and z.historico_pessoa is null and z.historico_empresa like '%3 pessoas',
    'o histórico não soma no teto de 2 por empresa; vira aviso: ' || coalesce(z.historico_empresa, '(nulo)');
  assert (select historico_empresa from banco_central.v_s01_fila where sinal_id = z.sinal_id) = z.historico_empresa, 'a fila do S01 mostra o aviso';
  assert not exists (select 1 from banco_central.v_s01_fila f join banco_central.v_s01_avaliacao a on a.sinal_id = f.sinal_id
                      where a.pessoa_id in (pg_temp.pessoa('h-recente'), pg_temp.pessoa('h-bloqueio'), pg_temp.pessoa('h-email'))), 'quem saiu pela regra não está na fila';
  assert (select fora_por_motivo ->> 'abordado_nos_ultimos_180_dias' from banco_central.v_s01_resumo) = '2', 'o resumo do dia conta os dois';
  raise notice 'S01: 180 dias pelo histórico, bloqueio como opt-out, aviso na fila e teto de 2 por empresa sem o histórico';
end $$;

-- 4. A fila da Direito USP ---------------------------------------------------------------
do $$
declare z record; v_lista bigint := (select id from banco_central.listas where codigo = 'direito_usp'); v_and text;
begin
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status)
  select id, v_lista, 'na_fila' from banco_central.pessoas where chave in
    ('linkedin:h-recente', 'linkedin:h-antigo', 'linkedin:h-bloqueio', 'linkedin:h-limpo', 'linkedin:h-apollo');
  update banco_central.pessoas set papel = 'decisor' where chave like 'linkedin:h-%';

  select * into z from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-recente');
  assert z.ja_abordado and not z.elegivel, 'histórico em 180 dias tira da fila da Direito USP';
  select * into z from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-antigo');
  assert not z.ja_abordado and z.elegivel, 'histórico antigo fica na fila';
  select * into z from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-bloqueio');
  assert z.opt_out and z.motivo_saida = 'opt_out' and not z.elegivel, 'bloqueio do histórico sai como opt-out';
  select * into z from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-limpo');
  assert not z.ja_abordado and z.elegivel, 'sem histórico, continua elegível';

  -- toque enviado da Central em 180 dias: agora também tira da fila
  insert into banco_central.estrategias (codigo, nome) values ('t_hist', 'Estratégia de teste');
  insert into banco_central.cadencias (estrategia_id, codigo, nome) select id, 't_hist', 'Cadência de teste' from banco_central.estrategias where codigo = 't_hist';
  with i as (insert into banco_central.inscricoes (cadencia_id, pessoa_id, chave_contato)
             select (select id from banco_central.cadencias where codigo = 't_hist'), pg_temp.pessoa('h-limpo'), 't:h-limpo' returning id)
  insert into banco_central.toques (inscricao_id, envio, enviado_em, enviado_por) select id, 'enviado', now() - interval '10 days', 'bdr' from i;
  select * into z from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-limpo');
  assert z.ja_abordado and not z.elegivel, 'toque da Central em 180 dias tira da fila da Direito USP';
  assert (select origem from banco_central.v_abordados_180d where pessoa_id = pg_temp.pessoa('h-limpo')) = 'toques', 'a origem aparece';
  update banco_central.toques set enviado_em = now() - interval '200 days' where enviado_por = 'bdr'
     and inscricao_id in (select id from banco_central.inscricoes where chave_contato = 't:h-limpo');
  assert (select elegivel from banco_central.v_fila_direito_usp where id = pg_temp.pessoa('h-limpo')), 'toque com mais de 180 dias não tira';

  -- a aba: a coluna de andamento (a 12ª) traz os dois avisos, e a aba segue com 78 colunas
  select linha ->> 11 into v_and from banco_central.v_aba_usp_novembro where (linha ->> 77)::bigint = pg_temp.pessoa('h-antigo');
  assert v_and like 'histórico: Pipedrive%| empresa já abordada: Pipedrive%', 'andamento com os avisos: ' || coalesce(v_and, '(nulo)');
  select linha ->> 11 into v_and from banco_central.v_aba_usp_novembro where (linha ->> 77)::bigint = pg_temp.pessoa('h-apollo');
  assert v_and like 'histórico: Apollo%', 'andamento de quem casou pelo id do Apollo: ' || coalesce(v_and, '(nulo)');
  assert (select bool_and(jsonb_array_length(linha) = 78) from banco_central.v_aba_usp_novembro), 'a aba continua com 78 colunas';
  raise notice 'DIREITO USP: 180 dias pelo histórico e pelos toques da Central, bloqueio como opt-out e aviso na coluna de andamento';
end $$;

-- 5. As correções da revisão do PR 33 ----------------------------------------------------
insert into banco_central.empresas (chave, chave_fraca, nome, linkedin_url, icp) values
 ('nome:autonomo', true, 'Autônomo', null, null),
 ('linkedin:empresa-e', false, 'Empresa E', 'https://www.linkedin.com/company/empresa-e/', 'sim');
insert into banco_central.pessoas (chave, nome, linkedin_url) values
 ('email:so.chave@empresa-f.com', 'Pessoa só com chave de e-mail', null),
 ('salesnav:abc123', 'Pessoa com chave do Sales Navigator', 'https://www.linkedin.com/in/perfil-gravado/');
do $$
declare r jsonb; z record;
begin
  -- a regra do S01 tem as duas mudanças: a do PR 32 e a do histórico
  assert pg_get_viewdef('banco_central.v_s01_avaliacao'::regclass) ~ 'todos_os_canais_cortados'
     and pg_get_viewdef('banco_central.v_s01_avaliacao'::regclass) ~ 'v_abordagens_historicas_pessoa', 'a regra do PR 32 continua e o histórico entrou';

  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'apollo', 'contatos', jsonb_build_array(
    -- endereço antigo /pub/: o nome sozinho não vira chave, e o bloqueio não cai em ninguém do banco
    jsonb_build_object('id', 'pub-1', 'linkedin', 'https://www.linkedin.com/pub/h-limpo/1a/2b/3c', 'empresa', 'Outra', 'bloqueio', 'descadastro'),
    -- datas inválidas: recusadas e contadas, sem derrubar o lote
    jsonb_build_object('id', 'data-1', 'emails', jsonb_build_array('data1@empresa-x.com'), 'abordagens', jsonb_build_array(
      jsonb_build_object('canal', 'email', 'ultima_em', '2025-25-13'),
      jsonb_build_object('canal', 'linkedin', 'ultima_em', '03/04/2026'),
      jsonb_build_object('canal', 'ligacao', 'primeira_em', '2025-02-30', 'ultima_em', '2025-03-10'))),
    -- nome genérico de empresa não casa
    jsonb_build_object('id', 'gen-1', 'emails', jsonb_build_array('gen1@gmail.com'), 'empresa', 'AUTÔNOMO',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(300)))),
    -- a mesma pessoa em duas fontes conta uma vez na empresa
    jsonb_build_object('id', 'e-1', 'linkedin', 'mesma-pessoa', 'empresa_linkedin', 'empresa-e',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(400)))),
    -- quem só tem chave de e-mail ou só o perfil gravado também casa
    jsonb_build_object('id', 'f-1', 'emails', jsonb_build_array('So.Chave@empresa-f.com'),
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'email', 'ultima_em', pg_temp.dia(50)))),
    jsonb_build_object('id', 'g-1', 'linkedin', 'https://www.linkedin.com/in/perfil-gravado',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'linkedin', 'ultima_em', pg_temp.dia(60)))))), null, 'teste');
  assert (r ->> 'abordagens_recusadas')::int = 3 and (r ->> 'contatos_novos')::int = 6, 'datas inválidas recusadas e contadas: ' || r;
  assert (select chave_linkedin is null from banco_central.historico_contatos where id_na_fonte = 'pub-1'), 'endereço /pub/ fica sem chave';
  assert (select bloqueio from banco_central.v_abordagens_historicas_pessoa where pessoa_id = pg_temp.pessoa('h-limpo')) is null,
    'o descadastro do /pub/ não cai na pessoa do banco com o mesmo nome';
  assert not exists (select 1 from banco_central.v_abordagens_historicas_empresa e
                      where e.empresa_id = (select id from banco_central.empresas where chave = 'nome:autonomo')), 'nome genérico não casa empresa';

  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'pipedrive', 'contatos', jsonb_build_array(
    jsonb_build_object('id', 'e-2', 'linkedin', 'https://www.linkedin.com/in/mesma-pessoa', 'empresa_linkedin', 'empresa-e',
      'abordagens', jsonb_build_array(jsonb_build_object('canal', 'ligacao', 'ultima_em', pg_temp.dia(380)))))), null, 'teste');
  select * into z from banco_central.v_abordagens_historicas_empresa e where e.empresa_id = (select id from banco_central.empresas where chave = 'linkedin:empresa-e');
  assert z.pessoas = 1 and z.aviso like '%Apollo%' and z.aviso like '%Pipedrive%', 'a mesma pessoa em duas fontes conta uma vez: ' || z.pessoas || ' ' || z.aviso;

  assert (select casou_por from banco_central.v_historico_pessoa where pessoa_id = (select id from banco_central.pessoas where chave = 'email:so.chave@empresa-f.com')) = 'email',
    'casa pelo e-mail da chave';
  assert (select casou_por from banco_central.v_historico_pessoa where pessoa_id = (select id from banco_central.pessoas where chave = 'salesnav:abc123')) = 'linkedin',
    'casa pelo perfil gravado';
  raise notice 'REVISÃO: ordem com o PR 32, /pub/ sem chave, datas inválidas contadas, nome genérico, pessoa uma vez por empresa e chaves que não são o perfil';
end $$;

-- 6. Só o serviço do banco lê ------------------------------------------------------------
do $$
begin
  assert not exists (select 1 from information_schema.role_table_grants
                      where table_schema = 'banco_central' and grantee in ('anon', 'authenticated', 'service_role', 'PUBLIC')
                        and table_name in ('historico_contatos', 'abordagens_historicas', 'v_historico_pessoa', 'v_abordagens_historicas_pessoa',
                                           'v_abordagens_historicas_empresa', 'v_abordados_180d', 'v_historico_resumo')), 'ninguém de fora lê o histórico';
  assert (select bool_and(relrowsecurity) from pg_class where relname in ('historico_contatos', 'abordagens_historicas')
            and relnamespace = 'banco_central'::regnamespace), 'RLS ligada nas duas tabelas';
  raise notice 'HISTÓRICO: sem acesso de fora e com RLS';
end $$;
