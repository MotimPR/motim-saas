"""Leitura de feeds do S10: RSS 2.0, Atom e a busca do Google News em RSS.

Cada item vira uma ``Materia`` com a data de publicação da própria matéria e
de onde a data veio. Só entram o título, o link, o veículo e um resumo curto:
o texto inteiro da matéria nunca é lido nem guardado.

A fonte gravada é o veículo (``portal_<nome>``, no vocabulário do contrato). O
caminho por onde a matéria foi achada (``rss`` ou ``google_news``) fica em
``descoberta``.
"""

from __future__ import annotations

import xml.etree.ElementTree as ET
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from urllib.parse import quote_plus

from motim_crawler.s10.texto import fonte_do_veiculo, sem_html

# Brasília, sem horário de verão desde 2019. Fuso fixo para não depender de
# base de fusos, que o Windows não traz.
BRASILIA = timezone(timedelta(hours=-3))
_ATOM = "{http://www.w3.org/2005/Atom}"
LIMITE_TRECHO = 400


class FeedIlegivel(ValueError):
    """O corpo não é um RSS nem um Atom legível. Erro da fonte, nunca feed vazio."""


@dataclass(frozen=True)
class Materia:
    fonte: str
    descoberta: str
    url: str
    titulo: str
    veiculo: str
    trecho: str = ""
    publicado_em: date | None = None
    # "rss", "feed_atualizado" (o Atom só trouxe a data de atualização, que pode
    # ser mais nova que a publicação), "registro_oficial" ou "sem_data".
    publicado_em_origem: str = "sem_data"
    consulta: str | None = None
    # Registro oficial já traz a empresa e o CNPJ, sem depender do título.
    empresa: str | None = None
    cnpj: str | None = None


def _data(texto: str | None) -> date | None:
    """A data do item, no dia de Brasília. Data ilegível vale como ausente."""
    if not texto or not texto.strip():
        return None
    bruto = texto.strip()
    momento: datetime | None = None
    try:
        momento = parsedate_to_datetime(bruto)
        if momento.tzinfo is None:
            # RFC 822 sem fuso ou com "-0000": a hora é UTC, com o fuso de origem desconhecido.
            momento = momento.replace(tzinfo=timezone.utc)
    except (TypeError, ValueError, IndexError):
        try:
            momento = datetime.fromisoformat(bruto.replace("Z", "+00:00"))
        except ValueError:
            return None
        if momento.tzinfo is None:
            momento = momento.replace(tzinfo=BRASILIA)  # ISO sem fuso, de portal brasileiro
    try:
        return momento.astimezone(BRASILIA).date()
    except OverflowError:
        return None  # data na beira do calendário (ano 1 ou 9999): com o fuso, sai da faixa


def _texto(no: ET.Element | None) -> str:
    return (no.text or "").strip() if no is not None else ""


def _materia(fonte, descoberta, veiculo, url, titulo, resumo, quando, consulta, origem="rss") -> Materia | None:
    titulo = sem_html(titulo, 300)
    if not titulo or not url:
        return None
    publicado = _data(quando)
    return Materia(fonte, descoberta, url.strip(), titulo, veiculo, sem_html(resumo, LIMITE_TRECHO), publicado,
                   origem if publicado else "sem_data", consulta)


# Sem o nome da raiz: ele vem do documento, e com o endereço do namespace traz o que o portal quiser.
RAIZ_DESCONHECIDA = "raiz desconhecida: não é RSS nem Atom"


def _raiz(corpo: bytes) -> ET.Element:
    try:
        return ET.fromstring(corpo)
    except (ET.ParseError, LookupError, ValueError) as exc:
        # Só o tipo: a mensagem do leitor de XML cita o documento (o nome de uma entidade, a codificação declarada).
        # LookupError é a codificação que o Python não conhece; ValueError, a de vários bytes, que o leitor recusa.
        raise FeedIlegivel(f"XML ilegível ({type(exc).__name__})") from None


def ler_feed(corpo: bytes, *, fonte: str, veiculo: str) -> list[Materia]:
    """Itens de um RSS 2.0 ou de um Atom de um portal."""
    raiz = _raiz(corpo)
    materias: list[Materia | None] = []
    if raiz.tag == "rss" or raiz.find("channel") is not None:
        for item in raiz.iter("item"):
            materias.append(_materia(fonte, "rss", veiculo, _texto(item.find("link")), _texto(item.find("title")),
                                     _texto(item.find("description")), _texto(item.find("pubDate")), None))
    elif raiz.tag == f"{_ATOM}feed":
        for entrada in raiz.iter(f"{_ATOM}entry"):
            link = next((no.get("href", "") for no in entrada.findall(f"{_ATOM}link")
                         if no.get("rel", "alternate") == "alternate"), "")
            publicada = _texto(entrada.find(f"{_ATOM}published"))
            # Sem a data de publicação, vale a de atualização, com a origem dizendo isso:
            # matéria antiga atualizada pode parecer nova.
            quando, origem = (publicada, "rss") if publicada else (_texto(entrada.find(f"{_ATOM}updated")), "feed_atualizado")
            materias.append(_materia(fonte, "rss", veiculo, link, _texto(entrada.find(f"{_ATOM}title")),
                                     _texto(entrada.find(f"{_ATOM}summary")), quando, None, origem))
    else:
        raise FeedIlegivel(RAIZ_DESCONHECIDA)
    return [m for m in materias if m is not None]


def url_google_news(termo: str, *, desde: date | None = None, ate: date | None = None) -> str:
    """A busca do Google News em RSS, em português do Brasil, com o período na consulta."""
    consulta = termo
    if desde:
        consulta += f" after:{desde.isoformat()}"
    if ate:
        consulta += f" before:{ate.isoformat()}"
    return f"https://news.google.com/rss/search?q={quote_plus(consulta)}&hl=pt-BR&gl=BR&ceid=BR:pt-419"


def ler_google_news(corpo: bytes, *, consulta: str) -> list[Materia]:
    """Itens da busca do Google News. O veículo vem do item; o resumo é só o título."""
    raiz = _raiz(corpo)
    if raiz.find("channel") is None:
        raise FeedIlegivel(RAIZ_DESCONHECIDA)
    materias: list[Materia | None] = []
    for item in raiz.iter("item"):
        veiculo = _texto(item.find("source"))
        titulo = _texto(item.find("title"))
        if veiculo and titulo.endswith(f" - {veiculo}"):
            titulo = titulo[: -len(veiculo) - 3]
        materias.append(_materia(fonte_do_veiculo(veiculo), "google_news", veiculo or "desconhecido",
                                 _texto(item.find("link")), titulo, "", _texto(item.find("pubDate")), consulta))
    return [m for m in materias if m is not None]
