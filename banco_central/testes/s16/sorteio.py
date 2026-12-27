"""Sorteio do S16 (MOT-581): as regras da carga escritas por fora do banco, comparadas com a função de verdade.

Uso, da raiz do repositório:
  python -I banco_central/testes/s16/sorteio.py [sequências=40] [passos=30] [semente=1]
Sobe o mesmo Postgres 17 descartável do ensaio.py (Docker, --rm), aplica a s16_1 e a s16_2 e, para cada sequência sorteada de
cargas, exclusões de prova, decisões de ligação, junção de contas, vencimento, "acompanhar", "enviado", descarte e dias que
passam, compara o banco com o modelo depois de cada passo. Só dado inventado.
Uma em cada três sequências passa também, uma vez, pelo roteiro da junção, que o sorteio quase nunca acha sozinho: um sinal
ganha a decisão de uma pessoa ou um rascunho, o endereço dele passa para outra conta (recusado, ou com a ligação
excluída, que deixa os dois sinais em vigor), essa conta ganha um sinal novo da mesma vaga, que às vezes também ganha
rascunho ou decisão, as duas contas são juntadas e a vaga volta, às vezes primeiro num lote de ontem.
O modelo (classe Mundo) não lê a migração: segue as regras da nota do S16, sinal por sinal, e compara cada sinal e o que a
carga devolve. Ficam de fora a tabela de leituras por conta e a comparação de nomes, que são dos casos do 1_carga.sql. Além
da comparação, sete regras são conferidas direto no que o banco devolve (a I4 usa do modelo só a lista de quem ficou sem prova):
  I1  depois de uma carga, nenhum sinal em vigor mostra um link cuja prova uma pessoa excluiu;
  I2  o sinal em vigor com a prova viva de uma vaga que veio no lote, de hoje ou atrasado, não sai de vigor com ela no ar
      (se a conta tem dois sinais da mesma vaga, basta um seguir);
  I3  repetir o mesmo lote não muda nada;
  I4  um lote mais antigo que a última vez em que o sinal foi visto não o tira de vigor, a não ser que ele tenha ficado
      sem prova para a tela (é o modelo que diz quais ficaram);
  I5  a carga não muda a situação do enviado nem do descartado, e não desfaz a exclusão de um sinal;
  I6  o sinal que volta a vigorar numa carga tem a prova viva de uma vaga que veio nesse lote;
  I7  se a conta tem um sinal com o trabalho de uma pessoa (enviado, em acompanhar, que estava em acompanhar ao sair de
      vigor, ou com rascunho) e a prova viva de uma vaga, e essa vaga vem no lote de hoje, depois da carga um sinal assim e
      com essa prova está em vigor e foi visto nessa leitura: a vaga não vai para outro, que apareceria como novo. Entre
      eles, fica com ela um dos que têm mais trabalho: o enviado, o rascunho aprovado e conferido, o aprovado, os demais.
Sai 0 só sem nenhuma divergência. SORTEIO_NOME=<container> usa um Postgres que já está no ar, com a cadeia aplicada.
"""

import copy
import json
import os
import pathlib
import random
import re
import sys
from concurrent.futures import ThreadPoolExecutor

AQUI = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent / "saas_chat"))
sys.path.insert(0, str(AQUI))
import ensaio_1 as e  # noqa: E402
import ensaio  # noqa: E402  o mesmo preparo: a árvore sem as s16_* e as duas migrações, cada uma na sua transação

SOL, SITE = "portal_solides", "portal_site_empresa"
CONTAS = ["Aurora Inventada", "Cintilante", "Grupo Boreal Metais"]
# os endereços não lembram o nome de nenhuma conta: a comparação de nomes (s16_compara) fica de fora do sorteio
ENDERECOS = [(SOL, "ponto-um"), (SOL, "ponto-dois"), (SOL, "ponto-tres"), (SOL, "ponto-quatro"),
             (SITE, "sitiozz.com.br"), (SITE, "vagas.sitiozz.com.br"), (SITE, "outrozz.com.br")]
TITULOS = ["Analista de Marketing", "Redator", "Head de Comunicação"]
CIDADES = ["Curitiba", "Londrina"]
VOLTA = {"aprovado conferido": "aprovado", "aprovado": "em_revisao", "pendente": "rascunho", None: "novo"}  # aonde o sinal volta, pelo rascunho
VIVAS = ("novo", "registrado", "acompanhar", "rascunho", "em_revisao", "ajustar", "aprovado")


def grau(situ, marca, rasc):
    """Quanto trabalho de uma pessoa o sinal guarda; menor é mais, e 9 é nenhum."""
    if situ == "enviado":
        return 0
    return {"aprovado conferido": 1, "aprovado": 2, "pendente": 3}.get(rasc, 3 if situ == "acompanhar" or marca else 9)


def pertence(fonte, ident, link):
    """O link é de uma vaga deste endereço?"""
    if fonte == SOL:
        return re.fullmatch(r"https://" + re.escape(ident) + r"\.vagas\.solides\.com\.br/vaga/[A-Za-z0-9]{1,40}", link) is not None
    return re.match(r"https://([a-z0-9-]+\.)*" + re.escape(ident) + r"/", link) is not None


class Mundo:
    """As regras do S16, sem SQL. Dias são números; hoje anda com o passo "passam N dias"."""

    def __init__(self):
        self.hoje = 1000
        self.contas = list(CONTAS)
        self.lig = []      # {conta, fonte, ident, situ, excl}
        self.sinais = []   # na ordem em que nasceram

    # --- o que se pergunta ao mundo
    def dona(self, fonte, ident):
        for l in self.lig:
            if (l["fonte"], l["ident"]) == (fonte, ident) and l["situ"] == "confirmada" and not l["excl"]:
                return l["conta"]
        return None

    def enderecos(self, conta, fonte=None):
        return [l for l in self.lig if l["conta"] == conta and l["situ"] == "confirmada" and not l["excl"] and fonte in (None, l["fonte"])]

    def em_vigor(self, s, dia=None):
        return not s["excl"] and s["situ"] not in ("descartado", "expirado") and s["valido"] >= (self.hoje if dia is None else dia)

    @staticmethod
    def prova(s, fonte, link):
        return next((p for p in s["provas"] if (p["fonte"], p["url"]) == (fonte, link)), None)

    # --- o fim de um sinal
    def encerra(self, s, dia):
        if s["excl"] or s["situ"] in ("descartado", "expirado") or s["valido"] < dia:
            return 0
        s["valido"], s["encerrada"] = dia - 1, dia
        if s["situ"] == "acompanhar":
            s["marca"] = True
        if s["situ"] != "enviado":
            s["situ"] = "expirado"
        return 1

    def fim(self, s, dia):
        """A leitura completa do dia não viu o sinal. O que está em vigor encerra; o que já tinha saído guarda o dia da leitura."""
        n = self.encerra(s, dia)
        if not n and not s["excl"] and s["situ"] != "descartado":
            s["encerrada"] = dia
        return n

    # --- os passos
    def passa(self, n):
        self.hoje += n

    def expira(self):
        for s in self.sinais:
            if not s["excl"] and s["valido"] < self.hoje and s["situ"] in VIVAS:
                if s["situ"] == "acompanhar":
                    s["marca"] = True
                s["situ"] = "expirado"

    def decide(self, i, decisao):
        l = self.lig[i]
        era = l["situ"]
        if era == decisao:
            return
        l["situ"] = decisao
        if era == "confirmada":  # os sinais que vinham deste endereço saem de vigor
            for s in self.sinais:
                if s["conta"] == l["conta"] and (s["fonte"], s["ident"]) == (l["fonte"], l["ident"]):
                    self.encerra(s, self.hoje)

    def junta(self, fica, sai):
        for x in [*self.lig, *self.sinais]:
            if x["conta"] == sai:
                x["conta"] = fica
        self.contas.remove(sai)

    def carga(self, lote):
        d, hoje = lote["dia"], self.hoje
        r = {"vagas": len(lote["vagas"]), "ligacoes_novas": 0, "evidencias_novas": 0, "sinais_encerrados": 0}

        def conta_um(k):
            r[k] = r.get(k, 0) + 1

        ilegivel, vistas, no_ar = set(), {}, {}
        self.no_ar = no_ar
        for v in sorted(lote["vagas"], key=lambda v: (v["pub"] is None, v["pub"] or 0, v["n"])):
            if v["tipo"] == "ilegivel":   # está na lista, não deu para entender: segura o fim dos sinais do endereço
                conta_um("com_contato"); ilegivel.add((v["fonte"], v["ident"])); continue
            if v["tipo"] == "fora":       # virou vaga de outro país
                conta_um("fora_do_brasil"); continue
            c = self.dona(v["fonte"], v["ident"])
            if c is None:
                conta_um("sem_ligacao"); continue
            s, p = self.acha(c, v, d)
            base = v["pub"] if v["pub"] is not None else (p["data"] if p else d)
            if not 0 <= d - base <= 90:
                conta_um("fora_do_prazo")
                if base > d:
                    ilegivel.add((v["fonte"], v["ident"]))
                continue
            vistas[(c, v["fonte"])] = vistas.get((c, v["fonte"]), 0) + 1
            no_ar.setdefault((c, v["link"]), []).append((v["ident"], v["numero"]))
            ate = min(d + 17, base + 90)
            if s is None:
                s = dict(conta=c, chave=(c, self.chave(v)), tit=v["titulo"], cid=v["cidade"], uf=v["uf"], data=base, valido=ate, situ="novo",
                         excl=False, marca=False, rasc=None, encerrada=None, visto=d, fonte=v["fonte"], url=v["link"], ident=v["ident"],
                         numero=v["numero"], nivel=v["nivel"], pontos=0, provas=[])
                self.sinais.append(s); conta_um("nova")
            elif s["excl"]:
                conta_um("sinal_excluido"); continue
            elif s["situ"] == "descartado":
                conta_um("sinal_descartado"); continue
            elif p and p["excl"]:         # não segura o sinal nem o reabre
                conta_um("prova_excluida"); continue
            elif s["encerrada"] is not None and d < s["encerrada"]:   # lote antigo não reabre
                conta_um("conhecida"); continue
            else:
                conta_um("conhecida")
                s["valido"], s["visto"] = max(s["valido"], ate), max(s["visto"], d)
                if ate >= hoje:           # volta a vigorar, e aonde o rascunho está
                    if s["situ"] == "expirado":
                        s["situ"] = "acompanhar" if s["marca"] else VOLTA[s["rasc"]]
                    s["marca"], s["encerrada"] = False, None
            if not self.prova(s, v["fonte"], v["link"]):
                s["provas"].append(dict(fonte=v["fonte"], url=v["link"], data=base, excl=False)); r["evidencias_novas"] += 1

        # a tela: o link de uma vaga vista na última leitura
        for s in self.sinais:
            if s["excl"] or s["situ"] == "descartado" or s["visto"] != d:
                continue
            boas = [p for p in s["provas"] if not p["excl"] and (s["conta"], p["url"]) in no_ar]
            if boas:
                p = min(boas, key=lambda p: (p["url"] != s["url"], -p["data"], s["provas"].index(p)))
                origens = no_ar[(s["conta"], p["url"])]
                o = next((o for o in origens if o[0] == s["ident"]), origens[0])
                if p["url"] != s["url"] or o[0] != s["ident"]:
                    s["fonte"], s["url"], s["ident"], s["numero"] = p["fonte"], p["url"], o[0], o[1]
        # a prova da tela foi excluída por uma pessoa e o lote não trouxe outra: o sinal não foi visto nesta leitura. Passa a
        # mostrar outra que siga guardada, de um endereço da conta; sem outra, encerra
        sem_prova, outra_prova = [], []
        for s in self.sinais:
            pt = self.prova(s, s["fonte"], s["url"])
            if not self.em_vigor(s) or not (pt and pt["excl"]):
                continue
            boas = [(p, l) for p in s["provas"] if not p["excl"] for l in self.enderecos(s["conta"], p["fonte"]) if pertence(p["fonte"], l["ident"], p["url"])]
            if boas:
                p, l = min(boas, key=lambda x: (-x[0]["data"], s["provas"].index(x[0]), -len(x[1]["ident"]), x[1]["ident"]))
                s["fonte"], s["url"], s["ident"] = p["fonte"], p["url"], l["ident"]
                s["numero"] = p["url"].rsplit("/", 1)[1] if p["fonte"] == SOL else None
                outra_prova.append(s)
            else:
                sem_prova.append(s)
        self.sem = [self.sinais.index(s) for s in sem_prova]

        # a leitura de cada endereço confirmado
        def leitura(l):
            k = next((x["situ"] for x in lote["leituras"] if x["fonte"] == l["fonte"] and x.get("ident") == l["ident"]), None) \
                or next((x["situ"] for x in lote["leituras"] if x["fonte"] == l["fonte"] and x.get("ident") is None), None)
            return k, k == "lida" and (l["fonte"], l["ident"]) not in ilegivel

        # o fim: não foi visto nesta leitura, e nada o segura. O que já encerrou não encerra de novo
        for s in self.sinais:
            if s["encerrada"] is not None:
                continue
            if any(s is x for x in sem_prova):
                r["sinais_encerrados"] += self.fim(s, d); continue
            if s["visto"] > d or (s["visto"] == d and not any(s is x for x in outra_prova)):
                continue                  # visto nesta leitura ou depois dela: um lote antigo não encerra
            segura = False
            for p in s["provas"]:
                if p["excl"] and (s["conta"], p["url"]) in no_ar:
                    continue              # a vaga da prova excluída está na lista: não segura
                for l in self.enderecos(s["conta"], p["fonte"]):
                    if pertence(p["fonte"], l["ident"], p["url"]) and not leitura(l)[1]:
                        segura = True
            if not segura:
                r["sinais_encerrados"] += self.fim(s, d)

        # os pontos: 15 na vaga de nível mais alto da conta
        for c in self.contas:
            vivos = [s for s in self.sinais if s["conta"] == c and self.em_vigor(s)]
            for i, s in enumerate(sorted(vivos, key=lambda s: (-s["nivel"], -s["data"], self.sinais.index(s)))):
                s["pontos"] = 15 if i == 0 else 0
        return r

    @staticmethod
    def chave(v):
        return (v["fonte"], v["ident"], v["numero"]) if v["numero"] else (v["fonte"], v["link"])

    def acha(self, c, v, d):
        """O sinal desta vaga: o que já é dela (chave ou link), mesmo excluído, antes do que tem o mesmo título e cidade; entre
        iguais, o que ela pode atualizar, o que guarda mais trabalho de uma pessoa, o que está em vigor e o mais antigo."""
        melhor = None
        for i, s in enumerate(self.sinais):
            if s["conta"] != c:
                continue
            p = self.prova(s, v["fonte"], v["link"])
            dela = s["chave"] == (c, self.chave(v)) or p is not None
            parecida = (s["tit"], s["cid"]) == (v["titulo"], v["cidade"]) and not (s["uf"] and v["uf"] and s["uf"] != v["uf"]) \
                and abs(s["data"] - (v["pub"] if v["pub"] is not None else d)) <= 90
            if dela or parecida:
                barrado = bool(p and p["excl"]) or s["situ"] == "descartado" or (s["encerrada"] is not None and d < s["encerrada"])
                ordem = (not dela, s["excl"], barrado, grau(s["situ"], s["marca"], s["rasc"]),
                         s["situ"] == "expirado" or s["valido"] < self.hoje, i)
                if melhor is None or ordem < melhor[0]:
                    melhor = (ordem, s, p)
        return (melhor[1], melhor[2]) if melhor else (None, None)

    def retrato(self):
        h = self.hoje
        return {"s": [[s["conta"], s["situ"], s["excl"], s["valido"] - h, s["visto"] - h, None if s["encerrada"] is None else s["encerrada"] - h,
                       s["marca"], s["url"], s["fonte"], s["ident"], s["numero"], s["pontos"], [[p["url"], p["excl"]] for p in s["provas"]], s["rasc"]]
                      for s in self.sinais]}


# --- o que vai para o banco ------------------------------------------------------------------------------------------

HOJE = "(now() at time zone 'America/Sao_Paulo')::date"
SINAL = "(select id from banco_central.sinais where codigo_sinal = 'S16' order by id offset {} limit 1)"
CONTA = "(select id from banco_central.empresas where nome = '{}')"
RETRATO = f"""select 'E ' || jsonb_build_object(
  's', (select coalesce(jsonb_agg(jsonb_build_array(c.nome, s.situacao, s.excluido_em is not null, s.valido_ate - {HOJE},
          (s.detalhes ->> 'ultima_vez_vista')::date - {HOJE}, (s.detalhes ->> 'encerrada_em')::date - {HOJE}, s.detalhes ? 'acompanhava',
          s.evidencia_url, s.fonte, s.detalhes ->> 'identificador', s.detalhes ->> 'numero', s.pontos::int,
          (select jsonb_agg(jsonb_build_array(x.url, x.excluido_em is not null) order by x.id) from banco_central.sinal_evidencias x where x.sinal_id = s.id),
          (select w.status || case when w.conferido_em is null then '' else ' conferido' end from banco_central.sinal_rascunhos w where w.sinal_id = s.id))
          order by s.id), '[]') from banco_central.sinais s join banco_central.empresas c on c.id = s.empresa_id where s.codigo_sinal = 'S16'))::text;
"""
PREPARO = """set timezone = 'America/Sao_Paulo';
begin;
insert into banco_central.empresas (chave, nome, icp) select 'nome:S16 ' || n, n, 'sim' from unnest(array['%s']) n;
""" % "', '".join(CONTAS)
PARADOS = "set local session_replication_role = replica;\n{}\nset local session_replication_role = origin;\n"


def dia_sql(mundo, dia):
    return f"({HOJE} - {mundo.hoje - dia})"


def lote_sql(mundo, lote):
    vagas = []
    for v in lote["vagas"]:
        j = dict(fonte=v["fonte"], identificador=v["ident"], empresa="Zeta Sem Conta", numero=v["numero"], cidade=v["cidade"], uf=v["uf"],
                 titulo=v["titulo"] + (" rh@exemplo.test" if v["tipo"] == "ilegivel" else ""), pais="PT" if v["tipo"] == "fora" else "BR",
                 link=v["link"], grupo="marketing", nivel=v["nivel"])
        pub = "null" if v["pub"] is None else f"to_jsonb({dia_sql(mundo, v['pub'])})"
        vagas.append(f"'{json.dumps(j, ensure_ascii=False)}'::jsonb || jsonb_build_object('publicada_em', {pub})")
    leituras = json.dumps([dict(fonte=x["fonte"], situacao=x["situ"], **({"identificador": x["ident"]} if x.get("ident") else {})) for x in lote["leituras"]])
    return (f"select 'R ' || (banco_central.s16_carga(jsonb_build_object('formato', 's16-1', 'regra', 's16-v1', 'lido_em', {dia_sql(mundo, lote['dia'])}, "
            f"'leituras', '{leituras}'::jsonb, 'vagas', jsonb_build_array({', '.join(vagas)}))) - 'carga_id')::text;\n")


def sorteia(rnd, passos, rot=None):
    """Devolve os passos da sequência: (nome, sql, retrato esperado, resultado esperado da carga, o lote). Com rot (outro
    gerador, para não mudar o que rnd sorteia), a sequência passa uma vez pelo roteiro da junção."""
    m, saida, anuncios = Mundo(), [], []
    for f, i in ENDERECOS:   # as vagas que existem: (fonte, endereço, número, link, título, cidade, uf, nível, publicada)
        for n in range(1, 4):
            link = f"https://{i}.vagas.solides.com.br/vaga/{n}" if f == SOL else f"https://{i}/vagas/{'abc'[n - 1]}" + ("", ".html", "/")[n - 1]
            anuncios.append(dict(fonte=f, ident=i, numero=str(n) if f == SOL else None, link=link, titulo=rnd.choice(TITULOS), cidade=rnd.choice(CIDADES),
                                 uf=rnd.choice(["PR", "PR", None]), nivel=rnd.randint(0, 9), pub=rnd.choice([None, *(m.hoje - rnd.randint(0, 80) for _ in range(5))])))

    def liga(conta, fonte, ident, situ="confirmada"):
        m.lig.append(dict(conta=conta, fonte=fonte, ident=ident, situ=situ, excl=False))
        quem = "null, null" if situ == "a_confirmar" else "'Pessoa Inventada', now()"
        return (f"insert into banco_central.s16_ligacoes (empresa_id, fonte, identificador, nome_na_fonte, situacao, decidida_por, decidida_em) "
                f"values ({CONTA.format(conta)}, '{fonte}', '{ident}', 'Nome Inventado', '{situ}', {quem});\n")

    saida.append(("preparo", "".join(liga(c, f, i) for c, (f, i) in zip(["Aurora Inventada", "Aurora Inventada", "Cintilante", "Grupo Boreal Metais",
                                                                          "Aurora Inventada", "Aurora Inventada", "Cintilante"], ENDERECOS) if rnd.random() < 0.8), m.retrato(), None, None))
    def dias(n):
        m.passa(n)
        return PARADOS.format(
                f"update banco_central.sinais set data = data - {n}, valido_ate = valido_ate - {n}, detalhes = detalhes || (select coalesce(jsonb_object_agg(k, ((detalhes ->> k)::date - {n})::text), '{{}}') "
                f"from unnest(array['primeira_vez_vista', 'ultima_vez_vista', 'encerrada_em']) k where detalhes ? k) where codigo_sinal = 'S16';\n"
                f"update banco_central.sinal_evidencias set data_lida = data_lida - {n};\nupdate banco_central.s16_leituras set lida_em = lida_em - {n}, ultima_lista_em = ultima_lista_em - {n};")

    def anota(nome, sql, res=None, lote=None):
        saida.append((nome, sql, copy.deepcopy(m.retrato()), res, None))
        if lote:   # o que a conferência direta precisa saber do lote: as vagas boas, de que conta, e se ele é de hoje
            boas = set()
            for v in lote["vagas"]:
                c = m.dona(v["fonte"], v["ident"])
                base = v["pub"]
                if v["tipo"] == "ok" and c and base is not None and 0 <= lote["dia"] - base <= 90 and min(lote["dia"] + 17, base + 90) >= m.hoje:
                    boas.add((c, v["link"]))
            saida[-1] = (*saida[-1][:4], dict(hoje=lote["dia"] == m.hoje, boas=sorted(boas), atras=m.hoje - lote["dia"], sem=list(m.sem),
                                              no_ar=sorted([c, k] for c, k in m.no_ar)))

    def so_o_endereco(f, i, atras=0):
        """Uma leitura completa, de hoje ou de dias atrás, só com as vagas deste endereço."""
        lote = dict(dia=m.hoje - atras, leituras=[dict(fonte=f, situ="lida")],
                    vagas=[dict(a, tipo="ok", n=n) for n, a in enumerate(a for a in anuncios if (a["fonte"], a["ident"]) == (f, i))])
        sql = lote_sql(m, lote)
        anota(f"roteiro: carga de {atras} dia(s) atrás só com {i}", sql, m.carga(lote), lote)

    def trabalho(k, para):
        """Uma pessoa trabalhou no sinal k: a decisão, ou o rascunho (de verdade ele entra pelas funções do S01)."""
        s = m.sinais[k]
        texto = next((r for r, situ in VOLTA.items() if r and situ == para), None)
        s["situ"], s["rasc"] = para, texto or s["rasc"]
        rasc = ""
        if texto:
            leu = "'Pessoa Inventada', now()" if texto != "pendente" else "null, null"
            conferiu = "'Outra Inventada', now()" if texto == "aprovado conferido" else "null, null"
            rasc = (f"insert into banco_central.sinal_rascunhos (sinal_id, canal, assunto, texto, status, revisado_por, revisado_em, conferido_por, conferido_em) "
                    f"values ({SINAL.format(k)}, 'email', 'Teste', 'Texto inventado.', '{texto.split()[0]}', {leu}, {conferiu});\n")
        anota(f"roteiro: sinal {k}: {para}", PARADOS.format(rasc + f"update banco_central.sinais set situacao = '{para}', motivo_descarte = null where id = {SINAL.format(k)};"))

    def roteiro():
        """Devolve False enquanto não houver um sinal que sirva. Só na Sólides, onde cada vaga tem um endereço só."""
        if len(m.contas) < 3:
            return True   # as contas já foram juntadas pelo sorteio
        serve = [(k, s) for k, s in enumerate(m.sinais) if s["fonte"] == SOL and s["situ"] == "novo" and m.em_vigor(s)
                 and m.dona(SOL, s["ident"]) == s["conta"] and any(not p["excl"] for p in s["provas"])]
        if not serve:
            return False
        k, s = rot.choice(serve)
        a, i = s["conta"], s["ident"]
        outras = [c for c in m.contas if c != a and not any((l["conta"], l["fonte"], l["ident"]) == (c, SOL, i) and not l["excl"] for l in m.lig)]
        if not outras:
            return False
        b = rot.choice(outras)
        atrasado = rot.random() < 0.3   # a outra conta lê a vaga num lote de 2 dias atrás, e depois da junção chega o de ontem
        if rot.random() < 0.8:
            trabalho(k, rot.choice(["acompanhar", "enviado", "aprovado", "aprovado", "em_revisao", "rascunho"]))
        n = next(n for n, l in enumerate(m.lig) if (l["conta"], l["fonte"], l["ident"]) == (a, SOL, i) and l["situ"] == "confirmada" and not l["excl"])
        if rot.random() < 0.7:
            m.decide(n, "recusada")
            anota(f"roteiro: ligação {n} ({i}): recusada",
                  f"select banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes order by id offset {n} limit 1), 'recusada', 'Pessoa Inventada') \\g /dev/null\n")
        else:                           # sem recusa, o sinal só sai de vigor numa leitura mais nova: a outra conta lê no mesmo dia
            m.lig[n]["excl"] = True
            anota(f"roteiro: uma pessoa exclui a ligação {n} ({i})", f"delete from banco_central.s16_ligacoes where id = (select id from banco_central.s16_ligacoes order by id offset {n} limit 1);\n")
        anota(f"roteiro: ligação nova de {b} com {i}: confirmada", liga(b, SOL, i))
        so_o_endereco(SOL, i, 2 if atrasado else 0)   # a outra conta ganha o sinal novo da mesma vaga
        links = {p["url"] for p in s["provas"] if not p["excl"]}
        novos = [j for j, x in enumerate(m.sinais) if x["conta"] == b and x["situ"] == "novo" and m.em_vigor(x) and any(p["url"] in links and not p["excl"] for p in x["provas"])]
        if novos and rot.random() < 0.5:
            trabalho(novos[0], rot.choice(["acompanhar", "enviado", "aprovado", "em_revisao", "rascunho", "rascunho"]))
        if not atrasado and rot.random() < 0.6:
            n = rot.choice([1, 1, 2])
            anota(f"roteiro: passam {n} dia(s)", dias(n))
        fica, sai = rot.sample([a, b], 2)
        m.junta(fica, sai)
        anota(f"roteiro: {sai} é juntada a {fica}",
              f"select banco_central.juntar_empresas({CONTA.format(fica)}, {CONTA.format(sai)}, 'é a mesma', 'Pessoa Inventada') \\g /dev/null\n")
        if atrasado:
            so_o_endereco(SOL, i, 1)
        so_o_endereco(SOL, i)   # a vaga volta: é do sinal que guarda o trabalho de uma pessoa
        return True

    feito = rot is None
    while len(saida) <= passos:
        if not feito and len(saida) > passos // 4:
            feito = roteiro()
            if feito:
                continue
        x, sql, res, lote = rnd.random(), None, None, None
        if x < 0.48:
            dia = m.hoje - rnd.choice([0, 0, 0, 0, 0, 1, 2, 6])
            vagas, leituras = [], []
            for a in anuncios:
                if rnd.random() < 0.55:
                    tipo = rnd.choice(["ok"] * 12 + ["ilegivel", "fora", "futuro"])
                    ident = a["ident"]
                    if a["fonte"] == SITE and "sitiozz" in ident and rnd.random() < 0.4:   # o subdomínio também vem pelo domínio
                        ident = rnd.choice(["sitiozz.com.br", "vagas.sitiozz.com.br"]) if "vagas." in a["link"] else ident
                    pub = dia + 1 if tipo == "futuro" else a["pub"]
                    vagas.append(dict(a, ident=ident, tipo="ok" if tipo == "futuro" else tipo, pub=pub))
                    if a["fonte"] == SITE and "vagas." in a["link"] and rnd.random() < 0.15:  # e às vezes pelos dois
                        vagas.append(dict(vagas[-1], ident="sitiozz.com.br" if ident.startswith("vagas.") else "vagas.sitiozz.com.br"))
            for f in (SOL, SITE):
                if rnd.random() < 0.85:
                    leituras.append(dict(fonte=f, situ=rnd.choice(["lida"] * 6 + ["falhou", "recusou"])))
                    if leituras[-1]["situ"] == "lida":   # fonte lida por inteiro tem ao menos uma vaga, como a busca de verdade
                        vagas.append(dict(fonte=f, ident="zeta-qualquer" if f == SOL else "zeta-inv.com.br", numero="1" if f == SOL else None, titulo="Redator",
                                          cidade="Curitiba", uf="PR", nivel=3, pub=dia, tipo="ok",
                                          link="https://zeta-qualquer.vagas.solides.com.br/vaga/1" if f == SOL else "https://zeta-inv.com.br/v/1"))
                for g, i in ENDERECOS:
                    if g == f and rnd.random() < 0.12:
                        leituras.append(dict(fonte=f, ident=i, situ=rnd.choice(["lida", "lida", "falhou", "recusou"])))
            if not leituras:
                continue
            rnd.shuffle(vagas)
            lote = dict(dia=dia, leituras=leituras, vagas=[dict(v, n=n) for n, v in enumerate(vagas)])
            sql = lote_sql(m, lote)
            res = m.carga(lote)
            nome = f"carga de {m.hoje - dia} dia(s) atrás, {len(vagas)} vagas"
        elif x < 0.62:
            n = rnd.choice([1, 1, 2, 3, 7, 7, 7, 14, 20])
            nome, sql = f"passam {n} dia(s)", dias(n)
        elif x < 0.70 and m.sinais:
            k = rnd.randrange(len(m.sinais)); s = m.sinais[k]; j = rnd.randrange(len(s["provas"]))
            if s["provas"][j]["excl"]:
                continue
            s["provas"][j]["excl"] = True
            nome, sql = f"uma pessoa exclui a prova {j} do sinal {k}", f"delete from banco_central.sinal_evidencias where id = (select id from banco_central.sinal_evidencias where sinal_id = {SINAL.format(k)} order by id offset {j} limit 1);\n"
        elif x < 0.79:
            livres = [(c, f, i) for c in m.contas for f, i in ENDERECOS if not any((l["conta"], l["fonte"], l["ident"]) == (c, f, i) and not l["excl"] for l in m.lig)]
            if rnd.random() < 0.3 and livres:
                c, f, i = rnd.choice(livres)
                situ = "confirmada" if m.dona(f, i) is None and rnd.random() < 0.6 else "a_confirmar"
                nome, sql = f"ligação nova de {c} com {i}: {situ}", liga(c, f, i, situ)
            elif m.lig:
                k = rnd.randrange(len(m.lig)); l = m.lig[k]
                decisao = rnd.choice(["confirmada", "recusada"])
                if l["excl"] or (decisao == "confirmada" and m.dona(l["fonte"], l["ident"]) not in (None, l["conta"])) or \
                        (decisao == "confirmada" and m.dona(l["fonte"], l["ident"]) == l["conta"] and l["situ"] != "confirmada"):
                    continue
                m.decide(k, decisao)
                nome, sql = f"ligação {k} ({l['ident']}): {decisao}", f"select banco_central.s16_decide_ligacao((select id from banco_central.s16_ligacoes order by id offset {k} limit 1), '{decisao}', 'Pessoa Inventada') \\g /dev/null\n"
            else:
                continue
        elif x < 0.87:
            m.expira(); nome, sql = "a rotina vence os sinais", "select banco_central.sinais_expira() \\g /dev/null\n"
        elif x < 0.97 and m.sinais:
            k = rnd.randrange(len(m.sinais)); s = m.sinais[k]
            para = rnd.choice(["acompanhar"] * 4 + ["enviado"] * 3 + ["descartado"] * 2 + ["excluído"])
            if s["excl"] or s["situ"] in ("descartado", "expirado") or (para == "acompanhar" and s["situ"] != "novo"):
                continue
            nome = f"sinal {k}: {para}"
            if para == "excluído":
                s["excl"], sql = True, f"delete from banco_central.sinais where id = {SINAL.format(k)};\n"
            else:
                s["situ"] = para
                sql = PARADOS.format(f"update banco_central.sinais set situacao = '{para}', motivo_descarte = {'null' if para != 'descartado' else chr(39) + 'não serve' + chr(39)} where id = {SINAL.format(k)};")
        elif x < 0.985 and len(m.contas) == 3:
            fica, sai = rnd.sample(m.contas, 2)
            m.junta(fica, sai)
            nome, sql = f"{sai} é juntada a {fica}", f"select banco_central.juntar_empresas({CONTA.format(fica)}, {CONTA.format(sai)}, 'é a mesma', 'Pessoa Inventada') \\g /dev/null\n"
        elif m.lig:
            k = rnd.randrange(len(m.lig))
            if m.lig[k]["excl"]:
                continue
            m.lig[k]["excl"] = True
            nome, sql = f"uma pessoa exclui a ligação {k}", f"delete from banco_central.s16_ligacoes where id = (select id from banco_central.s16_ligacoes order by id offset {k} limit 1);\n"
        else:
            continue
        anota(nome, sql, res, lote)
        if lote and rnd.random() < 0.15:   # o mesmo lote logo em seguida
            res = m.carga(lote)
            saida.append(("o mesmo lote de novo", sql, copy.deepcopy(m.retrato()), res, saida[-1][4]))
    return saida


def confere(seq, texto):
    """Compara o que o banco devolveu com o modelo, passo a passo. Devolve a primeira divergência, ou None."""
    linhas = [l for l in texto.splitlines() if l[:2] in ("E ", "R ")]
    antes, i = None, 0
    for nome, _sql, esperado, res, lote in seq:
        if res is not None:
            if i >= len(linhas) or linhas[i][:2] != "R ":
                return f"{nome}: a carga não devolveu resultado"
            veio = json.loads(linhas[i][2:]); i += 1
            if veio != res:
                return f"{nome}: resultado da carga\n  banco:  {json.dumps(veio, sort_keys=True)}\n  modelo: {json.dumps(res, sort_keys=True)}"
        if i >= len(linhas) or linhas[i][:2] != "E ":
            return f"{nome}: o banco parou aqui"
        veio = json.loads(linhas[i][2:]); i += 1
        esperado = json.loads(json.dumps(esperado))
        if veio != esperado:
            for a, b in zip(veio["s"] + [None] * 99, esperado["s"] + [None] * 99):
                if a != b:
                    return f"{nome}: sinal\n  banco:  {json.dumps(a, ensure_ascii=False)}\n  modelo: {json.dumps(b, ensure_ascii=False)}"
        if res is not None:
            def vigor(s):
                return not s[2] and s[1] not in ("descartado", "expirado") and s[3] >= 0
            for s in veio["s"]:   # I1
                if vigor(s) and [s[7], True] in (s[12] or []) and [s[7], False] not in (s[12] or []):
                    return f"{nome}: I1, sinal em vigor com link de prova excluída na tela: {json.dumps(s, ensure_ascii=False)}"
            if lote["hoje"] and antes is not None:   # I7
                for c, link in lote["boas"]:
                    tinha = min((grau(s[1], s[6], s[13]) for s in antes["s"] if s[0] == c and not s[2] and s[1] != "descartado" and [link, False] in (s[12] or [])), default=9)
                    tem = min((grau(s[1], s[6], s[13]) for s in veio["s"] if s[0] == c and not s[2] and s[1] not in ("descartado", "expirado") and s[3] >= 0 and s[4] == 0
                               and [link, False] in (s[12] or [])), default=99)
                    if tinha < 9 and tem > tinha:
                        return f"{nome}: I7, a vaga {link} da conta {c} não foi para o sinal que guarda mais trabalho de uma pessoa (grau {tinha}, ficou {tem})"
            if antes is not None:   # I2
                for c, link in lote["boas"]:
                    tinha = any(vigor(s) and s[0] == c and [link, False] in (s[12] or []) for s in antes["s"])
                    tem = any(vigor(s) and s[0] == c and [link, False] in (s[12] or []) for s in veio["s"])
                    if tinha and not tem:
                        return f"{nome}: I2, a conta {c} perdeu o sinal em vigor da vaga {link}, que veio no lote"
            for k, (a, b) in enumerate(zip(antes["s"] if antes else [], veio["s"])):
                if vigor(a) and not vigor(b) and a[4] > -lote["atras"] and k not in lote["sem"]:   # I4
                    return f"{nome}: I4, lote antigo tirou de vigor um sinal visto depois dele: {json.dumps(a, ensure_ascii=False)}"
                if (a[1] in ("enviado", "descartado") and b[1] != a[1]) or (a[2] and not b[2]):   # I5
                    return f"{nome}: I5, a carga mudou a decisão de uma pessoa: {json.dumps([a, b], ensure_ascii=False)}"
                if not vigor(a) and vigor(b) and not any([b[0], k] in lote["no_ar"] and not x for k, x in (b[12] or [])):   # I6
                    return f"{nome}: I6, voltou a vigorar sem a prova viva de uma vaga do lote: {json.dumps([a, b], ensure_ascii=False)}"
            if nome == "o mesmo lote de novo" and antes != veio:   # I3
                dif = next(([a, b] for a, b in zip(antes["s"], veio["s"]) if a != b), None)
                return f"{nome}: I3, a repetição mudou o banco: {json.dumps(dif, ensure_ascii=False)}"
        antes = veio
    return None


def roda(k, seq, migracao):
    b = f"sorteio_{k}"
    partes = [f"drop database if exists {b} (force);\ndrop role if exists s16_captura;\ncreate database {b} template s01_teste_base;\n\\c {b}\n{migracao}\n", PREPARO]
    for _nome, sql, _esp, _res, _lote in seq:
        partes.append(sql + RETRATO)
    partes.append(f"rollback;\n\\c postgres\ndrop database {b} (force);\n")
    r = e.psql(ensaio.papel_do_banco("".join(partes), b), "postgres", "-At")
    falha = confere(seq, r.stdout)
    if falha and r.returncode != 0:
        falha += "\n  psql: " + (r.stderr or "")[-600:].strip()
    return falha


def main():
    n, passos, semente = (int(x) for x in (sys.argv[1:] + ["40", "30", "1"][len(sys.argv) - 1:])[:3])
    # uma em cada três passa pelo roteiro da junção; as outras são as mesmas de antes dele existir
    seqs = [sorteia(random.Random(semente * 100003 + k), passos, random.Random(semente * 7919 + k) if k % 3 == 0 else None) for k in range(n)]
    ja_no_ar = os.environ.get("SORTEIO_NOME")
    try:
        if ja_no_ar:
            e.NOME = ja_no_ar
        else:
            e.NOME, e.arvore = f"s16-sorteio-{os.getpid()}", ensaio.arvore
            e.subir()
        with ThreadPoolExecutor(4) as fila:
            falhas = list(fila.map(lambda x: roda(x[0], x[1], ensaio.MIGRACOES), enumerate(seqs)))
        cargas = sum(1 for s in seqs for p in s if p[3] is not None)
        for k, f in enumerate(falhas):
            if f:
                print(f"  sequência {k} (semente {semente}): {f}")
        ruins = sum(1 for f in falhas if f)
        print(f"sorteio do S16: {n - ruins} de {n} sequências sem divergência ({sum(len(s) - 1 for s in seqs)} passos, {cargas} cargas)")
        return 0 if ruins == 0 else 1
    finally:
        if not ja_no_ar:
            e.descer()


if __name__ == "__main__":
    sys.exit(main())
