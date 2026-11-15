"""Setor e porte da empresa pela busca de empresas do Apollo, sem crédito.

Decisão 14 de 13/11/2026: nenhum crédito pago no Apollo; o crawler usa só a
busca que não gasta crédito. Por isso o adaptador tem UMA operação, a busca de
empresas por nome, e nada que toque pessoa: nenhum método de contato, de
enriquecimento de pessoa ou de revelação existe aqui, nem no protocolo nem no
cliente falso dos testes (um teste confere). Liberar um contato é decisão do
Felipe caso a caso, fora do crawler.

Neste PR só há a interface e a regra que escolhe a empresa; o cliente HTTP
entra depois, com a chave, e o endpoint da busca sem crédito se confere na
documentação do Apollo antes do primeiro uso.

Regras:
- A empresa do Apollo só vale se a chave canônica dela for igual à da empresa
  da pessoa (``normalizar_empresa``). Mais de uma igual é ambígua; nenhuma é
  não coberto. Nunca a "mais parecida".
- Setor e porte são rótulos (pontos na nota no passo 4), não âncora.
- Erro tem tipo, como nas outras fontes: transitório marca o campo como erro,
  cota para a fonte na rodada, conta aborta a fonte.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from typing import Protocol, runtime_checkable

from motim_crawler.normalizacao import empresa_para_chave

FONTE_APOLLO = "apollo"


@dataclass(frozen=True)
class EmpresaApollo:
    nome: str
    setor: str | None = None
    # Número de funcionários declarado na busca, quando vem.
    funcionarios: int | None = None


class ErroApollo(Exception):
    """Base dos erros do Apollo. A mensagem não leva chave nem dado pessoal."""


class ErroApolloTransitorio(ErroApollo):
    pass


class ErroApolloCota(ErroApollo):
    pass


class ErroApolloConta(ErroApollo):
    pass


@runtime_checkable
class BuscaEmpresasApollo(Protocol):
    """Só a busca de empresas, que não gasta crédito."""

    def buscar_empresas(self, nome: str) -> Sequence[EmpresaApollo]:
        ...


# As únicas operações que um adaptador do Apollo pode ter. Um teste confere
# que o protocolo não tem nenhuma outra.
OPERACOES_PERMITIDAS: frozenset[str] = frozenset({"buscar_empresas"})

# Faixas de porte por número de funcionários (hipótese até medir).
FAIXAS_PORTE: tuple[tuple[int, str], ...] = (
    (10, "1-10"), (50, "11-50"), (200, "51-200"), (500, "201-500"), (1000, "501-1000"),
    (5000, "1001-5000"), (10000, "5001-10000"),
)


def faixa_de_porte(funcionarios: int | None) -> str | None:
    if funcionarios is None or funcionarios <= 0:
        return None
    for teto, faixa in FAIXAS_PORTE:
        if funcionarios <= teto:
            return faixa
    return "10001+"


@dataclass(frozen=True)
class SetorPorte:
    setor: str | None
    porte: str | None
    # Por que não veio: sem empresa, nenhuma igual, ambígua.
    motivo: str | None = None


def setor_e_porte(busca: BuscaEmpresasApollo, empresa: str | None) -> SetorPorte:
    """Setor e porte da empresa da pessoa, só com a chave canônica igual."""
    chave = empresa_para_chave(empresa)
    if chave is None:
        return SetorPorte(None, None, "pessoa sem empresa conhecida")
    iguais = [e for e in busca.buscar_empresas(empresa or "") if empresa_para_chave(e.nome) == chave]
    if not iguais:
        return SetorPorte(None, None, "nenhuma empresa com a mesma chave no Apollo")
    if len(iguais) > 1:
        return SetorPorte(None, None, "mais de uma empresa com a mesma chave no Apollo")
    achada = iguais[0]
    setor = achada.setor.strip() if achada.setor and achada.setor.strip() else None
    porte = faixa_de_porte(achada.funcionarios)
    return SetorPorte(setor, porte, None if setor or porte else "empresa sem setor nem porte no Apollo")
