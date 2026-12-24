"""Mutantes da saas_clipping_4 (MOT-511): cada um tira ou afrouxa uma guarda da migração (a ordem das camadas, o
subtipo, a guarda de curador, um revoke, um check, o histórico) e tem de morrer no run_local.sh 4: alguma chave do
ENSAIO saas_clipping_4 diferente de "ok", ou o ensaio abortando. Mutante que não aplica (erro de SQL na migração) conta
como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_4.py
Para cada mutante, grava o arquivo mutado no diretório temporário e roda o run_local.sh 4 com MIGRACAO4 apontando para
ele (um Postgres 17 descartável por mutante, --rm). No fim roda o arquivo original e confere que tudo volta a dar "ok".
Sai 0 só se todos os mutantes morrerem e o original passar.
"""
import os
import pathlib
import re
import subprocess
import sys
import tempfile

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
ARQ = RAIZ / "banco_central/migracoes/20261224145842_saas_clipping_4_tier_em_camadas.sql"
RUN = AQUI / "run_local.sh"
# No Windows, "bash" no PATH pode ser o do WSL, que não acha o docker nem o caminho do Windows: prefere o do Git.
GIT_BASH = pathlib.Path(r"C:\Program Files\Git\bin\bash.exe")
BASH = os.environ.get("BASH_EXE") or (str(GIT_BASH) if GIT_BASH.exists() else "bash")

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # a regra das camadas
    ("setor_antes_do_cliente", "select 2, 'cliente', tc.tier", "select 5, 'cliente', tc.tier"),
    ("veiculo_antes_da_materia", "select 4, 'veiculo', v.tier_padrao", "select 0, 'veiculo', v.tier_padrao"),
    ("sem_camada_materia", "     where p_tier_materia is not null\n", "     where false\n"),
    ("setor_de_qualquer_cliente", "      join clipping.tier_por_setor ts on ts.setor_id = c.setor_id and ts.veiculo_id = p_veiculo_id\n     where c.marca = p_marca",
     "      join clipping.tier_por_setor ts on ts.veiculo_id = p_veiculo_id\n     where c.marca = p_marca"),
    ("cliente_de_outra_marca", "     where tc.marca = p_marca and tc.veiculo_id = p_veiculo_id", "     where tc.veiculo_id = p_veiculo_id"),
    ("sem_subtipo_da_camada_abaixo",
     "case when d.camada = 'materia' then (select c2.subtipo from camadas c2 where c2.ordem > 1 order by c2.ordem limit 1) end)",
     "null)"),
    # a regra antiga (a primeira camada abaixo que der 2), trocada pelo DECIDIDO "Só a camada logo abaixo" (#152)
    ("regra_antiga_do_subtipo", "where c2.ordem > 1 order by c2.ordem limit 1",
     "where c2.ordem > 1 and c2.tier = 2 and c2.subtipo is not null order by c2.ordem limit 1"),
    ("subtipo_em_qualquer_tier", "         case when d.tier = 2 then coalesce(", "         case when true then coalesce("),
    ("sem_linha_quando_nao_ha_tier", "    from (select 1) um\n    left join decide d on true;", "    from decide d;"),
    # tier_efetivo
    ("efetivo_sem_membro", "   where (select saas.e_membro())\n     and m.id = p_materia_id", "   where true\n     and m.id = p_materia_id"),
    ("efetivo_com_excluida", "     and m.id = p_materia_id\n     and m.excluida_em is null;", "     and m.id = p_materia_id;"),
    # e_curador
    ("curador_sem_membro", "  select (select saas.e_membro())\n     and exists (", "  select true\n     and exists ("),
    ("curador_inativo_vale", "         and c.ativo\n", "\n"),
    # a guarda das definir_*
    ("definir_setor_sem_guarda",
     "  if not (select clipping.e_curador()) then\n    raise exception 'só curador muda a régua de tier' using errcode = '42501';\n  end if;\n  insert into clipping.setores",
     "  insert into clipping.setores"),
    ("definir_tier_cliente_so_membro",
     "  if not (select clipping.e_curador()) then\n    raise exception 'só curador muda a régua de tier' using errcode = '42501';\n  end if;\n  if p_tier is null then\n    delete from clipping.tier_por_cliente",
     "  if not (select saas.e_membro()) then\n    raise exception 'só curador muda a régua de tier' using errcode = '42501';\n  end if;\n  if p_tier is null then\n    delete from clipping.tier_por_cliente"),
    ("definir_cliente_sem_autor", "values (p_marca, p_veiculo_id, p_tier, p_subtipo_tier2, btrim(p_motivo), auth.uid())",
     "values (p_marca, p_veiculo_id, p_tier, p_subtipo_tier2, btrim(p_motivo), null)"),
    ("definir_setor_sem_caixa", "on conflict ((lower(nome))) do nothing\n    returning id into v_id;\n  if v_id is null then\n    select s.id into v_id from clipping.setores s where lower(s.nome) = lower(v_nome);",
     "on conflict do nothing\n    returning id into v_id;\n  if v_id is null then\n    select s.id into v_id from clipping.setores s where s.nome = v_nome;"),
    ("setor_do_cliente_inexistente_mudo", "  update clipping.clientes set setor_id = p_setor_id where marca = p_marca;\n  if not found then",
     "  update clipping.clientes set setor_id = p_setor_id where marca = p_marca;\n  if false then"),
    # os checks
    ("veiculo_tier2_sem_subtipo", "    or (tier_padrao is not null and tier_padrao = 2 and subtipo_tier2 is not null\n",
     "    or (tier_padrao is not null and tier_padrao = 2\n"),
    ("veiculo_check_com_nulo",
     "    (subtipo_tier2 is null and tier_padrao is distinct from 2)\n    or (tier_padrao is not null and tier_padrao = 2 and subtipo_tier2 is not null\n        and subtipo_tier2 in ('especializado', 'regional_premium')));",
     "    subtipo_tier2 in ('especializado', 'regional_premium') and tier_padrao = 2\n    or subtipo_tier2 is null and tier_padrao <> 2);"),
    ("motivo_vazio_vale", "  constraint tier_por_cliente_motivo check (btrim(motivo) <> '' and length(motivo) <= 500)",
     "  constraint tier_por_cliente_motivo check (length(motivo) <= 500)"),
    ("setor_sem_unico_sem_caixa", "create unique index setores_nome_unico_sem_caixa on clipping.setores (lower(nome));",
     "create unique index setores_nome_unico_sem_caixa on clipping.setores (nome);"),
    ("curador_de_qualquer_dominio", "email ~ '^[a-z0-9._%+-]+@motim\\.cc$'", "email ~ '^[a-z0-9._%+-]+@'"),
    # o histórico
    ("sem_historico_do_cliente", "create trigger tier_por_cliente_historico after insert or update or delete on clipping.tier_por_cliente\n  for each row execute function clipping.gravar_tier_historico();\n", ""),
    ("historico_sem_delete", "create trigger tier_por_setor_historico after insert or update or delete on clipping.tier_por_setor",
     "create trigger tier_por_setor_historico after insert or update on clipping.tier_por_setor"),
    ("historico_aceita_delete", "create trigger tier_historico_so_cresce before update or delete on clipping.tier_historico",
     "create trigger tier_historico_so_cresce before update on clipping.tier_historico"),
    ("historico_aceita_truncate", "create trigger tier_historico_sem_truncate before truncate on clipping.tier_historico\n  for each statement execute function clipping.historico_so_cresce();\n", ""),
    ("historico_mudanca_sem_efeito",
     "    if tg_op = 'UPDATE' and new.tier_padrao is not distinct from old.tier_padrao\n       and new.subtipo_tier2 is not distinct from old.subtipo_tier2 then\n      return null;\n    end if;\n",
     ""),
    ("historico_origem_sempre_app", "  v_origem text := case when auth.uid() is not null then 'app' else 'direto' end;",
     "  v_origem text := 'app';"),
    # grants e revokes
    ("service_role_apaga_excecao",
     "grant select on table clipping.tier_por_setor, clipping.tier_por_cliente to service_role;",
     "grant select, delete on table clipping.tier_por_setor, clipping.tier_por_cliente to service_role;"),
    ("service_role_le_curadores", "grant select on table clipping.tier_historico to service_role;",
     "grant select on table clipping.tier_historico, clipping.curadores to service_role;"),
    ("sem_revoke_tabelas_novas",
     "revoke all on table clipping.setores, clipping.tier_por_setor, clipping.tier_por_cliente, clipping.curadores,\n  clipping.tier_historico from public, anon, authenticated, service_role;\n",
     ""),
    ("sem_revoke_calculado", "revoke all on function clipping.tier_calculado(text, bigint, smallint) from public, anon, authenticated, service_role;\n", ""),
    ("efetivo_para_service_role", "revoke all on function clipping.tier_efetivo(bigint) from public, anon, service_role;",
     "revoke all on function clipping.tier_efetivo(bigint) from public, anon;"),
    ("e_curador_para_authenticated", "revoke all on function clipping.e_curador() from public, anon, authenticated, service_role;",
     "revoke all on function clipping.e_curador() from public, anon, service_role;"),
    ("politica_sem_membro", "create policy setores_leitura_membro on clipping.setores for select to authenticated using ((select saas.e_membro()));",
     "create policy setores_leitura_membro on clipping.setores for select to authenticated using (true);"),
    ("sem_force_rls", "alter table clipping.curadores force row level security;\n", ""),
    ("sem_revoke_sequencias",
     "revoke all on sequence clipping.setores_id_seq, clipping.tier_historico_id_seq from public, anon, authenticated, service_role;\n", ""),
    # achados da revisão da #152
    ("exceção_update_de_tabela",
     "grant update (tier, subtipo_tier2, motivo, definido_em) on clipping.tier_por_setor, clipping.tier_por_cliente to service_role;",
     "grant update on clipping.tier_por_setor, clipping.tier_por_cliente to service_role;"),
    ("exceção_insert_com_definido_por",
     "grant insert (marca, veiculo_id, tier, subtipo_tier2, motivo, definido_em) on clipping.tier_por_cliente to service_role;",
     "grant insert on clipping.tier_por_cliente to service_role;"),
    ("gatilho_veiculo_sem_coluna_subtipo",
     "after insert or update of tier_padrao, subtipo_tier2 or delete on clipping.veiculos",
     "after insert or update of tier_padrao or delete on clipping.veiculos"),
    ("sem_efeito_ignora_subtipo",
     "    if tg_op = 'UPDATE' and new.tier_padrao is not distinct from old.tier_padrao\n       and new.subtipo_tier2 is not distinct from old.subtipo_tier2 then",
     "    if tg_op = 'UPDATE' and new.tier_padrao is not distinct from old.tier_padrao then"),
    ("curador_sem_lower", "join clipping.curadores c on c.email = lower(u.email)", "join clipping.curadores c on c.email = u.email"),
    # opcionais feitos
    ("veiculo_apagado_fora_do_historico", "after insert or update of tier_padrao, subtipo_tier2 or delete on clipping.veiculos",
     "after insert or update of tier_padrao, subtipo_tier2 on clipping.veiculos"),
    ("sem_setor_de_antes", "'setor_do_cliente', new.marca, case when tg_op = 'UPDATE' then old.setor_id end,",
     "'setor_do_cliente', new.marca, null,"),
    ("efetivo_invoker", "language sql\nstable\nsecurity definer\nset search_path = ''\nas $$\n  select t.tier",
     "language sql\nstable\nsecurity invoker\nset search_path = ''\nas $$\n  select t.tier"),
]

# Mutantes que não morrem porque o comportamento é o mesmo, cada um com o motivo. Rodam do mesmo jeito: se algum
# morrer, a lista está errada.
EQUIVALENTES = {
    "cliente_empata_com_setor": ("select 2, 'cliente', tc.tier", "select 3, 'cliente', tc.tier",
                                 "com cliente e setor no mesmo número, o order by ordem empata e o Postgres devolve na "
                                 "ordem do union all (cliente antes); o resultado não é garantido, mas não há ensaio que "
                                 "o separe numa sessão. O setor_antes_do_cliente (ordem 5) é o que prova a ordem"),
    "subtipo_de_qualquer_camada_que_decide": ("case when d.camada = 'materia' then (select", "case when true then (select",
                                              "os checks de subtipo exigem subtipo em todo tier 2 do veículo, do setor e "
                                              "do cliente: quando uma delas decide com 2, o coalesce já para no subtipo "
                                              "dela. O ramo só alcança a matéria, que não tem subtipo; o case fica pela "
                                              "leitura"),
    "sem_trava_bypassrls": ("  if not coalesce((select r.rolbypassrls or r.rolsuper from pg_roles r where r.rolname = current_user), false) then",
                            "  if false then",
                            "o ensaio aplica como postgres, superusuário e com BYPASSRLS: a trava nunca dispara aqui. "
                            "Fica pela leitura, contra um dono sem BYPASSRLS em produção (medido: tem)"),
}


def rodar(sql_mutado):
    with tempfile.NamedTemporaryFile("w", suffix=".sql", delete=False, encoding="utf-8", newline="\n") as f:
        f.write(sql_mutado)
        caminho = f.name
    try:
        env = dict(os.environ, MIGRACAO4=caminho.replace("\\", "/"))
        r = subprocess.run([BASH, str(RUN).replace("\\", "/"), "4"], cwd=RAIZ, env=env, capture_output=True)
        saida = (r.stdout + r.stderr).decode("utf-8", "replace")
        return r.returncode, saida
    finally:
        os.unlink(caminho)


def onde_morreu(saida):
    if "ENSAIO saas_clipping_4:" not in saida:
        return ["ensaio abortou"]
    m = re.search(r"saas_clipping_4: casos \d+ de \d+; falhas: (.*?); faltam: (.*)", saida)
    if not m or m.group(1) != "0" or m.group(2).strip() != "0":
        falhas = re.findall(r'"(c\d+)": "FALHOU', saida)
        return ["ensaio" + (" " + ",".join(falhas) if falhas else "")]
    return []


def main():
    original = ARQ.read_text(encoding="utf-8")
    vivos, erros = [], []
    todos = [(n, a, d) for n, a, d in MUTANTES] + [(n, a, d) for n, (a, d, _) in EQUIVALENTES.items()]
    for nome, antes, depois in todos:
        if original.count(antes) != 1:
            erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
            print(f"{nome}: ERRO, trecho aparece {original.count(antes)} vezes", flush=True)
            continue
        rc, saida = rodar(original.replace(antes, depois))
        # a migração mutada não aplicou: o ensaio não rodou e a saída tem o erro do psql antes dele
        if "ENSAIO saas_clipping_4:" not in saida and "ERROR" in saida:
            erros.append(f"{nome}: não aplicou: {' '.join(saida.split())[-300:]}")
            print(f"{nome}: ERRO, não aplicou", flush=True)
            continue
        mortes = onde_morreu(saida)
        if nome in EQUIVALENTES:
            print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome][2] if not mortes else 'MORREU em ' + str(mortes) + ', revisar a lista'}")
            if mortes:
                erros.append(f"{nome}: equivalente que morreu em {mortes}")
            continue
        print(f"{nome}: {'morreu em ' + '; '.join(mortes) if mortes else 'VIVO'}", flush=True)
        if not mortes:
            vivos.append(nome)
    rc, saida = rodar(original)
    original_ok = rc == 0 and not onde_morreu(saida)
    print(f"original: {'ok' if original_ok else 'FALHOU: ' + ' '.join(saida.split())[-400:]}")
    nomes_mut = {m[0] for m in MUTANTES}
    print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
          f"mortos: {len(MUTANTES) - len(vivos) - len([e for e in erros if e.split(':')[0] in nomes_mut])}; "
          f"vivos: {vivos or 0}; erros: {erros or 0}")
    return 0 if original_ok and not vivos and not erros else 1


if __name__ == "__main__":
    sys.exit(main())
