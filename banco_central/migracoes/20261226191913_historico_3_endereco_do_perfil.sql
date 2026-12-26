-- Histórico de abordagens: o endereço do perfil repetido na carga (MOT-563).
-- Nome no Supabase: historico_3_endereco_do_perfil. Vem depois da historico_2_optout_hubspot.
--
-- Alguns cadastros de origem trazem o endereço do perfil repetido, no formato
-- https://www.linkedin.com/in/https://www.linkedin.com/in/<nome>. A carga lia o primeiro /in/ e guardava "https:" no
-- lugar do nome. O banco_central/cargas/historico/monta_lotes.py já entrega o endereço limpo; esta migração faz a função
-- banco_central.carga_abordagens_historicas ler do mesmo jeito, para o lote montado por outro caminho.
--
-- O que muda, só na leitura do campo "linkedin" do lote:
--   - vale o último /in/ do endereço, sem o que vem depois de ? ou #;
--   - endereço repetido e cortado no meio (sobra "https:" ou o site no lugar do nome) fica sem chave de perfil.
-- O endereço comum e o nome sozinho dão a mesma chave de antes. Nenhuma tabela, visão ou permissão muda, e nenhum dado é
-- gravado. A função é alterada a partir do texto que está no banco, como na historico_2.

do $do$
declare
  d text; n int;
  velho constant text := $q$v_li := case when v_li ~ '/' then substring(v_li from '/in/([^/?#[:space:]]+)') else v_li end;$q$;
  novo constant text := $q$-- endereço repetido (/in/https://www.linkedin.com/in/<nome>): vale o último /in/
    v_li := case when v_li ~ '/' then substring(regexp_replace(v_li, '[?#].*$', '') from '^.*/in/([^/[:space:]]+)') else v_li end;
    v_li := case when v_li !~* '^(https?:|.*linkedin\.com)$' then v_li end;$q$;
begin
  d := pg_get_functiondef('banco_central.carga_abordagens_historicas(jsonb, bigint, text)'::regprocedure);
  n := (length(d) - length(replace(d, velho, ''))) / length(velho);
  if n <> 1 then raise exception 'carga_abordagens_historicas: o texto não é o esperado (%); nada foi mudado', n; end if;
  execute replace(d, velho, novo);
end $do$;
