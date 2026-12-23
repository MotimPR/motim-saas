"""O que o monitor de GEO pode escrever no log: números e posições, nunca o nome de uma marca.

O log do ``geo-monitor.yml`` é público (o repositório é público), e a lista de marcas monitoradas é a lista de clientes.
Por isso, toda mensagem que precisa dizer de qual marca fala diz a **posição** dela na pasta dos pools, em ordem
alfabética de arquivo, a partir de 1 (``pool.posicoes``): "marca 2". Quem tem a pasta acha a marca; o log sozinho não a
diz. Não é um hash do nome: um hash simples se reverte testando nomes conhecidos.

O id de uma pergunta começa pelo slug da marca (``pool.py``), então também não vai ao log: vai a posição da pergunta no
arquivo do pool ("pergunta 12"), a mesma que as mensagens de erro do pool usam.

O que vem de dentro de um arquivo de marca (domínio, id, chave desconhecida, mensagem do leitor de TOML) também não é
repetido: a mensagem diz o lugar, e não o valor.
"""

from __future__ import annotations

import re
import sys
import tomllib
import traceback
from collections.abc import Callable, Mapping
from pathlib import Path
from typing import TextIO

FORA_DOS_POOLS = "marca fora dos pools"
_LUGAR = re.compile(r"\(at line (\d+), column (\d+)\)\Z")


def rotulo(slug: str, posicoes: Mapping[str, int]) -> str:
    """Como o log chama a marca: "marca N". Marca sem pool não tem posição, e o nome dela também não sai."""
    posicao = posicoes.get(slug)
    return FORA_DOS_POOLS if posicao is None else f"marca {posicao}"


def motivo_ilegivel(exc: UnicodeDecodeError | tomllib.TOMLDecodeError) -> str:
    """Por que o TOML não foi lido, só com o lugar: a mensagem do leitor pode repetir um nome do arquivo."""
    if isinstance(exc, UnicodeDecodeError):
        return "não está em UTF-8"
    achado = _LUGAR.search(str(exc))
    return f"TOML inválido na linha {achado[1]}, coluna {achado[2]}" if achado else "TOML inválido"


def _tipos(exc: BaseException) -> str:
    """O tipo da exceção e os das que a causaram, da de fora para a de dentro."""
    nomes, atual, vistas = [], exc, set()
    while atual is not None and id(atual) not in vistas:
        vistas.add(id(atual))
        nomes.append(type(atual).__name__)
        atual = atual.__cause__ or (None if atual.__suppress_context__ else atual.__context__)
    return ", causada por ".join(nomes)


def executar(main: Callable[[], int], erro: TextIO | None = None) -> int:
    """Roda a CLI. A exceção que ninguém previu sai com o tipo e as linhas do código, sem a mensagem, e o código é 1.

    O traceback do Python termina com a mensagem da exceção, que pode trazer um caminho, uma chave ou um valor com o nome
    da marca (``KeyError: '<slug>'``, ``PermissionError: ... '<slug>.toml'``).
    """
    try:
        return main()
    except Exception as exc:
        erro = erro or sys.stderr
        print(f"erro não previsto: {_tipos(exc)} (a mensagem fica fora do log, que é público)", file=erro)
        for quadro in traceback.extract_tb(exc.__traceback__):
            print(f"  {Path(quadro.filename).name}:{quadro.lineno} em {quadro.name}", file=erro)
        return 1
