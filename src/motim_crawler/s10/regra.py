"""Regra de classificação do S10 (versão ``VERSAO_REGRA``).

Lê o título e o resumo de uma matéria e decide, nesta ordem:

1. tem trecho que prova? Sem título, ``sem_trecho``;
2. é operação de empresa? Fundo levantando fundo, investimento em fábrica,
   compra de ativo, recompra e parceria sem capital são ``fora_do_tema``;
3. o fato está feito ou assinado? Negociação, intenção e rumor são ``boato``;
4. a matéria diz o tipo? Vale o tipo dito;
5. sem tipo dito, dá para inferir pelo valor? Vale com confiança baixa;
6. nada disso: operação sem subtipo, para revisão.

A regra é pura: não lê rede nem banco. O que ela não consegue decidir fica
marcado para revisão; ela nunca chuta. Faixas de valor e câmbio são hipótese
e vêm da configuração.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field, replace

from motim_crawler.s10.texto import cargo_antes_do_nome, parece_pessoa, plano, valor_em_dinheiro

OPERACAO = "operacao"
BOATO = "boato"
FORA_DO_TEMA = "fora_do_tema"
SEM_TRECHO = "sem_trecho"

INVESTIMENTO = "investimento"
DIVIDA = "divida"
OFERTA = "oferta"
MA = "ma"

# Subtipos da operação. No M&A a direção (comprou, foi comprada) é de cada
# parte, não da operação.
FAMILIA_DO_SUBTIPO = {
    "anjo": INVESTIMENTO, "pre_semente": INVESTIMENTO, "semente": INVESTIMENTO, "serie_a": INVESTIMENTO,
    "serie_b": INVESTIMENTO, "serie_c_mais": INVESTIMENTO, "crescimento": INVESTIMENTO,
    "private_equity": INVESTIMENTO, "corporate": INVESTIMENTO,
    "divida": DIVIDA, "abertura_capital": OFERTA, "ma_aquisicao": MA, "ma_fusao": MA,
}

# Tipo dito, em ordem de precedência (rodada antes de dívida: "Série C e linha
# de financiamento" é série C, com a dívida anotada).
_TIPOS_DITOS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("pre_semente", re.compile(r"pre[- ]?seed|pre[- ]?semente|aceleradora|programa de aceleracao|crowdfunding")),
    ("anjo", re.compile(r"investidor(es)?[- ]anjo|investimento[- ]anjo|rede de anjos|\banjos\b|\bangels?\b")),
    ("semente", re.compile(r"pre[- ]seri[ea]s? a\b|ponte para a serie a|\bseed\b|rodada semente|capital semente")),
    ("serie_c_mais", re.compile(r"\bseri[ea]s? [c-h]\b")),
    ("serie_b", re.compile(r"\bseri[ea]s? b\b")),
    ("serie_a", re.compile(r"\bseri[ea]s? a\b")),
    ("crescimento", re.compile(r"rodada de crescimento|growth equity|late stage")),
    ("abertura_capital", re.compile(r"\bipo\b|abertura de capital|oferta publica (inicial|de acoes)|oferta subsequente|"
                                    r"follow-?on|aumento de capital|oferta de acoes")),
    ("private_equity", re.compile(r"private equity|fundo de pe\b")),
    ("corporate", re.compile(r"corporate venture|\bcvc\b|investimento estrategico")),
    ("divida", re.compile(r"debentures?|notas? comercia(l|is)|\bfidcs?\b|\bcris?\b|\bcras?\b|venture debt|"
                          r"linha de credito|emissao de divida")),
)
_DIVIDA_JUNTO = re.compile(r"debentures?|venture debt|linha de (credito|financiamento)|\bdivida\b|\bfidcs?\b")
_EXTENSAO = re.compile(r"extens(ao|ion)")

# Verbos do fato feito. O sujeito da frase é o que vem antes do verbo.
_VERBO_CAPTACAO = re.compile(
    r"\b(capta|captou|captam|levanta|levantou|recebe|recebeu|recebem|fecha|fechou|conclui|concluiu|garante|garantiu|"
    r"atrai|atraiu|obtem|obteve|emite|emitiu|anuncia|anunciou|anunciam|anunciaram|concluem|fecham|protocola|"
    r"protocolou|registra|registrou|precifica|"
    r"precificou|faz|realiza|realizou|aprova|aprovou|raises?|raised|secures?|secured|closes|closed|lands|bags|"
    r"receives?|received|announces?|announced)\b")
_VERBO_COMPRA = re.compile(
    r"\b(adquire|adquiriu|adquirira|compra|comprou|comprara|incorpora|incorporou|arremata|arrematou|"
    r"acquires?|acquired|buys|bought|"
    r"(?:assina|assinou|fecha|fechou) acordo para (?:comprar|adquirir)|"
    r"(?:conclui|concluiu|anuncia|anunciou) a? ?(?:compra|aquisicao) d[aeo]s?)\b")
_PASSIVA = re.compile(r"\b(?:e|foi|sera) (?:comprada|adquirida|vendida|incorporada) (?:por|pel[ao]|para|a[o]?)\b|"
                      r"\b(?:is|was|to be) (?:acquired|bought) by\b")
_FUSAO = re.compile(r"\bfus(ao|oes)\b|\bse fund(e|em|iu|iram)\b|combinacao de negocios|\bmerge[sd]?\b|\bmerger\b")
_TERMO_INVESTIMENTO = re.compile(r"\b(rodada|aporte|aportes|investimento|captacao|funding|capta|captou|captar|levanta|levantou|levantar|"
    r"round|raises?|raised|investment)\b")

# Operação dita no infinitivo ("avalia comprar", "estuda abrir capital"): só serve para reconhecer o boato.
_TERMO_INTENCAO = re.compile(r"\b(abrir capital|comprar|adquirir|vender|fundir)\b")

# Negociação, intenção e rumor. Vale como boato quando vem antes do fato.
_BOATO = re.compile(
    r"\b(negocia|negociam|negociacao|estuda|estudam|avalia|avaliam|busca|buscam|planeja|planejam|pretende|pretendem|"
    r"quer|querem|mira|miram|prepara|preparam|deve|devem|pode|podem|cogita|cogitam|sonda|sondam|em conversas|"
    r"segundo fontes|dizem fontes|rumor|rumores|especula|avaliando|com meta de|nao vinculante|"
    r"abr(?:e|iu) (?:a |sua )?(?:primeira |nova )?rodada|in talks|plans to|seeks to)\b")
_ACORDO_ASSINADO = re.compile(r"\b(assina|assinou|fecha|fechou) acordo\b")

# O que não é operação de empresa.
_FORA = (
    ("fundo levantando fundo", re.compile(
        r"\b(capta|captou|levanta|levantou|lanca|lancou|fecha|fechou)\s+(?:(?:o|um|seu|novo|primeiro|segundo|terceiro|quarto)\s+)*"
        r"(?:fundo|veiculo de investimento)\b")),
    ("investimento em fábrica, loja ou tecnologia", re.compile(
        r"\b(investe|investira|investiu|vai investir)\b.{0,40}\b(em|na|no|para)\b.{0,30}"
        r"\b(fabrica|planta|loja|lojas|unidade|unidades|centro|expansao|data ?center|tecnologia|frota|obras?)\b")),
    ("compra de ativo, não de empresa", re.compile(
        r"\b(compra|comprou|adquire|adquiriu)\s+(?:\w+\s+){0,2}"
        r"(lojas|postos|imoveis|imovel|terrenos?|usinas?|fazendas?|carteira|aeronaves?|navios?|galpoes|galpao|"
        r"shoppings?|portfolio|ativos?)\b")),
    ("recompra de ações", re.compile(r"\brecompra de acoes\b")),
)
_PARCERIA = re.compile(r"\b(parceria|joint venture|acordo comercial)\b")
_PERCENTUAL = re.compile(r"(\d{1,3}(?:[.,]\d+)?)% d[aeo]")
_FATIA = re.compile(r"\b(fatia|participacao minoritaria|participacao)\b")
_CONTROLE = re.compile(r"\bcontrole\b|100%|\btotalidade\b")
_FATO_NOMINAL = re.compile(r"^(com|apos|depois de)\s+(?:(?:novo|nova|um|uma)\s+)?(aporte|rodada|investimento|captacao|seri[ea]s? [a-h]\b|seed)")


def _e_minoritaria(t: str) -> bool:
    """Compra de menos da metade, sem controle: é investimento, não M&A."""
    if _CONTROLE.search(t):
        return False
    percentual = _PERCENTUAL.search(t)
    if percentual:
        return float(percentual.group(1).replace(",", ".")) < 50
    return bool(_FATIA.search(t))

_DESCRITORES = frozenset({
    "a", "o", "as", "os", "startup", "fintech", "healthtech", "edtech", "agtech", "agritech", "insurtech", "proptech",
    "retailtech", "legaltech", "hrtech", "logtech", "foodtech", "martech", "govtech", "climatetech", "biotech",
    "empresa", "companhia", "plataforma", "unicornio", "scale-up", "scaleup", "varejista", "operadora", "gestora",
    "rede", "exclusivo", "exclusiva",
})
_LIGACAO = frozenset({"de", "do", "da", "dos", "das", "e", "&"})
_CORTE_NOME = re.compile(r"\s+(?:por|em|com|para|ap[oó]s|e amplia|e entra|e refor[cç]a|e expande|e mira)\s+|[,;:(]|\s+-\s+")
_PREFIXO_ALVO = re.compile(
    r"^(?:o controle d[aeo]s?|a totalidade d[aeo]s?|100% d[aeo]s?|\d{1,3}(?:[.,]\d+)?% d[aeo]s?|"
    r"participa[cç][aã]o (?:de \d{1,3}(?:[.,]\d+)?% )?(?:na|no|da|do)|fatia (?:na|no|da|do)|a|o|as|os)\s+", re.IGNORECASE)


@dataclass(frozen=True)
class Faixas:
    """Faixas de valor em reais para inferir o tipo. Hipótese até medir."""

    cambio: dict[str, float] = field(default_factory=lambda: {"BRL": 1.0, "USD": 5.5, "EUR": 6.0})
    # (teto em reais, subtipo): o primeiro teto maior que o valor decide.
    tetos: tuple[tuple[float, str], ...] = (
        (5e6, "pre_semente"), (25e6, "semente"), (100e6, "serie_a"), (300e6, "serie_b"), (float("inf"), "serie_c_mais"))

    def em_reais(self, valor: float, moeda: str) -> float | None:
        taxa = self.cambio.get(moeda)
        return valor * taxa if taxa else None

    def subtipo(self, valor_brl: float) -> str:
        return next(subtipo for teto, subtipo in self.tetos if valor_brl < teto)


@dataclass(frozen=True)
class Leitura:
    leitura: str
    motivo: str | None = None
    familia: str | None = None
    subtipo: str | None = None
    # "dito", "inferido" ou "sem_base".
    origem: str | None = None
    inferido_por: str | None = None
    tipo_dito: str | None = None
    valor: float | None = None
    moeda: str | None = None
    valor_brl: float | None = None
    extensao: bool = False
    divida_junto: bool = False
    empresa: str | None = None
    contraparte: str | None = None
    # A contraparte tinha cara de pessoa física e foi tirada: o nome não é guardado.
    contraparte_pessoa: bool = False

    @property
    def conta(self) -> bool:
        return self.leitura == OPERACAO


def _so_minuscula(palavra: str) -> bool:
    return not any(c.isupper() or c.isdigit() for c in palavra)


def _nome_no_inicio(palavras: list[str]) -> str | None:
    """Tira descritor e palavra comum da frente e junta as palavras do nome."""
    while palavras and (plano(palavras[0]) in _DESCRITORES or _so_minuscula(palavras[0])):
        palavras.pop(0)  # "Startup de logística Acme" vira "Acme"
    nome: list[str] = []
    for palavra in palavras:
        if not _so_minuscula(palavra) or plano(palavra) in _LIGACAO:
            nome.append(palavra)
        else:
            break
    while nome and plano(nome[-1]) in _LIGACAO:
        nome.pop()
    texto = " ".join(nome).strip(" .-")
    return texto or None


def _nome_antes(original: str, fim: int) -> str | None:
    """O nome da empresa logo antes do verbo: as palavras do nome coladas nele.

    Lê de trás para frente, do verbo até a primeira palavra comum, para servir
    também a frase que não começa pela empresa ("Com modelo novo, a Acme captou").
    """
    palavras = original[:fim].split(",")[-1].split()
    nome: list[str] = []
    for palavra in reversed(palavras):
        if not _so_minuscula(palavra) or (nome and plano(palavra) in _LIGACAO):
            nome.insert(0, palavra)
        else:
            break
    return _nome_no_inicio(nome)


def _nome_depois(original: str, inicio: int) -> str | None:
    """O nome da empresa logo depois do verbo de compra."""
    resto = original[inicio:].strip()
    for _ in range(2):  # "o controle da" e depois "a"
        resto = _PREFIXO_ALVO.sub("", resto)
    return _nome_no_inicio(_CORTE_NOME.split(resto, maxsplit=1)[0].split())


def _posicao_no_original(original: str, texto_plano: str, posicao: int) -> int:
    """A posição no texto original que corresponde a uma posição do texto plano."""
    # ``plano`` só tira acento e junta espaços, então a contagem de palavras bate.
    palavras_antes = len(texto_plano[:posicao].split())
    palavras = original.split()
    return len(" ".join(palavras[:palavras_antes])) + (1 if palavras_antes else 0)


def ler_materia(titulo: str, resumo: str = "", faixas: Faixas | None = None) -> Leitura:
    """Classifica uma matéria pelo título e pelo resumo.

    Nome com cara de pessoa física não vai para os campos estruturados: a
    contraparte sai (e fica marcada), e a empresa fica sem identificar. Conta
    também o nome que o título apresenta com um cargo antes ("pelo empresário").
    """
    lida = _ler(titulo, resumo, faixas)
    pessoa = lambda nome: parece_pessoa(nome) or cargo_antes_do_nome(titulo, nome)  # noqa: E731
    if lida.contraparte and pessoa(lida.contraparte):
        lida = replace(lida, contraparte=None, contraparte_pessoa=True)
    if lida.empresa and pessoa(lida.empresa):
        lida = replace(lida, empresa=None)
    return lida


def _ler(titulo: str, resumo: str, faixas: Faixas | None) -> Leitura:
    faixas = faixas or Faixas()
    titulo = " ".join((titulo or "").split())
    if not titulo:
        return Leitura(SEM_TRECHO, "matéria sem título")
    t = plano(titulo)
    tudo = plano(f"{titulo}. {resumo or ''}")

    for motivo, padrao in _FORA:
        if padrao.search(t):
            return Leitura(FORA_DO_TEMA, motivo)

    compra = _VERBO_COMPRA.search(t)
    passiva = _PASSIVA.search(t)
    fusao = _FUSAO.search(t)
    captacao = _VERBO_CAPTACAO.search(t)
    tipo = next(((subtipo, achado) for subtipo, padrao in _TIPOS_DITOS if (achado := padrao.search(t))), None)
    if tipo is None:
        tipo = next(((subtipo, achado) for subtipo, padrao in _TIPOS_DITOS if (achado := padrao.search(tudo))), None)
    fato = min((m.start() for m in (compra, passiva, fusao, captacao, _FATO_NOMINAL.search(t)) if m), default=None)

    tem_operacao = bool(compra or passiva or fusao or tipo or _TERMO_INVESTIMENTO.search(t) or _TERMO_INTENCAO.search(t))
    if not tem_operacao:
        return Leitura(FORA_DO_TEMA, "sem termo de investimento nem de M&A no título")

    boato = _BOATO.search(t)
    if boato and not _ACORDO_ASSINADO.search(t) and (fato is None or boato.start() < fato):
        return Leitura(BOATO, f"negociação ou intenção: \"{boato.group(0)}\"")

    dinheiro = valor_em_dinheiro(titulo) or valor_em_dinheiro(resumo or "")
    valor, moeda = dinheiro if dinheiro else (None, None)
    valor_brl = faixas.em_reais(valor, moeda) if valor is not None and moeda else None

    # M&A: compra de controle, voz passiva ou fusão. Minoritária não é M&A.
    if compra or passiva or fusao:
        minoritaria = _e_minoritaria(t)
        if fusao and not compra and not passiva:
            # As duas empresas vêm antes do verbo ("Acme e Lumen anunciam fusão").
            corte = captacao.start() if captacao and captacao.start() < fusao.start() else fusao.start()
            nomes = _nome_antes(titulo, _posicao_no_original(titulo, t, corte))
            primeira, _, segunda = (nomes or "").partition(" e ")
            return Leitura(OPERACAO, None, MA, "ma_fusao", "dito", None, fusao.group(0), valor, moeda, valor_brl,
                           empresa=primeira.strip() or None, contraparte=segunda.strip() or None)
        if passiva and not compra:
            comprada = _nome_antes(titulo, _posicao_no_original(titulo, t, passiva.start()))
            compradora = _nome_depois(titulo, _posicao_no_original(titulo, t, passiva.end()))
        else:
            compradora = _nome_antes(titulo, _posicao_no_original(titulo, t, compra.start()))
            comprada = _nome_depois(titulo, _posicao_no_original(titulo, t, compra.end()))
        if minoritaria:
            # Compra de fatia sem controle: investimento na empresa que recebeu, não M&A.
            return Leitura(OPERACAO, None, INVESTIMENTO, "corporate", "inferido", "contraparte", "compra de participação",
                           valor, moeda, valor_brl, empresa=comprada, contraparte=compradora)
        return Leitura(OPERACAO, None, MA, "ma_aquisicao", "dito", None, (compra or passiva).group(0), valor, moeda,
                       valor_brl, empresa=comprada, contraparte=compradora)

    if _PARCERIA.search(t) and not _TERMO_INVESTIMENTO.search(t) and not tipo:
        return Leitura(FORA_DO_TEMA, "parceria sem troca de capital")

    empresa = _nome_antes(titulo, _posicao_no_original(titulo, t, captacao.start())) if captacao else None
    if tipo:
        subtipo, achado = tipo
        return Leitura(OPERACAO, None, FAMILIA_DO_SUBTIPO[subtipo], subtipo, "dito", None, achado.group(0), valor, moeda,
                       valor_brl, extensao=bool(_EXTENSAO.search(tudo)),
                       divida_junto=subtipo != "divida" and bool(_DIVIDA_JUNTO.search(tudo)), empresa=empresa)
    if valor_brl is not None:
        return Leitura(OPERACAO, None, INVESTIMENTO, faixas.subtipo(valor_brl), "inferido", "valor", None, valor, moeda,
                       valor_brl, empresa=empresa)
    return Leitura(OPERACAO, "tipo não dito e sem valor: revisar", INVESTIMENTO, None, "sem_base", None, None,
                   empresa=empresa)


def confianca(leitura: Leitura, fonte_da_lista: bool) -> str:
    """Confiança de uma matéria só. A junção das matérias pode baixá-la."""
    if leitura.origem == "dito":
        return "alta" if fonte_da_lista else "media"
    return "baixa"
