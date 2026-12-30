"""Sorteio da rota de decisão do S16 (MOT-581): as regras da s16_3 escritas por fora do banco, comparadas com as funções
de verdade.

Uso, da raiz do repositório:
  python -I banco_central/testes/s16/sorteio_3.py [sequências=40] [passos=60] [semente=1]
Sobe o mesmo Postgres 17 descartável do ensaio_3.py (Docker, --rm), aplica a s16_3 e, para cada sequência sorteada de
ligações novas, entradas e saídas da lista de quem decide (também com o e-mail fora do formato), membros desativados e
reativados, ligações excluídas, leituras e decisões (certas e erradas, de quem pode e de quem não pode), compara o banco
com o modelo depois de cada passo. Cada passo é uma transação. Só dado inventado.
O modelo (classe Mundo) não lê a migração: diz quem lê, quem decide, o que cada chamada devolve, como cada ligação fica e
quem está na lista. Quem saiu da lista e a administradora do SaaS agem mais que os outros: é neles que a regra pode errar.
Além da comparação, três regras são conferidas direto no que o banco devolve:
  J1  nunca há duas ligações vivas confirmadas com o mesmo endereço;
  J2  a ligação só muda de situação ou de quem decidiu num passo de decisão, e quem fica gravado estava na lista de quem
      decide quando o passo começou (a lista que o próprio banco mostrou no passo anterior);
  J3  a lista de quem decide só muda nos passos em que quem aplica as migrações a muda: nenhuma chamada do app mexe nela.
Fica de fora, porque é dos casos do 3_ligacoes_pelo_cockpit.sql e do ensaio_3.py: os grants e os atributos das funções e da
tabela, a auditoria e o carimbo da lista, as chaves do JSON uma a uma (página, motivo, datas), o teto de 200, o mesmo
endereço em duas fontes (os formatos das duas fontes de hoje não se cruzam), a regra de quem decide chamada direto (pelas
duas rotas, quem não é membro para antes dela), as corridas e as travas da aplicação.
Sai 0 só sem nenhuma divergência. SORTEIO_NOME=<container> usa um Postgres que já está no ar, e SORTEIO_BASE=<banco> diz
qual é o banco-modelo dele, com a cadeia aplicada até a s16_2. MIGRACAO=<arquivo> troca a migração, como no ensaio_3.py.
"""

import json
import os
import pathlib
import random
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import ensaio_3 as m  # noqa: E402  o mesmo preparo: a cadeia com a s16_1 e a s16_2, e a s16_3 numa transação

e = m.e
SOL, SITE = "portal_solides", "portal_site_empresa"
# nomes e endereços que ficam na mesma ordem em qualquer collation: a ordem da leitura é a do banco
CONTAS = ["Aurora Inventada", "Boreal Inventada", "Cintilante Inventada"]
ENDERECOS = [(SOL, "alfa"), (SOL, "bravo"), (SITE, "charlie.com.br")]
SITS = ("a_confirmar", "confirmada", "recusada")
U = "00000000-0000-4000-8000-0000000003"
# chave: (o sub do login, o e-mail do login). Gil está banida no Auth, a conta "fora" é de outro domínio, e Dora é
# administradora do SaaS (o papel não entra na regra de quem decide).
PESSOAS = {"ada": (U + "a1", "Ada.Inventada@motim.cc"), "beto": (U + "a2", "beto.inventado@motim.cc"),
           "caio": (U + "b1", "caio.inventado@motim.cc"), "dora": (U + "b2", "dora.inventada@motim.cc"),
           "gil": (U + "c2", "gil.inventada@motim.cc"), "fora": (U + "d1", "alguem@fora.test"),
           "fantasma": (U + "ff", None), "ninguem": (None, None)}
DA_CASA = ("ada", "beto", "caio", "dora")
NEGA_MEMBRO = "42501|cockpit: só para membro do SaaS"
NEGA_LISTA = "42501|cockpit: sem permissão para decidir ligação de vagas"


def aparado(t):
    return (t or "").strip(" \t\r\n") or None


class Mundo:
    """As regras, por fora do banco."""

    def __init__(self):
        self.ligs = []       # na ordem de criação: [conta, fonte, endereço, situação, quem decidiu, observação, excluída, vez]
        self.lista = set()   # os e-mails de quem decide
        self.linhas = 0      # as linhas da lista, com as de quem saiu: sair não apaga
        self.inativos = set()
        self.vez = 0

    def email(self, p):
        return (PESSOAS[p][1] or "").lower() or None

    def membro(self, p):
        return p in DA_CASA and p not in self.inativos

    def pode(self, p):
        return self.membro(p) and self.email(p) in self.lista

    def nova(self, conta, fonte, ident):
        self.ligs.append([conta, fonte, ident, "a_confirmar", None, None, False, 0])
        return "ok"

    def entra(self, p, escrito=None):
        if escrito is not None and escrito != self.email(p):
            return "23514"   # só entra o e-mail em minúsculas e sem espaço
        if self.email(p) in self.lista:
            return "23505"
        self.lista.add(self.email(p))
        self.linhas += 1
        return "ok"

    def sai(self, p):
        self.lista.discard(self.email(p))
        return "ok"

    def exclui(self, k):
        if k is not None and k < len(self.ligs):
            self.ligs[k][6] = True
        return "ok"

    def desativa(self, p, sim):
        (self.inativos.add if sim else self.inativos.discard)(p)
        return "ok"

    def decide(self, p, k, decisao, lida, obs):
        if not self.membro(p):
            return NEGA_MEMBRO
        if self.email(p) not in self.lista:
            return NEGA_LISTA
        if decisao not in ("confirmada", "recusada"):
            return "22023|cockpit: decisão fora da lista"
        if lida not in SITS:
            return "22023|cockpit: situação fora da lista"
        if lida == decisao:
            return "22023|cockpit: a ligação já está nessa situação"
        if len(aparado(obs) or "") > 500:
            return "22023|cockpit: texto longo demais"
        lig = self.ligs[k] if k is not None and k < len(self.ligs) else None
        if lig is None or lig[6]:
            return "P0002|cockpit: esta ligação não está mais disponível"
        if lig[3] != lida:
            return "PT409|cockpit: outra pessoa gravou antes; recarregue"
        if decisao == "confirmada" and any(o[1:4] == [lig[1], lig[2], "confirmada"] and not o[6] for o in self.ligs):
            return "PT409|cockpit: este endereço já está confirmado em outra ligação"
        self.vez += 1
        lig[3], lig[4], lig[5], lig[7] = decisao, self.email(p), aparado(obs), self.vez
        return ("gravou", k)

    def le(self, p, sit):
        if not self.membro(p):
            return "ZERO"
        s = "a_confirmar" if sit is None else sit
        if s not in SITS:
            return "22023|cockpit: situação fora da lista"
        vivas = [(k, l) for k, l in enumerate(self.ligs) if not l[6]]
        da_vez = sorted(((k, l) for k, l in vivas if l[3] == s),
                        key=lambda x: (-x[1][7] if s != "a_confirmar" else 0, x[1][1], x[1][2], x[1][0].lower(), x[0]))

        def outra(k, l):
            return next((j for j, o in vivas if j != k and o[1:4] == [l[1], l[2], "confirmada"]), None)
        return {"situacao": s, "pode_decidir": self.pode(p),
                "contagens": {x: sum(1 for _, l in vivas if l[3] == x) for x in SITS},
                "ligacoes": [[k, l[0], l[1], l[2], l[5], outra(k, l)] for k, l in da_vez]}

    def retrato(self):
        return {"l": [l[:7] for l in self.ligs], "q": sorted(self.lista), "n": self.linhas}


# O banco ----------------------------------------------------------------------------------------------------------------

LIG = "(select id from banco_central.s16_ligacoes order by id offset {} limit 1)"
RETRATO = """select 'E ' || jsonb_build_object(
  'l', coalesce((select jsonb_agg(jsonb_build_array(l.id, c.nome, l.fonte, l.identificador, l.situacao, l.decidida_por, l.observacao,
                                                    l.excluido_em is not null) order by l.id)
                 from banco_central.s16_ligacoes l join banco_central.empresas c on c.id = l.empresa_id), '[]'::jsonb),
  'q', coalesce((select jsonb_agg(q.email order by q.email) from banco_central.s16_quem_decide_ligacao q where q.excluido_em is null), '[]'::jsonb),
  'n', (select count(*) from banco_central.s16_quem_decide_ligacao))::text;
"""
PREPARO = """set timezone = 'America/Sao_Paulo';
create function pg_temp.como(p_sub text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims', case when p_sub is null then '' else json_build_object('sub', p_sub)::text end, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return coalesce(v, 'ZERO');
exception when others then
  return sqlstate || '|' || sqlerrm;
end $$;
create function pg_temp.dono(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate;
end $$;
insert into auth.users (id, email, email_confirmed_at) values
""" + ",\n".join(f"  ('{sub}', '{mail}', now())" for sub, mail in PESSOAS.values() if mail) + f""";
update auth.users set banned_until = now() + interval '1 day' where id = '{PESSOAS['gil'][0]}';
insert into auth.identities (id, user_id, provider, provider_id, identity_data, created_at)
select gen_random_uuid(), u.id, 'google', u.id::text,
       jsonb_build_object('email', u.email, 'email_verified', true, 'custom_claims', jsonb_build_object('hd', split_part(u.email, '@', 2))), now()
from auth.users u where u.id::text like '{U}%';
insert into saas.membros (email, nome, papel) values ('{PESSOAS['dora'][1]}', 'Pessoa Inventada', 'admin');
insert into banco_central.empresas (chave, nome, icp)
select 'nome:S16-3 sorteio ' || n, n, 'sim' from unnest(array[{", ".join(repr(c) for c in CONTAS)}]) n;
"""


def lit(v):
    return "null" if v is None else "'" + str(v).replace("'", "''") + "'"


def dono(sql):
    return f"select 'R ' || pg_temp.dono({lit(sql)});\n"


def como(p, sql):
    return f"select 'R ' || pg_temp.como({lit(PESSOAS[p][0])}, {sql});\n"


def sorteia(rnd, passos):
    """Devolve os passos: (nome, sql, o que a chamada tem de devolver, o retrato esperado, a espécie do passo)."""
    w, saida, sairam = Mundo(), [], set()

    def pessoa(decide):
        # quem pode decidir aparece mais nas decisões, para elas acontecerem; quem saiu da lista e a administradora do
        # SaaS aparecem mais que os outros, porque é neles que a regra de quem decide pode errar; e quem lê é quase
        # sempre da casa, para a leitura devolver a lista
        r = rnd.random()
        de_olho = [p for p in sorted(sairam | {"dora"}) if not w.pode(p)]
        if decide:
            quem = [p for p in PESSOAS if w.pode(p)] if r < 0.7 else de_olho if r < 0.85 else []
        else:
            quem = de_olho if r < 0.25 else list(DA_CASA) if r < 0.85 else []
        return rnd.choice(quem or list(PESSOAS))

    def ligacao():
        r = rnd.random()
        return None if r < 0.04 else len(w.ligs) + 3 if r < 0.10 or not w.ligs else rnd.randrange(len(w.ligs))

    for _ in range(passos):
        r = rnd.random()
        if not any(w.pode(p) for p in PESSOAS) and rnd.random() < 0.4:
            r = 0.2   # ninguém pode decidir: mais chance de alguém entrar na lista, para as decisões acontecerem
        if r < 0.14 or not w.ligs:
            conta, (fonte, ident) = rnd.choice(CONTAS), rnd.choice(ENDERECOS)
            nome, especie, res = f"nova ligação: {conta}, {ident}", "dono", w.nova(conta, fonte, ident)
            sql = dono("insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, motivo) "
                       f"select id, {lit(fonte)}, {lit(ident)}, nome || ' S.A.', 'nome' from banco_central.empresas where nome = {lit(conta)}")
        elif r < 0.24:
            p = rnd.choice(["ada", "beto", "caio", "dora", "ada", "beto", "gil", "fora"])
            r2 = rnd.random()   # de vez em quando, o e-mail como não pode entrar: com maiúscula ou com espaço
            escrito = w.email(p).upper() if r2 < 0.08 else w.email(p) + " " if r2 < 0.16 else w.email(p)
            nome, especie, res = f"{p} entra na lista como {escrito!r}", "lista", w.entra(p, escrito)
            sql = dono(f"insert into banco_central.s16_quem_decide_ligacao (email) values ({lit(escrito)})")
            if res == "ok":
                sairam.discard(p)
        elif r < 0.30:
            p = rnd.choice(["ada", "beto", "caio", "dora", "gil", "fora"])
            if w.email(p) in w.lista:
                sairam.add(p)
            nome, especie, res = f"{p} sai da lista", "lista", w.sai(p)
            sql = dono(f"delete from banco_central.s16_quem_decide_ligacao where email = {lit(w.email(p))}")
        elif r < 0.34:
            p, sim = rnd.choice(DA_CASA), rnd.random() < 0.4
            nome, especie, res = f"{p} {'desativado' if sim else 'reativado'} no SaaS", "dono", w.desativa(p, sim)
            sql = dono(f"insert into saas.membros (email, nome, ativo) values ({lit(w.email(p))}, 'Pessoa Inventada', {str(not sim).lower()}) "
                       "on conflict (email) do update set ativo = excluded.ativo")
        elif r < 0.37:
            k = ligacao()
            nome, especie, res = f"ligação {k} excluída", "dono", w.exclui(k)
            sql = dono(f"delete from banco_central.s16_ligacoes where id = {LIG.format(k)}" if k is not None else "select 1")
        elif r < 0.52:
            p, sit = pessoa(False), rnd.choice([*SITS, *SITS, None, "talvez"])
            nome, especie, res = f"{p} lê {sit}", "le", w.le(p, sit)
            sql = como(p, f"format('select x.ligacoes::text from cockpit.ler_ligacoes_de_vagas(%L) x', {lit(sit)}::text)")
        else:
            p, k = pessoa(True), ligacao()
            atual = w.ligs[k][3] if k is not None and k < len(w.ligs) else "a_confirmar"
            lida = atual if rnd.random() < 0.75 else rnd.choice([*SITS, None, "talvez"])
            # quase sempre a decisão que a situação aceita, para as gravações acontecerem
            certa = {"confirmada": "recusada", "recusada": "confirmada"}.get(atual) or rnd.choice(["confirmada", "recusada"])
            decisao = certa if rnd.random() < 0.85 else rnd.choice([None, "a_confirmar", "talvez", atual])
            obs = rnd.choice([None, None, "", "  ", " era outra empresa \n", "outra", " " + "x" * 500 + "\n", "x" * 501])
            nome, especie, res = f"{p} decide a ligação {k}: {decisao}, lida {lida}", "decide", w.decide(p, k, decisao, lida, obs)
            sql = como(p, "format('select cockpit.decidir_ligacao_de_vagas(%L, %L, %L, %L)', "
                          f"{LIG.format(k) if k is not None else 'null::bigint'}, {lit(decisao)}::text, {lit(lida)}::text, {lit(obs)}::text)")
        saida.append((nome, sql, res, json.loads(json.dumps(w.retrato())), especie))
    return saida


def confere(seq, texto):
    """Compara o que o banco devolveu com o modelo, passo a passo. Devolve a primeira divergência, ou None."""
    linhas = [l for l in texto.splitlines() if l[:2] in ("E ", "R ")]
    if len(linhas) != 2 * len(seq):
        return f"o banco devolveu {len(linhas)} linhas, e eram {2 * len(seq)}"
    antes = {"l": [], "q": [], "n": 0}
    for i, (nome, _sql, res, esperado, especie) in enumerate(seq):
        veio_r, veio = linhas[2 * i][2:], json.loads(linhas[2 * i + 1][2:])
        ids = [l[0] for l in veio["l"]]
        if isinstance(res, tuple):       # a decisão gravou: devolve o id da ligação
            res = str(ids[res[1]]) if res[1] < len(ids) else "?"
        if isinstance(res, dict):        # a leitura: as chaves que o modelo diz, com os ids trocados pela ordem de criação
            try:
                j = json.loads(veio_r)
            except ValueError:
                return f"{nome}: a leitura\n  banco:  {veio_r[:300]}\n  modelo: {json.dumps(res, ensure_ascii=False)[:300]}"
            achou = {"situacao": j.get("situacao"), "pode_decidir": j.get("pode_decidir"), "contagens": j.get("contagens"),
                     "ligacoes": [[ids.index(x["id"]), x["empresa"], x["fonte"], x["endereco"], x["observacao"],
                                   ids.index(x["confirmada_para"]["id"]) if x["confirmada_para"] else None] for x in j.get("ligacoes", [])]}
            if achou != res or j.get("versao") != "ligacoes_de_vagas_1" or j.get("teto") != 200:
                return f"{nome}: a leitura\n  banco:  {json.dumps(achou, ensure_ascii=False)}\n  modelo: {json.dumps(res, ensure_ascii=False)}"
        elif veio_r != res:
            return f"{nome}: o que a chamada devolveu\n  banco:  {veio_r[:300]}\n  modelo: {res}"
        if {"l": [l[1:] for l in veio["l"]], "q": veio["q"], "n": veio["n"]} != esperado:
            dif = next(([a, b] for a, b in zip([l[1:] for l in veio["l"]] + [None] * 99, esperado["l"] + [None] * 99) if a != b),
                       [[veio["q"], veio["n"]], [esperado["q"], esperado["n"]]])
            return f"{nome}: o banco depois do passo\n  banco:  {json.dumps(dif[0], ensure_ascii=False)}\n  modelo: {json.dumps(dif[1], ensure_ascii=False)}"
        vistos = set()
        for l in veio["l"]:   # J1
            if l[4] == "confirmada" and not l[7]:
                if (l[2], l[3]) in vistos:
                    return f"{nome}: J1, duas ligações vivas confirmadas no endereço {l[3]}"
                vistos.add((l[2], l[3]))
        for a, b in zip(antes["l"], veio["l"]):   # J2
            if a[4:6] != b[4:6] and (especie != "decide" or b[5] not in antes["q"]):
                return f"{nome}: J2, a ligação mudou fora de uma decisão de quem estava na lista: {json.dumps([a, b], ensure_ascii=False)}"
        if veio["q"] != antes["q"] and especie != "lista":   # J3
            return f"{nome}: J3, a lista mudou num passo que não é de quem aplica: {antes['q']} -> {veio['q']}"
        antes = veio
    return None


def roda(k, seq, base):
    b = f"sorteio3_{os.getpid()}_{k}"
    partes = [f"drop database if exists {b} (force);\ncreate database {b} template {base};\n\\c {b}\nbegin;\n{m.SQL}\ncommit;\n", PREPARO]
    partes += [sql + RETRATO for _nome, sql, _res, _esp, _especie in seq]
    partes.append(f"\\c postgres\ndrop database {b} (force);\n")
    r = e.psql("".join(partes), "postgres", "-At")
    falha = confere(seq, r.stdout)
    if falha and r.returncode != 0:
        falha += "\n  psql: " + (r.stderr or "")[-600:].strip()
    return falha


def main():
    n, passos, semente = (int(x) for x in (sys.argv[1:] + ["40", "60", "1"][len(sys.argv) - 1:])[:3])
    seqs = [sorteia(random.Random(semente * 100003 + k), passos) for k in range(n)]
    ja_no_ar = os.environ.get("SORTEIO_NOME")
    base = os.environ.get("SORTEIO_BASE", m.BASE)
    try:
        if ja_no_ar:
            e.NOME = ja_no_ar
        else:
            e.NOME, e.arvore = f"s16-3-sorteio-{os.getpid()}", m.arvore
            e.subir()
        with ThreadPoolExecutor(4) as fila:
            falhas = list(fila.map(lambda x: roda(x[0], x[1], base), enumerate(seqs)))
        for k, f in enumerate(falhas):
            if f:
                print(f"  sequência {k} (semente {semente}): {f}")
        ruins = sum(1 for f in falhas if f)
        gravadas = sum(1 for s in seqs for p in s if isinstance(p[2], tuple))
        decisoes = sum(1 for s in seqs for p in s if p[4] == "decide")
        print(f"sorteio da s16_3: {n - ruins} de {n} sequências sem divergência ({sum(len(s) for s in seqs)} passos, "
              f"{decisoes} decisões pedidas, {gravadas} gravadas)")
        return 0 if ruins == 0 else 1
    finally:
        if not ja_no_ar:
            e.descer()


if __name__ == "__main__":
    sys.exit(main())
