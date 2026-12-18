-- Deriva de grant antes da cockpit_4 (MOT-499): alguém deu execute a mais nas leituras do Cockpit depois da cockpit_2 e
-- da cockpit_3. O create or replace da cockpit_4 mantém o ACL que encontrar, então só o revoke dela limpa isto; os
-- ensaios (f2, r1) conferem que ninguém de fora segue executando. Aplicado pelo run_local_2.sh e pelo mutantes_2.py
-- logo antes da cockpit_4.
grant execute on function cockpit.ler_fila_do_dia(date) to public, anon, service_role;
grant execute on function cockpit.ler_relacionamentos(date) to public, anon, service_role;
