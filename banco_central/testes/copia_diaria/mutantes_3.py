"""Mutantes da repositorio_19 (MOT-540): cada um tira ou afrouxa uma regra da migração (o reconhecimento do texto, o tipo
na cópia diária, a reclassificação quando a célula muda, uma trava ou o registro da correção) e tem de morrer no ensaio
3_sem_conexao.sql, com uma mensagem FALHOU. O primeiro é o controle negativo: a função da carga como era antes.
Uso, da raiz do repositório: python -I banco_central/testes/copia_diaria/mutantes_3.py
Sobe um Postgres 17 descartável (Docker, --rm, jit desligado), monta uma vez a cadeia inteira de migrações sem a
repositorio_19 e, para cada mutante, copia esse banco, aplica o arquivo mutado e roda o ensaio com ele. Mutante que não
aplica, ou que para o ensaio sem FALHOU, conta como erro, não como morto. Sai 0 só se todos morrerem e o original passar.
Fora da lista, por serem equivalentes: o v_tipo = 'humana' da anotação (sem análise, o tipo é sempre 'humana') e o revoke
repetido na função da carga (o create or replace preserva os grants). O prazo do lock_timeout não é medido.
"""

import io
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
ARQ = next(iter(sorted(MIG.glob("*_repositorio_19_*.sql"))), None) or next(MIG.glob("a_aplicar/repositorio_19_*.sql"))
NOME = f"copia3-mutantes-{os.getpid()}"
PARALELO = 4


def fora_da_cadeia(arq):
    """A migração mutada e as que se recusam a entrar sem ela, direto ou por outra ("aplique antes a repositorio_N")."""
    fora, fila = {arq}, [arq]
    while fila:
        nome = re.sub(r"^\d+_", "", fila.pop().stem)
        numerada = re.match(r"[a-z_]+?_\d+_", nome)
        pede = "aplique antes a " + (numerada.group() if numerada else nome)
        novas = {f for f in MIG.rglob("*.sql") if pede in f.read_text(encoding="utf-8")} - fora
        fora |= novas
        fila += novas
    return fora


# A cockpit_11 e a cockpit_12 conferem funções da cockpit_6, que também fica fora desta cadeia.
FORA = fora_da_cadeia(ARQ) | set(MIG.rglob("*cockpit_1[12]_*.sql"))

ENTRADA = """          if v_tipo = 'humana' and v_int is null and nullif(btrim(t#>>'{resposta,analise}'), '') is null
             and texto_sem_conexao(t#>>'{resposta,texto}') then
            v_tipo := 'registro_time';
          end if;
"""
SEM_ANALISE = " and nullif(btrim(t#>>'{resposta,analise}'), '') is null\n"
JA_RESPONDEU = "when v_tipo = 'registro_time' and vr.tipo = 'humana' then vr.tipo\n                          when"
VIROU_RESPOSTA = "when texto_sem_conexao(vr.resumo) and not texto_sem_conexao(t#>>'{resposta,texto}') then v_tipo"
NAO_QUERO = "when vr.interesse = 'nao' and v_int is null then vr.interesse\n                               when"
LISTA = """   where r.tipo = 'humana' and r.interesse is null and nullif(btrim(r.analise), '') is null
     and banco_central.texto_sem_conexao(r.resumo);
"""
TRAVA = "lock table banco_central.cargas, banco_central.respostas in"

# (nome, trecho original, trecho mutado): o trecho original tem de aparecer exatamente uma vez no arquivo.
MUTANTES = [
    ("controle_negativo_carga_de_antes", ENTRADA, ""),
    # o texto
    ("texto_com_caixa", "lower(normalize(p_texto, NFD))", "normalize(p_texto, NFD)"),
    ("texto_sem_decompor", "normalize(p_texto, NFD)", "p_texto"),
    ("texto_contem", "'g') = 'semconexao'", "'g') like '%semconexao%'"),
    ("texto_comeca", "'g') = 'semconexao'", "'g') like 'semconexao%'"),
    ("texto_termina", "'g') = 'semconexao'", "'g') like '%semconexao'"),
    ("texto_so_conexao", "'g') = 'semconexao'", "'g') in ('semconexao', 'conexao')"),
    ("texto_nulo", "= 'semconexao', false)", "= 'semconexao', null)"),
    ("texto_sem_revoke",
     "revoke all on function banco_central.texto_sem_conexao(text) from public, anon, authenticated, service_role;\n", ""),
    # a cópia
    ("tipo_falha_entrega", "            v_tipo := 'registro_time';", "            v_tipo := 'falha_entrega';"),
    ("ignora_interesse", "if v_tipo = 'humana' and v_int is null and nullif", "if v_tipo = 'humana' and nullif"),
    ("ignora_a_analise", SEM_ANALISE, "\n"),
    ("analise_em_branco_conta", SEM_ANALISE, " and t#>>'{resposta,analise}' is null\n"),
    ("toda_resposta_sem_analise", "             and texto_sem_conexao(t#>>'{resposta,texto}') then\n", "             then\n"),
    ("resposta_vira_anotacao", JA_RESPONDEU, JA_RESPONDEU.replace("then vr.tipo", "then v_tipo")),
    ("humana_perde_com_a_analise_apagada", JA_RESPONDEU, "when"),
    ("humana_nunca_muda", JA_RESPONDEU, JA_RESPONDEU.replace("v_tipo = 'registro_time' and ", "")),
    ("automatica_nao_vira_anotacao", JA_RESPONDEU, JA_RESPONDEU.replace(" and vr.tipo = 'humana'", "")),
    ("resposta_depois_da_anotacao_escondida", "                          " + VIROU_RESPOSTA + "\n", ""),
    ("anotacao_reclassifica_o_ajuste_a_mao", VIROU_RESPOSTA, "when texto_sem_conexao(vr.resumo) then v_tipo"),
    ("toda_mudanca_reclassifica", VIROU_RESPOSTA, "when not texto_sem_conexao(t#>>'{resposta,texto}') then v_tipo"),
    ("nao_quero_se_perde", NAO_QUERO, "when"),
    ("nao_quero_nunca_sai", NAO_QUERO, NAO_QUERO.replace(" and v_int is null", "")),
    ("todo_interesse_congela", NAO_QUERO, NAO_QUERO.replace("vr.interesse = 'nao'", "vr.interesse is not null")),
    # a função que a migração encontra, e as outras sessões
    ("troca_sem_conferir", "    if n <> 1 then\n", "    if false then\n"),
    ("sem_checar_o_mot_471", "::regprocedure)) = 0 then", "::regprocedure)) < 0 then"),
    ("trava_sem_cargas", TRAVA, "lock table banco_central.respostas in"),
    ("trava_sem_respostas", TRAVA, "lock table banco_central.cargas in"),
    ("trava_que_bloqueia_a_leitura", "in share row exclusive mode;", "in access exclusive mode;"),
    # a correção: as travas
    ("sem_trava_da_lista", "  if v_ids <> c_ids then", "  if false then"),
    ("lista_so_pelo_tamanho", "  if v_ids <> c_ids then", "  if cardinality(v_ids) < 28 then"),
    ("sem_trava_do_formato", "  if v_formato <> 28 or v_telefone <> 26 or v_sem_canal <> 2 then", "  if false then"),
    ("sem_trava_do_telefone", " or v_telefone <> 26 or", " or"),
    ("sem_trava_do_sem_canal", " or v_sem_canal <> 2 then", " then"),
    ("formato_sem_fonte", " and r.fonte = 'central' and r.excluido_em is null", " and r.excluido_em is null"),
    ("formato_com_excluida", " and r.fonte = 'central' and r.excluido_em is null", " and r.fonte = 'central'"),
    ("formato_com_data", "     and r.recebida_em is null  --", "     --"),
    ("lista_com_interesse", LISTA, LISTA.replace(" and r.interesse is null", "")),
    ("lista_com_analise", LISTA, LISTA.replace(" and nullif(btrim(r.analise), '') is null", "")),
    ("formato_toque_enviado", "     and t.envio = 'planejado' and t.excluido_em is null", "     and t.excluido_em is null"),
    ("formato_toque_excluido", " and t.excluido_em is null and i.excluido_em is null", " and i.excluido_em is null"),
    ("formato_inscricao_excluida", " and t.excluido_em is null and i.excluido_em is null", " and t.excluido_em is null"),
    ("formato_toque_de_outra", "on t.id = r.toque_id and t.inscricao_id = r.inscricao_id", "on t.id = r.toque_id"),
    ("formato_outra_estrategia", " and e.codigo = 'superminas';", ";"),
    ("sem_conferencia_final", "    raise exception 'repositorio_19: a correção não ficou como esperado (% linha(s)); nada mudou', n;", "    null;"),
    ("conferencia_final_sem_o_texto", "\n            and a.antes - array['tipo', 'atualizado_em', 'atualizado_por'] = a.depois - array['tipo', 'atualizado_em', 'atualizado_por']", ""),
    # a correção: o que muda e o registro
    ("corrige_nada", "  update banco_central.respostas set tipo = 'registro_time' where id = any (c_ids);\n  get diagnostics n = row_count;\n",
     "  n := 28; return;\n"),
    ("apaga_o_texto", "set tipo = 'registro_time' where id = any (c_ids);", "set tipo = 'registro_time', resumo = null where id = any (c_ids);"),
    ("sem_usuario", "  perform set_config('app.usuario', 'migração repositorio_19 (MOT-540)', true);\n", ""),
    ("sem_origem", "  perform set_config('app.origem', 'repositorio_19: sem conexão não é resposta', true);\n", ""),
    ("metade_corrigida_passa", "r.tipo = 'registro_time') = cardinality(c_ids) then", "r.tipo = 'registro_time') > 0 then"),
    ("segunda_vez_para", "    raise notice 'repositorio_19: as % linhas já estão corrigidas; nada a fazer', cardinality(c_ids);\n    return;\n", ""),
]


def docker(*args, entrada=None):
    return subprocess.run(["docker", *args], input=entrada, capture_output=True)


def dentro(comando, entrada=None):
    return docker("exec", "-i", "-u", "postgres", "-w", "/w", NOME, "bash", "-c", comando, entrada=entrada)


def pacote():
    """O banco_central em tar, com LF, sem as migrações de FORA e sem os casos do S01 (aqui só a cadeia interessa)."""
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w") as tar:
        for f in sorted((RAIZ / "banco_central").rglob("*")):
            r = f.relative_to(RAIZ).as_posix()
            if not f.is_file() or f in FORA or (f.parent.name == "s01" and f.suffix == ".sql" and f.name[0] in "123456789"):
                continue
            dado = f.read_bytes()
            if f.suffix in (".sql", ".sh"):
                dado = dado.replace(b"\r\n", b"\n")
            info = tarfile.TarInfo(r)
            info.size, info.mode = len(dado), 0o644
            tar.addfile(info, io.BytesIO(dado))
    return b.getvalue()


# Roda dentro do container, uma vez por arquivo de /tmp/mut: um docker exec para o lote inteiro, porque cada exec custa segundos.
UM = r"""
k=$1; cd /w
psql -U postgres -d postgres -q -c "create database mut_$k template s01_teste_base" > /tmp/mut/$k.ap 2>&1 &&
  psql -U postgres -d mut_$k -q -1 -v ON_ERROR_STOP=1 < /tmp/mut/$k.sql >> /tmp/mut/$k.ap 2>&1 || { echo nao_aplica > /tmp/mut/$k.rc; exit 0; }
MIGRACAO_19=/tmp/mut/$k.sql psql -U postgres -d mut_$k -q -v ON_ERROR_STOP=1 \
  < banco_central/testes/copia_diaria/3_sem_conexao.sql > /tmp/mut/$k.out 2>&1
echo $? > /tmp/mut/$k.rc
psql -U postgres -d postgres -q -c "drop database mut_$k"
"""


def rodar(tarefas):
    """[(nome, situação, detalhe)], com situação passou, morto ou erro."""
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w") as tar:
        for nome, dado in [("um.sh", UM), *((f"{k}.sql", sql) for k, (_, sql) in enumerate(tarefas))]:
            info = tarfile.TarInfo(nome)
            info.size, info.mode = len(dado.encode()), 0o644
            tar.addfile(info, io.BytesIO(dado.encode()))
    dentro("mkdir -p /tmp/mut && tar -x -C /tmp/mut", b.getvalue())
    dentro(f"seq 0 {len(tarefas) - 1} | xargs -P {PARALELO} -n 1 bash /tmp/mut/um.sh")
    lido = {}
    with tarfile.open(fileobj=io.BytesIO(dentro("tar -c -C /tmp/mut .").stdout)) as tar:
        for m in tar.getmembers():
            if m.isfile():
                lido[m.name.removeprefix("./")] = tar.extractfile(m).read().decode(errors="replace")
    res = []
    for k, (nome, _) in enumerate(tarefas):
        rc, saida = lido.get(f"{k}.rc", "").strip(), lido.get(f"{k}.out", "")
        falhou = [x for x in saida.splitlines() if "FALHOU" in x]
        if rc == "0":
            res.append((nome, "passou", ""))
        elif rc.isdigit() and falhou:
            res.append((nome, "morto", falhou[0].split("ERROR:")[-1].strip()))
        else:
            res.append((nome, "erro", (rc or "sem resultado") + ": " + (saida or lido.get(f"{k}.ap", "")).strip()[-300:]))
    return res


def main():
    original = ARQ.read_text(encoding="utf-8").replace("\r\n", "\n")
    tarefas = [("original", original)]
    for nome, de, para in MUTANTES:
        if original.count(de) != 1:
            print(f"ERRO: o trecho de {nome} aparece {original.count(de)} vez(es) na migração")
            return 1
        tarefas.append((nome, original.replace(de, para)))

    t0 = time.time()
    r = docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "postgres:17",
               "-c", "jit=off", "-c", "fsync=off")
    if r.returncode:
        print(r.stderr.decode(errors="replace"))
        return 1
    try:
        while not (b"init process complete" in docker("logs", NOME).stdout
                   and docker("exec", NOME, "pg_isready", "-q", "-U", "postgres").returncode == 0):
            if time.time() - t0 > 90:
                print("o Postgres não subiu em 90 s")
                return 1
            time.sleep(1)
        docker("exec", NOME, "bash", "-c", "mkdir -p /w && chown postgres /w")
        dentro("tar -x -C /w", pacote())
        r = dentro('MANTER=1 PSQL="psql -U postgres" bash banco_central/testes/s01/roda.sh')
        if r.returncode:
            print("a cadeia não montou:", (r.stdout + r.stderr).decode(errors="replace")[-800:])
            return 1
        print(f"cadeia sem a {ARQ.name} montada em {time.time() - t0:.0f} s; {len(MUTANTES)} mutantes")
        res = rodar(tarefas)
    finally:
        docker("rm", "-fv", NOME)

    for nome, situacao, detalhe in res:
        print(f"  {situacao:7} {nome}: {detalhe[:170]}")
    mortos = sum(s == "morto" for _, s, _ in res[1:])
    vivos = [n for n, s, _ in res[1:] if s == "passou"]
    erros = [n for n, s, _ in res if s == "erro"]
    print(f"{len(MUTANTES)} mutantes: {mortos} mortos, {len(vivos)} vivos {vivos}, {len(erros)} erros {erros}; "
          f"original {res[0][1]}; {time.time() - t0:.0f} s")
    return 0 if mortos == len(MUTANTES) and res[0][1] == "passou" else 1


if __name__ == "__main__":
    sys.exit(main())
