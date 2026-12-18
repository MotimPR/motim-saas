"""Mutantes da saas_clipping_3 (MOT-490): cada um tira ou afrouxa uma guarda da migração (uma conferência do
levantamento, um par, o nome final, o índice, a função) e tem de morrer no run_local.sh 3: um desvio do levantamento que
deixa de ser recusado pela conferência, alguma chave do ENSAIO saas_clipping_3 diferente de "ok", ou a CORRIDA falhando.
Mutante que não aplica (erro de SQL fora desses três) conta como erro do mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_clipping/mutantes_3.py
Para cada mutante, grava o arquivo mutado no diretório temporário e roda o run_local.sh 3 com MIGRACAO3 apontando para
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
ARQ = RAIZ / "banco_central/migracoes/20261218130224_saas_clipping_3_veiculos_sem_caixa.sql"
RUN = AQUI / "run_local.sh"
# No Windows, "bash" no PATH pode ser o do WSL, que não acha o docker nem o caminho do Windows: prefere o do Git.
GIT_BASH = pathlib.Path(r"C:\Program Files\Git\bin\bash.exe")
BASH = os.environ.get("BASH_EXE") or (str(GIT_BASH) if GIT_BASH.exists() else "bash")

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    # a conferência do levantamento
    ("sem_conferir_funcao", "  if to_regprocedure('clipping.veiculo_por_nome(text)') is null then",
     "  if false then"),
    ("sem_conferir_total", "  if n <> 311 then", "  if false then"),
    ("sem_conferir_grupos", "  if n <> 0 then\n    falhas := falhas || format(' os grupos",
     "  if false then\n    falhas := falhas || format(' os grupos"),
    ("grupos_so_os_que_sobram",
     "    (select id, nome from repetidos except select id, nome from esperados)\n    union all\n", ""),
    ("grupos_so_os_que_faltam",
     "    union all\n    (select id, nome from esperados except select id, nome from repetidos)\n", "\n"),
    ("sem_conferir_materias", "  if n <> 24 then\n    falhas", "  if false then\n    falhas"),
    ("sem_conferir_tier", "  if n <> 0 then\n    falhas := falhas || format(' %s ids que saem têm tier_padrao",
     "  if false then\n    falhas := falhas || format(' %s ids que saem têm tier_padrao"),
    ("conferencia_nao_aborta", "  if falhas <> '' then\n    raise exception 'MOT-490: o banco não está",
     "  if false then\n    raise exception 'MOT-490: o banco não está"),
    # a junção
    ("par_trocado", "(15, 10)", "(15, 8)"),
    ("sem_renomear",
     "  update clipping.veiculos set nome = 'AdNews' where id = 10 and nome = 'ADNews';\n"
     "  get diagnostics n = row_count;\n  if n <> 1 then\n    raise exception 'MOT-490: o 10 não foi renomeado';\n"
     "  end if;\n", ""),
    ("nome_final_errado", "set nome = 'AdNews' where id = 10", "set nome = 'Adnews' where id = 10"),
    # o índice
    ("indice_sensivel_a_caixa", "on clipping.veiculos (lower(nome));", "on clipping.veiculos (nome);"),
    ("derruba_restricao_do_nome_exato", "create unique index veiculos_nome_unico_sem_caixa",
     "alter table clipping.veiculos drop constraint veiculos_nome_unico;\ncreate unique index veiculos_nome_unico_sem_caixa"),
    # a função
    ("conflito_alvo_antigo", "on conflict ((lower(nome))) do nothing", "on conflict (nome) do nothing"),
    ("depois_do_conflito_busca_exata",
     "      select id into v_id from clipping.veiculos where lower(nome) = lower(v_nome);\n      if v_id is null then\n",
     "      select id into v_id from clipping.veiculos where nome = v_nome;\n      if v_id is null then\n"),
    ("sem_conferir_restricao", "  if not exists (select 1 from pg_constraint where conrelid = 'clipping.veiculos'::regclass\n                   and conname = 'veiculos_nome_unico'",
     "  if false and not exists (select 1 from pg_constraint where conrelid = 'clipping.veiculos'::regclass\n                   and conname = 'veiculos_nome_unico'"),
    ("sem_tratar_23505_do_nome_exato",
     "    exception when unique_violation then\n      -- só o 23505 da veiculos_nome_unico (nome exato), que não é árbitro do on conflict: mesma corrida, mesma\n      -- releitura. Qualquer outro (a chave, o índice em lower) sobe como veio.\n      get stacked diagnostics v_restricao = constraint_name;\n      if v_restricao is distinct from 'veiculos_nome_unico' then\n        raise;\n      end if;\n      v_id := null;\n",
     ""),
    ("engole_qualquer_23505", "      if v_restricao is distinct from 'veiculos_nome_unico' then\n        raise;\n      end if;\n", ""),
    ("releitura_vazia_devolve_nulo",
     "      if v_id is null then\n        -- o conflito veio de uma linha que esta transação não enxerga",
     "      if false then\n        -- o conflito veio de uma linha que esta transação não enxerga"),
    ("funcao_definer", "volatile\nsecurity invoker", "volatile\nsecurity definer"),
    ("funcao_sem_search_path", "security invoker\nset search_path = ''\n", "security invoker\n"),
]

# Mutantes que não morrem porque o comportamento é o mesmo, ou porque nenhum ensaio de uma sessão alcança a guarda; cada
# um com o motivo. Rodam do mesmo jeito: se algum morrer, a lista está errada.
EQUIVALENTES = {
    "sem_trava_tabela": ("lock table clipping.veiculos, clipping.materias in share row exclusive mode;\n", "",
                         "a trava só importa se outra transação escrever entre a conferência e a junção; o ensaio "
                         "roda numa sessão só. Fica pela leitura: sem ela, uma matéria lançada no meio num id que sai "
                         "faria a junção abortar (a contagem de repontadas confere 24) ou a FK recusar o delete"),
    "sem_revoke_funcao": ("revoke all on function clipping.veiculo_por_nome(text) from public, anon, authenticated, "
                          "service_role;\n", "",
                          "o create or replace de uma função que existe mantém os privilégios dela (os da "
                          "saas_clipping_2); a conferência garante que ela existe. O revoke é a segunda trava"),
}


def rodar(sql_mutado):
    with tempfile.NamedTemporaryFile("w", suffix=".sql", delete=False, encoding="utf-8", newline="\n") as f:
        f.write(sql_mutado)
        caminho = f.name
    try:
        env = dict(os.environ, MIGRACAO3=caminho.replace("\\", "/"))
        r = subprocess.run([BASH, str(RUN).replace("\\", "/"), "3"], cwd=RAIZ, env=env, capture_output=True)
        saida = (r.stdout + r.stderr).decode("utf-8", "replace")
        return r.returncode, saida
    finally:
        os.unlink(caminho)


def onde_morreu(saida):
    mortes = []
    m = re.search(r"DESVIOS saas_clipping_3: (\d+) de (\d+) recusados; (.*)", saida)
    if not m or m.group(1) != m.group(2) or not m.group(3).startswith("estado intacto"):
        mortes.append("desvios")
    m = re.search(r"saas_clipping_3: casos \d+ de \d+; falhas: (.*?); faltam: (.*)", saida)
    if "ENSAIO saas_clipping_3:" not in saida:
        # o ensaio abortou antes do raise final (erro fora de um bloco de exceção): conta como morto, como no mutantes_2
        mortes.append("ensaio abortou")
    elif not m or m.group(1) != "0" or m.group(2).strip() != "0":
        falhas = re.findall(r'"(c\d+)": "FALHOU', saida)
        mortes.append("ensaio" + (" " + ",".join(falhas) if falhas else ""))
    for rotulo in ("caixas diferentes", "rajada", "rajada repeatable read"):
        if f"CORRIDA saas_clipping_3 ({rotulo}): ok" not in saida:
            mortes.append(f"corrida {rotulo}")
    return mortes


def main():
    original = ARQ.read_text(encoding="utf-8")
    vivos, erros = [], []
    todos = [(n, a, d) for n, a, d in MUTANTES] + [(n, a, d) for n, (a, d, _) in EQUIVALENTES.items()]
    for nome, antes, depois in todos:
        if original.count(antes) != 1:
            erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
            continue
        rc, saida = rodar(original.replace(antes, depois))
        mortes = onde_morreu(saida)
        # aplicou = a migração mutada passou pela conferência e foi aplicada (a linha DESVIOS sai antes); o ensaio pode
        # ter abortado depois, e isso é morte, não erro do mutante
        aplicou = "DESVIOS saas_clipping_3:" in saida and ("saas_clipping_3: casos" in saida
                                                          or "ENSAIO saas_clipping_3 NÃO RODOU" in saida)
        if not aplicou:
            erros.append(f"{nome}: não aplicou: {' '.join(saida.split())[-300:]}")
            continue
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
    print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
          f"mortos: {len(MUTANTES) - len(vivos) - len([e for e in erros if e.split(':')[0] in dict((m[0], 1) for m in MUTANTES)])}; "
          f"vivos: {vivos or 0}; erros: {erros or 0}")
    return 0 if original_ok and not vivos and not erros else 1


if __name__ == "__main__":
    sys.exit(main())
