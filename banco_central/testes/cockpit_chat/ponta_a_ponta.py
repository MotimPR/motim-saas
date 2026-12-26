"""A cockpit-chat de ponta a ponta (MOT-542), em containers descartáveis: só o modelo é simulado.

Uso, da raiz do repositório (Docker e Deno 2): python -I banco_central/testes/cockpit_chat/ponta_a_ponta.py
Sobe a cadeia inteira de migrações num Postgres 17, com as saas_chat_1 a 4 e a cockpit_10 (MOT-563), e na frente dele:
  - o PostgREST, por onde a function lê com o login de quem pergunta;
  - o pgbouncer em modo transação e com TLS, no lugar do pooler do Supabase, por onde o chat_registro grava.
O HubSpot é um servidor local com respostas inventadas: a function o chama pela rede, como em produção, com o endereço trocado.
O que isto não prova: a forma das respostas do HubSpot de verdade, o nome de usuário com o ref do projeto (chat_registro.<ref>) e o certificado do pooler de verdade.
"""

import os
import pathlib
import secrets
import subprocess
import sys

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
import ensaio_1 as e  # noqa: E402

e.NOME = f"cockpit-chat-ponta-{os.getpid()}"
SENHA, SEGREDO = secrets.token_hex(16), secrets.token_hex(32)
BOUNCER = f"""set -e
export DEBIAN_FRONTEND=noninteractive; apt-get update -qq >/dev/null; apt-get install -y -qq --no-install-recommends pgbouncer openssl >/dev/null
mkdir -p /b; cd /b
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=ensaio -keyout k.pem -out c.pem 2>/dev/null
echo '"chat_registro" "{SENHA}"' > u.txt
printf '%s\\n' '[databases]' 'chat_base = host=127.0.0.1 port=5432' '[pgbouncer]' 'listen_addr = 0.0.0.0' 'listen_port = 6543' \\
  'auth_type = scram-sha-256' 'auth_file = /b/u.txt' 'logfile = /b/b.log' 'pidfile = /b/b.pid' 'pool_mode = transaction' 'max_prepared_statements = 0' \\
  'client_tls_sslmode = require' 'client_tls_key_file = /b/k.pem' 'client_tls_cert_file = /b/c.pem' 'client_tls_ca_file = /b/c.pem' > b.ini
chown -R postgres /b; su postgres -c 'pgbouncer -d /b/b.ini'
"""
PAPEIS = f"""alter role chat_registro login password '{SENHA}';
create role authenticator login noinherit; grant anon, authenticated to authenticator;
alter database chat_base set log_statement = 'all'; alter database chat_base set log_parameter_max_length = 0;"""


def main():
    original = e.docker
    e.docker = lambda *a, **k: original(*a[:1], *(x for p in (5432, 6543, 3000) for x in ("-p", f"127.0.0.1::{p}")), *a[1:], **k) \
        if a[0] == "run" else original(*a, **k)
    e.subir()
    e.docker = original
    rest = f"{e.NOME}-rest"
    try:
        e.psql("create database chat_base template s01_teste_base", "postgres", checar=True)
        for m in ("saas_chat_1_historico_e_registro", "saas_chat_2_exclusao_ressalvas", "saas_chat_3_ferramentas_de_leitura",
                  "saas_chat_4_configuracao_das_funcoes",
                  "cockpit_10_conferir_contatos_do_hubspot"):
            e.psql(e.achar(m).read_text(encoding="utf-8"), "chat_base", "-1", checar=True)
        e.psql(PAPEIS, "chat_base", checar=True)
        e.docker("exec", e.NOME, "bash", "-c", BOUNCER)
        e.docker("run", "-d", "--rm", "--name", rest, "--network", f"container:{e.NOME}",
                 "-e", "PGRST_DB_URI=postgres://authenticator@127.0.0.1:5432/chat_base", "-e", "PGRST_DB_SCHEMAS=public,saas,cockpit",
                 "-e", "PGRST_DB_ANON_ROLE=anon", "-e", f"PGRST_JWT_SECRET={SEGREDO}", "postgrest/postgrest:v12.2.3")
        porta = {p: e.docker("port", e.NOME, str(p)).stdout.split()[0].rsplit(":", 1)[1] for p in (5432, 6543, 3000)}
        amb = {**os.environ, "NO_COLOR": "1", "ENSAIO_SEGREDO": SEGREDO, "ENSAIO_REST": f"http://127.0.0.1:{porta[3000]}",
               "ENSAIO_DONO": f"postgres://postgres@127.0.0.1:{porta[5432]}/chat_base",
               "ENSAIO_REGISTRO": f"postgres://chat_registro:{SENHA}@127.0.0.1:{porta[6543]}/chat_base"}
        r = subprocess.run(["deno", "test", "--allow-net=127.0.0.1", "--allow-env", "--config", str(e.RAIZ / "supabase/functions/cockpit-chat/deno.json"),
                            str(AQUI / "ponta_a_ponta_test.ts")], env=amb, check=False, timeout=180)
        log = e.docker("logs", e.NOME)
        log = log.stdout + log.stderr
        chaves = e.psql("select chave from public.ensaio_chaves", "chat_base", "-At", checar=True).stdout.split()
        limpo = "chat_gravar_resposta" in log and len(chaves) > 0 and not any(c in log for c in chaves)
        print(f"log do Postgres com todo comando: {'sem nenhuma das' if limpo else 'FALHOU, conferir as'} {len(chaves)} chaves")
        return 0 if r.returncode == 0 and limpo else 1
    finally:
        original("rm", "-fv", rest, checar=False)
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
