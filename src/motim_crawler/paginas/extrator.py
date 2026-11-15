"""Extrator da página: JSON-LD ``Person`` primeiro, depois o texto limpo.

- O JSON-LD sai ANTES de limpar o HTML, porque a limpeza joga fora os
  ``<script>``. Lê todos os blocos e os aninhados (``@graph``, ``mainEntity``),
  aceita ``@type`` em lista ou com entidade HTML e tolera caractere de controle
  dentro da string. Bloco que não é JSON de verdade invalida o JSON-LD da
  página inteira (contado em ``jsonld_invalido``), em vez de ser pulado calado.
- Do ``Person`` interessam só ``name``, ``alumniOf``, ``jobTitle`` e
  ``worksFor`` (minimização: nada além da formação, do cargo e do empregador
  declarados).
- O texto vira seções, cortadas nos títulos (h1 a h6), e linhas, cortadas nos
  elementos de bloco. ``bloco_do_nome`` devolve só a parte da página que fala
  da pessoa: numa página de equipe, escola e curso de outra pessoa nunca valem.
"""

from __future__ import annotations

import html
import json
import re
from dataclasses import dataclass, field
from html.parser import HTMLParser

from motim_crawler.normalizacao import normalizar_chave, normalizar_nome

_BLOCO = frozenset({
    "p", "div", "li", "ul", "ol", "br", "section", "article", "header", "footer", "tr", "td", "th", "table",
    "dd", "dt", "dl", "blockquote", "figcaption", "main", "aside", "nav", "address",
})
_TITULOS = {"h1": 1, "h2": 2, "h3": 3, "h4": 4, "h5": 5, "h6": 6}
_IGNORAR = frozenset({"script", "style", "noscript", "template", "svg", "head", "iframe", "object"})
_ESPACOS = re.compile(r"\s+")


@dataclass(frozen=True)
class PessoaJsonLd:
    nome: str | None
    alumni: tuple[str, ...] = ()
    cargos: tuple[str, ...] = ()
    empregadores: tuple[str, ...] = ()


@dataclass
class Secao:
    nivel: int | None
    titulo: str
    linhas: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class ConteudoPagina:
    pessoas_jsonld: tuple[PessoaJsonLd, ...]
    secoes: tuple[Secao, ...]
    jsonld_invalido: bool = False

    def texto(self) -> str:
        partes: list[str] = []
        for secao in self.secoes:
            if secao.titulo:
                partes.append(secao.titulo)
            partes.extend(secao.linhas)
        return "\n".join(partes)


class _Leitor(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.jsonld: list[str] = []
        self.secoes: list[Secao] = [Secao(None, "")]
        self._ignorando = 0
        self._no_jsonld = False
        self._buffer_jsonld: list[str] = []
        self._titulo: int | None = None
        self._buffer: list[str] = []

    def _fechar_linha(self) -> None:
        texto = _ESPACOS.sub(" ", "".join(self._buffer)).strip()
        self._buffer = []
        if not texto:
            return
        if self._titulo is not None:
            self.secoes.append(Secao(self._titulo, texto))
        else:
            self.secoes[-1].linhas.append(texto)

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            tipo = (dict(attrs).get("type") or "").strip().lower()
            if tipo == "application/ld+json":
                self._no_jsonld = True
                self._buffer_jsonld = []
                return
        if tag in _IGNORAR:
            self._ignorando += 1
            return
        if tag in _TITULOS:
            self._fechar_linha()
            self._titulo = _TITULOS[tag]
        elif tag in _BLOCO:
            self._fechar_linha()

    def handle_endtag(self, tag):
        if tag == "script" and self._no_jsonld:
            self._no_jsonld = False
            self.jsonld.append("".join(self._buffer_jsonld))
            return
        if tag in _IGNORAR:
            self._ignorando = max(0, self._ignorando - 1)
            return
        if tag in _TITULOS:
            self._fechar_linha()
            self._titulo = None
        elif tag in _BLOCO:
            self._fechar_linha()

    def handle_data(self, data):
        if self._no_jsonld:
            self._buffer_jsonld.append(data)
        elif not self._ignorando:
            self._buffer.append(data)

    def close(self):
        super().close()
        self._fechar_linha()


def _tipos(no: dict) -> set[str]:
    bruto = no.get("@type")
    valores = bruto if isinstance(bruto, list) else [bruto]
    saida = set()
    for valor in valores:
        if isinstance(valor, str):
            limpo = html.unescape(valor).strip()
            saida.add(limpo.rsplit("/", 1)[-1].rsplit(":", 1)[-1])
    return saida


def _nomes(valor) -> tuple[str, ...]:
    """Texto de um campo que pode ser string, objeto com name ou lista dos dois."""
    itens = valor if isinstance(valor, list) else [valor]
    saida: list[str] = []
    for item in itens:
        if isinstance(item, str) and item.strip():
            saida.append(html.unescape(item).strip())
        elif isinstance(item, dict) and isinstance(item.get("name"), str) and item["name"].strip():
            saida.append(html.unescape(item["name"]).strip())
    return tuple(saida)


def _pessoas(no, saida: list[PessoaJsonLd]) -> None:
    if isinstance(no, list):
        for item in no:
            _pessoas(item, saida)
        return
    if not isinstance(no, dict):
        return
    if "Person" in _tipos(no):
        nome = _nomes(no.get("name"))
        saida.append(PessoaJsonLd(nome[0] if nome else None, _nomes(no.get("alumniOf")),
                                  _nomes(no.get("jobTitle")), _nomes(no.get("worksFor"))))
    for chave, valor in no.items():
        if chave not in ("alumniOf", "worksFor") and isinstance(valor, (dict, list)):
            _pessoas(valor, saida)


def extrair(html_texto: str) -> ConteudoPagina:
    leitor = _Leitor()
    leitor.feed(html_texto)
    leitor.close()
    pessoas: list[PessoaJsonLd] = []
    invalido = False
    for bloco in leitor.jsonld:
        try:
            dados = json.loads(bloco.strip(), strict=False)
        except json.JSONDecodeError:
            invalido = True
            continue
        _pessoas(dados, pessoas)
    if invalido:
        pessoas = []
    secoes = tuple(s for s in leitor.secoes if s.titulo or s.linhas)
    return ConteudoPagina(tuple(pessoas), secoes, invalido)


def nome_casa(nome: str | None, texto: str | None) -> bool:
    """O primeiro e o último termo do nome aparecem no texto, como palavras."""
    if not nome or not texto:
        return False
    termos = normalizar_nome(nome).split()
    if len(termos) < 2:
        return False
    palavras = set(normalizar_chave(texto).split())
    return termos[0] in palavras and termos[-1] in palavras


def bloco_do_nome(conteudo: ConteudoPagina, nome: str) -> str | None:
    """O pedaço da página que fala da pessoa, ou None se o nome não aparece.

    Título com o nome: a seção dele e as subseções, até o próximo título do
    mesmo nível ou acima. Sem título com o nome: só a linha (o parágrafo) que
    o traz.
    """
    secoes = conteudo.secoes
    for i, secao in enumerate(secoes):
        if secao.nivel is not None and nome_casa(nome, secao.titulo):
            partes = [secao.titulo, *secao.linhas]
            for seguinte in secoes[i + 1:]:
                if seguinte.nivel is not None and seguinte.nivel <= secao.nivel:
                    break
                partes += [seguinte.titulo, *seguinte.linhas]
            return "\n".join(p for p in partes if p)
    for secao in secoes:
        for linha in secao.linhas:
            if nome_casa(nome, linha):
                return linha
    return None


def pessoa_do_nome(conteudo: ConteudoPagina, nome: str) -> PessoaJsonLd | None:
    """O ``Person`` do JSON-LD com o nome da pessoa (nunca o de outra pessoa da página)."""
    return next((p for p in conteudo.pessoas_jsonld if nome_casa(nome, p.nome)), None)
