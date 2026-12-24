"""Mutantes da saas_clipping_7 (MOT-541): cada um tira ou afrouxa uma guarda e tem de morrer no ensaio 7_site_do_veiculo.sql.
O motor é o do mutantes_6.py (um Postgres 17 descartável, um banco clonado por mutante); aqui mudam a migração, o ensaio, a
base (com a saas_clipping_6 aplicada) e a lista.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_7.py
Sai 0 só se todos os mutantes morrerem e o original passar.
"""
import importlib.util
import os
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("mutantes_6", AQUI / "mutantes_6.py")
motor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(motor)

motor.BASE = [*motor.BASE, motor.ARQ]
motor.ARQ = motor.MIG / "20261224040721_saas_clipping_7_site_do_veiculo.sql"
motor.ENSAIO = AQUI / "7_site_do_veiculo.sql"
motor.NOME = f"saas-clipping-mutantes7-{os.getpid()}"
motor.NUMERO = 7
motor.CASOS = {f"c{i}" for i in range(1, 15)}

FORA = "from public, anon, authenticated, service_role;\n"
motor.MUTANTES = [
    # o que é um site
    ("rede_social_vale", "'facebook\\.com|fb\\.com", "'fb\\.com"),
    ("tiktok_vale", "tiktok\\.com|", ""),
    ("onedrive_da_empresa_vale", "sharepoint\\.com|", ""),
    ("medium_vale", "'^(medium|", "'^("),
    ("secao_do_medium_proibida", "(medium|issuu|yumpu)\\.com$'", "(medium|issuu|yumpu)\\.com'"),
    ("com_br_vale", "'(com|net", "'(net"),
    ("blog_da_plataforma_proibido", "~ ('^('", "~ ('(^|\\.)('"),
    ("porta_sem_ancora", "[0-9]*(?=/|$)", "[0-9]*"),
    ("encurtador_vale", "'bit\\.ly|", "'"),
    ("drive_vale", "'google\\.com|", "'"),
    ("proibido_por_pedaco", "~ ('(^|\\.)('", "~ ('('"),
    ("proibido_sem_fim", "web\\.archive\\.org'\n    ')$')", "web\\.archive\\.org'\n    ')')"),
    ("plataforma_sem_fim", "eco)\\.br'\n    ')$')", "eco)\\.br'\n    ')')"),
    ("proibido_na_secao", "select split_part(p_site, '/', 1) ~", "select p_site ~"),
    ("limpo_com_www", "  v := regexp_replace(v, '^(www[0-9]*\\.)+', '');\n", ""),
    ("limpo_um_www_so", "'^(www[0-9]*\\.)+'", "'^(www[0-9]*\\.)'"),
    ("limpo_lixo_vira_vazio", "  v := rtrim(v, '/');\n", "  v := rtrim(v, '/');\n  if v = '' then return null; end if;\n"),
    ("limpo_com_porta", "  v := regexp_replace(v, '^([^/:]*):[0-9]*(?=/|$)', '\\1');\n", ""),
    ("limpo_com_consulta", "  v := regexp_replace(v, '[?#].*$', '');\n", ""),
    ("limpo_com_barra", "  v := rtrim(v, '/');\n", ""),
    ("limpo_com_maiuscula", "v := lower(clipping.url_limpa(p_texto));", "v := clipping.url_limpa(p_texto);"),
    ("limpo_aceita_proibido", "  if clipping.site_proibido(v) then", "  if false then"),
    ("limpo_varias_secoes", "(/[a-z0-9._~-]+)?$' or length(v)", "(/[a-z0-9._~-]+)*$' or length(v)"),
    ("limpo_sem_teto", " or length(v) > 200 then", " then"),
    ("limpo_vazio_erro", "  if v = '' then\n    return null;\n  end if;\n", ""),
    # o cadastro
    ("cadastro_www", "    length(site) <= 200 and site !~ '^www[0-9]*\\.' and not clipping.site_proibido(site)\n    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),\n  -- \"is",
     "    length(site) <= 200 and not clipping.site_proibido(site)\n    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),\n  -- \"is"),
    ("check_nulo_passa", "site_em is not null)) is true);", "site_em is not null)));"),
    ("automatico_com_autor", "site_em is not null and site_por is null)", "site_em is not null)"),
    ("automatico_sem_site", "'automatico' and site is not null and", "'automatico' and"),
    ("confirmado_sem_data", "site_preenchimento = 'confirmado' and site_em is not null", "site_preenchimento = 'confirmado'"),
    ("vazio_com_site", "site_preenchimento is null and site is null and", "site_preenchimento is null and"),
    # a correção pelo membro
    ("sem_membro", "if not coalesce((select saas.e_membro()), false) then", "if false then"),
    ("corrigir_invoker", "volatile\nsecurity definer", "volatile\nsecurity invoker"),
    ("sem_autor", "site_por = (select auth.uid())", "site_por = null"),
    ("grava_automatico", "site_preenchimento = 'confirmado', site_em = now(), site_por = (select auth.uid())", "site_preenchimento = 'automatico', site_em = now(), site_por = null"),
    ("nome_com_caixa", "where lower(nome) = lower(btrim(p_veiculo))", "where nome = btrim(p_veiculo)"),
    ("nome_com_espaco", "lower(btrim(p_veiculo))", "lower(p_veiculo)"),
    ("veiculo_inexistente_calado", "  if not found then", "  if false then"),
    ("corrigir_para_anon", "(text, text) from public, anon, service_role;", "(text, text) from service_role;"),
    # a sugestão e o preenchimento
    ("com_excluida", "     where m.excluida_em is null\n  ), contados", "  ), contados"),
    ("sugere_o_de_menos", "filter (where c.vale))[1]", "filter (where c.vale))[2]"),
    ("ordem_por_menos_materias", "(array_agg(c.host order by c.n desc,", "(array_agg(c.host order by c.n,"),
    ("rede_social_conta", "             and not clipping.site_proibido(l.host) as vale", "             as vale"),
    ("www1_fica", "'^www[0-9]*\\.', '') as host", "'^www\\.', '') as host"),
    ("consulta_no_host", "'^https://([^/?#]+)'", "'^https://([^/]+)'"),
    ("compartilhado_sem_duvida", "           when o.nomes is not null then 'site_compartilhado'\n", ""),
    ("varios_sem_duvida", "           when p.quantos > 1 then 'varios_sites'\n", ""),
    ("secao_cadastrada_ignorada", "split_part(x.site, '/', 1) from", "x.site from"),
    ("host_longo_sugerido", " and length(l.host) <= 200", ""),
    ("ignora_cadastrado", "    union\n    select x.id, split_part(x.site, '/', 1) from clipping.veiculos x where x.site is not null\n", ""),
    ("sugere_preenchido", "   where v.site_preenchimento is null\n   order by v.id;\n$$", "   order by v.id;\n$$"),
    ("preenche_com_duvida", "and s.motivo = 'sem_duvida' and", "and s.sugestao is not null and"),
    ("sugestao_para_membro", "revoke all on function clipping.sites_sugeridos() " + FORA, "revoke all on function clipping.sites_sugeridos() from public, anon, service_role;\n"),
    ("preencher_para_membro", "revoke all on function clipping.preencher_sites() " + FORA, "revoke all on function clipping.preencher_sites() from public, anon, service_role;\n"),
    # a medição
    ("semrush_sem_site", "(site is not null and base is not null)", "(base is not null)"),
    ("semrush_sem_base", "(site is not null and base is not null)", "(site is not null)"),
    ("base_livre", "  add constraint veiculo_audiencia_base check (base ~ '^(mobile-)?[a-z]{2}(-ext)?$'),\n", ""),
    ("medicao_de_rede_social", "not clipping.site_proibido(site)\n    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),\n  add constraint veiculo_audiencia_base",
     "true\n    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),\n  add constraint veiculo_audiencia_base"),
    ("zero_recusado", "check (valor >= 0)", "check (valor > 0)"),
    ("negativo_aceito", "check (valor >= 0)", "check (valor >= -1)"),
    ("fuso_utc", "at time zone 'America/Sao_Paulo')::date)", "at time zone 'UTC')::date)"),
    ("medicao_sem_formato", "    and site ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9](/[a-z0-9._~-]+)?$'),\n  add constraint veiculo_audiencia_base", "    ),\n  add constraint veiculo_audiencia_base"),
    ("medicao_sem_teto", "add constraint veiculo_audiencia_site check (\n    length(site) <= 200 and", "add constraint veiculo_audiencia_site check ("),
    ("cadastro_sem_teto", "add constraint veiculos_site check (\n    length(site) <= 200 and", "add constraint veiculos_site check ("),
    ("mes_em_curso", "mes_referencia < date_trunc", "mes_referencia <= date_trunc"),
    ("mes_anterior_recusado", "mes_referencia < date_trunc", "mes_referencia + 31 < date_trunc"),
    ("chave_nulos_distintos", "unique nulls not distinct", "unique"),
    ("chave_sem_site", "mes_referencia, site, base)", "mes_referencia, base)"),
    ("chave_sem_base", "mes_referencia, site, base)", "mes_referencia, site)"),
    ("sem_grant_insert", "grant insert (site, base) on clipping.veiculo_audiencia to service_role;\n", ""),
    ("grant_update", "grant insert (site, base) on", "grant insert (site, base), update (site) on"),
    ("grant_update_valor", "grant insert (site, base) on", "grant insert (site, base), update (valor) on"),
    ("grant_update_base", "grant insert (site, base) on", "grant insert (site, base), update (base) on"),
    *((f"grant_update_{c}", "grant insert (site, base) on", f"grant insert (site, base), update ({c}) on")
      for c in ("id", "veiculo_id", "metrica", "mes_referencia", "fonte", "criado_em")),
    ("grant_insert_id", "grant insert (site, base) on", "grant insert (site, base, id) on"),
    ("grant_criado_em", "grant insert (site, base) on", "grant insert (site, base, criado_em) on"),
    ("rls_desligada", "grant insert (site, base) on clipping.veiculo_audiencia to service_role;\n", "grant insert (site, base) on clipping.veiculo_audiencia to service_role;\nalter table clipping.veiculo_audiencia disable row level security;\n"),
    ("rls_nao_forcada", "grant insert (site, base) on clipping.veiculo_audiencia to service_role;\n", "grant insert (site, base) on clipping.veiculo_audiencia to service_role;\nalter table clipping.veiculo_audiencia no force row level security;\n"),
    # a leitura
    ("site_antigo_conta", "a on a.site is null and a.veiculo_id = c.id", "a on a.veiculo_id = c.id"),
    ("sem_site_some", "a on a.site is null and a.veiculo_id = c.id", "a on false"),
    ("site_de_outro_nao_conta", "a on a.site = c.site", "a on a.site = c.site and a.veiculo_id = c.id"),
    ("site_medido_duas_vezes", "create unique index veiculo_audiencia_uma_por_site on clipping.veiculo_audiencia (site, metrica, fonte, mes_referencia, base)\n  nulls not distinct", "create index veiculo_audiencia_uma_por_site on clipping.veiculo_audiencia (site, metrica, fonte, mes_referencia, base)\n "),
    ("mes_do_site_sem_base", "(site, metrica, fonte, mes_referencia, base)", "(site, metrica, fonte, mes_referencia)"),
    ("mes_do_site_sem_fonte", "(site, metrica, fonte, mes_referencia, base)", "(site, metrica, mes_referencia, base)"),
    ("mes_do_site_sem_metrica", "(site, metrica, fonte, mes_referencia, base)", "(site, fonte, mes_referencia, base)"),
    ("ordem_instavel", "d.id desc, d.para;", "d.id desc, d.para desc;"),
    ("leitura_sem_membro", "     where (select saas.e_membro())\n       and exists", "     where exists"),
    ("excluida_na_leitura", "            and m.excluida_em is null\n", ""),
    ("outra_marca_na_leitura", "            and m.marca = p_marca\n", ""),
    ("leitura_para_anon", "listar_audiencias(text) from public, anon, service_role;", "listar_audiencias(text) from service_role;"),
]
motor.EQUIVALENTES = {
    "sem_trava_bypassrls": ("  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then",
                            "  if false then", "o ensaio aplica como postgres, superusuário: a trava nunca dispara aqui"),
    "sem_trava_de_ordem": ("  perform 1 from clipping.veiculos v where v.site_preenchimento is null order by v.id for no key update;\n", "",
                           "só separa com dois preenchimentos ao mesmo tempo; a CORRIDA do run_local.sh cobre o tipo da trava"),
}

if __name__ == "__main__":
    sys.exit(motor.main())
