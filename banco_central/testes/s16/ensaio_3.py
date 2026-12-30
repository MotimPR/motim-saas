"""Ensaio e mutantes da s16_3 (MOT-581) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/s16/ensaio_3.py             # os casos, as corridas, as travas da aplicação e o outro dono
  python -I banco_central/testes/s16/ensaio_3.py mutantes    # e cada mutante, que tem de morrer no caso dito
Monta a cadeia inteira de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), com a
s16_1 e a s16_2 e sem a s16_3 nem as s16_* que vierem depois dela, e ensaia a s16_3 em cópias desse banco, 4 ao mesmo
tempo no mesmo container.
Os casos de uma sessão estão no 3_ligacoes_pelo_cockpit.sql. Aqui ficam os que pedem duas sessões ou outro banco:
  x1  a carga (a função real) segura a trava por mais de 3 s: a decisão sai com PT503 e nada muda; pedido com valor fora
      do aceito é recusado na hora, sem esperar a carga
  x2  a carga termina antes: a decisão espera por ela e grava
  x3  duas pessoas decidem a mesma ligação: a segunda espera a primeira e recebe PT409
  x4  a linha da ligação presa por outra sessão por mais de 3 s: PT503
  x5  a outra sessão tem a trava da carga e pede a linha (a carga e a s16_decide_ligacao reais): ninguém fica preso
  x6  recusar uma confirmada com o sinal dela preso por outra sessão: PT503, a ligação segue confirmada e o sinal em vigor
  x7  a ligação é excluída enquanto a decisão espera a linha: P0002
  x8  a pessoa sai da lista enquanto a decisão dela espera a linha: 42501, e nada é gravado
  x9  a pessoa sai da lista e a ligação é excluída enquanto a decisão espera: 42501, e não a recusa da ligação
  t1 a t6  as travas da aplicação: já aplicada, sem a s16_1, sem a saas.e_membro(), outro dono, sem bypassrls e a trava da
      carga trocada
  n1  tudo de um dono sem superusuário, com os atributos do postgres do Supabase: aplica e os casos de uma sessão passam
As sessões das corridas se esperam pelo estado uma da outra, nunca pelo relógio.
O sorteio_3.py, ao lado, compara as mesmas funções com as regras escritas por fora do banco, em sequências sorteadas.
Um mutante só conta como morto se o caso dito rodou e falhou: banco que não subiu ou ensaio abortado aparece como vivo.
MIGRACAO=<arquivo> troca a migração ensaiada. Sai 0 só com tudo certo.
"""

import io
import json
import os
import pathlib
import re
import sys
import tarfile
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
import ensaio_1 as e  # noqa: E402

e.NOME = f"s16-3-ensaio-{os.getpid()}"
BASE = "s01_teste_base"


def migracao(nome):
    """A mesma regra do ensaio.py. O arquivo de uma migração do S16: em a_aplicar/ ou, depois de aplicada, em migracoes/ com
    a versão na frente do nome. Tem de haver exatamente um. Sem nenhum, ou com mais de um, o ensaio para aqui e diz qual
    faltou ou sobrou: a cadeia de base é montada pelo nome dos arquivos."""
    achados = sorted(f.relative_to(e.RAIZ).as_posix() for f in e.MIG.rglob("*.sql") if re.fullmatch(rf"(\d+_)?{re.escape(nome)}\.sql", f.name))
    if len(achados) != 1:
        sys.exit(f"PAROU: a migração {nome} tem de estar em exatamente um arquivo de banco_central/migracoes: "
                 + ("faltou" if not achados else "sobrou, há " + " e ".join(achados)))
    return e.RAIZ / achados[0]


for _nome in ("s16_1_vaga_como_sinal", "s16_2_acertos_antes_da_primeira_gravacao"):
    migracao(_nome)  # as duas ficam na cadeia de base: uma de cada, nem faltando nem sobrando
ARQ_3 = migracao("s16_3_confirmar_ligacao_pelo_cockpit")
SQL = pathlib.Path(os.environ.get("MIGRACAO") or ARQ_3).read_text(encoding="utf-8")
TESTE = (AQUI / "3_ligacoes_pelo_cockpit.sql").read_text(encoding="utf-8")
DE_UMA_SESSAO = re.findall(r"^create function pg_temp\.caso_(\w+)\(", TESTE, re.M)
CORRIDAS = "x1 x2 x3 x4 x5 x6 x7 x8 x9".split()
TRAVAS = "t1 t2 t3 t4 t5 t6".split()
CASOS = [*DE_UMA_SESSAO, *CORRIDAS, *TRAVAS, "n1"]


def arvore():
    """A pasta banco_central em tar, com LF, sem as s16_* da 3 em diante e sem os casos do S01 (só o preparo da cadeia).
    As s16_* saem nas duas formas de nome: em a_aplicar/ e, depois de aplicadas, em migracoes/ com a versão na frente."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((e.RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(e.RAIZ).as_posix()
            if not f.is_file() or re.search(r"migracoes/.*s16_(?![12]_)\d+_", rel) or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes().replace(b"\r\n", b"\n") if f.suffix in (".sql", ".sh") else f.read_bytes()
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def num_banco(b, sql, *extra):
    """Um psql só (cada docker exec custa caro): banco novo, copiado da cadeia, a migração numa transação e o que vier depois."""
    return e.psql(f"drop database if exists {b} (force);\ncreate database {b} template {BASE};\n\\c {b}\nbegin;\n{sql}\ncommit;\n"
                  + "".join(extra) + f"\n\\c postgres\ndrop database {b} (force);\n", "postgres", "-At")


def casos(sql, b):
    s = num_banco(b, sql, TESTE)
    m = re.search(r"ENSAIO s16_3: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


# As corridas ------------------------------------------------------------------------------------------------------------

ADA, BETO = "00000000-0000-4000-8000-0000000003a1", "00000000-0000-4000-8000-0000000003a2"
PREPARO = f"""
insert into auth.users (id, email, email_confirmed_at) values
  ('{ADA}', 'Ada.Inventada@motim.cc', now()), ('{BETO}', 'beto.inventado@motim.cc', now());
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', 'motim.cc')), now()
from auth.users u where u.id in ('{ADA}', '{BETO}');
insert into banco_central.s16_quem_decide_ligacao (email) values ('ada.inventada@motim.cc'), ('beto.inventado@motim.cc');
insert into banco_central.empresas (chave, nome, icp, dominio)
values ('nome:S16-3 Aurora Inventada', 'Aurora Inventada', 'sim', 'aurorainventada.com.br');
insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo)
select id, 'portal_solides', 'aurora-inventada', 'Aurora Inventada S.A.', 'endereco' from banco_central.empresas where nome = 'Aurora Inventada';
create table public.acabou (n int);
-- espera até 30 s a consulta dar verdadeiro; se não der, erro: seguir deixaria o caso passar sem a corrida
create procedure public.esperar(q text) language plpgsql as $$
declare ok boolean;
begin
  for i in 1 .. 1500 loop
    perform pg_stat_clear_snapshot();
    execute q into ok;
    if ok then return; end if;
    perform pg_sleep(0.02);
  end loop;
  raise exception 'a outra sessão não chegou: %', q;
end $$;
-- um lote da captura com uma vaga do endereço da ligação
create function public.lote() returns jsonb language sql as $$
  select jsonb_build_object('formato', 's16-1', 'regra', 's16-v1', 'lido_em', (now() at time zone 'America/Sao_Paulo')::date,
    'leituras', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', 'situacao', 'lida')),
    'vagas', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', 'identificador', 'aurora-inventada',
      'empresa', 'Aurora Inventada', 'numero', '101', 'titulo', 'Analista de Marketing', 'cidade', 'Curitiba', 'uf', 'PR', 'pais', 'BR',
      'publicada_em', (now() at time zone 'America/Sao_Paulo')::date - 5, 'grupo', 'marketing', 'nivel', 4,
      'link', 'https://aurora-inventada.vagas.solides.com.br/vaga/101'))) $$;
"""
PEGAR = "select id as l from banco_central.s16_ligacoes \\gset\n"
CARGA = "begin;\nselect banco_central.s16_carga(public.lote()) \\g /dev/null\n"
# A sessão que segura avisa com uma trava consultiva só dela, que aparece em pg_locks na hora, e só confirma quando a
# outra terminou (ATE_ACABAR) ou está parada numa trava (ATE_ESPERAREM).
SEGUREI = "select pg_advisory_lock(543) \\g /dev/null\n"
QUANDO_SEGURAR = ("call public.esperar($q$select exists (select 1 from pg_locks k where k.locktype = 'advisory' and k.objid = 543 and k.granted "
                  "and k.database = (select d.oid from pg_database d where d.datname = current_database()))$q$);\n")
ATE_ESPERAREM = ("call public.esperar($q$select exists (select 1 from pg_stat_activity a where a.datname = current_database() "
                 "and a.pid <> pg_backend_pid() and a.wait_event_type = 'Lock')$q$);\n")
ATE_ACABAR = "call public.esperar('select exists (select 1 from public.acabou)');\n"
FIM = "commit;\nselect 'A TERMINOU';\n"
CONFIRMADA_COM_SINAL = ("select banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes), 'confirmada', 'Pessoa Inventada');\n"
                        "select banco_central.s16_carga(public.lote()) \\g /dev/null\n")
# A Ada sai da lista de quem decide na sessão que segura a trava, depois de a decisão dela já ter passado pela entrada
SAI_DA_LISTA = "delete from banco_central.s16_quem_decide_ligacao where email = 'ada.inventada@motim.cc';\n"
ESTADO = ("select l.situacao || ' ' || coalesce(l.decidida_por, '-') || ' ' || (l.excluido_em is not null) || ' ' || "
          "(select count(*) from banco_central.v_sinais_ativos s where s.codigo_sinal = 'S16') from banco_central.s16_ligacoes l")


def decide(quem, decisao, lida):
    """A chamada do app: o papel authenticated, com o login no JWT, dentro de uma transação."""
    return (f"begin;\nset local role authenticated;\nselect set_config('request.jwt.claims', '{{\"sub\":\"{quem}\"}}', true) \\g /dev/null\n"
            f"select 'GRAVOU ' || cockpit.decidir_ligacao_de_vagas(:l, '{decisao}', '{lida}');\n")


def depois(*pedidos):
    """A segunda sessão: começa quando a primeira avisa, faz cada pedido (quem, decisão, situação lida) numa transação e avisa
    quando termina, com erro ou sem."""
    return "\\set ON_ERROR_STOP 0\n" + PEGAR + QUANDO_SEGURAR + "".join(decide(*p) + "commit;\n" for p in pedidos) + "insert into public.acabou values (1);\n"


# caso: (o que vem antes, a sessão que segura, a que decide, o que a que decide tem de dizer, o estado no fim)
# No x1, o primeiro pedido tem a decisão fora da lista: se esperasse a carga, sairia com PT503 como o segundo.
# No x8 e no x9, a Ada passa pela entrada com a lista como estava e fica esperando a linha; quem segura a linha tira a Ada
# da lista e solta. No x9 a ligação também some: a recusa tem de ser a de quem pode, que vem antes do estado da ligação.
X = {
    "x1": ("", CARGA + SEGUREI + ATE_ACABAR + FIM, depois((ADA, "talvez", "a_confirmar"), (ADA, "confirmada", "a_confirmar")),
           "22023: cockpit: decisão fora da lista|PT503: cockpit: outra gravação está em andamento; tente de novo", "a_confirmar - false 0"),
    "x2": ("", CARGA + SEGUREI + ATE_ESPERAREM + "select pg_sleep(0.3) \\g /dev/null\n" + FIM, depois((ADA, "confirmada", "a_confirmar")),
           "GRAVOU ", "confirmada ada.inventada@motim.cc false 0"),
    "x3": ("", PEGAR + decide(ADA, "confirmada", "a_confirmar") + "reset role;\n" + SEGUREI + ATE_ESPERAREM + FIM, depois((BETO, "recusada", "a_confirmar")),
           "PT409: cockpit: outra pessoa gravou antes; recarregue", "confirmada ada.inventada@motim.cc false 0"),
    "x4": ("", PEGAR + "begin;\nselect 1 from banco_central.s16_ligacoes where id = :l for update \\g /dev/null\n" + SEGUREI + ATE_ACABAR + FIM,
           depois((ADA, "confirmada", "a_confirmar")), "PT503: cockpit: outra gravação está em andamento; tente de novo", "a_confirmar - false 0"),
    "x5": ("", PEGAR + CARGA + SEGUREI + ATE_ESPERAREM + "select banco_central.s16_decide_ligacao(:l, 'recusada', 'Pessoa Inventada') \\g /dev/null\n" + FIM,
           depois((ADA, "confirmada", "a_confirmar")), "PT409: cockpit: outra pessoa gravou antes; recarregue", "recusada Pessoa Inventada false 0"),
    "x6": (CONFIRMADA_COM_SINAL, "begin;\nselect 1 from banco_central.sinais where codigo_sinal = 'S16' for update \\g /dev/null\n" + SEGUREI + ATE_ACABAR + FIM,
           depois((ADA, "recusada", "confirmada")), "PT503: cockpit: outra gravação está em andamento; tente de novo", "confirmada Pessoa Inventada false 1"),
    "x7": ("", PEGAR + "begin;\ndelete from banco_central.s16_ligacoes where id = :l;\n" + SEGUREI + ATE_ESPERAREM + FIM,
           depois((ADA, "confirmada", "a_confirmar")), "P0002: cockpit: esta ligação não está mais disponível", "a_confirmar - true 0"),
    "x8": ("", PEGAR + "begin;\nselect 1 from banco_central.s16_ligacoes where id = :l for update \\g /dev/null\n" + SEGUREI + ATE_ESPERAREM + SAI_DA_LISTA + FIM,
           depois((ADA, "confirmada", "a_confirmar")), "42501: cockpit: sem permissão para decidir ligação de vagas", "a_confirmar - false 0"),
    "x9": ("", PEGAR + "begin;\ndelete from banco_central.s16_ligacoes where id = :l;\n" + SEGUREI + ATE_ESPERAREM + SAI_DA_LISTA + FIM,
           depois((ADA, "confirmada", "a_confirmar")), "42501: cockpit: sem permissão para decidir ligação de vagas", "a_confirmar - true 0"),
}


def corrida(k, sql, b):
    """As duas sessões num docker exec só: o banco, a migração, o preparo, as sessões ao mesmo tempo e o estado no fim."""
    antes, segura, decide_, diz, fim = X[k]
    psql = "psql -U postgres -v ON_ERROR_STOP=1 -q -At"
    roteiro = f"""{psql} -d postgres > /tmp/{b}.p 2>&1 <<'FIM_DO_PREPARO' || {{ echo NAO_RODOU; tail -c 400 /tmp/{b}.p; exit 0; }}
drop database if exists {b} (force);
create database {b} template {BASE};
\\c {b}
begin;
{sql}
commit;
{PREPARO}{antes}
FIM_DO_PREPARO
cat > /tmp/{b}.a <<'FIM_DA_SESSAO'
{segura}
FIM_DA_SESSAO
cat > /tmp/{b}.b <<'FIM_DA_SESSAO'
{decide_}
FIM_DA_SESSAO
({psql} -v VERBOSITY=verbose -d {b} -f /tmp/{b}.a > /tmp/{b}.sa 2>&1) &
({psql} -v VERBOSITY=verbose -d {b} -f /tmp/{b}.b > /tmp/{b}.sb 2>&1) &
wait
cat /tmp/{b}.sa; echo =====; cat /tmp/{b}.sb; echo =====
{psql} -d {b} -c "{ESTADO}"
{psql} -d postgres -c "drop database {b} (force)"
"""
    s = e.docker("exec", "-i", e.NOME, "bash", "-s", entrada=roteiro, checar=False).stdout
    if "NAO_RODOU" in s or s.count("=====") != 2:
        return "não rodou: " + " ".join(s.split())[-400:]
    sa, sb, estado = (x.strip() for x in s.split("====="))
    certo = ("A TERMINOU" in sa and "ERROR" not in sa and all(d in sb for d in diz.split("|")) and estado == fim
             and sb.count("ERROR") == (0 if diz.startswith("GRAVOU") else len(diz.split("|"))))
    return "ok" if certo else f"FALHOU: segura [{' '.join(sa.split())[-250:]}] decide [{' '.join(sb.split())[-350:]}] fim [{estado}]"


# As travas da aplicação e o outro dono ----------------------------------------------------------------------------------

DECIDE = "banco_central.s16_decide_ligacao(bigint, text, text, text)"


def trava(k, sql, b):
    papel = "grant usage, create on schema cockpit to {0}; grant usage on schema saas, auth, banco_central to {0}; set local role {0};\n"
    antes, msg = {
        "t1": (SQL, "already exists"),
        "t2": (f"alter function {DECIDE} rename to outra;\n", "s16_3: aplique antes a s16_1_vaga_como_sinal"),
        "t3": ("alter function saas.e_membro() rename to outra;\n", "s16_3: faltam o esquema cockpit ou a saas.e_membro()"),
        "t4": (papel.format("outro_dono"), "s16_3: aplique como o dono da s16_decide_ligacao, não como outro_dono"),
        "t5": (f"alter function {DECIDE} owner to sem_bypass;\n" + papel.format("sem_bypass"),
               "s16_3: aplique com um papel que tenha bypassrls, não como sem_bypass"),
        "t6": ("do $$ begin execute replace(pg_get_functiondef('banco_central.s16_carga(jsonb)'::regprocedure), "
               "'''s16_carga'', 0', '''s16_outra'', 0'); end $$;\n", "s16_3: a trava da carga do S16 mudou"),
    }[k]
    s = num_banco(b, antes + sql)
    if s.returncode != 0 and "ERROR:" not in s.stderr:  # não foi o Postgres que recusou: a trava nem rodou
        return None
    return "ok" if s.returncode != 0 and msg in s.stderr else f"FALHOU: {s.stderr[:300] or 'aplicou'}"


def outro_dono(sql, b):
    """Tudo o que é da cadeia passa para um papel sem superusuário, que aplica a migração; os casos rodam como antes."""
    r = e.psql(f"drop database if exists {b} (force);\ncreate database {b} template {BASE};\n\\c {b}\n" + e.TROCAR_DONO, "postgres")
    if r.returncode != 0:
        return "não rodou: " + r.stderr[-300:]
    s = e.docker("exec", "-i", e.NOME, "psql", "-U", e.DONO, "-d", b, "-v", "ON_ERROR_STOP=1", "-q", "-1", entrada=sql, checar=False)
    if s.returncode != 0:
        return f"FALHOU: não aplicou: {s.stderr[:300]}"
    s = e.psql(TESTE + "\nselect 'DONOS ' || string_agg(distinct pg_get_userbyid(proowner), ',') from pg_proc where pronamespace = 'cockpit'::regnamespace "
               f"and proname like '%ligac%';\n\\c postgres\ndrop database {b} (force);\n", b, "-At")
    m = re.search(r"ENSAIO s16_3: (\{.*\})", s.stdout)
    falhos = {k: v for k, v in json.loads(m.group(1)).items() if v != "ok"} if m else {"abortou": (s.stderr or s.stdout)[-300:]}
    return "ok" if not falhos and f"DONOS {e.DONO}\n" in s.stdout else f"FALHOU: {falhos} {s.stdout[-120:]}"


# Os mutantes ------------------------------------------------------------------------------------------------------------

LER, DECIDIR, PODE = "cockpit.ler_ligacoes_de_vagas(text)", "cockpit.decidir_ligacao_de_vagas(bigint, text, text, text)", "cockpit.pode_decidir_ligacao_de_vagas()"
TODOS = "from public, anon, authenticated, service_role;"
CAMINHO_DA_LEITURA = "security definer\nset search_path = pg_catalog, pg_temp\nset timezone"
CAMINHO_DA_ESCRITA = "security definer\nset search_path = pg_catalog, pg_temp\nset lock_timeout"
CAMINHO_DA_REGRA = "security invoker\nset search_path = pg_catalog, pg_temp\nas $f$"
LISTA = "banco_central.s16_quem_decide_ligacao"
QUEM_LE = "  if not coalesce((select saas.e_membro()), false) then\n    return;\n  end if;\n"
AVISO = "    'pode_decidir', coalesce((select cockpit.pode_decidir_ligacao_de_vagas()), false),\n"
NA_LISTA = ("\n     and exists (select 1 from auth.users u join banco_central.s16_quem_decide_ligacao q on q.email = lower(u.email)\n"
            "                  where u.id = (select auth.uid()) and q.excluido_em is null);")
FORMATO = "check (email ~ '^[a-z0-9._%+-]+@[a-z0-9.-]+$')"
AUDITORIA = "select banco_central.ligar_auditoria('s16_quem_decide_ligacao');\n"
CARIMBO = (f"create trigger c_carimbo before update on {LISTA}\n"
           "  for each row execute function banco_central.fn_carimbo();\n")
EXCLUSAO = (f"create trigger b_exclusao before delete on {LISTA}\n"
            "  for each row when (pg_trigger_depth() = 0) execute function banco_central.fn_excluir_como_marcacao();\n")
FORA_NA_LEITURA = ("  if v_situacao not in ('a_confirmar', 'confirmada', 'recusada') then\n"
                   "    raise exception 'cockpit: situação fora da lista' using errcode = '22023';\n  end if;\n")
SO_MEMBRO = ("  if not coalesce((select saas.e_membro()), false) then\n"
             "    raise exception 'cockpit: só para membro do SaaS' using errcode = '42501';\n  end if;\n")
SO_QUEM_PODE = ("  if not coalesce((select cockpit.pode_decidir_ligacao_de_vagas()), false) then\n"
                "    raise exception 'cockpit: sem permissão para decidir ligação de vagas' using errcode = '42501';\n  end if;\n")
DECISAO = ("  if p_decisao is null or p_decisao not in ('confirmada', 'recusada') then\n"
           "    raise exception 'cockpit: decisão fora da lista' using errcode = '22023';\n  end if;\n")
LIDA = ("  if p_situacao_lida is null or p_situacao_lida not in ('a_confirmar', 'confirmada', 'recusada') then\n"
        "    raise exception 'cockpit: situação fora da lista' using errcode = '22023';\n  end if;\n")
IGUAL = ("  if p_situacao_lida = p_decisao then\n"
         "    raise exception 'cockpit: a ligação já está nessa situação' using errcode = '22023';\n  end if;\n")
TRAVA_DA_CARGA = "    perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));\n"
LINHA = ("    select l.id, l.fonte, l.identificador, l.situacao into v_id, v_fonte, v_identificador, v_situacao\n"
         "      from banco_central.s16_ligacoes l\n     where l.id = p_id and l.excluido_em is null\n")
SEM_LIGACAO = ("    if v_id is null then\n"
               "      raise exception 'cockpit: esta ligação não está mais disponível' using errcode = 'P0002';\n    end if;\n")
MUDOU = ("    if v_situacao is distinct from p_situacao_lida then\n"
         "      raise exception 'cockpit: outra pessoa gravou antes; recarregue' using errcode = 'PT409';\n    end if;\n")
JA_CONFIRMADO = ("    if p_decisao = 'confirmada' and exists (\n         select 1 from banco_central.s16_ligacoes o\n"
                 "          where o.fonte = v_fonte and o.identificador = v_identificador and o.situacao = 'confirmada'\n"
                 "            and o.excluido_em is null) then\n"
                 "      raise exception 'cockpit: este endereço já está confirmado em outra ligação' using errcode = 'PT409';\n    end if;\n")
DE_NOVO = ("    select lower(u.email) into v_email from auth.users u\n"
           "     where u.id = (select auth.uid()) and cockpit.pode_decidir_ligacao_de_vagas();\n")
SEM_PODER = ("    if v_email is null then\n"
             "      raise exception 'cockpit: sem permissão para decidir ligação de vagas' using errcode = '42501';\n    end if;\n")
LONGO = ("  if length(v_observacao) > 500 then\n"
         "    raise exception 'cockpit: texto longo demais' using errcode = '22023';\n  end if;\n")
GRAVA = "    perform banco_central.s16_decide_ligacao(v_id, p_decisao, v_email, v_observacao);\n"
ESPERA = ("  exception when lock_not_available then\n"
          "    raise exception 'cockpit: outra gravação está em andamento; tente de novo' using errcode = 'PT503';\n  end;\n")
OBS_DA_ESCRITA = "nullif(btrim(p_observacao, E' \\t\\r\\n'), '')"
OBS_DA_LEITURA = "nullif(btrim(d.observacao, E' \\t\\r\\n'), '')"
ORDEM = ("row_number() over (order by case when v.situacao <> 'a_confirmar' then v.decidida_em end desc nulls last,\n"
         "                                       v.fonte, v.identificador, lower(btrim(e.nome)), v.id) n")
DA_OUTRA = "where o.fonte = d.fonte and o.identificador = d.identificador and o.situacao = 'confirmada'"
NA_OUTRA = "where o.fonte = v_fonte and o.identificador = v_identificador and o.situacao = 'confirmada'"

# (nome, caso em que tem de morrer, trecho, o que entra no lugar); com vários trechos, uma lista de pares e None
M = [
    # quem executa e como roda
    ("sem o revoke da leitura", "g1", f"revoke all on function {LER} {TODOS}", ""),
    ("revoke da leitura sem o anon", "g1", f"revoke all on function {LER} {TODOS}", f"revoke all on function {LER} from public, authenticated, service_role;"),
    ("sem o revoke da escrita", "g1", f"revoke all on function {DECIDIR} {TODOS}", ""),
    ("revoke da escrita sem a service_role", "g1", f"revoke all on function {DECIDIR} {TODOS}", f"revoke all on function {DECIDIR} from public, anon, authenticated;"),
    ("sem o revoke da regra de quem pode", "g1", f"revoke all on function {PODE} {TODOS}", ""),
    ("o authenticated executa a regra de quem pode", "g1", f"revoke all on function {PODE} {TODOS}", f"revoke all on function {PODE} from public, anon, service_role;"),
    ("leitura para o anon", "g2", f"grant execute on function {LER} to authenticated;", f"grant execute on function {LER} to authenticated, anon;"),
    ("escrita para a service_role", "g2", f"grant execute on function {DECIDIR} to authenticated;", f"grant execute on function {DECIDIR} to authenticated, service_role;"),
    ("leitura security invoker", "g1", "stable\nsecurity definer\n", "stable\nsecurity invoker\n"),
    ("escrita security invoker", "g1", "volatile\nsecurity definer\n", "volatile\nsecurity invoker\n"),
    ("regra de quem pode security definer", "g1", "stable\nsecurity invoker\n", "stable\nsecurity definer\n"),
    ("leitura sem search_path", "g1", CAMINHO_DA_LEITURA, "security definer\nset timezone"),
    ("escrita sem search_path", "g1", CAMINHO_DA_ESCRITA, "security definer\nset lock_timeout"),
    ("regra de quem pode sem search_path", "g1", CAMINHO_DA_REGRA, "security invoker\nas $f$"),
    # a configuração igual à das funções mais novas, em toda função do S16
    ("leitura com a configuração de antes", "g6", CAMINHO_DA_LEITURA, CAMINHO_DA_LEITURA.replace("pg_catalog, pg_temp", "''")),
    ("leitura com outra configuração", "g6", CAMINHO_DA_LEITURA, CAMINHO_DA_LEITURA.replace("pg_catalog, pg_temp", "pg_catalog")),
    ("escrita com a configuração de antes", "g6", CAMINHO_DA_ESCRITA, CAMINHO_DA_ESCRITA.replace("pg_catalog, pg_temp", "''")),
    ("escrita com a configuração em outra ordem", "g6", CAMINHO_DA_ESCRITA, CAMINHO_DA_ESCRITA.replace("pg_catalog, pg_temp", "pg_temp, pg_catalog")),
    ("regra de quem pode com a configuração de antes", "g6", CAMINHO_DA_REGRA, CAMINHO_DA_REGRA.replace("pg_catalog, pg_temp", "''")),
    ("regra de quem pode com outra configuração", "g6", CAMINHO_DA_REGRA, CAMINHO_DA_REGRA.replace("pg_catalog, pg_temp", "cockpit, pg_catalog")),
    ("escrita sem prazo para a trava", "g1", "set lock_timeout = '3s'  -- a espera pela carga, ou por outra gravação, acaba antes dos 8 s do papel authenticated\n", ""),
    ("prazo da trava acima do prazo da consulta", "g1", "set lock_timeout = '3s'", "set lock_timeout = '30s'"),
    # a lista de quem decide
    ("lista sem RLS", "g1", f"alter table {LISTA} enable row level security;\n", ""),
    ("lista sem forçar a RLS", "g1", f"alter table {LISTA} force row level security;\n", ""),
    ("lista com política que abre a leitura", "g1", AUDITORIA, AUDITORIA + f"create policy leitura on {LISTA} for select to authenticated using (true);\n"),
    ("lista com leitura para o authenticated", "g1", f"revoke all on {LISTA} {TODOS}", f"revoke all on {LISTA} {TODOS}\ngrant select on {LISTA} to authenticated;"),
    ("lista com escrita para a service_role", "g1", f"revoke all on {LISTA} {TODOS}", f"revoke all on {LISTA} {TODOS}\ngrant insert, delete on {LISTA} to service_role;"),
    ("lista com uma coluna aberta para o anon", "g1", f"revoke all on {LISTA} {TODOS}", f"revoke all on {LISTA} {TODOS}\ngrant select (email) on {LISTA} to anon;"),
    ("lista com manutenção para o authenticated", "g1", f"revoke all on {LISTA} {TODOS}", f"revoke all on {LISTA} {TODOS}\ngrant maintain on {LISTA} to authenticated;"),
    ("lista com leitura para o papel da captura", "g1", f"revoke all on {LISTA} {TODOS}", f"revoke all on {LISTA} {TODOS}\ngrant select on {LISTA} to s16_captura;"),
    ("lista com uma coluna aberta para o papel da captura", "g1", f"revoke all on {LISTA} {TODOS}",
     f"revoke all on {LISTA} {TODOS}\ngrant update (email) on {LISTA} to s16_captura;"),
    ("sequência da lista aberta para o papel da captura", "g1", f"revoke all on {LISTA} {TODOS}",
     f"revoke all on {LISTA} {TODOS}\ngrant usage on sequence {LISTA}_id_seq to s16_captura;"),
    ("lista aceita e-mail com maiúscula", "g5", FORMATO, "check (email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$')"),
    ("lista aceita e-mail com espaço", "g5", FORMATO, "check (email = lower(email) and position('@' in email) > 1)"),
    ("lista aceita a mesma pessoa duas vezes", "g5", "create unique index s16_quem_decide_ligacao_email_key", "create index s16_quem_decide_ligacao_email_key"),
    ("quem saiu da lista não pode voltar", "g4", "(email)\n  where excluido_em is null;", "(email);"),
    ("apagar da lista apaga de verdade", "g5", EXCLUSAO, ""),
    ("lista sem auditoria", "g5", AUDITORIA, ""),
    ("lista sem o carimbo de quem mexeu", "g5", CARIMBO, ""),
    # quem lê e quem decide
    ("leitura sem conferir quem pede", "g3", QUEM_LE, ""),
    ("leitura só para quem decide", "g4", QUEM_LE, QUEM_LE.replace("saas.e_membro()", "cockpit.pode_decidir_ligacao_de_vagas()")),
    ("leitura olha o valor antes de quem pede", "g3", QUEM_LE + FORA_NA_LEITURA, FORA_NA_LEITURA + QUEM_LE),
    ("leitura avisa a todo membro que pode decidir", "g4", AVISO, "    'pode_decidir', coalesce((select saas.e_membro()), false),\n"),
    ("leitura avisa sempre que pode decidir", "g4", AVISO, "    'pode_decidir', true,\n"),
    ("leitura avisa sempre que não pode decidir", "l1", AVISO, "    'pode_decidir', false,\n"),
    ("leitura sem o aviso de quem pode decidir", "l1", AVISO, ""),
    ("escrita sem conferir o membro", "g3", SO_MEMBRO, ""),
    ("escrita sem conferir quem pode", "g4", SO_QUEM_PODE, ""),
    ("escrita olha os valores antes de quem pede", "g3", SO_MEMBRO + SO_QUEM_PODE + DECISAO + LIDA, DECISAO + LIDA + SO_MEMBRO + SO_QUEM_PODE),
    ("regra de quem decide sem a lista", "g4", NA_LISTA, ";"),
    ("regra de quem decide conta quem saiu da lista", "g4", " and q.excluido_em is null);", ");"),
    ("regra de quem decide aceita o administrador do SaaS", "g4",
     [("     and exists (select 1 from auth.users u join banco_central.s16_quem_decide_ligacao q",
       "     and (exists (select 1 from auth.users a join saas.membros m on m.email = lower(a.email)\n"
       "                   where a.id = (select auth.uid()) and m.ativo and m.papel = 'admin')\n"
       "          or exists (select 1 from auth.users u join banco_central.s16_quem_decide_ligacao q"),
      (" and q.excluido_em is null);", " and q.excluido_em is null));")], None),
    ("regra de quem decide sem o membro", "g3", "select coalesce((select saas.e_membro()), false)\n     and exists", "select exists"),
    ("regra de quem decide compara o e-mail com a caixa do login", "l1", "q.email = lower(u.email)", "q.email = u.email"),
    # a leitura
    ("situação nula não é a padrão", "l1", "v_situacao text := coalesce(p_situacao, 'a_confirmar');", "v_situacao text := p_situacao;"),
    ("situação fora da lista passa na leitura", "l4", FORA_NA_LEITURA, ""),
    ("teto dito diferente do aplicado", "l1", "'teto', 200,", "'teto', 100,"),
    ("contagens só da situação pedida", "l1", "                  from vivas v),", "                  from da_vez v),"),
    ("excluída entra na lista e na contagem", "l4", "    where l.excluido_em is null),", "    where true),"),
    ("lista sem teto", "l5", "from da_vez d where d.n <= 200)", "from da_vez d where true)"),
    ("teto de 201", "l5", "from da_vez d where d.n <= 200)", "from da_vez d where d.n <= 201)"),
    ("lista vazia sai nula", "l4", "from da_vez d where d.n <= 200), '[]'::jsonb));", "from da_vez d where d.n <= 200), null::jsonb));"),
    ("a confirmar na ordem do id", "l1", "v.fonte, v.identificador, lower(btrim(e.nome)), v.id) n", "v.id) n"),
    ("ordem sem o nome da conta", "l1", "v.fonte, v.identificador, lower(btrim(e.nome)), v.id) n", "v.fonte, v.identificador, v.id) n"),
    ("ordem sem a fonte", "l1", "v.fonte, v.identificador, lower(btrim(e.nome)), v.id) n", "v.identificador, lower(btrim(e.nome)), v.id) n"),
    ("decididas da mais antiga para a mais recente", "l4", "v.decidida_em end desc nulls last,", "v.decidida_em end nulls last,"),
    ("decididas sem ordem pela data", "l4", "order by case when v.situacao <> 'a_confirmar' then v.decidida_em end desc nulls last,\n", "order by\n"),
    ("quem decidiu sai", "l2", "'observacao', " + OBS_DA_LEITURA + ",",
     "'observacao', " + OBS_DA_LEITURA + ", 'decidida_por', (select x.decidida_por from banco_central.s16_ligacoes x where x.id = d.id),"),
    ("id da conta sai", "l2", "               'id', d.id,\n", "               'id', d.id, 'empresa_id', d.empresa_id,\n"),
    ("perfil da conta no lugar do domínio", "l2", "select v.*, e.nome empresa, e.dominio,", "select v.*, e.nome empresa, coalesce(e.linkedin_url, e.dominio) dominio,"),
    ("nome da conta não aparado", "l1", "'empresa', nullif(btrim(d.empresa), ''),", "'empresa', d.empresa,"),
    ("domínio vazio não vira nulo", "l1", "'dominio', nullif(btrim(d.dominio), ''),", "'dominio', d.dominio,"),
    ("motivo vazio não vira nulo", "l1", "'motivo', nullif(btrim(d.motivo), ''),", "'motivo', d.motivo,"),
    ("observação da leitura não aparada", "l4", OBS_DA_LEITURA, "d.observacao"),
    ("observação da leitura aparada só de espaço", "l4", OBS_DA_LEITURA, "nullif(btrim(d.observacao), '')"),
    ("link do Sólides sem a barra", "l1", "|| '.vagas.solides.com.br/'", "|| '.vagas.solides.com.br'"),
    ("link do site sem https", "l1", "when 'portal_site_empresa' then 'https://' || d.identificador || '/' end", "when 'portal_site_empresa' then 'http://' || d.identificador || '/' end"),
    ("fonte desconhecida ganha link", "l1", "when 'portal_site_empresa' then 'https://' || d.identificador || '/' end", "else 'https://' || d.identificador || '/' end"),
    ("desde com a hora", "l1", "'desde', d.criado_em::date,", "'desde', d.criado_em,"),
    ("dia da decisão com a hora", "l4", "'decidida_em', d.decidida_em::date,", "'decidida_em', d.decidida_em,"),
    ("sem o fuso de São Paulo", "l6", "set timezone = 'America/Sao_Paulo'  -- os dias que saem são os de São Paulo\n", ""),
    ("dias em UTC", "l6", "set timezone = 'America/Sao_Paulo'", "set timezone = 'UTC'"),
    ("a confirmada aponta para ela mesma", "l3", "\n                   and o.id <> d.id))", "))"),
    ("a recusada conta como dona do endereço", "l3", DA_OUTRA, DA_OUTRA.replace("= 'confirmada'", "<> 'a_confirmar'")),
    ("a confirmada de outra fonte conta na leitura", "l3", DA_OUTRA, DA_OUTRA.replace("o.fonte = d.fonte and ", "")),
    ("a confirmada excluída conta na leitura", "l3", "from vivas o join banco_central.empresas oe", "from banco_central.s16_ligacoes o join banco_central.empresas oe"),
    # a escrita
    ("quem decidiu vem do app.usuario", "u1", GRAVA,
     GRAVA.replace("v_email,", "coalesce(nullif(current_setting('app.usuario', true), ''), v_email),")),
    ("quem decidiu com a caixa do login", "d1", "select lower(u.email) into v_email", "select u.email into v_email"),
    ("sem a origem", "u1", "    perform set_config('app.origem', 'cockpit', true);\n", ""),
    ("não devolve o id", "d1", "  return v_id;\n", "  return null;\n"),
    ("observação da escrita não aparada", "d1", OBS_DA_ESCRITA, "p_observacao"),
    ("observação vazia não apaga a anterior", "d2", OBS_DA_ESCRITA, "btrim(p_observacao, E' \\t\\r\\n')"),
    ("sem conferir a situação lida", "d4", MUDOU, ""),
    ("a situação lida só vale para recusar", "d4", "if v_situacao is distinct from p_situacao_lida then", "if p_decisao = 'recusada' and v_situacao is distinct from p_situacao_lida then"),
    ("a situação lida só vale para confirmar", "d4", "if v_situacao is distinct from p_situacao_lida then", "if p_decisao = 'confirmada' and v_situacao is distinct from p_situacao_lida then"),
    ("pedir a situação atual passa", "d5", IGUAL, ""),
    ("sem conferir o endereço já confirmado", "d6", JA_CONFIRMADO, ""),
    ("endereço confirmado em outra impede até a recusa", "d6", "if p_decisao = 'confirmada' and exists (", "if exists ("),
    ("a confirmada excluída impede", "d6", "\n            and o.excluido_em is null) then", ") then"),
    ("a recusada impede", "d6", NA_OUTRA, NA_OUTRA.replace("= 'confirmada'", "<> 'a_confirmar'")),
    ("a confirmada de outra fonte impede", "d6", NA_OUTRA, NA_OUTRA.replace("o.fonte = v_fonte and ", "")),
    ("a excluída pode ser decidida", "d7", "     where l.id = p_id and l.excluido_em is null\n       for update;", "     where l.id = p_id\n       for update;"),
    ("ligação que não existe sai como mudança", "d7", SEM_LIGACAO, ""),
    ("decisão a_confirmar aceita", "d8", "p_decisao not in ('confirmada', 'recusada')", "p_decisao not in ('confirmada', 'recusada', 'a_confirmar')"),
    ("decisão nula passa", "d8", "if p_decisao is null or p_decisao not in", "if p_decisao not in"),
    ("situação lida nula passa", "d8", "if p_situacao_lida is null or p_situacao_lida not in", "if p_situacao_lida not in"),
    ("situação lida fora da lista passa", "d8", LIDA, ""),
    ("501 caracteres cabem", "d8", "if length(v_observacao) > 500 then", "if length(v_observacao) > 501 then"),
    ("500 caracteres não cabem", "d8", "if length(v_observacao) > 500 then", "if length(v_observacao) >= 500 then"),
    ("o limite conta o espaço em volta", "d8", "if length(v_observacao) > 500 then", "if length(p_observacao) > 500 then"),
    ("situação lida conferida depois da ligação", "d8", [(LIDA, ""), (SEM_LIGACAO, SEM_LIGACAO + LIDA)], None),
    ("situação igual conferida depois da ligação", "d8", [(IGUAL, ""), (SEM_LIGACAO, SEM_LIGACAO + IGUAL)], None),
    ("texto longo conferido depois da ligação", "d8", [(LONGO, ""), (SEM_LIGACAO, SEM_LIGACAO + LONGO)], None),
    ("a recusa repete o que foi digitado", "d8", "raise exception 'cockpit: decisão fora da lista' using errcode = '22023';",
     "raise exception 'cockpit: decisão fora da lista: %', p_decisao using errcode = '22023';"),
    # as travas
    ("espera a carga antes de olhar os valores", "x1", DECISAO, "  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));\n" + DECISAO),
    ("a espera pela trava sai crua", "x1", ESPERA, "  end;\n"),
    ("a espera pela trava sai como mudança", "x1", "tente de novo' using errcode = 'PT503';", "tente de novo' using errcode = 'PT409';"),
    ("lê a ligação antes de esperar a carga", "x3", TRAVA_DA_CARGA + LINHA + "       for update;\n", LINHA + ";\n" + TRAVA_DA_CARGA),
    ("linha presa conta como ligação que não existe", "x4", "       for update;\n", "       for update skip locked;\n"),
    ("a linha antes da trava da carga", "x5", TRAVA_DA_CARGA + LINHA + "       for update;\n", LINHA + "       for update;\n" + TRAVA_DA_CARGA),
    ("sem a trava da carga", "x5", TRAVA_DA_CARGA, ""),
    ("a espera pelo sinal sai crua", "x6", GRAVA + ESPERA, ESPERA + GRAVA),
    ("sem travar a linha", "x7", "       for update;\n", ";\n"),
    ("não confere quem pode depois das travas", "x8", DE_NOVO, DE_NOVO.replace(" and cockpit.pode_decidir_ligacao_de_vagas()", "")),
    ("depois das travas só olha se o login existe", "x8", DE_NOVO + SEM_PODER, DE_NOVO),
    ("quem deixou de poder na espera recebe erro cru", "x8", "select lower(u.email) into v_email", "select lower(u.email) into strict v_email"),
    ("o estado da ligação antes de conferir quem pode de novo", "x9", DE_NOVO + SEM_PODER + SEM_LIGACAO, SEM_LIGACAO + DE_NOVO + SEM_PODER),
    # a aplicação
    ("aplicar de novo passa calado", "t1",
     [(f"create table {LISTA} (", f"create table if not exists {LISTA} ("),
      ("create unique index s16_quem_decide_ligacao_email_key", "create unique index if not exists s16_quem_decide_ligacao_email_key"),
      (f"create trigger c_carimbo before update on {LISTA}", f"create or replace trigger c_carimbo before update on {LISTA}"),
      (f"create trigger b_exclusao before delete on {LISTA}", f"create or replace trigger b_exclusao before delete on {LISTA}"),
      *[(f"create function cockpit.{f}(", f"create or replace function cockpit.{f}(")
        for f in ("pode_decidir_ligacao_de_vagas", "ler_ligacoes_de_vagas", "decidir_ligacao_de_vagas")]], None),
    ("aplica sem a s16_1", "t2", "    raise exception 's16_3: aplique antes a s16_1_vaga_como_sinal';", "    null;"),
    ("aplica sem a saas.e_membro()", "t3", "    raise exception 's16_3: faltam o esquema cockpit ou a saas.e_membro()';", "    null;"),
    ("aplica com outro dono", "t4", "    raise exception 's16_3: aplique como o dono da s16_decide_ligacao, não como %', current_user;", "    null;"),
    ("aplica sem bypassrls", "t5", "    raise exception 's16_3: aplique com um papel que tenha bypassrls, não como %', current_user;", "    null;"),
    ("aplica com a trava da carga trocada", "t6", "    raise exception 's16_3: a trava da carga do S16 mudou; refazer esta migração sobre a trava nova';", "    null;"),
]


def mutar(nome, de, para):
    sql = SQL
    for a, b in de if para is None else [(de, para)]:
        assert sql.count(a) == 1, f"{nome}: o trecho aparece {sql.count(a)} vez(es): {a[:80]!r}"
        sql = sql.replace(a, b)
    return sql


def tudo(sql, b, k=None):
    """k nulo: tudo, 4 partes ao mesmo tempo. k = uma corrida, uma trava ou o n1: só esse. k = outro caso: só os de uma sessão."""
    partes = [(None, lambda: casos(sql, b))] if k in (None, *DE_UMA_SESSAO) else []
    partes += [(x, lambda x=x: corrida(x, sql, f"{b}_{x}")) for x in CORRIDAS if k in (None, x)]
    partes += [(t, lambda t=t: trava(t, sql, f"{b}_{t}") or "não rodou: o banco não respondeu") for t in TRAVAS if k in (None, t)]
    partes += [("n1", lambda: outro_dono(sql, f"{b}_n1"))] if k in (None, "n1") else []
    with ThreadPoolExecutor(4) as fila:
        saidas = list(fila.map(lambda p: p[1](), partes))
    r = {}
    for (chave, _), v in zip(partes, saidas):
        if chave is None:
            r.update(v)
        else:
            r[f"{chave} não rodou" if v.startswith("não rodou") else chave] = v
    return r


def main():
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:] == ["mutantes"] else []
    e.arvore = arvore
    try:
        e.subir()
        e.psql("create role outro_dono bypassrls; create role sem_bypass;", "postgres", checar=True)
        r = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"s16_3: {certos} de {len(CASOS)} casos ok")
        if certos != len(CASOS):
            return 1

        def um(x):
            i, (nome, caso, sql) = x
            return nome, caso, {k: v for k, v in tudo(sql, f"mut_{i}", caso).items() if v != "ok"}

        with ThreadPoolExecutor(4) as fila:
            saida = list(fila.map(um, enumerate(trocas)))
        for nome, caso, falhos in saida:
            if caso not in falhos:
                print(f"  MUTANTE VIVO no {caso}: {nome} ({falhos or 'nada falhou'})")
        mortos = sum(caso in falhos for _, caso, falhos in saida)
        if trocas:
            print(f"mutantes da s16_3: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        e.descer()


if __name__ == "__main__":
    sys.exit(main())
