"""Protocolo de adaptador de fonte.

Há dois tipos de fonte, como na tabela ``fontes``:
- termo (``AdaptadorFonte``): uma busca por consulta, com chamada de rede;
- conjunto inteiro com filtro local (``AdaptadorConjunto``): um arquivo que a
  pessoa baixa (CVM, export do LinkedIn), lido inteiro e filtrado aqui.

Um adaptador de termo é a única peça que faz chamada de rede, e a etapa só o
chama com ``--apply``. Os desfechos de erro têm tipo:
- ``ErroTransitorio``: a consulta fica com erro e a rodada segue;
- ``ErroCota`` (429, cota do dia): a consulta e as restantes ficam pendentes e
  a rodada para; a seguinte começa por elas;
- ``ErroConta`` (403, chave inválida, plano): aborta a rodada.
Erro nunca vira zero: consulta com erro não conta como "sem resultado".
Sem fallback nem escalonamento para outra fonte.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any, Protocol, runtime_checkable


@dataclass(frozen=True)
class Consulta:
    id: int
    fonte: str
    texto: str
    tier: int


@dataclass(frozen=True)
class ItemBusca:
    titulo: str
    trecho: str
    url: str


@dataclass(frozen=True)
class ResultadoBusca:
    itens: list[ItemBusca] = field(default_factory=list)
    chamadas: int = 1
    http_status: int | None = 200


class ErroFonte(Exception):
    """Base dos erros de fonte. A mensagem não leva segredo nem dado pessoal."""

    def __init__(self, mensagem: str, *, http_status: int | None = None, chamadas: int = 1) -> None:
        super().__init__(mensagem)
        self.http_status = http_status
        self.chamadas = chamadas


class ErroTransitorio(ErroFonte):
    pass


class ErroCota(ErroFonte):
    pass


class ErroConta(ErroFonte):
    pass


class ErroEstrutura(ErroFonte):
    """A resposta veio com status bom e forma errada. Conta como erro, nunca como vazio."""


@runtime_checkable
class AdaptadorFonte(Protocol):
    codigo: str

    def buscar(self, consulta: Consulta) -> ResultadoBusca:
        """Roda uma consulta na fonte. Única operação com chamada externa."""
        ...


def conferir_estrutura(resultado: object) -> ResultadoBusca:
    """Confere a resposta pela estrutura esperada, não só pelo status."""
    if not isinstance(resultado, ResultadoBusca):
        raise ErroEstrutura(f"resposta de tipo inesperado: {type(resultado).__name__}")
    if not isinstance(resultado.itens, list) or not all(isinstance(i, ItemBusca) for i in resultado.itens):
        raise ErroEstrutura("itens fora do formato esperado", http_status=resultado.http_status)
    return resultado


# Conjunto inteiro com filtro local.
#
# O adaptador lê o arquivo local inteiro e devolve os registros já validados,
# junto com o relatório da leitura. Só ele toca o arquivo; quem decide quem
# vira pessoa é a etapa de importação. Os desfechos de erro têm tipo, e todos
# invalidam a carga inteira: conjunto inteiro só vale inteiro.


class ErroCarga(ErroFonte):
    """Base dos erros de carga de conjunto inteiro. Nada da carga é gravado."""

    def __init__(self, mensagem: str) -> None:
        super().__init__(mensagem, http_status=None, chamadas=0)


class CargaIndisponivel(ErroCarga):
    """Arquivo ausente, vazio ou abaixo do piso: indisponível, nunca "ninguém"."""


class CargaTruncada(ErroCarga):
    """Linha com número errado de colunas ou aspas sem fim: arquivo cortado."""


class CargaLayout(ErroCarga):
    """Cabeçalho não achado ou sem as colunas esperadas."""


class CargaEncoding(ErroCarga):
    """Erro de decodificação ou sujeira de encoding acima do limite."""


@dataclass(frozen=True)
class ArquivoLido:
    nome: str
    sha256: str
    bytes: int
    linhas: int


@dataclass(frozen=True)
class CargaConjunto[R]:
    """O que um adaptador de conjunto devolve: registros e o relatório da leitura."""

    registros: Sequence[R]
    arquivos: tuple[ArquivoLido, ...]
    # Linhas de dado lidas (sem cabeçalho, aviso e linha em branco).
    linhas_lidas: int
    # Linhas com caractere de substituição ou sinal de dupla codificação. Elas
    # estão nos registros, marcadas, e a etapa as ignora com motivo.
    linhas_sujas: int = 0


@runtime_checkable
class AdaptadorConjunto(Protocol):
    codigo: str

    def carregar(self) -> CargaConjunto:
        """Lê o conjunto inteiro. Única operação que toca o arquivo da fonte."""
        ...


@runtime_checkable
class FonteComPreparo(Protocol):
    """Fonte de termo que monta o adaptador só na execução, com o banco da rodada.

    A Brave precisa do banco para a cota do mês e para sincronizar o registro
    de consultas; por isso a CLI entrega à etapa a fonte, e não o adaptador.
    ``plano`` só lê (serve à simulação); ``preparar`` grava e só roda com
    ``--apply``. Nenhum dos dois faz chamada externa.
    """

    codigo: str

    def plano(self, conn: Any, relogio: Any) -> list[str]: ...

    def preparar(self, conn: Any, relogio: Any) -> AdaptadorFonte: ...
