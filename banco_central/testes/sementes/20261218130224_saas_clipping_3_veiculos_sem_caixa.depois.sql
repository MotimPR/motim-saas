-- Limpeza da semente da saas_clipping_3 (MOT-525), logo depois da migração. Tira os veículos e as matérias de teste e
-- volta as duas sequências ao começo, para os testes do S01 e do S10 rodarem sobre o esquema clipping vazio, como antes
-- da semente. Antes de apagar, confere que só há dado da semente: depois da junção, 302 veículos (ids 1 a 311 sem os 9
-- que saíram, o 10 já como 'AdNews') e as 24 matérias de exemplo-clip3.test; nenhuma checagem.
-- Se uma migração de dado do clipping vier depois e a trava dela pedir este dado, mova esta limpeza para o .depois dela
-- (sementes/LEIA-ME.md).

do $antes$
declare v_n int;
begin
  select count(*) into v_n from clipping.veiculos;
  if v_n <> 302 then
    raise exception 'limpeza da semente saas_clipping_3: esperava 302 veículos e achou %; nada foi apagado', v_n;
  end if;
  if exists (select 1 from clipping.veiculos where id not between 1 and 311) then
    raise exception 'limpeza da semente saas_clipping_3: há veículo fora dos ids da semente; nada foi apagado';
  end if;
  select count(*) into v_n from clipping.materias;
  if v_n <> 24 or exists (select 1 from clipping.materias where url_canonica not like 'https://exemplo-clip3.test/%') then
    raise exception 'limpeza da semente saas_clipping_3: as matérias não são só as 24 da semente (achou %); nada foi apagado', v_n;
  end if;
  if exists (select 1 from clipping.checagens) then
    raise exception 'limpeza da semente saas_clipping_3: há checagem; nada foi apagado';
  end if;
end $antes$;

delete from clipping.materias;
delete from clipping.veiculos;

alter table clipping.materias alter column id restart with 1;
alter table clipping.veiculos alter column id restart with 1;

do $depois$
begin
  if exists (select 1 from clipping.veiculos) or exists (select 1 from clipping.materias) then
    raise exception 'limpeza da semente saas_clipping_3: sobrou veículo ou matéria';
  end if;
end $depois$;
