-- Migração repositorio_22_ordem_dos_canais (MOT-571). A aplicar depois da revisão e do OK do Felipe, fora da janela da
-- cópia diária (nunca entre 09h00 e 10h30 UTC).
--
-- Dado, não estrutura. Grava ordem_canais e n_toques nas cadências 11 (APAS Tech), 12 (Superminas) e 19 (Direito USP),
-- na ordem confirmada pelo Felipe em 24/12/2026. Só a cockpit.ler_fila_do_dia lê as duas colunas (cockpit_6): sem elas,
-- 56 pessoas da Fila de hoje aparecem com "sem canal". Com elas, 52 ganham o canal do passo. As outras 4 não dependem
-- da ordem: 2 têm o toque planejado sem canal na Central, e 2 são da aba de avulsos.
-- n_toques é o tamanho da ordem. Passa a valer no lugar da última copy para dizer quem terminou a cadência; na 11 e na
-- 12 os dois números são iguais, e a 19 não tem copy nem ninguém perto do fim. Medido em 24/12/2026: atrasadas, paradas
-- e terminadas não mudam.
-- A coluna dias não muda: valem os 5 dias úteis para todas (MOT-478).
-- A cópia diária não desfaz: ela só cria cadência nova, nunca atualiza a que existe.
--
-- Travas (para com erro e não muda nada): a cadência não é a principal da estratégia esperada, está excluída ou já tem
-- ordem_canais ou n_toques; ou há copy além do último toque da ordem, o que tiraria gente da Fila. Rodar de novo dá erro,
-- porque as colunas já estão preenchidas. Num banco sem nenhuma das três (o ensaio da cadeia), não faz nada.
-- Para desfazer: banco_central.restaurar(id) nas três linhas da auditoria com a origem abaixo.
-- Ensaio e mutantes: banco_central/testes/repositorio/ensaio_22.py.

set local lock_timeout = '15s';

do $$
declare
  c record;
begin
  if not exists (select 1 from banco_central.cadencias where id in (11, 12, 19)) then
    raise notice 'repositorio_22: banco sem as cadências 11, 12 e 19 (banco de ensaio); nada a fazer';
    return;
  end if;
  perform set_config('app.usuario', 'migração repositorio_22 (MOT-571)', true);
  perform set_config('app.origem', 'repositorio_22: ordem dos canais', true);

  for c in
    select * from (values
      (11, 'apas_tech', array['LinkedIn', 'E-mail', 'LinkedIn', 'E-mail', 'WhatsApp', 'E-mail', 'WhatsApp']),
      (12, 'superminas', array['LinkedIn', 'E-mail', 'LinkedIn', 'E-mail', 'WhatsApp', 'Telefone', 'LinkedIn',
                               'WhatsApp', 'E-mail', 'Telefone', 'LinkedIn', 'E-mail', 'WhatsApp']),
      (19, 'usp_direito_novembro', array['LinkedIn', 'LinkedIn', 'E-mail', 'WhatsApp', 'LinkedIn', 'E-mail', 'LinkedIn'])
    ) v(id, estrategia, ordem)
  loop
    if exists (select 1 from banco_central.copies cp
                where cp.cadencia_id = c.id and cp.excluido_em is null and cp.toque_n > cardinality(c.ordem)) then
      raise exception 'repositorio_22: a cadência % tem copy além do toque %; nada mudou', c.id, cardinality(c.ordem);
    end if;
    -- a conferência e a gravação são o mesmo comando: ninguém preenche as colunas entre uma e outra
    update banco_central.cadencias x
       set ordem_canais = c.ordem, n_toques = cardinality(c.ordem)
      from banco_central.estrategias e
     where x.id = c.id and e.id = x.estrategia_id and e.codigo = c.estrategia and x.codigo = 'principal'
       and x.excluido_em is null and x.ordem_canais is null and x.n_toques is null;
    if not found then
      raise exception 'repositorio_22: a cadência % não está como medido em 24/12/2026 (a principal de %, não excluída, sem ordem_canais e sem n_toques); nada mudou', c.id, c.estrategia;
    end if;
  end loop;
end $$;
