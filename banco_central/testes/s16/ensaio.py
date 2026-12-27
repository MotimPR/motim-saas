"""Ensaio e mutantes do S16 (s16_1, MOT-575, e s16_2, MOT-581) num Postgres 17 descartável (Docker, --rm), sem tocar o Supabase.

Uso, da raiz do repositório:
  python -I banco_central/testes/s16/ensaio.py                    # os casos e a carga simultânea
  python -I banco_central/testes/s16/ensaio.py mutantes [i/n]     # e cada mutante, que tem de morrer no caso dito (i/n: a parte i de n)
Monta a cadeia inteira de migrações com o preparo do banco_central/testes/saas_chat/ensaio_1.py (só leitura dele), sem as
s16_*, e ensaia as duas, cada uma na sua transação, em cópias desse banco, 4 ao mesmo tempo no mesmo container.
Fora do 1_carga.sql, com duas conexões: s1, duas cargas do mesmo lote ao mesmo tempo dão um sinal só, e nenhuma falha; s2, a
ligação recusada durante a carga espera por ela e tira de vigor o sinal que ela gravou. s3, a rotina que vence os sinais espera a
carga; s5, com a carga primeiro, a rotina espera antes de tocar em qualquer sinal, e as duas não entram em impasse. s4, a porta do coletor, pelo papel dele: a sessão nova grava, e a que não é nova é recusada sem gravar nada. h1, h2 e
h4, a s16_2 para se uma das três funções que ela regrava mudou. h3, a s16_2 troca o corpo dessas três e a configuração das que
ela diz, e mais nada nas funções do S16: quem depende delas e o resultado das de apoio seguem iguais.
Um mutante só conta como morto se o caso dito rodou e falhou: banco que não subiu ou ensaio abortado aparece como vivo.
O trecho de um mutante é procurado na s16_2 e, se não estiver nela, na s16_1: a s16_carga vale como está na s16_2. O mutante
feito no texto antigo dela, na s16_1, faz a s16_2 parar na conferência do md5 e aparece como vivo.
MIGRACAO=<arquivo> troca a s16_2 ensaiada. ENSAIO_NOME=<container> usa um Postgres que já está no ar, com a cadeia aplicada.
Sai 0 só com tudo certo.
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

e.NOME = f"s16-ensaio-{os.getpid()}"


def migracao(nome):
    """O arquivo de uma migração do S16: em a_aplicar/ ou, depois de aplicada, em migracoes/ com a versão na frente do nome.
    Tem de haver exatamente um. Sem nenhum, ou com mais de um, o ensaio para aqui e diz qual faltou ou sobrou: a cadeia de
    base é montada pelo nome dos arquivos."""
    achados = sorted(f.relative_to(e.RAIZ).as_posix() for f in e.MIG.rglob("*.sql") if re.fullmatch(rf"(\d+_)?{re.escape(nome)}\.sql", f.name))
    if len(achados) != 1:
        sys.exit(f"PAROU: a migração {nome} tem de estar em exatamente um arquivo de banco_central/migracoes: "
                 + ("faltou" if not achados else "sobrou, há " + " e ".join(achados)))
    return e.RAIZ / achados[0]


ARQ_1, ARQ_2 = migracao("s16_1_vaga_como_sinal"), migracao("s16_2_acertos_antes_da_primeira_gravacao")
S1 = ARQ_1.read_text(encoding="utf-8")
S2 = pathlib.Path(os.environ.get("MIGRACAO") or ARQ_2).read_text(encoding="utf-8")


JUNTA = "\ncommit;\nbegin;\n"


def juntas(s1, s2):
    """As duas migrações como vão ser aplicadas, cada uma na sua transação: quem usa abre a primeira e fecha a última."""
    return s1 + JUNTA + s2


SQL = juntas(S1, S2)
MIGRACOES = "begin;\n" + SQL + "\ncommit;\n"
TESTE = (AQUI / "1_carga.sql").read_text(encoding="utf-8")
TODOS = "p.proname like 'caso\\_%'"
assert TESTE.count(TODOS) == 1
CASOS = [*re.findall(r"^create function pg_temp\.caso_(\w+)\(", TESTE, re.M), "s1", "s2", "s3", "s4", "s5", "h1", "h2", "h3", "h4"]


def arvore():
    """A pasta banco_central em tar, com LF, sem as s16_* e sem os casos do S01 (só o preparo da cadeia). As s16_* saem
    nas duas formas de nome: em a_aplicar/ e, depois de aplicadas, em migracoes/ com a versão na frente."""
    saida = io.BytesIO()
    with tarfile.open(fileobj=saida, mode="w") as t:
        for f in sorted((e.RAIZ / "banco_central").rglob("*")):
            rel = f.relative_to(e.RAIZ).as_posix()
            if not f.is_file() or re.search(r"migracoes/.*s16_\d+_", rel) or re.search(r"testes/s01/[1-9]\d*_", rel):
                continue
            dado = f.read_bytes().replace(b"\r\n", b"\n") if f.suffix in (".sql", ".sh") else f.read_bytes()
            info = tarfile.TarInfo(rel)
            info.size, info.mode = len(dado), 0o755
            t.addfile(info, io.BytesIO(dado))
    return saida.getvalue()


def papel_do_banco(sql, b):
    """O papel é do servidor inteiro, não do banco: cada banco usa o seu, para a criação dele ser ensaiada toda vez. O nome
    escrito dentro da s16_carga (a origem, na auditoria) fica como é: a s16_2 confere o md5 dela."""
    return re.sub(r"(?<!'app\.origem', ')s16_captura", f"s16_captura_{b}", sql)


def num_banco(b, sql, *extra):
    """Um psql só (cada docker exec custa caro): banco novo, copiado da cadeia, as migrações e o que vier depois."""
    todo = (f"drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;\n"
            f"\\c {b}\nbegin;\n{sql}\ncommit;\n" + "".join(extra) + f"\n\\c postgres\ndrop database {b} (force);\n")
    return e.psql(papel_do_banco(todo, b), "postgres", "-At")


def casos(sql, b, k=None):
    """Os casos do 1_carga.sql. Com k, só esse: cada caso é desfeito antes do seguinte, e um não depende do outro."""
    s = num_banco(b, sql, TESTE if k is None else TESTE.replace(TODOS, f"p.proname = 'caso_{k}'"))
    m = re.search(r"ENSAIO s16_1: (\{.*\})", s.stdout)
    return json.loads(m.group(1)) if m else {"abortou": (s.stderr or s.stdout)[-900:]}


CONTA = """insert into banco_central.empresas (chave, nome, icp) values ('nome:aurora', 'Aurora', 'sim');
insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, situacao, decidida_por, decidida_em)
select id, 'portal_solides', 'aurora', 'Aurora', 'confirmada', 'x', now() from banco_central.empresas where chave = 'nome:aurora';"""


def simultaneas(sql, b, k):
    """A segunda conexão começa com a transação da primeira ainda aberta, e a primeira só confirma quando a segunda está parada
    numa trava. s1: carga e, depois, outra carga do mesmo lote. s2: carga e, depois, a recusa da ligação. s3: a rotina que vence
    os sinais e, depois, a carga, com um sinal aprovado e já vencido: se a rotina não pegasse a trava da carga, a carga leria o
    sinal ainda aprovado, esperaria a linha dele e o reabriria como novo, sem olhar o rascunho. s5: o mesmo sinal, com a carga
    primeiro: ela já tem a trava e ainda não tocou nele quando a rotina chega. Se a rotina pegasse a linha do sinal antes da
    trava, cada uma esperaria pela outra."""
    lote = ("select banco_central.s16_carga(jsonb_build_object('formato', 's16-1', 'lido_em', (now() at time zone 'America/Sao_Paulo')::date, 'leituras', "
            "'[{\"fonte\": \"portal_solides\", \"situacao\": \"lida\"}]'::jsonb, 'vagas', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', "
            "'identificador', 'aurora', 'empresa', 'Aurora', 'numero', '1', 'titulo', 'Redator', 'pais', 'BR', 'grupo', 'conteudo', 'nivel', 4, "
            "'link', 'https://aurora.vagas.solides.com.br/vaga/1')))) - 'carga_id';")
    esperar = ("do $$ begin for i in 1..300 loop perform pg_stat_clear_snapshot(); exit when {}; perform pg_sleep(0.1); "
               "if i = 300 then raise exception 'a outra sessão não chegou'; end if; end loop; end $$;")
    aqui = "a.datname = current_database() and a.pid <> pg_backend_pid()"
    antes = f"""drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;
\\c {b}\nbegin;\n{sql}\ncommit;\n{CONTA}"""
    if k in ("s3", "s5"):   # a carga já passou uma vez; o sinal dela tem rascunho aprovado e venceu há 3 dias, sem a rotina ter passado
        antes += f"""
{lote}
set session_replication_role = replica;
insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto, status, revisado_por, revisado_em, conferido_por, conferido_em)
select id, 'email', 'Teste', 'Texto inventado para o ensaio.', 'aprovado', 'Pessoa Inventada', now(), 'Outra Inventada', now() from banco_central.sinais where codigo_sinal = 'S16';
update banco_central.sinais set situacao = 'aprovado', valido_ate = current_date - 3 where codigo_sinal = 'S16';
set session_replication_role = origin;"""
    r = e.psql(papel_do_banco(antes, b), "postgres", "-At")
    if r.returncode != 0:
        return "não rodou: " + r.stderr[-300:]
    vazio = ("select banco_central.s16_carga(jsonb_build_object('formato', 's16-1', 'lido_em', (now() at time zone 'America/Sao_Paulo')::date, 'leituras', "
             "'[{\"fonte\": \"portal_solides\", \"situacao\": \"falhou\"}]'::jsonb, 'vagas', '[]'::jsonb)) - 'carga_id';")
    um = ("begin;\n" + {"s3": "select banco_central.sinais_expira();", "s5": vazio}.get(k, lote) + "\n"
          + esperar.format(f"exists (select 1 from pg_stat_activity a where {aqui} and a.wait_event_type = 'Lock')") + ("\n" + lote if k == "s5" else "") + "\ncommit;")
    dois = esperar.format(f"exists (select 1 from pg_stat_activity a where {aqui} and a.state <> 'idle' and a.wait_event = 'PgSleep')") + "\n" + (
        lote if k in ("s1", "s3") else "select banco_central.sinais_expira();" if k == "s5" else "select banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes), 'recusada', 'x');")
    with ThreadPoolExecutor(2) as fila:
        s = list(fila.map(lambda q: e.psql(q, b, "-At"), (um, dois)))
    n = e.psql(f"select count(*) || ' ' || max(situacao) from banco_central.sinais where codigo_sinal = 'S16'; \\c postgres\ndrop database {b} (force);", b, "-At").stdout.split("\n")[0]
    if k == "s3":
        certo = '"conhecida": 1' in s[1].stdout and n == "1 aprovado"
    elif k == "s5":   # a carga reconhece a vaga e renova a validade; a rotina, depois dela, não acha nada vencido
        certo = '"conhecida": 1' in s[0].stdout and s[1].stdout.strip().split("\n")[-1] == "0" and n == "1 aprovado"
    else:
        certo = '"nova": 1' in s[0].stdout and ('"conhecida": 1' in s[1].stdout and n == "1 novo" if k == "s1" else n == "1 expirado")
    certo = certo and [x.returncode for x in s] == [0, 0]
    return "ok" if certo else "FALHOU: " + " | ".join((x.stderr or x.stdout)[-200:] for x in s) + f" sinais={n}"


def porta(sql, b):
    """s4: a porta do coletor, chamada pelo papel dele, como o coletor vai chamar. Numa sessão nova a carga grava, e grava de
    novo na mesma sessão (a segunda reconhece a vaga). Na sessão que não é nova a porta recusa, com outra vaga no lote, e nada é gravado: as tabelas ficam como a sessão nova as deixou."""
    def lote(numero):
        return ("select s16_coletor.carga(jsonb_build_object('formato', 's16-1', 'lido_em', (now() at time zone 'America/Sao_Paulo')::date, 'leituras', "
                "'[{\"fonte\": \"portal_solides\", \"situacao\": \"lida\"}]'::jsonb, 'vagas', jsonb_build_array(jsonb_build_object('fonte', 'portal_solides', "
                f"'identificador', 'aurora', 'empresa', 'Aurora', 'numero', '{numero}', 'titulo', 'Redator', 'pais', 'BR', 'grupo', 'conteudo', 'nivel', 4, "
                f"'link', 'https://aurora.vagas.solides.com.br/vaga/{numero}')))) - 'carga_id';\n")
    foto = ("select 'FOTO ' || md5(jsonb_build_object('s', (select jsonb_agg(to_jsonb(s) order by id) from banco_central.sinais s), "
            "'e', (select jsonb_agg(to_jsonb(x) order by id) from banco_central.sinal_evidencias x), 't', (select jsonb_agg(to_jsonb(t) order by id) from banco_central.s16_leituras t), "
            "'l', (select jsonb_agg(to_jsonb(l) order by id) from banco_central.s16_ligacoes l), 'c', (select count(*) from banco_central.cargas), "
            "'a', (select count(*) from banco_central.auditoria))::text) || ' ' || (select count(*) from banco_central.sinais where codigo_sinal = 'S16');\n")
    r = e.psql(papel_do_banco(f"drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;\n"
                              f"\\c {b}\nbegin;\n{sql}\ncommit;\n{CONTA}", b), "postgres", "-At")
    if r.returncode != 0:
        return "não rodou: " + r.stderr[-300:]
    nova = e.psql(papel_do_banco("select 'TEMP ' || pg_my_temp_schema()::int;\nset role s16_captura;\n" + lote(1) + lote(1) + "reset role;\n" + foto, b), b, "-At")
    usada = e.psql(papel_do_banco("set role s16_captura;\ncreate temp table s16_qualquer (x int);\n" + lote(2), b), b, "-At")
    depois = e.psql(foto + f"\\c postgres\ndrop database {b} (force);", b, "-At")
    fotos = [re.findall(r"^FOTO (\w+ \d+)$", x.stdout, re.M) for x in (nova, depois)]
    erros = []
    if nova.returncode != 0 or "TEMP 0" not in nova.stdout or not re.search(r'"nova": 1.*\n.*"conhecida": 1', nova.stdout):
        erros.append("a sessão nova não gravou as duas vezes: " + (nova.stderr or nova.stdout)[-200:])
    if usada.returncode == 0 or "s16_coletor: a sessão do coletor precisa ser nova" not in usada.stderr:
        erros.append("a sessão que não é nova não foi recusada: " + (usada.stderr or usada.stdout)[-200:])
    if not (fotos[0] and fotos[0] == fotos[1] and fotos[0][0].endswith(" 1")):
        erros.append(f"as tabelas depois da sessão recusada não são as de antes: {fotos}")
    return "ok" if not erros else "FALHOU: " + " | ".join(erros)[:500]


def guarda(sql, b, k):
    """A s16_2 regrava três funções inteiras. Se uma delas mudou depois da s16_1 (outra migração, um conserto à mão), a s16_2
    tem de parar, e não desfazer a mudança. h1: a s16_carga mudou. h2: a sinais_expira mudou. h4: a s16_coletor.carga mudou."""
    s1, s2 = sql.split(JUNTA, 1)
    if k == "h1":
        de = "raise exception 's16_carga: formato desconhecido';"
        assert s1.count(de) == 1
        s1, f = s1.replace(de, "raise exception 's16_carga: formato que não conheço';"), "banco_central.s16_carga(jsonb)"
    elif k == "h2":
        s1 += "\ncreate or replace function banco_central.sinais_expira() returns integer language sql set search_path = '' as $$ select 0 $$;\n"
        f = "banco_central.sinais_expira()"
    else:
        s1 += ("\ncreate or replace function s16_coletor.carga(p jsonb) returns jsonb language sql security definer set search_path = '' as "
               "$$ select banco_central.s16_carga(p) - 'nada' $$;\n")
        f = "s16_coletor.carga(jsonb)"
    s = num_banco(b, juntas(s1, s2), "select 'APLICOU';\n")
    e.psql(f"drop database if exists {b} (force);", "postgres")  # o psql parou no erro, antes de apagar o banco
    parou = f"s16_2: a função {f} não é a que esta migração conhece" in s.stderr and "APLICOU" not in s.stdout
    return "ok" if parou else "FALHOU: a s16_2 foi aplicada sobre outra versão da função: " + (s.stderr or s.stdout)[-300:]


DO_S16 = ("p.pronamespace = 's16_coletor'::regnamespace or (p.pronamespace = 'banco_central'::regnamespace "
          "and (p.proname like 's16\\_%' or p.proname = 'sinais_expira'))")
REGRAVADAS = ("banco_central.s16_carga(jsonb)", "banco_central.sinais_expira()", "s16_coletor.carga(jsonb)")
APOIO = ("banco_central.s16_identificador_valido(text,text)", "banco_central.s16_link_valido(text,text,text,text)", "banco_central.s16_palavras(text)",
         "banco_central.s16_compara(jsonb)", "banco_central.s16_leitura_dos_enderecos(jsonb,text[])")
CAMINHO = ("s16_coletor.carga(jsonb)", "banco_central.sinais_expira()", *APOIO)
DAS_NOVAS = ["search_path=pg_catalog, pg_temp"]
OUTRO_RESTO = {"s16_coletor.carga(jsonb)": {"prolang"}}  # a porta passa de sql a plpgsql
ATRIBUTOS = ("select '{} ' || jsonb_object_agg(p.oid::regprocedure::text, jsonb_build_object('opcoes', p.proconfig, 'corpo', md5(p.prosrc), "
             "'resto', to_jsonb(p) - 'prosrc' - 'proconfig', 'dependentes', (select jsonb_agg(x.t order by x.t) from (select pg_describe_object(d.classid, d.objid, d.objsubid) || ' ' || "
             "coalesce((select pg_get_constraintdef(c.oid) || ' validada=' || c.convalidated from pg_constraint c where d.classid = 'pg_constraint'::regclass and c.oid = d.objid), '') t "
             "from pg_depend d where d.refclassid = 'pg_proc'::regclass and d.refobjid = p.oid and d.deptype <> 'e') x)))::text "
             "from pg_proc p where " + DO_S16 + ";\n")
# O que as cinco funções de apoio devolvem, com a conta de CONTA guardada: endereços e links bons e ruins, nomes com acento,
# parênteses e palavras que não distinguem, vagas que apontam por endereço, por nome e para ninguém, e leituras de todo tipo.
RESULTADOS = """select 'ROTULO ' || jsonb_build_object(
  'identificador', (select jsonb_agg(banco_central.s16_identificador_valido(f, i) order by o) from (values
     (1, 'portal_solides', 'aurora'), (2, 'portal_solides', 'Aurora'), (3, 'portal_solides', '-aurora'), (4, 'portal_solides', null),
     (5, 'portal_site_empresa', 'aurora.com.br'), (6, 'portal_site_empresa', 'www.linkedin.com'), (7, 'portal_site_empresa', 'aurora'),
     (8, 'outra_fonte', 'aurora'), (9, null, 'aurora')) v(o, f, i)),
  'link', (select jsonb_agg(banco_central.s16_link_valido(f, i, n, l) order by o) from (values
     (1, 'portal_solides', 'aurora', '1', 'https://aurora.vagas.solides.com.br/vaga/1'), (2, 'portal_solides', 'aurora', '2', 'https://aurora.vagas.solides.com.br/vaga/1'),
     (3, 'portal_solides', 'aurora', '1', 'https://outra.vagas.solides.com.br/vaga/1'), (4, 'portal_solides', 'aurora', null, 'https://aurora.vagas.solides.com.br/vaga/1'),
     (5, 'portal_site_empresa', 'aurora.com.br', null, 'https://www.aurora.com.br/vagas/redator'), (6, 'portal_site_empresa', 'aurora.com.br', null, 'https://www.aurora.com.br/vagas/redator?x=1'),
     (7, 'portal_site_empresa', 'aurora.com.br', null, 'https://www.outra.com.br/vagas/redator'), (8, 'portal_site_empresa', 'aurora.com.br', '1', 'https://www.aurora.com.br/vagas/1'),
     (9, 'outra_fonte', 'aurora', '1', 'https://aurora.vagas.solides.com.br/vaga/1'), (10, 'portal_solides', 'aurora', '1', null)) v(o, f, i, n, l)),
  'palavras', (select jsonb_agg(banco_central.s16_palavras(n) order by o) from (values
     (1, 'Aurora'), (2, 'Grupo Aurora do Brasil LTDA'), (3, 'Aurôra  Metais (Filial Sul)'), (4, 'Tecnologia Digital'), (5, ''), (6, null), (7, 'Açaí & Cia. 2000')) v(o, n)),
  'compara', (select jsonb_agg(to_jsonb(c) order by c.identificador) from banco_central.s16_compara(jsonb_build_array(
     jsonb_build_object('fonte', 'portal_solides', 'identificador', 'aurora', 'empresa', 'Outro Nome'),
     jsonb_build_object('fonte', 'portal_solides', 'identificador', 'outra', 'empresa', 'Aurora LTDA'),
     jsonb_build_object('fonte', 'portal_solides', 'identificador', 'ninguem', 'empresa', 'Zinco Qualquer'),
     jsonb_build_object('fonte', 'portal_site_empresa', 'identificador', 'aurora.com.br', 'empresa', 'Aurora'))) c),
  'leitura', (select jsonb_agg(jsonb_build_array(x.o, (select jsonb_agg(to_jsonb(l) - 'empresa_id' order by l.fonte, l.identificador)
                                                      from banco_central.s16_leitura_dos_enderecos(x.j, x.r) l)) order by x.o) from (values
     (1, '[{"fonte": "portal_solides", "situacao": "lida"}]'::jsonb, '{}'::text[]),
     (2, '[{"fonte": "portal_solides", "situacao": "recusou"}]', '{}'),
     (3, '[{"fonte": "portal_solides", "situacao": "lida", "identificador": "aurora"}, {"fonte": "portal_solides", "situacao": "falhou"}]', '{}'),
     (4, '[{"fonte": "portal_solides", "situacao": "lida"}]', '{portal_solides|aurora}'), (5, '[{"fonte": "portal_solides", "situacao": "lida"}]', '{portal_solides|}'),
     (6, '[{"fonte": "portal_solides", "situacao": "lida"}]', '{|}'), (7, '[{"fonte": "portal_site_empresa", "situacao": "lida"}]', '{}'), (8, '[]', '{}')) x(o, j, r)))::text;
"""


def so_o_dito(sql, b):
    """h3: a s16_2 troca o corpo das três funções de REGRAVADAS e a configuração das sete de CAMINHO, e mais nada nas
    funções do S16. Antes e depois dela: as mesmas funções, com o mesmo oid (nenhuma apagada e criada de novo), dono,
    permissões, security definer, volatilidade e o resto do que o pg_proc guarda (só a porta muda de linguagem); o mesmo corpo
    nas que ela não regrava; as mesmas opções nas que não estão em CAMINHO; e os mesmos dependentes (a restrição da
    s16_ligacoes segue igual e validada). Nas de CAMINHO, a configuração é igual à das funções mais novas.
    E as cinco de APOIO devolvem o mesmo, com uma conta guardada, para as entradas de RESULTADOS."""
    s1, s2 = sql.split(JUNTA, 1)
    s = num_banco(b, s1 + "\ncommit;\n" + CONTA + "\n" + ATRIBUTOS.format("ANTES") + RESULTADOS.replace("ROTULO", "R_ANTES") + "begin;\n" + s2,
                  ATRIBUTOS.format("DEPOIS") + RESULTADOS.replace("ROTULO", "R_DEPOIS"))
    antes, depois, r_antes, r_depois = (re.search(rf"^{x} (.+)$", s.stdout, re.M) for x in ("ANTES", "DEPOIS", "R_ANTES", "R_DEPOIS"))
    if not (antes and depois and r_antes and r_depois):
        return "FALHOU: não deu para comparar: " + (s.stderr or s.stdout)[-300:]
    a, d = json.loads(antes.group(1)), json.loads(depois.group(1))
    erros = [f"{f}: não existe {'depois' if f in a else 'antes'}" for f in sorted(set(a) ^ set(d))]
    erros += [f"{f}: não é função do S16" for f in sorted({*CAMINHO, *REGRAVADAS} - set(a))]
    for f in sorted(set(a) & set(d)):
        erros += [f"{f}: {k} {a[f]['resto'].get(k)} -> {d[f]['resto'].get(k)}" for k in sorted({*a[f]["resto"], *d[f]["resto"]})
                  if a[f]["resto"].get(k) != d[f]["resto"].get(k) and k not in OUTRO_RESTO.get(f, ())]
        if f not in REGRAVADAS and a[f]["corpo"] != d[f]["corpo"]:
            erros.append(f"{f}: o corpo mudou")
        if d[f]["opcoes"] != (DAS_NOVAS if f in CAMINHO else a[f]["opcoes"]):
            erros.append(f"{f}: opções {a[f]['opcoes']} -> {d[f]['opcoes']}")
        if a[f]["dependentes"] != d[f]["dependentes"]:
            erros.append(f"{f}: dependentes {a[f]['dependentes']} -> {d[f]['dependentes']}")
    if not any(a[f]["dependentes"] for f in APOIO if f in a):
        erros.append("nenhuma função de apoio tem dependente: a conferência dos dependentes não olhou nada")
    ra, rd = json.loads(r_antes.group(1)), json.loads(r_depois.group(1))
    erros += [f"o resultado de {k} mudou: {json.dumps(ra[k], ensure_ascii=False)[:120]} -> {json.dumps(rd.get(k), ensure_ascii=False)[:120]}" for k in ra if ra[k] != rd.get(k)]
    vazios = [k for k, v in ra.items() if not v or len({json.dumps(x[1] if k == "leitura" else x) for x in v}) < 2]
    if vazios:
        erros.append(f"as entradas de {vazios} não distinguem nada: todas deram o mesmo")
    return "ok" if not erros else "FALHOU: a s16_2 mudou mais que o dito: " + "; ".join(erros)[:500]


# (nome, caso em que tem de morrer, trecho, o que entra no lugar)
CONTATO_TITULO = "regexp_replace(r.titulo, c_anos, '', 'g') ~* c_contato"
CONTATO_CIDADE = "coalesce(r.cidade, '') ~* (c_contato || '|[0-9]')"
CONTATO = CONTATO_TITULO + " or " + CONTATO_CIDADE
LIDA = "coalesce(x.situacao, 'falhou') = 'lida' and not array"
ABERTOS = "v_recusadas) i where not i.inteira)"
FIM = "       and not exists (select 1 from sinal_evidencias e join abertos a on a.empresa_id = g.empresa_id and a.fonte = e.fonte\n"
DO_ENDERECO = "                         and s16_link_valido(e.fonte, a.identificador, case when e.fonte = 'portal_solides' then regexp_replace(e.url, '^.*/', '') end, e.url)\n"
NO_AR = "where v_no_ar ? (y.empresa_id || '|' || x.url) and x.excluido_em is null\n"
NO_LOTE = "where e.sinal_id = g.id and (e.excluido_em is null or not v_no_ar ? (g.empresa_id || '|' || e.url))"
MUDOU = "\n     and (e.url <> g.evidencia_url or e.origem ->> 'identificador' is distinct from g.detalhes ->> 'identificador');"
TROCA = " and g.situacao <> 'descartado'\n     and (g.detalhes ->> 'ultima_vez_vista')::date = v_lido" + MUDOU
SEM = "and g.excluido_em is null and g.situacao not in ('descartado', 'expirado') and g.valido_ate >= v_hoje\n"
DA_CONTA = "on l.empresa_id = p.empresa_id and l.fonte = x.fonte and l.situacao = 'confirmada' and l.excluido_em is null\n"
NUMERO = "case when e.fonte = 'portal_solides' then regexp_replace(e.url, '^.*/', '') end"
DELA = "(g.chave_dedup = v_chave or e.data_lida is not null) desc, g.excluido_em is null desc,\n"
BARRADO = "(e.prova_excluida is true or g.situacao = 'descartado' or (v_lido < (g.detalhes ->> 'encerrada_em')::date) is true),"
PULA = "\n              "
PESSOA = "case when g.situacao = 'enviado' then 0 when g.situacao = 'acompanhar' or g.detalhes ? 'acompanhava' then 3 end"
TEXTO = """(select min(case when u.status = 'aprovado' and u.conferido_em is not null then 1 when u.status = 'aprovado' then 2 else 3 end)
                       from (select distinct on (w.canal) w.status, w.conferido_em from sinal_rascunhos w
                              where w.sinal_id = g.id and w.excluido_em is null order by w.canal, w.versao desc) u)"""
GRAU = "least(" + PESSOA + ",\n                    " + TEXTO + "),"
ORDEM = BARRADO + PULA + GRAU + PULA + "(g.situacao = 'expirado' or g.valido_ate < v_hoje), g.id"
FORA = "jsonb_build_object('encerrada_em', v_lido)\n   where g.id = any (v_fim) and g.excluido_em is null and g.situacao <> 'descartado' and not g.detalhes ? 'encerrada_em';"
TRAVA_DA_ROTINA = "  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('s16_carga', 0));\n"
DEPOIS_DA_TRAVA = S2.partition(TRAVA_DA_ROTINA)[2].partition("  return n;\n")[0]   # o update da rotina e a contagem dele
EXPIRA = "set detalhes = case when situacao = 'acompanhar' and jsonb_typeof(detalhes) = 'object' then"
GUARDA = "(values ('banco_central.s16_carga(jsonb)', '"
ENTRA = "    update sinais g set fonte = o.fonte, evidencia_url = o.url, evidencia_trecho = o.trecho,\n"
SEGURA = "(v_motivo = 'fora_do_brasil' and r.pais ~ '^[A-Z]{2}$' and r.pais <> 'BR') is not true"
TRAVA = "  perform pg_advisory_xact_lock(hashtextextended('s16_carga', 0));"
CONFIRMADA = "l.fonte = r.fonte and l.identificador = r.identificador and l.situacao = 'confirmada' and l.excluido_em is null"
ROTINA = "language plpgsql set search_path = pg_catalog, pg_temp as $$\ndeclare n integer;"
PORTA = "language plpgsql security definer set search_path = pg_catalog, pg_temp as $$\nbegin\n  if pg_catalog.pg_my_temp_schema() <> 0 then\n"
APOIO_1 = "alter function banco_central.s16_palavras(text) set search_path = pg_catalog, pg_temp;"
TITULO = "s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave"
M = [
    ("sem o revoke das tabelas", "g1", "revoke all on banco_central.s16_ligacoes, banco_central.s16_leituras from public, anon, authenticated, service_role;", ""),
    ("sem o revoke das funções", "g1", "  banco_central.s16_carga(jsonb) from public, anon, authenticated, service_role;", "  banco_central.s16_carga(jsonb) from anon;"),
    ("sem o revoke da carga do coletor", "g1", "revoke all on function s16_coletor.carga(jsonb) from public, anon, authenticated, service_role;", ""),
    ("RLS sem force", "g1", "alter table banco_central.s16_leituras force row level security;", ""),
    ("papel com login", "g2", "create role s16_captura nologin;", "create role s16_captura login;"),
    ("papel usa o banco_central", "g2", "grant usage on schema s16_coletor to s16_captura;", "grant usage on schema s16_coletor, banco_central to s16_captura;"),
    ("carga do coletor sem definer", "s4", PORTA, PORTA.replace("security definer ", "")),
    # a porta do coletor só aceita sessão nova
    ("a porta aceita a sessão que não é nova", "s4", PORTA, PORTA.replace("<> 0 then", "is null then")),
    ("a porta aceita a sessão do ensaio, que não é nova", "g2", PORTA, PORTA.replace("<> 0 then", "is null then")),
    ("a porta recusa a sessão nova", "s4", PORTA, PORTA.replace("<> 0 then", "= 0 then")),
    ("a porta recusa com outro código", "g2", "raise exception 's16_coletor: a sessão do coletor precisa ser nova' using errcode = '42501';", "raise exception 's16_coletor: a sessão do coletor precisa ser nova';"),
    ("a porta não chama a carga", "s4", "  return banco_central.s16_carga(p);\nend;", "  return '{}'::jsonb;\nend;"),
    ("genéricas contam", "c1", "  where x.w <> '' and x.w <> all (", "  where x.w <> '' or x.w = any ("),
    ("o que está entre parênteses conta", "c1", r"regexp_replace(coalesce(p_nome, ''), '\([^)]*\)', ' ', 'g')", "coalesce(p_nome, '')"),
    ("entre parênteses na fonte não conta", "c1", "translate(n.nome, '()', '  ')", "n.nome"),
    ("sem comparar o domínio", "c1", "when length(c.dominio) >= 5 and f.endereco = c.dominio then 'endereco'", "when false then 'endereco'"),
    ("compara com toda empresa", "c1", "from banco_central.v_pool_icp po cross join lateral (select banco_central.s16_palavras(po.nome) p) x),", "from (select z.id empresa_id, z.nome, z.dominio from banco_central.empresas z) po cross join lateral (select banco_central.s16_palavras(po.nome) p) x),"),
    ("uma palavra em qualquer lugar do nome", "c1", "c.junto = any (f.palavras[1:2])", "c.junto = any (f.palavras)"),
    ("parte das palavras basta", "c1", "f.palavras @> c.palavras", "f.palavras && c.palavras"),
    ("recusada volta a ser sugerida", "c2", "and r.identificador = n.identificador and r.situacao = 'recusada' and r.excluido_em is null)", "and false)"),
    ("situação errada ao nascer", "n1", "0, v_ate, 'novo', v_chave, v_carga)", "0, v_ate, 'registrado', v_chave, v_carga)"),
    ("chave sem a fonte", "n1", "v_empresa || '|' || r.fonte || '|' || coalesce", "v_empresa || '|' || coalesce"),
    ("chave sem o endereço", "u1", "coalesce(r.identificador || '|' || r.numero, r.link)", "coalesce(r.numero, r.link)"),
    ("a mesma cidade em outra UF é a mesma", "u1", "and (g.detalhes ->> 'uf' <> r.uf) is not true ", ""),
    ("sem UF conta como outra cidade", "u1", "(g.detalhes ->> 'uf' <> r.uf) is not true", "g.detalhes ->> 'uf' is not distinct from r.uf"),
    ("sem o trecho da cidade", "n1", "coalesce(' (' || nullif(concat_ws('/', r.cidade, r.uf), '') || ')', '')", "''"),
    ("ligação a confirmar já vira sinal", "n2", CONFIRMADA, CONFIRMADA.replace("= 'confirmada'", "<> 'recusada'")),
    ("a carga confirma sozinha", "n2", "insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id)\n  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga",
     "insert into s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo, carga_id, situacao, decidida_por, decidida_em)\n  select c.empresa_id, c.fonte, c.identificador, c.nome_na_fonte, c.motivo, v_carga, 'confirmada', 'robô', now()"),
    ("ligação duplicada a cada carga", "n2", "     and not exists (select 1 from s16_ligacoes l where l.empresa_id = c.empresa_id and l.fonte = c.fonte\n                       and l.identificador = c.identificador);", ";"),
    ("recusada vira sinal", "n3", CONFIRMADA, CONFIRMADA.replace("= 'confirmada'", "<> 'a_confirmar'")),
    ("conta fora do pool ganha sinal", "n4", "if not exists (select 1 from v_pool_icp po where po.empresa_id = v_empresa) then", "if false then"),
    ("atualiza sem precisar", "r1", "         and (g.valido_ate < v_ate or (v_ate >= v_hoje", "         and (true or g.valido_ate < v_ate or (v_ate >= v_hoje"),
    ("regrava a leitura igual", "r1", "       and (t.situacao, t.vagas, t.lida_em) is distinct from (a.situacao, a.vagas, v_lido))", ")"),
    ("regrava os pontos iguais", "r1", "where a.id = g.id and g.pontos is distinct from a.pontos;", "where a.id = g.id;"),
    ("republicada vira outro sinal", "r2", TITULO, "false"),
    ("sem a cidade na repetição", "r2", " and s10_nome_chave(g.detalhes ->> 'cidade') = r.cidade_chave", ""),
    ("repetição sem prazo", "r2", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90", "true"),
    ("repetição em até 91 dias", "r2", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 90", "abs(g.data - coalesce(r.publicada::date, v_lido)) <= 91"),
    ("título comparado como está", "r2", "s10_nome_chave(g.detalhes ->> 'titulo') = r.titulo_chave", "g.detalhes ->> 'titulo' = r.titulo"),
    ("republicada sem evidência", "r2", "     where not exists (select 1 from sinal_evidencias x where", "     where s.id is null and not exists (select 1 from sinal_evidencias x where"),
    ("a outra fonte não é anotada", "r3", "else g.fontes_extra || r.fonte end", "else g.fontes_extra end"),
    ("sem número, chave vazia", "r3", "coalesce(r.identificador || '|' || r.numero, r.link);", "coalesce(r.identificador || '|' || r.numero, '');"),
    ("a evidência não reconhece a vaga", "r4", "or e.data_lida is not null\n            or", "\n            or"),
    ("sem data conta como publicada hoje", "d1", "coalesce(r.publicada::date, s.data_lida, v_lido)", "coalesce(r.publicada::date, v_lido)"),
    ("sem data entra como certa", "d1", "case when r.publicada is null then 'inferido' else 'dito' end", "'dito'"),
    ("prazo de 91 dias", "d2", "not between 0 and 90 then", "not between 0 and 91 then"),
    ("prazo de 89 dias", "d2", "not between 0 and 90 then", "not between 0 and 89 then"),
    ("publicada no futuro entra", "d2", "not between 0 and 90 then", "> 90 then"),
    ("conta a vaga fora do prazo", "d2", "    if v_lido - v_base not between", "    v_vistas := v_vistas || (r.fonte || '|' || v_empresa);\n    if v_lido - v_base not between"),
    ("validade de 16 dias", "n1", "least(v_lido + 17, v_base + 90)", "least(v_lido + 16, v_base + 90)"),
    ("validade passa dos 90 dias", "d3", "least(v_lido + 17, v_base + 90)", "v_lido + 17"),
    ("leitura antiga encurta a última vez", "d3", "greatest((g.detalhes ->> 'ultima_vez_vista')::date, v_lido))\n       where g.id = v_id\n", "v_lido)\n       where g.id = v_id and v_lido <> (g.detalhes ->> 'ultima_vez_vista')::date or g.id = v_id\n"),
    ("país não é lido", "b1", "r.pais is distinct from 'BR' or ", ""),
    ("sem país conta como Brasil", "b1", "r.pais is distinct from 'BR'", "r.pais <> 'BR'"),
    ("UF não é lida", "b1", " or r.uf <> all (c_ufs)", ""),
    ("qualquer link serve de prova", "l1", "when not s16_link_valido(r.fonte, r.identificador, r.numero, r.link) then", "when r.link is null then"),
    ("outro endereço dentro do caminho", "l1", r"      and substr(p_link, 9) !~* '//|:|%3a|%2f%2f|linkedin(\.|%2e)|lnkd(\.|%2e)'" + "\n", ""),
    ("perfil no caminho, sem https", "l1", r"|linkedin(\.|%2e)|lnkd(\.|%2e)'", "'"),
    ("endereço codificado no caminho", "l1", r"|%3a|%2f%2f|", "|"),
    ("rede social vale como site", "l1", "      and p_identificador !~ '(^|", "      and p_identificador !~ 'nunca(^|"),
    ("link do site sem âncora no começo", "l1", "p_link ~ ('^https://([a-z0-9-]+", "p_link ~ ('([a-z0-9-]+"),
    ("link da Sólides só pelo começo do endereço", "l2", "p_link = 'https://' || p_identificador || '.vagas.solides.com.br/vaga/' || p_numero", "starts_with(p_link, 'https://' || p_identificador || '.vagas.solides.com.br/vaga/')"),
    ("link de outra empresa", "l2", "p_link = 'https://' || p_identificador || '.vagas.solides.com.br/vaga/' || p_numero", "p_link ~ ('^https://[a-z0-9-]+\\.vagas\\.solides\\.com\\.br/vaga/' || p_numero || '$')"),
    ("contato no título passa", "l2", CONTATO, CONTATO_CIDADE),
    ("contato na cidade passa", "l2", CONTATO, CONTATO_TITULO),
    ("cidade sem o filtro de e-mail e link", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~ '[0-9]'"),
    ("cidade sem o filtro de número", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~* c_contato"),
    ("cidade só com o filtro antigo", "l2", CONTATO_CIDADE, "coalesce(r.cidade, '') ~ '[0-9@]'"),
    ("link sem www e sem https no título passa", "l2", r"|[a-z0-9-]\.(com|br|net|org|io|ly|me|in|ee|app|link|site)/", ""),
    (".NET/ conta como link", "l2", r"|[a-z0-9-]\.(com", r"|\.(com"),
    ("2026-2027 conta como telefone", "l2", CONTATO_TITULO, "r.titulo ~* c_contato"),
    ("telefone que parece ano passa, pelo começo", "l2", "'(?<![0-9)+-] ?)\\m20", "'\\m20"),
    ("telefone que parece ano passa, pelo fim", "l2", "\\M(?![ ().+-]{0,3}[0-9])'", "\\M'"),
    ("campo a mais fica guardado", "l2", "              r.link, v_trecho, jsonb_strip_nulls(jsonb_build_object(", "              r.link, v_trecho, coalesce((select jsonb_object_agg(k, w) from jsonb_each(v_vagas -> (r.o::int - 1)) z(k, w) where k in ('recrutador', 'email')), '{}') || jsonb_strip_nulls(jsonb_build_object("),
    ("nunca encerra", "e1", "     where g.codigo_sinal = 'S16' and not g.detalhes ? 'encerrada_em'\n", "     where false\n"),
    ("encerra e deixa a validade", "e1", "set valido_ate = p_dia - 1, detalhes", "set detalhes"),
    ("fonte recusada encerra", "e2", LIDA, "x.situacao is not null and not array"),
    ("endereço fora do lote encerra", "e2", LIDA, LIDA.replace("falhou", "lida")),
    ("encerra sem olhar a leitura", "e2", FIM, FIM.replace("a.empresa_id = g.empresa_id", "false")),
    ("a prova excluída não segura o sinal", "e6", NO_LOTE, "where e.sinal_id = g.id and e.excluido_em is null"),
    ("leitura de outra empresa vale", "e2", "and coalesce(e ->> 'identificador', l.identificador) = l.identificador", ""),
    ("uma fonte lida basta", "e3", ABERTOS, "v_recusadas) i where not i.inteira and i.fonte = 'portal_solides')"),
    ("a leitura da fonte vence a da lista", "e3", "order by e ->> 'identificador' nulls last limit 1", "order by e ->> 'identificador' nulls first limit 1"),
    ("a vaga que volta não reabre", "e4", "when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end", "else g.situacao end"),
    ("quem volta perde o acompanhar", "e7", "when g.detalhes ? 'acompanhava' then 'acompanhar' else 'novo' end", "else 'novo' end"),
    ("quem volta perde o rascunho aprovado", "e7", "      if s.situacao = 'expirado' then perform sinal_situacao_recalcula(v_id); end if;", ""),
    ("a marca do acompanhar fica", "e7", "'{encerrada_em,acompanhava}'", "'{encerrada_em}'"),
    ("lote antigo reabre", "e4", "elsif v_lido < (s.detalhes ->> 'encerrada_em')::date then", "elsif false then"),
    ("enviado vira expirado", "e5", "case when situacao = 'enviado' then situacao else 'expirado' end", "'expirado'"),
    ("descartado volta", "e5", "elsif s.situacao = 'descartado' then", "elsif false then"),
    ("excluído volta", "e5", "     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16'\n", "     where g.empresa_id = v_empresa and g.codigo_sinal = 'S16' and g.excluido_em is null\n"),
    ("15 em todas", "p1", "= 1 then 15 else 0 end pontos", ">= 1 then 15 else 0 end pontos"),
    ("15 na mais nova", "p1", "order by coalesce((x.detalhes ->> 'nivel')::int, 0) desc, x.data desc", "order by x.data desc"),
    ("empate pela mais antiga", "p1", "x.data desc, x.id) = 1", "x.data, x.id) = 1"),
    ("um 15 para o pool inteiro", "p1", "row_number() over (partition by x.empresa_id", "row_number() over (partition by true"),
    ("encerrada segura os 15", "p1", "and x.excluido_em is null and x.situacao not in ('descartado', 'expirado')\n             and x.valido_ate >= v_hoje) a", "and x.excluido_em is null) a"),
    ("falha vira zero vaga", "t1", "bool_and(i.inteira) inteira", "true inteira"),
    ("quem recusou conta como falha", "t1", " when l.recusou then 'site_recusou'", ""),
    ("não achada conta como não tem vaga", "t1", "    when 'lista_zero_vaga' then 'nao_tem_vaga'", "    when 'lista_zero_vaga' then 'nao_tem_vaga' when 'pagina_nao_achada' then 'nao_tem_vaga'"),
    ("lote antigo escreve por cima", "t1", " and t.lida_em <= v_lido\n", "\n"),
    ("a última lista some na falha", "t1", "case when a.vagas is not null then v_lido else t.ultima_lista_em end", "case when a.vagas is not null then v_lido end"),
    ("chave única com a conta trava a junção", "j1", "create index s16_leituras_empresa_idx on", "create unique index s16_leituras_empresa_idx on"),
    ("leitura dobrada depois da junção", "j1", "  delete from s16_leituras a using s16_leituras b\n", "  delete from s16_leituras a using (select * from s16_leituras where false) b\n"),
    ("decide sem quem", "k1", "  if coalesce(btrim(p_por), '') = '' then raise exception 's16_decide_ligacao: falta quem decidiu'; end if;\n", ""),
    ("sem a chave do endereço confirmado", "k1", "create unique index s16_ligacoes_confirmada_key", "create index s16_ligacoes_confirmada_key"),
    ("sem conferir o outro dono", "k1", "if p_decisao = 'confirmada' and exists (", "if false and exists ("),
    ("decisão sem carimbo de quem", "k1", "else coalesce(btrim(decidida_por), '') <> '' and decidida_em is not null end)", "else true end)"),
    ("recusar deixa o sinal vivo", "k1", "  if l.situacao = 'confirmada' then  --", "  if false then  --"),
    ("ligação sem auditoria", "k1", "select banco_central.ligar_auditoria('s16_ligacoes');", ""),
    ("aceita leitura do futuro", "x1", "not between v_hoje - 10 and v_hoje then", "< v_hoje - 10 then"),
    ("aceita leitura antiga", "x1", "not between v_hoje - 10 and v_hoje then", "> v_hoje then"),
    ("fonte vazia encerra tudo", "x1", "where e ->> 'situacao' = 'lida' and e ->> 'identificador' is null\n               and not exists", "where false and not exists"),
    ("aceita a Gupy", "x1", "(e ->> 'fonte' in ('portal_solides', 'portal_site_empresa')\n", "(e ->> 'fonte' in ('portal_solides', 'portal_site_empresa', 'portal_gupy')\n"),
    ("aceita leitura repetida", "x1", "     or (select count(*) <> count(distinct (e ->> 'fonte', e ->> 'identificador')) from jsonb_array_elements(v_leituras) e) then", " then"),
    ("a mensagem repete o lote", "x1", "raise exception 's16_carga: formato desconhecido';", "raise exception 's16_carga: formato desconhecido %', p ->> 'formato';"),
    ("sem a trava da carga simultânea", "s1", TRAVA + "\n", "\n"),
    ("a decisão não espera a carga", "s2", TRAVA + "  --", "  --"),
    ("sem o revoke das sequências", "g1", "revoke all on sequence banco_central.s16_ligacoes_id_seq, banco_central.s16_leituras_id_seq from public, anon, authenticated, service_role;", ""),
    ("recusada pela validação encerra", "b2", SEGURA, "false"),
    ("vaga de outro país segura o sinal", "b2", SEGURA, "true"),
    ("qualquer fora do Brasil encerra", "b2", SEGURA, "v_motivo <> 'fora_do_brasil'"),
    ("país por extenso encerra", "b2", "r.pais ~ '^[A-Z]{2}$' and ", ""),
    ("UF torta encerra", "b2", " and r.pais <> 'BR') is not true", ") is not true"),
    ("publicada no futuro encerra", "b2", "      if v_base > v_lido then v_recusadas := v_recusadas || (r.fonte || '|' || r.identificador); end if;", ""),
    ("vaga velha segura o sinal", "r1", "      if v_base > v_lido then v_recusadas", "      if true then v_recusadas"),
    ("recusada segura a fonte toda", "b2", "then r.identificador else '' end);", "then '' else '' end);"),
    ("sem endereço legível, encerra", "b2", "array['|', l.fonte || '|', l.fonte || '|' || l.identificador]", "array['|', l.fonte || '|' || l.identificador]"),
    ("sem a fonte, encerra", "b2", "array['|', l.fonte || '|', ", "array[l.fonte || '|', "),
    ("recusada conta como não tem vaga", "b2", "bool_and(i.inteira) inteira", "bool_and(coalesce(i.situacao, 'falhou') = 'lida') inteira"),
    ("recusada conta zero vaga", "b2", "when v.n > 0 then v.n when l.inteira then 0 end::int vagas", "when true then coalesce(v.n, 0) end::int vagas"),
    ("data que não existe derruba o lote", "d4", "            and pg_input_is_valid(coalesce(r.publicada, '2000-01-01'), 'date')) is not true", "            ) is not true"),
    ("dia da leitura que não existe repete o texto", "d4", " or not pg_input_is_valid(p ->> 'lido_em', 'date') then", " then"),
    ("a tela fica com o link antigo", "v1", TROCA, TROCA.replace("e.url <> g.evidencia_url", "false")),
    ("o link vai e volta", "v1", "x.url = y.evidencia_url desc, ", ""),
    ("regrava o link igual", "r1", TROCA, TROCA.replace(MUDOU, ";")),
    ("lote antigo troca o link", "v1", TROCA, " and g.situacao <> 'descartado'" + MUDOU),
    ("entra a republicada mais velha", "v1", "desc, x.data_lida desc, x.id)\n", "desc, x.data_lida, x.id)\n"),
    ("a prova excluída vai para a tela", "v1", NO_AR, NO_AR.replace(" and x.excluido_em is null", "")),
    ("a fonte não acompanha o link", "v3", "set fonte = e.fonte, evidencia_url", "set evidencia_url"),
    ("o trecho não acompanha o link", "v1", "evidencia_url = e.url, evidencia_trecho = e.trecho,", "evidencia_url = e.url,"),
    ("o endereço não acompanha o link", "v2", "detalhes = (g.detalhes - 'numero') || e.origem", "detalhes = g.detalhes"),
    ("o número antigo fica", "v3", "(g.detalhes - 'numero') || e.origem", "g.detalhes || e.origem"),
    ("a fonte antiga some", "v3", "array_remove(g.fontes_extra || g.fonte, e.fonte)", "array_remove(g.fontes_extra, e.fonte)"),
    ("recusar tira o sinal de outra fonte", "k1", "              and s.fonte = l.fonte and s.detalhes", "              and s.detalhes"),
    ("recusar tira o sinal de outro endereço", "u1", " and s.detalhes ->> 'identificador' = l.identificador),", "),"),
    ("chave de outra conta derruba o lote", "j2", "      on conflict (chave_dedup) where excluido_em is null do nothing\n", ""),
    ("a vaga de outra conta conta como no ar", "v4", NO_AR, "where exists (select 1 from jsonb_object_keys(v_no_ar) k where k like '%|' || x.url) and x.excluido_em is null\n"),
    ("o endereço de outra conta segura o sinal", "v5", "a.empresa_id = g.empresa_id and a.fonte", "a.fonte"),
    ("a prova excluída fica na tela", "vb", "     and (e.url <> g.evidencia_url or e.origem", "     and (not v_no_ar ? (g.empresa_id || '|' || g.evidencia_url) or e.origem"),
    ("a troca de link mexe no descartado", "v7", TROCA, TROCA.replace(" and g.situacao <> 'descartado'", "")),
    ("a troca de link pula o enviado", "v7", TROCA, TROCA.replace("<> 'descartado'", "not in ('descartado', 'enviado')")),
    ("a troca de link pula o aprovado", "v7", TROCA, TROCA.replace("<> 'descartado'", "not in ('descartado', 'aprovado')")),
    ("a vaga da prova excluída segura e reabre", "v8", "elsif s.prova_excluida then", "elsif false then"),
    ("toda prova conta como excluída", "r1", "v.excluido_em is not null prova_excluida", "true prova_excluida"),
    ("a recusada de um endereço segura o outro", "e8", DO_ENDERECO, ""),
    ("a prova de um endereço recusado segura", "e8", ABERTOS, ABERTOS[:-1] + " union all select l.empresa_id, l.fonte, l.identificador from s16_ligacoes l where l.situacao = 'recusada')"),
    ("um endereço lido basta para dizer que não tem vaga", "e8", "bool_and(i.inteira) inteira", "bool_or(i.inteira) inteira"),
    ("um endereço que falhou não conta", "t1", "bool_and(i.inteira) inteira", "bool_and(i.inteira) filter (where i.situacao = 'lida') inteira"),
    ("a falha esconde a vaga vista", "t2", "case when v.n > 0 then 'lista_com_vagas'", "case when v.n > 0 and l.inteira then 'lista_com_vagas'"),
    ("a recusa esconde a vaga vista", "t2", "case when v.n > 0 then 'lista_com_vagas' when l.recusou then 'site_recusou'", "case when l.recusou then 'site_recusou' when v.n > 0 then 'lista_com_vagas'"),
    ("a leitura parcial perde a contagem", "t2", "case when v.n > 0 then v.n when l.inteira then 0 end", "case when l.inteira then coalesce(v.n, 0) end"),
    ("o lote vencido reabre", "e9", " or v_ate < v_hoje then g.situacao", " then g.situacao"),
    ("o lote vencido apaga o acompanhar", "e9", "case when v_ate < v_hoje then '{}' else", "case when false then '{}' else"),
    ("o lote vencido repetido regrava", "e9", "or (v_ate >= v_hoje and (g.situacao = 'expirado' or g.detalhes ? 'encerrada_em'))", "or (g.situacao = 'expirado' or g.detalhes ? 'encerrada_em')"),
    ("contato no nome da empresa passa", "n2", " and c.nome_na_fonte !~* c_contato", ""),
    # da terceira volta da revisão (s16_2)
    ("a vaga da prova excluída segura o sinal", "q6", NO_LOTE, "where e.sinal_id = g.id"),
    ("sem prova para a tela, o sinal fica", "q5", "       and (g.id = any (v_sem_prova)\n", "       and (false\n"),
    ("ninguém olha a prova da tela", "q4", "t.url = g.evidencia_url and t.excluido_em is not null)\n", "t.url = g.evidencia_url and false)\n"),
    ("a prova excluída segue na tela", "q2", "from outra o where g.id = o.sinal_id returning g.id)", "from outra o where false returning g.id)"),
    ("o sinal que trocou de prova conta como visto", "q7", "= v_lido and g.id = any (v_outra_prova)))", "= v_lido and false))"),
    ("lote antigo encerra quem trocou de prova", "ee", "or ((g.detalhes ->> 'ultima_vez_vista')::date = v_lido and g.id = any (v_outra_prova)))", "or g.id = any (v_outra_prova))"),
    ("o que já encerrou encerra de novo", "ed", " and not g.detalhes ? 'encerrada_em'\n", "\n"),
    ("a troca olha o que saiu de vigor depois do lote", "q9", SEM, SEM.replace("v_hoje", "v_lido")),
    ("a troca mexe no descartado", "q9", SEM, SEM.replace("not in ('descartado', 'expirado')", "<> 'expirado'")),
    ("a troca mexe no que a rotina venceu", "q9", SEM, SEM.replace("not in ('descartado', 'expirado')", "<> 'descartado'")),
    ("a prova posta de volta não vale, na busca", "w1", "order by v.excluido_em is null desc, v.id limit 1) e on true", "order by v.id limit 1) e on true"),
    ("a prova posta de volta não vale, na tela", "w1", "\n       and not exists (select 1 from sinal_evidencias t where t.sinal_id = g.id and t.fonte = g.fonte and t.url = g.evidencia_url and t.excluido_em is null)),", "),"),
    ("a prova de endereço recusado vai para a tela", "q8", DA_CONTA, DA_CONTA.replace("= 'confirmada'", "<> 'a_confirmar'")),
    ("a prova de ligação excluída vai para a tela", "q8", DA_CONTA, DA_CONTA.replace(" and l.excluido_em is null", "")),
    ("a prova de outro endereço vai para a tela", "q8", "\n       and s16_link_valido(x.fonte, l.identificador, case when x.fonte = 'portal_solides' then regexp_replace(x.url, '^.*/', '') end, x.url)\n", "\n"),
    ("entra a mais velha das provas guardadas", "q2", "order by x.sinal_id, x.data_lida desc, x.id, length", "order by x.sinal_id, x.data_lida, x.id, length"),
    ("entre dois endereços, entra o menos específico", "va", "x.id, length(l.identificador) desc, l.identificador),", "x.id, length(l.identificador), l.identificador),"),
    ("link de site entra com número", "va", "case when x.fonte = 'portal_solides' then regexp_replace(x.url, '^.*/', '') end numero\n", "regexp_replace(x.url, '^.*/', '') numero\n"),
    ("a fonte não acompanha a prova que entra", "va", ENTRA, ENTRA.replace("fonte = o.fonte, ", "")),
    ("o trecho não acompanha a prova que entra", "va", ENTRA, ENTRA.replace(" evidencia_trecho = o.trecho,", "")),
    ("a fonte antiga some, na prova que entra", "va", "array_remove(g.fontes_extra || g.fonte, o.fonte),", "array_remove(g.fontes_extra, o.fonte),"),
    ("o número antigo fica, na prova que entra", "va", "detalhes = (g.detalhes - 'numero') || jsonb_strip_nulls(", "detalhes = g.detalhes || jsonb_strip_nulls("),
    ("o endereço não acompanha a prova que entra", "va", "jsonb_build_object('identificador', o.identificador, 'numero', o.numero))\n", "jsonb_build_object('numero', o.numero))\n"),
    ("depois da junção, a vaga é do sinal mais antigo", "q3", ORDEM, "g.id"),
    ("depois da junção, a vaga é do sinal de prova excluída", "j6", ORDEM, ORDEM.replace("e.prova_excluida is true or ", "")),
    ("depois da junção, a vaga é do sinal descartado", "j3", ORDEM, ORDEM.replace(" or g.situacao = 'descartado'", "")),
    ("depois da junção, a vaga é do sinal que a rotina venceu", "j4", ORDEM, ORDEM.replace("g.situacao = 'expirado' or ", "")),
    ("depois da junção, a vaga é do sinal vencido", "j4", ORDEM, ORDEM.replace(" or g.valido_ate < v_hoje", "")),
    ("depois da junção, a vaga é do sinal em vigor e não do que tem a decisão", "j7", GRAU + PULA, ""),
    ("depois da junção, o enviado não conta como decisão", "j7", PESSOA, PESSOA.replace("when g.situacao = 'enviado' then 0 ", "")),
    ("depois da junção, o acompanhar não conta como decisão", "j7", PESSOA, PESSOA.replace("g.situacao = 'acompanhar' or ", "")),
    ("depois da junção, a marca do acompanhar não conta como decisão", "j7", PESSOA, PESSOA.replace(" or g.detalhes ? 'acompanhava'", "")),
    ("depois da junção, quem tem a decisão fica por último", "j7", GRAU, GRAU[:-1] + " desc,"),
    ("depois da junção, a decisão vale mais que poder atualizar", "j7", ORDEM, ORDEM.replace(BARRADO + PULA, "").replace(GRAU, GRAU + PULA + BARRADO)),
    ("depois da junção, o rascunho não conta como decisão", "j8", GRAU, PESSOA + ","),
    ("depois da junção, o rascunho não conta, com os dois em vigor", "j9", GRAU, PESSOA + ","),
    ("depois da junção, só o rascunho aprovado conta", "j8", TEXTO, TEXTO.replace(" else 3 end", " end")),
    ("depois da junção, o rascunho excluído conta", "j8", TEXTO, TEXTO.replace(" and w.excluido_em is null", "")),
    ("depois da junção, o rascunho de outro sinal conta", "j8", TEXTO, TEXTO.replace("w.sinal_id = g.id and ", "")),
    ("depois da junção, o enviado vem depois do rascunho", "j8", PESSOA, PESSOA.replace("then 0", "then 4")),
    ("depois da junção, o enviado vale o mesmo que o aprovado", "j8", PESSOA, PESSOA.replace("then 0", "then 1")),
    ("depois da junção, o enviado vale o mesmo, com os dois em vigor", "j9", PESSOA, PESSOA.replace("then 0", "then 1")),
    ("depois da junção, o aprovado vale o mesmo que o pendente", "jb", TEXTO, TEXTO.replace("is not null then 1", "is not null then 3")),
    ("depois da junção, o aprovado sem conferência vale o mesmo que o pendente", "jb", TEXTO, TEXTO.replace("then 2", "then 3")),
    ("depois da junção, o aprovado sem conferência vale o mesmo que o conferido", "jb", TEXTO, TEXTO.replace("then 2", "then 1")),
    ("depois da junção, o acompanhar vale o mesmo que o aprovado", "jb", PESSOA, PESSOA.replace("then 3", "then 1")),
    ("depois da junção, vale a versão antiga do rascunho", "jb", TEXTO, TEXTO.replace("w.versao desc", "w.versao")),
    ("depois da junção, um canal à espera segura o outro", "jb", TEXTO, TEXTO.replace("min(", "max(")),
    ("depois da junção, o sinal excluído fica com a vaga", "j8", DELA, DELA.replace(" g.excluido_em is null desc,", "")),
    ("quem nunca encerrou perde para quem já encerrou", "j8", BARRADO, BARRADO.replace("(v_lido < (g.detalhes ->> 'encerrada_em')::date) is true", "v_lido < (g.detalhes ->> 'encerrada_em')::date")),
    ("o lote atrasado escolhe o sinal que não pode atualizar", "ja", BARRADO, BARRADO.replace(" or (v_lido < (g.detalhes ->> 'encerrada_em')::date) is true", "")),
    ("a vaga do excluído vira prova do vizinho", "eg", DELA, "g.excluido_em is null desc, (g.chave_dedup = v_chave or e.data_lida is not null) desc,\n"),
    ("quem a rotina venceu não guarda o dia da leitura completa", "eh", FORA, FORA.replace("<> 'descartado'", "not in ('descartado', 'expirado')")),
    ("a troca da prova excluída mexe no sinal excluído", "qb", SEM, SEM.replace("and g.excluido_em is null ", "")),
    ("a troca de link mexe no sinal excluído", "qb", " and g.excluido_em is null" + TROCA, TROCA),
    ("quem já saiu de vigor não guarda o dia da leitura completa", "ef", FORA, FORA.replace("where g.id = any (v_fim)", "where false and g.id = any (v_fim)")),
    ("o dia guardado é o de hoje, não o da leitura", "ef", FORA, FORA.replace("v_lido)", "v_hoje)")),
    ("o descartado também guarda o dia da leitura", "ef", FORA, FORA.replace(" and g.situacao <> 'descartado'", "")),
    ("o sinal excluído também guarda o dia da leitura", "ef", FORA, FORA.replace(" and g.excluido_em is null", "")),
    ("a rotina não espera a carga", "s3", TRAVA_DA_ROTINA, ""),
    ("a rotina só pega a trava depois de tocar nos sinais", "s5", TRAVA_DA_ROTINA + DEPOIS_DA_TRAVA, DEPOIS_DA_TRAVA + TRAVA_DA_ROTINA),
    ("a rotina pega outra trava", "s3", TRAVA_DA_ROTINA, TRAVA_DA_ROTINA.replace("'s16_carga'", "'s16_rotina'")),
    ("a rotina só guarda o acompanhar do S16", "x2", EXPIRA, EXPIRA.replace("situacao = 'acompanhar'", "situacao = 'acompanhar' and codigo_sinal = 'S16'")),
    ("a vaga do descartado vira prova do vizinho", "j5", DELA, "g.excluido_em is null desc,\n"),
    ("o endereço do sinal não acompanha o da vaga", "v9", TROCA, TROCA.replace(" or e.origem ->> 'identificador' is distinct from g.detalhes ->> 'identificador'", "")),
    ("vindo por dois endereços, troca o que guardava", "v9", "order by (t.o ->> 'identificador' = y.detalhes ->> 'identificador') desc nulls last, t.n limit 1) origem", "order by t.n limit 1) origem"),
    ("o lote vencido apaga o dia do fim", "ea", "case when v_ate < v_hoje then '{}' else", "case when v_ate < v_hoje then '{encerrada_em}' else"),
    ("quem volta guarda o dia do fim", "ea", "'{encerrada_em,acompanhava}'", "'{acompanhava}'"),
    ("a rotina não guarda o acompanhar", "x2", EXPIRA, EXPIRA.replace("situacao = 'acompanhar'", "false")),
    ("a rotina marca todo sinal", "x2", EXPIRA, EXPIRA.replace("situacao = 'acompanhar'", "true")),
    ("a rotina mexe no detalhes que não é objeto", "x3", EXPIRA, EXPIRA.replace(" and jsonb_typeof(detalhes) = 'object'", "")),
    ("a rotina reescreve o detalhes de quem acompanhava", "x3", "then detalhes || '{\"acompanhava\": true}'::jsonb else detalhes end,", "then '{\"acompanhava\": true}'::jsonb else detalhes end,"),
    ("a rotina vira definer", "x2", "create or replace function banco_central.sinais_expira() returns integer\nlanguage plpgsql set search_path", "create or replace function banco_central.sinais_expira() returns integer\nlanguage plpgsql security definer set search_path"),
    ("a carga perde o definer", "h3", "create or replace function banco_central.s16_carga(p jsonb) returns jsonb\nlanguage plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$", "create or replace function banco_central.s16_carga(p jsonb) returns jsonb\nlanguage plpgsql set search_path = banco_central, pg_catalog, pg_temp as $$"),
    ("a carga muda o caminho de busca", "h3", "create or replace function banco_central.s16_carga(p jsonb) returns jsonb\nlanguage plpgsql security definer set search_path = banco_central, pg_catalog, pg_temp as $$", "create or replace function banco_central.s16_carga(p jsonb) returns jsonb\nlanguage plpgsql security definer set search_path = pg_temp, banco_central, pg_catalog as $$"),
    ("a rotina é apagada e criada de novo", "h3", "create or replace function banco_central.sinais_expira() returns integer\n", "drop function banco_central.sinais_expira();\ncreate function banco_central.sinais_expira() returns integer\n"),
    ("a porta é apagada e criada de novo", "h3", "create or replace function s16_coletor.carga(p jsonb) returns jsonb\n", "drop function s16_coletor.carga(jsonb);\ncreate function s16_coletor.carga(p jsonb) returns jsonb\n"),
    ("a porta fica estável", "h3", PORTA, PORTA.replace("security definer ", "stable security definer ")),
    ("a rotina ganha um esquema a mais na configuração", "h3", ROTINA, ROTINA.replace("= pg_catalog, pg_temp", "= banco_central, pg_catalog, pg_temp")),
    ("a s16_2 muda a configuração de uma função que não é das ditas", "h3", APOIO_1, APOIO_1 + "\nalter function banco_central.s16_encerra(bigint[], date) set search_path = pg_catalog, pg_temp;"),
    ("a s16_2 muda a volatilidade de uma função de apoio", "h3", APOIO_1, APOIO_1 + "\nalter function banco_central.s16_palavras(text) stable;"),
    ("a s16_2 tira a validação da restrição que usa uma função de apoio", "h3", APOIO_1, APOIO_1 + "\nalter table banco_central.s16_ligacoes drop constraint s16_ligacoes_identificador_check;\n"
     "alter table banco_central.s16_ligacoes add constraint s16_ligacoes_identificador_check check (banco_central.s16_identificador_valido(fonte, identificador)) not valid;"),
    ("a s16_2 troca o endereço de uma ligação guardada", "h3", APOIO_1, APOIO_1 + "\nupdate banco_central.s16_ligacoes set identificador = 'aurora-2';"),
    # a configuração igual à das funções mais novas, em toda função do S16
    ("a rotina com a configuração de antes", "g3", ROTINA, ROTINA.replace("= pg_catalog, pg_temp", "= ''")),
    ("a rotina com outra configuração", "g3", ROTINA, ROTINA.replace("= pg_catalog, pg_temp", "= pg_catalog")),
    ("a carga com outra configuração", "g3", "security definer set search_path = banco_central, pg_catalog, pg_temp as $$", "security definer set search_path = banco_central, pg_catalog as $$"),
    ("a porta com a configuração de antes", "g3", PORTA, PORTA.replace("= pg_catalog, pg_temp", "= ''")),
    ("a porta com outra configuração", "g3", PORTA, PORTA.replace("= pg_catalog, pg_temp", "= pg_catalog")),
    ("a porta com a configuração em outra ordem", "g3", PORTA, PORTA.replace("= pg_catalog, pg_temp", "= pg_temp, pg_catalog")),
    *((f"a {f} com a configuração de antes", "g3", f"alter function banco_central.{f}({a}) set search_path = pg_catalog, pg_temp;\n", "")
      for f, a in (("s16_identificador_valido", "text, text"), ("s16_link_valido", "text, text, text, text"), ("s16_palavras", "text"),
                   ("s16_compara", "jsonb"), ("s16_leitura_dos_enderecos", "jsonb, text[]"))),
    ("a guarda não olha a carga", "h1", GUARDA + "f30e586cf00297cbcf54a004fd2cb988'), (", "(values ("),
    ("a guarda não olha a rotina", "h2", ", ('banco_central.sinais_expira()', '420f94b86872dabbae0557248ee478b5')", ""),
    ("a guarda não olha a porta", "h4", ",\n                                 ('s16_coletor.carga(jsonb)', 'dcfce17d832359770c2aaba6f6b0c3b6')", ""),
    ("a guarda avisa e segue", "h1", "      raise exception 's16_2: a função %", "      raise notice 's16_2: a função %"),
    # os mutantes que os dois revisores da terceira volta acharam vivos
    ("a prova excluída segura o acompanhar", "qa", "elsif s.prova_excluida then", "elsif s.prova_excluida and s.situacao <> 'acompanhar' then"),
    ("a prova excluída segura o enviado", "qa", "elsif s.prova_excluida then", "elsif s.prova_excluida and s.situacao <> 'enviado' then"),
    ("link de site entra com número, no fim", "eb", NUMERO, "regexp_replace(e.url, '^.*/', '')"),
    ("link da Sólides sem número, no fim", "e2", NUMERO, "null"),
    ("um endereço recusou e o outro foi lido: não é recusa", "t3", "bool_or(i.situacao = 'recusou') recusou", "bool_and(i.situacao = 'recusou') recusou"),
    ("a conta só entra com todos os endereços no lote", "t3", "having bool_or(i.situacao is not null)", "having bool_and(i.situacao is not null)"),
    ("a conta fora do lote é regravada", "t3", " having bool_or(i.situacao is not null)", ""),
    ("a ligação excluída segura o sinal", "ec", "  where l.situacao = 'confirmada' and l.excluido_em is null;\n$$;", "  where l.situacao = 'confirmada';\n$$;"),
]


def mutar(nome, de, para):
    onde = S2 if de in S2 else S1
    assert onde.count(de) == 1, f"{nome}: o trecho aparece {onde.count(de)} vez(es): {de[:80]!r}"
    return juntas(S1, S2.replace(de, para)) if onde is S2 else juntas(S1.replace(de, para), S2)


def tudo(sql, b, k=None):
    """k nulo: tudo. k = s1, s2, s3 ou s5: só esse, com as duas conexões. k = s4: só a porta do coletor. k = h1, h2 ou h4: só a
    guarda da s16_2. k = h3: só a conferência de que a s16_2 muda o que diz e mais nada. k = outro caso: só o 1_carga.sql."""
    r = {} if k in ("s1", "s2", "s3", "s4", "s5", "h1", "h2", "h3", "h4") else casos(sql, b, k)
    for x in ("s1", "s2", "s3", "s5"):
        if k in (None, x):
            v = simultaneas(sql, b + "_s", x)
            r[f"{x} não rodou" if v.startswith("não rodou") else x] = v
    if k in (None, "s4"):
        v = porta(sql, b + "_s4")
        r["s4 não rodou" if v.startswith("não rodou") else "s4"] = v
    for x in ("h1", "h2", "h4"):
        if k in (None, x):
            r[x] = guarda(sql, b + "_" + x, x)
    if k in (None, "h3"):
        r["h3"] = so_o_dito(sql, b + "_h3")
    return r


def main():
    trocas = [(n, k, mutar(n, de, para)) for n, k, de, para in M] if sys.argv[1:2] == ["mutantes"] else []
    if sys.argv[2:]:
        i, n = (int(x) for x in sys.argv[2].split("/"))
        trocas = trocas[i - 1::n]
    e.arvore = arvore
    ja_no_ar = os.environ.get("ENSAIO_NOME")
    try:
        if ja_no_ar:
            e.NOME = ja_no_ar
        else:
            e.subir()
        r = tudo(SQL, "original")
        for k in [*r, *(k for k in CASOS if k not in r)]:
            if r.get(k) != "ok":
                print(f"  {k}: {r.get(k, 'faltou')}")
        certos = sum(r.get(k) == "ok" for k in CASOS)
        print(f"s16: {certos} de {len(CASOS)} casos ok")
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
            print(f"mutantes do S16: {mortos} de {len(trocas)} mortos, cada um no caso esperado")
        return 0 if mortos == len(trocas) else 1
    finally:
        if not ja_no_ar:
            e.descer()


if __name__ == "__main__":
    sys.exit(main())
