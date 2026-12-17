"""Mutantes da saas_geo_4 (MOT-424): cada um tira ou afrouxa uma parte da regra de saas.e_membro() e tem de morrer no
ensaio 4 (alguma chave do ENSAIO saas_geo_4 diferente de "ok"). Mutante que não aplica (erro de SQL) conta como erro do
mutante, não como morto.

Uso, da raiz do repositório: python -I banco_central/testes/saas_geo/mutantes_4.py
Sobe um Postgres 17 descartável (Docker, --rm), aplica a saas_geo_1 a 3 uma vez e, para cada mutante, aplica o arquivo
da saas_geo_4 mutado por cima (create or replace) e roda o ensaio 4. No fim aplica o arquivo original e confere que o
ensaio volta a dar tudo "ok". Sai 0 só se todos os mutantes morrerem e o original passar.
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import time

AQUI = pathlib.Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
MIG = RAIZ / "banco_central/migracoes"
ARQ4 = MIG / "20261217025126_saas_geo_4_acesso_por_dominio.sql"
NOME = f"saas-geo-mutantes-{os.getpid()}"

# (nome, trecho original, trecho mutado). O trecho original tem de aparecer exatamente uma vez.
MUTANTES = [
    ("sem_hd", "\n             and (i.identity_data -> 'custom_claims' ->> 'hd') = 'motim.cc')", ")"),
    ("hd_com_like", "->> 'hd') = 'motim.cc')", "->> 'hd') like '%motim.cc')"),
    ("hd_sem_caixa", "(i.identity_data -> 'custom_claims' ->> 'hd') = 'motim.cc')",
     "lower(i.identity_data -> 'custom_claims' ->> 'hd') like '%motim.cc%')"),
    ("sem_email_verified", "\n             and lower(i.identity_data ->> 'email_verified') = 'true'", ""),
    ("sem_provedor_google", "            (i.provider = 'google'\n             and ", "            ("),
    ("provedor_email_vale_google", "(i.provider = 'google'", "(i.provider in ('google', 'email')"),
    ("google_de_outro_endereco",
     "\n             and lower(i.identity_data ->> 'email') = lower(u.email)\n             and lower(i.identity_data ->> 'email_verified')",
     "\n             and lower(i.identity_data ->> 'email') ~ '^[a-z0-9._%+-]+@motim\\.cc$'\n             and lower(i.identity_data ->> 'email_verified')"),
    ("google_sem_lower",
     "and lower(i.identity_data ->> 'email') = lower(u.email)\n             and lower(i.identity_data ->> 'email_verified')",
     "and (i.identity_data ->> 'email') = u.email\n             and lower(i.identity_data ->> 'email_verified')"),
    ("google_sem_ascii", "\n             and (i.identity_data ->> 'email') ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'", ""),
    ("email_sem_corte", "\n             and i.created_at < '2026-12-17 00:00:00+00'", ""),
    ("email_corte_inclusivo", "i.created_at < '2026-12-17", "i.created_at <= '2026-12-17"),
    ("email_corte_sem_fuso", "i.created_at < '2026-12-17 00:00:00+00'", "i.created_at < '2026-12-17 00:00:00'"),
    ("email_criada_nula_vira_antiga", "and i.created_at < '2026-12-17", "and coalesce(i.created_at, '-infinity') < '2026-12-17"),
    ("email_antigo_de_qualquer_endereco",
     "\n             and lower(i.identity_data ->> 'email') = lower(u.email))\n          ), false)", ")\n          ), false)"),
    ("antigo_de_qualquer_provedor", "            (i.provider = 'email'\n             and ", "            ("),
    ("sem_exigir_google", "\n      and exists (select 1 from auth.identities g where g.user_id = u.id and g.provider = 'google')", ""),
    ("google_exigido_aceita_email", "and g.provider = 'google')", "and g.provider in ('google', 'email'))"),
    ("conta_sem_ascii", "\n      and u.email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$'", ""),
    ("conta_sem_fim", "and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\\.cc$'", "and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\\.cc'"),
    ("conta_ponto_livre", "and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\\.cc$'", "and lower(u.email) ~ '^[a-z0-9._%+-]+@motim.cc$'"),
    ("conta_sem_dominio", "\n      and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\\.cc$'", ""),
    ("identidade_nula_passa", "          ), false)\n      )", "          ), true)\n      )"),
    ("toda_identidade_vira_alguma",
     "\n      and not exists (\n        select 1\n        from auth.identities i\n        where i.user_id = u.id\n          and not coalesce((",
     "\n      and exists (\n        select 1\n        from auth.identities i\n        where i.user_id = u.id\n          and coalesce(("),
    ("anonima_entra", "\n      and not u.is_anonymous", ""),
    ("sso_entra", "\n      and not u.is_sso_user", ""),
    ("apagada_entra", "\n      and u.deleted_at is null", ""),
    ("banida_entra", "\n      and (u.banned_until is null or u.banned_until <= now())", ""),
    ("inativo_ignorado", "        where not m.ativo\n", "        where false and not m.ativo\n"),
    ("inativo_sem_lower", "and m.email = lower(u.email)", "and m.email = u.email"),
    ("qualquer_conta", "    where u.id = auth.uid()\n", "    where (u.id = auth.uid() or true)\n"),
    ("anon_executa", "grant execute on function saas.e_membro() to authenticated, service_role;",
     "grant execute on function saas.e_membro() to authenticated, service_role, anon;"),
    ("security_invoker", "stable\nsecurity definer\n", "stable\nsecurity invoker\n"),
    ("sem_search_path", "security definer\nset search_path = ''\n", "security definer\n"),
]

# Mutantes que sobrevivem por serem equivalentes à regra, com o porquê. Têm de sobreviver: se um morrer, a premissa
# mudou e a lista é revista.
EQUIVALENTES = {
    "conta_sem_inicio": "a checagem só ASCII da linha de cima já exige o começo ^[A-Za-z0-9._%+-]+@ e um @ só",
}
MUTANTES += [
    ("conta_sem_inicio", "and lower(u.email) ~ '^[a-z0-9._%+-]+@motim\\.cc$'", "and lower(u.email) ~ '@motim\\.cc$'"),
]


def docker(*args, entrada=None, checar=True):
    # Bytes na entrada: em modo texto o Windows trocaria a quebra de linha do SQL por CRLF.
    r = subprocess.run(["docker", *args], input=entrada.encode("utf-8") if entrada is not None else None,
                       capture_output=True, check=checar)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def psql(sql):
    return docker("exec", "-i", NOME, "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-q", entrada=sql, checar=False)


ultimo_erro = [""]


def ensaio4():
    saida = psql((AQUI / "4_acesso_por_dominio.sql").read_text(encoding="utf-8"))
    ultimo_erro[0] = " ".join(saida.stderr.split())
    m = re.search(r"ENSAIO saas_geo_4: (\{.*\})", saida.stdout + saida.stderr)
    return json.loads(m.group(1)) if m else None


def main():
    original = ARQ4.read_text(encoding="utf-8")
    docker("run", "-d", "--rm", "--name", NOME, "-e", "POSTGRES_PASSWORD=ensaio", "postgres:17-alpine")
    try:
        for _ in range(60):
            if docker("exec", NOME, "pg_isready", "-U", "postgres", "-q", checar=False).returncode == 0:
                break
            time.sleep(1)
        time.sleep(2)
        base = [AQUI / "0_auth_minimo_local.sql",
                MIG / "20261216183622_saas_geo_1_membros_e_presenca_em_ia.sql",
                MIG / "20261216200755_saas_geo_2_toda_coleta_em_respostas.sql",
                MIG / "20261216220343_saas_geo_3_leitura_por_funcao.sql"]
        for arq in base:
            s = psql(arq.read_text(encoding="utf-8"))
            if s.returncode != 0:
                print(f"BASE NÃO SUBIU: {arq.name}: {s.stderr.strip()}")
                return 1
        vivos, erros = [], []
        for nome, antes, depois in MUTANTES:
            if original.count(antes) != 1:
                erros.append(f"{nome}: trecho aparece {original.count(antes)} vezes")
                continue
            s = psql(original.replace(antes, depois))
            if s.returncode != 0:
                erros.append(f"{nome}: não aplicou: {s.stderr.strip()[:200]}")
                continue
            r = ensaio4()
            if r is None:
                # O ensaio abortou com erro (por exemplo permission denied): a regra mutada foi pega.
                print(f"{nome}: morreu, o ensaio abortou: {ultimo_erro[0][:160]}")
                continue
            mortos_em = sorted(k for k, v in r.items() if v != "ok")
            if nome in EQUIVALENTES:
                print(f"{nome}: {'VIVO, equivalente: ' + EQUIVALENTES[nome] if not mortos_em else 'MORREU, revisar a lista de equivalentes'}")
                if mortos_em:
                    erros.append(f"{nome}: equivalente que morreu em {mortos_em}")
                continue
            print(f"{nome}: {'morreu em ' + ', '.join(mortos_em) if mortos_em else 'VIVO'}")
            if not mortos_em:
                vivos.append(nome)
        s = psql(original)
        r = ensaio4() if s.returncode == 0 else None
        original_ok = r is not None and all(v == "ok" for v in r.values()) and len(r) == 10
        print(f"original: {'ok, ' + str(len(r)) + ' de 10' if original_ok else 'FALHOU ' + str(r)}")
        print(f"mutantes: {len(MUTANTES)}; equivalentes: {len(EQUIVALENTES)}; "
              f"mortos: {len(MUTANTES) - len(EQUIVALENTES) - len(vivos) - len(erros)}; vivos: {vivos or 0}; erros: {erros or 0}")
        return 0 if original_ok and not vivos and not erros else 1
    finally:
        docker("rm", "-fv", NOME, checar=False)


if __name__ == "__main__":
    sys.exit(main())
