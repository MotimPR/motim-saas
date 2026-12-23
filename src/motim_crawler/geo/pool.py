"""O pool de perguntas de cada marca: ``config/geo/<marca>.toml``.

Um arquivo por marca, versionado. O tamanho é livre por marca (decisão do
Felipe em 15/12/2026). Cada pergunta tem um ``id`` que não muda: é ele que
liga as respostas de dias diferentes na mesma série. Mudar o texto de uma
pergunta é começar outra série, então a pergunta antiga sai (``ativo =
false``) e a nova entra com outro ``id``.

A versão do pool (``Pool.versao``, gravada em cada linha da rodada como
``pool_versao``) cobre só as perguntas ativas: ``id``, texto, função e tipo
(MOT-423, 17/12/2026). Marca, apelidos, concorrentes, perguntas inativas,
origem, página, território e grupo ficam fora: o painel recalcula menções e
tipos de site de todas as rodadas com o pool atual, então mudar um concorrente
não quebra a comparação entre rodadas. Antes do MOT-423 a versão era o hash do
arquivo inteiro; ``VERSOES_DO_ARQUIVO`` traduz as que foram gravadas assim.

Os campos da pergunta vêm da ficha dos prompts do monitor de IA da MOTIM
(vault, "Estratégia dos prompts do monitor de IA"): função (placar fixo ou
radar que gira), tipo, origem do texto e a página que deveria responder. Os
campos ``territorio`` e ``grupo`` são os do experimento do MVT GEO e ficam
vazios até o experimento começar.

Chave desconhecida é erro, em todo nível.

As mensagens de erro vão ao log público do monitor: dizem o lugar ("pool 2 prompt 7") e nunca repetem um valor do
arquivo nem o nome dele, que é o da marca (``log_publico``).
"""

from __future__ import annotations

import hashlib
import json
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.geo.log_publico import motivo_ilegivel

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

# Versões gravadas antes do MOT-423, quando ``pool_versao`` era o hash do arquivo inteiro, e a versão das perguntas
# que elas tinham. Lista fechada: o ``config/geo/motim.toml`` só teve essas duas versões (commits 97b5c46 e a6f6957),
# com as mesmas 25 perguntas ativas; a segunda só acrescentou domínios de concorrentes.
VERSOES_DO_ARQUIVO = {
    "68bd094a9e1d": "5cb90e37e9fd",
    "ce8ed586a0a5": "5cb90e37e9fd",
}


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
        raise ErroPool(f"{onde} com {len(desconhecidas)} chaves desconhecidas (aceitas: {', '.join(sorted(chaves))})")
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
    for i, dominio in enumerate(dominios, 1):
        if not _DOMINIO.match(dominio) or dominio.startswith("www."):
            raise ErroPool(f"{onde} domínio {i} inválido (sem http, sem www, sem caminho)")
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
        raise ErroPool(f"{onde} id inválido (minúsculas, números e hífen, começando pelo slug da marca e hífen)")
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


def versao_das_perguntas(prompts: tuple[Prompt, ...]) -> str:
    """A versão do pool: o hash das perguntas ativas (``id``, texto, função e tipo), na ordem do ``id``."""
    canonico = sorted([p.id, p.texto, p.funcao, p.tipo] for p in prompts if p.ativo)
    bruto = json.dumps(canonico, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(bruto).hexdigest()[:12]


def versao_comparavel(valor: str) -> str:
    """A versão gravada numa linha, traduzida para a regra das perguntas quando ela é do tempo do hash do arquivo."""
    return VERSOES_DO_ARQUIVO.get(valor, valor)


def carregar_pool(caminho: Path | str, onde: str | None = None) -> Pool:
    """O pool do arquivo. ``onde`` é como as mensagens de erro o chamam (padrão: o nome do arquivo, só para uso local)."""
    destino = Path(caminho)
    onde = onde or destino.name
    try:
        bruto = destino.read_bytes()
    except FileNotFoundError:
        raise ErroPool(f"{onde}: pool não encontrado") from None
    except OSError as exc:
        raise ErroPool(f"{onde}: pool ilegível: {type(exc).__name__}") from None
    try:
        dados = tomllib.loads(bruto.decode("utf-8"))
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroPool(f"{onde}: pool ilegível: {motivo_ilegivel(exc)}") from None
    raiz = _chaves(onde, dados, {"marca", "concorrentes", "prompts"})
    marca = _chaves(f"{onde} [marca]", raiz["marca"], _CHAVES_MARCA)
    slug = marca["slug"]
    if not isinstance(slug, str) or not _SLUG.match(slug):
        raise ErroPool(f"{onde} [marca] slug inválido (minúsculas, números e hífen)")
    if slug != destino.stem:
        raise ErroPool(f"{onde}: o slug precisa ser o nome do arquivo, sem .toml")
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
    return Pool(slug, _nome(f"{onde} [marca]", marca), concorrentes, prompts, versao_das_perguntas(prompts))


def _arquivos(pasta: Path) -> dict[str, Path]:
    """Os arquivos de pool da pasta, por slug (o nome do arquivo), em ordem alfabética."""
    return {p.stem: p for p in sorted(pasta.glob("*.toml")) if p.name not in ARQUIVOS_DE_APOIO}


def posicoes(pasta: Path | str) -> dict[str, int]:
    """A posição de cada marca na pasta dos pools, a partir de 1: é ela que vai ao log público (``log_publico``).

    Só lê os nomes dos arquivos, então vale mesmo com um pool fora do formato. Pasta ausente ou vazia: sem posição. Os
    jobs de uma execução leem o mesmo commit, então a posição é a mesma em todos eles.
    """
    return {slug: i for i, slug in enumerate(_arquivos(Path(pasta)), 1)}


def carregar_pools(pasta: Path | str, marcas: tuple[str, ...] = ()) -> tuple[Pool, ...]:
    """Os pools da pasta, em ordem de slug. Com ``marcas``, só os pedidos; marca sem arquivo é erro."""
    base = Path(pasta)
    marcas = tuple(dict.fromkeys(marcas))  # marca repetida no pedido é uma marca só
    if not base.is_dir():
        raise ErroPool(f"pasta de pools não encontrada: {base}")
    disponiveis = _arquivos(base)
    if not disponiveis:
        raise ErroPool(f"nenhum pool em {base}")
    faltam = [m for m in marcas if m not in disponiveis]
    if faltam:
        raise ErroPool(f"{len(faltam)} de {len(marcas)} marcas pedidas não têm pool em {base} (há {len(disponiveis)} pools)")
    lugar = posicoes(base)
    return tuple(carregar_pool(disponiveis[slug], f"pool {lugar[slug]}") for slug in (marcas or tuple(disponiveis)))
