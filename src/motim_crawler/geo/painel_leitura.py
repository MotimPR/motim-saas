"""A leitura do painel de GEO: as frases de resposta e a força do sinal, por regra fixa, sem modelo de linguagem.

A página responde a sete perguntas de um assessor de imprensa. Para cada recorte (período, grupo de perguntas e
IA), ``montar_leitura`` escreve a resposta em uma frase, a força do sinal e um parágrafo de apoio, só a partir da
estatística que ``painel.montar_dados`` já calculou (Wilson, bootstrap por pergunta, diferença pareada). Toda regra
está aqui, em funções puras sobre o dicionário de dados, para ser testada uma a uma.

Força do sinal (decisão do Felipe, 16/12/2026), a margem é a maior distância entre a estimativa e a ponta da faixa
de 95%:

- firme: margem de até 8 pontos e 10 rodadas ou mais;
- indicativo: margem de até 15 pontos e 5 rodadas ou mais;
- cedo para dizer: o resto;
- sem dado: nenhuma resposta válida no recorte.

O texto que leva o nome da marca sai de ``TextoDaMarca``, lido de ``config/geo/painel/<marca>.toml`` quando o
arquivo existe (artigo e categoria); sem ele, o texto é neutro ("a marca X", "marcas acompanhadas"). O pool não
ganha campo novo: ele guarda as perguntas e as marcas procuradas, e o texto da página tem arquivo próprio.
"""

from __future__ import annotations

import math
import tomllib
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path

from motim_crawler.geo.log_publico import motivo_ilegivel

FIRME_MARGEM = 0.08
FIRME_RODADAS = 10
INDICATIVO_MARGEM = 0.15
INDICATIVO_RODADAS = 5
TOLERANCIA = 1e-9
FALTA_ACEITAVEL = 0.02   # até 2% de respostas faltando, a coleta conta como completa
FALTA_TOLERAVEL = 0.10   # até 10%, os números valem com cuidado
SEM_TIPO_ALTO = 0.30     # acima disso, a divisão por tipo de site é provisória
TOP_SITES = 10

JANELAS = ("ultima", "4sem", "tudo")
FILTROS = ("sem_marca", "com_marca", "todas")
SOMA = "soma"
METRICA_PR = "link_pr"

IAS = {"chatgpt": ("ChatGPT", "o"), "claude": ("Claude", "o"), "gemini": ("Gemini", "o"),
       "perplexity": ("Perplexity", "a")}

# Tipo de site: nome na lista, e a forma com preposição para a frase ("Principalmente de listas e rankings").
TIPOS = {
    "site_proprio": ("Site da marca", "do site da marca"),
    "concorrente": ("Sites de concorrentes", "de sites de concorrentes"),
    "jornalismo": ("Imprensa", "da imprensa"),
    "sala_de_imprensa": ("Salas de imprensa e releases", "de salas de imprensa e releases"),
    "lista_ranking": ("Listas e rankings", "de listas e rankings"),
    "reputacao": ("Sites de avaliação", "de sites de avaliação"),
    "enciclopedia": ("Enciclopédias", "de enciclopédias"),
    "forum": ("Fóruns e comunidades", "de fóruns e comunidades"),
    "video": ("Vídeo", "de vídeos"),
    "rede_social": ("Redes sociais", "de redes sociais"),
    "governo_academia": ("Governo e universidades", "de sites de governo e de universidades"),
    "agencia": ("Agências de comunicação", "de sites de agências de comunicação"),
    "agencia_marketing": ("Agências de marketing", "de sites de agências de marketing"),
    "ferramenta": ("Ferramentas e plataformas", "de sites de ferramentas e plataformas"),
    "associacao": ("Associações do setor", "de sites de associações do setor"),
    "nao_classificado": ("Ainda sem tipo", "de sites ainda sem tipo"),
    "sem_dominio": ("Sem endereço legível", "de fontes sem endereço legível"),
}
SEM_TIPO = ("nao_classificado", "sem_dominio")


class ErroTextoDaMarca(ValueError):
    """Arquivo de texto da marca fora do formato."""


# --------------------------------------------------------------------------- texto da marca


@dataclass(frozen=True)
class TextoDaMarca:
    nome: str
    artigo: str = "a"                 # artigo da marca: "a MOTIM", "o Itaú"
    neutro: bool = True               # sem arquivo: "a marca X"
    categoria: str = "marca"          # singular: "agência"
    categoria_plural: str = "marcas"  # plural: "agências"
    artigo_categoria: str = "a"       # gênero da categoria, para o ordinal: "a 3ª agência", "o 3º banco"

    @property
    def nome_na_frase(self) -> str:
        return f"marca {self.nome}" if self.neutro else self.nome

    @property
    def artigo_frase(self) -> str:
        return "a" if self.neutro else self.artigo

    @property
    def sujeito(self) -> str:
        return f"{self.artigo_frase} {self.nome_na_frase}"

    @property
    def Sujeito(self) -> str:
        return self.sujeito[0].upper() + self.sujeito[1:]

    @property
    def de(self) -> str:
        return f"d{self.artigo_frase} {self.nome_na_frase}"

    @property
    def em(self) -> str:
        return f"n{self.artigo_frase} {self.nome_na_frase}"

    @property
    def pronome(self) -> str:
        return "ela" if self.artigo_frase == "a" else "ele"

    @property
    def dela(self) -> str:
        return "dela" if self.artigo_frase == "a" else "dele"

    def ordinal(self, posicao: int) -> str:
        return f"{self.artigo_categoria} {posicao}{'ª' if self.artigo_categoria == 'a' else 'º'}"

    def como_dict(self) -> dict:
        return {"nome": self.nome, "sujeito": self.sujeito, "Sujeito": self.Sujeito, "de": self.de, "em": self.em,
                "pronome": self.pronome, "dela": self.dela, "categoria": self.categoria,
                "categoria_plural": self.categoria_plural, "neutro": self.neutro}


def carregar_texto_da_marca(caminho: Path | str, nome: str, no_log: str | None = None) -> TextoDaMarca:
    """O texto da marca. Arquivo ausente: texto neutro. Arquivo fora do formato: erro, para não sair frase errada.

    ``no_log`` é como as mensagens chamam o arquivo (padrão: o nome dele). O monitor, de log público, passa a posição da
    marca, porque o nome do arquivo é o dela.
    """
    destino = Path(caminho)
    no_log = no_log or destino.name
    try:
        dados = tomllib.loads(destino.read_bytes().decode("utf-8"))
    except FileNotFoundError:
        return TextoDaMarca(nome)
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroTextoDaMarca(f"{no_log}: texto da marca ilegível: {motivo_ilegivel(exc)}") from None
    chaves = {"artigo", "categoria", "categoria_plural", "artigo_categoria"}
    faltam, sobram = chaves - set(dados), set(dados) - chaves
    if faltam or sobram:
        raise ErroTextoDaMarca(f"{no_log}: chaves esperadas {', '.join(sorted(chaves))}"
                               + (f"; faltam {', '.join(sorted(faltam))}" if faltam else "")
                               + (f"; {len(sobram)} desconhecidas" if sobram else ""))
    for chave in ("artigo", "artigo_categoria"):
        if dados[chave] not in ("a", "o"):
            raise ErroTextoDaMarca(f"{no_log}: {chave} precisa ser \"a\" ou \"o\"")
    for chave in ("categoria", "categoria_plural"):
        if not isinstance(dados[chave], str) or not dados[chave].strip():
            raise ErroTextoDaMarca(f"{no_log}: {chave} precisa ser texto não vazio")
    return TextoDaMarca(nome, dados["artigo"], False, dados["categoria"].strip(), dados["categoria_plural"].strip(),
                        dados["artigo_categoria"])


# --------------------------------------------------------------------------- formatação


def arredondar(valor: float, casas: int = 0) -> float:
    """Arredonda para cima no meio (0,5 vira 1), igual à página: o número da frase bate com o do gráfico."""
    fator = 10 ** casas
    return math.floor(valor * fator + 0.5 + 1e-9) / fator


def pct(valor: float | None) -> str:
    if valor is None:
        return "sem dado"
    x = valor * 100
    if 0 < x < 0.1:
        return "menos de 0,1%"
    if 0 < x < 10:
        r = arredondar(x, 1)
        return (f"{r:.1f}".replace(".", ",").replace(",0", "") if r != int(r) else f"{int(r)}") + "%"
    return f"{int(arredondar(x))}%"


def num(valor: int | float) -> str:
    return f"{int(valor):,}".replace(",", ".")


def plural(n: int, singular: str, plural_: str) -> str:
    return f"{num(n)} {singular if n == 1 else plural_}"


def pontos(diferenca: float) -> str:
    p = int(arredondar(abs(diferenca) * 100))
    return f"{p} ponto" if p == 1 else f"{p} pontos"


def ddmm(dia: str) -> str:
    return f"{dia[8:10]}/{dia[5:7]}"


def lista(itens: list[str]) -> str:
    if not itens:
        return ""
    return itens[0] if len(itens) == 1 else ", ".join(itens[:-1]) + " e " + itens[-1]


def ia(motor: str, forma: str = "nome") -> str:
    """O nome da IA com a forma pedida: nome, sujeito ("o ChatGPT"), de ("do ChatGPT"), em ("no ChatGPT"),
    a ("ao ChatGPT", "à Perplexity")."""
    nome, artigo = IAS.get(motor, (motor, "o"))
    formas = {"nome": nome, "sujeito": f"{artigo} {nome}", "de": f"d{artigo} {nome}", "em": f"n{artigo} {nome}",
              "a": f"{'ao' if artigo == 'o' else 'à'} {nome}"}
    return formas[forma]


def maiuscula(texto: str) -> str:
    return texto[:1].upper() + texto[1:]


# --------------------------------------------------------------------------- força do sinal


def margem(iv: dict | None) -> float | None:
    """A maior distância entre a estimativa e a ponta da faixa. Sem estimativa, ``None``."""
    if not iv or iv.get("est") is None or iv.get("baixo") is None or iv.get("alto") is None:
        return None
    return max(iv["est"] - iv["baixo"], iv["alto"] - iv["est"])


def sinal(iv: dict | None, rodadas: int, detalhe: str = "") -> dict:
    """A força do sinal de um número com faixa. ``detalhe`` vai depois do rótulo ("firme: 550 de 1.760 respostas")."""
    m = margem(iv)
    if m is None:
        return _sinal("sem_dado", detalhe or "nenhuma resposta válida no recorte")
    # A tolerância absorve o erro de ponto flutuante: uma margem de 8 pontos exatos é firme.
    if m <= FIRME_MARGEM + TOLERANCIA and rodadas >= FIRME_RODADAS:
        nivel = "firme"
    elif m <= INDICATIVO_MARGEM + TOLERANCIA and rodadas >= INDICATIVO_RODADAS:
        nivel = "indicativo"
    else:
        nivel = "cedo"
    return _sinal(nivel, detalhe, m, rodadas)


def sinal_por_rodadas(rodadas: int, detalhe: str = "") -> dict:
    """Para contagem sem faixa (quantas perguntas): só o número de rodadas decide."""
    if rodadas <= 0:
        return _sinal("sem_dado", detalhe or "nenhuma rodada no recorte")
    nivel = "firme" if rodadas >= FIRME_RODADAS else "indicativo" if rodadas >= INDICATIVO_RODADAS else "cedo"
    return _sinal(nivel, detalhe, None, rodadas)


def rebaixar(s: dict, motivo: str) -> dict:
    """Firme vira indicativo, com o motivo no detalhe. Os outros níveis ficam."""
    if s["nivel"] != "firme":
        return s
    return _sinal("indicativo", motivo, s.get("margem"), s.get("rodadas"))


ROTULOS = {"firme": ("firme", 3), "indicativo": ("indicativo", 2), "cedo": ("cedo para dizer", 1),
           "sem_dado": ("sem dado", 0)}


def _sinal(nivel: str, detalhe: str, m: float | None = None, rodadas: int | None = None) -> dict:
    rotulo, barras = ROTULOS[nivel]
    if not detalhe and nivel != "sem_dado":
        partes = []
        if m is not None:
            partes.append(f"margem de {pontos(m)} para cada lado")
        if rodadas is not None:
            partes.append(plural(rodadas, "rodada", "rodadas"))
        detalhe = ", ".join(partes)
    return {"nivel": nivel, "rotulo": rotulo, "barras": barras, "texto": f"{rotulo}: {detalhe}" if detalhe else rotulo,
            "margem": m, "rodadas": rodadas}


# --------------------------------------------------------------------------- recorte


@dataclass(frozen=True)
class Recorte:
    janela: str
    filtro: str
    motor: str   # uma IA, ou SOMA (vale também para "cada IA, lado a lado")

    @property
    def chave(self) -> str:
        return SOMA if self.motor == SOMA else self.motor


def _ias_do_recorte(dados: dict, r: Recorte) -> list[str]:
    return list(dados["motores"]) if r.motor == SOMA else [r.motor]


def _rodadas(dados: dict, janela: str) -> int:
    return len(dados["janelas"][janela]["dias"])


def _quem(dados: dict, r: Recorte) -> str:
    """O sujeito das frases: "as IAs" ou "o ChatGPT"."""
    return "as IAs" if r.motor == SOMA and len(dados["motores"]) > 1 else ia(_ias_do_recorte(dados, r)[0], "sujeito")


def _plural_quem(dados: dict, r: Recorte) -> bool:
    return r.motor == SOMA and len(dados["motores"]) > 1


# --------------------------------------------------------------------------- 1. presença


def _de_cada(valor: float) -> str:
    """3 de cada 10, ou 4 de cada 100 abaixo de 10%."""
    if valor >= 0.095:
        return f"{int(arredondar(valor * 10))} de cada 10"
    return f"{max(1, int(arredondar(valor * 100)))} de cada 100"


def frase_presenca(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    item = dados["visao_geral"][r.janela][r.filtro][r.chave]
    iv = item["metricas"]["mencionada"]
    rodadas = _rodadas(dados, r.janela)
    quem, plural_ = _quem(dados, r), _plural_quem(dados, r)
    falam = "falam" if plural_ else "fala"
    if iv["est"] is None:
        resposta = "Sem dado: nenhuma resposta válida neste recorte."
    elif iv["x"] == 0:
        resposta = f"Não: {'nenhuma' if iv['n'] > 1 else 'a'} das {num(iv['n'])} respostas cita {t.sujeito}." \
            if iv["n"] > 1 else f"Não: a única resposta não cita {t.sujeito}."
    elif iv["x"] == iv["n"]:
        resposta = f"Sim, em todas as {num(iv['n'])} respostas." if iv["n"] > 1 else "Sim, na única resposta."
    elif iv["est"] < 0.05:
        resposta = f"Quase nunca: em {_de_cada(iv['est'])} respostas."
    else:
        resposta = f"{maiuscula(falam) if plural_ else maiuscula(quem) + ' ' + falam} em {_de_cada(iv['est'])} respostas."
    s = sinal(iv, rodadas, f"{num(iv['x'] or 0)} de {plural(iv['n'], 'resposta', 'respostas')}" if iv["n"] else "")
    apoio = [_contexto_do_filtro(r.filtro, t)]
    if r.motor == SOMA and len(dados["motores"]) > 1:
        apoio.extend(_comparar_ias(dados, r, "mencionada", t))
    elif iv["est"] is not None:
        apoio.append(f"Faixa provável: de {pct(iv['baixo'])} a {pct(iv['alto'])}.")
    if item["recusadas"]:
        apoio.append(f"{plural(item['recusadas'], 'recusa ficou', 'recusas ficaram')} fora da conta.")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(a for a in apoio if a)}


def _contexto_do_filtro(filtro: str, t: TextoDaMarca) -> str:
    return {
        "sem_marca": f"Nas perguntas que não citam {t.sujeito}, é a IA que decide de quem lembrar.",
        "com_marca": f"Nas perguntas que já citam {t.sujeito}, a resposta mostra o que a IA sabe sobre {t.pronome}.",
        "todas": f"As perguntas que já citam {t.sujeito} entram na conta e puxam o número para cima.",
    }[filtro]


def faixas_se_cruzam(a: dict, b: dict) -> bool:
    return a["baixo"] <= b["alto"] and b["baixo"] <= a["alto"]


def _comparar_ias(dados: dict, r: Recorte, metrica: str, t: TextoDaMarca) -> list[str]:
    """Quem mais e quem menos, e se a distância entre os dois primeiros cabe na margem."""
    linhas = []
    for motor in dados["motores"]:
        item = dados["visao_geral"][r.janela][r.filtro][motor]
        iv = item["metricas"].get(metrica)
        if iv and iv["est"] is not None:
            linhas.append((motor, iv))
    if len(linhas) < 2:
        return []
    linhas.sort(key=lambda l: (-l[1]["est"], l[0]))
    (topo, a), (segundo, b), (fundo, z) = linhas[0], linhas[1], linhas[-1]
    verbo = "fala" if metrica == "mencionada" else "usa o site"
    frases = [f"Quem mais {verbo} {t.de} é {ia(topo, 'sujeito')} ({pct(a['est'])}); quem menos {verbo} é "
              f"{ia(fundo, 'sujeito')} ({pct(z['est'])})."]
    if faixas_se_cruzam(a, b):
        frases.append(f"A distância entre {ia(topo, 'sujeito')} e {ia(segundo, 'sujeito')} ainda cabe na margem.")
    else:
        frases.append(f"{maiuscula(ia(topo, 'sujeito'))} está à frente com folga: as faixas não se cruzam.")
    return frases


# --------------------------------------------------------------------------- 2. evolução


def _falta_4sem(dados: dict) -> int:
    dias = dados["dias"]
    limite = date.fromisoformat(dias[-1]) - timedelta(days=28)
    return max(1, (date.fromisoformat(dias[0]) - limite).days)


def frase_evolucao(dados: dict, r: Recorte, t: TextoDaMarca, metrica: str = "mencionada") -> dict:
    item = dados["visao_geral"][r.janela][r.filtro][r.chave]
    comp = item["comparacao"]
    if comp.get("insuficiente"):
        if r.janela == "tudo":
            resposta = "Com todo o período escolhido, não há período anterior para comparar."
            apoio = "Escolha as últimas 4 semanas ou a última rodada para ver a mudança."
        elif r.janela == "ultima":
            resposta = "Ainda não dá para dizer: falta outra rodada para comparar."
            apoio = "A comparação começa na segunda rodada de coleta."
        else:
            resposta = "Ainda não dá para dizer: as 4 semanas anteriores ainda não foram coletadas."
            apoio = (f"Faltam {plural(_falta_4sem(dados), 'dia corrido', 'dias corridos')} de coleta. Enquanto isso, "
                     "os gráficos abaixo mostram o dia a dia.")
        return {"resposta": resposta, "sinal": _sinal("sem_dado", "sem período anterior"), "apoio": apoio}
    c = comp.get(metrica)
    if not c or c.get("insuficiente"):
        return {"resposta": "Ainda não dá para dizer: nenhuma pergunta teve resposta nos dois períodos.",
                "sinal": _sinal("sem_dado", "sem pergunta nos dois períodos"), "apoio": ""}
    antes, agora = c["anterior"]["taxa"], item["metricas"][metrica]["est"]
    rodadas = min(_rodadas(dados, r.janela), c["anterior"].get("rodadas") or 0)
    s = sinal(c, rodadas, f"diferença de {pontos(c['est'])}, margem de {pontos(margem(c) or 0)} para cada lado")
    de_para = f"de {pct(antes)} para {pct(agora)}"
    if c["significativa"] and c["est"] > 0 and agora > antes:
        if s["nivel"] == "cedo":
            resposta = f"Parece que sim, mas ainda é cedo: {de_para}."
        else:
            resposta = f"Sim, devagar: {de_para}." if c["est"] < 0.05 else f"Sim: {de_para}."
    elif c["significativa"] and c["est"] < 0 and agora < antes:
        resposta = (f"Parece que caiu, mas ainda é cedo: {de_para}." if s["nivel"] == "cedo" else
                    f"Não, caiu: {de_para}.")
    else:
        estavel = s["nivel"] == "firme"
        resposta = (f"Está estável: {de_para}, dentro da oscilação normal." if estavel else
                    f"Ainda não dá para dizer: {de_para}, dentro da oscilação normal.")
        if not estavel:
            s = _sinal("cedo", "a mudança cabe na oscilação normal", margem(c), rodadas)
    apoio = []
    if r.motor == SOMA and len(dados["motores"]) > 1:
        sobe, desce, parado = [], [], []
        for motor in dados["motores"]:
            cm = dados["visao_geral"][r.janela][r.filtro][motor]["comparacao"].get(metrica)
            if not cm or cm.get("insuficiente"):
                continue
            (sobe if cm["significativa"] and cm["est"] > 0 else desce if cm["significativa"] and cm["est"] < 0
             else parado).append(motor)
        if sobe:
            apoio.append(f"A subida é clara {lista([ia(m, 'em') for m in sobe])}.")
        if desce:
            apoio.append(f"A queda é clara {lista([ia(m, 'em') for m in desce])}.")
        if parado:
            apoio.append(f"{maiuscula(lista([ia(m, 'em') for m in parado]))}, a variação cabe na oscilação normal.")
        if sobe and not desce and s["nivel"] == "firme" and len(sobe) < len(dados["motores"]):
            s = rebaixar(s, f"a subida é clara em {len(sobe)} das {len(dados['motores'])} IAs")
    else:
        apoio.append(f"A diferença compara pergunta com pergunta ({plural(c['n'], 'pergunta', 'perguntas')}) com o "
                     f"período anterior, e a faixa vai de {_sinalizado(c['baixo'])} a {_sinalizado(c['alto'])}.")
    trocou = [m for m in _ias_do_recorte(dados, r)
              if dados["visao_geral"][r.janela][r.filtro][m]["comparacao"].get("aviso_modelo")]
    if trocou:
        apoio.append(f"{maiuscula(lista([ia(m, 'sujeito') for m in trocou]))} trocou de modelo entre os dois "
                     "períodos: a comparação mistura modelos.")
        s = rebaixar(s, "a IA trocou de modelo entre os períodos")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


def _sinalizado(v: float) -> str:
    p = int(arredondar(abs(v) * 100))
    return f"{'+' if v > 0 and p else '-' if v < 0 and p else ''}{p} {'ponto' if p == 1 else 'pontos'}"


# --------------------------------------------------------------------------- 3. perguntas


def classificar_perguntas(dados: dict, r: Recorte) -> dict[str, list[str]]:
    """aparece (a marca apareceu ao menos uma vez), concorrentes (só concorrentes), ninguem (nenhuma marca
    acompanhada) e sem_resposta, nas perguntas do filtro."""
    ids = set(dados["grupos"][r.filtro])
    grupos: dict[str, list[str]] = {"aparece": [], "concorrentes": [], "ninguem": [], "sem_resposta": []}
    for p in dados["perguntas"]:
        if p["id"] not in ids:
            continue
        iv = p["por_janela"][r.janela][r.chave]
        if not iv["n"]:
            grupos["sem_resposta"].append(p["id"])
        elif iv["x"]:
            grupos["aparece"].append(p["id"])
        elif iv["concorrentes_sem_marca"]:
            grupos["concorrentes"].append(p["id"])
        else:
            grupos["ninguem"].append(p["id"])
    return grupos


def frase_perguntas(dados: dict, r: Recorte, t: TextoDaMarca, grupos: dict[str, list[str]]) -> dict:
    a, c, z = len(grupos["aparece"]), len(grupos["concorrentes"]), len(grupos["ninguem"])
    total = a + c + z
    rodadas = _rodadas(dados, r.janela)
    if total == 0:
        return {"resposta": "Sem dado: nenhuma pergunta teve resposta neste recorte.",
                "sinal": _sinal("sem_dado", "nenhuma resposta"), "apoio": ""}
    if a == total:
        resposta = f"Em todas as {total}." if total > 1 else "Na única pergunta do recorte."
    elif a == 0:
        resposta = f"Em nenhuma das {total}."
    else:
        resposta = f"Em {a} das {total}."
    if c and a != total:
        resposta += f" Em {c}, só os concorrentes aparecem." if c > 1 else " Em 1, só os concorrentes aparecem."
    s = sinal_por_rodadas(rodadas, f"{plural(rodadas, 'rodada', 'rodadas')} por pergunta")
    apoio = []
    if c:
        apoio.append(f"{'As ' + str(c) + ' perguntas' if c > 1 else 'A pergunta'} em que só concorrentes aparecem "
                     f"{'são as pautas mais diretas' if c > 1 else 'é a pauta mais direta'}: a IA já responde sobre o "
                     f"tema e ainda não lembra {t.de} ali.")
    if z:
        apoio.append(f"Em {plural(z, 'pergunta', 'perguntas')}, nenhuma {t.categoria} acompanhada aparece.")
    if grupos["sem_resposta"]:
        apoio.append(f"{plural(len(grupos['sem_resposta']), 'pergunta ficou', 'perguntas ficaram')} sem resposta "
                     "válida no recorte.")
    apoio.append("Abra cada pergunta para ler o que a IA respondeu, o que ela pesquisou e quais sites usou.")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


# --------------------------------------------------------------------------- 4. concorrentes


def ranking(bloco: dict) -> list[dict]:
    """As marcas em ordem de aparições; no empate, a marca do painel primeiro e depois o nome."""
    return sorted(bloco["marcas"], key=lambda m: (-m["aparicoes"], m["papel"] != "marca", m["nome"]))


def frase_concorrentes(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    bloco = dados["concorrentes"][r.janela][r.filtro][r.chave]
    n_marcas = len(bloco["marcas"])
    rodadas = _rodadas(dados, r.janela)
    ordem = ranking(bloco)
    if not bloco["respostas"]:
        return {"resposta": "Sem dado: nenhuma resposta válida neste recorte.", "sinal": _sinal("sem_dado", ""),
                "apoio": ""}
    if not any(m["aparicoes"] for m in ordem):
        return {"resposta": f"Ninguém: nenhuma das {n_marcas} {t.categoria_plural} acompanhadas aparece.",
                "sinal": sinal_por_rodadas(rodadas),
                "apoio": "A IA responde sem citar nenhuma das marcas da lista. Veja em Fontes de onde ela tira a resposta."}
    marca = next(m for m in ordem if m["papel"] == "marca")
    posicao = 1 + sum(1 for m in ordem if m["aparicoes"] > marca["aparicoes"])
    lider = ordem[0]
    presenca = lambda m: m["aparicoes"] / bloco["respostas"]  # noqa: E731
    if lider["papel"] == "marca" or posicao == 1:
        resposta = f"Ninguém: {t.sujeito} lidera entre as {n_marcas} {t.categoria_plural} acompanhadas."
    elif marca["aparicoes"] == 0:
        resposta = f"{lider['nome']}. {t.Sujeito} não aparece no recorte."
    else:
        resposta = f"{lider['nome']}. {t.Sujeito} é {t.ordinal(posicao)} entre {n_marcas} {t.categoria_plural}."
    iv = marca["fatia_de_mencoes"]
    s = sinal(iv, rodadas, f"{plural(marca['aparicoes'], 'aparição', 'aparições')} {t.de} em {plural(bloco['respostas'], 'resposta', 'respostas')}")
    vizinhas = [m for m in ordem if m is not marca and m["fatia_de_mencoes"]["est"] is not None
                and iv["est"] is not None and faixas_se_cruzam(m["fatia_de_mencoes"], iv)]
    if vizinhas:
        s = rebaixar(s, f"a posição pode mudar: a faixa {t.de} se cruza com a de {lista([m['nome'] for m in vizinhas[:3]])}")
    apoio = []
    if lider["papel"] != "marca" and marca["aparicoes"]:
        apoio.append(f"De cada 100 respostas, {lider['nome']} aparece em {int(arredondar(presenca(lider) * 100))} e "
                     f"{t.sujeito}, em {int(arredondar(presenca(marca) * 100))}.")
    if vizinhas and marca["aparicoes"]:
        apoio.append(f"A faixa {t.de} se cruza com a de {lista([m['nome'] for m in vizinhas[:3]])}: a ordem entre "
                     f"{'elas' if t.artigo_categoria == 'a' else 'eles'} ainda pode mudar.")
    apoio.append(f"A lista só tem as {t.categoria_plural} acompanhadas. Quem a IA cita e não está nela fica de fora "
                 "da conta.")
    if bloco["sem_nenhuma_marca"]:
        apoio.append(f"{plural(bloco['sem_nenhuma_marca'], 'resposta não cita', 'respostas não citam')} nenhuma delas.")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


# --------------------------------------------------------------------------- 5. fontes


def frase_fontes(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    mix = dados["fontes"]["mix"][r.janela][r.filtro][r.chave]
    lidas, citadas = mix["total"]
    rodadas = _rodadas(dados, r.janela)
    if not lidas:
        return {"resposta": "Sem dado: nenhuma página lida neste recorte.", "sinal": _sinal("sem_dado", ""),
                "apoio": "A IA respondeu sem fonte, ou a coleta não trouxe as fontes."}
    tipos = {k: v for k, v in mix["tipos"].items()}
    com_tipo = sorted((k for k in tipos if k not in SEM_TIPO), key=lambda k: (-tipos[k][0], k))
    imprensa = tipos.get("jornalismo", [0, 0])
    parte_lida = imprensa[0] / lidas
    parte_citada = imprensa[1] / citadas if citadas else None
    principais = [f"do site {t.de}" if k == "site_proprio" else TIPOS[k][1] for k in com_tipo[:2]]
    if principais:
        resposta = f"Principalmente {lista(principais)}."
        if "jornalismo" not in com_tipo[:2]:
            resposta += f" A imprensa pesa {pct(parte_lida)}." if imprensa[0] else " A imprensa não aparece."
    else:
        resposta = "Ainda não dá para dizer: os sites lidos ainda não têm tipo."
    iv = mix.get("imprensa_iv")
    s = sinal(iv, rodadas, f"{num(lidas)} páginas lidas, {num(citadas)} citadas")
    apoio = ["A IA monta a resposta com o que encontra na busca. Abaixo, os tipos de site que ela leu e os que ela "
             "mostrou como fonte."]
    if imprensa[0] and parte_citada is not None:
        if parte_citada > parte_lida + 0.01:
            apoio.append(f"A imprensa é citada mais do que é lida: {pct(parte_lida)} das páginas lidas e "
                         f"{pct(parte_citada)} das citadas.")
        elif parte_citada < parte_lida - 0.01:
            apoio.append(f"A imprensa é lida mais do que é citada: {pct(parte_lida)} das páginas lidas e "
                         f"{pct(parte_citada)} das citadas.")
    sem_tipo = sum(tipos.get(k, [0, 0])[0] for k in SEM_TIPO) / lidas
    if sem_tipo > SEM_TIPO_ALTO:
        apoio.append(f"{pct(sem_tipo)} das páginas lidas ainda não têm tipo no dicionário: a divisão muda quando o "
                     "time completar o dicionário.")
        s = rebaixar(s, f"{pct(sem_tipo)} das páginas ainda sem tipo")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


# --------------------------------------------------------------------------- 6. matérias de PR


def frase_materias(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    cadastro = dados["materias"]["cadastro"]
    if not cadastro:
        return {"resposta": "Sem cadastro de matérias: ainda não dá para medir.",
                "sinal": _sinal("sem_dado", "sem cadastro"),
                "apoio": f"A página reconhece o trabalho de PR pelos links do cadastro {t.de}. Sem ele, nenhuma "
                         "matéria é reconhecida nas respostas."}
    rec = dados["materias"]["recortes"][r.janela][r.filtro][r.chave]
    if rec.get("sem_medida"):
        return {"resposta": f"Sem medida {ia(r.motor, 'em')}: ele não mostra o endereço das páginas que lê.",
                "sinal": _sinal("sem_dado", "sem medida nesta IA"),
                "apoio": "Escolha outra IA, ou todas, para ver as matérias de PR."}
    n, lidas, citadas = len(cadastro), rec["lidas"], rec["citadas"]
    # Concordância: "1 das 650 matérias foi lida", "2 das 650 matérias foram lidas" (leitura real de 16/12).
    lidas_txt = f"{num(lidas)} das {num(n)} matérias {'foi lida' if lidas == 1 else 'foram lidas'}"
    if n == 1:  # cadastro de uma matéria só: "1 das 1 matérias" não se lê
        resposta = ("Chega: a única matéria do cadastro foi lida e citada." if citadas else
                    "Só como leitura: a única matéria do cadastro foi lida e não foi citada." if lidas else
                    "Ainda não: a única matéria do cadastro não apareceu entre as fontes.")
    elif citadas:
        resposta = f"Chega: {lidas_txt}, {num(citadas)} {'citada' if citadas == 1 else 'citadas'}."
    elif lidas:
        resposta = f"Só como leitura: {lidas_txt} e nenhuma citada."
    else:
        resposta = f"Ainda não: nenhuma das {num(n)} matérias apareceu entre as fontes."
    item = dados["visao_geral"][r.janela][r.filtro][r.chave]
    iv = item["metricas"].get(METRICA_PR)
    rodadas = _rodadas(dados, r.janela)
    s = sinal(iv, rodadas, f"{num(iv['x'] or 0)} de {plural(iv['n'], 'resposta', 'respostas')} com {t.sujeito} e uma matéria"
              if iv and iv["n"] else "")
    anos = sorted({c["ano"] for c in cadastro})
    apoio = [f"Cada ponto é um link do cadastro de PR {t.de} ({num(n)} desde {anos[0]}). Os pontos coloridos são os "
             "links lidos ou citados por alguma IA neste recorte."]
    if citadas:
        anos_citadas = sorted({cadastro[u[0]]["ano"] for u in rec["usos"] if u[2]})
        apoio.append(f"As citadas são de {lista([str(a) for a in anos_citadas])}.")
    sem_url = [m for m in dados["materias"]["sem_url"] if m in dados["motores"]]
    if r.motor == SOMA and sem_url:
        apoio.append(f"{maiuscula(lista([ia(m, 'sujeito') for m in sem_url]))} fica fora desta conta: não mostra o "
                     "endereço das páginas que lê.")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


# --------------------------------------------------------------------------- 7. confiança


def conferir_coleta(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    """Os números da coleta no período e na IA do recorte, e a lista de conferência."""
    dias = dados["janelas"][r.janela]["dias"]
    ias = _ias_do_recorte(dados, r)
    saude = dados["saude"]
    esperadas = recebidas = faltas = recusadas = cortadas = custo = 0.0
    for rodada in saude["rodadas"]:
        if not rodada["serie"] or rodada["rodada"] not in dias:
            continue
        for m in rodada["motores"]:
            if m["motor"] not in ias:
                continue
            esperadas += m["esperadas"] or 0
            recebidas += m["recebidas"]
            faltas += m["sem_resposta"] or 0
            recusadas += m["recusadas"]
            cortadas += m["truncadas"]
            custo += m["custo_usd"] or 0
    inicio, fim = dias[0], dias[-1]
    sem_rodada = [d for d in saude["dias_sem_rodada"] if inicio <= d <= fim]
    trocas = [(m, e) for m in ias for e in dados["eventos"]["por_motor"].get(m, []) if inicio <= e["dia"] <= fim]
    gerais = [e for e in dados["eventos"]["gerais"] if inicio <= e["dia"] <= fim]
    testes = [x for x in saude["rodadas_de_teste"] if inicio <= x[:10] <= fim]
    itens = []
    itens.append({"ok": faltas == 0 and not recusadas and not cortadas,
                  "titulo": "Coleta completa" if faltas == 0 else f"{'Faltou' if faltas == 1 else 'Faltaram'} {plural(int(faltas), 'resposta', 'respostas')}",
                  "texto": f"{plural(int(recebidas), 'resposta recebida', 'respostas recebidas')} de {num(esperadas)} esperadas. "
                           f"{_contagem_ou_nenhuma(int(recusadas), 'recusa', 'recusas')} e "
                           f"{_contagem_ou_nenhuma(int(cortadas), 'resposta cortada', 'respostas cortadas').lower()}."})
    if len(dias) > 1:
        itens.append({"ok": not sem_rodada,
                      "titulo": "Nenhum dia sem coleta" if not sem_rodada else
                      f"{plural(len(sem_rodada), 'dia ficou', 'dias ficaram')} sem coleta",
                      "texto": (f"{plural(len(dias), 'rodada', 'rodadas')} entre {ddmm(inicio)} e {ddmm(fim)}." +
                                (f" Sem coleta: {lista([ddmm(d) for d in sem_rodada])}." if sem_rodada else ""))})
    itens.append({"ok": not gerais,
                  "titulo": "Mesmas perguntas e configuração no período" if not gerais else
                  "As perguntas ou a configuração mudaram no período",
                  "texto": "Nenhuma mudança." if not gerais else
                  "; ".join(f"{e['texto']} em {ddmm(e['dia'])}" for e in gerais) +
                  ". Os números de antes e de depois dessa data podem não ser comparáveis. O dia está marcado no "
                  "gráfico de evolução."})
    for m, e in trocas:
        itens.append({"ok": False, "titulo": f"{maiuscula(ia(m, 'sujeito'))} trocou de modelo em {ddmm(e['dia'])}",
                      "texto": f"{maiuscula(e['texto'])}. A comparação {ia(m, 'de')} recomeça nessa data. Está marcado "
                               "no gráfico de evolução."})
    itens.append({"ok": True, "titulo": "Rodadas de teste ficam fora da conta",
                  "texto": (f"{plural(len(testes), 'rodada de teste', 'rodadas de teste')} no período. "
                            "Não entram em nenhum número.") if testes else "Nenhuma rodada de teste no período."})
    if saude["ilegiveis"]:
        itens.append({"ok": False, "titulo": f"{plural(saude['ilegiveis'], 'linha ilegível', 'linhas ilegíveis')}",
                      "texto": f"{pct(saude['taxa_ilegiveis'])} das linhas gravadas, em todo o histórico. Ficam fora "
                               "de todas as contas."})
    return {"esperadas": esperadas, "recebidas": recebidas, "faltas": faltas, "sem_rodada": sem_rodada,
            "trocas": trocas, "custo_usd": round(custo, 4), "rodadas": len(dias), "itens": itens}


def _contagem_ou_nenhuma(n: int, singular: str, plural_: str) -> str:
    return "Nenhuma " + singular if n == 0 else plural(n, singular, plural_)


def frase_confianca(dados: dict, r: Recorte, t: TextoDaMarca, coleta: dict) -> dict:
    esperadas, faltas, rodadas = coleta["esperadas"], coleta["faltas"], coleta["rodadas"]
    taxa = faltas / esperadas if esperadas else 1.0
    sem_rodada = len(coleta["sem_rodada"])
    periodo = f"em {plural(rodadas, 'dia', 'dias')} de coleta" if rodadas > 1 else "na rodada de " + ddmm(
        dados["janelas"][r.janela]["dias"][0])
    partes = []
    if faltas:
        partes.append(f"{'faltou' if faltas == 1 else 'faltaram'} {num(faltas)} de {num(esperadas)} respostas")
    if sem_rodada:
        partes.append(f"{plural(sem_rodada, 'dia ficou', 'dias ficaram')} sem coleta")
    if rodadas < INDICATIVO_RODADAS:
        # A frase segue o selo: com poucas rodadas o selo é "cedo para dizer", e um "Dá" ao lado dele se
        # contradiz (Felipe, 16/12). A coleta completa vira a segunda frase.
        coleta_txt = (f"A coleta veio completa, {num(coleta['recebidas'])} de {num(esperadas)} respostas."
                      if not partes else f"Na coleta, {lista(partes)}.")
        resposta = f"Ainda é cedo: {plural(rodadas, 'rodada', 'rodadas')} no período. {coleta_txt}"
    elif faltas == 0 and not sem_rodada:
        resposta = f"Dá. Nenhuma resposta faltou {periodo}."
    elif taxa <= FALTA_ACEITAVEL and not sem_rodada:
        resposta = f"Dá. {'Faltou' if faltas == 1 else 'Faltaram'} só {num(faltas)} de {num(esperadas)} respostas."
    else:
        resposta = f"Com cuidado: {lista(partes)}."
    detalhe = f"{num(coleta['recebidas'])} de {num(esperadas)} respostas"
    if rodadas < INDICATIVO_RODADAS:
        s = _sinal("cedo", f"{plural(rodadas, 'rodada', 'rodadas')} no período")
    elif taxa <= FALTA_ACEITAVEL and not sem_rodada and rodadas >= FIRME_RODADAS:
        s = _sinal("firme", detalhe)
    elif taxa <= FALTA_TOLERAVEL:
        s = _sinal("indicativo", detalhe)
    else:
        s = _sinal("cedo", detalhe)
    apoio = ["Antes de ler uma queda como perda de presença, confira aqui se a coleta falhou naquele dia ou se a IA "
             "trocou de modelo."]
    if coleta["trocas"]:
        apoio.append(f"{maiuscula(lista(sorted({ia(m, 'sujeito') for m, _ in coleta['trocas']})))} trocou de modelo "
                     "no período.")
        s = rebaixar(s, "houve troca de modelo no período")
    return {"resposta": resposta, "sinal": s, "apoio": " ".join(apoio)}


# --------------------------------------------------------------------------- por onde começar


def por_onde_comecar(dados: dict, r: Recorte, t: TextoDaMarca, grupos: dict[str, list[str]]) -> list[dict]:
    itens = [_comecar_perguntas(dados, r, t, grupos), _comecar_fontes(dados, r, t), _comecar_materias(dados, r, t)]
    return [i for i in itens if i]


def _comecar_perguntas(dados: dict, r: Recorte, t: TextoDaMarca, grupos: dict[str, list[str]]) -> dict:
    c = len(grupos["concorrentes"])
    if c:
        return {"titulo": f"{plural(c, 'pergunta', 'perguntas')} em que só os concorrentes aparecem",
                "texto": f"São as pautas mais diretas: a IA já responde sobre o tema e ainda não lembra {t.de} ali.",
                "ancora": "perguntas", "acao": "Ver as perguntas", "grupo": "concorrentes"}
    as_vezes = [p["id"] for p in dados["perguntas"] if p["id"] in grupos["aparece"]
                and 0 < p["por_janela"][r.janela][r.chave]["x"] < p["por_janela"][r.janela][r.chave]["n"]]
    if as_vezes:
        return {"titulo": f"{plural(len(as_vezes), 'pergunta', 'perguntas')} em que {t.sujeito} aparece só às vezes",
                "texto": f"É onde há mais espaço para ganhar: a IA já lembra {t.de} em parte das respostas.",
                "ancora": "perguntas", "acao": "Ver as perguntas", "grupo": "aparece"}
    if grupos["ninguem"]:
        return {"titulo": f"{plural(len(grupos['ninguem']), 'pergunta', 'perguntas')} sem nenhuma "
                          f"{t.categoria} acompanhada",
                "texto": "A IA responde sem citar ninguém da lista. Veja quais sites ela usou nessas respostas.",
                "ancora": "perguntas", "acao": "Ver as perguntas", "grupo": "ninguem"}
    return {"titulo": f"{t.Sujeito} aparece em todas as respostas do recorte" if grupos["aparece"] else
            "Nenhuma pergunta com resposta no recorte",
            "texto": "Acompanhe se a presença se mantém nas próximas rodadas.", "ancora": "perguntas",
            "acao": "Ver as perguntas", "grupo": "todas"}


def sites_mais_lidos(dados: dict, r: Recorte, limite: int = TOP_SITES) -> list[dict]:
    linhas = dados["fontes"]["dominios"][r.janela][r.filtro]["linhas"]
    if r.motor == SOMA:
        return linhas[:limite]
    com = [l for l in linhas if r.motor in l["motores"]]
    return sorted(com, key=lambda l: (-l["motores"][r.motor][0], l["dominio"]))[:limite]


def _comecar_fontes(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    top = sites_mais_lidos(dados, r)
    if not top:
        return {"titulo": "Nenhum site lido no recorte", "texto": "Sem fontes, não há onde agir por aqui.",
                "ancora": "fontes", "acao": "Ver as fontes"}
    rankings = [l for l in top if l["tipo"] == "lista_ranking"]
    imprensa = [l for l in top if l["tipo"] == "jornalismo"]
    if rankings:
        return {"titulo": f"{plural(len(rankings), 'ranking', 'rankings')} entre os {len(top)} sites que as IAs "
                          "mais leem",
                "texto": f"É neles que as IAs buscam nomes de {t.categoria_plural}. Vale conferir como {t.sujeito} "
                         "aparece em cada um.", "ancora": "fontes", "acao": "Ver as fontes"}
    if imprensa:
        return {"titulo": f"{plural(len(imprensa), 'veículo', 'veículos')} de imprensa entre os {len(top)} sites "
                          "mais lidos",
                "texto": "São alvos de relacionamento: a IA lê esses veículos antes de responder.", "ancora": "fontes",
                "acao": "Ver as fontes"}
    return {"titulo": f"O site mais lido é {top[0]['dominio']}",
            "texto": f"Veja o que ele diz sobre o tema e se {t.sujeito} está lá.", "ancora": "fontes",
            "acao": "Ver as fontes"}


def _comecar_materias(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    cadastro = dados["materias"]["cadastro"]
    if not cadastro:
        return {"titulo": "Cadastrar as matérias de PR",
                "texto": "Sem o cadastro de links, a página não reconhece o trabalho de PR nas respostas.",
                "ancora": "materias", "acao": "Ver como funciona"}
    rec = dados["materias"]["recortes"][r.janela][r.filtro][r.chave]
    if rec.get("sem_medida"):
        return {"titulo": f"Sem medida de matérias {ia(r.motor, 'em')}",
                "texto": "Escolha outra IA, ou todas, para ver as matérias de PR.", "ancora": "materias",
                "acao": "Ver as matérias"}
    if rec["citadas"]:
        anos = sorted({cadastro[u[0]]["ano"] for u in rec["usos"] if u[2]})
        return {"titulo": f"{plural(rec['citadas'], 'matéria citada', 'matérias citadas')}, de "
                          f"{lista([str(a) for a in anos])}",
                "texto": "Veja o que elas têm em comum (veículo, tema, formato) antes de planejar as próximas.",
                "ancora": "materias", "acao": "Ver as matérias"}
    if rec["lidas"]:
        return {"titulo": f"{plural(rec['lidas'], 'matéria lida', 'matérias lidas')} e nenhuma citada",
                "texto": "A IA encontrou esses textos e preferiu outras fontes. Compare com as fontes que ela citou.",
                "ancora": "materias", "acao": "Ver as matérias"}
    return {"titulo": "Nenhuma matéria do cadastro nas respostas",
            "texto": "Compare os veículos do cadastro com os sites que as IAs mais leem.", "ancora": "fontes",
            "acao": "Ver as fontes"}


# --------------------------------------------------------------------------- montagem


def perguntas_da_pagina(t: TextoDaMarca) -> dict:
    return {
        "presenca": f"As IAs falam {t.de}?",
        "evolucao": "Está melhorando?",
        "perguntas": f"Em quais perguntas {t.pronome} aparece?",
        "concorrentes": f"Quem aparece no lugar {t.dela}?",
        "fontes": "De onde as IAs tiram as respostas?",
        "materias": "O trabalho de PR chega às respostas?",
        "confianca": "Dá para confiar nesses números?",
    }


def leitura_do_recorte(dados: dict, r: Recorte, t: TextoDaMarca) -> dict:
    grupos = classificar_perguntas(dados, r)
    coleta = conferir_coleta(dados, r, t)
    return {
        "secoes": {
            "presenca": frase_presenca(dados, r, t),
            "evolucao": frase_evolucao(dados, r, t),
            "perguntas": frase_perguntas(dados, r, t, grupos),
            "concorrentes": frase_concorrentes(dados, r, t),
            "fontes": frase_fontes(dados, r, t),
            "materias": frase_materias(dados, r, t),
            "confianca": frase_confianca(dados, r, t, coleta),
        },
        "comecar": por_onde_comecar(dados, r, t, grupos),
        "grupos_perguntas": grupos,
        "coleta": {"esperadas": coleta["esperadas"], "recebidas": coleta["recebidas"], "faltas": coleta["faltas"],
                   "custo_usd": coleta["custo_usd"], "itens": coleta["itens"]},
    }


def periodo_texto(dias: list[str]) -> str:
    if not dias:
        return "sem coleta"
    if len(dias) == 1:
        return f"rodada de {ddmm(dias[0])}"
    return f"{plural(len(dias), 'dia', 'dias')} de coleta, de {ddmm(dias[0])} a {ddmm(dias[-1])}"


ANTERIOR = {"ultima": "a rodada anterior", "4sem": "as 4 semanas anteriores", "tudo": "o período anterior"}


def _definicoes(t: TextoDaMarca) -> dict:
    """As quatro métricas da presença: nome, definição de uma linha e o "Como ler" (o que mede, a conta, o que fazer)."""
    bruto = {
        "mencionada": ("Presença no texto", f"respostas em que {t.sujeito} aparece pelo nome.",
                       f"Em quantas respostas {t.sujeito} aparece pelo nome. É a medida mais direta de lembrança.",
                       "Respostas em que a marca aparece, divididas pelas respostas válidas.",
                       "Compare as IAs. Onde a marca aparece pouco, veja em Fontes quais sites aquela IA lê: é neles "
                       "que a marca precisa estar."),
        "nas_fontes": ("Site consultado",
                       f"respostas em que o site {t.de} estava entre as páginas que a IA abriu para responder.",
                       f"Em quantas respostas a IA abriu o site {t.de} antes de responder, mesmo sem mostrar como "
                       "fonte.",
                       "Respostas com o site da marca entre as páginas lidas, divididas pelas respostas válidas.",
                       "Site lido e pouco citado indica que a IA encontra a página e prefere outras fontes. Vale rever "
                       "o que a página responde."),
        "citada": ("Site citado", f"respostas em que a IA mostrou o site {t.de} como fonte.",
                   f"Em quantas respostas a IA mostrou o site {t.de} como fonte.",
                   "Respostas com o site da marca entre as fontes citadas, divididas pelas respostas válidas.",
                   f"Compare com a presença no texto. Se a marca aparece e o site dela não é a fonte, quem fala {t.de} "
                   "são outros sites."),
        METRICA_PR: ("Com matéria de PR",
                     f"respostas em que {t.sujeito} aparece e alguma fonte é uma matéria do cadastro de PR.",
                     f"Em quantas respostas {t.sujeito} aparece e a IA usou uma matéria conquistada pelo time de PR.",
                     "Respostas em que a marca aparece e alguma fonte é uma matéria do cadastro, divididas pelas "
                     "respostas válidas. O Gemini fica fora: não mostra o endereço das páginas que lê.",
                     "É a ligação mais direta entre o trabalho de PR e a resposta da IA. Veja em Matérias quais textos "
                     "foram usados."),
    }
    return {m: {"nome": nome, "definicao": f"{nome}: {definicao}", "mede": mede, "conta": conta, "fazer": fazer}
            for m, (nome, definicao, mede, conta, fazer) in bruto.items()}


def textos_da_secao_1(dados: dict, t: TextoDaMarca, filtros: dict[str, str]) -> dict:
    """``textos.pagina``: as frases do recorte e da seção 1 (presença), prontas, para o painel estático e o app.

    Contrato com o app do SaaS (MOT-419, ``app/src/painel/tipos.ts``). Marcador entre chaves é trocado por número já
    formatado (porcentagem, inteiro, "N pontos"), nunca por texto: ``{janela}``, ``{filtro}`` e ``{motor}`` da frase
    do recorte viram os seletores. As opções vêm na ordem de exibição, como pares ``[valor, rótulo]``.
    """
    motores = dados["motores"]
    ultima = dados["janelas"]["ultima"]["dias"]
    opcoes_motor = [["cada", "em cada IA, lado a lado" if len(motores) > 1 else "na IA"]]
    opcoes_motor += [[m, ia(m, "em")] for m in motores]
    if len(motores) > 1:
        opcoes_motor.append([SOMA, f"nas {'quatro' if len(motores) == 4 else len(motores)} IAs somadas"])
    return {
        "recorte": {
            "frase": "Você está vendo {janela}, nas perguntas {filtro}, {motor}.",
            "rotulos": {"janela": "Período", "filtro": "Perguntas", "motor": "IA"},
            "opcoes": {
                "janela": [["ultima", "a última rodada" + (f" ({ddmm(ultima[0])})" if ultima else "")],
                           ["4sem", "as últimas 4 semanas"], ["tudo", "todo o período"]],
                "filtro": [[f, f"{filtros[f]} ({len(dados['grupos'][f])})"] for f in FILTROS],
                "motor": opcoes_motor,
            },
            "periodo": {j: f" ({periodo_texto(dados['janelas'][j]['dias'])})" for j in JANELAS},
            "padrao": {"janela": "4sem" if dados["cobertura"]["rodadas"] > 1 else "ultima", "filtro": "sem_marca",
                       "motor": "cada"},
            "por_que": {"titulo": "Por que separar as perguntas?",
                        "texto": f"Quando a pergunta não cita {t.sujeito}, a resposta mostra se a IA lembra {t.dela} "
                                 f"por conta própria. Quando cita, mostra o que a IA sabe sobre {t.pronome}. Somar as "
                                 "duas infla o resultado, por isso a página abre só com as que não citam."},
        },
        "presenca": {
            "aba_rotulo": "Métrica",
            "metricas": _definicoes(t),
            "nota": {j: "A faixa lilás mostra onde o número provavelmente está. Quando as faixas de duas IAs se "
                        "cruzam, a diferença entre elas pode ser acaso. A última coluna compara com "
                        f"{ANTERIOR[j]}, pergunta com pergunta, e só ganha cor quando a mudança é maior que a "
                        "oscilação normal." for j in JANELAS},
            "troca_modelo": {m: f"{maiuscula(ia(m, 'sujeito'))} trocou de modelo entre os dois períodos: a mudança "
                                "mistura modelos." for m in motores},
            "como_ler": {"titulo": "Como ler este número", "mede": "O que mede", "conta": "Como é contado",
                         "fazer": "O que fazer com isso", "aqui": " Aqui: {x} de {n}."},
            "tabela": {"titulo": "A conta de cada IA",
                       "colunas": ["IA", "Modelo", "Respostas válidas", "Recusas, fora da conta", "{metrica}",
                                   "Faixa provável", "Mudança", "Período anterior"],
                       "sem_modelo": "sem resposta", "sem_medida": "sem medida", "oscilacao": ", cabe na oscilação",
                       "valor": "{est} ({x} de {n})", "faixa": "{baixo} a {alto}",
                       "mudanca": "{est} (de {baixo} a {alto})", "anterior": "{taxa}, em {dias}"},
        },
        "regua": {"unidade": "{x} de {n} respostas", "aria": "{nome}: {est}, faixa provável de {baixo} a {alto}",
                  "sem_recorte": "Sem resposta neste recorte.",
                  "sem_medida": "Sem medida: esta IA não mostra o endereço das páginas que lê.",
                  "sem_valida": "Sem resposta válida neste recorte.", "somadas": "Somadas"},
        "mudanca": {"sobe": "subiu {pontos}", "desce": "caiu {pontos}", "estavel": "sem mudança clara",
                    "sem_anterior": "sem período anterior", "sem_comparacao": "sem comparação",
                    "dica": "faixa da diferença: de {baixo} a {alto}, em {n_perguntas} com resposta nos dois "
                            "períodos"},
        "unidades": {"ponto": ["ponto", "pontos"], "pergunta": ["pergunta", "perguntas"]},
    }


def _ddmmaa(dia: str) -> str:
    return f"{dia[8:10]}/{dia[5:7]}/{dia[0:4]}"


def _como_ler(titulo: str, *itens: tuple[str, str]) -> dict:
    return {"titulo": titulo, "itens": [list(i) for i in itens]}


def _serie_da_coleta(dados: dict) -> str:
    """A nota de toda a série, na seção 7: os números são da série inteira, não do recorte, e já vão no texto."""
    s = dados["saude"]
    faltas = (f"dias sem rodada em {', '.join(_ddmmaa(d) for d in s['dias_sem_rodada'])}"
              if s["dias_sem_rodada"] else "nenhum dia sem rodada")
    testes = (f"rodadas de teste, fora da conta: {', '.join(s['rodadas_de_teste'])}" if s["rodadas_de_teste"]
              else "nenhuma rodada de teste")
    ilegiveis = (f"{plural(s['ilegiveis'], 'linha ilegível', 'linhas ilegíveis')} de {num(s['linhas_lidas'])} "
                 f"({pct(s['taxa_ilegiveis'])}), fora de todas as contas." if s["ilegiveis"]
                 else "nenhuma linha ilegível.")
    return f"Em toda a série: {faltas}; {testes}; {ilegiveis}"


def textos_das_secoes(dados: dict, t: TextoDaMarca) -> dict:
    """``textos.pagina`` das seções 2 a 7 (evolução, perguntas, concorrentes, fontes, matérias e confiança), prontos,
    para o painel estático e o app (MOT-420). Antes, essas frases ficavam escritas no JavaScript da página.

    Mesmo contrato da seção 1: marcador entre chaves é trocado por número já formatado, data, nome de IA, dado da
    resposta (domínio, modelo, motivo) ou outro texto deste mesmo JSON (uma unidade, um estado do mapa), nunca por
    frase escrita no código. O que depende só da marca ou da série inteira vai já escrito.
    Fica no código só a pontuação e a tipografia (vírgula, aspas curvas, reticências, ×).
    """
    motores = dados["motores"]
    dias_media = dados["parametros"]["media_movel"]
    media = f"Média de {dias_media} dias"
    sem_medida_ia = {m: f"{ia(m)} não mostra o endereço das páginas que lê" for m in motores}
    return {
        "comum": {"lista_e": " e ", "e_mais": " e mais {n}", "tabela": "Tabela", "sem_dado": "sem dado"},
        "evolucao": {
            "aba_rotulo": "Métrica",
            "definicao_extra": " Os gráficos mostram todo o período; o trecho em cinza é o período escolhido no alto.",
            "sem_medida": {m: f"Sem medida. {sem_medida_ia[m]}, então não dá para reconhecer as matérias."
                           for m in motores},
            "eventos": {"modelo": "troca de modelo", "pool_versao": "perguntas mudaram",
                        "config_versao": "configuração mudou"},
            "grafico_aria": "{nome}, {metrica}, dia a dia",
            "setas": "Use as setas para percorrer os dias",
            "dica": {"dia": "{dia}, {nome}",
                     "valor": "{metrica}: {est} ({x} de {n} respostas; faixa provável de {baixo} a {alto})",
                     "sem_valor": "{metrica}: sem resposta válida",
                     "media": f"{media}: {{est}} ({{x}} de {{n}}; faixa de {{baixo}} a {{alto}})",
                     "sem_media": f"{media}: faltam dias de coleta",
                     "recusas": "{recusas}, fora da conta"},
            "legenda_mudanca": "de {antes} para {agora} no período",
            "legenda_media": f"média de {dias_media} dias: {{est}}",
            "falta": {"um": f"{media}: falta 1 dia de coleta", "varios": f"{media}: faltam {{n}} dias de coleta",
                      "fim_troca": " desde a troca de modelo.", "fim": "."},
            "legenda": {"ponto": "um dia de coleta", "linha": f"média de {dias_media} dias",
                        "faixa": "onde o número provavelmente está",
                        "evento": "troca de modelo, de perguntas ou de configuração",
                        "periodo": "período escolhido", "vazio": "dia sem resposta válida"},
            "tabela": {"titulo": "Tabela dos dias", "dia": "Dia", "sem_medida": "sem medida",
                       "valor": "{est} ({x} de {n})", "sem_resposta": "sem resposta", "media": "média {est}",
                       "sem_media": "sem média"},
            "como_ler": _como_ler(
                "Como ler estes gráficos",
                ("O que mostram", f"Cada ponto é um dia de coleta. A linha é a média dos últimos {dias_media} dias, "
                                  "que tira o sobe e desce de um dia para o outro."),
                ("Marcas no gráfico", "A linha tracejada marca o dia em que a IA trocou de modelo, ou em que as "
                                      "perguntas ou a configuração mudaram. Depois de uma troca de "
                                      "modelo, a média recomeça."),
                ("O que fazer com isso", "Leia a tendência pela linha, porque um ponto sozinho oscila demais. Para "
                                         "ver o efeito de uma matéria, compare a linha antes e depois da "
                                         "publicação.")),
        },
        "perguntas": {
            "aba_rotulo": "Quais perguntas",
            "grupos": {"todas": "Todas ({n})", "aparece": f"{t.Sujeito} aparece ({{n}})",
                       "concorrentes": "Só concorrentes ({n})", "ninguem": f"Nenhuma {t.categoria} ({{n}})",
                       "sem_resposta": "Sem resposta ({n})"},
            "vazio": "Nenhuma pergunta neste grupo, no recorte escolhido.",
            "cabeca": {"pergunta": "Pergunta", "quem": f"Quem aparece quando {t.sujeito} não aparece"},
            "fora": "fora das perguntas atuais",
            "lugar_sem_resposta": "Sem resposta",
            "lugar_ninguem": f"Nenhuma {t.categoria} acompanhada",
            "celula": "{nome}: apareceu em {x} de {respostas}",
            "celula_sem": "{nome}: sem resposta válida",
            "nota_ordem": "Um quadrado por IA, nesta ordem: {ias}. ",
            "nota": f"Quanto mais cheio, em mais respostas {t.sujeito} apareceu naquela pergunta no período. "
                    "Quadrado tracejado: sem resposta válida.",
            "aspa": {"sem_resposta": "Sem resposta no período.", "sem_texto": "(sem texto)",
                     "cabeca": "resposta de {dia}", "sem_marca": f", sem {t.sujeito}",
                     "fontes_rotulo": "Fontes. ", "leu": "Leu {paginas} e citou {citadas}",
                     "nenhuma_pagina": "Nenhuma página lida.", "sem_endereco": "sem endereço",
                     "pesquisou_rotulo": "O que a IA pesquisou. ", "sem_busca": "Não fez busca.",
                     "frequentes_rotulo": "Buscas mais frequentes no período. ",
                     "inteira": "Resposta inteira e fontes", "modelo": "Modelo {modelo}.",
                     "sem_endereco_legivel": "sem endereço legível", "citada": ", citada", "lida": ", lida"},
            "mapa": {"titulo": "Mapa dia a dia", "aba_rotulo": "IA do mapa",
                     "nota": "Todo o período. Cada linha é uma pergunta e cada quadrado, um dia de coleta.",
                     "nota_uma_ia": {m: f"Todo o período. Cada linha é uma pergunta e cada quadrado, um dia de "
                                        f"coleta {ia(m, 'em')}." for m in motores},
                     "dia": "{dia}: {estado}",
                     "estados": {"S": "apareceu", "N": "não apareceu", "-": "sem resposta (erro na coleta)",
                                 "R": "recusada"}},
            "tabela": {"titulo": "Tabela por pergunta",
                       "nota": "Presença no texto por pergunta, no período escolhido. A faixa trata os dias da "
                               "mesma pergunta como sorteios independentes.",
                       "colunas": {"pergunta": "Pergunta", "funcao": "Função e tipo",
                                   "concorrentes": "Concorrentes quando a marca não aparece"},
                       "com_marca": ", com o nome da marca", "valor": "{est} ({x} de {n})",
                       "faixa": "{baixo} a {alto}", "recusas": ", {recusas}", "sem_resposta": "sem resposta",
                       "nenhum": "nenhum"},
            "como_ler": _como_ler(
                "Como ler esta lista",
                ("O que mostra", f"Pergunta a pergunta, se {t.sujeito} aparece na resposta de cada IA e quem aparece "
                                 f"quando {t.pronome} fica de fora."),
                ("O que a IA pesquisou", "Ao abrir uma pergunta, você vê a resposta mais recente, as buscas que a IA "
                                         "fez e os sites que ela leu antes de responder."),
                ("O que fazer com isso", f"Pergunta com concorrente e sem {t.sujeito} é pauta. Os sites lidos naquela "
                                         "resposta mostram onde a marca precisa aparecer.")),
        },
        "concorrentes": {
            "soma": "As IAs somadas. Escolha uma IA no alto para ver o ranking dela.",
            "cabeca": {"marca": maiuscula(t.categoria), "presenca": "Presença no texto",
                       "fatia": "Fatia de menções", "posicao": "Posição média"},
            "instavel": "instável",
            "semanas": {"titulo": "Semana a semana",
                        "nota": "Presença no texto por semana, em todo o período. O período escolhido no alto não "
                                "muda esta tabela; as perguntas e a IA, sim.",
                        "marca": maiuscula(t.categoria), "semana": "semana de {dia}", "sem_coleta": "sem coleta"},
            "fatia": {"titulo": f"Fatia de menções {t.de}, por IA",
                      "definicao": f"De todas as vezes em que as {{n}} {t.categoria_plural} acompanhadas foram "
                                   f"citadas, quantas foram {t.de}.",
                      "regua_unidade": "aparições"},
            "completa": {"titulo": "Tabela completa",
                         "cabeca": f"{{nome}}: {{respostas}}, {{aparicoes}} de {t.categoria_plural} acompanhadas",
                         "colunas": [maiuscula(t.categoria), "Aparições", "Fatia de menções", "Faixa provável",
                                     "Posição entre as marcas"],
                         "aparicoes": "{x} de {n}", "faixa": "{baixo} a {alto}",
                         "posicao_instavel": "instável ({motivo})",
                         "posicao": "média {media} em {respostas}, primeira em {primeiro}"},
            "como_ler": _como_ler(
                "Como ler este ranking",
                ("Presença no texto", f"Em quantas respostas cada {t.categoria} aparece pelo nome. Uma resposta pode "
                                      "citar várias."),
                ("Fatia de menções", f"De todas as aparições das {t.categoria_plural} acompanhadas, quanto ficou com "
                                     "cada uma. Soma 100%. A posição média entra só como dado secundário, porque muda "
                                     "muito."),
                ("O que fazer com isso", f"Veja em Perguntas onde o líder aparece e {t.sujeito} não, e em Fontes "
                                         "quanto as IAs leem o site dele.")),
        },
        "fontes": {
            "cabeca": {"tipo": "Tipo de site", "lido": "lido pela IA", "citado": "citado como fonte",
                       "lido_e_citado": "lido e citado"},
            "tipo_aria": "lido {lido}, citado {citado}", "tipo_valor": "{lido} e {citado}",
            "nota": "{lidas} páginas lidas e {citadas} citadas, em {respostas}. Cada página conta uma vez por "
                    f"resposta. Os tipos vêm de um dicionário mantido pelo time (versão "
                    f"{dados['tipos_de_fonte']['versao']}).",
            "sites": {"titulo": "Sites mais usados",
                      "definicao": "Os endereços que mais aparecem entre as páginas lidas. A última coluna diz em "
                                   f"quantas dessas respostas {t.sujeito} estava no texto.",
                      "colunas": ["Site", "Tipo", "Lido em", "Citado em", f"Com {t.nome} no texto"],
                      "com_marca": "{x} de {n}"},
            "dominios": {"titulo": "Tabela por domínio ({n})",
                         "nota": "{total} domínios no período, {sem_tipo} ainda sem tipo",
                         "nota_corte": "; a tabela mostra os {n} mais frequentes.", "nota_fim": ".",
                         "nota_gemini": " No Gemini, o domínio vem do título da fonte.",
                         "colunas": {"dominio": "Domínio", "tipo": "Tipo", "respostas": "Respostas",
                                     "com_marca": "Com a marca no texto"},
                         "celula": "{lidas} lidas, {citadas} citadas"},
            "citacoes": {"titulo": "Fatia de citações",
                         "definicao": f"De cada 100 fontes que a IA mostrou, quantas eram do site {t.de}.",
                         "regua_unidade": "citações",
                         "sem_site": f"Sem medida: nenhum domínio {t.de} está cadastrado.",
                         "completa": "Tabela completa, com os concorrentes",
                         "completa_nota": f"A mesma conta para cada {t.categoria} com site cadastrado.",
                         "cabeca": "{nome}: {citacoes}", "sem_dominio": ", {n} sem endereço legível",
                         "colunas": ["Marca", "Domínios", "Fatia de citações", "Faixa provável"],
                         "valor": "{est} ({x} de {n})", "sem_citacao": "sem citação", "faixa": "{baixo} a {alto}"},
            "quadrantes": {"titulo": f"Quando o site {t.de} é citado, a marca aparece mais?",
                           "definicao": f"Compara as respostas em que a IA mostrou o site {t.de} como fonte com as "
                                        "respostas em que não mostrou",
                           "definicao_somadas": ", nas IAs somadas.", "definicao_fim": ".",
                           "de_cada": "{n} de cada 10",
                           "com": f"respostas falam {t.de} quando o site {t.dela} é citado ({{x}} de {{n}}).",
                           "sem": f"respostas falam {t.de} quando o site {t.dela} não é citado ({{x}} de {{n}}).",
                           "conta": "A conta completa",
                           "nota": "Razão de chances: {razao}. As duas coisas andam juntas, o que não prova que "
                                   "uma causa a outra.",
                           "razao": "{razao}, com faixa de {baixo} a {alto}",
                           "razao_corrigida": " (0,5 somado a cada célula, porque havia célula zero)",
                           "razao_sem": "sem estimativa (uma linha ou coluna da tabela está vazia)",
                           "cabecas": {"site_citado": "Site citado", "site_nao_citado": "Site não citado",
                                       "marca_no_texto": "Marca no texto", "marca_fora": "Marca fora do texto"},
                           "colunas": ["IA", "Razão de chances", "Respostas"]},
            "links": {"titulo": "Links que as IAs usaram",
                      "definicao": "Página por página, em todo o período e em todas as perguntas, sem o recorte do "
                                   "alto. O Gemini fica fora: o endereço de cada fonte dele é um redirecionador do "
                                   "Google, diferente a cada resposta.",
                      "tabela": "Tabela por link ({n} de {total})",
                      "colunas": {"link": "Link", "tipo": "Tipo", "respostas": "Respostas", "com_marca": "Com a marca",
                                  "primeira": "Primeira vez", "semana": "Por semana"},
                      "citado": ", citado em {dia}", "nunca": ", nunca citado",
                      "barras_aria": "por semana: {valores}", "barras_dica": "semana de {dia}: {respostas}"},
            "como_ler": _como_ler(
                "Como ler as fontes",
                ("Lido e citado", "Lido: a página estava entre as que a IA abriu para responder. Citado: a IA mostrou "
                                  "a página como fonte na resposta."),
                ("Tipo de site", "Cada endereço é classificado por um dicionário mantido pelo time. O que ainda não "
                                 "tem tipo aparece como “ainda sem tipo”."),
                ("O que fazer com isso", "Veículos e rankings desta lista são alvos de relacionamento. É o que a IA lê "
                                         "antes de responder sobre o seu mercado.")),
        },
        "materias": {
            "sem_cadastro": f"Nenhuma matéria cadastrada para {t.sujeito}. O cadastro fica em config/geo/links/"
                            f"{dados['marca']['slug']}.toml.",
            "sem_medida": {m: f"Sem medida {ia(m, 'em')}: a IA não mostra o endereço das páginas que lê. Escolha "
                              "outra IA no alto." for m in motores},
            "citada": "citada", "lida": "lida",
            "clipping_citada": ": citada", "clipping_lida": ": lida",
            "legenda_lida": "lida pela IA", "legenda_citada": "citada como fonte. ",
            "fora": "{ias} não entra nesta conta, porque não mostra o endereço das páginas que lê.",
            "usadas": {"titulo": "Matérias que as IAs usaram",
                       "colunas": ["Matéria", "Veículo", "Publicada em", "Quem usou", "Respostas", "Uso",
                                   "Até a 1ª citação"],
                       "com_marca": f"{{n}} com {t.nome}",
                       "vazio": "Nenhuma matéria do cadastro foi lida ou citada neste recorte.",
                       "nota": "O tempo até a primeira citação só é medido para matéria publicada depois do início "
                               "da coleta."},
            "cadastro": {"titulo": "Cadastro inteiro ({n})",
                         "colunas": ["Matéria", "Veículo", "Tipo", "Publicada em", "Neste recorte",
                                     "Desde o início da coleta"],
                         "uso": "{uso} em {respostas}", "nao_apareceu": "não apareceu",
                         "tipos": {"materia": "matéria", "conteudo_de_marca": "conteúdo de marca",
                                   "release": "release"}},
            "como_ler": _como_ler(
                "Como ler esta parte",
                ("O que mede", "Quantas matérias do cadastro de PR apareceram entre as fontes das respostas, lidas "
                               "ou citadas."),
                ("De onde vem o cadastro", "Das planilhas de resultados do time de PR. Matéria que não está no "
                                           "cadastro não é reconhecida."),
                ("O que fazer com isso", "Matéria citada é a prova de que o trabalho de PR chegou à resposta. Veja o "
                                         "que as citadas têm em comum: veículo, tema e data.")),
        },
        "confianca": {
            "limites": "Limites desta medição",
            "coleta": "Coleta dia a dia, por IA",
            "colunas": ["Rodada", "IA", "Esperadas", "Recebidas", "Sem resposta", "Recusadas", "Cortadas",
                        "Sem fonte", "Sem busca", "Modelo", "Buscas", "Tokens de entrada", "Tokens de saída",
                        "Custo (US$)"],
            "rodada_teste": "{rodada} (teste)", "teste": "teste", "sem_resposta": "sem resposta",
            "sem_contagem": " ({n} sem contagem)", "sem_estimativa": " ({n} sem estimativa)",
            "custo": "Custo no período: US$ {custo}", "custo_por_dia": ", ou US$ {por_dia} por dia de coleta.",
            "custo_fim": ".",
            "serie": _serie_da_coleta(dados),
        },
        "unidades": {
            "resposta": ["resposta", "respostas"], "resposta_valida": ["resposta válida", "respostas válidas"],
            "recusa": ["recusa", "recusas"], "pagina": ["página", "páginas"], "dia": ["dia", "dias"],
            "aparicao": ["aparição", "aparições"], "fonte_citada": ["fonte citada", "fontes citadas"],
            "linha_ilegivel": ["linha ilegível", "linhas ilegíveis"],
            "linha_outra_marca": ["linha de outra marca", "linhas de outra marca"],
        },
    }


def _juntar_paginas(secao_1: dict, secoes: dict) -> dict:
    """As duas partes de ``textos.pagina``; as unidades das seções 2 a 7 entram junto com as da seção 1."""
    unidades = {**secao_1["unidades"], **secoes["unidades"]}
    return {**secao_1, **secoes, "unidades": unidades}


def textos_da_pagina(dados: dict, t: TextoDaMarca) -> dict:
    motores = dados["motores"]
    n = dados["saude"]["esperadas_por_motor"]
    filtros = {"sem_marca": f"que não citam {t.sujeito}", "com_marca": f"que citam {t.sujeito}", "todas": "todas"}
    return {
        "marca": t.como_dict(),
        "titulo": f"{t.Sujeito} nas respostas das IAs",
        "metodo": f"Todo dia, as mesmas {n} perguntas vão {lista([ia(m, 'a') for m in motores])}, com a busca "
                  "na web ligada. Abaixo, o que elas responderam.",
        "perguntas": perguntas_da_pagina(t),
        "ias": {m: {k: ia(m, k) for k in ("nome", "sujeito", "de", "em", "a")} for m in motores},
        "tipos": {k: v[0].replace("Site da marca", f"Site {t.de}") for k, v in TIPOS.items()},
        "filtros": filtros,
        "regra_sinal": {"firme_margem": FIRME_MARGEM, "firme_rodadas": FIRME_RODADAS,
                        "indicativo_margem": INDICATIVO_MARGEM, "indicativo_rodadas": INDICATIVO_RODADAS},
        "pagina": _juntar_paginas(textos_da_secao_1(dados, t, filtros), textos_das_secoes(dados, t)),
    }


def montar_leitura(dados: dict, t: TextoDaMarca) -> dict:
    """A leitura de todos os recortes: ``[janela][filtro][motor ou soma]``. "Cada IA, lado a lado" usa a soma."""
    saida: dict = {}
    for janela in JANELAS:
        saida[janela] = {}
        for filtro in FILTROS:
            saida[janela][filtro] = {}
            for motor in [*dados["motores"], SOMA]:
                saida[janela][filtro][motor] = leitura_do_recorte(dados, Recorte(janela, filtro, motor), t)
    return saida
