\set ON_ERROR_STOP on
-- A cadência dos alertas do S01: nasce planejada e vazia, com fonte própria, e
-- a função é segura de chamar de novo. Dados inventados.
do $$
declare ok boolean; a bigint; b bigint; e bigint; c record;
begin
  -- banco vazio: a migração não criou nada e a função recusa sem a estratégia
  assert (select count(*) from banco_central.cadencias where codigo = 'motor_s01') = 0, 'sem estratégia, a migração não cria a cadência';
  begin perform banco_central.s01_cadencia_motor(); ok := false; exception when others then ok := true; end;
  assert ok, 'sem a estratégia, a função devia falhar';

  -- a estratégia chega da Central com a cadência principal
  insert into banco_central.estrategias (codigo, nome, situacao, fonte)
  values ('sinais_novas_liderancas_marketing', 'Sinais: novas lideranças de marketing', 'em_andamento', 'central') returning id into e;
  insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao, fonte)
  values (e, 'principal', 'Novas lideranças de marketing', 'em_andamento', 'central');

  a := banco_central.s01_cadencia_motor();
  select * into c from banco_central.cadencias where id = a;
  assert c.estrategia_id = e and c.codigo = 'motor_s01' and c.situacao = 'planejada', 'planejada, na estratégia certa';
  assert c.fonte = 'motor_sinais' and c.fonte_ref = 'S01', 'fonte própria, diferente da central: ' || c.fonte;
  assert c.n_toques is null and c.dias is null and c.ordem_canais is null and c.quem_envia is null and c.conta_envio is null,
    'toques, dias, canais e quem envia ficam sem valor até a decisão do CEO';
  assert (select count(*) from banco_central.inscricoes where cadencia_id = a) = 0, 'nenhuma pessoa inscrita';
  -- autor na auditoria: ninguém disse quem é, então fica o motor
  assert c.criado_por = 'motor_sinais', 'autor da criação: ' || c.criado_por;
  assert current_setting('app.origem', true) = 's01_cadencia_motor', 'origem marcada para a auditoria';
  -- ninguém de fora executa a função
  assert not has_function_privilege('public', 'banco_central.s01_cadencia_motor()', 'execute')
     and not has_function_privilege('anon', 'banco_central.s01_cadencia_motor()', 'execute')
     and not has_function_privilege('authenticated', 'banco_central.s01_cadencia_motor()', 'execute')
     and not has_function_privilege('service_role', 'banco_central.s01_cadencia_motor()', 'execute'), 'acesso revogado';

  -- chamar de novo devolve a mesma cadência e não cria outra
  b := banco_central.s01_cadencia_motor();
  assert a = b and (select count(*) from banco_central.cadencias where estrategia_id = e) = 2, 'a função não duplica';
  -- a cadência principal, da Central, não foi tocada
  assert (select situacao = 'em_andamento' and fonte = 'central' from banco_central.cadencias where estrategia_id = e and codigo = 'principal');

  -- depois da aprovação, a situação muda e a função continua devolvendo a mesma
  update banco_central.cadencias set situacao = 'em_andamento' where id = a;
  assert banco_central.s01_cadencia_motor() = a and (select situacao = 'em_andamento' from banco_central.cadencias where id = a),
    'a função não volta a situação para planejada';
  raise notice 'CADÊNCIA DO MOTOR: planejada, vazia, com fonte própria e sem duplicar';
end $$;

-- quem chama dizendo quem é fica como autor, e a função não troca esse nome
do $$
declare a bigint; ok boolean;
begin
  -- apagar só marca como excluída: a função não devolve cadência excluída
  delete from banco_central.cadencias where codigo = 'motor_s01';
  assert (select excluido_em is not null from banco_central.cadencias where codigo = 'motor_s01'), 'apagar vira marcação';
  begin perform banco_central.s01_cadencia_motor(); ok := false; exception when others then ok := true; end;
  assert ok, 'com a cadência excluída, a função devia falhar';
  -- apagada de vez, a função cria de novo
  perform set_config('app.apagar_de_vez', 'on', true);
  delete from banco_central.cadencias where codigo = 'motor_s01';
  perform set_config('app.apagar_de_vez', '', true);
  assert (select count(*) from banco_central.cadencias where codigo = 'motor_s01') = 0;
  perform set_config('app.usuario', 'growth', true);
  a := banco_central.s01_cadencia_motor();
  assert (select criado_por = 'growth' from banco_central.cadencias where id = a), 'quem chamou fica como autor';
  assert current_setting('app.usuario', true) = 'growth', 'a função não troca o autor de quem chamou';
  raise notice 'CADÊNCIA DO MOTOR: autor na auditoria, acesso revogado e cadência excluída recusada';
end $$;
