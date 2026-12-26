"""Texto do S10: chaves de nome e de URL, veículo e valor em dinheiro."""

from __future__ import annotations

import re
import unicodedata
from urllib.parse import urlsplit

_NAO_ALFANUMERICO = re.compile(r"[^a-z0-9]+")
_ESPACOS = re.compile(r"\s+")
_TAG = re.compile(r"<[^>]+>")
_ATIVOS_NO_LOG = frozenset("\\|[]`<>")


def plano(texto: str) -> str:
    """Minúsculo, sem acento e com um espaço só. É o texto que as regras leem."""
    decomposto = unicodedata.normalize("NFKD", texto or "")
    sem_acento = "".join(c for c in decomposto if not unicodedata.combining(c))
    return _ESPACOS.sub(" ", sem_acento.lower()).strip()


_COMBINANTES = re.compile("[\u0300-\u036f]")


def nome_chave(nome: str) -> str:
    """A chave do nome da empresa: a mesma de ``banco_central.s10_nome_chave``.

    Os mesmos passos, na mesma ordem, dos dois lados: decomposição NFKD, tira os
    sinais combinantes (U+0300 a U+036F), minúsculas e só letras e números. Os
    pares de ``banco_central/testes/s10/1_captura_e_decisao.sql`` são conferidos
    contra esta função.
    """
    decomposto = unicodedata.normalize("NFKD", nome or "")
    return _NAO_ALFANUMERICO.sub("", _COMBINANTES.sub("", decomposto).lower())


# Palavras que marcam nome de empresa, de fundo ou de grupo.
_MARCA_EMPRESA = re.compile(
    r"\b(banco|bank|grupo|group|capital|ventures?|partners?|investimentos?|participacoes|holding|gestora|asset|"
    r"fundo|fund|seguros|seguradora|tech|tecnologia|sistemas|digital|pay|labs?|corp|inc|ltda|s\.?a\.?|energia|"
    r"saude|care|educacao|alimentos|farma|bio|agro|company|co|solutions|solucoes|servicos|industria|comercio)\b")
# Prenomes comuns no Brasil e os nomes de enchimento. Lista fechada: é um filtro, não uma garantia.
# São nomes genéricos, usados só para reconhecer nome de pessoa em título de matéria.
_PRENOMES = frozenset("""
adriana adriano alberto alessandra alessandro alex alexandre aline amanda ana anderson andre andrea angela antonio
arthur augusto barbara beatriz bernardo bruna bruno caio camila carla carlos carolina cecilia celso cesar claudia
claudio cristiane cristiano cristina daniel daniela danilo david debora denise diego diogo douglas edson eduardo
elaine eliane emerson erica fabiana fabio fabricio felipe fernanda fernando flavia flavio francisco frederico gabriel
gabriela geraldo gilberto giovanna guilherme gustavo heitor helena henrique hugo igor isabel isabela ivan jaqueline
joao joaquim jorge jose juliana juliano julio karina larissa laura leandro leonardo leticia livia lucas lucia luciana
luciano luis luiz luiza marcela marcelo marcia marcio marco marcos maria mariana mario marisa marta mateus matheus
mauricio mauro michel michele miguel monica murilo natalia nelson nicolas otavio pablo patricia paula paulo pedro
priscila rafael rafaela raquel raul regina renata renato ricardo rita roberta roberto rodrigo rogerio ronaldo rosa
samuel sandra sergio silvia simone sofia tatiana thais thiago tiago valeria vanessa vera vicente victor vinicius
vitor viviane wagner walter william
""".split())
_ENCHIMENTO = frozenset({"fulano", "fulana", "beltrano", "beltrana", "sicrano", "sicrana"})
# Cargos que os títulos põem antes do nome de uma pessoa ("Empresário Fulano de Tal compra a Acme").
_CARGOS = frozenset("""
empresario empresaria investidor investidora fundador fundadora cofundador cofundadora executivo executiva
bilionario bilionaria herdeiro herdeira socio socia banqueiro banqueira magnata empreendedor empreendedora familia
""".split())
# Estes também apresentam fundo e empresa ("a investidora Kaszek", "a sócia Orbe"): depois deles, uma
# palavra só não basta para dizer que é pessoa.
_CARGOS_DE_EMPRESA_TAMBEM = frozenset({"investidor", "investidora", "socio", "socia"})


def parece_pessoa(nome: str | None) -> bool:
    """O nome tem cara de pessoa física, e não de empresa?

    Vale quando começa por um prenome comum, tem sobrenome e não leva marca de
    empresa ("Banco", "Capital", "Tech"). Um cargo antes do nome ("Empresário",
    "Magnata", "Família") é tirado antes da leitura e pesa a favor de pessoa.
    Depois de "investidor" e de "sócio", que também apresentam fundo, é preciso
    duas palavras ou um prenome comum. Marca de empresa vence sempre. É um filtro
    que reduz o risco de nome de pessoa nos campos estruturados; não é
    garantia. Erra para os dois lados: empresa com nome e sobrenome de gente
    cai aqui, e passam o prenome raro, o prenome sozinho e o sobrenome sozinho.
    """
    palavras = plano(nome or "").split()
    cargo = None
    while palavras and palavras[0] in _CARGOS:
        cargo, palavras = palavras[0], palavras[1:]
    if not palavras or _MARCA_EMPRESA.search(" ".join(palavras)):
        return False
    if palavras[0] in _ENCHIMENTO:
        return True
    if cargo in _CARGOS_DE_EMPRESA_TAMBEM:
        return len(palavras) >= 2 or palavras[0] in _PRENOMES
    if cargo:
        return True  # "empresário X", "magnata X", "família X": é gente mesmo com um nome só
    return palavras[0] in _PRENOMES and len(palavras) >= 2


def cargo_antes_do_nome(texto: str, nome: str | None) -> bool:
    """O texto traz um cargo de pessoa logo antes do nome ("comprada pelo empresário Fulano de Tal")?"""
    alvo = plano(nome or "")
    if not alvo:
        return False
    achado = re.search(r"\b(" + "|".join(sorted(_CARGOS)) + r")\s+" + re.escape(alvo) + r"\b", plano(texto))
    # A mesma leitura de parece_pessoa, com o cargo na frente: marca de empresa vence o cargo.
    return achado is not None and parece_pessoa(f"{achado.group(1)} {alvo}")


def url_chave(url: str) -> str:
    """Host e caminho, sem esquema, sem ``www``, sem parâmetros e sem barra final."""
    try:
        partes = urlsplit(url.strip())
    except ValueError:
        return url.strip().lower()
    host = (partes.hostname or "").lower().removeprefix("www.")
    caminho = partes.path.rstrip("/")
    # O Google News identifica a matéria por um parâmetro, não pelo caminho.
    extra = f"?{partes.query}" if host == "news.google.com" and partes.query else ""
    return f"{host}{caminho}{extra}"


def fonte_do_veiculo(veiculo: str) -> str:
    """O nome do veículo no vocabulário de fonte do contrato: ``portal_<nome>``."""
    slug = re.sub(r"[^a-z0-9]+", "_", plano(veiculo)).strip("_")
    return f"portal_{slug}" if slug else "portal_desconhecido"


def para_o_log(valor: object, limite: int = 600) -> str:
    """Texto que veio de fora (feed, portal, API, banco), pronto para o relatório e para o log do Actions, que são
    públicos. Nenhum texto de fora chega a eles sem passar por aqui.

    Fica numa linha só e sem caractere de controle nem invisível: o Actions lê comando na linha que começa por
    ``::``, e a quebra de linha é o que levaria o texto ao começo de uma. A barra vertical quebraria a tabela; o
    colchete, a crase e os sinais de menor e maior abririam link, código ou HTML no resumo; e ``##[`` é lido como
    comando em qualquer ponto da linha. Todos saem com a barra invertida na frente.
    """
    texto = " ".join("".join(c if c.isprintable() else " " for c in str(valor)).split())[:limite]
    return "".join("\\" + c if c in _ATIVOS_NO_LOG else c for c in texto)


def sem_html(texto: str, limite: int = 500) -> str:
    """Texto sem marcação, com um espaço só, cortado no limite."""
    limpo = _ESPACOS.sub(" ", _TAG.sub(" ", texto or "")).strip()
    for entidade, valor in (("&amp;", "&"), ("&quot;", '"'), ("&#8217;", "'"), ("&#8220;", '"'), ("&#8221;", '"'),
                            ("&nbsp;", " "), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">")):
        limpo = limpo.replace(entidade, valor)
    return limpo[:limite].strip()


_MULTIPLICADOR = {"mil": 1e3, "mi": 1e6, "milhao": 1e6, "milhoes": 1e6, "mm": 1e6,
                  "bi": 1e9, "bilhao": 1e9, "bilhoes": 1e9}
_MOEDA = {"r$": "BRL", "us$": "USD", "u$s": "USD", "usd": "USD", "eur": "EUR", "€": "EUR"}
_VALOR = re.compile(
    r"(r\$|us\$|u\$s|usd|eur|€)\s*([0-9][0-9\.,]*)\s*(milhoes|milhao|bilhoes|bilhao|mil|mi|mm|bi)\b")


def _numero(bruto: str) -> float | None:
    bruto = bruto.strip(".,")
    if not bruto:
        return None
    if "," in bruto:
        bruto = bruto.replace(".", "").replace(",", ".")
    elif bruto.count(".") == 1 and len(bruto.split(".")[1]) == 3:
        bruto = bruto.replace(".", "")  # 1.200 é mil e duzentos, não 1,2
    try:
        return float(bruto)
    except ValueError:
        return None


def valor_em_dinheiro(texto: str) -> tuple[float, str] | None:
    """O primeiro valor com moeda e ordem de grandeza do texto: (valor, moeda)."""
    achado = _VALOR.search(plano(texto))
    if not achado:
        return None
    numero = _numero(achado.group(2))
    if numero is None:
        return None
    return numero * _MULTIPLICADOR[achado.group(3)], _MOEDA[achado.group(1)]
