"""O relatório do painel para o cliente (MOT-429): o bloco ``relatorio`` do JSON do painel.

O cliente não entra no SaaS. Um membro do time abre a tela de relatório do app, salva o PDF e o atendimento o manda
junto do relatório mensal de PR. Decisões do Felipe de 17/12/2026, no desenho do MOT-429 (vault-motim, ``Produto/``):

- recorte fixo: as últimas 4 semanas, nas perguntas que não citam a marca, com as IAs somadas e uma linha por IA;
- seções 1 (presença), 2 (evolução), 4 (concorrentes), 6 (matérias) e 7 (confiança);
- o concorrente do pool aparece como qualquer concorrente; nenhuma outra marca entra.

O bloco é montado por lista do que entra, nunca por lista do que sai: um campo novo do painel não chega ao cliente
sem passar por aqui. Fica de fora tudo o que não está nas funções abaixo, por exemplo:

- as perguntas e as respostas inteiras das IAs, as consultas e as fontes brutas (seções 3 e 5);
- a saúde da coleta, com custo e tokens, os parâmetros, o aviso interno e os domínios da marca;
- caminho de arquivo e qualquer texto que mande o leitor para uma parte da tela que o PDF não tem.

Todo texto sai daqui, já com o número escrito (regra de 16/12/2026): a tela do app só desenha. Os números crus que
vão junto servem aos gráficos e às tabelas, formatados pelas mesmas funções do app.
"""

from __future__ import annotations

from motim_crawler.geo import painel_leitura as pl
from motim_crawler.geo.painel_leitura import TextoDaMarca

VERSAO_RELATORIO = 1
JANELA = "4sem"
FILTRO = "sem_marca"
SOMA = "soma"
SECOES = ("presenca", "evolucao", "concorrentes", "materias", "confianca")
# Seções cujo parágrafo de apoio se sustenta no papel. Os das matérias e da confiança apontam para partes da tela
# ("cada ponto", "confira aqui") e ficam de fora.
SECOES_COM_APOIO = ("presenca", "evolucao", "concorrentes")
METRICAS = ("mencionada", "nas_fontes", "citada", "link_pr")
GLOSSARIO = ("Resposta válida", "Presença no texto", "Site consultado", "Site citado", "Com matéria de PR",
             "Fatia de menções", "Faixa provável", "Força do sinal", "Mudança no período", "Média de 5 dias")
CAMPOS_DO_INTERVALO = ("est", "baixo", "alto", "x", "n")
CAMPOS_DA_MATERIA = ("veiculo", "tipo", "publicado", "titulo", "url")


def _intervalo(iv: dict | None) -> dict | None:
    if not isinstance(iv, dict):
        return None
    return {k: iv.get(k) for k in CAMPOS_DO_INTERVALO}


def _comparacao(c: dict | None) -> dict | None:
    if not isinstance(c, dict):
        return None
    anterior = c.get("anterior") if isinstance(c.get("anterior"), dict) else {}
    return {"est": c.get("est"), "baixo": c.get("baixo"), "alto": c.get("alto"),
            "significativa": bool(c.get("significativa")), "direcao": c.get("direcao"),
            "anterior": anterior.get("taxa")}


def _ias(dados: dict) -> list[str]:
    return [*dados["motores"], SOMA]


def _presenca(dados: dict) -> dict:
    saida = {}
    for motor in _ias(dados):
        vg = dados["visao_geral"][JANELA][FILTRO][motor]
        metricas = vg.get("metricas", {})
        comparacao = vg.get("comparacao") or {}
        saida[motor] = {
            "respostas": vg["respostas"], "recusadas": vg["recusadas"],
            "sem_medida": [m for m in vg.get("sem_medida", []) if m in METRICAS],
            "metricas": {m: _intervalo(metricas.get(m)) for m in METRICAS if m in metricas},
            "comparacao": {m: _comparacao(comparacao.get(m)) for m in METRICAS if m in comparacao},
        }
    return saida


def _evolucao(dados: dict) -> dict:
    """A série diária das 4 semanas e das 4 anteriores, para o gráfico mostrar a comparação da frase."""
    janela = dados["janelas"][JANELA]
    dias = set(janela["anteriores"]) | set(janela["dias"])
    metricas = [m for m in dados.get("metricas_evolucao", []) if m in METRICAS]
    saida = {"metricas": metricas, "inicio_do_periodo": janela["dias"][0] if janela["dias"] else None, "ias": {}}
    for motor in dados["motores"]:
        serie = dados["evolucao"][FILTRO].get(motor)
        if not serie:
            continue
        pontos = []
        for i, p in enumerate(serie["pontos"]):
            if p["dia"] not in dias:
                continue
            ponto = {"dia": p["dia"], "n": p["n"]}
            for m in metricas:
                media = serie["medias"].get(m, [])
                ponto[m] = {"valor": p.get(m), "media": media[i] if i < len(media) else None}
            pontos.append(ponto)
        saida["ias"][motor] = pontos
    return saida


def _concorrentes(dados: dict) -> dict:
    """Só a marca e os concorrentes do pool dela: nenhum outro nome entra, venha de onde vier."""
    permitidos = {dados["marca"]["nome"], *dados["marca"]["concorrentes"]}
    saida = {}
    for motor in _ias(dados):
        bloco = dados["concorrentes"][JANELA][FILTRO][motor]
        marcas = []
        for m in bloco.get("marcas", []):
            if m.get("nome") not in permitidos or m.get("papel") not in ("marca", "concorrente"):
                continue
            if m["papel"] == "marca" and m["nome"] != dados["marca"]["nome"]:
                continue
            marcas.append({"nome": m["nome"], "papel": m["papel"], "aparicoes": m["aparicoes"],
                           "fatia_de_mencoes": _intervalo(m.get("fatia_de_mencoes"))})
        saida[motor] = {"respostas": bloco["respostas"], "aparicoes_total": bloco["aparicoes_total"],
                        "marcas": marcas}
    return saida


def _materias(dados: dict) -> dict:
    """As matérias de PR da marca que alguma IA leu no recorte, renumeradas, e o uso delas em cada IA."""
    materias = dados.get("materias") or {}
    cadastro = materias.get("cadastro") or []
    recortes = (materias.get("recortes") or {}).get(JANELA, {}).get(FILTRO, {})
    usadas = sorted({u[0] for r in recortes.values() if isinstance(r, dict) for u in r.get("usos", [])
                     if 0 <= u[0] < len(cadastro)}, key=lambda i: (cadastro[i]["publicado"], i))
    novo = {antigo: i for i, antigo in enumerate(usadas)}
    lista = [{k: cadastro[i].get(k) for k in CAMPOS_DA_MATERIA} for i in usadas]
    por_ia = {}
    for motor in _ias(dados):
        r = recortes.get(motor)
        if not isinstance(r, dict):
            continue
        if r.get("sem_medida"):
            por_ia[motor] = {"sem_medida": True}
            continue
        por_ia[motor] = {"respostas": r["respostas"], "lidas": r["lidas"], "citadas": r["citadas"],
                         "usos": [{"materia": novo[u[0]], "respostas": u[1], "citada": bool(u[2]), "ias": list(u[3])}
                                  for u in r.get("usos", []) if u[0] in novo]}
    return {"cadastradas": len(cadastro), "lista": lista, "por_ia": por_ia}


def _confianca(dados: dict) -> dict:
    """O que a coleta entregou no recorte, sem custo nem tokens, e os limites do método."""
    coleta = dados["leitura"][JANELA][FILTRO][SOMA]["coleta"]
    return {"esperadas": coleta["esperadas"], "recebidas": coleta["recebidas"], "faltas": coleta["faltas"],
            "rodadas": len(dados["janelas"][JANELA]["dias"])}


def _ddmmaaaa(dia: str) -> str:
    return f"{dia[8:10]}/{dia[5:7]}/{dia[0:4]}"


def _sinal(s: dict) -> dict:
    return {"nivel": s["nivel"], "rotulo": s["rotulo"], "barras": s["barras"], "texto": s["texto"]}


def _secao(leitura: dict, secao: str) -> dict:
    s = leitura["secoes"][secao]
    saida = {"resposta": s["resposta"], "sinal": _sinal(s["sinal"])}
    if secao in SECOES_COM_APOIO:
        saida["apoio"] = s["apoio"]
    return saida


def textos_do_relatorio(dados: dict, t: TextoDaMarca) -> dict:
    """Todas as frases do relatório, prontas. Nenhuma tem marcador: o recorte é fixo e o número já vem escrito."""
    janela = dados["janelas"][JANELA]
    dias, anteriores = janela["dias"], janela["anteriores"]
    leitura = dados["leitura"][JANELA][FILTRO]
    perguntas = pl.perguntas_da_pagina(t)
    filtros = dados["textos"]["filtros"]
    n_perguntas = dados["saude"]["esperadas_por_motor"]
    ias_a = pl.lista([pl.ia(m, "a") for m in dados["motores"]])
    periodo = (f"De {_ddmmaaaa(dias[0])} a {_ddmmaaaa(dias[-1])}, {pl.plural(len(dias), 'dia', 'dias')} de coleta"
               if dias else "Sem coleta no período")
    anterior = (f"Comparado com as 4 semanas anteriores, de {_ddmmaaaa(anteriores[0])} a {_ddmmaaaa(anteriores[-1])}."
                if anteriores else "Ainda não há 4 semanas anteriores para comparar.")
    marca_na_capa = "MOTIM" if t.nome.upper() == "MOTIM" else f"MOTIM + {t.nome}"
    metricas_pagina = dados["textos"]["pagina"]["presenca"]["metricas"]
    secoes = {s: {"titulo": perguntas[s], **_secao(leitura[SOMA], s)} for s in SECOES}
    secoes["presenca"]["por_ia"] = {m: _secao(leitura[m], "presenca") for m in dados["motores"]}
    secoes["evolucao"]["por_ia"] = {m: _secao(leitura[m], "evolucao") for m in dados["motores"]}
    if not dados.get("links_cadastrados"):
        secoes["materias"]["resposta"] = f"{t.Sujeito} ainda não tem matérias de PR cadastradas para medir."
    return {
        "titulo": "Presença em IA",
        "marca": marca_na_capa,
        "periodo": periodo,
        "rodada": f"Última rodada: {_ddmmaaaa(dias[-1])}" if dias else "",
        "recorte": f"Nas perguntas {filtros[FILTRO]}, com as IAs somadas e uma linha por IA. {anterior}",
        "metodo": (f"Todo dia útil, as mesmas {n_perguntas} perguntas vão {ias_a}, com a busca na web ligada. A MOTIM "
                   f"conta em quantas respostas {t.sujeito} aparece, que sites a IA leu e quais ela citou."),
        "por_que_o_recorte": (f"Quando a pergunta não cita {t.sujeito}, é a IA que decide de quem lembrar. É a "
                              "medida mais próxima de como alguém que ainda não conhece a marca a encontra."),
        "incerteza": ("Cada número vem com a faixa provável, de 95%. Quando a faixa da mudança passa por zero, a "
                      "variação cabe na oscilação normal e não é lida como mudança."),
        "ias": {m: pl.ia(m) for m in dados["motores"]} | {SOMA: "Somadas"},
        "metricas": {m: {"nome": metricas_pagina[m]["nome"], "definicao": metricas_pagina[m]["definicao"]}
                     for m in METRICAS if m in metricas_pagina},
        "secoes": secoes,
        "limites": list(dados.get("limites", [])),
        "glossario": [{"termo": g["termo"], "definicao": g["definicao"]} for g in dados.get("glossario", [])
                      if g.get("termo") in GLOSSARIO],
        "rodape": f"Medido pela MOTIM. Relatório gerado em {_ddmmaaaa(dados['gerado_em'][:10])}.",
    }


def montar_relatorio(dados: dict, t: TextoDaMarca) -> dict:
    """O bloco ``relatorio``: só o que pode ir ao cliente, no recorte fixo. ``dados`` já tem ``textos`` e ``leitura``."""
    return {
        "versao": VERSAO_RELATORIO,
        "recorte": {"janela": JANELA, "filtro": FILTRO},
        "marca": dados["marca"]["nome"],
        "motores": list(dados["motores"]),
        "dias": list(dados["janelas"][JANELA]["dias"]),
        "presenca": _presenca(dados),
        "evolucao": _evolucao(dados),
        "concorrentes": _concorrentes(dados),
        "materias": _materias(dados),
        "confianca": _confianca(dados),
        "textos": textos_do_relatorio(dados, t),
    }
