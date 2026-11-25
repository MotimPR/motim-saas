\set ON_ERROR_STOP on
-- O opt-out de e-mail do HubSpot como bloqueio (migração historico_2). Dados inventados.

insert into banco_central.empresas (chave, chave_fraca, nome, icp, porte_faixa) values
 ('linkedin:empresa-h', false, 'Empresa H', 'sim', '51-200');
insert into banco_central.pessoas (chave, nome, cargo, empresa_id, linkedin_url, papel)
select 'linkedin:' || k, 'Pessoa ' || k, 'CMO', (select id from banco_central.empresas where chave = 'linkedin:empresa-h'),
       'https://www.linkedin.com/in/' || k, 'decisor'
from (values ('hs-optout'), ('hs-livre')) v(k);
insert into banco_central.contatos (pessoa_id, tipo, valor, origem)
select id, 'email', 'livre@empresa-h.com', 'teste' from banco_central.pessoas where chave = 'linkedin:hs-livre';

do $$
declare r jsonb; z record; v_lista bigint := (select id from banco_central.listas where codigo = 'direito_usp');
begin
  r := banco_central.carga_abordagens_historicas(jsonb_build_object('fonte', 'hubspot', 'contatos', jsonb_build_array(
    jsonb_build_object('id', '9001', 'hubspot_id', '9001', 'linkedin', 'https://www.linkedin.com/in/hs-optout/', 'bloqueio', 'descadastro'),
    jsonb_build_object('id', '9002', 'hubspot_id', '9002', 'emails', jsonb_build_array('Outra@empresa-h.com'), 'bloqueio', 'descadastro'))), null, 'teste');
  assert (r ->> 'contatos_novos')::int = 2 and (r ->> 'com_bloqueio')::int = 2 and (r ->> 'abordagens_novas')::int = 0, 'carga do HubSpot: ' || r;

  select * into z from banco_central.v_abordagens_historicas_pessoa where pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:hs-optout');
  assert z.bloqueio = 'descadastro' and z.aviso = 'histórico: HubSpot, pediu descadastro', 'aviso do opt-out: ' || coalesce(z.aviso, '(nulo)');
  assert not exists (select 1 from banco_central.v_abordagens_historicas_pessoa where pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:hs-livre')),
    'outro e-mail da mesma empresa não bloqueia ninguém';
  assert not exists (select 1 from banco_central.v_abordagens_historicas_empresa where empresa_id = (select id from banco_central.empresas where chave = 'linkedin:empresa-h')),
    'opt-out sem abordagem não vira aviso de empresa';

  -- S01: o opt-out tira a pessoa como pedido para não ser abordado
  perform banco_central.s01_registra(p.id, p.empresa_id, p.cargo, current_date - 15, 'periodo_do_cargo', 'cowork_sales_navigator', 'Troca de teste', null, null, null, 'externa')
     from banco_central.pessoas p where p.chave in ('linkedin:hs-optout', 'linkedin:hs-livre');
  assert (select motivo_fora from banco_central.v_s01_avaliacao where pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:hs-optout')) = 'pediu_para_nao_ser_abordado',
    'o opt-out do HubSpot tira do S01';
  assert (select elegivel from banco_central.v_s01_avaliacao where pessoa_id = (select id from banco_central.pessoas where chave = 'linkedin:hs-livre')), 'a outra pessoa segue elegível';

  -- Direito USP: sai como opt-out
  insert into banco_central.pessoa_lista (pessoa_id, lista_id, status)
  select id, v_lista, 'na_fila' from banco_central.pessoas where chave = 'linkedin:hs-optout';
  assert (select opt_out and motivo_saida = 'opt_out' and not elegivel from banco_central.v_fila_direito_usp
           where id = (select id from banco_central.pessoas where chave = 'linkedin:hs-optout')), 'o opt-out do HubSpot tira da fila da Direito USP';

  -- fonte desconhecida continua recusada
  begin
    perform banco_central.carga_abordagens_historicas('{"fonte":"salesforce","contatos":[]}'::jsonb, null, 'teste');
    assert false, 'fonte desconhecida deveria falhar';
  exception when raise_exception then null; end;
  raise notice 'HUBSPOT: opt-out vira bloqueio, com aviso, no S01 e na Direito USP, sem aviso de empresa';
end $$;
