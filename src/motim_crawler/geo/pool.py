"""O pool de perguntas de cada marca: ``config/geo/<marca>.toml``.

Um arquivo por marca, versionado. O tamanho é livre por marca (decisão do
Felipe em 15/12/2026). Cada pergunta tem um ``id`` que não muda: é ele que
liga as respostas de dias diferentes na mesma série. Mudar o texto de uma
pergunta é começar outra série, então a pergunta antiga sai (``ativo =
false``) e a nova entra com outro ``id``.

Os campos da pergunta vêm da ficha dos prompts do monitor de IA da MOTIM
(vault, "Estratégia dos prompts do monitor de IA"): função (placar fixo ou
radar que gira), tipo, origem do texto e a página que deveria responder. Os
campos ``territorio`` e ``grupo`` são os do experimento do MVT GEO e ficam
vazios até o experimento começar.

Chave desconhecida é erro, em todo nível.
"""

from __future__ import annotations

import hashlib
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path

FUNCOES = ("placar", "radar")
TIPOS = ("indicacao", "duvida", "defesa", "marca")
GRUPOS = ("", "exposicao", "controle")
# Arquivos da pasta dos pools que não são pool: o dicionário de tipos de fonte do painel.
ARQUIVOS_DE_APOIO = frozenset({"tipos_de_fonte.toml"})

_SLUG = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
_DOMINIO = re.compile(r"^[a-z0-9-]+(?:\.[a-z0-9-]+)+$")
_CHAVES_MARCA = {"slug", "nome", "dominios", "apelidos", "apelidos_exatos"}
_CHAVES_CONCORRENTE = {"nome", "dominios", "apelidos", "apelidos_exatos"}
_CHAVES_PROMPT = {"id", "texto", "funcao", "tipo", "origem", "pagina", "territorio", "grupo", "ativo"}


class ErroPool(ValueError):
    """Pool ausente, ilegível ou fora do formato."""


@dataclass(frozen=True)
class Nome:
    """Uma marca que se procura na resposta: a do cliente ou um concorrente.

    ``apelidos`` casam sem diferença de caixa nem de acento; ``apelidos_exatos``
    casam como escritos, para o nome que também é palavra comum (um "motim").
    """

    nome: str
    dominios: tuple[str, ...]
    apelidos: tuple[str, ...]
    apelidos_exatos: tuple[str, ...]


@dataclass(frozen=True)
class Prompt:
    id: str
    texto: str
    funcao: str
    tipo: str
    origem: str
    pagina: str
    territorio: str
    grupo: str
    ativo: bool


@dataclass(frozen=True)
class Pool:
    slug: str
    marca: Nome
    concorrentes: tuple[Nome, ...]
    prompts: tuple[Prompt, ...]
    versao: str

    def ativos(self) -> tuple[Prompt, ...]:
        return tuple(p for p in self.prompts if p.ativo)


def _chaves(onde: str, dados: object, chaves: set[str]) -> dict:
    if not isinstance(dados, dict):
        raise ErroPool(f"{onde} precisa ser uma tabela")
    faltam, desconhecidas = chaves - set(dados), set(dados) - chaves
    if faltam:
        raise ErroPool(f"{onde} sem as chaves: {', '.join(sorted(faltam))}")
    if desconhecidas:
        raise ErroPool(f"{onde} com chaves desconhecidas: {', '.join(sorted(desconhecidas))}")
    return dados


def _lista(onde: str, valor: object) -> tuple[str, ...]:
    if not isinstance(valor, list) or any(not isinstance(v, str) or not v.strip() for v in valor):
        raise ErroPool(f"{onde} precisa ser uma lista de textos não vazios")
    limpos = tuple(v.strip() for v in valor)
    if len(set(limpos)) != len(limpos):
        raise ErroPool(f"{onde} tem valor repetido")
    return limpos


def _nome(onde: str, dados: dict) -> Nome:
    nome = dados["nome"]
    if not isinstance(nome, str) or not nome.strip():
        raise ErroPool(f"{onde} nome precisa ser texto não vazio")
    dominios = tuple(d.lower() for d in _lista(f"{onde} dominios", dados["dominios"]))
    for dominio in dominios:
        if not _DOMINIO.match(dominio) or dominio.startswith("www."):
            raise ErroPool(f"{onde} domínio inválido: {dominio!r} (sem http, sem www, sem caminho)")
    apelidos = _lista(f"{onde} apelidos", dados["apelidos"])
    exatos = _lista(f"{onde} apelidos_exatos", dados["apelidos_exatos"])
    if not apelidos and not exatos:
        raise ErroPool(f"{onde} precisa de ao menos um apelido: sem ele a marca nunca é achada")
    return Nome(nome.strip(), dominios, apelidos, exatos)


def _prompt(onde: str, dados: object, slug: str) -> Prompt:
    item = _chaves(onde, dados, _CHAVES_PROMPT)
    for campo in ("id", "texto", "funcao", "tipo", "origem", "pagina", "territorio", "grupo"):
        if not isinstance(item[campo], str):
            raise ErroPool(f"{onde} {campo} precisa ser texto")
    if not isinstance(item["ativo"], bool):
        raise ErroPool(f"{onde} ativo precisa ser true ou false")
    ident = item["id"].strip()
    if not _SLUG.match(ident) or not ident.startswith(f"{slug}-"):
        raise ErroPool(f"{onde} id inválido: {ident!r} (minúsculas, números e hífen, começando por {slug}-)")
    texto = " ".join(item["texto"].split())
    if len(texto) < 10:
        raise ErroPool(f"{onde} texto curto demais para ser uma pergunta")
    if item["funcao"] not in FUNCOES:
        raise ErroPool(f"{onde} funcao precisa ser uma de: {', '.join(FUNCOES)}")
    if item["tipo"] not in TIPOS:
        raise ErroPool(f"{onde} tipo precisa ser um de: {', '.join(TIPOS)}")
    if item["grupo"] not in GRUPOS:
        raise ErroPool(f"{onde} grupo precisa ser vazio, exposicao ou controle")
    return Prompt(ident, texto, item["funcao"], item["tipo"], item["origem"].strip(), item["pagina"].strip(),
                  item["territorio"].strip(), item["grupo"], item["ativo"])


def carregar_pool(caminho: Path | str) -> Pool:
    destino = Path(caminho)
    try:
        bruto = destino.read_bytes()
    except FileNotFoundError:
        raise ErroPool(f"pool não encontrado em {destino}") from None
    try:
        dados = tomllib.loads(bruto.decode("utf-8"))
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroPool(f"pool ilegível em {destino}: {exc}") from None
    onde = destino.name
    raiz = _chaves(onde, dados, {"marca", "concorrentes", "prompts"})
    marca = _chaves(f"{onde} [marca]", raiz["marca"], _CHAVES_MARCA)
    slug = marca["slug"]
    if not isinstance(slug, str) or not _SLUG.match(slug):
        raise ErroPool(f"{onde} [marca] slug inválido (minúsculas, números e hífen)")
    if slug != destino.stem:
        raise ErroPool(f"{onde}: o slug {slug!r} precisa ser o nome do arquivo ({destino.stem!r})")
    if not isinstance(raiz["concorrentes"], list) or not isinstance(raiz["prompts"], list):
        raise ErroPool(f"{onde}: concorrentes e prompts precisam ser listas")
    concorrentes = tuple(
        _nome(f"{onde} concorrente {i}", _chaves(f"{onde} concorrente {i}", c, _CHAVES_CONCORRENTE))
        for i, c in enumerate(raiz["concorrentes"], 1))
    nomes = [marca["nome"], *(c.nome for c in concorrentes)]
    if len({str(n).casefold() for n in nomes}) != len(nomes):
        raise ErroPool(f"{onde}: marca e concorrentes com o mesmo nome")
    prompts = tuple(_prompt(f"{onde} prompt {i}", p, slug) for i, p in enumerate(raiz["prompts"], 1))
    if not any(p.ativo for p in prompts):
        raise ErroPool(f"{onde}: nenhum prompt ativo")
    ids = [p.id for p in prompts]
    if len(set(ids)) != len(ids):
        raise ErroPool(f"{onde}: id de prompt repetido")
    textos = [p.texto.casefold() for p in prompts if p.ativo]
    if len(set(textos)) != len(textos):
        raise ErroPool(f"{onde}: dois prompts ativos com o mesmo texto")
    return Pool(slug, _nome(f"{onde} [marca]", marca), concorrentes, prompts, hashlib.sha256(bruto).hexdigest()[:12])


def carregar_pools(pasta: Path | str, marcas: tuple[str, ...] = ()) -> tuple[Pool, ...]:
    """Os pools da pasta, em ordem de slug. Com ``marcas``, só os pedidos; marca sem arquivo é erro."""
    base = Path(pasta)
    marcas = tuple(dict.fromkeys(marcas))  # marca repetida no pedido é uma marca só
    if not base.is_dir():
        raise ErroPool(f"pasta de pools não encontrada: {base}")
    disponiveis = {p.stem: p for p in sorted(base.glob("*.toml")) if p.name not in ARQUIVOS_DE_APOIO}
    if not disponiveis:
        raise ErroPool(f"nenhum pool em {base}")
    faltam = [m for m in marcas if m not in disponiveis]
    if faltam:
        raise ErroPool(f"marca sem pool: {', '.join(faltam)} (existem: {', '.join(disponiveis)})")
    return tuple(carregar_pool(disponiveis[slug]) for slug in (marcas or tuple(disponiveis)))
