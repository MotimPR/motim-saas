-- Motor de sinais, S01: a cadência dos alertas do motor.
--
-- Nome no Supabase: s01_cadencia_motor
-- Vem depois de s01_resumo_do_dia (20261125032202).
--
-- Cria uma função, s01_cadencia_motor(), e chama essa função uma vez, se a
-- estratégia já existir. Não altera tabela, visão nem outra função.
--
-- Depois da revisão da sessão do repositório (25/11/2026): a função marca o
-- autor na auditoria ("motor_sinais", origem "s01_cadencia_motor", quando quem
-- chama não disse quem é) e tem o acesso revogado, como as outras do banco.
--
-- O que é: a estratégia "sinais_novas_liderancas_marketing" já tem uma
-- cadência, a "principal", que vem da Central pela cópia diária, com as
-- pessoas que o BDR escolheu à mão. Os alertas do motor de sinais vão para uma
-- segunda cadência, "motor_s01", para o teste do sinal (contado pelos toques
-- com sinal_id) não se misturar com a primeira.
--
-- Combinado com a sessão do repositório em 25/11/2026, para a cópia diária não
-- acusar divergência:
--   - o código é "motor_s01" e a fonte é "motor_sinais" (referência "S01"). A
--     cópia só cria e atualiza cadências com o código que vem da planilha
--     ("principal" ou "principal_<hash>"), e o código é único por estratégia;
--   - as inscrições e os toques desta cadência também levam fonte diferente de
--     "central": o aviso "sumiu da aba" só olha inscrições com fonte "central";
--   - as pessoas desta cadência não entram como colunas na aba da Central;
--   - se a estratégia for encerrada na Central, a trava de estratégia fechada
--     vale também para esta cadência.
--
-- A cadência nasce "planejada" e vazia: nenhuma pessoa inscrita, nenhum toque.
-- Número de toques, dias, ordem dos canais e quem envia ficam sem valor até o
-- CEO escolher entre as duas opções de cadência (decisão do growth em
-- 25/11/2026). Nada é enviado por esta migração.

create function banco_central.s01_cadencia_motor() returns bigint
language plpgsql set search_path = '' as $$
declare v_estrategia bigint; v_id bigint; v_excluida timestamptz;
begin
  select id into v_estrategia from banco_central.estrategias
   where codigo = 'sinais_novas_liderancas_marketing' and excluido_em is null;
  if v_estrategia is null then
    raise exception 'a estratégia sinais_novas_liderancas_marketing não existe: ela vem da Central, pela cópia diária';
  end if;
  select id, excluido_em into v_id, v_excluida from banco_central.cadencias
   where estrategia_id = v_estrategia and codigo = 'motor_s01';
  -- apagar uma cadência só a marca como excluída. Devolver uma cadência excluída
  -- faria alguém inscrever gente nela sem saber: melhor parar e dizer.
  if v_excluida is not null then
    raise exception 'a cadência motor_s01 (id %) foi excluída em %: restaure antes de usar', v_id, to_char(v_excluida, 'DD/MM/YYYY');
  end if;
  if v_id is null then
    -- quem criou, para a auditoria: quem chamou, se disse quem é; senão, o motor
    perform set_config('app.usuario', coalesce(nullif(current_setting('app.usuario', true), ''), 'motor_sinais'), true);
    perform set_config('app.origem', coalesce(nullif(current_setting('app.origem', true), ''), 's01_cadencia_motor'), true);
    insert into banco_central.cadencias (estrategia_id, codigo, nome, situacao, fonte, fonte_ref)
    values (v_estrategia, 'motor_s01', 'Novas lideranças de marketing, pelo motor de sinais', 'planejada', 'motor_sinais', 'S01')
    returning id into v_id;
  end if;
  return v_id;
end;
$$;

comment on function banco_central.s01_cadencia_motor() is 'O id da cadência dos alertas do S01 (código motor_s01, fonte motor_sinais) na estratégia sinais_novas_liderancas_marketing. Cria a cadência, planejada e vazia, se ela ainda não existe. Falha se a estratégia não existe ou se a cadência foi excluída. Não inscreve ninguém e não cria toque.';

-- Como as outras funções do banco central: ninguém de fora executa.
revoke all on function banco_central.s01_cadencia_motor() from public, anon, authenticated, service_role;

-- No banco de verdade a estratégia já existe (veio da Central); num banco vazio,
-- como o de teste, a cadência só nasce quando alguém chamar a função.
do $$
begin
  if exists (select 1 from banco_central.estrategias
              where codigo = 'sinais_novas_liderancas_marketing' and excluido_em is null) then
    perform banco_central.s01_cadencia_motor();
  else
    raise notice 'estratégia sinais_novas_liderancas_marketing ausente: a cadência motor_s01 não foi criada agora';
  end if;
end $$;
